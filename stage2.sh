#!/usr/bin/env bash
# Second half of install.sh. Runs inside the new system; don't start it by hand.
set -Eeuo pipefail
cd "$(dirname "$(readlink -f "$0")")"

STEP="starting stage 2"
step() { STEP=$1; printf '\n==> %s\n' "$1"; }
note() { printf -- '- %s\n' "$*" | tee -a report.txt; }
trap 'printf "\nFAILED while: %s\n" "$STEP" >&2' ERR
: > report.txt
lists=${LISTS:-packages}

retry() { # the same command up to 3 times, for flaky mirrors
    local n
    for n in 1 2 3; do
        "$@" && return
        echo "attempt $n failed: ${*:1:5}"
    done
    return 1
}

[[ ${BUNDLE-none} != none ]] ||
    note "no private bundle was used: set up SSH and GPG keys, ~/.gitconfig, Git logins and Wi-Fi by hand"

step "Copying system configuration"
# rootfs.modes has one "mode owner:group /path" line per file.
copy_rootfs() {
    local mode owner path
    while read -r mode owner path; do
        [[ ${1-} != early || $path =~ ^/etc/(hostname|hosts|locale|vconsole|pacman) ]] || continue
        if ! getent passwd "${owner%:*}" >/dev/null || ! getent group "${owner#*:}" >/dev/null; then
            note "$path: $owner doesn't exist here, installed as root:root"
            owner=root:root
        fi
        install -D -m "$mode" -o "${owner%:*}" -g "${owner#*:}" "rootfs$path" "$path"
    done < rootfs.modes
}
copy_rootfs early
ln -sf /usr/share/zoneinfo/Europe/Prague /etc/localtime
locale-gen

step "Installing repo packages"
pacman-key --init
pacman-key --populate artix archlinux
sed "${CACHE_SERVER:+/^Include/a CacheServer = $CACHE_SERVER}" /etc/pacman.conf > /tmp/pacman.conf
retry pacman --config /tmp/pacman.conf -Sy --noconfirm
sort -u "$lists/native.txt" > /tmp/wanted
{ pacman -Slq; pacman -Sgq; } | sort -u > /tmp/available
while read -r p; do note "package $p is no longer in the repos, skipped"; done < <(comm -23 /tmp/wanted /tmp/available)
comm -12 /tmp/wanted /tmp/available > /tmp/install
retry pacman --config /tmp/pacman.conf -Su --noconfirm --needed - < /tmp/install
comm -12 <(sort -u "$lists/asdeps.txt") <(pacman -Qqe | sort) | xargs -r pacman -D --asdeps >/dev/null
copy_rootfs

step "Creating user $NEW_USER"
groups=()
while read -r g; do
    if getent group "$g" >/dev/null; then groups+=("$g"); else note "group $g doesn't exist, skipped"; fi
done < groups.txt
shell=/usr/bin/zsh
[[ -x $shell ]] || shell=/usr/bin/bash
useradd -m -u 1000 -s "$shell" -G "$(IFS=,; echo "${groups[*]}")" "$NEW_USER"

step "Enabling services"
if [[ -x /usr/bin/keyd && ! -d /etc/runit/sv/keyd ]]; then
    # Artix has no keyd service for runit.
    install -D -m 755 /dev/stdin /etc/runit/sv/keyd/run <<<$'#!/bin/sh\nexec keyd 2>&1'
fi
while read -r s; do
    if [[ -d /etc/runit/sv/$s ]]; then
        ln -sfn "/etc/runit/sv/$s" "/etc/runit/runsvdir/default/$s"
    else
        note "service $s isn't installed, skipped"
    fi
done < services.txt

step "Installing the boot loader"
# --removable is \EFI\BOOT\BOOTX64.EFI, the path this laptop's firmware boots.
grub-install --target=x86_64-efi --efi-directory=/boot/efi --removable
grub-mkconfig -o /boot/grub/grub.cfg

# --- Your user's part ---------------------------------------------------------

home=/home/$NEW_USER
as_user() { # run as the new user, keeping settings such as GIT_CONFIG_* from the environment
    # The live ISO's root session must not leak in: its runtime folder is off limits here.
    runuser -u "$NEW_USER" -- env -C "$home" -u XDG_RUNTIME_DIR -u DBUS_SESSION_BUS_ADDRESS HOME="$home" USER="$NEW_USER" LOGNAME="$NEW_USER" \
        PATH="$home/.cargo/bin:/usr/local/bin:/usr/bin" CARGO_NET_GIT_FETCH_WITH_CLI=true GIT_TERMINAL_PROMPT=0 "$@"
}

step "Restoring dotfiles"
cp -a home/. "$home/"
# install.sh may already have unpacked the private bundle here, as root.
chown -R "$NEW_USER:$NEW_USER" "$home"
chmod 700 "$home"
clone() { [[ -d $2 ]] || retry as_user git clone -q --depth 1 "$1" "$2" || note "could not clone $1"; }
clone https://github.com/ohmyzsh/ohmyzsh.git "$home/.oh-my-zsh"
for repo in zsh-users/zsh-autosuggestions zsh-users/zsh-syntax-highlighting zdharma-continuum/fast-syntax-highlighting; do
    clone "https://github.com/$repo.git" "$home/.oh-my-zsh/custom/plugins/${repo#*/}"
done
as_user dbus-run-session dconf load /org/gnome/desktop/ < dconf.ini || note "could not load the GTK settings in dconf.ini"

step "Preparing to build packages"
# paru and makepkg must not run as root and must not stop to ask for a password.
temp_rule=/etc/sudoers.d/zz-install-temporary
trap 'rm -f "$temp_rule"' EXIT
(umask 0337; echo "$NEW_USER ALL=(ALL:ALL) NOPASSWD: ALL" > "$temp_rule")
as_user rustup default stable
build=$home/.cache/artix-install
makepkg_in() { # makepkg_in DIR
    as_user env -C "$1" makepkg -si --noconfirm --needed --nocheck
}
clone https://aur.archlinux.org/paru.git "$build/paru"
makepkg_in "$build/paru"

step "Installing AUR packages"
failed=()
# Older code often stops on warnings that newer compilers added, so a failed
# build gets a second try with this config, where warnings aren't errors.
lenient=/etc/makepkg-lenient.conf
cat > "$lenient" <<'EOF'
for f in /etc/makepkg.conf /etc/makepkg.conf.d/*.conf; do source "$f"; done
CFLAGS+=" -Wno-error"
CXXFLAGS+=" -Wno-error"
EOF
trap 'rm -f "$temp_rule" "$lenient"' EXIT
aur() {
    local paru=(as_user timeout 60m paru -S --noconfirm --needed --skipreview --nocheck)
    "${paru[@]}" "$1" </dev/null || { echo "retrying $1 with warnings allowed"; "${paru[@]}" --mflags "--config $lenient" "$1" </dev/null; }
}
# The desktop needs these two, so they go first.
for p in mangowm-git foot-git $(grep -vxE 'mangowm-git|foot-git|paru' "$lists/aur.txt"); do
    step "AUR package $p"
    prebuilt=$(find "$home/.cache/paru/clone/$p" -name "$p-*.pkg.tar.zst" 2>/dev/null | head -1 || true)
    if [[ -n $prebuilt ]]; then
        pacman -U --noconfirm --needed "$prebuilt" || failed+=("$p")
    elif [[ -d pkgbuilds/$p ]]; then
        cp -r "pkgbuilds/$p" "$build/" && chown -R "$NEW_USER:" "$build/$p"
        makepkg_in "$build/$p" || failed+=("$p")
    elif ! aur "$p"; then
        # A -git package builds today's newest code, which sometimes needs newer
        # libraries than the repos have. The stable package is the next best thing.
        if [[ $p == *-git ]] && aur "${p%-git}"; then
            note "$p didn't build, installed ${p%-git} instead"
        else
            failed+=("$p")
        fi
    fi
done
((${#failed[@]} == 0)) || note "AUR packages that failed. Retry with: paru -S ${failed[*]}"

step "Installing your own tools"
tool() { # tool URL HOW, see tools.txt
    local url=$1 how=$2 name
    name=$(basename "$url" .git)
    if ! as_user git ls-remote -q "$url" HEAD >/dev/null 2>&1; then
        note "$name: no access to $url (private repo without the bundle's Git login?)"
        return
    fi
    case $how in
        clone:*)
            as_user mkdir -p "$(dirname "$home/${how#*:}")"
            as_user git clone -q "$url" "$home/${how#*:}" ;;
        cargo:*) as_user cargo install -q --locked --git "$url" "${how#*:}" ;;
        make)
            as_user git clone -q "$url" "$build/$name"
            as_user make -s -C "$build/$name" build && make -s -C "$build/$name" install PREFIX=/usr CARGO=true ;;
        pkgbuild:*)
            as_user git clone -q "$url" "$build/$name" && makepkg_in "$build/$name/${how#*:}" ;;
        *) false ;;
    esac && echo "built $name" || note "$name failed to build from $url"
}
# They don't depend on each other, so build a few at a time.
while read -r url how; do
    while (($(jobs -rp | wc -l) >= 4)); do wait -n || true; done
    tool "$url" "$how" </dev/null &
done < <(grep -vE '^\s*(#|$)' tools.txt)
wait

step "Installing VSCodium extensions"
if [[ -x /usr/bin/codium ]]; then
    while read -r ext; do
        as_user codium --install-extension "$ext" >/dev/null 2>&1 || note "VSCodium extension $ext failed"
    done < vscodium-extensions.txt
fi
rm -rf "$build"
