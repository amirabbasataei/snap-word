package config

import (
	"os"
	"strings"
	"time"
)

// Config holds all runtime configuration loaded from environment variables.
// Game tuning constants (timers, costs, limits) live as typed consts below —
// never hardcode them in handlers, services, or Flutter widgets.
type Config struct {
	Port              string
	DatabaseURL       string
	RedisURL          string
	JWTSecret         string
	JWTAccessTTL      time.Duration
	JWTRefreshTTL     time.Duration
	LogLevel          string
	Env               string
	CORSOrigins       string
	FCMProjectID      string
	FCMServiceAccount string
	GameEpochDate     string
	AdminAPIKey       string        // X-Admin-Key for scripts; the panel itself is enabled by having an admin user
	AdminSessionTTL   time.Duration // idle timeout of an admin panel session (sliding)
	AdminIPAllowlist  string        // comma-separated IPs/CIDRs allowed to reach /api/v1/admin; empty = anyone

	KavenegarAPIKey      string
	KavenegarOTPTemplate string
	OTPCodeTTL           time.Duration
	OTPResendCooldown    time.Duration

	// Cafe Bazaar purchase verification. Bazaar signs every purchase with its
	// private key; the server checks the signature with the app's public RSA
	// key (Bazaar panel → in-app payments → RSA key). Payments are off until
	// the key is set.
	BazaarPackageName  string
	BazaarRSAPublicKey string

	// EitaaAppToken is the secret of our app in the Eitaa messenger (the «برنامک من»
	// panel → تولید توکن). It proves that a sign-in really comes from Eitaa. Empty =
	// POST /auth/eitaa answers 503.
	EitaaAppToken string
}

// Load reads all values from environment variables, falling back to safe defaults.
func Load() *Config {
	cfg := &Config{
		Port:              getEnv("PORT", "8080"),
		DatabaseURL:       getEnv("DATABASE_URL", "postgres://wordchain:wordchain@localhost:5432/wordchain?sslmode=disable"),
		RedisURL:          getEnv("REDIS_URL", "redis://localhost:6379/0"),
		JWTSecret:         getEnv("JWT_SECRET", ""),
		JWTAccessTTL:      parseDuration("JWT_ACCESS_TTL", 15*time.Minute),
		JWTRefreshTTL:     parseDuration("JWT_REFRESH_TTL", 720*time.Hour),
		LogLevel:          getEnv("LOG_LEVEL", "info"),
		Env:               getEnv("ENV", "dev"),
		CORSOrigins:       getEnv("CORS_ORIGINS", ""),
		FCMProjectID:      getEnv("FCM_PROJECT_ID", ""),
		FCMServiceAccount: getEnv("FCM_SERVICE_ACCOUNT_JSON", ""),
		GameEpochDate:     getEnv("GAME_EPOCH_DATE", "2025-01-01"),
		AdminAPIKey:       getEnv("ADMIN_API_KEY", ""),
		AdminSessionTTL:   parseDuration("ADMIN_SESSION_TTL", AdminSessionIdleTTL),
		AdminIPAllowlist:  getEnv("ADMIN_IP_ALLOWLIST", ""),

		KavenegarAPIKey:      getEnv("KAVENEGAR_API_KEY", ""),
		KavenegarOTPTemplate: getEnv("KAVENEGAR_OTP_TEMPLATE", "wordchain-otp"),
		OTPCodeTTL:           parseDuration("OTP_CODE_TTL", 2*time.Minute),
		OTPResendCooldown:    parseDuration("OTP_RESEND_COOLDOWN", 120*time.Second),

		BazaarPackageName:  getEnv("BAZAAR_PACKAGE_NAME", "com.ataei.zanjir"),
		BazaarRSAPublicKey: getEnv("BAZAAR_RSA_PUBLIC_KEY", ""),

		EitaaAppToken: strings.TrimSpace(getEnv("EITAA_APP_TOKEN", "")),
	}
	cfg.KavenegarAPIKey = smsKeyForEnv(cfg.Env, cfg.KavenegarAPIKey)
	return cfg
}

// smsKeyForEnv drops the Kavenegar key outside prod, so a local or test
// server never sends a real OTP SMS (a local .env copied from prod, plus the
// SMS switch being on in the local DB, once texted a made-up number). With no
// key, send-otp sends nothing and verify-otp accepts the fixed code 1111.
func smsKeyForEnv(env, key string) string {
	if env != "prod" {
		return ""
	}
	return key
}

func getEnv(key, fallback string) string {
	if v := os.Getenv(key); v != "" {
		return v
	}
	return fallback
}

func parseDuration(key string, fallback time.Duration) time.Duration {
	v := os.Getenv(key)
	if v == "" {
		return fallback
	}
	d, err := time.ParseDuration(v)
	if err != nil {
		return fallback
	}
	return d
}

// AITrapLetters are the Persian letters that the fewest fa.txt words start
// with (ژ 26, ظ 28, ث 38, ذ 46, ض 54 words of ≥3 letters). Ending a word on
// one leaves the opponent few follow-ups — the AI prefers them when TrapPref
// fires. ی is deliberately excluded: few words start with it but ~2.6k end
// with it, so it would make the hard AI trap constantly. Keep in sync with
// Flutter's `aiTrapLetters` (client/lib/core/services/ai_opponent.dart).
var AITrapLetters = map[rune]bool{'ژ': true, 'ظ': true, 'ث': true, 'ذ': true, 'ض': true}

// AIDifficulty holds the configuration for one AI skill level.
type AIDifficulty struct {
	DelayMs       int     // milliseconds before the AI submits its word
	MistakeRate   float64 // probability [0,1] of submitting an intentionally invalid word
	MinWordLength int     // minimum word length the AI will choose
	TrapPref      float64 // probability [0,1] of choosing a trap-ending word
	PreferLongest bool    // when TrapPref fires, pick the longest trap word
}

// AIDifficulties maps difficulty names to their configs per the game spec.
var AIDifficulties = map[string]AIDifficulty{
	"easy": {
		DelayMs:       3000,
		MistakeRate:   0.25,
		MinWordLength: 3,
		TrapPref:      0,
		PreferLongest: false,
	},
	"medium": {
		DelayMs:       1500,
		MistakeRate:   0.10,
		MinWordLength: 4,
		TrapPref:      0.30,
		PreferLongest: false,
	},
	"hard": {
		DelayMs:       600,
		MistakeRate:   0.02,
		MinWordLength: 6,
		TrapPref:      0.70,
		PreferLongest: true,
	},
}

// FallbackAILevel maps a minimum rating to the AI difficulty a player gets when
// matchmaking falls back to the AI (Phase 25 S4).
type FallbackAILevel struct {
	MinRating  int
	Difficulty string
}

// FallbackAILevels is ordered by MinRating ascending: the last entry whose
// MinRating the player's rating reaches wins. < 1000 easy, 1000–1199 medium,
// ≥ 1200 hard. The server alone decides; a client-sent difficulty is ignored.
var FallbackAILevels = []FallbackAILevel{
	{MinRating: 0, Difficulty: "easy"},
	{MinRating: 1000, Difficulty: "medium"},
	{MinRating: 1200, Difficulty: "hard"},
}

// Daily Challenge variants («نوع چالش»). A variant is the letter position
// that links two words: the next word's Nth letter (half-spaces not counted)
// must equal the previous word's last letter, and the first word carries the
// day's letter at that position. 1 is the classic rule. Each variant is its
// own daily: its own free attempt, paid retry, board and prizes. Mirrors
// GameConstants.dailyVariants / dailyTurnTimerSec.
const (
	DailyVariantClassic = 1
	DailyVariantMax     = 3
)

// DailyVariantTimerSec is each variant's turn timer: a fixed 2nd or 3rd letter
// is much slower to find than a first letter.
var DailyVariantTimerSec = map[int]int{1: TurnTimerClassicSec, 2: 20, 3: 25}

// IsDailyVariant reports whether v is a known Daily Challenge variant.
func IsDailyVariant(v int) bool { return v >= DailyVariantClassic && v <= DailyVariantMax }

// DailyTurnTimerSec is the turn timer of Daily variant v (the classic timer
// for an unknown one).
func DailyTurnTimerSec(v int) int {
	if t, ok := DailyVariantTimerSec[v]; ok {
		return t
	}
	return TurnTimerClassicSec
}

// Game tuning defaults — read from this package in handlers and services.
// Change values here; never scatter magic numbers elsewhere.
const (
	TurnTimerClassicSec    = 15   // seconds per turn in Classic mode
	ExtraTimeBonusSec      = 8    // seconds the Extra Time power-up adds to a turn (mirrors GameConstants.extraTimeBonusSec)
	LongWordBonusFrom      = 6    // letters up to this many earn no long-word bonus; every letter beyond it adds LongWordBonusPerLetter (all modes: engine.CalculateScore)
	LongWordBonusPerLetter = 15   // points per letter past LongWordBonusFrom, added to the turn score (mirrors GameConstants.longWordBonusFrom/PerLetter)
	DailyWordMinMs         = 300  // fastest plausible Daily word (ms) in an uploaded timing trace
	DailyWordSlackMs       = 2000 // timer ticks and clock jitter allowed on top of a turn's longest possible time
	EntryFeeCoins          = 20   // coins each human player pays to start a 1v1 match; the winner takes the 2× pot
	RoomWaitTimeoutSec     = 120  // a room whose second player never joins is cancelled and removed after this long
	MinWordLength          = 2    // minimum accepted word length (letters); AI levels have their own, higher minimums
	ContinueWindowSec      = 15   // seconds the losing player has to decide on a continue
	DailyChainSafetyCap    = 200  // abuse backstop on an uploaded Daily Challenge chain; players have no word limit (lives end the game)
	ContinueCoins          = 25   // coins spent to continue (Classic)
	DailyRetryCoins        = 25   // coins spent to retry Daily Challenge
	HintSessionLimit       = 5    // free hint uses per guest session
	AIFallbackWaitSec      = 30   // matchmaking waits this long before pairing with AI
	OTPMaxAttempts         = 5    // failed verify-otp attempts allowed before lockout
	OTPMaxSendsPerDay      = 10   // send-otp requests allowed per phone per rolling day
	// Username-only accounts per client IP per hour. Generous on purpose: mobile
	// carriers put many players behind one address; this only stops a script.
	UsernameAccountsPerIPPerHour = 60
	// How long Eitaa's signed init data is good for a sign-in. The mini app sends it
	// as it opens, and keeps its own tokens afterwards; a leaked copy dies with this.
	EitaaInitDataMaxAge = time.Hour

	// SystemAIUserID is the fixed, well-known users.id row for the matchmaking
	// AI-fallback opponent (backend/internal/service/matchmaking.go). A single
	// shared identity is used regardless of difficulty — difficulty only
	// affects in-memory AI behavior (internal/ws/ai_client.go) and is never
	// persisted per-player. Seeded by migration 004_ai_system_user.
	SystemAIUserID = "00000000-0000-0000-0000-000000000001"

	// Coin rewards
	CoinWinMatch        = 30
	CoinDailyLogin      = 10
	CoinRewardedAd      = 20
	CoinMatchStreak5    = 15
	CoinDailyStreak3    = 30
	CoinDailyStreak7    = 100
	CoinDailyStreak30   = 500
	CoinWeeklyRank1     = 500
	CoinWeeklyRank2     = 300
	CoinWeeklyRank3     = 100
	CoinReferralSignup  = 100 // new user, valid referral code supplied at signup
	CoinReferralRedeem  = 50  // existing user, one-time post-login referral redemption
	CoinDailyComplete   = 10  // finishing the day's Daily Challenge
	CoinDailyRank1      = 100 // Daily Challenge top 3 of the day (paid at Iran midnight)
	CoinDailyRank2      = 60
	CoinDailyRank3      = 30
	CoinWelcome         = 50 // flat bonus for every new account, credited at signup
	CoinReferralInviter = 50 // referrer, per invited user; claimed from the inbox
	CoinWordSuggestion  = 25 // first signed-in reporter of an approved missing word; claimed from the inbox

	// Power-up costs
	CoinHint      = 10
	CoinExtraTime = 15
	CoinShield    = 20 // not in the original spec's price list; priced above Extra Time
)

// The one broadcast push of the day, in Iran time: yesterday's prizes and the
// Daily Challenge reminder in a single message per player. The challenge, the
// prizes and the weekly reset still happen at midnight; only the news waits,
// so nobody's phone rings at night. A server that was down at that minute
// still sends within DailyPushWindow, later than that the day is skipped.
const (
	DailyPushHour   = 12
	DailyPushMinute = 30
	DailyPushWindow = time.Hour
)

// Anti-abuse signal on the admin user page (Phase 25 S4; read-only, no
// auto-ban): a player is flagged when MORE than half of their rated games in the
// last SameOpponentWindowDays days were against one opponent, once they have at
// least SameOpponentMinGames such games (below that the share is noise).
const (
	SameOpponentWindowDays = 7
	SameOpponentMinGames   = 4
)

// Skill rating («جام», Phase 25 S2): Elo for 1v1 human games only. AI-fallback
// rooms, cancelled rooms and draws are unrated. See SCORING_PLAN.md § S2.
const (
	RatingStart            = 1000 // every player's first rating (player_stats default)
	RatingFloor            = 0    // a rating never drops below this
	RatingKProvisional     = 32   // K for a player's first RatingProvisionalGames rated games
	RatingKStable          = 16   // K afterwards
	RatingProvisionalGames = 30
	RatingPairCapPerDay    = 3   // rated games per pair of players per Iran day; later ones change nothing
	WeeklyMinRatedGames    = 5   // rated games in the week needed for a weekly prize (plus a positive net Δ)
	WeeklyPrizeScanLimit   = 200 // weekly rows scanned for the 3 prize-eligible players
)

// Group rooms «اتاق» (Phase 31, ROOMS_PLAN.md § 1): the ranges and defaults of
// a room and the tuning of its rules (internal/party). Mirrored in
// GameConstants.party*.
const (
	PartyMinSeats     = 3 // also the fewest players a game starts with
	PartyMaxSeats     = 6
	PartyDefaultSeats = 4

	PartyDefaultMode = "race" // or "elimination"
	PartyDefaultFee  = 20

	PartyTurnSecMin      = 8
	PartyTurnSecMax      = 20
	PartyTurnSecDefault  = 12
	PartyDropMsDefault   = 0 // how much the turn timer drops after each round
	PartyFloorSecMin     = 3 // the timer never drops below the room's floor
	PartyFloorSecMax     = 8
	PartyFloorSecDefault = 5

	PartyTargetMin     = 40 // race: the number everyone starts at
	PartyTargetMax     = 120
	PartyTargetStep    = 10
	PartyTargetDefault = 60

	PartyTimeoutPenalty = 5 // race: added to the number on a timeout
	PartyPlusPenalty    = 5 // race: «جریمه», added to the next player's number
	PartyPlusMinLetters = 5 // elimination: «جریمه», the next word's minimum length
	PartyAFKTurns       = 3 // race: turns in a row with no submission that remove a player
	PartyChooseSec      = 5 // «انتخاب»: seconds to pick who goes next

	// The live room (internal/party).
	PartyReconnectSec      = 30      // a disconnected player keeps their seat this long, as in 1v1
	PartyStartCountdownSec = 3       // a full room starts by itself after this
	PartyWaitTimeoutMin    = 24 * 60 // a waiting room is closed this long after the last player sat down
	PartyAwaySeatMin       = 10      // in a room that has been full this long, a guest away as long can lose the seat to a newcomer
	PartyJoinNoticeMin     = 10      // the same player coming back to a room within this is not announced again
	PartyAwaitNoticeSec    = 60      // at most one «the host wants to start» push per player per this long
	PartyResultTimeoutSec  = 120     // a finished room nobody rematches is closed
	PartyTimerUpdateMs     = 500     // how often timer_update is sent during a turn
	PartyRejectGapMs       = 300     // rejected words closer than this are told only to their sender
	PartyCodeLength        = 6
	PartyInviteCooldownSec = 60   // the same host does not notify the same friend again within this
	PartyInviteMaxUsers    = 20   // friends named in one invite request
	PartyListThrottleSec   = 2    // at most one rooms_changed per this long
	PartyBotChooseMinMs    = 1000 // «انتخاب»: a bot picks after this …
	PartyBotChooseMaxMs    = 2500 // … to this long

	// PartyCodeCharset is the referral codes' charset (no 0/O/1/I).
	PartyCodeCharset = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
)

var (
	PartyFeeOptions    = []int{0, 20, 50, 100}
	PartyDropMsOptions = []int{0, 500, 1000, 1500, 2000}

	// PartyPrizeSplit is the pot's {1st, 2nd} percentages: 1st is rounded down
	// and 2nd gets what is left.
	PartyPrizeSplit = [2]int{70, 30}

	// PartyRuleLetters are the letters a rule may be put on, in the order the
	// picker shows them. They end and start enough fa.txt words that a rule fires
	// often and never strands the next player
	// (internal/party/letter_pool_test.go checks they still do).
	PartyRuleLetters = []rune{
		'ا', 'ب', 'ت', 'د', 'ر', 'ز', 'س', 'ش', 'ع', 'ف', 'ق', 'ک', 'ل', 'م', 'ن', 'و', 'ه',
	}

	// PartyRuleDefaults names every letter rule, with a new room's letter for it
	// and whether it starts switched on.
	PartyRuleDefaults = map[string]PartyRuleDefault{
		"reverse": {Letter: 'ق', On: true},
		"skip":    {Letter: 'ش', On: true},
		"choose":  {Letter: 'ک', On: true},
		"plus":    {Letter: 'ف', On: false},
	}
)

// PartyBotLevel is how well a bot plays in a group room. It costs a bot nothing
// but time to have no word, so its only mistake is letting the timer run out.
type PartyBotLevel struct {
	MinDelayMs, MaxDelayMs int     // how long it thinks; a longer thought than the turn is a miss
	MissRate               float64 // probability [0,1] of finding no word this turn
	MinWordLength          int     // letters; ignored when nothing that long is left
	ShortestOf             int     // it draws this many words and plays the shortest
	TrapPref               float64 // probability [0,1] of preferring a word that ends in a trap letter
	PicksTrailer           bool    // race «انتخاب»: gives the turn to whoever is furthest from winning
}

// PartyBotLevelNames are the levels in the order the app offers them.
var PartyBotLevelNames = []string{"easy", "medium", "hard"}

// PartyBotLevels is the tuning of each level.
var PartyBotLevels = map[string]PartyBotLevel{
	"easy":   {MinDelayMs: 3000, MaxDelayMs: 7000, MissRate: 0.20, MinWordLength: 2, ShortestOf: 3},
	"medium": {MinDelayMs: 2000, MaxDelayMs: 5000, MissRate: 0.08, MinWordLength: 3, ShortestOf: 1, TrapPref: 0.2},
	"hard":   {MinDelayMs: 1200, MaxDelayMs: 3000, MissRate: 0.05, MinWordLength: 4, ShortestOf: 1, TrapPref: 0.5, PicksTrailer: true},
}

// PartyRuleDefault is one letter rule's default in a new room.
type PartyRuleDefault struct {
	Letter rune
	On     bool
}

// Premium perks. Taunts are preset messages only (never free text): the client
// sends an ID and the server broadcasts it. The taunt and avatar catalogues live
// in the `taunts` / `avatars` tables and are managed via the admin API.
const (
	TauntCooldownSec  = 5         // minimum gap between one player's taunts
	TauntMaxPerMatch  = 8         // taunts one player may send in a single match
	TauntMaxTextRunes = 60        // longest taunt text an operator may add
	AvatarMaxBytes    = 256 << 10 // largest avatar image an operator may upload

	// CustomMessageMaxRunes caps a subscriber's free-text message. It shares
	// the taunts' cooldown and per-match cap.
	CustomMessageMaxRunes = 60
	// CustomTauntID is the `taunt` id broadcast for a free-text message (old
	// clients need a non-empty id; the leading underscore can never collide
	// with a catalogue id, which must start with a lowercase letter).
	CustomTauntID = "_custom"

	// WelcomePremiumDays is the Special Subscription every new account gets.
	WelcomePremiumDays = 7
	// WelcomeCampaignID is the seeded campaign (migration 021) carrying the
	// in-app «you got a gift» message.
	WelcomeCampaignID = "00000000-0000-4000-8000-0000000000a1"
	// PhoneReminderCampaignID is the seeded campaign (migration 023) behind the
	// «register your phone» message a username-only account gets at creation.
	PhoneReminderCampaignID = "00000000-0000-4000-8000-0000000000a2"
	// TournamentPromoCampaignID and RoomsPromoCampaignID are the seeded
	// campaigns (migration 030) that invite a new username account to the Dey
	// tournament and to the group rooms.
	TournamentPromoCampaignID = "00000000-0000-4000-8000-0000000000a3"
	RoomsPromoCampaignID      = "00000000-0000-4000-8000-0000000000a4"
)

// TournamentPromoUntil ends the tournament invitation: its text names the month
// of Dey, so nobody gets it from 1 Bahman 1405 on.
var TournamentPromoUntil = time.Date(2027, time.January, 21, 0, 0, 0, 0, IranLocation)

// Admin panel sessions and login throttling (Phase 23). The idle TTL is the
// ADMIN_SESSION_TTL default; the absolute cap is fixed.
const (
	AdminSessionIdleTTL     = 2 * time.Hour
	AdminSessionAbsoluteTTL = 12 * time.Hour
	AdminLoginMaxFailsIP    = 5  // failed logins per IP per window
	AdminLoginMaxFailsUser  = 10 // failed logins per username per window (stops guessing spread over many IPs)
	AdminLoginWindow        = 15 * time.Minute
	AdminPasswordMinLength  = 10
	AdminCookieName         = "zanjir_admin"
	AdminCSRFHeaderValue    = "zanjir-admin" // required in X-Requested-With on mutating cookie-authenticated requests
)

// Product analytics ingest limits (POST /api/v1/analytics/events, public).
const (
	AnalyticsMaxBatch             = 100                // events accepted in one request
	AnalyticsMaxBodyBytes         = 256 << 10          // request body cap
	AnalyticsMaxPropsBytes        = 1024               // serialized size cap of one event's props
	AnalyticsMaxPastSkew          = 7 * 24 * time.Hour // older client timestamps are replaced by the server's clock
	AnalyticsMaxFutureSkew        = 5 * time.Minute
	AnalyticsRatePerInstallPerMin = 30  // requests per install_id per minute
	AnalyticsRatePerIPPerMin      = 600 // requests per client IP per minute (mobile carriers NAT many players)
	AnalyticsRawRetentionMonths   = 6   // raw event partitions older than this are dropped; rollups are kept
	AnalyticsRollupLookbackDays   = 8   // the daily pass rebuilds this many past days (late offline uploads)
)

// Word suggestions (Phase 24): players report missing dictionary words or flag
// unreal / inappropriate ones; an admin decides.
const (
	WordSuggestMaxRunes      = 30   // longest word a player may report
	WordSuggestPerDay        = 10   // new reports per player (account or install) per Iran day
	WordSuggestPerIPPerDay   = 60   // per client IP per day (carriers NAT many players)
	WordMissesKeep           = 5000 // distinct multiplayer-rejected words kept in the Redis tally
	DictDeltaMaxRows         = 5000 // overrides returned by one GET /dictionary/delta call
	WordAdminBulkMax         = 100  // suggestions one bulk action may touch
	WordAdminPageSizeDefault = 50
	WordAdminPageSizeMax     = 200
)

// Admin notifications (stage A6): pushes and in-app messages sent from the panel.
const (
	NotifTitleMaxRunes   = 60  // push/message title
	NotifBodyMaxRunes    = 240 // push/message body
	NotifMaxTargetUsers  = 200 // accounts one "specific users" send may name
	NotifPushWorkers     = 8   // concurrent FCM requests while delivering a campaign
	NotifPushTimeout     = 15 * time.Minute
	NotifDuplicateWindow = 2 * time.Minute // an identical title+body inside this window is refused
	NotifPageSizeDefault = 20
	NotifPageSizeMax     = 100
	InboxMessageTTL      = 30 * 24 * time.Hour // unread in-app messages older than this are no longer shown
	InboxMessageListMax  = 50
)

// NotifRoutes are the deep links a push or in-app message may carry (the
// client's go_router paths); empty means "just open the app".
var NotifRoutes = []string{"/home", "/tournaments", "/daily", "/friends", "/leaderboard", "/rewards", "/profile", "/messages"}

// RewardClaimedRetention is how long a claimed reward stays listed on the rewards screen.
const RewardClaimedRetention = 24 * time.Hour

// PowerupPrice returns the coin cost of one use of a power-up when the player's
// inventory is empty, and false for an unknown type.
func PowerupPrice(powerupType string) (int, bool) {
	switch powerupType {
	case "hint":
		return CoinHint, true
	case "extra_time":
		return CoinExtraTime, true
	case "shield":
		return CoinShield, true
	}
	return 0, false
}

// XP / level curve. Reaching level L costs LevelXPStep * L * (L-1) / 2 total XP,
// i.e. the step from level L to L+1 is LevelXPStep * L (level 2 at 1000 XP,
// level 3 at 3000, level 4 at 6000, ...). A game's XP is its score.
const LevelXPStep = 1000

// XPForLevel returns the cumulative XP needed to reach the given level (1-based).
func XPForLevel(level int) int64 {
	if level <= 1 {
		return 0
	}
	return int64(LevelXPStep) * int64(level) * int64(level-1) / 2
}

// LevelFromXP returns the level (>=1) for a lifetime XP total.
func LevelFromXP(xp int64) int {
	level := 1
	for XPForLevel(level+1) <= xp {
		level++
	}
	return level
}

// StoreProductKind says what a store product delivers.
type StoreProductKind string

const (
	StoreProductCoins   StoreProductKind = "coins"
	StoreProductPremium StoreProductKind = "premium"
)

// StoreProduct is one SKU created in the Bazaar panel. The ids here must match
// the panel and the client (`GameConstants`/profile sheet). Prices live in the
// store, not here. «Remove ads» is deliberately absent: the app has no
// ad-free state yet, so it must not be sold.
type StoreProduct struct {
	ID    string
	Kind  StoreProductKind
	Coins int // StoreProductCoins only
}

// StoreProducts is the sellable catalogue.
var StoreProducts = map[string]StoreProduct{
	"coins_100":       {ID: "coins_100", Kind: StoreProductCoins, Coins: 100},
	"coins_350":       {ID: "coins_350", Kind: StoreProductCoins, Coins: 350},
	"coins_1500":      {ID: "coins_1500", Kind: StoreProductCoins, Coins: 1500},
	"premium_monthly": {ID: "premium_monthly", Kind: StoreProductPremium},
}

// PremiumPeriod is what one `premium_monthly` purchase is worth, counted from
// the purchase time in Bazaar's signed receipt.
const PremiumPeriod = 30 * 24 * time.Hour

// PremiumReverifyWindow keeps premium_until at least this far ahead of now each
// time the app re-reports a still-listed subscription. The signed receipt has
// no expiry (that needs the developer API), so this carries a renewal whose
// receipt still shows the old purchase time; a lapsed subscription stops being
// reported and premium ends once PremiumPeriod has passed.
const PremiumReverifyWindow = 72 * time.Hour

// StoreBazaar is the `store_purchases.store` value for Cafe Bazaar.
const StoreBazaar = "bazaar"
