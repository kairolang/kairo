#!/usr/bin/env python3
"""Boot a UEFI image under QEMU and print what it writes to the console.

    uefi_run.py <arch> <image.efi> [--until TEXT] [--timeout SECONDS] [--files DIR] [--keep DIR] [--scratch] [--disk IMAGE] [--send MARK KEYS]... [--netdev SPEC] [--qemu=ARGS]

The image is put on a FAT volume as the default boot file (EFI/BOOT/BOOT<arch>.EFI), which the
firmware runs when it finds nothing else to boot. The console is the serial port, on stdout, with
terminal escape sequences removed. The run ends when QEMU exits (the image shut the machine
down), or as soon as the output holds TEXT (an image that returns to firmware never exits). Exit
status: 0 for either of those, 1 on a timeout (--timeout, 180 s by default: qemu_limit.py), 2 when QEMU or the
firmware is missing.

A run the limit stops with the firmware's boot prompt as its last line never reached the image, so it is
started once more and stderr says so. A run that got further is never repeated. A run still at the prompt
after half the limit has its first CPU's program counter named on stderr.

find(arch) answers whether this machine can boot that arch: the QEMU binary and the firmware
files. KAIRO_UEFI_FIRMWARE_<ARCH> names a firmware file the lists below do not.

--files DIR copies DIR's contents to the root of the FAT volume beside the image, which is the
volume the image was loaded from; --keep DIR copies the volume out after the run, so a test can
read what the image wrote. --scratch gives the image the volume as a plain FAT disk whose writes go
to a throwaway overlay: QEMU's read-write FAT view cannot write back every change (a file moved to
another directory, a renamed directory), the overlay takes any. --keep needs the view, not --scratch.
--disk boots the raw disk image IMAGE as it is, in place of the volume made here (its writes stay
in IMAGE).

--send MARK KEYS types KEYS (Python escapes: \\r, \\x1b, \\x7f) on the serial
port, which the firmware reads as the console's keyboard, once MARK has appeared in the output; each
--send waits for its own MARK, in order.

--qemu=ARGS adds ARGS (split like a shell line, so a value that starts with a dash needs the = form) to
QEMU's command line after the machine's own: a device (-device virtio-rng-pci), or a CPU model that
replaces the machine's (-cpu max).
"""

import argparse
import json
import os
import re
import shlex
import shutil
import socket
import subprocess
import sys
import tempfile
import time

import qemu_limit
import serial_keys

# arch -> (qemu binary, default boot file name, firmware code candidates, vars candidates, machine arguments)
ARCHES = {
    "x86_64": ("qemu-system-x86_64", "BOOTX64.EFI",
               ["/usr/share/edk2/x64/OVMF.4m.fd", "/usr/share/edk2/x64/OVMF.fd", "/usr/share/OVMF/OVMF.fd",
                "/usr/share/edk2-ovmf/x64/OVMF.fd", "/usr/share/ovmf/OVMF.fd", "/usr/share/qemu/OVMF.fd"],
               [], ["-machine", "q35", "-m", "256"]),
    "aarch64": ("qemu-system-aarch64", "BOOTAA64.EFI",
                ["/usr/share/edk2/aarch64/QEMU_EFI.fd", "/usr/share/qemu-efi-aarch64/QEMU_EFI.fd",
                 "/usr/share/edk2/aarch64/QEMU_EFI-pflash.raw", "/usr/share/AAVMF/AAVMF_CODE.fd"],
                [], ["-machine", "virt", "-cpu", "cortex-a57", "-m", "256"]),
    "riscv64": ("qemu-system-riscv64", "BOOTRISCV64.EFI",
                ["/usr/share/edk2/riscv64/RISCV_VIRT_CODE.fd", "/usr/share/qemu-efi-riscv64/RISCV_VIRT_CODE.fd"],
                ["/usr/share/edk2/riscv64/RISCV_VIRT_VARS.fd", "/usr/share/qemu-efi-riscv64/RISCV_VIRT_VARS.fd"],
                ["-machine", "virt,acpi=off", "-m", "512"]),
    "loongarch64": ("qemu-system-loongarch64", "BOOTLOONGARCH64.EFI",
                    ["/usr/share/qemu-efi-loongarch64/QEMU_EFI.fd", "/usr/share/edk2/loongarch64/QEMU_EFI.fd"],
                    ["/usr/share/qemu-efi-loongarch64/QEMU_VARS.fd", "/usr/share/edk2/loongarch64/QEMU_VARS.fd"],
                    ["-machine", "virt", "-m", "1024"]),
}


def find(arch):
    """(qemu, code firmware, vars firmware or None) when `arch` can be booted here, else None."""
    if arch not in ARCHES:
        return None
    qemu, _, codes, varss, _ = ARCHES[arch]
    exe = shutil.which(qemu)
    env = os.environ.get("KAIRO_UEFI_FIRMWARE_" + arch.upper())
    code = next((c for c in ([env] if env else []) + codes if os.path.isfile(c)), None)
    vars_ = next((v for v in varss if os.path.isfile(v)), None)
    if not exe or not code or (varss and not vars_):
        return None
    return exe, code, vars_


def at_prompt(text):
    """The console ends at the firmware's boot prompt: the image has not been started."""
    return "Press ESCAPE within" in text.rstrip().rsplit("\n", 1)[-1]


def cpu_pc(path):
    """The first CPU's program counter, asked of QEMU over its QMP socket at `path`; None without an answer."""
    try:
        with socket.socket(socket.AF_UNIX) as s:
            s.settimeout(2)
            s.connect(path)
            f = s.makefile("rw")
            f.readline()
            for req in ({"execute": "qmp_capabilities"},
                        {"execute": "human-monitor-command", "arguments": {"command-line": "info registers"}}):
                f.write(json.dumps(req) + "\n")
                f.flush()
                reply = json.loads(f.readline())
                while "event" in reply:
                    reply = json.loads(f.readline())
        m = re.search(r"\b(?:pc|PC|RIP|EIP)[ =]+([0-9a-fA-F]{6,})", reply.get("return", ""))
        return m.group(1) if m else None
    except (OSError, ValueError):
        return None


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("arch", choices=sorted(ARCHES))
    ap.add_argument("image")
    ap.add_argument("--until")
    ap.add_argument("--timeout", type=float, default=180)
    ap.add_argument("--files")
    ap.add_argument("--keep")
    ap.add_argument("--scratch", action="store_true")
    ap.add_argument("--disk")
    ap.add_argument("--netdev")
    ap.add_argument("--nic", default="virtio-net-pci")
    ap.add_argument("--send", nargs=2, action="append", default=[], metavar=("MARK", "KEYS"))
    ap.add_argument("--qemu", default="")
    a = ap.parse_args()
    got = find(a.arch)
    if not got:
        print(f"uefi_run: no QEMU or no UEFI firmware for {a.arch} on this machine", file=sys.stderr)
        return 2
    exe, code, vars_ = got
    _, boot, _, _, machine = ARCHES[a.arch]
    with tempfile.TemporaryDirectory(prefix="kairo-uefi-") as td:
        esp = os.path.join(td, "esp", "EFI", "BOOT")
        os.makedirs(esp)
        shutil.copyfile(a.image, os.path.join(esp, boot))
        if a.files:
            shutil.copytree(a.files, os.path.join(td, "esp"), dirs_exist_ok=True)
        cmd = [exe, *machine, *shlex.split(a.qemu), "-nographic", "-no-reboot"]
        if a.netdev:
            cmd += ["-netdev", f"{a.netdev},id=n0", "-device", f"{a.nic},netdev=n0"]
        else:
            cmd += ["-net", "none"]
        esp_dir = os.path.join(td, 'esp')
        fat = f"fat:{esp_dir},snapshot=on" if a.scratch else f"fat:rw:{esp_dir}"
        fat = a.disk or fat
        if vars_:
            # two flash units: the firmware, and a private copy of its variable store
            store = os.path.join(td, "vars.fd")
            cmd += ["-blockdev", f"node-name=code,driver=file,read-only=on,filename={code}",
                    "-blockdev", f"node-name=vars,driver=file,filename={store}"]
            cmd[cmd.index("-machine") + 1] += ",pflash0=code,pflash1=vars"
            cmd += ["-drive", f"format=raw,file={fat},if=virtio"]
        elif a.arch == "x86_64":
            cmd += ["-drive", f"if=pflash,format=raw,readonly=on,file={code}",
                    "-drive", f"format=raw,file={fat}"]
        else:
            cmd += ["-bios", code, "-drive", f"format=raw,file={fat}"]
        log = os.path.join(td, "serial.log")
        qmp = os.path.join(td, "qmp.sock") if os.name == "posix" else None
        if qmp:
            cmd += ["-qmp", f"unix:{qmp},server=on,wait=off"]

        def text():
            raw = open(log, "rb").read().decode("utf-8", "replace")
            raw = re.sub(r"\x1b\[[0-9;?=]*[A-Za-z]", "", raw).replace("\r", "")
            return "".join(c for c in raw if c == "\n" or c >= " ")

        for attempt in (1, 2):
            if vars_:
                shutil.copyfile(vars_, store)
            sends, pc, sample = [], None, time.monotonic() + a.timeout / 2
            for m, k in a.send:
                serial_keys.take("--send", [m, k], sends)
            with open(log, "wb") as out:
                limit = qemu_limit.Run(cmd, a.timeout, stdin=subprocess.PIPE if sends else subprocess.DEVNULL,
                                       stdout=out, stderr=subprocess.STDOUT)
                p = limit.p
                while p.poll() is None:
                    serial_keys.pump(p, text().encode("latin-1", "replace"), sends)
                    if a.until and a.until in text():
                        p.kill()
                        break
                    if qmp and time.monotonic() >= sample and at_prompt(text()):
                        pc, sample = cpu_pc(qmp) or pc, time.monotonic() + 5
                    time.sleep(0.2)
                stopped = limit.finish()
            # an exit of QEMU's own ends the run well, with or without TEXT
            status = 1 if stopped and not (a.until and a.until in text()) else 0
            if not (status and at_prompt(text())):
                break
            where = f"; first CPU's pc {pc}" if pc else ""
            again = "; starting it once more" if attempt == 1 else ""
            print(f"uefi_run: stopped before the image started ({stopped}{where}){again}", file=sys.stderr)
        sys.stdout.write(text())
        if a.keep:
            shutil.copytree(os.path.join(td, "esp"), a.keep, dirs_exist_ok=True)
        if status:
            print(f"\nuefi_run: no exit{' and no ' + repr(a.until) if a.until else ''}: {stopped}", file=sys.stderr)
        return status


if __name__ == "__main__":
    sys.exit(main())
