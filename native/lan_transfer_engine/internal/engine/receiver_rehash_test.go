package engine

import (
	"bytes"
	"context"
	"crypto/sha1"
	"crypto/sha256"
	"encoding/hex"
	"fmt"
	"os"
	"path/filepath"
	"testing"
	"time"

	"flsteamlua/lan_transfer_engine/internal/model"
	"flsteamlua/lan_transfer_engine/internal/plan"
	"flsteamlua/lan_transfer_engine/internal/protocol"
)

func TestReceiverRehashRevisionRoundTrip(t *testing.T) {
	const bundleID = "rehash-bundle"
	const expected = "original"
	actual := []byte("PATCHED!")
	sender, receiver, library, luaRoot := newTransferPair(t)
	root := t.TempDir()
	f := receiverFixture{
		root: root, library: library, luaRoot: luaRoot, engine: receiver,
		gameDir: filepath.Join(library, "steamapps", "common", "Fixture"),
	}
	if err := os.MkdirAll(f.gameDir, 0o700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(f.gameDir, "payload.bin"), []byte("WRONG!!!"), 0o600); err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	client, server, closeTransport := senderProgressTLSPair(t, ctx, sender, receiver)
	defer closeTransport()

	manifestSHA := sha1.Sum([]byte(expected))
	initial := &model.Plan{
		ID: bundleID, AppID: 991, GameName: "Fixture", InstallDir: "Fixture",
		ManifestAvailable: true,
		Files: []model.PlanFile{{
			ID: "payload", RelativePath: "payload.bin", Size: int64(len(expected)),
			SHA1: hex.EncodeToString(manifestSHA[:]), Category: "official", Selected: true,
			SourceUnverified: true, ExpectedSize: int64(len(expected)),
			Chunks: []model.FileChunkRef{{ChunkIndex: 0, Offset: 0, Size: int64(len(expected))}},
		}},
		Chunks: []model.Chunk{{ID: "manifest-payload", Size: int64(len(expected)), SHA1: hex.EncodeToString(manifestSHA[:])}},
	}
	runtime := &sessionRuntime{data: model.Session{
		ID: "receiver-rehash", Direction: "receive", Status: "transferring",
		TotalBytes: selectedBytes(initial), TotalChunks: len(initial.Chunks), TotalFiles: len(initial.Files),
	}}
	r, err := receiver.prepareIncoming(runtime, &peerConn{conn: server}, model.OfferSummary{
		BundleID: bundleID, AppID: initial.AppID, FileCount: len(initial.Files), ChunkCount: len(initial.Chunks),
	}, f.library, f.luaRoot)
	if err != nil {
		t.Fatal(err)
	}
	r.plan = initial
	if err := r.validatePlan(); err != nil {
		t.Fatal(err)
	}
	if err := r.prepareStaging(); err != nil {
		t.Fatal(err)
	}
	// Both a manifest-valid installed copy and an old matching bitmap must not
	// make an unverified initial source look complete. This is the equal-size
	// patched-game case: only the sender knows whether these official bytes are
	// actually present at its source.
	if err := os.WriteFile(r.targetPaths["payload"], []byte(expected), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(r.stagingRoot, "state.id"), []byte(initial.ID), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(r.stagingRoot, "state.bits"), []byte{1}, 0o600); err != nil {
		t.Fatal(err)
	}
	if present, err := r.buildPresent(ctx); err != nil || present != 0 {
		t.Fatalf("unverified manifest chunk was reused from the target or old bitmap: present=%d err=%v", present, err)
	}
	defer r.closeFiles()

	receiveDone := make(chan error, 1)
	go func() { receiveDone <- r.receiveData(ctx) }()
	if err := client.write(protocol.Frame{Type: protocol.FrameChunkData, Payload: protocol.EncodeChunkData(0, actual)}); err != nil {
		t.Fatal(err)
	}
	requestFrame, err := client.read()
	if err != nil {
		t.Fatal(err)
	}
	request, err := protocol.DecodeFileRehashRequest(requestFrame.Payload)
	if requestFrame.Type != protocol.FrameRehashRequest || err != nil || request.Index != 0 ||
		len(request.FileIDs) != 1 || request.FileIDs[0] != "payload" {
		t.Fatalf("receiver did not request the affected file first: frame=%d request=%+v err=%v", requestFrame.Type, request, err)
	}
	ackFrame, err := client.read()
	if err != nil {
		t.Fatal(err)
	}
	ack, err := protocol.DecodeChunkAck(ackFrame.Payload)
	if ackFrame.Type != protocol.FrameChunkAck || err != nil || ack.OK || ack.Index != 0 || ack.Message != "rehash requested" {
		t.Fatalf("rehash request was not paired with its recoverable negative ACK: frame=%d ack=%+v err=%v", ackFrame.Type, ack, err)
	}
	if r.has(0) {
		t.Fatal("mismatched bytes were recorded as present")
	}
	if _, err := os.Stat(r.filePaths["payload"]); !os.IsNotExist(err) {
		t.Fatalf("mismatched bytes were staged before the revised plan: %v", err)
	}

	actualSHA1 := sha1.Sum(actual)
	actualSHA256 := sha256.Sum256(actual)
	patched := &model.Plan{
		ID: "rehash-revised", AppID: initial.AppID, GameName: initial.GameName,
		InstallDir: initial.InstallDir, ManifestAvailable: initial.ManifestAvailable,
		Files: []model.PlanFile{{
			ID: "payload", RelativePath: "payload.bin", Size: int64(len(actual)),
			SHA1: hex.EncodeToString(actualSHA1[:]), SHA256: hex.EncodeToString(actualSHA256[:]),
			Category: "patched", Selected: true, ExpectedSize: int64(len(expected)), PatchReason: "checksum",
			Chunks: []model.FileChunkRef{{ChunkIndex: 0, Offset: 0, Size: int64(len(actual))}},
		}},
		Chunks: []model.Chunk{{ID: fmt.Sprintf("f-%x-payload-0", actualSHA1), Size: int64(len(actual)), SHA1: hex.EncodeToString(actualSHA1[:])}},
	}
	if err := plan.Validate(patched); err != nil {
		t.Fatal(err)
	}
	start := protocol.PlanStart{
		PlanID: patched.ID, BundleID: bundleID, AppID: patched.AppID, GameName: patched.GameName,
		InstallDir: patched.InstallDir, ManifestAvailable: patched.ManifestAvailable,
		TotalBytes: selectedBytes(patched), FileCount: len(patched.Files), ChunkCount: len(patched.Chunks),
	}
	for _, frame := range []protocol.Frame{
		{Type: protocol.FramePlanStart, Payload: protocol.EncodePlanStart(start)},
		{Type: protocol.FramePlanFiles, Payload: protocol.EncodePlanFiles(patched.Files)},
		{Type: protocol.FramePlanChunks, Payload: protocol.EncodePlanChunks(patched.Chunks)},
		{Type: protocol.FramePlanEnd},
	} {
		if err := client.write(frame); err != nil {
			t.Fatal(err)
		}
	}
	readyFrame, err := client.read()
	if err != nil {
		t.Fatal(err)
	}
	ready, err := protocol.DecodePlanReady(readyFrame.Payload)
	if readyFrame.Type != protocol.FramePlanReady || err != nil || len(ready.Bitmap) != 1 || ready.Bitmap[0]&1 != 0 {
		t.Fatalf("receiver did not accept a clean plan revision: frame=%d ready=%+v err=%v", readyFrame.Type, ready, err)
	}
	if r.plan.ID != patched.ID || r.plan.Files[0].Category != "patched" {
		t.Fatalf("receiver kept the old official expectation after revision: %+v", r.plan.Files[0])
	}

	if err := client.write(protocol.Frame{Type: protocol.FrameChunkData, Payload: protocol.EncodeChunkData(0, actual)}); err != nil {
		t.Fatal(err)
	}
	verifiedFrame, err := client.read()
	if err != nil {
		t.Fatal(err)
	}
	verifiedAck, err := protocol.DecodeChunkAck(verifiedFrame.Payload)
	if verifiedFrame.Type != protocol.FrameChunkAck || err != nil || !verifiedAck.OK || verifiedAck.Index != 0 {
		t.Fatalf("receiver rejected the verified replacement chunk: frame=%d ack=%+v err=%v", verifiedFrame.Type, verifiedAck, err)
	}
	if err := client.write(protocol.Frame{Type: protocol.FrameFinish, Payload: protocol.EncodeFinish(protocol.Finish{Status: "finish"})}); err != nil {
		t.Fatal(err)
	}
	finishFrame, err := client.read()
	if err != nil {
		t.Fatal(err)
	}
	finish, err := protocol.DecodeFinish(finishFrame.Payload)
	if finishFrame.Type != protocol.FrameFinishResult || err != nil || finish.Status != "received" {
		t.Fatalf("receiver did not verify and accept revised file bytes: frame=%d finish=%+v err=%v", finishFrame.Type, finish, err)
	}
	if err := <-receiveDone; err != nil {
		t.Fatal(err)
	}
	staged, err := os.ReadFile(r.filePaths["payload"])
	if err != nil || !bytes.Equal(staged, actual) {
		t.Fatalf("revised bytes were not staged: got %q err=%v", staged, err)
	}
	if !r.complete() {
		t.Fatal("revised plan did not complete")
	}
}

func TestValidatePlanRevisionRejectsUnrequestedChanges(t *testing.T) {
	old := &model.Plan{
		ID: "old-plan", AppID: 1, GameName: "Fixture", InstallDir: "Fixture",
		Files: []model.PlanFile{
			{ID: "requested", RelativePath: "a.bin", Size: 4, SHA1: hex.EncodeToString(sha1Sum("same")), Category: "official", Selected: true, SourceUnverified: true, ExpectedSize: 4, Chunks: []model.FileChunkRef{{ChunkIndex: 0, Size: 4}}},
			{ID: "other", RelativePath: "b.bin", Size: 4, SHA1: hex.EncodeToString(sha1Sum("keep")), Category: "official", Selected: true, Chunks: []model.FileChunkRef{{ChunkIndex: 1, Size: 4}}},
		},
		Chunks: []model.Chunk{{ID: "a", Size: 4, SHA1: hex.EncodeToString(sha1Sum("same"))}, {ID: "b", Size: 4, SHA1: hex.EncodeToString(sha1Sum("keep"))}},
	}
	requested := map[string]bool{"requested": true}
	patchedSHA := sha1Sum("edit")
	valid := &model.Plan{
		ID: "new-plan", AppID: old.AppID, GameName: old.GameName, InstallDir: old.InstallDir,
		Files: []model.PlanFile{
			{ID: "requested", RelativePath: "a.bin", Size: 4, SHA1: hex.EncodeToString(patchedSHA), SHA256: hex.EncodeToString(sha256Sum("edit")), Category: "patched", Selected: true, ExpectedSize: 4, PatchReason: "checksum", Chunks: []model.FileChunkRef{{ChunkIndex: 0, Size: 4}}},
			{ID: "other", RelativePath: "b.bin", Size: 4, SHA1: hex.EncodeToString(sha1Sum("keep")), Category: "official", Selected: true, Chunks: []model.FileChunkRef{{ChunkIndex: 1, Size: 4}}},
		},
		Chunks: []model.Chunk{{ID: "patched-a", Size: 4, SHA1: hex.EncodeToString(patchedSHA)}, {ID: "b", Size: 4, SHA1: hex.EncodeToString(sha1Sum("keep"))}},
	}
	if err := validatePlanRevision(old, valid, requested); err != nil {
		t.Fatalf("valid requested file rewrite was rejected: %v", err)
	}
	changed := *valid
	changed.Files = append([]model.PlanFile(nil), valid.Files...)
	changed.Files[1].SHA1 = hex.EncodeToString(sha1Sum("lost"))
	changed.Chunks = append([]model.Chunk(nil), valid.Chunks...)
	changed.Chunks[1].SHA1 = hex.EncodeToString(sha1Sum("lost"))
	if err := validatePlanRevision(old, &changed, requested); err == nil {
		t.Fatal("revision changed an unrequested file")
	}
}

func sha1Sum(value string) []byte {
	sum := sha1.Sum([]byte(value))
	return sum[:]
}

func sha256Sum(value string) []byte {
	sum := sha256.Sum256([]byte(value))
	return sum[:]
}
