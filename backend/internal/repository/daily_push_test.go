package repository_test

import (
	"context"
	"testing"
	"time"

	"wordchain/backend/internal/repository"
	"wordchain/backend/internal/testutil"
)

// The midday push tells each device about last midnight's unclaimed prizes and
// whether today's challenge is still open.
func TestGetDailyPushTargets(t *testing.T) {
	db := testutil.NewPostgres(t)
	ctx := context.Background()
	today := time.Date(2026, 12, 26, 0, 0, 0, 0, time.UTC) // a Saturday
	const (
		many    = "51000000-0000-0000-0000-000000000001" // several prizes, two devices
		claimed = "51000000-0000-0000-0000-000000000002" // took them already
		stale   = "51000000-0000-0000-0000-000000000003" // older and unrelated prizes only
		played  = "51000000-0000-0000-0000-000000000004" // played a variant today
		noPhone = "51000000-0000-0000-0000-000000000005" // no device
	)
	exec := func(q string, args ...any) {
		t.Helper()
		if _, err := db.Exec(q, args...); err != nil {
			t.Fatal(err)
		}
	}
	exec(`INSERT INTO users (id, phone, username, phone_verified_at) VALUES
		($1,'09190000001','many',now()), ($2,'09190000002','claimed',now()), ($3,'09190000003','stale',now()),
		($4,'09190000004','played',now()), ($5,'09190000005','nophone',now())`, many, claimed, stale, played, noPhone)
	exec(`INSERT INTO device_tokens (user_id, token, platform) VALUES
		($1,'m1','android'), ($1,'m2','android'), ($2,'c1','android'), ($3,'s1','android'), ($4,'p1','android')`,
		many, claimed, stale, played)
	exec(`INSERT INTO inbox_rewards (user_id, kind, ref, detail, coins, claimed_at) VALUES
		($1,'daily_done','2026-12-25','',10,NULL),
		($1,'daily_done','2026-12-25/v2','',10,NULL),
		($1,'daily_rank','2026-12-25/v2','2',60,NULL),
		($1,'weekly_rank','2026-12-26','3',100,NULL),
		($2,'daily_done','2026-12-25','',10,now()),
		($3,'daily_done','2026-12-24','',10,NULL),
		($3,'weekly_rank','2026-12-19','1',500,NULL),
		($3,'daily_login','2026-12-25','',10,NULL),
		($4,'daily_done','2026-12-25','',10,NULL)`, many, claimed, stale, noPhone)
	exec(`INSERT INTO daily_challenges (challenge_date, seed, start_letter) VALUES ($1, 1, 'س'), ($2, 1, 'س')`,
		today, today.AddDate(0, 0, -1))
	daily := repository.NewDailyRepository(db)
	if err := daily.InsertAttempt(ctx, played, today, 3, 1, 100, []string{"سلام"}); err != nil {
		t.Fatal(err)
	}
	if err := daily.InsertAttempt(ctx, many, today.AddDate(0, 0, -1), 1, 1, 100, []string{"سلام"}); err != nil {
		t.Fatal(err)
	}

	rows, err := repository.NewNotificationRepository(db).GetDailyPushTargets(ctx, today)
	if err != nil {
		t.Fatal(err)
	}
	got := map[string]repository.DailyPushTarget{}
	for _, r := range rows {
		got[r.Token] = r
	}
	want := map[string]repository.DailyPushTarget{
		"m1": {UserID: many, Token: "m1", PrizeCoins: 180, WeeklyRank: "3"},
		"m2": {UserID: many, Token: "m2", PrizeCoins: 180, WeeklyRank: "3"},
		"c1": {UserID: claimed, Token: "c1"},
		"s1": {UserID: stale, Token: "s1"},
		"p1": {UserID: played, Token: "p1", PlayedToday: true},
	}
	if len(rows) != len(want) {
		t.Fatalf("got %d rows, want %d: %+v", len(rows), len(want), rows)
	}
	for token, w := range want {
		if got[token] != w {
			t.Errorf("%s: got %+v, want %+v", token, got[token], w)
		}
	}
}
