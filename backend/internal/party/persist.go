package party

import (
	"context"
	"encoding/json"
	"fmt"
	"log/slog"
	"time"

	"wordchain/backend/internal/config"
)

// A waiting room stays open for a day, longer than the server runs between two
// deploys, so it is kept in Deps.Store and comes back after a restart. Games are
// not: the ledger refunds them.

const storeTimeout = time.Second

type savedRoom struct {
	ID         string        `json:"id"`
	Code       string        `json:"code"`
	Visibility Visibility    `json:"visibility"`
	Settings   Settings      `json:"settings"`
	HostID     string        `json:"host_id"`
	CreatedAt  time.Time     `json:"created_at"`
	ClosesAt   time.Time     `json:"closes_at"`
	FullAt     time.Time     `json:"full_at"`
	Members    []savedMember `json:"members"` // the seated ones, in seat order
}

type savedMember struct {
	ID       string `json:"id"`
	Username string `json:"username"`
	AvatarID string `json:"avatar_id,omitempty"`
	Premium  bool   `json:"premium,omitempty"`
	Bot      string `json:"bot,omitempty"` // a bot's level
}

// save makes the store match the room: written while it waits, else deleted.
// Called with r.mu held, so that the writes of one room keep their order. A
// failure only costs the room its life after a restart.
func (r *Room) save() {
	store := r.hub.deps.Store
	if store == nil {
		return
	}
	ctx, cancel := context.WithTimeout(context.Background(), storeTimeout)
	defer cancel()
	if r.status != StatusWaiting {
		if err := store.DeleteRoom(ctx, r.id); err != nil {
			slog.Warn("party: forgetting a room failed", "room", r.id, "error", err)
		}
		return
	}
	s := savedRoom{
		ID: r.id, Code: r.code, Visibility: r.visibility, Settings: r.settings,
		HostID: r.hostID, CreatedAt: r.createdAt, ClosesAt: r.idleAt, FullAt: r.fullAt,
	}
	for _, m := range r.seatedInOrder() {
		s.Members = append(s.Members, savedMember{ID: m.ID, Username: m.Username, AvatarID: m.AvatarID, Premium: m.Premium, Bot: m.bot})
	}
	data, err := json.Marshal(s)
	if err == nil {
		err = store.SaveRoom(ctx, r.id, data)
	}
	if err != nil {
		slog.Warn("party: saving a room failed", "room", r.id, "error", err)
	}
}

// Restore brings back the waiting rooms of the previous process. Call it once,
// before serving. Its players reconnect like after any lost connection; the ones
// who do not are away.
func (h *Hub) Restore(ctx context.Context) error {
	store := h.deps.Store
	if store == nil {
		return nil
	}
	saved, err := store.LoadRooms(ctx)
	if err != nil {
		return fmt.Errorf("party Restore: %w", err)
	}
	back := 0
	for id, data := range saved {
		if h.enabled() && h.revive(data) {
			back++
			continue
		}
		if err := store.DeleteRoom(ctx, id); err != nil {
			slog.Warn("party: forgetting a room failed", "room", id, "error", err)
		}
	}
	if len(saved) > 0 {
		slog.Info("party: waiting rooms restored", "rooms", back, "dropped", len(saved)-back)
	}
	return nil
}

// revive puts one saved room back; false if it is over or no longer valid.
func (h *Hub) revive(data []byte) bool {
	var s savedRoom
	if err := json.Unmarshal(data, &s); err != nil {
		slog.Warn("party: unreadable saved room", "error", err)
		return false
	}
	left := s.ClosesAt.Sub(h.deps.Timing.Now())
	if left <= 0 || s.ID == "" || len(s.Code) != config.PartyCodeLength || s.Settings.Validate() != nil {
		return false
	}

	r := &Room{
		id: s.ID, code: s.Code, visibility: s.Visibility, settings: s.Settings.clone(),
		createdAt: s.CreatedAt, hub: h, status: StatusWaiting, hostID: s.HostID, fullAt: s.FullAt,
		playing: map[string]bool{}, tauntCount: map[string]int{}, tauntLast: map[string]time.Time{},
	}
	r.mu.Lock()
	defer r.mu.Unlock()

	h.mu.Lock()
	_, codeTaken := h.codes[s.Code]
	if !codeTaken {
		for _, m := range s.Members {
			if _, elsewhere := h.members[m.ID]; elsewhere || len(r.members) >= s.Settings.Seats {
				continue
			}
			if m.Bot == "" {
				h.members[m.ID] = r.id
			}
			r.joinSeq++
			r.members = append(r.members, &member{
				Profile: Profile{ID: m.ID, Username: m.Username, AvatarID: m.AvatarID, Premium: m.Premium},
				bot:     m.Bot, seated: true, entered: true, order: r.joinSeq,
			})
		}
		if r.hasHumans() {
			h.rooms[r.id], h.codes[r.code] = r, r.id
		}
	}
	h.mu.Unlock()
	if !r.hasHumans() {
		return false
	}
	for _, m := range r.seatedHumans() {
		r.startGrace(m)
	}
	r.startIdle(left)
	return true
}
