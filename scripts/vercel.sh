#!/usr/bin/env bash
# Vercel deployments grouped by project, most recent first.
# Projects with ERROR deployments since their last successful one are pinned.
# usage: vercel.sh [--team-id <id>] [--no-projects] [--max-pages <1-10>]
set -u

usage() {
  cat <<'USAGE'
Usage: vercel.sh [options]

Fetch Vercel production deployments grouped by project as JSON.

Options:
  --team-id <id>       Vercel team ID (overrides VERCEL_TEAM_ID)
  --no-projects        Skip /v9/projects lookup (faster badge polling)
  --max-pages <1-10>   Max deployment pages to fetch (default: 3)
  -h, --help           Show this help and exit

Environment / secrets.env (~/.config/slopops/secrets.env):
  VERCEL_TOKEN         Required Vercel API bearer token
  VERCEL_TEAM_ID       Optional default team ID
  VERCEL_API_URL       Optional API base URL (default: https://api.vercel.com)
USAGE
}

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=_env.sh
source "$DIR/_env.sh"
slopops_load_env VERCEL_TOKEN VERCEL_TEAM_ID VERCEL_API_URL

TEAM_ID="${VERCEL_TEAM_ID:-}"
NO_PROJECTS="0"
MAX_PAGES="3"

while (( $# > 0 )); do
  case "$1" in
    -h|--help)
      usage
      exit 0
      ;;
    --team-id)
      if (( $# < 2 )); then
        echo "vercel.sh: --team-id requires a value" >&2
        exit 2
      fi
      [[ -n "$2" ]] && TEAM_ID="$2"
      shift 2
      ;;
    --team-id=*)
      val="${1#--team-id=}"
      [[ -n "$val" ]] && TEAM_ID="$val"
      shift
      ;;
    --no-projects)
      NO_PROJECTS="1"
      shift
      ;;
    --max-pages)
      if (( $# < 2 )); then
        echo "vercel.sh: --max-pages requires a value" >&2
        exit 2
      fi
      MAX_PAGES="$2"
      shift 2
      ;;
    --max-pages=*)
      MAX_PAGES="${1#--max-pages=}"
      shift
      ;;
    *)
      echo "vercel.sh: unknown option: $1 (try --help)" >&2
      exit 2
      ;;
  esac
done

if [[ ! "$MAX_PAGES" =~ ^[0-9]+$ ]] || (( 10#$MAX_PAGES < 1 || 10#$MAX_PAGES > 10 )); then
  echo "vercel.sh: --max-pages must be an integer between 1 and 10" >&2
  exit 2
fi

if [[ -z "${VERCEL_TOKEN:-}" ]]; then
  echo '{"unconfigured":true,"error":"No VERCEL_TOKEN -- add it to ~/.config/slopops/secrets.env (chmod 600)","rows":[]}'
  exit 0
fi

slopops_resolve_python
exec "$SLOPOPS_PYTHON" -B - "$DIR" "$TEAM_ID" "$NO_PROJECTS" "$MAX_PAGES" <<'PYEOF'
import concurrent.futures
import json
import os
import sys
import threading
import time
import urllib.parse

script_dir, team_id, no_projects_str, max_pages_str = sys.argv[1:5]
sys.path.insert(0, script_dir)
import _http

no_projects = no_projects_str == "1"
max_pages = int(max_pages_str)
token = os.environ.get("VERCEL_TOKEN", "")
api_raw = os.environ.get("VERCEL_API_URL") or "https://api.vercel.com"

HINTS = {
    401: "Vercel unauthorized (HTTP 401) -- check VERCEL_TOKEN in ~/.config/slopops/secrets.env",
    403: "Vercel forbidden (HTTP 403) -- check VERCEL_TOKEN scopes or vercelTeamId",
    404: "Vercel not found (HTTP 404) -- check vercelTeamId / VERCEL_TEAM_ID",
}


def fail(msg, retry_after=None):
    out = {"error": msg, "rows": []}
    if retry_after is not None:
        out["retryAfter"] = retry_after
    print(json.dumps(out))
    raise SystemExit(0)


def human(ms):
    if not ms:
        return ""
    s = max(0, time.time() - ms / 1000.0)
    if s < 60:
        return f"{int(s)}s"
    if s < 3600:
        return f"{int(s // 60)}m"
    if s < 86400:
        return f"{int(s // 3600)}h"
    return f"{int(s // 86400)}d"


def normalize_url(raw_url):
    u = str(raw_url or "").strip()
    if not u:
        return ""
    if u.startswith("https://") or u.startswith("http://"):
        return u
    return f"https://{u}"


try:
    api = _http.validate_base_url(api_raw, label="VERCEL_API_URL")
except _http.HttpError as e:
    fail(e.message)

deadline = time.monotonic() + 18.0
abort_event = threading.Event()


def build_query(params):
    p = dict(params)
    if team_id:
        p["teamId"] = team_id
    return urllib.parse.urlencode(p)


def fetch_projects():
    url = f"{api}/v9/projects?{build_query({'limit': 100})}"
    try:
        data, _ = _http.fetch_json(
            url, token=token, timeout=10.0, deadline=deadline, service="Vercel", status_hints=HINTS
        )
        if not isinstance(data, dict) or not isinstance(data.get("projects"), list):
            raise _http.HttpError("Vercel projects returned unexpected response format")
        return data["projects"]
    except Exception:
        abort_event.set()
        raise


def fetch_deployments():
    seen = set()
    seen_cursors = set()
    deployments = []
    until = None
    truncated = False

    for page_idx in range(max_pages):
        if abort_event.is_set():
            break
        params = {"limit": 100, "target": "production"}
        if until is not None:
            params["until"] = until
        url = f"{api}/v6/deployments?{build_query(params)}"
        data, _ = _http.fetch_json(
            url, token=token, timeout=10.0, deadline=deadline, service="Vercel", status_hints=HINTS
        )
        if not isinstance(data, dict) or not isinstance(data.get("deployments"), list):
            raise _http.HttpError("Vercel deployments returned unexpected response format")

        page = data["deployments"]
        for d in page:
            if not isinstance(d, dict):
                continue
            uid = d.get("uid") or d.get("id")
            dedup_key = ("uid", uid) if uid else (
                "fallback",
                d.get("projectId") or d.get("name"),
                d.get("createdAt") or d.get("created") or 0,
                d.get("url") or "",
            )
            if dedup_key in seen:
                continue
            seen.add(dedup_key)
            deployments.append(d)

        pagination = data.get("pagination") if isinstance(data.get("pagination"), dict) else {}
        next_cursor = pagination.get("next")
        if not page or next_cursor is None:
            break

        next_str = str(next_cursor).strip()
        if not (next_str.isascii() and next_str.isdigit()):
            break
        if next_str == until or next_str in seen_cursors:
            break

        if page_idx + 1 >= max_pages:
            truncated = True
            break
        seen_cursors.add(next_str)
        until = next_str

    return deployments, truncated


try:
    if no_projects:
        projects = []
        deployments, truncated = fetch_deployments()
    else:
        with concurrent.futures.ThreadPoolExecutor(max_workers=2) as pool:
            proj_fut = pool.submit(fetch_projects)
            dep_fut = pool.submit(fetch_deployments)
            projects = proj_fut.result()
            deployments, truncated = dep_fut.result()
except _http.HttpError as e:
    fail(e.message, retry_after=e.retry_after)
except Exception as e:
    fail(_http.sanitize_error(f"Vercel fetch failed: {e}", (token,)))

names = {
    p.get("id"): p.get("name") or p.get("slug") or p.get("id")
    for p in projects
    if isinstance(p, dict) and p.get("id")
}

by_project = {}
for d in deployments:
    pid = d.get("projectId") or d.get("name") or "?"
    by_project.setdefault(pid, []).append(d)

def parse_ts(obj):
    raw = obj.get("createdAt") or obj.get("created") or 0
    try:
        return int(raw)
    except (TypeError, ValueError):
        return 0


rows = []
for pid, deps in by_project.items():
    deps.sort(key=parse_ts, reverse=True)
    latest = deps[0]
    latest_ts = parse_ts(latest)
    last_ok = next(
        (
            parse_ts(x)
            for x in deps
            if str(x.get("state") or x.get("readyState") or "").upper() == "READY"
        ),
        None,
    )
    errs_since = sum(
        1
        for x in deps
        if str(x.get("state") or x.get("readyState") or "").upper() == "ERROR"
        and (last_ok is None or parse_ts(x) > last_ok)
    )
    rows.append({
        "name": names.get(pid) or latest.get("name") or "?",
        "state": str(latest.get("state") or latest.get("readyState") or "?").upper(),
        "when": human(latest_ts),
        "ts": latest_ts,
        "url": normalize_url(latest.get("url")),
        "errs": errs_since,
        "pinned": errs_since > 0,
    })

rows.sort(key=lambda r: (not r["pinned"], -r["ts"]))
out = {"rows": rows}
if truncated:
    out["truncated"] = True
print(json.dumps(out))
PYEOF
