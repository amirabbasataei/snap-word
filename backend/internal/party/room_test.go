package party

// The live room, played over real sockets. Time is a hand-advanced clock, so
// timers, the reconnect grace and the idle timeouts run instantly. The words and
// the settings helpers come from rules_test.go.

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"slices"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/gorilla/websocket"

	"wordchain/backend/internal/config"
	"wordchain/backend/internal/ws"
)

// The wiring in main.go relies on these.
var (
	_ ws.PlayingTracker = (*DuelTracker)(nil)
	_ PlayingTracker    = (*ws.UserHub)(nil)
)

// ── The clock ─────────────────────────────────────────────────────────────

type stepClock struct {
	mu     sync.Mutex
	now    time.Time
	seq    int
	timers []*stepTimer
}

type stepTimer struct {
	clock *stepClock
	at    time.Time
	seq   int
	f     func()
}

func (t *stepTimer) Stop() bool {
	t.clock.mu.Lock()
	defer t.clock.mu.Unlock()
	return t.clock.forget(t)
}

func (c *stepClock) forget(t *stepTimer) bool {
	i := slices.Index(c.timers, t)
	if i < 0 {
		return false
	}
	c.timers = slices.Delete(c.timers, i, i+1)
	return true
}

func (c *stepClock) Now() time.Time {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.now
}

func (c *stepClock) AfterFunc(d time.Duration, f func()) Timer {
	c.mu.Lock()
	defer c.mu.Unlock()
	c.seq++
	t := &stepTimer{clock: c, at: c.now.Add(d), seq: c.seq, f: f}
	c.timers = append(c.timers, t)
	return t
}

// Advance moves time on, running every timer that falls due, in order.
func (c *stepClock) Advance(d time.Duration) {
	c.mu.Lock()
	defer c.mu.Unlock()
	end := c.now.Add(d)
	for {
		var next *stepTimer
		for _, t := range c.timers {
			if t.at.After(end) {
				continue
			}
			if next == nil || t.at.Before(next.at) || (t.at.Equal(next.at) && t.seq < next.seq) {
				next = t
			}
		}
		if next == nil {
			break
		}
		c.forget(next)
		if next.at.After(c.now) {
			c.now = next.at
		}
		c.mu.Unlock()
		next.f()
		c.mu.Lock()
	}
	c.now = end
}

// ── Fakes ─────────────────────────────────────────────────────────────────

type seatNames struct{}

func (seatNames) GetUsernames(_ context.Context, ids []string) (map[string]string, error) {
	out := map[string]string{}
	for _, id := range ids {
		out[id] = "name-" + id
	}
	return out, nil
}

type seatPerks map[string]Perks

func (p seatPerks) GetPerks(_ context.Context, _ []string) (map[string]Perks, error) { return p, nil }

type tauntList map[string]string

func (l tauntList) TauntText(_ context.Context, id string) (string, bool) {
	text, ok := l[id]
	return text, ok
}

type fakeMessages struct {
	mu   sync.Mutex
	kept []string // match | sender | text
}

func (f *fakeMessages) RecordRoomMessage(_ context.Context, matchID, senderID, text string) error {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.kept = append(f.kept, matchID+"|"+senderID+"|"+text)
	return nil
}

func (f *fakeMessages) all() []string {
	f.mu.Lock()
	defer f.mu.Unlock()
	return slices.Clone(f.kept)
}

type fakeStreak struct {
	mu  sync.Mutex
	ids []string
}

func (f *fakeStreak) RecordGamePlayed(_ context.Context, id string, _ time.Time) error {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.ids = append(f.ids, id)
	return nil
}

func (f *fakeStreak) sorted() []string {
	f.mu.Lock()
	defer f.mu.Unlock()
	out := slices.Clone(f.ids)
	slices.Sort(out)
	return out
}

type fakePlaying struct {
	mu  sync.Mutex
	now map[string]bool
}

func (f *fakePlaying) SetPlaying(id string, playing bool) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.now[id] = playing
}

func (f *fakePlaying) on(id string) bool {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.now[id]
}

type fakeDuel struct {
	mu  sync.Mutex
	ids map[string]bool
}

func (f *fakeDuel) set(id string) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.ids[id] = true
}

func (f *fakeDuel) InDuel(id string) bool {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.ids[id]
}

type fakeMisses struct {
	mu    sync.Mutex
	words []string
}

func (f *fakeMisses) RecordWordMiss(w string) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.words = append(f.words, w)
}

func (f *fakeMisses) all() []string {
	f.mu.Lock()
	defer f.mu.Unlock()
	return slices.Clone(f.words)
}

// ── Sockets ───────────────────────────────────────────────────────────────

type peer struct {
	t    *testing.T
	id   string
	conn *websocket.Conn
	in   chan outMsg
}

func (p *peer) send(raw string) {
	p.t.Helper()
	if err := p.conn.WriteMessage(websocket.TextMessage, []byte(raw)); err != nil {
		p.t.Fatalf("%s: send: %v", p.id, err)
	}
}

func (p *peer) read(wanted string) outMsg {
	p.t.Helper()
	select {
	case m, ok := <-p.in:
		if !ok {
			p.t.Fatalf("%s: connection closed while waiting for %s", p.id, wanted)
		}
		return m
	case <-time.After(3 * time.Second):
		p.t.Fatalf("%s: no %s", p.id, wanted)
		return outMsg{}
	}
}

// until reads up to the first message of that type and returns what it skipped.
func (p *peer) until(typ string) (found outMsg, skipped []outMsg) {
	p.t.Helper()
	for {
		m := p.read(typ)
		if m.Type == typ {
			return m, skipped
		}
		skipped = append(skipped, m)
	}
}

func (p *peer) next(typ string) outMsg {
	p.t.Helper()
	m, _ := p.until(typ)
	return m
}

func (p *peer) expectClosed() {
	p.t.Helper()
	for {
		select {
		case _, ok := <-p.in:
			if !ok {
				return
			}
		case <-time.After(3 * time.Second):
			p.t.Fatalf("%s: connection still open", p.id)
		}
	}
}

type live struct {
	t     *testing.T
	clock *stepClock
	hub   *Hub
	url   string
	room  *Room
	peers map[string]*peer
	order []string // who all() reads from, in dial order

	streak   *fakeStreak
	playing  *fakePlaying
	duel     *fakeDuel
	misses   *fakeMisses
	messages *fakeMessages
	ledger   *fakeLedger
	enabled  atomic.Bool  // the kill switch
	lists    atomic.Int32 // public-list announcements
	dice     atomic.Int64 // what the bots roll, in thousandths
}

func newLive(t *testing.T) *live {
	t.Helper()
	l := &live{
		t:        t,
		clock:    &stepClock{now: time.Date(2026, 1, 1, 12, 0, 0, 0, time.UTC)},
		peers:    map[string]*peer{},
		streak:   &fakeStreak{},
		playing:  &fakePlaying{now: map[string]bool{}},
		duel:     &fakeDuel{ids: map[string]bool{}},
		misses:   &fakeMisses{},
		messages: &fakeMessages{},
		ledger:   &fakeLedger{short: map[string]bool{}},
	}
	l.enabled.Store(true)
	l.dice.Store(500)
	l.hub = NewHub(Deps{
		Ledger:        l.ledger,
		Enabled:       l.enabled.Load,
		OnListChanged: func() { l.lists.Add(1) },

		Usernames:  seatNames{},
		Perks:      seatPerks{"b": {Premium: true, AvatarID: "lion"}},
		Taunts:     tauntList{"hurry_up": "زود باش!"},
		Messages:   l.messages,
		Streak:     l.streak,
		WordMisses: l.misses,
		Playing:    l.playing,
		Duel:       l.duel,
		Timing:     l.clock,
		Rng:        keepOrder{},
		Float:      func() float64 { return float64(l.dice.Load()) / 1000 },
	})
	upgrader := websocket.Upgrader{CheckOrigin: func(*http.Request) bool { return true }}
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		conn, err := upgrader.Upgrade(w, r, nil)
		if err != nil {
			return
		}
		_ = l.hub.Serve(r.URL.Query().Get("room"), r.URL.Query().Get("user"), conn)
	}))
	t.Cleanup(srv.Close)
	l.url = "ws" + strings.TrimPrefix(srv.URL, "http")
	return l
}

// open opens a socket to the room without waiting for the server to accept it.
func (l *live) open(id string) *peer {
	l.t.Helper()
	conn, _, err := websocket.DefaultDialer.Dial(l.url+"?room="+l.room.ID()+"&user="+id, nil)
	if err != nil {
		l.t.Fatalf("%s: dial: %v", id, err)
	}
	l.t.Cleanup(func() { conn.Close() })
	p := &peer{t: l.t, id: id, conn: conn, in: make(chan outMsg, 4096)}
	go func() {
		defer close(p.in)
		for {
			_, raw, err := conn.ReadMessage()
			if err != nil {
				return
			}
			var m outMsg
			if err := json.Unmarshal(raw, &m); err != nil {
				return
			}
			p.in <- m
		}
	}()
	return p
}

// dial connects a member of the room.
func (l *live) dial(id string) *peer {
	l.t.Helper()
	p := l.open(id)
	l.peers[id] = p
	l.order = append(l.order, id)
	l.waitFor("socket of "+id, func() bool { return l.connected(id) })
	return p
}

func (l *live) connected(id string) bool {
	l.room.mu.Lock()
	defer l.room.mu.Unlock()
	m := l.room.find(id)
	return m != nil && m.client != nil
}

func (l *live) waitFor(what string, ok func() bool) {
	l.t.Helper()
	for deadline := time.Now().Add(3 * time.Second); !ok(); time.Sleep(2 * time.Millisecond) {
		if time.Now().After(deadline) {
			l.t.Fatalf("timed out waiting for %s", what)
		}
	}
}

func (l *live) forget(id string) {
	l.order = slices.DeleteFunc(l.order, func(o string) bool { return o == id })
}

// drop cuts the player's connection.
func (l *live) drop(id string) {
	l.t.Helper()
	l.forget(id)
	l.peers[id].conn.Close()
	l.waitFor("disconnect of "+id, func() bool { return !l.connected(id) })
}

// gone expects the server to have closed the player's connection.
func (l *live) gone(id string) {
	l.t.Helper()
	l.forget(id)
	l.peers[id].expectClosed()
}

func (l *live) send(id, raw string) {
	l.t.Helper()
	l.peers[id].send(raw)
}

// sync returns once the server has handled everything id sent, with what id had
// not read yet.
func (l *live) sync(id string) []outMsg {
	l.t.Helper()
	l.send(id, `{"type":"ping"}`)
	_, skipped := l.peers[id].until("pong")
	return skipped
}

// all reads the next message of that type from everyone and returns the first's.
func (l *live) all(typ string) outMsg {
	l.t.Helper()
	var first outMsg
	for i, id := range l.order {
		m := l.peers[id].next(typ)
		if i == 0 {
			first = m
		}
	}
	return first
}

// state reads id's room_state messages up to the one that matches.
func (l *live) state(id string, match func(*roomState) bool) *roomState {
	l.t.Helper()
	for {
		m := l.peers[id].next("room_state")
		if m.State != nil && match(m.State) {
			return m.State
		}
	}
}

// table creates a room of a..(n) and connects them all. Rooms have six seats and
// a steady timer unless an edit says otherwise.
func (l *live) table(n int, edits ...func(*Settings)) {
	l.t.Helper()
	s := DefaultSettings()
	s.Seats, s.DropMs = config.PartyMaxSeats, 0
	for _, edit := range edits {
		edit(&s)
	}
	room, err := l.hub.Create(context.Background(), "a", s, VisibilityPublic)
	if err != nil {
		l.t.Fatalf("create: %v", err)
	}
	l.room = room
	for _, id := range ids[1:n] {
		if _, err := l.hub.Join(context.Background(), room.ID(), id); err != nil {
			l.t.Fatalf("join %s: %v", id, err)
		}
	}
	for _, id := range ids[:n] {
		l.dial(id)
	}
}

// begin starts a game of a..(n), seated in that order, and returns the first turn.
func (l *live) begin(n int, edits ...func(*Settings)) outMsg {
	l.t.Helper()
	l.table(n, edits...)
	l.send("a", `{"type":"start"}`)
	l.all("game_start")
	return l.turn("a")
}

func (l *live) turn(id string) outMsg {
	l.t.Helper()
	m := l.all("turn")
	if m.PlayerID != id {
		l.t.Fatalf("turn of %q, want %q", m.PlayerID, id)
	}
	return m
}

// word is a new word that links to the chain.
func (l *live) word(last rune, letters int) string {
	l.room.mu.Lock()
	first := l.room.game.NextLetter()
	l.room.mu.Unlock()
	if first == 0 {
		first = 'ا'
	}
	return makeWord(first, last, letters)
}

func (l *live) submit(id, word string) {
	l.t.Helper()
	l.send(id, `{"type":"submit_word","word":"`+word+`"}`)
}

// play submits an accepted word.
func (l *live) play(id string, last rune, letters int) outMsg {
	l.t.Helper()
	w := l.word(last, letters)
	l.submit(id, w)
	m := l.all("word_accepted")
	if m.PlayerID != id || m.Word != w || m.Letters != letters {
		l.t.Fatalf("word_accepted: %+v", m)
	}
	return m
}

func (l *live) out(id string, reason OutReason) {
	l.t.Helper()
	m := l.all("player_out")
	if m.PlayerID != id || m.Reason != string(reason) {
		l.t.Fatalf("player_out %s %s, want %s %s", m.PlayerID, m.Reason, id, reason)
	}
}

func (l *live) rule(rule Rule, by, to, dir string) outMsg {
	l.t.Helper()
	m := l.all("rule_fired")
	if m.Rule != rule || m.By != by || m.Target != to || m.Direction != dir {
		l.t.Fatalf("rule_fired: %+v", m)
	}
	return m
}

func (l *live) places(m outMsg, want ...placeState) {
	l.t.Helper()
	if !slices.Equal(m.Places, want) {
		l.t.Fatalf("places %v, want %v", m.Places, want)
	}
}

func playerIDs(seats []seatState) []string {
	out := make([]string, len(seats))
	for i, s := range seats {
		out[i] = s.PlayerID
	}
	return out
}

func inRoom(h *Hub, id string) bool {
	_, ok := h.RoomOf(id)
	return ok
}

// ── Starting ──────────────────────────────────────────────────────────────

func TestPartyFullRoomStartsByItself(t *testing.T) {
	l := newLive(t)
	l.table(3, func(s *Settings) { s.Seats = 3 })

	s := l.state("a", func(s *roomState) bool { return s.StartInMs > 0 })
	if s.StartInMs != 3000 || s.Status != StatusWaiting || s.HostID != "a" || s.Pot != 60 ||
		s.Code != l.room.Code() || s.Game != nil {
		t.Fatalf("waiting state: %+v", s)
	}
	if p := s.Players[1]; p.Username != "name-b" || !p.Premium || p.AvatarID != "lion" || !p.Connected || p.Count != nil {
		t.Fatalf("seat: %+v", p)
	}

	l.clock.Advance(3 * time.Second)
	gs := l.all("game_start").State
	if gs.Status != StatusActive || !slices.Equal(playerIDs(gs.Players), []string{"a", "b", "c"}) ||
		gs.Game == nil || gs.Game.CurrentPlayer != "a" || gs.Game.Direction != "cw" ||
		gs.Game.DeadlineMs != 12000 || gs.Players[0].Count == nil || *gs.Players[0].Count != 60 {
		t.Fatalf("game_start: %+v %+v", gs, gs.Game)
	}
	if m := l.turn("a"); m.DeadlineMs != 12000 || m.Round != 1 || m.NextLetter != "" || m.MinLetters != 0 {
		t.Fatalf("turn: %+v", m)
	}
	for _, id := range []string{"a", "b", "c"} {
		if !l.playing.on(id) {
			t.Fatalf("%s is not marked playing", id)
		}
	}
	l.clock.Advance(500 * time.Millisecond)
	if m := l.all("timer_update"); m.RemainingMs != 11500 || m.PlayerID != "a" {
		t.Fatalf("timer_update: %+v", m)
	}
}

func TestPartyCountdownStopsWhenASeatGoesQuiet(t *testing.T) {
	l := newLive(t)
	l.table(3, func(s *Settings) { s.Seats = 3 })
	l.state("a", func(s *roomState) bool { return s.StartInMs > 0 })
	l.drop("c")
	s := l.state("a", func(s *roomState) bool { return !s.Players[2].Connected })
	if s.StartInMs != 0 {
		t.Fatalf("still counting down: %d", s.StartInMs)
	}
	l.clock.Advance(3 * time.Second)
	if l.room.Status() != StatusWaiting {
		t.Fatal("started with a player away")
	}
}

func TestPartyHostStartGuards(t *testing.T) {
	l := newLive(t)
	l.table(2)
	l.send("a", `{"type":"start"}`)
	if m := l.peers["a"].next("error"); m.Code != "not_enough_players" {
		t.Fatalf("two players: %+v", m)
	}

	l = newLive(t)
	l.table(4)
	l.send("b", `{"type":"start"}`)
	if m := l.peers["b"].next("error"); m.Code != "not_room_host" {
		t.Fatalf("guest starting: %+v", m)
	}
	l.drop("d")
	l.send("a", `{"type":"start"}`)
	if m := l.peers["a"].next("error"); m.Code != "players_not_ready" {
		t.Fatalf("a player away: %+v", m)
	}
	l.clock.Advance(30 * time.Second) // d's seat is freed
	l.send("a", `{"type":"start"}`)
	if gs := l.all("game_start").State; len(gs.Players) != 3 {
		t.Fatalf("players: %v", playerIDs(gs.Players))
	}
	if inRoom(l.hub, "d") {
		t.Fatal("d still holds a seat")
	}
}

func TestPartyAPlayerInADuelLosesTheSeatAtTheStart(t *testing.T) {
	l := newLive(t)
	l.table(4)
	l.duel.set("d")
	l.send("a", `{"type":"start"}`)
	if m := l.peers["d"].next("error"); m.Code != "already_in_room" {
		t.Fatalf("error: %+v", m)
	}
	l.gone("d")
	if gs := l.all("game_start").State; len(gs.Players) != 3 || gs.Pot != 60 {
		t.Fatalf("game_start: %+v", gs)
	}
	if inRoom(l.hub, "d") {
		t.Fatal("d still holds a seat")
	}
}

// ── Full games ────────────────────────────────────────────────────────────

func TestPartyRaceToZeroWithSixPlayers(t *testing.T) {
	l := newLive(t)
	l.begin(6, target(40))
	if _, err := l.hub.Join(context.Background(), l.room.ID(), "g"); !errors.Is(err, ErrRoomStarted) {
		t.Fatalf("joining a running game: %v", err)
	}

	for range 3 {
		for i, id := range ids {
			letters := 6
			if id == "a" || id == "b" {
				letters = 10
			}
			l.play(id, plain, letters)
			l.turn(ids[(i+1)%6])
		}
	}
	if m := l.play("a", plain, 10); m.Count == nil || *m.Count != 0 {
		t.Fatalf("winning word: %+v", m)
	}
	over := l.all("game_over")
	l.places(over,
		placeState{"a", 1, 84}, placeState{"b", 2, 36},
		placeState{"c", 3, 0}, placeState{"d", 3, 0}, placeState{"e", 3, 0}, placeState{"f", 3, 0})
	if len(over.Chain) != 19 || over.Chain[0].PlayerID != "a" {
		t.Fatalf("chain: %v", over.Chain)
	}

	l.waitFor("the streaks", func() bool { return slices.Equal(l.streak.sorted(), ids) })
	for _, id := range ids {
		if l.playing.on(id) || inRoom(l.hub, id) {
			t.Fatalf("%s is still in the game", id)
		}
	}
	if l.room.Status() != StatusFinished {
		t.Fatalf("status %s", l.room.Status())
	}

	// A reconnect on the result screen gets the result again.
	l.drop("c")
	l.dial("c")
	s := l.state("c", func(s *roomState) bool { return s.Status == StatusFinished })
	if s.Game == nil || len(s.Game.Places) != 6 || s.Game.CurrentPlayer != "" || len(s.Game.Chain) != 19 {
		t.Fatalf("result state: %+v", s.Game)
	}
}

func TestPartyEliminationWithFivePlayers(t *testing.T) {
	l := newLive(t)
	l.begin(5, elimination)

	l.play("a", plain, 5)
	l.turn("b")
	l.clock.Advance(12 * time.Second)
	l.out("b", OutTimeout)
	l.turn("c")

	// An eliminated player stays, watches and may taunt.
	l.send("b", `{"type":"send_taunt","taunt":"hurry_up"}`)
	if m := l.all("taunt"); m.PlayerID != "b" || m.Text == "" {
		t.Fatalf("taunt: %+v", m)
	}

	l.play("c", plain, 5)
	l.turn("d")
	l.clock.Advance(12 * time.Second)
	l.out("d", OutTimeout)
	l.turn("e")
	l.play("e", plain, 5)
	l.turn("a")
	l.clock.Advance(12 * time.Second)
	l.out("a", OutTimeout)
	l.turn("c")
	l.play("c", plain, 5)
	l.turn("e")
	l.clock.Advance(12 * time.Second)
	l.out("e", OutTimeout)

	l.places(l.all("game_over"),
		placeState{"c", 1, 70}, placeState{"e", 2, 30},
		placeState{"a", 3, 0}, placeState{"d", 4, 0}, placeState{"b", 5, 0})
	l.waitFor("the streaks", func() bool { return slices.Equal(l.streak.sorted(), ids[:5]) })
}

// ── Rules ─────────────────────────────────────────────────────────────────

func TestPartyLetterRules(t *testing.T) {
	l := newLive(t)
	l.begin(4)

	l.play("a", qaf, 5)
	l.rule(RuleReverse, "a", "d", "ccw")
	l.turn("d")
	l.play("d", shin, 5)
	l.rule(RuleSkip, "d", "c", "ccw")
	l.turn("b")

	l.play("b", kaf, 5)
	if m := l.all("choose_window"); m.PlayerID != "b" || m.DeadlineMs != 5000 {
		t.Fatalf("choose_window: %+v", m)
	}
	l.send("c", `{"type":"choose_next","player_id":"a"}`) // not c's to pick
	l.sync("c")
	l.send("b", `{"type":"choose_next","player_id":"d"}`)
	l.rule(RuleChoose, "b", "d", "ccw")
	l.turn("d")

	l.play("d", kaf, 5)
	l.all("choose_window")
	l.clock.Advance(5 * time.Second) // no pick: the normal next
	l.turn("c")
	l.play("c", plain, 5)
	l.turn("b")
}

func TestPartyPlusRuleInARace(t *testing.T) {
	l := newLive(t)
	l.begin(3, withPlus)
	l.play("a", feh, 5)
	m := l.rule(RulePlus, "a", "b", "cw")
	if m.Penalty != 5 || m.Count == nil || *m.Count != 65 {
		t.Fatalf("plus: %+v", m)
	}
	l.turn("b")
}

func TestPartyPlusRuleInElimination(t *testing.T) {
	l := newLive(t)
	l.begin(3, elimination, withPlus)
	l.play("a", feh, 5)
	if m := l.rule(RulePlus, "a", "b", "cw"); m.MinLetters != 5 || m.Count != nil {
		t.Fatalf("plus: %+v", m)
	}
	if m := l.turn("b"); m.MinLetters != 5 {
		t.Fatalf("turn: %+v", m)
	}
	l.submit("b", l.word(plain, 4))
	if m := l.all("word_rejected"); m.Reason != ReasonTooShortRule {
		t.Fatalf("short word: %+v", m)
	}
	l.play("b", plain, 5)
	if m := l.turn("c"); m.MinLetters != 0 {
		t.Fatalf("the demand outlived its turn: %+v", m)
	}
}

func TestPartyRejectedWords(t *testing.T) {
	l := newLive(t)
	l.begin(3)

	l.submit("b", l.word(plain, 5)) // out of turn: ignored
	if skipped := l.sync("b"); len(skipped) != 0 {
		t.Fatalf("answered: %+v", skipped)
	}

	l.submit("a", "نظظظظظ")
	l.submit("a", "نظظظظظ") // too soon to tell the others again
	l.submit("a", l.word(plain, 5))
	rejections := func(id string) int {
		_, skipped := l.peers[id].until("word_accepted")
		n := 0
		for _, m := range skipped {
			if m.Type == "word_rejected" {
				n++
				if m.Reason != "not_in_dictionary" || m.PlayerID != "a" || m.Word != "" {
					t.Fatalf("word_rejected: %+v", m)
				}
			}
		}
		return n
	}
	if a, b := rejections("a"), rejections("b"); a != 2 || b != 1 {
		t.Fatalf("rejections seen: a %d, b %d", a, b)
	}
	if got := l.misses.all(); !slices.Equal(got, []string{"نظظظظظ"}) {
		t.Fatalf("misses: %v", got)
	}
}

// ── Leaving, AFK and disconnects ──────────────────────────────────────────

func TestPartyThreeSilentTurnsRemoveThePlayer(t *testing.T) {
	l := newLive(t)
	l.begin(3, func(s *Settings) { s.TurnSec = 8 })

	for turn := 1; turn <= 2; turn++ {
		l.clock.Advance(8 * time.Second)
		if m := l.all("timeout"); m.PlayerID != "a" || m.Penalty != 5 || m.Count == nil || *m.Count != 60+5*turn {
			t.Fatalf("timeout: %+v", m)
		}
		l.turn("b")
		l.play("b", plain, 5)
		l.turn("c")
		l.play("c", plain, 5)
		l.turn("a")
	}
	l.clock.Advance(8 * time.Second)
	l.all("timeout")
	l.out("a", OutAFK)
	l.gone("a")
	l.turn("b")

	if inRoom(l.hub, "a") || l.playing.on("a") || l.room.Has("a") {
		t.Fatal("a still belongs to the game")
	}
	l.open("a").expectClosed()
	if _, err := l.hub.Create(context.Background(), "a", DefaultSettings(), VisibilityPublic); err != nil {
		t.Fatalf("a new room: %v", err)
	}
}

func TestPartyLeavingMidGame(t *testing.T) {
	l := newLive(t)
	l.begin(3)

	l.send("b", `{"type":"leave"}`)
	l.gone("b")
	l.out("b", OutLeft)
	if inRoom(l.hub, "b") || l.playing.on("b") {
		t.Fatal("b still belongs to the game")
	}

	l.send("c", `{"type":"leave"}`)
	l.gone("c")
	l.out("c", OutLeft)
	l.places(l.all("game_over"), placeState{"a", 1, 60}, placeState{"b", 0, 0}, placeState{"c", 0, 0})
	l.waitFor("the leavers' streaks too", func() bool { return slices.Equal(l.streak.sorted(), ids[:3]) })
}

func TestPartyReconnectGrace(t *testing.T) {
	l := newLive(t)
	l.begin(4, func(s *Settings) { s.TurnSec = 20 })

	l.drop("c")
	l.clock.Advance(19 * time.Second)
	l.play("a", plain, 5)
	l.turn("b")

	l.dial("c")
	s := l.state("c", func(s *roomState) bool { return s.Game != nil })
	if s.Status != StatusActive || s.Game.CurrentPlayer != "b" || len(s.Game.Chain) != 1 ||
		s.Game.DeadlineMs != 20000 || s.Game.TurnMs != 20000 {
		t.Fatalf("state after reconnect: %+v %+v", s, s.Game)
	}
	l.clock.Advance(12 * time.Second) // 31 s after the drop
	for _, m := range l.sync("a") {
		if m.Type == "player_out" {
			t.Fatalf("removed although back: %+v", m)
		}
	}

	l.play("b", plain, 5)
	l.turn("c")
	l.drop("d")
	l.clock.Advance(19 * time.Second)
	l.play("c", plain, 5)
	l.turn("d") // d's clock runs while they are away
	l.clock.Advance(11 * time.Second)
	l.out("d", OutLeft)
	l.turn("a")
	if inRoom(l.hub, "d") {
		t.Fatal("d still holds a seat")
	}
	l.open("d").expectClosed()
}

func TestPartyASecondSocketTellsTheFirst(t *testing.T) {
	l := newLive(t)
	l.begin(3)

	first := l.peers["a"]
	second := l.open("a") // the same account on another device
	if m := first.next("error"); m.Code != "replaced" {
		t.Fatalf("the first socket was told %q, want replaced", m.Code)
	}
	first.expectClosed()

	// The seat is the second socket's: it gets the game and may play.
	if m := second.next("room_state"); m.State == nil || m.State.Game == nil {
		t.Fatalf("room_state on the second socket: %+v", m)
	}
	l.peers["a"] = second
	l.play("a", plain, 5)
	l.turn("b")
	if !l.connected("a") {
		t.Fatal("closing the first socket disconnected the player")
	}
}

// ── The waiting room ──────────────────────────────────────────────────────

func TestPartyHostHandOver(t *testing.T) {
	l := newLive(t)
	l.table(5)

	l.send("a", `{"type":"leave"}`)
	l.gone("a")
	l.state("b", func(s *roomState) bool { return len(s.Players) == 4 && s.HostID == "b" })
	l.send("c", `{"type":"start"}`)
	if m := l.peers["c"].next("error"); m.Code != "not_room_host" {
		t.Fatalf("error: %+v", m)
	}

	// An absent host keeps the seat, and the room once back, but somebody who is
	// there can start meanwhile.
	l.drop("b")
	l.clock.Advance(30 * time.Second)
	l.state("c", func(s *roomState) bool { return len(s.Players) == 4 && s.HostID == "c" })
	l.send("c", `{"type":"start"}`)
	if gs := l.all("game_start").State; !slices.Equal(playerIDs(gs.Players), []string{"c", "d", "e"}) {
		t.Fatalf("players: %v", playerIDs(gs.Players))
	}
}

func TestPartyIdleRoomsClose(t *testing.T) {
	l := newLive(t)
	l.table(2)
	l.clock.Advance(24*time.Hour - time.Second)
	if l.room.Status() != StatusWaiting {
		t.Fatal("closed before its day was over")
	}
	l.clock.Advance(time.Second)
	if m := l.all("room_closed"); m.Reason != "wait_timeout" {
		t.Fatalf("waiting: %+v", m)
	}
	l.gone("a")
	l.gone("b")
	if _, ok := l.hub.Room(l.room.ID()); ok || inRoom(l.hub, "a") || inRoom(l.hub, "b") {
		t.Fatal("the room is still there")
	}

	l = newLive(t)
	l.begin(3, elimination)
	l.clock.Advance(12 * time.Second)
	l.turn("b")
	l.clock.Advance(12 * time.Second)
	l.all("game_over")
	l.clock.Advance(2 * time.Minute)
	if m := l.all("room_closed"); m.Reason != "wait_timeout" {
		t.Fatalf("result screen: %+v", m)
	}
	if _, ok := l.hub.Room(l.room.ID()); ok {
		t.Fatal("the room is still there")
	}
}

func TestPartyRematch(t *testing.T) {
	l := newLive(t)
	l.begin(4, elimination)
	l.play("a", plain, 5)
	l.turn("b")
	l.clock.Advance(12 * time.Second)
	l.turn("c")
	l.play("c", plain, 5)
	l.turn("d")
	l.clock.Advance(12 * time.Second)
	l.turn("a")
	l.clock.Advance(12 * time.Second)
	l.all("game_over")

	waiting := func(n int, host string) {
		t.Helper()
		s := l.state("c", func(s *roomState) bool { return s.Status == StatusWaiting && len(s.Players) == n })
		if s.HostID != host || s.Game != nil {
			t.Fatalf("rematch state: %+v", s)
		}
	}
	l.send("b", `{"type":"rematch"}`)
	waiting(1, "b") // until the host taps too
	l.send("a", `{"type":"rematch"}`)
	waiting(2, "a")
	l.send("a", `{"type":"start"}`)
	if m := l.peers["a"].next("error"); m.Code != "not_enough_players" {
		t.Fatalf("error: %+v", m)
	}
	l.send("c", `{"type":"rematch"}`)
	waiting(3, "a")

	// d has moved on and cannot come back into this one.
	other, err := l.hub.Create(context.Background(), "d", DefaultSettings(), VisibilityPrivate)
	if err != nil {
		t.Fatalf("d's new room: %v", err)
	}
	l.send("d", `{"type":"rematch"}`)
	if m := l.peers["d"].next("error"); m.Code != "already_in_room" {
		t.Fatalf("error: %+v", m)
	}

	l.send("a", `{"type":"start"}`)
	if m := l.peers["d"].next("room_closed"); m.Reason != "game_started" {
		t.Fatalf("d: %+v", m)
	}
	l.gone("d")
	gs := l.all("game_start").State
	if !slices.Equal(playerIDs(gs.Players), []string{"b", "a", "c"}) || len(gs.Game.Chain) != 0 ||
		gs.Players[0].Out != "" || gs.RoomID != l.room.ID() {
		t.Fatalf("game_start: %+v %+v", gs, gs.Game)
	}
	l.turn("b")
	if r, ok := l.hub.RoomOf("d"); !ok || r != other {
		t.Fatal("leaving the old room cost d the new one")
	}
	if r, ok := l.hub.RoomOf("a"); !ok || r != l.room {
		t.Fatal("a is not seated again")
	}
}

func TestPartyTaunts(t *testing.T) {
	l := newLive(t)
	l.table(3)
	l.send("a", `{"type":"send_taunt","taunt":"hurry_up"}`) // no game yet
	for _, m := range l.sync("a") {
		if m.Type == "taunt" {
			t.Fatal("taunt before the game")
		}
	}
	l.send("a", `{"type":"start"}`)
	l.all("game_start")

	l.send("a", `{"type":"send_taunt","taunt":"hurry_up"}`)
	if m := l.all("taunt"); m.PlayerID != "a" || m.Taunt != "hurry_up" || m.Text != "زود باش!" {
		t.Fatalf("taunt: %+v", m)
	}
	l.send("a", `{"type":"send_taunt","taunt":"nonsense"}`)
	l.send("a", `{"type":"send_taunt","taunt":"hurry_up"}`)
	if m := l.peers["a"].next("taunt_rejected"); m.Reason != "rate_limited" {
		t.Fatalf("cooldown: %+v", m)
	}
	l.clock.Advance(5 * time.Second)
	l.send("a", `{"type":"send_taunt","taunt":"hurry_up"}`)
	l.all("taunt")
}

// Only a subscriber («b» here) may write; the text is cleaned, stored once and
// shares the taunts' cooldown.
func TestPartyMessages(t *testing.T) {
	l := newLive(t)
	l.table(3)
	l.send("b", `{"type":"send_message","text":"سلام"}`) // no game yet
	for _, m := range l.sync("b") {
		if m.Type == "taunt" {
			t.Fatal("message before the game")
		}
	}
	l.send("a", `{"type":"start"}`)
	l.all("game_start")

	l.send("a", `{"type":"send_message","text":"سلام"}`)
	if m := l.peers["a"].next("taunt_rejected"); m.Reason != "premium_required" {
		t.Fatalf("free player: %+v", m)
	}
	l.send("b", `{"type":"send_message","text":"   "}`)
	l.send("b", `{"type":"send_message","text":"`+strings.Repeat("ب", config.CustomMessageMaxRunes+1)+`"}`)
	l.send("b", `{"type":"send_message","text":"  سلام \n  بچه‌ها "}`)
	m := l.all("taunt")
	if m.PlayerID != "b" || m.Text != "سلام بچه‌ها" || m.Taunt != config.CustomTauntID || !m.Custom {
		t.Fatalf("message: %+v", m)
	}
	l.send("b", `{"type":"send_taunt","taunt":"hurry_up"}`)
	if m := l.peers["b"].next("taunt_rejected"); m.Reason != "rate_limited" {
		t.Fatalf("cooldown: %+v", m)
	}
	l.clock.Advance(5 * time.Second)
	l.send("b", `{"type":"send_taunt","taunt":"hurry_up"}`)
	if m := l.all("taunt"); m.Custom {
		t.Fatalf("a preset taunt is not custom: %+v", m)
	}
	l.sync("b") // the message was stored before the taunt was read

	kept := l.messages.all()
	if len(kept) != 1 || !strings.HasSuffix(kept[0], "|b|سلام بچه‌ها") || strings.HasPrefix(kept[0], "|") {
		t.Fatalf("stored: %q", kept)
	}
}

// ── The hub ───────────────────────────────────────────────────────────────

func TestPartyOneRoomPerPlayer(t *testing.T) {
	l := newLive(t)
	ctx := context.Background()
	s := DefaultSettings()

	first, err := l.hub.Create(ctx, "a", s, VisibilityPublic)
	if err != nil {
		t.Fatal(err)
	}
	second, err := l.hub.Create(ctx, "b", s, VisibilityPublic)
	if err != nil {
		t.Fatal(err)
	}
	l.duel.set("c")

	for name, err := range map[string]error{
		"a second room":      func() error { _, err := l.hub.Create(ctx, "a", s, VisibilityPublic); return err }(),
		"another room":       func() error { _, err := l.hub.Join(ctx, second.ID(), "a"); return err }(),
		"quick join":         func() error { _, err := l.hub.QuickJoin(ctx, "a", 100); return err }(),
		"create in a duel":   func() error { _, err := l.hub.Create(ctx, "c", s, VisibilityPublic); return err }(),
		"join in a duel":     func() error { _, err := l.hub.Join(ctx, first.ID(), "c"); return err }(),
		"quick join in duel": func() error { _, err := l.hub.QuickJoin(ctx, "c", 100); return err }(),
	} {
		if !errors.Is(err, ErrAlreadyInRoom) {
			t.Errorf("%s: %v", name, err)
		}
	}
	if _, err := l.hub.Join(ctx, first.ID(), "a"); err != nil {
		t.Fatalf("rejoining one's own room: %v", err)
	}

	bad := DefaultSettings()
	bad.Seats = 9
	if _, err := l.hub.Create(ctx, "d", bad, VisibilityPublic); !errors.Is(err, ErrInvalidSettings) {
		t.Fatalf("bad settings: %v", err)
	}
	if _, err := l.hub.Create(ctx, "d", s, "secret"); !errors.Is(err, ErrInvalidSettings) {
		t.Fatalf("bad visibility: %v", err)
	}

	l.room = first
	l.dial("a")
	l.send("a", `{"type":"leave"}`)
	l.gone("a")
	if _, ok := l.hub.Room(first.ID()); ok {
		t.Fatal("an empty room was kept")
	}
	if _, err := l.hub.Join(ctx, second.ID(), "a"); err != nil {
		t.Fatalf("after leaving: %v", err)
	}
}

func TestPartyASeatWithoutASocketIsFreed(t *testing.T) {
	l := newLive(t)
	room, err := l.hub.Create(context.Background(), "a", DefaultSettings(), VisibilityPublic)
	if err != nil {
		t.Fatal(err)
	}
	l.clock.Advance(30 * time.Second)
	if _, ok := l.hub.Room(room.ID()); ok || inRoom(l.hub, "a") {
		t.Fatal("the seat was kept")
	}
}

func TestPartyPublicListCodesAndQuickJoin(t *testing.T) {
	l := newLive(t)
	ctx := context.Background()
	create := func(host string, v Visibility, edits ...func(*Settings)) *Room {
		t.Helper()
		s := DefaultSettings()
		for _, edit := range edits {
			edit(&s)
		}
		r, err := l.hub.Create(ctx, host, s, v)
		if err != nil {
			t.Fatalf("create %s: %v", host, err)
		}
		l.clock.Advance(time.Second) // so that rooms have an age
		return r
	}
	listed := func(want ...*Room) {
		t.Helper()
		var got, ids []string
		for _, s := range l.hub.PublicRooms() {
			got = append(got, s.RoomID)
		}
		for _, r := range want {
			ids = append(ids, r.ID())
		}
		if !slices.Equal(got, ids) {
			t.Fatalf("list %v, want %v", got, ids)
		}
	}

	small := create("a", VisibilityPublic, func(s *Settings) { s.Seats = 3 })
	dear := create("b", VisibilityPublic, fee(100))
	hidden := create("d", VisibilityPrivate)
	if _, err := l.hub.Join(ctx, dear.ID(), "c"); err != nil {
		t.Fatal(err)
	}
	listed(dear, small) // the fullest first; private rooms never
	if s := l.hub.PublicRooms()[0]; s.Taken != 2 || s.Seats != 4 || s.Fee != 100 ||
		s.HostName != "name-b" || s.Rules[RuleSkip] != "ش" {
		t.Fatalf("summary: %+v", s)
	}

	if r, err := l.hub.QuickJoin(ctx, "e", 20); err != nil || r != small {
		t.Fatalf("quick join by fee: %v", err)
	}
	if r, err := l.hub.QuickJoin(ctx, "f", 500); err != nil || r != small {
		t.Fatalf("quick join, the older of two equals: %v", err)
	}
	listed(dear) // small is full
	if _, err := l.hub.Join(ctx, small.ID(), "g"); !errors.Is(err, ErrRoomFull) {
		t.Fatalf("full room: %v", err)
	}
	if inRoom(l.hub, "g") {
		t.Fatal("a refused player was kept")
	}
	if _, err := l.hub.QuickJoin(ctx, "g", 0); !errors.Is(err, ErrNoOpenRoom) {
		t.Fatalf("nothing affordable: %v", err)
	}

	code := hidden.Code()
	if len(code) != config.PartyCodeLength || strings.Trim(code, config.PartyCodeCharset) != "" {
		t.Fatalf("code %q", code)
	}
	if r, err := l.hub.JoinByCode(ctx, " "+strings.ToLower(code)+" ", "g"); err != nil || r != hidden {
		t.Fatalf("join by code: %v", err)
	}
	if _, err := l.hub.JoinByCode(ctx, "000000", "h"); !errors.Is(err, ErrRoomNotFound) {
		t.Fatalf("unknown code: %v", err)
	}
	if _, err := l.hub.Join(ctx, "nothing", "h"); !errors.Is(err, ErrRoomNotFound) {
		t.Fatalf("unknown room: %v", err)
	}
}

func TestPartyDuelTracker(t *testing.T) {
	next := &fakePlaying{now: map[string]bool{}}
	d := NewDuelTracker(next)
	d.SetPlaying("a", true)
	if !d.InDuel("a") || d.InDuel("b") || !next.on("a") {
		t.Fatal("start not recorded or not passed on")
	}
	d.SetPlaying("a", false)
	if d.InDuel("a") || next.on("a") {
		t.Fatal("end not recorded or not passed on")
	}
	NewDuelTracker(nil).SetPlaying("a", true)
}
