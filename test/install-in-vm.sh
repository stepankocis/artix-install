#!/bin/bash
# Runs on the live ISO inside the VM (test/vm.py run test/install-in-vm.sh).
# Installs, then adds the vmtest service that lets "test/vm.py boot" run scripts
# in the installed system without logging in.
#   default         this working copy, preset answers, packages from this machine's cache
#   --env PUBLIC=1  a rehearsal: the published repo, typed answers, everything downloaded
set -e
export KEEP_MOUNTED=1
# Local copies of the private tool repos, since the test bundle has no real Git login.
export GIT_CONFIG_COUNT=1
export GIT_CONFIG_KEY_0=url.$VM_URL/git/.insteadOf GIT_CONFIG_VALUE_0=https://github.com/stepankocis/
if [[ -n ${PUBLIC-} ]]; then
    cd /root
    curl -L https://github.com/stepankocis/artix-install/archive/main.tar.gz | tar xz
    cd artix-install-main
    ./install.sh <<< $'nvme0n1\ntest\ntest\ntest\nnvme0n1'
else
    DISK=nvme0n1 CONFIRM=nvme0n1 PASSWORD=test PASSPHRASE=test CACHE_SERVER=$VM_URL/pkg ./install.sh
fi
sv=/mnt/etc/runit/sv/vmtest
mkdir -p $sv
cat > $sv/run <<R
#!/bin/sh
[ -e /run/vmtest ] && exec sleep infinity
touch /run/vmtest
until curl -sf $VM_URL -o /run/vmtest.sh; do sleep 0.5; done
exec sh /run/vmtest.sh
R
chmod +x $sv/run
ln -sf /etc/runit/sv/vmtest /mnt/etc/runit/runsvdir/default/
swapoff -a
umount -R /mnt
