package repository

import (
	"context"
	"database/sql"
	"encoding/json"
	"fmt"
	"slices"
	"strings"
	"time"
)

// PartySeat is one player of a starting group-room match.
type PartySeat struct {
	UserID string
	Seat   int
}

// PartyBot is one bot of a match, as party_matches.bots keeps it. The result is
// filled in at the end.
type PartyBot struct {
	ID         string `json:"id"`
	Name       string `json:"name"`
	Level      string `json:"level"`
	Seat       int    `json:"seat"`
	Place      *int   `json:"place"` // nil = unranked, or not finished
	FinalCount *int   `json:"final_count"`
	OutReason  string `json:"out_reason"`
}

// PartyMatch is a group-room match as it starts.
type PartyMatch struct {
	Mode       string
	Visibility string
	Code       string
	HostID     string
	Settings   []byte // JSON
	EntryFee   int
	StartedAt  time.Time
	Players    []PartySeat
	Bots       []PartyBot
}

// PartyPlayerResult is how one player finished.
type PartyPlayerResult struct {
	UserID     string
	Place      *int // nil = unranked
	FinalCount *int // race only
	OutReason  string
	Payout     int
}

// PartyResult is a finished match.
type PartyResult struct {
	MatchID  string
	WinnerID string
	Chain    []byte // JSON
	EndedAt  time.Time
	Players  []PartyPlayerResult
	Bots     []PartyBot
}

// PartyRepository stores group-room matches and moves their coins. Every method
// that moves coins does so in the same transaction as the row that records it.
type PartyRepository struct {
	db *sql.DB
}

func NewPartyRepository(db *sql.DB) *PartyRepository {
	return &PartyRepository{db: db}
}

// botsJSON is the value of party_matches.bots.
func botsJSON(bots []PartyBot) (string, error) {
	if len(bots) == 0 {
		return "[]", nil
	}
	b, err := json.Marshal(bots)
	return string(b), err
}

// StartMatch records a match as active and takes the entry fee from every
// player. When some cannot pay it changes nothing and returns their ids.
func (r *PartyRepository) StartMatch(ctx context.Context, m PartyMatch) (matchID string, short []string, err error) {
	bots, err := botsJSON(m.Bots)
	if err != nil {
		return "", nil, fmt.Errorf("PartyRepository.StartMatch bots: %w", err)
	}
	tx, err := r.db.BeginTx(ctx, nil)
	if err != nil {
		return "", nil, fmt.Errorf("PartyRepository.StartMatch: %w", err)
	}
	defer tx.Rollback() //nolint:errcheck

	err = tx.QueryRowContext(ctx, `
		INSERT INTO party_matches (mode, visibility, code, host_id, settings, entry_fee, started_at, bots)
		VALUES ($1, $2, $3, $4, $5, $6, $7, $8) RETURNING id`,
		m.Mode, m.Visibility, m.Code, m.HostID, string(m.Settings), m.EntryFee, m.StartedAt, bots,
	).Scan(&matchID)
	if err != nil {
		return "", nil, fmt.Errorf("PartyRepository.StartMatch insert: %w", err)
	}

	// In user id order, so that two starts can never deadlock on the balances.
	players := slices.Clone(m.Players)
	slices.SortFunc(players, func(a, b PartySeat) int { return strings.Compare(a.UserID, b.UserID) })
	for _, p := range players {
		if m.EntryFee > 0 {
			res, err := tx.ExecContext(ctx,
				`UPDATE users SET coins = coins - $1 WHERE id = $2 AND coins >= $1`, m.EntryFee, p.UserID)
			if err != nil {
				return "", nil, fmt.Errorf("PartyRepository.StartMatch fee: %w", err)
			}
			n, err := res.RowsAffected()
			if err != nil {
				return "", nil, fmt.Errorf("PartyRepository.StartMatch fee rows: %w", err)
			}
			if n == 0 {
				short = append(short, p.UserID)
				continue
			}
		}
		if _, err := tx.ExecContext(ctx,
			`INSERT INTO party_match_players (match_id, user_id, seat, fee_paid) VALUES ($1, $2, $3, $4)`,
			matchID, p.UserID, p.Seat, m.EntryFee); err != nil {
			return "", nil, fmt.Errorf("PartyRepository.StartMatch player: %w", err)
		}
	}
	if len(short) > 0 {
		return "", short, nil // the deferred rollback takes nothing from anybody
	}
	if err := tx.Commit(); err != nil {
		return "", nil, fmt.Errorf("PartyRepository.StartMatch commit: %w", err)
	}
	return matchID, nil, nil
}

// FinishMatch completes an active match and credits the prizes. A match that is
// not active (already finished, or abandoned and refunded) is left alone and
// reported as false.
func (r *PartyRepository) FinishMatch(ctx context.Context, res PartyResult) (bool, error) {
	bots, err := botsJSON(res.Bots)
	if err != nil {
		return false, fmt.Errorf("PartyRepository.FinishMatch bots: %w", err)
	}
	tx, err := r.db.BeginTx(ctx, nil)
	if err != nil {
		return false, fmt.Errorf("PartyRepository.FinishMatch: %w", err)
	}
	defer tx.Rollback() //nolint:errcheck

	updated, err := tx.ExecContext(ctx, `
		UPDATE party_matches
		SET status = 'finished', winner_id = NULLIF($2, '')::uuid, chain = $3, ended_at = $4, bots = $5
		WHERE id = $1 AND status = 'active'`,
		res.MatchID, res.WinnerID, string(res.Chain), res.EndedAt, bots)
	if err != nil {
		return false, fmt.Errorf("PartyRepository.FinishMatch match: %w", err)
	}
	if n, err := updated.RowsAffected(); err != nil {
		return false, fmt.Errorf("PartyRepository.FinishMatch rows: %w", err)
	} else if n == 0 {
		return false, nil
	}

	players := slices.Clone(res.Players)
	slices.SortFunc(players, func(a, b PartyPlayerResult) int { return strings.Compare(a.UserID, b.UserID) })
	for _, p := range players {
		row, err := tx.ExecContext(ctx, `
			UPDATE party_match_players
			SET place = $3, final_count = $4, out_reason = NULLIF($5, ''), payout = $6, paid_at = now()
			WHERE match_id = $1 AND user_id = $2 AND paid_at IS NULL`,
			res.MatchID, p.UserID, p.Place, p.FinalCount, p.OutReason, p.Payout)
		if err != nil {
			return false, fmt.Errorf("PartyRepository.FinishMatch player: %w", err)
		}
		n, err := row.RowsAffected()
		if err != nil {
			return false, fmt.Errorf("PartyRepository.FinishMatch player rows: %w", err)
		}
		if n == 0 || p.Payout == 0 {
			continue
		}
		if _, err := tx.ExecContext(ctx,
			`UPDATE users SET coins = coins + $1 WHERE id = $2`, p.Payout, p.UserID); err != nil {
			return false, fmt.Errorf("PartyRepository.FinishMatch payout: %w", err)
		}
	}
	if err := tx.Commit(); err != nil {
		return false, fmt.Errorf("PartyRepository.FinishMatch commit: %w", err)
	}
	return true, nil
}

// AbandonActive marks every active match abandoned and gives the fees back. Run
// it only while no game can be running (at server start). One statement, so it
// is all or nothing.
func (r *PartyRepository) AbandonActive(ctx context.Context) (matches, coins int, err error) {
	err = r.db.QueryRowContext(ctx, `
		WITH gone AS (
			UPDATE party_matches SET status = 'abandoned', ended_at = now()
			WHERE status = 'active' RETURNING id
		), refunds AS (
			UPDATE party_match_players p SET payout = p.fee_paid, paid_at = now()
			FROM gone WHERE p.match_id = gone.id AND p.paid_at IS NULL
			RETURNING p.user_id, p.payout
		), totals AS (
			SELECT user_id, SUM(payout) AS coins FROM refunds GROUP BY user_id
		), credited AS (
			UPDATE users u SET coins = u.coins + t.coins FROM totals t WHERE u.id = t.user_id
			RETURNING u.id
		)
		SELECT (SELECT COUNT(*) FROM gone), (SELECT COALESCE(SUM(coins), 0)::bigint FROM totals)`,
	).Scan(&matches, &coins)
	if err != nil {
		return 0, 0, fmt.Errorf("PartyRepository.AbandonActive: %w", err)
	}
	return matches, coins, nil
}
