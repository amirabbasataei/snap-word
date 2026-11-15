package ws

import (
	"encoding/json"
	"log/slog"
	"sync"
	"time"

	"github.com/gorilla/websocket"
)

// userSendBuffer is how many undelivered events one connection may hold. A
// client that falls this far behind is dropped; it reconnects and re-fetches.
const userSendBuffer = 32

// UserHub keeps one WebSocket per signed-in app instance, outside any game
// room, so the server can push events that used to be polled for (a friend
// accepted the challenge, a new invitation arrived). It is in-memory: with a
// single server instance that is enough, and a client that was offline simply
// re-fetches the REST lists when it reconnects.
type UserHub struct {
	mu    sync.RWMutex
	conns map[string]map[*userConn]struct{}
}

type userConn struct {
	userID string
	conn   *websocket.Conn
	send   chan []byte
	done   chan struct{}
	once   sync.Once
}

func NewUserHub() *UserHub {
	return &UserHub{conns: make(map[string]map[*userConn]struct{})}
}

// Notify delivers {"type": eventType, ...payload} to every connection the user
// has open. It never blocks and does nothing when the user is offline.
func (h *UserHub) Notify(userID, eventType string, payload map[string]any) {
	msg := make(map[string]any, len(payload)+1)
	for k, v := range payload {
		msg[k] = v
	}
	msg["type"] = eventType
	raw, err := json.Marshal(msg)
	if err != nil {
		slog.Error("user ws: marshal failed", "type", eventType, "error", err)
		return
	}

	h.mu.RLock()
	targets := make([]*userConn, 0, len(h.conns[userID]))
	for c := range h.conns[userID] {
		targets = append(targets, c)
	}
	h.mu.RUnlock()

	for _, c := range targets {
		select {
		case c.send <- raw:
		default:
			slog.Warn("user ws: send buffer full, dropping connection", "userID", userID)
			c.close()
		}
	}
}

// Connected reports how many sockets the user has open.
func (h *UserHub) Connected(userID string) int {
	h.mu.RLock()
	defer h.mu.RUnlock()
	return len(h.conns[userID])
}

// Serve registers conn for userID and blocks until it closes. The client only
// ever sends {"type":"ping"}, answered with {"type":"pong"}.
func (h *UserHub) Serve(userID string, conn *websocket.Conn) {
	c := &userConn{
		userID: userID,
		conn:   conn,
		send:   make(chan []byte, userSendBuffer),
		done:   make(chan struct{}),
	}
	h.add(c)
	defer func() {
		c.close()
		h.remove(c)
		conn.Close()
	}()

	go c.writePump()

	conn.SetReadLimit(maxMessageSize)
	_ = conn.SetReadDeadline(time.Now().Add(pongWait))
	conn.SetPongHandler(func(string) error {
		return conn.SetReadDeadline(time.Now().Add(pongWait))
	})
	for {
		_, msg, err := conn.ReadMessage()
		if err != nil {
			return
		}
		// Any traffic proves the peer is alive (an app-level ping covers
		// clients that cannot answer protocol pings).
		_ = conn.SetReadDeadline(time.Now().Add(pongWait))
		var in struct {
			Type string `json:"type"`
		}
		if json.Unmarshal(msg, &in) == nil && in.Type == "ping" {
			select {
			case c.send <- []byte(`{"type":"pong"}`):
			default:
			}
		}
	}
}

func (h *UserHub) add(c *userConn) {
	h.mu.Lock()
	defer h.mu.Unlock()
	set := h.conns[c.userID]
	if set == nil {
		set = make(map[*userConn]struct{})
		h.conns[c.userID] = set
	}
	set[c] = struct{}{}
}

func (h *UserHub) remove(c *userConn) {
	h.mu.Lock()
	defer h.mu.Unlock()
	if set := h.conns[c.userID]; set != nil {
		delete(set, c)
		if len(set) == 0 {
			delete(h.conns, c.userID)
		}
	}
}

func (c *userConn) close() { c.once.Do(func() { close(c.done) }) }

func (c *userConn) writePump() {
	ticker := time.NewTicker(pingPeriod)
	defer func() {
		ticker.Stop()
		c.conn.Close() // unblocks the read loop
	}()
	for {
		select {
		case msg := <-c.send:
			_ = c.conn.SetWriteDeadline(time.Now().Add(writeWait))
			if err := c.conn.WriteMessage(websocket.TextMessage, msg); err != nil {
				return
			}
		case <-ticker.C:
			_ = c.conn.SetWriteDeadline(time.Now().Add(writeWait))
			if err := c.conn.WriteMessage(websocket.PingMessage, nil); err != nil {
				return
			}
		case <-c.done:
			return
		}
	}
}
