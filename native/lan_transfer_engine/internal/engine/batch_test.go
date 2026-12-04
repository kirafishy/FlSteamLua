package engine

import (
	"bytes"
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"testing"

	"flsteamlua/lan_transfer_engine/internal/identity"
	"flsteamlua/lan_transfer_engine/internal/model"
)

type batchFixtureResult struct {
	BatchID  string          `json:"batchId"`
	BundleID string          `json:"bundleId"`
	Sessions []model.Session `json:"sessions"`
}

func TestSendBatchParallelRecipients(t *testing.T) {
	for _, count := range []int{1, 2, 4} {
		t.Run(fmt.Sprint(count), func(t *testing.T) {
			sender, targets := newBatchTargets(t, count)
			value := transferFixturePlan(t, sender, 8)
			peerIDs := make([]string, 0, count)
			for _, target := range targets {
				peerIDs = append(peerIDs, target.peerID)
			}
			// Two discovery entries for one fingerprint still represent one PC.
			alias := sender.peers[peerIDs[0]]
			alias.ID = "receiver-alias"
			sender.peers[alias.ID] = alias
			peerIDs = append(peerIDs, alias.ID)
			result, err := sender.Execute("send.batch.start", mustJSON(t, map[string]any{
				"planId": value.ID, "peerIds": peerIDs,
			}))
			if err != nil {
				t.Fatal(err)
			}
			var batch batchFixtureResult
			if err := json.Unmarshal(mustJSON(t, result), &batch); err != nil {
				t.Fatal(err)
			}
			if batch.BatchID == "" || batch.BundleID == "" || len(batch.Sessions) != count {
				t.Fatalf("batch did not create one child per device: %+v", batch)
			}
			var shared *model.Plan
			seen := make(map[string]bool)
			for _, child := range batch.Sessions {
				if child.BatchID != batch.BatchID || child.BatchSize != count || child.BundleID != batch.BundleID {
					t.Fatalf("child lost its fixed batch relationship: %+v", child)
				}
				if child.ID == "send:"+batch.BundleID || seen[child.ID] {
					t.Fatalf("child session ID is derived only from content or duplicated: %q", child.ID)
				}
				seen[child.ID] = true
				runtime := sender.session(child.ID)
				runtime.mu.Lock()
				if shared == nil {
					shared = runtime.plan
				} else if runtime.plan != shared {
					t.Error("batch children did not share the frozen plan")
				}
				runtime.mu.Unlock()
			}
			if sender.plans[value.ID] != nil {
				t.Fatal("started batch retained an unowned preparation plan")
			}
			for _, target := range targets {
				offer := waitForOffer(t, target.receiver)
				if !seen[offer.SessionID] || offer.BundleID != batch.BundleID {
					t.Fatalf("receiver got a different child or content: %+v", offer)
				}
				if _, err := target.receiver.acceptOffer(offer.SessionID, target.library, target.lua, false); err != nil {
					t.Fatal(err)
				}
			}
			want, err := os.ReadFile(value.Files[0].SourcePath)
			if err != nil {
				t.Fatal(err)
			}
			for index, target := range targets {
				id := batch.Sessions[index].ID
				final := awaitTransfer(t, sender, id, func(s model.Session) bool { return s.Status == "completed" || s.Status == "failed" })
				if final.Status != "completed" {
					t.Fatalf("batch child failed: %+v", final)
				}
				installed := awaitTransfer(t, target.receiver, id, func(s model.Session) bool { return s.Status == "completed" || s.Status == "failed" })
				if installed.Status != "completed" {
					t.Fatalf("receiver did not independently install: %+v", installed)
				}
				got, err := os.ReadFile(filepath.Join(target.library, "steamapps", "common", "Fixture", "payload.bin"))
				if err != nil || !bytes.Equal(got, want) {
					t.Fatalf("receiver %d has different content: %v", index, err)
				}
			}
		})
	}
}

func TestSendBatchLateApprovalAndCancelStayIndependent(t *testing.T) {
	sender, targets := newBatchTargets(t, 2)
	value := transferFixturePlan(t, sender, 8)
	batch, err := sender.startSendBatch(value.ID, []string{targets[0].peerID, targets[1].peerID}, nil)
	if err != nil {
		t.Fatal(err)
	}
	first := waitForOffer(t, targets[0].receiver)
	second := waitForOffer(t, targets[1].receiver)
	if _, err := targets[0].receiver.acceptOffer(first.SessionID, targets[0].library, targets[0].lua, false); err != nil {
		t.Fatal(err)
	}
	completed := awaitTransfer(t, sender, first.SessionID, func(s model.Session) bool { return s.Status == "completed" || s.Status == "failed" })
	if completed.Status != "completed" {
		t.Fatalf("approved device waited for the second decision: %+v", completed)
	}
	if sender.sessionSnapshot(second.SessionID).Status != "waitingForApproval" {
		t.Fatal("unapproved device advanced without its own decision")
	}
	if _, err := sender.controlBatch(batch.BatchID, "pause"); err != nil {
		t.Fatal(err)
	}
	if sender.sessionSnapshot(first.SessionID).Status != "completed" || sender.sessionSnapshot(second.SessionID).Status != "paused" {
		t.Fatal("batch pause changed a completed child or lost the pending child")
	}
	resumed, err := sender.controlBatch(batch.BatchID, "resume")
	if err != nil || len(resumed.Errors) != 0 {
		t.Fatalf("batch resume failed: %+v, %v", resumed, err)
	}
	secondAgain := waitForOffer(t, targets[1].receiver)
	if secondAgain.SessionID != second.SessionID {
		t.Fatal("batch resume allocated a different child session ID")
	}
	if _, err := sender.cancelSession(second.SessionID); err != nil {
		t.Fatal(err)
	}
	if sender.sessionSnapshot(first.SessionID).Status != "completed" || sender.sessionSnapshot(second.SessionID).Status != "cancelled" {
		t.Fatal("one-device cancellation changed the successful device")
	}
	cancelled, err := sender.controlBatch(batch.BatchID, "cancel")
	if err != nil || len(cancelled.Errors) != 0 || len(cancelled.Sessions) != 2 {
		t.Fatalf("batch cancellation lost per-device results: %+v, %v", cancelled, err)
	}
	if sender.sessionSnapshot(first.SessionID).Status != "completed" {
		t.Fatal("batch cancellation revoked an already completed device")
	}
}

func TestSendBatchRejectedDeviceDoesNotFailAcceptedDevice(t *testing.T) {
	sender, targets := newBatchTargets(t, 2)
	value := transferFixturePlan(t, sender, 8)
	batch, err := sender.startSendBatch(value.ID, []string{targets[0].peerID, targets[1].peerID}, nil)
	if err != nil {
		t.Fatal(err)
	}
	accepted := waitForOffer(t, targets[0].receiver)
	rejected := waitForOffer(t, targets[1].receiver)
	if _, err := targets[1].receiver.rejectOffer(rejected.SessionID, "declined by receiver"); err != nil {
		t.Fatal(err)
	}
	if _, err := targets[0].receiver.acceptOffer(accepted.SessionID, targets[0].library, targets[0].lua, false); err != nil {
		t.Fatal(err)
	}
	first := awaitTransfer(t, sender, accepted.SessionID, func(s model.Session) bool { return s.Status == "completed" || s.Status == "failed" })
	second := awaitTransfer(t, sender, rejected.SessionID, func(s model.Session) bool { return s.Status == "rejected" || s.Status == "failed" })
	if first.Status != "completed" || second.Status != "rejected" || second.Message != "declined by receiver" {
		t.Fatalf("device decisions were not independent: accepted=%+v rejected=%+v", first, second)
	}
	for _, child := range batch.Sessions {
		awaitBatchWorkerStopped(t, sender, child.ID)
	}
	sender.mu.Lock()
	retained := sender.batches[batch.BatchID].plan
	sender.mu.Unlock()
	if retained != nil {
		t.Fatal("terminal batch kept its batch-level plan owner")
	}
}

func TestSendBatchRejectedDeviceRetriesAfterRestart(t *testing.T) {
	sender, targets := newBatchTargets(t, 2)
	value := transferFixturePlan(t, sender, 8)
	batch, err := sender.startSendBatchWithOptions(value.ID, []string{targets[0].peerID, targets[1].peerID}, nil, true)
	if err != nil {
		t.Fatal(err)
	}
	first := waitForOffer(t, targets[0].receiver)
	second := waitForOffer(t, targets[1].receiver)
	if _, err := targets[0].receiver.acceptOffer(first.SessionID, targets[0].library, targets[0].lua, false); err != nil {
		t.Fatal(err)
	}
	if _, err := targets[1].receiver.rejectOffer(second.SessionID, "declined"); err != nil {
		t.Fatal(err)
	}
	awaitTransfer(t, sender, first.SessionID, func(s model.Session) bool { return s.Status == "completed" })
	awaitTransfer(t, sender, second.SessionID, func(s model.Session) bool { return s.Status == "rejected" })
	awaitBatchWorkerStopped(t, sender, first.SessionID)
	awaitBatchWorkerStopped(t, sender, second.SessionID)
	sender.Close()
	restored, err := New(sender.dataDir)
	if err != nil {
		t.Fatal(err)
	}
	defer restored.Close()
	restored.identity, restored.config = sender.identity, sender.config
	retry := restored.session(second.SessionID)
	if retry == nil || retry.plan == nil || !retry.data.CompressionEnabled {
		t.Fatal("refused recipient lost its retry content or compression option after restart")
	}
	if _, err := restored.resumeSession(second.SessionID); err != nil {
		t.Fatal(err)
	}
	if restored.sessionSnapshot(second.SessionID).Status == "rejected" {
		t.Fatal("retry did not leave the refused state")
	}
	again := waitForOffer(t, targets[1].receiver)
	if again.SessionID != second.SessionID || again.BundleID != batch.BundleID {
		t.Fatal("refused-device retry changed the fixed batch identity")
	}
	if _, err := targets[1].receiver.acceptOffer(again.SessionID, targets[1].library, targets[1].lua, false); err != nil {
		t.Fatal(err)
	}
	final := awaitTransfer(t, restored, second.SessionID, func(s model.Session) bool { return s.Status == "completed" || s.Status == "failed" })
	if final.Status != "completed" || final.RawNetworkBytes != final.TotalBytes || final.NetworkBytes >= final.RawNetworkBytes {
		t.Fatalf("refused-device retry did not complete the real compressed transfer: %+v", final)
	}
	if restored.sessionSnapshot(first.SessionID).Status != "completed" {
		t.Fatal("refused-device retry restarted the successful recipient")
	}
	for index, target := range targets {
		id := []string{first.SessionID, second.SessionID}[index]
		installed := awaitTransfer(t, target.receiver, id, func(s model.Session) bool { return s.Status == "completed" || s.Status == "failed" })
		if installed.Status != "completed" {
			t.Fatalf("receiver did not independently install compressed content: %+v", installed)
		}
		got, err := os.ReadFile(filepath.Join(target.library, "steamapps", "common", "Fixture", "payload.bin"))
		want, readErr := os.ReadFile(value.Files[0].SourcePath)
		if err != nil || readErr != nil || !bytes.Equal(got, want) {
			t.Fatalf("retried compressed recipient has incorrect content: %v, %v", err, readErr)
		}
	}
}

func TestSendBatchRejectsInvalidStartWithoutConsumingPlan(t *testing.T) {
	sender, targets := newBatchTargets(t, 1)
	value := transferFixturePlan(t, sender, 1)
	for _, peers := range [][]string{nil, {targets[0].peerID, "missing-peer"}} {
		if _, err := sender.startSendBatch(value.ID, peers, nil); err == nil {
			t.Fatal("invalid device set started a transfer")
		}
		if sender.plans[value.ID] != value || len(sender.sessions) != 0 || len(sender.batches) != 0 {
			t.Fatal("rejected batch consumed or published state")
		}
	}
	if err := os.WriteFile(filepath.Join(sender.dataDir, "sessions"), []byte("blocks session storage"), 0o600); err != nil {
		t.Fatal(err)
	}
	if _, err := sender.startSendBatch(value.ID, []string{targets[0].peerID}, nil); err == nil {
		t.Fatal("batch ignored session persistence failure")
	}
	if sender.plans[value.ID] != value || len(sender.sessions) != 0 || len(sender.batches) != 0 {
		t.Fatal("unpersisted batch was published or consumed its prepared plan")
	}
}

func TestSendBatchRestartRetainsMembershipAndIndependentResume(t *testing.T) {
	sender, targets := newBatchTargets(t, 3)
	value := transferFixturePlan(t, sender, 8)
	batch, err := sender.startSendBatchWithOptions(value.ID, []string{targets[0].peerID, targets[1].peerID, targets[2].peerID}, nil, true)
	if err != nil {
		t.Fatal(err)
	}
	offers := make([]model.OfferSummary, len(targets))
	for index, target := range targets {
		offers[index] = waitForOffer(t, target.receiver)
	}
	if _, err := targets[0].receiver.acceptOffer(offers[0].SessionID, targets[0].library, targets[0].lua, false); err != nil {
		t.Fatal(err)
	}
	completed := awaitTransfer(t, sender, offers[0].SessionID, func(s model.Session) bool { return s.Status == "completed" || s.Status == "failed" })
	if completed.Status != "completed" {
		t.Fatalf("first child failed before restart: %+v", completed)
	}
	if _, err := sender.controlBatch(batch.BatchID, "pause"); err != nil {
		t.Fatal(err)
	}
	sender.Close()
	restored, err := New(sender.dataDir)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(restored.Close)
	restored.identity, restored.config = sender.identity, sender.config
	firstPlan := restored.session(offers[1].SessionID).plan
	if firstPlan == nil || restored.session(offers[2].SessionID).plan != firstPlan {
		t.Fatal("restored retryable children did not share one immutable plan")
	}
	if restored.session(offers[0].SessionID).plan != nil {
		t.Fatal("completed child reacquired a plan during restoration")
	}
	for _, child := range batch.Sessions {
		current := restored.sessionSnapshot(child.ID)
		if current.BatchID != batch.BatchID || current.BatchSize != 3 || current.BundleID != batch.BundleID || !current.CompressionEnabled {
			t.Fatalf("restart lost child metadata: %+v", current)
		}
	}
	resumed, err := restored.controlBatch(batch.BatchID, "resume")
	if err != nil || len(resumed.Errors) != 0 || len(resumed.Sessions) != 3 {
		t.Fatalf("restored batch could not resume its unfinished devices: %+v, %v", resumed, err)
	}
	if restored.sessionSnapshot(offers[0].SessionID).Status != "completed" {
		t.Fatal("resume restarted the successful child")
	}
	for index := 1; index < len(targets); index++ {
		target := targets[index]
		offer := waitForOffer(t, target.receiver)
		if offer.SessionID != offers[index].SessionID {
			t.Fatal("restart changed a child session ID")
		}
		if _, err := target.receiver.acceptOffer(offer.SessionID, target.library, target.lua, false); err != nil {
			t.Fatal(err)
		}
	}
	for _, offer := range offers {
		final := awaitTransfer(t, restored, offer.SessionID, func(s model.Session) bool { return s.Status == "completed" || s.Status == "failed" })
		if final.Status != "completed" {
			t.Fatalf("restored batch child failed: %+v", final)
		}
	}
}

func TestBatchResumeReturnsPerDeviceErrors(t *testing.T) {
	instance, err := New(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	defer instance.Close()
	instance.batches["batch:test"] = &sendBatch{sessionIDs: []string{"success", "paused", "failed", "rejected"}}
	instance.sessions["success"] = &sessionRuntime{data: model.Session{ID: "success", Direction: "send", BatchID: "batch:test", Status: "completed"}}
	instance.sessions["paused"] = &sessionRuntime{data: model.Session{ID: "paused", Direction: "send", BatchID: "batch:test", Status: "paused"}}
	instance.sessions["failed"] = &sessionRuntime{data: model.Session{ID: "failed", Direction: "send", BatchID: "batch:test", Status: "failed"}}
	instance.sessions["rejected"] = &sessionRuntime{data: model.Session{ID: "rejected", Direction: "send", BatchID: "batch:test", Status: "rejected"}}
	result, err := instance.controlBatch("batch:test", "resume")
	if err != nil || len(result.Sessions) != 4 || len(result.Errors) != 1 || result.Errors[0].SessionID != "paused" {
		t.Fatalf("batch resume hid a child error or dropped another child: %+v, %v", result, err)
	}
	if instance.sessionSnapshot("success").Status != "completed" {
		t.Fatal("failed device resume changed a successful device")
	}
}

func TestBatchResumePersistenceFailureKeepsChildRetryable(t *testing.T) {
	instance, err := New(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	defer instance.Close()
	value := transferFixturePlan(t, instance, 1)
	runtime := &sessionRuntime{plan: value, peer: model.Peer{ID: "peer"}, data: model.Session{
		ID: "send:retry", BatchID: "batch:retry", BatchSize: 1, BundleID: value.ID,
		Direction: "send", Status: "paused", NetworkBytes: 1234,
	}}
	instance.sessions[runtime.data.ID] = runtime
	instance.batches[runtime.data.BatchID] = &sendBatch{sessionIDs: []string{runtime.data.ID}}
	if err := os.WriteFile(filepath.Join(instance.dataDir, "sessions"), []byte("blocks session storage"), 0o600); err != nil {
		t.Fatal(err)
	}
	result, err := instance.controlBatch(runtime.data.BatchID, "resume")
	if err != nil || len(result.Errors) != 1 {
		t.Fatalf("resume did not return the device persistence failure: %+v, %v", result, err)
	}
	if current := instance.sessionSnapshot(runtime.data.ID); current.Status != "paused" || current.NetworkBytes != 1234 {
		t.Fatalf("unstarted child became queued or lost its prior result: %+v", current)
	}
	if runtime.done != nil || runtime.plan != value {
		t.Fatal("failed resume launched a worker or discarded the retry plan")
	}
}

func TestSendBatchRestoresMissingChildRecordsFromInitialMembership(t *testing.T) {
	sender, targets := newBatchTargets(t, 3)
	value := transferFixturePlan(t, sender, 4)
	batch, err := sender.startSendBatchWithOptions(value.ID, []string{targets[0].peerID, targets[1].peerID, targets[2].peerID}, nil, true)
	if err != nil {
		t.Fatal(err)
	}
	for _, target := range targets {
		waitForOffer(t, target.receiver)
	}
	// A first child gob is exactly the durable state at the creation window
	// before the other child files have been written. Preserve that preimage
	// before cleanly stopping this test's original sender.
	firstRecord, err := os.ReadFile(sender.sessionStorePath(batch.Sessions[0].ID))
	if err != nil {
		t.Fatal(err)
	}
	if _, err := sender.controlBatch(batch.BatchID, "pause"); err != nil {
		t.Fatal(err)
	}
	sender.Close()
	root := t.TempDir()
	directory := filepath.Join(root, "sessions")
	if err := os.MkdirAll(directory, 0o700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(directory, filepath.Base(sender.sessionStorePath(batch.Sessions[0].ID))), firstRecord, 0o600); err != nil {
		t.Fatal(err)
	}
	restored, err := New(root)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(restored.Close)
	restored.identity, restored.config = sender.identity, sender.config
	if len(restored.sessions) != 3 || len(restored.batches[batch.BatchID].sessionIDs) != 3 {
		t.Fatal("a partially stored batch lost its original recipient set")
	}
	var shared *model.Plan
	for _, child := range batch.Sessions {
		runtime := restored.session(child.ID)
		if runtime == nil || runtime.data.Status != "paused" || runtime.data.BatchID != batch.BatchID ||
			runtime.data.BatchSize != 3 || !runtime.data.CompressionEnabled || runtime.peer.ID != child.PeerID {
			t.Fatalf("restored missing child changed its identity or options: %+v", runtime)
		}
		if shared == nil {
			shared = runtime.plan
		} else if runtime.plan != shared {
			t.Fatal("reconstructed children did not share the content plan")
		}
		if _, err := os.Stat(restored.sessionStorePath(child.ID)); err != nil {
			t.Fatal("reconstructed child was not persisted:", err)
		}
	}
	if _, err := restored.resumeSession(batch.Sessions[1].ID); err != nil {
		t.Fatal(err)
	}
	offer := waitForOffer(t, targets[1].receiver)
	if offer.SessionID != batch.Sessions[1].ID {
		t.Fatal("reconstructed device resumed with a new ID")
	}
	if _, err := targets[1].receiver.acceptOffer(offer.SessionID, targets[1].library, targets[1].lua, false); err != nil {
		t.Fatal(err)
	}
	final := awaitTransfer(t, restored, offer.SessionID, func(s model.Session) bool { return s.Status == "completed" || s.Status == "failed" })
	if final.Status != "completed" {
		t.Fatalf("reconstructed child could not complete its own transfer: %+v", final)
	}
	for _, index := range []int{0, 2} {
		if restored.sessionSnapshot(batch.Sessions[index].ID).Status != "paused" {
			t.Fatal("one reconstructed device resume started other recipients")
		}
	}
}

func TestClosedEngineDoesNotStartOrResumeBatchChildren(t *testing.T) {
	sender, targets := newBatchTargets(t, 1)
	value := transferFixturePlan(t, sender, 1)
	sender.Close()
	if _, err := sender.startSendBatch(value.ID, []string{targets[0].peerID}, nil); err == nil {
		t.Fatal("closed engine started a batch")
	}
	if sender.plans[value.ID] != value || len(sender.sessions) != 0 || len(sender.batches) != 0 {
		t.Fatal("closed engine consumed or published a new batch")
	}
	runtime := &sessionRuntime{plan: value, peer: model.Peer{ID: "peer"}, data: model.Session{
		ID: "send:closed", Direction: "send", Status: "paused",
	}}
	sender.sessions[runtime.data.ID] = runtime
	if _, err := sender.resumeSession(runtime.data.ID); err == nil {
		t.Fatal("closed engine resumed a child")
	}
	if runtime.data.Status != "paused" || runtime.done != nil {
		t.Fatal("closed-engine resume changed the child")
	}
}

func awaitBatchWorkerStopped(t *testing.T, instance *Engine, id string) {
	t.Helper()
	runtime := instance.session(id)
	runtime.mu.Lock()
	done := runtime.done
	runtime.mu.Unlock()
	if done != nil {
		<-done
	}
}

type batchTarget struct {
	receiver *Engine
	peerID   string
	library  string
	lua      string
}

func newBatchTargets(t *testing.T, count int) (*Engine, []batchTarget) {
	t.Helper()
	sender, first, library, lua := newTransferPair(t)
	targets := []batchTarget{{receiver: first, peerID: "receiver", library: library, lua: lua}}
	for index := 1; index < count; index++ {
		root := t.TempDir()
		name := fmt.Sprintf("receiver-%d", index)
		receiver, err := New(filepath.Join(root, "engine"))
		if err != nil {
			t.Fatal(err)
		}
		receiver.identity, err = identity.LoadOrCreate(filepath.Join(receiver.dataDir, "identity"), name)
		if err != nil {
			t.Fatal(err)
		}
		library, lua := filepath.Join(root, "library"), filepath.Join(root, "lua")
		for _, path := range []string{filepath.Join(library, "steamapps"), lua} {
			if err := os.MkdirAll(path, 0o700); err != nil {
				t.Fatal(err)
			}
		}
		receiver.config = model.Config{DataDir: receiver.dataDir, DisplayName: name,
			SteamPath: filepath.Join(root, "steam"), LuaRoot: lua, LibraryRoots: []string{library}, SkipSteamRunningCheck: true}
		port := startIsolatedReceiver(t, receiver)
		sender.peers[name] = model.Peer{ID: name, Alias: name, Address: "127.0.0.1", Port: port, Fingerprint: receiver.identity.Fingerprint}
		t.Cleanup(receiver.Close)
		targets = append(targets, batchTarget{receiver: receiver, peerID: name, library: library, lua: lua})
	}
	return sender, targets
}
