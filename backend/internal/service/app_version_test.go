package service_test

import (
	"context"
	"errors"
	"sort"
	"strings"
	"testing"

	"wordchain/backend/internal/repository"
	"wordchain/backend/internal/service"
	"wordchain/backend/internal/testutil"
)

type fakeReleases struct{ rows map[int]repository.AppRelease }

func newFakeReleases(rows ...repository.AppRelease) *fakeReleases {
	f := &fakeReleases{rows: map[int]repository.AppRelease{}}
	for _, r := range rows {
		f.rows[r.BuildNumber] = r
	}
	return f
}

func (f *fakeReleases) sorted(min int) []repository.AppRelease {
	out := []repository.AppRelease{}
	for _, r := range f.rows {
		if r.BuildNumber >= min {
			out = append(out, r)
		}
	}
	sort.Slice(out, func(i, j int) bool { return out[i].BuildNumber > out[j].BuildNumber })
	return out
}
func (f *fakeReleases) List(context.Context) ([]repository.AppRelease, error) {
	return f.sorted(0), nil
}
func (f *fakeReleases) FromBuild(_ context.Context, b int) ([]repository.AppRelease, error) {
	return f.sorted(b), nil
}
func (f *fakeReleases) Get(_ context.Context, b int) (*repository.AppRelease, error) {
	r, ok := f.rows[b]
	if !ok {
		return nil, repository.ErrReleaseNotFound
	}
	return &r, nil
}
func (f *fakeReleases) Create(_ context.Context, r repository.AppRelease) (*repository.AppRelease, error) {
	if _, ok := f.rows[r.BuildNumber]; ok {
		return nil, repository.ErrReleaseExists
	}
	f.rows[r.BuildNumber] = r
	return &r, nil
}
func (f *fakeReleases) Update(_ context.Context, r repository.AppRelease) (*repository.AppRelease, error) {
	if _, ok := f.rows[r.BuildNumber]; !ok {
		return nil, repository.ErrReleaseNotFound
	}
	f.rows[r.BuildNumber] = r
	return &r, nil
}
func (f *fakeReleases) Delete(_ context.Context, b int) error {
	if _, ok := f.rows[b]; !ok {
		return repository.ErrReleaseNotFound
	}
	delete(f.rows, b)
	return nil
}

func rel(build int, name string, mandatory bool, notes string) repository.AppRelease {
	return repository.AppRelease{BuildNumber: build, VersionName: name, Mandatory: mandatory, Changelog: notes}
}

func newVersionSvc(f *fakeReleases) *service.AppVersionService {
	return service.NewAppVersionService(f, service.NewAuditService(testutil.NewFakeAdminStore()))
}

func TestAppVersionCheck(t *testing.T) {
	f := newFakeReleases(
		rel(8, "1.0.3", false, "نسخهٔ فعلی"),
		rel(9, "1.0.4", true, "باگ‌ها درست شد"),
		rel(10, "1.0.5", false, "ویژگی تازه"),
	)
	svc := newVersionSvc(f)
	ctx := context.Background()

	t.Run("older than a mandatory release is forced, latest is the newest", func(t *testing.T) {
		out, err := svc.Check(ctx, 8)
		if err != nil {
			t.Fatal(err)
		}
		if !out.UpdateAvailable || !out.Mandatory || out.Latest == nil || out.Latest.BuildNumber != 10 {
			t.Fatalf("got %+v", out)
		}
		if out.Current == nil || out.Current.Changelog != "نسخهٔ فعلی" {
			t.Fatalf("current notes missing: %+v", out.Current)
		}
	})
	t.Run("past the mandatory one, a newer optional release is optional", func(t *testing.T) {
		out, _ := svc.Check(ctx, 9)
		if !out.UpdateAvailable || out.Mandatory || out.Latest.BuildNumber != 10 {
			t.Fatalf("got %+v", out)
		}
	})
	t.Run("on the newest build nothing is offered", func(t *testing.T) {
		out, _ := svc.Check(ctx, 10)
		if out.UpdateAvailable || out.Mandatory || out.Latest != nil {
			t.Fatalf("got %+v", out)
		}
		if out.Current == nil || out.Current.BuildNumber != 10 {
			t.Fatalf("current: %+v", out.Current)
		}
	})
	t.Run("a build ahead of every release is never forced", func(t *testing.T) {
		out, _ := svc.Check(ctx, 99)
		if out.UpdateAvailable || out.Mandatory || out.Latest != nil || out.Current != nil {
			t.Fatalf("got %+v", out)
		}
	})
	t.Run("a build with no row is told about newer releases", func(t *testing.T) {
		out, _ := svc.Check(ctx, 3)
		if !out.UpdateAvailable || !out.Mandatory || out.Current != nil {
			t.Fatalf("got %+v", out)
		}
	})
	t.Run("a release without notes gives no current block", func(t *testing.T) {
		g := newFakeReleases(rel(5, "1.0.0", false, "  "))
		out, _ := newVersionSvc(g).Check(ctx, 5)
		if out.Current != nil {
			t.Fatalf("got %+v", out.Current)
		}
	})
	t.Run("rejects a bad build", func(t *testing.T) {
		for _, b := range []int{0, -1, service.MaxBuildNumber + 1} {
			if _, err := svc.Check(ctx, b); !errors.Is(err, service.ErrInvalidBuild) {
				t.Fatalf("build %d: %v", b, err)
			}
		}
	})
}

func TestAppReleaseAdmin(t *testing.T) {
	ctx := context.Background()
	actor := service.AuditActor{AdminID: "a1", Name: "ali"}
	good := service.ReleaseInput{BuildNumber: 9, VersionName: "1.0.4", Changelog: "x", StoreURL: "https://cafebazaar.ir/app/com.ataei.zanjir"}

	t.Run("panel sessions need a reason", func(t *testing.T) {
		if _, err := newVersionSvc(newFakeReleases()).Create(ctx, actor, good, ""); !errors.Is(err, service.ErrReasonRequired) {
			t.Fatalf("got %v", err)
		}
	})
	t.Run("create, duplicate, update, delete", func(t *testing.T) {
		svc := newVersionSvc(newFakeReleases())
		if _, err := svc.Create(ctx, actor, good, "release is live"); err != nil {
			t.Fatal(err)
		}
		if _, err := svc.Create(ctx, actor, good, "release is live"); !errors.Is(err, service.ErrReleaseExists) {
			t.Fatalf("dup: %v", err)
		}
		good.Mandatory = true
		out, err := svc.Update(ctx, actor, good, "make it mandatory")
		if err != nil || !out.Mandatory {
			t.Fatalf("update: %v %+v", err, out)
		}
		if _, err := svc.Update(ctx, actor, service.ReleaseInput{BuildNumber: 77, VersionName: "x"}, "no such one"); !errors.Is(err, service.ErrReleaseMissing) {
			t.Fatalf("update missing: %v", err)
		}
		if err := svc.Delete(ctx, actor, 9, "added by mistake"); err != nil {
			t.Fatal(err)
		}
		if err := svc.Delete(ctx, actor, 9, "added by mistake"); !errors.Is(err, service.ErrReleaseMissing) {
			t.Fatalf("delete missing: %v", err)
		}
	})
	t.Run("validation", func(t *testing.T) {
		svc := newVersionSvc(newFakeReleases())
		bad := []service.ReleaseInput{
			{BuildNumber: 0, VersionName: "1"},
			{BuildNumber: 1, VersionName: ""},
			{BuildNumber: 1, VersionName: strings.Repeat("a", service.MaxVersionNameRunes+1)},
			{BuildNumber: 1, VersionName: "1", Changelog: strings.Repeat("ا", service.MaxReleaseChangelogLen+1)},
			{BuildNumber: 1, VersionName: "1", StoreURL: "javascript:alert(1)"},
			{BuildNumber: 1, VersionName: "1", StoreURL: "cafebazaar.ir/app/x"},
		}
		for i, in := range bad {
			if _, err := svc.Create(ctx, actor, in, "valid reason here"); !errors.Is(err, service.ErrInvalidRelease) {
				t.Fatalf("case %d: %v", i, err)
			}
		}
		ok := service.ReleaseInput{BuildNumber: 1, VersionName: "1", StoreURL: "bazaar://details?id=com.ataei.zanjir"}
		if _, err := svc.Create(ctx, actor, ok, "valid reason here"); err != nil {
			t.Fatalf("bazaar link: %v", err)
		}
	})
}
