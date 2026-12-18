package ws

import (
	"context"
	"encoding/json"
	"log/slog"
	"sync"
	"time"

	"github.com/gorilla/websocket"
)

// userSendBuffer is how many undelivered events one connection may hold. A
// client that falls this far behind is dropped; it reconnects and re-fetches.
const userSendBuffer = 32

// presenceGrace is how long a player stays "online" after their last socket
// drops. The app closes the socket whenever it is backgrounded and reopens it
// on return, so without it every app switch would flash the player offline.
const presenceGrace = 8 * time.Second

// FriendSource lists the ids of a player's accepted friends. The hub uses it to
// tell friends when someone comes online or goes offline.
type FriendSource func(ctx context.Context, userID string) ([]string, error)

// UserHub keeps one WebSocket per signed-in app instance, outside any game
// room, so the server can push events that used to be polled for (a friend
// accepted the challenge, a new invitation arrived). It is in-memory: with a
// single server instance that is enough, and a client that was offline simply
// re-fetches the REST lists when it reconnects.
//
// It is also the presence registry: a player is online while they have a socket
// (the app holds one only in the foreground), and their friends are told when
// that changes.
type UserHub struct {
	mu            sync.RWMutex
	conns         map[string]map[*userConn]struct{}
	online        map[string]bool // published presence, lags a drop by the grace
	playing       map[string]bool // seated in an active 1v1 room (see SetPlaying)
	offlineTimers map[string]*time.Timer
	friends       FriendSource
	grace         time.Duration
	onConnect     func(userID string)
}

type userConn struct {
	userID string
	conn   *websocket.Conn
	send   chan []byte
	done   chan struct{}
	once   sync.Once
}

func NewUserHub() *UserHub {
	return &UserHub{
		conns:         make(map[string]map[*userConn]struct{}),
		online:        make(map[string]bool),
		playing:       make(map[string]bool),
		offlineTimers: make(map[string]*time.Timer),
		grace:         presenceGrace,
	}
}

// SetFriendSource enables presence broadcasts to friends. Call before serving.
func (h *UserHub) SetFriendSource(f FriendSource) { h.friends = f }

// SetPresenceGrace overrides presenceGrace (tests). Call before serving.
func (h *UserHub) SetPresenceGrace(d time.Duration) { h.grace = d }

// SetConnectHook has f called, on its own goroutine, whenever a player opens a
// socket: the app was just opened or came back. Call before serving.
func (h *UserHub) SetConnectHook(f func(userID string)) { h.onConnect = f }

// IsOnline reports whether the player has the app open right now.
func (h *UserHub) IsOnline(userID string) bool {
	h.mu.RLock()
	defer h.mu.RUnlock()
	return h.online[userID]
}

// IsPlaying reports whether the player is online and in a running 1v1 match.
// A player who is not online is never playing, whatever the room says.
func (h *UserHub) IsPlaying(userID string) bool {
	h.mu.RLock()
	defer h.mu.RUnlock()
	return h.online[userID] && h.playing[userID]
}

// SetPlaying records that the player's match started (true) or ended (false)
// and, when that changes what their friends see, tells them with one presence
// event. Idempotent, never blocks, and safe to call under a room lock: the hub
// never calls back into a room. A player with no open user socket is not
// published; their friends learn the state if the socket opens later.
func (h *UserHub) SetPlaying(userID string, playing bool) {
	h.mu.Lock()
	wasVisible := h.online[userID] && h.playing[userID]
	if playing {
		h.playing[userID] = true
	} else {
		delete(h.playing, userID)
	}
	online := h.online[userID]
	visible := online && playing
	h.mu.Unlock()
	if visible != wasVisible {
		h.publishPresence(userID, online, visible)
	}
}

// Broadcast delivers an event to every connected player (e.g. an announcement
// an admin just sent).
func (h *UserHub) Broadcast(eventType string, payload map[string]any) {
	h.mu.RLock()
	ids := make([]string, 0, len(h.conns))
	for id := range h.conns {
		ids = append(ids, id)
	}
	h.mu.RUnlock()
	for _, id := range ids {
		h.Notify(id, eventType, payload)
	}
}

// publishPresence tells userID's friends about a change, off the caller's
// goroutine (it queries the friends list). playing is only ever true together
// with online.
func (h *UserHub) publishPresence(userID string, online, playing bool) {
	if h.friends == nil {
		return
	}
	go func() {
		ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		ids, err := h.friends(ctx, userID)
		if err != nil {
			slog.Warn("user ws: presence friends lookup failed", "userID", userID, "error", err)
			return
		}
		for _, id := range ids {
			h.Notify(id, "presence", map[string]any{"user_id": userID, "online": online, "playing": playing})
		}
	}()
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
	if h.onConnect != nil {
		go h.onConnect(userID)
	}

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
	set := h.conns[c.userID]
	if set == nil {
		set = make(map[*userConn]struct{})
		h.conns[c.userID] = set
	}
	set[c] = struct{}{}
	if t := h.offlineTimers[c.userID]; t != nil { // came back within the grace
		t.Stop()
		delete(h.offlineTimers, c.userID)
	}
	cameOnline := !h.online[c.userID]
	h.online[c.userID] = true
	playing := h.playing[c.userID]
	h.mu.Unlock()
	if cameOnline {
		h.publishPresence(c.userID, true, playing)
	}
}

func (h *UserHub) remove(c *userConn) {
	h.mu.Lock()
	defer h.mu.Unlock()
	set := h.conns[c.userID]
	if set == nil {
		return
	}
	delete(set, c)
	if len(set) > 0 {
		return
	}
	delete(h.conns, c.userID)
	userID := c.userID
	if t := h.offlineTimers[userID]; t != nil {
		t.Stop()
	}
	h.offlineTimers[userID] = time.AfterFunc(h.grace, func() {
		h.mu.Lock()
		if len(h.conns[userID]) > 0 { // reconnected just as the timer fired
			h.mu.Unlock()
			return
		}
		delete(h.offlineTimers, userID)
		wasOnline := h.online[userID]
		delete(h.online, userID)
		h.mu.Unlock()
		if wasOnline {
			h.publishPresence(userID, false, false)
		}
	})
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
