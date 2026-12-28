package party

import (
	"context"
	"errors"
	"sync"
	"time"
)

// Codes sent in a socket `error` that are not one of the errors below.
const (
	codeInsufficientCoins = "insufficient_coins"
	codeInternal          = "internal_error"
	codeReplaced          = "replaced" // the account opened the room's socket again
)

// The errors of the rooms. Their text is the error code sent to the client, so
// each one needs a Persian entry in the app.
var (
	ErrRoomsDisabled = errors.New("rooms_disabled")
	ErrRoomNotFound  = errors.New("room_not_found")
	ErrRoomFull      = errors.New("room_full")
	ErrRoomStarted   = errors.New("room_started")
	ErrAlreadyInRoom = errors.New("already_in_room") // a party room or a 1v1 match
	ErrNoOpenRoom    = errors.New("no_open_room")

	// Answered over the room socket as an `error` message.
	ErrNotRoomHost      = errors.New("not_room_host")
	ErrNotEnoughPlayers = errors.New("not_enough_players")
	ErrPlayersNotReady  = errors.New("players_not_ready") // a seated player is disconnected
)

// Timer is a scheduled call that can be stopped; a *time.Timer is one.
type Timer interface{ Stop() bool }

// Timing is the rooms' clock and timer source; tests replace it.
type Timing interface {
	Now() time.Time
	AfterFunc(d time.Duration, f func()) Timer
}

type realTiming struct{}

func (realTiming) Now() time.Time { return time.Now() }

func (realTiming) AfterFunc(d time.Duration, f func()) Timer { return time.AfterFunc(d, f) }

// Perks is a player's premium state and avatar, shown on their seat.
type Perks struct {
	Premium  bool
	AvatarID string
}

// The interfaces below mirror the parts of ws.RoomDeps a party room needs, so
// that this package imports neither ws nor service nor repository.

// UsernameLookup resolves user ids to usernames.
type UsernameLookup interface {
	GetUsernames(ctx context.Context, userIDs []string) (map[string]string, error)
}

// PerkLookup resolves premium status and avatars; users with none are omitted.
type PerkLookup interface {
	GetPerks(ctx context.Context, userIDs []string) (map[string]Perks, error)
}

// TauntLookup resolves a preset taunt id to its text; false means unknown.
type TauntLookup interface {
	TauntText(ctx context.Context, id string) (string, bool)
}

// MessageRecorder keeps a message a subscriber wrote in a game, for the admin
// panel.
type MessageRecorder interface {
	RecordRoomMessage(ctx context.Context, matchID, senderID, text string) error
}

// StreakRecorder counts a finished game toward the daily streak.
type StreakRecorder interface {
	RecordGamePlayed(ctx context.Context, userID string, date time.Time) error
}

// WordMissRecorder tallies words rejected as not_in_dictionary. It must not block.
type WordMissRecorder interface {
	RecordWordMiss(word string)
}

// PlayingTracker shows friends that a player is in a game. SetPlaying must not
// block or call back into a room.
type PlayingTracker interface {
	SetPlaying(userID string, playing bool)
}

// DuelPresence reports whether a player is in a running 1v1 match.
type DuelPresence interface {
	InDuel(userID string) bool
}

// DuelTracker is how rooms learn who is in a 1v1 match without touching the 1v1
// engine: the server hands it to the 1v1 rooms as their PlayingTracker, and it
// passes every call on to next. A 1v1 room that has not started yet is not seen.
type DuelTracker struct {
	next PlayingTracker

	mu      sync.Mutex
	playing map[string]bool
}

// NewDuelTracker wraps next, which may be nil.
func NewDuelTracker(next PlayingTracker) *DuelTracker {
	return &DuelTracker{next: next, playing: map[string]bool{}}
}

// SetPlaying records the 1v1 state and passes it on. The lock is held across the
// call so that two changes for one player cannot arrive out of order.
func (t *DuelTracker) SetPlaying(userID string, playing bool) {
	t.mu.Lock()
	defer t.mu.Unlock()
	if playing {
		t.playing[userID] = true
	} else {
		delete(t.playing, userID)
	}
	if t.next != nil {
		t.next.SetPlaying(userID, playing)
	}
}

// InDuel reports whether the player is in a running 1v1 match.
func (t *DuelTracker) InDuel(userID string) bool {
	t.mu.Lock()
	defer t.mu.Unlock()
	return t.playing[userID]
}

// NoticeKind says what a Notice is about.
type NoticeKind string

const (
	NoticeJoined         NoticeKind = "joined"          // ByName sat down; the room may be full now
	NoticeAwaited        NoticeKind = "awaited"         // ByName wants to start but too few are around
	NoticeStartedWithout NoticeKind = "started_without" // the game began while they were away
	NoticeSeatTaken      NoticeKind = "seat_taken"      // a newcomer got the seat of somebody long away
)

// Notice is something members of a waiting room should hear even with the app
// closed.
type Notice struct {
	Kind         NoticeKind
	RoomID       string
	ByID, ByName string
	To           []NoticeTo
	Taken, Seats int
}

// NoticeTo is one addressee; InRoom means they have the room's socket open.
type NoticeTo struct {
	UserID string
	InRoom bool
}

// RoomStore keeps the waiting rooms over a restart of the server. The calls are
// made while the room is locked, so they must be quick.
type RoomStore interface {
	SaveRoom(ctx context.Context, roomID string, data []byte) error
	DeleteRoom(ctx context.Context, roomID string) error
	LoadRooms(ctx context.Context) (map[string][]byte, error)
}

// Deps are what the rooms need from the rest of the server. Every field may be
// left nil (the feature it feeds is then off); Timing, Rng and Float have defaults.
type Deps struct {
	Usernames  UsernameLookup
	Perks      PerkLookup
	Taunts     TauntLookup
	Messages   MessageRecorder
	Streak     StreakRecorder
	WordMisses WordMissRecorder
	Playing    PlayingTracker
	Duel       DuelPresence
	Ledger     Ledger // nil: nothing is charged, paid or recorded

	// Enabled is the kill switch; nil means on. It must be quick: it is asked
	// while a room is locked.
	Enabled func() bool
	// OnListChanged is told, at most once per config.PartyListThrottleSec, that
	// the public list may have changed.
	OnListChanged func()
	// Notify is told, on its own goroutine, what the absent should hear.
	Notify func(Notice)
	// Store keeps the waiting rooms; nil: a restart ends them.
	Store RoomStore

	Timing Timing
	Rng    Shuffler       // must be safe for use by several rooms at once
	Float  func() float64 // in [0,1), the bots' dice; safe for several rooms too
}
