package service

import (
	"context"
	"encoding/json"
	"testing"
	"time"

	"github.com/alicebob/miniredis/v2"
	"github.com/redis/go-redis/v9"

	"wordchain/backend/internal/config"
	"wordchain/backend/internal/ws"
)

// queueStale puts a player in the queue as if they had waited past the fallback.
func queueStale(t *testing.T, s *MatchmakingService, userID string, askAI bool) *matchWaiter {
	t.Helper()
	w := &matchWaiter{ch: make(chan matchResult, 1), done: make(chan struct{})}
	s.waiters[userID] = w
	b, _ := json.Marshal(queueEntry{
		UserID:     userID,
		EnqueuedAt: time.Now().Add(-time.Duration(config.AIFallbackWaitSec+1) * time.Second),
		AskAI:      askAI,
	})
	if err := s.rdb.RPush(context.Background(), queueKeyPrefix+"classic", b).Err(); err != nil {
		t.Fatal(err)
	}
	return w
}

func newQueueForTest(t *testing.T) *MatchmakingService {
	t.Helper()
	mr := miniredis.RunT(t)
	return &MatchmakingService{
		rdb:     redis.NewClient(&redis.Options{Addr: mr.Addr()}),
		hub:     ws.NewHub(ws.RoomDeps{}),
		waiters: make(map[string]*matchWaiter),
	}
}

func TestStaleEntryThatAskedGetsNoOpponentAndNoRoom(t *testing.T) {
	s := newQueueForTest(t)
	w := queueStale(t, s, "u1", true)

	s.processQueue("classic")

	select {
	case r := <-w.ch:
		if !r.noOpponent || r.roomID != "" || r.isAI {
			t.Fatalf("want a bare no-opponent result, got %+v", r)
		}
	default:
		t.Fatal("the waiting player was not told")
	}
	if n, _ := s.rdb.LLen(context.Background(), queueKeyPrefix+"classic").Result(); n != 0 {
		t.Fatalf("player must leave the queue, %d entries left", n)
	}
}

func TestStaleEntryFromOldAppStillGetsTheAIRoom(t *testing.T) {
	s := newQueueForTest(t)
	w := queueStale(t, s, "u1", false)

	s.processQueue("classic")

	select {
	case r := <-w.ch:
		if r.noOpponent || !r.isAI || r.roomID == "" {
			t.Fatalf("want the AI room straight away, got %+v", r)
		}
	default:
		t.Fatal("the waiting player was not told")
	}
}

func TestCreateAIRoomSeatsTheAI(t *testing.T) {
	s := newQueueForTest(t)
	id, err := s.createAIRoom(context.Background(), "u1", "classic")
	if err != nil || id == "" {
		t.Fatalf("createAIRoom: %q, %v", id, err)
	}
	if _, ok := s.hub.GetRoom(id); !ok {
		t.Fatal("room was not registered")
	}
}
