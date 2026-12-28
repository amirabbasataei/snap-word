package service

import (
	"context"
	"fmt"
	"strconv"
	"time"

	"wordchain/backend/internal/repository"
)

// dailyPushText is the midday message for one player: the prizes of last
// midnight if any are waiting, today's challenge if it is not played yet, both
// in one text. ok is false when there is nothing to say.
func dailyPushText(t repository.DailyPushTarget) (title, body string, ok bool) {
	if t.PrizeCoins <= 0 {
		if t.PlayedToday {
			return "", "", false
		}
		return "چالش روزانه زنجیر", "چالش امروز آماده‌ست!", true
	}
	coins := faNum(t.PrizeCoins)
	if rank, err := strconv.Atoi(t.WeeklyRank); err == nil {
		body = fmt.Sprintf("نفر %s جدول هفته شدی و %s سکه بردی! از صندوق جایزه‌ها بردارش.", faNum(rank), coins)
	} else {
		body = fmt.Sprintf("دیروز %s سکه بردی، از صندوق جایزه‌ها بردارش.", coins)
	}
	if !t.PlayedToday {
		body += " چالش امروز هم آماده‌ست!"
	}
	return "جایزه‌ات رسید!", body, true
}

// SendDailyPush sends the midday push of the Iran day `today`: at most one
// message per device. It blocks until delivery ends. An error means nothing
// was sent, so the caller may try again.
func (s *NotificationService) SendDailyPush(ctx context.Context, today time.Time) (PushResult, error) {
	targets, err := s.notifRepo.GetDailyPushTargets(ctx, today)
	if err != nil {
		return PushResult{}, fmt.Errorf("SendDailyPush: %w", err)
	}
	type message struct{ title, body string }
	batches := map[message][]PushTarget{}
	for _, t := range targets {
		if title, body, ok := dailyPushText(t); ok {
			m := message{title, body}
			batches[m] = append(batches[m], PushTarget{UserID: t.UserID, Token: t.Token})
		}
	}
	var total PushResult
	for m, batch := range batches {
		res := s.SendBatch(ctx, batch, m.title, m.body, "")
		total.Users += res.Users
		total.Devices += res.Devices
		total.Sent += res.Sent
		total.Failed += res.Failed
		total.Removed += res.Removed
	}
	return total, nil
}
