#!/usr/bin/env bash
# Apply a wallpaper (and regenerate the Material You theme) for the muham.deck plugin.
#
#   apply-wallpaper.sh [--dry-run] <absolute image path> [--mode dark|light]
#   apply-wallpaper.sh [--dry-run] --random [--mode dark|light]
#   apply-wallpaper.sh [--dry-run] --mode dark|light      (re-theme the current wallpaper)
#
# Everything goes through omarchy-material-wallpaper. Paths are only accepted from the
# wallpaper sources the deck lists: ~/Wallpapers and the themes' backgrounds/ directories.
set -euo pipefail

MATERIAL="${OMARCHY_MATERIAL_WALLPAPER:-$HOME/.local/bin/omarchy-material-wallpaper}"
DYNAMIC_COLORS="$HOME/.config/omarchy/themes/caelestia-dynamic/colors.toml"
THEME_NAME_FILE="$HOME/.local/state/omarchy/current/theme.name"

die() { echo "apply-wallpaper: $*" >&2; exit 1; }

dry_run=false
random=false
mode=""
path=""

while (($#)); do
  case "$1" in
    --dry-run) dry_run=true; shift ;;
    --random) random=true; shift ;;
    --mode)
      (($# >= 2)) || die "--mode needs dark or light"
      case "$2" in dark | light) mode="$2" ;; *) die "unsupported mode '$2' (dark|light)" ;; esac
      shift 2
      ;;
    -*) die "unknown option: $1" ;;
    *)
      [[ -z "$path" ]] || die "only one path allowed"
      path="$1"
      shift
      ;;
  esac
done

[[ -n "$path" && "$random" == true ]] && die "give either a path or --random, not both"
[[ -n "$path" || "$random" == true || -n "$mode" ]] || die "usage: apply-wallpaper.sh <abs path> | --random | --mode dark|light"

allowed_source() {
  local file="$1" root real_root
  [[ "${file,,}" =~ \.(jpg|jpeg|png|webp)$ ]] || return 1
  real_root="$(realpath -m "$HOME/Wallpapers")"
  [[ "$file" == "$real_root"/* ]] && return 0
  for root in /usr/share/omarchy/themes "$HOME/.config/omarchy/themes"; do
    real_root="$(realpath -m "$root")"
    [[ "$file" == "$real_root"/caelestia-dynamic/* ]] && continue # holds a copy of the applied wallpaper
    [[ "$file" =~ ^"$real_root"/[^/]+/backgrounds/[^/]+$ ]] && return 0
  done
  return 1
}

cmd=("$MATERIAL")

if [[ -n "$path" ]]; then
  [[ "$path" == /* ]] || die "path must be absolute: $path"
  resolved="$(realpath -e -- "$path" 2>/dev/null)" || die "no such file: $path"
  [[ -f "$resolved" ]] || die "not a regular file: $path"
  allowed_source "$resolved" || die "refusing path outside the wallpaper sources: $path"

  # Without --mode, material would fall back to dark; keep whatever mode is active instead.
  if [[ -z "$mode" && -f "$DYNAMIC_COLORS" && "$(cat "$THEME_NAME_FILE" 2>/dev/null)" == "caelestia-dynamic" ]]; then
    current_mode="$(sed -nE 's/^mode = "(dark|light)".*/\1/p' "$DYNAMIC_COLORS" | head -n1)"
    [[ -n "$current_mode" ]] && mode="$current_mode"
  fi
  cmd+=("$resolved")
elif [[ "$random" == true ]]; then
  cmd+=(--random)
else
  cmd+=(--current)
fi

[[ -n "$mode" ]] && cmd+=(--mode "$mode")

if [[ "$dry_run" == true ]]; then
  printf '%q ' "${cmd[@]}"
  printf '\n'
  exit 0
fi

exec "${cmd[@]}"
