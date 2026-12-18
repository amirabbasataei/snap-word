package ws

import (
	"context"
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

// dialOn connects another socket for userID to the same hub.
func dialOn(t *testing.T, hub *UserHub, userID string) *websocket.Conn {
	t.Helper()
	return dialUser(t, hub, userID)
}

func presenceHub(friends map[string][]string) *UserHub {
	hub := NewUserHub()
	hub.SetPresenceGrace(80 * time.Millisecond)
	hub.SetFriendSource(func(_ context.Context, id string) ([]string, error) {
		return friends[id], nil
	})
	return hub
}

func TestPresenceIsPublishedToFriendsOnly(t *testing.T) {
	hub := presenceHub(map[string][]string{"bob": {"alice"}})
	alice := dialOn(t, hub, "alice")
	stranger := dialOn(t, hub, "carol")
	waitConnected(t, hub, "alice", 1)
	waitConnected(t, hub, "carol", 1)
	if hub.IsOnline("bob") {
		t.Fatal("bob has no socket yet")
	}

	bob := dialOn(t, hub, "bob")
	waitConnected(t, hub, "bob", 1)
	ev := readEvent(t, alice)
	if ev["type"] != "presence" || ev["user_id"] != "bob" || ev["online"] != true {
		t.Fatalf("alice got %v", ev)
	}
	if !hub.IsOnline("bob") {
		t.Fatal("bob should be online")
	}
	_ = stranger.SetReadDeadline(time.Now().Add(150 * time.Millisecond))
	if _, _, err := stranger.ReadMessage(); err == nil {
		t.Fatal("a non-friend must not learn bob's presence")
	}

	bob.Close()
	ev = readEvent(t, alice)
	if ev["type"] != "presence" || ev["user_id"] != "bob" || ev["online"] != false {
		t.Fatalf("alice got %v", ev)
	}
	if hub.IsOnline("bob") {
		t.Fatal("bob should be offline after the grace")
	}
}

func TestPresenceSurvivesAQuickReconnect(t *testing.T) {
	hub := presenceHub(map[string][]string{"bob": {"alice"}})
	alice := dialOn(t, hub, "alice")
	waitConnected(t, hub, "alice", 1)

	bob := dialOn(t, hub, "bob")
	waitConnected(t, hub, "bob", 1)
	if ev := readEvent(t, alice); ev["online"] != true {
		t.Fatalf("got %v", ev)
	}

	// App backgrounded and reopened inside the grace: no flicker.
	bob.Close()
	waitConnected(t, hub, "bob", 0)
	if !hub.IsOnline("bob") {
		t.Fatal("still online during the grace")
	}
	bob2 := dialOn(t, hub, "bob")
	waitConnected(t, hub, "bob", 1)

	_ = alice.SetReadDeadline(time.Now().Add(300 * time.Millisecond))
	if _, raw, err := alice.ReadMessage(); err == nil {
		t.Fatalf("no presence event expected, got %s", raw)
	}
	if !hub.IsOnline("bob") {
		t.Fatal("bob must stay online")
	}
	bob2.Close()
}

func TestBroadcastReachesEveryoneConnected(t *testing.T) {
	hub := NewUserHub()
	a := dialUser(t, hub, "alice")
	b := dialUser(t, hub, "bob")
	waitConnected(t, hub, "alice", 1)
	waitConnected(t, hub, "bob", 1)
	hub.Broadcast("inbox_changed", map[string]any{"reason": "announcement"})
	for _, c := range []*websocket.Conn{a, b} {
		if ev := readEvent(t, c); ev["reason"] != "announcement" {
			t.Fatalf("got %v", ev)
		}
	}
}

// eventStream reads a socket in the background so a test can assert "nothing
// arrives" without a read timeout (gorilla treats a timed-out read as fatal).
type eventStream struct{ ch chan map[string]any }

func streamOf(c *websocket.Conn) *eventStream {
	es := &eventStream{ch: make(chan map[string]any, 32)}
	go func() {
		for {
			_, raw, err := c.ReadMessage()
			if err != nil {
				return
			}
			var m map[string]any
			if json.Unmarshal(raw, &m) == nil {
				es.ch <- m
			}
		}
	}()
	return es
}

func (es *eventStream) next(t *testing.T) map[string]any {
	t.Helper()
	select {
	case m := <-es.ch:
		return m
	case <-time.After(2 * time.Second):
		t.Fatal("timed out waiting for an event")
		return nil
	}
}

func (es *eventStream) expectNone(t *testing.T, d time.Duration) {
	t.Helper()
	select {
	case m := <-es.ch:
		t.Fatalf("no event expected, got %v", m)
	case <-time.After(d):
	}
}

func TestPlayingIsPublishedOncePerChange(t *testing.T) {
	hub := presenceHub(map[string][]string{"bob": {"alice"}})
	alice := streamOf(dialOn(t, hub, "alice"))
	waitConnected(t, hub, "alice", 1)
	dialOn(t, hub, "bob")
	waitConnected(t, hub, "bob", 1)
	if ev := alice.next(t); ev["online"] != true || ev["playing"] != false {
		t.Fatalf("bob came online, got %v", ev)
	}

	hub.SetPlaying("bob", true)
	ev := alice.next(t)
	if ev["type"] != "presence" || ev["user_id"] != "bob" || ev["online"] != true || ev["playing"] != true {
		t.Fatalf("playing start: got %v", ev)
	}
	if !hub.IsPlaying("bob") {
		t.Fatal("bob should be playing")
	}

	hub.SetPlaying("bob", true) // idempotent: nothing new to tell
	alice.expectNone(t, 150*time.Millisecond)

	hub.SetPlaying("bob", false)
	ev = alice.next(t)
	if ev["online"] != true || ev["playing"] != false {
		t.Fatalf("playing end: got %v", ev)
	}
	if hub.IsPlaying("bob") {
		t.Fatal("bob should no longer be playing")
	}
	hub.SetPlaying("bob", false)
	alice.expectNone(t, 150*time.Millisecond)
}

func TestPlayingIsOnlyToldToFriends(t *testing.T) {
	hub := presenceHub(map[string][]string{"bob": {"alice"}})
	alice := streamOf(dialOn(t, hub, "alice"))
	carol := streamOf(dialOn(t, hub, "carol"))
	waitConnected(t, hub, "alice", 1)
	waitConnected(t, hub, "carol", 1)
	dialOn(t, hub, "bob")
	waitConnected(t, hub, "bob", 1)
	alice.next(t) // online
	hub.SetPlaying("bob", true)
	if ev := alice.next(t); ev["playing"] != true {
		t.Fatalf("got %v", ev)
	}
	carol.expectNone(t, 150*time.Millisecond)
}

func TestPlayingIsFalseForAnOfflinePlayer(t *testing.T) {
	hub := presenceHub(map[string][]string{"bob": {"alice"}})
	alice := streamOf(dialOn(t, hub, "alice"))
	waitConnected(t, hub, "alice", 1)

	// No user socket: the flag is kept, nothing is published, nobody "plays".
	hub.SetPlaying("bob", true)
	alice.expectNone(t, 150*time.Millisecond)
	if hub.IsPlaying("bob") {
		t.Fatal("an offline player is never playing")
	}

	// The socket opens mid-game: friends hear online AND playing in one event.
	bob := dialOn(t, hub, "bob")
	waitConnected(t, hub, "bob", 1)
	ev := alice.next(t)
	if ev["online"] != true || ev["playing"] != true {
		t.Fatalf("got %v", ev)
	}

	// The socket drops for good while still in the match: offline + not playing.
	bob.Close()
	ev = alice.next(t)
	if ev["online"] != false || ev["playing"] != false {
		t.Fatalf("got %v", ev)
	}
	if hub.IsPlaying("bob") {
		t.Fatal("offline player must not be playing")
	}

	// The match ending afterwards publishes nothing (already shown as offline).
	hub.SetPlaying("bob", false)
	alice.expectNone(t, 150*time.Millisecond)
}

func TestUserHubConnectHook(t *testing.T) {
	hub := NewUserHub()
	opened := make(chan string, 4)
	hub.SetConnectHook(func(id string) {
		hub.Notify(id, "hello", nil) // the new socket is registered already
		opened <- id
	})
	c := dialUser(t, hub, "alice")
	if ev := readEvent(t, c); ev["type"] != "hello" {
		t.Fatalf("got %v", ev)
	}
	if id := <-opened; id != "alice" {
		t.Fatalf("hook for %q", id)
	}
}
