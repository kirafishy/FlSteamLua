package engine

import (
	"bytes"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"flsteamlua/lan_transfer_engine/internal/model"
	"flsteamlua/lan_transfer_engine/internal/plan"
)

func TestPatchedGameTransfersActualContentAndReusesInstalledCopy(t *testing.T) {
	original := strings.Repeat("a", 1024) + strings.Repeat("b", 1024) + strings.Repeat("a", 1024)
	for _, scenario := range []struct {
		name, actual string
	}{
		{"same-size", strings.Repeat("a", 1024) + strings.Repeat("c", 1024) + strings.Repeat("a", 1024)},
		{"size-changed", original + "local patch bytes"},
	} {
		t.Run(scenario.name, func(t *testing.T) {
			sender, receiver, targetLibrary, targetLua := newTransferPair(t)
			// The source library is distinct from the receiving library, which
			// starts empty. Preparation reads the real ACF and depot manifest.
			sourceLibrary := filepath.Join(sender.dataDir, "source-library")
			gameRoot := filepath.Join(sourceLibrary, "steamapps", "common", "Fixture")
			manifestPath := filepath.Join(sourceLibrary, "steamapps", "depotcache", "991_123.manifest")
			for _, path := range []string{gameRoot, filepath.Dir(manifestPath)} {
				if err := os.MkdirAll(path, 0o700); err != nil {
					t.Fatal(err)
				}
			}
			if err := os.WriteFile(filepath.Join(gameRoot, "payload.bin"), []byte(scenario.actual), 0o600); err != nil {
				t.Fatal(err)
			}
			writeFixtureManifest(t, manifestPath, original, []fixtureChunk{
				{strings.Repeat("a", 1024), 0},
				{strings.Repeat("b", 1024), 1024},
				{strings.Repeat("a", 1024), 2048},
			})
			acf := plan.StringifyVDF(plan.VDF{"appstate": map[string]any{
				"appid": "991", "name": "Fixture", "installdir": "Fixture", "stateflags": "4",
				"installeddepots": map[string]any{"991": map[string]any{"manifest": "123"}},
			}})
			if err := os.WriteFile(filepath.Join(sourceLibrary, "steamapps", "appmanifest_991.acf"), []byte(acf), 0o600); err != nil {
				t.Fatal(err)
			}
			game := model.GameInput{AppID: 991, Name: "Fixture", InstallPath: gameRoot, LibraryPath: sourceLibrary}
			var previousPlanID, previousSessionID string
			for attempt := 0; attempt < 2; attempt++ {
				summary, err := sender.preparePlan(game)
				if err != nil {
					t.Fatalf("prepare actual patched game: %v", err)
				}
				if !summary.ManifestAvailable {
					t.Fatalf("metadata-only preparation lost the depot manifest: %+v", summary)
				}
				if scenario.name == "same-size" && (summary.OfficialFiles != 1 || len(summary.PatchedFiles) != 0) {
					t.Fatalf("same-size candidate should remain an unverified official file until receive-time mismatch: %+v", summary)
				}
				if scenario.name == "size-changed" && (summary.OfficialFiles != 0 || len(summary.PatchedFiles) != 1 || summary.PatchedBytes != int64(len(scenario.actual))) {
					t.Fatalf("size-difference candidate should be classified as patched before transfer: %+v", summary)
				}
				sender.mu.Lock()
				value := sender.plans[summary.ID]
				sender.mu.Unlock()
				if attempt == 1 && summary.ID != previousPlanID {
					t.Fatal("unchanged actual content generated a different resume plan")
				}
				id := startFixtureTransfer(t, sender, receiver, targetLibrary, targetLua, value)
				if id == previousSessionID {
					t.Fatal("second delivery reused the completed device session")
				}
				finished := func(session model.Session) bool {
					return session.Status == "completed" || session.Status == "failed"
				}
				sent := awaitTransfer(t, sender, id, finished)
				received := awaitTransfer(t, receiver, id, finished)
				if sent.Status != "completed" || received.Status != "completed" {
					t.Fatalf("patched TLS delivery failed: sender=%+v receiver=%+v", sent, received)
				}
				awaitBatchWorkerStopped(t, sender, id)
				awaitBatchWorkerStopped(t, receiver, id)
				installed, err := os.ReadFile(filepath.Join(targetLibrary, "steamapps", "common", "Fixture", "payload.bin"))
				if err != nil || !bytes.Equal(installed, []byte(scenario.actual)) {
					t.Fatalf("installed payload differs from the actual patch: %q, %v", installed, err)
				}
				if sent.CompletedChunks != sent.TotalChunks || received.CompletedChunks != received.TotalChunks ||
					sent.TransferredBytes != sent.TotalBytes || received.TransferredBytes != received.TotalBytes {
					t.Fatalf("patched transfer lost logical completion: sender=%+v receiver=%+v", sent, received)
				}
				if sent.PatchedBytes != int64(len(scenario.actual)) || len(sent.PatchFiles) != 1 ||
					sent.PatchFiles[0].RelativePath != "payload.bin" {
					t.Fatalf("transfer result did not separate the actual patched file: %+v", sent)
				}
				if attempt == 0 {
					// The receiver may reuse the depot manifest from its Steam
					// cache, but the patched game payload itself must cross the LAN.
					if sent.NetworkBytes < int64(len(scenario.actual)) || received.NetworkBytes < int64(len(scenario.actual)) {
						t.Fatalf("fresh patched transfer skipped source bytes: sender=%+v receiver=%+v", sent, received)
					}
				} else if sent.CachedChunks != sent.TotalChunks || received.CachedChunks != received.TotalChunks {
					t.Fatalf("repeat transfer did not reuse the verified patch: sender=%+v receiver=%+v", sent, received)
				} else if scenario.name == "same-size" &&
					(sent.NetworkBytes < int64(len(scenario.actual)) || received.NetworkBytes < int64(len(scenario.actual))) {
					t.Fatalf("same-size transfer did not include manifest verification traffic: sender=%+v receiver=%+v", sent, received)
				} else if scenario.name == "size-changed" &&
					(sent.NetworkBytes != 0 || received.NetworkBytes != 0) {
					t.Fatalf("size-known patch was retransmitted despite verified cache: sender=%+v receiver=%+v", sent, received)
				}
				previousPlanID, previousSessionID = summary.ID, id
			}
			sourceManifest, err := os.ReadFile(manifestPath)
			if err != nil {
				t.Fatal(err)
			}
			installedManifest, err := os.ReadFile(filepath.Join(targetLibrary, "steamapps", "depotcache", "991_123.manifest"))
			if err != nil || !bytes.Equal(installedManifest, sourceManifest) {
				t.Fatalf("original depot manifest was rewritten or omitted: %v", err)
			}
		})
	}
}
