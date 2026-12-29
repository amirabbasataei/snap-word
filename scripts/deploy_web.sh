#!/usr/bin/env bash
# Builds the web version of the game locally and ships it to
# https://amirabbasataei.ir/app/ (static files, served by the host's nginx).
#
#   bash scripts/deploy_web.sh --check         # read-only: what is on the server now
#   bash scripts/deploy_web.sh --setup-nginx   # once: add the /app/ location (asks first)
#   bash scripts/deploy_web.sh                 # build + ship + switch + verify
#   bash scripts/deploy_web.sh --dry-run       # build and check only, the server is not contacted
#   bash scripts/deploy_web.sh --rollback      # back to the previous release (or: --rollback <tag>)
#
# The host is shared with other sites. This script writes only to
# /opt/wordchain/web and, with --setup-nginx, to Zanjir's own snippet
# site-zanjir.conf. It touches no container, database, port or other site, and
# never runs host_sync.sh (which rewrites every site's nginx files).
# Guide: docs/web-deploy.md. Override the host with WORDCHAIN_HOST, the Flutter
# binary with FLUTTER.

set -euo pipefail

HOST="${WORDCHAIN_HOST:-root@185.110.191.158}"
FLUTTER="${FLUTTER:-flutter}"
DOMAIN="amirabbasataei.ir"
WEB_DIR="/opt/wordchain/web"
SNIPPET="deploy/host/nginx/snippets/site-zanjir.conf"
KEEP=3
MODE=deploy
ROLLBACK_TAG="previous"

usage() { sed -n '2,19p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit "${1:-0}"; }
die() { echo "Error: $*" >&2; exit 1; }

while (($#)); do
  case "$1" in
    --check) MODE=check ;;
    --setup-nginx) MODE=setup ;;
    --dry-run) MODE=dry ;;
    --rollback) MODE=rollback; if [[ "${2:-}" =~ ^[0-9] ]]; then ROLLBACK_TAG="$2"; shift; fi ;;
    -h|--help) usage 0 ;;
    *) echo "Error: unknown option $1" >&2; usage 1 ;;
  esac
  shift
done

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

sha() { if command -v sha256sum >/dev/null; then sha256sum; else shasum -a 256; fi | cut -d' ' -f1; }

# remote <args>: runs the script on stdin on the server.
remote() { ssh "$HOST" bash -s -- "$@"; }

# ------------------------------------------------------------------ --check
if [[ $MODE == check ]]; then
  remote "$WEB_DIR" <<'REMOTE'
web="$1"
echo "== Disk and memory"; df -h /opt | tail -1; free -m | sed -n 2p
echo "== Sites nginx serves"
for f in /etc/nginx/sites-enabled/*; do echo "  $(basename "$f"): $(sed -n 's/^ *server_name *\(.*\);/\1/p' "$f" | sort -u | tr '\n' ' ')"; done
echo "== Containers"; docker ps --format '  {{.Names}}  {{.Status}}  {{.Ports}}'
echo "== nginx config test"; nginx -t 2>&1 | sed 's/^/  /'
echo "== Web releases ($web)"
if [ -d "$web/releases" ]; then ls -1 "$web/releases" | sed 's/^/  /'; echo "  current -> $(readlink "$web/current" 2>/dev/null || echo none)"; else echo "  none"; fi
REMOTE
  echo "== $SNIPPET: server (-) against this checkout (+)"
  ssh -n "$HOST" cat /etc/nginx/snippets/site-zanjir.conf > "$TMP/server.conf"
  diff -u "$TMP/server.conf" "$SNIPPET" && echo "  identical"
  exit 0
fi

# ------------------------------------------------------------ --setup-nginx
if [[ $MODE == setup ]]; then
  ssh -n "$HOST" cat /etc/nginx/snippets/site-zanjir.conf > "$TMP/server.conf"
  if cmp -s "$TMP/server.conf" "$SNIPPET"; then echo "Already set up: nothing to change."; exit 0; fi

  # Replacing the file is safe only if the server runs a version git knows.
  known=false
  for c in $(git log --format=%H -- "$SNIPPET"); do
    git show "$c:$SNIPPET" > "$TMP/old.conf" 2>/dev/null || continue
    if cmp -s "$TMP/server.conf" "$TMP/old.conf"; then known=true; break; fi
  done
  diff -u "$TMP/server.conf" "$SNIPPET" || true
  $known || die "site-zanjir.conf was edited on the server (it matches no commit). Bring those lines into $SNIPPET first; nothing was changed."

  read -r -p "Apply this to nginx on $HOST? [y/N] " answer || true
  [[ "$answer" == y || "$answer" == Y ]] || { echo "Nothing was changed."; exit 1; }

  scp -q "$SNIPPET" "$HOST:/etc/nginx/snippets/site-zanjir.conf.new"
  remote <<'REMOTE'
set -eu
f=/etc/nginx/snippets/site-zanjir.conf
trap 'rm -f "$f.new"' EXIT
# One "domain status" line for every site on this host.
probe() {
  sed -n 's/^ *server_name *\(.*\);/\1/p' /etc/nginx/sites-enabled/* | tr ' ' '\n' | grep '\.' | sort -u |
    while read -r d; do
      echo "$d http=$(curl -s -m 10 -o /dev/null -w '%{http_code}' -H "Host: $d" http://127.0.0.1/ || true)" \
           "https=$(curl -sk -m 10 -o /dev/null -w '%{http_code}' --resolve "$d:443:127.0.0.1" "https://$d/" || true)"
    done
}
nginx -t -q || { echo "nginx's config is already broken; nothing was changed." >&2; exit 1; }
before="$(probe)"
backup="/root/nginx-backup/site-zanjir.conf.$(date -u +%Y%m%d-%H%M%S)"
install -d -m 700 /root/nginx-backup
cp -p "$f" "$backup"
restore() { cp -p "$backup" "$f"; echo "$1 The previous file is back." >&2; }
install -m 644 "$f.new" "$f"
if ! nginx -t -q; then restore "nginx rejected the new file; it was never loaded."; exit 1; fi
systemctl reload nginx
sleep 2
after="$(probe)"
if [ "$before" != "$after" ]; then
  restore "A site answers differently after the reload."
  systemctl reload nginx
  printf 'before:\n%s\nafter:\n%s\n' "$before" "$after" >&2
  exit 1
fi
# The copy install.sh would apply, so a later run keeps /app/.
if [ -d /opt/infra/nginx/snippets ]; then install -m 600 "$f" /opt/infra/nginx/snippets/site-zanjir.conf; fi
echo "nginx reloaded. Every site answers as before:"
echo "$after" | sed 's/^/  /'
echo "Backup: $backup"
REMOTE
  exit 0
fi

# ---------------------------------------------------------------- switching
# Points `current` at a release and checks it on the server itself; on failure
# the link goes back. $1 = tag, or "previous" for the release before the current
# one. $2 = "new" for a release just uploaded: it is deleted when it fails, so a
# later rollback never lands on it.
switch_to() {
  remote "$WEB_DIR" "$DOMAIN" "$KEEP" "$1" "${2:-old}" <<'REMOTE'
set -eu
web="$1"; domain="$2"; keep="$3"; tag="$4"; kind="$5"
cd "$web/releases"
old="$(readlink "$web/current" 2>/dev/null || true)"; old="${old##*/}"
if [ "$tag" = previous ]; then
  [ -n "$old" ] || { echo "Nothing is released yet." >&2; exit 1; }
  tag="$(ls -1 | sort | awk -v o="$old" '$0 < o' | tail -1)"
  [ -n "$tag" ] || { echo "No release older than $old." >&2; exit 1; }
fi
[ -f "$tag/app/index.html" ] || { echo "No such release: $tag. There are:" >&2; ls -1 >&2; exit 1; }
user="$(sed -n 's/^user *\([^ ;]*\).*/\1/p' /etc/nginx/nginx.conf)"
runuser -u "${user:-www-data}" -- test -r "$web/releases/$tag/app/index.html" ||
  { echo "nginx (user ${user:-www-data}) cannot read $web. Check the directory permissions (docs/web-deploy.md)." >&2; exit 1; }
point() { ln -sfn "releases/$1" "$web/.current.new"; mv -T "$web/.current.new" "$web/current"; }
point "$tag"
want="$(sha256sum < "$tag/app/main.dart.js")"
got="$(curl -sk -m 20 --resolve "$domain:443:127.0.0.1" "https://$domain/app/main.dart.js" | sha256sum)"
if [ "$want" != "$got" ]; then
  if [ -n "$old" ]; then point "$old"; echo "nginx does not serve $tag; back on $old." >&2
  else rm -f "$web/current"; echo "nginx does not serve $tag; nothing is live." >&2; fi
  if [ "$kind" = new ]; then rm -rf -- "./$tag"; fi
  exit 1
fi
echo "Live: $tag (before: ${old:-none})"
ls -1 | sort -r | tail -n +"$((keep + 1))" | while read -r r; do
  case "$r" in "$tag"|"$old") ;; 20[0-9]*) rm -rf -- "./$r" ;; esac
done
REMOTE
}

# From outside, through the CDN.
verify_public() {
  local base="https://$DOMAIN/app" bad=0 want got
  code() { curl -s -m 30 -o /dev/null -w '%{http_code} %{content_type}' "$@"; }
  expect() { if [[ "$2" == $3 ]]; then echo "  ok    $1"; else echo "  WRONG $1: $2" >&2; bad=1; fi; }
  expect "page"              "$(code "$base/")" "200 text/html*"
  expect "/app -> /app/"     "$(curl -s -m 30 -o /dev/null -w '%{http_code} %{redirect_url}' "https://$DOMAIN/app")" "301 $base/"
  expect "wasm type"         "$(code "$base/sqlite3.wasm")" "200 application/wasm*"
  expect "sound, Range"      "$(code -r 0-99 "$base/assets/assets/audio/sfx/$1")" "206 audio/*"
  expect "backend"           "$(code "https://$DOMAIN/health")" "200 *"
  expect "admin panel"       "$(code "https://$DOMAIN/admin/")" "200 *"
  if [[ -n "${2:-}" ]]; then
    want="$2"; got="$(curl -s -m 120 --compressed "$base/main.dart.js" | sha)"
    if [[ "$want" == "$got" ]]; then echo "  ok    the CDN serves this release"
    else echo "  WRONG the CDN still serves an older main.dart.js: purge /app/ in the ArvanCloud panel" >&2; bad=1; fi
  fi
  return $bad
}

ANY_SOUND="$(cd client/assets/audio/sfx && ls ./*.wav | head -1 | sed 's|^\./||')"

if [[ $MODE == rollback ]]; then
  switch_to "$ROLLBACK_TAG"
  echo "==> Checking $DOMAIN from here"
  verify_public "$ANY_SOUND"
  exit
fi

# ------------------------------------------------------------------- deploy
command -v "$FLUTTER" >/dev/null || die "flutter not found; set FLUTTER=/path/to/flutter"
if [[ $MODE == deploy ]]; then
  ssh -n "$HOST" "grep -q 'location ^~ /app/' /etc/nginx/snippets/site-zanjir.conf" ||
    die "nginx on $HOST has no /app/ location yet (or ssh failed). Run once: bash scripts/deploy_web.sh --setup-nginx"
fi

DIRTY=""; [[ -z "$(git status --porcelain -- client)" ]] || DIRTY="-dirty"
TAG="$(date -u +%Y%m%d-%H%M%S)-$(git rev-parse --short HEAD)$DIRTY"

echo "==> Building $TAG"
(
  cd client
  "$FLUTTER" pub get
  "$FLUTTER" pub run build_runner build --delete-conflicting-outputs
  "$FLUTTER" build web --release --no-web-resources-cdn --base-href /app/
)

echo "==> Preparing files"
OUT="$TMP/app"
cp -R client/build/web "$OUT"
rm -f "$OUT/.last_build_id"
find "$OUT" -name '*.symbols' -exec rm -f {} +
grep -q '<base href="/app/">' "$OUT/index.html" || die "index.html was not built for /app/"
grep -qF "https://$DOMAIN" "$OUT/main.dart.js" || die "the build does not talk to https://$DOMAIN"
# A new Flutter version may ask for other font files: then web/fonts is stale.
while IFS= read -r f; do
  grep -qF "$f" "$OUT/main.dart.js" || die "web/fonts/$f is not a font this Flutter asks for (docs/web.md, Fonts)"
done < <(cd "$OUT/fonts" && find . -name '*.woff2' | sed 's|^\./||')
# Audio stays uncompressed: browsers fetch it with Range requests.
find "$OUT" -type f \( -name '*.js' -o -name '*.wasm' -o -name '*.json' -o -name '*.html' -o -name '*.ttf' \
  -o -name '*.otf' -o -name '*.txt' -o -name '*.bin' -o -name '*.frag' -o -name NOTICES \) -size +1k \
  -exec sh -c 'for f; do gzip -9 -n -c "$f" > "$f.gz"; done' _ {} +
find "$OUT" -type d -exec chmod 755 {} +
find "$OUT" -type f -exec chmod 644 {} +
echo "    $(du -sh "$OUT" | cut -f1) in $(find "$OUT" -type f | wc -l | tr -d ' ') files, main.dart.js.gz $(du -h "$OUT/main.dart.js.gz" | cut -f1)"

if [[ $MODE == dry ]]; then echo "==> Dry run: built and checked, nothing was sent."; exit 0; fi

echo "==> Uploading"
remote "$WEB_DIR" "$TAG" <<'REMOTE'
set -eu
free_mb="$(df -Pm /opt | awk 'NR==2 {print $4}')"
[ "$free_mb" -ge 1024 ] || { echo "Only $free_mb MB free on the shared disk; nothing was sent." >&2; exit 1; }
install -d -m 755 "$1" "$1/releases"
rm -rf -- "$1"/releases/.incoming-*
install -d -m 755 "$1/releases/.incoming-$2"
REMOTE
# Compared by content against the live release: unchanged files are not sent, and
# as hard links they keep their date, so browsers keep their cached copy.
LINK=()
if ssh -n "$HOST" "test -d '$WEB_DIR/current/app'"; then LINK=(--link-dest="$WEB_DIR/current/app"); fi
rsync -rlpz --checksum ${LINK[@]+"${LINK[@]}"} "$OUT/" "$HOST:$WEB_DIR/releases/.incoming-$TAG/app/"
ssh -n "$HOST" "mv '$WEB_DIR/releases/.incoming-$TAG' '$WEB_DIR/releases/$TAG'"

echo "==> Switching"
switch_to "$TAG" new

echo "==> Checking $DOMAIN from here"
verify_public "$ANY_SOUND" "$(sha < "$OUT/main.dart.js")" ||
  die "the files are live, but see WRONG above. Undo: bash scripts/deploy_web.sh --rollback"
echo "OK: https://$DOMAIN/app/ is on $TAG"
