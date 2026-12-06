#!/usr/bin/env bash
# Idempotent installer for the slopops Omarchy bar plugin.
set -euo pipefail

usage() {
  cat <<'USAGE'
Usage: ./install.sh [options]

Install or update the slopops Omarchy bar plugin cleanly and idempotently.

Options:
  --no-enable           Install files and scaffold secrets without touching the bar
  --section <section>   Place widget in a specific bar section:
                        left, centerBegin, center, centerEnd, tray, or right
  --force               Overwrite an existing git-managed or unrecognized target dir
  -h, --help            Show this help and exit

Environment overrides:
  SLOPOPS_PLUGIN_DIR    Install target (default: $HOME/.config/omarchy/plugins/slopops)
  XDG_CONFIG_HOME       Base dir for slopops credentials (default: $HOME/.config)

Exit codes:
  0  Installed or updated successfully
  1  Installation or validation failed
  2  Invalid CLI usage or options
USAGE
}

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOME_NORM="${HOME%/}"
DEFAULT_TARGET="${HOME_NORM}/.config/omarchy/plugins/slopops"
TARGET="${SLOPOPS_PLUGIN_DIR:-$DEFAULT_TARGET}"
if [[ "${XDG_CONFIG_HOME:-}" == /* ]]; then
  CONFIG_DIR="${XDG_CONFIG_HOME%/}/slopops"
else
  CONFIG_DIR="${HOME_NORM}/.config/slopops"
fi

NO_ENABLE=0
SECTION=""
FORCE=0

while (( $# > 0 )); do
  case "$1" in
    -h|--help)
      usage
      exit 0
      ;;
    --no-enable)
      NO_ENABLE=1
      shift
      ;;
    --section)
      if (( $# < 2 )); then
        echo "ERROR: --section requires a value" >&2
        exit 2
      fi
      SECTION="$2"
      shift 2
      ;;
    --section=*)
      SECTION="${1#--section=}"
      shift
      ;;
    --force)
      FORCE=1
      shift
      ;;
    *)
      echo "ERROR: unknown option: $1 (try --help)" >&2
      exit 2
      ;;
  esac
done

if [[ -n "$SECTION" && ! "$SECTION" =~ ^(left|centerBegin|center|centerEnd|tray|right)$ ]]; then
  echo "ERROR: --section must be left, centerBegin, center, centerEnd, tray, or right" >&2
  exit 2
fi

fail() {
  echo "ERROR: $*" >&2
  exit 1
}

check_forbidden_path() {
  local cand="$1"
  [[ "$cand" != "/" ]] || fail "refusing to target '/'"
  [[ "$cand" != "$HOME_NORM" ]] || fail "refusing to target HOME: $cand"
  [[ "$cand" != "${HOME_NORM}/.config" ]] || fail "refusing to target ${HOME_NORM}/.config"
  [[ "$cand" != "${HOME_NORM}/.config/omarchy" ]] || fail "refusing to target ${HOME_NORM}/.config/omarchy"
  [[ "$cand" != "${HOME_NORM}/.config/omarchy/plugins" ]] || fail "refusing to target plugins root: $cand"
  if [[ "${XDG_CONFIG_HOME:-}" == /* ]]; then
    local xdg="${XDG_CONFIG_HOME%/}"
    [[ "$cand" != "$xdg" && "$cand" != "$xdg/omarchy" && "$cand" != "$xdg/omarchy/plugins" ]] ||
      fail "refusing to target XDG base directory: $cand"
  fi
}

validate_target_path() {
  local p="$1"
  [[ -n "$p" ]] || fail "SLOPOPS_PLUGIN_DIR cannot be empty"
  [[ "$p" == /* ]] || fail "SLOPOPS_PLUGIN_DIR must be an absolute path: $p"
  [[ "$p" != *"//"* ]] || fail "SLOPOPS_PLUGIN_DIR must not contain '//': $p"
  [[ ! "$p" =~ (^|/)\.\.?(/|$) ]] || fail "SLOPOPS_PLUGIN_DIR must not contain '.' or '..': $p"
  while [[ "$p" != "/" && "$p" == */ ]]; do
    p="${p%/}"
  done
  check_forbidden_path "$p"
  local canon
  canon="$(realpath -m -- "$p" 2>/dev/null || echo "$p")"
  check_forbidden_path "$canon"
  TARGET="$p"
}

is_slopops_dir() {
  local d="$1"
  [[ -f "$d/Ops.qml" ]] && return 0
  if [[ -f "$d/manifest.json" ]] && grep -Eq '"id"[[:space:]]*:[[:space:]]*"slopops"' "$d/manifest.json" 2>/dev/null; then
    return 0
  fi
  return 1
}

validate_target_path "$TARGET"

STAGE=""
BACKUP=""
SWAPPED=0

cleanup() {
  local rc=$?
  if (( rc != 0 && SWAPPED == 0 )) && [[ -n "$BACKUP" && -e "$BACKUP" && ! -e "$TARGET" ]]; then
    mv "$BACKUP" "$TARGET" 2>/dev/null || true
  fi
  if [[ -n "$STAGE" && -e "$STAGE" ]]; then
    rm -rf "$STAGE" 2>/dev/null || true
  fi
  if (( rc == 0 )) && [[ -n "$BACKUP" && -e "$BACKUP" ]]; then
    rm -rf "$BACKUP" 2>/dev/null || true
  fi
}
trap cleanup EXIT

WAS_UPGRADE=0
SAME_DIR=0

if [[ ! -L "$TARGET" && -e "$TARGET" ]]; then
  if [[ ! -d "$TARGET" ]]; then
    fail "target exists and is not a directory: $TARGET"
  fi
  real_target="$(realpath "$TARGET")"
  real_repo="$(realpath "$REPO_DIR")"
  if [[ "$real_target" == "$real_repo" ]]; then
    SAME_DIR=1
    WAS_UPGRADE=1
  else
    if [[ -e "$TARGET/.git" && $FORCE -eq 0 ]]; then
      fail "$TARGET is a git-managed plugin checkout; update it with 'omarchy plugin update slopops' or pass --force"
    fi
    if ! is_slopops_dir "$TARGET" && (( FORCE == 0 )); then
      fail "$TARGET already exists and does not look like a slopops install (pass --force to replace)"
    fi
    WAS_UPGRADE=1
  fi
elif [[ -L "$TARGET" ]]; then
  WAS_UPGRADE=1
fi

if (( SAME_DIR == 1 )); then
  echo "NOTE: Target matches source checkout ($TARGET); skipping file copy."
  if command -v omarchy >/dev/null 2>&1; then
    omarchy plugin validate "$TARGET" || fail "omarchy plugin validate failed on $TARGET"
  fi
else
  TARGET_PARENT="$(dirname "$TARGET")"
  mkdir -p "$TARGET_PARENT"
  STAGE="$(mktemp -d "${TARGET_PARENT}/.slopops.stage.XXXXXX")"

  for f in manifest.json Ops.qml lib.js LICENSE README.md secrets.env.example; do
    [[ ! -L "$REPO_DIR/$f" ]] || fail "symlinks are not allowed in source repo: $REPO_DIR/$f"
    [[ -f "$REPO_DIR/$f" ]] || fail "missing required runtime file: $REPO_DIR/$f"
    cp -P "$REPO_DIR/$f" "$STAGE/$f"
  done

  mkdir -p "$STAGE/bits" "$STAGE/tabs" "$STAGE/scripts"
  for f in "$REPO_DIR"/bits/*.qml; do
    [[ -L "$f" ]] && fail "symlinks are not allowed in source repo: $f"
    [[ -f "$f" ]] || continue
    cp -P "$f" "$STAGE/bits/$(basename "$f")"
  done
  for f in "$REPO_DIR"/tabs/*.qml; do
    [[ -L "$f" ]] && fail "symlinks are not allowed in source repo: $f"
    [[ -f "$f" ]] || continue
    cp -P "$f" "$STAGE/tabs/$(basename "$f")"
  done
  for f in "$REPO_DIR"/scripts/*; do
    base="$(basename "$f")"
    case "$base" in
      __pycache__|*.pyc|*.pyo|*.env|t3-mcp-token) continue ;;
    esac
    [[ -L "$f" ]] && fail "symlinks are not allowed in source repo: $f"
    [[ -f "$f" ]] || continue
    cp -P "$f" "$STAGE/scripts/$base"
  done

  chmod 0644 "$STAGE/scripts/_env.sh" "$STAGE/scripts/_http.py"
  chmod 0755 \
    "$STAGE/scripts/fleet.sh" \
    "$STAGE/scripts/issues.sh" \
    "$STAGE/scripts/posthog.sh" \
    "$STAGE/scripts/promote.sh" \
    "$STAGE/scripts/sentry.sh" \
    "$STAGE/scripts/status.sh" \
    "$STAGE/scripts/vercel.sh" \
    "$STAGE/scripts/t3envs"

  # Preserve legacy <target>/secrets.env only if it is a regular non-symlink file.
  if [[ ! -L "$TARGET" && -d "$TARGET" ]]; then
    if [[ -L "$TARGET/secrets.env" ]]; then
      echo "WARN: Refusing to copy symlinked legacy secrets file: $TARGET/secrets.env" >&2
    elif [[ -f "$TARGET/secrets.env" ]]; then
      (umask 077 && install -m 0600 "$TARGET/secrets.env" "$STAGE/secrets.env")
    fi
  fi

  bad_link="$(find "$STAGE" -type l -print -quit 2>/dev/null || true)"
  if [[ -n "$bad_link" ]]; then
    fail "symlinks are not allowed inside the plugin folder: $bad_link"
  fi

  if command -v omarchy >/dev/null 2>&1; then
    omarchy plugin validate "$STAGE" || fail "omarchy plugin validate failed on staged plugin"
  fi

  if [[ -L "$TARGET" ]]; then
    rm -f "$TARGET"
    mv "$STAGE" "$TARGET"
    SWAPPED=1
  elif [[ -e "$TARGET" ]]; then
    BACKUP="$(mktemp -d "${TARGET_PARENT}/.slopops.old.XXXXXX")"
    rmdir "$BACKUP"
    mv "$TARGET" "$BACKUP"
    mv "$STAGE" "$TARGET"
    SWAPPED=1
    rm -rf "$BACKUP"
    BACKUP=""
  else
    mv "$STAGE" "$TARGET"
    SWAPPED=1
  fi
  STAGE=""
  echo "OK: Installed slopops to $TARGET"
fi

# Scaffold XDG credentials file (0700 dir / 0600 file) only if no secrets.env exists yet.
if [[ ! -e "$CONFIG_DIR/secrets.env" && ! -L "$CONFIG_DIR/secrets.env" && ! -e "$TARGET/secrets.env" ]]; then
  if [[ -L "$CONFIG_DIR" ]]; then
    echo "WARN: Refusing to scaffold credentials inside symlinked directory: $CONFIG_DIR" >&2
  else
    (
      umask 077
      install -d -m 0700 "$CONFIG_DIR"
      install -m 0600 "$REPO_DIR/secrets.env.example" "$CONFIG_DIR/secrets.env"
    )
    echo "OK: Created credential template at $CONFIG_DIR/secrets.env (chmod 600)"
  fi
elif [[ -e "$CONFIG_DIR/secrets.env" ]]; then
  echo "NOTE: Kept existing credentials at $CONFIG_DIR/secrets.env"
elif [[ -e "$TARGET/secrets.env" ]]; then
  echo "NOTE: Preserved existing legacy credentials at $TARGET/secrets.env"
fi

if (( NO_ENABLE == 1 )); then
  echo "NOTE: Skipped enabling on bar (--no-enable)."
  exit 0
fi

if [[ "$TARGET" != "$DEFAULT_TARGET" ]]; then
  echo "NOTE: Custom SLOPOPS_PLUGIN_DIR ($TARGET) differs from Omarchy's plugin path ($DEFAULT_TARGET); skipping live shell enable."
  exit 0
fi

if ! command -v omarchy >/dev/null 2>&1 || ! command -v omarchy-shell >/dev/null 2>&1; then
  echo "NOTE: omarchy CLI not found on PATH; enable manually once Omarchy is available:"
  echo "  omarchy-shell shell rescanPlugins && omarchy plugin enable slopops"
  exit 0
fi

if ! omarchy-shell shell ping >/dev/null 2>&1; then
  echo "NOTE: omarchy-shell is not running; enable slopops once your session is active:"
  echo "  omarchy-shell shell rescanPlugins && omarchy plugin enable slopops"
  exit 0
fi

omarchy-shell shell rescanPlugins >/dev/null

discovered=0
for (( attempt = 0; attempt < 40; attempt++ )); do
  if omarchy-shell shell listPlugins 2>/dev/null | grep -Eq '"id"[[:space:]]*:[[:space:]]*"slopops"'; then
    discovered=1
    break
  fi
  sleep 0.05
done

if (( discovered == 0 )); then
  echo "WARN: omarchy-shell did not list 'slopops' after rescan; run manually:" >&2
  echo "  omarchy-shell shell rescanPlugins && omarchy plugin enable slopops" >&2
  exit 0
fi

if [[ -n "$SECTION" ]]; then
  omarchy plugin enable slopops --section "$SECTION"
else
  if ! omarchy bar put slopops >/dev/null 2>&1; then
    omarchy plugin enable slopops
  fi
fi

if (( WAS_UPGRADE == 1 )); then
  omarchy-shell shell reloadPlugins >/dev/null 2>&1 || true
fi

echo "OK: slopops is active on the Omarchy bar."
