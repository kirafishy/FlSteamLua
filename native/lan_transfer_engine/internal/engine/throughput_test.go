package engine

import (
	"crypto/sha1"
	"encoding/binary"
	"encoding/hex"
	"fmt"
	"os"
	"path/filepath"
	"testing"
	"time"

	"flsteamlua/lan_transfer_engine/internal/model"
	"flsteamlua/lan_transfer_engine/internal/plan"
)

// BenchmarkLoopbackThroughput transfers actual TLS frames and writes actual
// files. Its loopback measurements are not LAN bandwidth acceptance results.
func BenchmarkLoopbackThroughput(b *testing.B) {
	for _, files := range []int{1, 128} {
		b.Run(fmt.Sprintf("files-%d", files), func(b *testing.B) {
			for b.Loop() {
				runLoopbackThroughputProbe(b, files)
			}
		})
	}
}

func runLoopbackThroughputProbe(t *testing.B, files int) {
	t.StopTimer()
	const chunkSize = 1024 * 1024
	const chunkCount = 128
	root := t.TempDir()
	steam := filepath.Join(root, "steam")
	library := filepath.Join(root, "library")
	luaRoot := filepath.Join(steam, "config", "stplug-in")
	for _, directory := range []string{filepath.Join(steam, "depotcache"), filepath.Join(library, "steamapps", "common"), luaRoot} {
		if err := os.MkdirAll(directory, 0o755); err != nil {
			t.Fatal(err)
		}
	}
	receiver, err := New(filepath.Join(root, "receiver"))
	if err != nil {
		t.Fatal(err)
	}
	defer receiver.Close()
	sender, err := New(filepath.Join(root, "sender"))
	if err != nil {
		t.Fatal(err)
	}
	defer sender.Close()
	for _, instance := range []*Engine{receiver, sender} {
		if _, err := instance.Execute("configure", mustJSON(t, model.Config{
			DataDir: instance.dataDir, SteamPath: steam, LuaRoot: luaRoot,
			DisplayName: "Throughput probe", LibraryRoots: []string{library}, SkipSteamRunningCheck: true,
		})); err != nil {
			t.Fatal(err)
		}
	}
	port := startIsolatedReceiver(t, receiver)
	acf := plan.StringifyVDF(plan.VDF{"appstate": map[string]any{
		"appid": "997", "name": "ThroughputProbe", "installdir": "ThroughputProbe",
		"stateflags": "4", "installeddepots": map[string]any{},
	}})
	value := &model.Plan{
		ID: "throughput-probe", AppID: 997, GameName: "ThroughputProbe", InstallDir: "ThroughputProbe",
		SourceAppManifest: acf, CreatedAt: time.Now().Unix(),
	}
	buffer := make([]byte, chunkSize)
	for index := range buffer {
		buffer[index] = byte(index*31 + index/256)
	}
	for fileIndex := 0; fileIndex < files; fileIndex++ {
		name := fmt.Sprintf("payload-%03d.bin", fileIndex)
		source := filepath.Join(root, name)
		handle, err := os.Create(source)
		if err != nil {
			t.Fatal(err)
		}
		file := model.PlanFile{ID: name, RelativePath: name, Size: chunkCount / int64(files) * chunkSize, Category: "official", Selected: true, SourcePath: source}
		whole := sha1.New()
		for localIndex := 0; localIndex < chunkCount/files; localIndex++ {
			index := len(value.Chunks)
			binary.LittleEndian.PutUint64(buffer, uint64(index))
			if _, err := handle.Write(buffer); err != nil {
				_ = handle.Close()
				t.Fatal(err)
			}
			_, _ = whole.Write(buffer)
			digest := sha1.Sum(buffer)
			sha := hex.EncodeToString(digest[:])
			value.Chunks = append(value.Chunks, model.Chunk{ID: "f-" + sha, Size: chunkSize, SHA1: sha})
			file.Chunks = append(file.Chunks, model.FileChunkRef{ChunkIndex: uint32(index), Offset: int64(localIndex * chunkSize), Size: chunkSize})
		}
		if err := handle.Close(); err != nil {
			t.Fatal(err)
		}
		file.SHA1 = hex.EncodeToString(whole.Sum(nil))
		value.Files = append(value.Files, file)
	}
	sender.mu.Lock()
	sender.plans[value.ID] = value
	sender.peers["receiver"] = model.Peer{ID: "receiver", Alias: "Receiver", Address: "127.0.0.1", Port: port, Fingerprint: receiver.identity.Fingerprint}
	sender.mu.Unlock()
	if _, err := sender.startSend(value.ID, "receiver", nil); err != nil {
		t.Fatal(err)
	}
	offer := waitForOffer(t, receiver)
	t.StartTimer()
	started := time.Now()
	if _, err := receiver.acceptOffer(offer.SessionID, library, luaRoot, false); err != nil {
		t.Fatal(err)
	}
	ticker := time.NewTicker(time.Millisecond)
	defer ticker.Stop()
	deadline := time.NewTimer(25 * time.Second)
	defer deadline.Stop()
	last := started
	first := time.Duration(0)
	maxGap := time.Duration(0)
	previous := 0
	zeroWindows := 0
	for {
		select {
		case now := <-ticker.C:
			current := receiver.sessionSnapshot(offer.SessionID)
			if current.CompletedChunks != previous {
				gap := now.Sub(last)
				if previous == 0 {
					first = now.Sub(started)
				} else {
					if gap > maxGap {
						maxGap = gap
					}
					if gap >= 200*time.Millisecond {
						zeroWindows++
					}
				}
				last, previous = now, current.CompletedChunks
			}
			if current.Status == "failed" {
				t.Fatalf("transfer failed: %s", current.Message)
			}
			if current.Status == "completed" {
				elapsed := now.Sub(started)
				t.ReportMetric(chunkCount/elapsed.Seconds(), "MiB/s")
				t.ReportMetric(float64(maxGap.Microseconds())/1000, "max-chunk-gap-ms")
				t.ReportMetric(float64(zeroWindows), "chunk-gaps-ge-200ms")
				t.Logf("TLS payload=%dMiB files=%d elapsed=%s throughput=%.1fMiB/s first=%s max_chunk_gap=%s chunk_gaps_ge_200ms=%d disk=%d bytes",
					chunkCount, files, elapsed, chunkCount/elapsed.Seconds(), first, maxGap, zeroWindows, current.DiskBytes)
				if current.NetworkBytes != chunkCount*chunkSize || current.CompletedChunks != chunkCount {
					t.Fatalf("incomplete telemetry: %+v", current)
				}
				return
			}
		case <-deadline.C:
			t.Fatalf("probe timed out: %+v", receiver.sessionSnapshot(offer.SessionID))
		}
	}
}
