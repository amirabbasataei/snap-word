package service_test

import (
	"context"
	"crypto/hmac"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"fmt"
	"net/url"
	"sort"
	"strings"
	"sync"
	"testing"
	"time"

	"wordchain/backend/internal/config"
	"wordchain/backend/internal/service"
)

// The worked example of Eitaa's own documentation (a public sample token).
const (
	eitaaDocToken = "5768337691:AAGDAe6rjxu1cUgxK4BizYi--Utc3J9v5AU"
	eitaaDocData  = "auth_date=1709144340&device_id=5d41402abc4b2a76b9719d911017c592&chat_instance=-3788475317572404878&chat_type=private&user=%7B%22id%22%3A279058397%2C%22first_name%22%3A%22%D9%85%D9%87%D8%AF%DB%8C%22%2C%22last_name%22%3A%22%D9%87%D8%A7%D8%B4%D9%85%DB%8C%22%2C%22language_code%22%3A%22fa%22%2C%22allows_write_to_pm%22%3Atrue%7D&hash=c3bb1efcada7b75eec382110554ab07e57622e982a72cac38ba3e64f51d40bb9"
)

var eitaaDocTime = time.Unix(1709144340, 0)

// signEitaa builds init data the way Eitaa does.
func signEitaa(token string, fields map[string]string) string {
	mac := func(key []byte, msg string) []byte {
		m := hmac.New(sha256.New, key)
		m.Write([]byte(msg))
		return m.Sum(nil)
	}
	q := url.Values{}
	var lines []string
	for k, v := range fields {
		q.Set(k, v)
		lines = append(lines, k+"="+v)
	}
	sort.Strings(lines)
	q.Set("hash", hex.EncodeToString(mac(mac([]byte("WebAppData"), token), strings.Join(lines, "\n"))))
	return q.Encode()
}

func eitaaLogin(id int64, at time.Time) string {
	return signEitaa(eitaaDocToken, map[string]string{
		"auth_date": fmt.Sprint(at.Unix()),
		"user":      fmt.Sprintf(`{"id":%d,"first_name":"سارا + علی"}`, id),
	})
}

func TestVerifyEitaaInitData_DocumentedExample(t *testing.T) {
	u, err := service.VerifyEitaaInitData(eitaaDocData, eitaaDocToken, eitaaDocTime.Add(time.Minute))
	if err != nil || u.ID != 279058397 {
		t.Fatalf("got %+v, %v", u, err)
	}
}

func TestVerifyEitaaInitData_Rejects(t *testing.T) {
	now := eitaaDocTime
	signed := func(f map[string]string) string { return signEitaa(eitaaDocToken, f) }
	date := fmt.Sprint(now.Unix())
	cases := map[string]struct {
		data, token string
		now         time.Time
		want        error
	}{
		"no token on the server": {eitaaDocData, "", now, service.ErrEitaaUnavailable},
		"another app's token":    {eitaaDocData, "1:other", now, service.ErrInvalidEitaaData},
		"another user's id":      {strings.Replace(eitaaDocData, "279058397", "279058398", 1), eitaaDocToken, now, service.ErrInvalidEitaaData},
		"newer date":             {strings.Replace(eitaaDocData, "1709144340", "1809144340", 1), eitaaDocToken, now, service.ErrInvalidEitaaData},
		"added field":            {eitaaDocData + "&x=1", eitaaDocToken, now, service.ErrInvalidEitaaData},
		"repeated field":         {eitaaDocData + "&user=%7B%22id%22%3A1%7D", eitaaDocToken, now, service.ErrInvalidEitaaData},
		"no hash":                {strings.Split(eitaaDocData, "&hash=")[0], eitaaDocToken, now, service.ErrInvalidEitaaData},
		"empty":                  {"", eitaaDocToken, now, service.ErrInvalidEitaaData},
		"not a query string":     {"%zz", eitaaDocToken, now, service.ErrInvalidEitaaData},
		"too old":                {eitaaDocData, eitaaDocToken, now.Add(config.EitaaInitDataMaxAge + time.Second), service.ErrEitaaDataExpired},
		"signed, no date":        {signed(map[string]string{"user": `{"id":5}`}), eitaaDocToken, now, service.ErrInvalidEitaaData},
		"signed, no user":        {signed(map[string]string{"auth_date": date}), eitaaDocToken, now, service.ErrInvalidEitaaData},
		"signed, user without id": {signed(map[string]string{"auth_date": date, "user": `{}`}), eitaaDocToken, now,
			service.ErrInvalidEitaaData},
	}
	for name, c := range cases {
		if _, err := service.VerifyEitaaInitData(c.data, c.token, c.now); !errors.Is(err, c.want) {
			t.Errorf("%s: got %v, want %v", name, err, c.want)
		}
	}
}

func newEitaaAuth(h *otpHarness) *service.AuthService {
	cfg := &config.Config{
		JWTSecret: "test-secret-at-least-32-chars-long", JWTAccessTTL: 15 * time.Minute, JWTRefreshTTL: 720 * time.Hour,
		EitaaAppToken: eitaaDocToken,
	}
	return service.NewAuthService(h.users, service.NewKavenegarClient(cfg), nil, cfg)
}

func TestSignInWithEitaa_CreatesOnceThenReturns(t *testing.T) {
	h := newOTPHarness(t, false)
	auth := newEitaaAuth(h)
	ctx := context.Background()
	const id = int64(1)<<51 + 7 // wider than 32 bits

	pair, res, err := auth.SignInWithEitaa(ctx, eitaaLogin(id, time.Now()))
	if err != nil {
		t.Fatal(err)
	}
	if !res.IsNewUser || res.Coins != config.CoinWelcome || res.GiftCoins != config.CoinWelcome || pair.HasPhone {
		t.Fatalf("pair=%+v res=%+v", pair, res)
	}
	u, err := h.users.GetUserByID(ctx, pair.UserID)
	if err != nil || u.SignedUpAt == nil || u.Phone != "" || u.Username != pair.Username || len(u.ReferralCode) != 6 || u.Coins != config.CoinWelcome {
		t.Fatalf("user = %+v, %v", u, err)
	}
	if got, _, err := auth.ParseAccessToken(pair.AccessToken); err != nil || got != u.ID {
		t.Fatalf("access token: %q %v", got, err)
	}
	// Eitaa forbids asking for a phone number, so nothing may suggest it.
	var reminders int
	if err := h.db.QueryRow(`SELECT count(*) FROM inbox_messages WHERE user_id = $1 AND campaign_id = $2`,
		u.ID, config.PhoneReminderCampaignID).Scan(&reminders); err != nil || reminders != 0 {
		t.Fatalf("phone reminders = %d, %v", reminders, err)
	}

	// A rename survives, and nothing is paid twice.
	if _, err := auth.UpdateUsername(ctx, u.ID, "sara_eitaa"); err != nil {
		t.Fatal(err)
	}
	again, res2, err := auth.SignInWithEitaa(ctx, eitaaLogin(id, time.Now()))
	if err != nil {
		t.Fatal(err)
	}
	if again.UserID != u.ID || again.Username != "sara_eitaa" || res2.IsNewUser || res2.GiftCoins != 0 || res2.Coins != config.CoinWelcome {
		t.Fatalf("second sign-in: %+v %+v", again, res2)
	}

	other, _, err := auth.SignInWithEitaa(ctx, eitaaLogin(id+1, time.Now()))
	if err != nil || other.UserID == u.ID {
		t.Fatalf("another Eitaa user: %+v %v", other, err)
	}
}

func TestSignInWithEitaa_ParallelFirstOpens(t *testing.T) {
	h := newOTPHarness(t, false)
	auth := newEitaaAuth(h)
	const n = 8
	var wg sync.WaitGroup
	ids, errs := make([]string, n), make([]error, n)
	for i := range n {
		wg.Add(1)
		go func() {
			defer wg.Done()
			pair, _, err := auth.SignInWithEitaa(context.Background(), eitaaLogin(42, time.Now()))
			if errs[i] = err; err == nil {
				ids[i] = pair.UserID
			}
		}()
	}
	wg.Wait()
	for i := range n {
		if errs[i] != nil || ids[i] != ids[0] {
			t.Fatalf("request %d: %q %v (first %q)", i, ids[i], errs[i], ids[0])
		}
	}
	u, err := h.users.GetUserByID(context.Background(), ids[0])
	if err != nil || u.Coins != config.CoinWelcome {
		t.Fatalf("coins = %+v, %v", u, err)
	}
}

func TestSignInWithEitaa_Banned(t *testing.T) {
	h := newOTPHarness(t, false)
	auth := newEitaaAuth(h)
	ctx := context.Background()
	pair, _, err := auth.SignInWithEitaa(ctx, eitaaLogin(9, time.Now()))
	if err != nil {
		t.Fatal(err)
	}
	if _, err := h.db.Exec(`UPDATE users SET banned_at = now() WHERE id = $1`, pair.UserID); err != nil {
		t.Fatal(err)
	}
	if _, _, err := auth.SignInWithEitaa(ctx, eitaaLogin(9, time.Now())); !errors.Is(err, service.ErrAccountBanned) {
		t.Fatalf("got %v, want ErrAccountBanned", err)
	}
}
