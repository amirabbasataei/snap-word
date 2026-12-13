package ws

import (
	"log/slog"
	"time"
)

// TournamentReporter is told once when a tournament duel's game ends (game over, a
// forfeit, a declined or expired continue, the 30 s disconnect grace). It runs
// off the room lock, so it may use the database. Implemented by
// service.TournamentService; it must be idempotent (it can race the service's own
// no-show and window-end decisions).
type TournamentReporter interface {
	TournamentMatchFinished(roomID, winnerID string, scores map[string]int)
}

// tournamentRoom marks a room as a «تورنمنت» duel: only its two players may join,
// it is free (no entry fee), it never moves the «جام» rating or the lifetime
// 1v1 total, and it has no 120 s wait timeout: the tournament service owns the
// no-show rule (docs/tournament.md § Rules).
type tournamentRoom struct {
	allowed  map[string]bool
	reporter TournamentReporter
	// endsAt is when the round's window closes: the service then gives the duel
	// to the higher score. Sent to the clients as a remaining time (no clock skew).
	endsAt time.Time
}

// remainingMS is the time left of the round window in ms (0 once it is past or
// for a room with no deadline).
func (l *tournamentRoom) remainingMS() int64 {
	if l == nil || l.endsAt.IsZero() {
		return 0
	}
	if d := time.Until(l.endsAt).Milliseconds(); d > 0 {
		return d
	}
	return 0
}

// OpenTournamentRoom returns the room of a tournament duel, creating it on first call.
// Idempotent: a second call (the other player, a reconnect, a retry) gets the
// same room.
func (h *Hub) OpenTournamentRoom(roomID string, players [2]string, endsAt time.Time, reporter TournamentReporter) *Room {
	h.mu.Lock()
	defer h.mu.Unlock()
	if r, ok := h.rooms[roomID]; ok {
		return r
	}
	r := newRoom(roomID, "classic", h, h.deps)
	r.waitTimer.Stop()
	r.tournament = &tournamentRoom{
		allowed:  map[string]bool{players[0]: true, players[1]: true},
		reporter: reporter,
		endsAt:   endsAt,
	}
	h.rooms[roomID] = r
	return r
}

// TournamentSnapshot is what the tournament service needs to apply its rules.
type TournamentSnapshot struct {
	Exists  bool
	Started bool           // the game has begun (both players are in)
	Over    bool           // the room has finished
	Present []string       // players currently seated (waiting room) or in the game
	Scores  map[string]int // running scores once started
}

// TournamentSnapshot reads the state of a tournament room; Exists is false when the
// room was never opened or is gone (finished and removed, or a restart).
func (h *Hub) TournamentSnapshot(roomID string) TournamentSnapshot {
	r, ok := h.GetRoom(roomID)
	if !ok {
		return TournamentSnapshot{}
	}
	r.mu.Lock()
	defer r.mu.Unlock()
	snap := TournamentSnapshot{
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

// SettleTournamentRoom closes a tournament duel the service has already decided in the
// database (walkover or window end). A running game is resolved for winnerID
// (the players get a normal game_over); a room still waiting for its second
// player is cancelled. No-op for an unknown or finished room.
func (h *Hub) SettleTournamentRoom(roomID, winnerID string) {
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
		r.broadcast(mustMarshal(outMsg{Type: "match_cancelled", Reason: "tournament_walkover", Winner: winnerID}))
		r.closeAfterDrain()
	default:
		slog.Info("ws: tournament duel settled by the service", "room", r.id, "winner", winnerID)
		r.resolveGame(winnerID)
	}
}

// reportTournamentResult hands the finished duel to the tournament service.
func (r *Room) reportTournamentResult(winnerID string, scores map[string]int) {
	if r.tournament == nil || r.tournament.reporter == nil {
		return
	}
	r.tournament.reporter.TournamentMatchFinished(r.id, winnerID, scores)
}
