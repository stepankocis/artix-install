#!/bin/sh
set -eu

for tool in mmsg jq flock awk; do
    command -v "$tool" >/dev/null || { printf 'Mango placement requires %s\n' "$tool" >&2; exit 1; }
done

display=${WAYLAND_DISPLAY:?Mango placement requires a Wayland session}
# Keep toolkit launches on the same Wayland compositor as the placement rules.
unset DISPLAY
export GDK_BACKEND=wayland QT_QPA_PLATFORM=wayland
# The GTK2 Qt theme and style plugins try to open an X11 display even on Wayland.
case ${QT_QPA_PLATFORMTHEME:-} in
    gtk2|qt5gtk2|qt6gtk2) unset QT_QPA_PLATFORMTHEME ;;
esac
case ${QT_STYLE_OVERRIDE:-} in
    gtk|gtk2|qt5gtk2|qt6gtk2) unset QT_STYLE_OVERRIDE ;;
esac

exec 9>"${XDG_RUNTIME_DIR:?}/rofi-rs-mango-${display##*/}.lock"
flock -n 9 || { echo 'Another rofi-rs preset is placing windows on Mango tags.' >&2; exit 1; }

tag_counts() {
    tags=$(mmsg get all-tags) || return
    printf '%s\n' "$tags" | jq -er '
        [.all_tags[].tags[]] as $tags
        | select($tags | length > 0)
        | [range(1; 10) as $index
            | [$tags[] | select(.index == $index) | .client_count] | add // 0]
        | join(" ")'
}

# shortcut: tag counts detect arrivals, use client IDs if unrelated windows interfere.
wait_for_tags() {
    attempt=0
    while [ "$attempt" -lt 150 ]; do
        current=$(tag_counts)
        if awk -v old="$before" -v new="$current" -v tags="$*" '
            BEGIN {
                split(old, before); split(new, after); split(tags, targets)
                for (i in targets) needed[targets[i]]++
                for (i in needed) if (after[i] - before[i] < needed[i]) exit 1
            }'; then
            return
        fi
        sleep 0.2
        attempt=$((attempt + 1))
    done
    echo 'Timed out waiting for new windows on the requested Mango tags.' >&2
    return 1
}

before=$(tag_counts)
trap 'mmsg dispatch reload_config' EXIT
trap 'exit 1' HUP INT TERM

mmsg dispatch 'setoption,window_rule,tags:3,app_id:^(\Qfoot\E)$'
mmsg dispatch 'setoption,window_rule,tags:2,app_id:^(\Qt3code\E|\Qcom.t3tools.T3Code\E)$'
mmsg dispatch 'setoption,window_rule,tags:1,app_id:^(\Qyandex-browser\E)$'
mmsg dispatch 'setoption,window_rule,tags:4,app_id:^(\Qdev.noctalia.luciole\E)$'

'gtk4-launch' '--' 'foot.desktop' 9>&- &
'gtk4-launch' '--' 't3code.desktop' 9>&- &
'gtk4-launch' '--' 'yandex-browser.desktop' 9>&- &
'gtk4-launch' '--' 'dev.noctalia.luciole.desktop' 9>&- &

wait_for_tags 3 2 1 4
