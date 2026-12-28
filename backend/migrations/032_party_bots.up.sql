-- Bots in group rooms (ROOMS_PLAN.md § 1.8). A bot has no account, so it is not
-- in party_match_players: the match lists its bots itself, as
-- [{id, name, level, seat, place, final_count, out_reason}]. The word chain names
-- them by the same id ("bot:1"). winner_id stays NULL when a bot won.
ALTER TABLE party_matches ADD COLUMN bots JSONB NOT NULL DEFAULT '[]';
