package protocol

import (
	"bytes"
	"encoding/binary"
	"hash/crc32"
	"testing"
)

func TestEncodedChunkV8WireAndRoundTrip(t *testing.T) {
	for _, test := range []struct {
		name     string
		encoding uint8
		rawSize  int
		data     []byte
	}{
		{"raw small", EncodingRaw, 5, []byte("hello")},
		{"raw large", EncodingRaw, 64*1024 + 1, bytes.Repeat([]byte{0x97}, 64*1024+1)},
		{"LZ4 small frame", EncodingLZ4, 4096, []byte{0x1f, 0, 1, 0, 0xff, 0xff, 0, 0}},
		{"LZ4 large frame", EncodingLZ4, 2 * 1024 * 1024, bytes.Repeat([]byte{0x38}, 64*1024+1)},
	} {
		t.Run(test.name, func(t *testing.T) {
			const index = uint32(0x12345678)
			var output bytes.Buffer
			if err := WriteEncodedChunkFrame(&output, index, test.encoding, test.rawSize, test.data); err != nil {
				t.Fatal(err)
			}
			// Build the documented V8 packet independently of the production
			// metadata helper so field offset changes cannot hide in both sides.
			payload := make([]byte, 13+len(test.data))
			copy(payload[:4], []byte{0x78, 0x56, 0x34, 0x12})
			payload[4] = test.encoding
			binary.LittleEndian.PutUint32(payload[5:9], uint32(test.rawSize))
			binary.LittleEndian.PutUint32(payload[9:13], uint32(len(test.data)))
			copy(payload[13:], test.data)
			want := make([]byte, 24+len(payload))
			copy(want[:8], []byte{'F', 'L', 'S', 'T', 8, 0, 9, 0})
			binary.LittleEndian.PutUint32(want[16:20], uint32(len(payload)))
			binary.LittleEndian.PutUint32(want[20:24], crc32.Checksum(payload, crc32.MakeTable(crc32.Castagnoli)))
			copy(want[24:], payload)
			if !bytes.Equal(output.Bytes(), want) {
				t.Fatal("encoded chunk differs from its V8 wire contract")
			}
			frame, err := ReadFrame(&output)
			if err != nil || frame.Type != FrameChunkData {
				t.Fatalf("encoded frame round trip failed: type=%d error=%v", frame.Type, err)
			}
			chunk, err := DecodeEncodedChunkData(frame.Payload)
			if err != nil || chunk.Index != index || chunk.Encoding != test.encoding || chunk.RawSize != test.rawSize || !bytes.Equal(chunk.Data, test.data) {
				t.Fatalf("encoded metadata or payload changed: %+v error=%v", chunk, err)
			}
		})
	}
}

func TestEncodedChunkRejectsUnknownAndInvalidLengths(t *testing.T) {
	for _, test := range []struct {
		name        string
		encoding    uint8
		rawSize     uint32
		encodedSize uint32
		data        []byte
	}{
		{"unknown encoding", 255, 1, 1, []byte{1}},
		{"raw size exceeds allowance", EncodingRaw, MaxChunkSize + 1, 1, []byte{1}},
		{"truncated body", EncodingRaw, 2, 2, []byte{1}},
		{"trailing body", EncodingRaw, 1, 1, []byte{1, 2}},
		{"encoded size overflow", EncodingRaw, 1, ^uint32(0), []byte{1}},
		{"raw size mismatch", EncodingRaw, 2, 1, []byte{1}},
		{"compressed empty output", EncodingLZ4, 0, 1, []byte{1}},
		{"compressed empty input", EncodingLZ4, 4096, 0, nil},
		{"compressed equal size", EncodingLZ4, 2, 2, []byte{1, 2}},
		{"compressed larger size", EncodingLZ4, 1, 2, []byte{1, 2}},
	} {
		t.Run(test.name, func(t *testing.T) {
			payload := make([]byte, ChunkHeaderSize+len(test.data))
			payload[4] = test.encoding
			binary.LittleEndian.PutUint32(payload[5:9], test.rawSize)
			binary.LittleEndian.PutUint32(payload[9:13], test.encodedSize)
			copy(payload[ChunkHeaderSize:], test.data)
			// The enclosing CRC is valid. This verifies the network metadata
			// boundary rather than relying on the outer checksum to reject it.
			var wire bytes.Buffer
			if err := WriteFrame(&wire, Frame{Type: FrameChunkData, Payload: payload}); err != nil {
				t.Fatal(err)
			}
			frame, err := ReadFrame(&wire)
			if err != nil {
				t.Fatal(err)
			}
			if _, err := DecodeEncodedChunkData(frame.Payload); err == nil {
				t.Fatal("invalid chunk metadata was accepted")
			}
		})
	}
	for size := 0; size < ChunkHeaderSize; size++ {
		if _, err := DecodeEncodedChunkData(make([]byte, size)); err == nil {
			t.Fatalf("truncated metadata of %d bytes was accepted", size)
		}
	}
}

func TestEncodedChunkCRCProtectsMetadataAndData(t *testing.T) {
	for _, offset := range []int{0, 4, 5, 9, ChunkHeaderSize} {
		var output bytes.Buffer
		if err := WriteEncodedChunkFrame(&output, 37, EncodingRaw, 4, []byte("data")); err != nil {
			t.Fatal(err)
		}
		packet := bytes.Clone(output.Bytes())
		packet[HeaderSize+offset] ^= 0x80
		if _, err := ReadFrame(bytes.NewReader(packet)); err == nil {
			t.Fatalf("CRC did not cover chunk metadata/data offset %d", offset)
		}
	}
}

func TestPlanReadyV8NegotiatesRequiredBudgetsAndEncodings(t *testing.T) {
	for _, encoding := range []uint32{1 << EncodingRaw, 1<<EncodingRaw | 1<<EncodingLZ4} {
		for _, budget := range []uint64{16 * 1024 * 1024, 64 * 1024 * 1024} {
			want := PlanReady{Window: 32, Bitmap: []byte{0xa5}, PresentChunks: 4, InFlightBytes: budget, Encodings: encoding}
			got, err := DecodePlanReady(EncodePlanReady(want))
			if err != nil || got.Window != want.Window || got.InFlightBytes != want.InFlightBytes || got.Encodings != want.Encodings || got.PresentChunks != want.PresentChunks || !bytes.Equal(got.Bitmap, want.Bitmap) {
				t.Fatalf("V8 capability round trip changed: %+v error=%v", got, err)
			}
		}
	}
	for _, test := range []struct {
		name      string
		window    uint64
		budget    uint64
		encodings uint64
	}{
		{"missing budget", 16, 0, 3},
		{"insufficient budget", 16, 16*1024*1024 - 1, 3},
		{"excessive budget", 16, 64*1024*1024 + 1, 3},
		{"missing encodings", 16, 16 * 1024 * 1024, 0},
		{"raw not supported", 16, 16 * 1024 * 1024, 1 << EncodingLZ4},
		{"unknown encoding", 16, 16 * 1024 * 1024, 5},
		{"encoding overflow", 16, 16 * 1024 * 1024, uint64(1)<<32 | 1},
		{"missing chunk window", 0, 16 * 1024 * 1024, 3},
		{"excessive chunk window", 33, 16 * 1024 * 1024, 3},
		{"chunk window overflow", uint64(1)<<32 | 1, 16 * 1024 * 1024, 3},
	} {
		t.Run(test.name, func(t *testing.T) {
			var wire PB
			wire.Uint(1, test.window)
			wire.Uint(4, test.budget)
			wire.Uint(5, test.encodings)
			if _, err := DecodePlanReady(wire.Result()); err == nil {
				t.Fatal("invalid PlanReady capability was accepted")
			}
		})
	}
}
