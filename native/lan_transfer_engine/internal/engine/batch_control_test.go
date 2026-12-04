package engine

import (
	"testing"

	"flsteamlua/lan_transfer_engine/internal/model"
)

func TestBatchCancelPreservesTerminalResultsAndRetryPlan(t *testing.T) {
	instance, err := New(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	defer instance.Close()
	content := &model.Plan{ID: "batch-control-content"}
	statuses := []string{"completed", "failed", "rejected", "cancelled", "paused"}
	batch := &sendBatch{}
	for _, status := range statuses {
		batch.sessionIDs = append(batch.sessionIDs, status)
		instance.sessions[status] = &sessionRuntime{
			data: model.Session{ID: status, Direction: "send", BatchID: "batch:control", Status: status},
			plan: content,
		}
	}
	instance.batches["batch:control"] = batch
	result, err := instance.controlBatch("batch:control", "cancel")
	if err != nil || len(result.Errors) != 0 {
		t.Fatalf("cancel active batch members: %+v, %v", result, err)
	}
	for _, status := range statuses[:4] {
		if got := instance.sessionSnapshot(status).Status; got != status {
			t.Errorf("batch cancellation replaced terminal %s with %s", status, got)
		}
	}
	if instance.sessions["failed"].plan != content || instance.sessions["rejected"].plan != content {
		t.Error("batch cancellation discarded a terminal recipient's retry content")
	}
	if instance.sessionSnapshot("paused").Status != "cancelled" || instance.sessions["paused"].plan != nil {
		t.Error("batch cancellation did not stop the unfinished recipient")
	}
}
