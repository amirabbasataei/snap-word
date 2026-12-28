package handler_test

// The rooms' API over the real service and hub, with no database: every error
// code, the kill switch and the socket's own checks.

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/gorilla/websocket"

	"wordchain/backend/internal/handler"
	"wordchain/backend/internal/middleware"
	"wordchain/backend/internal/party"
	"wordchain/backend/internal/repository"
	"wordchain/backend/internal/service"
	"wordchain/backend/internal/testutil"
)

// Tokens are "tok-<user id>".
type partyTokens struct{}

func (partyTokens) ParseAccessToken(raw string) (string, string, error) {
	id, ok := strings.CutPrefix(raw, "tok-")
	if !ok {
		return "", "", errors.New("bad token")
	}
	return id, id, nil
}

func (partyTokens) IsBanned(_ context.Context, id string) (bool, error) { return id == "banned", nil }

type partyWallet struct{}

func (partyWallet) GetUserByID(_ context.Context, id string) (*repository.User, error) {
	if id == "broken" {
		return nil, errors.New("database down")
	}
	coins := 100
	if strings.HasPrefix(id, "poor") {
		coins = 5
	}
	return &repository.User{ID: id, Coins: coins}, nil
}

type partyPals struct{}

func (partyPals) GetFriendIDs(context.Context, string) ([]string, error) { return []string{"pal"}, nil }

type partyFlag struct{ on atomic.Bool }

func (f *partyFlag) RoomsEnabled(context.Context) bool { return f.on.Load() }

type partyAPI struct {
	t      *testing.T
	router *gin.Engine
	flag   *partyFlag
}

func newPartyAPI(t *testing.T) *partyAPI {
	t.Helper()
	gin.SetMode(gin.TestMode)
	flag := &partyFlag{}
	flag.on.Store(true)
	hub := party.NewHub(party.Deps{Enabled: flag.on.Load})
	svc := service.NewPartyService(service.PartyServiceDeps{
		Hub: hub, Users: partyWallet{}, Friends: partyPals{}, Switch: flag,
	})

	router := gin.New()
	api := router.Group("/api/v1")
	protected := api.Group("/", func(c *gin.Context) {
		id, _, err := partyTokens{}.ParseAccessToken(strings.TrimPrefix(c.GetHeader("Authorization"), "Bearer "))
		if err != nil {
			c.AbortWithStatus(http.StatusUnauthorized)
			return
		}
		c.Set(middleware.ContextKeyUserID, id)
	})
	handler.PartyRoutes(api, protected, handler.NewPartyHandler(svc, partyTokens{}))
	return &partyAPI{t: t, router: router, flag: flag}
}

type partyReply struct {
	status int
	code   string
	data   map[string]any
}

func (a *partyAPI) do(method, path, user, body string) partyReply {
	a.t.Helper()
	req := httptest.NewRequest(method, "/api/v1"+path, strings.NewReader(body))
	req.Header.Set("Content-Type", "application/json")
	if user != "" {
		req.Header.Set("Authorization", "Bearer tok-"+user)
	}
	w := httptest.NewRecorder()
	a.router.ServeHTTP(w, req)
	var out struct {
		Data  map[string]any `json:"data"`
		Error struct {
			Code string `json:"code"`
		} `json:"error"`
	}
	if err := json.Unmarshal(w.Body.Bytes(), &out); err != nil {
		a.t.Fatalf("%s %s: %d %q", method, path, w.Code, w.Body.String())
	}
	return partyReply{status: w.Code, code: out.Error.Code, data: out.Data}
}

func (a *partyAPI) ok(method, path, user, body string) map[string]any {
	a.t.Helper()
	r := a.do(method, path, user, body)
	if r.status != http.StatusOK {
		a.t.Fatalf("%s %s as %s: %d %s", method, path, user, r.status, r.code)
	}
	return r.data
}

func (a *partyAPI) refused(method, path, user, body string, status int, code string) {
	a.t.Helper()
	if r := a.do(method, path, user, body); r.status != status || r.code != code {
		a.t.Fatalf("%s %s as %s %s: %d %q, want %d %q", method, path, user, body, r.status, r.code, status, code)
	}
}

func TestPartyAPIKillSwitch(t *testing.T) {
	a := newPartyAPI(t)
	a.flag.on.Store(false)

	if data := a.ok("GET", "/rooms/config", "", ""); data["enabled"] != false || data["prize_split"] == nil {
		t.Fatalf("config: %v", data)
	}
	for _, c := range [][3]string{
		{"GET", "/rooms", ""},
		{"POST", "/rooms", `{}`},
		{"POST", "/rooms/quick-join", ""},
		{"POST", "/rooms/join", `{"code":"ABCDEF"}`},
		{"POST", "/rooms/x/join", ""},
		{"POST", "/rooms/x/invite", `{"user_ids":["pal"]}`},
		{"GET", "/rooms/mine", ""},
		{"GET", "/ws/party/x?token=tok-a", ""},
	} {
		a.refused(c[0], c[1], "a", c[2], http.StatusForbidden, "rooms_disabled")
	}
}

func TestPartyAPICreateJoinListAndInvite(t *testing.T) {
	a := newPartyAPI(t)

	cfg := a.ok("GET", "/rooms/config", "", "")
	rules := cfg["rules"].(map[string]any)
	if cfg["enabled"] != true || cfg["default_fee"] != float64(20) ||
		rules["reverse"].(map[string]any)["letter"] != "ق" || len(cfg["bot_levels"].([]any)) != 3 {
		t.Fatalf("config: %v", cfg)
	}
	if data := a.ok("GET", "/rooms/mine", "a", ""); data["room"] != nil {
		t.Fatalf("mine: %v", data)
	}

	room := a.ok("POST", "/rooms", "a", `{"mode":"elimination","seats":4,"rules":{"skip":"ب"}}`)
	id, code := room["room_id"].(string), room["code"].(string)
	if len(code) != 6 || room["status"] != "waiting" {
		t.Fatalf("created: %v", room)
	}

	guest := a.ok("GET", "/rooms", "", "")
	listed := guest["rooms"].([]any)
	if len(listed) != 1 || guest["my_room_id"] != nil {
		t.Fatalf("list: %v", guest)
	}
	if first := listed[0].(map[string]any); first["mode"] != "elimination" ||
		first["rules"].(map[string]any)["skip"] != "ب" || len(first["rules"].(map[string]any)) != 1 {
		t.Fatalf("summary: %v", first)
	}
	if own := a.ok("GET", "/rooms", "a", ""); own["my_room_id"] != id {
		t.Fatalf("own list: %v", own)
	}

	for _, joined := range []map[string]any{
		a.ok("POST", "/rooms/join", "b", `{"code":"`+strings.ToLower(code)+`"}`),
		a.ok("POST", "/rooms/"+id+"/join", "c", ""),
		a.ok("POST", "/rooms/"+id+"/join", "c", ""), // again: still in
		a.ok("POST", "/rooms/quick-join", "d", ""),
	} {
		if joined["room_id"] != id {
			t.Fatalf("joined: %v", joined)
		}
	}
	mine := a.ok("GET", "/rooms/mine", "d", "")["room"].(map[string]any)
	if mine["room_id"] != id {
		t.Fatalf("mine: %v", mine)
	}

	// A seated player's room is still answered while rooms are off.
	a.flag.on.Store(false)
	if data := a.ok("GET", "/rooms/mine", "d", ""); data["room"] == nil {
		t.Fatalf("mine while off: %v", data)
	}
	a.flag.on.Store(true)

	other := a.ok("POST", "/rooms", "host", `{"visibility":"private"}`)["room_id"].(string)
	invited := a.ok("POST", "/rooms/"+other+"/invite", "host", `{"user_ids":["pal","stranger"]}`)["invited"].([]any)
	if len(invited) != 1 || invited[0] != "pal" {
		t.Fatalf("invited: %v", invited)
	}
}

func TestPartyAPIErrorCodes(t *testing.T) {
	a := newPartyAPI(t)
	const bad, conflict = http.StatusBadRequest, http.StatusConflict

	for _, body := range []string{`{"seats":9}`, `{"fee":7}`, `{"visibility":"secret"}`, `{"rules":{"skip":"قق"}}`, `{"rules":{"swap":"ب"}}`} {
		a.refused("POST", "/rooms", "a", body, bad, "invalid_room_settings")
	}
	a.refused("POST", "/rooms", "a", `{`, bad, "invalid_body")
	a.refused("POST", "/rooms/join", "a", `{}`, bad, "invalid_body")
	a.refused("POST", "/rooms/x/invite", "a", `{"user_ids":[]}`, bad, "invalid_body")
	a.refused("POST", "/rooms/join", "a", `{"code":"ZZZZZZ"}`, http.StatusNotFound, "room_not_found")
	a.refused("POST", "/rooms/nope/join", "a", "", http.StatusNotFound, "room_not_found")
	a.refused("POST", "/rooms/nope/invite", "a", `{"user_ids":["pal"]}`, http.StatusNotFound, "room_not_found")
	a.refused("POST", "/rooms/quick-join", "a", "", http.StatusNotFound, "no_open_room")
	a.refused("POST", "/rooms/quick-join", "broken", "", http.StatusInternalServerError, "internal_error")

	id := a.ok("POST", "/rooms", "a", `{"seats":3}`)["room_id"].(string)
	a.refused("POST", "/rooms", "a", `{}`, conflict, "already_in_room")
	a.refused("POST", "/rooms", "poor", `{}`, http.StatusPaymentRequired, "insufficient_coins")
	a.refused("POST", "/rooms/"+id+"/join", "poor", "", http.StatusPaymentRequired, "insufficient_coins")
	a.ok("POST", "/rooms", "poor", `{"fee":0}`)

	a.ok("POST", "/rooms/"+id+"/join", "b", "")
	a.refused("POST", "/rooms/"+id+"/invite", "b", `{"user_ids":["pal"]}`, http.StatusForbidden, "not_room_host")
	a.ok("POST", "/rooms/"+id+"/join", "c", "")
	a.refused("POST", "/rooms/"+id+"/join", "d", "", conflict, "room_full")

	// The socket's own checks, which happen before the upgrade.
	socket := "/ws/party/" + id
	a.refused("GET", socket, "", "", http.StatusUnauthorized, "missing_token")
	a.refused("GET", socket+"?token=nonsense", "", "", http.StatusUnauthorized, "invalid_token")
	a.refused("GET", socket+"?token=tok-banned", "", "", http.StatusForbidden, "account_banned")
	a.refused("GET", socket+"?token=tok-d", "", "", http.StatusNotFound, "room_not_found")
}

// Three real sockets through the route: a started room refuses newcomers.
func TestPartyAPIStartedRoom(t *testing.T) {
	a := newPartyAPI(t)
	id := a.ok("POST", "/rooms", "a", `{"fee":0,"seats":4}`)["room_id"].(string)
	a.ok("POST", "/rooms/"+id+"/join", "b", "")
	a.ok("POST", "/rooms/"+id+"/join", "c", "")

	srv := httptest.NewServer(a.router)
	t.Cleanup(srv.Close)
	dial := func(user string) *websocket.Conn {
		url := "ws" + strings.TrimPrefix(srv.URL, "http") + "/api/v1/ws/party/" + id + "?token=tok-" + user
		conn, _, err := websocket.DefaultDialer.Dial(url, nil)
		if err != nil {
			t.Fatalf("dial %s: %v", user, err)
		}
		t.Cleanup(func() { conn.Close() })
		return conn
	}
	host := dial("a")
	dial("b")
	dial("c")

	until := func(match func(map[string]any) bool) {
		t.Helper()
		_ = host.SetReadDeadline(time.Now().Add(3 * time.Second))
		for {
			var m map[string]any
			if err := host.ReadJSON(&m); err != nil {
				t.Fatal(err)
			}
			if match(m) {
				return
			}
		}
	}
	until(func(m map[string]any) bool {
		state, ok := m["state"].(map[string]any)
		if !ok {
			return false
		}
		for _, seat := range state["players"].([]any) {
			if seat.(map[string]any)["connected"] != true {
				return false
			}
		}
		return true
	})
	if err := host.WriteJSON(map[string]any{"type": "start"}); err != nil {
		t.Fatal(err)
	}
	until(func(m map[string]any) bool { return m["type"] == "game_start" })

	a.refused("POST", "/rooms/"+id+"/join", "d", "", http.StatusConflict, "room_started")
	a.refused("POST", "/rooms/"+id+"/invite", "a", `{"user_ids":["pal"]}`, http.StatusConflict, "room_started")
}

func TestPartyAPIAdminSwitch(t *testing.T) {
	gin.SetMode(gin.TestMode)
	audit := testutil.NewFakeAdminStore()
	settings := service.NewSettingsService(&partyRows{rows: map[string]*repository.Setting{}},
		service.NewAuditService(audit), func() bool { return true })
	h := handler.NewAdminSettingsHandler(settings)
	router := gin.New()
	router.Use(func(c *gin.Context) { // as a panel session would
		c.Set(middleware.ContextKeyAdminActor, service.AuditActor{Name: "owner1"})
	})
	router.GET("/settings/rooms", h.Rooms)
	router.PUT("/settings/rooms", h.SetRooms)

	call := func(method, body string) (int, string) {
		w := httptest.NewRecorder()
		req := httptest.NewRequest(method, "/settings/rooms", strings.NewReader(body))
		req.Header.Set("Content-Type", "application/json")
		router.ServeHTTP(w, req)
		return w.Code, w.Body.String()
	}
	if status, body := call("GET", ""); status != 200 || !strings.Contains(body, `"enabled":false`) {
		t.Fatalf("default: %d %s", status, body)
	}
	if status, body := call("PUT", `{"reason":"آزمایش"}`); status != 400 || !strings.Contains(body, "validation_error") {
		t.Fatalf("no value: %d %s", status, body)
	}
	if status, body := call("PUT", `{"enabled":true}`); status != 400 || !strings.Contains(body, "reason_required") {
		t.Fatalf("no reason: %d %s", status, body)
	}
	if status, body := call("PUT", `{"enabled":true,"reason":"آزمایش"}`); status != 200 || !strings.Contains(body, `"enabled":true`) {
		t.Fatalf("on: %d %s", status, body)
	}
	// Only the change that went through is in the audit log, with its author.
	if len(audit.Audits) != 1 || audit.Audits[0].Action != "settings.rooms" || audit.Audits[0].Actor != "owner1" {
		t.Fatalf("audit: %+v", audit.Audits)
	}
}

type partyRows struct{ rows map[string]*repository.Setting }

func (m *partyRows) Get(_ context.Context, key string) (*repository.Setting, error) {
	return m.rows[key], nil
}

func (m *partyRows) Set(_ context.Context, key, value, by string) error {
	m.rows[key] = &repository.Setting{Value: value, UpdatedAt: time.Now(), UpdatedBy: by}
	return nil
}
