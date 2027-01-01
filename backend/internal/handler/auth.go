package handler

import (
	"errors"
	"log/slog"
	"net/http"
	"strings"
	"time"

	"github.com/gin-gonic/gin"

	"wordchain/backend/internal/config"
	"wordchain/backend/internal/middleware"
	"wordchain/backend/internal/repository"
	"wordchain/backend/internal/service"
)

// AuthHandler exposes the OTP auth and referral endpoints.
type AuthHandler struct {
	authSvc *service.AuthService
	cfg     *config.Config
}

func NewAuthHandler(authSvc *service.AuthService, cfg *config.Config) *AuthHandler {
	return &AuthHandler{authSvc: authSvc, cfg: cfg}
}

type sendOTPRequest struct {
	Phone string `json:"phone" binding:"required"`
}

type sendOTPResponse struct {
	ExpiresInSeconds      int `json:"expires_in_seconds"`
	ResendCooldownSeconds int `json:"resend_cooldown_seconds"`
}

type verifyOTPRequest struct {
	Phone        string `json:"phone" binding:"required"`
	Code         string `json:"code" binding:"required,len=4"`
	ReferralCode string `json:"referral_code"`
}

type verifyOTPResponse struct {
	AccessToken     string `json:"access_token"`
	RefreshToken    string `json:"refresh_token"`
	UserID          string `json:"user_id"`
	Username        string `json:"username"`
	Coins           int    `json:"coins"`
	IsNewUser       bool   `json:"is_new_user"`
	GiftCoins       int    `json:"gift_coins"`
	ReferralWarning string `json:"referral_warning,omitempty"`
	HasPhone        bool   `json:"has_phone"`
}

type usernameAccountRequest struct {
	Username string `json:"username" binding:"required"`
}

type eitaaSignInRequest struct {
	InitData string `json:"init_data" binding:"required,max=4096"`
}

type refreshRequest struct {
	RefreshToken string `json:"refresh_token" binding:"required"`
}

type tokenResponse struct {
	AccessToken  string `json:"access_token"`
	RefreshToken string `json:"refresh_token"`
	UserID       string `json:"user_id"`
	Username     string `json:"username"`
	HasPhone     bool   `json:"has_phone"`
}

type redeemReferralRequest struct {
	ReferralCode string `json:"referral_code" binding:"required,len=6"`
}

type redeemReferralResponse struct {
	CoinsAwarded int `json:"coins_awarded"`
}

// SendOTP handles POST /api/v1/auth/send-otp.
func (h *AuthHandler) SendOTP(c *gin.Context) {
	var req sendOTPRequest
	if err := c.ShouldBindJSON(&req); err != nil {
		respondError(c, http.StatusBadRequest, "validation_error", err.Error())
		return
	}

	if err := h.authSvc.SendOTP(c.Request.Context(), req.Phone); err != nil {
		respondAuthError(c, err)
		return
	}

	c.JSON(http.StatusOK, gin.H{"data": sendOTPResponse{
		ExpiresInSeconds:      int(h.cfg.OTPCodeTTL.Seconds()),
		ResendCooldownSeconds: int(h.cfg.OTPResendCooldown.Seconds()),
	}})
}

// CreateUsernameAccount handles POST /api/v1/auth/username-account: a player
// signs up with a username alone. No phone, no code; the number is asked for
// later, when they buy something, and verify-otp then attaches it.
func (h *AuthHandler) CreateUsernameAccount(c *gin.Context) {
	var req usernameAccountRequest
	if err := c.ShouldBindJSON(&req); err != nil {
		respondError(c, http.StatusBadRequest, "validation_error", err.Error())
		return
	}

	pair, err := h.authSvc.CreateUsernameAccount(c.Request.Context(), req.Username, c.ClientIP())
	if err != nil {
		respondAuthError(c, err)
		return
	}
	h.authSvc.NoteSignupSource(c.Request.Context(), pair.UserID, c.Request.UserAgent())

	c.JSON(http.StatusOK, gin.H{"data": verifyOTPResponse{
		AccessToken:  pair.AccessToken,
		RefreshToken: pair.RefreshToken,
		UserID:       pair.UserID,
		Username:     pair.Username,
		Coins:        pair.Coins,
		IsNewUser:    true,
	}})
}

// SignInWithEitaa handles POST /api/v1/auth/eitaa: the Eitaa mini app sends the
// signed init data it was opened with. Signs in, or up the first time.
func (h *AuthHandler) SignInWithEitaa(c *gin.Context) {
	var req eitaaSignInRequest
	if err := c.ShouldBindJSON(&req); err != nil {
		respondError(c, http.StatusBadRequest, "validation_error", err.Error())
		return
	}

	pair, result, err := h.authSvc.SignInWithEitaa(c.Request.Context(), req.InitData)
	if err != nil {
		respondAuthError(c, err)
		return
	}

	c.JSON(http.StatusOK, gin.H{"data": verifyOTPResponse{
		AccessToken:  pair.AccessToken,
		RefreshToken: pair.RefreshToken,
		UserID:       pair.UserID,
		Username:     pair.Username,
		Coins:        result.Coins,
		IsNewUser:    result.IsNewUser,
		GiftCoins:    result.GiftCoins,
		HasPhone:     pair.HasPhone,
	}})
}

// VerifyOTP handles POST /api/v1/auth/verify-otp. The route is public, but a
// valid Bearer token marks the caller: a username-only account then gets the
// verified number attached instead of a second account being created.
func (h *AuthHandler) VerifyOTP(c *gin.Context) {
	var req verifyOTPRequest
	if err := c.ShouldBindJSON(&req); err != nil {
		respondError(c, http.StatusBadRequest, "validation_error", err.Error())
		return
	}

	callerID := ""
	if parts := strings.SplitN(c.GetHeader("Authorization"), " ", 2); len(parts) == 2 && strings.EqualFold(parts[0], "Bearer") {
		if id, _, perr := h.authSvc.ParseAccessToken(parts[1]); perr == nil {
			callerID = id
		}
	}

	pair, result, err := h.authSvc.VerifyOTP(c.Request.Context(), req.Phone, req.Code, req.ReferralCode, callerID)
	if err != nil {
		respondAuthError(c, err)
		return
	}

	if result.IsNewUser && result.UserID != callerID { // not a number added to an older account
		h.authSvc.NoteSignupSource(c.Request.Context(), result.UserID, c.Request.UserAgent())
	}

	slog.Info("verify-otp success", "userID", result.UserID, "isNewUser", result.IsNewUser)
	c.JSON(http.StatusOK, gin.H{"data": verifyOTPResponse{
		AccessToken:     pair.AccessToken,
		RefreshToken:    pair.RefreshToken,
		UserID:          pair.UserID,
		Username:        result.Username,
		Coins:           result.Coins,
		IsNewUser:       result.IsNewUser,
		GiftCoins:       result.GiftCoins,
		ReferralWarning: result.ReferralWarning,
		HasPhone:        pair.HasPhone,
	}})
}

// Refresh handles POST /api/v1/auth/refresh.
func (h *AuthHandler) Refresh(c *gin.Context) {
	var req refreshRequest
	if err := c.ShouldBindJSON(&req); err != nil {
		respondError(c, http.StatusBadRequest, "validation_error", err.Error())
		return
	}

	pair, err := h.authSvc.RefreshToken(c.Request.Context(), req.RefreshToken)
	if err != nil {
		respondAuthError(c, err)
		return
	}

	c.JSON(http.StatusOK, gin.H{"data": tokenResponse{
		AccessToken:  pair.AccessToken,
		RefreshToken: pair.RefreshToken,
		UserID:       pair.UserID,
		Username:     pair.Username,
		HasPhone:     pair.HasPhone,
	}})
}

type myReferralResponse struct {
	ReferralCode string `json:"referral_code"`
}

// GetMyReferral handles GET /api/v1/referral/me (protected): the caller's own
// code, for sharing with friends.
func (h *AuthHandler) GetMyReferral(c *gin.Context) {
	userID := c.GetString(middleware.ContextKeyUserID)

	code, err := h.authSvc.GetReferralCode(c.Request.Context(), userID)
	if err != nil {
		slog.Error("GetMyReferral failed", "userID", userID, "error", err)
		respondError(c, http.StatusInternalServerError, "internal_error", "failed to load referral code")
		return
	}

	c.JSON(http.StatusOK, gin.H{"data": myReferralResponse{ReferralCode: code}})
}

// RedeemReferral handles POST /api/v1/referral/redeem (protected). This is
// entry point (b): an already-authenticated user submitting a referral code
// after the fact, one-time only.
func (h *AuthHandler) RedeemReferral(c *gin.Context) {
	userID := c.GetString(middleware.ContextKeyUserID)

	var req redeemReferralRequest
	if err := c.ShouldBindJSON(&req); err != nil {
		respondError(c, http.StatusBadRequest, "validation_error", err.Error())
		return
	}

	coins, err := h.authSvc.RedeemReferral(c.Request.Context(), userID, req.ReferralCode)
	if err != nil {
		respondAuthError(c, err)
		return
	}

	c.JSON(http.StatusOK, gin.H{"data": redeemReferralResponse{CoinsAwarded: coins}})
}

type updateUsernameRequest struct {
	Username string `json:"username" binding:"required"`
}

// UpdateUsername handles PATCH /api/v1/profile/username (protected).
func (h *AuthHandler) UpdateUsername(c *gin.Context) {
	userID := c.GetString(middleware.ContextKeyUserID)

	var req updateUsernameRequest
	if err := c.ShouldBindJSON(&req); err != nil {
		respondError(c, http.StatusBadRequest, "validation_error", err.Error())
		return
	}

	username, err := h.authSvc.UpdateUsername(c.Request.Context(), userID, req.Username)
	if err != nil {
		respondAuthError(c, err)
		return
	}
	c.JSON(http.StatusOK, gin.H{"data": gin.H{"username": username}})
}

type rewardItemResponse struct {
	ID        string    `json:"id"`
	Kind      string    `json:"kind"`
	Detail    string    `json:"detail"`
	Coins     int       `json:"coins"`
	Claimed   bool      `json:"claimed"`
	CreatedAt time.Time `json:"created_at"`
	// DailyVariant names the Daily type of a daily_done/daily_rank prize;
	// omitted for classic and for every other kind.
	DailyVariant int `json:"daily_variant,omitempty"`
}

// GetRewards handles GET /api/v1/rewards (protected): claimable prizes.
func (h *AuthHandler) GetRewards(c *gin.Context) {
	userID := c.GetString(middleware.ContextKeyUserID)

	view, err := h.authSvc.ListRewards(c.Request.Context(), userID)
	if err != nil {
		respondAuthError(c, err)
		return
	}

	resp := make([]rewardItemResponse, 0, len(view.Items))
	unclaimed := 0
	for _, it := range view.Items {
		if !it.Claimed {
			unclaimed++
		}
		item := rewardItemResponse{
			ID: it.ID, Kind: it.Kind, Detail: it.Detail,
			Coins: it.Coins, Claimed: it.Claimed, CreatedAt: it.CreatedAt,
		}
		if it.Kind == repository.RewardDailyDone || it.Kind == repository.RewardDailyRank {
			if v := service.DailyVariantFromRef(it.Ref); v != config.DailyVariantClassic {
				item.DailyVariant = v
			}
		}
		resp = append(resp, item)
	}
	c.JSON(http.StatusOK, gin.H{"data": gin.H{"items": resp, "unclaimed_count": unclaimed, "coins": view.Coins}})
}

// ClaimReward handles POST /api/v1/rewards/:id/claim (protected).
func (h *AuthHandler) ClaimReward(c *gin.Context) {
	userID := c.GetString(middleware.ContextKeyUserID)

	coins, err := h.authSvc.ClaimReward(c.Request.Context(), userID, c.Param("id"))
	if err != nil {
		respondAuthError(c, err)
		return
	}
	c.JSON(http.StatusOK, gin.H{"data": redeemReferralResponse{CoinsAwarded: coins}})
}

// respondAuthError maps service/repository sentinel errors to HTTP status codes.
func respondAuthError(c *gin.Context, err error) {
	switch {
	case errors.Is(err, service.ErrInvalidPhone):
		respondError(c, http.StatusBadRequest, "invalid_phone", "phone number is not a valid Iran mobile number")
	case errors.Is(err, service.ErrResendCooldown):
		respondError(c, http.StatusTooManyRequests, "resend_cooldown", "please wait before requesting another code")
	case errors.Is(err, service.ErrOTPRateLimited):
		respondError(c, http.StatusTooManyRequests, "rate_limited", "too many code requests for this number today")
	case errors.Is(err, service.ErrSMSFailed):
		slog.Error("send-otp: sms delivery failed", "error", err)
		respondError(c, http.StatusBadGateway, "sms_failed", "the verification SMS could not be sent")
	case errors.Is(err, service.ErrOTPNotRequested):
		respondError(c, http.StatusBadRequest, "otp_not_requested", "no code was requested for this number")
	case errors.Is(err, service.ErrInvalidOTP):
		respondError(c, http.StatusBadRequest, "invalid_code", "the code you entered is incorrect")
	case errors.Is(err, service.ErrOTPExpired):
		respondError(c, http.StatusBadRequest, "code_expired", "this code has expired, request a new one")
	case errors.Is(err, service.ErrOTPMaxAttempts):
		respondError(c, http.StatusTooManyRequests, "too_many_attempts", "too many incorrect attempts, request a new code")
	case errors.Is(err, service.ErrInvalidUsername):
		respondError(c, http.StatusBadRequest, "invalid_username", "username must be 3-20 letters, digits or underscores")
	case errors.Is(err, service.ErrUsernameTaken):
		respondError(c, http.StatusConflict, "username_taken", "this username is already taken")
	case errors.Is(err, service.ErrTooManyAccounts):
		respondError(c, http.StatusTooManyRequests, "too_many_accounts", "too many accounts were created from this connection, try again later")
	case errors.Is(err, service.ErrPhoneTaken):
		respondError(c, http.StatusConflict, "phone_taken", "this phone number could not be linked to the account")
	case errors.Is(err, service.ErrEitaaUnavailable):
		respondError(c, http.StatusServiceUnavailable, "eitaa_unavailable", "sign-in with Eitaa is not set up on this server")
	case errors.Is(err, service.ErrInvalidEitaaData):
		respondError(c, http.StatusBadRequest, "invalid_eitaa_data", "the Eitaa sign-in data is not valid")
	case errors.Is(err, service.ErrEitaaDataExpired):
		respondError(c, http.StatusBadRequest, "eitaa_data_expired", "the Eitaa sign-in data is too old, open the app again")
	case errors.Is(err, service.ErrSelfReferral):
		respondError(c, http.StatusBadRequest, "self_referral", "you cannot use your own referral code")
	case errors.Is(err, service.ErrReferralNotFound):
		respondError(c, http.StatusNotFound, "referral_not_found", "referral code not found")
	case errors.Is(err, repository.ErrReferralAlreadyUsed):
		respondError(c, http.StatusConflict, "referral_already_used", "a referral code has already been used on this account")
	case errors.Is(err, repository.ErrRewardNotFound):
		respondError(c, http.StatusNotFound, "reward_not_found", "reward not found or already claimed")
	case errors.Is(err, service.ErrInvalidToken):
		respondError(c, http.StatusUnauthorized, "invalid_token", "token is invalid or expired")
	case errors.Is(err, service.ErrAccountBanned):
		respondError(c, http.StatusForbidden, "account_banned", "this account has been suspended")
	default:
		slog.Error("auth error", "error", err)
		respondError(c, http.StatusInternalServerError, "internal_error", "an unexpected error occurred")
	}
}

// respondError writes the standard { "error": { "code": "...", "message": "..." } } envelope.
func respondError(c *gin.Context, status int, code, message string) {
	c.JSON(status, gin.H{"error": gin.H{"code": code, "message": message}})
}
