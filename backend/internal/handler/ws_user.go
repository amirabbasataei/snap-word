package handler

import (
	"log/slog"
	"net/http"

	"github.com/gin-gonic/gin"

	"wordchain/backend/internal/service"
	"wordchain/backend/internal/ws"
)

// UserWSHandler serves the per-user event socket (see ws.UserHub).
type UserWSHandler struct {
	hub     *ws.UserHub
	authSvc *service.AuthService
}

func NewUserWSHandler(hub *ws.UserHub, authSvc *service.AuthService) *UserWSHandler {
	return &UserWSHandler{hub: hub, authSvc: authSvc}
}

// Serve handles GET /api/v1/ws/user?token=<access JWT>. The handshake cannot
// carry an Authorization header, so it authenticates like ws/game does.
func (h *UserWSHandler) Serve(c *gin.Context) {
	token := c.Query("token")
	if token == "" {
		respondError(c, http.StatusUnauthorized, "missing_token", "token query param required")
		return
	}
	userID, _, err := h.authSvc.ParseAccessToken(token)
	if err != nil {
		respondError(c, http.StatusUnauthorized, "invalid_token", "invalid or expired token")
		return
	}
	banned, err := h.authSvc.IsBanned(c.Request.Context(), userID)
	if err != nil {
		slog.Error("user ws: ban check failed", "userID", userID, "error", err)
		respondError(c, http.StatusInternalServerError, "internal_error", "could not verify the account")
		return
	}
	if banned {
		respondError(c, http.StatusForbidden, "account_banned", "this account has been suspended")
		return
	}

	conn, err := upgrader.Upgrade(c.Writer, c.Request, nil)
	if err != nil {
		slog.Error("user ws: upgrade failed", "userID", userID, "error", err)
		return
	}
	slog.Info("user ws: connected", "userID", userID)
	h.hub.Serve(userID, conn) // blocks until the socket closes
}
