#!/usr/bin/env bash
# Pushes deploy/host (shared Postgres, nginx, timers, new-site & co.) to the
# server's /opt/infra and applies it with /opt/infra/install.sh.
#
#   bash scripts/host_sync.sh             # sync + install
#   bash scripts/host_sync.sh --dry-run   # show what would change
#
# Server-only state is never overwritten: /opt/infra/.env (Postgres superuser
# password), /opt/infra/ports (port registry), post-backup.d hooks you enabled.
# Ham-Ketab's files are left out: that site stayed on the host in Germany.
# The host and its SSH port: scripts/lib_host.sh.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib_host.sh"   # HOST, ssh
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RSYNC=(rsync -rlptz --chmod=go-rwx --partial --timeout=30 --exclude '*hamketab*' --exclude /.env --exclude /ports --exclude '/post-backup.d/*.sh')
if [[ "${1:-}" == --dry-run ]]; then
  "${RSYNC[@]}" -i --dry-run "$ROOT/deploy/host/" "$HOST:/opt/infra/"; exit 0
fi
retry 5 "${RSYNC[@]}" "$ROOT/deploy/host/" "$HOST:/opt/infra/"
ssh "$HOST" /opt/infra/install.sh
