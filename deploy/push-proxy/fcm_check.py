"""Ask Google to check a push without delivering it (validate_only), with our real key.

Uses HTTPS_PROXY from the environment. Prints no secrets.
"""
import base64
import json
import os
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request

sa = json.load(open(sys.argv[1]))


def b64(raw):
    return base64.urlsafe_b64encode(raw).rstrip(b"=")


def post(url, data, headers):
    try:
        with urllib.request.urlopen(urllib.request.Request(url, data, headers), timeout=15) as r:
            return r.status, r.read()
    except urllib.error.HTTPError as e:
        return e.code, e.read()
    except OSError as e:
        print("Google did not answer:", e)
        sys.exit(1)


now = int(time.time())
claims = {
    "iss": sa["client_email"],
    "scope": "https://www.googleapis.com/auth/firebase.messaging",
    "aud": "https://oauth2.googleapis.com/token",
    "iat": now,
    "exp": now + 600,
}
msg = b64(b'{"alg":"RS256","typ":"JWT"}') + b"." + b64(json.dumps(claims).encode())
fd, key = tempfile.mkstemp()
try:
    os.write(fd, sa["private_key"].encode())
    os.close(fd)
    sig = subprocess.run(
        ["openssl", "dgst", "-sha256", "-sign", key], input=msg, capture_output=True, check=True
    ).stdout
finally:
    os.unlink(key)

status, body = post(
    "https://oauth2.googleapis.com/token",
    urllib.parse.urlencode(
        {
            "grant_type": "urn:ietf:params:oauth:grant-type:jwt-bearer",
            "assertion": (msg + b"." + b64(sig)).decode(),
        }
    ).encode(),
    {},
)
if status != 200:
    print("Google login failed:", status, body[:200])
    sys.exit(1)
status, body = post(
    f"https://fcm.googleapis.com/v1/projects/{sa['project_id']}/messages:send",
    json.dumps(
        {
            "validate_only": True,
            "message": {"topic": "dry-run", "notification": {"title": "t", "body": "b"}},
        }
    ).encode(),
    {"Authorization": "Bearer " + json.loads(body)["access_token"], "Content-Type": "application/json"},
)
if status != 200:
    print("FCM refused the test:", status, body[:200])
    sys.exit(1)
