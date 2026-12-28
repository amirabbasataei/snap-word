package party

import (
	"fmt"
	"log/slog"
	"maps"
	"slices"
	"time"

	"wordchain/backend/internal/config"
	"wordchain/backend/internal/engine"
)

// The bots that fill a room's free seats. A bot is a member without a socket and
// without an account: it is not in the hub's membership, pays no fee, wins no
// prize and is recorded beside the match, not among its players. It holds its
// seat only until somebody real wants it.

// botIDPrefix starts every bot's player id; an account's id is a UUID.
const botIDPrefix = "bot:"

func (m *member) isBot() bool { return m.bot != "" }

// seatedHumans are the seated members who are not bots, in seat order.
func (r *Room) seatedHumans() []*member {
	return slices.DeleteFunc(r.seatedInOrder(), (*member).isBot)
}

// hasHumans reports whether anybody but bots belongs to the room.
func (r *Room) hasHumans() bool {
	return slices.ContainsFunc(r.members, func(m *member) bool { return !m.isBot() })
}

// spareBot is the bot that makes room for a newcomer: the last one seated.
func (r *Room) spareBot() *member {
	seated := r.seatedInOrder()
	for i := len(seated) - 1; i >= 0; i-- {
		if seated[i].isBot() {
			return seated[i]
		}
	}
	return nil
}

// addBots puts a bot of that level in every free seat of a waiting room.
func (r *Room) addBots(m *member, level string) error {
	if r.status != StatusWaiting {
		return nil
	}
	if m.ID != r.actingHost() {
		return ErrNotRoomHost
	}
	if _, known := config.PartyBotLevels[level]; !known {
		slog.Warn("party: unknown bot level", "level", level, "userID", m.ID)
		return nil
	}
	added := 0
	for n := 1; len(r.seatedInOrder()) < r.settings.Seats; n++ {
		id := fmt.Sprintf("%s%d", botIDPrefix, n)
		if r.find(id) != nil {
			continue
		}
		r.joinSeq++
		r.members = append(r.members, &member{
			Profile: Profile{ID: id, Username: "ربات " + string('۰'+rune(n))},
			bot:     level, seated: true, order: r.joinSeq,
		})
		added++
	}
	if added > 0 {
		slog.Info("party: bots seated", "room", r.id, "bots", added, "level", level)
		r.seatsChanged()
	}
	return nil
}

// removeBot takes one bot out of a waiting room.
func (r *Room) removeBot(m *member, botID string) error {
	if r.status != StatusWaiting {
		return nil
	}
	if m.ID != r.actingHost() {
		return ErrNotRoomHost
	}
	if b := r.find(botID); b != nil && b.isBot() {
		r.remove(b)
		r.seatsChanged()
	}
	return nil
}

// ── Playing ───────────────────────────────────────────────────────────────

// armBot schedules the bot's word (or pick) when a bot's turn has just begun.
// Called with r.mu held after every change of the game.
func (r *Room) armBot() {
	if r.status != StatusActive {
		stopTimer(r.botTimer)
		r.botTimer = nil
		return
	}
	turn := r.game.Turn()
	if turn == r.botTurn {
		return
	}
	r.botTurn = turn
	stopTimer(r.botTimer)
	r.botTimer = nil
	m := r.find(r.game.Current())
	if m == nil || !m.isBot() {
		return
	}

	level, roll := config.PartyBotLevels[m.bot], r.hub.deps.Float
	between := func(lo, hi int) time.Duration {
		return time.Duration(lo+int(roll()*float64(hi-lo))) * time.Millisecond
	}
	var wait time.Duration
	if r.game.Choosing() {
		wait = between(config.PartyBotChooseMinMs, config.PartyBotChooseMaxMs)
	} else {
		if roll() < level.MissRate {
			return // finds no word: the timer runs out
		}
		wait = between(level.MinDelayMs, level.MaxDelayMs)
	}
	game := r.game
	r.botTimer = r.hub.deps.Timing.AfterFunc(wait, func() { r.botMove(game, turn, m.ID, level) })
}

// botMove plays the bot's turn. The word is looked for off the room's lock: it
// is a walk through the dictionary.
func (r *Room) botMove(game *Game, turn int, botID string, level config.PartyBotLevel) {
	r.mu.Lock()
	current := func() bool { return r.status == StatusActive && r.game == game && game.Turn() == turn }
	if !current() {
		r.mu.Unlock()
		return
	}
	if game.Choosing() {
		defer r.mu.Unlock()
		r.play(game.Choose(botID, r.botChoice(botID, level)))
		return
	}
	letter, minLetters, used := game.NextLetter(), game.MinLetters(), maps.Clone(game.used)
	r.mu.Unlock()

	word := botWord(letter, minLetters, used, level)
	if word == "" {
		return // nothing left on that letter: the timer runs out
	}

	r.mu.Lock()
	defer r.mu.Unlock()
	if current() {
		r.play(game.Submit(botID, word))
	}
}

// play applies a move of a bot; one that came too late is left to the timer.
func (r *Room) play(events []Event, err error) {
	if err == nil {
		r.apply(events)
	}
}

// botChoice is who a bot gives the turn to.
func (r *Room) botChoice(botID string, level config.PartyBotLevel) string {
	others := slices.DeleteFunc(r.game.Players(), func(p Player) bool { return p.ID == botID || !p.in() })
	if level.PicksTrailer && r.settings.Mode == ModeRace {
		return slices.MaxFunc(others, func(a, b Player) int { return a.Count - b.Count }).ID
	}
	return others[int(r.hub.deps.Float()*float64(len(others)))].ID
}

// botWord finds a word starting with letter (0 = any) that is not in used, of at
// least minLetters; "" if there is none. used is the caller's to spare.
func botWord(letter rune, minLetters int, used map[string]bool, level config.PartyBotLevel) string {
	draw := func(minLen int) string {
		for {
			w := engine.SelectAIWord(letter, used, max(minLen, minLetters), level.TrapPref, false)
			// The picker counts half-spaces as letters, the rule does not.
			if w == "" || engine.LetterCount(w) >= minLetters {
				return w
			}
			used[w] = true
		}
	}
	best := ""
	for range level.ShortestOf {
		w := draw(level.MinWordLength)
		if w == "" {
			break
		}
		if best == "" || engine.LetterCount(w) < engine.LetterCount(best) {
			best = w
		}
	}
	if best == "" {
		best = draw(config.MinWordLength)
	}
	return best
}
