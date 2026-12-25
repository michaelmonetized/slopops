"""Shared stdlib HTTP (keep-alive pooled), URL-validation, error-sanitization, and safe cache helpers."""

import atexit
import collections
import email.utils
import hashlib
import http.client
import json
import os
import socket
import ssl
import stat
import threading
import time
import urllib.error
import urllib.parse
import urllib.request

USER_AGENT = "slopops/0.1.0"
MAX_BYTES = 10 * 1024 * 1024  # 10 MiB
MAX_REDIRECTS = 10
MAX_POOL_PER_ORIGIN = 4
CACHE_PRUNE_THRESHOLD = 32
CACHE_MAX_FILES = 64
CACHE_MAX_AGE_SECONDS = 3600
CACHE_TMP_MAX_AGE_SECONDS = 300

_POOL_LOCK = threading.Lock()
_CONN_POOL = {}
_SSL_CONTEXT = None


def _get_ssl_context():
    global _SSL_CONTEXT
    if _SSL_CONTEXT is None:
        _SSL_CONTEXT = ssl.create_default_context()
    return _SSL_CONTEXT


class _NoDelayHTTPConnection(http.client.HTTPConnection):
    def connect(self):
        super().connect()
        if self.sock is not None:
            try:
                self.sock.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
            except OSError:
                pass


class _NoDelayHTTPSConnection(http.client.HTTPSConnection):
    def connect(self):
        super().connect()
        if self.sock is not None:
            try:
                self.sock.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
            except OSError:
                pass


def _acquire_conn(scheme, host, port, timeout):
    key = (scheme, host.lower(), port)
    with _POOL_LOCK:
        dq = _CONN_POOL.get(key)
        if dq:
            conn = dq.popleft()
            conn.timeout = timeout
            if conn.sock is not None:
                try:
                    conn.sock.settimeout(timeout)
                except OSError:
                    try:
                        conn.close()
                    except OSError:
                        pass
                    conn = None
            if conn is not None:
                return conn, True
    if scheme == "https":
        return _NoDelayHTTPSConnection(host, port, timeout=timeout, context=_get_ssl_context()), False
    return _NoDelayHTTPConnection(host, port, timeout=timeout), False


def _release_conn(scheme, host, port, conn):
    key = (scheme, host.lower(), port)
    with _POOL_LOCK:
        dq = _CONN_POOL.get(key)
        if dq is None:
            dq = collections.deque()
            _CONN_POOL[key] = dq
        if len(dq) < MAX_POOL_PER_ORIGIN:
            dq.append(conn)
            return
    try:
        conn.close()
    except OSError:
        pass


def _close_all_conns():
    with _POOL_LOCK:
        pools = list(_CONN_POOL.values())
        _CONN_POOL.clear()
    for dq in pools:
        while dq:
            c = dq.popleft()
            try:
                c.close()
            except OSError:
                pass


atexit.register(_close_all_conns)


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
        "Connection": "keep-alive",
    }
    if token is not None:
        tok = validate_token(token, label=f"{service} token")
        secrets.append(tok)
        headers["Authorization"] = f"Bearer {tok}"

    data = None
    if body is not None:
        data = json.dumps(body).encode("utf-8")
        headers["Content-Type"] = "application/json"

    cur_url = str(url)
    cur_method = method
    cur_data = data
    cur_headers = dict(headers)

    raw = None
    resp_headers = None

    for _redirect_step in range(MAX_REDIRECTS + 1):
        try:
            parts = urllib.parse.urlsplit(cur_url)
            port = _effective_port(parts)
        except ValueError:
            raise HttpError(f"{service} request failed: malformed URL")
        if parts.scheme not in ("http", "https") or not parts.hostname:
            raise HttpError(f"{service} request failed: disallowed URL scheme")

        req_target = parts.path or "/"
        if parts.query:
            req_target = f"{req_target}?{parts.query}"

        status = None
        resp_headers = None
        raw = None

        for attempt in range(2):
            eff_timeout = float(timeout)
            if deadline is not None:
                remaining = deadline - time.monotonic()
                if remaining <= 0.1:
                    raise HttpError(f"{service} request timed out")
                eff_timeout = min(eff_timeout, remaining)

            conn, reused = _acquire_conn(parts.scheme, parts.hostname, port, eff_timeout)
            try:
                conn.request(cur_method, req_target, body=cur_data, headers=cur_headers)
                resp = conn.getresponse()
                status = resp.status
                resp_headers = resp.headers

                if status in (301, 302, 303, 307, 308) and resp_headers.get("Location"):
                    try:
                        resp.read(65536)
                    except OSError:
                        pass
                    if resp.will_close or (resp_headers.get("Connection") or "").lower() == "close":
                        conn.close()
                    else:
                        _release_conn(parts.scheme, parts.hostname, port, conn)
                    break

                if status >= 400:
                    try:
                        resp.read(4096)
                    except OSError:
                        pass
                    conn.close()
                    retry_after = parse_retry_after(resp_headers) if status in (429, 503) else None
                    if status == 429 and retry_after is None:
                        retry_after = 60
                    msg = _map_http_status(service, status, retry_after=retry_after, hints=status_hints)
                    raise HttpError(msg, status=status, retry_after=retry_after)

                cl = resp_headers.get("Content-Length")
                if cl and cl.strip().isascii() and cl.strip().isdigit():
                    if int(cl.strip()) > max_bytes:
                        conn.close()
                        raise HttpError(f"{service} response too large")
                raw = resp.read(max_bytes + 1)
                if len(raw) > max_bytes:
                    conn.close()
                    raise HttpError(f"{service} response too large")

                if resp.will_close or (resp_headers.get("Connection") or "").lower() == "close":
                    conn.close()
                else:
                    _release_conn(parts.scheme, parts.hostname, port, conn)
                break
            except HttpError:
                raise
            except (http.client.RemoteDisconnected, http.client.BadStatusLine, ConnectionResetError, BrokenPipeError) as e:
                try:
                    conn.close()
                except OSError:
                    pass
                if attempt == 0 and reused:
                    continue
                raise HttpError(sanitize_error(f"{service} request failed: {e}", secrets))
            except (TimeoutError, socket.timeout):
                try:
                    conn.close()
                except OSError:
                    pass
                raise HttpError(f"{service} request timed out")
            except (OSError, http.client.HTTPException) as e:
                try:
                    conn.close()
                except OSError:
                    pass
                raise HttpError(sanitize_error(f"{service} request failed: {e}", secrets))

        if status in (301, 302, 303, 307, 308) and resp_headers and resp_headers.get("Location"):
            if _redirect_step >= MAX_REDIRECTS:
                raise HttpError(f"{service} request failed: too many redirects")
            resolved = urllib.parse.urljoin(cur_url, resp_headers.get("Location"))
            try:
                new_p = urllib.parse.urlsplit(resolved)
                new_port = _effective_port(new_p)
            except ValueError:
                raise HttpError(f"{service} request failed: malformed redirect URL")
            if new_p.scheme not in ("http", "https"):
                raise HttpError(f"{service} request failed: redirect to disallowed scheme")
            if parts.scheme == "https" and new_p.scheme != "https":
                raise HttpError(f"{service} request failed: refused https to http redirect")
            if (
                parts.scheme != new_p.scheme
                or (parts.hostname or "").lower() != (new_p.hostname or "").lower()
                or port != new_port
            ):
                for k in [key for key in list(cur_headers.keys()) if key.lower() == "authorization"]:
                    del cur_headers[k]
            if status in (301, 302, 303) and cur_method not in ("GET", "HEAD"):
                cur_method = "GET"
                cur_data = None
                for k in [key for key in list(cur_headers.keys()) if key.lower() == "content-type"]:
                    del cur_headers[k]
            cur_url = resolved
            continue

        break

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


def _prune_cache_dir(
    cdir,
    *,
    threshold=CACHE_PRUNE_THRESHOLD,
    max_files=CACHE_MAX_FILES,
    max_age_seconds=CACHE_MAX_AGE_SECONDS,
    tmp_max_age_seconds=CACHE_TMP_MAX_AGE_SECONDS,
):
    """Bound cache directory growth by pruning expired *.json and stale .tmp-* files."""
    try:
        entries = os.listdir(cdir)
    except OSError:
        return
    if len(entries) <= threshold:
        return

    now = time.time()
    uid = os.getuid()
    kept_json = []
    for name in entries:
        is_tmp = name.startswith(".tmp-")
        is_json = name.endswith(".json")
        if not (is_tmp or is_json):
            continue
        full = os.path.join(cdir, name)
        try:
            st = os.lstat(full)
        except OSError:
            continue
        if not stat.S_ISREG(st.st_mode) or st.st_uid != uid:
            continue
        age = now - st.st_mtime
        if is_tmp:
            if age > tmp_max_age_seconds:
                try:
                    os.unlink(full)
                except OSError:
                    pass
        elif age > max_age_seconds:
            try:
                os.unlink(full)
            except OSError:
                pass
        else:
            kept_json.append((st.st_mtime, full))

    if len(kept_json) > max_files:
        kept_json.sort()
        for _, full in kept_json[: len(kept_json) - max_files]:
            try:
                os.unlink(full)
            except OSError:
                pass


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
        _prune_cache_dir(cdir)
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
