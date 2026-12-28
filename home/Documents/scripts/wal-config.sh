#!/bin/bash

WAL_COLORS="$HOME/.cache/wal/colors"
FOOT_CONFIG="$HOME/.config/foot/foot.ini"
BACKUP="$FOOT_CONFIG.bak"

cp "$FOOT_CONFIG" "$BACKUP" || { echo "Failed to backup foot.ini"; exit 1; }

mapfile -t colors < <(sed 's/^#//' "$WAL_COLORS")

if (( ${#colors[@]} < 16 )); then
  echo "Not enough colors in $WAL_COLORS"
  exit 1
fi

read -r -d '' COLORS_BLOCK <<EOF
[colors-dark]
alpha=0.85
background=000000
foreground=${colors[7]}

regular0=${colors[0]}
regular1=${colors[1]}
regular2=${colors[2]}
regular3=${colors[3]}
regular4=${colors[4]}
regular5=${colors[5]}
regular6=${colors[6]}
regular7=${colors[7]}

bright0=${colors[8]}
bright1=${colors[9]}
bright2=${colors[10]}
bright3=${colors[11]}
bright4=${colors[12]}
bright5=${colors[13]}
bright6=${colors[14]}
bright7=${colors[15]}
EOF

awk -v newcolors="$COLORS_BLOCK" '
  BEGIN { in_colors=0 }
  /^\[colors\]/ { in_colors=1; print newcolors; next }
  /^\[/ { if(in_colors) in_colors=0 }
  !in_colors { print }
' "$BACKUP" > "$FOOT_CONFIG"


