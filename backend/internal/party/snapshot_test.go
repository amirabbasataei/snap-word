package party

// The admin panel's read of the rooms, taken while real sockets play.

import (
	"context"
	"fmt"
	"strings"
	"sync"
	"testing"
)

func TestPartySnapshotOfAnEmptyHub(t *testing.T) {
	l := newLive(t)
	s := l.hub.Snapshot()
	if s.Rooms != 0 || s.Players != 0 || s.List == nil || len(s.List) != 0 {
		t.Fatalf("empty hub: %+v", s)
	}
}

func TestPartySnapshotWhileAGameRuns(t *testing.T) {
	l := newLive(t)
	ctx := context.Background()

	// A private room beside the game: counted, but nothing in it can be used to
	// get in.
	priv := DefaultSettings()
	priv.Seats = 3
	hidden, err := l.hub.Create(ctx, "z", priv, VisibilityPrivate)
	if err != nil {
		t.Fatal(err)
	}

	l.begin(4)

	check := func(s HubSnapshot, alive int, round int) {
		t.Helper()
		if s.Rooms != 2 || s.Active != 1 || s.Waiting != 1 || s.Finished != 0 {
			t.Fatalf("counts: %+v", s)
		}
		// 4 in the game (or `alive` of them) and the private host waiting.
		if s.Players != alive+1 {
			t.Fatalf("players = %d, want %d", s.Players, alive+1)
		}
		if len(s.List) != 2 {
			t.Fatalf("list: %+v", s.List)
		}
		game, wait := s.List[0], s.List[1] // running games come first
		if game.Status != StatusActive || game.Visibility != VisibilityPublic || game.RoomID != l.room.ID() ||
			game.Mode != ModeRace || game.Players != 4 || game.Alive != alive || (round > 0 && game.Round != round) || game.Round < 1 ||
			game.Seats != 6 || game.Fee != DefaultSettings().Fee || game.Pot != 4*game.Fee || game.HostName != "name-a" {
			t.Fatalf("running room: %+v", game)
		}
		if wait.Status != StatusWaiting || wait.Visibility != VisibilityPrivate || wait.RoomID != "" ||
			wait.Players != 1 || wait.Seats != 3 || wait.Round != 0 || wait.Pot != wait.Fee {
			t.Fatalf("private room: %+v", wait)
		}
		if dump := fmt.Sprintf("%+v", s); strings.Contains(dump, hidden.Code()) || strings.Contains(dump, hidden.ID()) {
			t.Fatalf("a private room's code or id leaked: %s", dump)
		}
	}

	check(l.hub.Snapshot(), 4, 1)
	if got := l.hub.Snapshot().Connected; got != 4 {
		t.Fatalf("connected = %d, want the four sockets of the game", got)
	}

	// Somebody reads the snapshot all the time (a panel left open) while the
	// game moves: under -race this is the proof that no field is read unlocked.
	stop := make(chan struct{})
	var readers sync.WaitGroup
	for range 4 {
		readers.Add(1)
		go func() {
			defer readers.Done()
			for {
				select {
				case <-stop:
					return
				default:
					l.hub.Snapshot()
				}
			}
		}()
	}

	l.play("a", plain, 3)
	l.turn("b")
	l.play("b", plain, 3)
	l.turn("c")
	l.send("d", `{"type":"leave"}`)
	l.gone("d")
	l.out("d", OutLeft)

	close(stop)
	readers.Wait()

	check(l.hub.Snapshot(), 3, 0) // a leaver may shorten the lap: the round is only checked to be running
	if got := l.hub.Snapshot().Connected; got != 3 {
		t.Fatalf("connected after a leaver = %d, want 3", got)
	}
}

func TestPartySnapshotDropsClosedRooms(t *testing.T) {
	l := newLive(t)
	l.table(2)
	if s := l.hub.Snapshot(); s.Rooms != 1 || s.Waiting != 1 || s.Players != 2 || s.List[0].Players != 2 {
		t.Fatalf("waiting: %+v", s)
	}
	l.send("a", `{"type":"leave"}`)
	l.gone("a")
	l.send("b", `{"type":"leave"}`)
	l.gone("b")
	l.waitFor("the room to close", func() bool { return l.hub.Snapshot().Rooms == 0 })
}
