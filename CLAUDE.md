# CLAUDE.md — WordChain Project

Read this file at the start of every session (and **REDESIGN_PLAN.md** when touching UI).

---

## 📌 Project Summary

A production-ready word-chain mobile game (Shiritori-style).
- Player enters a word starting with the last letter of the previous word
- Words must be valid (dictionary-checked), no repetition allowed
- Two orthogonal axes:
  - **Opponent**: Solo (vs self), AI (Easy/Medium/Hard), or 1v1 Real-time multiplayer
  - **Match variant**: Classic only (Time Attack was removed); Daily Challenge is **solo-only**
- In multiplayer, both players contribute to a **single shared chain**, alternating turns

---

## 📚 Detail docs (read on demand)

Long per-feature notes moved out of this file on 2026-11-10; each section below keeps the rules that matter and links to its doc in `docs/`: `daily-challenge.md` · `rating-client.md` · `local-database.md` · `database-schema.md` · `otp-sms.md` · `bazaar-billing.md` (+ `bazaar-release.md`) · `premium-perks.md` · `admin-panel.md` · `admin-notifications.md` · `product-analytics.md` · `word-suggestions.md` · `app-updates.md` · `legal-pages.md` · `push-fcm.md` · `dictionary.md` · `audio.md` · `tournament.md` · `server-runbook.md` · `web.md` · `web-deploy.md` · `eitaa.md`. Plans: REDESIGN_PLAN.md, SCORING_PLAN.md, ADMIN_PLAN.md, ANALYTICS_PLAN.md, ROOMS_PLAN.md.

---

## 📊 Phase Status

| # | Phase | Status |
|---|---|---|
| 1–16 | Flutter core/game/auth/lobby/leaderboard/friends/daily/monetization; backend foundation → push | Complete |
| 17 | Visual Redesign (زنجیر) | In progress — Stages 1–5 verified on device; Stage 6 (multiplayer game-over/overlays on tokens) needs a live multiplayer match; Stage 7 partial (shared-widget goldens + token lint done, chain-renderer goldens remaining) |
| 18–21 | Bug Fixes · Multiplayer Lives & Best-of-5 · Progression & Lobby Economy · Production Readiness | Not started |
| 22 | Premium Perks | In progress — backend + client code complete, backend verified live; **signup gift + free-text messages built 2026-11-11 (migration 021, on prod (confirmed 2026-12-28), client UI not verified on a device)**; client UI not verified on a device; Bazaar billing built, not verified (Myket not built) |
| 23 | Admin Panel (**ADMIN_PLAN.md**) | In progress — A1–A5, A6 notifications + matches page, A8 analytics done (A6/A8 client sides unverified on a device); live-rooms page and A7 (TOTP, audit viewer) not started |
| 24 | Word Suggestions & Dictionary Delta | 24a deployed to prod 2026-10-27; 24b (Flutter) built, not verified on a device |
| 25 | Scoring & Ranking (**SCORING_PLAN.md**) | S1–S6 complete (streak/ZWNJ fixes, Freeze removed, Elo «جام», rating client, AI-fallback level + `total_score` rules, Daily fairness, flat long-word bonus). Go/Flutter/panel tested; S3 verified on two emulators. **Deployed to prod 2026-11-11** (mid-week, not after a Saturday reset: ~20 users, so the unpaid legacy weekly key was accepted). S5/S6 not verified on a device. S7 not started |
| 33 | Eitaa mini app («برنامک») | On branch `eitaa` (from `web-support`), **not merged into `dev` (only with the owner's approval)**. Stage 1 (2027-01-01): sign-in on the server (`POST /auth/eitaa`, migration 033, `EITAA_APP_TOKEN`), Go tests pass incl. real Postgres, live since 2027-01-01. Stage 2 (2027-01-01): the client build (`scripts/build_eitaa.sh`, `PlatformFeatures.eitaa`, `EitaaWebApp`, `EitaaBackButton`): automatic sign-in, Eitaa's back button, no typed messages, no logout or phone, text sharing, tournaments watch-only; Flutter tests pass, run in Chrome inside a fake Eitaa page, **tried in Eitaa by the owner on 2027-01-01, fine**. Stage 3 (2027-01-01): welcome message (`service/eitaa_message.go`, prod only), `deploy_web.sh --eitaa` + nginx `/eitaa/`, privacy and terms v1.11; Go tests pass. **Server, nginx and `https://zanjirgame.ir/eitaa/` live since 2027-01-01**, checked in Chrome as a guest; real players have signed in and got the welcome message. **Signup source (2027-01-01, migration 034 `users.signup_source`, server + panel, no app release; Go incl. real Postgres and panel tests pass, on prod since 2027-01-01):** the panel shows who came from Bazaar, the web or Eitaa (dashboard card, users column + filter, user page), told from the signup request's User-Agent; older accounts worked out by the migration; privacy v1.12; docs/admin-panel.md. **Prod's database is at migration 034: until `eitaa` is merged, never deploy the server from `dev`, it would not start.** Not started: stage 4, tests in Eitaa. Rules, deploy warnings: docs/eitaa.md |
| 32 | Web build (for iPhone players) | On branch `web-support`, **not merged into `dev` (only with the owner's approval)**; **live at `https://zanjirgame.ir/app/` since 2026-12-30** (from 2026-12-29 at `amirabbasataei.ir/app/`, which now redirects there), linked from nowhere. Only the web version moved: `zanjirgame.ir` passes `/api/v1` and the legal pages to the same backend (no admin panel), the phone app's API and the panel move with a later app update. Stage 1 (2026-12-29): `client/web/`, the Drift web files, `PlatformFeatures` hides purchases and push. Stage 2 (2026-12-29): nginx + `scripts/deploy_web.sh` (until the merge, `host_sync.sh` from `dev` would remove the redirect from the old address), «آپدیت» reloads the page, the result image goes to the browser's share sheet, fallback fonts served from `web/fonts/`. Checked in desktop WebKit at iPhone size, signed-in screens with a mocked API, a guest's solo game on the live site; never opened on a real iPhone; online play untested on the web; the Android build was not run (no SDK on the dev machine). Not started: web payment, web push, «Add to Home Screen» hint. Detail: docs/web.md, docs/web-deploy.md |
| 31 | Group rooms «اتاق» (3–6 players, race-to-zero + elimination, Uno-style letter rules) | Planned 2026-12-14: **ROOMS_PLAN.md**. **P0 (design goldens on fake data, `features/party/`, `/debug/party`) approved by the owner 2026-12-14**, not run on a device; the app's navigation is unchanged. **P1 (pure rules engine, `internal/party/rules.go` + `config.Party*`) done 2026-12-14, Go tests green**; **P2 (the server: live room, migration 029, `/api/v1/rooms` + the room socket, fees and prizes, the `rooms_enabled` switch, off by default) done 2026-12-14, Go tests green incl. real Postgres**; the end-to-end game against local Docker (`PARTY_E2E_URL`) was not run; **on prod (confirmed 2026-12-28), `rooms_enabled` is on there**. **P3 (client data and state: `features/party/data/` + `cubit/`, its own `PartySocket`) done 2026-12-14**, 106 new tests pass, `flutter test` failures unchanged; **P4 (screens wired) done 2026-12-14**: «اتاق» tab, pushed /leaderboard, /rooms/:id, /party-game, invitations, Home's «اتاق گروهی»; P0 goldens match, `flutter test` failures unchanged (175, same tests); **played by the owner on three emulators 2026-12-14 (not on a physical phone): everything worked except the create-room dialog, whose «بساز» was clipped, fixed the same day (card capped at 80 % of the screen, fields scroll, party_create_sheet_dialog_test.dart)**. **P5 (admin panel) done 2026-12-15, Go tests green on the owner's Mac incl. `-race`**: the rooms switch on the Settings page (owner-only), a «اتاق‌ها» page (/admin/rooms: live rooms from party.Hub.Snapshot() + filterable list of started matches + a detail page with places, payouts and the chain), a group-rooms block on the dashboard, GET /admin/party/{live,matches,matches/:id}, no migration; panel typecheck / lint / 188 tests / build pass; not yet tried in the panel against local Docker with real rooms (docs/admin-panel.md). P6 not started. A second device on the same seat now ends the first (error replaced, Go side green on the owner's machine). **Default «هر دور کم می‌شه» is «کم نمی‌شه» since 2026-12-15** (`PartyDropMsDefault` / `partyDropDefault` 0); the create sheet hides the «کمترین وقت» (floor) row while the drop is 0. **Waiting rooms last 24 h since 2026-12-18 (server only, no app release, no migration): seats are kept while the app is closed, the other members get a push when somebody joins, invitations reach friends whose app was closed, and waiting rooms survive a restart (Redis); ROOMS_PLAN.md § 1.6; Go tests pass, on prod (confirmed 2026-12-28).** **Back from the waiting room keeps the seat since 2026-12-28 (client only, needs an app release):** the header has a back arrow (= the system back: only closes the page) and ✕ (asks, then leaves for good); `PartyRoomKeeper` (`features/party/party_room_keeper.dart`, registered in `main.dart`) holds the room socket meanwhile, toasts who joins or why the room closed, opens `/party-game` by itself when the game starts, and closes the socket while another game is on screen (the server then counts the player as away). Party tests pass, waiting-room goldens not regenerated, **not verified on a device**. **Chat since 2026-12-28 (server + client + panel; server and panel on prod (confirmed 2026-12-28), the client needs an app release):** a taunt shows in a small bubble beside its sender's name (`PartyTauntLayer`, `party_taunts.dart`; 4 s, no toast), subscribers write their own messages as in 1v1 (`send_message` on the room socket, stored in `player_messages`, also from an eliminated player who stayed), and migration 031 adds 21 preset taunts (1v1 too). Go, panel and non-golden party tests pass, table goldens not regenerated, **not verified on a device**. **Bots since 2026-12-28 (server + client + panel; server and panel on prod since 2026-12-29, the button needs an app release):** the host's «پر کردن با ربات» seats bots of one level in every free seat (`internal/party/bot.go`, `config.PartyBotLevels`, socket `add_bots` / `remove_bot`, migration 032 `party_matches.bots`); they give their seat to people, stop the automatic start, pay and win nothing (prizes go to the best placed people; one person alone with bots pays no fee), and are always shown as bots. Go (real Postgres), panel and non-golden party tests pass, **not verified on a device**; ROOMS_PLAN.md § 1.8. **Report a wrong word since 2026-12-29 (client only, needs an app release):** the result screen has a big coral «گزارش کلمهٔ غلط» above «دوباره» / «خروج» that opens the same `showFlagWordDialog` as a game with the AI, over the whole chain (hidden when no word was played); tests pass, `result_*` goldens not regenerated, **not verified on a device**. **Rule letters are 17 since 2026-12-16** (ا ب ت د ر ز س ش ع ف ق ک ل م ن و ه; each ends and starts ≥ 300 `fa.txt` words), shown as a sideways-scrolling line that opens on the selected one (Go and Flutter tests not run, create-sheet goldens not regenerated, on prod (confirmed 2026-12-28)). As built: ROOMS_PLAN.md § 2.1 and § 6. Separate `internal/party` package; the 1v1 `ws.Room` must stay untouched; optional update behind the `rooms_enabled` switch. «اتاق» replaced «جدول» in the bottom bar and Home's tournament button became a «جدول» button. The approved look is ROOMS_PLAN.md § 3 and the goldens in `client/test/features/party/goldens/` (round table) |
| 30 | Tournament — «تورنمنت» (single elimination, 4–256 players; called «لیگ» until 2026-12-12) | Built: Go, migrations 025–028, admin panel `/admin/tournament`, the **Tournament tab** (5th in the bottom bar, open to guests, red dot for an unseen one), details page for any size, pan/zoom bracket that opens on the player's slot. Go, panel and new Flutter tests pass; goldens not regenerated; **nothing verified on a device; on prod (confirmed 2026-12-28)**. An edition that is not full at the draw is cancelled (no byes). **Admin can remove a player before the draw, and shrink the capacity whenever the seated players fit (2026-12-18; server + panel only, no app release, no migration; panel tests pass, Go tests not run yet, on prod (confirmed 2026-12-28)).** **Badges show under the name at the top of ZProfile (2026-12-13, `GET /profile/badges`)**: champion + semi-finalists, not the finalist; Flutter analyze passes, its new tests and the Go side **were not run**, not on a device; on prod (confirmed 2026-12-28). Old builds lose the feature (the `/league` API is gone). Detail: docs/tournament.md |
| 29 | App updates (mandatory / optional, changelog) | Built 2026-11-15 (migration 024, **on prod (confirmed 2026-12-28)**, nothing verified on a device): admin registers a release per build number in the panel (`/admin/releases`); the app blocks a build below a mandatory release with an un-dismissable dialog, shows a dot on the profile tab + an «آپدیت» card for an optional one, and shows the admin's changelog once after updating. Go, panel and Flutter tests pass. Detail: docs/app-updates.md |
| 28 | Username-only accounts | Built 2026-11-14 (migration 022, **on prod (confirmed 2026-12-28)**, nothing verified on a device): online play needs only a username; the phone number is asked for only when buying coins/a subscription. Backend + Flutter tests pass. § Guest Mode & Auth Strategy |
| 27 | Sound & Music | Built 2026-11-11: 31 synthesised effects (Shur on D) + 2 loops (F major; rewritten 2026-11-11 to be happier), `AudioService`, ZProfile «صدا»/«موسیقی» switches, match/keyboard/UI hooks; unit tests pass. **Never auditioned, not verified on a device**, not built into an APK release. Detail: docs/audio.md |
| 26 | Daily Challenge variants («حرف دوم / حرف سوم») | Built 2026-11-10: Go + migration 020, Flutter, panel; tests pass (Go incl. real Postgres; Flutter failures = the pre-existing golden set). **Deployed to prod 2026-11-11** with S2–S6 (migration 020), **not verified on a device**. Detail: docs/daily-challenge.md § Variants |

## 🧱 Tech Stack

| Layer | Choice |
|---|---|
| Mobile | Flutter — feature-based, flutter_bloc/cubit, go_router, dio, get_it |
| Backend | Go — Gin, handler→service→repository (no domain layer) |
| Realtime | WebSocket (gorilla/websocket) |
| Database | PostgreSQL 16 |
| Cache | Redis 7 |
| Dictionary | Hybrid — Flutter `HashSet<String>` (solo/AI, instant, offline) + Go `map[string]struct{}` (multiplayer, authoritative) |
| Auth | Account = a username (no phone) → JWT (access + refresh tokens); a phone number + 4-digit OTP (Kavenegar SMS) is attached later, required to buy. No email/password. |
| Migrations | `golang-migrate/migrate` (numbered `NNN_name.up.sql` / `.down.sql`) |
| Logging | Go: `slog` (structured JSON in prod, text in dev). Flutter: `logger` package. |
| Push Notifications | Firebase Cloud Messaging (FCM) — Android + iOS via `firebase_messaging` Flutter package |
| Sharing | `share_plus` Flutter package |
| Audio | `audioplayers` (low-latency effects + looping music); assets generated by `scripts/audio/build.py` (numpy + ffmpeg), original synthesis, no third-party licence — § Sound & Music |
| Local DB (Flutter) | Drift 2 — type-safe SQLite ORM; tables: `local_matches`, `local_used_words`, `local_player_stats`, `local_powerup_cache`, `local_analytics_events` (schema v5) |

---

## 🎨 UI Design Reference

**Current source of truth (Phase 17): the زنجیر Claude Design canvas**, project `4a90de7c-3340-476f-922d-213a9dcd6307`. Full plan, token values, spec-conflict decisions, and per-stage notes live in **REDESIGN_PLAN.md** — read it before touching any screen.
- Fetch screens with the `DesignSync` tool: `method: "get_file"`, `projectId: "4a90de7c-3340-476f-922d-213a9dcd6307"`, `path: "<File>.dc.html"`. WebFetch/browser access to `claude.ai/design/...` returns 403, and `list_projects` doesn't surface this canvas — `get_file` still works.
- Screen files: `ZHome`, `ZSolo`, `ZPlay`, `ZOver`, `ZLobby`, `ZVersus`, `ZDailyBefore`, `ZDailyAfter`, `ZBoard`, `ZProfile`, `ZFriends`, `ZPhone`, `ZOtp`, `ZSplash`; `Zanjir.dc.html` holds the token sheet.
- The PNGs in `figma/` are the **legacy** Phase 1–16 references, superseded by the canvas for any screen it covers.

Do not invent layouts — if a screen is covered by a design file, follow it. If a detail is ambiguous, match the overall visual style and spacing of the nearest reference. Screens with no canvas design (e.g. the friend challenge sheet) are derived from the token system (REDESIGN_PLAN.md Stage 6). `ZOverScreen` is the single game-over/continue screen for solo, vs-AI and multiplayer.

### Visual system rules (Phase 17)
- **A screen never names a hex value.** Read colors from the `ZColors` theme extension via `context.z.<token>` (`core/theme/app_tokens.dart`). Light/dark are the same widgets with different token values. Any `Color(0x…)` in a screen file is a bug.
- The legacy `AppColors` palette is **removed**; `AppTheme.light`/`dark` are both built from `ZColors`. `test/core/theme/token_coverage_test.dart` fails the build on hardcoded colours.
- Typeface: Vazirmatn (vendored in `assets/fonts/`). Spacing/radii/elevation/motion come from `core/theme/app_spacing.dart`, `app_elevation.dart`, `app_motion.dart`.
- **Zero-blur elevation**: solid offset edges only (`solidEdge(...)`); pressed state removes the offset and translates Y +3.
- **Persian digits everywhere** (۰۱۲…, thousands separator «٬») via `core/utils/persian_digits.dart`. Dates use Jalali (`shamsi_date`).
- **RTL-native**: use `EdgeInsetsDirectional`, `start`/`end` alignment — never `left`/`right`.
- Reuse the shared widgets in `core/widgets/` (`LetterTile`, `SolidCard`, `AccentButton`/`NeutralButton`, `CoinPill`, `TintChip`, `AvatarTile`, `ZAccentDisc` (the 52dp accent square of prize / message cards), `SectionHeader`, `StreakStrip`, `ZBottomNav`; state blocks `ZEmptyState` / `ZLoadState` (loading + failed load, `core/widgets/z_empty_state.dart`, `z_load_state.dart`) inside a `ZStateCard` (`z_state_card.dart`, the surface card on the sky scene); `ZInviteButton` (the amber «دعوت به بازی» of the lobby and Friends tab)).
- Game-feel pieces also shared from `core/widgets/`: `ChunkyBox`/`ChunkyPressable`/`ZChunkPill`, `ZMascot`, `ZDiscAvatar`, `ZHudCoinPill` (HUD coin balance), `ZStrokedText` (outlined sticker titles), `ZRaysPainter`; the active-game frame lives in `features/game/view/widgets/` (`ZGameScaffold`, `ZGameHud`, `ZOver*` for the result screen).
- **Presence dot:** `ZPresenceBadge` (`core/widgets/z_presence_badge.dart`) wraps an avatar with a green (`ZColors.online`) / red (`ZColors.offline`) dot on its end-bottom corner, ringed in the card colour, with a spoken «آنلاین / آفلاین» label (never colour-only); `online: null` draws none. Used by `FriendDisc` (Friends tab list) and the lobby friends card. The Friends tab updates live from the user socket; the lobby card shows what was loaded when it opened. Friends-tab goldens (`z_friends_screen_test`) fail on this machine already, so they were **not regenerated** for the dot (the 6 lobby goldens were). **«(در حال بازی)» (2026-11-15):** a friend in a running 1v1 match also shows `ZPresenceBadge.playingSuffix` right after their name (`FriendNameLine` in `friends_parts.dart`, used by the Friends tab row and the lobby friends card; the name ellipsises first, the suffix stays; the dot stays green). The suffix is hidden from screen readers and the dot's spoken label becomes «آنلاین، در حال بازی» (`ZPresenceBadge.playing`). Wording lives only in `ZPresenceBadge.playingLabel`.
- **Toasts:** `ZToast.show(context, title, {message, amount, kind, duration, actionLabel, onAction})` (`core/widgets/z_toast.dart`, canvas 16a/16b): chunky card floating 52dp below the safe area, glossy kind badge (success / error / info / coin), draining bar, ✕ to dismiss, 4 s default, one at a time; an optional `actionLabel`/`onAction` adds a teal ✓ icon beside the ✕ (`actionLabel` is its screen-reader label; runs the callback, then dismisses). Never `SnackBar`.
- **Dialogs:** every non-screen modal goes through `showZDialog` + `ZDialogCard` + `ZDialogButton` (`core/widgets/z_dialog.dart`; `scrim` token backdrop, drop-in entrance). The exit-confirm is one `ZExitConfirm` with a mode (solo / ai / online / daily) whose copy states what leaving really does — never copy a canvas claim the product doesn't back (`features/game/view/widgets/z_exit_confirm.dart`). The vs-AI level picker is `showAiLevelDialog` (`features/home/view/widgets/home_level_dialog.dart`). `ZRibbonTitle` (`core/widgets/z_ribbon_title.dart`) is the swallow-tail screen title (first used by ZLobby); `ZMascot` (`core/widgets/z_mascot.dart`) is the one mascot drawing everywhere: 5 standing moods plus `ZMascotMood.hanging`, the Home pose (raised hand on the chain, waving arm, kicking leg; canvas `ZHome3A` frame 7a). There is no separate home mascot.
- **In-game Persian keyboard (2026-11-07):** word entry on every active-game screen (solo, daily, vs-AI, 1v1) uses the game's own `ZPersianKeyboard` (`features/game/view/widgets/z_persian_keyboard.dart`), not the system keyboard (the word field is `TextInputType.none`, so the system keyboard never opens and nothing resizes). Layout (`ZKeyboardLayout`, rows right→left, the standard Gboard Persian layout): letter rows of 11 / 11 / 10 keys with **⌫ (one key wide) at the right end of row 3**, and a bottom row **send (2.5 keys, bottom-right under the right thumb, with ⌫ directly above it)** · آ ؤ · «نیم‌فاصله» (ZWNJ, 3.5 keys, the widest key) · ء أ ئ. «آ» is on the bottom row because Gboard hides it behind a long-press. No digits, space, punctuation or language/emoji keys. Keys (**reworked 2026-12-28 after players said typing was hard**; 8 dp taller, all of it bottom padding (14 dp above the system inset) so rounded screens do not cut the corner keys): flat with a 1 px outline and a 3 dp gap, only send keeps the solid 3 dp depth edge; a touched key darkens (`ink` 20 %) and a letter also shows in a bubble above the finger (`_KeyBubble`, stays 90 ms after the lift so a quick tap is seen; on the top row it stands over the tray's edge). **No dead strips:** the hit areas tile the letter rows, gaps and the tray's side/top margins included (before, 10 dp of every 54 dp row ignored touches); a test sweeps every point. Letters on `ZScene.tile`, hamza forms `tintIndigo`, half-space `wash`, ⌫ `tintCoral`, send solid teal; tray `paper` with a 3 px `outline` top edge; light/dark are the same widget. Keys commit on pointer-down (send on release), ⌫ repeats while held (tap = one character, no separate clear-all), the half-space is ignored at the start of a word and after another one (`ZKeyboardEditing`); **while a message is written (1v1 and group rooms) that key is «فاصله» and types a normal space** (`spaceKey`, 2026-12-28). The keyboard is always shown (keys dim and ignore touches on the opponent's turn) so the chain above never jumps; key height steps down on short phones (`keyHeightFor`: <600 → 40, <700 → 44, else 48). `ZGameFooter` is now stateful: it owns the controller/focus node shared by `ZWordInput(customKeyboard: true, …)` and the keyboard, pads for the gesture bar itself, and `ZGameScaffold` no longer reacts to `viewInsets`. The input card's own send tile is gone in this mode (the keyboard has it). Reduced motion: the field is not auto-focused (a focused field blinks its caret forever). Tests: `test/features/game/z_persian_keyboard_test.dart`. **Not verified on a device** (haptics, real touch typing, hardware-keyboard fallback). Copy-paste into the field is still possible via the field's long-press menu.
- **Home «بازی» + «جدول» button (Phase 31 P4):** the round button in the hero's start-bottom corner is «جدول» (`HomeBoardButton`), which pushes `/leaderboard`; `HomeTournamentButton` / `HomeTournamentModule` are no longer used by the app (tournaments are reached from their tab). The big «بازی» button opens `showHomePlayDialog`: «تک‌نفره», «حریف هوشمند» (then `showAiLevelDialog`) and, while `/rooms/config` says rooms are on, «اتاق گروهی» (goes to the «اتاق» tab). `HomeAiButton` is unused. The Home goldens (`home_view_golden_test`, `home_mascot_golden_test`) already failed on a clean checkout and were **not regenerated**.
- Theme mode: `ThemeCubit` (persisted in `shared_preferences`, defaults to `ThemeMode.system`), toggled from ZProfile's حالت شب switch.
- **Persian copy voice (2026-11-04):** every player-facing string — screens, toasts, dialogs, `error_messages.dart`, server pushes/inbox text — is **informal spoken Persian**, addressed to «تو», short, no filler. Spoken forms: `رو` (not `را`), `می‌شه / می‌خواد / می‌تونی / نمی‌دی` (not `می‌شود / می‌خواهد / می‌توانی`), `اگه`, `تموم`, `اومد`, `دوستات` (not `دوستانت`), `بیاد/بشه/باشه` (not `بیاید/شود/باشد`). Avoid: `ناموفق بود` / `نامعتبر است` / `عملیات` / `با موفقیت` / `لطفاً` (say what happened: «لود نشد», «درست نیست»), em dashes «—» and chained «؛» (use a full stop or «،»), stacked clauses. One word per concept: **جایزه** (not پاداش — «هدیه» only for gifts), **بی‌خیال** for cancel, **امتحان کن** for retry, **لود نشد** for a failed load. Don't write it like a form letter: no «شما», no «در صورت …», no «می‌باشد». Exempt: the legal pages (`/terms`, `/privacy`, deliberately formal), the admin panel (operator-facing), and `Semantics` labels (screen-reader phrasing may stay neutral). Tests assert exact strings, so a copy change means updating the tests and — on a machine where goldens pass — `--update-goldens` for just the affected tests (`--name '^(…)$'`).
- **Real-data-only**: never fabricate stats the API doesn't provide (player counts, percentiles, opponent records). Substitute a real field or drop the element, and note it in REDESIGN_PLAN.md.

---

## 📐 Coding Rules (apply in every session)

- Backend: strictly 3 layers — `handler → service → repository`. No domain layer.
- Flutter: feature-based folders only. No forced layered architecture per feature.
- Each feature only has what it needs: `cubit/` or `bloc/`, `data/`, `view/`.
- Platform differences (the web build has no store and no push) go through `PlatformFeatures` (`core/utils/platform_features.dart`), never `kIsWeb` in a screen.
- Use `get_it` for all DI. Never use `Provider` or `InheritedWidget` for DI.
- Use `go_router` for all navigation. Never call `Navigator.push` directly. «Is a game on screen» is `isGamePath` / `isInGameRoute` (`core/router/current_route.dart`: `/game` and `/party-game`).
- The five main tabs (خانه · اتاق · تورنمنت · دوستان · من; indices in `MainTab`) are kept alive by the shell, so each reloads when its bottom-nav tab is tapped (including a re-tap): `ZBottomNav` taps publish on `TabRefreshBus` (`core/utils/tab_refresh.dart`); tabs subscribe via `TabRefreshListener` / directly (Home) and reload silently (`load(silent: true)` — no spinner, failures keep the current data). New tab screens should do the same.
- Use a single `dio` instance registered in `get_it`, with an auth interceptor.
- WebSocket logic lives in `core/services/websocket_service.dart` (the socket itself, with `opened`/`closed` signals) and `core/services/user_socket_service.dart` (the reconnecting per-user event socket built on it) only. **Nothing polls the server on a timer**: anything the server must tell the app about arrives as a user-socket event; countdown tickers are fine.
- Dictionary validation is **hybrid**: Flutter `DictionaryService` (HashSet) for solo/AI — instant, offline, no server call. Go `map[string]struct{}` for multiplayer — server is the authority.
- Solo and vs-AI games run **entirely on-device**. The server is not involved in word validation for those modes.
- Add comments only where logic is non-obvious.

### Local database (Drift)
- The local Drift DB is the **single source of truth for all solo and AI game state**. Never rely on in-memory-only state for data that must survive an app restart or backgrounding.
- `LocalUsedWords` is the authoritative duplicate-check source during a game. On each `WordSubmitted` event, `GameBloc` calls `UsedWordDao.isWordUsed(matchId, word)` before the dictionary check — never use only an in-memory `Set<String>` for this.
- When a match ends, the full word chain is serialised into `local_matches.word_chain` (JSON) and all `local_used_words` rows for that match are deleted inside a single Drift transaction.
- `LocalPlayerStats` is updated synchronously at game-end inside the same Drift transaction. `SyncService.sync()` propagates it to the backend asynchronously afterwards — never block the UI on the sync call.
- `LocalPowerupCache` reflects the last-known server inventory for authenticated users. Writes always go to the server first; update the local cache only on a successful API response.
- For guests, `LocalPowerupCache` is not used. The 5 free Hint uses per session are tracked in `GameBloc` state only (intentional reset per session).
- `SyncService.sync()` is idempotent and safe to call on every app resume. Trigger it on: app foreground (authenticated), successful registration, successful login, and connectivity-restored events.
- Never write a Drift migration that drops or truncates `local_matches` or `local_player_stats` without first flushing all rows where `synced = false`.

### Error handling
- **Go**: wrap errors with `fmt.Errorf("...: %w", err)`. Handlers translate errors to HTTP via a single `respondError` helper. Define sentinel errors in the service layer (e.g., `ErrInvalidWord`, `ErrNotYourTurn`); handlers map them to status codes.
- **Flutter**: repositories throw typed exceptions (`AuthException`, `NetworkException`, `ValidationException`). Cubits/Blocs catch and emit error states. Never let an exception bubble into the widget tree.
- **All user-facing API error/success text is Persian and lives in `core/utils/error_messages.dart`.** Never show the backend's English `message` or `e.toString()`: repositories build exceptions from `apiErrorCode(e)` + `errorMessageFor(code)`; cubits/screens show that message. Success toasts use the helpers there (`challengeSentMessage`, `coinsAwardedMessage`, …). Adding a backend `respondError` code requires a Persian entry — `test/core/utils/error_messages_test.dart` fails otherwise.

### Logging
- **Go**: `slog` only. Structured fields, no `fmt.Println`. Log at boundaries (handler entry, repo errors, WS events). No PII or passwords in logs.
- **Flutter**: `logger` package. Levels: `v`/`d`/`i`/`w`/`e`. Strip verbose logs in release builds via build flags.

---

## 🎮 Game Modes & Rules

### Match variants

| Variant | Opponent options | Turn timer | End condition |
|---|---|---|---|
| **Classic** | Solo, AI, 1v1 Multiplayer | 15s per turn | First invalid/timeout move loses; one continue per player allowed |
| **Daily Challenge** | **Solo only** | 15s per turn (variants: 20s / 25s) | Out of lives (see Lives below) — **no word limit** (the old 20-word cap was removed 2026-11-04); score posted to the daily leaderboard (the **free attempt** only ranks and earns prizes; a paid retry is a personal best) |

**Daily Challenge never appears in the multiplayer lobby.**

Defaults above are tunable in `internal/config/config.go` and via `GameConstants` on the Flutter side (`client/lib/features/game/data/game_constants.dart`). Do not hardcode magic numbers in handlers, blocs, or widgets.

### Lives (Phase 17, Flutter-only)
- **Solo Classic and Daily Challenge** give the player `GameConstants.soloLives` (**2**) lives. A mistake (invalid word or timeout) with lives remaining costs a life and the match continues; the match ends when lives reach 0. So "first invalid move loses" above applies to these modes only once lives are exhausted.
- **Not applied** to vs-AI or 1v1 multiplayer. Multiplayer is server-authoritative and the Go WS protocol has no lives concept — the canvas's «۲ جان» chip is intentionally omitted from ZVersus until the backend supports it.
- **Daily has no word limit** (the 20-word cap was removed 2026-11-04). Because runs are unbounded the server does not trust the upload: `POST /game/solo` with `mode: daily` runs `service.ValidateDailyChain` (start letter, `engine.ValidateMove` per word, ≤`config.DailyChainSafetyCap` 200 words, score ≤ per-word maximum) and `service.ValidateDailyScore` (recomputes the score from the uploaded `word_times_ms[]` + `word_streaks[]`; mismatch → `400 invalid_daily_chain`, checked before anything is stored so no attempt is consumed). Old apps without the trace keep the lenient bound; the pre-S6 ×2 scoring is still accepted.
- **Daily fairness:** only the **free attempt** (attempt 1) ranks, appears on the board and earns prizes; a paid retry (attempt 2) is a personal best only (`repository.FreeAttempt`). The client keeps a per-word trace in `local_matches.score_trace` (Drift v3). `engine.CalculateScore` mirrors `GameBloc.calculateScore` — change both together (shared vectors in `engine/scorer_test.go` and `test/features/game/score_trace_test.dart`).
- **Variants (Phase 26, 2026-11-10):** tapping «چالش روزانه» on Home opens `showDailyTypeDialog` (`features/home/view/widgets/home_daily_dialog.dart`; AI-level-dialog look, no start button: tapping a card picks it, ✓ on types played today). Variant N = the letter position that links words: the next word's Nth letter (ZWNJ not counted) must be the previous word's last letter, and the first word carries the day's letter at position N (`engine.LetterAt` / `ValidateMoveAt`, `DictionaryService.letterAt`). 1 classic · 2 «حرف دوم» 20 s · 3 «حرف سوم» 25 s (`config.DailyVariantTimerSec` / `GameConstants.dailyVariantTimerSec`). **Each variant is its own daily**: own free attempt, paid retry, board and prizes (reward `ref` = date for 1, `date/vN` otherwise). The day's letter is reused unless < 10 words carry it at that position (`engine.DailyVariantStartLetter`; only «آ» at position 2 today). Routes `/daily?variant=N`, `/daily/board?variant=N`; ZBoard's tab is «چالش» (was «امروز») with three sub-tabs «حرف اول / دوم / سوم», one board per type (`LeaderboardCubit.selectDailyVariant`; the first three on the podium show «زنجیر N کلمه», the own row too). Home's daily-ribbon dot clears once **any** type was played today (`played_variants`). `GET /rewards` items carry `daily_variant` (2/3, from the ref via `service.DailyVariantFromRef`; omitted for classic) so the prize card reads «چالش «حرف دوم» دیروز».
- Full detail (rules, error codes, tests, goldens): **docs/daily-challenge.md**.

### Multiplayer shared chain
In any multiplayer match (vs AI or 1v1), **both players contribute to a single shared word chain**:
- Players alternate turns on the same chain.
- The first player to submit an invalid word, let the timer expire, or concede loses — unless they invoke a continue (Classic only).

### Continue Rules (Classic mode only — solo and multiplayer)
1. On a loss event: player may **Watch a rewarded ad** (free) or **Spend 25 coins** (instant).
2. On continue: chain resumes from the last valid word; it is that player's turn again.
3. Each player may use **at most one continue per match**.
4. In multiplayer, the opponent sees "Opponent deciding…" with a **15-second countdown** — the canvas `ZOppDeciding` dialog (`ZOppDecidingOverlay`, `features/game/view/widgets/z_opp_deciding.dart`, fed by `GameActive.opponentContinueWindowRemaining` / `opponentLossReason`). If it expires, the loss stands.
5. **Shield interaction**: Shield auto-activates *before* a loss event; the continue prompt appears only if no Shield is held.

### Word validation rules
Apply identically in Go (`engine.ValidateMove`) and Flutter (`DictionaryService.isValid`):

1. **Normalize**: trim whitespace, lowercase.
2. **Allowed characters**: Persian letters (incl. hamza forms ء آ أ ؤ ئ) plus ZWNJ (U+200C, legal *within* a word, e.g. "می‌روم"). Reject digits, spaces, hyphens, Latin letters, and non-Persian Arabic letters (e.g. ي, ك).
3. **Minimum length**: 2 letters (`config.MinWordLength` / `GameConstants.minWordLength` / `DictionaryService._minLength`; lowered from 3 on 2026-11-04 — Persian has many legal two-letter words: آب، دل، در، از، او، که…). A single letter is rejected with reason `too_short`. Everything else about two-letter words is the normal rules: they must link to the previous word and be in the dictionary, so «بژ» is still `not_in_dictionary`. AI levels keep their own minimums (Easy 3 / Medium 4 / Hard 6, `config.AILevels` / `ai_opponent.dart`) — the AI never plays a two-letter word; hints (`SuggestWord` / `DictionaryService.suggestWords`) prefer ≥3-letter words and fall back to a shorter one only when nothing longer is left.
4. **Starting letter**: must equal the last letter of the previous accepted word. First word has no constraint.
5. **No repetition**: reject duplicates with reason `already_used`.
6. **Dictionary check**: must exist in the Persian dictionary (`fa.txt`).

### Streak rules
- **Match streak**: consecutive successful word submissions by the same player in one match. Resets to 0 on every rejection/timeout: also when the shield negates it, when a life is lost (solo/daily) and after a continue (Go `ws.Room.handleLoss`; Flutter `GameBloc` lives branches and `_consumeShield`; fixed 2026-11-10, before that it never reset). The opponent's words do not reset it. `streak_bonus` uses the count *before* the current word.
- **Daily streak**: consecutive calendar days (Iran time, UTC+3:30) with at least one completed game. Tracked server-side in `player_stats`.

### Solo end conditions
Match ends when the player submits an invalid word, the timer hits 0, or they tap "End game".

---

## 🗄️ Database Schema

Source of truth: the numbered migrations in `backend/migrations/` (embedded, run at startup). Core tables: `users`, `matches`, `match_players`, `player_stats` (incl. `xp`, `rating`, `rated_games`, `peak_rating`, `total_score`), `rating_history`, `powerup_inventory`, `daily_challenges`, `daily_challenge_attempts` (PK `(user_id, challenge_date, attempt_number)`; 1 = free/ranked, 2 = paid retry), `friendships`, `friend_challenges`, `device_tokens`, `weekly_leaderboard_rewards`, plus `inbox_rewards`, `inbox_messages`, `taunts`, `avatars`, `admin_*`, `analytics_*`, `word_suggestion*`, `dictionary_overrides`, `app_settings`, `store_purchases`. The original SQL of the first tables is kept in **docs/database-schema.md**.

## 📱 Local Database (Flutter / Drift)

One Drift database (`AppDatabase`, `core/database/app_database.dart`, schema **v5**; bump the version and add a `MigrationStrategy` step on every change, then `dart run build_runner build`). Tables: `local_matches` (incl. nullable `score_trace`, v3; `link_position` default 1, v4; nullable `start_letter`, v5 — the Daily's first letter, so a run resumed before its first word still checks it), `local_used_words`, `local_player_stats`, `local_powerup_cache`, `local_analytics_events`. Column definitions and DAO responsibilities: **docs/local-database.md** (and the table classes themselves).

### Sync strategy (`SyncService`)

```
SyncService.sync()  ← idempotent; no-op if guest; safe to call on every app resume
  1. Upload unsynced matches
       fetch local_matches WHERE synced = false, ORDER BY startedAt ASC
       → POST /api/v1/game/solo for each
       → 200: set synced = true, store remoteId
       → 409 (already exists): mark synced = true silently
       → network error: abort remaining; retry on next trigger
  2. Merge stats
       GET /api/v1/profile/stats → StatsDao.mergeWithRemote()
  3. Refresh powerup cache
       GET /api/v1/powerup/inventory → PowerupCacheDao.refreshFromRemote()
```

**Sync triggers:** app foreground (authenticated), successful registration/login, connectivity restored, before joining multiplayer queue.

---

## 🌐 REST API Conventions

- Base path: `/api/v1/`
- Auth header: `Authorization: Bearer <jwt>`
- Content type: `application/json`
- Standard success: `{ "data": { ... } }`
- Standard error: `{ "error": { "code": "...", "message": "..." } }`
- Status codes: `400` validation, `401` unauthorized, `403` forbidden, `404` not found, `409` conflict, `429` rate limited, `500` server error
- All write endpoints rate-limited via Redis (60 req/min per user/IP)

### Endpoint list

**Auth:** `POST /auth/username-account` · `POST /auth/send-otp` · `POST /auth/verify-otp` (a Bearer token on it attaches the number to that username account) · `POST /auth/eitaa` (Eitaa mini app, signed init data; docs/eitaa.md) · `POST /auth/refresh`

**Referral:** `GET /referral/me` (own code, for sharing) · `GET /rewards` · `POST /rewards/:id/claim` (claimable prizes) · `POST /referral/redeem` — post-login, one-time entry point (b); see § Referral Code System below.

**Game:** `POST /game/solo` (Daily uploads also carry `word_times_ms[]` + `word_streaks[]`, recomputed server-side, S5) · `GET /game/:id` · `GET /profile/stats` (since S2 also `total_score`, `rating`, `rated_games`, `peak_rating`; 1000 before the first rated game) · `PATCH /profile/username` (3–20 letters/digits/`_`; `400 invalid_username`, `409 username_taken`) · `GET /profile/perks` (`is_premium`, `premium_until`, `avatar_id`) · `GET /profile/badges` (tournament badges, docs/tournament.md § Badges) · `PATCH /profile/avatar` (premium only; `403 premium_required`, `400 invalid_avatar`) · `GET /perks/catalog` · `GET /avatars/:id/image` (public; admin write routes under `/admin`, see § Premium Perks) · `GET /powerup/inventory` · `POST /powerup/use`

**Matchmaking:** `POST /match/queue` (long-poll; `ask_before_ai: true` → after `AIFallbackWaitSec` it answers `{no_opponent: true}` with no room instead of starting an AI game) · `DELETE /match/queue` · `POST /match/ai` `{mode}` (the player agreed to an AI game: opens the AI room, free)

**Leaderboard:** `GET /leaderboard?type=global&limit=100` · `GET /leaderboard?type=alltime&limit=100` · `GET /leaderboard?type=friends&limit=100` — all ranked by the rating since S2, see § Leaderboard

**Daily Challenge:** `GET /daily` · `GET /daily/leaderboard` · `POST /daily/retry` — all take `?variant=1|2|3` (default 1; else `400 invalid_daily_variant`); `GET /daily` also returns `variant`, `turn_timer_sec`, `played_variants`

**Friends:** `POST /friends/request` · `GET /friends` · `GET /friends/requests` · `POST /friends/respond` · `DELETE /friends/:friendId`

**User event socket:** `GET /ws/user?token=<access JWT>` (WebSocket, outside `protected` like `/ws/game`; see § WebSocket Event Protocol) · **Friend Challenges:** `POST /challenges` · `POST /challenges/:id/respond` · `GET /challenges/pending` · `GET /challenges/joinable` (challenger's accepted challenges whose room still awaits them)

**Push Notifications:** `POST /notifications/token` `{token, platform, permission?}` · `DELETE /notifications/token`

**Admin in-app messages (player side):** `GET /inbox` (unread, newest first) · `POST /inbox/:id/read` — see § Admin Notifications.

**Payments:** `POST /payments/bazaar/verify` `{product_id, purchase_token}` (auth) — see § Cafe Bazaar billing.

**Analytics (public, guests included):** `POST /analytics/events` — see § Product Analytics.

**App updates:** `GET /app/version?build=N` (public) · admin `GET/POST /admin/app-releases`, `PUT/DELETE /admin/app-releases/:build` — see § App updates.

**Tournament (public reads, guests too):** `GET /tournaments` · `GET /tournaments/:id` · `GET /tournaments/:id/bracket`; actions under `/tournaments/:id/…` and admin routes — docs/tournament.md § API.

**Public web pages (outside `/api/v1`, no login):** `GET /terms` · `GET /privacy` · `GET /legal/assets/:name` (fonts + font licence) — see § Legal Pages.

**Word suggestions (Phase 24):** `POST /words/suggestions` (public, optional Bearer) · `GET /words/suggestions/mine` (auth) · `GET /dictionary/delta?since=N` (public) — see § Word Suggestions.

---

## 🌐 WebSocket Event Protocol

```
Client → Server:
  { "type": "submit_word",  "word": "apple" }
  { "type": "use_powerup",  "powerup": "hint" | "extra_time" | "shield" }   ← any other type (incl. the removed "freeze") → `powerup_rejected` reason `unknown_powerup`, nothing charged
  { "type": "continue",     "method": "ad" | "coins" | "forfeit" }   ← must arrive within 15s of loss_event; `forfeit` (the loser declines) ends the game at once for the opponent, broadcasting `continue_decision` forfeit then `game_over`
  { "type": "forfeit" }                                   ← leave the match: while active or in a continue window the opponent wins immediately (`game_over` with winner/scores/payout; entry fee settled once). No-op in any other state, from spectators/stale connections, and when repeated or racing a timeout/disconnect (`Room.forfeit`/`resolveGame` are idempotent). Sent by the client when the player taps «تسلیم و خروج» (`GameBloc._onGameEnded`, multiplayer only)
  { "type": "send_taunt",   "taunt": "hurry_up" }         ← free for everyone (changed 2026-11-30); ID from the `taunts` table
  { "type": "send_message", "text": "..." }              ← premium only (the only premium part of chat); free text ≤ 60 letters, same limits as taunts, stored for the admin panel
  { "type": "ping" }

Server → Client:
  { "type": "game_start",           "state": { ... } }
  { "type": "word_accepted",        "word": "apple", "score": 85, "next_letter": "e", "player_id": "..." }
  { "type": "word_rejected",        "reason": "not_in_dictionary" | "wrong_letter" | "already_used" | "too_short", "player_id": "..." }
  { "type": "turn_change",          "player_id": "..." }
  { "type": "timer_update",         "remaining_ms": 7400 }
  { "type": "loss_event",           "player_id": "...", "reason": "invalid_word" | "timeout" }
  { "type": "continue_window",      "player_id": "...", "deadline_ms": 15000 }
  { "type": "continue_decision",    "player_id": "...", "decision": "continue" | "forfeit" }
  { "type": "powerup_used",         "powerup": "shield", "by": "..." }
  { "type": "powerup_rejected",     "powerup": "...", "reason": "insufficient_powerup" | "unknown_powerup" }  ← sender only
  { "type": "game_over",            "winner": "...", "scores": { ... } }
  { "type": "rating_update",        "rating": { "<userId>": { "before": 1000, "after": 1016, "delta": 16 }, ... } }
        ← right after game_over, rated 1v1 human matches only (never AI fallback, draws or cancelled rooms); "reason": "pair_cap" (every delta 0) when the pair already had 3 rated games that Iran day; nothing at all when the rating write failed
  { "type": "opponent_disconnected" }
  { "type": "taunt",                "player_id": "...", "taunt": "hurry_up", "text": "..." }  ← sent to both players (free text: `taunt` = "_custom", `custom` = true)
  { "type": "taunt_rejected",       "reason": "premium_required" | "rate_limited" }  ← sender only
  { "type": "pong" }
```

`game_start.state.ratings` (since S2) maps each human player to their current rating (the AI is omitted; also sent on a reconnect).

Client reconnect: exponential backoff (1s, 2s, 4s, capped at 8s) for up to 30 seconds. After 30s, treat as forfeit. Server holds the room open for the same 30s grace window.

### User event socket (`/api/v1/ws/user`, 2026-11-15)

One socket per signed-in app instance, outside any room (`ws.UserHub`, `internal/ws/user_hub.go`; handler `handler.UserWSHandler`). In memory (single server instance assumed, like the dictionary overlay): the server keeps no queue, so the REST lists stay the source of truth and a client re-fetches on every (re)connect. Services push through the `service.UserNotifier` interface (`SetNotifier` on `ChallengeService` / `FriendService`; nil in tests). Delivery is best-effort and never blocks; a client with 32 undelivered events is dropped.

```
Client → Server:  { "type": "ping" }
Server → Client:
  { "type": "pong" }
  { "type": "challenge_accepted", "challenge_id": "...", "room_id": "...", "mode": "classic", "challenged_id": "...", "challenged_username": "..." }   ← to the challenger when the friend accepts
  { "type": "inbox_changed", "reason": "friend_request" | "challenge_received" | "announcement" }                                                ← new invitation for the target; "announcement" goes to everyone connected when an admin sends an in-app message
  { "type": "friends_changed", "reason": "accepted" | "removed" | "challenge_declined" }                                                                                ← to the other side when a friend request is accepted / a friend is removed
  { "type": "tournament_changed", "reason": "draw" | "round" | "result" | "seat" | "cancelled" | "created" | "updated" }                          ← participants, or everyone connected for a new/edited/cancelled tournament (docs/tournament.md)
  { "type": "rewards_changed" }                                                                                                                  ← a new `inbox_rewards` row was created for the player (`UserRepository.SetRewardHook`, one place for every prize kind)
  { "type": "presence", "user_id": "...", "online": true | false, "playing": true | false }                                                                               ← a friend's app opened / closed
```

**Presence (2026-11-15):** a player is *online* while they hold a user socket, and the app holds one only in the foreground, so «online» = «has the app open» (no «in a game» status). The hub publishes `presence` to the player's accepted friends (`ws.FriendSource`, wired in `main.go`) when the first socket opens and, after an **8 s grace** (`presenceGrace`; so backgrounding/reopening the app doesn't flash offline), when the last one is gone. `GET /friends` rows carry `online` (`FriendHandler.SetPresence` → `UserHub.IsOnline`). Only friends are told, never strangers. The privacy page says so (v1.4). **«Playing» (2026-11-15):** a player is *playing* while they are seated in a server-side room that is **active or in its continue window** (a real 1v1 match, an AI-fallback room included). `ws.Room.startGame` calls `RoomDeps.Playing.SetPlaying(id, true)` for each human once the entry fees are charged and the state is `stateActive`; `resolveGame` (the only way an active room ends: game over, forfeit, declined/expired continue, the 30 s disconnect grace) calls it with `false`. A waiting room (searching, or a challenged friend who has not come) and a cancelled one (`insufficient_coins`, wait timeout) never mark anyone; the AI user has no presence; a server restart clears everything (rooms and the hub are in memory). `PlayingTracker` (`ws/room.go`) is the small interface that keeps `ws` free of an import cycle (`UserHub` implements it; nil in tests that build `RoomDeps{}`). `UserHub.SetPlaying` is idempotent, never blocks (the friends lookup runs off-goroutine) and is safe under a room lock; it publishes **one** `presence` event only when what friends see changes (`online && playing`). Events now carry `playing` (always false with `online: false`: when the socket drops for good the grace publishes `online:false, playing:false`, and `UserHub.IsPlaying` is false for an offline player); a socket that opens mid-match publishes `online:true, playing:true`. `GET /friends` rows carry `playing`. Client: `FriendModel.playing`, `FriendsCubit` flips `online`/`playing` of that friend from the `presence` event without a reload. **Known limit:** only server-side rooms count. Solo, vs-AI from Home and Daily games run on-device and the server never learns of them, so those players look idle (no client reporting was added on purpose). A player seated in two rooms at once is not tracked separately (the flag is a bool: ending one room clears it). Privacy page **v1.5** says friends see «در حال بازی». Tests: `ws/user_hub_test.go` (publish once, friends only, offline), `ws/playing_test.go` (active, game over, forfeit, continue timeout, disconnect grace, waiting/cancelled never, AI user), `test/features/friends/friends_presence_test.dart` (cubit + the row incl. a long name + semantics), `lobby_screen_test.dart`. Verified end to end on the local Docker backend with two real accounts (challenge accept, both seated → `playing:true` to the friend and in `GET /friends`, forfeit → `playing:false`; the waiting room with one player showed nothing); **not verified on a device**, on prod (confirmed 2026-12-28) (needs a client build; old apps ignore the extra field).

Client (`UserSocketService`, DI singleton, wired in `main.dart`): open only while a player is signed in **and** the app is foregrounded; backoff 1 → 2 → 4 … 30 s; the token is renewed first when it expires within 60 s (`jwtSecondsLeft`); pings every 25 s and reconnects after 3 unanswered pings; `connected` fires on every (re)open. Consumers: `ChallengeWatcher` (`challenge_accepted`, `connected` and *leaving a game* each trigger one `GET /challenges/joinable`; never joins while `isInGameRoute`), `main.dart` (`inbox_changed` / `connected` → `MessagesCubit.refresh()`; `rewards_changed` / `connected` → `RewardsCubit.refresh()`) and `FriendsCubit` (optional `socket:`: `presence` flips one friend's `online` without a request, `friends_changed` and every `connected` reload the list silently). New events: add the server `Notify` call, then a listener; update this block. **Still a held request:** `POST /match/queue` (one request that waits up to ~35 s, not a loop; a `match_found` event would need the queue/cancel/«ask before AI» flow redone around the socket, so it was left). Not event-driven yet: the ZBoard «دوستان» tab (no presence dot), a declined/expired challenge (push only). Tests: `internal/ws/user_hub_test.go`, `internal/service/challenge_events_test.go` (real Postgres: invitation, accept, friends_changed, reward hook), `test/core/services/user_socket_service_test.dart`, `challenge_watcher_test.dart`, `test/features/friends/friends_presence_test.dart`. Verified end to end against the local Docker backend with two accounts (challenge accept, invitations, presence on connect and offline after the grace); **not verified on a device**, and on prod (confirmed 2026-12-28) (needs a client build; old apps keep working: they still poll, and `GET /friends` just has an extra `online` field they ignore).

---

## 💰 Scoring Formula

```
base_score   = letters(word) × 10          ← letters = runes minus the half-space (ZWNJ), never UTF-8 bytes
speed_bonus  = max(0, (time_limit - response_time_sec) × 2)
streak_bonus = streak >= 3 ? base_score × 0.5 : 0
long_bonus   = max(0, letters − 6) × 15    ← flat, added after the others (S6); 7 letters +15, 8 +30, 9 +45
turn_score   = base_score + speed_bonus + streak_bonus + long_bonus
```

- **Letters** (2026-11-10): `engine.LetterCount` (Go) / `GameBloc.letterCount` (Flutter) — runes minus ZWNJ (U+200C), so «آب‌بازی» is 6 letters. Before, the half-space scored +10 and pushed 759 words over the old ×2 long-word threshold. The 2-letter minimum (`engine.ValidateMove`, `DictionaryService.isValid`, the bloc's `too_short` check) and the AI levels' minimum lengths still count the ZWNJ: harmless for players (no `fa.txt` word has < 2 real letters), but Hard AI's 6-letter minimum lets in 310 words with 5 real letters. The lenient Daily bound `service.maxTurnScore` (old apps without a trace) deliberately keeps counting ZWNJ; uploads with a trace are recomputed exactly (§ Daily fairness).
- **Long-word bonus (SCORING_PLAN.md S6, 2026-11-10):** a flat `long_bonus = max(0, letters − `config.LongWordBonusFrom` (6)) × `config.LongWordBonusPerLetter` (15)` in **every** mode — `engine.LongWordBonus` / `engine.CalculateScore` (multiplayer `ws.Room`, the Daily recompute) and the mirror `GameBloc.longWordBonus` / `calculateScore` with `GameConstants.longWordBonusFrom/PerLetter`. It replaced the Phase 17 ×2 cliff at 7 letters (a fast 7-letter word was ≈192 against ≈86 for 6; now ≈111). A chain of long words scores ≈ 35 % less than before, short-word chains are unchanged. XP therefore means the same in every mode. The «رباربود» cue over the input card (solo, vs-AI **and now 1v1**) reads «کلمهٔ بلند · N امتیاز بیشتر» with the bonus of the typed word; ZPlay's chip says «از حرف ۷، هر حرف ۱۵ امتیاز». `engine.CalculateSoloScore` is gone (it was identical to `CalculateScore` once the bonus moved in).

- `time_limit` is the turn timer for the current match variant.
- `streak` is consecutive successes *before* this word.
- **No rarity bonus.** It depended on an English word-frequency list (`word_freq_ranks.txt`), removed 2026-09-28 — no Persian frequency data exists. Go and Flutter scorers are identical.
- Go counts letters with `engine.LetterCount` (runes; it once used `len(word)`, i.e. bytes, which doubled every Persian multiplayer score).

---

## 📲 OTP delivery & the SMS switch

- Delivery: Kavenegar Verify Lookup (`service/kavenegar.go`); env `KAVENEGAR_API_KEY`, `KAVENEGAR_OTP_TEMPLATE` (prod `zanjir`, unconfirmed). **No real handset send has been made yet.**
- Switch: `app_settings.otp_sms_enabled` (migration 016), changed in the admin panel (`/admin/settings`, **owner-only**, reason required, audited). While it is **off** (or no API key is set — and the key is **ignored whenever `ENV` ≠ `prod`**, `config.smsKeyForEnv`, so a local/dev server never sends SMS) `send-otp` sends nothing and `verify-otp` accepts `1111` for any existing phone — anyone who knows a number can sign in, so switch SMS back on after testing.
- A rejected send answers `502 sms_failed` and clears the stored code and cooldown.
- Full detail, tests and prod setup: **docs/otp-sms.md**.

## 🔐 Guest Mode & Auth Strategy

**Core principle: never block a player from playing before they're hooked.**

Screens: `ZLoginScreen` (`/login`, phone entry) and `ZOtpVerifyScreen` (`/login/otp`, 4-box OTP driven by the phone's own number keyboard via a hidden TextField) in `features/auth/view/`. The old email/password `login_screen.dart`/`register_screen.dart` and `/register` route are gone. OTP delivery is **Kavenegar Verify Lookup** (`service/kavenegar.go`, see § OTP delivery & the SMS switch below); the fixed code `1111` is accepted while SMS is switched off in the admin panel (or no API key is configured). Both screens follow the «A · mascot-led» canvas (REDESIGN_PLAN.md § ZLogin / ZOtp): screen-scoped `PhoneEntryCubit` / `OtpFlowCubit` (the resend countdown and the code-expiry notice are computed from stored deadlines with an injectable clock, not a decremented counter), no terms checkbox (the sentence only; its two nouns «قوانین» and «حریم خصوصی» are inline links to the public pages, see § Legal Pages), no carrier / voice-call / SMS-auto-read claims (nothing backs them). **The `return=` target is applied by the router** — `authRedirect` in `core/router/app_router.dart` sends a signed-in player on `/login` or `/login/otp` to `return=` (or the OTP args' `returnPath`), else Home, and sends `/login/otp` without its args back to `/login`. A new account's gift is the server's: +50 welcome, +100 more with a resolved referral code (`GameConstants.welcomeBonusCoins` / `referralSignupCoins`); a code given for an existing number is ignored by the server.

Identity is a **username account**, with a phone number added only when needed (Phase 28, 2026-11-14; the phone-first flow made many installs stay guests or uninstall). Two ways in, one account model:

- **Username only** — `POST /auth/username-account {username}` (`AuthService.CreateUsernameAccount`; 3–20 letters/digits/`_`, `400 invalid_username`, `409 username_taken`, `429 too_many_accounts` at `config.UsernameAccountsPerIPPerHour` 60 per IP, never fail-closed without Redis). It creates a full account — own referral code, JWT pair, friends/boards/Daily/1v1 all work — with `users.phone = NULL`. **It gets the +50 welcome coins** (`UserRepository.GrantWelcomeCoins`; two 20-coin entry fees, so a new player can play a friend at once; the response carries `coins`) **and an in-app message** «شمارهٔ موبایلت رو ثبت کن» (seeded system campaign `config.PhoneReminderCampaignID`, migration 023, route `/profile`): without a phone the account can be lost for good. **Two more signup messages (2026-12-23, migration 030, server only, on prod (confirmed 2026-12-28); Postgres-backed tests not run yet)**, username accounts only, below the phone one: the Dey tournament (`config.TournamentPromoCampaignID`, route `/tournaments`; only before `config.TournamentPromoUntil` = 1 Bahman 1405 and while `TournamentService.RegistrationOpen`) and the group rooms (`config.RoomsPromoCampaignID`; only while `rooms_enabled` is on; no route, because builds from before the rooms have no `/rooms`), chosen in `AuthService.signupPromos`. **No 7-day subscription** — that is the reward for the first verified phone. Coins for a bare username are farmable with throwaway names; the only brake is the per-IP cap.
- **Phone** — `POST /auth/send-otp` + `verify-otp` as before (4-digit code, Kavenegar, see § OTP delivery & the SMS switch). First verification of a number that no player owns is a signup (generated username, referral code, +50 welcome coins, 7-day premium gift). A `verify-otp` that carries a Bearer token of a **phone-less** account *attaches* the number to that account instead (`AuthService.linkPhone` / `UserRepository.AttachPhone`: the bare row `send-otp` created is deleted, the account gets `phone` + `phone_verified_at`, then the 7-day subscription (**no second helping of coins**, they were paid at creation) and the reminder message is marked read; `is_new_user` true, `gift_coins` 0 — the client then toasts «ثبت شد! ۷ روز اشتراک ویژه هدیه گرفتی»; `gift_coins` is always present, 0 for a returning sign-in). A number that already belongs to a player signs the caller in as that player (reinstall / new phone); the throwaway username account is left behind. A referral code sent on an attach is ignored (use `POST /referral/redeem`).
- Responses (`verify-otp`, `username-account`, `refresh`) carry `has_phone`; the client stores it (`AuthRepository.storedHasPhone`, default true for sessions saved before 022) and exposes `AuthAuthenticated.hasPhone`. `AuthRepository.verifyOtp` renews the access token first for a phone-less account (an expired token would read as "nobody" and open a second account).
- **Who needs what:** solo / vs-AI → nothing. Lobby, Daily, friends, boards, rewards, messages, profile stats → an account: every door calls `ensureAccount(context, returnTo:)` (`features/auth/view/auth_gate.dart`), which shows `UsernameAccountDialog` (`features/auth/view/widgets/username_account_dialog.dart`, a `ZFormDialog` like `EditUsernameDialog`; «قبلاً ثبت‌نام کردی؟ وارد شو» is its way to the phone page `/login?return=…`). **Buying coins or a subscription → a phone**: `ensurePhone(context, returnTo:)` runs before `StorePurchaseService.buy` (ZProfile `_purchase`); a phone-less account gets a toast and `/login?return=/profile`, a guest goes to the phone page (a full signup). The server does **not** enforce this on `POST /payments/bazaar/verify` (client-side gate only).
- The router no longer sends anyone to `/login` on its own: a guest on `/daily` goes `/home`; a signed-in account **with** a phone on `/login*` is sent on, one **without** may stay (that is how its number is added). ZLogin for such an account says «شمارهٔ موبایلت رو ثبت کن», its guest button reads «بعداً» and never signs out. ZProfile shows «ثبت شماره و گرفتن هدیه» for it, and logging out of a phone-less account asks first (`showLogoutWithoutPhoneDialog`: nothing can sign back in to it).
- Admin panel: a registered player is now `users.signed_up_at IS NOT NULL` (dashboard counts, user list, notification segments, joined date), not `phone_verified_at`; `phone` may be `''` (shown «بدون شماره»). Migration 022's trigger keeps `signed_up_at` = `phone_verified_at` for phone signups, so old rows and hand-written test rows need nothing extra.
- **Not verified on a device**; guest-state goldens (friends / board / profile «شروع» card) need `--update-goldens` on a machine where goldens pass. Open: orphaned username accounts (switching to an existing phone account) are never cleaned up; no server-side phone check on purchases; guest local data is still not merged into an account.

Guest local/offline data (below) is intentionally **not** tied to this schema and is not migrated into an account on signup — open item, not yet built.

### What guests can do
- Play Solo and vs AI — fully offline, no server calls
- Accumulate stats persisted to local Drift DB, preserved across restarts
- Use 5 Hint power-ups per session (tracked in `GameBloc` state, reset on restart)
- Resume an interrupted game on next app launch

### What requires an account (a username is enough)
- Online multiplayer, Daily Challenge, leaderboard, friends system
- Cloud-synced stats, persistent coins and power-up inventory

### What requires a phone number
- Buying coins or the subscription (and getting the account back after a reinstall)

### Guest power-up allowance
5 free Hint uses per session. All other power-ups require registration. On last use or tapping a locked power-up, show soft upsell: *"Register free to save your progress and unlock more power-ups."* Never hard-block.

### Guest-to-registered conversion
On register/login, `AuthCubit` triggers `SyncService.sync()` immediately. History from any prior session is preserved because it lives in the local DB. On `409` conflict from API: mark local row `synced = true` silently.

### Auth flow
```
App launch
  ├── Stored JWT valid?  → /home (full features)
  ├── No token?          → /home (guest mode)
  └── Token expired?     → silent refresh → success: /home | fail: /home (guest)

Tap "Find Match", "Leaderboard", "Friends", or "Daily Challenge"
  └── Guest? → username dialog → account created → continue to <destination>
Tap a purchase
  └── No phone yet? → /login?return=/profile (number is attached to the same account)
```

All of the launch box above (dictionary, DI, `AuthCubit.init()` incl. the refresh call) runs in `main()` **before** `runApp`; `SplashScreen` (`/splash`, initial location, 3.2 s intro from the ZSplash canvas) waits for nothing and then goes to `/home` for guests and signed-in players alike — only while it is still the router's location. Slow/failed init therefore has no UI yet (todo.md § 3).

`AuthCubit` must expose an `isGuest` flag. The online doors ask a guest for a username (`ensureAccount`); only a purchase asks for a phone (`ensurePhone`). Nothing redirects to `/login` unprompted.

---

## 🔗 Referral Code System

Every user gets a unique 6-char alphanumeric `referral_code` (charset excludes ambiguous `0/O/1/I`), assigned when signup completes (first successful `verify-otp`, not at row creation). Two entry points, both landing on the same server-side link/reward logic:

1. **At signup** — an optional `referral_code` on `POST /auth/verify-otp` for a phone verifying for the first time. If it resolves, `referred_by` is linked and the **new** user gets **+100 coins**. An unresolvable code never blocks signup — it comes back as a soft `referral_warning: "referral_not_found"` field on the 200 response, not an error.
2. **Post-login** — `POST /referral/redeem` (protected), for an existing account that hasn't linked a referrer yet. One-time only (`referred_by IS NULL` check, atomic) — `409 referral_already_used` on a second attempt. Awards **+50 coins**.

Self-referral (code equals the caller's own) is rejected (`400 self_referral`) — structurally impossible at signup since the new code doesn't exist yet, checked explicitly for the post-login path.

**Renaming:** ZProfile's pencil icon (signed-in only) opens `EditUsernameDialog` (`showEditUsernameDialog`, `features/auth/view/widgets/edit_username_dialog.dart`, canvas ZDialogs 14b) → `PATCH /profile/username` (`AuthService.UpdateUsername`). The JWT keeps the old username in its claims until refresh; nothing authoritative reads it.

**Sharing your own code:** ZProfile's `ProfileInviteCard` (`features/profile/view/widgets/profile_invite_card.dart`, fed by `InviteCodeCubit`) loads it via `GET /referral/me` and shares a short Persian invite text + code through `ShareService.shareInvite` (system share sheet → social apps/SMS).

**Inviter reward (+50 coins, `config.CoinReferralInviter`):** whenever a referral is linked (either entry point) an unclaimed `inbox_rewards` row is created for the referrer.

Client: both entry points are served by one shared widget, `ReferralDialog` (`showReferralDialog`, `client/lib/features/auth/view/widgets/referral_dialog.dart`, canvas ZDialogs 14a), which branches on `AuthCubit`'s state (authenticated → redeem directly; not yet authenticated → stash the code and forward it into `verify-otp`). Triggered from the ZLogin phone screen's referral teaser card (entry point a) and from ZProfile's «کد دعوت داری؟» button (entry point b) — the latter is a deliberate small addition beyond the two named screens (ZLobby has no referral row any more — it was removed 2026-10-03 and is not in the "A" canvas).

---

## 🎁 Prize Rewards & Messages

**Time zone:** all server day boundaries (Daily Challenge day, streak days, daily-login, prize payouts, scheduler) use Iran time, fixed UTC+3:30 (`config.IranLocation`/`config.IranDate`; no DST since 2022). Client countdowns use `core/utils/iran_time.dart`.

Every claimable prize is a row in `inbox_rewards` (migration `007`; `kind` = `referral_reward` · `streak` · `weekly_rank` · `daily_login` · `daily_done` · `daily_rank` · `admin_gift` (granted from the admin panel) · `word_suggestion` (approved missing-word report, Phase 24), unique per `(user_id, kind, ref)` so awards are idempotent). Coins are credited only by `POST /rewards/:id/claim` (atomic, once). The home gift icon (`features/rewards/`, route `/rewards`) shows a badge with the unclaimed count; claimed rewards disappear from the list `config.RewardClaimedRetention` (24h) after claiming; `GET /rewards` also returns the live server coin balance, which the client uses to overwrite its stale local balance. Streak milestones and referrals also send an FCM push at once (no-op while FCM is unconfigured); daily-challenge and weekly prizes are created at midnight but announced only in the 12:30 push (§ Push Notifications). **Daily login +10** is created lazily on the first `GET /rewards` of each UTC day. **Daily Challenge prizes** (`DailyService.RunDailyPayout`, scheduler checks every 5 min for the day that just ended at Iran midnight, Redis flag `payout:daily:<date>`): every finisher gets +10 (`daily_done`), the top 3 an extra +100/+60/+30 (`daily_rank`, ties share a rank) — both from the **free attempt only** (S5). Today's ranking is `GET /daily/leaderboard` (ZDailyAfter/Before «جدول امروز» → `/daily/board`). **Welcome bonus +50** (`config.CoinWelcome`) is credited directly once per account: at creation for a username account, at the first phone verification for a phone signup, on top of any referral bonus.

**Messages («اعلان‌ها», `features/messages/`, route `/messages`; rebuilt from the `ZNotifs` canvas 2026-10-26, REDESIGN_PLAN.md § ZNotifs):** actionable invitations only — pending friend requests (`GET /friends/requests`) and friend challenges (`GET /challenges/pending`, now includes `challenger_username`), one card each with a teal accept and a neutral «رد», reusing the friends endpoints; accepting a challenge enters the room. The Friends tab badge is the combined count (`MessagesCubit`; its state has `loaded`/`error` like `RewardsState`). The canvas's tabs, read state, day groups and times are omitted — nothing backs them. No new backend store; announcements would be a later addition. Entry point: the **bell** in Home's top bar (canvas `ZHome3A`, frame 7a) with a coral count badge (`MessagesCubit.count`, hidden at 0, «۹۹+» cap); a guest tapping it goes to `/login?return=/messages`. **Pushes during a game:** a foreground push that arrives while the router is on `/game` is never shown as a toast (it covered the board; any toast already showing is also cleared when `/game` opens). `main.dart` hands it to `MessagesCubit.addMissed(title, body)` instead: it counts toward the bell badge and appears on `/messages` as a `MissedPushTile` with a «باشه» dismiss (session-only, in memory; a sign-in is required).

---

## 💸 Monetization Model

**Hybrid freemium: ads + soft IAP. No hard paywalls. No pay-to-win.**

| Stream | Details |
|---|---|
| Rewarded ads | Watch ad → earn 20 coins or use as a free continue |
| Coin IAP bundles | Toman-denominated (not USD-pegged): ۱۰۰ coins ۹٬۰۰۰ · ۳۵۰ coins ۲۵٬۰۰۰ · ۱۵۰۰ coins ۷۹٬۰۰۰ Toman (`ZProfile` coin shop dialog) |
| Remove Ads IAP | ۱۵٬۰۰۰ Toman one-time; keeps rewarded ads (player-initiated) |
| Premium subscription | no ads + 200 coins/week + taunts + avatars + badge (see § Premium Perks). Price is **Rial-denominated** for the Iranian market, not USD: launch proposal ۱۹۰٬۰۰۰ Rials/month (۱۹٬۰۰۰ Toman; show Toman in the UI), 3 months ۴۹۰٬۰۰۰, yearly ۱٬۴۹۰٬۰۰۰, weekly ۷۰٬۰۰۰ (lowered twice from ۹۹٬۰۰۰ Toman/month, 2026-10; deliberately cheap — entertainment spend is minimal in the current economy). Unvalidated — no competitor price data could be found (store pages hide IAP amounts); A/B the monthly price. Free-market dollar ≈ ۲۶۶٬۰۰۰ Toman on 2026-10-09, so a literal USD conversion ($0.99 ≈ ۲۶۳٬۰۰۰ Toman) was rejected as unaffordable |

### Coin economy

**Earn:** Win match +30 · Daily login +10 · Watch rewarded ad +20 · Match streak ≥5 +15 · Daily streak 3d +30 · 7d +100 · 30d +500 · Weekly leaderboard 1st +500 · 2nd +300 · 3rd +100 (rating board; needs a positive week and ≥ 5 rated games) · Referral signup bonus (new user, valid code supplied at signup) +100 · Referral redeem (existing user, one-time post-login) +50 · Welcome bonus +50 (every new account) · Referral inviter reward +50 per invited user. Streak, weekly-rank, daily-login, daily-challenge and inviter prizes are claimed from the inbox

**Entry fee (1v1 human matches only):** each player pays `config.EntryFeeCoins` (20, mirrored as `GameConstants.entryFeeCoins`) when the second player joins; the winner takes the whole pot (2 × fee), a draw refunds both, matches vs the AI fallback are free. Charged/settled server-side in `ws.Room` (`chargeEntryFees` / `settleEntryFees`); `game_start.state.entry_fee` and `game_over.payout` tell the client; `match_cancelled` (`insufficient_coins`) aborts a match where someone can no longer pay. Queue join and challenge create/accept pre-check the balance (`402 insufficient_coins`).

**Coin shortfall UX:** every blocked-by-coins action (queue join, challenge send/accept, daily retry, solo continue-with-coins, multiplayer `match_cancelled`/`insufficient_coins`) opens the shared `showInsufficientCoinsDialog` (`core/widgets/insufficient_coins_dialog.dart`), which lists real ways to earn coins (rewarded ad, Daily Challenge, invites, daily/streak rewards, winning a pot) with links to those screens. Mid-game power-up shortfalls keep the pause-aware `_NeedCoinsSheet` instead (navigating away would abandon the match). New coin-gated actions should call the dialog rather than a toast.

**Spend:** Hint 10 · Extra Time 15 · Shield 20 · Continue (Classic) 25 · Daily Challenge retry 25

No energy systems, no artificial wait timers, no interstitial ads during an active game.

---

## 🛒 Cafe Bazaar billing

- Products (`config.StoreProducts`, mirrored in `store_purchase_service.dart` and the Bazaar panel): coin packs `coins_100/350/1500`, subscription `premium_monthly`. «Remove ads» is not sold.
- Client: vendored `flutter_poolakey` (`client/third_party/`); `PoolakeyGateway.connect()` must **not** `await` the native connect (it never completes — wait for the callbacks with a timeout). `StorePurchaseService` buys, posts the signed receipt, and only then consumes a coin pack; `restore()` runs at sign-in/launch/resume.
- Server: `POST /payments/bazaar/verify {product_id, purchase_data, signature}` checks the receipt offline with the app's RSA public key (`BAZAAR_RSA_PUBLIC_KEY`, `BAZAAR_PACKAGE_NAME`; `503 payments_unavailable` until set) and trusts only the signed fields. Credit is idempotent per purchase token (unique `(store, purchase_token)`); a subscription is 30 days from the signed purchase time, kept ≥72 h ahead on every verified report.
- Release signing: `client/android/key.properties` (gitignored) → `~/keystores/zanjir-release.jks`; back the keystore up. Version `1.0.0+5`.
- **Not verified:** a real purchase; receipt field names are assumed from Poolakey; the RSA key is not set in prod nor in `PoolakeyGateway.rsaKey`.
- Full detail: **docs/bazaar-billing.md**; release checklist: **docs/bazaar-release.md**.

## 👑 Premium Perks (Phase 22)

Cosmetic/social only — never gameplay advantages.
- `users.premium_until` is set server-side only (Bazaar purchase or admin grant); premium ⇔ `premium_until > now()`.
- **Welcome gift (2026-11-11):** every phone signup, and a username account the first time it verifies a phone (§ Guest Mode & Auth Strategy), gets **7 days of Special Subscription** (`config.WelcomePremiumDays`, `UserRepository.GrantWelcomePremium`: `premium_until` + an in-app message in one tx; failure is logged, never blocks sign-in) and an inbox message «هدیهٔ ثبت‌نام» (seeded system campaign `config.WelcomeCampaignID`, migration 021, route `/profile`; shows on `/messages` and in the admin notifications history as `system`).
- **Free-text messages (2026-11-11):** subscribers can also *type* a message (≤ `config.CustomMessageMaxRunes` 60) in the game's own input card with the game keyboard (**2026-11-30:** the dialog field is gone; see § below). WS `send_message {text}` → `ws.CleanCustomMessage` (drops control/bidi/zero-width chars, collapses whitespace, keeps ZWNJ) → same premium gate, cooldown and per-match cap as taunts → broadcast as the usual `taunt` event with `taunt: "_custom"`, `custom: true`, `text`. **Every delivered message (preset or custom) is stored** in `player_messages` (`MessageRecorder` → `service.MessageService`); rejected ones are not. Admin panel «پیام‌های بازیکنان» (`/admin/messages`, read-only, any role) lists them with sender/opponent/match filters.
- **Group rooms (2026-12-28):** the same two buttons and message mode in `PartyGameView`; text cleaning is shared in `internal/chat`. Only written messages of a room are stored, its preset taunts are not. ROOMS_PLAN.md § 1.7.
- **Chat UI (2026-11-30):** two chunky buttons beside ZVersus' input card (ZChatButtons in z_taunt_tray.dart, ZGameFooter(chatPremium:)): «طعنه» opens the tray (preset taunts only, no locks, free for all) and «نوشتن پیام» switches the **same input card + ZPersianKeyboard** to message mode (own controller so a half-typed word survives, hint «پیام خودت رو بنویس…», keyboard enabled on either turn, 60-letter cap applied in _capMessage, the send key sends MessageSent and returns to the word field; it also leaves message mode when my turn starts). A free player sees a lock on the message button and a toast (zMessageLockedTitle). Server: Room.relayMessage checks the subscription only for kind == custom. Tests: z_versus_screen_test.dart § taunts, ws/taunt_test.go; Go tests **not run** (no Go on the dev machine), **not verified on a device**.
- Taunts (`taunts` table) and avatars (`avatars` table, image `BYTEA`) are server-managed, with no app release needed: public `GET /perks/catalog`, `GET /avatars/:id/image`; admin writes via the panel or `scripts/perks_admin.sh`.
- 1v1 taunts: **everyone** sends preset IDs (`send_taunt`, free since 2026-11-30; only the typed message `send_message` is premium); the server enforces `TauntCooldownSec` and `TauntMaxPerMatch`. Avatars are picked in ZProfile (premium) and shown in profile, ZVersus, leaderboards and the Friends tab. Badge: a crown beside the name.
- Not built: the 200 coins/week grant, a subscription-expiry push, a premium badge in the friends list.
- Full detail: **docs/premium-perks.md**.

## 🛠️ Admin Panel (Phase 23)

React + TypeScript + Vite + Tailwind v4 RTL Persian panel in `admin/`, embedded in the Go binary (`backend/internal/adminui`) and served at `https://amirabbasataei.ir/admin/`. Plan and per-stage log: **ADMIN_PLAN.md**; full reference: **docs/admin-panel.md**.
- Commands (from repo root): `pnpm -C admin install` · `pnpm -C admin dev` · `pnpm -C admin typecheck && pnpm -C admin lint && pnpm -C admin test` · `pnpm -C admin build`. **A backend rebuild is needed after every panel build.**
- Rules: colours only from `src/styles/tokens.css`, logical CSS only, Persian digits via `lib/fa.ts`, Jalali dates in Iran time, all requests through `lib/api.ts`, backend error codes mapped to Persian in `lib/errors.ts`.
- Auth: separate `admin_users` (roles `owner|operator|viewer`), Redis sessions (cookie `zanjir_admin`, CSRF header `X-Requested-With: zanjir-admin`), or `X-Admin-Key` (acts as owner, for scripts). Mutations need role ≥ operator and a `reason` from panel sessions. **Every new admin mutation must write an `admin_audit_log` entry** (`AuditService.Record`). Admin error codes stay English.
- Pages done: dashboard, users & economy + ban, content & catalogue, matches (read-only), group rooms («اتاق‌ها», /admin/rooms, read-only, plus the rooms switch in settings; Phase 31 P5), player messages (read-only, `/admin/messages`), notifications, app releases (`/admin/releases`, § App updates), tournament («تورنمنت», `/admin/tournament`: editions with capacity, bracket, players, champion data-package prize; docs/tournament.md § Admin panel), settings, word suggestions (Phase 24), product analytics (A8). Not built: live rooms (`/live`), A7 (mandatory TOTP, audit viewer).
- Accounts: `cmd/adminctl` (`create-user`, `set-password`, `disable`, `enable`); prod via `bash scripts/admin_user.sh`.

## 🆙 App updates (Phase 29)

The admin registers each store release in the panel (`/admin/releases`: build number = the `N` of pubspec's `version: x.y.z+N`, version name, informal-Persian changelog one change per line, «اجباری» flag, optional store link) **once it is live in the store**. `GET /app/version?build=N` answers a client: `mandatory` when any newer release is mandatory, `latest` for the newest, `current` = the notes of the client's own build.
- **Mandatory:** `AppUpdatePrompter` (`features/app_update/`) shows `showMandatoryUpdateDialog` after the splash, never over `/game` (it appears when the game is left); no scrim tap, no back, its button opens Bazaar. The last verdict is cached with its build, so it holds offline.
- **Optional:** coral dot on the «من» tab (`ZBottomNav.profileBadge`) + `ProfileUpdateCard` («آپدیت») on ZProfile, guests included.
- **After updating:** `showWhatsNewDialog` shows `current` once (`app_update_seen_build` in prefs; a fresh install shows nothing).
- Release a client by bumping the pubspec build number, publishing to the store, then registering that build in the panel. Full detail, tests and open items: **docs/app-updates.md**.

---

## 🔊 Sound & Music (Phase 27)

31 effects (`client/assets/audio/sfx/*.wav`) and two loops (`music/menu.ogg`, `game.ogg`), all synthesised by `scripts/audio/build.py` (numpy + ffmpeg; plucked santur / bells / tonbak; effects in Shur on D, music in F major), so there is nothing to license or credit. `core/services/audio_service.dart` (`Sound`, `MusicTrack`, `AudioService`, the `Sfx.play` / `Sfx.music` facade, a no-op when unregistered) is started unawaited after `runApp`; match sounds come from the pure `soundsForTransition` (`features/game/audio/`). Two switches in ZProfile, both stored in `SharedPreferences`. **Music rewrite 2026-11-11** (the first pair, Shur on D at 76/108 bpm, sounded sad; four F-major candidates were written, two kept): `menu` 105 bpm swung 4/4 × 16 bars (36.6 s) and `game` 120 bpm 6/8 (Bandari lilt) × 24 bars (36 s), **F major** (chords I·IV·V, pentatonic hook, rising contours, short reverb, light pad; melody ≈ D4–C6, bass 117–175 Hz). F because Shur on D without the koron is exactly F major's notes, so the effects played over the music never clash (residual: E-koron in `long_word`, the 1320 Hz `tick`, masking of `key`/`tile_land`). `synth.SCALE_CENTS`/`TONIC` untouched; `music.py` has its own scale and knobs at the top (`MENU`/`GAME`, `LOUDNESS`, `*_PHRASES`, `MODE`). Same perceived loudness as before, `MusicTrack.volume` unchanged. **Checked by numbers only, never listened to.** A new sound = add it to `sfx.py`, the `Sound` enum, run `build.py`, wire it. **Reliability fix 2026-11-11** (effects dropped/late on a device; Android SoundPool keeps its `playing` flag after a clip ends, so a replay needs `stop()` first): all effects are preloaded at init, volume/rate/source are set once per voice, each play is `stop`+`resume`, the keyboard pitch is one voice per step (`KeyPitch`), the keyboard sounds skip the 25 ms debounce, early plays are queued, failures log at warning, debug builds print `[sfx] … call → started +N ms` timing lines. **Not auditioned, fix not yet verified on a device** (fallback if it still lags: `flutter_soloud ^4.1.7`). Full detail, trigger table and to-dos: **docs/audio.md**.

---

## 🔋 Power-up Reference

| Power-up | Effect | Solo/AI limit | Multiplayer limit | Guest? |
|---|---|---|---|---|
| **Hint** | Suggests a valid word for the required starting letter | Unlimited | 1 per match | 5 per session (free) |
| **Extra Time** | Adds 8s to current player's turn timer | Unlimited | 1 per match | ❌ Registered only |
| **Shield** | Auto-negates next loss-causing event. Fires before continue prompt. Does not stack. | 1 per game | 1 per match | ❌ Registered only |

**How a use is paid for (server-authoritative, `PowerupService.UseItem`):** owned inventory first; when the count is 0 it costs coins — Hint 10 · Extra Time 15 · Shield 20 (`config.PowerupPrice` / `GameConstants.powerupCostCoins`; Shield's price was not in the original spec). There is no separate shop yet, so inventory only grows via future rewards. The tile badge shows owned count, with the coin price beneath when it is 0. Solo/vs-AI apply the effect locally after the server call succeeds; multiplayer sends `use_powerup` over WS and the server answers `powerup_used` (with the caller's `coins`/`remaining`) or `powerup_rejected`. Guests: free Hint only; other tiles raise the register upsell.

**Freeze was removed (2026-11-10, SCORING_PLAN.md S1).** As built it was backwards (the tile said «انجماد حریف» but the server gave the *opponent's* next turn +5 s). Nobody could own one. The server answers an old app's `use_powerup freeze` with `powerup_rejected` (`unknown_powerup`) before `UseItem`, so nothing is charged.

Both players' inventories are visible at match start. Multiplayer limits enforced server-side — server rejects any second use regardless of client state.

---

## 🤖 AI Opponent

| Level | Response delay | Mistake rate | Min word length | Strategy |
|---|---|---|---|---|
| Easy | 3s | 25% | 3 | Random valid word |
| Medium | 1.5s | 10% | 4 | 30% trap-letter preference |
| Hard | 0.6s | 2% | 6 | 70% trap-letter preference; longest valid trap word when available |

**Ask before the AI (2026-11-14):** a player is never dropped into an AI game on their own. When the wait ends the app (`LobbyRepository.joinQueue` sends `ask_before_ai`) gets `no_opponent`, leaves the queue, and `LobbyScreen` shows `showLobbyAiOfferDialog` («می‌خوای با حریف هوشمند بازی کنی؟» · «آره، بازی کنیم» / «بی‌خیال»; state `LobbyNoOpponent`, `LobbyCubit.acceptAi`/`declineAi`). «آره» → `POST /match/ai` → the AI room; «بی‌خیال» or closing it → idle lobby. A request without `ask_before_ai` (old apps) still gets the AI room automatically. Tests: `service/matchmaking_ask_test.go`, `test/features/lobby/lobby_screen_test.dart` § no opponent; **not verified on a device**.

**Matchmaking fallback level (Phase 25 S4):** when the AI game starts the *server* picks the AI level from their current rating — < 1000 easy, 1000–1199 medium, ≥ 1200 hard (`config.FallbackAILevels`, `service.FallbackAIDifficulty`); a client-sent `difficulty` is ignored (so a fresh 1000 account meets medium). An AI-fallback game feeds XP and the daily streak only — not the rating, boards or `total_score` (`ws.Room.finalizeToDB`).

The matchmaking AI-fallback opponent is persisted as a single fixed user, `config.SystemAIUserID` (`00000000-0000-0000-0000-000000000001`, seeded by migration `004_ai_system_user`), with `match_players.is_ai = true`. It is never recorded in `player_stats`, the rating or the boards.

**Trap letters**: ژ ظ ث ذ ض — the five letters that the fewest `fa.txt` words start with (33–69 words each). ی is deliberately excluded (few words start with it, ~2.6k end with it). Trap preference applies only when at least one trap-ending word exists for the required starting letter; otherwise it falls back to random. Go: `config.AITrapLetters` + `engine.SelectAIWord` (rune-based); Flutter: `aiTrapLetters` in `core/services/ai_opponent.dart`. Keep both in sync. The table's "Min word length" is in letters, not bytes.

---

## 📅 Daily Streak

- Completing any game (solo, AI, multiplayer, or Daily Challenge) before midnight Iran time counts for that day.
- Missing a day resets the streak to 0.
- Tracked in `player_stats.daily_streak` and `player_stats.last_played_date`.
- `RecordGamePlayed(userID string, date time.Time)` called at every game end — updates streak, awards milestone coins, enqueues push notification.

| Milestone | Reward |
|---|---|
| 3 consecutive days | +30 coins |
| 7 consecutive days | +100 coins |
| 30 consecutive days | +500 coins |

Milestones repeat: next cycle is 60, 90, etc.

**At-risk notification**: streak ≥ 3, not played today, local time ≥ 20:00 → push *"Your [N]-day streak is at risk!"*

---

## 👥 Social Features

### Friend system
- Search by exact username. `POST /friends/request` → push notification to target.
- Accepted friendships are bidirectional (service checks both directions of the row).
- Friends tab on Leaderboard shows friends ranked by rating (§ Leaderboard).

### Friend challenges
- **Anyone can be challenged, friends or not (2026-12-13):** from the Friends tab / lobby card, or by tapping a name on a board (§ Leaderboard). Confirm the Classic challenge. `POST /challenges` rejects yourself (`400 self_challenge`) and the AI, banned or unfinished accounts (`404 player_not_found`). **One unanswered invitation per pair (2026-12-13), friends included:** while yours is pending (not accepted, declined or 24h old) the server returns it with `already_sent: true` and creates and pushes nothing (`ChallengeRepository.CreateUnlessPending`, advisory lock against a double send). `GET /friends` rows carry `invited`, which drives «دعوت شد» on the Friends tab and lobby card (there is no 5-minute timer any more); the app shows `challenge_already_sent` («قبلاً دعوتش کردی…») for a repeat from a board. A decline sends the challenger `friends_changed` (`challenge_declined`) so the button comes back. An older app just shows «چالش فرستاده شد». Go side **not tested** (no Go on the dev machine), **not verified on a device**, on prod (confirmed 2026-12-28). There is **no block or mute** for unwanted invitations.
- Record created with `expires_at = NOW() + 24h`. On accept: private match room (bypasses matchmaking queue). On decline: challenger notified (an expiry is silent since 2026-12-28). `ExpireOldChallenges` runs every 5 minutes. Accepting creates the private room immediately; any room still `waiting` for its second player after `config.RoomWaitTimeoutSec` (120s) is cancelled (`match_cancelled`, reason `opponent_unavailable`, no coins charged) and removed, so an offline/absent challenger never leaves the accepter waiting forever. **Challenger side:** the app-wide `ChallengeWatcher` (`core/services/challenge_watcher.dart`, started in `main()`) is driven by the user socket's `challenge_accepted` event (§ User event socket; it used to poll `GET /challenges/joinable` every 2 s), reads `/challenges/joinable` once per trigger and pushes `/game` into the room from any screen (skipped when already on `/game`). **Never joins a second room while a game is open (2026-11-14):** the guard used `routerDelegate.currentConfiguration.uri.path`, which ignores `push`ed routes (always `/home` during a game), so a second accepted challenge pulled the challenger out of the live match and both were lost. Use `isInGameRoute(router)` / `currentRoutePath(router)` (`core/router/current_route.dart`, reads the last match) for any "which screen am I on" check, never `uri.path`. The skipped challenge stays joinable until its room times out (120 s); the watcher joins it after the first game if it is still waiting. Test: `test/core/router/current_route_test.dart`; **not verified on a device**. FCM push delivery is still unwired (the socket covers the foreground). While a multiplayer room waits for the second player, `GameScreen` puts `ZWaitOpponentGate` (`features/game/view/widgets/z_wait_opponent_gate.dart`) in front of the match; it draws `ZWaitOpponentView` (`z_wait_opponent.dart`, canvas `ZWaitOpp`, pages 22a–22d, built 2026-11-15) with three looks: **waiting** (`GameLoading`/`GameInitial`, hidden for `roomWaitRevealDelay`, ring counts down `roomWaitTimeoutSec`, coral for the last `roomWaitLateSeconds` 10 s), **found** («حریفت اومد!»: `game_start` arrived while the screen was up; stays `roomFoundHold` 1.2 s or until «شروع بازی», then the match opens; a match that starts inside the reveal delay skips it) and **timeout** (the countdown hit 0 → «کمی دیگه صبر کن» restarts the local countdown, or the server cancelled the room: `GameError.opponentUnavailable`, no wait-more button, copy says the game was cancelled and no coins were taken). The ✕ and «بی‌خیال» leave the room; the ✕ is inert in the found state. The ring is the shared `ZCountdownRing` (`core/widgets/z_countdown_ring.dart`, also ZOppDeciding's). Opponent name comes from `GameRouteArgs.opponentName`, replaced by the server's name at `game_start`; the canvas' «سطح N» rows are dropped (no level is known while waiting). Tests: `test/features/game/z_wait_opponent_test.dart`, goldens `z_wait_opponent_golden_test.dart` (22aL/bL/cL/dL + dark, compared with a headless-Chrome render of the canvas markup: rows within 1 px; remaining diff is text anti-aliasing and the background scene); **not verified on a device**. `/challenges/joinable` rows include `challenged_username`. The challenge stays valid for the full 24h regardless of the sender's presence.

### Result share (story image)
«اشتراک‌گذاری» (ZOver, ZDailyAfter) shares a **9:16 PNG story card** (1080×1920), not text. `ShareStoryCard` (`features/share/view/share_story_card.dart`, 360×640 grid, always the light theme, no animation/network images): wordmark, mascot (sad only when `iWon == false`), heading («برنده شدم!» / «نتیجهٔ من» / «چالش روزانهٔ N»), score, the last 4 chain words as chunky pills, and — signed-in only — a block «با کد دعوت من ثبت‌نام کن و سکهٔ هدیه بگیر» with the player's referral code (`GET /referral/me` via `AuthCubit.fetchMyReferralCode`, 4 s timeout; guests / a failed fetch get the card without the block and the line «بازی زنجیرهٔ کلمه‌ها»). **No install link** (decision 2026-10-31; no real store URL exists yet). Bottom margin 72 / top 48 keep the content clear of Instagram's story UI. `ShareImageRenderer` (`core/services/share_image_renderer.dart`) mounts the card in the root overlay off-screen, captures a `RepaintBoundary` at pixel ratio 3 and writes it to the temp dir (`path_provider`, now a direct dependency); `ShareService.shareMatch(context, …)` / `shareDaily(context, result)` then call `Share.shareXFiles` with a Persian caption that also carries the code as text (so it can be copied). If rendering fails the old text share is the fallback. **Fixed 2026-12-29:** the renderer read `debugNeedsPaint`, which throws in every release build, so released Android apps have always shared the text, never the image (needs an app release; the image was seen in a web release build, not on a phone). On the web see docs/web.md § Sharing a result. `shareInvite` (Profile/Friends) is still text. Tests: `test/features/share/share_story_card_test.dart` (renders a real 1080×1920 PNG; set `SHARE_CARD_OUT=<dir>` to also write the PNGs for eyeballing). **Not verified on a device** (share sheet, fonts in the release build).
The old text share card (`WordChain Daily #N … Play at wordchain.app`) is gone. Day N = days since `GAME_EPOCH_DATE`, 1-indexed. Each day's `daily_challenges` row (seed + start letter) is auto-generated by a scheduler job (every 5 min it makes sure today's and tomorrow's rows exist; the start letter comes from `engine/daily_letter.go`). `share_service.dart` → `shareDaily(context, DailyChallengeResult)` (story card above).

---

## 🔔 Push Notifications

All sent via FCM HTTP v1 API. Tokens registered at login (with the OS permission state, see § Admin Notifications), deregistered at logout. Admin-composed pushes/in-app messages: § Admin Notifications.

**Push text is Persian** (server-composed title/body; numbers via `faNum` in `service/notification.go`). The table below lists the triggers in English for reference only — the actual strings live at each `SendToUser` call site and in `service/daily_push.go`. The foreground toast (`main.dart`) shows the push title+body as-is, so any new push must be written in Persian.

| Trigger | Message |
|---|---|
| Midday push (12:30 Iran time, at most one per device) | last night's unclaimed daily / weekly prizes («دیروز ۷۰ سکه بردی، …») and/or «چالش امروز آماده‌ست!» |
| Streak at risk (20:00 local, streak ≥ 3) | "Your [N]-day streak is at risk!" |
| Streak milestone | "[N]-day streak! You've earned [coins] coins." |
| Friend request | "[Username] wants to be your friend." |
| Friend challenge received | "[Username] challenged you to a [Mode] match!" |
| Friend challenge response | Accepted / declined message |
| Match found | "Opponent found! Your match is ready." |

**Backend**: `internal/service/notification.go` — `SendToUser(userID, title, body)`.
**Midday push (2026-12-28, server only, on prod since 2026-12-29):** the daily reminder and the daily / weekly prize news are no longer pushed at midnight (tournament events can still push at night). The «چالش منقضی شد» push was removed the same day: an expired invitation is silent. The challenge, the prizes and the weekly reset still run at Iran midnight, but the news waits for `config.DailyPushHour/Minute` (12:30, a guess, not measured; sent up to `DailyPushWindow` 1 h late if the server was down). `NotificationService.SendDailyPush` (`service/daily_push.go`, targets from `NotificationRepository.GetDailyPushTargets`) merges everything into one message: prizes already claimed are left out, and a player who has played any of today's challenges and has no prize gets nothing. Once per day via the Redis key `notif:daily_challenge:<date>` (the old midnight key on purpose, so the deploy day is not pushed twice). Go tests pass incl. real Postgres; no real push was sent.
**Scheduler** (1-min ticker): 12:30 midday push · 20:00 streak-at-risk check · every-5-min challenge expiry · Saturday 00:00 weekly reset (end of Friday).
**Flutter**: `notification_service.dart` — FCM permission request, token registration, foreground banners, payload stream for deep-link routing (`/daily`, `/friends`).

---

## 📣 Admin Notifications

Panel page `/admin/notifications` sends a push (FCM), an in-app message, or both to everyone, a segment, or chosen users (role ≥ operator, audit `notification.send`). Pushes go only to devices with permission `granted`/`unknown` (`device_tokens.permission`, migration 017, reported by the app on every resume); push while FCM is unconfigured is refused (`409 fcm_not_configured`). Player side: `GET /inbox`, `POST /inbox/:id/read`; messages appear on `/messages`. Routes are whitelisted in `config.NotifRoutes`. A push actually arriving on a device is **not verified**. Full detail: **docs/admin-notifications.md**.

## 📈 Product Analytics (admin stage A8)

Self-hosted behaviour events + retention (no Firebase Analytics, no ClickHouse); panel page `/admin/analytics`. Plan: **ANALYTICS_PLAN.md**; full detail: **docs/product-analytics.md**.
- Client `AnalyticsService.trackEvent(AnalyticsEvent.x, {props})` writes to Drift `local_analytics_events`; `flush()` uploads to the public `POST /analytics/events` (never during `/game`). Identity is a random `install_id`; the server stamps `user_id` from the JWT, never from the body.
- Event names are a fixed vocabulary — adding one means touching **three** places: Dart `AnalyticsEvent`, Go `service.AnalyticsEventNames`, and the panel's `lib/analytics.ts` `EVENT_LABEL` (pinned by a test). **No phone, free text or word contents in props.**
- Storage: monthly-partitioned `analytics_events` (unique on `(client_event_id, ts)`), rollups per Iran day kept forever, raw rows 6 months; the scheduler maintains partitions and rollups.
- Not built: a user opt-out switch (the privacy page says so honestly — update it when one ships).

## 📝 Word Suggestions (Phase 24)

Players report missing words (and flag bad AI words); an admin approves in the panel («پیشنهاد کلمات», `/admin/content/words`); approved words reach every mode without an app release. Reward 25 coins (`config.CoinWordSuggestion`) for the earliest signed-in reporter of an approved `add`; guests may report but earn nothing; no reward for removals. Reported words are removed in the panel with one confirmation, also in bulk (2026-12-29, server + panel, on prod the same day; docs/word-suggestions.md). 24a (backend + panel) is on prod; 24b (Flutter) is built but **not verified on a device**.
- Go: `fa.txt` is the immutable base; an atomic overlay (`engine.ApplyOverrides`, loaded from `dictionary_overrides`) holds added/removed/AI-blocked words and every validator honours it. Single server instance assumed.
- API: `POST /words/suggestions` (public, optional Bearer; guests send the analytics `install_id`), `GET /words/suggestions/mine`, `GET /dictionary/delta?since=N`; admin routes under `/admin/words/*` and `/admin/dictionary/*` (audited).
- Client: `DictionaryDeltaService` applies the cached delta at start and refreshes on resume; reporting UI lives in `features/words/` (ZOver pill, flag dialog, missing-word toast in lives modes, Profile card, «پیشنهادهای من»).
- Fold approved words into `fa.txt` at release with `bash scripts/sync_dictionary.sh [--dry-run]`, review `git diff`, redeploy, ship a client build.
- Full detail, tests, goldens and to-dos: **docs/word-suggestions.md**.

## 📜 Legal Pages — Terms & Privacy

Public pages `https://amirabbasataei.ir/terms` and `/privacy` (required by Bazaar/Myket), embedded in the Go binary (`backend/internal/legal`, `handler/legal.go`; content in `legal/templates/*.html`, strict CSP — no inline styles or scripts). **The text is an unreviewed draft** (lawyer-review list in the docs). When the text changes materially bump `Version` + date in `legal/legal.go` (current 1.12, 2027-01-01, live the same day — v1.12: we note whether an account was made in the Android app, on the web or in Eitaa; v1.11: what an Eitaa player's account stores (the numeric Eitaa id only) and what Eitaa sees, and the 7 gift days are for a verified phone, not for every new account; v1.10: bots in group rooms: no fee, no prize, how prizes are split then; v1.9: messages subscribers write in group rooms are stored and visible to admins; v1.8: waiting rooms are kept for up to 24 h after the last player joined, and room news is pushed; v1.7: group rooms (what is stored, who sees what, fees and prizes) and preset messages are free for everyone; v1.6: everyone is on the all-time board with wins and losses from signup, and any player can invite you to a game; v1.5: friends can also see that you are in a 1v1 match («در حال بازی»); v1.4: friends can see whether your app is open (presence dot); v1.3: accounts need only a username, the phone is optional until a purchase; v1.2: chat messages are stored and visible to admins), and keep the claims true (analytics disclosure, third parties, no in-app account deletion, Bazaar payments). Client links via `LegalLinks` / `openLegalDoc` (login sentence and two ZProfile buttons). Full detail: **docs/legal-pages.md**.

## 🎓 Tutorial

**Removed — no tutorial.** Product decision (Phase 17): the first-time tutorial was dropped. `tutorial_screen.dart`, the `/tutorial` route, the `tutorial_completed` first-launch redirect, and Profile → Help "replay tutorial" were deleted in `fa5811d`. Do not rebuild it.

---

## 🏆 Leaderboard & Weekly Reset

**Since Phase 25 S2 every board ranks the Elo skill rating «جام»** (SCORING_PLAN.md § S2). Word points no longer rank anything: they stay the match score, XP, the Daily Challenge score and `player_stats.total_score` (lifetime 1v1 word points, no longer shown in the app (2026-11-10: it is nearly the same number as XP); still fed by `ws.Room` → `LeaderboardService.AddTotalScore` and returned by `GET /profile/stats`).

- **Rating** (`service/rating.go`, `repository/rating.go`, `config.Rating*`): Elo, start 1000, floor 0, `E = 1/(1+10^((Rb−Ra)/400))`, `Δ = round(K × (S − E))`, K 32 for a player's first 30 rated games then 16 (each player's own K, both from the pre-match ratings). **Rated:** 1v1 human vs human, queue *and* friend challenges; forfeit, declined continue and disconnect are losses. **Unrated:** AI-fallback rooms, draws, cancelled rooms. **Pair cap:** only the first 3 rated games per pair per Iran day count (`config.RatingPairCapPerDay`); later ones change nothing, write no history and are not counted in `rated_games`. `RatingService.ApplyMatchResult` runs one transaction (ensure + `FOR UPDATE` both `player_stats` rows in id order, replay check via `rating_history`, pair count, insert both history rows, update rating / `rated_games` / `peak_rating`); a replay returns the stored result and feeds nothing again. Called from `ws.Room.afterGame` (off the room lock, after `game_over`, which is why the result is a follow-up `rating_update` event; the connections are closed only after it is queued). Everyone starts at 1000, no backfill.
- **Weekly («این هفته», `type=global`):** Redis zset `leaderboard:weekly:rating` (net Δ of the week's rated games, negative allowed) + hashes `leaderboard:weekly:wins` (tie-break) and `leaderboard:weekly:games` (eligibility), fed only by a *newly applied* rated game (`LeaderboardService.RecordRatedGame`). Order: net Δ, then wins, then user id. Rows carry `score` (net Δ), `wins`, `games`. Banned players are dropped on read (kept in Redis). The old `leaderboard:global:weekly` key is no longer written.
- **All-time («همیشه», `type=alltime`):** **every registered player** (`users.signed_up_at` set), with or without a game — no minimum since 2026-12-13 (no `player_stats` row = 1000, 0 games). Rating DESC (ties: more rated games, older account); banned + AI excluded in SQL. Rows: `score` = rating, `games` = rated games, `wins` (`rating_history` joined to `matches.winner_id`), `losses` = games − wins. A new 1000 player therefore ranks above anyone who has dropped below 1000. The admin panel's all-time board is the same list.
- **Friends (`type=friends`):** the caller + accepted, non-banned friends by rating (no stats row = 1000); `player_rank` is now the caller's place **among friends** (fixes todo.md 2.13 for this board).
- **Response:** `{entries, player_rank, player_score, player_games, player_avatar_id}` (+ `player_wins` on the weekly and all-time boards, `player_losses` on the all-time board). `player_rank` 0 = not on that board (no rated game this week; on all-time only a banned account); `player_score` is still the weekly Δ or the rating. The weekly rank of the caller counts banned players above them (as before S2).
- **Client:** ZBoard is a pushed page (`/leaderboard`, opened by Home's «جدول» button and old pushes; back button, loads each time it opens) with four tabs, from the right «همیشه» (**the default**) · «این هفته» · «چالش» · «دوستان» (``BoardTab`` order). All-time rows, podium and own row show games · wins · losses; since 2026-12-16 the weekly rows and podium do too (the weekly losses are games − wins on the client, draws are unrated; its own row still shows the prize progress; not verified on a device, weekly goldens not regenerated). «این هفته» (`type=global`, net جام of the week), «چالش» (`GET /daily/leaderboard?variant=N`, word points, sub-tabs per Daily type), «همیشه» (`type=alltime`, rating) and «دوستان» (`type=friends`). Thresholds are mirrored in `GameConstants` (`weeklyMinRatedGames` 5, `ratingPairCapPerDay` 3, `ratingStart` 1000). The «جام» also shows on ZOver (1v1: `ZOverRatingCard`, fed by the WS `rating_update`), the ZVersus pill and ZProfile (`ProfileRatingCard`). Full client detail: **docs/rating-client.md**.
- **Tap a player → challenge or friend request (2026-12-13):** on every board list (rows and podium, also the pushed «جدول امروز») a tap on another player opens `FriendRequestDialog` (`features/friends/view/friend_request_dialog.dart`; `promptPlayerActions` = dialog → `sendChallenge` or `sendFriendRequest` → `ZToast`; a coin shortfall opens `showInsufficientCoinsDialog`). «دعوت به بازی» (one tap, the dialog states the entry fee) sits beside «درخواست دوستی»; on the friends board only the challenge is offered. Your own row is not tappable. Hook is `boardEntryTap` in `board_parts.dart`. Tests in `z_board_screen_test.dart`; the Go side **was not run** (no Go on the dev machine), **not verified on a device**, on prod (confirmed 2026-12-28) (needs a client build; an old server answers a stranger challenge with `not_friends`).
- **Admin panel (read-only):** the user page shows rating/peak/rated games, the match detail shows each player's «جام ±N», the leaderboards page shows the weekly Δ and all-time rating.

**Weekly reset (Saturday 00:00 Iran time = end of Friday, the Iranian week):**
1. Read up to `config.WeeklyPrizeScanLimit` (200) weekly rows; the prizes go to the first 3 **eligible** players in board order — net Δ > 0 and ≥ `config.WeeklyMinRatedGames` (5) rated games that week — ranked 1–3 among the eligible (`service.WeeklyPrizeWinners`) → insert `weekly_leaderboard_rewards` (idempotent)
2. Award coins: 1st →500, 2nd →300, 3rd →100 (claimable inbox rewards)
3. Rewarded users hear of it in Saturday's 12:30 push (§ Push Notifications), not at midnight
4. Delete the three weekly keys **and the legacy `leaderboard:global:weekly` key, unpaid** (S2+S3 were deployed mid-week on 2026-11-11, so the first reset after that dropped a few days of legacy points, accepted with ~20 users)

---

## 🧪 Testing Strategy

Tests written **inside the phase that introduces the code**.

**Backend (Go):** Unit tests for `engine/`, `service/`, `scheduler/`. Repository tests use a real Postgres: `testutil.NewPostgres` creates a fresh migrated database on the server named by `TEST_DATABASE_URL` (locally `postgres://wordchain:wordchain@localhost:5433/wordchain?sslmode=disable`, port 5433 per `docker-compose.override.yml`) and skips when it is unset — `testcontainers-go` is not a dependency. Handler tests use `httptest` with stubbed service. WS tests use `httptest.Server` with real client. Target ≥ 70% coverage on `engine/` and `service/`.

**Flutter:** Widget tests for each screen's primary states. Bloc/Cubit tests via `bloc_test`. Golden tests for `WordChainList` and `TimerBar`. Mock `DictionaryService`, `WebSocketService`, `NotificationService` — do not load the real wordlist.

---

## 🔁 Session Workflow

1. Read **CLAUDE.md** (specs, rules)
2. State the phase: *"Implement Phase N — [title]"*
3. Update the CLAUDE.md status table
4. Commit before starting the next phase

---

## 🛠️ Developer Commands & Environment

```bash
# Backend (run from backend/)
go run ./cmd/server                 # start (reads backend/.env — not the repo root)
go test ./internal/...              # all tests
docker-compose up                   # app + postgres:16 + redis:7

# Flutter (run from client/)
flutter run                         # Tapsell zone id is built in (see Ads note below)
dart run build_runner build         # regenerate Drift .g.dart files (gitignored)
flutter build web --release --no-web-resources-cdn --base-href /app/ --dart-define=API_BASE_URL=https://zanjirgame.ir   # docs/web.md; to ship: scripts/deploy_web.sh
bash ../scripts/build_eitaa.sh   # the Eitaa mini app, into build/eitaa (docs/eitaa.md)
flutter analyze
flutter test
```

- **Production host since 2027-01-02: `root@62.3.41.239`, SSH port 41022, ParsPack, Iran** (Ubuntu 26.04, 1 vCPU, 2 GB RAM + 2 GB swap), so that players can play while Iran is cut off from the international internet. Ham-Ketab (`varaqa.ir`) and harraf stayed on the old host in Germany, `185.110.191.158`, where Zanjir's app is stopped and nginx only forwards late visitors: **never start or deploy Zanjir there** (stale database, duplicate pushes; the scripts refuse it). SSH from abroad is slow and stalls, so scripts take host, port and `ship_file` from `scripts/lib_host.sh`. What stops in a cut (push, certificate renewal, deploying from abroad): docs/server-runbook.md. **Push during a cut (2027-01-02):** `deploy/push-proxy/` (Xray as `push-proxy` in the site's compose, off by default, switched by `.env`) sends only `*.googleapis.com` through the owner's VLESS server; tested locally, not yet installed on prod. Layout, port map, adding a site, HTTPS, backups and recovery: **`docs/server-runbook.md`**; design/history: `docs/server-plan.md`. Everything server-side comes from `deploy/` in this repo: `deploy/host/` → `/opt/infra` (shared PostGIS Postgres `infra-postgres`, nginx shared config + per-site files, systemd timers, `new-site` / `site-https` / `site-db` / `pg-backup` / `pg-restore-test` / `arvan-ips-refresh`), applied with `bash scripts/host_sync.sh`; `deploy/sites/wordchain/compose.yml` → `/opt/wordchain/compose.yml` (app + Redis; DB = database/role `wordchain` on the shared Postgres, host `postgres` on the external `infra` network). Secrets only in root-only `/opt/*/.env` (all rotated 2026-10-11) and `/opt/wordchain/secrets/fcm-service-account.json`. Only nginx is public: `https://amirabbasataei.ir` and `https://zanjirgame.ir` (straight to the host, no CDN; certificates on the host, renewal dry run passed 2027-01-02; plain `http://` is 301-redirected to https by the origin's :80 server, ACME exempt) (the legacy `:8080` listener was removed 2026-10-13 — no installed clients remain); the app binds `127.0.0.1:18080`; unknown hosts are dropped; ufw allows 22/41022/80/443; SSH is key-only. Nightly backups (`/var/backups/infra`, 7 daily + 4 weekly, weekly restore test). **Web version: `bash scripts/deploy_web.sh`**, the Eitaa mini app: the same with `--eitaa` (docs/web-deploy.md, docs/eitaa.md; never through `host_sync.sh`, which rewrites every site's nginx files). **Redeploy: `bash scripts/deploy_backend.sh`** (`--dry-run`, `--logs`): builds the panel and a `linux/amd64` image **locally**, sends it with `ship_file` in small verified pieces, sets `APP_IMAGE` in `/opt/wordchain/.env`, `docker compose up -d app`, polls `/health`; the server never builds images (that hung the old rsync+build deploy). **Client:** `DioClient.baseUrl` defaults to `https://amirabbasataei.ir` (WS (`wss://`) and avatar URLs derive from it; `--dart-define=API_BASE_URL=http://10.0.2.2:8080` for a local backend); Android cleartext is allowed only in the debug manifest (local dev backend); release builds are HTTPS-only.
- Migrations are embedded via `io/fs` (`backend/migrations/embed.go`) and auto-run at server startup. Current set: `001_init`, `002_friend_challenge_room`, `003_phone_auth_referral` (drops email/password, adds phone/OTP/referral columns), `004_ai_system_user`, `005_daily_retries`, `006_referral_rewards` (superseded by `007_inbox_rewards`), `008_total_score` (adds `player_stats.total_score` for the all-time board), `009_xp` (adds `player_stats.xp` for profile levels), `010_premium_perks` (adds `users.premium_until` + `users.avatar_id`), `011_perks_catalog` (`taunts` + `avatars` tables; seeds the 9 taunts, avatars are uploaded with `scripts/perks_admin.sh seed`), `012_admin` (`admin_users` + `admin_audit_log`), `013_user_ban` (`users.banned_at` + `ban_reason`), `014_analytics` (partitioned `analytics_events` + `analytics_installs` + `analytics_daily_*` rollups), `015_word_suggestions` (`word_suggestions`, `word_suggestion_reports`, `dictionary_overrides`), `016_app_settings` (`app_settings` key/value; first key `otp_sms_enabled`), `017_admin_notifications` (`device_tokens.permission`, `notification_campaigns`, `inbox_messages`), `018_store_purchases` (`store_purchases`, Bazaar purchase ledger), `019_rating` (`player_stats.rating`/`rated_games`/`peak_rating` + `rating_history`, Phase 25 S2), `020_daily_variants` (`variant` in the keys of `daily_challenge_attempts` and `daily_retries`, Phase 26), `021_player_messages` (`player_messages` + the seeded signup-gift campaign), `022_username_accounts` (`users.phone` nullable, `users.signed_up_at` + a trigger that mirrors `phone_verified_at` into it), `023_phone_reminder_message` (the seeded «register your phone» campaign), `024_app_releases` (`app_releases`: per-build version name, changelog, mandatory flag, Phase 29), `025_league` (league editions/entries/matches/prizes, Phase 30), `026_league_toman_paid` (`league_prizes.toman_paid_at/by`), `027_league_data_prize` (the champion's prize is a data package in GB, not a Toman top-up; columns renamed to `prize_champion_data_gb`, `data_gb`, `data_paid_at/by`), `028_tournament_sizes` (the `league_*` tables renamed `tournament_*`; capacity 4–256, seats/rounds/match index widened; inbox reward kind `tournament_prize`), `029_party` (`party_matches`, `party_match_players`, Phase 31), `030_signup_promo_messages` (the seeded tournament and group-rooms signup messages), `031_more_taunts` (21 more preset taunts; on prod, where the operators have since edited the catalogue in the panel), `032_party_bots` (`party_matches.bots`, Phase 31), `033_eitaa_accounts` (`users.eitaa_id`, Phase 33; on prod, not on `dev`), `034_signup_source` (`users.signup_source`: `android` / `web` / `eitaa`, backfilled; on prod, not on `dev`).
- **Ads (Tapsell Mediation, Android only):** the app key is a manifest placeholder in `client/android/app/build.gradle.kts`; the rewarded zone id is the built-in `defaultValue` of `AdZones.rewarded` in `core/services/ad_service.dart`, so a plain `flutter run` / `flutter build apk --split-per-abi` has ads (a zone id is shipped inside the APK anyway, not a secret). `--dart-define=TAPSELL_REWARDED_ZONE=…` (or `--dart-define-from-file=tapsell.json`, still gitignored) overrides it; an empty override disables ads. Policy: only player-initiated rewarded ads — no interstitials and no banners (the Tapsell banner is a native overlay that leaked across screens and covered `ZBottomNav`; removed).

---

## 🚧 Open Issues & Follow-ups

Tracked in detail in REDESIGN_PLAN.md; listed here so they aren't lost. 

**Phase 17 placeholders (canvas UI rendered, no backend yet — never fake client-side):**
- **Best-of-5 rounds** (ZVersus) — the static «دست ۱ از ۵» indicator was removed (it was a placeholder with no backend); needs new WS round events + server round state + match-level winner rule before re-adding.
- **Multiplayer lives** — not built (see Lives).
- **Badges** (ZProfile) — only tournament badges exist (§ Phase 30, `ProfileBadgesRow` under the name). The canvas's general badges row (achievements) is still not drawn: nothing backs it.
- **Levels** (ZProfile) — implemented: `player_stats.xp` is credited with each game's score at game end (`GameService.AddXP`: solo/AI/daily via `CreateSoloGame`, multiplayer via `ws.Room` `XPSvc`). Curve in `config.XPForLevel`/`LevelFromXP` (step to level L+1 = 1000×L); `GET /profile/stats` returns `xp`, `level`, `xp_in_level`, `xp_for_next`. Level titles live in `GameConstants.levelTitles`. Counts from migration 009 onward (no backfill); guests have no level. **Wording (2026-11-10):** the level bar, home chip and the ZOver reward chip call XP «تجربه»; «امتیاز» now only means the points a game scores (so the three numbers are: امتیاز = this game, تجربه = the sum that builds the level, جام = the 1v1 rating).
- **Typing indicator** (ZVersus) — not built; needs a new WS event.

**Known bugs / gaps (pre-existing, flagged not fixed):**
- **Solo «continue with coins» spends a local mock balance** (`MockMonetizationService`, 100 coins per launch), not the server balance (`z_over_screen.dart` `_handleContinue`) — free in practice and ignores purchased coins; needs a server spend endpoint.
- **Longest word is the player's own words only.** vs-AI chains are shared, so `longestOwnWord` (`core/services/ai_opponent.dart`; player = even indices) feeds local stats and `SyncService` uploads it as `longest_word` on `POST /game/solo`; the server honours it only if it appears in `word_chain` (older clients fall back to the whole chain). Values stored before this fix (an AI word) are never lowered — `player_stats.longest_word` / local `LocalPlayerStats.longestWord` only grow; reset by hand if needed.
- `test/core/widgets/shared_widgets_golden_test.dart` (light + dark) fails on a clean checkout too (1.05% pixel diff) — verified with `AvatarTile` reverted to HEAD; unrelated to Phase 22.
- **Fixed:** the iOS-simulator blank white screen. Cause: `NotificationService.init()` awaited `FirebaseMessaging.getInitialMessage()` before `runApp`; without `GoogleService-Info.plist`/APNs it never completes (hangs, doesn't throw, so the `try/catch` didn't help). Now `main.dart` runs Firebase setup in the background (`_initFirebase()`, unawaited, after `runApp`) and `getInitialMessage()` has a 3s timeout. Rule: Firebase/push calls must never gate the first frame. Push itself still doesn't work on iOS until `GoogleService-Info.plist` + an APNs key are added.
- ZProfile draws «صدا» and «موسیقی» switches since 2026-11-11 (Phase 27, real settings). The canvas's «لرزش» (haptics are unconditional, no setting) and «یادآور» (no reminder is scheduled) are still not drawn; add them back only together with a real setting.
- **`player_stats.wins` and `best_match_streak` are never written** (the server's only stats writers are `IncrementMatchStats` — `total_matches` + `longest_word`, solo/AI/daily uploads only — and `RecordGamePlayed`/`AddXP`), and local `wins` is never incremented, so a «برد» stat would always read 0 and ZProfile shows none. «بلندترین زنجیر» is the local `bestMatchStreak` (max of local chain length and the server's 0). `total_matches` does not count 1v1 games. `GET /profile/stats` sends no coin balance (the coin pill reads `AuthCubit.coins`).
- Kavenegar SMS delivery: client implemented against the Lookup docs and tested against a fake server; no real handset send yet (see § OTP delivery & the SMS switch). Dev bypass `1111` is the admin-panel switch.
- **FCM / push:** Firebase project `zanjir-269aa`; `main.dart` initialises Firebase in the background and registers the token while signed in (Firebase/push calls must never gate the first frame). The OS permission is asked once from the Friends tab behind an explainer dialog; the Profile «اعلان‌ها» switch is an in-app opt-out. Foreground pushes show as an info `ZToast` (never on `/game` — they go to `MessagesCubit.addMissed` instead). Server delivery needs `backend/secrets/fcm-service-account.json` (gitignored); without it sends are logged no-ops, and in Iran the local Docker container cannot reach Google. Automatic pushes carry no `data.route` yet; iOS still needs `GoogleService-Info.plist` + an APNs key. Full detail: **docs/push-fcm.md**.
## ⚠️ Important Notes for Claude Code

- **After any backend change, rebuild and restart the backend** (locally it runs in Docker: `cd backend && docker compose up -d --build app`; production: `bash scripts/deploy_backend.sh`) and **always update CLAUDE.md** .

- **Read REDESIGN_PLAN.md too while Phase 17 is in progress.** Record each stage's outcome, decisions, and flagged issues there.
- **Verify on-device.** Phase 17 found multiple bugs that only a live run exposed (Stage 4 multiplayer was non-functional end-to-end despite passing analysis). Don't mark a stage complete from `flutter analyze`/tests alone.
- **Never implement outside the current phase's scope.** Flag missing items from prior phases without silently fixing them.
- **Always check previous phases' output** before writing code that depends on it (verify actual method signatures).
- **Dictionary is dual:** `fa.txt` lives in both `backend/internal/engine/data/` and `client/assets/words/`. Keep them byte-identical. Admin-approved words/removals live in the runtime overlay (`dictionary_overrides`), not in these files, until folded in at release (§ Word Suggestions).
- **Persian text is multi-byte.** Never index or measure a Persian string by bytes in Go (`w[0]`, `w[len(w)-1]`, `len(w)`). Use `engine.LastLetter`/`firstLetter` and `utf8.RuneCountInString`. Four separate byte-vs-rune bugs have been fixed so far (WS next letter, scorer, AI word picker, longest word).
- **Never require login to start a solo or vs-AI game.** Guest mode is first-class.
- **Local DB is the source of truth for solo/AI games.** The backend is never called during an active solo or AI game.
- **Daily Challenge never appears in the multiplayer lobby.**
- **Power-up limits in multiplayer are enforced server-side.** Server rejects any second use regardless of client state.
- **Do not hardcode game tuning values.** Read from `config.go` (Go) and `GameConfig` constant (Flutter).
- Local dev ports: backend 8080, Postgres 5432, Redis 6379.

---

## 📎 Appendix: Environment Variables

| Variable | Required | Example | Notes |
|---|---|---|---|
| `PORT` | yes | `8080` | HTTP port |
| `DATABASE_URL` | yes | `postgres://user:pass@localhost:5432/wordchain?sslmode=disable` | |
| `REDIS_URL` | yes | `redis://localhost:6379/0` | |
| `JWT_SECRET` | yes | (random 32+ bytes) | HS256 signing secret |
| `JWT_ACCESS_TTL` | no | `15m` | Default 15 minutes |
| `JWT_REFRESH_TTL` | no | `720h` | Default 30 days |
| `LOG_LEVEL` | no | `info` | debug / info / warn / error |
| `ENV` | no | `dev` | dev / prod — controls log format |
| `CORS_ORIGINS` | no | `http://localhost:*` | Comma-separated |
| `FCM_PROJECT_ID` | yes | `wordchain-prod` | Firebase project ID |
| `FCM_SERVICE_ACCOUNT_JSON` | yes | (path or inline JSON) | Service account for FCM auth |
| `GAME_EPOCH_DATE` | no | `2025-01-01` | Day #1 for Daily Challenge numbering |
| `KAVENEGAR_API_KEY` | no | (Kavenegar panel API key) | OTP SMS delivery, **prod only** (ignored unless `ENV=prod`). Empty = dev no-op (logs instead of sending; `1111` accepted) |
| `KAVENEGAR_OTP_TEMPLATE` | no | `zanjir` | Verify Lookup template name (default in code: `wordchain-otp`), approved in the Kavenegar panel, uses `%token` |
| `OTP_CODE_TTL` | no | `2m` | OTP code expiry |
| `OTP_RESEND_COOLDOWN` | no | `120s` | Minimum time between OTP sends to the same phone |
| `ADMIN_API_KEY` | no | (random 32+ chars) | Script access to `/api/v1/admin/*` via `X-Admin-Key` (acts as owner, audit actor `script`). With no key **and** no admin user the routes return 404 |
| `BAZAAR_PACKAGE_NAME` / `BAZAAR_RSA_PUBLIC_KEY` | no | (public RSA key from the Bazaar panel) | Purchase receipt verification; payments answer `503` until the key is set — § Cafe Bazaar billing |
| `EITAA_APP_TOKEN` | no | (from «برنامک من» in Eitaa) | Checks sign-ins from the Eitaa mini app; `POST /auth/eitaa` answers `503` until it is set; also sends the welcome message (`ENV=prod` only) — docs/eitaa.md |
| `ADMIN_SESSION_TTL` | no | `2h` | Idle timeout of an admin panel session (sliding; the absolute cap is a fixed 12h) |
| `ADMIN_IP_ALLOWLIST` | no | `203.0.113.7,10.0.0.0/8` | Comma-separated IPs/CIDRs allowed to reach `/api/v1/admin/*`; others get 404. Empty = unrestricted. Uses gin `ClientIP()`, so it is only as trustworthy as the proxy's forwarding headers |

---

## 📎 Appendix: Dictionary

`fa.txt` is the only word data: ~24k curated Persian words, one per line, in `backend/internal/engine/data/` and `client/assets/words/` (byte-identical). **Decision (2026-10-09): the curated list is final — never restore the 162k list.** Policy: infinitives and bare past forms in, personal conjugations/plurals/imperatives out, no words ending in ء, no foreign first names. Two-letter words (minimum length is 2) were reviewed by hand and gaps are expected; the word-suggestion loop covers them. Trap letters (ژ ظ ث ذ ض) are the rarest word starts. History and the full policy: **docs/dictionary.md**.
