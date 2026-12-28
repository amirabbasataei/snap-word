package service

import (
	"testing"

	"wordchain/backend/internal/repository"
)

func TestDailyPushText(t *testing.T) {
	const inbox = "از صندوق جایزه‌ها بردارش."
	cases := []struct {
		name        string
		in          repository.DailyPushTarget
		title, body string
		ok          bool
	}{
		{"nothing waiting", repository.DailyPushTarget{},
			"چالش روزانه زنجیر", "چالش امروز آماده‌ست!", true},
		{"already played, no prize", repository.DailyPushTarget{PlayedToday: true}, "", "", false},
		{"prize", repository.DailyPushTarget{PrizeCoins: 70},
			"جایزه‌ات رسید!", "دیروز ۷۰ سکه بردی، " + inbox + " چالش امروز هم آماده‌ست!", true},
		{"prize, already played", repository.DailyPushTarget{PrizeCoins: 70, PlayedToday: true},
			"جایزه‌ات رسید!", "دیروز ۷۰ سکه بردی، " + inbox, true},
		{"weekly winner", repository.DailyPushTarget{PrizeCoins: 510, WeeklyRank: "1"},
			"جایزه‌ات رسید!", "نفر ۱ جدول هفته شدی و ۵۱۰ سکه بردی! " + inbox + " چالش امروز هم آماده‌ست!", true},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			title, body, ok := dailyPushText(c.in)
			if title != c.title || body != c.body || ok != c.ok {
				t.Fatalf("got %q / %q / %v", title, body, ok)
			}
		})
	}
}
