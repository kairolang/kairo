"""lit setup shared by the UEFI test directories (Tests/driver/uefi, Tests/os/uefi).

configure(config) adds
  sysroot-<arch>-uefi   ksys can build that target's root here (it needs the toolchain's share inputs,
                        EDK2's headers among them)
  uefi-run-<arch>       QEMU and UEFI firmware for the arch are installed (uefi_run.find)
  %uefi_run             the runner: `%uefi_run <arch> <image.efi> [--until TEXT]`
  %pe_header            `%pe_header <image>` prints the image's machine, format and subsystem
"""

import os
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import uefi_run  # noqa: E402

ARCHES = ("x86_64", "i686", "aarch64", "armv7", "riscv64", "loongarch64")


def configure(config):
    kairo = dict(config.substitutions).get("%kairo_bin", "").strip("'\"")
    ksys = os.environ.get("KSYS_BIN") or os.path.join(os.path.dirname(kairo), "ksys")
    for arch in ARCHES:
        try:
            r = subprocess.run([ksys, "probe", f"{arch}-unknown-uefi"], capture_output=True, text=True, timeout=60,
                               env={**os.environ, **config.environment})
            ok = r.returncode == 0 and any(l.replace(" ", "").startswith("supports:yes") for l in r.stdout.splitlines())
        except (OSError, subprocess.SubprocessError):
            ok = False
        if ok:
            config.available_features.add(f"sysroot-{arch}-uefi")
        if uefi_run.find(arch):
            config.available_features.add(f"uefi-run-{arch}")
    here = os.path.dirname(os.path.abspath(__file__))
    config.substitutions.append(("%uefi_run", f"'{sys.executable}' '{os.path.join(here, 'uefi_run.py')}'"))
    config.substitutions.append(("%pe_header", f"'{sys.executable}' '{os.path.join(here, 'pe_header.py')}'"))
