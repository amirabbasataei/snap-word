package service_test

import (
	"context"
	"errors"
	"sync"
	"testing"

	"wordchain/backend/internal/config"
	"wordchain/backend/internal/repository"
	"wordchain/backend/internal/service"
	"wordchain/backend/internal/testutil"
	"wordchain/backend/internal/ws"
)

type sentEvent struct {
	userID, typ string
	payload     map[string]any
}

type recordingNotifier struct {
	mu     sync.Mutex
	events []sentEvent
}

func (n *recordingNotifier) Notify(userID, typ string, payload map[string]any) {
	n.mu.Lock()
	defer n.mu.Unlock()
	n.events = append(n.events, sentEvent{userID, typ, payload})
}

func (n *recordingNotifier) last() (sentEvent, bool) {
	n.mu.Lock()
	defer n.mu.Unlock()
	if len(n.events) == 0 {
		return sentEvent{}, false
	}
	return n.events[len(n.events)-1], true
}

// Challenge and friend-request events are what replaced the app's 2-second
// poll: accepting must reach the challenger, sending must reach the target.
func TestChallengeAndFriendEventsReachTheRightPlayer(t *testing.T) {
	ctx := context.Background()
	db := testutil.NewPostgres(t)
	users := repository.NewUserRepository(db)
	friends := repository.NewFriendshipRepository(db)
	notifSvc := service.NewNotificationService(&config.Config{}, repository.NewNotificationRepository(db))

	newUser := func(name, code string) *repository.User {
		u, err := users.CreateUsernameAccount(ctx, name, code)
		if err != nil {
			t.Fatalf("create %s: %v", name, err)
		}
		if err := users.GrantWelcomeCoins(ctx, u.ID, config.CoinWelcome, config.PhoneReminderCampaignID); err != nil {
			t.Fatalf("coins %s: %v", name, err)
		}
		return u
	}
	alice := newUser("alice_ev", "AAAAAA")
	bob := newUser("bob_ev", "BBBBBB")

	notifier := &recordingNotifier{}

	friendSvc := service.NewFriendService(friends, users, notifSvc)
	friendSvc.SetNotifier(notifier)
	if _, err := friendSvc.SendFriendRequest(ctx, alice.ID, "bob_ev"); err != nil {
		t.Fatalf("friend request: %v", err)
	}
	if ev, ok := notifier.last(); !ok || ev.userID != bob.ID || ev.typ != "inbox_changed" {
		t.Fatalf("friend request event = %+v, want inbox_changed for bob", ev)
	}
	if err := friendSvc.RespondToFriendRequest(ctx, bob.ID, alice.ID, "accept"); err != nil {
		t.Fatalf("accept friend: %v", err)
	}
	if ev, _ := notifier.last(); ev.userID != alice.ID || ev.typ != "friends_changed" {
		t.Fatalf("accept friend event = %+v, want friends_changed for alice", ev)
	}

	hub := ws.NewHub(ws.RoomDeps{})
	chSvc := service.NewChallengeService(repository.NewChallengeRepository(db), users, hub, notifSvc)
	chSvc.SetNotifier(notifier)

	ch, err := chSvc.CreateChallenge(ctx, alice.ID, bob.ID, "classic")
	if err != nil {
		t.Fatalf("create challenge: %v", err)
	}
	if ev, _ := notifier.last(); ev.userID != bob.ID || ev.typ != "inbox_changed" || ev.payload["reason"] != "challenge_received" {
		t.Fatalf("challenge event = %+v, want inbox_changed for bob", ev)
	}

	roomID, err := chSvc.RespondToChallenge(ctx, ch.ID, bob.ID, "accept")
	if err != nil {
		t.Fatalf("accept challenge: %v", err)
	}
	ev, _ := notifier.last()
	// Friends included: no second invitation while one is unanswered.
	second, err := chSvc.CreateChallenge(ctx, bob.ID, alice.ID, "classic")
	if err != nil || second.AlreadySent {
		t.Fatalf("bob invites alice = %+v, %v; want a new challenge", second, err)
	}
	sent := len(notifier.events)
	repeat, err := chSvc.CreateChallenge(ctx, bob.ID, alice.ID, "classic")
	if err != nil || !repeat.AlreadySent || repeat.ID != second.ID || len(notifier.events) != sent {
		t.Fatalf("repeat = %+v, %v, events %d; want the pending challenge and no event", repeat, err, len(notifier.events))
	}
	if list, err := friends.ListFriends(ctx, bob.ID); err != nil || len(list) != 1 || !list[0].Invited {
		t.Fatalf("bob's friends = %+v, %v; want alice invited", list, err)
	}
	if _, err := chSvc.RespondToChallenge(ctx, second.ID, alice.ID, "decline"); err != nil {
		t.Fatalf("decline: %v", err)
	}
	if d, _ := notifier.last(); d.userID != bob.ID || d.typ != "friends_changed" {
		t.Fatalf("decline event = %+v, want friends_changed for bob", d)
	}
	if third, err := chSvc.CreateChallenge(ctx, bob.ID, alice.ID, "classic"); err != nil || third.AlreadySent {
		t.Fatalf("after decline = %+v, %v; want a new challenge", third, err)
	}

	if ev.userID != alice.ID || ev.typ != "challenge_accepted" {
		t.Fatalf("accept event = %+v, want challenge_accepted for alice", ev)
	}
	if ev.payload["room_id"] != roomID || ev.payload["challenge_id"] != ch.ID || ev.payload["challenged_username"] != "bob_ev" {
		t.Fatalf("accept payload = %v", ev.payload)
	}

	if err := friendSvc.RemoveFriend(ctx, alice.ID, bob.ID); err != nil {
		t.Fatalf("remove friend: %v", err)
	}
	if ev, _ := notifier.last(); ev.userID != bob.ID || ev.typ != "friends_changed" {
		t.Fatalf("remove event = %+v, want friends_changed for bob", ev)
	}
}

// A new prize makes the app reload its prize list; a repeat of the same prize
// (idempotent insert) must not.
func TestRewardHookFiresOnlyForNewRewards(t *testing.T) {
	ctx := context.Background()
	db := testutil.NewPostgres(t)
	users := repository.NewUserRepository(db)
	u, err := users.CreateUsernameAccount(ctx, "reward_ev", "RRRRRR")
	if err != nil {
		t.Fatal(err)
	}
	var fired []string
	users.SetRewardHook(func(id string) { fired = append(fired, id) })

	for i := 0; i < 2; i++ {
		if _, err := users.CreateInboxReward(ctx, u.ID, repository.RewardDailyLogin, "2026-11-15", "", 10); err != nil {
			t.Fatal(err)
		}
	}
	if len(fired) != 1 || fired[0] != u.ID {
		t.Fatalf("hook fired %v, want exactly once for the user", fired)
	}
}

// Anyone can be challenged from the leaderboard, friend or not.
func TestChallengeWithoutFriendship(t *testing.T) {
	ctx := context.Background()
	db := testutil.NewPostgres(t)
	users := repository.NewUserRepository(db)
	notifSvc := service.NewNotificationService(&config.Config{}, repository.NewNotificationRepository(db))

	newUser := func(name, code string) *repository.User {
		u, err := users.CreateUsernameAccount(ctx, name, code)
		if err != nil {
			t.Fatalf("create %s: %v", name, err)
		}
		if err := users.GrantWelcomeCoins(ctx, u.ID, config.CoinWelcome, config.PhoneReminderCampaignID); err != nil {
			t.Fatalf("coins %s: %v", name, err)
		}
		return u
	}
	carol := newUser("carol_ch", "CCCCCC")
	dave := newUser("dave_ch", "DDDDDD")

	notifier := &recordingNotifier{}
	chSvc := service.NewChallengeService(repository.NewChallengeRepository(db),
		users, ws.NewHub(ws.RoomDeps{}), notifSvc)
	chSvc.SetNotifier(notifier)

	first, err := chSvc.CreateChallenge(ctx, carol.ID, dave.ID, "classic")
	if err != nil {
		t.Fatalf("challenge a stranger: %v", err)
	}
	again, err := chSvc.CreateChallenge(ctx, carol.ID, dave.ID, "classic")
	if err != nil || again.ID != first.ID {
		t.Fatalf("repeat = %+v, %v; want the pending challenge %s", again, err, first.ID)
	}
	if len(notifier.events) != 1 || notifier.events[0].userID != dave.ID {
		t.Fatalf("events %+v, want one invitation for dave", notifier.events)
	}

	for name, tc := range map[string]struct {
		target string
		want   error
	}{
		"self":       {carol.ID, service.ErrSelfChallenge},
		"unknown":    {"ffffffff-0000-0000-0000-000000000000", service.ErrPlayerNotFound},
		"not an id":  {"nope", service.ErrPlayerNotFound},
		"the AI bot": {config.SystemAIUserID, service.ErrPlayerNotFound},
	} {
		if _, err := chSvc.CreateChallenge(ctx, carol.ID, tc.target, "classic"); !errors.Is(err, tc.want) {
			t.Fatalf("%s: err = %v, want %v", name, err, tc.want)
		}
	}
}
