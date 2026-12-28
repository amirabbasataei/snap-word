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
	for _, b := range m.Bots {
		match.Bots = append(match.Bots, partyBot(b))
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

func partyBot(b party.SeatedBot) repository.PartyBot {
	return repository.PartyBot{ID: b.ID, Name: b.Name, Level: b.Level, Seat: b.Seat}
}

// placePtr is a place as the tables keep it: nil for a player with none.
func placePtr(place int) *int {
	if place == 0 {
		return nil
	}
	return &place
}

// FinishMatch records the result and pays the prizes, once per match.
func (l *PartyLedger) FinishMatch(ctx context.Context, r party.MatchResult) error {
	result := repository.PartyResult{MatchID: r.MatchID, WinnerID: r.WinnerID, Chain: r.Chain, EndedAt: r.EndedAt}
	for _, p := range r.Players {
		result.Players = append(result.Players, repository.PartyPlayerResult{
			UserID: p.UserID, Place: placePtr(p.Place), FinalCount: p.Count, OutReason: string(p.Out), Payout: p.Payout,
		})
	}
	for _, b := range r.Bots {
		row := partyBot(b.SeatedBot)
		row.Place, row.FinalCount, row.OutReason = placePtr(b.Place), b.Count, string(b.Out)
		result.Bots = append(result.Bots, row)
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

// PartyPusher sends a push notification that opens an in-app page
// (NotificationService).
type PartyPusher interface {
	SendToUserRoute(ctx context.Context, userID, title, body, route string) error
}

// PartyPresence counts a player's open event sockets: the app holds one only
// while it is on screen (ws.UserHub).
type PartyPresence interface {
	Connected(userID string) int
}

// PartyServiceDeps are what the group rooms' API needs. Events, Push and
// Presence may be nil.
type PartyServiceDeps struct {
	Hub      *party.Hub
	Users    PartyUsers
	Friends  PartyFriends
	Switch   PartySwitch
	Events   UserNotifier
	Push     PartyPusher
	Presence PartyPresence
	Store    PartyMatchStore
}

// The pages a room push opens. Both are safe from anywhere in the app: the Rooms
// tab offers the way back into the room, the messages page has the invitations.
const (
	partyPushRoute       = "/rooms"
	partyInvitePushRoute = "/messages"
)

// PartyService is the REST side of the group rooms «اتاق».
type PartyService struct {
	deps PartyServiceDeps
	now  func() time.Time

	mu       sync.Mutex
	notified map[any]time.Time // what was said → when it may be said again
	// invites wait for friends whose app was closed: friend → room → who invited.
	invites map[string]map[string]string
}

// The keys of notified.
type (
	inviteKey struct{ host, friend string }
	joinKey   struct {
		room, player string
		full         bool
	}
	awaitKey struct{ room, player string }
)

func NewPartyService(deps PartyServiceDeps) *PartyService {
	return &PartyService{deps: deps, now: time.Now, notified: map[any]time.Time{}, invites: map[string]map[string]string{}}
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
	// BotLevels are the bots a host can fill free seats with. An app that finds
	// none here (an older server) does not offer them.
	BotLevels []string `json:"bot_levels"`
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
		BotLevels:    config.PartyBotLevelNames,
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
	if r, ok := s.deps.Hub.RoomOf(userID); ok && !r.Away(userID) {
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
	here := seated && mine.ID() == room.ID()
	switch {
	case seated && !here && !mine.Away(userID):
		return nil, party.ErrAlreadyInRoom
	case !here:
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
		if s.startCooldown(inviteKey{hostID, id}, config.PartyInviteCooldownSec*time.Second) {
			s.notifyInvite(ctx, hostID, id, inv)
		}
	}
	return invited, nil
}

// startCooldown reports whether key may be said now, and if so keeps it quiet
// for d.
func (s *PartyService) startCooldown(key any, d time.Duration) bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	now := s.now()
	for k, until := range s.notified {
		if !now.Before(until) {
			delete(s.notified, k)
		}
	}
	if _, waiting := s.notified[key]; waiting {
		return false
	}
	s.notified[key] = now.Add(d)
	return true
}

func (s *PartyService) appOpen(userID string) bool {
	return s.deps.Presence != nil && s.deps.Presence.Connected(userID) > 0
}

func (s *PartyService) notifyInvite(ctx context.Context, hostID, friendID string, inv party.Invitation) {
	if s.appOpen(friendID) {
		s.sendInvite(friendID, inv)
	} else {
		s.keepInvite(hostID, friendID, inv.RoomID)
	}
	if s.deps.Push != nil {
		// The title is how the app recognises this push (PartyCopy.invitePushTitle).
		if err := s.deps.Push.SendToUserRoute(ctx, friendID, "دعوت به اتاق",
			fmt.Sprintf("%s دعوتت کرده به اتاق", nameOr(inv.HostName, "دوستت")), partyInvitePushRoute); err != nil {
			slog.Warn("party: invitation push failed", "userID", friendID, "error", err)
		}
	}
}

func (s *PartyService) sendInvite(friendID string, inv party.Invitation) {
	if s.deps.Events == nil {
		return
	}
	s.deps.Events.Notify(friendID, "room_invite", map[string]any{
		"room_id":       inv.RoomID,
		"code":          inv.Code,
		"host_username": inv.HostName,
		"mode":          inv.Mode,
		"fee":           inv.Fee,
	})
}

// keepInvite holds an invitation until the friend opens the app: the event
// socket keeps no queue, and the push alone has no way into a private room.
func (s *PartyService) keepInvite(hostID, friendID, roomID string) {
	s.mu.Lock()
	defer s.mu.Unlock()
	for friend, rooms := range s.invites { // forget the rooms that are gone
		for id := range rooms {
			if _, ok := s.deps.Hub.Room(id); !ok {
				delete(rooms, id)
			}
		}
		if len(rooms) == 0 {
			delete(s.invites, friend)
		}
	}
	if s.invites[friendID] == nil {
		s.invites[friendID] = map[string]string{}
	}
	s.invites[friendID][roomID] = hostID
}

// DeliverInvites sends a player who has just opened the app the invitations that
// came while it was closed, as far as their rooms are still waiting.
func (s *PartyService) DeliverInvites(userID string) {
	s.mu.Lock()
	waiting := s.invites[userID]
	delete(s.invites, userID)
	s.mu.Unlock()
	for roomID, hostID := range waiting {
		room, ok := s.deps.Hub.Room(roomID)
		if !ok {
			continue
		}
		if inv, ok := room.InvitationFrom(hostID); ok && !slices.Contains(inv.Members, userID) {
			s.sendInvite(userID, inv)
		}
	}
}

// Announce pushes what happened in a waiting room to those of its players who are
// not looking at it. It is the hub's party.Deps.Notify.
func (s *PartyService) Announce(n party.Notice) {
	if s.deps.Push == nil {
		return
	}
	full := n.Taken >= n.Seats
	if n.Kind == party.NoticeJoined &&
		!s.startCooldown(joinKey{n.RoomID, n.ByID, full}, config.PartyJoinNoticeMin*time.Minute) {
		return
	}
	title, body := partyNoticeText(n, full)
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	for _, to := range n.To {
		// A phone can keep the room's socket for a while after the app has gone to
		// the background; the event socket is closed at once.
		if to.InRoom && s.appOpen(to.UserID) {
			continue
		}
		if n.Kind == party.NoticeAwaited &&
			!s.startCooldown(awaitKey{n.RoomID, to.UserID}, config.PartyAwaitNoticeSec*time.Second) {
			continue
		}
		if err := s.deps.Push.SendToUserRoute(ctx, to.UserID, title, body, partyPushRoute); err != nil {
			slog.Warn("party: room push failed", "kind", n.Kind, "userID", to.UserID, "error", err)
		}
	}
}

func partyNoticeText(n party.Notice, full bool) (title, body string) {
	name := nameOr(n.ByName, "یه نفر")
	switch {
	case n.Kind == party.NoticeAwaited:
		return "توی اتاق منتظرتن!", fmt.Sprintf("%s می‌خواد بازی رو شروع کنه. زود بیا", name)
	case n.Kind == party.NoticeStartedWithout:
		return "بازی بدون تو شروع شد", "توی اتاق نبودی و بازی شروع شد. سکه‌ای ازت کم نشد"
	case n.Kind == party.NoticeSeatTaken:
		return "جات توی اتاق پر شد", "خیلی وقت بود نبودی، جات رسید به یکی دیگه"
	case full:
		return "اتاق پر شد!", fmt.Sprintf("%s هم اومد. بیا تا بازی شروع بشه", name)
	}
	return "یکی اومد توی اتاق", fmt.Sprintf("%s اومد. الان %s نفر از %s نفرید", name, faNum(n.Taken), faNum(n.Seats))
}

func nameOr(name, other string) string {
	if name == "" {
		return other
	}
	return name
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
