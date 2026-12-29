# App updates (Phase 29)

Players on an old build are told to update; a **mandatory** release locks the game until they do. What a release changed is written by the admin in the panel and shown to the player once, after they update.

## Model

`app_releases` (migration 024), keyed by the Android **build number** (the `N` of `version: 1.0.3+N` in `client/pubspec.yaml`): `version_name`, `changelog` (≤ 2000 runes, one change per line, informal Persian), `mandatory`, optional `store_url` (http/https/bazaar/myket/market only), `created_by`, timestamps.

A client on build `B` (`service.AppVersionService.Check`):

| Field | Meaning |
|---|---|
| `update_available` | some release has a build number > `B`; `latest` is the newest of them |
| `mandatory` | **any** release > `B` is mandatory (so a player who skipped a mandatory build stays blocked even if the newest is optional) |
| `current` | the release row for `B` itself, only when it has a changelog — the «what changed» notes |

A build with no row, or newer than every row (a dev build), is never forced.

## API

- Public: `GET /api/v1/app/version?build=N` → `{update_available, mandatory, latest, current}` (`400 validation_error` for a non-number / out-of-range build). Guests ask too.
- Admin (`/api/v1/admin/app-releases`): `GET` (any role), `POST` / `PUT /:build` / `DELETE /:build` (operator+, reason required from panel sessions, audit `app_release.create|update|delete`). Codes: `invalid_release`, `release_exists`, `not_found`, `reason_required`.
- Panel page «نسخه‌های برنامه» (`/admin/releases`). **Register a release only once it is live in the store**: a mandatory one blocks every older build at once.

## Client (`features/app_update/`)

- `AppUpdateCubit` (singleton): `start(build)` reads the cache, then asks the server (never gates the first frame; failures keep what is known). The last answer is cached in `shared_preferences` **together with the build it was given to**, so a known-mandatory build stays blocked offline, and the verdict of an old build is ignored after an update. Resume re-checks at most every 10 min; the profile tab re-checks on tap.
- `AppUpdatePrompter` (wired in `main.dart`, `core/services/app_version.dart` gives the build number): shows the **mandatory dialog** (`showMandatoryUpdateDialog`; no scrim tap, no back button; the one button opens the store and the dialog stays) and the **«آپدیت شد!» dialog**. Both wait while the route is `/splash` or `/game` and appear when the player leaves the game. The dialog is pushed one frame after the route change (pushing from the router listener asserts).
- **What's new:** `seen_build` in prefs. A fresh install (no key) stores its own build and shows nothing; after an update `seen < build` and, if the server returned `current`, the notes show once (`markWhatsNewSeen`). A build that is itself forced to update is not shown notes on top. The first build that contains this feature cannot show notes for itself to players coming from an older build (no key yet).
- **Optional update:** a coral dot on the «من» tab (`ZBottomNav.profileBadge`, hidden on the selected tab, spoken «من، آپدیت جدید») and a `ProfileUpdateCard` at the top of ZProfile (version, the changelog, «آپدیت»). Guests see both.
- Store: `AppStoreLauncher` opens the release's `store_url`, else `bazaar://details?id=com.ataei.zanjir`, else `https://cafebazaar.ir/app/com.ataei.zanjir`; a toast says so if nothing opens.

## Tests

Go: `service/app_version_test.go`, `repository/app_releases_test.go` (real Postgres). Panel: `pages/Releases.test.tsx`. Flutter: `test/features/app_update/` (cubit, launcher, prompter incl. route gating and the un-dismissable dialog, nav dot, card) and the «app update» group in `z_profile_screen_test.dart`.

## Not verified / open

- Never run on a device (dialogs look, `bazaar://` intent, a real mandatory block); **not deployed to prod** (migration 024, `bash scripts/deploy_backend.sh`, a client build).
- The server cannot force an old app that has no update check; only builds that ship this feature obey a mandatory release.
- Android only: no `platform` column (the iOS build, when it exists, would need one). The web version follows the same list, but only once the site serves a newer build (`web.md` § App updates): deploy it before registering a mandatory release.
- No push on release: use the notifications page if players should hear about an optional update.
