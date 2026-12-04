package engine

import (
	"context"
	"crypto/tls"
	"fmt"
	"net"
	"sort"
	"time"

	"flsteamlua/lan_transfer_engine/internal/discovery"
	"flsteamlua/lan_transfer_engine/internal/identity"
	"flsteamlua/lan_transfer_engine/internal/model"
	"flsteamlua/lan_transfer_engine/internal/plan"
	"flsteamlua/lan_transfer_engine/internal/protocol"
)

type outboundChunkSource struct {
	Path   string
	Offset int64
	Size   int64
}

type peerRead struct {
	frame protocol.Frame
	err   error
}

type outboundChunk struct {
	index  uint32
	ref    *sharedChunkRef
	permit *sendPermit
	err    error
}

func (c outboundChunk) release() {
	if c.ref != nil {
		c.ref.Release()
	}
	if c.permit != nil {
		c.permit.Release()
	}
}

func (e *Engine) runSend(ctx context.Context, runtime *sessionRuntime, peer model.Peer, transferPlan *model.Plan) {
	if runtime == nil {
		return
	}
	id := e.currentIdentity()
	if id == nil {
		e.markSessionError(runtime, fmt.Errorf("engine is not configured"))
		return
	}
	if err := ctx.Err(); err != nil {
		e.markSessionError(runtime, err)
		return
	}
	runtime.mu.Lock()
	if ctx.Err() != nil {
		runtime.mu.Unlock()
		return
	}
	runtime.plan = transferPlan
	runtime.peer = peer
	runtime.data.Status = "preparing"
	runtime.mu.Unlock()
	defer func() {
		if ctx.Err() != nil {
			runtime.mu.Lock()
			status := runtime.data.Status
			runtime.mu.Unlock()
			if status != "paused" && status != "cancelled" && status != "completed" {
				e.markSessionError(runtime, ctx.Err())
			}
		}
	}()
	e.emitSession(runtime)
	preparedPlan, err := e.prepareBatchPlan(ctx, runtime, transferPlan)
	if err != nil {
		e.markSessionError(runtime, err)
		return
	}
	transferPlan = preparedPlan
	runtime.mu.Lock()
	if ctx.Err() != nil {
		runtime.mu.Unlock()
		return
	}
	runtime.plan = transferPlan
	runtime.data.Status = "waitingForApproval"
	bundleID := runtime.data.BundleID
	runtime.mu.Unlock()
	e.emitSession(runtime)
	config := e.currentConfig()
	address := net.JoinHostPort(peer.Address, fmt.Sprint(peer.Port))
	if peer.Port == 0 {
		address = net.JoinHostPort(peer.Address, fmt.Sprint(discovery.Port))
	}
	dialCtx, cancelDial := context.WithTimeout(ctx, 8*time.Second)
	dialer := net.Dialer{}
	connection, err := dialer.DialContext(dialCtx, "tcp", address)
	if err != nil {
		cancelDial()
		e.markSessionError(runtime, err)
		return
	}
	transport := newBatchedConn(connection)
	raw := tls.Client(transport, id.ClientConfig(peer.Fingerprint))
	err = raw.HandshakeContext(dialCtx)
	cancelDial()
	if err != nil {
		_ = raw.Close()
		e.markSessionError(runtime, err)
		return
	}
	conn := &peerConn{conn: raw, chunkTransport: transport, fingerprint: identity.PeerFingerprint(raw.ConnectionState())}
	runtime.mu.Lock()
	runtime.conn = conn
	runtime.mu.Unlock()
	if ctx.Err() != nil {
		conn.close()
		e.markSessionError(runtime, ctx.Err())
		return
	}
	defer func() {
		conn.close()
		runtime.mu.Lock()
		if runtime.conn == conn {
			runtime.conn = nil
		}
		runtime.mu.Unlock()
	}()
	_ = raw.SetDeadline(time.Now().Add(15 * time.Second))
	if _, err := e.performClientHello(conn, peer.Address, config.DisplayName, id.Fingerprint); err != nil {
		e.markSessionError(runtime, err)
		return
	}
	_ = raw.SetDeadline(time.Time{})
	_ = raw.SetReadDeadline(time.Now().Add(5*time.Minute + 15*time.Second))
	offer := protocol.Offer{
		SessionID: runtime.data.ID, BundleID: runtime.data.BundleID,
		AppID: transferPlan.AppID, GameName: transferPlan.GameName,
		InstallDir: transferPlan.InstallDir, CoverURL: transferPlan.CoverURL,
		TotalBytes: runtime.data.TotalBytes, SelectedBytes: runtime.data.TotalBytes,
		FileCount: len(transferPlan.Files), ChunkCount: len(transferPlan.Chunks),
		LuaEnabled: transferPlan.LuaEnabled, ManifestAvailable: transferPlan.ManifestAvailable,
		Warnings: transferPlan.Warnings,
	}
	if err := conn.write(protocol.Frame{Type: protocol.FrameOffer, Payload: protocol.EncodeOffer(offer)}); err != nil {
		e.markSessionError(runtime, err)
		return
	}
	decisionFrame, err := conn.read()
	if err != nil {
		e.markSessionError(runtime, err)
		return
	}
	if decisionFrame.Type != protocol.FrameDecision {
		e.markSessionError(runtime, fmt.Errorf("peer returned an invalid offer decision"))
		return
	}
	decision, err := protocol.DecodeDecision(decisionFrame.Payload)
	if err != nil {
		e.markSessionError(runtime, err)
		return
	}
	if !decision.Accepted {
		message := decision.Message
		if message == "" {
			message = "transfer rejected"
		}
		e.updateSession(runtime, func(data *model.Session) {
			data.Status = "rejected"
			data.Message = message
		})
		return
	}
	if err := sendPlan(conn, transferPlan, bundleID); err != nil {
		e.markSessionError(runtime, err)
		return
	}
	// Receivers may hash a large installed game before reporting the bitmap.
	_ = raw.SetReadDeadline(time.Time{})
	readyFrame, err := conn.read()
	if err != nil {
		e.markSessionError(runtime, err)
		return
	}
	if readyFrame.Type != protocol.FramePlanReady {
		e.markSessionError(runtime, fmt.Errorf("peer did not acknowledge the transfer plan"))
		return
	}
	ready, err := protocol.DecodePlanReady(readyFrame.Payload)
	if err != nil {
		e.markSessionError(runtime, err)
		return
	}
	admission, err := e.waitForSendAdmission(ctx, runtime, conn)
	if err != nil {
		e.markSessionError(runtime, err)
		return
	}
	defer admission.Release()
	missing, presentBytes, cachedChunks := missingChunks(transferPlan, ready.Bitmap)
	runtime.mu.Lock()
	if ctx.Err() != nil {
		runtime.mu.Unlock()
		return
	}
	runtime.data.Status = "transferring"
	runtime.data.CachedChunks = cachedChunks
	runtime.data.CompletedChunks = cachedChunks
	runtime.data.TransferredBytes = presentBytes
	runtime.data.NetworkBytes = 0
	runtime.data.RawNetworkBytes = 0
	runtime.lastBytes = 0
	runtime.lastAt = time.Now()
	runtime.mu.Unlock()
	e.emitSession(runtime)
	frames := make(chan peerRead, 128)
	go readPeerFrames(ctx, conn, frames)
	if err := sendMissingChunks(
		ctx, e, runtime, conn, transferPlan, missing, ready, frames,
	); err != nil {
		e.markSessionError(runtime, err)
		return
	}
	if err := conn.write(protocol.Frame{Type: protocol.FrameFinish, Payload: protocol.EncodeFinish(protocol.Finish{Status: "finish"})}); err != nil {
		e.markSessionError(runtime, err)
		return
	}
	for {
		select {
		case received := <-frames:
			if received.err != nil {
				e.markSessionError(runtime, received.err)
				return
			}
			frame := received.frame
			switch frame.Type {
			case protocol.FrameProgress:
				if err := e.applyPeerProgress(runtime, frame.Payload); err != nil {
					e.markSessionError(runtime, err)
					return
				}
			case protocol.FrameFinishResult:
				result, err := protocol.DecodeFinish(frame.Payload)
				if err != nil {
					e.markSessionError(runtime, err)
					return
				}
				switch result.Status {
				case "received":
					e.markSessionCompleted(runtime)
					return
				case "cancelled", "paused":
					runtime.mu.Lock()
					runtime.data.Status = result.Status
					runtime.data.Message = result.Message
					runtime.mu.Unlock()
					e.emitSession(runtime)
					return
				default:
					e.markSessionError(runtime, fmt.Errorf("%s", result.Message))
					return
				}
			case protocol.FrameError:
				e.markSessionError(runtime, fmt.Errorf("%s", protocol.DecodeError(frame.Payload)))
				return
			default:
				continue
			}
		case <-ctx.Done():
			_ = conn.write(protocol.Frame{Type: protocol.FrameCancel, Payload: protocol.EncodeError("cancelled")})
			return
		}
	}
}

func (e *Engine) waitForSendAdmission(ctx context.Context, runtime *sessionRuntime, conn *peerConn) (*sendAdmission, error) {
	e.updateSession(runtime, func(data *model.Session) { data.Status = "queued" })
	waitCtx, cancel := context.WithCancel(ctx)
	defer cancel()
	type result struct {
		admission *sendAdmission
		err       error
	}
	done := make(chan result, 1)
	go func() { permit, err := e.scheduler.acquireSession(waitCtx); done <- result{permit, err} }()
	ticker := time.NewTicker(15 * time.Second)
	defer ticker.Stop()
	for {
		select {
		case outcome := <-done:
			return outcome.admission, outcome.err
		case <-ctx.Done():
			cancel()
			outcome := <-done
			if outcome.admission != nil {
				outcome.admission.Release()
			}
			return nil, ctx.Err()
		case <-ticker.C:
			// Keep receivers alive while an accepted invitation waits for one
			// of the four data slots; no payload is buffered in this phase.
			if err := conn.write(protocol.Frame{Type: protocol.FrameCredit}); err != nil {
				cancel()
				outcome := <-done
				if outcome.admission != nil {
					outcome.admission.Release()
				}
				return nil, err
			}
		}
	}
}

func sendPlan(conn *peerConn, value *model.Plan, bundleID string) error {
	start := protocol.PlanStart{
		PlanID: value.ID, BundleID: bundleID, AppID: value.AppID,
		GameName: value.GameName, InstallDir: value.InstallDir, CoverURL: value.CoverURL,
		SourceAppManifest: value.SourceAppManifest, LuaContent: value.LuaContent,
		LuaEnabled: value.LuaEnabled, ManifestAvailable: value.ManifestAvailable,
		TotalBytes: selectedBytes(value), FileCount: len(value.Files),
		ChunkCount: len(value.Chunks), Warnings: value.Warnings,
	}
	if err := conn.write(protocol.Frame{Type: protocol.FramePlanStart, Payload: protocol.EncodePlanStart(start)}); err != nil {
		return err
	}
	for startIndex := 0; startIndex < len(value.Files); {
		end := startIndex
		size := 0
		for end < len(value.Files) {
			item := len(protocol.EncodePlanFile(value.Files[end]))
			if end > startIndex && size+item > 8*1024*1024 {
				break
			}
			size += item
			end++
		}
		if err := conn.write(protocol.Frame{
			Type:    protocol.FramePlanFiles,
			Payload: protocol.EncodePlanFiles(value.Files[startIndex:end]),
		}); err != nil {
			return err
		}
		startIndex = end
	}
	for startIndex := 0; startIndex < len(value.Chunks); {
		end := startIndex
		size := 0
		for end < len(value.Chunks) {
			item := len(protocol.EncodePlanChunk(value.Chunks[end]))
			if end > startIndex && size+item > 8*1024*1024 {
				break
			}
			size += item
			end++
		}
		if err := conn.write(protocol.Frame{
			Type:    protocol.FramePlanChunks,
			Payload: protocol.EncodePlanChunks(value.Chunks[startIndex:end]),
		}); err != nil {
			return err
		}
		startIndex = end
	}
	return conn.write(protocol.Frame{Type: protocol.FramePlanEnd})
}

func missingChunks(value *model.Plan, bitmap []byte) ([]uint32, int64, int) {
	var missing []uint32
	var presentBytes int64
	cached := 0
	seen := make([]bool, len(value.Chunks))
	for index := range value.Chunks {
		present := index/8 < len(bitmap) && bitmap[index/8]&(1<<uint(index%8)) != 0
		if present {
			cached++
		}
	}
	for _, file := range value.Files {
		// Steam manifests do not guarantee chunk order. Schedule each file by
		// offset so both disks can stream instead of seeking across the file.
		refs := append([]model.FileChunkRef(nil), file.Chunks...)
		sort.Slice(refs, func(i, j int) bool { return refs[i].Offset < refs[j].Offset })
		for _, ref := range refs {
			if int(ref.ChunkIndex)/8 < len(bitmap) && bitmap[ref.ChunkIndex/8]&(1<<uint(ref.ChunkIndex%8)) != 0 {
				presentBytes += ref.Size
			} else if !seen[ref.ChunkIndex] {
				missing = append(missing, ref.ChunkIndex)
			}
			seen[ref.ChunkIndex] = true
		}
	}
	return missing, presentBytes, cached
}

func outboundSources(value *model.Plan) map[uint32]outboundChunkSource {
	result := make(map[uint32]outboundChunkSource)
	for _, file := range value.Files {
		if file.SourcePath == "" {
			continue
		}
		for _, ref := range file.Chunks {
			if _, exists := result[ref.ChunkIndex]; exists {
				continue
			}
			result[ref.ChunkIndex] = outboundChunkSource{
				Path: file.SourcePath, Offset: ref.Offset, Size: ref.Size,
			}
		}
	}
	return result
}

func sendMissingChunks(
	ctx context.Context,
	engine *Engine,
	runtime *sessionRuntime,
	conn *peerConn,
	value *model.Plan,
	missing []uint32,
	ready protocol.PlanReady,
	frames <-chan peerRead,
) error {
	for {
		requested, err := sendChunkWindow(ctx, engine, runtime, conn, value, missing, ready, frames)
		if err != nil {
			return err
		}
		if len(requested) == 0 {
			return nil
		}
		ids := make([]string, 0, len(requested))
		for id := range requested {
			ids = append(ids, id)
		}
		sort.Strings(ids)
		prepared := make([]plan.PreparedFile, 0, len(ids))
		for _, id := range ids {
			file := findPlanFile(value, id)
			if file == nil || !file.SourceUnverified || file.Category != "official" {
				return fmt.Errorf("receiver requested an invalid file rehash")
			}
			engine.updateSession(runtime, func(data *model.Session) {
				data.Status = "preparing"
				data.CalculationFile = file.RelativePath
			})
			item, err := prepareRequestedFile(ctx, engine, runtime, conn, *file, frames)
			if err != nil {
				return fmt.Errorf("calculate source file %s: %w", file.RelativePath, err)
			}
			prepared = append(prepared, item)
		}
		revised := plan.ReplaceFiles(value, prepared)
		if err := plan.Validate(revised); err != nil {
			return fmt.Errorf("validate revised transfer plan: %w", err)
		}
		patchFiles, patchedBytes := patchedFileSummaries(revised)
		runtime.mu.Lock()
		bundleID := runtime.data.BundleID
		runtime.plan = revised
		runtime.data.Status = "transferring"
		runtime.data.TotalBytes = selectedBytes(revised)
		runtime.data.TotalChunks = len(revised.Chunks)
		runtime.data.TotalFiles = len(revised.Files)
		runtime.data.PatchFiles = patchFiles
		runtime.data.PatchedBytes = patchedBytes
		runtime.data.CalculationFile = ""
		runtime.mu.Unlock()
		engine.emitSession(runtime)
		if err := sendPlan(conn, revised, bundleID); err != nil {
			return err
		}
		ready, err = waitForRevisedPlanReady(ctx, engine, runtime, frames)
		if err != nil {
			return err
		}
		nextMissing, presentBytes, cachedChunks := missingChunks(revised, ready.Bitmap)
		missing = nextMissing
		engine.updateSession(runtime, func(data *model.Session) {
			data.Status = "transferring"
			data.CachedChunks = cachedChunks
			data.CompletedChunks = cachedChunks
			data.TransferredBytes = presentBytes
		})
		value = revised
	}
}

func prepareRequestedFile(ctx context.Context, engine *Engine, runtime *sessionRuntime, conn *peerConn, file model.PlanFile, frames <-chan peerRead) (plan.PreparedFile, error) {
	workCtx, cancel := context.WithCancel(ctx)
	type result struct {
		value plan.PreparedFile
		err   error
	}
	prepared := make(chan result, 1)
	done := make(chan struct{})
	go func() {
		defer close(done)
		value, err := plan.PrepareFile(workCtx, file)
		prepared <- result{value: value, err: err}
	}()
	defer func() {
		cancel()
		<-done
	}()
	ticker := time.NewTicker(15 * time.Second)
	defer ticker.Stop()
	for {
		select {
		case <-ctx.Done():
			return plan.PreparedFile{}, ctx.Err()
		case outcome := <-prepared:
			return outcome.value, outcome.err
		case <-ticker.C:
			// A requested file may take longer to hash than the receiver's
			// normal idle deadline. Its existing credit frame keeps TLS alive.
			if err := conn.write(protocol.Frame{Type: protocol.FrameCredit}); err != nil {
				return plan.PreparedFile{}, err
			}
		case received := <-frames:
			if received.err != nil {
				return plan.PreparedFile{}, received.err
			}
			switch received.frame.Type {
			case protocol.FrameProgress:
				if err := engine.applyPeerProgress(runtime, received.frame.Payload); err != nil {
					return plan.PreparedFile{}, err
				}
			case protocol.FrameError:
				return plan.PreparedFile{}, fmt.Errorf("%s", protocol.DecodeError(received.frame.Payload))
			case protocol.FrameCancel, protocol.FrameFinishResult:
				return plan.PreparedFile{}, fmt.Errorf("peer stopped the transfer")
			default:
				return plan.PreparedFile{}, fmt.Errorf("unexpected frame during file calculation: %d", received.frame.Type)
			}
		}
	}
}

func findPlanFile(value *model.Plan, id string) *model.PlanFile {
	for index := range value.Files {
		if value.Files[index].ID == id {
			return &value.Files[index]
		}
	}
	return nil
}

func patchedFileSummaries(value *model.Plan) ([]model.FileSummary, int64) {
	files := make([]model.FileSummary, 0)
	var total int64
	for _, file := range value.Files {
		if file.Category != "patched" {
			continue
		}
		total += file.Size
		files = append(files, model.FileSummary{
			ID: file.ID, RelativePath: file.RelativePath, Size: file.Size, Category: file.Category,
			ExpectedSize: file.ExpectedSize, ActualSize: file.Size, Reason: file.PatchReason,
		})
	}
	return files, total
}

func waitForRevisedPlanReady(ctx context.Context, engine *Engine, runtime *sessionRuntime, frames <-chan peerRead) (protocol.PlanReady, error) {
	for {
		select {
		case <-ctx.Done():
			return protocol.PlanReady{}, ctx.Err()
		case received := <-frames:
			if received.err != nil {
				return protocol.PlanReady{}, received.err
			}
			switch received.frame.Type {
			case protocol.FramePlanReady:
				return protocol.DecodePlanReady(received.frame.Payload)
			case protocol.FrameProgress:
				if err := engine.applyPeerProgress(runtime, received.frame.Payload); err != nil {
					return protocol.PlanReady{}, err
				}
			case protocol.FrameError:
				return protocol.PlanReady{}, fmt.Errorf("%s", protocol.DecodeError(received.frame.Payload))
			case protocol.FrameCancel, protocol.FrameFinishResult:
				return protocol.PlanReady{}, fmt.Errorf("peer stopped the transfer")
			default:
				return protocol.PlanReady{}, fmt.Errorf("unexpected frame while waiting for revised plan: %d", received.frame.Type)
			}
		}
	}
}

func sendChunkWindow(
	ctx context.Context,
	engine *Engine,
	runtime *sessionRuntime,
	conn *peerConn,
	value *model.Plan,
	missing []uint32,
	ready protocol.PlanReady,
	frames <-chan peerRead,
) (map[string]bool, error) {
	window := min(int(ready.Window), len(missing))
	if window == 0 {
		return nil, nil
	}
	logicalBytes := make([]int64, len(value.Chunks))
	for _, file := range value.Files {
		for _, ref := range file.Chunks {
			logicalBytes[ref.ChunkIndex] += ref.Size
		}
	}
	readCtx, cancelRead := context.WithCancel(ctx)
	prepared := make(chan outboundChunk, 2)
	readDone := make(chan struct{})
	sources := outboundSources(value)
	runtime.mu.Lock()
	compression := runtime.data.CompressionEnabled && ready.Encodings&(1<<protocol.EncodingLZ4) != 0
	retainIdle := runtime.data.BatchSize > 1
	sessionID := runtime.data.ID
	runtime.mu.Unlock()
	cacheKey := value.ID + ":raw"
	if compression {
		cacheKey = value.ID + ":lz4"
	}
	go func() {
		defer close(readDone)
		defer close(prepared)
		for _, index := range missing {
			permit, err := engine.scheduler.acquire(readCtx, sessionID, value.Chunks[index].Size)
			var ref *sharedChunkRef
			if err == nil {
				source := sources[index]
				ref, err = engine.chunks.acquire(readCtx, cacheKey, index, chunkPreparationCapacity(source.Size), retainIdle, func(reuse []byte) ([]byte, error) {
					return engine.encoder.prepare(index, source, compression, reuse)
				})
			}
			chunk := outboundChunk{index: index, ref: ref, permit: permit, err: err}
			select {
			case prepared <- chunk:
			case <-readCtx.Done():
				chunk.release()
				return
			}
			if err != nil {
				return
			}
		}
	}()
	inFlight := make(map[uint32]*sendPermit, window)
	defer func() {
		cancelRead()
		if len(inFlight) != 0 {
			conn.close()
		}
		<-readDone
		for chunk := range prepared {
			chunk.release()
		}
		for _, permit := range inFlight {
			permit.Release()
		}
	}()
	sent, completed := 0, 0
	var inFlightBytes int64
	var pending *outboundChunk
	defer func() {
		if pending != nil {
			pending.release()
		}
	}()
	requestedFiles := make(map[string]bool)
	requestsByIndex := make(map[uint32]map[string]bool)
	stopSending := false
	handleFrame := func(received peerRead) error {
		if received.err != nil {
			return received.err
		}
		requested, err := processSendFrame(ctx, engine, runtime, value, received.frame, inFlight, requestsByIndex, requestedFiles, &inFlightBytes, logicalBytes)
		if err != nil {
			return err
		}
		if requested && !stopSending {
			stopSending = true
			cancelRead()
			if pending != nil {
				pending.release()
				pending = nil
			}
			<-readDone
			for chunk := range prepared {
				chunk.release()
			}
		}
		if received.frame.Type == protocol.FrameChunkAck {
			ack, _ := protocol.DecodeChunkAck(received.frame.Payload)
			if ack.OK {
				completed++
			}
		}
		return nil
	}
	for completed < len(missing) {
		// Prioritize already-read control frames over a prepared payload so a
		// rehash request stops the pipeline before another chunk is written.
		if !stopSending {
			select {
			case received := <-frames:
				if err := handleFrame(received); err != nil {
					return nil, err
				}
				continue
			default:
			}
		}
		if stopSending && len(inFlight) == 0 {
			for index, expected := range requestsByIndex {
				if len(expected) != 0 {
					return nil, fmt.Errorf("receiver did not complete rehash request for chunk %d", index)
				}
			}
			return requestedFiles, nil
		}
		// Keep ACK processing live when this peer's byte window is full.
		if !stopSending && pending != nil && len(inFlight) < window && inFlightBytes+value.Chunks[pending.index].Size <= int64(ready.InFlightBytes) {
			// Check again immediately before writing. If the frame reader has
			// already observed a rehash request, it must win over another chunk.
			select {
			case received := <-frames:
				if err := handleFrame(received); err != nil {
					return nil, err
				}
				continue
			default:
			}
			if err := ctx.Err(); err != nil {
				return nil, err
			}
			encoded, err := protocol.DecodeEncodedChunkData(pending.ref.Data)
			if err != nil {
				return nil, err
			}
			err = conn.writeEncodedChunk(encoded.Index, encoded.Encoding, encoded.RawSize, encoded.Data)
			networkBytes := int64(len(encoded.Data))
			pending.ref.Release()
			pending.ref = nil
			if err != nil {
				return nil, err
			}
			index := pending.index
			inFlight[index] = pending.permit
			inFlightBytes += value.Chunks[index].Size
			pending = nil
			sent++
			engine.updateSession(runtime, func(data *model.Session) {
				data.NetworkBytes += networkBytes
				data.RawNetworkBytes += value.Chunks[index].Size
			})
		}
		var nextChunk <-chan outboundChunk
		if !stopSending && pending == nil && sent < len(missing) && len(inFlight) < window {
			nextChunk = prepared
		}
		select {
		case <-ctx.Done():
			return nil, ctx.Err()
		case chunk := <-nextChunk:
			if err := ctx.Err(); err != nil {
				chunk.release()
				return nil, err
			}
			if chunk.err != nil {
				chunk.release()
				return nil, chunk.err
			}
			pending = &chunk
		case received := <-frames:
			if err := handleFrame(received); err != nil {
				return nil, err
			}
		}
	}
	return nil, nil
}

func processSendFrame(
	ctx context.Context,
	engine *Engine,
	runtime *sessionRuntime,
	value *model.Plan,
	frame protocol.Frame,
	inFlight map[uint32]*sendPermit,
	requestsByIndex map[uint32]map[string]bool,
	requestedFiles map[string]bool,
	inFlightBytes *int64,
	logicalBytes []int64,
) (bool, error) {
	// The receiver emits each request immediately before its matching negative
	// ACK. Keep that pair adjacent so an unrelated frame cannot authorize a
	// checksum failure as a recoverable rehash.
	if len(requestsByIndex) != 0 && frame.Type != protocol.FrameChunkAck {
		return false, fmt.Errorf("rehash request was not followed by its acknowledgement")
	}
	switch frame.Type {
	case protocol.FrameProgress:
		return false, engine.applyPeerProgress(runtime, frame.Payload)
	case protocol.FrameError:
		return false, fmt.Errorf("%s", protocol.DecodeError(frame.Payload))
	case protocol.FrameRehashRequest:
		request, err := protocol.DecodeFileRehashRequest(frame.Payload)
		if err != nil {
			return false, err
		}
		if inFlight[request.Index] == nil || int(request.Index) >= len(value.Chunks) || len(request.FileIDs) == 0 {
			return false, fmt.Errorf("unexpected file rehash request for chunk %d", request.Index)
		}
		if len(requestsByIndex) != 0 {
			return false, fmt.Errorf("duplicate file rehash request before acknowledgement")
		}
		files := make(map[string]bool, len(request.FileIDs))
		for _, id := range request.FileIDs {
			file := findPlanFile(value, id)
			if file == nil || file.Category != "official" || !file.SourceUnverified {
				return false, fmt.Errorf("receiver requested an invalid file rehash")
			}
			containsIndex := false
			for _, ref := range file.Chunks {
				if ref.ChunkIndex == request.Index {
					containsIndex = true
					break
				}
			}
			if !containsIndex {
				return false, fmt.Errorf("rehash request file does not reference chunk %d", request.Index)
			}
			files[id] = true
		}
		requestsByIndex[request.Index] = files
		return true, nil
	case protocol.FrameChunkAck:
		ack, err := protocol.DecodeChunkAck(frame.Payload)
		if err != nil {
			return false, err
		}
		if len(requestsByIndex) != 0 {
			if _, matched := requestsByIndex[ack.Index]; !matched || ack.OK || ack.Message != "rehash requested" {
				return false, fmt.Errorf("rehash request was not followed by its matching negative acknowledgement")
			}
		}
		permit := inFlight[ack.Index]
		if permit == nil || int(ack.Index) >= len(value.Chunks) {
			return false, fmt.Errorf("unexpected chunk acknowledgement %d", ack.Index)
		}
		if !ack.OK {
			files, requested := requestsByIndex[ack.Index]
			if ack.Message != "rehash requested" || !requested {
				return false, fmt.Errorf("receiver rejected chunk %d: %s", ack.Index, ack.Message)
			}
			delete(inFlight, ack.Index)
			*inFlightBytes -= value.Chunks[ack.Index].Size
			permit.Release()
			for id := range files {
				requestedFiles[id] = true
			}
			delete(requestsByIndex, ack.Index)
			return false, nil
		}
		if _, pending := requestsByIndex[ack.Index]; pending {
			return false, fmt.Errorf("rehash request was followed by a successful acknowledgement")
		}
		delete(inFlight, ack.Index)
		*inFlightBytes -= value.Chunks[ack.Index].Size
		permit.Release()
		engine.updateSession(runtime, func(data *model.Session) {
			data.TransferredBytes += logicalBytes[ack.Index]
			data.CompletedChunks++
		})
		return false, nil
	case protocol.FrameCancel, protocol.FrameFinishResult:
		return false, fmt.Errorf("peer stopped the transfer")
	default:
		return false, fmt.Errorf("unexpected frame during chunk transfer: %d", frame.Type)
	}
}

func (e *Engine) applyPeerProgress(runtime *sessionRuntime, payload []byte) error {
	progress, err := protocol.DecodeProgress(payload)
	if err != nil {
		return err
	}
	runtime.mu.Lock()
	totalFiles, totalBytes := runtime.data.TotalFiles, runtime.data.TotalBytes
	runtime.mu.Unlock()
	if progress.TotalFiles != totalFiles || progress.InstalledFiles > totalFiles || progress.InstalledBytes > totalBytes {
		return fmt.Errorf("invalid peer installation progress")
	}
	switch progress.Status {
	case "preparing", "transferring", "verifying", "committing", "waitingForSteamExit", "completed", "failed", "cancelled", "paused":
	default:
		return fmt.Errorf("invalid peer transfer status")
	}
	e.updateSession(runtime, func(data *model.Session) {
		data.DiskBytes = progress.DiskBytes
		data.DiskSpeed = progress.DiskSpeed
		data.InstalledBytes = progress.InstalledBytes
		data.InstalledFiles = progress.InstalledFiles
		switch progress.Status {
		case "verifying", "committing", "waitingForSteamExit":
			data.Status = progress.Status
		}
	})
	return nil
}

func readPeerFrames(ctx context.Context, conn *peerConn, output chan<- peerRead) {
	for {
		frame, err := conn.read()
		select {
		case output <- peerRead{frame: frame, err: err}:
		case <-ctx.Done():
			return
		}
		if err != nil {
			return
		}
	}
}
