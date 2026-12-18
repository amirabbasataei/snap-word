package service

import (
	"context"
	"fmt"

	"github.com/redis/go-redis/v9"
)

// partyRoomsKey is the hash of the waiting group rooms (room id → JSON).
const partyRoomsKey = "party:rooms:waiting"

// PartyRoomStore keeps the waiting rooms in Redis, so that a restart of the
// server does not end them. It is party.RoomStore; a closed room is deleted.
type PartyRoomStore struct{ rdb *redis.Client }

func NewPartyRoomStore(rdb *redis.Client) *PartyRoomStore { return &PartyRoomStore{rdb: rdb} }

// SaveRoom writes one room, replacing what was there.
func (s *PartyRoomStore) SaveRoom(ctx context.Context, roomID string, data []byte) error {
	if err := s.rdb.HSet(ctx, partyRoomsKey, roomID, data).Err(); err != nil {
		return fmt.Errorf("PartyRoomStore.SaveRoom: %w", err)
	}
	return nil
}

// DeleteRoom forgets one room.
func (s *PartyRoomStore) DeleteRoom(ctx context.Context, roomID string) error {
	if err := s.rdb.HDel(ctx, partyRoomsKey, roomID).Err(); err != nil {
		return fmt.Errorf("PartyRoomStore.DeleteRoom: %w", err)
	}
	return nil
}

// LoadRooms returns every stored room by id.
func (s *PartyRoomStore) LoadRooms(ctx context.Context) (map[string][]byte, error) {
	all, err := s.rdb.HGetAll(ctx, partyRoomsKey).Result()
	if err != nil {
		return nil, fmt.Errorf("PartyRoomStore.LoadRooms: %w", err)
	}
	out := make(map[string][]byte, len(all))
	for id, data := range all {
		out[id] = []byte(data)
	}
	return out, nil
}
