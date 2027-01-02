#!/usr/bin/env bash
# Runs ON the production host, as root. Sends push notifications to Google through a
# VLESS server while Iran is cut off. Needs no internet besides that VLESS server.
#   bash install.sh        ask for the vless:// link, test it, then switch the app to it
#   bash install.sh off    back to direct
# The app is touched only after the link has worked; if it does not come back up
# healthy, everything is put back.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DIR="${WORDCHAIN_DIR:-/opt/wordchain}"
HEALTH="${WORDCHAIN_HEALTH:-http://127.0.0.1:18080/health}"
IMAGE=zanjir-push-proxy:26.12.31
T=zanjir-push-test
TPORT=18099

say(){ printf '%s\n' "$*"; }
die(){ printf '\nFAIL: %s\n' "$*"; exit 1; }
healthy(){ for _ in $(seq 1 30); do curl -fsS -m 3 "$HEALTH" >/dev/null 2>&1 && return 0; sleep 2; done; return 1; }
set_env(){ sed -i "/^$1=/d" "$DIR/.env"; [ -z "$2" ] || { [ -z "$(tail -c1 "$DIR/.env")" ] || echo >> "$DIR/.env"; echo "$1=$2" >> "$DIR/.env"; }; }

[ "$(id -u)" = 0 ] || die "run this as root"
[ -f "$DIR/.env" ] && [ -f "$DIR/compose.yml" ] || die "$DIR not found: is this the game server?"
cd "$DIR"

if [ "${1:-}" = off ]; then
  set_env PUSH_PROXY_URL ""; set_env COMPOSE_PROFILES ""
  docker compose up -d app
  docker compose --profile push-proxy rm -sf push-proxy
  healthy || die "the game did not answer; see: docker compose logs --tail 40 app"
  say "OK: push proxy is off"; exit 0
fi

say "[1/6] Checking files"
(cd "$HERE" && sha256sum -c --quiet SHA256SUMS) || die "the file was damaged on the way; copy it again"
CUR="$(sha256sum < compose.yml | cut -d' ' -f1)"
grep -q "$CUR" "$HERE/known-compose.txt" || die "compose.yml on this server is not the one I know; nothing changed"
if grep -q '^COMPOSE_PROFILES=' .env && ! grep -qx 'COMPOSE_PROFILES=push-proxy' .env; then die "COMPOSE_PROFILES is already used in .env; nothing changed"; fi
healthy || die "the game itself is not answering; nothing changed"

say "[2/6] Loading the proxy program"
docker load -q -i "$HERE/image.tar" >/dev/null

say "[3/6] Your link"
umask 077
TMP="$(mktemp -d)"
trap 'docker rm -f $T >/dev/null 2>&1 || true; rm -rf "$TMP"' EXIT
printf 'Paste the vless:// link and press Enter (it stays hidden): '
IFS= read -rs LINK; echo
printf '%s' "$LINK" | python3 -I "$HERE/vless_config.py" > "$TMP/config.json" || die "the link could not be used; nothing changed"
unset LINK
chown 65532 "$TMP" "$TMP/config.json"
docker run --rm --network none -v "$TMP/config.json:/config.json:ro" "$IMAGE" run -test -config /config.json > "$TMP/test.log" 2>&1 \
  || { tail -n 3 "$TMP/test.log"; die "the proxy program refused this link; nothing changed"; }

say "[4/6] Trying to reach Google through it (up to 1 minute)"
docker rm -f $T >/dev/null 2>&1 || true
docker run -d --name $T --network wordchain_default -p 127.0.0.1:$TPORT:10809 -v "$TMP/config.json:/config.json:ro" "$IMAGE" run -config /config.json >/dev/null
ok=
for _ in 1 2 3 4; do
  sleep 2
  code="$(curl -s -o /dev/null -m 12 -w '%{http_code}' -x http://127.0.0.1:$TPORT https://fcm.googleapis.com/ || true)"
  [ "$code" != 000 ] && { ok=1; break; }
done
if [ -z "$ok" ]; then
  say "Last messages of the proxy:"; docker logs --tail 5 $T 2>&1 | cut -c1-300
  python3 -I - "$TMP/config.json" <<'PY'
import json, socket, sys
v = json.load(open(sys.argv[1]))["outbounds"][1]["settings"]
try:
    socket.create_connection((v["address"], v["port"]), 8).close()
    print("The VLESS server's port opens from here, so its settings or the filter are the problem.")
except OSError as e:
    print("This server cannot even open the VLESS server's port:", e)
PY
  die "this link does not work from this server; nothing changed. Try another link"
fi
HTTPS_PROXY=http://127.0.0.1:$TPORT python3 -I "$HERE/fcm_check.py" secrets/fcm-service-account.json \
  || die "the link works but Google refused our test (clock here: $(date -u)); nothing changed"
say "      Google accepted a test push"

say "[5/6] Switching the game to it. The game restarts: about 10 seconds, running online games are lost."
printf 'Type yes and press Enter to go on: '
read -r a; [ "$a" = yes ] || die "stopped by you; nothing changed"
docker rm -f $T >/dev/null
B="$DIR/before-push-proxy"; mkdir -p "$B" push-proxy
cp -p .env "$B/.env"; cp -p compose.yml "$B/compose.yml"
chmod 700 push-proxy "$B"
install -m 400 -o 65532 "$TMP/config.json" push-proxy/config.json
cat "$HERE/compose.yml" > compose.yml
set_env PUSH_PROXY_URL http://push-proxy:10809
set_env COMPOSE_PROFILES push-proxy
if ! { docker compose up -d --force-recreate push-proxy && docker compose up -d app && healthy; }; then
  say "The game did not come back; undoing"
  docker compose --profile push-proxy rm -sf push-proxy || true
  cat "$B/.env" > .env; cat "$B/compose.yml" > compose.yml
  docker compose up -d app; healthy || true
  die "undone. Send me the lines above"
fi

say "[6/6] Checking the real path once more"
APP="$(docker compose ps -q app)"
docker exec "$APP" nc -z -w 5 push-proxy 10809 || die "the game runs, but cannot see the proxy. Send me this"
IP="$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' "$(docker compose ps -q push-proxy)")"
ok=
for _ in 1 2 3; do
  HTTPS_PROXY=http://$IP:10809 python3 -I "$HERE/fcm_check.py" secrets/fcm-service-account.json && { ok=1; break; }
  sleep 2
done
[ -n "$ok" ] || die "the game runs, but the last Google test failed. Send me this"
say
say "DONE: the game is up and push notifications go through your link."
