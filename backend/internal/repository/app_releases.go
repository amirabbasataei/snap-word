package repository

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"time"
)

// ErrReleaseNotFound is returned when no release has the given build number.
var ErrReleaseNotFound = errors.New("app release not found")

// ErrReleaseExists is returned when a release with that build number exists.
var ErrReleaseExists = errors.New("app release already exists")

// AppRelease is one row of app_releases.
type AppRelease struct {
	BuildNumber int
	VersionName string
	Changelog   string
	Mandatory   bool
	StoreURL    string
	CreatedBy   string
	CreatedAt   time.Time
	UpdatedAt   time.Time
}

// AppReleaseRepository reads and writes the app_releases table.
type AppReleaseRepository struct {
	db *sql.DB
}

func NewAppReleaseRepository(db *sql.DB) *AppReleaseRepository {
	return &AppReleaseRepository{db: db}
}

const releaseColumns = `build_number, version_name, changelog, mandatory, store_url, created_by, created_at, updated_at`

func scanRelease(row interface{ Scan(...any) error }) (AppRelease, error) {
	var r AppRelease
	err := row.Scan(&r.BuildNumber, &r.VersionName, &r.Changelog, &r.Mandatory, &r.StoreURL, &r.CreatedBy, &r.CreatedAt, &r.UpdatedAt)
	return r, err
}

// List returns every release, newest build first.
func (r *AppReleaseRepository) List(ctx context.Context) ([]AppRelease, error) {
	rows, err := r.db.QueryContext(ctx, `SELECT `+releaseColumns+` FROM app_releases ORDER BY build_number DESC`)
	if err != nil {
		return nil, fmt.Errorf("AppReleaseRepository.List: %w", err)
	}
	defer rows.Close()
	out := []AppRelease{}
	for rows.Next() {
		rel, err := scanRelease(rows)
		if err != nil {
			return nil, fmt.Errorf("AppReleaseRepository.List scan: %w", err)
		}
		out = append(out, rel)
	}
	return out, rows.Err()
}

// FromBuild returns the releases with build_number >= build, newest first —
// everything a client on `build` needs to decide whether to update.
func (r *AppReleaseRepository) FromBuild(ctx context.Context, build int) ([]AppRelease, error) {
	rows, err := r.db.QueryContext(ctx,
		`SELECT `+releaseColumns+` FROM app_releases WHERE build_number >= $1 ORDER BY build_number DESC`, build)
	if err != nil {
		return nil, fmt.Errorf("AppReleaseRepository.FromBuild: %w", err)
	}
	defer rows.Close()
	out := []AppRelease{}
	for rows.Next() {
		rel, err := scanRelease(rows)
		if err != nil {
			return nil, fmt.Errorf("AppReleaseRepository.FromBuild scan: %w", err)
		}
		out = append(out, rel)
	}
	return out, rows.Err()
}

// Get returns one release by build number.
func (r *AppReleaseRepository) Get(ctx context.Context, build int) (*AppRelease, error) {
	rel, err := scanRelease(r.db.QueryRowContext(ctx,
		`SELECT `+releaseColumns+` FROM app_releases WHERE build_number = $1`, build))
	if errors.Is(err, sql.ErrNoRows) {
		return nil, ErrReleaseNotFound
	}
	if err != nil {
		return nil, fmt.Errorf("AppReleaseRepository.Get: %w", err)
	}
	return &rel, nil
}

// Create inserts a release; ErrReleaseExists when the build number is taken.
func (r *AppReleaseRepository) Create(ctx context.Context, rel AppRelease) (*AppRelease, error) {
	out, err := scanRelease(r.db.QueryRowContext(ctx,
		`INSERT INTO app_releases (build_number, version_name, changelog, mandatory, store_url, created_by)
		 VALUES ($1, $2, $3, $4, $5, $6)
		 ON CONFLICT (build_number) DO NOTHING
		 RETURNING `+releaseColumns,
		rel.BuildNumber, rel.VersionName, rel.Changelog, rel.Mandatory, rel.StoreURL, rel.CreatedBy))
	if errors.Is(err, sql.ErrNoRows) {
		return nil, ErrReleaseExists
	}
	if err != nil {
		return nil, fmt.Errorf("AppReleaseRepository.Create: %w", err)
	}
	return &out, nil
}

// Update replaces the editable fields of a release.
func (r *AppReleaseRepository) Update(ctx context.Context, rel AppRelease) (*AppRelease, error) {
	out, err := scanRelease(r.db.QueryRowContext(ctx,
		`UPDATE app_releases
		    SET version_name = $2, changelog = $3, mandatory = $4, store_url = $5, updated_at = now()
		  WHERE build_number = $1
		RETURNING `+releaseColumns,
		rel.BuildNumber, rel.VersionName, rel.Changelog, rel.Mandatory, rel.StoreURL))
	if errors.Is(err, sql.ErrNoRows) {
		return nil, ErrReleaseNotFound
	}
	if err != nil {
		return nil, fmt.Errorf("AppReleaseRepository.Update: %w", err)
	}
	return &out, nil
}

// Delete removes a release.
func (r *AppReleaseRepository) Delete(ctx context.Context, build int) error {
	res, err := r.db.ExecContext(ctx, `DELETE FROM app_releases WHERE build_number = $1`, build)
	if err != nil {
		return fmt.Errorf("AppReleaseRepository.Delete: %w", err)
	}
	if n, _ := res.RowsAffected(); n == 0 {
		return ErrReleaseNotFound
	}
	return nil
}
