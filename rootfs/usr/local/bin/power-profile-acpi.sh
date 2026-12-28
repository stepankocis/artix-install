#!/bin/sh

# Use the first mains power supply to choose the profile.
for supply in /sys/class/power_supply/*; do
    [ -r "$supply/type" ] || continue
    [ "$(cat "$supply/type")" = Mains ] || continue
    if [ "$(cat "$supply/online" 2>/dev/null)" = 1 ]; then
        exec /usr/bin/powerprofilesctl set performance
    fi
done

exec /usr/bin/powerprofilesctl set power-saver
