#!/usr/bin/env bash
# Builds one file with everything install.sh needs, so the host needs no internet.
# Usage: bash deploy/push-proxy/bundle.sh <output.tar.gz>
set -euo pipefail
OUT="$(realpath -m "${1:?output file}")"
cd "$(dirname "${BASH_SOURCE[0]}")/../.."
SRC=ghcr.io/xtls/xray-core@sha256:71e6e870069197b572761ebcb3c528778c1b9cde7c72e6cdc9afea9e9ab0abd5   # 26.12.31
TAG=zanjir-push-proxy:26.12.31
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
D="$TMP/zanjir-push"; mkdir "$D"
docker pull -q --platform linux/amd64 "$SRC" >/dev/null
docker tag "$SRC" "$TAG"
docker save "$TAG" -o "$D/image.tar"
cp deploy/push-proxy/{install.sh,vless_config.py,fcm_check.py} deploy/sites/wordchain/compose.yml "$D/"
# The compose files the host may have now: this one or any of the last committed ones.
C=deploy/sites/wordchain/compose.yml
{ sha256sum < "$C"; for c in $(git log -5 --format=%H -- "$C"); do git show "$c:$C" | sha256sum; done; } | cut -d' ' -f1 | sort -u > "$D/known-compose.txt"
(cd "$D" && sha256sum -- * > "$TMP/S" && mv "$TMP/S" SHA256SUMS)
tar -C "$TMP" -czf "$OUT" zanjir-push
ls -lh "$OUT"; sha256sum "$OUT"
