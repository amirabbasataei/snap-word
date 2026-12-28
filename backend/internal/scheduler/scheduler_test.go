package scheduler

import (
	"context"
	"database/sql"
	"testing"
	"time"

	_ "github.com/lib/pq"

	"wordchain/backend/internal/config"
	"wordchain/backend/internal/repository"
	"wordchain/backend/internal/service"
	"wordchain/backend/internal/testutil"
)

func TestInDailyPushWindow(t *testing.T) {
	at := func(h, m int) time.Time { return time.Date(2026, 12, 28, h, m, 5, 0, config.IranLocation) }
	for _, c := range []struct {
		h, m int
		want bool
	}{{0, 0, false}, {12, 29, false}, {12, 30, true}, {13, 29, true}, {13, 30, false}, {20, 0, false}} {
		if got := inDailyPushWindow(at(c.h, c.m)); got != c.want {
			t.Errorf("%02d:%02d = %v, want %v", c.h, c.m, got, c.want)
		}
	}
}

// A failed run must give the day back, so a later tick of the window retries.
func TestDailyPushRetriesAfterFailure(t *testing.T) {
	_, rdb := testutil.NewRedis(t)
	db, err := sql.Open("postgres", "postgres://x@127.0.0.1:1/none?sslmode=disable&connect_timeout=1")
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	s := &Scheduler{rdb: rdb, notifSvc: service.NewNotificationService(&config.Config{}, repository.NewNotificationRepository(db))}
	ctx := context.Background()
	now := time.Date(2026, 12, 28, 12, 30, 0, 0, config.IranLocation)
	const key = "notif:daily_challenge:2026-12-28"

	// Already sent today: the key stays.
	rdb.Set(ctx, key, 1, 0)
	s.sendDailyPush(ctx, now)
	if n, _ := rdb.Exists(ctx, key).Result(); n != 1 {
		t.Fatal("the flag of a finished day was cleared")
	}

	rdb.Del(ctx, key)
	s.sendDailyPush(ctx, now)
	deadline := time.Now().Add(5 * time.Second)
	for {
		if n, _ := rdb.Exists(ctx, key).Result(); n == 0 {
			return
		}
		if time.Now().After(deadline) {
			t.Fatal("the flag was kept after a failed run")
		}
		time.Sleep(10 * time.Millisecond)
	}
}
