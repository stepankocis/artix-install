#!/bin/bash
# Runs inside the installed system as root (test/vm.py boot test/check.sh).
fails=0
# The VM has no 3D graphics, so let mango draw in software for the screenshot.
echo 'export WLR_RENDERER_ALLOW_SOFTWARE=1' > /etc/profile.d/vmtest.sh
ok() { if eval "$2" >/dev/null 2>&1; then echo "ok    $1"; else echo "FAIL  $1"; fails=$((fails + 1)); fi; }

ok "root is ext4"              '[ "$(findmnt -no FSTYPE /)" = ext4 ]'
ok "ESP is mounted"            '[ "$(findmnt -no FSTYPE /boot/efi)" = vfat ]'
ok "swap is on"                'swapon --show --noheadings | grep -q .'
ok "GPT"                       'blkid -p -s PTTYPE -o value /dev/nvme0n1 | grep -qx gpt'
ok "hostname"                  '[ "$(cat /proc/sys/kernel/hostname)" = "$(cat rootfs/etc/hostname)" ]'
ok "timezone"                  '[ "$(date +%Z)" = CET ] || [ "$(date +%Z)" = CEST ]'
ok "locale"                    'locale -a | grep -qi en_US.utf8'
ok "network"                   'ip route | grep -q default'
ok "clean boot, fstab works"   'findmnt --verify'
ok "no temporary sudo rule"    '[ ! -e /etc/sudoers.d/zz-install-temporary ]'
ok "sudoers is valid"          'visudo -c'
ok "password works with sudo"  "runuser -u otep -- sh -c 'echo test | sudo -S -k true'"
for g in $(cat groups.txt); do
    getent group "$g" >/dev/null && ok "otep is in $g" "id -nG otep | grep -qw $g"
done
for s in $(cat services.txt); do
    [ -d "/etc/runit/sv/$s" ] && ok "service $s is up" "sv status $s | grep -q ^run"
done
while read -r mode owner path; do
    ok "$path" "[ '$mode $owner' = \"\$(stat -c '%a %U:%G' $path)\" ] && cmp -s rootfs$path $path"
done < rootfs.modes

# Dotfiles and tools
ok "home belongs to otep"      '[ -z "$(find /home/otep -xdev ! -user otep -print -quit)" ]'
while IFS= read -r -d '' f; do
    cmp -s "home/$f" "/home/otep/$f" && continue
    echo "FAIL  dotfile $f"; diff "home/$f" "/home/otep/$f" 2>&1 | head -5; fails=$((fails + 1))
done < <(cd home && find . -type f -print0)
ok "dotfile links work"        '[ -e /home/otep/.config/gtk-4.0/gtk.css ]'
ok "GTK theme is set"          'runuser -u otep -- env HOME=/home/otep dbus-run-session dconf read /org/gnome/desktop/interface/gtk-theme | grep -q Graphite'
out=$(runuser -u otep -- env HOME=/home/otep TERM=foot zsh -lic exit 2>&1)
[ -z "$out" ] && echo "ok    zsh starts cleanly" || { echo "FAIL  zsh says: $out"; fails=$((fails + 1)); }
if [ -d /home/otep/.ssh ]; then
    ok "SSH key is private"    '[ "$(stat -c %a /home/otep/.ssh/id_ed25519)" = 600 ]'
    ok "signed commits work"   'runuser -u otep -- env HOME=/home/otep sh -c "cd \$(mktemp -d) && git init -q && git commit -q --allow-empty -m x && git cat-file -p HEAD | grep -q PGP"'
    ok "Wi-Fi passwords"       '[ "$(stat -c "%a %U" /var/lib/iwd)" = "700 root" ] && ls /var/lib/iwd/*.psk'
    # Every program the desktop's autostart and key bindings call has to exist.
    for c in $(cat home/.config/mango/autostart.sh home/.config/mango/bind.conf home/.config/rofi-rs/scripts/*.sh |
        grep -vE '^\s*#' | grep -oE '\b(qs|swaybg|xwayland-satellite|hypr[a-z]+|pipewire(-pulse)?|wireplumber|[a-z0-9-]+-(rs|tray)(-rs)?|blueman-applet|brightnessctl|pactl|circle-to-search|luciole|rspaper|foot|mmsg|jq|flock|t3code|yandex-browser-stable|satty|grim|slurp|wl-copy)\b' | sort -u); do
        ok "command $c" "runuser -u otep -- env HOME=/home/otep zsh -lic 'command -v $c'"
    done
fi
want=$(sort -u "${LISTS:-packages}/native.txt" "${LISTS:-packages}/aur.txt" | comm -23 - <(sort -u "${LISTS:-packages}/asdeps.txt"))
echo "explicitly installed, but not in the lists: $(comm -13 <(echo "$want") <(pacman -Qqe | sort) | tr '\n' ' ')"
echo "AUR packages missing: $(comm -23 <(sort -u "${LISTS:-packages}/aur.txt") <(pacman -Qq | sort) | tr '\n' ' ')"
echo "repo packages missing: $(comm -23 <(sort -u "${LISTS:-packages}/native.txt") <(pacman -Qq | sort) | tr '\n' ' ')"
echo "$fails failed"
[ "$fails" = 0 ]
