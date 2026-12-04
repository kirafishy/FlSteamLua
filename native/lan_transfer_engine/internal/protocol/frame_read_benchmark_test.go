package protocol

import (
	"bytes"
	"fmt"
	"testing"
)

var readFrameSink Frame

func BenchmarkReadChunkFrame(b *testing.B) {
	for _, size := range []int{32, 64 * 1024, 1024 * 1024, 4 * 1024 * 1024} {
		b.Run(fmt.Sprintf("payload-%d", size), func(b *testing.B) {
			data := bytes.Repeat([]byte{0x6b}, size)
			packet := referenceFrame(Frame{Type: FrameChunkData, Payload: EncodeChunkData(7, data)})
			for _, reuse := range []bool{false, true} {
				name := "owned"
				if reuse {
					name = "reused"
				}
				b.Run(name, func(b *testing.B) {
					reader := bytes.NewReader(packet)
					read := ReadFrame
					if reuse {
						reusable := new(FrameReader)
						read = reusable.Read
						if _, err := read(reader); err != nil {
							b.Fatal(err)
						}
					}
					b.ReportAllocs()
					b.SetBytes(int64(size))
					b.ResetTimer()
					for b.Loop() {
						reader.Reset(packet)
						frame, err := read(reader)
						if err != nil {
							b.Fatal(err)
						}
						readFrameSink = frame
					}
				})
			}
		})
	}
}
