package engine

import (
	"context"
	"crypto/sha1"
	"crypto/tls"
	"encoding/hex"
	"fmt"
	"net"
	"path/filepath"
	"testing"
	"time"

	"flsteamlua/lan_transfer_engine/internal/identity"
	"flsteamlua/lan_transfer_engine/internal/model"
	"flsteamlua/lan_transfer_engine/internal/protocol"
)

func TestSendBatchFiveAcceptedRecipientsQueueDataSlots(t *testing.T) {
	sender, _, _, _ := newTransferPair(t)
	value := transferFixturePlan(t, sender, 8)
	peers := make([]*controlledBatchPeer, 5)
	ids := make([]string, len(peers))
	for index := range peers {
		peers[index] = newControlledBatchPeer(t, sender, fmt.Sprint(index), nil, true)
		ids[index] = peers[index].id
	}
	batch, err := sender.startSendBatch(value.ID, ids, nil)
	if err != nil {
		t.Fatal(err)
	}
	for index, peer := range peers {
		waitBatchSignal(t, peer.offer, "TLS offer")
		peer.approve <- struct{}{}
		waitBatchSignal(t, peer.ready, "receiver plan ready")
		if index < 4 {
			waitBatchSignal(t, peer.firstData, "an admitted recipient's data")
		}
	}
	fifthID := batch.Sessions[4].ID
	queued := awaitTransfer(t, sender, fifthID, func(s model.Session) bool { return s.Status == "queued" || s.Status == "failed" })
	if queued.Status != "queued" || queued.NetworkBytes != 0 || len(sender.scheduler.active) != 4 {
		t.Fatalf("fifth accepted device consumed data resources before admission: %+v slots=%d", queued, len(sender.scheduler.active))
	}
	select {
	case <-peers[4].firstData:
		t.Fatal("fifth recipient received payload while four data slots were occupied")
	default:
	}
	if _, err := sender.cancelSession(batch.Sessions[0].ID); err != nil {
		t.Fatal(err)
	}
	waitBatchSignal(t, peers[4].firstData, "queued recipient after a slot was released")
	if sender.sessionSnapshot(batch.Sessions[0].ID).Status != "cancelled" {
		t.Fatal("released data slot changed the cancelled child's result")
	}
	for _, peer := range peers {
		close(peer.allowAck)
	}
	for index := 1; index < len(peers); index++ {
		final := awaitTransfer(t, sender, batch.Sessions[index].ID, func(s model.Session) bool { return s.Status == "completed" || s.Status == "failed" })
		if final.Status != "completed" {
			t.Fatalf("admitted recipient did not complete: %+v", final)
		}
		if result := peers[index].wait(t); result.err != nil {
			t.Fatal(result.err)
		}
	}
	for _, child := range batch.Sessions {
		awaitBatchWorkerStopped(t, sender, child.ID)
	}
	assertBatchResourcesReleased(t, sender)
}

func TestSendBatchSlowRecipientAndDifferentBitmapsStayIndependent(t *testing.T) {
	sender, _, _, _ := newTransferPair(t)
	value := transferFixturePlan(t, sender, 12)
	// One recipient owns even chunks, the other odd chunks. Both use actual
	// TLS, decode every received block and verify the sender's declared SHA-1.
	slow := newControlledBatchPeer(t, sender, "slow", []byte{0x55, 0x05}, true)
	fast := newControlledBatchPeer(t, sender, "fast", []byte{0xaa, 0x0a}, false)
	batch, err := sender.startSendBatchWithOptions(value.ID, []string{slow.id, fast.id}, nil, true)
	if err != nil {
		t.Fatal(err)
	}
	for _, peer := range []*controlledBatchPeer{slow, fast} {
		waitBatchSignal(t, peer.offer, "TLS offer")
		peer.approve <- struct{}{}
	}
	waitBatchSignal(t, slow.firstData, "slow recipient's first payload")
	fastFinal := awaitTransfer(t, sender, batch.Sessions[1].ID, func(s model.Session) bool { return s.Status == "completed" || s.Status == "failed" })
	if fastFinal.Status != "completed" || fastFinal.CachedChunks != 6 || fastFinal.CompletedChunks != 12 || fastFinal.RawNetworkBytes != 6*65536 || fastFinal.NetworkBytes >= fastFinal.RawNetworkBytes {
		t.Fatalf("fast recipient was blocked, resent cached data or lost compressed accounting: %+v", fastFinal)
	}
	slowProgress := sender.sessionSnapshot(batch.Sessions[0].ID)
	if slowProgress.Status != "transferring" || slowProgress.CompletedChunks != 6 {
		t.Fatalf("slow recipient changed state without its own ACK: %+v", slowProgress)
	}
	if result := fast.wait(t); result.err != nil || result.count != 6 || result.compressed != 6 {
		t.Fatalf("fast recipient's payload/encoding mismatch: %+v", result)
	}
	if _, err := sender.cancelSession(batch.Sessions[0].ID); err != nil {
		t.Fatal(err)
	}
	close(slow.allowAck)
	if sender.sessionSnapshot(batch.Sessions[1].ID).Status != "completed" {
		t.Fatal("slow-device cancellation changed the completed recipient")
	}
	for _, child := range batch.Sessions {
		awaitBatchWorkerStopped(t, sender, child.ID)
	}
	assertBatchResourcesReleased(t, sender)
}

func assertBatchResourcesReleased(t *testing.T, sender *Engine) {
	t.Helper()
	sender.scheduler.mu.Lock()
	bytes, queues, turns := sender.scheduler.bytes, len(sender.scheduler.sessions), sender.scheduler.turns.Len()
	sender.scheduler.mu.Unlock()
	if bytes != 0 || queues != 0 || turns != 0 || len(sender.scheduler.active) != 0 {
		t.Fatalf("batch left scheduler credit pinned: bytes=%d queues=%d turns=%d active=%d", bytes, queues, turns, len(sender.scheduler.active))
	}
	sender.chunks.mu.Lock()
	defer sender.chunks.mu.Unlock()
	for _, entry := range sender.chunks.entries {
		if entry.refs != 0 {
			t.Fatalf("batch left a shared chunk pinned: key=%+v refs=%d", entry.key, entry.refs)
		}
	}
	if sender.chunks.used > sender.chunks.limit {
		t.Fatal("batch exceeded the shared cache allowance")
	}
}

type controlledBatchPeer struct {
	id        string
	offer     chan struct{}
	approve   chan struct{}
	ready     chan struct{}
	firstData chan struct{}
	allowAck  chan struct{}
	result    chan controlledBatchResult
}

type controlledBatchResult struct {
	count      int
	compressed int
	err        error
}

func newControlledBatchPeer(t *testing.T, sender *Engine, name string, bitmap []byte, holdAck bool) *controlledBatchPeer {
	t.Helper()
	instance, err := New(filepath.Join(t.TempDir(), "controlled-peer"))
	if err != nil {
		t.Fatal(err)
	}
	instance.identity, err = identity.LoadOrCreate(filepath.Join(instance.dataDir, "identity"), name)
	if err != nil {
		t.Fatal(err)
	}
	instance.config.DisplayName = name
	listener, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	peer := &controlledBatchPeer{id: "controlled-" + name, offer: make(chan struct{}), approve: make(chan struct{}, 1), ready: make(chan struct{}),
		firstData: make(chan struct{}), allowAck: make(chan struct{}), result: make(chan controlledBatchResult, 1)}
	stop := make(chan struct{})
	done := make(chan struct{})
	t.Cleanup(func() {
		close(stop)
		_ = listener.Close()
		select {
		case <-done:
		case <-time.After(3 * time.Second):
			t.Error("controlled TLS peer did not stop")
		}
		instance.Close()
	})
	sender.peers[peer.id] = model.Peer{ID: peer.id, Alias: name, Address: "127.0.0.1", Port: listener.Addr().(*net.TCPAddr).Port, Fingerprint: instance.identity.Fingerprint}
	go func() {
		defer close(done)
		result := controlledBatchResult{}
		defer func() { peer.result <- result }()
		raw, err := listener.Accept()
		if err != nil {
			result.err = err
			return
		}
		defer raw.Close()
		_ = raw.SetDeadline(time.Now().Add(12 * time.Second))
		conn := tls.Server(raw, instance.identity.ServerConfig())
		if err := conn.HandshakeContext(context.Background()); err != nil {
			result.err = err
			return
		}
		wire, err := instance.performServerHello(conn)
		if err != nil {
			result.err = err
			return
		}
		frame, err := wire.read()
		if err != nil || frame.Type != protocol.FrameOffer {
			result.err = fmt.Errorf("expected offer, type=%d err=%v", frame.Type, err)
			return
		}
		close(peer.offer)
		select {
		case <-peer.approve:
		case <-stop:
			return
		}
		if err := wire.write(protocol.Frame{Type: protocol.FrameDecision, Payload: protocol.EncodeDecision(protocol.Decision{Accepted: true})}); err != nil {
			result.err = err
			return
		}
		var chunks []model.Chunk
		for {
			frame, err = wire.read()
			if err != nil {
				result.err = err
				return
			}
			if frame.Type == protocol.FramePlanChunks {
				values, err := protocol.DecodePlanChunks(frame.Payload)
				if err != nil {
					result.err = err
					return
				}
				chunks = append(chunks, values...)
			}
			if frame.Type == protocol.FramePlanEnd {
				break
			}
		}
		if err := wire.write(protocol.Frame{Type: protocol.FramePlanReady, Payload: protocol.EncodePlanReady(protocol.PlanReady{Window: 32, Bitmap: bitmap, InFlightBytes: uint64(sendSessionBytes), Encodings: 3})}); err != nil {
			result.err = err
			return
		}
		close(peer.ready)
		seen := make(map[uint32]bool)
		var decoded []byte
		for {
			frame, err = wire.read()
			if err != nil {
				result.err = err
				return
			}
			switch frame.Type {
			case protocol.FrameCredit:
				continue
			case protocol.FrameChunkData:
				chunk, err := protocol.DecodeEncodedChunkData(frame.Payload)
				if err != nil || int(chunk.Index) >= len(chunks) {
					result.err = fmt.Errorf("invalid data chunk: %+v, %v", chunk, err)
					return
				}
				if seen[chunk.Index] || (int(chunk.Index)/8 < len(bitmap) && bitmap[chunk.Index/8]&(1<<uint(chunk.Index%8)) != 0) {
					result.err = fmt.Errorf("sent duplicate or locally present chunk %d", chunk.Index)
					return
				}
				seen[chunk.Index] = true
				payload, buffer, err := decodeChunkPayload(chunk, chunks[chunk.Index].Size, decoded)
				decoded = buffer
				if err != nil {
					result.err = err
					return
				}
				sum := sha1.Sum(payload)
				if hex.EncodeToString(sum[:]) != chunks[chunk.Index].SHA1 {
					result.err = fmt.Errorf("chunk %d has incorrect real TLS contents", chunk.Index)
					return
				}
				result.count++
				if chunk.Encoding == protocol.EncodingLZ4 {
					result.compressed++
				}
				if result.count == 1 {
					close(peer.firstData)
					if holdAck {
						select {
						case <-peer.allowAck:
						case <-stop:
							return
						}
					}
				}
				if err := wire.write(protocol.Frame{Type: protocol.FrameChunkAck, Payload: protocol.EncodeChunkAck(protocol.ChunkAck{Index: chunk.Index, OK: true})}); err != nil {
					result.err = err
					return
				}
			case protocol.FrameFinish:
				result.err = wire.write(protocol.Frame{Type: protocol.FrameFinishResult, Payload: protocol.EncodeFinish(protocol.Finish{Status: "received"})})
				return
			default:
				result.err = fmt.Errorf("unexpected data frame %d", frame.Type)
				return
			}
		}
	}()
	return peer
}

func waitBatchSignal(t *testing.T, signal <-chan struct{}, label string) {
	t.Helper()
	select {
	case <-signal:
	case <-time.After(5 * time.Second):
		t.Fatal("timed out waiting for", label)
	}
}

func (p *controlledBatchPeer) wait(t *testing.T) controlledBatchResult {
	t.Helper()
	select {
	case result := <-p.result:
		return result
	case <-time.After(5 * time.Second):
		t.Fatal("controlled TLS peer did not finish")
		return controlledBatchResult{}
	}
}
