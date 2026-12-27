"""Driver for inlay_default_value.k: the `= default` inlay hints of one file.

    python3 inlay_default_value.py <Analyzer/Dev> <kals>
"""
import os
import shutil
import sys
import tempfile

sys.path.insert(0, sys.argv[1])
from lsp_client import Client  # noqa: E402

# Every name declared without a hint ends in one of the lines below too, so a
# hint where none belongs is an extra line in the output
SRC = """var global: i32
static stat: u64
thread per_thread: f64

struct Rec {
    var field_text: string
    static static_field: i32
    var flag: bool
    var set_field: i32 = 1
}

union Both {
    var u_int: i64
    var u_float: f64
}

enum Shape { Circle { radius: i32 }, Nothing }

struct Whole {
    var n: i32 = 0
}

class <T> Holder {
    var unbounded: T
    var pair: [T; 2]
    var both: (T, i32)
}

fn take(param: i32) -> i32 {
    return param
}

fn main() -> i32 {
    var local_text: string
    var assigned: i32
    assigned = 2
    var maybe: *i32?
    var raw: unsafe *u8
    var either: Both
    var whole: Whole
    var partial: Rec
    var nums: [i32; 3]
    var couple: (i32, string)
    var partials: [Rec; 2]
    var with_part: (Rec, i32)
    var no_mask: __builtin_m32x4
    var no_bool: bool
    var no_ptr: *i32
    var written: i32 = 3
    var inferred = 4
    no_bool = true
    no_ptr = &assigned
    partial.flag = no_bool
    return take(written) + inferred + *no_ptr
}
"""


def main():
    root = os.path.realpath(tempfile.mkdtemp(prefix="kals-default-"))
    try:
        with open(os.path.join(root, "main.k"), "w") as f:
            f.write(SRC)
        lines = SRC.split("\n")
        clean = True
        for options in (None, {"inlayHintDefaultValue": False}):
            c = Client(sys.argv[2], root)
            c.start(options=options)
            c.open("main.k", SRC)
            c.settle()
            hints = c.request("textDocument/inlayHint", {"textDocument": {"uri": c.uri("main.k")}, "range": {}})
            clean = c.stop() == 0 and clean
            ours = [h for h in hints if h["label"] == "= default"]
            if options is None:
                for h in ours:
                    # The name before the hint, and the value its tooltip gives
                    before = lines[h["position"]["line"]][:h["position"]["character"]]
                    name = before.split(":")[0].split()[-1].lstrip("*")
                    tip = h["tooltip"]["value"]
                    print(name, tip.split("`")[1] if "`" in tip else "-")
                print("edits:", sum("textEdits" in h for h in ours))
                at = sorted(((h["position"]["line"], h["position"]["character"]) for h in ours), reverse=True)
            else:
                print("setting off:", len(ours))
                print("other hints with it off:", any(h["label"] == ": i32" for h in hints))
        # Every hint written out is accepted and leaves nothing to hint
        written = list(lines)
        for line, col in at:
            written[line] = written[line][:col] + " = default" + written[line][col:]
        text = "\n".join(written)
        with open(os.path.join(root, "main.k"), "w") as f:
            f.write(text)
        c = Client(sys.argv[2], root)
        c.start()
        c.open("main.k", text)
        c.settle()
        hints = c.request("textDocument/inlayHint", {"textDocument": {"uri": c.uri("main.k")}, "range": {}})
        errors = [(d["code"], d["range"]["start"]["line"]) for d in c.diagnostics("main.k") or [] if d["severity"] == 1]
        clean = c.stop() == 0 and clean
        print("written out: %d, errors %s, hints %d" % (len(at), errors, sum(h["label"] == "= default" for h in hints)))
        print("clean shutdown:", "yes" if clean else "no")
    finally:
        shutil.rmtree(root, ignore_errors=True)


main()
