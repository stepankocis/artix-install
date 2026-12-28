#!/bin/sh
set -eu

state_dir="${XDG_STATE_HOME:-$HOME/.local/state}/rofi-rs"
mkdir -p "$state_dir"
exec >>"$state_dir/school.log" 2>&1

# Keep overlapping preset runs from clearing each other's temporary rules.
exec 9>"$state_dir/school.lock"
flock -n 9 || exit 0
for app in mmsg jq yandex-browser-stable t3code nautilus; do
    command -v "$app" >/dev/null || { echo "School: missing $app"; exit 1; }
done

# Reloading clears temporary placement rules.
cleanup() {
    mmsg dispatch reload_config
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

# Count windows on each destination across monitors, including existing windows.
counts() {
    tags=$(mmsg get all-tags) || return
    printf '%s\n' "$tags" | jq -er '
        [.all_tags[].tags[]] as $tags
        | select($tags | length > 0)
        | [range(1; 4) as $index
            | [$tags[] | select(.index == $index) | .client_count] | add // 0]
        | join(" ")'
}
before=$(counts)
set -- $before
browser_before=$1
t3_before=$2
files_before=$3

mmsg dispatch 'setoption,window_rule,tags:1,app_id:^[Yy]andex-browser(-stable)?$'
mmsg dispatch 'setoption,window_rule,tags:2,app_id:^com\.t3tools\.T3Code$'
mmsg dispatch 'setoption,window_rule,tags:3,app_id:^org\.gnome\.Nautilus$'

yandex-browser-stable --new-window 9>&- &
t3code 9>&- &
t3_pid=$!
nautilus --new-window 9>&- &

# shortcut: tag counts detect arrivals, use client IDs if unrelated windows interfere.
attempt=0
while [ "$attempt" -lt 150 ]; do
    current=$(counts)
    set -- $current
    if [ "$1" -gt "$browser_before" ] && [ "$3" -gt "$files_before" ]; then
        [ "$2" -le "$t3_before" ] || exit 0
        # T3 Code exits successfully after handing off to an existing instance.
        if ! kill -0 "$t3_pid" 2>/dev/null; then
            wait "$t3_pid"
            exit 0
        fi
    fi
    sleep 0.2
    attempt=$((attempt + 1))
done
echo "School: timed out waiting for windows; cleared temporary placement rules"
exit 1
