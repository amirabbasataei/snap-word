package repository

import (
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"strings"
	"time"
)

var ErrAdminPartyNotFound = errors.New("admin party match not found")

// AdminPartyListParams filters the group-room matches table. Zero values mean
// "any".
type AdminPartyListParams struct {
	Query      string // match id, or a player's username / id
	Mode       string // race | elimination
	Visibility string // public | private
	Status     string // active | finished | abandoned
	From, To   time.Time
	Page       int
	PageSize   int
}

// AdminPartyPlayer is one party_match_players row with the account's name.
type AdminPartyPlayer struct {
	UserID   string `json:"user_id"`
	Username string `json:"username"`
	Seat     int    `json:"seat"`
	// Place is nil for a player with no rank: a race leaver, or anybody in a match
	// that did not finish.
	Place      *int   `json:"place"`
	FinalCount *int   `json:"final_count"` // race only
	OutReason  string `json:"out_reason"`  // timeout | left | afk, or ""
	FeePaid    int    `json:"fee_paid"`
	// Payout is the prize, or the fee given back when the match was abandoned.
	Payout int        `json:"payout"`
	PaidAt *time.Time `json:"paid_at"`
}

// AdminPartyRow is one group-room match. The room's join code is deliberately
// never read: a private room's code is a key to it.
type AdminPartyRow struct {
	ID          string
	Mode        string
	Visibility  string
	Status      string
	EntryFee    int
	HostID      string
	HostName    string
	WinnerID    string
	WinnerName  string
	StartedAt   time.Time
	EndedAt     *time.Time
	ChainLength int
	Players     []AdminPartyPlayer
	Bots        []PartyBot
	Settings    json.RawMessage // only filled by PartyMatchDetail
	Chain       json.RawMessage // only filled by PartyMatchDetail
}

const adminPartySelect = `
SELECT m.id, m.mode, m.visibility, m.status, m.entry_fee,
       m.host_id::text, COALESCE(hu.username, ''),
       COALESCE(m.winner_id::text, ''), COALESCE(wu.username, ''),
       m.started_at, m.ended_at,
       CASE WHEN jsonb_typeof(m.chain) = 'array' THEN jsonb_array_length(m.chain) ELSE 0 END,
       p.players, m.bots,
       %s, %s
FROM party_matches m
LEFT JOIN users hu ON hu.id = m.host_id
LEFT JOIN users wu ON wu.id = m.winner_id
JOIN LATERAL (
  SELECT COALESCE(json_agg(json_build_object(
           'user_id', mp.user_id, 'username', COALESCE(u.username, ''), 'seat', mp.seat,
           'place', mp.place, 'final_count', mp.final_count, 'out_reason', COALESCE(mp.out_reason, ''),
           'fee_paid', mp.fee_paid, 'payout', mp.payout, 'paid_at', mp.paid_at)
         ORDER BY mp.place NULLS LAST, mp.seat), '[]'::json) AS players
  FROM party_match_players mp JOIN users u ON u.id = mp.user_id
  WHERE mp.match_id = m.id
) p ON true`

func scanAdminParty(row interface{ Scan(...any) error }) (*AdminPartyRow, error) {
	var (
		m             AdminPartyRow
		ended         sql.NullTime
		players, bots []byte
		settings, ch  []byte
	)
	if err := row.Scan(&m.ID, &m.Mode, &m.Visibility, &m.Status, &m.EntryFee, &m.HostID, &m.HostName,
		&m.WinnerID, &m.WinnerName, &m.StartedAt, &ended, &m.ChainLength, &players, &bots, &settings, &ch); err != nil {
		return nil, err
	}
	if ended.Valid {
		m.EndedAt = &ended.Time
	}
	if err := json.Unmarshal(players, &m.Players); err != nil {
		return nil, fmt.Errorf("decode players: %w", err)
	}
	if err := json.Unmarshal(bots, &m.Bots); err != nil {
		return nil, fmt.Errorf("decode bots: %w", err)
	}
	m.Settings, m.Chain = settings, ch
	return &m, nil
}

// ListPartyMatches returns one page of group-room matches (newest first) and
// the total count.
func (r *AdminRepository) ListPartyMatches(ctx context.Context, p AdminPartyListParams) ([]AdminPartyRow, int, error) {
	var (
		where []string
		args  []any
	)
	arg := func(v any) string {
		args = append(args, v)
		return fmt.Sprintf("$%d", len(args))
	}
	if p.Mode != "" {
		where = append(where, `m.mode = `+arg(p.Mode))
	}
	if p.Visibility != "" {
		where = append(where, `m.visibility = `+arg(p.Visibility))
	}
	if p.Status != "" {
		where = append(where, `m.status = `+arg(p.Status))
	}
	if p.Query != "" {
		like := arg("%" + escapeLike(p.Query) + "%")
		exact := arg(strings.ToLower(p.Query))
		where = append(where, `(m.id::text = `+exact+` OR EXISTS (
  SELECT 1 FROM party_match_players qp JOIN users qu ON qu.id = qp.user_id
  WHERE qp.match_id = m.id AND (qu.username ILIKE `+like+` OR qu.id::text = `+exact+`)))`)
	}
	if !p.From.IsZero() {
		where = append(where, `m.started_at >= `+arg(p.From))
	}
	if !p.To.IsZero() {
		where = append(where, `m.started_at < `+arg(p.To))
	}
	whereSQL := ""
	if len(where) > 0 {
		whereSQL = ` WHERE ` + strings.Join(where, " AND ")
	}

	var total int
	if err := r.db.QueryRowContext(ctx, `SELECT count(*) FROM party_matches m`+whereSQL, args...).Scan(&total); err != nil {
		return nil, 0, fmt.Errorf("AdminRepository.ListPartyMatches count: %w", err)
	}

	limit, offset := arg(p.PageSize), arg((p.Page-1)*p.PageSize)
	q := fmt.Sprintf(adminPartySelect, `NULL::jsonb`, `NULL::jsonb`) + whereSQL +
		` ORDER BY m.started_at DESC, m.id LIMIT ` + limit + ` OFFSET ` + offset
	rows, err := r.db.QueryContext(ctx, q, args...)
	if err != nil {
		return nil, 0, fmt.Errorf("AdminRepository.ListPartyMatches: %w", err)
	}
	defer rows.Close()

	out := []AdminPartyRow{}
	for rows.Next() {
		m, err := scanAdminParty(rows)
		if err != nil {
			return nil, 0, fmt.Errorf("AdminRepository.ListPartyMatches scan: %w", err)
		}
		out = append(out, *m)
	}
	return out, total, rows.Err()
}

// PartyMatchDetail returns one match with its settings and word chain.
func (r *AdminRepository) PartyMatchDetail(ctx context.Context, id string) (*AdminPartyRow, error) {
	q := fmt.Sprintf(adminPartySelect, `m.settings`, `m.chain`) + ` WHERE m.id = $1`
	m, err := scanAdminParty(r.db.QueryRowContext(ctx, q, id))
	if errors.Is(err, sql.ErrNoRows) {
		return nil, ErrAdminPartyNotFound
	}
	if err != nil {
		return nil, fmt.Errorf("AdminRepository.PartyMatchDetail: %w", err)
	}
	return m, nil
}
