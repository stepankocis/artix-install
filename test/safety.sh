#!/bin/bash
# Runs on the live ISO (test/vm.py --fresh run test/safety.sh). Every refused
# run must leave the disk without a single write. Needs --usb test/work/stick.img.
fails=0
writes() { awk '{print $5}' /sys/block/nvme0n1/stat; }
refuses() { # refuses "what" "expected message" [VAR=value...], stdin is the typed answers
    local what=$1 want=$2 out before; shift 2
    before=$(writes)
    if out=$(env "$@" ./install.sh 2>&1); then echo "FAIL  $what: it carried on"; fails=$((fails + 1)); return; fi
    if [[ $out == *"$want"* && $(writes) == "$before" ]]; then echo "ok    $what"
    else echo "FAIL  $what: writes $before -> $(writes), said: ${out##*$'\n'}"; fails=$((fails + 1)); fi
}

modprobe brd rd_nr=1 rd_size=1048576
refuses "unknown disk"        "is not a disk"     DISK=nvme9n9 PASSWORD=x CONFIRM=nvme9n9 </dev/null
refuses "empty disk name"     "no answer"         </dev/null
refuses "live medium"         "is not a disk"     DISK=sr0 PASSWORD=x CONFIRM=sr0 </dev/null
refuses "wrong confirmation"  "not confirmed"     DISK=nvme0n1 PASSWORD=x PASSPHRASE=test CONFIRM=yes </dev/null
refuses "just pressing Enter" "not confirmed"     <<< $'nvme0n1\nx\nx\ntest\n\n'
refuses "password typo"       "passwords differ"  <<< $'nvme0n1\nabc\nabd\nnvme0n1\n'
refuses "wrong passphrase"    "wrong passphrase"  DISK=nvme0n1 PASSWORD=x PASSPHRASE=nope CONFIRM=nvme0n1 </dev/null
refuses "... and once more"   "wrong passphrase"  DISK=nvme0n1 PASSWORD=x PASSPHRASE=nope CONFIRM=nvme0n1 </dev/null
refuses "missing bundle file" "can't read"        DISK=nvme0n1 PASSWORD=x BUNDLE=/nope CONFIRM=nvme0n1 </dev/null
export PASSPHRASE=test
refuses "small disk"          "smaller than"      DISK=ram0 PASSWORD=x CONFIRM=ram0 </dev/null
nic=$(ip route | awk '/^default/ {print $5; exit}')
ip link set "$nic" down
refuses "no network"          "no network"        DISK=nvme0n1 PASSWORD=x CONFIRM=nvme0n1 </dev/null
ip link set "$nic" up
mount -t tmpfs none /sys/firmware
refuses "no UEFI"             "UEFI"              DISK=nvme0n1 PASSWORD=x CONFIRM=nvme0n1 </dev/null
umount /sys/firmware
echo ',' | sfdisk -q /dev/nvme0n1 && udevadm settle && mkfs.ext4 -qF /dev/nvme0n1p1 && mount /dev/nvme0n1p1 /mnt && sync && sleep 1
refuses "disk in use"         "is in use"         DISK=nvme0n1 PASSWORD=x CONFIRM=nvme0n1 </dev/null
umount /mnt

# After confirming, a failure has to say where it happened and where the log is.
until ip route | grep -q default; do sleep 1; done
out=$(DISK=nvme0n1 PASSWORD=x CONFIRM=nvme0n1 LISTS=/missing CACHE_SERVER=$VM_URL/pkg ./install.sh </dev/null 2>&1) && fails=$((fails + 1))
if [[ $out == *"FAILED while: Installing repo packages"*"Log: /tmp/artix-install.log"* ]]; then echo "ok    failure names step and log"
else echo "FAIL  failure report:"; tail -5 <<< "$out"; fails=$((fails + 1)); fi
echo "$fails failed"
[[ $fails == 0 ]]
