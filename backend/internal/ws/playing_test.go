package ws

import (
	"sync"
	"testing"
	"time"

	"wordchain/backend/internal/config"
)

// fakePlaying records the playing flag per player and how often it changed.
type fakePlaying struct {
	mu      sync.Mutex
	state   map[string]bool
	changes map[string][]bool
}

func newFakePlaying() *fakePlaying {
	return &fakePlaying{state: map[string]bool{}, changes: map[string][]bool{}}
}

func (f *fakePlaying) SetPlaying(userID string, playing bool) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.state[userID] = playing
	f.changes[userID] = append(f.changes[userID], playing)
}

func (f *fakePlaying) is(userID string) bool {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.state[userID]
}

func (f *fakePlaying) calls(userID string) []bool {
	f.mu.Lock()
	defer f.mu.Unlock()
	return append([]bool(nil), f.changes[userID]...)
}

func startPlayingRoom(t *testing.T, p *fakePlaying) (*Room, *Client, *Client) {
	t.Helper()
	hub := NewHub(RoomDeps{Playing: p})
	room := hub.GetOrCreateRoom("play-room", "classic")
	c1, c2 := newTestClient(room, "p1"), newTestClient(room, "p2")
	_ = room.Join(c1)
	_ = room.Join(c2)
	drainAll(c1)
	drainAll(c2)
	return room, c1, c2
}

func TestWaitingRoomNeverMarksPlaying(t *testing.T) {
	p := newFakePlaying()
	hub := NewHub(RoomDeps{Playing: p})
	room := hub.GetOrCreateRoom("wait-room", "classic")
	_ = room.Join(newTestClient(room, "p1"))
	if len(p.calls("p1")) != 0 {
		t.Fatalf("a waiting room must not mark anyone playing, got %v", p.calls("p1"))
	}

	// The wait expiring (challenged friend never came) changes nothing either.
	room.expireIfWaiting()
	if len(p.calls("p1")) != 0 {
		t.Fatalf("an expired waiting room must not touch presence, got %v", p.calls("p1"))
	}
}

func TestPlayingStartsWhenTheGameStarts(t *testing.T) {
	p := newFakePlaying()
	startPlayingRoom(t, p)
	for _, id := range []string{"p1", "p2"} {
		if !p.is(id) {
			t.Errorf("%s should be playing once the game is active", id)
		}
		if got := p.calls(id); len(got) != 1 {
			t.Errorf("%s: want exactly one change, got %v", id, got)
		}
	}
}

func TestPlayingEndsOnGameOver(t *testing.T) {
	p := newFakePlaying()
	room, _, _ := startPlayingRoom(t, p)
	room.mu.Lock()
	room.resolveGame("p1")
	room.resolveGame("p1") // a second resolve must not repeat the change
	room.mu.Unlock()
	for _, id := range []string{"p1", "p2"} {
		if p.is(id) {
			t.Errorf("%s still playing after game over", id)
		}
		if got := p.calls(id); len(got) != 2 {
			t.Errorf("%s: want start+end, got %v", id, got)
		}
	}
}

func TestPlayingEndsOnForfeit(t *testing.T) {
	p := newFakePlaying()
	room, c1, _ := startPlayingRoom(t, p)
	room.handleMessage(c1, []byte(`{"type":"forfeit"}`))
	if p.is("p1") || p.is("p2") {
		t.Fatal("forfeit must clear playing for both players")
	}
}

func TestPlayingEndsWhenTheContinueWindowTimesOut(t *testing.T) {
	p := newFakePlaying()
	room, c1, _ := startPlayingRoom(t, p)
	room.handleMessage(c1, []byte(`{"type":"submit_word","word":"zzzzzzqq"}`))
	room.mu.Lock()
	inWindow := room.state == stateContinueWin
	seq, loser := room.continueSeq, room.pendingLossPlayer
	room.mu.Unlock()
	if !inWindow {
		t.Fatal("expected the continue window")
	}
	if !p.is("p1") || !p.is("p2") {
		t.Fatal("both players are still playing during the continue window")
	}
	room.triggerContinueTimeout(seq, loser)
	if p.is("p1") || p.is("p2") {
		t.Fatal("the loss standing must clear playing")
	}
}

func TestPlayingEndsAfterTheDisconnectGrace(t *testing.T) {
	p := newFakePlaying()
	room, c1, _ := startPlayingRoom(t, p)
	room.leave(c1)
	if !p.is("p2") || !p.is("p1") {
		t.Fatal("inside the 30 s grace both are still in the match")
	}
	// What the grace goroutine does when it fires.
	room.mu.Lock()
	room.resolveGame(room.opponentOf("p1"))
	room.mu.Unlock()
	if p.is("p1") || p.is("p2") {
		t.Fatal("playing must clear when the grace window ends the game")
	}
}

func TestCancelledRoomNeverMarksPlaying(t *testing.T) {
	p := newFakePlaying()
	fee := config.EntryFeeCoins
	ledger := &fakeLedger{balances: map[string]int{"p1": fee, "p2": 0}} // p2 cannot pay
	hub := NewHub(RoomDeps{Coins: ledger, Playing: p})
	room := hub.GetOrCreateRoom("poor-room", "classic")
	_ = room.Join(newTestClient(room, "p1"))
	_ = room.Join(newTestClient(room, "p2"))
	time.Sleep(20 * time.Millisecond)
	for _, id := range []string{"p1", "p2"} {
		if len(p.calls(id)) != 0 {
			t.Errorf("%s: an insufficient_coins cancel must not mark playing, got %v", id, p.calls(id))
		}
	}
}

func TestAIOpponentHasNoPresence(t *testing.T) {
	p := newFakePlaying()
	hub := NewHub(RoomDeps{Playing: p})
	room := hub.GetOrCreateRoom("ai-room", "classic")
	_ = room.Join(newTestClient(room, "p1"))
	_ = room.Join(newTestClient(room, config.SystemAIUserID))
	if !p.is("p1") {
		t.Fatal("a human in an AI-fallback room is playing")
	}
	if len(p.calls(config.SystemAIUserID)) != 0 {
		t.Fatal("the AI user must not be tracked")
	}
}
