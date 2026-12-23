package service

import (
	"context"
	"crypto/rand"
	"errors"
	"fmt"
	"log/slog"
	"math/big"
	"slices"
	"strings"
	"sync"
	"time"
	"unicode/utf8"

	"wordchain/backend/internal/repository"
	"wordchain/backend/internal/ws"
)

// Tournament service errors (the handler maps them to HTTP codes).
var (
	ErrTournamentNoEdition    = errors.New("no tournament scheduled")
	ErrTournamentPhoneNeeded  = errors.New("tournament needs a verified phone number")
	ErrTournamentNotStarted   = errors.New("the tournament round has not started")
	ErrTournamentNoMatch      = errors.New("no tournament match to play")
	ErrTournamentLate         = errors.New("too late to join the tournament match")
	ErrTournamentNoPrize      = errors.New("no tournament prize")
	ErrTournamentNotDrawn     = errors.New("the tournament has not been drawn")
	ErrInvalidTournament      = errors.New("invalid tournament edition")
	ErrTournamentNotEditable  = errors.New("the tournament can no longer be changed")
	tournamentTints           = [4]string{"indigo", "coral", "teal", "amber"}
)

// tournamentFinishedLimit is how many past editions the Tournament tab lists.
const tournamentFinishedLimit = 20

// tournamentCapacities are the draw sizes an admin may pick (a
// single-elimination bracket needs a power of two).
var tournamentCapacities = []int{4, 8, 16, 32, 64, 128, 256}

// tournamentRoundName names a round by the number of players still in it.
func tournamentRoundName(size int) string {
	switch size {
	case 2:
		return "فینال"
	case 4:
		return "نیمه‌نهایی"
	case 8:
		return "یک‌چهارم نهایی"
	case 16:
		return "یک‌هشتم نهایی"
	}
	return "دور " + faNum(size) + " نفره"
}

// TournamentPrizeKind is the inbox_rewards kind of a non-champion tournament prize.
const TournamentPrizeKind = "tournament_prize"

// tournamentMinRoundMinutes is the shortest round the admin may schedule (the
// same floor as migration 025's CHECK on round_minutes).
const tournamentMinRoundMinutes = 5

// tournamentTickEvery is how often the tournament ticker looks at running editions.
const tournamentTickEvery = 5 * time.Second

// TournamentRooms is the part of ws.Hub the tournament needs.
type TournamentRooms interface {
	OpenTournamentRoom(roomID string, players [2]string, endsAt time.Time, reporter ws.TournamentReporter) *ws.Room
	TournamentSnapshot(roomID string) ws.TournamentSnapshot
	SettleTournamentRoom(roomID, winnerID string)
}

type tournamentUsers interface {
	GetUserByID(ctx context.Context, id string) (*repository.User, error)
	GetUsernames(ctx context.Context, userIDs []string) (map[string]string, error)
	CreateInboxReward(ctx context.Context, userID, kind, ref, detail string, coins int) (bool, error)
}

type tournamentPusher interface {
	SendToUser(ctx context.Context, userID, title, body string) error
}

// TournamentService runs «تورنمنت» editions: seats, the draw, duels and prizes.
// Rules (also in docs/tournament.md):
//   - 4 to 256 seats (a power of two), free entry, a verified phone number to
//     take one; a full tournament has a first-come waiting list that fills seats
//     freed before the draw.
//   - The draw happens `draw_minutes_before` the first round. Unless every seat
//     is taken the edition is cancelled.
//   - Round k opens `k × round_minutes` after the first round. A duel is
//     played in a normal 1v1 room (free, unrated).
//   - No-show: if a duel's game has not started `no_show_minutes` after its
//     round opened, the player who is in the room wins; if neither is there,
//     the one with the lower seat number (registered first) advances.
//   - Window end: a game still running when the round's window closes goes to
//     the higher score (tie: lower seat).
//   - A disconnect that outlasts the room's 30 s grace, a forfeit and a
//     declined continue are ordinary game losses.
type TournamentService struct {
	repo    *repository.TournamentRepository
	users   tournamentUsers
	rooms   TournamentRooms
	push    tournamentPusher
	events  UserNotifier
	live    Broadcaster // optional
	audit   *AuditService
	now     func() time.Time
	shuffle func([]string)

	// opened[edition] = the number of rounds whose start was already announced
	// to the players, announced[edition] = the edition's arrival was broadcast
	// (in memory: a restart may announce once more, which only makes the
	// clients reload).
	openedMu  sync.Mutex
	opened    map[string]int
	announced map[string]bool
}

func NewTournamentService(repo *repository.TournamentRepository, users tournamentUsers, rooms TournamentRooms, push tournamentPusher, audit *AuditService) *TournamentService {
	return &TournamentService{
		repo: repo, users: users, rooms: rooms, push: push, audit: audit,
		now: time.Now, shuffle: cryptoShuffle, opened: map[string]int{}, announced: map[string]bool{},
	}
}

// SetNotifier wires the user event socket (nil in tests).
func (s *TournamentService) SetNotifier(n UserNotifier) { s.events = n }

// SetBroadcaster lets a new or changed tournament reach every open app, so the
// Tournament tab lights its dot at once. Optional.
func (s *TournamentService) SetBroadcaster(b Broadcaster) { s.live = b }

func (s *TournamentService) broadcast(reason string) {
	if s.live != nil {
		s.live.Broadcast("tournament_changed", map[string]any{"reason": reason})
	}
}

func (s *TournamentService) visible(e *repository.TournamentEdition) bool {
	return e.State != repository.TournamentCancelled &&
		(e.RegistrationOpensAt == nil || !s.now().Before(*e.RegistrationOpensAt))
}

// announceNew tells everyone once that a tournament has appeared.
func (s *TournamentService) announceNew(e *repository.TournamentEdition) {
	if !s.visible(e) {
		return
	}
	s.openedMu.Lock()
	seen := s.announced[e.ID]
	s.announced[e.ID] = true
	s.openedMu.Unlock()
	if !seen {
		s.broadcast("created")
	}
}

func cryptoShuffle(ids []string) {
	for i := len(ids) - 1; i > 0; i-- {
		n, err := rand.Int(rand.Reader, big.NewInt(int64(i+1)))
		if err != nil {
			continue
		}
		j := int(n.Int64())
		ids[i], ids[j] = ids[j], ids[i]
	}
}

func (s *TournamentService) notify(userIDs []string, reason string) {
	if s.events == nil {
		return
	}
	for _, id := range userIDs {
		s.events.Notify(id, "tournament_changed", map[string]any{"reason": reason})
	}
}

func (s *TournamentService) pushTo(userID, title, body string) {
	if s.push == nil {
		return
	}
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	if err := s.push.SendToUser(ctx, userID, title, body); err != nil {
		slog.Warn("tournament: push failed", "userID", userID, "error", err)
	}
}

// ─── views (JSON shape = the Flutter models) ───────────────────────────────

type TournamentRoundInfoView struct {
	// Size is the number of players still in at this round (16, 8, 4, 2 …).
	Size       int       `json:"size"`
	StartsAt   time.Time `json:"starts_at"`
	MatchCount int       `json:"match_count"`
}

type TournamentPrizeView struct {
	Tier   string `json:"tier"`
	Coins  int    `json:"coins"`
	DataGB *int   `json:"data_gb,omitempty"`
	Badge  bool   `json:"badge"`
}

type TournamentEditionView struct {
	ID                    string                    `json:"id"`
	Title                 string                    `json:"title"`
	StartsAt              time.Time                 `json:"starts_at"`
	Capacity              int                       `json:"capacity"`
	RoundMinutes          int                       `json:"round_minutes"`
	NoShowMinutes         int                       `json:"no_show_minutes"`
	ReminderMinutesBefore int                       `json:"reminder_minutes_before"`
	DrawMinutesBefore     int                       `json:"draw_minutes_before"`
	FreeEntry             bool                      `json:"free_entry"`
	Rounds                []TournamentRoundInfoView `json:"rounds"`
	Prizes                []TournamentPrizeView     `json:"prizes"`
}

type TournamentSeatView struct {
	Number  int    `json:"number"`
	Initial string `json:"initial"`
	Tint    string `json:"tint"`
}

type TournamentPlayerView struct {
	ID      string `json:"id"`
	Name    string `json:"name"`
	Initial string `json:"initial"`
	Tint    string `json:"tint"`
}

type TournamentRegistrationView struct {
	Edition       TournamentEditionView `json:"edition"`
	Status        string                `json:"status"`
	Seats         []TournamentSeatView  `json:"seats"`
	MySeat        *int                  `json:"my_seat,omitempty"`
	WaitingCount  int                   `json:"waiting_count"`
	OnWaitingList bool                  `json:"on_waiting_list"`
	ReminderOn    bool                  `json:"reminder_on"`
	// LiveRound is the size of the round being played now.
	LiveRound *int                  `json:"live_round,omitempty"`
	Champion  *TournamentPlayerView `json:"champion,omitempty"`
}

// TournamentSummaryView is one card of the Tournament tab.
type TournamentSummaryView struct {
	Edition       TournamentEditionView `json:"edition"`
	Status        string                `json:"status"`
	Seated        int                   `json:"seated"`
	MySeat        *int                  `json:"my_seat,omitempty"`
	OnWaitingList bool                  `json:"on_waiting_list"`
	LiveRound     *int                  `json:"live_round,omitempty"`
	// Drawn: the bracket exists and can be opened.
	Drawn    bool                  `json:"drawn"`
	Champion *TournamentPlayerView `json:"champion,omitempty"`
}

type TournamentOverviewView struct {
	Active    []TournamentSummaryView `json:"active"`
	Completed []TournamentSummaryView `json:"completed"`
}

type TournamentMatchView struct {
	WinnerID *string `json:"winner_id,omitempty"`
	ScoreA   *int    `json:"score_a,omitempty"`
	ScoreB   *int    `json:"score_b,omitempty"`
}

type TournamentRoundView struct {
	Size     int                   `json:"size"`
	Status   string                `json:"status"`
	StartsAt time.Time             `json:"starts_at"`
	EndsAt   time.Time             `json:"ends_at"`
	Matches  []TournamentMatchView `json:"matches"`
}

type TournamentBracketView struct {
	EditionID     string                 `json:"edition_id"`
	Title         string                 `json:"title"`
	Players       []TournamentPlayerView `json:"players"`
	Rounds        []TournamentRoundView  `json:"rounds"`
	MyID          string                 `json:"my_id"`
	ChampionPrize *TournamentPrizeView   `json:"champion_prize,omitempty"`
	PrizeClaimed  bool                   `json:"prize_claimed"`
}

type TournamentBadgeView struct {
	EditionID string    `json:"edition_id"`
	Title     string    `json:"title"`
	Tier      string    `json:"tier"`
	EarnedAt  time.Time `json:"earned_at"`
}

// TournamentBadgesView is what GET /profile/badges returns.
type TournamentBadgesView struct {
	Badges []TournamentBadgeView `json:"badges"`
}

// Badges returns the «تورنمنت» badges the player has earned, newest first.
func (s *TournamentService) Badges(ctx context.Context, userID string) (*TournamentBadgesView, error) {
	badges, err := s.repo.Badges(ctx, userID)
	if err != nil {
		return nil, err
	}
	// Never nil: the JSON field is an array even with nothing to show.
	out := &TournamentBadgesView{Badges: make([]TournamentBadgeView, 0, len(badges))}
	for _, b := range badges {
		out.Badges = append(out.Badges, TournamentBadgeView{
			EditionID: b.EditionID, Title: b.Title, Tier: b.Tier, EarnedAt: b.EarnedAt,
		})
	}
	return out, nil
}

func tintFor(id string) string {
	sum := 0
	for i := 0; i < len(id); i++ {
		sum += int(id[i])
	}
	return tournamentTints[sum%4]
}

func initialOf(name string) string {
	r, _ := utf8.DecodeRuneInString(name)
	if r == utf8.RuneError {
		return "؟"
	}
	return strings.ToUpper(string(r))
}

func playerView(id, name string) TournamentPlayerView {
	return TournamentPlayerView{ID: id, Name: name, Initial: initialOf(name), Tint: tintFor(id)}
}

func prizeViews(e *repository.TournamentEdition) []TournamentPrizeView {
	champ := TournamentPrizeView{Tier: repository.TournamentTierChampion, Coins: e.PrizeChampionCoins, Badge: true}
	if e.PrizeChampionDataGB > 0 {
		t := e.PrizeChampionDataGB
		champ.DataGB = &t
	}
	return []TournamentPrizeView{
		champ,
		{Tier: repository.TournamentTierFinalist, Coins: e.PrizeFinalistCoins},
		{Tier: repository.TournamentTierSemi, Coins: e.PrizeSemiCoins, Badge: e.PrizeSemiBadge},
	}
}

func editionView(e *repository.TournamentEdition) TournamentEditionView {
	rounds := make([]TournamentRoundInfoView, e.Rounds())
	for k := range rounds {
		rounds[k] = TournamentRoundInfoView{Size: e.Capacity >> k, StartsAt: e.RoundStart(k), MatchCount: e.Capacity >> (k + 1)}
	}
	return TournamentEditionView{
		ID: e.ID, Title: e.Title, StartsAt: e.StartsAt, Capacity: e.Capacity,
		RoundMinutes: e.RoundMinutes, NoShowMinutes: e.NoShowMinutes,
		ReminderMinutesBefore: e.ReminderMinutesBefore, DrawMinutesBefore: e.DrawMinutesBefore,
		FreeEntry: true, Rounds: rounds, Prizes: prizeViews(e),
	}
}

// ─── player-facing calls ───────────────────────────────────────────────────

// load returns an edition players may see; a malformed, unknown, cancelled or
// not yet published one is ErrTournamentNoEdition.
func (s *TournamentService) load(ctx context.Context, id string) (*repository.TournamentEdition, error) {
	if !validEditionID(id) {
		return nil, ErrTournamentNoEdition
	}
	e, err := s.repo.GetEdition(ctx, id)
	if errors.Is(err, repository.ErrTournamentNotFound) {
		return nil, ErrTournamentNoEdition
	}
	if err != nil {
		return nil, fmt.Errorf("TournamentService.load: %w", err)
	}
	if !s.visible(e) {
		return nil, ErrTournamentNoEdition
	}
	return e, nil
}

// Overview lists what the Tournament tab shows: every visible edition still to
// be played (or being played) and the latest finished ones. userID is "" for a
// guest, who sees everything but has no place in any of them.
func (s *TournamentService) Overview(ctx context.Context, userID string) (*TournamentOverviewView, error) {
	active, err := s.repo.VisibleActive(ctx, s.now())
	if err != nil {
		return nil, err
	}
	done, err := s.repo.Finished(ctx, tournamentFinishedLimit)
	if err != nil {
		return nil, err
	}
	out := &TournamentOverviewView{Active: []TournamentSummaryView{}, Completed: []TournamentSummaryView{}}
	for i := range active {
		v, err := s.summary(ctx, &active[i], userID)
		if err != nil {
			return nil, err
		}
		out.Active = append(out.Active, v)
	}
	for i := range done {
		v, err := s.summary(ctx, &done[i], userID)
		if err != nil {
			return nil, err
		}
		out.Completed = append(out.Completed, v)
	}
	return out, nil
}

// RegistrationOpen reports whether some visible tournament has not been drawn
// yet (a full one counts: it has a waiting list).
func (s *TournamentService) RegistrationOpen(ctx context.Context) (bool, error) {
	now := s.now()
	active, err := s.repo.VisibleActive(ctx, now)
	if err != nil {
		return false, err
	}
	for _, e := range active {
		if e.State == repository.TournamentScheduled && now.Before(e.DrawAt()) {
			return true, nil
		}
	}
	return false, nil
}

func (s *TournamentService) summary(ctx context.Context, e *repository.TournamentEdition, userID string) (TournamentSummaryView, error) {
	v := TournamentSummaryView{Edition: editionView(e)}
	seats, err := s.repo.Seats(ctx, e.ID)
	if err != nil {
		return v, err
	}
	v.Seated = len(seats)
	entry, err := s.repo.Entry(ctx, e.ID, userID)
	if err != nil {
		return v, err
	}
	if entry != nil {
		if entry.Seat > 0 {
			seat := entry.Seat
			v.MySeat = &seat
		}
		v.OnWaitingList = entry.Waiting
	}
	v.Status = s.status(e, v.MySeat != nil, len(seats))
	v.LiveRound = s.liveSize(ctx, e)
	switch e.State {
	case repository.TournamentDrawn, repository.TournamentRunning, repository.TournamentFinished:
		v.Drawn = true
	}
	v.Champion = s.champion(ctx, e)
	return v, nil
}

// status is the edition seen from registration: open, registered, full, closed
// (drawn or about to be) or finished.
func (s *TournamentService) status(e *repository.TournamentEdition, seated bool, taken int) string {
	switch {
	case e.State == repository.TournamentFinished:
		return "finished"
	case e.State != repository.TournamentScheduled || !s.now().Before(e.DrawAt()):
		return "closed"
	case seated:
		return "registered"
	case taken >= e.Capacity:
		return "full"
	}
	return "open"
}

func (s *TournamentService) champion(ctx context.Context, e *repository.TournamentEdition) *TournamentPlayerView {
	if e.ChampionID == "" {
		return nil
	}
	names, err := s.users.GetUsernames(ctx, []string{e.ChampionID})
	if err != nil {
		slog.Warn("tournament: champion name failed", "edition", e.ID, "error", err)
		return nil
	}
	p := playerView(e.ChampionID, names[e.ChampionID])
	return &p
}

// Registration returns one edition and the caller's place in it, or nil when
// there is no such edition. userID is "" for a guest, who sees the edition and
// its seats like anyone else.
func (s *TournamentService) Registration(ctx context.Context, userID, editionID string) (*TournamentRegistrationView, error) {
	e, err := s.load(ctx, editionID)
	if errors.Is(err, ErrTournamentNoEdition) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	return s.registrationView(ctx, e, userID)
}

func (s *TournamentService) registrationView(ctx context.Context, e *repository.TournamentEdition, userID string) (*TournamentRegistrationView, error) {
	seats, err := s.repo.Seats(ctx, e.ID)
	if err != nil {
		return nil, err
	}
	entry, err := s.repo.Entry(ctx, e.ID, userID)
	if err != nil {
		return nil, err
	}
	waiting, err := s.repo.WaitingCount(ctx, e.ID)
	if err != nil {
		return nil, err
	}
	v := &TournamentRegistrationView{Edition: editionView(e), Seats: make([]TournamentSeatView, 0, len(seats)), WaitingCount: waiting}
	for _, st := range seats {
		v.Seats = append(v.Seats, TournamentSeatView{Number: st.Seat, Initial: initialOf(st.Username), Tint: tintFor(st.UserID)})
	}
	if entry != nil {
		if entry.Seat > 0 {
			seat := entry.Seat
			v.MySeat = &seat
			v.ReminderOn = entry.Reminder
		}
		v.OnWaitingList = entry.Waiting
	}
	v.Status = s.status(e, v.MySeat != nil, len(seats))
	v.LiveRound = s.liveSize(ctx, e)
	v.Champion = s.champion(ctx, e)
	if v.Status == "open" && userID != "" { // a guest first makes an account (the app asks), then a phone
		u, err := s.users.GetUserByID(ctx, userID)
		if err != nil {
			return nil, err
		}
		if u.PhoneVerifiedAt == nil {
			v.Status = "needs_verification"
		}
	}
	return v, nil
}

// liveSize is the size of the round being played now (the first undecided one
// that has opened), or nil.
func (s *TournamentService) liveSize(ctx context.Context, e *repository.TournamentEdition) *int {
	if e.State != repository.TournamentRunning {
		return nil
	}
	ms, err := s.repo.Matches(ctx, e.ID)
	if err != nil {
		return nil
	}
	k := currentRound(ms)
	if k < 0 || s.now().Before(e.RoundStart(k)) {
		return nil
	}
	size := e.Capacity >> k
	return &size
}

// currentRound is the first round with an undecided duel, or -1 when all are decided.
func currentRound(ms []repository.TournamentMatch) int {
	for _, m := range ms {
		if !m.Decided() {
			return m.Round
		}
	}
	return -1
}

func (s *TournamentService) requireVerified(ctx context.Context, userID string) error {
	u, err := s.users.GetUserByID(ctx, userID)
	if err != nil {
		return fmt.Errorf("TournamentService: load user: %w", err)
	}
	if u.PhoneVerifiedAt == nil {
		return ErrTournamentPhoneNeeded
	}
	return nil
}

// Register takes a seat. Idempotent.
func (s *TournamentService) Register(ctx context.Context, userID, editionID string) (*TournamentRegistrationView, error) {
	e, err := s.load(ctx, editionID)
	if err != nil {
		return nil, err
	}
	if err := s.requireVerified(ctx, userID); err != nil {
		return nil, err
	}
	if _, err := s.repo.Register(ctx, e.ID, userID, s.now()); err != nil {
		return nil, err
	}
	return s.registrationView(ctx, e, userID)
}

func (s *TournamentService) tellPromoted(userID string) {
	s.notify([]string{userID}, "seat")
	go s.pushTo(userID, "تورنمنت", "یه جا خالی شد و جات توی تورنمنت قطعی شد")
}

// CancelRegistration gives the seat (or waiting place) back; the longest
// waiter, if any, takes the seat and is told.
func (s *TournamentService) CancelRegistration(ctx context.Context, userID, editionID string) (*TournamentRegistrationView, error) {
	e, err := s.load(ctx, editionID)
	if err != nil {
		return nil, err
	}
	promoted, err := s.repo.Cancel(ctx, e.ID, userID, s.now())
	if err != nil {
		return nil, err
	}
	if promoted != "" {
		s.tellPromoted(promoted)
	}
	return s.registrationView(ctx, e, userID)
}

// JoinWaiting puts the caller on the waiting list of a full tournament.
func (s *TournamentService) JoinWaiting(ctx context.Context, userID, editionID string) (*TournamentRegistrationView, error) {
	e, err := s.load(ctx, editionID)
	if err != nil {
		return nil, err
	}
	if err := s.requireVerified(ctx, userID); err != nil {
		return nil, err
	}
	if err := s.repo.JoinWaiting(ctx, e.ID, userID, s.now()); err != nil {
		return nil, err
	}
	return s.registrationView(ctx, e, userID)
}

// SetReminder turns the round reminder push on or off for a seat holder.
func (s *TournamentService) SetReminder(ctx context.Context, userID, editionID string, on bool) (*TournamentRegistrationView, error) {
	e, err := s.load(ctx, editionID)
	if err != nil {
		return nil, err
	}
	if err := s.repo.SetReminder(ctx, e.ID, userID, on); err != nil {
		return nil, err
	}
	return s.registrationView(ctx, e, userID)
}

// Bracket returns the drawn bracket, or nil when none exists.
func (s *TournamentService) Bracket(ctx context.Context, userID, editionID string) (*TournamentBracketView, error) {
	e, err := s.load(ctx, editionID)
	if errors.Is(err, ErrTournamentNoEdition) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	switch e.State {
	case repository.TournamentDrawn, repository.TournamentRunning, repository.TournamentFinished:
	default:
		return nil, nil
	}
	return s.bracketView(ctx, e, userID)
}

func (s *TournamentService) bracketView(ctx context.Context, e *repository.TournamentEdition, userID string) (*TournamentBracketView, error) {
	ms, err := s.repo.Matches(ctx, e.ID)
	if err != nil {
		return nil, err
	}
	if len(ms) != e.Capacity-1 {
		return nil, nil
	}
	ids := make([]string, 0, e.Capacity)
	for _, m := range ms[:e.Capacity/2] {
		ids = append(ids, m.SlotA, m.SlotB)
	}
	names, err := s.users.GetUsernames(ctx, ids)
	if err != nil {
		return nil, err
	}
	v := &TournamentBracketView{EditionID: e.ID, Title: e.Title, MyID: userID, Players: make([]TournamentPlayerView, 0, len(ids))}
	for _, id := range ids {
		v.Players = append(v.Players, playerView(id, names[id]))
	}

	now := s.now()
	stage := currentRound(ms)
	byRound := make([][]repository.TournamentMatch, e.Rounds())
	for _, m := range ms {
		byRound[m.Round] = append(byRound[m.Round], m)
	}
	for k := range byRound {
		rv := TournamentRoundView{Size: e.Capacity >> k, StartsAt: e.RoundStart(k), EndsAt: e.RoundEnd(k)}
		switch {
		case stage < 0 || k < stage:
			rv.Status = "done"
		case k == stage && !now.Before(e.RoundStart(k)):
			rv.Status = "live"
		default:
			rv.Status = "upcoming"
		}
		for _, m := range byRound[k] {
			mv := TournamentMatchView{ScoreA: m.ScoreA, ScoreB: m.ScoreB}
			if m.WinnerID != "" {
				w := m.WinnerID
				mv.WinnerID = &w
			}
			rv.Matches = append(rv.Matches, mv)
		}
		v.Rounds = append(v.Rounds, rv)
	}
	champ := prizeViews(e)[0]
	v.ChampionPrize = &champ
	if p, err := s.repo.Prize(ctx, e.ID, userID); err == nil && p != nil {
		v.PrizeClaimed = p.Claimed
	}
	return v, nil
}

// JoinMyMatch opens (or returns) the room of the caller's duel in the live
// round. The player then connects to /ws/game/<room> like any 1v1 match.
func (s *TournamentService) JoinMyMatch(ctx context.Context, userID, editionID string) (string, error) {
	e, err := s.load(ctx, editionID)
	if err != nil {
		return "", err
	}
	if e.State != repository.TournamentDrawn && e.State != repository.TournamentRunning {
		return "", ErrTournamentNotDrawn
	}
	ms, err := s.repo.Matches(ctx, e.ID)
	if err != nil {
		return "", err
	}
	k := currentRound(ms)
	if k < 0 {
		return "", ErrTournamentNoMatch
	}
	var mine *repository.TournamentMatch
	for i := range ms {
		m := &ms[i]
		if m.Round == k && !m.Decided() && m.Ready() && (m.SlotA == userID || m.SlotB == userID) {
			mine = m
			break
		}
	}
	if mine == nil {
		return "", ErrTournamentNoMatch
	}
	now := s.now()
	if now.Before(e.RoundStart(k)) {
		return "", ErrTournamentNotStarted
	}
	snap := s.rooms.TournamentSnapshot(mine.RoomID)
	if !snap.Started && !now.Before(e.RoundStart(k).Add(time.Duration(e.NoShowMinutes)*time.Minute)) {
		return "", ErrTournamentLate
	}
	s.rooms.OpenTournamentRoom(mine.RoomID, [2]string{mine.SlotA, mine.SlotB}, e.RoundEnd(k), s)
	return mine.RoomID, nil
}

// ClaimPrize pays the caller's prize (coins; the champion's data package is
// paid by hand from the admin list). Idempotent: a second claim changes
// nothing and returns the bracket.
func (s *TournamentService) ClaimPrize(ctx context.Context, userID, editionID string) (*TournamentBracketView, error) {
	e, err := s.load(ctx, editionID)
	if err != nil {
		return nil, err
	}
	prize, err := s.repo.Prize(ctx, e.ID, userID)
	if err != nil {
		return nil, err
	}
	if prize == nil {
		return nil, ErrTournamentNoPrize
	}
	if !prize.Claimed {
		if _, err := s.repo.ClaimPrize(ctx, e.ID, userID); err != nil && !errors.Is(err, repository.ErrTournamentNotFound) {
			return nil, err
		}
	}
	return s.bracketView(ctx, e, userID)
}

// ─── results ───────────────────────────────────────────────────────────────

// TournamentMatchFinished implements ws.TournamentReporter: the room's game ended.
func (s *TournamentService) TournamentMatchFinished(roomID, winnerID string, scores map[string]int) {
	ctx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
	defer cancel()
	editionID, m, err := s.repo.MatchByRoom(ctx, roomID)
	if err != nil {
		slog.Error("tournament: result for an unknown room", "room", roomID, "error", err)
		return
	}
	if m.Decided() {
		return
	}
	if winnerID == "" || (winnerID != m.SlotA && winnerID != m.SlotB) {
		winnerID = s.tieBreak(ctx, editionID, m, scores)
	}
	s.decide(ctx, editionID, m, winnerID, "played", scores)
}

// tieBreak picks a winner when the game gave none: the higher score, then the
// lower seat number.
func (s *TournamentService) tieBreak(ctx context.Context, editionID string, m repository.TournamentMatch, scores map[string]int) string {
	if scores[m.SlotA] != scores[m.SlotB] {
		if scores[m.SlotA] > scores[m.SlotB] {
			return m.SlotA
		}
		return m.SlotB
	}
	return s.lowerSeat(ctx, editionID, m.SlotA, m.SlotB)
}

func (s *TournamentService) lowerSeat(ctx context.Context, editionID, a, b string) string {
	seats, err := s.repo.SeatOf(ctx, editionID, a, b)
	if err != nil || seats[a] == 0 || seats[b] == 0 || seats[a] <= seats[b] {
		return a
	}
	return b
}

// decide records the winner (idempotently) and does what follows from it.
func (s *TournamentService) decide(ctx context.Context, editionID string, m repository.TournamentMatch, winner, result string, scores map[string]int) {
	in := repository.ResultInput{EditionID: editionID, Round: m.Round, Idx: m.Idx, WinnerID: winner, Result: result}
	if scores != nil {
		a, b := scores[m.SlotA], scores[m.SlotB]
		in.ScoreA, in.ScoreB = &a, &b
	}
	out, err := s.repo.ApplyResult(ctx, in, s.now())
	if err != nil {
		slog.Error("tournament: apply result failed", "edition", editionID, "round", m.Round, "idx", m.Idx, "error", err)
		return
	}
	if !out.Applied {
		return
	}
	if parts, err := s.repo.Participants(ctx, editionID); err == nil {
		s.notify(parts, "result")
	}
	if out.Finished {
		s.onFinished(ctx, editionID, out.Prizes)
	}
}

// onFinished pays the non-champion prizes through the reward inbox and tells
// the champion. Safe to repeat: rewards are idempotent per (user, kind, edition).
func (s *TournamentService) onFinished(ctx context.Context, editionID string, prizes []repository.TournamentPrize) {
	s.settleInbox(ctx, prizes)
	for _, p := range prizes {
		if p.Tier == repository.TournamentTierChampion {
			go s.pushTo(p.UserID, "قهرمان تورنمنت!", "قهرمان شدی! جایزه برات ارسال میشه")
		}
	}
}

func (s *TournamentService) settleInbox(ctx context.Context, prizes []repository.TournamentPrize) {
	for _, p := range prizes {
		if p.Tier == repository.TournamentTierChampion {
			continue
		}
		if _, err := s.users.CreateInboxReward(ctx, p.UserID, TournamentPrizeKind, p.EditionID, p.Tier, p.Coins); err != nil {
			slog.Error("tournament: prize reward failed", "edition", p.EditionID, "user", p.UserID, "error", err)
			continue
		}
		if err := s.repo.SettlePrize(ctx, p.EditionID, p.UserID); err != nil {
			slog.Error("tournament: settle prize failed", "edition", p.EditionID, "user", p.UserID, "error", err)
		}
	}
}

// ─── ticker ────────────────────────────────────────────────────────────────

// Run drives the editions until ctx ends: draw, reminders, round start,
// no-shows and window ends.
func (s *TournamentService) Run(ctx context.Context) {
	t := time.NewTicker(tournamentTickEvery)
	defer t.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-t.C:
			s.Tick(ctx)
		}
	}
}

// Tick makes one pass over the active editions. It only moves things forward
// and every step is idempotent, so it is safe to call as often as wanted.
func (s *TournamentService) Tick(ctx context.Context) {
	eds, err := s.repo.ActiveEditions(ctx)
	if err != nil {
		slog.Error("tournament: tick could not list editions", "error", err)
		return
	}
	now := s.now()
	for i := range eds {
		e := &eds[i]
		if e.State == repository.TournamentScheduled && e.RegistrationOpensAt != nil {
			s.announceNew(e)
		}
		s.remind(ctx, e, now)
		if e.State == repository.TournamentScheduled {
			if !now.Before(e.DrawAt()) {
				s.draw(ctx, e, now)
			}
			continue
		}
		s.enforce(ctx, e, now)
	}
	// Heal prizes whose inbox row was not created (crash between the two steps).
	if unsettled, err := s.repo.UnsettledPrizes(ctx); err == nil && len(unsettled) > 0 {
		s.settleInbox(ctx, unsettled)
	}
}

func (s *TournamentService) draw(ctx context.Context, e *repository.TournamentEdition, now time.Time) {
	out, err := s.repo.Draw(ctx, e.ID, now, s.shuffle)
	if err != nil {
		slog.Error("tournament: draw failed", "edition", e.ID, "error", err)
		return
	}
	switch {
	case out.Drawn:
		slog.Info("tournament: drawn", "edition", e.ID)
		s.notify(out.Players, "draw")
		s.notify(out.Waiting, "draw")
	case out.Cancelled:
		slog.Warn("tournament: cancelled, too few players", "edition", e.ID, "seated", len(out.Players))
		s.notify(out.Players, "cancelled")
		s.notify(out.Waiting, "cancelled")
		for _, id := range out.Players {
			go s.pushTo(id, "تورنمنت", "این دورهٔ تورنمنت به اندازهٔ کافی بازیکن نداشت و برگزار نمی‌شه")
		}
	}
}

// remind sends the «round starts soon» push to opted-in players still alive.
func (s *TournamentService) remind(ctx context.Context, e *repository.TournamentEdition, now time.Time) {
	for k := e.Rounds() - 1; k >= 0; k-- {
		at := e.RoundStart(k).Add(-time.Duration(e.ReminderMinutesBefore) * time.Minute)
		if now.Before(at) || !now.Before(e.RoundStart(k)) {
			continue
		}
		first, err := s.repo.ClaimReminder(ctx, e.ID, k)
		if err != nil || !first {
			return
		}
		ids, err := s.repo.ReminderRecipients(ctx, e.ID)
		if err != nil {
			slog.Error("tournament: reminder recipients failed", "edition", e.ID, "error", err)
			return
		}
		body := fmt.Sprintf("%s تورنمنت تا چند دقیقهٔ دیگه شروع می‌شه", tournamentRoundName(e.Capacity>>k))
		for _, id := range ids {
			go s.pushTo(id, "تورنمنت", body)
		}
		return
	}
}

// enforce applies the no-show and window-end rules to every undecided duel of
// a drawn / running edition.
func (s *TournamentService) enforce(ctx context.Context, e *repository.TournamentEdition, now time.Time) {
	ms, err := s.repo.Matches(ctx, e.ID)
	if err != nil {
		slog.Error("tournament: tick could not load matches", "edition", e.ID, "error", err)
		return
	}
	if k := currentRound(ms); k >= 0 && !now.Before(e.RoundStart(k)) {
		if e.State == repository.TournamentDrawn {
			if err := s.repo.MarkRunning(ctx, e.ID); err != nil {
				slog.Error("tournament: mark running failed", "edition", e.ID, "error", err)
			}
		}
		// Every round start (not only the first) tells the players, so a
		// bracket that is open turns its «شروع بازی» on by itself.
		if s.markOpened(e.ID, k) {
			s.notify(mustParticipants(ctx, s.repo, e.ID), "round")
		}
	}
	for _, m := range ms {
		if m.Decided() || !m.Ready() || now.Before(e.RoundStart(m.Round)) {
			continue
		}
		s.enforceMatch(ctx, e, m, now)
	}
}

// markOpened records that round k's start was announced; false when it
// already was.
func (s *TournamentService) markOpened(editionID string, k int) bool {
	s.openedMu.Lock()
	defer s.openedMu.Unlock()
	if s.opened[editionID] > k {
		return false
	}
	s.opened[editionID] = k + 1
	return true
}

func mustParticipants(ctx context.Context, r *repository.TournamentRepository, editionID string) []string {
	ids, _ := r.Participants(ctx, editionID)
	return ids
}

func (s *TournamentService) enforceMatch(ctx context.Context, e *repository.TournamentEdition, m repository.TournamentMatch, now time.Time) {
	snap := s.rooms.TournamentSnapshot(m.RoomID)
	end := e.RoundEnd(m.Round)
	if snap.Started || snap.Over {
		if now.Before(end) {
			return // being played inside its window
		}
		// Window closed with the game unfinished: higher score takes it.
		winner := s.tieBreak(ctx, e.ID, m, snap.Scores)
		s.decide(ctx, e.ID, m, winner, "timeout", snap.Scores)
		s.rooms.SettleTournamentRoom(m.RoomID, winner)
		return
	}
	deadline := e.RoundStart(m.Round).Add(time.Duration(e.NoShowMinutes) * time.Minute)
	if now.Before(deadline) {
		return
	}
	present := map[string]bool{}
	for _, id := range snap.Present {
		present[id] = true
	}
	var winner string
	switch {
	case present[m.SlotA] && !present[m.SlotB]:
		winner = m.SlotA
	case present[m.SlotB] && !present[m.SlotA]:
		winner = m.SlotB
	default:
		winner = s.lowerSeat(ctx, e.ID, m.SlotA, m.SlotB)
	}
	s.decide(ctx, e.ID, m, winner, "no_show", nil)
	s.rooms.SettleTournamentRoom(m.RoomID, winner)
}

// ─── admin ─────────────────────────────────────────────────────────────────

// TournamentEditionInput is what the admin sends. Times are RFC 3339.
type TournamentEditionInput struct {
	Title                 string     `json:"title"`
	StartsAt              time.Time  `json:"starts_at"`
	RegistrationOpensAt   *time.Time `json:"registration_opens_at"`
	Capacity              *int       `json:"capacity"`
	RoundMinutes          *int       `json:"round_minutes"`
	NoShowMinutes         *int       `json:"no_show_minutes"`
	ReminderMinutesBefore *int       `json:"reminder_minutes_before"`
	DrawMinutesBefore     *int       `json:"draw_minutes_before"`
	PrizeChampionCoins    *int       `json:"prize_champion_coins"`
	PrizeChampionDataGB   *int       `json:"prize_champion_data_gb"`
	PrizeFinalistCoins    *int       `json:"prize_finalist_coins"`
	PrizeSemiCoins        *int       `json:"prize_semi_coins"`
	PrizeSemiBadge        *bool      `json:"prize_semi_badge"`
}

func orInt(p *int, def int) int {
	if p == nil {
		return def
	}
	return *p
}

func (in TournamentEditionInput) toRepo() (repository.TournamentEditionInput, error) {
	title := strings.TrimSpace(in.Title)
	out := repository.TournamentEditionInput{
		Title:                 title,
		StartsAt:              in.StartsAt,
		RegistrationOpensAt:   in.RegistrationOpensAt,
		Capacity:              orInt(in.Capacity, 16),
		RoundMinutes:          orInt(in.RoundMinutes, 30),
		NoShowMinutes:         orInt(in.NoShowMinutes, 5),
		ReminderMinutesBefore: orInt(in.ReminderMinutesBefore, 10),
		DrawMinutesBefore:     orInt(in.DrawMinutesBefore, 5),
		PrizeChampionCoins:    orInt(in.PrizeChampionCoins, 1000),
		PrizeChampionDataGB:   orInt(in.PrizeChampionDataGB, 30),
		PrizeFinalistCoins:    orInt(in.PrizeFinalistCoins, 500),
		PrizeSemiCoins:        orInt(in.PrizeSemiCoins, 200),
		PrizeSemiBadge:        in.PrizeSemiBadge == nil || *in.PrizeSemiBadge,
	}
	switch {
	case title == "" || utf8.RuneCountInString(title) > 80,
		in.StartsAt.IsZero(),
		!slices.Contains(tournamentCapacities, out.Capacity),
		out.RoundMinutes < tournamentMinRoundMinutes || out.RoundMinutes > 240,
		out.NoShowMinutes < 1 || out.NoShowMinutes >= out.RoundMinutes,
		out.ReminderMinutesBefore < 0, out.DrawMinutesBefore < 0,
		out.PrizeChampionCoins < 0, out.PrizeChampionDataGB < 0,
		out.PrizeFinalistCoins < 0, out.PrizeSemiCoins < 0,
		out.RegistrationOpensAt != nil && !out.RegistrationOpensAt.Before(in.StartsAt):
		return out, ErrInvalidTournament
	}
	return out, nil
}

// TournamentAdminView is an edition as the admin sees it.
type TournamentAdminView struct {
	ID                    string     `json:"id"`
	Title                 string     `json:"title"`
	State                 string     `json:"state"`
	StartsAt              time.Time  `json:"starts_at"`
	Capacity              int        `json:"capacity"`
	DrawAt                time.Time  `json:"draw_at"`
	RegistrationOpensAt   *time.Time `json:"registration_opens_at,omitempty"`
	RoundMinutes          int        `json:"round_minutes"`
	NoShowMinutes         int        `json:"no_show_minutes"`
	ReminderMinutesBefore int        `json:"reminder_minutes_before"`
	DrawMinutesBefore     int        `json:"draw_minutes_before"`
	PrizeChampionCoins    int        `json:"prize_champion_coins"`
	PrizeChampionDataGB   int        `json:"prize_champion_data_gb"`
	PrizeFinalistCoins    int        `json:"prize_finalist_coins"`
	PrizeSemiCoins        int        `json:"prize_semi_coins"`
	PrizeSemiBadge        bool       `json:"prize_semi_badge"`
	Seated                int        `json:"seated"`
	Waiting               int        `json:"waiting"`
	ChampionID            string     `json:"champion_id,omitempty"`
	ChampionUsername      string     `json:"champion_username,omitempty"`
	// ChampionDataPending: the champion's data package is not yet recorded as paid.
	ChampionDataPending bool `json:"champion_data_pending"`
}

func (s *TournamentService) adminView(ctx context.Context, e repository.TournamentEdition) TournamentAdminView {
	v := TournamentAdminView{
		ID: e.ID, Title: e.Title, State: e.State, StartsAt: e.StartsAt, DrawAt: e.DrawAt(), Capacity: e.Capacity,
		RegistrationOpensAt: e.RegistrationOpensAt, RoundMinutes: e.RoundMinutes,
		NoShowMinutes: e.NoShowMinutes, ReminderMinutesBefore: e.ReminderMinutesBefore,
		DrawMinutesBefore: e.DrawMinutesBefore, PrizeChampionCoins: e.PrizeChampionCoins,
		PrizeChampionDataGB: e.PrizeChampionDataGB, PrizeFinalistCoins: e.PrizeFinalistCoins,
		PrizeSemiCoins: e.PrizeSemiCoins, PrizeSemiBadge: e.PrizeSemiBadge, ChampionID: e.ChampionID,
	}
	if seats, err := s.repo.Seats(ctx, e.ID); err == nil {
		v.Seated = len(seats)
	}
	v.Waiting, _ = s.repo.WaitingCount(ctx, e.ID)
	if e.ChampionID != "" {
		if names, err := s.users.GetUsernames(ctx, []string{e.ChampionID}); err == nil {
			v.ChampionUsername = names[e.ChampionID]
		}
		if e.PrizeChampionDataGB > 0 {
			// Pending until an admin records the by-hand payment.
			if ps, err := s.repo.AdminPrizes(ctx, e.ID); err == nil {
				for _, p := range ps {
					if p.Tier == repository.TournamentTierChampion {
						v.ChampionDataPending = p.DataPaidAt == nil
					}
				}
			}
		}
	}
	return v
}

func tournamentTarget(id string) AuditTarget { return AuditTarget{Type: "tournament_edition", ID: id} }

func (s *TournamentService) AdminList(ctx context.Context) ([]TournamentAdminView, error) {
	eds, err := s.repo.ListEditions(ctx, 50)
	if err != nil {
		return nil, err
	}
	out := make([]TournamentAdminView, 0, len(eds))
	for _, e := range eds {
		out = append(out, s.adminView(ctx, e))
	}
	return out, nil
}

func (s *TournamentService) AdminCreate(ctx context.Context, actor AuditActor, in TournamentEditionInput, reason string) (*TournamentAdminView, error) {
	reason, err := ReasonFor(actor, reason)
	if err != nil {
		return nil, err
	}
	ri, err := in.toRepo()
	if err != nil {
		return nil, err
	}
	if !ri.StartsAt.After(s.now()) {
		return nil, ErrInvalidTournament
	}
	e, err := s.repo.CreateEdition(ctx, ri, actor.Name)
	if err != nil {
		return nil, err
	}
	s.announceNew(e)
	s.audit.LogRecord(ctx, actor, "tournament.create", tournamentTarget(e.ID), map[string]any{"reason": reason, "title": e.Title, "starts_at": e.StartsAt})
	v := s.adminView(ctx, *e)
	return &v, nil
}

// AdminUpdate changes the schedule, prizes or title of an edition that has not
// been drawn yet.
func (s *TournamentService) AdminUpdate(ctx context.Context, actor AuditActor, id string, in TournamentEditionInput, reason string) (*TournamentAdminView, error) {
	reason, err := ReasonFor(actor, reason)
	if err != nil {
		return nil, err
	}
	ri, err := in.toRepo()
	if err != nil {
		return nil, err
	}
	if !validEditionID(id) {
		return nil, repository.ErrTournamentNotFound
	}
	e, promoted, err := s.repo.UpdateEdition(ctx, id, ri)
	if errors.Is(err, repository.ErrTournamentClosed) {
		return nil, ErrTournamentNotEditable
	}
	if err != nil {
		return nil, err
	}
	for _, userID := range promoted {
		s.tellPromoted(userID)
	}
	s.broadcast("updated")
	s.audit.LogRecord(ctx, actor, "tournament.update", tournamentTarget(id), map[string]any{"reason": reason, "title": e.Title, "starts_at": e.StartsAt})
	v := s.adminView(ctx, *e)
	return &v, nil
}

func (s *TournamentService) AdminCancel(ctx context.Context, actor AuditActor, id, reason string) (*TournamentAdminView, error) {
	reason, err := ReasonFor(actor, reason)
	if err != nil {
		return nil, err
	}
	if !validEditionID(id) {
		return nil, repository.ErrTournamentNotFound
	}
	e, err := s.repo.CancelEdition(ctx, id)
	if err != nil {
		return nil, err
	}
	if parts, err := s.repo.Participants(ctx, id); err == nil {
		s.notify(parts, "cancelled")
	}
	s.broadcast("cancelled")
	s.audit.LogRecord(ctx, actor, "tournament.cancel", tournamentTarget(id), map[string]any{"reason": reason})
	v := s.adminView(ctx, *e)
	return &v, nil
}

// AdminRemovePlayer takes a player out of an edition that has not been drawn
// yet: their seat (the longest waiter, if any, moves in and is told) or their
// waiting-list place. The removed player is not told, their app just reloads;
// they may register again.
func (s *TournamentService) AdminRemovePlayer(ctx context.Context, actor AuditActor, editionID, userID, reason string) (*TournamentAdminView, error) {
	reason, err := ReasonFor(actor, reason)
	if err != nil {
		return nil, err
	}
	if !validEditionID(editionID) || !validEditionID(userID) {
		return nil, repository.ErrTournamentNotFound
	}
	e, err := s.repo.GetEdition(ctx, editionID)
	if err != nil {
		return nil, err
	}
	entry, err := s.repo.Entry(ctx, editionID, userID)
	if err != nil {
		return nil, err
	}
	if entry == nil {
		return nil, repository.ErrTournamentNotEntered
	}
	promoted, err := s.repo.Cancel(ctx, editionID, userID, s.now())
	if errors.Is(err, repository.ErrTournamentClosed) {
		return nil, ErrTournamentNotEditable
	}
	if err != nil {
		return nil, err
	}
	if promoted != "" {
		s.tellPromoted(promoted)
	}
	s.broadcast("updated")
	s.audit.LogRecord(ctx, actor, "tournament.remove_player", tournamentTarget(editionID),
		map[string]any{"reason": reason, "user_id": userID, "seat": entry.Seat, "promoted": promoted})
	v := s.adminView(ctx, *e)
	return &v, nil
}

// ─── admin detail ──────────────────────────────────────────────────────────

type TournamentAdminPlayer struct {
	UserID   string `json:"user_id"`
	Username string `json:"username"`
	Phone    string `json:"phone"`
	Reminder bool   `json:"reminder"`
	// Seat is the seat number; 0 on the waiting list.
	Seat         int        `json:"seat"`
	WaitingSince *time.Time `json:"waiting_since,omitempty"`
	// Status: alive | out | champion once the bracket exists, else "".
	Status string `json:"status,omitempty"`
}

type TournamentAdminSide struct {
	UserID   string `json:"user_id,omitempty"`
	Username string `json:"username,omitempty"`
}

type TournamentAdminMatch struct {
	Idx       int             `json:"idx"`
	A         TournamentAdminSide `json:"a"`
	B         TournamentAdminSide `json:"b"`
	WinnerID  string          `json:"winner_id,omitempty"`
	ScoreA    *int            `json:"score_a,omitempty"`
	ScoreB    *int            `json:"score_b,omitempty"`
	Result    string          `json:"result,omitempty"`
	DecidedAt *time.Time      `json:"decided_at,omitempty"`
	// RoomID links to the match in /matches once played.
	RoomID string `json:"room_id"`
}

type TournamentAdminRound struct {
	Size     int                `json:"size"`
	StartsAt time.Time          `json:"starts_at"`
	EndsAt   time.Time          `json:"ends_at"`
	Matches  []TournamentAdminMatch `json:"matches"`
}

type TournamentAdminPrize struct {
	UserID     string     `json:"user_id"`
	Username   string     `json:"username"`
	Phone      string     `json:"phone"`
	Tier       string     `json:"tier"`
	Coins      int        `json:"coins"`
	DataGB     int        `json:"data_gb"`
	Badge      bool       `json:"badge"`
	Claimed    bool       `json:"claimed"`
	DataPaidAt *time.Time `json:"data_paid_at,omitempty"`
	DataPaidBy string     `json:"data_paid_by,omitempty"`
}

// TournamentAdminDetail is everything the admin sees on one edition's page.
type TournamentAdminDetail struct {
	Edition TournamentAdminView     `json:"edition"`
	Players []TournamentAdminPlayer `json:"players"`
	Waiting []TournamentAdminPlayer `json:"waiting"`
	Rounds  []TournamentAdminRound  `json:"rounds"`
	Prizes  []TournamentAdminPrize  `json:"prizes"`
}

// validEditionID guards the UUID column: a malformed id is "not found", not a
// database error.
func validEditionID(id string) bool {
	if len(id) != 36 {
		return false
	}
	for i, c := range id {
		switch {
		case i == 8 || i == 13 || i == 18 || i == 23:
			if c != '-' {
				return false
			}
		case !(c >= '0' && c <= '9' || c >= 'a' && c <= 'f' || c >= 'A' && c <= 'F'):
			return false
		}
	}
	return true
}

func (s *TournamentService) AdminGet(ctx context.Context, id string) (*TournamentAdminDetail, error) {
	if !validEditionID(id) {
		return nil, repository.ErrTournamentNotFound
	}
	e, err := s.repo.GetEdition(ctx, id)
	if err != nil {
		return nil, err
	}
	entries, err := s.repo.AdminEntries(ctx, id)
	if err != nil {
		return nil, err
	}
	ms, err := s.repo.Matches(ctx, id)
	if err != nil {
		return nil, err
	}
	prizes, err := s.repo.AdminPrizes(ctx, id)
	if err != nil {
		return nil, err
	}

	// Who is still alive: lost = decided duel whose winner is the other side.
	out := map[string]bool{}
	ids := []string{}
	for _, m := range ms {
		for _, p := range []string{m.SlotA, m.SlotB} {
			if p != "" {
				ids = append(ids, p)
			}
		}
		if m.WinnerID != "" {
			loser := m.SlotA
			if m.WinnerID == m.SlotA {
				loser = m.SlotB
			}
			out[loser] = true
		}
	}
	names, err := s.users.GetUsernames(ctx, ids)
	if err != nil {
		return nil, err
	}

	d := &TournamentAdminDetail{
		Edition: s.adminView(ctx, *e),
		Players: []TournamentAdminPlayer{}, Waiting: []TournamentAdminPlayer{},
		Rounds: []TournamentAdminRound{}, Prizes: make([]TournamentAdminPrize, 0, len(prizes)),
	}
	for _, en := range entries {
		p := TournamentAdminPlayer{UserID: en.UserID, Username: en.Username, Phone: en.Phone, Reminder: en.Reminder, Seat: en.Seat, WaitingSince: en.WaitingSince}
		if en.Seat == 0 {
			d.Waiting = append(d.Waiting, p)
			continue
		}
		if len(ms) > 0 {
			switch {
			case en.UserID == e.ChampionID:
				p.Status = "champion"
			case out[en.UserID]:
				p.Status = "out"
			default:
				p.Status = "alive"
			}
		}
		d.Players = append(d.Players, p)
	}
	for k := 0; k < e.Rounds() && len(ms) > 0; k++ {
		r := TournamentAdminRound{Size: e.Capacity >> k, StartsAt: e.RoundStart(k), EndsAt: e.RoundEnd(k), Matches: []TournamentAdminMatch{}}
		for _, m := range ms {
			if m.Round != k {
				continue
			}
			am := TournamentAdminMatch{
				Idx: m.Idx, A: TournamentAdminSide{UserID: m.SlotA, Username: names[m.SlotA]}, B: TournamentAdminSide{UserID: m.SlotB, Username: names[m.SlotB]},
				WinnerID: m.WinnerID, ScoreA: m.ScoreA, ScoreB: m.ScoreB, Result: m.Result, DecidedAt: m.DecidedAt, RoomID: m.RoomID,
			}
			r.Matches = append(r.Matches, am)
		}
		d.Rounds = append(d.Rounds, r)
	}
	for _, p := range prizes {
		d.Prizes = append(d.Prizes, TournamentAdminPrize(p))
	}
	return d, nil
}

// AdminMarkDataPaid records that the player's data package was sent by hand.
func (s *TournamentService) AdminMarkDataPaid(ctx context.Context, actor AuditActor, editionID, userID, reason string) (*TournamentAdminPrize, error) {
	reason, err := ReasonFor(actor, reason)
	if err != nil {
		return nil, err
	}
	if !validEditionID(editionID) || !validEditionID(userID) {
		return nil, repository.ErrTournamentNotFound
	}
	p, err := s.repo.MarkDataPaid(ctx, editionID, userID, actor.Name)
	if err != nil {
		return nil, err
	}
	s.audit.LogRecord(ctx, actor, "tournament.data_paid", tournamentTarget(editionID),
		map[string]any{"reason": reason, "user_id": userID, "data_gb": p.DataGB})
	v := TournamentAdminPrize(*p)
	return &v, nil
}
