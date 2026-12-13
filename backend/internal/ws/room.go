package ws

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"log/slog"
	"strings"
	"sync"
	"time"

	"wordchain/backend/internal/config"
	"wordchain/backend/internal/engine"
	"wordchain/backend/internal/repository"
)

const maxPlayers = 2

type roomState string

const (
	stateWaiting     roomState = "waiting"
	stateActive      roomState = "active"
	stateContinueWin roomState = "continue_window"
	stateFinished    roomState = "finished"
)

// inMsg is the JSON envelope for client→server messages.
type inMsg struct {
	Type    string `json:"type"`
	Word    string `json:"word"`
	Powerup string `json:"powerup"`
	Method  string `json:"method"` // "ad" | "coins" | "forfeit" for continue
	Taunt   string `json:"taunt"`  // preset taunt ID for send_taunt
	Text    string `json:"text"`   // free text for send_message (subscribers)
}

// outMsg is the JSON envelope for server→client messages.
// Fields are omitted when zero-valued except those that can legitimately be zero.
type outMsg struct {
	Type        string         `json:"type"`
	Word        string         `json:"word,omitempty"`
	Score       int            `json:"score,omitempty"`
	NextLetter  string         `json:"next_letter,omitempty"`
	PlayerID    string         `json:"player_id,omitempty"`
	Reason      string         `json:"reason,omitempty"`
	RemainingMs int64          `json:"remaining_ms,omitempty"`
	DeadlineMs  int64          `json:"deadline_ms,omitempty"`
	Decision    string         `json:"decision,omitempty"`
	Powerup     string         `json:"powerup,omitempty"`
	By          string         `json:"by,omitempty"`
	Winner      string         `json:"winner,omitempty"`
	Scores      map[string]int `json:"scores,omitempty"`
	// Entry fee settlement on game_over: Payout is credited to Winner (or
	// refunded to each player when there is no winner).
	Payout int             `json:"payout,omitempty"`
	State  *gameStartState `json:"state,omitempty"`
	Hint   string          `json:"hint,omitempty"`
	// Payment receipt, sent only to the player who used the power-up.
	Coins     *int `json:"coins,omitempty"`
	Remaining *int `json:"remaining,omitempty"`
	// Preset taunt ID (taunt) plus its text, so a client with a stale catalogue
	// can still show a taunt added after it last fetched.
	Taunt string `json:"taunt,omitempty"`
	// Custom marks a subscriber's free-text message (Taunt is then config.CustomTauntID).
	Custom bool   `json:"custom,omitempty"`
	Text   string `json:"text,omitempty"`
	// Rating («جام») change per player, on rating_update (sent after game_over
	// for a rated 1v1 match; Reason "pair_cap" when the match changed nothing).
	Rating map[string]RatingChange `json:"rating,omitempty"`
}

// RatingChange is one player's rating before and after a match.
type RatingChange struct {
	Before int `json:"before"`
	After  int `json:"after"`
	Delta  int `json:"delta"`
}

type gameStartState struct {
	MatchID     string         `json:"match_id"`
	Mode        string         `json:"mode"`
	Players     []string       `json:"players"`
	CurrentTurn string         `json:"current_turn"`
	Chain       []string       `json:"chain"`
	Scores      map[string]int `json:"scores"`
	NextLetter  string         `json:"next_letter,omitempty"`
	// EntryFee is the coins already deducted from each player (0 vs AI).
	EntryFee int `json:"entry_fee,omitempty"`
	// TournamentRemainingMS is the time left of a tournament duel's round window (the
	// higher score wins when it ends); absent outside the tournament.
	TournamentRemainingMS int64 `json:"tournament_remaining_ms,omitempty"`
	// Avatars maps userID → premium avatar ID for players who have one.
	Avatars map[string]string `json:"avatars,omitempty"`
	// Premium lists the players with an active subscription (badge + taunts).
	Premium []string `json:"premium,omitempty"`
	// Ratings maps each human player to their current rating («جام»).
	Ratings map[string]int `json:"ratings,omitempty"`
	// Usernames maps each human player to their username (the AI is omitted).
	Usernames map[string]string `json:"usernames,omitempty"`
}

// PowerupDeductor deducts one power-up use from a player's inventory.
// Implemented by service.PowerupService — defined here as an interface so the
// ws package does not need to import the service package.
type PowerupDeductor interface {
	UseItem(ctx context.Context, userID, powerupType string) (PowerupReceipt, error)
}

// PowerupReceipt reports how a power-up use was paid for (inventory or coins).
type PowerupReceipt struct {
	Remaining int // inventory left for this type
	Coins     int // coin balance after the use
}

// StreakRecorder records game completion for daily streak tracking.
// Implemented by service.StreakService.
type StreakRecorder interface {
	RecordGamePlayed(ctx context.Context, userID string, date time.Time) error
}

// XPRecorder credits a finished game's score as profile XP.
// Implemented by service.GameService.
type XPRecorder interface {
	AddXP(ctx context.Context, userID string, xp int) error
}

// LeaderboardUpdater adds a game's word points to the player's lifetime total
// (a profile stat). Used only for multiplayer games; solo scores are excluded.
// The boards rank the rating (RatingApplier) since Phase 25 S2.
type LeaderboardUpdater interface {
	AddTotalScore(ctx context.Context, userID string, score int) error
}

// RatingOutcome is a rated match's result. Rated is false when the pair cap
// swallowed the match (Reason "pair_cap", every Delta 0).
type RatingOutcome struct {
	Rated   bool
	Reason  string
	Changes map[string]RatingChange
}

// RatingApplier applies the Elo rating after a 1v1 human match and reads the
// current ratings for game_start. ApplyMatchResult must be idempotent per match
// and returns nil for an unrated match. Implemented by service.RatingService
// (through an adapter in main).
type RatingApplier interface {
	ApplyMatchResult(ctx context.Context, matchID, winnerID, loserID string) (*RatingOutcome, error)
	RatingsOf(ctx context.Context, userIDs []string) (map[string]int, error)
}

// CoinLedger moves coins for match entry fees. Implemented by
// repository.UserRepository; SpendCoins returns repository.ErrInsufficientCoins.
type CoinLedger interface {
	SpendCoins(ctx context.Context, userID string, amount int) error
	AwardCoins(ctx context.Context, userID string, amount int) error
}

// RoomDeps holds the external dependencies a room needs for DB interactions.
// All fields may be nil in tests that exercise in-memory logic only.
type RoomDeps struct {
	MatchRepo      *repository.MatchRepository
	PowerupSvc     PowerupDeductor
	StreakSvc      StreakRecorder
	LeaderboardSvc LeaderboardUpdater
	XPSvc          XPRecorder
	Coins          CoinLedger       // nil disables entry fees (tests)
	Perks          PerkLookup       // nil disables premium perks (tests)
	Usernames      UsernameLookup   // nil omits usernames from game_start (tests)
	Taunts         TauntLookup      // nil disables taunts (tests)
	Messages       MessageRecorder  // nil skips storing player messages (tests)
	WordMisses     WordMissRecorder // nil disables the missing-word tally (tests)
	Rating         RatingApplier    // nil disables the rating (tests)
	Playing        PlayingTracker   // nil skips the «playing» presence (tests)
}

// PlayingTracker is told when a human player's match becomes active and when it
// ends, so their friends can see they are in a game. Implemented by UserHub.
// SetPlaying must be idempotent and must not call back into a room.
type PlayingTracker interface {
	SetPlaying(userID string, playing bool)
}

// WordMissRecorder tallies words rejected as not_in_dictionary (anonymously,
// for the admin panel). It must not block. Implemented by service.WordMissService.
type WordMissRecorder interface {
	RecordWordMiss(word string)
}

// MessageRecorder stores every message a player sends in a match (preset or
// free text) for the admin panel. Implemented by service.MessageService.
type MessageRecorder interface {
	RecordPlayerMessage(ctx context.Context, matchID, senderID, kind, tauntID, text string) error
}

// TauntLookup resolves a taunt id to its Persian text; false means unknown.
// Implemented by service.CatalogService.
type TauntLookup interface {
	TauntText(ctx context.Context, id string) (string, bool)
}

// PerkLookup resolves premium status and avatars. Implemented by
// repository.UserRepository.
type PerkLookup interface {
	GetPerks(ctx context.Context, userIDs []string) (map[string]repository.Perks, error)
}

// UsernameLookup resolves user IDs to usernames. Implemented by
// repository.UserRepository.
type UsernameLookup interface {
	GetUsernames(ctx context.Context, userIDs []string) (map[string]string, error)
}

// Room manages a single multiplayer game session.
// All mutable state is guarded by mu; broadcast / sendTo write only to buffered
// channels and are therefore safe to call while mu is held.
type Room struct {
	id   string
	mode string
	hub  *Hub
	deps RoomDeps

	mu sync.Mutex

	state       roomState
	playerOrder []string           // len=2 once the game starts; determines turn order
	clients     map[string]*Client // userID → currently connected client

	// 30-second reconnect grace: cancel func keyed by disconnected userID
	disconnectCancel map[string]context.CancelFunc

	// game state
	chain         []string
	usedWords     map[string]bool
	scores        map[string]int
	streaks       map[string]int
	continueUsed  map[string]bool
	currentTurn   int // index into playerOrder
	turnStartTime time.Time
	turnDeadline  time.Time

	// powerup state
	powerupUsedInMatch map[string]map[string]bool // userID → type → used this match
	shieldActive       map[string]bool

	// entry fee: charged to both humans when the game starts, settled once
	feeCharged bool

	// taunts: per-player send count and last-send time (premium perk)
	tauntCount map[string]int
	tauntLast  map[string]time.Time

	// continue state
	pendingLossPlayer string

	// stale-timer guards: incremented to invalidate sleeping goroutines
	turnSeq     int
	continueSeq int

	// cancel func for the periodic timer-update goroutine
	timerUpdateCancel context.CancelFunc

	// fires if the room is still waiting for its second player after waitTimeout
	waitTimer   *time.Timer
	waitTimeout time.Duration

	// tournament is set for a «تورنمنت» duel (see tournament.go); nil for every other room.
	tournament *tournamentRoom
}

func newRoom(id, mode string, hub *Hub, deps RoomDeps) *Room {
	r := &Room{
		id:                 id,
		mode:               mode,
		hub:                hub,
		deps:               deps,
		state:              stateWaiting,
		clients:            make(map[string]*Client),
		disconnectCancel:   make(map[string]context.CancelFunc),
		chain:              []string{},
		usedWords:          make(map[string]bool),
		scores:             make(map[string]int),
		streaks:            make(map[string]int),
		continueUsed:       make(map[string]bool),
		powerupUsedInMatch: make(map[string]map[string]bool),
		shieldActive:       make(map[string]bool),
		tauntCount:         make(map[string]int),
		tauntLast:          make(map[string]time.Time),
		waitTimeout:        time.Duration(config.RoomWaitTimeoutSec) * time.Second,
	}
	r.waitTimer = time.AfterFunc(r.waitTimeout, r.expireIfWaiting)
	return r
}

// expireIfWaiting cancels a room whose game never started (e.g. a friend
// challenge whose other player never connected) so nobody waits forever and
// the room does not leak. No coins have been charged at this point.
func (r *Room) expireIfWaiting() {
	r.mu.Lock()
	defer r.mu.Unlock()
	if r.state != stateWaiting {
		return
	}
	slog.Info("ws: waiting room expired", "room", r.id)
	r.state = stateFinished
	r.broadcast(mustMarshal(outMsg{Type: "match_cancelled", Reason: "opponent_unavailable"}))
	r.closeAfterDrain()
}

// AwaitingPlayer reports whether the room is still waiting for userID to
// join (game not started, room not cancelled, userID not yet seated).
func (r *Room) AwaitingPlayer(userID string) bool {
	r.mu.Lock()
	defer r.mu.Unlock()
	if r.state != stateWaiting {
		return false
	}
	for _, pid := range r.playerOrder {
		if pid == userID {
			return false
		}
	}
	return true
}

// Join registers a client with the room. On the second player it starts the game.
// Reconnecting players (already in playerOrder) receive the current game state.
func (r *Room) Join(client *Client) error {
	r.mu.Lock()
	defer r.mu.Unlock()

	// Reconnect path
	for _, pid := range r.playerOrder {
		if pid == client.userID {
			if cancel, ok := r.disconnectCancel[client.userID]; ok {
				cancel()
				delete(r.disconnectCancel, client.userID)
			}
			r.clients[client.userID] = client
			slog.Info("ws: player reconnected", "room", r.id, "userID", client.userID)
			if r.state != stateFinished {
				r.sendCurrentState(client)
			}
			return nil
		}
	}

	// New player
	if r.state == stateFinished {
		return fmt.Errorf("room is finished")
	}
	if len(r.playerOrder) >= maxPlayers {
		return fmt.Errorf("room is full")
	}
	if r.tournament != nil && !r.tournament.allowed[client.userID] {
		return fmt.Errorf("not a player of this tournament match")
	}

	r.playerOrder = append(r.playerOrder, client.userID)
	r.clients[client.userID] = client
	r.scores[client.userID] = 0
	r.streaks[client.userID] = 0
	r.continueUsed[client.userID] = false
	r.powerupUsedInMatch[client.userID] = make(map[string]bool)

	slog.Info("ws: player joined", "room", r.id, "userID", client.userID, "count", len(r.playerOrder))

	if len(r.playerOrder) == maxPlayers {
		r.startGame()
	}
	return nil
}

// leave is called by the client's ReadPump when its connection closes.
func (r *Room) leave(client *Client) {
	r.mu.Lock()
	defer r.mu.Unlock()

	// Ignore stale client references (already replaced by a reconnect)
	if r.clients[client.userID] != client {
		return
	}
	delete(r.clients, client.userID)
	slog.Info("ws: player disconnected", "room", r.id, "userID", client.userID)

	if r.state == stateFinished {
		return
	}
	if r.state == stateWaiting {
		// Game not started: free the seat so a later joiner isn't paired with
		// (and charged alongside) an absent player.
		for i, pid := range r.playerOrder {
			if pid == client.userID {
				r.playerOrder = append(r.playerOrder[:i], r.playerOrder[i+1:]...)
				break
			}
		}
		delete(r.scores, client.userID)
		delete(r.streaks, client.userID)
		delete(r.continueUsed, client.userID)
		delete(r.powerupUsedInMatch, client.userID)
		return
	}

	r.broadcastExcept(client.userID, mustMarshal(outMsg{Type: "opponent_disconnected"}))

	// 30-second reconnect grace window
	ctx, cancel := context.WithCancel(context.Background())
	r.disconnectCancel[client.userID] = cancel
	userID := client.userID

	go func() {
		timer := time.NewTimer(30 * time.Second)
		defer timer.Stop()
		select {
		case <-ctx.Done():
			// Reconnected in time — nothing to do.
		case <-timer.C:
			r.mu.Lock()
			defer r.mu.Unlock()
			if r.state == stateFinished {
				return
			}
			r.resolveGame(r.opponentOf(userID))
		}
	}()
}

// handleMessage routes a raw JSON message from a client to the appropriate handler.
func (r *Room) handleMessage(client *Client, raw []byte) {
	var msg inMsg
	if err := json.Unmarshal(raw, &msg); err != nil {
		slog.Warn("ws: malformed message", "userID", client.userID, "error", err)
		return
	}
	switch msg.Type {
	case "submit_word":
		r.processSubmitWord(client, msg.Word)
	case "use_powerup":
		r.processUsePowerup(client, msg.Powerup)
	case "continue":
		r.processContinue(client, msg.Method)
	case "forfeit":
		r.processForfeit(client)
	case "send_taunt":
		r.processTaunt(client, msg.Taunt)
	case "send_message":
		r.processMessage(client, msg.Text)
	case "ping":
		r.sendTo(client.userID, mustMarshal(outMsg{Type: "pong"}))
	default:
		slog.Warn("ws: unknown message type", "type", msg.Type, "userID", client.userID)
	}
}

// ---- client event handlers ----

func (r *Room) processSubmitWord(client *Client, word string) {
	r.mu.Lock()
	defer r.mu.Unlock()

	if r.state != stateActive {
		return
	}
	if client.userID != r.currentPlayerID() {
		return
	}

	word = strings.ToLower(strings.TrimSpace(word))

	prevWord := ""
	if len(r.chain) > 0 {
		prevWord = r.chain[len(r.chain)-1]
	}

	if err := engine.ValidateMove(prevWord, word, r.usedWords); err != nil {
		if errors.Is(err, engine.ErrNotInDict) && r.deps.WordMisses != nil {
			r.deps.WordMisses.RecordWordMiss(word)
		}
		r.broadcast(mustMarshal(outMsg{
			Type:     "word_rejected",
			Word:     word,
			Reason:   lossReason(err),
			PlayerID: client.userID,
		}))
		r.turnSeq++
		r.cancelTimerUpdates()
		r.handleLoss(client.userID, "invalid_word")
		return
	}

	// Word accepted
	responseTimeSec := time.Since(r.turnStartTime).Seconds()
	streak := r.streaks[client.userID]
	score := engine.CalculateScore(word, responseTimeSec, streak, r.turnTimerSec())

	r.chain = append(r.chain, word)
	r.usedWords[word] = true
	r.scores[client.userID] += score
	r.streaks[client.userID]++

	nextLetter := string(engine.LastLetter(word))

	r.turnSeq++
	r.cancelTimerUpdates()

	r.broadcast(mustMarshal(outMsg{
		Type:       "word_accepted",
		Word:       word,
		Score:      score,
		NextLetter: nextLetter,
		PlayerID:   client.userID,
	}))

	r.currentTurn = (r.currentTurn + 1) % len(r.playerOrder)
	r.startTurn()
}

func (r *Room) processUsePowerup(client *Client, powerupType string) {
	r.mu.Lock()
	defer r.mu.Unlock()

	if r.state != stateActive {
		return
	}

	// Checked before UseItem so an unknown type (e.g. "freeze" from an old
	// app, removed 2026-11-10) is answered without charging anything.
	switch powerupType {
	case "hint", "extra_time", "shield":
	default:
		slog.Warn("ws: invalid powerup type", "type", powerupType, "userID", client.userID)
		r.sendTo(client.userID, mustMarshal(outMsg{
			Type:    "powerup_rejected",
			Powerup: powerupType,
			Reason:  "unknown_powerup",
		}))
		return
	}

	// extra_time is only meaningful on the player's own turn
	if powerupType == "extra_time" && client.userID != r.currentPlayerID() {
		return
	}

	// Per-match limit: one use per type per player
	if r.powerupUsedInMatch[client.userID][powerupType] {
		slog.Warn("ws: powerup already used this match", "type", powerupType, "userID", client.userID)
		return
	}

	// Deduct from DB inventory
	var receipt *PowerupReceipt
	if r.deps.PowerupSvc != nil {
		rc, err := r.deps.PowerupSvc.UseItem(context.Background(), client.userID, powerupType)
		if err != nil {
			slog.Warn("ws: powerup deduction failed", "type", powerupType, "userID", client.userID, "error", err)
			r.sendTo(client.userID, mustMarshal(outMsg{
				Type:    "powerup_rejected",
				Powerup: powerupType,
				Reason:  "insufficient_powerup",
			}))
			return
		}
		receipt = &rc
	}
	r.powerupUsedInMatch[client.userID][powerupType] = true

	switch powerupType {
	case "hint":
		var letter rune
		if len(r.chain) > 0 {
			letter = engine.LastLetter(r.chain[len(r.chain)-1])
		}
		hint := ""
		if letter != 0 {
			hint = engine.SuggestWord(letter, r.usedWords)
		}
		// Send hint word only to the requester; broadcast usage to everyone.
		r.sendTo(client.userID, mustMarshal(outMsg{
			Type:      "powerup_used",
			Powerup:   "hint",
			By:        client.userID,
			Hint:      hint,
			Coins:     receiptCoins(receipt),
			Remaining: receiptRemaining(receipt),
		}))
		r.broadcastExcept(client.userID, mustMarshal(outMsg{
			Type:    "powerup_used",
			Powerup: "hint",
			By:      client.userID,
		}))
		return

	case "extra_time":
		remaining := time.Until(r.turnDeadline)
		newDur := remaining + 8*time.Second
		if newDur < 0 {
			newDur = 0
		}
		r.turnDeadline = time.Now().Add(newDur)
		r.turnSeq++
		seq := r.turnSeq
		playerID := client.userID
		deadline := r.turnDeadline

		r.cancelTimerUpdates()
		go func() {
			time.Sleep(newDur)
			r.triggerTurnTimeout(seq, playerID)
		}()
		ctx, cancel := context.WithCancel(context.Background())
		r.timerUpdateCancel = cancel
		go sendTimerUpdates(r, ctx, playerID, deadline)

	case "shield":
		r.shieldActive[client.userID] = true
	}

	r.sendTo(client.userID, mustMarshal(outMsg{
		Type:      "powerup_used",
		Powerup:   powerupType,
		By:        client.userID,
		Coins:     receiptCoins(receipt),
		Remaining: receiptRemaining(receipt),
	}))
	r.broadcastExcept(client.userID, mustMarshal(outMsg{
		Type:    "powerup_used",
		Powerup: powerupType,
		By:      client.userID,
	}))
}

func receiptCoins(rc *PowerupReceipt) *int {
	if rc == nil {
		return nil
	}
	return &rc.Coins
}

func receiptRemaining(rc *PowerupReceipt) *int {
	if rc == nil {
		return nil
	}
	return &rc.Remaining
}

// processTaunt relays a preset taunt to the room. It is a premium perk: the
// sender's subscription is checked server-side on every send, the ID must be in
// the taunts catalogue, and sends are cooldown- and count-limited per player.
func (r *Room) processTaunt(client *Client, taunt string) {
	var text string
	known := false
	if r.deps.Taunts != nil {
		ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
		text, known = r.deps.Taunts.TauntText(ctx, taunt)
		cancel()
	}
	if !known {
		slog.Warn("ws: unknown taunt", "taunt", taunt, "userID", client.userID)
		return
	}
	r.relayMessage(client, repository.MessageKindPreset, taunt, text)
}

// processMessage relays a subscriber's free-text message. Same perk gate,
// cooldown and per-match cap as a preset taunt (they share the counters); the
// text is cleaned and length-capped first, and anything left empty is dropped.
func (r *Room) processMessage(client *Client, raw string) {
	text, err := CleanCustomMessage(raw)
	if err != nil {
		slog.Warn("ws: custom message dropped", "userID", client.userID, "error", err)
		return
	}
	r.relayMessage(client, repository.MessageKindCustom, config.CustomTauntID, text)
}

// relayMessage applies the subscription gate and the rate limits, broadcasts
// the message as a `taunt` event (so every client already knows how to show
// it) and stores it.
func (r *Room) relayMessage(client *Client, kind, tauntID, text string) {
	// Look the subscription up before taking the room lock (DB round-trip).
	// Preset taunts are free for everyone; only a typed message is a perk.
	premium := kind != repository.MessageKindCustom
	if !premium && r.deps.Perks != nil {
		ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
		perks, err := r.deps.Perks.GetPerks(ctx, []string{client.userID})
		cancel()
		if err != nil {
			slog.Error("ws: taunt perk lookup failed", "userID", client.userID, "error", err)
			return
		}
		premium = perks[client.userID].Premium
	}

	delivered := r.deliverMessage(client, premium, kind, tauntID, text)
	if !delivered || r.deps.Messages == nil {
		return
	}
	// Stored after the room lock is released; a failure is logged, never fatal.
	ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
	defer cancel()
	stored := tauntID
	if kind == repository.MessageKindCustom {
		stored = ""
	}
	if err := r.deps.Messages.RecordPlayerMessage(ctx, r.id, client.userID, kind, stored, text); err != nil {
		slog.Error("ws: storing player message failed", "room", r.id, "userID", client.userID, "error", err)
	}
}

// deliverMessage runs the checks under the room lock and broadcasts; it
// reports whether the message went out.
func (r *Room) deliverMessage(client *Client, premium bool, kind, tauntID, text string) bool {
	r.mu.Lock()
	defer r.mu.Unlock()

	if r.state != stateActive && r.state != stateContinueWin {
		return false
	}
	reject := func(reason string) bool {
		r.sendTo(client.userID, mustMarshal(outMsg{Type: "taunt_rejected", Reason: reason}))
		return false
	}
	if kind == repository.MessageKindCustom && !premium {
		return reject("premium_required")
	}
	now := time.Now()
	if last, ok := r.tauntLast[client.userID]; ok &&
		now.Sub(last) < time.Duration(config.TauntCooldownSec)*time.Second {
		return reject("rate_limited")
	}
	if r.tauntCount[client.userID] >= config.TauntMaxPerMatch {
		return reject("rate_limited")
	}
	r.tauntLast[client.userID] = now
	r.tauntCount[client.userID]++

	r.broadcast(mustMarshal(outMsg{
		Type: "taunt", PlayerID: client.userID, Taunt: tauntID, Text: text, Custom: kind == repository.MessageKindCustom,
	}))
	return true
}

// perkState returns the premium player IDs and avatar map for game_start.
// Must be called with r.mu held.
func (r *Room) perkState() (premium []string, avatars map[string]string) {
	if r.deps.Perks == nil {
		return nil, nil
	}
	ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
	defer cancel()
	perks, err := r.deps.Perks.GetPerks(ctx, r.playerOrder)
	if err != nil {
		slog.Error("ws: perk lookup failed", "room", r.id, "error", err)
		return nil, nil
	}
	for _, pid := range r.playerOrder {
		p, ok := perks[pid]
		if !ok {
			continue
		}
		premium = append(premium, pid)
		if p.AvatarID != "" {
			if avatars == nil {
				avatars = make(map[string]string)
			}
			avatars[pid] = p.AvatarID
		}
	}
	return premium, avatars
}

func (r *Room) processContinue(client *Client, method string) {
	r.mu.Lock()
	defer r.mu.Unlock()

	if r.state != stateContinueWin || client.userID != r.pendingLossPlayer {
		return
	}
	if method == "forfeit" {
		// The player declined: the loss stands now instead of after the window.
		r.broadcast(mustMarshal(outMsg{
			Type:     "continue_decision",
			PlayerID: client.userID,
			Decision: "forfeit",
		}))
		r.forfeit(client)
		return
	}
	if method != "ad" && method != "coins" {
		return
	}

	// Invalidate the continue-timeout goroutine
	r.continueSeq++

	r.continueUsed[client.userID] = true
	if r.deps.MatchRepo != nil {
		go func() {
			if err := r.deps.MatchRepo.SetContinueUsed(context.Background(), r.id, client.userID); err != nil {
				slog.Warn("ws: SetContinueUsed failed", "room", r.id, "userID", client.userID, "error", err)
			}
		}()
	}

	r.broadcast(mustMarshal(outMsg{
		Type:     "continue_decision",
		PlayerID: client.userID,
		Decision: "continue",
	}))

	r.state = stateActive
	r.pendingLossPlayer = ""
	r.startTurn() // same player's turn continues
}

// processForfeit handles an explicit `forfeit` from a player who is leaving a
// running match: the opponent wins immediately.
func (r *Room) processForfeit(client *Client) {
	r.mu.Lock()
	defer r.mu.Unlock()
	r.forfeit(client)
}

// forfeit resolves the game for the opponent of client. A no-op unless the
// match is running (active or in a continue window) and client is a seated,
// currently connected player; resolveGame itself is idempotent, so racing a
// timeout or a disconnect never settles the entry fee twice.
// Must be called with r.mu held.
func (r *Room) forfeit(client *Client) {
	if r.state != stateActive && r.state != stateContinueWin {
		return
	}
	if r.clients[client.userID] != client {
		return
	}
	seated := false
	for _, pid := range r.playerOrder {
		if pid == client.userID {
			seated = true
			break
		}
	}
	if !seated {
		return
	}
	slog.Info("ws: player forfeited", "room", r.id, "userID", client.userID)
	r.resolveGame(r.opponentOf(client.userID))
}

// ---- game lifecycle ----

// hasEntryFee reports whether this match charges an entry fee: two humans and
// a configured ledger. Matches against the AI fallback are free.
func (r *Room) hasEntryFee() bool {
	if r.deps.Coins == nil || config.EntryFeeCoins <= 0 || r.tournament != nil {
		return false // tournament duels are free entry
	}
	for _, pid := range r.playerOrder {
		if pid == config.SystemAIUserID {
			return false
		}
	}
	return true
}

func (r *Room) feePaid() int {
	if r.feeCharged {
		return config.EntryFeeCoins
	}
	return 0
}

// chargeEntryFees deducts the fee from both players. If either can no longer
// afford it the other is refunded, the room is closed and false is returned.
// Must be called with r.mu held.
func (r *Room) chargeEntryFees() bool {
	if !r.hasEntryFee() {
		return true
	}
	ctx := context.Background()
	var charged []string
	for _, pid := range r.playerOrder {
		if err := r.deps.Coins.SpendCoins(ctx, pid, config.EntryFeeCoins); err != nil {
			if !errors.Is(err, repository.ErrInsufficientCoins) {
				slog.Error("ws: entry fee charge failed", "room", r.id, "player", pid, "error", err)
			}
			for _, done := range charged {
				if rerr := r.deps.Coins.AwardCoins(ctx, done, config.EntryFeeCoins); rerr != nil {
					slog.Error("ws: entry fee refund failed", "room", r.id, "player", done, "error", rerr)
				}
			}
			r.state = stateFinished
			r.broadcast(mustMarshal(outMsg{Type: "match_cancelled", Reason: "insufficient_coins", PlayerID: pid}))
			r.closeAfterDrain()
			return false
		}
		charged = append(charged, pid)
	}
	r.feeCharged = true
	return true
}

// settleEntryFees pays the pot to the winner, or refunds both on a draw, and
// returns the amount involved per recipient (0 when no fee was charged).
// Must be called with r.mu held, once.
func (r *Room) settleEntryFees(winnerID string) int {
	if !r.feeCharged {
		return 0
	}
	r.feeCharged = false
	ctx := context.Background()
	award := func(pid string, amount int) {
		if err := r.deps.Coins.AwardCoins(ctx, pid, amount); err != nil {
			slog.Error("ws: entry fee payout failed", "room", r.id, "player", pid, "amount", amount, "error", err)
		}
	}
	if winnerID == "" {
		for _, pid := range r.playerOrder {
			award(pid, config.EntryFeeCoins)
		}
		return config.EntryFeeCoins
	}
	payout := config.EntryFeeCoins * len(r.playerOrder)
	award(winnerID, payout)
	return payout
}

// closeAfterDrain closes client connections shortly after the last message
// and removes the room. Must be called with r.mu held.
func (r *Room) closeAfterDrain() {
	snapshot := make(map[string]*Client, len(r.clients))
	for k, v := range r.clients {
		snapshot[k] = v
	}
	go func() {
		time.Sleep(2 * time.Second)
		for _, c := range snapshot {
			if c != nil {
				func() {
					defer func() { recover() }() //nolint:errcheck
					close(c.send)
				}()
			}
		}
		r.hub.RemoveRoom(r.id)
	}()
}

func (r *Room) startGame() {
	// Must be called with r.mu held.
	r.waitTimer.Stop()
	if !r.chargeEntryFees() {
		return
	}
	r.state = stateActive
	r.setPlaying(true)
	r.currentTurn = 0

	// Persist the match + match_players rows synchronously (unlike the
	// fire-and-forget DB calls elsewhere in this file) so they are guaranteed
	// to exist before finalizeToDB's later UPDATEs can possibly run — those
	// UPDATEs silently affect zero rows against a matches.id with no INSERT.
	if r.deps.MatchRepo != nil {
		ctx := context.Background()
		if err := r.deps.MatchRepo.CreateMatchWithID(ctx, r.id, r.mode, "active", time.Now().UTC()); err != nil {
			slog.Error("ws: CreateMatchWithID failed", "room", r.id, "error", err)
		}
		for _, pid := range r.playerOrder {
			isAI := pid == config.SystemAIUserID
			if err := r.deps.MatchRepo.AddMatchPlayer(ctx, r.id, pid, 0, isAI); err != nil {
				slog.Error("ws: AddMatchPlayer failed", "room", r.id, "player", pid, "error", err)
			}
		}
	}

	scoresCopy := make(map[string]int, len(r.scores))
	for k, v := range r.scores {
		scoresCopy[k] = v
	}

	premium, avatars := r.perkState()
	r.broadcast(mustMarshal(outMsg{
		Type: "game_start",
		State: &gameStartState{
			MatchID:           r.id,
			Mode:              r.mode,
			Players:           append([]string{}, r.playerOrder...),
			CurrentTurn:       r.playerOrder[0],
			Chain:             []string{},
			Scores:            scoresCopy,
			EntryFee:          r.feePaid(),
			TournamentRemainingMS: r.tournament.remainingMS(),
			Premium:           premium,
			Avatars:           avatars,
			Ratings:           r.ratingState(),
			Usernames:         r.usernameState(),
		},
	}))

	r.startTurn()
}

// setPlaying marks every human in the room as playing (or not) for presence.
// Must be called with r.mu held; the AI opponent has no presence.
func (r *Room) setPlaying(playing bool) {
	if r.deps.Playing == nil {
		return
	}
	for _, pid := range r.playerOrder {
		if pid != config.SystemAIUserID {
			r.deps.Playing.SetPlaying(pid, playing)
		}
	}
}

func (r *Room) startTurn() {
	// Must be called with r.mu held.
	playerID := r.currentPlayerID()
	turnSec := r.turnTimerSec()

	totalDur := time.Duration(turnSec*1000) * time.Millisecond
	r.turnDeadline = time.Now().Add(totalDur)
	r.turnStartTime = time.Now()
	r.turnSeq++
	seq := r.turnSeq

	r.cancelTimerUpdates()

	r.broadcast(mustMarshal(outMsg{
		Type:        "turn_change",
		PlayerID:    playerID,
		RemainingMs: totalDur.Milliseconds(),
	}))

	go func() {
		time.Sleep(totalDur)
		r.triggerTurnTimeout(seq, playerID)
	}()

	ctx, cancel := context.WithCancel(context.Background())
	r.timerUpdateCancel = cancel
	go sendTimerUpdates(r, ctx, playerID, r.turnDeadline)
}

func (r *Room) triggerTurnTimeout(seq int, playerID string) {
	r.mu.Lock()
	defer r.mu.Unlock()

	if r.turnSeq != seq || r.state != stateActive {
		return
	}
	r.cancelTimerUpdates()
	r.handleLoss(playerID, "timeout")
}

func (r *Room) handleLoss(playerID, reason string) {
	// Must be called with r.mu held.

	// A mistake (rejected word or timeout) ends the match streak, whether the
	// shield negates it, a continue follows, or the game ends.
	r.streaks[playerID] = 0

	// Shield auto-activates before the loss event.
	if r.shieldActive[playerID] {
		r.shieldActive[playerID] = false
		r.broadcast(mustMarshal(outMsg{
			Type:    "powerup_used",
			Powerup: "shield",
			By:      playerID,
		}))
		// Loss negated: switch to opponent's turn.
		r.currentTurn = (r.currentTurn + 1) % len(r.playerOrder)
		r.startTurn()
		return
	}

	r.broadcast(mustMarshal(outMsg{
		Type:     "loss_event",
		PlayerID: playerID,
		Reason:   reason,
	}))

	// If continue already used, opponent wins immediately. A tournament duel never
	// offers a continue: the loss stands (docs/tournament.md § Rules).
	if r.continueUsed[playerID] || r.tournament != nil {
		r.resolveGame(r.opponentOf(playerID))
		return
	}

	r.startContinueWindow(playerID)
}

func (r *Room) startContinueWindow(playerID string) {
	// Must be called with r.mu held.
	r.state = stateContinueWin
	r.pendingLossPlayer = playerID
	r.continueSeq++
	seq := r.continueSeq

	r.broadcast(mustMarshal(outMsg{
		Type:       "continue_window",
		PlayerID:   playerID,
		DeadlineMs: int64(config.ContinueWindowSec) * 1000,
	}))

	go func() {
		time.Sleep(time.Duration(config.ContinueWindowSec) * time.Second)
		r.triggerContinueTimeout(seq, playerID)
	}()
}

func (r *Room) triggerContinueTimeout(seq int, playerID string) {
	r.mu.Lock()
	defer r.mu.Unlock()

	if r.continueSeq != seq || r.state != stateContinueWin {
		return
	}

	r.broadcast(mustMarshal(outMsg{
		Type:     "continue_decision",
		PlayerID: playerID,
		Decision: "forfeit",
	}))
	r.resolveGame(r.opponentOf(playerID))
}

func (r *Room) resolveGame(winnerID string) {
	// Must be called with r.mu held.
	if r.state == stateFinished {
		return
	}
	r.state = stateFinished
	r.setPlaying(false)

	// Invalidate all pending timer goroutines.
	r.turnSeq++
	r.continueSeq++
	r.cancelTimerUpdates()

	scores := make(map[string]int, len(r.scores))
	for k, v := range r.scores {
		scores[k] = v
	}
	chain := make([]string, len(r.chain))
	copy(chain, r.chain)

	payout := r.settleEntryFees(winnerID)

	r.broadcast(mustMarshal(outMsg{
		Type:   "game_over",
		Winner: winnerID,
		Scores: scores,
		Payout: payout,
	}))

	go r.afterGame(winnerID, r.isRatedResult(winnerID), chain, scores)
}

// isRatedResult reports whether this finished match moves the rating: a winner
// and two human players. Draws and AI-fallback rooms are unrated; cancelled
// rooms never reach resolveGame. Must be called with r.mu held.
func (r *Room) isRatedResult(winnerID string) bool {
	if r.deps.Rating == nil || winnerID == "" || len(r.playerOrder) != maxPlayers || r.tournament != nil {
		return false // a tournament duel never moves the «جام»
	}
	for _, pid := range r.playerOrder {
		if pid == config.SystemAIUserID {
			return false
		}
	}
	return true
}

// afterGame runs once per match after game_over, off the room lock: the rating
// (whose DB transaction must not run under the lock, so its result follows
// game_over as a rating_update event), then closing the connections, then the
// rest of the bookkeeping.
func (r *Room) afterGame(winnerID string, rated bool, chain []string, scores map[string]int) {
	r.reportTournamentResult(winnerID, scores)
	if rated {
		r.applyRating(winnerID, r.opponentOf(winnerID))
	}
	// Close only after the rating_update was queued: closing a send channel
	// first would make that broadcast panic.
	r.mu.Lock()
	r.closeAfterDrain()
	r.mu.Unlock()
	r.finalizeToDB(winnerID, chain, scores)
}

// applyRating rates the match and tells both players their change.
func (r *Room) applyRating(winnerID, loserID string) {
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	out, err := r.deps.Rating.ApplyMatchResult(ctx, r.id, winnerID, loserID)
	if err != nil {
		slog.Error("ws: rating apply failed", "room", r.id, "error", err)
		return
	}
	if out == nil || len(out.Changes) == 0 {
		return
	}
	msg := outMsg{Type: "rating_update", Rating: out.Changes}
	if !out.Rated {
		msg.Reason = out.Reason
	}
	r.mu.Lock()
	r.broadcast(mustMarshal(msg))
	r.mu.Unlock()
}

// usernameState returns the humans' usernames for game_start, or nil.
// Must be called with r.mu held (one short DB read, like perkState).
func (r *Room) usernameState() map[string]string {
	if r.deps.Usernames == nil {
		return nil
	}
	var humans []string
	for _, pid := range r.playerOrder {
		if pid != config.SystemAIUserID {
			humans = append(humans, pid)
		}
	}
	if len(humans) == 0 {
		return nil
	}
	ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
	defer cancel()
	names, err := r.deps.Usernames.GetUsernames(ctx, humans)
	if err != nil {
		slog.Error("ws: username lookup failed", "room", r.id, "error", err)
		return nil
	}
	for id, n := range names {
		if n == "" {
			delete(names, id)
		}
	}
	return names
}

// ratingState returns the humans' current ratings for game_start, or nil.
// Must be called with r.mu held (one short DB read, like perkState).
func (r *Room) ratingState() map[string]int {
	if r.deps.Rating == nil {
		return nil
	}
	var humans []string
	for _, pid := range r.playerOrder {
		if pid != config.SystemAIUserID {
			humans = append(humans, pid)
		}
	}
	if len(humans) == 0 {
		return nil
	}
	ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
	defer cancel()
	ratings, err := r.deps.Rating.RatingsOf(ctx, humans)
	if err != nil {
		slog.Error("ws: rating lookup failed", "room", r.id, "error", err)
		return nil
	}
	return ratings
}

func (r *Room) finalizeToDB(winnerID string, chain []string, scores map[string]int) {
	if r.deps.MatchRepo == nil {
		return
	}
	ctx := context.Background()
	now := time.Now().UTC()

	var winnerPtr *string
	if winnerID != "" {
		winnerPtr = &winnerID
	}
	if err := r.deps.MatchRepo.SetMatchWinner(ctx, r.id, winnerPtr); err != nil {
		slog.Error("ws: SetMatchWinner failed", "room", r.id, "error", err)
	}

	gs, _ := json.Marshal(struct {
		WordChain []string       `json:"word_chain"`
		Scores    map[string]int `json:"scores"`
	}{WordChain: chain, Scores: scores})
	if err := r.deps.MatchRepo.SaveGameState(ctx, r.id, gs); err != nil {
		slog.Error("ws: SaveGameState failed", "room", r.id, "error", err)
	}

	// An AI-fallback game is practice: it feeds XP and the daily streak only,
	// never the lifetime 1v1 total, the rating or the boards.
	vsAI := false
	for _, pid := range r.playersSnapshot() {
		if pid == config.SystemAIUserID {
			vsAI = true
		}
	}

	for playerID, score := range scores {
		if err := r.deps.MatchRepo.UpdatePlayerScore(ctx, r.id, playerID, score); err != nil {
			slog.Error("ws: UpdatePlayerScore failed", "room", r.id, "player", playerID, "error", err)
		}

		// Skip the AI opponent — it has a real users/match_players row now
		// (config.SystemAIUserID) so score persistence works, but it must
		// never contribute to player_stats, the rating or the boards.
		if playerID == config.SystemAIUserID {
			continue
		}
		if r.deps.StreakSvc != nil {
			if err := r.deps.StreakSvc.RecordGamePlayed(ctx, playerID, now); err != nil {
				slog.Error("ws: RecordGamePlayed failed", "room", r.id, "player", playerID, "error", err)
			}
		}
		if r.deps.XPSvc != nil {
			if err := r.deps.XPSvc.AddXP(ctx, playerID, score); err != nil {
				slog.Error("ws: AddXP failed", "room", r.id, "player", playerID, "error", err)
			}
		}
		if r.deps.LeaderboardSvc != nil && !vsAI && r.tournament == nil {
			if err := r.deps.LeaderboardSvc.AddTotalScore(ctx, playerID, score); err != nil {
				slog.Error("ws: AddTotalScore failed", "room", r.id, "player", playerID, "error", err)
			}
		}
	}
}

// playersSnapshot returns a copy of the player order under the room lock.
func (r *Room) playersSnapshot() []string {
	r.mu.Lock()
	defer r.mu.Unlock()
	return append([]string(nil), r.playerOrder...)
}

func (r *Room) sendCurrentState(client *Client) {
	// Must be called with r.mu held.
	nextLetter := ""
	if len(r.chain) > 0 {
		nextLetter = string(engine.LastLetter(r.chain[len(r.chain)-1]))
	}
	scoresCopy := make(map[string]int, len(r.scores))
	for k, v := range r.scores {
		scoresCopy[k] = v
	}
	currentTurnID := ""
	if len(r.playerOrder) > r.currentTurn {
		currentTurnID = r.playerOrder[r.currentTurn]
	}
	premium, avatars := r.perkState()
	r.sendTo(client.userID, mustMarshal(outMsg{
		Type: "game_start",
		State: &gameStartState{
			MatchID:           r.id,
			Mode:              r.mode,
			Players:           append([]string{}, r.playerOrder...),
			CurrentTurn:       currentTurnID,
			Chain:             append([]string{}, r.chain...),
			Scores:            scoresCopy,
			NextLetter:        nextLetter,
			TournamentRemainingMS: r.tournament.remainingMS(),
			Premium:           premium,
			Avatars:           avatars,
			Ratings:           r.ratingState(),
			Usernames:         r.usernameState(),
		},
	}))
}

// ---- helpers ----

func (r *Room) currentPlayerID() string {
	if len(r.playerOrder) == 0 {
		return ""
	}
	return r.playerOrder[r.currentTurn]
}

func (r *Room) opponentOf(playerID string) string {
	for _, p := range r.playerOrder {
		if p != playerID {
			return p
		}
	}
	return ""
}

func (r *Room) turnTimerSec() float64 {
	return float64(config.TurnTimerClassicSec)
}

func (r *Room) cancelTimerUpdates() {
	if r.timerUpdateCancel != nil {
		r.timerUpdateCancel()
		r.timerUpdateCancel = nil
	}
}

func (r *Room) broadcast(msg []byte) {
	for _, c := range r.clients {
		if c != nil {
			select {
			case c.send <- msg:
			default:
				slog.Warn("ws: broadcast buffer full, dropping message", "room", r.id)
			}
		}
	}
}

func (r *Room) broadcastExcept(userID string, msg []byte) {
	for uid, c := range r.clients {
		if uid != userID && c != nil {
			select {
			case c.send <- msg:
			default:
			}
		}
	}
}

func (r *Room) sendTo(userID string, msg []byte) {
	if c, ok := r.clients[userID]; ok && c != nil {
		select {
		case c.send <- msg:
		default:
			slog.Warn("ws: sendTo buffer full", "userID", userID)
		}
	}
}

// sendTimerUpdates runs as a goroutine; broadcasts remaining-time every 500 ms
// until the context is cancelled.
func sendTimerUpdates(r *Room, ctx context.Context, playerID string, deadline time.Time) {
	ticker := time.NewTicker(500 * time.Millisecond)
	defer ticker.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
			remaining := time.Until(deadline)
			if remaining < 0 {
				remaining = 0
			}
			r.broadcast(mustMarshal(outMsg{
				Type:        "timer_update",
				PlayerID:    playerID,
				RemainingMs: remaining.Milliseconds(),
			}))
		}
	}
}

func lossReason(err error) string {
	switch {
	case errors.Is(err, engine.ErrTooShort):
		return "too_short"
	case errors.Is(err, engine.ErrWrongLetter):
		return "wrong_letter"
	case errors.Is(err, engine.ErrAlreadyUsed):
		return "already_used"
	case errors.Is(err, engine.ErrNotInDict):
		return "not_in_dictionary"
	case errors.Is(err, engine.ErrInvalidChars):
		return "invalid_characters"
	default:
		return "invalid_word"
	}
}

func mustMarshal(v outMsg) []byte {
	b, _ := json.Marshal(v)
	return b
}

// snapshot returns the room state and how many human clients are connected.
func (r *Room) snapshot() (roomState, int) {
	r.mu.Lock()
	defer r.mu.Unlock()
	humans := 0
	for id, c := range r.clients {
		if c != nil && id != config.SystemAIUserID {
			humans++
		}
	}
	return r.state, humans
}
