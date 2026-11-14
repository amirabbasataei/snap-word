package handler

import (
	"context"
	"errors"
	"log/slog"
	"net/http"

	"github.com/gin-gonic/gin"

	"wordchain/backend/internal/middleware"
	"wordchain/backend/internal/service"
)

// MatchHandler exposes the matchmaking queue endpoints.
type MatchHandler struct {
	svc *service.MatchmakingService
}

func NewMatchHandler(svc *service.MatchmakingService) *MatchHandler {
	return &MatchHandler{svc: svc}
}

type joinQueueRequest struct {
	Mode string `json:"mode" binding:"required"`
	// AskBeforeAI: when nobody is found in time, answer `no_opponent` instead
	// of starting an AI game; the app asks the player, then calls StartAI.
	AskBeforeAI bool `json:"ask_before_ai"`
	// Old apps may still send "difficulty"; the server ignores it — the
	// fallback AI level comes from the player's rating (config.FallbackAILevels).
}

// JoinQueue handles POST /api/v1/match/queue.
//
// Long-polls until the player is matched with a human opponent or, after
// AIFallbackWaitSec seconds, either an AI opponent or (ask_before_ai) a
// `no_opponent` answer with no room. Returns the roomID to connect to via
// GET /api/v1/ws/game/:roomID.
func (h *MatchHandler) JoinQueue(c *gin.Context) {
	userID := c.GetString(middleware.ContextKeyUserID)

	var req joinQueueRequest
	if err := c.ShouldBindJSON(&req); err != nil {
		respondError(c, http.StatusBadRequest, "invalid_body", err.Error())
		return
	}
	if req.Mode != "classic" {
		respondError(c, http.StatusBadRequest, "invalid_mode", "mode must be classic")
		return
	}
	res, err := h.svc.Join(c.Request.Context(), userID, req.Mode, req.AskBeforeAI)
	if err != nil {
		switch {
		case errors.Is(err, service.ErrInsufficientCoins):
			respondError(c, http.StatusPaymentRequired, "insufficient_coins", "not enough coins for the entry fee")
		case errors.Is(err, service.ErrAccountBanned):
			respondError(c, http.StatusForbidden, "account_banned", "this account has been suspended")
		case errors.Is(err, context.Canceled), err.Error() == "cancelled":
			c.JSON(http.StatusNoContent, nil)
		default:
			respondError(c, http.StatusGatewayTimeout, "no_match", "could not find an opponent")
		}
		return
	}

	if res.NoOpponent {
		c.JSON(http.StatusOK, gin.H{"data": gin.H{
			"no_opponent": true,
			"mode":        req.Mode,
		}})
		return
	}

	c.JSON(http.StatusOK, gin.H{"data": gin.H{
		"room_id": res.RoomID,
		"is_ai":   res.IsAI,
		"mode":    req.Mode,
	}})
}

// StartAI handles POST /api/v1/match/ai: the player was told no opponent was
// found and chose to play the AI. Returns the room to connect to; no entry
// fee is involved.
func (h *MatchHandler) StartAI(c *gin.Context) {
	userID := c.GetString(middleware.ContextKeyUserID)

	var req joinQueueRequest
	if err := c.ShouldBindJSON(&req); err != nil {
		respondError(c, http.StatusBadRequest, "invalid_body", err.Error())
		return
	}
	if req.Mode != "classic" {
		respondError(c, http.StatusBadRequest, "invalid_mode", "mode must be classic")
		return
	}
	roomID, err := h.svc.StartAIMatch(c.Request.Context(), userID, req.Mode)
	if err != nil {
		switch {
		case errors.Is(err, service.ErrAccountBanned):
			respondError(c, http.StatusForbidden, "account_banned", "this account has been suspended")
		case err.Error() == "already_in_queue":
			respondError(c, http.StatusConflict, "already_in_queue", "already searching for a match")
		default:
			slog.Error("match: start AI failed", "user", userID, "error", err)
			respondError(c, http.StatusInternalServerError, "internal_error", "could not start the game")
		}
		return
	}

	c.JSON(http.StatusOK, gin.H{"data": gin.H{
		"room_id": roomID,
		"is_ai":   true,
		"mode":    req.Mode,
	}})
}

// CancelQueue handles DELETE /api/v1/match/queue.
// Query param: mode (default "classic").
func (h *MatchHandler) CancelQueue(c *gin.Context) {
	userID := c.GetString(middleware.ContextKeyUserID)
	mode := c.DefaultQuery("mode", "classic")

	_ = h.svc.Cancel(c.Request.Context(), userID, mode)
	c.JSON(http.StatusOK, gin.H{"data": gin.H{"cancelled": true}})
}
