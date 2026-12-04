package engine

import (
	"context"
	"errors"
	"fmt"
	"sync"
	"testing"
	"time"

	"flsteamlua/lan_transfer_engine/internal/protocol"
)

const schedulerTestMiB = int64(1024 * 1024)

func TestSendSchedulerLimitsOneTwoAndFourSessions(t *testing.T) {
	for _, count := range []int{1, 2, 4} {
		t.Run(fmt.Sprint(count), func(t *testing.T) {
			scheduler := newSendScheduler()
			var held []*sendPermit
			t.Cleanup(func() {
				for _, permit := range held {
					permit.Release()
				}
			})
			for index := 0; index < count; index++ {
				id := fmt.Sprintf("device-%d", index)
				permit, err := scheduler.acquire(context.Background(), id, 16*schedulerTestMiB)
				if err != nil {
					t.Fatal(err)
				}
				held = append(held, permit)
				ctx, cancel := context.WithTimeout(context.Background(), 20*time.Millisecond)
				extra, err := scheduler.acquire(ctx, id, 1)
				cancel()
				if extra != nil {
					extra.Release()
				}
				if !errors.Is(err, context.DeadlineExceeded) {
					t.Fatalf("device exceeded its 16 MiB allowance: %v", err)
				}
			}
			if count == 4 {
				ctx, cancel := context.WithTimeout(context.Background(), 20*time.Millisecond)
				permit, err := scheduler.acquire(ctx, "fifth-device", 1)
				cancel()
				if permit != nil {
					permit.Release()
				}
				if !errors.Is(err, context.DeadlineExceeded) {
					t.Fatalf("global allowance exceeded 64 MiB: %v", err)
				}
				held[0].Release()
				permit, err = scheduler.acquire(context.Background(), "fifth-device", 1)
				if err != nil {
					t.Fatal(err)
				}
				held = append(held, permit)
			}
		})
	}
}

func TestSendSchedulerChunkCapCancellationAndRelease(t *testing.T) {
	scheduler := newSendScheduler()
	var held []*sendPermit
	defer func() {
		for _, permit := range held {
			permit.Release()
		}
	}()
	for range 32 {
		permit, err := scheduler.acquire(context.Background(), "device", 1)
		if err != nil {
			t.Fatal(err)
		}
		held = append(held, permit)
	}
	ctx, cancel := context.WithCancel(context.Background())
	waiting := make(chan error, 1)
	go func() {
		permit, err := scheduler.acquire(ctx, "device", 1)
		if permit != nil {
			permit.Release()
		}
		waiting <- err
	}()
	waitForSendPending(t, scheduler, 1)
	cancel()
	if err := <-waiting; !errors.Is(err, context.Canceled) {
		t.Fatalf("cancelled chunk wait returned %v", err)
	}
	held[0].Release()
	held[0].Release()
	permit, err := scheduler.acquire(context.Background(), "device", 1)
	if err != nil {
		t.Fatal(err)
	}
	held = append(held, permit)
	ctx, cancel = context.WithTimeout(context.Background(), 20*time.Millisecond)
	defer cancel()
	extra, err := scheduler.acquire(ctx, "device", 1)
	if extra != nil {
		extra.Release()
	}
	if !errors.Is(err, context.DeadlineExceeded) {
		t.Fatalf("double release created another chunk slot: %v", err)
	}
}

func TestSendSchedulerSlowSessionDoesNotBlockOthers(t *testing.T) {
	scheduler := newSendScheduler()
	slow, err := scheduler.acquire(context.Background(), "slow", 16*schedulerTestMiB)
	if err != nil {
		t.Fatal(err)
	}
	defer slow.Release()
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	stalled := make(chan error, 1)
	go func() {
		permit, err := scheduler.acquire(ctx, "slow", schedulerTestMiB)
		if permit != nil {
			permit.Release()
		}
		stalled <- err
	}()
	waitForSendPending(t, scheduler, 1)
	fastCtx, fastCancel := context.WithTimeout(context.Background(), time.Second)
	defer fastCancel()
	fast, err := scheduler.acquire(fastCtx, "fast", schedulerTestMiB)
	if err != nil {
		t.Fatalf("a device with available credit waited behind a full device: %v", err)
	}
	fast.Release()
	cancel()
	if err := <-stalled; !errors.Is(err, context.Canceled) {
		t.Fatal(err)
	}
}

func TestSendSchedulerRoundsByBytes(t *testing.T) {
	scheduler := newSendScheduler()
	var fillers []*sendPermit
	for index := range 4 {
		size := 16 * schedulerTestMiB
		if index == 0 {
			size = 14 * schedulerTestMiB
		}
		permit, err := scheduler.acquire(context.Background(), fmt.Sprintf("fill-%d", index), size)
		if err != nil {
			t.Fatal(err)
		}
		fillers = append(fillers, permit)
	}
	gate, err := scheduler.acquire(context.Background(), "fill-0", 2*schedulerTestMiB)
	if err != nil {
		t.Fatal(err)
	}
	fillers = append(fillers, gate)
	defer func() {
		for _, permit := range fillers {
			permit.Release()
		}
	}()
	ctx, cancel := context.WithCancel(context.Background())
	var workers sync.WaitGroup
	granted := make(chan *sendPermit, 34)
	for _, request := range []struct {
		id    string
		count int
		bytes int64
	}{{"small", 32, schedulerTestMiB / 16}, {"large", 2, schedulerTestMiB}} {
		for range request.count {
			workers.Add(1)
			go func(id string, size int64) {
				defer workers.Done()
				permit, err := scheduler.acquire(ctx, id, size)
				if err == nil {
					granted <- permit
				}
			}(request.id, request.bytes)
		}
	}
	defer func() {
		cancel()
		workers.Wait()
		close(granted)
		for permit := range granted {
			permit.Release()
		}
	}()
	waitForSendPending(t, scheduler, 34)
	// Leave only two MiB available. Both backlogged devices must receive one
	// MiB in the first round even though their chunk counts differ by 16x.
	gate.Release()
	scheduler.mu.Lock()
	small := scheduler.sessions["small"]
	large := scheduler.sessions["large"]
	var smallBytes, largeBytes int64
	if small != nil {
		smallBytes = small.bytes
	}
	if large != nil {
		largeBytes = large.bytes
	}
	scheduler.mu.Unlock()
	if smallBytes != schedulerTestMiB || largeBytes != schedulerTestMiB {
		t.Fatalf("allocation follows chunk count rather than byte rounds: small=%d large=%d", smallBytes, largeBytes)
	}
}

func TestSendSchedulerKeepsTurnAcrossCreditReturns(t *testing.T) {
	scheduler := newSendScheduler()
	var held []*sendPermit
	for device := range 4 {
		for range 16 {
			permit, err := scheduler.acquire(context.Background(), fmt.Sprintf("fill-%d", device), schedulerTestMiB)
			if err != nil {
				t.Fatal(err)
			}
			held = append(held, permit)
		}
	}
	defer func() {
		for _, permit := range held {
			permit.Release()
		}
	}()
	ctx, cancel := context.WithCancel(context.Background())
	var workers sync.WaitGroup
	granted := make(chan *sendPermit, 8)
	defer func() {
		cancel()
		workers.Wait()
		close(granted)
		for permit := range granted {
			permit.Release()
		}
	}()
	for device := range 2 {
		for range 4 {
			workers.Add(1)
			go func(device int) {
				defer workers.Done()
				permit, err := scheduler.acquire(ctx, fmt.Sprintf("waiting-%d", device), schedulerTestMiB)
				if err == nil {
					granted <- permit
				}
			}(device)
		}
		waitForSendPending(t, scheduler, (device+1)*4)
	}
	held[0].Release()
	held[1].Release()
	scheduler.mu.Lock()
	first, second := scheduler.sessions["waiting-0"].bytes, scheduler.sessions["waiting-1"].bytes
	scheduler.mu.Unlock()
	if first != schedulerTestMiB || second != schedulerTestMiB {
		t.Fatalf("returned credit repeatedly restarted at the first device: first=%d second=%d", first, second)
	}
}

func TestSendSchedulerAdmitsMaximumChunkAndFourActiveSessions(t *testing.T) {
	scheduler := newSendScheduler()
	maximum, err := scheduler.acquire(context.Background(), "maximum", int64(protocol.MaxPayload-4))
	if err != nil {
		t.Fatal(err)
	}
	maximum.Release()
	var admitted []*sendAdmission
	defer func() {
		for _, permit := range admitted {
			permit.Release()
		}
	}()
	for range 4 {
		permit, err := scheduler.acquireSession(context.Background())
		if err != nil {
			t.Fatal(err)
		}
		admitted = append(admitted, permit)
	}
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Millisecond)
	defer cancel()
	fifth, err := scheduler.acquireSession(ctx)
	if fifth != nil {
		fifth.Release()
	}
	if !errors.Is(err, context.DeadlineExceeded) {
		t.Fatalf("more than four senders were admitted: %v", err)
	}
	admitted[0].Release()
	admitted[0].Release()
	fifth, err = scheduler.acquireSession(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	admitted = append(admitted, fifth)
}

func waitForSendPending(t *testing.T, scheduler *sendScheduler, count int) {
	t.Helper()
	deadline := time.Now().Add(time.Second)
	for {
		scheduler.mu.Lock()
		pending := 0
		for _, session := range scheduler.sessions {
			pending += len(session.pending)
		}
		scheduler.mu.Unlock()
		if pending == count {
			return
		}
		if time.Now().After(deadline) {
			t.Fatalf("waiting chunk requests=%d, want %d", pending, count)
		}
		time.Sleep(time.Millisecond)
	}
}
