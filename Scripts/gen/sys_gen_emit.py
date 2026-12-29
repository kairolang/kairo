"""The sys generator's resolution and emitter: which os function each backend line means on each target, how its
arguments and result convert, what a failed call does, and the Kairo text of the function."""

import re
from pathlib import Path

from common import version_key
from gen.sys_gen_model import (ARCH_GUARDS, INTS, LEVEL_TARGET, LEVELS, PARENT, POSIX, Family, GenError, Tiers, alias, expand_lanes,
                           int_of, norm_type, read_floors, read_source, split_top)

TOKEN_RE = re.compile(r'"(?:[^"\\]|\\.)*"|(?<![\w.])([A-Za-z_]\w*)')
LITERAL_RE = re.compile(r"null|true|false|-?\d\w*|\"(?:[^\"\\]|\\.)*\"")
OWN_FAMILIES = {"linux": ["linux", "posix"], "darwin": ["darwin", "posix"], "freebsd": ["freebsd", "posix"],
                "netbsd": ["netbsd", "posix"], "windows": ["windows", "windows_crt"], "legacy16": ["legacy"],
                "wasip2": ["wasi"]}
# A level's compile-time test reads sys::cpu's BASELINE_LEVEL (the index of the build's level in LEVELS), which
# derives it from the target's feature macros: the features a level needs are stated there and nowhere else.
BASELINE_LEVEL = "cpu::BASELINE_LEVEL"
# sys::cpu's DISPATCH: whether the build calls a variant above its level through a slot (--cpu-dispatch)
DISPATCH = "cpu::DISPATCH"
# the architectures sys::cpu detects at run time; elsewhere (wasm) a `cpu` line selects at compile time only
RUNTIME_ARCHS = ("x86_64", "aarch64", "riscv64")
# a dispatch slot is filled before user globals (401 and up) and after sys::cpu's detection (300, a `once` value)
SLOT_PRIORITY = 301
# where the build has the vector state an architecture's lowest level needs; without it (x86-64 --kernel-mode, aarch64
# general registers only) a `cpu` line falls to its `else` variant and no per-level file is imported
VECTOR_STATE = {"x86_64": "defined!(__SSE2__)", "aarch64": "defined!(__ARM_NEON)"}


def cpu_guard(arch):
    """The condition under which a `cpu` line's variants for `arch` exist in a build."""
    return ARCH_GUARDS[arch] + (f" && {VECTOR_STATE[arch]}" if arch in VECTOR_STATE else "")
WORDS = {"as", "null", "true", "false", "self", "unsafe", "c", "bool", *INTS}
CONTROL = {"if", "while", "for", "match", "return", "loop", "fn", "defined"}
VECTOR_RE = re.compile(r"\b(?:__builtin_)?[iuf](8|16|32|64)x(\d+)\b")
# a source file named `<name>_<level>.k` is built on its own for that CPU level; `<name>_levels.k` is a kernel
# written once and stamped into one such file per level a `cpu` line names one of its functions at
TEMPLATE_RE = re.compile(r"_levels$")
LEVEL_FILE_RE = re.compile(r"_(" + "|".join(sorted({lv for ls in LEVELS.values() for lv in ls} - {"base"}, key=len, reverse=True)) + r")$")
WIDENED_TYPES = {"ModeT"}
HOLDER_RE = re.compile(r"([A-Z]\w*\(.*\))\.(\w+\(\))")
BK = "@@BK@@"       # stands for the backend in a per-function cold function's name until branches are grouped
ARCH = "@@A:{}@@"   # stands for an architecture in a cold function's name: its plan joins the target's when the rest is the same


def rewrite(expr, fn):
    """Replace identifiers outside string literals and paths: fn(name, text before, text after) -> text or None."""
    out, pos = [], 0
    for m in TOKEN_RE.finditer(expr):
        if m.group(1) is None:
            continue
        before, after = expr[:m.start()], expr[m.end():]
        if before.endswith("::") or after.lstrip().startswith("::"):
            continue
        new = fn(m.group(1), before, after)
        if new is not None:
            out.append(expr[pos:m.start()] + new)
            pos = m.end()
    out.append(expr[pos:])
    return "".join(out)


# where a probe's cold part takes the candidates after it (Emitter.plan)
FALLBACK = "\x00fallback"


def ind(lines, n=1):
    return ["    " * n + ln if ln else ln for ln in lines]


def base_type(ty):
    return ty.strip().rstrip("?").strip()


def snake(name):
    return re.sub(r"(?<=[a-z0-9])(?=[A-Z])", "_", name).lower()


def cast(text, src, dst, spelled=None):
    """`text as dst`, or `text` when both are the same integer type."""
    return text if int_of(src) and int_of(src) == int_of(dst) else f"({text} as {spelled or dst})"


# C typedefs the os families export for pointers
# the typedefs every loaded family's api.attrs lists under [pointer]
POINTER_TYPES = set()


def is_ptr(ct):
    return "*" in ct or ct.strip() in POINTER_TYPES


def ptr(ct):
    """The declarator prefix of a binding that holds a value of C type `ct`: a raw pointer's name says so."""
    return "unsafe *" if is_ptr(ct) else ""


def code_eq(const, ty):
    """The test of an i32 error code against an os constant of type `ty`."""
    return f"code == {const}" + ("" if ty == "i32" else " as i32")


def match_arm(labels, value):
    """One `case` arm of a match: several labels go one to a line, under the first."""
    pad = " " * len("case ")
    return [f"case {labels[0]}" + ("," if len(labels) > 1 else f" => {value}")] \
        + [f"{pad}{lb}" + ("," if n < len(labels) - 1 else f" => {value}") for n, lb in enumerate(labels[1:], 1)]


# Names that carry one value on a target (backend name: groups). A match with two labels of one value fails to build
# (SC121E, SC122E), so `translate` keeps the first name of a group on those targets and drops the rest; on the others
# the values differ and every name stays. The build of a target that has a repeat not listed here says which.
SAME_VALUE = {
    "linux": [frozenset({"ENOTSUP", "EOPNOTSUPP"})],
    "freebsd": [frozenset({"ENOTSUP", "EOPNOTSUPP"})],
    "windows": [frozenset({"ERROR_NOT_ENOUGH_MEMORY", "WSA_NOT_ENOUGH_MEMORY"})],
}


def stem_of(path):
    """A source's name without `.k` or `.k.in`: `text_levels` for text_levels.k.in."""
    return re.sub(r"\.k(\.in)?$", "", Path(path).name)


def out_rel(path, root):
    """Where a source's generated file goes in the tree: a `.k.in` template becomes the `.k` it expands to."""
    return re.sub(r"\.in$", "", Path(path).relative_to(root).as_posix())


def file_target(text):
    """The string of a file's `@set_file_target` line, its first item, or None."""
    first = next((ln.strip() for ln in text if ln.strip() and not ln.lstrip().startswith("//")), "")
    m = re.match(r'@set_file_target\("([^"]*)"\)', first)
    return m.group(1) if m else None


def chain(branches, last=None, word="eval if"):
    """`eval if G { ... } else if G { ... } else { last }` over (guard, lines) pairs."""
    out = []
    for n, (guard, lines) in enumerate(branches):
        out += [f"{'} else if' if n else word} {guard} {{"] + ind(lines)
    if last is not None and branches:
        out += ["} else {"] + ind(last)
    return out + ["}"] if branches else list(last or [])


class Gen:
    """One run over a sys tree. `emit_source` gives a generated file; `info` and `used` feed explain, matrix and
    the signature lock."""

    def __init__(self, sys_root: Path, os_root: Path, init_priority=True):
        self.sys_root, self.init_priority = sys_root, init_priority
        self.tiers = Tiers.read(sys_root / "TIERS")
        self.floors = read_floors(sys_root / "FLOORS", self.tiers)
        self.families = {d.name: Family(d.name, d) for d in sorted(os_root.iterdir()) if (d / "api.txt").is_file()}
        self.families["standin"] = Family("standin", sys_root / "standin")
        POINTER_TYPES.clear()
        POINTER_TYPES.update(*(f.pointers for f in self.families.values()))
        self.sources = []
        for p in sorted([*sys_root.rglob("*.k"), *sys_root.rglob("*.k.in")]):
            rel = Path(re.sub(r"\.k(\.in)?$", "", p.relative_to(sys_root).as_posix()))
            self.sources.append(read_source(p, "::".join(rel.parts)))
        self.directives = {}        # kind -> owner -> [(source, directive)]
        self.sys_consts, self.macros, self.members = set(), set(), {}
        for s in self.sources:
            self.sys_consts |= s.consts
            self.macros |= s.macros
            self.members.update(s.members)
            for d in s.types:
                self.directives.setdefault(d.kind, {}).setdefault(d.owner, []).append((s, d))
        self.info = {}              # (module, function) -> {target: {...}}
        self.used = {}              # os function signature key -> OsFn
        self.imports = {}           # (family, area) -> set of targets, for the file being emitted
        self.flags = []             # probe flags of the file being emitted
        self.cur = None             # the source being emitted
        self.level_imports = set()  # (arch, module) of the per-level files the file being emitted calls
        self.stamps, self.level_names = self.scan_levels()

    # --- CPU levels -----------------------------------------------------------------------------------------

    def scan_levels(self):
        """({template source path: [levels]}, {variant name: (module, built at its own level, signature)}): the levels
        each `<name>_levels.k` is stamped at, which are those a `cpu` line names one of its functions at, and every
        function a per-level file declares."""
        templates = [s for s in self.sources if TEMPLATE_RE.search(stem_of(s.path))]
        stamps, names = {s.path: [] for s in templates}, {}
        wanted = {(lv, nm) for s in self.sources for f in s.functions for _, _, vs in f.cpu for lv, _, nm in vs}
        for s in templates:
            decls = self.template_decls(s)
            for lv, nm in sorted(wanted):
                base = nm[:-len(lv) - 1] if nm.endswith("_" + lv) else None
                if base in decls and lv not in stamps[s.path]:
                    stamps[s.path].append(lv)
            for lv in stamps[s.path]:
                arch = next(a for a, ls in LEVELS.items() if lv in ls)
                module = re.sub(r"_levels$", "_" + lv, s.module)
                for d, sig in decls.items():
                    names[f"{d}_{lv}"] = (module, lv in LEVEL_TARGET.get(arch, {}), sig)
        for s in self.sources:
            if LEVEL_FILE_RE.search(stem_of(s.path)):
                own = file_target(s.text) is not None
                for d, sig in s.decls.items():
                    names.setdefault(d, (s.module, own, sig))
        return stamps, names

    # --- targets and names ----------------------------------------------------------------------------------

    def fams(self, t):
        return [self.families[f] for f in OWN_FAMILIES.get(t, [t]) + ["standin"] if f in self.families]

    @staticmethod
    def rank(backends, t):
        return 3 if t in backends else 2 if (t in POSIX and "posix" in backends) or PARENT.get(t) in backends \
            else 1 if "else" in backends else 0

    def pick(self, items, t, path):
        """The most specific of `items` (each has .backends and .line) that names `t`, or None."""
        best, top = None, 0
        for it in items:
            r = self.rank(it.backends, t)
            if r and r == top:
                raise GenError(path, it.line, f"this line and line {best.line} both name '{t}' with the same specificity")
            if r > top:
                best, top = it, r
        return best

    def use(self, t, family, area):
        self.imports.setdefault((family, area), set()).add(t)

    def const(self, t, name):
        """(qualified text, type) of an os constant visible to `t`, or None."""
        for fam in self.fams(t):
            if name in fam.consts:
                area, ty = fam.consts[name]
                self.use(t, fam.name, area)
                return f"{'standin' if fam.name == 'standin' else 'os_' + fam.name}_{area}::{name}", ty
        return None

    def match_arms(self, t, d, path, want, file_consts=()):
        """(typed constants, [(labels, result)], the `_` result, the label type) of directive `d`'s arms, for a match
        whose scrutinee has type `want` (the first constant's, when None). A pattern holds no cast, so a constant of
        another type is a file-level constant of that type; a name that repeats an earlier name's value on `t` is left
        out (SAME_VALUE)."""
        consts, arms, default, seen = [], [], None, set()
        for left, right in d.arms:
            if left == "_":
                default = right
                continue
            labels = []
            for c in split_top(left, "|"):
                group = next((g for g in SAME_VALUE.get(t, ()) if c in g), None)
                if group is not None and group in seen:
                    continue
                seen.add(group)
                if c in file_consts:        # a constant of the file itself: a code sys raises where no OS has one
                    labels.append(c)
                    continue
                q, ty = self.need_const(t, c, path, d.line)
                want = want or self.qtype(t, ty)
                if self.qtype(t, ty) != want:
                    consts.append(f"priv eval {c}: {want} = {q} as {want}")
                    q = c
                labels.append(q)
            if labels:
                arms.append((labels, right))
        return consts, arms, default, want

    def need_const(self, t, name, path, line):
        c = self.const(t, name)
        if c is None:
            raise GenError(path, line, f"constant '{name}' is not defined for {t}")
        return c

    def qual(self, t, expr, local, path, line):
        """`expr` with every os constant qualified. An upper-case name nothing defines is an error."""
        def one(name, before, after):
            if name in local:
                return None
            c = self.const(t, name)
            if c:
                return c[0]
            ty = self.qtype(t, name)
            if ty != name:
                return ty
            if re.fullmatch(r"[A-Z][A-Z0-9_]+", name) and name not in self.sys_consts and not after.startswith("!"):
                raise GenError(path, line, f"constant '{name}' is not defined for {t}")
            return None
        return rewrite(expr, one)

    def qtype(self, t, ty):
        """A C type from api.txt with the family's type names qualified."""
        def one(name, before, after):
            for fam in self.fams(t):
                if name in fam.types:
                    self.use(t, fam.name, fam.types[name])
                    return f"os_{fam.name}_{fam.types[name]}::{name}"
            return None
        return rewrite(ty, one)

    def os_type(self, t, name):
        """The family type a `from` or `to` line names, matched without case: (declared name, qualified text)."""
        for fam in self.fams(t):
            for ty, area in fam.types.items():
                if ty.lower() == name.lower():
                    self.use(t, fam.name, area)
                    return ty, f"os_{fam.name}_{area}::{ty}"
        return None

    def cost(self, f):
        if "cost" in f.attrs:
            return int(f.attrs["cost"])
        return 30 if f.family == "standin" else 10 if (f.family, f.area) == ("linux", "sys") else 20

    def resolve_fn(self, t, cand, fn, path):
        """The os function a call means on `t`: the cheapest bound function of that name whose arity fits."""
        area, _, bare = cand.name.rpartition("::")
        found = []
        for depth, fam in enumerate(self.fams(t)):
            for f in fam.fns.get(bare, []):
                if (not area or f.area == area) and self.fits(fn, cand, f):
                    found.append((self.cost(f), depth, f))
        found.sort(key=lambda x: x[:2])
        if len(found) > 1 and found[0][:2] == found[1][:2]:
            a, b = found[0][2], found[1][2]
            raise GenError(path, cand.line, f"'{bare}' is ambiguous on {t}: write {a.area}::{bare} or {b.area}::{bare}")
        return found[0][2] if found else None

    def fits(self, fn, cand, f):
        """Whether the call's arguments fill `f`'s parameters: a slice fills a pointer and the length after it."""
        ci = 0
        for a in cand.args:
            ci += 2 if self.slice_param(fn, a) and ci < len(f.params) and "*" in f.params[ci] else 1
        return ci == len(f.params)

    @staticmethod
    def slice_param(fn, arg):
        p = next((p for p in fn.params if p.name == arg), None)
        return p is not None and re.fullmatch(r"\[\s*(const\s+)?[\w:]+\s*;\s*\]", p.type) is not None

    def floor(self, t, arch):
        fl = self.floors.get(t, {})
        return fl.get(arch, fl.get(""))

    # --- conversions ----------------------------------------------------------------------------------------

    def typed(self, kind, owner, t, path, match=lambda d: True):
        cands = [d for _, d in self.directives.get(kind, {}).get(owner, []) if match(d)]
        return self.pick(cands, t, path)

    def to_c(self, t, p, ct, path, line):
        """The text that passes parameter `p` where the os function takes `ct`, or (declaration, text)."""
        owner = base_type(p.type)
        d = self.typed("raw", owner, t, path, lambda d: norm_type(d.name) == norm_type(ct))
        if d:
            members = self.members.get(owner, [])

            def one(name, before, after):
                if name == "self":
                    return p.name
                return f"{p.name}.{name}" if name in members and not after.lstrip().startswith("(") else None
            text = self.qual(t, rewrite(d.to_c, one), {p.name}, path, d.line)
            held = HOLDER_RE.fullmatch(text)    # `Type(args).method()`: the value outlives the call (a path buffer)
            return ("hold", held.group(1), held.group(2)) if held else text
        pointee = re.sub(r"^(unsafe\s+)?\*\s*(const\s+)?", "", ct)
        if pointee != ct and self.typed("to", owner, t, path, lambda d: d.name.lower() == pointee.lower()):
            return (f"var {p.name}_c = {p.name}.to_{pointee.lower()}()", f"unsafe &{p.name}_c")
        if int_of(ct) and self.typed("flags", owner, t, path, lambda d: not d.name):
            return f"{p.name}.to_flags()"
        if int_of(p.type) and int_of(ct):
            return p.name if int_of(p.type) == int_of(ct) else f"{p.name} as {self.qtype(t, ct)}"
        if int_of(p.type) and re.fullmatch(r"\w+", ct) and any(ct in fam.types for fam in self.fams(t)):
            # an OS typedef: a cast, except where sys passes a narrower integer the compiler widens (mode_t)
            return p.name if ct in WIDENED_TYPES else f"{p.name} as {self.qtype(t, ct)}"
        if norm_type(p.type) == norm_type(ct):
            return p.name
        raise GenError(path, line, f"no conversion from '{p.type}' to '{ct}' on {t}: no 'raw' line of {owner} names '{ct}'")

    def from_c(self, t, kt, value, ct, path, line):
        """The text that turns `value`, of C type `ct`, into the declared return type `kt`."""
        owner = base_type(kt)
        if self.typed("from", owner, t, path, lambda d: d.name.lower() == ct.lower()):
            return f"{owner}::from_{ct.lower()}({value})"
        d = self.typed("raw", owner, t, path, lambda d: norm_type(d.name) == norm_type(ct))
        if d:
            return self.qual(t, rewrite(d.from_c, lambda n, b, a: value if n == "r" else None), {"r"}, path, d.line)
        if int_of(owner) and int_of(ct):
            return value if int_of(owner) == int_of(ct) else f"{value} as {owner}"
        if norm_type(owner) == norm_type(ct):
            return value
        raise GenError(path, line, f"no conversion from '{ct}' to '{kt}' on {t}: no 'raw' or 'from' line of {owner} names '{ct}'")

    # --- one candidate --------------------------------------------------------------------------------------

    def capture(self, t, f, path, line):
        """(failure test, success test, the code, whether the code needs r) of a fallible os function."""
        cap, arg = f.capture, f.attrs[f.capture]
        last = "cold::win_code()" if f.family.startswith("windows") else "cold::libc_code()"
        if cap in ("invalid", "wsa", "sentinel"):
            name = {"invalid": "INVALID_HANDLE_VALUE", "wsa": "SOCKET_ERROR"}.get(cap, arg)
            getter = next((x for fam in self.fams(t) for x in fam.fns.get(name.lower(), [])), None)
            if re.fullmatch(r"-?\d\w*", name):
                x = name
            elif self.const(t, name) is None and getter:    # a value os exports as a function
                self.use(t, getter.family, getter.area)
                x = f"(unsafe {getter.qual()}())"
            else:
                x = self.need_const(t, name, path, line)[0]
        row = {"neg": ("(r as usize) >= cold::ERR_MIN", "(r as usize) < cold::ERR_MIN", "(-r) as i32", True),
               "errno": ("r == -1", "r != -1", "cold::libc_code()", False),
               "ret": ("r != 0", "r == 0", "r as i32", True),
               "bool": ("r == 0", "r != 0", "cold::win_code()", False),
               "null": ("r == &null", "r != &null", last, False),
               "status": ("r < 0", "r >= 0", "cold::nt_code(r)", True),
               "efi": ("(r as isize) < 0", "(r as isize) >= 0", "cold::efi_code(r)", True)}.get(cap)
        if row is None:
            row = (f"r == {x}", f"r != {x}", "cold::wsa_code()" if cap == "wsa" else last, False)
        if "clear" in f.attrs:      # 0 is a failure and a valid result: a zero code after the call is success
            row = (f"{row[0]} && {last} != 0", f"({row[1]} || {last} == 0)", row[2], row[3])
        return row

    def reaches(self, backends, t, line):
        """Whether a line naming `backends` applies on `t`, whose backend line is `line`: `else` reaches the targets that
        take the `else` line."""
        return bool(self.rank([b for b in backends if b != "else"], t) or ("else" in backends and "else" in line.backends))

    def firsts(self, fn, t, line, path):
        """The `if` lines on `t`, as the statements that come before the call."""
        out, notes = [], []
        for ln, backends, cond, expr in fn.firsts:
            if self.reaches(backends, t, line):
                self.seen_firsts.add(ln)
                notes.append(f"if {cond} => {expr}")
                if expr == "nop":
                    if fn.ret:
                        raise GenError(path, ln, f"'nop' in '{fn.name}', which returns '{fn.ret}': write '=> <expression>'")
                    body = ["return"]
                elif expr.startswith("raise "):
                    if not fn.panic:
                        raise GenError(path, ln, f"'raise' in '{fn.name}', which has no panic set")
                    group = snake(re.sub(r"Error$", "", fn.panic))
                    body = [f"cold::fail_{group}({expr[6:]})"] \
                        + ([f'crash!("{fn.module}::{fn.name}: fail_{group} returned")'] if fn.ret else ["return"])
                else:
                    body = [f"return {expr}"] if fn.ret else [expr, "return"]
                out += [f"if {cond} {{"] + ind(body) + ["}"]
        if notes:
            self.info[(fn.module, fn.name)][t]["firsts"] = notes
        return out

    def outcomes(self, fn, t, line, path):
        """The outcome lines that apply on `t`, each with its codes resolved: (outcome, [(text, type)])."""
        out = []
        for o in fn.outcomes:
            if o.backends and not self.reaches(o.backends, t, line):
                continue
            if o.codes[0] in ("any", "would_block"):
                out.append((o, []))
                continue
            codes = [c for c in (self.const(t, n) for n in o.codes) if c]
            self.seen_codes |= {(o.line, n) for n in o.codes if self.const(t, n)}
            if codes:
                out.append((o, codes))
        return out

    def candidate(self, src, fn, t, arch, line, cand, f, probe, note):
        """(hot lines, cold function lines) of one candidate."""
        path, names = src.path, {p.name for p in fn.params}
        ret = (lambda v: f"return {v}") if fn.ret else (lambda v: "return")
        if cand.kind == "hand":
            word = max(line.backends, key=lambda b: self.rank([b], t))
            hname = f"{fn.name}_{word}"
            want = re.sub(r"\s+", " ", fn.signature().split(fn.name, 1)[1]).strip()
            if src.decls.get(hname) != want:
                raise GenError(path, cand.line, f"'hand' needs 'priv fn {hname}{want}' in this file"
                               + (f"; found '{hname}{src.decls[hname]}'" if hname in src.decls else ""))
            note["call"], note["kind"] = f"hand {hname}", "hand"
            call = f"{hname}({self.forward(fn)})"
            return [f"return {call}"] if fn.ret else [call, "return"], []
        if cand.kind == "nop":
            if fn.ret:
                raise GenError(path, cand.line, f"'nop' in a function that returns '{fn.ret}': write '=> <expression>'")
            note["call"], note["kind"] = "nop", "nop"
            return ["return"], []
        if cand.kind == "expr":
            self.null_rule(fn, cand.expr, path, cand.line)
            note["call"], note["kind"] = f"=> {cand.expr}", "expr"
            value = self.qual(t, cand.expr, names, path, cand.line)
            return [ret(value)] if fn.ret else [value, "return"], []      # no value to return, still has to run

        cap = f.capture
        self.used[f.sig().split("(")[0]] = f
        self.use(t, f.family, f.area)
        if len({a for a in cand.args if a.endswith("[]")}) > 1:
            raise GenError(path, cand.line, "a call has at most one sized buffer")
        hoist, args, outs, sized, ci = [], [], [], None, 0
        local = set(names) | {"r"}
        for n, a in enumerate(cand.args):
            ct = f.params[ci]
            m = re.fullmatch(r"out(?:\s+(\w+))?(\[\])?(?:\s*=\s*(.+))?", a)
            if m:
                pointee = re.sub(r"^(unsafe\s+)?\*\s*", "", ct)
                if pointee == ct or pointee.startswith("const "):
                    raise GenError(path, cand.line, f"'out' needs a writable pointer parameter; '{f.name}' takes '{ct}' here")
                # a buffer is stored as plain integers: the C character types have no default value to fill it with
                store = {"void": "u8", "c_char": "u8", "c_wchar": "u16"}.get(pointee, pointee) if m.group(2) else pointee
                name, ty = m.group(1) or f"o{len(outs)}", self.qtype(t, store)
                if m.group(2):
                    if "sized" not in f.attrs:
                        raise GenError(path, cand.line, f"'out {name}[]' needs @sized on '{f.name}' in api.attrs")
                    sized = {"name": name, "elem": ty, "ct": f"[{store};]", "n": 260 if int_of(pointee) == "u16" else 512}
                    if store == pointee or pointee == "void":
                        args.append(f"{name}_p")
                    else:
                        self.ctypes.add(pointee)
                        args.append(f"unsafe ({name}_p as unsafe *{pointee})")
                    local |= {"cap"}
                else:
                    outs.append([name, ty, pointee, m.group(3) or ("0" if int_of(pointee) else "")])
                    args.append(f"unsafe &{name}")
                local.add(name)
                ci += 1
            elif a == "cap":
                args.append(("cap", ct))
                ci += 1
            elif LITERAL_RE.fullmatch(a):
                args.append("&null" if a == "null" and is_ptr(ct) else a)
                ci += 1
            elif a in names and norm_type(next(p for p in fn.params if p.name == a).type) == norm_type(ct):
                args.append(("&" if next(p for p in fn.params if p.name == a).mode == "@inout" else "") + a)
                ci += 1
            elif self.slice_param(fn, a):
                lt = f.params[ci + 1]
                if not int_of(lt):
                    raise GenError(path, cand.line, f"'{a}' is a slice: '{f.name}' must take a pointer then a length, not '{lt}'")
                size = f"{a}.size()"
                limit = self.maxlen(t, f, path, cand.line)
                narrow = int_of(lt) != "usize"
                if (narrow or limit) and base_type(fn.ret) != "usize":
                    raise GenError(path, cand.line, f"'{f.name}' takes a shorter length than '{a}' may have: only a "
                                   "function that returns the count done may pass a clamped length")
                if limit:
                    size = f"cold::clamp_max({size}, {limit})"
                if narrow:
                    size = f"cold::clamp_{int_of(lt)}({size})"
                cptr = self.qtype(t, ct)
                if re.search(r"\bc_w?char$", ct.strip()):     # a nullable u8 view reaches a character pointer through its own pointee
                    cptr = f"{'unsafe *const' if 'const' in ct else 'unsafe *'} u8) as {cptr}".replace("unsafe * u8", "unsafe *u8")
                    hoist += [f"const unsafe *a{n} = unsafe (({a}.data() as {cptr})", f"const a{n}n = {size}"]
                else:
                    hoist += [f"const unsafe *a{n} = unsafe ({a}.data() as {cptr})", f"const a{n}n = {size}"]
                args += [f"a{n}", f"a{n}n"]
                ci += 2
            elif a in names:
                conv = self.to_c(t, next(p for p in fn.params if p.name == a), ct, path, cand.line)
                if isinstance(conv, tuple) and conv[0] == "hold":
                    hoist.append(f"var a{n}_h = {conv[1]}")
                    if fn.panic:    # what the holder refused (a NUL inside a path) fails before the call
                        group = snake(re.sub(r"Error$", "", fn.panic))
                        hoist.append(f"@unlikely if a{n}_h.invalid() {{ cold::fail_{group}(cold::path_error(a{n}_h.nul())) }}")
                    hoist.append(f"const unsafe *a{n} = unsafe a{n}_h.{conv[2]}")
                    args.append(f"a{n}")
                elif isinstance(conv, tuple):
                    hoist.append(conv[0])
                    args.append(conv[1])
                else:
                    hoist.append(f"const {ptr(ct)}a{n} = {conv}")
                    args.append(f"a{n}")
                ci += 1
            else:
                hoist.append(f"const {ptr(ct)}a{n} = {self.qual(t, a, local, path, cand.line)}")
                args.append(f"a{n}")
                ci += 1
        if any(isinstance(a, tuple) for a in args) and not sized:
            raise GenError(path, cand.line, "'cap' is the capacity of an 'out name[]' buffer: the call has none")
        args = [cast(f"{sized['name']}_cap", "usize", a[1], self.qtype(t, a[1])) if isinstance(a, tuple) else a for a in args]
        rlen = cast("r", f.ret, "usize")
        call = f"{'' if f.family == 'standin' else 'unsafe '}{f.qual()}({', '.join(args)})"
        callst = call if f.ret == "void" else f"const {ptr(f.ret)}r = {call}"
        decl = [f"var {n}: {ty}" + (f" = {self.qual(t, init, local, path, cand.line)}" if init else "") for n, ty, _, init in outs]
        if "clear" in f.attrs:
            reset = "SetLastError" if f.family.startswith("windows") else "set_err"
            rf = next((x for fam in self.fams(t) for x in fam.fns.get(reset, [])), None)
            if rf is None:
                raise GenError(path, cand.line, f"@clear on '{f.name}' needs '{reset}' in the os families of {t}")
            self.use(t, rf.family, rf.area)
            self.used[rf.sig().split("(")[0]] = rf
            decl.append(f"unsafe {rf.qual()}(0)")
        note.update(call=f"{f.family}::{f.area}::{f.name}", kind="stand-in" if f.family == "standin" else "os",
                    capture=cap + (f"({f.attrs[cap]})" if f.attrs[cap] else ""), eintr=f.attrs.get("eintr", "none"),
                    since=f.attrs.get("since", ""), args=hoist + decl)

        # the result
        def result(value=None, ct=None):
            if cand.expr is not None:
                self.null_rule(fn, cand.expr, path, cand.line)
                return self.qual(t, cand.expr, local, path, cand.line)
            if not fn.ret:
                return ""
            if value is None:
                value, ct = (outs[0][0], outs[0][2]) if len(outs) == 1 else ("r", f.ret)
            return self.from_c(t, fn.ret, value, ct, path, cand.line)

        if cap == "nofail" or cap == "opt":
            if sized:
                raise GenError(path, cand.line, f"a sized buffer needs a call that can fail; '{f.name}' is @{cap}")
            if cap == "opt" and not fn.ret.endswith("?"):
                raise GenError(path, cand.line, f"'{f.name}' is @opt: '{fn.name}' must return 'T?'")
            note["result"] = result()
            absent = [f"if r == {'&null' if is_ptr(f.ret) else '0'} {{ return null }}"] if cap == "opt" else []
            return hoist + decl + [callst] + absent + [ret(note["result"])], []

        # what a failed call does
        fail_t, ok_t, code, needs_r = self.capture(t, f, path, cand.line)
        applies = self.outcomes(fn, t, line, path)
        any_ = next((o for o, _ in applies if o.codes == ["any"]), None)
        named = [(o, c) for o, c in applies if o.codes != ["any"]]
        eintr = f.attrs.get("eintr", "")
        trap = any(base_type(p.type) in ("RawHandle", "Handle") for p in fn.params) and not fn.notrap and not any_
        if not fn.panic and not any_:
            raise GenError(path, cand.line, f"'{fn.name}' has no panic set and '{f.name}' can fail on {t}: it must end in 'on any'")
        if any_ and any_.result == "raise" and not fn.panic:
            raise GenError(path, any_.line, f"'on any => raise' in '{fn.name}', which has no panic set")
        for o, _ in applies:
            if o.codes == ["would_block"] and not fn.ret.endswith("?"):
                raise GenError(path, o.line, f"'on would_block' is for a function returning 'T?'; '{fn.name}' returns '{fn.ret or 'nothing'}'")
            if o.result not in ("crash", "raise") and not o.result.startswith("check "):
                self.null_rule(fn, o.result, path, o.line)
                if not fn.ret:
                    raise GenError(path, o.line, f"'{fn.name}' returns nothing: an outcome cannot give it a value")
        group = snake(re.sub(r"Error$", "", fn.panic))
        cargs = "r" if needs_r else ""
        intr = eintr in ("retry", "done")
        cold = []
        if fn.panic and not named and (any_ is None or any_.result == "raise"):
            fail = [f"cold::{group}_{cap}{'_trap' if trap else ''}{'_intr' if intr else ''}({cargs})"]
            flows = True
            note["outcomes"] = ([f"interrupted: {eintr}"] if eintr else []) + (["trap: trap_misuse"] if trap else []) \
                + [f"default: raise ({fail[0]})"]
        else:
            body, uses_code, log = [], False, [f"interrupted: {eintr}"] if eintr else []
            for o, codes in named:
                res = self.qual(t, o.result.removeprefix("check "), local, path, o.line)
                # 'check' runs the call and goes on where it returns
                then = res if o.result.startswith("check ") else f"return {res}"
                if o.codes == ["would_block"]:
                    body.append(f"if cold::would_block(code) {{ {then} }}")
                else:
                    test = " || ".join(code_eq(q, ty) for q, ty in codes)
                    body.append(f"if {test} {{ {then} }}")
                uses_code = True
                log.append(f"on {' | '.join(o.codes)} => {o.result}")
            if trap:
                body.append("cold::trap_misuse(code)")
                uses_code = True
                log.append("trap: trap_misuse")
            if any_ and any_.result == "crash":
                body.append(f'crash!(f"{fn.module}::{fn.name}: {f.name} failed ({{code}})")')
                uses_code = True
                log.append("on any => crash")
            elif any_ and any_.result != "raise":
                body.append(f"return {self.qual(t, any_.result, local, path, any_.line)}")
                log.append(f"on any => {any_.result}")
            else:
                body.append(f"cold::fail_{group}(code)")
                if fn.ret:      # the fail helper always raises; a value-returning function still needs an end
                    body.append(f'crash!("{fn.module}::{fn.name}: fail_{group} returned")')
                uses_code = True
                log.append(f"default: raise (cold::fail_{group})")
            note["outcomes"] = log
            if len(body) == 1 and body[0].startswith("return ") and not intr:
                fail, flows = body, False
            else:
                text = " ".join(body)
                want = [("r", self.qtype(t, f.ret))] if (uses_code and needs_r) or re.search(r"(?<![\w.])r(?!\w)", text.replace(code, "")) else []
                for n, ty, _, _ in outs:
                    if re.search(rf"(?<![\w.]){n}(?!\w)", text):
                        want.append((n, ty))
                for p in fn.params:
                    if re.search(rf"(?<![\w.]){p.name}(?!\w)", text):
                        if p.mode in ("@inout", "@move"):
                            raise GenError(path, cand.line, f"an outcome reads the {p.mode} parameter '{p.name}': write this backend by hand")
                        want.append((p.name, p.type))
                cname = f"{fn.name}_cold_{BK}{ARCH.format(arch) if arch else ''}{'_' + f.name if probe else ''}"
                sig = f"priv fn {cname}({', '.join(f'{n}: {ty}' for n, ty in want)})" \
                    + (f" panic({fn.panic}!)" if fn.panic else "") + (f" -> {fn.ret}" if fn.ret else "")
                cold = ["@cold_path", "@no_inline", sig + " {"] + ind(([f"const code = {code}"] if uses_code else []) + body) + ["}"]
                own = f"{cname}({', '.join(n for n, _ in want)})"
                own_st = [f"return {own}"] if fn.ret else [own, "return"]
                fail = [f"if !cold::interrupted_{cap}({cargs}) {{"] + ind(own_st) + ["}"] if intr else own_st
                flows = intr
        if eintr == "done" and fn.ret:
            raise GenError(path, cand.line, f"'{f.name}' is @eintr(done): an interrupted call is complete, so '{fn.name}' must return nothing")

        # the hot path
        if sized:
            b, n, proto = sized["name"], sized["n"], f.attrs["sized"]

            def retn(length):
                conv = [result(f"{b}_{x}[0..{length}]", sized["ct"]) for x in "sh"]
                return [f"if {b}_cap == {n} {{ return {conv[0]} }}", f"return {conv[1]}"]

            def grow(new):
                return [f"{b}_cap = {new}", f"{b}_h = [{sized['elem']}]::with_size({b}_cap)", f"{b}_p = unsafe &{b}_h[0]"]
            if proto in ("needed", "full"):
                fit = [f"if {rlen} < {b}_cap {{"] + ind(retn(rlen)) + ["}"] \
                    + grow(f"{rlen} + 1" if proto == "needed" else f"{b}_cap * 2")
                loop = [callst, f"if {ok_t} {{"] + ind(fit) + ["} else {"] + ind(fail) + ["}"]
            elif proto == "efi":
                plain = [o for o in outs]
                if len(plain) != 1:
                    raise GenError(path, cand.line, "@sized(efi) needs exactly one other 'out': the size")
                size = cast(plain[0][0], plain[0][2], "usize")
                decl = [f"var {plain[0][0]}: {plain[0][1]} = " + cast(f"{b}_cap", "usize", plain[0][2], plain[0][1])]
                small = self.need_const(t, "EFI_BUFFER_TOO_SMALL", path, cand.line)[0]
                loop = [callst, f"if {ok_t} {{"] + ind(retn(size)) + [f"}} else if r == {small} {{"] \
                    + ind(grow(size)) + ["} else {"] + ind(fail) + ["}"]
            else:
                m = re.fullmatch(r"code\((\w+)\)", proto)
                if not m:
                    raise GenError(f.path, f.line, f"unknown @sized protocol '{proto}'")
                loop = [callst, f"if {ok_t} {{"] + ind(retn(f"{b}_cap")) \
                    + [f"}} else if {code} == {self.need_const(t, m.group(1), path, cand.line)[0]} {{"] \
                    + ind(grow(f"{b}_cap * 2")) + ["} else {"] + ind(fail) + ["}"]
            note["result"] = retn("n")[1][7:]
            return hoist + [f"var {b}_s: [{sized['elem']}; {n}]", f"var {b}_h: [{sized['elem']}]",
                            f"var {b}_p: unsafe *{sized['elem']} = unsafe &{b}_s[0]", f"var {b}_cap: usize = {n}",
                            "loop {"] + ind(decl + loop) + ["}"], cold
        res = result()
        note["result"] = res
        if not probe:
            if eintr == "retry":
                tail, cold = self.retry(t, fn, f, arch, args, decl, ok_t, res, fail, outs, cold, path, cand.line)
                return hoist + decl + [callst, f"@likely if {ok_t} {{ {ret(res)} }}"] + tail, cold
            return hoist + decl + [callst, f"@likely if {ok_t} {{ {ret(res)} }}"] + fail + ([ret(res)] if flows else []), cold
        if (f.family, cap) != ("linux", "neg") or "enosys" not in f.attrs.get("probe", ""):
            raise GenError(path, cand.line, f"'{f.name}' is newer than the floor of {t} and has no Linux @probe(enosys): "
                           "this backend must be 'hand'")
        flag = f"probe_{f.name}"
        if flag not in self.flags:
            self.flags.append(flag)
        absent = "cold::probe_enosys(r)"
        if "eperm" in f.attrs["probe"]:     # a blocked call answers EPERM; null arguments tell it from a real denial
            nulls = ", ".join("&null" if is_ptr(p) else "0" for p in f.params)
            absent += f" || (cold::probe_eperm(r) && cold::probe_blocked(unsafe {f.qual()}({nulls})))"
        # R3 as for a plain call: the hot part is the call, its test and a tail call. The cold part learns
        # whether the kernel has the call; where it has not, it calls this function again, whose hot part
        # then skips to the next candidate.
        tail, cold = self.retry(t, fn, f, arch, args, decl, ok_t, res, fail, outs, cold, path, cand.line,
                                probe=(flag, absent), again=eintr == "retry", flows=flows)
        return [f"if {flag} != 2 {{"] + ind(hoist + decl + [callst, f"@likely if {ok_t} {{ {ret(res)} }}"] + tail) + ["}"], cold

    def retry(self, t, fn, f, arch, args, decl, ok_t, res, fail, outs, cold, path, line, probe=None, again=True, flows=True):
        """(hot lines, cold lines) of a call whose EINTR class is `retry`. The hot part is the call, its
        success test and a tail call: a loop there keeps the arguments in callee-saved registers on the
        success path too (R3). The cold `<fn>_retry_<backend>` takes the call's arguments and its failed
        result, re-issues the call while it is interrupted and fails as the hot part would have otherwise.
        It takes the arguments as made, not the function's parameters: a syscall leaves its argument
        registers as they were, so passing them on costs moves and no saves.

        `probe` is (flag, absent test) for a call newer than the floor: the cold part first learns whether
        the kernel has it and, where not, runs the next candidates (FALLBACK, filled in by `plan`) with
        every parameter; it cannot call `fn` again, which may be @always_inline. Without `again` (a call
        that is not retried) the cold part only learns and fails."""
        ret = (lambda v: f"return {v}") if fn.ret else (lambda v: "return")
        word = lambda n: rf"(?<![\w.]){n}(?!\w)"
        mine = {n for n, _, _, _ in outs}
        taken, again_args = [], []      # (name, type, value) the retry takes; the arguments of its call
        for i, a in enumerate(args if again else []):
            if LITERAL_RE.fullmatch(a) or a == "&null" or a.removeprefix("unsafe &") in mine:
                again_args.append(a)    # a constant, or an out the retry declares itself
            else:
                taken.append((f"c{i}", self.qtype(t, f.params[i]), a))
                again_args.append(f"c{i}")
        text = " ".join(fail + ([res] if again else []))
        learn_r = probe is not None and re.search(word("r"), probe[1])
        # what the failure and the result read besides the call: the first result, its outs, parameters
        first_r = [("r0", self.qtype(t, f.ret), "r")] if f.ret != "void" and (re.search(word("r"), " ".join(fail)) or learn_r) else []
        first_o = [(n + "0", ty, n) for n, ty, _, _ in outs if re.search(word(n), " ".join(fail))]
        params = [p for p in fn.params if probe is not None or re.search(word(p.name), text)]
        for p in params:
            if p.mode == "@move":
                raise GenError(path, line, f"the call of '{fn.name}' is retried and reads the @move parameter '{p.name}': write this backend by hand")
        own = {n for n, _, _ in taken + first_r + first_o}
        if any(p.name in own for p in fn.params):
            raise GenError(path, line, f"a parameter of '{fn.name}' has a name the retry gives its own values ({', '.join(sorted(own))}): rename it")
        first = fail
        for n, _, was in first_r + first_o:
            first = [re.sub(word(was), n, ln) for ln in first]
        name = f"{fn.name}_{'retry' if again else 'probe'}_{BK}{ARCH.format(arch) if arch else ''}{'_' + f.name if probe else ''}"
        sig = f"priv fn {name}(" + ", ".join([f"{n}: {ty}" for n, ty, _ in taken + first_r + first_o]
                                            + [f"{p.mode + ' ' if p.mode else ''}{p.name}: {p.type}" for p in params]) + ")" \
            + (f" panic({fn.panic}!)" if fn.panic else "") + (f" -> {fn.ret}" if fn.ret else "")
        call = f"{'' if f.family == 'standin' else 'unsafe '}{f.qual()}({', '.join(again_args)})"
        callst = call if f.ret == "void" else f"const {ptr(f.ret)}r = {call}"
        # the first failure is read before anything else runs: errno is still the call's
        if again:
            body = first + ["loop {"] + ind(decl + [callst, f"if {ok_t} {{ {ret(res)} }}"] + fail) + ["}"]
        elif flows:     # not retried, so the fail helper raises and does not come back
            body = first + ([f'crash!("{fn.module}::{fn.name}: {f.name} failed and was not raised")'] if fn.ret else [])
        else:
            body = first
        if probe is not None:
            flag, absent = probe
            absent = re.sub(word("r"), "r0", absent)
            body = [f"if {flag} == 0 {{"] + ind([f"if {absent} {{", f"    {flag} = 2", "} else {", f"    {flag} = 1", "}"]) + ["}"] \
                + [f"if {flag} == 2 {{"] + ind([FALLBACK]) + ["}"] + body
        tail = f"{name}(" + ", ".join([v for _, _, v in taken + first_r + first_o]
                                     + [("&" if p.mode == "@inout" else "") + p.name for p in params]) + ")"
        return [f"return {tail}"] if fn.ret else [tail, "return"], \
            cold + ([""] if cold else []) + ["@cold_path", "@no_inline", sig + " {"] + ind(body) + ["}"]

    def maxlen(self, t, f, path, line):
        """The length limit @maxlen gives `f` on `t`, as text, or ''."""
        for part in split_top(f.attrs.get("maxlen", ""), ","):
            if not part:
                continue
            target, _, n = part.rpartition(":")
            if not target or target.strip() == t:
                n = n.strip()
                return n if n.isdigit() else f"{self.need_const(t, n, path, line)[0]} as usize"
        return ""

    @staticmethod
    def null_rule(fn, expr, path, line):
        if expr.strip() == "null" and not fn.ret.endswith("?"):
            raise GenError(path, line, f"'=> null' is for a function returning 'T?'; '{fn.name}' returns '{fn.ret or 'nothing'}'")

    @staticmethod
    def forward(fn):
        return ", ".join(("&" if p.mode == "@inout" else "") + p.name for p in fn.params)

    # --- one function ---------------------------------------------------------------------------------------

    def plan(self, src, fn, t, arch, line):
        """(hot lines, cold lines) of `fn` on target `t` (and `arch`, where its floor differs)."""
        cands = []
        for pos, c in enumerate(line.candidates):
            f, static, cost = None, True, c.cost if c.cost is not None else 30
            if c.kind == "call":
                f = self.resolve_fn(t, c, fn, src.path)
                if f is None:
                    continue
                if f.capture is None:
                    raise GenError(src.path, c.line, f"'{f.name}' ({f.family}::{f.area}) has no capture in api.attrs")
                if f.attrs.get("eintr") == "hand":
                    raise GenError(src.path, c.line, f"'{f.name}' is @eintr(hand): this backend must be 'hand'")
                cost = c.cost if c.cost is not None else self.cost(f)
                floor = self.floor(t, arch)
                static = "since" not in f.attrs or (floor is not None and version_key(f.attrs["since"]) <= floor)
            cands.append((cost + 10 * pos, pos, c, f, static))
        if not cands:
            raise GenError(src.path, line.line, f"no candidate of this line exists on {t}: "
                           + ", ".join(c.name for c in line.candidates) + " is in none of its os families")
        statics = [c for c in cands if c[4]]
        if not statics:
            raise GenError(src.path, line.line, f"every candidate is newer than the floor of {t}: one must be callable without a probe")
        chosen = min(statics, key=lambda c: c[:2])
        probes = sorted((c for c in cands if not c[4] and c[0] < chosen[0]), key=lambda c: c[:2])
        hots, colds, notes = [], [], []
        for cost, _, c, f, _ in probes + [chosen]:
            note = {"cost": cost, "probe": c is not chosen[2]}
            h, k = self.candidate(src, fn, t, arch, line, c, f, c is not chosen[2], note)
            hots.append(h)
            colds.append(k)
            notes.append(note)
        hot, cold = [ln for h in hots for ln in h], []
        for i, k in enumerate(colds):
            # a probe's cold part runs what follows it in the hot part when the kernel lacks the call
            rest = [ln for h in hots[i + 1:] for ln in h]
            if not fn.ret:
                rest = rest + ([] if rest and rest[-1].strip().startswith("return") else ["return"])
            for ln in k:
                if ln.strip() == FALLBACK:
                    pad = ln[:len(ln) - len(ln.lstrip())]
                    cold += [pad + r if r else r for r in rest]
                else:
                    cold.append(ln)
        self.info.setdefault((fn.module, fn.name), {})[t + ("/" + arch if arch else "")] = {"line": line.line, "cands": notes}
        return hot, cold

    def emit_function(self, src, fn):
        """The generated text of one function: [(line, source line)]."""
        if fn.firsts and (fn.cpu or fn.once):
            raise GenError(src.path, fn.firsts[0][0], "an 'if' line belongs to a function with neither 'cpu' lines nor 'once'")
        if fn.cpu:
            return self.emit_cpu(src, fn)
        if fn.below:
            raise GenError(src.path, fn.below[0], "'below' belongs to a function with 'cpu' lines")
        if fn.panic and fn.panic not in self.macros:
            raise GenError(src.path, fn.sig_start, f"panic set '{fn.panic}!' is not one of the named sets: no 'macro {fn.panic}!' in the sys tree")
        if not fn.lines:
            raise GenError(src.path, fn.sig_start, f"'{fn.name}' has no backend line")
        self.seen_codes, self.seen_firsts = set(), set()
        targets = self.tiers.targets(fn.module)
        bodies = {}
        absent, reasons = {}, {}       # target -> its `unavailable` line, and the reason it gives
        for t in list(targets):
            line = self.pick(fn.lines, t, src.path)
            if line is not None and any(c.kind == "unavailable" for c in line.candidates):
                if len(line.candidates) != 1:
                    raise GenError(src.path, line.line, "'unavailable' stands alone on its line")
                absent[t], reasons[t] = line.line, line.candidates[0].expr
                self.info.setdefault((fn.module, fn.name), {})[t] = {"line": line.line, "cands": [
                    {"call": "unavailable", "kind": "unavailable", "cost": 0, "probe": False}]}
                targets.remove(t)
        if not targets:
            raise GenError(src.path, fn.sig_start, f"'{fn.name}' is unavailable on every target")
        if absent and (fn.once or fn.pair):
            raise GenError(src.path, fn.sig_start, "'unavailable' does not combine with 'once' or 'pair'")
        for t in targets:
            line = self.pick(fn.lines, t, src.path)
            if line is None:
                raise GenError(src.path, fn.sig_start, f"'{fn.name}' has no backend for {t}: every function of a module "
                               "exists on every target the module exists on")
            hot, cold = self.plan(src, fn, t, "", line)
            variants = []
            for arch in sorted(a for a in self.floors.get(t, {}) if a):
                v = self.plan(src, fn, t, arch, line)
                tag = ARCH.format(arch)
                if [ln.replace(tag, "") for ln in v[0]] != list(hot):
                    variants.append((ARCH_GUARDS[arch], [ln.replace(tag, "_" + arch) for ln in v[0]]))
                    cold = cold + ([""] if cold and v[1] else []) + [ln.replace(tag, "_" + arch) for ln in v[1]]
                else:
                    del self.info[(fn.module, fn.name)][f"{t}/{arch}"]
            bodies[t] = (tuple(self.firsts(fn, t, line, src.path) + list(chain(variants, hot))), tuple(cold), line.line)
        for ln, _, _, _ in fn.firsts:
            if ln not in self.seen_firsts:
                raise GenError(src.path, ln, "this 'if' line reaches no target the function exists on")
        for o in fn.outcomes:
            for n in o.codes:
                if n not in ("any", "would_block") and (o.line, n) not in self.seen_codes:
                    raise GenError(src.path, o.line, f"'{n}' is defined on none of this line's targets")
        for ln in fn.lines:
            if ln.line not in absent.values() and not any(bodies[t][2] == ln.line for t in targets):
                raise GenError(src.path, ln.line, "this line is used by no target: a more specific line covers each one")
        groups = []     # ([targets], hot, cold, source line), a target with the guard `else` alone
        for t in targets:
            g = next((g for g in groups if g[1:3] == bodies[t][:2] and self.tiers.backends[t][1] != "else"
                      and self.tiers.backends[g[0][0]][1] != "else"), None)
            if g:
                g[0].append(t)
            else:
                groups.append(([t], *bodies[t]))
        tail = next((g for g in groups if self.tiers.backends[g[0][0]][1] == "else"), None)
        if tail and not tail[2]:
            groups = [g for g in groups if g is tail or g[1] != tail[1] or g[2]]
        name = lambda g, lines: [ln.replace(BK, g[0][0]) for ln in lines]
        out = []
        sig = fn.signature()
        if fn.once:
            if fn.params or fn.panic or not (int_of(fn.ret) or fn.ret == "bool"):
                raise GenError(src.path, fn.sig_start, f"'once' is for a function with no parameter and no panic set "
                               f"that returns an integer or a bool; '{fn.name}' is not")
            # the value is a global of this module, filled before `main` (and before a C++ `main`'s
            # globals): only a program that imports the module pays for it (R9). 300 is in the
            # libraries' range (102..399), so it is set before every other library global.
            out += [(f"{sig} {{", fn.sig_start), (f"    return {fn.name}_once", fn.sig_start), ("}", fn.sig_start), ("", 0)]
            if self.init_priority:
                out.append(("@init_priority(300)", fn.sig_start))
            out += [(f"static {fn.name}_once: {fn.ret} = {fn.name}_init()", fn.sig_start), ("", 0)]
            sig = f"priv fn {fn.name}_init() -> {fn.ret}"
        elif re.search(r"\binline\b", fn.head) and "@always_inline" not in fn.head:
            # R3: an `inline` function's body is the hot part (7.2), inlined at every call or a compile error;
            # the optimizer's cost model declines it where a path conversion makes the body big
            out.append(("@always_inline", fn.sig_start))
        out.append((f"{sig} {{", fn.sig_start))
        every = len(groups) == 1 and len(targets) == len(self.tiers.backends)
        if every:
            out += [(ln, groups[0][3]) for ln in ind(name(groups[0], groups[0][1]))]
        else:
            last, last_line = [f'compile_error!("{fn.module}::{fn.name} has no backend for this target")'], fn.sig_start
            branches = []
            for g in groups:
                if self.tiers.backends[g[0][0]][1] == "else":
                    last = name(g, g[1])
                    last_line = g[3]
                else:
                    branches.append((self.tiers.guard(g[0]), name(g, g[1]), g[3]))
            n = 0
            for i, (guard, lines, src_line) in enumerate(branches):
                out.append((f"    {'} else if' if i else 'eval if'} {guard} {{", src_line))
                out += [(ln, src_line) for ln in ind(lines, 2)]
                n = src_line
            out.append(("    } else {", n))
            out += [(ln, last_line) for ln in ind(last, 2)]
            out.append(("    }", n))
        out.append(("}", fn.sig_start))
        for g in groups:
            if g[2]:
                lines = name(g, g[2])
                if not every and self.tiers.backends[g[0][0]][1] != "else":
                    lines = [f"eval if {self.tiers.guard(g[0])} {{"] + ind(lines) + ["}"]
                out += [("", 0)] + [(ln, g[3]) for ln in lines]
        if absent:
            # the function where the target has it; elsewhere an @unavailable signature that says why,
            # one branch per reason, so each target's error names its own
            out = [(f"eval if !({self.tiers.guard(list(absent))}) {{", fn.sig_start)] \
                + [(("    " + ln) if ln else ln, n) for ln, n in out]
            for why in dict.fromkeys(reasons.values()):
                ts = [t for t in absent if reasons[t] == why]
                out += [(f"}} else if {self.tiers.guard(ts)} {{", absent[ts[0]]), (f'    @unavailable("{why}")', absent[ts[0]]),
                        (f"    {fn.signature()}", absent[ts[0]])]
            out.append(("}", fn.sig_start))
        if fn.pair:
            out += [("", 0)] + [(ln, fn.sig_start) for ln in self.emit_pair(src, fn)]
        return out

    def emit_pair(self, src, fn):
        name, oom = fn.pair
        if not fn.panic:
            raise GenError(src.path, fn.sig_start, f"'pair' needs a panic set: '{fn.name}' cannot raise")
        docs, i = [], fn.doc_start - 2
        while i >= 0 and src.text[i].strip().startswith("///"):
            docs.insert(0, src.text[i].strip())
            i -= 1
        tail = re.sub(r"\s*panic\([^)]*\)", "", fn.tail).strip()
        ps = ", ".join(f"{p.mode + ' ' if p.mode else ''}{p.name}: {p.type}" for p in fn.params)
        head = re.sub(rf"\b{fn.name}$", name, fn.head)
        call = f"{'return ' if fn.ret else ''}{fn.name}({self.forward(fn)})"
        if oom:
            if any(p.mode == "@move" for p in fn.params):
                raise GenError(src.path, fn.sig_start, "'pair ... oom' retries the call: it cannot take a @move parameter")
            body = ["loop {"] + ind(["try {"] + ind([call] + ([] if fn.ret else ["return"])) + ["} catch {", "    cold::oom()", "}"]) + ["}"]
        else:
            body = ["try {"] + ind([call]) + ["} catch {", f'    crash!("{fn.module}::{name}: {fn.name} failed")', "}"]
        return docs + [f"{head}({ps}){' ' + tail if tail else ''} {{"] + ind(body) + ["}"]

    def variant_ref(self, src, name):
        """(how `src` names the variant `name`, whether it is built at its own level whatever the build's, its module or
        None when it is in `src`)."""
        if name in src.decls:
            own = re.search(r"@target\([^)]*\)\s*(?:@\w+(?:\([^)]*\))?\s*)*(?:(?:pub|prot|priv)\s+)?(?:inline\s+)?fn\s+"
                            + re.escape(name) + r"\s*\(", "\n".join(src.text))
            return name, bool(own), None
        hit = self.level_names.get(name)
        if not hit:
            raise GenError(src.path, 0, f"the variant '{name}' is declared neither in {Path(src.path).name} nor in a per-level file")
        module, own = hit[0], hit[1]
        return f"{module.split('::')[-1]}::{name}", own, module

    def emit_cpu(self, src, fn):
        """A function with `cpu` lines: an `eval if` chain over the build's level that calls the cheapest variant at or
        below it, which can inline (the static set, 11.4). Where a variant built at its own level is cheaper than that
        and above the build's level (the run-time set), and the build dispatches (sys::cpu's DISPATCH), the call goes
        through a slot instead: one load and one indirect call. The slot starts as a resolver, so a call before the
        init table is still right; the init table fills it from the detected level."""
        archs = {}
        for line, arch, variants in fn.cpu:
            if arch in archs:
                raise GenError(src.path, line, f"two 'cpu {arch}' lines")
            levels = LEVELS[arch]
            costs = {lv: (cost if cost is not None else 100 if lv == "base" else 10 + 10 * (len(levels) - 1 - levels.index(lv)), nm)
                     for lv, cost, nm in variants}
            if levels[0] not in costs:
                raise GenError(src.path, line, f"no variant at {arch}'s lowest level '{levels[0]}': the function would not exist there")
            archs[arch] = (line, levels, costs)
        if "else" not in archs:
            raise GenError(src.path, fn.sig_start, f"'{fn.name}' has no 'cpu else' line")
        fwd = self.forward(fn)
        body = []
        if fn.below:
            first = next((p.name for p in fn.params if self.slice_param(fn, p.name)), None)
            if first is None:
                raise GenError(src.path, fn.below[0], "'below' needs a slice parameter to measure")
            body.append(f"if {first}.size() < {fn.below[1]} {{ return {fn.below[2]}({fwd}) }}")
        branches, last, slots = [], [], []
        for arch, (line, levels, costs) in archs.items():
            refs = {}
            for lv, (_, nm) in costs.items():
                try:
                    refs[lv] = self.variant_ref(src, nm)
                except GenError as e:
                    raise GenError(src.path, line, e.msg) from None
                if refs[lv][2]:
                    self.level_imports.add((arch, refs[lv][2]))
            steps, picks = [], {}
            for b in reversed(range(len(levels))):
                best = min((lv for lv in levels[:b + 1] if lv in costs), key=lambda lv: costs[lv][0])
                # a variant built at its own level is a call that needs its features: the build's level has them where the
                # branch is taken, and the compiler checks every branch of the chain
                direct = [f"return {'unsafe ' if refs[best][1] else ''}{refs[best][0]}({fwd})"]
                above = sorted((lv for lv in levels[b + 1:] if lv in costs and refs[lv][1] and costs[lv][0] < costs[best][0]),
                               key=lambda lv: costs[lv][0]) if arch in RUNTIME_ARCHS else []
                picks[b] = (above, best)
                if above:
                    direct = chain([(DISPATCH, [f"const f = __builtin_atomic_load(const &{fn.name}_slot, MemoryOrder::Relaxed)",
                                                f"return unsafe f({fwd})"])], direct)
                steps.append((f"{BASELINE_LEVEL} >= {b}" if b else "", direct))
            steps = [s for n, s in enumerate(steps) if n + 1 == len(steps) or s[1] != steps[n + 1][1]]
            lines = chain([s for s in steps if s[0]], steps[-1][1])
            if arch == "else":
                last = lines
            else:
                branches.append((cpu_guard(arch), lines))
            if any(above for above, _ in picks.values()):
                slots.append(self.emit_slot(fn, arch, levels, refs, picks))
        body += chain(branches, last)
        out = [(f"{fn.signature()} {{", fn.sig_start)] + [(ln, fn.sig_start) for ln in ind(body)] + [("}", fn.sig_start)]
        for s in slots:
            out += [("", 0)] + [(ln, fn.sig_start) for ln in s]
        return out

    def emit_slot(self, fn, arch, levels, refs, picks):
        """The dispatch slot of `fn` on `arch`, in a build that dispatches: `picks` gives, per build level, the run-time
        set cheapest first and the static set's best. A file-scope condition cannot read BASELINE_LEVEL (it folds
        late), so at a build level with no run-time set the slot exists too, filled with the best, and no call uses it."""
        if any(p.mode == "@inout" or p.mode == "@move" for p in fn.params):
            raise GenError(fn.path, fn.sig_start, f"'{fn.name}' is dispatched by CPU level: a slot takes plain and const parameters only")
        ty = f"unsafe fn({', '.join(p.type for p in fn.params)}){' -> ' + fn.ret if fn.ret else ''}"
        ps = ", ".join(f"{p.mode + ' ' if p.mode else ''}{p.name}: {p.type}" for p in fn.params)
        ret = f" -> {fn.ret}" if fn.ret else ""
        fwd = self.forward(fn)
        steps = []
        for b in sorted(picks, reverse=True):
            above, best = picks[b]
            steps.append((f"{BASELINE_LEVEL} >= {b}" if b else "",
                          [f"if lv >= {levels.index(lv)} {{ return unsafe {refs[lv][0]} }}" for lv in above]
                          + [f"return unsafe {refs[best][0]}"]))
        steps = [s for n, s in enumerate(steps) if n + 1 == len(steps) or s[1] != steps[n + 1][1]]
        pick = ["const lv = cpu::level() as u8"] + chain([s for s in steps if s[0]], steps[-1][1])
        prio = [f"@init_priority({SLOT_PRIORITY})"] if self.init_priority else []
        inner = ([f"// the variant for the running CPU's level: the cheapest of the run-time set it has, else the build's best",
                  f"priv fn {fn.name}_pick() -> {ty} {{"] + ind(pick) + ["}", "",
                  "// the slot's first value: a call before the init table picks, stores and goes on; the slot is",
                  "// read and written atomically (relaxed: a plain load and store), so threads racing here are defined",
                  f"priv fn {fn.name}_resolve({ps}){ret} {{", f"    const f = {fn.name}_pick()",
                  f"    __builtin_atomic_store(&{fn.name}_slot, f, MemoryOrder::Relaxed)",
                  f"    {'return ' if fn.ret else ''}unsafe f({fwd})", "}", "",
                  f"priv static {fn.name}_slot: {ty} = {fn.name}_resolve", ""]
                 + prio + [f"priv static {fn.name}_ready: bool = {fn.name}_fill()", "",
                           f"priv fn {fn.name}_fill() -> bool {{",
                           f"    __builtin_atomic_store(&{fn.name}_slot, {fn.name}_pick(), MemoryOrder::Relaxed)", "    return true", "}"])
        return [f"eval if {cpu_guard(arch)} && {DISPATCH} {{"] + ind(inner) + ["}"]

    # --- type-level directives ------------------------------------------------------------------------------

    def by_target(self, ds, module, path):
        """[(guard, [targets], directive)] for the targets of `module` that `ds` name, grouped by directive."""
        groups = []
        for t in self.tiers.targets(module):
            d = self.pick(ds, t, path)
            if d is None:
                continue
            g = next((g for g in groups if g[2] is d), None)
            if g and self.tiers.backends[t][1] != "else":
                g[1].append(t)
            else:
                groups.append((None, [t], d))
        return [("else" if self.tiers.backends[ts[0]][1] == "else" else self.tiers.guard(ts), ts, d) for _, ts, d in groups]

    def typed_chain(self, src, ds, body):
        """An `eval if` chain with body(t, directive) in each branch."""
        branches, last = [], None
        for guard, ts, d in self.by_target(ds, src.module, src.path):
            if guard == "else":
                last = body(ts[0], d)
                continue
            # one directive can name targets whose bodies differ in the families they qualify a constant with
            parts = []
            for t in ts:
                lines = body(t, d)
                part = next((p for p in parts if p[0] == lines), None)
                if part:
                    part[1].append(t)
                else:
                    parts.append((lines, [t]))
            branches += [(self.tiers.guard(tt), lines) for lines, tt in parts]
        return chain(branches, last)

    def emit_types(self, src):
        out = []

        def add(line, lines):
            out.extend([("", 0)] + [(ln, line) for ln in lines])
        mine = {}
        for d in src.types:
            if d.kind != "raw":
                mine.setdefault((d.kind, d.owner, d.name), []).append(d)
        for (kind, owner, name), ds in mine.items():
            path = src.path
            if kind == "translate":
                def body(t, d):
                    def value(right):
                        return f"kind_of(ErrorKind::{right[4:].strip().lstrip('.')})" if right.startswith("kind ") else f"cond_of(Cond::{right})"
                    consts, arms, default, _ = self.match_arms(t, d, path, "i32", src.consts)
                    if default is None:
                        raise GenError(path, d.line, "a translate line needs a '_ =>' arm")
                    cases = [ln for labels, right in arms for ln in match_arm(labels, value(right))]
                    return consts + ["prot fn translate(code: i32) -> Translated = match code {"] + ind(cases + [f"default => {value(default)}"]) + ["}"]
                add(ds[0].line, self.typed_chain(src, ds, body))
            elif kind == "enum":
                def body(t, d):
                    param = re.match(r"\w+", d.subject).group(0)
                    consts, arms, default, ty = self.match_arms(t, d, path, None)
                    if default is None or ty is None:
                        raise GenError(path, d.line, "an enum line needs a constant arm and a '_ =>' arm")
                    cases = [ln for labels, right in arms for ln in match_arm(labels, right)]
                    subject = self.qual(t, d.subject, {param}, path, d.line)
                    return consts + [f"priv inline fn {snake(owner)}_from({param}: {ty}) -> {owner} = match {subject} {{"] \
                        + ind(cases + [f"default => {default}"]) + ["}"]
                add(ds[0].line, self.typed_chain(src, ds, body))
            elif kind == "flags":
                members = self.members.get(owner, [])

                def body(t, d):
                    lines, default, ty = [], None, None
                    for left, right in d.arms:
                        if left == "_":
                            default = self.qual(t, right, set(), path, d.line)
                            continue
                        cond = rewrite(left, lambda n, b, a: f"self.{n}" if n in members else None)
                        cond = re.sub(r"(?<![&|])([&|])(?![&|])", r"\1\1", cond)
                        ty = ty or next((self.const(t, n)[1] for n in re.findall(r"[A-Za-z_]\w*", right) if self.const(t, n)), None)
                        value = self.qual(t, right, set(), path, d.line)
                        lines.append(f"if {cond} {{ return {value} }}" if any(a == "_" for a, _ in d.arms) else f"if {cond} {{ f |= {value} }}")
                    if ty is None:
                        raise GenError(path, d.line, "a flags line needs an arm that names a constant")
                    if default is not None:     # one value, the first arm that holds
                        return [f"pub inline fn to_{name or 'flags'}(const self) -> {ty} {{"] + ind(lines + [f"return {default}"]) + ["}"]
                    return [f"pub inline fn to_{name or 'flags'}(const self) -> {ty} {{"] + ind([f"var f: {ty} = 0"] + lines + ["return f"]) + ["}"]
                add(ds[0].line, [f"extend {owner} {{"] + ind(self.typed_chain(src, ds, body)) + ["}"])
            else:
                members = self.members.get(owner, [])

                def body(t, d):
                    found = self.os_type(t, name)
                    if found is None:
                        raise GenError(path, d.line, f"'{name}' is not a type of the os families of {t}")
                    if kind == "from":
                        def field(n, before, after):
                            if after.lstrip().startswith("(") or re.search(r"\bas\s+$", before) or n in WORDS or self.const(t, n):
                                return None
                            return f"c.{n}"
                        fields = ", ".join(f"{k}: {self.qual(t, rewrite(v, field), {'c'}, path, d.line)}" for k, v in d.arms)
                        return [f"pub static inline fn from_{name.lower()}(c: {found[1]}) -> {owner} {{", f"    return {owner} {{ {fields} }}", "}"]
                    sets = [f"c.{k} = " + self.qual(t, rewrite(v, lambda n, b, a: f"self.{n}" if n in members else None), set(), path, d.line)
                            for k, v in d.arms]
                    return [f"pub inline fn to_{name.lower()}(const self) -> {found[1]} {{"] + ind([f"var c: {found[1]}"] + sets + ["return c"]) + ["}"]
                add(ds[0].line, [f"extend {owner} {{"] + ind(self.typed_chain(src, ds, body)) + ["}"])
        return out

    # --- one file -------------------------------------------------------------------------------------------

    def emit_source(self, src):
        """A generated file: [(line, source line or 0)]."""
        self.imports, self.flags, self.cur, self.ctypes, self.level_imports = {}, [], src, set(), set()
        rel = Path(src.path).relative_to(self.sys_root).as_posix()
        top = src.module.split("::")[0]
        # a hand-written file is copied as it is, unless TIERS loses its module somewhere: it needs the guard too
        lv = LEVEL_FILE_RE.search(stem_of(src.path))
        if lv:
            return self.emit_level_file(src, lv.group(1))
        if not src.functions and not src.types and not src.lanes and not any(m == top for m, _ in self.tiers.lost):
            return [(ln, i + 1) for i, ln in enumerate(src.text)]
        fn_at = {f.sig_start - 1: f for f in src.functions}
        body, i = [], 0
        while i < len(src.text):
            if i in src.lanes:
                end, dline, insts = src.lanes[i]
                for k, inst in enumerate(insts):
                    body += [("", 0)] if k else []
                    body += [(expand_lanes(src.path, n + 1, src.text[n], inst), n + 1) for n in range(i, end) if n + 1 != dline]
                i = end
            elif i in fn_at:
                body += self.emit_function(src, fn_at[i])
                i = fn_at[i].sig_end
            elif i in src.drop:
                i += 1
            else:
                body.append((src.text[i], i + 1))
                i += 1
        body += self.emit_types(src)
        head = [(f"// Generated by Scripts/gen.py sys from {rel}. Do not edit: edit that file and regenerate.", 0)]
        every, guarded = set(self.tiers.backends), {}
        for (family, area), ts in sorted(self.imports.items()):
            path = f"module::standin::{area}" if family == "standin" else f"os::{family}::{area}"
            if ts == every:
                guard = ""
            else:
                guard = self.tiers.guard(ts)
            guarded.setdefault(guard, []).append(f"import {path} as {alias(family, area)}")
        # stand-ins last: an os family's headers must be the first C headers the file brings in
        for guard, lines in sorted(guarded.items(), key=lambda g: (any("module::standin" in ln for ln in g[1]), g[0])):
            head += [(ln, 0) for ln in (chain([(guard, lines)]) if guard else lines)]
        for ty in sorted(self.ctypes):     # the C character types a buffer's pointer is cast to
            if not any(re.match(rf"import builtin::ctypes::(\*|{ty})$", ln.strip()) for ln in src.text):
                head.append((f"import builtin::ctypes::{ty}", 0))
        if any("cold::" in ln for ln, _ in body) and not any(re.match(r"import .*\bcold\b", ln) for ln in src.text):
            head.append(("import module::cold", 0))
        if any("cpu::" in ln for ln, _ in body) and src.module != "cpu":
            head.append(("import module::cpu", 0))
        # a per-level file is imported on its architecture only: its target line names that architecture's features
        by_arch = {}
        for arch, module in sorted(self.level_imports):
            by_arch.setdefault(arch, []).append(f"import module::{module}")
        head += [(ln, 0) for ln in chain([(cpu_guard(a), ls) for a, ls in sorted(by_arch.items())])]
        for (module, tier), reason in sorted(self.tiers.lost.items()):
            if module != top:
                continue
            guards = [g for tr, g in self.tiers.backends.values() if tr == tier and g != "else"]
            if len(guards) < sum(tr == tier for tr, _ in self.tiers.backends.values()):     # the target with no guard
                guards.append("!(" + " || ".join(g for _, g in self.tiers.backends.values() if g != "else") + ")")
            head += [(f"eval if {' || '.join(guards)} {{", 0),
                     (f'    compile_error!("{module} does not exist on {tier}: {reason}")', 0), ("}", 0)]
        head += [(f"static {flag}: u8 = 0", 0) for flag in self.flags]
        # Before the file's own imports, os families first. On the musl targets a C struct loses its members when the
        # first C header a file brings in is not the family's own (a header set that reaches libc's per-type guards
        # through another header first), so the order here is load-bearing until the compiler shares header sets right.
        at = next((n for n, (ln, _) in enumerate(body) if not ln.lstrip().startswith("//")), len(body))
        at += at < len(body) and not body[at][0].strip()
        head.append(("", 0))
        return [head[0]] + body[:at] + head[1:] + body[at:]

    def expanded(self, src):
        """[(line, source line)] of `src` with its `lanes` items repeated per lane type and nothing else changed."""
        out, i = [], 0
        while i < len(src.text):
            if i in src.lanes:
                end, dline, insts = src.lanes[i]
                for k, inst in enumerate(insts):
                    out += [("", 0)] if k else []
                    out += [(expand_lanes(src.path, n + 1, src.text[n], inst), n + 1) for n in range(i, end) if n + 1 != dline]
                i = end
            else:
                out.append((src.text[i], i + 1))
                i += 1
        return out

    def emit_level_file(self, src, level, pairs=None, note=""):
        """A file built for one CPU level. A file with a `@set_file_target` line is built at its own level whatever the
        build's: it exists on its architecture where the build is at that level or dispatches to it. One without the
        line exists only where the build's level is at least that one, so a build below it never compiles code for
        instructions its CPU may lack."""
        pairs = self.expanded(src) if pairs is None else pairs
        text = [ln for ln, _ in pairs]
        arch = next(a for a, ls in LEVELS.items() if level in ls)
        n = LEVELS[arch].index(level)
        at = next((i for i, ln in enumerate(text) if ln.strip() and not ln.lstrip().startswith("//")), len(text))
        own = file_target(text)
        # with the line the file is built at its own level on its architecture: a build that neither reaches that level
        # nor dispatches calls none of it (a file-scope condition cannot read BASELINE_LEVEL, which folds late)
        cond = ARCH_GUARDS[arch] + ("" if not n or own else f" && {BASELINE_LEVEL} >= {n}")
        while not own and at and text[at - 1].lstrip().startswith("//"):     # the first declaration's own doc goes inside
            at -= 1
        first = at + 1 if own else at       # the target line stays the file's first item
        rel = Path(src.path).relative_to(self.sys_root).as_posix()
        out = [(f"// Generated by Scripts/gen.py sys from {rel}{note}. Do not edit: edit that file and regenerate.", 0)]
        out += pairs[:first]
        out += [("", 0)] if own else []
        out += [("import module::cpu", 0), ("", 0), (f"eval if {cond} {{", 0)]
        out += [(("    " + ln) if ln.strip() else "", no) for ln, no in pairs[first:]]
        return out + [("}", 0)]

    def emit_stamp(self, src, level):
        """The `<name>_levels.k` kernel `src` for one level: its functions renamed `<function>_<level>`, and a
        `@set_file_target` line for the level where the architecture has one."""
        arch = next(a for a, ls in LEVELS.items() if level in ls)
        pairs = self.expanded(src)
        names = sorted(self.template_decls(src), key=len, reverse=True)
        ren = re.compile(r'"(?:[^"\\]|\\.)*"|//.*|(?<![\w.:])(' + "|".join(map(re.escape, names)) + r")(?!\w)")
        pairs = [(ren.sub(lambda m: m.group(0) if m.group(1) is None else f"{m.group(1)}_{level}", ln), no) for ln, no in pairs]
        if file_target(src.text) is not None:
            raise GenError(src.path, 1, "a '_levels' kernel has no '@set_file_target' line: the generator writes one per level")
        target = LEVEL_TARGET.get(arch, {}).get(level)
        if target:
            at = next((i for i, (ln, _) in enumerate(pairs) if ln.strip() and not ln.lstrip().startswith("//")), len(pairs))
            pairs = pairs[:at] + [(f'@set_file_target("{target}")', 0), ("", 0)] + pairs[at:]
        return self.emit_level_file(src, level, pairs, f" for level {level}")

    def template_decls(self, src):
        """{name: signature} of the functions a `_levels` kernel declares, its `lanes` items expanded."""
        whole = "\n".join(ln for ln, _ in self.expanded(src))
        out = {}
        for m in re.finditer(r"\bfn\s+(\w+)\s*\(", whole):
            end = whole.find("{", m.end())
            out[m.group(1)] = re.sub(r"\s+", " ", whole[m.end() - 1:end if end >= 0 else len(whole)]).strip()
        return out

    def tree(self):
        """Every generated file: {relative path: [(line, source line)]}."""
        out = {}
        self.check_levels()
        for s in self.sources:
            rel = out_rel(s.path, self.sys_root)
            if s.path in self.stamps:
                for lv in self.stamps[s.path]:
                    out[re.sub(r"_levels\.k$", f"_{lv}.k", rel)] = [(self.backend_guards(s.path, ln, n), n) for ln, n in self.emit_stamp(s, lv)]
                continue
            out[rel] = [(self.backend_guards(s.path, ln, n), n) for ln, n in self.emit_source(s)]
        return out

    def backend_guards(self, path, line, n):
        """`line` with each `backend!(name, ...)` of hand-written code replaced by the TIERS guards of those targets,
        so a condition that selects a target is written once, in TIERS."""
        def guard(m):
            names = [x.strip() for x in m.group(1).split(",")]
            for x in names:
                if x not in self.tiers.backends:
                    raise GenError(path, n, f"backend!({x}): '{x}' is not a backend of TIERS")
            if any(self.tiers.backends[x][1] == "else" for x in names):
                return self.tiers.guard(names)
            return "(" + " || ".join(f"({self.tiers.exact(x)})" for x in self.tiers.backends if x in names) + ")"
        return re.sub(r"\bbackend!\(([^)]*)\)", guard, line) if "backend!(" in line else line

    def check_levels(self):
        """The rules at a CPU-level boundary, which the backend does not report on every target."""
        for s in self.sources:
            for fn in s.functions:
                if not fn.cpu:
                    continue
                names = [fn.name] + [nm for _, _, vs in fn.cpu for _, _, nm in vs]
                sigs = [fn.signature()] + [s.decls.get(nm, self.level_names.get(nm, ("", False, ""))[2]) for nm in names[1:]]
                for nm, sig in zip(names, sigs):
                    wide = next((m.group(0) for m in VECTOR_RE.finditer(sig) if int(m.group(1)) * int(m.group(2)) > 128), None)
                    if wide:
                        raise GenError(s.path, fn.sig_start, f"'{nm}' is dispatched by CPU level and has '{wide}' in its signature: "
                                       "a vector wider than 128 bits does not cross a level boundary; pass a pointer and a length")
            # 11.6.6: a file without a target line shares the build's level; a file with one keeps the inline and generic
            # bodies it compiles at their own file's level (the compiler's rule for the line), so only the former is held
            # to calling what it defines. A template is checked once, for its stamps without a line.
            m = LEVEL_FILE_RE.search(stem_of(s.path))
            if s.path in self.stamps:
                bare = [lv for lv in self.stamps[s.path]
                        if lv not in LEVEL_TARGET.get(next(a for a, ls in LEVELS.items() if lv in ls), {})]
                if not bare:
                    continue
                level, own, suffix = bare[0], set(self.template_decls(s)), ""
            elif not m or file_target(s.text) is not None:
                continue
            else:
                level, own, suffix = m.group(1), set(s.decls), "_" + m.group(1)
            for no, raw in enumerate(s.text, 1):
                ln = re.sub(r'"(?:[^"\\]|\\.)*"', '""', raw.split("//")[0])
                ln = re.sub(r"\bfn\s+\w+\s*\(", "fn(", ln)
                bad = None
                for c in re.finditer(r"(\.|::)?\b([a-z_]\w*)\s*(<[^<>()]*>)?\s*\(", ln):
                    sep, name = c.group(1), c.group(2)
                    if name in WORDS or name in CONTROL or ln[c.end(2):c.end(2) + 1] == "!" or ln[:c.start(2)].endswith("@"):
                        continue
                    if sep == "::" and re.search(r"\barch\w*(::\w+)*::$", ln[:c.start(2)]):
                        continue        # an architecture intrinsic
                    if not sep and name.startswith("__builtin_simd_"):
                        continue        # a lane form: the compiler's own, with no body to share
                    if sep or c.group(3) or name not in own or not name.endswith(suffix):
                        bad = name
                        break
                if bad:
                    raise GenError(s.path, no, f"'{bad}' is called from a file built for CPU level '{level}': such a file calls only "
                                   f"functions it defines whose names end in '_{level}', and architecture intrinsics; an inline or "
                                   "generic body shared with other files may be linked as this level's copy for every caller")
