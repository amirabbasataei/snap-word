package service_test

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"wordchain/backend/internal/config"
	"wordchain/backend/internal/service"
)

type eitaaMessage struct {
	Token  string `json:"token"`
	ChatID int64  `json:"chat_id"`
	Text   string `json:"text"`
}

// eitaaMessageServer answers with each of answers in turn, then goes on with the last.
func eitaaMessageServer(t *testing.T, answers ...string) (string, chan eitaaMessage) {
	t.Helper()
	got := make(chan eitaaMessage, 10)
	n := 0
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		var m eitaaMessage
		if err := json.NewDecoder(r.Body).Decode(&m); err != nil || r.Method != http.MethodPost {
			t.Errorf("request: %s %v", r.Method, err)
		}
		w.Write([]byte(answers[min(n, len(answers)-1)])) // one request at a time
		n++
		got <- m
	}))
	t.Cleanup(srv.Close)
	return srv.URL, got
}

func expectMessages(t *testing.T, got chan eitaaMessage, want int) (last eitaaMessage) {
	t.Helper()
	for i := range want {
		select {
		case last = <-got:
		case <-time.After(5 * time.Second):
			t.Fatalf("message %d never came", i+1)
		}
	}
	select {
	case m := <-got:
		t.Fatalf("one message too many: %+v", m)
	case <-time.After(150 * time.Millisecond):
	}
	return last
}

func TestEitaaWelcome_OnceForANewPlayer(t *testing.T) {
	h := newOTPHarness(t, false)
	auth := newEitaaAuth(h)
	url, got := eitaaMessageServer(t, `{"ok":true,"result":"success"}`)
	auth.UseEitaaMessages(url)

	// The request ends before the message is sent: that must not stop it.
	ctx, cancel := context.WithCancel(context.Background())
	const id = int64(1)<<51 + 7
	if _, _, err := auth.SignInWithEitaa(ctx, eitaaLogin(id, time.Now())); err != nil {
		t.Fatal(err)
	}
	cancel()
	if _, _, err := auth.SignInWithEitaa(context.Background(), eitaaLogin(id, time.Now())); err != nil {
		t.Fatal(err)
	}
	m := expectMessages(t, got, 1)
	if m.Token != eitaaDocToken || m.ChatID != id || !strings.Contains(m.Text, "۵۰ سکه") {
		t.Fatalf("message = %+v", m)
	}
}

func TestEitaaWelcome_Tries(t *testing.T) {
	const ok, refused, broken = `{"ok":true}`, `{"ok":false,"error_code":403,"description":"Forbidden"}`, `<html>`
	for name, tc := range map[string]struct {
		answers []string
		want    int
	}{
		"broken answer, then delivered": {[]string{broken, ok}, 2},
		"gives up in the end":           {[]string{broken}, 3},
		"a refusal is final":            {[]string{refused}, 1},
	} {
		t.Run(name, func(t *testing.T) {
			h := newOTPHarness(t, false)
			auth := newEitaaAuth(h)
			url, got := eitaaMessageServer(t, tc.answers...)
			auth.UseEitaaMessages(url)
			if _, _, err := auth.SignInWithEitaa(context.Background(), eitaaLogin(5, time.Now())); err != nil {
				t.Fatalf("the sign-in must not depend on the message: %v", err)
			}
			expectMessages(t, got, tc.want)
		})
	}
}

func TestEitaaMessages_OnlyInProdWithAToken(t *testing.T) {
	for _, tc := range []struct {
		env, token string
		want       bool
	}{{"prod", "t", true}, {"prod", "", false}, {"dev", "t", false}} {
		auth := service.NewAuthService(nil, nil, nil, &config.Config{Env: tc.env, EitaaAppToken: tc.token}).WithEitaaMessages()
		if auth.SendsEitaaMessages() != tc.want {
			t.Errorf("%+v", tc)
		}
	}
}

// Eitaa has refused with no code and no description: the log needs its words,
// without our token.
func TestEitaaMessage_RefusalWithoutAReason(t *testing.T) {
	url, _ := eitaaMessageServer(t, `{"ok":false,"result":"no permission","token":"SECRET"}`)
	m := service.NewEitaaMessenger("SECRET")
	m.SetURL(url)
	var refused *service.EitaaRefusedError
	err := m.Send(context.Background(), 5, "سلام")
	if !errors.As(err, &refused) || !strings.Contains(err.Error(), "no permission") || strings.Contains(err.Error(), "SECRET") {
		t.Fatalf("err = %v", err)
	}
}
