package party

import (
	"errors"
	"maps"
	"slices"
	"testing"
	"time"

	"wordchain/backend/internal/config"
	"wordchain/backend/internal/engine"
)

// ── Helpers ───────────────────────────────────────────────────────────────

const (
	plain = 'ن' // no rule
	qaf   = 'ق' // reverse
	shin  = 'ش' // skip
	kaf   = 'ک' // choose
	feh   = 'ف' // plus, off by default
)

var ids = []string{"a", "b", "c", "d", "e", "f"}

type fakeClock struct{ t time.Time }

func (c *fakeClock) now() time.Time { return c.t }

// keepOrder seats the players in join order.
type keepOrder struct{}

func (keepOrder) Shuffle(int, func(i, j int)) {}

type reverseOrder struct{}

func (reverseOrder) Shuffle(n int, swap func(i, j int)) {
	for i := 0; i < n/2; i++ {
		swap(i, n-1-i)
	}
}

var wordSeq int

// makeWord returns a new made-up word and adds it to the dictionary, so a test
// controls its first letter, last letter and length (at least 3).
func makeWord(first, last rune, letters int) string {
	filler := []rune("بتجحخدرزسط")
	wordSeq++
	w := make([]rune, letters)
	w[0], w[letters-1] = first, last
	for i, n := 1, wordSeq; i < letters-1; i, n = i+1, n/len(filler) {
		w[i] = filler[n%len(filler)]
	}
	s := string(w)
	engine.ApplyOverrides([]engine.Override{{Word: s, Present: true}})
	return s
}

func elimination(s *Settings) { s.Mode = ModeElimination }

func withPlus(s *Settings) { s.Letters[RulePlus] = feh }

func target(n int) func(*Settings) { return func(s *Settings) { s.Target = n } }

func fee(n int) func(*Settings) { return func(s *Settings) { s.Fee = n } }

type table struct {
	t     *testing.T
	g     *Game
	clock *fakeClock
}

// newTable starts a game of the first n ids, seated in that order.
func newTable(t *testing.T, n int, edits ...func(*Settings)) *table {
	t.Helper()
	s := DefaultSettings()
	s.Seats = config.PartyMaxSeats
	for _, edit := range edits {
		edit(&s)
	}
	clock := &fakeClock{t: time.Date(2026, 1, 1, 12, 0, 0, 0, time.UTC)}
	g, _, err := NewGame(s, ids[:n], clock.now, keepOrder{})
	if err != nil {
		t.Fatalf("NewGame: %v", err)
	}
	return &table{t: t, g: g, clock: clock}
}

// word is a new word that links to the chain.
func (tb *table) word(last rune, letters int) string {
	first := tb.g.NextLetter()
	if first == 0 {
		first = 'ا'
	}
	return makeWord(first, last, letters)
}

// play submits an accepted word for whoever's turn it is.
func (tb *table) play(last rune, letters int) []Event {
	tb.t.Helper()
	w := tb.word(last, letters)
	events, err := tb.g.Submit(tb.g.Current(), w)
	if err != nil {
		tb.t.Fatalf("submit %q: %v", w, err)
	}
	if len(events) == 0 || events[0].Type != EventWordAccepted {
		tb.t.Fatalf("%q not accepted: %+v", w, events)
	}
	return events
}

// timeout lets the deadline pass.
func (tb *table) timeout() []Event {
	tb.t.Helper()
	tb.clock.t = tb.g.Deadline()
	events := tb.g.Expire()
	if len(events) == 0 {
		tb.t.Fatal("nothing expired")
	}
	return events
}

func (tb *table) turnOf(id string) {
	tb.t.Helper()
	if got := tb.g.Current(); got != id {
		tb.t.Fatalf("turn of %q, want %q", got, id)
	}
}

func (tb *table) player(id string) Player {
	tb.t.Helper()
	for _, p := range tb.g.Players() {
		if p.ID == id {
			return p
		}
	}
	tb.t.Fatalf("no player %q", id)
	return Player{}
}

type result struct {
	id            string
	place, payout int
}

func (tb *table) results(want ...result) {
	tb.t.Helper()
	if !tb.g.Over() {
		tb.t.Fatal("game is not over")
	}
	var got []result
	for _, s := range tb.g.Standings() {
		got = append(got, result{s.PlayerID, s.Place, s.Payout})
	}
	if !slices.Equal(got, want) {
		tb.t.Fatalf("standings %v, want %v", got, want)
	}
}

func eventOf(events []Event, typ EventType) (Event, bool) {
	for _, e := range events {
		if e.Type == typ {
			return e, true
		}
	}
	return Event{}, false
}

// ── Settings and start ────────────────────────────────────────────────────

func TestDefaultSettings(t *testing.T) {
	s := DefaultSettings()
	if s.Mode != ModeRace || s.Seats != 4 || s.Fee != 20 || s.TurnSec != 12 ||
		s.DropMs != 0 || s.FloorSec != 5 || s.Target != 60 {
		t.Fatalf("defaults: %+v", s)
	}
	want := map[Rule]rune{RuleReverse: qaf, RuleSkip: shin, RuleChoose: kaf}
	if !maps.Equal(s.Letters, want) {
		t.Fatalf("default rules: %v", s.Letters)
	}
	if err := s.Validate(); err != nil {
		t.Fatalf("defaults are invalid: %v", err)
	}
}

func TestSettingsValidate(t *testing.T) {
	cases := []struct {
		name string
		edit func(*Settings)
		ok   bool
	}{
		{"all four rules", withPlus, true},
		{"no rules", func(s *Settings) { s.Letters = nil }, true},
		{"free room", fee(0), true},
		{"ranges at their ends", func(s *Settings) {
			s.Seats, s.TurnSec, s.FloorSec, s.DropMs, s.Target = 6, 8, 8, 2000, 120
		}, true},
		{"elimination ignores the target", func(s *Settings) { s.Mode, s.Target = ModeElimination, 0 }, true},
		{"unknown mode", func(s *Settings) { s.Mode = "classic" }, false},
		{"too few seats", func(s *Settings) { s.Seats = 2 }, false},
		{"too many seats", func(s *Settings) { s.Seats = 7 }, false},
		{"odd fee", fee(10), false},
		{"turn too short", func(s *Settings) { s.TurnSec = 7 }, false},
		{"turn too long", func(s *Settings) { s.TurnSec = 21 }, false},
		{"odd drop", func(s *Settings) { s.DropMs = 750 }, false},
		{"floor too low", func(s *Settings) { s.FloorSec = 2 }, false},
		{"floor too high", func(s *Settings) { s.FloorSec = 9 }, false},
		{"target too low", target(30), false},
		{"target too high", target(130), false},
		{"target off step", target(45), false},
		{"letter outside the pool", func(s *Settings) { s.Letters[RuleSkip] = 'ی' }, false},
		{"two rules on a letter", func(s *Settings) { s.Letters[RuleSkip] = qaf }, false},
		{"unknown rule", func(s *Settings) { s.Letters["swap"] = 'ب' }, false},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			s := DefaultSettings()
			c.edit(&s)
			err := s.Validate()
			if c.ok && err != nil {
				t.Fatalf("want valid, got %v", err)
			}
			if !c.ok && !errors.Is(err, ErrInvalidSettings) {
				t.Fatalf("want ErrInvalidSettings, got %v", err)
			}
		})
	}
}

func TestNewGameRefuses(t *testing.T) {
	bad := DefaultSettings()
	bad.Seats = 9
	clock := &fakeClock{}

	if _, _, err := NewGame(bad, ids[:3], clock.now, keepOrder{}); !errors.Is(err, ErrInvalidSettings) {
		t.Fatalf("bad settings: %v", err)
	}
	cases := map[string][]string{
		"too few":             {"a", "b"},
		"more than the seats": {"a", "b", "c", "d", "e"},
		"twice the same":      {"a", "b", "a"},
		"empty id":            {"a", "b", ""},
	}
	for name, players := range cases {
		if _, _, err := NewGame(DefaultSettings(), players, clock.now, keepOrder{}); !errors.Is(err, ErrPlayers) {
			t.Errorf("%s: %v", name, err)
		}
	}
}

func TestNewGameSeatsAndFirstTurn(t *testing.T) {
	clock := &fakeClock{t: time.Unix(1000, 0)}
	joined := []string{"a", "b", "c"}
	g, events, err := NewGame(DefaultSettings(), joined, clock.now, reverseOrder{})
	if err != nil {
		t.Fatal(err)
	}
	for i, p := range g.Players() {
		if p.ID != []string{"c", "b", "a"}[i] || p.Seat != i || p.Count != 60 || p.Out != "" {
			t.Fatalf("seat %d: %+v", i, p)
		}
	}
	if !slices.Equal(joined, []string{"a", "b", "c"}) {
		t.Fatal("the caller's slice was shuffled")
	}
	if len(events) != 1 || events[0].Type != EventTurn || events[0].PlayerID != "c" ||
		events[0].Duration != 12*time.Second || events[0].Round != 1 ||
		events[0].NextLetter != 0 || !events[0].Clockwise {
		t.Fatalf("first turn: %+v", events)
	}
	if g.Pot() != 60 || !g.Deadline().Equal(clock.t.Add(12*time.Second)) || g.Standings() != nil {
		t.Fatalf("pot %d, deadline %v", g.Pot(), g.Deadline())
	}
}

// ── Turns, rounds and the timer ───────────────────────────────────────────

func TestTurnsGoClockwise(t *testing.T) {
	tb := newTable(t, 4)
	for _, id := range []string{"a", "b", "c", "d", "a"} {
		tb.turnOf(id)
		tb.play(plain, 5)
	}
}

func TestTimerDropsEachRoundToTheFloor(t *testing.T) {
	const s, ms = time.Second, time.Millisecond
	cases := []struct {
		name                string
		turn, drop, floor   int
		wantDurationByRound []time.Duration
	}{
		{"one second", 12, 1000, 5, []time.Duration{12 * s, 11 * s, 10 * s, 9 * s, 8 * s, 7 * s, 6 * s, 5 * s, 5 * s}},
		{"floor inside a step", 12, 2000, 5, []time.Duration{12 * s, 10 * s, 8 * s, 6 * s, 5 * s, 5 * s}},
		{"half seconds", 8, 500, 7, []time.Duration{8 * s, 7500 * ms, 7 * s, 7 * s}},
		{"no drop", 12, 0, 5, []time.Duration{12 * s, 12 * s, 12 * s}},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			tb := newTable(t, 3, elimination, func(st *Settings) {
				st.TurnSec, st.DropMs, st.FloorSec = c.turn, c.drop, c.floor
			})
			for round, want := range c.wantDurationByRound {
				for turn := 0; turn < 3; turn++ {
					if tb.g.Round() != round+1 {
						t.Fatalf("round %d, want %d", tb.g.Round(), round+1)
					}
					if got := tb.g.Deadline().Sub(tb.clock.t); got != want {
						t.Fatalf("round %d: %v, want %v", round+1, got, want)
					}
					tb.play(plain, 5)
				}
			}
		})
	}
}

func TestRoundIsAsLongAsThePlayersStillIn(t *testing.T) {
	tb := newTable(t, 4, elimination)
	tb.play(plain, 5) // a
	tb.timeout()      // b is out
	tb.play(plain, 5) // c
	tb.play(plain, 5) // d: fourth turn
	if tb.g.Round() != 2 {
		t.Fatalf("round %d, want 2", tb.g.Round())
	}
	tb.play(plain, 5) // a
	tb.play(plain, 5) // c
	if tb.g.Round() != 2 {
		t.Fatalf("round ended early")
	}
	tb.play(plain, 5) // d: third turn of three
	if tb.g.Round() != 3 {
		t.Fatalf("round %d, want 3", tb.g.Round())
	}
}

func TestLeavingMidRoundKeepsTheRoundLength(t *testing.T) {
	tb := newTable(t, 4)
	tb.play(plain, 5) // a
	tb.g.Leave("d")
	tb.play(plain, 5) // b
	tb.play(plain, 5) // c
	if tb.g.Round() != 1 {
		t.Fatalf("round %d, want still 1", tb.g.Round())
	}
	tb.play(plain, 5) // a: fourth turn
	if tb.g.Round() != 2 {
		t.Fatalf("round %d, want 2", tb.g.Round())
	}
	tb.play(plain, 5)
	tb.play(plain, 5)
	tb.play(plain, 5)
	if tb.g.Round() != 3 {
		t.Fatalf("round %d, want 3 after three more turns", tb.g.Round())
	}
}

func TestTheLeaversTurnCounts(t *testing.T) {
	tb := newTable(t, 4)
	tb.g.Leave("a")
	tb.play(plain, 5)
	tb.play(plain, 5)
	tb.play(plain, 5)
	if tb.g.Round() != 2 {
		t.Fatalf("round %d, want 2", tb.g.Round())
	}
}

// ── Words ─────────────────────────────────────────────────────────────────

func TestRejectedWordCostsNothing(t *testing.T) {
	tb := newTable(t, 3)
	used := makeWord(plain, plain, 5)
	if _, err := tb.g.Submit("a", used); err != nil {
		t.Fatal(err)
	}
	deadline := tb.g.Deadline()

	cases := []struct{ word, reason string }{
		{makeWord('ر', plain, 5), "wrong_letter"},
		{used, "already_used"},
		{"نظظظظظ", "not_in_dictionary"},
		{"ن", "too_short"},
		{"نab", "invalid_characters"},
	}
	for _, c := range cases {
		tb.clock.t = tb.clock.t.Add(time.Second)
		events, err := tb.g.Submit("b", c.word)
		if err != nil {
			t.Fatalf("%s: %v", c.reason, err)
		}
		if len(events) != 1 || events[0].Type != EventWordRejected ||
			events[0].PlayerID != "b" || events[0].Reason != c.reason {
			t.Fatalf("%s: %+v", c.reason, events)
		}
		tb.turnOf("b")
		if !tb.g.Deadline().Equal(deadline) || tb.player("b").Count != 60 || len(tb.g.Chain()) != 1 {
			t.Fatalf("%s changed the game", c.reason)
		}
	}
	tb.play(plain, 5)
	tb.turnOf("c")
}

func TestSubmitTrimsSpaces(t *testing.T) {
	tb := newTable(t, 3)
	w := tb.word(plain, 5)
	if _, err := tb.g.Submit("a", "  "+w+" "); err != nil {
		t.Fatal(err)
	}
	chain := tb.g.Chain()
	if len(chain) != 1 || chain[0] != (ChainWord{PlayerID: "a", Word: w}) {
		t.Fatalf("chain: %+v", chain)
	}
}

func TestActionGuards(t *testing.T) {
	tb := newTable(t, 3)
	w := tb.word(plain, 5)
	if _, err := tb.g.Submit("b", w); !errors.Is(err, ErrNotYourTurn) {
		t.Fatalf("out of turn: %v", err)
	}
	if _, err := tb.g.Choose("a", "b"); !errors.Is(err, ErrNotChoosing) {
		t.Fatalf("choose without a window: %v", err)
	}

	tb.clock.t = tb.g.Deadline().Add(-time.Nanosecond)
	if events := tb.g.Expire(); events != nil {
		t.Fatalf("expired early: %+v", events)
	}
	tb.clock.t = tb.g.Deadline()
	if _, err := tb.g.Submit("a", w); !errors.Is(err, ErrTimeUp) {
		t.Fatalf("late word: %v", err)
	}

	tb.g.Leave("b")
	tb.g.Leave("c")
	if _, err := tb.g.Submit("a", w); !errors.Is(err, ErrGameOver) {
		t.Fatalf("after the game: %v", err)
	}
	if _, err := tb.g.Choose("a", "b"); !errors.Is(err, ErrGameOver) {
		t.Fatalf("choose after the game: %v", err)
	}
	if tb.g.Current() != "" || !tb.g.Deadline().IsZero() || tb.g.Expire() != nil {
		t.Fatal("a finished game still runs")
	}
}

// ── Letter rules ──────────────────────────────────────────────────────────

func TestLetterRules(t *testing.T) {
	plus := []func(*Settings){withPlus}
	cases := []struct {
		name      string
		players   int
		gone      []string // leave before the word
		edits     []func(*Settings)
		last      rune
		next      string
		fired     Rule // "" = no rule_fired
		target    string
		clockwise bool
	}{
		{"no rule letter", 4, nil, nil, plain, "b", "", "", true},
		{"reverse", 4, nil, nil, qaf, "d", RuleReverse, "d", false},
		{"reverse with two left", 3, []string{"c"}, nil, qaf, "b", "", "", true},
		{"skip", 4, nil, nil, shin, "c", RuleSkip, "b", true},
		{"skip with two left goes again", 3, []string{"c"}, nil, shin, "a", RuleSkip, "b", true},
		{"choose with two left", 3, []string{"c"}, nil, kaf, "b", "", "", true},
		{"plus switched off", 4, nil, nil, feh, "b", "", "", true},
		{"plus", 4, nil, plus, feh, "b", RulePlus, "b", true},
		{"plus with two left", 3, []string{"c"}, plus, feh, "b", RulePlus, "b", true},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			tb := newTable(t, c.players, c.edits...)
			for _, id := range c.gone {
				tb.g.Leave(id)
			}
			events := tb.play(c.last, 5)

			tb.turnOf(c.next)
			if tb.g.Choosing() {
				t.Fatal("a choose window opened")
			}
			if tb.g.NextLetter() != c.last {
				t.Fatalf("next letter %c, want %c", tb.g.NextLetter(), c.last)
			}
			if tb.g.Clockwise() != c.clockwise {
				t.Fatalf("clockwise = %v", tb.g.Clockwise())
			}
			e, ok := eventOf(events, EventRuleFired)
			if ok != (c.fired != "") {
				t.Fatalf("rule_fired = %v: %+v", ok, events)
			}
			if ok && (e.Rule != c.fired || e.PlayerID != "a" || e.TargetID != c.target || e.Clockwise != c.clockwise) {
				t.Fatalf("rule_fired: %+v", e)
			}
		})
	}
}

func TestReverseHoldsUntilReversedAgain(t *testing.T) {
	tb := newTable(t, 4)
	tb.play(qaf, 5) // a
	tb.turnOf("d")
	tb.play(plain, 5)
	tb.turnOf("c")
	tb.play(qaf, 5)
	tb.turnOf("d")
	tb.play(plain, 5)
	tb.turnOf("a")
}

func TestSkipPassesOverPlayersWhoAreOut(t *testing.T) {
	tb := newTable(t, 4, elimination)
	tb.play(plain, 5) // a
	tb.timeout()      // b is out
	tb.play(plain, 5) // c
	tb.play(plain, 5) // d
	events := tb.play(shin, 5)
	tb.turnOf("d")
	if e, _ := eventOf(events, EventRuleFired); e.TargetID != "c" {
		t.Fatalf("skipped %q, want c", e.TargetID)
	}
}

func TestPlusAddsToTheNextNumberInARace(t *testing.T) {
	tb := newTable(t, 3, withPlus)
	events := tb.play(feh, 5)
	e, ok := eventOf(events, EventRuleFired)
	if !ok || e.Penalty != 5 || e.Count != 65 || e.MinLetters != 0 {
		t.Fatalf("rule_fired: %+v", e)
	}
	if tb.player("b").Count != 65 || tb.g.MinLetters() != 0 {
		t.Fatalf("b = %d, min %d", tb.player("b").Count, tb.g.MinLetters())
	}
}

func TestPlusDemandsALongerWordInElimination(t *testing.T) {
	tb := newTable(t, 4, elimination, withPlus)
	events := tb.play(feh, 5)
	if e, _ := eventOf(events, EventRuleFired); e.MinLetters != 5 || e.Penalty != 0 {
		t.Fatalf("rule_fired: %+v", e)
	}
	if e, _ := eventOf(events, EventTurn); e.PlayerID != "b" || e.MinLetters != 5 {
		t.Fatalf("turn: %+v", e)
	}

	short := tb.word(plain, 4)
	events, err := tb.g.Submit("b", short)
	if err != nil || len(events) != 1 || events[0].Reason != ReasonTooShortRule {
		t.Fatalf("4 letters: %+v %v", events, err)
	}
	tb.turnOf("b")

	tb.play(plain, 5)
	if tb.g.MinLetters() != 0 {
		t.Fatal("the demand outlived its turn")
	}
	tb.play(plain, 3) // c
}

func TestPlusDemandDiesWithItsPlayer(t *testing.T) {
	tb := newTable(t, 4, elimination, withPlus)
	tb.play(feh, 5)
	tb.timeout() // b is out
	tb.turnOf("c")
	if tb.g.MinLetters() != 0 {
		t.Fatalf("min letters %d", tb.g.MinLetters())
	}
	tb.play(plain, 3)
}

// ── «انتخاب» ──────────────────────────────────────────────────────────────

// choosing is a game where a has just opened the choose window.
func choosing(t *testing.T, players int) *table {
	t.Helper()
	tb := newTable(t, players)
	tb.play(kaf, 5)
	if !tb.g.Choosing() {
		t.Fatal("no choose window")
	}
	return tb
}

func TestChooseWindow(t *testing.T) {
	tb := newTable(t, 4)
	events := tb.play(kaf, 5)
	tb.turnOf("a")
	e, ok := eventOf(events, EventChooseWindow)
	if !ok || e.PlayerID != "a" || e.Duration != 5*time.Second {
		t.Fatalf("choose_window: %+v", events)
	}
	if _, turned := eventOf(events, EventTurn); turned {
		t.Fatal("the turn passed before the pick")
	}
	if got := tb.g.Deadline().Sub(tb.clock.t); got != 5*time.Second {
		t.Fatalf("window %v", got)
	}
}

func TestChoosePlaysOnFromThePick(t *testing.T) {
	tb := choosing(t, 4)
	events, err := tb.g.Choose("a", "d")
	if err != nil {
		t.Fatal(err)
	}
	if e, ok := eventOf(events, EventRuleFired); !ok || e.Rule != RuleChoose || e.TargetID != "d" {
		t.Fatalf("rule_fired: %+v", events)
	}
	tb.turnOf("d")
	tb.play(plain, 5)
	tb.turnOf("a")
}

func TestChooseKeepsTheDirection(t *testing.T) {
	tb := newTable(t, 4)
	tb.play(qaf, 5) // a, now anticlockwise
	tb.play(kaf, 5) // d
	if _, err := tb.g.Choose("d", "b"); err != nil {
		t.Fatal(err)
	}
	tb.play(plain, 5)
	tb.turnOf("a")
}

func TestNoPickGoesToTheNormalNext(t *testing.T) {
	tb := choosing(t, 4)
	events := tb.timeout()
	tb.turnOf("b")
	if _, ok := eventOf(events, EventRuleFired); ok {
		t.Fatal("rule_fired without a pick")
	}
	if tb.player("a").Count != 55 {
		t.Fatal("a lapsed pick is not a timeout")
	}
}

func TestChooseCountsAsOneTurn(t *testing.T) {
	tb := choosing(t, 3)
	if _, err := tb.g.Choose("a", "c"); err != nil {
		t.Fatal(err)
	}
	tb.play(plain, 5)
	if tb.g.Round() != 1 {
		t.Fatal("round ended after two turns")
	}
	tb.play(plain, 5)
	if tb.g.Round() != 2 {
		t.Fatalf("round %d, want 2", tb.g.Round())
	}
}

func TestChooseRefuses(t *testing.T) {
	tb := newTable(t, 4)
	tb.g.Leave("d")
	tb.play(kaf, 5)

	if _, err := tb.g.Submit("a", tb.word(plain, 5)); !errors.Is(err, ErrChoosing) {
		t.Fatalf("word during the window: %v", err)
	}
	if _, err := tb.g.Choose("b", "c"); !errors.Is(err, ErrNotYourTurn) {
		t.Fatalf("someone else picking: %v", err)
	}
	for name, id := range map[string]string{"self": "a", "stranger": "x", "out": "d"} {
		if _, err := tb.g.Choose("a", id); !errors.Is(err, ErrInvalidChoice) {
			t.Errorf("%s: %v", name, err)
		}
	}
	tb.clock.t = tb.g.Deadline()
	if _, err := tb.g.Choose("a", "b"); !errors.Is(err, ErrTimeUp) {
		t.Fatalf("late pick: %v", err)
	}
}

func TestLeavingDuringTheWindow(t *testing.T) {
	cases := []struct {
		name      string
		players   int
		leaver    string
		stillOpen bool
		turn      string
	}{
		{"the chooser", 4, "a", false, "b"},
		{"another, three still in", 4, "d", true, "a"},
		{"another, two left", 3, "b", false, "c"},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			tb := choosing(t, c.players)
			tb.g.Leave(c.leaver)
			if tb.g.Choosing() != c.stillOpen {
				t.Fatalf("choosing = %v", tb.g.Choosing())
			}
			tb.turnOf(c.turn)
		})
	}
}

// ── Race ──────────────────────────────────────────────────────────────────

func TestRaceSubtractsLettersNotHalfSpaces(t *testing.T) {
	tb := newTable(t, 3)
	w := "اب‌بن"
	engine.ApplyOverrides([]engine.Override{{Word: w, Present: true}})
	events, err := tb.g.Submit("a", w)
	if err != nil {
		t.Fatal(err)
	}
	e, ok := eventOf(events, EventWordAccepted)
	if !ok || e.Letters != 4 || e.Count != 56 || tb.player("a").Count != 56 {
		t.Fatalf("word_accepted: %+v", events)
	}
}

func TestRaceIsWonAtZero(t *testing.T) {
	tb := newTable(t, 3, target(40))
	for i := 0; i < 3; i++ {
		tb.play(plain, 10) // a
		tb.play(plain, 8)  // b
		tb.play(plain, 6)  // c
	}
	events := tb.play(shin, 10) // a: the rule must not fire

	e, ok := eventOf(events, EventGameOver)
	if !ok || e.PlayerID != "a" || len(e.Places) != 3 {
		t.Fatalf("game_over: %+v", events)
	}
	if _, fired := eventOf(events, EventRuleFired); fired {
		t.Fatal("a rule fired on the winning word")
	}
	if _, turned := eventOf(events, EventTurn); turned {
		t.Fatal("a turn after the game")
	}
	if tb.player("a").Count != 0 {
		t.Fatalf("winner's number %d", tb.player("a").Count)
	}
	tb.results(result{"a", 1, 42}, result{"b", 2, 18}, result{"c", 3, 0})
}

func TestRaceTieForSecond(t *testing.T) {
	cases := []struct {
		name    string
		players int
		fee     int
		want    []result
	}{
		{"remainder to the lower seat", 3, 50, []result{{"a", 1, 105}, {"b", 2, 23}, {"c", 2, 22}}},
		{"the place after a tie", 4, 20, []result{{"a", 1, 56}, {"b", 2, 12}, {"c", 2, 12}, {"d", 4, 0}}},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			tb := newTable(t, c.players, target(40), fee(c.fee))
			lengths := map[string]int{"a": 10, "b": 5, "c": 5, "d": 4}
			for turns := 0; !tb.g.Over() && turns < 20; turns++ {
				tb.play(plain, lengths[tb.g.Current()])
			}
			tb.results(c.want...)
		})
	}
}

func TestRaceTimeoutAddsThePenalty(t *testing.T) {
	tb := newTable(t, 3)
	events := tb.timeout()
	e, ok := eventOf(events, EventTimeout)
	if !ok || e.PlayerID != "a" || e.Penalty != 5 || e.Count != 65 {
		t.Fatalf("timeout: %+v", events)
	}
	if _, out := eventOf(events, EventPlayerOut); out {
		t.Fatal("one timeout removed a player")
	}
	tb.turnOf("b")
	if tb.player("a").Count != 65 || tb.g.NextLetter() != 0 {
		t.Fatalf("a = %d", tb.player("a").Count)
	}
}

func TestThreeSilentTurnsInARowRemove(t *testing.T) {
	tb := newTable(t, 3)
	for i := 0; i < 2; i++ {
		tb.timeout() // a
		tb.play(plain, 5)
		tb.play(plain, 5)
	}
	events := tb.timeout()
	e, ok := eventOf(events, EventPlayerOut)
	if !ok || e.PlayerID != "a" || e.Reason != string(OutAFK) {
		t.Fatalf("player_out: %+v", events)
	}
	if tb.player("a").Out != OutAFK {
		t.Fatalf("a: %+v", tb.player("a"))
	}
	tb.turnOf("b")

	tb.g.Leave("b")
	tb.results(result{"c", 1, 60}, result{"a", 0, 0}, result{"b", 0, 0})
}

func TestAnySubmissionResetsTheAFKCount(t *testing.T) {
	cases := []struct {
		name string
		turn func(*table) // a's third turn
	}{
		{"an accepted word", func(tb *table) { tb.play(plain, 5) }},
		{"a rejected word, then the time runs out", func(tb *table) {
			if _, err := tb.g.Submit("a", "ن"); err != nil {
				tb.t.Fatal(err)
			}
			tb.timeout()
		}},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			tb := newTable(t, 3)
			others := func() {
				tb.play(plain, 4)
				tb.play(plain, 4)
			}
			silent := func() {
				tb.timeout()
				others()
			}
			silent()
			silent()
			c.turn(tb)
			others()
			silent()
			silent()
			if tb.player("a").Out != "" {
				t.Fatal("removed though the silent turns were not in a row")
			}
			tb.timeout()
			if tb.player("a").Out != OutAFK {
				t.Fatal("the third silent turn in a row must remove")
			}
		})
	}
}

func TestAFKRemovalCanEndTheGame(t *testing.T) {
	tb := newTable(t, 3)
	tb.g.Leave("b")
	for i := 0; i < 2; i++ {
		tb.timeout() // a
		tb.play(plain, 5)
	}
	events := tb.timeout()
	if _, ok := eventOf(events, EventGameOver); !ok {
		t.Fatalf("no game_over: %+v", events)
	}
	tb.results(result{"c", 1, 60}, result{"a", 0, 0}, result{"b", 0, 0})
}

// ── Elimination ───────────────────────────────────────────────────────────

func TestEliminationToTheLastPlayer(t *testing.T) {
	tb := newTable(t, 4, elimination)
	tb.play(plain, 5) // a

	events := tb.timeout() // b
	e, ok := eventOf(events, EventPlayerOut)
	if !ok || e.PlayerID != "b" || e.Reason != string(OutTimeout) {
		t.Fatalf("player_out: %+v", events)
	}
	if _, penalised := eventOf(events, EventTimeout); penalised {
		t.Fatal("elimination has no penalty")
	}
	tb.turnOf("c")
	if tb.g.NextLetter() != plain {
		t.Fatal("the chain must go on from the last word")
	}

	tb.play(plain, 5) // c
	tb.timeout()      // d
	tb.play(plain, 5) // a
	tb.turnOf("c")
	tb.timeout()

	tb.results(result{"a", 1, 56}, result{"c", 2, 24}, result{"d", 3, 0}, result{"b", 4, 0})
}

func TestEliminationPassesOnInTheCurrentDirection(t *testing.T) {
	tb := newTable(t, 4, elimination)
	tb.play(qaf, 5) // a
	tb.timeout()    // d
	tb.turnOf("c")
}

// ── Leaving ───────────────────────────────────────────────────────────────

func TestLeavingOnYourTurnPassesIt(t *testing.T) {
	tb := newTable(t, 3)
	tb.clock.t = tb.clock.t.Add(3 * time.Second)
	events := tb.g.Leave("a")
	if e, ok := eventOf(events, EventPlayerOut); !ok || e.Reason != string(OutLeft) {
		t.Fatalf("player_out: %+v", events)
	}
	tb.turnOf("b")
	if got := tb.g.Deadline().Sub(tb.clock.t); got != 12*time.Second {
		t.Fatalf("the next player got %v", got)
	}
}

func TestLeavingOutOfTurnKeepsTheClock(t *testing.T) {
	tb := newTable(t, 3)
	deadline := tb.g.Deadline()
	tb.clock.t = tb.clock.t.Add(3 * time.Second)
	events := tb.g.Leave("c")
	if len(events) != 1 || events[0].Type != EventPlayerOut {
		t.Fatalf("events: %+v", events)
	}
	tb.turnOf("a")
	if !tb.g.Deadline().Equal(deadline) {
		t.Fatal("deadline moved")
	}
}

func TestLeavingThatChangesNothing(t *testing.T) {
	tb := newTable(t, 4, elimination)
	tb.play(plain, 5)
	tb.timeout() // b is out
	if events := tb.g.Leave("b"); events != nil {
		t.Fatalf("an eliminated player leaving: %+v", events)
	}
	if events := tb.g.Leave("x"); events != nil {
		t.Fatalf("a stranger leaving: %+v", events)
	}
	if tb.player("b").Out != OutTimeout {
		t.Fatalf("b: %+v", tb.player("b"))
	}
}

func TestLastPlayerLeftWinsAtOnce(t *testing.T) {
	tb := newTable(t, 3)
	tb.g.Leave("b")
	events := tb.g.Leave("c")
	if e, ok := eventOf(events, EventGameOver); !ok || e.PlayerID != "a" {
		t.Fatalf("game_over: %+v", events)
	}
	if events := tb.g.Leave("a"); events != nil {
		t.Fatalf("leaving a finished game: %+v", events)
	}
}

// ── The pot ───────────────────────────────────────────────────────────────

func TestSecondPrizeNeverGoesToALeaver(t *testing.T) {
	t.Run("elimination, the last to go left", func(t *testing.T) {
		tb := newTable(t, 3, elimination)
		tb.play(plain, 5) // a
		tb.timeout()      // b
		tb.g.Leave("c")
		tb.results(result{"a", 1, 42}, result{"b", 2, 18}, result{"c", 3, 0})
	})
	t.Run("elimination, leavers rank below whoever timed out", func(t *testing.T) {
		tb := newTable(t, 4, elimination)
		tb.g.Leave("b")
		tb.play(plain, 5) // a
		tb.timeout()      // c
		tb.g.Leave("d")
		tb.results(result{"a", 1, 56}, result{"c", 2, 24}, result{"d", 3, 0}, result{"b", 4, 0})
	})
	t.Run("elimination, everyone else left", func(t *testing.T) {
		tb := newTable(t, 3, elimination)
		tb.g.Leave("b")
		tb.g.Leave("c")
		tb.results(result{"a", 1, 60}, result{"c", 2, 0}, result{"b", 3, 0})
	})
	t.Run("race, everyone else left", func(t *testing.T) {
		tb := newTable(t, 3)
		tb.g.Leave("b")
		tb.g.Leave("c")
		tb.results(result{"a", 1, 60}, result{"b", 0, 0}, result{"c", 0, 0})
	})
	t.Run("race, the player who was closest left", func(t *testing.T) {
		tb := newTable(t, 3, target(40))
		tb.play(plain, 5)  // a
		tb.play(plain, 10) // b
		tb.play(plain, 6)  // c
		tb.g.Leave("b")
		for turns := 0; !tb.g.Over() && turns < 20; turns++ {
			if tb.g.Current() == "a" {
				tb.play(plain, 10)
			} else {
				tb.play(plain, 6)
			}
		}
		tb.results(result{"a", 1, 42}, result{"c", 2, 18}, result{"b", 0, 0})
	})
	t.Run("free room", func(t *testing.T) {
		tb := newTable(t, 3, elimination, fee(0))
		tb.timeout()
		tb.timeout()
		tb.results(result{"c", 1, 0}, result{"b", 2, 0}, result{"a", 3, 0})
	})
}

func TestSplitPot(t *testing.T) {
	cases := []struct {
		pot, seconds, first int
		shares              []int
	}{
		{60, 1, 42, []int{18}},
		{600, 1, 420, []int{180}},
		{25, 1, 17, []int{8}}, // 1st rounds down, 2nd gets the rest
		{60, 0, 60, nil},      // no eligible 2nd
		{150, 2, 105, []int{23, 22}},
		{120, 5, 84, []int{8, 7, 7, 7, 7}},
		{0, 1, 0, []int{0}},
	}
	for _, c := range cases {
		first, shares := SplitPot(c.pot, c.seconds)
		if first != c.first || !slices.Equal(shares, c.shares) {
			t.Errorf("SplitPot(%d, %d) = %d %v, want %d %v", c.pot, c.seconds, first, shares, c.first, c.shares)
		}
	}
	if config.PartyPrizeSplit[0]+config.PartyPrizeSplit[1] != 100 {
		t.Errorf("prize split does not add up: %v", config.PartyPrizeSplit)
	}
}
