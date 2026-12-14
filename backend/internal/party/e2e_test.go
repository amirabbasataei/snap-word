package party_test

// A manual end-to-end check against a running server (ROOMS_PLAN.md § 4 P2):
//
//	PARTY_E2E_URL=http://localhost:8080 go test ./internal/party/ -run PartyE2E -v -count=1
//
// With rooms switched off it checks that they refuse; switched on, three new
// accounts play a race with real words and their coins are checked. It creates
// accounts, so never point it at production. Skipped when the variable is unset.

import (
	"bytes"
	"encoding/json"
	"fmt"
	"net/http"
	"os"
	"strings"
	"testing"
	"time"

	"github.com/gorilla/websocket"

	"wordchain/backend/internal/engine"
)

type e2eAccount struct {
	id, token string
	coins     int
}

func e2eCall(t *testing.T, base, method, path, token string, body any) (int, map[string]any) {
	t.Helper()
	var payload bytes.Buffer
	if body != nil {
		if err := json.NewEncoder(&payload).Encode(body); err != nil {
			t.Fatal(err)
		}
	}
	req, err := http.NewRequest(method, base+"/api/v1"+path, &payload)
	if err != nil {
		t.Fatal(err)
	}
	req.Header.Set("Content-Type", "application/json")
	if token != "" {
		req.Header.Set("Authorization", "Bearer "+token)
	}
	res, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatalf("%s %s: %v", method, path, err)
	}
	defer res.Body.Close()
	var out map[string]any
	if err := json.NewDecoder(res.Body).Decode(&out); err != nil {
		t.Fatalf("%s %s: %d, %v", method, path, res.StatusCode, err)
	}
	return res.StatusCode, out
}

// e2eData expects success and returns the data object.
func e2eData(t *testing.T, base, method, path, token string, body any) map[string]any {
	t.Helper()
	status, out := e2eCall(t, base, method, path, token, body)
	if status != http.StatusOK {
		t.Fatalf("%s %s: %d %v", method, path, status, out)
	}
	data, ok := out["data"].(map[string]any)
	if !ok {
		t.Fatalf("%s %s: no data: %v", method, path, out)
	}
	return data
}

func e2eNewAccount(t *testing.T, base string, n int) e2eAccount {
	t.Helper()
	name := fmt.Sprintf("e2e_%d_%d", time.Now().Unix()%1_000_000_000, n)
	d := e2eData(t, base, "POST", "/auth/username-account", "", map[string]any{"username": name})
	return e2eAccount{id: d["user_id"].(string), token: d["access_token"].(string), coins: int(d["coins"].(float64))}
}

// e2eRead reads id's messages up to the next one of that type.
func e2eRead(t *testing.T, conn *websocket.Conn, typ string) map[string]any {
	t.Helper()
	_ = conn.SetReadDeadline(time.Now().Add(20 * time.Second))
	for {
		var m map[string]any
		if err := conn.ReadJSON(&m); err != nil {
			t.Fatalf("waiting for %s: %v", typ, err)
		}
		if m["type"] == "error" || m["type"] == "word_rejected" {
			t.Fatalf("waiting for %s: %v", typ, m)
		}
		if m["type"] == typ {
			return m
		}
	}
}

func TestPartyE2E(t *testing.T) {
	base := strings.TrimRight(os.Getenv("PARTY_E2E_URL"), "/")
	if base == "" {
		t.Skip("PARTY_E2E_URL not set")
	}

	if e2eData(t, base, "GET", "/rooms/config", "", nil)["enabled"] != true {
		a := e2eNewAccount(t, base, 0)
		for _, route := range [][2]string{
			{"GET", "/rooms"}, {"POST", "/rooms"}, {"POST", "/rooms/quick-join"}, {"GET", "/rooms/mine"},
		} {
			status, out := e2eCall(t, base, route[0], route[1], a.token, map[string]any{})
			code, _ := out["error"].(map[string]any)
			if status != http.StatusForbidden || code["code"] != "rooms_disabled" {
				t.Fatalf("%s %s with rooms off: %d %v", route[0], route[1], status, out)
			}
		}
		t.Log("rooms are OFF: they refuse. Switch them on and run again for a game.")
		return
	}

	players := []e2eAccount{e2eNewAccount(t, base, 1), e2eNewAccount(t, base, 2), e2eNewAccount(t, base, 3)}
	room := e2eData(t, base, "POST", "/rooms", players[0].token, map[string]any{
		"mode": "race", "visibility": "private", "fee": 20, "target": 40, "rules": map[string]any{},
	})
	roomID := room["room_id"].(string)
	for _, p := range players[1:] {
		e2eData(t, base, "POST", "/rooms/join", p.token, map[string]any{"code": room["code"]})
	}

	conns := map[string]*websocket.Conn{}
	wsBase := "ws" + strings.TrimPrefix(base, "http")
	for _, p := range players {
		conn, _, err := websocket.DefaultDialer.Dial(wsBase+"/api/v1/ws/party/"+roomID+"?token="+p.token, nil)
		if err != nil {
			t.Fatalf("dial: %v", err)
		}
		defer conn.Close()
		conns[p.id] = conn
	}
	host := conns[players[0].id]
	for ready := false; !ready; {
		state := e2eRead(t, host, "room_state")["state"].(map[string]any)
		ready = true
		for _, seat := range state["players"].([]any) {
			ready = ready && seat.(map[string]any)["connected"] == true
		}
	}
	// The others' queues are drained so the server never drops them.
	for _, p := range players[1:] {
		go func(c *websocket.Conn) {
			for {
				if _, _, err := c.ReadMessage(); err != nil {
					return
				}
			}
		}(conns[p.id])
	}

	if err := host.WriteJSON(map[string]any{"type": "start"}); err != nil {
		t.Fatal(err)
	}
	e2eRead(t, host, "game_start")

	used := map[string]bool{}
	letter := 'ا' // the first word may start with anything
	var over map[string]any
	for turns := 0; over == nil; turns++ {
		if turns > 60 {
			t.Fatal("the game did not end")
		}
		current := e2eRead(t, host, "turn")["player_id"].(string)
		word := engine.SuggestWord(letter, used)
		if word == "" {
			t.Fatalf("no word starts with %c", letter)
		}
		used[word], letter = true, engine.LastLetter(word)
		if err := conns[current].WriteJSON(map[string]any{"type": "submit_word", "word": word}); err != nil {
			t.Fatal(err)
		}
		accepted := e2eRead(t, host, "word_accepted")
		t.Logf("%s (%v left)", word, accepted["count"])
		if count, _ := accepted["count"].(float64); count == 0 {
			over = e2eRead(t, host, "game_over")
		}
	}

	prizes := map[string]int{}
	total := 0
	for _, raw := range over["places"].([]any) {
		place := raw.(map[string]any)
		prize := int(place["payout"].(float64))
		prizes[place["player_id"].(string)] = prize
		total += prize
	}
	if total != 60 {
		t.Fatalf("paid %d of a pot of 60: %v", total, over["places"])
	}
	for i, p := range players {
		got := int(e2eData(t, base, "GET", "/rewards", p.token, nil)["coins"].(float64))
		want := p.coins - 20 + prizes[p.id]
		t.Logf("player %d: %d coins before, %d after", i+1, p.coins, got)
		if got != want {
			t.Fatalf("player %d has %d coins, want %d", i+1, got, want)
		}
	}
}
