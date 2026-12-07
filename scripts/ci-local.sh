#!/usr/bin/env bash
# Local CI verification suite for SlopOps.
# Runs symlink, Bash/Python syntax, Omarchy plugin manifest, Qt6 QML syntax,
# unittest (including Node and headless Quickshell when available), and gitleaks checks.
set -euo pipefail

usage() {
  cat <<'USAGE'
Usage: ./scripts/ci-local.sh [options]

Run the full local CI verification suite for SlopOps.

Options:
  --strict                Fail if optional tools (omarchy, Qt6 qmllint, node,
                          quickshell + Omarchy shell, or gitleaks) are unavailable
  --skip-gitleaks         Skip the gitleaks secret scan stage
  --check-tag <tag>       Verify <tag> matches v<manifest.json version>
  -h, --help              Show this help and exit

Environment overrides:
  SLOPOPS_CI_REPO_DIR         Override target repository root directory
  SLOPOPS_CI_STRICT=1         Equivalent to --strict
  SLOPOPS_CI_SKIP_GITLEAKS=1  Equivalent to --skip-gitleaks
  SLOPOPS_CI_CHECK_TAG=<tag>  Equivalent to --check-tag <tag>
  SLOPOPS_REQUIRE_OMARCHY=1   Require `omarchy plugin validate`
  SLOPOPS_REQUIRE_QMLLINT=1   Require Qt6 `qmllint`
  SLOPOPS_REQUIRE_NODE=1      Require Node.js `lib.js` unit tests
  SLOPOPS_REQUIRE_QUICKSHELL=1 Require headless Quickshell runtime test
  SLOPOPS_REQUIRE_GITLEAKS=1  Require `gitleaks` secret scan
  SLOPOPS_SHELLCHECK_STRICT=1 Fail on `shellcheck` warnings when installed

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

is_truthy() {
  [[ "${1:-0}" == "1" ]]
}

STRICT=0
SKIP_GITLEAKS=0
CHECK_TAG=""
CHECK_TAG_SET=0

if is_truthy "${SLOPOPS_CI_STRICT:-0}" || is_truthy "${FLEET_CI_STRICT:-0}"; then
  STRICT=1
fi
if is_truthy "${SLOPOPS_CI_SKIP_GITLEAKS:-0}" || is_truthy "${FLEET_CI_SKIP_GITLEAKS:-0}"; then
  SKIP_GITLEAKS=1
fi
if [[ -n "${SLOPOPS_CI_CHECK_TAG+x}" && -n "${SLOPOPS_CI_CHECK_TAG}" ]]; then
  CHECK_TAG="$SLOPOPS_CI_CHECK_TAG"
  CHECK_TAG_SET=1
elif [[ -n "${FLEET_CI_CHECK_TAG+x}" && -n "${FLEET_CI_CHECK_TAG}" ]]; then
  CHECK_TAG="$FLEET_CI_CHECK_TAG"
  CHECK_TAG_SET=1
fi

while (( $# > 0 )); do
  case "$1" in
    -h|--help)
      usage
      exit 0
      ;;
    --strict)
      STRICT=1
      shift
      ;;
    --skip-gitleaks)
      SKIP_GITLEAKS=1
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

if (( CHECK_TAG_SET == 1 )); then
  if [[ -z "$CHECK_TAG" || "$CHECK_TAG" == -* || ! "$CHECK_TAG" =~ ^v?[A-Za-z0-9][A-Za-z0-9._+-]*$ ]]; then
    die_usage "invalid tag for --check-tag: '$CHECK_TAG'"
  fi
fi

REQ_OMARCHY="$STRICT"
REQ_QMLLINT="$STRICT"
REQ_NODE="$STRICT"
REQ_QUICKSHELL="$STRICT"
REQ_GITLEAKS="$STRICT"
SHELLCHECK_STRICT=0

if is_truthy "${SLOPOPS_REQUIRE_OMARCHY:-0}" || is_truthy "${FLEET_CI_REQUIRE_OMARCHY:-0}"; then REQ_OMARCHY=1; fi
if is_truthy "${SLOPOPS_REQUIRE_QMLLINT:-0}" || is_truthy "${FLEET_CI_REQUIRE_QMLLINT:-0}"; then REQ_QMLLINT=1; fi
if is_truthy "${SLOPOPS_REQUIRE_NODE:-0}" || is_truthy "${FLEET_CI_REQUIRE_NODE:-0}"; then REQ_NODE=1; fi
if is_truthy "${SLOPOPS_REQUIRE_QUICKSHELL:-0}" || is_truthy "${FLEET_CI_REQUIRE_QUICKSHELL:-0}"; then REQ_QUICKSHELL=1; fi
if is_truthy "${SLOPOPS_REQUIRE_GITLEAKS:-0}" || is_truthy "${FLEET_CI_REQUIRE_GITLEAKS:-0}"; then REQ_GITLEAKS=1; fi
if is_truthy "${SLOPOPS_SHELLCHECK_STRICT:-0}" || is_truthy "${FLEET_CI_SHELLCHECK_STRICT:-0}"; then SHELLCHECK_STRICT=1; fi

SCRIPT_REPO_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
RAW_REPO_DIR="${SLOPOPS_CI_REPO_DIR:-${FLEET_CI_REPO_DIR:-$SCRIPT_REPO_DIR}}"

[[ -n "$RAW_REPO_DIR" ]] || die "target repository directory is empty"
while [[ "$RAW_REPO_DIR" != "/" && "$RAW_REPO_DIR" == */ ]]; do
  RAW_REPO_DIR="${RAW_REPO_DIR%/}"
done
[[ ! -L "$RAW_REPO_DIR" ]] || die "refusing symlink repository directory: $RAW_REPO_DIR"
[[ -d "$RAW_REPO_DIR" ]] || die "target repository directory does not exist: $RAW_REPO_DIR"
REPO_DIR="$(cd -- "$RAW_REPO_DIR" && pwd -P)"

if [[ "${_SLOPOPS_CI_ACTIVE_REPO:-}" == "$REPO_DIR" ]]; then
  die "refusing nested recursive invocation on $REPO_DIR"
fi
export _SLOPOPS_CI_ACTIVE_REPO="$REPO_DIR"

command -v python3 >/dev/null 2>&1 || die "python3 is required"

TMP_WORK=""
CLEANUP_DONE=0
cleanup() {
  local rc=$?
  if (( CLEANUP_DONE == 1 )); then
    return "$rc"
  fi
  CLEANUP_DONE=1
  set +e
  if [[ -n "${TMP_WORK:-}" && -d "$TMP_WORK" ]]; then
    rm -rf -- "$TMP_WORK"
  fi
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

old_umask="$(umask)"
umask 077
TMP_WORK="$(mktemp -d "${TMPDIR:-/tmp}/slopops-ci.XXXXXX")"
PYCACHE_DIR="$TMP_WORK/pycache"
EMPTY_IGNORE="$TMP_WORK/empty-ignore"
mkdir -p -m 700 -- "$PYCACHE_DIR"
: > "$EMPTY_IGNORE"
umask "$old_umask"

cd -- "$REPO_DIR"

IN_GIT_REPO=0
if command -v git >/dev/null 2>&1; then
  git_top="$(git rev-parse --show-toplevel 2>/dev/null || true)"
  if [[ -n "$git_top" && -d "$git_top" ]]; then
    canon_top="$(cd -- "$git_top" && pwd -P)"
    if [[ "$canon_top" == "$REPO_DIR" ]]; then
      IN_GIT_REPO=1
    fi
  fi
fi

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
  python3 -B - "$kind" "$IN_GIT_REPO" "$out_file" <<'PY'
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
    python3 -B - "$CHECK_TAG" <<'PY'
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

# Stage 8: Secret scan (gitleaks)
if (( SKIP_GITLEAKS == 0 )); then
  check_no_gitleaks_overrides() {
    local overrides
    overrides="$(find . -path './.git' -prune -o \( -name '.gitleaks.toml' -o -name '.gitleaksignore' \) -print)"
    if [[ -n "$overrides" ]]; then
      printf 'Unexpected gitleaks override file in repository:\n%s\n' "$overrides" >&2
      return 1
    fi
    printf 'No gitleaks override files found.\n'
  }
  run_stage "gitleaks override check" check_no_gitleaks_overrides

  if command -v gitleaks >/dev/null 2>&1; then
    run_gitleaks_scan() {
      if (( IN_GIT_REPO == 1 )) && git rev-parse --verify HEAD >/dev/null 2>&1; then
        printf 'gitleaks git scan...\n'
        env -u GITLEAKS_CONFIG -u GITLEAKS_CONFIG_TOML \
          gitleaks git --redact --no-banner --ignore-gitleaks-allow --gitleaks-ignore-path "$EMPTY_IGNORE"
      fi
      printf 'gitleaks dir scan...\n'
      env -u GITLEAKS_CONFIG -u GITLEAKS_CONFIG_TOML \
        gitleaks dir --redact --no-banner --ignore-gitleaks-allow --gitleaks-ignore-path "$EMPTY_IGNORE" -- .
    }
    run_stage "gitleaks secret scan" run_gitleaks_scan
  elif (( REQ_GITLEAKS == 1 )); then
    die "gitleaks not found on PATH (required by --strict / SLOPOPS_REQUIRE_GITLEAKS=1)"
  else
    warn "gitleaks not installed; skipping secret scan"
  fi
fi

printf '\n[ci-local] ALL STAGES PASSED (%d stages)\n' "$stages_run"
