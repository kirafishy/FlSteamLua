package protocol

import (
	"strconv"
	"strings"
	"testing"

	"flsteamlua/lan_transfer_engine/internal/model"
)

func TestFileRehashRequestV8RoundTrip(t *testing.T) {
	want := FileRehashRequest{Index: 0x12345678, FileIDs: []string{"file-a", "file-b"}}
	got, err := DecodeFileRehashRequest(EncodeFileRehashRequest(want))
	if err != nil {
		t.Fatal(err)
	}
	if got.Index != want.Index || len(got.FileIDs) != len(want.FileIDs) {
		t.Fatalf("rehash request changed: got %+v want %+v", got, want)
	}
	for i := range want.FileIDs {
		if got.FileIDs[i] != want.FileIDs[i] {
			t.Fatalf("rehash file ID %d changed: %q != %q", i, got.FileIDs[i], want.FileIDs[i])
		}
	}
}

func TestFileRehashRequestRejectsInvalidBoundaryValues(t *testing.T) {
	tests := []struct {
		name string
		data []byte
	}{
		{name: "missing index", data: func() []byte { var p PB; p.String(2, "file"); return p.Result() }()},
		{name: "missing IDs", data: func() []byte { var p PB; p.Uint(1, 0); return p.Result() }()},
		{name: "index overflow", data: func() []byte { var p PB; p.Uint(1, 1<<32); p.String(2, "file"); return p.Result() }()},
		{name: "negative encoded index", data: func() []byte { var p PB; p.Uint(1, uint64(1)<<63); p.String(2, "file"); return p.Result() }()},
		{name: "index wrong wire", data: func() []byte { var p PB; p.String(1, "zero"); p.String(2, "file"); return p.Result() }()},
		{name: "empty ID", data: func() []byte { var p PB; p.Uint(1, 0); p.String(2, ""); return p.Result() }()},
		{name: "whitespace ID", data: func() []byte { var p PB; p.Uint(1, 0); p.String(2, " \t "); return p.Result() }()},
		{name: "invalid UTF-8 ID", data: func() []byte { var p PB; p.Uint(1, 0); p.Bytes(2, []byte{0xff}); return p.Result() }()},
		{name: "control character ID", data: func() []byte { var p PB; p.Uint(1, 0); p.String(2, "file\x00id"); return p.Result() }()},
		{name: "duplicate ID", data: func() []byte { var p PB; p.Uint(1, 0); p.String(2, "file"); p.String(2, "file"); return p.Result() }()},
		{name: "ID too long", data: func() []byte { var p PB; p.Uint(1, 0); p.String(2, strings.Repeat("x", 1025)); return p.Result() }()},
		{name: "ID wrong wire", data: func() []byte { var p PB; p.Uint(1, 0); p.Uint(2, 3); return p.Result() }()},
		{name: "unknown field", data: func() []byte { var p PB; p.Uint(1, 0); p.String(2, "file"); p.Uint(3, 1); return p.Result() }()},
		{name: "too many IDs", data: func() []byte {
			var p PB
			p.Uint(1, 0)
			for i := 0; i < 4097; i++ {
				p.String(2, "x"+strconv.Itoa(i))
			}
			return p.Result()
		}()},
	}
	for _, test := range tests {
		t.Run(test.name, func(t *testing.T) {
			if _, err := DecodeFileRehashRequest(test.data); err == nil {
				t.Fatal("invalid rehash request was accepted")
			}
		})
	}
}

func TestPlanFileCarriesSourceVerificationMetadata(t *testing.T) {
	want := model.PlanFile{
		ID: "file", RelativePath: "payload.bin", Size: 7,
		SHA1: strings.Repeat("a", 40), SHA256: strings.Repeat("b", 64),
		Category: "patched", Selected: true, SourceUnverified: false,
		ExpectedSize: 8, PatchReason: "checksum",
		Chunks: []model.FileChunkRef{{ChunkIndex: 0, Offset: 0, Size: 7}},
	}
	got, err := DecodePlanFile(EncodePlanFile(want))
	if err != nil {
		t.Fatal(err)
	}
	if got.ID != want.ID || got.RelativePath != want.RelativePath || got.SourceUnverified != want.SourceUnverified ||
		got.ExpectedSize != want.ExpectedSize || got.PatchReason != want.PatchReason ||
		len(got.Chunks) != 1 || got.Chunks[0] != want.Chunks[0] {
		t.Fatalf("plan file source metadata changed: got %+v want %+v", got, want)
	}
}
