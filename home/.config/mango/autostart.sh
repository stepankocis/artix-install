#! /bin/bash

# 1. Export variables and update D-Bus instantly (Do not delay these)
export XDG_CURRENT_DESKTOP=wlroots 
export XDG_SESSION_TYPE=wayland
export XWAYLAND_NO_SCALE=1
export GDK_SCALE=1
export QT_SCALE_FACTOR=1

dbus-update-activation-environment --all
dbus-update-activation-environment WAYLAND_DISPLAY XDG_CURRENT_DESKTOP XDG_SESSION_TYPE

# 2. Throw everything else into a background block so MangoWM loads instantly
(
    # Launch UI components immediately so you see your desktop right away
    # waybar &
    qs -c bar &
    swaybg -i ~/Pictures/wallpapers/pexels-pixabay-162389.jpg &
    /usr/sbin/xwayland-satellite :11 &
    hypridle &
    sv up plasma-polkit-agent

    # Launch Audio/Video routing
    pipewire &
    pipewire-pulse &
    wireplumber &

    # Let Pipewire initialize in the background while you already use your desktop
    sleep 1.5

    # Clean and launch portals in the background
    killall -9 xdg-desktop-portal xdg-desktop-portal-wlr xdg-desktop-portal-gtk 2>/dev/null
    /usr/lib/xdg-desktop-portal-wlr &
    sleep 0.5
    /usr/lib/xdg-desktop-portal &
    sleep 0.5
    caffeine_state="${XDG_STATE_HOME:-$HOME/.local/state}/caffeine-rs"
    mkdir -p "$caffeine_state"
    caffeine-rs >>"$caffeine_state/log.txt" 2>&1 &
    clipboard-rs &
    yandex_tray_state="${XDG_STATE_HOME:-$HOME/.local/state}/yandex-tray-rs"
    mkdir -p "$yandex_tray_state"
    yandex-tray-rs >>"$yandex_tray_state/log.txt" 2>&1 &
    power_tray_state="${XDG_STATE_HOME:-$HOME/.local/state}/powerprofilesctl-tray"
    mkdir -p "$power_tray_state"
    powerprofilesctl-tray >>"$power_tray_state/log.txt" 2>&1 &
    kbd_backlight_state="${XDG_STATE_HOME:-$HOME/.local/state}/kbd-backlight-tray"
    mkdir -p "$kbd_backlight_state"
    kbd-backlight-tray >>"$kbd_backlight_state/log.txt" 2>&1 &
    t3code_tray_state="${XDG_STATE_HOME:-$HOME/.local/state}/t3code-tray"
    mkdir -p "$t3code_tray_state"
    t3code-tray >>"$t3code_tray_state/log.txt" 2>&1 &
    audio_tray_state="${XDG_STATE_HOME:-$HOME/.local/state}/audio-tray"
    mkdir -p "$audio_tray_state"
    audio-tray >>"$audio_tray_state/log.txt" 2>&1 &
    blueman_state="${XDG_STATE_HOME:-$HOME/.local/state}/blueman-applet"
    mkdir -p "$blueman_state"
    pgrep -x blueman-applet >/dev/null || blueman-applet >>"$blueman_state/log.txt" 2>&1 &
) &
