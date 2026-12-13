#!/usr/bin/env python3
"""Dev tool for «تورنمنت» against a LOCAL backend (ENV=dev: OTP code 1111).

  scripts/seed/tournament.py create  --start-in 8            # schedule an edition (admin API)
  scripts/seed/tournament.py seed    --players 14            # make N verified bot accounts and seat them
  scripts/seed/tournament.py bots    --mode forfeit          # bots play their duels until Ctrl-C
  scripts/seed/tournament.py status                          # the edition, seats and bracket as JSON

Bots never type words: `forfeit` gives the opponent the win at once, `idle`
lets the turn timer run out (a ~30 s duel for the human). Never point this at
production: it logs in with the dev OTP code.
"""
import argparse, json, os, sys, threading, time, urllib.request, urllib.error
from datetime import datetime, timedelta, timezone

BASE = os.environ.get("BASE", "http://localhost:8080")
ADMIN_KEY = os.environ.get("ADMIN_API_KEY", "dev-admin-key")
PHONE = "09150000%03d"


def req(method, path, token=None, body=None, admin=False):
    headers = {"Content-Type": "application/json"}
    if token:
        headers["Authorization"] = "Bearer " + token
    if admin:
        headers["X-Admin-Key"] = ADMIN_KEY
    data = json.dumps(body).encode() if body is not None else None
    r = urllib.request.Request(BASE + "/api/v1" + path, data=data, headers=headers, method=method)
    try:
        with urllib.request.urlopen(r, timeout=15) as res:
            return res.status, json.loads(res.read() or b"{}")
    except urllib.error.HTTPError as e:
        return e.code, json.loads(e.read() or b"{}")


def login(phone):
    # The dev code works for any number that already exists; a new one needs a
    # send-otp first (which has a cooldown, so it is only asked when needed).
    st, out = req("POST", "/auth/verify-otp", body={"phone": phone, "code": "1111"})
    if st != 200:
        req("POST", "/auth/send-otp", body={"phone": phone})
        st, out = req("POST", "/auth/verify-otp", body={"phone": phone, "code": "1111"})
    if st != 200:
        sys.exit(f"login {phone}: {st} {out}")
    d = out["data"]
    return d["access_token"], d["user_id"], d.get("username", "")


def current(token=None):
    """Id of the earliest open tournament."""
    st, out = req("GET", "/tournaments", token=token)
    active = (out.get("data") or {}).get("active") or []
    if st != 200 or not active:
        sys.exit(f"no open tournament: {st} {out}")
    return active[0]["edition"]["id"]


def cmd_create(a):
    start = datetime.now(timezone.utc) + timedelta(minutes=a.start_in)
    body = {
        "title": a.title, "capacity": a.capacity, "starts_at": start.isoformat().replace("+00:00", "Z"),
        "round_minutes": a.round_minutes, "no_show_minutes": a.no_show_minutes,
        "draw_minutes_before": a.draw_minutes_before, "reminder_minutes_before": 1,
        "prize_champion_coins": a.champion_coins, "prize_champion_data_gb": a.champion_data_gb,
        "prize_finalist_coins": 500, "prize_semi_coins": 200, "reason": "local test",
    }
    st, out = req("POST", "/admin/tournaments", body=body, admin=True)
    print(st, json.dumps(out, ensure_ascii=False, indent=1))


def cmd_seed(a):
    made = 0
    eid = current()
    for i in range(1, a.players + 1):
        tok, uid, name = login(PHONE % i)
        st, out = req("POST", f"/tournaments/{eid}/register", token=tok)
        made += st == 200
        if st != 200:
            print("seat", i, st, out.get("error", {}).get("code"))
    print(f"{made}/{a.players} bots seated")


def play(token, room, mode, log):
    import websocket  # pip: websocket-client
    ws = websocket.create_connection(f"{BASE.replace('http', 'ws')}/api/v1/ws/game/{room}?token={token}", timeout=60)
    log(f"joined {room[:8]}")
    try:
        while True:
            msg = json.loads(ws.recv())
            t = msg.get("type")
            if t == "game_start" and mode == "forfeit":
                ws.send(json.dumps({"type": "forfeit"}))
            if t == "continue_window":
                ws.send(json.dumps({"type": "continue", "method": "forfeit"}))
            if t in ("game_over", "match_cancelled"):
                log(f"{t} {room[:8]} winner={msg.get('winner')}")
                return
    except Exception as e:  # closed by the server after game over
        log(f"closed {room[:8]}: {e}")
    finally:
        ws.close()


def cmd_bots(a):
    tokens = {}
    busy = set()
    lock = threading.Lock()
    log = lambda s: print(time.strftime("%H:%M:%S"), s, flush=True)
    eid = current()
    while True:
        for i in range(1, a.players + 1):
            if i not in tokens:
                tokens[i] = login(PHONE % i)[0]
            st, out = req("POST", f"/tournaments/{eid}/match/join", token=tokens[i])
            if st == 401:
                tokens.pop(i, None)
                continue
            if st != 200:
                continue
            room = out["data"]["room_id"]
            with lock:
                if room in busy and False:
                    continue
                if (i, room) in busy:
                    continue
                busy.add((i, room))
            threading.Thread(target=play, args=(tokens[i], room, a.mode, lambda s, i=i: log(f"bot{i}: {s}")), daemon=True).start()
        time.sleep(3)


def cmd_status(a):
    tok = login(PHONE % 1)[0]
    eid = current(tok)
    print(json.dumps(req("GET", f"/tournaments/{eid}", token=tok)[1], ensure_ascii=False, indent=1))
    print(json.dumps(req("GET", f"/tournaments/{eid}/bracket", token=tok)[1], ensure_ascii=False, indent=1))


p = argparse.ArgumentParser()
sub = p.add_subparsers(dest="cmd", required=True)
c = sub.add_parser("create")
c.add_argument("--start-in", type=float, default=8, help="minutes until the first round")
c.add_argument("--title", default="تورنمنت آزمایشی")
c.add_argument("--capacity", type=int, default=16, choices=[4, 8, 16, 32, 64, 128, 256])
c.add_argument("--round-minutes", type=int, default=6)
c.add_argument("--no-show-minutes", type=int, default=2)
c.add_argument("--draw-minutes-before", type=int, default=1)
c.add_argument("--champion-coins", type=int, default=1000)
c.add_argument("--champion-data-gb", type=int, default=30)
c.set_defaults(fn=cmd_create)
s = sub.add_parser("seed")
s.add_argument("--players", type=int, default=14)
s.set_defaults(fn=cmd_seed)
b = sub.add_parser("bots")
b.add_argument("--players", type=int, default=16)
b.add_argument("--mode", choices=["forfeit", "idle"], default="forfeit")
b.set_defaults(fn=cmd_bots)
st = sub.add_parser("status")
st.set_defaults(fn=cmd_status)
a = p.parse_args()
a.fn(a)
