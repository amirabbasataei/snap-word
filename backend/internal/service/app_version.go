package service

import (
	"context"
	"errors"
	"fmt"
	"net/url"
	"strings"
	"time"
	"unicode/utf8"

	"wordchain/backend/internal/repository"
)

// Sentinel errors of the app-version endpoints; handlers map them to codes.
var (
	ErrInvalidBuild   = errors.New("invalid build number")
	ErrInvalidRelease = errors.New("invalid app release")
	ErrReleaseExists  = repository.ErrReleaseExists
	ErrReleaseMissing = repository.ErrReleaseNotFound
)

const (
	MaxBuildNumber         = 10_000_000
	MaxVersionNameRunes    = 20
	MaxReleaseChangelogLen = 2000
	MaxStoreURLLen         = 300
)

// storeURLSchemes are the links a release may carry: web pages and the stores'
// own deep links (Cafe Bazaar, Myket, Google Play).
var storeURLSchemes = map[string]struct{}{
	"http": {}, "https": {}, "bazaar": {}, "myket": {}, "market": {},
}

type appReleaseStore interface {
	List(ctx context.Context) ([]repository.AppRelease, error)
	FromBuild(ctx context.Context, build int) ([]repository.AppRelease, error)
	Get(ctx context.Context, build int) (*repository.AppRelease, error)
	Create(ctx context.Context, rel repository.AppRelease) (*repository.AppRelease, error)
	Update(ctx context.Context, rel repository.AppRelease) (*repository.AppRelease, error)
	Delete(ctx context.Context, build int) error
}

// ReleaseNotes is a release as the player app sees it.
type ReleaseNotes struct {
	BuildNumber int    `json:"build_number"`
	VersionName string `json:"version_name"`
	Changelog   string `json:"changelog"`
	StoreURL    string `json:"store_url,omitempty"`
}

// VersionCheck answers «does this build need updating?».
type VersionCheck struct {
	UpdateAvailable bool `json:"update_available"`
	// Mandatory: some release newer than the caller's build is marked mandatory.
	Mandatory bool `json:"mandatory"`
	// Latest is the newest release, set only when an update is available.
	Latest *ReleaseNotes `json:"latest"`
	// Current is the caller's own release (what changed in it), when the
	// admin wrote one — the app shows it once after an update.
	Current *ReleaseNotes `json:"current"`
}

// AdminRelease is a release as the panel lists it.
type AdminRelease struct {
	BuildNumber int       `json:"build_number"`
	VersionName string    `json:"version_name"`
	Changelog   string    `json:"changelog"`
	Mandatory   bool      `json:"mandatory"`
	StoreURL    string    `json:"store_url"`
	CreatedBy   string    `json:"created_by"`
	CreatedAt   time.Time `json:"created_at"`
	UpdatedAt   time.Time `json:"updated_at"`
}

// ReleaseInput is the editable part of a release.
type ReleaseInput struct {
	BuildNumber int    `json:"build_number"`
	VersionName string `json:"version_name"`
	Changelog   string `json:"changelog"`
	Mandatory   bool   `json:"mandatory"`
	StoreURL    string `json:"store_url"`
}

// AppVersionService decides who must update and manages the release list.
type AppVersionService struct {
	store appReleaseStore
	audit *AuditService
}

func NewAppVersionService(store appReleaseStore, audit *AuditService) *AppVersionService {
	return &AppVersionService{store: store, audit: audit}
}

// Check compares a client build with the release list. A build with no
// release row at all (a dev build, or one newer than the list) is never
// forced: only rows newer than `build` can make it mandatory.
func (s *AppVersionService) Check(ctx context.Context, build int) (*VersionCheck, error) {
	if build < 1 || build > MaxBuildNumber {
		return nil, ErrInvalidBuild
	}
	rows, err := s.store.FromBuild(ctx, build)
	if err != nil {
		return nil, fmt.Errorf("AppVersionService.Check: %w", err)
	}
	out := &VersionCheck{}
	for _, r := range rows { // newest first
		switch {
		case r.BuildNumber == build:
			if strings.TrimSpace(r.Changelog) != "" {
				n := notes(r)
				n.StoreURL = ""
				out.Current = &n
			}
		default:
			if out.Latest == nil {
				n := notes(r)
				out.Latest = &n
				out.UpdateAvailable = true
			}
			if r.Mandatory {
				out.Mandatory = true
			}
		}
	}
	return out, nil
}

func notes(r repository.AppRelease) ReleaseNotes {
	return ReleaseNotes{BuildNumber: r.BuildNumber, VersionName: r.VersionName, Changelog: r.Changelog, StoreURL: r.StoreURL}
}

func releaseTarget(build int) AuditTarget {
	return AuditTarget{Type: "app_release", ID: fmt.Sprint(build)}
}

func toAdminRelease(r repository.AppRelease) AdminRelease {
	return AdminRelease{BuildNumber: r.BuildNumber, VersionName: r.VersionName, Changelog: r.Changelog,
		Mandatory: r.Mandatory, StoreURL: r.StoreURL, CreatedBy: r.CreatedBy, CreatedAt: r.CreatedAt, UpdatedAt: r.UpdatedAt}
}

// List returns every release for the panel, newest first.
func (s *AppVersionService) List(ctx context.Context) ([]AdminRelease, error) {
	rows, err := s.store.List(ctx)
	if err != nil {
		return nil, fmt.Errorf("AppVersionService.List: %w", err)
	}
	out := make([]AdminRelease, 0, len(rows))
	for _, r := range rows {
		out = append(out, toAdminRelease(r))
	}
	return out, nil
}

// cleanRelease trims and validates the editable fields.
func cleanRelease(in ReleaseInput) (ReleaseInput, error) {
	in.VersionName = strings.TrimSpace(in.VersionName)
	in.Changelog = strings.TrimSpace(in.Changelog)
	in.StoreURL = strings.TrimSpace(in.StoreURL)
	if in.BuildNumber < 1 || in.BuildNumber > MaxBuildNumber {
		return in, ErrInvalidRelease
	}
	if n := utf8.RuneCountInString(in.VersionName); n < 1 || n > MaxVersionNameRunes {
		return in, ErrInvalidRelease
	}
	if utf8.RuneCountInString(in.Changelog) > MaxReleaseChangelogLen {
		return in, ErrInvalidRelease
	}
	if in.StoreURL != "" {
		if len(in.StoreURL) > MaxStoreURLLen {
			return in, ErrInvalidRelease
		}
		u, err := url.Parse(in.StoreURL)
		if err != nil || u.Scheme == "" {
			return in, ErrInvalidRelease
		}
		if _, ok := storeURLSchemes[strings.ToLower(u.Scheme)]; !ok {
			return in, ErrInvalidRelease
		}
	}
	return in, nil
}

// Create registers a release. Register it only once it is live in the store:
// a mandatory one blocks every older build at once.
func (s *AppVersionService) Create(ctx context.Context, actor AuditActor, in ReleaseInput, reason string) (*AdminRelease, error) {
	reason, err := ReasonFor(actor, reason)
	if err != nil {
		return nil, err
	}
	in, err = cleanRelease(in)
	if err != nil {
		return nil, err
	}
	row, err := s.store.Create(ctx, repository.AppRelease{
		BuildNumber: in.BuildNumber, VersionName: in.VersionName, Changelog: in.Changelog,
		Mandatory: in.Mandatory, StoreURL: in.StoreURL, CreatedBy: actor.Name,
	})
	if err != nil {
		if errors.Is(err, repository.ErrReleaseExists) {
			return nil, ErrReleaseExists
		}
		return nil, fmt.Errorf("AppVersionService.Create: %w", err)
	}
	s.audit.LogRecord(ctx, actor, "app_release.create", releaseTarget(in.BuildNumber), map[string]any{
		"version_name": in.VersionName, "mandatory": in.Mandatory, "reason": reason,
	})
	out := toAdminRelease(*row)
	return &out, nil
}

// Update changes a release's name, notes, link or mandatory flag.
func (s *AppVersionService) Update(ctx context.Context, actor AuditActor, in ReleaseInput, reason string) (*AdminRelease, error) {
	reason, err := ReasonFor(actor, reason)
	if err != nil {
		return nil, err
	}
	in, err = cleanRelease(in)
	if err != nil {
		return nil, err
	}
	before, err := s.store.Get(ctx, in.BuildNumber)
	if err != nil {
		if errors.Is(err, repository.ErrReleaseNotFound) {
			return nil, ErrReleaseMissing
		}
		return nil, fmt.Errorf("AppVersionService.Update: %w", err)
	}
	row, err := s.store.Update(ctx, repository.AppRelease{
		BuildNumber: in.BuildNumber, VersionName: in.VersionName, Changelog: in.Changelog,
		Mandatory: in.Mandatory, StoreURL: in.StoreURL,
	})
	if err != nil {
		if errors.Is(err, repository.ErrReleaseNotFound) {
			return nil, ErrReleaseMissing
		}
		return nil, fmt.Errorf("AppVersionService.Update: %w", err)
	}
	s.audit.LogRecord(ctx, actor, "app_release.update", releaseTarget(in.BuildNumber), map[string]any{
		"mandatory_before": before.Mandatory, "mandatory_after": in.Mandatory,
		"version_name": in.VersionName, "reason": reason,
	})
	out := toAdminRelease(*row)
	return &out, nil
}

// Delete removes a release (e.g. one registered by mistake).
func (s *AppVersionService) Delete(ctx context.Context, actor AuditActor, build int, reason string) error {
	reason, err := ReasonFor(actor, reason)
	if err != nil {
		return err
	}
	if build < 1 || build > MaxBuildNumber {
		return ErrInvalidBuild
	}
	if err := s.store.Delete(ctx, build); err != nil {
		if errors.Is(err, repository.ErrReleaseNotFound) {
			return ErrReleaseMissing
		}
		return fmt.Errorf("AppVersionService.Delete: %w", err)
	}
	s.audit.LogRecord(ctx, actor, "app_release.delete", releaseTarget(build), map[string]any{"reason": reason})
	return nil
}
