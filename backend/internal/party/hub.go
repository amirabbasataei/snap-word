package party

import (
	"cmp"
	"context"
	"crypto/rand"
	"errors"
	"fmt"
	"log/slog"
	"math/big"
	mathrand "math/rand/v2"
	"slices"
	"strings"
	"sync"
	"time"

	"github.com/gorilla/websocket"

	"wordchain/backend/internal/config"
)

type globalShuffler struct{}

func (globalShuffler) Shuffle(n int, swap func(i, j int)) { mathrand.Shuffle(n, swap) }

// Hub holds the rooms, in memory (one server instance, like the 1v1 hub). A
// restart ends the running games; the waiting rooms come back from Deps.Store.
// A player belongs to at most one room.
//
// mu is a leaf lock: it is taken while a room's lock is held, so nothing here
// may lock a room while holding it.
type Hub struct {
	deps Deps

	mu      sync.Mutex
	rooms   map[string]*Room
	codes   map[string]string // code → room id
	members map[string]string // user id → room id

	listAt      time.Time // when the list was last announced
	listPending bool      // an announcement is scheduled
}

// NewHub creates a hub with the given room dependencies.
func NewHub(deps Deps) *Hub {
	if deps.Timing == nil {
		deps.Timing = realTiming{}
	}
	if deps.Rng == nil {
		deps.Rng = globalShuffler{}
	}
	if deps.Float == nil {
		deps.Float = mathrand.Float64
	}
	return &Hub{
		deps:    deps,
		rooms:   map[string]*Room{},
		codes:   map[string]string{},
		members: map[string]string{},
	}
}

// Room returns the room with that id.
func (h *Hub) Room(roomID string) (*Room, bool) {
	h.mu.Lock()
	defer h.mu.Unlock()
	r, ok := h.rooms[roomID]
	return r, ok
}

// RoomOf returns the room the player sits in.
func (h *Hub) RoomOf(userID string) (*Room, bool) {
	h.mu.Lock()
	defer h.mu.Unlock()
	r, ok := h.rooms[h.members[userID]]
	return r, ok
}

// Create opens a room with hostID in its first seat. It returns
// ErrInvalidSettings or ErrAlreadyInRoom.
func (h *Hub) Create(ctx context.Context, hostID string, s Settings, v Visibility) (*Room, error) {
	if err := s.Validate(); err != nil {
		return nil, err
	}
	if v != VisibilityPublic && v != VisibilityPrivate {
		return nil, ErrInvalidSettings
	}
	if h.inDuel(hostID) {
		return nil, ErrAlreadyInRoom
	}
	profile := h.profile(ctx, hostID)
	h.leaveAway(hostID, "")

	r := &Room{
		id:         newRoomID(),
		visibility: v,
		settings:   s.clone(),
		createdAt:  h.deps.Timing.Now(),
		hub:        h,
		status:     StatusWaiting,
		hostID:     hostID,
		playing:    map[string]bool{},
		tauntCount: map[string]int{},
		tauntLast:  map[string]time.Time{},
	}
	// Held until the host is seated, so nobody finds the room empty.
	r.mu.Lock()
	defer r.mu.Unlock()

	if err := h.insert(r, hostID); err != nil {
		return nil, err
	}
	m := &member{Profile: profile, seated: true, order: 1}
	r.joinSeq = 1
	r.members = []*member{m}
	r.startGrace(m)
	r.startIdle(config.PartyWaitTimeoutMin * time.Minute)
	slog.Info("party: room created", "room", r.id, "userID", hostID, "mode", s.Mode, "visibility", v)
	h.changed(v)
	r.save()
	return r, nil
}

// leaveAway gives up the seat the player only holds while away, unless it is in
// the room they are about to enter.
func (h *Hub) leaveAway(userID, roomID string) {
	if r, ok := h.RoomOf(userID); ok && r.id != roomID {
		r.leaveIfAway(userID)
	}
}

// insert gives the room a free code and registers it with its host.
func (h *Hub) insert(r *Room, hostID string) error {
	h.mu.Lock()
	defer h.mu.Unlock()
	if _, ok := h.rooms[h.members[hostID]]; ok {
		return ErrAlreadyInRoom
	}
	for {
		code, err := newCode()
		if err != nil {
			return fmt.Errorf("party: room code: %w", err)
		}
		if _, taken := h.codes[code]; !taken {
			r.code = code
			break
		}
	}
	h.rooms[r.id] = r
	h.codes[r.code] = r.id
	h.members[hostID] = r.id
	return nil
}

// Join seats a player (a public room, or an invitation). Joining the room one
// already belongs to succeeds; a seat held elsewhere while away is given up. It
// returns ErrRoomNotFound, ErrRoomFull, ErrRoomStarted or ErrAlreadyInRoom.
func (h *Hub) Join(ctx context.Context, roomID, userID string) (*Room, error) {
	r, ok := h.Room(roomID)
	if !ok {
		return nil, ErrRoomNotFound
	}
	if h.inDuel(userID) {
		return nil, ErrAlreadyInRoom
	}
	if err := r.canSeat(userID); err != nil { // before giving up another seat for it
		return nil, err
	}
	profile := h.profile(ctx, userID)
	h.leaveAway(userID, roomID)
	claimed, err := h.claim(userID, roomID)
	if err != nil {
		return nil, err
	}
	if err := r.takeSeat(profile); err != nil {
		if claimed {
			h.release(userID, roomID)
		}
		return nil, err
	}
	return r, nil
}

// JoinByCode seats a player in the room with that code, in any letter case.
func (h *Hub) JoinByCode(ctx context.Context, code, userID string) (*Room, error) {
	r, ok := h.RoomByCode(code)
	if !ok {
		return nil, ErrRoomNotFound
	}
	return h.Join(ctx, r.id, userID)
}

// QuickJoin seats the player in the first listed public room whose fee is at most
// maxFee, or returns ErrNoOpenRoom.
func (h *Hub) QuickJoin(ctx context.Context, userID string, maxFee int) (*Room, error) {
	if r, ok := h.RoomOf(userID); (ok && !r.Away(userID)) || h.inDuel(userID) {
		return nil, ErrAlreadyInRoom
	}
	for _, s := range h.PublicRooms() {
		if s.Fee > maxFee {
			continue
		}
		r, err := h.Join(ctx, s.RoomID, userID)
		// Another player may have taken the seat since the list was made.
		if errors.Is(err, ErrRoomFull) || errors.Is(err, ErrRoomStarted) || errors.Is(err, ErrRoomNotFound) {
			continue
		}
		return r, err
	}
	return nil, ErrNoOpenRoom
}

// Summary is one row of the public room list.
type Summary struct {
	RoomID   string          `json:"room_id"`
	Mode     Mode            `json:"mode"`
	Taken    int             `json:"taken"`          // by people
	Bots     int             `json:"bots,omitempty"` // seats a newcomer can take from a bot
	Seats    int             `json:"seats"`
	Fee      int             `json:"fee"`
	TurnSec  int             `json:"turn_sec"`
	DropMs   int             `json:"drop_ms"`
	FloorSec int             `json:"floor_sec"`
	Target   int             `json:"target"`
	Rules    map[Rule]string `json:"rules"`
	HostName string          `json:"host_name"`

	created time.Time
	quiet   bool // everybody in it is away
}

// PublicRooms lists the public rooms waiting with a free seat: the ones with
// somebody around first, then the fullest, then the oldest.
func (h *Hub) PublicRooms() []Summary {
	h.mu.Lock()
	rooms := make([]*Room, 0, len(h.rooms))
	for _, r := range h.rooms {
		rooms = append(rooms, r)
	}
	h.mu.Unlock()

	out := []Summary{}
	for _, r := range rooms {
		if s, ok := r.summary(); ok {
			out = append(out, s)
		}
	}
	slices.SortFunc(out, func(a, b Summary) int {
		if a.quiet != b.quiet {
			if a.quiet {
				return 1
			}
			return -1
		}
		return cmp.Or(cmp.Compare(b.Taken, a.Taken), a.created.Compare(b.created), cmp.Compare(a.RoomID, b.RoomID))
	})
	return out
}

func (r *Room) summary() (Summary, bool) {
	r.mu.Lock()
	defer r.mu.Unlock()
	seated := r.seatedHumans()
	taken := len(seated)
	if r.visibility != VisibilityPublic || r.status != StatusWaiting || taken == 0 {
		return Summary{}, false
	}
	if taken >= r.settings.Seats {
		if r.overdue() == nil {
			return Summary{}, false
		}
		taken-- // that seat can be had
	}
	s := settingsStateOf(r.settings)
	out := Summary{
		RoomID: r.id, Mode: s.Mode, Taken: taken, Bots: len(r.seatedInOrder()) - len(seated), Seats: s.Seats, Fee: s.Fee,
		TurnSec: s.TurnSec, DropMs: s.DropMs, FloorSec: s.FloorSec, Target: s.Target,
		Rules: s.Rules, created: r.createdAt,
		quiet: !slices.ContainsFunc(seated, func(m *member) bool { return !m.away }),
	}
	if host := r.find(r.actingHost()); host != nil {
		out.HostName = host.Username
	}
	return out, true
}

// Serve attaches an upgraded socket to the player's room and blocks until it
// closes. It owns conn. ErrRoomNotFound also covers a player who does not
// belong to the room.
func (h *Hub) Serve(roomID, userID string, conn *websocket.Conn) error {
	r, ok := h.Room(roomID)
	if !ok {
		conn.Close()
		return ErrRoomNotFound
	}
	c := newClient(r, userID, conn)
	if err := r.connect(c); err != nil {
		conn.Close()
		return err
	}
	go c.writePump()
	c.readPump()
	return nil
}

// claim reserves the player's one-room slot for roomID; claimed is false when
// they held it for that room already.
func (h *Hub) claim(userID, roomID string) (claimed bool, err error) {
	h.mu.Lock()
	defer h.mu.Unlock()
	if current, ok := h.members[userID]; ok {
		if current == roomID {
			return false, nil
		}
		if _, alive := h.rooms[current]; alive {
			return false, ErrAlreadyInRoom
		}
	}
	h.members[userID] = roomID
	return true, nil
}

// release frees the player's slot if roomID holds it.
func (h *Hub) release(userID, roomID string) {
	h.mu.Lock()
	defer h.mu.Unlock()
	if h.members[userID] == roomID {
		delete(h.members, userID)
	}
}

// drop forgets a closed room.
func (h *Hub) drop(r *Room) {
	h.mu.Lock()
	defer h.mu.Unlock()
	delete(h.rooms, r.id)
	delete(h.codes, r.code)
	for userID, roomID := range h.members {
		if roomID == r.id {
			delete(h.members, userID)
		}
	}
}

// changed is called when a room changed, with that room's lock held, so it only
// schedules the announcement: at once after a quiet spell, else when the
// throttle allows it.
func (h *Hub) changed(v Visibility) {
	if h.deps.OnListChanged == nil || v != VisibilityPublic {
		return
	}
	h.mu.Lock()
	defer h.mu.Unlock()
	if h.listPending {
		return
	}
	h.listPending = true
	next := h.listAt.Add(config.PartyListThrottleSec * time.Second)
	h.deps.Timing.AfterFunc(max(next.Sub(h.deps.Timing.Now()), 0), h.announceList)
}

func (h *Hub) announceList() {
	h.mu.Lock()
	h.listPending, h.listAt = false, h.deps.Timing.Now()
	h.mu.Unlock()
	h.deps.OnListChanged()
}

// enabled is the kill switch.
func (h *Hub) enabled() bool { return h.deps.Enabled == nil || h.deps.Enabled() }

// CloseIdle closes every room that is not playing, when rooms are switched off.
func (h *Hub) CloseIdle() {
	h.mu.Lock()
	rooms := make([]*Room, 0, len(h.rooms))
	for _, r := range h.rooms {
		rooms = append(rooms, r)
	}
	h.mu.Unlock()
	for _, r := range rooms {
		r.closeIfIdle(closedDisabled)
	}
}

// RoomByCode returns the room with that join code, in any letter case.
func (h *Hub) RoomByCode(code string) (*Room, bool) {
	h.mu.Lock()
	defer h.mu.Unlock()
	r, ok := h.rooms[h.codes[strings.ToUpper(strings.TrimSpace(code))]]
	return r, ok
}

func (h *Hub) inDuel(userID string) bool {
	return h.deps.Duel != nil && h.deps.Duel.InDuel(userID)
}

// profile looks up what a seat shows. A failed lookup is logged and the seat is
// shown without it. Never called under a lock.
func (h *Hub) profile(ctx context.Context, userID string) Profile {
	p := Profile{ID: userID}
	ctx, cancel := context.WithTimeout(ctx, 3*time.Second)
	defer cancel()
	if h.deps.Usernames != nil {
		names, err := h.deps.Usernames.GetUsernames(ctx, []string{userID})
		if err != nil {
			slog.Error("party: username lookup failed", "userID", userID, "error", err)
		}
		p.Username = names[userID]
	}
	if h.deps.Perks != nil {
		perks, err := h.deps.Perks.GetPerks(ctx, []string{userID})
		if err != nil {
			slog.Error("party: perk lookup failed", "userID", userID, "error", err)
		}
		p.Premium, p.AvatarID = perks[userID].Premium, perks[userID].AvatarID
	}
	return p
}

func newRoomID() string {
	b := make([]byte, 16)
	_, _ = rand.Read(b)
	return fmt.Sprintf("%x", b)
}

func newCode() (string, error) {
	b := make([]byte, config.PartyCodeLength)
	for i := range b {
		n, err := rand.Int(rand.Reader, big.NewInt(int64(len(config.PartyCodeCharset))))
		if err != nil {
			return "", err
		}
		b[i] = config.PartyCodeCharset[n.Int64()]
	}
	return string(b), nil
}
