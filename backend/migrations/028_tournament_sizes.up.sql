-- «League» is now «Tournament» (a league is a different thing), and an edition
-- may hold 4 to 256 players instead of exactly 16 (docs/tournament.md).

ALTER TABLE league_editions RENAME TO tournament_editions;
ALTER TABLE league_entries  RENAME TO tournament_entries;
ALTER TABLE league_matches  RENAME TO tournament_matches;
ALTER TABLE league_prizes   RENAME TO tournament_prizes;

-- Constraints (and the indexes behind primary/unique keys) keep their old names
-- through a table rename.
DO $$
DECLARE r RECORD;
BEGIN
    FOR r IN
        SELECT c.conname, t.relname FROM pg_constraint c JOIN pg_class t ON t.oid = c.conrelid
        WHERE t.relname LIKE 'tournament\_%' AND c.conname LIKE 'league\_%'
    LOOP
        EXECUTE format('ALTER TABLE %I RENAME CONSTRAINT %I TO %I',
                       r.relname, r.conname, replace(r.conname, 'league_', 'tournament_'));
    END LOOP;
END $$;

ALTER INDEX league_editions_state_idx  RENAME TO tournament_editions_state_idx;
ALTER INDEX league_entries_seat_idx    RENAME TO tournament_entries_seat_idx;
ALTER INDEX league_entries_waiting_idx RENAME TO tournament_entries_waiting_idx;

-- A single-elimination bracket needs a power of two: 4 … 256 players, which is
-- 2 … 8 rounds and at most 128 duels in the first one.
ALTER TABLE tournament_editions DROP CONSTRAINT tournament_editions_capacity_check;
ALTER TABLE tournament_editions ADD CONSTRAINT tournament_editions_capacity_check
    CHECK (capacity IN (4, 8, 16, 32, 64, 128, 256));
ALTER TABLE tournament_entries DROP CONSTRAINT tournament_entries_seat_check;
ALTER TABLE tournament_entries ADD CONSTRAINT tournament_entries_seat_check CHECK (seat BETWEEN 1 AND 256);
ALTER TABLE tournament_matches DROP CONSTRAINT tournament_matches_round_check;
ALTER TABLE tournament_matches ADD CONSTRAINT tournament_matches_round_check CHECK (round BETWEEN 0 AND 7);
ALTER TABLE tournament_matches DROP CONSTRAINT tournament_matches_idx_check;
ALTER TABLE tournament_matches ADD CONSTRAINT tournament_matches_idx_check CHECK (idx BETWEEN 0 AND 127);

-- Prizes already waiting in the reward inbox.
UPDATE inbox_rewards SET kind = 'tournament_prize' WHERE kind = 'league_prize';
