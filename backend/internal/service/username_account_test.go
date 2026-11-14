package service_test

import (
	"context"
	"errors"
	"testing"
	"time"

	"wordchain/backend/internal/config"
	"wordchain/backend/internal/service"
)

func TestCreateUsernameAccount_NoPhone(t *testing.T) {
	h := newOTPHarness(t, false)
	ctx := context.Background()

	pair, err := h.auth.CreateUsernameAccount(ctx, "  ali_wc  ", "")
	if err != nil {
		t.Fatal(err)
	}
	if pair.Username != "ali_wc" || pair.HasPhone || pair.AccessToken == "" || pair.RefreshToken == "" {
		t.Fatalf("pair = %+v", pair)
	}
	u, err := h.users.GetUserByID(ctx, pair.UserID)
	if err != nil {
		t.Fatal(err)
	}
	if u.Phone != "" || u.HasPhone() || u.SignedUpAt == nil || len(u.ReferralCode) != 6 {
		t.Fatalf("user = %+v", u)
	}
	// The welcome coins come with the account; the subscription days wait for a phone.
	if u.Coins != config.CoinWelcome || pair.Coins != config.CoinWelcome {
		t.Fatalf("coins = %d (pair %d), want %d", u.Coins, pair.Coins, config.CoinWelcome)
	}
	if until, _ := h.users.GetPremiumUntil(ctx, u.ID); until != nil {
		t.Fatalf("premium_until = %v, want none", until)
	}
	// ...and the «register your phone» message is waiting in the inbox.
	var unread int
	if err := h.db.QueryRow(`SELECT count(*) FROM inbox_messages WHERE user_id = $1 AND campaign_id = $2 AND read_at IS NULL`,
		u.ID, config.PhoneReminderCampaignID).Scan(&unread); err != nil || unread != 1 {
		t.Fatalf("reminder messages = %d, %v", unread, err)
	}
	// The access token must work like any other.
	if id, name, err := h.auth.ParseAccessToken(pair.AccessToken); err != nil || id != u.ID || name != "ali_wc" {
		t.Fatalf("parse: %q %q %v", id, name, err)
	}
}

func TestCreateUsernameAccount_Validation(t *testing.T) {
	h := newOTPHarness(t, false)
	ctx := context.Background()
	for _, name := range []string{"", "ab", "has space", "way_too_long_for_a_username_x", "a-b-c"} {
		if _, err := h.auth.CreateUsernameAccount(ctx, name, ""); !errors.Is(err, service.ErrInvalidUsername) {
			t.Errorf("%q: got %v, want ErrInvalidUsername", name, err)
		}
	}
	if _, err := h.auth.CreateUsernameAccount(ctx, "سارا۱۲", ""); err != nil {
		t.Fatalf("persian username: %v", err)
	}
	if _, err := h.auth.CreateUsernameAccount(ctx, "سارا۱۲", ""); !errors.Is(err, service.ErrUsernameTaken) {
		t.Fatalf("duplicate: got %v, want ErrUsernameTaken", err)
	}
}

func TestRefreshToken_ReportsHasPhone(t *testing.T) {
	h := newOTPHarness(t, false)
	ctx := context.Background()
	pair, err := h.auth.CreateUsernameAccount(ctx, "refresher", "")
	if err != nil {
		t.Fatal(err)
	}
	got, err := h.auth.RefreshToken(ctx, pair.RefreshToken)
	if err != nil || got.HasPhone {
		t.Fatalf("username account refresh: %+v %v", got, err)
	}
}

// The purchase path: a username account verifies a phone and keeps its id,
// username, chain history; it gets the welcome gift once.
func TestVerifyOTP_AttachesPhoneToUsernameAccount(t *testing.T) {
	h := newOTPHarness(t, false)
	ctx := context.Background()
	acct, err := h.auth.CreateUsernameAccount(ctx, "buyer_one", "")
	if err != nil {
		t.Fatal(err)
	}
	if err := h.auth.SendOTP(ctx, testPhone); err != nil {
		t.Fatal(err)
	}
	pair, res, err := h.auth.VerifyOTP(ctx, testPhone, "1111", "", acct.UserID)
	if err != nil {
		t.Fatal(err)
	}
	if pair.UserID != acct.UserID || res.UserID != acct.UserID || res.Username != "buyer_one" {
		t.Fatalf("signed in as another account: %+v %+v", pair, res)
	}
	// No second helping of coins: they were paid at creation.
	if !pair.HasPhone || !res.IsNewUser || res.Coins != config.CoinWelcome || res.GiftCoins != 0 {
		t.Fatalf("pair=%+v res=%+v", pair, res)
	}

	u, _ := h.users.GetUserByID(ctx, acct.UserID)
	if u.Phone != testPhone || !u.HasPhone() || u.Coins != config.CoinWelcome {
		t.Fatalf("user = %+v", u)
	}
	if until, _ := h.users.GetPremiumUntil(ctx, u.ID); until == nil {
		t.Fatal("welcome premium not granted")
	}
	var unread int
	if err := h.db.QueryRow(`SELECT count(*) FROM inbox_messages WHERE user_id = $1 AND campaign_id = $2 AND read_at IS NULL`,
		u.ID, config.PhoneReminderCampaignID).Scan(&unread); err != nil || unread != 0 {
		t.Fatalf("unread reminders after attach = %d, %v", unread, err)
	}
	// The bare row send-otp made is gone: the phone resolves to the one account.
	byPhone, err := h.users.GetUserByPhone(ctx, testPhone)
	if err != nil || byPhone.ID != acct.UserID {
		t.Fatalf("by phone: %+v %v", byPhone, err)
	}
	// A later sign-in with that phone is an ordinary one and grants nothing more.
	if err := h.users.SetOTP(ctx, u.ID, "4821", time.Now().Add(time.Minute), time.Now()); err != nil {
		t.Fatal(err)
	}
	_, res2, err := h.auth.VerifyOTP(ctx, testPhone, "4821", "", "")
	if err != nil || res2.IsNewUser || res2.Coins != config.CoinWelcome {
		t.Fatalf("second sign-in: %+v %v", res2, err)
	}
}

// A phone that already belongs to a player signs the caller in as that player;
// nothing is merged or deleted.
func TestVerifyOTP_ExistingPhoneSwitchesAccount(t *testing.T) {
	h := newOTPHarness(t, false)
	ctx := context.Background()

	if err := h.auth.SendOTP(ctx, testPhone); err != nil {
		t.Fatal(err)
	}
	_, old, err := h.auth.VerifyOTP(ctx, testPhone, "1111", "", "")
	if err != nil {
		t.Fatal(err)
	}
	fresh, err := h.auth.CreateUsernameAccount(ctx, "reinstalled", "")
	if err != nil {
		t.Fatal(err)
	}
	if err := h.users.SetOTP(ctx, old.UserID, "4821", time.Now().Add(time.Minute), time.Now()); err != nil {
		t.Fatal(err)
	}
	pair, res, err := h.auth.VerifyOTP(ctx, testPhone, "4821", "", fresh.UserID)
	if err != nil {
		t.Fatal(err)
	}
	if pair.UserID != old.UserID || res.IsNewUser || !pair.HasPhone {
		t.Fatalf("pair=%+v res=%+v", pair, res)
	}
	u, _ := h.users.GetUserByID(ctx, fresh.UserID)
	if u.HasPhone() || u.Phone != "" {
		t.Fatalf("the username account was changed: %+v", u)
	}
}

// A caller that already has a phone is not "linked": a second number is a
// plain signup of a second account.
func TestVerifyOTP_CallerWithPhoneIsNotLinked(t *testing.T) {
	h := newOTPHarness(t, false)
	ctx := context.Background()
	if err := h.auth.SendOTP(ctx, testPhone); err != nil {
		t.Fatal(err)
	}
	_, first, err := h.auth.VerifyOTP(ctx, testPhone, "1111", "", "")
	if err != nil {
		t.Fatal(err)
	}
	const other = "09125556677"
	if err := h.auth.SendOTP(ctx, other); err != nil {
		t.Fatal(err)
	}
	_, second, err := h.auth.VerifyOTP(ctx, other, "1111", "", first.UserID)
	if err != nil {
		t.Fatal(err)
	}
	if second.UserID == first.UserID || !second.IsNewUser {
		t.Fatalf("first=%+v second=%+v", first, second)
	}
}
