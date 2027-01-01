package service

import (
	"context"
	"crypto/rand"
	"errors"
	"fmt"
	"log/slog"
	"math/big"
	"regexp"
	"strings"
	"time"

	"github.com/golang-jwt/jwt/v5"
	"github.com/redis/go-redis/v9"

	"wordchain/backend/internal/config"
	"wordchain/backend/internal/repository"
)

var (
	ErrInvalidPhone     = errors.New("invalid_phone")
	ErrInvalidToken     = errors.New("invalid_token")
	ErrResendCooldown   = errors.New("resend_cooldown")
	ErrOTPRateLimited   = errors.New("rate_limited")
	ErrSMSFailed        = errors.New("sms_failed") // the provider did not accept the message
	ErrOTPNotRequested  = errors.New("otp_not_requested")
	ErrInvalidOTP       = errors.New("invalid_code")
	ErrOTPExpired       = errors.New("code_expired")
	ErrOTPMaxAttempts   = errors.New("too_many_attempts")
	ErrSelfReferral     = errors.New("self_referral")
	ErrReferralNotFound = errors.New("referral_not_found")
	ErrInvalidUsername  = errors.New("invalid_username")
	ErrUsernameTaken    = errors.New("username_taken")
	ErrAccountBanned    = repository.ErrAccountBanned
	ErrPhoneTaken       = repository.ErrPhoneTaken
	ErrTooManyAccounts  = errors.New("too_many_accounts")
)

var usernameRe = regexp.MustCompile(`^[\p{L}\p{N}_]{3,20}$`)

var phoneRe = regexp.MustCompile(`^09\d{9}$`)

const referralCharset = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789" // excludes ambiguous 0/O/1/I

// TokenPair holds an access token, a refresh token, and the authenticated user's identity.
type TokenPair struct {
	Coins        int // only set by CreateUsernameAccount (the signup coins)
	AccessToken  string
	RefreshToken string
	UserID       string
	Username     string
	HasPhone     bool // the account has a verified phone number
}

// VerifyResult carries the non-token outcome of a successful verify-otp call.
type VerifyResult struct {
	UserID          string
	Username        string
	Coins           int
	IsNewUser       bool
	GiftCoins       int    // coins this call gave (signup / first-phone gift); 0 for a returning sign-in
	ReferralWarning string // "referral_not_found" — soft, never blocks signup
}

type claims struct {
	UserID   string `json:"sub"`
	Username string `json:"username"`
	Type     string `json:"type"` // "access" | "refresh"
	jwt.RegisteredClaims
}

// AuthService handles OTP send/verify, token issuance, and referral redemption.
type AuthService struct {
	userRepo  *repository.UserRepository
	kavenegar *KavenegarClient
	rdb       *redis.Client // nil-safe: daily send-rate cap no-ops if unset/unreachable
	cfg       *config.Config
	settings  *SettingsService // nil = the SMS switch is always on, group rooms off
	// tournaments tells whether a new account can be invited to one (nil = no).
	tournaments   openTournaments
	now           func() time.Time // the signup messages' clock
	eitaaMessages *EitaaMessenger  // nil = new Eitaa players get no welcome message
}

type openTournaments interface {
	RegistrationOpen(ctx context.Context) (bool, error)
}

func NewAuthService(userRepo *repository.UserRepository, kavenegar *KavenegarClient, rdb *redis.Client, cfg *config.Config) *AuthService {
	return &AuthService{userRepo: userRepo, kavenegar: kavenegar, rdb: rdb, cfg: cfg, now: time.Now}
}

// SetTournaments lets signup invite new accounts to an open tournament.
func (s *AuthService) SetTournaments(t openTournaments) { s.tournaments = t }

// WithSettings attaches the runtime switches (the panel's SMS on/off).
func (s *AuthService) WithSettings(settings *SettingsService) *AuthService {
	s.settings = settings
	return s
}

// smsBypass reports whether real SMS delivery is off: either no Kavenegar API
// key is configured or an admin turned the SMS switch off. While it is on, no
// message is sent and DevOTPCode is accepted for any phone that requested a code.
func (s *AuthService) smsBypass(ctx context.Context) bool {
	if !s.kavenegar.Configured() {
		return true
	}
	return s.settings != nil && !s.settings.OTPSMSEnabled(ctx)
}

// SendOTP normalizes and validates phone, enforces the resend cooldown and a
// daily send cap, generates a fresh 4-digit code, and delivers it via Kavenegar
// (or, while SMS is off, stores the fixed dev code and sends nothing).
func (s *AuthService) SendOTP(ctx context.Context, rawPhone string) error {
	phone, err := normalizePhone(rawPhone)
	if err != nil {
		return err
	}

	user, err := s.userRepo.UpsertByPhone(ctx, phone)
	if err != nil {
		return fmt.Errorf("SendOTP: %w", err)
	}

	if user.OTPSentAt != nil && time.Since(*user.OTPSentAt) < s.cfg.OTPResendCooldown {
		return ErrResendCooldown
	}
	if err := s.checkAndIncrSendRate(ctx, phone); err != nil {
		return err
	}

	bypass := s.smsBypass(ctx)
	code := DevOTPCode
	if !bypass {
		code, err = randomDigits(4)
		if err != nil {
			return fmt.Errorf("SendOTP generate code: %w", err)
		}
	}
	now := time.Now()
	if err := s.userRepo.SetOTP(ctx, user.ID, code, now.Add(s.cfg.OTPCodeTTL), now); err != nil {
		return fmt.Errorf("SendOTP: %w", err)
	}

	if bypass {
		slog.Info("otp sms disabled, dev code issued", "phone", maskPhone(phone))
		return nil
	}
	if err := s.kavenegar.SendOTP(ctx, phone, code); err != nil {
		// Nothing reached the player, so do not make them wait out the cooldown.
		if cerr := s.userRepo.ClearOTP(ctx, user.ID); cerr != nil {
			slog.Error("clear otp after failed sms", "error", cerr)
		}
		return fmt.Errorf("SendOTP deliver: %w", errors.Join(ErrSMSFailed, err))
	}
	return nil
}

// CreateUsernameAccount signs a new player up with a username alone — no phone,
// no code. The account is a full one (friends, boards, online play); it asks for
// a number only when the player buys something, and VerifyOTP then attaches it.
// The account gets the welcome coins (enough for a couple of entry fees, to play
// a friend) and an inbox message asking for a phone number (plus the invitations
// of signupPromos), but not the subscription days: those are the reward for the
// first verified phone.
func (s *AuthService) CreateUsernameAccount(ctx context.Context, username, clientIP string) (*TokenPair, error) {
	username = strings.TrimSpace(username)
	if !usernameRe.MatchString(username) {
		return nil, ErrInvalidUsername
	}
	if err := s.checkAccountCreateRate(ctx, clientIP); err != nil {
		return nil, err
	}

	const maxAttempts = 5
	for range maxAttempts {
		code, err := generateReferralCode()
		if err != nil {
			return nil, fmt.Errorf("CreateUsernameAccount: %w", err)
		}
		user, err := s.userRepo.CreateUsernameAccount(ctx, username, code)
		if errors.Is(err, repository.ErrUsernameExists) {
			return nil, ErrUsernameTaken
		}
		if errors.Is(err, repository.ErrReferralCodeExists) {
			continue
		}
		if err != nil {
			return nil, fmt.Errorf("CreateUsernameAccount: %w", err)
		}
		// The account exists and works without these: a failure is logged, not fatal.
		// The inbox lists the newest first, so the phone reminder goes in last.
		for _, campaignID := range s.signupPromos(ctx) {
			if err := s.userRepo.AddInboxMessage(ctx, user.ID, campaignID); err != nil {
				slog.Error("signup message failed", "userID", user.ID, "campaign", campaignID, "error", err)
			}
		}
		coins := 0
		if err := s.userRepo.GrantWelcomeCoins(ctx, user.ID, config.CoinWelcome, config.PhoneReminderCampaignID); err != nil {
			slog.Error("username account welcome coins failed", "userID", user.ID, "error", err)
		} else {
			coins = config.CoinWelcome
		}
		pair, err := s.generateTokenPair(user.ID, user.Username)
		if err != nil {
			return nil, err
		}
		pair.Coins = coins
		slog.Info("username account created", "userID", user.ID)
		return pair, nil
	}
	return nil, fmt.Errorf("CreateUsernameAccount: exhausted %d attempts", maxAttempts)
}

// NoteSignupSource records, for the admin panel, where a new account was made,
// told by the client's User-Agent: a browser says Mozilla, and the phone app's HTTP
// client says Dart. The app is out for Android only. Anything else stays unknown.
func (s *AuthService) NoteSignupSource(ctx context.Context, userID, userAgent string) {
	source := ""
	switch {
	case strings.HasPrefix(userAgent, "Dart/"):
		source = repository.SignupSourceAndroid
	case strings.HasPrefix(userAgent, "Mozilla/"):
		source = repository.SignupSourceWeb
	default:
		return
	}
	// The account works without it: a failure is logged, not fatal.
	if err := s.userRepo.SetSignupSource(ctx, userID, source); err != nil {
		slog.Error("signup source failed", "userID", userID, "error", err)
	}
}

// signupPromos returns the campaigns a new username account is told about, the
// one to show lowest first. Each is left out while the player could not act on
// it: the rooms while they are switched off, the Dey tournament after Dey or
// when none is open for registration.
func (s *AuthService) signupPromos(ctx context.Context) []string {
	var ids []string
	if s.settings != nil && s.settings.RoomsEnabled(ctx) {
		ids = append(ids, config.RoomsPromoCampaignID)
	}
	if s.tournaments != nil && s.now().Before(config.TournamentPromoUntil) {
		open, err := s.tournaments.RegistrationOpen(ctx)
		if err != nil {
			slog.Error("signup message: tournament lookup failed", "error", err)
		}
		if open {
			ids = append(ids, config.TournamentPromoCampaignID)
		}
	}
	return ids
}

// checkAccountCreateRate caps username-only signups per client IP per hour. Like
// the OTP cap it never fails closed: without Redis the check is skipped.
func (s *AuthService) checkAccountCreateRate(ctx context.Context, clientIP string) error {
	if s.rdb == nil || clientIP == "" {
		return nil
	}
	key := "account_creates:" + clientIP
	n, err := s.rdb.Incr(ctx, key).Result()
	if err != nil {
		return nil
	}
	if n == 1 {
		s.rdb.Expire(ctx, key, time.Hour)
	}
	if int(n) > config.UsernameAccountsPerIPPerHour {
		return ErrTooManyAccounts
	}
	return nil
}

// VerifyOTP validates the submitted code and issues a session. On a phone's
// first successful verification, it completes signup: assigns a username and
// referral code, and — if referralCode is supplied and valid — links the
// referrer and awards the new-user welcome bonus. An unresolvable referral
// code never blocks signup; it's surfaced as VerifyResult.ReferralWarning.
//
// callerID is the signed-in account sending the request, or "" for none. When it
// is a phone-less username account and the number is a fresh one, the number is
// attached to that account instead of creating a second one (see linkPhone);
// when the number already belongs to a player, the caller is signed in as them.
func (s *AuthService) VerifyOTP(ctx context.Context, rawPhone, code, referralCode, callerID string) (*TokenPair, VerifyResult, error) {
	phone, err := normalizePhone(rawPhone)
	if err != nil {
		return nil, VerifyResult{}, err
	}

	user, err := s.userRepo.GetUserByPhone(ctx, phone)
	if errors.Is(err, repository.ErrUserNotFound) {
		return nil, VerifyResult{}, ErrOTPNotRequested
	}
	if err != nil {
		return nil, VerifyResult{}, fmt.Errorf("VerifyOTP: %w", err)
	}
	if user.BannedAt != nil {
		return nil, VerifyResult{}, ErrAccountBanned
	}

	// While SMS is off the fixed dev code is valid on its own: no stored code,
	// expiry or attempt lockout applies to it (it is public by design).
	if !(code == DevOTPCode && s.smsBypass(ctx)) {
		if user.OTPCode == nil || user.OTPExpiresAt == nil {
			return nil, VerifyResult{}, ErrOTPNotRequested
		}
		if user.OTPAttempts >= config.OTPMaxAttempts {
			return nil, VerifyResult{}, ErrOTPMaxAttempts
		}
		if time.Now().After(*user.OTPExpiresAt) {
			return nil, VerifyResult{}, ErrOTPExpired
		}
		if *user.OTPCode != code {
			if _, ierr := s.userRepo.IncrementOTPAttempts(ctx, user.ID); ierr != nil {
				return nil, VerifyResult{}, fmt.Errorf("VerifyOTP: %w", ierr)
			}
			return nil, VerifyResult{}, ErrInvalidOTP
		}
	}

	if callerID != "" && callerID != user.ID && user.SignedUpAt == nil {
		if pair, res, handled, err := s.linkPhone(ctx, callerID, user, phone); handled {
			return pair, res, err
		}
	}

	result := VerifyResult{UserID: user.ID, IsNewUser: user.PhoneVerifiedAt == nil}

	if result.IsNewUser {
		referredByID, warning, rerr := s.resolveReferrer(ctx, referralCode)
		if rerr != nil {
			return nil, VerifyResult{}, rerr
		}
		result.ReferralWarning = warning

		username, newReferralCode, cerr := s.completeSignupWithRetry(ctx, user.ID, referredByID)
		if cerr != nil {
			return nil, VerifyResult{}, cerr
		}
		user.Username = username
		user.ReferralCode = newReferralCode

		if err := s.userRepo.AwardCoins(ctx, user.ID, config.CoinWelcome); err != nil {
			return nil, VerifyResult{}, fmt.Errorf("VerifyOTP award welcome bonus: %w", err)
		}
		user.Coins += config.CoinWelcome

		// The Special Subscription gift. A failure must not block the sign-in
		// (the account exists and is verified); it is logged for the operator,
		// who can grant the days from the panel.
		if err := s.userRepo.GrantWelcomePremium(ctx, user.ID, config.WelcomeCampaignID, config.WelcomePremiumDays); err != nil {
			slog.Error("welcome premium grant failed", "userID", user.ID, "error", err)
		}

		if referredByID != "" {
			if err := s.userRepo.AwardCoins(ctx, user.ID, config.CoinReferralSignup); err != nil {
				return nil, VerifyResult{}, fmt.Errorf("VerifyOTP award signup bonus: %w", err)
			}
			user.Coins += config.CoinReferralSignup
			if _, err := s.userRepo.CreateInboxReward(ctx, referredByID, repository.RewardReferral, user.ID, username, config.CoinReferralInviter); err != nil {
				return nil, VerifyResult{}, fmt.Errorf("VerifyOTP referrer reward: %w", err)
			}
		}
	} else {
		if err := s.userRepo.MarkVerified(ctx, user.ID); err != nil {
			return nil, VerifyResult{}, fmt.Errorf("VerifyOTP: %w", err)
		}
	}

	pair, err := s.generateTokenPair(user.ID, user.Username)
	if err != nil {
		return nil, VerifyResult{}, err
	}

	pair.HasPhone = true
	if result.IsNewUser {
		result.GiftCoins = user.Coins // a brand-new account holds nothing but its gift
	}
	result.Username = user.Username
	result.Coins = user.Coins
	return pair, result, nil
}

// linkPhone attaches a freshly verified number to the caller's phone-less
// username account. pending is the bare row the number's send-otp created, which
// is dropped. handled is false when the caller is not such an account, and the
// ordinary sign-in/sign-up carries on. The subscription gift is paid here, to the
// first verified phone (the coins were paid when the account was created). A referral code sent along
// is ignored: the account already has its own, and the one-time redeem
// (RedeemReferral) is the way to link a referrer afterwards.
func (s *AuthService) linkPhone(ctx context.Context, callerID string, pending *repository.User, phone string) (*TokenPair, VerifyResult, bool, error) {
	caller, err := s.userRepo.GetUserByID(ctx, callerID)
	if errors.Is(err, repository.ErrUserNotFound) || (err == nil && caller.Phone != "") {
		return nil, VerifyResult{}, false, nil
	}
	if err != nil {
		return nil, VerifyResult{}, true, fmt.Errorf("VerifyOTP link: %w", err)
	}
	if caller.BannedAt != nil {
		return nil, VerifyResult{}, true, ErrAccountBanned
	}
	if err := s.userRepo.AttachPhone(ctx, caller.ID, pending.ID, phone, config.PhoneReminderCampaignID); err != nil {
		return nil, VerifyResult{}, true, err
	}

	// The welcome coins were paid when the account was created; the first
	// verified phone brings the subscription days.
	if err := s.userRepo.GrantWelcomePremium(ctx, caller.ID, config.WelcomeCampaignID, config.WelcomePremiumDays); err != nil {
		slog.Error("welcome premium grant failed", "userID", caller.ID, "error", err)
	}

	pair, err := s.generateTokenPair(caller.ID, caller.Username)
	if err != nil {
		return nil, VerifyResult{}, true, err
	}
	pair.HasPhone = true
	return pair, VerifyResult{
		UserID: caller.ID, Username: caller.Username,
		Coins: caller.Coins, IsNewUser: true,
	}, true, nil
}

// resolveReferrer looks up a referral code supplied at signup. An empty code
// is not an error (no code offered). An unknown code is a soft warning, not
// a failure — self-referral can't occur here since the new user's own code
// doesn't exist yet at this point in the flow.
func (s *AuthService) resolveReferrer(ctx context.Context, referralCode string) (referrerID, warning string, err error) {
	if referralCode == "" {
		return "", "", nil
	}
	referrer, gerr := s.userRepo.GetUserByReferralCode(ctx, referralCode)
	if errors.Is(gerr, repository.ErrUserNotFound) {
		return "", "referral_not_found", nil
	}
	if gerr != nil {
		return "", "", fmt.Errorf("resolveReferrer: %w", gerr)
	}
	return referrer.ID, "", nil
}

func (s *AuthService) completeSignupWithRetry(ctx context.Context, userID, referredByID string) (username, referralCode string, err error) {
	const maxAttempts = 5
	for range maxAttempts {
		username, err = generateUsername()
		if err != nil {
			return "", "", fmt.Errorf("completeSignupWithRetry: %w", err)
		}
		referralCode, err = generateReferralCode()
		if err != nil {
			return "", "", fmt.Errorf("completeSignupWithRetry: %w", err)
		}

		err = s.userRepo.CompleteSignup(ctx, userID, username, referralCode, referredByID)
		if err == nil {
			return username, referralCode, nil
		}
		if errors.Is(err, repository.ErrUsernameExists) || errors.Is(err, repository.ErrReferralCodeExists) {
			continue
		}
		return "", "", fmt.Errorf("completeSignupWithRetry: %w", err)
	}
	return "", "", fmt.Errorf("completeSignupWithRetry: exhausted %d attempts", maxAttempts)
}

// GetReferralCode returns the caller's own shareable referral code.
func (s *AuthService) GetReferralCode(ctx context.Context, userID string) (string, error) {
	user, err := s.userRepo.GetUserByID(ctx, userID)
	if err != nil {
		return "", fmt.Errorf("GetReferralCode: %w", err)
	}
	return user.ReferralCode, nil
}

// RedeemReferral is the post-login, one-time entry point: an existing user
// submits a code after the fact. Rejects self-referral and re-use.
func (s *AuthService) RedeemReferral(ctx context.Context, userID, referralCode string) (coinsAwarded int, err error) {
	user, err := s.userRepo.GetUserByID(ctx, userID)
	if err != nil {
		return 0, fmt.Errorf("RedeemReferral: %w", err)
	}
	if referralCode == user.ReferralCode {
		return 0, ErrSelfReferral
	}

	referrer, err := s.userRepo.GetUserByReferralCode(ctx, referralCode)
	if errors.Is(err, repository.ErrUserNotFound) {
		return 0, ErrReferralNotFound
	}
	if err != nil {
		return 0, fmt.Errorf("RedeemReferral: %w", err)
	}

	if err := s.userRepo.RedeemReferral(ctx, userID, referrer.ID); err != nil {
		return 0, err // repository.ErrReferralAlreadyUsed surfaces as-is
	}
	if err := s.userRepo.AwardCoins(ctx, userID, config.CoinReferralRedeem); err != nil {
		return 0, fmt.Errorf("RedeemReferral award: %w", err)
	}
	if _, err := s.userRepo.CreateInboxReward(ctx, referrer.ID, repository.RewardReferral, userID, user.Username, config.CoinReferralInviter); err != nil {
		return 0, fmt.Errorf("RedeemReferral referrer reward: %w", err)
	}
	return config.CoinReferralRedeem, nil
}

// InboxView is the caller's prize messages plus their live coin balance (the
// client only learns balances at login otherwise).
type InboxView struct {
	Items []*repository.InboxReward
	Coins int
}

// ListRewards returns the caller's prize messages. Today's daily-login bonus is
// created lazily here (idempotent per UTC day), so it needs no scheduler.
func (s *AuthService) ListRewards(ctx context.Context, userID string) (*InboxView, error) {
	today := config.IranDate(time.Now()).Format("2006-01-02")
	if _, err := s.userRepo.CreateInboxReward(ctx, userID, repository.RewardDailyLogin, today, "", config.CoinDailyLogin); err != nil {
		return nil, fmt.Errorf("ListRewards daily login: %w", err)
	}
	items, err := s.userRepo.ListRewards(ctx, userID, time.Now().Add(-config.RewardClaimedRetention))
	if err != nil {
		return nil, fmt.Errorf("ListRewards: %w", err)
	}
	user, err := s.userRepo.GetUserByID(ctx, userID)
	if err != nil {
		return nil, fmt.Errorf("ListRewards user: %w", err)
	}
	return &InboxView{Items: items, Coins: user.Coins}, nil
}

// ClaimReward credits an unclaimed prize to its owner.
func (s *AuthService) ClaimReward(ctx context.Context, userID, rewardID string) (int, error) {
	return s.userRepo.ClaimReward(ctx, rewardID, userID)
}

// checkAndIncrSendRate enforces a per-phone daily send cap via Redis. It
// never fails closed: if rdb is nil or unreachable, the check is skipped
// (availability over strictness) — the per-phone resend cooldown still applies.
func (s *AuthService) checkAndIncrSendRate(ctx context.Context, phone string) error {
	if s.rdb == nil {
		return nil
	}
	key := "otp_sends:" + phone
	n, err := s.rdb.Incr(ctx, key).Result()
	if err != nil {
		return nil
	}
	if n == 1 {
		s.rdb.Expire(ctx, key, 24*time.Hour)
	}
	if int(n) > config.OTPMaxSendsPerDay {
		return ErrOTPRateLimited
	}
	return nil
}

// RefreshToken validates a refresh token and returns a new token pair.
func (s *AuthService) RefreshToken(ctx context.Context, rawToken string) (*TokenPair, error) {
	c, err := s.parseToken(rawToken)
	if err != nil || c.Type != "refresh" {
		return nil, ErrInvalidToken
	}

	user, err := s.userRepo.GetUserByID(ctx, c.UserID)
	if err != nil {
		return nil, ErrInvalidToken
	}
	if user.BannedAt != nil {
		return nil, ErrAccountBanned
	}

	pair, err := s.generateTokenPair(user.ID, user.Username)
	if err != nil {
		return nil, err
	}
	pair.HasPhone = user.HasPhone()
	return pair, nil
}

// UpdateUsername validates and applies a new username, returning the stored
// value. Existing access tokens keep the old name in their claims until the
// next refresh; nothing authoritative reads it from there.
func (s *AuthService) UpdateUsername(ctx context.Context, userID, username string) (string, error) {
	username = strings.TrimSpace(username)
	if !usernameRe.MatchString(username) {
		return "", ErrInvalidUsername
	}
	if err := s.userRepo.UpdateUsername(ctx, userID, username); err != nil {
		if errors.Is(err, repository.ErrUsernameExists) {
			return "", ErrUsernameTaken
		}
		return "", fmt.Errorf("update username: %w", err)
	}
	return username, nil
}

func (s *AuthService) generateTokenPair(userID, username string) (*TokenPair, error) {
	now := time.Now()

	access, err := s.sign(&claims{
		UserID:   userID,
		Username: username,
		Type:     "access",
		RegisteredClaims: jwt.RegisteredClaims{
			Subject:   userID,
			IssuedAt:  jwt.NewNumericDate(now),
			ExpiresAt: jwt.NewNumericDate(now.Add(s.cfg.JWTAccessTTL)),
		},
	})
	if err != nil {
		return nil, fmt.Errorf("sign access token: %w", err)
	}

	refresh, err := s.sign(&claims{
		UserID:   userID,
		Username: username,
		Type:     "refresh",
		RegisteredClaims: jwt.RegisteredClaims{
			Subject:   userID,
			IssuedAt:  jwt.NewNumericDate(now),
			ExpiresAt: jwt.NewNumericDate(now.Add(s.cfg.JWTRefreshTTL)),
		},
	})
	if err != nil {
		return nil, fmt.Errorf("sign refresh token: %w", err)
	}

	return &TokenPair{AccessToken: access, RefreshToken: refresh, UserID: userID, Username: username}, nil
}

func (s *AuthService) sign(c *claims) (string, error) {
	return jwt.NewWithClaims(jwt.SigningMethodHS256, c).SignedString([]byte(s.cfg.JWTSecret))
}

// IsBanned reports whether the account behind a (valid) token is banned. It
// reads the database on every call so a ban takes effect on the very next request.
func (s *AuthService) IsBanned(ctx context.Context, userID string) (bool, error) {
	banned, err := s.userRepo.IsBanned(ctx, userID)
	if err != nil {
		return false, fmt.Errorf("IsBanned: %w", err)
	}
	return banned, nil
}

// ParseAccessToken parses and validates an access token, returning (userID, username, error).
func (s *AuthService) ParseAccessToken(raw string) (string, string, error) {
	c, err := s.parseToken(raw)
	if err != nil || c.Type != "access" {
		return "", "", ErrInvalidToken
	}
	return c.UserID, c.Username, nil
}

func (s *AuthService) parseToken(raw string) (*claims, error) {
	tok, err := jwt.ParseWithClaims(raw, &claims{}, func(t *jwt.Token) (any, error) {
		if _, ok := t.Method.(*jwt.SigningMethodHMAC); !ok {
			return nil, ErrInvalidToken
		}
		return []byte(s.cfg.JWTSecret), nil
	})
	if err != nil || !tok.Valid {
		return nil, ErrInvalidToken
	}
	c, ok := tok.Claims.(*claims)
	if !ok {
		return nil, ErrInvalidToken
	}
	return c, nil
}

// normalizePhone converts Persian/Arabic-Indic digits and common Iran mobile
// prefixes (+98, 0098, 98) to the canonical 09XXXXXXXXX form and validates it.
func normalizePhone(raw string) (string, error) {
	s := convertToASCIIDigits(raw)
	s = strings.Map(func(r rune) rune {
		switch r {
		case ' ', '-', '(', ')':
			return -1
		}
		return r
	}, s)

	switch {
	case strings.HasPrefix(s, "+98"):
		s = "0" + strings.TrimPrefix(s, "+98")
	case strings.HasPrefix(s, "0098"):
		s = "0" + strings.TrimPrefix(s, "0098")
	case strings.HasPrefix(s, "98") && len(s) == 12:
		s = "0" + strings.TrimPrefix(s, "98")
	}

	if !phoneRe.MatchString(s) {
		return "", ErrInvalidPhone
	}
	return s, nil
}

// convertToASCIIDigits maps Persian (۰-۹) and Arabic-Indic (٠-٩) digits to ASCII.
func convertToASCIIDigits(s string) string {
	return strings.Map(func(r rune) rune {
		switch {
		case r >= '۰' && r <= '۹':
			return '0' + (r - '۰')
		case r >= '٠' && r <= '٩':
			return '0' + (r - '٠')
		}
		return r
	}, s)
}

func randomDigits(n int) (string, error) {
	limit := big.NewInt(1)
	for range n {
		limit.Mul(limit, big.NewInt(10))
	}
	num, err := rand.Int(rand.Reader, limit)
	if err != nil {
		return "", err
	}
	return fmt.Sprintf("%0*d", n, num.Int64()), nil
}

func generateReferralCode() (string, error) {
	b := make([]byte, 6)
	for i := range b {
		n, err := rand.Int(rand.Reader, big.NewInt(int64(len(referralCharset))))
		if err != nil {
			return "", err
		}
		b[i] = referralCharset[n.Int64()]
	}
	return string(b), nil
}

func generateUsername() (string, error) {
	suffix, err := randomDigits(6)
	if err != nil {
		return "", err
	}
	return "Player" + suffix, nil
}
