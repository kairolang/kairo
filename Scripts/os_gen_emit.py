"""The model and the writers of Scripts/os_gen.py: placement of every harvested name, the one layout function, the
generated files (constants per area, value headers, the syscall number table, layout pins, api.txt) and the lock.

Nothing here runs a compiler; it takes the harvest results and the share's syscall table as data.
"""

import collections
import hashlib
import json
import re
from pathlib import Path

import os_gen_manifest as M

PRIMS = {"i8", "i16", "i32", "i64", "isize", "u8", "u16", "u32", "u64", "usize", "bool", "f32", "f64"}
LICENSE = ("///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception\n"
           "///   Copyright (c) 2026 Dhruvan Kartik\n")
C_OF = {"i32": "int", "u32": "unsigned int", "i64": "long long", "u64": "unsigned long long",
        "i16": "short", "u16": "unsigned short", "i8": "signed char", "u8": "unsigned char",
        "isize": "long long", "usize": "unsigned long long"}


def banner(path: str, title: str, body: list) -> str:
    left = f"/// --- The Kairo Project "
    right = f" {path} --- ///"
    fill = "-" * max(3, 78 - len(left) - len(right))
    lines = [left + fill + right, "///", f"///   {title}"]
    lines += [f"///   {b}" if b else "///" for b in body]
    lines += ["///", LICENSE.rstrip("\n"), "///", "/// " + "-" * 72 + " ///"]
    return "\n".join(lines) + "\n"


# --- the seed: what the tree says today ---------------------------------------------------------------------------

ROW = re.compile(r"(?:^\s*|\{\s*)pub eval (\w+)\s*:\s*([^=]+?)\s*=\s*(.+?)(?:\s*\})?\s*$")


def read_seed(libos: Path) -> dict:
    """{family: {name: (type, rhs)}} from the `pub eval` rows of every file in Lib/os/<family>/: the types and hand
    forms an earlier generation or a person chose, which the generator keeps."""
    seed = {}
    for d in sorted(p for p in libos.iterdir() if p.is_dir() and p.name != "include"):
        for f in sorted(d.glob("*.k")):
            for ln in f.read_text().splitlines():
                m = ROW.search(ln)
                if m and not m.group(1).startswith("NR_"):
                    seed.setdefault(d.name, {})[m.group(1)] = (m.group(2), m.group(3))
    return seed


def hand_rhs(rhs: str, name: str) -> bool:
    """A right-hand side a person wrote: not the plain NAME! read and not a generated value-header read."""
    return not (re.fullmatch(r"_?\w+!", rhs) or rhs.startswith("c::os::value::"))


# --- the model ----------------------------------------------------------------------------------------------------

class E:
    __slots__ = ("cname", "name", "module", "area", "stem", "ty", "rhs", "guard", "value", "extra", "members")

    def __init__(self, **kw):
        for k in self.__slots__:
            setattr(self, k, kw.get(k))


def vname(name: str) -> str:
    """The lowercase C++ and Kairo name of a value-header constant."""
    low = name.lower()
    return low + "_" if low in M.VALUE_KEYWORDS else low


def kname(c: str) -> str:
    if c.startswith(M.WASI_PREFIX):
        return c[len(M.WASI_PREFIX):]
    return c[1:] if c.startswith(M.RENAME_PREFIXES) else c


def area_of(path: str) -> str:
    """The area of a name from the header that defines it."""
    stem = re.sub(r"\.hh?$", "", path.rsplit("/", 1)[-1].lower())
    for rx in M.AREA_STRIP:
        stem = re.sub(rx, "", stem)
    stem = re.sub(r"\W+", "_", stem).strip("_") or M.DEFAULT_AREA
    return stem + "_h" if stem in M.RESERVED_STEMS and stem != M.DEFAULT_AREA else stem


RANGE = {"i8": (-2 ** 7, 2 ** 7), "u8": (0, 2 ** 8), "i16": (-2 ** 15, 2 ** 15), "u16": (0, 2 ** 16), "i32": (-2 ** 31, 2 ** 31),
         "u32": (0, 2 ** 32), "i64": (-2 ** 63, 2 ** 63), "u64": (0, 2 ** 64)}


def fits(ty: str, vals: list) -> bool:
    """Whether every value fits the Kairo type; a type outside RANGE (ClockId, c::SOCKET) is taken as given."""
    r = RANGE.get(ty.replace("isize", "i64").replace("usize", "u64"))
    return r is None or all(r[0] <= v < r[1] for v in vals)


def kairo_type(vals: list, ctypes: list) -> str:
    lo, hi = min(vals), max(vals)
    unsigned = any(c.startswith("unsigned") for c in ctypes) and lo >= 0
    if lo >= 0 and unsigned:
        return "u32" if hi < 2 ** 32 else "u64"
    if -2 ** 31 <= lo and hi < 2 ** 31:
        return "i32"
    if lo >= 0 and hi < 2 ** 32:
        return "u32"
    if -2 ** 63 <= lo and hi < 2 ** 63:
        return "i64"
    return "u64"


def build_model(H: dict, seed: dict, targets=M.TARGETS):
    """Place every harvested name. Returns (entries, report): entries by module, report with the dropped and moved
    names. A name lives in the most general module whose every member target defines it as an integer; a target that
    defines it as something else keeps the name out of that module."""
    labels = [t[0] for t in targets if t[0] in H]
    fam = {f: [t[0] for t in targets if t[0] in H and f in t[3]] for f in M.FAMILIES}
    cnames = set()
    for l in labels:
        cnames |= set(H[l]["defined"])

    def seed_for(name, mod):
        """(type, hand rhs or None): what the tree chose for `name` in `mod`; failing that what any family chose for the
        type, and, for posix, a portable hand form (one that only wraps NAME!: SA_RESETHAND on Linux does not fit i32)."""
        if name in seed.get(mod, {}):
            ty, rhs = seed[mod][name]
            return ty, (rhs if hand_rhs(rhs, name) else None)
        found = [(m, seed[m][name]) for m in sorted(seed) if name in seed[m]]
        if not found:
            return None
        ty = found[0][1][0]
        if mod == "posix":
            for m, (t2, rhs) in found:
                if hand_rhs(rhs, name) and "c::os::" not in rhs:
                    return t2, rhs
        return ty, None
    entries, dropped, why = {}, {}, {}
    # a name some family binds to its own shim value (SO_RCVTIMEO on 32-bit Linux is the _NEW option) is not posix's:
    # one name with two values in two modules would make `import` of both ambiguous
    famlocal = {n for m, d in seed.items() if m in M.POSIX_MEMBERS for n, (ty, rhs) in d.items()
                if hand_rhs(rhs, n) and "c::os::" in rhs}

    def state(c, l):
        h = H[l]
        return "int" if c in h["ints"] else ("non" if c in h["defined"] else "absent")

    for c in sorted(cnames):
        name = kname(c)
        st = {l: state(c, l) for l in labels}
        mods = []
        P = fam["posix"]
        posix = bool(P) and all(st[l] == "int" for l in P) and name not in famlocal
        if posix:
            mods.append(("posix", P))
        # windows and wasi are never posix members: placed on their own whatever posix has
        for f in ("linux", "darwin", "freebsd", "netbsd", "windows", "wasi"):
            if posix and f in M.POSIX_MEMBERS:
                continue
            L = fam[f]
            if L and any(st[l] == "int" for l in L) and not any(st[l] == "non" for l in L):
                mods.append((f, L))
        if not mods:
            why[name] = "non-integer on " + ", ".join(l for l in labels if st[l] == "non")[:80]
            continue
        for mod, L in mods:
            ints = [H[l]["ints"][c] for l in L if st[l] == "int"]
            guard = mod in M.ALWAYS_GUARDED or any(st[l] != "int" for l in L)
            sd = seed_for(name, mod)
            vals = [i["v"] for i in ints]
            ty = sd[0] if sd and (fits(sd[0], vals) or sd[1]) else kairo_type(vals, [i["t"] for i in ints])
            # --emit-headers and the code generator write a signed type's minimum as the negation of an out-of-range
            # cast, which C++ rejects as a constant: such a name takes the next wider type, and none at i64
            nxt = {"i8": "i16", "i16": "i32", "i32": "i64"}
            while ty in nxt and min(vals) == RANGE[ty][0] and not (sd and sd[1]):
                ty = nxt[ty]
            if ty == "i64" and min(vals) == RANGE["i64"][0]:
                why[name] = "the minimum of i64: the emitted constant overflows"
                continue
            refused = any(c in H[l]["refused"] for l in L if st[l] == "int")
            rhs = f"{c}!"
            if sd and sd[1]:
                rhs = sd[1]
            elif refused:
                rhs = "c::os::value::" + vname(name)
            votes = collections.Counter(area_of(i["f"]) for i in ints)
            area = sorted(votes.items(), key=lambda kv: (-kv[1], kv[0]))[0][0]
            if "c::os::" in rhs and hand_rhs(rhs, name):
                guard = False                 # the shim defines it whatever the macro does (IPPROTO_TCP is an enum on MSVC)
            entries.setdefault(mod, {})[name] = E(cname=c, name=name, module=mod, area=area, stem=area, ty=ty, rhs=rhs,
                                                    guard=guard, value=refused and not hand_rhs(rhs, name),
                                                    extra=False, members=[l for l in L if st[l] == "int"])
    # names a person wrote that the harvest does not carry: kept, in the module the tree had them in
    placed = {n for d in entries.values() for n in d}
    moved, lost = [], []
    for mod, d in seed.items():
        for n, (ty, rhs) in d.items():
            if n in entries.get(mod, {}):
                continue
            if n in placed and "c::os::" not in rhs and any(e.rhs == rhs and e.ty == ty for m in entries for e in [entries[m].get(n)] if e):
                moved.append((n, mod, [m for m in entries if n in entries[m]]))      # the same hand form, another module
                continue
            if hand_rhs(rhs, n):
                entries.setdefault(mod, {})[n] = E(cname=n, name=n, module=mod, area="shim", stem="shim", ty=ty, rhs=rhs,
                                                    guard=False, value=False, extra=True, members=[])
            elif n in placed:
                moved.append((n, mod, [m for m in entries if n in entries[m]]))
            else:
                lost.append((n, mod, why.get(n, "not an integer macro of the manifest's headers on any target")))
    return entries, {"moved": moved, "dropped": lost, "excluded": why}


def split_areas(entries: dict) -> None:
    """Areas of fewer than MIN_AREA_NAMES names join `misc`; one of more than MAX_AREA_NAMES is split by the first word
    of the name into `<area>_<word>` files, the words of fewer than MIN_SPLIT_WORD names sharing `<area>_misc`."""
    for mod, d in entries.items():
        by = collections.defaultdict(list)
        for e in d.values():
            if not e.extra:
                by[e.area].append(e)
        for area, es in by.items():
            if len(es) < M.MIN_AREA_NAMES:
                for e in es:
                    e.area = e.stem = M.DEFAULT_AREA
        by = collections.defaultdict(list)
        for e in d.values():
            by[e.area].append(e)
        for area, es in by.items():
            if len(es) <= M.MAX_AREA_NAMES:
                continue
            words = collections.Counter(e.name.split("_")[0] for e in es)
            for e in es:
                w = e.name.split("_")[0]
                e.stem = f"{area}_{w.lower()}" if words[w] >= M.MIN_SPLIT_WORD else f"{area}_misc"


def layout(e: E):
    """Where a name lands: (module folder, file stem). The only place that decides it."""
    return e.module, e.stem


# --- writers ------------------------------------------------------------------------------------------------------

def uses_types(tys) -> bool:
    for t in tys:
        for w in re.findall(r"[A-Za-z_]\w*", t.split("::")[-1] if t.startswith("c::") else t):
            if t.startswith("c::"):
                break
            if w not in PRIMS:
                return True
    return False


def area_file(mod: str, stem: str, es: list, shim_hdr: str, type_imports: list) -> str:
    es = sorted(es, key=lambda e: (e.name))
    title = f"os::{mod}::{stem}: {len(es)} constants of the {mod} headers."
    out = [banner(f"Lib/os/{mod}/{stem}.k", title,
                  ["Generated by Scripts/os_gen.py from the headers of every target the family has; a name",
                   "that some target lacks sits under `eval if defined!(NAME)`. Do not edit: a",
                   "regeneration rewrites this file."]),
           f"eval if {M.FAMILY_GUARD[mod]} {{",
           f'    ffi "c++" import "../include/{shim_hdr}" as c']
    if uses_types([e.ty for e in es]):
        out += [f"    import {i}" for i in type_imports]
    out.append("")
    for e in es:
        row = f"pub eval {e.name}: {e.ty} = {e.rhs}"
        if e.guard:
            out.append(f"    eval if defined!({e.cname}) {{ {row} }}")
        else:
            out.append(f"    {row}")
    out.append("}")
    return "\n".join(out) + "\n"


def values_header(mod: str, es: list, shim_hdr: str) -> str:
    """include/<module>_values.hh: each name NAME! cannot read as a constexpr of the type os exports it as, in
    namespace os::value under its lowercase name, defined where the macro is."""
    out = ["/* --- The Kairo Project --------- Lib/os/include/%s_values.hh --- *" % mod,
           " *",
           f" *   Generated by Scripts/os_gen.py: the {mod} constants NAME! cannot read (an expansion through a",
           " *   function-like macro such as _IOW or CTL_CODE, or a cast), each as a constexpr of the C type os",
           " *   exports it as. Included by " + shim_hdr + " after the system headers.",
           " *",
           " *   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception",
           " *   Copyright (c) 2026 Dhruvan Kartik",
           " *",
           " * ------------------------------------------------------------------------ */",
           "", "#pragma once", "",
           # a macro such as AI_IDN_ALLOW_UNASSIGNED is deprecated by the libc: reading it here is the point
           '#pragma clang diagnostic push', '#pragma clang diagnostic ignored "-Wdeprecated-declarations"', '#pragma clang diagnostic ignored "-Wdeprecated"',
           "", "namespace os::value {", ""]
    for e in sorted(es, key=lambda e: e.name):
        ct = C_OF.get(e.ty)
        if ct is None:
            continue
        out.append(f"#ifdef {e.cname}")
        out.append(f"constexpr {ct} {vname(e.name)} = static_cast<{ct}>({e.cname});")
        out.append("#endif")
    out += ["", "} // namespace os::value", "", "#pragma clang diagnostic pop", ""]
    return "\n".join(out)


def blank_module(mod: str) -> str:
    return banner(f"Lib/os/{mod}/module.k", f"os::{mod}: the family's modules, one per area (os::{mod}::<area>::<name>).",
                  ["The module itself holds nothing; a program imports the area it uses."])


def sha(b: bytes) -> str:
    return hashlib.sha256(b).hexdigest()


# --- the syscall number table -------------------------------------------------------------------------------------

def nr_file(tab: dict) -> str:
    """os::linux::nr: NR_<NAME> for every syscall of the kernel's tables, per ABI, as literals (-1 where the ABI has
    none, which the wrappers return as -ENOSYS). `tab` is os_syscalls.load()['abi']. A name with a chain (the wide
    forms) takes the first candidate the ABI defines; on a 32-bit ABI a wide name never falls back to the plain call."""
    chains = dict(M.NR_CHAINS)
    names = sorted({n for a in tab.values() for n in a} - M.NR_SKIP)
    # a table name with a leading underscore (_llseek, _newselect) loses it: a Kairo name may not hold `__`
    kn = {}
    for n in sorted(names, key=lambda n: (n.startswith("_"), n)):
        k = re.sub(r"_+", "_", n.upper()).lstrip("_")
        while k in kn:
            k += "_"             # _llseek next to llseek
        kn[k] = n
    allnames = sorted(set(kn) | set(chains))
    out = [banner("Lib/os/linux/nr.k", f"os::linux::nr: syscall numbers, {len(allnames)} names for {len(tab)} ABIs.",
                  ["Generated by Scripts/os_gen.py from the kernel's syscall tables (the share's linux-syscalls).",
                   "-1 marks a call the ABI does not have. Do not edit."]),
           "eval if defined!(__linux__) {", '    ffi "c++" import "../include/linux.hh" as c', ""]
    for name, shim in M.NR_SHIM:
        out.append(f"    pub eval NR_{name}: isize = c::os::{shim} as isize")
    for abi in sorted(tab):
        rows = tab[abi]
        out.append("")
        out.append(f"    eval if {M.ABI_GUARD[abi]} {{")
        for n in allnames:
            if n in chains:
                v = -1
                for i, cand in enumerate(chains[n]):
                    wide_only = n in M.NR_WIDE and i == len(chains[n]) - 1 and abi not in M.ABI_64 and len(chains[n]) > 1
                    if cand in rows and not wide_only:
                        v = rows[cand][0]
                        break
            else:
                v = rows[kn[n]][0] if kn[n] in rows else -1
            out.append(f"        pub eval NR_{n}: isize = {v}")
        out.append("    }")
    out.append("}")
    return "\n".join(out) + "\n"


# --- layout pins --------------------------------------------------------------------------------------------------

ARCH_GUARD = {"x86_64": "defined(__x86_64__) && !defined(__ILP32__)", "i686": "defined(__i386__)",
              "aarch64": "defined(__aarch64__)", "armv7": "defined(__arm__)",
              "riscv64": "defined(__riscv) && defined(__LP64__)"}


def layout_header(sizes: dict) -> str:
    """include/linux_layout.hh. `sizes` is {arch: {struct: (size, align)}} agreed by every Linux target of the arch."""
    out = ["/* --- The Kairo Project ------ Lib/os/include/linux_layout.hh --- *", " *",
           " *   Generated by Scripts/os_gen.py: the size and alignment of the kernel structs os::linux passes to",
           " *   syscalls, per arch, as every Linux libc of the arch lays them out. A drift fails the build.",
           " *", " *   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception",
           " *   Copyright (c) 2026 Dhruvan Kartik", " *",
           " * ------------------------------------------------------------------------ */", "", "#pragma once", ""]
    for arch in sorted(sizes):
        if not sizes[arch]:
            continue
        out.append(f"#if {ARCH_GUARD[arch]}")
        for s, (sz, al) in sorted(sizes[arch].items()):
            out.append(f'static_assert(sizeof(struct {s}) == {sz} && alignof(struct {s}) == {al}, "{s} layout on {arch}");')
        out.append("#endif")
        out.append("")
    return "\n".join(out)


# --- api.txt ------------------------------------------------------------------------------------------------------

def api_text(kairo_entries: set, bound: set, fns: dict, macros: dict, syscalls: dict) -> str:
    """[kairo] what the module exports, [c] what the platform has (deduplicated across the module's targets), `+`
    on a name os binds. fns {name: [types]}, macros {name: [arity]}, syscalls {name: signature}."""
    lines = ["[kairo]"] + sorted(kairo_entries) + ["", "[c]"]
    for n in sorted(fns):
        lines.append(f"{'+' if n in bound else ' '}fn {n} {' | '.join(sorted(fns[n]))}")
    for n in sorted(macros):
        lines.append(f"{'+' if n in bound else ' '}macro {n}({'|'.join(str(x) for x in sorted(macros[n]))})")
    for n in sorted(syscalls):
        sig, mark = syscalls[n]
        lines.append(f"{mark}syscall {n}({sig})")
    return "\n".join(lines) + "\n"
