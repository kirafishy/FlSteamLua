package plan

import (
	"bytes"
	"context"
	"crypto/sha1"
	"encoding/binary"
	"encoding/hex"
	"os"
	"path/filepath"
	"strings"
	"syscall"
	"testing"

	"flsteamlua/lan_transfer_engine/internal/model"
	"flsteamlua/lan_transfer_engine/internal/protocol"
)

const patchedOfficialPath = "platform/steam/PBZ.exe"

func TestBuildUsesManifestMetadataAndDefersContentHashing(t *testing.T) {
	original := patchedOfficialOriginal()
	sameSize := append([]byte(nil), original...)
	copy(sameSize[1024:2048], bytes.Repeat([]byte{0xc3}, 1024))
	for _, scenario := range []struct {
		name    string
		content []byte
	}{
		{"grown", append(append([]byte(nil), original...), []byte("local patch bytes")...)},
		{"shrunk", append([]byte(nil), original[:1577]...)},
		{"empty", []byte{}},
		{"same-size", sameSize},
	} {
		t.Run(scenario.name, func(t *testing.T) {
			game := patchedOfficialFixture(t, scenario.content, false)
			value, err := (&Builder{}).Build(game)
			if err != nil {
				t.Fatalf("metadata-only preparation failed: %v", err)
			}
			file := findPatchedOfficialFile(t, value)
			if file.ExpectedSize != int64(len(original)) {
				t.Fatalf("expected manifest size was lost: %d", file.ExpectedSize)
			}
			if scenario.name == "same-size" {
				if file.Size != int64(len(original)) || file.Category != "official" || file.HashPending || !file.SourceUnverified {
					t.Fatalf("same-size bytes were inspected during Build: %+v", file)
				}
				if file.SHA1 != patchedTestSHA1(original) || len(file.Chunks) != 3 {
					t.Fatalf("official manifest metadata was not retained: %+v", file)
				}
				if file.Chunks[0].ChunkIndex == file.Chunks[2].ChunkIndex {
					t.Fatal("unverified equal blocks were merged")
				}
				if err := Validate(value); err != nil {
					t.Fatalf("manifest-backed network plan is invalid: %v", err)
				}
			} else if file.Size != int64(len(scenario.content)) || !file.HashPending || len(file.Chunks) != 0 || file.SHA1 != "" || file.Category != "patched" || file.PatchReason != "size" {
				t.Fatalf("size-different file was hashed during Build: %+v", file)
			}
			if err := ValidateDraft(value); err != nil {
				t.Fatalf("metadata draft is invalid: %v", err)
			}
			prepared, err := PrepareFile(context.Background(), file)
			if err != nil {
				t.Fatalf("prepare actual file content: %v", err)
			}
			if prepared.File.HashPending || prepared.File.SourceUnverified || prepared.File.SHA1 != patchedTestSHA1(scenario.content) {
				t.Fatalf("prepared file did not contain actual digests: %+v", prepared.File)
			}
			assertPatchedPreparedRefs(t, prepared)
			if scenario.name == "same-size" && (prepared.File.Category != "patched" || prepared.File.PatchReason != "checksum") {
				t.Fatalf("same-size modification was not detected during content preparation: %+v", prepared.File)
			}
			preparedPlan := ReplaceFiles(value, []PreparedFile{prepared})
			if err := Validate(preparedPlan); err != nil {
				t.Fatalf("prepared plan failed strict validation: %v", err)
			}
			originalDraftFile := findPatchedOfficialFile(t, value)
			if scenario.name == "same-size" && !originalDraftFile.SourceUnverified {
				t.Fatal("replacing a prepared file mutated the shared metadata plan")
			}
			if scenario.name != "same-size" && !originalDraftFile.HashPending {
				t.Fatal("replacing a prepared candidate mutated the shared metadata plan")
			}
		})
	}
}

func TestBuildDoesNotOpenGameFileBody(t *testing.T) {
	content := patchedOfficialOriginal()
	game := patchedOfficialFixture(t, content, false)
	path := filepath.Join(game.InstallPath, filepath.FromSlash(patchedOfficialPath))
	name, err := syscall.UTF16PtrFromString(path)
	if err != nil {
		t.Fatal(err)
	}
	handle, err := syscall.CreateFile(name, syscall.GENERIC_READ, 0, nil, syscall.OPEN_EXISTING, syscall.FILE_ATTRIBUTE_NORMAL, 0)
	if err != nil {
		t.Fatal(err)
	}
	defer syscall.CloseHandle(handle)
	value, err := (&Builder{}).Build(game)
	if err != nil {
		t.Fatalf("Build tried to open an exclusively locked game file: %v", err)
	}
	file := findPatchedOfficialFile(t, value)
	if !file.SourceUnverified || file.HashPending || len(file.Chunks) != 3 {
		t.Fatalf("manifest-backed metadata was not retained under an exclusive lock: %+v", file)
	}
	if _, err := PrepareFile(context.Background(), file); err == nil {
		t.Fatal("PrepareFile unexpectedly read the locked game file")
	}
	if err := ValidateDraft(value); err != nil {
		t.Fatalf("locked-file metadata draft is invalid: %v", err)
	}
	if err := Validate(value); err != nil {
		t.Fatalf("manifest-backed plan is not network-valid: %v", err)
	}
}

func assertPatchedPreparedRefs(t *testing.T, prepared PreparedFile) {
	t.Helper()
	for _, ref := range prepared.File.Chunks {
		chunk := prepared.Chunks[ref.ChunkIndex]
		if chunk.Size != ref.Size || chunk.SHA1 == "" {
			t.Fatalf("prepared block does not describe actual content: %+v", chunk)
		}
	}
	if prepared.File.SHA1 == "" || prepared.File.SHA256 == "" {
		t.Fatal("prepared file has no whole-file digests")
	}
}

func TestPatchedGameStillRejectsMissingOfficialFiles(t *testing.T) {
	game := patchedOfficialFixture(t, nil, true)
	if _, err := (&Builder{}).Build(game); err == nil || !strings.Contains(err.Error(), "official source file is missing") {
		t.Fatalf("missing official game content was silently omitted: %v", err)
	}
}

func patchedOfficialOriginal() []byte {
	content := bytes.Repeat([]byte{0xa1}, 1024)
	content = append(content, bytes.Repeat([]byte{0xb2}, 1024)...)
	return append(content, bytes.Repeat([]byte{0xa1}, 1024)...)
}

func patchedOfficialFixture(t *testing.T, actual []byte, missing bool) model.GameInput {
	t.Helper()
	library := t.TempDir()
	gameRoot := filepath.Join(library, "steamapps", "common", "PatchedFixture")
	source := filepath.Join(gameRoot, filepath.FromSlash(patchedOfficialPath))
	cache := filepath.Join(library, "steamapps", "depotcache")
	for _, path := range []string{filepath.Dir(source), cache} {
		if err := os.MkdirAll(path, 0o755); err != nil {
			t.Fatal(err)
		}
	}
	if !missing {
		if err := os.WriteFile(source, actual, 0o600); err != nil {
			t.Fatal(err)
		}
	}
	acf := `"AppState" { "appid" "42" "name" "PatchedFixture" "installdir" "PatchedFixture" "InstalledDepots" { "99" { "manifest" "123" } } }`
	if err := os.WriteFile(filepath.Join(library, "steamapps", "appmanifest_42.acf"), []byte(acf), 0o600); err != nil {
		t.Fatal(err)
	}
	original := patchedOfficialOriginal()
	var entry protocol.PB
	entry.String(1, patchedOfficialPath)
	entry.Uint(2, uint64(len(original)))
	whole := sha1.Sum(original)
	entry.Bytes(5, whole[:])
	for offset := 0; offset < len(original); offset += 1024 {
		var chunk protocol.PB
		digest := sha1.Sum(original[offset : offset+1024])
		chunk.Bytes(1, digest[:])
		chunk.Uint(3, uint64(offset))
		chunk.Uint(4, 1024)
		chunk.Uint(5, 1024)
		entry.Message(6, chunk.Result())
	}
	var payload, metadata protocol.PB
	payload.Message(1, entry.Result())
	metadata.Uint(1, 99)
	metadata.Uint(2, 123)
	metadata.Uint(5, uint64(len(original)))
	var manifest []byte
	for _, section := range []struct {
		magic uint32
		data  []byte
	}{
		{manifestPayloadMagic, payload.Result()},
		{manifestMetadataMagic, metadata.Result()},
		{manifestSignatureMagic, nil},
	} {
		manifest = binary.LittleEndian.AppendUint32(manifest, section.magic)
		manifest = binary.LittleEndian.AppendUint32(manifest, uint32(len(section.data)))
		manifest = append(manifest, section.data...)
	}
	manifest = binary.LittleEndian.AppendUint32(manifest, manifestEndMagic)
	if err := os.WriteFile(filepath.Join(cache, "99_123.manifest"), manifest, 0o600); err != nil {
		t.Fatal(err)
	}
	return model.GameInput{AppID: 42, Name: "PatchedFixture", InstallPath: gameRoot, LibraryPath: library}
}

func findPatchedOfficialFile(t *testing.T, value *model.Plan) model.PlanFile {
	t.Helper()
	for _, file := range value.Files {
		if file.RelativePath == patchedOfficialPath {
			return file
		}
	}
	t.Fatal("transfer plan omitted the patched official game file")
	return model.PlanFile{}
}

func assertPatchedTestRefs(t *testing.T, value *model.Plan, file model.PlanFile, actual []byte) {
	t.Helper()
	for _, ref := range file.Chunks {
		chunk := value.Chunks[ref.ChunkIndex]
		if chunk.Size != ref.Size || ref.Offset < 0 || ref.Offset+ref.Size > int64(len(actual)) {
			t.Fatalf("reference does not address actual patched bytes: %+v", ref)
		}
		if chunk.SHA1 != patchedTestSHA1(actual[ref.Offset:ref.Offset+ref.Size]) {
			t.Fatalf("chunk %s has an official digest for modified source bytes", chunk.ID)
		}
	}
}

func patchedTestSHA1(content []byte) string {
	sum := sha1.Sum(content)
	return hex.EncodeToString(sum[:])
}
