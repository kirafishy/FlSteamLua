package engine

import (
	"context"
	"crypto/sha1"
	"encoding/hex"
	"fmt"
	"io"
	"log"
	"os"
	"path/filepath"
	"reflect"
	"sort"
	"strings"
	"sync"
	"syscall"
	"time"
	"unsafe"

	"flsteamlua/lan_transfer_engine/internal/model"
	"flsteamlua/lan_transfer_engine/internal/plan"
	"flsteamlua/lan_transfer_engine/internal/protocol"
)

type incomingTransfer struct {
	engine        *Engine
	session       *sessionRuntime
	peer          *peerConn
	offer         model.OfferSummary
	targetLibrary string
	luaRoot       string
	plan          *model.Plan
	stagingRoot   string
	gameRoot      string
	files         map[string]*os.File
	fileOrder     []string
	filePaths     map[string]string
	targetPaths   map[string]string
	fileMap       map[string]model.PlanFile
	chunkRefs     map[uint32][]incomingChunkRef
	filePending   map[string]int
	present       []byte
	presentCount  int
	lastStateSave time.Time
	committed     bool
	steamCheck    func() (bool, error)
	received      bool
	pendingRehash map[string]bool
}

type chunkSource struct {
	Path   string
	Offset int64
	Size   int64
}

type incomingChunkRef struct {
	FileID string
	Offset int64
	Size   int64
}

type incomingFrame struct {
	peerRead
	reader *protocol.FrameReader
}

func (e *Engine) prepareIncoming(
	session *sessionRuntime,
	peer *peerConn,
	offer model.OfferSummary,
	targetLibrary, luaRoot string,
) (*incomingTransfer, error) {
	targetLibrary = strings.TrimSpace(targetLibrary)
	luaRoot = strings.TrimSpace(luaRoot)
	if targetLibrary == "" || luaRoot == "" || !filepath.IsAbs(targetLibrary) || !filepath.IsAbs(luaRoot) {
		return nil, fmt.Errorf("absolute target Steam library and Lua directories are required")
	}
	targetLibrary = filepath.Clean(targetLibrary)
	value := &incomingTransfer{
		engine: e, session: session, peer: peer, offer: offer,
		targetLibrary: targetLibrary, luaRoot: filepath.Clean(luaRoot),
		files: make(map[string]*os.File), filePaths: make(map[string]string),
		targetPaths: make(map[string]string), fileMap: make(map[string]model.PlanFile),
		chunkRefs:     make(map[uint32][]incomingChunkRef),
		pendingRehash: make(map[string]bool),
		steamCheck:    steamRunning,
	}
	if session != nil {
		session.mu.Lock()
		session.conn = peer
		session.mu.Unlock()
	}
	e.updateSession(session, func(data *model.Session) {
		data.Status = "preparing"
		data.TargetLibrary = targetLibrary
		data.TotalFiles = offer.FileCount
	})
	return value, nil
}

func (r *incomingTransfer) run(ctx context.Context) error {
	defer func() {
		if !r.committed && r.plan != nil && r.present != nil {
			if err := r.saveState(); err != nil {
				log.Printf("LAN transfer: save incoming state: %v", err)
			}
		}
		r.closeFiles()
	}()
	startFrame, err := r.readFrame(ctx)
	if err != nil {
		if ctx.Err() == nil {
			r.engine.markSessionError(r.session, err)
		}
		return err
	}
	if startFrame.Type != protocol.FramePlanStart {
		return fmt.Errorf("expected plan start")
	}
	start, err := protocol.DecodePlanStart(startFrame.Payload)
	if err != nil {
		return err
	}
	if start.FileCount <= 0 || start.FileCount > 2_000_000 ||
		start.ChunkCount < 0 || start.ChunkCount > 10_000_000 {
		return fmt.Errorf("transfer plan is too large")
	}
	if start.PlanID == "" || start.BundleID != r.offer.BundleID || start.AppID != r.offer.AppID ||
		start.FileCount != r.offer.FileCount || start.ChunkCount != r.offer.ChunkCount {
		return fmt.Errorf("transfer plan does not match accepted offer")
	}
	files := make([]model.PlanFile, 0, start.FileCount)
	chunks := make([]model.Chunk, 0, start.ChunkCount)
	for {
		frame, err := r.readFrame(ctx)
		if err != nil {
			if ctx.Err() == nil {
				r.engine.markSessionError(r.session, err)
			}
			return err
		}
		switch frame.Type {
		case protocol.FramePlanFiles:
			batch, err := protocol.DecodePlanFiles(frame.Payload)
			if err != nil {
				return err
			}
			files = append(files, batch...)
			if len(files) > start.FileCount {
				return fmt.Errorf("transfer plan exceeds declared file count")
			}
		case protocol.FramePlanChunks:
			batch, err := protocol.DecodePlanChunks(frame.Payload)
			if err != nil {
				return err
			}
			chunks = append(chunks, batch...)
			if len(chunks) > start.ChunkCount {
				return fmt.Errorf("transfer plan exceeds declared chunk count")
			}
		case protocol.FramePlanEnd:
			goto planComplete
		case protocol.FrameCancel:
			return r.cancelled(protocol.DecodeError(frame.Payload))
		default:
			return fmt.Errorf("unexpected plan frame %d", frame.Type)
		}
	}
planComplete:
	if len(files) != start.FileCount || len(chunks) != start.ChunkCount {
		return fmt.Errorf("plan metadata count mismatch")
	}
	r.plan = &model.Plan{
		ID: start.PlanID, AppID: start.AppID, GameName: start.GameName,
		InstallDir: start.InstallDir, CoverURL: start.CoverURL,
		SourceAppManifest: start.SourceAppManifest, LuaContent: start.LuaContent,
		LuaEnabled: start.LuaEnabled, ManifestAvailable: start.ManifestAvailable,
		Warnings: start.Warnings, Files: files, Chunks: chunks, CreatedAt: time.Now().Unix(),
	}
	if err := r.validatePlan(); err != nil {
		return err
	}
	if start.TotalBytes != selectedBytes(r.plan) {
		return fmt.Errorf("transfer plan byte count mismatch")
	}
	if err := r.prepareStaging(); err != nil {
		r.engine.markSessionError(r.session, err)
		return err
	}
	if err := ctx.Err(); err != nil {
		return err
	}
	presentCount, err := r.buildPresent(ctx)
	if err != nil {
		r.engine.markSessionError(r.session, err)
		return err
	}
	r.presentCount = presentCount
	r.engine.updateSession(r.session, func(data *model.Session) {
		data.Status = "transferring"
		data.TotalBytes = selectedBytes(r.plan)
		data.TotalChunks = len(r.plan.Chunks)
		data.TotalFiles = len(r.plan.Files)
		data.CompletedChunks = presentCount
		data.CachedChunks = presentCount
		data.TransferredBytes = r.bytesForPresent()
		summary := plan.Summary(r.plan)
		data.PatchFiles = append([]model.FileSummary(nil), summary.PatchedFiles...)
		data.PatchedBytes = summary.PatchedBytes
		data.CalculationFile = ""
	})
	if err := r.peer.write(protocol.Frame{
		Type: protocol.FramePlanReady,
		Payload: protocol.EncodePlanReady(protocol.PlanReady{
			Window: sendSessionChunks, Bitmap: r.present, PresentChunks: uint64(presentCount),
			InFlightBytes: uint64(sendSessionBytes), Encodings: 3,
		}),
	}); err != nil {
		return err
	}
	r.session.mu.Lock()
	r.session.sendProgress = true
	r.session.mu.Unlock()
	r.engine.emitSession(r.session)
	if err := r.receiveData(ctx); err != nil {
		return err
	}
	if !r.received {
		return nil
	}
	// Receipt has ended the verified data exchange. Installation now
	// belongs to this receive task and must survive the sender disconnecting.
	r.session.mu.Lock()
	r.session.sendProgress = false
	if r.session.conn == r.peer {
		r.session.conn = nil
	}
	r.session.mu.Unlock()
	r.peer.close()
	r.closeFiles()
	return r.finishInstallation(ctx)
}

func (r *incomingTransfer) validatePlan() error {
	return validateNetworkPlan(r.plan)
}

func validateNetworkPlan(value *model.Plan) error {
	if err := plan.Validate(value); err != nil {
		return err
	}
	for _, file := range value.Files {
		if file.HashPending {
			return fmt.Errorf("pending file hash is not allowed in a network plan")
		}
		if file.SourceUnverified &&
			(file.Category != "official" || file.ExpectedSize < 0 || file.Size != file.ExpectedSize || file.SHA1 == "") {
			return fmt.Errorf("invalid unverified source file")
		}
	}
	return nil
}

func validatePlanRevision(previous, next *model.Plan, requested map[string]bool) error {
	if previous == nil || next == nil || previous.AppID != next.AppID ||
		previous.GameName != next.GameName || previous.CoverURL != next.CoverURL ||
		previous.InstallDir != next.InstallDir || previous.SourceAppManifest != next.SourceAppManifest ||
		previous.LuaContent != next.LuaContent || previous.LuaEnabled != next.LuaEnabled ||
		previous.ManifestAvailable != next.ManifestAvailable || !reflect.DeepEqual(previous.Warnings, next.Warnings) ||
		len(previous.Files) != len(next.Files) {
		return fmt.Errorf("revised transfer plan changed immutable metadata")
	}
	if err := validateNetworkPlan(next); err != nil {
		return err
	}
	oldFiles := make(map[string]model.PlanFile, len(previous.Files))
	for _, file := range previous.Files {
		oldFiles[file.ID] = file
	}
	newFiles := make(map[string]model.PlanFile, len(next.Files))
	for _, file := range next.Files {
		newFiles[file.ID] = file
	}
	for id, oldFile := range oldFiles {
		newFile, ok := newFiles[id]
		if !ok {
			return fmt.Errorf("revised plan removed file %s", id)
		}
		if requested[id] {
			if oldFile.Category != "official" || !oldFile.SourceUnverified ||
				newFile.RelativePath != oldFile.RelativePath || newFile.Selected != oldFile.Selected ||
				newFile.ExpectedSize != oldFile.ExpectedSize || newFile.SourceModified != oldFile.SourceModified ||
				newFile.SourceUnverified || newFile.HashPending || newFile.SHA1 == "" || newFile.SHA256 == "" ||
				(newFile.Category != "patched" && newFile.Category != "official") {
				return fmt.Errorf("invalid revised category for file %s", id)
			}
			continue
		}
		if oldFile.RelativePath != newFile.RelativePath || oldFile.Size != newFile.Size ||
			oldFile.SHA1 != newFile.SHA1 || oldFile.SHA256 != newFile.SHA256 || oldFile.Category != newFile.Category ||
			oldFile.Selected != newFile.Selected || oldFile.SourceUnverified != newFile.SourceUnverified ||
			oldFile.ExpectedSize != newFile.ExpectedSize || oldFile.PatchReason != newFile.PatchReason ||
			oldFile.SourceModified != newFile.SourceModified || newFile.HashPending ||
			!sameChunkRefs(previous, oldFile, next, newFile) {
			return fmt.Errorf("revised plan changed an unrequested file")
		}
	}
	for id := range requested {
		if _, ok := oldFiles[id]; !ok {
			return fmt.Errorf("revised plan omitted requested file %s", id)
		}
	}
	return nil
}

func (r *incomingTransfer) updateCalculationStatus() {
	paths := make([]string, 0, len(r.pendingRehash))
	for id := range r.pendingRehash {
		if file, ok := r.fileMap[id]; ok {
			paths = append(paths, file.RelativePath)
		}
	}
	sort.Strings(paths)
	r.engine.updateSession(r.session, func(session *model.Session) {
		session.Status = "preparing"
		session.CalculationFile = strings.Join(paths, ", ")
	})
}

func sameChunkRefs(left *model.Plan, leftFile model.PlanFile, right *model.Plan, rightFile model.PlanFile) bool {
	if len(leftFile.Chunks) != len(rightFile.Chunks) {
		return false
	}
	leftRefs := append([]model.FileChunkRef(nil), leftFile.Chunks...)
	rightRefs := append([]model.FileChunkRef(nil), rightFile.Chunks...)
	sort.Slice(leftRefs, func(i, j int) bool { return leftRefs[i].Offset < leftRefs[j].Offset })
	sort.Slice(rightRefs, func(i, j int) bool { return rightRefs[i].Offset < rightRefs[j].Offset })
	for index, leftRef := range leftRefs {
		rightRef := rightRefs[index]
		if leftRef.Offset != rightRef.Offset || leftRef.Size != rightRef.Size ||
			int(leftRef.ChunkIndex) >= len(left.Chunks) || int(rightRef.ChunkIndex) >= len(right.Chunks) {
			return false
		}
		leftChunk, rightChunk := left.Chunks[leftRef.ChunkIndex], right.Chunks[rightRef.ChunkIndex]
		if leftChunk != rightChunk {
			return false
		}
	}
	return true
}

func (r *incomingTransfer) prepareStaging() error {
	if err := plan.SafeName(r.offer.BundleID); err != nil {
		return fmt.Errorf("invalid transfer bundle ID")
	}
	r.stagingRoot = filepath.Join(
		r.targetLibrary, "steamapps", ".flsteamlua", "incoming", r.offer.BundleID,
	)
	r.gameRoot = filepath.Join(r.stagingRoot, "game")
	if err := ensureContainedPath(r.targetLibrary, r.gameRoot); err != nil {
		return err
	}
	if err := os.MkdirAll(r.gameRoot, 0o755); err != nil {
		return err
	}
	if err := os.MkdirAll(filepath.Join(r.stagingRoot, "depotcache"), 0o755); err != nil {
		return err
	}
	for _, file := range r.plan.Files {
		staged, err := r.stagedPath(file)
		if err != nil {
			return err
		}
		r.filePaths[file.ID] = staged
		r.targetPaths[file.ID] = r.installPath(file)
		if err := ensureContainedPath(r.targetLibrary, staged); err != nil {
			return err
		}
		if err := ensureContainedPath(r.targetLibrary, r.targetPaths[file.ID]); err != nil {
			return err
		}
		r.fileMap[file.ID] = file
		for _, ref := range file.Chunks {
			r.chunkRefs[ref.ChunkIndex] = append(r.chunkRefs[ref.ChunkIndex], incomingChunkRef{
				FileID: file.ID, Offset: ref.Offset, Size: ref.Size,
			})
		}
	}
	r.engine.updateSession(r.session, func(data *model.Session) {
		data.TotalFiles = len(r.plan.Files)
	})
	return nil
}

func (r *incomingTransfer) buildPresent(ctx context.Context) (int, error) {
	bits := make([]byte, (len(r.plan.Chunks)+7)/8)
	idPath := filepath.Join(r.stagingRoot, "state.id")
	bitsPath := filepath.Join(r.stagingRoot, "state.bits")
	if stateID, err := os.ReadFile(idPath); err == nil && strings.TrimSpace(string(stateID)) == r.plan.ID {
		if existing, err := os.ReadFile(bitsPath); err == nil && len(existing) == len(bits) {
			copy(bits, existing)
		}
	}
	r.present = bits
	// Initial manifest chunks cannot be inferred from an installed target or an
	// old bitmap: either may describe official bytes while the sender has a
	// same-size patch. They become reusable only after a revised plan supplies
	// the sender's actual digest. Chunk bitmap reuse remains enabled for verified
	// files and for subsequent revised plans.
	for index := range r.plan.Chunks {
		if r.chunkSourceUnverified(index) {
			r.clear(index)
		}
	}
	// A persisted bit is only a hint. Re-read the referenced bytes before
	// trusting it; the target or staging file may have changed while paused.
	for index := range r.plan.Chunks {
		if err := ctx.Err(); err != nil {
			return 0, err
		}
		if !r.has(index) {
			continue
		}
		if err := r.verifyPresentChunk(index); err != nil {
			r.clear(index)
		}
	}
	if !r.complete() {
		sources, err := r.localChunkSources(ctx)
		if err != nil {
			log.Printf("local chunk index unavailable: %v", err)
		}
		for index, chunk := range r.plan.Chunks {
			if err := ctx.Err(); err != nil {
				return 0, err
			}
			if r.has(index) {
				continue
			}
			for _, source := range sources[chunk.ID] {
				if source.Size != chunk.Size {
					continue
				}
				data, err := readChunkSource(source)
				if err != nil || !chunkDigestMatches(chunk, data) {
					continue
				}
				if r.chunkNeedsStaging(index, source) {
					if err := r.writeChunk(index, data); err != nil {
						return 0, err
					}
				}
				r.set(index)
				break
			}
		}
	}
	if err := r.saveState(); err != nil {
		return 0, err
	}
	r.presentCount = r.countPresent()
	required := int64(0)
	for _, file := range r.plan.Files {
		if file.Size == 0 {
			if info, err := os.Stat(r.targetPaths[file.ID]); err != nil || info.Size() != 0 {
				if _, err := r.ensureStagedFile(file); err != nil {
					return 0, err
				}
			}
		}
		if r.fileNeedsStaging(file) {
			allocated := int64(0)
			if info, err := os.Stat(r.filePaths[file.ID]); err == nil {
				allocated = info.Size()
			}
			if file.Size > allocated {
				required += file.Size - allocated
			}
		}
	}
	if free, err := freeDiskBytes(r.targetLibrary); err == nil && free < uint64(required+128*1024*1024) {
		return 0, fmt.Errorf("not enough free space in the selected Steam library")
	}
	r.filePending = make(map[string]int, len(r.plan.Files))
	readyFiles := 0
	for _, file := range r.plan.Files {
		remaining := 0
		for _, ref := range file.Chunks {
			if !r.has(int(ref.ChunkIndex)) {
				remaining++
			}
		}
		r.filePending[file.ID] = remaining
		if remaining == 0 {
			readyFiles++
		}
	}
	r.engine.updateSession(r.session, func(data *model.Session) {
		data.InstalledBytes = r.bytesForPresent()
		data.InstalledFiles = readyFiles
	})
	return r.presentCount, nil
}

func (r *incomingTransfer) localChunkSources(ctx context.Context) (map[string][]chunkSource, error) {
	result := make(map[string][]chunkSource)
	config := r.engine.currentConfig()
	// Staging is always a trusted source: its bytes were accepted by this
	// receiver in an earlier session. Staging and target are both candidates;
	// every candidate is read and checked against the chunk digest before reuse.
	// This also lets the receiver skip stock data while detecting same-size
	// patches instead of trusting target path/size alone.
	for _, file := range r.plan.Files {
		if err := ctx.Err(); err != nil {
			return nil, err
		}
		addSource := func(path string, allow bool) {
			if !allow {
				return
			}
			info, err := os.Stat(path)
			if err != nil || info.IsDir() {
				return
			}
			for _, ref := range file.Chunks {
				if info.Size() < ref.Offset+ref.Size {
					continue
				}
				id := r.plan.Chunks[ref.ChunkIndex].ID
				result[id] = append(result[id], chunkSource{Path: path, Offset: ref.Offset, Size: ref.Size})
			}
		}
		allowCachedContent := file.Category != "official" || !file.SourceUnverified
		addSource(r.filePaths[file.ID], allowCachedContent)
		addSource(r.targetPaths[file.ID], allowCachedContent)
		if file.Category == "depotManifest" && config.SteamPath != "" {
			addSource(filepath.Join(config.SteamPath, "depotcache", filepath.Base(file.RelativePath)), true)
		}
	}
	// Reuse manifest-declared offsets from locally installed files. The planner
	// now indexes these from metadata only; each candidate is still read and
	// checked against the incoming chunk digest before it can be reused. This
	// preserves moved/renamed-file reuse without hashing the receiver's game in
	// advance.
	keys, err := plan.LoadDepotKeys(config.KeyCacheRoot)
	if err != nil {
		return result, err
	}
	common := filepath.Join(r.targetLibrary, "steamapps", "common", r.plan.InstallDir)
	local, err := (&plan.Builder{
		Config: config, Keys: keys, AllowMissingOfficial: true, Context: ctx,
	}).Build(model.GameInput{
		AppID: r.plan.AppID, Name: r.plan.GameName, InstallPath: common,
		LibraryPath: r.targetLibrary,
		LuaPath:     filepath.Join(r.luaRoot, fmt.Sprintf("%d.lua", r.plan.AppID)),
	})
	if err != nil {
		return result, err
	}
	incomingByDigest := make(map[string][]uint32, len(r.plan.Chunks))
	for index, chunk := range r.plan.Chunks {
		if !r.chunkSourceUnverified(index) {
			key := fmt.Sprintf("%d:%s", chunk.Size, chunk.SHA1)
			incomingByDigest[key] = append(incomingByDigest[key], uint32(index))
		}
	}
	for _, file := range local.Files {
		for _, ref := range file.Chunks {
			if int(ref.ChunkIndex) >= len(local.Chunks) {
				continue
			}
			candidate := local.Chunks[ref.ChunkIndex]
			path := file.SourcePath
			if path == "" {
				continue
			}
			key := fmt.Sprintf("%d:%s", candidate.Size, candidate.SHA1)
			for _, index := range incomingByDigest[key] {
				result[r.plan.Chunks[index].ID] = append(result[r.plan.Chunks[index].ID], chunkSource{
					Path: path, Offset: ref.Offset, Size: ref.Size,
				})
			}
		}
	}
	select {
	case <-ctx.Done():
		return nil, ctx.Err()
	default:
	}
	return result, nil
}

func (r *incomingTransfer) chunkSourceUnverified(index int) bool {
	for _, ref := range r.chunkRefs[uint32(index)] {
		file := r.fileMap[ref.FileID]
		if file.Category == "official" && file.SourceUnverified {
			return true
		}
	}
	return false
}

func (r *incomingTransfer) readFrame(ctx context.Context) (protocol.Frame, error) {
	var reader protocol.FrameReader
	return r.readFrameInto(ctx, &reader)
}

func (r *incomingTransfer) readFrameInto(ctx context.Context, reader *protocol.FrameReader) (protocol.Frame, error) {
	_ = r.peer.conn.SetReadDeadline(time.Now().Add(60 * time.Second))
	if err := ctx.Err(); err != nil {
		return protocol.Frame{}, err
	}
	frame, err := r.peer.readInto(reader)
	if ctx.Err() != nil {
		return protocol.Frame{}, ctx.Err()
	}
	return frame, err
}

func readChunkSource(source chunkSource) ([]byte, error) {
	file, err := os.Open(source.Path)
	if err != nil {
		return nil, err
	}
	defer file.Close()
	data := make([]byte, source.Size)
	_, err = file.ReadAt(data, source.Offset)
	return data, err
}

func chunkDigestMatches(chunk model.Chunk, data []byte) bool {
	if int64(len(data)) != chunk.Size || chunk.SHA1 == "" {
		return false
	}
	sum := sha1.Sum(data)
	return strings.EqualFold(hex.EncodeToString(sum[:]), chunk.SHA1)
}

func (r *incomingTransfer) verifyPresentChunk(index int) error {
	chunk := r.plan.Chunks[index]
	for _, ref := range r.chunkRefs[uint32(index)] {
		path := r.filePaths[ref.FileID]
		if _, err := os.Stat(path); os.IsNotExist(err) {
			path = r.targetPaths[ref.FileID]
		}
		if info, err := os.Stat(path); err != nil || info.Size() != r.fileMap[ref.FileID].Size {
			return fmt.Errorf("cached file size mismatch")
		}
		data, err := readChunkSource(chunkSource{Path: path, Offset: ref.Offset, Size: ref.Size})
		if err != nil || !chunkDigestMatches(chunk, data) {
			return fmt.Errorf("cached chunk checksum mismatch")
		}
	}
	return nil
}

func (r *incomingTransfer) chunkNeedsStaging(index int, source chunkSource) bool {
	for _, ref := range r.chunkRefs[uint32(index)] {
		if info, err := os.Stat(r.targetPaths[ref.FileID]); err != nil || info.Size() != r.fileMap[ref.FileID].Size {
			return true
		}
		if _, err := os.Stat(r.filePaths[ref.FileID]); err == nil ||
			!strings.EqualFold(filepath.Clean(source.Path), filepath.Clean(r.targetPaths[ref.FileID])) || source.Offset != ref.Offset {
			return true
		}
	}
	return false
}

func (r *incomingTransfer) receiveData(ctx context.Context) error {
	readCtx, cancelRead := context.WithCancel(ctx)
	frames := make(chan incomingFrame, 2)
	// Each reader owns its payload until the consumer returns it. Four slots
	// cover the current frame, two queued frames and the next TLS read.
	var readers [4]protocol.FrameReader
	available := make(chan *protocol.FrameReader, len(readers))
	for index := range readers {
		available <- &readers[index]
	}
	readDone := make(chan struct{})
	go func() {
		defer close(readDone)
		for {
			var reader *protocol.FrameReader
			select {
			case reader = <-available:
			case <-readCtx.Done():
				return
			}
			frame, err := r.readFrameInto(readCtx, reader)
			select {
			case frames <- incomingFrame{peerRead: peerRead{frame: frame, err: err}, reader: reader}:
			case <-readCtx.Done():
				return
			}
			if err != nil {
				return
			}
		}
	}()
	defer func() {
		cancelRead()
		// Unblock an idle TLS read, then join it before the session closes.
		// readFrame checks cancellation after setting its own deadline so it
		// cannot replace this deadline and start another blocking read.
		_ = r.peer.conn.SetReadDeadline(time.Now())
		<-readDone
	}()
	var currentReader *protocol.FrameReader
	var decodedBuffer []byte
	nextFrame := func() (protocol.Frame, error) {
		if currentReader != nil {
			available <- currentReader
			currentReader = nil
		}
		select {
		case received := <-frames:
			currentReader = received.reader
			if received.err != nil {
				if ctx.Err() == nil {
					r.engine.markSessionError(r.session, received.err)
				}
				return protocol.Frame{}, received.err
			}
			return received.frame, nil
		case <-ctx.Done():
			return protocol.Frame{}, ctx.Err()
		}
	}
	for {
		frame, frameErr := nextFrame()
		if frameErr != nil {
			return frameErr
		}
		switch frame.Type {
		case protocol.FrameChunkData:
			if err := ctx.Err(); err != nil {
				return err
			}
			encoded, err := protocol.DecodeEncodedChunkData(frame.Payload)
			if err != nil {
				return err
			}
			index := encoded.Index
			if int(index) >= len(r.plan.Chunks) {
				return fmt.Errorf("chunk index out of range")
			}
			chunk := r.plan.Chunks[index]
			data, buffer, err := decodeChunkPayload(encoded, chunk.Size, decodedBuffer)
			decodedBuffer = buffer
			if err != nil {
				return err
			}
			r.engine.updateSession(r.session, func(session *model.Session) {
				session.NetworkBytes += int64(len(encoded.Data))
				session.RawNetworkBytes += chunk.Size
			})
			if chunk.SHA1 != "" {
				sum := sha1.Sum(data)
				if !strings.EqualFold(hex.EncodeToString(sum[:]), chunk.SHA1) {
					fileIDs := make([]string, 0)
					seenFiles := make(map[string]bool)
					for _, ref := range r.chunkRefs[index] {
						file := r.fileMap[ref.FileID]
						if file.SourceUnverified && file.Category == "official" && !seenFiles[ref.FileID] {
							seenFiles[ref.FileID] = true
							fileIDs = append(fileIDs, ref.FileID)
							r.pendingRehash[ref.FileID] = true
						}
					}
					message := "chunk checksum mismatch"
					if len(fileIDs) != 0 {
						// The request establishes why the following negative ACK is
						// recoverable. Each failed in-flight index gets its own pair,
						// even when another chunk already requested the same file.
						if err := r.peer.write(protocol.Frame{Type: protocol.FrameRehashRequest, Payload: protocol.EncodeFileRehashRequest(protocol.FileRehashRequest{
							Index: index, FileIDs: fileIDs,
						})}); err != nil {
							return err
						}
						message = "rehash requested"
					}
					if err := r.peer.write(protocol.Frame{Type: protocol.FrameChunkAck, Payload: protocol.EncodeChunkAck(protocol.ChunkAck{
						Index: index, OK: false, Message: message,
					})}); err != nil {
						return err
					}
					if len(fileIDs) != 0 {
						// Keep the request and its matching NAK adjacent on the wire;
						// progress uses the same ordered connection.
						r.updateCalculationStatus()
					}
					continue
				}
			}
			if err := ctx.Err(); err != nil {
				return err
			}
			if err := r.writeChunk(int(index), data); err != nil {
				_ = r.peer.write(protocol.Frame{Type: protocol.FrameChunkAck, Payload: protocol.EncodeChunkAck(protocol.ChunkAck{
					Index: index, OK: false, Message: err.Error(),
				})})
				continue
			}
			first := !r.has(int(index))
			r.set(int(index))
			if first {
				r.presentCount++
			}
			if time.Since(r.lastStateSave) > time.Second {
				_ = r.saveState()
				r.lastStateSave = time.Now()
			}
			if first {
				readyFiles := 0
				for _, ref := range r.chunkRefs[index] {
					r.filePending[ref.FileID]--
					if r.filePending[ref.FileID] == 0 {
						readyFiles++
					}
				}
				writtenBytes := r.logicalBytesForChunk(int(index))
				r.engine.updateSession(r.session, func(data *model.Session) {
					data.TransferredBytes += writtenBytes
					data.InstalledBytes += writtenBytes
					data.InstalledFiles += readyFiles
					data.CompletedChunks = r.presentCount
					if len(r.pendingRehash) == 0 {
						data.Status = "transferring"
					}
				})
			}
			if err := r.peer.write(protocol.Frame{Type: protocol.FrameChunkAck, Payload: protocol.EncodeChunkAck(protocol.ChunkAck{
				Index: index, OK: true,
			})}); err != nil {
				return err
			}
		case protocol.FrameCredit:
			continue
		case protocol.FramePlanStart:
			if len(r.pendingRehash) == 0 {
				return fmt.Errorf("unexpected plan revision")
			}
			start, err := protocol.DecodePlanStart(frame.Payload)
			if err != nil {
				return err
			}
			if start.PlanID == "" || start.BundleID != r.offer.BundleID || start.AppID != r.offer.AppID {
				return fmt.Errorf("invalid revised transfer plan")
			}
			if start.FileCount <= 0 || start.FileCount > 2_000_000 || start.ChunkCount < 0 || start.ChunkCount > 10_000_000 {
				return fmt.Errorf("revised transfer plan is too large")
			}
			files := make([]model.PlanFile, 0, start.FileCount)
			chunks := make([]model.Chunk, 0, start.ChunkCount)
			for {
				next, err := nextFrame()
				if err != nil {
					return err
				}
				switch next.Type {
				case protocol.FramePlanFiles:
					batch, err := protocol.DecodePlanFiles(next.Payload)
					if err != nil {
						return err
					}
					files = append(files, batch...)
					if len(files) > start.FileCount {
						return fmt.Errorf("revised transfer plan exceeds file count")
					}
				case protocol.FramePlanChunks:
					batch, err := protocol.DecodePlanChunks(next.Payload)
					if err != nil {
						return err
					}
					chunks = append(chunks, batch...)
					if len(chunks) > start.ChunkCount {
						return fmt.Errorf("revised transfer plan exceeds chunk count")
					}
				case protocol.FramePlanEnd:
					goto revisionComplete
				default:
					return fmt.Errorf("unexpected revised plan frame %d", next.Type)
				}
			}
		revisionComplete:
			if len(files) != start.FileCount || len(chunks) != start.ChunkCount {
				return fmt.Errorf("revised plan metadata count mismatch")
			}
			revised := &model.Plan{ID: start.PlanID, AppID: start.AppID, GameName: start.GameName, InstallDir: start.InstallDir,
				CoverURL: start.CoverURL, SourceAppManifest: start.SourceAppManifest, LuaContent: start.LuaContent,
				LuaEnabled: start.LuaEnabled, ManifestAvailable: start.ManifestAvailable, Warnings: start.Warnings,
				Files: files, Chunks: chunks, CreatedAt: time.Now().Unix()}
			if start.TotalBytes != selectedBytes(revised) {
				return fmt.Errorf("revised plan byte count mismatch")
			}
			if err := validatePlanRevision(r.plan, revised, r.pendingRehash); err != nil {
				return err
			}
			r.closeFiles()
			// Do not persist old bitmap indexes under the revised plan ID if
			// staging setup fails partway through the replacement.
			r.present = nil
			r.plan = revised
			r.filePaths = make(map[string]string)
			r.targetPaths = make(map[string]string)
			r.fileMap = make(map[string]model.PlanFile)
			r.chunkRefs = make(map[uint32][]incomingChunkRef)
			if err := r.prepareStaging(); err != nil {
				return err
			}
			for id := range r.pendingRehash {
				delete(r.pendingRehash, id)
			}
			present, err := r.buildPresent(ctx)
			if err != nil {
				return err
			}
			r.presentCount = present
			summary := plan.Summary(revised)
			r.engine.updateSession(r.session, func(data *model.Session) {
				data.Status = "transferring"
				data.TotalBytes = selectedBytes(revised)
				data.TotalChunks = len(revised.Chunks)
				data.TotalFiles = len(revised.Files)
				data.CompletedChunks = present
				data.CachedChunks = present
				data.TransferredBytes = r.bytesForPresent()
				data.PatchFiles = append([]model.FileSummary(nil), summary.PatchedFiles...)
				data.PatchedBytes = summary.PatchedBytes
				data.CalculationFile = ""
			})
			if err := r.peer.write(protocol.Frame{Type: protocol.FramePlanReady, Payload: protocol.EncodePlanReady(protocol.PlanReady{
				Window: sendSessionChunks, Bitmap: r.present, PresentChunks: uint64(present), InFlightBytes: uint64(sendSessionBytes), Encodings: 3,
			})}); err != nil {
				return err
			}
			continue
		case protocol.FrameCancel:
			return r.cancelled(protocol.DecodeError(frame.Payload))
		case protocol.FrameFinish:
			if err := ctx.Err(); err != nil {
				return err
			}
			if _, err := protocol.DecodeFinish(frame.Payload); err != nil {
				return err
			}
			if !r.complete() {
				_ = r.peer.write(protocol.Frame{Type: protocol.FrameFinishResult, Payload: protocol.EncodeFinish(protocol.Finish{
					Status: "failed", Message: "transfer is incomplete",
				})})
				continue
			}
			r.engine.updateSession(r.session, func(data *model.Session) {
				data.Status = "verifying"
			})
			if err := r.verifyFiles(ctx); err != nil {
				_ = r.peer.write(protocol.Frame{Type: protocol.FrameFinishResult, Payload: protocol.EncodeFinish(protocol.Finish{
					Status: "failed", Message: err.Error(),
				})})
				return err
			}
			if err := r.saveState(); err != nil {
				return err
			}
			if err := ctx.Err(); err != nil {
				return err
			}
			// Send the actual final preparation counters before the receipt so
			// the sender need not invent receiver installation progress.
			r.engine.emitSession(r.session)
			if err := r.peer.write(protocol.Frame{Type: protocol.FrameFinishResult, Payload: protocol.EncodeFinish(protocol.Finish{
				Status: "received",
			})}); err != nil {
				return err
			}
			r.received = true
			return nil
		case protocol.FrameError:
			return fmt.Errorf("%s", protocol.DecodeError(frame.Payload))
		default:
			return fmt.Errorf("unexpected transfer frame %d", frame.Type)
		}
	}
}

func (r *incomingTransfer) finishInstallation(ctx context.Context) error {
	if !r.engine.currentConfig().SkipSteamRunningCheck {
		ticker := time.NewTicker(2 * time.Second)
		defer ticker.Stop()
		for {
			if err := ctx.Err(); err != nil {
				return err
			}
			running, err := r.steamCheck()
			if err != nil {
				return err
			}
			if !running {
				break
			}
			r.engine.updateSession(r.session, func(data *model.Session) {
				data.Status = "waitingForSteamExit"
				data.Message = ""
			})
			select {
			case <-ctx.Done():
				return ctx.Err()
			case <-ticker.C:
			}
		}
	}
	if err := ctx.Err(); err != nil {
		return err
	}
	r.engine.updateSession(r.session, func(data *model.Session) {
		data.Status = "verifying"
	})
	// Installed files reused in place may have changed while Steam was open.
	if err := r.verifyFiles(ctx); err != nil {
		return err
	}
	if err := ctx.Err(); err != nil {
		return err
	}
	r.engine.updateSession(r.session, func(data *model.Session) {
		data.Status = "committing"
	})
	if err := r.install(ctx); err != nil {
		return err
	}
	r.engine.markSessionCompleted(r.session)
	return nil
}

func (r *incomingTransfer) writeChunk(index int, data []byte) error {
	chunk := r.plan.Chunks[index]
	refs := r.chunkRefs[uint32(index)]
	for _, ref := range refs {
		if int64(len(data)) != ref.Size {
			return fmt.Errorf("chunk reference size mismatch")
		}
		handle := r.files[ref.FileID]
		if handle == nil {
			var err error
			handle, err = r.ensureStagedFile(r.fileMap[ref.FileID])
			if err != nil {
				return err
			}
		}
		written, err := handle.WriteAt(data, ref.Offset)
		if written > 0 {
			r.recordDiskBytes(int64(written))
		}
		if err != nil {
			return err
		}
	}
	if len(refs) == 0 && chunk.Size > 0 {
		return fmt.Errorf("chunk has no file references")
	}
	return nil
}

func (r *incomingTransfer) stagedPath(file model.PlanFile) (string, error) {
	if file.Category == "depotManifest" {
		return filepath.Join(r.stagingRoot, "depotcache", filepath.Base(file.RelativePath)), nil
	}
	return filepath.Join(r.gameRoot, filepath.FromSlash(file.RelativePath)), nil
}

func (r *incomingTransfer) installPath(file model.PlanFile) string {
	if file.Category == "depotManifest" {
		return filepath.Join(r.targetLibrary, "steamapps", "depotcache", filepath.Base(file.RelativePath))
	}
	return filepath.Join(
		r.targetLibrary,
		"steamapps",
		"common",
		r.plan.InstallDir,
		filepath.FromSlash(strings.ReplaceAll(file.RelativePath, `\`, "/")),
	)
}

func (r *incomingTransfer) ensureStagedFile(file model.PlanFile) (*os.File, error) {
	if handle := r.files[file.ID]; handle != nil {
		return handle, nil
	}
	staged := r.filePaths[file.ID]
	if err := ensureContainedPath(r.targetLibrary, staged); err != nil {
		return nil, err
	}
	if err := os.MkdirAll(filepath.Dir(staged), 0o755); err != nil {
		return nil, err
	}
	if _, err := os.Stat(staged); os.IsNotExist(err) {
		target := r.targetPaths[file.ID]
		if err := ensureContainedPath(r.targetLibrary, target); err != nil {
			return nil, err
		}
		if info, targetErr := os.Stat(target); targetErr == nil && !info.IsDir() {
			if err := copyFile(target, staged); err != nil {
				return nil, err
			}
			r.recordDiskBytes(info.Size())
		} else {
			handle, err := os.OpenFile(staged, os.O_CREATE|os.O_RDWR, 0o644)
			if err != nil {
				return nil, err
			}
			if err := handle.Truncate(file.Size); err != nil {
				_ = handle.Close()
				return nil, err
			}
			r.cacheFile(file.ID, handle)
			return handle, nil
		}
	}
	handle, err := os.OpenFile(staged, os.O_RDWR, 0o644)
	if err != nil {
		return nil, err
	}
	if err := handle.Truncate(file.Size); err != nil {
		_ = handle.Close()
		return nil, err
	}
	r.cacheFile(file.ID, handle)
	return handle, nil
}

func (r *incomingTransfer) cacheFile(id string, handle *os.File) {
	const maxOpenFiles = 64
	if len(r.fileOrder) == maxOpenFiles {
		oldest := r.fileOrder[0]
		_ = r.files[oldest].Close()
		delete(r.files, oldest)
		r.fileOrder = r.fileOrder[1:]
	}
	r.files[id] = handle
	r.fileOrder = append(r.fileOrder, id)
}

func (r *incomingTransfer) fileNeedsStaging(file model.PlanFile) bool {
	for _, ref := range file.Chunks {
		if !r.has(int(ref.ChunkIndex)) {
			return true
		}
	}
	target := r.targetPaths[file.ID]
	if info, err := os.Stat(target); err != nil || info.Size() != file.Size {
		return true
	}
	return false
}

func (r *incomingTransfer) has(index int) bool {
	return r.present[index/8]&(1<<uint(index%8)) != 0
}

func (r *incomingTransfer) clear(index int) {
	if index >= 0 && index/8 < len(r.present) {
		r.present[index/8] &^= 1 << uint(index%8)
	}
}

func (r *incomingTransfer) set(index int) {
	r.present[index/8] |= 1 << uint(index%8)
}

func (r *incomingTransfer) countPresent() int {
	count := 0
	for index := range r.plan.Chunks {
		if r.has(index) {
			count++
		}
	}
	return count
}

func (r *incomingTransfer) complete() bool {
	for _, file := range r.plan.Files {
		for _, ref := range file.Chunks {
			if !r.has(int(ref.ChunkIndex)) {
				return false
			}
		}
	}
	return true
}

func (r *incomingTransfer) verifyFiles(ctx context.Context) error {
	for _, file := range r.plan.Files {
		if err := ctx.Err(); err != nil {
			return err
		}
		path := r.filePaths[file.ID]
		staged := true
		if _, err := os.Stat(path); os.IsNotExist(err) {
			path = r.targetPaths[file.ID]
			staged = false
		}
		if info, err := os.Stat(path); err != nil || info.Size() != file.Size {
			return fmt.Errorf("file size mismatch: %s", file.RelativePath)
		}
		if file.SHA256 == "" {
			if !staged {
				if err := r.verifyUnchangedFile(ctx, path, file); err != nil {
					return err
				}
			}
			continue
		}
		_, sha256Text, err := plan.HashFile(path)
		if err != nil {
			return err
		}
		if !strings.EqualFold(sha256Text, file.SHA256) {
			return fmt.Errorf("file checksum mismatch: %s", file.RelativePath)
		}
	}
	return nil
}

func (r *incomingTransfer) verifyUnchangedFile(ctx context.Context, path string, file model.PlanFile) error {
	input, err := os.Open(path)
	if err != nil {
		return err
	}
	defer input.Close()
	if file.SHA1 != "" {
		hash := sha1.New()
		buffer := make([]byte, 1024*1024)
		for {
			if err := ctx.Err(); err != nil {
				return err
			}
			n, readErr := input.Read(buffer)
			_, _ = hash.Write(buffer[:n])
			if readErr == io.EOF {
				break
			}
			if readErr != nil {
				return readErr
			}
		}
		if !strings.EqualFold(hex.EncodeToString(hash.Sum(nil)), file.SHA1) {
			return fmt.Errorf("reused file changed before installation: %s", file.RelativePath)
		}
		return nil
	}
	for _, ref := range file.Chunks {
		if err := ctx.Err(); err != nil {
			return err
		}
		data := make([]byte, ref.Size)
		if _, err := input.ReadAt(data, ref.Offset); err != nil {
			return err
		}
		if !chunkDigestMatches(r.plan.Chunks[ref.ChunkIndex], data) {
			return fmt.Errorf("reused file changed before installation: %s", file.RelativePath)
		}
	}
	return nil
}

func (r *incomingTransfer) bytesForPresent() int64 {
	var total int64
	for _, file := range r.plan.Files {
		for _, ref := range file.Chunks {
			if r.has(int(ref.ChunkIndex)) {
				total += ref.Size
			}
		}
	}
	return total
}

func (r *incomingTransfer) logicalBytesForChunk(index int) int64 {
	var total int64
	for _, ref := range r.chunkRefs[uint32(index)] {
		total += ref.Size
	}
	return total
}

func (r *incomingTransfer) recordDiskBytes(bytes int64) {
	r.engine.updateSession(r.session, func(data *model.Session) {
		data.DiskBytes += bytes
	})
}

func (r *incomingTransfer) saveState() error {
	idPath := filepath.Join(r.stagingRoot, "state.id")
	bitsPath := filepath.Join(r.stagingRoot, "state.bits")
	if err := ensureContainedPath(r.targetLibrary, idPath); err != nil {
		return err
	}
	if err := ensureContainedPath(r.targetLibrary, bitsPath); err != nil {
		return err
	}
	if err := os.WriteFile(idPath, []byte(r.plan.ID), 0o600); err != nil {
		return err
	}
	return os.WriteFile(bitsPath, r.present, 0o600)
}

func (r *incomingTransfer) closeFiles() {
	for _, handle := range r.files {
		_ = handle.Close()
	}
	r.files = make(map[string]*os.File)
	r.fileOrder = nil
}

func (r *incomingTransfer) cancelled(message string) error {
	r.closeFiles()
	status := "cancelled"
	if strings.EqualFold(message, "paused") {
		status = "paused"
	}
	r.engine.updateSession(r.session, func(data *model.Session) { data.Status = status })
	_ = r.peer.write(protocol.Frame{Type: protocol.FrameFinishResult, Payload: protocol.EncodeFinish(protocol.Finish{
		Status: status, Message: message,
	})})
	return nil
}

func (r *incomingTransfer) install(ctx context.Context) error {
	r.closeFiles()
	if err := ctx.Err(); err != nil {
		return err
	}
	commonTarget := filepath.Join(r.targetLibrary, "steamapps", "common", r.plan.InstallDir)
	if err := ensureContainedPath(r.targetLibrary, commonTarget); err != nil {
		return err
	}
	if info, err := os.Stat(commonTarget); os.IsNotExist(err) {
		// A new game is entirely contained in the verified same-volume staging
		// directory. Publish it with one rename instead of thousands of file moves.
		var manifests []model.PlanFile
		for _, file := range r.plan.Files {
			if file.Category == "depotManifest" {
				manifests = append(manifests, file)
			}
		}
		if err := r.installFiles(ctx, manifests); err != nil {
			return err
		}
		if err := ensureContainedPath(r.targetLibrary, r.gameRoot); err != nil {
			return err
		}
		if err := os.MkdirAll(filepath.Dir(commonTarget), 0o755); err != nil {
			return err
		}
		if err := ctx.Err(); err != nil {
			return err
		}
		if err := os.Rename(r.gameRoot, commonTarget); err != nil {
			return err
		}
	} else if err != nil {
		return err
	} else {
		if !info.IsDir() {
			return fmt.Errorf("game installation target is not a directory")
		}
		if err := r.installFiles(ctx, r.plan.Files); err != nil {
			return err
		}
	}
	if err := ctx.Err(); err != nil {
		return err
	}
	if r.plan.LuaContent != "" {
		luaTarget := filepath.Join(r.luaRoot, fmt.Sprintf("%d.lua", r.plan.AppID))
		luaOther := filepath.Join(r.luaRoot, "Disable", fmt.Sprintf("%d.lua", r.plan.AppID))
		if !r.plan.LuaEnabled {
			luaTarget, luaOther = luaOther, luaTarget
		}
		if err := ensureContainedPath(r.luaRoot, luaTarget); err != nil {
			return err
		}
		if err := ensureContainedPath(r.luaRoot, luaOther); err != nil {
			return err
		}
		if err := os.MkdirAll(filepath.Dir(luaTarget), 0o755); err != nil {
			return err
		}
		if err := os.WriteFile(luaTarget, []byte(r.plan.LuaContent), 0o644); err != nil {
			return err
		}
		if err := os.Remove(luaOther); err != nil && !os.IsNotExist(err) {
			return err
		}
	}
	if err := ctx.Err(); err != nil {
		return err
	}
	acf := sanitizedManifest(r.plan, commonTarget)
	acfTarget := filepath.Join(r.targetLibrary, "steamapps", fmt.Sprintf("appmanifest_%d.acf", r.plan.AppID))
	temp := acfTarget + ".tmp"
	if err := os.WriteFile(temp, []byte(acf), 0o644); err != nil {
		return err
	}
	if err := os.Rename(temp, acfTarget); err != nil {
		return err
	}
	r.committed = true
	r.engine.updateSession(r.session, func(data *model.Session) {
		data.InstalledBytes = selectedBytes(r.plan)
		data.InstalledFiles = len(r.plan.Files)
	})
	if err := ensureContainedPath(r.targetLibrary, r.stagingRoot); err != nil {
		return err
	}
	_ = os.RemoveAll(r.stagingRoot)
	return nil
}

func (r *incomingTransfer) installFiles(ctx context.Context, files []model.PlanFile) error {
	workCtx, cancel := context.WithCancel(ctx)
	defer cancel()
	jobs := make(chan model.PlanFile)
	failed := make(chan error, 1)
	var workers sync.WaitGroup
	for range min(4, len(files)) {
		workers.Add(1)
		go func() {
			defer workers.Done()
			for file := range jobs {
				if err := workCtx.Err(); err != nil {
					return
				}
				if err := r.installFile(workCtx, file); err != nil {
					select {
					case failed <- err:
					default:
					}
					cancel()
					return
				}
			}
		}()
	}
dispatch:
	for _, file := range files {
		select {
		case jobs <- file:
		case <-workCtx.Done():
			break dispatch
		}
	}
	close(jobs)
	workers.Wait()
	select {
	case err := <-failed:
		return err
	default:
		return ctx.Err()
	}
}

func (r *incomingTransfer) installFile(ctx context.Context, file model.PlanFile) error {
	if err := ctx.Err(); err != nil {
		return err
	}
	staged := r.filePaths[file.ID]
	target := r.targetPaths[file.ID]
	if err := ensureContainedPath(r.targetLibrary, staged); err != nil {
		return err
	}
	if err := ensureContainedPath(r.targetLibrary, target); err != nil {
		return err
	}
	if _, err := os.Stat(staged); os.IsNotExist(err) {
		if _, targetErr := os.Stat(target); targetErr == nil {
			return nil
		}
		return fmt.Errorf("staged file is missing: %s", file.RelativePath)
	} else if err != nil {
		return err
	}
	if err := os.MkdirAll(filepath.Dir(target), 0o755); err != nil {
		return err
	}
	if err := ctx.Err(); err != nil {
		return err
	}
	_ = os.Remove(target)
	if err := os.Rename(staged, target); err != nil {
		if err := copyFile(staged, target); err != nil {
			return err
		}
		r.recordDiskBytes(file.Size)
		_ = os.Remove(staged)
	}
	return nil
}

// ensureContainedPath resolves existing parent links at the filesystem boundary.
// It accepts a user-selected root, while refusing child junctions or symlinks
// that redirect writes and cleanup outside that root.
func ensureContainedPath(root, target string) error {
	root, err := filepath.Abs(root)
	if err != nil {
		return err
	}
	target, err = filepath.Abs(target)
	if err != nil {
		return err
	}
	relative, err := filepath.Rel(root, target)
	if err != nil || relative == ".." || strings.HasPrefix(relative, ".."+string(filepath.Separator)) {
		return fmt.Errorf("transfer path escapes selected directory")
	}
	current := root
	for _, component := range strings.Split(relative, string(filepath.Separator)) {
		if component == "." {
			continue
		}
		current = filepath.Join(current, component)
		info, err := os.Lstat(current)
		if os.IsNotExist(err) {
			return nil
		}
		if err != nil {
			return err
		}
		attributes := info.Sys().(*syscall.Win32FileAttributeData).FileAttributes
		if attributes&syscall.FILE_ATTRIBUTE_REPARSE_POINT != 0 {
			return fmt.Errorf("linked transfer content is not supported")
		}
	}
	return nil
}

func sanitizedManifest(value *model.Plan, targetGame string) string {
	var state plan.VDF
	if root, err := plan.ParseVDF(value.SourceAppManifest); err == nil {
		state = plan.MapValue(root, "AppState")
	}
	if state == nil {
		state = plan.VDF{}
	}
	for _, key := range []string{
		"lastowner", "lastplayed", "lastupdated", "sharedconfig",
		"bytestodownload", "bytesdownloaded", "bytestostage", "bytesstaged",
		"stagingsize", "updateresult", "updateerror", "scheduledautoupdate",
		"autoupdatebehavior", "allowotherdownloadswhilerunning",
	} {
		delete(state, key)
	}
	state["appid"] = fmt.Sprint(value.AppID)
	state["name"] = value.GameName
	state["installdir"] = filepath.Base(targetGame)
	state["stateflags"] = "4"
	state["sizeondisk"] = fmt.Sprint(selectedBytes(value))
	state["stagingsize"] = "0"
	state["bytestodownload"] = "0"
	state["bytesdownloaded"] = "0"
	state["updateresult"] = "0"
	if _, ok := state["installeddepots"]; !ok {
		state["installeddepots"] = map[string]any{}
	}
	return plan.StringifyVDF(plan.VDF{"appstate": map[string]any(state)})
}

func steamRunning() (bool, error) {
	snapshot, err := syscall.CreateToolhelp32Snapshot(syscall.TH32CS_SNAPPROCESS, 0)
	if err != nil {
		return false, err
	}
	defer syscall.CloseHandle(snapshot)
	var entry syscall.ProcessEntry32
	entry.Size = uint32(unsafe.Sizeof(entry))
	for err = syscall.Process32First(snapshot, &entry); err == nil; err = syscall.Process32Next(snapshot, &entry) {
		if strings.EqualFold(syscall.UTF16ToString(entry.ExeFile[:]), "steam.exe") {
			return true, nil
		}
	}
	if err != syscall.ERROR_NO_MORE_FILES {
		return false, err
	}
	return false, nil
}

func copyFile(source, target string) error {
	input, err := os.Open(source)
	if err != nil {
		return err
	}
	defer input.Close()
	output, err := os.Create(target)
	if err != nil {
		return err
	}
	if _, err := io.Copy(output, input); err != nil {
		_ = output.Close()
		return err
	}
	return output.Close()
}
