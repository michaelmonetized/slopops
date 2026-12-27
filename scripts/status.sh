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

slopops_resolve_python
exec "$SLOPOPS_PYTHON" -B - "$DIR" "$ORG" "$SURL" "$TEAM_ID" "$NO_CACHE" "$SKIP_VERCEL" "$SKIP_SENTRY" \
  "$SLOPOPS_XDG_SECRETS_FILE" "$SLOPOPS_PLUGIN_SECRETS_FILE" <<'PYEOF'
import concurrent.futures
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import time
import urllib.parse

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
SKIP_OS = {"ios", "android", "tvos"}

VERCEL_HINTS = {
    401: "Vercel unauthorized (HTTP 401) -- check VERCEL_TOKEN in ~/.config/slopops/secrets.env",
    403: "Vercel forbidden (HTTP 403) -- check VERCEL_TOKEN scopes or vercelTeamId",
    404: "Vercel not found (HTTP 404) -- check vercelTeamId / VERCEL_TEAM_ID",
}
SENTRY_HINTS = {
    401: "Sentry unauthorized (HTTP 401) -- check SENTRY_TOKEN in ~/.config/slopops/secrets.env",
    403: "Sentry forbidden (HTTP 403) -- check SENTRY_TOKEN scopes (project:read, event:read, org:read)",
    404: "Sentry org not found (HTTP 404) -- check SENTRY_ORG and sentryUrl",
}


def scoped_env(allowed_secret_keys):
    env = {k: v for k, v in os.environ.items() if k not in SECRET_KEYS}
    for k in allowed_secret_keys:
        if k in os.environ:
            env[k] = os.environ[k]
    env["PYTHONDONTWRITEBYTECODE"] = "1"
    return env


def _parse_ts(obj):
    raw = obj.get("createdAt") or obj.get("created") or 0
    try:
        return int(raw)
    except (TypeError, ValueError):
        return 0


def check_vercel():
    token = os.environ.get("VERCEL_TOKEN", "")
    api_raw = os.environ.get("VERCEL_API_URL") or "https://api.vercel.com"
    try:
        api = _http.validate_base_url(api_raw, label="VERCEL_API_URL")
    except _http.HttpError as e:
        return {"error": e.message}

    deadline = time.monotonic() + 18.0
    seen = set()
    seen_cursors = set()
    by_project = {}
    until = None

    try:
        for page_idx in range(3):
            params = {"limit": 100, "target": "production"}
            if until is not None:
                params["until"] = until
            if team_id:
                params["teamId"] = team_id
            url = f"{api}/v6/deployments?{urllib.parse.urlencode(params)}"
            data, _ = _http.fetch_json(
                url,
                token=token,
                timeout=10.0,
                deadline=deadline,
                service="Vercel",
                status_hints=VERCEL_HINTS,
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
                pid = d.get("projectId") or d.get("name") or "?"
                by_project.setdefault(pid, []).append(d)

            pagination = data.get("pagination") if isinstance(data.get("pagination"), dict) else {}
            next_cursor = pagination.get("next")
            if not page or next_cursor is None:
                break
            next_str = str(next_cursor).strip()
            if not (next_str.isascii() and next_str.isdigit()):
                break
            if next_str == until or next_str in seen_cursors:
                break
            if page_idx + 1 >= 3:
                break
            seen_cursors.add(next_str)
            until = next_str
    except _http.HttpError as e:
        return {"error": e.message, "retryAfter": e.retry_after}
    except Exception as e:
        return {"error": _http.sanitize_error(f"Vercel fetch failed: {e}", (token,))}

    deploy_errors = 0
    for deps in by_project.values():
        deps.sort(key=_parse_ts, reverse=True)
        last_ok = next(
            (
                _parse_ts(x)
                for x in deps
                if str(x.get("state") or x.get("readyState") or "").upper() == "READY"
            ),
            None,
        )
        if any(
            str(x.get("state") or x.get("readyState") or "").upper() == "ERROR"
            and (last_ok is None or _parse_ts(x) > last_ok)
            for x in deps
        ):
            deploy_errors += 1
    return {"deployErrors": deploy_errors}


def _sentry_has_next(base, link_header):
    if not link_header:
        return False
    for part in str(link_header).split(","):
        m = re.match(r'\s*<([^>]+)>(.*)', part)
        if not m:
            continue
        raw_url, params_str = m.group(1).strip(), m.group(2)
        rel_match = re.search(r';\s*rel="([^"]+)"', params_str)
        res_match = re.search(r';\s*results="([^"]+)"', params_str)
        if not rel_match or rel_match.group(1) != "next":
            continue
        if not res_match or res_match.group(1).lower() != "true":
            return False
        if any(ord(c) <= 0x20 or ord(c) == 0x7F for c in raw_url):
            raise _http.HttpError("Sentry pagination Link URL is malformed")
        try:
            parts = urllib.parse.urlsplit(raw_url)
            _ = parts.port
        except ValueError:
            raise _http.HttpError("Sentry pagination Link URL is malformed")
        if parts.username is not None or parts.password is not None:
            raise _http.HttpError("Sentry pagination Link URL is malformed")
        if parts.scheme or parts.netloc:
            if not _http.same_origin(base, raw_url):
                raise _http.HttpError("Sentry pagination Link origin mismatch")
        qs = urllib.parse.parse_qs(parts.query, keep_blank_values=False)
        cursors = qs.get("cursor") or []
        if not cursors:
            return False
        cursor = cursors[0].strip()
        if not cursor or any(ord(c) <= 0x20 or ord(c) == 0x7F for c in cursor):
            raise _http.HttpError("Sentry pagination cursor is malformed")
        return True
    return False


def check_sentry():
    token = os.environ.get("SENTRY_TOKEN", "")
    base_raw = surl or "https://sentry.io"
    if not re.fullmatch(r"[A-Za-z0-9._-]+", org) or org in (".", ".."):
        return {"error": "Invalid SENTRY_ORG slug -- must match [A-Za-z0-9._-]+"}
    try:
        base = _http.validate_base_url(base_raw, label="SENTRY_URL")
    except _http.HttpError as e:
        return {"error": e.message}

    org_enc = urllib.parse.quote(org, safe="")
    url = (
        f"{base}/api/0/organizations/{org_enc}/issues/"
        "?query=is%3Aunresolved&statsPeriod=24h&limit=100&sort=freq"
    )
    deadline = time.monotonic() + 18.0
    try:
        page, headers = _http.fetch_json(
            url,
            token=token,
            timeout=10.0,
            deadline=deadline,
            service="Sentry",
            status_hints=SENTRY_HINTS,
        )
        if not isinstance(page, list):
            raise _http.HttpError("Sentry returned unexpected response format (expected issue list)")
        seen_ids = set()
        total = 0
        for item in page:
            if not isinstance(item, dict):
                continue
            dedup = item.get("id") or (item.get("permalink") or "", item.get("title") or "")
            if dedup in seen_ids:
                continue
            seen_ids.add(dedup)
            try:
                total += int(item.get("count") or 0)
            except (TypeError, ValueError):
                pass
        link_header = ", ".join(headers.get_all("Link") or []) if headers else ""
        truncated = _sentry_has_next(base, link_header)
        return {"sentryErrors": total, "sentryTruncated": truncated}
    except _http.HttpError as e:
        return {"error": e.message, "retryAfter": e.retry_after}
    except Exception as e:
        return {"error": _http.sanitize_error(f"Sentry fetch failed: {e}", (token,))}


def check_fleet():
    tailscale = shutil.which("tailscale")
    if not tailscale:
        return {"offlinePeers": 0, "fleetPeers": 0}
    try:
        r = subprocess.run(
            [tailscale, "status", "--json"],
            stdin=subprocess.DEVNULL,
            capture_output=True,
            text=True,
            timeout=10,
            env=scoped_env(set()),
        )
    except (subprocess.TimeoutExpired, OSError):
        return {"offlinePeers": 0, "fleetPeers": 0}
    if r.returncode != 0:
        return {"offlinePeers": 0, "fleetPeers": 0}
    try:
        data = json.loads(r.stdout or "")
    except ValueError:
        return {"offlinePeers": 0, "fleetPeers": 0}
    if not isinstance(data, dict):
        return {"offlinePeers": 0, "fleetPeers": 0}
    backend_state = data.get("BackendState")
    if backend_state and backend_state != "Running":
        return {"offlinePeers": 0, "fleetPeers": 0}

    self_node = data.get("Self")
    if not isinstance(self_node, dict):
        self_node = {}
    self_id = self_node.get("ID")
    peers_map = data.get("Peer")
    if not isinstance(peers_map, dict):
        peers_map = {}
    seen = set()
    fleet_peers = 0
    offline = 0
    for d in [self_node] + list(peers_map.values()):
        if not isinstance(d, dict) or not d:
            continue
        nid = d.get("ID", "")
        if nid in seen or str(d.get("OS") or "").lower() in SKIP_OS:
            continue
        seen.add(nid)
        fleet_peers += 1
        is_self = nid == self_id
        if not is_self and not bool(d.get("Online")):
            offline += 1
    return {"offlinePeers": offline, "fleetPeers": fleet_peers}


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
