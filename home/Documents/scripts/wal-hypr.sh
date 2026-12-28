#!/bin/bash

HYPR_CONFIG="$HOME/.config/hypr/hyprland.conf"
WAL_CACHE="$HOME/.cache/wal/colors.sh"

# Check if pywal colors exist
if [[ ! -f "$WAL_CACHE" ]]; then
    echo "Error: pywal color cache not found at $WAL_CACHE"
    exit 1
fi

# Load pywal colors
source "$WAL_CACHE"

# Pick a pywal color for the active border (example: color5)
FACHADE_COLOR="${color5/#\#/}"  # Remove leading '#'

# Format color for Hyprland (RGBA with full opacity ff)
FACHADE_RGBA="rgba(${FACHADE_COLOR}ff)"

# Backup config
cp "$HYPR_CONFIG" "${HYPR_CONFIG}.bak"

# Replace the col.active_border line (matches col.active_border = rgba(...) )
sed -i -E "s|^(\\s*col\\.active_border\\s*=\\s*)rgba\\([^)]*\\)|\\1$FACHADE_RGBA|" "$HYPR_CONFIG"

echo "Updated col.active_border to $FACHADE_RGBA in $HYPR_CONFIG"
echo "Run 'hyprctl reload' to apply changes."
