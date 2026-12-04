package engine

import (
	"bytes"
	"context"
	"log"
	"os"
	"path/filepath"
	"strings"
	"syscall"
	"testing"

	"flsteamlua/lan_transfer_engine/internal/model"
	"flsteamlua/lan_transfer_engine/internal/plan"
)

func TestReceiverCompleteResumeSkipsGameFolderScan(t *testing.T) {
	f := newReceiverFixture(t, "hello", "hello", []fixtureChunk{{"hello", 0}}, true)
	value := plan.Filter(f.local, nil)
	value.Files = append(value.Files, model.PlanFile{
		ID: "empty", RelativePath: "empty.bin", Category: "official", Selected: true,
	})
	r := prepareReceiverFixture(t, f, value)
	if !r.complete() {
		t.Fatal("fixture did not prepare every chunk")
	}
	r.closeFiles()
	if err := os.Remove(r.filePaths["empty"]); err != nil {
		t.Fatal(err)
	}
	// An unrelated local extra is readable for metadata but locked for content
	// reads. A complete resume should use its persisted, reverified staging
	// chunk and must not scan game files to rebuild a local content index.
	extra := filepath.Join(f.gameDir, "unrelated-extra.bin")
	if err := os.WriteFile(extra, []byte("unrelated extra content"), 0o600); err != nil {
		t.Fatal(err)
	}
	extraPath, err := syscall.UTF16PtrFromString(extra)
	if err != nil {
		t.Fatal(err)
	}
	locked, err := syscall.CreateFile(extraPath, syscall.GENERIC_READ, 0, nil, syscall.OPEN_EXISTING, syscall.FILE_ATTRIBUTE_NORMAL, 0)
	if err != nil {
		t.Fatal(err)
	}
	defer syscall.CloseHandle(locked)
	if _, err := r.localChunkSources(context.Background()); err != nil {
		t.Fatalf("receiver unexpectedly indexed unrelated local game files: %v", err)
	}
	var logs bytes.Buffer
	previousOutput := log.Writer()
	log.SetOutput(&logs)
	defer log.SetOutput(previousOutput)
	count, err := r.buildPresent(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	if strings.Contains(logs.String(), "local chunk index unavailable") {
		t.Fatal("fully verified resume attempted an unnecessary local index")
	}
	if count != len(value.Chunks) || !r.complete() {
		t.Fatal("complete resume lost verified chunks")
	}
	if info, err := os.Stat(r.filePaths["empty"]); err != nil || info.Size() != 0 {
		t.Fatalf("skipping the content scan skipped empty-file preparation: %v", err)
	}
	for id, remaining := range r.filePending {
		if remaining != 0 {
			t.Fatalf("complete resume left file %s pending: %d", id, remaining)
		}
	}
	r.session.mu.Lock()
	snapshot := r.session.data
	r.session.mu.Unlock()
	if snapshot.InstalledFiles != len(value.Files) || snapshot.InstalledBytes != selectedBytes(value) {
		t.Fatalf("complete resume skipped preparation counters: %+v", snapshot)
	}
}

func TestReceiverResumeRechecksSecondSharedChunkReference(t *testing.T) {
	f := newReceiverFixture(t, "BAD!!", "hello", []fixtureChunk{{"hello", 0}}, true)
	value := plan.Filter(f.local, nil)
	duplicate := value.Files[0]
	duplicate.ID = "second-copy"
	duplicate.RelativePath = "second.bin"
	value.Files = append(value.Files, duplicate)
	r := prepareReceiverFixture(t, f, value)
	index := int(value.Files[0].Chunks[0].ChunkIndex)
	if err := r.writeChunk(index, []byte("hello")); err != nil {
		t.Fatal(err)
	}
	r.set(index)
	if err := r.saveState(); err != nil {
		t.Fatal(err)
	}
	r.closeFiles()
	if err := os.WriteFile(r.filePaths[duplicate.ID], []byte("WRONG"), 0o600); err != nil {
		t.Fatal(err)
	}
	if _, err := r.buildPresent(context.Background()); err != nil {
		t.Fatal(err)
	}
	if !r.has(index) || !r.complete() {
		t.Fatal("verified shared staging content was not reused after repairing the damaged copy")
	}
	for _, file := range value.Files {
		if file.Category == "depotManifest" {
			continue
		}
		content, err := os.ReadFile(r.filePaths[file.ID])
		if err != nil || string(content) != "hello" {
			t.Fatalf("shared chunk did not restore destination %s: content=%q err=%v", file.RelativePath, content, err)
		}
	}
	for id, remaining := range r.filePending {
		if remaining != 0 {
			t.Fatalf("verified repaired chunk left file %s pending: %d", id, remaining)
		}
	}
}
