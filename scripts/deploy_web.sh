#!/usr/bin/env bash
# Builds the web version of the game locally and ships it to
# https://zanjirgame.ir/app/ (static files, served by the host's nginx).
#
#   bash scripts/deploy_web.sh --check         # read-only: what is on the server now
#   bash scripts/deploy_web.sh --setup-nginx   # once: the site zanjirgame.ir, HTTPS included (asks first)
#   bash scripts/deploy_web.sh                 # build + ship + switch + verify
#   bash scripts/deploy_web.sh --dry-run       # build and check only, the server is not contacted
#   bash scripts/deploy_web.sh --rollback      # back to the previous release (or: --rollback <tag>)
#
# With --eitaa, every one of these is about the Eitaa mini app instead: another
# build (scripts/build_eitaa.sh) at https://zanjirgame.ir/eitaa/, with its own
# releases. The web version is not touched, and the other way round.
#
# The host is shared with other sites. This script writes only to
# /opt/wordchain/web (or /opt/wordchain/eitaa) and, with --setup-nginx, to Zanjir's own nginx files
# (NGINX_FILES below). It touches no container, database, port or other site, and
# never runs host_sync.sh (which rewrites every site's nginx files).
# Guide: docs/web-deploy.md. The host: scripts/lib_host.sh. Another Flutter
# binary: FLUTTER.

set -euo pipefail

source "$(dirname "${BASH_SOURCE[0]}")/lib_host.sh"   # HOST, ssh, scp, ship_file
FLUTTER="${FLUTTER:-flutter}"
DOMAIN="zanjirgame.ir"
MAIN_DOMAIN="amirabbasataei.ir"   # API of the phone app and admin panel; its /app/ leads to DOMAIN
APP=app   # the path on the site, and the folder inside a release
WEB_DIR="/opt/wordchain/web"
# File in deploy/host/nginx = where it goes in /etc/nginx.
NGINX_FILES=(
  snippets/site-zanjirgame.conf=snippets/site-zanjirgame.conf
  sites/zanjirgame.conf=sites-available/zanjirgame
  snippets/site-zanjir.conf=snippets/site-zanjir.conf
)
KEEP=3
MODE=deploy
ROLLBACK_TAG="previous"

usage() { sed -n '2,21p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit "${1:-0}"; }
die() { echo "Error: $*" >&2; exit 1; }

while (($#)); do
  case "$1" in
    --eitaa) APP=eitaa; WEB_DIR=/opt/wordchain/eitaa ;;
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

# Shows how each of NGINX_FILES differs on the server; the names go to CHANGED.
CHANGED=()
diff_nginx() {
  local pair src dst
  mkdir -p "$TMP/server"
  for pair in "${NGINX_FILES[@]}"; do
    src="${pair%%=*}"; dst="${pair#*=}"
    ssh -n "$HOST" "if [ -e '/etc/nginx/$dst' ]; then cat '/etc/nginx/$dst'; fi" > "$TMP/server/${dst//\//_}"
    if diff -u --label "server: $dst" --label "checkout: $src" "$TMP/server/${dst//\//_}" "deploy/host/nginx/$src"; then
      echo "  $dst: identical"
    else CHANGED+=("$pair"); fi
  done
}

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
  echo "== nginx files: server (-) against this checkout (+)"
  diff_nginx
  exit 0
fi

# ------------------------------------------------------------ --setup-nginx
if [[ $MODE == setup ]]; then
  diff_nginx
  https_ready=false
  if ssh -n "$HOST" test -e /etc/nginx/sites-enabled/zanjirgame-https; then https_ready=true; fi
  if ((${#CHANGED[@]} == 0)) && $https_ready; then echo "Already set up: nothing to change."; exit 0; fi

  # Replacing a file is safe only if the server runs a version git knows.
  for pair in ${CHANGED[@]+"${CHANGED[@]}"}; do
    src="deploy/host/nginx/${pair%%=*}"; dst="${pair#*=}"; have="$TMP/server/${dst//\//_}"
    [[ -s "$have" ]] || continue   # not on the server yet
    known=false
    for c in $(git log --format=%H -- "$src"); do
      git show "$c:$src" > "$TMP/old.conf" 2>/dev/null || continue
      if cmp -s "$have" "$TMP/old.conf"; then known=true; break; fi
    done
    $known || die "$dst was edited on the server (it matches no commit). Bring those lines into $src first; nothing was changed."
  done

  $https_ready || echo "A Let's Encrypt certificate for $DOMAIN will be issued too."
  read -r -p "Apply this to nginx on $HOST? [y/N] " answer || true
  [[ "$answer" == y || "$answer" == Y ]] || { echo "Nothing was changed."; exit 1; }

  STAGE="$(ssh -n "$HOST" mktemp -d /root/nginx-new.XXXXXX)"
  scp -qr deploy/host/nginx/snippets deploy/host/nginx/sites "$HOST:$STAGE/"
  remote "$STAGE" ${CHANGED[@]+"${CHANGED[@]}"} <<'REMOTE'
set -eu
stage="$1"; shift
trap 'rm -rf "$stage"' EXIT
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
backup="/root/nginx-backup/$(date -u +%Y%m%d-%H%M%S)"
install -d -m 700 /root/nginx-backup "$backup"
for pair in "$@"; do
  dst="${pair#*=}"
  if [ -e "/etc/nginx/$dst" ]; then install -D -m 600 "/etc/nginx/$dst" "$backup/$dst"; fi
done
restore() {
  for pair in "$@"; do
    dst="${pair#*=}"
    if [ -e "$backup/$dst" ]; then install -m 644 "$backup/$dst" "/etc/nginx/$dst"
    else
      rm -f "/etc/nginx/$dst"
      case "$dst" in sites-available/*) rm -f "/etc/nginx/sites-enabled/${dst##*/}" ;; esac
    fi
  done
}
for pair in "$@"; do
  dst="${pair#*=}"
  install -m 644 "$stage/${pair%%=*}" "/etc/nginx/$dst"
  case "$dst" in sites-available/*) ln -sfn "/etc/nginx/$dst" "/etc/nginx/sites-enabled/${dst##*/}" ;; esac
done
if ! nginx -t -q; then restore "$@"; echo "nginx rejected the new files; they were never loaded. The previous ones are back." >&2; exit 1; fi
systemctl reload nginx
sleep 2
after="$(probe)"
# Every line of before must still be there; new sites may add lines.
lost="$(printf '%s\n' "$before" | grep -vxF -- "$after" || true)"
if [ -n "$lost" ]; then
  restore "$@"; systemctl reload nginx
  echo "A site answers differently after the reload. The previous files are back." >&2
  printf 'before:\n%s\nafter:\n%s\n' "$before" "$after" >&2
  exit 1
fi
# The copies install.sh would apply, so a later run keeps them.
for pair in "$@"; do
  src="${pair%%=*}"
  if [ -d "/opt/infra/nginx/${src%/*}" ]; then install -m 600 "$stage/$src" "/opt/infra/nginx/$src"; fi
done
echo "nginx reloaded. The other sites answer as before. Backup: $backup"
if [ ! -e /etc/nginx/sites-enabled/zanjirgame-https ]; then site-https zanjirgame; sleep 2; fi
probe | sed 's/^/  /'
REMOTE
  exit 0
fi

# ---------------------------------------------------------------- switching
# Points `current` at a release and checks it on the server itself; on failure
# the link goes back. $1 = tag, or "previous" for the release before the current
# one. $2 = "new" for a release just uploaded: it is deleted when it fails, so a
# later rollback never lands on it.
switch_to() {
  remote "$WEB_DIR" "$DOMAIN" "$KEEP" "$1" "${2:-old}" "$APP" <<'REMOTE'
set -eu
web="$1"; domain="$2"; keep="$3"; tag="$4"; kind="$5"; app="$6"
cd "$web/releases"
old="$(readlink "$web/current" 2>/dev/null || true)"; old="${old##*/}"
if [ "$tag" = previous ]; then
  [ -n "$old" ] || { echo "Nothing is released yet." >&2; exit 1; }
  tag="$(ls -1 | sort | awk -v o="$old" '$0 < o' | tail -1)"
  [ -n "$tag" ] || { echo "No release older than $old." >&2; exit 1; }
fi
[ -f "$tag/$app/index.html" ] || { echo "No such release: $tag. There are:" >&2; ls -1 >&2; exit 1; }
# Releases from before 2026-12-30 call the API on the old domain: cross-origin, so refused.
grep -qF "https://$domain" "$tag/$app/main.dart.js" ||
  { echo "Release $tag was not built for https://$domain; nothing was changed." >&2; exit 1; }
user="$(sed -n 's/^user *\([^ ;]*\).*/\1/p' /etc/nginx/nginx.conf)"
runuser -u "${user:-www-data}" -- test -r "$web/releases/$tag/$app/index.html" ||
  { echo "nginx (user ${user:-www-data}) cannot read $web. Check the directory permissions (docs/web-deploy.md)." >&2; exit 1; }
point() { ln -sfn "releases/$1" "$web/.current.new"; mv -T "$web/.current.new" "$web/current"; }
point "$tag"
want="$(sha256sum < "$tag/$app/main.dart.js")"
got="$(curl -sk -m 20 --resolve "$domain:443:127.0.0.1" "https://$domain/$app/main.dart.js" | sha256sum)"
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

# From outside.
verify_public() {
  local site="https://$DOMAIN" base="https://$DOMAIN/$APP" bad=0 want got
  code() { curl -s -m 30 -o /dev/null -w '%{http_code} %{content_type}' "$@"; }
  redirect() { curl -s -m 30 -o /dev/null -w '%{http_code} %{redirect_url}' "$1"; }
  expect() { if [[ "$2" == $3 ]]; then echo "  ok    $1"; else echo "  WRONG $1: $2" >&2; bad=1; fi; }
  expect "page"              "$(code "$base/")" "200 text/html*"
  expect "/$APP -> /$APP/" "$(redirect "$base")" "301 $base/"
  expect "wasm type"         "$(code "$base/sqlite3.wasm")" "200 application/wasm*"
  expect "sound, Range"      "$(code -r 0-99 "$base/assets/assets/audio/sfx/$1")" "206 audio/*"
  expect "backend"           "$(code "$site/health")" "200 *"
  expect "API"               "$(code "$site/api/v1/perks/catalog")" "200 application/json*"
  expect "privacy page"      "$(code "$site/privacy")" "200 text/html*"
  expect "www"               "$(redirect "https://www.$DOMAIN/$APP/")" "301 $base/"
  if [[ $APP == eitaa ]]; then
    expect "may be framed by Eitaa" "$(curl -s -m 30 -o /dev/null -D - "$base/" | grep -ciE '^(x-frame-options|content-security-policy):' || true)" "0"
    # 400: the server has the app token and refuses the empty data. 503: no token. 404: an old server.
    expect "sign-in"         "$(code -X POST -H 'Content-Type: application/json' -d '{"init_data":"x"}' "$site/api/v1/auth/eitaa")" "400 *"
  else
    expect "old address"     "$(redirect "https://$MAIN_DOMAIN/app/")" "302 $base/"
  fi
  expect "backend, $MAIN_DOMAIN" "$(code "https://$MAIN_DOMAIN/health")" "200 *"
  expect "admin panel, $MAIN_DOMAIN" "$(code "https://$MAIN_DOMAIN/admin/")" "200 *"
  if [[ -n "${2:-}" ]]; then
    want="$2"; got="$(curl -s -m 120 --compressed "$base/main.dart.js" | sha)"
    if [[ "$want" == "$got" ]]; then echo "  ok    visitors get this release"
    else echo "  WRONG visitors get another main.dart.js (a CDN in front of $DOMAIN? purge /$APP/ there)" >&2; bad=1; fi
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
  ssh -n "$HOST" test -e /etc/nginx/sites-enabled/zanjirgame-https ||
    die "nginx on $HOST does not serve $DOMAIN yet (or ssh failed). Run once: bash scripts/deploy_web.sh --setup-nginx"
  ssh -n "$HOST" grep -q "'$WEB_DIR/current'" /etc/nginx/snippets/site-zanjirgame.conf ||
    die "nginx on $HOST does not know /$APP/ yet. Run once: bash scripts/deploy_web.sh --setup-nginx"
fi

DIRTY=""; [[ -z "$(git status --porcelain -- client)" ]] || DIRTY="-dirty"
TAG="$(date -u +%Y%m%d-%H%M%S)-$(git rev-parse --short HEAD)$DIRTY"

echo "==> Building $TAG"
(
  cd client
  "$FLUTTER" pub get
  "$FLUTTER" pub run build_runner build --delete-conflicting-outputs
  # The API must be on the page's own origin (docs/web.md).
  if [[ $APP == eitaa ]]; then
    FLUTTER="$FLUTTER" API_BASE_URL="https://$DOMAIN" bash ../scripts/build_eitaa.sh
  else
    "$FLUTTER" build web --release --no-web-resources-cdn --base-href /app/ \
      --dart-define=API_BASE_URL="https://$DOMAIN"
  fi
)

echo "==> Preparing files"
OUT="$TMP/$APP"
if [[ $APP == eitaa ]]; then cp -R client/build/eitaa "$OUT"; else cp -R client/build/web "$OUT"; fi
rm -f "$OUT/.last_build_id"
find "$OUT" -name '*.symbols' -exec rm -f {} +
grep -q "<base href=\"/$APP/\">" "$OUT/index.html" || die "index.html was not built for /$APP/"
grep -qF "https://$DOMAIN" "$OUT/main.dart.js" || die "the build does not talk to https://$DOMAIN"
if grep -qF "https://$MAIN_DOMAIN" "$OUT/main.dart.js"; then die "the build still talks to https://$MAIN_DOMAIN"; fi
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
if ssh -n "$HOST" "test -d '$WEB_DIR/current/$APP'"; then LINK=(--link-dest="$WEB_DIR/current/$APP"); fi
retry 15 rsync -rlpz --partial --timeout=30 --checksum ${LINK[@]+"${LINK[@]}"} "$OUT/" "$HOST:$WEB_DIR/releases/.incoming-$TAG/$APP/"
ssh -n "$HOST" "mv '$WEB_DIR/releases/.incoming-$TAG' '$WEB_DIR/releases/$TAG'"

echo "==> Switching"
switch_to "$TAG" new

echo "==> Checking $DOMAIN from here"
verify_public "$ANY_SOUND" "$(sha < "$OUT/main.dart.js")" ||
  die "the files are live, but see WRONG above. Undo: the same command with --rollback"
echo "OK: https://$DOMAIN/$APP/ is on $TAG"
