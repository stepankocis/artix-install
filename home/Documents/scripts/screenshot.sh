#!/usr/bin/env bash
# Select an area or monitor, then annotate it in Satty.
# Usage: screenshot.sh [region|output]
set -euo pipefail

case "${1:-region}" in
    region)
        geometry=$(slurp -d) || exit 0
        ;;
    output)
        geometry=$(slurp -o -r) || exit 0
        ;;
    *)
        printf 'Usage: %s [region|output]\n' "$0" >&2
        exit 2
        ;;
esac

[[ -n "$geometry" ]] || exit 0

save_dir="$HOME/Pictures/Screenshots"
mkdir -p "$save_dir"

# Keep the original capture temporary; only save the edited image on request.
capture=$(mktemp "${XDG_RUNTIME_DIR:-${TMPDIR:-/tmp}}/satty-capture-XXXXXXXX.ppm")
trap 'rm -f -- "$capture"' EXIT
grim -g "$geometry" -t ppm "$capture"

# Enter saves, copies and closes; Escape closes without saving.
satty --filename "$capture" \
    --fullscreen current-screen \
    --copy-command wl-copy \
    --output-filename "$save_dir/Screenshot-%Y%m%d-%H%M%S-%f.png" \
    --actions-on-enter save-to-clipboard,save-to-file,exit \
    --actions-on-escape exit
