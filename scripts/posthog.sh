#!/usr/bin/env bash
# PostHog traffic: all-time event totals + 30-day daily series per project.
# usage: posthog.sh [--url <base-url>]
set -u

usage() {
  cat <<'USAGE'
Usage: posthog.sh [options]

Fetch PostHog all-time event totals and 30-day daily event series as JSON.

Options:
  --url <url>          PostHog base URL (overrides POSTHOG_URL; default: https://us.posthog.com)
  -h, --help           Show this help and exit

Environment / secrets.env (~/.config/slopops/secrets.env):
  POSTHOG_KEY          Required PostHog Personal API Key (project:read, query:read)
  POSTHOG_URL          Optional PostHog base URL (e.g. https://eu.posthog.com)
USAGE
}

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=_env.sh
source "$DIR/_env.sh"
slopops_load_env POSTHOG_KEY POSTHOG_URL

HOST="${POSTHOG_URL:-https://us.posthog.com}"

while (( $# > 0 )); do
  case "$1" in
    -h|--help)
      usage
      exit 0
      ;;
    --url)
      if (( $# < 2 )); then
        echo "posthog.sh: --url requires a value" >&2
        exit 2
      fi
      [[ -n "$2" ]] && HOST="$2"
      shift 2
      ;;
    --url=*)
      val="${1#--url=}"
      [[ -n "$val" ]] && HOST="$val"
      shift
      ;;
    *)
      echo "posthog.sh: unknown option: $1 (try --help)" >&2
      exit 2
      ;;
  esac
done

if [[ -z "${POSTHOG_KEY:-}" ]]; then
  echo '{"unconfigured":true,"error":"No POSTHOG_KEY -- add it to ~/.config/slopops/secrets.env (chmod 600)","projects":[],"total":0,"series":[]}'
  exit 0
fi

slopops_resolve_python
exec "$SLOPOPS_PYTHON" -B - "$DIR" "$HOST" <<'PYEOF'
import concurrent.futures
import datetime
import json
import os
import re
import sys
import threading
import time
import urllib.parse

script_dir, host_raw = sys.argv[1:3]
sys.path.insert(0, script_dir)
import _http

token = os.environ.get("POSTHOG_KEY", "")

HINTS = {
    401: "PostHog unauthorized (HTTP 401) -- check POSTHOG_KEY and posthogUrl (US vs EU)",
    403: "PostHog forbidden (HTTP 403) -- check POSTHOG_KEY scopes (project:read, query:read)",
}


def fail(msg, retry_after=None, projects=None):
    out = {
        "error": msg,
        "projects": projects if projects is not None else [],
        "total": 0,
        "series": [],
    }
    if retry_after is not None:
        out["retryAfter"] = retry_after
    print(json.dumps(out))
    raise SystemExit(0)


try:
    host = _http.validate_base_url(host_raw, label="POSTHOG_URL")
except _http.HttpError as e:
    fail(e.message)

deadline = time.monotonic() + 28.0


def api(path, body=None):
    data, _ = _http.fetch_json(
        host + path,
        token=token,
        method="POST" if body is not None else "GET",
        body=body,
        timeout=12.0,
        deadline=deadline,
        service="PostHog",
        status_hints=HINTS,
    )
    if not isinstance(data, dict):
        raise _http.HttpError("PostHog returned unexpected response format")
    if data.get("error"):
        raise _http.HttpError(_http.sanitize_error(f"PostHog query error: {data.get('error')}", (token,)))
    return data


def run_hogql(pid_enc, sql):
    res = api(f"/api/projects/{pid_enc}/query/", {"query": {"kind": "HogQLQuery", "query": sql}})
    results = res.get("results")
    return results if isinstance(results, list) else []


try:
    proj_resp = api("/api/projects/?limit=12")
except _http.HttpError as e:
    fail(e.message, retry_after=e.retry_after)
except Exception as e:
    fail(_http.sanitize_error(f"PostHog projects failed: {e}", (token,)))

raw_projects = proj_resp.get("results")
if not isinstance(raw_projects, list):
    fail("PostHog projects returned unexpected response format")

selected = [p for p in raw_projects[:12] if isinstance(p, dict)]
omitted_projects = 0
total_reported = proj_resp.get("count")
if isinstance(total_reported, int) and total_reported > len(selected):
    omitted_projects = total_reported - len(selected)
elif len(raw_projects) > len(selected):
    omitted_projects = len(raw_projects) - len(selected)
elif proj_resp.get("next"):
    omitted_projects = 1

abort_event = threading.Event()
state_lock = threading.Lock()
fatal_error = None
retry_after = None


def valid_pid(pid):
    if pid is None:
        return None
    s = str(pid).strip()
    if not s or s in (".", "..") or not re.fullmatch(r"[A-Za-z0-9._-]+", s):
        return None
    return urllib.parse.quote(s, safe="")


def query_project(proj):
    global fatal_error, retry_after
    name = str(proj.get("name") or proj.get("id") or "?")
    pid_enc = valid_pid(proj.get("id"))
    if pid_enc is None:
        return {"status": "error", "name": name, "error": "invalid project id"}

    if abort_event.is_set():
        return {"status": "aborted", "name": name}
    if time.monotonic() >= deadline:
        return {"status": "skipped", "name": name}

    try:
        cnt_rows = run_hogql(pid_enc, "SELECT count() FROM events")
        total = 0
        if cnt_rows and isinstance(cnt_rows[0], (list, tuple)) and cnt_rows[0] and cnt_rows[0][0] is not None:
            total = int(cnt_rows[0][0])

        if abort_event.is_set():
            return {"status": "aborted", "name": name}
        if time.monotonic() >= deadline:
            return {"status": "skipped", "name": name}

        day_rows = run_hogql(
            pid_enc,
            "SELECT toDate(timestamp) d, count() c FROM events "
            "WHERE timestamp >= toStartOfDay(now()) - INTERVAL 29 DAY "
            "GROUP BY d ORDER BY d",
        )
        daily = {}
        for row in day_rows:
            if not isinstance(row, (list, tuple)) or len(row) < 2 or row[0] is None:
                continue
            d_str = str(row[0])[:10]
            try:
                c_val = int(row[1] or 0)
            except (TypeError, ValueError):
                c_val = 0
            daily[d_str] = daily.get(d_str, 0) + c_val

        return {"status": "ok", "name": name, "total": total, "daily": daily}
    except _http.HttpError as e:
        if e.status in (401, 403, 429):
            with state_lock:
                if fatal_error is None:
                    fatal_error = e.message
                if e.retry_after is not None:
                    retry_after = max(retry_after or 0, e.retry_after)
            abort_event.set()
            return {"status": "fatal", "name": name, "error": e.message}
        return {"status": "error", "name": name, "error": e.message}
    except Exception as e:
        return {"status": "error", "name": name, "error": _http.sanitize_error(str(e), (token,))}


results = []
if selected:
    with concurrent.futures.ThreadPoolExecutor(max_workers=3) as pool:
        futures = [pool.submit(query_project, p) for p in selected]
        for fut in concurrent.futures.as_completed(futures):
            if fut.cancelled():
                continue
            try:
                res = fut.result()
            except concurrent.futures.CancelledError:
                continue
            results.append(res)
            if abort_event.is_set():
                for pending in futures:
                    pending.cancel()

out_projects = []
daily_totals = {}
grand = 0
ok_count = 0
partial = omitted_projects > 0

for r in results:
    st = r["status"]
    if st == "ok":
        ok_count += 1
        grand += r["total"]
        for d_key, cnt in r["daily"].items():
            daily_totals[d_key] = daily_totals.get(d_key, 0) + cnt
        out_projects.append({"name": r["name"], "total": r["total"]})
    elif st == "error":
        partial = True
        out_projects.append({"name": r["name"], "total": None, "error": r["error"]})
    elif st == "skipped":
        partial = True
        omitted_projects += 1
    elif st == "fatal":
        partial = True
        out_projects.append({"name": r["name"], "total": None, "error": r["error"]})

out_projects.sort(key=lambda x: (x["total"] is None, -(x["total"] or 0), x["name"].lower()))

if fatal_error is not None or (selected and ok_count == 0):
    err_msg = fatal_error
    if not err_msg:
        first_err = next((p.get("error") for p in out_projects if p.get("error")), None)
        err_msg = first_err or "PostHog queries failed or timed out"
    out = {
        "error": err_msg,
        "projects": out_projects,
        "total": 0,
        "series": [],
        "partial": True,
    }
    if omitted_projects > 0:
        out["omittedProjects"] = omitted_projects
    if retry_after is not None:
        out["retryAfter"] = retry_after
    print(json.dumps(out))
    raise SystemExit(0)

# Zero-fill exact 30 UTC days (today - 29 days through today inclusive) when we have project data.
series = []
if selected:
    today = datetime.datetime.now(datetime.timezone.utc).date()
    dates = [(today - datetime.timedelta(days=offset)).isoformat() for offset in range(29, -1, -1)]
    date_set = set(dates)
    for extra_d in sorted(daily_totals.keys()):
        if extra_d not in date_set and len(extra_d) == 10:
            dates.append(extra_d)
            date_set.add(extra_d)
    dates.sort()
    series = [{"date": d, "count": daily_totals.get(d, 0)} for d in dates[-30:]]

out = {
    "projects": out_projects,
    "total": grand,
    "series": series,
}
if partial:
    out["partial"] = True
if omitted_projects > 0:
    out["omittedProjects"] = omitted_projects
if retry_after is not None:
    out["retryAfter"] = retry_after
print(json.dumps(out))
PYEOF
