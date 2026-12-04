package engine

import (
	"encoding/json"
	"testing"
	"time"

	"flsteamlua/lan_transfer_engine/internal/model"
)

func TestSessionSnapshotRevisionsOrderEventAndRPC(t *testing.T) {
	for _, eventFirst := range []bool{true, false} {
		name := "old RPC then new event"
		if eventFirst {
			name = "old event then new RPC"
		}
		t.Run(name, func(t *testing.T) {
			instance, err := New(t.TempDir())
			if err != nil {
				t.Fatal(err)
			}
			defer instance.Close()
			runtime := &sessionRuntime{lastAt: time.Now(), data: model.Session{
				ID: "send:snapshot", Direction: "send", Status: "queued", TotalBytes: 4096,
			}}
			instance.sessions[runtime.data.ID] = runtime
			var older, newer model.Session
			if eventFirst {
				instance.emitSession(runtime)
				older = nextSessionSnapshotEvent(t, instance)
				instance.markSessionCompleted(runtime)
				newer = instance.sessionSnapshot(runtime.data.ID)
			} else {
				older = instance.sessionSnapshot(runtime.data.ID)
				instance.markSessionCompleted(runtime)
				newer = nextSessionSnapshotEvent(t, instance)
			}
			if older.Revision == 0 || newer.Revision <= older.Revision || older.Status != "queued" || newer.Status != "completed" {
				t.Fatalf("out-of-order IPC deliveries cannot distinguish snapshots: older=%+v newer=%+v", older, newer)
			}
			encoded, err := json.Marshal(newer)
			if err != nil {
				t.Fatal(err)
			}
			var wire struct {
				Revision uint64 `json:"revision"`
			}
			if err := json.Unmarshal(encoded, &wire); err != nil || wire.Revision != newer.Revision {
				t.Fatalf("session revision missing from IPC JSON: %s, %v", encoded, err)
			}
		})
	}
}

func TestSessionSnapshotRevisionsCoverListBatchAndTerminalControl(t *testing.T) {
	instance, err := New(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	defer instance.Close()
	runtime := &sessionRuntime{data: model.Session{ID: "send:snapshot", Direction: "send", Status: "completed"}}
	instance.sessions[runtime.data.ID] = runtime
	first := instance.sessionSnapshot(runtime.data.ID)
	listed := instance.listSessions()["sessions"].([]model.Session)[0]
	batched := instance.batchSnapshots([]*sessionRuntime{runtime})[0]
	unchanged, err := instance.stopSession(runtime.data.ID, "cancelled")
	if err != nil {
		t.Fatal(err)
	}
	terminal := unchanged.(model.Session)
	if first.Revision == 0 || listed.Revision <= first.Revision || batched.Revision <= listed.Revision || terminal.Revision <= batched.Revision {
		t.Fatalf("some IPC return path reused a stale revision: direct=%d listed=%d batched=%d terminal=%d", first.Revision, listed.Revision, batched.Revision, terminal.Revision)
	}
	if terminal.Status != "completed" {
		t.Fatal("terminal control changed the completed snapshot")
	}
	// An accepted retry may replace a receiving runtime with the same ID. Its
	// next snapshot must still supersede the former runtime in this engine.
	replacement := &sessionRuntime{data: model.Session{ID: runtime.data.ID, Direction: "receive", Status: "waitingForApproval"}}
	instance.sessions[runtime.data.ID] = replacement
	replaced := instance.sessionSnapshot(runtime.data.ID)
	if replaced.Revision <= terminal.Revision || replaced.Status != "waitingForApproval" {
		t.Fatalf("runtime replacement reset snapshot ordering: old=%+v new=%+v", terminal, replaced)
	}
}

func TestSessionSnapshotRevisionsAllowRetryToReturnToQueued(t *testing.T) {
	instance, err := New(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	defer instance.Close()
	value := transferFixturePlan(t, instance, 1)
	runtime := &sessionRuntime{plan: value, peer: model.Peer{ID: "peer"}, lastAt: time.Now(), data: model.Session{
		ID: "send:retry-snapshot", BundleID: value.ID, Direction: "send", Status: "rejected",
	}}
	instance.sessions[runtime.data.ID] = runtime
	instance.emitSession(runtime)
	refused := nextSessionSnapshotEvent(t, instance)
	if _, err := instance.resumeSession(runtime.data.ID); err != nil {
		t.Fatal(err)
	}
	// launchSend publishes queued synchronously before any connection work.
	queued := nextSessionSnapshotEvent(t, instance)
	if refused.Status != "rejected" || queued.Status != "queued" || queued.Revision <= refused.Revision {
		t.Fatalf("legitimate terminal-to-queued retry looks stale: refused=%+v queued=%+v", refused, queued)
	}
	awaitBatchWorkerStopped(t, instance, runtime.data.ID)
}

func nextSessionSnapshotEvent(t *testing.T, instance *Engine) model.Session {
	t.Helper()
	select {
	case event := <-instance.Events():
		if event.Name != "session.updated" {
			t.Fatalf("expected session snapshot event, got %q", event.Name)
		}
		return event.Data.(model.Session)
	case <-time.After(time.Second):
		t.Fatal("session snapshot event was not emitted")
		return model.Session{}
	}
}
