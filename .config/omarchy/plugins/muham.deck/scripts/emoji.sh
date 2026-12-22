#!/usr/bin/env bash
# Copy and paste an emoji (or log a dry-run) for the muham.deck plugin.
#
#   emoji.sh [--dry-run] <emoji>
set -euo pipefail

DRYRUN_LOG="${XDG_RUNTIME_DIR:-/tmp}/muham-deck-emoji-dryrun.log"

die() { echo "emoji.sh: $*" >&2; exit 2; }

dry_run=false
emoji=""

while (($#)); do
  case "$1" in
    --dry-run) dry_run=true; shift ;;
    --) shift; break ;;
    -*) die "unknown option: $1" ;;
    *)
      [[ -z "$emoji" ]] || die "expected a single emoji"
      emoji="$1"
      shift
      ;;
  esac
done

if [[ -z "$emoji" && $# -eq 1 ]]; then
  emoji="$1"
fi

[[ -n "$emoji" ]] || die "usage: emoji.sh [--dry-run] <emoji>"

insert_bin="${OMARCHY_PATH:-/usr/share/omarchy}/bin/omarchy-menu-emoji-insert"
if [[ ! -x "$insert_bin" ]]; then
  insert_bin="$(command -v omarchy-menu-emoji-insert 2>/dev/null || echo omarchy-menu-emoji-insert)"
fi

if [[ "$dry_run" == true ]]; then
  line="$(printf '%q %q' "$insert_bin" "$emoji")"
  printf '%s\n' "$line"
  printf '%s %s\n' "$(date +%s)" "$line" >> "$DRYRUN_LOG"
  exit 0
fi

exec "$insert_bin" "$emoji"
