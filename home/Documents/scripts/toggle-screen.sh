#!/usr/bin/zsh
STATE_FILE="/tmp/edp1_off_state"

if [ -f "$STATE_FILE" ]; then
    rm -f "$STATE_FILE"
    wlopm --on eDP-1
else
    touch "$STATE_FILE"
    sleep 0.5
    wlopm --off eDP-1
fi
