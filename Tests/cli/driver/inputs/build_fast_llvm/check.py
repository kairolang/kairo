"""Drives Scripts/llvm.py fast and build.py's choice of LLVM archives on a small fake LLVM tree.

    check.py <repo root> <scratch dir>

clang and llvm-ar are small scripts: this clang "compiles" bitcode to a file that begins as an ELF object does.
"""
import os
import sys
from pathlib import Path

root, scratch = Path(sys.argv[1]).resolve(), Path(sys.argv[2]).resolve()
sys.path[:0] = [str(root / "Scripts"), str(root)]
sys.argv = ["build.py"]
import build  # noqa: E402
from llvm import fast  # noqa: E402

T, PIN = "x86_64-linux-musl", "d8c5fb3d2479e6bbc344ba5efef32b38545d3ec9"
build.ROOT = scratch
fast.log = lambda msg="": None
tree = build.cross_dir(T)
lib = tree / "llvm" / "lib"
tools = scratch / "tools"
for d in (lib, tools, tree / "llvm" / "include" / "llvm" / "Support"):
    d.mkdir(parents=True)
(tree / "llvm" / "include" / "llvm" / "Support" / "VCSRevision.h").write_text(f'#define LLVM_REVISION R"({PIN})"\n')

BC, WRAPPED, ELF = b"BC\xc0\xde", b"\xde\xc0\x17\x0b", b"\x7fELF"


def ar(members, form):
    """An ar archive: form "gnu" keeps long names in a table, "bsd" in front of the member."""
    table, out = b"", b"!<arch>\n"
    rows = [(b"/" if form == "gnu" else b"__.SYMDEF", b"symbols!")]
    for name, body in members:
        name = name.encode()
        if form == "bsd":
            pad = name + b"\0" * (-len(name) % 8)
            rows.append((b"#1/%d" % len(pad), pad + body))
        elif len(name) > 15:
            rows.append((b"/%d" % len(table), body))
            table += name + b"/\n"
        else:
            rows.append((name + b"/", body))
    if table:
        rows.insert(1, (b"//", table))
    for name, body in rows:
        out += b"%-16s%-12d%-6d%-6d%-8s%-10d`\n" % (name, 0, 0, 0, b"100644", len(body)) + body + b"\n" * (len(body) & 1)
    return out


def script(name, text):
    p = tools / name
    p.write_text(f"#!{sys.executable}\nimport sys\nfrom pathlib import Path\na = sys.argv[1:]\n{text}")
    p.chmod(0o755)


script("clang", """if a == ["--version"]:
    print("clang version 23.1.6 (fake)")
else:
    Path(a[a.index("-o") + 1]).write_bytes(b"\\x7fELF" + Path(a[a.index("ir") + 1]).read_bytes()[4:])
""")
script("llvm-ar", """out = b"!<arch>\\n"
table, rows = b"", []
for line in Path(a[2][1:]).read_text().splitlines():
    p = Path(line.strip('"'))
    rows.append((b"/%d" % len(table), p.read_bytes()))
    table += p.name.encode() + b"/\\n"
for name, body in [(b"//", table), *rows]:
    out += b"%-16s%-12d%-6d%-6d%-8s%-10d`\\n" % (name, 0, 0, 0, b"100644", len(body)) + body + b"\\n" * (len(body) & 1)
Path(a[1]).write_bytes(out)
""")
fast.host_tools = lambda: tools

(lib / "libLLVMCore.a").write_bytes(ar([("Core.cpp.o", BC + b"core"), ("AVeryLongMemberName.cpp.o", BC + b"long1")], "gnu"))
# two members of one name, one of them wrapped as on macOS, and a member that is machine code already
(lib / "libclangCodeGen.a").write_bytes(ar([("ARM.cpp.o", BC + b"abi"), ("ARM.cpp.o", WRAPPED + b"target"),
                                            ("blake3.S.o", ELF + b"asm")], "bsd"))


def choose(label, want=None, printing=False):
    print(f"{label}:", end=" ", flush=True)
    try:
        print(build.choose_llvm(T, want, printing), flush=True)
    except SystemExit:
        print("stopped", flush=True)


def why():
    return fast.problem(tree, T, build.cross_llvm_built_commit(T))


choose("no set")
choose("no set, printing", True, True)
choose("asked for", True)
print("fits:", repr(why()), "left over:", sorted(p.name for p in tree.iterdir()))
for a in ("libLLVMCore.a", "libclangCodeGen.a"):
    print(a, [(n, b) for n, b in fast.members(tree / "fast" / a)])
choose("plain")
choose("refused", False)

stamp = tree / "fast" / "STAMP"
text = stamp.read_text()
for label, change in (("commit", (PIN, "0" * 40)), ("triple", (T, "aarch64-linux-musl")), ("flags", ("-O2", "-O3")),
                      ("clang", ("(fake)", "(other)")), ("no json", ("{", ""))):
    stamp.write_text(text.replace(*change))
    print(f"{label}: {why()}")
stamp.write_text(text)
core = (tree / "fast" / "libLLVMCore.a").read_bytes()
(tree / "fast" / "libLLVMCore.a").write_bytes(core[:-4])
choose("cut short")
(tree / "fast" / "libLLVMCore.a").write_bytes(core)
os.utime(lib / "libLLVMCore.a", (1, 1))
print("rebuilt LLVM:", why())
choose("made again", True)

# a downloaded tree: the ready archives alone
for a in lib.glob("*.a"):
    a.unlink()
choose("ready alone")
choose("ready alone, refused", False)
stamp.write_text(stamp.read_text().replace(PIN, "0" * 40))
choose("ready alone, does not fit")

# a maker that takes the wrapped bitcode for an object
(lib / "libLLVMCore.a").write_bytes(ar([("Core.cpp.o", WRAPPED + b"core")], "bsd"))
fast.BITCODE = (BC,)
choose("bitcode left in", True)
print("kept:", "0" * 40 in stamp.read_text(), "left over:", sorted(p.name for p in tree.iterdir()))
