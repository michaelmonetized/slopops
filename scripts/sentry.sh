#!/usr/bin/env bash
# Sentry unresolved issues (last 24h) grouped by project, loudest first.
# usage: sentry.sh [--org <slug>] [--url <base-url>] [--max-pages <1-10>]
set -u

usage() {
  cat <<'USAGE'
Usage: sentry.sh [options]

Fetch unresolved Sentry issues (last 24h) grouped by project as JSON.

Options:
  --org <slug>         Sentry organization slug (overrides SENTRY_ORG)
  --url <url>          Sentry base URL (overrides SENTRY_URL; default: https://sentry.io)
  --max-pages <1-10>   Max pages to follow via Link header (default: 3)
  -h, --help           Show this help and exit

Environment / secrets.env (~/.config/slopops/secrets.env):
  SENTRY_TOKEN         Required Sentry API token (project:read, event:read, org:read)
  SENTRY_ORG           Required Sentry organization slug (or widget setting sentryOrg)
  SENTRY_URL           Optional self-hosted Sentry base URL
USAGE
}

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=_env.sh
source "$DIR/_env.sh"
slopops_load_env SENTRY_TOKEN SENTRY_ORG SENTRY_URL

ORG="${SENTRY_ORG:-}"
BASE="${SENTRY_URL:-https://sentry.io}"
MAX_PAGES="3"

while (( $# > 0 )); do
  case "$1" in
    -h|--help)
      usage
      exit 0
      ;;
    --org)
      if (( $# < 2 )); then
        echo "sentry.sh: --org requires a value" >&2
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
        echo "sentry.sh: --url requires a value" >&2
        exit 2
      fi
      [[ -n "$2" ]] && BASE="$2"
      shift 2
      ;;
    --url=*)
      val="${1#--url=}"
      [[ -n "$val" ]] && BASE="$val"
      shift
      ;;
    --max-pages)
      if (( $# < 2 )); then
        echo "sentry.sh: --max-pages requires a value" >&2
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
      echo "sentry.sh: unknown option: $1 (try --help)" >&2
      exit 2
      ;;
  esac
done

if [[ ! "$MAX_PAGES" =~ ^[0-9]+$ ]] || (( 10#$MAX_PAGES < 1 || 10#$MAX_PAGES > 10 )); then
  echo "sentry.sh: --max-pages must be an integer between 1 and 10" >&2
  exit 2
fi

if [[ -z "${SENTRY_TOKEN:-}" && -z "$ORG" ]]; then
  echo '{"unconfigured":true,"error":"Need SENTRY_TOKEN and SENTRY_ORG -- configure ~/.config/slopops/secrets.env (chmod 600) or omarchy bar set slopops sentryOrg <slug>","groups":[],"total":0}'
  exit 0
elif [[ -z "${SENTRY_TOKEN:-}" ]]; then
  echo '{"halfConfigured":true,"error":"No SENTRY_TOKEN -- add it to ~/.config/slopops/secrets.env (chmod 600)","groups":[],"total":0}'
  exit 0
elif [[ -z "$ORG" ]]; then
  echo '{"halfConfigured":true,"error":"No SENTRY_ORG -- set it in ~/.config/slopops/secrets.env or run: omarchy bar set slopops sentryOrg <slug>","groups":[],"total":0}'
  exit 0
fi

slopops_resolve_python
exec "$SLOPOPS_PYTHON" -B - "$DIR" "$ORG" "$BASE" "$MAX_PAGES" <<'PYEOF'
import collections
import json
import os
import re
import sys
import time
import urllib.parse

script_dir, org, base_raw, max_pages_str = sys.argv[1:5]
sys.path.insert(0, script_dir)
import _http

max_pages = int(max_pages_str)
token = os.environ.get("SENTRY_TOKEN", "")

HINTS = {
    401: "Sentry unauthorized (HTTP 401) -- check SENTRY_TOKEN in ~/.config/slopops/secrets.env",
    403: "Sentry forbidden (HTTP 403) -- check SENTRY_TOKEN scopes (project:read, event:read, org:read)",
    404: "Sentry org not found (HTTP 404) -- check SENTRY_ORG and sentryUrl",
}


def fail(msg, retry_after=None):
    out = {"error": msg, "groups": [], "total": 0}
    if retry_after is not None:
        out["retryAfter"] = retry_after
    print(json.dumps(out))
    raise SystemExit(0)


if not re.fullmatch(r"[A-Za-z0-9._-]+", org) or org in (".", ".."):
    fail("Invalid SENTRY_ORG slug -- must match [A-Za-z0-9._-]+")

try:
    base = _http.validate_base_url(base_raw, label="SENTRY_URL")
except _http.HttpError as e:
    fail(e.message)

org_enc = urllib.parse.quote(org, safe="")
base_endpoint = (
    f"{base}/api/0/organizations/{org_enc}/issues/"
    "?query=is%3Aunresolved&statsPeriod=24h&limit=100&sort=freq"
)


def extract_next_cursor(link_header):
    """Parse Sentry Link header, enforce exact origin match, and return cursor only."""
    if not link_header:
        return None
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
            return None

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
            return None
        cursor = cursors[0].strip()
        if not cursor or any(ord(c) <= 0x20 or ord(c) == 0x7F for c in cursor):
            raise _http.HttpError("Sentry pagination cursor is malformed")
        return cursor
    return None


deadline = time.monotonic() + 18.0
issues = []
seen_ids = set()
seen_cursors = set()
cursor = None
truncated = False

try:
    for page_idx in range(max_pages):
        url = base_endpoint
        if cursor is not None:
            url = f"{base_endpoint}&cursor={urllib.parse.quote(cursor, safe='')}"
        page, headers = _http.fetch_json(
            url, token=token, timeout=10.0, deadline=deadline, service="Sentry", status_hints=HINTS
        )
        if not isinstance(page, list):
            raise _http.HttpError("Sentry returned unexpected response format (expected issue list)")

        for item in page:
            if not isinstance(item, dict):
                continue
            dedup = item.get("id") or (item.get("permalink") or "", item.get("title") or "")
            if dedup in seen_ids:
                continue
            seen_ids.add(dedup)
            issues.append(item)

        link_header = ", ".join(headers.get_all("Link") or []) if headers else ""
        next_cursor = extract_next_cursor(link_header)
        if not next_cursor or next_cursor in seen_cursors:
            break
        if page_idx + 1 >= max_pages:
            truncated = True
            break
        seen_cursors.add(next_cursor)
        cursor = next_cursor
except _http.HttpError as e:
    fail(e.message, retry_after=e.retry_after)
except Exception as e:
    fail(_http.sanitize_error(f"Sentry fetch failed: {e}", (token,)))

groups = collections.OrderedDict()
total = 0
for i in issues:
    proj_obj = i.get("project")
    proj = (proj_obj.get("name") if isinstance(proj_obj, dict) else None) or "?"
    try:
        cnt = int(i.get("count") or 0)
    except (TypeError, ValueError):
        cnt = 0
    item = {
        "title": str(i.get("title") or i.get("culprit") or "unknown"),
        "count": cnt,
        "level": str(i.get("level") or ""),
        "url": str(i.get("permalink") or ""),
        "lastSeen": str(i.get("lastSeen") or ""),
        "culprit": str(i.get("culprit") or ""),
    }
    groups.setdefault(str(proj), []).append(item)
    total += cnt

out = {"groups": [{"project": k, "issues": v} for k, v in groups.items()], "total": total}
if truncated:
    out["truncated"] = True
print(json.dumps(out))
PYEOF
