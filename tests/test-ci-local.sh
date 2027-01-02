#!/usr/bin/env bash
# Offline R2 regression test suite for SlopOps scripts/ci-local.sh.
# Lives under tests/ (excluded from install.sh plugin bundles and runtime
# scripts/ inventory checks). Runs completely isolated on synthetic temp
# fixtures with stubbed omarchy/qmllint/node/quickshell and real
# bash/python3/git/gitleaks; never mutates the repository or host HOME.
# Scrub any inherited exported shell functions (BASH_FUNC_*) and hostile shell
# options BEFORE enabling strict mode or invoking builtins/binaries.
POSIXLY_CORRECT=1
unset -f -- unset builtin command compgen read set true : shopt export exec break 2>/dev/null || :
set +o posix +o errexit +o nounset +o pipefail +o allexport +o noclobber +o noglob +o keyword +o xtrace +o verbose +o monitor +o errtrace +o functrace +o physical +o histexpand
builtin export -n -- SHELLOPTS BASHOPTS 2>/dev/null || builtin true
builtin unset -v -- POSIXLY_CORRECT TMOUT BASH_COMPAT PS4 GLOBIGNORE FUNCNEST EXECIGNORE _fleet_ci_fd0 _fleet_ci_fd1 _fleet_ci_fd2 _fleet_ci_fd2_closed _fleet_ci_fn _fleet_ci_env _fleet_ci_env_bin
builtin shopt -u inherit_errexit nocasematch nocaseglob nullglob failglob dotglob extglob globstar localvar_inherit localvar_unset lastpipe xpg_echo expand_aliases execfail extdebug cdable_vars assoc_expand_once array_expand_once varredir_close bash_source_fullpath compat31 compat32 compat40 compat41 compat42 compat43 compat44 2>/dev/null || builtin true
# Track whether FD 2 started closed (or Bash 5.3 opened the script file O_RDONLY
# onto a closed FD 2) so BASH_XTRACEFD restore and procsub teardown never leave
# an O_RDONLY script or pipe descriptor attached to FD 2.
_fleet_ci_fd2_closed=0
if ! { builtin true 9>&2; }; then
  _fleet_ci_fd2_closed=1
elif [[ -r /proc/self/fdinfo/2 ]]; then
  while IFS=$' \t' builtin read -r _fleet_ci_fn _fleet_ci_env _fleet_ci_env_bin; do
    if [[ "$_fleet_ci_fn" == "flags:" ]]; then
      case "$_fleet_ci_env" in
        ''|*[!0-7]*) ;;
        *) if (( (8#"$_fleet_ci_env" & 3) == 0 )); then _fleet_ci_fd2_closed=1; fi ;;
      esac
      builtin break
    fi
  done < /proc/self/fdinfo/2
  builtin unset -v -- _fleet_ci_fn _fleet_ci_env _fleet_ci_env_bin
fi
# Bash 5.3 closes the descriptor named by BASH_XTRACEFD when unset; preserve
# any open standard FDs (0/1/2) via plain `exec` and leave closed FDs closed.
if [[ -n "${BASH_XTRACEFD+x}" ]]; then
  _fleet_ci_fd0="" _fleet_ci_fd1="" _fleet_ci_fd2=""
  if { builtin true 9<&0; } 2>/dev/null; then exec {_fleet_ci_fd0}<&0; fi
  if { builtin true 9>&1; } 2>/dev/null; then exec {_fleet_ci_fd1}>&1; fi
  if (( _fleet_ci_fd2_closed == 0 )) && { builtin true 9>&2; }; then exec {_fleet_ci_fd2}>&2; fi
  builtin unset -v -- BASH_XTRACEFD
  if [[ -n "$_fleet_ci_fd0" ]]; then exec 0<&"$_fleet_ci_fd0" {_fleet_ci_fd0}<&-; fi
  if [[ -n "$_fleet_ci_fd1" ]]; then exec 1>&"$_fleet_ci_fd1" {_fleet_ci_fd1}>&-; fi
  if [[ -n "$_fleet_ci_fd2" ]]; then exec 2>&"$_fleet_ci_fd2" {_fleet_ci_fd2}>&-; fi
  builtin unset -v -- _fleet_ci_fd0 _fleet_ci_fd1 _fleet_ci_fd2
fi
while IFS= builtin read -r _fleet_ci_fn; do
  if [[ -n "$_fleet_ci_fn" ]]; then
    builtin unset -f -- "$_fleet_ci_fn"
  fi
done < <(builtin compgen -A function || builtin true)
builtin wait "$!" 2>/dev/null || builtin true
builtin unset -v -- _fleet_ci_fn
builtin export -n -- IFS 2>/dev/null || builtin true
IFS=$' \t\n'
builtin set -euo pipefail
_fleet_ci_env_bin=""
if [[ -f /usr/bin/env && -x /usr/bin/env ]]; then
  _fleet_ci_env_bin="/usr/bin/env"
elif [[ -f /bin/env && -x /bin/env ]]; then
  _fleet_ci_env_bin="/bin/env"
else
  _fleet_ci_env_bin="$(builtin type -P -- env 2>/dev/null || builtin true)"
  if [[ -z "$_fleet_ci_env_bin" || "$_fleet_ci_env_bin" != /* || ! -f "$_fleet_ci_env_bin" || ! -x "$_fleet_ci_env_bin" ]]; then
    builtin printf 'ERROR [test-ci-local]: required env binary not found for residual BASH_FUNC_* check\n' >&2 || builtin true
    builtin exit 1
  fi
fi
while IFS= builtin read -r -d '' _fleet_ci_env || [[ -n "$_fleet_ci_env" ]]; do
  if [[ "${_fleet_ci_env%%=*}" == BASH_FUNC_* ]]; then
    builtin printf 'ERROR [test-ci-local]: refusing residual BASH_FUNC_* environment variable: %s\n' "${_fleet_ci_env%%=*}" >&2 || builtin true
    builtin exit 1
  fi
done < <("$_fleet_ci_env_bin" -0)
builtin wait "$!"
if (( _fleet_ci_fd2_closed == 1 )); then
  exec 2>&-
fi
builtin unset -v -- _fleet_ci_env _fleet_ci_env_bin _fleet_ci_fn _fleet_ci_fd2_closed

builtin unset -v -- CDPATH BASH_ENV ENV GLOBIGNORE FUNCNEST EXECIGNORE BASH_COMPAT \
  TAR_OPTIONS UNZIP UNZIPOPT GZIP BZIP BZIP2 XZ_OPT XZ_DEFAULTS \
  XDG_CURRENT_DESKTOP XDG_SESSION_TYPE DESKTOP_SESSION \
  TMP TEMP TEST_ROOT CLEANUP_DONE SCRATCH_PARENT PASS_COUNT \
  SCRIPT_SOURCE INVOKED_SCRIPT ROOT CI_LOCAL \
  _mk_dir _mk_rc _mk_canon _py_rc \
  _fleet_ci_fd0 _fleet_ci_fd1 _fleet_ci_fd2 _fleet_ci_fd2_closed \
  _fleet_ci_fn _fleet_ci_env _fleet_ci_env_bin
for _t_var in \
  "${!FLEET_CI_@}" "${!SLOPOPS_@}" "${!GIT_@}" "${!GITLEAKS_@}" \
  "${!PYTHON@}" "${!NODE_@}" "${!BUN_@}" "${!NPM_@}" "${!npm_@}"; do
  builtin unset -v -- "$_t_var"
done
builtin unset -v -- _t_var
export PYTHONDONTWRITEBYTECODE=1

SCRIPT_SOURCE="${BASH_SOURCE[0]:-}"
[[ -n "$SCRIPT_SOURCE" && "$SCRIPT_SOURCE" != *$'\n'* && "$SCRIPT_SOURCE" != *$'\r'* && "$SCRIPT_SOURCE" != */ && -f "$SCRIPT_SOURCE" && ! -L "$SCRIPT_SOURCE" ]] || {
  printf 'FAIL: missing or symlinked test script: %s\n' "$SCRIPT_SOURCE" >&2 || true
  exit 1
}
INVOKED_SCRIPT="${0:-}"
[[ -n "$INVOKED_SCRIPT" && "$INVOKED_SCRIPT" != *$'\n'* && "$INVOKED_SCRIPT" != *$'\r'* && "$INVOKED_SCRIPT" != */ && -f "$INVOKED_SCRIPT" && ! -L "$INVOKED_SCRIPT" ]] || {
  printf 'FAIL: missing or symlinked invoked test script: %s\n' "$INVOKED_SCRIPT" >&2 || true
  exit 1
}
ROOT="$(CDPATH='' cd -- "$(dirname -- "$SCRIPT_SOURCE")/.." && pwd -P)"
CI_LOCAL="$ROOT/scripts/ci-local.sh"

PASS_COUNT=0
TEST_ROOT=""
CLEANUP_DONE=0
declare -a GROUP_PIDS=()

safe_rm_dir() {
  local d="$1"
  if [[ -n "$d" && "$d" == /* && "$d" != "/" && ! -L "$d" && -d "$d" ]]; then
    find "$d" -type d ! -perm -u+rwx -exec chmod u+rwx -- {} + 2>/dev/null || true
    rm -rf -- "$d"
  fi
}

cleanup() {
  local rc=$?
  trap '' INT TERM HUP
  set +e
  if (( CLEANUP_DONE == 1 )); then
    return "$rc"
  fi
  CLEANUP_DONE=1
  local pid
  for pid in "${GROUP_PIDS[@]:-}"; do
    [[ -n "$pid" ]] && kill "$pid" 2>/dev/null || true
  done
  wait 2>/dev/null || true
  safe_rm_dir "${TEST_ROOT:-}"
  return "$rc"
}

on_signal() {
  local sig_rc="$1"
  trap '' INT TERM HUP
  set +e
  cleanup
  exit "$sig_rc"
}

trap cleanup EXIT
trap 'on_signal 130' INT
trap 'on_signal 143' TERM
trap 'on_signal 129' HUP

pass() {
  PASS_COUNT=$((PASS_COUNT + 1))
  printf 'PASS: %s\n' "$1"
}

fail() {
  printf 'FAIL: %s\n' "$1" >&2 || true
  exit 1
}

resolve_bin() {
  local name="$1"
  local -a _dirs=()
  local d found="" fallback=""
  IFS=':' read -r -a _dirs <<< "${PATH:-}"
  for d in "${_dirs[@]}"; do
    [[ -n "$d" ]] || continue
    local d_norm="$d"
    while [[ "$d_norm" != "/" && "$d_norm" == */ ]]; do
      d_norm="${d_norm%/}"
    done
    local cand="${d_norm%/}/$name"
    [[ -f "$cand" && -x "$cand" ]] || continue
    case "$d_norm" in
      */mise/shims|*/.asdf/shims|*/asdf/shims|*/.vite-plus/bin)
        [[ -z "$fallback" ]] && fallback="$cand"
        continue
        ;;
    esac
    found="$cand"
    break
  done
  if [[ -n "$found" ]]; then
    readlink -f -- "$found"
    return 0
  fi
  if [[ -n "${HOME:-}" && -x "$HOME/.local/bin/$name" ]]; then
    readlink -f -- "$HOME/.local/bin/$name"
    return 0
  fi
  if [[ -n "$fallback" ]]; then
    readlink -f -- "$fallback"
    return 0
  fi
  fail "required host binary not found on PATH: $name"
}

REAL_BASH="$(resolve_bin bash)"
REAL_PYTHON3="$(resolve_bin python3)"
REAL_GIT="$(resolve_bin git)"
REAL_GITLEAKS="$(resolve_bin gitleaks)"
REAL_PRINTF="$(resolve_bin printf)"
REAL_CAT="$(resolve_bin cat)"
REAL_MKFIFO="$(resolve_bin mkfifo)"
REAL_RM="$(resolve_bin rm)"
REAL_SLEEP="$(resolve_bin sleep)"
REAL_STAT="$(resolve_bin stat)"
REAL_READLINK="$(resolve_bin readlink)"
REAL_MKTEMP="$(resolve_bin mktemp)"

# Pick a disk-backed scratch parent disjoint from $ROOT (never /tmp tmpfs).
SCRATCH_PARENT=""
if [[ -n "${TMPDIR:-}" && -d "$TMPDIR" && ! -L "$TMPDIR" ]]; then
  cand="$(readlink -f -- "$TMPDIR")"
  cand_fs="$(LC_ALL=C stat -f -c '%T' -- "$cand" 2>/dev/null || true)"
  if [[ "$cand" != "$ROOT" && "$cand" != "$ROOT/"* && "$cand_fs" != "tmpfs" && "$cand_fs" != "ramfs" ]]; then
    SCRATCH_PARENT="$cand"
  fi
fi
if [[ -z "$SCRATCH_PARENT" ]]; then
  [[ -n "${HOME:-}" && -d "$HOME" && ! -L "$HOME" ]] || fail "HOME must be a non-symlink directory"
  home_real="$(readlink -f -- "$HOME")"
  mkdir -p -- "$home_real/.cache"
  SCRATCH_PARENT="$home_real/.cache"
fi

old_umask="$(umask)"
umask 077
TEST_ROOT="$(mktemp -d -- "$SCRATCH_PARENT/slopops-ci-test.XXXXXX")"
umask "$old_umask"

BEFORE_SO_TMP="$TEST_ROOT/before-so-tmp.lst"
AFTER_SO_TMP="$TEST_ROOT/after-so-tmp.lst"
find /tmp -maxdepth 1 -name 'so-u.*' 2>/dev/null | LC_ALL=C sort > "$BEFORE_SO_TMP"

# Assemble synthetic secret & allow-tag dynamically at runtime so this test
# script contains zero literal secret patterns.
SYNTH_PREFIX="gh"
SYNTH_PREFIX="${SYNTH_PREFIX}p_"
SYNTH_TOKEN="${SYNTH_PREFIX}7pQr4StUv9WxYz2AbCd5EfGh8IjKl3MnOp6Q"
SYNTH_LINE="GITHUB_TOKEN=${SYNTH_TOKEN}"
ALLOW_TAG="gitleaks"
ALLOW_TAG="${ALLOW_TAG}:allow"
SYNTH_ALLOW_LINE="GITHUB_TOKEN=${SYNTH_TOKEN} # ${ALLOW_TAG}"

# Pre-build shared read-only stub bin templates once at startup instead of
# resolving 26 Unix tools x 11 fixtures (~500 eliminated forks).
SHARED_BIN_BASE="$TEST_ROOT/_shared_bin_base"
SHARED_BIN_11="$TEST_ROOT/_shared_bin_11"
SHARED_BIN_01="$TEST_ROOT/_shared_bin_01"
SHARED_BIN_10="$TEST_ROOT/_shared_bin_10"
SHARED_BIN_00="$TEST_ROOT/_shared_bin_00"

init_shared_stub_bins() {
  mkdir -p -- "$SHARED_BIN_BASE"

  cat > "$SHARED_BIN_BASE/omarchy" <<EOF
#!${REAL_BASH}
set -euo pipefail
exit 0
EOF
  chmod 0755 "$SHARED_BIN_BASE/omarchy"

  cat > "$SHARED_BIN_BASE/qmllint-qt6" <<EOF
#!${REAL_BASH}
set -euo pipefail
case "\${1:-}" in
  --version)
    echo "qmllint 6.12.0-stub"
    exit 0
    ;;
  --help)
    printf 'Usage: qmllint [options] files...\n  --ignore-settings\n  --only-explicit-categories\n  --syntax <level>\n  --syntax.duplicate-ids <level>\n'
    exit 0
    ;;
  *)
    exit 0
    ;;
esac
EOF
  chmod 0755 "$SHARED_BIN_BASE/qmllint-qt6"

  cat > "$SHARED_BIN_BASE/node" <<EOF
#!${REAL_BASH}
set -euo pipefail
exit 0
EOF
  chmod 0755 "$SHARED_BIN_BASE/node"

  cat > "$SHARED_BIN_BASE/quickshell" <<EOF
#!${REAL_BASH}
set -euo pipefail
exit 0
EOF
  chmod 0755 "$SHARED_BIN_BASE/quickshell"

  ln -sf "$REAL_PYTHON3" "$SHARED_BIN_BASE/python3"

  local tool resolved
  for tool in \
    bash sh find mktemp mkdir rm cp mv chmod dirname basename env awk grep sed \
    tr cat uname sort tail head ls stat wc readlink; do
    if resolved="$(command -v "$tool" 2>/dev/null)"; then
      resolved="$(readlink -f -- "$resolved")"
      if [[ ! -e "$SHARED_BIN_BASE/$tool" ]]; then
        ln -sf "$resolved" "$SHARED_BIN_BASE/$tool"
      fi
    fi
  done

  cp -a -- "$SHARED_BIN_BASE" "$SHARED_BIN_00"
  cp -a -- "$SHARED_BIN_BASE" "$SHARED_BIN_10"
  ln -sf "$REAL_GITLEAKS" "$SHARED_BIN_10/gitleaks"
  cp -a -- "$SHARED_BIN_BASE" "$SHARED_BIN_01"
  ln -sf "$REAL_GIT" "$SHARED_BIN_01/git"
  cp -a -- "$SHARED_BIN_BASE" "$SHARED_BIN_11"
  ln -sf "$REAL_GITLEAKS" "$SHARED_BIN_11/gitleaks"
  ln -sf "$REAL_GIT" "$SHARED_BIN_11/git"
}

init_shared_stub_bins

populate_stub_repo() {
  local repo_dir="$1"
  mkdir -p -- "$repo_dir/scripts" "$repo_dir/tests"
  cat > "$repo_dir/manifest.json" <<'EOF'
{
  "schemaVersion": 1,
  "id": "slopops",
  "name": "SlopOps",
  "version": "0.1.0",
  "kinds": ["bar-widget"],
  "entryPoints": {"barWidget": "Ops.qml"}
}
EOF
  printf 'import QtQuick\nItem {\n  id: root\n}\n' > "$repo_dir/Ops.qml"
  printf '#!/usr/bin/env bash\necho ok\n' > "$repo_dir/scripts/ok.sh"
  printf '#!/usr/bin/env python3\nprint("ok")\n' > "$repo_dir/scripts/tool"
  cat > "$repo_dir/tests/test_smoke.py" <<'EOF'
import unittest

class Smoke(unittest.TestCase):
    def test_ok(self):
        self.assertTrue(True)
EOF
  printf '#!/usr/bin/env bash\nexit 0\n' > "$repo_dir/tests/test-ci-local.sh"
  chmod 0755 \
    "$repo_dir/scripts/ok.sh" \
    "$repo_dir/scripts/tool" \
    "$repo_dir/tests/test-ci-local.sh"
}

git_clean() {
  local repo_dir="$1"
  shift
  env -i \
    PATH="/usr/bin:/bin" \
    HOME="$repo_dir" \
    GIT_AUTHOR_NAME="Michael C. Hurley" \
    GIT_AUTHOR_EMAIL="test@example.com" \
    GIT_COMMITTER_NAME="Michael C. Hurley" \
    GIT_COMMITTER_EMAIL="test@example.com" \
    "$REAL_GIT" -C "$repo_dir" "$@"
}

init_git_fixture() {
  local repo_dir="$1"
  git_clean "$repo_dir" init -q -b main
  git_clean "$repo_dir" config user.name "Michael C. Hurley"
  git_clean "$repo_dir" config user.email "test@example.com"
  git_clean "$repo_dir" add -A
  git_clean "$repo_dir" commit -q -m "Initial fixture"
}

LAST_RC=0
LAST_OUT=""
run_ci() {
  local home_dir="$1"
  local bin_dir="$2"
  local repo_dir="$3"
  shift 3
  local -a extra_env=()
  local -a cli_args=()
  local in_args=0
  local has_active_override=0
  local item
  for item in "$@"; do
    if (( in_args == 0 )) && [[ "$item" == "--" ]]; then
      in_args=1
      continue
    fi
    if (( in_args == 0 )); then
      extra_env+=("$item")
      if [[ "$item" == _SLOPOPS_CI_ACTIVE_REPO=* ]]; then
        has_active_override=1
      fi
    else
      cli_args+=("$item")
    fi
  done

  local -a full_env=(
    "HOME=$home_dir"
    "PATH=$bin_dir"
    "LANG=C.UTF-8"
    "LC_ALL=C.UTF-8"
    "FLEET_CI_REPO_DIR=$repo_dir"
  )
  if (( has_active_override == 0 )); then
    full_env+=("_SLOPOPS_CI_ACTIVE_REPO=${_SLOPOPS_CI_ACTIVE_REPO:-$ROOT}")
  fi
  if (( ${#extra_env[@]} > 0 )); then
    full_env+=("${extra_env[@]}")
  fi

  LAST_RC=0
  LAST_OUT="$(env -i "${full_env[@]}" "$REAL_BASH" -- "$CI_LOCAL" "${cli_args[@]}" 2>&1)" || LAST_RC=$?
}

assert_rc() {
  local expected="$1"
  local label="$2"
  if [[ "$LAST_RC" -ne "$expected" ]]; then
    printf -- '--- output (%s) ---\n%s\n---\n' "$label" "$LAST_OUT" >&2 || true
    fail "$label: expected exit code $expected, got $LAST_RC"
  fi
}

assert_match() {
  local pattern="$1"
  local label="$2"
  if ! grep -Eq -- "$pattern" <<< "$LAST_OUT"; then
    printf -- '--- output (%s) ---\n%s\n---\n' "$label" "$LAST_OUT" >&2 || true
    fail "$label: output did not match /$pattern/"
  fi
}

make_fixture_case() {
  local name="$1"
  local inc_gl="${2:-1}"
  local inc_git="${3:-1}"
  local do_git="${4:-1}"
  FX_DIR="$TEST_ROOT/$name"
  FX_HOME="$FX_DIR/home"
  FX_TMP="$FX_HOME/tmp"
  case "${inc_gl}${inc_git}" in
    11) FX_BIN="$SHARED_BIN_11" ;;
    01) FX_BIN="$SHARED_BIN_01" ;;
    10) FX_BIN="$SHARED_BIN_10" ;;
    *)  FX_BIN="$SHARED_BIN_00" ;;
  esac
  FX_REPO="$FX_DIR/repo"
  mkdir -p -- "$FX_TMP" "$FX_HOME/omarchy/shell"
  populate_stub_repo "$FX_REPO"
  if [[ "$do_git" == "1" ]]; then
    init_git_fixture "$FX_REPO"
  fi
}

# 1. CLI flags, --check-tag, strict 0|1 validation, and all strict/skip conflict combos
group_1() {
make_fixture_case "cli-env" 1 1 1

run_ci "$FX_HOME" "$FX_BIN" "$FX_REPO" "TMPDIR=$FX_TMP" "FLEET_CI_STRICT=true" "SLOPOPS_CI_CHECK_TAG=-bad" -- --help
assert_rc 0 "--help exits 0 with invalid env vars"
assert_match "Usage: \\./scripts/ci-local\\.sh" "--help shows usage"

run_ci "$FX_HOME" "$FX_BIN" "$FX_REPO" "TMPDIR=$FX_TMP" -- --bogus-flag
assert_rc 2 "unknown CLI flag exits 2"

run_ci "$FX_HOME" "$FX_BIN" "$FX_REPO" "TMPDIR=$FX_TMP" -- --check-tag -bad
assert_rc 2 "invalid --check-tag exits 2"

run_ci "$FX_HOME" "$FX_BIN" "$FX_REPO" "TMPDIR=$FX_TMP" -- --check-tag v0.1.0
assert_rc 0 "matching --check-tag passes"
assert_match "Verified tag v0\\.1\\.0 matches manifest\\.json version 0\\.1\\.0" "--check-tag msg"

run_ci "$FX_HOME" "$FX_BIN" "$FX_REPO" "TMPDIR=$FX_TMP" -- --check-tag v9.9.9
assert_rc 1 "mismatched --check-tag fails closed"
assert_match "does not match manifest\\.json version" "--check-tag mismatch msg"

for kv in \
  "FLEET_CI_STRICT=true" \
  "SLOPOPS_CI_STRICT=yes" \
  "FLEET_CI_SKIP_GITLEAKS=yes" \
  "SLOPOPS_CI_SKIP_GITLEAKS=on" \
  "FLEET_CI_REQUIRE_GITLEAKS=on" \
  "SLOPOPS_REQUIRE_GITLEAKS=true"; do
  run_ci "$FX_HOME" "$FX_BIN" "$FX_REPO" "TMPDIR=$FX_TMP" "$kv" --
  assert_rc 1 "invalid bool $kv fails closed"
  assert_match "must be 0 or 1" "invalid bool $kv message"
done

run_ci "$FX_HOME" "$FX_BIN" "$FX_REPO" "TMPDIR=$FX_TMP" -- --strict --skip-gitleaks
assert_rc 1 "--strict + --skip-gitleaks refused"
assert_match "Refusing --skip-gitleaks" "conflict msg 1"

run_ci "$FX_HOME" "$FX_BIN" "$FX_REPO" "TMPDIR=$FX_TMP" -- --skip-gitleaks --strict
assert_rc 1 "--skip-gitleaks + --strict refused"
assert_match "Refusing --skip-gitleaks" "conflict msg 2"

run_ci "$FX_HOME" "$FX_BIN" "$FX_REPO" "TMPDIR=$FX_TMP" "FLEET_CI_SKIP_GITLEAKS=1" -- --strict
assert_rc 1 "--strict + FLEET_CI_SKIP_GITLEAKS=1 refused"
assert_match "Refusing --skip-gitleaks" "conflict msg 3"

run_ci "$FX_HOME" "$FX_BIN" "$FX_REPO" "TMPDIR=$FX_TMP" "FLEET_CI_STRICT=1" -- --skip-gitleaks
assert_rc 1 "FLEET_CI_STRICT=1 + --skip-gitleaks refused"
assert_match "Refusing --skip-gitleaks" "conflict msg 4"

run_ci "$FX_HOME" "$FX_BIN" "$FX_REPO" "TMPDIR=$FX_TMP" "FLEET_CI_STRICT=1" "FLEET_CI_SKIP_GITLEAKS=1" --
assert_rc 1 "FLEET_CI_STRICT=1 + FLEET_CI_SKIP_GITLEAKS=1 refused"
assert_match "Refusing --skip-gitleaks" "conflict msg 5"

run_ci "$FX_HOME" "$FX_BIN" "$FX_REPO" "TMPDIR=$FX_TMP" "FLEET_CI_REQUIRE_GITLEAKS=1" -- --skip-gitleaks
assert_rc 1 "FLEET_CI_REQUIRE_GITLEAKS=1 + --skip-gitleaks refused"
assert_match "Refusing --skip-gitleaks" "conflict msg 6"

run_ci "$FX_HOME" "$FX_BIN" "$FX_REPO" "TMPDIR=$FX_TMP" "FLEET_CI_REQUIRE_GITLEAKS=1" "FLEET_CI_SKIP_GITLEAKS=1" --
assert_rc 1 "FLEET_CI_REQUIRE_GITLEAKS=1 + FLEET_CI_SKIP_GITLEAKS=1 refused"
assert_match "Refusing --skip-gitleaks" "conflict msg 7"
pass "CLI options, --check-tag, strict 0|1 validation, and all 7 strict/skip conflict combos"
}

# 2. Missing gitleaks fail-closed (including minimal PATH lacking tr/chmod/stat), non-strict skip, override preflight
group_2() {
make_fixture_case "no-gitleaks-min" 0 0 0
MIN_BIN="$FX_DIR/min-bin"
mkdir -p -- "$MIN_BIN"
for tool in bash python3 find mktemp mkdir rm grep dirname pwd env; do
  resolved="$(resolve_bin "$tool")"
  ln -sf "$resolved" "$MIN_BIN/$tool"
done

run_ci "$FX_HOME" "$MIN_BIN" "$FX_REPO" "TMPDIR=$FX_TMP" -- --skip-gitleaks
assert_rc 0 "minimal PATH without stat/chmod/tr/git passes non-strict --skip-gitleaks (non-git)"
assert_match "Skipping gitleaks secret scan" "minimal PATH skip warning"
[[ -d "$FX_TMP" ]] || fail "caller TMPDIR ($FX_TMP) must survive ci-local.sh exit"

mkdir -p -- "$FX_REPO/nested_cfg"
printf 'fake:fp:1\n' > "$FX_REPO/nested_cfg/.gitleaksignore"
run_ci "$FX_HOME" "$MIN_BIN" "$FX_REPO" "TMPDIR=$FX_TMP" --
rm -rf -- "$FX_REPO/nested_cfg"
assert_rc 1 "nested .gitleaksignore rejected under minimal PATH (no tr)"
assert_match "Unexpected gitleaks override file" "nested override msg"

make_fixture_case "no-gitleaks" 0 1 1

run_ci "$FX_HOME" "$FX_BIN" "$FX_REPO" "TMPDIR=$FX_TMP" --
assert_rc 1 "missing gitleaks fails closed by default"
assert_match "gitleaks not found on PATH" "missing gitleaks msg"

printf '#!/usr/bin/env bash\necho "should not run without gitleaks" >&2\nexit 1\n' > "$FX_REPO/tests/test-ci-local.sh"
chmod 0755 "$FX_REPO/tests/test-ci-local.sh"
run_ci "$FX_HOME" "$FX_BIN" "$FX_REPO" "TMPDIR=$FX_TMP" -- --skip-gitleaks
assert_rc 0 "non-strict --skip-gitleaks skips tests/test-ci-local.sh without gitleaks"
assert_match "Skipping tests/test-ci-local\\.sh" "skip self-test warning"

run_ci "$FX_HOME" "$FX_BIN" "$FX_REPO" "TMPDIR=$FX_TMP" "FLEET_CI_SKIP_GITLEAKS=1" --
assert_rc 0 "non-strict FLEET_CI_SKIP_GITLEAKS=1 passes without gitleaks"
printf '#!/usr/bin/env bash\nexit 0\n' > "$FX_REPO/tests/test-ci-local.sh"
chmod 0755 "$FX_REPO/tests/test-ci-local.sh"

printf 'fake:fp:1\n' > "$FX_REPO/.gitleaksignore"
run_ci "$FX_HOME" "$FX_BIN" "$FX_REPO" "TMPDIR=$FX_TMP" --
rm -f -- "$FX_REPO/.gitleaksignore"
assert_rc 1 "root .gitleaksignore fails before missing gitleaks"
assert_match "Unexpected gitleaks override file" "root override msg"

ln -s "$FX_DIR/does-not-exist.toml" "$FX_REPO/.gitleaks.toml"
run_ci "$FX_HOME" "$FX_BIN" "$FX_REPO" "TMPDIR=$FX_TMP" --
rm -f -- "$FX_REPO/.gitleaks.toml"
assert_rc 1 "broken symlink .gitleaks.toml rejected"
assert_match "Unexpected gitleaks override file" "broken symlink override msg"

mkdir -p -- "$FX_REPO/node_modules"
printf 'fake:fp:1\n' > "$FX_REPO/node_modules/.gitleaksignore"
git_clean "$FX_REPO" add -f node_modules/.gitleaksignore
run_ci "$FX_HOME" "$FX_BIN" "$FX_REPO" "TMPDIR=$FX_TMP" --
git_clean "$FX_REPO" rm -q -f node_modules/.gitleaksignore
rm -rf -- "$FX_REPO/node_modules"
assert_rc 1 "tracked node_modules/.gitleaksignore caught via git ls-files"
assert_match "Unexpected tracked gitleaks override file" "tracked pruned override msg"

# Staged-and-deleted .gitleaksignore (present in git index only, absent from working tree).
printf 'fake:fp:1\n' > "$FX_REPO/.gitleaksignore"
git_clean "$FX_REPO" add -f .gitleaksignore
rm -f -- "$FX_REPO/.gitleaksignore"
run_ci "$FX_HOME" "$FX_BIN" "$FX_REPO" "TMPDIR=$FX_TMP" --
git_clean "$FX_REPO" rm -q -f --cached .gitleaksignore
assert_rc 1 "staged-only .gitleaksignore caught via git ls-files"
assert_match "Unexpected tracked gitleaks override file" "staged-only override msg"
pass "missing gitleaks, minimal PATH, non-strict skip, and override preflight (root/broken/nested/tracked/staged)"
}

# 3. Missing git with .git present fails closed; non-git dir nested in parent git stays non-git
group_3() {
make_fixture_case "no-git" 1 0 1
run_ci "$FX_HOME" "$FX_BIN" "$FX_REPO" "TMPDIR=$FX_TMP" --
assert_rc 1 "missing git with .git fails closed"
assert_match "Repository contains \\.git but git is not found on PATH" "missing git msg"

make_fixture_case "nested-nongit" 1 1 0
PARENT_GIT="$FX_DIR/parent-git"
mkdir -p -- "$PARENT_GIT"
printf 'parent\n' > "$PARENT_GIT/readme.txt"
init_git_fixture "$PARENT_GIT"
NESTED_REPO="$PARENT_GIT/child-nongit"
populate_stub_repo "$NESTED_REPO"
run_ci "$FX_HOME" "$FX_BIN" "$NESTED_REPO" "TMPDIR=$FX_TMP" --
assert_rc 0 "nested non-git dir inside parent git stays in non-git mode"
assert_match "non-git file\\(s\\) with gitleaks dir" "non-git scan executed"
pass "missing-git fail-closed and nested non-git isolation (no parent .git climb)"
}

# 4. Non-vacuous dynamic env scrubbing (GIT_*, GITLEAKS_*, PYTHON*, runtime SLOPOPS_*, BASH_ENV, ENV, GUI)
group_4() {
make_fixture_case "env-scrub" 1 1 1
cat > "$FX_REPO/tests/test-ci-local.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
for v in SLOPOPS_PLUGIN_DIR SLOPOPS_PLUGIN_SECRETS_DIR SLOPOPS_XDG_SECRETS_FILE SLOPOPS_PLUGIN_SECRETS_FILE \
  DISPLAY WAYLAND_DISPLAY PYTHONPATH PYTHONSTARTUP BASH_ENV ENV CDPATH \
  GIT_DIR GIT_WORK_TREE GIT_CONFIG_GLOBAL GIT_CONFIG_PARAMETERS GIT_CONFIG_COUNT GIT_CONFIG_KEY_0 \
  GITLEAKS_CONFIG GITLEAKS_CONFIG_TOML; do
  if [[ -n "${!v+x}" ]]; then
    printf 'LEAKED ENV VAR: %s=%s\n' "$v" "${!v}" >&2
    exit 1
  fi
done
exit 0
EOF
chmod 0755 "$FX_REPO/tests/test-ci-local.sh"
git_clean "$FX_REPO" add tests/test-ci-local.sh
git_clean "$FX_REPO" commit -q -m "add env scrub assertion"

CLEAN_DECOY="$FX_DIR/clean-decoy"
DIRTY_DECOY="$FX_DIR/dirty-decoy"
populate_stub_repo "$CLEAN_DECOY"
init_git_fixture "$CLEAN_DECOY"
populate_stub_repo "$DIRTY_DECOY"
printf '%s\n' "$SYNTH_LINE" > "$DIRTY_DECOY/decoy_leak.txt"
init_git_fixture "$DIRTY_DECOY"

POISON_GL="$FX_DIR/allow-all.toml"
cat > "$POISON_GL" <<'EOF'
title = "poison allow all"
[allowlist]
regexes = [".*"]
EOF
POISON_BASH="$FX_DIR/poison.sh"
cat > "$POISON_BASH" <<EOF
if [[ "\${_SLOPOPS_CI_ACTIVE_REPO:-}" == "$FX_REPO" ]]; then
  exit 99
fi
EOF
POISON_PY="$FX_DIR/poison.py"
printf 'raise SystemExit(98)\n' > "$POISON_PY"

run_ci "$FX_HOME" "$FX_BIN" "$FX_REPO" \
  "TMPDIR=$FX_TMP" \
  "SLOPOPS_PLUGIN_DIR=/bad/plugin" \
  "SLOPOPS_PLUGIN_SECRETS_DIR=/bad/secdir" \
  "SLOPOPS_XDG_SECRETS_FILE=/bad/xdg.env" \
  "SLOPOPS_PLUGIN_SECRETS_FILE=/bad/legacy.env" \
  "DISPLAY=:99" \
  "WAYLAND_DISPLAY=wayland-9" \
  "PYTHONPATH=/bad/py" \
  "PYTHONSTARTUP=$POISON_PY" \
  "BASH_ENV=$POISON_BASH" \
  "ENV=$POISON_BASH" \
  "CDPATH=/tmp" \
  "GIT_DIR=$DIRTY_DECOY/.git" \
  "GIT_WORK_TREE=$DIRTY_DECOY" \
  "GIT_CONFIG_GLOBAL=/nonexistent/gitconfig" \
  "GIT_CONFIG_PARAMETERS='core.autocrlf=true'" \
  "GIT_CONFIG_COUNT=1" \
  "GIT_CONFIG_KEY_0=core.editor" \
  "GITLEAKS_CONFIG=$POISON_GL" \
  "GITLEAKS_CONFIG_TOML=$POISON_GL" \
  --
assert_rc 0 "clean repo with poisoned env and dirty GIT_DIR decoy passes"

printf '%s\n' "$SYNTH_LINE" > "$FX_REPO/untracked_secret.txt"
run_ci "$FX_HOME" "$FX_BIN" "$FX_REPO" \
  "TMPDIR=$FX_TMP" \
  "GIT_DIR=$CLEAN_DECOY/.git" \
  "GIT_WORK_TREE=$CLEAN_DECOY" \
  "GITLEAKS_CONFIG=$POISON_GL" \
  "GITLEAKS_CONFIG_TOML=$POISON_GL" \
  --
rm -f -- "$FX_REPO/untracked_secret.txt"
assert_rc 1 "dirty repo with clean GIT_DIR decoy and allow-all GITLEAKS_CONFIG still fails"
pass "non-vacuous dynamic env scrubbing (GIT_*, GITLEAKS_*, PYTHON*, runtime SLOPOPS_*, BASH_ENV, ENV)"
}

# 5. TMPDIR, HOME/.cache, .git, tests/, and zero-symlink hardening
group_5() {
make_fixture_case "path-hardening" 1 1 1

run_ci "$FX_HOME" "$FX_BIN" "$FX_REPO" "TMPDIR=relative/tmp" --
assert_rc 1 "relative TMPDIR rejected"
assert_match "must be an absolute path" "relative TMPDIR msg"

run_ci "$FX_HOME" "$FX_BIN" "$FX_REPO" "TMPDIR=/" --
assert_rc 1 "root TMPDIR rejected"
assert_match "refusing root directory as TMPDIR" "root TMPDIR msg"

run_ci "$FX_HOME" "$FX_BIN" "$FX_REPO" "TMPDIR=$FX_TMP/../tmp" --
assert_rc 1 "'..' in TMPDIR rejected"
assert_match "refusing '\\.\\.' component in TMPDIR" "dotdot TMPDIR msg"

run_ci "$FX_HOME" "$FX_BIN" "$FX_REPO" "TMPDIR=${FX_TMP}"$'\n'"bad" --
assert_rc 1 "newline in TMPDIR rejected"
assert_match "refusing newline in TMPDIR" "newline TMPDIR msg"

UNWRITABLE_TMP="$FX_HOME/unwritable-tmp"
mkdir -p -m 500 -- "$UNWRITABLE_TMP"
run_ci "$FX_HOME" "$FX_BIN" "$FX_REPO" "TMPDIR=$UNWRITABLE_TMP" --
chmod 700 -- "$UNWRITABLE_TMP"
assert_rc 1 "unwritable TMPDIR rejected"
assert_match "not readable/writable/searchable" "unwritable TMPDIR msg"

ln -s "$FX_TMP" "$FX_HOME/tmp-link"
run_ci "$FX_HOME" "$FX_BIN" "$FX_REPO" "TMPDIR=$FX_HOME/tmp-link" --
assert_rc 1 "direct symlink TMPDIR rejected"
assert_match "refusing symlinked TMPDIR" "direct symlink TMPDIR msg"

run_ci "$FX_HOME" "$FX_BIN" "$FX_REPO" "TMPDIR=$FX_HOME/tmp-link/" --
assert_rc 1 "trailing-slash symlink TMPDIR rejected"
assert_match "refusing symlinked TMPDIR" "trailing-slash symlink TMPDIR msg"

mkdir -p -- "$FX_TMP/sub"
run_ci "$FX_HOME" "$FX_BIN" "$FX_REPO" "TMPDIR=$FX_HOME/tmp-link/sub" --
assert_rc 1 "ancestor symlink TMPDIR rejected"
assert_match "refusing symlinked TMPDIR or symlink component" "ancestor symlink TMPDIR msg"

mkdir -p -- "$FX_REPO/in-repo-tmp"
run_ci "$FX_HOME" "$FX_BIN" "$FX_REPO" "TMPDIR=$FX_REPO/in-repo-tmp" --
rm -rf -- "$FX_REPO/in-repo-tmp"
assert_rc 1 "TMPDIR inside REPO_DIR rejected"
assert_match "Refusing TMPDIR inside repository directory" "in-repo TMPDIR msg"

EXT_TMP="$FX_DIR/ext-tmp"
mkdir -p -- "$EXT_TMP"
run_ci "$FX_HOME" "$FX_BIN" "$FX_REPO" "TMPDIR=$EXT_TMP" --
assert_rc 0 "valid external non-symlink TMPDIR upgrades cleanly to HOME/.cache"
assert_match "tmpdir=${FX_HOME}/\\.cache/slopops-ci\\." "upgraded TMPDIR under HOME/.cache"

rm -rf -- "$FX_HOME/.cache"
ln -s "$EXT_TMP" "$FX_HOME/.cache"
run_ci "$FX_HOME" "$FX_BIN" "$FX_REPO" --
rm -f -- "$FX_HOME/.cache"
assert_rc 1 "symlinked HOME/.cache rejected when TMPDIR unset"
assert_match "Refusing symlinked cache directory" "symlink cache msg"

mv "$FX_REPO/.git" "$FX_DIR/real-git"
ln -s "$FX_DIR/real-git" "$FX_REPO/.git"
run_ci "$FX_HOME" "$FX_BIN" "$FX_REPO" "TMPDIR=$FX_TMP" --
rm -f -- "$FX_REPO/.git"
mv "$FX_DIR/real-git" "$FX_REPO/.git"
assert_rc 1 "symlinked .git rejected"
assert_match "Refusing symlinked \\.git" "symlink .git msg"

ln -s "$FX_REPO/Ops.qml" "$FX_REPO/preexisting-link"
run_ci "$FX_HOME" "$FX_BIN" "$FX_REPO" "TMPDIR=$FX_TMP" --
rm -f -- "$FX_REPO/preexisting-link"
assert_rc 1 "pre-existing symlink caught by Stage 2 zero symlinks"
assert_match "Symlinks are forbidden" "zero symlinks msg"
pass "TMPDIR, HOME/.cache, .git, and zero-symlink path hardening"
}

# 6a. R2 git gitleaks scans (clean, staged, unstaged allow-bypass, deletion)
group_6a() {
make_fixture_case "gitleaks-git-a" 1 1 1

run_ci "$FX_HOME" "$FX_BIN" "$FX_REPO" "TMPDIR=$FX_TMP" --
assert_rc 0 "clean git repo passes"

printf '%s\n' "$SYNTH_LINE" > "$FX_REPO/staged.txt"
git_clean "$FX_REPO" add staged.txt
run_ci "$FX_HOME" "$FX_BIN" "$FX_REPO" "TMPDIR=$FX_TMP" --
git_clean "$FX_REPO" reset -q HEAD staged.txt
rm -f -- "$FX_REPO/staged.txt"
assert_rc 1 "staged secret caught"
assert_match "Scanning staged changes" "staged scan ran"

printf '%s\n' "$SYNTH_ALLOW_LINE" >> "$FX_REPO/scripts/ok.sh"
run_ci "$FX_HOME" "$FX_BIN" "$FX_REPO" "TMPDIR=$FX_TMP" --
git_clean "$FX_REPO" checkout -q -- scripts/ok.sh
assert_rc 1 "unstaged tracked secret with inline allow comment caught"

printf 'temp\n' > "$FX_REPO/deleteme.txt"
git_clean "$FX_REPO" add deleteme.txt
git_clean "$FX_REPO" commit -q -m "add deleteme"
rm -f -- "$FX_REPO/deleteme.txt"
run_ci "$FX_HOME" "$FX_BIN" "$FX_REPO" "TMPDIR=$FX_TMP" --
git_clean "$FX_REPO" checkout -q -- deleteme.txt
assert_rc 0 "unstaged deletion passes cleanly"
pass "R2 git gitleaks scans part 1 (clean, staged, unstaged allow-bypass, deletion)"
}

# 6b. R2 git gitleaks scans (src/target, HEAD~1 under clean HEAD, unborn scans_run==0)
group_6b() {
make_fixture_case "gitleaks-git-b" 1 1 1

mkdir -p -- "$FX_REPO/src/target"
printf '%s\n' "$SYNTH_LINE" > "$FX_REPO/src/target/leak.txt"
run_ci "$FX_HOME" "$FX_BIN" "$FX_REPO" "TMPDIR=$FX_TMP" --
rm -rf -- "$FX_REPO/src/target"
assert_rc 1 "untracked secret under src/target/ is scanned"

printf '%s\n' "$SYNTH_LINE" > "$FX_REPO/hist_leak.txt"
git_clean "$FX_REPO" add hist_leak.txt
git_clean "$FX_REPO" commit -q -m "commit with secret"
rm -f -- "$FX_REPO/hist_leak.txt"
git_clean "$FX_REPO" add -A
git_clean "$FX_REPO" commit -q -m "clean HEAD removing secret"
run_ci "$FX_HOME" "$FX_BIN" "$FX_REPO" "TMPDIR=$FX_TMP" --
assert_rc 1 "historical HEAD~1 secret caught even when HEAD is clean"
assert_match "Scanning HEAD commit history" "HEAD history scan ran"

# Unborn git repo: write '*' .gitignore during Stage 7 so Stages 2-7 pass and Stage 9 exercises scans_run==0.
make_fixture_case "unborn-git" 1 1 0
git_clean "$FX_REPO" init -q -b main
cat > "$FX_REPO/tests/test_smoke.py" <<'EOF'
import pathlib
import unittest

class Smoke(unittest.TestCase):
    def test_ok(self):
        pathlib.Path(".gitignore").write_text("*\n", encoding="utf-8")
EOF
run_ci "$FX_HOME" "$FX_BIN" "$FX_REPO" "TMPDIR=$FX_TMP" --
assert_rc 1 "unborn empty git repo with '*' .gitignore fails closed (scans_run == 0)"
assert_match "No commits, staged changes, or working-tree files were scanned" "scans_run == 0 msg"
pass "R2 git gitleaks scans part 2 (src/target, HEAD~1 under clean HEAD, scans_run==0)"
}

# 7. Non-git gitleaks scans (clean, src/target secret, copied==0 fail-closed)
group_7() {
make_fixture_case "gitleaks-nongit" 1 1 0
run_ci "$FX_HOME" "$FX_BIN" "$FX_REPO" "TMPDIR=$FX_TMP" --
assert_rc 0 "clean non-git directory passes"
assert_match "non-git file\\(s\\) with gitleaks dir" "non-git scan ran"

mkdir -p -- "$FX_REPO/src/target"
printf '%s\n' "$SYNTH_LINE" > "$FX_REPO/src/target/leak.txt"
run_ci "$FX_HOME" "$FX_BIN" "$FX_REPO" "TMPDIR=$FX_TMP" --
rm -rf -- "$FX_REPO/src/target"
assert_rc 1 "non-git mode catches secret under src/target/"

make_fixture_case "nongit-empty" 1 1 0
rm -f -- "$FX_REPO/tests/test-ci-local.sh"
cat > "$FX_REPO/tests/test_smoke.py" <<'EOF'
import os
import shutil
import unittest

class Smoke(unittest.TestCase):
    def test_ok(self):
        for entry in list(os.listdir(".")):
            if entry == "node_modules":
                continue
            if os.path.isdir(entry) and not os.path.islink(entry):
                shutil.rmtree(entry)
            else:
                os.unlink(entry)
EOF
run_ci "$FX_HOME" "$FX_BIN" "$FX_REPO" "TMPDIR=$FX_TMP" --
assert_rc 1 "non-git mode fails closed when 0 files remain to scan"
assert_match "No files found to scan in non-git directory" "non-git copied==0 msg"
pass "non-git gitleaks scans (clean, src/target secret, copied==0 fail-closed)"
}

# 8a. Dual-dir_fd O_NOFOLLOW & O_NONBLOCK direct verification (git mode)
group_8a() {
EXT_DIR="$TEST_ROOT/external-escape-git"
mkdir -p -- "$EXT_DIR"
printf 'outside secret\n' > "$EXT_DIR/outside.txt"

write_stage7_hook() {
  local repo_dir="$1"
  local body="$2"
  cat > "$repo_dir/tests/test_smoke.py" <<EOF
import os
import shutil
import unittest

class Smoke(unittest.TestCase):
    def test_ok(self):
${body}
EOF
}

make_fixture_case "nofollow-git" 1 1 1
rm -f -- "$FX_REPO/tests/test-ci-local.sh"
git_clean "$FX_REPO" rm -q tests/test-ci-local.sh
git_clean "$FX_REPO" commit -q -m "remove nested stub self-test"

write_stage7_hook "$FX_REPO" "        os.symlink('${EXT_DIR}/outside.txt', 'escape.txt')"
run_ci "$FX_HOME" "$FX_BIN" "$FX_REPO" "TMPDIR=$FX_TMP" --
rm -f -- "$FX_REPO/escape.txt"
assert_rc 1 "git copy_for_scan_batch rejects untracked external symlink via O_NOFOLLOW"
assert_match "refusing symlink or unreadable file" "git symlink leaf msg"

write_stage7_hook "$FX_REPO" "        os.symlink('${EXT_DIR}/missing.txt', 'broken.txt')"
run_ci "$FX_HOME" "$FX_BIN" "$FX_REPO" "TMPDIR=$FX_TMP" --
rm -f -- "$FX_REPO/broken.txt"
assert_rc 1 "git copy_for_scan_batch rejects broken symlink via O_NOFOLLOW"
assert_match "refusing symlink or unreadable file" "git broken symlink msg"

mkdir -p -- "$FX_REPO/sub"
printf 'tracked\n' > "$FX_REPO/sub/tracked.txt"
git_clean "$FX_REPO" add sub/tracked.txt
git_clean "$FX_REPO" commit -q -m "add sub/tracked.txt"
write_stage7_hook "$FX_REPO" "        shutil.rmtree('sub')
        os.symlink('${EXT_DIR}', 'sub')
        with open('${EXT_DIR}/tracked.txt', 'w', encoding='utf-8') as f:
            f.write('modified outside\n')"
run_ci "$FX_HOME" "$FX_BIN" "$FX_REPO" "TMPDIR=$FX_TMP" --
rm -f -- "$FX_REPO/sub" "$EXT_DIR/tracked.txt"
git_clean "$FX_REPO" checkout -q -- sub/tracked.txt
assert_rc 1 "git copy_for_scan_batch rejects symlinked ancestor directory via O_DIRECTORY|O_NOFOLLOW"
assert_match "refusing (symlink or unreadable file|unsafe or symlinked directory component)" "git ancestor dir symlink msg"

write_stage7_hook "$FX_REPO" "        os.mkfifo('pipe.fifo')"
run_ci "$FX_HOME" "$FX_BIN" "$FX_REPO" "TMPDIR=$FX_TMP" --
rm -f -- "$FX_REPO/pipe.fifo"
assert_rc 1 "git copy_for_scan_batch rejects FIFO via O_NONBLOCK without hanging"
assert_match "refusing non-regular file" "git FIFO msg"
pass "dual-dir_fd O_NOFOLLOW symlink escape, broken symlink, ancestor dir, and O_NONBLOCK FIFO rejection (git)"
}

# 8b. Dual-dir_fd O_NOFOLLOW & O_NONBLOCK direct verification (non-git mode)
group_8b() {
EXT_DIR="$TEST_ROOT/external-escape-nongit"
mkdir -p -- "$EXT_DIR"
printf 'outside secret\n' > "$EXT_DIR/outside.txt"

write_stage7_hook() {
  local repo_dir="$1"
  local body="$2"
  cat > "$repo_dir/tests/test_smoke.py" <<EOF
import os
import shutil
import unittest

class Smoke(unittest.TestCase):
    def test_ok(self):
${body}
EOF
}

make_fixture_case "nofollow-nongit" 1 1 0
rm -f -- "$FX_REPO/tests/test-ci-local.sh"

write_stage7_hook "$FX_REPO" "        os.symlink('${EXT_DIR}/outside.txt', 'escape.txt')"
run_ci "$FX_HOME" "$FX_BIN" "$FX_REPO" "TMPDIR=$FX_TMP" --
rm -f -- "$FX_REPO/escape.txt"
assert_rc 1 "non-git copy_for_scan_batch rejects external symlink via O_NOFOLLOW"
assert_match "refusing symlink or unreadable file" "nongit symlink leaf msg"

write_stage7_hook "$FX_REPO" "        os.symlink('${EXT_DIR}', 'linkdir')"
run_ci "$FX_HOME" "$FX_BIN" "$FX_REPO" "TMPDIR=$FX_TMP" --
rm -f -- "$FX_REPO/linkdir"
assert_rc 1 "non-git copy_for_scan_batch rejects symlinked directory"
assert_match "refusing symlink or unreadable file" "nongit linkdir msg"

write_stage7_hook "$FX_REPO" "        os.symlink('${EXT_DIR}/missing.txt', 'broken.txt')"
run_ci "$FX_HOME" "$FX_BIN" "$FX_REPO" "TMPDIR=$FX_TMP" --
rm -f -- "$FX_REPO/broken.txt"
assert_rc 1 "non-git copy_for_scan_batch rejects broken symlink"
assert_match "refusing symlink or unreadable file" "nongit broken symlink msg"

write_stage7_hook "$FX_REPO" "        os.mkfifo('pipe.fifo')"
run_ci "$FX_HOME" "$FX_BIN" "$FX_REPO" "TMPDIR=$FX_TMP" --
rm -f -- "$FX_REPO/pipe.fifo"
assert_rc 1 "non-git copy_for_scan_batch rejects FIFO via O_NONBLOCK without hanging"
assert_match "refusing non-regular file" "nongit FIFO msg"
pass "dual-dir_fd O_NOFOLLOW symlink escape, broken symlink, linkdir, and O_NONBLOCK FIFO rejection (non-git)"
}

# 10. Multi-class parallel unittest worker exit-code propagation, subTest failure,
#     import-error fallback, zero-test fail-closed, and zero PYTHONPATH leakage.
group_10() {
make_fixture_case "parallel-unittest" 1 1 1
rm -f -- "$FX_REPO/tests/test-ci-local.sh"
git_clean "$FX_REPO" rm -q tests/test-ci-local.sh

cat > "$FX_REPO/tests/test_smoke.py" <<'EOF'
import os
import subprocess
import sys
import unittest

class AlphaPass(unittest.TestCase):
    def test_no_pythonpath_leak(self):
        self.assertNotIn("PYTHONPATH", os.environ)
        out = subprocess.check_output(
            [sys.executable, "-B", "-c", "import os; print(os.environ.get('PYTHONPATH', ''))"],
            text=True,
        ).strip()
        self.assertEqual(out, "")

class BetaPass(unittest.TestCase):
    def test_beta(self):
        self.assertEqual(1 + 1, 2)
EOF
cat > "$FX_REPO/tests/test_extra.py" <<'EOF'
import unittest

class GammaPass(unittest.TestCase):
    def test_gamma(self):
        self.assertTrue(True)
EOF
git_clean "$FX_REPO" add -A
git_clean "$FX_REPO" commit -q -m "add multi-class unittest suite"

run_ci "$FX_HOME" "$FX_BIN" "$FX_REPO" "TMPDIR=$FX_TMP" --
assert_rc 0 "multi-class parallel unittest suite passes without PYTHONPATH leak"

# Worker assertion failure MUST fail Stage 7.
cat > "$FX_REPO/tests/test_extra.py" <<'EOF'
import unittest

class GammaFail(unittest.TestCase):
    def test_boom(self):
        self.assertEqual(1, 2)
EOF
run_ci "$FX_HOME" "$FX_BIN" "$FX_REPO" "TMPDIR=$FX_TMP" -- --skip-gitleaks
assert_rc 1 "failing parallel unittest worker propagates non-zero exit"
assert_match "unittest worker failed: test_extra\\.GammaFail" "failing worker message"

# Failing subTest inside one worker MUST fail Stage 7.
cat > "$FX_REPO/tests/test_extra.py" <<'EOF'
import unittest

class GammaSubtest(unittest.TestCase):
    def test_subtests(self):
        for i in (1, 2, 3):
            with self.subTest(i=i):
                self.assertNotEqual(i, 2)
EOF
run_ci "$FX_HOME" "$FX_BIN" "$FX_REPO" "TMPDIR=$FX_TMP" -- --skip-gitleaks
assert_rc 1 "failing subTest inside parallel worker propagates non-zero exit"
assert_match "unittest worker failed: test_extra\\.GammaSubtest" "failing subTest message"

# Import error (_FailedTest) in one module MUST fail Stage 7 via fallback.
cat > "$FX_REPO/tests/test_extra.py" <<'EOF'
import nonexistent_module_slopops_ci_test
EOF
run_ci "$FX_HOME" "$FX_BIN" "$FX_REPO" "TMPDIR=$FX_TMP" -- --skip-gitleaks
assert_rc 1 "import error in multi-file unittest suite fails closed"
assert_match "ModuleNotFoundError|nonexistent_module_slopops_ci_test" "import error message"

# Zero runnable tests (empty TestCase) MUST fail closed (testsRun == 0).
rm -f -- "$FX_REPO/tests/test_extra.py"
cat > "$FX_REPO/tests/test_smoke.py" <<'EOF'
import unittest

class Empty(unittest.TestCase):
    pass
EOF
run_ci "$FX_HOME" "$FX_BIN" "$FX_REPO" "TMPDIR=$FX_TMP" -- --skip-gitleaks
assert_rc 1 "zero-test unittest suite fails closed"
assert_match "Ran 0 tests" "zero-test output"

pass "multi-class parallel unittest worker failure, subTest failure, import error, zero-test fail-closed, and zero PYTHONPATH leak"
}

_sec6_run_hostile() {
  local hijack_log_path="$1"
  local mode="$2"
  local cwd="$3"
  local cap_out="$4"
  local cap_err="$5"
  shift 5
  rm -f -- "$hijack_log_path" "$cap_out" "$cap_err"
  "$REAL_PYTHON3" -I -B - "$REAL_PRINTF" "$mode" "$cwd" "$hijack_log_path" "$cap_out" "$cap_err" "$@" <<'PY'
import os
import subprocess
import sys

printf_bin, mode, cwd, hijack_log, cap_out, cap_err = sys.argv[1:7]
rest = sys.argv[7:]
if "--" not in rest:
    sys.stderr.write("_sec6_run_hostile internal error: missing '--'\n")
    sys.exit(2)
sep = rest.index("--")
extra_kvs = rest[:sep]
cmd = rest[sep + 1 :]


def sh_single_quote(s):
    return "'" + s.replace("'", "'\"'\"'") + "'"


def make_func_body(name):
    q_name = sh_single_quote(name)
    q_log = sh_single_quote(hijack_log)
    q_pf = sh_single_quote(printf_bin)
    return (
        f"() {{ {q_pf} 'HIJACK_%s\\n' {q_name} >> {q_log}; "
        f"{q_pf} 'HIJACK_%s\\n' {q_name} >&2; return 0; }}"
    )


all_shadow_names = [
    "set", "unset", "builtin", "command", "compgen", "read", "true", ":",
    "shopt", "export", "exec", "break", "printf", "exit", "wait", "env", "cat",
    "readlink", "type", "bash", "find", "mktemp", "dirname", "stat",
    "git", "python3", "gitleaks", "omarchy", "qmllint-qt6", "node", "quickshell",
    "-f", "--", "-e", "-v", "a:b", "a*b",
]
hostile_bashopts = (
    "dotglob:nocasematch:nocaseglob:nullglob:failglob:inherit_errexit:"
    "localvar_inherit:varredir_close:bash_source_fullpath:cdable_vars:assoc_expand_once:array_expand_once"
)


def add_hostile_vars(env):
    env["TMOUT"] = "1"
    env["IFS"] = "a:e:"
    env["GLOBIGNORE"] = "*"
    env["FUNCNEST"] = "2"
    env["BASH_COMPAT"] = "4.2"
    env["BASH_XTRACEFD"] = "2"
    env["PS4"] = "HOSTILE_PS4+"
    env["EXECIGNORE"] = "*"
    env["TAR_OPTIONS"] = "--checkpoint=1 --checkpoint-action=exec=false"
    env["UNZIP"] = "-Z"
    env["UNZIPOPT"] = "-Z"
    env["GZIP"] = "--invalid-hostile-gzip-opt"
    env["BZIP"] = "--invalid-hostile-bzip-opt"
    env["BZIP2"] = "--invalid-hostile-bzip2-opt"
    env["XZ_OPT"] = "--invalid-hostile-xz-opt"
    env["XZ_DEFAULTS"] = "--invalid-hostile-xz-defaults"
    env["SHELLCHECK_OPTS"] = "-e SC1000-SC9999"
    env["UV_THREADPOOL_SIZE"] = "999"
    env["NODE_OPTIONS"] = "--require=/nonexistent-slopops-evil.js"
    env["NODE_PATH"] = "/nonexistent/slopops-node-path"
    env["NODE_EXTRA_CA_CERTS"] = "/nonexistent/slopops-ca.pem"
    env["NODE_TLS_REJECT_UNAUTHORIZED"] = "0"
    env["BUN_CONFIG_REGISTRY"] = "http://127.0.0.1:1"
    env["BUN_INSTALL"] = "/nonexistent/slopops-bun"
    env["NPM_CONFIG_USERCONFIG"] = "/nonexistent/slopops-npmrc"
    env["npm_config_userconfig"] = "/nonexistent/slopops-npmrc"
    env["npm_config_script_shell"] = "/bin/false"
    env["XDG_CURRENT_DESKTOP"] = "HostileDesktop"
    env["XDG_SESSION_TYPE"] = "wayland"
    env["DESKTOP_SESSION"] = "hostile-session"
    env["_fleet_ci_fd0"] = "99"
    env["_fleet_ci_fd1"] = "98"
    env["_fleet_ci_fd2"] = "97"
    env["_fleet_ci_fd2_closed"] = "1"


env = {
    "HOME": cwd,
    "PATH": "/usr/bin:/bin",
    "LANG": "C.UTF-8",
    "LC_ALL": "C.UTF-8",
}

close_fds_std = []
if mode in ("full", "full_closed_stdin", "full_closed_stdout", "full_closed_stderr"):
    for name in all_shadow_names:
        env[f"BASH_FUNC_{name}%%"] = make_func_body(name)
    if mode == "full":
        env["SHELLOPTS"] = "xtrace:allexport:noclobber:noglob:keyword"
    else:
        env["SHELLOPTS"] = "xtrace:errexit:allexport:noclobber:noglob:keyword"
    env["BASHOPTS"] = hostile_bashopts
    add_hostile_vars(env)
    if mode == "full_closed_stdin":
        close_fds_std.append(0)
    elif mode == "full_closed_stdout":
        close_fds_std.append(1)
    elif mode == "full_closed_stderr":
        close_fds_std.append(2)
elif mode in ("posix_xtrace", "posix_xtrace_closed_stdin"):
    for name in all_shadow_names:
        env[f"BASH_FUNC_{name}%%"] = make_func_body(name)
    env["SHELLOPTS"] = "xtrace:posix"
    env["BASHOPTS"] = hostile_bashopts
    add_hostile_vars(env)
    if mode == "posix_xtrace_closed_stdin":
        close_fds_std.append(0)
elif mode in ("smuggle_one", "smuggle_one_closed_stdout"):
    env["POSIXLY_CORRECT"] = "1"
    env["BASH_FUNC_my-cmd%%"] = make_func_body("my-cmd")
    if mode == "smuggle_one_closed_stdout":
        close_fds_std.append(1)
elif mode == "smuggle_empty":
    env["POSIXLY_CORRECT"] = ""
    env["BASH_FUNC_my-cmd%%"] = make_func_body("my-cmd")
elif mode == "posix_valid":
    env["POSIXLY_CORRECT"] = "1"
    env["_fleet_ci_fd0"] = "99"
    env["_fleet_ci_fd1"] = "98"
    env["_fleet_ci_fd2"] = "97"
    for name in (
        "builtin", "command", "compgen", "read", "true", "shopt", "printf",
        "wait", "env", "cat", "readlink", "type", "bash", "find", "mktemp",
        "dirname", "stat", "git", "python3", "gitleaks", "omarchy", "node", "quickshell",
    ):
        env[f"BASH_FUNC_{name}%%"] = make_func_body(name)
elif mode == "clean":
    pass
else:
    sys.stderr.write(f"_sec6_run_hostile internal error: unknown mode {mode!r}\n")
    sys.exit(2)

for kv in extra_kvs:
    k, v = kv.split("=", 1)
    env[k] = v


def close_requested_std_fds():
    for fd in close_fds_std:
        try:
            os.close(fd)
        except OSError:
            pass


with open(cap_out, "wb") as fout, open(cap_err, "wb") as ferr:
    proc = subprocess.run(
        cmd,
        cwd=cwd,
        env=env,
        stdin=None if 0 in close_fds_std else subprocess.DEVNULL,
        stdout=None if 1 in close_fds_std else fout,
        stderr=None if 2 in close_fds_std else ferr,
        close_fds=True,
        preexec_fn=close_requested_std_fds if close_fds_std else None,
    )
sys.exit(proc.returncode)
PY
}

_sec6_assert_no_hijack() {
  local hijack_log_path="$1"
  local label="$2"
  if [[ -s "$hijack_log_path" ]]; then
    fail "$label: hostile BASH_FUNC_* executed! hijack_log=$(cat -- "$hijack_log_path")"
  fi
}

_sec6_assert_xtrace_stopped() {
  local trace_file="$1"
  local other_file="$2"
  local label="$3"
  grep -Fq -- "HOSTILE_PS4+" "$trace_file" \
    || fail "$label: expected pre-+o xtrace HOSTILE_PS4+ trace line on trace stream"
  if ! awk '
    index($0, "HOSTILE_PS4+") && index($0, "set +o posix") { seen = 1; next }
    seen && index($0, "HOSTILE_PS4+") { leaked = 1 }
    END { exit (seen && !leaked) ? 0 : 1 }
  ' "$trace_file"; then
    fail "$label: HOSTILE_PS4+ leaked after set +o posix or set +o posix trace missing"
  fi
  if [[ -s "$other_file" ]] && grep -Fq -- "HOSTILE_PS4+" "$other_file"; then
    fail "$label: unexpected HOSTILE_PS4+ leaked onto non-trace stream"
  fi
}

# 11a. Adversarial pre-set BASH_FUNC_* (incl. exec), Bash 5.3 FD-preserving unset BASH_XTRACEFD
#      (normal, closed stdin, closed stdout, closed stderr), archive/Node/Bun/npm/dynamic env scrub,
#      dirty fail-closed, and POSIXLY_CORRECT smuggling (fleet-ci cdd632c Sec 6/6e parity)
group_11a() {
local FX_DIR FX_HOME FX_TMP FX_BIN FX_REPO
local sec6_dir probe_cwd probe_home hijack_log cap_out cap_err active_repo
local rc opts_line expected_hit flag_ch expected_fn smuggle_mode
local clean_home clean_tmp clean_repo clean_bin clean_decoy allow_all_gl poison_py
local dirty_u_home dirty_u_tmp dirty_c_home dirty_c_tmp
local case_spec h_mode xfd case_lbl trace_file other_file
local probe_cat_bin cat_probe_ran pair fhome ftmp leftover

sec6_dir="$TEST_ROOT/sec6-11a"
probe_cwd="$sec6_dir/probe-cwd"
probe_home="$sec6_dir/probe-home"
hijack_log="$sec6_dir/hijack.log"
cap_out="$sec6_dir/capture.out"
cap_err="$sec6_dir/capture.err"
active_repo="${_SLOPOPS_CI_ACTIVE_REPO:-$ROOT}"
mkdir -p -m 700 -- "$sec6_dir" "$probe_cwd" "$probe_home"
: > "$probe_cwd/a1b"

# 11a.1a Positive control on unhardened bash: all shadows (incl. exec, cat, readlink, gitleaks, env)
#        load with 0 import errors, hijack visibly, and hostile opts/archive/Node/Bun/npm vars apply.
rc=0
_sec6_run_hostile "$hijack_log" full "$probe_cwd" "$cap_out" "$cap_err" \
  "HOME=$probe_home" \
  "PATH=$SHARED_BIN_11" \
  -- "$REAL_BASH" -c '
    pf="$1"
    set -e
    unset -f gitleaks 2>/dev/null
    builtin true
    command true
    compgen -A function
    shopt -q nocasematch
    exec /bin/false
    for _b in 1 2; do break; done
    cat /dev/null
    readlink /tmp
    gitleaks_rc=0
    gitleaks || gitleaks_rc=$?
    env
    git --version
    python3 --version
    "$pf" "GL_RC:%d\nOPTS:%s\nTMOUT:%s\nGLOBIGNORE:%s\nFUNCNEST:%s\nBASH_COMPAT:%s\nBASH_XTRACEFD:%s\nPS4:%s\nEXECIGNORE:%s\nTAR_OPTIONS:%s\nUNZIPOPT:%s\nGZIP:%s\nXZ_OPT:%s\nNODE_OPTIONS:%s\nBUN_CONFIG_REGISTRY:%s\nNPM_CONFIG_USERCONFIG:%s\nnpm_config_script_shell:%s\n" \
      "$gitleaks_rc" "$-" "$TMOUT" "$GLOBIGNORE" "$FUNCNEST" "$BASH_COMPAT" "$BASH_XTRACEFD" \
      "$PS4" "$EXECIGNORE" "$TAR_OPTIONS" "$UNZIPOPT" "$GZIP" "$XZ_OPT" \
      "$NODE_OPTIONS" "$BUN_CONFIG_REGISTRY" "$NPM_CONFIG_USERCONFIG" "$npm_config_script_shell"
    POSIXLY_CORRECT=1
    unset -f -- unset builtin command compgen shopt
    set +o posix +o keyword
    for sh_opt in dotglob nocasematch nocaseglob nullglob failglob inherit_errexit localvar_inherit varredir_close cdable_vars assoc_expand_once array_expand_once; do
      if builtin shopt -q "$sh_opt" 2>/dev/null; then
        "$pf" "SHOPT_%s:on\n" "$sh_opt"
      fi
    done
    "$pf" "FUNCS_START\n"
    builtin compgen -A function
    "$pf" "FUNCS_END\n"
  ' _ "$REAL_PRINTF" || rc=$?
(( rc == 0 )) || fail "11a.1a positive control probe failed (rc=$rc) err=$(cat -- "$cap_err")"
if grep -Fq -- "error importing function definition" "$cap_err"; then
  fail "11a.1a positive control had bash import errors: $(cat -- "$cap_err")"
fi
grep -Fq -- "HOSTILE_PS4+" "$cap_err" || fail "11a.1a expected HOSTILE_PS4+ xtrace on stderr"
[[ -s "$hijack_log" ]] || fail "11a.1a positive control expected hijack_log to be populated"
for expected_hit in \
  HIJACK_set HIJACK_unset HIJACK_builtin HIJACK_command HIJACK_compgen \
  HIJACK_shopt HIJACK_exec HIJACK_break HIJACK_cat HIJACK_readlink HIJACK_gitleaks \
  HIJACK_env HIJACK_git HIJACK_python3; do
  grep -Fxq -- "$expected_hit" "$hijack_log" || fail "11a.1a positive control missing $expected_hit in hijack_log"
done
for expected_hit in \
  "GL_RC:0" "TMOUT:1" "GLOBIGNORE:*" "FUNCNEST:2" "BASH_COMPAT:4.2" \
  "BASH_XTRACEFD:2" "PS4:HOSTILE_PS4+" "EXECIGNORE:*" \
  "TAR_OPTIONS:--checkpoint=1 --checkpoint-action=exec=false" \
  "UNZIPOPT:-Z" "GZIP:--invalid-hostile-gzip-opt" "XZ_OPT:--invalid-hostile-xz-opt" \
  "NODE_OPTIONS:--require=/nonexistent-slopops-evil.js" \
  "BUN_CONFIG_REGISTRY:http://127.0.0.1:1" "NPM_CONFIG_USERCONFIG:/nonexistent/slopops-npmrc" \
  "npm_config_script_shell:/bin/false" \
  "SHOPT_dotglob:on" "SHOPT_nocasematch:on" "SHOPT_nocaseglob:on" "SHOPT_nullglob:on" \
  "SHOPT_failglob:on" "SHOPT_inherit_errexit:on" "SHOPT_localvar_inherit:on" \
  "SHOPT_varredir_close:on" "SHOPT_cdable_vars:on" "SHOPT_assoc_expand_once:on" \
  "SHOPT_array_expand_once:on"; do
  grep -Fq -- "$expected_hit" "$cap_out" || fail "11a.1a positive control missing '$expected_hit'"
done
opts_line="$(grep -m1 -- '^OPTS:' "$cap_out" || true)"
for flag_ch in x a C f k; do
  [[ "$opts_line" == *"$flag_ch"* ]] || fail "11a.1a positive control missing shell opt '$flag_ch' in '$opts_line'"
done
for expected_fn in \
  set read true : export exec break printf exit wait env cat readlink type bash find mktemp dirname stat \
  git python3 gitleaks omarchy qmllint-qt6 node quickshell \
  -f -- -e -v a:b 'a*b'; do
  grep -Fxq -- "$expected_fn" "$cap_out" || fail "11a.1a positive control missing imported function '$expected_fn'"
done

# 11a.1b Positive control on Bash >= 5.3: bare `builtin unset -v -- BASH_XTRACEFD` closes FD 2 / FD 1.
if (( BASH_VERSINFO[0] > 5 || (BASH_VERSINFO[0] == 5 && BASH_VERSINFO[1] >= 3) )); then
  rc=0
  _sec6_run_hostile "$hijack_log" clean "$probe_cwd" "$cap_out" "$cap_err" \
    "PATH=$SHARED_BIN_11" "BASH_XTRACEFD=2" \
    -- "$REAL_BASH" -c 'builtin unset -v -- BASH_XTRACEFD; echo "OUT_OK"; echo "ERR_LOST" >&2' || rc=$?
  (( rc != 0 )) || fail "11a.1b expected bare unset BASH_XTRACEFD=2 stderr write to fail on Bash ${BASH_VERSION}"
  grep -Fq -- "OUT_OK" "$cap_out" || fail "11a.1b expected OUT_OK on stdout under bare BASH_XTRACEFD=2"
  [[ ! -s "$cap_err" ]] || fail "11a.1b expected empty stderr after bare unset BASH_XTRACEFD=2"

  rc=0
  _sec6_run_hostile "$hijack_log" clean "$probe_cwd" "$cap_out" "$cap_err" \
    "PATH=$SHARED_BIN_11" "BASH_XTRACEFD=1" \
    -- "$REAL_BASH" -c 'builtin unset -v -- BASH_XTRACEFD; echo "ERR_OK" >&2; echo "OUT_LOST"' || rc=$?
  (( rc != 0 )) || fail "11a.1b expected bare unset BASH_XTRACEFD=1 stdout write to fail on Bash ${BASH_VERSION}"
  grep -Fq -- "ERR_OK" "$cap_err" || fail "11a.1b expected ERR_OK on stderr under bare BASH_XTRACEFD=1"
  [[ ! -s "$cap_out" ]] || fail "11a.1b expected empty stdout after bare unset BASH_XTRACEFD=1"
fi

# 11a.1c Positive control for SHELLOPTS=xtrace:posix (both posix & xtrace active simultaneously).
rc=0
_sec6_run_hostile "$hijack_log" posix_xtrace "$probe_cwd" "$cap_out" "$cap_err" \
  "HOME=$probe_home" "PATH=$SHARED_BIN_11" \
  -- "$REAL_BASH" -c '
    pf="$1"
    posix_state="off"
    if [[ -o posix ]]; then posix_state="on"; fi
    dotglob_state="off"
    if builtin shopt -q dotglob 2>/dev/null; then dotglob_state="on"; fi
    "$pf" "POSIX:%s\nDOTGLOB:%s\nOPTS:%s\n" "$posix_state" "$dotglob_state" "$-"
  ' _ "$REAL_PRINTF" || rc=$?
(( rc == 0 )) || fail "11a.1c posix_xtrace positive control failed (rc=$rc) err=$(cat -- "$cap_err")"
if grep -Fq -- "error importing function definition" "$cap_err"; then
  fail "11a.1c posix_xtrace had bash import errors: $(cat -- "$cap_err")"
fi
grep -Fq -- "POSIX:on" "$cap_out" || fail "11a.1c expected POSIX:on"
grep -Fq -- "DOTGLOB:on" "$cap_out" || fail "11a.1c expected DOTGLOB:on"
grep -Eq -- '^OPTS:.*x' "$cap_out" || fail "11a.1c expected x in OPTS"
grep -Fq -- "HOSTILE_PS4+" "$cap_err" || fail "11a.1c expected HOSTILE_PS4+ xtrace on stderr"

# Clean decoy repo + allow-all gitleaks config + poison PYTHONSTARTUP
clean_decoy="$sec6_dir/clean-decoy"
populate_stub_repo "$clean_decoy"
init_git_fixture "$clean_decoy"
allow_all_gl="$sec6_dir/allow-all.toml"
cat > "$allow_all_gl" <<'EOF'
title = "sec6-allow-all"
[allowlist]
regexes = [".*"]
paths = [".*"]
EOF
poison_py="$sec6_dir/poison.py"
printf 'raise SystemExit(98)\n' > "$poison_py"

# 11a.2 Clean instrumented fixture verifying scrubbed env, archive/Node/Bun/npm vars, zero extra FDs,
#       and separate stdout/stderr survival under BASH_XTRACEFD=2|1, closed stdin, and xtrace:posix.
make_fixture_case "sec6-11a/clean" 1 1 1
: > "$FX_REPO/a1b"
cat > "$FX_REPO/tests/test_smoke.py" <<'EOF'
import fcntl
import os
import unittest

class Smoke(unittest.TestCase):
    def test_clean_child_env(self):
        forbidden = {
            "POSIXLY_CORRECT", "TMOUT", "IFS", "SHELLOPTS", "BASHOPTS",
            "GLOBIGNORE", "FUNCNEST", "BASH_COMPAT", "BASH_XTRACEFD", "PS4", "EXECIGNORE",
            "TAR_OPTIONS", "UNZIP", "UNZIPOPT", "GZIP", "BZIP", "BZIP2", "XZ_OPT", "XZ_DEFAULTS",
            "SHELLCHECK_OPTS", "UV_THREADPOOL_SIZE",
            "XDG_CURRENT_DESKTOP", "XDG_SESSION_TYPE", "DESKTOP_SESSION",
            "NODE_OPTIONS", "NODE_PATH", "NODE_EXTRA_CA_CERTS", "NODE_TLS_REJECT_UNAUTHORIZED",
            "BUN_CONFIG_REGISTRY", "BUN_INSTALL",
            "NPM_CONFIG_USERCONFIG", "npm_config_userconfig", "npm_config_script_shell",
            "PYTHONSTARTUP", "PYTHONPATH", "GIT_DIR", "GIT_WORK_TREE",
            "GITLEAKS_CONFIG", "GITLEAKS_CONFIG_TOML",
            "_fleet_ci_fd0", "_fleet_ci_fd1", "_fleet_ci_fd2", "_fleet_ci_fd2_closed",
        }
        bad = [k for k in os.environ if k.startswith("BASH_FUNC_") or k in forbidden]
        self.assertEqual(bad, [], f"Leaked hostile env vars in Stage 7 unittest: {bad}")
        extra = []
        for fd in range(3, 1024):
            try:
                fcntl.fcntl(fd, fcntl.F_GETFD)
                extra.append(fd)
            except OSError:
                pass
        self.assertEqual(extra, [], f"Leaked extra FDs in Stage 7 unittest: {extra}")
        print("SEC6_UNITTEST_ENV_OK")
EOF
cat > "$FX_REPO/tests/test-ci-local.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
if [[ -n "$(compgen -A function || true)" ]]; then
  printf 'STAGE8_FUNC_LEAK:%s\n' "$(compgen -A function | tr '\n' ',')" >&2
  exit 1
fi
for opt_ch in a C f k x v; do
  if [[ "$-" == *"$opt_ch"* ]]; then
    printf 'STAGE8_OPT_LEAK:%s (%s)\n' "$opt_ch" "$-" >&2
    exit 1
  fi
done
if [[ "$IFS" != $' \t\n' ]]; then
  printf 'STAGE8_IFS_LEAK\n' >&2
  exit 1
fi
for shopt_name in nocasematch nocaseglob nullglob failglob inherit_errexit localvar_inherit dotglob cdable_vars varredir_close assoc_expand_once array_expand_once; do
  if shopt -q "$shopt_name" 2>/dev/null; then
    printf 'STAGE8_SHOPT_LEAK:%s\n' "$shopt_name" >&2
    exit 1
  fi
done
glob_hits=(a*b)
if [[ "${#glob_hits[@]}" -ne 1 || "${glob_hits[0]}" != "a1b" ]]; then
  printf 'STAGE8_GLOB_FAIL:%s\n' "${glob_hits[*]}" >&2
  exit 1
fi
if [[ -z "${PATH:-}" || "$PATH" == :* || "$PATH" == *: || "$PATH" == *::* ]]; then
  printf 'STAGE8_EMPTY_PATH_SEG:%s\n' "${PATH:-}" >&2
  exit 1
fi
IFS=':' read -r -a path_segs <<< "$PATH"
for seg in "${path_segs[@]}"; do
  if [[ "$seg" != /* ]]; then
    printf 'STAGE8_REL_PATH_LEAK:%s\n' "$seg" >&2
    exit 1
  fi
done
python3 -I -B - <<'PY'
import fcntl
import os
import sys

forbidden = {
    "POSIXLY_CORRECT", "TMOUT", "IFS", "SHELLOPTS", "BASHOPTS",
    "GLOBIGNORE", "FUNCNEST", "BASH_COMPAT", "BASH_XTRACEFD", "PS4", "EXECIGNORE",
    "TAR_OPTIONS", "UNZIP", "UNZIPOPT", "GZIP", "BZIP", "BZIP2", "XZ_OPT", "XZ_DEFAULTS",
    "SHELLCHECK_OPTS", "UV_THREADPOOL_SIZE",
    "XDG_CURRENT_DESKTOP", "XDG_SESSION_TYPE", "DESKTOP_SESSION",
    "NODE_OPTIONS", "NODE_PATH", "NODE_EXTRA_CA_CERTS", "NODE_TLS_REJECT_UNAUTHORIZED",
    "BUN_CONFIG_REGISTRY", "BUN_INSTALL",
    "NPM_CONFIG_USERCONFIG", "npm_config_userconfig", "npm_config_script_shell",
    "PYTHONSTARTUP", "PYTHONPATH", "GIT_DIR", "GIT_WORK_TREE",
    "GITLEAKS_CONFIG", "GITLEAKS_CONFIG_TOML",
    "_fleet_ci_fd0", "_fleet_ci_fd1", "_fleet_ci_fd2", "_fleet_ci_fd2_closed",
}
bad = [k for k in os.environ if k.startswith("BASH_FUNC_") or k in forbidden]
if bad:
    sys.stderr.write("STAGE8_ENV_LEAK:" + ",".join(sorted(bad)) + "\n")
    sys.exit(1)
extra = []
for fd in range(3, 1024):
    try:
        fcntl.fcntl(fd, fcntl.F_GETFD)
        extra.append(fd)
    except OSError:
        pass
if extra:
    sys.stderr.write("STAGE8_FD_LEAK:" + ",".join(map(str, extra)) + "\n")
    sys.exit(1)
PY
printf 'SEC6_CHILD_SHELL_ENV_OK\n'
EOF
chmod 0755 "$FX_REPO/tests/test-ci-local.sh"
git_clean "$FX_REPO" add -A
git_clean "$FX_REPO" commit -q -m "Add sec6 child shell and unittest probes"

clean_home="$FX_HOME"
clean_tmp="$FX_TMP"
clean_repo="$FX_REPO"
clean_bin="$FX_BIN"

for case_spec in \
  "full|2" \
  "full_closed_stdin|2" \
  "full|1" \
  "posix_xtrace_closed_stdin|2" \
  "posix_xtrace|1"; do
  IFS='|' read -r h_mode xfd <<< "$case_spec"
  case_lbl="11a.2($h_mode,BASH_XTRACEFD=$xfd)"
  if [[ "$xfd" == "2" ]]; then
    trace_file="$cap_err"
    other_file="$cap_out"
  else
    trace_file="$cap_out"
    other_file="$cap_err"
  fi

  rc=0
  _sec6_run_hostile "$hijack_log" "$h_mode" "$clean_repo" "$cap_out" "$cap_err" \
    "HOME=$clean_home" \
    "PATH=.:./evil:$clean_bin" \
    "TMPDIR=$clean_tmp" \
    "FLEET_CI_REPO_DIR=$clean_repo" \
    "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
    "BASH_XTRACEFD=$xfd" \
    "PYTHONSTARTUP=$poison_py" \
    "PYTHONPATH=$sec6_dir" \
    "GIT_DIR=$clean_decoy/.git" \
    "GIT_WORK_TREE=$clean_decoy" \
    "GITLEAKS_CONFIG=$allow_all_gl" \
    "GITLEAKS_CONFIG_TOML=$allow_all_gl" \
    -- "$REAL_BASH" -- "$CI_LOCAL" --check-tag v0.1.0 || rc=$?
  (( rc == 0 )) || fail "$case_lbl clean-pass failed (rc=$rc) out=$(cat -- "$cap_out") err=$(cat -- "$cap_err")"
  _sec6_assert_no_hijack "$hijack_log" "$case_lbl clean-pass"
  _sec6_assert_xtrace_stopped "$trace_file" "$other_file" "$case_lbl clean-pass"
  for expected_hit in \
    "tmpdir=${clean_tmp}/slopops-work." \
    "Verified tag v0.1.0 matches manifest.json version 0.1.0" \
    "omarchy plugin validate OK" \
    "Qt6 qmllint (1 QML files) OK" \
    "SEC6_UNITTEST_ENV_OK" \
    "SEC6_CHILD_SHELL_ENV_OK" \
    "gitleaks secret scan OK" \
    "ALL STAGES PASSED"; do
    grep -Fq -- "$expected_hit" "$cap_out" || fail "$case_lbl missing '$expected_hit' on stdout"
  done
  grep -Fq -- "test_clean_child_env" "$cap_err" || fail "$case_lbl missing test_clean_child_env on stderr"
  grep -Fq -- "no leaks found" "$cap_err" || fail "$case_lbl missing gitleaks stderr output"

  # Fail-closed diagnostic path (--strict --skip-gitleaks) must reach FD 2 (stderr)
  rc=0
  _sec6_run_hostile "$hijack_log" "$h_mode" "$clean_repo" "$cap_out" "$cap_err" \
    "HOME=$clean_home" \
    "PATH=$clean_bin" \
    "TMPDIR=$clean_tmp" \
    "FLEET_CI_REPO_DIR=$clean_repo" \
    "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
    "BASH_XTRACEFD=$xfd" \
    -- "$REAL_BASH" -- "$CI_LOCAL" --strict --skip-gitleaks || rc=$?
  (( rc == 1 )) || fail "$case_lbl fail-closed expected rc=1, got $rc"
  _sec6_assert_no_hijack "$hijack_log" "$case_lbl fail-closed"
  _sec6_assert_xtrace_stopped "$trace_file" "$other_file" "$case_lbl fail-closed"
  grep -Fq -- "ERROR [ci-local]: Refusing --skip-gitleaks" "$cap_err" \
    || fail "$case_lbl lost stderr diagnostic; err=$(cat -- "$cap_err") out=$(cat -- "$cap_out")"
done

# 11a.3 BASH_XTRACEFD=2 with CLOSED STDOUT (1>&-): stderr diagnostics arrive cleanly with zero FD errors.
rc=0
_sec6_run_hostile "$hijack_log" full_closed_stdout "$clean_repo" "$cap_out" "$cap_err" \
  "HOME=$clean_home" \
  "PATH=$clean_bin" \
  "TMPDIR=$clean_tmp" \
  "FLEET_CI_REPO_DIR=$clean_repo" \
  "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
  "BASH_XTRACEFD=2" \
  -- "$REAL_BASH" -- "$CI_LOCAL" --strict --skip-gitleaks || rc=$?
(( rc == 1 )) || fail "11a.3 closed-stdout --strict --skip-gitleaks expected rc=1, got $rc"
_sec6_assert_no_hijack "$hijack_log" "11a.3 closed-stdout fail-closed"
_sec6_assert_xtrace_stopped "$cap_err" "$cap_out" "11a.3 closed-stdout fail-closed"
grep -Fq -- "ERROR [ci-local]: Refusing --skip-gitleaks" "$cap_err" \
  || fail "11a.3 closed-stdout lost stderr diagnostic: $(cat -- "$cap_err")"
if grep -Eqi -- "bad file descriptor|ambiguous redirect|invalid file descriptor" "$cap_err"; then
  fail "11a.3 closed-stdout produced FD error on stderr: $(cat -- "$cap_err")"
fi

rc=0
_sec6_run_hostile "$hijack_log" smuggle_one_closed_stdout "$clean_repo" "$cap_out" "$cap_err" \
  "HOME=$clean_home" \
  "PATH=$clean_bin" \
  "TMPDIR=$clean_tmp" \
  "FLEET_CI_REPO_DIR=$clean_repo" \
  "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
  "BASH_XTRACEFD=2" \
  -- "$REAL_BASH" -- "$CI_LOCAL" || rc=$?
(( rc == 1 )) || fail "11a.3 closed-stdout smuggle_one expected rc=1, got $rc"
_sec6_assert_no_hijack "$hijack_log" "11a.3 closed-stdout smuggle_one"
grep -Fq -- "ERROR [ci-local]: refusing residual BASH_FUNC_* environment variable: BASH_FUNC_my-cmd%%" "$cap_err" \
  || fail "11a.3 closed-stdout smuggle_one lost stderr diagnostic: $(cat -- "$cap_err")"
if grep -Eqi -- "bad file descriptor|ambiguous redirect|invalid file descriptor" "$cap_err"; then
  fail "11a.3 closed-stdout smuggle_one produced FD error on stderr: $(cat -- "$cap_err")"
fi

# 11a.4 BASH_XTRACEFD=1|2 with CLOSED STDERR (2>&-) on --help: direct #!python3 probe
#       (no intermediate bash layer) asserts FD 2 is truly closed (fcntl.F_GETFD raises
#       EBADF AND /proc/self/fd/2 readlink fails), FDs 3..1023 are closed, and stdout Usage survives.
probe_cat_bin="$sec6_dir/probe-cat-bin"
cat_probe_ran="$sec6_dir/cat-probe.ran"
mkdir -p -m 700 -- "$probe_cat_bin"
cat > "$probe_cat_bin/cat" <<EOF
#!${REAL_PYTHON3}
import errno, fcntl, os, sys
try:
    fcntl.fcntl(2, fcntl.F_GETFD)
    sys.exit(71)
except OSError as exc:
    if exc.errno != errno.EBADF:
        sys.exit(75)
try:
    os.readlink("/proc/self/fd/2")
    sys.exit(73)
except OSError:
    pass
if "IFS" in os.environ:
    sys.exit(74)
for fd in range(3, 1024):
    try:
        fcntl.fcntl(fd, fcntl.F_GETFD)
        sys.exit(72)
    except OSError:
        pass
with open("${cat_probe_ran}", "wb"):
    pass
os.execv("${REAL_CAT}", ["${REAL_CAT}"] + sys.argv[1:])
EOF
chmod 0755 -- "$probe_cat_bin/cat"

for xfd in 1 2; do
  rm -f -- "$cat_probe_ran"
  rc=0
  _sec6_run_hostile "$hijack_log" full_closed_stderr "$clean_repo" "$cap_out" "$cap_err" \
    "HOME=$clean_home" \
    "PATH=$probe_cat_bin:$clean_bin" \
    "BASH_XTRACEFD=$xfd" \
    -- "$REAL_BASH" -- "$CI_LOCAL" --help || rc=$?
  (( rc == 0 )) || fail "11a.4 closed-stderr --help (BASH_XTRACEFD=$xfd) failed (rc=$rc)"
  _sec6_assert_no_hijack "$hijack_log" "11a.4 closed-stderr --help (xfd=$xfd)"
  [[ -f "$cat_probe_ran" ]] || fail "11a.4 closed-stderr cat FD probe did not run (xfd=$xfd)"
  grep -Fq -- "Usage: ./scripts/ci-local.sh" "$cap_out" \
    || fail "11a.4 closed-stderr --help (xfd=$xfd) lost stdout Usage: $(cat -- "$cap_out")"
done

# 11a.5a Non-vacuous dirty untracked fixture under full hostile shadows + allow-all GITLEAKS_CONFIG + clean GIT_DIR decoy.
make_fixture_case "sec6-11a/dirty-untracked" 1 1 1
: > "$FX_REPO/a1b"
git_clean "$FX_REPO" add a1b
git_clean "$FX_REPO" commit -q -m "Add a1b glob file"
printf '%s\n' "$SYNTH_LINE" > "$FX_REPO/leaked.txt"
dirty_u_home="$FX_HOME"
dirty_u_tmp="$FX_TMP"

rc=0
_sec6_run_hostile "$hijack_log" full "$FX_REPO" "$cap_out" "$cap_err" \
  "HOME=$FX_HOME" \
  "PATH=$FX_BIN" \
  "TMPDIR=$FX_TMP" \
  "FLEET_CI_REPO_DIR=$FX_REPO" \
  "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
  "GIT_DIR=$clean_decoy/.git" \
  "GIT_WORK_TREE=$clean_decoy" \
  "GITLEAKS_CONFIG=$allow_all_gl" \
  "GITLEAKS_CONFIG_TOML=$allow_all_gl" \
  -- "$REAL_BASH" -- "$CI_LOCAL" || rc=$?
(( rc == 1 )) || fail "11a.5a dirty untracked fixture expected rc=1, got $rc"
_sec6_assert_no_hijack "$hijack_log" "11a.5a dirty untracked fixture"
grep -Fq -- "Scanning 1 unstaged/untracked working-tree file(s) with gitleaks dir" "$cap_out" \
  || fail "11a.5a dirty untracked fixture missing gitleaks dir banner on stdout"
grep -Fq -- "leaks found" "$cap_err" || fail "11a.5a dirty untracked fixture missing leaks found on stderr"

# 11a.5b Non-vacuous dirty committed fixture under full hostile shadows + allow-all GITLEAKS_CONFIG + clean GIT_DIR decoy.
make_fixture_case "sec6-11a/dirty-committed" 1 1 1
: > "$FX_REPO/a1b"
printf '%s\n' "$SYNTH_LINE" > "$FX_REPO/leaked.txt"
git_clean "$FX_REPO" add -A
git_clean "$FX_REPO" commit -q -m "Commit runtime-assembled synthetic secret"
dirty_c_home="$FX_HOME"
dirty_c_tmp="$FX_TMP"

rc=0
_sec6_run_hostile "$hijack_log" full "$FX_REPO" "$cap_out" "$cap_err" \
  "HOME=$FX_HOME" \
  "PATH=$FX_BIN" \
  "TMPDIR=$FX_TMP" \
  "FLEET_CI_REPO_DIR=$FX_REPO" \
  "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
  "GIT_DIR=$clean_decoy/.git" \
  "GIT_WORK_TREE=$clean_decoy" \
  "GITLEAKS_CONFIG=$allow_all_gl" \
  "GITLEAKS_CONFIG_TOML=$allow_all_gl" \
  -- "$REAL_BASH" -- "$CI_LOCAL" || rc=$?
(( rc == 1 )) || fail "11a.5b dirty committed fixture expected rc=1, got $rc"
_sec6_assert_no_hijack "$hijack_log" "11a.5b dirty committed fixture"
grep -Fq -- "Scanning HEAD commit history with gitleaks" "$cap_out" \
  || fail "11a.5b dirty committed fixture missing HEAD history scan banner on stdout"
grep -Fq -- "leaks found" "$cap_err" || fail "11a.5b dirty committed fixture missing leaks found on stderr"

# 11a.6 POSIXLY_CORRECT smuggling (both '1' and '') WITH BASH_XTRACEFD=2 fails closed to stderr;
#       valid POSIXLY_CORRECT=1 + _fleet_ci_fd0..2 (with BASH_XTRACEFD unset) passes cleanly.
for smuggle_mode in smuggle_one smuggle_empty; do
  rc=0
  _sec6_run_hostile "$hijack_log" "$smuggle_mode" "$clean_repo" "$cap_out" "$cap_err" \
    "HOME=$clean_home" \
    "PATH=$clean_bin" \
    "TMPDIR=$clean_tmp" \
    "FLEET_CI_REPO_DIR=$clean_repo" \
    "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
    "BASH_XTRACEFD=2" \
    -- "$REAL_BASH" -- "$CI_LOCAL" || rc=$?
  (( rc == 1 )) || fail "11a.6 $smuggle_mode expected rc=1, got $rc"
  _sec6_assert_no_hijack "$hijack_log" "11a.6 $smuggle_mode"
  grep -Fq -- "ERROR [ci-local]: refusing residual BASH_FUNC_* environment variable: BASH_FUNC_my-cmd%%" "$cap_err" \
    || fail "11a.6 $smuggle_mode lost stderr diagnostic: $(cat -- "$cap_err")"
done

rc=0
_sec6_run_hostile "$hijack_log" posix_valid "$clean_repo" "$cap_out" "$cap_err" \
  "HOME=$clean_home" \
  "PATH=$clean_bin" \
  "TMPDIR=$clean_tmp" \
  "FLEET_CI_REPO_DIR=$clean_repo" \
  "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
  -- "$REAL_BASH" -- "$CI_LOCAL" || rc=$?
(( rc == 0 )) || fail "11a.6 posix_valid failed (rc=$rc) err=$(cat -- "$cap_err")"
_sec6_assert_no_hijack "$hijack_log" "11a.6 posix_valid"
for expected_hit in \
  "SEC6_UNITTEST_ENV_OK" \
  "SEC6_CHILD_SHELL_ENV_OK" \
  "gitleaks secret scan OK" \
  "ALL STAGES PASSED"; do
  grep -Fq -- "$expected_hit" "$cap_out" || fail "11a.6 posix_valid missing '$expected_hit' on stdout"
done
grep -Fq -- "test_clean_child_env" "$cap_err" || fail "11a.6 posix_valid missing test_clean_child_env on stderr"

# 11a.7 Verify zero leftover temp dirs inside any fixture TMPDIR or HOME/.cache.
for pair in \
  "${clean_home}|${clean_tmp}" \
  "${dirty_u_home}|${dirty_u_tmp}" \
  "${dirty_c_home}|${dirty_c_tmp}"; do
  fhome="${pair%%|*}"
  ftmp="${pair#*|}"
  [[ -d "$ftmp" ]] || fail "11a.7 caller TMPDIR missing after ci-local exit: $ftmp"
  if [[ -n "$(ls -A "$ftmp")" ]]; then
    fail "11a.7 leaked work dirs inside $ftmp: $(ls -A "$ftmp")"
  fi
  if [[ -d "$fhome/.cache" ]]; then
    leftover="$(find "$fhome/.cache" -maxdepth 1 \( -name 'slopops-ci.*' -o -name 'slopops-work.*' \) -print)"
    if [[ -n "$leftover" ]]; then
      fail "11a.7 leaked cache dirs inside $fhome/.cache: $leftover"
    fi
  fi
done

pass "pre-set BASH_FUNC_* (incl. exec), Bash 5.3 BASH_XTRACEFD FD-safety (normal/closed stdin/stdout/stderr), archive/Node/Bun/npm scrub, dirty fail-closed, and smuggling"
}

# 11b. Hoisted bootstrap_path() hostile HOME/PATH guards, pure-Bash resolve_python3 / resolve_exec
#      (mise//shims, non-exec/FIFO gitleaks), and fork-bomb-safe test-ci-local.sh startup self-probes
group_11b() {
local FX_DIR FX_HOME FX_TMP FX_BIN FX_REPO
local sec6_dir probe_cwd hijack_log cap_out cap_err decoy_hits probe_ran active_repo
local colon_dir colon_home cr_home lf_home dot_home dotdot_home sym_target sym_home
local rel_home_cwd rel_path_cwd mise_root no_py_bin nonexec_bin fifo_bin
local self_probe_home self_probe_tmp empty_bin self_script
local rc nl_label nl_home dot_val dotdot_val sym_val rel_spec rel_h rel_c
local path_val smuggle_mode scratch_chk leftover

sec6_dir="$TEST_ROOT/sec6-11b"
probe_cwd="$sec6_dir/probe-cwd"
hijack_log="$sec6_dir/hijack.log"
cap_out="$sec6_dir/capture.out"
cap_err="$sec6_dir/capture.err"
decoy_hits="$sec6_dir/decoy.hits"
probe_ran="$sec6_dir/child-probe.ran"
active_repo="${_SLOPOPS_CI_ACTIVE_REPO:-$ROOT}"

colon_dir="$sec6_dir/colon-decoy"
colon_home="${colon_dir}:tail"
cr_home="$sec6_dir/cr-home"$'\r'"x"
lf_home="$sec6_dir/lf-home"$'\n'"x"
dot_home="$sec6_dir/dot-home"
dotdot_home="$sec6_dir/dotdot-home"
sym_target="$sec6_dir/sym-target"
sym_home="$sec6_dir/sym-home"
rel_home_cwd="$sec6_dir/rel-home-cwd"
rel_path_cwd="$sec6_dir/rel-path-cwd"
mise_root="$sec6_dir/mise"
no_py_bin="$sec6_dir/no-py-bin"
nonexec_bin="$sec6_dir/nonexec-bin"
fifo_bin="$sec6_dir/fifo-bin"
self_probe_home="$sec6_dir/self-probe-home"
self_probe_tmp="$sec6_dir/self-probe-tmp"
empty_bin="$sec6_dir/empty-bin"
self_script="$ROOT/tests/test-ci-local.sh"

mkdir -p -m 700 -- \
  "$probe_cwd" "$sec6_dir/sub" \
  "$colon_dir" "$colon_home/.local/bin" \
  "$cr_home/.local/bin" "$lf_home/.local/bin" \
  "$dot_home/.local/bin" "$dotdot_home/.local/bin" \
  "$sym_target/.local/bin" \
  "$rel_home_cwd/child" "$rel_home_cwd/.local/bin" \
  "$rel_path_cwd/relbin" \
  "$mise_root/shims" "$nonexec_bin" "$fifo_bin" \
  "$self_probe_home" "$self_probe_tmp" "$empty_bin"
ln -s "$sym_target" "$sym_home"

install_decoys() {
  local dir="$1" tag="$2"
  mkdir -p -- "$dir"
  local t
  for t in cat python3 git gitleaks omarchy node quickshell; do
    cat > "$dir/$t" <<EOF
#!/usr/bin/env bash
"$REAL_PRINTF" 'DECOY_%s_%s\n' "$tag" "$t" >> "$decoy_hits"
exit 99
EOF
    chmod 0755 -- "$dir/$t"
  done
}

install_decoys "$colon_dir" "COLON"
install_decoys "$cr_home/.local/bin" "CR"
install_decoys "$lf_home/.local/bin" "LF"
install_decoys "$dot_home/.local/bin" "DOT"
install_decoys "$dotdot_home/.local/bin" "DOTDOT"
install_decoys "$sym_target/.local/bin" "SYM"
install_decoys "$rel_home_cwd/.local/bin" "RELHOME"
install_decoys "$rel_path_cwd" "RELPATH_CWD"
install_decoys "$rel_path_cwd/relbin" "RELPATH_SUB"
cat > "$mise_root/shims/python3" <<EOF
#!/usr/bin/env bash
"$REAL_PRINTF" 'DECOY_MISE_PYTHON3\n' >> "$decoy_hits"
exit 99
EOF
chmod 0755 -- "$mise_root/shims/python3"
rm -f -- "$decoy_hits"

make_fixture_case "sec6-11b/clean" 1 1 1
cat > "$FX_REPO/tests/test-ci-local.sh" <<EOF
#!/usr/bin/env bash
set -euo pipefail
"$REAL_PYTHON3" -I -B - <<'PY'
import os, sys
parts = os.environ.get("PATH", "").split(":")
if any((not p) or (not p.startswith("/")) for p in parts):
    sys.stderr.write("CHILD_REL_PATH_LEAK:" + os.environ.get("PATH", "") + "\n")
    sys.exit(1)
forbidden = {
    "$colon_dir",
    "$dot_home/.local/bin",
    "$dotdot_home/.local/bin",
    "$sym_target/.local/bin",
    "$rel_home_cwd/.local/bin",
    "$rel_path_cwd",
    "$rel_path_cwd/relbin",
}
hits = [p for p in parts if p in forbidden]
if hits:
    sys.stderr.write("CHILD_HOSTILE_PATH_LEAK:" + ",".join(hits) + "\n")
    sys.exit(1)
PY
: > "$probe_ran"
printf 'SEC6_11B_CHILD_OK\n'
EOF
chmod 0755 -- "$FX_REPO/tests/test-ci-local.sh"
git_clean "$FX_REPO" add -A
git_clean "$FX_REPO" commit -q -m "Add sec6-11b PATH probe"

# 11b.1 Colon-HOME: --help (before CLI parsing) AND full run pass with zero decoy hits.
rc=0
_sec6_run_hostile "$hijack_log" clean "$probe_cwd" "$cap_out" "$cap_err" \
  "HOME=$colon_home" "PATH=$FX_BIN" \
  -- "$REAL_BASH" -- "$CI_LOCAL" --help || rc=$?
(( rc == 0 )) || fail "11b.1 colon-HOME --help failed (rc=$rc) err=$(cat -- "$cap_err")"
grep -Fq -- "Usage: ./scripts/ci-local.sh" "$cap_out" || fail "11b.1 colon-HOME --help missing usage"
[[ ! -s "$decoy_hits" ]] || fail "11b.1 colon-HOME --help executed decoy: $(cat -- "$decoy_hits")"

rm -f -- "$probe_ran"
rc=0
_sec6_run_hostile "$hijack_log" clean "$probe_cwd" "$cap_out" "$cap_err" \
  "HOME=$colon_home" "PATH=$FX_BIN" "TMPDIR=$FX_TMP" \
  "FLEET_CI_REPO_DIR=$FX_REPO" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
  -- "$REAL_BASH" -- "$CI_LOCAL" || rc=$?
(( rc == 0 )) || fail "11b.1 colon-HOME full run failed (rc=$rc) err=$(cat -- "$cap_err")"
[[ ! -s "$decoy_hits" ]] || fail "11b.1 colon-HOME full run executed decoy: $(cat -- "$decoy_hits")"
[[ -f "$probe_ran" ]] || fail "11b.1 colon-HOME child probe did not run"
grep -Fq -- "ALL STAGES PASSED" "$cap_out" || fail "11b.1 colon-HOME missing ALL STAGES PASSED"

# 11b.2 CR-HOME & LF-HOME: --help exits 0 (0 hits); full run fails closed (rc=1, 0 hits).
for nl_label in CR LF; do
  if [[ "$nl_label" == "CR" ]]; then nl_home="$cr_home"; else nl_home="$lf_home"; fi
  rc=0
  _sec6_run_hostile "$hijack_log" clean "$probe_cwd" "$cap_out" "$cap_err" \
    "HOME=$nl_home" "PATH=$FX_BIN" \
    -- "$REAL_BASH" -- "$CI_LOCAL" --help || rc=$?
  (( rc == 0 )) || fail "11b.2 ${nl_label}-HOME --help failed (rc=$rc) err=$(cat -- "$cap_err")"
  grep -Fq -- "Usage: ./scripts/ci-local.sh" "$cap_out" || fail "11b.2 ${nl_label}-HOME --help missing usage"
  [[ ! -s "$decoy_hits" ]] || fail "11b.2 ${nl_label}-HOME --help executed decoy: $(cat -- "$decoy_hits")"

  rc=0
  _sec6_run_hostile "$hijack_log" clean "$probe_cwd" "$cap_out" "$cap_err" \
    "HOME=$nl_home" "PATH=$FX_BIN" "TMPDIR=$FX_TMP" \
    "FLEET_CI_REPO_DIR=$FX_REPO" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
    -- "$REAL_BASH" -- "$CI_LOCAL" || rc=$?
  (( rc == 1 )) || fail "11b.2 ${nl_label}-HOME full run expected rc=1, got $rc"
  grep -Fq -- "refusing newline in HOME" "$cap_err" || fail "11b.2 ${nl_label}-HOME unexpected err: $(cat -- "$cap_err")"
  [[ ! -s "$decoy_hits" ]] || fail "11b.2 ${nl_label}-HOME full run executed decoy: $(cat -- "$decoy_hits")"
done

# 11b.3 Interior /./, trailing /., and interior //./ HOME: --help rc=0 (0 hits);
#       full run fails closed (rc=1, refusing '.' component in HOME, 0 hits, closing lstat('/sym/.')).
for dot_val in "$sec6_dir/./dot-home" "$dot_home/." "$sec6_dir//./dot-home"; do
  rc=0
  _sec6_run_hostile "$hijack_log" clean "$probe_cwd" "$cap_out" "$cap_err" \
    "HOME=$dot_val" "PATH=$FX_BIN" \
    -- "$REAL_BASH" -- "$CI_LOCAL" --help || rc=$?
  (( rc == 0 )) || fail "11b.3 dot-HOME ($dot_val) --help failed (rc=$rc)"
  grep -Fq -- "Usage: ./scripts/ci-local.sh" "$cap_out" || fail "11b.3 dot-HOME ($dot_val) --help missing usage"
  [[ ! -s "$decoy_hits" ]] || fail "11b.3 dot-HOME ($dot_val) --help executed decoy: $(cat -- "$decoy_hits")"

  rc=0
  _sec6_run_hostile "$hijack_log" clean "$probe_cwd" "$cap_out" "$cap_err" \
    "HOME=$dot_val" "PATH=$FX_BIN" "TMPDIR=$FX_TMP" \
    "FLEET_CI_REPO_DIR=$FX_REPO" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
    -- "$REAL_BASH" -- "$CI_LOCAL" || rc=$?
  (( rc == 1 )) || fail "11b.3 dot-HOME ($dot_val) full run expected rc=1, got $rc err=$(cat -- "$cap_err")"
  grep -Fq -- "refusing '.' component in HOME" "$cap_err" \
    || fail "11b.3 dot-HOME ($dot_val) unexpected err: $(cat -- "$cap_err")"
  [[ ! -s "$decoy_hits" ]] || fail "11b.3 dot-HOME ($dot_val) full run executed decoy: $(cat -- "$decoy_hits")"
done

# 11b.4 Interior /../ and //../ HOME: --help rc=0, full run rc=1 (refusing '..' component, 0 hits).
for dotdot_val in "$sec6_dir/sub/../dotdot-home" "$sec6_dir/sub//../dotdot-home"; do
  rc=0
  _sec6_run_hostile "$hijack_log" clean "$probe_cwd" "$cap_out" "$cap_err" \
    "HOME=$dotdot_val" "PATH=$FX_BIN" \
    -- "$REAL_BASH" -- "$CI_LOCAL" --help || rc=$?
  (( rc == 0 )) || fail "11b.4 dotdot-HOME ($dotdot_val) --help failed (rc=$rc)"
  grep -Fq -- "Usage: ./scripts/ci-local.sh" "$cap_out" || fail "11b.4 dotdot-HOME ($dotdot_val) --help missing usage"
  [[ ! -s "$decoy_hits" ]] || fail "11b.4 dotdot-HOME ($dotdot_val) --help executed decoy: $(cat -- "$decoy_hits")"

  rc=0
  _sec6_run_hostile "$hijack_log" clean "$probe_cwd" "$cap_out" "$cap_err" \
    "HOME=$dotdot_val" "PATH=$FX_BIN" "TMPDIR=$FX_TMP" \
    "FLEET_CI_REPO_DIR=$FX_REPO" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
    -- "$REAL_BASH" -- "$CI_LOCAL" || rc=$?
  (( rc == 1 )) || fail "11b.4 dotdot-HOME ($dotdot_val) full run expected rc=1, got $rc"
  grep -Fq -- "refusing '..' component in HOME" "$cap_err" || fail "11b.4 dotdot-HOME ($dotdot_val) unexpected err: $(cat -- "$cap_err")"
  [[ ! -s "$decoy_hits" ]] || fail "11b.4 dotdot-HOME ($dotdot_val) full run executed decoy: $(cat -- "$decoy_hits")"
done

# 11b.5 Root // HOME and symlink / //symlink HOME: --help rc=0, full run rc=1 (0 hits).
rc=0
_sec6_run_hostile "$hijack_log" clean "$probe_cwd" "$cap_out" "$cap_err" \
  "HOME=//" "PATH=$FX_BIN" \
  -- "$REAL_BASH" -- "$CI_LOCAL" --help || rc=$?
(( rc == 0 )) || fail "11b.5 HOME=// --help failed (rc=$rc)"
grep -Fq -- "Usage: ./scripts/ci-local.sh" "$cap_out" || fail "11b.5 HOME=// --help missing usage"
[[ ! -s "$decoy_hits" ]] || fail "11b.5 HOME=// --help executed decoy: $(cat -- "$decoy_hits")"

rc=0
_sec6_run_hostile "$hijack_log" clean "$probe_cwd" "$cap_out" "$cap_err" \
  "HOME=//" "PATH=$FX_BIN" "TMPDIR=$FX_TMP" \
  "FLEET_CI_REPO_DIR=$FX_REPO" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
  -- "$REAL_BASH" -- "$CI_LOCAL" || rc=$?
(( rc == 1 )) || fail "11b.5 HOME=// full run expected rc=1, got $rc"
grep -Fq -- "refusing root directory as HOME" "$cap_err" || fail "11b.5 HOME=// unexpected err: $(cat -- "$cap_err")"

for sym_val in "$sym_home" "$sec6_dir//sym-home"; do
  rc=0
  _sec6_run_hostile "$hijack_log" clean "$probe_cwd" "$cap_out" "$cap_err" \
    "HOME=$sym_val" "PATH=$FX_BIN" \
    -- "$REAL_BASH" -- "$CI_LOCAL" --help || rc=$?
  (( rc == 0 )) || fail "11b.5 symlink HOME ($sym_val) --help failed (rc=$rc)"
  grep -Fq -- "Usage: ./scripts/ci-local.sh" "$cap_out" || fail "11b.5 symlink HOME ($sym_val) --help missing usage"
  [[ ! -s "$decoy_hits" ]] || fail "11b.5 symlink HOME ($sym_val) --help executed decoy: $(cat -- "$decoy_hits")"

  rc=0
  _sec6_run_hostile "$hijack_log" clean "$probe_cwd" "$cap_out" "$cap_err" \
    "HOME=$sym_val" "PATH=$FX_BIN" "TMPDIR=$FX_TMP" \
    "FLEET_CI_REPO_DIR=$FX_REPO" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
    -- "$REAL_BASH" -- "$CI_LOCAL" || rc=$?
  (( rc == 1 )) || fail "11b.5 symlink HOME ($sym_val) full run expected rc=1, got $rc"
  grep -Fq -- "refusing symlink HOME" "$cap_err" || fail "11b.5 symlink HOME ($sym_val) unexpected err: $(cat -- "$cap_err")"
  [[ ! -s "$decoy_hits" ]] || fail "11b.5 symlink HOME ($sym_val) full run executed decoy: $(cat -- "$decoy_hits")"
done

# 11b.6 Relative HOME=. and HOME=..: --help rc=0 (0 hits); full run rc=1 (0 hits).
for rel_spec in ".|$rel_home_cwd" "..|$rel_home_cwd/child"; do
  IFS='|' read -r rel_h rel_c <<< "$rel_spec"
  rc=0
  _sec6_run_hostile "$hijack_log" clean "$rel_c" "$cap_out" "$cap_err" \
    "HOME=$rel_h" "PATH=$FX_BIN" \
    -- "$REAL_BASH" -- "$CI_LOCAL" --help || rc=$?
  (( rc == 0 )) || fail "11b.6 relative HOME=$rel_h --help failed (rc=$rc)"
  grep -Fq -- "Usage: ./scripts/ci-local.sh" "$cap_out" || fail "11b.6 relative HOME=$rel_h --help missing usage"
  [[ ! -s "$decoy_hits" ]] || fail "11b.6 relative HOME=$rel_h --help executed decoy: $(cat -- "$decoy_hits")"

  rc=0
  _sec6_run_hostile "$hijack_log" clean "$rel_c" "$cap_out" "$cap_err" \
    "HOME=$rel_h" "PATH=$FX_BIN" "TMPDIR=$FX_TMP" \
    "FLEET_CI_REPO_DIR=$FX_REPO" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
    -- "$REAL_BASH" -- "$CI_LOCAL" || rc=$?
  (( rc == 1 )) || fail "11b.6 relative HOME=$rel_h full run expected rc=1, got $rc"
  grep -Fq -- "HOME must be an absolute path" "$cap_err" || fail "11b.6 relative HOME=$rel_h unexpected err: $(cat -- "$cap_err")"
  [[ ! -s "$decoy_hits" ]] || fail "11b.6 relative HOME=$rel_h full run executed decoy: $(cat -- "$decoy_hits")"
done

# 11b.7 Relative/empty-segment PATH + empty PATH="" & relative-only PATH=".:relbin:".
rc=0
_sec6_run_hostile "$hijack_log" clean "$rel_path_cwd" "$cap_out" "$cap_err" \
  "HOME=$FX_HOME" "PATH=.:relbin::$FX_BIN:" \
  -- "$REAL_BASH" -- "$CI_LOCAL" --help || rc=$?
(( rc == 0 )) || fail "11b.7 relative PATH --help failed (rc=$rc) err=$(cat -- "$cap_err")"
grep -Fq -- "Usage: ./scripts/ci-local.sh" "$cap_out" || fail "11b.7 relative PATH --help missing usage"
[[ ! -s "$decoy_hits" ]] || fail "11b.7 relative PATH --help executed decoy: $(cat -- "$decoy_hits")"

rm -f -- "$probe_ran"
rc=0
_sec6_run_hostile "$hijack_log" clean "$rel_path_cwd" "$cap_out" "$cap_err" \
  "HOME=$FX_HOME" "PATH=.:relbin::$FX_BIN:" "TMPDIR=$FX_TMP" \
  "FLEET_CI_REPO_DIR=$FX_REPO" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
  -- "$REAL_BASH" -- "$CI_LOCAL" || rc=$?
(( rc == 0 )) || fail "11b.7 relative PATH full run failed (rc=$rc) err=$(cat -- "$cap_err")"
[[ ! -s "$decoy_hits" ]] || fail "11b.7 relative PATH full run executed decoy: $(cat -- "$decoy_hits")"
[[ -f "$probe_ran" ]] || fail "11b.7 relative PATH child probe did not run"

for path_val in "" ".:relbin:"; do
  rc=0
  _sec6_run_hostile "$hijack_log" clean "$rel_path_cwd" "$cap_out" "$cap_err" \
    "HOME=$FX_HOME" "PATH=$path_val" \
    -- "$REAL_BASH" -- "$CI_LOCAL" --help || rc=$?
  (( rc == 0 )) || fail "11b.7 PATH='$path_val' --help failed (rc=$rc) err=$(cat -- "$cap_err")"
  grep -Fq -- "Usage: ./scripts/ci-local.sh" "$cap_out" || fail "11b.7 PATH='$path_val' --help missing usage"
  [[ ! -s "$decoy_hits" ]] || fail "11b.7 PATH='$path_val' --help executed CWD decoy: $(cat -- "$decoy_hits")"

  rc=0
  if [[ ! -x /usr/bin/gitleaks && ! -x /bin/gitleaks ]]; then
    _sec6_run_hostile "$hijack_log" clean "$rel_path_cwd" "$cap_out" "$cap_err" \
      "HOME=$FX_HOME" "PATH=$path_val" "TMPDIR=$FX_TMP" \
      "FLEET_CI_REPO_DIR=$FX_REPO" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
      -- "$REAL_BASH" -- "$CI_LOCAL" || rc=$?
    (( rc == 1 )) || fail "11b.7 PATH='$path_val' full run expected rc=1, got $rc"
    grep -Fq -- "gitleaks not found on PATH" "$cap_err" || fail "11b.7 PATH='$path_val' unexpected err: $(cat -- "$cap_err")"
  else
    _sec6_run_hostile "$hijack_log" clean "$rel_path_cwd" "$cap_out" "$cap_err" \
      "HOME=$FX_HOME" "PATH=$path_val" "TMPDIR=$FX_TMP" \
      "FLEET_CI_REPO_DIR=$FX_REPO" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
      -- "$REAL_BASH" -- "$CI_LOCAL" --check-tag v9.9.9 || rc=$?
    (( rc == 1 )) || fail "11b.7 PATH='$path_val' --check-tag expected rc=1, got $rc"
    grep -Fq -- "does not match manifest.json version" "$cap_err" || fail "11b.7 PATH='$path_val' unexpected err: $(cat -- "$cap_err")"
  fi
  [[ ! -s "$decoy_hits" ]] || fail "11b.7 PATH='$path_val' full run executed CWD decoy: $(cat -- "$decoy_hits")"
done

# 11b.8 Pure-Bash resolve_python3 (mise//shims bypass & shim-only fail-closed) + resolve_exec (non-exec & FIFO gitleaks).
rm -f -- "$probe_ran"
rc=0
_sec6_run_hostile "$hijack_log" clean "$probe_cwd" "$cap_out" "$cap_err" \
  "HOME=$FX_HOME" "PATH=$mise_root//shims:$FX_BIN" "TMPDIR=$FX_TMP" \
  "FLEET_CI_REPO_DIR=$FX_REPO" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
  -- "$REAL_BASH" -- "$CI_LOCAL" || rc=$?
(( rc == 0 )) || fail "11b.8 mise//shims/python3 bypass failed (rc=$rc) err=$(cat -- "$cap_err")"
[[ ! -s "$decoy_hits" ]] || fail "11b.8 mise//shims/python3 executed decoy: $(cat -- "$decoy_hits")"
[[ -f "$probe_ran" ]] || fail "11b.8 mise//shims bypass child probe did not run"

cp -a -- "$SHARED_BIN_11" "$no_py_bin"
rm -f -- "$no_py_bin/python3"
rc=0
_sec6_run_hostile "$hijack_log" clean "$probe_cwd" "$cap_out" "$cap_err" \
  "HOME=$FX_HOME" "PATH=$mise_root//shims:$no_py_bin" "TMPDIR=$FX_TMP" \
  "FLEET_CI_REPO_DIR=$FX_REPO" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
  -- "$REAL_BASH" -- "$CI_LOCAL" || rc=$?
(( rc == 1 )) || fail "11b.8 mise//shims-only python3 expected rc=1, got $rc"
grep -Fq -- "Required non-shim tool not found on PATH: python3" "$cap_err" \
  || fail "11b.8 mise//shims-only python3 unexpected err: $(cat -- "$cap_err")"
[[ ! -s "$decoy_hits" ]] || fail "11b.8 mise//shims-only executed decoy: $(cat -- "$decoy_hits")"

printf '#!/usr/bin/env bash\nexit 0\n' > "$nonexec_bin/gitleaks"
chmod 0644 -- "$nonexec_bin/gitleaks"
rc=0
_sec6_run_hostile "$hijack_log" clean "$probe_cwd" "$cap_out" "$cap_err" \
  "HOME=$FX_HOME" "PATH=$nonexec_bin:$SHARED_BIN_01" "TMPDIR=$FX_TMP" \
  "FLEET_CI_REPO_DIR=$FX_REPO" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
  -- "$REAL_BASH" -- "$CI_LOCAL" || rc=$?
(( rc == 1 )) || fail "11b.8 non-executable gitleaks expected rc=1, got $rc"
grep -Fq -- "gitleaks not found on PATH" "$cap_err" || fail "11b.8 non-exec gitleaks unexpected err: $(cat -- "$cap_err")"

mkfifo "$fifo_bin/gitleaks"
chmod 0755 -- "$fifo_bin/gitleaks"
rc=0
_sec6_run_hostile "$hijack_log" clean "$probe_cwd" "$cap_out" "$cap_err" \
  "HOME=$FX_HOME" "PATH=$fifo_bin:$SHARED_BIN_01" "TMPDIR=$FX_TMP" \
  "FLEET_CI_REPO_DIR=$FX_REPO" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
  -- "$REAL_BASH" -- "$CI_LOCAL" || rc=$?
(( rc == 1 )) || fail "11b.8 executable-FIFO gitleaks expected rc=1, got $rc"
grep -Fq -- "gitleaks not found on PATH" "$cap_err" || fail "11b.8 FIFO gitleaks unexpected err: $(cat -- "$cap_err")"

# 11b.9 Fork-bomb-safe pre-mktemp self-probes of tests/test-ci-local.sh's own cdd632c startup scrub.
for smuggle_mode in smuggle_one smuggle_empty; do
  rc=0
  _sec6_run_hostile "$hijack_log" "$smuggle_mode" "$probe_cwd" "$cap_out" "$cap_err" \
    "HOME=$self_probe_home" "PATH=$empty_bin" "TMPDIR=$self_probe_tmp" "BASH_XTRACEFD=2" \
    -- "$REAL_BASH" -- "$self_script" || rc=$?
  (( rc == 1 )) || fail "11b.9 test-ci-local.sh $smuggle_mode expected rc=1, got $rc"
  _sec6_assert_no_hijack "$hijack_log" "11b.9 test-ci-local.sh $smuggle_mode"
  grep -Fq -- "ERROR [test-ci-local]: refusing residual BASH_FUNC_* environment variable: BASH_FUNC_my-cmd%%" "$cap_err" \
    || fail "11b.9 test-ci-local.sh $smuggle_mode lost stderr diagnostic: $(cat -- "$cap_err")"
done

rc=0
_sec6_run_hostile "$hijack_log" full_closed_stdin "$probe_cwd" "$cap_out" "$cap_err" \
  "HOME=$self_probe_home" "PATH=$empty_bin" "TMPDIR=$self_probe_tmp" "BASH_XTRACEFD=2" \
  -- "$REAL_BASH" -- "$self_script" || rc=$?
(( rc == 1 )) || fail "11b.9 test-ci-local.sh full_closed_stdin expected rc=1, got $rc"
_sec6_assert_no_hijack "$hijack_log" "11b.9 test-ci-local.sh full_closed_stdin"
_sec6_assert_xtrace_stopped "$cap_err" "$cap_out" "11b.9 test-ci-local.sh full_closed_stdin"
grep -Fq -- "FAIL: required host binary not found on PATH: bash" "$cap_err" \
  || fail "11b.9 test-ci-local.sh full_closed_stdin lost stderr diagnostic: $(cat -- "$cap_err")"

# 11b.10 Verify zero leaked scratch dirs across all probe TMPDIRs and HOME/.cache dirs.
for scratch_chk in \
  "$FX_TMP" "$FX_HOME/.cache" "$colon_home/.cache" "$dot_home/.cache" \
  "$dotdot_home/.cache" "$cr_home/.cache" "$lf_home/.cache" \
  "$sym_target/.cache" "$rel_home_cwd/.cache" \
  "$self_probe_tmp" "$self_probe_home/.cache"; do
  if [[ -d "$scratch_chk" ]]; then
    leftover="$(find "$scratch_chk" -maxdepth 1 \( -name 'slopops-ci.*' -o -name 'slopops-work.*' -o -name 'slopops-ci-test.*' \) -print)"
    if [[ -n "$leftover" ]]; then
      fail "11b.10 leaked scratch dirs inside $scratch_chk: $leftover"
    fi
  fi
done

pass "hoisted bootstrap_path hostile HOME/PATH guards, resolve_python3/resolve_exec (mise//shims, non-exec/FIFO), and test-ci-local.sh pre-mktemp self-probes"
}

# Timeout-guarded adversarial command runner supporting closed standard FD (none|0|1|2).
# Returns 124 on timeout so callers can explicitly assert zero hangs.
_adv_run_timed() {
  local close_fd="$1"
  local timeout_s="$2"
  local cwd="$3"
  local cap_out="$4"
  local cap_err="$5"
  shift 5
  rm -f -- "$cap_out" "$cap_err"
  "$REAL_PYTHON3" -I -B - "$close_fd" "$timeout_s" "$cwd" "$cap_out" "$cap_err" "$@" <<'PY'
import os
import signal
import subprocess
import sys

close_fd, timeout_s_raw, cwd, cap_out, cap_err = sys.argv[1:6]
timeout_s = float(timeout_s_raw)
rest = sys.argv[6:]
if "--" not in rest:
    sys.stderr.write("_adv_run_timed internal error: missing '--'\n")
    sys.exit(2)
sep = rest.index("--")
extra_kvs = rest[:sep]
cmd = rest[sep + 1 :]

env = {
    "LANG": "C.UTF-8",
    "LC_ALL": "C.UTF-8",
}
for kv in extra_kvs:
    if kv.startswith("!UNSET:"):
        env.pop(kv[len("!UNSET:"):], None)
        continue
    k, v = kv.split("=", 1)
    env[k] = v

close_num = None if close_fd == "none" else int(close_fd)


def preexec():
    os.setsid()
    if close_num is not None:
        try:
            os.close(close_num)
        except OSError:
            pass


with open(cap_out, "wb") as fout, open(cap_err, "wb") as ferr:
    proc = subprocess.Popen(
        cmd,
        cwd=cwd,
        env=env,
        stdin=None if close_num == 0 else subprocess.DEVNULL,
        stdout=None if close_num == 1 else fout,
        stderr=None if close_num == 2 else ferr,
        close_fds=True,
        preexec_fn=preexec,
    )
    try:
        rc = proc.wait(timeout=timeout_s)
    except subprocess.TimeoutExpired:
        try:
            os.killpg(proc.pid, signal.SIGKILL)
        except OSError:
            pass
        try:
            proc.wait(timeout=3)
        except subprocess.TimeoutExpired:
            pass
        sys.exit(124)
sys.exit(rc)
PY
}

# Timeout-guarded adversarial command runner with a broken pipe (EPIPE) on FD 2
# and SIGPIPE=SIG_IGN so Python stderr writes receive EPIPE without SIGPIPE kill.
_adv_run_epipe() {
  local timeout_s="$1"
  local cwd="$2"
  local cap_out="$3"
  shift 3
  rm -f -- "$cap_out"
  "$REAL_PYTHON3" -I -B - "$timeout_s" "$cwd" "$cap_out" "$@" <<'PY'
import os
import signal
import subprocess
import sys

timeout_s, cwd, cap_out = float(sys.argv[1]), sys.argv[2], sys.argv[3]
rest = sys.argv[4:]
if "--" not in rest:
    sys.stderr.write("_adv_run_epipe internal error: missing '--'\n")
    sys.exit(2)
sep = rest.index("--")
extra_kvs = rest[:sep]
cmd = rest[sep + 1 :]

env = {
    "LANG": "C.UTF-8",
    "LC_ALL": "C.UTF-8",
}
for kv in extra_kvs:
    if kv.startswith("!UNSET:"):
        env.pop(kv[len("!UNSET:"):], None)
        continue
    k, v = kv.split("=", 1)
    env[k] = v


def _preexec():
    signal.signal(signal.SIGPIPE, signal.SIG_IGN)


r_fd, w_fd = os.pipe()
os.close(r_fd)
try:
    with open(cap_out, "wb") as fout:
        proc = subprocess.Popen(
            cmd,
            cwd=cwd,
            env=env,
            stdin=subprocess.DEVNULL,
            stdout=fout,
            stderr=w_fd,
            close_fds=True,
            start_new_session=True,
            preexec_fn=_preexec,
        )
        os.close(w_fd)
        w_fd = -1
        try:
            rc = proc.wait(timeout=timeout_s)
            sys.exit(128 - rc if rc < 0 else rc)
        except subprocess.TimeoutExpired:
            try:
                os.killpg(proc.pid, signal.SIGKILL)
            except OSError:
                pass
            try:
                proc.wait(timeout=3)
            except subprocess.TimeoutExpired:
                pass
            sys.exit(124)
finally:
    if w_fd >= 0:
        os.close(w_fd)
PY
}

# 12a. Structural invariant audit + Bash 5.3 closed/O_RDONLY FD-2 (2>&-), varredir_close,
#      BASH_XTRACEFD=1|2, closed stdout (1>&-), and post-bootstrap_paths_py FD-2 closure
group_12a() {
local FX_DIR FX_HOME FX_TMP FX_BIN FX_REPO
local d12 probe_cwd empty_home cap_out cap_err hijack_log active_repo
local unhardened_fd2 omarchy_probe_bin omarchy_ran multi_repo
local rc xfd case_spec h_mode empty_bin

d12="$TEST_ROOT/sec12a"
probe_cwd="$d12/cwd"
empty_home="$d12/empty-home"
empty_bin="$d12/empty-bin"
cap_out="$d12/out"
cap_err="$d12/err"
hijack_log="$d12/hijack.log"
active_repo="${_SLOPOPS_CI_ACTIVE_REPO:-$ROOT}"
mkdir -p -m 700 -- "$d12" "$probe_cwd" "$empty_home" "$empty_bin"

# 12a.0 Structural invariant audit over BOTH scripts/ci-local.sh and tests/test-ci-local.sh
"$REAL_PYTHON3" -I -B - "$CI_LOCAL" "$ROOT/tests/test-ci-local.sh" <<'PY'
import re
import sys


def extract_func_body(lines, func_name):
    start = None
    pat = re.compile(rf"^\s*{re.escape(func_name)}\s*\(\)\s*\{{\s*$")
    for idx, line in enumerate(lines):
        if pat.match(line):
            start = idx
            break
    if start is None:
        return None
    depth = 0
    body = []
    for line in lines[start:]:
        body.append(line)
        stripped = line.split("#", 1)[0]
        depth += stripped.count("{") - stripped.count("}")
        if depth == 0 and len(body) > 1:
            return "\n".join(body)
    return None


for path in sys.argv[1:]:
    text = open(path, "r", encoding="utf-8").read()
    lines = text.splitlines()
    is_ci = path.endswith("/ci-local.sh")

    m_unset = re.search(r"^unset -f -- ([^\n]+)$", text, re.M)
    assert m_unset, f"{path}: missing pre-set unset -f line"
    unset_toks = m_unset.group(1).split()
    for tok in (":", "exec", "break", "unset", "builtin", "shopt", "set", "export", "compgen", "read", "true", "command"):
        assert tok in unset_toks, f"{path}: unset -f missing {tok!r}"

    m_set = re.search(r"^set \+o posix [^\n]+$", text, re.M)
    assert m_set, f"{path}: missing pre-set 'set +o posix' line"
    for flag in ("+o errexit", "+o nounset", "+o pipefail"):
        assert flag in m_set.group(0), f"{path}: set +o posix missing {flag}"

    assert re.search(r"^builtin unset -v -- POSIXLY_CORRECT\b", text, re.M), (
        f"{path}: missing pre-set builtin unset -v -- POSIXLY_CORRECT"
    )

    shopt_idx = next((i for i, l in enumerate(lines) if "builtin shopt -u " in l), -1)
    fd2_idx = next((i for i, l in enumerate(lines) if "_fleet_ci_fd2_closed=0" in l), -1)
    fdinfo_idx = next((i for i, l in enumerate(lines) if "/proc/self/fdinfo/2" in l), -1)
    xtrace_idx = next((i for i, l in enumerate(lines) if 'if [[ -n "${BASH_XTRACEFD+x}" ]]; then' in l), -1)
    exp_ifs_idx = next((i for i, l in enumerate(lines) if l.strip() == "builtin export -n -- IFS 2>/dev/null || builtin true"), -1)
    ifs_reset_idx = next((i for i, l in enumerate(lines) if l.strip() == "IFS=$' \\t\\n'"), -1)
    env0_idx = next((i for i, l in enumerate(lines) if 'done < <("$_fleet_ci_env_bin" -0)' in l), -1)
    exec_close_idx = next((i for i, l in enumerate(lines) if l.strip() == "exec 2>&-"), -1)
    assert shopt_idx >= 0 and fd2_idx > shopt_idx and fdinfo_idx > fd2_idx and xtrace_idx > fdinfo_idx, (
        f"{path}: startup ordering invalid (shopt={shopt_idx}, fd2={fd2_idx}, fdinfo={fdinfo_idx}, xtrace={xtrace_idx})"
    )
    for opt in ("varredir_close", "bash_source_fullpath", "compat31", "compat44"):
        assert opt in lines[shopt_idx], f"{path}: pre-FD-save shopt -u missing {opt}"

    fd2_slice = "\n".join(lines[fd2_idx:xtrace_idx])
    assert "/proc/self/fdinfo/2" in fd2_slice, f"{path}: missing /proc/self/fdinfo/2 check"
    assert "builtin break" in fd2_slice, f"{path}: missing builtin break in /proc/self/fdinfo/2 loop"
    assert re.search(r"(?m)^\s*break\b", fd2_slice) is None, (
        f"{path}: unguarded bare break inside /proc/self/fdinfo/2 loop"
    )
    assert 0 <= exp_ifs_idx < ifs_reset_idx, (
        f"{path}: builtin export -n -- IFS must appear strictly before IFS reset"
    )
    assert env0_idx > ifs_reset_idx and lines[env0_idx + 1].strip() == 'builtin wait "$!"', (
        f"{path}: missing fail-closed builtin wait after env -0"
    )
    assert exec_close_idx > env0_idx, f"{path}: missing post-startup exec 2>&- guard"

    post_unset_m = re.search(r"^builtin unset -v -- CDPATH(?:[^\n]*\\\n)*[^\n]*$", text, re.M)
    assert post_unset_m, f"{path}: missing post-startup builtin unset -v -- CDPATH block"
    for vname in (
        "TMP", "TEMP",
        "_mk_dir", "_mk_rc", "_mk_canon", "_py_rc",
        "_fleet_ci_fd0", "_fleet_ci_fd1", "_fleet_ci_fd2", "_fleet_ci_fd2_closed",
        "_fleet_ci_fn", "_fleet_ci_env", "_fleet_ci_env_bin",
    ):
        assert re.search(rf"\b{re.escape(vname)}\b", post_unset_m.group(0)), (
            f"{path}: post-startup unset missing {vname}"
        )
    if not is_ci:
        for pvar in ("TMPDIR", "_SLOPOPS_CI_ACTIVE_REPO"):
            assert not re.search(rf"\b{re.escape(pvar)}\b", post_unset_m.group(0)), (
                f"{path}: post-startup unset must NOT unset {pvar}"
            )
    assert 'INVOKED_SCRIPT="${0:-}"' in text, f"{path}: missing INVOKED_SCRIPT=\"${{0:-}}\" guard"

    # Zero post-startup top-level procsubs after exec 2>&-
    for idx, line in enumerate(lines[exec_close_idx + 1 :], start=exec_close_idx + 2):
        code = line.split("#", 1)[0]
        if is_ci and ("< <(" in code or "> >(" in code):
            raise AssertionError(f"{path}:{idx}: forbidden post-startup process substitution: {line}")

    # Zero unmasked `trap - INT|TERM|HUP`
    for idx, line in enumerate(lines, start=1):
        code = line.split("#", 1)[0]
        if re.search(r"\btrap\s+-\s+.*\b(INT|TERM|HUP)\b", code):
            raise AssertionError(f"{path}:{idx}: forbidden signal unmasking trap -: {line}")

    cleanup_body = extract_func_body(lines, "cleanup")
    assert cleanup_body is not None, f"{path}: cleanup() not found"
    i_trap = cleanup_body.find("trap '' INT TERM HUP")
    i_sete = cleanup_body.find("set +e")
    i_done = cleanup_body.find("CLEANUP_DONE=1")
    assert 0 <= i_trap < i_done and 0 <= i_sete < i_done, (
        f"{path}: cleanup() must mask signals & set +e strictly before CLEANUP_DONE=1"
    )

    on_sig_body = extract_func_body(lines, "on_signal")
    assert on_sig_body is not None, f"{path}: on_signal() not found"
    assert "trap '' INT TERM HUP" in on_sig_body and "set +e" in on_sig_body, (
        f"{path}: on_signal() must mask INT TERM HUP and set +e"
    )

    diag_fns = ("die", "die_usage", "warn") if is_ci else ("fail",)
    for fn in diag_fns:
        body = extract_func_body(lines, fn)
        assert body is not None, f"{path}: {fn}() not found"
        assert ">&2 || true" in body, f"{path}: {fn}() must guard >&2 with || true"

    if is_ci:
        py_blocks = re.findall(r"<<'PY'\n(.*?)\nPY(?=\n|\Z)", text, re.S)
        inv_count = len(re.findall(r'"\$PYTHON3_BIN"\s+-I\s+-B\b', text))
        assert len(py_blocks) == 7 and inv_count == 7, (
            f"{path}: expected 7 inline Python blocks matching invocations (blocks={len(py_blocks)}, inv={inv_count})"
        )
        assert re.search(r'"\$PYTHON3_BIN"\s+-I\s+-B\s+-c\b', text) is None, (
            f"{path}: unexpected -I -B -c inline Python invocation"
        )
        for b_idx, blk in enumerate(py_blocks, start=1):
            assert "os.write(2," in blk, f"{path}: inline Python block #{b_idx} missing direct os.write(2,"
            assert "sys.stderr" not in blk, f"{path}: inline Python block #{b_idx} must not reference sys.stderr"
            assert re.search(r"raise\s+SystemExit\s*\(\s*['\"]", blk) is None, (
                f"{path}: inline Python block #{b_idx} must not raise string SystemExit"
            )
            assert re.search(r"sys\.exit\s*\(\s*['\"]", blk) is None, (
                f"{path}: inline Python block #{b_idx} must not call string sys.exit"
            )
            hook_pos = blk.find("warnings.showwarning = _showwarning")
            assert hook_pos >= 0, (
                f"{path}: inline Python block #{b_idx} missing warnings.showwarning = _showwarning"
            )
            assert "sys.argv" not in blk[:hook_pos], (
                f"{path}: inline Python block #{b_idx} references sys.argv before warnings.showwarning hook"
            )
        assert "class _FD2Stream:" in py_blocks[6], f"{path}: run_unittests missing _FD2Stream"
        assert re.search(r"(bootstrap_paths_py|validate_dir_py|copy_for_scan_batch)[^\n]*\|\|\s*exit\s+1\b", text) is None, (
            f"{path}: found masked '|| exit 1' after Python helper"
        )
        copied_guards = re.findall(r'\[\[ "\$copied" =~ \^\[0-9\]\+\$ \]\]', text)
        assert len(copied_guards) == 2, f"{path}: expected 2 copied integer guards, got {len(copied_guards)}"
        assert len(re.findall(r'"\$MKTEMP_BIN" -d -- ', text)) == 3, f"{path}: expected 3 mktemp -d sites"
        assert len(re.findall(r'"\$REPO_DIR" == "\$_mk_dir/"\*', text)) == 3, (
            f"{path}: expected 3 bidirectional repo-overlap checks on _mk_dir"
        )
        assert len(re.findall(r'"\$\{_mk_dir#"\$[^"]+/"\}" == \*/\*', text)) == 3, (
            f"{path}: expected 3 direct-child _mk_dir slash checks"
        )
        assert '(( $(byte_len "$_mk_dir") > 32 ))' in text, f"{path}: missing <= 32B UNITTEST_TMPDIR SUN_LEN cap"
        git_sites = [i for i, l in enumerate(lines) if 'GIT_BIN="$(resolve_nonshim git)"' in l]
        assert len(git_sites) == 1, f"{path}: expected 1 resolve_nonshim git site, got {len(git_sites)}"
        for gi in git_sites:
            win = "\n".join(lines[gi : min(len(lines), gi + 3)])
            assert '[[ -n "$GIT_BIN" && "$GIT_BIN" == /*/* ]] || die "Invalid GIT_BIN path: $GIT_BIN"' in win, (
                f"{path}:{gi + 1}: missing early GIT_BIN /*/* guard next to resolve_nonshim git"
            )
        rgg_body = extract_func_body(lines, "run_gitleaks_git")
        assert rgg_body is not None and '[[ -n "$GIT_BIN" && "$GIT_BIN" == /*/* ]] || die "Invalid GIT_BIN path: $GIT_BIN"' in rgg_body, (
            f"{path}: missing defense-in-depth GIT_BIN /*/* guard in run_gitleaks_git"
        )
        assert '|| die "find failed while checking symlinks"' in text, (
            f"{path}: check_zero_symlinks missing find || die"
        )
        for idx, line in enumerate(lines, start=1):
            code = line.split("#", 1)[0]
            if re.search(r"(?:^|\s)1?>&2(?:\s|$)", code):
                assert "|| true" in code or "|| builtin true" in code, (
                    f"{path}:{idx}: unguarded diagnostic >&2 redirect: {line}"
                )
PY

# 12a.1 Positive controls on Bash >= 5.3: varredir_close & bash_source_fullpath activate,
#       bare unset BASH_XTRACEFD drops FD 1 under 2>&- / FD 2 under 1>&-, and unhardened
#       script + procsub under 2>&- leaks /proc/self/fd/2 open.
if (( BASH_VERSINFO[0] > 5 || (BASH_VERSINFO[0] == 5 && BASH_VERSINFO[1] >= 3) )); then
  rc=0
  _adv_run_timed none 10 "$probe_cwd" "$cap_out" "$cap_err" \
    "PATH=/usr/bin:/bin" "BASHOPTS=varredir_close:bash_source_fullpath" \
    -- "$REAL_BASH" -c 'shopt -q varredir_close && echo VR_ON; shopt -q bash_source_fullpath && echo BSF_ON' || rc=$?
  (( rc == 0 )) || fail "12a.1 positive control shopt probe failed (rc=$rc)"
  grep -Fq "VR_ON" "$cap_out" || fail "12a.1 expected varredir_close ON"
  grep -Fq "BSF_ON" "$cap_out" || fail "12a.1 expected bash_source_fullpath ON"

  rc=0
  _adv_run_timed 2 10 "$probe_cwd" "$cap_out" "$cap_err" \
    "PATH=/usr/bin:/bin" "BASH_XTRACEFD=1" \
    -- "$REAL_BASH" -c 'builtin unset -v -- BASH_XTRACEFD; echo LOST_STDOUT' || rc=$?
  (( rc != 0 )) || fail "12a.1 expected bare unset BASH_XTRACEFD=1 under 2>&- to fail"
  [[ ! -s "$cap_out" ]] || fail "12a.1 expected empty stdout after bare unset BASH_XTRACEFD=1 under 2>&-"

  rc=0
  _adv_run_timed 1 10 "$probe_cwd" "$cap_out" "$cap_err" \
    "PATH=/usr/bin:/bin" "BASH_XTRACEFD=2" \
    -- "$REAL_BASH" -c 'builtin unset -v -- BASH_XTRACEFD; echo LOST_STDERR >&2' || rc=$?
  (( rc != 0 )) || fail "12a.1 expected bare unset BASH_XTRACEFD=2 under 1>&- to fail"
  [[ ! -s "$cap_err" ]] || fail "12a.1 expected empty stderr after bare unset BASH_XTRACEFD=2 under 1>&-"

  unhardened_fd2="$d12/unhardened-fd2.sh"
  cat > "$unhardened_fd2" <<EOF
#!/usr/bin/env bash
while IFS= read -r _fn; do :; done < <(compgen -A function || true)
wait "\$!" 2>/dev/null || true
"$REAL_PYTHON3" -I -B -c '
import fcntl, os
fcntl.fcntl(2, fcntl.F_GETFD)
print("FD2_LEAKED_AS:" + os.readlink("/proc/self/fd/2"))
'
EOF
  chmod 0755 -- "$unhardened_fd2"
  rc=0
  _adv_run_timed 2 10 "$probe_cwd" "$cap_out" "$cap_err" \
    "PATH=/usr/bin:/bin" -- "$REAL_BASH" -- "$unhardened_fd2" || rc=$?
  (( rc == 0 )) || fail "12a.1 Bash 5.3 unhardened 2>&- positive control expected FD 2 leak (rc=$rc)"
  grep -Fq "FD2_LEAKED_AS:" "$cap_out" || fail "12a.1 expected FD2_LEAKED_AS in positive control"
fi

# 12a.2 Post-bootstrap_paths_py full --skip-gitleaks run under 2>&- + SHELLOPTS=errexit +
#       BASHOPTS=varredir_close:bash_source_fullpath + BASH_XTRACEFD=1|2 on BOTH single-class
#       (asserting in-process FD 2 closed via io.StringIO) and multi-class fixtures, plus a
#       direct #!python3 omarchy probe verifying FD 2 is truly closed after bootstrap_paths_py.
make_fixture_case "sec12a/single" 1 1 1
rm -f -- "$FX_REPO/tests/test-ci-local.sh"
cat > "$FX_REPO/tests/test_smoke.py" <<'EOF'
import fcntl
import os
import sys
import unittest


class Fd2ClosedSingle(unittest.TestCase):
    def test_fd2_truly_closed(self):
        self.assertIsNone(sys.stderr, "Expected sys.stderr is None under 2>&-")
        with self.assertRaises(OSError):
            fcntl.fcntl(2, fcntl.F_GETFD)
        with self.assertRaises(OSError):
            os.readlink("/proc/self/fd/2")
        extra = []
        for fd in range(3, 1024):
            try:
                fcntl.fcntl(fd, fcntl.F_GETFD)
                extra.append(fd)
            except OSError:
                pass
        self.assertEqual(extra, [], f"Leaked extra FDs under 2>&-: {extra}")
        print("SEC12A_SINGLE_FD2_CLOSED_OK")
EOF
git_clean "$FX_REPO" add -A
git_clean "$FX_REPO" commit -q -m "single-class fd2 closed probe"

omarchy_probe_bin="$d12/omarchy-probe-bin"
omarchy_ran="$d12/omarchy-fd2.ran"
cp -a -- "$SHARED_BIN_01" "$omarchy_probe_bin"
cat > "$omarchy_probe_bin/omarchy" <<EOF
#!${REAL_PYTHON3}
import errno, fcntl, os, sys
try:
    fcntl.fcntl(2, fcntl.F_GETFD)
    sys.exit(92)
except OSError as exc:
    if exc.errno != errno.EBADF:
        sys.exit(96)
try:
    os.readlink("/proc/self/fd/2")
    sys.exit(94)
except OSError:
    pass
if "IFS" in os.environ:
    sys.exit(95)
for fd in range(3, 1024):
    try:
        fcntl.fcntl(fd, fcntl.F_GETFD)
        sys.exit(93)
    except OSError:
        pass
with open("${omarchy_ran}", "wb"):
    pass
sys.exit(0)
EOF
chmod 0755 -- "$omarchy_probe_bin/omarchy"

for xfd in 1 2; do
  rm -f -- "$omarchy_ran"
  rc=0
  _adv_run_timed 2 20 "$FX_REPO" "$cap_out" "$cap_err" \
    "HOME=$FX_HOME" "PATH=$omarchy_probe_bin" "TMPDIR=$FX_TMP" "IFS=a:e:" \
    "FLEET_CI_REPO_DIR=$FX_REPO" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
    "SHELLOPTS=errexit:allexport:noclobber:noglob" \
    "BASHOPTS=varredir_close:bash_source_fullpath" \
    "BASH_XTRACEFD=$xfd" \
    -- "$REAL_BASH" -- "$CI_LOCAL" --skip-gitleaks || rc=$?
  (( rc != 124 )) || fail "12a.2 single-class 2>&- (xfd=$xfd) hung!"
  (( rc == 0 )) || fail "12a.2 single-class 2>&- --skip-gitleaks (xfd=$xfd) expected rc=0, got $rc out=$(cat -- "$cap_out")"
  [[ -f "$omarchy_ran" ]] || fail "12a.2 single-class omarchy FD-2 probe did not run (xfd=$xfd)"
  grep -Fq "SEC12A_SINGLE_FD2_CLOSED_OK" "$cap_out" || fail "12a.2 missing SEC12A_SINGLE_FD2_CLOSED_OK (xfd=$xfd)"
  grep -Fq "ALL STAGES PASSED" "$cap_out" || fail "12a.2 missing ALL STAGES PASSED (xfd=$xfd)"
done

# Multi-class fixture under 2>&- + SHELLOPTS=errexit + BASH_XTRACEFD=1|2
multi_repo="$d12/multi-repo"
populate_stub_repo "$multi_repo"
rm -f -- "$multi_repo/tests/test-ci-local.sh"
cat > "$multi_repo/tests/test_smoke.py" <<'EOF'
import unittest

class Alpha(unittest.TestCase):
    def test_alpha(self):
        print("SEC12A_MULTI_ALPHA_OK")
        self.assertTrue(True)

class Beta(unittest.TestCase):
    def test_beta(self):
        print("SEC12A_MULTI_BETA_OK")
        self.assertEqual(2 + 2, 4)
EOF
init_git_fixture "$multi_repo"

for xfd in 1 2; do
  rm -f -- "$omarchy_ran"
  rc=0
  _adv_run_timed 2 20 "$multi_repo" "$cap_out" "$cap_err" \
    "HOME=$FX_HOME" "PATH=$omarchy_probe_bin" "TMPDIR=$FX_TMP" "IFS=a:e:" \
    "FLEET_CI_REPO_DIR=$multi_repo" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
    "SHELLOPTS=errexit:allexport:noclobber:noglob" \
    "BASHOPTS=varredir_close:bash_source_fullpath" \
    "BASH_XTRACEFD=$xfd" \
    -- "$REAL_BASH" -- "$CI_LOCAL" --skip-gitleaks || rc=$?
  (( rc != 124 )) || fail "12a.2 multi-class 2>&- (xfd=$xfd) hung!"
  (( rc == 0 )) || fail "12a.2 multi-class 2>&- --skip-gitleaks (xfd=$xfd) expected rc=0, got $rc out=$(cat -- "$cap_out")"
  [[ -f "$omarchy_ran" ]] || fail "12a.2 multi-class omarchy FD-2 probe did not run (xfd=$xfd)"
  grep -Fq "SEC12A_MULTI_ALPHA_OK" "$cap_out" || fail "12a.2 multi-class missing alpha (xfd=$xfd)"
  grep -Fq "SEC12A_MULTI_BETA_OK" "$cap_out" || fail "12a.2 multi-class missing beta (xfd=$xfd)"
  grep -Fq "ALL STAGES PASSED" "$cap_out" || fail "12a.2 multi-class missing ALL STAGES PASSED (xfd=$xfd)"
done

# 12a.3 Closed FD 2 (2>&-) + SHELLOPTS=errexit exit-code preservation:
#       die_usage -> 2, die -> 1, failing bootstrap_paths_py/validate_dir_py -> 1 (NOT 120!),
#       smuggling -> 1, and tests/test-ci-local.sh self-probes -> 1.
rc=0
_adv_run_timed 2 15 "$FX_REPO" "$cap_out" "$cap_err" \
  "HOME=$empty_home" "PATH=$SHARED_BIN_11" "SHELLOPTS=errexit" \
  -- "$REAL_BASH" -- "$CI_LOCAL" --bogus-flag || rc=$?
(( rc == 2 )) || fail "12a.3 2>&- --bogus-flag expected die_usage rc=2, got $rc"

rc=0
_adv_run_timed 2 15 "$FX_REPO" "$cap_out" "$cap_err" \
  "HOME=$empty_home" "PATH=$SHARED_BIN_11" "SHELLOPTS=errexit" \
  -- "$REAL_BASH" -- "$CI_LOCAL" --strict --skip-gitleaks || rc=$?
(( rc == 1 )) || fail "12a.3 2>&- --strict --skip-gitleaks expected die rc=1, got $rc"

rc=0
_adv_run_timed 2 15 "$FX_REPO" "$cap_out" "$cap_err" \
  "HOME=/" "PATH=$SHARED_BIN_11" "TMPDIR=$FX_TMP" \
  "FLEET_CI_REPO_DIR=$FX_REPO" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
  "SHELLOPTS=errexit" \
  -- "$REAL_BASH" -- "$CI_LOCAL" || rc=$?
(( rc == 1 )) || fail "12a.3 2>&- failing bootstrap_paths_py expected rc=1 (not 120!), got $rc"

rc=0
_adv_run_timed 2 15 "$FX_REPO" "$cap_out" "$cap_err" \
  "HOME=$empty_home" "PATH=$SHARED_BIN_11" "SHELLOPTS=errexit" \
  "POSIXLY_CORRECT=1" "BASH_FUNC_my-cmd%%=() { exit 0; }" \
  -- "$REAL_BASH" -- "$CI_LOCAL" || rc=$?
(( rc == 1 )) || fail "12a.3 2>&- smuggling expected rc=1, got $rc"

rc=0
_adv_run_timed 2 15 "$probe_cwd" "$cap_out" "$cap_err" \
  "HOME=$empty_home" "PATH=$empty_bin" "SHELLOPTS=errexit" \
  "POSIXLY_CORRECT=1" "BASH_FUNC_my-cmd%%=() { exit 0; }" \
  -- "$REAL_BASH" -- "$ROOT/tests/test-ci-local.sh" || rc=$?
(( rc == 1 )) || fail "12a.3 2>&- test-ci-local.sh smuggling expected rc=1, got $rc"

rc=0
_adv_run_timed 2 15 "$probe_cwd" "$cap_out" "$cap_err" \
  "HOME=$empty_home" "PATH=$empty_bin" "SHELLOPTS=errexit" \
  -- "$REAL_BASH" -- "$ROOT/tests/test-ci-local.sh" || rc=$?
(( rc == 1 )) || fail "12a.3 2>&- test-ci-local.sh empty PATH expected rc=1, got $rc"

# 12a.4 Closed stdout (1>&-) + BASH_XTRACEFD=1|2 + varredir_close + bash_source_fullpath + SHELLOPTS=errexit
for xfd in 2 1; do
  rc=0
  _adv_run_timed 1 15 "$FX_REPO" "$cap_out" "$cap_err" \
    "HOME=$empty_home" "PATH=$SHARED_BIN_11" "TMPDIR=$FX_TMP" \
    "FLEET_CI_REPO_DIR=$FX_REPO" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
    "SHELLOPTS=errexit:allexport:noclobber:noglob" \
    "BASHOPTS=varredir_close:bash_source_fullpath" \
    "BASH_XTRACEFD=$xfd" \
    -- "$REAL_BASH" -- "$CI_LOCAL" --strict --skip-gitleaks || rc=$?
  (( rc == 1 )) || fail "12a.4 1>&- (xfd=$xfd) expected rc=1, got $rc"
  grep -Fq "ERROR [ci-local]: Refusing --skip-gitleaks" "$cap_err" \
    || fail "12a.4 1>&- (xfd=$xfd) lost stderr diagnostic: $(cat -- "$cap_err")"
  if [[ "$xfd" == "2" ]] && grep -Eiq 'bad file descriptor|ambiguous redirect|invalid file descriptor' "$cap_err"; then
    fail "12a.4 1>&- (xfd=2) emitted FD error noise: $(cat -- "$cap_err")"
  fi
done

# 12a.5 Separate stdout/stderr clean-pass under varredir_close:bash_source_fullpath + BASH_XTRACEFD=2|1
for case_spec in "full_closed_stdin|2" "full|1"; do
  IFS='|' read -r h_mode xfd <<< "$case_spec"
  rc=0
  _sec6_run_hostile "$hijack_log" "$h_mode" "$multi_repo" "$cap_out" "$cap_err" \
    "HOME=$FX_HOME" "PATH=$SHARED_BIN_11" "TMPDIR=$FX_TMP" \
    "FLEET_CI_REPO_DIR=$multi_repo" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
    "BASHOPTS=nocasematch:localvar_inherit:varredir_close:bash_source_fullpath" \
    "BASH_XTRACEFD=$xfd" \
    -- "$REAL_BASH" -- "$CI_LOCAL" || rc=$?
  (( rc == 0 )) || fail "12a.5 ($h_mode, xfd=$xfd) clean-pass failed (rc=$rc) out=$(cat -- "$cap_out") err=$(cat -- "$cap_err")"
  _sec6_assert_no_hijack "$hijack_log" "12a.5 ($h_mode, xfd=$xfd)"
  grep -Fq "ALL STAGES PASSED" "$cap_out" || fail "12a.5 ($h_mode, xfd=$xfd) missing ALL STAGES PASSED"
  grep -Fq "no leaks found" "$cap_err" || fail "12a.5 ($h_mode, xfd=$xfd) missing gitleaks stderr"
done

pass "structural audit, Bash 5.3 closed/O_RDONLY FD-2 (2>&-), varredir_close, BASH_XTRACEFD=1|2, and 1>&- diagnostics"
}

# 12b. Timeout-guarded resolve_nonshim / _init_readlink_bin / ${GIT_BIN%/*} PATH & /usr/bin/env fallback
group_12b() {
local FX_DIR FX_HOME FX_TMP FX_BIN FX_REPO
local d12 empty_home cap_out cap_err shim_real shim_hits env_silent env_hits active_repo
local sname t_spec t_name t_err t_args base_no_t real_t kind d_dir rc
local lead_fifo lead_nonexec lead_dir lead_mise lead_asdf lead_vp lead_prefix lt
local dirty_repo no_env e_case e_lbl e_path has_fixed_qmllint

d12="$TEST_ROOT/sec12b"
empty_home="$d12/empty-home"
cap_out="$d12/out"
cap_err="$d12/err"
shim_real="$d12/fake-shim-real"
shim_hits="$d12/shim-link.hits"
env_silent="$d12/env-silent"
env_hits="$d12/env-decoy.hits"
active_repo="${_SLOPOPS_CI_ACTIVE_REPO:-$ROOT}"
mkdir -p -m 700 -- "$d12" "$empty_home" "$shim_real" "$env_silent"

for sname in mise asdf vp; do
  cat > "$shim_real/$sname" <<EOF
#!${REAL_BASH}
"${REAL_PRINTF}" 'SEC12B_SHIM_HIT:%s:%s\n' "$sname" "\$0" >> "$shim_hits"
exit 98
EOF
  chmod 0755 -- "$shim_real/$sname"
done
rm -f -- "$shim_hits" "$env_hits"

make_12b_bin_without() {
  local dst="$1" omit="$2"
  rm -rf -- "$dst"
  cp -a -- "$SHARED_BIN_11" "$dst"
  if [[ "$omit" != "__none__" ]]; then
    rm -f -- "$dst/$omit"
  fi
}

make_12b_decoy() {
  local dir="$1" tool="$2" kind="$3" real_src="${4:-}"
  rm -rf -- "$dir"
  mkdir -p -m 700 -- "$dir"
  local dst="$dir/$tool"
  case "$kind" in
    nonexec)
      printf '#!%s\nexit 97\n' "$REAL_BASH" > "$dst"
      chmod 0644 -- "$dst"
      ;;
    dir)
      mkdir -p -m 755 -- "$dst"
      ;;
    fifo)
      "$REAL_MKFIFO" -m 0755 "$dst"
      ;;
    mise|asdf|vp)
      ln -s "$shim_real/$kind" "$dst"
      ;;
    shimdir)
      ln -s "$real_src" "$dst"
      ;;
  esac
}

make_fixture_case "sec12b/clean" 1 1 1
rm -f -- "$FX_REPO/tests/test-ci-local.sh"
git_clean "$FX_REPO" rm -q tests/test-ci-local.sh
git_clean "$FX_REPO" commit -q -m "remove nested stub self-test"

# 12b.1 Decoy-only rejection (nonexec, dir, 0755 FIFO, mise/asdf/vp, shimdir) for core & strict tools
for t_spec in \
  "python3|Required non-shim tool not found on PATH: python3|" \
  "find|Required tool not found on PATH: find|" \
  "mktemp|Required tool not found on PATH: mktemp|" \
  "dirname|Required tool not found on PATH: dirname|" \
  "bash|Required tool not found on PATH: bash|" \
  "git|Repository contains .git but git is not found on PATH|" \
  "gitleaks|gitleaks not found on PATH|" \
  "omarchy|omarchy CLI not found on PATH|--strict" \
  "node|node not found on PATH|--strict" \
  "quickshell|quickshell not found on PATH|--strict"; do
  IFS='|' read -r t_name t_err t_args <<< "$t_spec"
  base_no_t="$d12/no-${t_name}-bin"
  make_12b_bin_without "$base_no_t" "$t_name"
  real_t="$("$REAL_READLINK" -f -- "$SHARED_BIN_11/$t_name")"

  for kind in nonexec dir fifo mise asdf vp shimdir; do
    if [[ "$kind" == "shimdir" ]]; then
      d_dir="$d12/only-${t_name}-shim/mise/shims"
    else
      d_dir="$d12/only-${t_name}-${kind}"
    fi
    make_12b_decoy "$d_dir" "$t_name" "$kind" "$real_t"

    rc=0
    if [[ -n "$t_args" ]]; then
      _adv_run_timed none 15 "$FX_REPO" "$cap_out" "$cap_err" \
        "HOME=$empty_home" "PATH=$d_dir:$base_no_t" "TMPDIR=$FX_TMP" \
        "FLEET_CI_REPO_DIR=$FX_REPO" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
        -- "$REAL_BASH" -- "$CI_LOCAL" "$t_args" || rc=$?
    else
      _adv_run_timed none 15 "$FX_REPO" "$cap_out" "$cap_err" \
        "HOME=$empty_home" "PATH=$d_dir:$base_no_t" "TMPDIR=$FX_TMP" \
        "FLEET_CI_REPO_DIR=$FX_REPO" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
        -- "$REAL_BASH" -- "$CI_LOCAL" || rc=$?
    fi
    (( rc != 124 )) || fail "12b.1 $t_name ($kind) hung (rc=124)!"
    (( rc == 1 )) || fail "12b.1 $t_name ($kind) expected rc=1, got $rc err=$(cat -- "$cap_err")"
    [[ ! -s "$shim_hits" ]] || fail "12b.1 $t_name ($kind) executed shim decoy: $(cat -- "$shim_hits")"
    grep -Fq "$t_err" "$cap_err" || fail "12b.1 $t_name ($kind) unexpected err: $(cat -- "$cap_err")"
  done
done

# Adaptive host gate for qmllint-qt6 under --strict:
# if /usr/lib{,64}/qt6/bin/qmllint exists on host, decoy is skipped and fixed Qt6 qmllint runs (rc=0);
# otherwise fails closed (rc=1, Qt6 qmllint not found).
base_no_t="$d12/no-qmllint-bin"
make_12b_bin_without "$base_no_t" "qmllint-qt6"
rm -f -- "$base_no_t/qmllint6" "$base_no_t/qmllint"
real_t="$("$REAL_READLINK" -f -- "$SHARED_BIN_11/qmllint-qt6")"
has_fixed_qmllint=0
if [[ ( -f /usr/lib/qt6/bin/qmllint && -x /usr/lib/qt6/bin/qmllint ) || ( -f /usr/lib64/qt6/bin/qmllint && -x /usr/lib64/qt6/bin/qmllint ) ]]; then
  has_fixed_qmllint=1
fi
for kind in nonexec dir fifo mise asdf vp shimdir; do
  if [[ "$kind" == "shimdir" ]]; then
    d_dir="$d12/only-qmllint-shim/mise/shims"
  else
    d_dir="$d12/only-qmllint-${kind}"
  fi
  make_12b_decoy "$d_dir" "qmllint-qt6" "$kind" "$real_t"
  rc=0
  _adv_run_timed none 15 "$FX_REPO" "$cap_out" "$cap_err" \
    "HOME=$empty_home" "PATH=$d_dir:$base_no_t" "TMPDIR=$FX_TMP" \
    "FLEET_CI_REPO_DIR=$FX_REPO" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
    -- "$REAL_BASH" -- "$CI_LOCAL" --strict || rc=$?
  (( rc != 124 )) || fail "12b.1 qmllint-qt6 ($kind) hung (rc=124)!"
  [[ ! -s "$shim_hits" ]] || fail "12b.1 qmllint-qt6 ($kind) executed shim decoy: $(cat -- "$shim_hits")"
  if (( has_fixed_qmllint == 1 )); then
    (( rc == 0 )) || fail "12b.1 qmllint-qt6 ($kind) with host fixed Qt6 qmllint expected rc=0, got $rc err=$(cat -- "$cap_err")"
    grep -Eq '/usr/lib(64)?/qt6/bin/qmllint' "$cap_out" \
      || fail "12b.1 qmllint-qt6 ($kind) did not invoke fixed Qt6 qmllint: $(cat -- "$cap_out")"
  else
    (( rc == 1 )) || fail "12b.1 qmllint-qt6 ($kind) expected rc=1, got $rc err=$(cat -- "$cap_err")"
    grep -Fq "Qt6 qmllint not found" "$cap_err" || fail "12b.1 qmllint-qt6 ($kind) unexpected err: $(cat -- "$cap_err")"
  fi
done

# 12b.2 Batched leading decoys in NON-SHIM-NAMED dirs ahead of real bins:
#       proves pure-Bash resolve_nonshim skip, STAT_BIN non-shim resolution,
#       GIT_BIN in discover_all_files, and ${GIT_BIN%/*} PATH prepend around gitleaks git!
lead_fifo="$d12/lead-fifo-nonshim"
lead_nonexec="$d12/lead-nonexec-nonshim"
lead_dir="$d12/lead-dir-nonshim"
lead_mise="$d12/lead-mise-nonshim"
lead_asdf="$d12/lead-asdf-nonshim"
lead_vp="$d12/lead-vp-nonshim"
mkdir -p -m 700 -- "$lead_fifo" "$lead_nonexec" "$lead_dir" "$lead_mise" "$lead_asdf" "$lead_vp"
for lt in python3 gitleaks git find mktemp dirname bash stat env omarchy qmllint-qt6 node quickshell; do
  "$REAL_MKFIFO" -m 0755 "$lead_fifo/$lt"
  printf '#!%s\nexit 97\n' "$REAL_BASH" > "$lead_nonexec/$lt"
  chmod 0644 -- "$lead_nonexec/$lt"
  mkdir -p -m 755 -- "$lead_dir/$lt"
  ln -s "$shim_real/mise" "$lead_mise/$lt"
  ln -s "$shim_real/asdf" "$lead_asdf/$lt"
  ln -s "$shim_real/vp" "$lead_vp/$lt"
done
lead_prefix="${lead_fifo}:${lead_nonexec}:${lead_dir}:${lead_mise}:${lead_asdf}:${lead_vp}"

rc=0
_adv_run_timed none 25 "$FX_REPO" "$cap_out" "$cap_err" \
  "HOME=$FX_HOME" "PATH=${lead_prefix}:${SHARED_BIN_11}" "TMPDIR=$FX_TMP" \
  "FLEET_CI_REPO_DIR=$FX_REPO" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
  -- "$REAL_BASH" -- "$CI_LOCAL" --strict || rc=$?
(( rc != 124 )) || fail "12b.2 clean batched leading decoys hung (rc=124)!"
(( rc == 0 )) || fail "12b.2 clean batched leading decoys failed (rc=$rc) err=$(cat -- "$cap_err")"
[[ ! -s "$shim_hits" ]] || fail "12b.2 clean batched leading decoys hit shim: $(cat -- "$shim_hits")"
grep -Fq "ALL STAGES PASSED" "$cap_out" || fail "12b.2 missing ALL STAGES PASSED"
grep -Fq "no leaks found" "$cap_err" || fail "12b.2 missing gitleaks stderr output"

# Dirty committed fixture under batched leading non-shim decoys: proves gitleaks git uses real GIT_BIN
dirty_repo="$d12/dirty-repo"
populate_stub_repo "$dirty_repo"
rm -f -- "$dirty_repo/tests/test-ci-local.sh"
printf '%s\n' "$SYNTH_LINE" > "$dirty_repo/committed_secret.txt"
init_git_fixture "$dirty_repo"

rc=0
_adv_run_timed none 25 "$dirty_repo" "$cap_out" "$cap_err" \
  "HOME=$FX_HOME" "PATH=${lead_prefix}:${SHARED_BIN_11}" "TMPDIR=$FX_TMP" \
  "FLEET_CI_REPO_DIR=$dirty_repo" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
  -- "$REAL_BASH" -- "$CI_LOCAL" || rc=$?
(( rc != 124 )) || fail "12b.2 dirty batched leading decoys hung (rc=124)!"
(( rc == 1 )) || fail "12b.2 dirty batched leading decoys expected rc=1, got $rc"
[[ ! -s "$shim_hits" ]] || fail "12b.2 dirty batched leading decoys hit shim: $(cat -- "$shim_hits")"
grep -Fq "leaks found" "$cap_err" || fail "12b.2 dirty batched leading decoys missing leaks found: $(cat -- "$cap_err")"

# 12b.3 /usr/bin/env fallback beats missing/nonexec/FIFO/dir/mise/silent-0 env decoys under smuggling
no_env="$d12/no-env-bin"
make_12b_bin_without "$no_env" "env"
cat > "$env_silent/env" <<EOF
#!${REAL_BASH}
"${REAL_PRINTF}" 'SEC12B_ENV_SILENT_HIT\n' >> "$env_hits"
exit 0
EOF
chmod 0755 -- "$env_silent/env"

for e_case in \
  "no_env|$no_env" \
  "nonexec|$lead_nonexec:$no_env" \
  "fifo|$lead_fifo:$no_env" \
  "dir|$lead_dir:$no_env" \
  "mise|$lead_mise:$no_env" \
  "silent|$env_silent:$no_env"; do
  e_lbl="${e_case%%|*}"
  e_path="${e_case#*|}"
  rc=0
  _adv_run_timed none 15 "$FX_REPO" "$cap_out" "$cap_err" \
    "HOME=$empty_home" "PATH=$e_path" \
    "POSIXLY_CORRECT=1" "BASH_FUNC_my-cmd%%=() { exit 0; }" \
    -- "$REAL_BASH" -- "$CI_LOCAL" --help || rc=$?
  (( rc != 124 )) || fail "12b.3 env=$e_lbl hung (rc=124)!"
  (( rc == 1 )) || fail "12b.3 env=$e_lbl expected rc=1, got $rc"
  [[ ! -s "$env_hits" && ! -s "$shim_hits" ]] || fail "12b.3 env=$e_lbl executed env/shim decoy!"
  grep -Fq "refusing residual BASH_FUNC_* environment variable: BASH_FUNC_my-cmd%%" "$cap_err" \
    || fail "12b.3 env=$e_lbl unexpected err: $(cat -- "$cap_err")"
done

pass "timeout-guarded resolve_nonshim, \${GIT_BIN%/*} PATH prepend, and /usr/bin/env fallback reject all decoys without hanging"
}

# 12c. lstat('/sym/.') & /sym/./ trailing-dot symlink rejection, unset HOME --help,
#      Bash 5.3 BASHOPTS=bash_source_fullpath $0 guard, and internal-var caller-sentinel preservation
group_12c() {
local FX_DIR FX_HOME FX_TMP FX_BIN FX_REPO
local d12 real_target sym_dir sym_repo bsf_dir bsf_probe cap_out cap_err active_repo
local bad_tmp bad_home bad_repo repo_var bad_inv rc
local sent_ci_tmp sent_ci_work sent_tmp_work sent_ut_tmp sent_base_tmp sdir probe_ran leftover

d12="$TEST_ROOT/sec12c"
real_target="$d12/sym-target-real"
sym_dir="$d12/sym-link"
sym_repo="$d12/sym-repo"
bsf_dir="$d12/bsf"
cap_out="$d12/out"
cap_err="$d12/err"
active_repo="${_SLOPOPS_CI_ACTIVE_REPO:-$ROOT}"
mkdir -p -m 700 -- "$d12" "$real_target" "$bsf_dir"
ln -s "$real_target" "$sym_dir"

make_fixture_case "sec12c/clean" 1 1 1
rm -f -- "$FX_REPO/tests/test-ci-local.sh"
git_clean "$FX_REPO" rm -q tests/test-ci-local.sh
git_clean "$FX_REPO" commit -q -m "remove nested stub self-test"
ln -s "$FX_REPO" "$sym_repo"

# 12c.1 lstat('/sym/.') & /sym/./ across TMPDIR, HOME (set & unset TMPDIR), FLEET_CI_REPO_DIR & SLOPOPS_CI_REPO_DIR
for bad_tmp in "$sym_dir/." "$sym_dir/./"; do
  rc=0
  _adv_run_timed none 15 "$FX_REPO" "$cap_out" "$cap_err" \
    "HOME=$FX_HOME" "PATH=$FX_BIN" "TMPDIR=$bad_tmp" \
    "FLEET_CI_REPO_DIR=$FX_REPO" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
    -- "$REAL_BASH" -- "$CI_LOCAL" || rc=$?
  (( rc == 1 )) || fail "12c.1 TMPDIR='$bad_tmp' expected rc=1, got $rc"
  grep -Fq "refusing '.' component in TMPDIR" "$cap_err" \
    || fail "12c.1 TMPDIR='$bad_tmp' unexpected err: $(cat -- "$cap_err")"
done

for bad_home in "$sym_dir/." "$sym_dir/./"; do
  rc=0
  _adv_run_timed none 15 "$FX_REPO" "$cap_out" "$cap_err" \
    "HOME=$bad_home" "PATH=$FX_BIN" \
    "FLEET_CI_REPO_DIR=$FX_REPO" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
    -- "$REAL_BASH" -- "$CI_LOCAL" || rc=$?
  (( rc == 1 )) || fail "12c.1 unset-TMPDIR HOME='$bad_home' expected rc=1, got $rc"
  grep -Fq "refusing '.' component in HOME" "$cap_err" \
    || fail "12c.1 unset-TMPDIR HOME='$bad_home' unexpected err: $(cat -- "$cap_err")"

  rc=0
  _adv_run_timed none 15 "$FX_REPO" "$cap_out" "$cap_err" \
    "HOME=$bad_home" "PATH=$FX_BIN" "TMPDIR=$FX_TMP" \
    "FLEET_CI_REPO_DIR=$FX_REPO" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
    -- "$REAL_BASH" -- "$CI_LOCAL" || rc=$?
  (( rc == 1 )) || fail "12c.1 set-TMPDIR HOME='$bad_home' expected rc=1, got $rc"
  grep -Fq "refusing '.' component in HOME" "$cap_err" \
    || fail "12c.1 set-TMPDIR HOME='$bad_home' unexpected err: $(cat -- "$cap_err")"
done

for repo_var in FLEET_CI_REPO_DIR SLOPOPS_CI_REPO_DIR; do
  for bad_repo in "$sym_repo" "$sym_repo/." "$sym_repo/./" "./sym-repo/."; do
    rc=0
    _adv_run_timed none 15 "$d12" "$cap_out" "$cap_err" \
      "HOME=$FX_HOME" "PATH=$FX_BIN" "TMPDIR=$FX_TMP" \
      "${repo_var}=$bad_repo" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
      -- "$REAL_BASH" -- "$CI_LOCAL" || rc=$?
    (( rc == 1 )) || fail "12c.1 ${repo_var}='$bad_repo' expected rc=1, got $rc"
    grep -Eq "refusing (symlink|'\.' component in) repository directory" "$cap_err" \
      || fail "12c.1 ${repo_var}='$bad_repo' unexpected err: $(cat -- "$cap_err")"
  done
done

[[ -z "$(ls -A "$real_target")" ]] \
  || fail "12c.1 symlink rejections mutated symlink target: $(ls -A "$real_target")"

# 12c.2 Unset HOME --help exits 0 cleanly
rc=0
_adv_run_timed none 15 "$d12" "$cap_out" "$cap_err" \
  "!UNSET:HOME" "PATH=$FX_BIN" \
  -- "$REAL_BASH" -- "$CI_LOCAL" --help || rc=$?
(( rc == 0 )) || fail "12c.2 unset HOME --help expected rc=0, got $rc err=$(cat -- "$cap_err")"
grep -Fq "Usage: ./scripts/ci-local.sh" "$cap_out" || fail "12c.2 unset HOME --help missing Usage"

# 12c.3 Bash 5.3 BASHOPTS=bash_source_fullpath positive control + $0 guard + valid relative invocation
if (( BASH_VERSINFO[0] > 5 || (BASH_VERSINFO[0] == 5 && BASH_VERSINFO[1] >= 3) )); then
  bsf_probe="$bsf_dir/real-bsf-probe.sh"
  cat > "$bsf_probe" <<'EOF'
#!/usr/bin/env bash
printf 'BS=%s\nARG0=%s\n' "${BASH_SOURCE[0]}" "$0"
EOF
  chmod 0755 -- "$bsf_probe"
  ln -s "$bsf_probe" "$bsf_dir/sym-bsf-probe.sh"
  rc=0
  _adv_run_timed none 10 "$bsf_dir" "$cap_out" "$cap_err" \
    "PATH=/usr/bin:/bin" "BASHOPTS=bash_source_fullpath" \
    -- "$REAL_BASH" -- "$bsf_dir/sym-bsf-probe.sh" || rc=$?
  (( rc == 0 )) || fail "12c.3 Bash 5.3 bash_source_fullpath positive control failed (rc=$rc)"
  grep -Fq "BS=$bsf_probe" "$cap_out" || fail "12c.3 expected BASH_SOURCE[0] pre-dereferenced"
  grep -Fq "ARG0=$bsf_dir/sym-bsf-probe.sh" "$cap_out" || fail "12c.3 expected \$0 un-dereferenced"
fi

ln -s "$CI_LOCAL" "$bsf_dir/sym-ci-local.sh"
ln -s "$ROOT/scripts" "$bsf_dir/sym-scripts"
for bad_inv in \
  "$bsf_dir/sym-ci-local.sh" \
  "$bsf_dir/sym-scripts/ci-local.sh" \
  "$bsf_dir/sym-scripts/./ci-local.sh" \
  "./sym-scripts/./ci-local.sh"; do
  rc=0
  _adv_run_timed none 15 "$bsf_dir" "$cap_out" "$cap_err" \
    "HOME=$FX_HOME" "PATH=$FX_BIN" "TMPDIR=$FX_TMP" \
    "FLEET_CI_REPO_DIR=$FX_REPO" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
    "BASHOPTS=bash_source_fullpath" \
    -- "$REAL_BASH" -- "$bad_inv" || rc=$?
  (( rc == 1 )) || fail "12c.3 $bad_inv under bash_source_fullpath expected rc=1, got $rc"
  grep -Eiq "Refusing missing or symlinked|refusing symlink|refusing '\.' component" "$cap_err" \
    || fail "12c.3 $bad_inv unexpected err: $(cat -- "$cap_err")"
done

rc=0
_adv_run_timed none 25 "$ROOT" "$cap_out" "$cap_err" \
  "HOME=$FX_HOME" "PATH=$FX_BIN" "TMPDIR=$FX_TMP" \
  "FLEET_CI_REPO_DIR=$FX_REPO" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
  "BASHOPTS=bash_source_fullpath" \
  -- "$REAL_BASH" -- ./scripts/ci-local.sh || rc=$?
(( rc == 0 )) || fail "12c.3 valid relative ./scripts/ci-local.sh under bash_source_fullpath failed (rc=$rc) err=$(cat -- "$cap_err")"
grep -Fq "ALL STAGES PASSED" "$cap_out" || fail "12c.3 relative invocation missing ALL STAGES PASSED"

# 12c.4 Internal-var caller-sentinel preservation & zero child leakage
sent_ci_tmp="$d12/sent-ci-tmp"
sent_ci_work="$d12/sent-ci-work"
sent_tmp_work="$d12/sent-tmp-work"
sent_ut_tmp="$d12/sent-ut-tmp"
sent_base_tmp="$d12/sent-base-tmp"
probe_ran="$d12/sent-child.ran"
for sdir in "$sent_ci_tmp" "$sent_ci_work" "$sent_tmp_work" "$sent_ut_tmp" "$sent_base_tmp"; do
  mkdir -p -m 700 -- "$sdir"
  printf 'keep\n' > "$sdir/keep.txt"
done

cat > "$FX_REPO/tests/test_smoke.py" <<'EOF'
import os
import unittest

class InternalEnvCheck(unittest.TestCase):
    def test_no_internal_leaks(self):
        forbidden = {
            "CI_TMPDIR", "CI_WORK", "TMP_WORK", "UNITTEST_TMPDIR", "BASE_TMPDIR",
            "CLEANUP_DONE", "FIND_BIN", "_fleet_ci_fd2_closed",
            "IN_GIT_REPO", "GIT_REPO_CHECKED", "CHECK_TAG", "CHECK_TAG_SET",
        }
        leaked = sorted(k for k in forbidden if k in os.environ)
        self.assertEqual(leaked, [], f"Internal vars leaked to Stage 7: {leaked}")
        print("SEC12C_STAGE7_NO_INTERNAL_LEAK")
EOF
cat > "$FX_REPO/tests/test-ci-local.sh" <<EOF
#!/usr/bin/env bash
set -euo pipefail
for v in CI_TMPDIR CI_WORK TMP_WORK UNITTEST_TMPDIR BASE_TMPDIR CLEANUP_DONE FIND_BIN _fleet_ci_fd2_closed IN_GIT_REPO GIT_REPO_CHECKED CHECK_TAG CHECK_TAG_SET; do
  if [[ -n "\${!v+x}" ]]; then
    printf 'STAGE8_INTERNAL_LEAK:%s=%s\n' "\$v" "\${!v}" >&2
    exit 1
  fi
done
: > "$probe_ran"
EOF
chmod 0755 -- "$FX_REPO/tests/test-ci-local.sh"
git_clean "$FX_REPO" add -A
git_clean "$FX_REPO" commit -q -m "add internal-var leak probes"

# (a) --help
rc=0
_adv_run_timed none 15 "$FX_REPO" "$cap_out" "$cap_err" \
  "HOME=$FX_HOME" "PATH=$FX_BIN" \
  "CI_TMPDIR=$sent_ci_tmp" "CI_WORK=$sent_ci_work" "TMP_WORK=$sent_tmp_work" \
  "UNITTEST_TMPDIR=$sent_ut_tmp" "BASE_TMPDIR=$sent_base_tmp" \
  "CLEANUP_DONE=1" "FIND_BIN=/nonexistent/evil-find" "_fleet_ci_fd2_closed=1" \
  "IN_GIT_REPO=1" "CHECK_TAG=v9.9.9" "CHECK_TAG_SET=1" \
  -- "$REAL_BASH" -- "$CI_LOCAL" --help || rc=$?
(( rc == 0 )) || fail "12c.4 --help with internal vars failed (rc=$rc)"

# (b) post-trap failing run (--check-tag v9.9.9)
rc=0
_adv_run_timed none 15 "$FX_REPO" "$cap_out" "$cap_err" \
  "HOME=$FX_HOME" "PATH=$FX_BIN" "TMPDIR=$FX_TMP" \
  "FLEET_CI_REPO_DIR=$FX_REPO" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
  "CI_TMPDIR=$sent_ci_tmp" "CI_WORK=$sent_ci_work" "TMP_WORK=$sent_tmp_work" \
  "UNITTEST_TMPDIR=$sent_ut_tmp" "BASE_TMPDIR=$sent_base_tmp" \
  "CLEANUP_DONE=1" "FIND_BIN=/nonexistent/evil-find" "_fleet_ci_fd2_closed=1" \
  "IN_GIT_REPO=1" "CHECK_TAG=v9.9.9" "CHECK_TAG_SET=1" \
  -- "$REAL_BASH" -- "$CI_LOCAL" --check-tag v9.9.9 || rc=$?
(( rc == 1 )) || fail "12c.4 post-trap fail with internal vars expected rc=1, got $rc"

# (c) clean full run (must NOT trigger --check-tag v9.9.9 from caller CHECK_TAG/CHECK_TAG_SET!)
rm -f -- "$probe_ran"
rc=0
_adv_run_timed none 25 "$FX_REPO" "$cap_out" "$cap_err" \
  "HOME=$FX_HOME" "PATH=$FX_BIN" "TMPDIR=$FX_TMP" \
  "FLEET_CI_REPO_DIR=$FX_REPO" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
  "CI_TMPDIR=$sent_ci_tmp" "CI_WORK=$sent_ci_work" "TMP_WORK=$sent_tmp_work" \
  "UNITTEST_TMPDIR=$sent_ut_tmp" "BASE_TMPDIR=$sent_base_tmp" \
  "CLEANUP_DONE=1" "FIND_BIN=/nonexistent/evil-find" "_fleet_ci_fd2_closed=1" \
  "IN_GIT_REPO=1" "CHECK_TAG=v9.9.9" "CHECK_TAG_SET=1" \
  -- "$REAL_BASH" -- "$CI_LOCAL" || rc=$?
(( rc == 0 )) || fail "12c.4 clean full run with internal vars failed (rc=$rc) err=$(cat -- "$cap_err")"
[[ -f "$probe_ran" ]] || fail "12c.4 Stage 8 internal-var probe did not run"
grep -Fq "SEC12C_STAGE7_NO_INTERNAL_LEAK" "$cap_out" || fail "12c.4 missing Stage 7 internal-var sentinel"
grep -Fq "ALL STAGES PASSED" "$cap_out" || fail "12c.4 missing ALL STAGES PASSED"

for sdir in "$sent_ci_tmp" "$sent_ci_work" "$sent_tmp_work" "$sent_ut_tmp" "$sent_base_tmp"; do
  [[ -f "$sdir/keep.txt" ]] || fail "12c.4 caller sentinel deleted or damaged: $sdir"
done
[[ -z "$(ls -A "$FX_TMP")" ]] || fail "12c.4 leaked real work dirs despite caller CLEANUP_DONE=1: $(ls -A "$FX_TMP")"
if [[ -d "$FX_HOME/.cache" ]]; then
  leftover="$(find "$FX_HOME/.cache" -maxdepth 1 \( -name 'slopops-ci.*' -o -name 'slopops-work.*' \) -print)"
  [[ -z "$leftover" ]] || fail "12c.4 leaked cache dirs despite caller CLEANUP_DONE=1: $leftover"
fi

pass "lstat('/sym/.') closure, unset HOME --help, Bash 5.3 bash_source_fullpath \$0 guard, and internal-var caller-sentinel preservation"
}

# 12d. Deterministic two-way handshake SIGTERM + SIGINT storm cleanup() tests
#      (unset TMPDIR, in-HOME adopted TMPDIR, and >40-byte /tmp/so-u.* UNITTEST_TMPDIR)
group_12d() {
local FX_DIR FX_HOME FX_TMP FX_BIN FX_REPO
local d12 sig_bin in_cleanup storm_done stage_ready cap_out cap_err active_repo
local home_unset home_adopted adopted_tmp home_ut long_adopted_tmp ut_repo

d12="$TEST_ROOT/sec12d"
sig_bin="$d12/sig-bin"
in_cleanup="$d12/in-cleanup.ready"
storm_done="$d12/storm-done.ready"
stage_ready="$d12/stage.ready"
cap_out="$d12/out"
cap_err="$d12/err"
active_repo="${_SLOPOPS_CI_ACTIVE_REPO:-$ROOT}"
mkdir -p -m 700 -- "$d12"

cp -a -- "$SHARED_BIN_11" "$sig_bin"
rm -f -- "$sig_bin/rm" "$sig_bin/gitleaks"
ln -sf "$REAL_STAT" "$sig_bin/stat"

# Wrapper rm pauses inside cleanup() when removing slopops-work.* or so-u.* temp dirs
cat > "$sig_bin/rm" <<EOF
#!${REAL_BASH}
set -euo pipefail
_pause=0
for _a in "\$@"; do
  case "\${_a##*/}" in
    slopops-work.*|so-u.*) _pause=1 ;;
  esac
done
if (( _pause == 1 )) && [[ ! -f "${in_cleanup}" ]]; then
  : > "${in_cleanup}.tmp"
  mv -- "${in_cleanup}.tmp" "${in_cleanup}"
  _w=0
  while (( _w < 150 )) && [[ ! -f "${storm_done}" ]]; do
    "${REAL_SLEEP}" 0.02
    _w=\$((_w + 1))
  done
fi
exec "${REAL_RM}" "\$@"
EOF
chmod 0755 -- "$sig_bin/rm"

# Wrapper gitleaks plants a 0500 read-only subdir inside $TMPDIR, signals ready, and sleeps for SIGTERM
cat > "$sig_bin/gitleaks" <<EOF
#!${REAL_BASH}
set -euo pipefail
mkdir -p -m 700 -- "\$TMPDIR/ro-sub"
: > "\$TMPDIR/ro-sub/pinned"
chmod 0500 -- "\$TMPDIR/ro-sub"
printf '%s\n' "\$TMPDIR" > "${stage_ready}.tmp"
mv -- "${stage_ready}.tmp" "${stage_ready}"
exec "${REAL_SLEEP}" 30
EOF
chmod 0755 -- "$sig_bin/gitleaks"

make_fixture_case "sec12d/clean" 1 1 1
rm -f -- "$FX_REPO/tests/test-ci-local.sh"
git_clean "$FX_REPO" rm -q tests/test-ci-local.sh
git_clean "$FX_REPO" commit -q -m "remove nested stub self-test"

run_slopops_sig_storm() {
  "$REAL_PYTHON3" -I -B - "$@" <<'PY'
import os
import shutil
import signal
import subprocess
import sys
import time

mode, stage_ready, in_cleanup_ready, storm_done_ready, cache_dir, adopted_tmp, out_path, err_path = sys.argv[1:9]
sep = sys.argv.index("--")
env = {}
for kv in sys.argv[9:sep]:
    k, v = kv.split("=", 1)
    env[k] = v
cmd = sys.argv[sep + 1 :]

for f in (
    stage_ready, stage_ready + ".tmp",
    in_cleanup_ready, in_cleanup_ready + ".tmp",
    storm_done_ready, storm_done_ready + ".tmp",
):
    try:
        os.unlink(f)
    except FileNotFoundError:
        pass

proc = None
ro_extra = []
ut_tmp_cleanup = None
try:
    with open(out_path, "wb") as fout, open(err_path, "wb") as ferr:
        proc = subprocess.Popen(
            cmd,
            env=env,
            stdin=subprocess.DEVNULL,
            stdout=fout,
            stderr=ferr,
            close_fds=True,
            start_new_session=True,
        )
        deadline = time.monotonic() + 20.0
        while time.monotonic() < deadline:
            if os.path.exists(stage_ready):
                break
            if proc.poll() is not None:
                fout.flush()
                ferr.flush()
                sys.stderr.write(
                    f"12d({mode}) exited early (rc={proc.returncode})\n"
                    f"out={open(out_path, errors='replace').read()}\n"
                    f"err={open(err_path, errors='replace').read()}\n"
                )
                sys.exit(1)
            time.sleep(0.05)
        if not os.path.exists(stage_ready):
            sys.stderr.write(f"12d({mode}) timed out waiting for stage_ready\n")
            sys.exit(1)

        info_lines = open(stage_ready, encoding="utf-8").read().splitlines()
        work_tmp = info_lines[0].strip()
        ci_work = info_lines[1].strip() if len(info_lines) > 1 and info_lines[1].strip() else os.path.dirname(work_tmp)
        ro_extra.append(os.path.join(work_tmp, "ro-sub"))

        ci_tmpdirs = []
        if mode == "unset_tmp":
            ci_tmpdirs = [
                os.path.join(cache_dir, e)
                for e in os.listdir(cache_dir)
                if e.startswith("slopops-ci.")
            ]
            assert len(ci_tmpdirs) == 1, f"12d(unset_tmp) expected 1 CI_TMPDIR, got {ci_tmpdirs}"
            ro_sib = os.path.join(ci_tmpdirs[0], "ro-sib")
            os.makedirs(ro_sib, mode=0o700, exist_ok=True)
            with open(os.path.join(ro_sib, "pinned"), "wb"):
                pass
            os.chmod(ro_sib, 0o500)
            ro_extra.append(ro_sib)
        elif mode == "adopted_tmp":
            assert os.path.dirname(ci_work) == adopted_tmp, (
                f"12d(adopted_tmp) expected CI_WORK inside adopted_tmp ({adopted_tmp}), got {ci_work}"
            )
        elif mode == "unittest_tmp":
            ut_tmp_cleanup = work_tmp
            assert work_tmp.startswith("/tmp/so-u."), (
                f"12d(unittest_tmp) expected /tmp/so-u.* UNITTEST_TMPDIR, got {work_tmp}"
            )
            assert os.path.dirname(ci_work) == adopted_tmp, (
                f"12d(unittest_tmp) expected CI_WORK inside long adopted_tmp ({adopted_tmp}), got {ci_work}"
            )
            ro_extra.append(os.path.join(work_tmp, "ro-ut"))
            ro_extra.append(os.path.join(ci_work, "tmp", "ro-work"))

        os.killpg(proc.pid, signal.SIGTERM)

        c_deadline = time.monotonic() + 12.0
        while time.monotonic() < c_deadline:
            if os.path.exists(in_cleanup_ready) or proc.poll() is not None:
                break
            time.sleep(0.01)
        assert os.path.exists(in_cleanup_ready), f"12d({mode}) in-cleanup.ready never observed"

        # Deliver SIGINT storm while cleanup() is paused inside wrapper rm;
        # killpg MUST succeed (no ESRCH), proving cleanup() is alive and masked.
        for _ in range(2):
            os.killpg(proc.pid, signal.SIGINT)
            time.sleep(0.02)

        with open(storm_done_ready + ".tmp", "wb"):
            pass
        os.replace(storm_done_ready + ".tmp", storm_done_ready)

        rc = proc.wait(timeout=20)
        proc = None

    assert rc == 143, f"12d({mode}) expected exit 143 under SIGTERM+SIGINT storm, got {rc}"
    assert not os.path.lexists(work_tmp), f"12d({mode}) leaked work_tmp: {work_tmp}"
    assert not os.path.lexists(ci_work), f"12d({mode}) leaked CI_WORK: {ci_work}"
    for p in ci_tmpdirs:
        assert not os.path.lexists(p), f"12d({mode}) leaked CI_TMPDIR: {p}"
    if mode == "unset_tmp":
        assert sorted(os.listdir(cache_dir)) == ["keep-sentinel"], (
            f"12d(unset_tmp) cache drift: {os.listdir(cache_dir)}"
        )
    elif mode in ("adopted_tmp", "unittest_tmp"):
        assert sorted(os.listdir(adopted_tmp)) == ["output.fifo"], (
            f"12d({mode}) caller adopted TMPDIR mutated/leaked: {os.listdir(adopted_tmp)}"
        )
        if os.path.isdir(cache_dir):
            leaked_ci = [e for e in os.listdir(cache_dir) if e.startswith("slopops-ci.")]
            assert not leaked_ci, f"12d({mode}) unexpected slopops-ci.* in cache: {leaked_ci}"
finally:
    if proc is not None and proc.poll() is None:
        try:
            with open(storm_done_ready + ".tmp", "wb"):
                pass
            os.replace(storm_done_ready + ".tmp", storm_done_ready)
        except OSError:
            pass
        try:
            os.killpg(proc.pid, signal.SIGKILL)
        except OSError:
            pass
        try:
            proc.wait(timeout=3)
        except subprocess.TimeoutExpired:
            pass
    for d in ro_extra:
        if os.path.isdir(d):
            try:
                os.chmod(d, 0o700)
            except OSError:
                pass
    if ut_tmp_cleanup and ut_tmp_cleanup.startswith("/tmp/so-u.") and os.path.isdir(ut_tmp_cleanup):
        for root_p, dirs_p, _ in os.walk(ut_tmp_cleanup):
            for dp in dirs_p:
                try:
                    os.chmod(os.path.join(root_p, dp), 0o700)
                except OSError:
                    pass
        shutil.rmtree(ut_tmp_cleanup, ignore_errors=True)
PY
}

# Mode 1: unset TMPDIR (0500 subdirs in both CI_WORK and CI_TMPDIR; keep-sentinel preserved)
home_unset="$d12/home-unset"
mkdir -p -m 700 -- "$home_unset/.cache/keep-sentinel"
printf 'keep\n' > "$home_unset/.cache/keep-sentinel/ok.txt"
run_slopops_sig_storm "unset_tmp" "$stage_ready" "$in_cleanup" "$storm_done" \
  "$home_unset/.cache" "" "$cap_out" "$cap_err" \
  "HOME=$home_unset" "PATH=$sig_bin" "FLEET_CI_REPO_DIR=$FX_REPO" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
  -- "$REAL_BASH" -- "$CI_LOCAL" || fail "12d Mode 1 (unset_tmp) signal storm failed"

# Mode 2: in-HOME adopted TMPDIR (output.fifo sentinel preserved, non-vacuous BASE_TMPDIR adoption)
home_adopted="$d12/home-adopted"
adopted_tmp="$home_adopted/tmp"
mkdir -p -m 700 -- "$adopted_tmp"
printf 'keep-fifo\n' > "$adopted_tmp/output.fifo"
run_slopops_sig_storm "adopted_tmp" "$stage_ready" "$in_cleanup" "$storm_done" \
  "$home_adopted/.cache" "$adopted_tmp" "$cap_out" "$cap_err" \
  "HOME=$home_adopted" "PATH=$sig_bin" "TMPDIR=$adopted_tmp" \
  "FLEET_CI_REPO_DIR=$FX_REPO" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
  -- "$REAL_BASH" -- "$CI_LOCAL" || fail "12d Mode 2 (adopted_tmp) signal storm failed"

# Mode 3: long (>40-byte) in-HOME adopted TMPDIR triggering /tmp/so-u.* UNITTEST_TMPDIR during Stage 7
home_ut="$d12/home-ut"
long_adopted_tmp="$home_ut/long-adopted-tmpdir-for-quickshell-ipc-limit"
ut_repo="$d12/ut-repo"
mkdir -p -m 700 -- "$long_adopted_tmp"
printf 'keep-fifo\n' > "$long_adopted_tmp/output.fifo"
populate_stub_repo "$ut_repo"
rm -f -- "$ut_repo/tests/test-ci-local.sh"
cat > "$ut_repo/tests/test_smoke.py" <<EOF
import os
import time
import unittest


class SignalStormHook(unittest.TestCase):
    def test_wait_for_sigterm(self):
        ut_tmp = os.environ["TMPDIR"]
        ci_work = os.path.dirname(os.path.dirname(os.environ["XDG_CACHE_HOME"]))
        ro_ut = os.path.join(ut_tmp, "ro-ut")
        os.makedirs(ro_ut, mode=0o700, exist_ok=True)
        with open(os.path.join(ro_ut, "pinned"), "wb"):
            pass
        os.chmod(ro_ut, 0o500)
        ro_work = os.path.join(ci_work, "tmp", "ro-work")
        os.makedirs(ro_work, mode=0o700, exist_ok=True)
        with open(os.path.join(ro_work, "pinned"), "wb"):
            pass
        os.chmod(ro_work, 0o500)
        tmp_path = "${stage_ready}.tmp"
        with open(tmp_path, "w", encoding="utf-8") as f:
            f.write(f"{ut_tmp}\n{ci_work}\n")
        os.replace(tmp_path, "${stage_ready}")
        time.sleep(30)
EOF
init_git_fixture "$ut_repo"

run_slopops_sig_storm "unittest_tmp" "$stage_ready" "$in_cleanup" "$storm_done" \
  "$home_ut/.cache" "$long_adopted_tmp" "$cap_out" "$cap_err" \
  "HOME=$home_ut" "PATH=$sig_bin" "TMPDIR=$long_adopted_tmp" \
  "FLEET_CI_REPO_DIR=$ut_repo" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
  -- "$REAL_BASH" -- "$CI_LOCAL" || fail "12d Mode 3 (unittest_tmp) signal storm failed"

pass "two-way handshake SIGTERM + SIGINT storm cleanup (unset TMPDIR, adopted TMPDIR, and /tmp/so-u.* UNITTEST_TMPDIR; rc=143, 0500 subdirs removed, sentinels preserved)"
}

# 13. BASH_FUNC_break%% + /proc/self/fdinfo/2 O_RDONLY builtin break, builtin export -n -- IFS,
#     2>&- & EPIPE smuggling/diagnostics/warnings, pure-Bash git ls-files -z,
#     non-vacuous ${GIT_BIN%/*} PATH prepend, and pre-mktemp test-ci-local.sh self-probes
group_13() {
local FX_DIR FX_HOME FX_TMP FX_BIN FX_REPO
local d13 out_f err_f hlog active_repo rc xfd sm_val
local cat_probe_bin omarchy_probe_bin cat_ran omarchy_ran stage8_ran
local epipe_gl_bin epipe_gl_log decoy_norm_dir decoy_shim_real decoy_git_hits
local empty_bin self_home self_tmp

d13="$TEST_ROOT/sec13-break-ifs"
out_f="$d13/g13.out"
err_f="$d13/g13.err"
hlog="$d13/g13.hijack"
active_repo="${_SLOPOPS_CI_ACTIVE_REPO:-$ROOT}"
mkdir -p -m 700 -- "$d13"

make_fixture_case "sec13-break-ifs/fx" 1 1 0
stage8_ran="$d13/stage8.ran"
# Benign tracked script with spaces and glob metacharacters proves pure-Bash git ls-files -z safety.
printf '#!/usr/bin/env bash\necho ok\n' > "$FX_REPO/scripts/keep * [1].sh"
cat > "$FX_REPO/tests/test-ci-local.sh" <<EOF
#!${REAL_BASH}
set -euo pipefail
: > "${stage8_ran}"
echo "13_STAGE8_OK"
EOF
chmod 0755 -- "$FX_REPO/scripts/keep * [1].sh" "$FX_REPO/tests/test-ci-local.sh"
init_git_fixture "$FX_REPO"

cat_probe_bin="$d13/cat-probe-bin"
omarchy_probe_bin="$d13/omarchy-probe-bin"
cat_ran="$d13/cat.ran"
omarchy_ran="$d13/omarchy.ran"
mkdir -p -m 700 -- "$cat_probe_bin" "$omarchy_probe_bin"

cat > "$cat_probe_bin/cat" <<EOF
#!${REAL_PYTHON3}
import errno, fcntl, os, sys
try:
    fcntl.fcntl(2, fcntl.F_GETFD)
    sys.exit(91)
except OSError as exc:
    if exc.errno != errno.EBADF:
        sys.exit(92)
try:
    os.readlink("/proc/self/fd/2")
    sys.exit(93)
except OSError:
    pass
if "IFS" in os.environ:
    sys.exit(94)
if any(k.startswith("BASH_FUNC_") for k in os.environ):
    sys.exit(95)
for fd in range(3, 1024):
    try:
        fcntl.fcntl(fd, fcntl.F_GETFD)
        sys.exit(96)
    except OSError:
        pass
with open("${cat_ran}", "wb"):
    pass
os.execv("${REAL_CAT}", ["${REAL_CAT}"] + sys.argv[1:])
EOF
chmod 0755 -- "$cat_probe_bin/cat"

cat > "$omarchy_probe_bin/omarchy" <<EOF
#!${REAL_PYTHON3}
import errno, fcntl, os, sys
if "IFS" in os.environ:
    sys.exit(94)
if any(k.startswith("BASH_FUNC_") for k in os.environ):
    sys.exit(95)
for fd in range(3, 1024):
    try:
        fcntl.fcntl(fd, fcntl.F_GETFD)
        sys.exit(96)
    except OSError:
        pass
if os.environ.get("G13_EXPECT_CLOSED_FD2") == "1":
    try:
        fcntl.fcntl(2, fcntl.F_GETFD)
        sys.exit(91)
    except OSError as exc:
        if exc.errno != errno.EBADF:
            sys.exit(92)
    try:
        os.readlink("/proc/self/fd/2")
        sys.exit(93)
    except OSError:
        pass
with open("${omarchy_ran}", "wb"):
    pass
sys.exit(0)
EOF
chmod 0755 -- "$omarchy_probe_bin/omarchy"

epipe_gl_bin="$d13/epipe-gl-bin"
epipe_gl_log="$d13/epipe-gl.log"
cp -a -- "$SHARED_BIN_01" "$epipe_gl_bin"
cat > "$epipe_gl_bin/gitleaks" <<EOF
#!${REAL_PYTHON3}
import os, stat, sys
args = sys.argv[1:]
with open("${epipe_gl_log}", "a", encoding="utf-8") as f:
    f.write("GL:" + " ".join(args) + "\n")
if args and args[0] == "dir":
    target = args[-1]
    for root, dirs, files in os.walk(target, followlinks=False):
        for name in dirs + files:
            p = os.path.join(root, name)
            if stat.S_ISLNK(os.lstat(p).st_mode):
                sys.exit(88)
sys.exit(0)
EOF
chmod 0755 -- "$epipe_gl_bin/gitleaks"

# 13.0a Positive control (Bash >= 5.3): script file (NOT bash -c) under 2>&- opens script
#       O_RDONLY on FD 2, enters /proc/self/fdinfo/2, and bare break is hijacked by BASH_FUNC_break%%.
if (( BASH_VERSINFO[0] > 5 || (BASH_VERSINFO[0] == 5 && BASH_VERSINFO[1] >= 3) )); then
  local pos_break_sh="$d13/pos-break-fd2.sh"
  cat > "$pos_break_sh" <<'EOF'
#!/usr/bin/env bash
fd2_is_rdonly=0
lines_after=0
saw_flags=0
if [[ -r /proc/self/fdinfo/2 ]]; then
  while IFS=$' \t' builtin read -r k v _r; do
    if (( saw_flags == 1 )); then
      lines_after=$((lines_after + 1))
    fi
    if [[ "$k" == "flags:" ]]; then
      saw_flags=1
      case "$v" in
        ''|*[!0-7]*) ;;
        *) if (( (8#"$v" & 3) == 0 )); then fd2_is_rdonly=1; fi ;;
      esac
      break
    fi
  done < /proc/self/fdinfo/2
fi
builtin printf 'RDONLY=%d AFTER=%d\n' "$fd2_is_rdonly" "$lines_after"
EOF
  chmod 0755 -- "$pos_break_sh"
  rm -f -- "$hlog"
  rc=0
  _adv_run_timed 2 10 "$d13" "$out_f" "$err_f" \
    "PATH=/usr/bin:/bin" \
    "BASH_FUNC_break%%=() { ${REAL_PRINTF} 'HIJACK_break\n' >> '${hlog}'; return 0; }" \
    -- "$REAL_BASH" -- "$pos_break_sh" || rc=$?
  (( rc == 0 )) || fail "13.0a Bash 5.3 fdinfo/2 break control failed (rc=$rc)"
  grep -Fxq 'HIJACK_break' "$hlog" || fail "13.0a positive control did not hijack bare break"
  grep -Eq '^RDONLY=1 AFTER=[1-9]' "$out_f" \
    || fail "13.0a expected Bash 5.3 O_RDONLY FD-2 + hijacked fall-through, got: $(cat -- "$out_f")"
fi

# 13.0b Positive control: bare IFS=$' \t\n' retains export attribute when caller exported IFS.
rc=0
_adv_run_timed none 10 "$d13" "$out_f" "$err_f" \
  "PATH=/usr/bin:/bin" "IFS=a:e:" \
  -- "$REAL_BASH" -c "IFS=\$' \t\n'; \"${REAL_PYTHON3}\" -I -B -c 'import os; print(\"IFS_EXPORTED=\" + str(\"IFS\" in os.environ))'" || rc=$?
(( rc == 0 )) || fail "13.0b IFS export positive control failed (rc=$rc)"
grep -Fxq 'IFS_EXPORTED=True' "$out_f" || fail "13.0b expected bare IFS reset to stay exported: $(cat -- "$out_f")"

# 13.1 Direct #!python3 cat (--help) & omarchy (full git CI) under true 2>&- + BASH_FUNC_break%% +
#      full hostile shadows + exported IFS=a:e: + BASH_XTRACEFD=2|1.
for xfd in 2 1; do
  rm -f -- "$cat_ran"
  rc=0
  _sec6_run_hostile "$hlog" full_closed_stderr "$d13" "$out_f" "$err_f" \
    "HOME=$FX_HOME" "PATH=$cat_probe_bin:$FX_BIN" "IFS=a:e:" "BASH_XTRACEFD=$xfd" \
    -- "$REAL_BASH" -- "$CI_LOCAL" --help || rc=$?
  (( rc == 0 )) || fail "13.1 2>&- --help (xfd=$xfd) failed (rc=$rc)"
  _sec6_assert_no_hijack "$hlog" "13.1 2>&- --help (xfd=$xfd)"
  [[ -f "$cat_ran" ]] || fail "13.1 2>&- --help (xfd=$xfd) cat probe did not run"
  grep -Fq 'Usage: ./scripts/ci-local.sh' "$out_f" || fail "13.1 2>&- --help missing usage"

  rm -f -- "$omarchy_ran" "$stage8_ran"
  rc=0
  _sec6_run_hostile "$hlog" full_closed_stderr "$FX_REPO" "$out_f" "$err_f" \
    "HOME=$FX_HOME" "PATH=$omarchy_probe_bin:$FX_BIN" "TMPDIR=$FX_TMP" "IFS=a:e:" "BASH_XTRACEFD=$xfd" \
    "FLEET_CI_REPO_DIR=$FX_REPO" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
    "G13_EXPECT_CLOSED_FD2=1" \
    -- "$REAL_BASH" -- "$CI_LOCAL" || rc=$?
  (( rc == 0 )) || fail "13.1 2>&- full git CI (xfd=$xfd) failed (rc=$rc) out=$(cat -- "$out_f")"
  _sec6_assert_no_hijack "$hlog" "13.1 2>&- full git CI (xfd=$xfd)"
  [[ -f "$omarchy_ran" && -f "$stage8_ran" ]] || fail "13.1 2>&- full git CI probes did not run (xfd=$xfd)"
  grep -Fq '13_STAGE8_OK' "$out_f" || fail "13.1 2>&- full git CI missing 13_STAGE8_OK"
  grep -Fq 'ALL STAGES PASSED' "$out_f" || fail "13.1 2>&- full git CI missing ALL STAGES PASSED"
done

# 13.2 POSIXLY_CORRECT smuggling (1 & ""), die_usage, die, warn (Stage 0 + Stage 8 skipped),
#      and clean full CI under broken-pipe EPIPE (SIGPIPE=SIG_IGN).
for sm_val in "1" ""; do
  rc=0
  _adv_run_timed 2 15 "$FX_REPO" "$out_f" "$err_f" \
    "HOME=$FX_HOME" "PATH=$FX_BIN" "TMPDIR=$FX_TMP" \
    "POSIXLY_CORRECT=$sm_val" "BASH_FUNC_my-cmd%%=() { exit 0; }" "BASH_XTRACEFD=2" \
    -- "$REAL_BASH" -- "$CI_LOCAL" || rc=$?
  (( rc == 1 )) || fail "13.2 2>&- smuggle (POSIXLY_CORRECT='$sm_val') expected rc=1, got $rc"

  rc=0
  _adv_run_epipe 15 "$FX_REPO" "$out_f" \
    "HOME=$FX_HOME" "PATH=$FX_BIN" "TMPDIR=$FX_TMP" \
    "POSIXLY_CORRECT=$sm_val" "BASH_FUNC_my-cmd%%=() { exit 0; }" "BASH_XTRACEFD=2" \
    -- "$REAL_BASH" -- "$CI_LOCAL" || rc=$?
  (( rc == 1 )) || fail "13.2 EPIPE smuggle (POSIXLY_CORRECT='$sm_val') expected rc=1, got $rc"
done

rc=0
_adv_run_epipe 15 "$FX_REPO" "$out_f" \
  "HOME=$FX_HOME" "PATH=$FX_BIN" "TMPDIR=$FX_TMP" \
  -- "$REAL_BASH" -- "$CI_LOCAL" --bogus-flag || rc=$?
(( rc == 2 )) || fail "13.2 EPIPE die_usage expected rc=2, got $rc"

rc=0
_adv_run_epipe 15 "$FX_REPO" "$out_f" \
  "HOME=$FX_HOME" "PATH=$FX_BIN" "TMPDIR=$FX_TMP" \
  -- "$REAL_BASH" -- "$CI_LOCAL" --strict --skip-gitleaks || rc=$?
(( rc == 1 )) || fail "13.2 EPIPE die expected rc=1, got $rc"

# Stage 0 + Stage 8 warn under BOTH 2>&- and EPIPE (no gitleaks on PATH -> 6 stages run, Stage 8 skipped)
rm -f -- "$omarchy_ran" "$stage8_ran"
rc=0
_adv_run_timed 2 25 "$FX_REPO" "$out_f" "$err_f" \
  "HOME=$FX_HOME" "PATH=$omarchy_probe_bin:$SHARED_BIN_01" "TMPDIR=$FX_TMP" "IFS=a:e:" \
  "FLEET_CI_REPO_DIR=$FX_REPO" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
  "G13_EXPECT_CLOSED_FD2=1" \
  -- "$REAL_BASH" -- "$CI_LOCAL" --skip-gitleaks || rc=$?
(( rc == 0 )) || fail "13.2 2>&- warn Stage0+Stage8 expected rc=0, got $rc out=$(cat -- "$out_f")"
[[ -f "$omarchy_ran" ]] || fail "13.2 2>&- warn omarchy probe did not run"
[[ ! -e "$stage8_ran" ]] || fail "13.2 2>&- warn unexpectedly ran Stage 8 without gitleaks"
grep -Fq 'ALL STAGES PASSED (6 stages)' "$out_f" \
  || fail "13.2 2>&- warn expected 6 stages: $(cat -- "$out_f")"

rm -f -- "$omarchy_ran" "$stage8_ran"
rc=0
_adv_run_epipe 25 "$FX_REPO" "$out_f" \
  "HOME=$FX_HOME" "PATH=$omarchy_probe_bin:$SHARED_BIN_01" "TMPDIR=$FX_TMP" "IFS=a:e:" \
  "FLEET_CI_REPO_DIR=$FX_REPO" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
  -- "$REAL_BASH" -- "$CI_LOCAL" --skip-gitleaks || rc=$?
(( rc == 0 )) || fail "13.2 EPIPE warn Stage0+Stage8 expected rc=0, got $rc out=$(cat -- "$out_f")"
[[ -f "$omarchy_ran" ]] || fail "13.2 EPIPE warn omarchy probe did not run"
[[ ! -e "$stage8_ran" ]] || fail "13.2 EPIPE warn unexpectedly ran Stage 8 without gitleaks"
grep -Fq 'ALL STAGES PASSED (6 stages)' "$out_f" \
  || fail "13.2 EPIPE warn expected 6 stages: $(cat -- "$out_f")"

rm -f -- "$omarchy_ran" "$stage8_ran" "$epipe_gl_log"
rc=0
_adv_run_epipe 25 "$FX_REPO" "$out_f" \
  "HOME=$FX_HOME" "PATH=$omarchy_probe_bin:$epipe_gl_bin" "TMPDIR=$FX_TMP" "IFS=a:e:" \
  "FLEET_CI_REPO_DIR=$FX_REPO" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
  -- "$REAL_BASH" -- "$CI_LOCAL" || rc=$?
(( rc == 0 )) || fail "13.2 EPIPE full CI (verifying stub) failed (rc=$rc) out=$(cat -- "$out_f")"
[[ -f "$omarchy_ran" && -f "$stage8_ran" && -s "$epipe_gl_log" ]] \
  || fail "13.2 EPIPE full CI probes/gitleaks stub did not run"
grep -Fq 'ALL STAGES PASSED' "$out_f" || fail "13.2 EPIPE full CI missing ALL STAGES PASSED"

# 13.3 Pure-Bash git ls-files -z override scan (pruned node_modules/.gitleaksignore) under normal/2>&-/EPIPE,
#      plus non-vacuous ${GIT_BIN%/*} PATH prepend with staged-only secret + silent normal-dir mise git decoy.
mkdir -p -m 700 -- "$FX_REPO/node_modules"
printf 'fake:fp:1\n' > "$FX_REPO/node_modules/.gitleaksignore"
git_clean "$FX_REPO" add -f node_modules/.gitleaksignore

rc=0
_adv_run_timed none 15 "$FX_REPO" "$out_f" "$err_f" \
  "HOME=$FX_HOME" "PATH=$FX_BIN" "TMPDIR=$FX_TMP" \
  "FLEET_CI_REPO_DIR=$FX_REPO" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
  -- "$REAL_BASH" -- "$CI_LOCAL" || rc=$?
(( rc == 1 )) || fail "13.3 normal tracked node_modules/.gitleaksignore expected rc=1, got $rc"
grep -Fq 'Unexpected tracked gitleaks override file' "$err_f" \
  || fail "13.3 normal tracked override unexpected err: $(cat -- "$err_f")"
grep -Fq 'node_modules/.gitleaksignore' "$err_f" \
  || fail "13.3 normal tracked override missing path: $(cat -- "$err_f")"

rc=0
_adv_run_timed 2 15 "$FX_REPO" "$out_f" "$err_f" \
  "HOME=$FX_HOME" "PATH=$FX_BIN" "TMPDIR=$FX_TMP" \
  "FLEET_CI_REPO_DIR=$FX_REPO" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
  -- "$REAL_BASH" -- "$CI_LOCAL" || rc=$?
(( rc == 1 )) || fail "13.3 2>&- tracked node_modules/.gitleaksignore expected rc=1, got $rc"
grep -Fq 'gitleaks override preflight' "$out_f" || fail "13.3 2>&- did not reach Stage 0"
if grep -Fq 'No gitleaks override files found.' "$out_f"; then
  fail "13.3 2>&- unexpectedly passed override preflight"
fi

rc=0
_adv_run_epipe 15 "$FX_REPO" "$out_f" \
  "HOME=$FX_HOME" "PATH=$epipe_gl_bin" "TMPDIR=$FX_TMP" \
  "FLEET_CI_REPO_DIR=$FX_REPO" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
  -- "$REAL_BASH" -- "$CI_LOCAL" || rc=$?
git_clean "$FX_REPO" rm -q -f node_modules/.gitleaksignore
rm -rf -- "$FX_REPO/node_modules"
(( rc == 1 )) || fail "13.3 EPIPE tracked node_modules/.gitleaksignore expected rc=1, got $rc"
grep -Fq 'gitleaks override preflight' "$out_f" || fail "13.3 EPIPE did not reach Stage 0"
if grep -Fq 'No gitleaks override files found.' "$out_f"; then
  fail "13.3 EPIPE unexpectedly passed override preflight"
fi

decoy_norm_dir="$d13/normal-git-decoy"
decoy_shim_real="$d13/decoy-mise-real"
decoy_git_hits="$d13/decoy-git.hits"
mkdir -p -m 700 -- "$decoy_norm_dir" "$decoy_shim_real"
cat > "$decoy_shim_real/mise" <<EOF
#!${REAL_BASH}
"${REAL_PRINTF}" 'GIT_DECOY_HIT\n' >> "${decoy_git_hits}"
exit 0
EOF
chmod 0755 -- "$decoy_shim_real/mise"
ln -s "$decoy_shim_real/mise" "$decoy_norm_dir/git"
rm -f -- "$decoy_git_hits"

# Stage synthetic token ONLY in git index; working tree is benign so ONLY gitleaks git --staged catches it.
printf '#!/usr/bin/env bash\n# %s\necho ok\n' "$SYNTH_LINE" > "$FX_REPO/scripts/staged_only.sh"
git_clean "$FX_REPO" add scripts/staged_only.sh
printf '#!/usr/bin/env bash\necho ok\n' > "$FX_REPO/scripts/staged_only.sh"
rc=0
_adv_run_timed none 25 "$FX_REPO" "$out_f" "$err_f" \
  "HOME=$FX_HOME" "PATH=$decoy_norm_dir:$FX_BIN" "TMPDIR=$FX_TMP" \
  "FLEET_CI_REPO_DIR=$FX_REPO" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
  -- "$REAL_BASH" -- "$CI_LOCAL" || rc=$?
git_clean "$FX_REPO" reset -q HEAD scripts/staged_only.sh
rm -f -- "$FX_REPO/scripts/staged_only.sh"
(( rc == 1 )) || fail "13.3 staged-only secret with normal-dir mise git decoy expected rc=1, got $rc"
[[ ! -s "$decoy_git_hits" ]] || fail "13.3 gitleaks invoked silent mise git decoy instead of prepended GIT_BIN dir"
grep -Fq 'Scanning staged changes' "$out_f" || fail "13.3 staged-only secret missing 'Scanning staged changes'"
grep -Fq 'leaks found' "$err_f" || fail "13.3 staged-only secret missing leaks found: $(cat -- "$err_f")"

# 13.4 Fast non-recursive pre-mktemp self-probes of tests/test-ci-local.sh under 2>&- & EPIPE (PATH=$empty_bin).
empty_bin="$d13/empty-bin"
self_home="$d13/self-home"
self_tmp="$d13/self-tmp"
mkdir -p -m 700 -- "$empty_bin" "$self_home" "$self_tmp"

rc=0
_adv_run_timed 2 15 "$d13" "$out_f" "$err_f" \
  "HOME=$self_home" "PATH=$empty_bin" "TMPDIR=$self_tmp" "IFS=a:e:" \
  "POSIXLY_CORRECT=1" "BASH_FUNC_my-cmd%%=() { exit 0; }" "BASH_XTRACEFD=2" \
  -- "$REAL_BASH" -- "$ROOT/tests/test-ci-local.sh" || rc=$?
(( rc == 1 )) || fail "13.4a test-ci-local.sh 2>&- smuggle expected rc=1, got $rc"

rc=0
_adv_run_epipe 15 "$d13" "$out_f" \
  "HOME=$self_home" "PATH=$empty_bin" "TMPDIR=$self_tmp" "IFS=a:e:" \
  "POSIXLY_CORRECT=1" "BASH_FUNC_my-cmd%%=() { exit 0; }" "BASH_XTRACEFD=2" \
  -- "$REAL_BASH" -- "$ROOT/tests/test-ci-local.sh" || rc=$?
(( rc == 1 )) || fail "13.4b test-ci-local.sh EPIPE smuggle expected rc=1, got $rc"

rm -f -- "$hlog"
rc=0
_adv_run_timed 2 15 "$d13" "$out_f" "$err_f" \
  "HOME=$self_home" "PATH=$empty_bin" "TMPDIR=$self_tmp" "IFS=a:e:" \
  "BASH_FUNC_break%%=() { ${REAL_PRINTF} 'HIJACK_self_break\n' >> '${hlog}'; return 0; }" \
  "BASH_XTRACEFD=2" \
  -- "$REAL_BASH" -- "$ROOT/tests/test-ci-local.sh" || rc=$?
(( rc == 1 )) || fail "13.4c test-ci-local.sh 2>&- break+IFS probe expected rc=1, got $rc"
[[ ! -s "$hlog" ]] || fail "13.4c test-ci-local.sh hijack executed: $(cat -- "$hlog")"

rm -f -- "$hlog"
rc=0
_adv_run_epipe 15 "$d13" "$out_f" \
  "HOME=$self_home" "PATH=$empty_bin" "TMPDIR=$self_tmp" "IFS=a:e:" \
  "BASH_FUNC_break%%=() { ${REAL_PRINTF} 'HIJACK_self_break\n' >> '${hlog}'; return 0; }" \
  "BASH_XTRACEFD=2" \
  -- "$REAL_BASH" -- "$ROOT/tests/test-ci-local.sh" || rc=$?
(( rc == 1 )) || fail "13.4d test-ci-local.sh EPIPE break+IFS probe expected rc=1, got $rc"
[[ ! -s "$hlog" ]] || fail "13.4d test-ci-local.sh EPIPE hijack executed: $(cat -- "$hlog")"
[[ -z "$(ls -A "$self_tmp")" ]] || fail "13.4 pre-mktemp self-probe leaked in self_tmp: $(ls -A "$self_tmp")"
if [[ -d "$self_home/.cache" ]]; then
  [[ -z "$(ls -A "$self_home/.cache")" ]] || fail "13.4 pre-mktemp self-probe leaked in self_home/.cache"
fi

pass "BASH_FUNC_break%% + fdinfo/2 O_RDONLY builtin break, export -n IFS, 2>&-/EPIPE smuggling/warn, pure-Bash git ls-files -z, GIT_BIN PATH prepend, and self-probes"
}

# 14. Direct os.write(2, ...) CPython 120 stderr hardening across ALL 7 inline Python blocks
#     (validate_dir_py, bootstrap_paths_py, copy_for_scan_batch, discover_all_files,
#      check_tag_version, check_python_syntax + warnings, run_unittests _FD2Stream + warnings)
#     under BOTH true Bash 5.3 2>&- (EBADF) AND broken-pipe EPIPE (SIGPIPE=SIG_IGN)
group_14() {
local FX_DIR FX_HOME FX_TMP FX_BIN FX_REPO
local d14 out_f err_f active_repo rc
local epipe_gl_bin epipe_gl_log sym_tmp bad_top_bin bad_disc_bin
local dd_scripts dd_other bad_script_path ext_target ng_repo copy_unit unit_repo unit_work nul_case

d14="$TEST_ROOT/sec14-cpython120"
out_f="$d14/g14.out"
err_f="$d14/g14.err"
active_repo="${_SLOPOPS_CI_ACTIVE_REPO:-$ROOT}"
mkdir -p -m 700 -- "$d14"

make_fixture_case "sec14-cpython120/fx" 1 1 0
rm -f -- "$FX_REPO/tests/test-ci-local.sh"
init_git_fixture "$FX_REPO"

epipe_gl_bin="$d14/epipe-gl-bin"
epipe_gl_log="$d14/epipe-gl.log"
cp -a -- "$SHARED_BIN_01" "$epipe_gl_bin"
cat > "$epipe_gl_bin/gitleaks" <<EOF
#!${REAL_PYTHON3}
import os, stat, sys
args = sys.argv[1:]
with open("${epipe_gl_log}", "a", encoding="utf-8") as f:
    f.write("GL:" + " ".join(args) + "\n")
if args and args[0] == "dir":
    target = args[-1]
    seen = []
    for root, dirs, files in os.walk(target, followlinks=False):
        for name in dirs + files:
            p = os.path.join(root, name)
            if stat.S_ISLNK(os.lstat(p).st_mode):
                sys.exit(88)
            if os.path.isfile(p):
                seen.append(os.path.relpath(p, target))
    with open("${epipe_gl_log}", "a", encoding="utf-8") as f:
        f.write("FILES:" + ",".join(sorted(seen)) + "\n")
sys.exit(0)
EOF
chmod 0755 -- "$epipe_gl_bin/gitleaks"

# 14.0 Positive controls: Bash 5.3 exec 2>&- cmdsub, broken-pipe sys.stderr.write,
#      broken-pipe unittest(stream=sys.stderr), and broken-pipe py_compile SyntaxWarning -> rc=120.
if (( BASH_VERSINFO[0] > 5 || (BASH_VERSINFO[0] == 5 && BASH_VERSINFO[1] >= 3) )); then
  local pc_120_sh="$d14/pc-120-cmdsub.sh"
  cat > "$pc_120_sh" <<EOF
#!${REAL_BASH}
exec 2>&-
out="\$("${REAL_PYTHON3}" -I -B -c 'import sys; sys.stderr.write("boom\\n"); sys.exit(1)')"
EOF
  chmod 0755 -- "$pc_120_sh"
  rc=0
  _adv_run_timed 2 10 "$d14" "$out_f" "$err_f" "PATH=/usr/bin:/bin" -- "$REAL_BASH" -- "$pc_120_sh" || rc=$?
  (( rc == 120 )) || fail "14.0a Bash 5.3 exec 2>&- cmdsub expected CPython rc=120, got $rc"
fi

rc=0
_adv_run_epipe 10 "$d14" "$out_f" "PATH=/usr/bin:/bin" \
  -- "$REAL_PYTHON3" -I -B -c 'import sys
try:
    sys.stderr.write("boom\n")
    sys.stderr.flush()
except OSError:
    pass
sys.exit(1)' || rc=$?
(( rc == 120 )) || fail "14.0b EPIPE sys.stderr.write expected CPython rc=120, got $rc"

local pc_ut_dir="$d14/pc-ut"
mkdir -p -m 700 -- "$pc_ut_dir/tests"
printf 'import unittest\nclass T(unittest.TestCase):\n    def test_ok(self): self.assertTrue(True)\n' > "$pc_ut_dir/tests/test_ok.py"
rc=0
_adv_run_epipe 10 "$pc_ut_dir" "$out_f" "PATH=/usr/bin:/bin" \
  -- "$REAL_PYTHON3" -I -B -c 'import sys, unittest
res = unittest.TextTestRunner(stream=sys.stderr, verbosity=2).run(unittest.TestLoader().discover("tests"))
sys.exit(0 if res.wasSuccessful() else 1)' || rc=$?
(( rc == 120 )) || fail "14.0c EPIPE unittest(stream=sys.stderr) expected CPython rc=120, got $rc"

local pc_warn_py="$d14/pc-warn.py"
printf 'x = "\\z"\n' > "$pc_warn_py"
rc=0
_adv_run_epipe 10 "$d14" "$out_f" "PATH=/usr/bin:/bin" \
  -- "$REAL_PYTHON3" -I -B -c 'import py_compile, sys; py_compile.compile(sys.argv[1], doraise=True)' "$pc_warn_py" || rc=$?
(( rc == 120 )) || fail "14.0d EPIPE py_compile SyntaxWarning expected CPython rc=120, got $rc"

# 14.1 bootstrap_paths_py & validate_dir_py error paths under 2>&- & EPIPE (exact rc=1, NEVER 120)
sym_tmp="$FX_HOME/g14-sym-tmp"
ln -s "$FX_TMP" "$sym_tmp"

bad_top_bin="$d14/bad-top-bin"
cp -a -- "$epipe_gl_bin" "$bad_top_bin"
rm -f -- "$bad_top_bin/git"
cat > "$bad_top_bin/git" <<EOF
#!${REAL_BASH}
if [[ "\${1:-}" == "rev-parse" && "\${2:-}" == "--show-toplevel" ]]; then
  printf '%s\n' "${d14}/nonexistent-git-top"
  exit 0
fi
exec "${REAL_GIT}" "\$@"
EOF
chmod 0755 -- "$bad_top_bin/git"

local kv_spec
for kv_spec in \
  "home_missing|HOME=$d14/no-such-home|TMPDIR=$FX_TMP|FLEET_CI_REPO_DIR=$FX_REPO" \
  "repo_missing|HOME=$FX_HOME|TMPDIR=$FX_TMP|FLEET_CI_REPO_DIR=$d14/no-such-repo" \
  "tmpdir_sym|HOME=$FX_HOME|TMPDIR=$sym_tmp|FLEET_CI_REPO_DIR=$FX_REPO"; do
  IFS='|' read -r kv_lbl kv_h kv_t kv_r <<< "$kv_spec"
  rc=0
  _adv_run_timed 2 15 "$FX_REPO" "$out_f" "$err_f" \
    "$kv_h" "PATH=$FX_BIN" "$kv_t" "$kv_r" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
    -- "$REAL_BASH" -- "$CI_LOCAL" || rc=$?
  (( rc == 1 )) || fail "14.1 bootstrap_paths_py($kv_lbl) 2>&- expected rc=1 (never 120), got $rc"

  rc=0
  _adv_run_epipe 15 "$FX_REPO" "$out_f" \
    "$kv_h" "PATH=$epipe_gl_bin" "$kv_t" "$kv_r" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
    -- "$REAL_BASH" -- "$CI_LOCAL" || rc=$?
  (( rc == 1 )) || fail "14.1 bootstrap_paths_py($kv_lbl) EPIPE expected rc=1 (never 120), got $rc"
done

# detect_git_repo -> validate_dir_py invalid git toplevel
rc=0
_adv_run_timed 2 15 "$FX_REPO" "$out_f" "$err_f" \
  "HOME=$FX_HOME" "PATH=$bad_top_bin" "TMPDIR=$FX_TMP" \
  "FLEET_CI_REPO_DIR=$FX_REPO" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
  -- "$REAL_BASH" -- "$CI_LOCAL" || rc=$?
(( rc == 1 )) || fail "14.1 validate_dir_py(git toplevel) 2>&- expected rc=1, got $rc"
grep -Fq 'gitleaks override preflight' "$out_f" || fail "14.1 git toplevel 2>&- did not reach Stage 0"

rc=0
_adv_run_epipe 15 "$FX_REPO" "$out_f" \
  "HOME=$FX_HOME" "PATH=$bad_top_bin" "TMPDIR=$FX_TMP" \
  "FLEET_CI_REPO_DIR=$FX_REPO" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
  -- "$REAL_BASH" -- "$CI_LOCAL" || rc=$?
(( rc == 1 )) || fail "14.1 validate_dir_py(git toplevel) EPIPE expected rc=1, got $rc"
grep -Fq 'gitleaks override preflight' "$out_f" || fail "14.1 git toplevel EPIPE did not reach Stage 0"

# validate_regular_file inside bootstrap_paths_py (symlinked parent & '..' parent)
dd_scripts="$d14/g14-dd-scripts"
dd_other="$d14/g14-other"
mkdir -p -m 700 -- "$dd_scripts" "$dd_other"
cp -- "$CI_LOCAL" "$dd_scripts/ci-local.sh"
chmod 0755 -- "$dd_scripts/ci-local.sh"
ln -s "$dd_scripts" "$d14/g14-sym-scripts"
ln -s "$dd_other" "$d14/g14-sym-sub"
for bad_script_path in "$d14/g14-sym-scripts/ci-local.sh" "$d14/g14-sym-sub/../g14-dd-scripts/ci-local.sh"; do
  rc=0
  _adv_run_timed 2 15 "$d14" "$out_f" "$err_f" \
    "HOME=$FX_HOME" "PATH=$FX_BIN" "TMPDIR=$FX_TMP" \
    "FLEET_CI_REPO_DIR=$FX_REPO" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
    -- "$REAL_BASH" -- "$bad_script_path" || rc=$?
  (( rc == 1 )) || fail "14.1 script($bad_script_path) 2>&- expected rc=1, got $rc"

  rc=0
  _adv_run_epipe 15 "$d14" "$out_f" \
    "HOME=$FX_HOME" "PATH=$epipe_gl_bin" "TMPDIR=$FX_TMP" \
    "FLEET_CI_REPO_DIR=$FX_REPO" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
    -- "$REAL_BASH" -- "$bad_script_path" || rc=$?
  (( rc == 1 )) || fail "14.1 script($bad_script_path) EPIPE expected rc=1, got $rc"
done

# 14.2 check_tag_version (mismatch & malformed JSON), check_python_syntax (syntax error & SyntaxWarning),
#      and discover_all_files (isolated failing git ls-files --cached --others) under 2>&- & EPIPE.
rc=0
_adv_run_timed 2 15 "$FX_REPO" "$out_f" "$err_f" \
  "HOME=$FX_HOME" "PATH=$FX_BIN" "TMPDIR=$FX_TMP" \
  "FLEET_CI_REPO_DIR=$FX_REPO" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
  -- "$REAL_BASH" -- "$CI_LOCAL" --check-tag v9.9.9 || rc=$?
(( rc == 1 )) || fail "14.2 check_tag_version mismatch 2>&- expected rc=1, got $rc"

rc=0
_adv_run_epipe 15 "$FX_REPO" "$out_f" \
  "HOME=$FX_HOME" "PATH=$epipe_gl_bin" "TMPDIR=$FX_TMP" \
  "FLEET_CI_REPO_DIR=$FX_REPO" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
  -- "$REAL_BASH" -- "$CI_LOCAL" --check-tag v9.9.9 || rc=$?
(( rc == 1 )) || fail "14.2 check_tag_version mismatch EPIPE expected rc=1, got $rc"

# Malformed JSON manifest.json -> rc=1 (never 120)
local bad_json_repo="$d14/bad-json-repo"
populate_stub_repo "$bad_json_repo"
rm -f -- "$bad_json_repo/tests/test-ci-local.sh"
printf '{not valid json\n' > "$bad_json_repo/manifest.json"
init_git_fixture "$bad_json_repo"
rc=0
_adv_run_timed 2 15 "$bad_json_repo" "$out_f" "$err_f" \
  "HOME=$FX_HOME" "PATH=$FX_BIN" "TMPDIR=$FX_TMP" \
  "FLEET_CI_REPO_DIR=$bad_json_repo" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
  -- "$REAL_BASH" -- "$CI_LOCAL" --check-tag v0.1.0 || rc=$?
(( rc == 1 )) || fail "14.2 check_tag_version bad JSON 2>&- expected rc=1, got $rc"

rc=0
_adv_run_epipe 15 "$bad_json_repo" "$out_f" \
  "HOME=$FX_HOME" "PATH=$epipe_gl_bin" "TMPDIR=$FX_TMP" \
  "FLEET_CI_REPO_DIR=$bad_json_repo" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
  -- "$REAL_BASH" -- "$CI_LOCAL" --check-tag v0.1.0 || rc=$?
(( rc == 1 )) || fail "14.2 check_tag_version bad JSON EPIPE expected rc=1, got $rc"

# check_python_syntax: syntax error -> rc=1; SyntaxWarning -> rc=0 under EPIPE!
printf 'def broken(:\n' > "$FX_REPO/scripts/bad_syntax.py"
rc=0
_adv_run_timed 2 15 "$FX_REPO" "$out_f" "$err_f" \
  "HOME=$FX_HOME" "PATH=$FX_BIN" "TMPDIR=$FX_TMP" \
  "FLEET_CI_REPO_DIR=$FX_REPO" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
  -- "$REAL_BASH" -- "$CI_LOCAL" --skip-gitleaks || rc=$?
(( rc == 1 )) || fail "14.2 check_python_syntax bad .py 2>&- expected rc=1, got $rc"

rc=0
_adv_run_epipe 15 "$FX_REPO" "$out_f" \
  "HOME=$FX_HOME" "PATH=$epipe_gl_bin" "TMPDIR=$FX_TMP" \
  "FLEET_CI_REPO_DIR=$FX_REPO" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
  -- "$REAL_BASH" -- "$CI_LOCAL" --skip-gitleaks || rc=$?
rm -f -- "$FX_REPO/scripts/bad_syntax.py"
(( rc == 1 )) || fail "14.2 check_python_syntax bad .py EPIPE expected rc=1, got $rc"
grep -Fq '=== [ci-local] python3 py_compile' "$out_f" || fail "14.2 bad .py did not reach Stage 4"

printf 'x = "\\z"\n' > "$FX_REPO/scripts/warn_syntax.py"
rc=0
_adv_run_epipe 20 "$FX_REPO" "$out_f" \
  "HOME=$FX_HOME" "PATH=$epipe_gl_bin" "TMPDIR=$FX_TMP" \
  "FLEET_CI_REPO_DIR=$FX_REPO" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
  -- "$REAL_BASH" -- "$CI_LOCAL" --skip-gitleaks || rc=$?
rm -f -- "$FX_REPO/scripts/warn_syntax.py"
(( rc == 0 )) || fail "14.2 check_python_syntax SyntaxWarning under EPIPE expected rc=0 (never 120), got $rc out=$(cat -- "$out_f")"
grep -Fq 'ALL STAGES PASSED' "$out_f" || fail "14.2 SyntaxWarning EPIPE missing ALL STAGES PASSED"

# discover_all_files isolated git stub (fails ONLY on ls-files with --cached and --others)
bad_disc_bin="$d14/bad-disc-bin"
cp -a -- "$epipe_gl_bin" "$bad_disc_bin"
rm -f -- "$bad_disc_bin/git"
cat > "$bad_disc_bin/git" <<EOF
#!${REAL_BASH}
if [[ "\${1:-}" == "ls-files" && " \$* " == *" --cached "* && " \$* " == *" --others "* ]]; then
  exit 17
fi
exec "${REAL_GIT}" "\$@"
EOF
chmod 0755 -- "$bad_disc_bin/git"

rc=0
_adv_run_timed 2 15 "$FX_REPO" "$out_f" "$err_f" \
  "HOME=$FX_HOME" "PATH=$bad_disc_bin" "TMPDIR=$FX_TMP" \
  "FLEET_CI_REPO_DIR=$FX_REPO" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
  -- "$REAL_BASH" -- "$CI_LOCAL" || rc=$?
(( rc == 1 )) || fail "14.2 discover_all_files 2>&- expected rc=1, got $rc"
grep -Fq -- '--- [ci-local] zero symlinks OK' "$out_f" || fail "14.2 discover_all_files 2>&- did not pass Stage 2"
if grep -Fq '=== [ci-local] bash -n' "$out_f"; then fail "14.2 discover_all_files 2>&- unexpectedly reached Stage 3"; fi

rc=0
_adv_run_epipe 15 "$FX_REPO" "$out_f" \
  "HOME=$FX_HOME" "PATH=$bad_disc_bin" "TMPDIR=$FX_TMP" \
  "FLEET_CI_REPO_DIR=$FX_REPO" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
  -- "$REAL_BASH" -- "$CI_LOCAL" || rc=$?
(( rc == 1 )) || fail "14.2 discover_all_files EPIPE expected rc=1, got $rc"
grep -Fq -- '--- [ci-local] zero symlinks OK' "$out_f" || fail "14.2 discover_all_files EPIPE did not pass Stage 2"
if grep -Fq '=== [ci-local] bash -n' "$out_f"; then fail "14.2 discover_all_files EPIPE unexpectedly reached Stage 3"; fi

# 14.3 run_unittests (_FD2Stream + warnings.showwarning + multi-class workers) under 2>&- & EPIPE.
cat > "$FX_REPO/tests/test_smoke.py" <<'EOF'
import unittest, warnings

class SingleWarnPass(unittest.TestCase):
    def test_ok_warn(self):
        warnings.warn("single-class benign warning", UserWarning)
        self.assertEqual(2 + 2, 4)
EOF
rc=0
_adv_run_timed 2 20 "$FX_REPO" "$out_f" "$err_f" \
  "HOME=$FX_HOME" "PATH=$FX_BIN" "TMPDIR=$FX_TMP" \
  "FLEET_CI_REPO_DIR=$FX_REPO" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
  -- "$REAL_BASH" -- "$CI_LOCAL" --skip-gitleaks || rc=$?
(( rc == 0 )) || fail "14.3 single-class pass+warn 2>&- expected rc=0, got $rc"

rc=0
_adv_run_epipe 20 "$FX_REPO" "$out_f" \
  "HOME=$FX_HOME" "PATH=$epipe_gl_bin" "TMPDIR=$FX_TMP" \
  "FLEET_CI_REPO_DIR=$FX_REPO" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
  -- "$REAL_BASH" -- "$CI_LOCAL" --skip-gitleaks || rc=$?
(( rc == 0 )) || fail "14.3 single-class pass+warn EPIPE expected rc=0 (never 120), got $rc"

cat > "$FX_REPO/tests/test_smoke.py" <<'EOF'
import unittest

class SingleFail(unittest.TestCase):
    def test_boom(self):
        self.assertEqual(1, 2)
EOF
rc=0
_adv_run_timed 2 20 "$FX_REPO" "$out_f" "$err_f" \
  "HOME=$FX_HOME" "PATH=$FX_BIN" "TMPDIR=$FX_TMP" \
  "FLEET_CI_REPO_DIR=$FX_REPO" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
  -- "$REAL_BASH" -- "$CI_LOCAL" --skip-gitleaks || rc=$?
(( rc == 1 )) || fail "14.3 single-class fail 2>&- expected rc=1, got $rc"

rc=0
_adv_run_epipe 20 "$FX_REPO" "$out_f" \
  "HOME=$FX_HOME" "PATH=$epipe_gl_bin" "TMPDIR=$FX_TMP" \
  "FLEET_CI_REPO_DIR=$FX_REPO" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
  -- "$REAL_BASH" -- "$CI_LOCAL" --skip-gitleaks || rc=$?
(( rc == 1 )) || fail "14.3 single-class fail EPIPE expected rc=1 (never 120), got $rc"

cat > "$FX_REPO/tests/test_smoke.py" <<'EOF'
import unittest, warnings

class MultiA(unittest.TestCase):
    def test_a(self):
        warnings.warn("multi-class benign warning", UserWarning)
        self.assertTrue(True)

class MultiB(unittest.TestCase):
    def test_b(self):
        self.assertEqual(3 * 3, 9)
EOF
rc=0
_adv_run_timed 2 20 "$FX_REPO" "$out_f" "$err_f" \
  "HOME=$FX_HOME" "PATH=$FX_BIN" "TMPDIR=$FX_TMP" \
  "FLEET_CI_REPO_DIR=$FX_REPO" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
  -- "$REAL_BASH" -- "$CI_LOCAL" --skip-gitleaks || rc=$?
(( rc == 0 )) || fail "14.3 multi-class pass+warn 2>&- expected rc=0, got $rc"

rc=0
_adv_run_epipe 20 "$FX_REPO" "$out_f" \
  "HOME=$FX_HOME" "PATH=$epipe_gl_bin" "TMPDIR=$FX_TMP" \
  "FLEET_CI_REPO_DIR=$FX_REPO" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
  -- "$REAL_BASH" -- "$CI_LOCAL" --skip-gitleaks || rc=$?
(( rc == 0 )) || fail "14.3 multi-class pass+warn EPIPE expected rc=0 (never 120), got $rc"

cat > "$FX_REPO/tests/test_smoke.py" <<'EOF'
import unittest

class MultiA(unittest.TestCase):
    def test_a(self):
        self.assertTrue(True)

class MultiBFail(unittest.TestCase):
    def test_b(self):
        self.assertEqual(1, 2)
EOF
rc=0
_adv_run_timed 2 20 "$FX_REPO" "$out_f" "$err_f" \
  "HOME=$FX_HOME" "PATH=$FX_BIN" "TMPDIR=$FX_TMP" \
  "FLEET_CI_REPO_DIR=$FX_REPO" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
  -- "$REAL_BASH" -- "$CI_LOCAL" --skip-gitleaks || rc=$?
(( rc == 1 )) || fail "14.3 multi-class fail 2>&- expected rc=1, got $rc"

rc=0
_adv_run_epipe 20 "$FX_REPO" "$out_f" \
  "HOME=$FX_HOME" "PATH=$epipe_gl_bin" "TMPDIR=$FX_TMP" \
  "FLEET_CI_REPO_DIR=$FX_REPO" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
  -- "$REAL_BASH" -- "$CI_LOCAL" --skip-gitleaks || rc=$?
(( rc == 1 )) || fail "14.3 multi-class fail EPIPE expected rc=1 (never 120), got $rc"

git_clean "$FX_REPO" checkout -q -- tests/test_smoke.py

# 14.4 copy_for_scan_batch E2E (git + non-git; leaf symlinks planted inside Stage 7 hook so
#      Stage 2 zero symlinks passes and Stage 9 copy_for_scan_batch truly executes!) + extracted probe.
ext_target="$d14/g14-ext"
mkdir -p -m 700 -- "$ext_target"
printf 'outside\n' > "$ext_target/secret.txt"

cat > "$FX_REPO/tests/test_smoke.py" <<EOF
import os, unittest

class Stage7PlantLink(unittest.TestCase):
    def test_ok(self):
        if not os.path.lexists("escape.txt"):
            os.symlink("${ext_target}/secret.txt", "escape.txt")
EOF
rc=0
_adv_run_timed 2 25 "$FX_REPO" "$out_f" "$err_f" \
  "HOME=$FX_HOME" "PATH=$FX_BIN" "TMPDIR=$FX_TMP" \
  "FLEET_CI_REPO_DIR=$FX_REPO" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
  -- "$REAL_BASH" -- "$CI_LOCAL" || rc=$?
rm -f -- "$FX_REPO/escape.txt"
(( rc != 124 && rc == 1 )) || fail "14.4 git Stage-7 leaf-symlink 2>&- expected rc=1, got $rc"
grep -Fq '=== [ci-local] gitleaks secret scan ===' "$out_f" || fail "14.4 git leaf-symlink 2>&- did not reach Stage 9"
if grep -Fq 'with gitleaks dir' "$out_f"; then fail "14.4 git leaf-symlink 2>&- unexpectedly reached gitleaks dir"; fi

rc=0
_adv_run_epipe 25 "$FX_REPO" "$out_f" \
  "HOME=$FX_HOME" "PATH=$epipe_gl_bin" "TMPDIR=$FX_TMP" \
  "FLEET_CI_REPO_DIR=$FX_REPO" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
  -- "$REAL_BASH" -- "$CI_LOCAL" || rc=$?
rm -f -- "$FX_REPO/escape.txt"
git_clean "$FX_REPO" checkout -q -- tests/test_smoke.py
(( rc != 124 && rc == 1 )) || fail "14.4 git Stage-7 leaf-symlink EPIPE expected rc=1, got $rc"
grep -Fq '=== [ci-local] gitleaks secret scan ===' "$out_f" || fail "14.4 git leaf-symlink EPIPE did not reach Stage 9"
if grep -Fq 'with gitleaks dir' "$out_f"; then fail "14.4 git leaf-symlink EPIPE unexpectedly reached gitleaks dir"; fi

"$REAL_MKFIFO" "$FX_REPO/pipe.fifo"
rc=0
_adv_run_timed 2 25 "$FX_REPO" "$out_f" "$err_f" \
  "HOME=$FX_HOME" "PATH=$FX_BIN" "TMPDIR=$FX_TMP" \
  "FLEET_CI_REPO_DIR=$FX_REPO" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
  -- "$REAL_BASH" -- "$CI_LOCAL" || rc=$?
(( rc != 124 && rc == 1 )) || fail "14.4 git FIFO 2>&- expected rc=1, got $rc"
grep -Fq '=== [ci-local] gitleaks secret scan ===' "$out_f" || fail "14.4 git FIFO 2>&- did not reach Stage 9"
if grep -Fq 'with gitleaks dir' "$out_f"; then fail "14.4 git FIFO 2>&- unexpectedly reached gitleaks dir"; fi

rc=0
_adv_run_epipe 25 "$FX_REPO" "$out_f" \
  "HOME=$FX_HOME" "PATH=$epipe_gl_bin" "TMPDIR=$FX_TMP" \
  "FLEET_CI_REPO_DIR=$FX_REPO" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
  -- "$REAL_BASH" -- "$CI_LOCAL" || rc=$?
rm -f -- "$FX_REPO/pipe.fifo"
(( rc != 124 && rc == 1 )) || fail "14.4 git FIFO EPIPE expected rc=1, got $rc"
grep -Fq '=== [ci-local] gitleaks secret scan ===' "$out_f" || fail "14.4 git FIFO EPIPE did not reach Stage 9"
if grep -Fq 'with gitleaks dir' "$out_f"; then fail "14.4 git FIFO EPIPE unexpectedly reached gitleaks dir"; fi

# Non-git mode: Stage-7 leaf symlink + FIFO under 2>&- & EPIPE
ng_repo="$d14/g14-nongit"
populate_stub_repo "$ng_repo"
rm -f -- "$ng_repo/tests/test-ci-local.sh"
cat > "$ng_repo/tests/test_smoke.py" <<EOF
import os, unittest

class Stage7PlantLinkNg(unittest.TestCase):
    def test_ok(self):
        if not os.path.lexists("escape.txt"):
            os.symlink("${ext_target}/secret.txt", "escape.txt")
EOF
rc=0
_adv_run_timed 2 25 "$ng_repo" "$out_f" "$err_f" \
  "HOME=$FX_HOME" "PATH=$FX_BIN" "TMPDIR=$FX_TMP" \
  "FLEET_CI_REPO_DIR=$ng_repo" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
  -- "$REAL_BASH" -- "$CI_LOCAL" || rc=$?
rm -f -- "$ng_repo/escape.txt"
(( rc != 124 && rc == 1 )) || fail "14.4 nongit Stage-7 leaf-symlink 2>&- expected rc=1, got $rc"
grep -Fq '=== [ci-local] gitleaks secret scan ===' "$out_f" || fail "14.4 nongit leaf-symlink 2>&- did not reach Stage 9"
if grep -Fq 'with gitleaks dir' "$out_f"; then fail "14.4 nongit leaf-symlink 2>&- reached gitleaks dir"; fi

rc=0
_adv_run_epipe 25 "$ng_repo" "$out_f" \
  "HOME=$FX_HOME" "PATH=$epipe_gl_bin" "TMPDIR=$FX_TMP" \
  "FLEET_CI_REPO_DIR=$ng_repo" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
  -- "$REAL_BASH" -- "$CI_LOCAL" || rc=$?
rm -f -- "$ng_repo/escape.txt"
(( rc != 124 && rc == 1 )) || fail "14.4 nongit Stage-7 leaf-symlink EPIPE expected rc=1, got $rc"
grep -Fq '=== [ci-local] gitleaks secret scan ===' "$out_f" || fail "14.4 nongit leaf-symlink EPIPE did not reach Stage 9"
if grep -Fq 'with gitleaks dir' "$out_f"; then fail "14.4 nongit leaf-symlink EPIPE reached gitleaks dir"; fi

printf 'import unittest\nclass Smoke(unittest.TestCase):\n    def test_ok(self): self.assertTrue(True)\n' > "$ng_repo/tests/test_smoke.py"
"$REAL_MKFIFO" "$ng_repo/pipe.fifo"
rc=0
_adv_run_timed 2 25 "$ng_repo" "$out_f" "$err_f" \
  "HOME=$FX_HOME" "PATH=$FX_BIN" "TMPDIR=$FX_TMP" \
  "FLEET_CI_REPO_DIR=$ng_repo" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
  -- "$REAL_BASH" -- "$CI_LOCAL" || rc=$?
(( rc != 124 && rc == 1 )) || fail "14.4 nongit FIFO 2>&- expected rc=1, got $rc"
grep -Fq '=== [ci-local] gitleaks secret scan ===' "$out_f" || fail "14.4 nongit FIFO 2>&- did not reach Stage 9"
if grep -Fq 'with gitleaks dir' "$out_f"; then fail "14.4 nongit FIFO 2>&- reached gitleaks dir"; fi

rc=0
_adv_run_epipe 25 "$ng_repo" "$out_f" \
  "HOME=$FX_HOME" "PATH=$epipe_gl_bin" "TMPDIR=$FX_TMP" \
  "FLEET_CI_REPO_DIR=$ng_repo" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
  -- "$REAL_BASH" -- "$CI_LOCAL" || rc=$?
rm -f -- "$ng_repo/pipe.fifo"
(( rc != 124 && rc == 1 )) || fail "14.4 nongit FIFO EPIPE expected rc=1, got $rc"
grep -Fq '=== [ci-local] gitleaks secret scan ===' "$out_f" || fail "14.4 nongit FIFO EPIPE did not reach Stage 9"
if grep -Fq 'with gitleaks dir' "$out_f"; then fail "14.4 nongit FIFO EPIPE reached gitleaks dir"; fi

# Direct extracted production copy_for_scan_batch unit probe
copy_unit="$d14/copy-unit.sh"
unit_repo="$d14/unit-repo"
unit_work="$d14/unit-work"
mkdir -p -m 700 -- "$unit_repo" "$unit_work/wt-scan"
printf 'hello\n' > "$unit_repo/ok.txt"
ln -s "$ext_target/secret.txt" "$unit_repo/leaf.lnk"
ln -s "$ext_target" "$unit_repo/anc.lnk"
"$REAL_MKFIFO" "$unit_repo/p.fifo"
printf 'ok.txt\0' > "$unit_work/ok.nul"
printf 'leaf.lnk\0' > "$unit_work/leaf.nul"
printf 'anc.lnk/secret.txt\0' > "$unit_work/anc.nul"
printf 'p.fifo\0' > "$unit_work/fifo.nul"
{
  printf '#!%s\nset -euo pipefail\nPYTHON3_BIN=%q\nREPO_DIR=%q\nCI_WORK=%q\n' \
    "$REAL_BASH" "$REAL_PYTHON3" "$unit_repo" "$unit_work"
  "$REAL_PYTHON3" -I -B - "$CI_LOCAL" <<'PY'
import re, sys
txt = open(sys.argv[1], encoding="utf-8").read()
m = re.search(r"^copy_for_scan_batch\(\)\s*\{.*?^\}", txt, re.M | re.S)
assert m, "copy_for_scan_batch not found"
sys.stdout.write(m.group(0) + "\n")
PY
  cat <<'EOF'
if [[ "${1:-}" == "missing_scan" ]]; then
  CI_WORK="$2"
  copy_for_scan_batch git "" "$3"
else
  copy_for_scan_batch git "" "$1"
fi
EOF
} > "$copy_unit"
chmod 0755 -- "$copy_unit"

rc=0
_adv_run_timed none 10 "$d14" "$out_f" "$err_f" "PATH=/usr/bin:/bin" \
  -- "$REAL_BASH" -- "$copy_unit" "$unit_work/ok.nul" || rc=$?
(( rc == 0 )) || fail "14.4 extracted copy_for_scan_batch clean failed (rc=$rc) err=$(cat -- "$err_f")"
[[ "$(cat -- "$out_f")" == "1" && -f "$unit_work/wt-scan/ok.txt" ]] \
  || fail "14.4 extracted copy_for_scan_batch clean output mismatch: $(cat -- "$out_f")"

for nul_case in "$unit_work/leaf.nul" "$unit_work/anc.nul" "$unit_work/fifo.nul"; do
  rc=0
  _adv_run_timed 2 10 "$d14" "$out_f" "$err_f" "PATH=/usr/bin:/bin" \
    -- "$REAL_BASH" -- "$copy_unit" "$nul_case" || rc=$?
  (( rc == 1 )) || fail "14.4 extracted copy_for_scan_batch ($nul_case) 2>&- expected rc=1, got $rc"

  rc=0
  _adv_run_epipe 10 "$d14" "$out_f" "PATH=/usr/bin:/bin" \
    -- "$REAL_BASH" -- "$copy_unit" "$nul_case" || rc=$?
  (( rc == 1 )) || fail "14.4 extracted copy_for_scan_batch ($nul_case) EPIPE expected rc=1, got $rc"
done

rc=0
_adv_run_timed 2 10 "$d14" "$out_f" "$err_f" "PATH=/usr/bin:/bin" \
  -- "$REAL_BASH" -- "$copy_unit" missing_scan "$d14/no-such-work" "$unit_work/ok.nul" || rc=$?
(( rc == 1 )) || fail "14.4 extracted copy_for_scan_batch missing scan_dir 2>&- expected rc=1, got $rc"

rc=0
_adv_run_epipe 10 "$d14" "$out_f" "PATH=/usr/bin:/bin" \
  -- "$REAL_BASH" -- "$copy_unit" missing_scan "$d14/no-such-work" "$unit_work/ok.nul" || rc=$?
(( rc == 1 )) || fail "14.4 extracted copy_for_scan_batch missing scan_dir EPIPE expected rc=1, got $rc"

# Clean full CI pass under 2>&- (real gitleaks) and EPIPE (verifying stub observing benign wt file)
printf '#!/usr/bin/env bash\necho ok\n' > "$FX_REPO/scripts/benign_wt.sh"
rc=0
_adv_run_timed 2 25 "$FX_REPO" "$out_f" "$err_f" \
  "HOME=$FX_HOME" "PATH=$FX_BIN" "TMPDIR=$FX_TMP" \
  "FLEET_CI_REPO_DIR=$FX_REPO" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
  -- "$REAL_BASH" -- "$CI_LOCAL" || rc=$?
(( rc == 0 )) || fail "14.4 clean 2>&- full CI (real gitleaks) failed (rc=$rc) out=$(cat -- "$out_f")"
grep -Fq 'ALL STAGES PASSED' "$out_f" || fail "14.4 clean 2>&- missing ALL STAGES PASSED"

rm -f -- "$epipe_gl_log"
rc=0
_adv_run_epipe 25 "$FX_REPO" "$out_f" \
  "HOME=$FX_HOME" "PATH=$epipe_gl_bin" "TMPDIR=$FX_TMP" \
  "FLEET_CI_REPO_DIR=$FX_REPO" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
  -- "$REAL_BASH" -- "$CI_LOCAL" || rc=$?
rm -f -- "$FX_REPO/scripts/benign_wt.sh"
(( rc == 0 )) || fail "14.4 clean EPIPE full CI (verifying stub) failed (rc=$rc) out=$(cat -- "$out_f")"
grep -Fq 'FILES:scripts/benign_wt.sh' "$epipe_gl_log" \
  || fail "14.4 EPIPE verifying stub did not observe staged scripts/benign_wt.sh: $(cat -- "$epipe_gl_log")"

pass "direct os.write(2) CPython 120 hardening across all 7 inline Python blocks (incl. warnings & _FD2Stream) under 2>&- and EPIPE"
}

# 15. Non-vacuous hostile mktemp _mk_dir validation across ALL 3 sites (CI_TMPDIR, CI_WORK,
#     UNITTEST_TMPDIR with <=32B SUN_LEN cap) + bidirectional repo overlap, '..' symlink-traversal
#     closure + clean ../ controls, resolve_nonshim /./ & /../, and spotless scratch hygiene
group_15() {
local FX_DIR FX_HOME FX_TMP FX_BIN FX_REPO
local d15 out_f err_f active_repo rc
local mk_bin mk_state mk_tpl_log mk_sentinel mk_home mk_adopted
local dd_root dd_repo dd_scripts dd_other dd_sym_target
local bad_dd good_dd bad_scr bopts repo_var dot_hits dot_decoy no_py_bin dot_seg res_probe

d15="$TEST_ROOT/sec15-mk-dd"
out_f="$d15/g15.out"
err_f="$d15/g15.err"
active_repo="${_SLOPOPS_CI_ACTIVE_REPO:-$ROOT}"
mkdir -p -m 700 -- "$d15"

make_fixture_case "sec15-mk-dd/fx" 1 1 0
rm -f -- "$FX_REPO/tests/test-ci-local.sh"
init_git_fixture "$FX_REPO"

# 15.1 Hostile mktemp wrapper across ALL 3 mktemp -d sites (CI_TMPDIR, CI_WORK, UNITTEST_TMPDIR).
mk_bin="$d15/mk-bin"
mk_state="$d15/mk.count"
mk_tpl_log="$d15/mk.tpl.log"
cp -a -- "$FX_BIN" "$mk_bin"
rm -f -- "$mk_bin/mktemp"
cat > "$mk_bin/mktemp" <<EOF
#!${REAL_BASH}
set -euo pipefail
_tpl="\${@: -1}"
if [[ -n "\${G15_MK_TPL_LOG:-}" ]]; then
  "${REAL_PRINTF}" '%s\n' "\$_tpl" >> "\$G15_MK_TPL_LOG"
fi
_cnt=0
if [[ -f "\${G15_MK_STATE:-}" ]]; then
  _cnt="\$("${REAL_CAT}" -- "\$G15_MK_STATE")"
fi
_cnt=\$((_cnt + 1))
if [[ -n "\${G15_MK_STATE:-}" ]]; then
  "${REAL_PRINTF}" '%d\n' "\$_cnt" > "\$G15_MK_STATE"
fi
if [[ -n "\${G15_MK_TARGET_CALL:-}" ]] && (( _cnt == G15_MK_TARGET_CALL )); then
  case "\${G15_MK_ACTION:-}" in
    fail_after_create)
      mkdir -p -m 700 -- "\${G15_MK_RET}"
      "${REAL_PRINTF}" '%s\n' "\${G15_MK_RET}"
      exit 1
      ;;
    empty)
      exit 0
      ;;
    *)
      "${REAL_PRINTF}" '%s\n' "\${G15_MK_RET:-}"
      exit 0
      ;;
  esac
fi
exec "${REAL_MKTEMP}" "\$@"
EOF
chmod 0755 -- "$mk_bin/mktemp"

mk_sentinel="$d15/sentinel"
mk_home="$d15/mk-home"
mk_adopted="$mk_home/adopted-tmp"
mkdir -p -m 700 -- "$mk_sentinel" "$mk_home/.cache" "$mk_adopted"
printf 'keep-sentinel\n' > "$mk_sentinel/keep.txt"
printf 'keep-adopted\n' > "$mk_adopted/keep.txt"

run_mk_attack() {
  local label="$1" target_call="$2" action="$3" ret_val="$4" expected_tpl_glob="$5" adopted_dir="$6"
  rm -f -- "$mk_state" "$mk_tpl_log"
  local -a extra_env=(
    "HOME=$mk_home" "PATH=$mk_bin"
    "FLEET_CI_REPO_DIR=$FX_REPO" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo"
    "G15_MK_STATE=$mk_state" "G15_MK_TPL_LOG=$mk_tpl_log"
    "G15_MK_TARGET_CALL=$target_call" "G15_MK_ACTION=$action" "G15_MK_RET=$ret_val"
  )
  if [[ -n "$adopted_dir" ]]; then
    extra_env+=("TMPDIR=$adopted_dir")
  fi
  rc=0
  _adv_run_timed none 20 "$FX_REPO" "$out_f" "$err_f" "${extra_env[@]}" \
    -- "$REAL_BASH" -- "$CI_LOCAL" --skip-gitleaks || rc=$?
  (( rc == 1 )) || fail "15.1 ($label) expected rc=1, got $rc err=$(cat -- "$err_f")"
  local got_n=""
  got_n="$(cat -- "$mk_state" 2>/dev/null || echo 0)"
  (( got_n == target_call )) || fail "15.1 ($label) call count expected $target_call, got $got_n"
  [[ -f "$mk_sentinel/keep.txt" ]] || fail "15.1 ($label) destroyed external sentinel!"
  [[ -f "$mk_adopted/keep.txt" ]] || fail "15.1 ($label) destroyed adopted TMPDIR keep file!"
  if [[ -n "$expected_tpl_glob" ]]; then
    local last_tpl=""
    last_tpl="$(tail -n 1 -- "$mk_tpl_log" 2>/dev/null || true)"
    # shellcheck disable=SC2053
    [[ "$last_tpl" == $expected_tpl_glob ]] \
      || fail "15.1 ($label) expected mktemp template matching '$expected_tpl_glob', got '$last_tpl'"
  fi
}

# Site 1: CI_TMPDIR (TMPDIR unset, call 1)
local s1_wrong="$mk_home/.cache/wrong-prefix.111"
local s1_nested="$mk_home/.cache/slopops-ci.nest1/sub"
local s1_x="$mk_home/.cache/slopops-ci.x1"
local s1_local="$mk_home/.cache/keep-local"
local s1_sym="$mk_home/.cache/slopops-ci.sym1"
local s1_nl="$mk_home/.cache/slopops-ci.a"$'\n'"b"
local s1_fail="$mk_home/.cache/slopops-ci.failrc"
mkdir -p -m 700 -- "$s1_wrong" "$s1_nested" "$s1_x" "$s1_local" "$s1_nl"
printf 'w1\n' > "$s1_wrong/keep.txt"
printf 'kl1\n' > "$s1_local/keep.txt"
ln -s "$mk_sentinel" "$s1_sym"
run_mk_attack "site1-sentinel" 1 ret "$mk_sentinel" "$mk_home/.cache/slopops-ci.XXXXXX" ""
run_mk_attack "site1-wrong-prefix" 1 ret "$s1_wrong" "$mk_home/.cache/slopops-ci.XXXXXX" ""
[[ -f "$s1_wrong/keep.txt" ]] || fail "15.1 site1 wrong-prefix deleted"
run_mk_attack "site1-nested" 1 ret "$s1_nested" "$mk_home/.cache/slopops-ci.XXXXXX" ""
[[ -d "$s1_nested" ]] || fail "15.1 site1 nested dir deleted"
run_mk_attack "site1-traversal" 1 ret "${s1_x}/../keep-local" "$mk_home/.cache/slopops-ci.XXXXXX" ""
[[ -f "$s1_local/keep.txt" ]] || fail "15.1 site1 traversal deleted keep-local"
run_mk_attack "site1-trailing-slash-sym" 1 ret "${s1_sym}/" "$mk_home/.cache/slopops-ci.XXXXXX" ""
run_mk_attack "site1-embedded-nl" 1 ret "$s1_nl" "$mk_home/.cache/slopops-ci.XXXXXX" ""
rm -rf -- "$s1_fail"
run_mk_attack "site1-fail-after-create" 1 fail_after_create "$s1_fail" "$mk_home/.cache/slopops-ci.XXXXXX" ""
run_mk_attack "site1-empty" 1 empty "" "$mk_home/.cache/slopops-ci.XXXXXX" ""
rm -rf -- "$s1_wrong" "$mk_home/.cache/slopops-ci.nest1" "$s1_x" "$s1_local" "$s1_sym" "$s1_nl" "$s1_fail"
[[ -z "$(ls -A "$mk_home/.cache")" ]] || fail "15.1 site1 leaked in cache: $(ls -A "$mk_home/.cache")"

# Site 2: CI_WORK (adopted TMPDIR inside HOME, call 1)
local s2_wrong="$mk_adopted/wrong-work.111"
local s2_nested="$mk_adopted/slopops-work.nest2/sub"
local s2_x="$mk_adopted/slopops-work.x2"
local s2_local="$mk_adopted/keep-local"
local s2_sym="$mk_adopted/slopops-work.sym2"
local s2_nl="$mk_adopted/slopops-work.a"$'\n'"b"
local s2_fail="$mk_adopted/slopops-work.failrc"
mkdir -p -m 700 -- "$s2_wrong" "$s2_nested" "$s2_x" "$s2_local" "$s2_nl"
printf 'w2\n' > "$s2_wrong/keep.txt"
printf 'kl2\n' > "$s2_local/keep.txt"
ln -s "$mk_sentinel" "$s2_sym"
run_mk_attack "site2-sentinel" 1 ret "$mk_sentinel" "$mk_adopted/slopops-work.XXXXXX" "$mk_adopted"
run_mk_attack "site2-wrong-prefix" 1 ret "$s2_wrong" "$mk_adopted/slopops-work.XXXXXX" "$mk_adopted"
[[ -f "$s2_wrong/keep.txt" ]] || fail "15.1 site2 wrong-prefix deleted"
run_mk_attack "site2-nested" 1 ret "$s2_nested" "$mk_adopted/slopops-work.XXXXXX" "$mk_adopted"
run_mk_attack "site2-traversal" 1 ret "${s2_x}/../keep-local" "$mk_adopted/slopops-work.XXXXXX" "$mk_adopted"
[[ -f "$s2_local/keep.txt" ]] || fail "15.1 site2 traversal deleted keep-local"
run_mk_attack "site2-trailing-slash-sym" 1 ret "${s2_sym}/" "$mk_adopted/slopops-work.XXXXXX" "$mk_adopted"
run_mk_attack "site2-embedded-nl" 1 ret "$s2_nl" "$mk_adopted/slopops-work.XXXXXX" "$mk_adopted"
rm -rf -- "$s2_fail"
run_mk_attack "site2-fail-after-create" 1 fail_after_create "$s2_fail" "$mk_adopted/slopops-work.XXXXXX" "$mk_adopted"
run_mk_attack "site2-empty" 1 empty "" "$mk_adopted/slopops-work.XXXXXX" "$mk_adopted"
rm -rf -- "$s2_wrong" "$mk_adopted/slopops-work.nest2" "$s2_x" "$s2_local" "$s2_sym" "$s2_nl" "$s2_fail"
[[ "$(ls -A "$mk_adopted")" == "keep.txt" ]] || fail "15.1 site2 leaked in adopted TMPDIR: $(ls -A "$mk_adopted")"

# Site 2 Call-2 failure (TMPDIR unset, call 2): Call-1 CI_TMPDIR MUST be cleaned by cleanup()!
run_mk_attack "site2-call2-sentinel" 2 ret "$mk_sentinel" "*/slopops-work.XXXXXX" ""
[[ -z "$(ls -A "$mk_home/.cache")" ]] || fail "15.1 site2 call-2 leaked Call-1 CI_TMPDIR: $(ls -A "$mk_home/.cache")"

# Bidirectional overlap guard: rogue mktemp returning ancestor of $REPO_DIR MUST NOT delete $REPO_DIR!
local ov_home="$d15/ov-home"
local ov_adopted="$ov_home/ov-tmp"
local ov_parent="$ov_adopted/slopops-work.anc01"
local ov_repo="$ov_parent/repo"
mkdir -p -m 700 -- "$ov_parent"
populate_stub_repo "$ov_repo"
rm -f -- "$ov_repo/tests/test-ci-local.sh"
init_git_fixture "$ov_repo"
rm -f -- "$mk_state" "$mk_tpl_log"
rc=0
_adv_run_timed none 20 "$ov_repo" "$out_f" "$err_f" \
  "HOME=$ov_home" "PATH=$mk_bin" "TMPDIR=$ov_adopted" \
  "FLEET_CI_REPO_DIR=$ov_repo" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
  "G15_MK_STATE=$mk_state" "G15_MK_TPL_LOG=$mk_tpl_log" \
  "G15_MK_TARGET_CALL=1" "G15_MK_ACTION=ret" "G15_MK_RET=$ov_parent" \
  -- "$REAL_BASH" -- "$CI_LOCAL" --skip-gitleaks || rc=$?
(( rc == 1 )) || fail "15.1 ancestor-of-repo overlap expected rc=1, got $rc"
grep -Fq 'overlapping repository directory' "$err_f" \
  || fail "15.1 ancestor-of-repo overlap unexpected err: $(cat -- "$err_f")"
[[ -f "$ov_repo/manifest.json" && -f "$ov_repo/Ops.qml" ]] \
  || fail "15.1 ancestor-of-repo overlap deleted REPO_DIR!"

# Site 3: UNITTEST_TMPDIR (/tmp/so-u.XXXXXX, call 2 with long >40B adopted TMPDIR)
# Executed inside a nested subshell with PID-tagged /tmp paths so cleanup is guaranteed
# without interfering with concurrent workers' live /tmp/so-u.* dirs or the main EXIT trap.
(
  set -euo pipefail
  u_tag="g15p${BASHPID}"
  s3_keep="$("$REAL_MKTEMP" -d -- "/tmp/so-g15-keep.XXXXXX")"
  s3_wrong="/tmp/wrong-ut.${u_tag}"
  s3_nested="/tmp/so-u.${u_tag}n/sub"
  s3_x="/tmp/so-u.${u_tag}x"
  s3_sym="/tmp/so-u.${u_tag}s"
  s3_long="/tmp/so-u.${u_tag}01234567890123456789012"
  s3_fail="/tmp/so-u.${u_tag}f"
  cleanup_s3() {
    rm -rf -- "$s3_keep" "$s3_wrong" "/tmp/so-u.${u_tag}n" "$s3_x" "$s3_sym" "$s3_long" "$s3_fail"
  }
  trap cleanup_s3 EXIT
  mkdir -p -m 700 -- "$s3_wrong" "$s3_nested" "$s3_x" "$s3_long"
  printf 'k3\n' > "$s3_keep/keep.txt"
  printf 'w3\n' > "$s3_wrong/keep.txt"
  ln -s "$mk_sentinel" "$s3_sym"

  run_mk_attack "site3-sentinel" 2 ret "$mk_sentinel" "/tmp/so-u.XXXXXX" "$mk_adopted"
  run_mk_attack "site3-wrong-prefix" 2 ret "$s3_wrong" "/tmp/so-u.XXXXXX" "$mk_adopted"
  [[ -f "$s3_wrong/keep.txt" ]] || fail "15.1 site3 wrong-prefix deleted"
  run_mk_attack "site3-nested" 2 ret "$s3_nested" "/tmp/so-u.XXXXXX" "$mk_adopted"
  run_mk_attack "site3-traversal" 2 ret "${s3_x}/../${s3_keep##*/}" "/tmp/so-u.XXXXXX" "$mk_adopted"
  [[ -f "$s3_keep/keep.txt" ]] || fail "15.1 site3 traversal deleted s3_keep"
  run_mk_attack "site3-trailing-slash-sym" 2 ret "${s3_sym}/" "/tmp/so-u.XXXXXX" "$mk_adopted"
  run_mk_attack "site3-overlong-sunlen" 2 ret "$s3_long" "/tmp/so-u.XXXXXX" "$mk_adopted"
  grep -Fq 'Refusing overlong private unittest temporary directory' "$err_f" \
    || fail "15.1 site3 overlong >32B unexpected err: $(cat -- "$err_f")"
  [[ -d "$s3_long" ]] || fail "15.1 site3 overlong dir should not have been deleted by cleanup"
  rm -rf -- "$s3_fail"
  run_mk_attack "site3-fail-after-create" 2 fail_after_create "$s3_fail" "/tmp/so-u.XXXXXX" "$mk_adopted"
  run_mk_attack "site3-empty" 2 empty "" "/tmp/so-u.XXXXXX" "$mk_adopted"
  [[ "$(ls -A "$mk_adopted")" == "keep.txt" ]] \
    || fail "15.1 site3 leaked Call-1 CI_WORK in adopted TMPDIR: $(ls -A "$mk_adopted")"
)

# 15.2 '..' symlink-traversal closure (FLEET_CI_REPO_DIR, SLOPOPS_CI_REPO_DIR, and script paths) + clean ../ controls.
dd_root="$d15/g15-dd"
dd_repo="$dd_root/repo"
dd_scripts="$dd_root/dd-scripts"
dd_other="$dd_root/other_sub"
dd_sym_target="$dd_root/sym_target"
mkdir -p -m 700 -- "$dd_scripts" "$dd_other" "$dd_sym_target"
populate_stub_repo "$dd_repo"
cp -- "$CI_LOCAL" "$dd_scripts/ci-local.sh"
chmod 0755 -- "$dd_scripts/ci-local.sh"
printf '#!%s\necho "15_DD_OK"\n' "$REAL_BASH" > "$dd_repo/tests/test-ci-local.sh"
chmod 0755 -- "$dd_repo/tests/test-ci-local.sh"
init_git_fixture "$dd_repo"
ln -s "$dd_sym_target" "$dd_root/sym_sub"

for repo_var in FLEET_CI_REPO_DIR SLOPOPS_CI_REPO_DIR; do
  for bad_dd in "$dd_root/sym_sub/../repo" "sym_sub/../repo" "./sym_sub/../repo"; do
    rc=0
    _adv_run_timed none 15 "$dd_root" "$out_f" "$err_f" \
      "HOME=$FX_HOME" "PATH=$FX_BIN" "TMPDIR=$FX_TMP" \
      "${repo_var}=$bad_dd" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
      -- "$REAL_BASH" -- "$CI_LOCAL" || rc=$?
    (( rc == 1 )) || fail "15.2 bad .. ${repo_var}=$bad_dd expected rc=1, got $rc"
    grep -Fq "refusing '..' component" "$err_f" \
      || fail "15.2 bad .. ${repo_var}=$bad_dd unexpected err: $(cat -- "$err_f")"
  done
done

for bad_scr in \
  "$dd_root/sym_sub/../dd-scripts/ci-local.sh" \
  "sym_sub/../dd-scripts/ci-local.sh" \
  "./sym_sub/../dd-scripts/ci-local.sh"; do
  for bopts in "" "bash_source_fullpath"; do
    local -a bopts_env=()
    [[ -n "$bopts" ]] && bopts_env=("BASHOPTS=$bopts")
    rc=0
    _adv_run_timed none 15 "$dd_root" "$out_f" "$err_f" \
      "HOME=$FX_HOME" "PATH=$FX_BIN" "TMPDIR=$FX_TMP" \
      "FLEET_CI_REPO_DIR=$dd_repo" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
      "${bopts_env[@]+"${bopts_env[@]}"}" \
      -- "$REAL_BASH" -- "$bad_scr" || rc=$?
    (( rc == 1 )) || fail "15.2 bad .. script ($bad_scr, bopts=$bopts) expected rc=1, got $rc"
    grep -Fq "refusing '..' component" "$err_f" \
      || fail "15.2 bad .. script ($bad_scr, bopts=$bopts) unexpected err: $(cat -- "$err_f")"
  done
done

# Clean leading ../ and ./../ positive controls from sibling other_sub MUST pass!
for repo_var in FLEET_CI_REPO_DIR SLOPOPS_CI_REPO_DIR; do
  for good_dd in "../repo" "./../repo"; do
    rc=0
    _adv_run_timed none 25 "$dd_other" "$out_f" "$err_f" \
      "HOME=$FX_HOME" "PATH=$FX_BIN" "TMPDIR=$FX_TMP" \
      "${repo_var}=$good_dd" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
      -- "$REAL_BASH" -- "$CI_LOCAL" || rc=$?
    (( rc == 0 )) || fail "15.2 clean relative ${repo_var}=$good_dd failed (rc=$rc) err=$(cat -- "$err_f")"
    grep -Fq '15_DD_OK' "$out_f" || fail "15.2 clean relative ${repo_var}=$good_dd missing 15_DD_OK"
  done
done
for good_dd in "../dd-scripts/ci-local.sh" "./../dd-scripts/ci-local.sh"; do
  rc=0
  _adv_run_timed none 25 "$dd_other" "$out_f" "$err_f" \
    "HOME=$FX_HOME" "PATH=$FX_BIN" "TMPDIR=$FX_TMP" \
    "FLEET_CI_REPO_DIR=$dd_repo" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
    -- "$REAL_BASH" -- "$good_dd" || rc=$?
  (( rc == 0 )) || fail "15.2 clean relative script ($good_dd) failed (rc=$rc) err=$(cat -- "$err_f")"
  grep -Fq '15_DD_OK' "$out_f" || fail "15.2 clean relative script ($good_dd) missing 15_DD_OK"
done

# 15.3 resolve_nonshim & is_valid_nonshim_bin /./ and /../ rejection (E2E + extracted unit probe).
dot_hits="$d15/dot-decoy.hits"
dot_decoy="$d15/dot-decoy/sub"
no_py_bin="$d15/no-py-bin"
cp -a -- "$FX_BIN" "$no_py_bin"
rm -f -- "$no_py_bin/python3"
mkdir -p -m 700 -- "$dot_decoy"
local dt
for dt in python3 git gitleaks bash find; do
  cat > "$dot_decoy/$dt" <<EOF
#!${REAL_BASH}
"${REAL_PRINTF}" 'DOT_DECOY_%s\n' "$dt" >> "${dot_hits}"
exit 99
EOF
  chmod 0755 -- "$dot_decoy/$dt"
done
rm -f -- "$dot_hits"

for dot_seg in "$d15/dot-decoy/./sub" "$d15/dot-decoy/sub/../sub"; do
  rc=0
  _adv_run_timed none 15 "$FX_REPO" "$out_f" "$err_f" \
    "HOME=$FX_HOME" "PATH=${dot_seg}:${no_py_bin}" "TMPDIR=$FX_TMP" \
    "FLEET_CI_REPO_DIR=$FX_REPO" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
    -- "$REAL_BASH" -- "$CI_LOCAL" || rc=$?
  (( rc == 1 )) || fail "15.3 sole dot-PATH ($dot_seg) expected rc=1, got $rc"
  grep -Fq 'Required non-shim tool not found on PATH: python3' "$err_f" \
    || fail "15.3 sole dot-PATH ($dot_seg) unexpected err: $(cat -- "$err_f")"
  [[ ! -s "$dot_hits" ]] || fail "15.3 sole dot-PATH executed decoy: $(cat -- "$dot_hits")"

  rc=0
  _adv_run_timed none 25 "$FX_REPO" "$out_f" "$err_f" \
    "HOME=$FX_HOME" "PATH=${dot_seg}:${FX_BIN}" "TMPDIR=$FX_TMP" \
    "FLEET_CI_REPO_DIR=$FX_REPO" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
    -- "$REAL_BASH" -- "$CI_LOCAL" || rc=$?
  (( rc == 0 )) || fail "15.3 skip dot-PATH ($dot_seg) failed (rc=$rc) err=$(cat -- "$err_f")"
  [[ ! -s "$dot_hits" ]] || fail "15.3 skip dot-PATH executed decoy: $(cat -- "$dot_hits")"
done

res_probe="$d15/resolver-unit.sh"
{
  printf '#!%s\nset -euo pipefail\n' "$REAL_BASH"
  "$REAL_PYTHON3" -I -B - "$CI_LOCAL" <<'PY'
import re, sys
txt = open(sys.argv[1], encoding="utf-8").read()
for fn in ("_init_readlink_bin", "is_valid_nonshim_bin", "resolve_nonshim"):
    m = re.search(rf"^{fn}\(\)\s*\{{.*?^\}}", txt, re.M | re.S)
    assert m, f"{fn} not found"
    sys.stdout.write(m.group(0) + "\n")
PY
  cat <<EOF
_init_readlink_bin
PATH="${d15}/dot-decoy/./sub:${d15}/dot-decoy/sub/../sub:${FX_BIN}"
got="\$(resolve_nonshim python3)"
[[ "\$got" == "${FX_BIN}/python3" ]] || { echo "BAD_SKIP:\$got" >&2; exit 1; }
PATH="${d15}/dot-decoy/./sub:${d15}/dot-decoy/sub/../sub"
if resolve_nonshim python3 >/dev/null 2>&1; then
  echo "BAD_ALLOW_DOT" >&2
  exit 1
fi
if is_valid_nonshim_bin "${d15}/dot-decoy/./sub/python3" || is_valid_nonshim_bin "${d15}/dot-decoy/sub/../sub/python3"; then
  echo "BAD_IS_VALID" >&2
  exit 1
fi
echo "RESOLVER_DOT_OK"
EOF
} > "$res_probe"
chmod 0755 -- "$res_probe"
rc=0
_adv_run_timed none 10 "$d15" "$out_f" "$err_f" "PATH=/usr/bin:/bin" \
  -- "$REAL_BASH" -- "$res_probe" || rc=$?
(( rc == 0 )) || fail "15.3 extracted resolver unit probe failed (rc=$rc) err=$(cat -- "$err_f")"
grep -Fq 'RESOLVER_DOT_OK' "$out_f" || fail "15.3 resolver unit probe missing RESOLVER_DOT_OK"
[[ ! -s "$dot_hits" ]] || fail "15.3 resolver unit probe executed decoy"

# 15.4 Spotless scratch hygiene check
[[ -z "$(ls -A "$FX_TMP")" ]] || fail "15.4 leaked entries in FX_TMP: $(ls -A "$FX_TMP")"
[[ -z "$(ls -A "$mk_home/.cache")" ]] || fail "15.4 leaked entries in mk_home/.cache: $(ls -A "$mk_home/.cache")"
[[ "$(ls -A "$mk_adopted")" == "keep.txt" ]] || fail "15.4 leaked entries in mk_adopted: $(ls -A "$mk_adopted")"

pass "hostile mktemp _mk_dir validation (all 3 sites + <=32B SUN_LEN + overlap), '..' traversal closure (dir+file), resolve_nonshim /./ & /../, and scratch hygiene"
}

# 16. Bidirectional _mk_dir repo-overlap containment across ALL 3 cleanup-owned sites
#     (CI_TMPDIR, CI_WORK, UNITTEST_TMPDIR + exact-equality & Call-2 repo-return protection),
#     non-vacuous runtime error-path umask restoration across ALL 3 sites/branches,
#     and early GIT_BIN /*/* + run_gitleaks_git() spy controls
group_16() {
local FX_DIR FX_HOME FX_TMP FX_BIN FX_REPO
local d16 out_f err_f active_repo rc
local mk_bin mk_state mk_tpl_log mk_home mk_adopted mk_long_adopted
local s1_wrap s1_repo s1_eq s2_wrap s2_repo s2_eq
local umask_probe_dir umask_probe_sh umask_inside_log umask_exit_log umask_created_log umask_mk_stub
local u_s1_ov u_s1_repo u_s2_ov u_s2_repo happy_s1 happy_work
local spy_git_dir spy_git_log detect_probe bad_git rgg_work rgg_spy rgg_log rgg_probe

d16="$TEST_ROOT/sec16-bidir-git-umask"
out_f="$d16/g16.out"
err_f="$d16/g16.err"
active_repo="${_SLOPOPS_CI_ACTIVE_REPO:-$ROOT}"
mkdir -p -m 700 -- "$d16"

make_fixture_case "sec16-bidir-git-umask/fx" 1 1 0
rm -f -- "$FX_REPO/tests/test-ci-local.sh"
init_git_fixture "$FX_REPO"

# 16.1 Bidirectional _mk_dir repo-overlap containment across ALL 3 cleanup-owned sites
#      (Site 1 CI_TMPDIR, Site 2 CI_WORK, Site 3 UNITTEST_TMPDIR) + exact-equality + Call-2 repo protection.
mk_bin="$d16/g16-mk-bin"
mk_state="$d16/g16-mk.count"
mk_tpl_log="$d16/g16-mk.tpl.log"
cp -a -- "$FX_BIN" "$mk_bin"
rm -f -- "$mk_bin/mktemp"
cat > "$mk_bin/mktemp" <<EOF
#!${REAL_BASH}
set -euo pipefail
_tpl="\${@: -1}"
if [[ -n "\${G16_MK_TPL_LOG:-}" ]]; then
  "${REAL_PRINTF}" '%s\n' "\$_tpl" >> "\$G16_MK_TPL_LOG"
fi
_cnt=0
if [[ -f "\${G16_MK_STATE:-}" ]]; then
  _cnt="\$("${REAL_CAT}" -- "\$G16_MK_STATE")"
fi
_cnt=\$((_cnt + 1))
if [[ -n "\${G16_MK_STATE:-}" ]]; then
  "${REAL_PRINTF}" '%d\n' "\$_cnt" > "\$G16_MK_STATE"
fi
if [[ -n "\${G16_MK_TARGET_CALL:-}" ]] && (( _cnt == G16_MK_TARGET_CALL )); then
  "${REAL_PRINTF}" '%s\n' "\${G16_MK_RET:-}"
  exit 0
fi
exec "${REAL_MKTEMP}" "\$@"
EOF
chmod 0755 -- "$mk_bin/mktemp"

mk_home="$d16/g16-mk-home"
mk_adopted="$mk_home/adopted-tmp"
mk_long_adopted="$mk_home/long-adopted-tmpdir-exceeding-forty-byte-quickshell-cap"
mkdir -p -m 700 -- "$mk_home/.cache" "$mk_adopted" "$mk_long_adopted"
printf 'keep-adopted\n' > "$mk_adopted/keep.txt"
printf 'keep-long\n' > "$mk_long_adopted/keep.txt"

# Site 1a: CI_TMPDIR (unset TMPDIR, call 1) ancestor overlap (REPO_DIR inside _mk_dir).
s1_wrap="$mk_home/.cache/slopops-ci.wrap"
s1_repo="$s1_wrap/repo"
mkdir -p -m 700 -- "$s1_wrap"
populate_stub_repo "$s1_repo"
rm -f -- "$s1_repo/tests/test-ci-local.sh"
printf 'KEEP_SITE1_REPO\n' > "$s1_repo/keep-repo.txt"
init_git_fixture "$s1_repo"
rm -f -- "$mk_state" "$mk_tpl_log"
rc=0
_adv_run_timed none 20 "$d16" "$out_f" "$err_f" \
  "HOME=$mk_home" "PATH=$mk_bin" \
  "FLEET_CI_REPO_DIR=$s1_repo" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
  "G16_MK_STATE=$mk_state" "G16_MK_TPL_LOG=$mk_tpl_log" \
  "G16_MK_TARGET_CALL=1" "G16_MK_RET=$s1_wrap" \
  -- "$REAL_BASH" -- "$CI_LOCAL" --skip-gitleaks || rc=$?
(( rc != 124 && rc == 1 )) || fail "16.1 Site 1a CI_TMPDIR ancestor overlap expected rc=1, got $rc err=$(cat -- "$err_f")"
[[ "$(cat -- "$mk_state" 2>/dev/null || echo 0)" == "1" ]] \
  || fail "16.1 Site 1a expected mk_count=1, got $(cat -- "$mk_state" 2>/dev/null || echo 0)"
[[ "$(tail -n 1 -- "$mk_tpl_log" 2>/dev/null || true)" == "$mk_home/.cache/slopops-ci.XXXXXX" ]] \
  || fail "16.1 Site 1a unexpected mktemp tpl: $(cat -- "$mk_tpl_log")"
grep -Fq 'Refusing TMPDIR overlapping repository directory' "$err_f" \
  || fail "16.1 Site 1a unexpected stderr: $(cat -- "$err_f")"
[[ -f "$s1_repo/keep-repo.txt" ]] || fail "16.1 Site 1a destroyed nested REPO_DIR!"
[[ "$(ls -A "$mk_home/.cache")" == "slopops-ci.wrap" ]] \
  || fail "16.1 Site 1a leaked cache entries: $(ls -A "$mk_home/.cache")"
safe_rm_dir "$s1_wrap"
[[ -z "$(ls -A "$mk_home/.cache")" ]] || fail "16.1 Site 1a cache not empty after wrapper removal"

# Site 1b: CI_TMPDIR exact-equality overlap (_mk_dir == REPO_DIR).
s1_eq="$mk_home/.cache/slopops-ci.eq01"
populate_stub_repo "$s1_eq"
rm -f -- "$s1_eq/tests/test-ci-local.sh"
printf 'KEEP_SITE1_EQ\n' > "$s1_eq/keep-repo.txt"
init_git_fixture "$s1_eq"
rm -f -- "$mk_state" "$mk_tpl_log"
rc=0
_adv_run_timed none 20 "$d16" "$out_f" "$err_f" \
  "HOME=$mk_home" "PATH=$mk_bin" \
  "FLEET_CI_REPO_DIR=$s1_eq" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
  "G16_MK_STATE=$mk_state" "G16_MK_TPL_LOG=$mk_tpl_log" \
  "G16_MK_TARGET_CALL=1" "G16_MK_RET=$s1_eq" \
  -- "$REAL_BASH" -- "$CI_LOCAL" --skip-gitleaks || rc=$?
(( rc != 124 && rc == 1 )) || fail "16.1 Site 1b CI_TMPDIR exact-equality expected rc=1, got $rc err=$(cat -- "$err_f")"
grep -Fq 'Refusing TMPDIR overlapping repository directory' "$err_f" \
  || fail "16.1 Site 1b unexpected stderr: $(cat -- "$err_f")"
[[ -f "$s1_eq/keep-repo.txt" ]] || fail "16.1 Site 1b destroyed REPO_DIR!"
safe_rm_dir "$s1_eq"
[[ -z "$(ls -A "$mk_home/.cache")" ]] || fail "16.1 Site 1b cache not empty after removal"

# Site 2a: CI_WORK (adopted TMPDIR inside HOME, call 1) ancestor overlap.
s2_wrap="$mk_adopted/slopops-work.wrap"
s2_repo="$s2_wrap/repo"
mkdir -p -m 700 -- "$s2_wrap"
populate_stub_repo "$s2_repo"
rm -f -- "$s2_repo/tests/test-ci-local.sh"
printf 'KEEP_SITE2_REPO\n' > "$s2_repo/keep-repo.txt"
init_git_fixture "$s2_repo"
rm -f -- "$mk_state" "$mk_tpl_log"
rc=0
_adv_run_timed none 20 "$d16" "$out_f" "$err_f" \
  "HOME=$mk_home" "TMPDIR=$mk_adopted" "PATH=$mk_bin" \
  "FLEET_CI_REPO_DIR=$s2_repo" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
  "G16_MK_STATE=$mk_state" "G16_MK_TPL_LOG=$mk_tpl_log" \
  "G16_MK_TARGET_CALL=1" "G16_MK_RET=$s2_wrap" \
  -- "$REAL_BASH" -- "$CI_LOCAL" --skip-gitleaks || rc=$?
(( rc != 124 && rc == 1 )) || fail "16.1 Site 2a CI_WORK ancestor overlap expected rc=1, got $rc err=$(cat -- "$err_f")"
[[ "$(cat -- "$mk_state" 2>/dev/null || echo 0)" == "1" ]] \
  || fail "16.1 Site 2a expected mk_count=1, got $(cat -- "$mk_state" 2>/dev/null || echo 0)"
[[ "$(tail -n 1 -- "$mk_tpl_log" 2>/dev/null || true)" == "$mk_adopted/slopops-work.XXXXXX" ]] \
  || fail "16.1 Site 2a unexpected mktemp tpl: $(cat -- "$mk_tpl_log")"
grep -Fq 'Refusing CI work directory overlapping repository directory' "$err_f" \
  || fail "16.1 Site 2a unexpected stderr: $(cat -- "$err_f")"
[[ -f "$s2_repo/keep-repo.txt" ]] || fail "16.1 Site 2a destroyed nested REPO_DIR!"
[[ -f "$mk_adopted/keep.txt" ]] || fail "16.1 Site 2a destroyed adopted TMPDIR keep file!"
safe_rm_dir "$s2_wrap"
[[ "$(ls -A "$mk_adopted")" == "keep.txt" ]] || fail "16.1 Site 2a leaked in adopted TMPDIR: $(ls -A "$mk_adopted")"

# Site 2b: CI_WORK exact-equality overlap (_mk_dir == REPO_DIR).
s2_eq="$mk_adopted/slopops-work.eq01"
populate_stub_repo "$s2_eq"
rm -f -- "$s2_eq/tests/test-ci-local.sh"
printf 'KEEP_SITE2_EQ\n' > "$s2_eq/keep-repo.txt"
init_git_fixture "$s2_eq"
rm -f -- "$mk_state" "$mk_tpl_log"
rc=0
_adv_run_timed none 20 "$d16" "$out_f" "$err_f" \
  "HOME=$mk_home" "TMPDIR=$mk_adopted" "PATH=$mk_bin" \
  "FLEET_CI_REPO_DIR=$s2_eq" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
  "G16_MK_STATE=$mk_state" "G16_MK_TPL_LOG=$mk_tpl_log" \
  "G16_MK_TARGET_CALL=1" "G16_MK_RET=$s2_eq" \
  -- "$REAL_BASH" -- "$CI_LOCAL" --skip-gitleaks || rc=$?
(( rc != 124 && rc == 1 )) || fail "16.1 Site 2b CI_WORK exact-equality expected rc=1, got $rc err=$(cat -- "$err_f")"
grep -Fq 'Refusing CI work directory overlapping repository directory' "$err_f" \
  || fail "16.1 Site 2b unexpected stderr: $(cat -- "$err_f")"
[[ -f "$s2_eq/keep-repo.txt" ]] || fail "16.1 Site 2b destroyed REPO_DIR!"
safe_rm_dir "$s2_eq"
[[ "$(ls -A "$mk_adopted")" == "keep.txt" ]] || fail "16.1 Site 2b leaked in adopted TMPDIR: $(ls -A "$mk_adopted")"

# Site 3: UNITTEST_TMPDIR (/tmp/so-u.XXXXXX, <=32B, call 2 under >40B adopted TMPDIR) ancestor overlap.
# Uses collision-free mktemp -d /tmp/so-u.XXXXXX (16B) inside a signal-trapped subshell so it never
# collides with concurrent workers or leaks into Group 9's /tmp/so-u.* diff.
(
  set -euo pipefail
  s3_wrap="$("$REAL_MKTEMP" -d -- "/tmp/so-u.XXXXXX")"
  cleanup_s3_ov() {
    trap '' INT TERM HUP
    set +e
    safe_rm_dir "$s3_wrap"
  }
  trap cleanup_s3_ov EXIT
  trap 'cleanup_s3_ov; exit 130' INT
  trap 'cleanup_s3_ov; exit 143' TERM
  trap 'cleanup_s3_ov; exit 129' HUP

  s3_repo="$s3_wrap/repo"
  populate_stub_repo "$s3_repo"
  rm -f -- "$s3_repo/tests/test-ci-local.sh"
  printf 'KEEP_SITE3_REPO\n' > "$s3_repo/keep-repo.txt"
  init_git_fixture "$s3_repo"
  rm -f -- "$mk_state" "$mk_tpl_log"
  rc=0
  _adv_run_timed none 25 "$d16" "$out_f" "$err_f" \
    "HOME=$mk_home" "TMPDIR=$mk_long_adopted" "PATH=$mk_bin" \
    "FLEET_CI_REPO_DIR=$s3_repo" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
    "G16_MK_STATE=$mk_state" "G16_MK_TPL_LOG=$mk_tpl_log" \
    "G16_MK_TARGET_CALL=2" "G16_MK_RET=$s3_wrap" \
    -- "$REAL_BASH" -- "$CI_LOCAL" --skip-gitleaks || rc=$?
  (( rc != 124 && rc == 1 )) || fail "16.1 Site 3 UNITTEST_TMPDIR overlap expected rc=1, got $rc err=$(cat -- "$err_f")"
  [[ "$(cat -- "$mk_state" 2>/dev/null || echo 0)" == "2" ]] \
    || fail "16.1 Site 3 expected mk_count=2, got $(cat -- "$mk_state" 2>/dev/null || echo 0)"
  [[ "$(tail -n 1 -- "$mk_tpl_log" 2>/dev/null || true)" == "/tmp/so-u.XXXXXX" ]] \
    || fail "16.1 Site 3 unexpected mktemp tpl: $(cat -- "$mk_tpl_log")"
  grep -Fq 'Refusing unittest TMPDIR overlapping repository directory' "$err_f" \
    || fail "16.1 Site 3 unexpected stderr: $(cat -- "$err_f")"
  [[ -f "$s3_repo/keep-repo.txt" ]] || fail "16.1 Site 3 destroyed nested REPO_DIR!"
  [[ "$(ls -A "$mk_long_adopted")" == "keep.txt" ]] \
    || fail "16.1 Site 3 leaked Call-1 CI_WORK in long adopted TMPDIR: $(ls -A "$mk_long_adopted")"
)

# Call-2 unset-TMPDIR repo-return protection: hostile mktemp returns $FX_REPO on call 2;
# direct-child guard must fail closed without touching $FX_REPO and cleanup() must delete Call-1 CI_TMPDIR.
rm -f -- "$mk_state" "$mk_tpl_log"
rc=0
_adv_run_timed none 20 "$d16" "$out_f" "$err_f" \
  "HOME=$mk_home" "PATH=$mk_bin" \
  "FLEET_CI_REPO_DIR=$FX_REPO" "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
  "G16_MK_STATE=$mk_state" "G16_MK_TPL_LOG=$mk_tpl_log" \
  "G16_MK_TARGET_CALL=2" "G16_MK_RET=$FX_REPO" \
  -- "$REAL_BASH" -- "$CI_LOCAL" --skip-gitleaks || rc=$?
(( rc != 124 && rc == 1 )) || fail "16.1 Call-2 repo-return expected rc=1, got $rc err=$(cat -- "$err_f")"
[[ "$(cat -- "$mk_state" 2>/dev/null || echo 0)" == "2" ]] \
  || fail "16.1 Call-2 repo-return expected mk_count=2, got $(cat -- "$mk_state" 2>/dev/null || echo 0)"
grep -Fq 'Failed to create private work directory' "$err_f" \
  || fail "16.1 Call-2 repo-return unexpected stderr: $(cat -- "$err_f")"
[[ -f "$FX_REPO/manifest.json" && -f "$FX_REPO/Ops.qml" ]] || fail "16.1 Call-2 repo-return destroyed FX_REPO!"
[[ -z "$(ls -A "$mk_home/.cache")" ]] || fail "16.1 Call-2 repo-return leaked Call-1 CI_TMPDIR: $(ls -A "$mk_home/.cache")"

# 16.2 Non-vacuous runtime error-path umask restoration probe across verbatim extracted Site 1 (CI_TMPDIR),
#      Site 2 (CI_WORK, all 4 error branches + happy path), and Site 3 (UNITTEST_TMPDIR, all 5 error branches
#      + happy path with <=32B SUN_LEN). Proves umask 077 WAS active during mktemp (MK=0077) and restored
#      to caller umask 0022 (EXIT=0022) on every branch.
umask_probe_dir="$d16/g16-umask"
umask_probe_sh="$d16/g16-umask-probe.sh"
umask_inside_log="$d16/g16-umask.inside"
umask_exit_log="$d16/g16-umask.exit"
umask_created_log="$d16/g16-umask.created"
umask_mk_stub="$d16/g16-umask-mktemp"
mkdir -p -m 700 -- "$umask_probe_dir/cache" "$umask_probe_dir/base"
cat > "$umask_mk_stub" <<EOF
#!${REAL_BASH}
set -euo pipefail
"${REAL_PRINTF}" 'MK=%s\n' "\$(umask)" >> "\$PROBE_INSIDE_LOG"
case "\${PROBE_MK_MODE:-real}" in
  fail) exit 1 ;;
  ret) "${REAL_PRINTF}" '%s\n' "\$PROBE_MK_RET"; exit 0 ;;
  *)
    _created="\$("${REAL_MKTEMP}" "\$@")"
    if [[ -n "\${PROBE_CREATED_LOG:-}" ]]; then
      "${REAL_PRINTF}" '%s\n' "\$_created" > "\$PROBE_CREATED_LOG"
    fi
    "${REAL_PRINTF}" '%s\n' "\$_created"
    ;;
esac
EOF
chmod 0755 -- "$umask_mk_stub"

"$REAL_PYTHON3" -I -B - "$CI_LOCAL" "$umask_probe_sh" "$REAL_BASH" <<'PY'
import re
import sys

ci_local, out_path, real_bash = sys.argv[1:4]
text = open(ci_local, encoding="utf-8").read()
lines = text.splitlines()

m_bl = re.search(r"^byte_len\(\)\s*\{.*?^\}", text, re.M | re.S)
assert m_bl, "byte_len() not found"
byte_len_fn = m_bl.group(0)

# Site 1: old_umask="$(umask)" ... BASE_TMPDIR="$CI_TMPDIR"
s1_idx = next(i for i, l in enumerate(lines) if '"$cache_canon/slopops-ci.XXXXXX"' in l)
s1_start = next(i for i in range(s1_idx, -1, -1) if 'old_umask="$(umask)"' in lines[i])
s1_end = next(i for i in range(s1_idx, len(lines)) if 'BASE_TMPDIR="$CI_TMPDIR"' in lines[i])
site1_code = "\n".join(lines[s1_start : s1_end + 1])

# Site 2: old_umask="$(umask)" ... final `umask "$old_umask"` right before `export TMPDIR=`
s2_idx = next(i for i, l in enumerate(lines) if '"$BASE_TMPDIR/slopops-work.XXXXXX"' in l)
s2_start = next(i for i in range(s2_idx, -1, -1) if 'old_umask="$(umask)"' in lines[i])
s2_end = next(i for i in range(s2_idx, len(lines)) if 'export TMPDIR="$CI_WORK/tmp"' in lines[i]) - 1
while s2_end > s2_start and not lines[s2_end].strip():
    s2_end -= 1
assert lines[s2_end].strip() == 'umask "$old_umask"', f"unexpected Site 2 end line: {lines[s2_end]!r}"
site2_code = "\n".join(lines[s2_start : s2_end + 1])

# Site 3: old_umask="$(umask)" ... unittest_tmp="$UNITTEST_TMPDIR"
s3_idx = next(i for i, l in enumerate(lines) if '"$sys_tmp_canon/so-u.XXXXXX"' in l)
s3_start = next(i for i in range(s3_idx, -1, -1) if 'old_umask="$(umask)"' in lines[i])
s3_end = next(i for i in range(s3_idx, len(lines)) if 'unittest_tmp="$UNITTEST_TMPDIR"' in lines[i])
site3_code = "\n".join(lines[s3_start : s3_end + 1])

script = f"""#!{real_bash}
set -euo pipefail
umask 0022
_record_exit_umask() {{
  local _rc=$?
  printf 'EXIT=%s\\n' "$(umask)" > "$PROBE_EXIT_LOG"
  return "$_rc"
}}
trap _record_exit_umask EXIT
die() {{
  printf 'ERROR [ci-local]: %s\\n' "$*" >&2 || true
  exit 1
}}
{byte_len_fn}
validate_dir_py() {{
  printf 'PY=%s\\n' "$(umask)" >> "$PROBE_INSIDE_LOG"
  case "${{PROBE_PY_MODE:-echo}}" in
    rc7) return 7 ;;
    mismatch) printf '%s' "/nonexistent/mismatch-canon"; return 0 ;;
    *) printf '%s' "$2"; return 0 ;;
  esac
}}
MKTEMP_BIN="$PROBE_MK_STUB"
REPO_DIR="$PROBE_REPO_DIR"
cache_canon="$PROBE_CACHE_CANON"
BASE_TMPDIR="$PROBE_BASE_TMPDIR"
sys_tmp_canon="$PROBE_SYS_TMP_CANON"
CI_TMPDIR=""
CI_WORK=""
UNITTEST_TMPDIR=""
PYCACHE_DIR=""
EMPTY_IGNORE=""
unittest_tmp=""
case "$1" in
  site1)
{site1_code}
    ;;
  site2)
{site2_code}
    ;;
  site3)
{site3_code}
    ;;
  *) exit 2 ;;
esac
"""
with open(out_path, "w", encoding="utf-8") as fp:
    fp.write(script)
PY
chmod 0755 -- "$umask_probe_sh"

u_s1_ov="$umask_probe_dir/cache/slopops-ci.ov01"
u_s1_repo="$u_s1_ov/repo"
u_s2_ov="$umask_probe_dir/base/slopops-work.ov01"
u_s2_repo="$u_s2_ov/repo"
mkdir -p -m 700 -- "$u_s1_repo" "$u_s2_repo"

run_umask_case() {
  local label="$1" site="$2" mk_mode="$3" mk_ret="$4" py_mode="$5" repo_arg="$6" want_rc="$7" want_err="$8" want_py_umask="$9"
  rm -f -- "$umask_inside_log" "$umask_exit_log" "$umask_created_log"
  local u_rc=0
  _adv_run_timed none 15 "$d16" "$out_f" "$err_f" \
    "PATH=/usr/bin:/bin" \
    "PROBE_INSIDE_LOG=$umask_inside_log" \
    "PROBE_EXIT_LOG=$umask_exit_log" \
    "PROBE_CREATED_LOG=$umask_created_log" \
    "PROBE_MK_STUB=$umask_mk_stub" \
    "PROBE_MK_MODE=$mk_mode" \
    "PROBE_MK_RET=$mk_ret" \
    "PROBE_PY_MODE=$py_mode" \
    "PROBE_REPO_DIR=$repo_arg" \
    "PROBE_CACHE_CANON=$umask_probe_dir/cache" \
    "PROBE_BASE_TMPDIR=$umask_probe_dir/base" \
    "PROBE_SYS_TMP_CANON=/tmp" \
    -- "$REAL_BASH" -- "$umask_probe_sh" "$site" || u_rc=$?
  (( u_rc != 124 && u_rc == want_rc )) || fail "16.2 ($label) expected rc=$want_rc, got $u_rc err=$(cat -- "$err_f")"
  grep -Fxq 'MK=0077' "$umask_inside_log" \
    || fail "16.2 ($label) vacuous: umask 077 was NOT active during mktemp: $(cat -- "$umask_inside_log" 2>/dev/null || true)"
  if [[ -n "$want_py_umask" ]]; then
    grep -Fxq "PY=$want_py_umask" "$umask_inside_log" \
      || fail "16.2 ($label) expected PY=$want_py_umask in validate_dir_py: $(cat -- "$umask_inside_log" 2>/dev/null || true)"
  fi
  grep -Fxq 'EXIT=0022' "$umask_exit_log" \
    || fail "16.2 ($label) failed to restore caller umask 0022 on exit: $(cat -- "$umask_exit_log" 2>/dev/null || true)"
  if [[ -n "$want_err" ]]; then
    grep -Fq "$want_err" "$err_f" || fail "16.2 ($label) expected stderr '$want_err', got: $(cat -- "$err_f")"
  fi
}

# Site 1 (CI_TMPDIR): umask restored immediately after mktemp (validate_dir_py sees 0022)
run_umask_case "site1-mkfail"   site1 fail ""         echo     "$FX_REPO"   1 "Failed to create private temporary directory" ""
run_umask_case "site1-pyrc7"    site1 ret  "$u_s1_ov" rc7      "$FX_REPO"   7 "" "0022"
run_umask_case "site1-mismatch" site1 ret  "$u_s1_ov" mismatch "$FX_REPO"   1 "Failed to validate private temporary directory" "0022"
run_umask_case "site1-overlap"  site1 ret  "$u_s1_ov" echo     "$u_s1_repo" 1 "Refusing TMPDIR overlapping repository directory" "0022"
run_umask_case "site1-happy"    site1 real ""         echo     "$FX_REPO"   0 "" "0022"
happy_s1="$(cat -- "$umask_created_log" 2>/dev/null || true)"
[[ -n "$happy_s1" && -d "$happy_s1" && "$(stat -c '%a' -- "$happy_s1")" == "700" ]] \
  || fail "16.2 site1-happy expected 700 dir, got '${happy_s1}'"

# Site 2 (CI_WORK): umask 077 stays active across validate_dir_py (PY=0077) and restores 0022 on ALL 4 error branches + happy path
run_umask_case "site2-mkfail"   site2 fail ""         echo     "$FX_REPO"   1 "Failed to create private work directory" ""
run_umask_case "site2-pyrc7"    site2 ret  "$u_s2_ov" rc7      "$FX_REPO"   7 "" "0077"
run_umask_case "site2-mismatch" site2 ret  "$u_s2_ov" mismatch "$FX_REPO"   1 "Failed to validate private work directory" "0077"
run_umask_case "site2-overlap"  site2 ret  "$u_s2_ov" echo     "$u_s2_repo" 1 "Refusing CI work directory overlapping repository directory" "0077"
run_umask_case "site2-happy"    site2 real ""         echo     "$FX_REPO"   0 "" "0077"
happy_work="$(cat -- "$umask_created_log" 2>/dev/null || true)"
[[ -n "$happy_work" && -f "$happy_work/empty.gitleaksignore" ]] || fail "16.2 site2-happy did not create EMPTY_IGNORE"
[[ "$(stat -c '%a' -- "$happy_work/empty.gitleaksignore")" == "600" ]] \
  || fail "16.2 site2-happy EMPTY_IGNORE mode expected 600, got $(stat -c '%a' -- "$happy_work/empty.gitleaksignore")"
[[ "$(stat -c '%a' -- "$happy_work/tmp")" == "700" ]] \
  || fail "16.2 site2-happy CI_WORK/tmp mode expected 700, got $(stat -c '%a' -- "$happy_work/tmp")"

# Site 3 (UNITTEST_TMPDIR under /tmp with <=32B SUN_LEN): signal-trapped subshell cleans ONLY exact paths it created.
(
  set -euo pipefail
  u_s3_ov="$("$REAL_MKTEMP" -d -- "/tmp/so-u.XXXXXX")"
  u_s3_repo="$u_s3_ov/r"
  u_s3_long="/tmp/so-u.u16p${BASHPID}01234567890123456789"
  u_s3_happy=""
  cleanup_s3_umask() {
    trap '' INT TERM HUP
    set +e
    local _p=""
    if [[ -n "$u_s3_happy" ]]; then
      safe_rm_dir "$u_s3_happy"
    elif [[ -f "$umask_created_log" ]]; then
      _p="$(cat -- "$umask_created_log" 2>/dev/null || true)"
      [[ "$_p" == /tmp/so-u.* ]] && safe_rm_dir "$_p"
    fi
    safe_rm_dir "$u_s3_ov"
    safe_rm_dir "$u_s3_long"
  }
  trap cleanup_s3_umask EXIT
  trap 'cleanup_s3_umask; exit 130' INT
  trap 'cleanup_s3_umask; exit 143' TERM
  trap 'cleanup_s3_umask; exit 129' HUP

  mkdir -p -m 700 -- "$u_s3_repo" "$u_s3_long"
  run_umask_case "site3-mkfail"   site3 fail ""          echo     "$FX_REPO"   1 "Failed to create private unittest temporary directory" ""
  run_umask_case "site3-overlong" site3 ret  "$u_s3_long" echo    "$FX_REPO"   1 "Refusing overlong private unittest temporary directory" ""
  run_umask_case "site3-pyrc7"    site3 ret  "$u_s3_ov"  rc7      "$FX_REPO"   7 "" "0022"
  run_umask_case "site3-mismatch" site3 ret  "$u_s3_ov"  mismatch "$FX_REPO"   1 "Failed to validate private unittest temporary directory" "0022"
  run_umask_case "site3-overlap"  site3 ret  "$u_s3_ov"  echo     "$u_s3_repo" 1 "Refusing unittest TMPDIR overlapping repository directory" "0022"
  run_umask_case "site3-happy"    site3 real ""          echo     "$FX_REPO"   0 "" "0022"
  u_s3_happy="$(cat -- "$umask_created_log" 2>/dev/null || true)"
  [[ -n "$u_s3_happy" && "$u_s3_happy" == /tmp/so-u.* && -d "$u_s3_happy" ]] \
    || fail "16.2 site3-happy did not log valid /tmp/so-u.* dir: '${u_s3_happy}'"
  (( ${#u_s3_happy} <= 32 )) || fail "16.2 site3-happy exceeded 32B: '${u_s3_happy}'"
  [[ "$(stat -c '%a' -- "$u_s3_happy")" == "700" ]] \
    || fail "16.2 site3-happy mode expected 700, got $(stat -c '%a' -- "$u_s3_happy")"
)

safe_rm_dir "$umask_probe_dir"
rm -f -- "$umask_probe_sh" "$umask_inside_log" "$umask_exit_log" "$umask_created_log" "$umask_mk_stub"

# 16.3 Non-vacuous early GIT_BIN /*/* validation in verbatim extracted detect_git_repo() +
#      defense-in-depth run_gitleaks_git() spy controls.
spy_git_dir="$d16/g16-spy-git-bin"
spy_git_log="$d16/g16-spy-git.log"
mkdir -p -m 700 -- "$spy_git_dir"
cat > "$spy_git_dir/git" <<EOF
#!${REAL_BASH}
"${REAL_PRINTF}" 'SPY_GIT_HIT %s\n' "\$*" >> "${spy_git_log}"
"${REAL_PRINTF}" '%s\n' "${FX_REPO}"
exit 0
EOF
chmod 0755 -- "$spy_git_dir/git"
cp -- "$spy_git_dir/git" "$FX_REPO/spy-git"
chmod 0755 -- "$FX_REPO/spy-git"

detect_probe="$d16/g16-detect-git-probe.sh"
{
  printf '#!%s\nset -euo pipefail\n' "$REAL_BASH"
  "$REAL_PYTHON3" -I -B - "$CI_LOCAL" <<'PY'
import re, sys
txt = open(sys.argv[1], encoding="utf-8").read()
for fn in ("die", "validate_dir_py", "detect_git_repo"):
    m = re.search(rf"^{fn}\(\)\s*\{{.*?^\}}", txt, re.M | re.S)
    assert m, f"{fn}() not found"
    sys.stdout.write(m.group(0) + "\n")
PY
  cat <<'EOF'
PYTHON3_BIN="$PROBE_PYTHON_BIN"
REPO_DIR="$PROBE_REPO_DIR"
resolve_nonshim() {
  [[ "${1:-}" == "git" ]] || return 1
  printf '%s' "$PROBE_GIT_RETURN"
}
cd -- "$REPO_DIR"
detect_git_repo
printf 'IN_GIT_REPO=%d GIT_BIN=%s\n' "$IN_GIT_REPO" "$GIT_BIN"
EOF
} > "$detect_probe"
chmod 0755 -- "$detect_probe"

for bad_git in "/git" "git" "./spy-git" "" "/"; do
  rm -f -- "$spy_git_log"
  rc=0
  _adv_run_timed none 15 "$FX_REPO" "$out_f" "$err_f" \
    "PATH=$spy_git_dir:/usr/bin:/bin" \
    "PROBE_PYTHON_BIN=$REAL_PYTHON3" \
    "PROBE_REPO_DIR=$FX_REPO" \
    "PROBE_GIT_RETURN=$bad_git" \
    -- "$REAL_BASH" -- "$detect_probe" || rc=$?
  (( rc != 124 && rc == 1 )) || fail "16.3 detect_git_repo bad GIT_BIN='$bad_git' expected rc=1, got $rc out=$(cat -- "$out_f") err=$(cat -- "$err_f")"
  grep -Fq "Invalid GIT_BIN path: $bad_git" "$err_f" \
    || fail "16.3 detect_git_repo bad GIT_BIN='$bad_git' unexpected stderr: $(cat -- "$err_f")"
  if grep -Fq "Failed to inspect git repository" "$err_f"; then
    fail "16.3 detect_git_repo bad GIT_BIN='$bad_git' reached git rev-parse instead of failing early!"
  fi
  [[ ! -s "$spy_git_log" ]] || fail "16.3 detect_git_repo bad GIT_BIN='$bad_git' executed spy git: $(cat -- "$spy_git_log")"
done
rm -f -- "$FX_REPO/spy-git" "$spy_git_log"

rc=0
_adv_run_timed none 15 "$FX_REPO" "$out_f" "$err_f" \
  "PATH=$spy_git_dir:/usr/bin:/bin" \
  "PROBE_PYTHON_BIN=$REAL_PYTHON3" \
  "PROBE_REPO_DIR=$FX_REPO" \
  "PROBE_GIT_RETURN=$REAL_GIT" \
  -- "$REAL_BASH" -- "$detect_probe" || rc=$?
(( rc != 124 && rc == 0 )) || fail "16.3 detect_git_repo positive control GIT_BIN='$REAL_GIT' failed (rc=$rc) err=$(cat -- "$err_f")"
grep -Fxq "IN_GIT_REPO=1 GIT_BIN=$REAL_GIT" "$out_f" \
  || fail "16.3 detect_git_repo positive control unexpected stdout: $(cat -- "$out_f")"
[[ ! -s "$spy_git_log" ]] || fail "16.3 detect_git_repo positive control unexpectedly executed spy git"

# Defense-in-depth run_gitleaks_git() spy control
rgg_work="$d16/g16-rgg-work"
rgg_spy="$d16/g16-rgg-spy-gitleaks"
rgg_log="$d16/g16-rgg-spy.log"
rgg_probe="$d16/g16-rgg-probe.sh"
mkdir -p -m 700 -- "$rgg_work/tmp"
: > "$rgg_work/empty.gitleaksignore"
cat > "$rgg_spy" <<EOF
#!${REAL_BASH}
"${REAL_PRINTF}" 'PATH=%s CFG=%s TOML=%s ARGS=%s\n' \
  "\${PATH:-}" "\${GITLEAKS_CONFIG-UNSET}" "\${GITLEAKS_CONFIG_TOML-UNSET}" "\$*" >> "${rgg_log}"
exit 0
EOF
chmod 0755 -- "$rgg_spy"
{
  printf '#!%s\nset -euo pipefail\n' "$REAL_BASH"
  "$REAL_PYTHON3" -I -B - "$CI_LOCAL" <<'PY'
import re, sys
txt = open(sys.argv[1], encoding="utf-8").read()
for fn in ("die", "run_gitleaks_git"):
    m = re.search(rf"^{fn}\(\)\s*\{{.*?^\}}", txt, re.M | re.S)
    assert m, f"{fn}() not found"
    sys.stdout.write(m.group(0) + "\n")
PY
  cat <<EOF
ENV_BIN="${FX_BIN}/env"
CI_WORK="${rgg_work}"
EMPTY_IGNORE="${rgg_work}/empty.gitleaksignore"
GITLEAKS_BIN="${rgg_spy}"
GIT_BIN="\$PROBE_GIT_BIN"
run_gitleaks_git --staged
EOF
} > "$rgg_probe"
chmod 0755 -- "$rgg_probe"

for bad_git in "/git" "git" "./spy-git" "" "/"; do
  rm -f -- "$rgg_log"
  rc=0
  _adv_run_timed none 15 "$d16" "$out_f" "$err_f" \
    "PATH=/usr/bin:/bin" "PROBE_GIT_BIN=$bad_git" \
    -- "$REAL_BASH" -- "$rgg_probe" || rc=$?
  (( rc != 124 && rc == 1 )) || fail "16.3 run_gitleaks_git bad GIT_BIN='$bad_git' expected rc=1, got $rc"
  grep -Fq "Invalid GIT_BIN path: $bad_git" "$err_f" \
    || fail "16.3 run_gitleaks_git bad GIT_BIN='$bad_git' unexpected stderr: $(cat -- "$err_f")"
  [[ ! -s "$rgg_log" ]] || fail "16.3 run_gitleaks_git bad GIT_BIN='$bad_git' invoked spy gitleaks!"
done

rm -f -- "$rgg_log"
rc=0
_adv_run_timed none 15 "$d16" "$out_f" "$err_f" \
  "PATH=/usr/bin:/bin" "PROBE_GIT_BIN=$FX_BIN/git" \
  "GITLEAKS_CONFIG=/bad/gitleaks.toml" "GITLEAKS_CONFIG_TOML=/bad/toml" \
  -- "$REAL_BASH" -- "$rgg_probe" || rc=$?
(( rc != 124 && rc == 0 )) || fail "16.3 run_gitleaks_git valid GIT_BIN failed (rc=$rc) err=$(cat -- "$err_f")"
[[ -s "$rgg_log" ]] || fail "16.3 run_gitleaks_git valid GIT_BIN did not invoke spy gitleaks"
grep -Fq "PATH=${FX_BIN}:" "$rgg_log" \
  || fail "16.3 run_gitleaks_git did not prepend GIT_BIN dir to PATH: $(cat -- "$rgg_log")"
grep -Fq "CFG=UNSET TOML=UNSET" "$rgg_log" \
  || fail "16.3 run_gitleaks_git did not scrub GITLEAKS_CONFIG*: $(cat -- "$rgg_log")"

[[ -z "$(ls -A "$mk_home/.cache")" ]] || fail "16.3 leaked in mk_home/.cache: $(ls -A "$mk_home/.cache")"
[[ "$(ls -A "$mk_adopted")" == "keep.txt" ]] || fail "16.3 leaked in mk_adopted: $(ls -A "$mk_adopted")"
[[ "$(ls -A "$mk_long_adopted")" == "keep.txt" ]] || fail "16.3 leaked in mk_long_adopted: $(ls -A "$mk_long_adopted")"
pass "bidirectional _mk_dir repo-overlap (all 3 sites + exact-eq + Call-2 repo protection), all-3-site runtime error-path umask restoration, and early GIT_BIN /*/* + run_gitleaks_git() spy controls"
}

# 17. All-7-block (+ run_unittests worker_code) 5-mode warnings.showwarning direct-FD-2 CPython 120 matrix
#     (positive controls, epipe, rdonly_fd2, closed_fd2, open_fd2, and explicit file=io.StringIO() passthrough)
group_17() {
local FX_DIR FX_HOME FX_TMP FX_BIN FX_REPO
local d17 out_f err_f warn_driver rc

d17="$TEST_ROOT/sec17-warn-matrix"
out_f="$d17/g17.out"
err_f="$d17/g17.err"
warn_driver="$d17/sec17-warn-driver.py"
mkdir -p -m 700 -- "$d17"

cat > "$warn_driver" <<'PY'
import ast
import os
import re
import signal
import subprocess
import sys

py_bin, ci_local = sys.argv[1], sys.argv[2]
active_proc = None


def _kill_active():
    global active_proc
    if active_proc is not None and active_proc.poll() is None:
        try:
            os.killpg(active_proc.pid, signal.SIGTERM)
        except OSError:
            pass
        try:
            active_proc.wait(timeout=2)
        except subprocess.TimeoutExpired:
            try:
                os.killpg(active_proc.pid, signal.SIGKILL)
            except OSError:
                pass
            try:
                active_proc.wait(timeout=2)
            except subprocess.TimeoutExpired:
                pass
        active_proc = None


def _on_sig(signum, _frame):
    _kill_active()
    raise SystemExit(128 + signum)


for _sig in (signal.SIGTERM, signal.SIGINT, signal.SIGHUP):
    signal.signal(_sig, _on_sig)


def fail(msg):
    sys.stderr.write(f"17 failure: {msg}\n")
    sys.exit(1)


def extract_blocks(path):
    text = open(path, encoding="utf-8").read()
    blocks = []
    for m in re.finditer(r"<<'PY'[^\n]*\n(.*?)\nPY(?=\n|\Z)", text, re.S):
        blocks.append((m.start(), "PY", m.group(1)))
    for m in re.finditer(r'"\$PYTHON3_BIN"\s+-I\s+-B\s+-c(?:\s*\\\n)?\s+\'(.*?)\'', text, re.S):
        blocks.append((m.start(), "-c", m.group(1)))
    blocks.sort(key=lambda item: item[0])
    inv_count = len(re.findall(r'"\$PYTHON3_BIN"\s+-I\s+-B\b', text))
    if len(blocks) != 7 or len(blocks) != inv_count:
        fail(f"extracted {len(blocks)} blocks, expected 7, PYTHON3_BIN invocations={inv_count}")
    if any(tag == "-c" for _, tag, _ in blocks):
        fail("unexpected -I -B -c inline Python invocation in scripts/ci-local.sh")
    return [(tag, body) for _, tag, body in blocks]


def extract_worker_code(block7):
    tree = ast.parse(block7, filename="ci-local.sh#py7")
    for node in ast.walk(tree):
        if isinstance(node, ast.Assign):
            for tgt in node.targets:
                if isinstance(tgt, ast.Name) and tgt.id == "worker_code":
                    val = ast.literal_eval(node.value)
                    if isinstance(val, str):
                        return val
    fail("could not extract worker_code literal from block #7 (run_unittests)")


def run_py(code, mode):
    global active_proc
    r_fd = w_fd = rdonly_fd = -1
    stderr_arg = subprocess.PIPE
    preexec = None
    if mode == "epipe":
        r_fd, w_fd = os.pipe()
        os.close(r_fd)
        r_fd = -1
        stderr_arg = w_fd

        def _pre():
            signal.signal(signal.SIGPIPE, signal.SIG_IGN)

        preexec = _pre
    elif mode == "rdonly_fd2":
        rdonly_fd = os.open("/dev/null", os.O_RDONLY)
        stderr_arg = rdonly_fd
    elif mode == "closed_fd2":
        stderr_arg = None

        def _pre():
            try:
                os.close(2)
            except OSError:
                pass

        preexec = _pre
    elif mode == "open_fd2":
        stderr_arg = subprocess.PIPE
    else:
        fail(f"unknown mode: {mode}")

    try:
        proc = subprocess.Popen(
            [py_bin, "-I", "-B", "-c", code],
            env={"PATH": "/usr/bin:/bin"},
            stdin=subprocess.DEVNULL,
            stdout=subprocess.PIPE,
            stderr=stderr_arg,
            close_fds=True,
            start_new_session=True,
            preexec_fn=preexec,
        )
        active_proc = proc
        if w_fd >= 0:
            os.close(w_fd)
            w_fd = -1
        if rdonly_fd >= 0:
            os.close(rdonly_fd)
            rdonly_fd = -1
        try:
            out, err = proc.communicate(timeout=10)
        except subprocess.TimeoutExpired:
            try:
                os.killpg(proc.pid, signal.SIGKILL)
            except OSError:
                pass
            proc.communicate(timeout=5)
            active_proc = None
            return 124, b"", b"TIMEOUT"
        active_proc = None
        rc = 128 - proc.returncode if proc.returncode < 0 else proc.returncode
        return rc, out or b"", err or b""
    finally:
        _kill_active()
        for fd in (r_fd, w_fd, rdonly_fd):
            if fd >= 0:
                try:
                    os.close(fd)
                except OSError:
                    pass


def exercise_hook(label, block, hook_marker):
    pos = block.find(hook_marker)
    if pos < 0:
        fail(f"{label}: missing '{hook_marker}'")
    preamble = block[: pos + len(hook_marker)] + "\n"
    if "sys.argv" in preamble:
        fail(f"{label}: sys.argv referenced before warnings.showwarning hook")

    warn_payload = (
        preamble
        + 'warnings.simplefilter("always")\n'
        + 'warnings.warn("slopops-ci-warn-probe", UserWarning)\n'
    )
    # Mode 1: EPIPE -> rc == 0 (never 120), zero stdout contamination
    rc, out, _ = run_py(warn_payload, "epipe")
    if rc != 0 or out != b"":
        fail(f"{label} (epipe) expected rc=0 & empty stdout, got rc={rc} out={out!r}")
    # Mode 2: O_RDONLY FD 2 -> rc == 0 (never 120), zero stdout contamination
    rc, out, _ = run_py(warn_payload, "rdonly_fd2")
    if rc != 0 or out != b"":
        fail(f"{label} (rdonly_fd2) expected rc=0 & empty stdout, got rc={rc} out={out!r}")
    # Mode 3: 2>&- (closed FD 2) -> rc == 0 (EBADF caught), zero stdout contamination
    rc, out, _ = run_py(warn_payload, "closed_fd2")
    if rc != 0 or out != b"":
        fail(f"{label} (closed_fd2) expected rc=0 & empty stdout, got rc={rc} out={out!r}")
    # Mode 4: open FD 2 -> rc == 0, empty stdout, and warning emitted on stderr
    rc, out, err = run_py(warn_payload, "open_fd2")
    if rc != 0 or out != b"" or b"slopops-ci-warn-probe" not in err:
        fail(f"{label} (open_fd2) expected rc=0, empty stdout & probe on stderr, got rc={rc} out={out!r} err={err!r}")
    # Mode 5: explicit file=io.StringIO() under BOTH open FD 2 (stderr == b"") and EPIPE (rc == 0)
    explicit_payload = (
        preamble
        + "import io as _io\n"
        + "_buf = _io.StringIO()\n"
        + 'warnings.showwarning("slopops-ci-explicit-probe", UserWarning, "probe.py", 1, file=_buf)\n'
        + 'assert "slopops-ci-explicit-probe" in _buf.getvalue(), f"missing explicit warning: {_buf.getvalue()!r}"\n'
    )
    rc, out, err = run_py(explicit_payload, "open_fd2")
    if rc != 0 or out != b"" or err != b"":
        fail(f"{label} (explicit/open_fd2) expected rc=0 & empty stdout/stderr, got rc={rc} out={out!r} err={err!r}")
    rc, out, _ = run_py(explicit_payload, "epipe")
    if rc != 0 or out != b"":
        fail(f"{label} (explicit/epipe) expected rc=0 & empty stdout, got rc={rc} out={out!r}")


# Positive controls: unhooked warnings.warn() MUST exit 120 under BOTH EPIPE and O_RDONLY FD 2.
pc_code = 'import warnings\nwarnings.simplefilter("always")\nwarnings.warn("unhooked-pc", UserWarning)\n'
for pc_mode in ("epipe", "rdonly_fd2"):
    rc, _, _ = run_py(pc_code, pc_mode)
    if rc != 120:
        fail(f"positive control ({pc_mode}) expected rc=120, got {rc}")

blocks = extract_blocks(ci_local)
for idx, (tag, block) in enumerate(blocks, 1):
    exercise_hook(f"block #{idx} ({tag})", block, "warnings.showwarning = _showwarning")

worker_src = extract_worker_code(blocks[6][1])
exercise_hook("block #7 embedded worker_code", worker_src, "warnings.showwarning = _sw")
PY

rc=0
_adv_run_timed none 90 "$d17" "$out_f" "$err_f" \
  "PATH=/usr/bin:/bin" \
  -- "$REAL_PYTHON3" -I -B -- "$warn_driver" "$REAL_PYTHON3" "$CI_LOCAL" || rc=$?
(( rc != 124 && rc == 0 )) || fail "17 all-7-block (+ worker_code) 5-mode warnings.showwarning matrix failed (rc=$rc): $(cat -- "$err_f")"
rm -f -- "$warn_driver"
pass "all-7-block (+ run_unittests worker_code) 5-mode warnings.showwarning direct-FD-2 CPython 120 matrix (including explicit file= passthrough)"
}

# 18. BaseException/KeyboardInterrupt _safe_close() raw-FD ownership & nested multi-FD finally
#     cascade sweep, depth-3 fail-closed in-repo leaf-symlink check, and ast.parse()/structural audit
group_18() {
local FX_DIR FX_HOME FX_TMP FX_BIN FX_REPO
local d18 out_f err_f fd_dir fd_driver ast_driver rc

d18="$TEST_ROOT/sec18-fd-ast"
out_f="$d18/g18.out"
err_f="$d18/g18.err"
fd_dir="$d18/fd-ownership"
fd_driver="$d18/sec18-fd-driver.py"
ast_driver="$d18/sec18-ast-audit.py"
mkdir -p -m 700 -- "$d18" "$fd_dir"

# 18.1 BaseException/KeyboardInterrupt _safe_close() raw-FD ownership & nested multi-FD finally sweep
cat > "$fd_driver" <<'PY'
import errno
import io
import os
import re
import shutil
import sys
import warnings

fd_dir, ci_local = sys.argv[1], sys.argv[2]


def fail(msg):
    sys.stderr.write(f"18.1 failure: {msg}\n")
    sys.exit(1)


def open_fds():
    return {int(x) for x in os.listdir("/proc/self/fd") if x.isdigit()}


def extract_heredoc_after(path, fn_marker):
    text = open(path, encoding="utf-8").read()
    idx = text.find(fn_marker)
    if idx < 0:
        fail(f"{path}: marker not found: {fn_marker}")
    m = re.search(r"<<'PY'[^\n]*\n(.*?)\nPY(?=\n|\Z)", text[idx:], re.S)
    if not m:
        fail(f"{path}: heredoc not found after {fn_marker}")
    return m.group(1)


# 1) Positive control: close-before-swap MUST raise EBADF masking KeyboardInterrupt AND leak next_fd.
def _run_pc():
    pc_root = os.path.join(fd_dir, "pc-swap")
    os.makedirs(os.path.join(pc_root, "a", "b"), exist_ok=True)
    real_close = os.close
    before_pc = open_fds()
    pc_ebadf = False
    leaked = set()
    try:
        def _pc_buggy(root):
            flags = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW
            cur_fd = os.open(root, flags)
            try:
                for part in ("a", "b"):
                    next_fd = os.open(part, flags, dir_fd=cur_fd)
                    os.close(cur_fd)
                    cur_fd = next_fd
            finally:
                os.close(cur_fd)

        close_calls = 0

        def _pc_close(fd):
            nonlocal close_calls
            close_calls += 1
            real_close(fd)
            if close_calls == 1:
                raise KeyboardInterrupt("pc-inject")

        os.close = _pc_close
        try:
            _pc_buggy(pc_root)
        except OSError as exc:
            if exc.errno == errno.EBADF:
                pc_ebadf = True
        finally:
            os.close = real_close
    finally:
        after_pc = open_fds()
        leaked = after_pc - before_pc
        for lfd in leaked:
            try:
                real_close(lfd)
            except OSError:
                pass
        shutil.rmtree(pc_root, ignore_errors=True)

    if not pc_ebadf or not leaked:
        fail(f"close-before-swap positive control failed: pc_ebadf={pc_ebadf} leaked={leaked}")


_run_pc()

cfs_src = extract_heredoc_after(ci_local, "copy_for_scan_batch()")
cfs_code = compile(cfs_src, "slopops:copy_for_scan_batch", "exec")

t_repo = os.path.join(fd_dir, "repo")
t_scan = os.path.join(fd_dir, "scan")
t_list = os.path.join(fd_dir, "untracked.nul")
t_sym_list = os.path.join(fd_dir, "sym-untracked.nul")
payload_bytes = b"hello-slopops-fd-sweep\n"
os.makedirs(os.path.join(t_repo, "a", "b", "c"), exist_ok=True)
with open(os.path.join(t_repo, "a", "b", "c", "file.txt"), "wb") as f:
    f.write(payload_bytes)
with open(t_list, "wb") as f:
    f.write(b"a/b/c/file.txt\0")
# In-repo leaf symlink (target 'file.txt' inside same repo dir) distinguishes SlopOps'
# strict fail-closed O_NOFOLLOW policy (SystemExit(1)) from fleet-ci's benign leaf-symlink skip.
os.symlink("file.txt", os.path.join(t_repo, "a", "b", "c", "sym.txt"))
with open(t_sym_list, "wb") as f:
    f.write(b"a/b/c/sym.txt\0")


def reset_scan():
    shutil.rmtree(t_scan, ignore_errors=True)
    os.makedirs(t_scan, mode=0o700, exist_ok=True)


def run_cfs(list_path=t_list):
    sys.argv[:] = ["copy_for_scan_batch", "nongit", t_repo, t_scan, "", list_path]
    ns = {"__name__": "__main__"}
    exec(cfs_code, ns)
    return ns


orig_open = os.open
orig_close = os.close
orig_fdopen = os.fdopen
orig_warn = warnings.showwarning
orig_argv = list(sys.argv)
orig_stdout = sys.stdout


def _run_sweeps():
    # 2) Clean baseline on 3-deep a/b/c/file.txt (exact 10 os.open + 8 raw os.close, stdout == "1")
    reset_scan()
    b_opens = 0
    b_closes = 0
    before_b = open_fds()
    buf_b = io.StringIO()

    def _count_open(*a, **kw):
        nonlocal b_opens
        b_opens += 1
        return orig_open(*a, **kw)

    def _count_close(fd):
        nonlocal b_closes
        b_closes += 1
        return orig_close(fd)

    ns_b = None
    try:
        os.open = _count_open
        os.close = _count_close
        sys.stdout = buf_b
        ns_b = run_cfs()
    finally:
        os.open = orig_open
        os.close = orig_close
        warnings.showwarning = orig_warn
        sys.argv[:] = orig_argv
        sys.stdout = orig_stdout

    after_b = open_fds()
    staged_file = os.path.join(t_scan, "a", "b", "c", "file.txt")
    if after_b != before_b:
        fail(f"baseline leaked FDs: diff={sorted(after_b - before_b)}")
    if b_opens != 10 or b_closes != 8:
        fail(f"baseline unexpected open/close counts: opens={b_opens} (want 10), closes={b_closes} (want 8)")
    if buf_b.getvalue() != "1":
        fail(f"baseline stdout expected '1', got {buf_b.getvalue()!r}")
    if not os.path.isfile(staged_file) or open(staged_file, "rb").read() != payload_bytes:
        fail("baseline did not stage exact a/b/c/file.txt bytes")

    # 2b) Direct contract test on verbatim _safe_close captured from executed namespace:
    #     - fd < 0 is a no-op (never calls os.close)
    #     - OSError(EIO) is swallowed
    #     - KeyboardInterrupt propagates (never swallowed)
    safe_close_fn = ns_b.get("_safe_close") if isinstance(ns_b, dict) else None
    if not callable(safe_close_fn):
        fail("verbatim _safe_close not found in executed copy_for_scan_batch namespace")
    sc_calls = []

    def _sc_neg(fd):
        sc_calls.append(fd)

    def _sc_eio(fd):
        sc_calls.append(fd)
        raise OSError(errno.EIO, "simulated EIO")

    def _sc_ki(fd):
        sc_calls.append(fd)
        raise KeyboardInterrupt("simulated KI")

    try:
        os.close = _sc_neg
        safe_close_fn(-1)
        if sc_calls:
            fail(f"_safe_close(-1) unexpectedly called os.close: {sc_calls}")

        os.close = _sc_eio
        safe_close_fn(999)
        if sc_calls != [999]:
            fail(f"_safe_close(EIO) unexpected calls: {sc_calls}")

        sc_calls.clear()
        os.close = _sc_ki
        ki_propagated = False
        try:
            safe_close_fn(999)
        except KeyboardInterrupt:
            ki_propagated = True
        if not ki_propagated or sc_calls != [999]:
            fail(f"_safe_close(KI) failed: propagated={ki_propagated} calls={sc_calls}")
    finally:
        os.close = orig_close

    # 3) Exhaustive KeyboardInterrupt sweep over EVERY os.open (1..10) and EVERY raw os.close (1..8)
    for kind, limit in (("open", b_opens), ("close", b_closes)):
        for target_n in range(1, limit + 1):
            reset_scan()
            opens = 0
            closes = 0
            injected = False
            ebadf_count = 0
            caught_ki = False
            before_t = open_fds()

            def _inj_open(*a, **kw):
                nonlocal opens, injected
                opens += 1
                if kind == "open" and opens == target_n:
                    injected = True
                    raise KeyboardInterrupt(f"open:{target_n}")
                return orig_open(*a, **kw)

            def _inj_close(fd):
                nonlocal closes, injected, ebadf_count
                closes += 1
                try:
                    orig_close(fd)
                except OSError as exc:
                    if exc.errno == errno.EBADF:
                        ebadf_count += 1
                    raise
                if kind == "close" and closes == target_n:
                    injected = True
                    raise KeyboardInterrupt(f"close:{target_n}")

            try:
                os.open = _inj_open
                os.close = _inj_close
                sys.stdout = io.StringIO()
                try:
                    run_cfs()
                except KeyboardInterrupt:
                    caught_ki = True
            finally:
                os.open = orig_open
                os.close = orig_close
                warnings.showwarning = orig_warn
                sys.argv[:] = orig_argv
                sys.stdout = orig_stdout

            after_t = open_fds()
            if not injected:
                fail(f"{kind} #{target_n}: injection never fired")
            if not caught_ki:
                fail(f"{kind} #{target_n}: KeyboardInterrupt swallowed or masked")
            if ebadf_count != 0:
                fail(f"{kind} #{target_n}: double-close EBADF observed ({ebadf_count})")
            if after_t != before_t:
                fail(f"{kind} #{target_n}: leaked FDs diff={sorted(after_t - before_t)}")

    # 4) Simultaneous multi-FD nested-finally KeyboardInterrupt cascade sweep:
    #    - fdopen #1 raises KI when ALL 6 raw FDs are live (dst_fd, leaf_fd, dst_cur_fd, cur_fd, scan_root_fd, root_fd)
    #    - fdopen #2 raises KI after src owns leaf_fd (remaining 5 raw FDs close via nested try/finally)
    #    - ki_close_idx == 0 injects KI on EVERY unwind os.close, proving nested try/finally closes all remaining FDs.
    for fdopen_call, want_finally_closes in ((1, 6), (2, 5)):
        for ki_close_idx in range(0, want_finally_closes + 1):
            reset_scan()
            fdopen_n = 0
            fdopen_fired = False
            finally_closes = 0
            ebadf_count = 0
            caught_ki = False
            before_m = open_fds()

            def _inj_fdopen(*a, **kw):
                nonlocal fdopen_n, fdopen_fired
                fdopen_n += 1
                if fdopen_n == fdopen_call:
                    fdopen_fired = True
                    raise KeyboardInterrupt(f"fdopen:{fdopen_call}")
                return orig_fdopen(*a, **kw)

            def _inj_finally_close(fd):
                nonlocal finally_closes, ebadf_count
                try:
                    orig_close(fd)
                except OSError as exc:
                    if exc.errno == errno.EBADF:
                        ebadf_count += 1
                    raise
                if fdopen_fired:
                    finally_closes += 1
                    if ki_close_idx == 0 or finally_closes == ki_close_idx:
                        raise KeyboardInterrupt(f"finally-close:{fdopen_call}:{finally_closes}")

            try:
                os.fdopen = _inj_fdopen
                os.close = _inj_finally_close
                sys.stdout = io.StringIO()
                try:
                    run_cfs()
                except KeyboardInterrupt:
                    caught_ki = True
            finally:
                os.fdopen = orig_fdopen
                os.close = orig_close
                warnings.showwarning = orig_warn
                sys.argv[:] = orig_argv
                sys.stdout = orig_stdout

            after_m = open_fds()
            if not fdopen_fired or not caught_ki:
                fail(f"fdopen #{fdopen_call} (ki_close={ki_close_idx}): fired={fdopen_fired} caught_ki={caught_ki}")
            if finally_closes != want_finally_closes:
                fail(
                    f"fdopen #{fdopen_call} (ki_close={ki_close_idx}): "
                    f"finally_closes={finally_closes}, expected {want_finally_closes}"
                )
            if ebadf_count != 0:
                fail(f"fdopen #{fdopen_call} (ki_close={ki_close_idx}): EBADF count={ebadf_count}")
            if after_m != before_m:
                fail(f"fdopen #{fdopen_call} (ki_close={ki_close_idx}): leaked FDs diff={sorted(after_m - before_m)}")

    # 5) Preserved strict fail-closed leaf-symlink policy at depth 3 (in-repo a/b/c/sym.txt -> file.txt):
    #    must raise SystemExit(1) (never skipped), zero staging, zero EBADF, zero FD leaks.
    reset_scan()
    before_s = open_fds()
    ebadf_s = 0
    exit_code_s = None

    def _track_close_s(fd):
        nonlocal ebadf_s
        try:
            orig_close(fd)
        except OSError as exc:
            if exc.errno == errno.EBADF:
                ebadf_s += 1
            raise

    try:
        os.close = _track_close_s
        sys.stdout = io.StringIO()
        try:
            run_cfs(t_sym_list)
        except SystemExit as exc:
            exit_code_s = exc.code
    finally:
        os.close = orig_close
        warnings.showwarning = orig_warn
        sys.argv[:] = orig_argv
        sys.stdout = orig_stdout

    after_s = open_fds()
    if exit_code_s != 1:
        fail(f"depth-3 in-repo leaf-symlink expected SystemExit(1), got {exit_code_s!r}")
    if os.path.lexists(os.path.join(t_scan, "a", "b", "c", "sym.txt")):
        fail("depth-3 in-repo leaf-symlink unexpectedly staged a/b/c/sym.txt")
    if ebadf_s != 0 or after_s != before_s:
        fail(f"depth-3 in-repo leaf-symlink FD cleanup error: ebadf={ebadf_s} diff={sorted(after_s - before_s)}")


_run_sweeps()
PY

rc=0
_adv_run_timed none 60 "$d18" "$out_f" "$err_f" \
  "PATH=/usr/bin:/bin" \
  -- "$REAL_PYTHON3" -I -B -- "$fd_driver" "$fd_dir" "$CI_LOCAL" || rc=$?
(( rc != 124 && rc == 0 )) || fail "18.1 KeyboardInterrupt _safe_close() raw-FD ownership sweep failed (rc=$rc): $(cat -- "$err_f")"
rm -rf -- "$fd_driver" "$fd_dir"

# 18.2 Comprehensive ast.parse() + compile() + structural invariant audit across ci-local.sh & test-ci-local.sh
cat > "$ast_driver" <<'PY'
import ast
import re
import sys

ci_local, test_script = sys.argv[1], sys.argv[2]


def die(msg):
    sys.stderr.write(f"18.2 audit failure: {msg}\n")
    sys.exit(1)


text = open(ci_local, encoding="utf-8").read()
lines = text.splitlines()

# 1. Post-startup static builtin unset -v -- CDPATH block includes all _fleet_ci_*, _mk_*, _py_rc, TMP, TEMP.
m_static = re.search(r"^builtin unset -v -- CDPATH(?:[^\n]*\\\n)*[^\n]*$", text, re.M)
if not m_static:
    die("ci-local.sh: missing post-startup static builtin unset -v -- CDPATH block")
for var_name in (
    "TMP", "TEMP",
    "_mk_dir", "_mk_rc", "_mk_canon", "_py_rc",
    "_fleet_ci_fd0", "_fleet_ci_fd1", "_fleet_ci_fd2", "_fleet_ci_fd2_closed",
    "_fleet_ci_fn", "_fleet_ci_env", "_fleet_ci_env_bin",
):
    if not re.search(rf"\b{re.escape(var_name)}\b", m_static.group(0)):
        die(f"ci-local.sh: post-startup static unset block missing {var_name}")

# 2. Per-site proximity check on EVERY GIT_BIN="$(resolve_nonshim git)" site + run_gitleaks_git().
git_sites = [i for i, l in enumerate(lines) if 'GIT_BIN="$(resolve_nonshim git)"' in l]
if len(git_sites) != 1:
    die(f"ci-local.sh: expected exactly 1 resolve_nonshim git site, found {len(git_sites)}")
for idx_l in git_sites:
    window = "\n".join(lines[idx_l : min(len(lines), idx_l + 3)])
    if '[[ -n "$GIT_BIN" && "$GIT_BIN" == /*/* ]]' not in window:
        die(f"ci-local.sh:{idx_l + 1}: missing GIT_BIN /*/* guard next to resolve_nonshim git")
m_rg = re.search(r"^run_gitleaks_git\(\)\s*\{.*?^\}", text, re.M | re.S)
if not m_rg or '[[ -n "$GIT_BIN" && "$GIT_BIN" == /*/* ]]' not in m_rg.group(0):
    die("ci-local.sh: run_gitleaks_git() missing GIT_BIN /*/* guard")

# 3. Exact 3 bidirectional _mk_dir repo-overlap guards + scoped umask restoration audit across Sites 1, 2, & 3.
bidir_matches = re.findall(r'\|\| "\$REPO_DIR" == "\$_mk_dir/"\*', text)
if len(bidir_matches) != 3:
    die(f"ci-local.sh: expected exactly 3 bidirectional _mk_dir repo-overlap guards, found {len(bidir_matches)}")
if len(re.findall(r"builtin unset -v -- _mk_dir _mk_rc _mk_canon _py_rc\b", text)) != 3:
    die("ci-local.sh: expected all 3 mktemp sites to unset _mk_dir _mk_rc _mk_canon _py_rc")

# Site 1 (CI_TMPDIR): umask "$old_umask" restored immediately after mktemp -d before any error branch.
s1_start = text.find('"$cache_canon/slopops-ci.XXXXXX"')
s1_end = text.find('CI_TMPDIR="$_mk_dir"', s1_start if s1_start >= 0 else 0)
if s1_start < 0 or s1_end < 0:
    die("ci-local.sh: unable to locate Site 1 CI_TMPDIR mktemp slice")
s1_slice = text[s1_start:s1_end]
s1_lines = s1_slice.splitlines()
if len(s1_lines) < 2 or s1_lines[1].strip() != 'umask "$old_umask"':
    die(f"ci-local.sh: Site 1 must restore umask immediately after mktemp, got: {s1_lines[:3]!r}")
if '|| "$REPO_DIR" == "$_mk_dir/"*' not in s1_slice:
    die("ci-local.sh: Site 1 slice missing bidirectional repo-overlap guard")

# Site 2 (CI_WORK): 4 error branches inside umask 077 region + final umask restore right after EMPTY_IGNORE.
s2_start = text.find('"$BASE_TMPDIR/slopops-work.XXXXXX"')
s2_end = text.find('CI_WORK="$_mk_dir"', s2_start if s2_start >= 0 else 0)
s2_export = text.find('export TMPDIR="$CI_WORK/tmp"', s2_end if s2_end >= 0 else 0)
if s2_start < 0 or s2_end < 0 or s2_export < 0:
    die("ci-local.sh: unable to locate Site 2 CI_WORK mktemp slice")
s2_slice = text[s2_start:s2_end]
s2_lines = s2_slice.splitlines()
err_branches = 0
for idx_s, s_line in enumerate(s2_lines):
    s_strip = s_line.strip()
    if s_strip.startswith(("die ", "exit ")):
        err_branches += 1
        if idx_s == 0 or s2_lines[idx_s - 1].strip() != 'umask "$old_umask"':
            die(f"ci-local.sh: Site 2 (CI_WORK) error branch missing preceding umask restore before: {s_strip}")
if err_branches != 4:
    die(f"ci-local.sh: Site 2 (CI_WORK) expected 4 umask-restoring error branches, found {err_branches}")
if '|| "$REPO_DIR" == "$_mk_dir/"*' not in s2_slice:
    die("ci-local.sh: Site 2 (CI_WORK) slice missing bidirectional repo-overlap guard")
s2_tail_lines = [l.strip() for l in text[s2_end:s2_export].splitlines() if l.strip()]
if len(s2_tail_lines) < 2 or s2_tail_lines[-1] != 'umask "$old_umask"' or s2_tail_lines[-2] != ': > "$EMPTY_IGNORE"':
    die(f"ci-local.sh: Site 2 missing final umask restore immediately after EMPTY_IGNORE: {s2_tail_lines[-3:]!r}")

# Site 3 (UNITTEST_TMPDIR): immediate umask restore + <= 32B SUN_LEN cap + bidirectional guard.
s3_start = text.find('"$sys_tmp_canon/so-u.XXXXXX"')
s3_end = text.find('UNITTEST_TMPDIR="$_mk_dir"', s3_start if s3_start >= 0 else 0)
if s3_start < 0 or s3_end < 0:
    die("ci-local.sh: unable to locate Site 3 UNITTEST_TMPDIR mktemp slice")
s3_slice = text[s3_start:s3_end]
s3_lines = s3_slice.splitlines()
if len(s3_lines) < 2 or s3_lines[1].strip() != 'umask "$old_umask"':
    die(f"ci-local.sh: Site 3 must restore umask immediately after mktemp, got: {s3_lines[:3]!r}")
if '(( $(byte_len "$_mk_dir") > 32 ))' not in s3_slice:
    die("ci-local.sh: Site 3 slice missing <= 32B SUN_LEN cap")
if '|| "$REPO_DIR" == "$_mk_dir/"*' not in s3_slice:
    die("ci-local.sh: Site 3 slice missing bidirectional repo-overlap guard")

# 4. Zero unguarded >&2 diagnostics across scripts/ci-local.sh.
for lineno, line in enumerate(lines, 1):
    stripped = line.lstrip()
    if stripped.startswith("#") or ">&2" not in line:
        continue
    if re.search(r"\b9>&2\b|\{_fleet_ci_fd2\}>&2|2>&1|2>&-|exec 2>&", line):
        continue
    if not re.search(r"\|\|\s*(builtin\s+)?true\b", line):
        die(f"ci-local.sh:{lineno}: unguarded >&2 diagnostic: {line.strip()}")


def _is_strict_int_const(node):
    return isinstance(node, ast.Constant) and type(node.value) is int


def _audit_py_ast(label, src, allow_proc_stderr=False, hook_marker="warnings.showwarning = _showwarning"):
    try:
        tree = ast.parse(src, filename=label)
        compile(src, label, "exec")
    except SyntaxError as exc:
        die(f"{label} SyntaxError: {exc}")
    if "sys.stderr" in src:
        die(f"{label} references sys.stderr")
    for node in ast.walk(tree):
        if isinstance(node, ast.ImportFrom) and node.module == "sys":
            for alias in node.names:
                if alias.name == "stderr":
                    die(f"{label} imports stderr from sys")
        if isinstance(node, ast.Attribute) and node.attr == "stderr":
            if allow_proc_stderr and isinstance(node.value, ast.Name) and node.value.id == "proc":
                continue
            die(f"{label} accesses disallowed .stderr attribute in AST")
        if isinstance(node, ast.Call):
            fn_name = ""
            if isinstance(node.func, ast.Name):
                fn_name = node.func.id
            elif isinstance(node.func, ast.Attribute) and isinstance(node.func.value, ast.Name):
                fn_name = f"{node.func.value.id}.{node.func.attr}"
            if fn_name in ("sys.exit", "SystemExit"):
                if node.keywords or len(node.args) > 1:
                    die(f"{label} invalid multi-arg/kwarg {fn_name}() call in AST")
                if len(node.args) == 1:
                    arg0 = node.args[0]
                    ok = _is_strict_int_const(arg0) or (
                        isinstance(arg0, ast.IfExp)
                        and _is_strict_int_const(arg0.body)
                        and _is_strict_int_const(arg0.orelse)
                    )
                    if not ok:
                        die(f"{label} non-int {fn_name}() argument in AST")
    if "os.write(2," not in src:
        die(f"{label} missing direct os.write(2, ...)")
    hook_pos = src.find(hook_marker)
    if hook_pos < 0:
        die(f"{label} missing {hook_marker}")
    if "sys.argv" in src[:hook_pos]:
        die(f"{label} accesses sys.argv before {hook_marker}")
    return tree


# 5. Complete extraction of ALL 7 inline Python blocks + Block #7 embedded worker_code.
py_matches = []
for m in re.finditer(r"<<'PY'[^\n]*\n(.*?)\nPY(?=\n|\Z)", text, re.S):
    py_matches.append((m.start(), "PY", m.group(1)))
for m in re.finditer(r'"\$PYTHON3_BIN"\s+-I\s+-B\s+-c(?:\s*\\\n)?\s+\'(.*?)\'', text, re.S):
    py_matches.append((m.start(), "-c", m.group(1)))
py_matches.sort(key=lambda item: item[0])
inv_count = len(re.findall(r'"\$PYTHON3_BIN"\s+-I\s+-B\b', text))
if len(py_matches) != 7 or len(py_matches) != inv_count:
    die(f"ci-local.sh: inline Python block mismatch (extracted={len(py_matches)}, expected=7, invocations={inv_count})")
if any(tag == "-c" for _, tag, _ in py_matches):
    die("ci-local.sh: unexpected -I -B -c inline Python invocation")

open_blocks = 0
worker_audited = False
for idx, (_, tag, block) in enumerate(py_matches, 1):
    tree = _audit_py_ast(
        f"ci-local.sh#py{idx}:{tag}",
        block,
        allow_proc_stderr=(idx == 7),
        hook_marker="warnings.showwarning = _showwarning",
    )
    if idx == 7:
        for node in ast.walk(tree):
            if isinstance(node, ast.Assign):
                for tgt in node.targets:
                    if isinstance(tgt, ast.Name) and tgt.id == "worker_code":
                        w_src = ast.literal_eval(node.value)
                        if not isinstance(w_src, str):
                            die("ci-local.sh#py7: worker_code is not a string literal")
                        _audit_py_ast(
                            "ci-local.sh#py7:worker_code",
                            w_src,
                            allow_proc_stderr=False,
                            hook_marker="warnings.showwarning = _sw",
                        )
                        worker_audited = True
    if "os.open(" in block:
        open_blocks += 1
        m_sc = re.search(
            r"def _safe_close\(fd\):\n\s+if fd >= 0:\n\s+try:\n\s+os\.close\(fd\)\n\s+except OSError:\n\s+pass",
            block,
        )
        if not m_sc:
            die(f"ci-local.sh: os.open() block #{idx} ({tag}) missing OSError-only def _safe_close(fd)")
        if block.count("os.close(") != 1:
            die(f"ci-local.sh: os.open() block #{idx} ({tag}) has {block.count('os.close(')} raw os.close( calls (expected 1)")
        if re.search(r"(?:os\.close|_safe_close)\((cur_fd|dst_cur_fd)\)\s*\n\s*\1\s*=\s*next_", block):
            die(f"ci-local.sh: os.open() block #{idx} ({tag}) contains forbidden close-before-swap pattern")
        if "O_NOFOLLOW" not in block or "leaf_fd = os.open(parts[-1], leaf_flags, dir_fd=cur_fd)" not in block:
            die(f"ci-local.sh: os.open() block #{idx} ({tag}) missing strict O_NOFOLLOW leaf open")
        if "S_ISLNK(st_leaf.st_mode)" in block or "return False" in block:
            die(f"ci-local.sh: os.open() block #{idx} ({tag}) must preserve SlopOps strict fail-closed leaf-symlink policy")
        if 'heavy_top_dirs = {"target"}' not in block:
            die(f"ci-local.sh: os.open() block #{idx} ({tag}) missing heavy_top_dirs = {{'target'}}")
        if 'heavy_nested_dirs = {".git", "node_modules", ".next", ".turbo", ".venv"}' not in block:
            die(f"ci-local.sh: os.open() block #{idx} ({tag}) missing SlopOps heavy_nested_dirs")

if open_blocks != 1:
    die(f"ci-local.sh: expected exactly 1 os.open() block, found {open_blocks}")
if not worker_audited:
    die("ci-local.sh: failed to extract and audit block #7 embedded worker_code")

# 6. Self-hardened tests/test-ci-local.sh header audit (first 200 lines; preserves TMPDIR & _SLOPOPS_CI_ACTIVE_REPO).
test_text = open(test_script, encoding="utf-8").read()
test_head = "\n".join(test_text.splitlines()[:200])
for needle in (
    "POSIXLY_CORRECT=1",
    "unset -f -- unset builtin command compgen read set true : shopt export exec break",
    "/proc/self/fdinfo/2",
    "builtin break",
    "builtin export -n -- IFS",
    'done < <("$_fleet_ci_env_bin" -0)',
    "export PYTHONDONTWRITEBYTECODE=1",
    "printf 'FAIL: missing or symlinked test script: %s\\n' \"$SCRIPT_SOURCE\" >&2 || true",
    "printf 'FAIL: %s\\n' \"$1\" >&2 || true",
):
    if needle not in test_head:
        die(f"test-ci-local.sh: missing self-hardening guard in header: {needle}")
m_test_static = re.search(r"^builtin unset -v -- CDPATH(?:[^\n]*\\\n)*[^\n]*$", test_head, re.M)
if not m_test_static:
    die("test-ci-local.sh: missing post-startup static builtin unset -v -- CDPATH block")
for var_name in (
    "TMP", "TEMP",
    "_mk_dir", "_mk_rc", "_mk_canon", "_py_rc",
    "_fleet_ci_fd0", "_fleet_ci_fd1", "_fleet_ci_fd2", "_fleet_ci_fd2_closed",
    "_fleet_ci_fn", "_fleet_ci_env", "_fleet_ci_env_bin",
):
    if not re.search(rf"\b{re.escape(var_name)}\b", m_test_static.group(0)):
        die(f"test-ci-local.sh: post-startup static unset block missing {var_name}")
for preserved_var in ("TMPDIR", "_SLOPOPS_CI_ACTIVE_REPO"):
    if re.search(rf"\b{re.escape(preserved_var)}\b", m_test_static.group(0)):
        die(f"test-ci-local.sh: post-startup static unset block must NOT unset {preserved_var}")
for env_diag in (
    "ERROR [test-ci-local]: required env binary not found for residual BASH_FUNC_* check",
    "ERROR [test-ci-local]: refusing residual BASH_FUNC_* environment variable:",
):
    m = re.search(re.escape(env_diag) + r"[^\n]*", test_head)
    if not m or ">&2 || builtin true" not in m.group(0):
        die(f"test-ci-local.sh: unguarded startup diagnostic: {env_diag}")
PY

rc=0
_adv_run_timed none 30 "$d18" "$out_f" "$err_f" \
  "PATH=/usr/bin:/bin" \
  -- "$REAL_PYTHON3" -I -B -- "$ast_driver" "$CI_LOCAL" "$ROOT/tests/test-ci-local.sh" || rc=$?
(( rc != 124 && rc == 0 )) || fail "18.2 AST/structural invariant audit failed (rc=$rc): $(cat -- "$err_f")"
rm -f -- "$ast_driver"

pass "BaseException/KeyboardInterrupt _safe_close() raw-FD ownership & multi-FD finally sweep, depth-3 fail-closed leaf-symlink check, and ast.parse()/structural audit"
}

# Run independent balanced groups with modest bounded concurrency (default 2
# workers, cap 4, to stay OOM-safe on 4-core / 5.7 GiB hosts); group 9 runs
# last as a barrier to verify zero leaked /tmp/so-u.* entries across all groups.
DEFAULT_JOBS=2
MAX_JOBS="${CI_TEST_JOBS:-$DEFAULT_JOBS}"
if [[ ! "$MAX_JOBS" =~ ^[0-9]+$ ]] || (( MAX_JOBS < 1 )); then
  MAX_JOBS="$DEFAULT_JOBS"
elif (( MAX_JOBS > 4 )); then
  MAX_JOBS=4
fi

declare -a GROUP_PIDS=()
declare -a GROUP_FUNCS=(group_17 group_16 group_18 group_15 group_14 group_13 group_12b group_12d group_11a group_11b group_12a group_12c group_10 group_8a group_8b group_6a group_6b group_5 group_4 group_2 group_7 group_3 group_1)
if (( MAX_JOBS == 1 )); then
  for gfn in "${GROUP_FUNCS[@]}"; do
    "$gfn"
  done
else
  running=0
  failed_group=0
  for idx in "${!GROUP_FUNCS[@]}"; do
    gfn="${GROUP_FUNCS[$idx]}"
    rm -f -- "$TEST_ROOT/${gfn}.ok"
    (
      set -euo pipefail
      "$gfn"
      printf 'ok\n' > "$TEST_ROOT/${gfn}.ok"
    ) > "$TEST_ROOT/${gfn}.log" 2>&1 &
    GROUP_PIDS[$idx]=$!
    running=$((running + 1))
    if (( running >= MAX_JOBS )); then
      wait -n || failed_group=1
      running=$((running - 1))
    fi
  done

  for idx in "${!GROUP_FUNCS[@]}"; do
    gfn="${GROUP_FUNCS[$idx]}"
    rc=0
    wait "${GROUP_PIDS[$idx]}" 2>/dev/null || rc=$?
    if [[ -f "$TEST_ROOT/${gfn}.log" ]]; then
      cat "$TEST_ROOT/${gfn}.log"
    fi
    if [[ ! -f "$TEST_ROOT/${gfn}.ok" ]] || (( rc != 0 && rc != 127 )); then
      failed_group=1
    else
      PASS_COUNT=$((PASS_COUNT + 1))
    fi
  done
  GROUP_PIDS=()
  if (( failed_group != 0 )); then
    fail "one or more parallel CI regression groups failed"
  fi
fi

# 9. Same-repo recursion guard (_SLOPOPS_CI_ACTIVE_REPO) and zero leaked /tmp/so-u.* entries
make_fixture_case "recursion-guard" 1 1 1
run_ci "$FX_HOME" "$FX_BIN" "$FX_REPO" "TMPDIR=$FX_TMP" "_SLOPOPS_CI_ACTIVE_REPO=$FX_REPO" --
assert_rc 1 "same-repo recursion guard fails closed"
assert_match "Refusing nested recursive invocation" "recursion guard msg"

find /tmp -maxdepth 1 -name 'so-u.*' 2>/dev/null | LC_ALL=C sort > "$AFTER_SO_TMP"
if ! diff -u "$BEFORE_SO_TMP" "$AFTER_SO_TMP" >/dev/null; then
  diff -u "$BEFORE_SO_TMP" "$AFTER_SO_TMP" >&2 || true
  fail "leaked /tmp/so-u.* UNITTEST_TMPDIR detected"
fi
pass "same-repo recursion guard and zero leaked /tmp/so-u.* directories"

(( PASS_COUNT == 24 )) || fail "expected 24 passing regression groups, got $PASS_COUNT"
printf '\nALL %d SLOPOPS CI-LOCAL REGRESSION GROUPS PASSED\n' "$PASS_COUNT"
