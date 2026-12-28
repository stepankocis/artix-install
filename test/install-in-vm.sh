#!/bin/bash
# Runs on the live ISO inside the VM (test/vm.py run test/install-in-vm.sh).
# Installs with canned answers, then adds the vmtest service that lets
# "test/vm.py boot" run scripts in the installed system without logging in.
set -e
export DISK=nvme0n1 CONFIRM=nvme0n1 PASSWORD=test KEEP_MOUNTED=1
export CACHE_SERVER=$VM_URL/pkg
# The fake bundle's passphrase, and local copies of the private tool repos.
export PASSPHRASE=test GIT_CONFIG_COUNT=1
export GIT_CONFIG_KEY_0=url.$VM_URL/git/.insteadOf GIT_CONFIG_VALUE_0=https://github.com/stepankocis/
./install.sh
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
