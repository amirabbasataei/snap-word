# Eitaa mini app («برنامک»)

The web build of the game opened inside the Eitaa messenger. Work happens on the branch `eitaa` (made from `web-support` on 2027-01-01), **not merged into `dev`** (only with the owner's approval).

| Stage | State |
|---|---|
| 1. Sign-in on the server | Built 2027-01-01, Go tests pass incl. real Postgres. Not deployed, never tried with a real Eitaa token |
| 2. Client build for Eitaa | Not started |
| 3. Welcome message, hosting at `zanjirgame.ir/eitaa/` | Not started |
| 4. Tests in Eitaa on Android, desktop and web | Not started |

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
- A player who already has an account on the phone app gets a second one. Nothing joins the two yet.
- Eitaa's optional one-time check (`eitaayar.ir/api/app/verify`) is not used: it is valid for one minute and once only.

## Before the first deploy

- **Migration 033 binds production to this branch.** `golang-migrate` refuses to start on a database that is ahead of its files, so after the first deploy a server built from `dev` does not start until `eitaa` is merged there.
- The deploy also brings whatever else on `dev` is not live yet (group-room bots with migration 032, the midday push, …).
- The privacy page (`internal/legal`) must say that an Eitaa player's Eitaa id is stored. Not written yet.

## Eitaa's publishing rules that bind us

From [the requirements](https://developer.eitaa.com/docs/PublishingRequirements) and [the developer rules](https://eitaa.com/pg/terms/mini-apps), read on 2027-01-01:

- Sign-in only by init data, checked on the server, before the app shows. A phone number only through `requestContact()` and with a good reason.
- No conversation between players inside the app: typed messages must go in 1v1 and in rooms. Whether preset taunts count is a question for `@AppCenter_admin`.
- `BackButton` of the SDK on every inner page, hidden on Home.
- A welcome message at the first visit (`eitaayar.ir/api/app/sendMessage`).
- Must work in Eitaa on Android, desktop and web. The web version is an iframe: no `X-Frame-Options: SAMEORIGIN` and no `frame-ancestors 'self'`.
- No links to app stores (the invite text has one), no third-party ads, no APK, Eitaa's name and logo not used.
- The SDK is loaded from `https://developer.eitaa.com/eitaa-web-app.js`, first in `<head>`, never copied. Eitaa passes its data in the URL's `#` part, which Flutter's router also reads.
- The address given in the panel must not redirect (`/eitaa/` with the slash).
- Sales would need an «اینماد», a payment page opened with `openLink()` and a discount-code field. The web build sells nothing.
