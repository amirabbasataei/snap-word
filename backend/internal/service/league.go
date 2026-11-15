package service

import (
	"context"
	"crypto/rand"
	"errors"
	"fmt"
	"log/slog"
	"math/big"
	"strings"
	"sync"
	"time"
	"unicode/utf8"

	"wordchain/backend/internal/repository"
	"wordchain/backend/internal/ws"
)

// League service errors (the handler maps them to HTTP codes).
var (
	ErrLeagueNoEdition    = errors.New("no league scheduled")
	ErrLeaguePhoneNeeded  = errors.New("league needs a verified phone number")
	ErrLeagueNotStarted   = errors.New("the league round has not started")
	ErrLeagueNoMatch      = errors.New("no league match to play")
	ErrLeagueLate         = errors.New("too late to join the league match")
	ErrLeagueNoPrize      = errors.New("no league prize")
	ErrLeagueNotDrawn     = errors.New("the league has not been drawn")
	ErrInvalidLeague      = errors.New("invalid league edition")
	ErrLeagueNotEditable  = errors.New("the league can no longer be changed")
	leagueRoundKindNames  = [4]string{"round_of_16", "quarter_final", "semi_final", "final"}
	leagueRoundPushNames  = [4]string{"یک‌هشتم نهایی", "یک‌چهارم نهایی", "نیمه‌نهایی", "فینال"}
	leagueTints           = [4]string{"indigo", "coral", "teal", "amber"}
	leagueFinishedVisible = 48 * time.Hour
)

// LeaguePrizeKind is the inbox_rewards kind of a non-champion league prize.
const LeaguePrizeKind = "league_prize"

// leagueMinRoundMinutes is the shortest round the admin may schedule (the
// same floor as migration 025's CHECK on round_minutes).
const leagueMinRoundMinutes = 5

// leagueTickEvery is how often the league ticker looks at running editions.
const leagueTickEvery = 5 * time.Second

// LeagueRooms is the part of ws.Hub the league needs.
type LeagueRooms interface {
	OpenLeagueRoom(roomID string, players [2]string, endsAt time.Time, reporter ws.LeagueReporter) *ws.Room
	LeagueSnapshot(roomID string) ws.LeagueSnapshot
	SettleLeagueRoom(roomID, winnerID string)
}

type leagueUsers interface {
	GetUserByID(ctx context.Context, id string) (*repository.User, error)
	GetUsernames(ctx context.Context, userIDs []string) (map[string]string, error)
	CreateInboxReward(ctx context.Context, userID, kind, ref, detail string, coins int) (bool, error)
}

type leaguePusher interface {
	SendToUser(ctx context.Context, userID, title, body string) error
}

// LeagueService runs «لیگ حذفی» editions: seats, the draw, duels and prizes.
// Rules (also in docs/league.md):
//   - 16 seats, free entry, a verified phone number to take one; a full league
//     has a first-come waiting list that fills seats freed before the draw.
//   - The draw happens `draw_minutes_before` the first round. With fewer than
//     16 players the edition is cancelled.
//   - Round k opens `k × round_minutes` after the first round. A duel is
//     played in a normal 1v1 room (free, unrated).
//   - No-show: if a duel's game has not started `no_show_minutes` after its
//     round opened, the player who is in the room wins; if neither is there,
//     the one with the lower seat number (registered first) advances.
//   - Window end: a game still running when the round's window closes goes to
//     the higher score (tie: lower seat).
//   - A disconnect that outlasts the room's 30 s grace, a forfeit and a
//     declined continue are ordinary game losses.
type LeagueService struct {
	repo    *repository.LeagueRepository
	users   leagueUsers
	rooms   LeagueRooms
	push    leaguePusher
	events  UserNotifier
	audit   *AuditService
	now     func() time.Time
	shuffle func([]string)

	// opened[edition] = the number of rounds whose start was already announced
	// to the players (in memory: a restart may announce a round once more,
	// which only makes the clients reload).
	openedMu sync.Mutex
	opened   map[string]int
}

func NewLeagueService(repo *repository.LeagueRepository, users leagueUsers, rooms LeagueRooms, push leaguePusher, audit *AuditService) *LeagueService {
	return &LeagueService{
		repo: repo, users: users, rooms: rooms, push: push, audit: audit,
		now: time.Now, shuffle: cryptoShuffle, opened: map[string]int{},
	}
}

// SetNotifier wires the user event socket (nil in tests).
func (s *LeagueService) SetNotifier(n UserNotifier) { s.events = n }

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

func (s *LeagueService) notify(userIDs []string, reason string) {
	if s.events == nil {
		return
	}
	for _, id := range userIDs {
		s.events.Notify(id, "league_changed", map[string]any{"reason": reason})
	}
}

func (s *LeagueService) pushTo(userID, title, body string) {
	if s.push == nil {
		return
	}
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	if err := s.push.SendToUser(ctx, userID, title, body); err != nil {
		slog.Warn("league: push failed", "userID", userID, "error", err)
	}
}

// ─── views (JSON shape = the Flutter models) ───────────────────────────────

type LeagueRoundInfoView struct {
	Kind       string    `json:"kind"`
	StartsAt   time.Time `json:"starts_at"`
	MatchCount int       `json:"match_count"`
}

type LeaguePrizeView struct {
	Tier        string `json:"tier"`
	Coins       int    `json:"coins"`
	ChargeToman *int   `json:"charge_toman,omitempty"`
	Badge       bool   `json:"badge"`
}

type LeagueEditionView struct {
	ID                    string                `json:"id"`
	Title                 string                `json:"title"`
	StartsAt              time.Time             `json:"starts_at"`
	Capacity              int                   `json:"capacity"`
	RoundMinutes          int                   `json:"round_minutes"`
	NoShowMinutes         int                   `json:"no_show_minutes"`
	ReminderMinutesBefore int                   `json:"reminder_minutes_before"`
	DrawMinutesBefore     int                   `json:"draw_minutes_before"`
	FreeEntry             bool                  `json:"free_entry"`
	Rounds                []LeagueRoundInfoView `json:"rounds"`
	Prizes                []LeaguePrizeView     `json:"prizes"`
}

type LeagueSeatView struct {
	Number  int    `json:"number"`
	Initial string `json:"initial"`
	Tint    string `json:"tint"`
}

type LeagueRegistrationView struct {
	Edition       LeagueEditionView `json:"edition"`
	Status        string            `json:"status"`
	Seats         []LeagueSeatView  `json:"seats"`
	MySeat        *int              `json:"my_seat,omitempty"`
	WaitingCount  int               `json:"waiting_count"`
	OnWaitingList bool              `json:"on_waiting_list"`
	ReminderOn    bool              `json:"reminder_on"`
	LiveRound     *string           `json:"live_round,omitempty"`
}

type LeaguePlayerView struct {
	ID      string `json:"id"`
	Name    string `json:"name"`
	Initial string `json:"initial"`
	Tint    string `json:"tint"`
}

type LeagueMatchView struct {
	WinnerID *string `json:"winner_id,omitempty"`
	ScoreA   *int    `json:"score_a,omitempty"`
	ScoreB   *int    `json:"score_b,omitempty"`
}

type LeagueRoundView struct {
	Kind     string            `json:"kind"`
	Status   string            `json:"status"`
	StartsAt time.Time         `json:"starts_at"`
	EndsAt   time.Time         `json:"ends_at"`
	Matches  []LeagueMatchView `json:"matches"`
}

type LeagueBracketView struct {
	EditionID     string             `json:"edition_id"`
	Players       []LeaguePlayerView `json:"players"`
	Rounds        []LeagueRoundView  `json:"rounds"`
	MyID          string             `json:"my_id"`
	ChampionPrize *LeaguePrizeView   `json:"champion_prize,omitempty"`
	PrizeClaimed  bool               `json:"prize_claimed"`
}

func tintFor(id string) string {
	sum := 0
	for i := 0; i < len(id); i++ {
		sum += int(id[i])
	}
	return leagueTints[sum%4]
}

func initialOf(name string) string {
	r, _ := utf8.DecodeRuneInString(name)
	if r == utf8.RuneError {
		return "؟"
	}
	return strings.ToUpper(string(r))
}

func prizeViews(e *repository.LeagueEdition) []LeaguePrizeView {
	champ := LeaguePrizeView{Tier: repository.LeagueTierChampion, Coins: e.PrizeChampionCoins, Badge: true}
	if e.PrizeChampionToman > 0 {
		t := e.PrizeChampionToman
		champ.ChargeToman = &t
	}
	return []LeaguePrizeView{
		champ,
		{Tier: repository.LeagueTierFinalist, Coins: e.PrizeFinalistCoins},
		{Tier: repository.LeagueTierSemi, Coins: e.PrizeSemiCoins, Badge: e.PrizeSemiBadge},
	}
}

func editionView(e *repository.LeagueEdition) LeagueEditionView {
	rounds := make([]LeagueRoundInfoView, 4)
	for k := range rounds {
		rounds[k] = LeagueRoundInfoView{Kind: leagueRoundKindNames[k], StartsAt: e.RoundStart(k), MatchCount: 8 >> k}
	}
	return LeagueEditionView{
		ID: e.ID, Title: e.Title, StartsAt: e.StartsAt, Capacity: e.Capacity,
		RoundMinutes: e.RoundMinutes, NoShowMinutes: e.NoShowMinutes,
		ReminderMinutesBefore: e.ReminderMinutesBefore, DrawMinutesBefore: e.DrawMinutesBefore,
		FreeEntry: true, Rounds: rounds, Prizes: prizeViews(e),
	}
}

// ─── player-facing calls ───────────────────────────────────────────────────

func (s *LeagueService) current(ctx context.Context, userID string) (*repository.LeagueEdition, error) {
	e, err := s.repo.CurrentEdition(ctx, userID, s.now(), leagueFinishedVisible)
	if errors.Is(err, repository.ErrLeagueNotFound) {
		return nil, ErrLeagueNoEdition
	}
	if err != nil {
		return nil, fmt.Errorf("LeagueService.current: %w", err)
	}
	return e, nil
}

// Registration returns the current edition and the caller's place in it, or
// nil when no league is scheduled. userID is "" for a guest, who sees the
// edition and its seats like anyone else.
func (s *LeagueService) Registration(ctx context.Context, userID string) (*LeagueRegistrationView, error) {
	e, err := s.current(ctx, userID)
	if errors.Is(err, ErrLeagueNoEdition) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	return s.registrationView(ctx, e, userID)
}

func (s *LeagueService) registrationView(ctx context.Context, e *repository.LeagueEdition, userID string) (*LeagueRegistrationView, error) {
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
	v := &LeagueRegistrationView{Edition: editionView(e), Seats: make([]LeagueSeatView, 0, len(seats)), WaitingCount: waiting}
	for _, st := range seats {
		v.Seats = append(v.Seats, LeagueSeatView{Number: st.Seat, Initial: initialOf(st.Username), Tint: tintFor(st.UserID)})
	}
	if entry != nil {
		if entry.Seat > 0 {
			seat := entry.Seat
			v.MySeat = &seat
			v.ReminderOn = entry.Reminder
		}
		v.OnWaitingList = entry.Waiting
	}
	now := s.now()
	switch {
	case e.State != repository.LeagueScheduled || !now.Before(e.DrawAt()):
		v.Status = "closed"
		if e.State == repository.LeagueRunning {
			if k := s.liveRound(ctx, e, now); k >= 0 {
				kind := leagueRoundKindNames[k]
				v.LiveRound = &kind
			}
		}
	case v.MySeat != nil:
		v.Status = "registered"
	case len(seats) >= e.Capacity:
		v.Status = "full"
	default:
		v.Status = "open"
		if userID != "" { // a guest first makes an account (the app asks), then a phone
			u, err := s.users.GetUserByID(ctx, userID)
			if err != nil {
				return nil, err
			}
			if u.PhoneVerifiedAt == nil {
				v.Status = "needs_verification"
			}
		}
	}
	return v, nil
}

// liveRound is the round being played now (the first undecided one that has
// opened), or -1.
func (s *LeagueService) liveRound(ctx context.Context, e *repository.LeagueEdition, now time.Time) int {
	ms, err := s.repo.Matches(ctx, e.ID)
	if err != nil {
		return -1
	}
	k := currentRound(ms)
	if k >= 0 && !now.Before(e.RoundStart(k)) {
		return k
	}
	return -1
}

// currentRound is the first round with an undecided duel, or -1 when all are decided.
func currentRound(ms []repository.LeagueMatch) int {
	for _, m := range ms {
		if !m.Decided() {
			return m.Round
		}
	}
	return -1
}

func (s *LeagueService) requireVerified(ctx context.Context, userID string) error {
	u, err := s.users.GetUserByID(ctx, userID)
	if err != nil {
		return fmt.Errorf("LeagueService: load user: %w", err)
	}
	if u.PhoneVerifiedAt == nil {
		return ErrLeaguePhoneNeeded
	}
	return nil
}

// Register takes a seat. Idempotent.
func (s *LeagueService) Register(ctx context.Context, userID string) (*LeagueRegistrationView, error) {
	e, err := s.current(ctx, userID)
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

// CancelRegistration gives the seat (or waiting place) back; the longest
// waiter, if any, takes the seat and is told.
func (s *LeagueService) CancelRegistration(ctx context.Context, userID string) (*LeagueRegistrationView, error) {
	e, err := s.current(ctx, userID)
	if err != nil {
		return nil, err
	}
	promoted, err := s.repo.Cancel(ctx, e.ID, userID, s.now())
	if err != nil {
		return nil, err
	}
	if promoted != "" {
		s.notify([]string{promoted}, "seat")
		go s.pushTo(promoted, "لیگ حذفی", "یه جا خالی شد و جات توی لیگ قطعی شد")
	}
	return s.registrationView(ctx, e, userID)
}

// JoinWaiting puts the caller on the waiting list of a full league.
func (s *LeagueService) JoinWaiting(ctx context.Context, userID string) (*LeagueRegistrationView, error) {
	e, err := s.current(ctx, userID)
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
func (s *LeagueService) SetReminder(ctx context.Context, userID string, on bool) (*LeagueRegistrationView, error) {
	e, err := s.current(ctx, userID)
	if err != nil {
		return nil, err
	}
	if err := s.repo.SetReminder(ctx, e.ID, userID, on); err != nil {
		return nil, err
	}
	return s.registrationView(ctx, e, userID)
}

// Bracket returns the drawn bracket, or nil when none exists yet.
func (s *LeagueService) Bracket(ctx context.Context, userID string) (*LeagueBracketView, error) {
	e, err := s.current(ctx, userID)
	if errors.Is(err, ErrLeagueNoEdition) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	switch e.State {
	case repository.LeagueDrawn, repository.LeagueRunning, repository.LeagueFinished:
	default:
		return nil, nil
	}
	return s.bracketView(ctx, e, userID)
}

func (s *LeagueService) bracketView(ctx context.Context, e *repository.LeagueEdition, userID string) (*LeagueBracketView, error) {
	ms, err := s.repo.Matches(ctx, e.ID)
	if err != nil {
		return nil, err
	}
	if len(ms) != 15 {
		return nil, nil
	}
	ids := make([]string, 0, 16)
	for _, m := range ms[:8] {
		ids = append(ids, m.SlotA, m.SlotB)
	}
	names, err := s.users.GetUsernames(ctx, ids)
	if err != nil {
		return nil, err
	}
	v := &LeagueBracketView{EditionID: e.ID, MyID: userID, Players: make([]LeaguePlayerView, 0, 16)}
	for _, id := range ids {
		n := names[id]
		v.Players = append(v.Players, LeaguePlayerView{ID: id, Name: n, Initial: initialOf(n), Tint: tintFor(id)})
	}

	now := s.now()
	stage := currentRound(ms)
	byRound := [4][]repository.LeagueMatch{}
	for _, m := range ms {
		byRound[m.Round] = append(byRound[m.Round], m)
	}
	for k := 0; k < 4; k++ {
		rv := LeagueRoundView{Kind: leagueRoundKindNames[k], StartsAt: e.RoundStart(k), EndsAt: e.RoundEnd(k)}
		switch {
		case stage < 0 || k < stage:
			rv.Status = "done"
		case k == stage && !now.Before(e.RoundStart(k)):
			rv.Status = "live"
		default:
			rv.Status = "upcoming"
		}
		for _, m := range byRound[k] {
			mv := LeagueMatchView{ScoreA: m.ScoreA, ScoreB: m.ScoreB}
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
func (s *LeagueService) JoinMyMatch(ctx context.Context, userID string) (string, error) {
	e, err := s.current(ctx, userID)
	if err != nil {
		return "", err
	}
	if e.State != repository.LeagueDrawn && e.State != repository.LeagueRunning {
		return "", ErrLeagueNotDrawn
	}
	ms, err := s.repo.Matches(ctx, e.ID)
	if err != nil {
		return "", err
	}
	k := currentRound(ms)
	if k < 0 {
		return "", ErrLeagueNoMatch
	}
	var mine *repository.LeagueMatch
	for i := range ms {
		m := &ms[i]
		if m.Round == k && !m.Decided() && m.Ready() && (m.SlotA == userID || m.SlotB == userID) {
			mine = m
			break
		}
	}
	if mine == nil {
		return "", ErrLeagueNoMatch
	}
	now := s.now()
	if now.Before(e.RoundStart(k)) {
		return "", ErrLeagueNotStarted
	}
	snap := s.rooms.LeagueSnapshot(mine.RoomID)
	if !snap.Started && !now.Before(e.RoundStart(k).Add(time.Duration(e.NoShowMinutes)*time.Minute)) {
		return "", ErrLeagueLate
	}
	s.rooms.OpenLeagueRoom(mine.RoomID, [2]string{mine.SlotA, mine.SlotB}, e.RoundEnd(k), s)
	return mine.RoomID, nil
}

// ClaimPrize pays the caller's prize (coins; the champion's phone top-up is
// paid by hand from the admin list). Idempotent: a second claim changes
// nothing and returns the bracket.
func (s *LeagueService) ClaimPrize(ctx context.Context, userID string) (*LeagueBracketView, error) {
	e, err := s.current(ctx, userID)
	if err != nil {
		return nil, err
	}
	prize, err := s.repo.Prize(ctx, e.ID, userID)
	if err != nil {
		return nil, err
	}
	if prize == nil {
		return nil, ErrLeagueNoPrize
	}
	if !prize.Claimed {
		if _, err := s.repo.ClaimPrize(ctx, e.ID, userID); err != nil && !errors.Is(err, repository.ErrLeagueNotFound) {
			return nil, err
		}
	}
	return s.bracketView(ctx, e, userID)
}

// ─── results ───────────────────────────────────────────────────────────────

// LeagueMatchFinished implements ws.LeagueReporter: the room's game ended.
func (s *LeagueService) LeagueMatchFinished(roomID, winnerID string, scores map[string]int) {
	ctx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
	defer cancel()
	editionID, m, err := s.repo.MatchByRoom(ctx, roomID)
	if err != nil {
		slog.Error("league: result for an unknown room", "room", roomID, "error", err)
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
func (s *LeagueService) tieBreak(ctx context.Context, editionID string, m repository.LeagueMatch, scores map[string]int) string {
	if scores[m.SlotA] != scores[m.SlotB] {
		if scores[m.SlotA] > scores[m.SlotB] {
			return m.SlotA
		}
		return m.SlotB
	}
	return s.lowerSeat(ctx, editionID, m.SlotA, m.SlotB)
}

func (s *LeagueService) lowerSeat(ctx context.Context, editionID, a, b string) string {
	seats, err := s.repo.SeatOf(ctx, editionID, a, b)
	if err != nil || seats[a] == 0 || seats[b] == 0 || seats[a] <= seats[b] {
		return a
	}
	return b
}

// decide records the winner (idempotently) and does what follows from it.
func (s *LeagueService) decide(ctx context.Context, editionID string, m repository.LeagueMatch, winner, result string, scores map[string]int) {
	in := repository.ResultInput{EditionID: editionID, Round: m.Round, Idx: m.Idx, WinnerID: winner, Result: result}
	if scores != nil {
		a, b := scores[m.SlotA], scores[m.SlotB]
		in.ScoreA, in.ScoreB = &a, &b
	}
	out, err := s.repo.ApplyResult(ctx, in, s.now())
	if err != nil {
		slog.Error("league: apply result failed", "edition", editionID, "round", m.Round, "idx", m.Idx, "error", err)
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
func (s *LeagueService) onFinished(ctx context.Context, editionID string, prizes []repository.LeaguePrize) {
	s.settleInbox(ctx, prizes)
	for _, p := range prizes {
		if p.Tier == repository.LeagueTierChampion {
			go s.pushTo(p.UserID, "قهرمان لیگ حذفی!", "قهرمان شدی! بیا جایزه‌ت رو بگیر")
		}
	}
}

func (s *LeagueService) settleInbox(ctx context.Context, prizes []repository.LeaguePrize) {
	for _, p := range prizes {
		if p.Tier == repository.LeagueTierChampion {
			continue
		}
		if _, err := s.users.CreateInboxReward(ctx, p.UserID, LeaguePrizeKind, p.EditionID, p.Tier, p.Coins); err != nil {
			slog.Error("league: prize reward failed", "edition", p.EditionID, "user", p.UserID, "error", err)
			continue
		}
		if err := s.repo.SettlePrize(ctx, p.EditionID, p.UserID); err != nil {
			slog.Error("league: settle prize failed", "edition", p.EditionID, "user", p.UserID, "error", err)
		}
	}
}

// ─── ticker ────────────────────────────────────────────────────────────────

// Run drives the editions until ctx ends: draw, reminders, round start,
// no-shows and window ends.
func (s *LeagueService) Run(ctx context.Context) {
	t := time.NewTicker(leagueTickEvery)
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
func (s *LeagueService) Tick(ctx context.Context) {
	eds, err := s.repo.ActiveEditions(ctx)
	if err != nil {
		slog.Error("league: tick could not list editions", "error", err)
		return
	}
	now := s.now()
	for i := range eds {
		e := &eds[i]
		s.remind(ctx, e, now)
		if e.State == repository.LeagueScheduled {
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

func (s *LeagueService) draw(ctx context.Context, e *repository.LeagueEdition, now time.Time) {
	out, err := s.repo.Draw(ctx, e.ID, now, s.shuffle)
	if err != nil {
		slog.Error("league: draw failed", "edition", e.ID, "error", err)
		return
	}
	switch {
	case out.Drawn:
		slog.Info("league: drawn", "edition", e.ID)
		s.notify(out.Players, "draw")
		s.notify(out.Waiting, "draw")
	case out.Cancelled:
		slog.Warn("league: cancelled, too few players", "edition", e.ID, "seated", len(out.Players))
		s.notify(out.Players, "cancelled")
		s.notify(out.Waiting, "cancelled")
		for _, id := range out.Players {
			go s.pushTo(id, "لیگ حذفی", "این دورهٔ لیگ به اندازهٔ کافی بازیکن نداشت و برگزار نمی‌شه")
		}
	}
}

// remind sends the «round starts soon» push to opted-in players still alive.
func (s *LeagueService) remind(ctx context.Context, e *repository.LeagueEdition, now time.Time) {
	for k := 3; k >= 0; k-- {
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
			slog.Error("league: reminder recipients failed", "edition", e.ID, "error", err)
			return
		}
		body := fmt.Sprintf("%s لیگ حذفی تا چند دقیقهٔ دیگه شروع می‌شه", leagueRoundPushNames[k])
		for _, id := range ids {
			go s.pushTo(id, "لیگ حذفی", body)
		}
		return
	}
}

// enforce applies the no-show and window-end rules to every undecided duel of
// a drawn / running edition.
func (s *LeagueService) enforce(ctx context.Context, e *repository.LeagueEdition, now time.Time) {
	ms, err := s.repo.Matches(ctx, e.ID)
	if err != nil {
		slog.Error("league: tick could not load matches", "edition", e.ID, "error", err)
		return
	}
	if k := currentRound(ms); k >= 0 && !now.Before(e.RoundStart(k)) {
		if e.State == repository.LeagueDrawn {
			if err := s.repo.MarkRunning(ctx, e.ID); err != nil {
				slog.Error("league: mark running failed", "edition", e.ID, "error", err)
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
func (s *LeagueService) markOpened(editionID string, k int) bool {
	s.openedMu.Lock()
	defer s.openedMu.Unlock()
	if s.opened[editionID] > k {
		return false
	}
	s.opened[editionID] = k + 1
	return true
}

func mustParticipants(ctx context.Context, r *repository.LeagueRepository, editionID string) []string {
	ids, _ := r.Participants(ctx, editionID)
	return ids
}

func (s *LeagueService) enforceMatch(ctx context.Context, e *repository.LeagueEdition, m repository.LeagueMatch, now time.Time) {
	snap := s.rooms.LeagueSnapshot(m.RoomID)
	end := e.RoundEnd(m.Round)
	if snap.Started || snap.Over {
		if now.Before(end) {
			return // being played inside its window
		}
		// Window closed with the game unfinished: higher score takes it.
		winner := s.tieBreak(ctx, e.ID, m, snap.Scores)
		s.decide(ctx, e.ID, m, winner, "timeout", snap.Scores)
		s.rooms.SettleLeagueRoom(m.RoomID, winner)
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
	s.rooms.SettleLeagueRoom(m.RoomID, winner)
}

// ─── admin ─────────────────────────────────────────────────────────────────

// LeagueEditionInput is what the admin sends. Times are RFC 3339.
type LeagueEditionInput struct {
	Title                 string     `json:"title"`
	StartsAt              time.Time  `json:"starts_at"`
	RegistrationOpensAt   *time.Time `json:"registration_opens_at"`
	RoundMinutes          *int       `json:"round_minutes"`
	NoShowMinutes         *int       `json:"no_show_minutes"`
	ReminderMinutesBefore *int       `json:"reminder_minutes_before"`
	DrawMinutesBefore     *int       `json:"draw_minutes_before"`
	PrizeChampionCoins    *int       `json:"prize_champion_coins"`
	PrizeChampionToman    *int       `json:"prize_champion_toman"`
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

func (in LeagueEditionInput) toRepo() (repository.LeagueEditionInput, error) {
	title := strings.TrimSpace(in.Title)
	out := repository.LeagueEditionInput{
		Title:                 title,
		StartsAt:              in.StartsAt,
		RegistrationOpensAt:   in.RegistrationOpensAt,
		RoundMinutes:          orInt(in.RoundMinutes, 30),
		NoShowMinutes:         orInt(in.NoShowMinutes, 5),
		ReminderMinutesBefore: orInt(in.ReminderMinutesBefore, 10),
		DrawMinutesBefore:     orInt(in.DrawMinutesBefore, 5),
		PrizeChampionCoins:    orInt(in.PrizeChampionCoins, 1000),
		PrizeChampionToman:    orInt(in.PrizeChampionToman, 0),
		PrizeFinalistCoins:    orInt(in.PrizeFinalistCoins, 500),
		PrizeSemiCoins:        orInt(in.PrizeSemiCoins, 200),
		PrizeSemiBadge:        in.PrizeSemiBadge == nil || *in.PrizeSemiBadge,
	}
	switch {
	case title == "" || utf8.RuneCountInString(title) > 80,
		in.StartsAt.IsZero(),
		out.RoundMinutes < leagueMinRoundMinutes || out.RoundMinutes > 240,
		out.NoShowMinutes < 1 || out.NoShowMinutes >= out.RoundMinutes,
		out.ReminderMinutesBefore < 0, out.DrawMinutesBefore < 0,
		out.PrizeChampionCoins < 0, out.PrizeChampionToman < 0,
		out.PrizeFinalistCoins < 0, out.PrizeSemiCoins < 0,
		out.RegistrationOpensAt != nil && !out.RegistrationOpensAt.Before(in.StartsAt):
		return out, ErrInvalidLeague
	}
	return out, nil
}

// LeagueAdminView is an edition as the admin sees it.
type LeagueAdminView struct {
	ID                    string     `json:"id"`
	Title                 string     `json:"title"`
	State                 string     `json:"state"`
	StartsAt              time.Time  `json:"starts_at"`
	DrawAt                time.Time  `json:"draw_at"`
	RegistrationOpensAt   *time.Time `json:"registration_opens_at,omitempty"`
	RoundMinutes          int        `json:"round_minutes"`
	NoShowMinutes         int        `json:"no_show_minutes"`
	ReminderMinutesBefore int        `json:"reminder_minutes_before"`
	DrawMinutesBefore     int        `json:"draw_minutes_before"`
	PrizeChampionCoins    int        `json:"prize_champion_coins"`
	PrizeChampionToman    int        `json:"prize_champion_toman"`
	PrizeFinalistCoins    int        `json:"prize_finalist_coins"`
	PrizeSemiCoins        int        `json:"prize_semi_coins"`
	PrizeSemiBadge        bool       `json:"prize_semi_badge"`
	Seated                int        `json:"seated"`
	Waiting               int        `json:"waiting"`
	ChampionID            string     `json:"champion_id,omitempty"`
	ChampionUsername      string     `json:"champion_username,omitempty"`
	// ChampionTomanPending: the champion's phone top-up is not yet recorded as paid.
	ChampionTomanPending bool `json:"champion_toman_pending"`
}

func (s *LeagueService) adminView(ctx context.Context, e repository.LeagueEdition) LeagueAdminView {
	v := LeagueAdminView{
		ID: e.ID, Title: e.Title, State: e.State, StartsAt: e.StartsAt, DrawAt: e.DrawAt(),
		RegistrationOpensAt: e.RegistrationOpensAt, RoundMinutes: e.RoundMinutes,
		NoShowMinutes: e.NoShowMinutes, ReminderMinutesBefore: e.ReminderMinutesBefore,
		DrawMinutesBefore: e.DrawMinutesBefore, PrizeChampionCoins: e.PrizeChampionCoins,
		PrizeChampionToman: e.PrizeChampionToman, PrizeFinalistCoins: e.PrizeFinalistCoins,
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
		if e.PrizeChampionToman > 0 {
			// Pending until an admin records the by-hand payment.
			if ps, err := s.repo.AdminPrizes(ctx, e.ID); err == nil {
				for _, p := range ps {
					if p.Tier == repository.LeagueTierChampion {
						v.ChampionTomanPending = p.TomanPaidAt == nil
					}
				}
			}
		}
	}
	return v
}

func leagueTarget(id string) AuditTarget { return AuditTarget{Type: "league_edition", ID: id} }

func (s *LeagueService) AdminList(ctx context.Context) ([]LeagueAdminView, error) {
	eds, err := s.repo.ListEditions(ctx, 50)
	if err != nil {
		return nil, err
	}
	out := make([]LeagueAdminView, 0, len(eds))
	for _, e := range eds {
		out = append(out, s.adminView(ctx, e))
	}
	return out, nil
}

func (s *LeagueService) AdminCreate(ctx context.Context, actor AuditActor, in LeagueEditionInput, reason string) (*LeagueAdminView, error) {
	reason, err := ReasonFor(actor, reason)
	if err != nil {
		return nil, err
	}
	ri, err := in.toRepo()
	if err != nil {
		return nil, err
	}
	if !ri.StartsAt.After(s.now()) {
		return nil, ErrInvalidLeague
	}
	e, err := s.repo.CreateEdition(ctx, ri, actor.Name)
	if err != nil {
		return nil, err
	}
	s.audit.LogRecord(ctx, actor, "league.create", leagueTarget(e.ID), map[string]any{"reason": reason, "title": e.Title, "starts_at": e.StartsAt})
	v := s.adminView(ctx, *e)
	return &v, nil
}

// AdminUpdate changes the schedule, prizes or title of an edition that has not
// been drawn yet.
func (s *LeagueService) AdminUpdate(ctx context.Context, actor AuditActor, id string, in LeagueEditionInput, reason string) (*LeagueAdminView, error) {
	reason, err := ReasonFor(actor, reason)
	if err != nil {
		return nil, err
	}
	ri, err := in.toRepo()
	if err != nil {
		return nil, err
	}
	if !validEditionID(id) {
		return nil, repository.ErrLeagueNotFound
	}
	e, err := s.repo.UpdateEdition(ctx, id, ri)
	if errors.Is(err, repository.ErrLeagueClosed) {
		return nil, ErrLeagueNotEditable
	}
	if err != nil {
		return nil, err
	}
	s.audit.LogRecord(ctx, actor, "league.update", leagueTarget(id), map[string]any{"reason": reason, "title": e.Title, "starts_at": e.StartsAt})
	v := s.adminView(ctx, *e)
	return &v, nil
}

func (s *LeagueService) AdminCancel(ctx context.Context, actor AuditActor, id, reason string) (*LeagueAdminView, error) {
	reason, err := ReasonFor(actor, reason)
	if err != nil {
		return nil, err
	}
	if !validEditionID(id) {
		return nil, repository.ErrLeagueNotFound
	}
	e, err := s.repo.CancelEdition(ctx, id)
	if err != nil {
		return nil, err
	}
	if parts, err := s.repo.Participants(ctx, id); err == nil {
		s.notify(parts, "cancelled")
	}
	s.audit.LogRecord(ctx, actor, "league.cancel", leagueTarget(id), map[string]any{"reason": reason})
	v := s.adminView(ctx, *e)
	return &v, nil
}

// ─── admin detail ──────────────────────────────────────────────────────────

type LeagueAdminPlayer struct {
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

type LeagueAdminSide struct {
	UserID   string `json:"user_id,omitempty"`
	Username string `json:"username,omitempty"`
}

type LeagueAdminMatch struct {
	Idx       int             `json:"idx"`
	A         LeagueAdminSide `json:"a"`
	B         LeagueAdminSide `json:"b"`
	WinnerID  string          `json:"winner_id,omitempty"`
	ScoreA    *int            `json:"score_a,omitempty"`
	ScoreB    *int            `json:"score_b,omitempty"`
	Result    string          `json:"result,omitempty"`
	DecidedAt *time.Time      `json:"decided_at,omitempty"`
	// RoomID links to the match in /matches once played.
	RoomID string `json:"room_id"`
}

type LeagueAdminRound struct {
	Kind     string             `json:"kind"`
	StartsAt time.Time          `json:"starts_at"`
	EndsAt   time.Time          `json:"ends_at"`
	Matches  []LeagueAdminMatch `json:"matches"`
}

type LeagueAdminPrize struct {
	UserID      string     `json:"user_id"`
	Username    string     `json:"username"`
	Phone       string     `json:"phone"`
	Tier        string     `json:"tier"`
	Coins       int        `json:"coins"`
	ChargeToman int        `json:"charge_toman"`
	Badge       bool       `json:"badge"`
	Claimed     bool       `json:"claimed"`
	TomanPaidAt *time.Time `json:"toman_paid_at,omitempty"`
	TomanPaidBy string     `json:"toman_paid_by,omitempty"`
}

// LeagueAdminDetail is everything the admin sees on one edition's page.
type LeagueAdminDetail struct {
	Edition LeagueAdminView     `json:"edition"`
	Players []LeagueAdminPlayer `json:"players"`
	Waiting []LeagueAdminPlayer `json:"waiting"`
	Rounds  []LeagueAdminRound  `json:"rounds"`
	Prizes  []LeagueAdminPrize  `json:"prizes"`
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

func (s *LeagueService) AdminGet(ctx context.Context, id string) (*LeagueAdminDetail, error) {
	if !validEditionID(id) {
		return nil, repository.ErrLeagueNotFound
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

	d := &LeagueAdminDetail{
		Edition: s.adminView(ctx, *e),
		Players: []LeagueAdminPlayer{}, Waiting: []LeagueAdminPlayer{},
		Rounds: []LeagueAdminRound{}, Prizes: make([]LeagueAdminPrize, 0, len(prizes)),
	}
	for _, en := range entries {
		p := LeagueAdminPlayer{UserID: en.UserID, Username: en.Username, Phone: en.Phone, Reminder: en.Reminder, Seat: en.Seat, WaitingSince: en.WaitingSince}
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
	for k := 0; k < 4 && len(ms) > 0; k++ {
		r := LeagueAdminRound{Kind: leagueRoundKindNames[k], StartsAt: e.RoundStart(k), EndsAt: e.RoundEnd(k), Matches: []LeagueAdminMatch{}}
		for _, m := range ms {
			if m.Round != k {
				continue
			}
			am := LeagueAdminMatch{
				Idx: m.Idx, A: LeagueAdminSide{UserID: m.SlotA, Username: names[m.SlotA]}, B: LeagueAdminSide{UserID: m.SlotB, Username: names[m.SlotB]},
				WinnerID: m.WinnerID, ScoreA: m.ScoreA, ScoreB: m.ScoreB, Result: m.Result, DecidedAt: m.DecidedAt, RoomID: m.RoomID,
			}
			r.Matches = append(r.Matches, am)
		}
		d.Rounds = append(d.Rounds, r)
	}
	for _, p := range prizes {
		d.Prizes = append(d.Prizes, LeagueAdminPrize(p))
	}
	return d, nil
}

// AdminMarkTomanPaid records that the player's phone top-up was paid by hand.
func (s *LeagueService) AdminMarkTomanPaid(ctx context.Context, actor AuditActor, editionID, userID, reason string) (*LeagueAdminPrize, error) {
	reason, err := ReasonFor(actor, reason)
	if err != nil {
		return nil, err
	}
	if !validEditionID(editionID) || !validEditionID(userID) {
		return nil, repository.ErrLeagueNotFound
	}
	p, err := s.repo.MarkTomanPaid(ctx, editionID, userID, actor.Name)
	if err != nil {
		return nil, err
	}
	s.audit.LogRecord(ctx, actor, "league.toman_paid", leagueTarget(editionID),
		map[string]any{"reason": reason, "user_id": userID, "toman": p.ChargeToman})
	v := LeagueAdminPrize(*p)
	return &v, nil
}
