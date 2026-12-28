package party

import (
	"cmp"
	"slices"
	"time"
)

// RoomLive is one row of the admin panel's live rooms list. It carries nothing a
// player could use to get into a room: a private room has no id here and no
// room shows its code.
type RoomLive struct {
	RoomID     string // empty for a private room
	Visibility Visibility
	Mode       Mode
	Status     Status
	HostName   string
	Players    int // people seated while waiting; people who started once a game exists
	Bots       int // the bots beside them
	Alive      int // still in the game (equals Players while waiting)
	Connected  int // of the members, those with a socket open
	Seats      int
	Fee        int
	Pot        int
	Round      int // 0 until a game starts
	CreatedAt  time.Time
}

// HubSnapshot is the rooms as the admin panel counts them.
type HubSnapshot struct {
	Rooms     int // every room still in the hub
	Waiting   int
	Active    int
	Finished  int // on the result screen
	Players   int // seated in a waiting room, or still playing a running game
	Connected int // sockets attached, in every room
	List      []RoomLive
}

// Snapshot reads the rooms for the admin panel. The hub's lock is dropped before
// any room is locked, and a room is locked only for as long as it takes to copy a
// handful of fields (no I/O, no sends), so it never holds up a game.
func (h *Hub) Snapshot() HubSnapshot {
	h.mu.Lock()
	rooms := make([]*Room, 0, len(h.rooms))
	for _, r := range h.rooms {
		rooms = append(rooms, r)
	}
	h.mu.Unlock()

	s := HubSnapshot{List: []RoomLive{}}
	for _, r := range rooms {
		row, ok := r.live()
		if !ok {
			continue
		}
		s.Rooms++
		switch row.Status {
		case StatusWaiting:
			s.Waiting++
			s.Players += row.Players
		case StatusActive:
			s.Active++
			s.Players += row.Alive
		case StatusFinished:
			s.Finished++
		}
		s.Connected += row.Connected
		s.List = append(s.List, row)
	}
	// Running games first, then the rooms filling up, then the finished ones; the
	// oldest first within each.
	rank := map[Status]int{StatusActive: 0, StatusWaiting: 1, StatusFinished: 2}
	slices.SortFunc(s.List, func(a, b RoomLive) int {
		return cmp.Or(
			cmp.Compare(rank[a.Status], rank[b.Status]),
			a.CreatedAt.Compare(b.CreatedAt),
			cmp.Compare(a.HostName, b.HostName),
		)
	})
	return s
}

// live copies the room's admin row; false for a room that has just closed.
func (r *Room) live() (RoomLive, bool) {
	r.mu.Lock()
	defer r.mu.Unlock()
	if r.status == statusClosed {
		return RoomLive{}, false
	}
	row := RoomLive{
		Visibility: r.visibility,
		Mode:       r.settings.Mode,
		Status:     r.status,
		Seats:      r.settings.Seats,
		Fee:        r.settings.Fee,
		CreatedAt:  r.createdAt,
	}
	if r.visibility == VisibilityPublic {
		row.RoomID = r.id
	}
	if host := r.find(r.actingHost()); host != nil {
		row.HostName = host.Username
	}
	for _, m := range r.members {
		if m.client != nil {
			row.Connected++
		}
	}
	if r.game == nil {
		row.Players = len(r.seatedHumans())
		row.Bots = len(r.seatedInOrder()) - row.Players
		row.Alive = row.Players
		row.Pot = r.potNow()
		return row, true
	}
	for _, p := range r.game.Players() {
		if p.Bot {
			row.Bots++
			continue
		}
		row.Players++
		if p.Out == "" {
			row.Alive++
		}
	}
	row.Pot = r.game.Pot()
	row.Round = r.game.Round()
	return row, true
}
