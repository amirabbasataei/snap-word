package handler

import (
	"errors"
	"log/slog"
	"net/http"

	"github.com/gin-gonic/gin"

	"wordchain/backend/internal/service"
)

// AdminPartyHandler serves the panel's group-room pages: the live rooms and the
// finished matches. Read-only, any admin role. The write side of rooms is the
// kill switch, which lives with the other settings.
type AdminPartyHandler struct {
	svc *service.AdminPartyService
}

func NewAdminPartyHandler(svc *service.AdminPartyService) *AdminPartyHandler {
	return &AdminPartyHandler{svc: svc}
}

// Live handles GET /api/v1/admin/party/live.
func (h *AdminPartyHandler) Live(c *gin.Context) {
	c.JSON(http.StatusOK, gin.H{"data": h.svc.Live()})
}

// List handles GET /api/v1/admin/party/matches?q=&mode=&visibility=&status=&from=&to=&page=&page_size=.
func (h *AdminPartyHandler) List(c *gin.Context) {
	q := service.PartyListQuery{
		Q: c.Query("q"), Mode: c.Query("mode"), Visibility: c.Query("visibility"), Status: c.Query("status"),
		From: c.Query("from"), To: c.Query("to"),
	}
	var ok bool
	if q.Page, ok = intQuery(c, "page"); !ok {
		return
	}
	if q.PageSize, ok = intQuery(c, "page_size"); !ok {
		return
	}
	out, err := h.svc.List(c.Request.Context(), q)
	if err != nil {
		h.fail(c, "list", "", err)
		return
	}
	c.JSON(http.StatusOK, gin.H{"data": out})
}

// Get handles GET /api/v1/admin/party/matches/:id.
func (h *AdminPartyHandler) Get(c *gin.Context) {
	out, err := h.svc.Detail(c.Request.Context(), c.Param("id"))
	if err != nil {
		h.fail(c, "detail", c.Param("id"), err)
		return
	}
	c.JSON(http.StatusOK, gin.H{"data": out})
}

func (h *AdminPartyHandler) fail(c *gin.Context, op, id string, err error) {
	switch {
	case errors.Is(err, service.ErrAdminPartyNotFound):
		adminError(c, http.StatusNotFound, "party_match_not_found", "no such room match")
	case errors.Is(err, service.ErrInvalidPartyFilter):
		adminError(c, http.StatusBadRequest, "validation_error", "unknown mode, visibility or status, or a bad date range")
	default:
		slog.Error("admin party request failed", "op", op, "matchID", id, "error", err)
		adminError(c, http.StatusInternalServerError, "internal_error", "could not complete the request")
	}
}
