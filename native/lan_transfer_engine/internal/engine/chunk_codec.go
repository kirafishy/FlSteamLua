package engine

import (
	"container/list"
	"fmt"
	"os"
	"sync"

	"github.com/pierrec/lz4/v4"

	"flsteamlua/lan_transfer_engine/internal/protocol"
)

// One encoder bounds compression workspace independently of recipient count.
// Encoded packets are immutable and can be shared before each connection's TLS.
type chunkEncoder struct {
	mu         sync.Mutex
	compressor lz4.Compressor
	scratch    []byte
	readMu     sync.Mutex
	files      map[string]*sourceHandle
	order      list.List
	closed     bool
}

type sourceHandle struct {
	file    *os.File
	element *list.Element
}

func newChunkEncoder() *chunkEncoder { return &chunkEncoder{files: make(map[string]*sourceHandle)} }

func chunkPreparationCapacity(rawSize int64) int64 {
	return int64(protocol.ChunkHeaderSize) + rawSize
}

func (e *chunkEncoder) prepare(index uint32, source outboundChunkSource, compression bool, reuse []byte) ([]byte, error) {
	size := protocol.ChunkHeaderSize + int(source.Size)
	packet := reuse
	if cap(packet) == size {
		packet = packet[:size]
	} else {
		packet = make([]byte, size)
	}
	n, readErr := e.read(source.Path, source.Offset, packet[protocol.ChunkHeaderSize:])
	if readErr != nil {
		return nil, readErr
	}
	if int64(n) != source.Size {
		return nil, fmt.Errorf("source chunk changed while transferring")
	}
	protocol.SetChunkMetadata(packet, index, protocol.EncodingRaw, n, n)
	if !compression || n < 4096 {
		return packet, nil
	}
	e.mu.Lock()
	defer e.mu.Unlock()
	// This single worker owns at most one <=17 MiB scratch buffer plus one
	// <=16 MiB compact result while the raw packet is still alive. This fixed
	// workspace is separate from the cache's 64 MiB reserved packet storage.
	bound := lz4.CompressBlockBound(n)
	if cap(e.scratch) < bound {
		e.scratch = make([]byte, bound)
	}
	compressed := e.scratch[:bound]
	encodedSize, err := e.compressor.CompressBlock(packet[protocol.ChunkHeaderSize:], compressed)
	if err != nil {
		return nil, err
	}
	// Trial per chunk also handles mixed files; incompressible data goes raw.
	if encodedSize == 0 || encodedSize > n-n/20 {
		return packet, nil
	}
	encoded := make([]byte, protocol.ChunkHeaderSize+encodedSize)
	protocol.SetChunkMetadata(encoded, index, protocol.EncodingLZ4, n, encodedSize)
	copy(encoded[protocol.ChunkHeaderSize:], compressed[:encodedSize])
	return encoded, nil
}

// A single source reader preserves disk locality and shares at most 64 open
// handles across recipients. Compression may overlap the next source read.
func (e *chunkEncoder) read(path string, offset int64, data []byte) (int, error) {
	e.readMu.Lock()
	defer e.readMu.Unlock()
	if e.closed {
		return 0, fmt.Errorf("source reader is closed")
	}
	handle := e.files[path]
	if handle == nil {
		file, err := os.Open(path)
		if err != nil {
			return 0, err
		}
		if len(e.files) == 64 {
			oldest := e.order.Front()
			oldPath := oldest.Value.(string)
			_ = e.files[oldPath].file.Close()
			delete(e.files, oldPath)
			e.order.Remove(oldest)
		}
		handle = &sourceHandle{file: file, element: e.order.PushBack(path)}
		e.files[path] = handle
	} else {
		e.order.MoveToBack(handle.element)
	}
	return handle.file.ReadAt(data, offset)
}

func (e *chunkEncoder) close() {
	e.readMu.Lock()
	defer e.readMu.Unlock()
	e.closed = true
	for _, handle := range e.files {
		_ = handle.file.Close()
	}
	clear(e.files)
	e.order.Init()
}

// Decoding allocates only to the validated plan size, never a peer's claim.
func decodeChunkPayload(chunk protocol.EncodedChunk, expected int64, buffer []byte) ([]byte, []byte, error) {
	if int64(chunk.RawSize) != expected {
		return nil, buffer, fmt.Errorf("chunk size mismatch")
	}
	if chunk.Encoding == protocol.EncodingRaw {
		return chunk.Data, buffer, nil
	}
	if cap(buffer) < chunk.RawSize {
		buffer = make([]byte, chunk.RawSize)
	} else {
		buffer = buffer[:chunk.RawSize]
	}
	n, err := lz4.UncompressBlock(chunk.Data, buffer)
	if err != nil {
		return nil, buffer, fmt.Errorf("decode LZ4 chunk: %w", err)
	}
	if n != chunk.RawSize {
		return nil, buffer, fmt.Errorf("decompressed chunk size mismatch")
	}
	return buffer[:n], buffer, nil
}
