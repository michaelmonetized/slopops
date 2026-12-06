#!/usr/bin/env bash
# Aggregate status for the bar badge: error counts, offline peers, and credential/error states.
# usage: status.sh [--org <slug>] [--url <sentry-url>] [--team-id <id>] [--no-cache] [--skip-vercel] [--skip-sentry]
set -u

usage() {
  cat <<'USAGE'
Usage: status.sh [options]

Fetch a single-line JSON summary for the SlopOps bar badge.

Options:
  --org <slug>         Sentry organization slug (overrides SENTRY_ORG)
  --url <url>          Sentry base URL (overrides SENTRY_URL)
  --team-id <id>       Vercel team ID (overrides VERCEL_TEAM_ID)
  --no-cache           Bypass the short-lived local status cache
  --skip-vercel        Skip Vercel check (used when Deploys tab already refreshes)
  --skip-sentry        Skip Sentry check (used when Sentry tab already refreshes)
  -h, --help           Show this help and exit
USAGE
}

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=_env.sh
source "$DIR/_env.sh"
slopops_load_env

ORG="${SENTRY_ORG:-}"
SURL="${SENTRY_URL:-}"
TEAM_ID="${VERCEL_TEAM_ID:-}"
NO_CACHE="0"
SKIP_VERCEL="0"
SKIP_SENTRY="0"

while (( $# > 0 )); do
  case "$1" in
    -h|--help)
      usage
      exit 0
      ;;
    --org)
      if (( $# < 2 )); then
        echo "status.sh: --org requires a value" >&2
        exit 2
      fi
      [[ -n "$2" ]] && ORG="$2"
      shift 2
      ;;
    --org=*)
      val="${1#--org=}"
      [[ -n "$val" ]] && ORG="$val"
      shift
      ;;
    --url)
      if (( $# < 2 )); then
        echo "status.sh: --url requires a value" >&2
        exit 2
      fi
      [[ -n "$2" ]] && SURL="$2"
      shift 2
      ;;
    --url=*)
      val="${1#--url=}"
      [[ -n "$val" ]] && SURL="$val"
      shift
      ;;
    --team-id)
      if (( $# < 2 )); then
        echo "status.sh: --team-id requires a value" >&2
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
    --no-cache)
      NO_CACHE="1"
      shift
      ;;
    --skip-vercel)
      SKIP_VERCEL="1"
      shift
      ;;
    --skip-sentry)
      SKIP_SENTRY="1"
      shift
      ;;
    *)
      echo "status.sh: unknown option: $1 (try --help)" >&2
      exit 2
      ;;
  esac
done

exec python3 -B - "$DIR" "$ORG" "$SURL" "$TEAM_ID" "$NO_CACHE" "$SKIP_VERCEL" "$SKIP_SENTRY" \
  "$SLOPOPS_XDG_SECRETS_FILE" "$SLOPOPS_PLUGIN_SECRETS_FILE" <<'PYEOF'
import concurrent.futures
import hashlib
import json
import os
import subprocess
import sys

(
    script_dir,
    org,
    surl,
    team_id,
    no_cache_str,
    skip_vercel_str,
    skip_sentry_str,
    xdg_secrets,
    plugin_secrets,
) = sys.argv[1:10]

sys.path.insert(0, script_dir)
import _http

no_cache = no_cache_str == "1"
skip_vercel = skip_vercel_str == "1"
skip_sentry = skip_sentry_str == "1"

has_vercel = bool(os.environ.get("VERCEL_TOKEN"))
has_sentry_token = bool(os.environ.get("SENTRY_TOKEN"))
has_sentry_org = bool(org)
has_sentry = has_sentry_token and has_sentry_org
has_posthog = bool(os.environ.get("POSTHOG_KEY"))

sentry_half_err = None
if has_sentry_token and not has_sentry_org:
    sentry_half_err = "SENTRY_TOKEN is set but SENTRY_ORG is missing"
elif has_sentry_org and not has_sentry_token:
    sentry_half_err = "SENTRY_ORG is set but SENTRY_TOKEN is missing"


def file_sig(path, follow_symlinks=False):
    try:
        st = os.stat(path) if follow_symlinks else os.lstat(path)
        return (path, st.st_mtime_ns, st.st_size)
    except OSError:
        return (path, None, None)


def token_digest(name):
    val = os.environ.get(name) or ""
    return hashlib.sha256(val.encode("utf-8")).hexdigest()[:16] if val else ""


cache_key = {
    "org": org,
    "surl": surl,
    "team_id": team_id,
    "vercel_api_url": os.environ.get("VERCEL_API_URL") or "",
    "home": os.path.expanduser("~"),
    "xdg_cfg": os.environ.get("XDG_CONFIG_HOME") or "",
    "plugin_sec_dir": os.environ.get("SLOPOPS_PLUGIN_SECRETS_DIR") or "",
    "creds": [has_vercel, has_sentry_token, has_sentry_org, has_posthog],
    "toks": [token_digest("VERCEL_TOKEN"), token_digest("SENTRY_TOKEN"), token_digest("POSTHOG_KEY")],
    "files": [file_sig(xdg_secrets, follow_symlinks=True), file_sig(plugin_secrets, follow_symlinks=False)],
}

if not no_cache and not skip_vercel and not skip_sentry:
    cached = _http.read_cache("status", cache_key, 10)
    if isinstance(cached, dict) and isinstance(cached.get("creds"), dict):
        print(json.dumps(cached, separators=(",", ":")))
        raise SystemExit(0)

SECRET_KEYS = {
    "VERCEL_TOKEN",
    "VERCEL_TEAM_ID",
    "VERCEL_API_URL",
    "SENTRY_TOKEN",
    "SENTRY_ORG",
    "SENTRY_URL",
    "POSTHOG_KEY",
    "POSTHOG_URL",
}


def scoped_env(allowed_secret_keys):
    env = {k: v for k, v in os.environ.items() if k not in SECRET_KEYS}
    for k in allowed_secret_keys:
        if k in os.environ:
            env[k] = os.environ[k]
    env["PYTHONDONTWRITEBYTECODE"] = "1"
    return env


def run_json(cmd, env, timeout_s):
    try:
        r = subprocess.run(
            cmd,
            stdin=subprocess.DEVNULL,
            capture_output=True,
            text=True,
            timeout=timeout_s,
            env=env,
        )
    except subprocess.TimeoutExpired:
        return None, "request timed out"
    except OSError as e:
        return None, _http.sanitize_error(f"command failed: {e}")

    if r.returncode != 0:
        err = (r.stderr.strip().splitlines() or [f"exit {r.returncode}"])[-1]
        return None, _http.sanitize_error(err)
    try:
        data = json.loads(r.stdout or "")
    except ValueError:
        return None, "invalid JSON output"
    if not isinstance(data, dict):
        return None, "unexpected response format"
    return data, None


def check_vercel():
    cmd = ["bash", os.path.join(script_dir, "vercel.sh"), "--no-projects"]
    if team_id:
        cmd.extend(["--team-id", team_id])
    data, err = run_json(cmd, scoped_env({"VERCEL_TOKEN", "VERCEL_TEAM_ID", "VERCEL_API_URL"}), 22)
    if err:
        return {"error": f"vercel: {err}"}
    if data.get("error"):
        return {"error": str(data["error"]), "retryAfter": data.get("retryAfter")}
    rows = data.get("rows")
    if not isinstance(rows, list):
        return {"error": "vercel: malformed rows"}
    deploy_errors = sum(1 for row in rows if isinstance(row, dict) and row.get("pinned"))
    return {"deployErrors": deploy_errors}


def check_sentry():
    cmd = ["bash", os.path.join(script_dir, "sentry.sh"), "--max-pages", "1"]
    if org:
        cmd.extend(["--org", org])
    if surl:
        cmd.extend(["--url", surl])
    data, err = run_json(cmd, scoped_env({"SENTRY_TOKEN", "SENTRY_ORG", "SENTRY_URL"}), 22)
    if err:
        return {"error": f"sentry: {err}"}
    if data.get("error"):
        return {"error": str(data["error"]), "retryAfter": data.get("retryAfter")}
    groups = data.get("groups")
    if not isinstance(groups, list):
        return {"error": "sentry: malformed groups"}
    return {
        "sentryErrors": int(data.get("total") or 0),
        "sentryTruncated": bool(data.get("truncated")),
    }


def check_fleet():
    cmd = ["python3", "-B", os.path.join(script_dir, "t3envs"), "list", "--json", "--no-t3"]
    data, err = run_json(cmd, scoped_env(set()), 10)
    if err or not data or data.get("error"):
        return {"offlinePeers": 0, "fleetPeers": 0}
    envs = data.get("envs")
    if not isinstance(envs, list):
        return {"offlinePeers": 0, "fleetPeers": 0}
    offline = sum(1 for e in envs if isinstance(e, dict) and not e.get("self") and not e.get("online"))
    return {"offlinePeers": offline, "fleetPeers": len(envs)}


futures = {}
with concurrent.futures.ThreadPoolExecutor(max_workers=3) as pool:
    futures["fleet"] = pool.submit(check_fleet)
    if has_vercel and not skip_vercel:
        futures["vercel"] = pool.submit(check_vercel)
    if has_sentry and not skip_sentry:
        futures["sentry"] = pool.submit(check_sentry)

fleet_res = futures["fleet"].result()
errors = {}
retry_after = None

out = {
    "offlinePeers": fleet_res["offlinePeers"],
    "fleetPeers": fleet_res["fleetPeers"],
    "creds": {
        "vercel": has_vercel,
        "sentry": has_sentry,
        "posthog": has_posthog,
    },
}

skipped = []
if skip_vercel:
    skipped.append("vercel")
else:
    if "vercel" in futures:
        vres = futures["vercel"].result()
        if "error" in vres:
            errors["vercel"] = vres["error"]
            out["deployErrors"] = 0
            if isinstance(vres.get("retryAfter"), int):
                retry_after = max(retry_after or 0, vres["retryAfter"])
        else:
            out["deployErrors"] = vres["deployErrors"]
    else:
        out["deployErrors"] = 0

if skip_sentry:
    skipped.append("sentry")
else:
    if sentry_half_err:
        errors["sentry"] = sentry_half_err
        out["sentryErrors"] = 0
        out["sentryTruncated"] = False
    elif "sentry" in futures:
        sres = futures["sentry"].result()
        if "error" in sres:
            errors["sentry"] = sres["error"]
            out["sentryErrors"] = 0
            out["sentryTruncated"] = False
            if isinstance(sres.get("retryAfter"), int):
                retry_after = max(retry_after or 0, sres["retryAfter"])
        else:
            out["sentryErrors"] = sres["sentryErrors"]
            out["sentryTruncated"] = sres["sentryTruncated"]
    else:
        out["sentryErrors"] = 0
        out["sentryTruncated"] = False

out["errors"] = errors
if skipped:
    out["skipped"] = skipped
if retry_after is not None:
    out["retryAfter"] = retry_after

if not skipped:
    _http.write_cache("status", cache_key, out)

print(json.dumps(out, separators=(",", ":")))
PYEOF
