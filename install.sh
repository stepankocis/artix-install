#!/usr/bin/env bash
# Rebuild this Artix system from the Artix live ISO. ERASES the disk you pick.
# Run as root on the live ISO:  ./install.sh
#
# Every question comes before anything is erased; after that it runs unattended.
# The encrypted bundle from "capture.sh --private" is found on a plugged-in USB
# stick by itself. DISK, PASSWORD, CONFIRM, BUNDLE and PASSPHRASE can be set in
# the environment instead of typed.
set -Eeuo pipefail
cd "$(dirname "$(readlink -f "$0")")"

NEW_USER=otep
MIN_GB=80
LOG=/tmp/artix-install.log
readonly REPO_IN_TARGET=/root/artix-install

STEP="starting"
step() { STEP=$1; printf '\n==> %s\n' "$1"; }
die() { printf 'STOPPED, nothing was erased: %s\n' "$*" >&2; exit 1; }
trap 'printf "\nFAILED while: %s\nLog: %s\n" "$STEP" "$LOG" >&2' ERR

ask() { # ask VAR "question" [-s]
    [[ -n ${!1-} ]] && return
    # shellcheck disable=SC2086
    read -r ${3-} -p "$2: " "$1" || die "no answer to: $2"
    [[ -z ${3-} ]] || echo
}
again=""

# --- Checks and questions: nothing below touches the disk until "Erasing" -----

[[ $EUID == 0 ]] || die "run this as root"
[[ -d /sys/firmware/efi ]] || die "this machine was not booted in UEFI mode"
command -v basestrap >/dev/null || die "basestrap is missing. Is this the Artix live ISO?"
curl -sS -m 20 -o /dev/null https://artixlinux.org/ 2>/dev/null ||
    die "no network. Plug in a cable, or run nmtui to join a Wi-Fi network, then start again"

echo "Disks in this machine:"
lsblk -dno NAME,SIZE,MODEL,TRAN -e 1,7,11,254
ask DISK "Disk to ERASE and install to (for example nvme0n1)"
DISK=${DISK#/dev/}
dev=/dev/$DISK
[[ -b $dev && $(lsblk -dno TYPE "$dev") == disk ]] || die "'$DISK' is not a disk"
[[ -z $(lsblk -nro MOUNTPOINTS "$dev" | tr -d '[:space:]') ]] || die "$DISK is in use. Is it the live USB?"
! lsblk -nro FSTYPE "$dev" | grep -qx iso9660 || die "$DISK holds a live ISO"
size=$(lsblk -bdno SIZE "$dev")
((size >= MIN_GB * 1000 ** 3)) || die "$DISK is smaller than $MIN_GB GB"

if [[ -z ${PASSWORD-} ]]; then
    ask PASSWORD "Password for $NEW_USER (also used for root)" -s
    ask again "Same password again" -s
    [[ $PASSWORD == "$again" ]] || die "the passwords differ"
fi

find_bundle() { # look for private.tar.gpg on USB partitions, leaving the right one mounted
    local stick p
    mkdir -p /run/bundle
    umount /run/bundle 2>/dev/null || true # left over if you ran this before
    for stick in $(lsblk -dnrpo NAME,TRAN | awk '$2 == "usb" {print $1}'); do
        [[ $stick != "$dev" ]] || continue
        # Only partitions with a filesystem that aren't mounted already.
        for p in $(lsblk -nrpo NAME,FSTYPE,MOUNTPOINTS "$stick" | awk 'NF == 2 && $2 !~ /iso9660|swap|crypto|LVM/ {print $1}'); do
            mount -o ro "$p" /run/bundle 2>/dev/null || continue
            [[ ! -f /run/bundle/private.tar.gpg ]] || { BUNDLE=/run/bundle/private.tar.gpg; return; }
            umount /run/bundle
        done
    done
}
open_bundle() { gpg --batch --quiet --pinentry-mode loopback --passphrase-fd 3 --decrypt "$BUNDLE" 3<<< "$PASSPHRASE"; }

[[ -n ${BUNDLE-} ]] || find_bundle
if [[ -n ${BUNDLE-} && $BUNDLE != none ]]; then
    [[ -r $BUNDLE ]] || die "can't read $BUNDLE"
    echo "Found the private bundle: $BUNDLE"
    ask PASSPHRASE "Its passphrase" -s
    echo "Checking it..."
    open_bundle | tar t --zstd >/dev/null 2>&1 || die "wrong passphrase, or the bundle is damaged"
else
    BUNDLE=none
    echo "No private bundle (private.tar.gpg) on a USB stick. Without it you'll set up SSH and GPG keys,"
    echo "Wi-Fi, Git logins and your own private tools by hand afterwards. If you do have one, stop here,"
    echo "mount it yourself and run: BUNDLE=/path/to/private.tar.gpg ./install.sh"
fi

printf '\nEverything on this disk will be destroyed:\n\n'
lsblk -o NAME,SIZE,FSTYPE,LABEL,MODEL "$dev"
echo
ask CONFIRM "Type $DISK to erase it, anything else to stop"
[[ $CONFIRM == "$DISK" ]] || die "not confirmed"

exec > >(tee "$LOG") 2>&1
SECONDS=0

# --- Disk ---------------------------------------------------------------------

step "Erasing $DISK"
umount -R /mnt 2>/dev/null || true
sfdisk --quiet --wipe always --wipe-partitions always "$dev" <<-EOF
	label: gpt
	size=512MiB, type=uefi, name=ESP
	size=16GiB, type=swap, name=swap
	type=linux, name=root
EOF
udevadm settle
mapfile -t part < <(lsblk -lnpo NAME,TYPE "$dev" | awk '$2 == "part" {print $1}')
mkfs.fat -F 32 "${part[0]}"
mkswap "${part[1]}"
mkfs.ext4 -q -F "${part[2]}"
mount "${part[2]}" /mnt
mount --mkdir -o umask=0077 "${part[0]}" /mnt/boot/efi
swapon "${part[1]}"

# --- Base system --------------------------------------------------------------

step "Installing the base system"
# The live ISO fills its package keyring in the background after booting.
while pgrep -x pacman-key >/dev/null; do sleep 1; done
# CACHE_SERVER is optional: a URL to try for packages before the mirrors.
sed "${CACHE_SERVER:+/^Include/a CacheServer = $CACHE_SERVER}" /etc/pacman.conf > /tmp/pacman.conf
basestrap -C /tmp/pacman.conf /mnt base runit elogind-runit artix-archlinux-support

uuid() { blkid -s UUID -o value "$1"; }
cat > /mnt/etc/fstab <<EOF
# <file system>  <mount point>  <type>  <options>  <dump>  <pass>
UUID=$(uuid "${part[2]}")  /          ext4   defaults                         0 1
UUID=$(uuid "${part[0]}")  /boot/efi  vfat   defaults,umask=0077              0 2
UUID=$(uuid "${part[1]}")  none       swap   defaults                         0 0
tmpfs  /tmp  tmpfs  defaults,noatime,mode=1777  0 0
EOF

mkdir -p "/mnt$REPO_IN_TARGET"
tar c --exclude=./test/work --exclude=./.git . | tar x -C "/mnt$REPO_IN_TARGET"

if [[ $BUNDLE != none ]]; then
    step "Unpacking the private bundle"
    install -d -m 700 /mnt/var/lib/iwd /mnt/etc/NetworkManager/system-connections
    open_bundle | tar x --zstd -p --numeric-owner -C /mnt
fi

# --- Everything else happens inside the new system ----------------------------

step "Setting up the new system"
artix-chroot /mnt env NEW_USER="$NEW_USER" CACHE_SERVER="${CACHE_SERVER-}" LISTS="${LISTS-}" \
    BUNDLE="$BUNDLE" bash "$REPO_IN_TARGET/stage2.sh"
printf '%s\n' "$NEW_USER:$PASSWORD" "root:$PASSWORD" | artix-chroot /mnt chpasswd

step "Finishing"
printf '\nDone in %d min %d s. Remove the USB stick and reboot.\n' $((SECONDS / 60)) $((SECONDS % 60))
if [[ -s /mnt$REPO_IN_TARGET/report.txt ]]; then
    printf '\nNeeds your attention (also in %s/report.txt):\n' "$REPO_IN_TARGET"
    cat "/mnt$REPO_IN_TARGET/report.txt"
fi
cp "$LOG" /mnt/var/log/artix-install.log
if [[ -z ${KEEP_MOUNTED-} ]]; then
    swapoff "${part[1]}"
    umount -R /mnt
fi
