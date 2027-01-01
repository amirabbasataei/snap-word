# Where production is and how to reach it. Sourced by the other scripts, not run.
#
# The host is in Iran (ParsPack) since 2027-01-02. From abroad its port 22 is
# filtered, and an SSH connection is slow (about 30 KB/s) and sometimes stalls:
# hence port 41022, the keepalives, and ship_file, which sends small pieces over
# several connections and repeats the ones that fail.
# Override with WORDCHAIN_HOST (and WORDCHAIN_PORT, default 22 for another host).

if [[ -n "${WORDCHAIN_HOST:-}" ]]; then HOST="$WORDCHAIN_HOST"; SSH_PORT="${WORDCHAIN_PORT:-22}"
else HOST="root@62.3.41.239"; SSH_PORT="${WORDCHAIN_PORT:-41022}"; fi

# The host in Germany has an old copy of the database. Starting the app there again
# would send players duplicate pushes, and new data would be split over two servers.
if [[ "$HOST" == *185.110.191.158* ]]; then
  echo "Error: Zanjir left 185.110.191.158 on 2027-01-02 (docs/server-runbook.md)." >&2; exit 1
fi

SSH_OPTS=(-o ConnectTimeout=15 -o ServerAliveInterval=5 -o ServerAliveCountMax=3)
ssh() { command ssh -p "$SSH_PORT" "${SSH_OPTS[@]}" "$@"; }
scp() { command scp -P "$SSH_PORT" "${SSH_OPTS[@]}" "$@"; }
export RSYNC_RSH="ssh -p $SSH_PORT ${SSH_OPTS[*]}"

sha256_of() { if command -v sha256sum >/dev/null; then sha256sum "$1"; else shasum -a 256 "$1"; fi | cut -d' ' -f1; }

# retry <tries> <command...>
retry() { local n=$1 i; shift; for ((i = 1; i <= n; i++)); do "$@" && return 0; echo "    try $i of $n failed" >&2; sleep 2; done; return 1; }

_ship_piece() { # <file> <remote dir>
  local name sum t i; name="$(basename "$1")"; sum="$(sha256_of "$1")"; t="$name.tmp$RANDOM"
  for i in 1 2 3 4 5 6 7 8; do
    ssh -o BatchMode=yes "$HOST" "cd '$2' && cat > '$t$i' && echo '$sum  $t$i' | sha256sum --quiet -c - && mv '$t$i' '$name'" < "$1" 2>/dev/null && return 0
    sleep 1
  done
  echo "    piece $name did not get through" >&2; return 1
}

# ship_file <local file> <remote path>: verified; a second run continues where the first stopped.
ship_file() {
  local sum dir tmp have all=() p w pids=() bad=0 workers=8
  sum="$(sha256_of "$1")"; dir="/root/ship-${sum:0:16}"; tmp="$(mktemp -d)"
  split -b 200k -a 4 "$1" "$tmp/p."
  have=" $(retry 4 ssh -n "$HOST" "umask 077; mkdir -p '$dir'; cd '$dir'; rm -f *.tmp*; ls" | tr '\n' ' ') "
  for p in "$tmp"/p.*; do [[ "$have" == *" $(basename "$p") "* ]] || all+=("$p"); done
  echo "    ${#all[@]} pieces to send"
  for ((w = 0; w < workers; w++)); do
    ( for ((i = w; i < ${#all[@]}; i += workers)); do _ship_piece "${all[$i]}" "$dir" || exit 1; done ) & pids+=($!)
  done
  for p in "${pids[@]}"; do wait "$p" || bad=1; done
  rm -rf "$tmp"
  ((bad == 0)) || { echo "Error: upload incomplete; run the same command again to continue it." >&2; return 1; }
  # p.???? = whole pieces only; a try that stalled leaves a p.????.tmp* behind.
  retry 4 ssh -n "$HOST" "set -e; if [ -d '$dir' ]; then cat '$dir'/p.???? > '$2'; fi; echo '$sum  $2' | sha256sum --quiet -c -; rm -rf '$dir'"
}
