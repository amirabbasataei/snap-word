package repository

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"math/bits"
	"time"
)

// Tournament errors (service maps them to HTTP codes).
var (
	ErrTournamentNotFound   = errors.New("tournament edition not found")
	ErrTournamentFull       = errors.New("tournament is full")
	ErrTournamentClosed     = errors.New("tournament registration is closed")
	ErrTournamentNotEntered = errors.New("not registered in the tournament")
	ErrTournamentNotWaiting = errors.New("tournament is not full")
	// ErrTournamentCapacityTooSmall: more players are seated than the new capacity.
	ErrTournamentCapacityTooSmall = errors.New("more players are seated than the new capacity")
)

// Rounds is the number of knockout rounds of a draw of `capacity` players
// (a power of two): 16 → 4, 256 → 8.
func (e TournamentEdition) Rounds() int { return bits.Len(uint(e.Capacity)) - 1 }

// Tournament edition states.
const (
	TournamentScheduled = "scheduled"
	TournamentDrawn     = "drawn"
	TournamentRunning   = "running"
	TournamentFinished  = "finished"
	TournamentCancelled = "cancelled"
)

// Prize tiers.
const (
	TournamentTierChampion = "champion"
	TournamentTierFinalist = "finalist"
	TournamentTierSemi     = "semi_finalist"
)

// TournamentEdition is one row of tournament_editions.
type TournamentEdition struct {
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
	PrizeChampionDataGB   int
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
func (e TournamentEdition) DrawAt() time.Time {
	return e.StartsAt.Add(-time.Duration(e.DrawMinutesBefore) * time.Minute)
}

// RoundStart is when round k (0-based) opens.
func (e TournamentEdition) RoundStart(k int) time.Time {
	return e.StartsAt.Add(time.Duration(k*e.RoundMinutes) * time.Minute)
}

// RoundEnd is when round k's window closes.
func (e TournamentEdition) RoundEnd(k int) time.Time {
	return e.RoundStart(k).Add(time.Duration(e.RoundMinutes) * time.Minute)
}

// TournamentSeat is a taken seat.
type TournamentSeat struct {
	Seat     int
	UserID   string
	Username string
}

// TournamentEntry is one player's row in an edition.
type TournamentEntry struct {
	Seat         int // 0 when on the waiting list
	Waiting      bool
	WaitingSince *time.Time
	Reminder     bool
}

// TournamentMatch is one of the capacity − 1 duels.
type TournamentMatch struct {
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
func (m TournamentMatch) Decided() bool { return m.WinnerID != "" }

// Ready reports whether both players are known.
func (m TournamentMatch) Ready() bool { return m.SlotA != "" && m.SlotB != "" }

// TournamentPrize is one row of tournament_prizes.
type TournamentPrize struct {
	EditionID string
	UserID    string
	Tier      string
	Coins     int
	DataGB    int
	Badge     bool
	Claimed   bool
}

// TournamentEditionInput is what an admin sets on an edition.
type TournamentEditionInput struct {
	Title                 string
	StartsAt              time.Time
	RegistrationOpensAt   *time.Time
	Capacity              int // 0 means 16
	RoundMinutes          int
	NoShowMinutes         int
	ReminderMinutesBefore int
	DrawMinutesBefore     int
	PrizeChampionCoins    int
	PrizeChampionDataGB   int
	PrizeFinalistCoins    int
	PrizeSemiCoins        int
	PrizeSemiBadge        bool
}

func (in TournamentEditionInput) capacity() int {
	if in.Capacity == 0 {
		return 16
	}
	return in.Capacity
}

// TournamentRepository reads and writes the tournament tables. Every method that
// changes who sits where or who won takes the edition row `FOR UPDATE` first,
// so registration, the draw and progression of one edition never interleave.
type TournamentRepository struct {
	db *sql.DB
}

func NewTournamentRepository(db *sql.DB) *TournamentRepository { return &TournamentRepository{db: db} }

const tournamentEditionColumns = `id, title, starts_at, registration_opens_at, capacity, round_minutes,
	no_show_minutes, reminder_minutes_before, draw_minutes_before, prize_champion_coins,
	prize_champion_data_gb, prize_finalist_coins, prize_semi_coins, prize_semi_badge, state,
	drawn_at, finished_at, COALESCE(champion_id::text, ''), reminded_round, created_by, created_at`

func scanTournamentEdition(row interface{ Scan(...any) error }) (*TournamentEdition, error) {
	var e TournamentEdition
	err := row.Scan(&e.ID, &e.Title, &e.StartsAt, &e.RegistrationOpensAt, &e.Capacity, &e.RoundMinutes,
		&e.NoShowMinutes, &e.ReminderMinutesBefore, &e.DrawMinutesBefore, &e.PrizeChampionCoins,
		&e.PrizeChampionDataGB, &e.PrizeFinalistCoins, &e.PrizeSemiCoins, &e.PrizeSemiBadge, &e.State,
		&e.DrawnAt, &e.FinishedAt, &e.ChampionID, &e.RemindedRound, &e.CreatedBy, &e.CreatedAt)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, ErrTournamentNotFound
	}
	return &e, err
}

func (r *TournamentRepository) CreateEdition(ctx context.Context, in TournamentEditionInput, createdBy string) (*TournamentEdition, error) {
	const q = `INSERT INTO tournament_editions
		(title, starts_at, registration_opens_at, round_minutes, no_show_minutes, reminder_minutes_before,
		 draw_minutes_before, prize_champion_coins, prize_champion_data_gb, prize_finalist_coins,
		 prize_semi_coins, prize_semi_badge, created_by, capacity)
		VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14)
		RETURNING ` + tournamentEditionColumns
	e, err := scanTournamentEdition(r.db.QueryRowContext(ctx, q, in.Title, in.StartsAt, in.RegistrationOpensAt,
		in.RoundMinutes, in.NoShowMinutes, in.ReminderMinutesBefore, in.DrawMinutesBefore,
		in.PrizeChampionCoins, in.PrizeChampionDataGB, in.PrizeFinalistCoins, in.PrizeSemiCoins,
		in.PrizeSemiBadge, createdBy, in.capacity()))
	if err != nil {
		return nil, fmt.Errorf("TournamentRepository.CreateEdition: %w", err)
	}
	return e, nil
}

// UpdateEdition changes an edition that has not been drawn yet. A smaller
// capacity is refused while more players than that are seated; when they fit but
// someone sits above it, the seats are renumbered 1..n in their current order. A
// larger one moves the longest waiting players into the new seats (their ids
// are returned).
func (r *TournamentRepository) UpdateEdition(ctx context.Context, id string, in TournamentEditionInput) (e *TournamentEdition, promoted []string, err error) {
	const q = `UPDATE tournament_editions SET title=$2, starts_at=$3, registration_opens_at=$4, round_minutes=$5,
		no_show_minutes=$6, reminder_minutes_before=$7, draw_minutes_before=$8, prize_champion_coins=$9,
		prize_champion_data_gb=$10, prize_finalist_coins=$11, prize_semi_coins=$12, prize_semi_badge=$13,
		capacity=$14, updated_at=now()
		WHERE id=$1
		RETURNING ` + tournamentEditionColumns
	err = r.inTx(ctx, func(tx *sql.Tx) error {
		cur, err := r.lockEdition(ctx, tx, id)
		if err != nil {
			return err
		}
		if cur.State != TournamentScheduled {
			return ErrTournamentClosed
		}
		var seated, highest int
		if err := tx.QueryRowContext(ctx,
			`SELECT count(seat), COALESCE(max(seat), 0) FROM tournament_entries WHERE edition_id=$1`, id).Scan(&seated, &highest); err != nil {
			return err
		}
		if seated > in.capacity() {
			return ErrTournamentCapacityTooSmall
		}
		if highest > in.capacity() {
			if err := compactSeats(ctx, tx, id); err != nil {
				return err
			}
		}
		e, err = scanTournamentEdition(tx.QueryRowContext(ctx, q, id, in.Title, in.StartsAt, in.RegistrationOpensAt,
			in.RoundMinutes, in.NoShowMinutes, in.ReminderMinutesBefore, in.DrawMinutesBefore,
			in.PrizeChampionCoins, in.PrizeChampionDataGB, in.PrizeFinalistCoins, in.PrizeSemiCoins, in.PrizeSemiBadge,
			in.capacity()))
		if err != nil {
			return err
		}
		for {
			seat, err := freeSeat(ctx, tx, id, e.Capacity)
			if err != nil || seat == 0 {
				return err
			}
			var userID string
			err = tx.QueryRowContext(ctx, `
				UPDATE tournament_entries SET seat=$2, waiting_since=NULL
				WHERE (edition_id, user_id) = (
					SELECT edition_id, user_id FROM tournament_entries
					WHERE edition_id=$1 AND waiting_since IS NOT NULL
					ORDER BY waiting_since, user_id LIMIT 1)
				RETURNING user_id`, id, seat).Scan(&userID)
			if errors.Is(err, sql.ErrNoRows) {
				return nil
			}
			if err != nil {
				return err
			}
			promoted = append(promoted, userID)
		}
	})
	if errors.Is(err, ErrTournamentNotFound) || errors.Is(err, ErrTournamentClosed) || errors.Is(err, ErrTournamentCapacityTooSmall) {
		return nil, nil, err
	}
	if err != nil {
		return nil, nil, fmt.Errorf("TournamentRepository.UpdateEdition: %w", err)
	}
	return e, promoted, nil
}

// CancelEdition cancels an edition that has not finished. Idempotent.
func (r *TournamentRepository) CancelEdition(ctx context.Context, id string) (*TournamentEdition, error) {
	const q = `UPDATE tournament_editions SET state='cancelled', updated_at=now()
		WHERE id=$1 AND state IN ('scheduled','drawn','running')
		RETURNING ` + tournamentEditionColumns
	e, err := scanTournamentEdition(r.db.QueryRowContext(ctx, q, id))
	if errors.Is(err, ErrTournamentNotFound) {
		return r.GetEdition(ctx, id)
	}
	if err != nil {
		return nil, fmt.Errorf("TournamentRepository.CancelEdition: %w", err)
	}
	return e, nil
}

func (r *TournamentRepository) GetEdition(ctx context.Context, id string) (*TournamentEdition, error) {
	e, err := scanTournamentEdition(r.db.QueryRowContext(ctx,
		`SELECT `+tournamentEditionColumns+` FROM tournament_editions WHERE id=$1`, id))
	if err != nil && !errors.Is(err, ErrTournamentNotFound) {
		return nil, fmt.Errorf("TournamentRepository.GetEdition: %w", err)
	}
	return e, err
}

func (r *TournamentRepository) ListEditions(ctx context.Context, limit int) ([]TournamentEdition, error) {
	rows, err := r.db.QueryContext(ctx,
		`SELECT `+tournamentEditionColumns+` FROM tournament_editions ORDER BY starts_at DESC LIMIT $1`, limit)
	if err != nil {
		return nil, fmt.Errorf("TournamentRepository.ListEditions: %w", err)
	}
	defer rows.Close()
	return scanEditions(rows)
}

func scanEditions(rows *sql.Rows) ([]TournamentEdition, error) {
	out := []TournamentEdition{}
	for rows.Next() {
		e, err := scanTournamentEdition(rows)
		if err != nil {
			return nil, fmt.Errorf("scan tournament edition: %w", err)
		}
		out = append(out, *e)
	}
	return out, rows.Err()
}

// ActiveEditions lists editions the ticker has to look after.
func (r *TournamentRepository) ActiveEditions(ctx context.Context) ([]TournamentEdition, error) {
	rows, err := r.db.QueryContext(ctx,
		`SELECT `+tournamentEditionColumns+` FROM tournament_editions
		 WHERE state IN ('scheduled','drawn','running') ORDER BY starts_at`)
	if err != nil {
		return nil, fmt.Errorf("TournamentRepository.ActiveEditions: %w", err)
	}
	defer rows.Close()
	return scanEditions(rows)
}

// VisibleActive lists the editions players can see that are still to be
// played or being played, the earliest first.
func (r *TournamentRepository) VisibleActive(ctx context.Context, now time.Time) ([]TournamentEdition, error) {
	rows, err := r.db.QueryContext(ctx,
		`SELECT `+tournamentEditionColumns+` FROM tournament_editions
		 WHERE state IN ('scheduled','drawn','running')
		   AND (registration_opens_at IS NULL OR registration_opens_at <= $1)
		 ORDER BY starts_at`, now)
	if err != nil {
		return nil, fmt.Errorf("TournamentRepository.VisibleActive: %w", err)
	}
	defer rows.Close()
	return scanEditions(rows)
}

// Finished lists the latest finished editions, newest first.
func (r *TournamentRepository) Finished(ctx context.Context, limit int) ([]TournamentEdition, error) {
	rows, err := r.db.QueryContext(ctx,
		`SELECT `+tournamentEditionColumns+` FROM tournament_editions
		 WHERE state = 'finished' ORDER BY finished_at DESC LIMIT $1`, limit)
	if err != nil {
		return nil, fmt.Errorf("TournamentRepository.Finished: %w", err)
	}
	defer rows.Close()
	return scanEditions(rows)
}

// ─── registration ──────────────────────────────────────────────────────────

func (r *TournamentRepository) lockEdition(ctx context.Context, tx *sql.Tx, id string) (*TournamentEdition, error) {
	return scanTournamentEdition(tx.QueryRowContext(ctx,
		`SELECT `+tournamentEditionColumns+` FROM tournament_editions WHERE id=$1 FOR UPDATE`, id))
}

func (r *TournamentRepository) inTx(ctx context.Context, fn func(tx *sql.Tx) error) error {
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
		WHERE NOT EXISTS (SELECT 1 FROM tournament_entries WHERE edition_id=$1 AND seat=s)
		ORDER BY s LIMIT 1`, editionID, capacity).Scan(&seat)
	if errors.Is(err, sql.ErrNoRows) {
		return 0, nil
	}
	return seat, err
}

// compactSeats closes the gaps between the taken seats, keeping their order
// (the lower seat wins ties, so nobody may overtake anybody). Going up from the
// lowest, every target number is already free, so the unique index holds.
func compactSeats(ctx context.Context, tx *sql.Tx, editionID string) error {
	rows, err := tx.QueryContext(ctx,
		`SELECT seat FROM tournament_entries WHERE edition_id=$1 AND seat IS NOT NULL ORDER BY seat`, editionID)
	if err != nil {
		return err
	}
	var seats []int
	for rows.Next() {
		var s int
		if err := rows.Scan(&s); err != nil {
			rows.Close()
			return err
		}
		seats = append(seats, s)
	}
	rows.Close()
	if err := rows.Err(); err != nil {
		return err
	}
	for i, s := range seats {
		if s == i+1 {
			continue
		}
		if _, err := tx.ExecContext(ctx,
			`UPDATE tournament_entries SET seat=$3 WHERE edition_id=$1 AND seat=$2`, editionID, s, i+1); err != nil {
			return err
		}
	}
	return nil
}

// Register gives userID a seat. Idempotent for a seat holder. A waiting-list
// player takes a free seat the same way (their waiting row becomes the seat).
// Fails with ErrTournamentFull when every seat is taken and ErrTournamentClosed once
// the draw time has passed.
func (r *TournamentRepository) Register(ctx context.Context, editionID, userID string, now time.Time) (seat int, err error) {
	err = r.inTx(ctx, func(tx *sql.Tx) error {
		e, err := r.lockEdition(ctx, tx, editionID)
		if err != nil {
			return err
		}
		if e.State != TournamentScheduled || !now.Before(e.DrawAt()) {
			return ErrTournamentClosed
		}
		var cur sql.NullInt64
		qerr := tx.QueryRowContext(ctx,
			`SELECT seat FROM tournament_entries WHERE edition_id=$1 AND user_id=$2`, editionID, userID).Scan(&cur)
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
			return ErrTournamentFull
		}
		// A seat is free while others wait only for the moment between a
		// cancel and its promotion (same transaction), so no queue-jumping.
		if hasRow {
			_, err = tx.ExecContext(ctx,
				`UPDATE tournament_entries SET seat=$3, waiting_since=NULL WHERE edition_id=$1 AND user_id=$2`,
				editionID, userID, free)
		} else {
			_, err = tx.ExecContext(ctx,
				`INSERT INTO tournament_entries (edition_id, user_id, seat) VALUES ($1,$2,$3)`, editionID, userID, free)
		}
		seat = free
		return err
	})
	return seat, err
}

// Cancel gives the seat (or the waiting-list place) back. When a seat is
// freed the player who has waited longest is moved in; their id is returned
// ("" when nobody was promoted). Idempotent.
func (r *TournamentRepository) Cancel(ctx context.Context, editionID, userID string, now time.Time) (promoted string, err error) {
	err = r.inTx(ctx, func(tx *sql.Tx) error {
		e, err := r.lockEdition(ctx, tx, editionID)
		if err != nil {
			return err
		}
		if e.State != TournamentScheduled || !now.Before(e.DrawAt()) {
			return ErrTournamentClosed
		}
		var seat sql.NullInt64
		qerr := tx.QueryRowContext(ctx,
			`DELETE FROM tournament_entries WHERE edition_id=$1 AND user_id=$2 RETURNING seat`, editionID, userID).Scan(&seat)
		if errors.Is(qerr, sql.ErrNoRows) || (qerr == nil && !seat.Valid) {
			return nil // not registered, or only left the waiting list
		}
		if qerr != nil {
			return qerr
		}
		qerr = tx.QueryRowContext(ctx, `
			UPDATE tournament_entries SET seat=$2, waiting_since=NULL
			WHERE (edition_id, user_id) = (
				SELECT edition_id, user_id FROM tournament_entries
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

// JoinWaiting puts userID on the waiting list. Only a full tournament has one;
// a seat holder cannot also wait. Idempotent.
func (r *TournamentRepository) JoinWaiting(ctx context.Context, editionID, userID string, now time.Time) error {
	return r.inTx(ctx, func(tx *sql.Tx) error {
		e, err := r.lockEdition(ctx, tx, editionID)
		if err != nil {
			return err
		}
		if e.State != TournamentScheduled || !now.Before(e.DrawAt()) {
			return ErrTournamentClosed
		}
		var exists bool
		if err := tx.QueryRowContext(ctx,
			`SELECT EXISTS (SELECT 1 FROM tournament_entries WHERE edition_id=$1 AND user_id=$2)`,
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
			return ErrTournamentNotWaiting
		}
		_, err = tx.ExecContext(ctx,
			`INSERT INTO tournament_entries (edition_id, user_id, waiting_since) VALUES ($1,$2,now())`, editionID, userID)
		return err
	})
}

// SetReminder flips the round-reminder opt-in of a seat holder.
func (r *TournamentRepository) SetReminder(ctx context.Context, editionID, userID string, on bool) error {
	res, err := r.db.ExecContext(ctx,
		`UPDATE tournament_entries SET reminder=$3 WHERE edition_id=$1 AND user_id=$2 AND seat IS NOT NULL`,
		editionID, userID, on)
	if err != nil {
		return fmt.Errorf("TournamentRepository.SetReminder: %w", err)
	}
	if n, _ := res.RowsAffected(); n == 0 {
		return ErrTournamentNotEntered
	}
	return nil
}

// Seats lists the taken seats in seat order.
func (r *TournamentRepository) Seats(ctx context.Context, editionID string) ([]TournamentSeat, error) {
	rows, err := r.db.QueryContext(ctx, `
		SELECT e.seat, e.user_id, COALESCE(u.username, '')
		FROM tournament_entries e JOIN users u ON u.id = e.user_id
		WHERE e.edition_id=$1 AND e.seat IS NOT NULL ORDER BY e.seat`, editionID)
	if err != nil {
		return nil, fmt.Errorf("TournamentRepository.Seats: %w", err)
	}
	defer rows.Close()
	out := []TournamentSeat{}
	for rows.Next() {
		var s TournamentSeat
		if err := rows.Scan(&s.Seat, &s.UserID, &s.Username); err != nil {
			return nil, err
		}
		out = append(out, s)
	}
	return out, rows.Err()
}

func (r *TournamentRepository) WaitingCount(ctx context.Context, editionID string) (int, error) {
	var n int
	err := r.db.QueryRowContext(ctx,
		`SELECT count(*) FROM tournament_entries WHERE edition_id=$1 AND waiting_since IS NOT NULL`, editionID).Scan(&n)
	return n, err
}

// Entry returns the player's row, or nil when they have none.
func (r *TournamentRepository) Entry(ctx context.Context, editionID, userID string) (*TournamentEntry, error) {
	if userID == "" {
		return nil, nil
	}
	var seat sql.NullInt64
	var e TournamentEntry
	err := r.db.QueryRowContext(ctx,
		`SELECT seat, waiting_since, reminder FROM tournament_entries WHERE edition_id=$1 AND user_id=$2`,
		editionID, userID).Scan(&seat, &e.WaitingSince, &e.Reminder)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, nil
	}
	if err != nil {
		return nil, fmt.Errorf("TournamentRepository.Entry: %w", err)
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
	Players   []string // all of them, in bracket order when Drawn
	Waiting   []string // waiting-list players (to be told the tournament is full/cancelled)
}

// Draw makes the bracket of a scheduled edition whose draw time has come:
// `shuffle` orders the seated players, round 0 gets the capacity/2 pairings,
// later rounds get empty matches. With fewer than `capacity` seats the edition is
// cancelled instead. Idempotent: only the call that finds the edition still
// `scheduled` does anything.
func (r *TournamentRepository) Draw(ctx context.Context, editionID string, now time.Time, shuffle func(ids []string)) (DrawOutcome, error) {
	var out DrawOutcome
	err := r.inTx(ctx, func(tx *sql.Tx) error {
		e, err := r.lockEdition(ctx, tx, editionID)
		if err != nil {
			return err
		}
		if e.State != TournamentScheduled || now.Before(e.DrawAt()) {
			return nil
		}
		rows, err := tx.QueryContext(ctx,
			`SELECT user_id FROM tournament_entries WHERE edition_id=$1 AND seat IS NOT NULL ORDER BY seat`, editionID)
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
			`SELECT user_id FROM tournament_entries WHERE edition_id=$1 AND waiting_since IS NOT NULL`, editionID)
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
				`UPDATE tournament_editions SET state='cancelled', updated_at=now() WHERE id=$1`, editionID); err != nil {
				return err
			}
			out.Cancelled = true
			out.Players = ids
			return nil
		}
		shuffle(ids)
		for round, count := 0, e.Capacity/2; round < e.Rounds(); round, count = round+1, count/2 {
			for j := 0; j < count; j++ {
				if round == 0 {
					_, err = tx.ExecContext(ctx,
						`INSERT INTO tournament_matches (edition_id, round, idx, slot_a, slot_b) VALUES ($1,0,$2,$3,$4)`,
						editionID, j, ids[2*j], ids[2*j+1])
				} else {
					_, err = tx.ExecContext(ctx,
						`INSERT INTO tournament_matches (edition_id, round, idx) VALUES ($1,$2,$3)`, editionID, round, j)
				}
				if err != nil {
					return err
				}
			}
		}
		if _, err := tx.ExecContext(ctx,
			`UPDATE tournament_editions SET state='drawn', drawn_at=$2, updated_at=now() WHERE id=$1`, editionID, now); err != nil {
			return err
		}
		out.Drawn = true
		out.Players = ids
		return nil
	})
	return out, err
}

// MarkRunning moves a drawn edition to running (the first round opened).
func (r *TournamentRepository) MarkRunning(ctx context.Context, editionID string) error {
	_, err := r.db.ExecContext(ctx,
		`UPDATE tournament_editions SET state='running', updated_at=now() WHERE id=$1 AND state='drawn'`, editionID)
	return err
}

// ─── bracket ───────────────────────────────────────────────────────────────

const tournamentMatchColumns = `round, idx, COALESCE(slot_a::text,''), COALESCE(slot_b::text,''), room_id::text,
	COALESCE(winner_id::text,''), score_a, score_b, COALESCE(result,''), decided_at`

func scanTournamentMatch(row interface{ Scan(...any) error }) (TournamentMatch, error) {
	var m TournamentMatch
	err := row.Scan(&m.Round, &m.Idx, &m.SlotA, &m.SlotB, &m.RoomID, &m.WinnerID, &m.ScoreA, &m.ScoreB, &m.Result, &m.DecidedAt)
	return m, err
}

// Matches returns the edition's duels ordered by round, then index.
func (r *TournamentRepository) Matches(ctx context.Context, editionID string) ([]TournamentMatch, error) {
	rows, err := r.db.QueryContext(ctx,
		`SELECT `+tournamentMatchColumns+` FROM tournament_matches WHERE edition_id=$1 ORDER BY round, idx`, editionID)
	if err != nil {
		return nil, fmt.Errorf("TournamentRepository.Matches: %w", err)
	}
	defer rows.Close()
	out := []TournamentMatch{}
	for rows.Next() {
		m, err := scanTournamentMatch(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, m)
	}
	return out, rows.Err()
}

// MatchByRoom finds the duel played in a room.
func (r *TournamentRepository) MatchByRoom(ctx context.Context, roomID string) (editionID string, m TournamentMatch, err error) {
	row := r.db.QueryRowContext(ctx,
		`SELECT edition_id::text, `+tournamentMatchColumns+` FROM tournament_matches WHERE room_id::text=$1`, roomID)
	var ed string
	var mm TournamentMatch
	err = row.Scan(&ed, &mm.Round, &mm.Idx, &mm.SlotA, &mm.SlotB, &mm.RoomID, &mm.WinnerID, &mm.ScoreA, &mm.ScoreB, &mm.Result, &mm.DecidedAt)
	if errors.Is(err, sql.ErrNoRows) {
		return "", TournamentMatch{}, ErrTournamentNotFound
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
	Prizes   []TournamentPrize
}

// ApplyResult records a duel's winner exactly once and advances the bracket:
// the winner takes their slot in the next round, and the final's winner ends
// the edition and creates the prizes. The edition row lock serialises
// concurrent results; the `winner_id IS NULL` guard makes a replay a no-op.
func (r *TournamentRepository) ApplyResult(ctx context.Context, in ResultInput, now time.Time) (ResultOutcome, error) {
	var out ResultOutcome
	err := r.inTx(ctx, func(tx *sql.Tx) error {
		e, err := r.lockEdition(ctx, tx, in.EditionID)
		if err != nil {
			return err
		}
		if e.State != TournamentDrawn && e.State != TournamentRunning {
			return nil
		}
		res, err := tx.ExecContext(ctx, `
			UPDATE tournament_matches SET winner_id=$4, score_a=$5, score_b=$6, result=$7, decided_at=$8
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

		final := e.Rounds() - 1
		if in.Round < final {
			col := "slot_a"
			if in.Idx%2 == 1 {
				col = "slot_b"
			}
			_, err = tx.ExecContext(ctx,
				`UPDATE tournament_matches SET `+col+`=$4 WHERE edition_id=$1 AND round=$2 AND idx=$3`,
				in.EditionID, in.Round+1, in.Idx/2, in.WinnerID)
			return err
		}

		// The final: crown the champion and create the prizes.
		if _, err := tx.ExecContext(ctx,
			`UPDATE tournament_editions SET state='finished', finished_at=$2, champion_id=$3, updated_at=now() WHERE id=$1`,
			in.EditionID, now, in.WinnerID); err != nil {
			return err
		}
		out.Finished = true
		var finalist string
		if err := tx.QueryRowContext(ctx, `
			SELECT CASE WHEN slot_a = winner_id THEN slot_b ELSE slot_a END::text
			FROM tournament_matches WHERE edition_id=$1 AND round=$2 AND idx=0`, in.EditionID, final).Scan(&finalist); err != nil {
			return err
		}
		out.Prizes = []TournamentPrize{
			{EditionID: in.EditionID, UserID: in.WinnerID, Tier: TournamentTierChampion,
				Coins: e.PrizeChampionCoins, DataGB: e.PrizeChampionDataGB, Badge: true},
			{EditionID: in.EditionID, UserID: finalist, Tier: TournamentTierFinalist, Coins: e.PrizeFinalistCoins},
		}
		semis, err := tx.QueryContext(ctx, `
			SELECT CASE WHEN slot_a = winner_id THEN slot_b ELSE slot_a END::text
			FROM tournament_matches WHERE edition_id=$1 AND round=$2 ORDER BY idx`, in.EditionID, final-1)
		if err != nil {
			return err
		}
		for semis.Next() {
			var id string
			if err := semis.Scan(&id); err != nil {
				semis.Close()
				return err
			}
			out.Prizes = append(out.Prizes, TournamentPrize{EditionID: in.EditionID, UserID: id,
				Tier: TournamentTierSemi, Coins: e.PrizeSemiCoins, Badge: e.PrizeSemiBadge})
		}
		semis.Close()
		for _, p := range out.Prizes {
			if _, err := tx.ExecContext(ctx, `
				INSERT INTO tournament_prizes (edition_id, user_id, tier, coins, data_gb, badge)
				VALUES ($1,$2,$3,$4,$5,$6) ON CONFLICT DO NOTHING`,
				p.EditionID, p.UserID, p.Tier, p.Coins, p.DataGB, p.Badge); err != nil {
				return err
			}
		}
		return nil
	})
	return out, err
}

// ─── prizes ────────────────────────────────────────────────────────────────

// Prize returns the player's prize in an edition, or nil.
func (r *TournamentRepository) Prize(ctx context.Context, editionID, userID string) (*TournamentPrize, error) {
	if userID == "" {
		return nil, nil
	}
	var p TournamentPrize
	err := r.db.QueryRowContext(ctx, `
		SELECT edition_id::text, user_id::text, tier, coins, data_gb, badge, claimed_at IS NOT NULL
		FROM tournament_prizes WHERE edition_id=$1 AND user_id=$2`, editionID, userID).
		Scan(&p.EditionID, &p.UserID, &p.Tier, &p.Coins, &p.DataGB, &p.Badge, &p.Claimed)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, nil
	}
	if err != nil {
		return nil, fmt.Errorf("TournamentRepository.Prize: %w", err)
	}
	return &p, nil
}

// ClaimPrize atomically marks the prize claimed and credits its coins in one
// statement. Returns the coins, or ErrTournamentNotFound when there is nothing to
// claim (no prize, or already claimed).
func (r *TournamentRepository) ClaimPrize(ctx context.Context, editionID, userID string) (int, error) {
	const q = `
		WITH c AS (
			UPDATE tournament_prizes SET claimed_at = now()
			WHERE edition_id=$1 AND user_id=$2 AND claimed_at IS NULL
			RETURNING coins, user_id
		)
		UPDATE users SET coins = users.coins + c.coins FROM c
		WHERE users.id = c.user_id RETURNING c.coins`
	var coins int
	err := r.db.QueryRowContext(ctx, q, editionID, userID).Scan(&coins)
	if errors.Is(err, sql.ErrNoRows) {
		return 0, ErrTournamentNotFound
	}
	if err != nil {
		return 0, fmt.Errorf("TournamentRepository.ClaimPrize: %w", err)
	}
	return coins, nil
}

// UnsettledPrizes lists prizes that were not paid out yet and go through the
// reward inbox (everything except the champion's), so the ticker can heal a
// crash between creating them and creating the inbox rows.
func (r *TournamentRepository) UnsettledPrizes(ctx context.Context) ([]TournamentPrize, error) {
	rows, err := r.db.QueryContext(ctx, `
		SELECT edition_id::text, user_id::text, tier, coins, data_gb, badge, FALSE
		FROM tournament_prizes WHERE claimed_at IS NULL AND tier <> 'champion'`)
	if err != nil {
		return nil, fmt.Errorf("TournamentRepository.UnsettledPrizes: %w", err)
	}
	defer rows.Close()
	var out []TournamentPrize
	for rows.Next() {
		var p TournamentPrize
		if err := rows.Scan(&p.EditionID, &p.UserID, &p.Tier, &p.Coins, &p.DataGB, &p.Badge, &p.Claimed); err != nil {
			return nil, err
		}
		out = append(out, p)
	}
	return out, rows.Err()
}

// TournamentBadge is one «تورنمنت» badge a player holds.
type TournamentBadge struct {
	EditionID string
	Title     string
	Tier      string
	EarnedAt  time.Time
}

// Badges lists the player's badges, newest first. Claiming the prize does not
// matter: a badge is earned the moment the final is decided.
func (r *TournamentRepository) Badges(ctx context.Context, userID string) ([]TournamentBadge, error) {
	rows, err := r.db.QueryContext(ctx, `
		SELECT p.edition_id::text, e.title, p.tier, COALESCE(e.finished_at, e.starts_at)
		FROM tournament_prizes p JOIN tournament_editions e ON e.id = p.edition_id
		WHERE p.user_id=$1 AND p.badge
		ORDER BY COALESCE(e.finished_at, e.starts_at) DESC, p.edition_id`, userID)
	if err != nil {
		return nil, fmt.Errorf("TournamentRepository.Badges: %w", err)
	}
	defer rows.Close()
	var out []TournamentBadge
	for rows.Next() {
		var b TournamentBadge
		if err := rows.Scan(&b.EditionID, &b.Title, &b.Tier, &b.EarnedAt); err != nil {
			return nil, fmt.Errorf("scan tournament badge: %w", err)
		}
		out = append(out, b)
	}
	return out, rows.Err()
}

// SettlePrize marks a prize as handled by the reward inbox.
func (r *TournamentRepository) SettlePrize(ctx context.Context, editionID, userID string) error {
	_, err := r.db.ExecContext(ctx,
		`UPDATE tournament_prizes SET claimed_at=now() WHERE edition_id=$1 AND user_id=$2 AND claimed_at IS NULL`,
		editionID, userID)
	return err
}

// ─── reminders and notifications ───────────────────────────────────────────

// ClaimReminder records that round's reminder is being sent; true only for the
// first caller, so a round is announced once.
func (r *TournamentRepository) ClaimReminder(ctx context.Context, editionID string, round int) (bool, error) {
	res, err := r.db.ExecContext(ctx,
		`UPDATE tournament_editions SET reminded_round=$2 WHERE id=$1 AND reminded_round < $2`, editionID, round)
	if err != nil {
		return false, err
	}
	n, _ := res.RowsAffected()
	return n > 0, nil
}

// ReminderRecipients are the opted-in seat holders who are still in the
// running (they have not lost a duel).
func (r *TournamentRepository) ReminderRecipients(ctx context.Context, editionID string) ([]string, error) {
	rows, err := r.db.QueryContext(ctx, `
		SELECT e.user_id::text FROM tournament_entries e
		WHERE e.edition_id=$1 AND e.seat IS NOT NULL AND e.reminder
		  AND NOT EXISTS (
		        SELECT 1 FROM tournament_matches m
		        WHERE m.edition_id=e.edition_id AND m.winner_id IS NOT NULL AND m.winner_id <> e.user_id
		          AND (m.slot_a=e.user_id OR m.slot_b=e.user_id))`, editionID)
	if err != nil {
		return nil, fmt.Errorf("TournamentRepository.ReminderRecipients: %w", err)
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
func (r *TournamentRepository) Participants(ctx context.Context, editionID string) ([]string, error) {
	rows, err := r.db.QueryContext(ctx,
		`SELECT user_id::text FROM tournament_entries WHERE edition_id=$1`, editionID)
	if err != nil {
		return nil, fmt.Errorf("TournamentRepository.Participants: %w", err)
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
func (r *TournamentRepository) SeatOf(ctx context.Context, editionID string, userIDs ...string) (map[string]int, error) {
	out := map[string]int{}
	for _, id := range userIDs {
		var seat sql.NullInt64
		err := r.db.QueryRowContext(ctx,
			`SELECT seat FROM tournament_entries WHERE edition_id=$1 AND user_id=$2`, editionID, id).Scan(&seat)
		if err != nil && !errors.Is(err, sql.ErrNoRows) {
			return nil, err
		}
		out[id] = int(seat.Int64)
	}
	return out, nil
}

// ─── admin reads ───────────────────────────────────────────────────────────

// TournamentAdminEntry is one row of tournament_entries with the player's identity,
// for the admin panel.
type TournamentAdminEntry struct {
	UserID       string
	Username     string
	Phone        string // "" for a username-only account
	Seat         int    // 0 on the waiting list
	WaitingSince *time.Time
	Reminder     bool
}

// AdminEntries lists the seat holders (in seat order) and then the waiting
// list (first come first).
func (r *TournamentRepository) AdminEntries(ctx context.Context, editionID string) ([]TournamentAdminEntry, error) {
	rows, err := r.db.QueryContext(ctx, `
		SELECT e.user_id::text, COALESCE(u.username,''), COALESCE(u.phone,''), COALESCE(e.seat,0), e.waiting_since, e.reminder
		FROM tournament_entries e JOIN users u ON u.id = e.user_id
		WHERE e.edition_id=$1
		ORDER BY (e.seat IS NULL), e.seat, e.waiting_since`, editionID)
	if err != nil {
		return nil, fmt.Errorf("TournamentRepository.AdminEntries: %w", err)
	}
	defer rows.Close()
	out := []TournamentAdminEntry{}
	for rows.Next() {
		var e TournamentAdminEntry
		if err := rows.Scan(&e.UserID, &e.Username, &e.Phone, &e.Seat, &e.WaitingSince, &e.Reminder); err != nil {
			return nil, fmt.Errorf("scan tournament entry: %w", err)
		}
		out = append(out, e)
	}
	return out, rows.Err()
}

// TournamentAdminPrize is a prize with the winner's identity and the state of the
// by-hand data package.
type TournamentAdminPrize struct {
	UserID     string
	Username   string
	Phone      string
	Tier       string
	Coins      int
	DataGB     int
	Badge      bool
	Claimed    bool
	DataPaidAt *time.Time
	DataPaidBy string
}

// AdminPrizes lists an edition's prizes, champion first.
func (r *TournamentRepository) AdminPrizes(ctx context.Context, editionID string) ([]TournamentAdminPrize, error) {
	rows, err := r.db.QueryContext(ctx, `
		SELECT p.user_id::text, COALESCE(u.username,''), COALESCE(u.phone,''), p.tier, p.coins, p.data_gb,
		       p.badge, p.claimed_at IS NOT NULL, p.data_paid_at, p.data_paid_by
		FROM tournament_prizes p JOIN users u ON u.id = p.user_id
		WHERE p.edition_id=$1
		ORDER BY CASE p.tier WHEN 'champion' THEN 0 WHEN 'finalist' THEN 1 ELSE 2 END, u.username`, editionID)
	if err != nil {
		return nil, fmt.Errorf("TournamentRepository.AdminPrizes: %w", err)
	}
	defer rows.Close()
	out := []TournamentAdminPrize{}
	for rows.Next() {
		var p TournamentAdminPrize
		if err := rows.Scan(&p.UserID, &p.Username, &p.Phone, &p.Tier, &p.Coins, &p.DataGB,
			&p.Badge, &p.Claimed, &p.DataPaidAt, &p.DataPaidBy); err != nil {
			return nil, fmt.Errorf("scan tournament prize: %w", err)
		}
		out = append(out, p)
	}
	return out, rows.Err()
}

// MarkDataPaid records that a prize's data package was sent by hand. The
// first call stamps it; a repeat changes nothing. ErrTournamentNotFound when the
// player has no prize with a data package in that edition.
func (r *TournamentRepository) MarkDataPaid(ctx context.Context, editionID, userID, paidBy string) (*TournamentAdminPrize, error) {
	_, err := r.db.ExecContext(ctx, `
		UPDATE tournament_prizes SET data_paid_at = now(), data_paid_by = $3
		WHERE edition_id=$1 AND user_id=$2 AND data_gb > 0 AND data_paid_at IS NULL`, editionID, userID, paidBy)
	if err != nil {
		return nil, fmt.Errorf("TournamentRepository.MarkDataPaid: %w", err)
	}
	ps, err := r.AdminPrizes(ctx, editionID)
	if err != nil {
		return nil, err
	}
	for i := range ps {
		if ps[i].UserID == userID && ps[i].DataGB > 0 {
			return &ps[i], nil
		}
	}
	return nil, ErrTournamentNotFound
}
