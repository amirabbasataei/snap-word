package handler

import (
	"errors"
	"log/slog"
	"net/http"
	"strconv"

	"github.com/gin-gonic/gin"

	"wordchain/backend/internal/middleware"
	"wordchain/backend/internal/service"
)

// AppVersionHandler serves the public «is there an update?» check and the
// panel's release management.
type AppVersionHandler struct {
	svc *service.AppVersionService
}

func NewAppVersionHandler(svc *service.AppVersionService) *AppVersionHandler {
	return &AppVersionHandler{svc: svc}
}

// Check handles GET /api/v1/app/version?build=N (public: a guest checks too).
func (h *AppVersionHandler) Check(c *gin.Context) {
	build, err := strconv.Atoi(c.Query("build"))
	if err != nil {
		respondError(c, http.StatusBadRequest, "validation_error", "build must be a number")
		return
	}
	out, err := h.svc.Check(c.Request.Context(), build)
	switch {
	case err == nil:
		c.JSON(http.StatusOK, gin.H{"data": out})
	case errors.Is(err, service.ErrInvalidBuild):
		respondError(c, http.StatusBadRequest, "validation_error", "build is out of range")
	default:
		slog.Error("app version check failed", "build", build, "error", err)
		respondError(c, http.StatusInternalServerError, "internal_error", "could not check the version")
	}
}

// AdminList handles GET /api/v1/admin/app-releases.
func (h *AppVersionHandler) AdminList(c *gin.Context) {
	out, err := h.svc.List(c.Request.Context())
	h.adminRespond(c, "list", "", out, err)
}

type releaseBody struct {
	service.ReleaseInput
	Reason string `json:"reason"`
}

// AdminCreate handles POST /api/v1/admin/app-releases.
func (h *AppVersionHandler) AdminCreate(c *gin.Context) {
	var body releaseBody
	if !bindBody(c, &body) {
		return
	}
	out, err := h.svc.Create(c.Request.Context(), middleware.AdminActor(c), body.ReleaseInput, body.Reason)
	h.adminRespond(c, "create", strconv.Itoa(body.BuildNumber), out, err)
}

// AdminUpdate handles PUT /api/v1/admin/app-releases/:build.
func (h *AppVersionHandler) AdminUpdate(c *gin.Context) {
	build, ok := buildParam(c)
	if !ok {
		return
	}
	var body releaseBody
	if !bindBody(c, &body) {
		return
	}
	body.BuildNumber = build
	out, err := h.svc.Update(c.Request.Context(), middleware.AdminActor(c), body.ReleaseInput, body.Reason)
	h.adminRespond(c, "update", c.Param("build"), out, err)
}

// AdminDelete handles DELETE /api/v1/admin/app-releases/:build {reason}.
func (h *AppVersionHandler) AdminDelete(c *gin.Context) {
	build, ok := buildParam(c)
	if !ok {
		return
	}
	var body struct {
		Reason string `json:"reason"`
	}
	if !bindBody(c, &body) {
		return
	}
	err := h.svc.Delete(c.Request.Context(), middleware.AdminActor(c), build, body.Reason)
	h.adminRespond(c, "delete", c.Param("build"), gin.H{"build_number": build}, err)
}

func buildParam(c *gin.Context) (int, bool) {
	build, err := strconv.Atoi(c.Param("build"))
	if err != nil {
		adminError(c, http.StatusBadRequest, "validation_error", "build must be a number")
		return 0, false
	}
	return build, true
}

func (h *AppVersionHandler) adminRespond(c *gin.Context, op, id string, out any, err error) {
	switch {
	case err == nil:
		c.JSON(http.StatusOK, gin.H{"data": out})
	case errors.Is(err, service.ErrReasonRequired):
		adminError(c, http.StatusBadRequest, "reason_required",
			"a reason of "+strconv.Itoa(service.AdminReasonMinRunes)+"-"+strconv.Itoa(service.AdminReasonMaxRunes)+" characters is required")
	case errors.Is(err, service.ErrInvalidRelease), errors.Is(err, service.ErrInvalidBuild):
		adminError(c, http.StatusBadRequest, "invalid_release",
			"build number, version name (≤20), notes (≤2000) or store link (http/https/bazaar/myket/market) is not valid")
	case errors.Is(err, service.ErrReleaseExists):
		adminError(c, http.StatusConflict, "release_exists", "a release with that build number already exists")
	case errors.Is(err, service.ErrReleaseMissing):
		adminError(c, http.StatusNotFound, "not_found", "no such release")
	default:
		slog.Error("admin app release request failed", "op", op, "id", id, "error", err)
		adminError(c, http.StatusInternalServerError, "internal_error", "could not complete the request")
	}
}
