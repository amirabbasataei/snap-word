"""Turn a vless:// link (stdin) into an Xray config (stdout).

Only *.googleapis.com goes through the VLESS server; anything else goes out directly.
Errors and notes go to stderr and never contain the user id or keys.
"""
import json
import sys
import uuid
from urllib.parse import parse_qsl, unquote, urlsplit


def fail(msg):
    print("ERROR: " + msg, file=sys.stderr)
    sys.exit(2)


link = "".join(sys.stdin.read().split())
if not link.startswith("vless://"):
    fail("the link must start with vless://")
try:
    u = urlsplit(link)
    host, port = u.hostname, u.port
except ValueError:
    fail("the link is damaged (address or port)")
q = {k: v for k, v in parse_qsl(u.query, keep_blank_values=False)}
user = unquote(u.username or "")
if not user or not host or not port:
    fail("the link is incomplete (id, address or port is missing)")
try:
    uuid.UUID(user)
except ValueError:
    if len(user) > 30:
        fail("the id in the link is not valid")

net = q.get("type", "tcp").lower()
net = {"tcp": "raw", "splithttp": "xhttp", "http": "xhttp", "h2": "xhttp"}.get(net, net)
sec = q.get("security", "none").lower() or "none"
sni = q.get("sni") or q.get("peer") or q.get("host", "").split(",")[0] or host
path, hosthdr = q.get("path", "/"), q.get("host", "")

stream = {"network": net, "security": sec}
if net == "raw":
    if q.get("headerType") == "http":
        req = {"path": path.split(",")}
        if hosthdr:
            req["headers"] = {"Host": hosthdr.split(",")}
        stream["rawSettings"] = {"header": {"type": "http", "request": req}}
elif net in ("ws", "httpupgrade"):
    stream[net + "Settings"] = {"path": path, **({"host": hosthdr} if hosthdr else {})}
elif net == "grpc":
    stream["grpcSettings"] = {
        "serviceName": q.get("serviceName", ""),
        "authority": q.get("authority", ""),
        "multiMode": q.get("mode") == "multi",
    }
elif net == "xhttp":
    x = {"path": path, "mode": q.get("mode", "auto")}
    if hosthdr:
        x["host"] = hosthdr
    if q.get("extra"):
        try:
            x["extra"] = json.loads(q["extra"])
        except ValueError:
            fail("the 'extra' part of the link is damaged")
    stream["xhttpSettings"] = x
else:
    fail("this kind of link is not supported: type=" + net)

if sec == "tls":
    t = {"serverName": sni, "fingerprint": q.get("fp", "chrome")}
    if q.get("alpn"):
        t["alpn"] = q["alpn"].split(",")
    if q.get("allowInsecure") in ("1", "true") or q.get("insecure") in ("1", "true"):
        print("note: allowInsecure is ignored (this Xray refuses it)", file=sys.stderr)
    stream["tlsSettings"] = t
elif sec == "reality":
    if not q.get("pbk"):
        fail("the link has no public key (pbk)")
    stream["realitySettings"] = {
        "serverName": sni,
        "fingerprint": q.get("fp", "chrome"),
        "publicKey": q["pbk"],
        "shortId": q.get("sid", ""),
        "spiderX": q.get("spx", ""),
        **({"mldsa65Verify": q["pqv"]} if q.get("pqv") else {}),
    }
elif sec != "none":
    fail("this kind of link is not supported: security=" + sec)

account = {"id": user, "encryption": q.get("encryption", "none")}
if q.get("flow"):
    account["flow"] = q["flow"]

json.dump(
    {
        "log": {"loglevel": "warning", "access": "none"},
        "inbounds": [{"listen": "0.0.0.0", "port": 10809, "protocol": "http", "settings": {}}],
        "outbounds": [
            {"tag": "direct", "protocol": "freedom"},
            {
                "tag": "vless",
                "protocol": "vless",
                "settings": {"address": host, "port": port, **account},
                "streamSettings": stream,
            },
        ],
        "routing": {
            "rules": [{"type": "field", "domain": ["domain:googleapis.com"], "outboundTag": "vless"}]
        },
    },
    sys.stdout,
    indent=1,
)
print(f"link read: server {host} port {port}, {net} + {sec}", file=sys.stderr)
