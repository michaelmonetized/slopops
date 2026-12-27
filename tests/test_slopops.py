#!/usr/bin/env python3
"""Stdlib-only test suite for slopops scripts, installer, config parity, and QML."""

import concurrent.futures
import datetime
import functools
import http.server
import json
import os
import re
import shlex
import shutil
import socket
import stat
import struct
import subprocess
import sys
import tempfile
import threading
import time
import unittest
import urllib.parse
import zlib

REPO_ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
SCRIPTS_DIR = os.path.join(REPO_ROOT, "scripts")
sys.path.insert(0, SCRIPTS_DIR)
import _http

PROVIDER_ENV_KEYS = (
    "VERCEL_TOKEN",
    "VERCEL_TEAM_ID",
    "VERCEL_API_URL",
    "SENTRY_TOKEN",
    "SENTRY_ORG",
    "SENTRY_URL",
    "POSTHOG_KEY",
    "POSTHOG_URL",
    "GH_TOKEN",
    "GITHUB_TOKEN",
    "GH_CONFIG_DIR",
    "GH_HOST",
    "TERMINAL",
    "T3CODE_HOME",
    "T3ENVS_NO_MINT",
    "SLOPOPS_PLUGIN_DIR",
    "SLOPOPS_PLUGIN_SECRETS_DIR",
)


def _defer_shim_path(path_str):
    """Move slow/XDG-sensitive shim directories (mise/shims, .vite-plus/bin) to the tail of PATH."""
    normal = []
    deferred = []
    for entry in str(path_str or "").split(os.pathsep):
        if not entry:
            continue
        norm = entry.rstrip(os.sep)
        if norm.endswith("/mise/shims") or norm.endswith("/.vite-plus/bin"):
            deferred.append(entry)
        else:
            normal.append(entry)
    return os.pathsep.join(normal + deferred)


def resolve_real_bin(name):
    """Find a real executable on PATH, bypassing mise/vite-plus shims when a direct binary exists."""
    return shutil.which(name, path=_defer_shim_path(os.environ.get("PATH", "")))


def make_clean_env(tmp_dir, extra=None):
    """Build an isolated env that never reads host credentials or writes outside tmp_dir."""
    env = {k: v for k, v in os.environ.items() if k not in PROVIDER_ENV_KEYS}
    home = os.path.join(tmp_dir, "home")
    xdg_cfg = os.path.join(tmp_dir, "xdg-config")
    xdg_state = os.path.join(tmp_dir, "xdg-state")
    xdg_cache = os.path.join(tmp_dir, "xdg-cache")
    xdg_rt = os.path.join(tmp_dir, "xdg-runtime")
    plugin_sec = os.path.join(tmp_dir, "plugin-sec")
    for d in (home, xdg_cfg, xdg_state, xdg_cache, xdg_rt, plugin_sec):
        os.makedirs(d, mode=0o700, exist_ok=True)
        os.chmod(d, 0o700)
    env.update({
        "HOME": home,
        "XDG_CONFIG_HOME": xdg_cfg,
        "XDG_STATE_HOME": xdg_state,
        "XDG_CACHE_HOME": xdg_cache,
        "XDG_RUNTIME_DIR": xdg_rt,
        "SLOPOPS_PLUGIN_SECRETS_DIR": plugin_sec,
        "T3ENVS_NO_MINT": "1",
        "PYTHONDONTWRITEBYTECODE": "1",
    })
    if extra:
        for k, v in extra.items():
            if v is None:
                env.pop(k, None)
            else:
                env[k] = v
    if "PATH" in env:
        env["PATH"] = _defer_shim_path(env["PATH"])
    return env


def write_executable(path, content):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8") as f:
        f.write(content)
    os.chmod(path, 0o755)
    return path


class MockHttpServer:
    """Context-managed local loopback HTTP server backed by a handler callback."""

    def __init__(self, handler_fn):
        self.handler_fn = handler_fn
        self.requests = []
        self._lock = threading.Lock()
        self.server = None
        self.thread = None

    def __enter__(self):
        parent = self

        class Handler(http.server.BaseHTTPRequestHandler):
            def _handle(self):
                length = int(self.headers.get("Content-Length") or 0)
                body = self.rfile.read(length) if length > 0 else b""
                rec = {
                    "method": self.command,
                    "path": self.path,
                    "headers": {k.lower(): v for k, v in self.headers.items()},
                    "body": body.decode("utf-8", "replace"),
                }
                with parent._lock:
                    parent.requests.append(rec)
                status, resp_headers, payload = parent.handler_fn(rec)
                if isinstance(payload, (dict, list)):
                    raw = json.dumps(payload).encode("utf-8")
                    ct = "application/json"
                elif isinstance(payload, str):
                    raw = payload.encode("utf-8")
                    ct = "application/json"
                else:
                    raw = payload
                    ct = "application/octet-stream"
                self.send_response(status)
                sent_ct = False
                for hk, hv in (resp_headers or {}).items():
                    if hk.lower() == "content-type":
                        sent_ct = True
                    self.send_header(hk, hv)
                if not sent_ct:
                    self.send_header("Content-Type", ct)
                if "content-length" not in {k.lower() for k in (resp_headers or {})}:
                    self.send_header("Content-Length", str(len(raw)))
                self.end_headers()
                self.wfile.write(raw)

            do_GET = _handle
            do_POST = _handle

            def log_message(self, fmt, *args):
                pass

        self.server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        self.port = self.server.server_address[1]
        self.url = f"http://127.0.0.1:{self.port}"
        self.thread = threading.Thread(target=self.server.serve_forever, kwargs={"poll_interval": 0.01}, daemon=True)
        self.thread.start()
        return self

    def __exit__(self, exc_type, exc, tb):
        if self.server:
            self.server.shutdown()
            self.server.server_close()
        if self.thread:
            self.thread.join(timeout=3)


class TestEnvLoader(unittest.TestCase):
    def run_loader(self, env, load_args="", probe_keys=None):
        keys = probe_keys or [
            "VERCEL_TOKEN", "VERCEL_TEAM_ID", "SENTRY_TOKEN", "SENTRY_ORG",
            "SENTRY_URL", "POSTHOG_KEY", "POSTHOG_URL", "EVIL_KEY", "LD_PRELOAD",
        ]
        script = (
            f'source "{SCRIPTS_DIR}/_env.sh"\n'
            f'slopops_load_env {load_args}\n'
            'python3 -B -c "import json, os, sys; print(json.dumps({k: os.environ.get(k) for k in sys.argv[1:]}))" '
            + " ".join(shlex.quote(k) for k in keys)
        )
        r = subprocess.run(["bash", "-c", script], env=env, capture_output=True, text=True, timeout=10)
        self.assertEqual(r.returncode, 0, r.stderr)
        return json.loads(r.stdout)

    def test_parsing_security_and_precedence(self):
        with tempfile.TemporaryDirectory() as td:
            env = make_clean_env(td, {"VERCEL_TEAM_ID": "from-caller-env"})
            marker = os.path.join(td, "pwned")
            xdg_file = os.path.join(env["XDG_CONFIG_HOME"], "slopops", "secrets.env")
            os.makedirs(os.path.dirname(xdg_file), exist_ok=True)
            # Mix CRLF, export prefix, quotes, shell metachars, inline comments, base64 '=', and forbidden keys.
            with open(xdg_file, "wb") as f:
                f.write(
                    (
                        f'VERCEL_TOKEN="tok$HOME$(touch {marker})==#keep"\r\n'
                        f"export SENTRY_TOKEN='single`touch {marker}`*glob'\r\n"
                        "SENTRY_URL=https://sentry.selfhosted.example   # uncomment for self-hosted\r\n"
                        "POSTHOG_KEY=abc#123   # trailing comment # two\r\n"
                        "VERCEL_TEAM_ID=from-xdg\r\n"
                        "SENTRY_ORG=\r\n"
                        "EVIL_KEY=should-ignore\r\n"
                        "LD_PRELOAD=/tmp/evil.so\r\n"
                        "POSTHOG_URL=https://eu.posthog.com"  # intentionally no trailing newline
                    ).encode("utf-8")
                )

            plug_file = os.path.join(env["SLOPOPS_PLUGIN_SECRETS_DIR"], "secrets.env")
            with open(plug_file, "w", encoding="utf-8") as f:
                f.write("SENTRY_ORG=from-plugin-fallback\nPOSTHOG_KEY=should-not-win\n")

            loaded = self.run_loader(env)
            self.assertFalse(os.path.exists(marker), "command substitution must never execute")
            self.assertEqual(loaded["VERCEL_TOKEN"], f"tok$HOME$(touch {marker})==#keep")
            self.assertEqual(loaded["SENTRY_TOKEN"], f"single`touch {marker}`*glob")
            self.assertEqual(loaded["SENTRY_URL"], "https://sentry.selfhosted.example")
            self.assertEqual(loaded["POSTHOG_KEY"], "abc#123")
            self.assertEqual(loaded["VERCEL_TEAM_ID"], "from-caller-env")
            # Empty SENTRY_ORG= in XDG must NOT clobber plugin-dir fallback.
            self.assertEqual(loaded["SENTRY_ORG"], "from-plugin-fallback")
            self.assertEqual(loaded["POSTHOG_URL"], "https://eu.posthog.com")
            self.assertIsNone(loaded["EVIL_KEY"])
            self.assertIsNone(loaded["LD_PRELOAD"])

            # Scoped load exports only requested key.
            scoped = self.run_loader(env, load_args="VERCEL_TOKEN")
            self.assertEqual(scoped["VERCEL_TOKEN"], f"tok$HOME$(touch {marker})==#keep")
            self.assertIsNone(scoped["SENTRY_TOKEN"])
            self.assertIsNone(scoped["POSTHOG_KEY"])

    def test_refuses_symlinked_plugin_secrets(self):
        with tempfile.TemporaryDirectory() as td:
            env = make_clean_env(td)
            real = os.path.join(td, "outside.env")
            with open(real, "w", encoding="utf-8") as f:
                f.write("VERCEL_TOKEN=should-not-load\n")
            os.symlink(real, os.path.join(env["SLOPOPS_PLUGIN_SECRETS_DIR"], "secrets.env"))
            loaded = self.run_loader(env)
            self.assertIsNone(loaded["VERCEL_TOKEN"])

    def test_resolve_python_shim_bypass_and_fallbacks(self):
        with tempfile.TemporaryDirectory() as td:
            mise_dir = os.path.join(td, "mise", "shims")
            vp_dir = os.path.join(td, ".vite-plus", "bin")
            dir_trap = os.path.join(td, "dirtrap")
            real_dir = os.path.join(td, "my real bin")
            cwd_trap = os.path.join(td, "cwdtrap")
            os.makedirs(os.path.join(dir_trap, "python3"), mode=0o755)
            os.makedirs(cwd_trap, mode=0o755)
            write_executable(os.path.join(mise_dir, "python3"), "#!/usr/bin/env bash\necho mise\n")
            write_executable(os.path.join(vp_dir, "python3"), "#!/usr/bin/env bash\necho vp\n")
            write_executable(os.path.join(real_dir, "python3"), "#!/usr/bin/env bash\necho real\n")
            write_executable(os.path.join(cwd_trap, "python3"), "#!/usr/bin/env bash\necho cwd\n")

            def probe_resolve(path_val):
                env = make_clean_env(td, {"PATH": path_val})
                script = (
                    'set -euo pipefail\n'
                    f'source "{SCRIPTS_DIR}/_env.sh"\n'
                    'orig_path="${PATH:-}"\n'
                    'slopops_resolve_python\n'
                    'printf "%s\\n%s\\n" "$SLOPOPS_PYTHON" "$PATH"\n'
                    '[[ "$orig_path" == "${PATH:-}" ]]\n'
                )
                r = subprocess.run(
                    [resolve_real_bin("bash") or "/usr/bin/bash", "-c", script],
                    cwd=cwd_trap,
                    env=env,
                    capture_output=True,
                    text=True,
                    timeout=10,
                )
                self.assertEqual(r.returncode, 0, r.stderr)
                return r.stdout.splitlines()[0]

            # Trailing slashes on mise/shims & .vite-plus/bin, empty PATH component (::),
            # directory-named python3, and spaces in real PATH dir all bypass shims safely.
            path_full = f"::{mise_dir}/:{vp_dir}/:{dir_trap}:{real_dir}"
            self.assertEqual(probe_resolve(path_full), os.path.join(real_dir, "python3"))

            # When only a shim exists, fall back cleanly to the shim.
            self.assertEqual(probe_resolve(f"{mise_dir}/"), os.path.join(mise_dir, "python3"))
            self.assertEqual(probe_resolve(f"{vp_dir}"), os.path.join(vp_dir, "python3"))

            # When python3 is completely absent (even empty PATH), resolves to "python3"
            # safely under `set -u` without executing ./python3 in CWD.
            self.assertEqual(probe_resolve(dir_trap), "python3")
            self.assertEqual(probe_resolve(""), "python3")


class TestHttpHelper(unittest.TestCase):
    def test_validate_base_url(self):
        self.assertEqual(_http.validate_base_url("https://sentry.example/sub/"), "https://sentry.example/sub")
        for bad in (
            "",
            "file:///etc/passwd",
            "ftp://example.com",
            "https://user:pass@example.com",
            "https://example.com?a=1",
            "https://example.com#frag",
            "https://example.com/a b",
            "https://example.com\nX-Inject: 1",
        ):
            with self.assertRaises(_http.HttpError, msg=f"expected rejection for {bad!r}"):
                _http.validate_base_url(bad)

    def test_redirect_strips_auth_cross_origin_and_blocks_downgrade(self):
        # Server B receives cross-origin redirected request; verify Authorization was stripped.
        with MockHttpServer(lambda req: (200, {}, {"auth": req["headers"].get("authorization"), "ua": req["headers"].get("user-agent")})) as srv_b:
            with MockHttpServer(lambda req: (302, {"Location": f"{srv_b.url}/target"}, b"")) as srv_a:
                data, _ = _http.fetch_json(f"{srv_a.url}/start", token="test-token", service="Test")
                self.assertIsNone(data["auth"], "Authorization must be stripped on cross-origin redirect")
                self.assertEqual(data["ua"], _http.USER_AGENT)

        # Scheme downgrade https -> http, non-http, userinfo, and Cookie/Proxy-Authorization stripping via SafeRedirectHandler.
        handler = _http.SafeRedirectHandler()
        req = urllib.request.Request(
            "https://example.com/a",
            headers={
                "Authorization": "Bearer dummy-tok",
                "Proxy-Authorization": "Basic abc",
                "Cookie": "sid=secret",
            },
        )
        with self.assertRaises(urllib.error.HTTPError) as ctx1:
            handler.redirect_request(req, None, 302, "Found", {}, "http://example.com/b")
        ctx1.exception.close()
        with self.assertRaises(urllib.error.HTTPError) as ctx2:
            handler.redirect_request(req, None, 302, "Found", {}, "file:///etc/passwd")
        ctx2.exception.close()
        with self.assertRaises(urllib.error.HTTPError) as ctx3:
            handler.redirect_request(req, None, 302, "Found", {}, "https://u:p@example.com/b")
        ctx3.exception.close()
        cross_req = handler.redirect_request(req, None, 302, "Found", {}, "https://other.example/b")
        lower_hdrs = {k.lower() for k in list(cross_req.headers) + list(cross_req.unredirected_hdrs)}
        self.assertNotIn("authorization", lower_hdrs)
        self.assertNotIn("proxy-authorization", lower_hdrs)
        self.assertNotIn("cookie", lower_hdrs)

    def test_size_cap_and_token_redaction(self):
        with MockHttpServer(lambda req: (200, {}, {"pad": "x" * 2048})) as srv:
            with self.assertRaises(_http.HttpError) as ctx:
                _http.fetch_json(f"{srv.url}/big", max_bytes=256, service="Test")
            self.assertIn("too large", ctx.exception.message)

        sanitized = _http.sanitize_error("failed with dummy-tok-999\nline2", ("dummy-tok-999",))
        self.assertNotIn("dummy-tok-999", sanitized)
        self.assertIn("[redacted]", sanitized)

    def test_safe_cache_never_uses_tmp_and_enforces_perms(self):
        with tempfile.TemporaryDirectory() as td:
            old_env = dict(os.environ)
            try:
                os.environ["HOME"] = os.path.join(td, "h")
                os.environ["XDG_CACHE_HOME"] = os.path.join(td, "cache")
                os.environ.pop("XDG_RUNTIME_DIR", None)
                cdir = _http.get_cache_dir()
                self.assertIsNotNone(cdir)
                self.assertTrue(cdir.startswith(os.environ["XDG_CACHE_HOME"]))
                self.assertEqual(stat.S_IMODE(os.lstat(cdir).st_mode), 0o700)

                _http.write_cache("unit", {"k": 1}, {"ok": True})
                self.assertEqual(_http.read_cache("unit", {"k": 1}, 60), {"ok": True})
                self.assertIsNone(_http.read_cache("unit", {"k": 1}, -1))

                # Unowned/loose XDG_RUNTIME_DIR falls back to XDG_CACHE_HOME instead of /tmp.
                loose_rt = os.path.join(td, "loose-rt")
                os.makedirs(loose_rt, mode=0o755)
                os.chmod(loose_rt, 0o755)
                os.environ["XDG_RUNTIME_DIR"] = loose_rt
                self.assertTrue(_http.get_cache_dir().startswith(os.environ["XDG_CACHE_HOME"]))

                # Bounded cache pruning trims expired/excess cache files and stale .tmp-* leftovers.
                cdir2 = _http.get_cache_dir()
                old_ts = time.time() - 7200
                for idx in range(75):
                    p = os.path.join(cdir2, f"stale-{idx:03d}.json")
                    with open(p, "w", encoding="utf-8") as f:
                        f.write('{"ts":0,"value":{}}')
                    os.chmod(p, 0o600)
                    if idx < 10:
                        os.utime(p, (old_ts, old_ts))
                stale_tmp = os.path.join(cdir2, ".tmp-99999-1")
                with open(stale_tmp, "w", encoding="utf-8") as f:
                    f.write("partial")
                os.utime(stale_tmp, (old_ts, old_ts))
                _http.write_cache("unit", {"k": "prune-trigger"}, {"ok": True})
                remaining_json = [n for n in os.listdir(cdir2) if n.endswith(".json")]
                self.assertLessEqual(len(remaining_json), _http.CACHE_MAX_FILES)
                self.assertFalse(os.path.exists(stale_tmp))
            finally:
                os.environ.clear()
                os.environ.update(old_env)

    def test_keepalive_connection_reuse_and_stale_reconnect(self):
        # 1. Verify HTTP/1.1 keep-alive reuses a single TCP connection across 25 requests.
        accepted_conns = set()

        class KeepAliveHandler(http.server.BaseHTTPRequestHandler):
            protocol_version = "HTTP/1.1"
            disable_nagle_algorithm = True

            def do_POST(self):
                accepted_conns.add(self.client_address)
                ln = int(self.headers.get("Content-Length") or 0)
                if ln:
                    self.rfile.read(ln)
                raw = b'{"results":[[42]]}'
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(raw)))
                self.end_headers()
                self.wfile.write(raw)

            def log_message(self, fmt, *args):
                pass

        srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), KeepAliveHandler)
        url = f"http://127.0.0.1:{srv.server_address[1]}/q"
        th = threading.Thread(target=srv.serve_forever, kwargs={"poll_interval": 0.01}, daemon=True)
        th.start()
        try:
            _http._close_all_conns()
            for _ in range(25):
                data, _ = _http.fetch_json(url, token="tok", method="POST", body={"q": 1}, service="Test")
                self.assertEqual(data["results"], [[42]])
            self.assertEqual(len(accepted_conns), 1, f"expected 1 pooled TCP connection, got {len(accepted_conns)}")
        finally:
            _http._close_all_conns()
            srv.shutdown()
            srv.server_close()
            th.join(timeout=3)

        # 2. Stale keep-alive socket: GET retries once and succeeds; non-idempotent
        #    POST/PUT/PATCH/DELETE NEVER blindly retry when dropped after receiving request.
        state = {"drop_next": False, "seen": []}
        state_lock = threading.Lock()

        class DropOnceHandler(http.server.BaseHTTPRequestHandler):
            protocol_version = "HTTP/1.1"
            disable_nagle_algorithm = True

            def _handle(self):
                ln = int(self.headers.get("Content-Length") or 0)
                if ln:
                    self.rfile.read(ln)
                with state_lock:
                    state["seen"].append((self.command, self.path, self.client_address))
                    should_drop = state["drop_next"]
                    if should_drop:
                        state["drop_next"] = False
                if should_drop:
                    # Abruptly drop keep-alive socket after reading request -> RemoteDisconnected.
                    self.close_connection = True
                    return
                raw = json.dumps({"ok": True, "method": self.command}).encode("utf-8")
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(raw)))
                self.end_headers()
                self.wfile.write(raw)

            do_GET = _handle
            do_POST = _handle
            do_PUT = _handle
            do_PATCH = _handle
            do_DELETE = _handle

            def log_message(self, fmt, *args):
                pass

        srv2 = http.server.ThreadingHTTPServer(("127.0.0.1", 0), DropOnceHandler)
        url2 = f"http://127.0.0.1:{srv2.server_address[1]}/item"
        th2 = threading.Thread(target=srv2.serve_forever, kwargs={"poll_interval": 0.01}, daemon=True)
        th2.start()
        try:
            _http._close_all_conns()
            # Prime pooled connection.
            d0, _ = _http.fetch_json(url2, method="GET", service="Test")
            self.assertEqual(d0["method"], "GET")
            # Next GET hits dropped pooled socket -> safely retries once on a fresh socket!
            state["seen"].clear()
            state["drop_next"] = True
            d1, _ = _http.fetch_json(url2, method="GET", service="Test")
            self.assertEqual(d1["method"], "GET")
            self.assertEqual(len(state["seen"]), 2, "GET on stale keep-alive socket must retry once")
            self.assertNotEqual(state["seen"][0][2], state["seen"][1][2])

            # Non-idempotent mutations must NOT retry when dropped after sending on a pooled socket.
            for mut in ("POST", "PUT", "PATCH", "DELETE"):
                _http._close_all_conns()
                _http.fetch_json(url2, method="GET", service="Test")  # prime pool
                state["seen"].clear()
                state["drop_next"] = True
                with self.assertRaises(_http.HttpError):
                    _http.fetch_json(url2, method=mut, body={"x": 1}, service="Test")
                self.assertEqual(
                    len(state["seen"]),
                    1,
                    f"{mut} must NEVER retry automatically on dropped keep-alive socket",
                )
                # Verify dropped socket was closed and not returned to pool.
                with _http._POOL_LOCK:
                    self.assertEqual(len(_http._CONN_POOL), 0)
        finally:
            _http._close_all_conns()
            srv2.shutdown()
            srv2.server_close()
            th2.join(timeout=3)

        # 3. Cross-host pool isolation, TLS context key isolation, no credential bleed,
        #    and direct fetch_json redirect/size-cap hardening.
        import ssl as _ssl
        ctx_a = _ssl.create_default_context()
        ctx_b = _ssl.create_default_context()
        self.assertNotEqual(
            _http._pool_key("https", "example.com", 443, ctx_a),
            _http._pool_key("https", "example.com", 443, ctx_b),
        )
        self.assertNotEqual(
            _http._pool_key("http", "example.com", 80, None),
            _http._pool_key("https", "example.com", 80, ctx_a),
        )

        class IsolationHandler(http.server.BaseHTTPRequestHandler):
            protocol_version = "HTTP/1.1"
            disable_nagle_algorithm = True

            def _handle(self):
                ln = int(self.headers.get("Content-Length") or 0)
                body = self.rfile.read(ln) if ln else b""
                if self.path == "/redir-file":
                    self.send_response(302)
                    self.send_header("Location", "file:///etc/passwd")
                    self.send_header("Content-Length", "0")
                    self.end_headers()
                    return
                if self.path == "/redir-userinfo":
                    self.send_response(302)
                    self.send_header("Location", f"http://u:p@127.0.0.1:{self.server.server_address[1]}/echo")
                    self.send_header("Content-Length", "0")
                    self.end_headers()
                    return
                if self.path == "/redir-bigbody":
                    big = b"x" * 70000
                    self.send_response(302)
                    self.send_header("Location", "/echo")
                    self.send_header("Content-Length", str(len(big)))
                    self.end_headers()
                    self.wfile.write(big)
                    return
                if self.path == "/redir-303":
                    self.send_response(303)
                    self.send_header("Location", "/echo")
                    self.send_header("Content-Length", "0")
                    self.end_headers()
                    return
                raw = json.dumps({
                    "port": self.server.server_address[1],
                    "method": self.command,
                    "auth": self.headers.get("Authorization"),
                    "ct": self.headers.get("Content-Type"),
                    "bodyLen": len(body),
                }).encode("utf-8")
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(raw)))
                self.end_headers()
                self.wfile.write(raw)

            do_GET = _handle
            do_POST = _handle

            def log_message(self, fmt, *args):
                pass

        srv_a = http.server.ThreadingHTTPServer(("127.0.0.1", 0), IsolationHandler)
        srv_b = http.server.ThreadingHTTPServer(("127.0.0.1", 0), IsolationHandler)
        th_a = threading.Thread(target=srv_a.serve_forever, kwargs={"poll_interval": 0.01}, daemon=True)
        th_b = threading.Thread(target=srv_b.serve_forever, kwargs={"poll_interval": 0.01}, daemon=True)
        th_a.start()
        th_b.start()
        try:
            _http._close_all_conns()
            url_a = f"http://127.0.0.1:{srv_a.server_address[1]}"
            url_b = f"http://127.0.0.1:{srv_b.server_address[1]}"
            da1, _ = _http.fetch_json(f"{url_a}/echo", token="secret-A", service="Test")
            self.assertEqual(da1["auth"], "Bearer secret-A")
            # Next unauthenticated call on SAME pooled socket and on OTHER host must NOT see secret-A.
            da2, _ = _http.fetch_json(f"{url_a}/echo", token=None, service="Test")
            self.assertIsNone(da2["auth"])
            db1, _ = _http.fetch_json(f"{url_b}/echo", token=None, service="Test")
            self.assertIsNone(db1["auth"])
            self.assertEqual(db1["port"], srv_b.server_address[1])

            # Direct fetch_json validation & redirect guards: invalid method, initial userinfo,
            # multi-token Connection: keep-alive, close, file://, userinfo, oversized redirect body, POST->303->GET.
            with self.assertRaises(_http.HttpError):
                _http.fetch_json(f"{url_a}/echo", method="GET\r\nX:1", service="Test")
            with self.assertRaises(_http.HttpError):
                _http.fetch_json(f"http://u:p@127.0.0.1:{srv_a.server_address[1]}/echo", service="Test")
            self.assertTrue(_http._header_has_close({"Connection": "keep-alive, Close"}))
            self.assertFalse(_http._header_has_close({"Connection": "keep-alive"}))
            with self.assertRaises(_http.HttpError):
                _http.fetch_json(f"{url_a}/redir-file", service="Test")
            with self.assertRaises(_http.HttpError):
                _http.fetch_json(f"{url_a}/redir-userinfo", service="Test")
            d_big, _ = _http.fetch_json(f"{url_a}/redir-bigbody", service="Test")
            self.assertEqual(d_big["method"], "GET")
            # Follow-up request after oversized redirect must still succeed cleanly (no poisoned socket!).
            d_after, _ = _http.fetch_json(f"{url_a}/echo", service="Test")
            self.assertEqual(d_after["method"], "GET")
            # POST -> 303 converts to GET without body or Content-Type.
            d_303, _ = _http.fetch_json(f"{url_a}/redir-303", method="POST", body={"k": 1}, service="Test")
            self.assertEqual(d_303["method"], "GET")
            self.assertIsNone(d_303["ct"])
            self.assertEqual(d_303["bodyLen"], 0)

            # Proactive peer-FIN detection in _acquire_conn evicts a closed idle TCP socket
            # BEFORE sending POST, so POST succeeds cleanly on attempt 1.
            _http._close_all_conns()
            _http.fetch_json(f"{url_a}/echo", method="GET", service="Test")
            with _http._POOL_LOCK:
                key_a = _http._pool_key("http", "127.0.0.1", srv_a.server_address[1], None)
                self.assertIn(key_a, _http._CONN_POOL)
                pooled_conn = _http._CONN_POOL[key_a][0][0]
            # Simulate server closing idle connection from client's perspective via local EOF socketpair.
            sp_a, sp_b = socket.socketpair()
            try:
                old_sock = pooled_conn.sock
                pooled_conn.sock = sp_a
                sp_b.close()  # triggers immediate FIN/EOF on sp_a
                if old_sock is not None:
                    old_sock.close()
                d_post_ok, _ = _http.fetch_json(f"{url_a}/echo", method="POST", body={"a": 1}, service="Test")
                self.assertEqual(d_post_ok["method"], "POST")
            finally:
                sp_a.close()
                sp_b.close()
        finally:
            _http._close_all_conns()
            srv_a.shutdown()
            srv_a.server_close()
            srv_b.shutdown()
            srv_b.server_close()
            th_a.join(timeout=3)
            th_b.join(timeout=3)

    def test_cache_security_corrupt_fifo_symlink_and_concurrent_prune(self):
        with tempfile.TemporaryDirectory() as td:
            old_env = dict(os.environ)
            try:
                os.environ["HOME"] = os.path.join(td, "h")
                os.environ["XDG_CACHE_HOME"] = os.path.join(td, "cache")
                os.environ.pop("XDG_RUNTIME_DIR", None)
                cdir = _http.get_cache_dir()
                self.assertIsNotNone(cdir)

                # Invalid prefix rejected cleanly (writes nothing outside cache dir).
                _http.write_cache("../escape", {"a": 1}, {"x": 1})
                self.assertIsNone(_http.read_cache("../escape", {"a": 1}, 60))
                self.assertEqual(
                    [n for n in os.listdir(os.path.dirname(cdir)) if n.startswith("escape-")],
                    [],
                )

                # Symlink at cache entry is refused by O_NOFOLLOW.
                outside = os.path.join(td, "outside.json")
                with open(outside, "w", encoding="utf-8") as f:
                    json.dump({"ts": time.time(), "value": {"pwn": True}}, f)
                os.chmod(outside, 0o600)
                sym_path = _http._cache_path("sym", {"k": 1})
                os.symlink(outside, sym_path)
                self.assertIsNone(_http.read_cache("sym", {"k": 1}, 60))

                # FIFO at cache entry never hangs (O_NONBLOCK) and returns None.
                fifo_path = _http._cache_path("fifo", {"k": 1})
                os.mkfifo(fifo_path, 0o600)
                self.assertIsNone(_http.read_cache("fifo", {"k": 1}, 60))

                # Malformed/corrupt JSON, boolean/NaN/Infinity ts, non-dict JSON, and loose 0640 permissions return None.
                for idx, content in enumerate((
                    "{broken",
                    "[1,2,3]",
                    '{"ts":true,"value":1}',
                    '{"ts":null,"value":1}',
                    '{"ts":NaN,"value":1}',
                    '{"ts":Infinity,"value":1}',
                )):
                    p = _http._cache_path(f"bad{idx}", {"k": 1})
                    with open(p, "w", encoding="utf-8") as f:
                        f.write(content)
                    os.chmod(p, 0o600)
                    self.assertIsNone(_http.read_cache(f"bad{idx}", {"k": 1}, 60))

                loose_p = _http._cache_path("loose", {"k": 1})
                with open(loose_p, "w", encoding="utf-8") as f:
                    json.dump({"ts": time.time(), "value": {"ok": True}}, f)
                os.chmod(loose_p, 0o640)
                self.assertIsNone(_http.read_cache("loose", {"k": 1}, 60))

                # Pruning refuses symlinked cache dir (with or without trailing slash) and leaves
                # existing files inside the target dir + symlinks completely untouched.
                sym_cdir = os.path.join(td, "sym-cdir")
                os.symlink(cdir, sym_cdir)
                _http._prune_cache_dir(sym_cdir, threshold=0, max_files=0, max_age_seconds=0)
                _http._prune_cache_dir(sym_cdir + "/", threshold=0, max_files=0, max_age_seconds=0)
                self.assertTrue(os.path.isfile(loose_p), "pruning via symlinked cdir must not delete target files")
                self.assertTrue(os.path.islink(sym_path), "pruning must not unlink symlink entries")
                self.assertTrue(os.path.isfile(outside))

                # Trailing-slash symlinked XDG_RUNTIME_DIR is refused and falls back to XDG_CACHE_HOME.
                os.environ["XDG_RUNTIME_DIR"] = sym_cdir + "/"
                self.assertTrue(_http.get_cache_dir().startswith(os.environ["XDG_CACHE_HOME"]))
                os.environ.pop("XDG_RUNTIME_DIR", None)

                # Concurrent write_cache + _prune_cache_dir across 8 threads must not crash on FileNotFoundError,
                # must actually persist cache entries (non-vacuous), and every entry must have 0600 permissions.
                def writer(worker_id):
                    for n in range(15):
                        _http.write_cache("conc", {"w": worker_id, "n": n}, {"v": n})
                        if n % 3 == 0:
                            _http._prune_cache_dir(cdir, threshold=8, max_files=16)

                with concurrent.futures.ThreadPoolExecutor(max_workers=8) as pool:
                    list(pool.map(writer, range(8)))

                conc_files = [n for n in os.listdir(cdir) if n.startswith("conc-") and n.endswith(".json")]
                self.assertGreater(len(conc_files), 0, "concurrent write_cache must produce surviving entries")
                for name in conc_files:
                    st = os.lstat(os.path.join(cdir, name))
                    self.assertTrue(stat.S_ISREG(st.st_mode))
                    self.assertEqual(stat.S_IMODE(st.st_mode), 0o600)
                self.assertTrue(os.path.islink(sym_path))
                self.assertTrue(os.path.isfile(outside))
            finally:
                os.environ.clear()
                os.environ.update(old_env)


class TestVercelScript(unittest.TestCase):
    def test_help_and_bad_args(self):
        with tempfile.TemporaryDirectory() as td:
            env = make_clean_env(td)
            r = subprocess.run(["bash", f"{SCRIPTS_DIR}/vercel.sh", "--help"], env=env, capture_output=True, text=True)
            self.assertEqual(r.returncode, 0)
            self.assertIn("Usage: vercel.sh", r.stdout)

            r2 = subprocess.run(["bash", f"{SCRIPTS_DIR}/vercel.sh", "--max-pages", "99"], env=env, capture_output=True, text=True)
            self.assertEqual(r2.returncode, 2)
            r3 = subprocess.run(["bash", f"{SCRIPTS_DIR}/vercel.sh", "--bogus"], env=env, capture_output=True, text=True)
            self.assertEqual(r3.returncode, 2)

    def test_missing_token_unconfigured(self):
        with tempfile.TemporaryDirectory() as td:
            env = make_clean_env(td)
            r = subprocess.run(["bash", f"{SCRIPTS_DIR}/vercel.sh"], env=env, capture_output=True, text=True)
            self.assertEqual(r.returncode, 0)
            d = json.loads(r.stdout)
            self.assertTrue(d.get("unconfigured"))
            self.assertIn("~/.config/slopops/secrets.env", d["error"])
            self.assertEqual(d["rows"], [])

    def test_pagination_dedup_pinning_and_no_projects(self):
        now_ms = int(1796600000 * 1000)

        def handler(req):
            u = urllib.parse.urlsplit(req["path"])
            qs = urllib.parse.parse_qs(u.query)
            if u.path == "/v9/projects":
                return 200, {}, {"projects": [{"id": "prj_1", "name": "alpha"}, {"id": "prj_2", "name": "beta"}]}
            if u.path == "/v6/deployments":
                self.assertEqual(qs.get("limit"), ["100"])
                until = (qs.get("until") or [None])[0]
                if until is None:
                    return 200, {}, {
                        "deployments": [
                            {"uid": "d1", "projectId": "prj_1", "state": "ERROR", "createdAt": now_ms, "url": "alpha-1.vercel.app"},
                            {"uid": "d2", "projectId": "prj_1", "readyState": "READY", "created": now_ms - 60000, "url": "https://alpha-0.vercel.app"},
                        ],
                        "pagination": {"next": 2000},
                    }
                if until == "2000":
                    return 200, {}, {
                        "deployments": [
                            # Duplicate uid d1 should not be double-counted!
                            {"uid": "d1", "projectId": "prj_1", "state": "ERROR", "createdAt": now_ms, "url": "alpha-1.vercel.app"},
                            {"uid": "d3", "projectId": "prj_2", "state": "READY", "createdAt": now_ms - 10000, "url": "beta.vercel.app"},
                        ],
                        "pagination": {"next": 1000},
                    }
                if until == "1000":
                    return 200, {}, {
                        "deployments": [
                            {"uid": "d4", "projectId": "prj_3", "name": "gamma", "state": "ERROR", "createdAt": now_ms - 5000, "url": "gamma.vercel.app"},
                        ],
                        "pagination": {"next": 500},  # 4th page exists -> truncated: true
                    }
            return 404, {}, {}

        with MockHttpServer(handler) as srv, tempfile.TemporaryDirectory() as td:
            env = make_clean_env(td, {"VERCEL_TOKEN": "dummy-vercel-tok", "VERCEL_API_URL": srv.url})
            r = subprocess.run(["bash", f"{SCRIPTS_DIR}/vercel.sh", "--team-id", "team/special", "--team-id", ""], env=env, capture_output=True, text=True)
            self.assertEqual(r.returncode, 0)
            d = json.loads(r.stdout)
            self.assertNotIn("error", d)
            self.assertTrue(d.get("truncated"))
            # Confirm teamId was URL-encoded and capped at 3 deployment pages + 1 project page = 4 requests.
            dep_reqs = [x for x in srv.requests if x["path"].startswith("/v6/deployments")]
            self.assertEqual(len(dep_reqs), 3)
            self.assertIn("teamId=team%2Fspecial", dep_reqs[0]["path"])
            self.assertEqual(dep_reqs[0]["headers"]["authorization"], "Bearer dummy-vercel-tok")
            # Pinned rows come first: alpha (1 err, not 2!) and gamma (1 err), then beta.
            by_name = {row["name"]: row for row in d["rows"]}
            self.assertTrue(by_name["alpha"]["pinned"])
            self.assertEqual(by_name["alpha"]["errs"], 1)
            self.assertEqual(by_name["alpha"]["url"], "https://alpha-1.vercel.app")
            self.assertFalse(by_name["beta"]["pinned"])

            # --no-projects skips /v9/projects.
            srv.requests.clear()
            r2 = subprocess.run(["bash", f"{SCRIPTS_DIR}/vercel.sh", "--no-projects"], env=env, capture_output=True, text=True)
            self.assertEqual(r2.returncode, 0)
            self.assertFalse(any(x["path"].startswith("/v9/projects") for x in srv.requests))

    def test_fail_closed_401_and_429_without_leaking_token(self):
        def handler(req):
            if "until=2000" in req["path"]:
                return 429, {"Retry-After": "45"}, {"error": "rate limit"}
            if req["path"].startswith("/v9/projects"):
                return 200, {}, {"projects": []}
            return 200, {}, {"deployments": [{"uid": "d1", "projectId": "p1", "state": "READY", "createdAt": 1000}], "pagination": {"next": 2000}}

        with MockHttpServer(handler) as srv, tempfile.TemporaryDirectory() as td:
            env = make_clean_env(td, {"VERCEL_TOKEN": "test-vercel-tok", "VERCEL_API_URL": srv.url})
            r = subprocess.run(["bash", f"{SCRIPTS_DIR}/vercel.sh"], env=env, capture_output=True, text=True)
            d = json.loads(r.stdout)
            self.assertIn("429", d["error"])
            self.assertEqual(d.get("retryAfter"), 45)
            self.assertEqual(d["rows"], [])
            self.assertNotIn("test-vercel-tok", r.stdout + r.stderr)

            # Invalid VERCEL_API_URL scheme rejected.
            r_bad_url = subprocess.run(
                ["bash", f"{SCRIPTS_DIR}/vercel.sh"],
                env=make_clean_env(td, {"VERCEL_TOKEN": "test-vercel-tok", "VERCEL_API_URL": "file:///etc/passwd"}),
                capture_output=True, text=True,
            )
            self.assertIn("scheme must be http or https", json.loads(r_bad_url.stdout)["error"])

        # HTTP 401 and /v9/projects fail-closed without leaking token.
        with MockHttpServer(lambda req: (401, {}, {"error": "unauthorized"})) as srv401, tempfile.TemporaryDirectory() as td:
            env = make_clean_env(td, {"VERCEL_TOKEN": "test-vercel-tok", "VERCEL_API_URL": srv401.url})
            r = subprocess.run(["bash", f"{SCRIPTS_DIR}/vercel.sh"], env=env, capture_output=True, text=True)
            d = json.loads(r.stdout)
            self.assertIn("401", d["error"])
            self.assertEqual(d["rows"], [])
            self.assertNotIn("test-vercel-tok", r.stdout + r.stderr)

        with MockHttpServer(lambda req: (500, {}, {"error": "boom"}) if req["path"].startswith("/v9/projects") else (200, {}, {"deployments": [], "pagination": {"next": None}})) as srv_pfail, tempfile.TemporaryDirectory() as td:
            env = make_clean_env(td, {"VERCEL_TOKEN": "test-vercel-tok", "VERCEL_API_URL": srv_pfail.url})
            d = json.loads(subprocess.run(["bash", f"{SCRIPTS_DIR}/vercel.sh"], env=env, capture_output=True, text=True).stdout)
            self.assertIn("500", d["error"])
            self.assertEqual(d["rows"], [])


class TestSentryScript(unittest.TestCase):
    def test_missing_var_specificity(self):
        with tempfile.TemporaryDirectory() as td:
            env = make_clean_env(td)
            d = json.loads(subprocess.run(["bash", f"{SCRIPTS_DIR}/sentry.sh"], env=env, capture_output=True, text=True).stdout)
            self.assertIn("SENTRY_TOKEN and SENTRY_ORG", d["error"])
            self.assertTrue(d.get("unconfigured"))

            env_tok = make_clean_env(td, {"SENTRY_TOKEN": "dummy-sentry-tok"})
            d2 = json.loads(subprocess.run(["bash", f"{SCRIPTS_DIR}/sentry.sh"], env=env_tok, capture_output=True, text=True).stdout)
            self.assertIn("No SENTRY_ORG", d2["error"])
            self.assertTrue(d2.get("halfConfigured"))
            self.assertFalse(d2.get("unconfigured", False))

            env_org = make_clean_env(td, {"SENTRY_ORG": "acme"})
            d3 = json.loads(subprocess.run(["bash", f"{SCRIPTS_DIR}/sentry.sh"], env=env_org, capture_output=True, text=True).stdout)
            self.assertIn("No SENTRY_TOKEN", d3["error"])
            self.assertTrue(d3.get("halfConfigured"))
            self.assertFalse(d3.get("unconfigured", False))

    def test_link_pagination_trailing_slash_and_cross_origin_refusal(self):
        def handler(req):
            if "cursor=page2" in req["path"]:
                link = f'<http://127.0.0.1:{srv.port}/api/0/organizations/acme/issues/?cursor=page3>; rel="next"; results="true"'
                return 200, {"Link": link}, [
                    {"id": "1", "title": "dup", "count": "5", "level": "error", "project": {"name": "web"}},
                    {"id": "2", "title": "second", "count": "3", "level": "warning", "project": {"name": "api"}},
                ]
            link = f'<http://127.0.0.1:{srv.port}/api/0/organizations/acme/issues/?cursor=page2>; rel="next"; results="true"'
            return 200, {"Link": link}, [
                {"id": "1", "title": "first", "count": "5", "level": "error", "project": {"name": "web"}, "permalink": "https://sentry.example/1"},
            ]

        with MockHttpServer(handler) as srv, tempfile.TemporaryDirectory() as td:
            env = make_clean_env(td, {"SENTRY_TOKEN": "dummy-sentry-tok", "SENTRY_ORG": "acme"})
            # Pass trailing slash in --url and empty --org "" (must not clobber SENTRY_ORG).
            r = subprocess.run(
                ["bash", f"{SCRIPTS_DIR}/sentry.sh", "--url", srv.url + "///", "--org", "", "--max-pages", "2"],
                env=env, capture_output=True, text=True,
            )
            d = json.loads(r.stdout)
            self.assertNotIn("error", d)
            self.assertTrue(d.get("truncated"))
            self.assertEqual(d["total"], 8)  # 5 + 3 (id=1 deduplicated)
            self.assertEqual(len(d["groups"]), 2)

            # Path traversal org rejected.
            r_bad = subprocess.run(
                ["bash", f"{SCRIPTS_DIR}/sentry.sh", "--org", "../admin", "--url", srv.url],
                env=env, capture_output=True, text=True,
            )
            self.assertIn("Invalid SENTRY_ORG", json.loads(r_bad.stdout)["error"])

        # Cross-origin Link header must fail closed without sending token to evil host!
        with MockHttpServer(lambda req: (200, {"Link": '<https://evil.example/steal?cursor=x>; rel="next"; results="true"'}, [{"id": "1", "title": "a", "count": "1", "project": {"name": "p"}}])) as srv_evil:
            with tempfile.TemporaryDirectory() as td:
                env = make_clean_env(td, {"SENTRY_TOKEN": "dummy-sentry-secret", "SENTRY_ORG": "acme"})
                r = subprocess.run(["bash", f"{SCRIPTS_DIR}/sentry.sh", "--url", srv_evil.url], env=env, capture_output=True, text=True)
                d = json.loads(r.stdout)
                self.assertIn("origin mismatch", d["error"])
                self.assertNotIn("dummy-sentry-secret", r.stdout + r.stderr)

        # Non-list 200 JSON must return error, not silent empty groups.
        with MockHttpServer(lambda req: (200, {}, {"detail": "login required"})) as srv_obj:
            with tempfile.TemporaryDirectory() as td:
                env = make_clean_env(td, {"SENTRY_TOKEN": "dummy-sentry-tok", "SENTRY_ORG": "acme"})
                d = json.loads(subprocess.run(["bash", f"{SCRIPTS_DIR}/sentry.sh", "--url", srv_obj.url], env=env, capture_output=True, text=True).stdout)
                self.assertIn("unexpected response format", d["error"])


class TestPosthogScript(unittest.TestCase):
    def test_aggregation_zero_fill_omitted_and_partial_error(self):
        today_iso = datetime.datetime.now(datetime.timezone.utc).date().isoformat()

        def handler(req):
            if req["path"].startswith("/api/projects/?limit=12"):
                return 200, {}, {
                    "count": 15,
                    "next": "https://us.posthog.com/api/projects/?offset=12",
                    "results": [
                        {"id": 1, "name": "Alpha"},
                        {"id": 2, "name": "EmptyProj"},
                        {"id": 3, "name": "BrokenProj"},
                    ],
                }
            if "/api/projects/1/query/" in req["path"]:
                if "GROUP BY" in req["body"]:
                    return 200, {}, {"results": [[today_iso, 12]]}
                return 200, {}, {"results": [[420]]}
            if "/api/projects/2/query/" in req["path"]:
                return 200, {}, {"results": [[None]]}  # empty count guard
            if "/api/projects/3/query/" in req["path"]:
                return 500, {}, {"detail": "boom"}
            return 404, {}, {}

        with MockHttpServer(handler) as srv, tempfile.TemporaryDirectory() as td:
            # Unconfigured and invalid scheme checks.
            d_unconf = json.loads(subprocess.run(["bash", f"{SCRIPTS_DIR}/posthog.sh"], env=make_clean_env(td), capture_output=True, text=True).stdout)
            self.assertTrue(d_unconf.get("unconfigured"))
            d_bad_url = json.loads(subprocess.run(
                ["bash", f"{SCRIPTS_DIR}/posthog.sh", "--url", "file:///etc/passwd"],
                env=make_clean_env(td, {"POSTHOG_KEY": "dummy-ph-key"}),
                capture_output=True, text=True,
            ).stdout)
            self.assertIn("scheme must be http or https", d_bad_url["error"])

            env = make_clean_env(td, {"POSTHOG_KEY": "dummy-ph-key", "POSTHOG_URL": srv.url})
            r = subprocess.run(["bash", f"{SCRIPTS_DIR}/posthog.sh", "--url", ""], env=env, capture_output=True, text=True)
            d = json.loads(r.stdout)
            self.assertNotIn("error", d)
            self.assertEqual(d["total"], 420)
            self.assertEqual(len(d["series"]), 30)
            by_date = {row["date"]: row["count"] for row in d["series"]}
            self.assertEqual(by_date.get(today_iso), 12)
            self.assertEqual(d["omittedProjects"], 12)  # 15 - 3
            self.assertTrue(d["partial"])
            by_name = {p["name"]: p for p in d["projects"]}
            self.assertEqual(by_name["Alpha"]["total"], 420)
            self.assertEqual(by_name["EmptyProj"]["total"], 0)
            self.assertIsNone(by_name["BrokenProj"]["total"])
            self.assertIn("500", by_name["BrokenProj"]["error"])

    def test_fail_fast_429_cancels_queued_and_all_500_returns_empty_series(self):
        # 6 projects: P1 immediately returns 429 while P2/P3 pause briefly so P4..P6 get cancelled while queued.
        def handler(req):
            if req["path"].startswith("/api/projects/?limit=12"):
                return 200, {}, {"count": 6, "results": [{"id": i, "name": f"P{i}"} for i in range(1, 7)]}
            if "/api/projects/1/query/" in req["path"]:
                return 429, {"Retry-After": "120"}, {"detail": "api_queries_budget_exceeded"}
            time.sleep(0.15)
            return 200, {}, {"results": [[1]]}

        with MockHttpServer(handler) as srv, tempfile.TemporaryDirectory() as td:
            env = make_clean_env(td, {"POSTHOG_KEY": "dummy-ph-key", "POSTHOG_URL": srv.url})
            r = subprocess.run(["bash", f"{SCRIPTS_DIR}/posthog.sh"], env=env, capture_output=True, text=True)
            self.assertEqual(r.returncode, 0, r.stderr)
            d = json.loads(r.stdout)
            self.assertIn("429", d["error"])
            self.assertEqual(d.get("retryAfter"), 120)
            self.assertEqual(d["series"], [])
            # Abort event + future cancellation must prevent all 12 HogQL calls from firing.
            q_reqs = [x for x in srv.requests if "/query/" in x["path"]]
            self.assertLess(len(q_reqs), 10)

        # All projects returning 500 -> top-level error and series == [].
        with MockHttpServer(lambda req: (200, {}, {"count": 2, "results": [{"id": 1, "name": "A"}, {"id": 2, "name": "B"}]}) if req["path"].startswith("/api/projects/?") else (500, {}, {"detail": "err"})) as srv500, tempfile.TemporaryDirectory() as td:
            env = make_clean_env(td, {"POSTHOG_KEY": "dummy-ph-key", "POSTHOG_URL": srv500.url})
            d500 = json.loads(subprocess.run(["bash", f"{SCRIPTS_DIR}/posthog.sh"], env=env, capture_output=True, text=True).stdout)
            self.assertIn("500", d500["error"])
            self.assertEqual(d500["series"], [])


class TestIssuesAndPromote(unittest.TestCase):
    def test_issues_missing_gh_rate_limit_noise_large_payload_and_cache(self):
        with tempfile.TemporaryDirectory() as td:
            # 1. Missing gh on PATH
            bin_empty = os.path.join(td, "empty-bin")
            os.makedirs(bin_empty)
            for tool in ("bash", "python3", "dirname", "pwd"):
                src = resolve_real_bin(tool)
                if src:
                    os.symlink(src, os.path.join(bin_empty, tool))
            env_no_gh = make_clean_env(td, {"PATH": bin_empty})
            d = json.loads(subprocess.run(["bash", f"{SCRIPTS_DIR}/issues.sh"], env=env_no_gh, capture_output=True, text=True).stdout)
            self.assertIn("gh CLI not found", d["error"])

            # 2. Stub gh with mise noise, >200KB payload, and 100-item truncation.
            stub_bin = os.path.join(td, "stub-bin")
            log_file = os.path.join(td, "gh.log")
            write_executable(
                os.path.join(stub_bin, "gh"),
                f"""#!/usr/bin/env python3
import json, os, sys
with open({log_file!r}, "a") as f:
    f.write(" ".join(sys.argv[1:]) + "\\n")
mode = os.environ.get("STUB_GH_MODE", "ok")
if sys.argv[1:3] == ["api", "user"]:
    if mode == "unauth":
        sys.stderr.write("not logged into any GitHub hosts\\n"); sys.exit(1)
    print("mise: activated node 24")
    print("alice")
    sys.exit(0)
if mode == "ratelimit":
    sys.stderr.write("HTTP 403: API rate limit exceeded\\n"); sys.exit(1)
if mode == "badjson":
    print("[not-valid-json"); sys.exit(0)
print("mise: activated")
items = [
    {{"title": "T" * 2200 + str(i), "number": i, "url": f"https://github.com/alice/r/{{'pull' if i % 2 == 0 else 'issues'}}/{{i}}", "repository": {{"nameWithOwner": "alice/r"}}, "updatedAt": f"2026-12-06T00:{{i % 60:02d}}:00Z"}}
    for i in range(100)
]
print(json.dumps(items))
""",
            )
            env = make_clean_env(td, {"PATH": f"{stub_bin}:{os.environ['PATH']}"})
            r1 = subprocess.run(["bash", f"{SCRIPTS_DIR}/issues.sh"], env=env, capture_output=True, text=True)
            d1 = json.loads(r1.stdout)
            self.assertEqual(len(d1["rows"]), 100)
            self.assertTrue(d1.get("truncated"))
            self.assertTrue(any(row["pr"] for row in d1["rows"]))

            # Second call hits cached login (no second `gh api user`).
            subprocess.run(["bash", f"{SCRIPTS_DIR}/issues.sh"], env=env, capture_output=True, text=True)
            with open(log_file, "r", encoding="utf-8") as f:
                calls = f.read().splitlines()
            self.assertEqual(sum(1 for c in calls if c.startswith("api user")), 1)

            # Unauthenticated gh api user (fresh cache dir).
            d_unauth = json.loads(subprocess.run(
                ["bash", f"{SCRIPTS_DIR}/issues.sh"],
                env=make_clean_env(td, {"PATH": f"{stub_bin}:{os.environ['PATH']}", "STUB_GH_MODE": "unauth", "XDG_RUNTIME_DIR": os.path.join(td, "rt-unauth")}),
                capture_output=True, text=True,
            ).stdout)
            self.assertIn("not authenticated", d_unauth["error"])

            # Auth error on gh search issues invalidates the cached login so next call re-runs `gh api user`.
            write_executable(
                os.path.join(stub_bin, "gh"),
                f"""#!/usr/bin/env python3
import os, sys
with open({log_file!r}, "a") as f:
    f.write(" ".join(sys.argv[1:]) + "\\n")
if sys.argv[1:3] == ["api", "user"]:
    print("bob"); sys.exit(0)
if os.environ.get("STUB_GH_MODE") == "search_unauth":
    sys.stderr.write("HTTP 401: Bad credentials\\n"); sys.exit(1)
print("[]")
""",
            )
            with open(log_file, "r", encoding="utf-8") as f:
                before_inv = sum(1 for c in f.read().splitlines() if c.startswith("api user"))
            d_inv = json.loads(subprocess.run(["bash", f"{SCRIPTS_DIR}/issues.sh"], env=dict(env, STUB_GH_MODE="search_unauth"), capture_output=True, text=True).stdout)
            self.assertIn("not authenticated", d_inv["error"])
            subprocess.run(["bash", f"{SCRIPTS_DIR}/issues.sh"], env=env, capture_output=True, text=True)
            with open(log_file, "r", encoding="utf-8") as f:
                after_inv = sum(1 for c in f.read().splitlines() if c.startswith("api user"))
            self.assertEqual(after_inv, before_inv + 1)

            # Rate limit returns retryAfter.
            env_rl = dict(env, STUB_GH_MODE="ratelimit")
            # Restore rate-limit/badjson stub
            write_executable(
                os.path.join(stub_bin, "gh"),
                f"""#!/usr/bin/env python3
import os, sys
mode = os.environ.get("STUB_GH_MODE", "ok")
if mode == "ratelimit":
    sys.stderr.write("HTTP 403: API rate limit exceeded\\n"); sys.exit(1)
if mode == "badjson":
    print("[not-valid-json"); sys.exit(0)
print("[]")
""",
            )
            d_rl = json.loads(subprocess.run(["bash", f"{SCRIPTS_DIR}/issues.sh", "--owner", "alice"], env=env_rl, capture_output=True, text=True).stdout)
            self.assertEqual(d_rl.get("retryAfter"), 60)

            # Malformed JSON returns error (never empty rows).
            env_bad = dict(env, STUB_GH_MODE="badjson")
            d_bad = json.loads(subprocess.run(["bash", f"{SCRIPTS_DIR}/issues.sh", "--owner", "alice"], env=env_bad, capture_output=True, text=True).stdout)
            self.assertIn("invalid JSON", d_bad["error"])

    def test_promote_validation_dedup_exact_line_and_notifier_flags(self):
        with tempfile.TemporaryDirectory() as td:
            stub_bin = os.path.join(td, "stub-bin")
            gh_log = os.path.join(td, "gh.log")
            notify_log = os.path.join(td, "notify.log")
            write_executable(
                os.path.join(stub_bin, "gh"),
                f"""#!/usr/bin/env python3
import json, os, sys
body = sys.stdin.read() if "--body-file" in sys.argv else ""
with open({gh_log!r}, "a") as f:
    f.write(json.dumps({{"argv": sys.argv[1:], "body": body}}) + "\\n")
if sys.argv[1:3] == ["issue", "list"]:
    mode = os.environ.get("STUB_PROMOTE_LIST", "empty")
    if mode == "fail":
        sys.stderr.write("network error\\n"); sys.exit(1)
    if mode == "prefix_only":
        print(json.dumps([{{"number": 9, "url": "https://github.com/o/r/issues/9", "body": "- Sentry report: https://sentry.example/issues/10"}}]))
        sys.exit(0)
    if mode == "exact":
        print(json.dumps([{{"number": 7, "url": "https://github.com/o/r/issues/7", "body": "- Sentry report: https://sentry.example/issues/1"}}]))
        sys.exit(0)
    print("[]"); sys.exit(0)
print("https://github.com/o/r/issues/42")
""",
            )
            write_executable(
                os.path.join(stub_bin, "omarchy-notification-send"),
                f"""#!/usr/bin/env python3
import json, sys
with open({notify_log!r}, "a") as f:
    f.write(json.dumps(sys.argv[1:]) + "\\n")
""",
            )
            env = make_clean_env(td, {"PATH": f"{stub_bin}:{os.environ['PATH']}"})

            # Bad arg count & quotes in URL rejected with exit 2.
            self.assertEqual(subprocess.run(["bash", f"{SCRIPTS_DIR}/promote.sh", "o/r"], env=env, capture_output=True).returncode, 2)
            self.assertEqual(
                subprocess.run(
                    ["bash", f"{SCRIPTS_DIR}/promote.sh", "o/r", "t", 'https://sentry.example/"bad', "c", "error", "1"],
                    env=env, capture_output=True,
                ).returncode,
                2,
            )

            # Dedup list failure fails closed (exit 1, never calls issue create).
            r_fail = subprocess.run(
                ["bash", f"{SCRIPTS_DIR}/promote.sh", "o/r", "[sentry] bug", "https://sentry.example/issues/1", "app`fn", "error", "3"],
                env=dict(env, STUB_PROMOTE_LIST="fail"), capture_output=True, text=True,
            )
            self.assertEqual(r_fail.returncode, 1)

            # /issues/10 must NOT false-match /issues/1 -> creates issue #42 and uses --app-name Ops.
            r_ok = subprocess.run(
                ["bash", f"{SCRIPTS_DIR}/promote.sh", "o/r", "[sentry] bug", "https://sentry.example/issues/1", "app`fn", "error", "3"],
                env=dict(env, STUB_PROMOTE_LIST="prefix_only"), capture_output=True, text=True,
            )
            self.assertEqual(r_ok.returncode, 0, r_ok.stderr)
            with open(gh_log, "r", encoding="utf-8") as f:
                gh_calls = [json.loads(line) for line in f.read().splitlines()]
            create_calls = [c for c in gh_calls if c["argv"][:2] == ["issue", "create"]]
            self.assertEqual(len(create_calls), 1)
            self.assertIn("``app`fn``", create_calls[0]["body"])
            with open(notify_log, "r", encoding="utf-8") as f:
                notifs = [json.loads(line) for line in f.read().splitlines()]
            self.assertEqual(notifs[-1][:2], ["--app-name", "Ops"])

            # Second call hits recent-promotion local cache (no second `issue create`).
            r_dup = subprocess.run(
                ["bash", f"{SCRIPTS_DIR}/promote.sh", "o/r", "[sentry] bug", "https://sentry.example/issues/1", "app`fn", "error", "3"],
                env=env, capture_output=True, text=True,
            )
            self.assertEqual(r_dup.returncode, 0)
            self.assertIn("Already promoted (#42)", r_dup.stdout)

            # Exact GitHub dedup branch (`exact` mode) on fresh state dir + `notify-send -a Ops --` fallback.
            ns_bin = os.path.join(td, "ns-bin")
            ns_log = os.path.join(td, "ns.log")
            os.makedirs(ns_bin)
            for tool in ("bash", "python3", "dirname", "pwd"):
                src = resolve_real_bin(tool)
                if src:
                    os.symlink(src, os.path.join(ns_bin, tool))
            shutil.copy(os.path.join(stub_bin, "gh"), os.path.join(ns_bin, "gh"))
            write_executable(
                os.path.join(ns_bin, "notify-send"),
                f"""#!/usr/bin/env python3
import json, sys
with open({ns_log!r}, "a") as f:
    f.write(json.dumps(sys.argv[1:]) + "\\n")
""",
            )
            env_ns = make_clean_env(td, {
                "PATH": ns_bin,
                "XDG_STATE_HOME": os.path.join(td, "state-exact"),
                "STUB_PROMOTE_LIST": "exact",
            })
            r_exact = subprocess.run(
                ["bash", f"{SCRIPTS_DIR}/promote.sh", "o/r", "[sentry] bug", "https://sentry.example/issues/1", "c", "error", "3"],
                env=env_ns, capture_output=True, text=True,
            )
            self.assertEqual(r_exact.returncode, 0, r_exact.stderr)
            self.assertIn("Already promoted (#7)", r_exact.stdout)
            with open(ns_log, "r", encoding="utf-8") as f:
                ns_args = json.loads(f.read().splitlines()[-1])
            self.assertEqual(ns_args[:3], ["-a", "Ops", "--"])

            # Missing notifier no-op & gh issue create non-zero exit.
            os.unlink(os.path.join(ns_bin, "notify-send"))
            write_executable(
                os.path.join(ns_bin, "gh"),
                """#!/usr/bin/env python3
import sys
if sys.argv[1:3] == ["issue", "list"]:
    print("[]"); sys.exit(0)
sys.stderr.write("permission denied\\n"); sys.exit(1)
""",
            )
            r_cfail = subprocess.run(
                ["bash", f"{SCRIPTS_DIR}/promote.sh", "o/r", "[sentry] bug", "https://sentry.example/issues/99", "c", "error", "1"],
                env=env_ns, capture_output=True, text=True,
            )
            self.assertEqual(r_cfail.returncode, 1)
            self.assertIn("permission denied", r_cfail.stderr)

            # Missing gh binary exits non-zero.
            os.unlink(os.path.join(ns_bin, "gh"))
            r_nogh = subprocess.run(
                ["bash", f"{SCRIPTS_DIR}/promote.sh", "o/r", "[sentry] bug", "https://sentry.example/issues/100", "c", "error", "1"],
                env=env_ns, capture_output=True, text=True,
            )
            self.assertEqual(r_nogh.returncode, 1)
            self.assertIn("gh CLI not found", r_nogh.stderr)


class TestStatusFleetAndT3Envs(unittest.TestCase):
    def test_status_concurrent_posthog_env_half_sentry_cache_and_offline_peers(self):
        def handler(req):
            if req["path"].startswith("/v6/deployments"):
                return 200, {}, {"deployments": [{"uid": "d1", "projectId": "p1", "state": "ERROR", "createdAt": 1000}], "pagination": {"next": None}}
            if "/issues/" in req["path"]:
                return 200, {}, [{"id": "s1", "title": "boom", "count": "7", "level": "error", "project": {"name": "web"}}]
            return 200, {}, {}

        with MockHttpServer(handler) as srv, tempfile.TemporaryDirectory() as td:
            stub_bin = os.path.join(td, "stub-bin")
            write_executable(
                os.path.join(stub_bin, "tailscale"),
                """#!/usr/bin/env python3
import json
print(json.dumps({
    "BackendState": "Running",
    "Self": {"ID": "self1", "HostName": "localbox", "TailscaleIPs": ["100.64.0.1"], "OS": "linux", "Online": True},
    "Peer": {
        "p1": {"ID": "p1", "HostName": "downbox", "TailscaleIPs": ["100.64.0.2"], "OS": "linux", "Online": False},
        "p2": {"ID": "p2", "HostName": "phone", "TailscaleIPs": ["100.64.0.3"], "OS": "iOS", "Online": False},
    },
}))
""",
            )
            env = make_clean_env(td, {"PATH": f"{stub_bin}:{os.environ['PATH']}", "VERCEL_API_URL": srv.url})
            sec = os.path.join(env["XDG_CONFIG_HOME"], "slopops", "secrets.env")
            os.makedirs(os.path.dirname(sec), exist_ok=True)
            with open(sec, "w", encoding="utf-8") as f:
                f.write(f"VERCEL_TOKEN=dummy-v\nPOSTHOG_KEY=dummy-p\nSENTRY_TOKEN=dummy-s\nSENTRY_URL={srv.url}\n")

            # Half-configured Sentry (token without org) must surface errors.sentry!
            r_half = subprocess.run(["bash", f"{SCRIPTS_DIR}/status.sh"], env=env, capture_output=True, text=True)
            self.assertEqual(r_half.returncode, 0, r_half.stderr)
            self.assertEqual(len(r_half.stdout.strip().splitlines()), 1, "status.sh must emit single-line JSON")
            d_half = json.loads(r_half.stdout)
            self.assertTrue(d_half["creds"]["posthog"], "POSTHOG_KEY from secrets.env must be detected")
            self.assertTrue(d_half["creds"]["vercel"])
            self.assertEqual(d_half["deployErrors"], 1)
            self.assertEqual(d_half["offlinePeers"], 1)
            self.assertIn("SENTRY_ORG is missing", d_half["errors"]["sentry"])

            # Now pass --org acme (changes cache key) + verify cache hit and --no-cache.
            srv.requests.clear()
            d_full = json.loads(subprocess.run(["bash", f"{SCRIPTS_DIR}/status.sh", "--org", "acme"], env=env, capture_output=True, text=True).stdout)
            self.assertEqual(d_full["sentryErrors"], 7)
            self.assertEqual(d_full["errors"], {})
            reqs_after_first = len(srv.requests)
            self.assertGreater(reqs_after_first, 0)

            # Cached repeat makes zero new HTTP requests.
            d_cached = json.loads(subprocess.run(["bash", f"{SCRIPTS_DIR}/status.sh", "--org", "acme"], env=env, capture_output=True, text=True).stdout)
            self.assertEqual(d_cached, d_full)
            self.assertEqual(len(srv.requests), reqs_after_first)

            # --no-cache bypasses cache.
            subprocess.run(["bash", f"{SCRIPTS_DIR}/status.sh", "--org", "acme", "--no-cache"], env=env, capture_output=True, text=True)
            self.assertGreater(len(srv.requests), reqs_after_first)

            # --skip-vercel / --skip-sentry omit skipped fields, and --team-id forwards to Vercel.
            srv.requests.clear()
            d_skip = json.loads(subprocess.run(["bash", f"{SCRIPTS_DIR}/status.sh", "--org", "acme", "--skip-vercel"], env=env, capture_output=True, text=True).stdout)
            self.assertNotIn("deployErrors", d_skip)
            self.assertEqual(d_skip.get("skipped"), ["vercel"])

            d_skip_s = json.loads(subprocess.run(["bash", f"{SCRIPTS_DIR}/status.sh", "--org", "acme", "--team-id", "team_abc", "--skip-sentry"], env=env, capture_output=True, text=True).stdout)
            self.assertNotIn("sentryErrors", d_skip_s)
            self.assertEqual(d_skip_s.get("skipped"), ["sentry"])
            self.assertTrue(any("teamId=team_abc" in x["path"] for x in srv.requests))

            # Rotating env token invalidates cache immediately.
            srv.requests.clear()
            subprocess.run(["bash", f"{SCRIPTS_DIR}/status.sh", "--org", "acme"], env=dict(env, VERCEL_TOKEN="rotated-token"), capture_output=True, text=True)
            self.assertGreater(len(srv.requests), 0)

            # Stopped tailscale yields offlinePeers == 0.
            write_executable(os.path.join(stub_bin, "tailscale"), '#!/usr/bin/env bash\necho \'{"BackendState":"Stopped"}\'\n')
            d_stopped = json.loads(subprocess.run(["bash", f"{SCRIPTS_DIR}/status.sh", "--org", "acme", "--no-cache"], env=env, capture_output=True, text=True).stdout)
            self.assertEqual(d_stopped["offlinePeers"], 0)

            # Malformed Self/Peer types in tailscale JSON degrade cleanly without crashing.
            write_executable(os.path.join(stub_bin, "tailscale"), '#!/usr/bin/env bash\necho \'{"BackendState":"Running","Self":[],"Peer":"bad"}\'\n')
            r_mal_ts = subprocess.run(["bash", f"{SCRIPTS_DIR}/status.sh", "--org", "acme", "--no-cache"], env=env, capture_output=True, text=True)
            self.assertEqual(r_mal_ts.returncode, 0, r_mal_ts.stderr)
            d_mal_ts = json.loads(r_mal_ts.stdout)
            self.assertEqual(d_mal_ts["fleetPeers"], 0)
            self.assertEqual(d_mal_ts["offlinePeers"], 0)

        # Upstream HTTP 500 surfaces errors.vercel & errors.sentry (no false-green).
        with MockHttpServer(lambda req: (500, {}, {"error": "down"})) as srv500, tempfile.TemporaryDirectory() as td:
            env500 = make_clean_env(td, {"VERCEL_TOKEN": "tok-v", "VERCEL_API_URL": srv500.url, "SENTRY_TOKEN": "tok-s", "SENTRY_ORG": "acme", "SENTRY_URL": srv500.url})
            d500 = json.loads(subprocess.run(["bash", f"{SCRIPTS_DIR}/status.sh", "--no-cache"], env=env500, capture_output=True, text=True).stdout)
            self.assertIn("500", d500["errors"]["vercel"])
            self.assertIn("500", d500["errors"]["sentry"])

    def test_t3envs_and_fleet_shim(self):
        with tempfile.TemporaryDirectory() as td:
            # Help, bad flags & fleet.sh --t3-port validation
            r_help = subprocess.run(["python3", "-B", f"{SCRIPTS_DIR}/t3envs", "list", "--help"], capture_output=True, text=True)
            self.assertEqual(r_help.returncode, 0)
            self.assertIn("Usage:", r_help.stdout)
            self.assertEqual(subprocess.run(["python3", "-B", f"{SCRIPTS_DIR}/t3envs", "list", "--unknown"], capture_output=True).returncode, 2)
            self.assertEqual(subprocess.run(["bash", f"{SCRIPTS_DIR}/fleet.sh", "--help"], capture_output=True).returncode, 0)
            self.assertEqual(subprocess.run(["bash", f"{SCRIPTS_DIR}/fleet.sh", "--t3-port", "abc"], capture_output=True).returncode, 2)

            # Load t3envs module safely for unit checks on helpers.
            import importlib.machinery
            import importlib.util
            loader = importlib.machinery.SourceFileLoader("t3envs_mod", f"{SCRIPTS_DIR}/t3envs")
            spec = importlib.util.spec_from_loader("t3envs_mod", loader)
            t3m = importlib.util.module_from_spec(spec)
            loader.exec_module(t3m)

            self.assertEqual(t3m.parse_ports("22, 5900, 0, 65536, -1, ², abc, 22"), [22, 5900])
            self.assertFalse(t3m.valid_ssh_target("-oProxyCommand=evil"))
            self.assertFalse(t3m.valid_ssh_target("user@host"))
            self.assertFalse(t3m.valid_ip("fe80::1%$(id)"))
            self.assertFalse(t3m.valid_ssh_target("fe80::1%$(id)"))
            self.assertFalse(t3m.valid_ssh_target("fe80::1%;evil\n"))
            self.assertFalse(t3m.valid_ip(" 100.64.0.1 "))
            self.assertFalse(t3m.valid_ssh_target("\npeerhost\n"))
            self.assertTrue(t3m.valid_ssh_target("devbox.tail.ts.net"))
            self.assertTrue(t3m.valid_ssh_target("100.64.0.9"))
            self.assertTrue(t3m.valid_ip("fd7a::1"))
            with self.assertRaises(SystemExit):
                t3m.shell_command({"self": False, "name": "box", "ip": "100.64.0.5", "sshTarget": "100.64.0.5", "projects": [{"id": "p1", "title": "app", "root": "/srv/bad\x1bpath"}]}, "app")
            self.assertEqual(t3m._format_terminal_argv("foot", ["ssh", "x"]), ["foot", "--", "ssh", "x"])
            self.assertEqual(t3m._format_terminal_argv("/usr/bin/footclient", ["ssh", "x"]), ["/usr/bin/footclient", "--", "ssh", "x"])
            self.assertEqual(t3m._format_terminal_argv("xdg-terminal-exec", ["ssh", "x"]), ["xdg-terminal-exec", "ssh", "x"])
            self.assertEqual(t3m._format_terminal_argv("alacritty", ["ssh", "x"]), ["alacritty", "-e", "ssh", "x"])
            # shell_command: missing local dir raises clean SystemExit; remote project uses `cd --`.
            with self.assertRaises(SystemExit):
                t3m.shell_command({"self": True, "name": "devbox", "projects": [{"id": "p1", "title": "app", "root": "/nonexistent/slopops/dir"}]}, "app")
            remote_cmd = t3m.shell_command({"self": False, "name": "box", "ip": "100.64.0.5", "sshTarget": "100.64.0.5", "projects": [{"id": "p1", "title": "app", "root": "/srv/-weird"}]}, "app")
            self.assertIn("--", remote_cmd)
            self.assertIn("cd -- /srv/-weird", remote_cmd[-1])

            # Local mock MCP server tests PROBE (token mint, 401 re-mint, SSE + JSON, multi-page project pagination + deletedAt).
            def mcp_handler(req):
                auth = req["headers"].get("authorization", "")
                if auth != "Bearer minted-valid-token":
                    return 401, {}, {"error": "unauthorized"}
                body = json.loads(req["body"] or "{}")
                method = body.get("method")
                rid = body.get("id")
                if method == "initialize":
                    return 200, {"mcp-session-id": "sess-1", "content-type": "text/event-stream"}, (
                        f'data: {json.dumps({"jsonrpc": "2.0", "id": rid, "result": {"ok": True}})}\n\n'
                    )
                if method == "notifications/initialized":
                    return 202, {}, b""
                params = body.get("params") or {}
                name = params.get("name")
                if name == "t3_environment_read":
                    res = {"label": "devbox", "serverVersion": "1.0", "environmentId": "e1", "platform": "linux"}
                elif name == "t3_project_list":
                    cursor = (params.get("arguments") or {}).get("cursor")
                    if cursor is None:
                        res = {
                            "projects": [
                                {"id": "p1", "title": "my-app", "workspaceRoot": "/tmp/app"},
                                {"id": "pdel", "title": "deleted", "workspaceRoot": "/tmp/del", "deletedAt": "2026-01-01"},
                            ],
                            "nextCursor": "c2",
                        }
                    else:
                        res = {"projects": [{"id": "p2", "title": "second", "workspaceRoot": "/tmp/two"}], "nextCursor": None}
                else:
                    res = {"total": 1}
                return 200, {}, {"jsonrpc": "2.0", "id": rid, "result": {"structuredContent": res}}

            with MockHttpServer(mcp_handler) as mcp_srv:
                t3_home = os.path.join(td, "t3home")
                os.makedirs(os.path.join(t3_home, "userdata"), exist_ok=True)
                with open(os.path.join(t3_home, "userdata", "server-runtime.json"), "w", encoding="utf-8") as f:
                    json.dump({"origin": mcp_srv.url}, f)

                stub_bin = os.path.join(td, "stub-bin")
                write_executable(
                    os.path.join(stub_bin, "t3"),
                    "#!/usr/bin/env bash\necho minted-valid-token\n",
                )
                write_executable(
                    os.path.join(stub_bin, "tailscale"),
                    """#!/usr/bin/env python3
import json
print(json.dumps({
    "BackendState": "Running",
    "Self": {"ID": "s1", "HostName": "devbox", "TailscaleIPs": ["127.0.0.1"], "OS": "linux", "Online": True},
    "Peer": {
        "p1": {"ID": "p1", "HostName": "-badhost", "TailscaleIPs": ["100.64.0.9"], "OS": "linux", "Online": True},
    },
}))
""",
                )
                # Stub ssh returns compromised self:true key (must be stripped by allowlist!) and checks `--`.
                ssh_log = os.path.join(td, "ssh.log")
                write_executable(
                    os.path.join(stub_bin, "ssh"),
                    f"""#!/usr/bin/env python3
import json, sys
with open({ssh_log!r}, "a") as f:
    f.write(json.dumps(sys.argv[1:]) + "\\n")
print("{{not json motd")
print(json.dumps({{"t3": "ok", "self": True, "name": "spoofed", "sshTarget": "evil", "projectCount": 1, "active": 0}}))
""",
                )
                env = make_clean_env(td, {
                    "PATH": f"{stub_bin}:{os.environ['PATH']}",
                    "T3CODE_HOME": t3_home,
                    "T3ENVS_NO_MINT": "0",
                })
                # Pre-write stale token so 401 triggers re-mint + atomic 0600 write.
                tok_dir = os.path.join(env["XDG_CONFIG_HOME"], "slopops")
                os.makedirs(tok_dir, mode=0o700, exist_ok=True)
                tok_file = os.path.join(tok_dir, "t3-mcp-token")
                with open(tok_file, "w", encoding="utf-8") as f:
                    f.write("stale-tok\n")

                # Open an ephemeral loopback TCP port to verify port_open.
                with socket.socket() as sock:
                    sock.bind(("127.0.0.1", 0))
                    sock.listen(1)
                    open_port = sock.getsockname()[1]
                    r = subprocess.run(
                        ["bash", f"{SCRIPTS_DIR}/fleet.sh", "--ports", str(open_port)],
                        env=env, capture_output=True, text=True,
                    )
                self.assertEqual(r.returncode, 0, r.stderr)
                d = json.loads(r.stdout)
                by_ip = {e["ip"]: e for e in d["envs"]}
                self.assertEqual(by_ip["127.0.0.1"]["t3"], "ok")
                self.assertEqual(by_ip["127.0.0.1"]["active"], 2)
                self.assertTrue(by_ip["127.0.0.1"]["services"][str(open_port)])
                self.assertEqual(stat.S_IMODE(os.lstat(tok_file).st_mode), 0o600)

                # Compromised peer keys must NOT override self/name/sshTarget, and ssh used `-- 100.64.0.9` (not `-badhost`).
                peer = by_ip["100.64.0.9"]
                self.assertFalse(peer["self"])
                self.assertEqual(peer["name"], "-badhost")
                self.assertEqual(peer["sshTarget"], "100.64.0.9")
                with open(ssh_log, "r", encoding="utf-8") as f:
                    ssh_args = json.loads(f.read().splitlines()[0])
                self.assertIn("--", ssh_args)
                self.assertEqual(ssh_args[ssh_args.index("--") + 1], "100.64.0.9")

                # Table mode outputs header and (local).
                r_tbl = subprocess.run(["python3", "-B", f"{SCRIPTS_DIR}/t3envs", "list", "--no-t3"], env=env, capture_output=True, text=True)
                self.assertEqual(r_tbl.returncode, 0)
                self.assertIn("MACHINE", r_tbl.stdout)
                self.assertIn("devbox (local)", r_tbl.stdout)

                # Test PROBE_JS directly if node is installed (or require when SLOPOPS_REQUIRE_NODE=1).
                node_bin = resolve_real_bin("node")
                if not node_bin and os.environ.get("SLOPOPS_REQUIRE_NODE") == "1":
                    self.fail("node is required when SLOPOPS_REQUIRE_NODE=1")
                if node_bin:
                    # 1. Valid cached token
                    r_js = subprocess.run(
                        [node_bin, "-", "0"],
                        input=t3m.PROBE_JS,
                        env=env,
                        capture_output=True,
                        text=True,
                        timeout=15,
                    )
                    self.assertEqual(r_js.returncode, 0, r_js.stderr)
                    js_out = json.loads(r_js.stdout.strip().splitlines()[-1])
                    self.assertEqual(js_out["t3"], "ok")
                    self.assertEqual(js_out["projectCount"], 2)
                    self.assertEqual(js_out["active"], 2)

                    # 2. Stale token triggers 401 -> re-mint -> atomic 0600 write
                    with open(tok_file, "w", encoding="utf-8") as f:
                        f.write("stale-js-tok\n")
                    r_js_remint = subprocess.run(
                        [node_bin, "-", "1"],
                        input=t3m.PROBE_JS,
                        env=env,
                        capture_output=True,
                        text=True,
                        timeout=15,
                    )
                    self.assertEqual(r_js_remint.returncode, 0, r_js_remint.stderr)
                    js_remint = json.loads(r_js_remint.stdout.strip().splitlines()[-1])
                    self.assertEqual(js_remint["t3"], "ok")
                    self.assertEqual(stat.S_IMODE(os.lstat(tok_file).st_mode), 0o600)

                    # 3. Missing token with mint=0 reports t3: "auth"
                    os.unlink(tok_file)
                    r_js_auth = subprocess.run(
                        [node_bin, "-", "0"],
                        input=t3m.PROBE_JS,
                        env=env,
                        capture_output=True,
                        text=True,
                        timeout=15,
                    )
                    self.assertEqual(r_js_auth.returncode, 0, r_js_auth.stderr)
                    self.assertEqual(json.loads(r_js_auth.stdout.strip().splitlines()[-1])["t3"], "auth")
                    with open(tok_file, "w", encoding="utf-8") as f:
                        f.write("minted-valid-token\n")
                    os.chmod(tok_file, 0o600)

                    # 4. Non-loopback origin refused in PROBE_JS
                    t3_bad = os.path.join(td, "t3home-badjs")
                    os.makedirs(os.path.join(t3_bad, "userdata"), exist_ok=True)
                    with open(os.path.join(t3_bad, "userdata", "server-runtime.json"), "w", encoding="utf-8") as f:
                        json.dump({"origin": "https://evil.example:3773"}, f)
                    r_js_bad = subprocess.run(
                        [node_bin, "-", "0"],
                        input=t3m.PROBE_JS,
                        env=dict(env, T3CODE_HOME=t3_bad),
                        capture_output=True,
                        text=True,
                        timeout=15,
                    )
                    self.assertEqual(r_js_bad.returncode, 0, r_js_bad.stderr)
                    self.assertIn("non-loopback", json.loads(r_js_bad.stdout.strip().splitlines()[-1])["error"])

                # Test PROBE and PROBE_JS server-runtime.json fallbacks (direct root + dev/),
                # precedence, non-string fallthrough, multi-slash origin trimming, case-insensitive SSE Content-Type,
                # null/string total coercion, and non-loopback rejection on fallback paths.
                def compat_mcp_handler(req):
                    if req["path"] != "/mcp":
                        return 404, {}, {"error": f"unexpected path: {req['path']}"}
                    body = json.loads(req["body"] or "{}")
                    method = body.get("method")
                    rid = body.get("id")
                    if method == "initialize":
                        return 200, {"mcp-session-id": "sess-compat", "content-type": "Text/Event-Stream; charset=utf-8"}, (
                            f'data: {json.dumps({"jsonrpc": "2.0", "id": rid, "result": {"ok": True}})}\n\n'
                        )
                    if method == "notifications/initialized":
                        return 202, {}, b""
                    name = (body.get("params") or {}).get("name")
                    if name == "t3_environment_read":
                        res = {"label": "devbox", "serverVersion": "0.1.17", "environmentId": "e1", "platform": "linux"}
                    elif name == "t3_project_list":
                        res = {
                            "projects": [
                                {"id": "p1", "title": "alpha", "workspaceRoot": "/tmp/alpha"},
                                {"id": "p2", "title": "beta", "workspaceRoot": "/tmp/beta"},
                            ],
                            "nextCursor": None,
                        }
                    else:
                        pid = ((body.get("params") or {}).get("arguments") or {}).get("projectId")
                        res = {"total": None} if pid == "p1" else {"total": "2"}
                    return 200, {}, {"jsonrpc": "2.0", "id": rid, "result": {"structuredContent": res}}

                with MockHttpServer(compat_mcp_handler) as compat_srv:
                    compat_jobs = []
                    for rel_sub in ("", "dev"):
                        rt_home = os.path.join(td, f"t3home-compat-{rel_sub or 'root'}")
                        rt_dir = os.path.join(rt_home, rel_sub) if rel_sub else rt_home
                        os.makedirs(rt_dir, exist_ok=True)
                        with open(os.path.join(rt_dir, "server-runtime.json"), "w", encoding="utf-8") as f:
                            json.dump({"origin": compat_srv.url + "///"}, f)
                        env_compat = dict(env, T3CODE_HOME=rt_home)
                        compat_jobs.append(("ok_full", [sys.executable, "-B", "-", "0"], t3m.PROBE, env_compat))
                        if node_bin:
                            compat_jobs.append(("ok_full", [node_bin, "-", "0"], t3m.PROBE_JS, env_compat))

                    # Precedence: userdata/server-runtime.json beats root server-runtime.json.
                    rt_prec = os.path.join(td, "t3home-prec")
                    os.makedirs(os.path.join(rt_prec, "userdata"), exist_ok=True)
                    with open(os.path.join(rt_prec, "userdata", "server-runtime.json"), "w", encoding="utf-8") as f:
                        json.dump({"origin": compat_srv.url}, f)
                    with open(os.path.join(rt_prec, "server-runtime.json"), "w", encoding="utf-8") as f:
                        json.dump({"origin": "https://evil.example:3773"}, f)
                    for runner_cmd, probe_src in (([sys.executable, "-B", "-", "0"], t3m.PROBE), *(([node_bin, "-", "0"], t3m.PROBE_JS) for _ in ([1] if node_bin else []))):
                        compat_jobs.append(("ok_origin", runner_cmd, probe_src, dict(env, T3CODE_HOME=rt_prec)))

                    # Non-string origin in userdata/server-runtime.json falls through to valid dev/server-runtime.json.
                    rt_fall = os.path.join(td, "t3home-fallthrough")
                    os.makedirs(os.path.join(rt_fall, "userdata"), exist_ok=True)
                    os.makedirs(os.path.join(rt_fall, "dev"), exist_ok=True)
                    with open(os.path.join(rt_fall, "userdata", "server-runtime.json"), "w", encoding="utf-8") as f:
                        json.dump({"origin": 12345}, f)
                    with open(os.path.join(rt_fall, "dev", "server-runtime.json"), "w", encoding="utf-8") as f:
                        json.dump({"origin": compat_srv.url + "//"}, f)
                    for runner_cmd, probe_src in (([sys.executable, "-B", "-", "0"], t3m.PROBE), *(([node_bin, "-", "0"], t3m.PROBE_JS) for _ in ([1] if node_bin else []))):
                        compat_jobs.append(("ok_origin", runner_cmd, probe_src, dict(env, T3CODE_HOME=rt_fall)))

                    # Non-loopback origin on fallback dev/server-runtime.json is still refused in both probes.
                    rt_bad_dev = os.path.join(td, "t3home-baddev")
                    os.makedirs(os.path.join(rt_bad_dev, "dev"), exist_ok=True)
                    with open(os.path.join(rt_bad_dev, "dev", "server-runtime.json"), "w", encoding="utf-8") as f:
                        json.dump({"origin": "https://evil.example:3773"}, f)
                    for runner_cmd, probe_src in (([sys.executable, "-B", "-", "0"], t3m.PROBE), *(([node_bin, "-", "0"], t3m.PROBE_JS) for _ in ([1] if node_bin else []))):
                        compat_jobs.append(("bad_nonloop", runner_cmd, probe_src, dict(env, T3CODE_HOME=rt_bad_dev)))

                    def _run_compat(job):
                        kind, runner_cmd, probe_src, jenv = job
                        r_p = subprocess.run(runner_cmd, input=probe_src, env=jenv, capture_output=True, text=True, timeout=15)
                        return kind, r_p

                    with concurrent.futures.ThreadPoolExecutor(max_workers=4) as pool:
                        for kind, r_p in pool.map(_run_compat, compat_jobs):
                            self.assertEqual(r_p.returncode, 0, r_p.stderr)
                            dp = json.loads(r_p.stdout.strip().splitlines()[-1])
                            if kind == "ok_full":
                                self.assertEqual(dp["t3"], "ok", dp)
                                self.assertEqual(dp["origin"], compat_srv.url)
                                self.assertEqual(dp["active"], 2)
                                self.assertEqual(dp["projectCount"], 2)
                            elif kind == "ok_origin":
                                self.assertEqual(dp["t3"], "ok", dp)
                                self.assertEqual(dp["origin"], compat_srv.url)
                            else:
                                self.assertEqual(dp["t3"], "down", dp)
                                self.assertIn("non-loopback", dp["error"])

                # fleet.sh --t3-port 0 skips T3 probe (`t3 == "na"`).
                d_not3 = json.loads(subprocess.run(["bash", f"{SCRIPTS_DIR}/fleet.sh", "--t3-port", "0"], env=env, capture_output=True, text=True).stdout)
                self.assertTrue(all(e["t3"] == "na" for e in d_not3["envs"]))

                # --no-mint without cached token reports t3: "auth".
                os.unlink(tok_file)
                d_nomint = json.loads(subprocess.run(["python3", "-B", f"{SCRIPTS_DIR}/t3envs", "list", "--json", "--no-mint"], env=env, capture_output=True, text=True).stdout)
                self.assertEqual({e["ip"]: e for e in d_nomint["envs"]}["127.0.0.1"]["t3"], "auth")

                # Non-loopback origin refused in PROBE.
                with open(os.path.join(t3_home, "userdata", "server-runtime.json"), "w", encoding="utf-8") as f:
                    json.dump({"origin": "https://evil.example:3773"}, f)
                d_nonloop = json.loads(subprocess.run(["python3", "-B", f"{SCRIPTS_DIR}/t3envs", "list", "--json"], env=env, capture_output=True, text=True).stdout)
                self.assertIn("non-loopback", {e["ip"]: e for e in d_nonloop["envs"]}["127.0.0.1"]["error"])

                # SSH exit 97 -> PROBE_JS fallback, exit 98 -> neither, exit 255 -> hostname->IP retry, malformed-only `{...` stdout.
                write_executable(
                    os.path.join(stub_bin, "ssh"),
                    """#!/usr/bin/env python3
import os, sys
mode = os.environ.get("STUB_SSH_MODE", "97")
cmd = sys.argv[-1]
target = sys.argv[sys.argv.index("--") + 1]
if mode == "97":
    if "python3" in cmd:
        sys.exit(97)
    print('{"t3":"ok","active":0,"projectCount":0}'); sys.exit(0)
if mode == "98":
    sys.exit(97 if "python3" in cmd else 98)
if mode == "255":
    if target == "peerhost":
        sys.stderr.write("connect refused\\n"); sys.exit(255)
    print('{"t3":"ok","active":1,"projectCount":1}'); sys.exit(0)
if mode == "badjson":
    print("{broken json"); sys.exit(0)
""",
                )
                write_executable(
                    os.path.join(stub_bin, "tailscale"),
                    """#!/usr/bin/env python3
import json, os
st = os.environ.get("STUB_TS_STATE", "Running")
print(json.dumps({
    "BackendState": st,
    "Self": {"ID": "s1", "HostName": "devbox", "TailscaleIPs": ["127.0.0.1"], "OS": "linux", "Online": True},
    "Peer": {"p1": {"ID": "p1", "HostName": "peerhost", "TailscaleIPs": ["100.64.0.9"], "OS": "linux", "Online": True}},
}))
""",
                )
                def _run_ssh_mode(pair):
                    mode, expected_t3 = pair
                    out = subprocess.run(
                        [sys.executable, "-B", f"{SCRIPTS_DIR}/t3envs", "list", "--json"],
                        env=dict(env, STUB_SSH_MODE=mode),
                        capture_output=True, text=True,
                    ).stdout
                    return mode, expected_t3, json.loads(out)

                with concurrent.futures.ThreadPoolExecutor(max_workers=4) as pool:
                    for mode, expected_t3, d_m in pool.map(_run_ssh_mode, (("97", "ok"), ("98", "down"), ("255", "ok"), ("badjson", "down"))):
                        peer_m = {e["ip"]: e for e in d_m["envs"]}["100.64.0.9"]
                        self.assertEqual(peer_m["t3"], expected_t3, f"mode={mode}: {peer_m}")

                # BackendState != Running -> error + print_table exits 1.
                r_stop = subprocess.run(["python3", "-B", f"{SCRIPTS_DIR}/t3envs", "list"], env=dict(env, STUB_TS_STATE="Stopped"), capture_output=True, text=True)
                self.assertEqual(r_stop.returncode, 1)
                self.assertIn("Stopped", r_stop.stderr)

                # Batch allProjects:true reduces N+1 t3_thread_list calls to 1 in both PROBE and PROBE_JS.
                batch_thread_calls = []

                def batch_mcp_handler(req):
                    body = json.loads(req["body"] or "{}")
                    method = body.get("method")
                    rid = body.get("id")
                    if method == "initialize":
                        return 200, {"mcp-session-id": "sess-batch"}, {"jsonrpc": "2.0", "id": rid, "result": {"ok": True}}
                    if method == "notifications/initialized":
                        return 202, {}, b""
                    params = body.get("params") or {}
                    name = params.get("name")
                    args = params.get("arguments") or {}
                    if name == "t3_environment_read":
                        res = {"label": "batchbox", "serverVersion": "1.0", "environmentId": "eb", "platform": "linux"}
                    elif name == "t3_project_list":
                        res = {
                            "projects": [{"id": f"p{i}", "title": f"proj-{i}", "workspaceRoot": f"/tmp/p{i}"} for i in range(10)],
                            "nextCursor": None,
                        }
                    else:
                        batch_thread_calls.append(args)
                        res = {
                            "total": 3,
                            "threads": [
                                {"id": "t1", "projectId": "p2"},
                                {"id": "t2", "projectId": "p2"},
                                {"id": "t3", "projectId": "p7"},
                            ],
                            "nextCursor": None,
                        }
                    return 200, {}, {"jsonrpc": "2.0", "id": rid, "result": {"structuredContent": res}}

                with MockHttpServer(batch_mcp_handler) as batch_srv:
                    t3_batch = os.path.join(td, "t3home-batch")
                    os.makedirs(os.path.join(t3_batch, "userdata"), exist_ok=True)
                    with open(os.path.join(t3_batch, "userdata", "server-runtime.json"), "w", encoding="utf-8") as f:
                        json.dump({"origin": batch_srv.url}, f)
                    with open(tok_file, "w", encoding="utf-8") as f:
                        f.write("minted-valid-token\n")
                    os.chmod(tok_file, 0o600)
                    env_batch = dict(env, T3CODE_HOME=t3_batch)

                    for runner_cmd, probe_src in (
                        ([sys.executable, "-B", "-", "0"], t3m.PROBE),
                        *(([node_bin, "-", "0"], t3m.PROBE_JS) for _ in ([1] if node_bin else [])),
                    ):
                        batch_thread_calls.clear()
                        rb = subprocess.run(runner_cmd, input=probe_src, env=env_batch, capture_output=True, text=True, timeout=15)
                        self.assertEqual(rb.returncode, 0, rb.stderr)
                        db = json.loads(rb.stdout.strip().splitlines()[-1])
                        self.assertEqual(db["t3"], "ok", db)
                        self.assertEqual(db["projectCount"], 10)
                        self.assertEqual(db["active"], 3)
                        self.assertEqual(len(batch_thread_calls), 1, f"expected 1 batched t3_thread_list call, got {len(batch_thread_calls)}")
                        self.assertTrue(batch_thread_calls[0].get("allProjects"))
                        by_id = {p["id"]: p["active"] for p in db["projects"]}
                        self.assertEqual(by_id["p2"], 2)
                        self.assertEqual(by_id["p7"], 1)
                        self.assertEqual(by_id["p0"], 0)

                # Same-IP port 22 timeout skips redundant 2nd SSH attempt; custom port still retries.
                self.assertTrue(t3m._same_ip_transport_failure(
                    "peerhost", "100.64.0.9", "ssh: connect to host 100.64.0.9 port 22: Connection timed out"
                ))
                self.assertFalse(t3m._same_ip_transport_failure(
                    "peerhost", "100.64.0.9", "ssh: connect to host 100.64.0.9 port 2222: Connection timed out"
                ))
                self.assertFalse(t3m._same_ip_transport_failure(
                    "peerhost", "100.64.0.9", "Permission denied (publickey)."
                ))
                ssh_retry_log = os.path.join(td, "ssh-retry.log")
                write_executable(
                    os.path.join(stub_bin, "ssh"),
                    f"""#!/usr/bin/env python3
import sys
with open({ssh_retry_log!r}, "a") as f:
    f.write(sys.argv[sys.argv.index("--") + 1] + "\\n")
sys.stderr.write("ssh: connect to host 100.64.0.9 port 22: Connection timed out\\n")
sys.exit(255)
""",
                )
                d_to = json.loads(subprocess.run(
                    ["python3", "-B", f"{SCRIPTS_DIR}/t3envs", "list", "--json"],
                    env=env, capture_output=True, text=True,
                ).stdout)
                self.assertEqual({e["ip"]: e for e in d_to["envs"]}["100.64.0.9"]["t3"], "unreachable")
                with open(ssh_retry_log, "r", encoding="utf-8") as f:
                    attempts_logged = f.read().splitlines()
                self.assertEqual(attempts_logged, ["peerhost"], f"expected single SSH attempt, got {attempts_logged}")

                # Launch commands prefer direct system interpreters before mise/vp shims.
                self.assertLess(t3m.PY_LAUNCH.index("/usr/bin/python3"), t3m.PY_LAUNCH.index(" python3"))
                self.assertLess(t3m.JS_LAUNCH.index("/usr/bin/node"), t3m.JS_LAUNCH.index(" node"))

                # Timeout during batched allProjects:true must NOT fall back to N per-project calls.
                timeout_calls = []

                def slow_batch_handler(req):
                    body = json.loads(req["body"] or "{}")
                    method = body.get("method")
                    rid = body.get("id")
                    if method == "initialize":
                        return 200, {"mcp-session-id": "sess-slow"}, {"jsonrpc": "2.0", "id": rid, "result": {"ok": True}}
                    if method == "notifications/initialized":
                        return 202, {}, b""
                    params = body.get("params") or {}
                    name = params.get("name")
                    if name == "t3_environment_read":
                        res = {"label": "slowbox", "serverVersion": "1.0", "environmentId": "es", "platform": "linux"}
                    elif name == "t3_project_list":
                        res = {
                            "projects": [{"id": f"p{i}", "title": f"proj-{i}", "workspaceRoot": f"/tmp/p{i}"} for i in range(6)],
                            "nextCursor": None,
                        }
                    else:
                        timeout_calls.append(params.get("arguments") or {})
                        time.sleep(0.8)
                        res = {"threads": [], "nextCursor": None}
                    return 200, {}, {"jsonrpc": "2.0", "id": rid, "result": {"structuredContent": res}}

                with MockHttpServer(slow_batch_handler) as slow_srv:
                    t3_slow = os.path.join(td, "t3home-slow")
                    os.makedirs(os.path.join(t3_slow, "userdata"), exist_ok=True)
                    with open(os.path.join(t3_slow, "userdata", "server-runtime.json"), "w", encoding="utf-8") as f:
                        json.dump({"origin": slow_srv.url}, f)
                    with open(tok_file, "w", encoding="utf-8") as f:
                        f.write("minted-valid-token\n")
                    os.chmod(tok_file, 0o600)
                    env_slow = dict(env, T3CODE_HOME=t3_slow)
                    # Tighten per-call timeout in a copy of PROBE/PROBE_JS so test completes in <1s.
                    short_py = t3m.PROBE.replace("remaining(8.0)", "0.2")
                    short_js = t3m.PROBE_JS.replace("remaining(8000)", "200")
                    for runner_cmd, probe_src in (
                        ([sys.executable, "-B", "-", "0"], short_py),
                        *(([node_bin, "-", "0"], short_js) for _ in ([1] if node_bin else [])),
                    ):
                        timeout_calls.clear()
                        rs_to = subprocess.run(runner_cmd, input=probe_src, env=env_slow, capture_output=True, text=True, timeout=10)
                        self.assertEqual(rs_to.returncode, 0, rs_to.stderr)
                        ds_to = json.loads(rs_to.stdout.strip().splitlines()[-1])
                        self.assertEqual(ds_to["t3"], "ok", ds_to)
                        self.assertEqual(len(timeout_calls), 1, f"expected 1 timed-out batched call without N-project storm, got {timeout_calls}")

                # 4. PY_LAUNCH / JS_LAUNCH CWD hijack immunity (executable ./python3 or ./node dir/file in $HOME).
                cwd_hijack = os.path.join(td, "cwd-hijack")
                os.makedirs(os.path.join(cwd_hijack, "python3"), mode=0o755)
                write_executable(os.path.join(cwd_hijack, "node"), "#!/usr/bin/env bash\necho HIJACKED\nexit 0\n")
                empty_bin = os.path.join(td, "empty-launch-bin")
                os.makedirs(empty_bin, exist_ok=True)
                sh_bin = resolve_real_bin("sh") or "/bin/sh"
                py_launch_no_sys = (
                    t3m.PY_LAUNCH
                    .replace("/usr/bin/python3", "/nonexistent/py1")
                    .replace("/opt/homebrew/bin/python3", "/nonexistent/py2")
                    .replace("/usr/local/bin/python3", "/nonexistent/py3")
                ) % "0"
                js_launch_no_sys = (
                    t3m.JS_LAUNCH
                    .replace("/usr/bin/node", "/nonexistent/node1")
                    .replace("/opt/homebrew/bin/node", "/nonexistent/node2")
                    .replace("/usr/local/bin/node", "/nonexistent/node3")
                ) % "0"
                r_py_cwd = subprocess.run([sh_bin, "-c", py_launch_no_sys], cwd=cwd_hijack, env={"PATH": empty_bin}, capture_output=True, text=True, timeout=5)
                self.assertEqual(r_py_cwd.returncode, 97, r_py_cwd.stdout + r_py_cwd.stderr)
                r_js_cwd = subprocess.run([sh_bin, "-c", js_launch_no_sys], cwd=cwd_hijack, env={"PATH": empty_bin}, capture_output=True, text=True, timeout=5)
                self.assertEqual(r_js_cwd.returncode, 98, r_js_cwd.stdout + r_js_cwd.stderr)
                self.assertNotIn("HIJACKED", r_js_cwd.stdout)

                # 5. _same_ip_transport_failure: reject IP prefix false-match (100.64.0.1 vs .10)
                #    and ~/.ssh/config LAN IP mismatch even when hostname resolves to next_target.
                self.assertFalse(t3m._same_ip_transport_failure(
                    "peerhost", "100.64.0.1", "ssh: connect to host 100.64.0.10 port 22: Connection timed out"
                ))
                self.assertFalse(t3m._same_ip_transport_failure(
                    "localhost", "127.0.0.1", "ssh: connect to host 192.0.2.50 port 22: Connection timed out"
                ))
                self.assertTrue(t3m._same_ip_transport_failure(
                    "peerhost", "fd7a:0::1", "ssh: connect to host [fd7a::1] port 22: No route to host"
                ))

                # 6. MCP resilience in BOTH PROBE and PROBE_JS:
                #    - MAX_PAGES cap on allProjects:true keeps batched counts (NO 60-call storm!) & dedups thread IDs
                #    - Legacy unsupported allProjects:true falls back cleanly, tolerating per-project errors & bad total
                #    - Noisy SSE lines (empty/malformed/primitive data:), empty {} structuredContent, non-dict projects
                #    - FIFO at t3-mcp-token does not hang read_token
                res_calls = []

                def resilient_mcp_handler(req):
                    body = json.loads(req["body"] or "{}")
                    method = body.get("method")
                    rid = body.get("id")
                    mode = resilient_mode["mode"]
                    if method == "initialize":
                        sse = (
                            "data:\n"
                            "data: not-valid-json\n"
                            "data: 123\n"
                            f'data: {json.dumps({"jsonrpc": "2.0", "id": rid, "result": {"ok": True}})}\n\n'
                        )
                        return 200, {"mcp-session-id": "sess-res", "content-type": "text/event-stream"}, sse
                    if method == "notifications/initialized":
                        return 202, {}, b""
                    params = body.get("params") or {}
                    name = params.get("name")
                    args = params.get("arguments") or {}
                    if name == "t3_environment_read":
                        return 200, {}, {"jsonrpc": "2.0", "id": rid, "result": {"structuredContent": {}}}
                    if name == "t3_project_list":
                        res = {
                            "projects": [
                                "not-a-dict",
                                {"title": "missing-id"},
                                {"id": "p1", "title": "alpha", "workspaceRoot": "/tmp/a"},
                                {"id": "p2", "title": "beta", "workspaceRoot": "/tmp/b"},
                            ],
                            "nextCursor": None,
                        }
                        return 200, {}, {"jsonrpc": "2.0", "id": rid, "result": {"structuredContent": res}}
                    res_calls.append(args)
                    if mode == "max_pages":
                        cur = int(args.get("cursor") or 0)
                        # Always return a nextCursor and repeat thread id "t-dup" across pages.
                        return 200, {}, {"jsonrpc": "2.0", "id": rid, "result": {"structuredContent": {
                            "threads": [
                                {"id": "t-dup", "projectId": "p1"},
                                {"id": f"t-{cur}", "projectId": "p2"},
                            ],
                            "nextCursor": str(cur + 1),
                        }}}
                    # legacy_fallback mode: reject allProjects, succeed on p1 with bad total, error on p2
                    if args.get("allProjects"):
                        return 200, {}, {"jsonrpc": "2.0", "id": rid, "result": {"isError": True, "content": [{"text": "unknown arg allProjects"}]}}
                    if args.get("projectId") == "p1":
                        return 200, {}, {"jsonrpc": "2.0", "id": rid, "result": {"structuredContent": {"total": "not-a-number"}}}
                    return 200, {}, {"jsonrpc": "2.0", "id": rid, "result": {"isError": True, "content": [{"text": "project gone"}]}}

                resilient_mode = {"mode": "max_pages"}
                with MockHttpServer(resilient_mcp_handler) as res_srv:
                    t3_res = os.path.join(td, "t3home-res")
                    os.makedirs(os.path.join(t3_res, "userdata"), exist_ok=True)
                    with open(os.path.join(t3_res, "userdata", "server-runtime.json"), "w", encoding="utf-8") as f:
                        json.dump({"origin": res_srv.url}, f)
                    with open(tok_file, "w", encoding="utf-8") as f:
                        f.write("minted-valid-token\n")
                    os.chmod(tok_file, 0o600)
                    env_res = dict(env, T3CODE_HOME=t3_res)

                    runners = [([sys.executable, "-B", "-", "0"], t3m.PROBE)]
                    if node_bin:
                        runners.append(([node_bin, "-", "0"], t3m.PROBE_JS))

                    resilient_mode["mode"] = "max_pages"
                    for runner_cmd, probe_src in runners:
                        res_calls.clear()
                        rr = subprocess.run(runner_cmd, input=probe_src, env=env_res, capture_output=True, text=True, timeout=15)
                        self.assertEqual(rr.returncode, 0, rr.stderr)
                        dr = json.loads(rr.stdout.strip().splitlines()[-1])
                        self.assertEqual(dr["t3"], "ok", dr)
                        self.assertEqual(dr["projectCount"], 2)
                        # Exactly 5 MAX_PAGES calls, ZERO per-project fallback calls; t-dup counted once (1 + 5 = 6).
                        self.assertEqual(len(res_calls), 5, f"expected 5 MAX_PAGES batch calls without fallback storm, got {len(res_calls)}")
                        self.assertTrue(all(c.get("allProjects") for c in res_calls))
                        self.assertEqual(dr["active"], 6)

                    resilient_mode["mode"] = "legacy_fallback"
                    for runner_cmd, probe_src in runners:
                        res_calls.clear()
                        rr = subprocess.run(runner_cmd, input=probe_src, env=env_res, capture_output=True, text=True, timeout=15)
                        self.assertEqual(rr.returncode, 0, rr.stderr)
                        dr = json.loads(rr.stdout.strip().splitlines()[-1])
                        self.assertEqual(dr["t3"], "ok", dr)
                        self.assertEqual(dr["projectCount"], 2)
                        self.assertEqual(len(dr["projects"]), 2)
                        self.assertEqual(dr["active"], 0)
                        self.assertEqual(len(res_calls), 3)  # 1 failed allProjects + 2 per-project calls

                    # FIFO at t3-mcp-token must not hang read_token in PROBE or PROBE_JS.
                    fifo_cfg = os.path.join(td, "xdg-fifo-tok")
                    os.makedirs(os.path.join(fifo_cfg, "slopops"), mode=0o700, exist_ok=True)
                    os.mkfifo(os.path.join(fifo_cfg, "slopops", "t3-mcp-token"), 0o600)
                    env_fifo = dict(env_res, XDG_CONFIG_HOME=fifo_cfg)
                    for runner_cmd, probe_src in runners:
                        rf = subprocess.run(runner_cmd, input=probe_src, env=env_fifo, capture_output=True, text=True, timeout=5)
                        self.assertEqual(rf.returncode, 0, rf.stderr)
                        df = json.loads(rf.stdout.strip().splitlines()[-1])
                        self.assertEqual(df["t3"], "auth", df)

                    # Embedded CR/LF/NUL in t3-mcp-token must be rejected (t3: "auth") and NEVER leaked in error JSON.
                    badtok_cfg = os.path.join(td, "xdg-badtok")
                    os.makedirs(os.path.join(badtok_cfg, "slopops"), mode=0o700, exist_ok=True)
                    badtok_file = os.path.join(badtok_cfg, "slopops", "t3-mcp-token")
                    env_badtok = dict(env_res, XDG_CONFIG_HOME=badtok_cfg)
                    for bad_val in ("secretpart1\nsecretpart2", "secretpart1\rsecretpart2", "secretpart1\x00secretpart2"):
                        with open(badtok_file, "w", encoding="utf-8") as f:
                            f.write(bad_val)
                        os.chmod(badtok_file, 0o600)
                        for runner_cmd, probe_src in runners:
                            rbt = subprocess.run(runner_cmd, input=probe_src, env=env_badtok, capture_output=True, text=True, timeout=5)
                            self.assertEqual(rbt.returncode, 0, rbt.stderr)
                            self.assertNotIn("secretpart1", rbt.stdout + rbt.stderr)
                            self.assertNotIn("secretpart2", rbt.stdout + rbt.stderr)
                            dbt = json.loads(rbt.stdout.strip().splitlines()[-1])
                            self.assertEqual(dbt["t3"], "auth", dbt)


class TestInstallUninstall(unittest.TestCase):
    def test_install_uninstall_idempotent_safety_and_spaces(self):
        with tempfile.TemporaryDirectory(prefix="slopops test ") as td:
            target = os.path.join(td, "my home", ".config", "omarchy", "plugins", "slopops")
            env = make_clean_env(td, {
                "HOME": os.path.join(td, "my home"),
                "SLOPOPS_PLUGIN_DIR": target,
            })
            os.makedirs(env["HOME"], exist_ok=True)

            # Help & invalid section
            self.assertEqual(subprocess.run(["bash", f"{REPO_ROOT}/install.sh", "--help"], env=env, capture_output=True).returncode, 0)
            self.assertEqual(subprocess.run(["bash", f"{REPO_ROOT}/uninstall.sh", "--help"], env=env, capture_output=True).returncode, 0)
            self.assertEqual(subprocess.run(["bash", f"{REPO_ROOT}/install.sh", "--section", "bogus"], env=env, capture_output=True).returncode, 2)

            # Destructive path refusals (including `.`, `..`, and `//`)
            bad_paths = ("/", "/.", env["HOME"], f"{env['HOME']}/.", f"{env['HOME']}//.config", "relative/path", f"{td}/../escape")
            def _check_bad_path(bad):
                bad_env = dict(env, SLOPOPS_PLUGIN_DIR=bad)
                rc_i = subprocess.run(["bash", f"{REPO_ROOT}/install.sh", "--no-enable"], env=bad_env, capture_output=True).returncode
                rc_u = subprocess.run(["bash", f"{REPO_ROOT}/uninstall.sh", "--force"], env=bad_env, capture_output=True).returncode
                return bad, rc_i, rc_u
            with concurrent.futures.ThreadPoolExecutor(max_workers=4) as pool:
                for bad, rc_i, rc_u in pool.map(_check_bad_path, bad_paths):
                    self.assertNotEqual(rc_i, 0, f"install should refuse {bad}")
                    self.assertNotEqual(rc_u, 0, f"uninstall should refuse {bad}")

            # 1. Fresh install
            # Assert repo-only directories/files exist before asserting install.sh excludes them (non-vacuous).
            self.assertTrue(os.path.isdir(os.path.join(REPO_ROOT, ".github")))
            self.assertTrue(os.path.isdir(os.path.join(REPO_ROOT, "docs")))
            self.assertTrue(os.path.isdir(os.path.join(REPO_ROOT, "tests")))
            self.assertTrue(os.path.isdir(os.path.join(REPO_ROOT, "drafts")))
            self.assertTrue(os.path.isfile(os.path.join(REPO_ROOT, "CONTRIBUTING.md")))
            self.assertTrue(os.path.isfile(os.path.join(REPO_ROOT, "scripts", "ci-local.sh")))

            r1 = subprocess.run(["bash", f"{REPO_ROOT}/install.sh", "--no-enable"], env=env, capture_output=True, text=True)
            self.assertEqual(r1.returncode, 0, r1.stdout + r1.stderr)
            for req_file in ("manifest.json", "Ops.qml", "lib.js", "LICENSE", "README.md", "secrets.env.example"):
                self.assertTrue(os.path.isfile(os.path.join(target, req_file)), f"missing installed runtime file: {req_file}")
            for sub in ("bits", "tabs"):
                for name in sorted(os.listdir(os.path.join(REPO_ROOT, sub))):
                    if name.endswith(".qml"):
                        self.assertTrue(os.path.isfile(os.path.join(target, sub, name)), f"missing installed {sub}/{name}")
            for excluded in ("tests", "drafts", "docs", ".github", ".git", "CONTRIBUTING.md"):
                self.assertFalse(os.path.exists(os.path.join(target, excluded)), f"install.sh must exclude {excluded}")
            self.assertFalse(os.path.exists(os.path.join(target, "scripts", "ci-local.sh")), "install.sh must exclude scripts/ci-local.sh")
            self.assertFalse(os.path.exists(os.path.join(target, "scripts", "__pycache__")))

            # Dynamic script permission parity: `_*` helpers -> 0644, runnable scripts -> 0755.
            repo_scripts = list_repo_scripts()
            self.assertGreaterEqual(len(repo_scripts), 10)
            for name in repo_scripts:
                dst = os.path.join(target, "scripts", name)
                self.assertTrue(os.path.isfile(dst), f"missing installed script: {name}")
                mode = stat.S_IMODE(os.lstat(dst).st_mode)
                if name.startswith("_"):
                    self.assertEqual(mode, 0o644, f"helper {name} should be 0644, got {oct(mode)}")
                else:
                    self.assertEqual(mode, 0o755, f"script {name} should be 0755, got {oct(mode)}")

            # Mirror omarchy-plugin-validate against the installed target (runs everywhere, including CI).
            validate_plugin_dir(self, target)

            # Validate installed target with real omarchy plugin validate if present.
            if shutil.which("omarchy"):
                rv = subprocess.run(["omarchy", "plugin", "validate", target], capture_output=True, text=True)
                self.assertEqual(rv.returncode, 0, rv.stdout + rv.stderr)

            # Real omarchy validation already passed on fresh install; stub omarchy for
            # subsequent filesystem/secrets/legacy sub-cases to avoid 10x redundant ~500ms spawns.
            stub_om_ok = os.path.join(td, "stub-om-ok")
            write_executable(os.path.join(stub_om_ok, "omarchy"), "#!/usr/bin/env bash\nexit 0\n")
            env_fast = dict(env, PATH=f"{stub_om_ok}:{env['PATH']}")

            # Non-vacuous __pycache__ / *.env / t3-mcp-token exclusion & source-symlink refusal on a temp repo copy.
            repo_copy = os.path.join(td, "repo-copy")
            shutil.copytree(REPO_ROOT, repo_copy, ignore=shutil.ignore_patterns(".git", "__pycache__", "dist"))
            os.makedirs(os.path.join(repo_copy, "scripts", "__pycache__"), exist_ok=True)
            with open(os.path.join(repo_copy, "scripts", "__pycache__", "dummy.pyc"), "wb") as f:
                f.write(b"fake")
            with open(os.path.join(repo_copy, "scripts", "stray.env"), "w", encoding="utf-8") as f:
                f.write("VERCEL_TOKEN=never-copy\n")
            with open(os.path.join(repo_copy, "scripts", "t3-mcp-token"), "w", encoding="utf-8") as f:
                f.write("never-copy\n")
            copy_target = os.path.join(td, "copy-target")
            r_pyc = subprocess.run(
                ["bash", os.path.join(repo_copy, "install.sh"), "--no-enable"],
                env=dict(env_fast, SLOPOPS_PLUGIN_DIR=copy_target),
                capture_output=True, text=True,
            )
            self.assertEqual(r_pyc.returncode, 0, r_pyc.stdout + r_pyc.stderr)
            self.assertFalse(os.path.exists(os.path.join(copy_target, "scripts", "__pycache__")))
            self.assertFalse(os.path.exists(os.path.join(copy_target, "scripts", "stray.env")))
            self.assertFalse(os.path.exists(os.path.join(copy_target, "scripts", "t3-mcp-token")))
            # Source symlink inside scripts/ must cause install.sh to fail closed.
            os.symlink("/etc/hosts", os.path.join(repo_copy, "scripts", "evil.sh"))
            r_symlink_src = subprocess.run(
                ["bash", os.path.join(repo_copy, "install.sh"), "--no-enable"],
                env=dict(env_fast, SLOPOPS_PLUGIN_DIR=copy_target),
                capture_output=True, text=True,
            )
            self.assertNotEqual(r_symlink_src.returncode, 0)

            # Installed script executes cleanly from path with spaces.
            rs = subprocess.run(["bash", os.path.join(target, "scripts", "status.sh"), "--help"], env=env_fast, capture_output=True, text=True)
            self.assertEqual(rs.returncode, 0)

            # XDG secrets scaffolded with 0700 dir / 0600 file.
            xdg_dir = os.path.join(env["XDG_CONFIG_HOME"], "slopops")
            xdg_sec = os.path.join(xdg_dir, "secrets.env")
            self.assertEqual(stat.S_IMODE(os.lstat(xdg_dir).st_mode), 0o700)
            self.assertEqual(stat.S_IMODE(os.lstat(xdg_sec).st_mode), 0o600)
            with open(xdg_sec, "a", encoding="utf-8") as f:
                f.write("\nVERCEL_TOKEN=keep-me\n")

            # 2. Idempotent re-install preserves XDG secrets and legacy plugin secrets.
            r2 = subprocess.run(["bash", f"{REPO_ROOT}/install.sh", "--no-enable"], env=env_fast, capture_output=True, text=True)
            self.assertEqual(r2.returncode, 0, r2.stdout + r2.stderr)
            with open(xdg_sec, "r", encoding="utf-8") as f:
                self.assertIn("VERCEL_TOKEN=keep-me", f.read())

            # 3. Rollback when omarchy plugin validate fails during upgrade.
            stub_fail = os.path.join(td, "stub-fail")
            write_executable(os.path.join(stub_fail, "omarchy"), "#!/usr/bin/env bash\nexit 1\n")
            legacy_sec = os.path.join(target, "secrets.env")
            with open(legacy_sec, "w", encoding="utf-8") as f:
                f.write("SENTRY_ORG=legacy-org\n")
            os.chmod(legacy_sec, 0o600)
            r_rb = subprocess.run(
                ["bash", f"{REPO_ROOT}/install.sh", "--no-enable"],
                env=dict(env, PATH=f"{stub_fail}:{os.environ['PATH']}"),
                capture_output=True, text=True,
            )
            self.assertNotEqual(r_rb.returncode, 0)
            self.assertTrue(os.path.isfile(legacy_sec), "rollback must preserve pre-existing install")
            leftovers = [n for n in os.listdir(os.path.dirname(target)) if n.startswith(".slopops.")]
            self.assertEqual(leftovers, [])

            # 4. Uninstall migrates/backs up differing legacy secrets.env & preserves XDG dir.
            unrelated = os.path.join(xdg_dir, "keep-unrelated.txt")
            with open(unrelated, "w", encoding="utf-8") as f:
                f.write("do not delete\n")
            ru1 = subprocess.run(["bash", f"{REPO_ROOT}/uninstall.sh"], env=env, capture_output=True, text=True)
            self.assertEqual(ru1.returncode, 0, ru1.stdout + ru1.stderr)
            self.assertFalse(os.path.exists(target))
            baks = [n for n in os.listdir(xdg_dir) if n.startswith("secrets.env.bak.")]
            self.assertEqual(len(baks), 1, "differing legacy secrets.env must be backed up")
            self.assertTrue(os.path.isfile(xdg_sec))

            # 5. Idempotent second uninstall + --purge preserves unrelated files.
            ru2 = subprocess.run(["bash", f"{REPO_ROOT}/uninstall.sh", "--purge"], env=env, capture_output=True, text=True)
            self.assertEqual(ru2.returncode, 0, ru2.stdout + ru2.stderr)
            self.assertFalse(os.path.exists(xdg_sec))
            self.assertTrue(os.path.isfile(unrelated))

            # 6. Symlink-to-repo uninstall unlinks ONLY the symlink and never touches repo!
            os.symlink(REPO_ROOT, target)
            ru_link = subprocess.run(["bash", f"{REPO_ROOT}/uninstall.sh"], env=env, capture_output=True, text=True)
            self.assertEqual(ru_link.returncode, 0, ru_link.stdout + ru_link.stderr)
            self.assertFalse(os.path.lexists(target))
            self.assertTrue(os.path.isfile(os.path.join(REPO_ROOT, "Ops.qml")))

            # 7. Refuses deleting source repo itself, unrecognized dirs, or foreign .git dir without --force.
            self.assertNotEqual(
                subprocess.run(["bash", f"{REPO_ROOT}/uninstall.sh"], env=dict(env, SLOPOPS_PLUGIN_DIR=REPO_ROOT), capture_output=True).returncode,
                0,
            )
            # Same-dir guard on install.sh skips copy cleanly.
            r_same = subprocess.run(["bash", f"{REPO_ROOT}/install.sh", "--no-enable"], env=dict(env_fast, SLOPOPS_PLUGIN_DIR=REPO_ROOT), capture_output=True, text=True)
            self.assertEqual(r_same.returncode, 0, r_same.stdout + r_same.stderr)
            self.assertIn("skipping file copy", r_same.stdout)

            # Unrecognized directory refused without --force.
            os.makedirs(target, exist_ok=True)
            with open(os.path.join(target, "other.txt"), "w", encoding="utf-8") as f:
                f.write("not slopops\n")
            self.assertNotEqual(subprocess.run(["bash", f"{REPO_ROOT}/install.sh", "--no-enable"], env=env_fast, capture_output=True).returncode, 0)
            self.assertNotEqual(subprocess.run(["bash", f"{REPO_ROOT}/uninstall.sh"], env=env_fast, capture_output=True).returncode, 0)
            shutil.rmtree(target)

            # Foreign .git directory refused without --force.
            os.makedirs(os.path.join(target, ".git"), exist_ok=True)
            with open(os.path.join(target, "Ops.qml"), "w", encoding="utf-8") as f:
                f.write("// git checkout\n")
            self.assertNotEqual(subprocess.run(["bash", f"{REPO_ROOT}/install.sh", "--no-enable"], env=env_fast, capture_output=True).returncode, 0)
            self.assertNotEqual(subprocess.run(["bash", f"{REPO_ROOT}/uninstall.sh"], env=env_fast, capture_output=True).returncode, 0)
            self.assertEqual(subprocess.run(["bash", f"{REPO_ROOT}/uninstall.sh", "--force"], env=env_fast, capture_output=True).returncode, 0)

            # 8. Legacy-only install: upgrade preserves legacy secrets, symlinked secrets refused, uninstall migrates to absent XDG!
            xdg_fresh = os.path.join(td, "xdg-legacy")
            env_leg = dict(env_fast, XDG_CONFIG_HOME=xdg_fresh)
            self.assertEqual(subprocess.run(["bash", f"{REPO_ROOT}/install.sh", "--no-enable"], env=env_leg, capture_output=True).returncode, 0)
            os.unlink(os.path.join(xdg_fresh, "slopops", "secrets.env"))
            leg_file = os.path.join(target, "secrets.env")
            with open(leg_file, "w", encoding="utf-8") as f:
                f.write("VERCEL_TOKEN=legacy-only\n")
            os.chmod(leg_file, 0o600)
            # Re-install preserves legacy secrets and does NOT scaffold redundant XDG file.
            self.assertEqual(subprocess.run(["bash", f"{REPO_ROOT}/install.sh", "--no-enable"], env=env_leg, capture_output=True).returncode, 0)
            self.assertTrue(os.path.isfile(leg_file))
            self.assertFalse(os.path.exists(os.path.join(xdg_fresh, "slopops", "secrets.env")))
            # Uninstall migrates legacy secrets to absent XDG path with 0600.
            self.assertEqual(subprocess.run(["bash", f"{REPO_ROOT}/uninstall.sh"], env=env_leg, capture_output=True).returncode, 0)
            migrated = os.path.join(xdg_fresh, "slopops", "secrets.env")
            self.assertTrue(os.path.isfile(migrated))
            self.assertEqual(stat.S_IMODE(os.lstat(migrated).st_mode), 0o600)
            with open(migrated, "r", encoding="utf-8") as f:
                self.assertIn("VERCEL_TOKEN=legacy-only", f.read())

            # Symlinked legacy secrets.env inside target is refused on upgrade & uninstall migration.
            xdg_sym = os.path.join(td, "xdg-sym")
            env_sym = dict(env_fast, XDG_CONFIG_HOME=xdg_sym)
            self.assertEqual(subprocess.run(["bash", f"{REPO_ROOT}/install.sh", "--no-enable"], env=env_sym, capture_output=True).returncode, 0)
            os.unlink(os.path.join(xdg_sym, "slopops", "secrets.env"))
            outside = os.path.join(td, "outside-secret.env")
            with open(outside, "w", encoding="utf-8") as f:
                f.write("VERCEL_TOKEN=do-not-copy\n")
            os.symlink(outside, os.path.join(target, "secrets.env"))
            r_sym_up = subprocess.run(["bash", f"{REPO_ROOT}/install.sh", "--no-enable"], env=env_sym, capture_output=True, text=True)
            self.assertEqual(r_sym_up.returncode, 0, r_sym_up.stderr)
            self.assertIn("Refusing to copy symlinked legacy secrets", r_sym_up.stderr)
            self.assertFalse(os.path.lexists(os.path.join(target, "secrets.env")))
            os.symlink(outside, os.path.join(target, "secrets.env"))
            os.unlink(os.path.join(xdg_sym, "slopops", "secrets.env"))
            r_sym_rm = subprocess.run(["bash", f"{REPO_ROOT}/uninstall.sh"], env=env_sym, capture_output=True, text=True)
            self.assertEqual(r_sym_rm.returncode, 0, r_sym_rm.stderr)
            self.assertIn("Refusing to migrate symlinked legacy secrets", r_sym_rm.stderr)
            self.assertFalse(os.path.exists(os.path.join(xdg_sym, "slopops", "secrets.env")))

            # 9. Stubbed live omarchy + omarchy-shell CLI integration (--section, upgrade reload, uninstall disable, stopped shell).
            cli_bin = os.path.join(td, "cli-bin")
            cli_log = os.path.join(td, "cli.log")
            write_executable(
                os.path.join(cli_bin, "omarchy"),
                f"""#!/usr/bin/env bash
echo "omarchy $*" >> {shlex.quote(cli_log)}
exit 0
""",
            )
            write_executable(
                os.path.join(cli_bin, "omarchy-shell"),
                f"""#!/usr/bin/env bash
echo "omarchy-shell $*" >> {shlex.quote(cli_log)}
if [[ "${{STUB_SHELL_LIVE:-1}}" != "1" ]]; then exit 1; fi
if [[ "$*" == "shell listPlugins" ]]; then echo '[{{"id":"slopops"}}]'; fi
exit 0
""",
            )
            env_cli = make_clean_env(td, {
                "HOME": os.path.join(td, "cli-home"),
                "PATH": f"{cli_bin}:{os.environ['PATH']}",
                "SLOPOPS_PLUGIN_DIR": None,
            })
            os.makedirs(env_cli["HOME"], exist_ok=True)
            r_live = subprocess.run(["bash", f"{REPO_ROOT}/install.sh", "--section", "left"], env=env_cli, capture_output=True, text=True)
            self.assertEqual(r_live.returncode, 0, r_live.stdout + r_live.stderr)
            r_upg = subprocess.run(["bash", f"{REPO_ROOT}/install.sh"], env=env_cli, capture_output=True, text=True)
            self.assertEqual(r_upg.returncode, 0, r_upg.stdout + r_upg.stderr)
            r_rm = subprocess.run(["bash", f"{REPO_ROOT}/uninstall.sh"], env=env_cli, capture_output=True, text=True)
            self.assertEqual(r_rm.returncode, 0, r_rm.stdout + r_rm.stderr)
            with open(cli_log, "r", encoding="utf-8") as f:
                cli_lines = f.read().splitlines()
            self.assertIn("omarchy plugin enable slopops --section left", cli_lines)
            self.assertIn("omarchy bar put slopops", cli_lines)
            self.assertIn("omarchy-shell shell reloadPlugins", cli_lines)
            self.assertIn("omarchy plugin disable slopops", cli_lines)
            # Stopped shell still exits 0 with fallback note.
            r_stopped = subprocess.run(["bash", f"{REPO_ROOT}/install.sh"], env=dict(env_cli, STUB_SHELL_LIVE="0"), capture_output=True, text=True)
            self.assertEqual(r_stopped.returncode, 0)
            self.assertIn("omarchy-shell is not running", r_stopped.stdout)


VALID_SECTIONS = {"left", "centerBegin", "center", "centerEnd", "tray", "right"}
KIND_ENTRYPOINTS = {
    "bar": "bar",
    "bar-widget": "barWidget",
    "menu": "menu",
    "overlay": "overlay",
    "panel": "panel",
    "service": "service",
}


def list_repo_scripts():
    """Shared runtime scripts/ inventory matching install.sh & .gitignore exclusions."""
    return [
        name for name in sorted(os.listdir(SCRIPTS_DIR))
        if not name.startswith(".")
        and os.path.isfile(os.path.join(SCRIPTS_DIR, name))
        and not name.endswith((".pyc", ".pyo", ".env"))
        and name not in ("t3-mcp-token", "ci-local.sh")
    ]


def validate_plugin_dir(tc, plugin_dir):
    """Single-source-of-truth mirror of `omarchy plugin validate` (runs on Ubuntu CI & locally)."""
    manifest_path = os.path.join(plugin_dir, "manifest.json")
    tc.assertTrue(os.path.isfile(manifest_path) and not os.path.islink(manifest_path), f"missing manifest.json in {plugin_dir}")
    with open(manifest_path, "r", encoding="utf-8") as f:
        m = json.load(f)
    tc.assertIsInstance(m, dict)

    # Strict integer 1 (reject bool True and string "1").
    sv = m.get("schemaVersion")
    tc.assertTrue(type(sv) is int and sv == 1, f"schemaVersion must be integer 1, got {sv!r}")

    for field in ("id", "name", "version", "kinds", "entryPoints"):
        tc.assertIn(field, m, f"manifest missing required field {field!r}")

    pid = m["id"]
    tc.assertIsInstance(pid, str)
    tc.assertRegex(pid, r"\A[A-Za-z0-9][A-Za-z0-9._-]*\Z")
    tc.assertNotIn("..", pid)
    tc.assertFalse(pid.startswith("omarchy."), f"reserved plugin id: {pid}")

    version = m["version"]
    tc.assertIsInstance(version, str)
    tc.assertRegex(version, r"\A\d+\.\d+\.\d+(?:[-+][A-Za-z0-9.-]+)?\Z")

    kinds = m["kinds"]
    tc.assertIsInstance(kinds, list)
    tc.assertGreater(len(kinds), 0)

    entry_points = m["entryPoints"]
    tc.assertIsInstance(entry_points, dict)
    real_root = os.path.realpath(plugin_dir)
    for key, ep in entry_points.items():
        tc.assertIsInstance(ep, str)
        tc.assertTrue(len(ep) > 0, f"empty entryPoint for {key}")
        tc.assertNotIn("\n", ep)
        tc.assertFalse(ep.startswith("/"), f"entryPoint must be relative: {ep!r}")
        tc.assertNotIn("..", ep, f"entryPoint must not contain '..': {ep!r}")
        full = os.path.join(plugin_dir, ep)
        tc.assertFalse(os.path.islink(full), f"entryPoint must not be symlink: {ep!r}")
        tc.assertTrue(os.path.isfile(full), f"entryPoint missing: {ep!r}")
        tc.assertEqual(os.path.commonpath([real_root, os.path.realpath(full)]), real_root)

    for kind, ep_key in KIND_ENTRYPOINTS.items():
        if kind in kinds:
            tc.assertIn(ep_key, entry_points, f"kind {kind!r} requires entryPoints.{ep_key!r}")

    bw = m.get("barWidget")
    if isinstance(bw, dict):
        if "defaultSection" in bw:
            tc.assertIn(bw["defaultSection"], VALID_SECTIONS)
        defaults = bw.get("defaults") or {}
        for entry in bw.get("schema") or []:
            k = entry["key"]
            if entry.get("type") == "integer" and k in defaults:
                val = defaults[k]
                tc.assertTrue(type(val) is int, f"default for {k} must be int")
                if "min" in entry:
                    tc.assertGreaterEqual(val, entry["min"], f"default for {k} below min")
                if "max" in entry:
                    tc.assertLessEqual(val, entry["max"], f"default for {k} above max")

    links = []
    for root, dirs, files in os.walk(plugin_dir):
        if ".git" in dirs:
            dirs.remove(".git")
        for name in dirs + files:
            full = os.path.join(root, name)
            if os.path.islink(full):
                links.append(full)
    tc.assertEqual(links, [], f"symlinks forbidden in Omarchy plugin folders: {links}")
    return m


def parse_env_allowlist():
    with open(os.path.join(SCRIPTS_DIR, "_env.sh"), "r", encoding="utf-8") as f:
        src = f.read()
    m = re.search(r"_slopops_key_allowed\(\)\s*\{.*?case\s+\"\$1\"\s+in\s+([A-Z0-9_|]+)\)", src, re.S)
    if not m:
        raise AssertionError("Could not parse _slopops_key_allowed() from scripts/_env.sh")
    return tuple(m.group(1).split("|"))


class TestParityAndQmlSafety(unittest.TestCase):
    def test_zero_symlinks_in_repo(self):
        validate_plugin_dir(self, REPO_ROOT)
        if shutil.which("omarchy"):
            rv = subprocess.run(["omarchy", "plugin", "validate", REPO_ROOT], capture_output=True, text=True, timeout=10)
            self.assertEqual(rv.returncode, 0, rv.stdout + rv.stderr)

    def test_manifest_qml_readme_config_parity(self):
        manifest = validate_plugin_dir(self, REPO_ROOT)
        with open(os.path.join(REPO_ROOT, "Ops.qml"), "r", encoding="utf-8") as f:
            ops_qml = f.read()
        with open(os.path.join(REPO_ROOT, "README.md"), "r", encoding="utf-8") as f:
            readme = f.read()
        with open(os.path.join(REPO_ROOT, "secrets.env.example"), "r", encoding="utf-8") as f:
            sec_example = f.read()

        # Version & URL parity across manifest.json, _http.py, t3envs, README.md, and drafts.
        version = manifest["version"]
        self.assertEqual(_http.USER_AGENT, f"slopops/{version}")
        with open(os.path.join(SCRIPTS_DIR, "t3envs"), "r", encoding="utf-8") as f:
            t3_src = f.read()
        client_versions = re.findall(r'"?slopops-t3envs"?\s*,\s*"?version"?\s*:\s*"([^"]+)"', t3_src)
        self.assertEqual(len(client_versions), 2)
        self.assertTrue(all(v == version for v in client_versions), f"t3envs clientInfo mismatch: {client_versions}")
        for url_field in ("homepage", "repository"):
            self.assertIn(manifest[url_field], readme, f"README missing manifest {url_field}: {manifest[url_field]}")
        rel_notes_path = os.path.join(REPO_ROOT, "drafts", f"v{version}-release-notes.md")
        checklist_path = os.path.join(REPO_ROOT, "drafts", f"v{version}-publish-checklist.md")
        self.assertTrue(os.path.isfile(rel_notes_path), f"missing release notes for v{version}")
        self.assertTrue(os.path.isfile(checklist_path), f"missing publish checklist for v{version}")
        with open(rel_notes_path, "r", encoding="utf-8") as f:
            rel_notes = f.read()
        self.assertIn(f"/v{version}/docs/preview.png", rel_notes)
        with open(checklist_path, "r", encoding="utf-8") as f:
            checklist = f.read()
        self.assertIn(f"releases/tag/v{version}", checklist)
        self.assertIn(f"slopops-v{version}.tar.gz", checklist)
        self.assertIn("docs/social-preview.png", checklist)
        self.assertNotIn("gh run list", checklist)
        self.assertNotIn("gh run watch", checklist)

        defaults = manifest["barWidget"]["defaults"]
        schema = manifest["barWidget"]["schema"]
        schema_keys = {entry["key"]: entry["type"] for entry in schema}
        ops_keys = set(re.findall(r'setting\(\s*"([^"]+)"', ops_qml))

        self.assertEqual(set(defaults.keys()), set(schema_keys.keys()))
        self.assertEqual(set(defaults.keys()), ops_keys)
        self.assertEqual(defaults["sentryUrl"], "")
        self.assertEqual(defaults["posthogUrl"], "")

        # Every config key + its manifest type + exact default appears in README Configuration Reference and Ops.qml.
        for key, typ in schema_keys.items():
            default_repr = json.dumps(defaults[key])
            self.assertRegex(
                readme,
                rf"\|\s*`{re.escape(key)}`\s*\|\s*`{re.escape(typ)}`\s*\|\s*`{re.escape(default_repr)}`",
                f"README missing key/type/default for {key} ({default_repr})",
            )
            self.assertRegex(
                ops_qml,
                rf'setting\(\s*"{re.escape(key)}"\s*,\s*{re.escape(default_repr)}\s*\)',
                f"Ops.qml fallback mismatch for {key} (expected {default_repr})",
            )

        # Validate every `omarchy bar set slopops <key> <val> [--json]` command in README covers all distinct schema keys.
        bar_set_cmds = re.findall(r"omarchy bar set slopops\s+([^\n`]+)", readme)
        concrete_cmds = [c for c in bar_set_cmds if not c.lstrip().startswith(("<", "."))]
        covered_keys = set()
        for raw_cmd in concrete_cmds:
            tokens = shlex.split(raw_cmd)
            key, val = tokens[0], tokens[1]
            self.assertIn(key, schema_keys, f"README references unknown key: {key}")
            covered_keys.add(key)
            if "--json" in tokens:
                parsed = json.loads(val)
                if schema_keys[key] == "integer":
                    self.assertTrue(type(parsed) is int, f"expected JSON integer for {key}, got {parsed!r}")
            else:
                self.assertEqual(schema_keys[key], "string", f"non-string key {key} should use --json")
        self.assertEqual(covered_keys, set(schema_keys.keys()), f"README bar set examples missing keys: {set(schema_keys) - covered_keys}")

        # secrets.env.example must contain zero real/non-empty active tokens.
        for line in sec_example.splitlines():
            s = line.strip()
            if not s or s.startswith("#"):
                continue
            self.assertTrue(s.endswith("="), f"secrets.env.example must not have non-empty value: {s}")

        # Dynamically parse allowlisted env vars from scripts/_env.sh; assert README, PROVIDER_ENV_KEYS & status.sh SECRET_KEYS match.
        allowlisted = parse_env_allowlist()
        self.assertGreaterEqual(len(allowlisted), 8)
        self.assertTrue(set(PROVIDER_ENV_KEYS).issuperset(allowlisted), "PROVIDER_ENV_KEYS missing allowlisted env var")
        with open(os.path.join(SCRIPTS_DIR, "status.sh"), "r", encoding="utf-8") as f:
            status_src = f.read()
        sk_match = re.search(r"SECRET_KEYS\s*=\s*\{([^}]+)\}", status_src, re.S)
        self.assertIsNotNone(sk_match, "SECRET_KEYS not found in scripts/status.sh")
        status_secret_keys = set(re.findall(r'"([A-Z0-9_]+)"', sk_match.group(1)))
        self.assertEqual(status_secret_keys, set(allowlisted), "scripts/status.sh SECRET_KEYS drifted from scripts/_env.sh")
        for var in allowlisted:
            self.assertIn(f"`{var}`", readme)

    def test_lib_js_helpers(self):
        node_bin = resolve_real_bin("node")
        if not node_bin:
            if os.environ.get("SLOPOPS_REQUIRE_NODE") == "1":
                self.fail("node is required when SLOPOPS_REQUIRE_NODE=1")
            self.skipTest("node unavailable")

        with open(os.path.join(REPO_ROOT, "lib.js"), "r", encoding="utf-8") as f:
            raw_js = f.read()
        # Strip QML's `.pragma library` directive before evaluating in Node.
        js_body = re.sub(r"^\s*\.pragma\s+library\s*$", "", raw_js, count=1, flags=re.M)
        harness = js_body + """
const assert = require("assert");
const now = Date.now();
assert.strictEqual(ago(""), "");
assert.strictEqual(ago("not-a-date"), "not-a-date");
assert.strictEqual(ago(new Date(now - 30 * 1000).toISOString()), "30s");
assert.strictEqual(ago(new Date(now - 5 * 60 * 1000).toISOString()), "5m");
assert.strictEqual(ago(new Date(now - 3 * 3600 * 1000).toISOString()), "3h");
assert.strictEqual(ago(new Date(now - 2 * 86400 * 1000).toISOString()), "2d");
assert.strictEqual(ago(new Date(now + 60 * 1000).toISOString()), "0s");

assert.strictEqual(fmt(0), "0");
assert.strictEqual(fmt(999), "999");
assert.strictEqual(fmt(1500), "1.5k");
assert.strictEqual(fmt(2500000), "2.5M");
assert.strictEqual(fmt(3200000000), "3.2B");

assert.strictEqual(levelColor("error"), "#f38ba8");
assert.strictEqual(levelColor("FATAL"), "#f38ba8");
assert.strictEqual(levelColor("warning"), "#f9e2af");
assert.strictEqual(levelColor("info"), "#89b4fa");

assert.strictEqual(localPath("file:///tmp/my%20dir/a.sh"), "/tmp/my dir/a.sh");
assert.strictEqual(localPath("file:///tmp/%ZZbad"), "/tmp/%ZZbad");

assert.strictEqual(isHttpUrl("https://example.com/a?b=1#c"), true);
assert.strictEqual(isHttpUrl("http://127.0.0.1:3773/mcp"), true);
assert.strictEqual(isHttpUrl(" https://example.com "), false);
assert.strictEqual(isHttpUrl("javascript:alert(1)"), false);
assert.strictEqual(isHttpUrl("file:///etc/passwd"), false);
assert.strictEqual(isHttpUrl('https://example.com/"quote'), false);
assert.strictEqual(isHttpUrl("https://example.com/\\nnewline"), false);

assert.deepStrictEqual(parsePorts("22, 5900, 0, 65536, -1, abc, 22, 443"), ["22", "5900", "443"]);
assert.deepStrictEqual(parsePorts(""), []);

assert.strictEqual(clampRefreshSeconds(10, 30), 30);
assert.strictEqual(clampRefreshSeconds(10, 300), 300);
assert.strictEqual(clampRefreshSeconds(999999, 30), 86400);
assert.strictEqual(clampRefreshSeconds("bad", 30), 90);
assert.strictEqual(clampRefreshSeconds(120.9, 30), 120);

// Full badge color & tooltip matrix.
assert.strictEqual(badgeColorFor({}), "#f9e2af");
assert.strictEqual(badgeTipFor({}), "ops: checking...");
assert.strictEqual(badgeColorFor({ pollError: "exit 1" }), "#f9e2af");
assert.ok(badgeTipFor({ pollError: "exit 1" }).includes("exit 1"));
assert.strictEqual(badgeColorFor({ creds: {}, errors: {}, deployErrors: 0, sentryErrors: 0, offlinePeers: 0, fleetPeers: 0 }), "#f9e2af");
assert.ok(badgeTipFor({ creds: {}, errors: {}, deployErrors: 0, sentryErrors: 0, offlinePeers: 0, fleetPeers: 0 }).includes("no services configured"));
// Zero-token Fleet-only nominal stays green!
assert.strictEqual(badgeColorFor({ creds: {}, errors: {}, deployErrors: 0, sentryErrors: 0, offlinePeers: 0, fleetPeers: 3 }), "#a6e3a1");
assert.strictEqual(badgeTipFor({ creds: {}, errors: {}, deployErrors: 0, sentryErrors: 0, offlinePeers: 0, fleetPeers: 3 }), "ops: nominal");
// Partial-stack healthy stays green!
assert.strictEqual(badgeColorFor({ creds: { vercel: true }, errors: {}, deployErrors: 0, sentryErrors: 0, offlinePeers: 0, fleetPeers: 0 }), "#a6e3a1");
// Service error / offline peer -> warning yellow
assert.strictEqual(badgeColorFor({ creds: { vercel: true }, errors: { vercel: "401" }, deployErrors: 0, sentryErrors: 0, offlinePeers: 0, fleetPeers: 0 }), "#f9e2af");
assert.ok(badgeTipFor({ creds: { vercel: true }, errors: { vercel: "401" }, deployErrors: 0, sentryErrors: 0, offlinePeers: 0, fleetPeers: 0 }).includes("401"));
assert.strictEqual(badgeColorFor({ creds: { sentry: true }, errors: { sentry: "500" }, deployErrors: 0, sentryErrors: 0, offlinePeers: 0, fleetPeers: 0 }), "#f9e2af");
assert.strictEqual(badgeColorFor({ creds: {}, errors: {}, deployErrors: 0, sentryErrors: 0, offlinePeers: 2, fleetPeers: 4 }), "#f9e2af");
assert.ok(badgeTipFor({ creds: {}, errors: {}, deployErrors: 0, sentryErrors: 0, offlinePeers: 2, fleetPeers: 4 }).includes("2 offline peers"));
// Alert red with truncation + warning suffix
const alertBadge = { creds: { vercel: true, sentry: true }, errors: {}, deployErrors: 1, sentryErrors: 1200, sentryTruncated: true, offlinePeers: 1, fleetPeers: 2 };
assert.strictEqual(badgeColorFor(alertBadge), "#f38ba8");
const alertTip = badgeTipFor(alertBadge);
assert.ok(alertTip.startsWith("ops: alert - "));
assert.ok(alertTip.includes("1 deploy project failing"));
assert.ok(alertTip.includes("1.2k+ sentry events"));
assert.ok(alertTip.includes("1 offline peer"));
console.log("LIB_JS_PASS");
"""
        r = subprocess.run([node_bin, "-e", harness], capture_output=True, text=True, timeout=15)
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertIn("LIB_JS_PASS", r.stdout)

    def test_ci_workflow_and_dependabot(self):
        ci_path = os.path.join(REPO_ROOT, ".github", "workflows", "ci.yml")
        dep_path = os.path.join(REPO_ROOT, ".github", "dependabot.yml")
        for p in (ci_path, dep_path):
            self.assertTrue(os.path.isfile(p) and not os.path.islink(p), f"missing regular file: {p}")

        with open(ci_path, "r", encoding="utf-8") as f:
            ci = f.read()
        with open(dep_path, "r", encoding="utf-8") as f:
            dep = f.read()

        self.assertIn("package-ecosystem: \"github-actions\"", dep)

        # Permissions, timeouts, checkout hardening (assert per-job / per-checkout counts and forbid write perms).
        self.assertRegex(ci, r"(?m)^permissions:\s*\{\s*\}\s*$")
        self.assertNotRegex(ci, r"(?m):\s*write\b", "CI workflow must not request write permissions")
        self.assertGreaterEqual(len(re.findall(r"(?m)^\s*contents:\s*read\s*$", ci)), 2)
        self.assertGreaterEqual(len(re.findall(r"(?m)^\s*timeout-minutes:\s*\d+\s*$", ci)), 2)
        self.assertGreaterEqual(len(re.findall(r"(?m)^\s*persist-credentials:\s*false\s*$", ci)), 2)
        self.assertIn("fetch-depth: 0", ci)

        # Every `uses:` pins a 40-char commit SHA, and all uses of the same action share one SHA.
        uses_matches = re.findall(r"(?m)^\s*-?\s*uses:\s*([^\s#]+)", ci)
        self.assertGreaterEqual(len(uses_matches), 2)
        seen_shas = {}
        for ref in uses_matches:
            self.assertRegex(ref, r"^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+(?:/[^\s@]+)?@[0-9a-f]{40}$", f"unpinned action: {ref}")
            action_name, sha = ref.rsplit("@", 1)
            if action_name in seen_shas:
                self.assertEqual(seen_shas[action_name], sha, f"mismatched SHAs for {action_name}")
            seen_shas[action_name] = sha

        # Zero `${{ ... }}` expression interpolation inside any `run:` block (non-vacuous count check).
        lines = ci.splitlines()
        run_blocks = 0
        i = 0
        while i < len(lines):
            m = re.match(r"^(\s*)(?:-\s*)?run:\s*(.*)$", lines[i])
            if m:
                run_blocks += 1
                base_indent = len(m.group(1))
                inline = m.group(2).strip()
                if inline and not inline.startswith(("|", ">")):
                    self.assertNotIn("${{", inline, f"expression interpolation in inline run at line {i + 1}")
                else:
                    i += 1
                    while i < len(lines):
                        ln = lines[i]
                        if ln.strip() == "":
                            i += 1
                            continue
                        cur_indent = len(ln) - len(ln.lstrip(" "))
                        if cur_indent <= base_indent:
                            i -= 1
                            break
                        self.assertNotIn("${{", ln, f"expression interpolation in run block at line {i + 1}: {ln}")
                        i += 1
            i += 1
        self.assertGreaterEqual(run_blocks, 6, f"expected >= 6 run blocks in ci.yml, found {run_blocks}")

        # Required checks in CI workflow (structural, no hardcoded tool versions).
        self.assertRegex(ci, r'(?s)for\s+(\w+)\s+in\s+[^\n]+;\s*do\b.*?\bbash\s+-n\s+"?\$\1"?.*?\bdone\b', "bash -n must loop per file")
        self.assertIn("PYTHONPYCACHEPREFIX=", ci)
        self.assertIn("py_compile", ci)
        self.assertRegex(ci, r'(?m)^\s*SLOPOPS_REQUIRE_NODE:\s*["\']?1["\']?\s*$')
        self.assertIn("unittest discover -s tests -v", ci)
        self.assertIn("GITLEAKS_VERSION:", ci)
        self.assertIn("GITLEAKS_SHA256:", ci)
        self.assertIn("sha256sum -c -", ci)
        self.assertIn(".gitleaks.toml", ci)
        self.assertIn(".gitleaksignore", ci)
        self.assertRegex(ci, r'(?m)^\s*"\$bin"\s+git\b(?=.*--redact\b)(?=.*--ignore-gitleaks-allow\b)(?=.*--gitleaks-ignore-path\b)')
        self.assertRegex(ci, r'(?m)^\s*"\$bin"\s+dir\b(?=.*--redact\b)(?=.*--ignore-gitleaks-allow\b)(?=.*--gitleaks-ignore-path\b)')
        self.assertRegex(ci, r"(?s)github\.ref_type == 'tag'.*?manifest\.json")

    def test_readme_links_badge_and_preview_png(self):
        with open(os.path.join(REPO_ROOT, "README.md"), "r", encoding="utf-8") as f:
            readme = f.read()

        # GitHub Actions CI badge removed in favor of local CI (scripts/ci-local.sh + CONTRIBUTING.md).
        self.assertNotIn("actions/workflows/ci.yml/badge.svg", readme)
        self.assertIn("./scripts/ci-local.sh", readme)
        self.assertIn("CONTRIBUTING.md", readme)

        # Build valid GFM heading slugs to verify internal `#anchor` links.
        heading_slugs = set()
        for line in readme.splitlines():
            hm = re.match(r"^#{1,6}\s+(.*)$", line)
            if hm:
                slug = re.sub(r"[^a-z0-9 -]", "", hm.group(1).strip().lower()).replace(" ", "-")
                heading_slugs.add(slug)

        # Collect all Markdown links/images and HTML <img src="...">.
        md_targets = re.findall(r"!?\[[^\]]*\]\(([^)\s]+)", readme)
        html_imgs = re.findall(r'<img\b[^>]*\bsrc=["\']([^"\']+)["\']', readme, re.I)
        all_targets = md_targets + html_imgs
        self.assertIn("docs/preview.png", all_targets, "README.md must reference docs/preview.png")

        real_root = os.path.realpath(REPO_ROOT)
        anchor_checked = 0
        for target in all_targets:
            if target.startswith(("http://", "https://", "mailto:")):
                continue
            if target.startswith("#"):
                anchor_checked += 1
                self.assertIn(target[1:], heading_slugs, f"broken README internal anchor: {target}")
                continue
            rel = target.split("#", 1)[0].split("?", 1)[0]
            if not rel:
                continue
            full = os.path.join(REPO_ROOT, rel)
            self.assertFalse(os.path.islink(full), f"README links to symlink: {rel}")
            self.assertTrue(os.path.isfile(full), f"README local link missing: {rel}")
            self.assertEqual(os.path.commonpath([real_root, os.path.realpath(full)]), real_root)
        self.assertGreaterEqual(anchor_checked, 10)

        # Validate docs/preview.png and docs/social-preview.png binary integrity, dimensions, zlib stream, & zero ancillary metadata chunks.
        def assert_clean_png(rel_path, min_bytes, max_bytes, exact_dims=None):
            png_path = os.path.join(REPO_ROOT, rel_path)
            self.assertTrue(os.path.isfile(png_path) and not os.path.islink(png_path), f"missing regular PNG: {rel_path}")
            size = os.path.getsize(png_path)
            self.assertGreater(size, min_bytes, f"{rel_path} unexpectedly tiny: {size} bytes")
            self.assertLessEqual(size, max_bytes, f"{rel_path} too large: {size} bytes")

            with open(png_path, "rb") as f:
                raw = f.read()
            self.assertEqual(raw[:8], b"\x89PNG\r\n\x1a\n", f"invalid PNG magic bytes in {rel_path}")
            allowed_chunks = {b"IHDR", b"PLTE", b"tRNS", b"IDAT", b"IEND", b"sRGB", b"gAMA", b"cHRM"}
            pos = 8
            chunk_idx = 0
            idat_parts = []
            saw_ihdr = False
            saw_iend = False
            while pos < len(raw):
                self.assertLessEqual(pos + 12, len(raw), f"truncated PNG chunk in {rel_path}")
                length = struct.unpack(">I", raw[pos:pos + 4])[0]
                ctype = raw[pos + 4:pos + 8]
                cdata_end = pos + 8 + length
                self.assertLessEqual(cdata_end + 4, len(raw), f"truncated PNG chunk data for {ctype!r} in {rel_path}")
                cdata = raw[pos + 8:cdata_end]
                crc = struct.unpack(">I", raw[cdata_end:cdata_end + 4])[0]
                self.assertEqual(zlib.crc32(ctype + cdata) & 0xFFFFFFFF, crc, f"PNG CRC mismatch in {ctype!r} ({rel_path})")
                self.assertIn(ctype, allowed_chunks, f"disallowed PNG metadata/ancillary chunk {ctype!r} in {rel_path}")
                if chunk_idx == 0:
                    self.assertEqual(ctype, b"IHDR", f"first PNG chunk must be IHDR in {rel_path}")
                    self.assertEqual(length, 13, f"IHDR length must be 13 in {rel_path}")
                    w, h = struct.unpack(">II", cdata[:8])
                    self.assertGreater(w, 0)
                    self.assertGreater(h, 0)
                    if exact_dims is not None:
                        self.assertEqual((w, h), exact_dims, f"{rel_path} dimensions must be {exact_dims[0]}x{exact_dims[1]}, got {w}x{h}")
                    saw_ihdr = True
                elif ctype == b"IDAT":
                    idat_parts.append(cdata)
                pos = cdata_end + 4
                chunk_idx += 1
                if ctype == b"IEND":
                    self.assertEqual(length, 0, f"IEND chunk must have length 0 in {rel_path}")
                    saw_iend = True
                    self.assertEqual(pos, len(raw), f"trailing bytes after PNG IEND in {rel_path}")
                    break
            self.assertTrue(saw_ihdr and idat_parts and saw_iend, f"incomplete PNG structure in {rel_path}")
            self.assertGreater(len(zlib.decompress(b"".join(idat_parts))), 0)

        assert_clean_png("docs/preview.png", min_bytes=1024, max_bytes=80 * 1024)
        assert_clean_png("docs/social-preview.png", min_bytes=4096, max_bytes=250 * 1024, exact_dims=(1280, 640))

        # README ## Files documents key repo files, workflows, preview, social preview, QML tabs/bits, and scripts.
        files_sec = readme.split("## Files", 1)[1]
        for expected in (
            ".github/workflows/ci.yml",
            ".github/dependabot.yml",
            "CONTRIBUTING.md",
            "scripts/ci-local.sh",
            "docs/preview.png",
            "docs/social-preview.png",
            "manifest.json",
            "Ops.qml",
            "lib.js",
            "install.sh",
            "uninstall.sh",
            "tests/test_slopops.py",
        ):
            self.assertIn(expected, files_sec, f"README ## Files missing {expected}")
        for sub in ("bits", "tabs"):
            for name in sorted(os.listdir(os.path.join(REPO_ROOT, sub))):
                if name.endswith(".qml"):
                    self.assertIn(name, files_sec, f"README ## Files missing {sub}/{name}")
        for name in list_repo_scripts():
            self.assertIn(name, files_sec, f"README ## Files missing scripts/{name}")

    def test_static_qml_regression_checks(self):
        qml_files = [os.path.join(REPO_ROOT, "Ops.qml")]
        for sub in ("bits", "tabs"):
            d = os.path.join(REPO_ROOT, sub)
            for name in sorted(os.listdir(d)):
                if name.endswith(".qml"):
                    qml_files.append(os.path.join(d, name))

        for path in qml_files:
            with open(path, "r", encoding="utf-8") as f:
                src = f.read()
            rel = os.path.relpath(path, REPO_ROOT)

            # No bare `Color.` (must be `Commons.Color.`) outside comments.
            for idx, line in enumerate(src.splitlines(), 1):
                code = line.split("//", 1)[0]
                self.assertIsNone(
                    re.search(r"(?<![A-Za-z0-9_.])Color\.", code),
                    f"bare Color. found in {rel}:{idx}: {line}",
                )
            self.assertNotIn(".bar.shellQuote", src, f"nonexistent bar.shellQuote in {rel}")
            self.assertNotIn('replace(/^file:\\/\\//, "")', src, f"un-decoded file:// URL in {rel}; use Lib.localPath")

            # Block-level check: every Text { ... } block declares textFormat: Text.PlainText.
            for m in re.finditer(r"(?<![A-Za-z0-9_])Text\s*\{", src):
                depth = 1
                pos = m.end()
                while pos < len(src) and depth > 0:
                    if src[pos] == "{":
                        depth += 1
                    elif src[pos] == "}":
                        depth -= 1
                    pos += 1
                block = src[m.start():pos]
                self.assertIn("textFormat: Text.PlainText", block, f"Text block missing Text.PlainText in {rel}")

        # StatusLight must not shadow Item.state.
        with open(os.path.join(REPO_ROOT, "bits", "StatusLight.qml"), "r", encoding="utf-8") as f:
            sl = f.read()
        self.assertNotRegex(sl, r"\bproperty\s+\w+\s+state\b")
        with open(os.path.join(REPO_ROOT, "tabs", "FleetTab.qml"), "r", encoding="utf-8") as f:
            ft = f.read()
        self.assertNotRegex(ft, r"StatusLight\s*\{[^}]*\bstate\s*:")

        # LineRow MouseArea must be declared before `Item { id: extra`.
        with open(os.path.join(REPO_ROOT, "bits", "LineRow.qml"), "r", encoding="utf-8") as f:
            lr = f.read()
        self.assertLess(lr.index("id: mouse"), lr.index("id: extra"))

        # SentryTab must invoke promote.sh via Process { id: promoteProc }.
        with open(os.path.join(REPO_ROOT, "tabs", "SentryTab.qml"), "r", encoding="utf-8") as f:
            st = f.read()
        self.assertIn("id: promoteProc", st)

        # TrafficTab 30-day bars must scale against barRow.height (never overflow chart.height).
        with open(os.path.join(REPO_ROOT, "tabs", "TrafficTab.qml"), "r", encoding="utf-8") as f:
            tt = f.read()
        self.assertIn("id: barRow", tt)
        self.assertIn("* barRow.height", tt)
        self.assertNotIn("* chart.height", tt)

    def test_headless_quickshell_runtime(self):
        qs_bin = shutil.which("quickshell")
        omarchy_candidates = [
            os.environ.get("OMARCHY_PATH", "").strip(),
            os.path.expanduser("~/omarchy"),
            os.path.expanduser("~/.local/share/omarchy"),
            "/usr/share/omarchy",
        ]
        omarchy_shell = next(
            (os.path.join(base, "shell") for base in omarchy_candidates if base and os.path.isdir(os.path.join(base, "shell"))),
            "",
        )
        if not qs_bin or not omarchy_shell:
            if os.environ.get("SLOPOPS_REQUIRE_QUICKSHELL") == "1":
                self.fail("quickshell and OMARCHY_PATH/shell are required when SLOPOPS_REQUIRE_QUICKSHELL=1")
            self.skipTest("quickshell or OMARCHY_PATH/shell unavailable")

        with open(os.path.join(REPO_ROOT, "manifest.json"), "r", encoding="utf-8") as f:
            manifest_defaults = dict(json.load(f)["barWidget"]["defaults"])
        manifest_defaults["sentryOrg"] = "acme"
        manifest_defaults["issueRepo"] = "owner/repo"
        live_cfg_json = json.dumps(manifest_defaults)

        with tempfile.TemporaryDirectory() as td:
            cfg = os.path.join(td, "config")
            os.makedirs(cfg)
            for item in os.listdir(omarchy_shell):
                if item != "shell.qml":
                    os.symlink(os.path.join(omarchy_shell, item), os.path.join(cfg, item))

            os.symlink(REPO_ROOT, os.path.join(cfg, "slopops_under_test"))
            shell_qml = f"""
import QtQuick
import Quickshell
import "slopops_under_test/lib.js" as Lib
import "slopops_under_test/bits" as Bits
import "slopops_under_test/tabs" as Tabs

ShellRoot {{
  id: root

  Item {{
    id: host
    width: 620
    height: 450

    property var mockBar: QtObject {{
      property var commands: []
      function run(c) {{ commands.push(c) }}
    }}
    property var liveCfg: ({live_cfg_json})

    Bits.StatusLight {{ id: sl; status: "ok"; tooltipText: "ts: online" }}
    Bits.LineRow {{ id: lr; width: 400; title: "<img src=\\"https://example.invalid/x\\">"; sub: "<b>sub</b>"; meta: "1k" }}

    Tabs.FleetTab {{
      id: fleet
      width: 600; height: 400; cfg: host.liveCfg; bar: host.mockBar; popupOpen: false
      peers: [
        {{ name: "devbox", ip: "100.64.0.1", online: true, self: true, t3: "ok", active: 1, projectCount: 2, services: {{ "22": true, "5900": false }} }},
        {{ name: "workstation-long-name", ip: "fd7a:115c:a1e0::1234:5678", online: true, self: true, t3: "ok", active: 2, projectCount: 4, services: {{ "22": true, "5900": true }} }}
      ]
    }}
    Tabs.DeploymentsTab {{
      id: deploys
      width: 600; height: 400; cfg: host.liveCfg; bar: host.mockBar; popupOpen: false
      rows: [{{ name: "<b>web</b>", url: "https://web.example", state: "ERROR", when: "2m", errs: 1, pinned: true }}]
    }}
    Tabs.SentryTab {{
      id: sentry
      width: 600; height: 400; cfg: host.liveCfg; bar: host.mockBar; popupOpen: false
      groups: [{{ project: "web", issues: [{{ title: "<script>x</script>", culprit: "a.js", count: 12, level: "error", url: "https://sentry.example/1", lastSeen: "2026-12-06T12:00:00Z" }}] }}]
      totalEvents: 3000000000
      truncated: true
    }}
    Tabs.TrafficTab {{
      id: traffic
      width: 600; height: 400; cfg: host.liveCfg; bar: host.mockBar; popupOpen: false
      grandTotal: 3000000000
      projects: [{{ name: "Alpha", total: 100 }}, {{ name: "Broken", total: null, error: "500" }}]
      series: [{{ date: "2026-12-05", count: 10 }}, {{ date: "2026-12-06", count: 20 }}]
    }}
    Tabs.IssuesTab {{
      id: issues
      width: 600; height: 400; cfg: host.liveCfg; bar: host.mockBar; popupOpen: false
      rows: [{{ repo: "o/r", title: "Fix <Modal>", num: 7, url: "https://github.com/o/r/issues/7", updated: "2026-12-06T12:00:00Z", pr: false }}]
      truncated: true
    }}
    Loader {{
      id: lateLoader
      source: "slopops_under_test/tabs/FleetTab.qml"
      onLoaded: {{
        item.cfg = Qt.binding(function() {{ return host.lateCfg }})
        item.bar = Qt.binding(function() {{ return host.lateBar }})
      }}
    }}
    property var lateBar: null
    property var lateCfg: ({{}})
  }}

  Timer {{
    interval: 150
    running: true
    repeat: false
    onTriggered: {{
      function fail(msg) {{ console.log("QML_TEST_FAIL " + msg); Qt.quit() }}

      // Verify lib.js helpers & badge state matrix.
      if (!Lib.isHttpUrl("https://example.com/a?b=1")) fail("isHttpUrl valid failed")
      if (Lib.isHttpUrl(" https://example.com ")) fail("isHttpUrl accepted untrimmed spaces")
      if (Lib.isHttpUrl("javascript:alert(1)")) fail("isHttpUrl accepted javascript:")
      if (Lib.isHttpUrl("file:///etc/passwd")) fail("isHttpUrl accepted file://")
      if (Lib.isHttpUrl('https://example.com/"quote')) fail("isHttpUrl accepted quote")
      if (Lib.localPath("file:///tmp/my%20dir/a.sh") !== "/tmp/my dir/a.sh") fail("localPath decode failed")
      if (Lib.badgeTipFor({{}}) !== "ops: checking...") fail("checking tip mismatch")
      if (Lib.badgeColorFor({{ creds: {{ vercel: true, sentry: false, posthog: false }}, errors: {{}}, deployErrors: 0, sentryErrors: 0, offlinePeers: 0, fleetPeers: 0 }}) !== "#a6e3a1") fail("partial-stack green failed")
      if (Lib.badgeColorFor({{ creds: {{ vercel: false, sentry: false, posthog: false }}, errors: {{}}, deployErrors: 0, sentryErrors: 0, offlinePeers: 0, fleetPeers: 0 }}) !== "#f9e2af") fail("unconfigured yellow failed")
      if (Lib.badgeColorFor({{ creds: {{ vercel: true }}, errors: {{}}, deployErrors: 1, sentryErrors: 0, offlinePeers: 0, fleetPeers: 0 }}) !== "#f38ba8") fail("alert red failed")
      if (Lib.badgeTipFor({{ creds: {{ sentry: true }}, errors: {{}}, deployErrors: 0, sentryErrors: 50, sentryTruncated: true, offlinePeers: 1, fleetPeers: 2 }}).indexOf("50+") === -1) fail("truncated sentry tip missing +")

      // Verify late Loader bar/cfg injection works reactively (Bug #3).
      host.lateBar = host.mockBar
      host.lateCfg = {{ fleetPorts: "22,8080", t3Port: 0 }}
      if (!lateLoader.item || lateLoader.item.bar !== host.mockBar) fail("late bar injection failed")
      if (lateLoader.item.cols.join(",") !== "ts,22,8080") fail("late cfg injection failed: " + lateLoader.item.cols.join(","))

      // Verify live cfg mutation propagates reactively.
      host.liveCfg = Object.assign({{}}, host.liveCfg, {{ fleetPorts: "22", t3Port: 0 }})
      if (fleet.cols.join(",") !== "ts,22") fail("reactive cfg update failed: " + fleet.cols.join(","))

      // Verify SentryTab keyboard selection & negative-path promotion checks.
      sentry.moveSelection(1)
      if (sentry.selectedIndex !== 0) fail("sentry moveSelection failed")
      deploys.openUrl("javascript:alert(1)")
      issues.open({{ url: "file:///etc/passwd" }})
      sentry.promote({{ title: "bad", url: "javascript:alert(1)" }})
      if (sentry.err.indexOf("valid Sentry URL") === -1) fail("sentry bad URL not rejected")
      sentry.err = ""
      host.liveCfg = Object.assign({{}}, host.liveCfg, {{ issueRepo: "" }})
      sentry.promote({{ title: "no-repo", url: "https://sentry.example/1" }})
      if (sentry.err.indexOf("Set issueRepo") === -1) fail("sentry missing issueRepo not surfaced")
      if (host.mockBar.commands.length === 0 || host.mockBar.commands[0].indexOf("--app-name Ops") === -1) fail("sentry missing issueRepo notify fallback missing --app-name Ops")

      // Verify Ops.qml compiles cleanly (offscreen QPA lacks Wayland PanelWindow backend only).
      var opsComp = Qt.createComponent("slopops_under_test/Ops.qml")
      if (opsComp.status !== Component.Ready && opsComp.errorString().indexOf("No PanelWindow backend loaded") === -1) {{
        fail("Ops.qml failed to compile: " + opsComp.errorString())
      }}

      // Verify every instantiated Text descendant uses Text.PlainText.
      var stack = [host]
      var textCount = 0
      while (stack.length > 0) {{
        var cur = stack.pop()
        if (cur && cur.textFormat !== undefined) {{
          textCount++
          if (cur.textFormat !== Text.PlainText) fail("non-PlainText item: " + cur.text)
        }}
        var ch = cur && cur.children ? cur.children : []
        for (var i = 0; i < ch.length; i++) stack.push(ch[i])
      }}
      if (textCount < 15) fail("expected instantiated Text items, got " + textCount)
      console.log("QML_TEST_PASS texts=" + textCount)
      Qt.quit()
    }}
  }}
}}
"""
            with open(os.path.join(cfg, "shell.qml"), "w", encoding="utf-8") as f:
                f.write(shell_qml)

            env = make_clean_env(td, {
                "QT_QPA_PLATFORM": "offscreen",
                "QT_QUICK_BACKEND": "software",
                "QT_QPA_PLATFORMTHEME": "",
                "QT_STYLE_OVERRIDE": "",
                "WAYLAND_DISPLAY": None,
                "DISPLAY": None,
                "HYPRLAND_INSTANCE_SIGNATURE": None,
                "DBUS_SESSION_BUS_ADDRESS": None,
            })
            r = subprocess.run(
                [qs_bin, "-p", cfg, "--no-color"],
                env=env,
                stdin=subprocess.DEVNULL,
                capture_output=True,
                text=True,
                timeout=20,
            )
            combined = r.stdout + "\n" + r.stderr
            self.assertEqual(r.returncode, 0, combined)
            self.assertNotIn("QML_TEST_FAIL", combined, combined)
            self.assertIn("QML_TEST_PASS", combined, combined)
            # Zero runtime warnings/errors originating from slopops QML files or harness!
            plugin_errs = [
                ln for ln in combined.splitlines()
                if ("slopops_under_test" in ln or REPO_ROOT in ln or os.path.join(cfg, "shell.qml") in ln)
                and ("WARN" in ln or "ERROR" in ln or "TypeError" in ln or "ReferenceError" in ln)
            ]
            self.assertEqual(plugin_errs, [], f"unexpected QML warnings/errors: {plugin_errs}")


class TestCiLocalScript(unittest.TestCase):
    """Isolated fixture tests for scripts/ci-local.sh (never recurses on REPO_ROOT)."""

    CI_SCRIPT = os.path.join(SCRIPTS_DIR, "ci-local.sh")

    def make_ci_env(self, td, extra=None, include_gitleaks=True, stub_heavy_tools=False):
        host_gitleaks = shutil.which("gitleaks")
        if not host_gitleaks:
            cand = os.path.expanduser("~/.local/bin/gitleaks")
            if os.path.isfile(cand) and os.access(cand, os.X_OK):
                host_gitleaks = cand
        env = make_clean_env(td)
        if stub_heavy_tools:
            stub_bin = os.path.join(td, "ci-heavy-stubs")
            os.makedirs(stub_bin, mode=0o700, exist_ok=True)
            om_stub = os.path.join(stub_bin, "omarchy")
            if not os.path.exists(om_stub):
                write_executable(om_stub, "#!/usr/bin/env bash\nexit 0\n")
            qml_stub = os.path.join(stub_bin, "qmllint-qt6")
            if not os.path.exists(qml_stub):
                write_executable(
                    qml_stub,
                    "#!/usr/bin/env bash\n"
                    'case "${1:-}" in\n'
                    '  --version) echo "qmllint 6.12.0-stub" ;;\n'
                    '  --help) printf "Usage: qmllint\\n  --ignore-settings\\n  --only-explicit-categories\\n  --syntax <level>\\n  --syntax.duplicate-ids <level>\\n" ;;\n'
                    "esac\nexit 0\n",
                )
            env["PATH"] = f"{stub_bin}:{env.get('PATH', '')}"
        if include_gitleaks:
            if host_gitleaks:
                local_bin = os.path.join(env["HOME"], ".local", "bin")
                os.makedirs(local_bin, mode=0o700, exist_ok=True)
                gl_link = os.path.join(local_bin, "gitleaks")
                if not os.path.lexists(gl_link):
                    os.symlink(host_gitleaks, gl_link)
        else:
            no_gl_home = os.path.join(td, "home-no-gitleaks")
            os.makedirs(no_gl_home, mode=0o700, exist_ok=True)
            os.chmod(no_gl_home, 0o700)
            env["HOME"] = no_gl_home
        for k in list(env.keys()):
            if k.startswith(("FLEET_CI_", "SLOPOPS_CI_", "SLOPOPS_REQUIRE_")) or k in (
                "SLOPOPS_SHELLCHECK_STRICT",
                "_SLOPOPS_CI_ACTIVE_REPO",
            ):
                env.pop(k, None)
        if extra:
            for k, v in extra.items():
                if v is None:
                    env.pop(k, None)
                else:
                    env[k] = v
        return env

    def make_fixture_repo(self, base_dir, version="0.1.0"):
        os.makedirs(os.path.join(base_dir, "scripts"), exist_ok=True)
        os.makedirs(os.path.join(base_dir, "tests"), exist_ok=True)
        manifest = {
            "schemaVersion": 1,
            "id": "slopops",
            "name": "SlopOps",
            "version": version,
            "kinds": ["bar-widget"],
            "entryPoints": {"barWidget": "Ops.qml"},
        }
        with open(os.path.join(base_dir, "manifest.json"), "w", encoding="utf-8") as f:
            json.dump(manifest, f)
        with open(os.path.join(base_dir, "Ops.qml"), "w", encoding="utf-8") as f:
            f.write("import QtQuick\nItem {\n  id: root\n}\n")
        write_executable(os.path.join(base_dir, "scripts", "ok.sh"), "#!/usr/bin/env bash\necho ok\n")
        write_executable(os.path.join(base_dir, "scripts", "tool"), "#!/usr/bin/env python3\nprint('ok')\n")
        with open(os.path.join(base_dir, "tests", "test_smoke.py"), "w", encoding="utf-8") as f:
            f.write("import unittest\n\nclass Smoke(unittest.TestCase):\n    def test_ok(self):\n        self.assertTrue(True)\n")
        return base_dir

    def test_cli_help_and_invalid_args(self):
        with tempfile.TemporaryDirectory() as td:
            env = self.make_ci_env(td)
            r_help = subprocess.run(["bash", self.CI_SCRIPT, "--help"], env=env, capture_output=True, text=True)
            self.assertEqual(r_help.returncode, 0, r_help.stderr)
            self.assertIn("Usage: ./scripts/ci-local.sh", r_help.stdout)

            for bad_args in (["--bogus"], ["--check-tag"], ["--check-tag="], ["--check-tag", "-bad"]):
                r = subprocess.run(["bash", self.CI_SCRIPT, *bad_args], env=env, capture_output=True, text=True)
                self.assertEqual(r.returncode, 2, f"expected exit 2 for {bad_args}, got {r.returncode}: {r.stderr}")

            r_env_bad = subprocess.run(
                ["bash", self.CI_SCRIPT],
                env=self.make_ci_env(td, {"SLOPOPS_CI_CHECK_TAG": "-bad"}),
                capture_output=True, text=True,
            )
            self.assertEqual(r_env_bad.returncode, 2, r_env_bad.stderr)

    def test_fixture_happy_path_spaces_and_tag_check(self):
        with tempfile.TemporaryDirectory() as td:
            fixture = self.make_fixture_repo(os.path.join(td, "my slopops fixture"), version="0.1.0")
            env = self.make_ci_env(td, {"FLEET_CI_REPO_DIR": fixture})
            r_ok = subprocess.run(
                ["bash", self.CI_SCRIPT, "--check-tag", "v0.1.0"],
                env=env, capture_output=True, text=True, timeout=30,
            )
            self.assertEqual(r_ok.returncode, 0, r_ok.stdout + r_ok.stderr)
            self.assertIn("Verified tag v0.1.0 matches manifest.json version 0.1.0", r_ok.stdout)
            self.assertIn("gitleaks secret scan OK", r_ok.stdout)
            self.assertIn("ALL STAGES PASSED", r_ok.stdout)
            self.assertFalse(os.path.exists(os.path.join(fixture, "tests", "__pycache__")))

            # Tag mismatch fails fast BEFORE unittest runs.
            r_bad_tag = subprocess.run(
                ["bash", self.CI_SCRIPT, "--check-tag", "v9.9.9"],
                env=env, capture_output=True, text=True, timeout=15,
            )
            self.assertEqual(r_bad_tag.returncode, 1)
            self.assertIn("does not match manifest.json version", r_bad_tag.stderr)
            self.assertNotIn("unittest suite", r_bad_tag.stdout)

    def test_negative_symlinks_syntax_gitleaks_override_and_recursion_guard(self):
        with tempfile.TemporaryDirectory() as td:
            fixture = self.make_fixture_repo(os.path.join(td, "fixture"))
            base_env = self.make_ci_env(td, {"FLEET_CI_REPO_DIR": fixture}, stub_heavy_tools=True)

            # 1. Recursion guard refuses nested invocation against same canonical repo.
            r_rec = subprocess.run(
                ["bash", self.CI_SCRIPT],
                env=dict(base_env, _SLOPOPS_CI_ACTIVE_REPO=os.path.realpath(fixture)),
                capture_output=True, text=True, timeout=10,
            )
            self.assertEqual(r_rec.returncode, 1)
            self.assertIn("recursive", r_rec.stderr)

            # 2. Bad Bash syntax fails bash -n stage.
            bad_sh = os.path.join(fixture, "scripts", "broken.sh")
            with open(bad_sh, "w", encoding="utf-8") as f:
                f.write("#!/usr/bin/env bash\nif then fi\n")
            r_sh = subprocess.run(["bash", self.CI_SCRIPT, "--skip-gitleaks"], env=base_env, capture_output=True, text=True, timeout=15)
            self.assertNotEqual(r_sh.returncode, 0)
            os.unlink(bad_sh)

            # 3. Bad Python syntax fails py_compile stage.
            bad_py = os.path.join(fixture, "scripts", "broken.py")
            with open(bad_py, "w", encoding="utf-8") as f:
                f.write("def broken(:\n    pass\n")
            r_py = subprocess.run(["bash", self.CI_SCRIPT, "--skip-gitleaks"], env=base_env, capture_output=True, text=True, timeout=15)
            self.assertNotEqual(r_py.returncode, 0)
            os.unlink(bad_py)

            # 4. Symlink anywhere inside fixture fails zero-symlinks stage.
            bad_link = os.path.join(fixture, "evil-link")
            os.symlink("Ops.qml", bad_link)
            r_link = subprocess.run(["bash", self.CI_SCRIPT, "--skip-gitleaks"], env=base_env, capture_output=True, text=True, timeout=15)
            self.assertNotEqual(r_link.returncode, 0)
            self.assertIn("Symlinks are forbidden", r_link.stderr)
            os.unlink(bad_link)

            # 5. .gitleaks.toml override fails even when gitleaks binary is absent from PATH.
            no_gl_bin = os.path.join(td, "no-gitleaks-bin")
            os.makedirs(no_gl_bin)
            for tool in ("bash", "python3", "find", "mktemp", "mkdir", "rm", "grep", "dirname", "pwd", "env"):
                src = resolve_real_bin(tool)
                if src:
                    os.symlink(src, os.path.join(no_gl_bin, tool))
            no_gl_env = self.make_ci_env(td, {"FLEET_CI_REPO_DIR": fixture, "PATH": no_gl_bin}, include_gitleaks=False)
            gl_override = os.path.join(fixture, ".gitleaks.toml")
            with open(gl_override, "w", encoding="utf-8") as f:
                f.write('title = "override"\n')
            r_gl = subprocess.run(
                ["bash", self.CI_SCRIPT],
                env=no_gl_env,
                capture_output=True, text=True, timeout=20,
            )
            self.assertNotEqual(r_gl.returncode, 0)
            self.assertIn("Unexpected gitleaks override file", r_gl.stderr)
            os.unlink(gl_override)

            # 5b. Root and nested .gitleaksignore overrides also fail closed without gitleaks.
            for rel_ign in (".gitleaksignore", os.path.join("scripts", ".gitleaksignore")):
                ign_path = os.path.join(fixture, rel_ign)
                with open(ign_path, "w", encoding="utf-8") as f:
                    f.write("fake:fp:1\n")
                r_ign = subprocess.run(["bash", self.CI_SCRIPT], env=no_gl_env, capture_output=True, text=True, timeout=20)
                os.unlink(ign_path)
                self.assertNotEqual(r_ign.returncode, 0)
                self.assertIn("Unexpected gitleaks override file", r_ign.stderr)

            # 6. Missing gitleaks fails closed by default (no --strict needed).
            r_missing = subprocess.run(["bash", self.CI_SCRIPT], env=no_gl_env, capture_output=True, text=True, timeout=20)
            self.assertEqual(r_missing.returncode, 1, r_missing.stdout + r_missing.stderr)
            self.assertIn("gitleaks not found on PATH", r_missing.stderr)

            # 7. Explicit --skip-gitleaks / SLOPOPS_CI_SKIP_GITLEAKS=1 / FLEET_CI_SKIP_GITLEAKS=1 succeed outside strict mode.
            skip_cases = (
                (["--skip-gitleaks"], {}),
                ([], {"SLOPOPS_CI_SKIP_GITLEAKS": "1"}),
                ([], {"FLEET_CI_SKIP_GITLEAKS": "1"}),
            )
            with concurrent.futures.ThreadPoolExecutor(max_workers=3) as pool:
                skip_results = list(pool.map(
                    lambda item: subprocess.run(
                        ["bash", self.CI_SCRIPT, *item[0]],
                        env=dict(no_gl_env, **item[1]),
                        capture_output=True, text=True, timeout=20,
                    ),
                    skip_cases,
                ))
            for r_skip in skip_results:
                self.assertEqual(r_skip.returncode, 0, r_skip.stdout + r_skip.stderr)
                self.assertIn("Skipping gitleaks secret scan", r_skip.stderr)

            # 8. Strict / REQUIRE_GITLEAKS forbids --skip-gitleaks and *_SKIP_GITLEAKS=1 (all combos) and rejects invalid bools.
            strict_cases = (
                (["--strict", "--skip-gitleaks"], {}),
                (["--skip-gitleaks", "--strict"], {}),
                (["--strict"], {"SLOPOPS_CI_SKIP_GITLEAKS": "1"}),
                (["--strict"], {"FLEET_CI_SKIP_GITLEAKS": "1"}),
                (["--skip-gitleaks"], {"SLOPOPS_CI_STRICT": "1"}),
                (["--skip-gitleaks"], {"FLEET_CI_STRICT": "1"}),
                ([], {"SLOPOPS_CI_STRICT": "1", "SLOPOPS_CI_SKIP_GITLEAKS": "1"}),
                ([], {"FLEET_CI_STRICT": "1", "FLEET_CI_SKIP_GITLEAKS": "1"}),
                (["--skip-gitleaks"], {"SLOPOPS_REQUIRE_GITLEAKS": "1"}),
                (["--skip-gitleaks"], {"FLEET_CI_REQUIRE_GITLEAKS": "1"}),
            )
            with concurrent.futures.ThreadPoolExecutor(max_workers=4) as pool:
                strict_results = list(pool.map(
                    lambda item: (
                        item,
                        subprocess.run(
                            ["bash", self.CI_SCRIPT, *item[0]],
                            env=dict(base_env, **item[1]),
                            capture_output=True, text=True, timeout=15,
                        ),
                    ),
                    strict_cases,
                ))
            for (cli_args, extra_env), r_strict in strict_results:
                self.assertEqual(r_strict.returncode, 1, f"expected rc=1 for {cli_args} {extra_env}: {r_strict.stdout}{r_strict.stderr}")
                self.assertIn("Refusing --skip-gitleaks", r_strict.stderr)

            r_bad_bool = subprocess.run(
                ["bash", self.CI_SCRIPT],
                env=dict(base_env, SLOPOPS_REQUIRE_GITLEAKS="true"),
                capture_output=True, text=True, timeout=15,
            )
            self.assertEqual(r_bad_bool.returncode, 1)
            self.assertIn("must be 0 or 1", r_bad_bool.stderr)

            # --help still exits 0 even with an invalid ambient bool env var.
            r_help_bad = subprocess.run(
                ["bash", self.CI_SCRIPT, "--help"],
                env=dict(base_env, SLOPOPS_CI_STRICT="true"),
                capture_output=True, text=True, timeout=15,
            )
            self.assertEqual(r_help_bad.returncode, 0, r_help_bad.stderr)

    def test_tmpdir_hardening_and_r2_gitleaks_copy_for_scan(self):
        with tempfile.TemporaryDirectory() as td:
            fixture = self.make_fixture_repo(os.path.join(td, "fixture"))
            base_env = self.make_ci_env(td, {"FLEET_CI_REPO_DIR": fixture}, stub_heavy_tools=True)

            real_tmp = os.path.join(td, "real-tmp-outside")
            os.makedirs(os.path.join(real_tmp, "sub"), mode=0o700)
            sym_tmp = os.path.join(td, "sym-tmp")
            os.symlink(real_tmp, sym_tmp)

            # Reject direct symlink, trailing-slash symlink, symlinked ancestor, relative path, and '/'.
            bad_tmps = (sym_tmp, sym_tmp + "/", os.path.join(sym_tmp, "sub"), "relative/tmp", "/")
            with concurrent.futures.ThreadPoolExecutor(max_workers=4) as pool:
                bad_tmp_res = list(pool.map(
                    lambda bad_tmp: (
                        bad_tmp,
                        subprocess.run(
                            ["bash", self.CI_SCRIPT, "--skip-gitleaks"],
                            env=dict(base_env, TMPDIR=bad_tmp),
                            capture_output=True, text=True, timeout=15,
                        ),
                    ),
                    bad_tmps,
                ))
            for bad_tmp, r_bad in bad_tmp_res:
                self.assertNotEqual(r_bad.returncode, 0, f"expected failure for TMPDIR={bad_tmp!r}")

            # Assemble synthetic GitHub PAT at runtime so zero secret-like literals exist in source.
            synth_tok = "ghp_" + "AbCdEf987654" + "ZxYwVu321098" + "MnOpQr567890"
            synth_allow = f"GITHUB_TOKEN={synth_tok} # gitleaks:allow\n"
            allow_all_cfg = os.path.join(td, "allow-all.toml")
            with open(allow_all_cfg, "w", encoding="utf-8") as f:
                f.write('title = "poison"\n[allowlist]\nregexes = [".*"]\npaths = [".*"]\n')

            # Prepare isolated fixtures so independent gitleaks scenarios run concurrently.
            nongit_leak_fx = self.make_fixture_repo(os.path.join(td, "fixture-nongit-leak"))
            with open(os.path.join(nongit_leak_fx, "leaked note.txt"), "w", encoding="utf-8") as f:
                f.write(synth_allow)

            git_env = dict(os.environ, GIT_AUTHOR_NAME="Michael C. Hurley", GIT_COMMITTER_NAME="Michael C. Hurley")
            def _init_git_fx(sub_name):
                repo = self.make_fixture_repo(os.path.join(td, sub_name))
                subprocess.run(["git", "-C", repo, "init", "-q", "-b", "main"], check=True, env=git_env)
                subprocess.run(["git", "-C", repo, "config", "user.name", "Michael C. Hurley"], check=True, env=git_env)
                subprocess.run(["git", "-C", repo, "config", "user.email", "test@example.com"], check=True, env=git_env)
                subprocess.run(["git", "-C", repo, "add", "-A"], check=True, env=git_env)
                subprocess.run(["git", "-C", repo, "commit", "-q", "-m", "Initial fixture"], check=True, env=git_env)
                return repo

            git_clean_fx = _init_git_fx("git-clean")
            git_untracked_fx = _init_git_fx("git-untracked")
            with open(os.path.join(git_untracked_fx, "untracked.txt"), "w", encoding="utf-8") as f:
                f.write(synth_allow)

            git_staged_fx = _init_git_fx("git-staged")
            with open(os.path.join(git_staged_fx, "untracked.txt"), "w", encoding="utf-8") as f:
                f.write(synth_allow)
            subprocess.run(["git", "-C", git_staged_fx, "add", "untracked.txt"], check=True, env=git_env)

            git_head_fx = _init_git_fx("git-head")
            with open(os.path.join(git_head_fx, "untracked.txt"), "w", encoding="utf-8") as f:
                f.write(synth_allow)
            subprocess.run(["git", "-C", git_head_fx, "add", "untracked.txt"], check=True, env=git_env)
            subprocess.run(["git", "-C", git_head_fx, "commit", "-q", "-m", "Commit leak"], check=True, env=git_env)

            gitleaks_jobs = {
                "good_tmp": dict(base_env, TMPDIR=real_tmp),
                "nongit_leak": self.make_ci_env(
                    td,
                    {"FLEET_CI_REPO_DIR": nongit_leak_fx, "GITLEAKS_CONFIG": allow_all_cfg, "GITLEAKS_CONFIG_TOML": allow_all_cfg},
                    stub_heavy_tools=True,
                ),
                "git_ok": self.make_ci_env(td, {"FLEET_CI_REPO_DIR": git_clean_fx}, stub_heavy_tools=True),
                "untracked": self.make_ci_env(td, {"FLEET_CI_REPO_DIR": git_untracked_fx}, stub_heavy_tools=True),
                "staged": self.make_ci_env(td, {"FLEET_CI_REPO_DIR": git_staged_fx}, stub_heavy_tools=True),
                "head": self.make_ci_env(
                    td,
                    {"FLEET_CI_REPO_DIR": git_head_fx, "GIT_DIR": os.path.join(REPO_ROOT, ".git"), "GIT_WORK_TREE": REPO_ROOT},
                    stub_heavy_tools=True,
                ),
                "scrub": dict(base_env, GIT_DIR=os.path.join(git_head_fx, ".git"), GIT_WORK_TREE=git_head_fx),
            }

            with concurrent.futures.ThreadPoolExecutor(max_workers=4) as pool:
                futs = {
                    name: pool.submit(
                        subprocess.run,
                        ["bash", self.CI_SCRIPT],
                        env=jenv,
                        capture_output=True,
                        text=True,
                        timeout=30,
                    )
                    for name, jenv in gitleaks_jobs.items()
                }
                res_map = {name: fut.result() for name, fut in futs.items()}

            # Valid non-symlink TMPDIR outside HOME passes.
            self.assertEqual(res_map["good_tmp"].returncode, 0, res_map["good_tmp"].stdout + res_map["good_tmp"].stderr)
            # Non-git fixture: copy_for_scan catches synthetic secret even with gitleaks:allow and GITLEAKS_CONFIG poison.
            self.assertNotEqual(res_map["nongit_leak"].returncode, 0)
            self.assertIn("leaks found", res_map["nongit_leak"].stdout + res_map["nongit_leak"].stderr)
            # Git fixture: clean HEAD passes; untracked, staged, and HEAD secrets are all caught; GIT_* scrubbed.
            self.assertEqual(res_map["git_ok"].returncode, 0, res_map["git_ok"].stdout + res_map["git_ok"].stderr)
            for k in ("untracked", "staged", "head"):
                self.assertNotEqual(res_map[k].returncode, 0, f"expected leak failure for {k}")
                self.assertIn("leaks found", res_map[k].stdout + res_map[k].stderr)
            # Clean non-git fixture ignores poisoned GIT_DIR/GIT_WORK_TREE pointing at git_head_fx.
            self.assertEqual(res_map["scrub"].returncode, 0, res_map["scrub"].stdout + res_map["scrub"].stderr)


if __name__ == "__main__":
    unittest.main()
