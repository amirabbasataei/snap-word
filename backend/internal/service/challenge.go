package service

import (
	"context"
	"crypto/rand"
	"errors"
	"fmt"
	"log/slog"
	"regexp"
	"strings"

	"wordchain/backend/internal/config"
	"wordchain/backend/internal/repository"
	"wordchain/backend/internal/ws"
)

var (
	ErrSelfChallenge     = errors.New("cannot challenge yourself")
	ErrPlayerNotFound    = errors.New("player not found")
	ErrChallengeNotFound = errors.New("challenge not found")
	ErrChallengeExpired  = errors.New("challenge has expired")
	ErrNotChallenged     = errors.New("you are not the challenged player")

	// ErrChallengerCannotAfford: the challenger spent their coins after sending the challenge.
	ErrChallengerCannotAfford = errors.New("challenger cannot afford the entry fee")
)

// UserNotifier pushes a realtime event to every socket a user has open
// (ws.UserHub). Delivery is best-effort: an offline user re-fetches the REST
// lists when the app reconnects, so a missed event never loses data.
type UserNotifier interface {
	Notify(userID, eventType string, payload map[string]any)
}

// userIDPattern rejects ids Postgres could not parse, so they read as "no such
// player" and not as a server error.
var userIDPattern = regexp.MustCompile(`^[0-9a-fA-F]{8}-(?:[0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12}$`)

// ChallengeService manages challenge creation and responses.
type ChallengeService struct {
	challengeRepo *repository.ChallengeRepository
	friendRepo    *repository.FriendshipRepository
	userRepo      *repository.UserRepository
	hub           *ws.Hub
	notifSvc      *NotificationService
	events        UserNotifier // optional; nil in tests
}

func NewChallengeService(
	challengeRepo *repository.ChallengeRepository,
	friendRepo *repository.FriendshipRepository,
	userRepo *repository.UserRepository,
	hub *ws.Hub,
	notifSvc *NotificationService,
) *ChallengeService {
	return &ChallengeService{
		challengeRepo: challengeRepo,
		friendRepo:    friendRepo,
		userRepo:      userRepo,
		hub:           hub,
		notifSvc:      notifSvc,
	}
}

// SetNotifier wires the realtime channel used to tell players about
// invitations and acceptances without them polling.
func (s *ChallengeService) SetNotifier(n UserNotifier) { s.events = n }

func (s *ChallengeService) notify(userID, eventType string, payload map[string]any) {
	if s.events != nil {
		s.events.Notify(userID, eventType, payload)
	}
}

// CreateChallenge creates a pending challenge to any registered player; the two
// do not have to be friends. A non-friend who has not answered an earlier
// invitation is not invited again: that challenge is returned and no second
// notification goes out.
func (s *ChallengeService) CreateChallenge(ctx context.Context, challengerID, challengedID, mode string) (*repository.FriendChallenge, error) {
	if mode != "classic" {
		return nil, fmt.Errorf("invalid mode: %s", mode)
	}

	if strings.EqualFold(challengerID, challengedID) {
		return nil, ErrSelfChallenge
	}
	if !userIDPattern.MatchString(challengedID) || challengedID == config.SystemAIUserID {
		return nil, ErrPlayerNotFound
	}
	target, err := s.userRepo.GetUserByID(ctx, challengedID)
	if errors.Is(err, repository.ErrUserNotFound) {
		return nil, ErrPlayerNotFound
	}
	if err != nil {
		return nil, fmt.Errorf("CreateChallenge target: %w", err)
	}
	if target.SignedUpAt == nil || target.BannedAt != nil {
		return nil, ErrPlayerNotFound
	}
	if err := ensureCanAffordEntry(ctx, s.userRepo, challengerID); err != nil {
		return nil, err
	}

	friendship, err := s.friendRepo.GetFriendship(ctx, challengerID, challengedID)
	if err != nil || friendship.Status != "accepted" {
		pending, err := s.challengeRepo.FindPending(ctx, challengerID, challengedID, mode)
		if err != nil {
			return nil, fmt.Errorf("CreateChallenge: %w", err)
		}
		if pending != nil {
			return pending, nil
		}
	}

	ch, err := s.challengeRepo.CreateChallenge(ctx, challengerID, challengedID, mode)
	if err != nil {
		return nil, fmt.Errorf("CreateChallenge: %w", err)
	}

	challenger, _ := s.userRepo.GetUserByID(ctx, challengerID)
	challengerName := challengerID
	if challenger != nil {
		challengerName = challenger.Username
	}

	if err := s.notifSvc.SendToUser(ctx, challengedID,
		"چالش دوستانه",
		fmt.Sprintf("%s دعوتت کرده به یه بازی کلاسیک!", challengerName),
	); err != nil {
		slog.Warn("CreateChallenge: notification failed", "challengedID", challengedID, "error", err)
	}
	s.notify(challengedID, "inbox_changed", map[string]any{"reason": "challenge_received"})

	return ch, nil
}

// RespondToChallenge accepts or declines a pending challenge.
// On accept: creates a private WS room and returns the room ID.
// On decline: notifies the challenger.
func (s *ChallengeService) RespondToChallenge(ctx context.Context, challengeID, responderID, action string) (roomID string, err error) {
	if action != "accept" && action != "decline" {
		return "", fmt.Errorf("invalid action: %s", action)
	}

	ch, err := s.challengeRepo.GetChallenge(ctx, challengeID)
	if err != nil {
		if errors.Is(err, repository.ErrChallengeNotFound) {
			return "", ErrChallengeNotFound
		}
		return "", fmt.Errorf("RespondToChallenge get: %w", err)
	}

	if ch.ChallengedID != responderID {
		return "", ErrNotChallenged
	}
	if ch.Status != "pending" {
		return "", ErrChallengeExpired
	}

	responder, _ := s.userRepo.GetUserByID(ctx, responderID)
	responderName := responderID
	if responder != nil {
		responderName = responder.Username
	}

	if action == "decline" {
		if err := s.challengeRepo.RespondToChallenge(ctx, challengeID, "declined", nil); err != nil {
			return "", fmt.Errorf("RespondToChallenge decline: %w", err)
		}
		if err := s.notifSvc.SendToUser(ctx, ch.ChallengerID,
			"چالش رد شد",
			fmt.Sprintf("%s چالشت رو رد کرد.", responderName),
		); err != nil {
			slog.Warn("RespondToChallenge: decline notification failed", "challengerID", ch.ChallengerID, "error", err)
		}
		return "", nil
	}

	// Accept: both players must be able to pay the entry fee.
	if err := ensureCanAffordEntry(ctx, s.userRepo, responderID); err != nil {
		return "", err
	}
	if err := ensureCanAffordEntry(ctx, s.userRepo, ch.ChallengerID); err != nil {
		return "", ErrChallengerCannotAfford
	}

	// Create a private room and record the room ID.
	roomID = newChallengeRoomID()
	s.hub.GetOrCreateRoom(roomID, ch.Mode)

	if err := s.challengeRepo.RespondToChallenge(ctx, challengeID, "accepted", &roomID); err != nil {
		return "", fmt.Errorf("RespondToChallenge accept: %w", err)
	}

	if err := s.notifSvc.SendToUser(ctx, ch.ChallengerID,
		"چالشت قبول شد",
		fmt.Sprintf("%s چالشت رو قبول کرد، بیا تو بازی!", responderName),
	); err != nil {
		slog.Warn("RespondToChallenge: accept notification failed", "challengerID", ch.ChallengerID, "error", err)
	}
	// The challenger's app joins the room on this event (it used to poll
	// /challenges/joinable every 2 s for it).
	s.notify(ch.ChallengerID, "challenge_accepted", map[string]any{
		"challenge_id":        ch.ID,
		"room_id":             roomID,
		"mode":                ch.Mode,
		"challenged_id":       ch.ChallengedID,
		"challenged_username": responderName,
	})

	return roomID, nil
}

// GetJoinableChallenges returns challenges the user sent that the friend has
// accepted and whose private room is still waiting for the user to join.
func (s *ChallengeService) GetJoinableChallenges(ctx context.Context, userID string) ([]*repository.FriendChallenge, error) {
	accepted, err := s.challengeRepo.GetAcceptedByChallenger(ctx, userID)
	if err != nil {
		return nil, fmt.Errorf("GetJoinableChallenges: %w", err)
	}
	joinable := make([]*repository.FriendChallenge, 0, len(accepted))
	for _, ch := range accepted {
		room, ok := s.hub.GetRoom(*ch.RoomID)
		if ok && room.AwaitingPlayer(userID) {
			joinable = append(joinable, ch)
		}
	}
	return joinable, nil
}

// GetChallenge returns a challenge to either of its two participants.
func (s *ChallengeService) GetChallenge(ctx context.Context, challengeID, userID string) (*repository.FriendChallenge, error) {
	ch, err := s.challengeRepo.GetChallenge(ctx, challengeID)
	if err != nil {
		if errors.Is(err, repository.ErrChallengeNotFound) {
			return nil, ErrChallengeNotFound
		}
		return nil, fmt.Errorf("GetChallenge: %w", err)
	}
	if ch.ChallengerID != userID && ch.ChallengedID != userID {
		return nil, ErrChallengeNotFound
	}
	return ch, nil
}

// GetPendingChallenges returns non-expired pending challenges for the given user.
func (s *ChallengeService) GetPendingChallenges(ctx context.Context, userID string) ([]*repository.FriendChallenge, error) {
	return s.challengeRepo.GetPendingChallenges(ctx, userID)
}

// ExpireOldChallenges marks overdue challenges as expired and notifies challengers.
// Called by the scheduler every 5 minutes.
func (s *ChallengeService) ExpireOldChallenges(ctx context.Context) {
	expired, err := s.challengeRepo.ExpireOldChallenges(ctx)
	if err != nil {
		slog.Error("ExpireOldChallenges: query failed", "error", err)
		return
	}
	for _, ch := range expired {
		challenged, _ := s.userRepo.GetUserByID(ctx, ch.ChallengedID)
		challengedName := ch.ChallengedID
		if challenged != nil {
			challengedName = challenged.Username
		}
		if err := s.notifSvc.SendToUser(ctx, ch.ChallengerID,
			"چالش منقضی شد",
			fmt.Sprintf("چالشت برای %s منقضی شد.", challengedName),
		); err != nil {
			slog.Warn("ExpireOldChallenges: notification failed",
				"challengerID", ch.ChallengerID, "error", err)
		}
	}
	if len(expired) > 0 {
		slog.Info("scheduler: expired friend challenges", "count", len(expired))
	}
}

func newChallengeRoomID() string {
	b := make([]byte, 16)
	_, _ = rand.Read(b)
	return fmt.Sprintf("%x", b)
}
