# League — «لیگ حذفی» (Phase 30)

Friday-night single-elimination night for 16 players: register, a draw, four 30-minute rounds
(یک‌هشتم 21:00 · یک‌چهارم 21:30 · نیمه‌نهایی 22:00 · فینال 22:30), 1v1 duels, free entry, prizes
for a verified phone. Source of truth: the Claude Design artifact "Persian Word Chain Game"
(`claude.ai/artifact/83Qwp95jeqhvd1U2CrWRHB`, project files `ZKnockoutReg.dc.html` and
`ZKnockout.dc.html`; canvas pages in `Zanjir.dc.html`). **Built: pages 21a–21e (registration) and
21g–21k (bracket); there is no 21f.** Not built: 21l (knocked out, live — data and copy are
supported, no golden), 21m (legend sheet; the header's info button is drawn but inert), 21p–21s
(Home league module, keep `LeagueEdition` ready for it). The `ZLeague*` files in the same
artifact are the older weekly-league/Yalda design (pages 18) and are **not** this feature.

## Code (`client/lib/features/league/`)
- `data/league_models.dart` — pure models: `LeagueEdition` (schedule, prizes, rules numbers),
  `LeagueRegistration` (status `open|registered|full|closed|needsVerification`, seats, own seat,
  waiting count, reminder), `LeagueBracket` (16 players + 4 rounds of matches; `stage`, `live`,
  `column(k)`, `myExitRound`, `championId` are derived, so the server only sends matches).
- `data/league_repository.dart` — the interface the UI knows; throws `LeagueException` (Persian
  message). `data/mock_league_repository.dart` is a small state machine (register takes seat 12,
  cancel frees it, waiting list, reminder, claim) with `failNext`, `noLeague`, a fixed schedule
  option and an injectable clock. Registered in `injection.dart` — swap that line for the backend.
- `cubit/` — `LeagueRegistrationCubit`, `LeagueBracketCubit` (load / silent reload, actions
  return `LeagueActionOk|Failed`, screens toast failures).
- `view/` — `LeagueRegistrationScreen` (`/league/register`) and `LeagueBracketScreen`
  (`/league/bracket`); each has a pure `…View` driven only by state (what the goldens render).
  Widgets in `view/widgets/` (`league_parts` shared chunky pieces, `league_copy` all Persian copy
  and formatters, `league_icons` the canvas SVGs, `league_bracket_tree` the 334×454 tree).
- New tokens in `ZScene`: `onTealSm`, `muted`, `mutedInk` (canvas `--onTealSm/--muted/--mutedInk`).
  `ZRibbonTitle` got an optional `horizontalPadding` (league plate is 22).

## Flows as designed
Home (later) → registration; registered → «جدول لیگ» → bracket; closed → «تماشای جدول زنده» →
bracket; unverified → «تأیید شماره‌ی موبایل» → `/login?return=/league/register`; a guest tapping
register gets `ensureAccount` first. Bracket «شروع بازی» → `joinMyMatch()` → `/game` with the room.

## Decisions / gaps
- Copy is the canvas' verbatim, which is a little more formal than the app's spoken voice in a few
  strings («باخته‌ای», «داده می‌شود», «می‌رود»): run `/persian-copy-review` on `league_copy.dart` and
  `league_registration_info.dart` when the voice should win.
- States the canvas does not draw, kept minimal: joining the waiting list only toasts and bumps the
  count; a claimed prize shows the muted bar button «جایزه‌ات رو گرفتی»; a spectator (not in the
  draw) sees the tree without strip/button; «تماشای زنده» / «یادآوری …» for a player who is out
  toast «تماشای زنده هنوز آماده نیست» (no spectating yet); the mock's `joinMyMatch` fails on purpose.
- Round times and counts come from the edition; countdowns tick locally every second
  (`LeagueTicker`), nothing polls. Live updates of the bracket should arrive as a user-socket event
  (add it to § User event socket when the backend exists).
- Line heights: CSS `normal` is 1.5625 em for Vazirmatn in Chrome; Flutter rounds line boxes to whole
  dp, so some cards are ≤ 1.5 dp off the canvas.

## Result screen of a duel (2026-11-15, found on two emulators)
The bracket opens the game with `GameRouteArgs(league: true)`; `ZOverScreen(league: true)` swaps the
1v1 «حریف جدید» (it led to the matchmaking lobby) for «جدول لیگ» (`go('/league/bracket')`, so the
bracket reloads). Known, not league-specific: the 1v1 result's «مقابل حریف» / «ح» avatar never shows
the opponent's name.

## Round start (2026-11-15, found on two emulators)
The bracket's «شروع بازی» stayed muted after the countdown hit 0: the server only sent `league_changed`
(`reason: round`) for the *first* round (state drawn → running), and the page reloads only on that event.
Now `LeagueService.enforce` announces **every** round start once (`markOpened`, in memory), and
`LeagueBracketCubit` also wakes itself at the next round's start (+1 s, then every 3 s while the server
still says «upcoming») and reloads silently, so the button turns on even if the event was missed.
The shortest round is `leagueMinRoundMinutes` = 5 (same as migration 025's CHECK). It was lowered to 2 for a
two-emulator test night and put back the same day. A fast test night: `scripts/seed/league.py create
--start-in 3 --round-minutes 5 --no-show-minutes 1 --draw-minutes-before 1`.

## No continue in a duel (2026-11-15)

A loss in a league duel is final: no «ادامه با ویدیو / ۲۵ سکه» offer for the loser and no «حریف داره تصمیم می‌گیره…» overlay for the winner. Server: `ws.Room.handleLoss` resolves the game at once when `r.league != nil` (like a spent continue). Client: `GameStarted.league` → `GameBloc._league` keeps `canContinue` false and skips the opponent overlay. Tests: `ws/league_test.go` `TestLeagueLossHasNoContinueWindow`; not verified on a device.

## Round window + countdown (2026-11-15)

A duel lasts until its round's window closes (`RoundStart + round_minutes`, 5 min minimum, default 30): `LeagueService.enforce` then gives the game to the higher score (tie: lower seat, `tieBreak`) and `SettleLeagueRoom` ends the room with a normal `game_over`. That rule already existed; the ticker runs every 5 s, so the result can come up to 5 s after the clock hits 0. New: `game_start.state.league_remaining_ms` (also on a reconnect; absent outside the league) = time left of the window, so there is no clock skew (`OpenLeagueRoom(..., endsAt, ...)`, `leagueRoom.endsAt`). Client: `GameBloc.leagueEndsAt` (now + remaining at `game_start`) feeds `_LeagueClockChip` in ZVersus (`below:` slot of the header, where the «ورودی N سکه» chip sits in a normal 1v1; a league duel is free so it shows no fee): «زمان لیگ ۴:۲۰», coral for the last minute. The word input stays (the players still type). Test: `ws/league_test.go` `TestLeagueGameStartCarriesRemainingTime`; **not verified on a device, backend rebuilt locally only, not deployed**.

## Tests
`test/features/league/`: `league_registration_golden_test.dart` and `league_bracket_golden_test.dart`
(one golden per artboard, 396×812 @2×, file names start with the page id: `21aL_…`, `21aD_…`),
`league_data_test.dart` (models, mock, cubits), `league_views_test.dart` (states, taps, copy).
Each golden was compared against a headless-Chrome render of the same artboard and fixed until the
difference was only text anti-aliasing. Run `flutter test --update-goldens test/features/league`
only when the design changes.

## Expired token hid «شروع بازی» (2026-11-15)

`GET /league` and `GET /league/bracket` are public, so a request with an expired access token (15 min TTL) used to be
read as a guest: `my_id` came back empty, the page took the spectator layout (no strip, no button) and the app never
refreshed its token, because `DioClient` only refreshes on a **401**. `LeagueHandler.optionalUID` now answers
`401 invalid_token` for a Bearer token that is sent but invalid/expired (no header = guest, as before), so the
interceptor refreshes and retries. Test: `handler/league_auth_test.go`. Not verified on a device.

## Admin panel (2026-11-15)

Panel pages `/admin/league` (editions list + «لیگ جدید») and `/admin/league/:id` (nav «لیگ حذفی», group «عملیات زنده»); code in `admin/src/pages/League*.tsx`, `pages/league/parts.tsx` (labels + the create/edit dialog, `checkDraft` mirrors the server's validation), `lib/league.ts`. All times are typed as **Jalali** date + 24 h time (`components/ui/JalaliDateTimeInput.tsx`, two text fields, Persian digits accepted; not the browser's `datetime-local`, which follows the OS calendar) and shown on the **Iran wall clock** (`iranLocalToIso` / `isoToIranLocal`, fixed UTC+3:30); the dialog previews the night's clock (draw + the four round starts).
- **API (admin):** `GET /admin/league/editions` · `GET /admin/league/editions/:id` (new: `{edition, players (seat order, phone, status alive|out|champion once drawn), waiting, rounds (matches with names, scores, result, room_id), prizes}`) · `POST` create · `PUT :id` (only while `scheduled`; `409 league_not_editable`) · `POST :id/cancel` (scheduled/drawn/running) · `POST :id/prizes/:userId/paid` (new, role ≥ operator; marks the data package sent). A malformed id answers `404`. Every mutation needs a `reason` and writes an audit entry (`league.create|update|cancel|data_paid`).
- **Champion's prize = an internet data package in GB (default 30; `prize_champion_data_gb` on the edition, `data_gb` on the prize; it replaced the 100 000-Toman phone top-up, migration **027**, which also turns any old Toman amount into 30)**, sent by hand: the detail page shows the champion's phone and a «ثبت ارسال بسته» button; migration 026/027 give `league_prizes.data_paid_at` / `data_paid_by` (a repeat click never re-stamps; audit `league.data_paid`). `champion_data_pending` on the list = a package is set and not yet marked sent; the list flags it in orange. The app shows «بستهٔ اینترنت ۳۰ گیگی + ۱٬۰۰۰ سکه» (`leaguePrizeLabel`, `LeaguePrize.dataGb`; league goldens that show the prize line were regenerated).
- A running/drawn edition's detail page refetches every 15 s. The «مسابقه» link of a duel goes to `/matches/<room_id>` and is shown only for `played` duels.
- Tests: `service/league_test.go` `TestLeagueAdminDetailAndDataPaid` (real Postgres), `admin/src/pages/League.test.tsx`. Verified against the local Docker backend through the admin API (create → get → bad id → cancel); **the panel pages were not opened in a browser**, and nothing is deployed to prod (`bash scripts/deploy_backend.sh`; it applies migrations 026–027).
