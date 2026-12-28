package party

import (
	"context"
	"encoding/json"
	"log/slog"
	"time"
)

// The money and the record of the games. The rooms only say what happened; how
// it is stored is the server's business (service.PartyLedger).

// SeatedPlayer is one player of a game that is starting.
type SeatedPlayer struct {
	UserID string
	Seat   int
}

// SeatedBot is one bot of a game that is starting.
type SeatedBot struct {
	ID    string
	Name  string
	Level string
	Seat  int
}

// MatchStart is a game that is about to start.
type MatchStart struct {
	Mode       Mode
	Visibility Visibility
	Code       string
	HostID     string
	Settings   json.RawMessage
	Fee        int
	StartedAt  time.Time
	Players    []SeatedPlayer // the people; they pay Fee each
	Bots       []SeatedBot
}

// PlayerResult is how one player finished.
type PlayerResult struct {
	UserID string
	Place  int  // 0 = out of the ranking
	Count  *int // race only: what was left
	Out    OutReason
	Payout int
}

// BotResult is how one bot finished.
type BotResult struct {
	SeatedBot
	Place int
	Count *int // race only
	Out   OutReason
}

// MatchResult is a finished game.
type MatchResult struct {
	MatchID  string
	WinnerID string // "" when a bot won
	Chain    json.RawMessage
	EndedAt  time.Time
	Players  []PlayerResult
	Bots     []BotResult
}

// CannotPayError names the players who do not have the entry fee.
type CannotPayError struct{ UserIDs []string }

func (e *CannotPayError) Error() string { return codeInsufficientCoins }

// Ledger takes the fees and pays the prizes.
type Ledger interface {
	// StartMatch records the game and takes the fee from every player, all or
	// nothing: when somebody cannot pay, nothing is taken and the error is a
	// *CannotPayError naming them.
	StartMatch(ctx context.Context, m MatchStart) (matchID string, err error)
	// FinishMatch records the result and pays the prizes. It pays a match once
	// however often it is called.
	FinishMatch(ctx context.Context, r MatchResult) error
}

const ledgerTimeout = 5 * time.Second

// finishRetries are the waits before trying a failed payout again. A match that
// still cannot be written stays «active» and is refunded at the next start of
// the server.
var finishRetries = []time.Duration{5 * time.Second, 30 * time.Second, 2 * time.Minute}

func (h *Hub) finishMatch(result MatchResult, attempt int) {
	ctx, cancel := context.WithTimeout(context.Background(), ledgerTimeout)
	defer cancel()
	err := h.deps.Ledger.FinishMatch(ctx, result)
	if err == nil {
		return
	}
	slog.Error("party: payout failed", "match", result.MatchID, "attempt", attempt+1, "error", err)
	if attempt < len(finishRetries) {
		h.deps.Timing.AfterFunc(finishRetries[attempt], func() { h.finishMatch(result, attempt+1) })
	}
}

// record charges the fees for the game and stores it. It returns "" with no
// ledger. Called with r.mu held: no seat may change between charge and start.
func (r *Room) record(game *Game) (string, error) {
	ledger := r.hub.deps.Ledger
	if ledger == nil {
		return "", nil
	}
	settings, err := json.Marshal(settingsStateOf(r.settings))
	if err != nil {
		return "", err
	}
	start := MatchStart{
		Mode: r.settings.Mode, Visibility: r.visibility, Code: r.code, HostID: r.actingHost(),
		Settings: settings, Fee: game.Fee(), StartedAt: r.hub.deps.Timing.Now(),
	}
	for _, p := range game.Players() {
		if p.Bot {
			start.Bots = append(start.Bots, r.seatedBot(p.ID, p.Seat))
			continue
		}
		start.Players = append(start.Players, SeatedPlayer{UserID: p.ID, Seat: p.Seat})
	}
	ctx, cancel := context.WithTimeout(context.Background(), ledgerTimeout)
	defer cancel()
	return ledger.StartMatch(ctx, start)
}

func (r *Room) seatedBot(id string, seat int) SeatedBot {
	b := SeatedBot{ID: id, Seat: seat}
	if m := r.find(id); m != nil {
		b.Name, b.Level = m.Username, m.bot
	}
	return b
}

// settle pays the finished game. Called with r.mu held, before game_over goes
// out, so that a client which then reads its balance sees the prize.
func (r *Room) settle() {
	if r.hub.deps.Ledger == nil || r.matchID == "" {
		return
	}
	chain, err := json.Marshal(chainStates(r.game.Chain()))
	if err != nil {
		slog.Error("party: chain marshal failed", "match", r.matchID, "error", err)
		chain = json.RawMessage(`[]`)
	}
	result := MatchResult{MatchID: r.matchID, Chain: chain, EndedAt: r.hub.deps.Timing.Now()}
	for i, s := range r.game.Standings() {
		if r.game.players[s.Seat].Bot {
			result.Bots = append(result.Bots, BotResult{
				SeatedBot: r.seatedBot(s.PlayerID, s.Seat), Place: s.Place, Count: r.raceCount(s.Count), Out: s.Out,
			})
			continue
		}
		if i == 0 {
			result.WinnerID = s.PlayerID
		}
		p := PlayerResult{UserID: s.PlayerID, Place: s.Place, Out: s.Out, Payout: s.Payout}
		p.Count = r.raceCount(s.Count)
		result.Players = append(result.Players, p)
	}
	r.matchID = ""
	r.hub.finishMatch(result, 0)
}

// dropUnpaid takes the seats of the players who cannot pay and reports whether
// there were any.
func (r *Room) dropUnpaid(userIDs []string) bool {
	dropped := false
	for _, id := range userIDs {
		if m := r.find(id); m != nil && m.seated {
			r.sendTo(m, outMsg{Type: msgError, Code: codeInsufficientCoins})
			r.remove(m)
			dropped = true
		}
	}
	return dropped
}
