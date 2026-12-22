#!/usr/bin/env bash
# Execute (or dry-run) a power action for caelestia.session.
#
#   exec-power.sh [--dry-run] <lock|hibernate|reboot|shutdown>
set -euo pipefail

DRYRUN_LOG="${XDG_RUNTIME_DIR:-/tmp}/caelestia-session-dryrun.log"

die() { echo "exec-power.sh: $*" >&2; exit 2; }

dry_run=false
action=""

while (($#)); do
  case "$1" in
    --dry-run) dry_run=true; shift ;;
    -*) die "unknown option: $1" ;;
    *)
      [[ -z "$action" ]] || die "expected a single action"
      action="$1"
      shift
      ;;
  esac
done

[[ -n "$action" ]] || die "usage: exec-power.sh [--dry-run] <lock|hibernate|reboot|shutdown>"

resolve_cmd() {
  local name="$1"
  command -v "$name" 2>/dev/null || echo "$name"
}

cmd=()
case "$action" in
  lock)
    cmd=("$(resolve_cmd omarchy-system-lock)")
    ;;
  hibernate)
    if command -v omarchy-sleep-guard >/dev/null 2>&1; then
      cmd=("$(command -v omarchy-sleep-guard)" hibernate)
    elif [[ -x "$HOME/.local/bin/omarchy-sleep-guard" ]]; then
      cmd=("$HOME/.local/bin/omarchy-sleep-guard" hibernate)
    else
      cmd=(systemctl hibernate)
    fi
    ;;
  reboot|shutdown)
    if command -v omarchy-power-blank >/dev/null 2>&1; then
      cmd=("$(command -v omarchy-power-blank)" "$action")
    elif [[ -x "$HOME/.local/bin/omarchy-power-blank" ]]; then
      cmd=("$HOME/.local/bin/omarchy-power-blank" "$action")
    else
      cmd=("$(resolve_cmd omarchy-system)" "$action")
    fi
    ;;
  *)
    die "unsupported action '$action' (lock|hibernate|reboot|shutdown)"
    ;;
esac

if [[ "$dry_run" == true ]]; then
  line="$(printf '%q ' "${cmd[@]}")"
  line="${line% }"
  printf '%s\n' "$line"
  printf '%s %s\n' "$(date +%s)" "$line" >> "$DRYRUN_LOG"
  exit 0
fi

exec "${cmd[@]}"
