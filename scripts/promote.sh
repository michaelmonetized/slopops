#!/usr/bin/env bash
# Promote a Sentry issue to a GitHub issue (with locking and deduplication).
# usage: promote.sh <owner/repo> <title> <url> <culprit> <level> <count>
set -u

usage() {
  cat <<'USAGE'
Usage: promote.sh <owner/repo> <title> <url> <culprit> <level> <count>

Promote a Sentry issue into a GitHub issue using `gh issue create`, with
per-(repo, url) file locking and exact-URL deduplication.

Options:
  -h, --help    Show this help and exit
USAGE
}

if (( $# > 0 )) && [[ "$1" == "-h" || "$1" == "--help" ]]; then
  usage
  exit 0
fi

if (( $# != 6 )); then
  echo "promote.sh: expected 6 arguments: <owner/repo> <title> <url> <culprit> <level> <count>" >&2
  exit 2
fi

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=_env.sh
source "$DIR/_env.sh"

slopops_resolve_python
exec "$SLOPOPS_PYTHON" -B - "$DIR" "$1" "$2" "$3" "$4" "$5" "$6" <<'PYEOF'
import fcntl
import hashlib
import json
import os
import re
import shutil
import stat
import subprocess
import sys
import time

script_dir, repo, title, url, culprit, level, count = sys.argv[1:8]
sys.path.insert(0, script_dir)
import _http

REPO_RE = re.compile(r"^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$")
URL_RE = re.compile(r'^https?://[^/\s"\x00-\x1f\x7f]+(?:[/?#][^\s"\x00-\x1f\x7f]*)?$')


def notify(headline, body):
    om_notify = shutil.which("omarchy-notification-send")
    if om_notify:
        try:
            r = subprocess.run(
                [om_notify, "--app-name", "Ops", headline, body],
                stdin=subprocess.DEVNULL,
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                timeout=5,
            )
            if r.returncode == 0:
                return
        except (OSError, subprocess.SubprocessError):
            pass
    ns = shutil.which("notify-send")
    if ns:
        try:
            subprocess.run(
                [ns, "-a", "Ops", "--", headline, body],
                stdin=subprocess.DEVNULL,
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                timeout=5,
            )
        except (OSError, subprocess.SubprocessError):
            pass


def die(msg, code=1, do_notify=True):
    print(f"promote.sh: {msg}", file=sys.stderr)
    if do_notify:
        notify("Promote failed", msg)
    raise SystemExit(code)


def one_line(val):
    return " ".join(str(val or "").replace("\r", " ").replace("\n", " ").split())


def fence_inline_code(val):
    s = one_line(val)
    if not s:
        return "`(unknown)`"
    runs = re.findall(r"`+", s)
    ticks = "`" * (max((len(r) for r in runs), default=0) + 1)
    if s.startswith("`") or s.endswith("`"):
        return f"{ticks} {s} {ticks}"
    return f"{ticks}{s}{ticks}"


repo = repo.strip()
title = one_line(title)
url = url.strip()
culprit = one_line(culprit)
level = one_line(level)
count = one_line(count)

if not REPO_RE.fullmatch(repo):
    die(f"invalid repository '{repo}' (expected owner/repo)", code=2)
if not title:
    die("title cannot be empty", code=2)
if not URL_RE.fullmatch(url):
    die("invalid Sentry URL (expected http(s):// URL without quotes or whitespace)", code=2)

gh_bin = shutil.which("gh")
if not gh_bin:
    die("gh CLI not found on PATH -- install GitHub CLI (gh)")


def get_state_dir():
    xdg = os.environ.get("XDG_STATE_HOME", "").strip()
    root = xdg if (xdg and os.path.isabs(xdg)) else os.path.join(os.path.expanduser("~"), ".local", "state")
    try:
        os.makedirs(root, exist_ok=True)
        sdir = os.path.join(root, "slopops")
        if not os.path.lexists(sdir):
            os.mkdir(sdir, 0o700)
        st = os.lstat(sdir)
        if not stat.S_ISDIR(st.st_mode) or st.st_uid != os.getuid():
            die(f"unsafe state directory: {sdir}")
        os.chmod(sdir, 0o700)
        return sdir
    except OSError as e:
        die(f"cannot prepare state directory: {e}")


def read_record(path):
    flags = os.O_RDONLY | getattr(os, "O_NOFOLLOW", 0)
    fd = -1
    try:
        fd = os.open(path, flags)
        st = os.fstat(fd)
        if not stat.S_ISREG(st.st_mode) or st.st_uid != os.getuid():
            return None
        with os.fdopen(fd, "r", encoding="utf-8") as f:
            fd = -1
            return json.load(f)
    except (OSError, ValueError):
        return None
    finally:
        if fd >= 0:
            try:
                os.close(fd)
            except OSError:
                pass


def write_record(path, obj):
    tmp = f"{path}.tmp.{os.getpid()}.{time.monotonic_ns()}"
    fd = -1
    try:
        fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_EXCL | getattr(os, "O_NOFOLLOW", 0), 0o600)
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            fd = -1
            json.dump(obj, f)
        os.replace(tmp, path)
    except OSError:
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


def gh_env():
    env = dict(os.environ)
    env["GH_PROMPT_DISABLED"] = "1"
    return env


def run_gh(args, input_text=None, timeout=15):
    try:
        return subprocess.run(
            [gh_bin, *args],
            input=input_text,
            stdin=subprocess.DEVNULL if input_text is None else None,
            capture_output=True,
            text=True,
            timeout=timeout,
            env=gh_env(),
        )
    except subprocess.TimeoutExpired:
        die("gh command timed out")
    except OSError as e:
        die(_http.sanitize_error(f"failed to run gh: {e}"))


state_dir = get_state_dir()
digest = hashlib.sha256(f"{repo}\0{url}".encode("utf-8")).hexdigest()[:32]
lock_path = os.path.join(state_dir, f"promote-{digest}.lock")
rec_path = os.path.join(state_dir, f"promote-{digest}.json")

lock_flags = os.O_RDWR | os.O_CREAT | getattr(os, "O_NOFOLLOW", 0)
try:
    lock_fd = os.open(lock_path, lock_flags, 0o600)
except OSError as e:
    die(f"could not open lock file: {e}")

try:
    os.fchmod(lock_fd, 0o600)
    fcntl.flock(lock_fd, fcntl.LOCK_EX)

    # 1. Check recent local promotion record (10 min TTL) to defeat GitHub search indexing lag.
    rec = read_record(rec_path)
    if (
        isinstance(rec, dict)
        and rec.get("repo") == repo
        and rec.get("url") == url
        and isinstance(rec.get("ts"), (int, float))
        and (time.time() - rec["ts"]) <= 600
    ):
        label = f"#{rec['number']}" if rec.get("number") else (rec.get("issueUrl") or "existing issue")
        msg = f"Already promoted ({label}) in {repo}"
        print(msg)
        notify("Sentry already promoted", msg)
        raise SystemExit(0)

    # 2. Check GitHub for an existing issue with the exact `- Sentry report: <url>` line.
    check = run_gh([
        "issue", "list",
        f"--repo={repo}",
        "--state=all",
        f'--search="{url}" in:body',
        "--json=number,url,body",
        "--limit=20",
    ], timeout=15)
    if check.returncode != 0:
        err_line = (check.stderr.strip().splitlines() or ["could not check existing issues"])[-1]
        die(_http.sanitize_error(f"dedup check failed for {repo}: {err_line}"))

    try:
        existing = json.loads(check.stdout or "[]")
    except ValueError:
        die(f"dedup check returned invalid JSON for {repo}")
    if not isinstance(existing, list):
        die(f"dedup check returned unexpected response for {repo}")

    exact_line = f"- Sentry report: {url}"
    for issue in existing:
        if not isinstance(issue, dict):
            continue
        body_lines = [ln.strip() for ln in str(issue.get("body") or "").splitlines()]
        if exact_line in body_lines:
            num = issue.get("number")
            issue_url = issue.get("url") or ""
            label = f"#{num}" if num else (issue_url or "existing issue")
            write_record(rec_path, {"repo": repo, "url": url, "number": num, "issueUrl": issue_url, "ts": time.time()})
            msg = f"Already promoted ({label}) in {repo}"
            print(msg)
            notify("Sentry already promoted", msg)
            raise SystemExit(0)

    # 3. Create GitHub issue with body passed over stdin.
    body_text = "\n\n".join([
        "**Sentry > GitHub**",
        f"- Events: **{count}**",
        f"- Level: {level}",
        f"- Culprit: {fence_inline_code(culprit)}",
        exact_line,
    ]) + "\n"

    created = run_gh(
        ["issue", "create", f"--repo={repo}", f"--title={title}", "--body-file", "-"],
        input_text=body_text,
        timeout=20,
    )
    if created.returncode != 0:
        err_line = (created.stderr.strip().splitlines() or ["check gh auth / repo"])[-1]
        die(_http.sanitize_error(f"could not create issue in {repo}: {err_line}"))

    created_url = (created.stdout.strip().splitlines() or [""])[-1].strip()
    m_num = re.search(r"/issues/(\d+)$", created_url)
    num = int(m_num.group(1)) if m_num else None

    write_record(rec_path, {"repo": repo, "url": url, "number": num, "issueUrl": created_url, "ts": time.time()})

    msg = f"Issue created in {repo}" + (f": {created_url}" if created_url else "")
    print(msg)
    notify("Sentry promoted", msg)
finally:
    try:
        fcntl.flock(lock_fd, fcntl.LOCK_UN)
    except OSError:
        pass
    os.close(lock_fd)
PYEOF
