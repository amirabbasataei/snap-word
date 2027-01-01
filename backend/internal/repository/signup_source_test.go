package repository_test

import (
	"context"
	"slices"
	"testing"
	"time"

	"wordchain/backend/internal/config"
	"wordchain/backend/internal/repository"
	"wordchain/backend/internal/testutil"
	dbmigrations "wordchain/backend/migrations"
)

// Migration 034 works out the source of the accounts that were there before it.
func TestSignupSourceMigrationBackfill(t *testing.T) {
	db := testutil.NewPostgres(t)
	run := func(file string) {
		t.Helper()
		script, err := dbmigrations.FS.ReadFile(file)
		if err != nil {
			t.Fatal(err)
		}
		if _, err := db.Exec(string(script)); err != nil {
			t.Fatalf("%s: %v", file, err)
		}
	}
	run("034_signup_source.down.sql")

	const before, after = "2026-12-28 23:59:00+03:30", "2026-12-29 00:01:00+03:30"
	want := map[string]string{}
	add := func(name, signedUp string, eitaaID any, source string, platforms ...string) {
		t.Helper()
		var id string
		if err := db.QueryRow(`INSERT INTO users (username, referral_code, signed_up_at, eitaa_id)
			VALUES ($1::text, upper(left(md5($1::text), 6)), NULLIF($2, '')::timestamptz, $3) RETURNING id`, name, signedUp, eitaaID).Scan(&id); err != nil {
			t.Fatal(err)
		}
		for i, p := range platforms {
			if _, err := db.Exec(`INSERT INTO analytics_installs (install_id, user_id, first_seen, last_seen, platform)
				VALUES (gen_random_uuid(), $1, $2, now(), $3)`, id, time.Date(2026, 12, 29+i, 0, 0, 0, 0, time.UTC), p); err != nil {
				t.Fatal(err)
			}
		}
		want[name] = source
	}
	add("old", before, nil, "android")
	add("old_now_on_web", before, nil, "android", "other")
	add("new_app", after, nil, "android", "android", "other") // the first device counts
	add("new_web", after, nil, "web", "other", "android")
	add("new_unseen", after, nil, "")
	add("new_ios", after, nil, "", "ios")
	add("from_eitaa", after, 77, "eitaa", "other")
	add("never_finished", "", nil, "")
	run("034_signup_source.up.sql")

	rows, err := db.Query(`SELECT username, COALESCE(signup_source, '') FROM users WHERE id <> $1`, config.SystemAIUserID)
	if err != nil {
		t.Fatal(err)
	}
	defer rows.Close()
	n := 0
	for rows.Next() {
		var name, got string
		if err := rows.Scan(&name, &got); err != nil {
			t.Fatal(err)
		}
		if n++; got != want[name] {
			t.Errorf("%s: %q, want %q", name, got, want[name])
		}
	}
	if n != len(want) {
		t.Errorf("read %d accounts of %d", n, len(want))
	}
	var ai *string
	if err := db.QueryRow(`SELECT signup_source FROM users WHERE id = $1`, config.SystemAIUserID).Scan(&ai); err != nil || ai != nil {
		t.Errorf("the AI user: %v %v", ai, err)
	}
}

func TestSignupSourceInTheAdminLists(t *testing.T) {
	db := testutil.NewPostgres(t)
	ctx := context.Background()
	users, admin := repository.NewUserRepository(db), repository.NewAdminRepository(db)
	now := time.Date(2027, 1, 5, 12, 0, 0, 0, config.IranLocation)
	add := func(name, source string, daysAgo int) string {
		t.Helper()
		u, err := users.CreateUsernameAccount(ctx, name, "R"+name)
		if err != nil {
			t.Fatal(err)
		}
		if source != "" {
			if err := users.SetSignupSource(ctx, u.ID, source); err != nil {
				t.Fatal(err)
			}
		}
		if _, err := db.Exec(`UPDATE users SET signed_up_at = $2 WHERE id = $1`, u.ID, now.AddDate(0, 0, -daysAgo)); err != nil {
			t.Fatal(err)
		}
		return u.ID
	}
	first := add("app_1", "android", 0)
	add("app_2", "android", 3)
	add("app_3", "android", 30)
	add("web_1", "web", 6)
	add("odd_1", "", 7)
	if _, err := users.CreateEitaaAccount(ctx, 5, "eitaa_1", "REITA1"); err != nil {
		t.Fatal(err)
	}
	if _, err := db.Exec(`UPDATE users SET signed_up_at = $1 WHERE eitaa_id = 5`, now); err != nil {
		t.Fatal(err)
	}
	// The first answer stays.
	if err := users.SetSignupSource(ctx, first, "web"); err != nil {
		t.Fatal(err)
	}

	got, err := admin.SignupSourceCounts(ctx, now)
	if err != nil {
		t.Fatal(err)
	}
	if want := []repository.SignupSourceCount{
		{Source: "android", Total: 3, NewToday: 1, New7d: 2},
		{Source: "web", Total: 1, New7d: 1},
		{Source: "eitaa", Total: 1, NewToday: 1, New7d: 1},
		{Source: "unknown", Total: 1},
	}; !slices.Equal(got, want) {
		t.Errorf("counts = %+v", got)
	}

	for source, want := range map[string][]string{
		"":        {"app_1", "app_2", "app_3", "eitaa_1", "odd_1", "web_1"},
		"android": {"app_1", "app_2", "app_3"}, "web": {"web_1"}, "eitaa": {"eitaa_1"}, "unknown": {"odd_1"},
	} {
		rows, total, err := admin.ListUsers(ctx, repository.AdminUserListParams{
			Source: source, SortColumn: "username", Page: 1, PageSize: 25, ExcludeID: config.SystemAIUserID,
		})
		if err != nil {
			t.Fatal(err)
		}
		var names []string
		for _, r := range rows {
			names = append(names, r.Username)
			if source != "" && source != "unknown" && r.Source != source {
				t.Errorf("%s is from %q", r.Username, r.Source)
			}
		}
		if !slices.Equal(names, want) || total != len(want) {
			t.Errorf("source %q: %v (%d)", source, names, total)
		}
	}
	if d, err := admin.GetUserDetail(ctx, first); err != nil || d.Source != "android" {
		t.Errorf("detail: %+v %v", d, err)
	}
}
