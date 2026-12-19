#!/usr/bin/env python3
"""uapi_built_once.py: glibc_crt_recipe.uapi builds one kernel ARCH once however many pool jobs
ask for it together (x86_64, x32 and i686 share ARCH=x86; aarch64 and aarch64_be share arm64)."""
import os
import sys
import tempfile
import threading
from pathlib import Path

sys.path.insert(0, str(Path(sys.argv[1]).resolve()))
import glibc_crt_recipe as gcr  # noqa: E402

with tempfile.TemporaryDirectory() as tmp:
    d = Path(tmp)
    linux = d / "linux"
    linux.mkdir()
    (linux / "Makefile").write_text(
        "headers_install:\n"
        "\t@echo run >> $(UAPI_LOG)\n"
        "\t@sleep 0.3\n"
        "\t@mkdir -p $(INSTALL_HDR_PATH)/include/linux\n"
        "\t@touch $(INSTALL_HDR_PATH)/include/linux/version.h\n")
    os.environ["UAPI_LOG"] = str(d / "runs.log")
    work = d / "work"
    work.mkdir()
    askers = 4
    start = threading.Barrier(askers)
    got, errors = [], []

    def ask() -> None:
        start.wait()
        try:
            got.append(gcr.uapi(linux, "x86", work))
        except BaseException as e:      # reported below, a thread's exception is otherwise lost
            errors.append(e)

    threads = [threading.Thread(target=ask) for _ in range(askers)]
    for t in threads:
        t.start()
    for t in threads:
        t.join()
    assert not errors, errors
    print("uapi runs:", len((d / "runs.log").read_text().split()))
    print("uapi trees:", len({str(p) for p in got}))
