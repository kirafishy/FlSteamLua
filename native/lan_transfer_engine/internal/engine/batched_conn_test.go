package engine

import (
	"bytes"
	"context"
	"crypto/tls"
	"errors"
	"net"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"flsteamlua/lan_transfer_engine/internal/protocol"
)

func TestBatchedConnTLSChunkCombinesRecordWrites(t *testing.T) {
	sender, receiver, _, _ := newTransferPair(t)
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	payload := bytes.Repeat([]byte("0123456789abcdef"), (1024*1024)/16)
	writeChunk := func(t *testing.T, batching bool) int64 {
		t.Helper()
		clientPipe, serverPipe := net.Pipe()
		t.Cleanup(func() { clientPipe.Close(); serverPipe.Close() })
		deadline, _ := ctx.Deadline()
		_ = clientPipe.SetDeadline(deadline)
		_ = serverPipe.SetDeadline(deadline)
		counter := &batchWriteCounter{Conn: clientPipe}
		buffered := newBatchedConn(counter)
		client := tls.Client(buffered, sender.identity.ClientConfig(receiver.identity.Fingerprint))
		server := tls.Server(serverPipe, receiver.identity.ServerConfig())
		handshake := make(chan error, 1)
		go func() { handshake <- server.HandshakeContext(ctx) }()
		if err := client.HandshakeContext(ctx); err != nil {
			t.Fatal(err)
		}
		if err := <-handshake; err != nil {
			t.Fatal(err)
		}
		// Reaching this point without an explicit flush proves the handshake
		// uses the direct path. Count only application writes below.
		counter.writes.Store(0)
		readResult := make(chan peerRead, 1)
		go func() {
			frame, err := protocol.ReadFrame(server)
			readResult <- peerRead{frame: frame, err: err}
		}()
		var err error
		if batching {
			peer := &peerConn{conn: client, chunkTransport: buffered}
			err = peer.writeChunk(73, payload)
		} else {
			err = protocol.WriteChunkFrame(client, 73, payload)
		}
		if err != nil {
			t.Fatal(err)
		}
		var received peerRead
		select {
		case received = <-readResult:
		case <-ctx.Done():
			t.Fatal(ctx.Err())
		}
		if received.err != nil || received.frame.Type != protocol.FrameChunkData {
			t.Fatalf("chunk frame was not delivered: type=%d error=%v", received.frame.Type, received.err)
		}
		index, data, err := protocol.DecodeChunkData(received.frame.Payload)
		if err != nil || index != 73 || !bytes.Equal(data, payload) {
			t.Fatalf("TLS batching changed the chunk: index=%d bytes=%d error=%v", index, len(data), err)
		}
		writes := counter.writes.Load()
		// A control frame after endBatch must be readable without another
		// begin/end pair or explicit flush.
		go func() {
			frame, err := protocol.ReadFrame(server)
			readResult <- peerRead{frame: frame, err: err}
		}()
		if err := protocol.WriteFrame(client, protocol.Frame{Type: protocol.FrameFinish}); err != nil {
			t.Fatal(err)
		}
		select {
		case received := <-readResult:
			if received.err != nil || received.frame.Type != protocol.FrameFinish {
				t.Fatalf("control frame waited for a flush: type=%d error=%v", received.frame.Type, received.err)
			}
		case <-ctx.Done():
			t.Fatal(ctx.Err())
		}
		return writes
	}
	plainWrites := writeChunk(t, false)
	batchedWrites := writeChunk(t, true)
	t.Logf("1 MiB TLS chunk writes: direct=%d, batched=%d", plainWrites, batchedWrites)
	if batchedWrites == 0 || batchedWrites*4 > plainWrites {
		t.Fatalf("TLS batching did not reduce underlying writes by four times: direct=%d batched=%d", plainWrites, batchedWrites)
	}
}

func TestBatchedConnReturnsFlushError(t *testing.T) {
	clientPipe, serverPipe := net.Pipe()
	defer clientPipe.Close()
	defer serverPipe.Close()
	want := errors.New("flush failed")
	rejecting := &batchRejectWritesConn{Conn: clientPipe, err: want}
	conn := newBatchedConn(rejecting)
	conn.beginBatch()
	payload := []byte("buffered chunk data")
	if n, err := conn.Write(payload); err != nil || n != len(payload) {
		t.Fatalf("small batch write did not buffer: n=%d error=%v", n, err)
	}
	if rejecting.writes != 0 {
		t.Fatal("small batch was sent before endBatch")
	}
	if err := conn.endBatch(); !errors.Is(err, want) {
		t.Fatalf("flush error was lost: got %v, want %v", err, want)
	}
	if conn.batching {
		t.Fatal("endBatch left subsequent control writes buffered")
	}
}

func TestBatchedConnCloseInterruptsBlockedFlush(t *testing.T) {
	clientPipe, serverPipe := net.Pipe()
	defer clientPipe.Close()
	defer serverPipe.Close()
	started := make(chan struct{})
	conn := newBatchedConn(&batchWriteCounter{Conn: clientPipe, started: started})
	conn.beginBatch()
	if _, err := conn.Write([]byte("queued chunk data")); err != nil {
		t.Fatal(err)
	}
	flushResult := make(chan error, 1)
	go func() { flushResult <- conn.endBatch() }()
	select {
	case <-started:
	case <-time.After(time.Second):
		t.Fatal("flush did not reach the transport")
	}
	closeResult := make(chan error, 1)
	go func() { closeResult <- conn.Close() }()
	select {
	case err := <-closeResult:
		if err != nil {
			t.Fatal(err)
		}
	case <-time.After(time.Second):
		t.Fatal("Close waited on the blocked writer")
	}
	select {
	case err := <-flushResult:
		if err == nil {
			t.Fatal("closing the transport did not fail the blocked flush")
		}
	case <-time.After(time.Second):
		t.Fatal("blocked flush survived transport closure")
	}
}

func TestPeerCloseInterruptsBatchedTLSFlush(t *testing.T) {
	sender, receiver, _, _ := newTransferPair(t)
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	clientPipe, serverPipe := net.Pipe()
	defer clientPipe.Close()
	defer serverPipe.Close()
	deadline, _ := ctx.Deadline()
	_ = clientPipe.SetDeadline(deadline)
	_ = serverPipe.SetDeadline(deadline)
	counter := &batchWriteCounter{Conn: clientPipe}
	buffered := newBatchedConn(counter)
	client := tls.Client(buffered, sender.identity.ClientConfig(receiver.identity.Fingerprint))
	server := tls.Server(serverPipe, receiver.identity.ServerConfig())
	handshake := make(chan error, 1)
	go func() { handshake <- server.HandshakeContext(ctx) }()
	if err := client.HandshakeContext(ctx); err != nil {
		t.Fatal(err)
	}
	if err := <-handshake; err != nil {
		t.Fatal(err)
	}
	counter.started = make(chan struct{})
	buffered.beginBatch()
	if err := protocol.WriteChunkFrame(client, 0, []byte("small chunk")); err != nil {
		t.Fatal(err)
	}
	// TLS Write has returned, so its own active-write interlock no longer
	// protects Close. The encrypted records are still waiting for this flush.
	flushDone := make(chan struct{})
	var flushErr error
	go func() {
		flushErr = buffered.endBatch()
		close(flushDone)
	}()
	select {
	case <-counter.started:
	case <-time.After(time.Second):
		t.Fatal("TLS flush did not reach the blocked transport")
	}
	peer := &peerConn{conn: client, chunkTransport: buffered}
	closeDone := make(chan struct{})
	go func() {
		peer.close()
		close(closeDone)
	}()
	defer func() {
		clientPipe.Close()
		serverPipe.Close()
		for _, done := range []<-chan struct{}{flushDone, closeDone} {
			select {
			case <-done:
			case <-time.After(time.Second):
				t.Error("TLS close/flush survived raw transport closure")
			}
		}
	}()
	select {
	case <-closeDone:
	case <-time.After(time.Second):
		t.Fatal("peer close waited for the blocked TLS flush")
	}
	select {
	case <-flushDone:
		if flushErr == nil {
			t.Fatal("peer close did not interrupt the blocked TLS flush")
		}
	case <-time.After(time.Second):
		t.Fatal("TLS flush survived peer closure")
	}
}

func TestBatchedConnSerializesConcurrentWriteWithFlush(t *testing.T) {
	clientPipe, serverPipe := net.Pipe()
	defer clientPipe.Close()
	defer serverPipe.Close()
	transport := &batchOrderedWritesConn{
		Conn: clientPipe, started: make(chan struct{}),
		release: make(chan struct{}), writes: make(chan string, 2),
	}
	release := sync.OnceFunc(func() { close(transport.release) })
	defer release()
	conn := newBatchedConn(transport)
	conn.beginBatch()
	if _, err := conn.Write([]byte("chunk")); err != nil {
		t.Fatal(err)
	}
	flushResult := make(chan error, 1)
	go func() { flushResult <- conn.endBatch() }()
	select {
	case <-transport.started:
	case <-time.After(time.Second):
		t.Fatal("flush did not reach the transport")
	}
	// A TLS read goroutine can write an alert or KeyUpdate response without
	// holding peerConn.writeMu. Its encrypted record must stay behind the
	// earlier chunk records even when their final flush is still blocked.
	writeStarted := make(chan struct{})
	writeResult := make(chan error, 1)
	go func() {
		close(writeStarted)
		_, err := conn.Write([]byte("control"))
		writeResult <- err
	}()
	<-writeStarted
	returnedEarly := false
	select {
	case err := <-writeResult:
		if err != nil {
			t.Fatal(err)
		}
		returnedEarly = true
	case <-time.After(50 * time.Millisecond):
	}
	release()
	select {
	case err := <-flushResult:
		if err != nil {
			t.Fatal(err)
		}
	case <-time.After(time.Second):
		t.Fatal("flush did not finish after transport release")
	}
	if !returnedEarly {
		select {
		case err := <-writeResult:
			if err != nil {
				t.Fatal(err)
			}
		case <-time.After(time.Second):
			t.Fatal("concurrent control write did not finish after flush")
		}
	}
	first, second := <-transport.writes, <-transport.writes
	if first != "chunk" || second != "control" {
		t.Fatalf("concurrent write overtook buffered TLS records: got %q then %q", first, second)
	}
}

type batchWriteCounter struct {
	net.Conn
	writes  atomic.Int64
	started chan struct{}
	once    sync.Once
}

func (c *batchWriteCounter) Write(data []byte) (int, error) {
	c.writes.Add(1)
	if c.started != nil {
		c.once.Do(func() { close(c.started) })
	}
	return c.Conn.Write(data)
}

type batchRejectWritesConn struct {
	net.Conn
	err    error
	writes int
}

func (c *batchRejectWritesConn) Write([]byte) (int, error) {
	c.writes++
	return 0, c.err
}

type batchOrderedWritesConn struct {
	net.Conn
	started chan struct{}
	release chan struct{}
	writes  chan string
	once    sync.Once
}

func (c *batchOrderedWritesConn) Write(data []byte) (int, error) {
	first := false
	c.once.Do(func() {
		first = true
		close(c.started)
	})
	if first {
		<-c.release
	}
	c.writes <- string(data)
	return len(data), nil
}
