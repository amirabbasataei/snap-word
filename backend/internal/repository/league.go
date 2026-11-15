package repository

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"time"
)

// League errors (service maps them to HTTP codes).
var (
	ErrLeagueNotFound   = errors.New("league edition not found")
	ErrLeagueFull       = errors.New("league is full")
	ErrLeagueClosed     = errors.New("league registration is closed")
	ErrLeagueNotEntered = errors.New("not registered in the league")
	ErrLeagueNotWaiting = errors.New("league is not full")
)

// League edition states.
const (
	LeagueScheduled = "scheduled"
	LeagueDrawn     = "drawn"
	LeagueRunning   = "running"
	LeagueFinished  = "finished"
	LeagueCancelled = "cancelled"
)

// Prize tiers.
const (
	LeagueTierChampion = "champion"
	LeagueTierFinalist = "finalist"
	LeagueTierSemi     = "semi_finalist"
)

// LeagueEdition is one row of league_editions.
type LeagueEdition struct {
	ID                    string
	Title                 string
	StartsAt              time.Time
	RegistrationOpensAt   *time.Time
	Capacity              int
	RoundMinutes          int
	NoShowMinutes         int
	ReminderMinutesBefore int
	DrawMinutesBefore     int
	PrizeChampionCoins    int
	PrizeChampionToman    int
	PrizeFinalistCoins    int
	PrizeSemiCoins        int
	PrizeSemiBadge        bool
	State                 string
	DrawnAt               *time.Time
	FinishedAt            *time.Time
	ChampionID            string
	RemindedRound         int
	CreatedBy             string
	CreatedAt             time.Time
}

// DrawAt is when seats close and the bracket is drawn.
func (e LeagueEdition) DrawAt() time.Time {
	return e.StartsAt.Add(-time.Duration(e.DrawMinutesBefore) * time.Minute)
}

// RoundStart is when round k (0-based) opens.
func (e LeagueEdition) RoundStart(k int) time.Time {
	return e.StartsAt.Add(time.Duration(k*e.RoundMinutes) * time.Minute)
}

// RoundEnd is when round k's window closes.
func (e LeagueEdition) RoundEnd(k int) time.Time {
	return e.RoundStart(k).Add(time.Duration(e.RoundMinutes) * time.Minute)
}

// LeagueSeat is a taken seat.
type LeagueSeat struct {
	Seat     int
	UserID   string
	Username string
}

// LeagueEntry is one player's row in an edition.
type LeagueEntry struct {
	Seat         int // 0 when on the waiting list
	Waiting      bool
	WaitingSince *time.Time
	Reminder     bool
}

// LeagueMatch is one of the 15 duels.
type LeagueMatch struct {
	Round     int
	Idx       int
	SlotA     string // "" until known
	SlotB     string
	RoomID    string
	WinnerID  string
	ScoreA    *int
	ScoreB    *int
	Result    string
	DecidedAt *time.Time
}

// Decided reports whether the duel has a winner.
func (m LeagueMatch) Decided() bool { return m.WinnerID != "" }

// Ready reports whether both players are known.
func (m LeagueMatch) Ready() bool { return m.SlotA != "" && m.SlotB != "" }

// LeaguePrize is one row of league_prizes.
type LeaguePrize struct {
	EditionID   string
	UserID      string
	Tier        string
	Coins       int
	ChargeToman int
	Badge       bool
	Claimed     bool
}

// LeagueEditionInput is what an admin sets on an edition.
type LeagueEditionInput struct {
	Title                 string
	StartsAt              time.Time
	RegistrationOpensAt   *time.Time
	RoundMinutes          int
	NoShowMinutes         int
	ReminderMinutesBefore int
	DrawMinutesBefore     int
	PrizeChampionCoins    int
	PrizeChampionToman    int
	PrizeFinalistCoins    int
	PrizeSemiCoins        int
	PrizeSemiBadge        bool
}

// LeagueRepository reads and writes the league tables. Every method that
// changes who sits where or who won takes the edition row `FOR UPDATE` first,
// so registration, the draw and progression of one edition never interleave.
type LeagueRepository struct {
	db *sql.DB
}

func NewLeagueRepository(db *sql.DB) *LeagueRepository { return &LeagueRepository{db: db} }

const leagueEditionColumns = `id, title, starts_at, registration_opens_at, capacity, round_minutes,
	no_show_minutes, reminder_minutes_before, draw_minutes_before, prize_champion_coins,
	prize_champion_toman, prize_finalist_coins, prize_semi_coins, prize_semi_badge, state,
	drawn_at, finished_at, COALESCE(champion_id::text, ''), reminded_round, created_by, created_at`

func scanLeagueEdition(row interface{ Scan(...any) error }) (*LeagueEdition, error) {
	var e LeagueEdition
	err := row.Scan(&e.ID, &e.Title, &e.StartsAt, &e.RegistrationOpensAt, &e.Capacity, &e.RoundMinutes,
		&e.NoShowMinutes, &e.ReminderMinutesBefore, &e.DrawMinutesBefore, &e.PrizeChampionCoins,
		&e.PrizeChampionToman, &e.PrizeFinalistCoins, &e.PrizeSemiCoins, &e.PrizeSemiBadge, &e.State,
		&e.DrawnAt, &e.FinishedAt, &e.ChampionID, &e.RemindedRound, &e.CreatedBy, &e.CreatedAt)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, ErrLeagueNotFound
	}
	return &e, err
}

func (r *LeagueRepository) CreateEdition(ctx context.Context, in LeagueEditionInput, createdBy string) (*LeagueEdition, error) {
	const q = `INSERT INTO league_editions
		(title, starts_at, registration_opens_at, round_minutes, no_show_minutes, reminder_minutes_before,
		 draw_minutes_before, prize_champion_coins, prize_champion_toman, prize_finalist_coins,
		 prize_semi_coins, prize_semi_badge, created_by)
		VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13)
		RETURNING ` + leagueEditionColumns
	e, err := scanLeagueEdition(r.db.QueryRowContext(ctx, q, in.Title, in.StartsAt, in.RegistrationOpensAt,
		in.RoundMinutes, in.NoShowMinutes, in.ReminderMinutesBefore, in.DrawMinutesBefore,
		in.PrizeChampionCoins, in.PrizeChampionToman, in.PrizeFinalistCoins, in.PrizeSemiCoins,
		in.PrizeSemiBadge, createdBy))
	if err != nil {
		return nil, fmt.Errorf("LeagueRepository.CreateEdition: %w", err)
	}
	return e, nil
}

// UpdateEdition changes an edition that has not been drawn yet.
func (r *LeagueRepository) UpdateEdition(ctx context.Context, id string, in LeagueEditionInput) (*LeagueEdition, error) {
	const q = `UPDATE league_editions SET title=$2, starts_at=$3, registration_opens_at=$4, round_minutes=$5,
		no_show_minutes=$6, reminder_minutes_before=$7, draw_minutes_before=$8, prize_champion_coins=$9,
		prize_champion_toman=$10, prize_finalist_coins=$11, prize_semi_coins=$12, prize_semi_badge=$13,
		updated_at=now()
		WHERE id=$1 AND state='scheduled'
		RETURNING ` + leagueEditionColumns
	e, err := scanLeagueEdition(r.db.QueryRowContext(ctx, q, id, in.Title, in.StartsAt, in.RegistrationOpensAt,
		in.RoundMinutes, in.NoShowMinutes, in.ReminderMinutesBefore, in.DrawMinutesBefore,
		in.PrizeChampionCoins, in.PrizeChampionToman, in.PrizeFinalistCoins, in.PrizeSemiCoins, in.PrizeSemiBadge))
	if errors.Is(err, ErrLeagueNotFound) {
		// Either no such edition or it is no longer editable.
		if _, gerr := r.GetEdition(ctx, id); gerr == nil {
			return nil, ErrLeagueClosed
		}
		return nil, ErrLeagueNotFound
	}
	if err != nil {
		return nil, fmt.Errorf("LeagueRepository.UpdateEdition: %w", err)
	}
	return e, nil
}

// CancelEdition cancels an edition that has not finished. Idempotent.
func (r *LeagueRepository) CancelEdition(ctx context.Context, id string) (*LeagueEdition, error) {
	const q = `UPDATE league_editions SET state='cancelled', updated_at=now()
		WHERE id=$1 AND state IN ('scheduled','drawn','running')
		RETURNING ` + leagueEditionColumns
	e, err := scanLeagueEdition(r.db.QueryRowContext(ctx, q, id))
	if errors.Is(err, ErrLeagueNotFound) {
		return r.GetEdition(ctx, id)
	}
	if err != nil {
		return nil, fmt.Errorf("LeagueRepository.CancelEdition: %w", err)
	}
	return e, nil
}

func (r *LeagueRepository) GetEdition(ctx context.Context, id string) (*LeagueEdition, error) {
	e, err := scanLeagueEdition(r.db.QueryRowContext(ctx,
		`SELECT `+leagueEditionColumns+` FROM league_editions WHERE id=$1`, id))
	if err != nil && !errors.Is(err, ErrLeagueNotFound) {
		return nil, fmt.Errorf("LeagueRepository.GetEdition: %w", err)
	}
	return e, err
}

func (r *LeagueRepository) ListEditions(ctx context.Context, limit int) ([]LeagueEdition, error) {
	rows, err := r.db.QueryContext(ctx,
		`SELECT `+leagueEditionColumns+` FROM league_editions ORDER BY starts_at DESC LIMIT $1`, limit)
	if err != nil {
		return nil, fmt.Errorf("LeagueRepository.ListEditions: %w", err)
	}
	defer rows.Close()
	return scanEditions(rows)
}

func scanEditions(rows *sql.Rows) ([]LeagueEdition, error) {
	out := []LeagueEdition{}
	for rows.Next() {
		e, err := scanLeagueEdition(rows)
		if err != nil {
			return nil, fmt.Errorf("scan league edition: %w", err)
		}
		out = append(out, *e)
	}
	return out, rows.Err()
}

// ActiveEditions lists editions the ticker has to look after.
func (r *LeagueRepository) ActiveEditions(ctx context.Context) ([]LeagueEdition, error) {
	rows, err := r.db.QueryContext(ctx,
		`SELECT `+leagueEditionColumns+` FROM league_editions
		 WHERE state IN ('scheduled','drawn','running') ORDER BY starts_at`)
	if err != nil {
		return nil, fmt.Errorf("LeagueRepository.ActiveEditions: %w", err)
	}
	defer rows.Close()
	return scanEditions(rows)
}

// CurrentEdition is the edition the app shows: the earliest one still to be
// played that is already visible; else the latest finished one (within
// `finishedFor`, or any in which userID still holds an unclaimed prize).
func (r *LeagueRepository) CurrentEdition(ctx context.Context, userID string, now time.Time, finishedFor time.Duration) (*LeagueEdition, error) {
	e, err := scanLeagueEdition(r.db.QueryRowContext(ctx,
		`SELECT `+leagueEditionColumns+` FROM league_editions
		 WHERE state IN ('scheduled','drawn','running')
		   AND (registration_opens_at IS NULL OR registration_opens_at <= $1)
		 ORDER BY starts_at LIMIT 1`, now))
	if err == nil || !errors.Is(err, ErrLeagueNotFound) {
		return e, err
	}
	// A guest (userID "") has no prize to wait for.
	e, err = scanLeagueEdition(r.db.QueryRowContext(ctx,
		`SELECT `+leagueEditionColumns+` FROM league_editions le
		 WHERE le.state = 'finished'
		   AND (le.finished_at >= $1 OR ($2 <> '' AND EXISTS (
		        SELECT 1 FROM league_prizes p
		        WHERE p.edition_id = le.id AND p.user_id::text = $2 AND p.claimed_at IS NULL)))
		 ORDER BY le.finished_at DESC LIMIT 1`, now.Add(-finishedFor), userID))
	return e, err
}

// ─── registration ──────────────────────────────────────────────────────────

func (r *LeagueRepository) lockEdition(ctx context.Context, tx *sql.Tx, id string) (*LeagueEdition, error) {
	return scanLeagueEdition(tx.QueryRowContext(ctx,
		`SELECT `+leagueEditionColumns+` FROM league_editions WHERE id=$1 FOR UPDATE`, id))
}

func (r *LeagueRepository) inTx(ctx context.Context, fn func(tx *sql.Tx) error) error {
	tx, err := r.db.BeginTx(ctx, nil)
	if err != nil {
		return fmt.Errorf("begin: %w", err)
	}
	defer tx.Rollback() //nolint:errcheck
	if err := fn(tx); err != nil {
		return err
	}
	return tx.Commit()
}

// freeSeat is the lowest unused seat number, or 0 when all are taken.
func freeSeat(ctx context.Context, tx *sql.Tx, editionID string, capacity int) (int, error) {
	var seat int
	err := tx.QueryRowContext(ctx, `
		SELECT s FROM generate_series(1, $2::int) s
		WHERE NOT EXISTS (SELECT 1 FROM league_entries WHERE edition_id=$1 AND seat=s)
		ORDER BY s LIMIT 1`, editionID, capacity).Scan(&seat)
	if errors.Is(err, sql.ErrNoRows) {
		return 0, nil
	}
	return seat, err
}

// Register gives userID a seat. Idempotent for a seat holder. A waiting-list
// player takes a free seat the same way (their waiting row becomes the seat).
// Fails with ErrLeagueFull when every seat is taken and ErrLeagueClosed once
// the draw time has passed.
func (r *LeagueRepository) Register(ctx context.Context, editionID, userID string, now time.Time) (seat int, err error) {
	err = r.inTx(ctx, func(tx *sql.Tx) error {
		e, err := r.lockEdition(ctx, tx, editionID)
		if err != nil {
			return err
		}
		if e.State != LeagueScheduled || !now.Before(e.DrawAt()) {
			return ErrLeagueClosed
		}
		var cur sql.NullInt64
		qerr := tx.QueryRowContext(ctx,
			`SELECT seat FROM league_entries WHERE edition_id=$1 AND user_id=$2`, editionID, userID).Scan(&cur)
		hasRow := qerr == nil
		if qerr != nil && !errors.Is(qerr, sql.ErrNoRows) {
			return qerr
		}
		if hasRow && cur.Valid {
			seat = int(cur.Int64)
			return nil
		}
		free, err := freeSeat(ctx, tx, editionID, e.Capacity)
		if err != nil {
			return err
		}
		if free == 0 {
			return ErrLeagueFull
		}
		// A seat is free while others wait only for the moment between a
		// cancel and its promotion (same transaction), so no queue-jumping.
		if hasRow {
			_, err = tx.ExecContext(ctx,
				`UPDATE league_entries SET seat=$3, waiting_since=NULL WHERE edition_id=$1 AND user_id=$2`,
				editionID, userID, free)
		} else {
			_, err = tx.ExecContext(ctx,
				`INSERT INTO league_entries (edition_id, user_id, seat) VALUES ($1,$2,$3)`, editionID, userID, free)
		}
		seat = free
		return err
	})
	return seat, err
}

// Cancel gives the seat (or the waiting-list place) back. When a seat is
// freed the player who has waited longest is moved in; their id is returned
// ("" when nobody was promoted). Idempotent.
func (r *LeagueRepository) Cancel(ctx context.Context, editionID, userID string, now time.Time) (promoted string, err error) {
	err = r.inTx(ctx, func(tx *sql.Tx) error {
		e, err := r.lockEdition(ctx, tx, editionID)
		if err != nil {
			return err
		}
		if e.State != LeagueScheduled || !now.Before(e.DrawAt()) {
			return ErrLeagueClosed
		}
		var seat sql.NullInt64
		qerr := tx.QueryRowContext(ctx,
			`DELETE FROM league_entries WHERE edition_id=$1 AND user_id=$2 RETURNING seat`, editionID, userID).Scan(&seat)
		if errors.Is(qerr, sql.ErrNoRows) || (qerr == nil && !seat.Valid) {
			return nil // not registered, or only left the waiting list
		}
		if qerr != nil {
			return qerr
		}
		qerr = tx.QueryRowContext(ctx, `
			UPDATE league_entries SET seat=$2, waiting_since=NULL
			WHERE (edition_id, user_id) = (
				SELECT edition_id, user_id FROM league_entries
				WHERE edition_id=$1 AND waiting_since IS NOT NULL
				ORDER BY waiting_since, user_id LIMIT 1)
			RETURNING user_id`, editionID, seat.Int64).Scan(&promoted)
		if errors.Is(qerr, sql.ErrNoRows) {
			return nil
		}
		return qerr
	})
	return promoted, err
}

// JoinWaiting puts userID on the waiting list. Only a full league has one;
// a seat holder cannot also wait. Idempotent.
func (r *LeagueRepository) JoinWaiting(ctx context.Context, editionID, userID string, now time.Time) error {
	return r.inTx(ctx, func(tx *sql.Tx) error {
		e, err := r.lockEdition(ctx, tx, editionID)
		if err != nil {
			return err
		}
		if e.State != LeagueScheduled || !now.Before(e.DrawAt()) {
			return ErrLeagueClosed
		}
		var exists bool
		if err := tx.QueryRowContext(ctx,
			`SELECT EXISTS (SELECT 1 FROM league_entries WHERE edition_id=$1 AND user_id=$2)`,
			editionID, userID).Scan(&exists); err != nil {
			return err
		}
		if exists {
			return nil
		}
		free, err := freeSeat(ctx, tx, editionID, e.Capacity)
		if err != nil {
			return err
		}
		if free != 0 {
			return ErrLeagueNotWaiting
		}
		_, err = tx.ExecContext(ctx,
			`INSERT INTO league_entries (edition_id, user_id, waiting_since) VALUES ($1,$2,now())`, editionID, userID)
		return err
	})
}

// SetReminder flips the round-reminder opt-in of a seat holder.
func (r *LeagueRepository) SetReminder(ctx context.Context, editionID, userID string, on bool) error {
	res, err := r.db.ExecContext(ctx,
		`UPDATE league_entries SET reminder=$3 WHERE edition_id=$1 AND user_id=$2 AND seat IS NOT NULL`,
		editionID, userID, on)
	if err != nil {
		return fmt.Errorf("LeagueRepository.SetReminder: %w", err)
	}
	if n, _ := res.RowsAffected(); n == 0 {
		return ErrLeagueNotEntered
	}
	return nil
}

// Seats lists the taken seats in seat order.
func (r *LeagueRepository) Seats(ctx context.Context, editionID string) ([]LeagueSeat, error) {
	rows, err := r.db.QueryContext(ctx, `
		SELECT e.seat, e.user_id, COALESCE(u.username, '')
		FROM league_entries e JOIN users u ON u.id = e.user_id
		WHERE e.edition_id=$1 AND e.seat IS NOT NULL ORDER BY e.seat`, editionID)
	if err != nil {
		return nil, fmt.Errorf("LeagueRepository.Seats: %w", err)
	}
	defer rows.Close()
	out := []LeagueSeat{}
	for rows.Next() {
		var s LeagueSeat
		if err := rows.Scan(&s.Seat, &s.UserID, &s.Username); err != nil {
			return nil, err
		}
		out = append(out, s)
	}
	return out, rows.Err()
}

func (r *LeagueRepository) WaitingCount(ctx context.Context, editionID string) (int, error) {
	var n int
	err := r.db.QueryRowContext(ctx,
		`SELECT count(*) FROM league_entries WHERE edition_id=$1 AND waiting_since IS NOT NULL`, editionID).Scan(&n)
	return n, err
}

// Entry returns the player's row, or nil when they have none.
func (r *LeagueRepository) Entry(ctx context.Context, editionID, userID string) (*LeagueEntry, error) {
	if userID == "" {
		return nil, nil
	}
	var seat sql.NullInt64
	var e LeagueEntry
	err := r.db.QueryRowContext(ctx,
		`SELECT seat, waiting_since, reminder FROM league_entries WHERE edition_id=$1 AND user_id=$2`,
		editionID, userID).Scan(&seat, &e.WaitingSince, &e.Reminder)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, nil
	}
	if err != nil {
		return nil, fmt.Errorf("LeagueRepository.Entry: %w", err)
	}
	e.Seat = int(seat.Int64)
	e.Waiting = e.WaitingSince != nil
	return &e, nil
}

// ─── draw ──────────────────────────────────────────────────────────────────

// DrawOutcome is what Draw did.
type DrawOutcome struct {
	Drawn     bool     // the bracket was made now
	Cancelled bool     // too few players: the edition was cancelled now
	Players   []string // the 16 in bracket order when Drawn
	Waiting   []string // waiting-list players (to be told the league is full/cancelled)
}

// Draw makes the bracket of a scheduled edition whose draw time has come:
// `shuffle` orders the seated players, round 0 gets the 8 pairings, rounds
// 1–3 get empty matches. With fewer than `capacity` seats the edition is
// cancelled instead. Idempotent: only the call that finds the edition still
// `scheduled` does anything.
func (r *LeagueRepository) Draw(ctx context.Context, editionID string, now time.Time, shuffle func(ids []string)) (DrawOutcome, error) {
	var out DrawOutcome
	err := r.inTx(ctx, func(tx *sql.Tx) error {
		e, err := r.lockEdition(ctx, tx, editionID)
		if err != nil {
			return err
		}
		if e.State != LeagueScheduled || now.Before(e.DrawAt()) {
			return nil
		}
		rows, err := tx.QueryContext(ctx,
			`SELECT user_id FROM league_entries WHERE edition_id=$1 AND seat IS NOT NULL ORDER BY seat`, editionID)
		if err != nil {
			return err
		}
		var ids []string
		for rows.Next() {
			var id string
			if err := rows.Scan(&id); err != nil {
				rows.Close()
				return err
			}
			ids = append(ids, id)
		}
		rows.Close()
		if err := rows.Err(); err != nil {
			return err
		}
		wrows, err := tx.QueryContext(ctx,
			`SELECT user_id FROM league_entries WHERE edition_id=$1 AND waiting_since IS NOT NULL`, editionID)
		if err != nil {
			return err
		}
		for wrows.Next() {
			var id string
			if err := wrows.Scan(&id); err != nil {
				wrows.Close()
				return err
			}
			out.Waiting = append(out.Waiting, id)
		}
		wrows.Close()

		if len(ids) < e.Capacity {
			if _, err := tx.ExecContext(ctx,
				`UPDATE league_editions SET state='cancelled', updated_at=now() WHERE id=$1`, editionID); err != nil {
				return err
			}
			out.Cancelled = true
			out.Players = ids
			return nil
		}
		shuffle(ids)
		for round, count := 0, 8; round < 4; round, count = round+1, count/2 {
			for j := 0; j < count; j++ {
				if round == 0 {
					_, err = tx.ExecContext(ctx,
						`INSERT INTO league_matches (edition_id, round, idx, slot_a, slot_b) VALUES ($1,0,$2,$3,$4)`,
						editionID, j, ids[2*j], ids[2*j+1])
				} else {
					_, err = tx.ExecContext(ctx,
						`INSERT INTO league_matches (edition_id, round, idx) VALUES ($1,$2,$3)`, editionID, round, j)
				}
				if err != nil {
					return err
				}
			}
		}
		if _, err := tx.ExecContext(ctx,
			`UPDATE league_editions SET state='drawn', drawn_at=$2, updated_at=now() WHERE id=$1`, editionID, now); err != nil {
			return err
		}
		out.Drawn = true
		out.Players = ids
		return nil
	})
	return out, err
}

// MarkRunning moves a drawn edition to running (the first round opened).
func (r *LeagueRepository) MarkRunning(ctx context.Context, editionID string) error {
	_, err := r.db.ExecContext(ctx,
		`UPDATE league_editions SET state='running', updated_at=now() WHERE id=$1 AND state='drawn'`, editionID)
	return err
}

// ─── bracket ───────────────────────────────────────────────────────────────

const leagueMatchColumns = `round, idx, COALESCE(slot_a::text,''), COALESCE(slot_b::text,''), room_id::text,
	COALESCE(winner_id::text,''), score_a, score_b, COALESCE(result,''), decided_at`

func scanLeagueMatch(row interface{ Scan(...any) error }) (LeagueMatch, error) {
	var m LeagueMatch
	err := row.Scan(&m.Round, &m.Idx, &m.SlotA, &m.SlotB, &m.RoomID, &m.WinnerID, &m.ScoreA, &m.ScoreB, &m.Result, &m.DecidedAt)
	return m, err
}

// Matches returns the edition's duels ordered by round, then index.
func (r *LeagueRepository) Matches(ctx context.Context, editionID string) ([]LeagueMatch, error) {
	rows, err := r.db.QueryContext(ctx,
		`SELECT `+leagueMatchColumns+` FROM league_matches WHERE edition_id=$1 ORDER BY round, idx`, editionID)
	if err != nil {
		return nil, fmt.Errorf("LeagueRepository.Matches: %w", err)
	}
	defer rows.Close()
	out := []LeagueMatch{}
	for rows.Next() {
		m, err := scanLeagueMatch(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, m)
	}
	return out, rows.Err()
}

// MatchByRoom finds the duel played in a room.
func (r *LeagueRepository) MatchByRoom(ctx context.Context, roomID string) (editionID string, m LeagueMatch, err error) {
	row := r.db.QueryRowContext(ctx,
		`SELECT edition_id::text, `+leagueMatchColumns+` FROM league_matches WHERE room_id::text=$1`, roomID)
	var ed string
	var mm LeagueMatch
	err = row.Scan(&ed, &mm.Round, &mm.Idx, &mm.SlotA, &mm.SlotB, &mm.RoomID, &mm.WinnerID, &mm.ScoreA, &mm.ScoreB, &mm.Result, &mm.DecidedAt)
	if errors.Is(err, sql.ErrNoRows) {
		return "", LeagueMatch{}, ErrLeagueNotFound
	}
	return ed, mm, err
}

// ResultInput is a duel's outcome.
type ResultInput struct {
	EditionID string
	Round     int
	Idx       int
	WinnerID  string
	ScoreA    *int
	ScoreB    *int
	Result    string // played | no_show | forfeit | timeout
}

// ResultOutcome is what ApplyResult did.
type ResultOutcome struct {
	Applied  bool // this call decided the duel (false: already decided, nothing changed)
	Finished bool // the final was decided by this call
	Prizes   []LeaguePrize
}

// ApplyResult records a duel's winner exactly once and advances the bracket:
// the winner takes their slot in the next round, and the final's winner ends
// the edition and creates the prizes. The edition row lock serialises
// concurrent results; the `winner_id IS NULL` guard makes a replay a no-op.
func (r *LeagueRepository) ApplyResult(ctx context.Context, in ResultInput, now time.Time) (ResultOutcome, error) {
	var out ResultOutcome
	err := r.inTx(ctx, func(tx *sql.Tx) error {
		e, err := r.lockEdition(ctx, tx, in.EditionID)
		if err != nil {
			return err
		}
		if e.State != LeagueDrawn && e.State != LeagueRunning {
			return nil
		}
		res, err := tx.ExecContext(ctx, `
			UPDATE league_matches SET winner_id=$4, score_a=$5, score_b=$6, result=$7, decided_at=$8
			WHERE edition_id=$1 AND round=$2 AND idx=$3 AND winner_id IS NULL
			  AND slot_a IS NOT NULL AND slot_b IS NOT NULL AND ($4::uuid = slot_a OR $4::uuid = slot_b)`,
			in.EditionID, in.Round, in.Idx, in.WinnerID, in.ScoreA, in.ScoreB, in.Result, now)
		if err != nil {
			return err
		}
		if n, _ := res.RowsAffected(); n == 0 {
			return nil
		}
		out.Applied = true

		if in.Round < 3 {
			col := "slot_a"
			if in.Idx%2 == 1 {
				col = "slot_b"
			}
			_, err = tx.ExecContext(ctx,
				`UPDATE league_matches SET `+col+`=$4 WHERE edition_id=$1 AND round=$2 AND idx=$3`,
				in.EditionID, in.Round+1, in.Idx/2, in.WinnerID)
			return err
		}

		// The final: crown the champion and create the prizes.
		if _, err := tx.ExecContext(ctx,
			`UPDATE league_editions SET state='finished', finished_at=$2, champion_id=$3, updated_at=now() WHERE id=$1`,
			in.EditionID, now, in.WinnerID); err != nil {
			return err
		}
		out.Finished = true
		var finalist string
		if err := tx.QueryRowContext(ctx, `
			SELECT CASE WHEN slot_a = winner_id THEN slot_b ELSE slot_a END::text
			FROM league_matches WHERE edition_id=$1 AND round=3 AND idx=0`, in.EditionID).Scan(&finalist); err != nil {
			return err
		}
		out.Prizes = []LeaguePrize{
			{EditionID: in.EditionID, UserID: in.WinnerID, Tier: LeagueTierChampion,
				Coins: e.PrizeChampionCoins, ChargeToman: e.PrizeChampionToman, Badge: true},
			{EditionID: in.EditionID, UserID: finalist, Tier: LeagueTierFinalist, Coins: e.PrizeFinalistCoins},
		}
		semis, err := tx.QueryContext(ctx, `
			SELECT CASE WHEN slot_a = winner_id THEN slot_b ELSE slot_a END::text
			FROM league_matches WHERE edition_id=$1 AND round=2 ORDER BY idx`, in.EditionID)
		if err != nil {
			return err
		}
		for semis.Next() {
			var id string
			if err := semis.Scan(&id); err != nil {
				semis.Close()
				return err
			}
			out.Prizes = append(out.Prizes, LeaguePrize{EditionID: in.EditionID, UserID: id,
				Tier: LeagueTierSemi, Coins: e.PrizeSemiCoins, Badge: e.PrizeSemiBadge})
		}
		semis.Close()
		for _, p := range out.Prizes {
			if _, err := tx.ExecContext(ctx, `
				INSERT INTO league_prizes (edition_id, user_id, tier, coins, charge_toman, badge)
				VALUES ($1,$2,$3,$4,$5,$6) ON CONFLICT DO NOTHING`,
				p.EditionID, p.UserID, p.Tier, p.Coins, p.ChargeToman, p.Badge); err != nil {
				return err
			}
		}
		return nil
	})
	return out, err
}

// ─── prizes ────────────────────────────────────────────────────────────────

// Prize returns the player's prize in an edition, or nil.
func (r *LeagueRepository) Prize(ctx context.Context, editionID, userID string) (*LeaguePrize, error) {
	if userID == "" {
		return nil, nil
	}
	var p LeaguePrize
	err := r.db.QueryRowContext(ctx, `
		SELECT edition_id::text, user_id::text, tier, coins, charge_toman, badge, claimed_at IS NOT NULL
		FROM league_prizes WHERE edition_id=$1 AND user_id=$2`, editionID, userID).
		Scan(&p.EditionID, &p.UserID, &p.Tier, &p.Coins, &p.ChargeToman, &p.Badge, &p.Claimed)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, nil
	}
	if err != nil {
		return nil, fmt.Errorf("LeagueRepository.Prize: %w", err)
	}
	return &p, nil
}

// ClaimPrize atomically marks the prize claimed and credits its coins in one
// statement. Returns the coins, or ErrLeagueNotFound when there is nothing to
// claim (no prize, or already claimed).
func (r *LeagueRepository) ClaimPrize(ctx context.Context, editionID, userID string) (int, error) {
	const q = `
		WITH c AS (
			UPDATE league_prizes SET claimed_at = now()
			WHERE edition_id=$1 AND user_id=$2 AND claimed_at IS NULL
			RETURNING coins, user_id
		)
		UPDATE users SET coins = users.coins + c.coins FROM c
		WHERE users.id = c.user_id RETURNING c.coins`
	var coins int
	err := r.db.QueryRowContext(ctx, q, editionID, userID).Scan(&coins)
	if errors.Is(err, sql.ErrNoRows) {
		return 0, ErrLeagueNotFound
	}
	if err != nil {
		return 0, fmt.Errorf("LeagueRepository.ClaimPrize: %w", err)
	}
	return coins, nil
}

// UnsettledPrizes lists prizes that were not paid out yet and go through the
// reward inbox (everything except the champion's), so the ticker can heal a
// crash between creating them and creating the inbox rows.
func (r *LeagueRepository) UnsettledPrizes(ctx context.Context) ([]LeaguePrize, error) {
	rows, err := r.db.QueryContext(ctx, `
		SELECT edition_id::text, user_id::text, tier, coins, charge_toman, badge, FALSE
		FROM league_prizes WHERE claimed_at IS NULL AND tier <> 'champion'`)
	if err != nil {
		return nil, fmt.Errorf("LeagueRepository.UnsettledPrizes: %w", err)
	}
	defer rows.Close()
	var out []LeaguePrize
	for rows.Next() {
		var p LeaguePrize
		if err := rows.Scan(&p.EditionID, &p.UserID, &p.Tier, &p.Coins, &p.ChargeToman, &p.Badge, &p.Claimed); err != nil {
			return nil, err
		}
		out = append(out, p)
	}
	return out, rows.Err()
}

// SettlePrize marks a prize as handled by the reward inbox.
func (r *LeagueRepository) SettlePrize(ctx context.Context, editionID, userID string) error {
	_, err := r.db.ExecContext(ctx,
		`UPDATE league_prizes SET claimed_at=now() WHERE edition_id=$1 AND user_id=$2 AND claimed_at IS NULL`,
		editionID, userID)
	return err
}

// ─── reminders and notifications ───────────────────────────────────────────

// ClaimReminder records that round's reminder is being sent; true only for the
// first caller, so a round is announced once.
func (r *LeagueRepository) ClaimReminder(ctx context.Context, editionID string, round int) (bool, error) {
	res, err := r.db.ExecContext(ctx,
		`UPDATE league_editions SET reminded_round=$2 WHERE id=$1 AND reminded_round < $2`, editionID, round)
	if err != nil {
		return false, err
	}
	n, _ := res.RowsAffected()
	return n > 0, nil
}

// ReminderRecipients are the opted-in seat holders who are still in the
// running (they have not lost a duel).
func (r *LeagueRepository) ReminderRecipients(ctx context.Context, editionID string) ([]string, error) {
	rows, err := r.db.QueryContext(ctx, `
		SELECT e.user_id::text FROM league_entries e
		WHERE e.edition_id=$1 AND e.seat IS NOT NULL AND e.reminder
		  AND NOT EXISTS (
		        SELECT 1 FROM league_matches m
		        WHERE m.edition_id=e.edition_id AND m.winner_id IS NOT NULL AND m.winner_id <> e.user_id
		          AND (m.slot_a=e.user_id OR m.slot_b=e.user_id))`, editionID)
	if err != nil {
		return nil, fmt.Errorf("LeagueRepository.ReminderRecipients: %w", err)
	}
	defer rows.Close()
	var out []string
	for rows.Next() {
		var id string
		if err := rows.Scan(&id); err != nil {
			return nil, err
		}
		out = append(out, id)
	}
	return out, rows.Err()
}

// Participants are the users who hold a seat, or sit in the bracket.
func (r *LeagueRepository) Participants(ctx context.Context, editionID string) ([]string, error) {
	rows, err := r.db.QueryContext(ctx,
		`SELECT user_id::text FROM league_entries WHERE edition_id=$1`, editionID)
	if err != nil {
		return nil, fmt.Errorf("LeagueRepository.Participants: %w", err)
	}
	defer rows.Close()
	var out []string
	for rows.Next() {
		var id string
		if err := rows.Scan(&id); err != nil {
			return nil, err
		}
		out = append(out, id)
	}
	return out, rows.Err()
}

// Seat returns each player's seat number in the edition (for tie-breaks).
func (r *LeagueRepository) SeatOf(ctx context.Context, editionID string, userIDs ...string) (map[string]int, error) {
	out := map[string]int{}
	for _, id := range userIDs {
		var seat sql.NullInt64
		err := r.db.QueryRowContext(ctx,
			`SELECT seat FROM league_entries WHERE edition_id=$1 AND user_id=$2`, editionID, id).Scan(&seat)
		if err != nil && !errors.Is(err, sql.ErrNoRows) {
			return nil, err
		}
		out[id] = int(seat.Int64)
	}
	return out, nil
}

// ─── admin reads ───────────────────────────────────────────────────────────

// LeagueAdminEntry is one row of league_entries with the player's identity,
// for the admin panel.
type LeagueAdminEntry struct {
	UserID       string
	Username     string
	Phone        string // "" for a username-only account
	Seat         int    // 0 on the waiting list
	WaitingSince *time.Time
	Reminder     bool
}

// AdminEntries lists the seat holders (in seat order) and then the waiting
// list (first come first).
func (r *LeagueRepository) AdminEntries(ctx context.Context, editionID string) ([]LeagueAdminEntry, error) {
	rows, err := r.db.QueryContext(ctx, `
		SELECT e.user_id::text, COALESCE(u.username,''), COALESCE(u.phone,''), COALESCE(e.seat,0), e.waiting_since, e.reminder
		FROM league_entries e JOIN users u ON u.id = e.user_id
		WHERE e.edition_id=$1
		ORDER BY (e.seat IS NULL), e.seat, e.waiting_since`, editionID)
	if err != nil {
		return nil, fmt.Errorf("LeagueRepository.AdminEntries: %w", err)
	}
	defer rows.Close()
	out := []LeagueAdminEntry{}
	for rows.Next() {
		var e LeagueAdminEntry
		if err := rows.Scan(&e.UserID, &e.Username, &e.Phone, &e.Seat, &e.WaitingSince, &e.Reminder); err != nil {
			return nil, fmt.Errorf("scan league entry: %w", err)
		}
		out = append(out, e)
	}
	return out, rows.Err()
}

// LeagueAdminPrize is a prize with the winner's identity and the state of the
// by-hand phone top-up.
type LeagueAdminPrize struct {
	UserID      string
	Username    string
	Phone       string
	Tier        string
	Coins       int
	ChargeToman int
	Badge       bool
	Claimed     bool
	TomanPaidAt *time.Time
	TomanPaidBy string
}

// AdminPrizes lists an edition's prizes, champion first.
func (r *LeagueRepository) AdminPrizes(ctx context.Context, editionID string) ([]LeagueAdminPrize, error) {
	rows, err := r.db.QueryContext(ctx, `
		SELECT p.user_id::text, COALESCE(u.username,''), COALESCE(u.phone,''), p.tier, p.coins, p.charge_toman,
		       p.badge, p.claimed_at IS NOT NULL, p.toman_paid_at, p.toman_paid_by
		FROM league_prizes p JOIN users u ON u.id = p.user_id
		WHERE p.edition_id=$1
		ORDER BY CASE p.tier WHEN 'champion' THEN 0 WHEN 'finalist' THEN 1 ELSE 2 END, u.username`, editionID)
	if err != nil {
		return nil, fmt.Errorf("LeagueRepository.AdminPrizes: %w", err)
	}
	defer rows.Close()
	out := []LeagueAdminPrize{}
	for rows.Next() {
		var p LeagueAdminPrize
		if err := rows.Scan(&p.UserID, &p.Username, &p.Phone, &p.Tier, &p.Coins, &p.ChargeToman,
			&p.Badge, &p.Claimed, &p.TomanPaidAt, &p.TomanPaidBy); err != nil {
			return nil, fmt.Errorf("scan league prize: %w", err)
		}
		out = append(out, p)
	}
	return out, rows.Err()
}

// MarkTomanPaid records that a prize's phone top-up was paid by hand. The
// first call stamps it; a repeat changes nothing. ErrLeagueNotFound when the
// player has no prize with a top-up in that edition.
func (r *LeagueRepository) MarkTomanPaid(ctx context.Context, editionID, userID, paidBy string) (*LeagueAdminPrize, error) {
	_, err := r.db.ExecContext(ctx, `
		UPDATE league_prizes SET toman_paid_at = now(), toman_paid_by = $3
		WHERE edition_id=$1 AND user_id=$2 AND charge_toman > 0 AND toman_paid_at IS NULL`, editionID, userID, paidBy)
	if err != nil {
		return nil, fmt.Errorf("LeagueRepository.MarkTomanPaid: %w", err)
	}
	ps, err := r.AdminPrizes(ctx, editionID)
	if err != nil {
		return nil, err
	}
	for i := range ps {
		if ps[i].UserID == userID && ps[i].ChargeToman > 0 {
			return &ps[i], nil
		}
	}
	return nil, ErrLeagueNotFound
}
