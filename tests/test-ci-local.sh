#!/usr/bin/env bash
# Offline R2 regression test suite for SlopOps scripts/ci-local.sh.
# Lives under tests/ (excluded from install.sh plugin bundles and runtime
# scripts/ inventory checks). Runs completely isolated on synthetic temp
# fixtures with stubbed omarchy/qmllint/node/quickshell and real
# bash/python3/git/gitleaks; never mutates the repository or host HOME.
set -euo pipefail

unset CDPATH BASH_ENV ENV
for _t_var in "${!FLEET_CI_@}" "${!SLOPOPS_@}" "${!GIT_@}" "${!GITLEAKS_@}" "${!PYTHON@}"; do
  unset "$_t_var"
done
unset _t_var
export PYTHONDONTWRITEBYTECODE=1

SCRIPT_SOURCE="${BASH_SOURCE[0]}"
[[ -f "$SCRIPT_SOURCE" && ! -L "$SCRIPT_SOURCE" ]] || {
  printf 'FAIL: missing or symlinked test script: %s\n' "$SCRIPT_SOURCE" >&2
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
    rm -rf -- "$d" 2>/dev/null || {
      find "$d" -type d ! -perm -u+rwx -exec chmod u+rwx -- {} + 2>/dev/null || true
      rm -rf -- "$d"
    }
  fi
}

cleanup() {
  local rc=$?
  if (( CLEANUP_DONE == 1 )); then
    return "$rc"
  fi
  CLEANUP_DONE=1
  set +e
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
  trap - INT TERM HUP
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
  printf 'FAIL: %s\n' "$1" >&2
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
      */mise/shims|*/.vite-plus/bin)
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
find /tmp -maxdepth 1 -type d -name 'so-u.*' 2>/dev/null | LC_ALL=C sort > "$BEFORE_SO_TMP"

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

  cat > "$SHARED_BIN_BASE/omarchy" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
exit 0
EOF
  chmod 0755 "$SHARED_BIN_BASE/omarchy"

  cat > "$SHARED_BIN_BASE/qmllint-qt6" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
case "${1:-}" in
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

  cat > "$SHARED_BIN_BASE/node" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
exit 0
EOF
  chmod 0755 "$SHARED_BIN_BASE/node"

  cat > "$SHARED_BIN_BASE/quickshell" <<'EOF'
#!/usr/bin/env bash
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
    printf -- '--- output (%s) ---\n%s\n---\n' "$label" "$LAST_OUT" >&2
    fail "$label: expected exit code $expected, got $LAST_RC"
  fi
}

assert_match() {
  local pattern="$1"
  local label="$2"
  if ! grep -Eq -- "$pattern" <<< "$LAST_OUT"; then
    printf -- '--- output (%s) ---\n%s\n---\n' "$label" "$LAST_OUT" >&2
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
  shift 3
  rm -f -- "$hijack_log_path"
  "$REAL_PYTHON3" -I -B - "$REAL_PRINTF" "$mode" "$cwd" "$hijack_log_path" "$@" <<'PY'
import os
import subprocess
import sys

printf_bin, mode, cwd, hijack_log = sys.argv[1:5]
rest = sys.argv[5:]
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


env = {
    "HOME": cwd,
    "PATH": "/usr/bin:/bin",
    "LANG": "C.UTF-8",
    "LC_ALL": "C.UTF-8",
}

if mode == "full":
    shadow_names = [
        "set", "unset", "builtin", "command", "compgen", "read", "true", ":",
        "shopt", "export", "printf", "exit", "wait", "env", "bash", "find",
        "mktemp", "dirname", "stat", "git", "python3", "gitleaks", "omarchy",
        "qmllint-qt6", "node", "quickshell",
        "-f", "--", "-e", "-v", "a:b", "a*b",
    ]
    for name in shadow_names:
        env[f"BASH_FUNC_{name}%%"] = make_func_body(name)
    env["SHELLOPTS"] = "allexport:noclobber:noglob:keyword"
    env["BASHOPTS"] = "nocasematch:localvar_inherit:dotglob:cdable_vars"
    env["TMOUT"] = "1"
    env["IFS"] = "a:e:"
    env["GLOBIGNORE"] = "*"
    env["FUNCNEST"] = "2"
    env["SHELLCHECK_OPTS"] = "-e SC1000-SC9999"
    env["NODE_OPTIONS"] = "--require=/nonexistent-slopops-evil.js"
    env["NODE_PATH"] = "/nonexistent/slopops-node-path"
    env["EXECIGNORE"] = "*"
elif mode == "smuggle_one":
    env["POSIXLY_CORRECT"] = "1"
    env["BASH_FUNC_my-cmd%%"] = make_func_body("my-cmd")
elif mode == "smuggle_empty":
    env["POSIXLY_CORRECT"] = ""
    env["BASH_FUNC_my-cmd%%"] = make_func_body("my-cmd")
elif mode == "posix_valid":
    env["POSIXLY_CORRECT"] = "1"
    for name in (
        "builtin", "command", "compgen", "read", "true", "shopt", "printf",
        "wait", "env", "bash", "find", "mktemp", "dirname", "stat", "git",
        "python3", "gitleaks", "omarchy", "node", "quickshell",
    ):
        env[f"BASH_FUNC_{name}%%"] = make_func_body(name)
else:
    sys.stderr.write(f"_sec6_run_hostile internal error: unknown mode {mode!r}\n")
    sys.exit(2)

for kv in extra_kvs:
    k, v = kv.split("=", 1)
    env[k] = v

proc = subprocess.run(cmd, cwd=cwd, env=env)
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

# 11. Adversarial pre-set BASH_FUNC_*, SHELLOPTS/BASHOPTS/TMOUT/IFS/GLOBIGNORE/FUNCNEST,
#     dirty fail-closed, POSIXLY_CORRECT smuggling, and child os.environ isolation (fleet-ci Sec 6 parity)
group_11() {
local FX_DIR FX_HOME FX_TMP FX_BIN FX_REPO
local sec6_dir probe_cwd probe_home hijack_log active_repo
local rc out opts_line expected_hit flag_ch expected_fn smuggle_mode
local clean_home clean_tmp clean_repo clean_bin
local dirty_u_home dirty_u_tmp dirty_c_home dirty_c_tmp
local pair fhome ftmp leftover

sec6_dir="$TEST_ROOT/sec6-bash-func"
probe_cwd="$sec6_dir/probe-cwd"
probe_home="$sec6_dir/probe-home"
hijack_log="$sec6_dir/hijack.log"
active_repo="${_SLOPOPS_CI_ACTIVE_REPO:-$ROOT}"
mkdir -p -m 700 -- "$sec6_dir" "$probe_cwd" "$probe_home"
: > "$probe_cwd/a1b"

# 11.1 Positive launcher self-check on an unhardened bash shell (proving shadows load cleanly
#      without import errors, side-channel hijack_log defeats 2>/dev/null, and hostile opts apply).
rc=0
out="$(
  _sec6_run_hostile "$hijack_log" full "$probe_cwd" \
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
      gitleaks_rc=0
      gitleaks || gitleaks_rc=$?
      env
      git --version
      python3 --version
      "$pf" "GL_RC:%d\n" "$gitleaks_rc"
      "$pf" "OPTS:%s\n" "$-"
      "$pf" "TMOUT:%s\n" "$TMOUT"
      "$pf" "GLOBIGNORE:%s\n" "$GLOBIGNORE"
      "$pf" "FUNCNEST:%s\n" "$FUNCNEST"
      POSIXLY_CORRECT=1
      unset -f -- unset builtin command compgen shopt
      set +o posix +o keyword
      if builtin shopt -q nocasematch; then "$pf" "NOCASEMATCH:on\n"; fi
      if builtin shopt -q localvar_inherit; then "$pf" "LOCALVAR_INHERIT:on\n"; fi
      if builtin shopt -q dotglob; then "$pf" "DOTGLOB:on\n"; fi
      if builtin shopt -q cdable_vars; then "$pf" "CDABLE_VARS:on\n"; fi
      "$pf" "FUNCS_START\n"
      builtin compgen -A function
      "$pf" "FUNCS_END\n"
    ' _ "$REAL_PRINTF" 2>&1
)" || rc=$?
(( rc == 0 )) || fail "11.1 positive control probe failed (rc=$rc): $out"
if grep -Fq -- "error importing function definition" <<< "$out"; then
  fail "11.1 positive control had bash import errors: $out"
fi
[[ -s "$hijack_log" ]] || fail "11.1 positive control expected hijack_log to be populated"
for expected_hit in \
  HIJACK_set HIJACK_unset HIJACK_builtin HIJACK_command HIJACK_compgen \
  HIJACK_shopt HIJACK_gitleaks HIJACK_env HIJACK_git HIJACK_python3; do
  grep -Fxq -- "$expected_hit" "$hijack_log" || fail "11.1 positive control missing $expected_hit in hijack_log"
done
for expected_hit in \
  "GL_RC:0" "TMOUT:1" "GLOBIGNORE:*" "FUNCNEST:2" \
  "NOCASEMATCH:on" "LOCALVAR_INHERIT:on" "DOTGLOB:on" "CDABLE_VARS:on"; do
  grep -Fq -- "$expected_hit" <<< "$out" || fail "11.1 positive control missing '$expected_hit': $out"
done
opts_line="$(grep -m1 -- '^OPTS:' <<< "$out" || true)"
for flag_ch in a C f k; do
  [[ "$opts_line" == *"$flag_ch"* ]] || fail "11.1 positive control missing shell opt '$flag_ch' in '$opts_line'"
done
for expected_fn in \
  set read true : export printf exit wait env bash find mktemp dirname stat \
  git python3 gitleaks omarchy qmllint-qt6 node quickshell \
  -f -- -e -v a:b 'a*b'; do
  grep -Fxq -- "$expected_fn" <<< "$out" || fail "11.1 positive control missing imported function '$expected_fn'"
done

# 11.2 Clean instrumented fixture under full simultaneous shadows + hostile shell opts + relative PATH prefix.
make_fixture_case "sec6-bash-func/clean" 1 1 1
: > "$FX_REPO/a1b"
cat > "$FX_REPO/tests/test_smoke.py" <<'EOF'
import os
import unittest

class Smoke(unittest.TestCase):
    def test_clean_child_env(self):
        forbidden = {
            "POSIXLY_CORRECT", "TMOUT", "SHELLOPTS", "BASHOPTS",
            "GLOBIGNORE", "FUNCNEST", "BASH_COMPAT", "BASH_XTRACEFD", "PS4",
            "SHELLCHECK_OPTS", "NODE_OPTIONS", "NODE_PATH", "EXECIGNORE",
        }
        bad = [k for k in os.environ if k.startswith("BASH_FUNC_") or k in forbidden]
        self.assertEqual(bad, [], f"Leaked hostile env vars in Stage 7 unittest: {bad}")
        print("SEC6_UNITTEST_ENV_OK")
EOF
cat > "$FX_REPO/tests/test-ci-local.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
if [[ -n "$(compgen -A function || true)" ]]; then
  printf 'STAGE8_FUNC_LEAK:%s\n' "$(compgen -A function | tr '\n' ',')" >&2
  exit 1
fi
for opt_ch in a C f k; do
  if [[ "$-" == *"$opt_ch"* ]]; then
    printf 'STAGE8_OPT_LEAK:%s (%s)\n' "$opt_ch" "$-" >&2
    exit 1
  fi
done
if [[ "$IFS" != $' \t\n' ]]; then
  printf 'STAGE8_IFS_LEAK\n' >&2
  exit 1
fi
for shopt_name in nocasematch inherit_errexit localvar_inherit dotglob cdable_vars; do
  if shopt -q "$shopt_name"; then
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
import os
import sys

forbidden = {
    "POSIXLY_CORRECT", "TMOUT", "SHELLOPTS", "BASHOPTS",
    "GLOBIGNORE", "FUNCNEST", "BASH_COMPAT", "BASH_XTRACEFD", "PS4",
    "SHELLCHECK_OPTS", "NODE_OPTIONS", "NODE_PATH", "EXECIGNORE",
}
bad = [k for k in os.environ if k.startswith("BASH_FUNC_") or k in forbidden]
if bad:
    sys.stderr.write("STAGE8_ENV_LEAK:" + ",".join(sorted(bad)) + "\n")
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

rc=0
out="$(
  _sec6_run_hostile "$hijack_log" full "$clean_repo" \
    "HOME=$clean_home" \
    "PATH=.:./evil:$clean_bin" \
    "TMPDIR=$clean_tmp" \
    "FLEET_CI_REPO_DIR=$clean_repo" \
    "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
    -- "$REAL_BASH" -- "$CI_LOCAL" --check-tag v0.1.0 2>&1
)" || rc=$?
(( rc == 0 )) || fail "11.2 clean fixture under full hostile shadows failed (rc=$rc): $out"
_sec6_assert_no_hijack "$hijack_log" "11.2 clean fixture"
for expected_hit in \
  "tmpdir=${clean_tmp}/slopops-work." \
  "Verified tag v0.1.0 matches manifest.json version 0.1.0" \
  "omarchy plugin validate OK" \
  "Qt6 qmllint (1 QML files) OK" \
  "test_clean_child_env" \
  "SEC6_UNITTEST_ENV_OK" \
  "SEC6_CHILD_SHELL_ENV_OK" \
  "gitleaks secret scan OK" \
  "ALL STAGES PASSED"; do
  grep -Fq -- "$expected_hit" <<< "$out" || fail "11.2 clean fixture missing '$expected_hit': $out"
done

# 11.3a Non-vacuous dirty untracked fixture under full hostile shadows (gitleaks + env returning 0).
make_fixture_case "sec6-bash-func/dirty-untracked" 1 1 1
: > "$FX_REPO/a1b"
git_clean "$FX_REPO" add a1b
git_clean "$FX_REPO" commit -q -m "Add a1b glob file"
printf '%s\n' "$SYNTH_LINE" > "$FX_REPO/leaked.txt"
dirty_u_home="$FX_HOME"
dirty_u_tmp="$FX_TMP"

rc=0
out="$(
  _sec6_run_hostile "$hijack_log" full "$FX_REPO" \
    "HOME=$FX_HOME" \
    "PATH=$FX_BIN" \
    "TMPDIR=$FX_TMP" \
    "FLEET_CI_REPO_DIR=$FX_REPO" \
    "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
    -- "$REAL_BASH" -- "$CI_LOCAL" 2>&1
)" || rc=$?
(( rc == 1 )) || fail "11.3a dirty untracked fixture expected rc=1, got $rc: $out"
_sec6_assert_no_hijack "$hijack_log" "11.3a dirty untracked fixture"
grep -Fq -- "Scanning 1 unstaged/untracked working-tree file(s) with gitleaks dir" <<< "$out" \
  || fail "11.3a dirty untracked fixture missing gitleaks dir banner: $out"
grep -Fq -- "leaks found" <<< "$out" || fail "11.3a dirty untracked fixture missing leaks found: $out"

# 11.3b Non-vacuous dirty committed fixture under full hostile shadows (gitleaks + env returning 0).
make_fixture_case "sec6-bash-func/dirty-committed" 1 1 1
: > "$FX_REPO/a1b"
printf '%s\n' "$SYNTH_LINE" > "$FX_REPO/leaked.txt"
git_clean "$FX_REPO" add -A
git_clean "$FX_REPO" commit -q -m "Commit runtime-assembled synthetic secret"
dirty_c_home="$FX_HOME"
dirty_c_tmp="$FX_TMP"

rc=0
out="$(
  _sec6_run_hostile "$hijack_log" full "$FX_REPO" \
    "HOME=$FX_HOME" \
    "PATH=$FX_BIN" \
    "TMPDIR=$FX_TMP" \
    "FLEET_CI_REPO_DIR=$FX_REPO" \
    "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
    -- "$REAL_BASH" -- "$CI_LOCAL" 2>&1
)" || rc=$?
(( rc == 1 )) || fail "11.3b dirty committed fixture expected rc=1, got $rc: $out"
_sec6_assert_no_hijack "$hijack_log" "11.3b dirty committed fixture"
grep -Fq -- "Scanning HEAD commit history with gitleaks" <<< "$out" \
  || fail "11.3b dirty committed fixture missing HEAD history scan banner: $out"
grep -Fq -- "leaks found" <<< "$out" || fail "11.3b dirty committed fixture missing leaks found: $out"

# 11.4 POSIXLY_CORRECT smuggling (both '1' and '') fails closed via env -0.
for smuggle_mode in smuggle_one smuggle_empty; do
  rc=0
  out="$(
    _sec6_run_hostile "$hijack_log" "$smuggle_mode" "$clean_repo" \
      "HOME=$clean_home" \
      "PATH=$clean_bin" \
      "TMPDIR=$clean_tmp" \
      "FLEET_CI_REPO_DIR=$clean_repo" \
      "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
      -- "$REAL_BASH" -- "$CI_LOCAL" 2>&1
  )" || rc=$?
  (( rc == 1 )) || fail "11.4 $smuggle_mode expected rc=1, got $rc: $out"
  _sec6_assert_no_hijack "$hijack_log" "11.4 $smuggle_mode"
  grep -Fq -- "refusing residual BASH_FUNC_* environment variable: BASH_FUNC_my-cmd%%" <<< "$out" \
    || fail "11.4 $smuggle_mode unexpected error: $out"
done

# 11.5 Valid POSIXLY_CORRECT=1 + non-special identifier shadows passes cleanly on instrumented fixture.
rc=0
out="$(
  _sec6_run_hostile "$hijack_log" posix_valid "$clean_repo" \
    "HOME=$clean_home" \
    "PATH=$clean_bin" \
    "TMPDIR=$clean_tmp" \
    "FLEET_CI_REPO_DIR=$clean_repo" \
    "_SLOPOPS_CI_ACTIVE_REPO=$active_repo" \
    -- "$REAL_BASH" -- "$CI_LOCAL" 2>&1
)" || rc=$?
(( rc == 0 )) || fail "11.5 posix_valid failed (rc=$rc): $out"
_sec6_assert_no_hijack "$hijack_log" "11.5 posix_valid"
for expected_hit in \
  "test_clean_child_env" \
  "SEC6_UNITTEST_ENV_OK" \
  "SEC6_CHILD_SHELL_ENV_OK" \
  "gitleaks secret scan OK" \
  "ALL STAGES PASSED"; do
  grep -Fq -- "$expected_hit" <<< "$out" || fail "11.5 posix_valid missing '$expected_hit': $out"
done

# 11.6 Verify zero leftover temp dirs inside any fixture TMPDIR or HOME/.cache.
for pair in \
  "${clean_home}|${clean_tmp}" \
  "${dirty_u_home}|${dirty_u_tmp}" \
  "${dirty_c_home}|${dirty_c_tmp}"; do
  fhome="${pair%%|*}"
  ftmp="${pair#*|}"
  [[ -d "$ftmp" ]] || fail "11.6 caller TMPDIR missing after ci-local exit: $ftmp"
  if [[ -n "$(ls -A "$ftmp")" ]]; then
    fail "11.6 leaked work dirs inside $ftmp: $(ls -A "$ftmp")"
  fi
  if [[ -d "$fhome/.cache" ]]; then
    leftover="$(find "$fhome/.cache" -maxdepth 1 \( -name 'slopops-ci.*' -o -name 'slopops-work.*' \) -print)"
    if [[ -n "$leftover" ]]; then
      fail "11.6 leaked cache dirs inside $fhome/.cache: $leftover"
    fi
  fi
done

pass "pre-set BASH_FUNC_* scrub, hostile SHELLOPTS/BASHOPTS/TMOUT/IFS/GLOBIGNORE/FUNCNEST, dirty fail-closed, POSIXLY_CORRECT smuggling, and child env isolation"
}

# Run independent balanced groups with bounded parallelism (default min(nproc, 6), max 8)
# so CPU/RAM stay bounded while cutting wall time; group 9 runs last as a barrier
# to verify zero leaked /tmp/so-u.* directories across all groups.
DEFAULT_JOBS=4
if command -v nproc >/dev/null 2>&1; then
  _ncpu="$(nproc 2>/dev/null || echo 4)"
  if [[ "$_ncpu" =~ ^[0-9]+$ ]]; then
    DEFAULT_JOBS="$_ncpu"
    (( DEFAULT_JOBS > 6 )) && DEFAULT_JOBS=6
    (( DEFAULT_JOBS < 2 )) && DEFAULT_JOBS=2
  fi
fi
MAX_JOBS="${CI_TEST_JOBS:-$DEFAULT_JOBS}"
if [[ ! "$MAX_JOBS" =~ ^[0-9]+$ ]] || (( MAX_JOBS < 1 )); then
  MAX_JOBS="$DEFAULT_JOBS"
elif (( MAX_JOBS > 8 )); then
  MAX_JOBS=8
fi

declare -a GROUP_PIDS=()
declare -a GROUP_FUNCS=(group_1 group_2 group_3 group_4 group_5 group_6a group_6b group_7 group_8a group_8b group_10 group_11)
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

# 9. Same-repo recursion guard (_SLOPOPS_CI_ACTIVE_REPO) and zero leaked /tmp/so-u.* dirs
make_fixture_case "recursion-guard" 1 1 1
run_ci "$FX_HOME" "$FX_BIN" "$FX_REPO" "TMPDIR=$FX_TMP" "_SLOPOPS_CI_ACTIVE_REPO=$FX_REPO" --
assert_rc 1 "same-repo recursion guard fails closed"
assert_match "Refusing nested recursive invocation" "recursion guard msg"

find /tmp -maxdepth 1 -type d -name 'so-u.*' 2>/dev/null | LC_ALL=C sort > "$AFTER_SO_TMP"
if ! diff -u "$BEFORE_SO_TMP" "$AFTER_SO_TMP" >/dev/null; then
  diff -u "$BEFORE_SO_TMP" "$AFTER_SO_TMP" >&2 || true
  fail "leaked /tmp/so-u.* UNITTEST_TMPDIR detected"
fi
pass "same-repo recursion guard and zero leaked /tmp/so-u.* directories"

printf '\nALL %d SLOPOPS CI-LOCAL REGRESSION GROUPS PASSED\n' "$PASS_COUNT"
