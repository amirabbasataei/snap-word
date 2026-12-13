package handler

import (
	"errors"
	"log/slog"
	"net/http"
	"time"

	"github.com/gin-gonic/gin"

	"wordchain/backend/internal/middleware"
	"wordchain/backend/internal/repository"
	"wordchain/backend/internal/service"
)

// ChallengeHandler exposes the friend challenge endpoints.
type ChallengeHandler struct {
	svc *service.ChallengeService
}

func NewChallengeHandler(svc *service.ChallengeService) *ChallengeHandler {
	return &ChallengeHandler{svc: svc}
}

type createChallengeBody struct {
	ChallengedID string `json:"challenged_id" binding:"required"`
	Mode         string `json:"mode"          binding:"required"`
}

type respondChallengeBody struct {
	Action string `json:"action" binding:"required"`
}

type challengeResponse struct {
	ID                 string    `json:"id"`
	ChallengerID       string    `json:"challenger_id"`
	ChallengerUsername string    `json:"challenger_username,omitempty"`
	ChallengedID       string    `json:"challenged_id"`
	ChallengedUsername string    `json:"challenged_username,omitempty"`
	Mode               string    `json:"mode"`
	Status             string    `json:"status"`
	RoomID             *string   `json:"room_id,omitempty"`
	CreatedAt          time.Time `json:"created_at"`
	ExpiresAt          time.Time `json:"expires_at"`
	// An earlier unanswered invitation was returned; nothing new was sent.
	AlreadySent bool `json:"already_sent,omitempty"`
}

// Create handles POST /api/v1/challenges.
func (h *ChallengeHandler) Create(c *gin.Context) {
	challengerID := c.GetString(middleware.ContextKeyUserID)

	var req createChallengeBody
	if err := c.ShouldBindJSON(&req); err != nil {
		respondError(c, http.StatusBadRequest, "invalid_body", err.Error())
		return
	}
	if req.Mode != "classic" {
		respondError(c, http.StatusBadRequest, "invalid_mode", "mode must be classic")
		return
	}

	ch, err := h.svc.CreateChallenge(c.Request.Context(), challengerID, req.ChallengedID, req.Mode)
	if err != nil {
		switch {
		case errors.Is(err, service.ErrSelfChallenge):
			respondError(c, http.StatusBadRequest, "self_challenge", "you cannot challenge yourself")
		case errors.Is(err, service.ErrPlayerNotFound):
			respondError(c, http.StatusNotFound, "player_not_found", "player not found")
		case errors.Is(err, service.ErrInsufficientCoins):
			respondError(c, http.StatusPaymentRequired, "insufficient_coins", "not enough coins for the entry fee")
		case errors.Is(err, service.ErrAccountBanned):
			respondError(c, http.StatusForbidden, "account_banned", "this account has been suspended")
		default:
			slog.Error("CreateChallenge failed", "challengerID", challengerID, "error", err)
			respondError(c, http.StatusInternalServerError, "internal_error", "failed to create challenge")
		}
		return
	}

	c.JSON(http.StatusCreated, gin.H{"data": toChallResp(ch)})
}

// Respond handles POST /api/v1/challenges/:id/respond.
func (h *ChallengeHandler) Respond(c *gin.Context) {
	responderID := c.GetString(middleware.ContextKeyUserID)
	challengeID := c.Param("id")

	var req respondChallengeBody
	if err := c.ShouldBindJSON(&req); err != nil {
		respondError(c, http.StatusBadRequest, "invalid_body", err.Error())
		return
	}
	if req.Action != "accept" && req.Action != "decline" {
		respondError(c, http.StatusBadRequest, "invalid_action", "action must be accept or decline")
		return
	}

	roomID, err := h.svc.RespondToChallenge(c.Request.Context(), challengeID, responderID, req.Action)
	if err != nil {
		switch {
		case errors.Is(err, service.ErrChallengeNotFound):
			respondError(c, http.StatusNotFound, "challenge_not_found", "challenge not found")
		case errors.Is(err, service.ErrNotChallenged):
			respondError(c, http.StatusForbidden, "not_challenged", "you are not the challenged player")
		case errors.Is(err, service.ErrChallengeExpired):
			respondError(c, http.StatusConflict, "challenge_expired", "challenge is no longer pending")
		case errors.Is(err, service.ErrInsufficientCoins):
			respondError(c, http.StatusPaymentRequired, "insufficient_coins", "not enough coins for the entry fee")
		case errors.Is(err, service.ErrChallengerCannotAfford):
			respondError(c, http.StatusConflict, "challenger_cannot_afford", "the challenger can no longer afford the entry fee")
		default:
			slog.Error("RespondToChallenge failed", "challengeID", challengeID, "error", err)
			respondError(c, http.StatusInternalServerError, "internal_error", "failed to respond to challenge")
		}
		return
	}

	resp := gin.H{"action": req.Action}
	if roomID != "" {
		resp["room_id"] = roomID
	}
	c.JSON(http.StatusOK, gin.H{"data": resp})
}

// Get handles GET /api/v1/challenges/:id — the challenger polls it to learn
// when the challenged player accepted and which room to join.
func (h *ChallengeHandler) Get(c *gin.Context) {
	userID := c.GetString(middleware.ContextKeyUserID)

	ch, err := h.svc.GetChallenge(c.Request.Context(), c.Param("id"), userID)
	if errors.Is(err, service.ErrChallengeNotFound) {
		respondError(c, http.StatusNotFound, "challenge_not_found", "challenge not found")
		return
	}
	if err != nil {
		slog.Error("GetChallenge failed", "userID", userID, "error", err)
		respondError(c, http.StatusInternalServerError, "internal_error", "failed to fetch challenge")
		return
	}
	c.JSON(http.StatusOK, gin.H{"data": toChallResp(ch)})
}

// GetPending handles GET /api/v1/challenges/pending.
func (h *ChallengeHandler) GetPending(c *gin.Context) {
	userID := c.GetString(middleware.ContextKeyUserID)

	challenges, err := h.svc.GetPendingChallenges(c.Request.Context(), userID)
	if err != nil {
		slog.Error("GetPendingChallenges failed", "userID", userID, "error", err)
		respondError(c, http.StatusInternalServerError, "internal_error", "failed to fetch pending challenges")
		return
	}

	resp := make([]challengeResponse, 0, len(challenges))
	for _, ch := range challenges {
		resp = append(resp, toChallResp(ch))
	}
	c.JSON(http.StatusOK, gin.H{"data": resp})
}

// GetJoinable handles GET /api/v1/challenges/joinable — challenges the caller
// sent that were accepted and whose room is waiting for the caller.
func (h *ChallengeHandler) GetJoinable(c *gin.Context) {
	userID := c.GetString(middleware.ContextKeyUserID)

	challenges, err := h.svc.GetJoinableChallenges(c.Request.Context(), userID)
	if err != nil {
		slog.Error("GetJoinableChallenges failed", "userID", userID, "error", err)
		respondError(c, http.StatusInternalServerError, "internal_error", "failed to fetch joinable challenges")
		return
	}

	resp := make([]challengeResponse, 0, len(challenges))
	for _, ch := range challenges {
		resp = append(resp, toChallResp(ch))
	}
	c.JSON(http.StatusOK, gin.H{"data": resp})
}

func toChallResp(ch *repository.FriendChallenge) challengeResponse {
	return challengeResponse{
		ID:                 ch.ID,
		ChallengerID:       ch.ChallengerID,
		ChallengerUsername: ch.ChallengerUsername,
		ChallengedID:       ch.ChallengedID,
		ChallengedUsername: ch.ChallengedUsername,
		Mode:               ch.Mode,
		Status:             ch.Status,
		RoomID:             ch.RoomID,
		CreatedAt:          ch.CreatedAt,
		ExpiresAt:          ch.ExpiresAt,
		AlreadySent:        ch.AlreadySent,
	}
}
