#!/usr/bin/env bash
# Local CI verification suite for SlopOps (R2 fail-closed).
# Runs fail-fast gitleaks override preflight, symlink, Bash/Python syntax,
# Omarchy plugin manifest, Qt6 QML syntax, unittest (including Node and headless
# Quickshell when available), offline R2 CI self-test, and fail-closed O_NOFOLLOW
# gitleaks checks.
# Scrub any inherited exported shell functions (BASH_FUNC_*) and hostile shell
# options BEFORE enabling strict mode or invoking builtins/binaries so callers
# cannot shadow set, unset, builtin, command, compgen, read, true, :, shopt,
# export, exec, env, find, bash, git, python3, or gitleaks — even under
# simultaneous shadowing, TMOUT, hostile SHELLOPTS/BASHOPTS, or
# POSIXLY_CORRECT smuggling.
POSIXLY_CORRECT=1
unset -f -- unset builtin command compgen read set true : shopt export exec 2>/dev/null || :
set +o posix +o errexit +o nounset +o pipefail +o allexport +o noclobber +o noglob +o keyword +o xtrace +o verbose +o monitor +o errtrace +o functrace +o physical +o histexpand
builtin export -n -- SHELLOPTS BASHOPTS 2>/dev/null || builtin true
builtin unset -v -- POSIXLY_CORRECT TMOUT BASH_COMPAT PS4 GLOBIGNORE FUNCNEST EXECIGNORE
builtin shopt -u inherit_errexit nocasematch nocaseglob nullglob failglob dotglob extglob globstar localvar_inherit localvar_unset lastpipe xpg_echo expand_aliases execfail extdebug cdable_vars assoc_expand_once array_expand_once varredir_close bash_source_fullpath compat31 compat32 compat40 compat41 compat42 compat43 compat44 2>/dev/null || builtin true
# Bash 5.3 closes the descriptor named by BASH_XTRACEFD when unset; preserve
# any open standard FDs (0/1/2) via plain `exec` (never `builtin exec`, which
# does not persist {var} redirections) and leave closed FDs closed.
if [[ -n "${BASH_XTRACEFD+x}" ]]; then
  _fleet_ci_fd0="" _fleet_ci_fd1="" _fleet_ci_fd2=""
  if { builtin true 9<&0; } 2>/dev/null; then exec {_fleet_ci_fd0}<&0; fi
  if { builtin true 9>&1; } 2>/dev/null; then exec {_fleet_ci_fd1}>&1; fi
  if { builtin true 9>&2; }; then exec {_fleet_ci_fd2}>&2; fi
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
builtin unset -v -- _fleet_ci_fn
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
    builtin printf 'ERROR [ci-local]: required env binary not found for residual BASH_FUNC_* check\n' >&2
    builtin exit 1
  fi
fi
while IFS= builtin read -r -d '' _fleet_ci_env || [[ -n "$_fleet_ci_env" ]]; do
  if [[ "${_fleet_ci_env%%=*}" == BASH_FUNC_* ]]; then
    builtin printf 'ERROR [ci-local]: refusing residual BASH_FUNC_* environment variable: %s\n' "${_fleet_ci_env%%=*}" >&2
    builtin exit 1
  fi
done < <("$_fleet_ci_env_bin" -0)
builtin wait "$!"
builtin unset -v -- _fleet_ci_env _fleet_ci_env_bin _fleet_ci_fn

builtin unset -v -- CDPATH BASH_ENV ENV GLOBIGNORE FUNCNEST EXECIGNORE BASH_COMPAT \
  TAR_OPTIONS UNZIP UNZIPOPT GZIP BZIP BZIP2 XZ_OPT XZ_DEFAULTS \
  SHELLCHECK_OPTS UV_THREADPOOL_SIZE \
  DISPLAY WAYLAND_DISPLAY DBUS_SESSION_BUS_ADDRESS \
  HYPRLAND_INSTANCE_SIGNATURE SWAYSOCK XDG_CURRENT_DESKTOP \
  TMP TEMP CI_TMPDIR TMP_WORK UNITTEST_TMPDIR \
  _fleet_ci_fd0 _fleet_ci_fd1 _fleet_ci_fd2

# Dynamically scrub ambient GIT_*, GITLEAKS_*, PYTHON*, NODE_*, BUN_*,
# NPM_*, npm_*, and non-CI SLOPOPS_* overrides so syntax checks, tests,
# and secret scans never inherit host state.
for _ci_var in \
  "${!GIT_@}" "${!GITLEAKS_@}" "${!PYTHON@}" \
  "${!NODE_@}" "${!BUN_@}" "${!NPM_@}" "${!npm_@}"; do
  builtin unset -v -- "$_ci_var"
done
for _ci_var in "${!SLOPOPS_@}"; do
  case "$_ci_var" in
    SLOPOPS_CI_*|SLOPOPS_REQUIRE_*|SLOPOPS_SHELLCHECK_STRICT) ;;
    *) builtin unset -v -- "$_ci_var" ;;
  esac
done
builtin unset -v -- _ci_var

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
  FLEET_CI_REPO_DIR             Alternate repository root override
  SLOPOPS_CI_STRICT=1           Equivalent to --strict (0|1)
  FLEET_CI_STRICT=1             Equivalent to --strict (0|1)
  SLOPOPS_CI_SKIP_GITLEAKS=1    Equivalent to --skip-gitleaks (0|1; forbidden under --strict)
  FLEET_CI_SKIP_GITLEAKS=1      Equivalent to --skip-gitleaks (0|1; forbidden under --strict)
  SLOPOPS_CI_CHECK_TAG=<tag>    Equivalent to --check-tag <tag>
  FLEET_CI_CHECK_TAG=<tag>      Equivalent to --check-tag <tag>
  SLOPOPS_REQUIRE_OMARCHY=1     Require `omarchy plugin validate` (0|1)
  SLOPOPS_REQUIRE_QMLLINT=1     Require Qt6 `qmllint` (0|1)
  SLOPOPS_REQUIRE_NODE=1        Require Node.js `lib.js` unit tests (0|1)
  SLOPOPS_REQUIRE_QUICKSHELL=1  Require headless Quickshell runtime test (0|1)
  SLOPOPS_REQUIRE_GITLEAKS=1    Forbid --skip-gitleaks even outside --strict (0|1)
  FLEET_CI_REQUIRE_GITLEAKS=1   Forbid --skip-gitleaks even outside --strict (0|1)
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

byte_len() {
  (LC_ALL=C; printf '%d\n' "${#1}")
}

bootstrap_path() {
  local new_path="" entry entry_norm rest home_clean="${HOME:-}"
  local caller_valid=0
  while [[ "$home_clean" == *"//"* ]]; do
    home_clean="${home_clean//\/\//\/}"
  done
  while [[ "$home_clean" != "/" && "$home_clean" == */ ]]; do
    home_clean="${home_clean%/}"
  done
  local -a preferred=()
  local -a fallback=()
  local -a deferred_shims=()
  local -a home_deferred_shims=()
  if [[ -n "$home_clean" \
    && "$home_clean" == /* \
    && "$home_clean" != "/" \
    && "$home_clean" != *:* \
    && "$home_clean" != *$'\n'* \
    && "$home_clean" != *$'\r'* \
    && "${home_clean}/" != *"/./"* \
    && "${home_clean}/" != *"/../"* \
    && ! -L "$home_clean" \
    && -d "$home_clean" ]]; then
    preferred=(
      "$home_clean/.local/bin"
    )
    fallback=(
      "$home_clean/.bun/bin"
      "$home_clean/.cargo/bin"
      "$home_clean/.local/share/pnpm"
    )
    for entry in \
      "$home_clean/.vite-plus/bin" \
      "$home_clean/.local/share/mise/shims" \
      "$home_clean/.asdf/shims"; do
      if [[ -d "$entry" ]]; then
        home_deferred_shims+=("$entry")
      fi
    done
  fi
  for entry in "${preferred[@]+"${preferred[@]}"}"; do
    if [[ -d "$entry" ]]; then
      case ":${new_path}:" in
        *":$entry:"*) ;;
        *) new_path="${new_path:+$new_path:}$entry" ;;
      esac
    fi
  done
  rest="${PATH:-}"
  if [[ -n "$rest" ]]; then
    rest="${rest}:"
    while [[ -n "$rest" ]]; do
      entry="${rest%%:*}"
      rest="${rest#*:}"
      # Drop empty, relative/CWD, CR/LF, root, or '/.'/'/..' entries so tools
      # never resolve from CWD or tainted PATH segments.
      [[ -n "$entry" && "$entry" == /* && "$entry" != *$'\n'* && "$entry" != *$'\r'* ]] || continue
      entry_norm="$entry"
      while [[ "$entry_norm" == *"//"* ]]; do
        entry_norm="${entry_norm//\/\//\/}"
      done
      while [[ "$entry_norm" != "/" && "$entry_norm" == */ ]]; do
        entry_norm="${entry_norm%/}"
      done
      [[ "$entry_norm" != "/" \
        && "${entry_norm}/" != *"/./"* \
        && "${entry_norm}/" != *"/../"* ]] || continue
      caller_valid=1
      case "$entry_norm" in
        */mise/shims|*/.asdf/shims|*/.vite-plus/bin)
          deferred_shims+=("$entry_norm")
          continue
          ;;
      esac
      case ":${new_path}:" in
        *":$entry_norm:"*) ;;
        *) new_path="${new_path:+$new_path:}$entry_norm" ;;
      esac
    done
  fi
  # Only fall back to /usr/bin:/bin when caller supplied zero valid absolute PATH
  # entries, preserving explicit allowlist PATHs while preventing PATH="" (CWD)
  # or missing core tools (e.g. cat in --help). Append before fallbacks/shims.
  if (( caller_valid == 0 )); then
    for entry in /usr/bin /bin; do
      case ":${new_path}:" in
        *":$entry:"*) ;;
        *) new_path="${new_path:+$new_path:}$entry" ;;
      esac
    done
  fi
  for entry in "${fallback[@]+"${fallback[@]}"}"; do
    if [[ -d "$entry" ]]; then
      case ":${new_path}:" in
        *":$entry:"*) ;;
        *) new_path="${new_path:+$new_path:}$entry" ;;
      esac
    fi
  done
  for entry in "${deferred_shims[@]+"${deferred_shims[@]}"}" "${home_deferred_shims[@]+"${home_deferred_shims[@]}"}"; do
    case ":${new_path}:" in
      *":$entry:"*) ;;
      *) new_path="${new_path:+$new_path:}$entry" ;;
    esac
  done
  export PATH="$new_path"
}

# Sanitize PATH (drop relative/CWD/CR/LF entries, defer shims, guard colon/CR/LF/
# dot/'//'/symlink HOME) before invoking any external binary such as cat (in usage).
bootstrap_path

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
UNITTEST_TMPDIR=""
CLEANUP_DONE=0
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
  trap '' INT TERM HUP
  set +e
  safe_rm_dir "${UNITTEST_TMPDIR:-}"
  safe_rm_dir "${TMP_WORK:-}"
  safe_rm_dir "${CI_TMPDIR:-}"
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

# Resolve an executable regular file (or symlink to one) on PATH.
# Pairing `type -P` with `== /* && -f && -x` rejects relative paths,
# non-executable files, directories, and FIFOs.
resolve_exec() {
  local name="$1" p
  p="$(type -P -- "$name" 2>/dev/null || true)"
  if [[ -n "$p" && "$p" == /* && -f "$p" && -x "$p" ]]; then
    printf '%s' "$p"
    return 0
  fi
  return 1
}

resolve_python3() {
  local rest="${PATH:-}" d d_norm cand resolved readlink_bin=""
  if readlink_bin="$(resolve_exec readlink)"; then
    :
  elif [[ -f /usr/bin/readlink && -x /usr/bin/readlink ]]; then
    readlink_bin="/usr/bin/readlink"
  elif [[ -f /bin/readlink && -x /bin/readlink ]]; then
    readlink_bin="/bin/readlink"
  fi
  [[ -n "$rest" ]] || die "Required non-shim tool not found on PATH: python3"
  rest="${rest}:"
  while [[ -n "$rest" ]]; do
    d="${rest%%:*}"
    rest="${rest#*:}"
    [[ -n "$d" && "$d" == /* && "$d" != *$'\n'* && "$d" != *$'\r'* ]] || continue
    d_norm="$d"
    while [[ "$d_norm" == *"//"* ]]; do
      d_norm="${d_norm//\/\//\/}"
    done
    while [[ "$d_norm" != "/" && "$d_norm" == */ ]]; do
      d_norm="${d_norm%/}"
    done
    [[ "$d_norm" != "/" \
      && "${d_norm}/" != *"/./"* \
      && "${d_norm}/" != *"/../"* ]] || continue
    case "$d_norm" in
      */mise/shims|*/.asdf/shims|*/.vite-plus/bin) continue ;;
    esac
    cand="$d_norm/python3"
    [[ -f "$cand" && -x "$cand" ]] || continue
    if [[ -n "$readlink_bin" ]]; then
      resolved="$("$readlink_bin" -f -- "$cand" 2>/dev/null || true)"
      [[ -n "$resolved" && -f "$resolved" && -x "$resolved" ]] || continue
      case "$resolved" in
        */mise/shims/*|*/.asdf/shims/*|*/.vite-plus/bin/*) continue ;;
      esac
      case "${resolved##*/}" in
        mise|asdf|vp) continue ;;
      esac
    else
      [[ ! -L "$cand" ]] || continue
    fi
    PYTHON3_BIN="$cand"
    return 0
  done
  die "Required non-shim tool not found on PATH: python3"
}

resolve_exec bash >/dev/null || die "bash is required on PATH"
PYTHON3_BIN=""
resolve_python3

# Validate directory paths via Python (trailing-slash, newline, writability, and ancestor-symlink safe).
validate_dir_py() {
  local mode="$1" raw="$2" label="$3"
  "$PYTHON3_BIN" -I -B - "$mode" "$raw" "$label" <<'PY'
import os
import stat
import sys

mode, raw, label = sys.argv[1], sys.argv[2], sys.argv[3]
if not raw:
    sys.stderr.write(f"ERROR [ci-local]: {label} is empty\n")
    sys.exit(1)
if "\n" in raw or "\r" in raw:
    sys.stderr.write(f"ERROR [ci-local]: refusing newline in {label}\n")
    sys.exit(1)

trimmed = raw.rstrip("/") or "/"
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
    st = None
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
    if st is None or not stat.S_ISDIR(st.st_mode):
        sys.stderr.write(f"ERROR [ci-local]: {label} is not a directory: {raw}\n")
        sys.exit(1)
    canon = os.path.realpath(trimmed, strict=True)
    norm = os.path.normpath(trimmed)
    if "\n" in canon or "\r" in canon:
        sys.stderr.write(f"ERROR [ci-local]: refusing newline in canonical {label}\n")
        sys.exit(1)
    if canon != norm or canon == "/":
        sys.stderr.write(f"ERROR [ci-local]: refusing {label} resolving through symlink or root: {raw} -> {canon}\n")
        sys.exit(1)
    if not os.access(canon, os.R_OK | os.W_OK | os.X_OK):
        sys.stderr.write(f"ERROR [ci-local]: {label} is not readable/writable/searchable: {raw}\n")
        sys.exit(1)
    sys.stdout.write(canon)
elif mode in ("absdir", "dir"):
    if mode == "absdir":
        if not os.path.isabs(trimmed):
            sys.stderr.write(f"ERROR [ci-local]: {label} must be an absolute path: {raw}\n")
            sys.exit(1)
        if ".." in [p for p in trimmed.split("/") if p]:
            sys.stderr.write(f"ERROR [ci-local]: refusing '..' component in {label}: {raw}\n")
            sys.exit(1)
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
    if "\n" in canon or "\r" in canon or canon == "/":
        sys.stderr.write(f"ERROR [ci-local]: refusing invalid canonical {label}\n")
        sys.exit(1)
    sys.stdout.write(canon)
else:
    sys.stderr.write(f"ERROR [ci-local]: unknown validation mode: {mode}\n")
    sys.exit(1)
PY
}

# Single-pass startup path validator (HOME, script/repo dirs, recursion guard,
# caller TMPDIR, optional HOME/.cache, and /tmp pre-check) in one python3 call.
bootstrap_paths_py() {
  "$PYTHON3_BIN" -I -B - \
    "${HOME:-}" \
    "$SCRIPT_PARENT" \
    "${SLOPOPS_CI_REPO_DIR:-}" \
    "${FLEET_CI_REPO_DIR:-}" \
    "${_SLOPOPS_CI_ACTIVE_REPO:-}" \
    "${TMPDIR:-}" <<'PY'
import os
import stat
import sys

home_raw, script_parent, env_slop_repo, env_fleet_repo, active_repo, tmpdir_raw = sys.argv[1:7]


def die(msg):
    sys.stderr.write(f"ERROR [ci-local]: {msg}\n")
    sys.exit(1)


def validate_dir(mode, raw, label):
    if not raw:
        die(f"{label} is empty")
    if "\n" in raw or "\r" in raw:
        die(f"refusing newline in {label}")
    trimmed = raw.rstrip("/") or "/"
    if trimmed == "/":
        die(f"refusing root directory as {label}")

    if mode == "tmpdir":
        if not os.path.isabs(trimmed):
            die(f"{label} must be an absolute path: {raw}")
        parts = [p for p in trimmed.split("/") if p]
        if ".." in parts:
            die(f"refusing '..' component in {label}: {raw}")
        cur = ""
        st = None
        for part in parts:
            cur = f"{cur}/{part}"
            try:
                st = os.lstat(cur)
            except OSError as exc:
                die(f"{label} path inaccessible ({cur}): {exc}")
            if stat.S_ISLNK(st.st_mode):
                die(f"refusing symlinked {label} or symlink component: {raw} ({cur})")
        if st is None or not stat.S_ISDIR(st.st_mode):
            die(f"{label} is not a directory: {raw}")
        canon = os.path.realpath(trimmed, strict=True)
        norm = os.path.normpath(trimmed)
        if "\n" in canon or "\r" in canon:
            die(f"refusing newline in canonical {label}")
        if canon != norm or canon == "/":
            die(f"refusing {label} resolving through symlink or root: {raw} -> {canon}")
        if not os.access(canon, os.R_OK | os.W_OK | os.X_OK):
            die(f"{label} is not readable/writable/searchable: {raw}")
        return canon

    if mode == "absdir":
        if not os.path.isabs(trimmed):
            die(f"{label} must be an absolute path: {raw}")
        if ".." in [p for p in trimmed.split("/") if p]:
            die(f"refusing '..' component in {label}: {raw}")
    try:
        st = os.lstat(trimmed)
    except OSError as exc:
        die(f"{label} does not exist: {raw} ({exc})")
    if stat.S_ISLNK(st.st_mode):
        die(f"refusing symlink {label}: {raw}")
    if not stat.S_ISDIR(st.st_mode):
        die(f"{label} is not a directory: {raw}")
    canon = os.path.realpath(trimmed, strict=True)
    if "\n" in canon or "\r" in canon or canon == "/":
        die(f"refusing invalid canonical {label}")
    return canon


canon_home = validate_dir("absdir", home_raw, "HOME")
script_dir = validate_dir("dir", script_parent, "script directory")
script_repo_dir = validate_dir("dir", os.path.join(script_dir, ".."), "script repository directory")
raw_repo_dir = env_slop_repo or env_fleet_repo or script_repo_dir
repo_dir = validate_dir("dir", raw_repo_dir, "repository directory")

if active_repo == repo_dir:
    die(f"Refusing nested recursive invocation on {repo_dir}")

tmp_canon = ""
if tmpdir_raw:
    tmp_canon = validate_dir("tmpdir", tmpdir_raw, "TMPDIR")
    if tmp_canon == repo_dir or tmp_canon.startswith(repo_dir + "/"):
        die(f"Refusing TMPDIR inside repository directory: {tmp_canon} (repo: {repo_dir})")

cache_canon = ""
if not tmp_canon or not tmp_canon.startswith(canon_home + "/"):
    cache_dir = os.path.join(canon_home, ".cache")
    if cache_dir == repo_dir or cache_dir.startswith(repo_dir + "/"):
        die(f"Refusing cache directory inside repository directory: {cache_dir}")
    if os.path.islink(cache_dir):
        die(f"Refusing symlinked cache directory: {cache_dir}")
    if os.path.exists(cache_dir) and not os.path.isdir(cache_dir):
        die(f"Cache path exists and is not a directory: {cache_dir}")
    try:
        os.makedirs(cache_dir, exist_ok=True)
    except OSError as exc:
        die(f"Failed to create cache directory {cache_dir}: {exc}")
    cache_canon = validate_dir("tmpdir", cache_dir, "cache directory")
    if cache_canon == repo_dir or cache_canon.startswith(repo_dir + "/"):
        die(f"Refusing cache directory inside repository directory: {cache_canon}")

sys_tmp_canon = ""
try:
    st_tmp = os.lstat("/tmp")
    if stat.S_ISDIR(st_tmp.st_mode) and not stat.S_ISLNK(st_tmp.st_mode):
        c_tmp = os.path.realpath("/tmp", strict=True)
        if c_tmp == "/tmp" and os.access(c_tmp, os.R_OK | os.W_OK | os.X_OK):
            sys_tmp_canon = c_tmp
except OSError:
    sys_tmp_canon = ""

sys.stdout.write(f"{canon_home}\0{repo_dir}\0{tmp_canon}\0{cache_canon}\0{sys_tmp_canon}\0")
PY
}

SCRIPT_SOURCE="${BASH_SOURCE[0]}"
[[ -f "$SCRIPT_SOURCE" && ! -L "$SCRIPT_SOURCE" ]] || die "Refusing missing or symlinked script path: $SCRIPT_SOURCE"
SCRIPT_PARENT="$(dirname -- "$SCRIPT_SOURCE")"

# Read batched validated paths synchronously from one python3 startup.
CANON_HOME=""
REPO_DIR=""
tmp_canon=""
cache_canon=""
SYS_TMP_CANON=""
_val_read_rc=0
{
  IFS= read -r -d '' CANON_HOME \
    && IFS= read -r -d '' REPO_DIR \
    && IFS= read -r -d '' tmp_canon \
    && IFS= read -r -d '' cache_canon \
    && IFS= read -r -d '' SYS_TMP_CANON
} < <(bootstrap_paths_py) || _val_read_rc=$?
_val_py_rc=0
wait "$!" || _val_py_rc=$?
(( _val_py_rc == 0 )) || exit 1
if (( _val_read_rc != 0 )) || [[ -z "$CANON_HOME" || -z "$REPO_DIR" ]]; then
  die "Failed to parse validated startup paths"
fi
builtin unset -v -- _val_read_rc _val_py_rc

export _SLOPOPS_CI_ACTIVE_REPO="$REPO_DIR"

# Validate caller TMPDIR BEFORE changing directory. Fail closed on invalid,
# symlinked, ancestor-symlinked, relative, '..', '/', unwritable, or in-repo TMPDIR.
# Adopt caller TMPDIR directly (never deleting it on exit) only when disk-backed
# inside canonical $HOME; otherwise upgrade cleanly to a private 0700 dir under $CANON_HOME/.cache.
use_caller_tmp=0
if [[ -n "$tmp_canon" && "$tmp_canon" == "$CANON_HOME/"* ]]; then
  tmp_fs="$(LC_ALL=C stat -f -c '%T' -- "$tmp_canon" 2>/dev/null || true)"
  if [[ -n "$tmp_fs" && "$tmp_fs" != "tmpfs" && "$tmp_fs" != "ramfs" ]]; then
    export TMPDIR="$tmp_canon"
    use_caller_tmp=1
  fi
fi
if (( use_caller_tmp == 0 )); then
  if [[ -z "$cache_canon" ]]; then
    cache_dir="$CANON_HOME/.cache"
    if [[ "$cache_dir" == "$REPO_DIR" || "$cache_dir" == "$REPO_DIR/"* ]]; then
      die "Refusing cache directory inside repository directory: $cache_dir"
    fi
    [[ ! -L "$cache_dir" ]] || die "Refusing symlinked cache directory: $cache_dir"
    if [[ -e "$cache_dir" && ! -d "$cache_dir" ]]; then
      die "Cache path exists and is not a directory: $cache_dir"
    fi
    mkdir -p -- "$cache_dir"
    cache_canon="$(validate_dir_py tmpdir "$cache_dir" "cache directory")"
    if [[ "$cache_canon" == "$REPO_DIR" || "$cache_canon" == "$REPO_DIR/"* ]]; then
      die "Refusing cache directory inside repository directory: $cache_canon"
    fi
  fi
  old_umask="$(umask)"
  umask 077
  CI_TMPDIR="$(mktemp -d -- "$cache_canon/slopops-ci.XXXXXX")"
  umask "$old_umask"
  [[ -d "$CI_TMPDIR" && ! -L "$CI_TMPDIR" ]] || die "Failed to create private temporary directory"
  export TMPDIR="$CI_TMPDIR"
fi
if [[ "$TMPDIR" == "$REPO_DIR" || "$TMPDIR" == "$REPO_DIR/"* ]]; then
  die "Refusing TMPDIR inside repository directory: $TMPDIR (repo: $REPO_DIR)"
fi

old_umask="$(umask)"
umask 077
TMP_WORK="$(mktemp -d -- "$TMPDIR/slopops-work.XXXXXX")"
[[ -d "$TMP_WORK" && ! -L "$TMP_WORK" ]] || die "Failed to create private work directory"
PYCACHE_DIR="$TMP_WORK/pycache"
EMPTY_IGNORE="$TMP_WORK/empty.gitleaksignore"
mkdir -p -m 700 -- \
  "$PYCACHE_DIR" \
  "$TMP_WORK/tmp" \
  "$TMP_WORK/wt-scan" \
  "$TMP_WORK/xdg/cache" \
  "$TMP_WORK/xdg/state" \
  "$TMP_WORK/xdg/config" \
  "$TMP_WORK/xdg/data" \
  "$TMP_WORK/xdg/runtime"
: > "$EMPTY_IGNORE"
umask "$old_umask"

export TMPDIR="$TMP_WORK/tmp"
export TMP="$TMP_WORK/tmp"
export TEMP="$TMP_WORK/tmp"
export XDG_CACHE_HOME="$TMP_WORK/xdg/cache"
export XDG_STATE_HOME="$TMP_WORK/xdg/state"
export XDG_CONFIG_HOME="$TMP_WORK/xdg/config"
export XDG_DATA_HOME="$TMP_WORK/xdg/data"
export XDG_RUNTIME_DIR="$TMP_WORK/xdg/runtime"

cd -- "$REPO_DIR"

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

IN_GIT_REPO=0
GIT_REPO_CHECKED=0
detect_git_repo() {
  IN_GIT_REPO=0
  GIT_REPO_CHECKED=1
  if [[ -e "$REPO_DIR/.git" || -L "$REPO_DIR/.git" ]]; then
    [[ ! -L "$REPO_DIR/.git" ]] || die "Refusing symlinked .git in repository root: $REPO_DIR/.git"
    [[ -d "$REPO_DIR/.git" || -f "$REPO_DIR/.git" ]] || die "Refusing non-regular/non-directory .git in repository root: $REPO_DIR/.git"
    resolve_exec git >/dev/null || die "Repository contains .git but git is not found on PATH"
    local git_top canon_top
    git_top="$(git rev-parse --show-toplevel)" || die "Failed to inspect git repository at $REPO_DIR"
    if [[ "$git_top" == "$REPO_DIR" && ! -L "$git_top" && -d "$git_top" ]]; then
      canon_top="$git_top"
    else
      canon_top="$(validate_dir_py dir "$git_top" "git toplevel")"
    fi
    [[ "$canon_top" == "$REPO_DIR" ]] || die "git toplevel ($canon_top) does not match repository root ($REPO_DIR)"
    IN_GIT_REPO=1
  fi
}

check_no_gitleaks_overrides() {
  local p
  for p in .gitleaks.toml .gitleaksignore; do
    if [[ -e "$p" || -L "$p" ]]; then
      die "Unexpected gitleaks override file in repository root: $p"
    fi
  done

  local nested_file="$TMP_WORK/gitleaks-overrides.nul"
  find . \
    \( -type d \( -name '.git' -o -path './target' -o -name 'node_modules' -o -name '.next' -o -name '.turbo' -o -name '.venv' \) -prune \) \
    -o \( -name '.gitleaks.toml' -o -name '.gitleaksignore' \) -print0 > "$nested_file" \
    || die "find failed while checking gitleaks overrides"
  if [[ -s "$nested_file" ]]; then
    printf 'ERROR [ci-local]: Unexpected gitleaks override file in repository:\n' >&2
    local item
    while IFS= read -r -d '' item || [[ -n "$item" ]]; do
      printf '  %s\n' "$item" >&2
    done < "$nested_file"
    return 1
  fi

  detect_git_repo
  if (( IN_GIT_REPO == 1 )); then
    local tracked_list="$TMP_WORK/git-ls-files.nul"
    git ls-files -z > "$tracked_list" || die "git ls-files -z failed while checking gitleaks overrides"
    local rel bad_found=0
    while IFS= read -r -d '' rel || [[ -n "$rel" ]]; do
      case "/$rel/" in
        */.gitleaks.toml/*|*/.gitleaksignore/*)
          if (( bad_found == 0 )); then
            printf 'ERROR [ci-local]: Unexpected tracked gitleaks override file in git index:\n' >&2
            bad_found=1
          fi
          printf '  %s\n' "$rel" >&2
          ;;
      esac
    done < "$tracked_list"
    (( bad_found == 0 )) || return 1
  fi

  printf 'No gitleaks override files found.\n'
}

# Stage working-tree or non-git files into $TMP_WORK/wt-scan using strict dual-dir_fd
# + O_NOFOLLOW + O_NONBLOCK traversal on BOTH source and destination, failing closed
# on ALL symlinks (leaf, broken, ancestor), FIFOs/non-regular files, '..' traversal,
# absolute paths, symlink escapes, and inode swaps.
copy_for_scan_batch() {
  local mode="$1"
  local tracked_list="$2"
  local untracked_list="$3"
  "$PYTHON3_BIN" -I -B - "$mode" "$REPO_DIR" "$TMP_WORK/wt-scan" "$tracked_list" "$untracked_list" <<'PY'
import os
import shutil
import stat
import sys

if not (hasattr(os, "O_NOFOLLOW") and hasattr(os, "O_DIRECTORY") and hasattr(os, "O_NONBLOCK")):
    sys.stderr.write("ERROR [ci-local]: os.O_NOFOLLOW/O_DIRECTORY/O_NONBLOCK are required for safe secret-scan staging\n")
    sys.exit(1)

mode, repo_dir, scan_dir, tracked_path, untracked_path = sys.argv[1:6]
repo_prefix = repo_dir + os.sep

heavy_top_dirs = {"target"}
heavy_nested_dirs = {".git", "node_modules", ".next", ".turbo", ".venv"}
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
        if rel.startswith("./"):
            rel = rel[2:]
        if not rel:
            sys.stderr.write("ERROR [ci-local]: refusing empty relative path during secret scan\n")
            sys.exit(1)
        out.append(rel)
    return out


def is_heavy_untracked(parts):
    if len(parts) > 1 and parts[0] in heavy_top_dirs:
        return True
    return any(p in heavy_nested_dirs for p in parts[:-1])


dir_flags = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW | getattr(os, "O_CLOEXEC", 0)
leaf_flags = os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK | getattr(os, "O_CLOEXEC", 0)
dst_flags = os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW | getattr(os, "O_CLOEXEC", 0)


def stage_one(root_fd, scan_root_fd, rel):
    if not rel or rel.startswith("/") or rel == ".":
        sys.stderr.write(f"ERROR [ci-local]: refusing unsafe relative path during secret scan: {rel}\n")
        sys.exit(1)
    parts = rel.split("/")
    if any(p in ("", ".", "..") for p in parts):
        sys.stderr.write(f"ERROR [ci-local]: refusing unsafe path component during secret scan: {rel}\n")
        sys.exit(1)
    if any(p in override_names for p in parts):
        sys.stderr.write(f"ERROR [ci-local]: refusing gitleaks override file during secret scan: {rel}\n")
        sys.exit(1)

    cur_fd = root_fd
    dst_cur_fd = scan_root_fd
    leaf_fd = -1
    dst_fd = -1
    try:
        for comp in parts[:-1]:
            try:
                next_fd = os.open(comp, dir_flags, dir_fd=cur_fd)
            except OSError as exc:
                sys.stderr.write(
                    f"ERROR [ci-local]: refusing unsafe or symlinked directory component '{comp}' in {rel}: {exc}\n"
                )
                sys.exit(1)
            if cur_fd != root_fd:
                os.close(cur_fd)
            cur_fd = next_fd

        try:
            leaf_fd = os.open(parts[-1], leaf_flags, dir_fd=cur_fd)
        except OSError as exc:
            sys.stderr.write(
                f"ERROR [ci-local]: refusing symlink or unreadable file during secret scan: {rel} ({exc})\n"
            )
            sys.exit(1)

        st_fd = os.fstat(leaf_fd)
        if not stat.S_ISREG(st_fd.st_mode):
            sys.stderr.write(f"ERROR [ci-local]: refusing non-regular file during secret scan: {rel}\n")
            sys.exit(1)

        full = os.path.join(repo_dir, *parts)
        try:
            canon = os.path.realpath(full, strict=True)
            st_canon = os.lstat(canon)
        except OSError as exc:
            sys.stderr.write(
                f"ERROR [ci-local]: failed to canonicalize file during secret scan: {rel} ({exc})\n"
            )
            sys.exit(1)
        if canon != os.path.normpath(full) or not canon.startswith(repo_prefix):
            sys.stderr.write(
                f"ERROR [ci-local]: refusing file resolving outside repo or via symlink: {rel} -> {canon}\n"
            )
            sys.exit(1)
        if (st_fd.st_dev, st_fd.st_ino) != (st_canon.st_dev, st_canon.st_ino):
            sys.stderr.write(
                f"ERROR [ci-local]: refusing file whose inode changed during secret scan: {rel}\n"
            )
            sys.exit(1)

        for comp in parts[:-1]:
            try:
                os.mkdir(comp, 0o700, dir_fd=dst_cur_fd)
            except FileExistsError:
                pass
            next_dst_fd = os.open(comp, dir_flags, dir_fd=dst_cur_fd)
            if dst_cur_fd != scan_root_fd:
                os.close(dst_cur_fd)
            dst_cur_fd = next_dst_fd

        dst_fd = os.open(parts[-1], dst_flags, 0o600, dir_fd=dst_cur_fd)
        with os.fdopen(leaf_fd, "rb", closefd=True) as src:
            leaf_fd = -1
            with os.fdopen(dst_fd, "wb", closefd=True) as dst:
                dst_fd = -1
                shutil.copyfileobj(src, dst, length=1024 * 1024)
        return True
    finally:
        if dst_fd >= 0:
            os.close(dst_fd)
        if leaf_fd >= 0:
            os.close(leaf_fd)
        if dst_cur_fd != scan_root_fd:
            os.close(dst_cur_fd)
        if cur_fd != root_fd:
            os.close(cur_fd)


root_fd = os.open(repo_dir, dir_flags)
scan_root_fd = os.open(scan_dir, dir_flags)
try:
    seen = set()
    copied = 0

    for rel in read_nul_paths(tracked_path):
        if rel in seen:
            continue
        seen.add(rel)
        parts = rel.split("/")
        if ".git" in parts[:-1]:
            continue
        if stage_one(root_fd, scan_root_fd, rel):
            copied += 1

    for rel in read_nul_paths(untracked_path):
        if rel in seen:
            continue
        seen.add(rel)
        parts = rel.split("/")
        if is_heavy_untracked(parts):
            continue
        if stage_one(root_fd, scan_root_fd, rel):
            copied += 1
finally:
    os.close(scan_root_fd)
    os.close(root_fd)

sys.stdout.write(str(copied))
PY
}

run_gitleaks_git() {
  env -u GITLEAKS_CONFIG -u GITLEAKS_CONFIG_TOML \
    TMPDIR="$TMP_WORK/tmp" TMP="$TMP_WORK/tmp" TEMP="$TMP_WORK/tmp" \
    gitleaks git --no-banner --no-color --redact --ignore-gitleaks-allow \
    --gitleaks-ignore-path "$EMPTY_IGNORE" "$@"
}

run_gitleaks_dir() {
  env -u GITLEAKS_CONFIG -u GITLEAKS_CONFIG_TOML \
    TMPDIR="$TMP_WORK/tmp" TMP="$TMP_WORK/tmp" TEMP="$TMP_WORK/tmp" \
    gitleaks dir --max-archive-depth 2 --no-banner --no-color --redact \
    --ignore-gitleaks-allow --gitleaks-ignore-path "$EMPTY_IGNORE" "$@"
}

run_gitleaks_scan() {
  (( GIT_REPO_CHECKED == 1 )) || detect_git_repo
  safe_rm_dir "$TMP_WORK/wt-scan"
  mkdir -p -m 700 -- "$TMP_WORK/wt-scan"

  local scans_run=0
  local copied=0
  if (( IN_GIT_REPO == 1 )); then
    local staged_rc=0
    git diff --cached --quiet -- || staged_rc=$?
    if (( staged_rc == 1 )); then
      printf 'Scanning staged changes with gitleaks...\n'
      run_gitleaks_git --staged
      scans_run=$((scans_run + 1))
    elif (( staged_rc > 1 )); then
      die "git diff --cached --quiet failed with exit code $staged_rc"
    fi

    if git rev-parse --verify HEAD >/dev/null 2>&1; then
      printf 'Scanning HEAD commit history with gitleaks...\n'
      run_gitleaks_git --log-opts="HEAD"
      scans_run=$((scans_run + 1))
    fi

    local wt_tracked="$TMP_WORK/wt-tracked.nul"
    local wt_untracked="$TMP_WORK/wt-untracked.nul"
    git diff --no-renames -z --name-only --diff-filter=d > "$wt_tracked" \
      || die "git diff failed while collecting working-tree files for secret scan"
    git ls-files -z --others --exclude-standard > "$wt_untracked" \
      || die "git ls-files --others failed while collecting untracked files for secret scan"
    find . \
      \( -type d \( -name '.git' -o -path './target' -o -name 'node_modules' -o -name '.next' -o -name '.turbo' -o -name '.venv' \) -prune \) \
      -o \( ! -type d ! -type f ! -type l \) -print0 >> "$wt_untracked" \
      || die "find failed while checking non-regular files for secret scan"

    if [[ -s "$wt_tracked" || -s "$wt_untracked" ]]; then
      copied="$(copy_for_scan_batch git "$wt_tracked" "$wt_untracked")"
    else
      copied=0
    fi
    if (( copied > 0 )); then
      printf 'Scanning %d unstaged/untracked working-tree file(s) with gitleaks dir...\n' "$copied"
      run_gitleaks_dir -- "$TMP_WORK/wt-scan"
      scans_run=$((scans_run + 1))
    fi

    (( scans_run > 0 )) || die "No commits, staged changes, or working-tree files were scanned by gitleaks in $REPO_DIR"
  else
    local nongit_files="$TMP_WORK/nongit-files.nul"
    find . \
      \( -type d \( -name '.git' -o -path './target' -o -name 'node_modules' -o -name '.next' -o -name '.turbo' -o -name '.venv' \) -prune \) \
      -o \( ! -type d \) -print0 > "$nongit_files" \
      || die "find failed while collecting non-git files for secret scan"

    copied="$(copy_for_scan_batch nongit "" "$nongit_files")"
    (( copied > 0 )) || die "No files found to scan in non-git directory $REPO_DIR"
    printf 'Scanning %d non-git file(s) with gitleaks dir...\n' "$copied"
    run_gitleaks_dir -- "$TMP_WORK/wt-scan"
  fi
}

# Stage 0: Fail-fast gitleaks override preflight BEFORE check/test stages.
if (( SKIP_GITLEAKS == 0 )); then
  run_stage "gitleaks override preflight" check_no_gitleaks_overrides
  resolve_exec gitleaks >/dev/null \
    || die "gitleaks not found on PATH (pass --skip-gitleaks or SLOPOPS_CI_SKIP_GITLEAKS=1 outside --strict mode to bypass)"
else
  warn "Skipping gitleaks secret scan (--skip-gitleaks / SLOPOPS_CI_SKIP_GITLEAKS=1)"
fi

(( GIT_REPO_CHECKED == 1 )) || detect_git_repo

printf '[ci-local] repo=%s strict=%d gitleaks=%d tmpdir=%s\n' \
  "$REPO_DIR" "$STRICT" "$((1 - SKIP_GITLEAKS))" "$TMPDIR"

discover_all_files() {
  local bash_out="$1"
  local py_out="$2"
  local qml_out="$3"
  "$PYTHON3_BIN" -I -B - "$IN_GIT_REPO" "$bash_out" "$py_out" "$qml_out" <<'PY'
import os
import subprocess
import sys

in_git = sys.argv[1] == "1"
bash_out, py_out, qml_out = sys.argv[2:5]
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

bash_found, py_found, qml_found = [], [], []
for path in sorted(set(candidates)):
    if os.path.islink(path) or not os.path.isfile(path):
        continue
    base = os.path.basename(path)
    if base.endswith(".qml"):
        qml_found.append(path)
        continue
    if base.endswith(".sh"):
        bash_found.append(path)
        continue
    if base.endswith(".py"):
        py_found.append(path)
        continue
    try:
        with open(path, "rb") as f:
            first = f.readline(128)
    except OSError:
        continue
    if first.startswith(b"#!"):
        if b"bash" in first:
            bash_found.append(path)
        if b"python3" in first:
            py_found.append(path)

for out_path, items in ((bash_out, bash_found), (py_out, py_found), (qml_out, qml_found)):
    with open(out_path, "wb") as out:
        for p in items:
            out.write(os.fsencode(p) + b"\0")
PY
}

find_qt6_qmllint() {
  local cand ver
  local -a candidates=()
  for name in qmllint-qt6 qmllint6; do
    if cand="$(resolve_exec "$name")"; then
      candidates+=("$cand")
    fi
  done
  for fixed in /usr/lib/qt6/bin/qmllint /usr/lib64/qt6/bin/qmllint; do
    if [[ -f "$fixed" && -x "$fixed" ]]; then
      candidates+=("$fixed")
    fi
  done
  if cand="$(resolve_exec qmllint)"; then
    candidates+=("$cand")
  fi

  for cand in "${candidates[@]+"${candidates[@]}"}"; do
    [[ -f "$cand" && -x "$cand" ]] || continue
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
  for base in "${OMARCHY_PATH:-}" "$CANON_HOME/omarchy" "$CANON_HOME/.local/share/omarchy" "/usr/share/omarchy"; do
    [[ -n "$base" && "$base" == /* && "$base" != *$'\n'* && "$base" != *$'\r'* && "${base}/" != *"/../"* ]] || continue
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
    "$PYTHON3_BIN" -I -B - "$CHECK_TAG" <<'PY'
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
  links="$(find . \( -type d -name '.git' -prune \) -o -type l -print)"
  if [[ -n "$links" ]]; then
    printf 'Symlinks are forbidden in Omarchy plugin repositories:\n%s\n' "$links" >&2
    return 1
  fi
  printf 'Zero symlinks found.\n'
}
run_stage "zero symlinks" check_zero_symlinks

# Single-pass discovery of Bash, Python, and QML files.
discover_all_files "$TMP_WORK/bash.lst" "$TMP_WORK/python.lst" "$TMP_WORK/qml.lst"

# Stage 3: Bash syntax checks (+ optional shellcheck)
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

if resolve_exec shellcheck >/dev/null; then
  if (( SHELLCHECK_STRICT == 1 )); then
    run_stage "shellcheck (strict, ${#sh_files[@]} scripts)" shellcheck -- "${sh_files[@]}"
  else
    run_stage "shellcheck (advisory, ${#sh_files[@]} scripts)" bash -c 'shellcheck -- "$@" || true' _ "${sh_files[@]}"
  fi
fi

# Stage 4: Python syntax checks (no bytecode written into repo)
declare -a py_files=()
mapfile -d '' py_files < "$TMP_WORK/python.lst"
(( ${#py_files[@]} > 0 )) || die "No Python scripts found in $REPO_DIR"

check_python_syntax() {
  printf 'py_compile (%d files): %s\n' "${#py_files[@]}" "${py_files[*]}"
  "$PYTHON3_BIN" -I -B - "$PYCACHE_DIR" "${py_files[@]}" <<'PY'
import os
import py_compile
import sys

if len(sys.argv) < 3 or not sys.argv[1] or not os.path.isabs(sys.argv[1]):
    sys.stderr.write("ERROR [ci-local]: invalid pycache prefix or empty python file list\n")
    sys.exit(1)
sys.pycache_prefix = sys.argv[1]
for path in sys.argv[2:]:
    try:
        py_compile.compile(path, doraise=True)
    except py_compile.PyCompileError as exc:
        sys.stderr.write(f"{exc.msg}\n")
        sys.exit(1)
    except OSError as exc:
        sys.stderr.write(f"{exc}\n")
        sys.exit(1)
PY
}
run_stage "python3 py_compile (${#py_files[@]} files)" check_python_syntax

# Stage 5: Omarchy plugin manifest validation (when omarchy CLI is installed)
if resolve_exec omarchy >/dev/null; then
  run_stage "omarchy plugin validate" omarchy plugin validate "$REPO_DIR"
elif (( REQ_OMARCHY == 1 )); then
  die "omarchy CLI not found on PATH (required by --strict / SLOPOPS_REQUIRE_OMARCHY=1)"
else
  warn "omarchy CLI not installed; skipping 'omarchy plugin validate'"
fi

# Stage 6: Qt6 QML syntax lint (when Qt6 qmllint is installed)
declare -a qml_files=()
mapfile -d '' qml_files < "$TMP_WORK/qml.lst"
(( ${#qml_files[@]} > 0 )) || die "No QML files found in $REPO_DIR"

if QMLLINT_BIN="$(find_qt6_qmllint)"; then
  run_qt6_qmllint() {
    local help_text
    help_text="$("$QMLLINT_BIN" --help 2>&1 || true)"
    local -a qml_flags=()
    if [[ "$help_text" == *"--ignore-settings"* ]]; then
      qml_flags+=(--ignore-settings)
    fi
    if [[ "$help_text" == *"--only-explicit-categories"* ]] \
      && [[ "$help_text" =~ --syntax[[:space:]] ]]; then
      qml_flags+=(--only-explicit-categories --syntax error)
      if [[ "$help_text" =~ --syntax\.duplicate-ids[[:space:]] ]]; then
        qml_flags+=(--syntax.duplicate-ids error)
      fi
    else
      if [[ "$help_text" == *"--max-warnings"* ]]; then
        qml_flags+=(-W -1)
      fi
      local cat
      for cat in import unqualified missing-property missing-type unresolved-type unused-imports \
        block-scope-var-declaration var-used-before-declaration signal-handler-parameters attached-property-reuse; do
        if [[ "$help_text" =~ --${cat}[[:space:]] ]]; then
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
[[ -d tests ]] || die "No tests/test_*.py suite found in $REPO_DIR"
_has_py_tests=0
for _pf in "${py_files[@]}"; do
  case "$_pf" in
    ./tests/test_*.py|./tests/*/test_*.py|./tests/*/*/test_*.py)
      _has_py_tests=1
      break
      ;;
  esac
done
if (( _has_py_tests == 0 )); then
  [[ -n "$(find tests -maxdepth 3 -type f -name 'test_*.py' -print -quit)" ]] \
    || die "No tests/test_*.py suite found in $REPO_DIR"
fi
builtin unset -v -- _has_py_tests _pf

run_req_node="$REQ_NODE"
if (( run_req_node == 0 )) && resolve_exec node >/dev/null; then
  run_req_node=1
fi
run_req_quickshell="$REQ_QUICKSHELL"
if (( run_req_quickshell == 0 )) && resolve_exec quickshell >/dev/null && find_omarchy_shell_dir >/dev/null 2>&1; then
  run_req_quickshell=1
fi

# Keep unittest TMPDIR <=40 bytes so Quickshell's $XDG_RUNTIME_DIR/quickshell/by-pid/<pid>/ipc.sock
# stays well under Linux's 108-byte sockaddr_un.sun_path limit under fleet-ci/run-ci.sh.
unittest_tmp="$TMPDIR"
_ut_len="$(byte_len "$unittest_tmp")"
if (( _ut_len > 40 )); then
  sys_tmp_canon="${SYS_TMP_CANON:-}"
  if [[ -z "$sys_tmp_canon" ]]; then
    sys_tmp_canon="$(validate_dir_py tmpdir "/tmp" "/tmp")"
  fi
  if [[ "$sys_tmp_canon" == "$REPO_DIR" || "$sys_tmp_canon" == "$REPO_DIR/"* ]]; then
    die "Refusing unittest TMPDIR inside repository directory: $sys_tmp_canon"
  fi
  old_umask="$(umask)"
  umask 077
  UNITTEST_TMPDIR="$(mktemp -d -- "$sys_tmp_canon/so-u.XXXXXX")"
  umask "$old_umask"
  [[ -d "$UNITTEST_TMPDIR" && ! -L "$UNITTEST_TMPDIR" ]] || die "Failed to create private unittest temporary directory"
  if [[ "$UNITTEST_TMPDIR" == "$REPO_DIR" || "$UNITTEST_TMPDIR" == "$REPO_DIR/"* ]]; then
    die "Refusing unittest TMPDIR inside repository directory: $UNITTEST_TMPDIR"
  fi
  unittest_tmp="$UNITTEST_TMPDIR"
fi

run_unittests() {
  printf 'unittest env: SLOPOPS_REQUIRE_NODE=%s SLOPOPS_REQUIRE_QUICKSHELL=%s TMPDIR=%s\n' \
    "$run_req_node" "$run_req_quickshell" "$unittest_tmp"
  TMPDIR="$unittest_tmp" \
    TMP="$unittest_tmp" \
    TEMP="$unittest_tmp" \
    PYTHONDONTWRITEBYTECODE=1 \
    SLOPOPS_REQUIRE_NODE="$run_req_node" \
    SLOPOPS_REQUIRE_QUICKSHELL="$run_req_quickshell" \
    "$PYTHON3_BIN" -I -B - <<'PY'
import concurrent.futures
import os
import subprocess
import sys
import unittest

tests_dir = os.path.abspath("tests")
sys.path.insert(0, tests_dir)
loader = unittest.TestLoader()
suite = loader.discover("tests")

classes = []
seen = set()

def walk(s):
    for item in s:
        if isinstance(item, unittest.TestSuite):
            walk(item)
        else:
            cls = item.__class__
            qual = f"{cls.__module__}.{cls.__qualname__}"
            if qual not in seen:
                seen.add(qual)
                classes.append(qual)

walk(suite)

if len(classes) <= 1 or any(c.startswith("unittest.") for c in classes):
    result = unittest.TextTestRunner(verbosity=2).run(suite)
    raise SystemExit(0 if (result.wasSuccessful() and result.testsRun > 0) else 1)

max_workers = max(1, min(os.cpu_count() or 2, 4, len(classes)))
worker_code = (
    "import sys, unittest; "
    "sys.path.insert(0, sys.argv[1]); "
    "suite = unittest.defaultTestLoader.loadTestsFromName(sys.argv[2]); "
    "res = unittest.TextTestRunner(verbosity=2).run(suite); "
    "sys.exit(0 if (res.wasSuccessful() and res.testsRun > 0) else 1)"
)

def run_cls(qual):
    proc = subprocess.run(
        [sys.executable, "-I", "-B", "-c", worker_code, tests_dir, qual],
        capture_output=True,
        text=True,
    )
    return qual, proc.returncode, proc.stdout, proc.stderr

failed_workers = []
with concurrent.futures.ThreadPoolExecutor(max_workers=max_workers) as pool:
    for qual, rc, out, err in pool.map(run_cls, classes):
        if out:
            sys.stdout.write(out)
        if err:
            sys.stderr.write(err)
        if rc != 0:
            failed_workers.append((qual, rc))

if failed_workers:
    for qual, rc in failed_workers:
        sys.stderr.write(f"ERROR [ci-local]: unittest worker failed: {qual} (exit {rc})\n")
    raise SystemExit(1)
raise SystemExit(0)
PY
}
run_stage "python3 unittest suite" run_unittests
if [[ -n "${UNITTEST_TMPDIR:-}" ]]; then
  safe_rm_dir "$UNITTEST_TMPDIR"
  UNITTEST_TMPDIR=""
fi

# Stage 8: Offline R2 CI regression suite (when present; skipped only when --skip-gitleaks & gitleaks absent)
if [[ -e tests/test-ci-local.sh || -L tests/test-ci-local.sh ]]; then
  [[ -f tests/test-ci-local.sh && ! -L tests/test-ci-local.sh ]] \
    || die "tests/test-ci-local.sh missing or symlink"
  run_ci_local_tests() {
    TMPDIR="$TMP_WORK/tmp" TMP="$TMP_WORK/tmp" TEMP="$TMP_WORK/tmp" \
      bash -- tests/test-ci-local.sh
  }
  if (( SKIP_GITLEAKS == 1 )) && ! resolve_exec gitleaks >/dev/null; then
    warn "Skipping tests/test-ci-local.sh (--skip-gitleaks active and gitleaks is not on PATH)"
  else
    run_stage "tests/test-ci-local.sh" run_ci_local_tests
  fi
fi

# Stage 9: Post-test fail-closed gitleaks override check + secret scan
if (( SKIP_GITLEAKS == 0 )); then
  GIT_REPO_CHECKED=0
  run_stage "gitleaks override check" check_no_gitleaks_overrides
  run_stage "gitleaks secret scan" run_gitleaks_scan
fi

printf '\n[ci-local] ALL STAGES PASSED (%d stages)\n' "$stages_run"
