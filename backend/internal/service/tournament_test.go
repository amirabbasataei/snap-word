package service_test

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"sync"
	"testing"
	"time"

	"wordchain/backend/internal/repository"
	"wordchain/backend/internal/service"
	"wordchain/backend/internal/testutil"
	"wordchain/backend/internal/ws"
)

// fakeTournamentRooms stands in for ws.Hub: the test sets what each room looks like.
type fakeTournamentRooms struct {
	mu      sync.Mutex
	snaps   map[string]ws.TournamentSnapshot
	opened  []string
	settled map[string]string
}

func newFakeTournamentRooms() *fakeTournamentRooms {
	return &fakeTournamentRooms{snaps: map[string]ws.TournamentSnapshot{}, settled: map[string]string{}}
}

func (f *fakeTournamentRooms) OpenTournamentRoom(id string, _ [2]string, _ time.Time, _ ws.TournamentReporter) *ws.Room {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.opened = append(f.opened, id)
	if _, ok := f.snaps[id]; !ok {
		f.snaps[id] = ws.TournamentSnapshot{Exists: true}
	}
	return nil
}
func (f *fakeTournamentRooms) TournamentSnapshot(id string) ws.TournamentSnapshot {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.snaps[id]
}
func (f *fakeTournamentRooms) SettleTournamentRoom(id, winner string) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.settled[id] = winner
}
func (f *fakeTournamentRooms) set(id string, s ws.TournamentSnapshot) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.snaps[id] = s
}

type tournamentEnv struct {
	db    *sql.DB
	repo  *repository.TournamentRepository
	users *repository.UserRepository
	rooms *fakeTournamentRooms
	svc   *service.TournamentService
	now   time.Time
	start time.Time // first round
	ed    string    // edition id

	nextPhone int
}

func newTournamentEnv(t *testing.T) *tournamentEnv {
	t.Helper()
	db := testutil.NewPostgres(t)
	e := &tournamentEnv{db: db, repo: repository.NewTournamentRepository(db), users: repository.NewUserRepository(db), rooms: newFakeTournamentRooms()}
	e.svc = service.NewTournamentService(e.repo, e.users, e.rooms, nil, nil)
	e.start = time.Date(2030, 1, 4, 21, 0, 0, 0, time.UTC)
	e.now = e.start.Add(-3 * time.Hour)
	e.svc.SetNow(func() time.Time { return e.now })
	e.svc.SetShuffle(func([]string) {}) // draw order = seat order
	in := repository.TournamentEditionInput{
		Title: "تورنمنت تست", StartsAt: e.start, RoundMinutes: 30, NoShowMinutes: 5, ReminderMinutesBefore: 10,
		DrawMinutesBefore: 5, PrizeChampionCoins: 1000, PrizeChampionDataGB: 30,
		PrizeFinalistCoins: 500, PrizeSemiCoins: 200, PrizeSemiBadge: true,
	}
	ed, err := e.repo.CreateEdition(context.Background(), in, "test")
	if err != nil {
		t.Fatal(err)
	}
	e.ed = ed.ID
	return e
}

// user inserts a player; verified gives a phone_verified_at.
func (e *tournamentEnv) user(t *testing.T, name string, verified bool) string {
	t.Helper()
	var id string
	q := `INSERT INTO users (phone, username, signed_up_at) VALUES ($1, $2, now()) RETURNING id`
	if verified {
		q = `INSERT INTO users (phone, username, phone_verified_at, signed_up_at) VALUES ($1, $2, now(), now()) RETURNING id`
	}
	e.nextPhone++
	if err := e.db.QueryRow(q, fmt.Sprintf("0914%07d", e.nextPhone), name).Scan(&id); err != nil {
		t.Fatalf("insert user %s: %v", name, err)
	}
	return id
}

func (e *tournamentEnv) players(t *testing.T, n int) []string {
	t.Helper()
	ids := make([]string, n)
	for i := range ids {
		ids[i] = e.user(t, fmt.Sprintf("player%02d", i+1), true)
	}
	return ids
}

func (e *tournamentEnv) fill(t *testing.T, n int) []string {
	t.Helper()
	ids := e.players(t, n)
	for _, id := range ids {
		if _, err := e.svc.Register(context.Background(), id, e.ed); err != nil {
			t.Fatalf("register: %v", err)
		}
	}
	return ids
}

func (e *tournamentEnv) drawn(t *testing.T) []string {
	t.Helper()
	ids := e.fill(t, 16)
	e.now = e.start.Add(-5 * time.Minute)
	e.svc.Tick(context.Background())
	return ids
}

func (e *tournamentEnv) matches(t *testing.T) []repository.TournamentMatch {
	t.Helper()
	ms, err := e.repo.Matches(context.Background(), e.ed)
	if err != nil {
		t.Fatal(err)
	}
	return ms
}

func (e *tournamentEnv) coins(t *testing.T, id string) int {
	t.Helper()
	var c int
	if err := e.db.QueryRow(`SELECT coins FROM users WHERE id=$1`, id).Scan(&c); err != nil {
		t.Fatal(err)
	}
	return c
}

// ---- registration ----

func TestTournamentRegistrationLimits(t *testing.T) {
	e := newTournamentEnv(t)
	ctx := context.Background()

	if _, err := e.svc.Register(ctx, e.user(t, "plain", false), e.ed); !errors.Is(err, service.ErrTournamentPhoneNeeded) {
		t.Fatalf("unverified phone: %v", err)
	}
	v, err := e.svc.Registration(ctx, e.user(t, "other", false), e.ed)
	if err != nil || v.Status != "needs_verification" {
		t.Fatalf("unverified status: %+v %v", v, err)
	}

	ids := e.fill(t, 16)
	for i, id := range ids {
		v, err := e.svc.Registration(ctx, id, e.ed)
		if err != nil || v.Status != "registered" || v.MySeat == nil || *v.MySeat != i+1 || len(v.Seats) != 16 {
			t.Fatalf("player %d: %+v %v", i, v, err)
		}
	}
	// Registering again keeps the seat.
	v, err = e.svc.Register(ctx, ids[3], e.ed)
	if err != nil || *v.MySeat != 4 {
		t.Fatalf("idempotent register: %+v %v", v, err)
	}
	// The 17th finds it full.
	late := e.user(t, "late", true)
	if _, err := e.svc.Register(ctx, late, e.ed); !errors.Is(err, repository.ErrTournamentFull) {
		t.Fatalf("17th: %v", err)
	}
	if v, _ := e.svc.Registration(ctx, late, e.ed); v.Status != "full" {
		t.Fatalf("status for the 17th: %s", v.Status)
	}
	// Seats close at the draw time.
	e.now = e.start.Add(-5 * time.Minute)
	if _, err := e.svc.Register(ctx, late, e.ed); !errors.Is(err, repository.ErrTournamentClosed) {
		t.Fatalf("after the draw time: %v", err)
	}
	if _, err := e.svc.CancelRegistration(ctx, ids[0], e.ed); !errors.Is(err, repository.ErrTournamentClosed) {
		t.Fatalf("cancel after the draw time: %v", err)
	}
}

func TestTournamentRegistrationRace(t *testing.T) {
	e := newTournamentEnv(t)
	ctx := context.Background()
	ids := e.players(t, 24)
	var wg sync.WaitGroup
	var mu sync.Mutex
	full, ok := 0, 0
	for _, id := range ids {
		wg.Add(1)
		go func() {
			defer wg.Done()
			_, err := e.svc.Register(ctx, id, e.ed)
			mu.Lock()
			defer mu.Unlock()
			switch {
			case err == nil:
				ok++
			case errors.Is(err, repository.ErrTournamentFull):
				full++
			default:
				t.Errorf("unexpected: %v", err)
			}
		}()
	}
	wg.Wait()
	if ok != 16 || full != 8 {
		t.Fatalf("ok=%d full=%d, want 16/8", ok, full)
	}
	seats, _ := e.repo.Seats(ctx, e.ed)
	seen := map[int]bool{}
	for _, s := range seats {
		seen[s.Seat] = true
	}
	if len(seats) != 16 || len(seen) != 16 {
		t.Fatalf("seats: %d, distinct %d", len(seats), len(seen))
	}
}

func TestTournamentWaitingList(t *testing.T) {
	e := newTournamentEnv(t)
	ctx := context.Background()
	w1, w2 := e.user(t, "waiter1", true), e.user(t, "waiter2", true)

	// Seats are free: a waiting list makes no sense yet.
	if _, err := e.svc.JoinWaiting(ctx, w1, e.ed); !errors.Is(err, repository.ErrTournamentNotWaiting) {
		t.Fatalf("waiting with free seats: %v", err)
	}
	ids := e.fill(t, 16)
	for _, id := range []string{w1, w2, w1} { // w1 twice: idempotent
		v, err := e.svc.JoinWaiting(ctx, id, e.ed)
		if err != nil || !v.OnWaitingList || v.Status != "full" {
			t.Fatalf("join waiting: %+v %v", v, err)
		}
	}
	if v, _ := e.svc.Registration(ctx, w1, e.ed); v.WaitingCount != 2 {
		t.Fatalf("waiting count: %d", v.WaitingCount)
	}
	// A waiter cannot take a seat of a full tournament.
	if _, err := e.svc.Register(ctx, w2, e.ed); !errors.Is(err, repository.ErrTournamentFull) {
		t.Fatalf("waiter registers: %v", err)
	}
	// Seat 5 is given back: the longest waiter (w1) takes exactly that seat.
	if _, err := e.svc.CancelRegistration(ctx, ids[4], e.ed); err != nil {
		t.Fatal(err)
	}
	v, _ := e.svc.Registration(ctx, w1, e.ed)
	if v.Status != "registered" || v.MySeat == nil || *v.MySeat != 5 || v.WaitingCount != 1 || v.OnWaitingList {
		t.Fatalf("promoted: %+v", v)
	}
	if v, _ := e.svc.Registration(ctx, w2, e.ed); v.Status != "full" || !v.OnWaitingList {
		t.Fatalf("w2 still waits: %+v", v)
	}
	// w2 leaves the list; cancelling twice is harmless.
	for i := 0; i < 2; i++ {
		if _, err := e.svc.CancelRegistration(ctx, w2, e.ed); err != nil {
			t.Fatal(err)
		}
	}
	if v, _ := e.svc.Registration(ctx, w2, e.ed); v.OnWaitingList || v.WaitingCount != 0 {
		t.Fatalf("left the list: %+v", v)
	}
}

func TestTournamentReminder(t *testing.T) {
	e := newTournamentEnv(t)
	ctx := context.Background()
	id := e.fill(t, 1)[0]
	v, err := e.svc.SetReminder(ctx, id, e.ed, true)
	if err != nil || !v.ReminderOn {
		t.Fatalf("reminder on: %+v %v", v, err)
	}
	if _, err := e.svc.SetReminder(ctx, e.user(t, "nobody", true), e.ed, true); !errors.Is(err, repository.ErrTournamentNotEntered) {
		t.Fatalf("reminder without a seat: %v", err)
	}
}

// ---- draw ----

func TestTournamentDrawCancelsWithTooFewPlayers(t *testing.T) {
	e := newTournamentEnv(t)
	e.fill(t, 11)
	e.now = e.start.Add(-5 * time.Minute)
	e.svc.Tick(context.Background())
	ed, _ := e.repo.GetEdition(context.Background(), e.ed)
	if ed.State != repository.TournamentCancelled || len(e.matches(t)) != 0 {
		t.Fatalf("state %s, matches %d", ed.State, len(e.matches(t)))
	}
}

func TestTournamentDraw(t *testing.T) {
	e := newTournamentEnv(t)
	ctx := context.Background()
	ids := e.fill(t, 16)

	// Before the draw time nothing happens.
	e.now = e.start.Add(-6 * time.Minute)
	e.svc.Tick(ctx)
	if b, _ := e.svc.Bracket(ctx, ids[0], e.ed); b != nil {
		t.Fatal("bracket before the draw")
	}

	e.now = e.start.Add(-5 * time.Minute)
	e.svc.Tick(ctx)
	e.svc.Tick(ctx) // idempotent
	ms := e.matches(t)
	if len(ms) != 15 {
		t.Fatalf("matches: %d", len(ms))
	}
	seen := map[string]bool{}
	for _, m := range ms[:8] {
		if m.SlotA == "" || m.SlotB == "" {
			t.Fatal("round 0 must be full")
		}
		seen[m.SlotA], seen[m.SlotB] = true, true
	}
	if len(seen) != 16 {
		t.Fatalf("16 distinct players expected, got %d", len(seen))
	}
	for _, m := range ms[8:] {
		if m.SlotA != "" || m.SlotB != "" {
			t.Fatal("later rounds start empty")
		}
	}
	b, err := e.svc.Bracket(ctx, ids[2], e.ed)
	if err != nil || b == nil || len(b.Players) != 16 || len(b.Rounds) != 4 || b.Rounds[0].Status != "upcoming" || b.MyID != ids[2] {
		t.Fatalf("bracket: %+v %v", b, err)
	}
	if v, _ := e.svc.Registration(ctx, ids[2], e.ed); v.Status != "closed" {
		t.Fatalf("registration after the draw: %s", v.Status)
	}
}

func TestTournamentDrawRace(t *testing.T) {
	e := newTournamentEnv(t)
	e.fill(t, 16)
	e.now = e.start.Add(-5 * time.Minute)
	var wg sync.WaitGroup
	var mu sync.Mutex
	drawn := 0
	for i := 0; i < 8; i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			out, err := e.repo.Draw(context.Background(), e.ed, e.now, func([]string) {})
			if err != nil {
				t.Errorf("draw: %v", err)
			}
			if out.Drawn {
				mu.Lock()
				drawn++
				mu.Unlock()
			}
		}()
	}
	wg.Wait()
	if drawn != 1 || len(e.matches(t)) != 15 {
		t.Fatalf("drawn %d times, %d matches", drawn, len(e.matches(t)))
	}
}

// ---- progression and prizes ----

// playRound finishes every undecided duel of a round with slot A winning.
func (e *tournamentEnv) playRound(t *testing.T, round int) {
	t.Helper()
	for _, m := range e.matches(t) {
		if m.Round == round && !m.Decided() {
			e.svc.TournamentMatchFinished(m.RoomID, m.SlotA, map[string]int{m.SlotA: 120, m.SlotB: 90})
		}
	}
}

func TestTournamentProgressionAndPrizes(t *testing.T) {
	e := newTournamentEnv(t)
	ctx := context.Background()
	ids := e.drawn(t)

	// Replays and concurrent duplicates of one result change nothing.
	first := e.matches(t)[0]
	var wg sync.WaitGroup
	for i := 0; i < 6; i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			e.svc.TournamentMatchFinished(first.RoomID, first.SlotA, map[string]int{first.SlotA: 100, first.SlotB: 50})
		}()
	}
	wg.Wait()
	e.svc.TournamentMatchFinished(first.RoomID, first.SlotB, map[string]int{first.SlotA: 1, first.SlotB: 999}) // too late
	ms := e.matches(t)
	if ms[0].WinnerID != first.SlotA || *ms[0].ScoreA != 100 || ms[8].SlotA != first.SlotA {
		t.Fatalf("first result: %+v / next %+v", ms[0], ms[8])
	}

	for round := 0; round < 3; round++ {
		e.playRound(t, round)
		ms := e.matches(t)
		for _, m := range ms {
			if m.Round == round+1 && !m.Ready() {
				t.Fatalf("round %d match %d not filled", m.Round, m.Idx)
			}
		}
	}
	ed, _ := e.repo.GetEdition(ctx, e.ed)
	if ed.State != repository.TournamentDrawn && ed.State != repository.TournamentRunning {
		t.Fatalf("before the final: %s", ed.State)
	}
	e.playRound(t, 3)
	e.playRound(t, 3) // replay of the final
	ed, _ = e.repo.GetEdition(ctx, e.ed)
	final := e.matches(t)[14]
	if ed.State != repository.TournamentFinished || ed.ChampionID != final.SlotA {
		t.Fatalf("finished: %+v, final %+v", ed, final)
	}

	var n int
	e.db.QueryRow(`SELECT count(*) FROM tournament_prizes WHERE edition_id=$1`, e.ed).Scan(&n)
	if n != 4 {
		t.Fatalf("prizes: %d", n)
	}
	// Finalist and both semi-finalists were paid through the reward inbox, once.
	var rewards, coins int
	e.db.QueryRow(`SELECT count(*), COALESCE(sum(coins),0) FROM inbox_rewards WHERE kind=$1 AND ref=$2`,
		service.TournamentPrizeKind, e.ed).Scan(&rewards, &coins)
	e.svc.Tick(ctx) // the healing pass must not pay again
	var rewards2 int
	e.db.QueryRow(`SELECT count(*) FROM inbox_rewards WHERE kind=$1 AND ref=$2`, service.TournamentPrizeKind, e.ed).Scan(&rewards2)
	if rewards != 3 || coins != 500+200+200 || rewards2 != 3 {
		t.Fatalf("inbox rewards: %d (%d coins), after tick %d", rewards, coins, rewards2)
	}

	// The champion claims once, even when claims race.
	champ := ed.ChampionID
	before := e.coins(t, champ)
	for i := 0; i < 5; i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			if _, err := e.svc.ClaimPrize(ctx, champ, e.ed); err != nil {
				t.Errorf("claim: %v", err)
			}
		}()
	}
	wg.Wait()
	if got := e.coins(t, champ); got != before+1000 {
		t.Fatalf("champion coins: %d, want %d", got, before+1000)
	}
	b, _ := e.svc.Bracket(ctx, champ, e.ed)
	if !b.PrizeClaimed || b.ChampionPrize == nil || *b.ChampionPrize.DataGB != 30 {
		t.Fatalf("bracket after claim: %+v", b)
	}
	// Someone who won nothing has nothing to claim; a non-champion prize is not claimable here either.
	var loser string
	for _, id := range ids {
		if p, _ := e.repo.Prize(ctx, e.ed, id); p == nil {
			loser = id
			break
		}
	}
	if _, err := e.svc.ClaimPrize(ctx, loser, e.ed); !errors.Is(err, service.ErrTournamentNoPrize) {
		t.Fatalf("claim without prize: %v", err)
	}
	if got := b.Rounds[3].Status; got != "done" {
		t.Fatalf("final status: %s", got)
	}
}

func TestTournamentBadges(t *testing.T) {
	e := newTournamentEnv(t)
	ctx := context.Background()
	ids := e.drawn(t)

	// Nothing before the final is decided; the list is empty, never null.
	v, err := e.svc.Badges(ctx, ids[0])
	if err != nil || v.Badges == nil || len(v.Badges) != 0 {
		t.Fatalf("before the night: %+v %v", v, err)
	}
	for round := 0; round < 4; round++ {
		e.playRound(t, round)
	}

	// The champion and both semi-finalists hold one, without claiming anything.
	// The finalist's prize carries no badge.
	tiers := map[string]int{}
	for _, id := range ids {
		v, err := e.svc.Badges(ctx, id)
		if err != nil {
			t.Fatal(err)
		}
		for _, b := range v.Badges {
			if b.EditionID != e.ed || b.Title != "تورنمنت تست" || b.EarnedAt.IsZero() {
				t.Fatalf("badge: %+v", b)
			}
			tiers[b.Tier]++
		}
	}
	if len(tiers) != 2 || tiers[repository.TournamentTierChampion] != 1 || tiers[repository.TournamentTierSemi] != 2 {
		t.Fatalf("badges per tier: %v", tiers)
	}
}

// ---- joining a match, no-shows, window end ----

func TestTournamentJoinMyMatch(t *testing.T) {
	e := newTournamentEnv(t)
	ctx := context.Background()
	e.drawn(t)
	m0 := e.matches(t)[0]

	if _, err := e.svc.JoinMyMatch(ctx, m0.SlotA, e.ed); !errors.Is(err, service.ErrTournamentNotStarted) {
		t.Fatalf("before the round: %v", err)
	}
	e.now = e.start.Add(time.Minute)
	room, err := e.svc.JoinMyMatch(ctx, m0.SlotA, e.ed)
	if err != nil || room != m0.RoomID {
		t.Fatalf("join: %q %v", room, err)
	}
	if again, _ := e.svc.JoinMyMatch(ctx, m0.SlotB, e.ed); again != room {
		t.Fatal("both players must get the same room")
	}
	if _, err := e.svc.JoinMyMatch(ctx, e.user(t, "stranger", true), e.ed); !errors.Is(err, service.ErrTournamentNoMatch) {
		t.Fatalf("not in the draw: %v", err)
	}
	// After the no-show deadline an unstarted duel can no longer be entered.
	e.now = e.start.Add(5 * time.Minute)
	m1 := e.matches(t)[1]
	if _, err := e.svc.JoinMyMatch(ctx, m1.SlotA, e.ed); !errors.Is(err, service.ErrTournamentLate) {
		t.Fatalf("late: %v", err)
	}
}

func TestTournamentNoShowRules(t *testing.T) {
	e := newTournamentEnv(t)
	ctx := context.Background()
	e.drawn(t)
	ms := e.matches(t)

	// Match 0: only B is in the room. Match 1: nobody. Match 2: game on, within its window.
	e.rooms.set(ms[0].RoomID, ws.TournamentSnapshot{Exists: true, Present: []string{ms[0].SlotB}})
	e.rooms.set(ms[2].RoomID, ws.TournamentSnapshot{Exists: true, Started: true, Present: []string{ms[2].SlotA, ms[2].SlotB},
		Scores: map[string]int{ms[2].SlotA: 40, ms[2].SlotB: 70}})

	e.now = e.start.Add(4 * time.Minute)
	e.svc.Tick(ctx)
	if e.matches(t)[0].Decided() {
		t.Fatal("no-show must wait for the deadline")
	}

	e.now = e.start.Add(5 * time.Minute)
	e.svc.Tick(ctx)
	e.svc.Tick(ctx)
	got := e.matches(t)
	if got[0].WinnerID != ms[0].SlotB || got[0].Result != "no_show" {
		t.Fatalf("only B present: %+v", got[0])
	}
	// Nobody came: the one who registered first (lower seat) advances. Draw order = seat order.
	if got[1].WinnerID != ms[1].SlotA || got[1].Result != "no_show" {
		t.Fatalf("nobody present: %+v", got[1])
	}
	if got[2].Decided() {
		t.Fatal("a running game is not a no-show")
	}
	if e.rooms.settled[ms[0].RoomID] != ms[0].SlotB {
		t.Fatal("the room of a walkover is closed")
	}

	// Window end: the running game goes to the higher score.
	e.now = e.start.Add(30 * time.Minute)
	e.svc.Tick(ctx)
	got = e.matches(t)
	if got[2].WinnerID != ms[2].SlotB || got[2].Result != "timeout" || e.rooms.settled[ms[2].RoomID] != ms[2].SlotB {
		t.Fatalf("window end: %+v", got[2])
	}
	// Every other duel of the round was a no-show too, so round 1 is now full.
	for _, m := range got {
		if m.Round == 0 && !m.Decided() {
			t.Fatalf("round 0 not settled: %+v", m)
		}
		if m.Round == 1 && !m.Ready() {
			t.Fatalf("round 1 not filled: %+v", m)
		}
	}
	ed, _ := e.repo.GetEdition(ctx, e.ed)
	if ed.State != repository.TournamentRunning {
		t.Fatalf("state: %s", ed.State)
	}
}

func TestTournamentWholeNightByTheClock(t *testing.T) {
	e := newTournamentEnv(t)
	ctx := context.Background()
	e.drawn(t)
	// Nobody ever plays: four windows later the seats decide the champion.
	for k := 0; k < 4; k++ {
		e.now = e.start.Add(time.Duration(30*k+31) * time.Minute)
		e.svc.Tick(ctx)
	}
	ed, _ := e.repo.GetEdition(ctx, e.ed)
	if ed.State != repository.TournamentFinished || ed.ChampionID == "" {
		t.Fatalf("after the night: %s champion %q", ed.State, ed.ChampionID)
	}
	if p, _ := e.repo.Prize(ctx, e.ed, ed.ChampionID); p == nil || p.Tier != repository.TournamentTierChampion || p.Claimed {
		t.Fatalf("champion prize: %+v", p)
	}
}

type roundNotes struct {
	mu    sync.Mutex
	round map[string]int // user → "round" events received
}

func (n *roundNotes) Notify(user, typ string, p map[string]any) {
	if typ != "tournament_changed" || p["reason"] != "round" {
		return
	}
	n.mu.Lock()
	n.round[user]++
	n.mu.Unlock()
}

// Every round start (not only the first) is announced once, so an open
// bracket turns its «شروع بازی» on by itself.
func TestTournamentAnnouncesEveryRoundStart(t *testing.T) {
	e := newTournamentEnv(t)
	ctx := context.Background()
	notes := &roundNotes{round: map[string]int{}}
	e.svc.SetNotifier(notes)
	ids := e.drawn(t)

	e.now = e.start.Add(time.Second)
	e.svc.Tick(ctx)
	e.svc.Tick(ctx) // a second tick in the same round says nothing more
	if got := notes.round[ids[0]]; got != 1 {
		t.Fatalf("round 0: %d announcements, want 1", got)
	}
	e.playRound(t, 0)
	e.now = e.start.Add(31 * time.Minute)
	e.svc.Tick(ctx)
	if got := notes.round[ids[0]]; got != 2 {
		t.Fatalf("round 1: %d announcements, want 2", got)
	}
}

// ---- admin ----

func TestTournamentAdminValidation(t *testing.T) {
	e := newTournamentEnv(t)
	ctx := context.Background()
	actor := service.AuditActor{Name: "script"}
	good := service.TournamentEditionInput{Title: "یلدا", StartsAt: e.now.Add(48 * time.Hour)}
	bad := []service.TournamentEditionInput{
		{Title: "", StartsAt: good.StartsAt},
		{Title: "x", StartsAt: e.now.Add(-time.Hour)},
		{Title: "x", StartsAt: good.StartsAt, NoShowMinutes: ptr(40)},
		{Title: "x", StartsAt: good.StartsAt, PrizeSemiCoins: ptr(-1)},
	}
	svc := service.NewTournamentService(e.repo, e.users, e.rooms, nil, service.NewAuditService(testutil.NewFakeAdminStore()))
	svc.SetNow(func() time.Time { return e.now })
	for i, in := range bad {
		if _, err := svc.AdminCreate(ctx, actor, in, ""); !errors.Is(err, service.ErrInvalidTournament) {
			t.Errorf("case %d: %v", i, err)
		}
	}
	v, err := svc.AdminCreate(ctx, actor, good, "")
	if err != nil || v.State != "scheduled" || v.PrizeChampionCoins != 1000 || v.RoundMinutes != 30 {
		t.Fatalf("create: %+v %v", v, err)
	}
	upd := good
	upd.PrizeChampionDataGB = ptr(50)
	if v, err = svc.AdminUpdate(ctx, actor, v.ID, upd, ""); err != nil || v.PrizeChampionDataGB != 50 {
		t.Fatalf("update: %+v %v", v, err)
	}
	if _, err := svc.AdminCancel(ctx, actor, v.ID, ""); err != nil {
		t.Fatal(err)
	}
	if _, err := svc.AdminUpdate(ctx, actor, v.ID, upd, ""); !errors.Is(err, service.ErrTournamentNotEditable) {
		t.Fatalf("update after cancel: %v", err)
	}
	// The cancelled edition is listed nowhere; the one of newTournamentEnv is.
	ov, err := svc.Overview(ctx, "")
	if err != nil || len(ov.Active) != 1 || ov.Active[0].Edition.ID != e.ed || len(ov.Completed) != 0 {
		t.Fatalf("overview: %+v %v", ov, err)
	}
}

func TestTournamentAdminDetailAndDataPaid(t *testing.T) {
	e := newTournamentEnv(t)
	ctx := context.Background()
	actor := service.AuditActor{Name: "script"}
	svc := service.NewTournamentService(e.repo, e.users, e.rooms, nil, service.NewAuditService(testutil.NewFakeAdminStore()))
	svc.SetNow(func() time.Time { return e.now })

	// Before the draw: seats and a waiting list, no bracket.
	ids := e.fill(t, 16)
	late := e.user(t, "late", true)
	if _, err := e.svc.JoinWaiting(ctx, late, e.ed); err != nil {
		t.Fatal(err)
	}
	d, err := svc.AdminGet(ctx, e.ed)
	if err != nil || len(d.Players) != 16 || len(d.Waiting) != 1 || d.Waiting[0].Username != "late" || len(d.Rounds) != 0 {
		t.Fatalf("pre-draw detail: %+v %v", d, err)
	}
	if d.Players[0].Phone == "" || d.Players[0].Status != "" {
		t.Fatalf("first player: %+v", d.Players[0])
	}
	if _, err := svc.AdminGet(ctx, "not-a-uuid"); !errors.Is(err, repository.ErrTournamentNotFound) {
		t.Fatalf("malformed id: %v", err)
	}

	// After the whole night: statuses, bracket and the champion's prize.
	e.now = e.start.Add(-5 * time.Minute)
	e.svc.Tick(ctx)
	for round := 0; round < 4; round++ {
		e.playRound(t, round)
	}
	d, err = svc.AdminGet(ctx, e.ed)
	if err != nil || len(d.Rounds) != 4 || len(d.Rounds[0].Matches) != 8 || len(d.Rounds[3].Matches) != 1 {
		t.Fatalf("detail: %+v %v", d, err)
	}
	alive, out, champs := 0, 0, 0
	for _, p := range d.Players {
		switch p.Status {
		case "alive":
			alive++
		case "out":
			out++
		case "champion":
			champs++
		}
	}
	if alive != 0 || out != 15 || champs != 1 || len(d.Prizes) != 4 || d.Prizes[0].Tier != "champion" {
		t.Fatalf("statuses alive=%d out=%d champ=%d prizes=%+v", alive, out, champs, d.Prizes)
	}
	if d.Rounds[0].Matches[0].A.Username == "" {
		t.Fatalf("match names: %+v", d.Rounds[0].Matches[0])
	}
	champ := d.Prizes[0]
	if champ.DataGB != 30 || champ.DataPaidAt != nil || !d.Edition.ChampionDataPending {
		t.Fatalf("champion prize: %+v", champ)
	}

	paid, err := svc.AdminMarkDataPaid(ctx, actor, e.ed, champ.UserID, "")
	if err != nil || paid.DataPaidAt == nil || paid.DataPaidBy != "script" {
		t.Fatalf("mark paid: %+v %v", paid, err)
	}
	if d2, _ := svc.AdminGet(ctx, e.ed); d2.Edition.ChampionDataPending {
		t.Fatal("still pending after payment")
	}
	again, err := svc.AdminMarkDataPaid(ctx, actor, e.ed, champ.UserID, "")
	if err != nil || !again.DataPaidAt.Equal(*paid.DataPaidAt) {
		t.Fatalf("second mark must not restamp: %+v %v", again, err)
	}
	// A prize without a data package (the finalist's) cannot be marked.
	if _, err := svc.AdminMarkDataPaid(ctx, actor, e.ed, d.Prizes[1].UserID, ""); !errors.Is(err, repository.ErrTournamentNotFound) {
		t.Fatalf("finalist: %v", err)
	}
	_ = ids
}

func ptr[T any](v T) *T { return &v }

// ---- any size ----

func (e *tournamentEnv) sized(t *testing.T, capacity int) {
	t.Helper()
	ed, err := e.repo.CreateEdition(context.Background(), repository.TournamentEditionInput{
		Title: "big", StartsAt: e.start, Capacity: capacity, RoundMinutes: 30, NoShowMinutes: 5,
		DrawMinutesBefore: 5, PrizeChampionCoins: 1000, PrizeFinalistCoins: 500, PrizeSemiCoins: 200,
	}, "test")
	if err != nil {
		t.Fatal(err)
	}
	e.ed = ed.ID
}

func TestTournamentAnySize(t *testing.T) {
	for _, capacity := range []int{4, 8, 64, 256} {
		t.Run(fmt.Sprint(capacity), func(t *testing.T) {
			e := newTournamentEnv(t)
			ctx := context.Background()
			e.sized(t, capacity)
			ids := e.fill(t, capacity)
			if _, err := e.svc.Register(ctx, e.user(t, "late", true), e.ed); !errors.Is(err, repository.ErrTournamentFull) {
				t.Fatalf("one too many: %v", err)
			}
			e.now = e.start.Add(-5 * time.Minute)
			e.svc.Tick(ctx)
			if got := len(e.matches(t)); got != capacity-1 {
				t.Fatalf("matches: %d", got)
			}
			rounds := 0
			for n := capacity; n > 1; n /= 2 {
				rounds++
			}
			b, err := e.svc.Bracket(ctx, ids[0], e.ed)
			if err != nil || b == nil || len(b.Players) != capacity || len(b.Rounds) != rounds ||
				b.Rounds[0].Size != capacity || b.Rounds[rounds-1].Size != 2 {
				t.Fatalf("bracket: %v", err)
			}
			for k := 0; k < rounds; k++ {
				e.playRound(t, k)
			}
			ed, _ := e.repo.GetEdition(ctx, e.ed)
			final := e.matches(t)[capacity-2]
			if ed.State != repository.TournamentFinished || ed.ChampionID != final.SlotA {
				t.Fatalf("finished: %+v", ed)
			}
			var prizes int
			e.db.QueryRow(`SELECT count(*) FROM tournament_prizes WHERE edition_id=$1`, e.ed).Scan(&prizes)
			if prizes != 4 {
				t.Fatalf("prizes: %d", prizes)
			}
			// A guest sees the finished one with its champion and prizes.
			ov, err := e.svc.Overview(ctx, "")
			if err != nil || len(ov.Completed) != 1 {
				t.Fatalf("overview: %+v %v", ov, err)
			}
			done := ov.Completed[0]
			if done.Status != "finished" || done.Champion == nil || done.Champion.ID != ed.ChampionID ||
				done.Seated != capacity || len(done.Edition.Prizes) != 3 || done.MySeat != nil {
				t.Fatalf("completed card: %+v", done)
			}
		})
	}
}

func TestTournamentCapacityChange(t *testing.T) {
	e := newTournamentEnv(t)
	ctx := context.Background()
	actor := service.AuditActor{Name: "script"}
	svc := service.NewTournamentService(e.repo, e.users, e.rooms, nil, service.NewAuditService(testutil.NewFakeAdminStore()))
	svc.SetNow(func() time.Time { return e.now })
	e.fill(t, 16)
	w := e.user(t, "waiter", true)
	if _, err := e.svc.JoinWaiting(ctx, w, e.ed); err != nil {
		t.Fatal(err)
	}
	in := service.TournamentEditionInput{Title: "t", StartsAt: e.start, Capacity: ptr(8)}
	if _, err := svc.AdminUpdate(ctx, actor, e.ed, in, ""); !errors.Is(err, repository.ErrTournamentCapacityTooSmall) {
		t.Fatalf("shrinking a full one: %v", err)
	}
	in.Capacity = ptr(20)
	if _, err := svc.AdminUpdate(ctx, actor, e.ed, in, ""); !errors.Is(err, service.ErrInvalidTournament) {
		t.Fatalf("not a power of two: %v", err)
	}
	in.Capacity = ptr(32)
	v, err := svc.AdminUpdate(ctx, actor, e.ed, in, "")
	if err != nil || v.Capacity != 32 || v.Seated != 17 || v.Waiting != 0 {
		t.Fatalf("growing promotes the waiting list: %+v %v", v, err)
	}
	mine, _ := e.svc.Registration(ctx, w, e.ed)
	if mine.Status != "registered" || *mine.MySeat != 17 {
		t.Fatalf("promoted waiter: %+v", mine)
	}
}

// Tonight's case: 16 seats, 10 taken, two fake players out, then down to 8.
func TestTournamentAdminRemoveAndShrink(t *testing.T) {
	e := newTournamentEnv(t)
	ctx := context.Background()
	actor := service.AuditActor{Name: "script"}
	live := &liveEvents{}
	svc := service.NewTournamentService(e.repo, e.users, e.rooms, nil, service.NewAuditService(testutil.NewFakeAdminStore()))
	svc.SetNow(func() time.Time { return e.now })
	svc.SetShuffle(func([]string) {})
	svc.SetBroadcaster(live)
	ids := e.fill(t, 10)
	in := service.TournamentEditionInput{Title: "t", StartsAt: e.start, Capacity: ptr(8)}

	if _, err := svc.AdminUpdate(ctx, actor, e.ed, in, ""); !errors.Is(err, repository.ErrTournamentCapacityTooSmall) {
		t.Fatalf("ten players do not fit in 8: %v", err)
	}
	for _, i := range []int{2, 6} { // seats 3 and 7
		if _, err := svc.AdminRemovePlayer(ctx, actor, e.ed, ids[i], ""); err != nil {
			t.Fatalf("remove player %d: %v", i, err)
		}
	}
	if len(live.reasons) != 2 {
		t.Fatalf("every removal reaches the open apps: %v", live.reasons)
	}
	if _, err := svc.AdminRemovePlayer(ctx, actor, e.ed, ids[2], ""); !errors.Is(err, repository.ErrTournamentNotEntered) {
		t.Fatalf("removing twice: %v", err)
	}
	if _, err := svc.AdminRemovePlayer(ctx, actor, e.ed, "nope", ""); !errors.Is(err, repository.ErrTournamentNotFound) {
		t.Fatalf("malformed player id: %v", err)
	}

	// Seats 9 and 10 are still taken, but eight players fit: they are
	// renumbered 1..8 in the same order.
	v, err := svc.AdminUpdate(ctx, actor, e.ed, in, "")
	if err != nil || v.Capacity != 8 || v.Seated != 8 {
		t.Fatalf("shrink: %+v %v", v, err)
	}
	left := []string{ids[0], ids[1], ids[3], ids[4], ids[5], ids[7], ids[8], ids[9]}
	seats, err := e.repo.Seats(ctx, e.ed)
	if err != nil || len(seats) != 8 {
		t.Fatalf("seats: %+v %v", seats, err)
	}
	for i, s := range seats {
		if s.Seat != i+1 || s.UserID != left[i] {
			t.Fatalf("seat %d: %+v", i+1, s)
		}
	}

	// It is full now: a removed player can only wait, and removing a seated one
	// moves them in. Someone on the waiting list can be removed too.
	for _, id := range []string{ids[2], ids[6]} {
		if _, err := svc.JoinWaiting(ctx, id, e.ed); err != nil {
			t.Fatalf("join waiting: %v", err)
		}
	}
	if _, err := svc.AdminRemovePlayer(ctx, actor, e.ed, ids[6], ""); err != nil {
		t.Fatalf("remove a waiter: %v", err)
	}
	if v, err = svc.AdminRemovePlayer(ctx, actor, e.ed, ids[0], ""); err != nil || v.Seated != 8 || v.Waiting != 0 {
		t.Fatalf("the waiter takes the seat: %+v %v", v, err)
	}

	// The night goes on as an 8-player draw, and nobody can be removed any more.
	e.now = e.start.Add(-5 * time.Minute)
	if _, err := svc.AdminRemovePlayer(ctx, actor, e.ed, ids[1], ""); !errors.Is(err, service.ErrTournamentNotEditable) {
		t.Fatalf("at the draw time: %v", err)
	}
	svc.Tick(ctx)
	if got := len(e.matches(t)); got != 7 {
		t.Fatalf("matches: %d, want 7", got)
	}
	if _, err := svc.AdminRemovePlayer(ctx, actor, e.ed, ids[1], ""); !errors.Is(err, service.ErrTournamentNotEditable) {
		t.Fatalf("after the draw: %v", err)
	}
}

type liveEvents struct {
	mu      sync.Mutex
	reasons []string
}

func (l *liveEvents) Broadcast(typ string, p map[string]any) {
	l.mu.Lock()
	defer l.mu.Unlock()
	if typ == "tournament_changed" {
		l.reasons = append(l.reasons, p["reason"].(string))
	}
}

func (l *liveEvents) created() (n int) {
	l.mu.Lock()
	defer l.mu.Unlock()
	for _, r := range l.reasons {
		if r == "created" {
			n++
		}
	}
	return n
}

// A new tournament is broadcast once: at creation, or when its registration opens.
func TestTournamentAnnouncesNewEdition(t *testing.T) {
	e := newTournamentEnv(t)
	ctx := context.Background()
	live := &liveEvents{}
	svc := service.NewTournamentService(e.repo, e.users, e.rooms, nil, service.NewAuditService(testutil.NewFakeAdminStore()))
	svc.SetNow(func() time.Time { return e.now })
	svc.SetBroadcaster(live)
	actor := service.AuditActor{Name: "script"}
	start := e.now.Add(48 * time.Hour)

	if _, err := svc.AdminCreate(ctx, actor, service.TournamentEditionInput{Title: "now", StartsAt: start}, ""); err != nil {
		t.Fatal(err)
	}
	if live.created() != 1 {
		t.Fatalf("at creation: %v", live.reasons)
	}
	opens := e.now.Add(time.Hour)
	later, err := svc.AdminCreate(ctx, actor, service.TournamentEditionInput{Title: "later", StartsAt: start, RegistrationOpensAt: &opens}, "")
	if err != nil {
		t.Fatal(err)
	}
	svc.Tick(ctx)
	if v, _ := svc.Registration(ctx, "", later.ID); v != nil || live.created() != 1 {
		t.Fatalf("not published yet: %+v %v", v, live.reasons)
	}
	e.now = opens
	svc.Tick(ctx)
	svc.Tick(ctx)
	if v, _ := svc.Registration(ctx, "", later.ID); v == nil || live.created() != 2 {
		t.Fatalf("after it opened: %v", live.reasons)
	}
}
