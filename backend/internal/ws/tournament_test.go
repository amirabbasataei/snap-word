package ws

import (
	"sync"
	"testing"
	"time"
)

type tournamentSpy struct {
	mu      sync.Mutex
	results []string // "room:winner"
	scores  []map[string]int
}

func (s *tournamentSpy) TournamentMatchFinished(room, winner string, scores map[string]int) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.results = append(s.results, room+":"+winner)
	s.scores = append(s.scores, scores)
}

func (s *tournamentSpy) got() []string {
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

func TestTournamentRoomIsFreeRestrictedAndReported(t *testing.T) {
	ledger := &fakeLedger{balances: map[string]int{"p1": 0, "p2": 0}}
	spy := &tournamentSpy{}
	hub := NewHub(RoomDeps{Coins: ledger})
	room := hub.OpenTournamentRoom("lg1", [2]string{"p1", "p2"}, time.Time{}, spy)
	if again := hub.OpenTournamentRoom("lg1", [2]string{"p1", "p2"}, time.Time{}, spy); again != room {
		t.Fatal("opening twice must return the same room")
	}

	// A stranger cannot take a seat.
	if err := room.Join(newTestClient(room, "intruder")); err == nil {
		t.Fatal("a non-player joined a tournament room")
	}
	if snap := hub.TournamentSnapshot("lg1"); !snap.Exists || snap.Started || len(snap.Present) != 0 {
		t.Fatalf("snapshot of an empty room: %+v", snap)
	}

	c1, c2 := newTestClient(room, "p1"), newTestClient(room, "p2")
	_ = room.Join(c1)
	if snap := hub.TournamentSnapshot("lg1"); snap.Started || len(snap.Present) != 1 || snap.Present[0] != "p1" {
		t.Fatalf("one player present: %+v", snap)
	}
	_ = room.Join(c2)

	// Both broke, yet the game starts: tournament duels have no entry fee.
	if m := drainMsg(c1); m.Type != "game_start" || m.State.EntryFee != 0 {
		t.Fatalf("tournament game_start: %+v", m)
	}
	if snap := hub.TournamentSnapshot("lg1"); !snap.Started {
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
		t.Fatal("no coins may move in a tournament duel")
	}
}

func TestTournamentRoomHasNoWaitTimeout(t *testing.T) {
	hub := NewHub(RoomDeps{})
	room := hub.OpenTournamentRoom("lg2", [2]string{"p1", "p2"}, time.Time{}, nil)
	// newRoom arms a timer that cancels a waiting room; a tournament room must not
	// have one running (the tournament service owns the no-show rule).
	if room.waitTimer.Stop() {
		t.Fatal("the wait timer of a tournament room was still armed")
	}
}

func TestSettleTournamentRoomCancelsWaitingRoom(t *testing.T) {
	hub := NewHub(RoomDeps{})
	room := hub.OpenTournamentRoom("lg3", [2]string{"p1", "p2"}, time.Time{}, nil)
	c1 := newTestClient(room, "p1")
	_ = room.Join(c1)

	hub.SettleTournamentRoom("lg3", "p1")
	if m := drainMsg(c1); m.Type != "match_cancelled" || m.Reason != "tournament_walkover" {
		t.Fatalf("walkover message: %+v", m)
	}
	if snap := hub.TournamentSnapshot("lg3"); !snap.Over {
		t.Fatalf("room should be over: %+v", snap)
	}
	hub.SettleTournamentRoom("lg3", "p1") // harmless
	hub.SettleTournamentRoom("missing", "p1")
}

func TestSettleTournamentRoomResolvesRunningGame(t *testing.T) {
	spy := &tournamentSpy{}
	hub := NewHub(RoomDeps{})
	room := hub.OpenTournamentRoom("lg4", [2]string{"p1", "p2"}, time.Time{}, spy)
	c1, c2 := newTestClient(room, "p1"), newTestClient(room, "p2")
	_ = room.Join(c1)
	_ = room.Join(c2)

	hub.SettleTournamentRoom("lg4", "p2")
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

// A tournament duel never offers a continue: the first mistake ends it for the
// opponent at once (no continue window).
func TestTournamentLossHasNoContinueWindow(t *testing.T) {
	spy := &tournamentSpy{}
	hub := NewHub(RoomDeps{})
	room := hub.OpenTournamentRoom("lg2", [2]string{"p1", "p2"}, time.Time{}, spy)
	c1, c2 := newTestClient(room, "p1"), newTestClient(room, "p2")
	_ = room.Join(c1)
	_ = room.Join(c2)

	room.mu.Lock()
	room.handleLoss("p1", "timeout")
	state := room.state
	room.mu.Unlock()
	if state != stateFinished {
		t.Fatalf("state after a tournament loss = %s, want finished", state)
	}
	waitFor(t, func() bool { return len(spy.got()) == 1 })
	if spy.got()[0] != "lg2:p2" {
		t.Fatalf("reported: %v", spy.got())
	}
}

// game_start of a tournament duel carries the time left of the round window, so
// the client can show a countdown; other rooms carry none.
func TestTournamentGameStartCarriesRemainingTime(t *testing.T) {
	hub := NewHub(RoomDeps{})
	room := hub.OpenTournamentRoom("lg5", [2]string{"p1", "p2"}, time.Now().Add(5*time.Minute), nil)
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
	if ms := start.State.TournamentRemainingMS; ms < 295_000 || ms > 300_000 {
		t.Fatalf("tournament_remaining_ms = %d, want about 300000", ms)
	}
}
