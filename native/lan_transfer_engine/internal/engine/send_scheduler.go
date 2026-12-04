package engine

import (
	"container/list"
	"context"
	"fmt"
	"sync"
)

const (
	sendSessionBytes  = int64(16 * 1024 * 1024)
	sendGlobalBytes   = int64(64 * 1024 * 1024)
	sendSessionChunks = 32
	sendActiveLimit   = 4
	sendByteQuantum   = int64(1024 * 1024)
)

// sendScheduler owns raw-byte credit until ACK or transfer failure releases it.
// It only grants credit; file reads and socket writes happen in the caller.
type sendScheduler struct {
	mu       sync.Mutex
	sessions map[string]*sendQueue
	turns    list.List
	bytes    int64
	active   chan struct{}
}

type sendQueue struct {
	id      string
	bytes   int64
	chunks  int
	deficit int64
	pending []*sendRequest
	turn    *list.Element
}

type sendRequest struct {
	ctx     context.Context
	bytes   int64
	ready   chan *sendPermit
	granted *sendPermit
}

// Release returns both byte and chunk credit. The caller releases on ACK and
// also releases outstanding permits when its connection fails or is cancelled.
type sendPermit struct {
	once      sync.Once
	scheduler *sendScheduler
	session   *sendQueue
	bytes     int64
}

func newSendScheduler() *sendScheduler {
	return &sendScheduler{
		sessions: make(map[string]*sendQueue),
		active:   make(chan struct{}, sendActiveLimit),
	}
}

func (s *sendScheduler) acquire(ctx context.Context, sessionID string, rawBytes int64) (*sendPermit, error) {
	if err := ctx.Err(); err != nil {
		return nil, err
	}
	// A request that cannot fit even an empty session must fail rather than
	// wait forever. Every legal protocol chunk fits the normal session limit.
	if rawBytes > sendSessionBytes {
		return nil, fmt.Errorf("chunk size %d exceeds send byte allowance", rawBytes)
	}
	request := &sendRequest{ctx: ctx, bytes: rawBytes, ready: make(chan *sendPermit, 1)}
	s.mu.Lock()
	session := s.sessions[sessionID]
	if session == nil {
		session = &sendQueue{id: sessionID}
		s.sessions[sessionID] = session
	}
	session.pending = append(session.pending, request)
	if session.turn == nil {
		session.turn = s.turns.PushBack(session)
	}
	s.dispatch()
	s.mu.Unlock()
	select {
	case permit := <-request.ready:
		if err := ctx.Err(); err != nil {
			permit.Release()
			return nil, err
		}
		return permit, nil
	case <-ctx.Done():
		s.mu.Lock()
		permit := request.granted
		if permit == nil {
			for index, pending := range session.pending {
				if pending == request {
					session.pending = append(session.pending[:index], session.pending[index+1:]...)
					break
				}
			}
			s.removeEmpty(session)
			s.dispatch()
		}
		s.mu.Unlock()
		if permit != nil {
			permit.Release()
		}
		return nil, ctx.Err()
	}
}

func (p *sendPermit) Release() {
	p.once.Do(func() {
		s := p.scheduler
		s.mu.Lock()
		p.session.bytes -= p.bytes
		p.session.chunks--
		s.bytes -= p.bytes
		s.removeEmpty(p.session)
		s.dispatch()
		s.mu.Unlock()
	})
}

// dispatch uses deficit round robin so a quantum buys the same number of bytes
// for each backlogged device. Full devices are skipped without stopping others.
// The scheduler mutex is held here; completion channels never block.
func (s *sendScheduler) dispatch() {
	for s.turns.Len() != 0 {
		granted, needsCredit := false, false
		turns := s.turns.Len()
		element := s.turns.Front()
		for range turns {
			next := element.Next()
			session := element.Value.(*sendQueue)
			served := false
			s.discardCancelled(session)
			if len(session.pending) != 0 && s.fits(session, session.pending[0].bytes) {
				session.deficit += sendByteQuantum
				for len(session.pending) != 0 {
					s.discardCancelled(session)
					if len(session.pending) == 0 {
						break
					}
					request := session.pending[0]
					if !s.fits(session, request.bytes) {
						break
					}
					if request.bytes > session.deficit {
						needsCredit = true
						break
					}
					session.pending[0] = nil
					session.pending = session.pending[1:]
					session.deficit -= request.bytes
					session.bytes += request.bytes
					session.chunks++
					s.bytes += request.bytes
					permit := &sendPermit{scheduler: s, session: session, bytes: request.bytes}
					request.granted = permit
					request.ready <- permit
					granted = true
					served = true
				}
			}
			if len(session.pending) != 0 {
				if served {
					// Keep unserved devices ahead of a device that consumed this
					// credit return, preserving its next turn across ACKs.
					s.turns.MoveToBack(element)
				}
			} else {
				session.deficit = 0
				s.removeEmpty(session)
			}
			element = next
		}
		if !granted && !needsCredit {
			return
		}
	}
}

func (s *sendScheduler) fits(session *sendQueue, rawBytes int64) bool {
	return session.chunks < sendSessionChunks &&
		session.bytes+rawBytes <= sendSessionBytes &&
		s.bytes+rawBytes <= sendGlobalBytes
}

func (s *sendScheduler) discardCancelled(session *sendQueue) {
	for len(session.pending) != 0 && session.pending[0].ctx.Err() != nil {
		session.pending[0] = nil
		session.pending = session.pending[1:]
	}
}

func (s *sendScheduler) removeEmpty(session *sendQueue) {
	if len(session.pending) != 0 {
		return
	}
	if session.turn != nil {
		s.turns.Remove(session.turn)
		session.turn = nil
	}
	if session.chunks == 0 && s.sessions[session.id] == session {
		delete(s.sessions, session.id)
	}
}

type sendAdmission struct {
	once   sync.Once
	active chan struct{}
}

func (s *sendScheduler) acquireSession(ctx context.Context) (*sendAdmission, error) {
	select {
	case s.active <- struct{}{}:
		permit := &sendAdmission{active: s.active}
		if err := ctx.Err(); err != nil {
			permit.Release()
			return nil, err
		}
		return permit, nil
	case <-ctx.Done():
		return nil, ctx.Err()
	}
}

func (p *sendAdmission) Release() {
	p.once.Do(func() { <-p.active })
}
