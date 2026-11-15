package ws

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/gorilla/websocket"
)

func dialUser(t *testing.T, hub *UserHub, userID string) *websocket.Conn {
	t.Helper()
	up := websocket.Upgrader{}
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		conn, err := up.Upgrade(w, r, nil)
		if err != nil {
			return
		}
		hub.Serve(userID, conn)
	}))
	t.Cleanup(srv.Close)
	c, _, err := websocket.DefaultDialer.Dial("ws"+strings.TrimPrefix(srv.URL, "http"), nil)
	if err != nil {
		t.Fatalf("dial: %v", err)
	}
	t.Cleanup(func() { c.Close() })
	return c
}

func waitConnected(t *testing.T, hub *UserHub, userID string, want int) {
	t.Helper()
	deadline := time.Now().Add(2 * time.Second)
	for time.Now().Before(deadline) {
		if hub.Connected(userID) == want {
			return
		}
		time.Sleep(5 * time.Millisecond)
	}
	t.Fatalf("connected(%s) = %d, want %d", userID, hub.Connected(userID), want)
}

func readEvent(t *testing.T, c *websocket.Conn) map[string]any {
	t.Helper()
	_ = c.SetReadDeadline(time.Now().Add(2 * time.Second))
	_, raw, err := c.ReadMessage()
	if err != nil {
		t.Fatalf("read: %v", err)
	}
	var m map[string]any
	if err := json.Unmarshal(raw, &m); err != nil {
		t.Fatalf("decode %q: %v", raw, err)
	}
	return m
}

func TestUserHubDeliversToTheRightUser(t *testing.T) {
	hub := NewUserHub()
	a := dialUser(t, hub, "alice")
	b := dialUser(t, hub, "bob")
	waitConnected(t, hub, "alice", 1)
	waitConnected(t, hub, "bob", 1)

	hub.Notify("alice", "challenge_accepted", map[string]any{"room_id": "r1"})

	ev := readEvent(t, a)
	if ev["type"] != "challenge_accepted" || ev["room_id"] != "r1" {
		t.Fatalf("alice got %v", ev)
	}
	_ = b.SetReadDeadline(time.Now().Add(100 * time.Millisecond))
	if _, _, err := b.ReadMessage(); err == nil {
		t.Fatal("bob must not receive alice's event")
	}
}

func TestUserHubPingPongAndCleanup(t *testing.T) {
	hub := NewUserHub()
	c := dialUser(t, hub, "alice")
	waitConnected(t, hub, "alice", 1)

	if err := c.WriteJSON(map[string]string{"type": "ping"}); err != nil {
		t.Fatal(err)
	}
	if ev := readEvent(t, c); ev["type"] != "pong" {
		t.Fatalf("want pong, got %v", ev)
	}

	c.Close()
	waitConnected(t, hub, "alice", 0)
	hub.Notify("alice", "inbox_changed", nil) // offline: must be a harmless no-op
}

func TestUserHubFansOutToEveryDevice(t *testing.T) {
	hub := NewUserHub()
	one := dialUser(t, hub, "alice")
	two := dialUser(t, hub, "alice")
	waitConnected(t, hub, "alice", 2)

	hub.Notify("alice", "inbox_changed", map[string]any{"reason": "friend_request"})
	for _, c := range []*websocket.Conn{one, two} {
		if ev := readEvent(t, c); ev["type"] != "inbox_changed" {
			t.Fatalf("got %v", ev)
		}
	}
}
