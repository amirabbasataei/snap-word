package service

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"strings"
	"time"

	"wordchain/backend/internal/party"
	"wordchain/backend/internal/repository"
)

var (
	ErrAdminPartyNotFound = errors.New("party match not found")
	ErrInvalidPartyFilter = errors.New("invalid party filter")
)

type adminPartyStore interface {
	ListPartyMatches(ctx context.Context, p repository.AdminPartyListParams) ([]repository.AdminPartyRow, int, error)
	PartyMatchDetail(ctx context.Context, id string) (*repository.AdminPartyRow, error)
}

// partyLive is what the admin side needs from the rooms' hub.
type partyLive interface {
	Snapshot() party.HubSnapshot
}

// AdminPartyService backs the panel's read-only group-room pages: the finished
// and abandoned matches from the database, and the live rooms from the hub.
type AdminPartyService struct {
	store adminPartyStore
	live  partyLive
}

// NewAdminPartyService creates the service. live may be nil (no rooms wired):
// the live view is then empty.
func NewAdminPartyService(store adminPartyStore, live partyLive) *AdminPartyService {
	return &AdminPartyService{store: store, live: live}
}

// PartyListQuery is the unvalidated query of GET /admin/party/matches.
type PartyListQuery struct {
	Q          string // match id, or a player's username / id
	Mode       string // race | elimination
	Visibility string // public | private
	Status     string // active | finished | abandoned
	From, To   string // YYYY-MM-DD, Iran days, inclusive
	Page       int
	PageSize   int
}

// AdminPartyItem is one row of the party matches table. Pot is the
// fee times the players who started; PaidOut the prizes, or the fees given back.
// Bots are apart from Players: they have no account and no coins.
type AdminPartyItem struct {
	ID          string                        `json:"id"`
	Mode        string                        `json:"mode"`
	Visibility  string                        `json:"visibility"`
	Status      string                        `json:"status"`
	EntryFee    int                           `json:"entry_fee"`
	HostID      string                        `json:"host_id"`
	HostName    string                        `json:"host_name"`
	WinnerID    string                        `json:"winner_id"`
	WinnerName  string                        `json:"winner_name"`
	StartedAt   time.Time                     `json:"started_at"`
	EndedAt     *time.Time                    `json:"ended_at"`
	DurationSec *int                          `json:"duration_sec"`
	ChainLength int                           `json:"chain_length"`
	Pot         int                           `json:"pot"`
	PaidOut     int                           `json:"paid_out"`
	Players     []repository.AdminPartyPlayer `json:"players"`
	Bots        []repository.PartyBot         `json:"bots"`
}

// AdminPartyPage is a page of the party matches table.
type AdminPartyPage struct {
	Items    []AdminPartyItem `json:"items"`
	Total    int              `json:"total"`
	Page     int              `json:"page"`
	PageSize int              `json:"page_size"`
}

// AdminPartySettings are the settings the room was created with.
type AdminPartySettings struct {
	Mode     string            `json:"mode"`
	Seats    int               `json:"seats"`
	Fee      int               `json:"fee"`
	TurnSec  int               `json:"turn_sec"`
	DropMs   int               `json:"drop_ms"`
	FloorSec int               `json:"floor_sec"`
	Target   int               `json:"target"`
	Rules    map[string]string `json:"rules"`
}

// AdminPartyWord is one word of the shared chain with who played it.
type AdminPartyWord struct {
	PlayerID string `json:"player_id"`
	Username string `json:"username"`
	Word     string `json:"word"`
}

// AdminPartyDetail adds the settings and the word chain to a list row.
type AdminPartyDetail struct {
	AdminPartyItem
	Settings AdminPartySettings `json:"settings"`
	Chain    []AdminPartyWord   `json:"chain"`
}

func partyItem(r repository.AdminPartyRow) AdminPartyItem {
	it := AdminPartyItem{
		ID: r.ID, Mode: r.Mode, Visibility: r.Visibility, Status: r.Status, EntryFee: r.EntryFee,
		HostID: r.HostID, HostName: r.HostName, WinnerID: r.WinnerID, WinnerName: r.WinnerName,
		StartedAt: r.StartedAt, EndedAt: r.EndedAt, ChainLength: r.ChainLength, Players: r.Players, Bots: r.Bots,
		Pot: r.EntryFee * len(r.Players),
	}
	if it.Players == nil {
		it.Players = []repository.AdminPartyPlayer{}
	}
	if it.Bots == nil {
		it.Bots = []repository.PartyBot{}
	}
	for _, p := range it.Players {
		it.PaidOut += p.Payout
	}
	if r.EndedAt != nil && r.EndedAt.After(r.StartedAt) {
		d := int(r.EndedAt.Sub(r.StartedAt).Seconds())
		it.DurationSec = &d
	}
	return it
}

func (s *AdminPartyService) List(ctx context.Context, q PartyListQuery) (*AdminPartyPage, error) {
	if !oneOf(q.Mode, "", string(party.ModeRace), string(party.ModeElimination)) ||
		!oneOf(q.Visibility, "", string(party.VisibilityPublic), string(party.VisibilityPrivate)) ||
		!oneOf(q.Status, "", "active", "finished", "abandoned") {
		return nil, ErrInvalidPartyFilter
	}
	if q.Page < 1 {
		q.Page = 1
	}
	if q.PageSize < 1 {
		q.PageSize = AdminMatchesDefaultPageSize
	}
	if q.PageSize > AdminMatchesMaxPageSize {
		q.PageSize = AdminMatchesMaxPageSize
	}

	p := repository.AdminPartyListParams{
		Query: strings.TrimSpace(q.Q), Mode: q.Mode, Visibility: q.Visibility, Status: q.Status,
		Page: q.Page, PageSize: q.PageSize,
	}
	if q.From != "" {
		from, err := iranDayStart(q.From)
		if err != nil {
			return nil, ErrInvalidPartyFilter
		}
		p.From = from
	}
	if q.To != "" {
		to, err := iranDayStart(q.To)
		if err != nil {
			return nil, ErrInvalidPartyFilter
		}
		p.To = to.AddDate(0, 0, 1) // inclusive day
	}
	if !p.From.IsZero() && !p.To.IsZero() && !p.To.After(p.From) {
		return nil, ErrInvalidPartyFilter
	}

	rows, total, err := s.store.ListPartyMatches(ctx, p)
	if err != nil {
		return nil, fmt.Errorf("AdminPartyService.List: %w", err)
	}
	out := &AdminPartyPage{Items: make([]AdminPartyItem, len(rows)), Total: total, Page: q.Page, PageSize: q.PageSize}
	for i, r := range rows {
		out.Items[i] = partyItem(r)
	}
	return out, nil
}

func (s *AdminPartyService) Detail(ctx context.Context, id string) (*AdminPartyDetail, error) {
	if !uuidRe.MatchString(id) {
		return nil, ErrAdminPartyNotFound
	}
	row, err := s.store.PartyMatchDetail(ctx, strings.ToLower(id))
	if errors.Is(err, repository.ErrAdminPartyNotFound) {
		return nil, ErrAdminPartyNotFound
	}
	if err != nil {
		return nil, fmt.Errorf("AdminPartyService.Detail: %w", err)
	}
	d := &AdminPartyDetail{AdminPartyItem: partyItem(*row), Chain: []AdminPartyWord{}}
	d.Settings.Rules = map[string]string{}
	if len(row.Settings) > 0 {
		// A stored row that does not parse still shows its players and result.
		_ = json.Unmarshal(row.Settings, &d.Settings)
		if d.Settings.Rules == nil {
			d.Settings.Rules = map[string]string{}
		}
	}
	if len(row.Chain) > 0 {
		var words []struct {
			PlayerID string `json:"player_id"`
			Word     string `json:"word"`
		}
		if json.Unmarshal(row.Chain, &words) == nil {
			names := make(map[string]string, len(d.Players)+len(d.Bots))
			for _, p := range d.Players {
				names[p.UserID] = p.Username
			}
			for _, b := range d.Bots {
				names[b.ID] = b.Name
			}
			for _, w := range words {
				d.Chain = append(d.Chain, AdminPartyWord{PlayerID: w.PlayerID, Username: names[w.PlayerID], Word: w.Word})
			}
		}
	}
	return d, nil
}

// AdminPartyLiveRoom is one room of the live list. A private room has no id.
type AdminPartyLiveRoom struct {
	RoomID     string    `json:"room_id"`
	Visibility string    `json:"visibility"`
	Mode       string    `json:"mode"`
	Status     string    `json:"status"`
	HostName   string    `json:"host_name"`
	Players    int       `json:"players"`
	Bots       int       `json:"bots"`
	Alive      int       `json:"alive"`
	Connected  int       `json:"connected"`
	Seats      int       `json:"seats"`
	Fee        int       `json:"fee"`
	Pot        int       `json:"pot"`
	Round      int       `json:"round"`
	CreatedAt  time.Time `json:"created_at"`
}

// AdminPartyLive is the rooms as they are right now.
type AdminPartyLive struct {
	GeneratedAt time.Time            `json:"generated_at"`
	Rooms       int                  `json:"rooms"`
	Waiting     int                  `json:"waiting"`
	Active      int                  `json:"active"`
	Finished    int                  `json:"finished"`
	Players     int                  `json:"players"`
	Connected   int                  `json:"connected"`
	List        []AdminPartyLiveRoom `json:"list"`
}

// Live reads the hub. With no hub wired it is empty.
func (s *AdminPartyService) Live() AdminPartyLive {
	out := AdminPartyLive{GeneratedAt: time.Now().UTC(), List: []AdminPartyLiveRoom{}}
	if s.live == nil {
		return out
	}
	snap := s.live.Snapshot()
	out.Rooms, out.Waiting, out.Active, out.Finished = snap.Rooms, snap.Waiting, snap.Active, snap.Finished
	out.Players, out.Connected = snap.Players, snap.Connected
	for _, r := range snap.List {
		out.List = append(out.List, AdminPartyLiveRoom{
			RoomID: r.RoomID, Visibility: string(r.Visibility), Mode: string(r.Mode), Status: string(r.Status),
			HostName: r.HostName, Players: r.Players, Bots: r.Bots, Alive: r.Alive, Connected: r.Connected,
			Seats: r.Seats, Fee: r.Fee, Pot: r.Pot, Round: r.Round, CreatedAt: r.CreatedAt.UTC(),
		})
	}
	return out
}

func oneOf(v string, allowed ...string) bool {
	for _, a := range allowed {
		if v == a {
			return true
		}
	}
	return false
}
