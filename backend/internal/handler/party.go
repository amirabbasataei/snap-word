package handler

import (
	"context"
	"errors"
	"log/slog"
	"net/http"
	"strings"
	"unicode/utf8"

	"github.com/gin-gonic/gin"

	"wordchain/backend/internal/config"
	"wordchain/backend/internal/middleware"
	"wordchain/backend/internal/party"
	"wordchain/backend/internal/service"
)

// PartyTokens checks the access token on the routes that authenticate
// themselves (*service.AuthService).
type PartyTokens interface {
	ParseAccessToken(raw string) (userID, username string, err error)
	IsBanned(ctx context.Context, userID string) (bool, error)
}

// PartyHandler serves the group rooms «اتاق».
type PartyHandler struct {
	svc  *service.PartyService
	auth PartyTokens
}

func NewPartyHandler(svc *service.PartyService, auth PartyTokens) *PartyHandler {
	return &PartyHandler{svc: svc, auth: auth}
}

// PartyRoutes mounts the rooms: the config, the public list and the socket on
// the open group, everything else on the signed-in one.
func PartyRoutes(api, protected *gin.RouterGroup, h *PartyHandler) {
	api.GET("/rooms/config", h.Config)
	api.GET("/rooms", h.List)
	api.GET("/ws/party/:roomID", h.ServeWS)

	protected.POST("/rooms", h.Create)
	protected.POST("/rooms/quick-join", h.QuickJoin)
	protected.POST("/rooms/join", h.JoinByCode)
	protected.POST("/rooms/:id/join", h.Join)
	protected.POST("/rooms/:id/invite", h.Invite)
	protected.GET("/rooms/mine", h.Mine)
}

// fail maps the rooms' errors. The codes are written out one by one so that the
// app's test for untranslated codes can find them.
func (h *PartyHandler) fail(c *gin.Context, op string, err error) {
	switch {
	case errors.Is(err, party.ErrRoomsDisabled):
		respondError(c, http.StatusForbidden, "rooms_disabled", "rooms are not open")
	case errors.Is(err, party.ErrInvalidSettings):
		respondError(c, http.StatusBadRequest, "invalid_room_settings", "the room settings are out of range")
	case errors.Is(err, party.ErrRoomNotFound):
		respondError(c, http.StatusNotFound, "room_not_found", "no such room")
	case errors.Is(err, party.ErrRoomFull):
		respondError(c, http.StatusConflict, "room_full", "every seat is taken")
	case errors.Is(err, party.ErrRoomStarted):
		respondError(c, http.StatusConflict, "room_started", "the game has already started")
	case errors.Is(err, party.ErrAlreadyInRoom):
		respondError(c, http.StatusConflict, "already_in_room", "you are already in a room or a match")
	case errors.Is(err, party.ErrNoOpenRoom):
		respondError(c, http.StatusNotFound, "no_open_room", "no open room to join")
	case errors.Is(err, party.ErrNotRoomHost):
		respondError(c, http.StatusForbidden, "not_room_host", "only the host may do this")
	case errors.Is(err, service.ErrInsufficientCoins):
		respondError(c, http.StatusPaymentRequired, "insufficient_coins", "not enough coins for the entry fee")
	default:
		slog.Error("party: request failed", "op", op, "userID", c.GetString(middleware.ContextKeyUserID), "error", err)
		respondError(c, http.StatusInternalServerError, "internal_error", "could not complete the request")
	}
}

// Config handles GET /api/v1/rooms/config. It answers while rooms are off too:
// it is how the app learns that they are.
func (h *PartyHandler) Config(c *gin.Context) {
	c.JSON(http.StatusOK, gin.H{"data": h.svc.Config(c.Request.Context())})
}

// List handles GET /api/v1/rooms. A Bearer token adds my_room_id.
func (h *PartyHandler) List(c *gin.Context) {
	userID := ""
	if parts := strings.SplitN(c.GetHeader("Authorization"), " ", 2); len(parts) == 2 && strings.EqualFold(parts[0], "Bearer") {
		if id, _, err := h.auth.ParseAccessToken(parts[1]); err == nil {
			userID = id
		}
	}
	rooms, mine, err := h.svc.List(c.Request.Context(), userID)
	if err != nil {
		h.fail(c, "list", err)
		return
	}
	data := gin.H{"rooms": rooms}
	if mine != "" {
		data["my_room_id"] = mine
	}
	c.JSON(http.StatusOK, gin.H{"data": data})
}

// Mine handles GET /api/v1/rooms/mine; room is null when the player sits in none.
func (h *PartyHandler) Mine(c *gin.Context) {
	room, err := h.svc.Mine(c.Request.Context(), c.GetString(middleware.ContextKeyUserID))
	if err != nil {
		h.fail(c, "mine", err)
		return
	}
	c.JSON(http.StatusOK, gin.H{"data": gin.H{"room": room}})
}

type createRoomRequest struct {
	Mode       *party.Mode           `json:"mode"`
	Visibility *party.Visibility     `json:"visibility"`
	Seats      *int                  `json:"seats"`
	Fee        *int                  `json:"fee"`
	TurnSec    *int                  `json:"turn_sec"`
	DropMs     *int                  `json:"drop_ms"`
	FloorSec   *int                  `json:"floor_sec"`
	Target     *int                  `json:"target"`
	Rules      map[party.Rule]string `json:"rules"` // the rules that are on, each with its letter
}

// settings overlays what the request names on a new room's defaults.
func (req createRoomRequest) settings() (party.Settings, party.Visibility, error) {
	s := party.DefaultSettings()
	v := party.VisibilityPublic
	if req.Visibility != nil {
		v = *req.Visibility
	}
	if v != party.VisibilityPublic && v != party.VisibilityPrivate {
		return s, v, party.ErrInvalidSettings
	}
	if req.Mode != nil {
		s.Mode = *req.Mode
	}
	set := func(dst, src *int) {
		if src != nil {
			*dst = *src
		}
	}
	set(&s.Seats, req.Seats)
	set(&s.Fee, req.Fee)
	set(&s.TurnSec, req.TurnSec)
	set(&s.DropMs, req.DropMs)
	set(&s.FloorSec, req.FloorSec)
	set(&s.Target, req.Target)
	if req.Rules != nil {
		s.Letters = map[party.Rule]rune{}
		for rule, letter := range req.Rules {
			r, size := utf8.DecodeRuneInString(letter)
			if size == 0 || size != len(letter) {
				return s, v, party.ErrInvalidSettings
			}
			s.Letters[rule] = r
		}
	}
	return s, v, nil
}

func (h *PartyHandler) room(c *gin.Context, op string, room *service.PartyRoomRef, err error) {
	if err != nil {
		h.fail(c, op, err)
		return
	}
	c.JSON(http.StatusOK, gin.H{"data": room})
}

// Create handles POST /api/v1/rooms.
func (h *PartyHandler) Create(c *gin.Context) {
	var req createRoomRequest
	if err := c.ShouldBindJSON(&req); err != nil {
		respondError(c, http.StatusBadRequest, "invalid_body", err.Error())
		return
	}
	settings, visibility, err := req.settings()
	if err != nil {
		h.fail(c, "create", err)
		return
	}
	room, err := h.svc.Create(c.Request.Context(), c.GetString(middleware.ContextKeyUserID), settings, visibility)
	h.room(c, "create", room, err)
}

// QuickJoin handles POST /api/v1/rooms/quick-join.
func (h *PartyHandler) QuickJoin(c *gin.Context) {
	room, err := h.svc.QuickJoin(c.Request.Context(), c.GetString(middleware.ContextKeyUserID))
	h.room(c, "quick_join", room, err)
}

// JoinByCode handles POST /api/v1/rooms/join {code}.
func (h *PartyHandler) JoinByCode(c *gin.Context) {
	var req struct {
		Code string `json:"code" binding:"required"`
	}
	if err := c.ShouldBindJSON(&req); err != nil {
		respondError(c, http.StatusBadRequest, "invalid_body", err.Error())
		return
	}
	room, err := h.svc.JoinByCode(c.Request.Context(), c.GetString(middleware.ContextKeyUserID), req.Code)
	h.room(c, "join_code", room, err)
}

// Join handles POST /api/v1/rooms/:id/join.
func (h *PartyHandler) Join(c *gin.Context) {
	room, err := h.svc.Join(c.Request.Context(), c.GetString(middleware.ContextKeyUserID), c.Param("id"))
	h.room(c, "join", room, err)
}

// Invite handles POST /api/v1/rooms/:id/invite {user_ids}.
func (h *PartyHandler) Invite(c *gin.Context) {
	var req struct {
		UserIDs []string `json:"user_ids"`
	}
	if err := c.ShouldBindJSON(&req); err != nil || len(req.UserIDs) == 0 || len(req.UserIDs) > config.PartyInviteMaxUsers {
		respondError(c, http.StatusBadRequest, "invalid_body", "user_ids must name 1 to 20 friends")
		return
	}
	invited, err := h.svc.Invite(c.Request.Context(), c.GetString(middleware.ContextKeyUserID), c.Param("id"), req.UserIDs)
	if err != nil {
		h.fail(c, "invite", err)
		return
	}
	c.JSON(http.StatusOK, gin.H{"data": gin.H{"invited": invited}})
}

// ServeWS handles GET /api/v1/ws/party/:roomID?token=. The token is checked
// here, as on the other sockets: a handshake carries no Authorization header.
func (h *PartyHandler) ServeWS(c *gin.Context) {
	token := c.Query("token")
	if token == "" {
		respondError(c, http.StatusUnauthorized, "missing_token", "token query param required")
		return
	}
	userID, _, err := h.auth.ParseAccessToken(token)
	if err != nil {
		respondError(c, http.StatusUnauthorized, "invalid_token", "invalid or expired token")
		return
	}
	banned, err := h.auth.IsBanned(c.Request.Context(), userID)
	if err != nil {
		slog.Error("party: ban check failed", "userID", userID, "error", err)
		respondError(c, http.StatusInternalServerError, "internal_error", "could not verify the account")
		return
	}
	if banned {
		respondError(c, http.StatusForbidden, "account_banned", "this account has been suspended")
		return
	}

	roomID := c.Param("roomID")
	if !h.svc.CanConnect(roomID, userID) {
		if !h.svc.Enabled(c.Request.Context()) {
			h.fail(c, "socket", party.ErrRoomsDisabled)
			return
		}
		h.fail(c, "socket", party.ErrRoomNotFound)
		return
	}
	conn, err := upgrader.Upgrade(c.Writer, c.Request, nil)
	if err != nil {
		slog.Error("party: upgrade failed", "room", roomID, "userID", userID, "error", err)
		return
	}
	if err := h.svc.Serve(roomID, userID, conn); err != nil {
		slog.Warn("party: socket rejected", "room", roomID, "userID", userID, "error", err)
	}
}
