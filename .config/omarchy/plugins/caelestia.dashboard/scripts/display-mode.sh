#!/bin/bash
# Display mode switcher for the Caelestia Top Drawer (caelestia.dashboard).
# Modes: screen-off | main-only | duplicate | extend | external-only

set -uo pipefail

action="${1:-}"

monitors_json() {
  hyprctl monitors all -j 2>/dev/null || echo '[]'
}

internal_monitor() {
  jq -r '[.[] | select(.name | test("^(eDP|LVDS|DSI)-"))][0].name // ""' <<<"$1"
}

external_monitors() {
  jq -r '.[] | select((.name | test("^(eDP|LVDS|DSI)-") | not) and .name != "FALLBACK") | .name' <<<"$1"
}

valid_name() {
  [[ $1 =~ ^[A-Za-z0-9._-]+$ ]]
}

enable_external_monitors() {
  local json="$1"
  local changed=0
  local ext disabled
  while IFS=$'\t' read -r ext disabled; do
    [[ -n $ext ]] || continue
    valid_name "$ext" || continue
    if [[ $disabled == "true" ]]; then
      hyprctl eval "hl.monitor({ output = \"$ext\", disabled = false, mode = \"preferred\", position = \"auto\", scale = \"auto\" })" >/dev/null 2>&1 || true
      changed=1
    fi
  done < <(jq -r '.[] | select((.name | test("^(eDP|LVDS|DSI)-") | not) and .name != "FALLBACK") | "\(.name)\t\(.disabled)"' <<<"$json")

  if (( changed )); then
    omarchy-restart-hyprctl >/dev/null 2>&1 || true
  fi
}

case "$action" in
  screen-off)
    omarchy-brightness-display off >/dev/null 2>&1 || true
    ;;

  main-only)
    json=$(monitors_json)
    internal=$(internal_monitor "$json")
    mapfile -t externals < <(external_monitors "$json")

    if [[ -n $internal ]]; then
      omarchy-hyprland-monitor-internal-mirror off >/dev/null 2>&1 || true
      omarchy-hyprland-monitor-internal on >/dev/null 2>&1 || true
      for ext in "${externals[@]}"; do
        valid_name "$ext" || continue
        hyprctl eval "hl.monitor({ output = \"$ext\", disabled = true })" >/dev/null 2>&1 || true
      done
    else
      # Desktop fallback: keep focused (or first) monitor enabled and disable the others.
      primary=$(jq -r '([.[] | select(.focused == true)][0].name) // (.[0].name // "")' <<<"$json")
      if [[ -n $primary ]] && valid_name "$primary"; then
        hyprctl eval "hl.monitor({ output = \"$primary\", disabled = false })" >/dev/null 2>&1 || true
        while IFS= read -r other; do
          [[ -n $other && $other != "$primary" && $other != "FALLBACK" ]] || continue
          valid_name "$other" || continue
          hyprctl eval "hl.monitor({ output = \"$other\", disabled = true })" >/dev/null 2>&1 || true
        done < <(jq -r '.[].name' <<<"$json")
      fi
    fi
    ;;

  duplicate)
    json=$(monitors_json)
    internal=$(internal_monitor "$json")
    mapfile -t externals < <(external_monitors "$json")
    if [[ -z $internal || ${#externals[@]} -eq 0 ]]; then
      exit 1
    fi
    enable_external_monitors "$json"
    omarchy-hyprland-monitor-internal on >/dev/null 2>&1 || true
    omarchy-hyprland-monitor-internal-mirror on >/dev/null 2>&1 || true
    ;;

  extend)
    json=$(monitors_json)
    omarchy-hyprland-monitor-internal-mirror off >/dev/null 2>&1 || true
    omarchy-hyprland-monitor-internal on >/dev/null 2>&1 || true
    enable_external_monitors "$json"
    ;;

  external-only)
    json=$(monitors_json)
    mapfile -t externals < <(external_monitors "$json")
    if (( ${#externals[@]} == 0 )); then
      exit 1
    fi
    omarchy-hyprland-monitor-internal-mirror off >/dev/null 2>&1 || true
    enable_external_monitors "$json"
    omarchy-hyprland-monitor-internal off >/dev/null 2>&1 || true
    ;;

  *)
    echo "Usage: $(basename "$0") {screen-off|main-only|duplicate|extend|external-only}" >&2
    exit 1
    ;;
esac
