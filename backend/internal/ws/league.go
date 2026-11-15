package ws

import (
	"log/slog"
	"time"
)

// LeagueReporter is told once when a league duel's game ends (game over, a
// forfeit, a declined or expired continue, the 30 s disconnect grace). It runs
// off the room lock, so it may use the database. Implemented by
// service.LeagueService; it must be idempotent (it can race the service's own
// no-show and window-end decisions).
type LeagueReporter interface {
	LeagueMatchFinished(roomID, winnerID string, scores map[string]int)
}

// leagueRoom marks a room as a «لیگ حذفی» duel: only its two players may join,
// it is free (no entry fee), it never moves the «جام» rating or the lifetime
// 1v1 total, and it has no 120 s wait timeout: the league service owns the
// no-show rule (docs/league.md § Rules).
type leagueRoom struct {
	allowed  map[string]bool
	reporter LeagueReporter
	// endsAt is when the round's window closes: the service then gives the duel
	// to the higher score. Sent to the clients as a remaining time (no clock skew).
	endsAt time.Time
}

// remainingMS is the time left of the round window in ms (0 once it is past or
// for a room with no deadline).
func (l *leagueRoom) remainingMS() int64 {
	if l == nil || l.endsAt.IsZero() {
		return 0
	}
	if d := time.Until(l.endsAt).Milliseconds(); d > 0 {
		return d
	}
	return 0
}

// OpenLeagueRoom returns the room of a league duel, creating it on first call.
// Idempotent: a second call (the other player, a reconnect, a retry) gets the
// same room.
func (h *Hub) OpenLeagueRoom(roomID string, players [2]string, endsAt time.Time, reporter LeagueReporter) *Room {
	h.mu.Lock()
	defer h.mu.Unlock()
	if r, ok := h.rooms[roomID]; ok {
		return r
	}
	r := newRoom(roomID, "classic", h, h.deps)
	r.waitTimer.Stop()
	r.league = &leagueRoom{
		allowed:  map[string]bool{players[0]: true, players[1]: true},
		reporter: reporter,
		endsAt:   endsAt,
	}
	h.rooms[roomID] = r
	return r
}

// LeagueSnapshot is what the league service needs to apply its rules.
type LeagueSnapshot struct {
	Exists  bool
	Started bool           // the game has begun (both players are in)
	Over    bool           // the room has finished
	Present []string       // players currently seated (waiting room) or in the game
	Scores  map[string]int // running scores once started
}

// LeagueSnapshot reads the state of a league room; Exists is false when the
// room was never opened or is gone (finished and removed, or a restart).
func (h *Hub) LeagueSnapshot(roomID string) LeagueSnapshot {
	r, ok := h.GetRoom(roomID)
	if !ok {
		return LeagueSnapshot{}
	}
	r.mu.Lock()
	defer r.mu.Unlock()
	snap := LeagueSnapshot{
		Exists:  true,
		Started: r.state == stateActive || r.state == stateContinueWin,
		Over:    r.state == stateFinished,
		Present: append([]string(nil), r.playerOrder...),
		Scores:  make(map[string]int, len(r.scores)),
	}
	for k, v := range r.scores {
		snap.Scores[k] = v
	}
	return snap
}

// SettleLeagueRoom closes a league duel the service has already decided in the
// database (walkover or window end). A running game is resolved for winnerID
// (the players get a normal game_over); a room still waiting for its second
// player is cancelled. No-op for an unknown or finished room.
func (h *Hub) SettleLeagueRoom(roomID, winnerID string) {
	r, ok := h.GetRoom(roomID)
	if !ok {
		return
	}
	r.mu.Lock()
	defer r.mu.Unlock()
	switch r.state {
	case stateFinished:
		return
	case stateWaiting:
		r.state = stateFinished
		r.broadcast(mustMarshal(outMsg{Type: "match_cancelled", Reason: "league_walkover", Winner: winnerID}))
		r.closeAfterDrain()
	default:
		slog.Info("ws: league duel settled by the service", "room", r.id, "winner", winnerID)
		r.resolveGame(winnerID)
	}
}

// reportLeagueResult hands the finished duel to the league service.
func (r *Room) reportLeagueResult(winnerID string, scores map[string]int) {
	if r.league == nil || r.league.reporter == nil {
		return
	}
	r.league.reporter.LeagueMatchFinished(r.id, winnerID, scores)
}
