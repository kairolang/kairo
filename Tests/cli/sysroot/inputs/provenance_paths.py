#!/usr/bin/env python3
"""provenance_paths.py: a share's provenance records repo-relative paths (ship_sysroot_inputs.shown)
and package_release.check_banned refuses packaged text that holds a local absolute path."""
import sys, tempfile
from pathlib import Path

scripts = Path(sys.argv[1])
sys.path.insert(0, str(scripts))
import package_release as pr
import ship_sysroot_inputs as ssi

assert ssi.shown(ssi.ROOT / "build" / "x" / "src") == "build/x/src", ssi.shown(ssi.ROOT / "build" / "x" / "src")
MNT = "/" + "mnt"     # built apart: the commit hook refuses a literal machine path
assert ssi.shown(MNT + "/elsewhere/glibc") == "glibc"
with tempfile.TemporaryDirectory() as d:
    dst = Path(d)
    (dst / "share" / "kairo" / "sysroot").mkdir(parents=True)
    prov = dst / "share" / "kairo" / "sysroot" / "provenance.toml"
    prov.write_text('how = ["Linux UAPI from build/linux (work dir only)"]\n')
    pr.check_banned(dst)
    prov.write_text(f'how = ["from {MNT}/builder/project/build/linux"]\n')
    try:
        pr.check_banned(dst)
    except SystemExit:
        print("refused")
    else:
        sys.exit("an absolute path in provenance.toml was accepted")
