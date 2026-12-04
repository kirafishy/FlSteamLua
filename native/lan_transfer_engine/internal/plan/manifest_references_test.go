package plan

import (
	"reflect"
	"testing"
)

func TestInstalledManifestReferencesOverrideLuaAndMountedDepots(t *testing.T) {
	acf := `"AppState" {
		"InstalledDepots" { "99" { "manifest" "123" } }
		"MountedDepots" { "99" "456" "100" "777" }
	}`
	lua := `setManifestid(99, "999")
setManifestid(101, "888")`
	got, err := manifestReferences(acf, lua)
	want := map[uint32]string{99: "123"}
	if err != nil || !reflect.DeepEqual(got, want) {
		t.Fatalf("installed game plan mixed in uninstalled or pinned depots: got=%v want=%v err=%v", got, want, err)
	}
}

func TestManifestReferencesUseMountedDepotsWhenInstalledAbsent(t *testing.T) {
	acf := `"AppState" { "MountedDepots" { "99" "456" } }`
	got, err := manifestReferences(acf, `setManifestid(99, "999")`)
	if err != nil || !reflect.DeepEqual(got, map[uint32]string{99: "456"}) {
		t.Fatalf("mounted installed content was replaced by a Lua pin: got=%v err=%v", got, err)
	}
}

func TestManifestReferencesUseLuaWhenInstallationHasNoDepots(t *testing.T) {
	for _, acf := range []string{"", `"AppState" { "appid" "42" }`} {
		got, err := manifestReferences(acf, `setManifestid(99, "999")`)
		if err != nil || !reflect.DeepEqual(got, map[uint32]string{99: "999"}) {
			t.Fatalf("Lua-only installed game lost its local manifest: got=%v err=%v", got, err)
		}
	}
}
