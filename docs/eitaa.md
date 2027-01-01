# Eitaa mini app («برنامک»)

The web build of the game opened inside the Eitaa messenger. Work happens on the branch `eitaa` (made from `web-support` on 2027-01-01), **not merged into `dev`** (only with the owner's approval).

| Stage | State |
|---|---|
| 1. Sign-in on the server | Built 2027-01-01, Go tests pass incl. real Postgres. On prod since 2027-01-01 with the app's token; real players have signed in |
| 2. Client build for Eitaa | Built 2027-01-01. Flutter tests pass; the build was run in desktop Chrome inside a fake Eitaa page, with Eitaa's real SDK and a local server. Tried in Eitaa by the owner on 2027-01-01, all fine (which platform was not noted) |
| 3. Welcome message, hosting at `zanjirgame.ir/eitaa/`, privacy text | Built 2027-01-01, Go tests pass, nginx rules tried in a local container. **Live since 2027-01-01**, opened in Chrome as a guest, directly and inside an https page; real welcome messages were delivered, one was refused without a reason (§ The welcome message) |
| 4. Tests in Eitaa on Android, desktop and web | Started: the owner tried it once on 2027-01-01; the three platforms Eitaa asks for were not gone through one by one |

## The app token

`EITAA_APP_TOKEN`, made in Eitaa: «برنامک من» (`@myminiapp_app`) → the app's row → «تولید توکن». It signs players in and sends messages in the app's name, so it is a secret: never in git, in the client, in a log or in a chat.

- Production: one line in the root-only `/opt/wordchain/.env`, `EITAA_APP_TOKEN=<token>`. `deploy/sites/wordchain/compose.yml` passes it to the server from the next `deploy_backend.sh` run on.
- Local Docker: the same line in `backend/.env` (gitignored).
- Leaked: make a new one in the panel, replace the line, `docker compose up -d app`.

Without it `POST /auth/eitaa` answers `503 eitaa_unavailable`; everything else works.

## Sign-in

`POST /api/v1/auth/eitaa {"init_data": "<window.Eitaa.WebApp.initData, unchanged>"}` answers like `verify-otp` (`is_new_user`, `gift_coins`, `has_phone`, tokens).

- `service.VerifyEitaaInitData` checks Eitaa's HMAC signature (tested against the example in Eitaa's documentation) and refuses data older than `config.EitaaInitDataMaxAge` (1 h). Errors: `400 invalid_eitaa_data`, `400 eitaa_data_expired`, `403 account_banned`.
- The account is found by `users.eitaa_id` (migration 033). The first time it is created with a generated username and the 50 welcome coins: no phone, no «register your phone» message (Eitaa forbids a phone sign-in), no subscription days (those are for a verified phone).
- The admin panel shows these players as «ایتا» (docs/admin-panel.md § Where a player came from).
- A player who already has an account on the phone app gets a second one. Nothing joins the two yet.
- Eitaa's optional one-time check (`eitaayar.ir/api/app/verify`) is not used: it is valid for one minute and once only.

## The client build

`bash scripts/build_eitaa.sh` writes `client/build/eitaa` (base path `/eitaa/`) and uploads nothing. `EITAA_APP_URL=https://eitaa.com/<app>/<mini app>` puts the mini app's address in the invite text; until the app is registered the invite has no link. The script puts Eitaa's SDK first in `index.html` and then clears the address's `#` part, which Flutter's router would take for a page.

- **The switch** is the define `EITAA_MINI_APP`, read only by `PlatformFeatures` (`eitaa`, `ownSignIn`, `typedMessages`, `shareSheet`, `storeLinks`). Tests set it with `asEitaaBuild()` (`test/helpers/eitaa_build.dart`).
- **The SDK** is reached only through `EitaaWebApp` (`core/services/eitaa/`): init data, back button, `openLink`, Eitaa's share page.
- **Sign-in:** `AuthCubit.init` signs the player in before the first frame (8 s limit). The Eitaa id is kept in the preferences, so a second visit by the same player asks nothing and another player on the same device gets their own account. When it fails the game opens for a guest, and `ensureAccount` tries again at every online door, with a toast and no dialog. `/login*` leads back to Home.
- **Back button:** `EitaaBackButton` (`core/router/`) shows Eitaa's button everywhere but on Home. It does what the system back does, so a running game still asks first; on another main tab it goes to Home.

What differs from the web build:

| Part | In Eitaa |
|---|---|
| Chat, 1v1 and rooms | Preset taunts only: no message button, and a message typed by a phone player is not shown |
| Profile | No «ثبت شماره», no logout |
| Sharing | Text through Eitaa's «send to…» page. No story image, no Bazaar link |
| Terms and privacy | Opened with the SDK's `openLink` |
| Tournament | Can be watched only: entering needs a verified phone number. New accounts do not get the tournament message |

To look at it without Eitaa: put the build behind a local HTTPS server as `zanjirgame.ir/eitaa/`, open it in an iframe with `#tgWebAppData=<signed data>&tgWebAppVersion=1.6&tgWebAppPlatform=web`, and sign the data with the sample token from `service/eitaa_test.go`, which the local server then gets as `EITAA_APP_TOKEN`. Use a real server, not request interception in the browser: the local database's worker is not intercepted and the profile then fails to load. The page around the frame must be https too, or the game stays blank.

## The welcome message

Eitaa lists a mini app in the player's own mini-apps tab only after a message from it. `service.EitaaMessenger` (`eitaa_message.go`) sends one right after an Eitaa account is created, off the request: the sign-in never waits for it or fails with it.

- `POST https://eitaayar.ir/api/app/sendMessage`, JSON `{token, chat_id, text}`. Eitaa answers HTTP 200 even to a refusal, so only `"ok": true` counts. A refusal can come without a code or a reason (seen on prod 2027-01-01); the log then keeps the start of Eitaa's answer, without our token (a made-up token got `{"ok":false,"error_code":400,"description":"Bad Request: token invalid"}`).
- An unreachable server is tried again after 5 s and 1 min. A refusal is final: the player gave no permission (it comes with the start button or the direct link), the app's daily credit is used up, or the token is wrong. Look for `eitaa welcome message failed` in the server log. Nothing is stored, so a message that failed is not sent later.
- Only with `ENV=prod` and a token (`AuthService.WithEitaaMessages`), like the OTP SMS.

## Putting it online

Done on 2027-01-01. A new version of the page needs step 4 only, a server change step 2. From the repo root, on the branch `eitaa` until it is merged:

1. The token into `/opt/wordchain/.env` (above).
2. `bash scripts/deploy_backend.sh`: sign-in, welcome message, privacy page.
3. `bash scripts/deploy_web.sh --setup-nginx`: shows the new `/eitaa/` lines and asks first.
4. `bash scripts/deploy_web.sh --eitaa`: builds, uploads to `/opt/wordchain/eitaa/releases/`, switches, and checks the page, the missing frame header and that the server has the token. `--dry-run`, `--check` and `--rollback` work with it too. `EITAA_APP_URL=…` in front of it, once the mini app has its address, gives the invite a link.
5. The address in Eitaa's panel: `https://zanjirgame.ir/eitaa/`, with the last slash.

`/eitaa/` and `/app/` are separate releases: deploying or rolling back one leaves the other alone. nginx sends no `X-Frame-Options` for `/eitaa/` only.

## What the first deploy changed

- **Migrations 033 and 034 bind production to this branch.** `golang-migrate` refuses to start on a database that is ahead of its files, so a server built from `dev` does not start until `eitaa` is merged there. For the same reason an older image starts only after 033 is undone by hand (its `.down.sql`, and `schema_migrations` back to 32), which loses the players' Eitaa ids.
- The privacy page and the terms (v1.11) say what is stored about an Eitaa player: the numeric Eitaa id only. Keep that true.

## Eitaa's publishing rules that bind us

From [the requirements](https://developer.eitaa.com/docs/PublishingRequirements) and [the developer rules](https://eitaa.com/pg/terms/mini-apps), read on 2027-01-01:

- Sign-in only by init data, checked on the server, before the app shows. A phone number only through `requestContact()` and with a good reason.
- No conversation between players inside the app: typed messages are off in the Eitaa build. Preset taunts stay, and so does the coin entry fee (the owner's word, 2027-01-01).
- `BackButton` of the SDK on every inner page, hidden on Home.
- A welcome message at the first visit.
- Must work in Eitaa on Android, desktop and web. The web version is an iframe: no `X-Frame-Options: SAMEORIGIN` and no `frame-ancestors 'self'`.
- No links to app stores, no third-party ads, no APK, Eitaa's name and logo not used.
- The SDK is loaded from `https://developer.eitaa.com/eitaa-web-app.js`, first in `<head>`, never copied. Eitaa passes its data in the URL's `#` part, which Flutter's router also reads.
- The address given in the panel must not redirect (`/eitaa/` with the slash).
- Sales would need an «اینماد», a payment page opened with `openLink()` and a discount-code field. The web build sells nothing.
