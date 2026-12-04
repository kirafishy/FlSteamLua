package engine

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"fmt"
	"log"
	"os"
	"reflect"
	"sort"
	"sync"
	"time"

	"flsteamlua/lan_transfer_engine/internal/model"
	"flsteamlua/lan_transfer_engine/internal/plan"
)

// The immutable content plan is shared by all live or retryable children. The
// batch contains membership only; current results always come from sessions.
type sendBatch struct {
	bundleID     string
	size         int
	plan         *model.Plan
	sessionIDs   []string
	members      []persistedBatchMember
	prepareMu    sync.Mutex
	preparation  *batchPreparation
	preparedPlan *model.Plan
}

type batchPreparation struct {
	done     chan struct{}
	cancel   context.CancelFunc
	waiters  int
	finished bool
	plan     *model.Plan
	err      error
}

// Every child stores the same immutable initial membership snapshot. If a
// process exits between writing two child records, the first durable record
// still describes the entire fixed recipient set and its original IDs.
type persistedBatchMember struct {
	Data model.Session
	Peer model.Peer
}

func transferID(prefix string) (string, error) {
	var entropy [16]byte
	if _, err := rand.Read(entropy[:]); err != nil {
		return "", err
	}
	return prefix + hex.EncodeToString(entropy[:]), nil
}

func (e *Engine) startSendBatch(planID string, peerIDs, selectedOptional []string) (model.SendBatchResult, error) {
	return e.startSendBatchWithOptions(planID, peerIDs, selectedOptional, false)
}

func (e *Engine) startSendBatchWithOptions(planID string, peerIDs, selectedOptional []string, compressionEnabled bool) (model.SendBatchResult, error) {
	// Creation consumes a prepared plan once. Do not hold the engine lock while
	// persisting metadata or waiting for any peer/network activity.
	e.startMu.Lock()
	defer e.startMu.Unlock()
	e.mu.Lock()
	base := e.plans[planID]
	peers := make([]model.Peer, 0, len(peerIDs))
	seen := make(map[string]bool, len(peerIDs))
	for _, peerID := range peerIDs {
		peer, exists := e.peers[peerID]
		if !exists {
			e.mu.Unlock()
			return model.SendBatchResult{}, fmt.Errorf("unknown transfer peer %q", peerID)
		}
		if seen[peer.Fingerprint] {
			continue
		}
		seen[peer.Fingerprint] = true
		peers = append(peers, peer)
	}
	closed := e.closed
	e.mu.Unlock()
	if closed {
		return model.SendBatchResult{}, fmt.Errorf("engine is closed")
	}
	if base == nil {
		return model.SendBatchResult{}, fmt.Errorf("unknown transfer plan")
	}
	if len(peers) == 0 {
		return model.SendBatchResult{}, fmt.Errorf("at least one transfer peer is required")
	}
	selected := make(map[string]bool, len(selectedOptional))
	for _, id := range selectedOptional {
		selected[id] = true
	}
	filtered := plan.Filter(base, selected)
	if err := plan.ValidateDraft(filtered); err != nil {
		return model.SendBatchResult{}, err
	}
	batchID, err := transferID("batch:")
	if err != nil {
		return model.SendBatchResult{}, err
	}
	batch := &sendBatch{bundleID: filtered.ID, size: len(peers), plan: filtered}
	runtimes := make([]*sessionRuntime, 0, len(peers))
	created := time.Now()
	for _, peer := range peers {
		sessionID, err := transferID("send:")
		if err != nil {
			return model.SendBatchResult{}, err
		}
		batch.sessionIDs = append(batch.sessionIDs, sessionID)
		runtimes = append(runtimes, &sessionRuntime{
			plan: filtered, basePlan: filtered, peer: peer, lastAt: created,
			data: model.Session{
				ID: sessionID, BatchID: batchID, BatchSize: len(peers), BundleID: filtered.ID,
				CompressionEnabled: compressionEnabled,
				AppID:              filtered.AppID, GameName: filtered.GameName, CoverURL: filtered.CoverURL,
				Direction: "send", PeerID: peer.ID, PeerAlias: peer.Alias,
				PeerAddress: peer.Address, PeerFingerprint: peer.Fingerprint,
				Status: "queued", TotalBytes: selectedBytes(filtered), CanPause: true,
				TotalChunks: len(filtered.Chunks), TotalFiles: len(filtered.Files), CreatedAt: created.Unix(),
			},
		})
	}
	batch.members = make([]persistedBatchMember, len(runtimes))
	for index, runtime := range runtimes {
		batch.members[index] = persistedBatchMember{Data: runtime.data, Peer: runtime.peer}
		runtime.batchMembers = batch.members
	}
	stored := make([]string, 0, len(runtimes))
	rollback := func() {
		for _, path := range stored {
			if err := os.Remove(path); err != nil && !os.IsNotExist(err) {
				log.Printf("remove unstarted transfer session: %v", err)
			}
		}
	}
	for _, runtime := range runtimes {
		if err := e.persistSession(runtime); err != nil {
			rollback()
			return model.SendBatchResult{}, fmt.Errorf("persist transfer batch: %w", err)
		}
		stored = append(stored, e.sessionStorePath(runtime.data.ID))
	}
	e.mu.Lock()
	if e.closed {
		e.mu.Unlock()
		rollback()
		return model.SendBatchResult{}, fmt.Errorf("engine is closed")
	}
	e.batches[batchID] = batch
	for _, runtime := range runtimes {
		e.sessions[runtime.data.ID] = runtime
	}
	delete(e.plans, planID)
	e.mu.Unlock()
	for _, runtime := range runtimes {
		e.launchSend(runtime, runtime.peer, filtered)
	}
	return model.SendBatchResult{BatchID: batchID, BundleID: filtered.ID, Sessions: e.batchSnapshots(runtimes)}, nil
}

func (e *Engine) batchSnapshots(runtimes []*sessionRuntime) []model.Session {
	result := make([]model.Session, 0, len(runtimes))
	for _, runtime := range runtimes {
		runtime.mu.Lock()
		result = append(result, e.sessionSnapshotLocked(runtime))
		runtime.mu.Unlock()
	}
	return result
}

// prepareBatchPlan materializes selected files once for the shared recipient
// batch. Official files whose sizes match their depot metadata stay on their
// manifest hashes; only size-difference/selected-extra files are read here.
func (e *Engine) prepareBatchPlan(ctx context.Context, runtime *sessionRuntime, initial *model.Plan) (*model.Plan, error) {
	runtime.mu.Lock()
	batchID := runtime.data.BatchID
	runtime.mu.Unlock()
	e.mu.Lock()
	batch := e.batches[batchID]
	e.mu.Unlock()
	if batch == nil {
		return nil, fmt.Errorf("transfer batch is unavailable")
	}
	if err := ctx.Err(); err != nil {
		return nil, err
	}
	if err := e.lifecycleCtx.Err(); err != nil {
		return nil, err
	}
	hasPending := false
	for _, file := range initial.Files {
		if file.Selected && file.HashPending {
			hasPending = true
			break
		}
	}
	if !hasPending {
		if err := plan.Validate(initial); err != nil {
			return nil, err
		}
		return initial, nil
	}
	batch.prepareMu.Lock()
	if batch.preparedPlan != nil && batch.preparedPlan.ID != "" {
		value := batch.preparedPlan
		batch.prepareMu.Unlock()
		e.applyPreparedPlanToSession(runtime, value)
		return value, nil
	}
	preparation := batch.preparation
	if preparation == nil {
		prepCtx, cancel := context.WithCancel(e.lifecycleCtx)
		preparation = &batchPreparation{done: make(chan struct{}), cancel: cancel}
		batch.preparation = preparation
		go e.materializeBatchPlan(prepCtx, batch, preparation, initial)
	}
	preparation.waiters++
	batch.prepareMu.Unlock()
	select {
	case <-ctx.Done():
		e.releaseBatchPreparationWaiter(batch, preparation)
		return nil, ctx.Err()
	case <-preparation.done:
	}
	batch.prepareMu.Lock()
	value, err := preparation.plan, preparation.err
	preparation.waiters--
	batch.prepareMu.Unlock()
	if err == nil && value != nil {
		e.applyPreparedPlanToSession(runtime, value)
	}
	return value, err
}

func (e *Engine) applyPreparedPlanToSession(runtime *sessionRuntime, value *model.Plan) {
	patchFiles, patchedBytes := patchedFileSummaries(value)
	runtime.mu.Lock()
	active := runtime.data.Status != "paused" && runtime.data.Status != "cancelled" &&
		runtime.data.Status != "completed" && runtime.data.Status != "failed" &&
		runtime.data.Status != "rejected"
	if active {
		runtime.plan = value
		runtime.preparedBasePlan = value
		runtime.data.TotalBytes = selectedBytes(value)
		runtime.data.TotalChunks = len(value.Chunks)
		runtime.data.TotalFiles = len(value.Files)
		runtime.data.PatchFiles = patchFiles
		runtime.data.PatchedBytes = patchedBytes
		runtime.data.CalculationFile = ""
	}
	runtime.mu.Unlock()
	if active {
		e.emitSession(runtime)
	}
}

func (e *Engine) releaseBatchPreparationWaiter(batch *sendBatch, preparation *batchPreparation) {
	batch.prepareMu.Lock()
	if preparation.waiters > 0 {
		preparation.waiters--
	}
	shouldCancel := !preparation.finished && !e.batchHasActiveSession(batch)
	if shouldCancel {
		preparation.cancel()
	}
	batch.prepareMu.Unlock()
	if shouldCancel {
		<-preparation.done
	}
}

func (e *Engine) batchHasActiveSession(batch *sendBatch) bool {
	if batch == nil || e.lifecycleCtx.Err() != nil {
		return false
	}
	for _, id := range batch.sessionIDs {
		runtime := e.session(id)
		if runtime == nil {
			continue
		}
		runtime.mu.Lock()
		status := runtime.data.Status
		runtime.mu.Unlock()
		switch status {
		case "paused", "cancelled", "completed", "failed", "rejected":
		default:
			return true
		}
	}
	return false
}

func (e *Engine) cancelBatchPreparationIfIdle(batchID string) {
	e.mu.Lock()
	batch := e.batches[batchID]
	e.mu.Unlock()
	if batch == nil || e.batchHasActiveSession(batch) {
		return
	}
	batch.prepareMu.Lock()
	preparation := batch.preparation
	if preparation != nil && !preparation.finished {
		preparation.cancel()
	} else {
		preparation = nil
	}
	batch.prepareMu.Unlock()
	if preparation != nil {
		<-preparation.done
	}
}

func (e *Engine) cancelAllBatchPreparations() {
	e.mu.Lock()
	batches := make([]*sendBatch, 0, len(e.batches))
	for _, batch := range e.batches {
		batches = append(batches, batch)
	}
	e.mu.Unlock()
	preparations := make([]*batchPreparation, 0, len(batches))
	for _, batch := range batches {
		batch.prepareMu.Lock()
		preparation := batch.preparation
		if preparation != nil && !preparation.finished {
			preparation.cancel()
			preparations = append(preparations, preparation)
		}
		batch.prepareMu.Unlock()
	}
	for _, preparation := range preparations {
		<-preparation.done
	}
}

func (e *Engine) materializeBatchPlan(ctx context.Context, batch *sendBatch, preparation *batchPreparation, initial *model.Plan) {
	defer func() {
		batch.prepareMu.Lock()
		preparation.finished = true
		if err := ctx.Err(); err != nil {
			preparation.plan = nil
			preparation.err = err
		}
		if preparation.err != nil && batch.preparation == preparation {
			batch.preparation = nil
		}
		close(preparation.done)
		batch.prepareMu.Unlock()
	}()
	selected := make([]model.PlanFile, 0)
	for _, file := range initial.Files {
		if file.Selected && file.HashPending {
			selected = append(selected, file)
		}
	}
	prepared := make([]plan.PreparedFile, 0, len(selected))
	var prepareErr error
	for _, file := range selected {
		for _, id := range batch.sessionIDs {
			if session := e.session(id); session != nil {
				e.updateSession(session, func(data *model.Session) {
					data.Status = "preparing"
					data.CalculationFile = file.RelativePath
				})
			}
		}
		item, err := e.prepareFile(ctx, file)
		if err != nil {
			prepareErr = fmt.Errorf("calculate source file %s: %w", file.RelativePath, err)
			break
		}
		prepared = append(prepared, item)
	}
	value := initial
	if prepareErr == nil && len(prepared) != 0 {
		value = plan.ReplaceFiles(initial, prepared)
		prepareErr = plan.Validate(value)
	} else if prepareErr == nil {
		prepareErr = plan.Validate(value)
	}
	if prepareErr == nil {
		batch.prepareMu.Lock()
		if ctx.Err() == nil && e.lifecycleCtx.Err() == nil {
			batch.preparedPlan = value
			preparation.plan = value
		} else {
			prepareErr = context.Canceled
			preparation.err = prepareErr
		}
		batch.prepareMu.Unlock()
	}
	if prepareErr != nil {
		preparation.err = prepareErr
	}
	patchedFiles := make([]model.FileSummary, 0)
	var patchedBytes int64
	if prepareErr == nil {
		for _, file := range value.Files {
			if file.Category != "patched" {
				continue
			}
			patchedBytes += file.Size
			patchedFiles = append(patchedFiles, model.FileSummary{
				ID: file.ID, RelativePath: file.RelativePath, Size: file.Size,
				ExpectedSize: file.ExpectedSize, ActualSize: file.Size, Reason: file.PatchReason,
			})
		}
	}
	for _, id := range batch.sessionIDs {
		if ctx.Err() != nil || e.lifecycleCtx.Err() != nil {
			return
		}
		if session := e.session(id); session != nil {
			if prepareErr == nil {
				session.mu.Lock()
				active := session.data.Status != "paused" && session.data.Status != "cancelled" &&
					session.data.Status != "completed" && session.data.Status != "failed" &&
					session.data.Status != "rejected"
				if active {
					session.plan = value
					session.preparedBasePlan = value
					session.data.TotalBytes = selectedBytes(value)
					session.data.TotalChunks = len(value.Chunks)
					session.data.TotalFiles = len(value.Files)
					session.data.PatchFiles = append([]model.FileSummary(nil), patchedFiles...)
					session.data.PatchedBytes = patchedBytes
					session.data.CalculationFile = ""
				}
				session.mu.Unlock()
				if !active {
					continue
				}
				e.emitSession(session)
			} else {
				e.updateSession(session, func(data *model.Session) { data.CalculationFile = "" })
			}
			if ctx.Err() == nil && e.lifecycleCtx.Err() == nil {
				_ = e.persistSession(session)
			}
		}
	}
}

func (e *Engine) controlBatch(batchID, action string) (model.BatchActionResult, error) {
	e.mu.Lock()
	batch := e.batches[batchID]
	if batch == nil {
		e.mu.Unlock()
		return model.BatchActionResult{}, fmt.Errorf("unknown transfer batch")
	}
	runtimes := make([]*sessionRuntime, 0, len(batch.sessionIDs))
	for _, id := range batch.sessionIDs {
		runtimes = append(runtimes, e.sessions[id])
	}
	e.mu.Unlock()
	result := model.BatchActionResult{BatchID: batchID, Errors: []model.BatchSessionError{}}
	for _, runtime := range runtimes {
		runtime.mu.Lock()
		id, status := runtime.data.ID, runtime.data.Status
		runtime.mu.Unlock()
		var err error
		switch action {
		case "pause":
			if status == "queued" || status == "preparing" || status == "waitingForApproval" || status == "transferring" || status == "verifying" {
				_, err = e.pauseSession(id)
			}
		case "resume":
			if status == "paused" {
				_, err = e.resumeSession(id)
			}
		case "cancel":
			if status != "completed" && status != "failed" && status != "cancelled" && status != "rejected" {
				_, err = e.cancelSession(id)
			}
		default:
			return model.BatchActionResult{}, fmt.Errorf("unknown transfer batch action")
		}
		if err != nil {
			result.Errors = append(result.Errors, model.BatchSessionError{SessionID: id, Error: err.Error()})
		}
	}
	result.Sessions = e.batchSnapshots(runtimes)
	return result, nil
}

func (e *Engine) releaseBatchPlan(batchID string) {
	e.mu.Lock()
	defer e.mu.Unlock()
	batch := e.batches[batchID]
	if batch == nil {
		return
	}
	for _, id := range batch.sessionIDs {
		runtime := e.sessions[id]
		runtime.mu.Lock()
		status := runtime.data.Status
		runtime.mu.Unlock()
		if status != "completed" && status != "cancelled" && status != "failed" && status != "rejected" {
			return
		}
	}
	// Failed and refused children retain their own plan for retry. This batch-level owner
	// does not need to pin content after every child reached a terminal state.
	batch.plan = nil
}

func (e *Engine) restoreBatches() error {
	plansByID := make(map[string]*model.Plan)
	canonical := func(value *model.Plan) *model.Plan {
		if value == nil {
			return nil
		}
		if existing := plansByID[value.ID]; existing != nil {
			return existing
		}
		plansByID[value.ID] = value
		return value
	}
	for id, runtime := range e.sessions {
		if runtime.data.Direction != "send" || runtime.data.BatchID == "" {
			continue
		}
		if runtime.data.BatchSize < 1 {
			return fmt.Errorf("invalid saved batch size")
		}
		if err := validateBatchMembership(runtime); err != nil {
			return err
		}
		batch := e.batches[runtime.data.BatchID]
		if batch == nil {
			batch = &sendBatch{bundleID: runtime.data.BundleID, size: runtime.data.BatchSize, members: runtime.batchMembers}
			e.batches[runtime.data.BatchID] = batch
		} else if batch.bundleID != runtime.data.BundleID || batch.size != runtime.data.BatchSize {
			return fmt.Errorf("saved transfer batch has inconsistent content")
		}
		if !reflect.DeepEqual(batch.members, runtime.batchMembers) {
			return fmt.Errorf("saved transfer batch has inconsistent recipients")
		}
		runtime.batchMembers = batch.members
		batch.sessionIDs = append(batch.sessionIDs, id)
		runtime.plan = canonical(runtime.plan)
		runtime.basePlan = canonical(runtime.basePlan)
		runtime.preparedBasePlan = canonical(runtime.preparedBasePlan)
		if runtime.basePlan == nil && runtime.plan != nil && runtime.plan.ID == runtime.data.BundleID {
			runtime.basePlan = runtime.plan
		}
		if runtime.basePlan != nil {
			if batch.plan == nil {
				batch.plan = runtime.basePlan
			} else if batch.plan.ID != runtime.basePlan.ID {
				return fmt.Errorf("saved transfer batch has inconsistent base plans")
			}
		}
		if runtime.preparedBasePlan != nil {
			if batch.preparedPlan == nil {
				batch.preparedPlan = runtime.preparedBasePlan
			} else if batch.preparedPlan.ID != runtime.preparedBasePlan.ID {
				return fmt.Errorf("saved transfer batch has inconsistent prepared plans")
			}
		}
	}
	for id, batch := range e.batches {
		if len(batch.sessionIDs) > batch.size {
			return fmt.Errorf("saved transfer batch exceeds declared device count")
		}
		for _, member := range batch.members {
			if existing := e.sessions[member.Data.ID]; existing != nil {
				if existing.data.Direction != "send" || existing.data.BatchID != id {
					return fmt.Errorf("saved batch member belongs to another transfer")
				}
				continue
			}
			if batch.plan == nil {
				return fmt.Errorf("saved batch member is missing its content plan")
			}
			runtime := &sessionRuntime{
				data: member.Data, peer: member.Peer, plan: batch.preparedPlan,
				basePlan: batch.plan, preparedBasePlan: batch.preparedPlan,
				batchMembers: batch.members, lastAt: time.Now(),
			}
			if runtime.plan == nil {
				runtime.plan = batch.plan
			}
			runtime.data.Status = "paused"
			e.sessions[runtime.data.ID] = runtime
			batch.sessionIDs = append(batch.sessionIDs, runtime.data.ID)
			if err := e.persistSession(runtime); err != nil {
				return fmt.Errorf("restore missing batch member: %w", err)
			}
		}
		sort.Strings(batch.sessionIDs)
		e.releaseBatchPlan(id)
	}
	return nil
}

func validateBatchMembership(runtime *sessionRuntime) error {
	if len(runtime.batchMembers) != runtime.data.BatchSize {
		return fmt.Errorf("invalid saved batch membership size")
	}
	seen := make(map[string]bool, len(runtime.batchMembers))
	found := false
	for _, member := range runtime.batchMembers {
		value := member.Data
		if value.ID == "" || seen[value.ID] || value.Direction != "send" ||
			value.BatchID != runtime.data.BatchID || value.BatchSize != runtime.data.BatchSize ||
			value.BundleID != runtime.data.BundleID || value.Status != "queued" ||
			member.Peer.ID == "" || value.PeerID != member.Peer.ID || value.PeerFingerprint != member.Peer.Fingerprint ||
			value.CompressionEnabled != runtime.data.CompressionEnabled {
			return fmt.Errorf("invalid saved batch member")
		}
		seen[value.ID] = true
		found = found || value.ID == runtime.data.ID
	}
	if !found {
		return fmt.Errorf("saved transfer is not a member of its batch")
	}
	return nil
}
