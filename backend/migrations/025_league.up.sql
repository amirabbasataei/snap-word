-- Phase 30: «لیگ حذفی» — a 16-player single-elimination night (docs/league.md).
-- An edition is created by an admin; players take seats until the draw; the draw
-- pre-creates the 15 bracket matches; results advance winners idempotently.

CREATE TABLE league_editions (
    id                      UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    title                   VARCHAR(80) NOT NULL,
    -- First round's start; round k opens k * round_minutes later.
    starts_at               TIMESTAMPTZ NOT NULL,
    -- NULL = visible (and open for seats) as soon as it exists.
    registration_opens_at   TIMESTAMPTZ,
    capacity                INTEGER NOT NULL DEFAULT 16 CHECK (capacity = 16),
    round_minutes           INTEGER NOT NULL DEFAULT 30 CHECK (round_minutes BETWEEN 5 AND 240),
    no_show_minutes         INTEGER NOT NULL DEFAULT 5 CHECK (no_show_minutes BETWEEN 1 AND 30),
    reminder_minutes_before INTEGER NOT NULL DEFAULT 10 CHECK (reminder_minutes_before >= 0),
    -- Seats close and the draw is made this long before the first round.
    draw_minutes_before     INTEGER NOT NULL DEFAULT 5 CHECK (draw_minutes_before >= 0),
    prize_champion_coins    INTEGER NOT NULL DEFAULT 1000 CHECK (prize_champion_coins >= 0),
    prize_champion_toman    INTEGER NOT NULL DEFAULT 0 CHECK (prize_champion_toman >= 0),
    prize_finalist_coins    INTEGER NOT NULL DEFAULT 500 CHECK (prize_finalist_coins >= 0),
    prize_semi_coins        INTEGER NOT NULL DEFAULT 200 CHECK (prize_semi_coins >= 0),
    prize_semi_badge        BOOLEAN NOT NULL DEFAULT TRUE,
    -- scheduled → drawn (bracket exists) → running (round 1 opened) → finished;
    -- cancelled = fewer than 16 seated at the draw, or cancelled by an admin.
    state                   VARCHAR(12) NOT NULL DEFAULT 'scheduled'
                            CHECK (state IN ('scheduled','drawn','running','finished','cancelled')),
    drawn_at                TIMESTAMPTZ,
    finished_at             TIMESTAMPTZ,
    champion_id             UUID REFERENCES users(id),
    -- Highest round (0-based) whose «round starts soon» reminder went out.
    reminded_round          INTEGER NOT NULL DEFAULT -1,
    created_by              TEXT NOT NULL DEFAULT '',
    created_at              TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at              TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX league_editions_state_idx ON league_editions (state, starts_at);

-- One row per (edition, player). A seat holder has `seat`; a waiting-list
-- player has `waiting_since` instead (never both).
CREATE TABLE league_entries (
    edition_id    UUID NOT NULL REFERENCES league_editions(id) ON DELETE CASCADE,
    user_id       UUID NOT NULL REFERENCES users(id),
    seat          INTEGER CHECK (seat BETWEEN 1 AND 16),
    waiting_since TIMESTAMPTZ,
    reminder      BOOLEAN NOT NULL DEFAULT FALSE,
    created_at    TIMESTAMPTZ NOT NULL DEFAULT now(),
    PRIMARY KEY (edition_id, user_id),
    CHECK ((seat IS NULL) <> (waiting_since IS NULL))
);
CREATE UNIQUE INDEX league_entries_seat_idx ON league_entries (edition_id, seat) WHERE seat IS NOT NULL;
CREATE INDEX league_entries_waiting_idx ON league_entries (edition_id, waiting_since) WHERE waiting_since IS NOT NULL;

-- The 15 duels, created at the draw. Round 0 holds the draw order (slot_a /
-- slot_b of match j are bracket slots 2j and 2j+1); later rounds are filled as
-- feeder matches are decided (match j of round k+1 takes the winners of
-- matches 2j and 2j+1 of round k).
CREATE TABLE league_matches (
    edition_id   UUID NOT NULL REFERENCES league_editions(id) ON DELETE CASCADE,
    round        INTEGER NOT NULL CHECK (round BETWEEN 0 AND 3),
    idx          INTEGER NOT NULL CHECK (idx BETWEEN 0 AND 7),
    slot_a       UUID REFERENCES users(id),
    slot_b       UUID REFERENCES users(id),
    -- The multiplayer room (and matches.id) of this duel, fixed at the draw.
    room_id      UUID NOT NULL DEFAULT gen_random_uuid(),
    winner_id    UUID REFERENCES users(id),
    score_a      INTEGER,
    score_b      INTEGER,
    -- played | no_show | forfeit | timeout
    result       VARCHAR(12),
    decided_at   TIMESTAMPTZ,
    PRIMARY KEY (edition_id, round, idx),
    UNIQUE (room_id),
    CHECK (winner_id IS NULL OR winner_id = slot_a OR winner_id = slot_b)
);

-- What the top four earn; created when the final is decided. `claimed_at` is
-- set by the single atomic claim (champion) or at creation when the coins went
-- to the reward inbox instead (finalist, semi-finalists).
CREATE TABLE league_prizes (
    edition_id   UUID NOT NULL REFERENCES league_editions(id) ON DELETE CASCADE,
    user_id      UUID NOT NULL REFERENCES users(id),
    tier         VARCHAR(16) NOT NULL CHECK (tier IN ('champion','finalist','semi_finalist')),
    coins        INTEGER NOT NULL,
    charge_toman INTEGER NOT NULL DEFAULT 0,
    badge        BOOLEAN NOT NULL DEFAULT FALSE,
    claimed_at   TIMESTAMPTZ,
    created_at   TIMESTAMPTZ NOT NULL DEFAULT now(),
    PRIMARY KEY (edition_id, user_id)
);
