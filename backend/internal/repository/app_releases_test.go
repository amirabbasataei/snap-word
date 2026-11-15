package repository_test

import (
	"context"
	"errors"
	"testing"

	"wordchain/backend/internal/repository"
	"wordchain/backend/internal/testutil"
)

func TestAppReleaseRepository(t *testing.T) {
	db := testutil.NewPostgres(t)
	repo := repository.NewAppReleaseRepository(db)
	ctx := context.Background()

	for _, r := range []repository.AppRelease{
		{BuildNumber: 8, VersionName: "1.0.3", Changelog: "a"},
		{BuildNumber: 10, VersionName: "1.0.5", Changelog: "c", Mandatory: true, StoreURL: "https://example.com"},
	} {
		if _, err := repo.Create(ctx, r); err != nil {
			t.Fatal(err)
		}
	}
	if _, err := repo.Create(ctx, repository.AppRelease{BuildNumber: 8, VersionName: "dup"}); !errors.Is(err, repository.ErrReleaseExists) {
		t.Fatalf("duplicate: %v", err)
	}

	all, err := repo.List(ctx)
	if err != nil || len(all) != 2 || all[0].BuildNumber != 10 {
		t.Fatalf("list: %v %+v", err, all)
	}
	from, _ := repo.FromBuild(ctx, 9)
	if len(from) != 1 || from[0].BuildNumber != 10 || !from[0].Mandatory {
		t.Fatalf("from: %+v", from)
	}

	up, err := repo.Update(ctx, repository.AppRelease{BuildNumber: 8, VersionName: "1.0.3b", Changelog: "z", Mandatory: true})
	if err != nil || up.VersionName != "1.0.3b" || !up.Mandatory {
		t.Fatalf("update: %v %+v", err, up)
	}
	if _, err := repo.Update(ctx, repository.AppRelease{BuildNumber: 99, VersionName: "x"}); !errors.Is(err, repository.ErrReleaseNotFound) {
		t.Fatalf("update missing: %v", err)
	}
	if err := repo.Delete(ctx, 8); err != nil {
		t.Fatal(err)
	}
	if err := repo.Delete(ctx, 8); !errors.Is(err, repository.ErrReleaseNotFound) {
		t.Fatalf("delete missing: %v", err)
	}
}
