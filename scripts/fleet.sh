#!/usr/bin/env bash
# Back-compat shim: the Fleet tab now uses scripts/t3envs (tailnet + live T3 MCP status).
# usage: fleet.sh [--ports "22,5900"] [--t3-port N]   (N=0 skips the T3 probe)
set -u

usage() {
  cat <<'USAGE'
Usage: fleet.sh [options]

Backwards-compatibility shim forwarding to scripts/t3envs list --json.

Options:
  --ports <csv>    Comma-separated TCP ports to probe (default: 22,5900)
  --t3-port <N>    Non-zero enables T3 probe; 0 disables it (default: 3773)
  -h, --help       Show this help and exit
USAGE
}

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=_env.sh
source "$DIR/_env.sh"

PORTS="22,5900"
T3="3773"

while (( $# > 0 )); do
  case "$1" in
    -h|--help)
      usage
      exit 0
      ;;
    --ports)
      if (( $# < 2 )); then
        echo "fleet.sh: --ports requires a value" >&2
        exit 2
      fi
      PORTS="$2"
      shift 2
      ;;
    --ports=*)
      PORTS="${1#--ports=}"
      shift
      ;;
    --t3-port)
      if (( $# < 2 )); then
        echo "fleet.sh: --t3-port requires a value" >&2
        exit 2
      fi
      T3="$2"
      shift 2
      ;;
    --t3-port=*)
      T3="${1#--t3-port=}"
      shift
      ;;
    *)
      echo "fleet.sh: unknown option: $1 (try --help)" >&2
      exit 2
      ;;
  esac
done

if [[ ! "$T3" =~ ^[0-9]+$ ]]; then
  echo "fleet.sh: --t3-port must be a non-negative integer" >&2
  exit 2
fi

extra=()
(( 10#$T3 == 0 )) && extra=(--no-t3)
slopops_resolve_python
exec "$SLOPOPS_PYTHON" -B "$DIR/t3envs" list --json --ports "$PORTS" ${extra[@]+"${extra[@]}"}
