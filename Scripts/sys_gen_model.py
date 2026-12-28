"""The sys generator's inputs: the os families (api.txt, api.attrs), TIERS, FLOORS and the sys source files with
their `//@` directives. Every reader reports a bad input as GenError with file:line."""

import re
from dataclasses import dataclass, field
from pathlib import Path


class GenError(Exception):
    def __init__(self, path, line, msg):
        super().__init__(f"{path}:{line}: {msg}")
        self.path, self.line, self.msg = str(path), line, msg


POSIX = ("linux", "darwin", "freebsd", "netbsd")
BACKENDS = POSIX + ("posix", "windows", "wasip2", "wasi", "uefi", "legacy16", "legacy", "freestanding", "else")
# A backend a line names by its parent's name too, below its own: legacy16 is the legacy BIOS in 16-bit code,
# where the BIOS can be called; a `legacy` line covers it unless a `legacy16` line says otherwise. wasip2 is WASI
# preview 2, which keeps every preview 1 call (wasm-component-ld adapts them): a `wasi` line covers it too.
PARENT = {"legacy16": "legacy", "wasip2": "wasi"}
CAPTURES = ("neg", "errno", "ret", "bool", "invalid", "null", "sentinel", "status", "efi", "wsa", "opt", "nofail")
ATTRS = CAPTURES + ("clear", "eintr", "since", "probe", "sized", "maxlen", "cost")
INTS = ("i8", "i16", "i32", "i64", "u8", "u16", "u32", "u64", "isize", "usize")
# C typedefs the os families export for integers, by the Kairo integer each one is
C_INT_ALIASES = {"DWORD": "u32", "ULONG": "u32", "UINT": "u32", "BOOL": "i32", "LONG": "i32",
                 "UINTN": "usize", "c_int": "i32", "c_uint": "u32", "c_char": "u8", "c_wchar": "u16", "CHAR16": "u16",
                 "WCHAR": "u16"}
ATTR_RE = re.compile(r"@(\w+)(?:\(((?:[^()]|\([^()]*\))*)\))?")


def int_of(ty):
    """The Kairo integer type `ty` is, or None."""
    ty = ty.strip()
    return ty if ty in INTS else C_INT_ALIASES.get(ty)


def split_top(s, sep):
    """Split at `sep` outside brackets and string literals. A `|` separator does not split `||`."""
    out, depth, cur, i, quote = [], 0, "", 0, ""
    while i < len(s):
        ch = s[i]
        if quote:
            cur += ch
            if ch == "\\" and i + 1 < len(s):
                cur += s[i + 1]
                i += 1
            elif ch == quote:
                quote = ""
        elif ch in "\"'":
            quote = ch
            cur += ch
        elif ch in "([{":
            depth += 1
            cur += ch
        elif ch in ")]}":
            depth -= 1
            cur += ch
        elif depth == 0 and s.startswith(sep, i):
            if sep == "|" and (s[i + 1:i + 2] == "|" or cur.endswith("|")):
                cur += ch
            elif sep == "=" and (s[i + 1:i + 2] in ("=", ">") or cur[-1:] in ("=", "!", "<", ">")):
                cur += ch
            else:
                out.append(cur)
                cur = ""
                i += len(sep) - 1
        else:
            cur += ch
        i += 1
    out.append(cur)
    return [x.strip() for x in out]


def norm_type(ty):
    """A type as compared between a `raw` line and api.txt: no qualifiers, single spaces."""
    return re.sub(r"\s+", " ", re.sub(r"\b(unsafe|const)\b", "", ty)).replace("* ", "*").strip()


# --- os families ------------------------------------------------------------------------------------------------

@dataclass
class OsFn:
    family: str
    area: str
    name: str
    params: list
    ret: str
    attrs: dict
    path: str = ""
    line: int = 0

    @property
    def capture(self):
        return next((a for a in self.attrs if a in CAPTURES), None)

    def qual(self):
        return f"{alias(self.family, self.area)}::{self.name}"

    def sig(self):
        attrs = "".join(f" @{k}" + (f"({v})" if v else "") for k, v in sorted(self.attrs.items()))
        return f"{self.family}::{self.area}::{self.name}({', '.join(self.params)}) -> {self.ret}{attrs}"


def alias(family, area):
    """The name a generated file imports an os area under."""
    return f"standin_{area}" if family == "standin" else f"os_{family}_{area}"


def parse_attrs(text, path, line):
    out = {}
    for m in ATTR_RE.finditer(text):
        if m.group(1) not in ATTRS:
            raise GenError(path, line, f"unknown attribute '@{m.group(1)}'")
        out[m.group(1)] = (m.group(2) or "").strip()
    if ATTR_RE.sub("", text).strip():
        raise GenError(path, line, f"expected attributes, found '{ATTR_RE.sub('', text).strip()}'")
    if sum(a in CAPTURES for a in out) > 1:
        raise GenError(path, line, "more than one capture")
    return out


def merge_attrs(base, over):
    """`over` on top of `base`; a capture in `over` replaces the one in `base`."""
    out = dict(base)
    if any(a in CAPTURES for a in over):
        out = {k: v for k, v in out.items() if k not in CAPTURES}
    out.update(over)
    return out


DECL_RE = re.compile(r"\bfn\s+([A-Za-z_]\w*)\s*\(")
CONST_RE = re.compile(r"\b(?:eval|const|static)\s+([A-Za-z_]\w*)\s*[:=]")
TYPE_RE = re.compile(r"\b(?:type|struct|class|enum|union)\s+([A-Za-z_]\w*)")


class Family:
    """One os family: what its api.txt exports, the area (file) of each name, and the attributes of api.attrs.
    A stand-in family is the same thing under the sys tree."""

    def __init__(self, name, root: Path):
        self.name, self.root = name, root
        self.fns, self.consts, self.types = {}, {}, {}
        api = root / "api.txt"
        if not api.is_file():
            return
        areas_fn, areas_const, areas_type = {}, {}, {}
        for f in sorted(root.glob("*.k")):
            src = f.read_text()
            for m in DECL_RE.finditer(src):
                areas_fn.setdefault(m.group(1), []).append((f.stem, decl_shape(src, m.end())))
            for m in CONST_RE.finditer(src):
                areas_const.setdefault(m.group(1), f.stem)
            for m in TYPE_RE.finditer(src):
                areas_type.setdefault(m.group(1), f.stem)
        defaults, named = self._attrs(root / "api.attrs")
        for no, ln in enumerate(api.read_text().splitlines(), 1):
            if ln.startswith("[c]"):
                break
            m = re.match(r"fn (\w+)\((.*)\) -> (.*?)((?:\s+@.*)?)$", ln)
            if m:
                name, params, ret = m.group(1), [p for p in split_top(m.group(2), ",") if p], m.group(3).strip()
                decls = areas_fn.get(name, [])
                area = next((a for a, shape in decls if shape == (len(params), ret)), None) \
                    or next((a for a, _ in decls), None)
                if area is None:
                    continue    # exported by api.txt but declared by no file of the family: a method or a re-export
                if (area, (len(params), ret)) in decls:
                    decls.remove((area, (len(params), ret)))
                attrs = merge_attrs(defaults.get("", {}), defaults.get(area, {}))
                attrs = merge_attrs(attrs, parse_attrs(m.group(4), api, no))
                attrs = merge_attrs(attrs, named.get(f"{area}::{name}", named.get(name, {})))
                self.fns.setdefault(name, []).append(OsFn(name=name, family=self.name, area=area, params=params,
                                                          ret=ret, attrs=attrs, path=str(api), line=no))
                continue
            m = re.match(r"eval (\w+): (.+)$", ln)
            if m and m.group(1) in areas_const:
                self.consts[m.group(1)] = (areas_const[m.group(1)], m.group(2).strip())
                continue
            m = re.match(r"type (\w+)$", ln)
            if m and m.group(1) in areas_type:
                self.types[m.group(1)] = areas_type[m.group(1)]
        for key in named:
            if key.split("::")[-1] not in self.fns:
                raise GenError(root / "api.attrs", named[key]["__line"], f"'{key}' is not a function of api.txt")
        for fns in self.fns.values():
            for f in fns:
                f.attrs.pop("__line", None)

    def _attrs(self, path):
        defaults, named = {}, {}
        self.pointers = set()      # the family's types that are pointers behind a typedef
        if not path.is_file():
            return defaults, named
        for no, ln in enumerate(path.read_text().splitlines(), 1):
            ln = ln.split("#", 1)[0].strip()
            if not ln:
                continue
            m = re.match(r"\[pointer\]((?:\s+\w+)+)$", ln)
            if m:
                self.pointers.update(m.group(1).split())
                continue
            m = re.match(r"\[default(?:\s+(\w+))?\]\s*(.*)$", ln)
            if m:
                defaults[m.group(1) or ""] = parse_attrs(m.group(2), path, no)
                continue
            m = re.match(r"((?:\w+::)?\w+)\s+(@.*)$", ln)
            if not m:
                raise GenError(path, no, "expected '<function> @attribute ...', '[default [area]] @attribute ...' or '[pointer] <type> ...'")
            named[m.group(1)] = dict(parse_attrs(m.group(2), path, no), __line=no)
        return defaults, named


def decl_shape(src, at):
    """(parameter count, return type) of the declaration whose parameter list starts at `at`."""
    depth, i = 1, at
    while i < len(src) and depth:
        depth += {"(": 1, ")": -1}.get(src[i], 0)
        i += 1
    params = [p for p in split_top(src[at:i - 1], ",") if p]
    m = re.match(r"[^{\n]*?->\s*([^{\n]+)", src[i:])
    return len(params), (m.group(1).strip() if m else "void")


# --- TIERS and FLOORS -------------------------------------------------------------------------------------------

@dataclass
class Tiers:
    """`backend <name> <tier> <guard>` and `lost <module> <tier>[, <tier>]: <reason>` lines."""
    path: str
    backends: dict = field(default_factory=dict)    # name -> (tier, guard); insertion order is chain order
    lost: dict = field(default_factory=dict)        # (module, tier) -> reason

    @classmethod
    def read(cls, path: Path):
        t = cls(str(path))
        for no, raw in enumerate(path.read_text().splitlines(), 1):
            ln = raw.split("#", 1)[0].strip()
            if not ln:
                continue
            m = re.match(r"backend\s+(\w+)\s+(\w+)\s+(.+)$", ln)
            if m:
                if m.group(1) not in BACKENDS or m.group(1) in ("posix", "else"):
                    raise GenError(path, no, f"unknown backend '{m.group(1)}'")
                t.backends[m.group(1)] = (m.group(2), m.group(3).strip())
                continue
            m = re.match(r"lost\s+(\w+)\s+([\w, ]+):\s*(.+)$", ln)
            if not m:
                raise GenError(path, no, "expected 'backend <name> <tier> <guard>' or 'lost <module> <tier>: <reason>'")
            for tier in split_top(m.group(2), ","):
                if tier not in {v[0] for v in t.backends.values()}:
                    raise GenError(path, no, f"unknown tier '{tier}'")
                t.lost[(m.group(1), tier)] = m.group(3).strip()
        if sum(g == "else" for _, g in t.backends.values()) > 1:
            raise GenError(path, 1, "more than one backend has the guard 'else'")
        return t

    def targets(self, module):
        """The backends `module` exists on."""
        top = module.split("::")[0]
        return [b for b, (tier, _) in self.backends.items() if (top, tier) not in self.lost]

    def guard(self, backends):
        """The condition that selects one of `backends`. The target with the guard `else` has no condition of its own:
        a set that holds it is every target but the others', so it is the negation of theirs."""
        if any(self.backends[b][1] == "else" for b in backends):
            return "!(" + " || ".join(g for b, (_, g) in self.backends.items() if b not in backends) + ")"
        return " || ".join(self.backends[b][1] for b in self.backends if b in backends)

    def exact(self, b):
        """The guard of backend `b` alone: TIERS is a chain, so an earlier backend of the same tier whose guard also
        holds (legacy16 before legacy) takes the target first."""
        tier, g = self.backends[b]
        before = []
        for o, (t, og) in self.backends.items():
            if o == b:
                break
            if t == tier:
                before.append(og)
        return f"({g}) && !({' || '.join(before)})" if before else g


ARCH_GUARDS = {"x86_64": "defined!(__x86_64__)", "i686": "defined!(__i386__)", "aarch64": "defined!(__aarch64__)",
               "armv7": "defined!(__arm__)", "riscv64": "defined!(__riscv)", "loongarch64": "defined!(__loongarch64)",
               "wasm32": "defined!(__wasm32__)"}


def version(text):
    return tuple(int(x) for x in text.split("."))


def read_floors(path: Path, tiers: Tiers):
    """`<backend>[/<arch>] <version>` lines -> {backend: {arch or "": version}}."""
    out = {}
    for no, raw in enumerate(path.read_text().splitlines(), 1):
        ln = raw.split("#", 1)[0].strip()
        if not ln:
            continue
        m = re.match(r"(\w+)(?:/(\w+))?\s+(\d+(?:\.\d+)*)$", ln)
        if not m:
            raise GenError(path, no, "expected '<backend>[/<arch>] <version>'")
        if m.group(1) not in tiers.backends:
            raise GenError(path, no, f"unknown backend '{m.group(1)}'")
        if m.group(2) and m.group(2) not in ARCH_GUARDS:
            raise GenError(path, no, f"unknown architecture '{m.group(2)}'")
        out.setdefault(m.group(1), {})[m.group(2) or ""] = version(m.group(3))
    return out


# --- sys source files -------------------------------------------------------------------------------------------

@dataclass
class Candidate:
    line: int
    kind: str                   # call | expr | hand | nop | unavailable
    cost: int = None
    name: str = ""              # call: [area::]name
    args: list = field(default_factory=list)
    expr: str = None            # the `=> expr`, if written


@dataclass
class Outcome:
    line: int
    backends: list              # [] = every backend
    codes: list                 # constant names, or ["any"] / ["would_block"]
    result: str                 # an expression, "crash" or "raise"


@dataclass
class BackendLine:
    line: int
    backends: list
    candidates: list


@dataclass
class Param:
    mode: str                   # "", "@inout", "@move", "const"
    name: str
    type: str


@dataclass
class Function:
    path: str
    module: str
    name: str
    doc_start: int              # first line (1-based) of the directive block
    sig_start: int
    sig_end: int
    head: str                   # everything before the parameter list, e.g. "pub inline fn read"
    params: list
    tail: str                   # everything after the parameter list
    panic: str                  # the panic set's macro name without "!", or ""
    ret: str                    # "" for a function returning nothing
    lines: list = field(default_factory=list)
    outcomes: list = field(default_factory=list)
    once: bool = False
    notrap: bool = False
    pair: tuple = None          # (name, oom)
    cpu: list = field(default_factory=list)     # (line, arch, [(level, cost, name)])
    below: tuple = None         # (line, n, name)
    firsts: list = field(default_factory=list)  # (line, backends, condition, expression): tried before the call

    def signature(self):
        ps = ", ".join(f"{p.mode + ' ' if p.mode else ''}{p.name}: {p.type}" for p in self.params)
        return f"{self.head}({ps}){' ' + self.tail if self.tail else ''}"


@dataclass
class TypeDirective:
    line: int
    kind: str                   # raw | enum | flags | from | to | translate
    owner: str                  # the type the directive belongs to
    backends: list
    name: str                   # raw: the C type; from/to: the C struct; flags: the builder's name
    subject: str                # enum: the expression tested
    arms: list                  # (left, right) pairs
    to_c: str = ""
    from_c: str = ""


@dataclass
class Source:
    path: str
    module: str
    text: list                  # the file's lines
    functions: list = field(default_factory=list)
    types: list = field(default_factory=list)
    drop: set = field(default_factory=set)      # 0-based indices of directive lines
    members: dict = field(default_factory=dict)     # type -> its field names
    consts: set = field(default_factory=set)
    macros: set = field(default_factory=set)
    decls: dict = field(default_factory=dict)       # function name -> normalized signature text
    lanes: dict = field(default_factory=dict)       # 0-based first line of a `lanes` item -> (end, directive line, instances)


STATEMENT_RE = re.compile(r";|\b(if|else|for|while|loop|return|var|match|panic)\b")
SIG_RE = re.compile(r"^(?P<head>(?:@\w+\s+)*(?:(?:pub|prot|priv)\s+)?(?:inline\s+)?fn\s+(?P<name>\w+))\s*\((?P<rest>.*)$",
                    re.S)
LEVELS = {"x86_64": ["v1", "v2", "v3", "v4"], "aarch64": ["neon", "sve", "sve2"], "riscv64": ["base", "v"],
          "wasm32": ["base", "simd128"], "else": ["base"]}
# The `@set_file_target` string of a level, where a file can be built at it whatever the build's level: a level with
# none here (wasm's, riscv64's base) exists only at or above the build's level, as wasm has no run-time detection.
LEVEL_TARGET = {"x86_64": {"v1": "arch=x86-64", "v2": "arch=x86-64-v2", "v3": "arch=x86-64-v3", "v4": "arch=x86-64-v4"},
                "aarch64": {"neon": "neon", "sve": "sve", "sve2": "sve2"}, "riscv64": {"v": "v"}}

# --- lane templates ---------------------------------------------------------------------------------------------
# Only in a `<name>.k.in` file, which the generator expands to `<name>.k`: the placeholders are not Kairo, and every
# `.k` file of the tree stays one kfmt and the language server read. `//@ lanes <selector>` above a declaration with a body, or above one line, repeats it once per lane vector type the
# selector names: the language's 30 types are one name per lane type and width, and an operation written once is
# instantiated for each (SYSGEN-4 11.7). Selector words: a lane type (i8 ... f64), `int`, `sint`, `uint`, `float`,
# `all`, `mask` (the 12 mask types instead), `wide` (lane types with a wider one: widen), `narrow` (lane types with
# a narrower one: narrow), and widths `128` `256` `512` (default all three). In the item these words are replaced:
#   V the vector type   L its lane type   M its mask type   N the lane count   B the lane's bits   $v `u8x16`
#   VU / VS the unsigned / signed integer vector of V's shape   VW, LW the vector of lanes twice as wide with half the
#   count, and its lane   VN, LN the vector of lanes half as wide with twice the count, and its lane   VX the vector of
#   lanes twice as wide with the same count (up to 512 bits)   VH the vector of lanes half as wide with the same count
#   VL / VD the vector of the same lanes with half / twice the count (128 to 512 bits)
#   $[<python list expression over N and B>] a comma-separated list of integers (constant shuffle indices)

LANE_TYPES = ["i8", "u8", "i16", "u16", "i32", "u32", "i64", "u64", "f32", "f64"]
LANE_GROUPS = {"all": LANE_TYPES, "int": LANE_TYPES[:8], "sint": LANE_TYPES[0:8:2], "uint": LANE_TYPES[1:8:2],
               "float": ["f32", "f64"], "wide": ["i8", "u8", "i16", "u16", "i32", "u32", "f32"],
               "narrow": ["i16", "u16", "i32", "u32", "i64", "u64", "f64"]}
WIDER = {"i8": "i16", "u8": "u16", "i16": "i32", "u16": "u32", "i32": "i64", "u32": "u64", "f32": "f64"}
NARROWER = {v: k for k, v in WIDER.items()}
LANE_WORDS = ("VU", "VS", "VW", "LW", "VN", "LN", "VX", "VH", "VL", "VD", "V", "L", "M", "N", "B")


def lane_bits(lane):
    return int(lane[1:])


def lane_instances(path, line, selector):
    """[{placeholder: text}] for each type `selector` names, in a fixed order: width, then lane type."""
    words = selector.split()
    widths = [int(w) for w in words if w.isdigit()] or [128, 256, 512]
    if any(w not in (128, 256, 512) for w in widths):
        raise GenError(path, line, f"a lane vector is 128, 256 or 512 bits, not '{selector}'")
    names = [w for w in words if not w.isdigit()]
    if not names:
        raise GenError(path, line, "'lanes' names the lane types: a lane type, int, sint, uint, float, all, wide, narrow or mask")
    out = []
    if names == ["mask"]:
        for w in widths:
            for b in (8, 16, 32, 64):
                m = f"__builtin_m{b}x{w // b}"
                out.append({"V": m, "M": m, "L": "bool", "N": str(w // b), "B": str(b), "$v": f"m{b}x{w // b}"})
        return out
    lanes = []
    for n in names:
        if n in LANE_GROUPS:
            lanes += [x for x in LANE_GROUPS[n] if x not in lanes]
        elif n in LANE_TYPES:
            lanes += [n] if n not in lanes else []
        else:
            raise GenError(path, line, f"'{n}' is not a lane type or a lane group")
    for w in widths:
        for lane in sorted(lanes, key=LANE_TYPES.index):
            b = lane_bits(lane)
            n = w // b
            d = {"V": f"__builtin_{lane}x{n}", "L": lane, "M": f"__builtin_m{b}x{n}", "N": str(n), "B": str(b),
                 "VU": f"__builtin_u{b}x{n}", "VS": f"__builtin_i{b}x{n}", "$v": f"{lane}x{n}"}
            if w > 128:
                d["VL"] = f"__builtin_{lane}x{n // 2}"
            if w < 512:
                d["VD"] = f"__builtin_{lane}x{n * 2}"
            if lane in WIDER:
                d.update(VW=f"__builtin_{WIDER[lane]}x{n // 2}", LW=WIDER[lane])
                if w < 512:
                    d.update(VX=f"__builtin_{WIDER[lane]}x{n}")
            if lane in NARROWER:
                d.update(VN=f"__builtin_{NARROWER[lane]}x{n * 2}", LN=NARROWER[lane])
                if w > 128:
                    d.update(VH=f"__builtin_{NARROWER[lane]}x{n}")
            out.append(d)
    return out


LANE_WORD_RE = re.compile(r'"(?:[^"\\]|\\.)*"|//.*|\$\[([^\]]*)\]|\$v\b|(?<![\w.$])(' + "|".join(LANE_WORDS) + r")(?!\w)")


def expand_lanes(path, line, text, inst):
    """`text` (one line of a `lanes` item) for one instance; comments are left alone, and strings but for `$v`."""
    def one(m):
        g = m.group(0)
        if g.startswith('"'):
            return g.replace("$v", inst["$v"])     # a type's name in a message
        if g.startswith("//"):
            return g
        if g == "$v":
            return inst["$v"]
        if m.group(1) is not None:
            try:
                return ", ".join(str(int(x)) for x in eval("[" + m.group(1) + "]", {"__builtins__": {"range": range}},
                                                           {"N": int(inst["N"]), "B": int(inst["B"])}))
            except Exception as e:      # noqa: BLE001: any failure of the expression is the source's error
                raise GenError(path, line, f"cannot compute '$[{m.group(1)}]': {e}")
        if g not in inst:
            raise GenError(path, line, f"'{g}' has no meaning for {inst['$v']}")
        return inst[g]
    return LANE_WORD_RE.sub(one, text)


def item_end(lines, at):
    """The 0-based end (exclusive) of the item starting at `at`: one line, or a declaration through its closing brace."""
    depth, opened = 0, False
    for i in range(at, len(lines)):
        code = re.sub(r'"(?:[^"\\]|\\.)*"', '""', lines[i]).split("//")[0]
        depth += code.count("{") - code.count("}")
        opened |= "{" in code
        if depth <= 0 and (opened or i == at):
            return i + 1
    return len(lines)


def check_expr(path, line, expr):
    """An expression holds no statement, no control flow and no assignment."""
    bare = re.sub(r'"(?:[^"\\]|\\.)*"', '""', expr)
    if STATEMENT_RE.search(bare) or len(split_top(bare, "=")) > 1:
        raise GenError(path, line, f"'{expr}' is not one expression: a directive holds no statement and no assignment")
    if not bare.strip():
        raise GenError(path, line, "expected an expression")
    return expr.strip()


def parse_backends(path, line, text):
    names = split_top(text, ",")
    for n in names:
        if n not in BACKENDS:
            raise GenError(path, line, f"unknown backend '{n}'")
    return names


def parse_outcome(path, line, backends, text):
    m = re.match(r"on\s+(.+?)\s*=>\s*(.+)$", text)
    if not m:
        raise GenError(path, line, f"expected 'on <class> => <result>', found '{text}'")
    codes = split_top(m.group(1), "|")
    for c in codes:
        if not re.fullmatch(r"[A-Za-z_]\w*", c):
            raise GenError(path, line, f"'{c}' is not a constant name, 'would_block' or 'any'")
    if len(codes) > 1 and ("any" in codes or "would_block" in codes):
        raise GenError(path, line, "'any' and 'would_block' stand alone")
    result = m.group(2).strip()
    if codes == ["any"] and result.startswith("check "):
        raise GenError(path, line, "'on any' gives the result: 'check' is for named codes")
    if result not in ("crash", "raise"):
        check_expr(path, line, result)
    return Outcome(line, backends, codes, result)


def parse_candidate(path, line, text):
    cost = None
    m = re.match(r"\[(\d+)\]\s*(.*)$", text)
    if m:
        cost, text = int(m.group(1)), m.group(2)
    if text in ("hand", "nop"):
        return Candidate(line, text, cost)
    m = re.fullmatch(r'unavailable\s+"([^"\\]*)"', text)
    if m:
        return Candidate(line, "unavailable", cost, expr=m.group(1))
    if text.startswith("=>"):
        return Candidate(line, "expr", cost, expr=check_expr(path, line, text[2:]))
    m = re.match(r"((?:\w+::)?\w+)\s*\(", text)
    if not m:
        raise GenError(path, line, f"expected a call, '=> <expression>', 'hand', 'nop' or 'unavailable \"reason\"', found '{text}'")
    depth, i = 1, m.end()
    while i < len(text) and depth:
        depth += {"(": 1, ")": -1}.get(text[i], 0)
        i += 1
    if depth:
        raise GenError(path, line, "unbalanced '(' in a call")
    rest = text[i:].strip()
    if rest and not rest.startswith("=>"):
        raise GenError(path, line, f"unexpected '{rest}' after a call")
    args = [a for a in split_top(text[m.end():i - 1], ",") if a]
    for a in args:
        if not re.fullmatch(r"out(\s+\w+(\[\])?)?", a):
            check_expr(path, line, a.split("=", 1)[1] if re.match(r"out\s+\w+\s*=[^=]", a) else a)
    return Candidate(line, "call", cost, name=m.group(1), args=args,
                     expr=check_expr(path, line, rest[2:]) if rest else None)


def parse_arms(path, line, text):
    arms = []
    for arm in split_top(text, ","):
        m = re.match(r"(.+?)\s*=>\s*(.+)$", arm)
        if not m:
            raise GenError(path, line, f"expected '<left> => <right>', found '{arm}'")
        arms.append((m.group(1).strip(), m.group(2).strip()))
    return arms


def parse_type_directive(path, line, text, owner):
    word, rest = text.split(None, 1) if " " in text else (text, "")
    if word == "translate":
        m = re.match(r"([\w, ]+):\s*(.+)$", rest)
        if not m:
            raise GenError(path, line, "expected 'translate <backends>: CODE => Type, ...'")
        return TypeDirective(line, word, "", parse_backends(path, line, m.group(1)), "", "", parse_arms(path, line, m.group(2)))
    if word == "enum":
        m = re.match(r"(\w+)\s+from\s+([\w, ]+):\s*([^:]+?):\s*(.+)$", rest)
        if not m:
            raise GenError(path, line, "expected 'enum <Type> from <backends>: <value>: CONST => .Variant, ...'")
        return TypeDirective(line, word, m.group(1), parse_backends(path, line, m.group(2)), "",
                             check_expr(path, line, m.group(3)), parse_arms(path, line, m.group(4)))
    if not owner:
        raise GenError(path, line, f"'{word}' belongs on a type: no type is declared above it")
    if word == "raw":
        m = re.match(r"([\w, ]+):\s*(.+?)\s*=\s*(.+?)\s*<-\s*(.+)$", rest)
        if not m:
            raise GenError(path, line, "expected 'raw <backends>: <C type> = <to C> <- <from C>'")
        return TypeDirective(line, word, owner, parse_backends(path, line, m.group(1)), m.group(2).strip(), "", [],
                             check_expr(path, line, m.group(3)), check_expr(path, line, m.group(4)))
    if word == "flags":
        m = re.match(r"((?:\w+\s*,\s*)*\w+)(?:\s+(\w+))?:\s*(.+)$", rest)
        if not m:
            raise GenError(path, line, "expected 'flags <backends> [name]: <condition> => CONST, ...'")
        return TypeDirective(line, word, owner, parse_backends(path, line, m.group(1)), m.group(2) or "", "",
                             parse_arms(path, line, m.group(3)))
    m = re.match(r"((?:\w+\s*,\s*)*\w+)\s+(\w+):\s*(.+)$", rest)
    if not m:
        raise GenError(path, line, f"expected '{word} <backends> <C struct>: field = <expression>, ...'")
    arms = []
    for part in split_top(m.group(3), ","):
        kv = split_top(part, "=")
        if len(kv) != 2 or not re.fullmatch(r"\w+", kv[0]):
            raise GenError(path, line, f"expected 'field = <expression>', found '{part}'")
        arms.append((kv[0], check_expr(path, line, kv[1])))
    return TypeDirective(line, word, owner, parse_backends(path, line, m.group(1)), m.group(2), "", arms)


def parse_function_directive(path, line, text, fn):
    word = text.split(None, 1)[0]
    if text == "once":
        fn.once = True
    elif text == "notrap":
        fn.notrap = True
    elif word == "pair":
        m = re.fullmatch(r"pair\s+(\w+)(\s+oom)?", text)
        if not m:
            raise GenError(path, line, "expected 'pair <name> [oom]'")
        fn.pair = (m.group(1), bool(m.group(2)))
    elif word == "cpu":
        m = re.fullmatch(r"cpu\s+(\w+):\s*(.+)", text)
        if not m or m.group(1) not in LEVELS:
            raise GenError(path, line, "expected 'cpu <architecture>: <level> [| <level>]...' for a known architecture")
        variants = []
        for v in split_top(m.group(2), "|"):
            vm = re.fullmatch(r"(\w+)(?:\s+\[(\d+)\])?(?:\s+(\w+))?", v)
            if not vm or vm.group(1) not in LEVELS[m.group(1)]:
                raise GenError(path, line, f"'{v}' is not a level of {m.group(1)}")
            variants.append((vm.group(1), int(vm.group(2)) if vm.group(2) else None, vm.group(3) or f"{fn.name}_{vm.group(1)}"))
        fn.cpu.append((line, m.group(1), variants))
    elif word == "below":
        m = re.fullmatch(r"below\s+(\d+):\s*(\w+)", text)
        if not m:
            raise GenError(path, line, "expected 'below <length>: <function>'")
        fn.below = (line, int(m.group(1)), m.group(2))
    elif word == "on":
        fn.outcomes.append(parse_outcome(path, line, [], text))
    else:
        m = re.match(r"([a-z_][a-z0-9_]*(?:\s*,\s*[a-z_][a-z0-9_]*)*)\s*:\s*(.*)$", text)
        if not m:
            raise GenError(path, line, f"unknown directive '{word}'")
        backends = parse_backends(path, line, m.group(1))
        if m.group(2).startswith("if "):
            fm = re.fullmatch(r"if\s+(.+?)\s*=>\s*(.+)", m.group(2))
            if not fm:
                raise GenError(path, line, "expected '<backends>: if <condition> => <expression>'")
            what = fm.group(2).strip()
            if what != "nop":
                rm = re.fullmatch(r"raise\s+(.+)", what)
                what = f"raise {check_expr(path, line, rm.group(1))}" if rm else check_expr(path, line, what)
            fn.firsts.append((line, backends, check_expr(path, line, fm.group(1)), what))
            return
        segs = split_top(m.group(2), ";")
        if segs[0].startswith("on ") or segs[0] == "on":
            fn.outcomes += [parse_outcome(path, line, backends, s) for s in segs]
            return
        cands = [parse_candidate(path, line, c) for c in split_top(segs[0], "|")]
        fn.lines.append(BackendLine(line, backends, cands))
        fn.outcomes += [parse_outcome(path, line, backends, s) for s in segs[1:]]


TYPE_WORDS = ("raw", "enum", "flags", "from", "to", "translate")


def parse_signature(path, module, lines, at, doc_start):
    """The bodiless signature starting at 0-based line `at`."""
    end = at
    text = lines[at].strip()
    while text.count("(") > text.count(")") and end + 1 < len(lines):
        end += 1
        text += " " + lines[end].strip()
    m = SIG_RE.match(text)
    if not m:
        raise GenError(path, at + 1, "directives must be followed by the function's signature")
    depth, i, rest = 1, 0, m.group("rest")
    while i < len(rest) and depth:
        depth += {"(": 1, ")": -1}.get(rest[i], 0)
        i += 1
    tail = rest[i:].strip()
    if "{" in tail or "=" in tail.replace("=>", ""):
        raise GenError(path, at + 1, f"'{m.group('name')}' has a body: a generated function is a signature with no body")
    params = []
    for p in split_top(rest[:i - 1], ","):
        pm = re.fullmatch(r"(?:(@inout|@move|const)\s+)?(\w+)\s*:\s*(.+)", p)
        if p and not pm:
            raise GenError(path, at + 1, f"cannot read the parameter '{p}'")
        if pm:
            params.append(Param(pm.group(1) or "", pm.group(2), pm.group(3).strip()))
    pm = re.search(r"\bpanic\(([^)]*)\)", tail)
    panic = ""
    if pm:
        if not re.fullmatch(r"\s*\w+!\s*", pm.group(1)):
            raise GenError(path, at + 1, "a generated function names its panic set as one macro: 'panic(<Set>!)'")
        panic = pm.group(1).strip()[:-1]
    rm = re.search(r"->\s*(.+)$", tail)
    return Function(path, module, m.group("name"), doc_start, at + 1, end + 1, m.group("head"), params, tail, panic,
                    rm.group(1).strip() if rm else "")


def read_source(path: Path, module: str) -> Source:
    lines = path.read_text().splitlines()
    src = Source(str(path), module, lines)
    owner, i = "", 0
    for ln in lines:
        src.consts |= set(CONST_RE.findall(ln))
        src.macros |= set(re.findall(r"\bmacro\s+(\w+)!", ln))
    whole = "\n".join(lines)
    for m in re.finditer(r"\bfn\s+(\w+)\s*\(", whole):
        end = whole.find("{", m.end())
        src.decls[m.group(1)] = re.sub(r"\s+", " ", whole[m.end() - 1:end if end >= 0 else len(whole)].split("\n\n")[0]).strip()
    while i < len(lines):
        s = lines[i].strip()
        tm = re.match(r"(?:(?:pub|prot|priv)\s+)?(?:struct|class|enum|union)\s+(\w+)", s)
        if tm:
            owner = tm.group(1)
        vm = re.match(r"(?:(?:pub|prot|priv)\s+)?var\s+(\w+)", s)
        if vm and owner:
            src.members.setdefault(owner, []).append(vm.group(1))
        if not s.startswith("//@"):
            i += 1
            continue
        if s.startswith("//@+"):
            raise GenError(path, i + 1, "'//@+' continues a directive: none is above it")
        block, start = [], i
        while i < len(lines) and lines[i].strip().startswith("//@"):
            s = lines[i].strip()
            if s.startswith("//@+"):
                block[-1] = (block[-1][0], block[-1][1] + " " + s[4:].strip())
            else:
                block.append((i + 1, s[3:].strip()))
            src.drop.add(i)
            i += 1
        if block[0][1].split(None, 1)[0] == "lanes":
            if not str(path).endswith(".k.in"):
                # its placeholders are not Kairo: a `.k` file stays one the formatter and the language server read
                raise GenError(path, block[0][0], "a 'lanes' template lives in a '.k.in' file, which the generator expands to the '.k'")
            if len(block) != 1:
                raise GenError(path, block[0][0], "'lanes' stands alone above the item it repeats")
            if i >= len(lines) or not lines[i].strip():
                raise GenError(path, block[0][0], "'lanes' must be followed by the item it repeats")
            # the item's doc comment, above the directive, is repeated with it
            doc = start
            while doc and lines[doc - 1].strip().startswith("///"):
                doc -= 1
            end = item_end(lines, i)
            src.lanes[doc] = (end, block[0][0], lane_instances(path, block[0][0], block[0][1][5:].strip()))
            i = end
            continue
        typed = [b for b in block if b[1].split(None, 1)[0:1] and b[1].split(None, 1)[0] in TYPE_WORDS]
        for no, text in typed:
            src.types.append(parse_type_directive(path, no, text, owner))
        rest = [b for b in block if b not in typed]
        if rest:
            if any(not text for _, text in rest):
                raise GenError(path, rest[0][0], "an empty directive")
            fn = parse_signature(path, module, lines, i, start + 1)
            for no, text in rest:
                parse_function_directive(path, no, text, fn)
            src.functions.append(fn)
            i = fn.sig_end
    return src
