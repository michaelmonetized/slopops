#!/usr/bin/env python3
"""Stdlib-only test suite for slopops scripts, installer, config parity, and QML."""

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
import subprocess
import sys
import tempfile
import threading
import time
import unittest
import urllib.parse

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
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)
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

        # Scheme downgrade https -> http blocked directly via SafeRedirectHandler.
        handler = _http.SafeRedirectHandler()
        req = urllib.request.Request("https://example.com/a", headers={"Authorization": "Bearer dummy-tok"})
        with self.assertRaises(urllib.error.HTTPError) as ctx1:
            handler.redirect_request(req, None, 302, "Found", {}, "http://example.com/b")
        ctx1.exception.close()
        # Non-http redirect blocked.
        with self.assertRaises(urllib.error.HTTPError) as ctx2:
            handler.redirect_request(req, None, 302, "Found", {}, "file:///etc/passwd")
        ctx2.exception.close()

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
                src = shutil.which(tool)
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
                src = shutil.which(tool)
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
            self.assertTrue(t3m.valid_ssh_target("devbox.tail.ts.net"))
            self.assertTrue(t3m.valid_ssh_target("100.64.0.9"))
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

                # Test PROBE_JS directly if node is installed (including [::1] and non-loopback refusal).
                if shutil.which("node"):
                    r_js = subprocess.run(
                        ["node", "-", "0"],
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
                for mode, expected_t3 in (("97", "ok"), ("98", "down"), ("255", "ok"), ("badjson", "down")):
                    d_m = json.loads(subprocess.run(
                        ["python3", "-B", f"{SCRIPTS_DIR}/t3envs", "list", "--json"],
                        env=dict(env, STUB_SSH_MODE=mode),
                        capture_output=True, text=True,
                    ).stdout)
                    peer_m = {e["ip"]: e for e in d_m["envs"]}["100.64.0.9"]
                    self.assertEqual(peer_m["t3"], expected_t3, f"mode={mode}: {peer_m}")

                # BackendState != Running -> error + print_table exits 1.
                r_stop = subprocess.run(["python3", "-B", f"{SCRIPTS_DIR}/t3envs", "list"], env=dict(env, STUB_TS_STATE="Stopped"), capture_output=True, text=True)
                self.assertEqual(r_stop.returncode, 1)
                self.assertIn("Stopped", r_stop.stderr)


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
            for bad in ("/", "/.", env["HOME"], f"{env['HOME']}/.", f"{env['HOME']}//.config", "relative/path", f"{td}/../escape"):
                bad_env = dict(env, SLOPOPS_PLUGIN_DIR=bad)
                self.assertNotEqual(subprocess.run(["bash", f"{REPO_ROOT}/install.sh", "--no-enable"], env=bad_env, capture_output=True).returncode, 0)
                self.assertNotEqual(subprocess.run(["bash", f"{REPO_ROOT}/uninstall.sh", "--force"], env=bad_env, capture_output=True).returncode, 0)

            # 1. Fresh install
            r1 = subprocess.run(["bash", f"{REPO_ROOT}/install.sh", "--no-enable"], env=env, capture_output=True, text=True)
            self.assertEqual(r1.returncode, 0, r1.stdout + r1.stderr)
            self.assertTrue(os.path.isfile(os.path.join(target, "Ops.qml")))
            self.assertFalse(os.path.exists(os.path.join(target, "tests")))
            self.assertFalse(os.path.exists(os.path.join(target, "drafts")))
            self.assertFalse(os.path.exists(os.path.join(target, ".git")))
            self.assertFalse(os.path.exists(os.path.join(target, "scripts", "__pycache__")))
            for exe in ("fleet.sh", "issues.sh", "posthog.sh", "promote.sh", "sentry.sh", "status.sh", "vercel.sh", "t3envs"):
                self.assertTrue(os.access(os.path.join(target, "scripts", exe), os.X_OK), f"missing +x on {exe}")
            self.assertTrue(os.path.isfile(os.path.join(target, "scripts", "_env.sh")))
            self.assertTrue(os.path.isfile(os.path.join(target, "scripts", "_http.py")))
            # Zero symlinks anywhere inside installed target.
            for root_d, dirs, files in os.walk(target):
                for n in dirs + files:
                    self.assertFalse(os.path.islink(os.path.join(root_d, n)))

            # Validate installed target with real omarchy plugin validate if present.
            if shutil.which("omarchy"):
                rv = subprocess.run(["omarchy", "plugin", "validate", target], capture_output=True, text=True)
                self.assertEqual(rv.returncode, 0, rv.stdout + rv.stderr)

            # Installed script executes cleanly from path with spaces.
            rs = subprocess.run(["bash", os.path.join(target, "scripts", "status.sh"), "--help"], env=env, capture_output=True, text=True)
            self.assertEqual(rs.returncode, 0)

            # XDG secrets scaffolded with 0700 dir / 0600 file.
            xdg_dir = os.path.join(env["XDG_CONFIG_HOME"], "slopops")
            xdg_sec = os.path.join(xdg_dir, "secrets.env")
            self.assertEqual(stat.S_IMODE(os.lstat(xdg_dir).st_mode), 0o700)
            self.assertEqual(stat.S_IMODE(os.lstat(xdg_sec).st_mode), 0o600)
            with open(xdg_sec, "a", encoding="utf-8") as f:
                f.write("\nVERCEL_TOKEN=keep-me\n")

            # 2. Idempotent re-install preserves XDG secrets and legacy plugin secrets.
            r2 = subprocess.run(["bash", f"{REPO_ROOT}/install.sh", "--no-enable"], env=env, capture_output=True, text=True)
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
            r_same = subprocess.run(["bash", f"{REPO_ROOT}/install.sh", "--no-enable"], env=dict(env, SLOPOPS_PLUGIN_DIR=REPO_ROOT), capture_output=True, text=True)
            self.assertEqual(r_same.returncode, 0, r_same.stdout + r_same.stderr)
            self.assertIn("skipping file copy", r_same.stdout)

            # Unrecognized directory refused without --force.
            os.makedirs(target, exist_ok=True)
            with open(os.path.join(target, "other.txt"), "w", encoding="utf-8") as f:
                f.write("not slopops\n")
            self.assertNotEqual(subprocess.run(["bash", f"{REPO_ROOT}/install.sh", "--no-enable"], env=env, capture_output=True).returncode, 0)
            self.assertNotEqual(subprocess.run(["bash", f"{REPO_ROOT}/uninstall.sh"], env=env, capture_output=True).returncode, 0)
            shutil.rmtree(target)

            # Foreign .git directory refused without --force.
            os.makedirs(os.path.join(target, ".git"), exist_ok=True)
            with open(os.path.join(target, "Ops.qml"), "w", encoding="utf-8") as f:
                f.write("// git checkout\n")
            self.assertNotEqual(subprocess.run(["bash", f"{REPO_ROOT}/install.sh", "--no-enable"], env=env, capture_output=True).returncode, 0)
            self.assertNotEqual(subprocess.run(["bash", f"{REPO_ROOT}/uninstall.sh"], env=env, capture_output=True).returncode, 0)
            self.assertEqual(subprocess.run(["bash", f"{REPO_ROOT}/uninstall.sh", "--force"], env=env, capture_output=True).returncode, 0)

            # 8. Legacy-only install: upgrade preserves legacy secrets, symlinked secrets refused, uninstall migrates to absent XDG!
            xdg_fresh = os.path.join(td, "xdg-legacy")
            env_leg = dict(env, XDG_CONFIG_HOME=xdg_fresh)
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


class TestParityAndQmlSafety(unittest.TestCase):
    def test_zero_symlinks_in_repo(self):
        links = []
        for root, dirs, files in os.walk(REPO_ROOT):
            if ".git" in dirs:
                dirs.remove(".git")
            for name in dirs + files:
                full = os.path.join(root, name)
                if os.path.islink(full):
                    links.append(full)
        self.assertEqual(links, [], f"symlinks forbidden in Omarchy plugin repos: {links}")

    def test_manifest_qml_readme_config_parity(self):
        with open(os.path.join(REPO_ROOT, "manifest.json"), "r", encoding="utf-8") as f:
            manifest = json.load(f)
        with open(os.path.join(REPO_ROOT, "Ops.qml"), "r", encoding="utf-8") as f:
            ops_qml = f.read()
        with open(os.path.join(REPO_ROOT, "README.md"), "r", encoding="utf-8") as f:
            readme = f.read()
        with open(os.path.join(REPO_ROOT, "secrets.env.example"), "r", encoding="utf-8") as f:
            sec_example = f.read()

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

        # Validate every `omarchy bar set slopops <key> <val> [--json]` command in README.
        bar_set_cmds = re.findall(r"omarchy bar set slopops\s+([^\n`]+)", readme)
        concrete_cmds = [c for c in bar_set_cmds if not c.lstrip().startswith(("<", "."))]
        self.assertGreaterEqual(len(concrete_cmds), len(schema_keys))
        for raw_cmd in concrete_cmds:
            tokens = shlex.split(raw_cmd)
            key, val = tokens[0], tokens[1]
            self.assertIn(key, schema_keys, f"README references unknown key: {key}")
            if "--json" in tokens:
                parsed = json.loads(val)
                if schema_keys[key] == "integer":
                    self.assertIsInstance(parsed, int)
            else:
                self.assertEqual(schema_keys[key], "string", f"non-string key {key} should use --json")

        # secrets.env.example must contain zero real/non-empty active tokens.
        for line in sec_example.splitlines():
            s = line.strip()
            if not s or s.startswith("#"):
                continue
            self.assertTrue(s.endswith("="), f"secrets.env.example must not have non-empty value: {s}")

        # Every allowlisted env var in _env.sh is documented in README.
        for var in ("VERCEL_TOKEN", "VERCEL_TEAM_ID", "VERCEL_API_URL", "SENTRY_TOKEN", "SENTRY_ORG", "SENTRY_URL", "POSTHOG_KEY", "POSTHOG_URL"):
            self.assertIn(f"`{var}`", readme)

        # Every entryPoint in manifest.json exists.
        for ep in manifest["entryPoints"].values():
            self.assertTrue(os.path.isfile(os.path.join(REPO_ROOT, ep)))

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

    def test_headless_quickshell_runtime(self):
        qs_bin = shutil.which("quickshell")
        omarchy_shell = os.path.join(os.environ.get("OMARCHY_PATH", os.path.expanduser("~/omarchy")), "shell")
        if not qs_bin or not os.path.isdir(omarchy_shell):
            self.skipTest("quickshell or OMARCHY_PATH/shell unavailable")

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
    property var liveCfg: ({{
      refreshSeconds: 90,
      fleetPorts: "22,5900",
      t3Port: 3773,
      vercelTeamId: "",
      sentryOrg: "acme",
      sentryUrl: "",
      posthogUrl: "",
      issueRepo: "owner/repo",
      ghOwner: ""
    }})

    Bits.StatusLight {{ id: sl; status: "ok"; tooltipText: "ts: online" }}
    Bits.LineRow {{ id: lr; width: 400; title: "<img src=\\"https://example.invalid/x\\">"; sub: "<b>sub</b>"; meta: "1k" }}

    Tabs.FleetTab {{
      id: fleet
      width: 600; height: 400; cfg: host.liveCfg; bar: host.mockBar; popupOpen: false
      peers: [{{ name: "devbox", ip: "100.64.0.1", online: true, self: true, t3: "ok", active: 1, projectCount: 2, services: {{ "22": true, "5900": false }} }}]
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

            env = dict(os.environ, QT_QPA_PLATFORM="offscreen", QT_QUICK_BACKEND="software", QT_QPA_PLATFORMTHEME="", QT_STYLE_OVERRIDE="")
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


if __name__ == "__main__":
    unittest.main()
