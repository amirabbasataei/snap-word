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

// LeagueHandler exposes «لیگ حذفی» to players and to the admin.
type LeagueHandler struct {
	svc  *service.LeagueService
	auth tokenParser
}

func NewLeagueHandler(svc *service.LeagueService, auth tokenParser) *LeagueHandler {
	return &LeagueHandler{svc: svc, auth: auth}
}

// optionalUID is the caller's id from a valid Bearer token, or "" for a guest
// (the edition and the bracket are public). A token that is sent but expired
// or invalid is answered 401 (ok=false, response written): reading it as a
// guest hid the player's own seat and the «شروع بازی» button, and the app only
// refreshes its access token on a 401.
func (h *LeagueHandler) optionalUID(c *gin.Context) (id string, ok bool) {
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

// data answers {"data": v}; a nil view (no league / no bracket yet) is {"data": null}.
func (h *LeagueHandler) data(c *gin.Context, v any, isNil bool, err error) {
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

func (h *LeagueHandler) fail(c *gin.Context, err error) {
	switch {
	case errors.Is(err, service.ErrLeagueNoEdition):
		respondError(c, http.StatusNotFound, "league_not_found", "no league is scheduled")
	case errors.Is(err, service.ErrLeaguePhoneNeeded):
		respondError(c, http.StatusForbidden, "phone_not_verified", "a verified phone number is required")
	case errors.Is(err, repository.ErrLeagueFull):
		respondError(c, http.StatusConflict, "league_full", "all seats are taken")
	case errors.Is(err, repository.ErrLeagueNotWaiting):
		respondError(c, http.StatusConflict, "league_not_full", "there are free seats, register instead")
	case errors.Is(err, repository.ErrLeagueClosed):
		respondError(c, http.StatusConflict, "league_closed", "registration is closed")
	case errors.Is(err, repository.ErrLeagueNotEntered):
		respondError(c, http.StatusConflict, "league_not_registered", "register for the league first")
	case errors.Is(err, service.ErrLeagueNotDrawn):
		respondError(c, http.StatusConflict, "league_not_drawn", "the bracket has not been drawn yet")
	case errors.Is(err, service.ErrLeagueNotStarted):
		respondError(c, http.StatusConflict, "league_round_not_started", "your round has not started yet")
	case errors.Is(err, service.ErrLeagueNoMatch):
		respondError(c, http.StatusNotFound, "league_no_match", "you have no match to play now")
	case errors.Is(err, service.ErrLeagueLate):
		respondError(c, http.StatusConflict, "league_late", "the match start window has passed")
	case errors.Is(err, service.ErrLeagueNoPrize):
		respondError(c, http.StatusNotFound, "league_no_prize", "you have no prize to claim")
	default:
		slog.Error("league request failed", "error", err)
		respondError(c, http.StatusInternalServerError, "internal_error", "could not complete the request")
	}
}

func uid(c *gin.Context) string { return c.GetString(middleware.ContextKeyUserID) }

// Registration handles GET /api/v1/league (public; a Bearer token adds the
// caller's own seat).
func (h *LeagueHandler) Registration(c *gin.Context) {
	id, ok := h.optionalUID(c)
	if !ok {
		return
	}
	v, err := h.svc.Registration(c.Request.Context(), id)
	h.data(c, v, v == nil, err)
}

// Register handles POST /api/v1/league/register.
func (h *LeagueHandler) Register(c *gin.Context) {
	v, err := h.svc.Register(c.Request.Context(), uid(c))
	h.data(c, v, v == nil, err)
}

// Cancel handles DELETE /api/v1/league/register.
func (h *LeagueHandler) Cancel(c *gin.Context) {
	v, err := h.svc.CancelRegistration(c.Request.Context(), uid(c))
	h.data(c, v, v == nil, err)
}

// JoinWaiting handles POST /api/v1/league/waiting.
func (h *LeagueHandler) JoinWaiting(c *gin.Context) {
	v, err := h.svc.JoinWaiting(c.Request.Context(), uid(c))
	h.data(c, v, v == nil, err)
}

// LeaveWaiting handles DELETE /api/v1/league/waiting (same effect as cancel).
func (h *LeagueHandler) LeaveWaiting(c *gin.Context) { h.Cancel(c) }

// Reminder handles PUT /api/v1/league/reminder {"on": bool}.
func (h *LeagueHandler) Reminder(c *gin.Context) {
	var body struct {
		On bool `json:"on"`
	}
	if err := c.ShouldBindJSON(&body); err != nil {
		respondError(c, http.StatusBadRequest, "validation_error", "on must be true or false")
		return
	}
	v, err := h.svc.SetReminder(c.Request.Context(), uid(c), body.On)
	h.data(c, v, v == nil, err)
}

// Bracket handles GET /api/v1/league/bracket (public, like the edition).
func (h *LeagueHandler) Bracket(c *gin.Context) {
	id, ok := h.optionalUID(c)
	if !ok {
		return
	}
	v, err := h.svc.Bracket(c.Request.Context(), id)
	h.data(c, v, v == nil, err)
}

// JoinMatch handles POST /api/v1/league/match/join → {"room_id": ...}.
func (h *LeagueHandler) JoinMatch(c *gin.Context) {
	room, err := h.svc.JoinMyMatch(c.Request.Context(), uid(c))
	if err != nil {
		h.fail(c, err)
		return
	}
	c.JSON(http.StatusOK, gin.H{"data": gin.H{"room_id": room}})
}

// ClaimPrize handles POST /api/v1/league/prize/claim.
func (h *LeagueHandler) ClaimPrize(c *gin.Context) {
	v, err := h.svc.ClaimPrize(c.Request.Context(), uid(c))
	h.data(c, v, v == nil, err)
}

// ─── admin ────────────────────────────────────────────────────────────────

type leagueBody struct {
	service.LeagueEditionInput
	Reason string `json:"reason"`
}

// AdminList handles GET /api/v1/admin/league/editions.
func (h *LeagueHandler) AdminList(c *gin.Context) {
	out, err := h.svc.AdminList(c.Request.Context())
	h.adminRespond(c, out, err)
}

// AdminGet handles GET /api/v1/admin/league/editions/:id.
func (h *LeagueHandler) AdminGet(c *gin.Context) {
	out, err := h.svc.AdminGet(c.Request.Context(), c.Param("id"))
	h.adminRespond(c, out, err)
}

// AdminMarkPaid handles POST /api/v1/admin/league/editions/:id/prizes/:userId/paid.
func (h *LeagueHandler) AdminMarkPaid(c *gin.Context) {
	var body struct {
		Reason string `json:"reason"`
	}
	if !bindBody(c, &body) {
		return
	}
	out, err := h.svc.AdminMarkTomanPaid(c.Request.Context(), middleware.AdminActor(c), c.Param("id"), c.Param("userId"), body.Reason)
	h.adminRespond(c, out, err)
}

// AdminCreate handles POST /api/v1/admin/league/editions.
func (h *LeagueHandler) AdminCreate(c *gin.Context) {
	var body leagueBody
	if !bindBody(c, &body) {
		return
	}
	out, err := h.svc.AdminCreate(c.Request.Context(), middleware.AdminActor(c), body.LeagueEditionInput, body.Reason)
	h.adminRespond(c, out, err)
}

// AdminUpdate handles PUT /api/v1/admin/league/editions/:id (before the draw).
func (h *LeagueHandler) AdminUpdate(c *gin.Context) {
	var body leagueBody
	if !bindBody(c, &body) {
		return
	}
	out, err := h.svc.AdminUpdate(c.Request.Context(), middleware.AdminActor(c), c.Param("id"), body.LeagueEditionInput, body.Reason)
	h.adminRespond(c, out, err)
}

// AdminCancel handles POST /api/v1/admin/league/editions/:id/cancel.
func (h *LeagueHandler) AdminCancel(c *gin.Context) {
	var body struct {
		Reason string `json:"reason"`
	}
	if !bindBody(c, &body) {
		return
	}
	out, err := h.svc.AdminCancel(c.Request.Context(), middleware.AdminActor(c), c.Param("id"), body.Reason)
	h.adminRespond(c, out, err)
}

func (h *LeagueHandler) adminRespond(c *gin.Context, out any, err error) {
	switch {
	case err == nil:
		c.JSON(http.StatusOK, gin.H{"data": out})
	case errors.Is(err, service.ErrReasonRequired):
		adminError(c, http.StatusBadRequest, "reason_required",
			"a reason of "+strconv.Itoa(service.AdminReasonMinRunes)+"-"+strconv.Itoa(service.AdminReasonMaxRunes)+" characters is required")
	case errors.Is(err, service.ErrInvalidLeague):
		adminError(c, http.StatusBadRequest, "invalid_league",
			"title (1-80), a future start, round 5-240 min, no-show 1..round-1 min and non-negative prizes are required")
	case errors.Is(err, service.ErrLeagueNotEditable):
		adminError(c, http.StatusConflict, "league_not_editable", "the league was already drawn, cancelled or finished")
	case errors.Is(err, repository.ErrLeagueNotFound):
		adminError(c, http.StatusNotFound, "not_found", "no such league edition")
	default:
		slog.Error("admin league request failed", "error", err)
		adminError(c, http.StatusInternalServerError, "internal_error", "could not complete the request")
	}
}
