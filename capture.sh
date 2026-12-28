#!/usr/bin/env bash
# Record this system's packages, services and configuration into this repo.
# Run as your normal user, then review the result with git diff.
#
#   ./capture.sh                  refresh everything in this repo
#   ./capture.sh --private FILE   write the encrypted bundle, for example to a USB stick
set -Eeuo pipefail
cd "$(dirname "$(readlink -f "$0")")"
export LC_ALL=C

[[ $EUID != 0 ]] || { echo "run this as your normal user; it asks for sudo itself" >&2; exit 1; }

if [[ ${1-} == --private ]]; then
    out=${2:?usage: ./capture.sh --private FILE}
    [[ ! -d $out ]] || out=$out/private.tar.gpg
    # Expand the globs as root, which can see into directories you can't.
    # shellcheck disable=SC2024
    sudo sh -c "ls -d $(grep -vE '^\s*(#|$)' private-files.txt | tr '\n' ' ') 2>/dev/null; true" |
        sudo tar c --zstd --exclude='S.*' --exclude='*.lock' -C / --absolute-names -T - |
        gpg --symmetric --cipher-algo AES256 --output "$out"
    sync
    echo "Wrote $out ($(du -h "$out" | cut -f1)). Without the passphrase it can't be opened."
    exit
elif [[ $# != 0 ]]; then
    echo "usage: ./capture.sh [--private FILE]" >&2
    exit 1
fi

echo "==> Packages"
pacman -Qqn > packages/native.txt
pacman -Qqdn > packages/asdeps.txt
# circle-to-search is one of your own tools and comes from GitHub, see tools.txt.
# lm-studio-bin was renamed in the AUR.
pacman -Qqem | grep -vx circle-to-search-git | sed 's/^lm-studio-bin$/lmstudio-bin/' > packages/aur.txt

echo "==> Services and groups"
# Packages enable agetty, udevd, dbus and (e)logind themselves.
find /etc/runit/runsvdir/default -mindepth 1 -printf '%f\n' |
    grep -vE '^(agetty-.*|udevd|dbus|logind|elogind)$' | sort > services.txt
id -nG | tr ' ' '\n' | grep -vx "$USER" | sort > groups.txt

echo "==> System files (needs sudo, some are only readable by root)"
rm -rf rootfs
: > rootfs.modes
while read -r glob; do
    # The glob is expanded by root, which can see into directories you can't.
    sudo sh -c 'for f in '"$glob"'; do [ -f "$f" ] && stat -c "%a %U:%G %n" "$f"; done; true' >> rootfs.modes
done < <(grep -vE '^\s*(#|$)' etc-files.txt)
while read -r _ _ path; do
    mkdir -p "rootfs$(dirname "$path")"
    sudo cat "$path" > "rootfs$path"
done < rootfs.modes

echo "==> Dotfiles"
rm -rf home
grep -vE '^\s*(#|$)' dotfiles.txt | while read -r f; do [[ ! -e ~/$f ]] || printf '%s\n' "$f"; done |
    rsync -a --recursive --files-from=- --exclude=.git --exclude='*.bak*' --exclude='*.pre-*' \
        --exclude='*backup*' --exclude='* (Copy)*' --exclude='*.log' --exclude='*.lock' ~/ home/
dconf dump /org/gnome/desktop/ > dconf.ini
codium --list-extensions 2>/dev/null > vscodium-extensions.txt

echo "==> Your tools"
# The installer builds each repo's default branch from its remote, so anything
# not pushed there would be missing after a reinstall.
for repo in ~/.t3/projects/* ~/dev/rust/*; do
    url=$(git -C "$repo" remote get-url origin 2>/dev/null) || continue
    grep -qF "${url%.git}" tools.txt || continue
    main=$(git -C "$repo" symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null) || main=origin/$(git -C "$repo" branch --show-current)
    ahead=$(git -C "$repo" rev-list --count "$main..${main#origin/}" 2>/dev/null || echo "?")
    dirty=$(git -C "$repo" status --porcelain | wc -l)
    [[ $ahead == 0 && $dirty == 0 ]] || echo "WARNING: $repo: $ahead unpushed commits on ${main#origin/}, $dirty uncommitted files"
done

echo "Done: $(wc -l < packages/native.txt) repo packages, $(wc -l < packages/aur.txt) AUR packages," \
    "$(wc -l < services.txt) services, $(wc -l < rootfs.modes) system files."
