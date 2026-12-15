package repository_test

import (
	"context"
	"errors"
	"fmt"
	"strings"
	"testing"
	"time"

	"wordchain/backend/internal/config"
	"wordchain/backend/internal/repository"
	"wordchain/backend/internal/testutil"
)

const (
	apUserA = "aaaa0000-0000-4000-8000-0000000000a1"
	apUserB = "aaaa0000-0000-4000-8000-0000000000a2"
	apUserC = "aaaa0000-0000-4000-8000-0000000000a3"

	apFinished  = "bbbb0000-0000-4000-8000-0000000000b1" // race, public, 10 Dec
	apAbandoned = "bbbb0000-0000-4000-8000-0000000000b2" // elimination, private, 12 Dec
	apActive    = "bbbb0000-0000-4000-8000-0000000000b3" // elimination, public, 14 Dec

	apPrivateCode = "QX7K2M"
)

// seedParty writes three matches of three players over three days:
//
//	finished  race         public   A 1st (+36), B 2nd (+12), C left, unranked
//	abandoned elimination  private  A, B: the fees were given back
//	active    elimination  public   B, C: still playing, nothing paid
func seedParty(t *testing.T) *repository.AdminRepository {
	t.Helper()
	db := testutil.NewPostgres(t)
	exec := func(q string, args ...any) {
		t.Helper()
		if _, err := db.Exec(q, args...); err != nil {
			t.Fatalf("%s: %v", q, err)
		}
	}
	exec(`INSERT INTO users (id, phone, username) VALUES
	  ($1,'09150000001','ali'), ($2,'09150000002','sara'), ($3,'09150000003','reza')`, apUserA, apUserB, apUserC)

	exec(`INSERT INTO party_matches (id, mode, visibility, code, host_id, settings, entry_fee, status, winner_id, chain, started_at, ended_at)
	  VALUES ($1,'race','public','AAAAAA',$2,
	    '{"mode":"race","seats":3,"fee":20,"turn_sec":15,"drop_ms":500,"floor_sec":5,"target":20,"rules":{"skip":"ش"}}',
	    20,'finished',$2,'[{"player_id":"`+apUserA+`","word":"کتاب"},{"player_id":"`+apUserB+`","word":"بهار"}]',
	    '2026-12-10 10:00:00+00','2026-12-10 10:01:30+00')`, apFinished, apUserA)
	exec(`INSERT INTO party_matches (id, mode, visibility, code, host_id, settings, entry_fee, status, started_at, ended_at)
	  VALUES ($1,'elimination','private',$2,$3,'{"mode":"elimination","seats":4,"fee":20}',20,'abandoned',
	    '2026-12-12 10:00:00+00','2026-12-12 11:00:00+00')`, apAbandoned, apPrivateCode, apUserA)
	exec(`INSERT INTO party_matches (id, mode, visibility, code, host_id, settings, entry_fee, status, started_at)
	  VALUES ($1,'elimination','public','CCCCCC',$2,'{"mode":"elimination","seats":3,"fee":20}',20,'active','2026-12-14 10:00:00+00')`,
		apActive, apUserB)

	exec(`INSERT INTO party_match_players (match_id, user_id, seat, place, final_count, out_reason, fee_paid, payout, paid_at) VALUES
	  ($1,$4,0,1,0,NULL,20,36,now()), ($1,$5,1,2,4,NULL,20,12,now()), ($1,$6,2,NULL,7,'left',20,0,now()),
	  ($2,$4,0,NULL,NULL,NULL,20,20,now()), ($2,$5,1,NULL,NULL,NULL,20,20,now()),
	  ($3,$5,0,NULL,NULL,NULL,20,0,NULL), ($3,$6,1,NULL,NULL,NULL,20,0,NULL)`,
		apFinished, apAbandoned, apActive, apUserA, apUserB, apUserC)
	return repository.NewAdminRepository(db)
}

func partyIDs(rows []repository.AdminPartyRow) []string {
	out := []string{}
	for _, r := range rows {
		out = append(out, r.ID)
	}
	return out
}

func TestAdminPartyList(t *testing.T) {
	repo := seedParty(t)
	ctx := context.Background()
	list := func(p repository.AdminPartyListParams) ([]repository.AdminPartyRow, int) {
		t.Helper()
		if p.Page == 0 {
			p.Page, p.PageSize = 1, 25
		}
		rows, total, err := repo.ListPartyMatches(ctx, p)
		if err != nil {
			t.Fatal(err)
		}
		return rows, total
	}
	want := func(name string, p repository.AdminPartyListParams, ids ...string) {
		t.Helper()
		rows, total := list(p)
		got := partyIDs(rows)
		if total != len(ids) || len(got) != len(ids) {
			t.Fatalf("%s: total=%d got=%v, want %v", name, total, got, ids)
		}
		for i := range ids {
			if got[i] != ids[i] {
				t.Fatalf("%s: got %v, want %v", name, got, ids)
			}
		}
	}

	want("all, newest first", repository.AdminPartyListParams{}, apActive, apAbandoned, apFinished)
	want("mode", repository.AdminPartyListParams{Mode: "race"}, apFinished)
	want("visibility", repository.AdminPartyListParams{Visibility: "private"}, apAbandoned)
	want("status", repository.AdminPartyListParams{Status: "active"}, apActive)
	want("status and mode", repository.AdminPartyListParams{Status: "abandoned", Mode: "race"})
	want("player by name", repository.AdminPartyListParams{Query: "SAR"}, apActive, apAbandoned, apFinished)
	want("player by name, one match each", repository.AdminPartyListParams{Query: "reza"}, apActive, apFinished)
	want("player by id", repository.AdminPartyListParams{Query: apUserA}, apAbandoned, apFinished)
	want("match id", repository.AdminPartyListParams{Query: strings.ToLower(apFinished)}, apFinished)
	want("a wildcard is text", repository.AdminPartyListParams{Query: "%"})
	want("from", repository.AdminPartyListParams{From: time.Date(2026, 12, 11, 0, 0, 0, 0, config.IranLocation)}, apActive, apAbandoned)
	want("from and to", repository.AdminPartyListParams{
		From: time.Date(2026, 12, 11, 0, 0, 0, 0, config.IranLocation),
		To:   time.Date(2026, 12, 13, 0, 0, 0, 0, config.IranLocation),
	}, apAbandoned)
	want("nothing in the future", repository.AdminPartyListParams{From: time.Date(2027, 1, 1, 0, 0, 0, 0, config.IranLocation)})

	rows, total := list(repository.AdminPartyListParams{Page: 2, PageSize: 2})
	if total != 3 || len(rows) != 1 || rows[0].ID != apFinished {
		t.Fatalf("page 2: total=%d %v", total, partyIDs(rows))
	}
	if rows, total = list(repository.AdminPartyListParams{Page: 5, PageSize: 2}); total != 3 || len(rows) != 0 {
		t.Fatalf("past the end: total=%d %v", total, partyIDs(rows))
	}
}

func TestAdminPartyRowsRead(t *testing.T) {
	repo := seedParty(t)
	ctx := context.Background()
	rows, _, err := repo.ListPartyMatches(ctx, repository.AdminPartyListParams{Page: 1, PageSize: 25})
	if err != nil {
		t.Fatal(err)
	}
	byID := map[string]repository.AdminPartyRow{}
	for _, r := range rows {
		byID[r.ID] = r
	}

	fin := byID[apFinished]
	if fin.Status != "finished" || fin.HostName != "ali" || fin.WinnerName != "ali" || fin.WinnerID != apUserA ||
		fin.EntryFee != 20 || fin.ChainLength != 2 || fin.EndedAt == nil {
		t.Fatalf("finished: %+v", fin)
	}
	// Ranked players first by place, the unranked one last, whatever their seat.
	if len(fin.Players) != 3 || fin.Players[0].Username != "ali" || fin.Players[1].Username != "sara" || fin.Players[2].Username != "reza" {
		t.Fatalf("players order: %+v", fin.Players)
	}
	ali, reza := fin.Players[0], fin.Players[2]
	if ali.Place == nil || *ali.Place != 1 || ali.Payout != 36 || ali.FeePaid != 20 || ali.PaidAt == nil || ali.FinalCount == nil || *ali.FinalCount != 0 {
		t.Fatalf("winner: %+v", ali)
	}
	if reza.Place != nil || reza.OutReason != "left" || reza.FinalCount == nil || *reza.FinalCount != 7 {
		t.Fatalf("a race leaver has no place: %+v", reza)
	}

	ab := byID[apAbandoned]
	if ab.Status != "abandoned" || ab.WinnerID != "" || ab.WinnerName != "" || ab.ChainLength != 0 {
		t.Fatalf("abandoned: %+v", ab)
	}
	for _, p := range ab.Players {
		if p.Place != nil || p.Payout != p.FeePaid {
			t.Fatalf("abandoned players get the fee back and no place: %+v", p)
		}
	}

	act := byID[apActive]
	if act.Status != "active" || act.EndedAt != nil || act.Players[0].PaidAt != nil || act.Players[0].Payout != 0 {
		t.Fatalf("active: %+v", act)
	}

	// The join code of a room is never read, private or not.
	if dump := fmt.Sprintf("%+v", rows); strings.Contains(dump, apPrivateCode) || strings.Contains(dump, "AAAAAA") {
		t.Fatalf("a room code was read: %s", dump)
	}
}

func TestAdminPartyDetail(t *testing.T) {
	repo := seedParty(t)
	ctx := context.Background()

	d, err := repo.PartyMatchDetail(ctx, apFinished)
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(string(d.Settings), `"target": 20`) && !strings.Contains(string(d.Settings), `"target":20`) {
		t.Fatalf("settings: %s", d.Settings)
	}
	if !strings.Contains(string(d.Chain), "کتاب") || len(d.Players) != 3 || d.ChainLength != 2 {
		t.Fatalf("chain: %s players=%d", d.Chain, len(d.Players))
	}

	// A match that never produced a chain still has one: an empty array.
	d, err = repo.PartyMatchDetail(ctx, apAbandoned)
	if err != nil || strings.TrimSpace(string(d.Chain)) != "[]" {
		t.Fatalf("abandoned detail: %v %s", err, d.Chain)
	}
	if dump := fmt.Sprintf("%+v", d); strings.Contains(dump, apPrivateCode) {
		t.Fatalf("the private room's code was read: %s", dump)
	}

	_, err = repo.PartyMatchDetail(ctx, "bbbb0000-0000-4000-8000-0000000000ff")
	if !errors.Is(err, repository.ErrAdminPartyNotFound) {
		t.Fatalf("unknown id: %v", err)
	}
}
