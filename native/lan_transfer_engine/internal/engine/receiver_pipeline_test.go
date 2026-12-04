package engine

import (
	"bytes"
	"context"
	"crypto/tls"
	"fmt"
	"net"
	"os"
	"testing"
	"time"

	"flsteamlua/lan_transfer_engine/internal/model"
	"flsteamlua/lan_transfer_engine/internal/protocol"
)

func TestReceiverReadsAheadWhileChunkProcessingStalls(t *testing.T) {
	sender, receiver, library, lua := newTransferPair(t)
	value := transferFixturePlan(t, sender, 8)
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	clientPipe, serverPipe := net.Pipe()
	deadlineAt, _ := ctx.Deadline()
	_ = clientPipe.SetDeadline(deadlineAt)
	_ = serverPipe.SetDeadline(deadlineAt)
	defer clientPipe.Close()
	defer serverPipe.Close()
	client := tls.Client(clientPipe, sender.identity.ClientConfig(receiver.identity.Fingerprint))
	server := tls.Server(serverPipe, receiver.identity.ServerConfig())
	serverHandshake := make(chan error, 1)
	go func() { serverHandshake <- server.HandshakeContext(ctx) }()
	if err := client.HandshakeContext(ctx); err != nil {
		t.Fatal(err)
	}
	if err := <-serverHandshake; err != nil {
		t.Fatal(err)
	}
	runtime := &sessionRuntime{data: model.Session{
		ID: "receiver-pipeline", Direction: "receive", Status: "transferring",
		TotalBytes: selectedBytes(value), TotalChunks: len(value.Chunks), TotalFiles: len(value.Files),
	}}
	r, err := receiver.prepareIncoming(runtime, &peerConn{conn: server}, model.OfferSummary{
		BundleID: value.ID, AppID: value.AppID, FileCount: len(value.Files), ChunkCount: len(value.Chunks),
	}, library, lua)
	if err != nil {
		t.Fatal(err)
	}
	r.plan = value
	if err := r.prepareStaging(); err != nil {
		t.Fatal(err)
	}
	if _, err := r.buildPresent(ctx); err != nil {
		t.Fatal(err)
	}
	defer r.closeFiles()
	runtime.mu.Lock()
	runtime.data.Status = "transferring"
	runtime.lastEmit = time.Now().Add(-time.Second)
	runtime.mu.Unlock()

	// Hold the first chunk's processing at its progress emission. net.Pipe has
	// no socket send buffer, so completing the next TLS write proves that the
	// receiver actually read it while processing was still stalled.
	runtime.emitMu.Lock()
	emitLocked := true
	transferDone := make(chan error, 1)
	go func() { transferDone <- r.receiveData(ctx) }()
	defer func() {
		if emitLocked {
			runtime.emitMu.Unlock()
		}
		cancel()
		clientPipe.Close()
		serverPipe.Close()
		select {
		case <-transferDone:
		case <-time.After(time.Second):
			t.Error("receiver did not stop after transport closure")
		}
	}()
	acknowledgements := make(chan error, 1)
	go func() {
		for index := 0; index < len(value.Chunks); index++ {
			frame, err := protocol.ReadFrame(client)
			if err != nil {
				acknowledgements <- err
				return
			}
			ack, err := protocol.DecodeChunkAck(frame.Payload)
			if frame.Type != protocol.FrameChunkAck || err != nil || !ack.OK || ack.Index != uint32(index) {
				acknowledgements <- fmt.Errorf("unexpected chunk acknowledgement: type=%d ack=%+v error=%v", frame.Type, ack, err)
				return
			}
		}
		acknowledgements <- nil
	}()
	payload, err := os.ReadFile(value.Files[0].SourcePath)
	if err != nil {
		t.Fatal(err)
	}
	written := make(chan uint32, len(value.Chunks))
	writeResult := make(chan error, 1)
	go func() {
		for _, ref := range value.Files[0].Chunks {
			if err := protocol.WriteChunkFrame(client, ref.ChunkIndex, payload[ref.Offset:ref.Offset+ref.Size]); err != nil {
				writeResult <- err
				return
			}
			written <- ref.ChunkIndex
		}
		writeResult <- nil
	}()
	select {
	case <-written:
	case <-ctx.Done():
		t.Fatal("first TLS chunk was not read")
	}
	select {
	case <-written:
	case <-time.After(300 * time.Millisecond):
		t.Fatal("receiver stopped reading TLS while the preceding chunk's processing was blocked")
	}
	// At most one frame is being processed, two are queued and one is being
	// read. A stalled consumer must not let the network reader buffer the
	// complete transfer in memory.
	readCount := 2
	boundCheck := time.NewTimer(100 * time.Millisecond)
	defer boundCheck.Stop()
checkBound:
	for {
		select {
		case <-written:
			readCount++
			if readCount > 4 {
				t.Fatal("receiver read beyond its bounded queue while chunk processing was stalled")
			}
		case <-boundCheck.C:
			break checkBound
		}
	}
	runtime.emitMu.Unlock()
	emitLocked = false
	select {
	case err := <-writeResult:
		if err != nil {
			t.Fatal(err)
		}
	case <-ctx.Done():
		t.Fatal("TLS writes did not resume after chunk processing continued")
	}
	select {
	case err := <-acknowledgements:
		if err != nil {
			t.Fatal(err)
		}
	case <-ctx.Done():
		t.Fatal("buffered chunks were not processed after the stall cleared")
	}
	runtime.mu.Lock()
	snapshot := runtime.data
	runtime.mu.Unlock()
	if snapshot.CompletedChunks != len(value.Chunks) || snapshot.NetworkBytes != selectedBytes(value) || snapshot.DiskBytes != selectedBytes(value) {
		t.Fatalf("read-ahead lost or duplicated payload processing: %+v", snapshot)
	}
	staged, err := os.ReadFile(r.filePaths[value.Files[0].ID])
	if err != nil {
		t.Fatal(err)
	}
	if !bytes.Equal(staged, payload) {
		t.Fatal("staged payload differs after receive buffers were reused")
	}
}
