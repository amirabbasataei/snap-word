package handler_test

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"strings"
	"testing"
	"time"

	"wordchain/backend/internal/handler"
	"wordchain/backend/internal/middleware"
	"wordchain/backend/internal/party"
	"wordchain/backend/internal/repository"
	"wordchain/backend/internal/service"
	"wordchain/backend/internal/testutil"
)

const partyMatchID = "7a1b2c3d-0000-4000-8000-000000000001"

type fakePartyStore struct {
	last   repository.AdminPartyListParams
	rows   []repository.AdminPartyRow
	detail map[string]*repository.AdminPartyRow
	err    error
}

func (f *fakePartyStore) ListPartyMatches(_ context.Context, p repository.AdminPartyListParams) ([]repository.AdminPartyRow, int, error) {
	f.last = p
	return f.rows, len(f.rows), f.err
}

func (f *fakePartyStore) PartyMatchDetail(_ context.Context, id string) (*repository.AdminPartyRow, error) {
	if f.err != nil {
		return nil, f.err
	}
	if row, ok := f.detail[id]; ok {
		return row, nil
	}
	return nil, repository.ErrAdminPartyNotFound
}

type fakePartyLive struct{ snap party.HubSnapshot }

func (f fakePartyLive) Snapshot() party.HubSnapshot { return f.snap }

func intp(n int) *int { return &n } // a place or a count that is set

func partyFixture() *fakePartyStore {
	started := time.Date(2026, 12, 14, 10, 0, 0, 0, time.UTC)
	ended := started.Add(95 * time.Second)
	finished := repository.AdminPartyRow{
		ID: partyMatchID, Mode: "race", Visibility: "private", Status: "finished", EntryFee: 20,
		HostID: "u1", HostName: "ali", WinnerID: "u1", WinnerName: "ali",
		StartedAt: started, EndedAt: &ended, ChainLength: 2,
		Players: []repository.AdminPartyPlayer{
			{UserID: "u1", Username: "ali", Seat: 0, Place: intp(1), FinalCount: intp(0), FeePaid: 20, Payout: 36},
			{UserID: "u2", Username: "sara", Seat: 1, Place: intp(2), FinalCount: intp(4), FeePaid: 20, Payout: 12},
			{UserID: "u3", Username: "reza", Seat: 2, FeePaid: 20, OutReason: "left"},
		},
		Settings: json.RawMessage(`{"mode":"race","seats":3,"fee":20,"turn_sec":15,"drop_ms":500,"floor_sec":5,"target":20,"rules":{"skip":"ش"}}`),
		Chain:    json.RawMessage(`[{"player_id":"u1","word":"کتاب"},{"player_id":"u2","word":"بهار"},{"player_id":"bot:1","word":"روز"}]`),
		Bots:     []repository.PartyBot{{ID: "bot:1", Name: "ربات ۱", Level: "easy", Seat: 3}},
	}
	abandoned := repository.AdminPartyRow{
		ID: "7a1b2c3d-0000-4000-8000-000000000002", Mode: "elimination", Visibility: "public", Status: "abandoned",
		EntryFee: 20, HostID: "u1", HostName: "ali", StartedAt: started,
		Players: []repository.AdminPartyPlayer{{UserID: "u1", Username: "ali", FeePaid: 20, Payout: 20}},
	}
	return &fakePartyStore{
		rows:   []repository.AdminPartyRow{finished, abandoned},
		detail: map[string]*repository.AdminPartyRow{finished.ID: &finished},
	}
}

func partyEnv(t *testing.T, store *fakePartyStore, live party.HubSnapshot) (*adminEnv, string) {
	t.Helper()
	e := newAdminEnv(t, "", true)
	h := handler.NewAdminPartyHandler(service.NewAdminPartyService(store, fakePartyLive{live}))
	g := e.router.Group("/api/v1/admin", middleware.RequireAdmin("", e.auth))
	g.GET("/party/live", h.Live)
	g.GET("/party/matches", h.List)
	g.GET("/party/matches/:id", h.Get)
	return e, e.login(t, "peek") // a viewer: these pages are open to every role
}

type adminPartyReply struct {
	code int
	body string
	data map[string]any
}

func partyGet(e *adminEnv, cookie, path string) adminPartyReply {
	w := e.do(call{method: "GET", path: "/api/v1/admin" + path, cookie: cookie})
	var out struct {
		Data map[string]any `json:"data"`
	}
	_ = json.Unmarshal(w.Body.Bytes(), &out)
	return adminPartyReply{w.Code, w.Body.String(), out.Data}
}

func TestAdminParty_RequiresASession(t *testing.T) {
	e, _ := partyEnv(t, partyFixture(), party.HubSnapshot{})
	for _, p := range []string{"/party/live", "/party/matches", "/party/matches/" + partyMatchID} {
		if r := partyGet(e, "", p); r.code != http.StatusUnauthorized {
			t.Errorf("%s anonymous: %d", p, r.code)
		}
	}
}

func TestAdminParty_ListAndFilters(t *testing.T) {
	store := partyFixture()
	e, viewer := partyEnv(t, store, party.HubSnapshot{})

	r := partyGet(e, viewer, "/party/matches")
	if r.code != http.StatusOK {
		t.Fatalf("list: %d %s", r.code, r.body)
	}
	items := r.data["items"].([]any)
	if len(items) != 2 || r.data["total"].(float64) != 2 {
		t.Fatalf("items: %s", r.body)
	}
	first := items[0].(map[string]any)
	if first["pot"].(float64) != 60 || first["paid_out"].(float64) != 48 || first["duration_sec"].(float64) != 95 ||
		first["visibility"] != "private" || first["winner_name"] != "ali" {
		t.Errorf("finished row: %v", first)
	}
	// A player with no rank has a null place; an abandoned match has no end.
	if p := first["players"].([]any)[2].(map[string]any); p["place"] != nil || p["out_reason"] != "left" {
		t.Errorf("unranked player: %v", p)
	}
	second := items[1].(map[string]any)
	if second["status"] != "abandoned" || second["ended_at"] != nil || second["duration_sec"] != nil || second["winner_id"] != "" {
		t.Errorf("abandoned row: %v", second)
	}
	if strings.Contains(r.body, `"code"`) {
		t.Errorf("a room code is in the list: %s", r.body)
	}

	// Filters reach the store; dates are Iran days, the end day inclusive.
	r = partyGet(e, viewer, "/party/matches?mode=elimination&visibility=public&status=abandoned&q=%20ali%20&from=2026-12-01&to=2026-12-14&page=2&page_size=10")
	if r.code != http.StatusOK {
		t.Fatalf("filtered: %d %s", r.code, r.body)
	}
	p := store.last
	iran := time.FixedZone("iran", 3*3600+1800)
	if p.Mode != "elimination" || p.Visibility != "public" || p.Status != "abandoned" || p.Query != "ali" ||
		p.Page != 2 || p.PageSize != 10 ||
		!p.From.Equal(time.Date(2026, 12, 1, 0, 0, 0, 0, iran)) || !p.To.Equal(time.Date(2026, 12, 15, 0, 0, 0, 0, iran)) {
		t.Errorf("params: %+v", p)
	}

	// An empty result is a page, not an error.
	store.rows = nil
	if r = partyGet(e, viewer, "/party/matches"); r.code != http.StatusOK || len(r.data["items"].([]any)) != 0 {
		t.Errorf("empty: %d %s", r.code, r.body)
	}
}

func TestAdminParty_BadFiltersAre400(t *testing.T) {
	e, viewer := partyEnv(t, partyFixture(), party.HubSnapshot{})
	for _, q := range []string{
		"?mode=nope", "?visibility=secret", "?status=pending", "?from=2026-99-01", "?to=yesterday",
		"?from=2026-12-10&to=2026-12-01", "?page=abc", "?page_size=x",
	} {
		w := e.do(call{method: "GET", path: "/api/v1/admin/party/matches" + q, cookie: viewer})
		if w.Code != http.StatusBadRequest || errCode(t, w) != "validation_error" {
			t.Errorf("%s: %d %s", q, w.Code, w.Body)
		}
	}
}

func TestAdminParty_DetailAndNotFound(t *testing.T) {
	e, viewer := partyEnv(t, partyFixture(), party.HubSnapshot{})

	r := partyGet(e, viewer, "/party/matches/"+strings.ToUpper(partyMatchID))
	if r.code != http.StatusOK {
		t.Fatalf("detail: %d %s", r.code, r.body)
	}
	chain := r.data["chain"].([]any)
	if len(chain) != 3 || chain[2].(map[string]any)["username"] != "ربات ۱" || chain[0].(map[string]any)["username"] != "ali" || chain[1].(map[string]any)["word"] != "بهار" {
		t.Errorf("chain: %v", chain)
	}
	bots := r.data["bots"].([]any)
	if len(bots) != 1 || bots[0].(map[string]any)["level"] != "easy" || len(r.data["players"].([]any)) != 3 {
		t.Errorf("bots: %v", bots)
	}
	settings := r.data["settings"].(map[string]any)
	if settings["seats"].(float64) != 3 || settings["rules"].(map[string]any)["skip"] != "ش" {
		t.Errorf("settings: %v", settings)
	}
	if strings.Contains(r.body, `"code"`) {
		t.Errorf("a room code is in the detail: %s", r.body)
	}

	for _, id := range []string{"not-a-uuid", "7a1b2c3d-0000-4000-8000-0000000000ff"} {
		w := e.do(call{method: "GET", path: "/api/v1/admin/party/matches/" + id, cookie: viewer})
		if w.Code != http.StatusNotFound || errCode(t, w) != "party_match_not_found" {
			t.Errorf("%s: %d %s", id, w.Code, w.Body)
		}
	}
}

func TestAdminParty_StoreFailureIs500(t *testing.T) {
	store := partyFixture()
	store.err = errors.New("database down")
	e, viewer := partyEnv(t, store, party.HubSnapshot{})
	for _, p := range []string{"/party/matches", "/party/matches/" + partyMatchID} {
		w := e.do(call{method: "GET", path: "/api/v1/admin" + p, cookie: viewer})
		if w.Code != http.StatusInternalServerError || errCode(t, w) != "internal_error" {
			t.Errorf("%s: %d %s", p, w.Code, w.Body)
		}
	}
}

func TestAdminParty_Live(t *testing.T) {
	created := time.Date(2026, 12, 14, 9, 0, 0, 0, time.UTC)
	snap := party.HubSnapshot{
		Rooms: 2, Waiting: 1, Active: 1, Players: 5, Connected: 4,
		List: []party.RoomLive{
			{RoomID: "abc", Visibility: party.VisibilityPublic, Mode: party.ModeRace, Status: party.StatusActive,
				HostName: "ali", Players: 4, Bots: 2, Alive: 4, Connected: 4, Seats: 6, Fee: 20, Pot: 80, Round: 3, CreatedAt: created},
			{Visibility: party.VisibilityPrivate, Mode: party.ModeElimination, Status: party.StatusWaiting,
				HostName: "sara", Players: 1, Alive: 1, Seats: 3, Fee: 20, Pot: 20, CreatedAt: created},
		},
	}
	e, viewer := partyEnv(t, partyFixture(), snap)

	r := partyGet(e, viewer, "/party/live")
	if r.code != http.StatusOK {
		t.Fatalf("live: %d %s", r.code, r.body)
	}
	if r.data["rooms"].(float64) != 2 || r.data["players"].(float64) != 5 || r.data["active"].(float64) != 1 {
		t.Errorf("counts: %s", r.body)
	}
	list := r.data["list"].([]any)
	pub, priv := list[0].(map[string]any), list[1].(map[string]any)
	if pub["room_id"] != "abc" || pub["round"].(float64) != 3 || pub["pot"].(float64) != 80 || pub["bots"].(float64) != 2 {
		t.Errorf("public room: %v", pub)
	}
	if priv["room_id"] != "" || priv["visibility"] != "private" {
		t.Errorf("private room: %v", priv)
	}
	if strings.Contains(r.body, `"code"`) {
		t.Errorf("a room code is in the live list: %s", r.body)
	}
}

func TestAdminParty_LiveWithoutAHubIsEmpty(t *testing.T) {
	e := newAdminEnv(t, "", true)
	h := handler.NewAdminPartyHandler(service.NewAdminPartyService(partyFixture(), nil))
	e.router.GET("/api/v1/admin/party/live", middleware.RequireAdmin("", e.auth), h.Live)
	r := partyGet(e, e.login(t, "peek"), "/party/live")
	if r.code != http.StatusOK || r.data["rooms"].(float64) != 0 || len(r.data["list"].([]any)) != 0 {
		t.Errorf("no hub: %d %s", r.code, r.body)
	}
}

// The rooms' switch is mounted the way main.go does: everyone may read it,
// only an owner may flip it, and the reason is required.
func TestAdminRoomsSwitch_OwnerOnly(t *testing.T) {
	e := newAdminEnv(t, "", true)
	settings := service.NewSettingsService(&partyRows{rows: map[string]*repository.Setting{}},
		service.NewAuditService(testutil.NewFakeAdminStore()), func() bool { return true })
	h := handler.NewAdminSettingsHandler(settings)
	g := e.router.Group("/api/v1/admin", middleware.RequireAdmin("", e.auth))
	g.GET("/settings/rooms", h.Rooms)
	g.PUT("/settings/rooms", middleware.RequireRole(service.AdminRoleOwner), h.SetRooms)
	viewer, owner := e.login(t, "peek"), e.login(t, "boss")
	const path = "/api/v1/admin/settings/rooms"

	if w := e.do(call{method: "GET", path: path, cookie: viewer}); w.Code != http.StatusOK || !strings.Contains(w.Body.String(), `"enabled":false`) {
		t.Errorf("viewer reads: %d %s", w.Code, w.Body)
	}
	w := e.do(call{method: "PUT", path: path, cookie: viewer, csrf: true, body: `{"enabled":true,"reason":"آزمایش محلی"}`})
	if w.Code != http.StatusForbidden || errCode(t, w) != "insufficient_role" {
		t.Errorf("viewer writes: %d %s", w.Code, w.Body)
	}
	w = e.do(call{method: "PUT", path: path, cookie: owner, csrf: true, body: `{"enabled":true,"reason":" "}`})
	if w.Code != http.StatusBadRequest || errCode(t, w) != "reason_required" {
		t.Errorf("owner, no reason: %d %s", w.Code, w.Body)
	}
	w = e.do(call{method: "PUT", path: path, cookie: owner, csrf: true, body: `{"enabled":true,"reason":"آزمایش محلی"}`})
	if w.Code != http.StatusOK || !strings.Contains(w.Body.String(), `"enabled":true`) || !strings.Contains(w.Body.String(), `"updated_by":"boss"`) {
		t.Errorf("owner writes: %d %s", w.Code, w.Body)
	}
}
