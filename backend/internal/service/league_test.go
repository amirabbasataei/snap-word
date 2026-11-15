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

// fakeLeagueRooms stands in for ws.Hub: the test sets what each room looks like.
type fakeLeagueRooms struct {
	mu      sync.Mutex
	snaps   map[string]ws.LeagueSnapshot
	opened  []string
	settled map[string]string
}

func newFakeLeagueRooms() *fakeLeagueRooms {
	return &fakeLeagueRooms{snaps: map[string]ws.LeagueSnapshot{}, settled: map[string]string{}}
}

func (f *fakeLeagueRooms) OpenLeagueRoom(id string, _ [2]string, _ time.Time, _ ws.LeagueReporter) *ws.Room {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.opened = append(f.opened, id)
	if _, ok := f.snaps[id]; !ok {
		f.snaps[id] = ws.LeagueSnapshot{Exists: true}
	}
	return nil
}
func (f *fakeLeagueRooms) LeagueSnapshot(id string) ws.LeagueSnapshot {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.snaps[id]
}
func (f *fakeLeagueRooms) SettleLeagueRoom(id, winner string) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.settled[id] = winner
}
func (f *fakeLeagueRooms) set(id string, s ws.LeagueSnapshot) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.snaps[id] = s
}

type leagueEnv struct {
	db    *sql.DB
	repo  *repository.LeagueRepository
	users *repository.UserRepository
	rooms *fakeLeagueRooms
	svc   *service.LeagueService
	now   time.Time
	start time.Time // first round
	ed    string    // edition id

	nextPhone int
}

func newLeagueEnv(t *testing.T) *leagueEnv {
	t.Helper()
	db := testutil.NewPostgres(t)
	e := &leagueEnv{db: db, repo: repository.NewLeagueRepository(db), users: repository.NewUserRepository(db), rooms: newFakeLeagueRooms()}
	e.svc = service.NewLeagueService(e.repo, e.users, e.rooms, nil, nil)
	e.start = time.Date(2030, 1, 4, 21, 0, 0, 0, time.UTC)
	e.now = e.start.Add(-3 * time.Hour)
	e.svc.SetNow(func() time.Time { return e.now })
	e.svc.SetShuffle(func([]string) {}) // draw order = seat order
	in := repository.LeagueEditionInput{
		Title: "لیگ تست", StartsAt: e.start, RoundMinutes: 30, NoShowMinutes: 5, ReminderMinutesBefore: 10,
		DrawMinutesBefore: 5, PrizeChampionCoins: 1000, PrizeChampionToman: 100000,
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
func (e *leagueEnv) user(t *testing.T, name string, verified bool) string {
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

func (e *leagueEnv) players(t *testing.T, n int) []string {
	t.Helper()
	ids := make([]string, n)
	for i := range ids {
		ids[i] = e.user(t, fmt.Sprintf("player%02d", i+1), true)
	}
	return ids
}

func (e *leagueEnv) fill(t *testing.T, n int) []string {
	t.Helper()
	ids := e.players(t, n)
	for _, id := range ids {
		if _, err := e.svc.Register(context.Background(), id); err != nil {
			t.Fatalf("register: %v", err)
		}
	}
	return ids
}

func (e *leagueEnv) drawn(t *testing.T) []string {
	t.Helper()
	ids := e.fill(t, 16)
	e.now = e.start.Add(-5 * time.Minute)
	e.svc.Tick(context.Background())
	return ids
}

func (e *leagueEnv) matches(t *testing.T) []repository.LeagueMatch {
	t.Helper()
	ms, err := e.repo.Matches(context.Background(), e.ed)
	if err != nil {
		t.Fatal(err)
	}
	return ms
}

func (e *leagueEnv) coins(t *testing.T, id string) int {
	t.Helper()
	var c int
	if err := e.db.QueryRow(`SELECT coins FROM users WHERE id=$1`, id).Scan(&c); err != nil {
		t.Fatal(err)
	}
	return c
}

// ---- registration ----

func TestLeagueRegistrationLimits(t *testing.T) {
	e := newLeagueEnv(t)
	ctx := context.Background()

	if _, err := e.svc.Register(ctx, e.user(t, "plain", false)); !errors.Is(err, service.ErrLeaguePhoneNeeded) {
		t.Fatalf("unverified phone: %v", err)
	}
	v, err := e.svc.Registration(ctx, e.user(t, "other", false))
	if err != nil || v.Status != "needs_verification" {
		t.Fatalf("unverified status: %+v %v", v, err)
	}

	ids := e.fill(t, 16)
	for i, id := range ids {
		v, err := e.svc.Registration(ctx, id)
		if err != nil || v.Status != "registered" || v.MySeat == nil || *v.MySeat != i+1 || len(v.Seats) != 16 {
			t.Fatalf("player %d: %+v %v", i, v, err)
		}
	}
	// Registering again keeps the seat.
	v, err = e.svc.Register(ctx, ids[3])
	if err != nil || *v.MySeat != 4 {
		t.Fatalf("idempotent register: %+v %v", v, err)
	}
	// The 17th finds it full.
	late := e.user(t, "late", true)
	if _, err := e.svc.Register(ctx, late); !errors.Is(err, repository.ErrLeagueFull) {
		t.Fatalf("17th: %v", err)
	}
	if v, _ := e.svc.Registration(ctx, late); v.Status != "full" {
		t.Fatalf("status for the 17th: %s", v.Status)
	}
	// Seats close at the draw time.
	e.now = e.start.Add(-5 * time.Minute)
	if _, err := e.svc.Register(ctx, late); !errors.Is(err, repository.ErrLeagueClosed) {
		t.Fatalf("after the draw time: %v", err)
	}
	if _, err := e.svc.CancelRegistration(ctx, ids[0]); !errors.Is(err, repository.ErrLeagueClosed) {
		t.Fatalf("cancel after the draw time: %v", err)
	}
}

func TestLeagueRegistrationRace(t *testing.T) {
	e := newLeagueEnv(t)
	ctx := context.Background()
	ids := e.players(t, 24)
	var wg sync.WaitGroup
	var mu sync.Mutex
	full, ok := 0, 0
	for _, id := range ids {
		wg.Add(1)
		go func() {
			defer wg.Done()
			_, err := e.svc.Register(ctx, id)
			mu.Lock()
			defer mu.Unlock()
			switch {
			case err == nil:
				ok++
			case errors.Is(err, repository.ErrLeagueFull):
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

func TestLeagueWaitingList(t *testing.T) {
	e := newLeagueEnv(t)
	ctx := context.Background()
	w1, w2 := e.user(t, "waiter1", true), e.user(t, "waiter2", true)

	// Seats are free: a waiting list makes no sense yet.
	if _, err := e.svc.JoinWaiting(ctx, w1); !errors.Is(err, repository.ErrLeagueNotWaiting) {
		t.Fatalf("waiting with free seats: %v", err)
	}
	ids := e.fill(t, 16)
	for _, id := range []string{w1, w2, w1} { // w1 twice: idempotent
		v, err := e.svc.JoinWaiting(ctx, id)
		if err != nil || !v.OnWaitingList || v.Status != "full" {
			t.Fatalf("join waiting: %+v %v", v, err)
		}
	}
	if v, _ := e.svc.Registration(ctx, w1); v.WaitingCount != 2 {
		t.Fatalf("waiting count: %d", v.WaitingCount)
	}
	// A waiter cannot take a seat of a full league.
	if _, err := e.svc.Register(ctx, w2); !errors.Is(err, repository.ErrLeagueFull) {
		t.Fatalf("waiter registers: %v", err)
	}
	// Seat 5 is given back: the longest waiter (w1) takes exactly that seat.
	if _, err := e.svc.CancelRegistration(ctx, ids[4]); err != nil {
		t.Fatal(err)
	}
	v, _ := e.svc.Registration(ctx, w1)
	if v.Status != "registered" || v.MySeat == nil || *v.MySeat != 5 || v.WaitingCount != 1 || v.OnWaitingList {
		t.Fatalf("promoted: %+v", v)
	}
	if v, _ := e.svc.Registration(ctx, w2); v.Status != "full" || !v.OnWaitingList {
		t.Fatalf("w2 still waits: %+v", v)
	}
	// w2 leaves the list; cancelling twice is harmless.
	for i := 0; i < 2; i++ {
		if _, err := e.svc.CancelRegistration(ctx, w2); err != nil {
			t.Fatal(err)
		}
	}
	if v, _ := e.svc.Registration(ctx, w2); v.OnWaitingList || v.WaitingCount != 0 {
		t.Fatalf("left the list: %+v", v)
	}
}

func TestLeagueReminder(t *testing.T) {
	e := newLeagueEnv(t)
	ctx := context.Background()
	id := e.fill(t, 1)[0]
	v, err := e.svc.SetReminder(ctx, id, true)
	if err != nil || !v.ReminderOn {
		t.Fatalf("reminder on: %+v %v", v, err)
	}
	if _, err := e.svc.SetReminder(ctx, e.user(t, "nobody", true), true); !errors.Is(err, repository.ErrLeagueNotEntered) {
		t.Fatalf("reminder without a seat: %v", err)
	}
}

// ---- draw ----

func TestLeagueDrawCancelsWithTooFewPlayers(t *testing.T) {
	e := newLeagueEnv(t)
	e.fill(t, 11)
	e.now = e.start.Add(-5 * time.Minute)
	e.svc.Tick(context.Background())
	ed, _ := e.repo.GetEdition(context.Background(), e.ed)
	if ed.State != repository.LeagueCancelled || len(e.matches(t)) != 0 {
		t.Fatalf("state %s, matches %d", ed.State, len(e.matches(t)))
	}
}

func TestLeagueDraw(t *testing.T) {
	e := newLeagueEnv(t)
	ctx := context.Background()
	ids := e.fill(t, 16)

	// Before the draw time nothing happens.
	e.now = e.start.Add(-6 * time.Minute)
	e.svc.Tick(ctx)
	if b, _ := e.svc.Bracket(ctx, ids[0]); b != nil {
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
	b, err := e.svc.Bracket(ctx, ids[2])
	if err != nil || b == nil || len(b.Players) != 16 || len(b.Rounds) != 4 || b.Rounds[0].Status != "upcoming" || b.MyID != ids[2] {
		t.Fatalf("bracket: %+v %v", b, err)
	}
	if v, _ := e.svc.Registration(ctx, ids[2]); v.Status != "closed" {
		t.Fatalf("registration after the draw: %s", v.Status)
	}
}

func TestLeagueDrawRace(t *testing.T) {
	e := newLeagueEnv(t)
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
func (e *leagueEnv) playRound(t *testing.T, round int) {
	t.Helper()
	for _, m := range e.matches(t) {
		if m.Round == round && !m.Decided() {
			e.svc.LeagueMatchFinished(m.RoomID, m.SlotA, map[string]int{m.SlotA: 120, m.SlotB: 90})
		}
	}
}

func TestLeagueProgressionAndPrizes(t *testing.T) {
	e := newLeagueEnv(t)
	ctx := context.Background()
	ids := e.drawn(t)

	// Replays and concurrent duplicates of one result change nothing.
	first := e.matches(t)[0]
	var wg sync.WaitGroup
	for i := 0; i < 6; i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			e.svc.LeagueMatchFinished(first.RoomID, first.SlotA, map[string]int{first.SlotA: 100, first.SlotB: 50})
		}()
	}
	wg.Wait()
	e.svc.LeagueMatchFinished(first.RoomID, first.SlotB, map[string]int{first.SlotA: 1, first.SlotB: 999}) // too late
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
	if ed.State != repository.LeagueDrawn && ed.State != repository.LeagueRunning {
		t.Fatalf("before the final: %s", ed.State)
	}
	e.playRound(t, 3)
	e.playRound(t, 3) // replay of the final
	ed, _ = e.repo.GetEdition(ctx, e.ed)
	final := e.matches(t)[14]
	if ed.State != repository.LeagueFinished || ed.ChampionID != final.SlotA {
		t.Fatalf("finished: %+v, final %+v", ed, final)
	}

	var n int
	e.db.QueryRow(`SELECT count(*) FROM league_prizes WHERE edition_id=$1`, e.ed).Scan(&n)
	if n != 4 {
		t.Fatalf("prizes: %d", n)
	}
	// Finalist and both semi-finalists were paid through the reward inbox, once.
	var rewards, coins int
	e.db.QueryRow(`SELECT count(*), COALESCE(sum(coins),0) FROM inbox_rewards WHERE kind=$1 AND ref=$2`,
		service.LeaguePrizeKind, e.ed).Scan(&rewards, &coins)
	e.svc.Tick(ctx) // the healing pass must not pay again
	var rewards2 int
	e.db.QueryRow(`SELECT count(*) FROM inbox_rewards WHERE kind=$1 AND ref=$2`, service.LeaguePrizeKind, e.ed).Scan(&rewards2)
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
			if _, err := e.svc.ClaimPrize(ctx, champ); err != nil {
				t.Errorf("claim: %v", err)
			}
		}()
	}
	wg.Wait()
	if got := e.coins(t, champ); got != before+1000 {
		t.Fatalf("champion coins: %d, want %d", got, before+1000)
	}
	b, _ := e.svc.Bracket(ctx, champ)
	if !b.PrizeClaimed || b.ChampionPrize == nil || *b.ChampionPrize.ChargeToman != 100000 {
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
	if _, err := e.svc.ClaimPrize(ctx, loser); !errors.Is(err, service.ErrLeagueNoPrize) {
		t.Fatalf("claim without prize: %v", err)
	}
	if got := b.Rounds[3].Status; got != "done" {
		t.Fatalf("final status: %s", got)
	}
}

// ---- joining a match, no-shows, window end ----

func TestLeagueJoinMyMatch(t *testing.T) {
	e := newLeagueEnv(t)
	ctx := context.Background()
	e.drawn(t)
	m0 := e.matches(t)[0]

	if _, err := e.svc.JoinMyMatch(ctx, m0.SlotA); !errors.Is(err, service.ErrLeagueNotStarted) {
		t.Fatalf("before the round: %v", err)
	}
	e.now = e.start.Add(time.Minute)
	room, err := e.svc.JoinMyMatch(ctx, m0.SlotA)
	if err != nil || room != m0.RoomID {
		t.Fatalf("join: %q %v", room, err)
	}
	if again, _ := e.svc.JoinMyMatch(ctx, m0.SlotB); again != room {
		t.Fatal("both players must get the same room")
	}
	if _, err := e.svc.JoinMyMatch(ctx, e.user(t, "stranger", true)); !errors.Is(err, service.ErrLeagueNoMatch) {
		t.Fatalf("not in the draw: %v", err)
	}
	// After the no-show deadline an unstarted duel can no longer be entered.
	e.now = e.start.Add(5 * time.Minute)
	m1 := e.matches(t)[1]
	if _, err := e.svc.JoinMyMatch(ctx, m1.SlotA); !errors.Is(err, service.ErrLeagueLate) {
		t.Fatalf("late: %v", err)
	}
}

func TestLeagueNoShowRules(t *testing.T) {
	e := newLeagueEnv(t)
	ctx := context.Background()
	e.drawn(t)
	ms := e.matches(t)

	// Match 0: only B is in the room. Match 1: nobody. Match 2: game on, within its window.
	e.rooms.set(ms[0].RoomID, ws.LeagueSnapshot{Exists: true, Present: []string{ms[0].SlotB}})
	e.rooms.set(ms[2].RoomID, ws.LeagueSnapshot{Exists: true, Started: true, Present: []string{ms[2].SlotA, ms[2].SlotB},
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
	if ed.State != repository.LeagueRunning {
		t.Fatalf("state: %s", ed.State)
	}
}

func TestLeagueWholeNightByTheClock(t *testing.T) {
	e := newLeagueEnv(t)
	ctx := context.Background()
	e.drawn(t)
	// Nobody ever plays: four windows later the seats decide the champion.
	for k := 0; k < 4; k++ {
		e.now = e.start.Add(time.Duration(30*k+31) * time.Minute)
		e.svc.Tick(ctx)
	}
	ed, _ := e.repo.GetEdition(ctx, e.ed)
	if ed.State != repository.LeagueFinished || ed.ChampionID == "" {
		t.Fatalf("after the night: %s champion %q", ed.State, ed.ChampionID)
	}
	if p, _ := e.repo.Prize(ctx, e.ed, ed.ChampionID); p == nil || p.Tier != repository.LeagueTierChampion || p.Claimed {
		t.Fatalf("champion prize: %+v", p)
	}
}

type roundNotes struct {
	mu    sync.Mutex
	round map[string]int // user → "round" events received
}

func (n *roundNotes) Notify(user, typ string, p map[string]any) {
	if typ != "league_changed" || p["reason"] != "round" {
		return
	}
	n.mu.Lock()
	n.round[user]++
	n.mu.Unlock()
}

// Every round start (not only the first) is announced once, so an open
// bracket turns its «شروع بازی» on by itself.
func TestLeagueAnnouncesEveryRoundStart(t *testing.T) {
	e := newLeagueEnv(t)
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

func TestLeagueAdminValidation(t *testing.T) {
	e := newLeagueEnv(t)
	ctx := context.Background()
	actor := service.AuditActor{Name: "script"}
	good := service.LeagueEditionInput{Title: "یلدا", StartsAt: e.now.Add(48 * time.Hour)}
	bad := []service.LeagueEditionInput{
		{Title: "", StartsAt: good.StartsAt},
		{Title: "x", StartsAt: e.now.Add(-time.Hour)},
		{Title: "x", StartsAt: good.StartsAt, NoShowMinutes: ptr(40)},
		{Title: "x", StartsAt: good.StartsAt, PrizeSemiCoins: ptr(-1)},
	}
	svc := service.NewLeagueService(e.repo, e.users, e.rooms, nil, service.NewAuditService(testutil.NewFakeAdminStore()))
	svc.SetNow(func() time.Time { return e.now })
	for i, in := range bad {
		if _, err := svc.AdminCreate(ctx, actor, in, ""); !errors.Is(err, service.ErrInvalidLeague) {
			t.Errorf("case %d: %v", i, err)
		}
	}
	v, err := svc.AdminCreate(ctx, actor, good, "")
	if err != nil || v.State != "scheduled" || v.PrizeChampionCoins != 1000 || v.RoundMinutes != 30 {
		t.Fatalf("create: %+v %v", v, err)
	}
	upd := good
	upd.PrizeChampionToman = ptr(250000)
	if v, err = svc.AdminUpdate(ctx, actor, v.ID, upd, ""); err != nil || v.PrizeChampionToman != 250000 {
		t.Fatalf("update: %+v %v", v, err)
	}
	if _, err := svc.AdminCancel(ctx, actor, v.ID, ""); err != nil {
		t.Fatal(err)
	}
	if _, err := svc.AdminUpdate(ctx, actor, v.ID, upd, ""); !errors.Is(err, service.ErrLeagueNotEditable) {
		t.Fatalf("update after cancel: %v", err)
	}
	// The earliest playable edition is still the one made by newLeagueEnv.
	if cur, _ := svc.Registration(ctx, e.user(t, "viewer", true)); cur == nil || cur.Edition.ID != e.ed {
		t.Fatalf("current edition: %+v", cur)
	}
}

func TestLeagueAdminDetailAndTomanPaid(t *testing.T) {
	e := newLeagueEnv(t)
	ctx := context.Background()
	actor := service.AuditActor{Name: "script"}
	svc := service.NewLeagueService(e.repo, e.users, e.rooms, nil, service.NewAuditService(testutil.NewFakeAdminStore()))
	svc.SetNow(func() time.Time { return e.now })

	// Before the draw: seats and a waiting list, no bracket.
	ids := e.fill(t, 16)
	late := e.user(t, "late", true)
	if _, err := e.svc.JoinWaiting(ctx, late); err != nil {
		t.Fatal(err)
	}
	d, err := svc.AdminGet(ctx, e.ed)
	if err != nil || len(d.Players) != 16 || len(d.Waiting) != 1 || d.Waiting[0].Username != "late" || len(d.Rounds) != 0 {
		t.Fatalf("pre-draw detail: %+v %v", d, err)
	}
	if d.Players[0].Phone == "" || d.Players[0].Status != "" {
		t.Fatalf("first player: %+v", d.Players[0])
	}
	if _, err := svc.AdminGet(ctx, "not-a-uuid"); !errors.Is(err, repository.ErrLeagueNotFound) {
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
	if champ.ChargeToman != 100000 || champ.TomanPaidAt != nil || !d.Edition.ChampionTomanPending {
		t.Fatalf("champion prize: %+v", champ)
	}

	paid, err := svc.AdminMarkTomanPaid(ctx, actor, e.ed, champ.UserID, "")
	if err != nil || paid.TomanPaidAt == nil || paid.TomanPaidBy != "script" {
		t.Fatalf("mark paid: %+v %v", paid, err)
	}
	if d2, _ := svc.AdminGet(ctx, e.ed); d2.Edition.ChampionTomanPending {
		t.Fatal("still pending after payment")
	}
	again, err := svc.AdminMarkTomanPaid(ctx, actor, e.ed, champ.UserID, "")
	if err != nil || !again.TomanPaidAt.Equal(*paid.TomanPaidAt) {
		t.Fatalf("second mark must not restamp: %+v %v", again, err)
	}
	// A prize without a top-up (the finalist's) cannot be marked.
	if _, err := svc.AdminMarkTomanPaid(ctx, actor, e.ed, d.Prizes[1].UserID, ""); !errors.Is(err, repository.ErrLeagueNotFound) {
		t.Fatalf("finalist: %v", err)
	}
	_ = ids
}

func ptr[T any](v T) *T { return &v }
