"""Driver for live_teardown_frees_tokens.k: what a destroyed instance of the
live index worker leaves on the heap.

    python3 live_teardown_frees_tokens.py <kals>

main.k imports a module that does not exist, so no check reaches Sema and
every edit of main.k is a whole check: a new instance, the old one
destroyed. pa.k and pb.k import each other and are large: a file of an
import cycle is never released one file at a time, so only the instance's
own teardown frees its tokens. Under KAIRO_LIVE_DEBUG the worker prints the
heap's census after each destroyed instance; the token buffers' blocks must
not pile up from one instance to the next.
"""
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile

EDITS = 6
STATEMENTS = 12000


def module(name, other):
    body = "".join(f"    x = x + {i} * 3 - (x / 7)\n" for i in range(STATEMENTS))
    return f"import {other}\n\npub fn {name}_f(y: i32) -> i32 {{\n    var x: i32 = y\n{body}    return x\n}}\n"


def frame(obj):
    b = json.dumps(obj).encode()
    return b"Content-Length: %d\r\n\r\n" % len(b) + b


def read_msg(out):
    n = None
    while True:
        line = out.readline()
        if not line:
            return None
        line = line.strip()
        if not line:
            break
        if line.lower().startswith(b"content-length:"):
            n = int(line.split(b":")[1])
    return json.loads(out.read(n))


base = tempfile.mkdtemp(prefix="kals-live-teardown-")
try:
    root = os.path.realpath(base)
    main = os.path.join(root, "main.k")
    text = "import pa\nimport no_such_module\n\nfn main() -> i32 {\n    return 0\n}\n"
    with open(main, "w") as f:
        f.write(text)
    with open(os.path.join(root, "pa.k"), "w") as f:
        f.write(module("pa", "pb"))
    with open(os.path.join(root, "pb.k"), "w") as f:
        f.write(module("pb", "pa"))

    env = dict(os.environ)
    env["KAIRO_LIVE_DEBUG"] = "1"
    err = open(os.path.join(root, "stderr.log"), "w")
    p = subprocess.Popen([sys.argv[1], "--worker", "--index-server", "--cwd", root, "--root", root, "--", main],
                         stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=err, env=env)
    modes = []
    for i in range(EDITS):
        buf = os.path.join(root, "buf.k")
        with open(buf, "w") as f:
            f.write(text + f"// edit {i}\n")
        p.stdin.write(frame({"id": i + 1, "out": os.path.join(root, "snap.json"), "changed": [],
                             "open": [{"path": main, "file": buf}], "progress": ""}))
        p.stdin.flush()
        while True:
            m = read_msg(p.stdout)
            if m is None or (m.get("id") == i + 1 and m.get("pending", 0) == 0):
                break
        modes.append(m.get("mode") if m else None)
    p.stdin.close()
    p.wait(timeout=120)
    err.close()

    print("every edit a whole check:", "yes" if modes == ["full"] * EDITS else f"no {modes}")
    # After each destroyed instance the worker prints the heap's census
    # change by block size. A token buffer's arena takes 16 KiB blocks,
    # which the allocator serves from its 20480-byte size class; the first
    # line is from before any check.
    head = re.compile(r"\[live\] memory, the old instance destroyed:")
    row = re.compile(r"^\s+[-+][0-9.]+ MB in 20480 B blocks \(([-+]\d+)\)")
    tokens = []
    for line in open(os.path.join(root, "stderr.log"), errors="replace"):
        if head.search(line):
            tokens.append(0)
        elif tokens:
            m = row.match(line)
            if m:
                tokens[-1] = int(m.group(1))
    print("destroyed instances seen:", "yes" if len(tokens) == EDITS else f"no {len(tokens)}")
    # From the second instance destroyed on (the first warms the process up).
    # The recycler keeps up to 16 MB of freed small blocks, so a few hundred
    # either way is its churn; a leaked file's token buffers are thousands.
    grew = sum(tokens[2:])
    print("token buffers freed with their instance:", "yes" if len(tokens) == EDITS and grew < 1000 else f"no {tokens}")
finally:
    shutil.rmtree(base, ignore_errors=True)
