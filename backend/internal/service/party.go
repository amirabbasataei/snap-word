package service

import (
	"context"
	"errors"
	"fmt"
	"log/slog"
	"slices"
	"sync"
	"time"

	"github.com/gorilla/websocket"

	"wordchain/backend/internal/config"
	"wordchain/backend/internal/party"
	"wordchain/backend/internal/repository"
)

// ── Ledger ────────────────────────────────────────────────────────────────

// PartyMatchStore is the storage behind the group rooms' money
// (repository.PartyRepository).
type PartyMatchStore interface {
	StartMatch(ctx context.Context, m repository.PartyMatch) (matchID string, short []string, err error)
	FinishMatch(ctx context.Context, r repository.PartyResult) (bool, error)
	AbandonActive(ctx context.Context) (matches, coins int, err error)
}

// PartyLedger is the rooms' party.Ledger. It is separate from PartyService
// because the hub needs it before the service can be built.
type PartyLedger struct{ store PartyMatchStore }

func NewPartyLedger(store PartyMatchStore) *PartyLedger { return &PartyLedger{store: store} }

// StartMatch records the game and takes the fees.
func (l *PartyLedger) StartMatch(ctx context.Context, m party.MatchStart) (string, error) {
	match := repository.PartyMatch{
		Mode: string(m.Mode), Visibility: string(m.Visibility), Code: m.Code, HostID: m.HostID,
		Settings: m.Settings, EntryFee: m.Fee, StartedAt: m.StartedAt,
	}
	for _, p := range m.Players {
		match.Players = append(match.Players, repository.PartySeat{UserID: p.UserID, Seat: p.Seat})
	}
	id, short, err := l.store.StartMatch(ctx, match)
	if err != nil {
		return "", fmt.Errorf("PartyLedger.StartMatch: %w", err)
	}
	if len(short) > 0 {
		return "", &party.CannotPayError{UserIDs: short}
	}
	return id, nil
}

// FinishMatch records the result and pays the prizes, once per match.
func (l *PartyLedger) FinishMatch(ctx context.Context, r party.MatchResult) error {
	result := repository.PartyResult{MatchID: r.MatchID, WinnerID: r.WinnerID, Chain: r.Chain, EndedAt: r.EndedAt}
	for _, p := range r.Players {
		row := repository.PartyPlayerResult{
			UserID: p.UserID, FinalCount: p.Count, OutReason: string(p.Out), Payout: p.Payout,
		}
		if p.Place > 0 {
			place := p.Place
			row.Place = &place
		}
		result.Players = append(result.Players, row)
	}
	paid, err := l.store.FinishMatch(ctx, result)
	if err != nil {
		return fmt.Errorf("PartyLedger.FinishMatch: %w", err)
	}
	if !paid {
		slog.Warn("party: match was not active, nothing paid", "match", r.MatchID)
	}
	return nil
}

// ── Service ───────────────────────────────────────────────────────────────

// PartyUsers reads a player's coin balance (repository.UserRepository).
type PartyUsers interface {
	GetUserByID(ctx context.Context, id string) (*repository.User, error)
}

// PartyFriends lists a player's friends (repository.FriendshipRepository).
type PartyFriends interface {
	GetFriendIDs(ctx context.Context, userID string) ([]string, error)
}

// PartySwitch is the rooms' kill switch (SettingsService).
type PartySwitch interface {
	RoomsEnabled(ctx context.Context) bool
}

// PartyPusher sends a push notification (NotificationService).
type PartyPusher interface {
	SendToUser(ctx context.Context, userID, title, body string) error
}

// PartyServiceDeps are what the group rooms' API needs. Events and Push may be
// nil.
type PartyServiceDeps struct {
	Hub     *party.Hub
	Users   PartyUsers
	Friends PartyFriends
	Switch  PartySwitch
	Events  UserNotifier
	Push    PartyPusher
	Store   PartyMatchStore
}

// PartyService is the REST side of the group rooms «اتاق».
type PartyService struct {
	deps PartyServiceDeps
	now  func() time.Time

	mu       sync.Mutex
	notified map[inviteKey]time.Time
}

type inviteKey struct{ host, friend string }

func NewPartyService(deps PartyServiceDeps) *PartyService {
	return &PartyService{deps: deps, now: time.Now, notified: map[inviteKey]time.Time{}}
}

// Enabled reports whether rooms are switched on.
func (s *PartyService) Enabled(ctx context.Context) bool { return s.deps.Switch.RoomsEnabled(ctx) }

func (s *PartyService) requireEnabled(ctx context.Context) error {
	if !s.Enabled(ctx) {
		return party.ErrRoomsDisabled
	}
	return nil
}

// RecoverAbandoned refunds the matches a previous process left running. Call it
// at start-up, before serving.
func (s *PartyService) RecoverAbandoned(ctx context.Context) error {
	matches, coins, err := s.deps.Store.AbandonActive(ctx)
	if err != nil {
		return fmt.Errorf("RecoverAbandoned: %w", err)
	}
	if matches > 0 {
		slog.Warn("party: refunded matches cut off by a restart", "matches", matches, "coins", coins)
	}
	return nil
}

// PartyRange is a numeric setting's bounds.
type PartyRange struct {
	Min     int `json:"min"`
	Max     int `json:"max"`
	Step    int `json:"step"`
	Default int `json:"default"`
}

// PartyRuleInfo is a letter rule's default.
type PartyRuleInfo struct {
	Letter string `json:"letter"`
	On     bool   `json:"on"`
}

// PartyConfig is everything the app needs to draw the room screens, so it
// hardcodes none of it.
type PartyConfig struct {
	Enabled      bool                     `json:"enabled"`
	Seats        PartyRange               `json:"seats"`
	DefaultMode  string                   `json:"default_mode"`
	FeeOptions   []int                    `json:"fee_options"`
	DefaultFee   int                      `json:"default_fee"`
	TurnSec      PartyRange               `json:"turn_sec"`
	DropMs       []int                    `json:"drop_ms_options"`
	DefaultDrop  int                      `json:"default_drop_ms"`
	FloorSec     PartyRange               `json:"floor_sec"`
	Target       PartyRange               `json:"target"`
	RuleLetters  []string                 `json:"rule_letters"`
	Rules        map[string]PartyRuleInfo `json:"rules"`
	PrizeSplit   []int                    `json:"prize_split"`
	ChooseSec    int                      `json:"choose_sec"`
	Penalty      int                      `json:"timeout_penalty"`
	PlusPenalty  int                      `json:"plus_penalty"`
	PlusLetters  int                      `json:"plus_min_letters"`
	ReconnectSec int                      `json:"reconnect_sec"`
}

// Config is the rooms' tuning (config.Party*) and the kill switch.
func (s *PartyService) Config(ctx context.Context) PartyConfig {
	cfg := PartyConfig{
		Enabled:     s.Enabled(ctx),
		Seats:       PartyRange{config.PartyMinSeats, config.PartyMaxSeats, 1, config.PartyDefaultSeats},
		DefaultMode: config.PartyDefaultMode,
		FeeOptions:  config.PartyFeeOptions,
		DefaultFee:  config.PartyDefaultFee,
		TurnSec:     PartyRange{config.PartyTurnSecMin, config.PartyTurnSecMax, 1, config.PartyTurnSecDefault},
		DropMs:      config.PartyDropMsOptions,
		DefaultDrop: config.PartyDropMsDefault,
		FloorSec:    PartyRange{config.PartyFloorSecMin, config.PartyFloorSecMax, 1, config.PartyFloorSecDefault},
		Target: PartyRange{config.PartyTargetMin, config.PartyTargetMax,
			config.PartyTargetStep, config.PartyTargetDefault},
		Rules:        map[string]PartyRuleInfo{},
		PrizeSplit:   config.PartyPrizeSplit[:],
		ChooseSec:    config.PartyChooseSec,
		Penalty:      config.PartyTimeoutPenalty,
		PlusPenalty:  config.PartyPlusPenalty,
		PlusLetters:  config.PartyPlusMinLetters,
		ReconnectSec: config.PartyReconnectSec,
	}
	for _, letter := range config.PartyRuleLetters {
		cfg.RuleLetters = append(cfg.RuleLetters, string(letter))
	}
	for name, def := range config.PartyRuleDefaults {
		cfg.Rules[name] = PartyRuleInfo{Letter: string(def.Letter), On: def.On}
	}
	return cfg
}

// PartyRoomRef points at a room.
type PartyRoomRef struct {
	RoomID string       `json:"room_id"`
	Code   string       `json:"code"`
	Status party.Status `json:"status"`
}

func roomRef(r *party.Room) *PartyRoomRef {
	return &PartyRoomRef{RoomID: r.ID(), Code: r.Code(), Status: r.Status()}
}

// List returns the open public rooms, and the caller's own room id when they
// are signed in and sit in one.
func (s *PartyService) List(ctx context.Context, userID string) ([]party.Summary, string, error) {
	if err := s.requireEnabled(ctx); err != nil {
		return nil, "", err
	}
	mine := ""
	if r, ok := s.deps.Hub.RoomOf(userID); ok {
		mine = r.ID()
	}
	return s.deps.Hub.PublicRooms(), mine, nil
}

// Mine returns the room the player sits in, or nil. It answers for a seated
// player even while rooms are off, so that a running game can be resumed.
func (s *PartyService) Mine(ctx context.Context, userID string) (*PartyRoomRef, error) {
	if r, ok := s.deps.Hub.RoomOf(userID); ok {
		return roomRef(r), nil
	}
	if err := s.requireEnabled(ctx); err != nil {
		return nil, err
	}
	return nil, nil
}

// canPay is the pre-check of an entry fee; the charge itself is at the start.
func (s *PartyService) canPay(ctx context.Context, userID string, fee int) error {
	if fee == 0 {
		return nil
	}
	user, err := s.deps.Users.GetUserByID(ctx, userID)
	if err != nil {
		return fmt.Errorf("party canPay: %w", err)
	}
	if user.Coins < fee {
		return ErrInsufficientCoins
	}
	return nil
}

// Create opens a room with the caller in it.
func (s *PartyService) Create(ctx context.Context, userID string, settings party.Settings, v party.Visibility) (*PartyRoomRef, error) {
	if err := s.requireEnabled(ctx); err != nil {
		return nil, err
	}
	if err := settings.Validate(); err != nil {
		return nil, err
	}
	if _, ok := s.deps.Hub.RoomOf(userID); ok {
		return nil, party.ErrAlreadyInRoom
	}
	if err := s.canPay(ctx, userID, settings.Fee); err != nil {
		return nil, err
	}
	r, err := s.deps.Hub.Create(ctx, userID, settings, v)
	if err != nil {
		return nil, err
	}
	return roomRef(r), nil
}

// QuickJoin seats the caller in the fullest public room they can pay for.
func (s *PartyService) QuickJoin(ctx context.Context, userID string) (*PartyRoomRef, error) {
	if err := s.requireEnabled(ctx); err != nil {
		return nil, err
	}
	user, err := s.deps.Users.GetUserByID(ctx, userID)
	if err != nil {
		return nil, fmt.Errorf("party QuickJoin: %w", err)
	}
	r, err := s.deps.Hub.QuickJoin(ctx, userID, user.Coins)
	if err != nil {
		return nil, err
	}
	return roomRef(r), nil
}

// Join seats the caller in a room: a public one, or one they were invited to.
func (s *PartyService) Join(ctx context.Context, userID, roomID string) (*PartyRoomRef, error) {
	if err := s.requireEnabled(ctx); err != nil {
		return nil, err
	}
	room, ok := s.deps.Hub.Room(roomID)
	if !ok {
		return nil, party.ErrRoomNotFound
	}
	return s.join(ctx, userID, room)
}

// JoinByCode seats the caller in the room with that code.
func (s *PartyService) JoinByCode(ctx context.Context, userID, code string) (*PartyRoomRef, error) {
	if err := s.requireEnabled(ctx); err != nil {
		return nil, err
	}
	room, ok := s.deps.Hub.RoomByCode(code)
	if !ok {
		return nil, party.ErrRoomNotFound
	}
	return s.join(ctx, userID, room)
}

func (s *PartyService) join(ctx context.Context, userID string, room *party.Room) (*PartyRoomRef, error) {
	mine, seated := s.deps.Hub.RoomOf(userID)
	switch {
	case seated && mine.ID() != room.ID():
		return nil, party.ErrAlreadyInRoom
	case !seated:
		if err := s.canPay(ctx, userID, room.Settings().Fee); err != nil {
			return nil, err
		}
	}
	r, err := s.deps.Hub.Join(ctx, room.ID(), userID)
	if err != nil {
		return nil, err
	}
	return roomRef(r), nil
}

// Invite invites friends of the host to their waiting room and returns those it
// counts as invited. Anyone who is not a friend, or is in the room already, is
// left out; a friend notified a moment ago counts but is not told again.
func (s *PartyService) Invite(ctx context.Context, hostID, roomID string, userIDs []string) ([]string, error) {
	if err := s.requireEnabled(ctx); err != nil {
		return nil, err
	}
	room, ok := s.deps.Hub.Room(roomID)
	if !ok {
		return nil, party.ErrRoomNotFound
	}
	inv, err := room.Invitation(hostID)
	if err != nil {
		return nil, err
	}
	friends, err := s.deps.Friends.GetFriendIDs(ctx, hostID)
	if err != nil {
		return nil, fmt.Errorf("party Invite: %w", err)
	}

	invited := []string{}
	for _, id := range userIDs {
		if !slices.Contains(friends, id) || slices.Contains(inv.Members, id) || slices.Contains(invited, id) {
			continue
		}
		invited = append(invited, id)
		if s.startCooldown(inviteKey{hostID, id}) {
			s.notifyInvite(ctx, id, inv)
		}
	}
	return invited, nil
}

// startCooldown reports whether this friend may be notified now, and if so
// starts their cooldown.
func (s *PartyService) startCooldown(key inviteKey) bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	now := s.now()
	for k, at := range s.notified {
		if now.Sub(at) >= config.PartyInviteCooldownSec*time.Second {
			delete(s.notified, k)
		}
	}
	if _, waiting := s.notified[key]; waiting {
		return false
	}
	s.notified[key] = now
	return true
}

func (s *PartyService) notifyInvite(ctx context.Context, friendID string, inv party.Invitation) {
	if s.deps.Events != nil {
		s.deps.Events.Notify(friendID, "room_invite", map[string]any{
			"room_id":       inv.RoomID,
			"code":          inv.Code,
			"host_username": inv.HostName,
			"mode":          inv.Mode,
			"fee":           inv.Fee,
		})
	}
	if s.deps.Push != nil {
		name := inv.HostName
		if name == "" {
			name = "دوستت"
		}
		if err := s.deps.Push.SendToUser(ctx, friendID, "دعوت به اتاق",
			fmt.Sprintf("%s دعوتت کرده به اتاق", name)); err != nil {
			slog.Warn("party: invitation push failed", "userID", friendID, "error", err)
		}
	}
}

// CanConnect reports whether the player may open the room's socket. The kill
// switch does not count here: a running game has to be reachable.
func (s *PartyService) CanConnect(roomID, userID string) bool {
	r, ok := s.deps.Hub.Room(roomID)
	return ok && r.Has(userID)
}

// Serve runs the room socket until it closes. It owns conn.
func (s *PartyService) Serve(roomID, userID string, conn *websocket.Conn) error {
	err := s.deps.Hub.Serve(roomID, userID, conn)
	if err != nil && !errors.Is(err, party.ErrRoomNotFound) {
		return fmt.Errorf("party Serve: %w", err)
	}
	return err
}
