-- Phase 31: group rooms «اتاق» (ROOMS_PLAN.md § 2.1). Additive only: no
-- existing table changes. Waiting rooms live in memory; a match row is written
-- when a game starts (with the fees taken) and completed when it ends.

CREATE TABLE party_matches (
    id         UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    mode       VARCHAR(12) NOT NULL CHECK (mode IN ('race', 'elimination')),
    visibility VARCHAR(8)  NOT NULL CHECK (visibility IN ('public', 'private')),
    code       CHAR(6)     NOT NULL,
    host_id    UUID        NOT NULL REFERENCES users(id),
    settings   JSONB       NOT NULL,
    entry_fee  INTEGER     NOT NULL CHECK (entry_fee >= 0),
    -- abandoned = still active when the server started again; fees refunded.
    status     VARCHAR(12) NOT NULL DEFAULT 'active'
               CHECK (status IN ('active', 'finished', 'abandoned')),
    winner_id  UUID        REFERENCES users(id),
    chain      JSONB       NOT NULL DEFAULT '[]',
    started_at TIMESTAMPTZ NOT NULL,
    ended_at   TIMESTAMPTZ
);
CREATE INDEX party_matches_active_idx ON party_matches (status) WHERE status = 'active';
CREATE INDEX party_matches_started_idx ON party_matches (started_at DESC);

CREATE TABLE party_match_players (
    match_id    UUID     NOT NULL REFERENCES party_matches(id) ON DELETE CASCADE,
    user_id     UUID     NOT NULL REFERENCES users(id),
    seat        SMALLINT NOT NULL,
    place       SMALLINT,          -- NULL until the end, and for who is unranked
    final_count INTEGER,           -- race only
    out_reason  VARCHAR(12),       -- timeout | left | afk
    fee_paid    INTEGER  NOT NULL CHECK (fee_paid >= 0),
    -- Coins given back: the prize, or the fee of an abandoned match.
    payout      INTEGER  NOT NULL DEFAULT 0 CHECK (payout >= 0),
    paid_at     TIMESTAMPTZ,       -- set once; the guard against paying twice
    PRIMARY KEY (match_id, user_id)
);
CREATE INDEX party_match_players_user_idx ON party_match_players (user_id);
