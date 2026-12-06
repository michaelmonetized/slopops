"""Shared stdlib HTTP, URL-validation, error-sanitization, and safe cache helpers."""

import email.utils
import hashlib
import http.client
import json
import os
import socket
import stat
import time
import urllib.error
import urllib.parse
import urllib.request

USER_AGENT = "slopops/0.1.0"
MAX_BYTES = 10 * 1024 * 1024  # 10 MiB


class HttpError(Exception):
    def __init__(self, message, status=None, retry_after=None):
        super().__init__(message)
        self.message = message
        self.status = status
        self.retry_after = retry_after


def _effective_port(parts):
    if parts.port is not None:
        return parts.port
    return 443 if parts.scheme == "https" else 80


def validate_base_url(url, label="URL"):
    raw = str(url or "").strip()
    if not raw:
        raise HttpError(f"Invalid {label}: empty")
    if any(ord(c) <= 0x20 or ord(c) == 0x7F for c in raw):
        raise HttpError(f"Invalid {label}: contains whitespace or control characters")
    try:
        parts = urllib.parse.urlsplit(raw)
        _ = parts.port
    except ValueError:
        raise HttpError(f"Invalid {label}: malformed URL or port")
    if parts.scheme not in ("http", "https"):
        raise HttpError(f"Invalid {label}: scheme must be http or https")
    if not parts.hostname:
        raise HttpError(f"Invalid {label}: missing host")
    if parts.username is not None or parts.password is not None:
        raise HttpError(f"Invalid {label}: userinfo is not allowed")
    if parts.query or parts.fragment:
        raise HttpError(f"Invalid {label}: query and fragment are not allowed")
    return raw.rstrip("/")


def validate_token(token, label="token"):
    tok = str(token or "")
    if any(c in tok for c in ("\r", "\n", "\x00")):
        raise HttpError(f"Invalid {label}: contains control characters")
    return tok


def sanitize_error(message, secrets=()):
    text = str(message or "")
    for secret in secrets:
        if secret:
            text = text.replace(secret, "[redacted]")
    text = "".join(" " if ord(c) < 0x20 or ord(c) == 0x7F else c for c in text)
    return " ".join(text.split())[:200]


def parse_retry_after(headers):
    if headers is None:
        return None
    val = headers.get("Retry-After")
    if val:
        val = val.strip()
        if val.isascii() and val.isdigit():
            return max(1, min(3600, int(val)))
        try:
            dt = email.utils.parsedate_to_datetime(val)
            delta = int(dt.timestamp() - time.time())
            return max(1, min(3600, delta))
        except Exception:
            pass
    reset = headers.get("X-Sentry-Rate-Limit-Reset") or headers.get("X-RateLimit-Reset")
    if reset:
        reset = reset.strip()
        if reset.isascii() and reset.isdigit():
            delta = int(int(reset) - time.time())
            return max(1, min(3600, delta))
    return None


def _strip_auth_headers(req):
    for mapping in (req.headers, req.unredirected_hdrs):
        for k in [key for key in list(mapping.keys()) if key.lower() == "authorization"]:
            del mapping[k]


class SafeRedirectHandler(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        resolved = urllib.parse.urljoin(req.full_url, newurl)
        try:
            old_p = urllib.parse.urlsplit(req.full_url)
            new_p = urllib.parse.urlsplit(resolved)
            old_port = _effective_port(old_p)
            new_port = _effective_port(new_p)
        except ValueError:
            raise urllib.error.HTTPError(resolved, code, "malformed redirect URL", headers, fp)

        if new_p.scheme not in ("http", "https"):
            raise urllib.error.HTTPError(resolved, code, "redirect to disallowed scheme", headers, fp)
        if old_p.scheme == "https" and new_p.scheme != "https":
            raise urllib.error.HTTPError(resolved, code, "refused https to http redirect", headers, fp)

        new_req = super().redirect_request(req, fp, code, msg, headers, resolved)
        if new_req is None:
            return None

        if (
            old_p.scheme != new_p.scheme
            or (old_p.hostname or "").lower() != (new_p.hostname or "").lower()
            or old_port != new_port
        ):
            _strip_auth_headers(new_req)
        return new_req


def _map_http_status(service, code, retry_after=None, hints=None):
    hints = hints or {}
    if code in hints:
        return hints[code]
    if code == 401:
        return f"{service} unauthorized (HTTP 401) — check credentials"
    if code == 403:
        return f"{service} forbidden (HTTP 403) — check token scopes or access"
    if code == 404:
        return f"{service} not found (HTTP 404) — check org/team/URL settings"
    if code == 429:
        suffix = f" (retry in {retry_after}s)" if retry_after else ""
        return f"{service} rate limited (HTTP 429){suffix}"
    return f"{service} HTTP {code}"


def fetch_json(
    url,
    *,
    token=None,
    method="GET",
    body=None,
    timeout=10.0,
    deadline=None,
    max_bytes=MAX_BYTES,
    service="API",
    status_hints=None,
):
    secrets = []
    headers = {
        "User-Agent": USER_AGENT,
        "Accept": "application/json",
    }
    if token is not None:
        tok = validate_token(token, label=f"{service} token")
        secrets.append(tok)
        headers["Authorization"] = f"Bearer {tok}"

    data = None
    if body is not None:
        data = json.dumps(body).encode("utf-8")
        headers["Content-Type"] = "application/json"

    eff_timeout = float(timeout)
    if deadline is not None:
        remaining = deadline - time.monotonic()
        if remaining <= 0.1:
            raise HttpError(f"{service} request timed out")
        eff_timeout = min(eff_timeout, remaining)

    req = urllib.request.Request(url, data=data, headers=headers, method=method)
    opener = urllib.request.build_opener(SafeRedirectHandler)

    try:
        with opener.open(req, timeout=eff_timeout) as resp:
            cl = resp.headers.get("Content-Length")
            if cl and cl.strip().isascii() and cl.strip().isdigit():
                if int(cl.strip()) > max_bytes:
                    raise HttpError(f"{service} response too large")
            raw = resp.read(max_bytes + 1)
            if len(raw) > max_bytes:
                raise HttpError(f"{service} response too large")
            resp_headers = resp.headers
    except HttpError:
        raise
    except urllib.error.HTTPError as e:
        retry_after = parse_retry_after(e.headers) if e.code in (429, 503) else None
        if e.code == 429 and retry_after is None:
            retry_after = 60
        msg = _map_http_status(service, e.code, retry_after=retry_after, hints=status_hints)
        raise HttpError(msg, status=e.code, retry_after=retry_after)
    except (TimeoutError, socket.timeout):
        raise HttpError(f"{service} request timed out")
    except urllib.error.URLError as e:
        if isinstance(e.reason, (TimeoutError, socket.timeout)):
            raise HttpError(f"{service} request timed out")
        raise HttpError(sanitize_error(f"{service} request failed: {e.reason}", secrets))
    except (OSError, http.client.HTTPException) as e:
        raise HttpError(sanitize_error(f"{service} request failed: {e}", secrets))

    try:
        parsed = json.loads(raw.decode("utf-8"))
    except (UnicodeDecodeError, ValueError):
        raise HttpError(f"{service} returned invalid JSON")

    return parsed, resp_headers


def same_origin(url_a, url_b):
    try:
        a = urllib.parse.urlsplit(url_a)
        b = urllib.parse.urlsplit(url_b)
        return (
            a.scheme == b.scheme
            and (a.hostname or "").lower() == (b.hostname or "").lower()
            and _effective_port(a) == _effective_port(b)
        )
    except ValueError:
        return False


def _is_safe_owned_dir(path, require_strict_mode=False):
    try:
        st = os.lstat(path)
    except OSError:
        return False
    if not stat.S_ISDIR(st.st_mode):
        return False
    if st.st_uid != os.getuid():
        return False
    if require_strict_mode and (stat.S_IMODE(st.st_mode) & 0o077) != 0:
        return False
    return True


def get_cache_dir():
    """Return a UID-owned 0700 non-symlink cache directory (never /tmp)."""
    xdg_rt = os.environ.get("XDG_RUNTIME_DIR", "").strip()
    base = None
    if xdg_rt and os.path.isabs(xdg_rt) and _is_safe_owned_dir(xdg_rt, require_strict_mode=True):
        base = os.path.join(xdg_rt, "slopops")
    else:
        xdg_cache = os.environ.get("XDG_CACHE_HOME", "").strip()
        if xdg_cache and os.path.isabs(xdg_cache):
            cache_root = xdg_cache
        else:
            cache_root = os.path.join(os.path.expanduser("~"), ".cache")
        try:
            os.makedirs(cache_root, exist_ok=True)
        except OSError:
            return None
        base = os.path.join(cache_root, "slopops")

    try:
        if not os.path.lexists(base):
            os.mkdir(base, 0o700)
        if not _is_safe_owned_dir(base):
            return None
        os.chmod(base, 0o700)
        return base
    except OSError:
        return None


def _cache_path(prefix, key_obj):
    cdir = get_cache_dir()
    if not cdir:
        return None
    canonical = json.dumps(key_obj, sort_keys=True, separators=(",", ":")).encode("utf-8")
    digest = hashlib.sha256(canonical).hexdigest()[:32]
    return os.path.join(cdir, f"{prefix}-{digest}.json")


def read_cache(prefix, key_obj, ttl_seconds):
    path = _cache_path(prefix, key_obj)
    if not path:
        return None
    flags = os.O_RDONLY | getattr(os, "O_NOFOLLOW", 0)
    try:
        fd = os.open(path, flags)
    except OSError:
        return None
    try:
        st = os.fstat(fd)
        if not stat.S_ISREG(st.st_mode):
            return None
        if st.st_uid != os.getuid():
            return None
        if (stat.S_IMODE(st.st_mode) & 0o077) != 0:
            return None
        with os.fdopen(fd, "r", encoding="utf-8") as f:
            fd = -1
            payload = json.load(f)
    except Exception:
        return None
    finally:
        if fd >= 0:
            try:
                os.close(fd)
            except OSError:
                pass

    if not isinstance(payload, dict):
        return None
    ts = payload.get("ts")
    if not isinstance(ts, (int, float)) or (time.time() - ts) > ttl_seconds:
        return None
    return payload.get("value")


def write_cache(prefix, key_obj, value):
    path = _cache_path(prefix, key_obj)
    if not path:
        return
    cdir = os.path.dirname(path)
    tmp = os.path.join(cdir, f".tmp-{os.getpid()}-{time.monotonic_ns()}")
    flags = os.O_WRONLY | os.O_CREAT | os.O_EXCL | getattr(os, "O_NOFOLLOW", 0)
    fd = -1
    try:
        fd = os.open(tmp, flags, 0o600)
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            fd = -1
            json.dump({"ts": time.time(), "value": value}, f, separators=(",", ":"))
        os.replace(tmp, path)
    except Exception:
        if fd >= 0:
            try:
                os.close(fd)
            except OSError:
                pass
        try:
            if os.path.lexists(tmp):
                os.unlink(tmp)
        except OSError:
            pass
