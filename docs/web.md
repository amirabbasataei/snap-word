# web

The same Flutter client built for the browser, meant mainly for iPhone players (no App Store release). One codebase: a platform difference goes behind `PlatformFeatures` or an existing service seam, never into a fork of a screen.

## Build

```bash
cd client
flutter build web --release --no-web-resources-cdn --base-href /app/
```

- `--no-web-resources-cdn` keeps CanvasKit in the build instead of fetching it from Google.
- `--base-href` is the path the site is served from (with both slashes). `/app/` is a proposal; nothing is deployed.
- `enable-web: true` in `pubspec.yaml` turns the platform on whatever the machine's `flutter config` says.
- The API must be **same-origin** (`https://amirabbasataei.ir/app/`): the Go server sends no CORS headers and answers a preflight with 404. For a local try the page loads, but every request to the real server is refused.
- The host must answer `Range` requests for the audio files (nginx does); without them the browser refuses to load the sounds.

## Database files

`client/web/sqlite3.wasm` and `client/web/drift_worker.js` run the Drift database in the browser (IndexedDB). They are official release files and **must match `pubspec.lock`**; after upgrading `drift` or `sqlite3` download both again:

| File | From | Now | sha256 |
|---|---|---|---|
| `sqlite3.wasm` | `github.com/simolus3/sqlite3.dart/releases` tag `sqlite3-<version>` | 3.5.2 | `13d3f11d05b39ba0618a7115fb41640a5d48b6300f5d3f325f554b42bd6688a4` |
| `drift_worker.js` | `github.com/simolus3/drift/releases` tag `drift-<version>` | 2.34.4 | `104bc207d4a3a0b70fc249fcd91d72b558cf7a8677fe49b41cafffe22a5144f4` |

The schema, tables and migrations are the ones of the phone app.

## What the web build leaves out

`core/utils/platform_features.dart` (tests set `PlatformFeatures.debugIsWeb`):

- `storePurchases` (false): the coin pill on Home and Profile is a plain read-out without «+», a free player sees no subscription card (a subscriber keeps it: date + avatar picker), and the Bazaar restore never starts.
- `pushNotifications` (false): Firebase is not started, no token is registered, the Friends tab never asks for permission and Profile has no «اعلان‌ها» switch.
- Rewarded ads were already Android-only (`AdService`).

## Not done yet

- Hosting (an nginx `/app/` location) and a deploy script.
- App updates: a build behind a **mandatory** release shows the un-dismissable dialog whose button opens Bazaar. On the web it has to reload the page.
- Result sharing: the story image is written to a temp file (`dart:io`), which the web lacks.
- Analytics reports the platform as `other`; the server already accepts `web`.
- Web payment (a second `BillingGateway` + a server verify route), web push, an «Add to Home Screen» hint.
- Flutter fetches its fallback font Roboto from `fonts.gstatic.com`.
- Music is `.ogg`, which older iPhones may not play.
- Safari may delete a site's data after 7 days without a visit; an account without a phone number is then lost. Apps on the Home Screen are said to be exempt, Apple does not document it.
