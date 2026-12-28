#!/usr/bin/env python3
"""Run a script from this repo inside a throwaway QEMU VM. Needs no root.

  test/vm.py run  SCRIPT [ARG...]   boot the live ISO, run SCRIPT as root there
  test/vm.py boot SCRIPT [ARG...]   boot the installed disk, run SCRIPT as root there

SCRIPT is a path inside the repo. Its output is printed here, and vm.py exits
with its status. Everything vm.py writes lives in test/work/.

`boot` relies on the vmtest service that test/install-in-vm.sh adds to the
installed system; the installer itself never adds it.
"""
import argparse, http.server, io, json, os, pathlib, re, shutil, socket, subprocess
import sys, tarfile, threading, time

REPO = pathlib.Path(__file__).resolve().parent.parent
WORK = REPO / "test/work"
ISO = WORK / "artix.iso"
OVMF = pathlib.Path("/usr/share/edk2/x64")
PKG_DIRS = [WORK / "pkgcache", pathlib.Path("/var/cache/pacman/pkg")]
PORT = 8123                       # as the guest sees it, at 10.0.2.2; --vm N adds N
SHIFTED = {":": "semicolon", "|": "backslash", "_": "minus"}
PLAIN = {"\n": "ret", " ": "spc", ".": "dot", "/": "slash", "-": "minus"}


class Guest(http.server.BaseHTTPRequestHandler):
    """Serves the repo and cached packages to the guest and receives its result."""
    script, env, status, seen = [], {}, None, threading.Event()

    def log_message(self, *_):
        pass

    def reply(self, body, code=200):
        self.send_response(code)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        if self.path == "/":
            self.seen.set()
            env = " ".join(f"{k}={sh(v)}" for k, v in self.env.items())
            cmd = " ".join(map(sh, self.script))
            self.reply(f"""
                rm -rf /root/repo; mkdir -p /root/repo; cd /root/repo
                curl -s 10.0.2.2:{PORT}/repo.tar | tar x
                stty -F /dev/ttyS1 raw
                env {env} bash {cmd} </dev/null >/dev/ttyS1 2>&1
                curl -s -d "$?" 10.0.2.2:{PORT}/done
                """.encode())
        elif self.path == "/repo.tar":
            buf = io.BytesIO()
            with tarfile.open(fileobj=buf, mode="w") as tar:
                tar.add(REPO, ".", filter=lambda t: None if t.name in ("./test/work", "./.git") else t)
            self.reply(buf.getvalue())
        elif self.path.startswith(("/pkg/", "/git/")):
            # /git/ holds bare copies of the tool repos, made by test/make-fixtures.sh.
            path = pathlib.PurePosixPath(self.path.split("?")[0])
            git = WORK / "git" / path.relative_to("/git") if path.parts[1] == "git" and ".." not in path.parts else None
            for path in [git] if git else [d / path.name for d in PKG_DIRS]:
                if path.is_file() and os.access(path, os.R_OK):
                    self.send_response(200)
                    self.send_header("Content-Length", str(path.stat().st_size))
                    self.end_headers()
                    with open(path, "rb") as f:
                        shutil.copyfileobj(f, self.wfile, 1 << 20)
                    return
            self.reply(b"", 404)
        else:
            self.reply(b"", 404)

    def do_POST(self):
        Guest.status = int(self.rfile.read(int(self.headers["Content-Length"])))
        self.reply(b"")


class Server(http.server.ThreadingHTTPServer):
    def handle_error(self, *_):
        pass                      # pacman drops connections it no longer needs


def sh(s):
    return "'" + str(s).replace("'", "'\\''") + "'"


class QMP:
    def __init__(self, path):
        self.s = socket.socket(socket.AF_UNIX)
        for _ in range(100):
            try:
                self.s.connect(str(path))
                break
            except OSError:
                time.sleep(0.1)
        self.f = self.s.makefile("rw")
        self.f.readline()
        self("qmp_capabilities")

    def __call__(self, cmd, **args):
        self.f.write(json.dumps({"execute": cmd, "arguments": args}) + "\n")
        self.f.flush()
        while True:
            msg = json.loads(self.f.readline())
            if "return" in msg:
                return msg["return"]
            if "error" in msg:
                raise RuntimeError(msg["error"]["desc"])

    def type(self, text):
        for c in text:
            key = SHIFTED.get(c) or PLAIN.get(c) or c.lower()
            keys = (["shift"] if c in SHIFTED or c.isupper() else []) + [key]
            self("send-key", keys=[{"type": "qcode", "data": k} for k in keys], **{"hold-time": 20})
            time.sleep(0.05)

    def shot(self, path):
        self("screendump", filename=str(path), format="png")


def iso_boot_args():
    """Boot the ISO's kernel directly, so there is no boot menu to drive."""
    for f in ("vmlinuz-x86_64", "initramfs-x86_64.img"):
        if not (WORK / f).exists() or (WORK / f).stat().st_mtime < ISO.stat().st_mtime:
            subprocess.run(["bsdtar", "-xmf", ISO, "-C", WORK, "--strip-components", "1", f"boot/{f}"], check=True)
    cfg = subprocess.run(["bsdtar", "-xOf", ISO, "boot/grub/kernels.cfg"], check=True, capture_output=True, text=True).stdout
    label = re.search(r"label=\w+", cfg)[0]
    return ["-cdrom", ISO, "-kernel", WORK / "vmlinuz-x86_64", "-initrd", WORK / "initramfs-x86_64.img",
            "-append", f"{label} overlay=livefs console=tty0 console=ttyS0"]


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("mode", choices=["run", "boot"])
    ap.add_argument("script", nargs=argparse.REMAINDER)
    ap.add_argument("--env", action="append", default=[], metavar="K=V")
    ap.add_argument("--fresh", action="store_true", help="start with a new blank disk")
    ap.add_argument("--vm", type=int, default=0, metavar="N", help="use VM number N, with its own disk")
    ap.add_argument("--size", default="100G", help="size of a new disk")
    ap.add_argument("--mem", default="6G")
    ap.add_argument("--timeout", type=int, default=900, help="seconds")
    ap.add_argument("--usb", help="plug in this disk image as a USB stick")
    ap.add_argument("--keys", help="type this on the console before the final screenshot; {5} waits 5 seconds, {meta_l+ret} presses keys together")
    ap.add_argument("--shot", help="save a screenshot here when the script is done")
    a = ap.parse_args()
    if not a.script:
        ap.error("no script given")

    # Two VMs can run side by side as long as each has its own number.
    global PORT
    PORT += a.vm
    a.env.append(f"VM_URL=http://10.0.2.2:{PORT}")
    mine = WORK / f"vm{a.vm}"
    mine.mkdir(parents=True, exist_ok=True)
    disk, nvram = mine / "disk.qcow2", mine / "vars.fd"
    if a.fresh or not disk.exists():
        subprocess.run(["qemu-img", "create", "-q", "-f", "qcow2", disk, a.size], check=True)
    if a.fresh or not nvram.exists():
        shutil.copy(OVMF / "OVMF_VARS.4m.fd", nvram)
    out, sock = mine / "output.log", mine / "qmp.sock"
    out.write_bytes(b"")
    sock.unlink(missing_ok=True)

    Guest.script, Guest.env = a.script, dict(e.split("=", 1) for e in a.env)
    server = Server(("127.0.0.1", PORT), Guest)
    threading.Thread(target=server.serve_forever, daemon=True).start()

    qemu = ["qemu-system-x86_64", "-name", "artix-install-test", "-machine", "q35,accel=kvm", "-cpu", "host",
            "-smp", "8", "-m", a.mem, "-nodefaults",
            "-drive", f"if=pflash,format=raw,readonly=on,file={OVMF}/OVMF_CODE.4m.fd",
            "-drive", f"if=pflash,format=raw,file={nvram}",
            "-drive", f"if=none,id=hd,format=qcow2,file={disk},cache=unsafe,discard=unmap",
            "-device", "nvme,drive=hd,serial=test",
            "-nic", "user,model=virtio-net-pci,id=net",
            "-device", "virtio-vga", "-display", "none",
            "-serial", f"file:{mine}/console.log", "-serial", f"file:{out}",
            "-qmp", f"unix:{sock},server=on,wait=off"]
    if a.usb:
        qemu += ["-device", "qemu-xhci", "-drive", f"if=none,id=stick,format=raw,file={a.usb}",
                 "-device", "usb-storage,drive=stick,removable=on"]
    if a.mode == "run":
        qemu += iso_boot_args()
    vm = subprocess.Popen(qemu)
    try:
        qmp, start, pos, typed = QMP(sock), time.time(), 0, 0.0
        while Guest.status is None:
            if vm.poll() is not None:
                sys.exit("vm.py: the VM stopped before the script finished")
            if time.time() - start > a.timeout:
                qmp.shot(mine / "timeout.png")
                sys.exit(f"vm.py: timed out after {a.timeout}s, see {mine}/timeout.png")
            # The live ISO has no way in except its login prompt. Retry until it answers.
            if a.mode == "run" and not Guest.seen.is_set() and time.time() - start > 10 and time.time() - typed > 3:
                # login drops keys typed before its prompt is ready, hence the pauses.
                # The empty line gets a half-finished attempt back to the login prompt.
                for line, pause in (("", 3), ("root", 1), ("artix", 1.5), (f"curl -s 10.0.2.2:{PORT} | sh", 1)):
                    qmp.type(line + "\n")
                    time.sleep(pause)
                typed = time.time()
            # Until the script starts, the port only carries firmware noise.
            pos = show(out, pos) if Guest.seen.is_set() else out.stat().st_size
            time.sleep(0.3)
        show(out, pos)
        for part in re.split(r"(\{[^}]+\})", (a.keys or "").replace("\\n", "\n")):
            if re.fullmatch(r"\{\d+\}", part):
                time.sleep(int(part[1:-1]))
            elif part.startswith("{"):
                qmp("send-key", keys=[{"type": "qcode", "data": k} for k in part[1:-1].split("+")])
            else:
                qmp.type(part)
        if a.shot:
            qmp.shot(os.path.abspath(a.shot))
        print(f"vm.py: exit status {Guest.status} after {time.time() - start:.0f}s", file=sys.stderr)
        if a.mode == "boot":
            qmp("system_powerdown")
            try:
                vm.wait(15)
            except subprocess.TimeoutExpired:
                pass
    finally:
        vm.kill()
        vm.wait()
    sys.exit(Guest.status)


def show(path, pos):
    with open(path, "rb") as f:
        f.seek(pos)
        data = f.read()
    sys.stdout.buffer.write(data)
    sys.stdout.flush()
    return pos + len(data)


if __name__ == "__main__":
    main()
