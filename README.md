# artix-install

Rebuilds my Artix (runit) laptop from the live ISO: packages, services, system settings, mango desktop,
dotfiles and my own tools. **It erases the disk you pick.** It restores configuration, not data.

## Before you wipe

On the running system:

```sh
./capture.sh                                  # refresh the lists and configs, then commit and push
./capture.sh --private /run/media/otep/STICK  # encrypted bundle: keys, logins, Wi-Fi, wallpapers
./before-wipe.sh /run/media/otep/STICK/private.tar.gpg
```

`before-wipe.sh` lists Git work that exists only on this disk and your largest folders. It backs up nothing:
copy what you want to keep yourself. Don't forget the bundle's passphrase, because nothing can recover it.

## Reinstall

You need the Artix **base runit** ISO on one USB stick and the bundle on another.

1. Boot the ISO in UEFI mode and log in as `root`, password `artix`.
2. Get online. A cable works by itself; for Wi-Fi run `nmtui`.
3. Plug in the stick with the bundle, then:

   ```sh
   curl -L https://github.com/stepankocis/artix-install/archive/main.tar.gz | tar xz
   cd artix-install-main
   ./install.sh
   ```

4. Answer the questions: disk, password, bundle passphrase, and the disk name again to confirm.
   Nothing is erased before that last answer, and nothing is asked after it.
   Expect about an hour: a full rehearsal took 57 minutes on 2026-12-28, in a VM with 8 cores that
   downloaded everything (6 GB of repo packages, plus the AUR sources).
5. When it says it's done, remove the sticks and reboot. Log in on tty1 and run `mangod`.

Anything that failed or was skipped is listed at the end and in `/root/artix-install/report.txt`.
The full log is `/var/log/artix-install.log`.

Without the bundle everything still installs, except the tools that live in private repos.

## Check after the first boot

These can't be tested in a virtual machine:

- [ ] Wi-Fi connects and Bluetooth finds devices
- [ ] Sound, microphone and volume keys
- [ ] Closing the lid suspends, and it wakes up again
- [ ] Brightness keys (Super+F5, Super+F6) and keyboard backlight
- [ ] The Copilot key acts as right Ctrl
- [ ] External monitor over HDMI (`~/.config/mango/monitor.conf`)
- [ ] Power profile changes when you unplug the charger

After starting Steam once, reinstall Millennium so it can hook in: `paru -S millennium-bin`.

Then sign in again to browsers, Steam, Spotify, Discord, Claude and so on.

## Known quirks

- On 2026-12-28 `wlrobs` didn't build, because its source no longer matches the recipe's checksum. In OBS, use
  the PipeWire screen capture source instead. `foot-git` and `yambar-git` didn't build either, so the installer
  used the stable `foot` and `yambar`.
- `~/.config/mango/autostart.sh` starts a `plasma-polkit-agent` service that doesn't exist, so graphical
  password prompts may not appear.

## Files

| Path | What it is |
|---|---|
| `install.sh`, `stage2.sh` | The installer: live ISO part, then the part inside the new system |
| `capture.sh` | Copies this system's state into the repo |
| `before-wipe.sh` | Shows what a wipe would destroy |
| `etc-files.txt`, `dotfiles.txt`, `private-files.txt`, `tools.txt` | What to capture. Edit these |
| `packages/`, `services.txt`, `groups.txt`, `rootfs/`, `home/`, `dconf.ini` | Written by `capture.sh`. Don't edit |
| `test/` | Runs all of it in a QEMU virtual machine |

## Testing

Needs `qemu-full`, `edk2-ovmf`, `bubblewrap`, `mtools` and an Artix base runit ISO at `test/work/artix.iso`. No root.

Add `--vm 1` to run a second one next to it.

```sh
test/make-fixtures.sh                                             # throwaway keys and repo copies
test/vm.py --fresh --usb test/work/stick.img run test/safety.sh   # refusing must never write to the disk
test/vm.py --fresh --usb test/work/stick.img --timeout 7200 run test/install-in-vm.sh             # full install
test/vm.py --fresh --usb test/work/stick.img --env LISTS=test/quick run test/install-in-vm.sh     # small one
test/vm.py boot test/check.sh                                     # boot the result and check it
```

## Not mine

- `home/.local/share/themes/Graphite-Light-L` is a build of
  [Graphite](https://github.com/vinceliuice/Graphite-gtk-theme) by vinceliuice, GPL-3.0.
- `home/Pictures/wallpapers/pexels-pixabay-162389.jpg` is from [Pexels](https://www.pexels.com/photo/162389/).
- `home/.config/nvim` is based on [NvChad/starter](https://github.com/NvChad/starter), see its `LICENSE`.
- `pkgbuilds/t3-code-bin` was written by the maintainer named in the file.
