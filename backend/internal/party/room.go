package party

import (
	"context"
	"encoding/json"
	"errors"
	"log/slog"
	"maps"
	"slices"
	"sync"
	"time"

	"wordchain/backend/internal/chat"
	"wordchain/backend/internal/config"
	"wordchain/backend/internal/engine"
)

// Visibility says whether a room is listed or only reached by code/invitation.
type Visibility string

const (
	VisibilityPublic  Visibility = "public"
	VisibilityPrivate Visibility = "private"
)

// Status is where a room is in its life.
type Status string

const (
	StatusWaiting  Status = "waiting"  // taking seats
	StatusActive   Status = "active"   // a game is running
	StatusFinished Status = "finished" // on the result screen, a rematch possible
	statusClosed   Status = "closed"   // gone from the hub
)

// clone copies the settings so that nobody shares the letters map.
func (s Settings) clone() Settings {
	s.Letters = maps.Clone(s.Letters)
	return s
}

// Profile is what a seat shows about its player.
type Profile struct {
	ID       string
	Username string
	AvatarID string
	Premium  bool
}

// member is somebody who belongs to the room: seated, or, after a game, looking
// at its result. A member without a connection is on a grace timer. When it runs
// out in a waiting room they keep their seat as «away» (the app is closed, they
// are told when somebody comes); everywhere else they are out.
type member struct {
	Profile
	bot      string // a bot's level, "" for a person
	client   *client
	seated   bool // has a seat in the waiting room or in the running game
	entered  bool // has opened the room's socket at least once
	away     bool // seated in a waiting room, gone for longer than the grace
	awayAt   time.Time
	order    int // when the seat was taken: seat order, and who hosts next
	grace    Timer
	graceSeq int
}

// Room is one group room: a state machine over the rules (Game), its timers and
// its sockets. mu guards everything below it. The hub's lock may be taken while
// mu is held, never the other way round. Sends only write to buffered channels.
type Room struct {
	id, code   string
	visibility Visibility
	settings   Settings
	createdAt  time.Time
	hub        *Hub

	mu      sync.Mutex
	status  Status
	members []*member
	hostID  string // whose room it is; see actingHost
	joinSeq int

	game    *Game              // running or just finished; nil while waiting
	matchID string             // of the running game in the ledger, "" once paid
	roster  map[string]Profile // the game's players, kept after they leave
	playing map[string]bool    // the players this room marked as «playing»

	// Stale timer calls are recognised by their sequence number.
	turnSeq   int
	turnTimer Timer
	tickTimer Timer
	armedFor  time.Time
	botTurn   int // the turn of the game armBot has dealt with
	botTimer  Timer
	idleSeq   int
	idleTimer Timer
	idleAt    time.Time // when idleTimer fires
	fullAt    time.Time // since when people fill a waiting room; zero = they do not
	countSeq  int
	countdown Timer
	countAt   time.Time

	tauntCount map[string]int
	tauntLast  map[string]time.Time
	rejectedAt time.Time // the last rejected word told to everyone
}

// ID is the room's id.
func (r *Room) ID() string { return r.id }

// Code is the room's join code.
func (r *Room) Code() string { return r.code }

// Visibility says whether the room is public.
func (r *Room) Visibility() Visibility { return r.visibility }

// Settings returns the room's settings.
func (r *Room) Settings() Settings { return r.settings.clone() }

// Status returns where the room is in its life.
func (r *Room) Status() Status {
	r.mu.Lock()
	defer r.mu.Unlock()
	return r.status
}

// Has reports whether userID belongs to the room and may open its socket.
func (r *Room) Has(userID string) bool {
	r.mu.Lock()
	defer r.mu.Unlock()
	return r.status != statusClosed && r.find(userID) != nil
}

// ── Members ───────────────────────────────────────────────────────────────

func (r *Room) find(userID string) *member {
	for _, m := range r.members {
		if m.ID == userID {
			return m
		}
	}
	return nil
}

func (r *Room) seatedInOrder() []*member {
	var out []*member
	for _, m := range r.members {
		if m.seated {
			out = append(out, m)
		}
	}
	slices.SortFunc(out, func(a, b *member) int { return a.order - b.order })
	return out
}

func (r *Room) allSeatedConnected() bool {
	for _, m := range r.members {
		if m.seated && !m.isBot() && m.client == nil {
			return false
		}
	}
	return true
}

// actingHost is who may start: the room's host while they have a seat and are
// around, else the longest seated player who is (the host is away, or has not
// tapped «دوباره» yet). With everybody away it stays the host's.
func (r *Room) actingHost() string {
	host := r.find(r.hostID)
	if host != nil && host.seated && !host.away {
		return host.ID
	}
	seated := r.seatedHumans()
	for _, m := range seated {
		if !m.away {
			return m.ID
		}
	}
	if (host == nil || !host.seated) && len(seated) > 0 {
		return seated[0].ID
	}
	return r.hostID
}

// overdue is the guest who has been away the longest in a room that has been full
// for a while, so that absent players do not block it for a day; nil if none.
func (r *Room) overdue() *member {
	const wait = config.PartyAwaySeatMin * time.Minute
	now := r.hub.deps.Timing.Now()
	if r.fullAt.IsZero() || now.Sub(r.fullAt) < wait {
		return nil
	}
	var out *member
	for _, m := range r.members {
		if !m.seated || !m.away || m.ID == r.hostID || now.Sub(m.awayAt) < wait {
			continue
		}
		if out == nil || m.awayAt.Before(out.awayAt) {
			out = m
		}
	}
	return out
}

// seatError is why userID cannot sit down here, or nil (also when they have).
func (r *Room) seatError(userID string) error {
	if r.status == statusClosed {
		return ErrRoomNotFound
	}
	if m := r.find(userID); m != nil && (m.seated || r.status == StatusActive) {
		return nil
	}
	if r.status != StatusWaiting {
		return ErrRoomStarted
	}
	if !r.seatToHave() {
		return ErrRoomFull
	}
	return nil
}

// seatToHave reports whether a newcomer finds a seat: a free one, a bot's, or
// one whose player has been away for too long.
func (r *Room) seatToHave() bool {
	return len(r.seatedHumans()) < r.settings.Seats || r.overdue() != nil
}

// canSeat is seatError for the hub.
func (r *Room) canSeat(userID string) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	return r.seatError(userID)
}

// Away reports whether the player only holds a seat here without being around:
// they may sit down elsewhere, which gives it up.
func (r *Room) Away(userID string) bool {
	r.mu.Lock()
	defer r.mu.Unlock()
	m := r.find(userID)
	return r.status == StatusWaiting && m != nil && m.away
}

// leaveIfAway gives up such a seat.
func (r *Room) leaveIfAway(userID string) {
	r.mu.Lock()
	defer r.mu.Unlock()
	if m := r.find(userID); r.status == StatusWaiting && m != nil && m.away {
		r.depart(m)
	}
}

// takeSeat seats userID while the room is waiting. The hub has claimed the
// membership already. Somebody who already belongs keeps their place.
func (r *Room) takeSeat(p Profile) error {
	r.mu.Lock()
	defer r.mu.Unlock()

	if err := r.seatError(p.ID); err != nil {
		return err
	}
	m := r.find(p.ID)
	if m != nil && (m.seated || r.status == StatusActive) {
		return nil
	}
	if len(r.seatedInOrder()) < r.settings.Seats {
		// a free one
	} else if bot := r.spareBot(); bot != nil {
		r.remove(bot)
	} else {
		lost := r.overdue()
		r.notify(NoticeSeatTaken, nil, lost)
		r.remove(lost)
		r.fullAt = time.Time{} // it is full anew with the newcomer
	}
	if m == nil {
		m = &member{Profile: p}
		r.members = append(r.members, m)
		r.startGrace(m) // the seat is freed if the socket never opens
	}
	r.joinSeq++
	m.seated, m.order = true, r.joinSeq
	if r.hostID == "" {
		r.hostID = m.ID
	}
	slog.Info("party: player seated", "room", r.id, "userID", m.ID)
	r.startIdle(config.PartyWaitTimeoutMin * time.Minute) // the room is alive
	r.seatsChanged()
	r.announceSeat(m)
	return nil
}

// announceSeat tells the others in the room that m sat down.
func (r *Room) announceSeat(m *member) {
	var others []*member
	for _, o := range r.seatedHumans() {
		if o != m {
			others = append(others, o)
		}
	}
	r.notify(NoticeJoined, m, others...)
}

// notify hands a notice to the server, off the room's lock.
func (r *Room) notify(kind NoticeKind, by *member, to ...*member) {
	send := r.hub.deps.Notify
	if send == nil || len(to) == 0 {
		return
	}
	n := Notice{Kind: kind, RoomID: r.id, Taken: len(r.seatedHumans()), Seats: r.settings.Seats}
	if by != nil {
		n.ByID, n.ByName = by.ID, by.Username
	}
	for _, m := range to {
		n.To = append(n.To, NoticeTo{UserID: m.ID, InRoom: m.client != nil})
	}
	go send(n)
}

// release gives up the player's «one room» slot and their «playing» presence.
func (r *Room) release(m *member) {
	r.hub.release(m.ID, r.id)
	r.setPlaying(m.ID, false)
}

// remove takes a member out for good and closes their connection, after what is
// already queued for it. It does not touch the game.
func (r *Room) remove(m *member) {
	i := slices.Index(r.members, m)
	if i < 0 {
		return
	}
	r.members = slices.Delete(r.members, i, i+1)
	m.graceSeq++
	stopTimer(m.grace)
	r.release(m) // before the close: whoever sees it may sit elsewhere
	if m.client != nil {
		m.client.close()
		m.client = nil
	}
	if r.hostID == m.ID {
		r.hostID = ""
		if seated := r.seatedHumans(); len(seated) > 0 {
			r.hostID = seated[0].ID
		} else if i := slices.IndexFunc(r.members, func(m *member) bool { return !m.isBot() }); i >= 0 {
			r.hostID = r.members[i].ID
		}
	}
}

// depart is a member leaving: by choice, or by not coming back in time.
func (r *Room) depart(m *member) {
	slog.Info("party: player left", "room", r.id, "userID", m.ID, "status", r.status)
	r.remove(m)
	switch r.status {
	case StatusWaiting:
		r.seatsChanged()
	case StatusActive:
		// Nothing happens for a player who is already out of the game.
		if events := r.game.Leave(m.ID); len(events) > 0 {
			r.apply(events)
		}
	case StatusFinished:
		if !r.hasHumans() {
			r.shut("")
		}
	}
}

// seatsChanged follows every change to a waiting room.
func (r *Room) seatsChanged() {
	humans := len(r.seatedHumans())
	if humans == 0 {
		r.shut(closedHostGone)
		return
	}
	if humans < r.settings.Seats {
		r.fullAt = time.Time{}
	} else if r.fullAt.IsZero() {
		r.fullAt = r.hub.deps.Timing.Now()
	}
	r.updateCountdown()
	r.broadcastState()
	r.hub.changed(r.visibility)
	r.save()
}

func (r *Room) setPlaying(userID string, playing bool) {
	if r.playing[userID] == playing {
		return
	}
	if playing {
		r.playing[userID] = true
	} else {
		delete(r.playing, userID)
	}
	if t := r.hub.deps.Playing; t != nil {
		t.SetPlaying(userID, playing)
	}
}

// ── Connections ───────────────────────────────────────────────────────────

// connect attaches a socket to a member. A new one replaces the old one.
func (r *Room) connect(c *client) error {
	r.mu.Lock()
	defer r.mu.Unlock()

	m := r.find(c.userID)
	if r.status == statusClosed || m == nil {
		return ErrRoomNotFound
	}
	if m.client != nil {
		// Told why, or a second device would keep taking the socket back.
		r.sendTo(m, outMsg{Type: msgError, Code: codeReplaced})
		m.client.close()
	}
	wasAway := m.away
	m.client, m.entered, m.away = c, true, false
	m.graceSeq++
	stopTimer(m.grace)
	slog.Info("party: player connected", "room", r.id, "userID", c.userID)

	if r.status == StatusWaiting {
		r.updateCountdown()
		r.broadcastState()
		if wasAway {
			r.hub.changed(r.visibility) // rooms with somebody around are listed first
		}
		return nil
	}
	r.sendTo(m, outMsg{Type: msgRoomState, State: r.snapshot()})
	return nil
}

// disconnect starts the reconnect grace of the member whose socket ended.
func (r *Room) disconnect(c *client) {
	r.mu.Lock()
	defer r.mu.Unlock()

	if r.status == statusClosed {
		return
	}
	m := r.find(c.userID)
	if m == nil || m.client != c { // already removed, or replaced by a reconnect
		return
	}
	m.client = nil
	slog.Info("party: player disconnected", "room", r.id, "userID", c.userID)
	r.startGrace(m)
	if r.status == StatusWaiting {
		r.updateCountdown()
		r.broadcastState()
	}
}

func (r *Room) startGrace(m *member) {
	m.graceSeq++
	seq := m.graceSeq
	stopTimer(m.grace)
	m.grace = r.hub.deps.Timing.AfterFunc(config.PartyReconnectSec*time.Second, func() {
		r.mu.Lock()
		defer r.mu.Unlock()
		if r.status == statusClosed || m.graceSeq != seq || m.client != nil || r.find(m.ID) != m {
			return
		}
		// Whoever has been in the waiting room keeps the seat while the app is
		// closed; a seat whose socket never opened was never really taken.
		if r.status == StatusWaiting && m.seated && m.entered {
			slog.Info("party: player away", "room", r.id, "userID", m.ID)
			m.away, m.awayAt = true, r.hub.deps.Timing.Now()
			r.seatsChanged() // the host may be somebody else now
			return
		}
		r.depart(m)
	})
}

// ── Messages from players ─────────────────────────────────────────────────

func (r *Room) handle(c *client, raw []byte) {
	var msg inMsg
	if err := json.Unmarshal(raw, &msg); err != nil {
		slog.Warn("party: malformed message", "userID", c.userID, "error", err)
		return
	}
	switch msg.Type { // these look something up before locking
	case "send_taunt":
		r.taunt(c, msg.Taunt)
		return
	case "send_message":
		r.message(c, msg.Text)
		return
	}

	r.mu.Lock()
	defer r.mu.Unlock()

	m := r.find(c.userID)
	if m == nil || m.client != c {
		return
	}
	switch msg.Type {
	case "ping":
		r.sendTo(m, outMsg{Type: msgPong})
	case "leave":
		r.depart(m)
	case "start":
		if err := r.hostStart(m); err != nil {
			r.sendTo(m, outMsg{Type: msgError, Code: err.Error()})
		}
	case "rematch":
		if err := r.rematch(m); err != nil {
			r.sendTo(m, outMsg{Type: msgError, Code: err.Error()})
		}
	case "add_bots":
		if err := r.addBots(m, msg.Level); err != nil {
			r.sendTo(m, outMsg{Type: msgError, Code: err.Error()})
		}
	case "remove_bot":
		if err := r.removeBot(m, msg.PlayerID); err != nil {
			r.sendTo(m, outMsg{Type: msgError, Code: err.Error()})
		}
	case "submit_word":
		r.submit(m, msg.Word)
	case "choose_next":
		r.choose(m, msg.PlayerID)
	default:
		slog.Warn("party: unknown message type", "type", msg.Type, "userID", c.userID)
	}
}

// submit plays a word. Out of turn (and during a pick) it is ignored.
func (r *Room) submit(m *member, word string) {
	if r.status != StatusActive {
		return
	}
	events, err := r.game.Submit(m.ID, word)
	switch {
	case err == nil:
	case err == ErrTimeUp: // the timer has not fired yet
		events = r.game.Expire()
	default:
		return
	}
	r.apply(events)
}

func (r *Room) choose(m *member, targetID string) {
	if r.status != StatusActive {
		return
	}
	events, err := r.game.Choose(m.ID, targetID)
	switch {
	case err == nil:
	case err == ErrTimeUp:
		events = r.game.Expire()
	default:
		return
	}
	r.apply(events)
}

// taunt relays a preset taunt; they are free for everybody.
func (r *Room) taunt(c *client, id string) {
	lookup := r.hub.deps.Taunts
	if lookup == nil {
		return
	}
	ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
	text, known := lookup.TauntText(ctx, id)
	cancel()
	if !known {
		slog.Warn("party: unknown taunt", "taunt", id, "userID", c.userID)
		return
	}
	r.relay(c, outMsg{Type: msgTaunt, Taunt: id, Text: text}, true)
}

// message relays what a subscriber wrote and stores it. It goes out as a `taunt`,
// which every version of the app can show.
func (r *Room) message(c *client, raw string) {
	text, err := chat.Clean(raw)
	if err != nil {
		slog.Warn("party: message dropped", "userID", c.userID, "error", err)
		return
	}
	premium := false
	if perks := r.hub.deps.Perks; perks != nil { // asked now: it may be new, or over
		ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
		found, err := perks.GetPerks(ctx, []string{c.userID})
		cancel()
		if err != nil {
			slog.Error("party: message perk lookup failed", "userID", c.userID, "error", err)
			return
		}
		premium = found[c.userID].Premium
	}
	out := outMsg{Type: msgTaunt, Taunt: config.CustomTauntID, Text: text, Custom: true}
	matchID, sent := r.relay(c, out, premium)
	if !sent || r.hub.deps.Messages == nil {
		return
	}
	ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
	defer cancel()
	if err := r.hub.deps.Messages.RecordRoomMessage(ctx, matchID, c.userID, text); err != nil {
		slog.Error("party: storing message failed", "room", r.id, "userID", c.userID, "error", err)
	}
}

// relay sends out, from c, to the room during a game: from anybody still in it,
// eliminated players included. Taunts and messages share the 1v1 cooldown and
// cap. It reports whether it went out, and in which match.
func (r *Room) relay(c *client, out outMsg, allowed bool) (matchID string, sent bool) {
	r.mu.Lock()
	defer r.mu.Unlock()

	m := r.find(c.userID)
	if m == nil || m.client != c || r.status != StatusActive {
		return "", false
	}
	if !allowed {
		r.sendTo(m, outMsg{Type: msgTauntRejected, Reason: reasonPremiumRequired})
		return "", false
	}
	now := r.hub.deps.Timing.Now()
	last, before := r.tauntLast[m.ID]
	if (before && now.Sub(last) < config.TauntCooldownSec*time.Second) ||
		r.tauntCount[m.ID] >= config.TauntMaxPerMatch {
		r.sendTo(m, outMsg{Type: msgTauntRejected, Reason: reasonRateLimited})
		return "", false
	}
	r.tauntLast[m.ID] = now
	r.tauntCount[m.ID]++
	out.PlayerID = m.ID
	r.broadcast(out)
	return r.matchID, true
}

// ── Game lifecycle ────────────────────────────────────────────────────────

func (r *Room) hostStart(m *member) error {
	if r.status != StatusWaiting {
		return nil
	}
	if m.ID != r.actingHost() {
		return ErrNotRoomHost
	}
	seated := r.seatedInOrder()
	if len(seated) < config.PartyMinSeats {
		return ErrNotEnoughPlayers
	}
	// Nobody is put into (and charged for) a game while they are away: one who
	// has just dropped is waited for, the game starts without the others if
	// enough are left, else they are called.
	var away []*member
	for _, m := range seated {
		switch {
		case m.isBot() || m.client != nil:
		case m.away:
			away = append(away, m)
		default:
			return ErrPlayersNotReady
		}
	}
	if len(seated)-len(away) < config.PartyMinSeats {
		r.notify(NoticeAwaited, m, away...)
		return ErrPlayersNotReady
	}
	for _, a := range away {
		a.seated = false // begin drops whoever has no seat
	}
	r.begin()
	switch r.status {
	case StatusActive:
		r.notify(NoticeStartedWithout, nil, away...)
	case StatusWaiting: // it could not start after all: their seats are still theirs
		if len(away) > 0 {
			for _, a := range away {
				a.seated = true
			}
			r.seatsChanged()
		}
	}
	return nil
}

// updateCountdown runs the auto start of a room full of connected people. With a
// bot in it the host starts: somebody real may still take that seat.
func (r *Room) updateCountdown() {
	ready := r.status == StatusWaiting &&
		len(r.seatedHumans()) == r.settings.Seats && r.allSeatedConnected()
	if !ready {
		r.stopCountdown()
		return
	}
	if r.countdown != nil {
		return
	}
	r.countSeq++
	seq := r.countSeq
	wait := config.PartyStartCountdownSec * time.Second
	r.countAt = r.hub.deps.Timing.Now().Add(wait)
	r.countdown = r.hub.deps.Timing.AfterFunc(wait, func() {
		r.mu.Lock()
		defer r.mu.Unlock()
		if r.countSeq != seq || r.status != StatusWaiting {
			return
		}
		r.begin()
	})
}

func (r *Room) stopCountdown() {
	r.countSeq++
	stopTimer(r.countdown)
	r.countdown = nil
}

// begin starts a game with the seated players: it takes their fees, then deals.
func (r *Room) begin() {
	r.stopCountdown()
	if !r.hub.enabled() {
		r.shut(closedDisabled)
		return
	}

	// A seated player may have gone into a 1v1 match meanwhile.
	if duel := r.hub.deps.Duel; duel != nil {
		for _, m := range r.seatedHumans() {
			if duel.InDuel(m.ID) {
				r.sendTo(m, outMsg{Type: msgError, Code: ErrAlreadyInRoom.Error()})
				r.remove(m)
			}
		}
	}

	var (
		game    *Game
		events  []Event
		ids     []string
		bots    []string
		roster  map[string]Profile
		matchID string
	)
	for { // again without whoever turns out to be unable to pay
		seated := r.seatedInOrder()
		if len(seated) < config.PartyMinSeats || len(r.seatedHumans()) == 0 {
			r.seatsChanged()
			return
		}
		ids, bots = make([]string, len(seated)), nil
		roster = make(map[string]Profile, len(seated))
		for i, m := range seated {
			ids[i] = m.ID
			roster[m.ID] = m.Profile
			if m.isBot() {
				bots = append(bots, m.ID)
			}
		}
		var err error
		game, events, err = NewGame(r.settings, ids, r.hub.deps.Timing.Now, r.hub.deps.Rng, bots...)
		if err != nil {
			slog.Error("party: start failed", "room", r.id, "error", err)
			return
		}
		matchID, err = r.record(game)
		if err == nil {
			break
		}
		var short *CannotPayError
		if errors.As(err, &short) && r.dropUnpaid(short.UserIDs) {
			continue
		}
		slog.Error("party: recording the game failed", "room", r.id, "error", err)
		if host := r.find(r.actingHost()); host != nil {
			r.sendTo(host, outMsg{Type: msgError, Code: codeInternal})
		}
		r.broadcastState()
		return
	}
	// After a rematch, whoever did not tap «دوباره» is dropped.
	for _, m := range slices.Clone(r.members) {
		if !m.seated {
			r.sendTo(m, outMsg{Type: msgRoomClosed, Reason: closedGameStarted})
			r.remove(m)
		}
	}

	r.status, r.game, r.roster, r.matchID = StatusActive, game, roster, matchID
	r.tauntCount, r.tauntLast = map[string]int{}, map[string]time.Time{}
	r.rejectedAt = time.Time{}
	r.botTurn = 0
	r.stopIdle()
	for _, m := range r.seatedHumans() {
		r.setPlaying(m.ID, true)
	}
	r.save() // a running game is not kept: its fees go back after a restart
	slog.Info("party: game started", "room", r.id, "players", len(ids), "bots", len(bots), "mode", r.settings.Mode)

	r.armBot()
	r.armTurn() // before anyone can react to the messages
	r.broadcast(outMsg{Type: msgGameStart, State: r.snapshot()})
	for _, e := range events {
		r.emit(e)
	}
	r.hub.changed(r.visibility)
}

// apply follows every change of the running game. The room's own state (who is
// gone, the next timer) is settled first, so that nobody can act on a message
// before the server has caught up with it.
func (r *Room) apply(events []Event) {
	var gone []*member // left or AFK; an eliminated player stays to watch
	for _, e := range events {
		if e.Type != EventPlayerOut || OutReason(e.Reason) == OutTimeout {
			continue
		}
		if m := r.find(e.PlayerID); m != nil {
			r.release(m)
			gone = append(gone, m)
		}
	}
	if r.game.Over() {
		r.finishGame()
	}
	r.armBot()
	r.armTurn()
	for _, e := range events {
		r.emit(e)
	}
	for _, m := range gone {
		r.remove(m)
	}
	if r.status == StatusFinished && !r.hasHumans() {
		r.shut("")
	}
}

// finishGame turns the room into its result screen. The players are free to sit
// elsewhere from here on; a rematch takes the membership again.
func (r *Room) finishGame() {
	r.status = StatusFinished
	ids := make([]string, 0, len(r.roster))
	for _, p := range r.game.Players() {
		if !p.Bot { // every person who started, whoever left included
			ids = append(ids, p.ID)
		}
	}
	r.settle()
	for _, m := range r.members {
		m.seated = false
		r.release(m)
	}
	r.startIdle(config.PartyResultTimeoutSec * time.Second)
	slog.Info("party: game over", "room", r.id)
	go r.recordStreaks(ids)
}

// recordStreaks counts the game toward the daily streak. Runs off the lock.
func (r *Room) recordStreaks(userIDs []string) {
	streak := r.hub.deps.Streak
	if streak == nil {
		return
	}
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	now := r.hub.deps.Timing.Now().UTC()
	for _, id := range userIDs {
		if err := streak.RecordGamePlayed(ctx, id, now); err != nil {
			slog.Error("party: RecordGamePlayed failed", "room", r.id, "player", id, "error", err)
		}
	}
}

// rematch seats a member of the last game again. The first one puts the room
// back into waiting, with the same settings and host.
func (r *Room) rematch(m *member) error {
	if m.seated || (r.status != StatusFinished && r.status != StatusWaiting) {
		return nil
	}
	if !r.hub.enabled() {
		return ErrRoomsDisabled
	}
	if r.status == StatusWaiting && len(r.seatedHumans()) >= r.settings.Seats {
		return ErrRoomFull
	}
	if duel := r.hub.deps.Duel; duel != nil && duel.InDuel(m.ID) {
		return ErrAlreadyInRoom
	}
	if _, err := r.hub.claim(m.ID, r.id); err != nil {
		return err
	}
	if r.status == StatusFinished {
		r.status, r.game, r.roster = StatusWaiting, nil, nil
		r.startIdle(config.PartyWaitTimeoutMin * time.Minute)
		for _, b := range r.members { // the bots play again
			if b.isBot() {
				r.joinSeq++
				b.seated, b.order = true, r.joinSeq
			}
		}
	}
	if len(r.seatedInOrder()) >= r.settings.Seats { // it filled up with newcomers
		r.remove(r.spareBot())
	}
	r.joinSeq++
	m.seated, m.order = true, r.joinSeq
	r.seatsChanged()
	r.announceSeat(m)
	return nil
}

// ── Timers ────────────────────────────────────────────────────────────────

func stopTimer(t Timer) {
	if t != nil {
		t.Stop()
	}
}

// armTurn makes the turn timer match the game's deadline.
func (r *Room) armTurn() {
	if r.status != StatusActive {
		r.stopTurn()
		return
	}
	deadline := r.game.Deadline()
	if r.turnTimer != nil && deadline.Equal(r.armedFor) {
		return
	}
	r.stopTurn()
	r.armedFor = deadline
	seq := r.turnSeq
	r.turnTimer = r.hub.deps.Timing.AfterFunc(deadline.Sub(r.hub.deps.Timing.Now()), func() {
		r.expire(seq)
	})
	r.armTick(seq)
}

func (r *Room) stopTurn() {
	r.turnSeq++
	stopTimer(r.turnTimer)
	stopTimer(r.tickTimer)
	r.turnTimer, r.tickTimer = nil, nil
}

func (r *Room) expire(seq int) {
	r.mu.Lock()
	defer r.mu.Unlock()
	if r.turnSeq != seq || r.status != StatusActive {
		return
	}
	events := r.game.Expire()
	if len(events) == 0 { // fired early: arm again
		r.turnTimer = nil
		r.armTurn()
		return
	}
	r.apply(events)
}

// armTick schedules the next timer_update of the turn.
func (r *Room) armTick(seq int) {
	r.tickTimer = r.hub.deps.Timing.AfterFunc(config.PartyTimerUpdateMs*time.Millisecond, func() {
		r.mu.Lock()
		defer r.mu.Unlock()
		if r.turnSeq != seq || r.status != StatusActive {
			return
		}
		left := r.armedFor.Sub(r.hub.deps.Timing.Now())
		if left <= 0 {
			return
		}
		r.broadcast(outMsg{Type: msgTimerUpdate, PlayerID: r.game.Current(), RemainingMs: left.Milliseconds()})
		r.armTick(seq)
	})
}

// startIdle closes the room if it is still not playing after d.
func (r *Room) startIdle(d time.Duration) {
	r.stopIdle()
	r.idleAt = r.hub.deps.Timing.Now().Add(d)
	seq := r.idleSeq
	r.idleTimer = r.hub.deps.Timing.AfterFunc(d, func() {
		r.mu.Lock()
		defer r.mu.Unlock()
		if r.idleSeq != seq || r.status == StatusActive || r.status == statusClosed {
			return
		}
		r.shut(closedWaitTimeout)
	})
}

func (r *Room) stopIdle() {
	r.idleSeq++
	stopTimer(r.idleTimer)
	r.idleTimer = nil
}

// shut closes the room: tells whoever is connected why (unless reason is empty),
// drops everybody and leaves the hub.
func (r *Room) shut(reason string) {
	if r.status == statusClosed {
		return
	}
	if reason != "" {
		r.broadcast(outMsg{Type: msgRoomClosed, Reason: reason})
	}
	r.status = statusClosed
	r.stopTurn()
	r.armBot()
	r.stopIdle()
	r.stopCountdown()
	r.save()
	r.hub.drop(r) // before the sockets close
	for _, m := range slices.Clone(r.members) {
		r.remove(m)
	}
	r.hub.changed(r.visibility)
	slog.Info("party: room closed", "room", r.id, "reason", reason)
}

// closeIfIdle closes a room that is not playing. A running game goes on: its
// fees are in.
func (r *Room) closeIfIdle(reason string) {
	r.mu.Lock()
	defer r.mu.Unlock()
	if r.status != StatusActive {
		r.shut(reason)
	}
}

// Invitation is what an invitation to a room says.
type Invitation struct {
	RoomID   string
	Code     string
	HostName string
	Mode     Mode
	Fee      int
	Members  []string // who is in the room already
}

// Invitation describes the room for an invitation by userID, who must be its
// host while it waits: ErrRoomNotFound (also for a stranger to the room),
// ErrNotRoomHost or ErrRoomStarted otherwise.
func (r *Room) Invitation(userID string) (Invitation, error) {
	r.mu.Lock()
	defer r.mu.Unlock()
	m := r.find(userID)
	if r.status == statusClosed || m == nil {
		return Invitation{}, ErrRoomNotFound
	}
	if r.status != StatusWaiting {
		return Invitation{}, ErrRoomStarted
	}
	if r.actingHost() != userID {
		return Invitation{}, ErrNotRoomHost
	}
	return r.invitation(m), nil
}

func (r *Room) invitation(from *member) Invitation {
	inv := Invitation{
		RoomID: r.id, Code: r.code, HostName: from.Username,
		Mode: r.settings.Mode, Fee: r.settings.Fee,
	}
	for _, other := range r.members {
		if !other.isBot() {
			inv.Members = append(inv.Members, other.ID)
		}
	}
	return inv
}

// InvitationFrom is an earlier invitation by userID, if it still stands: they are
// in the room, whoever hosts it now, and it has a seat.
func (r *Room) InvitationFrom(userID string) (Invitation, bool) {
	r.mu.Lock()
	defer r.mu.Unlock()
	m := r.find(userID)
	if m == nil || r.status != StatusWaiting || !r.seatToHave() {
		return Invitation{}, false
	}
	return r.invitation(m), true
}

// ── Sending ───────────────────────────────────────────────────────────────

func encode(msg outMsg) []byte {
	b, err := json.Marshal(msg)
	if err != nil {
		slog.Error("party: marshal failed", "type", msg.Type, "error", err)
	}
	return b
}

func (r *Room) broadcast(msg outMsg) {
	raw := encode(msg)
	for _, m := range r.members {
		if m.client != nil {
			m.client.send(raw)
		}
	}
}

func (r *Room) sendTo(m *member, msg outMsg) {
	if m.client != nil {
		m.client.send(encode(msg))
	}
}

func (r *Room) broadcastState() {
	r.broadcast(outMsg{Type: msgRoomState, State: r.snapshot()})
}

// emit turns a rules event into its room message.
func (r *Room) emit(e Event) {
	msg := outMsg{Type: string(e.Type)}
	switch e.Type {
	case EventTurn:
		r.rejectedAt = time.Time{} // each turn's first miss is shown
		msg.PlayerID, msg.DeadlineMs = e.PlayerID, e.Duration.Milliseconds()
		msg.Round, msg.MinLetters = e.Round, e.MinLetters
		if e.NextLetter != 0 {
			msg.NextLetter = string(e.NextLetter)
		}
	case EventWordAccepted:
		msg.PlayerID, msg.Word, msg.Letters = e.PlayerID, e.Word, e.Letters
		msg.Count = r.raceCount(e.Count)
	case EventWordRejected:
		msg.PlayerID, msg.Reason = e.PlayerID, e.Reason
		now := r.hub.deps.Timing.Now()
		if now.Sub(r.rejectedAt) < config.PartyRejectGapMs*time.Millisecond {
			// A flood of rejected words must not fill the others' queues.
			if m := r.find(e.PlayerID); m != nil {
				r.sendTo(m, msg)
			}
			return
		}
		r.rejectedAt = now
		if misses := r.hub.deps.WordMisses; misses != nil && e.Reason == engine.ErrNotInDict.Error() {
			misses.RecordWordMiss(e.Word)
		}
	case EventRuleFired:
		msg.Rule, msg.By, msg.Target = e.Rule, e.PlayerID, e.TargetID
		msg.Direction, msg.MinLetters = direction(e.Clockwise), e.MinLetters
		if e.Penalty > 0 { // race «جریمه»: the target's new number
			msg.Penalty, msg.Count = e.Penalty, r.raceCount(e.Count)
		}
	case EventChooseWindow:
		msg.PlayerID, msg.DeadlineMs = e.PlayerID, e.Duration.Milliseconds()
	case EventTimeout:
		msg.PlayerID, msg.Penalty, msg.Count = e.PlayerID, e.Penalty, r.raceCount(e.Count)
	case EventPlayerOut:
		msg.PlayerID, msg.Reason = e.PlayerID, e.Reason
	case EventGameOver:
		msg.Places, msg.Chain = placeStates(e.Places), chainStates(r.game.Chain())
	}
	r.broadcast(msg)
}

func (r *Room) raceCount(n int) *int {
	if r.settings.Mode != ModeRace {
		return nil
	}
	return &n
}

// snapshot is the room as room_state and game_start describe it.
func (r *Room) snapshot() *roomState {
	now := r.hub.deps.Timing.Now()
	s := &roomState{
		RoomID:     r.id,
		Code:       r.code,
		Status:     r.status,
		Visibility: r.visibility,
		HostID:     r.actingHost(),
		Settings:   settingsStateOf(r.settings),
		Players:    []seatState{},
	}
	if r.game == nil {
		for i, m := range r.seatedInOrder() {
			s.Players = append(s.Players, seatState{
				PlayerID: m.ID, Username: m.Username, AvatarID: m.AvatarID, Premium: m.Premium,
				Seat: i, Connected: m.isBot() || m.client != nil, Bot: m.bot,
			})
		}
		s.Pot = r.potNow()
		if r.countdown != nil {
			s.StartInMs = max(r.countAt.Sub(now).Milliseconds(), 0)
		}
		return s
	}

	for _, p := range r.game.Players() {
		profile := r.roster[p.ID]
		m := r.find(p.ID)
		bot := ""
		if p.Bot && m != nil {
			bot = m.bot
		}
		s.Players = append(s.Players, seatState{
			PlayerID: p.ID, Username: profile.Username, AvatarID: profile.AvatarID, Premium: profile.Premium,
			Seat: p.Seat, Connected: m != nil && (m.isBot() || m.client != nil),
			Count: r.raceCount(p.Count), Out: p.Out, Bot: bot,
		})
	}
	s.Pot = r.game.Pot()

	window := r.game.TurnDuration()
	if r.game.Choosing() {
		window = config.PartyChooseSec * time.Second
	}
	ts := &tableState{
		Direction:     direction(r.game.Clockwise()),
		CurrentPlayer: r.game.Current(),
		Round:         r.game.Round(),
		TurnMs:        window.Milliseconds(),
		MinLetters:    r.game.MinLetters(),
		Choosing:      r.game.Choosing(),
		Chain:         chainStates(r.game.Chain()),
	}
	if letter := r.game.NextLetter(); letter != 0 {
		ts.NextLetter = string(letter)
	}
	if r.game.Over() {
		ts.Places = placeStates(r.game.Standings())
	} else {
		ts.DeadlineMs = max(r.game.Deadline().Sub(now).Milliseconds(), 0)
	}
	s.Game = ts
	return s
}

// potNow is the pot if the waiting room started as it is.
func (r *Room) potNow() int {
	humans := len(r.seatedHumans())
	return humans * feeFor(r.settings.Fee, humans, len(r.seatedInOrder())-humans)
}

func settingsStateOf(s Settings) settingsState {
	rules := make(map[Rule]string, len(s.Letters))
	for rule, letter := range s.Letters {
		rules[rule] = string(letter)
	}
	return settingsState{
		Mode: s.Mode, Seats: s.Seats, Fee: s.Fee, TurnSec: s.TurnSec,
		DropMs: s.DropMs, FloorSec: s.FloorSec, Target: s.Target, Rules: rules,
	}
}
