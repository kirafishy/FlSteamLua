package engine

import (
	"bytes"
	"context"
	"crypto/sha1"
	"encoding/hex"
	"os"
	"path/filepath"
	"testing"

	"flsteamlua/lan_transfer_engine/internal/model"
)

func TestPatchedReceiveReusesActualLocalContent(t *testing.T) {
	for _, content := range []string{"PATCHED!", "PATCHED-CONTENT-IS-LONGER"} {
		t.Run(content, func(t *testing.T) {
			f := newReceiverFixture(t, "original", "original", []fixtureChunk{{"original", 0}}, true)
			if err := os.WriteFile(filepath.Join(f.gameDir, "payload.bin"), []byte(content), 0o600); err != nil {
				t.Fatal(err)
			}
			value := patchedReceivePlan(content)
			r := prepareReceiverFixture(t, f, value)
			if !r.complete() || r.presentCount != 1 {
				t.Fatal("identical patched content still requires a network chunk")
			}
			if _, err := os.Stat(r.filePaths["payload"]); !os.IsNotExist(err) {
				t.Fatal("identical patched file was copied instead of reused in place")
			}
			if err := r.verifyFiles(context.Background()); err != nil {
				t.Fatal(err)
			}
			metrics := receiverCounters(r)
			if metrics.NetworkBytes != 0 || metrics.DiskBytes != 0 || metrics.InstalledBytes != int64(len(content)) {
				t.Fatalf("local patch reuse reports network or disk activity: %+v", metrics)
			}
		})
	}
}

func TestPatchedReceiveRejectsDifferentLocalContent(t *testing.T) {
	const wanted = "PATCHED!"
	for _, local := range []string{"WRONG!!!", "BAD", "WRONG-CONTENT-IS-LONGER"} {
		t.Run(local, func(t *testing.T) {
			f := newReceiverFixture(t, "original", "original", []fixtureChunk{{"original", 0}}, true)
			if err := os.WriteFile(filepath.Join(f.gameDir, "payload.bin"), []byte(local), 0o600); err != nil {
				t.Fatal(err)
			}
			r := prepareReceiverFixture(t, f, patchedReceivePlan(wanted))
			if r.has(0) || r.complete() || r.filePending["payload"] != 1 {
				t.Fatal("a different patch was trusted by its path or size")
			}
			if metrics := receiverCounters(r); metrics.NetworkBytes != 0 || metrics.InstalledBytes != 0 {
				t.Fatalf("invalid local patch advanced completion: %+v", metrics)
			}
		})
	}
}

func TestPatchedReceiveTriesOtherReferencesAfterCorruptCandidate(t *testing.T) {
	for _, corruptFirst := range []bool{false, true} {
		t.Run(map[bool]string{false: "valid-first", true: "corrupt-first"}[corruptFirst], func(t *testing.T) {
			const content = "PATCHED!"
			f := newReceiverFixture(t, "original", "original", []fixtureChunk{{"original", 0}}, true)
			if err := os.WriteFile(filepath.Join(f.gameDir, "payload.bin"), []byte(content), 0o600); err != nil {
				t.Fatal(err)
			}
			if err := os.WriteFile(filepath.Join(f.gameDir, "duplicate.bin"), []byte("WRONG!!!"), 0o600); err != nil {
				t.Fatal(err)
			}
			value := patchedReceivePlan(content)
			duplicate := value.Files[0]
			duplicate.ID, duplicate.RelativePath = "duplicate", "duplicate.bin"
			// Both destinations need the same chunk. A single-value index can
			// let a corrupt destination hide another valid source.
			value.Files = append(value.Files, duplicate)
			if corruptFirst {
				value.Files[0], value.Files[1] = value.Files[1], value.Files[0]
			}
			r := prepareReceiverFixture(t, f, value)
			if !r.complete() {
				t.Fatal("corrupt same-ID candidate hid another valid local reference")
			}
			if err := r.verifyFiles(context.Background()); err != nil {
				t.Fatal(err)
			}
			for _, file := range value.Files {
				data, err := os.ReadFile(r.filePaths[file.ID])
				if err != nil || !bytes.Equal(data, []byte(content)) {
					t.Fatalf("verified patch source was not copied to %s: %q, %v", file.RelativePath, data, err)
				}
			}
			if metrics := receiverCounters(r); metrics.NetworkBytes != 0 || metrics.InstalledBytes != 2*int64(len(content)) {
				t.Fatalf("local shared patch accounting differs: %+v", metrics)
			}
		})
	}
}

func patchedReceivePlan(content string) *model.Plan {
	sum := sha1.Sum([]byte(content))
	digest := hex.EncodeToString(sum[:])
	size := int64(len(content))
	return &model.Plan{
		ID: "patched-receive", AppID: 991, GameName: "Fixture", InstallDir: "Fixture",
		Files: []model.PlanFile{{
			ID: "payload", RelativePath: "payload.bin", Size: size, SHA1: digest,
			Category: "official", Selected: true,
			Chunks: []model.FileChunkRef{{ChunkIndex: 0, Offset: 0, Size: size}},
		}},
		Chunks: []model.Chunk{{ID: "f-" + digest, Size: size, SHA1: digest}},
	}
}
