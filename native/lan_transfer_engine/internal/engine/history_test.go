package engine

import (
	"encoding/json"
	"os"
	"path/filepath"
	"reflect"
	"sort"
	"testing"

	"flsteamlua/lan_transfer_engine/internal/model"
)

func addHistoryFixture(t *testing.T, instance *Engine, id, status string) *sessionRuntime {
	t.Helper()
	runtime := &sessionRuntime{data: model.Session{ID: id, Direction: "receive", Status: status, BundleID: "fixture"}}
	instance.sessions[id] = runtime
	if err := instance.persistSession(runtime); err != nil {
		t.Fatal(err)
	}
	return runtime
}

func historyClear(t *testing.T, instance *Engine, params string) map[string]any {
	t.Helper()
	result, err := instance.Execute("history.clear", json.RawMessage(params))
	if err != nil {
		t.Fatal(err)
	}
	return result.(map[string]any)
}

func TestClearHistoryRemovesOnlyTerminalMetadataAcrossRestart(t *testing.T) {
	directory := t.TempDir()
	instance, err := New(directory)
	if err != nil {
		t.Fatal(err)
	}
	defer instance.Close()
	terminal := []string{"completed", "failed", "rejected", "cancelled"}
	for _, status := range append(append([]string{}, terminal...), "paused", "queued", "transferring", "committing") {
		addHistoryFixture(t, instance, status, status)
	}
	protected := []string{
		filepath.Join(directory, "library", "steamapps", "common", "Fixture", "game.bin"),
		filepath.Join(directory, "library", "steamapps", ".flsteamlua", "incoming", "fixture", "state.json"),
		filepath.Join(directory, "trusted.json"),
	}
	for _, path := range protected {
		if err := os.MkdirAll(filepath.Dir(path), 0o700); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(path, []byte("keep"), 0o600); err != nil {
			t.Fatal(err)
		}
	}
	result := historyClear(t, instance, `{}`)
	removed := result["removedIds"].([]string)
	sort.Strings(terminal)
	if !reflect.DeepEqual(removed, terminal) {
		t.Fatalf("cleared active transfers or retained terminal history: %v", removed)
	}
	if result["revision"].(uint64) == 0 {
		t.Fatal("clear did not order its result after earlier session snapshots")
	}
	for _, id := range terminal {
		if instance.session(id) != nil {
			t.Fatalf("terminal session remains in memory: %s", id)
		}
		if _, err := os.Stat(instance.sessionStorePath(id)); !os.IsNotExist(err) {
			t.Fatalf("terminal session remains persisted: %s, %v", id, err)
		}
	}
	for _, path := range protected {
		if data, err := os.ReadFile(path); err != nil || string(data) != "keep" {
			t.Fatalf("clearing history altered transfer data: %s, %v", path, err)
		}
	}
	// The pairing sentinel is not a valid pairing database and is only checked above.
	if err := os.Remove(protected[2]); err != nil {
		t.Fatal(err)
	}
	restarted, err := New(directory)
	if err != nil {
		t.Fatal(err)
	}
	defer restarted.Close()
	if len(restarted.sessions) != 4 {
		t.Fatalf("history reappeared after restart: %+v", restarted.listSessions())
	}
}

func TestClearHistoryExplicitIDsAndEmptySelection(t *testing.T) {
	instance, err := New(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	defer instance.Close()
	addHistoryFixture(t, instance, "one", "failed")
	addHistoryFixture(t, instance, "two", "completed")
	addHistoryFixture(t, instance, "active", "paused")
	if removed := historyClear(t, instance, `{"sessionIds":[]}`)["removedIds"].([]string); len(removed) != 0 {
		t.Fatalf("an empty selection cleared records: %v", removed)
	}
	removed := historyClear(t, instance, `{"sessionIds":["one","active","missing"]}`)["removedIds"].([]string)
	if !reflect.DeepEqual(removed, []string{"one"}) || instance.session("two") == nil || instance.session("active") == nil {
		t.Fatalf("explicit selection cleared the wrong records: %v", removed)
	}
	if _, err := instance.Execute("history.clear", json.RawMessage(`{"sessionIds":"one"}`)); err == nil {
		t.Fatal("malformed IPC selection was accepted")
	}
}

func addHistoryBatch(t *testing.T, instance *Engine, id string, statuses ...string) []string {
	t.Helper()
	batch := &sendBatch{size: len(statuses), bundleID: "fixture"}
	for index, status := range statuses {
		memberID := id + ":" + string(rune('a'+index))
		member := persistedBatchMember{
			Data: model.Session{ID: memberID, BatchID: id, BatchSize: len(statuses), BundleID: "fixture", Direction: "send", Status: "queued", PeerID: memberID, PeerFingerprint: memberID},
			Peer: model.Peer{ID: memberID, Fingerprint: memberID},
		}
		batch.members = append(batch.members, member)
		batch.sessionIDs = append(batch.sessionIDs, memberID)
		runtime := &sessionRuntime{data: member.Data, peer: member.Peer}
		runtime.data.Status = status
		instance.sessions[memberID] = runtime
	}
	for _, memberID := range batch.sessionIDs {
		runtime := instance.sessions[memberID]
		runtime.batchMembers = batch.members
		if err := instance.persistSession(runtime); err != nil {
			t.Fatal(err)
		}
	}
	instance.batches[id] = batch
	return batch.sessionIDs
}

func TestClearHistoryKeepsBatchMembershipConsistent(t *testing.T) {
	directory := t.TempDir()
	instance, err := New(directory)
	if err != nil {
		t.Fatal(err)
	}
	defer instance.Close()
	finished := addHistoryBatch(t, instance, "finished", "completed", "failed")
	active := addHistoryBatch(t, instance, "active", "completed", "paused")
	params, _ := json.Marshal(map[string]any{"sessionIds": []string{finished[0], active[0]}})
	removed := historyClear(t, instance, string(params))["removedIds"].([]string)
	if !reflect.DeepEqual(removed, finished) || instance.batches["finished"] != nil || instance.session(active[0]) == nil {
		t.Fatalf("batch history was partially removed: %v", removed)
	}
	restarted, err := New(directory)
	if err != nil {
		t.Fatal(err)
	}
	defer restarted.Close()
	if len(restarted.sessions) != len(active) || restarted.batches["finished"] != nil || restarted.batches["active"] == nil {
		t.Fatalf("removed batch members reappeared after restart: %+v", restarted.listSessions())
	}
}

func TestClearHistoryBlocksLateWorkerPersistenceAndEvents(t *testing.T) {
	instance, err := New(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	defer instance.Close()
	runtime := addHistoryFixture(t, instance, "finished", "completed")
	runtime.done = make(chan struct{})
	old := instance.sessionSnapshot(runtime.data.ID)
	result := historyClear(t, instance, `{}`)
	if result["revision"].(uint64) <= old.Revision {
		t.Fatal("clear did not supersede the previous snapshot")
	}
	runtime.mu.Lock()
	lateResponse := instance.sessionSnapshotLocked(runtime)
	runtime.mu.Unlock()
	if lateResponse.ID != runtime.data.ID || lateResponse.Revision > result["revision"].(uint64) {
		t.Fatal("a late control response advanced the removed session revision")
	}
	if err := instance.persistSession(runtime); err != nil {
		t.Fatal(err)
	}
	instance.emitSession(runtime)
	if _, err := os.Stat(instance.sessionStorePath(runtime.data.ID)); !os.IsNotExist(err) {
		t.Fatalf("worker restored cleared metadata: %v", err)
	}
	select {
	case event := <-instance.Events():
		t.Fatalf("worker emitted a cleared session: %+v", event)
	default:
	}
}
