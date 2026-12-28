package service_test

import (
	"context"
	"errors"
	"slices"
	"sync"
	"sync/atomic"
	"testing"

	"github.com/alicebob/miniredis/v2"
	"github.com/redis/go-redis/v9"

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

func (p partyFriendList) GetFriendIDs(_ context.Context, id string) ([]string, error) {
	return p[id], nil
}

type partyOn struct{ on atomic.Bool }

func (p *partyOn) RoomsEnabled(context.Context) bool { return p.on.Load() }

type partyPushes struct {
	mu     sync.Mutex
	bodies map[string][]string
	route  string // of the last one
}

func (p *partyPushes) SendToUserRoute(_ context.Context, id, _, body, route string) error {
	p.mu.Lock()
	defer p.mu.Unlock()
	p.bodies[id] = append(p.bodies[id], body)
	p.route = route
	return nil
}

func (p *partyPushes) to(id string) []string {
	p.mu.Lock()
	defer p.mu.Unlock()
	return slices.Clone(p.bodies[id])
}

// partyApps is who has the app open.
type partyApps map[string]bool

func (p partyApps) Connected(id string) int {
	if p[id] {
		return 1
	}
	return 0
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
		Switch: on, Events: events, Push: pushes, Presence: partyApps{"b": true, "c": true}, Store: &partyStoreStub{},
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

// A friend whose app is closed gets the invitation when they open it: the push
// alone has no way into a private room.
func TestPartyInviteWaitsForAClosedApp(t *testing.T) {
	ctx := context.Background()
	hub := party.NewHub(party.Deps{Usernames: partyNames{}})
	on := &partyOn{}
	on.on.Store(true)
	events, apps := &recordingNotifier{}, partyApps{}
	pushes := &partyPushes{bodies: map[string][]string{}}
	svc := service.NewPartyService(service.PartyServiceDeps{
		Hub: hub, Users: partyCoins{"a": 100, "b": 100, "d": 100}, Friends: partyFriendList{"a": {"b", "c"}, "d": {"b"}},
		Switch: on, Events: events, Push: pushes, Presence: apps, Store: &partyStoreStub{},
	})
	room, err := svc.Create(ctx, "a", party.DefaultSettings(), party.VisibilityPrivate)
	if err != nil {
		t.Fatal(err)
	}
	other, err := svc.Create(ctx, "d", party.DefaultSettings(), party.VisibilityPrivate)
	if err != nil {
		t.Fatal(err)
	}
	for host, id := range map[string]string{"a": room.RoomID, "d": other.RoomID} {
		if _, err := svc.Invite(ctx, host, id, []string{"b"}); err != nil {
			t.Fatal(err)
		}
	}
	if len(events.events) != 0 || len(pushes.to("b")) != 2 || pushes.route != "/messages" {
		t.Fatalf("events %+v, pushes %v, route %q", events.events, pushes.to("b"), pushes.route)
	}

	svc.DeliverInvites("c") // nothing for c
	svc.DeliverInvites("b")
	svc.DeliverInvites("b") // said once
	got := map[any]any{}
	for _, e := range events.events {
		if e.userID != "b" || e.typ != "room_invite" {
			t.Fatalf("event: %+v", e)
		}
		got[e.payload["room_id"]] = e.payload["code"]
	}
	if len(events.events) != 2 || got[room.RoomID] != room.Code || got[other.RoomID] != other.Code {
		t.Fatalf("delivered: %v", got)
	}

	// Already in the room by its code: the invitation is settled.
	if _, err := svc.Invite(ctx, "a", room.RoomID, []string{"c"}); err != nil {
		t.Fatal(err)
	}
	if _, err := hub.JoinByCode(ctx, room.Code, "c"); err != nil {
		t.Fatal(err)
	}
	svc.DeliverInvites("c")
	if len(events.events) != 2 {
		t.Fatal("invited into the room they sit in")
	}
}

func TestPartyAnnounceTellsWhoIsNotLooking(t *testing.T) {
	pushes := &partyPushes{bodies: map[string][]string{}}
	svc := service.NewPartyService(service.PartyServiceDeps{
		Push: pushes, Presence: partyApps{"watching": true, "elsewhere": true}, Store: &partyStoreStub{},
	})
	to := []party.NoticeTo{
		{UserID: "watching", InRoom: true},
		{UserID: "background", InRoom: true}, // the phone still holds the room's socket
		{UserID: "elsewhere"},
		{UserID: "closed"},
	}
	joined := party.Notice{Kind: party.NoticeJoined, RoomID: "r", ByID: "b", ByName: "سارا", To: to, Taken: 2, Seats: 4}
	svc.Announce(joined)
	svc.Announce(joined) // left and came back
	if len(pushes.to("watching")) != 0 {
		t.Fatal("told somebody who sees it")
	}
	for _, id := range []string{"background", "elsewhere", "closed"} {
		if got := pushes.to(id); !slices.Equal(got, []string{"سارا اومد. الان ۲ نفر از ۴ نفرید"}) {
			t.Fatalf("%s: %q", id, got)
		}
	}
	if pushes.route != "/rooms" {
		t.Fatalf("route %q", pushes.route)
	}

	joined.Taken = 4
	svc.Announce(joined) // the room being full is news, whoever filled it
	for range 2 {
		svc.Announce(party.Notice{Kind: party.NoticeAwaited, RoomID: "r", To: to[3:], Taken: 4, Seats: 4})
	}
	if got := pushes.to("closed"); len(got) != 3 || got[1] != "سارا هم اومد. بیا تا بازی شروع بشه" ||
		got[2] != "یه نفر می‌خواد بازی رو شروع کنه. زود بیا" {
		t.Fatalf("closed: %q", got)
	}
}

func TestPartyRoomStore(t *testing.T) {
	ctx := context.Background()
	mr := miniredis.RunT(t)
	store := service.NewPartyRoomStore(redis.NewClient(&redis.Options{Addr: mr.Addr()}))
	if rooms, err := store.LoadRooms(ctx); err != nil || len(rooms) != 0 {
		t.Fatalf("empty: %v %v", rooms, err)
	}
	for id, data := range map[string]string{"r1": "old", "r2": `{"id":"r2"}`} {
		if err := store.SaveRoom(ctx, id, []byte(data)); err != nil {
			t.Fatal(err)
		}
	}
	if err := store.SaveRoom(ctx, "r1", []byte("new")); err != nil {
		t.Fatal(err)
	}
	if err := store.DeleteRoom(ctx, "r2"); err != nil {
		t.Fatal(err)
	}
	if rooms, err := store.LoadRooms(ctx); err != nil || len(rooms) != 1 || string(rooms["r1"]) != "new" {
		t.Fatalf("rooms: %v %v", rooms, err)
	}
}

func TestPartyLedgerNamesWhoCannotPay(t *testing.T) {
	ctx := context.Background()
	store := &partyStoreStub{}
	ledger := service.NewPartyLedger(store)
	start := party.MatchStart{
		Mode: party.ModeRace, Visibility: party.VisibilityPublic, Fee: 20,
		Players: []party.SeatedPlayer{{UserID: "a", Seat: 0}, {UserID: "b", Seat: 1}},
		Bots:    []party.SeatedBot{{ID: "bot:1", Name: "ربات ۱", Level: "easy", Seat: 2}},
	}
	id, err := ledger.StartMatch(ctx, start)
	if err != nil || id != "match-1" || len(store.started[0].Players) != 2 || len(store.started[0].Bots) != 1 || store.started[0].EntryFee != 20 {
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
