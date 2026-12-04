package engine

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"sync/atomic"
	"testing"
	"time"
)

func TestSharedChunkStoreMergesOneTwoAndFourReaders(t *testing.T) {
	for _, count := range []int{1, 2, 4} {
		t.Run(fmt.Sprint(count), func(t *testing.T) {
			store := newSharedChunkStore(1024)
			var loads atomic.Int32
			start := make(chan struct{}, count)
			finish := make(chan struct{})
			results := make(chan *sharedChunkRef, count)
			errors := make(chan error, count)
			loader := func(_ []byte) ([]byte, error) {
				loads.Add(1)
				start <- struct{}{}
				<-finish
				return []byte("shared verified source bytes"), nil
			}
			for range count {
				go func() {
					ref, err := store.acquire(context.Background(), "plan", 7, 128, true, loader)
					if err != nil {
						errors <- err
						return
					}
					results <- ref
				}()
			}
			<-start
			waitForSharedReferences(t, store, "plan", 7, count)
			close(finish)
			var first *sharedChunkRef
			for range count {
				select {
				case err := <-errors:
					t.Fatal(err)
				case ref := <-results:
					defer ref.Release()
					if !bytes.Equal(ref.Data, []byte("shared verified source bytes")) {
						t.Fatal("shared read returned different data")
					}
					if first != nil && &ref.Data[0] != &first.Data[0] {
						t.Fatal("concurrent receivers got independent payload allocations")
					}
					first = ref
				case <-time.After(time.Second):
					t.Fatal("shared readers did not finish")
				}
			}
			if loads.Load() != 1 {
				t.Fatalf("same content was read %d times", loads.Load())
			}
		})
	}
}

func TestSharedChunkStoreReservesCapacityBeforeLoading(t *testing.T) {
	store := newSharedChunkStore(16)
	first, err := store.acquire(context.Background(), "plan", 0, 16, true, func(_ []byte) ([]byte, error) {
		return make([]byte, 3, 16), nil
	})
	if err != nil {
		t.Fatal(err)
	}
	defer first.Release()
	var loads atomic.Int32
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Millisecond)
	second, err := store.acquire(ctx, "plan", 1, 1, true, func(_ []byte) ([]byte, error) {
		loads.Add(1)
		return []byte{1}, nil
	})
	cancel()
	if second != nil {
		second.Release()
	}
	if !errors.Is(err, context.DeadlineExceeded) || loads.Load() != 0 {
		t.Fatalf("loader ran before reserving actual capacity: err=%v reads=%d", err, loads.Load())
	}
	store.mu.Lock()
	used := store.used
	store.mu.Unlock()
	if used != 16 {
		t.Fatalf("resident accounting used length instead of capacity: %d", used)
	}
	first.Release()
	first.Release()
	second, err = store.acquire(context.Background(), "plan", 1, 1, true, func(_ []byte) ([]byte, error) {
		loads.Add(1)
		return []byte{1}, nil
	})
	if err != nil {
		t.Fatal(err)
	}
	defer second.Release()
	if loads.Load() != 1 {
		t.Fatal("released storage did not become available")
	}
}

func TestSharedChunkStoreCancelledWaiterDoesNotCancelOthers(t *testing.T) {
	store := newSharedChunkStore(64)
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	started := make(chan struct{})
	finish := make(chan struct{})
	var loads atomic.Int32
	loader := func(_ []byte) ([]byte, error) {
		loads.Add(1)
		close(started)
		<-finish
		return []byte("shared"), nil
	}
	cancelled := make(chan error, 1)
	go func() {
		ref, err := store.acquire(ctx, "plan", 0, 32, true, loader)
		if ref != nil {
			ref.Release()
		}
		cancelled <- err
	}()
	<-started
	remaining := make(chan *sharedChunkRef, 1)
	go func() {
		ref, err := store.acquire(context.Background(), "plan", 0, 32, true, loader)
		if err != nil {
			remaining <- nil
			return
		}
		remaining <- ref
	}()
	waitForSharedReferences(t, store, "plan", 0, 2)
	cancel()
	if err := <-cancelled; !errors.Is(err, context.Canceled) {
		t.Fatal(err)
	}
	close(finish)
	ref := <-remaining
	if ref == nil {
		t.Fatal("cancelling one device cancelled the shared read")
	}
	defer ref.Release()
	if loads.Load() != 1 || string(ref.Data) != "shared" {
		t.Fatal("remaining device lost the shared payload")
	}
}

func TestSharedChunkStoreStaggeredReadersEvictOnlyUnusedData(t *testing.T) {
	store := newSharedChunkStore(8)
	loads := make(map[uint32]int)
	acquire := func(index uint32) *sharedChunkRef {
		t.Helper()
		ref, err := store.acquire(context.Background(), "plan", index, 4, true, func(_ []byte) ([]byte, error) {
			loads[index]++
			return bytes.Repeat([]byte{byte(index)}, 4), nil
		})
		if err != nil {
			t.Fatal(err)
		}
		return ref
	}
	pinned := acquire(0)
	defer pinned.Release()
	one := acquire(1)
	one.Release()
	two := acquire(2)
	two.Release()
	one = acquire(1)
	defer one.Release()
	if loads[0] != 1 || loads[1] != 2 || loads[2] != 1 {
		t.Fatalf("staggered reads did not reload only evicted content: %v", loads)
	}
	if !bytes.Equal(pinned.Data, []byte{0, 0, 0, 0}) {
		t.Fatal("cache eviction overwrote a slow receiver's referenced payload")
	}
	store.mu.Lock()
	used := store.used
	store.mu.Unlock()
	if used > 8 {
		t.Fatalf("cache exceeded its byte allowance: %d", used)
	}
}

func TestSharedChunkStoreUsesLRUAndPlanIdentity(t *testing.T) {
	store := newSharedChunkStore(8)
	loads := make(map[string]int)
	get := func(planID string, index uint32) {
		t.Helper()
		key := fmt.Sprintf("%s/%d", planID, index)
		ref, err := store.acquire(context.Background(), planID, index, 4, true, func(_ []byte) ([]byte, error) {
			loads[key]++
			return bytes.Repeat([]byte{byte(index)}, 4), nil
		})
		if err != nil {
			t.Fatal(err)
		}
		ref.Release()
	}
	get("first-plan", 0)
	get("first-plan", 1)
	get("first-plan", 0)
	get("other-plan", 0)
	get("first-plan", 0)
	get("first-plan", 1)
	if loads["first-plan/0"] != 1 || loads["first-plan/1"] != 2 || loads["other-plan/0"] != 1 {
		t.Fatalf("LRU or content identity differs: %v", loads)
	}
}

func TestSharedChunkStoreLoaderFailureReturnsBudget(t *testing.T) {
	store := newSharedChunkStore(8)
	want := errors.New("source read failed")
	for range 2 {
		ref, err := store.acquire(context.Background(), "bad-plan", 0, 8, true, func(_ []byte) ([]byte, error) {
			return nil, want
		})
		if ref != nil || !errors.Is(err, want) {
			t.Fatalf("loader error was hidden or cached: ref=%v err=%v", ref, err)
		}
	}
	ref, err := store.acquire(context.Background(), "other-plan", 0, 8, true, func(_ []byte) ([]byte, error) {
		return make([]byte, 8), nil
	})
	if err != nil {
		t.Fatalf("failed load retained its reservation: %v", err)
	}
	ref.Release()
}

func TestSharedChunkStoreRejectsUnbudgetedCapacity(t *testing.T) {
	store := newSharedChunkStore(16)
	ref, err := store.acquire(context.Background(), "plan", 0, 4, true, func(_ []byte) ([]byte, error) {
		return make([]byte, 1, 8), nil
	})
	if ref != nil || err == nil {
		t.Fatal("loader capacity above the reservation was accepted")
	}
	store.mu.Lock()
	used := store.used
	store.mu.Unlock()
	if used != 0 {
		t.Fatalf("invalid load retained its reservation: %d", used)
	}
}

func TestSharedChunkStoreReusesBuffersForSingleAndMultipleRecipients(t *testing.T) {
	const size = 4096
	for _, recipients := range []int{1, 2, 4} {
		t.Run(fmt.Sprint(recipients), func(t *testing.T) {
			store := newSharedChunkStore(4 * size)
			retainIdle := recipients > 1
			allocations, loads := 0, 0
			for index := uint32(0); index < 128; index++ {
				loader := func(reuse []byte) ([]byte, error) {
					loads++
					if cap(reuse) != size {
						reuse = make([]byte, size)
						allocations++
					} else {
						reuse = reuse[:size]
					}
					for offset := range reuse {
						reuse[offset] = byte(index)
					}
					return reuse, nil
				}
				var references []*sharedChunkRef
				for range recipients {
					ref, err := store.acquire(context.Background(), "plan", index, size, retainIdle, loader)
					if err != nil {
						t.Fatal(err)
					}
					references = append(references, ref)
					if !bytes.Equal(ref.Data, bytes.Repeat([]byte{byte(index)}, size)) {
						t.Fatal("recycled allocation did not receive the requested content")
					}
				}
				for _, ref := range references {
					ref.Release()
				}
				store.mu.Lock()
				used := store.used
				store.mu.Unlock()
				limit := int64(4 * size)
				if !retainIdle {
					limit = size
				}
				if used > limit {
					t.Fatalf("idle history exceeded its policy: recipients=%d used=%d limit=%d", recipients, used, limit)
				}
			}
			wantAllocations := 4
			if !retainIdle {
				wantAllocations = 1
			}
			if loads != 128 || allocations != wantAllocations {
				t.Fatalf("payload allocations grew with transfer length: loads=%d allocations=%d want=%d", loads, allocations, wantAllocations)
			}
		})
	}
}

func TestSharedChunkStoreRecyclesOnlyAfterLastReference(t *testing.T) {
	store := newSharedChunkStore(8)
	loader := func(value byte) func([]byte) ([]byte, error) {
		return func(reuse []byte) ([]byte, error) {
			if cap(reuse) != 4 {
				reuse = make([]byte, 4)
			} else {
				reuse = reuse[:4]
			}
			for offset := range reuse {
				reuse[offset] = value
			}
			return reuse, nil
		}
	}
	first, err := store.acquire(context.Background(), "plan", 0, 4, false, loader(1))
	if err != nil {
		t.Fatal(err)
	}
	defer first.Release()
	slow, err := store.acquire(context.Background(), "plan", 0, 4, false, loader(99))
	if err != nil {
		t.Fatal(err)
	}
	defer slow.Release()
	original := &slow.Data[0]
	first.Release()
	other, err := store.acquire(context.Background(), "plan", 1, 4, false, loader(2))
	if err != nil {
		t.Fatal(err)
	}
	defer other.Release()
	if &other.Data[0] == original || !bytes.Equal(slow.Data, []byte{1, 1, 1, 1}) {
		t.Fatal("recycling overwrote a buffer still owned by a slow recipient")
	}
	slow.Release()
	third, err := store.acquire(context.Background(), "plan", 2, 4, false, loader(3))
	if err != nil {
		t.Fatal(err)
	}
	defer third.Release()
	if &third.Data[0] != original || !bytes.Equal(third.Data, []byte{3, 3, 3, 3}) {
		t.Fatal("exclusive allocation was not recycled after its last recipient released")
	}
}

func TestSharedChunkStoreDoesNotHideLargerRecycledCapacity(t *testing.T) {
	store := newSharedChunkStore(64)
	first, err := store.acquire(context.Background(), "plan", 0, 32, false, func(_ []byte) ([]byte, error) {
		return make([]byte, 32), nil
	})
	if err != nil {
		t.Fatal(err)
	}
	first.Release()
	second, err := store.acquire(context.Background(), "plan", 1, 16, false, func(reuse []byte) ([]byte, error) {
		if cap(reuse) != 0 {
			return nil, fmt.Errorf("larger allocation was hidden under smaller reservation: cap=%d", cap(reuse))
		}
		return make([]byte, 16), nil
	})
	if err != nil {
		t.Fatal(err)
	}
	second.Release()
	store.mu.Lock()
	used := store.used
	store.mu.Unlock()
	if used != 16 {
		t.Fatalf("single-recipient release retained old capacity: %d", used)
	}
}

func waitForSharedReferences(t *testing.T, store *sharedChunkStore, planID string, index uint32, count int) {
	t.Helper()
	deadline := time.Now().Add(time.Second)
	for {
		store.mu.Lock()
		entry := store.entries[sharedChunkKey{planID: planID, index: index}]
		refs := 0
		if entry != nil {
			refs = entry.refs
		}
		store.mu.Unlock()
		if refs == count {
			return
		}
		if time.Now().After(deadline) {
			t.Fatalf("shared readers=%d, want %d", refs, count)
		}
		time.Sleep(time.Millisecond)
	}
}
