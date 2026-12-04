package protocol

import (
	"fmt"
	"math"
	"strings"
	"unicode"
	"unicode/utf8"
)

type Hello struct {
	Protocol    string
	Alias       string
	Fingerprint string
	Receiving   bool
}

func EncodeHello(value Hello) []byte {
	var p PB
	p.String(1, value.Protocol)
	p.String(2, value.Alias)
	p.String(3, value.Fingerprint)
	p.Bool(4, value.Receiving)
	return p.Result()
}

func DecodeHello(data []byte) (Hello, error) {
	f, err := ParseFields(data)
	if err != nil {
		return Hello{}, err
	}
	return Hello{
		Protocol:    f.String(1),
		Alias:       f.String(2),
		Fingerprint: f.String(3),
		Receiving:   f.Bool(4),
	}, nil
}

type Decision struct {
	Accepted      bool
	TargetLibrary string
	LuaRoot       string
	Remember      bool
	Message       string
}

func EncodeDecision(value Decision) []byte {
	var p PB
	p.Bool(1, value.Accepted)
	p.String(2, value.TargetLibrary)
	p.String(3, value.LuaRoot)
	p.Bool(4, value.Remember)
	p.String(5, value.Message)
	return p.Result()
}

func DecodeDecision(data []byte) (Decision, error) {
	f, err := ParseFields(data)
	if err != nil {
		return Decision{}, err
	}
	return Decision{
		Accepted:      f.Bool(1),
		TargetLibrary: f.String(2),
		LuaRoot:       f.String(3),
		Remember:      f.Bool(4),
		Message:       f.String(5),
	}, nil
}

type PlanReady struct {
	Window        uint32
	Bitmap        []byte
	PresentChunks uint64
	InFlightBytes uint64
	Encodings     uint32
}

func EncodePlanReady(value PlanReady) []byte {
	var p PB
	p.Uint(1, uint64(value.Window))
	p.Bytes(2, value.Bitmap)
	p.Uint(3, value.PresentChunks)
	p.Uint(4, value.InFlightBytes)
	p.Uint(5, uint64(value.Encodings))
	return p.Result()
}

func DecodePlanReady(data []byte) (PlanReady, error) {
	f, err := ParseFields(data)
	if err != nil {
		return PlanReady{}, err
	}
	window := f.Uint(1)
	if window == 0 || window > 32 {
		return PlanReady{}, fmt.Errorf("invalid chunk window")
	}
	budget := f.Uint(4)
	if budget < 16*1024*1024 || budget > 64*1024*1024 {
		return PlanReady{}, fmt.Errorf("invalid raw byte window")
	}
	encodings := f.Uint(5)
	if encodings&1 == 0 || encodings & ^uint64(3) != 0 {
		return PlanReady{}, fmt.Errorf("invalid supported encodings")
	}
	return PlanReady{
		Window:        uint32(window),
		Bitmap:        f.Bytes(2),
		PresentChunks: f.Uint(3),
		InFlightBytes: budget,
		Encodings:     uint32(encodings),
	}, nil
}

type ChunkAck struct {
	Index   uint32
	OK      bool
	Message string
}

// FileRehashRequest asks the sender to materialize the actual bytes for the
// file(s) containing a chunk whose advertised manifest digest did not match.
// It is deliberately separate from ChunkAck: a checksum mismatch caused by a
// patched source is recoverable, while a normal transport/write failure is not.
type FileRehashRequest struct {
	Index   uint32
	FileIDs []string
}

func EncodeFileRehashRequest(value FileRehashRequest) []byte {
	var p PB
	p.Uint(1, uint64(value.Index))
	for _, id := range value.FileIDs {
		p.String(2, id)
	}
	return p.Result()
}

func DecodeFileRehashRequest(data []byte) (FileRehashRequest, error) {
	f, err := ParseFields(data)
	if err != nil {
		return FileRehashRequest{}, err
	}
	for number := range f.values {
		if number != 1 && number != 2 {
			return FileRehashRequest{}, fmt.Errorf("unexpected rehash request field")
		}
	}
	indexValues := f.values[1]
	if len(indexValues) != 1 || indexValues[0].Wire != 0 || indexValues[0].Uint > uint64(^uint32(0)) {
		return FileRehashRequest{}, fmt.Errorf("invalid rehash chunk index")
	}
	index := indexValues[0].Uint
	values := f.values[2]
	if len(values) == 0 || len(values) > 4096 {
		return FileRehashRequest{}, fmt.Errorf("rehash request has no file IDs")
	}
	ids := make([]string, 0, len(values))
	seen := make(map[string]struct{}, len(values))
	for _, value := range values {
		if value.Wire != 2 || len(value.Bytes) == 0 || len(value.Bytes) > 1024 {
			return FileRehashRequest{}, fmt.Errorf("invalid rehash file ID")
		}
		id := string(value.Bytes)
		if !utf8.ValidString(id) || strings.TrimSpace(id) == "" || strings.IndexFunc(id, unicode.IsControl) >= 0 {
			return FileRehashRequest{}, fmt.Errorf("invalid rehash file ID")
		}
		if _, exists := seen[id]; exists {
			return FileRehashRequest{}, fmt.Errorf("duplicate rehash file ID")
		}
		seen[id] = struct{}{}
		ids = append(ids, id)
	}
	if len(ids) == 0 {
		return FileRehashRequest{}, fmt.Errorf("rehash request has no file IDs")
	}
	return FileRehashRequest{Index: uint32(index), FileIDs: ids}, nil
}

func EncodeChunkAck(value ChunkAck) []byte {
	var p PB
	p.Uint(1, uint64(value.Index))
	p.Bool(2, value.OK)
	p.String(3, value.Message)
	return p.Result()
}

func DecodeChunkAck(data []byte) (ChunkAck, error) {
	f, err := ParseFields(data)
	if err != nil {
		return ChunkAck{}, err
	}
	index := f.Uint(1)
	if index > uint64(^uint32(0)) {
		return ChunkAck{}, fmt.Errorf("invalid chunk index")
	}
	return ChunkAck{
		Index:   uint32(index),
		OK:      f.Bool(2),
		Message: f.String(3),
	}, nil
}

type Finish struct {
	Status  string
	Message string
}

func EncodeFinish(value Finish) []byte {
	var p PB
	p.String(1, value.Status)
	p.String(2, value.Message)
	return p.Result()
}

func DecodeFinish(data []byte) (Finish, error) {
	f, err := ParseFields(data)
	if err != nil {
		return Finish{}, err
	}
	return Finish{Status: f.String(1), Message: f.String(2)}, nil
}

func EncodeError(message string) []byte {
	var p PB
	p.String(1, message)
	return p.Result()
}

func DecodeError(data []byte) string {
	f, err := ParseFields(data)
	if err != nil {
		return "Unknown peer error"
	}
	return f.String(1)
}

type Credit struct {
	Frames uint32
	Bytes  uint64
}

func EncodeCredit(value Credit) []byte {
	var p PB
	p.Uint(1, uint64(value.Frames))
	p.Uint(2, value.Bytes)
	return p.Result()
}

func DecodeCredit(data []byte) (Credit, error) {
	f, err := ParseFields(data)
	if err != nil {
		return Credit{}, err
	}
	return Credit{Frames: uint32(f.Uint(1)), Bytes: f.Uint(2)}, nil
}

type Progress struct {
	Status         string
	DiskBytes      int64
	DiskSpeed      float64
	InstalledBytes int64
	InstalledFiles int
	TotalFiles     int
}

func EncodeProgress(value Progress) []byte {
	var p PB
	p.String(1, value.Status)
	p.Uint(2, uint64(value.DiskBytes))
	p.Uint(3, uint64(math.Round(value.DiskSpeed)))
	p.Uint(4, uint64(value.InstalledBytes))
	p.Uint(5, uint64(value.InstalledFiles))
	p.Uint(6, uint64(value.TotalFiles))
	return p.Result()
}

func DecodeProgress(data []byte) (Progress, error) {
	f, err := ParseFields(data)
	if err != nil {
		return Progress{}, err
	}
	if status, exists := f.Last(1); exists && status.Wire != 2 {
		return Progress{}, fmt.Errorf("invalid progress status")
	}
	for field := 2; field <= 6; field++ {
		value, exists := f.Last(field)
		if exists && (value.Wire != 0 || value.Uint > math.MaxInt64) {
			return Progress{}, fmt.Errorf("invalid progress count in field %d", field)
		}
	}
	maxInt := uint64(^uint(0) >> 1)
	if f.Uint(5) > maxInt || f.Uint(6) > maxInt {
		return Progress{}, fmt.Errorf("invalid progress file count")
	}
	return Progress{
		Status:         f.String(1),
		DiskBytes:      int64(f.Uint(2)),
		DiskSpeed:      float64(f.Uint(3)),
		InstalledBytes: int64(f.Uint(4)),
		InstalledFiles: int(f.Uint(5)),
		TotalFiles:     int(f.Uint(6)),
	}, nil
}
