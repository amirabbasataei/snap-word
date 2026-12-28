package party

// Bots in the free seats: the rules' side (prizes, when the game ends) and the
// live room's, over the harness of room_test.go.

import (
	"context"
	"maps"
	"math/rand/v2"
	"slices"
	"testing"
	"time"

	"wordchain/backend/internal/config"
	"wordchain/backend/internal/engine"
)

// ── Rules ─────────────────────────────────────────────────────────────────

// botTable is newTable with the named players being bots.
func botTable(t *testing.T, n int, bots []string, edits ...func(*Settings)) *table {
	t.Helper()
	tb := newTable(t, n, edits...)
	g, _, err := NewGame(tb.g.Settings(), ids[:n], tb.clock.now, keepOrder{}, bots...)
	if err != nil {
		t.Fatalf("NewGame: %v", err)
	}
	tb.g = g
	return tb
}

func payouts(places []Standing) map[string]int {
	out := map[string]int{}
	for _, p := range places {
		if p.Payout != 0 {
			out[p.PlayerID] = p.Payout
		}
	}
	return out
}

func order(places []Standing) (out []string) {
	for _, p := range places {
		out = append(out, p.PlayerID)
	}
	return out
}

func TestPartyBotsNeverTouchThePot(t *testing.T) {
	// a, b and d are people: 3 × 50. The bot c wins, a goes out first.
	tb := botTable(t, 4, []string{"c"}, elimination, fee(50))
	if tb.g.Pot() != 150 {
		t.Fatalf("pot = %d", tb.g.Pot())
	}
	tb.timeout()                        // a
	tb.timeout()                        // b
	tb.play(plain, 4)                   // c
	places := tb.timeout()              // d: only the bot is left
	got := places[len(places)-1].Places // game_over
	if !slices.Equal(order(got), []string{"c", "d", "b", "a"}) {
		t.Fatalf("places: %+v", got)
	}
	if p := payouts(got); !maps.Equal(p, map[string]int{"d": 105, "b": 45}) {
		t.Fatalf("payouts: %v", p)
	}
}

func TestPartyABotWinsTheRaceAndPeopleSplitTheirPot(t *testing.T) {
	tb := botTable(t, 4, []string{"b"}, fee(20), target(40))
	tb.g.players[1].Count = 3
	tb.play(plain, 4) // a: 36
	events := tb.play(plain, 4)
	got := events[len(events)-1].Places
	// c and d tie behind a.
	if !slices.Equal(order(got), []string{"b", "a", "c", "d"}) {
		t.Fatalf("places: %+v", got)
	}
	if p := payouts(got); !maps.Equal(p, map[string]int{"a": 42, "c": 9, "d": 9}) {
		t.Fatalf("payouts: %v", p)
	}
}

func TestPartyPeopleTiedForBestShareThePot(t *testing.T) {
	tb := botTable(t, 4, []string{"a"}, fee(20), target(40))
	tb.g.players[0].Count = 3
	events := tb.play(plain, 4)
	if p := payouts(events[len(events)-1].Places); !maps.Equal(p, map[string]int{"b": 20, "c": 20, "d": 20}) {
		t.Fatalf("payouts: %v", p)
	}
}

func TestPartyAloneWithBotsIsFree(t *testing.T) {
	tb := botTable(t, 3, []string{"b", "c"}, elimination, fee(100))
	if tb.g.Fee() != 0 || tb.g.Pot() != 0 {
		t.Fatalf("fee %d, pot %d", tb.g.Fee(), tb.g.Pot())
	}
	events := tb.timeout() // the only person is out: nobody watches bots finish
	last := events[len(events)-1]
	if last.Type != EventGameOver || !slices.Equal(order(last.Places), []string{"b", "c", "a"}) || len(payouts(last.Places)) != 0 {
		t.Fatalf("game over: %+v", last)
	}
}

func TestPartyWhenEveryPersonLeavesABotWinsAndNobodyIsPaid(t *testing.T) {
	tb := botTable(t, 4, []string{"c", "d"}, fee(20))
	tb.g.players[3].Count = 10
	tb.g.Leave("a")
	events := tb.g.Leave("b")
	last := events[len(events)-1]
	if last.Type != EventGameOver || last.PlayerID != "d" || len(payouts(last.Places)) != 0 {
		t.Fatalf("game over: %+v", last)
	}
}

func TestPartyABotIsNeverAFK(t *testing.T) {
	tb := botTable(t, 3, []string{"b"}, target(40))
	for range config.PartyAFKTurns + 1 {
		tb.play(plain, 3) // a
		tb.timeout()      // b
		tb.play(plain, 3) // c
	}
	if out := tb.g.Players()[1].Out; out != "" {
		t.Fatalf("the bot is out: %s", out)
	}
}

func TestPartyAGameNeedsAPerson(t *testing.T) {
	_, _, err := NewGame(DefaultSettings(), ids[:3], time.Now, keepOrder{}, ids[:3]...)
	if err != ErrPlayers {
		t.Fatalf("err = %v", err)
	}
}

// ── Words ─────────────────────────────────────────────────────────────────

func TestPartyBotWordsFollowTheRules(t *testing.T) {
	for name, level := range config.PartyBotLevels {
		for _, letter := range config.PartyRuleLetters {
			w := botWord(letter, config.PartyPlusMinLetters, map[string]bool{}, level)
			if err := engine.ValidateMove(string(letter), w, nil); err != nil || engine.LetterCount(w) < config.PartyPlusMinLetters {
				t.Fatalf("%s on %c: %q (%v)", name, letter, w, err)
			}
		}
	}
	// With nothing of its usual length left, a level makes do with less.
	used := map[string]bool{}
	level := config.PartyBotLevels["hard"]
	for {
		w := engine.SelectAIWord('ژ', used, level.MinWordLength, 0, false)
		if w == "" {
			break
		}
		used[w] = true
	}
	if w := botWord('ژ', 0, maps.Clone(used), level); w == "" || used[w] {
		t.Fatalf("no short word: %q", w)
	}
	if w := botWord('ژ', 50, used, level); w != "" {
		t.Fatalf("an impossible demand was met by %q", w)
	}
}

func TestPartyBotLevelsAreOffered(t *testing.T) {
	if len(config.PartyBotLevelNames) != len(config.PartyBotLevels) {
		t.Fatal("a level is not offered")
	}
	for _, name := range config.PartyBotLevelNames {
		l, ok := config.PartyBotLevels[name]
		if !ok || l.ShortestOf < 1 || l.MinDelayMs >= l.MaxDelayMs || l.MaxDelayMs >= config.PartyTurnSecMin*1000 {
			t.Fatalf("%s: %+v", name, l)
		}
	}
}

// ── The live room ─────────────────────────────────────────────────────────

func (l *live) fill(level string) *roomState {
	l.t.Helper()
	l.send("a", `{"type":"add_bots","level":"`+level+`"}`)
	return l.state("a", func(s *roomState) bool { return len(s.Players) == s.Settings.Seats })
}

func botsOf(s *roomState) (out []string) {
	for _, p := range s.Players {
		if p.Bot != "" {
			out = append(out, p.PlayerID)
		}
	}
	return out
}

func TestPartyTheHostFillsTheRoomWithBots(t *testing.T) {
	l := newLive(t)
	l.table(2, seats(4))
	l.send("b", `{"type":"add_bots","level":"easy"}`)
	if m := l.peers["b"].next("error"); m.Code != "not_room_host" {
		t.Fatalf("error: %+v", m)
	}
	l.send("a", `{"type":"add_bots","level":"genius"}`)

	s := l.fill("easy")
	if !slices.Equal(botsOf(s), []string{"bot:1", "bot:2"}) || s.Pot != 40 || s.StartInMs != 0 {
		t.Fatalf("filled: %+v", s)
	}
	if b := s.Players[2]; b.Username != "ربات ۱" || b.Bot != "easy" || !b.Connected {
		t.Fatalf("bot seat: %+v", b)
	}
	// A room full of bots waits for the host, and is still open to people.
	l.clock.Advance(time.Minute)
	if l.room.Status() != StatusWaiting {
		t.Fatal("it started by itself")
	}
	list := l.hub.PublicRooms()
	if len(list) != 1 || list[0].Taken != 2 || list[0].Bots != 2 {
		t.Fatalf("list: %+v", list)
	}

	l.send("a", `{"type":"remove_bot","player_id":"bot:1"}`)
	l.state("a", func(s *roomState) bool { return slices.Equal(botsOf(s), []string{"bot:2"}) })
	l.send("a", `{"type":"remove_bot","player_id":"b"}`) // not a bot
	l.sync("a")
	if !inRoom(l.hub, "b") {
		t.Fatal("a person was removed")
	}
	if s := l.fill("hard"); !slices.Equal(botsOf(s), []string{"bot:2", "bot:1"}) || s.Players[3].Bot != "hard" {
		t.Fatalf("filled again: %+v", s.Players)
	}
}

func TestPartyPeopleTakeTheSeatsOfBots(t *testing.T) {
	l := newLive(t)
	l.table(1, seats(3))
	l.fill("medium")
	ctx := context.Background()
	for i, id := range []string{"b", "c"} {
		if _, err := l.hub.QuickJoin(ctx, id, 100); err != nil {
			t.Fatalf("%s: %v", id, err)
		}
		l.dial(id)
		l.state("a", func(s *roomState) bool { return len(botsOf(s)) == 1-i && len(s.Players) == 3 })
	}
	if _, err := l.hub.Join(ctx, l.room.ID(), "d"); err != ErrRoomFull {
		t.Fatalf("d: %v", err)
	}
	l.clock.Advance(config.PartyStartCountdownSec * time.Second) // only people now
	l.all("game_start")
}

func TestPartyAGameWithBots(t *testing.T) {
	l := newLive(t)
	l.table(2, seats(4), fee(50), elimination)
	l.fill("easy")
	l.send("a", `{"type":"start"}`)
	gs := l.all("game_start").State
	if len(botsOf(gs)) != 2 || gs.Pot != 100 {
		t.Fatalf("game_start: %+v", gs)
	}
	starts, _ := l.ledger.records()
	if s := starts[0]; s.Fee != 50 || !slices.Equal(s.Players, []SeatedPlayer{{"a", 0}, {"b", 1}}) ||
		!slices.Equal(s.Bots, []SeatedBot{{"bot:1", "ربات ۱", "easy", 2}, {"bot:2", "ربات ۲", "easy", 3}}) {
		t.Fatalf("start: %+v", s)
	}
	if l.playing.on("bot:1") || !l.playing.on("a") {
		t.Fatal("presence of a bot")
	}

	l.turn("a")
	l.play("a", plain, 4)
	l.turn("b")
	l.play("b", plain, 4)
	l.turn("bot:1")
	l.clock.Advance(5 * time.Second) // easy, at a roll of 0.5
	if m := l.all("word_accepted"); m.PlayerID != "bot:1" || engine.ValidateMove("ن", m.Word, nil) != nil {
		t.Fatalf("the bot's word: %+v", m)
	}

	// From here on the bots find nothing.
	l.dice.Store(0)
	l.waitFor("game over", func() bool {
		l.clock.Advance(time.Second)
		return l.room.Status() == StatusFinished
	})
	over := l.all("game_over")
	paid := 0
	for _, p := range over.Places {
		if p.Payout > 0 && p.PlayerID != "a" && p.PlayerID != "b" {
			t.Fatalf("a bot was paid: %+v", over.Places)
		}
		paid += p.Payout
	}
	_, finishes := l.ledger.records()
	if paid != 100 || len(finishes) != 1 || len(finishes[0].Players) != 2 || len(finishes[0].Bots) != 2 {
		t.Fatalf("paid %d, %+v", paid, finishes)
	}
	l.waitFor("streaks", func() bool { return slices.Equal(l.streak.sorted(), []string{"a", "b"}) })
	if len(l.misses.all()) != 0 {
		t.Fatalf("misses: %v", l.misses.all())
	}
}

func TestPartyABotPicksWhoGoesNext(t *testing.T) {
	l := newLive(t)
	l.table(1, seats(3), target(60))
	l.fill("hard")
	l.send("a", `{"type":"start"}`)
	l.all("game_start")
	l.turn("a")
	l.play("a", plain, 4) // a has the least to go
	l.turn("bot:1")
	// The bot's own word cannot be chosen by a test, so it is played for it.
	w := l.word(kaf, 3)
	l.room.mu.Lock()
	l.room.play(l.room.game.Submit("bot:1", w))
	l.room.mu.Unlock()
	if m := l.all("choose_window"); m.PlayerID != "bot:1" {
		t.Fatalf("choose_window: %+v", m)
	}
	l.clock.Advance(2 * time.Second)
	if m := l.all("rule_fired"); m.By != "bot:1" || m.Target != "bot:2" {
		t.Fatalf("rule_fired: %+v", m)
	}
}

func TestPartyBotsStayForTheRematch(t *testing.T) {
	l := newLive(t)
	l.table(2, seats(4), elimination)
	l.fill("medium")
	l.dice.Store(0)
	l.send("a", `{"type":"start"}`)
	l.all("game_start")
	l.waitFor("game over", func() bool {
		l.clock.Advance(time.Second)
		return l.room.Status() == StatusFinished
	})
	l.all("game_over")
	l.send("a", `{"type":"rematch"}`)
	l.state("a", func(s *roomState) bool {
		return s.Status == StatusWaiting && len(botsOf(s)) == 2 && len(s.Players) == 3
	})

	// A newcomer takes the free seat, so b's comes from a bot.
	if _, err := l.hub.Join(context.Background(), l.room.ID(), "c"); err != nil {
		t.Fatal(err)
	}
	l.send("b", `{"type":"rematch"}`)
	l.state("a", func(s *roomState) bool { return len(botsOf(s)) == 1 && len(s.Players) == 4 })
}

func TestPartyARoomOfBotsAloneCloses(t *testing.T) {
	l := newLive(t)
	l.table(1, seats(4))
	l.fill("easy")
	l.send("a", `{"type":"leave"}`)
	l.gone("a")
	l.waitFor("the room to go", func() bool { _, ok := l.hub.Room(l.room.ID()); return !ok })

	// The same in the middle of a game.
	l = newLive(t)
	l.table(1, seats(4))
	l.fill("easy")
	l.send("a", `{"type":"start"}`)
	l.all("game_start")
	l.send("a", `{"type":"leave"}`)
	l.gone("a")
	l.waitFor("the game to go", func() bool { _, ok := l.hub.Room(l.room.ID()); return !ok })
	l.clock.Advance(time.Minute) // no bot timer left to trip over
}

func TestPartyBotsComeBackAfterARestart(t *testing.T) {
	l := newLive(t)
	l.table(1, seats(3))
	store := &fakeStore{rooms: map[string][]byte{}}
	l.hub.deps.Store = store
	l.fill("hard")

	next := NewHub(l.hub.deps)
	if err := next.Restore(context.Background()); err != nil {
		t.Fatal(err)
	}
	r, ok := next.RoomOf("a")
	if !ok {
		t.Fatal("the room is gone")
	}
	r.mu.Lock()
	defer r.mu.Unlock()
	if s := r.snapshot(); len(botsOf(s)) != 2 || s.Players[1].Bot != "hard" || s.HostID != "a" {
		t.Fatalf("restored: %+v", s)
	}
	if _, claimed := next.members["bot:1"]; claimed {
		t.Fatal("a bot holds a membership")
	}
}

// TestPartyBotsPlayToTheEnd plays many games at each level against somebody who
// answers with a typical word, so the levels stay beatable and in order.
func TestPartyBotsPlayToTheEnd(t *testing.T) {
	modes := []Mode{ModeRace, ModeElimination}
	games := []int{30, 60} // an elimination game is shorter, and more of a lottery
	won := make([]int, len(modes)*len(config.PartyBotLevelNames))
	t.Run("games", func(t *testing.T) {
		for i := range won {
			m := i / len(config.PartyBotLevelNames)
			mode, name := modes[m], config.PartyBotLevelNames[i%len(config.PartyBotLevelNames)]
			t.Run(string(mode)+" "+name, func(t *testing.T) {
				t.Parallel()
				rng := rand.New(rand.NewPCG(1, uint64(i)))
				for range games[m] {
					if botGameWinner(t, mode, config.PartyBotLevels[name], rng) == "a" {
						won[i]++
					}
				}
			})
		}
	})
	for i, mode := range modes {
		of := won[i*len(config.PartyBotLevelNames):][:len(config.PartyBotLevelNames)]
		t.Logf("%s: the person won %v of %d", mode, of, games[i])
		if of[0] <= of[len(of)-1] {
			t.Errorf("%s: easy is no easier than hard: %v", mode, of)
		}
	}
}

// botGameWinner plays one game of «a», a person, against two bots.
func botGameWinner(t *testing.T, mode Mode, level config.PartyBotLevel, rng *rand.Rand) string {
	person := config.PartyBotLevel{MissRate: 0.08, MinWordLength: 3, ShortestOf: 1}
	clock := &fakeClock{t: time.Unix(0, 0)}
	s := DefaultSettings()
	s.Mode = mode
	g, _, err := NewGame(s, []string{"a", "bot:1", "bot:2"}, clock.now, rng, "bot:1", "bot:2")
	if err != nil {
		t.Fatal(err)
	}
	for !g.Over() {
		id, plays, word := g.Current(), level, ""
		if id == "a" {
			plays = person
		}
		if !g.Choosing() && rng.Float64() >= plays.MissRate {
			word = botWord(g.NextLetter(), g.MinLetters(), maps.Clone(g.used), plays)
		}
		if word == "" {
			clock.t = g.Deadline()
			g.Expire()
		} else if events, err := g.Submit(id, word); err != nil || events[0].Type != EventWordAccepted {
			t.Fatalf("%s played %q: %v %+v", id, word, err, events)
		}
	}
	return g.Standings()[0].PlayerID
}
