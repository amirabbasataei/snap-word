# web

The same Flutter client built for the browser, meant mainly for iPhone players (no App Store release). One codebase: a platform difference goes behind `PlatformFeatures` or an existing service seam, never into a fork of a screen.

## Build

```bash
cd client
flutter build web --release --no-web-resources-cdn --base-href /app/ \
  --dart-define=API_BASE_URL=https://zanjirgame.ir
```

- `--no-web-resources-cdn` keeps CanvasKit in the build instead of fetching it from Google.
- `--base-href` is the path the site is served from (with both slashes).
- Hosting and releasing: `scripts/deploy_web.sh`, [`web-deploy.md`](web-deploy.md). Live since 2026-12-29, on `zanjirgame.ir` since 2026-12-30.
- `enable-web: true` in `pubspec.yaml` turns the platform on whatever the machine's `flutter config` says.
- The API must be **same-origin** (page and API both on `https://zanjirgame.ir`, hence the `API_BASE_URL`; without it the build calls `amirabbasataei.ir`, the phone app's default): the Go server sends no CORS headers and answers a preflight with 404. For a local try the page loads, but every request to the real server is refused.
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
- `storeUpdates` (false): see App updates below.
- `tempFiles` (false): see Sharing below.
- Rewarded ads were already Android-only (`AdService`); since 2027-01-01 (`rewardedAds`, branch `eitaa`, not on the live site) the web also hides what offers them: «ادامه با ویدیو» after a loss and the ad button of the mid-game coin sheet.

## App updates

The release list in the panel is about the store build. On the web `AppVersionRepository` also reads the site's own `version.json` (`WebDeployedBuild`): a newer release counts, mandatory or not, only when the site serves a newer build number than the one running. Otherwise a reload would bring the same page back and a mandatory release would lock the player out. «آپدیت» reloads the page.

## Sharing a result

The story image stays in memory (`XFile.fromData`) and goes to the browser's share sheet. A browser opens that sheet only within a few seconds of a tap; when drawing the image took longer it refuses, and `showShareReadyDialog` asks for one more tap. A browser that cannot share files downloads the image then.

## Fonts

Flutter's web engine draws characters that Vazirmatn lacks (the emoji in the preset taunts, for one) with fonts it fetches from `fonts.gstatic.com`, and it always fetches Roboto. `web/flutter_bootstrap.js` points it at `web/fonts/` instead: Roboto, Noto Color Emoji, Sans, Sans Arabic, Symbols, Symbols 2, Math (3.1 MB, each file fetched only when needed; licences in `LICENSES.txt`). A character from any other script (Chinese, Thai …) shows as a box.

The file paths are fixed in the engine and change with Flutter. `deploy_web.sh` stops when they no longer match. To refresh: take the new paths from `font_fallback_data.dart` and `canvaskit/fonts.dart` in `<flutter>/engine/src/flutter/lib/web_ui/lib/src/engine/`, download `https://fonts.gstatic.com/s/<path>` to `client/web/fonts/<path>`, delete the old files.

## Not done yet

- A try on a real iPhone.
- Analytics reports the platform as `other`; the server already accepts `web`.
- On the live site «ادامه با ویدیو» is still offered after a loss and answers «الان تبلیغی نیست»; hidden on the branch `eitaa` (see `rewardedAds` above), so it goes with the next web deploy from there.
- Web payment (a second `BillingGateway` + a server verify route), web push, an «Add to Home Screen» hint.
- Music is `.ogg`, which older iPhones may not play.
- Safari may delete a site's data after 7 days without a visit; an account without a phone number is then lost. Apps on the Home Screen are said to be exempt, Apple does not document it.
