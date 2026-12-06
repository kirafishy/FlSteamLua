package engine

import (
	"fmt"
	"os"
	"sort"
)

func isHistoryStatus(status string) bool {
	switch status {
	case "completed", "failed", "rejected", "cancelled":
		return true
	default:
		return false
	}
}

func (e *Engine) clearHistory(sessionIDs []string) (any, error) {
	// A retry must not restart a session while its history is being removed.
	e.startMu.Lock()
	defer e.startMu.Unlock()
	// Workers persist on exit, so removal shares the persistence ordering lock.
	e.storeMu.Lock()
	defer e.storeMu.Unlock()
	e.mu.Lock()
	defer e.mu.Unlock()
	ids := make([]string, 0, len(e.sessions))
	for id := range e.sessions {
		ids = append(ids, id)
	}
	sort.Strings(ids)
	for _, id := range ids {
		runtime := e.sessions[id]
		runtime.mu.Lock()
		defer runtime.mu.Unlock()
	}
	selected := make(map[string]bool, len(sessionIDs))
	for _, id := range sessionIDs {
		selected[id] = true
	}
	removed := make(map[string]bool)
	removedBatches := make(map[string]bool)
	for _, id := range ids {
		if sessionIDs != nil && !selected[id] {
			continue
		}
		runtime := e.sessions[id]
		if !isHistoryStatus(runtime.data.Status) {
			continue
		}
		batchID := runtime.data.BatchID
		if runtime.data.Direction != "send" || batchID == "" {
			removed[id] = true
			continue
		}
		batch := e.batches[batchID]
		if batch == nil || len(batch.sessionIDs) != batch.size {
			continue
		}
		finished := true
		for _, memberID := range batch.sessionIDs {
			if !isHistoryStatus(e.sessions[memberID].data.Status) {
				finished = false
				break
			}
		}
		if finished {
			for _, memberID := range batch.sessionIDs {
				removed[memberID] = true
			}
			removedBatches[batchID] = true
		}
	}
	removedIDs := make([]string, 0, len(removed))
	for _, id := range ids {
		if !removed[id] {
			continue
		}
		if err := os.Remove(e.sessionStorePath(id)); err != nil && !os.IsNotExist(err) {
			return nil, fmt.Errorf("remove transfer history: %w", err)
		}
		removedIDs = append(removedIDs, id)
	}
	for _, id := range removedIDs {
		e.sessions[id].historyRemoved = true
		delete(e.sessions, id)
	}
	for batchID := range removedBatches {
		delete(e.batches, batchID)
	}
	return map[string]any{"removedIds": removedIDs, "revision": e.snapshotRevision.Add(1)}, nil
}
