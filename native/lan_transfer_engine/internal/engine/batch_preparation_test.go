package engine

import (
	"context"
	"errors"
	"os"
	"path/filepath"
	"testing"

	"flsteamlua/lan_transfer_engine/internal/model"
	"flsteamlua/lan_transfer_engine/internal/plan"
)

func TestBatchPreparationCanRetryAfterFilePreparationFailure(t *testing.T) {
	instance, err := New(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	defer instance.Close()

	sourcePath := filepath.Join(instance.dataDir, "patched.bin")
	if err := os.WriteFile(sourcePath, []byte("patched content"), 0o600); err != nil {
		t.Fatal(err)
	}
	initial := &model.Plan{
		ID: "batch-retry", AppID: 777, InstallDir: "Fixture",
		Files: []model.PlanFile{{
			ID: "patched", RelativePath: "payload.bin", SourcePath: sourcePath,
			Size: int64(len("patched content")), Category: "patched", Selected: true,
			HashPending: true, PatchReason: "size",
		}},
	}
	runtime := &sessionRuntime{plan: initial, basePlan: initial, data: model.Session{
		ID: "send:retry-prepare", BatchID: "batch:retry-prepare", BundleID: initial.ID,
		Direction: "send", Status: "queued",
	}}
	batch := &sendBatch{bundleID: initial.ID, sessionIDs: []string{runtime.data.ID}, plan: initial}
	instance.sessions[runtime.data.ID] = runtime
	instance.batches[runtime.data.BatchID] = batch

	preparationFailure := errors.New("temporary file read failure")
	prepareCalls := 0
	instance.prepareFile = func(ctx context.Context, file model.PlanFile) (plan.PreparedFile, error) {
		prepareCalls++
		if prepareCalls == 1 {
			return plan.PreparedFile{}, preparationFailure
		}
		return plan.PrepareFile(ctx, file)
	}

	if _, err := instance.prepareBatchPlan(context.Background(), runtime, initial); !errors.Is(err, preparationFailure) {
		t.Fatalf("first preparation should return the source failure, got %v", err)
	}
	if batch.preparation != nil {
		t.Fatal("failed preparation remained memoized and would block a retry")
	}
	prepared, err := instance.prepareBatchPlan(context.Background(), runtime, initial)
	if err != nil {
		t.Fatalf("retry after preparation failure: %v", err)
	}
	if prepareCalls != 2 {
		t.Fatalf("preparation callback count = %d, want one failed attempt and one retry", prepareCalls)
	}
	if len(prepared.Files) != 1 || prepared.Files[0].HashPending || prepared.Files[0].SHA1 == "" || len(prepared.Chunks) == 0 {
		t.Fatalf("retry did not return a materialized plan: %+v", prepared)
	}
}

func TestBatchRestoreKeepsPerSessionRevisionPlans(t *testing.T) {
	root := t.TempDir()
	original, err := New(root)
	if err != nil {
		t.Fatal(err)
	}
	basePlan := transferFixturePlan(t, original, 1)
	preparedBasePlan := *basePlan
	preparedBasePlan.Files = append([]model.PlanFile(nil), basePlan.Files...)
	preparedBasePlan.Chunks = append([]model.Chunk(nil), basePlan.Chunks...)
	preparedBasePlan.ID = basePlan.ID

	const batchID = "batch:revision-restore"
	peers := []model.Peer{
		{ID: "peer-a", Fingerprint: "fingerprint-a"},
		{ID: "peer-b", Fingerprint: "fingerprint-b"},
	}
	ids := []string{"send:revision-a", "send:revision-b"}
	members := make([]persistedBatchMember, len(ids))
	for index, id := range ids {
		members[index] = persistedBatchMember{
			Data: model.Session{
				ID: id, BatchID: batchID, BatchSize: len(ids), BundleID: basePlan.ID,
				Direction: "send", PeerID: peers[index].ID, PeerFingerprint: peers[index].Fingerprint,
				Status: "queued",
			},
			Peer: peers[index],
		}
	}
	for index, id := range ids {
		revision := *basePlan
		revision.ID = "revision-plan-" + string(rune('a'+index))
		runtime := &sessionRuntime{
			data: model.Session{
				ID: id, BatchID: batchID, BatchSize: len(ids), BundleID: basePlan.ID,
				Direction: "send", PeerID: peers[index].ID, PeerFingerprint: peers[index].Fingerprint,
				Status: "paused",
			},
			plan: &revision, basePlan: basePlan, preparedBasePlan: &preparedBasePlan,
			peer: peers[index], batchMembers: members,
		}
		if err := original.persistSession(runtime); err != nil {
			t.Fatalf("persist child %s: %v", id, err)
		}
	}
	original.Close()

	restored, err := New(root)
	if err != nil {
		t.Fatalf("restore batch: %v", err)
	}
	defer restored.Close()

	first := restored.session(ids[0])
	second := restored.session(ids[1])
	if first == nil || second == nil {
		t.Fatal("restoration lost a batch child")
	}
	if first.plan == nil || second.plan == nil || first.plan.ID != "revision-plan-a" || second.plan.ID != "revision-plan-b" {
		t.Fatalf("restoration replaced a child's revision with a shared plan: first=%v second=%v", planID(first.plan), planID(second.plan))
	}
	if first.plan == second.plan {
		t.Fatal("distinct child revisions became one shared plan pointer")
	}
	batch := restored.batches[batchID]
	if batch == nil || batch.plan == nil || batch.plan.ID != basePlan.ID || batch.plan == first.plan || batch.plan == second.plan {
		t.Fatalf("batch base plan was replaced by a child revision: %+v", batch)
	}
	if batch.preparedPlan == nil || batch.preparedPlan.ID != basePlan.ID ||
		batch.preparedPlan == first.plan || batch.preparedPlan == second.plan {
		t.Fatalf("shared prepared baseline was replaced by a child revision: %+v", batch.preparedPlan)
	}
}

func planID(value *model.Plan) string {
	if value == nil {
		return "<nil>"
	}
	return value.ID
}
