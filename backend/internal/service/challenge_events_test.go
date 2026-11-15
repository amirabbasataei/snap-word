package service_test

import (
	"context"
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

	hub := ws.NewHub(ws.RoomDeps{})
	chSvc := service.NewChallengeService(repository.NewChallengeRepository(db), friends, users, hub, notifSvc)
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
	if ev.userID != alice.ID || ev.typ != "challenge_accepted" {
		t.Fatalf("accept event = %+v, want challenge_accepted for alice", ev)
	}
	if ev.payload["room_id"] != roomID || ev.payload["challenge_id"] != ch.ID || ev.payload["challenged_username"] != "bob_ev" {
		t.Fatalf("accept payload = %v", ev.payload)
	}
}
