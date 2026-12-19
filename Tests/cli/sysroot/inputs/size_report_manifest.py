#!/usr/bin/env python3
"""size_report_manifest.py: the share size report reads a curated manifest.json that carries no
per-root size and lists roots with no input tree (windows-msvc, darwin)."""
import json
import sys
import tempfile
import types
from pathlib import Path

sys.path.insert(0, str(Path(sys.argv[1]).resolve()))
import ship_sysroot_inputs as ssi  # noqa: E402

with tempfile.TemporaryDirectory() as tmp:
    d = Path(tmp)
    cur, share, rt = d / "curated", d / "share", d / "rt" / "runtimes"
    targets = {"x86_64-linux-musl": "linux-musl", "x86_64-linux-gnu-glibc2.31": "linux-gnu",
               "x86_64-windows-gnu": "windows-gnu", "x86_64-windows-msvc": "windows-msvc",
               "arm64-apple-macosx": "darwin"}
    cur.mkdir()
    (cur / "manifest.json").write_text(json.dumps({"targets": {n: {"family": f} for n, f in targets.items()}}))
    for n in targets:
        (cur / n).mkdir()
        (cur / n / "f").write_text(n)
    share.mkdir()
    for dirs in ssi.SHARE_DIRS.values():
        for x in dirs:
            if "." in x:
                (share / x).write_text(x)
            else:
                (share / x).mkdir()
                (share / x / "f").write_text(x)
    rt.mkdir(parents=True)
    (rt / "f").write_text("r")
    print("roots:", ",".join(sorted(ssi.curated_roots(cur))))
    print("\n".join(ssi.size_report(types.SimpleNamespace(curated=cur, share=share), rt)))
