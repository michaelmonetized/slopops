#!/usr/bin/env bash
# GitHub open issues + PRs for an owner (user or org), via gh search.
# usage: issues.sh [--owner <login>]   (defaults to the authenticated user)
set -u

usage() {
  cat <<'USAGE'
Usage: issues.sh [options]

Fetch open GitHub issues and pull requests across repositories owned by a user or org as JSON.

Options:
  --owner <login>      GitHub user or org login (default: authenticated gh user)
  -h, --help           Show this help and exit

Authentication:
  Uses GitHub CLI authentication (`gh auth login`).
USAGE
}

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=_env.sh
source "$DIR/_env.sh"

OWNER=""

while (( $# > 0 )); do
  case "$1" in
    -h|--help)
      usage
      exit 0
      ;;
    --owner)
      if (( $# < 2 )); then
        echo "issues.sh: --owner requires a value" >&2
        exit 2
      fi
      [[ -n "$2" ]] && OWNER="$2"
      shift 2
      ;;
    --owner=*)
      val="${1#--owner=}"
      [[ -n "$val" ]] && OWNER="$val"
      shift
      ;;
    *)
      echo "issues.sh: unknown option: $1 (try --help)" >&2
      exit 2
      ;;
  esac
done

slopops_resolve_python
exec "$SLOPOPS_PYTHON" -B - "$DIR" "$OWNER" <<'PYEOF'
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys

script_dir, owner = sys.argv[1:3]
sys.path.insert(0, script_dir)
import _http

OWNER_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]{0,99}$")


def fail(msg, retry_after=None):
    out = {"error": msg, "rows": []}
    if retry_after is not None:
        out["retryAfter"] = retry_after
    print(json.dumps(out))
    raise SystemExit(0)


gh_bin = shutil.which("gh")
if not gh_bin:
    fail("gh CLI not found on PATH -- install GitHub CLI (gh)")

if owner and not OWNER_RE.fullmatch(owner):
    fail("Invalid GitHub owner login")


def gh_env():
    env = dict(os.environ)
    env["GH_PROMPT_DISABLED"] = "1"
    return env


def run_gh(args):
    try:
        return subprocess.run(
            [gh_bin, *args],
            stdin=subprocess.DEVNULL,
            capture_output=True,
            text=True,
            timeout=15,
            env=gh_env(),
        )
    except subprocess.TimeoutExpired:
        fail("gh request timed out")
    except OSError as e:
        fail(_http.sanitize_error(f"gh failed to start: {e}"))


def owner_cache_key():
    gh_cfg = os.environ.get("GH_CONFIG_DIR") or os.path.join(
        os.environ.get("XDG_CONFIG_HOME") or os.path.join(os.path.expanduser("~"), ".config"),
        "gh",
    )
    hosts_path = os.path.join(gh_cfg, "hosts.yml")
    try:
        st = os.stat(hosts_path)
        hosts_sig = (st.st_mtime_ns, st.st_size)
    except OSError:
        hosts_sig = None
    tok_raw = (os.environ.get("GH_TOKEN") or "") + "\0" + (os.environ.get("GITHUB_TOKEN") or "")
    tok_sig = hashlib.sha256(tok_raw.encode("utf-8")).hexdigest()[:16] if tok_raw != "\0" else ""
    return {
        "home": os.path.expanduser("~"),
        "gh_cfg": gh_cfg,
        "gh_host": os.environ.get("GH_HOST") or "",
        "hosts": hosts_sig,
        "tok": tok_sig,
    }


def is_rate_limited(stderr):
    low = (stderr or "").lower()
    return any(k in low for k in ("rate limit", "http 429", "429 ", "secondary rate", "api rate limit"))


def is_auth_error(stderr):
    low = (stderr or "").lower()
    return any(k in low for k in ("not logged", "auth login", "http 401", "401 ", "authentication", "bad credentials"))


used_cache = False
cache_key = None

if not owner:
    cache_key = owner_cache_key()
    cached = _http.read_cache("gh-owner", cache_key, 300)
    if isinstance(cached, str) and OWNER_RE.fullmatch(cached):
        owner = cached
        used_cache = True
    else:
        r = run_gh(["api", "user", "-q", ".login"])
        if r.returncode != 0:
            if is_rate_limited(r.stderr):
                fail("GitHub API rate limited -- retry shortly", retry_after=60)
            if is_auth_error(r.stderr) or not r.stderr.strip():
                fail("gh not authenticated -- run gh auth login")
            fail(_http.sanitize_error(f"gh api user failed: {r.stderr.strip().splitlines()[-1]}"))
        # Tail valid login line: some shells emit tool-init noise (e.g. mise) on stdout.
        lines = [l.strip() for l in (r.stdout or "").splitlines() if l.strip()]
        candidate = next((l for l in reversed(lines) if OWNER_RE.fullmatch(l)), "")
        if not candidate:
            fail("gh not authenticated -- run gh auth login")
        owner = candidate
        _http.write_cache("gh-owner", cache_key, owner)

r = run_gh([
    "search", "issues",
    f"--owner={owner}",
    "--limit", "100",
    "--state", "open",
    "--include-prs",
    "--json", "title,url,number,repository,updatedAt",
])

if r.returncode != 0:
    if is_rate_limited(r.stderr):
        fail("GitHub search rate limited -- retry shortly", retry_after=60)
    if is_auth_error(r.stderr):
        if used_cache and cache_key is not None:
            _http.write_cache("gh-owner", cache_key, "")
        fail("gh not authenticated -- run gh auth login")
    err_line = (r.stderr.strip().splitlines() or ["unknown error"])[-1]
    fail(_http.sanitize_error(f"gh search failed: {err_line}"))

# Some shells emit tool-init noise before the JSON array.
lines = (r.stdout or "").splitlines()
start = next((i for i, l in enumerate(lines) if l.lstrip().startswith("[")), None)
if start is None:
    fail("gh search returned invalid JSON")

try:
    items = json.loads("\n".join(lines[start:]))
except ValueError:
    fail("gh search returned invalid JSON")

if not isinstance(items, list):
    fail("gh search returned unexpected response format")

rows = []
for i in items:
    if not isinstance(i, dict):
        continue
    url = str(i.get("url") or "")
    repo_obj = i.get("repository")
    repo_name = (repo_obj.get("nameWithOwner") if isinstance(repo_obj, dict) else None) or "?"
    try:
        num = int(i.get("number") or 0)
    except (TypeError, ValueError):
        num = 0
    rows.append({
        "repo": str(repo_name),
        "title": str(i.get("title") or ""),
        "num": num,
        "url": url,
        "updated": str(i.get("updatedAt") or ""),
        "pr": "/pull/" in url,
    })

rows.sort(key=lambda r: r["updated"], reverse=True)
out = {"rows": rows}
if len(items) >= 100:
    out["truncated"] = True
print(json.dumps(out))
PYEOF
