package engine

import (
	"bytes"
	"context"
	"crypto/tls"
	"fmt"
	"net"
	"os"
	"path/filepath"
	"slices"
	"testing"
	"time"

	"flsteamlua/lan_transfer_engine/internal/model"
	"flsteamlua/lan_transfer_engine/internal/protocol"
)

func TestSenderReportsPayloadWrittenBeforeAcknowledgement(t *testing.T) {
	sender, receiver, _, _ := newTransferPair(t)
	value := transferFixturePlan(t, sender, 1)
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	conn, server, closeTransport := senderProgressTLSPair(t, ctx, sender, receiver)
	runtime := &sessionRuntime{
		lastAt: time.Now(),
		data: model.Session{
			ID: "sender-progress", Direction: "send", Status: "transferring",
			TotalBytes: selectedBytes(value), TotalChunks: len(value.Chunks), TotalFiles: len(value.Files),
		},
	}
	sources := outboundSources(value)
	reader := &outboundReader{
		sources: sources, files: make(map[string]*outboundFile),
		remaining: map[string]int{sources[0].Path: 1},
	}
	reader.pool.New = func() any { return make([]byte, 4*1024*1024) }
	defer reader.close()
	frames := make(chan peerRead, 2)
	go readPeerFrames(ctx, conn, frames)
	transferResult := make(chan error, 1)
	transferDone := make(chan struct{})
	go func() {
		defer close(transferDone)
		transferResult <- sendMissingChunks(ctx, sender, runtime, conn, value, []uint32{0}, reader, 1, frames)
	}()
	defer func() {
		cancel()
		closeTransport()
		select {
		case <-transferDone:
		case <-time.After(time.Second):
			t.Error("sender did not stop after transport closure")
		}
	}()
	frame, err := protocol.ReadFrame(server)
	if err != nil {
		t.Fatal(err)
	}
	if frame.Type != protocol.FrameChunkData {
		t.Fatalf("expected a chunk frame, got %d", frame.Type)
	}
	index, payload, err := protocol.DecodeChunkData(frame.Payload)
	if err != nil || index != 0 || int64(len(payload)) != value.Chunks[0].Size {
		t.Fatalf("unexpected received payload: index=%d bytes=%d error=%v", index, len(payload), err)
	}

	// The peer has consumed the whole TLS payload, but its disk acknowledgement
	// has deliberately not been sent. Network telemetry must already reflect it.
	wantNetworkBytes := value.Chunks[0].Size
	deadline := time.Now().Add(time.Second)
	for {
		runtime.mu.Lock()
		snapshot := runtime.data
		runtime.mu.Unlock()
		if snapshot.NetworkBytes == wantNetworkBytes {
			if snapshot.TransferredBytes != 0 || snapshot.CompletedChunks != 0 {
				t.Fatalf("unacknowledged payload counted as installed: %+v", snapshot)
			}
			break
		}
		if time.Now().After(deadline) {
			t.Fatalf("TLS wrote %d payload bytes before ACK, but network telemetry reports %d", wantNetworkBytes, snapshot.NetworkBytes)
		}
		time.Sleep(time.Millisecond)
	}
	runtime.mu.Lock()
	runtime.lastAt = time.Now().Add(-250 * time.Millisecond)
	runtime.lastEmit = runtime.lastAt
	runtime.mu.Unlock()
	if err := sender.applyPeerProgress(runtime, protocol.EncodeProgress(protocol.Progress{
		Status: "transferring", TotalFiles: len(value.Files),
	})); err != nil {
		t.Fatal(err)
	}
	runtime.mu.Lock()
	measuredSpeed := runtime.data.Speed
	runtime.mu.Unlock()
	if measuredSpeed <= 0 {
		t.Fatal("peer progress erased speed despite a completed TLS payload write")
	}
	if err := protocol.WriteFrame(server, protocol.Frame{
		Type: protocol.FrameChunkAck,
		Payload: protocol.EncodeChunkAck(protocol.ChunkAck{
			Index: 0, OK: true,
		}),
	}); err != nil {
		t.Fatal(err)
	}
	select {
	case err := <-transferResult:
		if err != nil {
			t.Fatal(err)
		}
	case <-ctx.Done():
		t.Fatal(ctx.Err())
	}
	runtime.mu.Lock()
	final := runtime.data
	runtime.mu.Unlock()
	if final.NetworkBytes != wantNetworkBytes || final.TransferredBytes != wantNetworkBytes || final.CompletedChunks != 1 {
		t.Fatalf("ACK duplicated payload bytes or lost installation progress: %+v", final)
	}
}

func TestMissingChunksUseFileOffsetOrder(t *testing.T) {
	value, expected, _ := senderOrderedFixture(t)
	t.Run("all missing", func(t *testing.T) {
		missing, presentBytes, cached := missingChunks(value, nil)
		if !slices.Equal(missing, expected) {
			t.Fatalf("missing chunks follow chunk-table order instead of file offsets: got %v, want %v", missing, expected)
		}
		if presentBytes != 0 || cached != 0 {
			t.Fatalf("fresh transfer reports cached bytes/chunks: %d/%d", presentBytes, cached)
		}
	})
	t.Run("cached and shared chunks", func(t *testing.T) {
		cachedIndices := []uint32{expected[0], expected[23]}
		bitmap := make([]byte, (len(value.Chunks)+7)/8)
		for _, index := range cachedIndices {
			bitmap[index/8] |= 1 << uint(index%8)
		}
		want := make([]uint32, 0, len(expected)-2)
		for _, index := range expected {
			if !slices.Contains(cachedIndices, index) {
				want = append(want, index)
			}
		}
		missing, presentBytes, cached := missingChunks(value, bitmap)
		if !slices.Equal(missing, want) {
			t.Fatalf("resume lost file-offset order or repeated a shared chunk: got %v, want %v", missing, want)
		}
		// expected[0] occurs in both files; expected[23] occurs only once.
		if presentBytes != 3*4096 || cached != 2 {
			t.Fatalf("cached shared-chunk accounting differs: bytes=%d chunks=%d", presentBytes, cached)
		}
	})
}

func TestSenderStreamsChunksInFileOffsetOrder(t *testing.T) {
	sender, receiver, _, _ := newTransferPair(t)
	value, expected, payloads := senderOrderedFixture(t)
	missing, _, _ := missingChunks(value, nil)
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	conn, server, closeTransport := senderProgressTLSPair(t, ctx, sender, receiver)
	runtime := &sessionRuntime{
		lastAt: time.Now(),
		data: model.Session{
			ID: "sender-order", Direction: "send", Status: "transferring",
			TotalBytes: selectedBytes(value), TotalChunks: len(value.Chunks), TotalFiles: len(value.Files),
		},
	}
	sources := outboundSources(value)
	reader := &outboundReader{
		sources: sources, files: make(map[string]*outboundFile), remaining: make(map[string]int),
	}
	for _, index := range missing {
		reader.remaining[sources[index].Path]++
	}
	reader.pool.New = func() any { return make([]byte, 4*1024*1024) }
	defer reader.close()
	frames := make(chan peerRead, 128)
	go readPeerFrames(ctx, conn, frames)
	transferResult := make(chan error, 1)
	transferDone := make(chan struct{})
	go func() {
		defer close(transferDone)
		transferResult <- sendMissingChunks(ctx, sender, runtime, conn, value, missing, reader, 16, frames)
	}()
	defer func() {
		cancel()
		closeTransport()
		select {
		case <-transferDone:
		case <-time.After(time.Second):
			t.Error("ordered sender did not stop after transport closure")
		}
	}()
	seen := make(map[uint32]bool, len(expected))
	for position, wantIndex := range expected {
		frame, err := protocol.ReadFrame(server)
		if err != nil {
			t.Fatal(err)
		}
		if frame.Type != protocol.FrameChunkData {
			t.Fatalf("expected chunk %d, got frame type %d", position, frame.Type)
		}
		index, payload, err := protocol.DecodeChunkData(frame.Payload)
		if err != nil {
			t.Fatal(err)
		}
		if index != wantIndex {
			t.Fatalf("TLS frame %d is out of file-offset order: got chunk %d, want %d", position, index, wantIndex)
		}
		if seen[index] || !bytes.Equal(payload, payloads[index]) {
			t.Fatalf("chunk %d was duplicated or contains incorrect source bytes", index)
		}
		seen[index] = true
		if err := protocol.WriteFrame(server, protocol.Frame{
			Type: protocol.FrameChunkAck,
			Payload: protocol.EncodeChunkAck(protocol.ChunkAck{
				Index: index, OK: true,
			}),
		}); err != nil {
			t.Fatal(err)
		}
	}
	select {
	case err := <-transferResult:
		if err != nil {
			t.Fatal(err)
		}
	case <-ctx.Done():
		t.Fatal(ctx.Err())
	}
	runtime.mu.Lock()
	final := runtime.data
	runtime.mu.Unlock()
	if final.CompletedChunks != 40 || final.NetworkBytes != 40*4096 || final.TransferredBytes != 42*4096 {
		t.Fatalf("shared chunks were sent twice or logical completion lost references: %+v", final)
	}
}

func senderProgressTLSPair(t *testing.T, ctx context.Context, sender, receiver *Engine) (*peerConn, *tls.Conn, func()) {
	t.Helper()
	clientPipe, serverPipe := net.Pipe()
	closeTransport := func() {
		clientPipe.Close()
		serverPipe.Close()
	}
	t.Cleanup(closeTransport)
	deadline, _ := ctx.Deadline()
	_ = clientPipe.SetDeadline(deadline)
	_ = serverPipe.SetDeadline(deadline)
	transport := newBatchedConn(clientPipe)
	client := tls.Client(transport, sender.identity.ClientConfig(receiver.identity.Fingerprint))
	server := tls.Server(serverPipe, receiver.identity.ServerConfig())
	serverHandshake := make(chan error, 1)
	go func() { serverHandshake <- server.HandshakeContext(ctx) }()
	if err := client.HandshakeContext(ctx); err != nil {
		t.Fatal(err)
	}
	if err := <-serverHandshake; err != nil {
		t.Fatal(err)
	}
	return &peerConn{conn: client, chunkTransport: transport}, server, closeTransport
}

func senderOrderedFixture(t *testing.T) (*model.Plan, []uint32, map[uint32][]byte) {
	t.Helper()
	value := &model.Plan{ID: "ordered", Chunks: make([]model.Chunk, 40)}
	expected := make([]uint32, 0, 40)
	payloads := make(map[uint32][]byte, 40)
	for logicalIndex := 0; logicalIndex < 40; logicalIndex++ {
		index := uint32((logicalIndex*7 + 3) % 40)
		value.Chunks[index] = model.Chunk{ID: fmt.Sprintf("chunk-%d", logicalIndex), Size: 4096}
		payloads[index] = bytes.Repeat([]byte{byte(logicalIndex + 1)}, 4096)
		expected = append(expected, index)
	}
	root := t.TempDir()
	for fileIndex := 0; fileIndex < 2; fileIndex++ {
		entry := model.PlanFile{
			ID: fmt.Sprintf("file-%d", fileIndex), Selected: true,
			SourcePath: filepath.Join(root, fmt.Sprintf("file-%d.bin", fileIndex)),
		}
		count := 20
		if fileIndex == 1 {
			count = 22
		}
		var content []byte
		logicalIndex := fileIndex * 20
		for offset := 0; offset < count; offset++ {
			var index uint32
			if fileIndex == 1 && offset == 2 {
				index = expected[0]
			} else if fileIndex == 1 && offset == 17 {
				index = expected[4]
			} else {
				index = expected[logicalIndex]
				logicalIndex++
			}
			entry.Chunks = append(entry.Chunks, model.FileChunkRef{
				ChunkIndex: index, Offset: int64(offset) * 4096, Size: 4096,
			})
			content = append(content, payloads[index]...)
		}
		entry.Size = int64(len(content))
		// Wire reference order is deliberately unrelated to physical file order.
		slices.Reverse(entry.Chunks)
		value.Files = append(value.Files, entry)
		if err := os.WriteFile(entry.SourcePath, content, 0o600); err != nil {
			t.Fatal(err)
		}
	}
	return value, expected, payloads
}
