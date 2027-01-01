package handler_test

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/gin-gonic/gin"

	"wordchain/backend/internal/config"
	"wordchain/backend/internal/handler"
	"wordchain/backend/internal/repository"
	"wordchain/backend/internal/service"
	"wordchain/backend/internal/testutil"
)

// The admin panel tells players apart by where their account was made.
func TestSignupSourceComesFromTheClient(t *testing.T) {
	db := testutil.NewPostgres(t)
	cfg := &config.Config{
		JWTSecret: "test-secret-at-least-32-chars-long", JWTAccessTTL: 15 * time.Minute, JWTRefreshTTL: time.Hour,
		OTPCodeTTL: 2 * time.Minute, OTPResendCooldown: time.Minute,
	}
	// No SMS key: 1111 is accepted.
	h := handler.NewAuthHandler(service.NewAuthService(repository.NewUserRepository(db), service.NewKavenegarClient(cfg), nil, cfg), cfg)
	r := gin.New()
	r.POST("/username-account", h.CreateUsernameAccount)
	r.POST("/send-otp", h.SendOTP)
	r.POST("/verify-otp", h.VerifyOTP)

	const app, browser = "Dart/3.12 (dart:io)", "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15"
	post := func(path, agent, token, body string) (accessToken string) {
		t.Helper()
		req := httptest.NewRequest(http.MethodPost, path, strings.NewReader(body))
		req.Header.Set("User-Agent", agent)
		if token != "" {
			req.Header.Set("Authorization", "Bearer "+token)
		}
		w := httptest.NewRecorder()
		r.ServeHTTP(w, req)
		if w.Code != http.StatusOK {
			t.Fatalf("%s: %d %s", path, w.Code, w.Body)
		}
		var out struct {
			Data struct {
				AccessToken string `json:"access_token"`
			} `json:"data"`
		}
		if err := json.Unmarshal(w.Body.Bytes(), &out); err != nil {
			t.Fatal(err)
		}
		return out.Data.AccessToken
	}
	expect := func(where, value, want string) {
		t.Helper()
		var got string
		if err := db.QueryRow(`SELECT COALESCE(signup_source, '') FROM users WHERE `+where+` = $1`, value).Scan(&got); err != nil {
			t.Fatal(err)
		}
		if got != want {
			t.Errorf("%s: %q, want %q", value, got, want)
		}
	}
	verify := func(agent, token, phone string) {
		t.Helper()
		post("/send-otp", agent, "", `{"phone":"`+phone+`"}`)
		post("/verify-otp", agent, token, `{"phone":"`+phone+`","code":"1111"}`)
	}

	var token string
	for name, c := range map[string]struct{ agent, want string }{
		"app_user": {app, "android"}, "web_user": {browser, "web"}, "odd_user": {"curl/8.5", ""},
	} {
		access := post("/username-account", c.agent, "", `{"username":"`+name+`"}`)
		expect("username", name, c.want)
		if name == "odd_user" {
			token = access
		}
	}
	verify(app, "", "09120000001")
	expect("phone", "09120000001", "android")
	verify(browser, "", "09120000002")
	expect("phone", "09120000002", "web")

	// Signing in later from somewhere else changes nothing…
	if _, err := db.Exec(`UPDATE users SET otp_sent_at = NULL`); err != nil {
		t.Fatal(err)
	}
	verify(browser, "", "09120000001")
	expect("phone", "09120000001", "android")
	// …nor does adding a number to an account made elsewhere.
	verify(browser, token, "09120000003")
	expect("username", "odd_user", "")
	expect("phone", "09120000003", "")
}
