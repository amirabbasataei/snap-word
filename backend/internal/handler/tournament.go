package handler

import (
	"errors"
	"log/slog"
	"net/http"
	"strconv"
	"strings"

	"github.com/gin-gonic/gin"

	"wordchain/backend/internal/middleware"
	"wordchain/backend/internal/repository"
	"wordchain/backend/internal/service"
)

// TournamentHandler exposes «تورنمنت» to players and to the admin.
type TournamentHandler struct {
	svc  *service.TournamentService
	auth tokenParser
}

func NewTournamentHandler(svc *service.TournamentService, auth tokenParser) *TournamentHandler {
	return &TournamentHandler{svc: svc, auth: auth}
}

// optionalUID is the caller's id from a valid Bearer token, or "" for a guest
// (the edition and the bracket are public). A token that is sent but expired
// or invalid is answered 401 (ok=false, response written): reading it as a
// guest hid the player's own seat and the «شروع بازی» button, and the app only
// refreshes its access token on a 401.
func (h *TournamentHandler) optionalUID(c *gin.Context) (id string, ok bool) {
	header := c.GetHeader("Authorization")
	if header == "" {
		return "", true
	}
	parts := strings.SplitN(header, " ", 2)
	if len(parts) == 2 && strings.EqualFold(parts[0], "Bearer") {
		if id, _, err := h.auth.ParseAccessToken(parts[1]); err == nil {
			return id, true
		}
	}
	c.AbortWithStatusJSON(http.StatusUnauthorized, gin.H{"error": gin.H{"code": "invalid_token", "message": "token is invalid or expired"}})
	return "", false
}

// data answers {"data": v}; a nil view (no tournament / no bracket yet) is {"data": null}.
func (h *TournamentHandler) data(c *gin.Context, v any, isNil bool, err error) {
	if err != nil {
		h.fail(c, err)
		return
	}
	if isNil {
		c.JSON(http.StatusOK, gin.H{"data": nil})
		return
	}
	c.JSON(http.StatusOK, gin.H{"data": v})
}

func (h *TournamentHandler) fail(c *gin.Context, err error) {
	switch {
	case errors.Is(err, service.ErrTournamentNoEdition):
		respondError(c, http.StatusNotFound, "tournament_not_found", "no such tournament")
	case errors.Is(err, service.ErrTournamentPhoneNeeded):
		respondError(c, http.StatusForbidden, "phone_not_verified", "a verified phone number is required")
	case errors.Is(err, repository.ErrTournamentFull):
		respondError(c, http.StatusConflict, "tournament_full", "all seats are taken")
	case errors.Is(err, repository.ErrTournamentNotWaiting):
		respondError(c, http.StatusConflict, "tournament_not_full", "there are free seats, register instead")
	case errors.Is(err, repository.ErrTournamentClosed):
		respondError(c, http.StatusConflict, "tournament_closed", "registration is closed")
	case errors.Is(err, repository.ErrTournamentNotEntered):
		respondError(c, http.StatusConflict, "tournament_not_registered", "register for the tournament first")
	case errors.Is(err, service.ErrTournamentNotDrawn):
		respondError(c, http.StatusConflict, "tournament_not_drawn", "the bracket has not been drawn yet")
	case errors.Is(err, service.ErrTournamentNotStarted):
		respondError(c, http.StatusConflict, "tournament_round_not_started", "your round has not started yet")
	case errors.Is(err, service.ErrTournamentNoMatch):
		respondError(c, http.StatusNotFound, "tournament_no_match", "you have no match to play now")
	case errors.Is(err, service.ErrTournamentLate):
		respondError(c, http.StatusConflict, "tournament_late", "the match start window has passed")
	case errors.Is(err, service.ErrTournamentNoPrize):
		respondError(c, http.StatusNotFound, "tournament_no_prize", "you have no prize to claim")
	default:
		slog.Error("tournament request failed", "error", err)
		respondError(c, http.StatusInternalServerError, "internal_error", "could not complete the request")
	}
}

func uid(c *gin.Context) string { return c.GetString(middleware.ContextKeyUserID) }

// Badges handles GET /api/v1/profile/badges (protected): the caller's
// tournament badges.
func (h *TournamentHandler) Badges(c *gin.Context) {
	v, err := h.svc.Badges(c.Request.Context(), uid(c))
	h.data(c, v, v == nil, err)
}

// Overview handles GET /api/v1/tournaments (public): the active and finished
// tournaments of the Tournament tab.
func (h *TournamentHandler) Overview(c *gin.Context) {
	id, ok := h.optionalUID(c)
	if !ok {
		return
	}
	v, err := h.svc.Overview(c.Request.Context(), id)
	h.data(c, v, v == nil, err)
}

// Registration handles GET /api/v1/tournaments/:id (public; a Bearer token adds
// the caller's own seat).
func (h *TournamentHandler) Registration(c *gin.Context) {
	id, ok := h.optionalUID(c)
	if !ok {
		return
	}
	v, err := h.svc.Registration(c.Request.Context(), id, c.Param("id"))
	h.data(c, v, v == nil, err)
}

// Register handles POST /api/v1/tournaments/:id/register.
func (h *TournamentHandler) Register(c *gin.Context) {
	v, err := h.svc.Register(c.Request.Context(), uid(c), c.Param("id"))
	h.data(c, v, v == nil, err)
}

// Cancel handles DELETE /api/v1/tournaments/:id/register.
func (h *TournamentHandler) Cancel(c *gin.Context) {
	v, err := h.svc.CancelRegistration(c.Request.Context(), uid(c), c.Param("id"))
	h.data(c, v, v == nil, err)
}

// JoinWaiting handles POST /api/v1/tournaments/:id/waiting.
func (h *TournamentHandler) JoinWaiting(c *gin.Context) {
	v, err := h.svc.JoinWaiting(c.Request.Context(), uid(c), c.Param("id"))
	h.data(c, v, v == nil, err)
}

// LeaveWaiting handles DELETE /api/v1/tournaments/:id/waiting (same effect as cancel).
func (h *TournamentHandler) LeaveWaiting(c *gin.Context) { h.Cancel(c) }

// Reminder handles PUT /api/v1/tournaments/:id/reminder {"on": bool}.
func (h *TournamentHandler) Reminder(c *gin.Context) {
	var body struct {
		On bool `json:"on"`
	}
	if err := c.ShouldBindJSON(&body); err != nil {
		respondError(c, http.StatusBadRequest, "validation_error", "on must be true or false")
		return
	}
	v, err := h.svc.SetReminder(c.Request.Context(), uid(c), c.Param("id"), body.On)
	h.data(c, v, v == nil, err)
}

// Bracket handles GET /api/v1/tournaments/:id/bracket (public, like the edition).
func (h *TournamentHandler) Bracket(c *gin.Context) {
	id, ok := h.optionalUID(c)
	if !ok {
		return
	}
	v, err := h.svc.Bracket(c.Request.Context(), id, c.Param("id"))
	h.data(c, v, v == nil, err)
}

// JoinMatch handles POST /api/v1/tournaments/:id/match/join → {"room_id": ...}.
func (h *TournamentHandler) JoinMatch(c *gin.Context) {
	room, err := h.svc.JoinMyMatch(c.Request.Context(), uid(c), c.Param("id"))
	if err != nil {
		h.fail(c, err)
		return
	}
	c.JSON(http.StatusOK, gin.H{"data": gin.H{"room_id": room}})
}

// ClaimPrize handles POST /api/v1/tournaments/:id/prize/claim.
func (h *TournamentHandler) ClaimPrize(c *gin.Context) {
	v, err := h.svc.ClaimPrize(c.Request.Context(), uid(c), c.Param("id"))
	h.data(c, v, v == nil, err)
}

// ─── admin ────────────────────────────────────────────────────────────────

type tournamentBody struct {
	service.TournamentEditionInput
	Reason string `json:"reason"`
}

// AdminList handles GET /api/v1/admin/tournaments.
func (h *TournamentHandler) AdminList(c *gin.Context) {
	out, err := h.svc.AdminList(c.Request.Context())
	h.adminRespond(c, out, err)
}

// AdminGet handles GET /api/v1/admin/tournaments/:id.
func (h *TournamentHandler) AdminGet(c *gin.Context) {
	out, err := h.svc.AdminGet(c.Request.Context(), c.Param("id"))
	h.adminRespond(c, out, err)
}

// AdminMarkPaid handles POST /api/v1/admin/tournaments/:id/prizes/:userId/paid.
func (h *TournamentHandler) AdminMarkPaid(c *gin.Context) {
	var body struct {
		Reason string `json:"reason"`
	}
	if !bindBody(c, &body) {
		return
	}
	out, err := h.svc.AdminMarkDataPaid(c.Request.Context(), middleware.AdminActor(c), c.Param("id"), c.Param("userId"), body.Reason)
	h.adminRespond(c, out, err)
}

// AdminRemovePlayer handles POST /api/v1/admin/tournaments/:id/players/:userId/remove
// (before the draw).
func (h *TournamentHandler) AdminRemovePlayer(c *gin.Context) {
	var body struct {
		Reason string `json:"reason"`
	}
	if !bindBody(c, &body) {
		return
	}
	out, err := h.svc.AdminRemovePlayer(c.Request.Context(), middleware.AdminActor(c), c.Param("id"), c.Param("userId"), body.Reason)
	h.adminRespond(c, out, err)
}

// AdminCreate handles POST /api/v1/admin/tournaments.
func (h *TournamentHandler) AdminCreate(c *gin.Context) {
	var body tournamentBody
	if !bindBody(c, &body) {
		return
	}
	out, err := h.svc.AdminCreate(c.Request.Context(), middleware.AdminActor(c), body.TournamentEditionInput, body.Reason)
	h.adminRespond(c, out, err)
}

// AdminUpdate handles PUT /api/v1/admin/tournaments/:id (before the draw).
func (h *TournamentHandler) AdminUpdate(c *gin.Context) {
	var body tournamentBody
	if !bindBody(c, &body) {
		return
	}
	out, err := h.svc.AdminUpdate(c.Request.Context(), middleware.AdminActor(c), c.Param("id"), body.TournamentEditionInput, body.Reason)
	h.adminRespond(c, out, err)
}

// AdminCancel handles POST /api/v1/admin/tournaments/:id/cancel.
func (h *TournamentHandler) AdminCancel(c *gin.Context) {
	var body struct {
		Reason string `json:"reason"`
	}
	if !bindBody(c, &body) {
		return
	}
	out, err := h.svc.AdminCancel(c.Request.Context(), middleware.AdminActor(c), c.Param("id"), body.Reason)
	h.adminRespond(c, out, err)
}

func (h *TournamentHandler) adminRespond(c *gin.Context, out any, err error) {
	switch {
	case err == nil:
		c.JSON(http.StatusOK, gin.H{"data": out})
	case errors.Is(err, service.ErrReasonRequired):
		adminError(c, http.StatusBadRequest, "reason_required",
			"a reason of "+strconv.Itoa(service.AdminReasonMinRunes)+"-"+strconv.Itoa(service.AdminReasonMaxRunes)+" characters is required")
	case errors.Is(err, service.ErrInvalidTournament):
		adminError(c, http.StatusBadRequest, "invalid_tournament",
			"title (1-80), a future start, capacity 4, 8, 16, 32, 64, 128 or 256, round 5-240 min, no-show 1..round-1 min and non-negative prizes are required")
	case errors.Is(err, service.ErrTournamentNotEditable):
		adminError(c, http.StatusConflict, "tournament_not_editable", "the tournament was already drawn, cancelled or finished")
	case errors.Is(err, repository.ErrTournamentCapacityTooSmall):
		adminError(c, http.StatusConflict, "capacity_too_small", "more players are registered than the new capacity")
	case errors.Is(err, repository.ErrTournamentNotEntered):
		adminError(c, http.StatusNotFound, "player_not_in_tournament", "this player is not in the tournament")
	case errors.Is(err, repository.ErrTournamentNotFound):
		adminError(c, http.StatusNotFound, "not_found", "no such tournament edition")
	default:
		slog.Error("admin tournament request failed", "error", err)
		adminError(c, http.StatusInternalServerError, "internal_error", "could not complete the request")
	}
}
