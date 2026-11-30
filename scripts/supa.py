"""Tiny stdlib-only Supabase helper shared by the local scripts (publish.py,
invites.py, round_playlists.py) and the live tests.

Reads SUPABASE_URL and SUPABASE_SECRET_KEY from the environment, or from a
`.env` file at the repo root (git-ignored). The secret key bypasses every
row level security rule, so it is only ever used by these local scripts:
never printed, never logged, never put in the site.
"""
import json
import os
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
ENV_FILE = ROOT / ".env"


def _load_env_file():
    if not ENV_FILE.exists():
        return
    for line in ENV_FILE.read_text(encoding="utf-8").splitlines():
        line = line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        k, v = line.split("=", 1)
        os.environ.setdefault(k.strip(), v.strip().strip('"').strip("'"))


def has_keys():
    """Whether the URL and secret key are set, without stopping if not."""
    _load_env_file()
    return bool(os.environ.get("SUPABASE_URL") and os.environ.get("SUPABASE_SECRET_KEY"))


def config():
    _load_env_file()
    url = os.environ.get("SUPABASE_URL", "").rstrip("/")
    key = os.environ.get("SUPABASE_SECRET_KEY", "")
    missing = [n for n, v in (("SUPABASE_URL", url), ("SUPABASE_SECRET_KEY", key)) if not v]
    if missing:
        raise SystemExit(
            f"Missing {', '.join(missing)}. Put them in {ENV_FILE.name} at the repo root "
            "(it's git-ignored), e.g.\n  SUPABASE_URL=https://xxxx.supabase.co\n"
            "  SUPABASE_SECRET_KEY=sb_secret_...")
    if not key.startswith("sb_secret_"):
        # The legacy service_role JWT also works, but the publishable key
        # would silently fail every write, so catch that mix-up early.
        if key.startswith("sb_publishable_"):
            raise SystemExit("SUPABASE_SECRET_KEY is set to the publishable key. Use the secret key.")
    return url, key


def request(method, path, body=None, headers=None, raw=None):
    """One HTTP call. `body` is JSON-encoded; `raw` is sent as bytes as-is.
    Secret keys go on the apikey header only (they aren't JWTs)."""
    url, key = config()
    h = {"apikey": key}
    h.update(headers or {})
    data = None
    if raw is not None:
        data = raw
    elif body is not None:
        data = json.dumps(body).encode("utf-8")
        h.setdefault("Content-Type", "application/json")
    req = urllib.request.Request(url + path, data=data, method=method, headers=h)
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            text = r.read().decode("utf-8")
            return json.loads(text) if text else None
    except urllib.error.HTTPError as e:
        detail = e.read().decode("utf-8", "replace")[:400]
        raise SystemExit(f"Supabase {method} {path} failed: HTTP {e.code} {detail}")
    except urllib.error.URLError as e:
        raise SystemExit(f"Couldn't reach Supabase ({e.reason}). Check SUPABASE_URL.")


# Storage: one file at a time, and a publish is a dozen of them. Found
# 2026-11-30: a single dropped connection stopped a publish partway, with
# the bucket half new. An upload replaces the whole object, so trying it
# again is safe; these are the waits before the second and third tries.
RETRY_WAITS = (1, 3)


def _storage(method, bucket, name, data=None, headers=None):
    """One call to a bucket's object, returning the answer's bytes. Raises
    what urllib raises; the two callers below decide what each error means."""
    url, key = config()
    h = {"apikey": key}
    h.update(headers or {})
    # quoted: a name like "votes (1).csv" isn't a URL as it stands
    path = f"/storage/v1/object/{bucket}/{urllib.parse.quote(name)}"
    req = urllib.request.Request(url + path, data=data, method=method, headers=h)
    with urllib.request.urlopen(req, timeout=60) as r:
        return r.read()


def upload(bucket, name, data_bytes, content_type):
    """Create or replace one object in a private bucket. Tries again after a
    dropped connection, a timeout, a 5xx or a 429; anything else (a refusal)
    stops at once, as before."""
    headers = {"Content-Type": content_type, "x-upsert": "true", "cache-control": "no-cache"}
    for wait in RETRY_WAITS + (None,):
        try:
            _storage("POST", bucket, name, data_bytes, headers)
            return
        except urllib.error.HTTPError as e:
            detail = e.read().decode("utf-8", "replace")[:400]
            if wait is None or not (e.code >= 500 or e.code == 429):
                raise SystemExit(f"Supabase upload of {bucket}/{name} failed: HTTP {e.code} {detail}")
        except OSError as e:   # URLError, a timeout, a reset connection
            if wait is None:
                raise SystemExit(f"Couldn't reach Supabase to upload {bucket}/{name} ({getattr(e, 'reason', e)}).")
        time.sleep(wait)


def download(bucket, name):
    """One object's bytes, or None when the bucket has no such object.
    Measured 2026-11-30 against the live project: Storage answers a missing
    object with HTTP 400 and a JSON body whose statusCode is "404"
    ({"statusCode":"404","error":"not_found",...}), not with HTTP 404."""
    try:
        return _storage("GET", bucket, name)
    except urllib.error.HTTPError as e:
        body = e.read().decode("utf-8", "replace")
        try:
            said = str(json.loads(body).get("statusCode"))
        except (ValueError, AttributeError):
            said = ""
        if e.code == 404 or (e.code == 400 and said == "404"):
            return None
        raise SystemExit(f"Supabase download of {bucket}/{name} failed: HTTP {e.code} {body[:400]}")
    except OSError as e:
        raise SystemExit(f"Couldn't reach Supabase to read {bucket}/{name} ({getattr(e, 'reason', e)}).")
