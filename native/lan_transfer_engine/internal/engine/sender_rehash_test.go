package engine

import (
	"bytes"
	"context"
	"crypto/sha1"
	"encoding/hex"
	"os"
	"path/filepath"
	"testing"
	"time"

	"flsteamlua/lan_transfer_engine/internal/model"
	"flsteamlua/lan_transfer_engine/internal/protocol"
)

func TestSendFrameRequiresMatchedRehashRequestBeforeNegativeAck(t *testing.T) {
	ctx := context.Background()
	data := []byte("manifest payload")
	sum := sha1.Sum(data)
	digest := hex.EncodeToString(sum[:])
	value := &model.Plan{
		ID: "sender-rehash", AppID: 42, InstallDir: "Fixture",
		Files: []model.PlanFile{{
			ID: "payload", RelativePath: "payload.bin", Size: int64(len(data)),
			SHA1: digest, Category: "official", Selected: true, SourceUnverified: true,
			Chunks: []model.FileChunkRef{{ChunkIndex: 0, Offset: 0, Size: int64(len(data))}},
		}},
		Chunks: []model.Chunk{{ID: "manifest-payload", Size: int64(len(data)), SHA1: digest}},
	}
	scheduler := newSendScheduler()
	permit, err := scheduler.acquire(ctx, "session", int64(len(data)))
	if err != nil {
		t.Fatal(err)
	}
	inFlight := map[uint32]*sendPermit{0: permit}
	inFlightBytes := int64(len(data))
	requestsByIndex := make(map[uint32]map[string]bool)
	requestedFiles := make(map[string]bool)
	runtime := &sessionRuntime{data: model.Session{ID: "session", Status: "transferring"}}
	logicalBytes := []int64{int64(len(data))}

	request := protocol.Frame{Type: protocol.FrameRehashRequest, Payload: protocol.EncodeFileRehashRequest(protocol.FileRehashRequest{
		Index: 0, FileIDs: []string{"payload"},
	})}
	started, err := processSendFrame(ctx, nil, runtime, value, request, inFlight, requestsByIndex, requestedFiles, &inFlightBytes, logicalBytes)
	if err != nil || !started {
		t.Fatalf("valid rehash request was not accepted: started=%v error=%v", started, err)
	}
	if inFlight[0] != permit || inFlightBytes != int64(len(data)) {
		t.Fatal("request frame released the chunk permit before its matching ACK")
	}
	if _, err := processSendFrame(ctx, nil, runtime, value, protocol.Frame{Type: protocol.FrameProgress}, inFlight, requestsByIndex, requestedFiles, &inFlightBytes, logicalBytes); err == nil {
		t.Fatal("an unrelated frame was accepted between the rehash request and its ACK")
	}

	ack := protocol.Frame{Type: protocol.FrameChunkAck, Payload: protocol.EncodeChunkAck(protocol.ChunkAck{
		Index: 0, OK: false, Message: "rehash requested",
	})}
	started, err = processSendFrame(ctx, nil, runtime, value, ack, inFlight, requestsByIndex, requestedFiles, &inFlightBytes, logicalBytes)
	if err != nil || started {
		t.Fatalf("paired rehash ACK was not treated as recoverable: started=%v error=%v", started, err)
	}
	if inFlight[0] != nil || inFlightBytes != 0 || !requestedFiles["payload"] {
		t.Fatalf("paired ACK did not release credit and record the file: inflight=%v bytes=%d files=%v", inFlight, inFlightBytes, requestedFiles)
	}
	if runtime.data.CompletedChunks != 0 || runtime.data.TransferredBytes != 0 {
		t.Fatal("rejected manifest bytes were incorrectly counted as completed")
	}
}

func TestSendFrameDoesNotTreatOrdinaryNegativeAckAsRehash(t *testing.T) {
	ctx := context.Background()
	data := []byte("payload")
	sum := sha1.Sum(data)
	digest := hex.EncodeToString(sum[:])
	value := &model.Plan{
		ID: "sender-negative-ack", AppID: 42, InstallDir: "Fixture",
		Files: []model.PlanFile{{
			ID: "payload", RelativePath: "payload.bin", Size: int64(len(data)),
			SHA1: digest, Category: "official", Selected: true, SourceUnverified: true,
			Chunks: []model.FileChunkRef{{ChunkIndex: 0, Offset: 0, Size: int64(len(data))}},
		}},
		Chunks: []model.Chunk{{ID: "manifest-payload", Size: int64(len(data)), SHA1: digest}},
	}
	scheduler := newSendScheduler()
	permit, err := scheduler.acquire(ctx, "session", int64(len(data)))
	if err != nil {
		t.Fatal(err)
	}
	defer permit.Release()
	inFlight := map[uint32]*sendPermit{0: permit}
	inFlightBytes := int64(len(data))
	requestsByIndex := make(map[uint32]map[string]bool)
	requestedFiles := make(map[string]bool)
	ack := protocol.Frame{Type: protocol.FrameChunkAck, Payload: protocol.EncodeChunkAck(protocol.ChunkAck{
		Index: 0, OK: false, Message: "chunk checksum mismatch",
	})}
	if _, err := processSendFrame(ctx, nil, &sessionRuntime{}, value, ack, inFlight, requestsByIndex, requestedFiles, &inFlightBytes, []int64{int64(len(data))}); err == nil {
		t.Fatal("ordinary negative ACK was accepted as a rehash request")
	}
}

func TestSenderDrainsWindowAndRevisesRequestedFiles(t *testing.T) {
	sender, receiver, _, _ := newTransferPair(t)
	const actual = "PATCHED!"
	const other = "SECOND!!"
	root := t.TempDir()
	files := make([]model.PlanFile, 2)
	chunks := make([]model.Chunk, 2)
	for index, content := range []string{actual, other} {
		path := filepath.Join(root, "payload-"+string(rune('0'+index))+".bin")
		if err := os.WriteFile(path, []byte(content), 0o600); err != nil {
			t.Fatal(err)
		}
		sum := sha1.Sum([]byte(content))
		digest := hex.EncodeToString(sum[:])
		chunks[index] = model.Chunk{ID: "manifest-" + digest, Size: int64(len(content)), SHA1: digest}
		files[index] = model.PlanFile{
			ID: "payload-" + string(rune('0'+index)), RelativePath: "payload-" + string(rune('0'+index)) + ".bin",
			Size: int64(len(content)), SHA1: digest, Category: "official", Selected: true,
			SourcePath: path, SourceUnverified: index == 0,
			Chunks: []model.FileChunkRef{{ChunkIndex: uint32(index), Offset: 0, Size: int64(len(content))}},
		}
	}
	manifestSHA := sha1.Sum([]byte("ORIGINAL"))
	files[0].SHA1 = hex.EncodeToString(manifestSHA[:])
	chunks[0].SHA1 = files[0].SHA1
	value := &model.Plan{
		ID: "rehash-draft", AppID: 42, GameName: "Fixture", InstallDir: "Fixture",
		Files: files, Chunks: chunks,
	}
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	conn, server, closeTransport := senderProgressTLSPair(t, ctx, sender, receiver)
	defer closeTransport()
	runtime := &sessionRuntime{data: model.Session{
		ID: "rehash-send", BundleID: "stable-bundle", Direction: "send", Status: "transferring",
		TotalBytes: 16, TotalChunks: 2, TotalFiles: 2,
	}}
	frames := make(chan peerRead, 16)
	go readPeerFrames(ctx, conn, frames)
	done := make(chan error, 1)
	go func() {
		done <- sendMissingChunks(ctx, sender, runtime, conn, value, []uint32{0, 1}, protocol.PlanReady{
			Window: 2, Bitmap: nil, InFlightBytes: uint64(sendSessionBytes), Encodings: 1,
		}, frames)
	}()

	first, err := protocol.ReadFrame(server)
	if err != nil {
		t.Fatal(err)
	}
	second, err := protocol.ReadFrame(server)
	if err != nil {
		t.Fatal(err)
	}
	firstIndex, firstData, err := protocol.DecodeChunkData(first.Payload)
	if err != nil || first.Type != protocol.FrameChunkData || firstIndex != 0 || !bytes.Equal(firstData, []byte(actual)) {
		t.Fatalf("first in-flight payload differs: frame=%d index=%d data=%q err=%v", first.Type, firstIndex, firstData, err)
	}
	secondIndex, secondData, err := protocol.DecodeChunkData(second.Payload)
	if err != nil || second.Type != protocol.FrameChunkData || secondIndex != 1 || !bytes.Equal(secondData, []byte(other)) {
		t.Fatalf("second in-flight payload differs: frame=%d index=%d data=%q err=%v", second.Type, secondIndex, secondData, err)
	}
	for _, frame := range []protocol.Frame{
		{Type: protocol.FrameRehashRequest, Payload: protocol.EncodeFileRehashRequest(protocol.FileRehashRequest{Index: 0, FileIDs: []string{"payload-0"}})},
		{Type: protocol.FrameChunkAck, Payload: protocol.EncodeChunkAck(protocol.ChunkAck{Index: 0, OK: false, Message: "rehash requested"})},
		{Type: protocol.FrameChunkAck, Payload: protocol.EncodeChunkAck(protocol.ChunkAck{Index: 1, OK: true})},
	} {
		if err := protocol.WriteFrame(server, frame); err != nil {
			t.Fatal(err)
		}
	}

	startFrame, err := protocol.ReadFrame(server)
	if err != nil {
		t.Fatal(err)
	}
	start, err := protocol.DecodePlanStart(startFrame.Payload)
	if startFrame.Type != protocol.FramePlanStart || err != nil || start.BundleID != "stable-bundle" || start.PlanID == value.ID {
		t.Fatalf("sender did not publish a stable-bundle plan revision: frame=%d start=%+v err=%v", startFrame.Type, start, err)
	}
	var revisedFiles []model.PlanFile
	var revisedChunks []model.Chunk
	for {
		frame, err := protocol.ReadFrame(server)
		if err != nil {
			t.Fatal(err)
		}
		switch frame.Type {
		case protocol.FramePlanFiles:
			batch, err := protocol.DecodePlanFiles(frame.Payload)
			if err != nil {
				t.Fatal(err)
			}
			revisedFiles = append(revisedFiles, batch...)
		case protocol.FramePlanChunks:
			batch, err := protocol.DecodePlanChunks(frame.Payload)
			if err != nil {
				t.Fatal(err)
			}
			revisedChunks = append(revisedChunks, batch...)
		case protocol.FramePlanEnd:
			goto revisionComplete
		default:
			t.Fatalf("sender emitted frame %d before draining the old window and revising the plan", frame.Type)
		}
	}

revisionComplete:
	if len(revisedFiles) != 2 || len(revisedChunks) != 2 {
		t.Fatalf("revised plan metadata count differs: files=%d chunks=%d", len(revisedFiles), len(revisedChunks))
	}
	if revisedFiles[0].Category != "patched" || revisedFiles[0].SourceUnverified || revisedFiles[0].SHA1 == files[0].SHA1 {
		t.Fatalf("requested source was not materialized as patched content: %+v", revisedFiles[0])
	}
	var bitmap []byte
	for _, file := range revisedFiles {
		if file.ID == "payload-1" {
			bitmap = make([]byte, (len(revisedChunks)+7)/8)
			for _, ref := range file.Chunks {
				bitmap[ref.ChunkIndex/8] |= 1 << uint(ref.ChunkIndex%8)
			}
		}
	}
	if err := protocol.WriteFrame(server, protocol.Frame{Type: protocol.FramePlanReady, Payload: protocol.EncodePlanReady(protocol.PlanReady{
		Window: 2, Bitmap: bitmap, InFlightBytes: uint64(sendSessionBytes), Encodings: 1,
	})}); err != nil {
		t.Fatal(err)
	}
	resent, err := protocol.ReadFrame(server)
	if err != nil {
		t.Fatal(err)
	}
	index, data, err := protocol.DecodeChunkData(resent.Payload)
	if err != nil || resent.Type != protocol.FrameChunkData || index != revisedFiles[0].Chunks[0].ChunkIndex || !bytes.Equal(data, []byte(actual)) {
		t.Fatalf("sender did not resend the materialized file bytes: frame=%d index=%d data=%q err=%v", resent.Type, index, data, err)
	}
	if err := protocol.WriteFrame(server, protocol.Frame{Type: protocol.FrameChunkAck, Payload: protocol.EncodeChunkAck(protocol.ChunkAck{Index: index, OK: true})}); err != nil {
		t.Fatal(err)
	}
	select {
	case err := <-done:
		if err != nil {
			t.Fatal(err)
		}
	case <-ctx.Done():
		t.Fatal(ctx.Err())
	}
	runtime.mu.Lock()
	final := runtime.data
	runtime.mu.Unlock()
	if len(final.PatchFiles) != 1 || final.PatchFiles[0].ID != "payload-0" || final.PatchedBytes != int64(len(actual)) {
		t.Fatalf("sender did not retain separate patch results: %+v", final)
	}
}
