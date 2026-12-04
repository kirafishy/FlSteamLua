package engine

import (
	"crypto/sha1"
	"encoding/binary"
	"encoding/hex"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"testing"
	"time"

	"flsteamlua/lan_transfer_engine/internal/identity"
	"flsteamlua/lan_transfer_engine/internal/model"
	"flsteamlua/lan_transfer_engine/internal/plan"
)

// BenchmarkSendBatchThroughput measures the complete, raw, independently
// installed delivery to each receiver. Local TLS results do not establish LAN
// bandwidth. The 1 ms resource samples are observed peaks, not exact maxima.
func BenchmarkSendBatchThroughput(b *testing.B) {
	for _, recipients := range []int{2, 4} {
		b.Run(fmt.Sprintf("recipients-%d", recipients), func(b *testing.B) {
			b.SetBytes(int64(recipients) * 128 * 1024 * 1024)
			for b.Loop() {
				runBatchThroughputProbe(b, recipients)
			}
		})
	}
}

func runBatchThroughputProbe(b *testing.B, recipients int) {
	b.StopTimer()
	const chunkSize, chunkCount = 1024 * 1024, 128
	const payloadBytes = int64(chunkSize * chunkCount)
	root := b.TempDir()
	create := func(name string) *Engine {
		instance, err := New(filepath.Join(root, name))
		if err != nil {
			b.Fatal(err)
		}
		instance.identity, err = identity.LoadOrCreate(filepath.Join(instance.dataDir, "identity"), name)
		if err != nil {
			b.Fatal(err)
		}
		return instance
	}
	sender := create("sender")
	defer sender.Close()
	sender.config = model.Config{DataDir: sender.dataDir, DisplayName: "Batch throughput sender"}
	value := &model.Plan{
		ID: "batch-throughput-probe", AppID: 998, GameName: "BatchThroughputProbe", InstallDir: "BatchThroughputProbe",
		SourceAppManifest: plan.StringifyVDF(plan.VDF{"appstate": map[string]any{
			"appid": "998", "name": "BatchThroughputProbe", "installdir": "BatchThroughputProbe",
			"stateflags": "4", "installeddepots": map[string]any{},
		}}), CreatedAt: time.Now().Unix(),
	}
	source := filepath.Join(root, "payload.bin")
	handle, err := os.Create(source)
	if err != nil {
		b.Fatal(err)
	}
	file := model.PlanFile{ID: "payload", RelativePath: "payload.bin", Size: payloadBytes,
		Category: "official", Selected: true, SourcePath: source}
	buffer := make([]byte, chunkSize)
	for index := range buffer {
		buffer[index] = byte(index*31 + index/256)
	}
	whole := sha1.New()
	for index := range chunkCount {
		binary.LittleEndian.PutUint64(buffer, uint64(index))
		if _, err := handle.Write(buffer); err != nil {
			_ = handle.Close()
			b.Fatal(err)
		}
		_, _ = whole.Write(buffer)
		sum := sha1.Sum(buffer)
		digest := hex.EncodeToString(sum[:])
		value.Chunks = append(value.Chunks, model.Chunk{ID: "f-" + digest, Size: chunkSize, SHA1: digest})
		file.Chunks = append(file.Chunks, model.FileChunkRef{ChunkIndex: uint32(index), Offset: int64(index * chunkSize), Size: chunkSize})
	}
	if err := handle.Close(); err != nil {
		b.Fatal(err)
	}
	file.SHA1 = hex.EncodeToString(whole.Sum(nil))
	value.Files = []model.PlanFile{file}
	sender.plans[value.ID] = value

	type target struct {
		engine  *Engine
		library string
		lua     string
		offer   model.OfferSummary
	}
	targets := make([]target, recipients)
	peerIDs := make([]string, recipients)
	for index := range targets {
		name := fmt.Sprintf("receiver-%d", index)
		receiver := create(name)
		defer receiver.Close()
		library, lua := filepath.Join(root, name, "library"), filepath.Join(root, name, "lua")
		for _, directory := range []string{filepath.Join(library, "steamapps", "common"), lua} {
			if err := os.MkdirAll(directory, 0o755); err != nil {
				b.Fatal(err)
			}
		}
		receiver.config = model.Config{
			DataDir: receiver.dataDir, DisplayName: name, SteamPath: filepath.Join(root, name, "steam"),
			LuaRoot: lua, LibraryRoots: []string{library}, SkipSteamRunningCheck: true,
		}
		port := startIsolatedReceiver(b, receiver)
		sender.peers[name] = model.Peer{ID: name, Alias: name, Address: "127.0.0.1", Port: port, Fingerprint: receiver.identity.Fingerprint}
		targets[index] = target{engine: receiver, library: library, lua: lua}
		peerIDs[index] = name
	}
	batch, err := sender.startSendBatchWithOptions(value.ID, peerIDs, nil, false)
	if err != nil {
		b.Fatal(err)
	}
	for index := range targets {
		targets[index].offer = waitForOffer(b, targets[index].engine)
	}

	b.StartTimer()
	started := time.Now()
	for _, target := range targets {
		if _, err := target.engine.acceptOffer(target.offer.SessionID, target.library, target.lua, false); err != nil {
			b.Fatal(err)
		}
	}
	ticker := time.NewTicker(time.Millisecond)
	defer ticker.Stop()
	deadline := time.NewTimer(45 * time.Second)
	defer deadline.Stop()
	completedAt := make([]time.Duration, recipients)
	var rawPeak, cachePeak int64
	sampleResources := func() {
		sender.scheduler.mu.Lock()
		raw := sender.scheduler.bytes
		sender.scheduler.mu.Unlock()
		sender.chunks.mu.Lock()
		cache, cacheLimit := sender.chunks.used, sender.chunks.limit
		sender.chunks.mu.Unlock()
		if raw > sendGlobalBytes || cache > cacheLimit {
			b.Fatalf("batch exceeded send budget: raw=%d/%d cache=%d/%d", raw, sendGlobalBytes, cache, cacheLimit)
		}
		rawPeak, cachePeak = max(rawPeak, raw), max(cachePeak, cache)
	}
	for remaining := recipients; remaining > 0; {
		select {
		case <-ticker.C:
			sampleResources()
			for index, target := range targets {
				if completedAt[index] != 0 {
					continue
				}
				current := target.engine.sessionSnapshot(target.offer.SessionID)
				if current.Status == "failed" || current.Status == "cancelled" || current.Status == "rejected" {
					b.Fatalf("receiver %d failed: %+v", index, current)
				}
				if current.Status == "completed" {
					completedAt[index] = time.Since(started)
					remaining--
				}
			}
		case <-deadline.C:
			b.Fatal("batch throughput probe timed out")
		}
	}
	elapsed := time.Since(started)
	b.StopTimer()

	var senderBytes int64
	for index, target := range targets {
		current := target.engine.sessionSnapshot(target.offer.SessionID)
		if current.NetworkBytes != payloadBytes || current.RawNetworkBytes != payloadBytes || current.CompletedChunks != chunkCount || current.CachedChunks != 0 {
			b.Fatalf("receiver %d has incomplete fresh transfer counters: %+v", index, current)
		}
		sent := sender.sessionSnapshot(batch.Sessions[index].ID)
		if sent.Status != "completed" || sent.NetworkBytes != payloadBytes || sent.RawNetworkBytes != payloadBytes || sent.CompressionEnabled {
			b.Fatalf("sender %d has incorrect raw transfer counters: %+v", index, sent)
		}
		senderBytes += sent.NetworkBytes
		installed := filepath.Join(target.library, "steamapps", "common", value.InstallDir, "payload.bin")
		handle, err := os.Open(installed)
		if err != nil {
			b.Fatal(err)
		}
		actual := sha1.New()
		written, hashErr := io.Copy(actual, handle)
		closeErr := handle.Close()
		if hashErr != nil || closeErr != nil || written != payloadBytes || hex.EncodeToString(actual.Sum(nil)) != file.SHA1 {
			b.Fatalf("receiver %d installed content mismatch: bytes=%d hashErr=%v closeErr=%v", index, written, hashErr, closeErr)
		}
		b.ReportMetric(float64(completedAt[index].Microseconds())/1000, fmt.Sprintf("receiver-%d-ms", index+1))
	}
	if senderBytes != int64(recipients)*payloadBytes {
		b.Fatal("batch aggregate payload counter mismatch")
	}
	b.ReportMetric(float64(recipients*chunkCount)/elapsed.Seconds(), "aggregate-MiB/s")
	b.ReportMetric(float64(elapsed.Microseconds())/1000, "wall-ms")
	b.ReportMetric(float64(rawPeak)/(1024*1024), "sampled-raw-peak-MiB")
	b.ReportMetric(float64(cachePeak)/(1024*1024), "sampled-cache-peak-MiB")
	b.Logf("TLS batch recipients=%d source=128MiB delivered=%dMiB raw elapsed=%s aggregate=%.1fMiB/s sampledRawPeak=%d sampledCachePeak=%d; source load count is not instrumented",
		recipients, recipients*chunkCount, elapsed, float64(recipients*chunkCount)/elapsed.Seconds(), rawPeak, cachePeak)
	b.StartTimer()
}
