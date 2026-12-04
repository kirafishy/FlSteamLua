package plan

import (
	"crypto/sha1"
	"encoding/binary"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"flsteamlua/lan_transfer_engine/internal/protocol"
)

func TestInstalledGameIgnoresLuaOnlySharedRuntimeManifest(t *testing.T) {
	original := patchedOfficialOriginal()
	game := patchedOfficialFixture(t, original, false)
	acf := StringifyVDF(VDF{"appstate": map[string]any{
		"appid": "42", "name": "PatchedFixture", "installdir": "PatchedFixture",
		"installeddepots": map[string]any{"99": map[string]any{"manifest": "123"}},
		"shareddepots":    map[string]any{"228990": "228980"},
	}})
	if err := os.WriteFile(filepath.Join(game.LibraryPath, "steamapps", "appmanifest_42.acf"), []byte(acf), 0o600); err != nil {
		t.Fatal(err)
	}
	lua := "addappid(42)\nsetManifestid(99, \"999\")\nsetManifestid(228990, \"456\")\n"
	game.LuaPath = filepath.Join(game.LibraryPath, "42.lua")
	game.LuaEnabled = true
	if err := os.WriteFile(game.LuaPath, []byte(lua), 0o600); err != nil {
		t.Fatal(err)
	}
	cache := filepath.Join(game.LibraryPath, "steamapps", "depotcache")
	writeInstalledDepotTestManifest(t, filepath.Join(cache, "99_999.manifest"), 99, 999, "old-only.bin", []byte("old version"))
	writeInstalledDepotTestManifest(t, filepath.Join(cache, "228990_456.manifest"), 228990, 456,
		"_CommonRedist/DirectX/Jun2010/DXSETUP.exe", []byte("shared runtime outside this game"))

	value, err := (&Builder{}).Build(game)
	if err != nil {
		t.Fatalf("Lua-only shared runtime or old version blocked installed game: %v", err)
	}
	if !value.ManifestAvailable || len(value.Warnings) != 0 {
		t.Fatalf("installed manifest was replaced or supplemented by Lua pins: available=%v warnings=%v", value.ManifestAvailable, value.Warnings)
	}
	if value.LuaContent != lua || !value.LuaEnabled {
		t.Fatal("excluding Lua-only depots changed the transferred Lua script")
	}
	file := findPatchedOfficialFile(t, value)
	if file.Size != int64(len(original)) || file.SHA1 != patchedTestSHA1(original) || len(file.Chunks) != 3 {
		t.Fatalf("installed content used a stale Lua manifest: %+v", file)
	}
	for _, ref := range file.Chunks {
		if chunk := value.Chunks[ref.ChunkIndex]; chunk.SHA1 != patchedTestSHA1(original[ref.Offset:ref.Offset+ref.Size]) {
			t.Fatalf("installed chunk lost the selected ACF manifest digest: %+v", chunk)
		}
	}
	var manifests []string
	for _, entry := range value.Files {
		if entry.Category == "depotManifest" {
			manifests = append(manifests, entry.RelativePath)
		}
		if strings.Contains(entry.RelativePath, "_CommonRedist") || entry.RelativePath == "old-only.bin" {
			t.Fatalf("plan contains content outside the installed depot set: %s", entry.RelativePath)
		}
	}
	if len(manifests) != 1 || manifests[0] != "depotcache/99_123.manifest" {
		t.Fatalf("plan attached uninstalled manifests: %v", manifests)
	}
	if err := Validate(value); err != nil {
		t.Fatalf("installed-only plan is invalid: %v", err)
	}
	// Excluding a Lua-only runtime must not hide missing game content from the
	// installed main depot, even when older and shared manifests are present.
	if err := os.Remove(filepath.Join(game.InstallPath, filepath.FromSlash(patchedOfficialPath))); err != nil {
		t.Fatal(err)
	}
	if _, err := (&Builder{}).Build(game); err == nil || !strings.Contains(err.Error(), "official source file is missing") || !strings.Contains(err.Error(), strings.ToLower(patchedOfficialPath)) {
		t.Fatalf("missing installed game file was ignored: %v", err)
	}
}

func writeInstalledDepotTestManifest(t *testing.T, path string, depotID uint32, manifestID uint64, name string, content []byte) {
	t.Helper()
	digest := sha1.Sum(content)
	var file, chunk, payload, metadata protocol.PB
	file.String(1, name)
	file.Uint(2, uint64(len(content)))
	file.Bytes(5, digest[:])
	chunk.Bytes(1, digest[:])
	chunk.Uint(3, 0)
	chunk.Uint(4, uint64(len(content)))
	file.Message(6, chunk.Result())
	payload.Message(1, file.Result())
	metadata.Uint(1, uint64(depotID))
	metadata.Uint(2, manifestID)
	var data []byte
	for _, section := range []struct {
		magic uint32
		data  []byte
	}{
		{manifestPayloadMagic, payload.Result()},
		{manifestMetadataMagic, metadata.Result()},
		{manifestSignatureMagic, nil},
	} {
		data = binary.LittleEndian.AppendUint32(data, section.magic)
		data = binary.LittleEndian.AppendUint32(data, uint32(len(section.data)))
		data = append(data, section.data...)
	}
	data = binary.LittleEndian.AppendUint32(data, manifestEndMagic)
	if err := os.WriteFile(path, data, 0o600); err != nil {
		t.Fatal(err)
	}
}
