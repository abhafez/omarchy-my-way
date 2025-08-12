#!/usr/bin/env bash
set -euo pipefail

# Monitor layouts helper for Hyprland
# - Provides a menu to choose layouts (wofi/rofi/fuzzel/bemenu fallback)
# - Supports toggle and explicit modes
# - Shows desktop notifications of the active layout via notify-send
# - Persists last chosen mode in ~/.cache/hypr-monitor-mode

# Internal display
EDP="eDP-1"
EDP_MODE="3840x2400@60"
EDP_SCALE="1.5"

# External display 1 (DP)
DP="DP-3"
DP_MODE="2560x1440@60"
DP_SCALE="1"

# External display 2 (BenQ) — autodetect connector; falls back to DP-3
BENQ_MODE="2560x1440@60"
BENQ_SCALE="1"

detect_benq() {
  # Parse hyprctl monitors text output to find a monitor whose description/make/model contains BNQ/BenQ
  local name=""
  local current=""
  while IFS= read -r line; do
    if [[ $line =~ ^Monitor[[:space:]]+([^[:space:]]+) ]]; then
      current=${BASH_REMATCH[1]}
      current=${current%:}
    elif [[ $line =~ (BNQ|BenQ) ]]; then
      if [[ -n $current ]]; then
        name=$current
        echo "$name"
        return 0
      fi
    fi
  done < <(hyprctl monitors)
  return 1
}

# Allow override via env BENQ; otherwise try detect; otherwise fallback to DP
BENQ="${BENQ:-}"
if [[ -z "$BENQ" ]]; then
  if BENQ_DETECTED=$(detect_benq); then
    BENQ="$BENQ_DETECTED"
  else
    BENQ="$DP"
  fi
fi

STATE_FILE="${XDG_CACHE_HOME:-$HOME/.cache}/hypr-monitor-mode"
mkdir -p "$(dirname "$STATE_FILE")"

current_mode=""
if [[ -f "$STATE_FILE" ]]; then
  current_mode=$(<"$STATE_FILE")
else
  # Heuristic: if DP is present in current monitors, assume dual
  if hyprctl monitors | grep -q "$DP"; then
    current_mode="dual"
  else
    current_mode="laptop"
  fi
fi

send_notify() {
  local msg="$1"
  if command -v notify-send >/dev/null 2>&1; then
    notify-send -a "Hypr Monitors" "$msg"
  fi
}

pick_menu() {
  # Usage: pick_menu "Prompt" "Option1" "Option2" ...
  local prompt="$1"; shift
  local options=("$@")
  local joined
  joined=$(printf '%s\n' "${options[@]}")
  if command -v wofi >/dev/null 2>&1; then
    echo "$joined" | wofi --dmenu -p "$prompt"
  elif command -v rofi >/dev/null 2>&1; then
    echo "$joined" | rofi -dmenu -p "$prompt"
  elif command -v fuzzel >/dev/null 2>&1; then
    echo "$joined" | fuzzel -d -p "$prompt"
  elif command -v bemenu >/dev/null 2>&1; then
    echo "$joined" | bemenu -p "$prompt"
  else
    # Fallback: print to stdout first option
    echo "${options[0]}"
  fi
}

apply_dual() {
  # Place DP-3 on the left at 0x0, and internal to the right
  hyprctl keyword monitor "$DP, $DP_MODE, 0x0, $DP_SCALE"
  hyprctl keyword monitor "$EDP, $EDP_MODE, 2560x0, $EDP_SCALE"
  echo dual >"$STATE_FILE"
  send_notify "Layout: Dual (DP + eDP)"
}

apply_laptop() {
  # Disable external and center internal at 0x0
  hyprctl keyword monitor "$DP, disable"
  hyprctl keyword monitor "$EDP, $EDP_MODE, 0x0, $EDP_SCALE"
  echo laptop >"$STATE_FILE"
  send_notify "Layout: Laptop only (eDP)"
}

apply_dp_only() {
  # External DP only
  hyprctl keyword monitor "$EDP, disable"
  hyprctl keyword monitor "$DP, $DP_MODE, 0x0, $DP_SCALE"
  echo dp-only >"$STATE_FILE"
  send_notify "Layout: External only (DP)"
}

apply_benq_dual() {
  # BenQ on left at 0x0, internal to the right
  hyprctl keyword monitor "$BENQ, $BENQ_MODE, 0x0, $BENQ_SCALE"
  hyprctl keyword monitor "$EDP, $EDP_MODE, 2560x0, $EDP_SCALE"
  echo benq-dual >"$STATE_FILE"
  send_notify "Layout: Dual (BenQ + eDP)"
}

apply_benq_only() {
  # BenQ only
  hyprctl keyword monitor "$EDP, disable"
  hyprctl keyword monitor "$BENQ, $BENQ_MODE, 0x0, $BENQ_SCALE"
  echo benq-only >"$STATE_FILE"
  send_notify "Layout: External only (BenQ)"
}

case "${1:-toggle}" in
  menu)
    choice=$(pick_menu "Choose monitors" \
      "Dual: BenQ + eDP" \
      "Laptop only (eDP)" \
      "External only (BenQ)")
    case "$choice" in
      "Dual: BenQ + eDP") apply_benq_dual ;;
      "Laptop only (eDP)") apply_laptop ;;
      "External only (BenQ)") apply_benq_only ;;
      *) exit 0 ;;
    esac
    ;;
  dual)
    apply_dual
    ;;
  laptop)
    apply_laptop
    ;;
  dp-only)
    apply_dp_only
    ;;
  benq-dual)
    apply_benq_dual
    ;;
  benq-only)
    apply_benq_only
    ;;
  toggle|*)
    # Cycle: benq-only → laptop → benq-dual → benq-only...
    case "$current_mode" in
      benq-only)
        apply_laptop
        ;;
      laptop)
        apply_benq_dual
        ;;
      *)
        apply_benq_only
        ;;
    esac
    ;;

esac
