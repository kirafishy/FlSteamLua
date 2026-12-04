package engine

import (
	"bytes"
	"encoding/binary"
	"math/rand"
	"os"
	"path/filepath"
	"testing"

	"flsteamlua/lan_transfer_engine/internal/protocol"
)

func TestChunkEncoderPreparesRawAndLZ4Content(t *testing.T) {
	incompressible := make([]byte, 64*1024)
	_, _ = rand.New(rand.NewSource(19)).Read(incompressible)
	compressible := bytes.Repeat([]byte("shared game content\x00"), 4096)
	for _, test := range []struct {
		name        string
		data        []byte
		compression bool
		encoding    uint8
	}{
		{"disabled", compressible, false, protocol.EncodingRaw},
		{"compressible", compressible, true, protocol.EncodingLZ4},
		{"incompressible", incompressible, true, protocol.EncodingRaw},
		{"small", bytes.Repeat([]byte{0x55}, 4095), true, protocol.EncodingRaw},
	} {
		t.Run(test.name, func(t *testing.T) {
			encoder := newChunkEncoder()
			defer encoder.close()
			packet, err := encoder.prepare(73, codecFixtureSource(t, test.data), test.compression, nil)
			if err != nil {
				t.Fatal(err)
			}
			if int64(cap(packet)) > chunkPreparationCapacity(int64(len(test.data))) {
				t.Fatal("encoder exceeded the shared-cache capacity reservation")
			}
			chunk, err := protocol.DecodeEncodedChunkData(packet)
			if err != nil {
				t.Fatal(err)
			}
			if chunk.Index != 73 || chunk.Encoding != test.encoding || chunk.RawSize != len(test.data) {
				t.Fatalf("unexpected encoded metadata: index=%d encoding=%d size=%d", chunk.Index, chunk.Encoding, chunk.RawSize)
			}
			if chunk.Encoding == protocol.EncodingLZ4 && len(chunk.Data) > len(test.data)-len(test.data)/20 {
				t.Fatal("LZ4 was selected without the required size saving")
			}
			decoded, scratch, err := decodeChunkPayload(chunk, int64(len(test.data)), nil)
			if err != nil || !bytes.Equal(decoded, test.data) {
				t.Fatalf("prepared chunk did not preserve the source range: bytes=%d error=%v", len(decoded), err)
			}
			if chunk.Encoding == protocol.EncodingRaw && scratch != nil {
				t.Fatal("raw decoding allocated a decompression buffer")
			}
			if chunk.Encoding == protocol.EncodingLZ4 && cap(scratch) != len(test.data) {
				t.Fatalf("decoder allocation differs from the validated plan size: %d", cap(scratch))
			}
		})
	}
}

func TestChunkEncoderPacketsRemainIndependent(t *testing.T) {
	encoder := newChunkEncoder()
	defer encoder.close()
	first := bytes.Repeat([]byte("first source range"), 4096)
	second := bytes.Repeat([]byte("different larger source range"), 8192)
	packet, err := encoder.prepare(1, codecFixtureSource(t, first), true, nil)
	if err != nil {
		t.Fatal(err)
	}
	snapshot := bytes.Clone(packet)
	if _, err := encoder.prepare(2, codecFixtureSource(t, second), true, nil); err != nil {
		t.Fatal(err)
	}
	if !bytes.Equal(packet, snapshot) {
		t.Fatal("later preparation overwrote a shared encoded packet")
	}
	chunk, err := protocol.DecodeEncodedChunkData(packet)
	if err != nil {
		t.Fatal(err)
	}
	decoded, _, err := decodeChunkPayload(chunk, int64(len(first)), nil)
	if err != nil || !bytes.Equal(decoded, first) {
		t.Fatalf("reusing encoder workspace changed an earlier packet: %v", err)
	}
}

func TestChunkEncoderUsesExclusiveRecycledRawPacket(t *testing.T) {
	encoder := newChunkEncoder()
	defer encoder.close()
	data := bytes.Repeat([]byte("raw source range"), 4096)
	source := codecFixtureSource(t, data)
	capacity := int(chunkPreparationCapacity(int64(len(data))))
	reuse := bytes.Repeat([]byte{0xee}, capacity)
	packet, err := encoder.prepare(17, source, false, reuse)
	if err != nil {
		t.Fatal(err)
	}
	if &packet[0] != &reuse[0] || cap(packet) != capacity {
		t.Fatal("raw preparation allocated despite an exact exclusive buffer")
	}
	chunk, err := protocol.DecodeEncodedChunkData(packet)
	if err != nil || chunk.Index != 17 || !bytes.Equal(chunk.Data, data) {
		t.Fatalf("recycled raw packet changed metadata or content: %v", err)
	}
	// A larger backing allocation must not be hidden by narrowing slice cap.
	larger := make([]byte, capacity+64)
	packet, err = encoder.prepare(18, source, false, larger)
	if err != nil {
		t.Fatal(err)
	}
	if &packet[0] == &larger[0] || cap(packet) != capacity {
		t.Fatal("raw preparation hid unreserved backing capacity")
	}
}

func TestChunkDecoderReusesValidatedBuffer(t *testing.T) {
	encoder := newChunkEncoder()
	defer encoder.close()
	data := bytes.Repeat([]byte("compressible source bytes"), 4096)
	packet, err := encoder.prepare(1, codecFixtureSource(t, data), true, nil)
	if err != nil {
		t.Fatal(err)
	}
	chunk, err := protocol.DecodeEncodedChunkData(packet)
	if err != nil || chunk.Encoding != protocol.EncodingLZ4 {
		t.Fatalf("fixture did not produce a valid LZ4 chunk: %v", err)
	}
	storage := make([]byte, len(data)+32)
	for index := len(data); index < len(storage); index++ {
		storage[index] = 0xa5
	}
	decoded, scratch, err := decodeChunkPayload(chunk, int64(len(data)), storage[:0])
	if err != nil || !bytes.Equal(decoded, data) {
		t.Fatalf("buffered decoder changed payload: %v", err)
	}
	if &scratch[0] != &storage[0] || &decoded[0] != &storage[0] || len(scratch) != len(data) {
		t.Fatal("decoder did not reuse the existing bounded workspace")
	}
	if !bytes.Equal(storage[len(data):], bytes.Repeat([]byte{0xa5}, 32)) {
		t.Fatal("decoder wrote beyond the validated raw range")
	}
}

func TestChunkDecoderRejectsClaimedSizeBeforeAllocating(t *testing.T) {
	for _, encoding := range []uint8{protocol.EncodingRaw, protocol.EncodingLZ4} {
		storage := bytes.Repeat([]byte{0x91}, 16)
		chunk := protocol.EncodedChunk{Encoding: encoding, RawSize: protocol.MaxChunkSize, Data: []byte{1}}
		data, scratch, err := decodeChunkPayload(chunk, 1, storage)
		if err == nil || data != nil {
			t.Fatalf("mismatched plan size was accepted for encoding %d", encoding)
		}
		if len(scratch) != len(storage) || &scratch[0] != &storage[0] || !bytes.Equal(storage, bytes.Repeat([]byte{0x91}, 16)) {
			t.Fatal("size rejection allocated or touched decompression workspace")
		}
	}
}

func TestChunkDecoderRejectsCorruptAndOversizedLZ4Output(t *testing.T) {
	encoder := newChunkEncoder()
	defer encoder.close()
	payload := bytes.Repeat([]byte("too much output"), 8192)
	packet, err := encoder.prepare(0, codecFixtureSource(t, payload), true, nil)
	if err != nil {
		t.Fatal(err)
	}
	chunk, err := protocol.DecodeEncodedChunkData(packet)
	if err != nil || chunk.Encoding != protocol.EncodingLZ4 {
		t.Fatalf("fixture did not compress: %v", err)
	}
	for _, test := range []struct {
		name    string
		encoded []byte
		size    int
	}{
		{"invalid block", []byte{0, 0}, 4096},
		{"output exceeds plan", chunk.Data, 1024},
		{"output shorter than plan", chunk.Data, len(payload) + 1},
	} {
		t.Run(test.name, func(t *testing.T) {
			wire := make([]byte, protocol.ChunkHeaderSize+len(test.encoded))
			protocol.SetChunkMetadata(wire, 0, protocol.EncodingLZ4, test.size, len(test.encoded))
			copy(wire[protocol.ChunkHeaderSize:], test.encoded)
			validated, err := protocol.DecodeEncodedChunkData(wire)
			if err != nil {
				t.Fatalf("fixture should reach the bounded LZ4 decoder: %v", err)
			}
			data, scratch, err := decodeChunkPayload(validated, int64(test.size), nil)
			if err == nil || data != nil {
				t.Fatal("corrupt compressed block was accepted")
			}
			if cap(scratch) != test.size {
				t.Fatalf("compressed input changed the plan-based allocation bound: %d", cap(scratch))
			}
		})
	}
}

func TestChunkEncoderRejectsTruncatedSource(t *testing.T) {
	encoder := newChunkEncoder()
	defer encoder.close()
	source := codecFixtureSource(t, []byte("short"))
	source.Size += 100
	if packet, err := encoder.prepare(0, source, true, nil); err == nil || packet != nil {
		t.Fatal("truncated source produced a prepared chunk")
	}
}

func TestChunkDecoderRejectsUnknownWireEncoding(t *testing.T) {
	var wire bytes.Buffer
	if err := protocol.WriteEncodedChunkFrame(&wire, 0, 255, 1, []byte{0x91}); err != nil {
		t.Fatal(err)
	}
	frame, err := protocol.ReadFrame(&wire)
	if err != nil {
		t.Fatalf("fixture should contain a valid frame checksum: %v", err)
	}
	if _, err := protocol.DecodeEncodedChunkData(frame.Payload); err == nil {
		t.Fatal("network boundary accepted an unknown compression encoding")
	}
	// A forged size is rejected at the same network boundary before the
	// decoder has an opportunity to allocate using it.
	frame.Payload[4] = protocol.EncodingRaw
	binary.LittleEndian.PutUint32(frame.Payload[5:9], uint32(protocol.MaxChunkSize+1))
	if _, err := protocol.DecodeEncodedChunkData(frame.Payload); err == nil {
		t.Fatal("network boundary accepted raw size above the frame allowance")
	}
}

func codecFixtureSource(t *testing.T, data []byte) outboundChunkSource {
	t.Helper()
	prefix := []byte("not part of the requested chunk")
	content := append(bytes.Clone(prefix), data...)
	content = append(content, []byte("unused trailing content")...)
	path := filepath.Join(t.TempDir(), "source.bin")
	if err := os.WriteFile(path, content, 0o600); err != nil {
		t.Fatal(err)
	}
	return outboundChunkSource{Path: path, Offset: int64(len(prefix)), Size: int64(len(data))}
}
