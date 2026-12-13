#!/usr/bin/env bash
# Fills the newest not-yet-drawn tournament with dummy players and makes the
# server draw it now, so a big bracket can be looked at. LOCAL database only.
#
#   bash scripts/seed/tournament_fill.sh --me <your_username>
#   bash scripts/seed/tournament_fill.sh --me <your_username> --played 4
#
#   --me NAME      your username in the app: you get a seat, so the bracket
#                  opens on your position (without it you only watch)
#   --start-in N   minutes until round 1 (default 10)
#   --played K     pretend K rounds are already over, to see winners
#                  (8 = a finished 256 bracket with a champion)
#
# Database: the `postgres` service of backend/docker-compose.yml, or set
# DATABASE_URL (localhost only) to use psql directly.
set -euo pipefail

ME="" START_IN=10 PLAYED=0
while [ $# -gt 0 ]; do
  case "$1" in
    --me) ME="${2:?--me needs a username}"; shift 2 ;;
    --start-in) START_IN="${2:?--start-in needs minutes}"; shift 2 ;;
    --played) PLAYED="${2:?--played needs a number of rounds}"; shift 2 ;;
    *) sed -n '2,17p' "$0"; exit 1 ;;
  esac
done

PSQL_ARGS=(-X -q -v ON_ERROR_STOP=1 -v "me=$ME" -v "start_in=$START_IN" -v "played=$PLAYED")

run_psql() {
  if [ -n "${DATABASE_URL:-}" ]; then
    case "$DATABASE_URL" in
      *@localhost[:/]* | *@127.0.0.1[:/]*) psql "$DATABASE_URL" "${PSQL_ARGS[@]}" ;;
      *) echo "Refusing: DATABASE_URL is not on localhost." >&2; exit 1 ;;
    esac
  else
    cd "$(dirname "$0")/../../backend"
    docker compose exec -T postgres psql -U wordchain -d wordchain "${PSQL_ARGS[@]}"
  fi
}

run_psql <<'SQL'
-- The DO block below cannot read psql variables; \gset keeps this quiet.
SELECT set_config('seed.me', :'me', false) AS a,
       set_config('seed.start_in', :'start_in', false) AS b,
       set_config('seed.played', :'played', false) AS c \gset

DO $$
DECLARE
  me_name  TEXT := current_setting('seed.me');
  start_in INT  := current_setting('seed.start_in')::int;
  played   INT  := current_setting('seed.played')::int;
  e        tournament_editions%ROWTYPE;
  me_id    UUID;
  my_seat  INT;
  seated   INT;
BEGIN
  SELECT * INTO e FROM tournament_editions
   WHERE state = 'scheduled' ORDER BY created_at DESC LIMIT 1 FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'No tournament is waiting for its draw. One that was not full at its draw time is cancelled: create a new one in the admin panel.';
  END IF;
  IF played < 0 OR (1 << played) > e.capacity THEN
    RAISE EXCEPTION '--played is too big for a % player tournament', e.capacity;
  END IF;

  -- Phone-less accounts bot_001 … ; kept and reused by later runs.
  INSERT INTO users (username, referral_code, signed_up_at)
  SELECT 'bot_' || lpad(i::text, 3, '0'), 'B0' || lpad(i::text, 4, '0'), now()
    FROM generate_series(1, e.capacity) i
  ON CONFLICT DO NOTHING;

  IF me_name <> '' THEN
    SELECT id INTO me_id FROM users WHERE username = me_name;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'No user named "%" in this database', me_name;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM tournament_entries
                    WHERE edition_id = e.id AND user_id = me_id AND seat IS NOT NULL) THEN
      DELETE FROM tournament_entries WHERE edition_id = e.id AND user_id = me_id;
      SELECT min(s) INTO my_seat FROM generate_series(1, e.capacity) s
       WHERE NOT EXISTS (SELECT 1 FROM tournament_entries t WHERE t.edition_id = e.id AND t.seat = s);
      IF my_seat IS NULL THEN  -- already full: take a bot's seat
        DELETE FROM tournament_entries
         WHERE edition_id = e.id AND seat = (
           SELECT min(t.seat) FROM tournament_entries t JOIN users u ON u.id = t.user_id
            WHERE t.edition_id = e.id AND u.phone IS NULL AND u.username ~ '^bot_[0-9]{3}$')
        RETURNING seat INTO my_seat;
      END IF;
      IF my_seat IS NULL THEN
        RAISE EXCEPTION 'The tournament is full of real players';
      END IF;
      INSERT INTO tournament_entries (edition_id, user_id, seat) VALUES (e.id, me_id, my_seat);
    END IF;
  END IF;

  WITH free_seats AS (
    SELECT s, row_number() OVER (ORDER BY s) AS rn
      FROM generate_series(1, e.capacity) s
     WHERE NOT EXISTS (SELECT 1 FROM tournament_entries t WHERE t.edition_id = e.id AND t.seat = s)
  ), bots AS (
    SELECT u.id, row_number() OVER (ORDER BY u.username) AS rn
      FROM users u
     WHERE u.phone IS NULL AND u.username ~ '^bot_[0-9]{3}$'
       AND NOT EXISTS (SELECT 1 FROM tournament_entries t WHERE t.edition_id = e.id AND t.user_id = u.id)
  )
  INSERT INTO tournament_entries (edition_id, user_id, seat)
  SELECT e.id, b.id, f.s FROM free_seats f JOIN bots b USING (rn);

  SELECT count(*) INTO seated FROM tournament_entries WHERE edition_id = e.id AND seat IS NOT NULL;
  IF seated < e.capacity THEN
    RAISE EXCEPTION 'Only % of % seats could be filled', seated, e.capacity;
  END IF;

  -- The server draws once starts_at - draw_minutes_before has passed. With
  -- --played, starts_at goes far enough back that K rounds are past their
  -- no-show deadline; the server then decides one round every 5 seconds.
  UPDATE tournament_editions SET
    registration_opens_at = NULL,
    draw_minutes_before   = start_in,
    starts_at = CASE WHEN played = 0 THEN now() + make_interval(mins => start_in)
                     ELSE now() - make_interval(mins => (played - 1) * round_minutes + no_show_minutes, secs => 5) END,
    updated_at = now()
  WHERE id = e.id;

  RAISE NOTICE 'Filled "%" (% players). The server draws it within 5 seconds%.', e.title, e.capacity,
    CASE WHEN played > 0 THEN format(', then plays %s round(s), 5 seconds each', played) ELSE '' END;
END
$$;
SQL
