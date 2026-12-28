package repository_test

import (
	"context"
	"database/sql"
	"slices"
	"testing"
	"time"

	"wordchain/backend/internal/repository"
	"wordchain/backend/internal/testutil"
	dbmigrations "wordchain/backend/migrations"
)

type partyDB struct {
	t     *testing.T
	db    *sql.DB
	users *repository.UserRepository
	repo  *repository.PartyRepository
}

func newPartyDB(t *testing.T) *partyDB {
	t.Helper()
	db := testutil.NewPostgres(t)
	return &partyDB{t: t, db: db, users: repository.NewUserRepository(db), repo: repository.NewPartyRepository(db)}
}

func (p *partyDB) user(name, code string, coins int) string {
	p.t.Helper()
	u, err := p.users.CreateUsernameAccount(context.Background(), name, code)
	if err != nil {
		p.t.Fatalf("create %s: %v", name, err)
	}
	if err := p.users.AwardCoins(context.Background(), u.ID, coins); err != nil {
		p.t.Fatalf("coins %s: %v", name, err)
	}
	return u.ID
}

func (p *partyDB) coins(ids ...string) []int {
	p.t.Helper()
	out := []int{}
	for _, id := range ids {
		u, err := p.users.GetUserByID(context.Background(), id)
		if err != nil {
			p.t.Fatal(err)
		}
		out = append(out, u.Coins)
	}
	return out
}

func (p *partyDB) count(query string, args ...any) int {
	p.t.Helper()
	var n int
	if err := p.db.QueryRow(query, args...).Scan(&n); err != nil {
		p.t.Fatal(err)
	}
	return n
}

func (p *partyDB) start(fee int, ids ...string) (string, []string) {
	p.t.Helper()
	m := repository.PartyMatch{
		Mode: "race", Visibility: "public", Code: "ABCDEF", HostID: ids[0],
		Settings: []byte(`{"seats":4}`), EntryFee: fee, StartedAt: time.Now(),
	}
	for seat, id := range ids {
		m.Players = append(m.Players, repository.PartySeat{UserID: id, Seat: seat})
	}
	matchID, short, err := p.repo.StartMatch(context.Background(), m)
	if err != nil {
		p.t.Fatalf("StartMatch: %v", err)
	}
	return matchID, short
}

func TestPartyStartTakesEveryFeeOrNone(t *testing.T) {
	p := newPartyDB(t)
	a, b, c := p.user("party_a", "PAAAAA", 100), p.user("party_b", "PBBBBB", 100), p.user("party_c", "PCCCCC", 10)

	id, short := p.start(20, a, b, c)
	if id != "" || !slices.Equal(short, []string{c}) {
		t.Fatalf("id %q, short %v", id, short)
	}
	if got := p.coins(a, b, c); !slices.Equal(got, []int{100, 100, 10}) {
		t.Fatalf("coins taken: %v", got)
	}
	if n := p.count(`SELECT COUNT(*) FROM party_matches`); n != 0 {
		t.Fatalf("%d matches recorded", n)
	}

	if err := p.users.AwardCoins(context.Background(), c, 90); err != nil {
		t.Fatal(err)
	}
	id, short = p.start(20, a, b, c)
	if id == "" || short != nil {
		t.Fatalf("id %q, short %v", id, short)
	}
	if got := p.coins(a, b, c); !slices.Equal(got, []int{80, 80, 80}) {
		t.Fatalf("coins: %v", got)
	}
	if n := p.count(`SELECT COUNT(*) FROM party_match_players WHERE match_id = $1 AND fee_paid = 20 AND paid_at IS NULL`, id); n != 3 {
		t.Fatalf("%d player rows", n)
	}
}

func TestPartyFinishPaysOnce(t *testing.T) {
	p := newPartyDB(t)
	ctx := context.Background()
	a, b, c := p.user("party_a", "PAAAAA", 100), p.user("party_b", "PBBBBB", 100), p.user("party_c", "PCCCCC", 100)
	id, _ := p.start(20, a, b, c)

	first, second, left := 1, 2, 31
	zero := 0
	result := repository.PartyResult{
		MatchID: id, WinnerID: a, Chain: []byte(`[{"player_id":"x","word":"سلام"}]`), EndedAt: time.Now(),
		Players: []repository.PartyPlayerResult{
			{UserID: a, Place: &first, FinalCount: &zero, Payout: 42},
			{UserID: b, Place: &second, FinalCount: &left, Payout: 18},
			{UserID: c, OutReason: "left"},
		},
	}
	for i, want := range []bool{true, false} {
		paid, err := p.repo.FinishMatch(ctx, result)
		if err != nil || paid != want {
			t.Fatalf("finish %d: %v %v", i+1, paid, err)
		}
		if got := p.coins(a, b, c); !slices.Equal(got, []int{122, 98, 80}) {
			t.Fatalf("finish %d: coins %v", i+1, got)
		}
	}
	if n := p.count(`SELECT COUNT(*) FROM party_matches WHERE id = $1 AND status = 'finished' AND winner_id = $2`, id, a); n != 1 {
		t.Fatal("match not finished")
	}
	if n := p.count(`SELECT COUNT(*) FROM party_match_players WHERE match_id = $1 AND user_id = $2 AND place IS NULL AND out_reason = 'left'`, id, c); n != 1 {
		t.Fatal("the leaver's row is wrong")
	}
}

func TestPartyFreeMatch(t *testing.T) {
	p := newPartyDB(t)
	a, b, c := p.user("party_a", "PAAAAA", 0), p.user("party_b", "PBBBBB", 0), p.user("party_c", "PCCCCC", 0)
	id, short := p.start(0, a, b, c)
	if id == "" || short != nil {
		t.Fatalf("id %q, short %v", id, short)
	}
	paid, err := p.repo.FinishMatch(context.Background(), repository.PartyResult{
		MatchID: id, Chain: []byte(`[]`), EndedAt: time.Now(),
		Players: []repository.PartyPlayerResult{{UserID: a}, {UserID: b}, {UserID: c}},
	})
	if err != nil || !paid {
		t.Fatalf("finish with no winner: %v %v", paid, err)
	}
}

func TestPartyAbandonedMatchesGiveTheFeesBack(t *testing.T) {
	p := newPartyDB(t)
	ctx := context.Background()
	a, b, c := p.user("party_a", "PAAAAA", 100), p.user("party_b", "PBBBBB", 100), p.user("party_c", "PCCCCC", 100)

	done, _ := p.start(20, a, b, c)
	if _, err := p.repo.FinishMatch(ctx, repository.PartyResult{
		MatchID: done, Chain: []byte(`[]`), EndedAt: time.Now(),
		Players: []repository.PartyPlayerResult{{UserID: a, Payout: 60}, {UserID: b}, {UserID: c}},
	}); err != nil {
		t.Fatal(err)
	}
	cut, _ := p.start(20, a, b, c)

	matches, coins, err := p.repo.AbandonActive(ctx)
	if err != nil || matches != 1 || coins != 60 {
		t.Fatalf("abandon: %d %d %v", matches, coins, err)
	}
	if got := p.coins(a, b, c); !slices.Equal(got, []int{140, 80, 80}) {
		t.Fatalf("coins: %v", got)
	}
	if n := p.count(`SELECT COUNT(*) FROM party_matches WHERE id = $1 AND status = 'abandoned'`, cut); n != 1 {
		t.Fatal("not marked abandoned")
	}
	// Nothing left to do, and a late result of the dead game pays nothing.
	if matches, coins, err = p.repo.AbandonActive(ctx); err != nil || matches != 0 || coins != 0 {
		t.Fatalf("second abandon: %d %d %v", matches, coins, err)
	}
	paid, err := p.repo.FinishMatch(ctx, repository.PartyResult{
		MatchID: cut, Chain: []byte(`[]`), EndedAt: time.Now(),
		Players: []repository.PartyPlayerResult{{UserID: a, Payout: 60}},
	})
	if err != nil || paid {
		t.Fatalf("finishing an abandoned match: %v %v", paid, err)
	}
}

func TestPartyMigrationGoesDownAndUp(t *testing.T) {
	p := newPartyDB(t)
	for _, file := range []string{
		"032_party_bots.down.sql", "032_party_bots.up.sql",
		"029_party.down.sql", "029_party.up.sql", "032_party_bots.up.sql",
	} {
		script, err := dbmigrations.FS.ReadFile(file)
		if err != nil {
			t.Fatal(err)
		}
		if _, err := p.db.Exec(string(script)); err != nil {
			t.Fatalf("%s: %v", file, err)
		}
	}
}

func TestPartyBotsAreKeptBesideThePlayers(t *testing.T) {
	p := newPartyDB(t)
	ctx := context.Background()
	a, b := p.user("party_a", "PAAAAA", 100), p.user("party_b", "PBBBBB", 100)
	bot := repository.PartyBot{ID: "bot:1", Name: "ربات ۱", Level: "easy", Seat: 2}
	id, short, err := p.repo.StartMatch(ctx, repository.PartyMatch{
		Mode: "race", Visibility: "public", Code: "ABCDEF", HostID: a, Settings: []byte(`{}`), EntryFee: 20,
		StartedAt: time.Now(), Players: []repository.PartySeat{{UserID: a}, {UserID: b, Seat: 1}}, Bots: []repository.PartyBot{bot},
	})
	if err != nil || len(short) != 0 {
		t.Fatalf("StartMatch: %v %v", short, err)
	}
	if got := p.coins(a, b); !slices.Equal(got, []int{80, 80}) {
		t.Fatalf("coins after the start: %v", got)
	}

	first, second, third, zero := 1, 2, 3, 0
	bot.Place, bot.FinalCount = &first, &zero
	paid, err := p.repo.FinishMatch(ctx, repository.PartyResult{
		MatchID: id, Chain: []byte(`[{"player_id":"bot:1","word":"سلام"}]`), EndedAt: time.Now(),
		Players: []repository.PartyPlayerResult{
			{UserID: a, Place: &second, FinalCount: &third, Payout: 28}, {UserID: b, Place: &third, FinalCount: &third, Payout: 12},
		},
		Bots: []repository.PartyBot{bot},
	})
	if err != nil || !paid {
		t.Fatalf("FinishMatch: %v %v", paid, err)
	}
	if got := p.coins(a, b); !slices.Equal(got, []int{108, 92}) {
		t.Fatalf("coins after the end: %v", got)
	}

	m, err := repository.NewAdminRepository(p.db).PartyMatchDetail(ctx, id)
	if err != nil {
		t.Fatal(err)
	}
	if m.WinnerID != "" || len(m.Players) != 2 || len(m.Bots) != 1 {
		t.Fatalf("detail: %+v", m)
	}
	if got := m.Bots[0]; got.Name != "ربات ۱" || got.Level != "easy" || got.Seat != 2 || got.Place == nil || *got.Place != 1 {
		t.Fatalf("bot: %+v", got)
	}
}
