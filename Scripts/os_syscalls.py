#!/usr/bin/env python3
"""The derived Linux syscall table: one row per (ABI, syscall) with its number, its
kernel entry point and the entry point's type-only signature.

Maintainer tool. Scripts/ship_sysroot_inputs.py runs `derive` over a Linux source tree
(--linux-src) to write the share input `linux-syscalls`; Scripts/os_gen.py reads that input
with `load` and never the kernel tree.

    linux-syscalls/
      index.toml        kernel release, the ABIs, the source table of each
      syscalls.tsv      abi  number  name  entry
      signatures.tsv    entry  parameter types, `, `-separated (`?` when no prototype names it)
      tables/<path>     the kernel's syscall*.tbl files, verbatim

The numbers and entry points come from the kernel's syscall*.tbl files, which the share
carries verbatim. The signatures are facts read from include/linux/syscalls.h and the arch
asm/syscalls.h headers (types only, no parameter names); those headers are not copied.

    python3 Scripts/os_syscalls.py derive --linux-src build/sysgen/linux --out DIR
"""
import argparse
import re
import shutil
import sys
from pathlib import Path

# ABI -> (table, the ABI column values it takes, what is added to the table's number).
# An arch that builds from scripts/syscall.tbl adds the ABI words of its
# arch/<a>/kernel/Makefile.syscalls (read at derive time, not kept here).
ABIS = {
    "x86_64": ("arch/x86/entry/syscalls/syscall_64.tbl", ["common", "64"], 0),
    "x32": ("arch/x86/entry/syscalls/syscall_64.tbl", ["common", "x32"], 0x40000000),
    "i386": ("arch/x86/entry/syscalls/syscall_32.tbl", ["i386"], 0),
    "arm": ("arch/arm/tools/syscall.tbl", ["common", "eabi"], 0),
    "arm64": ("arch/arm64/tools/syscall_64.tbl", ["common", "64", "@arm64:64"], 0),
    "riscv64": ("scripts/syscall.tbl", ["common", "64", "@riscv:64"], 0),
    "riscv32": ("scripts/syscall.tbl", ["common", "32", "@riscv:32"], 0),
    "loongarch64": ("scripts/syscall.tbl", ["common", "64", "@loongarch:64"], 0),
    "mips_o32": ("arch/mips/kernel/syscalls/syscall_o32.tbl", ["o32"], 4000),
    "mips_n64": ("arch/mips/kernel/syscalls/syscall_n64.tbl", ["common", "n64"], 5000),
    "mips_n32": ("arch/mips/kernel/syscalls/syscall_n32.tbl", ["common", "n32"], 6000),
    "powerpc": ("arch/powerpc/kernel/syscalls/syscall.tbl", ["common", "nospu", "32"], 0),
    "powerpc64": ("arch/powerpc/kernel/syscalls/syscall.tbl", ["common", "nospu", "64"], 0),
    "s390x": ("arch/s390/kernel/syscalls/syscall.tbl", ["common", "64"], 0),
    "sparc64": ("arch/sparc/kernel/syscalls/syscall.tbl", ["common", "64"], 0),
}

ENTRY_PREFIX = re.compile(r"^(compat_sys_|sys32_|sys_ia32_|ia32_sys_|__sys_|sys_)")


def makefile_abis(linux: Path, arch: str, bits: str) -> list:
    mk = linux / "arch" / arch / "kernel" / "Makefile.syscalls"
    out = []
    for line in mk.read_text().splitlines() if mk.is_file() else []:
        m = re.match(rf"syscall_abis_{bits}\s*\+=\s*(.*)", line)
        if m:
            out += m.group(1).split()
    return out


def abi_words(linux: Path, words: list) -> list:
    out = []
    for w in words:
        if w.startswith("@"):
            arch, bits = w[1:].split(":")
            out += makefile_abis(linux, arch, bits)
        else:
            out.append(w)
    return out


def read_table(path: Path, words: list, offset: int) -> list:
    """[(number, name, entry)] of the rows whose ABI column is one of `words`."""
    rows, seen = [], set()
    for line in path.read_text().splitlines():
        p = line.split()
        if len(p) < 3 or p[0].startswith("#") or p[1] not in words:
            continue
        entry = p[3] if len(p) > 3 else "sys_ni_syscall"
        if entry == "sys_ni_syscall" or entry == "-":
            continue
        if p[2] in seen:
            raise SystemExit(f"{path}: {p[2]} twice for {words}")
        seen.add(p[2])
        rows.append((int(p[0]) + offset, p[2], entry))
    return sorted(rows)


def type_only(params: str) -> str:
    out = []
    for p in params.split(","):
        p = re.sub(r"\b__user\b", "", p).strip()
        if p in ("void", ""):
            continue
        m = re.match(r"(.*?[\s\*])(\w+)$", p)
        ty = m.group(1).strip() if m and m.group(1).strip() not in ("", "unsigned", "const", "struct", "union", "enum", "signed") else p
        out.append(re.sub(r"\s*\*\s*", "*", re.sub(r"\s+", " ", ty)).replace("* *", "**"))
    return ", ".join(out)


def signatures(linux: Path) -> dict:
    """{entry point without its sys_ prefix: type-only parameter list}."""
    sigs = {}
    heads = [linux / "include/linux/syscalls.h"] + sorted(linux.glob("arch/*/include/asm/syscalls.h"))
    for h in heads:
        text = re.sub(r"/\*.*?\*/", " ", h.read_text(), flags=re.S)
        text = re.sub(r"\s+", " ", text)
        for m in re.finditer(r"asmlinkage (?:long|int|unsigned long|ssize_t) (?:sys_|ppc_|sparc_|sys32_|__sys_)?(\w+)\(([^)]*)\);", text):
            sigs.setdefault(m.group(1), type_only(m.group(2)))
    return sigs


def defined_signatures(linux: Path, want: set) -> dict:
    """Signatures of entry points no header declares, from their SYSCALL_DEFINEn in arch/."""
    out = {}
    rx = re.compile(r"SYSCALL_DEFINE(\d)\((\w+)((?:,[^,)]*)*)\)")
    for f in sorted(linux.glob("arch/**/*.c")):
        text = f.read_text(errors="replace")
        if "SYSCALL_DEFINE" not in text:
            continue
        for m in rx.finditer(re.sub(r"\s+", " ", text)):
            if m.group(2) in want and m.group(2) not in out:
                parts = [x.strip() for x in m.group(3).split(",")[1:]]
                tys = [re.sub(r"\b__user\b", "", t).strip() for t in parts[0::2]]
                out[m.group(2)] = ", ".join(re.sub(r"\s*\*\s*", "*", re.sub(r"\s+", " ", t)) for t in tys)
    return out


def signature_of(sigs: dict, name: str, entry: str) -> str:
    for key in (ENTRY_PREFIX.sub("", entry), entry, name):
        if key in sigs:
            return sigs[key]
    return "?"


def kernel_release(linux: Path) -> str:
    mk = (linux / "Makefile").read_text()
    v = [re.search(rf"^{k} = (\d+)", mk, re.M).group(1) for k in ("VERSION", "PATCHLEVEL", "SUBLEVEL")]
    return ".".join(v)


def derive(linux: Path, out: Path) -> dict:
    """Write the input into `out` (replaced). Every syscall*.tbl the tree has must belong to
    an ABI above or be listed as unread in index.toml, so a new kernel table is noticed."""
    if out.exists():
        shutil.rmtree(out)
    (out / "tables").mkdir(parents=True)
    tables = sorted(p.relative_to(linux).as_posix() for p in linux.glob("arch/*/**/syscall*.tbl")) + ["scripts/syscall.tbl"]
    used = {t for t, _, _ in ABIS.values()}
    missing = sorted(used - set(tables))
    if missing:
        raise SystemExit(f"linux-syscalls: the tree lacks {missing}: update os_syscalls.ABIS")
    for t in tables:
        (out / "tables" / t).parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(linux / t, out / "tables" / t)
    sigs = signatures(linux)
    rows, entries, words_of = [], {}, {}
    want = set()
    for table, words, _ in ABIS.values():
        for _, name, entry in read_table(linux / table, abi_words(linux, words), 0):
            if signature_of(sigs, name, entry) == "?":
                want |= {ENTRY_PREFIX.sub("", entry), name}
    for k, v in defined_signatures(linux, want).items():
        sigs.setdefault(k, v)
    for abi, (table, words, offset) in ABIS.items():
        words_of[abi] = abi_words(linux, words)
        for number, name, entry in read_table(linux / table, words_of[abi], offset):
            rows.append((abi, number, name, entry))
            entries.setdefault(entry, signature_of(sigs, name, entry))
    (out / "syscalls.tsv").write_text("".join("%s\t%d\t%s\t%s\n" % r for r in rows))
    (out / "signatures.tsv").write_text("".join("%s\t%s\n" % (e, entries[e]) for e in sorted(entries)))
    lines = ["# generated by Scripts/os_syscalls.py; do not edit.", f'kernel = "{kernel_release(linux)}"',
             "unread  = [" + ", ".join(f'"{t}"' for t in tables if t not in used) + "]", ""]
    for abi, (table, _, offset) in ABIS.items():
        lines += [f"[abi.{abi}]", f'table  = "{table}"', "words  = [" + ", ".join(f'"{w}"' for w in words_of[abi]) + "]",
                  f"offset = {offset}", f"count  = {sum(1 for r in rows if r[0] == abi)}", ""]
    (out / "index.toml").write_text("\n".join(lines))
    return {"abis": len(ABIS), "rows": len(rows), "entries": len(entries),
            "unsigned": sum(1 for s in entries.values() if s == "?"), "tables": len(tables)}


def load(root: Path) -> dict:
    """{'kernel': str, 'abi': {abi: {name: (number, entry)}}, 'sig': {entry: types}}."""
    import tomllib
    idx = tomllib.loads((root / "index.toml").read_text())
    abi = {a: {} for a in idx["abi"]}
    for line in (root / "syscalls.tsv").read_text().splitlines():
        a, number, name, entry = line.split("\t")
        abi[a][name] = (int(number), entry)
    sig = dict(line.split("\t", 1) for line in (root / "signatures.tsv").read_text().splitlines())
    return {"kernel": idx["kernel"], "abi": abi, "sig": sig}


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("cmd", choices=["derive"])
    ap.add_argument("--linux-src", type=Path, required=True)
    ap.add_argument("--out", type=Path, required=True)
    a = ap.parse_args()
    print(derive(a.linux_src.resolve(), a.out.resolve()))
    return 0


if __name__ == "__main__":
    sys.exit(main())
