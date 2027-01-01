package service

import (
	"context"
	"time"
)

// SetNow lets tests move the admin session clock.
func (s *AdminAuthService) SetNow(f func() time.Time) { s.now = f }

// SetNow lets tests move the signup messages' clock.
func (s *AuthService) SetNow(f func() time.Time) { s.now = f }

// SignupPromos exposes the campaigns a new username account would get.
func (s *AuthService) SignupPromos(ctx context.Context) []string { return s.signupPromos(ctx) }

// SetNow lets tests move the dashboard clock.
func (s *AdminDashboardService) SetNow(f func() time.Time) { s.now = f }

// SetBaseURL points the Kavenegar client at a fake server.
func (k *KavenegarClient) SetBaseURL(u string) { k.baseURL = u }

// SetNow lets tests move the rating clock (the pair cap's Iran day).
func (s *RatingService) SetNow(f func() time.Time) { s.now = f }

// NewMatchmakingForTest builds a MatchmakingService without its background
// goroutine, Redis or hub, for the fallback-level tests.
func NewMatchmakingForTest(r RatingLookup) *MatchmakingService {
	return &MatchmakingService{ratings: r}
}

// FallbackDifficulty exposes the fallback AI level lookup.
func (s *MatchmakingService) FallbackDifficulty(ctx context.Context, userID string) string {
	return s.fallbackDifficulty(ctx, userID)
}

// SetNow lets tests move the tournament clock.
func (s *TournamentService) SetNow(f func() time.Time) { s.now = f }

// SetShuffle makes the tournament draw deterministic.
func (s *TournamentService) SetShuffle(f func([]string)) { s.shuffle = f }

// UseEitaaMessages sends the welcome messages to a fake server, without waits.
func (s *AuthService) UseEitaaMessages(url string) {
	m := NewEitaaMessenger(s.cfg.EitaaAppToken)
	m.url, m.retryAfter = url, []time.Duration{0, 0}
	s.eitaaMessages = m
}

// SetURL points the messenger at a fake server.
func (m *EitaaMessenger) SetURL(u string) { m.url = u }

// SendsEitaaMessages reports whether new Eitaa players would be written to.
func (s *AuthService) SendsEitaaMessages() bool { return s.eitaaMessages != nil }
