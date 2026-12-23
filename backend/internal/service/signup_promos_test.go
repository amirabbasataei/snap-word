package service_test

import (
	"context"
	"errors"
	"slices"
	"testing"
	"time"

	"wordchain/backend/internal/config"
	"wordchain/backend/internal/repository"
	"wordchain/backend/internal/service"
)

type fakeOpenTournaments struct {
	open bool
	err  error
}

func (f fakeOpenTournaments) RegistrationOpen(context.Context) (bool, error) { return f.open, f.err }

type fakeSettings map[string]string

func (f fakeSettings) Get(_ context.Context, key string) (*repository.Setting, error) {
	if v, ok := f[key]; ok {
		return &repository.Setting{Value: v}, nil
	}
	return nil, nil
}
func (f fakeSettings) Set(context.Context, string, string, string) error { return nil }

func TestSignupPromos(t *testing.T) {
	inDey := config.TournamentPromoUntil.Add(-time.Second)
	const tournament, rooms = config.TournamentPromoCampaignID, config.RoomsPromoCampaignID
	for name, tc := range map[string]struct {
		rooms string
		tour  fakeOpenTournaments
		now   time.Time
		want  []string
	}{
		"both":                 {"true", fakeOpenTournaments{open: true}, inDey, []string{rooms, tournament}},
		"rooms switched off":   {"false", fakeOpenTournaments{open: true}, inDey, []string{tournament}},
		"no open tournament":   {"true", fakeOpenTournaments{}, inDey, []string{rooms}},
		"tournament lookup":    {"true", fakeOpenTournaments{err: errors.New("db")}, inDey, []string{rooms}},
		"Dey is over":          {"true", fakeOpenTournaments{open: true}, config.TournamentPromoUntil, []string{rooms}},
		"nothing to invite to": {"false", fakeOpenTournaments{}, inDey, nil},
	} {
		t.Run(name, func(t *testing.T) {
			settings := service.NewSettingsService(fakeSettings{service.SettingRoomsEnabled: tc.rooms}, nil, nil)
			auth := service.NewAuthService(nil, nil, nil, &config.Config{}).WithSettings(settings)
			auth.SetTournaments(tc.tour)
			auth.SetNow(func() time.Time { return tc.now })
			if got := auth.SignupPromos(context.Background()); !slices.Equal(got, tc.want) {
				t.Fatalf("got %v, want %v", got, tc.want)
			}
		})
	}
}

// A new username account finds three separate messages, the phone reminder on top.
func TestCreateUsernameAccount_InboxMessages(t *testing.T) {
	h := newOTPHarness(t, false)
	ctx := context.Background()
	if _, err := h.settings.SetRoomsEnabled(ctx, service.AuditActor{Name: "o"}, true, "تست"); err != nil {
		t.Fatal(err)
	}
	h.auth.SetTournaments(fakeOpenTournaments{open: true})
	h.auth.SetNow(func() time.Time { return config.TournamentPromoUntil.Add(-time.Hour) })

	pair, err := h.auth.CreateUsernameAccount(ctx, "newcomer", "")
	if err != nil {
		t.Fatal(err)
	}
	msgs, err := repository.NewInboxRepository(h.db).ListUnread(ctx, pair.UserID)
	if err != nil {
		t.Fatal(err)
	}
	var routes []string
	for _, m := range msgs {
		if m.Title == "" || m.Body == "" {
			t.Errorf("empty message %+v", m)
		}
		routes = append(routes, m.Route)
	}
	if want := []string{"/profile", "/tournaments", ""}; !slices.Equal(routes, want) {
		t.Fatalf("routes = %q, want %q", routes, want)
	}
}

func TestTournamentRegistrationOpen(t *testing.T) {
	e := newTournamentEnv(t)
	check := func(want bool) {
		t.Helper()
		if got, err := e.svc.RegistrationOpen(context.Background()); err != nil || got != want {
			t.Fatalf("open = %v, %v, want %v", got, err, want)
		}
	}
	check(true)
	e.now = e.start.Add(-5 * time.Minute) // the draw
	check(false)
}
