package ws

import (
	"sync"
	"testing"
	"time"
)

type leagueSpy struct {
	mu      sync.Mutex
	results []string // "room:winner"
	scores  []map[string]int
}

func (s *leagueSpy) LeagueMatchFinished(room, winner string, scores map[string]int) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.results = append(s.results, room+":"+winner)
	s.scores = append(s.scores, scores)
}

func (s *leagueSpy) got() []string {
	s.mu.Lock()
	defer s.mu.Unlock()
	return append([]string(nil), s.results...)
}

func waitFor(t *testing.T, cond func() bool) {
	t.Helper()
	for i := 0; i < 200; i++ {
		if cond() {
			return
		}
		time.Sleep(10 * time.Millisecond)
	}
	t.Fatal("condition not met in time")
}

func TestLeagueRoomIsFreeRestrictedAndReported(t *testing.T) {
	ledger := &fakeLedger{balances: map[string]int{"p1": 0, "p2": 0}}
	spy := &leagueSpy{}
	hub := NewHub(RoomDeps{Coins: ledger})
	room := hub.OpenLeagueRoom("lg1", [2]string{"p1", "p2"}, time.Time{}, spy)
	if again := hub.OpenLeagueRoom("lg1", [2]string{"p1", "p2"}, time.Time{}, spy); again != room {
		t.Fatal("opening twice must return the same room")
	}

	// A stranger cannot take a seat.
	if err := room.Join(newTestClient(room, "intruder")); err == nil {
		t.Fatal("a non-player joined a league room")
	}
	if snap := hub.LeagueSnapshot("lg1"); !snap.Exists || snap.Started || len(snap.Present) != 0 {
		t.Fatalf("snapshot of an empty room: %+v", snap)
	}

	c1, c2 := newTestClient(room, "p1"), newTestClient(room, "p2")
	_ = room.Join(c1)
	if snap := hub.LeagueSnapshot("lg1"); snap.Started || len(snap.Present) != 1 || snap.Present[0] != "p1" {
		t.Fatalf("one player present: %+v", snap)
	}
	_ = room.Join(c2)

	// Both broke, yet the game starts: league duels have no entry fee.
	if m := drainMsg(c1); m.Type != "game_start" || m.State.EntryFee != 0 {
		t.Fatalf("league game_start: %+v", m)
	}
	if snap := hub.LeagueSnapshot("lg1"); !snap.Started {
		t.Fatalf("started: %+v", snap)
	}

	room.mu.Lock()
	room.resolveGame("p2")
	room.mu.Unlock()
	waitFor(t, func() bool { return len(spy.got()) == 1 })
	if spy.got()[0] != "lg1:p2" {
		t.Fatalf("reported: %v", spy.got())
	}
	if ledger.balance("p1") != 0 || ledger.balance("p2") != 0 {
		t.Fatal("no coins may move in a league duel")
	}
}

func TestLeagueRoomHasNoWaitTimeout(t *testing.T) {
	hub := NewHub(RoomDeps{})
	room := hub.OpenLeagueRoom("lg2", [2]string{"p1", "p2"}, time.Time{}, nil)
	// newRoom arms a timer that cancels a waiting room; a league room must not
	// have one running (the league service owns the no-show rule).
	if room.waitTimer.Stop() {
		t.Fatal("the wait timer of a league room was still armed")
	}
}

func TestSettleLeagueRoomCancelsWaitingRoom(t *testing.T) {
	hub := NewHub(RoomDeps{})
	room := hub.OpenLeagueRoom("lg3", [2]string{"p1", "p2"}, time.Time{}, nil)
	c1 := newTestClient(room, "p1")
	_ = room.Join(c1)

	hub.SettleLeagueRoom("lg3", "p1")
	if m := drainMsg(c1); m.Type != "match_cancelled" || m.Reason != "league_walkover" {
		t.Fatalf("walkover message: %+v", m)
	}
	if snap := hub.LeagueSnapshot("lg3"); !snap.Over {
		t.Fatalf("room should be over: %+v", snap)
	}
	hub.SettleLeagueRoom("lg3", "p1") // harmless
	hub.SettleLeagueRoom("missing", "p1")
}

func TestSettleLeagueRoomResolvesRunningGame(t *testing.T) {
	spy := &leagueSpy{}
	hub := NewHub(RoomDeps{})
	room := hub.OpenLeagueRoom("lg4", [2]string{"p1", "p2"}, time.Time{}, spy)
	c1, c2 := newTestClient(room, "p1"), newTestClient(room, "p2")
	_ = room.Join(c1)
	_ = room.Join(c2)

	hub.SettleLeagueRoom("lg4", "p2")
	var over outMsg
	for _, m := range drainAll(c1) {
		if m.Type == "game_over" {
			over = m
		}
	}
	if over.Winner != "p2" {
		t.Fatalf("game_over: %+v", over)
	}
	waitFor(t, func() bool { return len(spy.got()) == 1 })
}

// A league duel never offers a continue: the first mistake ends it for the
// opponent at once (no continue window).
func TestLeagueLossHasNoContinueWindow(t *testing.T) {
	spy := &leagueSpy{}
	hub := NewHub(RoomDeps{})
	room := hub.OpenLeagueRoom("lg2", [2]string{"p1", "p2"}, time.Time{}, spy)
	c1, c2 := newTestClient(room, "p1"), newTestClient(room, "p2")
	_ = room.Join(c1)
	_ = room.Join(c2)

	room.mu.Lock()
	room.handleLoss("p1", "timeout")
	state := room.state
	room.mu.Unlock()
	if state != stateFinished {
		t.Fatalf("state after a league loss = %s, want finished", state)
	}
	waitFor(t, func() bool { return len(spy.got()) == 1 })
	if spy.got()[0] != "lg2:p2" {
		t.Fatalf("reported: %v", spy.got())
	}
}

// game_start of a league duel carries the time left of the round window, so
// the client can show a countdown; other rooms carry none.
func TestLeagueGameStartCarriesRemainingTime(t *testing.T) {
	hub := NewHub(RoomDeps{})
	room := hub.OpenLeagueRoom("lg5", [2]string{"p1", "p2"}, time.Now().Add(5*time.Minute), nil)
	c1, c2 := newTestClient(room, "p1"), newTestClient(room, "p2")
	_ = room.Join(c1)
	_ = room.Join(c2)

	var start outMsg
	for _, m := range drainAll(c1) {
		if m.Type == "game_start" {
			start = m
		}
	}
	if start.State == nil {
		t.Fatal("no game_start")
	}
	if ms := start.State.LeagueRemainingMS; ms < 295_000 || ms > 300_000 {
		t.Fatalf("league_remaining_ms = %d, want about 300000", ms)
	}
}
