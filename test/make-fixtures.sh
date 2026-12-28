#!/usr/bin/env bash
# Prepare what the VM tests need, without any real secret:
#   test/work/git/        bare copies of your tool repos, as committed locally
#   test/work/stick.img   a USB stick with a bundle of throwaway keys, passphrase "test"
set -euo pipefail
cd "$(dirname "$(readlink -f "$0")")/.."
work=$PWD/test/work
rm -rf "$work/git"
mkdir -p "$work/git"
for repo in ~/.t3/projects/* ~/dev/rust/{caffeinate-rs,clipboard-rs,yandex-tray-rs,countdown_class,rspaper}; do
    url=$(git -C "$repo" remote get-url origin 2>/dev/null) || continue
    grep -qF "${url%.git}" tools.txt || continue
    bare=$work/git/$(basename "$url" .git).git
    git clone -q --bare "$repo" "$bare"
    git -C "$bare" update-server-info
done

fake=$(mktemp -d)
trap 'rm -rf "$fake"' EXIT
mkdir -p "$fake"/{home,iwd,bin}
mkdir -m 700 "$fake"/home/{.ssh,.gnupg}
ssh-keygen -q -t ed25519 -N '' -C fake -f "$fake/home/.ssh/id_ed25519"
gpg --homedir "$fake/home/.gnupg" --batch --quiet --passphrase '' --quick-gen-key 'Fake <fake@example.org>' ed25519 sign never
gpgconf --homedir "$fake/home/.gnupg" --kill all
printf '[user]\n\tname = fake\n\temail = fake@example.org\n[commit]\n\tgpgsign = true\n[credential]\n\thelper = store\n' > "$fake/home/.gitconfig"
echo 'https://fake:fake@github.com' > "$fake/home/.git-credentials"
printf '[Security]\nPassphrase=fakefake\n' > "$fake/iwd/Fake.psk"
mkdir "$fake/home/.config"
cp -r ~/.config/countdown_class "$fake/home/.config/" 2>/dev/null || true
# An empty stand-in for the Packet Tracer package.
pt=$fake/home/.cache/paru/clone/packettracer
mkdir -p "$pt"
printf 'pkgname=packettracer\npkgver=9.2.0\npkgrel=1\narch=(x86_64)\npackage() { :; }\n' > "$fake/iwd/PKGBUILD"
(cd "$fake/iwd" && PKGDEST=$pt BUILDDIR=$fake/build makepkg -d >/dev/null 2>&1; rm PKGBUILD)
# capture.sh runs for real, but sees the fake home, a no-op sudo and a fixed passphrase.
printf '#!/bin/sh\nexec "$@"\n' > "$fake/bin/sudo"
printf '#!/bin/sh\nexec /usr/bin/gpg --homedir %s --batch --yes --pinentry-mode loopback --passphrase test "$@"\n' "$fake/bin" > "$fake/bin/gpg"
chmod +x "$fake"/bin/*
bwrap --dev-bind / / --bind "$PWD" /mnt --bind "$fake/home" /home/otep --bind "$fake/iwd" /var/lib/iwd \
    --chdir /mnt --setenv PATH "$fake/bin:/usr/bin" ./capture.sh --private test/work/private.tar.gpg
truncate -s 64M "$work/stick.img"
mkfs.fat -F 32 "$work/stick.img" >/dev/null
mcopy -o -i "$work/stick.img" "$work/private.tar.gpg" ::
