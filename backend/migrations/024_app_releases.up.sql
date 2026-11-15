-- App versions the admin panel announces to players (Phase 29). One row per
-- store release, keyed by the Android build number (the +N of pubspec's
-- version). A client below the newest `mandatory` row is forced to update;
-- below the newest row at all it is only told that an update exists. The
-- changelog is what the app shows once the player has updated.
CREATE TABLE app_releases (
    build_number INTEGER     PRIMARY KEY CHECK (build_number > 0),
    version_name TEXT        NOT NULL,
    changelog    TEXT        NOT NULL DEFAULT '',
    mandatory    BOOLEAN     NOT NULL DEFAULT false,
    store_url    TEXT        NOT NULL DEFAULT '',
    created_by   TEXT        NOT NULL DEFAULT '',
    created_at   TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at   TIMESTAMPTZ NOT NULL DEFAULT now()
);
