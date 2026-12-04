package protocol

import (
	"bytes"
	"encoding/binary"
	"errors"
	"io"
	"strings"
	"testing"
)

func TestFrameReaderKeepsInFlightPayloadsSeparate(t *testing.T) {
	var first, second FrameReader
	firstPayload := bytes.Repeat([]byte{0x31}, 64*1024)
	secondPayload := bytes.Repeat([]byte{0xb2}, 32*1024)
	firstFrame, err := first.Read(bytes.NewReader(referenceFrame(Frame{
		Type: FrameChunkData, Flags: 17, StreamID: 23, Payload: firstPayload,
	})))
	if err != nil {
		t.Fatal(err)
	}
	for _, payload := range [][]byte{secondPayload, []byte("control payload")} {
		frame, err := second.Read(bytes.NewReader(referenceFrame(Frame{Type: FrameProgress, Payload: payload})))
		if err != nil || !bytes.Equal(frame.Payload, payload) {
			t.Fatalf("second reader returned the wrong frame: %v", err)
		}
		if firstFrame.Type != FrameChunkData || firstFrame.Flags != 17 || firstFrame.StreamID != 23 || !bytes.Equal(firstFrame.Payload, firstPayload) {
			t.Fatal("another in-flight frame overwrote the first reader's payload or header")
		}
	}

	// Reusing the owning reader is the explicit end of the previous payload's
	// lifetime. Smaller frames must use its existing storage.
	storage := &firstFrame.Payload[0]
	nextPayload := []byte("next chunk")
	next, err := first.Read(bytes.NewReader(referenceFrame(Frame{Type: FrameChunkData, Payload: nextPayload})))
	if err != nil || !bytes.Equal(next.Payload, nextPayload) {
		t.Fatalf("reused reader returned the wrong frame: %v", err)
	}
	if &next.Payload[0] != storage {
		t.Fatal("reader allocated another payload despite sufficient reusable capacity")
	}
}

func TestReadFrameRetainsIndependentPayloadOwnership(t *testing.T) {
	firstPayload := bytes.Repeat([]byte{0x51}, 4096)
	first, err := ReadFrame(bytes.NewReader(referenceFrame(Frame{Type: FrameChunkData, Payload: firstPayload})))
	if err != nil {
		t.Fatal(err)
	}
	second, err := ReadFrame(bytes.NewReader(referenceFrame(Frame{Type: FrameChunkData, Payload: bytes.Repeat([]byte{0xa6}, len(firstPayload))})))
	if err != nil {
		t.Fatal(err)
	}
	second.Payload[0] = 0
	if !bytes.Equal(first.Payload, firstPayload) {
		t.Fatal("independently read frames share payload storage")
	}
}

func TestFrameReaderPreservesFrameValidation(t *testing.T) {
	valid := referenceFrame(Frame{Type: FrameChunkData, Payload: []byte("payload")})
	corrupt := func(change func([]byte)) []byte {
		packet := bytes.Clone(valid)
		change(packet)
		return packet
	}
	cases := []struct {
		name    string
		packet  []byte
		message string
		cause   error
	}{
		{name: "magic", packet: corrupt(func(p []byte) { p[0] ^= 1 }), message: "invalid frame magic"},
		{name: "version", packet: corrupt(func(p []byte) { binary.LittleEndian.PutUint16(p[4:6], FrameVersion+1) }), message: "unsupported frame version"},
		{name: "size", packet: corrupt(func(p []byte) { binary.LittleEndian.PutUint32(p[16:20], MaxPayload+1) }), message: "frame payload exceeds limit"},
		{name: "checksum", packet: corrupt(func(p []byte) { p[len(p)-1] ^= 1 }), message: "frame checksum mismatch"},
		{name: "short header", packet: valid[:HeaderSize-1], cause: io.ErrUnexpectedEOF},
		{name: "short payload", packet: valid[:len(valid)-1], cause: io.ErrUnexpectedEOF},
	}
	for _, persistent := range []bool{false, true} {
		name := "owned"
		if persistent {
			name = "reused"
		}
		t.Run(name, func(t *testing.T) {
			var reusable FrameReader
			read := ReadFrame
			if persistent {
				read = reusable.Read
			}
			for _, tc := range cases {
				t.Run(tc.name, func(t *testing.T) {
					frame, err := read(bytes.NewReader(tc.packet))
					if err == nil || (tc.message != "" && !strings.Contains(err.Error(), tc.message)) || (tc.cause != nil && !errors.Is(err, tc.cause)) {
						t.Fatalf("invalid frame returned %v, want message=%q cause=%v", err, tc.message, tc.cause)
					}
					if len(frame.Payload) != 0 {
						t.Fatal("invalid frame exposed unverified payload data")
					}
					if persistent && cap(reusable.payload) > MaxPayload {
						t.Fatal("reader retained a payload above the protocol limit")
					}
					frame, err = read(bytes.NewReader(valid))
					if err != nil || !bytes.Equal(frame.Payload, []byte("payload")) {
						t.Fatalf("reader could not read a valid frame after an error: %v", err)
					}
				})
			}
		})
	}
}

func TestFrameReaderReusesPayloadWithoutAllocating(t *testing.T) {
	packet := referenceFrame(Frame{Type: FrameChunkData, Payload: bytes.Repeat([]byte{0x7c}, 64*1024)})
	reader := bytes.NewReader(packet)
	var reusable FrameReader
	if _, err := reusable.Read(reader); err != nil {
		t.Fatal(err)
	}
	allocations := testing.AllocsPerRun(100, func() {
		reader.Reset(packet)
		frame, err := reusable.Read(reader)
		if err != nil || frame.Payload[len(frame.Payload)-1] != 0x7c {
			t.Fatalf("reused read failed or changed payload: %v", err)
		}
	})
	if allocations != 0 {
		t.Fatalf("warmed frame reader allocated %.1f objects per frame", allocations)
	}
}
