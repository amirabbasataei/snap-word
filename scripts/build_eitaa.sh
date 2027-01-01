#!/usr/bin/env bash
# Builds the game as an Eitaa mini app into client/build/eitaa. Uploads nothing.
# Guide: docs/eitaa.md.
#
#   bash scripts/build_eitaa.sh
#   EITAA_APP_URL=https://eitaa.com/<app>/<mini app> bash scripts/build_eitaa.sh
#
# EITAA_APP_URL is the mini app's own address, put in the invite text. API_BASE_URL
# (default https://zanjirgame.ir) must be the origin that serves the files. Override
# the Flutter binary with FLUTTER.

set -euo pipefail

FLUTTER="${FLUTTER:-flutter}"
API_BASE_URL="${API_BASE_URL:-https://zanjirgame.ir}"
EITAA_APP_URL="${EITAA_APP_URL:-}"

cd "$(dirname "${BASH_SOURCE[0]}")/../client"
OUT="$PWD/build/eitaa"

"$FLUTTER" build web --release --no-web-resources-cdn --base-href /eitaa/ --output "$OUT" \
  --dart-define=EITAA_MINI_APP=true \
  --dart-define=API_BASE_URL="$API_BASE_URL" \
  --dart-define=EITAA_APP_URL="$EITAA_APP_URL"

# Eitaa wants its SDK before every other script and from its own server. The SDK
# reads the login data from the address's # part and keeps it; the second line then
# clears that part, which Flutter's router would take for a page.
SDK='  <script src="https://developer.eitaa.com/eitaa-web-app.js"></script>\
  <script>history.replaceState(null, "", location.pathname + location.search);</script>'
sed -i.bak "s|^<head>\$|<head>\\
$SDK|" "$OUT/index.html"
rm "$OUT/index.html.bak"
[[ "$(grep -n '<script' "$OUT/index.html" | head -1)" == *eitaa-web-app.js* ]] ||
  { echo "Error: the Eitaa SDK did not get into index.html" >&2; exit 1; }

echo "Built $OUT"
