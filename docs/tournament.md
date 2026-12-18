# Tournament — «تورنمنت» (Phase 30)

Single-elimination night for **4 to 256 players** (a power of two): register, a draw, one round per
`round_minutes`, 1v1 duels, free entry, prizes for a verified phone. It was called «لیگ» / *League*
until 2026-12-12 (a league is something else): code, API, tables and copy all say *tournament* now;
only migrations 025–027 still carry the old name, and 028 renames the tables.

Design source: the Claude Design artifact "Persian Word Chain Game"
(`claude.ai/artifact/83Qwp95jeqhvd1U2CrWRHB`, `ZKnockoutReg.dc.html` and `ZKnockout.dc.html`, drawn
for 16 players: pages 21a–21e details, 21g–21k bracket). The **Tournament tab has no canvas design**
(derived from the token system), and neither do the bigger draws.

## Rules
- Capacity 4 · 8 · 16 · 32 · 64 · 128 · 256, chosen per edition in the panel (default 16).
- The draw happens `draw_minutes_before` the first round. **Unless every seat is taken the edition is
  cancelled** (no byes). With a large capacity this matters: pick a size you expect to fill.
- Waiting list once full; a freed seat goes to the longest waiter.
- Round k opens `k × round_minutes` after the start. 256 players = 8 rounds (4 h at 30 min).
- No-show after `no_show_minutes`, window end (higher score, tie: lower number), walkovers: as before.
- A loss in a duel is final: no continue offer.
- Prizes: champion, finalist, both semi-finalists (the same four at every size). The champion's data
  package is sent by hand. The champion's button on the bracket page credits the coins only
  («دریافت N سکه»), so after it the app just says the main prize is coming (`tournamentMainPrizeSoon`,
  worded without naming the prize, which may change).
- Round names come from the number of players left: «دور ۲۵۶ نفره» … «یک‌هشتم نهایی»,
  «یک‌چهارم نهایی», «نیمه‌نهایی», «فینال» (`tournamentRoundName` in Go, `tournamentRoundShort/Long`
  in Dart, `roundLabel` in the panel; keep them in step).

## Badges on the profile
- A badge is a `tournament_prizes` row with `badge = true`: always the champion, the semi-finalists
  when the edition's `prize_semi_badge` is on, **never the finalist**. It is held from the moment the
  final is decided, claimed or not.
- `GET /api/v1/profile/badges` (auth) → `{badges: [{edition_id, title, tier, earned_at}]}`, newest
  first.
- App: `ProfileBadgesRow` (`features/profile/view/widgets/profile_badges_row.dart`) under the name at
  the top of ZProfile — one medal per tier with «×N», a tap lists the tournaments. Nothing is drawn
  without a badge, for guests, or against a server without the route. Only your own profile shows
  them.

## API (`/api/v1`)
- Public (guests too; an expired Bearer token answers `401`, not guest):
  `GET /tournaments` → `{active[], completed[] (latest 20)}`, each
  `{edition, status, seated, my_seat?, on_waiting_list, live_round?, drawn, champion?}` ·
  `GET /tournaments/:id` · `GET /tournaments/:id/bracket` (`data: null` when there is none).
- Auth: `POST|DELETE /tournaments/:id/register` · `POST|DELETE …/waiting` · `PUT …/reminder` ·
  `POST …/match/join` · `POST …/prize/claim`.
- `edition.rounds[]` and `bracket.rounds[]` carry `size` (players in the round); `live_round` is a size.
  Status: `open|registered|full|closed|finished|needs_verification` (the last only on the detail page).
- A malformed, unknown, cancelled or not-yet-published id is `404 tournament_not_found` for actions
  and `data: null` for the two reads.
- Admin: `GET|POST /admin/tournaments`, `GET|PUT /admin/tournaments/:id`, `POST …/:id/cancel`,
  `POST …/:id/prizes/:userId/paid`, `POST …/:id/players/:userId/remove`. `PUT` may change the capacity
  before the draw: shrinking below the number of seated players is `409 capacity_too_small`, otherwise
  seats above the new capacity are renumbered 1..n in the same order (since 2026-12-18); growing moves
  the waiting list into the new seats.
- **Removing a player** (2026-12-18, operator and up, reason required, before the draw only, else
  `409 tournament_not_editable`; not entered → `404 player_not_in_tournament`): takes a seat holder or
  a waiter out. A freed seat goes to the longest waiter, who is told; the removed player gets no push
  and may register again (ban the account to stop that). Open apps reload (`tournament_changed`
  `updated`); no app release is needed, the app reads capacity, rounds and seats from the server.
- User socket: `tournament_changed` (`draw|round|result|seat|cancelled` to participants;
  `created|updated|cancelled` broadcast to everyone connected). `created` is sent once per edition, at
  creation or, for a later `registration_opens_at`, when the ticker sees it open.
- WS duel: `game_start.state.tournament_remaining_ms`; `match_cancelled` reason `tournament_walkover`.

## App (`client/lib/features/tournament/`)
- **Tab** (`/tournaments`, fifth bottom-nav tab, `MainTab.tournament = 2`):
  `view/tournaments_screen.dart` + `widgets/tournament_list_cards.dart`. Active and finished
  tournaments with prizes, champion and bracket links. A guest gets an invitation card with the next
  champion's prize; `ensureAccount` only when they act.
- `cubit/tournaments_cubit.dart` is the one app-wide list (DI): tab, Home button
  (`HomeTournamentModule.pick`) and the **red dot**. The dot shows while an *active* tournament's id is
  not in the `tournaments_seen` preference; showing the tab, or opening a tournament's page, marks it
  seen. Reloads: app start, resume, tab tap, Home, after register/cancel, and the socket. Guests have
  no socket, so for them a new tournament appears at the next of the others.
- **Details** (`/tournaments/:id`, `TournamentRegistrationScreen`): everything follows the edition.
  A disc per seat up to 32 players, a fill bar above that; schedule cards wrap in rows of four; a
  finished tournament shows its champion.
- **Bracket** (`/tournaments/:id/bracket`, `widgets/tournament_bracket_tree.dart`):
  `TournamentBracketLayout` places any power-of-two draw (the 16-player numbers are the canvas').
  `TournamentBracketViewport` is an `InteractiveViewer`: pans both ways, pinch-zooms, round names stay
  on top. It opens on the player's furthest slot (highlighted, `tournament-my-position`), moving
  sideways only if that column would be off screen; a small draw that nearly fits (≥ 75 %) is shrunk
  to fit instead. Above 32 players only the player's own live dot blinks.
- A duel opens `/game` with `GameRouteArgs(tournamentId:)`; its result screen leads to that bracket.

## Admin panel
`/admin/tournament` and `/admin/tournament/:id` (`admin/src/pages/Tournament*.tsx`,
`pages/tournament/parts.tsx`, `lib/tournament.ts`). Jalali date inputs on the Iran wall clock; the
form has a capacity picker and previews every round's time; the player and waiting lists have a «حذف»
button per row until the draw. Audit actions `tournament.create|update|cancel|remove_player|data_paid`
(older rows say `league.*`).

## Tests
- Go: `service/tournament_test.go` (real Postgres; `TestTournamentAnySize` runs 4, 8, 64 and 256,
  capacity change, broadcast), `ws/tournament_test.go`, `handler/tournament_auth_test.go`.
- Flutter: `test/features/tournament/` (`tournament_tab_test.dart`: dot, guest tab, details at 4–256,
  opening position and panning, nav), plus `test/features/home/home_tournament_test.dart`.
  The goldens here and on Home were **not regenerated** after the 2026-12-12 changes (they already
  failed on the development machine); run `--update-goldens` where goldens pass.
- Local test night: `scripts/seed/tournament.py create --start-in 3 --round-minutes 5
  --no-show-minutes 1 --draw-minutes-before 1 --capacity 16`, then `seed` and `bots`.

- **Looking at a big bracket (local DB only):**
  `bash scripts/seed/tournament_fill.sh --me <username> [--played K] [--start-in N]` fills the newest
  undrawn edition with `bot_NNN` accounts by SQL and moves its draw to now (seconds, any size;
  `--played 8` finishes a 256 draw). Bots never join a duel, so the lower seat number wins: with
  `--me` on a fresh edition you have seat 1 and win every walkover. Use `tournament.py` instead when
  the real register/duel paths are what you are testing.

## Not done / not verified
- **Not verified on a device** (touch panning and zoom feel, performance of a 256 bracket on a low-end
  phone, the dot) and **not deployed to prod**.
- **Old apps:** the `/league` endpoints are gone, so a build from before this change cannot open the
  feature (its button does nothing useful). If such a build was released, register the next release
  as mandatory.
- No byes for a draw that is not full; no push when a tournament is announced (only the dot).
- Live spectating is still not built (the button toasts). Canvas 21m (legend sheet) is not built.
