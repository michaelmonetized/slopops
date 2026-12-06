#!/usr/bin/env bash
# Idempotent uninstaller for the slopops Omarchy bar plugin.
set -euo pipefail

usage() {
  cat <<'USAGE'
Usage: ./uninstall.sh [options]

Disable and remove the installed slopops Omarchy bar plugin safely and idempotently.

Options:
  --purge      Also remove local credentials (~/.config/slopops/secrets.env and t3-mcp-token)
  --force      Allow removing a git-managed checkout, source checkout, or unrecognized dir
  -h, --help   Show this help and exit

Environment overrides:
  SLOPOPS_PLUGIN_DIR    Installed plugin path (default: $HOME/.config/omarchy/plugins/slopops)
  XDG_CONFIG_HOME       Base dir for slopops credentials (default: $HOME/.config)

Exit codes:
  0  Uninstalled (or already absent)
  1  Safety refusal or removal failure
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

PURGE=0
FORCE=0

while (( $# > 0 )); do
  case "$1" in
    -h|--help)
      usage
      exit 0
      ;;
    --purge)
      PURGE=1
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

# Run all safety checks BEFORE disabling or mutating anything.
if [[ ! -L "$TARGET" && -e "$TARGET" ]]; then
  if [[ ! -d "$TARGET" ]]; then
    fail "target exists and is not a directory: $TARGET"
  fi
  real_target="$(realpath "$TARGET")"
  real_repo="$(realpath "$REPO_DIR")"
  if [[ "$real_target" == "$real_repo" && $FORCE -eq 0 ]]; then
    fail "refusing to delete source checkout ($TARGET); pass --force to override"
  fi
  if [[ -e "$TARGET/.git" && $FORCE -eq 0 ]]; then
    fail "$TARGET is a git-managed plugin checkout; remove it with 'omarchy plugin remove slopops' or pass --force"
  fi
  if ! is_slopops_dir "$TARGET" && (( FORCE == 0 )); then
    fail "$TARGET does not look like a slopops install (pass --force to remove)"
  fi
fi

shell_live=0
if [[ "$TARGET" == "$DEFAULT_TARGET" ]] \
  && command -v omarchy >/dev/null 2>&1 \
  && command -v omarchy-shell >/dev/null 2>&1 \
  && omarchy-shell shell ping >/dev/null 2>&1; then
  shell_live=1
fi

if [[ -e "$TARGET" || -L "$TARGET" ]]; then
  if (( shell_live == 1 )); then
    omarchy plugin disable slopops >/dev/null 2>&1 || true
  fi

  # Preserve/migrate legacy <target>/secrets.env when not purging (refuse symlinks).
  if (( PURGE == 0 )) && [[ ! -L "$TARGET" && -d "$TARGET" ]]; then
    if [[ -L "$TARGET/secrets.env" ]]; then
      echo "WARN: Refusing to migrate symlinked legacy secrets file: $TARGET/secrets.env" >&2
    elif [[ -f "$TARGET/secrets.env" ]]; then
      if [[ -L "$CONFIG_DIR" ]]; then
        if (( FORCE == 0 )); then
          fail "cannot migrate legacy $TARGET/secrets.env because $CONFIG_DIR is a symlink (move secrets manually or pass --force/--purge)"
        fi
        echo "WARN: Skipping migration of legacy secrets.env into symlinked directory: $CONFIG_DIR" >&2
      else
        (umask 077 && install -d -m 0700 "$CONFIG_DIR")
        if [[ -L "$CONFIG_DIR/secrets.env" ]]; then
          ts="$(date -u +%Y%m%d%H%M%S)"
          bak="$CONFIG_DIR/secrets.env.bak.$ts"
          n=1
          while [[ -e "$bak" || -L "$bak" ]]; do
            bak="$CONFIG_DIR/secrets.env.bak.${ts}-${n}"
            n=$(( n + 1 ))
          done
          (umask 077 && install -m 0600 "$TARGET/secrets.env" "$bak")
          echo "NOTE: $CONFIG_DIR/secrets.env is a symlink; backed up legacy secrets.env to $bak (chmod 600)"
        elif [[ ! -e "$CONFIG_DIR/secrets.env" ]]; then
          (umask 077 && install -m 0600 "$TARGET/secrets.env" "$CONFIG_DIR/secrets.env")
          echo "OK: Migrated legacy secrets.env to $CONFIG_DIR/secrets.env (chmod 600)"
        elif ! cmp -s "$TARGET/secrets.env" "$CONFIG_DIR/secrets.env"; then
          ts="$(date -u +%Y%m%d%H%M%S)"
          bak="$CONFIG_DIR/secrets.env.bak.$ts"
          n=1
          while [[ -e "$bak" || -L "$bak" ]]; do
            bak="$CONFIG_DIR/secrets.env.bak.${ts}-${n}"
            n=$(( n + 1 ))
          done
          (umask 077 && install -m 0600 "$TARGET/secrets.env" "$bak")
          echo "NOTE: Preserved differing legacy secrets.env at $bak (chmod 600)"
        fi
      fi
    fi
  fi

  if [[ -L "$TARGET" ]]; then
    rm -f "$TARGET"
    echo "OK: Unlinked slopops symlink at $TARGET"
  else
    rm -rf "$TARGET"
    echo "OK: Removed slopops from $TARGET"
  fi

  if (( shell_live == 1 )); then
    omarchy-shell shell rescanPlugins >/dev/null 2>&1 || true
  fi
else
  echo "OK: slopops is not installed at $TARGET (nothing to remove)"
fi

if (( PURGE == 1 )); then
  if [[ -L "$CONFIG_DIR" ]]; then
    echo "WARN: Refusing to purge symlinked directory: $CONFIG_DIR" >&2
  elif [[ -d "$CONFIG_DIR" ]]; then
    for fname in secrets.env t3-mcp-token; do
      fpath="$CONFIG_DIR/$fname"
      if [[ -f "$fpath" || -L "$fpath" ]]; then
        rm -f "$fpath"
        echo "OK: Removed $fpath"
      fi
    done
    if [[ ! -L "$CONFIG_DIR" ]]; then
      rmdir "$CONFIG_DIR" 2>/dev/null || true
    fi
  fi
  echo "NOTE: --purge removes only local credentials in $CONFIG_DIR (remote tailnet t3-mcp-token files are untouched)."
else
  echo "NOTE: Local credentials preserved under $CONFIG_DIR (pass --purge to remove local secrets.env and t3-mcp-token)."
fi
