package engine

import (
	"container/list"
	"context"
	"fmt"
	"sync"
)

type sharedChunkKey struct {
	planID string
	index  uint32
}

type sharedChunkEntry struct {
	key        sharedChunkKey
	refs       int
	capacity   int64
	loading    bool
	ready      chan struct{}
	data       []byte
	err        error
	idle       *list.Element
	retainIdle bool
}

// sharedChunkStore reserves memory before invoking a loader and counts the
// returned buffer's actual capacity. Only unreferenced buffers may be evicted.
type sharedChunkStore struct {
	mu         sync.Mutex
	limit      int64
	used       int64
	entries    map[sharedChunkKey]*sharedChunkEntry
	idle       list.List
	idleBytes  int64
	singleIdle *sharedChunkEntry
	changed    chan struct{}
}

// Data is shared read-only storage and is valid until Release. A loader must
// return independently owned data with cap(data) <= its reserved maxCapacity.
// Its optional reuse buffer has been evicted and is exclusively owned by the
// loader. The loader must not retain or mutate the returned data afterwards.
type sharedChunkRef struct {
	Data  []byte
	once  sync.Once
	store *sharedChunkStore
	entry *sharedChunkEntry
}

func newSharedChunkStore(limit int64) *sharedChunkStore {
	return &sharedChunkStore{
		limit:   limit,
		entries: make(map[sharedChunkKey]*sharedChunkEntry),
		changed: make(chan struct{}),
	}
}

func (s *sharedChunkStore) acquire(ctx context.Context, planID string, index uint32, maxCapacity int64, retainIdle bool, loader func([]byte) ([]byte, error)) (*sharedChunkRef, error) {
	if maxCapacity > s.limit {
		return nil, fmt.Errorf("chunk capacity %d exceeds shared storage allowance %d", maxCapacity, s.limit)
	}
	key := sharedChunkKey{planID: planID, index: index}
	for {
		if err := ctx.Err(); err != nil {
			return nil, err
		}
		s.mu.Lock()
		if entry := s.entries[key]; entry != nil {
			entry.refs++
			entry.retainIdle = entry.retainIdle || retainIdle
			if entry.idle != nil {
				s.idle.Remove(entry.idle)
				entry.idle = nil
				s.idleBytes -= entry.capacity
				if s.singleIdle == entry {
					s.singleIdle = nil
				}
			}
			s.mu.Unlock()
			return s.wait(ctx, entry)
		}
		if reuse, ok := s.makeRoom(maxCapacity, retainIdle); ok {
			entry := &sharedChunkEntry{
				key: key, refs: 1, capacity: maxCapacity,
				loading: true, ready: make(chan struct{}),
				retainIdle: retainIdle,
			}
			s.entries[key] = entry
			s.used += maxCapacity
			s.mu.Unlock()
			// The load belongs to all current and future users of this key.
			// Cancelling one wait never cancels another device's source read.
			go s.load(entry, reuse, loader)
			return s.wait(ctx, entry)
		}
		changed := s.changed
		s.mu.Unlock()
		select {
		case <-changed:
		case <-ctx.Done():
			return nil, ctx.Err()
		}
	}
}

func (s *sharedChunkStore) wait(ctx context.Context, entry *sharedChunkEntry) (*sharedChunkRef, error) {
	select {
	case <-entry.ready:
		if entry.err != nil {
			s.release(entry)
			return nil, entry.err
		}
		if err := ctx.Err(); err != nil {
			s.release(entry)
			return nil, err
		}
		return &sharedChunkRef{
			Data: entry.data[:len(entry.data):len(entry.data)], store: s, entry: entry,
		}, nil
	case <-ctx.Done():
		s.release(entry)
		return nil, ctx.Err()
	}
}

func (s *sharedChunkStore) load(entry *sharedChunkEntry, reuse []byte, loader func([]byte) ([]byte, error)) {
	data, err := loader(reuse)
	s.mu.Lock()
	if err == nil && int64(cap(data)) > entry.capacity {
		err = fmt.Errorf("shared chunk buffer capacity %d exceeds reserved %d", cap(data), entry.capacity)
	}
	s.used -= entry.capacity
	entry.loading = false
	entry.err = err
	if err != nil {
		delete(s.entries, entry.key)
		entry.capacity = 0
	} else {
		entry.data = data
		entry.capacity = int64(cap(data))
		s.used += entry.capacity
		if entry.refs == 0 {
			s.keepIdle(entry)
		}
	}
	close(entry.ready)
	s.notify()
	s.mu.Unlock()
}

// makeRoom never evicts data unless the complete requested reservation can fit.
// Loading buffers and active references remain charged and cannot be evicted.
func (s *sharedChunkStore) makeRoom(capacity int64, retainIdle bool) ([]byte, bool) {
	if s.used-s.idleBytes+capacity > s.limit {
		return nil, false
	}
	var reuse []byte
	// A single recipient needs streaming reuse, not a game's history. Recycle
	// its previous idle packet even when the cache has not reached its limit.
	if !retainIdle {
		entry := s.singleIdle
		if entry == nil && s.idle.Front() != nil {
			entry = s.idle.Front().Value.(*sharedChunkEntry)
		}
		if entry != nil && entry.capacity == capacity {
			reuse = s.evict(entry)
		}
	}
	for s.used+capacity > s.limit {
		entry := s.idle.Front().Value.(*sharedChunkEntry)
		matches := entry.capacity == capacity
		data := s.evict(entry)
		if matches && reuse == nil {
			reuse = data
		}
	}
	return reuse, true
}

// evict transfers storage only after the last reference is gone. The caller
// immediately charges the same allocation to the next load reservation.
func (s *sharedChunkStore) evict(entry *sharedChunkEntry) []byte {
	s.idle.Remove(entry.idle)
	entry.idle = nil
	s.idleBytes -= entry.capacity
	s.used -= entry.capacity
	delete(s.entries, entry.key)
	if s.singleIdle == entry {
		s.singleIdle = nil
	}
	data := entry.data
	entry.data = nil
	return data
}

func (s *sharedChunkStore) keepIdle(entry *sharedChunkEntry) {
	if !entry.retainIdle {
		// At most one nonretained idle allocation remains charged in the store.
		// There is no unaccounted buffer pool outside the shared byte budget.
		if s.singleIdle != nil {
			s.evict(s.singleIdle)
		}
		s.singleIdle = entry
	}
	entry.idle = s.idle.PushBack(entry)
	s.idleBytes += entry.capacity
}

func (s *sharedChunkStore) release(entry *sharedChunkEntry) {
	s.mu.Lock()
	entry.refs--
	if entry.refs == 0 && !entry.loading && entry.err == nil {
		s.keepIdle(entry)
		s.notify()
	}
	s.mu.Unlock()
}

func (s *sharedChunkStore) notify() {
	close(s.changed)
	s.changed = make(chan struct{})
}

func (r *sharedChunkRef) Release() {
	r.once.Do(func() {
		r.Data = nil
		r.store.release(r.entry)
	})
}
