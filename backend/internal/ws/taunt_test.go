package ws

import (
	"context"
	"errors"
	"strings"
	"sync"
	"testing"

	"wordchain/backend/internal/config"
	"wordchain/backend/internal/repository"
)

type fakePerks map[string]repository.Perks

func (f fakePerks) GetPerks(_ context.Context, ids []string) (map[string]repository.Perks, error) {
	out := map[string]repository.Perks{}
	for _, id := range ids {
		if p, ok := f[id]; ok {
			out[id] = p
		}
	}
	return out, nil
}

// fakeTaunts is a fixed taunt catalogue standing in for service.CatalogService.
type fakeTaunts map[string]string

func (f fakeTaunts) TauntText(_ context.Context, id string) (string, bool) {
	text, ok := f[id]
	return text, ok
}

var testTaunts = fakeTaunts{"hurry_up": "زود باش!", "good_game": "بازی خوبی بود"}

func startedTauntRoom(t *testing.T, perks fakePerks) (*Room, *Client, *Client) {
	t.Helper()
	hub := NewHub(RoomDeps{Perks: perks, Taunts: testTaunts})
	room := hub.GetOrCreateRoom("taunt-room", "classic")
	c1, c2 := newTestClient(room, "p1"), newTestClient(room, "p2")
	if err := room.Join(c1); err != nil {
		t.Fatal(err)
	}
	if err := room.Join(c2); err != nil {
		t.Fatal(err)
	}
	drainAll(c1)
	drainAll(c2)
	return room, c1, c2
}

func findType(msgs []outMsg, typ string) *outMsg {
	for i := range msgs {
		if msgs[i].Type == typ {
			return &msgs[i]
		}
	}
	return nil
}

func TestTauntPremiumBroadcastsToBoth(t *testing.T) {
	room, c1, c2 := startedTauntRoom(t, fakePerks{"p1": {Premium: true}})
	room.handleMessage(c1, []byte(`{"type":"send_taunt","taunt":"hurry_up"}`))

	for _, c := range []*Client{c1, c2} {
		m := findType(drainAll(c), "taunt")
		if m == nil || m.Taunt != "hurry_up" || m.PlayerID != "p1" || m.Text != "زود باش!" {
			t.Fatalf("expected taunt hurry_up (with its text) from p1, got %+v", m)
		}
	}
}

// Preset taunts are free for everyone; only typed messages need a subscription.
func TestTauntFreePlayerDelivered(t *testing.T) {
	room, c1, c2 := startedTauntRoom(t, fakePerks{"p1": {Premium: true}})
	room.handleMessage(c2, []byte(`{"type":"send_taunt","taunt":"hurry_up"}`))

	if m := findType(drainAll(c2), "taunt_rejected"); m != nil {
		t.Fatalf("a free player's taunt must not be rejected, got %+v", m)
	}
	if m := findType(drainAll(c1), "taunt"); m == nil || m.PlayerID != "p2" || m.Taunt != "hurry_up" {
		t.Fatalf("opponent should get the free player's taunt, got %+v", m)
	}
}

func TestTauntUnknownIDIgnored(t *testing.T) {
	room, c1, c2 := startedTauntRoom(t, fakePerks{"p1": {Premium: true}})
	room.handleMessage(c1, []byte(`{"type":"send_taunt","taunt":"free text insult"}`))

	if findType(drainAll(c2), "taunt") != nil || findType(drainAll(c1), "taunt_rejected") != nil {
		t.Fatal("unknown taunt IDs must be dropped silently")
	}
}

func TestTauntCooldownAndMatchCap(t *testing.T) {
	room, c1, _ := startedTauntRoom(t, fakePerks{"p1": {Premium: true}})
	room.handleMessage(c1, []byte(`{"type":"send_taunt","taunt":"hurry_up"}`))
	room.handleMessage(c1, []byte(`{"type":"send_taunt","taunt":"hurry_up"}`))

	msgs := drainAll(c1)
	if findType(msgs, "taunt") == nil {
		t.Fatal("first taunt should be delivered")
	}
	if m := findType(msgs, "taunt_rejected"); m == nil || m.Reason != "rate_limited" {
		t.Fatalf("second immediate taunt should be rate_limited, got %+v", m)
	}

	// The per-match cap applies even once the cooldown has elapsed.
	room.mu.Lock()
	room.tauntCount["p1"] = config.TauntMaxPerMatch
	delete(room.tauntLast, "p1")
	room.mu.Unlock()
	room.handleMessage(c1, []byte(`{"type":"send_taunt","taunt":"good_game"}`))
	if m := findType(drainAll(c1), "taunt_rejected"); m == nil || m.Reason != "rate_limited" {
		t.Fatalf("taunt over the match cap should be rate_limited, got %+v", m)
	}
}

func TestGameStartCarriesPremiumAndAvatars(t *testing.T) {
	hub := NewHub(RoomDeps{Perks: fakePerks{"p1": {Premium: true, AvatarID: "lion"}}})
	room := hub.GetOrCreateRoom("perk-room", "classic")
	c1, c2 := newTestClient(room, "p1"), newTestClient(room, "p2")
	_ = room.Join(c1)
	_ = room.Join(c2)

	gs := findType(drainAll(c2), "game_start")
	if gs == nil || gs.State == nil {
		t.Fatal("no game_start")
	}
	if len(gs.State.Premium) != 1 || gs.State.Premium[0] != "p1" {
		t.Errorf("premium: want [p1], got %v", gs.State.Premium)
	}
	if gs.State.Avatars["p1"] != "lion" || len(gs.State.Avatars) != 1 {
		t.Errorf("avatars: want {p1:lion}, got %v", gs.State.Avatars)
	}
}

// fakeRecorder collects what the room stores for the admin panel.
type fakeRecorder struct {
	mu   sync.Mutex
	rows []recordedMsg
}

type recordedMsg struct{ matchID, sender, kind, tauntID, text string }

func (f *fakeRecorder) RecordPlayerMessage(_ context.Context, matchID, sender, kind, tauntID, text string) error {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.rows = append(f.rows, recordedMsg{matchID, sender, kind, tauntID, text})
	return nil
}

func (f *fakeRecorder) all() []recordedMsg {
	f.mu.Lock()
	defer f.mu.Unlock()
	return append([]recordedMsg(nil), f.rows...)
}

func startedMessageRoom(t *testing.T, perks fakePerks, rec *fakeRecorder) (*Room, *Client, *Client) {
	t.Helper()
	hub := NewHub(RoomDeps{Perks: perks, Taunts: testTaunts, Messages: rec})
	room := hub.GetOrCreateRoom("msg-room", "classic")
	c1, c2 := newTestClient(room, "p1"), newTestClient(room, "p2")
	if err := room.Join(c1); err != nil {
		t.Fatal(err)
	}
	if err := room.Join(c2); err != nil {
		t.Fatal(err)
	}
	drainAll(c1)
	drainAll(c2)
	return room, c1, c2
}

func TestCustomMessagePremiumBroadcastsAndIsStored(t *testing.T) {
	rec := &fakeRecorder{}
	room, c1, c2 := startedMessageRoom(t, fakePerks{"p1": {Premium: true}}, rec)
	room.handleMessage(c1, []byte(`{"type":"send_message","text":"  سلام   رفیق  "}`))

	for _, c := range []*Client{c1, c2} {
		m := findType(drainAll(c), "taunt")
		if m == nil || !m.Custom || m.Taunt != config.CustomTauntID || m.Text != "سلام رفیق" || m.PlayerID != "p1" {
			t.Fatalf("expected custom message from p1, got %+v", m)
		}
	}
	rows := rec.all()
	if len(rows) != 1 || rows[0] != (recordedMsg{"msg-room", "p1", "custom", "", "سلام رفیق"}) {
		t.Fatalf("stored = %+v", rows)
	}
}

func TestPresetTauntIsStoredToo(t *testing.T) {
	rec := &fakeRecorder{}
	room, c1, _ := startedMessageRoom(t, fakePerks{"p1": {Premium: true}}, rec)
	room.handleMessage(c1, []byte(`{"type":"send_taunt","taunt":"hurry_up"}`))
	rows := rec.all()
	if len(rows) != 1 || rows[0] != (recordedMsg{"msg-room", "p1", "preset", "hurry_up", "زود باش!"}) {
		t.Fatalf("stored = %+v", rows)
	}
}

func TestCustomMessageFreePlayerRejectedAndNotStored(t *testing.T) {
	rec := &fakeRecorder{}
	room, c1, c2 := startedMessageRoom(t, fakePerks{"p1": {Premium: true}}, rec)
	room.handleMessage(c2, []byte(`{"type":"send_message","text":"سلام"}`))

	if m := findType(drainAll(c2), "taunt_rejected"); m == nil || m.Reason != "premium_required" {
		t.Fatalf("expected premium_required, got %+v", m)
	}
	if findType(drainAll(c1), "taunt") != nil || len(rec.all()) != 0 {
		t.Fatal("a rejected message must neither reach the opponent nor be stored")
	}
}

func TestCustomMessageInvalidTextDropped(t *testing.T) {
	rec := &fakeRecorder{}
	room, c1, c2 := startedMessageRoom(t, fakePerks{"p1": {Premium: true}}, rec)
	long := strings.Repeat("آ", config.CustomMessageMaxRunes+1)
	for _, text := range []string{"", "   ", "​‮", long} {
		room.handleMessage(c1, []byte(`{"type":"send_message","text":"`+text+`"}`))
	}
	if findType(drainAll(c2), "taunt") != nil || len(rec.all()) != 0 {
		t.Fatal("empty or over-long text must be dropped")
	}
}

func TestCustomMessageSharesTheTauntLimits(t *testing.T) {
	rec := &fakeRecorder{}
	room, c1, _ := startedMessageRoom(t, fakePerks{"p1": {Premium: true}}, rec)
	room.handleMessage(c1, []byte(`{"type":"send_taunt","taunt":"hurry_up"}`))
	room.handleMessage(c1, []byte(`{"type":"send_message","text":"سلام"}`))
	if m := findType(drainAll(c1), "taunt_rejected"); m == nil || m.Reason != "rate_limited" {
		t.Fatalf("custom right after a taunt should be rate_limited, got %+v", m)
	}
	if len(rec.all()) != 1 {
		t.Fatalf("only the delivered message is stored, got %+v", rec.all())
	}
}

func TestCleanCustomMessage(t *testing.T) {
	cases := []struct {
		in, want string
		err      error
	}{
		{"سلام", "سلام", nil},
		{"  می‌رم\n\tبعد  ", "می‌رم بعد", nil}, // ZWNJ kept, whitespace collapsed
		{"a‮b​c", "abc", nil},         // bidi override + zero-width space dropped
		{"\x00\x07", "", ErrEmptyMessage},
		{"   ", "", ErrEmptyMessage},
		{strings.Repeat("ب", config.CustomMessageMaxRunes), strings.Repeat("ب", config.CustomMessageMaxRunes), nil},
		{strings.Repeat("ب", config.CustomMessageMaxRunes+1), "", ErrMessageTooLong},
	}
	for _, c := range cases {
		got, err := CleanCustomMessage(c.in)
		if got != c.want || !errors.Is(err, c.err) {
			t.Errorf("CleanCustomMessage(%q) = %q, %v; want %q, %v", c.in, got, err, c.want, c.err)
		}
	}
}
