package scheduler

import (
	"context"
	"fmt"
	"log/slog"
	"sync/atomic"
	"time"

	"github.com/redis/go-redis/v9"

	"wordchain/backend/internal/config"
	"wordchain/backend/internal/repository"
	"wordchain/backend/internal/service"
)

// Scheduler runs background jobs on a 1-minute ticker.
type Scheduler struct {
	leaderboardSvc *service.LeaderboardService
	statsRepo      *repository.StatsRepository
	notifSvc       *service.NotificationService
	challengeSvc   *service.ChallengeService
	dailySvc       *service.DailyService
	analyticsSvc   *service.AnalyticsMaintenanceService
	rdb            *redis.Client
	analyticsBusy  atomic.Bool // one analytics maintenance pass at a time
}

// New creates a Scheduler. Call Start to run it.
func New(
	leaderboardSvc *service.LeaderboardService,
	statsRepo *repository.StatsRepository,
	notifSvc *service.NotificationService,
	challengeSvc *service.ChallengeService,
	dailySvc *service.DailyService,
	analyticsSvc *service.AnalyticsMaintenanceService,
	rdb *redis.Client,
) *Scheduler {
	return &Scheduler{
		leaderboardSvc: leaderboardSvc,
		statsRepo:      statsRepo,
		notifSvc:       notifSvc,
		challengeSvc:   challengeSvc,
		dailySvc:       dailySvc,
		analyticsSvc:   analyticsSvc,
		rdb:            rdb,
	}
}

// Start runs the scheduler goroutine until ctx is cancelled.
func (s *Scheduler) Start(ctx context.Context) {
	ticker := time.NewTicker(time.Minute)
	defer ticker.Stop()
	slog.Info("scheduler: started")
	for {
		select {
		case <-ctx.Done():
			slog.Info("scheduler: stopped")
			return
		case t := <-ticker.C:
			s.tick(ctx, t.In(config.IranLocation))
		}
	}
}

func (s *Scheduler) tick(ctx context.Context, now time.Time) {
	// All schedules run on Iran time (UTC+3:30; `now` is already in it).
	// Weekly reset: Saturday 00:00, i.e. the end of Friday — the Iranian week.
	if now.Weekday() == time.Saturday && now.Hour() == 0 && now.Minute() == 0 {
		s.leaderboardSvc.RunWeeklyReset(ctx, config.IranDate(now))
	}

	// The day's one broadcast push (prizes + challenge reminder): midday, never at night
	if inDailyPushWindow(now) {
		s.sendDailyPush(ctx, now)
	}

	// Streak at-risk notification: 20:00 Iran time daily (with per-user deduplication)
	if now.Hour() == 20 && now.Minute() == 0 {
		s.checkStreakAtRisk(ctx, now)
	}

	// Expire overdue friend challenges every 5 minutes
	if now.Minute()%5 == 0 {
		s.challengeSvc.ExpireOldChallenges(ctx)
	}

	// Ensure today's and tomorrow's Daily Challenge rows exist, every 5 minutes.
	// Checking (not just running once at midnight) makes this self-healing if the
	// scheduler was down when a day rolled over, and provisioning tomorrow's ahead
	// of time means it's already there when the day starts.
	if now.Minute()%5 == 0 {
		s.ensureDailyChallenges(ctx, now)
		s.payoutYesterday(ctx, now)
	}

	// Analytics partitions every 5 minutes (so a month rollover never finds the
	// table without a partition); rollups every 15. Both run off the ticker
	// goroutine because the rollup scans a day of events.
	if now.Minute()%5 == 0 {
		s.runAnalytics(ctx, now, now.Minute()%15 == 0)
	}
}

func (s *Scheduler) runAnalytics(ctx context.Context, now time.Time, rollup bool) {
	if !s.analyticsBusy.CompareAndSwap(false, true) {
		return
	}
	go func() {
		defer s.analyticsBusy.Store(false)
		if err := s.analyticsSvc.EnsurePartitions(ctx, now); err != nil {
			slog.Error("scheduler: analytics partitions failed", "error", err)
			return
		}
		if !rollup {
			return
		}
		if err := s.analyticsSvc.RefreshRecent(ctx, now); err != nil {
			slog.Error("scheduler: analytics rollup failed", "error", err)
			return
		}
		if err := s.analyticsSvc.RunDailyPass(ctx, now); err != nil {
			slog.Error("scheduler: analytics daily pass failed", "error", err)
		}
	}()
}

// payoutYesterday pays the Daily Challenge prizes for the day that just ended
// at Iran midnight. Checked every 5 minutes (not only at 00:00) so it is
// self-healing after downtime; a Redis flag set only on full success stops
// the rescans, and the inbox rows are idempotent regardless.
func (s *Scheduler) payoutYesterday(ctx context.Context, now time.Time) {
	yesterday := config.IranDate(now).AddDate(0, 0, -1)
	key := "payout:daily:" + yesterday.Format("2006-01-02")

	if n, err := s.rdb.Exists(ctx, key).Result(); err != nil || n > 0 {
		return
	}
	if err := s.dailySvc.RunDailyPayout(ctx, yesterday); err != nil {
		slog.Error("scheduler: daily payout failed", "error", err)
		return
	}
	if err := s.rdb.Set(ctx, key, 1, 72*time.Hour).Err(); err != nil {
		slog.Warn("scheduler: daily payout flag failed", "error", err)
	}
}

func (s *Scheduler) ensureDailyChallenges(ctx context.Context, now time.Time) {
	today := config.IranDate(now)
	tomorrow := today.AddDate(0, 0, 1)

	if err := s.dailySvc.EnsureChallenge(ctx, today); err != nil {
		slog.Error("scheduler: ensure today's daily challenge failed", "error", err)
	}
	if err := s.dailySvc.EnsureChallenge(ctx, tomorrow); err != nil {
		slog.Error("scheduler: ensure tomorrow's daily challenge failed", "error", err)
	}
}

// inDailyPushWindow reports whether now (Iran time) is at or shortly after the
// daily push time.
func inDailyPushWindow(now time.Time) bool {
	at := time.Date(now.Year(), now.Month(), now.Day(), config.DailyPushHour, config.DailyPushMinute, 0, 0, now.Location())
	return !now.Before(at) && now.Before(at.Add(config.DailyPushWindow))
}

// sendDailyPush sends the midday push, once per Iran day: a Redis key stops the
// later ticks of the window. Delivery runs off the ticker goroutine.
func (s *Scheduler) sendDailyPush(ctx context.Context, now time.Time) {
	today := config.IranDate(now)
	dateStr := today.Format("2006-01-02")
	dedupKey := fmt.Sprintf("notif:daily_challenge:%s", dateStr)

	set, err := s.rdb.SetNX(ctx, dedupKey, 1, 25*time.Hour).Result()
	if err != nil {
		slog.Error("scheduler: daily push dedup check failed", "error", err)
		return
	}
	if !set {
		return // Already sent today.
	}

	go func() {
		sendCtx, cancel := context.WithTimeout(ctx, config.NotifPushTimeout)
		defer cancel()
		res, err := s.notifSvc.SendDailyPush(sendCtx, today)
		if err != nil {
			slog.Error("scheduler: daily push failed", "error", err)
			// Nothing went out: let the next tick of the window try again.
			if err := s.rdb.Del(ctx, dedupKey).Err(); err != nil {
				slog.Warn("scheduler: daily push flag not cleared", "error", err)
			}
			return
		}
		slog.Info("scheduler: daily push sent", "date", dateStr, "devices", res.Devices, "sent", res.Sent, "failed", res.Failed)
	}()
}

// checkStreakAtRisk sends a streak-at-risk push to each eligible user.
// Redis key notif:streak_risk:{userID}:{date} (TTL 24h) prevents duplicate sends per user per day.
func (s *Scheduler) checkStreakAtRisk(ctx context.Context, now time.Time) {
	today := config.IranDate(now)
	dateStr := today.Format("2006-01-02")

	userIDs, err := s.statsRepo.GetUsersWithStreakAtRisk(ctx, today)
	if err != nil {
		slog.Error("scheduler: GetUsersWithStreakAtRisk failed", "error", err)
		return
	}

	sent := 0
	for _, uid := range userIDs {
		dedupKey := fmt.Sprintf("notif:streak_risk:%s:%s", uid, dateStr)
		set, err := s.rdb.SetNX(ctx, dedupKey, 1, 24*time.Hour).Result()
		if err != nil {
			slog.Warn("scheduler: streak-at-risk dedup check failed", "userID", uid, "error", err)
			continue
		}
		if !set {
			continue // Already notified this user today.
		}
		if err := s.notifSvc.SendToUser(ctx, uid,
			"زنجیرت در خطره!",
			"تا نیمه‌شب یه بازی بزن که رکوردت نپره.",
		); err != nil {
			slog.Warn("scheduler: streak-at-risk notification failed", "userID", uid, "error", err)
		} else {
			sent++
		}
	}

	if sent > 0 {
		slog.Info("scheduler: streak-at-risk notifications sent", "count", sent)
	}
}
