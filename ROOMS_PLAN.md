# ROOMS_PLAN.md — Group rooms «اتاق» (Phase 31)

Status: **P0 (design) approved by the owner, P1 (rules engine), P2 (rooms on the server), P3 (client data and state) and P4 (screens wired) done, 2026-12-14, played by the owner on three emulators (not on a physical phone); P5 (admin panel) done 2026-12-15, Go and panel tests green; P6 not started**. Decisions below were agreed with the owner in chat on 2026-12-14.

Player-facing name: **«اتاق»**. Code name: **party** (`internal/party`, `features/party/`), so it never gets confused with the 1v1 `ws.Room`.

---

## 0. Non-negotiables: the current app must keep working

The update ships as an **optional** release (Phase 29). Players who never update, and players who update but never open a room, must see no change and no error.

1. **The 1v1 engine is not touched.** `internal/ws` (`Room`, `Hub`, `Client`, `tournament.go`) gets no behaviour change. Party rooms live in their own package with their own hub, room and client. Shared pieces are only *called* (`engine.*`, the dictionary overlay, `CoinLedger`, `PlayingTracker`), never edited for party's sake. If a shared function needs a change, it gets a new function beside it.
2. **No existing table changes.** Party data goes into new tables (migration `029_party`). `matches`, `match_players`, `rating_history`, `player_stats` and the admin matches page stay as they are. The migration is additive and its `.down.sql` drops only the new tables.
3. **No existing endpoint or WS message changes shape.** New REST routes under `/api/v1/rooms`, a new socket `GET /api/v1/ws/party/:roomID`. New user-socket event types only; old apps ignore unknown types (`UserSocketService` consumers filter by `type`; verified 2026-12-14).
4. **A kill switch.** `app_settings.rooms_enabled` (default **off**), flipped in the admin settings page (owner-only, reason required, audited, like `otp_sms_enabled`). Off → `GET /rooms/config` says `enabled: false`, create/join answer `403 rooms_disabled`, the Rooms tab shows its closed state (§ 3.1) and the Home play dialog drops its rooms option. The backend can be deployed with rooms off and turned on only once the client is in the store.
5. **A new app against an old server** (the client is released before the backend is deployed, or the backend is rolled back): `GET /rooms/config` returns 404, so the app treats rooms as disabled (closed state). No crash, no error toast.
6. **Shared client code is changed only where a party game must behave like a game**, each with a test (see P4 § Shared client changes). The `/game` route, `GameBloc`, `ZGameScaffold` and the 1v1 screens are not edited.
7. **Regression gate before every deploy:** the full Go suite, `flutter analyze`, the full `flutter test` (the known failing golden sets excepted, unchanged count), and the admin panel's `typecheck && lint && test`.

---

## 1. Game rules (decided)

### 1.1 Room settings (chosen by the creator)

| Setting | Values | Default |
|---|---|---|
| Mode | «حذفی» elimination · «شمارش معکوس» race to zero | race |
| Seats | 3–6 | 4 |
| Visibility | public · private (joined by code or invitation) | public |
| Entry fee | 0 · 20 · 50 · 100 coins | 20 |
| Base turn timer | 8–20 s | 12 s |
| Drop per round | 0 · 0.5 · 1 · 1.5 · 2 s | 0 (no drop; was 1 s until 2026-12-15) |
| Timer floor | 3–8 s | 5 s |
| Target number (race only) | 40–120, step 10 | 60 |
| Letter rules | each on/off, each with a letter from the pool (§1.4) | reverse ق, skip ش, choose ک on; plus off (on ف when switched on) |

All ranges and defaults live in `config.Party*` (Go) and are mirrored in `GameConstants.party*` (Flutter) and returned by `GET /rooms/config`, so the app never hardcodes them. The server rejects any setting outside the ranges (`400 invalid_room_settings`).

### 1.2 Turn flow (both modes)

- One shared chain, same validation as 1v1 (`engine.ValidateMove`: linking letter, dictionary + overlay, no repeats, ≥ 2 letters).
- Seat order is the join order, shuffled once at start. The direction starts clockwise.
- **An invalid word is only rejected** (`word_rejected`, sent to everyone so the table sees the miss). The player keeps typing until the timer runs out. Rejections cost nothing else.
- **A timeout** is what costs: elimination in «حذفی», a penalty in «شمارش معکوس».
- **Round** = N turns, where N is the number of players still in at the start of that round. After each round the turn timer drops by the step, never below the floor. (Turn order can change with reverse/skip/choose, so "everyone played once" is not used.)
- No power-ups, no continue, no rating, no XP, no boards. **The daily streak counts** (`RecordGamePlayed` for every player who was seated at the start, leavers included), like every other game. (Confirmed by the owner, 2026-12-14.)

### 1.3 Win conditions

**«حذفی» (elimination)**
- A timeout eliminates the player. The chain continues from the last valid word with the next player in the current direction.
- The last player left wins. Places are the reverse elimination order, with whoever left below everyone who did not (so 2nd is the last player who timed out).
- An eliminated player may stay and watch (and send taunts) or leave. Leaving changes nothing.

**«شمارش معکوس» (race to zero)**
- Everyone starts at the target number. An accepted word subtracts its letters (`engine.LetterCount`: runes minus ZWNJ; «آب‌بازی» = 6).
- A timeout adds a penalty of **+5** (`config.PartyTimeoutPenalty`).
- The first player at **≤ 0** wins and the game ends at once. 2nd = the lowest number among the players still in. A tie for 2nd splits the 2nd prize (rounded down, remainder to the lower seat index).
- **AFK:** 3 turns in a row with no submission at all remove the player (counted as leaving). Any word submitted on your turn, accepted or rejected, resets the count. A turn with only rejected words that then times out still costs the +5 but does not count.

**Leaving (both modes).** Leaving the room during a game (✕ + confirm, or a disconnect not resumed within the 30 s grace) takes the player out for good: in elimination they are out at that moment and rank below everyone who did not leave, in race they are out of the ranking. Either way a player who left never takes a prize. If one player is left, they win at once.

### 1.4 Letter rules («قانون‌های حرف», Uno-inspired)

A rule fires when an **accepted** word **ends** with the rule's letter.

| Rule | Effect | With 2 players left |
|---|---|---|
| ↺ reverse «برعکس» | The direction flips; the previous player goes next. | No effect |
| ⤼ skip «پرش» | The next player is skipped. | You go again (on your own last letter) |
| 👆 choose «انتخاب» | The player picks who goes next from the other players still in (5 s picker, `config.PartyChooseSec`; no pick = the normal next). Play continues from the chosen player in the current direction. | No picker (an open one closes); the other player goes |
| +5 «جریمه» (off by default) | Race: +5 to the next player's number. Elimination: the next player's word must have ≥ 5 letters (a shorter one is rejected with `too_short_rule`). The demand lasts only that player's turn: if they time out or leave, it does not carry over. | Same |

- **Letter pool** (letters that end and start enough words in `fa.txt` that a rule fires often but never strands the next player; widened from 7 to 17 on 2026-12-16 so players cannot memorise the few endings): ا (1016 end / 1732 start) · ب (624/2257) · ت (1811/1672) · د (1110/1065) · ر (2568/754) · ز (638/370) · س (460/1533) · ش (551/790) · ع (317/515) · ف (321/600) · ق (360/467) · ک (502/889) · ل (1043/316) · م (885/3245) · ن (2624/1290) · و (462/433) · ه (3462/509). Trap letters (ژ ظ ث ذ ض) and ی are **not** offered. Each enabled rule needs a different letter. The create sheet shows the pool as one sideways-scrolling line. The pool lives in `config.PartyRuleLetters`; a test checks each pool letter still ends ≥ 300 and starts ≥ 300 words in the embedded `fa.txt`, so a dictionary edit that drains a letter fails the build (adding words never does).
- The rule's effect is announced to everyone (`rule_fired`) and shown under the chain («جهت عوض شد!», «نوبت {name} پرید!»).

### 1.5 Coins

- The fee is charged to every seated player **when the game starts** (`CoinLedger.SpendCoins`, as 1v1 does). A player who can no longer pay at start is removed from the seat with `402 insufficient_coins` (`showInsufficientCoinsDialog`); the game starts without them if ≥ 3 remain, else the room returns to waiting.
- **Pot = fee × people at start** (bots pay nothing, § 1.8). 1st gets 70 % (rounded down), 2nd the rest (`config.PartyPrizeSplit`). No eligible 2nd (everyone else left) → 1st takes the whole pot. Free rooms move no coins.
- Payout is credited directly (`AwardCoins`), once per match: guarded by `party_match_players.paid_at`, so a crash/replay never pays twice.
- A room cancelled before start charges nothing.

### 1.6 Lobby

- **Public:** a list of open public rooms (mode, seats taken/total, fee, timer, rules as small letter chips) + «ورود سریع» (joins the fullest public room that still has a seat and whose fee the player can pay; none → offers to create one).
- **Private:** joined by a 6-character code (same charset as referral codes: no 0/O/1/I) or an invitation. The creator can invite friends from the waiting room → user-socket `room_invite` + a push «{name} دعوتت کرده به اتاق». An invitation is shown as a toast with a ✓ action and on `/messages`.
- **Start:** the host taps «شروع» once ≥ 3 players are seated; a room full of people starts by itself after a 3 s countdown (one with a bot in it never does, § 1.8). A game starts only while **every seated player is connected** (nobody is charged while away): the host's start answers `players_not_ready` and the countdown stops; an absent seat frees itself after the 30 s grace. A seated player who is in a 1v1 match at that moment loses the seat. If the host leaves before start, the earliest joiner becomes host. A waiting room stays open for **24 h after the last player sat down** (`config.PartyWaitTimeoutMin`; 10 min until 2026-12-18) and then closes (nothing was charged).
- **Players with the app closed (2026-12-18, server only):** whoever has been in the waiting room keeps the seat when the connection drops; after the 30 s grace they are «away» (`member.away`). Only «خروج» (the `leave` message) or the last seat leaving closes a room. An away host keeps the room, but the earliest player who is around hosts meanwhile. The host's start begins without the away ones when ≥ 3 are connected, else answers `players_not_ready` and pushes them. In a room full for 10 min (`PartyAwaySeatMin`) a newcomer takes the seat of the guest away the longest (≥ 10 min, never the host's). A seat held while away is given up when its player creates or joins another room. A seat whose socket never opened is still freed after 30 s.
- **Going back in the app (2026-12-28, client):** the arrow and the system back close the waiting page and keep the seat; only ✕ (with a question) sends `leave`. `PartyRoomKeeper` keeps the room socket open, so the player still counts as connected and a full room can start; joins, the countdown and a closed room are toasts, and `game_start` opens the game from any screen. While `/game` is on screen the socket is closed, so the player is away: not charged, not started. Afterwards it asks `GET /rooms/mine` and reconnects, or says the seat is gone. The way back in is «برگرد به اتاقت» on the tab.
- **Pushes (`party.Notice` → `PartyService.Announce`, route `/rooms`):** somebody sat down («الان ۲ نفر از ۴ نفرید» / «اتاق پر شد!»), the host wants to start, the game began without you, your seat was taken. Not sent to a player who has the room on screen (room socket **and** event socket open).
- **Invitations to a closed app** are kept (in memory) and sent as `room_invite` when the friend's event socket opens; the push opens `/messages`, where the card is.
- **Restart:** waiting rooms are kept in Redis (`party:rooms:waiting`, `party/persist.go`, `service/party_store.go`) and come back; running games are refunded as before.
- **Rematch «دوباره»:** on the result screen. The room goes back to waiting with the same settings and host; players who tap «دوباره» are seated again, the others are dropped. Fees are charged again at the next start.
- The list is open to guests (like the Tournament tab); creating, joining, quick join and entering a code call `ensureAccount` first, like the 1v1 lobby. A player can sit in only one party room at a time, and not while in a 1v1 room (`409 already_in_room`).
- Presence: while a party game runs its players are «در حال بازی» (`PlayingTracker.SetPlaying`), same as 1v1.

### 1.7 Chat

Preset taunts (free, same catalogue) and, since 2026-12-28, messages a subscriber writes (≤ 60 letters), from seated players and eliminated players who stayed, only while a game runs. Both share the 1v1 cooldown and per-match cap. **Written messages are stored in `player_messages`** (the panel's messages page marks them «اتاق گروهی»); preset taunts of a room are not (fixed catalogue text, nothing to moderate). What a player says shows in a small bubble **beside their name on the table** for 4 s, never as a toast (`party_taunts.dart`; `partyTauntRect` picks the side that hides the least).

### 1.8 Bots («پر کردن با ربات», 2026-12-28)

- **Host only, while the room waits.** The button picks one level (آسان / متوسط / سخت) and fills every free seat; a tap on a bot (✕ on its disc) takes it out. Names are «ربات ۱» …, the disc is a robot face, and they are announced as bots everywhere (seat, table, result, room list, panel): never passed off as people.
- **People come first.** A room with a bot in it does not start by itself: the host taps «شروع». A newcomer takes a bot's seat, so a room full of bots is still open, and the public list counts people and bots apart (`taken`, `bots`). ≥ 3 at the table incl. bots, ≥ 1 person.
- **Play:** `config.PartyBotLevels`. A random delay per turn (easy 3–7 s, medium 2–5 s, hard 1.2–3 s, never past the turn's own clock), words from the dictionary that obey the chain, the demand of «جریمه» and no repeats, a pick 1–2.5 s after «انتخاب». Its only mistake is to let the clock run out (20 / 8 / 5 % of its turns, or no word left). Bots do not chat and are never AFK. When the last person is out of a game or gone, it ends at once (`Game.bestLeft`): nobody watches bots play each other. *An eliminated person who stayed does not keep it going.*
- **Coins:** bots pay nothing and win nothing. The pot is the people's fees; the best placed person takes the first prize (70 %) and the next person the second, even when a bot came first; people who tie for best behind a bot share the whole pot. **One person alone with bots pays nothing** and there is no prize. The daily streak counts as in any room.
- **Rematch:** the bots stay and give way to people as before. **Restart:** a waiting room comes back with its bots; a room with no person left closes.
- **App versions:** the button shows only while `GET /rooms/config` sends `bot_levels`. An older app has no button but plays beside bots (it draws them as players named «ربات ۱»).

---

## 2. Architecture

### 2.1 Backend

```
internal/party/            NEW package, imports engine + config only (no ws, no service)
  rules.go                 pure game logic: seats, direction, rounds, timers, rules, both win conditions
  room.go                  PartyRoom: state machine over rules.go, timers, broadcast
  hub.go                   PartyHub: rooms by id, codes, public list snapshot, one-room-per-player
  client.go                socket pumps (a copy of ws.Client's, bound to PartyRoom)
  messages.go              in/out JSON envelopes
service/party.go           PartyService: create, list, join (id/code), quick join, invite, start, leave, rematch, config
repository/party.go        PartyRepository: party_matches / party_match_players writes, payout guard
handler/party.go           PartyHandler: REST + the WS upgrade (same token check as /ws/game)
migrations/029_party.*     party_matches, party_match_players
```

- `party.Deps` mirrors the parts of `ws.RoomDeps` it needs (`CoinLedger`, `StreakRecorder`, `UsernameLookup`, `PerkLookup`, `TauntLookup`, `WordMissRecorder`, `PlayingTracker`) as interfaces declared in `party`, satisfied by the same implementations wired in `main.go`. No interface in `ws` is changed.
- Rooms are in memory (single server instance, like `ws.Hub` and `UserHub`). A server restart ends running party games: an unfinished match row is marked `abandoned` at startup and its fees refunded (`PartyService.RecoverAbandoned`).
- `rules.go` takes the clock and the random source as parameters, so every rule and timer is unit-testable without sleeping.

**Tables (029_party)**

```
party_matches(
  id UUID PK, mode VARCHAR(12) CHECK (mode IN ('race','elimination')),
  visibility VARCHAR(8) CHECK (visibility IN ('public','private')),
  code CHAR(6), host_id UUID REFERENCES users(id), settings JSONB NOT NULL,
  entry_fee INT NOT NULL, status VARCHAR(12) CHECK (status IN ('active','finished','abandoned')),
  winner_id UUID NULL REFERENCES users(id), chain JSONB NOT NULL DEFAULT '[]',
  started_at TIMESTAMPTZ NOT NULL, ended_at TIMESTAMPTZ NULL)
party_match_players(
  match_id UUID REFERENCES party_matches(id) ON DELETE CASCADE, user_id UUID REFERENCES users(id),
  seat SMALLINT, place SMALLINT NULL, final_count INT NULL, out_reason VARCHAR(12) NULL,  -- timeout|left|afk
  fee_paid INT NOT NULL, payout INT NOT NULL DEFAULT 0, paid_at TIMESTAMPTZ NULL,
  PRIMARY KEY (match_id, user_id))
```

Migration 032 adds `party_matches.bots JSONB NOT NULL DEFAULT '[]'` = `[{id, name, level, seat, place, final_count, out_reason}]`. A bot has no `users` row, so it is never in `party_match_players`; when a bot wins, `winner_id` is NULL.

A row is written when a game **starts** (waiting rooms stay in memory only) and finished when it ends.

**REST (`/api/v1/rooms`)**

| Route | Auth | Purpose |
|---|---|---|
| `GET /rooms/config` | public | `enabled`, ranges/defaults, letter pool, fee options, prize split |
| `GET /rooms` | public (optional Bearer) | open public rooms; with a token also `my_room_id` |
| `POST /rooms` | auth | create (settings) → room id, code |
| `POST /rooms/quick-join` | auth | seat in the best public room, or `404 no_open_room` |
| `POST /rooms/join` `{code}` | auth | join a private room by code |
| `POST /rooms/:id/join` | auth | join a public room / an invitation |
| `POST /rooms/:id/invite` `{user_ids}` | auth, host | invite friends |
| `GET /rooms/mine` | auth | the room the player sits in (resume after a restart of the app) |

As built (P2 part B):
- `POST /rooms` takes `mode, visibility, seats, fee, turn_sec, drop_ms, floor_sec, target, rules{rule: letter}`; what is left out takes the default, `rules: {}` means no rules. Create and every join answer `{room_id, code, status}`; `GET /rooms/mine` answers `{room: that | null}`; `GET /rooms` `{rooms: [...], my_room_id?}`; invite `{invited: [ids]}` (friends only, at most 20 per call, one notification per friend per 60 s).
- Also `invalid_body` (400) and `internal_error` (500). The fee is pre-checked on create and join (`402 insufficient_coins`); it is taken at the start.
- Rooms switched off: every route answers `403 rooms_disabled` except `/rooms/config`, `/rooms/mine` for a seated player, and the socket of a member (a running game finishes). Waiting and finished rooms are closed with `room_closed rooms_disabled`.
- The switch: `GET/PUT /api/v1/admin/settings/rooms` `{enabled, reason}` (PUT owner-only, audited `settings.rooms`); the panel page is P5.
- Socket `error` codes also include `insufficient_coins` (the seat is lost at the start), `internal_error` (the start could not be stored) and `rooms_disabled` (rematch).
- Fees and the match row are one transaction; so are the result and the prizes. A failed payout is retried (5 s, 30 s, 2 min); a match still `active` at the next server start is refunded and marked `abandoned`.
- Analytics names (Go): `room_create`, `room_join`, `room_invite`, `room_start`, `room_end`.

Leaving, starting and rematch go over the room socket. New error codes (each needs a Persian entry in `error_messages.dart`): `rooms_disabled`, `invalid_room_settings`, `room_not_found`, `room_full`, `room_started`, `already_in_room`, `no_open_room`, `not_room_host`, plus the existing `insufficient_coins`.

**Room socket protocol (`/api/v1/ws/party/:roomID?token=`)**

```
Client → Server:
  { "type": "start" }                         host only, ≥ 3 seated
  { "type": "submit_word", "word": "…" }
  { "type": "choose_next", "player_id": "…" } during the choose picker
  { "type": "send_taunt", "taunt": "…" }
  { "type": "send_message", "text": "…" }   ← subscribers only, 2026-12-28
  { "type": "rematch" }                        on the result screen
  { "type": "add_bots", "level": "easy"|"medium"|"hard" }   host only, while waiting: fills every free seat (§ 1.8)
  { "type": "remove_bot", "player_id": "bot:1" }              host only, while waiting
  { "type": "leave" }
  { "type": "ping" }

Server → Client:
  { "type": "room_state", "state": {…} }       full snapshot: on connect, reconnect, and every seat change while waiting
  { "type": "game_start", "state": {…} }       seats, order, direction, target/counts, timer, rules, fee, pot
  { "type": "turn", "player_id": "…", "deadline_ms": 12000, "round": 3, "next_letter": "…", "min_letters": 0 }
  { "type": "word_accepted", "player_id": "…", "word": "…", "letters": 6, "count": 42 }   count only in race
  { "type": "word_rejected", "player_id": "…", "reason": "…" }
  { "type": "rule_fired", "rule": "reverse"|"skip"|"choose"|"plus", "by": "…", "target": "…", "direction": "cw"|"ccw" }
  { "type": "choose_window", "player_id": "…", "deadline_ms": 5000 }
  { "type": "timeout", "player_id": "…", "penalty": 5, "count": 47 }   race
  { "type": "player_out", "player_id": "…", "reason": "timeout"|"left"|"afk" }
  { "type": "timer_update", "remaining_ms": 7400 }
  { "type": "game_over", "places": [{ "player_id": "…", "place": 1, "payout": 112 }, …], "chain": [ … ] }
  { "type": "room_closed", "reason": "wait_timeout"|"host_gone"|"game_started"|"rooms_disabled"|"server_restart" }
  { "type": "error", "code": "not_room_host"|"not_enough_players"|"players_not_ready"|"already_in_room"|"room_full"|"replaced" }   sender only
  { "type": "taunt", … } (a written message: `taunt` = "_custom", `custom` = true) · { "type": "taunt_rejected", "reason": "rate_limited" | "premium_required" } · { "type": "pong" }
```

As built (P2 part A, details in `internal/party/messages.go`):
- `state` = `room_id, code, status (waiting|active|finished), visibility, host_id, settings, players[{player_id, username, avatar_id, premium, seat, connected, count, out, bot?}], pot, start_in_ms, game{direction, current_player, round, turn_ms, deadline_ms, next_letter, min_letters, choosing, chain, places}`.
- A race «جریمه» `rule_fired` also carries `penalty` and the target's new `count`; an elimination one `min_letters`. An absent `min_letters` is 0.
- `word_rejected` never carries the text (it would be a free-text channel); rejections closer than 300 ms are told only to their sender.
- `game_started`: a rematch began without this player. `host_gone`: a waiting room with nobody left in a seat.
- Until the host taps «دوباره», the earliest rematcher acts as host. A finished room nobody rematches closes after 120 s.

User-socket additions: `room_invite {room_id, code, host_username, mode, fee}` and `rooms_changed` (public list changed; throttled to once per 2 s, sent to every connected client; the list screen reloads silently). Old apps ignore both.

Reconnect: the same 30 s grace as 1v1. A player whose turn comes while disconnected keeps their timer running; a timeout counts as usual.

One socket per seat: a second connection of the same account replaces the first, which is sent `error replaced` and closed. The app does not reconnect a replaced socket (two devices would take the seat from each other for ever).

### 2.2 Flutter

```
features/party/
  data/   party_models.dart, party_repository.dart (REST), party_socket.dart (own WebSocketService instance), party_rules.dart (pure mirror for UI previews: letter pool, round math)
  cubit/  party_list_cubit.dart, party_room_cubit.dart (waiting room), party_game_bloc.dart (in-game), party_create_cubit.dart
  view/   party_list_screen.dart, party_create_sheet.dart, party_waiting_screen.dart, party_game_screen.dart, party_over_screen.dart, widgets/ (party_table.dart, party_seat.dart, party_direction_ring.dart, party_rule_chips.dart, party_choose_picker.dart)
```

- The party socket uses a **second** `WebSocketService` instance (registered in get_it under its own type wrapper `PartySocket`), never the 1v1 game socket.
- The server is the authority for everything; the client only renders the events (no local validation, no Drift rows: a party game is never resumed from the local DB; `GET /rooms/mine` covers a restart).
- Routes: `/rooms` (the Rooms tab, a shell branch, § 3.1), `/rooms/:id` (waiting room, pushed), `/party-game` (pushed, the game itself), result shown inside `/party-game`.
- Entry points: the **Rooms tab** (§ 3.1) and a third option «اتاق گروهی» in `showHomePlayDialog` that switches to that tab (dropped while rooms are disabled). No card in ZLobby.
- Words are typed with the existing `ZPersianKeyboard` + `ZWordInput` (reused as-is).

---

## 3. Design (no canvas; built from the token system)

No canvas file covers these screens, so they are derived from the Phase 17 tokens and shared widgets (CLAUDE.md § Visual system rules). **The look is built first as golden tests and approved by the owner before anything is wired (P0).** No phase after P0 starts until the owner has approved the goldens.

### 3.1 Navigation change: «اتاق» replaces «جدول» in the bottom bar

Today the bar is (right to left) خانه · جدول · تورنمنت · دوستان · من (`MainTab` 0–4), and Home's hero has a round «تورنمنت» button (`HomeTournamentButton`) that duplicates the middle tab. After this phase:

| | Before | After |
|---|---|---|
| Bottom bar, index 1 | «جدول» (`/leaderboard`, ZBoard) | **«اتاق»** (`/rooms`, the room list) |
| Home hero's round button | «تورنمنت» (`HomeTournamentButton`) | **«جدول»** (`HomeBoardButton`): opens the board |
| Bottom bar, index 2 | «تورنمنت» | unchanged |

- `MainTab.board` becomes `MainTab.rooms` (same index 1); `ZBottomNav` gets the rooms icon (a door) and label; the flag for it, `roomsTab`, exists and is off until P4. The Tournament tab's red dot for an unseen edition stays as it is, so nothing about tournaments is lost with the Home button.
- **ZBoard becomes a pushed full-screen route** (`/leaderboard`, outside the shell, with a back button, same four tabs, «همیشه» default). It loads when opened instead of on a tab tap (`TabRefreshListener` removed from it). Pushed today's-board (`/daily/board`) is unchanged.
- **Deep links keep working:** `config.NotifRoutes` contains `/leaderboard`, and old admin campaigns or pushes may carry it. In the new app `/leaderboard` opens the pushed board, so the same route works in old and new builds. `/rooms` is **not** added to `NotifRoutes` until old builds are gone (an old app cannot open it).
- `HomeBoardButton`: same round chunky shape and place as the tournament button, a trophy/podium icon, label «جدول», no pill or badge (no fake data). `HomeTournamentModule` stays in use by the Tournament tab; only the Home button is swapped.
- **Rooms tab states:** list (loaded), empty («الان اتاق بازی نیست. خودت یکی بساز!» + «ساخت اتاق», with «ورود با کد» under it since private rooms are never listed), loading/failed (`ZLoadState`), and **closed** when rooms are disabled or the server is old («اتاق‌ها فعلاً بسته‌ست، به‌زودی باز می‌شه.», no buttons). It follows the tab rules: kept alive by the shell, silent reload on every tap via `TabRefreshBus`, and a silent reload on `rooms_changed`.
- Tests: `MainTab` / `ZBottomNav` tests updated; a router test that `/leaderboard` opens the pushed board from a cold start and from a push; the Home tests for the new button. The Home goldens (`home_view_golden_test`, `home_mascot_golden_test`) already fail on this machine, so the button gets its own isolated golden and the Home goldens are regenerated only on a machine where they pass.

### 3.2 Game table

**Layout (top → bottom):** `ZGameHud` (✕ leave, round «دور ۳», current turn timer) · the **table** · `ZWordInput` · `ZPersianKeyboard`. The keyboard and input keep their 1v1 size and position, so the table is the area between the HUD and the input card.

**The table** (round, per the owner 2026-12-14):
- The shared chain sits in the centre of the circle as chunky word pills (the last 3–4 words, newest largest, older ones fading upward), with the next letter as a big tile.
- Seats sit on a circle at equal angles (360/N). **The local player is always at 6 o'clock**, right above the input card; the others follow clockwise in turn order. Where the play area is wider than tall (short phones) the circle is squashed into an ellipse.
- **Seats shrink before the chain loses words:** upright seats step down in size first; on short phones the seats near 12 and 6 o'clock also turn sideways (card beside the disc). The waiting room has no input under it, so its table is centred.
- **Seat:** `ZDiscAvatar` + a card with the name (ellipsised) and, in race, the remaining number in big Persian digits. Elimination shows name and avatar only; an eliminated seat is greyed with a ✕ (no status text). The current player's seat gets the `ZCountdownRing` around the avatar and an amber raised card. The host has a small crown while waiting.
- **Direction:** a dashed ring on that circle with arrowheads between neighbours along the arc, pointing the current way. On reverse the arrows run once round the circle the new way in 400 ms, with the «برعکس» chip popping in the centre. Skip: the skipped seat shakes and shows «پرید». Choose: seats become tappable with a pulse (5 s ring) for the chooser; others see «{name} داره انتخاب می‌کنه…».
- **Rule chips:** a row under the HUD showing the active rules (letter, drawn icon, name; no emoji), so everyone always knows which endings do what. While typing, a word ending in a rule letter lights its chip.
- **Watching:** an eliminated local player gets a card with «طعنه» and «خروج» where the input and keyboard were.
- **Short phones:** older words are left out when the cards can shrink no further, and an arrow is skipped where two seats leave no gap.
- **Race:** a word's letters fly from the chain to the player's number, which counts down. Penalty: «+۵» in coral on the seat.
- Light and dark are the same widgets. Persian digits, RTL (`start`/`end`), reduced motion = no spins or flights, just the end state.

### 3.3 Other screens

Built from the chunky pieces the current screens use (`ChunkyBox` / `ChunkyPressable`), not `AccentButton` / `SolidCard` / `TintChip` / `LetterTile`. List (`ZRibbonTitle` «اتاق‌ها», «ورود سریع», room cards, «ساخت اتاق» and «ورود با کد»), create sheet (`showZDialog` form: mode toggle, seat stepper, fee chips, timer steppers, rule rows with a letter picker from the pool), waiting room (seats in the table layout, empty seats as dashed outlines, code + share button, invite friends, host's «شروع»), result (podium for places 1–3 with payouts, everyone else in a list, a big coral «گزارش کلمهٔ غلط» (2026-12-29), «دوباره» and «خروج»; the mascot is happy for 1st/2nd, sad otherwise). Two dialogs through `showZDialog`: join by code (`ZFormDialog`, 6 characters) and the friend picker behind «دعوت دوستان» (friends with presence, «دعوت به بازی» / «دعوت شد», «توی اتاقه»).

Copy follows the informal-voice rules (CLAUDE.md § Persian copy voice). The mode names «حذفی» and «شمارش معکوس» are decided (2026-12-14).

---

## 4. Phases

Each phase ends with its tests passing and a short note appended to § 6 (Log). Backend phases end with a **"run these"** block for the owner (Go is not installed on the dev machine; Go code is not called tested until the owner reports the result).

### P0 — Design freeze: golden tests first (Flutter only, no backend)
- Build the table, seat, direction ring, rule chips, choose picker, waiting room, Rooms tab (all states incl. closed), create sheet, result screen, the new bottom bar and `HomeBoardButton` as widgets driven by **fake state** (no cubits, no network).
- **Golden tests** (light + dark, a 393×852 phone and a short 360×640 phone) for: the table with 3, 4, 5 and 6 seats in both modes, my turn and someone else's turn, an eliminated seat, the choose picker, a reverse mid-animation frame, every Rooms tab state, the create sheet, the waiting room (host and guest view), the result screen (1st, 2nd, lost), the bottom bar with «اتاق», the Home board button.
- The golden PNGs are written under `client/test/features/party/goldens/` and listed for the owner to review. Goldens run on this machine's renderer; existing goldens that already fail here are not touched.
- A debug-only route `/debug/party` with a state switcher, so the same widgets can also be checked on a phone.
- **Claude stops here** and waits. The owner reviews the goldens; requested changes are made and the goldens regenerated until approved. Approved decisions go back into § 3.
- **Exit:** owner approves the goldens. No later phase starts before that.

### P1 — Rules engine (Go, pure)
- `internal/party/rules.go`: seats, direction, round counting, timer drop + floor, the four rules incl. the 2-player cases, both win conditions, places, AFK counter, leaving, pot split with rounding and ties.
- Table-driven tests with a fake clock and fixed random source; a test checking the letter pool's minimum counts against the embedded `fa.txt`.
- `config.Party*` constants.
- **Run these:** `cd backend; go test ./internal/party/... ./internal/config/... ./internal/engine/...`
- **Exit:** rules tests green on the owner's machine. **Met 2026-12-14.**

### P2 — Rooms on the server (Go)
- Migration `029_party` (+ down), `PartyRepository`, `PartyService`, `PartyHandler`, `party.PartyRoom`/`PartyHub`/client pumps, routes in `main.go`, `app_settings.rooms_enabled` (default off) + its row on the admin settings page, user-socket `room_invite` / `rooms_changed`, push for invitations, `RecoverAbandoned` at startup, analytics event names (Go side).
- Tests: repository on real Postgres (payout once, abandoned refund), handler `httptest` (every error code, kill switch), WS `httptest.Server` with 3–6 real clients (full game in both modes, each rule, timeout, AFK, leave mid-game, disconnect grace, host hand-over, rematch, fee shortfall at start, one-room-per-player incl. against a 1v1 room).
- **Untouched-code check:** `git diff --stat` shows no change under `internal/ws/`; `go test ./internal/ws/...` still green.
- Local end-to-end: `docker compose up -d --build app`, play scripted games with a small Go test client against the container.
- **Run these:**
  ```
  cd backend
  go vet ./...
  go test ./internal/party/... ./internal/handler/... -run Party
  $env:TEST_DATABASE_URL="postgres://wordchain:wordchain@localhost:5433/wordchain?sslmode=disable"; go test ./internal/repository/... ./internal/service/... -run Party
  go test ./internal/...      # full regression, must stay green
  ```
- **Exit:** owner reports green; local Docker game works with the switch on, and with it off every route answers `rooms_disabled`.

### P3 — Client data and state (Flutter)
- Models, `PartyRepository`, `PartySocket`, `PartyListCubit`, `PartyCreateCubit`, `PartyRoomCubit`, `PartyGameBloc` (pure reducer over the socket events), `GameConstants.party*`, Persian error messages, analytics events (Dart + panel `EVENT_LABEL`).
- `bloc_test` for every event in § 2.1's protocol, reconnect, the 404/disabled config path.
- **Exit:** `flutter analyze` clean, new tests green, the full `flutter test` count of failures unchanged.

### P4 — Client screens wired
- The navigation change of § 3.1 (Rooms tab in the shell, ZBoard as a pushed `/leaderboard`, `HomeBoardButton` replacing the Home tournament button).
- P0 screens connected to the cubits/bloc; the «اتاق گروهی» option in the Home play dialog; invitation toast + `/messages` card; result + «دوباره»; sounds via existing `Sound`s (new sounds only if needed: reverse, skip, choose, out); `ZExitConfirm` gets a `party` mode whose copy says the fee is lost.
- **Shared client changes** (the only edits outside `features/party/`, each with a test):
  - `isInGameRoute` / analytics `gameScreen` / `AppUpdatePrompter` / the foreground-push handler treat `/party-game` like `/game` (one helper `isGamePath(path)` in `current_route.dart`, used by all four), so pushes, update dialogs and analytics uploads never cover a party game. Test: the 1v1 path behaves exactly as before.
  - `ChallengeWatcher` already skips while in a game through `isInGameRoute`, so it also leaves a party game alone.
  - `showHomePlayDialog` gets the third option (dropped when disabled; with it dropped the dialog must match its current golden).
- Widget tests per screen state; the P0 goldens re-run on the wired widgets and must still match the approved PNGs.
- **Exit:** two emulators + one phone play a full race game and a full elimination game against the local Docker backend; the board opens from Home and from a `/leaderboard` push; then the same with the switch off (Rooms tab closed, no rooms option in the play dialog, everything else unchanged).

### P5 — Admin panel
- Settings page: the `rooms_enabled` switch (P2 backend).
- Read-only «اتاق‌ها» page: live party rooms from `PartyHub` (count, players, mode) on the dashboard, and a finished party matches list with players, places, payouts and the chain.
- Panel tests; `pnpm -C admin build`, then the backend rebuild.
- **As built (2026-12-15):** see the log entry below and docs/admin-panel.md. The page is «اتاق‌ها» at `/admin/rooms` (not the old `/live` placeholder, which stays the 1v1 live-rooms stub).

### P6 — Release
1. Full regression gate (§ 0.7).
2. Privacy page: a party match stores the same kind of data as a 1v1 match (players, words, coins). Re-read `/privacy`; bump the version only if a claim changes (invitations from friends are new: probably one sentence).
3. Deploy the backend with **rooms off** (`bash scripts/deploy_backend.sh`). Check on prod with an **old** app build: lobby, a 1v1 match, Daily, tournament tab, friends: nothing changed.
4. Bump the pubspec build number, build, publish to Bazaar.
5. Once live in the store: register the build in `/admin/releases` as **optional** (not mandatory) with an informal-Persian changelog, then switch rooms **on**.
6. Watch logs and the admin party page for a day; the switch turns it off without a deploy if something breaks.
7. Update CLAUDE.md (§ Phase Status, endpoint list, WS protocol, migrations list) and move the detail into `docs/party-rooms.md`.

---

## 5. Open items (not in v1)

- Themed rounds (only animals, foods …): needs categories in the dictionary.
- Free-text messages in rooms.
- Outside spectators (joining a running game just to watch).
- Rated rooms / a rooms leaderboard.
- Bots that join public rooms by themselves when there are few players (the host can seat them since 2026-12-28, § 1.8).

## 6. Log

- 2026-12-14 — Plan written from the chat decisions. Nothing built.
- 2026-12-14 — Owner: «اتاق» takes the «جدول» slot in the bottom bar; Home's tournament button becomes a «جدول» button (§ 3.1). Design is built as goldens first and approved before anything else (P0).
- 2026-12-14 — **P0 built, waiting for the owner's approval** (nothing committed). Widgets on fake data in `features/party/`, `HomeBoardButton`, `ZBottomNav(roomsTab:)` (off in the app), `GameConstants.party*`, debug route `/debug/party` (`flutter run --route=/debug/party`). 152 goldens (38 states × light/dark × 393×852/360×640) in `client/test/features/party/goldens/` + a smoke test of the debug states; 153 tests pass, no analyze issues in the new or edited files. Where the goldens differ from § 3, pending approval: chunky widgets instead of `AccentButton`/`SolidCard`/`TintChip`/`LetterTile` (no current screen uses those); rule chips carry drawn icons, not emoji; the rooms tab glyph is a door; the empty list also offers «ورود با کد»; «جریمه» defaults to letter ف; an eliminated player gets a spectator card instead of the keyboard; short phones show fewer chain words, and arrows are left out where two seats leave no gap. Not designed: the code-entry dialog and the invite-friends picker (not in P0's list). Not run on a device.
- 2026-12-14 — **P0 review 1: not approved; revised, waiting again.** Owner asked for: a round table (§ 3.2 rewritten; corner seating is gone), no «در بازی» in elimination, and the code-entry dialog and friend picker now. The other differences listed above were accepted, and the mode names kept. «حذف شد» was dropped from eliminated seats too. 172 goldens + layout geometry tests + debug smoke test, 223 tests pass. Seen in the layout math but not in goldens (which have no system bars): a real 360×640 phone gives the table about 170–200 px, so it shows 2 words instead of 3, and at 170 px the table is drawn at 80 %.
- 2026-12-14 — **P0 approved by the owner** (design frozen, § 3 matches the goldens) and committed. P1 starts when the owner asks for it.
- 2026-12-14 — **P1 done; tests green on the owner's machine.** `internal/party/rules.go` (pure: clock and shuffler are passed in, the caller waits until `Deadline()` and calls `Expire()`), `config.Party*`, tests. Nothing is wired; `internal/ws` and `engine` are unchanged. Owner's review changes, now in § 1: leavers rank below everyone who did not leave; any submitted word resets the AFK count; the letter-pool test checks minimums, not exact counts. Accepted as built: the «جریمه» demand lasts one turn, and «انتخاب» cannot pick yourself and closes when two are left. For P2: `Standing.Place` 0 means unranked (a race leaver), so `party_match_players.place` is NULL.
- 2026-12-14 — **P2 part A done; green on the owner's Mac** (`go vet`, the party tests 20 times over, and the full `go test ./internal/...` with `TEST_DATABASE_URL`). `internal/party`: `room.go`, `hub.go`, `client.go`, `messages.go`, `deps.go`, played by 3–6 real socket clients on a hand-advanced clock. Nothing is wired into `main.go`; nothing under `internal/ws` changed. What the build added to the design is in § 1.6 and § 2.1; `DuelTracker` sees only running 1v1 matches.
- 2026-12-14 — **P2 part B done, P2 marked done by the owner; green on the owner's Mac** (party, handler, repository and service `Party` tests, and the full `go test ./internal/...` with `TEST_DATABASE_URL`). Migration `029_party`, `PartyRepository` / `PartyService` / `PartyHandler`, `party/ledger.go`, routes in `main.go`, `rooms_enabled` + `/admin/settings/rooms`, `room_invite` / `rooms_changed`, the invitation push, the analytics names (Go, Dart, panel) and the Persian error texts. As built: § 2.1. **Not done:** the end-to-end game against local Docker with the switch off and on (`PARTY_E2E_URL`, the second half of the P2 exit) was not run; not deployed to prod. P3 has not been started.
- 2026-12-14 — **P3 done** (`features/party/data/` + `cubit/`, `GameConstants.party*`, DI, four fallback messages). Nothing is wired: no screen, route or bar change, no P0 view or golden touched. `flutter test`: 175 failures before and after, the same tests by name; 106 new tests pass; no analyze issue in a changed file. With the default concurrency this 8 GB machine once ran out of memory and errored four unrelated suites; `--concurrency=2` was clean. `bloc_test` is not a dependency, so the bloc tests are plain `flutter_test`. Persian error texts and analytics names were already complete.
  - **As built:** `PartyGameBloc` folds socket messages with the pure `reducePartyGame` (`cubit/party_game_state.dart`); clocks come from `timer_update`. `state.table` / `PartyRoomCubit.state.view` / `state.result` are the P0 view models. `PartySocket` replays everything since the last snapshot, so the game screen misses nothing after the waiting room; closing a cubit drops the connection except on those two hand-overs (game started; rematch back to the waiting room). Reconnect 1-2-4-8-8 s for 30 s, then `lost`; `GET /rooms/mine` then tells a gone room from no network. The 1v1 client has no reconnect to copy (`GameBloc` never listens for a closed socket), so this follows CLAUDE.md's description of it. `room_invite` is `UserSocketService.roomInvites`.
  - **For P4:** `PartyOverView` counts place 0 (a race leaver) as a podium place and shows the mascot happy for it; `PartyCreateSheet` and the choose picker read ranges from `GameConstants`, not from `PartyConfig`; nothing sends the room analytics events yet; a sign-out does not close the room socket.
  - **Protocol gaps (server untouched):** `room_closed server_restart` (§ 2.1) is never sent, the client infers it after the 30 s; a snapshot taken during a pick has the pick window as `turn_ms`, so the turn length is mirrored in `data/party_rules.dart`; a second connection of the same account replaces the first without saying so, so two devices would keep taking the socket from each other.
- 2026-12-14 — **P4 done** (device feedback below). The P0 screens are connected: «اتاق» is the second tab, ZBoard is a pushed `/leaderboard` with a back button, Home's round button is «جدول», plus the «اتاق گروهی» option, `/rooms/:id`, `/party-game` (result inside it), invitations (toast + `/messages` card) and the party mode of `ZExitConfirm`. The approved P0 goldens still match. `flutter test`: 175 failures before and after, the same tests by name; 2102 pass (2047 before). `flutter analyze`: no new errors or warnings.
  - **Go fix first** (its own commit; **green on the owner's machine**): a replaced socket is sent `error replaced`; the app stops reconnecting and leaves the room screen.
  - **As built:** wiring lives in `view/party_tab_page.dart`, `party_waiting_page.dart`, `party_game_page.dart`, `party_session.dart` (invitations, sign-out) and `audio/party_sounds.dart`; the P0 views stay plain. `isGamePath` (`current_route.dart`) covers `/party-game`. No new sounds (reverse/skip → `toggle`, choose → `hint`, «جریمه» → `shield`).
  - **Not in P0's goldens:** «برگرد به اتاقت» on the tab while the player still has a seat (`GET /rooms/mine`); the reconnecting / offline pill over a room screen; the loading frame before the first snapshot.
  - **Limits:** invitation cards are session-only (the server keeps no list of them). The server's invitation push repeats the socket event and carries no data, so in the foreground the app drops it by its title («دعوت به اتاق», within 30 s of the socket's).
  - **Now unused by the app:** `HomeTournamentButton` and `HomeTournamentModule` (§ 3.1 expected the module to stay in use by the Tournament tab; it never used it). Kept, with their tests.
  - **Goldens to regenerate where they pass:** ZBoard (now has a back button), the bottom dock (`z_bottom_nav_*`, now «اتاق») and Home. All three sets already failed on the dev machine, so none was regenerated.
  - **Dev machine:** `flutter test` needs `--concurrency=1` (2 ran out of memory). Its newer SDK rewrites `pubspec.lock` on `pub get`; use `--no-pub` and do not commit that.
- 2026-12-14 — **P4 played by the owner on three emulators: everything works except the create-room dialog**, whose «بساز» button was cut off at the bottom (not played on a physical phone). Cause: `showZDialog` lays its child out below a SafeArea, so `MediaQuery.padding` reads 0 in the sheet and its height cap ignored the status and gesture bars; the card came out as tall as the screen and the dialog's own scroll view clipped the button. Fix, in `party_create_sheet.dart` only (`showZDialog` / `ZDialogCard` untouched): the whole card, edge included, is capped at `PartyCreateSheet.maxHeightShare` (80 %) of the screen height and never more than the dialog has room for (the bars are read from the view, `MediaQueryData.fromView(View.of(context))`, and the dialog's inset on both sides is left out), so the dialog has nothing to scroll; the title row with ✕ and «بساز» stay fixed and only the fields between them scroll. New `party_create_sheet_dialog_test.dart` opens it through the real `showPartyCreateSheet` with insets of 52 and 24 at 393×852 and 360×640 (it failed on the old code: the card was 828 of 852 px and the dialog had 76 px to scroll). Only the eight `create_race_*` / `create_rules_*` goldens were regenerated and looked at; no other golden changed. Party tests: 374 pass. The Go side of the replaced-socket fix is green on the owner's machine.
- 2026-12-18 — **Waiting rooms live for a day, and their players are told** (§ 1.6; owner's request, server only, works with the released app). Cause of the rooms that closed after minutes: the 30 s reconnect grace freed the seat of a host who put the app in the background, which closed the empty room; the 10 min limit came on top. New: `party/away_test.go`, `persist.go`, the Redis store, `UserHub.SetConnectHook`. Found on the way and fixed: an invitation to a friend whose app was closed was lost (only the push arrived, with no way into a private room). **Needs an app update, not done:** leaving the waiting screen without leaving the room (✕ and back both send `leave`), showing who is away on their seat (`connected` is sent but not drawn), and reconnecting by itself when the app comes back after more than 30 s (it shows «امتحان کن»).
- **Blocker for the P6 release gate (§ 0.7):** `test/core/theme/token_coverage_test.dart` fails on a hardcoded colour in `features/profile/view/widgets/buy_coins_dialog.dart:519`. It was failing before Phase 31 and was left alone on the owner's instruction; fix it before P6.
- 2026-12-15 — **P5 done. Panel tested here; the Go side was written without Go on this machine and is now green on the owner's Mac** (`go vet ./...`, `go test -race` on `internal/party` and the new tests 20 times over, the handler / service / repository P5 tests with `TEST_DATABASE_URL`, and the full `go test -race ./internal/...`; `git diff b8bbffc -- internal/ws migrations` is empty; `gofmt -l` lists none of the P5 files). Also removed `Screenshot_1797315323.png` from the repo root (committed by mistake in d7cc41a).
  - **Go:** `party.Hub.Snapshot()` (`party/snapshot.go`): counts by state, players seated, sockets open, and a row per room (mode, visibility, host, players / alive / seats, fee, pot, round). It copies the room list under the hub lock, drops it, then locks each room only to copy a few fields (no I/O, no sends), the same way `PublicRooms` and `ws.Hub.Snapshot` do. A private room gets no id in it and nothing carries a code. `AdminPartyService` / `AdminPartyHandler` / `AdminRepository.ListPartyMatches` + `PartyMatchDetail`; routes `GET /admin/party/live`, `/admin/party/matches`, `/admin/party/matches/:id` in `main.go` (any role, read-only). `party_live` added to `GET /dashboard/summary` through `AdminDashboardService.SetParty`. The `rooms_enabled` routes were already there from P2. **No migration and no index**: the list orders by `started_at` (`party_matches_started_idx`) and the player filter goes through `party_match_players_user_idx`; the `q` filter is an `ILIKE` on `users.username` like the matches page. The `code` column of `party_matches` is never read.
  - **Panel:** the rooms switch on the Settings page (owner-only, reason required, last change shown, the text says what «off» does); the dashboard block; the «اتاق‌ها» page (live counts + list, filterable matches table, URL-driven filters) and its detail page; `party_match_not_found` in `lib/errors.ts` (+ its test). `pnpm` is not on this machine's PATH, so `tsc --noEmit`, `eslint .`, `vitest run` and `vite build` were run through `node_modules/.bin`: typecheck and lint clean, 26 files / 188 tests pass, the build succeeds.
  - **Decisions:** the date filter is the matches page's presets (today / 7 days / 30 days), not a calendar; the player filter and the match id share one search box (`q`), as on the matches page; «رها شد» (abandoned) shows no rank for anyone and says the fees went back; a player with no place in a finished match is «بدون رتبه» with the reason they went out; the live list is re-read every 10 s while the page is open.
  - **Not done:** nothing tried against local Docker with real rooms (the checklist in the P5 hand-over message); no panel golden or screenshot. The backend must be rebuilt after the panel build (`cd backend && docker compose up -d --build app`). P6 not started.
- 2026-12-28 — **Back no longer leaves the waiting room** (§ 1.6; owner's request, client only). New `party_room_keeper.dart` + `party_room_keeper_test.dart`; `PartyRoomCubit.close()` no longer drops the socket of a waiting room. A room socket that was given up is also retried whenever the event socket reconnects, i.e. when the app comes back (closes that item of 2026-12-18). All non-golden party tests pass; the `waiting_*` goldens need `--update-goldens` on the owner's machine (the header has a second button); not run on a device. Still open: who is away is not drawn on their seat, and ✕ with no connection does not reach the server (the seat stays held as «away»).
- 2026-12-28 — **Taunts beside the sender's name, more of them, and written messages** (§ 1.7; owner's request). Server: `send_message` in `party.Room` (premium looked up at that moment), text cleaning moved to `internal/chat` (shared with `ws`), `Deps.Messages`, migration 031 (21 more taunts, for 1v1 too). Client: `PartyTauntLayer` over the table instead of the toast; ZChatButtons and message mode in `PartyGameView` as in 1v1, also for an eliminated player who stayed. Panel: `room` on message rows. Go tests (real Postgres), panel tests and the non-golden party tests pass; **server and panel on prod (confirmed 2026-12-28), not run on a device, table goldens not regenerated**. Still needs an app release: an old server ignores `send_message` without an answer; an old app shows a written message as its usual toast. On a 360×640 phone with six seats a 60-letter message can cover its sender's disc for those 4 s.
- 2026-12-28 — **Bots fill the free seats** (§ 1.8; plan approved by the owner first). Server: `party/bot.go`, bots in `rules.go` / `room.go`, migration 032, `bot_levels` in the config, `add_bots` / `remove_bot`; `internal/ws` untouched. Client: the button and level dialog (`showAiLevelDialog` with its own title), robot seats, the room card's «N ربات», the result discs. Panel: bots in the live list, the match list and the match page. Terms and privacy 1.10. Full Go suite on real Postgres, the panel's typecheck / lint / 198 tests / build and the party Flutter tests pass; the 172 existing party pictures are pixel-identical before and after, and `flutter test` fails only in tests that failed before. **Not run on a device or against a real server, not deployed; needs an app release for the button.** The look was approved by the owner from pictures; no goldens added for the new states. Found on the way, not fixed: `TestPartyLeavingOnPurposeStillClosesTheRoom` is flaky (about 5 % under `-race`, also before this change): it looks at the hub right after the socket closes.
- 2026-12-29 — **Wrong words can be reported from the result** (owner's request: the bots sometimes play bad words of the not yet cleaned dictionary). Client only: `PartyOverView.onReport` draws the button (pinned, so it shows without scrolling), `PartyGamePage` opens the existing `showFlagWordDialog` with the chain `game_over` already carries, analytics `source: party`. The report is the usual removal report (docs/word-suggestions.md): an admin decides in «پیشنهاد کلمات». A player who left before the end does not see the result, so cannot report. Non-golden party tests pass; the 12 `result_*` goldens need `--update-goldens` on the owner's machine (they already failed on the dev server); not run on a device, needs an app release.
