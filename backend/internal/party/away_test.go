package party

// The waiting room while its players have the app closed: seats are held, the
// absent are told, nobody blocks a room for good, and a restart loses nothing.

import (
	"context"
	"errors"
	"slices"
	"sync"
	"testing"
	"time"

	"wordchain/backend/internal/config"
)

type fakeNotices struct {
	mu  sync.Mutex
	all []Notice
}

func (f *fakeNotices) add(n Notice) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.all = append(f.all, n)
}

// take waits for one notice of that kind and removes it.
func (f *fakeNotices) take(l *live, kind NoticeKind) Notice {
	l.t.Helper()
	var out Notice
	l.waitFor("notice "+string(kind), func() bool {
		f.mu.Lock()
		defer f.mu.Unlock()
		i := slices.IndexFunc(f.all, func(n Notice) bool { return n.Kind == kind })
		if i < 0 {
			return false
		}
		out = f.all[i]
		f.all = slices.Delete(f.all, i, i+1)
		return true
	})
	return out
}

type fakeStore struct {
	mu    sync.Mutex
	rooms map[string][]byte
}

func (f *fakeStore) SaveRoom(_ context.Context, id string, data []byte) error {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.rooms[id] = slices.Clone(data)
	return nil
}

func (f *fakeStore) DeleteRoom(_ context.Context, id string) error {
	f.mu.Lock()
	defer f.mu.Unlock()
	delete(f.rooms, id)
	return nil
}

func (f *fakeStore) LoadRooms(context.Context) (map[string][]byte, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	out := map[string][]byte{}
	for id, data := range f.rooms {
		out[id] = data
	}
	return out, nil
}

func (f *fakeStore) has(id string) bool {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.rooms[id] != nil
}

func newAwayLive(t *testing.T) (*live, *fakeNotices, *fakeStore) {
	l := newLive(t)
	notices, store := &fakeNotices{}, &fakeStore{rooms: map[string][]byte{}}
	l.hub.deps.Notify, l.hub.deps.Store = notices.add, store
	return l, notices, store
}

func (l *live) join(id string) {
	l.t.Helper()
	if _, err := l.hub.Join(context.Background(), l.room.ID(), id); err != nil {
		l.t.Fatalf("join %s: %v", id, err)
	}
}

func (l *live) away(ids ...string) {
	l.t.Helper()
	for _, id := range ids {
		l.drop(id)
	}
	l.clock.Advance(config.PartyReconnectSec * time.Second)
}

func seats(n int) func(*Settings) { return func(s *Settings) { s.Seats = n } }

// The whole point: the host makes a room, closes the app, and friends turn up
// over the day.
func TestPartyRoomWaitsForItsHost(t *testing.T) {
	l, notices, _ := newAwayLive(t)
	l.table(1, seats(3))
	l.away("a")
	l.clock.Advance(20 * time.Hour)
	if r, ok := l.hub.RoomOf("a"); !ok || r != l.room || l.room.Status() != StatusWaiting {
		t.Fatal("the room did not wait for its host")
	}
	if list := l.hub.PublicRooms(); len(list) != 1 || list[0].HostName != "name-a" {
		t.Fatalf("list: %+v", list)
	}

	l.join("b")
	l.dial("b")
	n := notices.take(l, NoticeJoined)
	if n.ByID != "b" || n.ByName != "name-b" || n.Taken != 2 || n.Seats != 3 ||
		!slices.Equal(n.To, []NoticeTo{{UserID: "a"}}) {
		t.Fatalf("notice: %+v", n)
	}

	l.clock.Advance(20 * time.Hour) // b sitting down started the day again
	l.join("c")
	l.dial("c")
	n = notices.take(l, NoticeJoined)
	if n.Taken != 3 || !slices.Equal(n.To, []NoticeTo{{UserID: "a"}, {UserID: "b", InRoom: true}}) {
		t.Fatalf("full notice: %+v", n)
	}
	l.clock.Advance(time.Minute)
	if l.room.Status() != StatusWaiting {
		t.Fatal("started without the host")
	}

	// The host follows the push: everybody is there, the game starts by itself.
	l.dial("a")
	l.state("a", func(s *roomState) bool { return s.HostID == "a" && s.StartInMs > 0 })
	l.clock.Advance(3 * time.Second)
	if gs := l.all("game_start").State; len(gs.Players) != 3 {
		t.Fatalf("players: %v", playerIDs(gs.Players))
	}
}

func TestPartyStartWithPlayersAway(t *testing.T) {
	l, notices, _ := newAwayLive(t)
	l.table(5)
	l.away("c", "d", "e")
	l.send("a", `{"type":"start"}`)
	if m := l.peers["a"].next("error"); m.Code != "players_not_ready" {
		t.Fatalf("two around: %+v", m)
	}
	if n := notices.take(l, NoticeAwaited); n.ByID != "a" || len(n.To) != 3 {
		t.Fatalf("notice: %+v", n)
	}
	if !inRoom(l.hub, "d") {
		t.Fatal("calling them cost them the seat")
	}

	l.dial("c")
	l.send("a", `{"type":"start"}`)
	if gs := l.all("game_start").State; !slices.Equal(playerIDs(gs.Players), []string{"a", "b", "c"}) || gs.Pot != 60 {
		t.Fatalf("game_start: %+v", gs)
	}
	if n := notices.take(l, NoticeStartedWithout); !slices.Equal(n.To, []NoticeTo{{UserID: "d"}, {UserID: "e"}}) {
		t.Fatalf("notice: %+v", n)
	}
	if inRoom(l.hub, "d") || l.room.Has("e") {
		t.Fatal("the absent still belong to the game")
	}
}

// A start that fails for want of coins leaves the absent their seats.
func TestPartyFailedStartKeepsTheAbsentSeated(t *testing.T) {
	l, _, _ := newAwayLive(t)
	l.table(4)
	l.away("d")
	l.ledger.mu.Lock()
	l.ledger.short["c"] = true
	l.ledger.mu.Unlock()
	l.send("a", `{"type":"start"}`)
	l.gone("c")
	s := l.state("a", func(s *roomState) bool { return len(s.Players) == 3 })
	if s.Status != StatusWaiting || !slices.Contains(playerIDs(s.Players), "d") {
		t.Fatalf("state: %+v", s)
	}
}

func TestPartyFullRoomIsNotBlockedByTheAbsent(t *testing.T) {
	l, notices, _ := newAwayLive(t)
	ctx := context.Background()
	l.table(3, seats(3))
	l.away("a", "c")
	if _, err := l.hub.Join(ctx, l.room.ID(), "d"); !errors.Is(err, ErrRoomFull) {
		t.Fatalf("right away: %v", err)
	}
	if len(l.hub.PublicRooms()) != 0 {
		t.Fatal("a full room is listed")
	}

	l.clock.Advance(config.PartyAwaySeatMin * time.Minute)
	if list := l.hub.PublicRooms(); len(list) != 1 || list[0].Taken != 2 {
		t.Fatalf("list: %+v", list)
	}
	l.join("d") // takes c's seat; a made the room and keeps theirs
	if n := notices.take(l, NoticeSeatTaken); !slices.Equal(n.To, []NoticeTo{{UserID: "c"}}) {
		t.Fatalf("notice: %+v", n)
	}
	if inRoom(l.hub, "c") || !inRoom(l.hub, "a") || !inRoom(l.hub, "d") {
		t.Fatal("wrong seat taken")
	}
	if _, err := l.hub.Join(ctx, l.room.ID(), "e"); !errors.Is(err, ErrRoomFull) {
		t.Fatalf("the host's seat: %v", err)
	}
}

// A seat held while away never locks a player out of the other rooms.
func TestPartyAnAbsentPlayerMaySitElsewhere(t *testing.T) {
	l, _, store := newAwayLive(t)
	ctx := context.Background()
	l.table(1)
	first := l.room
	full, err := l.hub.Create(ctx, "x", DefaultSettings(), VisibilityPublic)
	if err != nil {
		t.Fatal(err)
	}
	for _, id := range []string{"b", "c", "d"} {
		if _, err := l.hub.Join(ctx, full.ID(), id); err != nil {
			t.Fatal(err)
		}
	}
	if _, err := l.hub.Create(ctx, "a", DefaultSettings(), VisibilityPublic); !errors.Is(err, ErrAlreadyInRoom) {
		t.Fatalf("while in the room: %v", err)
	}

	l.drop("a")
	l.clock.Advance(29 * time.Second)
	if _, err := l.hub.Join(ctx, full.ID(), "a"); !errors.Is(err, ErrRoomFull) {
		t.Fatalf("full room: %v", err)
	}
	if !inRoom(l.hub, "a") {
		t.Fatal("a refused join cost the old seat")
	}
	l.clock.Advance(time.Second)

	second, err := l.hub.Create(ctx, "a", DefaultSettings(), VisibilityPublic)
	if err != nil {
		t.Fatalf("once away: %v", err)
	}
	if r, ok := l.hub.RoomOf("a"); !ok || r != second {
		t.Fatal("a does not sit in the new room")
	}
	if _, ok := l.hub.Room(first.ID()); ok || store.has(first.ID()) {
		t.Fatal("the empty old room was kept")
	}
}

func TestPartyListShowsRoomsWithSomebodyFirst(t *testing.T) {
	l, _, _ := newAwayLive(t)
	ctx := context.Background()
	l.table(3)
	quiet := l.room
	l.away("a", "b", "c")
	lively, err := l.hub.Create(ctx, "d", DefaultSettings(), VisibilityPublic)
	if err != nil {
		t.Fatal(err)
	}
	list := l.hub.PublicRooms()
	if len(list) != 2 || list[0].RoomID != lively.ID() || list[1].RoomID != quiet.ID() {
		t.Fatalf("list: %+v", list)
	}
}

func TestPartyWaitingRoomsSurviveARestart(t *testing.T) {
	l, _, store := newAwayLive(t)
	l.table(2, withPlus, seats(3))
	old := l.room
	l.clock.Advance(time.Hour)

	// The next process: a new hub over the same store and clock.
	deps := l.hub.deps
	for _, id := range []string{"a", "b"} { // its sockets are gone with it
		l.peers[id].conn.Close()
	}
	l.order = nil
	l.hub = NewHub(deps)
	if err := l.hub.Restore(context.Background()); err != nil {
		t.Fatal(err)
	}
	back, ok := l.hub.Room(old.ID())
	if !ok || back.Code() != old.Code() || back.Visibility() != old.Visibility() ||
		back.Settings().Letters[RulePlus] != old.Settings().Letters[RulePlus] || back.Settings().Seats != 3 {
		t.Fatalf("restored: %+v", back)
	}
	l.room = back
	if r, ok := l.hub.RoomByCode(old.Code()); !ok || r != back {
		t.Fatal("the code is lost")
	}

	l.dial("a") // reconnects like after any dropped connection
	s := l.state("a", func(s *roomState) bool { return len(s.Players) == 2 })
	if s.HostID != "a" || !slices.Equal(playerIDs(s.Players), []string{"a", "b"}) || s.Players[1].Username != "name-b" {
		t.Fatalf("state: %+v", s)
	}
	l.dial("b")
	l.join("c")
	l.dial("c")
	l.clock.Advance(3 * time.Second)
	l.all("game_start")
	if store.has(back.ID()) {
		t.Fatal("a running game must not come back as a waiting room")
	}
}

func TestPartyRestoreDropsWhatIsOver(t *testing.T) {
	l, _, store := newAwayLive(t)
	l.table(1)
	store.rooms["junk"] = []byte("{")
	restart := func() int {
		l.hub = NewHub(l.hub.deps)
		if err := l.hub.Restore(context.Background()); err != nil {
			t.Fatal(err)
		}
		return l.hub.Snapshot().Rooms
	}
	if n := restart(); n != 1 || store.has("junk") {
		t.Fatalf("%d rooms", n)
	}
	// Its day goes on, it does not start again.
	l.clock.mu.Lock()
	l.clock.timers = nil // the stopped process's
	l.clock.now = l.clock.now.Add(25 * time.Hour)
	l.clock.mu.Unlock()
	if n := restart(); n != 0 || len(store.rooms) != 0 {
		t.Fatalf("after its day: %d rooms, %d stored", n, len(store.rooms))
	}

	l.table(1)
	l.enabled.Store(false)
	if n := restart(); n != 0 || len(store.rooms) != 0 {
		t.Fatalf("switched off: %d rooms, %d stored", n, len(store.rooms))
	}
}

func TestPartyLeavingOnPurposeStillClosesTheRoom(t *testing.T) {
	l, _, store := newAwayLive(t)
	l.table(1)
	l.send("a", `{"type":"leave"}`)
	l.gone("a")
	if _, ok := l.hub.Room(l.room.ID()); ok || store.has(l.room.ID()) {
		t.Fatal("the room was kept")
	}
}
