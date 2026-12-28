// Package party is the group rooms «اتاق» (Phase 31, ROOMS_PLAN.md): the rules
// (this file), the live room over them (room.go) and the hub of rooms (hub.go).
// It is separate from the 1v1 engine and imports neither ws nor service.
//
// The rules are pure: no I/O, no goroutines and no timers of their own. The
// clock and the random source are passed in, and the caller runs the timer: it
// waits until Deadline and then calls Expire. A Game is not safe for concurrent
// use; its Room guards it.
//
// Every call that changes the game returns the events it caused, in order.
package party

import (
	"cmp"
	"errors"
	"maps"
	"slices"
	"strings"
	"time"

	"wordchain/backend/internal/config"
	"wordchain/backend/internal/engine"
)

// Mode is how a game is won.
type Mode string

const (
	ModeRace        Mode = "race"        // «شمارش معکوس»: the first to reach zero
	ModeElimination Mode = "elimination" // «حذفی»: the last one left
)

// Rule is a letter rule: it fires when an accepted word ends with its letter.
type Rule string

const (
	RuleReverse Rule = "reverse" // «برعکس»
	RuleSkip    Rule = "skip"    // «پرش»
	RuleChoose  Rule = "choose"  // «انتخاب»
	RulePlus    Rule = "plus"    // «جریمه»
)

// OutReason says why a player is out for good; empty while they are in.
type OutReason string

const (
	OutTimeout OutReason = "timeout" // elimination only
	OutLeft    OutReason = "left"
	OutAFK     OutReason = "afk" // race only; counts as leaving
)

// ReasonTooShortRule rejects a valid word that is shorter than the «جریمه»
// rule demands. The other rejection reasons are engine.ValidateMove's.
const ReasonTooShortRule = "too_short_rule"

var (
	ErrInvalidSettings = errors.New("invalid_room_settings")
	ErrPlayers         = errors.New("invalid_players")
	ErrGameOver        = errors.New("game_over")
	ErrNotYourTurn     = errors.New("not_your_turn")
	ErrTimeUp          = errors.New("time_up") // the deadline passed: call Expire
	ErrChoosing        = errors.New("choosing")
	ErrNotChoosing     = errors.New("not_choosing")
	ErrInvalidChoice   = errors.New("invalid_choice")
)

// Settings are the game settings a room's creator picks.
type Settings struct {
	Mode     Mode
	Seats    int
	Fee      int
	TurnSec  int
	DropMs   int
	FloorSec int
	Target   int           // race only
	Letters  map[Rule]rune // the rules that are on, each with its letter
}

// DefaultSettings are a new room's settings.
func DefaultSettings() Settings {
	letters := map[Rule]rune{}
	for name, def := range config.PartyRuleDefaults {
		if def.On {
			letters[Rule(name)] = def.Letter
		}
	}
	return Settings{
		Mode:     Mode(config.PartyDefaultMode),
		Seats:    config.PartyDefaultSeats,
		Fee:      config.PartyDefaultFee,
		TurnSec:  config.PartyTurnSecDefault,
		DropMs:   config.PartyDropMsDefault,
		FloorSec: config.PartyFloorSecDefault,
		Target:   config.PartyTargetDefault,
		Letters:  letters,
	}
}

// Validate returns ErrInvalidSettings for anything outside the ranges, or for
// two rules on the same letter.
func (s Settings) Validate() error {
	bad := (s.Mode != ModeRace && s.Mode != ModeElimination) ||
		s.Seats < config.PartyMinSeats || s.Seats > config.PartyMaxSeats ||
		!slices.Contains(config.PartyFeeOptions, s.Fee) ||
		s.TurnSec < config.PartyTurnSecMin || s.TurnSec > config.PartyTurnSecMax ||
		!slices.Contains(config.PartyDropMsOptions, s.DropMs) ||
		s.FloorSec < config.PartyFloorSecMin || s.FloorSec > config.PartyFloorSecMax
	if s.Mode == ModeRace {
		bad = bad || s.Target < config.PartyTargetMin || s.Target > config.PartyTargetMax ||
			(s.Target-config.PartyTargetMin)%config.PartyTargetStep != 0
	}
	if bad {
		return ErrInvalidSettings
	}

	taken := map[rune]bool{}
	for rule, letter := range s.Letters {
		_, known := config.PartyRuleDefaults[string(rule)]
		if !known || !slices.Contains(config.PartyRuleLetters, letter) || taken[letter] {
			return ErrInvalidSettings
		}
		taken[letter] = true
	}
	return nil
}

// Clock tells the time.
type Clock func() time.Time

// Shuffler is the random source; a *rand.Rand is one.
type Shuffler interface {
	Shuffle(n int, swap func(i, j int))
}

// Player is one seat of a game.
type Player struct {
	ID    string
	Seat  int // turn order going clockwise, from 0
	Count int // race: the number still to go
	Out   OutReason
	Bot   bool // plays for the server: pays no fee and wins no prize

	silent int // turns in a row that ended without any submission
}

func (p *Player) in() bool { return p.Out == "" }

// ChainWord is one accepted word of the shared chain.
type ChainWord struct {
	PlayerID string
	Word     string
}

// Standing is one player's result.
type Standing struct {
	PlayerID string
	Seat     int
	Place    int // 0 = out of the ranking (left or AFK in a race)
	Payout   int
	Count    int // race: what was left
	Out      OutReason
}

// EventType names an event; the values are the room protocol's message types.
type EventType string

const (
	EventTurn         EventType = "turn"          // PlayerID, Duration, Round, NextLetter, MinLetters
	EventWordAccepted EventType = "word_accepted" // PlayerID, Word, Letters, Count (race)
	EventWordRejected EventType = "word_rejected" // PlayerID, Word, Reason
	EventRuleFired    EventType = "rule_fired"    // Rule, PlayerID (by), TargetID; plus: Penalty and Count, or MinLetters
	EventChooseWindow EventType = "choose_window" // PlayerID, Duration
	EventTimeout      EventType = "timeout"       // race: PlayerID, Penalty, Count
	EventPlayerOut    EventType = "player_out"    // PlayerID, Reason (an OutReason)
	EventGameOver     EventType = "game_over"     // PlayerID (winner), Places
)

// Event is something that happened. Only the fields listed beside its type are
// meaningful, plus Clockwise, which is always the direction at that moment.
type Event struct {
	Type       EventType
	PlayerID   string
	TargetID   string
	Word       string
	Reason     string
	Rule       Rule
	Letters    int
	Count      int
	Penalty    int
	Round      int
	Duration   time.Duration
	NextLetter rune
	MinLetters int
	Clockwise  bool
	Places     []Standing
}

type phase int

const (
	phaseTurn   phase = iota // waiting for the current player's word
	phaseChoose              // the current player is picking who goes next
	phaseOver
)

// Game is one running game.
type Game struct {
	settings Settings
	now      Clock

	players []*Player // by seat
	current int       // seat
	dir     int       // +1 clockwise, -1 the other way

	turn       int // counts every turn and every pick
	round      int
	roundSize  int // players still in when this round started
	roundTurns int // turns finished in this round

	chain      []ChainWord
	used       map[string]bool
	minLetters int  // elimination «جریمه», for the current turn only
	submitted  bool // the current turn has had a word, accepted or not

	phase    phase
	deadline time.Time

	outOrder  []*Player // in the order they went out
	standings []Standing
	events    []Event // of the call in progress
}

// NewGame shuffles the players (given in join order) into their seats and
// starts the first turn. bots names the ones that are bots; at least one player
// must not be.
func NewGame(s Settings, playerIDs []string, now Clock, rng Shuffler, bots ...string) (*Game, []Event, error) {
	if err := s.Validate(); err != nil {
		return nil, nil, err
	}
	if len(playerIDs) < config.PartyMinSeats || len(playerIDs) > s.Seats {
		return nil, nil, ErrPlayers
	}
	seen := map[string]bool{}
	for _, id := range playerIDs {
		if id == "" || seen[id] {
			return nil, nil, ErrPlayers
		}
		seen[id] = true
	}
	if !slices.ContainsFunc(playerIDs, func(id string) bool { return !slices.Contains(bots, id) }) {
		return nil, nil, ErrPlayers
	}

	order := slices.Clone(playerIDs)
	rng.Shuffle(len(order), func(i, j int) { order[i], order[j] = order[j], order[i] })

	s.Letters = maps.Clone(s.Letters)
	g := &Game{
		settings:  s,
		now:       now,
		dir:       1,
		round:     1,
		roundSize: len(order),
		used:      map[string]bool{},
	}
	for seat, id := range order {
		p := &Player{ID: id, Seat: seat, Bot: slices.Contains(bots, id)}
		if s.Mode == ModeRace {
			p.Count = s.Target
		}
		g.players = append(g.players, p)
	}
	g.startTurn(0, 0)
	return g, g.flush(), nil
}

// ── Actions ───────────────────────────────────────────────────────────────

// Submit plays a word for the current player. A word that is not accepted is
// not an error: it only emits word_rejected, and the turn goes on.
func (g *Game) Submit(playerID, word string) ([]Event, error) {
	p, err := g.actor(playerID)
	if err != nil {
		return nil, err
	}
	if g.phase != phaseTurn {
		return nil, ErrChoosing
	}

	// Any word, good or not, shows the player is there.
	p.silent, g.submitted = 0, true

	word = strings.TrimSpace(word)
	if reason := g.reject(word); reason != "" {
		g.emit(Event{Type: EventWordRejected, PlayerID: p.ID, Word: word, Reason: reason})
		return g.flush(), nil
	}

	letters := engine.LetterCount(word)
	g.used[word] = true
	g.chain = append(g.chain, ChainWord{PlayerID: p.ID, Word: word})
	if g.settings.Mode == ModeRace {
		p.Count = max(p.Count-letters, 0)
	}
	g.emit(Event{Type: EventWordAccepted, PlayerID: p.ID, Word: word, Letters: letters, Count: p.Count})

	// Reaching zero ends the game before the word's rule can fire.
	if g.settings.Mode == ModeRace && p.Count == 0 {
		g.finish(p)
	} else {
		g.afterWord(p, word)
	}
	return g.flush(), nil
}

// Choose picks who goes next, during the «انتخاب» window.
func (g *Game) Choose(playerID, targetID string) ([]Event, error) {
	p, err := g.actor(playerID)
	if err != nil {
		return nil, err
	}
	if g.phase != phaseChoose {
		return nil, ErrNotChoosing
	}
	target := g.find(targetID)
	if target == nil || target == p || !target.in() {
		return nil, ErrInvalidChoice
	}
	g.emit(Event{Type: EventRuleFired, Rule: RuleChoose, PlayerID: p.ID, TargetID: target.ID})
	g.passTo(target.Seat, 0)
	return g.flush(), nil
}

// Expire applies whatever the deadline ends: the current turn, or the choose
// window (the normal next player goes). Before the deadline, and after the
// game, it does nothing.
func (g *Game) Expire() []Event {
	if g.phase == phaseOver || g.now().Before(g.deadline) {
		return nil
	}
	if g.phase == phaseChoose {
		g.passTo(g.seatAfter(g.current, 1), 0)
	} else {
		g.timeOut(g.players[g.current])
	}
	return g.flush()
}

// Leave takes a player out for good: they left the room, or did not come back
// in time. It does nothing for a player who is already out.
func (g *Game) Leave(playerID string) []Event {
	p := g.find(playerID)
	if g.phase == phaseOver || p == nil || !p.in() {
		return nil
	}
	g.remove(p, OutLeft)
	return g.flush()
}

// ── State ─────────────────────────────────────────────────────────────────

// Settings returns the game's settings.
func (g *Game) Settings() Settings {
	s := g.settings
	s.Letters = maps.Clone(s.Letters)
	return s
}

// Players returns every seat in turn order, the ones out included.
func (g *Game) Players() []Player {
	out := make([]Player, len(g.players))
	for i, p := range g.players {
		out[i] = *p
	}
	return out
}

// Current is whose turn (or pick) it is; empty once the game is over.
func (g *Game) Current() string {
	if g.phase == phaseOver {
		return ""
	}
	return g.players[g.current].ID
}

// Deadline is when Expire next has something to do; zero once the game is over.
func (g *Game) Deadline() time.Time { return g.deadline }

// Turn numbers the current turn (or pick): a new one has a new number.
func (g *Game) Turn() int { return g.turn }

// Round counts from 1.
func (g *Game) Round() int { return g.round }

// Clockwise is the current direction.
func (g *Game) Clockwise() bool { return g.dir > 0 }

// Choosing reports whether the current player is picking who goes next.
func (g *Game) Choosing() bool { return g.phase == phaseChoose }

// Over reports whether the game has ended.
func (g *Game) Over() bool { return g.phase == phaseOver }

// Chain returns the accepted words, oldest first.
func (g *Game) Chain() []ChainWord { return slices.Clone(g.chain) }

// NextLetter is the letter the next word starts with; 0 before the first word.
func (g *Game) NextLetter() rune {
	if len(g.chain) == 0 {
		return 0
	}
	return engine.LastLetter(g.chain[len(g.chain)-1].Word)
}

// MinLetters is the length the current word needs under «جریمه», or 0.
func (g *Game) MinLetters() int { return g.minLetters }

// TurnDuration is the turn timer of the current round.
func (g *Game) TurnDuration() time.Duration {
	ms := g.settings.TurnSec*1000 - (g.round-1)*g.settings.DropMs
	return time.Duration(max(ms, g.settings.FloorSec*1000)) * time.Millisecond
}

// Fee is what each human paid to start.
func (g *Game) Fee() int {
	humans := g.humans(func(*Player) bool { return true })
	return feeFor(g.settings.Fee, humans, len(g.players)-humans)
}

// Pot is what the humans who started paid together.
func (g *Game) Pot() int { return g.Fee() * g.humans(func(*Player) bool { return true }) }

// feeFor is the entry fee of a game: somebody alone with bots plays for nothing,
// there is nobody to win from.
func feeFor(fee, humans, bots int) int {
	if humans == 1 && bots > 0 {
		return 0
	}
	return fee
}

// Standings is the result, best first; nil until the game is over.
func (g *Game) Standings() []Standing { return slices.Clone(g.standings) }

// SplitPot divides the pot between 1st place and the players sharing 2nd, whose
// shares come back in the order of their seats: the split is rounded down and
// the remainder goes to the lowest seat. With nobody 2nd the winner takes it all.
func SplitPot(pot, seconds int) (first int, shares []int) {
	if seconds <= 0 {
		return pot, nil
	}
	first = pot * config.PartyPrizeSplit[0] / 100
	rest := pot - first
	shares = make([]int, seconds)
	for i := range shares {
		shares[i] = rest / seconds
	}
	shares[0] += rest % seconds
	return first, shares
}

// ── Internals ─────────────────────────────────────────────────────────────

func (g *Game) emit(e Event) {
	e.Clockwise = g.Clockwise()
	g.events = append(g.events, e)
}

func (g *Game) flush() []Event {
	events := g.events
	g.events = nil
	return events
}

// actor is the current player, if playerID is them and there is time left.
func (g *Game) actor(playerID string) (*Player, error) {
	if g.phase == phaseOver {
		return nil, ErrGameOver
	}
	p := g.players[g.current]
	if p.ID != playerID {
		return nil, ErrNotYourTurn
	}
	if !g.now().Before(g.deadline) {
		return nil, ErrTimeUp
	}
	return p, nil
}

func (g *Game) find(playerID string) *Player {
	for _, p := range g.players {
		if p.ID == playerID {
			return p
		}
	}
	return nil
}

func (g *Game) alive() int {
	n := 0
	for _, p := range g.players {
		if p.in() {
			n++
		}
	}
	return n
}

// humans counts the players who are not bots and for whom which holds.
func (g *Game) humans(which func(*Player) bool) int {
	n := 0
	for _, p := range g.players {
		if !p.Bot && which(p) {
			n++
		}
	}
	return n
}

// seatAfter is the seat of the n-th player still in after seat from, going the
// current way. With two players in, seatAfter(x, 2) is x again.
func (g *Game) seatAfter(from, n int) int {
	seat := from
	for n > 0 {
		seat = (seat + g.dir + len(g.players)) % len(g.players)
		if g.players[seat].in() {
			n--
		}
	}
	return seat
}

// reject returns why word cannot be played now, or "".
func (g *Game) reject(word string) string {
	prev := ""
	if len(g.chain) > 0 {
		prev = g.chain[len(g.chain)-1].Word
	}
	if err := engine.ValidateMove(prev, word, g.used); err != nil {
		return err.Error()
	}
	if engine.LetterCount(word) < g.minLetters {
		return ReasonTooShortRule
	}
	return ""
}

// ruleFor is the rule on letter, or "". Rules never share a letter.
func (g *Game) ruleFor(letter rune) Rule {
	for rule, l := range g.settings.Letters {
		if l == letter {
			return rule
		}
	}
	return ""
}

// afterWord fires the rule of the accepted word, if any, and passes the turn.
func (g *Game) afterWord(p *Player, word string) {
	next := g.seatAfter(g.current, 1)
	minLetters := 0

	switch g.ruleFor(engine.LastLetter(word)) {
	case RuleReverse:
		// With two players it changes nothing, so it does not fire.
		if g.alive() > 2 {
			g.dir = -g.dir
			next = g.seatAfter(g.current, 1)
			g.emit(Event{Type: EventRuleFired, Rule: RuleReverse, PlayerID: p.ID, TargetID: g.players[next].ID})
		}
	case RuleSkip:
		skipped := g.players[next]
		next = g.seatAfter(g.current, 2)
		g.emit(Event{Type: EventRuleFired, Rule: RuleSkip, PlayerID: p.ID, TargetID: skipped.ID})
	case RuleChoose:
		// With two players there is nothing to choose.
		if g.alive() > 2 {
			g.phase = phaseChoose
			g.turn++
			window := config.PartyChooseSec * time.Second
			g.deadline = g.now().Add(window)
			g.emit(Event{Type: EventChooseWindow, PlayerID: p.ID, Duration: window})
			return
		}
	case RulePlus:
		target := g.players[next]
		e := Event{Type: EventRuleFired, Rule: RulePlus, PlayerID: p.ID, TargetID: target.ID}
		if g.settings.Mode == ModeRace {
			target.Count += config.PartyPlusPenalty
			e.Penalty, e.Count = config.PartyPlusPenalty, target.Count
		} else {
			minLetters = config.PartyPlusMinLetters
			e.MinLetters = minLetters
		}
		g.emit(e)
	}
	g.passTo(next, minLetters)
}

// passTo finishes the current turn and gives the next one to seat.
func (g *Game) passTo(seat, minLetters int) {
	g.roundTurns++
	if g.roundTurns >= g.roundSize {
		g.round++
		g.roundSize = g.alive()
		g.roundTurns = 0
	}
	g.startTurn(seat, minLetters)
}

func (g *Game) startTurn(seat, minLetters int) {
	g.turn++
	g.current = seat
	g.minLetters = minLetters
	g.submitted = false
	g.phase = phaseTurn
	duration := g.TurnDuration()
	g.deadline = g.now().Add(duration)
	g.emit(Event{
		Type:       EventTurn,
		PlayerID:   g.players[seat].ID,
		Duration:   duration,
		Round:      g.round,
		NextLetter: g.NextLetter(),
		MinLetters: minLetters,
	})
}

func (g *Game) timeOut(p *Player) {
	if g.settings.Mode == ModeElimination {
		g.remove(p, OutTimeout)
		return
	}
	p.Count += config.PartyTimeoutPenalty
	if !g.submitted {
		p.silent++
	}
	g.emit(Event{Type: EventTimeout, PlayerID: p.ID, Penalty: config.PartyTimeoutPenalty, Count: p.Count})
	if !p.Bot && p.silent >= config.PartyAFKTurns {
		g.remove(p, OutAFK)
		return
	}
	g.passTo(g.seatAfter(g.current, 1), 0)
}

// remove takes p out, ends the game if one player or only bots are left, and
// otherwise moves the turn on if it (or the open pick) can no longer continue.
func (g *Game) remove(p *Player, reason OutReason) {
	p.Out = reason
	g.outOrder = append(g.outOrder, p)
	g.emit(Event{Type: EventPlayerOut, PlayerID: p.ID, Reason: string(reason)})

	switch {
	case g.alive() == 1:
		g.finish(g.players[g.seatAfter(p.Seat, 1)])
	case g.humans((*Player).in) == 0:
		g.finish(g.bestLeft(p))
	case p.Seat == g.current:
		g.passTo(g.seatAfter(p.Seat, 1), 0)
	case g.phase == phaseChoose && g.alive() == 2:
		g.passTo(g.seatAfter(g.current, 1), 0)
	}
}

// bestLeft is who wins when the last human, gone, leaves only bots: in a race the
// one with the least to go, else the one whose turn would be next.
func (g *Game) bestLeft(gone *Player) *Player {
	best := g.players[g.seatAfter(gone.Seat, 1)]
	if g.settings.Mode == ModeRace {
		for _, p := range g.players {
			if p.in() && p.Count < best.Count {
				best = p
			}
		}
	}
	return best
}

func (g *Game) finish(winner *Player) {
	g.phase = phaseOver
	g.deadline = time.Time{}
	g.minLetters = 0
	g.standings = g.rank(winner)
	g.emit(Event{Type: EventGameOver, PlayerID: winner.ID, Places: g.Standings()})
}

// rank orders the players and pays the pot. Elimination places are the reverse
// order of going out, with whoever left below everyone who did not; bots still in
// when the last human went out come right after the winner. A race ranks those
// still in by what is left (equal numbers share a place) and leaves out whoever
// left.
func (g *Game) rank(winner *Player) []Standing {
	var standings []Standing
	add := func(p *Player, place int) {
		standings = append(standings, Standing{
			PlayerID: p.ID, Seat: p.Seat, Place: place, Count: p.Count, Out: p.Out,
		})
	}
	add(winner, 1)

	if g.settings.Mode == ModeElimination {
		for _, p := range g.players {
			if p.in() && p != winner {
				add(p, len(standings)+1)
			}
		}
		for _, leavers := range []bool{false, true} {
			for i := len(g.outOrder) - 1; i >= 0; i-- {
				if p := g.outOrder[i]; (p.Out != OutTimeout) == leavers {
					add(p, len(standings)+1)
				}
			}
		}
	} else {
		var stillIn, gone []*Player
		for _, p := range g.players {
			switch {
			case p == winner:
			case p.in():
				stillIn = append(stillIn, p)
			default:
				gone = append(gone, p)
			}
		}
		// Stable, so equal numbers stay in seat order.
		slices.SortStableFunc(stillIn, func(a, b *Player) int { return cmp.Compare(a.Count, b.Count) })
		place := 0
		for i, p := range stillIn {
			if i == 0 || p.Count != stillIn[i-1].Count {
				place = i + 2
			}
			add(p, place)
		}
		for _, p := range gone {
			add(p, 0)
		}
	}

	g.pay(standings)
	return standings
}

// pay gives the pot to the humans: the best placed one takes the 1st prize and
// the next place the 2nd, whatever the bots did. Humans who tie for best, behind
// a bot, share the whole pot. A player who left takes nothing.
func (g *Game) pay(standings []Standing) {
	var places [][]int // indexes into standings, one group per place
	last := 0
	for i, s := range standings {
		if g.players[s.Seat].Bot || s.Place == 0 || (s.Out != "" && s.Out != OutTimeout) {
			continue
		}
		if s.Place != last {
			places = append(places, nil)
			last = s.Place
		}
		places[len(places)-1] = append(places[len(places)-1], i)
	}
	if len(places) == 0 {
		return // every human left
	}
	if best := places[0]; len(best) > 1 {
		for i, at := range best {
			standings[at].Payout = g.Pot() / len(best)
			if i == 0 {
				standings[at].Payout += g.Pot() % len(best)
			}
		}
		return
	}
	var seconds []int
	if len(places) > 1 {
		seconds = places[1]
	}
	first, shares := SplitPot(g.Pot(), len(seconds))
	standings[places[0][0]].Payout = first
	for i, at := range seconds {
		standings[at].Payout = shares[i]
	}
}
