UPDATE inbox_rewards SET kind = 'league_prize' WHERE kind = 'tournament_prize';

-- Only 16-player editions fit the old schema.
DELETE FROM tournament_editions WHERE capacity <> 16;

ALTER TABLE tournament_matches DROP CONSTRAINT tournament_matches_idx_check;
ALTER TABLE tournament_matches ADD CONSTRAINT tournament_matches_idx_check CHECK (idx BETWEEN 0 AND 7);
ALTER TABLE tournament_matches DROP CONSTRAINT tournament_matches_round_check;
ALTER TABLE tournament_matches ADD CONSTRAINT tournament_matches_round_check CHECK (round BETWEEN 0 AND 3);
ALTER TABLE tournament_entries DROP CONSTRAINT tournament_entries_seat_check;
ALTER TABLE tournament_entries ADD CONSTRAINT tournament_entries_seat_check CHECK (seat BETWEEN 1 AND 16);
ALTER TABLE tournament_editions DROP CONSTRAINT tournament_editions_capacity_check;
ALTER TABLE tournament_editions ADD CONSTRAINT tournament_editions_capacity_check CHECK (capacity = 16);

ALTER INDEX tournament_entries_waiting_idx RENAME TO league_entries_waiting_idx;
ALTER INDEX tournament_entries_seat_idx    RENAME TO league_entries_seat_idx;
ALTER INDEX tournament_editions_state_idx  RENAME TO league_editions_state_idx;

DO $$
DECLARE r RECORD;
BEGIN
    FOR r IN
        SELECT c.conname, t.relname FROM pg_constraint c JOIN pg_class t ON t.oid = c.conrelid
        WHERE t.relname LIKE 'tournament\_%' AND c.conname LIKE 'tournament\_%'
    LOOP
        EXECUTE format('ALTER TABLE %I RENAME CONSTRAINT %I TO %I',
                       r.relname, r.conname, replace(r.conname, 'tournament_', 'league_'));
    END LOOP;
END $$;

ALTER TABLE tournament_editions RENAME TO league_editions;
ALTER TABLE tournament_entries  RENAME TO league_entries;
ALTER TABLE tournament_matches  RENAME TO league_matches;
ALTER TABLE tournament_prizes   RENAME TO league_prizes;
