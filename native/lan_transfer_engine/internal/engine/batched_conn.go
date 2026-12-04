package engine

import (
	"bufio"
	"net"
	"sync"
)

const tlsWriteBatchSize = 128 * 1024

// batchedConn combines encrypted TLS records only while an application chunk is
// being written. Handshakes and control frames normally pass straight through.
// The caller serializes batches with peerConn.writeMu. The internal mutex also
// covers TLS writes triggered by a concurrent Read, such as alerts or KeyUpdate.
type batchedConn struct {
	net.Conn
	mu       sync.Mutex
	writer   *bufio.Writer
	batching bool
}

func newBatchedConn(conn net.Conn) *batchedConn {
	return &batchedConn{Conn: conn, writer: bufio.NewWriterSize(conn, tlsWriteBatchSize)}
}

func (c *batchedConn) beginBatch() {
	c.mu.Lock()
	defer c.mu.Unlock()
	c.batching = true
}

func (c *batchedConn) endBatch() error {
	c.mu.Lock()
	defer c.mu.Unlock()
	c.batching = false
	return c.writer.Flush()
}

func (c *batchedConn) Write(data []byte) (int, error) {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.batching {
		return c.writer.Write(data)
	}
	return c.Conn.Write(data)
}

// Close must interrupt a blocked flush without acquiring a write lock or
// attempting another flush. Cancellation owns the connection, not queued data.
func (c *batchedConn) Close() error {
	return c.Conn.Close()
}
