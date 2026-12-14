package service_test

import (
	"context"
	"errors"
	"slices"
	"sync"
	"sync/atomic"
	"testing"

	"wordchain/backend/internal/party"
	"wordchain/backend/internal/repository"
	"wordchain/backend/internal/service"
	"wordchain/backend/internal/testutil"
)

type partyCoins map[string]int

func (p partyCoins) GetUserByID(_ context.Context, id string) (*repository.User, error) {
	return &repository.User{ID: id, Coins: p[id]}, nil
}

type partyFriendList map[string][]string

func (p partyFriendList) GetFriendIDs(_ context.Context, id string) ([]string, error) { return p[id], nil }

type partyOn struct{ on atomic.Bool }

func (p *partyOn) RoomsEnabled(context.Context) bool { return p.on.Load() }

type partyPushes struct {
	mu     sync.Mutex
	bodies map[string][]string
}

func (p *partyPushes) SendToUser(_ context.Context, id, _, body string) error {
	p.mu.Lock()
	defer p.mu.Unlock()
	p.bodies[id] = append(p.bodies[id], body)
	return nil
}

type partyNames struct{}

func (partyNames) GetUsernames(_ context.Context, ids []string) (map[string]string, error) {
	out := map[string]string{}
	for _, id := range ids {
		out[id] = "سارا"
	}
	return out, nil
}

type partyStoreStub struct {
	short   []string
	err     error
	started []repository.PartyMatch
}

func (s *partyStoreStub) StartMatch(_ context.Context, m repository.PartyMatch) (string, []string, error) {
	s.started = append(s.started, m)
	return "match-1", s.short, s.err
}

func (s *partyStoreStub) FinishMatch(context.Context, repository.PartyResult) (bool, error) {
	return true, s.err
}

func (s *partyStoreStub) AbandonActive(context.Context) (int, int, error) { return 2, 120, s.err }

func TestPartyInviteTellsFriendsOnce(t *testing.T) {
	ctx := context.Background()
	hub := party.NewHub(party.Deps{Usernames: partyNames{}})
	on := &partyOn{}
	on.on.Store(true)
	events := &recordingNotifier{}
	pushes := &partyPushes{bodies: map[string][]string{}}
	svc := service.NewPartyService(service.PartyServiceDeps{
		Hub: hub, Users: partyCoins{"a": 100, "b": 100}, Friends: partyFriendList{"a": {"b", "c"}},
		Switch: on, Events: events, Push: pushes, Store: &partyStoreStub{},
	})
	room, err := svc.Create(ctx, "a", party.DefaultSettings(), party.VisibilityPrivate)
	if err != nil {
		t.Fatal(err)
	}

	for attempt := range 2 {
		invited, err := svc.Invite(ctx, "a", room.RoomID, []string{"b", "x", "c", "b", "a"})
		if err != nil || !slices.Equal(invited, []string{"b", "c"}) {
			t.Fatalf("invite %d: %v %v", attempt+1, invited, err)
		}
	}
	if len(events.events) != 2 {
		t.Fatalf("%d events, want one per friend", len(events.events))
	}
	ev := events.events[0]
	if ev.userID != "b" || ev.typ != "room_invite" || ev.payload["room_id"] != room.RoomID ||
		ev.payload["code"] != room.Code || ev.payload["host_username"] != "سارا" || ev.payload["fee"] != 20 {
		t.Fatalf("event: %+v", ev)
	}
	if !slices.Equal(pushes.bodies["b"], []string{"سارا دعوتت کرده به اتاق"}) || len(pushes.bodies["c"]) != 1 ||
		len(pushes.bodies["x"]) != 0 {
		t.Fatalf("pushes: %v", pushes.bodies)
	}

	if _, err := svc.Invite(ctx, "b", room.RoomID, []string{"a"}); !errors.Is(err, party.ErrRoomNotFound) {
		t.Fatalf("a stranger to the room: %v", err)
	}
	on.on.Store(false)
	if _, err := svc.Invite(ctx, "a", room.RoomID, []string{"b"}); !errors.Is(err, party.ErrRoomsDisabled) {
		t.Fatalf("switched off: %v", err)
	}
}

func TestPartyLedgerNamesWhoCannotPay(t *testing.T) {
	ctx := context.Background()
	store := &partyStoreStub{}
	ledger := service.NewPartyLedger(store)
	start := party.MatchStart{
		Mode: party.ModeRace, Visibility: party.VisibilityPublic, Fee: 20,
		Players: []party.SeatedPlayer{{UserID: "a", Seat: 0}, {UserID: "b", Seat: 1}},
	}
	id, err := ledger.StartMatch(ctx, start)
	if err != nil || id != "match-1" || len(store.started[0].Players) != 2 || store.started[0].EntryFee != 20 {
		t.Fatalf("start: %q %v %+v", id, err, store.started)
	}

	store.short = []string{"b"}
	var short *party.CannotPayError
	if _, err := ledger.StartMatch(ctx, start); !errors.As(err, &short) || !slices.Equal(short.UserIDs, []string{"b"}) {
		t.Fatalf("short: %v", err)
	}
}

func TestPartyRecoverAbandoned(t *testing.T) {
	store := &partyStoreStub{}
	svc := service.NewPartyService(service.PartyServiceDeps{Store: store})
	if err := svc.RecoverAbandoned(context.Background()); err != nil {
		t.Fatal(err)
	}
	store.err = errors.New("database down")
	if err := svc.RecoverAbandoned(context.Background()); err == nil {
		t.Fatal("the failure was swallowed")
	}
}

func TestPartyRoomsSwitch(t *testing.T) {
	ctx := context.Background()
	audit := testutil.NewFakeAdminStore()
	settings := service.NewSettingsService(&memSettings{rows: map[string]*repository.Setting{}},
		service.NewAuditService(audit), func() bool { return true })
	var told []bool
	settings.OnRoomsSwitch(func(on bool) { told = append(told, on) })
	actor := service.AuditActor{Name: "owner1"}

	if settings.RoomsEnabled(ctx) || settings.RoomsStatus(ctx).UpdatedAt != nil {
		t.Fatal("rooms must start switched off")
	}
	if _, err := settings.SetRoomsEnabled(ctx, actor, true, " x "); !errors.Is(err, service.ErrReasonRequired) {
		t.Fatalf("no reason: %v", err)
	}
	st, err := settings.SetRoomsEnabled(ctx, actor, true, "آزمایش محلی")
	if err != nil || !st.Enabled || st.UpdatedBy != "owner1" || !settings.RoomsEnabled(ctx) {
		t.Fatalf("on: %+v %v", st, err)
	}
	if _, err := settings.SetRoomsEnabled(ctx, actor, false, "پایان آزمایش"); err != nil || settings.RoomsEnabled(ctx) {
		t.Fatalf("off: %v", err)
	}
	if !slices.Equal(told, []bool{true, false}) {
		t.Fatalf("hook: %v", told)
	}
	if acts := audit.AuditActions(); !slices.Equal(acts, []string{"settings.rooms", "settings.rooms"}) {
		t.Fatalf("audit: %v", acts)
	}
	if !settings.OTPSMSEnabled(ctx) {
		t.Fatal("the SMS switch must not be touched")
	}
}
