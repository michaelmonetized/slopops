#!/usr/bin/env bash
# Shared safe KEY=VALUE loader for slopops credentials and config.
# Pure bash builtins only; never executes secrets.env as shell code.

export PYTHONDONTWRITEBYTECODE=1

# Resolve python3 bypassing slow/XDG-sensitive mise/vite-plus shims when a real
# interpreter is available on PATH (pure bash builtins, zero subshell forks).
slopops_resolve_python() {
  local -a _dirs=()
  local d d_norm cand first="" fallback=""
  IFS=':' read -r -a _dirs <<< "${PATH:-}"
  if (( ${#_dirs[@]} > 0 )); then
    for d in "${_dirs[@]}"; do
      [[ -n "$d" ]] || continue
      d_norm="$d"
      while [[ "$d_norm" != "/" && "$d_norm" == */ ]]; do
        d_norm="${d_norm%/}"
      done
      cand="${d_norm%/}/python3"
      [[ -f "$cand" && -x "$cand" ]] || continue
      case "$d_norm" in
        */mise/shims|*/.vite-plus/bin)
          [[ -z "$fallback" ]] && fallback="$cand"
          continue
          ;;
      esac
      first="$cand"
      break
    done
  fi
  SLOPOPS_PYTHON="${first:-${fallback:-python3}}"
}

_slopops_key_allowed() {
  case "$1" in
    VERCEL_TOKEN|VERCEL_TEAM_ID|VERCEL_API_URL|SENTRY_TOKEN|SENTRY_ORG|SENTRY_URL|POSTHOG_KEY|POSTHOG_URL)
      return 0
      ;;
    *)
      return 1
      ;;
  esac
}

_slopops_key_requested() {
  local key="$1"
  shift
  if (( $# == 0 )); then
    _slopops_key_allowed "$key"
    return $?
  fi
  local req
  for req in "$@"; do
    if [[ "$key" == "$req" ]]; then
      _slopops_key_allowed "$key"
      return $?
    fi
  done
  return 1
}

_slopops_parse_env_file() {
  local file="$1"
  local refuse_symlink="$2"
  shift 2

  if [[ "$refuse_symlink" == "1" && -L "$file" ]]; then
    return 0
  fi
  [[ -f "$file" && -r "$file" ]] || return 0

  local line key val out ch next i len
  while IFS= read -r line || [[ -n "$line" ]]; do
    line="${line%$'\r'}"
    line="${line#"${line%%[![:space:]]*}"}"
    [[ -z "$line" || "$line" == \#* ]] && continue

    if [[ "$line" == export[[:space:]]* ]]; then
      line="${line#export}"
      line="${line#"${line%%[![:space:]]*}"}"
    fi

    [[ "$line" == *=* ]] || continue
    key="${line%%=*}"
    val="${line#*=}"

    key="${key%"${key##*[![:space:]]}"}"
    _slopops_key_requested "$key" "$@" || continue

    # Never clobber an already non-empty value from higher precedence.
    if [[ -n "${!key:-}" ]]; then
      continue
    fi

    val="${val#"${val%%[![:space:]]*}"}"

    if [[ "$val" == \"* ]]; then
      # Double-quoted string: parse without variable or command expansion.
      out=""
      len=${#val}
      i=1
      while (( i < len )); do
        ch="${val:i:1}"
        if [[ "$ch" == "\\" && $(( i + 1 )) -lt len ]]; then
          next="${val:i+1:1}"
          case "$next" in
            \"|\\) out+="$next"; i=$(( i + 2 )); continue ;;
            *) out+="\\$next"; i=$(( i + 2 )); continue ;;
          esac
        elif [[ "$ch" == '"' ]]; then
          break
        else
          out+="$ch"
          i=$(( i + 1 ))
        fi
      done
      val="$out"
    elif [[ "$val" == \'* ]]; then
      # Single-quoted string: literal until closing single quote.
      val="${val#\'}"
      if [[ "$val" == *\'* ]]; then
        val="${val%%\'*}"
      fi
    else
      # Unquoted: strip trailing inline comment preceded by whitespace
      # (preserves '#' embedded directly inside tokens).
      if [[ "$val" == \#* ]]; then
        val=""
      else
        while [[ "$val" =~ ^(.*[[:space:]])#(.*)$ ]]; do
          val="${BASH_REMATCH[1]}"
        done
        val="${val%"${val##*[![:space:]]}"}"
      fi
    fi

    if [[ -n "$val" ]]; then
      printf -v "$key" '%s' "$val"
      export "$key"
    fi
  done < "$file"
}

slopops_load_env() {
  local script_dir plugin_dir xdg_dir
  script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  plugin_dir="${SLOPOPS_PLUGIN_SECRETS_DIR:-$(cd "$script_dir/.." && pwd)}"
  xdg_dir="${XDG_CONFIG_HOME:-$HOME/.config}/slopops"

  SLOPOPS_XDG_SECRETS_FILE="$xdg_dir/secrets.env"
  SLOPOPS_PLUGIN_SECRETS_FILE="$plugin_dir/secrets.env"

  # Precedence: caller env > XDG secrets.env > legacy plugin-dir secrets.env.
  _slopops_parse_env_file "$SLOPOPS_XDG_SECRETS_FILE" 0 "$@"
  _slopops_parse_env_file "$SLOPOPS_PLUGIN_SECRETS_FILE" 1 "$@"
}
