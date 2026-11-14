package service

import (
	"context"
	"crypto/rand"
	"encoding/json"
	"fmt"
	"log/slog"
	"sync"
	"time"

	"github.com/redis/go-redis/v9"

	"wordchain/backend/internal/config"
	"wordchain/backend/internal/repository"
	"wordchain/backend/internal/ws"
)

const queueKeyPrefix = "queue:"

// queueModes lists the match modes that have a matchmaking queue.
var queueModes = []string{"classic"}

type queueEntry struct {
	UserID     string    `json:"user_id"`
	EnqueuedAt time.Time `json:"enqueued_at"`
	// AskAI: when nobody turned up in time, tell the player instead of
	// starting an AI game, so the app can ask first (POST /match/ai starts it).
	// False = the old behaviour (AI room right away) for apps without the dialog.
	AskAI bool `json:"ask_ai,omitempty"`
}

// RatingLookup reads current ratings; implemented by *RatingService.
type RatingLookup interface {
	RatingsOf(ctx context.Context, userIDs []string) (map[string]int, error)
}

type matchResult struct {
	roomID     string
	isAI       bool
	noOpponent bool // the wait ran out; the player decides about an AI game
}

// JoinResult is what a finished Join hands back.
type JoinResult struct {
	RoomID string
	IsAI   bool
	// NoOpponent: nobody was found in AIFallbackWaitSec. The player has left
	// the queue and no room exists; StartAIMatch makes one if they agree.
	NoOpponent bool
}

type matchWaiter struct {
	ch   chan matchResult
	done chan struct{} // closed by Cancel to unblock Join
}

// MatchmakingService manages per-mode Redis queues and AI opponent creation.
// A background goroutine polls every 500 ms, pairs players, and falls back to
// an AI opponent after AIFallbackWaitSec seconds.
type MatchmakingService struct {
	rdb      *redis.Client
	hub      *ws.Hub
	userRepo *repository.UserRepository
	ratings  RatingLookup // picks the fallback AI level; nil = always the first level

	mu      sync.Mutex
	waiters map[string]*matchWaiter // userID → in-flight Join waiter
}

func NewMatchmakingService(rdb *redis.Client, hub *ws.Hub, userRepo *repository.UserRepository, ratings RatingLookup) *MatchmakingService {
	s := &MatchmakingService{
		rdb:      rdb,
		hub:      hub,
		userRepo: userRepo,
		ratings:  ratings,
		waiters:  make(map[string]*matchWaiter),
	}
	go s.runBackground()
	return s
}

// Join adds userID to the queue for mode and blocks until a match is made.
// On success it returns the roomID to connect to via WebSocket and whether
// the opponent is an AI. With askAI the AI fallback is not started on its
// own: after AIFallbackWaitSec the result has NoOpponent set instead.
func (s *MatchmakingService) Join(ctx context.Context, userID, mode string, askAI bool) (JoinResult, error) {
	if err := ensureCanAffordEntry(ctx, s.userRepo, userID); err != nil {
		return JoinResult{}, err
	}

	w := &matchWaiter{
		ch:   make(chan matchResult, 1),
		done: make(chan struct{}),
	}

	s.mu.Lock()
	if _, exists := s.waiters[userID]; exists {
		s.mu.Unlock()
		return JoinResult{}, fmt.Errorf("already_in_queue")
	}
	s.waiters[userID] = w
	s.mu.Unlock()

	defer func() {
		s.mu.Lock()
		delete(s.waiters, userID)
		s.mu.Unlock()
	}()

	entry := queueEntry{UserID: userID, EnqueuedAt: time.Now(), AskAI: askAI}
	b, _ := json.Marshal(entry)
	if err := s.rdb.RPush(ctx, queueKeyPrefix+mode, b).Err(); err != nil {
		return JoinResult{}, fmt.Errorf("Join: rpush: %w", err)
	}

	// Wait slightly longer than the AI fallback window so the background
	// goroutine has time to create the AI room and notify us.
	timeout := time.Duration(config.AIFallbackWaitSec+5) * time.Second

	select {
	case result := <-w.ch:
		return JoinResult{RoomID: result.roomID, IsAI: result.isAI, NoOpponent: result.noOpponent}, nil
	case <-w.done:
		return JoinResult{}, fmt.Errorf("cancelled")
	case <-ctx.Done():
		return JoinResult{}, ctx.Err()
	case <-time.After(timeout):
		return JoinResult{}, fmt.Errorf("timeout")
	}
}

// StartAIMatch opens a room with an AI opponent for a player who agreed to
// one after Join reported NoOpponent. The AI level comes from the player's
// rating, as for the old automatic fallback; no entry fee is charged (the
// room is an AI-fallback room, see ws.Room). Returns the roomID to connect to.
func (s *MatchmakingService) StartAIMatch(ctx context.Context, userID, mode string) (string, error) {
	user, err := s.userRepo.GetUserByID(ctx, userID)
	if err != nil {
		return "", fmt.Errorf("StartAIMatch: %w", err)
	}
	if user.BannedAt != nil {
		return "", ErrAccountBanned
	}
	s.mu.Lock()
	_, queued := s.waiters[userID]
	s.mu.Unlock()
	if queued {
		return "", fmt.Errorf("already_in_queue")
	}
	return s.createAIRoom(ctx, userID, mode)
}

// createAIRoom makes a room and seats the AI player at the level that fits
// userID's rating.
func (s *MatchmakingService) createAIRoom(ctx context.Context, userID, mode string) (string, error) {
	difficulty := s.fallbackDifficulty(ctx, userID)

	roomID := newRoomID()
	room := s.hub.GetOrCreateRoom(roomID, mode)

	aiClient := ws.NewAIClient(room, config.SystemAIUserID, difficulty)
	if err := room.Join(aiClient); err != nil {
		return "", fmt.Errorf("createAIRoom: AI join: %w", err)
	}
	slog.Info("matchmaking: AI fallback",
		"room", roomID, "player", userID, "difficulty", difficulty)
	return roomID, nil
}

// Cancel removes userID from the matchmaking queue.
func (s *MatchmakingService) Cancel(ctx context.Context, userID, mode string) error {
	s.mu.Lock()
	w, ok := s.waiters[userID]
	if ok {
		close(w.done)
		delete(s.waiters, userID)
	}
	s.mu.Unlock()

	entries, err := s.rdb.LRange(ctx, queueKeyPrefix+mode, 0, -1).Result()
	if err != nil {
		return fmt.Errorf("Cancel: lrange: %w", err)
	}
	for _, raw := range entries {
		var e queueEntry
		if err := json.Unmarshal([]byte(raw), &e); err != nil {
			continue
		}
		if e.UserID == userID {
			s.rdb.LRem(ctx, queueKeyPrefix+mode, 1, raw) //nolint:errcheck
			break
		}
	}
	return nil
}

func (s *MatchmakingService) runBackground() {
	ticker := time.NewTicker(500 * time.Millisecond)
	defer ticker.Stop()
	for range ticker.C {
		for _, mode := range queueModes {
			s.processQueue(mode)
		}
	}
}

func (s *MatchmakingService) processQueue(mode string) {
	ctx := context.Background()

	rawEntries, err := s.rdb.LRange(ctx, queueKeyPrefix+mode, 0, -1).Result()
	if err != nil {
		slog.Error("matchmaking: lrange failed", "mode", mode, "error", err)
		return
	}

	type parsedEntry struct {
		raw   string
		entry queueEntry
	}

	var entries []parsedEntry
	for _, raw := range rawEntries {
		var e queueEntry
		if err := json.Unmarshal([]byte(raw), &e); err != nil {
			continue
		}
		entries = append(entries, parsedEntry{raw: raw, entry: e})
	}

	now := time.Now()
	fallbackDur := time.Duration(config.AIFallbackWaitSec) * time.Second

	var fresh, stale []parsedEntry
	for _, pe := range entries {
		if now.Sub(pe.entry.EnqueuedAt) >= fallbackDur {
			stale = append(stale, pe)
		} else {
			fresh = append(fresh, pe)
		}
	}

	// Pair fresh players two at a time.
	for len(fresh) >= 2 {
		p1, p2 := fresh[0], fresh[1]
		fresh = fresh[2:]

		s.rdb.LRem(ctx, queueKeyPrefix+mode, 1, p1.raw) //nolint:errcheck
		s.rdb.LRem(ctx, queueKeyPrefix+mode, 1, p2.raw) //nolint:errcheck

		roomID := newRoomID()
		s.hub.GetOrCreateRoom(roomID, mode)
		slog.Info("matchmaking: paired", "room", roomID,
			"p1", p1.entry.UserID, "p2", p2.entry.UserID, "mode", mode)

		s.notify(p1.entry.UserID, matchResult{roomID: roomID, isAI: false})
		s.notify(p2.entry.UserID, matchResult{roomID: roomID, isAI: false})
	}

	// Players who have waited too long: ask them (AskAI) or, for apps that
	// cannot ask, start the AI game straight away.
	for _, pe := range stale {
		s.rdb.LRem(ctx, queueKeyPrefix+mode, 1, pe.raw) //nolint:errcheck

		if pe.entry.AskAI {
			slog.Info("matchmaking: no opponent, asking", "player", pe.entry.UserID, "mode", mode)
			s.notify(pe.entry.UserID, matchResult{noOpponent: true})
			continue
		}

		roomID, err := s.createAIRoom(ctx, pe.entry.UserID, mode)
		if err != nil {
			slog.Error("matchmaking: AI room failed", "player", pe.entry.UserID, "error", err)
			continue
		}
		s.notify(pe.entry.UserID, matchResult{roomID: roomID, isAI: true})
	}
}

// fallbackDifficulty picks the AI level from the player's current rating. A
// failed lookup falls back to the player's default rating, never to an error:
// the player has already waited the full fallback window.
func (s *MatchmakingService) fallbackDifficulty(ctx context.Context, userID string) string {
	rating := config.RatingStart
	if s.ratings != nil {
		lookupCtx, cancel := context.WithTimeout(ctx, 3*time.Second)
		defer cancel()
		m, err := s.ratings.RatingsOf(lookupCtx, []string{userID})
		if err != nil {
			slog.Error("matchmaking: rating lookup failed", "player", userID, "error", err)
		} else if r, ok := m[userID]; ok {
			rating = r
		}
	}
	return FallbackAIDifficulty(rating)
}

func (s *MatchmakingService) notify(userID string, result matchResult) {
	s.mu.Lock()
	w, ok := s.waiters[userID]
	s.mu.Unlock()
	if !ok {
		return
	}
	select {
	case w.ch <- result:
	default:
	}
}

// newRoomID generates a random 32-character hex room identifier.
func newRoomID() string {
	b := make([]byte, 16)
	_, _ = rand.Read(b)
	return fmt.Sprintf("%x", b)
}
