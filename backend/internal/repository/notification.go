package repository

import (
	"context"
	"database/sql"
	"fmt"
	"time"

	"github.com/lib/pq"
)

// DeviceToken is a single FCM registration record.
type DeviceToken struct {
	UserID   string
	Token    string
	Platform string
}

// NotificationRepository manages device tokens stored in the device_tokens table.
type NotificationRepository struct {
	db *sql.DB
}

func NewNotificationRepository(db *sql.DB) *NotificationRepository {
	return &NotificationRepository{db: db}
}

// Notification permission as reported by the client (device_tokens.permission).
// PermUnknown marks rows registered before the column existed.
const (
	PermGranted       = "granted"
	PermDenied        = "denied"
	PermNotDetermined = "not_determined"
	PermUnknown       = "unknown"
)

// ValidPermission reports whether p is a value a client may send.
func ValidPermission(p string) bool {
	return p == PermGranted || p == PermDenied || p == PermNotDetermined
}

// RegisterToken upserts a device token for the given user. permission is what
// the OS currently allows for this app (see Perm*); an old client that does
// not report it passes PermUnknown, which never overwrites a known value.
func (r *NotificationRepository) RegisterToken(ctx context.Context, userID, token, platform, permission string) error {
	const q = `
		INSERT INTO device_tokens (user_id, token, platform, permission, updated_at)
		VALUES ($1, $2, $3, $4, now())
		ON CONFLICT (user_id, token) DO UPDATE SET
			platform   = EXCLUDED.platform,
			permission = CASE WHEN EXCLUDED.permission = 'unknown' THEN device_tokens.permission ELSE EXCLUDED.permission END,
			updated_at = now()`
	_, err := r.db.ExecContext(ctx, q, userID, token, platform, permission)
	if err != nil {
		return fmt.Errorf("RegisterToken: %w", err)
	}
	return nil
}

// DeregisterToken removes a specific device token belonging to the user.
func (r *NotificationRepository) DeregisterToken(ctx context.Context, userID, token string) error {
	const q = `DELETE FROM device_tokens WHERE user_id = $1 AND token = $2`
	_, err := r.db.ExecContext(ctx, q, userID, token)
	if err != nil {
		return fmt.Errorf("DeregisterToken: %w", err)
	}
	return nil
}

// GetTokensForUser returns all FCM tokens registered by userID.
func (r *NotificationRepository) GetTokensForUser(ctx context.Context, userID string) ([]string, error) {
	const q = `SELECT token FROM device_tokens WHERE user_id = $1`
	rows, err := r.db.QueryContext(ctx, q, userID)
	if err != nil {
		return nil, fmt.Errorf("GetTokensForUser: %w", err)
	}
	defer rows.Close()

	var tokens []string
	for rows.Next() {
		var t string
		if err := rows.Scan(&t); err != nil {
			return nil, fmt.Errorf("GetTokensForUser scan: %w", err)
		}
		tokens = append(tokens, t)
	}
	return tokens, rows.Err()
}

// DailyPushTarget is one registered device and what the midday push can tell
// its player.
type DailyPushTarget struct {
	UserID      string
	Token       string
	PrizeCoins  int    // unclaimed coins of the prizes paid at the last midnight
	WeeklyRank  string // place on the weekly board that ended last night, "" = none
	PlayedToday bool   // has already played today's Daily Challenge (any variant)
}

// GetDailyPushTargets returns every registered device for the midday push of
// the Iran day `today`. Prizes are matched by their ref (yesterday's challenge,
// a week that ended at today's midnight), and claimed ones are left out: that
// player already knows.
func (r *NotificationRepository) GetDailyPushTargets(ctx context.Context, today time.Time) ([]DailyPushTarget, error) {
	const q = `
		SELECT t.user_id, t.token,
		       COALESCE(p.coins, 0), COALESCE(p.weekly_rank, ''),
		       EXISTS (SELECT 1 FROM daily_challenge_attempts a
		               WHERE a.user_id = t.user_id AND a.challenge_date = $1)
		FROM device_tokens t
		LEFT JOIN (
			SELECT user_id, SUM(coins) AS coins,
			       MAX(detail) FILTER (WHERE kind = $4) AS weekly_rank
			FROM inbox_rewards
			WHERE claimed_at IS NULL
			  AND ((kind IN ($2, $3) AND split_part(ref, '/', 1) = $5)
			    OR (kind = $4 AND ref = $6))
			GROUP BY user_id
		) p ON p.user_id = t.user_id`
	const day = "2006-01-02"
	rows, err := r.db.QueryContext(ctx, q, today, RewardDailyDone, RewardDailyRank, RewardWeeklyRank,
		today.AddDate(0, 0, -1).Format(day), today.Format(day))
	if err != nil {
		return nil, fmt.Errorf("GetDailyPushTargets: %w", err)
	}
	defer rows.Close()

	var result []DailyPushTarget
	for rows.Next() {
		var t DailyPushTarget
		if err := rows.Scan(&t.UserID, &t.Token, &t.PrizeCoins, &t.WeeklyRank, &t.PlayedToday); err != nil {
			return nil, fmt.Errorf("GetDailyPushTargets scan: %w", err)
		}
		result = append(result, t)
	}
	return result, rows.Err()
}

// DeleteTokens removes device tokens FCM reported as dead (uninstalled app,
// rotated token), for every user that held them.
func (r *NotificationRepository) DeleteTokens(ctx context.Context, tokens []string) error {
	if len(tokens) == 0 {
		return nil
	}
	if _, err := r.db.ExecContext(ctx, `DELETE FROM device_tokens WHERE token = ANY($1)`, pq.Array(tokens)); err != nil {
		return fmt.Errorf("DeleteTokens: %w", err)
	}
	return nil
}
