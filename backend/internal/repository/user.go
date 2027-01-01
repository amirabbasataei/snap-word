package repository

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"time"

	"github.com/lib/pq"
)

var (
	ErrUserNotFound        = errors.New("user not found")
	ErrUsernameExists      = errors.New("username already exists")
	ErrReferralCodeExists  = errors.New("referral code already exists")
	ErrReferralAlreadyUsed = errors.New("referral code already used")
	ErrRewardNotFound      = errors.New("referral reward not found or already claimed")
	ErrInsufficientCoins   = errors.New("insufficient_coins")
	ErrNotPremium          = errors.New("premium_required")
	ErrAccountBanned       = errors.New("account_banned")
	ErrPhoneTaken          = errors.New("phone_taken")
	ErrEitaaIDExists       = errors.New("eitaa_id_exists")
)

// User is an account. It is created either by phone (UpsertByPhone, then
// CompleteSignup at the first successful verify-otp: Username and ReferralCode
// are "" until then) or by username alone (CreateUsernameAccount), in which
// case Phone stays "" until AttachPhone. ReferredBy is "" if no referrer is
// linked.
type User struct {
	ID              string
	Phone           string
	Username        string
	Coins           int
	ReferralCode    string
	ReferredBy      string
	OTPCode         *string
	OTPExpiresAt    *time.Time
	OTPAttempts     int
	OTPSentAt       *time.Time
	PhoneVerifiedAt *time.Time
	SignedUpAt      *time.Time // nil ⇒ only a pending phone row, not a player yet
	CreatedAt       time.Time
	BannedAt        *time.Time // non-nil ⇒ the account is banned
}

const userColumns = `id, phone, username, coins, referral_code, referred_by,
	otp_code, otp_expires_at, otp_attempts, otp_sent_at, phone_verified_at, signed_up_at, created_at, banned_at`

type UserRepository struct {
	db       *sql.DB
	onReward func(userID string) // optional; see SetRewardHook
}

// SetRewardHook registers a callback run after a new inbox reward row is
// created for a player (the app is told to reload its prizes). Call once at
// startup, before serving.
func (r *UserRepository) SetRewardHook(f func(userID string)) { r.onReward = f }

func NewUserRepository(db *sql.DB) *UserRepository {
	return &UserRepository{db: db}
}

func scanUser(row interface{ Scan(...any) error }) (*User, error) {
	var (
		u             User
		phone         sql.NullString
		username      sql.NullString
		referralCode  sql.NullString
		referredBy    sql.NullString
		otpCode       sql.NullString
		otpExpires    sql.NullTime
		otpSent       sql.NullTime
		phoneVerified sql.NullTime
		signedUp      sql.NullTime
		bannedAt      sql.NullTime
	)
	err := row.Scan(&u.ID, &phone, &username, &u.Coins, &referralCode, &referredBy,
		&otpCode, &otpExpires, &u.OTPAttempts, &otpSent, &phoneVerified, &signedUp, &u.CreatedAt, &bannedAt)
	if err != nil {
		return nil, err
	}
	u.Phone = phone.String
	u.Username = username.String
	u.ReferralCode = referralCode.String
	u.ReferredBy = referredBy.String
	if otpCode.Valid {
		u.OTPCode = &otpCode.String
	}
	if otpExpires.Valid {
		u.OTPExpiresAt = &otpExpires.Time
	}
	if otpSent.Valid {
		u.OTPSentAt = &otpSent.Time
	}
	if phoneVerified.Valid {
		u.PhoneVerifiedAt = &phoneVerified.Time
	}
	if signedUp.Valid {
		u.SignedUpAt = &signedUp.Time
	}
	if bannedAt.Valid {
		u.BannedAt = &bannedAt.Time
	}
	return &u, nil
}

// UpsertByPhone returns the existing row for phone, or creates a bare
// (unverified, no username/referral_code yet) row if none exists. Idempotent
// so a resend reuses the same account row.
func (r *UserRepository) UpsertByPhone(ctx context.Context, phone string) (*User, error) {
	const q = `
		INSERT INTO users (phone) VALUES ($1)
		ON CONFLICT (phone) DO UPDATE SET phone = EXCLUDED.phone
		RETURNING ` + userColumns

	u, err := scanUser(r.db.QueryRowContext(ctx, q, phone))
	if err != nil {
		return nil, fmt.Errorf("UpsertByPhone: %w", err)
	}
	return u, nil
}

func (r *UserRepository) GetUserByPhone(ctx context.Context, phone string) (*User, error) {
	const q = `SELECT ` + userColumns + ` FROM users WHERE phone = $1`

	u, err := scanUser(r.db.QueryRowContext(ctx, q, phone))
	if errors.Is(err, sql.ErrNoRows) {
		return nil, ErrUserNotFound
	}
	if err != nil {
		return nil, fmt.Errorf("GetUserByPhone: %w", err)
	}
	return u, nil
}

func (r *UserRepository) GetUserByID(ctx context.Context, id string) (*User, error) {
	const q = `SELECT ` + userColumns + ` FROM users WHERE id = $1`

	u, err := scanUser(r.db.QueryRowContext(ctx, q, id))
	if errors.Is(err, sql.ErrNoRows) {
		return nil, ErrUserNotFound
	}
	if err != nil {
		return nil, fmt.Errorf("GetUserByID: %w", err)
	}
	return u, nil
}

func (r *UserRepository) GetUserByUsername(ctx context.Context, username string) (*User, error) {
	const q = `SELECT ` + userColumns + ` FROM users WHERE username = $1`

	u, err := scanUser(r.db.QueryRowContext(ctx, q, username))
	if errors.Is(err, sql.ErrNoRows) {
		return nil, ErrUserNotFound
	}
	if err != nil {
		return nil, fmt.Errorf("GetUserByUsername: %w", err)
	}
	return u, nil
}

func (r *UserRepository) GetUserByReferralCode(ctx context.Context, code string) (*User, error) {
	const q = `SELECT ` + userColumns + ` FROM users WHERE referral_code = $1`

	u, err := scanUser(r.db.QueryRowContext(ctx, q, code))
	if errors.Is(err, sql.ErrNoRows) {
		return nil, ErrUserNotFound
	}
	if err != nil {
		return nil, fmt.Errorf("GetUserByReferralCode: %w", err)
	}
	return u, nil
}

// SetOTP stores a freshly generated code/expiry/sent-at and resets the
// attempt counter — always call this for a new send, never to bump expiry alone.
func (r *UserRepository) SetOTP(ctx context.Context, userID, code string, expiresAt, sentAt time.Time) error {
	const q = `
		UPDATE users
		SET otp_code = $1, otp_expires_at = $2, otp_sent_at = $3, otp_attempts = 0
		WHERE id = $4`
	if _, err := r.db.ExecContext(ctx, q, code, expiresAt, sentAt, userID); err != nil {
		return fmt.Errorf("SetOTP: %w", err)
	}
	return nil
}

// ClearOTP drops the pending code and resend cooldown, used when the SMS could
// not be delivered so the player may retry at once.
func (r *UserRepository) ClearOTP(ctx context.Context, userID string) error {
	const q = `UPDATE users SET otp_code = NULL, otp_expires_at = NULL, otp_sent_at = NULL WHERE id = $1`
	if _, err := r.db.ExecContext(ctx, q, userID); err != nil {
		return fmt.Errorf("ClearOTP: %w", err)
	}
	return nil
}

// IncrementOTPAttempts records one failed verify attempt and returns the new count.
func (r *UserRepository) IncrementOTPAttempts(ctx context.Context, userID string) (int, error) {
	const q = `UPDATE users SET otp_attempts = otp_attempts + 1 WHERE id = $1 RETURNING otp_attempts`

	var attempts int
	if err := r.db.QueryRowContext(ctx, q, userID).Scan(&attempts); err != nil {
		return 0, fmt.Errorf("IncrementOTPAttempts: %w", err)
	}
	return attempts, nil
}

// CompleteSignup marks a phone as verified for the first time, assigning it a
// username and referral code, and optionally linking a referrer. Returns
// ErrUsernameExists/ErrReferralCodeExists on a unique-constraint collision so
// the caller can retry with freshly generated values.
func (r *UserRepository) CompleteSignup(ctx context.Context, userID, username, referralCode, referredBy string) error {
	const q = `
		UPDATE users
		SET username = $1, referral_code = $2, referred_by = NULLIF($3, '')::uuid,
		    phone_verified_at = now(), otp_code = NULL, otp_expires_at = NULL
		WHERE id = $4`

	_, err := r.db.ExecContext(ctx, q, username, referralCode, referredBy, userID)
	if err != nil {
		var pqErr *pq.Error
		if errors.As(err, &pqErr) && pqErr.Code == "23505" {
			if pqErr.Constraint == "users_referral_code_key" {
				return ErrReferralCodeExists
			}
			return ErrUsernameExists
		}
		return fmt.Errorf("CompleteSignup: %w", err)
	}
	return nil
}

// Where an account was made (users.signup_source; NULL = not known).
const (
	SignupSourceAndroid = "android"
	SignupSourceWeb     = "web"
	SignupSourceEitaa   = "eitaa"
)

// SetSignupSource notes where a new account came from. The first answer stays.
func (r *UserRepository) SetSignupSource(ctx context.Context, userID, source string) error {
	_, err := r.db.ExecContext(ctx,
		`UPDATE users SET signup_source = $2 WHERE id = $1 AND signup_source IS NULL`, userID, source)
	if err != nil {
		return fmt.Errorf("SetSignupSource: %w", err)
	}
	return nil
}

// HasPhone reports whether the account has a verified phone number.
func (u *User) HasPhone() bool { return u.PhoneVerifiedAt != nil }

// CreateUsernameAccount inserts a finished account that has a username and no
// phone (yet). Returns ErrUsernameExists / ErrReferralCodeExists on a
// unique-constraint collision so the caller can retry with a fresh code.
func (r *UserRepository) CreateUsernameAccount(ctx context.Context, username, referralCode string) (*User, error) {
	const q = `
		INSERT INTO users (username, referral_code, signed_up_at) VALUES ($1, $2, now())
		RETURNING ` + userColumns

	u, err := scanUser(r.db.QueryRowContext(ctx, q, username, referralCode))
	if err != nil {
		var pqErr *pq.Error
		if errors.As(err, &pqErr) && pqErr.Code == "23505" {
			if pqErr.Constraint == "users_referral_code_key" {
				return nil, ErrReferralCodeExists
			}
			return nil, ErrUsernameExists
		}
		return nil, fmt.Errorf("CreateUsernameAccount: %w", err)
	}
	return u, nil
}

// CreateEitaaAccount inserts the full account of a player who signs in through
// Eitaa: no phone, and eitaaID is what finds it again.
func (r *UserRepository) CreateEitaaAccount(ctx context.Context, eitaaID int64, username, referralCode string) (*User, error) {
	const q = `
		INSERT INTO users (eitaa_id, username, referral_code, signed_up_at, signup_source) VALUES ($1, $2, $3, now(), 'eitaa')
		RETURNING ` + userColumns

	u, err := scanUser(r.db.QueryRowContext(ctx, q, eitaaID, username, referralCode))
	if err != nil {
		var pqErr *pq.Error
		if errors.As(err, &pqErr) && pqErr.Code == "23505" {
			switch pqErr.Constraint {
			case "users_eitaa_id_key":
				return nil, ErrEitaaIDExists
			case "users_referral_code_key":
				return nil, ErrReferralCodeExists
			}
			return nil, ErrUsernameExists
		}
		return nil, fmt.Errorf("CreateEitaaAccount: %w", err)
	}
	return u, nil
}

// GetUserByEitaaID returns the account of an Eitaa user, or ErrUserNotFound.
func (r *UserRepository) GetUserByEitaaID(ctx context.Context, eitaaID int64) (*User, error) {
	const q = `SELECT ` + userColumns + ` FROM users WHERE eitaa_id = $1`

	u, err := scanUser(r.db.QueryRowContext(ctx, q, eitaaID))
	if errors.Is(err, sql.ErrNoRows) {
		return nil, ErrUserNotFound
	}
	if err != nil {
		return nil, fmt.Errorf("GetUserByEitaaID: %w", err)
	}
	return u, nil
}

// AttachPhone gives the phone-less account userID the verified number held by
// pendingID, the bare row a send-otp created for it, and drops that row. It
// refuses (ErrPhoneTaken) when the row has meanwhile become a real account, or
// when userID already has a phone, so nothing is ever overwritten. The
// «register your phone» reminder (reminderCampaignID) is marked read.
func (r *UserRepository) AttachPhone(ctx context.Context, userID, pendingID, phone, reminderCampaignID string) error {
	tx, err := r.db.BeginTx(ctx, nil)
	if err != nil {
		return fmt.Errorf("AttachPhone: %w", err)
	}
	defer func() { _ = tx.Rollback() }()

	res, err := tx.ExecContext(ctx,
		`DELETE FROM users WHERE id = $1 AND phone = $2 AND signed_up_at IS NULL`, pendingID, phone)
	if err != nil {
		return fmt.Errorf("AttachPhone drop pending row: %w", err)
	}
	if n, _ := res.RowsAffected(); n == 0 {
		return ErrPhoneTaken
	}
	res, err = tx.ExecContext(ctx,
		`UPDATE users SET phone = $1, phone_verified_at = now() WHERE id = $2 AND phone IS NULL`, phone, userID)
	if err != nil {
		return fmt.Errorf("AttachPhone: %w", err)
	}
	if n, _ := res.RowsAffected(); n == 0 {
		return ErrPhoneTaken
	}
	// The «register your phone» reminder has done its job.
	if _, err := tx.ExecContext(ctx,
		`UPDATE inbox_messages SET read_at = now() WHERE user_id = $1 AND campaign_id = $2 AND read_at IS NULL`,
		userID, reminderCampaignID); err != nil {
		return fmt.Errorf("AttachPhone reminder: %w", err)
	}
	return tx.Commit()
}

// UpdateUsername sets a new username, returning ErrUsernameExists when taken.
func (r *UserRepository) UpdateUsername(ctx context.Context, userID, username string) error {
	_, err := r.db.ExecContext(ctx, `UPDATE users SET username = $1 WHERE id = $2`, username, userID)
	if err != nil {
		var pqErr *pq.Error
		if errors.As(err, &pqErr) && pqErr.Code == "23505" {
			return ErrUsernameExists
		}
		return fmt.Errorf("UpdateUsername: %w", err)
	}
	return nil
}

// MarkVerified clears a pending OTP for a returning (already-signed-up) user.
func (r *UserRepository) MarkVerified(ctx context.Context, userID string) error {
	const q = `UPDATE users SET otp_code = NULL, otp_expires_at = NULL WHERE id = $1`
	if _, err := r.db.ExecContext(ctx, q, userID); err != nil {
		return fmt.Errorf("MarkVerified: %w", err)
	}
	return nil
}

// RedeemReferral links referrerID as userID's referrer, but only if userID
// hasn't already linked one — atomic one-time check-and-set.
func (r *UserRepository) RedeemReferral(ctx context.Context, userID, referrerID string) error {
	const q = `UPDATE users SET referred_by = $1 WHERE id = $2 AND referred_by IS NULL`

	res, err := r.db.ExecContext(ctx, q, referrerID, userID)
	if err != nil {
		return fmt.Errorf("RedeemReferral: %w", err)
	}
	rows, err := res.RowsAffected()
	if err != nil {
		return fmt.Errorf("RedeemReferral rows: %w", err)
	}
	if rows == 0 {
		return ErrReferralAlreadyUsed
	}
	return nil
}

// AwardCoins atomically adds amount to a user's coin balance.
func (r *UserRepository) AwardCoins(ctx context.Context, userID string, amount int) error {
	const q = `UPDATE users SET coins = coins + $1 WHERE id = $2`
	_, err := r.db.ExecContext(ctx, q, amount, userID)
	if err != nil {
		return fmt.Errorf("AwardCoins: %w", err)
	}
	return nil
}

// SpendCoins atomically deducts amount from a user's coin balance.
// Returns ErrInsufficientCoins if balance is too low.
func (r *UserRepository) SpendCoins(ctx context.Context, userID string, amount int) error {
	const q = `
		UPDATE users SET coins = coins - $1
		WHERE id = $2 AND coins >= $1`
	res, err := r.db.ExecContext(ctx, q, amount, userID)
	if err != nil {
		return fmt.Errorf("SpendCoins: %w", err)
	}
	rows, err := res.RowsAffected()
	if err != nil {
		return fmt.Errorf("SpendCoins rows: %w", err)
	}
	if rows == 0 {
		return ErrInsufficientCoins
	}
	return nil
}

// GetUsernames returns a map of userID → username for the given IDs.
// Missing IDs are silently omitted from the result.
func (r *UserRepository) GetUsernames(ctx context.Context, userIDs []string) (map[string]string, error) {
	if len(userIDs) == 0 {
		return map[string]string{}, nil
	}
	const q = `SELECT id, COALESCE(username, '') FROM users WHERE id = ANY($1)`
	rows, err := r.db.QueryContext(ctx, q, pq.Array(userIDs))
	if err != nil {
		return nil, fmt.Errorf("GetUsernames: %w", err)
	}
	defer rows.Close()

	result := make(map[string]string, len(userIDs))
	for rows.Next() {
		var id, username string
		if err := rows.Scan(&id, &username); err != nil {
			return nil, fmt.Errorf("GetUsernames scan: %w", err)
		}
		result[id] = username
	}
	return result, rows.Err()
}

// Inbox reward kinds.
const (
	RewardReferral   = "referral_reward"
	RewardStreak     = "streak"
	RewardWeeklyRank = "weekly_rank"
	RewardDailyLogin = "daily_login"
	RewardDailyDone  = "daily_done"
	RewardDailyRank  = "daily_rank"
	RewardAdminGift  = "admin_gift" // granted from the admin panel

	RewardWordSuggestion = "word_suggestion" // an approved missing-word report
)

// InboxReward is a claimable prize message; coins are credited only when it
// is claimed. Detail carries the kind-specific text (friend's username,
// streak days, leaderboard rank).
type InboxReward struct {
	ID        string
	Kind      string
	Ref       string // idempotency key, e.g. a Daily payout's "date[/vN]"
	Detail    string
	Coins     int
	Claimed   bool
	CreatedAt time.Time
}

// CreateInboxReward records an unclaimed reward. Idempotent per (user, kind,
// ref); returns whether a new row was created.
func (r *UserRepository) CreateInboxReward(ctx context.Context, userID, kind, ref, detail string, coins int) (bool, error) {
	const q = `INSERT INTO inbox_rewards (user_id, kind, ref, detail, coins)
		VALUES ($1, $2, $3, $4, $5) ON CONFLICT (user_id, kind, ref) DO NOTHING`
	res, err := r.db.ExecContext(ctx, q, userID, kind, ref, detail, coins)
	if err != nil {
		return false, fmt.Errorf("CreateInboxReward: %w", err)
	}
	n, err := res.RowsAffected()
	if err != nil {
		return false, fmt.Errorf("CreateInboxReward rows: %w", err)
	}
	if n > 0 && r.onReward != nil {
		r.onReward(userID)
	}
	return n > 0, nil
}

// ListRewards returns the user's rewards, newest first: every unclaimed one,
// plus claimed ones only if claimed at or after claimedSince.
func (r *UserRepository) ListRewards(ctx context.Context, userID string, claimedSince time.Time) ([]*InboxReward, error) {
	const q = `SELECT id, kind, ref, detail, coins, claimed_at IS NOT NULL, created_at
		FROM inbox_rewards
		WHERE user_id = $1 AND (claimed_at IS NULL OR claimed_at >= $2)
		ORDER BY created_at DESC LIMIT 100`
	rows, err := r.db.QueryContext(ctx, q, userID, claimedSince)
	if err != nil {
		return nil, fmt.Errorf("ListRewards: %w", err)
	}
	defer rows.Close()

	var out []*InboxReward
	for rows.Next() {
		var rw InboxReward
		if err := rows.Scan(&rw.ID, &rw.Kind, &rw.Ref, &rw.Detail, &rw.Coins, &rw.Claimed, &rw.CreatedAt); err != nil {
			return nil, fmt.Errorf("ListRewards scan: %w", err)
		}
		out = append(out, &rw)
	}
	return out, rows.Err()
}

// ClaimReward atomically marks the reward claimed and credits the
// coins. Returns the coins awarded, or ErrRewardNotFound if the reward does
// not exist, belongs to someone else, or was already claimed.
func (r *UserRepository) ClaimReward(ctx context.Context, rewardID, userID string) (int, error) {
	const q = `
		WITH c AS (
			UPDATE inbox_rewards SET claimed_at = now()
			WHERE id = $1 AND user_id = $2 AND claimed_at IS NULL
			RETURNING coins, user_id
		)
		UPDATE users SET coins = users.coins + c.coins FROM c
		WHERE users.id = c.user_id RETURNING c.coins`
	var coins int
	err := r.db.QueryRowContext(ctx, q, rewardID, userID).Scan(&coins)
	if errors.Is(err, sql.ErrNoRows) {
		return 0, ErrRewardNotFound
	}
	if err != nil {
		return 0, fmt.Errorf("ClaimReward: %w", err)
	}
	return coins, nil
}

// Perks is a user's premium state and chosen avatar. AvatarID is returned only
// while premium is active, so a lapsed subscription silently drops the avatar.
type Perks struct {
	Premium  bool
	AvatarID string
}

// GetPerks returns the perks for the given user IDs; users with none are
// omitted from the result (callers treat a missing key as the zero Perks).
func (r *UserRepository) GetPerks(ctx context.Context, userIDs []string) (map[string]Perks, error) {
	result := make(map[string]Perks, len(userIDs))
	if len(userIDs) == 0 {
		return result, nil
	}
	// The join drops an avatar that was removed from the catalogue.
	const q = `SELECT u.id, COALESCE(a.id, '') FROM users u
		LEFT JOIN avatars a ON a.id = u.avatar_id
		WHERE u.id = ANY($1) AND u.premium_until IS NOT NULL AND u.premium_until > now()`
	rows, err := r.db.QueryContext(ctx, q, pq.Array(userIDs))
	if err != nil {
		return nil, fmt.Errorf("GetPerks: %w", err)
	}
	defer rows.Close()
	for rows.Next() {
		var id, avatar string
		if err := rows.Scan(&id, &avatar); err != nil {
			return nil, fmt.Errorf("GetPerks scan: %w", err)
		}
		result[id] = Perks{Premium: true, AvatarID: avatar}
	}
	return result, rows.Err()
}

// GetPremiumUntil returns when the user's premium ends (nil when never premium).
func (r *UserRepository) GetPremiumUntil(ctx context.Context, userID string) (*time.Time, error) {
	var until sql.NullTime
	err := r.db.QueryRowContext(ctx, `SELECT premium_until FROM users WHERE id = $1`, userID).Scan(&until)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, ErrUserNotFound
	}
	if err != nil {
		return nil, fmt.Errorf("GetPremiumUntil: %w", err)
	}
	if !until.Valid {
		return nil, nil
	}
	return &until.Time, nil
}

// SetAvatar stores the chosen avatar, but only for an active premium user.
// It returns ErrNotPremium otherwise.
func (r *UserRepository) SetAvatar(ctx context.Context, userID, avatarID string) error {
	res, err := r.db.ExecContext(ctx, `UPDATE users SET avatar_id = $1
		WHERE id = $2 AND premium_until IS NOT NULL AND premium_until > now()`, avatarID, userID)
	if err != nil {
		return fmt.Errorf("SetAvatar: %w", err)
	}
	if n, _ := res.RowsAffected(); n == 0 {
		return ErrNotPremium
	}
	return nil
}

// IsBanned reports whether the account is banned. An unknown user is not
// banned (the caller's own lookup decides what a missing user means).
func (r *UserRepository) IsBanned(ctx context.Context, userID string) (bool, error) {
	var banned bool
	err := r.db.QueryRowContext(ctx, `SELECT banned_at IS NOT NULL FROM users WHERE id = $1`, userID).Scan(&banned)
	if errors.Is(err, sql.ErrNoRows) {
		return false, nil
	}
	if err != nil {
		return false, fmt.Errorf("IsBanned: %w", err)
	}
	return banned, nil
}

// BannedIDs returns the subset of userIDs that are banned.
func (r *UserRepository) BannedIDs(ctx context.Context, userIDs []string) (map[string]struct{}, error) {
	out := map[string]struct{}{}
	if len(userIDs) == 0 {
		return out, nil
	}
	rows, err := r.db.QueryContext(ctx, `SELECT id FROM users WHERE id = ANY($1) AND banned_at IS NOT NULL`, pq.Array(userIDs))
	if err != nil {
		return nil, fmt.Errorf("BannedIDs: %w", err)
	}
	defer rows.Close()
	for rows.Next() {
		var id string
		if err := rows.Scan(&id); err != nil {
			return nil, fmt.Errorf("BannedIDs scan: %w", err)
		}
		out[id] = struct{}{}
	}
	return out, rows.Err()
}

// GrantWelcomePremium gives a new account the Special Subscription for `days`
// days and drops the «you got a gift» message in its inbox, in one transaction.
// Premium extends any remaining time; the message is created once per user.
func (r *UserRepository) GrantWelcomePremium(ctx context.Context, userID, campaignID string, days int) error {
	tx, err := r.db.BeginTx(ctx, nil)
	if err != nil {
		return fmt.Errorf("GrantWelcomePremium: %w", err)
	}
	defer func() { _ = tx.Rollback() }()

	if _, err := tx.ExecContext(ctx,
		`UPDATE users SET premium_until = GREATEST(COALESCE(premium_until, now()), now()) + make_interval(days => $2)
		  WHERE id = $1`, userID, days); err != nil {
		return fmt.Errorf("GrantWelcomePremium premium: %w", err)
	}
	if err := addInboxMessage(ctx, tx, userID, campaignID); err != nil {
		return fmt.Errorf("GrantWelcomePremium message: %w", err)
	}
	return tx.Commit()
}

// addInboxMessage hangs a system campaign's in-app message on a user, once, and
// bumps the campaign's counters when it was new.
func addInboxMessage(ctx context.Context, tx *sql.Tx, userID, campaignID string) error {
	res, err := tx.ExecContext(ctx,
		`INSERT INTO inbox_messages (campaign_id, user_id) VALUES ($1, $2) ON CONFLICT DO NOTHING`, campaignID, userID)
	if err != nil {
		return err
	}
	if n, _ := res.RowsAffected(); n > 0 {
		if _, err := tx.ExecContext(ctx,
			`UPDATE notification_campaigns SET recipients = recipients + 1, inapp_delivered = inapp_delivered + 1 WHERE id = $1`,
			campaignID); err != nil {
			return err
		}
	}
	return nil
}

// AddInboxMessage puts a system campaign's in-app message in the user's inbox,
// once per user.
func (r *UserRepository) AddInboxMessage(ctx context.Context, userID, campaignID string) error {
	tx, err := r.db.BeginTx(ctx, nil)
	if err != nil {
		return fmt.Errorf("AddInboxMessage: %w", err)
	}
	defer func() { _ = tx.Rollback() }()

	if err := addInboxMessage(ctx, tx, userID, campaignID); err != nil {
		return fmt.Errorf("AddInboxMessage: %w", err)
	}
	return tx.Commit()
}

// GrantWelcomeCoins credits the signup coins and, in the same transaction,
// drops the «register your phone» message in the inbox (a username-only account's
// first message; see CreateUsernameAccount).
func (r *UserRepository) GrantWelcomeCoins(ctx context.Context, userID string, coins int, campaignID string) error {
	tx, err := r.db.BeginTx(ctx, nil)
	if err != nil {
		return fmt.Errorf("GrantWelcomeCoins: %w", err)
	}
	defer func() { _ = tx.Rollback() }()

	if _, err := tx.ExecContext(ctx, `UPDATE users SET coins = coins + $2 WHERE id = $1`, userID, coins); err != nil {
		return fmt.Errorf("GrantWelcomeCoins coins: %w", err)
	}
	if err := addInboxMessage(ctx, tx, userID, campaignID); err != nil {
		return fmt.Errorf("GrantWelcomeCoins message: %w", err)
	}
	return tx.Commit()
}
