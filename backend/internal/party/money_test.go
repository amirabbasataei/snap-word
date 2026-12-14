package party

// Fees, prizes, the kill switch and the list announcements, over the harness of
// room_test.go. The storage itself is tested in repository (real Postgres).

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"slices"
	"sync"
	"testing"
	"time"
)

type fakeLedger struct {
	mu         sync.Mutex
	starts     []MatchStart
	finishes   []MatchResult
	short      map[string]bool // who cannot pay
	startErr   error
	failFinish int // how many FinishMatch calls still fail
}

func (f *fakeLedger) StartMatch(_ context.Context, m MatchStart) (string, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if f.startErr != nil {
		return "", f.startErr
	}
	var short []string
	for _, p := range m.Players {
		if m.Fee > 0 && f.short[p.UserID] {
			short = append(short, p.UserID)
		}
	}
	if len(short) > 0 {
		return "", &CannotPayError{UserIDs: short}
	}
	f.starts = append(f.starts, m)
	return fmt.Sprintf("match-%d", len(f.starts)), nil
}

func (f *fakeLedger) FinishMatch(_ context.Context, r MatchResult) error {
	f.mu.Lock()
	defer f.mu.Unlock()
	if f.failFinish > 0 {
		f.failFinish--
		return errors.New("database down")
	}
	f.finishes = append(f.finishes, r)
	return nil
}

func (f *fakeLedger) set(change func(*fakeLedger)) {
	f.mu.Lock()
	defer f.mu.Unlock()
	change(f)
}

func (f *fakeLedger) records() ([]MatchStart, []MatchResult) {
	f.mu.Lock()
	defer f.mu.Unlock()
	return slices.Clone(f.starts), slices.Clone(f.finishes)
}

func TestPartyFeesAreTakenAtTheStartAndPaidOnce(t *testing.T) {
	l := newLive(t)
	l.begin(3, elimination, fee(50))

	starts, finishes := l.ledger.records()
	if len(starts) != 1 || len(finishes) != 0 {
		t.Fatalf("%d starts, %d finishes", len(starts), len(finishes))
	}
	s := starts[0]
	if s.Fee != 50 || s.HostID != "a" || s.Mode != ModeElimination || s.Code != l.room.Code() ||
		!slices.Equal(s.Players, []SeatedPlayer{{"a", 0}, {"b", 1}, {"c", 2}}) || !json.Valid(s.Settings) {
		t.Fatalf("start: %+v", s)
	}

	l.clock.Advance(12 * time.Second)
	l.turn("b")
	l.clock.Advance(12 * time.Second)
	l.all("game_over")

	// Written before game_over went out.
	_, finishes = l.ledger.records()
	if len(finishes) != 1 {
		t.Fatalf("%d finishes", len(finishes))
	}
	r := finishes[0]
	if r.MatchID != "match-1" || r.WinnerID != "c" || string(r.Chain) != "[]" {
		t.Fatalf("result: %+v", r)
	}
	want := []PlayerResult{
		{UserID: "c", Place: 1, Payout: 105},
		{UserID: "b", Place: 2, Out: OutTimeout, Payout: 45},
		{UserID: "a", Place: 3, Out: OutTimeout},
	}
	if !slices.Equal(r.Players, want) {
		t.Fatalf("players: %+v", r.Players)
	}

	l.clock.Advance(2 * time.Minute)
	l.all("room_closed")
	if _, finishes = l.ledger.records(); len(finishes) != 1 {
		t.Fatalf("paid again: %d", len(finishes))
	}
}

func TestPartyAPlayerWhoCannotPayLosesTheSeat(t *testing.T) {
	l := newLive(t)
	l.table(4)
	l.ledger.set(func(f *fakeLedger) { f.short["d"] = true })
	l.send("a", `{"type":"start"}`)
	if m := l.peers["d"].next("error"); m.Code != "insufficient_coins" {
		t.Fatalf("error: %+v", m)
	}
	l.gone("d")
	if gs := l.all("game_start").State; len(gs.Players) != 3 || gs.Pot != 60 {
		t.Fatalf("game_start: %+v", gs)
	}
	starts, _ := l.ledger.records()
	if len(starts) != 1 || len(starts[0].Players) != 3 {
		t.Fatalf("starts: %+v", starts)
	}
	if inRoom(l.hub, "d") {
		t.Fatal("d still holds a seat")
	}
}

func TestPartyTooFewPayersKeepTheRoomWaiting(t *testing.T) {
	l := newLive(t)
	l.table(3)
	l.ledger.set(func(f *fakeLedger) { f.short["c"] = true })
	l.send("a", `{"type":"start"}`)
	if m := l.peers["c"].next("error"); m.Code != "insufficient_coins" {
		t.Fatalf("error: %+v", m)
	}
	l.gone("c")
	l.state("a", func(s *roomState) bool { return len(s.Players) == 2 && s.Status == StatusWaiting })
	if starts, _ := l.ledger.records(); len(starts) != 0 || l.playing.on("a") {
		t.Fatal("a game was started")
	}
}

func TestPartyAStartThatCannotBeStored(t *testing.T) {
	l := newLive(t)
	l.table(3)
	l.ledger.set(func(f *fakeLedger) { f.startErr = errors.New("database down") })
	l.send("a", `{"type":"start"}`)
	if m := l.peers["a"].next("error"); m.Code != "internal_error" {
		t.Fatalf("error: %+v", m)
	}
	if l.room.Status() != StatusWaiting || l.playing.on("a") {
		t.Fatal("a game was started")
	}
	l.ledger.set(func(f *fakeLedger) { f.startErr = nil })
	l.send("a", `{"type":"start"}`)
	l.all("game_start")
}

func TestPartyAFailedPayoutIsRetried(t *testing.T) {
	l := newLive(t)
	l.begin(3, elimination)
	l.ledger.set(func(f *fakeLedger) { f.failFinish = 1 })
	l.clock.Advance(12 * time.Second)
	l.turn("b")
	l.clock.Advance(12 * time.Second)
	l.all("game_over")
	if _, finishes := l.ledger.records(); len(finishes) != 0 {
		t.Fatalf("finishes: %d", len(finishes))
	}
	l.clock.Advance(5 * time.Second)
	if _, finishes := l.ledger.records(); len(finishes) != 1 {
		t.Fatalf("finishes after the retry: %d", len(finishes))
	}
}

func TestPartySwitchingOffClosesTheRoomsNotPlaying(t *testing.T) {
	l := newLive(t)
	l.table(3)
	l.enabled.Store(false)
	l.hub.CloseIdle()
	if m := l.all("room_closed"); m.Reason != "rooms_disabled" {
		t.Fatalf("closed: %+v", m)
	}
	l.gone("a")
	if _, ok := l.hub.Room(l.room.ID()); ok || inRoom(l.hub, "b") {
		t.Fatal("the room is still there")
	}
}

func TestPartySwitchingOffLetsARunningGameEnd(t *testing.T) {
	l := newLive(t)
	l.begin(3, elimination)
	l.enabled.Store(false)
	l.hub.CloseIdle()
	if l.room.Status() != StatusActive {
		t.Fatal("a running game was closed")
	}
	l.clock.Advance(12 * time.Second)
	l.turn("b")
	l.clock.Advance(12 * time.Second)
	l.all("game_over")
	l.send("a", `{"type":"rematch"}`)
	if m := l.peers["a"].next("error"); m.Code != "rooms_disabled" {
		t.Fatalf("rematch: %+v", m)
	}
	if _, finishes := l.ledger.records(); len(finishes) != 1 {
		t.Fatal("the game was not paid")
	}
}

// The switch may also be flipped in the database, with no hook: the start
// itself must notice.
func TestPartyNoStartWhileSwitchedOff(t *testing.T) {
	l := newLive(t)
	l.table(3)
	l.enabled.Store(false)
	l.send("a", `{"type":"start"}`)
	if m := l.all("room_closed"); m.Reason != "rooms_disabled" {
		t.Fatalf("closed: %+v", m)
	}
	if starts, _ := l.ledger.records(); len(starts) != 0 {
		t.Fatal("fees were taken")
	}
}

func TestPartyListAnnouncementsAreThrottled(t *testing.T) {
	l := newLive(t)
	ctx := context.Background()
	room, err := l.hub.Create(ctx, "a", DefaultSettings(), VisibilityPublic)
	if err != nil {
		t.Fatal(err)
	}
	announced := func(want int32) {
		t.Helper()
		if got := l.lists.Load(); got != want {
			t.Fatalf("announced %d times, want %d", got, want)
		}
	}
	join := func(id string) {
		t.Helper()
		if _, err := l.hub.Join(ctx, room.ID(), id); err != nil {
			t.Fatal(err)
		}
	}

	l.clock.Advance(0)
	announced(1) // at once after a quiet spell
	join("b")
	l.clock.Advance(time.Second)
	announced(1)
	join("c") // folded into the pending one
	l.clock.Advance(time.Second)
	announced(2)

	if _, err := l.hub.Create(ctx, "d", DefaultSettings(), VisibilityPrivate); err != nil {
		t.Fatal(err)
	}
	l.clock.Advance(5 * time.Second)
	announced(2) // a private room is not on the list
}

func TestPartyInvitationIsTheHostsWhileWaiting(t *testing.T) {
	l := newLive(t)
	l.table(3)
	inv, err := l.room.Invitation("a")
	if err != nil || inv.RoomID != l.room.ID() || inv.Code != l.room.Code() || inv.HostName != "name-a" ||
		inv.Fee != 20 || inv.Mode != ModeRace || !slices.Equal(inv.Members, []string{"a", "b", "c"}) {
		t.Fatalf("invitation: %+v %v", inv, err)
	}
	if _, err := l.room.Invitation("b"); !errors.Is(err, ErrNotRoomHost) {
		t.Fatalf("a guest: %v", err)
	}
	if _, err := l.room.Invitation("x"); !errors.Is(err, ErrRoomNotFound) {
		t.Fatalf("a stranger: %v", err)
	}
	l.send("a", `{"type":"start"}`)
	l.all("game_start")
	if _, err := l.room.Invitation("a"); !errors.Is(err, ErrRoomStarted) {
		t.Fatalf("while playing: %v", err)
	}
}
