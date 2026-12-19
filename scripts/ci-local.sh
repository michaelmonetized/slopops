#!/usr/bin/env bash
# Local CI verification suite for SlopOps (R2 fail-closed).
# Runs symlink, Bash/Python syntax, Omarchy plugin manifest, Qt6 QML syntax,
# unittest (including Node and headless Quickshell when available), and fail-closed gitleaks checks.
set -euo pipefail

unset CDPATH GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR \
  GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_PREFIX \
  GIT_EXTERNAL_DIFF GIT_CONFIG_PARAMETERS GIT_CONFIG_COUNT \
  GIT_NAMESPACE GIT_GRAFT_FILE GIT_SHALLOW_FILE \
  GITLEAKS_CONFIG GITLEAKS_CONFIG_TOML \
  PYTHONPATH PYTHONSTARTUP PYTHONUSERBASE
for _git_cfg_var in "${!GIT_CONFIG_KEY_@}" "${!GIT_CONFIG_VALUE_@}"; do
  unset "$_git_cfg_var"
done
unset _git_cfg_var

export PYTHONDONTWRITEBYTECODE=1

usage() {
  cat <<'USAGE'
Usage: ./scripts/ci-local.sh [options]

Run the full local CI verification suite for SlopOps.
Secret scanning with gitleaks fails closed by default unless explicitly skipped
outside --strict / *_REQUIRE_GITLEAKS=1 mode.

Options:
  --strict                Require optional tools (omarchy, Qt6 qmllint, node,
                          quickshell + Omarchy shell) and forbid --skip-gitleaks
  --skip-gitleaks         Skip the gitleaks secret scan stage (forbidden under --strict)
  --check-tag <tag>       Verify <tag> matches v<manifest.json version>
  -h, --help              Show this help and exit

Environment overrides:
  SLOPOPS_CI_REPO_DIR           Override target repository root directory
  SLOPOPS_CI_STRICT=1           Equivalent to --strict (0|1)
  SLOPOPS_CI_SKIP_GITLEAKS=1    Equivalent to --skip-gitleaks (0|1; forbidden under --strict)
  SLOPOPS_CI_CHECK_TAG=<tag>    Equivalent to --check-tag <tag>
  SLOPOPS_REQUIRE_OMARCHY=1     Require `omarchy plugin validate` (0|1)
  SLOPOPS_REQUIRE_QMLLINT=1     Require Qt6 `qmllint` (0|1)
  SLOPOPS_REQUIRE_NODE=1        Require Node.js `lib.js` unit tests (0|1)
  SLOPOPS_REQUIRE_QUICKSHELL=1  Require headless Quickshell runtime test (0|1)
  SLOPOPS_REQUIRE_GITLEAKS=1    Forbid --skip-gitleaks even outside --strict (0|1)
  SLOPOPS_SHELLCHECK_STRICT=1   Fail on `shellcheck` warnings when installed (0|1)

Exit codes:
  0  All enabled CI stages passed
  1  A CI stage or validation check failed
  2  Invalid CLI usage or options
USAGE
}

die() {
  printf 'ERROR [ci-local]: %s\n' "$*" >&2
  exit 1
}

die_usage() {
  printf 'ERROR [ci-local]: %s\n' "$*" >&2
  exit 2
}

warn() {
  printf 'WARN [ci-local]: %s\n' "$*" >&2
}

parse_bool_env() {
  local name="$1" raw="${2:-}" out_var="$3"
  case "$raw" in
    ""|0) printf -v "$out_var" '%s' "0" ;;
    1) printf -v "$out_var" '%s' "1" ;;
    *) die "$name must be 0 or 1 (got '$raw')" ;;
  esac
}

bootstrap_path() {
  local new_path="" entry
  local -a preferred=()
  if [[ -n "${HOME:-}" && -d "$HOME" ]]; then
    preferred=(
      "$HOME/.local/bin"
      "$HOME/.vite-plus/bin"
      "$HOME/.bun/bin"
      "$HOME/.cargo/bin"
      "$HOME/.local/share/pnpm"
      "$HOME/.local/share/mise/shims"
    )
  fi
  if (( ${#preferred[@]} > 0 )); then
    for entry in "${preferred[@]}"; do
      if [[ -d "$entry" ]]; then
        case ":${new_path}:" in
          *":$entry:"*) ;;
          *) new_path="${new_path:+$new_path:}$entry" ;;
        esac
      fi
    done
  fi
  local -a old_entries=()
  IFS=':' read -r -a old_entries <<< "${PATH:-}"
  for entry in "${old_entries[@]}"; do
    [[ -n "$entry" ]] || continue
    case ":${new_path}:" in
      *":$entry:"*) ;;
      *) new_path="${new_path:+$new_path:}$entry" ;;
    esac
  done
  export PATH="$new_path"
}

# Parse CLI args before validating ambient env vars so --help always exits 0.
CLI_STRICT=0
CLI_SKIP_GITLEAKS=0
CHECK_TAG=""
CHECK_TAG_SET=0

while (( $# > 0 )); do
  case "$1" in
    -h|--help)
      usage
      exit 0
      ;;
    --strict)
      CLI_STRICT=1
      shift
      ;;
    --skip-gitleaks)
      CLI_SKIP_GITLEAKS=1
      shift
      ;;
    --check-tag)
      (( $# >= 2 )) || die_usage "--check-tag requires a value"
      CHECK_TAG="$2"
      CHECK_TAG_SET=1
      shift 2
      ;;
    --check-tag=*)
      CHECK_TAG="${1#--check-tag=}"
      CHECK_TAG_SET=1
      shift
      ;;
    *)
      die_usage "unknown option: $1 (try --help)"
      ;;
  esac
done

if (( CHECK_TAG_SET == 0 )); then
  if [[ -n "${SLOPOPS_CI_CHECK_TAG+x}" && -n "${SLOPOPS_CI_CHECK_TAG}" ]]; then
    CHECK_TAG="$SLOPOPS_CI_CHECK_TAG"
    CHECK_TAG_SET=1
  elif [[ -n "${FLEET_CI_CHECK_TAG+x}" && -n "${FLEET_CI_CHECK_TAG}" ]]; then
    CHECK_TAG="$FLEET_CI_CHECK_TAG"
    CHECK_TAG_SET=1
  fi
fi

if (( CHECK_TAG_SET == 1 )); then
  if [[ -z "$CHECK_TAG" || "$CHECK_TAG" == -* || ! "$CHECK_TAG" =~ ^v?[A-Za-z0-9][A-Za-z0-9._+-]*$ ]]; then
    die_usage "invalid tag for --check-tag: '$CHECK_TAG'"
  fi
fi

e_slop_strict=0; e_fleet_strict=0
e_slop_skip=0; e_fleet_skip=0
e_slop_omarchy=0; e_fleet_omarchy=0
e_slop_qml=0; e_fleet_qml=0
e_slop_node=0; e_fleet_node=0
e_slop_qs=0; e_fleet_qs=0
e_slop_gl=0; e_fleet_gl=0
e_slop_sc=0; e_fleet_sc=0

parse_bool_env "SLOPOPS_CI_STRICT" "${SLOPOPS_CI_STRICT:-}" e_slop_strict
parse_bool_env "FLEET_CI_STRICT" "${FLEET_CI_STRICT:-}" e_fleet_strict
parse_bool_env "SLOPOPS_CI_SKIP_GITLEAKS" "${SLOPOPS_CI_SKIP_GITLEAKS:-}" e_slop_skip
parse_bool_env "FLEET_CI_SKIP_GITLEAKS" "${FLEET_CI_SKIP_GITLEAKS:-}" e_fleet_skip
parse_bool_env "SLOPOPS_REQUIRE_OMARCHY" "${SLOPOPS_REQUIRE_OMARCHY:-}" e_slop_omarchy
parse_bool_env "FLEET_CI_REQUIRE_OMARCHY" "${FLEET_CI_REQUIRE_OMARCHY:-}" e_fleet_omarchy
parse_bool_env "SLOPOPS_REQUIRE_QMLLINT" "${SLOPOPS_REQUIRE_QMLLINT:-}" e_slop_qml
parse_bool_env "FLEET_CI_REQUIRE_QMLLINT" "${FLEET_CI_REQUIRE_QMLLINT:-}" e_fleet_qml
parse_bool_env "SLOPOPS_REQUIRE_NODE" "${SLOPOPS_REQUIRE_NODE:-}" e_slop_node
parse_bool_env "FLEET_CI_REQUIRE_NODE" "${FLEET_CI_REQUIRE_NODE:-}" e_fleet_node
parse_bool_env "SLOPOPS_REQUIRE_QUICKSHELL" "${SLOPOPS_REQUIRE_QUICKSHELL:-}" e_slop_qs
parse_bool_env "FLEET_CI_REQUIRE_QUICKSHELL" "${FLEET_CI_REQUIRE_QUICKSHELL:-}" e_fleet_qs
parse_bool_env "SLOPOPS_REQUIRE_GITLEAKS" "${SLOPOPS_REQUIRE_GITLEAKS:-}" e_slop_gl
parse_bool_env "FLEET_CI_REQUIRE_GITLEAKS" "${FLEET_CI_REQUIRE_GITLEAKS:-}" e_fleet_gl
parse_bool_env "SLOPOPS_SHELLCHECK_STRICT" "${SLOPOPS_SHELLCHECK_STRICT:-}" e_slop_sc
parse_bool_env "FLEET_CI_SHELLCHECK_STRICT" "${FLEET_CI_SHELLCHECK_STRICT:-}" e_fleet_sc

STRICT=0
SKIP_GITLEAKS=0
if (( CLI_STRICT == 1 || e_slop_strict == 1 || e_fleet_strict == 1 )); then STRICT=1; fi
if (( CLI_SKIP_GITLEAKS == 1 || e_slop_skip == 1 || e_fleet_skip == 1 )); then SKIP_GITLEAKS=1; fi

REQ_OMARCHY="$STRICT"
REQ_QMLLINT="$STRICT"
REQ_NODE="$STRICT"
REQ_QUICKSHELL="$STRICT"
REQ_GITLEAKS="$STRICT"
SHELLCHECK_STRICT=0

if (( e_slop_omarchy == 1 || e_fleet_omarchy == 1 )); then REQ_OMARCHY=1; fi
if (( e_slop_qml == 1 || e_fleet_qml == 1 )); then REQ_QMLLINT=1; fi
if (( e_slop_node == 1 || e_fleet_node == 1 )); then REQ_NODE=1; fi
if (( e_slop_qs == 1 || e_fleet_qs == 1 )); then REQ_QUICKSHELL=1; fi
if (( e_slop_gl == 1 || e_fleet_gl == 1 )); then REQ_GITLEAKS=1; fi
if (( e_slop_sc == 1 || e_fleet_sc == 1 )); then SHELLCHECK_STRICT=1; fi

if (( SKIP_GITLEAKS == 1 && (STRICT == 1 || REQ_GITLEAKS == 1) )); then
  die "Refusing --skip-gitleaks / SLOPOPS_CI_SKIP_GITLEAKS=1 / FLEET_CI_SKIP_GITLEAKS=1 when --strict or *_REQUIRE_GITLEAKS=1 is active"
fi

# Unified cleanup traps initialized before creating any temporary directories.
CI_TMPDIR=""
TMP_WORK=""
CLEANUP_DONE=0
safe_rm_dir() {
  local d="$1"
  if [[ -n "$d" && "$d" != "/" && ! -L "$d" && -d "$d" ]]; then
    find "$d" -type d ! -perm -u+w -exec chmod u+w -- {} + 2>/dev/null || true
    rm -rf -- "$d"
  fi
}
cleanup() {
  local rc=$?
  if (( CLEANUP_DONE == 1 )); then
    return "$rc"
  fi
  CLEANUP_DONE=1
  set +e
  safe_rm_dir "${TMP_WORK:-}"
  safe_rm_dir "${CI_TMPDIR:-}"
  return "$rc"
}
on_signal() {
  local sig_rc="$1"
  trap - INT TERM HUP
  cleanup
  exit "$sig_rc"
}
trap cleanup EXIT
trap 'on_signal 130' INT
trap 'on_signal 143' TERM
trap 'on_signal 129' HUP

bootstrap_path

command -v python3 >/dev/null 2>&1 || die "python3 is required"

# Validate path via Python (zero realpath/cp PATH dependency).
# mode=tmpdir: require absolute, non-'/', no '..' segment, zero symlink components, existing dir.
# mode=dir:    require non-empty, non-'/', target itself not a symlink, existing dir, canonical != '/'.
validate_dir_py() {
  local mode="$1" raw="$2" label="$3"
  python3 -I -B - "$mode" "$raw" "$label" <<'PY'
import os
import stat
import sys

mode, raw, label = sys.argv[1], sys.argv[2], sys.argv[3]
if not raw:
    sys.stderr.write(f"ERROR [ci-local]: {label} is empty\n")
    sys.exit(1)

trimmed = raw.rstrip("/") if raw != "/" else "/"
if trimmed == "/":
    sys.stderr.write(f"ERROR [ci-local]: refusing root directory as {label}\n")
    sys.exit(1)

if mode == "tmpdir":
    if not os.path.isabs(trimmed):
        sys.stderr.write(f"ERROR [ci-local]: {label} must be an absolute path: {raw}\n")
        sys.exit(1)
    parts = [p for p in trimmed.split("/") if p]
    if ".." in parts:
        sys.stderr.write(f"ERROR [ci-local]: refusing '..' component in {label}: {raw}\n")
        sys.exit(1)
    cur = ""
    for part in parts:
        cur = f"{cur}/{part}"
        try:
            st = os.lstat(cur)
        except OSError as exc:
            sys.stderr.write(f"ERROR [ci-local]: {label} path inaccessible ({cur}): {exc}\n")
            sys.exit(1)
        if stat.S_ISLNK(st.st_mode):
            sys.stderr.write(f"ERROR [ci-local]: refusing symlinked {label} or symlink component: {raw} ({cur})\n")
            sys.exit(1)
    if not stat.S_ISDIR(st.st_mode):
        sys.stderr.write(f"ERROR [ci-local]: {label} is not a directory: {raw}\n")
        sys.exit(1)
    canon = os.path.realpath(trimmed, strict=True)
    norm = os.path.normpath(trimmed)
    if canon != norm or canon == "/":
        sys.stderr.write(f"ERROR [ci-local]: refusing {label} resolving through symlink or root: {raw} -> {canon}\n")
        sys.exit(1)
    sys.stdout.write(canon)
elif mode == "dir":
    try:
        st = os.lstat(trimmed)
    except OSError as exc:
        sys.stderr.write(f"ERROR [ci-local]: {label} does not exist: {raw} ({exc})\n")
        sys.exit(1)
    if stat.S_ISLNK(st.st_mode):
        sys.stderr.write(f"ERROR [ci-local]: refusing symlink {label}: {raw}\n")
        sys.exit(1)
    if not stat.S_ISDIR(st.st_mode):
        sys.stderr.write(f"ERROR [ci-local]: {label} is not a directory: {raw}\n")
        sys.exit(1)
    canon = os.path.realpath(trimmed, strict=True)
    if canon == "/":
        sys.stderr.write(f"ERROR [ci-local]: refusing root directory as {label}\n")
        sys.exit(1)
    sys.stdout.write(canon)
else:
    sys.stderr.write(f"ERROR [ci-local]: unknown validation mode: {mode}\n")
    sys.exit(1)
PY
}

# Validate TMPDIR BEFORE changing directory: reject symlinks (direct or ancestor),
# relative paths, '..', and '/'. Allow valid non-symlink dirs (including outside $HOME).
if [[ -n "${TMPDIR:-}" ]]; then
  tmp_canon="$(validate_dir_py tmpdir "$TMPDIR" "TMPDIR")"
  export TMPDIR="$tmp_canon"
else
  CANON_HOME="$(validate_dir_py dir "${HOME:-}" "HOME")"
  cache_dir="$CANON_HOME/.cache"
  [[ ! -L "$cache_dir" ]] || die "Refusing symlinked cache directory: $cache_dir"
  if [[ -e "$cache_dir" && ! -d "$cache_dir" ]]; then
    die "Cache path exists and is not a directory: $cache_dir"
  fi
  mkdir -p -- "$cache_dir"
  [[ -d "$cache_dir" && ! -L "$cache_dir" ]] || die "Cache path is not a regular directory: $cache_dir"
  old_umask="$(umask)"
  umask 077
  CI_TMPDIR="$(mktemp -d -- "$cache_dir/slopops-ci.XXXXXX")"
  umask "$old_umask"
  [[ -d "$CI_TMPDIR" && ! -L "$CI_TMPDIR" ]] || die "Failed to create private temporary directory"
  export TMPDIR="$CI_TMPDIR"
fi
export TMP="$TMPDIR"
export TEMP="$TMPDIR"

old_umask="$(umask)"
umask 077
TMP_WORK="$(mktemp -d -- "$TMPDIR/slopops-work.XXXXXX")"
PYCACHE_DIR="$TMP_WORK/pycache"
EMPTY_IGNORE="$TMP_WORK/empty-ignore"
mkdir -p -m 700 -- "$PYCACHE_DIR" "$TMP_WORK/tmp" "$TMP_WORK/wt-scan"
: > "$EMPTY_IGNORE"
umask "$old_umask"

SCRIPT_SOURCE="${BASH_SOURCE[0]}"
[[ -f "$SCRIPT_SOURCE" && ! -L "$SCRIPT_SOURCE" ]] || die "Refusing missing or symlinked script path: $SCRIPT_SOURCE"
SCRIPT_PARENT="$(dirname -- "$SCRIPT_SOURCE")"
[[ -d "$SCRIPT_PARENT" && ! -L "$SCRIPT_PARENT" ]] || die "Refusing symlinked script directory: $SCRIPT_PARENT"
SCRIPT_DIR="$(validate_dir_py dir "$SCRIPT_PARENT" "script directory")"
SCRIPT_REPO_DIR="$(validate_dir_py dir "$SCRIPT_DIR/.." "script repository directory")"

RAW_REPO_DIR="${SLOPOPS_CI_REPO_DIR:-${FLEET_CI_REPO_DIR:-$SCRIPT_REPO_DIR}}"
REPO_DIR="$(validate_dir_py dir "$RAW_REPO_DIR" "repository directory")"

if [[ "${_SLOPOPS_CI_ACTIVE_REPO:-}" == "$REPO_DIR" ]]; then
  die "refusing nested recursive invocation on $REPO_DIR"
fi
export _SLOPOPS_CI_ACTIVE_REPO="$REPO_DIR"

cd -- "$REPO_DIR"

IN_GIT_REPO=0
detect_git_repo() {
  IN_GIT_REPO=0
  if [[ -e "$REPO_DIR/.git" || -L "$REPO_DIR/.git" ]]; then
    [[ ! -L "$REPO_DIR/.git" ]] || die "Refusing symlinked .git in repository root: $REPO_DIR/.git"
    command -v git >/dev/null 2>&1 || die "Repository contains .git but git is not found on PATH"
    local git_top canon_top
    git_top="$(git rev-parse --show-toplevel)" || die "Failed to inspect git repository at $REPO_DIR"
    canon_top="$(validate_dir_py dir "$git_top" "git toplevel")"
    [[ "$canon_top" == "$REPO_DIR" ]] || die "git toplevel ($canon_top) does not match repository root ($REPO_DIR)"
    IN_GIT_REPO=1
  fi
}
detect_git_repo

stages_run=0
run_stage() {
  local label="$1"
  shift
  local start_s="$SECONDS"
  printf '\n=== [ci-local] %s ===\n' "$label"
  "$@"
  local elapsed=$((SECONDS - start_s))
  printf -- '--- [ci-local] %s OK (%ds) ---\n' "$label" "$elapsed"
  stages_run=$((stages_run + 1))
}

discover_files() {
  local kind="$1"
  local out_file="$2"
  python3 -I -B - "$kind" "$IN_GIT_REPO" "$out_file" <<'PY'
import os
import subprocess
import sys

kind = sys.argv[1]
in_git = sys.argv[2] == "1"
out_file = sys.argv[3]
skip_dirs = {".git", "dist", "node_modules", "target", ".venv", "__pycache__"}

candidates = []
if in_git:
    proc = subprocess.run(
        ["git", "ls-files", "-z", "--cached", "--others", "--exclude-standard"],
        capture_output=True,
        check=True,
    )
    for raw in proc.stdout.split(b"\0"):
        if not raw:
            continue
        rel = os.fsdecode(raw)
        parts = rel.split(os.sep)
        if any(p in skip_dirs for p in parts[:-1]):
            continue
        candidates.append(rel if rel.startswith("./") else "./" + rel)
else:
    for root, dirs, files in os.walk("."):
        dirs[:] = [d for d in sorted(dirs) if d not in skip_dirs]
        for name in sorted(files):
            rel = os.path.join(root, name)
            candidates.append(rel if rel.startswith("./") else "./" + rel)

found = []
for path in sorted(set(candidates)):
    if os.path.islink(path) or not os.path.isfile(path):
        continue
    base = os.path.basename(path)
    if kind == "bash":
        if base.endswith(".sh"):
            found.append(path)
            continue
        try:
            with open(path, "rb") as f:
                first = f.readline(128)
        except OSError:
            continue
        if first.startswith(b"#!") and b"bash" in first:
            found.append(path)
    elif kind == "python":
        if base.endswith(".py"):
            found.append(path)
            continue
        try:
            with open(path, "rb") as f:
                first = f.readline(128)
        except OSError:
            continue
        if first.startswith(b"#!") and b"python3" in first:
            found.append(path)
    elif kind == "qml":
        if base.endswith(".qml"):
            found.append(path)
    else:
        raise ValueError(f"Unknown discovery kind: {kind}")

with open(out_file, "wb") as out:
    for p in found:
        out.write(os.fsencode(p) + b"\0")
PY
}

find_qt6_qmllint() {
  local cand ver
  local -a candidates=()
  for name in qmllint-qt6 qmllint6; do
    if cand="$(command -v "$name" 2>/dev/null)"; then
      candidates+=("$cand")
    fi
  done
  for fixed in /usr/lib/qt6/bin/qmllint /usr/lib64/qt6/bin/qmllint; do
    if [[ -x "$fixed" ]]; then
      candidates+=("$fixed")
    fi
  done
  if cand="$(command -v qmllint 2>/dev/null)"; then
    candidates+=("$cand")
  fi

  for cand in "${candidates[@]}"; do
    [[ -x "$cand" ]] || continue
    ver="$("$cand" --version 2>&1 || true)"
    if [[ "$ver" =~ qmllint[[:space:]]+([6-9]|[1-9][0-9]+)\. ]]; then
      printf '%s\n' "$cand"
      return 0
    fi
  done
  return 1
}

find_omarchy_shell_dir() {
  local base
  for base in "${OMARCHY_PATH:-}" "$HOME/omarchy" "$HOME/.local/share/omarchy" "/usr/share/omarchy"; do
    [[ -n "$base" ]] || continue
    if [[ -d "$base/shell" ]]; then
      printf '%s\n' "$base/shell"
      return 0
    fi
  done
  return 1
}

# Stage 1 (optional, fail-fast): verify release tag matches manifest.json version
if (( CHECK_TAG_SET == 1 )); then
  check_tag_version() {
    python3 -I -B - "$CHECK_TAG" <<'PY'
import json
import os
import sys

tag = sys.argv[1]
manifest_path = "manifest.json"
if not os.path.isfile(manifest_path) or os.path.islink(manifest_path):
    sys.stderr.write("manifest.json missing or symlink\n")
    sys.exit(1)
with open(manifest_path, "r", encoding="utf-8") as f:
    data = json.load(f)
version = data.get("version")
if not isinstance(version, str) or not version.strip():
    sys.stderr.write(f"manifest.json version must be a non-empty string (got {version!r})\n")
    sys.exit(1)
expected = f"v{version}"
if tag != expected:
    sys.stderr.write(f"Tag {tag!r} does not match manifest.json version {expected!r}\n")
    sys.exit(1)
print(f"Verified tag {tag} matches manifest.json version {version}")
PY
  }
  run_stage "check tag ($CHECK_TAG) vs manifest.json" check_tag_version
fi

# Stage 2: verify zero symlinks in repository (outside ./.git)
check_zero_symlinks() {
  local links
  links="$(find . -path './.git' -prune -o -type l -print)"
  if [[ -n "$links" ]]; then
    printf 'Symlinks are forbidden in Omarchy plugin repositories:\n%s\n' "$links" >&2
    return 1
  fi
  printf 'Zero symlinks found.\n'
}
run_stage "zero symlinks" check_zero_symlinks

# Stage 3: Bash syntax checks (+ optional shellcheck)
discover_files bash "$TMP_WORK/bash.lst"
declare -a sh_files=()
mapfile -d '' sh_files < "$TMP_WORK/bash.lst"
(( ${#sh_files[@]} > 0 )) || die "No Bash scripts found in $REPO_DIR"

check_bash_syntax() {
  local f
  for f in "${sh_files[@]}"; do
    printf 'bash -n -- %s\n' "$f"
    bash -n -- "$f"
  done
}
run_stage "bash -n (${#sh_files[@]} scripts)" check_bash_syntax

if command -v shellcheck >/dev/null 2>&1; then
  if (( SHELLCHECK_STRICT == 1 )); then
    run_stage "shellcheck (strict, ${#sh_files[@]} scripts)" shellcheck -- "${sh_files[@]}"
  else
    run_stage "shellcheck (advisory, ${#sh_files[@]} scripts)" bash -c 'shellcheck -- "$@" || true' _ "${sh_files[@]}"
  fi
fi

# Stage 4: Python syntax checks (no bytecode written into repo)
discover_files python "$TMP_WORK/python.lst"
declare -a py_files=()
mapfile -d '' py_files < "$TMP_WORK/python.lst"
(( ${#py_files[@]} > 0 )) || die "No Python scripts found in $REPO_DIR"

check_python_syntax() {
  printf 'py_compile (%d files): %s\n' "${#py_files[@]}" "${py_files[*]}"
  PYTHONPYCACHEPREFIX="$PYCACHE_DIR" python3 -B -m py_compile "${py_files[@]}"
}
run_stage "python3 py_compile (${#py_files[@]} files)" check_python_syntax

# Stage 5: Omarchy plugin manifest validation (when omarchy CLI is installed)
if command -v omarchy >/dev/null 2>&1; then
  run_stage "omarchy plugin validate" omarchy plugin validate "$REPO_DIR"
elif (( REQ_OMARCHY == 1 )); then
  die "omarchy CLI not found on PATH (required by --strict / SLOPOPS_REQUIRE_OMARCHY=1)"
else
  warn "omarchy CLI not installed; skipping 'omarchy plugin validate'"
fi

# Stage 6: Qt6 QML syntax lint (when Qt6 qmllint is installed)
discover_files qml "$TMP_WORK/qml.lst"
declare -a qml_files=()
mapfile -d '' qml_files < "$TMP_WORK/qml.lst"
(( ${#qml_files[@]} > 0 )) || die "No QML files found in $REPO_DIR"

if QMLLINT_BIN="$(find_qt6_qmllint)"; then
  run_qt6_qmllint() {
    local help_text
    help_text="$("$QMLLINT_BIN" --help 2>&1 || true)"
    local -a qml_flags=()
    if grep -q -- '--ignore-settings' <<<"$help_text"; then
      qml_flags+=(--ignore-settings)
    fi
    if grep -q -- '--only-explicit-categories' <<<"$help_text" \
      && grep -Eq -- '--syntax[[:space:]]' <<<"$help_text"; then
      qml_flags+=(--only-explicit-categories --syntax error)
      if grep -Eq -- '--syntax\.duplicate-ids[[:space:]]' <<<"$help_text"; then
        qml_flags+=(--syntax.duplicate-ids error)
      fi
    else
      if grep -q -- '--max-warnings' <<<"$help_text"; then
        qml_flags+=(-W -1)
      fi
      local cat
      for cat in import unqualified missing-property missing-type unresolved-type unused-imports \
        block-scope-var-declaration var-used-before-declaration signal-handler-parameters attached-property-reuse; do
        if grep -Eq -- "--${cat}[[:space:]]" <<<"$help_text"; then
          qml_flags+=("--${cat}" disable)
        fi
      done
    fi
    printf '%s %s -- %s\n' "$QMLLINT_BIN" "${qml_flags[*]:-}" "${qml_files[*]}"
    "$QMLLINT_BIN" "${qml_flags[@]}" -- "${qml_files[@]}"
  }
  run_stage "Qt6 qmllint (${#qml_files[@]} QML files)" run_qt6_qmllint
elif (( REQ_QMLLINT == 1 )); then
  die "Qt6 qmllint not found (required by --strict / SLOPOPS_REQUIRE_QMLLINT=1)"
else
  warn "Qt6 qmllint not installed; skipping QML syntax lint"
fi

# Stage 7: Python unittest suite (auto-enforcing Node & headless Quickshell when available)
[[ ! -L tests ]] || die "Refusing symlinked tests directory in $REPO_DIR"
[[ -d tests ]] && [[ -n "$(find tests -maxdepth 3 -type f -name 'test_*.py' -print -quit)" ]] \
  || die "No tests/test_*.py suite found in $REPO_DIR"

run_req_node="$REQ_NODE"
if (( run_req_node == 0 )) && command -v node >/dev/null 2>&1; then
  run_req_node=1
fi
run_req_quickshell="$REQ_QUICKSHELL"
if (( run_req_quickshell == 0 )) && command -v quickshell >/dev/null 2>&1 && find_omarchy_shell_dir >/dev/null 2>&1; then
  run_req_quickshell=1
fi

run_unittests() {
  printf 'unittest env: SLOPOPS_REQUIRE_NODE=%s SLOPOPS_REQUIRE_QUICKSHELL=%s\n' \
    "$run_req_node" "$run_req_quickshell"
  PYTHONDONTWRITEBYTECODE=1 \
    SLOPOPS_REQUIRE_NODE="$run_req_node" \
    SLOPOPS_REQUIRE_QUICKSHELL="$run_req_quickshell" \
    python3 -B -m unittest discover -s tests -v
}
run_stage "python3 unittest suite" run_unittests

# Stage 8: Fail-closed secret scan (gitleaks with symlink-safe copy_for_scan staging)
check_no_gitleaks_overrides() {
  local p
  for p in .gitleaks.toml .gitleaksignore; do
    if [[ -e "$p" || -L "$p" ]]; then
      printf 'Unexpected gitleaks override file in repository root: %s\n' "$p" >&2
      return 1
    fi
  done
  local nested
  nested="$(find . \( -type d \( -name '.git' -o -path './target' -o -name 'node_modules' -o -name '.next' -o -name '.turbo' -o -name '.venv' \) -prune \) \
    -o \( -name '.gitleaks.toml' -o -name '.gitleaksignore' \) -print)"
  if [[ -n "$nested" ]]; then
    printf 'Unexpected gitleaks override file in repository:\n%s\n' "$nested" >&2
    return 1
  fi
  printf 'No gitleaks override files found.\n'
}

# Stage regular, non-symlink files into $TMP_WORK/wt-scan via O_NOFOLLOW (zero TOCTOU, zero cp/realpath dependency).
copy_for_scan_batch() {
  local tracked_list="$1"
  local untracked_list="$2"
  python3 -I -B - "$REPO_DIR" "$TMP_WORK/wt-scan" "$tracked_list" "$untracked_list" <<'PY'
import os
import shutil
import stat
import sys

repo_dir, scan_dir, tracked_path, untracked_path = sys.argv[1:5]
repo_prefix = repo_dir + os.sep
heavy_names = {".git", "node_modules", ".next", ".turbo", ".venv"}
override_names = {".gitleaks.toml", ".gitleaksignore"}


def read_nul_paths(path):
    if not path:
        return []
    with open(path, "rb") as f:
        raw = f.read()
    out = []
    for item in raw.split(b"\0"):
        if not item:
            continue
        rel = os.fsdecode(item)
        while rel.startswith("./"):
            rel = rel[2:]
        if rel:
            out.append(rel)
    return out


def is_heavy_untracked(parts):
    if parts[0] == "target" and len(parts) > 1:
        return True
    return any(p in heavy_names for p in parts[:-1])


def stage_one(rel):
    if not rel or rel.startswith("/") or rel == ".":
        sys.stderr.write(f"ERROR [ci-local]: refusing unsafe relative path during secret scan: {rel}\n")
        sys.exit(1)
    parts = rel.split("/")
    if any(p in ("", ".", "..") for p in parts):
        sys.stderr.write(f"ERROR [ci-local]: refusing unsafe path component during secret scan: {rel}\n")
        sys.exit(1)
    if parts[-1] in override_names:
        sys.stderr.write(f"ERROR [ci-local]: refusing gitleaks override file during secret scan: {rel}\n")
        sys.exit(1)

    # Reject any symlinked ancestor directory (even intra-repo).
    cur = repo_dir
    for comp in parts[:-1]:
        cur = os.path.join(cur, comp)
        try:
            st_dir = os.lstat(cur)
        except OSError as exc:
            sys.stderr.write(f"ERROR [ci-local]: failed to lstat parent {cur} during secret scan: {exc}\n")
            sys.exit(1)
        if stat.S_ISLNK(st_dir.st_mode):
            sys.stderr.write(f"ERROR [ci-local]: refusing file under symlinked directory during secret scan: {rel}\n")
            sys.exit(1)
        if not stat.S_ISDIR(st_dir.st_mode):
            return False

    full = os.path.join(repo_dir, *parts)
    try:
        st_leaf = os.lstat(full)
    except OSError:
        return False
    if stat.S_ISLNK(st_leaf.st_mode) or not stat.S_ISREG(st_leaf.st_mode):
        return False

    canon = os.path.realpath(full, strict=True)
    if canon != os.path.normpath(full) or not canon.startswith(repo_prefix):
        sys.stderr.write(f"ERROR [ci-local]: refusing file resolving outside repo or via symlink: {rel} -> {canon}\n")
        sys.exit(1)

    dest = os.path.join(scan_dir, *parts)
    os.makedirs(os.path.dirname(dest), exist_ok=True)
    flags = os.O_RDONLY | getattr(os, "O_NOFOLLOW", 0)
    fd = os.open(full, flags)
    try:
        st_fd = os.fstat(fd)
        if not stat.S_ISREG(st_fd.st_mode):
            sys.stderr.write(f"ERROR [ci-local]: refusing non-regular file during secret scan: {rel}\n")
            sys.exit(1)
        with os.fdopen(fd, "rb", closefd=True) as src:
            fd = -1
            with open(dest, "wb") as dst:
                shutil.copyfileobj(src, dst, length=1024 * 1024)
    finally:
        if fd >= 0:
            os.close(fd)
    return True


seen = set()
copied = 0

for rel in read_nul_paths(tracked_path):
    if rel in seen:
        continue
    seen.add(rel)
    parts = rel.split("/")
    if ".git" in parts[:-1]:
        continue
    if stage_one(rel):
        copied += 1

for rel in read_nul_paths(untracked_path):
    if rel in seen:
        continue
    seen.add(rel)
    parts = rel.split("/")
    if is_heavy_untracked(parts):
        continue
    if stage_one(rel):
        copied += 1

sys.stdout.write(str(copied))
PY
}

run_gitleaks_scan() {
  detect_git_repo
  safe_rm_dir "$TMP_WORK/wt-scan"
  mkdir -p -m 700 -- "$TMP_WORK/wt-scan"

  local scans_run=0
  local copied=0
  if (( IN_GIT_REPO == 1 )); then
    if git rev-parse --verify HEAD >/dev/null 2>&1; then
      printf 'Scanning HEAD commit history with gitleaks...\n'
      env -u GITLEAKS_CONFIG -u GITLEAKS_CONFIG_TOML \
        TMPDIR="$TMP_WORK/tmp" TMP="$TMP_WORK/tmp" TEMP="$TMP_WORK/tmp" \
        gitleaks git --no-banner --no-color --redact --ignore-gitleaks-allow \
        --gitleaks-ignore-path "$EMPTY_IGNORE" --log-opts="HEAD"
      scans_run=$((scans_run + 1))
    fi

    local staged_rc=0
    git diff --cached --quiet -- || staged_rc=$?
    if (( staged_rc == 1 )); then
      printf 'Scanning staged changes with gitleaks...\n'
      env -u GITLEAKS_CONFIG -u GITLEAKS_CONFIG_TOML \
        TMPDIR="$TMP_WORK/tmp" TMP="$TMP_WORK/tmp" TEMP="$TMP_WORK/tmp" \
        gitleaks git --staged --no-banner --no-color --redact --ignore-gitleaks-allow \
        --gitleaks-ignore-path "$EMPTY_IGNORE"
      scans_run=$((scans_run + 1))
    elif (( staged_rc > 1 )); then
      die "git diff --cached --quiet failed with exit code $staged_rc"
    fi

    local wt_tracked="$TMP_WORK/wt-tracked.nul"
    local wt_untracked="$TMP_WORK/wt-untracked.nul"
    git diff --no-renames -z --name-only --diff-filter=d > "$wt_tracked"
    git ls-files -z --others --exclude-standard > "$wt_untracked"

    copied="$(copy_for_scan_batch "$wt_tracked" "$wt_untracked")"
    if (( copied > 0 )); then
      printf 'Scanning %d unstaged/untracked working-tree file(s) with gitleaks dir...\n' "$copied"
      env -u GITLEAKS_CONFIG -u GITLEAKS_CONFIG_TOML \
        TMPDIR="$TMP_WORK/tmp" TMP="$TMP_WORK/tmp" TEMP="$TMP_WORK/tmp" \
        gitleaks dir --max-archive-depth 2 --no-banner --no-color --redact \
        --ignore-gitleaks-allow --gitleaks-ignore-path "$EMPTY_IGNORE" \
        -- "$TMP_WORK/wt-scan"
      scans_run=$((scans_run + 1))
    fi

    (( scans_run > 0 )) || die "No commits, staged changes, or working-tree files were scanned by gitleaks in $REPO_DIR"
  else
    local nongit_files="$TMP_WORK/nongit-files.nul"
    find . \( -type d \( -name '.git' -o -path './target' -o -name 'node_modules' -o -name '.next' -o -name '.turbo' -o -name '.venv' \) -prune \) \
      -o -type f -print0 > "$nongit_files"

    copied="$(copy_for_scan_batch "" "$nongit_files")"
    (( copied > 0 )) || die "No files found to scan in non-git directory $REPO_DIR"
    printf 'Scanning %d non-git file(s) with gitleaks dir...\n' "$copied"
    env -u GITLEAKS_CONFIG -u GITLEAKS_CONFIG_TOML \
      TMPDIR="$TMP_WORK/tmp" TMP="$TMP_WORK/tmp" TEMP="$TMP_WORK/tmp" \
      gitleaks dir --max-archive-depth 2 --no-banner --no-color --redact \
      --ignore-gitleaks-allow --gitleaks-ignore-path "$EMPTY_IGNORE" \
      -- "$TMP_WORK/wt-scan"
  fi
}

if (( SKIP_GITLEAKS == 0 )); then
  run_stage "gitleaks override check" check_no_gitleaks_overrides
  command -v gitleaks >/dev/null 2>&1 \
    || die "gitleaks not found on PATH (pass --skip-gitleaks or SLOPOPS_CI_SKIP_GITLEAKS=1 outside --strict mode to bypass)"
  run_stage "gitleaks secret scan" run_gitleaks_scan
else
  warn "Skipping gitleaks secret scan (--skip-gitleaks / SLOPOPS_CI_SKIP_GITLEAKS=1)"
fi

printf '\n[ci-local] ALL STAGES PASSED (%d stages)\n' "$stages_run"
