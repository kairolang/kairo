#!/usr/bin/env python3
"""End-to-end check of kals over stdio, on a project this script writes.

    python3 Analyzer/Dev/smoke.py [path/to/kals]

Default binary: the newest build/<triple>/{debug,release}/bin/kals. Exits 0
when every check passes; prints the failing check otherwise. It lives here and
not under Tests/ because that tree is frozen; it is the server's regression
test until a lit wrapper is approved.
"""
import glob, json, os, shutil, subprocess, sys, tempfile, time, urllib.parse

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from lsp_client import Client


def find_clangd():
    """The clangd the bridge checks drive. The staged tree ships no clangd, so
    it is the first one on PATH."""
    return shutil.which("clangd")


class ClangdClient(Client):
    """A Client for clangd. A clangd with include-cleaner adds an
    `unused-includes` diagnostic to a C++ file that includes a .k, which is
    not about the code under test; diagnostics() drops it so the result does
    not depend on which clangd is installed."""

    def diagnostics(self, rel):
        out = Client.diagnostics(self, rel)
        return None if out is None else [x for x in out if x.get("code") != "unused-includes"]

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

SHAPES = '''import std::io

/// A point in the plane.
pub class Point {
    pub var x: i32 = 0
    pub var y: i32 = 0

    /// Adds two points, member by member.
    pub fn op + (const self, const o: Point) -> Point {
        return Point { x: self.x + o.x, y: self.y + o.y }
    }

    pub fn norm1(const self) -> i32 {
        return self.x + self.y
    }
}

/// Describes an integer.
pub fn describe(v: i32) -> string {
    return f"int {v}"
}

/// Describes a point.
pub fn describe(const p: Point) -> string {
    return f"point {p.x},{p.y}"
}

pub fn tier(x: i32) -> i32 where x > 100 { return 2 }
pub fn tier(x: i32) -> i32 where x > 0 { return 1 }
pub fn tier(x: i32) -> i32 { return 0 }

pub enum Color derives u8 { Red, Green, Blue }

interface Add {
    fn op + (self, Self) -> Self
}

interface Sub {
    fn op - (self, Self) -> Self
}

interface Math derives Sub + Add { }

pub class Base {
    pub var id: i32 = 0

    pub fn label(const self) -> i32 {
        return self.id
    }
}

pub class Derived derives Base {
    pub var extra: i32 = 0

    pub fn label(const self) -> i32 {
        return self.extra
    }
}

pub class Crate {
    pub var v: i32 = 0

    pub fn Crate(self) = default

    pub fn Crate(self, v: i32) {
        self.v = v
    }
}

/// Nobody calls this yet.
pub fn unused_so_far(first: i32, second: string) -> i32 {
    return first
}

pub fn <T> wide(v: T) -> i32 requires sizeof(T) > 4 { return 1 }

pub struct Pair {
    pub var a: i32
    pub var b: i64
}

extend Base {
    pub fn doubled(const self) -> i32 {
        return self.id * 2
    }
}

pub fn use_ext(const b: Base) -> i32 {
    return b.doubled()
}

pub enum Level { Low = 1, Mid, High = 10 }

pub enum Shape { Circle { r: f64 }, Rect { w: f64, h: f64 }, Empty }

pub union Bits {
    var as_u32: u32
    var as_f32: f32
}
'''

MAIN = '''import std::io
import shapes::{
    Color,
    Point,
    describe,
    tier,
    wide,
}

const LIMIT: i32 = 10

fn clamp(v: i32) -> i32 {
    if v > LIMIT {
        return LIMIT
    }

    return v
}

fn main() -> i32 {
    var a = Point { x: 1, y: 2 }
    var b = Point { x: 3, y: 4 }
    var c = a + b
    var n = clamp(c.norm1())
    io::println(describe(n))
    io::println(describe(c))
    var t = tier(n)
    var w = wide(7 as i64)
    var col = Color::Green
    return 0
}
'''

TYPES = ["namespace", "type", "class", "enum", "interface", "struct", "typeParameter", "parameter", "variable",
         "property", "enumMember", "function", "method", "macro", "keyword", "comment", "string", "number", "operator",
         "selfKeyword", "builtinType", "typeAlias", "union"]
MODS = ["declaration", "definition", "readonly", "static", "deprecated", "abstract", "async", "modification",
        "documentation", "defaultLibrary", "overloaded", "dispatched", "unsafe", "ffi", "constant", "constructor",
        "extension", "mutates", "mutable", "panics", "inout", "pointer", "global", "threadLocal"]

KEYWORDS = {"fn", "var", "return", "import", "const", "if", "as", "pub", "class", "else", "while", "for", "macro"}

failures = []


def check(name, cond, detail=""):
    print(("ok   " if cond else "FAIL ") + name + ("" if cond else "  -- " + str(detail)[:400]))
    if not cond:
        failures.append(name)


# `--only a,b`: run just those checks (the function names in main()), for
# iterating on one area; the full run is the gate.
ONLY = set()
if "--only" in sys.argv:
    k = sys.argv.index("--only")
    ONLY = set(sys.argv[k + 1].split(","))
    del sys.argv[k:k + 2]


def find_kals():
    if len(sys.argv) > 1:
        return os.path.abspath(sys.argv[1])
    c = [p for p in glob.glob(os.path.join(ROOT, "build", "*", "*", "bin", "kals")) if os.access(p, os.X_OK)]
    if not c:
        sys.exit("no kals binary; build one with: python3 build.py --debug kals")
    return max(c, key=os.path.getmtime)


def project(base):
    os.makedirs(os.path.join(base, "src"))
    open(os.path.join(base, "src", "shapes.k"), "w").write(SHAPES)
    open(os.path.join(base, "src", "main.k"), "w").write(MAIN)
    open(os.path.join(base, "kairo_compile.json"), "w").write(
        '{ "version": 1, "entries": [ { "entry": "src/main.k", "args": ["-I", "src"] } ] }\n')


def decode(data, text):
    """Semantic token data -> [(line, col, word, type, {mods})]."""
    lines, out, l, c = text.split("\n"), [], 0, 0
    for i in range(0, len(data), 5):
        if data[i]:
            l, c = l + data[i], data[i + 1]
        else:
            c += data[i + 1]
        out.append((l, c, lines[l][c:c + data[i + 2]], TYPES[data[i + 3]], {MODS[b] for b in range(len(MODS)) if data[i + 4] >> b & 1}))
    return out


def pos(text, needle, off=0, nth=0):
    k = -1
    for i, l in enumerate(text.split("\n")):
        j = l.find(needle)
        if j >= 0:
            k += 1
            if k == nth:
                return i, j + off
    raise KeyError(needle)


def tokens(c, rel, text):
    r = c.request("textDocument/semanticTokens/full", {"textDocument": {"uri": c.uri(rel)}})
    return decode(r["data"], text)


def features(exe, root, label):
    c = Client(exe, root)
    caps = c.start()["capabilities"]
    check(label + "capabilities", all(k in caps for k in (
        "semanticTokensProvider", "definitionProvider", "completionProvider", "codeActionProvider",
        "documentFormattingProvider", "hoverProvider", "referencesProvider", "renameProvider")), caps.keys())
    M = "src/main.k"
    src = c.open(M)

    # --- semantic highlighting, with the overload and where-dispatch marks
    t = tokens(c, M, src)
    by = {(l, col): (w, ty, m) for l, col, w, ty, m in t}
    def tok(needle, off=0, nth=0):
        return by.get(pos(src, needle, off, nth), ("", "", set()))
    check(label + "tokens: class use", tok("Point {")[1] == "class", tok("Point {"))
    check(label + "tokens: constant", tok("LIMIT {", 0)[1] == "variable" and "readonly" in tok("LIMIT {")[2], tok("LIMIT {"))
    check(label + "tokens: method", tok("norm1")[1] == "method", tok("norm1"))
    check(label + "tokens: enum member", tok("Green")[1] == "enumMember", tok("Green"))
    check(label + "tokens: namespace", tok("io::println")[1] == "namespace", tok("io::println"))
    check(label + "tokens: overloaded function call", "overloaded" in tok("describe(n)")[2], tok("describe(n)"))
    check(label + "tokens: user operator is an overloaded operator",
          tok("a + b", 2)[1] == "operator" and "overloaded" in tok("a + b", 2)[2], tok("a + b", 2))
    check(label + "tokens: where-dispatched call", "dispatched" in tok("tier(n)")[2], tok("tier(n)"))
    check(label + "tokens: plain call is not marked", not ({"overloaded", "dispatched"} & tok("clamp(c")[2]), tok("clamp(c"))

    # --- jump, hover, highlight, references, rename, outline, inlay
    d = c.request("textDocument/definition", c.at(M, *pos(src, "describe(c)")))
    check(label + "definition: picks the chosen overload", d and d["uri"].endswith("shapes.k") and d["range"]["start"]["line"] == pos(SHAPES, "fn describe(const p")[0], d)
    d = c.request("textDocument/definition", c.at(M, *pos(src, "a + b", 2)))
    check(label + "definition: operator -> op fn", d and d["range"]["start"]["line"] == pos(SHAPES, "fn op +")[0], d)
    h = c.request("textDocument/hover", c.at(M, *pos(src, "describe(n)")))
    check(label + "hover: signature and doc", h and "fn describe(v: i32) -> string" in h["contents"]["value"] and "Describes an integer." in h["contents"]["value"], h)
    h = c.request("textDocument/hover", c.at(M, *pos(src, "var c", 4)))
    check(label + "hover: inferred type", h and "var c: Point" in h["contents"]["value"], h)
    hl = c.request("textDocument/documentHighlight", c.at(M, *pos(src, "var c", 4)))
    check(label + "highlight", len(hl) == 3, hl)
    refs = c.request("textDocument/references", dict(c.at(M, *pos(src, "Point {")), context={"includeDeclaration": True}))
    check(label + "references: across files", {r["uri"].split("/")[-1] for r in refs} == {"main.k", "shapes.k"}, refs)
    rn = c.request("textDocument/rename", dict(c.at(M, *pos(src, "clamp")), newName="clamp2"))
    check(label + "rename", rn and sum(len(v) for v in rn["changes"].values()) == 2, rn)
    sy = c.request("textDocument/documentSymbol", {"textDocument": {"uri": c.uri(M)}})
    check(label + "outline", [s["name"] for s in sy] == ["LIMIT", "clamp", "main"], sy)
    ih = c.request("textDocument/inlayHint", {"textDocument": {"uri": c.uri(M)}, "range": {}})
    check(label + "inlay hints", ": Point" in [x["label"] for x in ih] and ": i32" in [x["label"] for x in ih], ih)
    check(label + "diagnostics: clean file is clean", not c.diagnostics(M), c.diagnostics(M))

    # --- the providers answered from one row or from the text
    check(label + "capabilities: second set", all(k in caps for k in (
        "signatureHelpProvider", "typeDefinitionProvider", "declarationProvider", "workspaceSymbolProvider",
        "foldingRangeProvider", "selectionRangeProvider", "documentLinkProvider")), caps.keys())
    td = c.request("textDocument/typeDefinition", c.at(M, *pos(src, "var c", 4)))
    check(label + "type definition: variable -> its class", td and td["uri"].endswith("shapes.k") and td["range"]["start"]["line"] == pos(SHAPES, "class Point")[0], td)
    td = c.request("textDocument/typeDefinition", c.at(M, *pos(src, "LIMIT {")))
    check(label + "type definition: none for a builtin type", td is None, td)
    dc = c.request("textDocument/declaration", c.at(M, *pos(src, "clamp(c")))
    check(label + "declaration", dc and dc["range"]["start"]["line"] == pos(src, "fn clamp")[0], dc)
    pr = c.request("textDocument/prepareRename", c.at(M, *pos(src, "clamp(c")))
    check(label + "prepareRename: a resolved name", pr and pr["start"]["character"] == pos(src, "clamp(c")[1], pr)
    pr = c.request("textDocument/prepareRename", c.at(M, *pos(src, "return 0")))
    check(label + "prepareRename: refuses a keyword", pr is None, pr)
    ln = c.request("textDocument/documentLink", {"textDocument": {"uri": c.uri(M)}})
    check(label + "document links: imports", any(x["target"].endswith("shapes.k") for x in ln) and any(x["target"].endswith("io.k") for x in ln), ln)
    ws = c.request("workspace/symbol", {"query": "desc"})
    check(label + "workspace symbols", {x["name"] for x in ws} == {"describe"} and all(x["location"]["uri"].endswith("shapes.k") for x in ws), ws)
    fr = c.request("textDocument/foldingRange", {"textDocument": {"uri": c.uri(M)}})
    ml = pos(src, "fn main")[0]
    check(label + "folding: function body and import list", any(x["startLine"] == ml for x in fr) and any(x["startLine"] == 1 for x in fr), fr)
    sr = c.request("textDocument/selectionRange", {"textDocument": {"uri": c.uri(M)}, "positions": [dict(zip(("line", "character"), pos(src, "norm1", 2)))]})
    depth, node = 0, sr[0]
    while node:
        depth, node = depth + 1, node.get("parent")
    check(label + "selection ranges nest outward", depth >= 4 and sr[0]["range"]["start"]["character"] == pos(src, "norm1")[1], (depth, sr[0]["range"]))
    sh = c.request("textDocument/signatureHelp", c.at(M, *pos(src, "describe(n)", 9)))
    check(label + "signature help: every overload", sh and {x["label"] for x in sh["signatures"]} == {"fn describe(v: i32) -> string", "fn describe(const p: Point) -> string"}, sh)
    check(label + "signature help: parameter offsets", sh and sh["signatures"][0]["parameters"] and sh["activeParameter"] == 0, sh)

    # --- hints, hierarchies, lenses
    labels = [(x["position"]["line"], x["label"]) for x in ih]
    check(label + "inlay: parameter names at calls", (pos(src, "clamp(c")[0], "v:") in labels and (pos(src, "tier(n)")[0], "x:") in labels, labels)
    check(label + "inlay: not when the argument says it already", (pos(src, "tier(n)")[0], "n:") not in labels, labels)
    check(label + "tokens: requires-constrained call is marked", "overloaded" in tok("wide(7")[2], tok("wide(7"))
    S2 = "src/shapes.k"
    c.open(S2, SHAPES)
    sih = c.request("textDocument/inlayHint", {"textDocument": {"uri": c.uri(S2)}, "range": {}})
    comp = [x["label"] for x in sih if x["position"]["line"] == pos(SHAPES, "interface Math")[0]]
    check(label + "inlay: a composed interface shows what it inherits", comp and "op -" in comp[0] and "op +" in comp[0], sih)
    ti = c.request("textDocument/prepareTypeHierarchy", c.at(S2, *pos(SHAPES, "class Derived", 6)))
    check(label + "type hierarchy: prepare", ti and ti[0]["name"] == "Derived", ti)
    if ti:
        sup = c.request("typeHierarchy/supertypes", {"item": ti[0]})
        check(label + "type hierarchy: supertypes", [x["name"] for x in sup] == ["Base"], sup)
        sub = c.request("typeHierarchy/subtypes", {"item": sup[0]}) if sup else None
        check(label + "type hierarchy: subtypes", sub and [x["name"] for x in sub] == ["Derived"], sub)
    im = c.request("textDocument/implementation", c.at(S2, *pos(SHAPES, "class Base", 6)))
    check(label + "implementation: the types that derive it", im and im[0]["range"]["start"]["line"] == pos(SHAPES, "class Derived")[0], im)
    ci = c.request("textDocument/prepareCallHierarchy", c.at(M, *pos(src, "clamp(c")))
    check(label + "call hierarchy: prepare", ci and ci[0]["name"] == "clamp", ci)
    if ci:
        inc = c.request("callHierarchy/incomingCalls", {"item": ci[0]})
        check(label + "call hierarchy: incoming", [x["from"]["name"] for x in inc] == ["main"], inc)
        out_ = c.request("callHierarchy/outgoingCalls", {"item": inc[0]["from"]}) if inc else []
        check(label + "call hierarchy: outgoing", {"clamp", "describe", "tier", "norm1"} <= {x["to"]["name"] for x in out_}, out_)
    cl = c.request("textDocument/codeLens", {"textDocument": {"uri": c.uri(M)}})
    titles = {x["range"]["start"]["line"]: x["command"]["title"] for x in cl}
    check(label + "code lens: reference counts", titles.get(pos(src, "fn clamp")[0]) == "1 reference", titles)
    rt = c.request("textDocument/semanticTokens/range", {"textDocument": {"uri": c.uri(M)}, "range": {"start": {"line": pos(src, "fn main")[0], "character": 0}, "end": {"line": pos(src, "fn main")[0] + 2, "character": 0}}})
    rtd = decode(rt["data"], src)
    check(label + "semantic tokens: range", rtd and all(pos(src, "fn main")[0] <= x[0] <= pos(src, "fn main")[0] + 2 for x in rtd) and any(x[2] == "main" for x in rtd), rtd[:4])
    rn2 = c.request("textDocument/rename", dict(c.at(S2, *pos(SHAPES, "class Crate", 6)), newName="Bin"))
    lines_hit = sorted(e["range"]["start"]["line"] for v in (rn2 or {}).get("changes", {}).values() for e in v)
    want = sorted([pos(SHAPES, "class Crate")[0], pos(SHAPES, "fn Crate(self) =")[0], pos(SHAPES, "fn Crate(self, v")[0]])
    check(label + "rename: a class renames its constructors", lines_hit == want, (lines_hit, want))
    rn3 = c.request("textDocument/rename", dict(c.at(S2, *pos(SHAPES, "fn Crate(self, v", 3)), newName="Bin"))
    check(label + "rename: from a constructor renames the class", sorted(e["range"]["start"]["line"] for v in (rn3 or {}).get("changes", {}).values() for e in v) == want, rn3)
    hv = c.request("textDocument/hover", c.at(S2, *pos(SHAPES, "interface Math", 10)))["contents"]["value"]
    check(label + "hover: an interface shows every requirement, Self as written", "fn op +(self, Self) -> Self" in hv and "fn op -(self, Self) -> Self" in hv and "inherited" in hv, hv)
    hv = c.request("textDocument/hover", c.at(S2, *pos(SHAPES, "class Base", 6)))["contents"]["value"]
    check(label + "hover: a class lists fields, methods and extension methods", "var id: i32" in hv and "fn label(const self) -> i32" in hv and "fn doubled(const self) -> i32  // extend" in hv, hv)
    check(label + "hover: size and alignment of a plain class", "size 4 bytes, align 4" in hv, hv)
    hv = c.request("textDocument/hover", c.at(S2, *pos(SHAPES, "struct Pair", 7)))["contents"]["value"]
    check(label + "hover: struct layout with padding", "size 16 bytes, align 8" in hv, hv)
    hv = c.request("textDocument/hover", c.at(S2, *pos(SHAPES, "enum Level", 5)))["contents"]["value"]
    check(label + "hover: a plain enum shows its underlying type, every variant with its value, and its layout",
          "enum Level derives u8" in hv and "Low = 1" in hv and "Mid = 2" in hv and "High = 10" in hv and "size 1 bytes, align 1" in hv, hv)
    hv = c.request("textDocument/hover", c.at(S2, *pos(SHAPES, "enum Color", 5)))["contents"]["value"]
    check(label + "hover: a derives u8 enum is one byte", "enum Color derives u8" in hv and "Blue = 2" in hv and "size 1 bytes, align 1" in hv, hv)
    hv = c.request("textDocument/hover", c.at(S2, *pos(SHAPES, "enum Shape", 5)))["contents"]["value"]
    check(label + "hover: an ADT enum lists each variant with its payload",
          "Circle { r: f64 }" in hv and "Rect { w: f64, h: f64 }" in hv and "Empty" in hv, hv)
    hv = c.request("textDocument/hover", c.at(S2, *pos(SHAPES, "union Bits", 6)))["contents"]["value"]
    check(label + "hover: a union lists its members and its layout",
          "var as_u32: u32" in hv and "var as_f32: f32" in hv and "size 4 bytes, align 4" in hv, hv)
    hv = c.request("textDocument/hover", c.at(S2, *pos(SHAPES, "Mid,")))["contents"]["value"]
    check(label + "hover: a variant shows its enum and value", "(variant) Level::Mid = 2" in hv, hv)
    hv = c.request("textDocument/hover", c.at(S2, *pos(SHAPES, "Rect {")))["contents"]["value"]
    check(label + "hover: an ADT variant shows its payload", "(variant) Shape::Rect { w: f64, h: f64 }" in hv, hv)
    st = {(x[2], frozenset(x[4])) for x in tokens(c, S2, SHAPES) if x[0] == pos(SHAPES, "b.doubled()")[0]}
    check(label + "tokens: an extension method call is marked", any(w == "doubled" and "extension" in m for w, m in st), st)
    im = c.request("textDocument/implementation", c.at(S2, *pos(SHAPES, "fn label", 3)))
    check(label + "implementation: a single method", im and [x["range"]["start"]["line"] for x in im] == [pos(SHAPES, "fn label", 0, 1)[0]], im)
    c.notify("textDocument/didClose", {"textDocument": {"uri": c.uri(S2)}})

    # --- token deltas: the same tokens again is an empty edit list
    full = c.request("textDocument/semanticTokens/full", {"textDocument": {"uri": c.uri(M)}})
    check(label + "semantic tokens: a result id", "resultId" in full, full.keys())
    dl = c.request("textDocument/semanticTokens/full/delta", {"textDocument": {"uri": c.uri(M)}, "previousResultId": full.get("resultId", "")})
    check(label + "semantic tokens: delta of no change is empty", dl.get("edits") == [], dl)
    grown = src.replace("    var t = tier(n)", "    var t = tier(n)\n    var t2 = tier(t)")
    c.change(M, 50, grown)
    dl2 = c.request("textDocument/semanticTokens/full/delta", {"textDocument": {"uri": c.uri(M)}, "previousResultId": dl.get("resultId", "")})
    ed = dl2.get("edits") or []
    applied = list(full["data"])
    for e in ed:
        applied[e["start"]:e["start"] + e["deleteCount"]] = e.get("data", [])
    again = c.request("textDocument/semanticTokens/full", {"textDocument": {"uri": c.uri(M)}})
    check(label + "semantic tokens: applying the delta gives the full result", len(ed) == 1 and applied == again["data"] and len(ed[0]["data"]) < len(again["data"]), (len(ed), len(applied), len(again["data"])))
    c.change(M, 51, src)
    tokens(c, M, src)

    # --- signature help for a function no file has used yet, from its text
    unused = src.replace("    var t = tier(n)", "    var t = tier(n)\n    unused_so_far(")
    c.change(M, 52, unused)
    sh2 = c.request("textDocument/signatureHelp", c.at(M, pos(unused, "unused_so_far(")[0], pos(unused, "unused_so_far(")[1] + 14))
    check(label + "signature help: a function nothing uses yet", sh2 and sh2["signatures"][0]["label"] == "fn unused_so_far(first: i32, second: string) -> i32" and len(sh2["signatures"][0]["parameters"]) == 2, sh2)
    c.change(M, 53, src)

    # --- on-type formatting: a `}` goes to its opener's column
    ot = src.replace("    return v\n}", "    return v\n        }")
    c.change(M, 54, ot)
    ol, oc = pos(ot, "        }")
    fe = c.request("textDocument/onTypeFormatting", {"textDocument": {"uri": c.uri(M)}, "position": {"line": ol, "character": oc + 9}, "ch": "}", "options": {"tabSize": 4, "insertSpaces": True}})
    check(label + "on-type formatting: closing brace", fe and fe[0]["newText"] == "" and fe[0]["range"]["end"]["character"] == 8, fe)
    c.change(M, 55, src)
    tokens(c, M, src)

    # --- diagnostics from the unsaved buffer, and the fix-it as a code action
    edited = src.replace("var n = clamp(c.norm1())", "var n = clamp(c.norm1() as i32)")
    c.change(M, 2, edited)
    c.settle()
    ds = c.diagnostics(M) or []
    check(label + "diagnostics: from the unsaved buffer", [x["code"] for x in ds] == ["SC031W"], ds)
    if ds:
        acts = c.request("textDocument/codeAction", {"textDocument": {"uri": c.uri(M)}, "range": ds[0]["range"], "context": {"diagnostics": ds}})
        ed = acts and list(acts[0]["edit"]["changes"].values())[0][0]
        check(label + "code action: fix-it edit", bool(acts) and acts[0]["title"] == "remove the cast" and ed["newText"] == "", acts)

    # --- an unsaved edit in an IMPORTED file reaches its importer
    S = "src/shapes.k"
    c.change(M, 3, src)
    c.open(S, SHAPES.replace("pub fn norm1(const self) -> i32", "pub fn norm9(const self) -> i32"))
    c.settle()
    ds = c.diagnostics(M) or []
    check(label + "overlay: importer sees the imported buffer", any(x["code"] == "R025E" for x in ds), ds)
    c.change(S, 2, SHAPES)
    c.settle()
    check(label + "overlay: and recovers", not c.diagnostics(M), c.diagnostics(M))

    # --- a buffer that stops parsing keeps its last good index
    broken = src.replace("var t = tier(n)", "var t = tier(n")
    c.change(M, 4, broken)
    c.settle()
    r = c.request("textDocument/semanticTokens/full", {"textDocument": {"uri": c.uri(M)}}, raw=True)
    lx = decode(r["data"], broken) if isinstance(r, dict) and "data" in r else []
    bl = pos(broken, "var t = tier(n")[0]
    check(label + "syntax error: tokens are the current text's: keywords at their places, and on the broken line no names "
          "(the lines the edit left alone keep the last good index's colours, section 9)",
          lx and all((w in KEYWORDS) or ("defaultLibrary" in ms) for _, _, w, ty, ms in lx if ty == "keyword") and {"fn", "var", "return"} <= {w for _, _, w, _, _ in lx}
          and not any(ty in ("function", "variable", "method", "class") for l, _, _, ty, _ in lx if l == bl), r)
    check(label + "syntax error: reported", any(x["severity"] == 1 for x in c.diagnostics(M) or []), c.diagnostics(M))
    ih2 = c.request("textDocument/inlayHint", {"textDocument": {"uri": c.uri(M)}, "range": {}}, raw=True)
    check(label + "syntax error: no stale inlay hint is sent for the broken line (the other lines keep theirs)",
          (isinstance(ih2, dict) and "__error__" in ih2) or (isinstance(ih2, list) and not any(h["position"]["line"] == bl for h in ih2)), ih2)
    h = c.request("textDocument/hover", c.at(M, *pos(broken, "tier(n")))
    check(label + "syntax error: hover on the broken line gives nothing rather than a stale answer", h is None, h)
    h = c.request("textDocument/hover", c.at(M, *pos(broken, "describe(n)")))
    check(label + "syntax error: hover on an untouched line still answers", h and "fn describe(v: i32)" in h["contents"]["value"], h)
    c.change(M, 5, src)
    t = tokens(c, M, src)
    check(label + "syntax error: tokens return once it parses again", len(t) > 20, len(t))

    # --- completion
    l, _ = pos(src, "return 0", 0, 0)
    lines = src.split("\n")
    def complete(text_line, ch, version):
        c.change(M, version, "\n".join(lines[:l] + [text_line] + lines[l:]))
        return c.request("textDocument/completion", c.at(M, l, ch))["items"]
    it = complete("    c.", 6, 6)
    check(label + "completion: members", {i["label"] for i in it} == {"x", "y", "norm1"}, it)
    c.pump(0.3)   # the notification follows the answer
    how = [n["params"]["how"] for n in c.notes if n["method"] == "$/kals/completed"]
    check(label + "completion: answered from the index, no compile and no worker", how and how[-1] == "index", how)
    it = complete("    c.no", 8, 7)
    check(label + "completion: members with a prefix typed", "norm1" in {i["label"] for i in it}, it)
    it = complete("    io::", 8, 8)
    check(label + "completion: module contents", "println" in {i["label"] for i in it} and "write_line_" not in {i["label"] for i in it}, it)
    it = complete("    Color::", 11, 9)
    check(label + "completion: enum variants", {"Red", "Green", "Blue"} <= {i["label"] for i in it}, it)
    it = complete("    cl", 6, 10)
    names = [i["label"] for i in it]
    check(label + "completion: scope", all(n in names for n in ("clamp", "c", "col", "LIMIT", "Point", "describe", "return")), names[:40])
    check(label + "completion: locals first", names.index("col") < names.index("Point"), names[:20])
    check(label + "completion: items say what they replace", all("textEdit" in i for i in it), it[:2])
    it = complete("    __builtin_", 14, 11)
    names = [i["label"] for i in it]
    check(label + "completion: __builtin_ names", all(n in names for n in ("__builtin_is_same", "__builtin_copy", "__builtin_expect")), names[:40])
    it = complete("    __", 6, 12)
    names = [i["label"] for i in it]
    check(label + "completion: __ offers __builtin_ names, and no other library-private name",
          "__builtin_is_same" in names
          and not any(i["label"].startswith("_") and not i["label"].startswith("__builtin_")
                      and not i["label"].endswith("!")  # the compiler's own macros, __line__! and the rest
                      and not i.get("detail", "").startswith("clang builtin") for i in it), names[:40])
    line = "    var p = __builtin_al"
    it = complete(line, len(line), 13)
    by_name = {i["label"]: i for i in it}
    check(label + "completion: a clang builtin no Kairo file declares, from clang's own table",
          "__builtin_alloca" in by_name and by_name["__builtin_alloca"].get("detail", "").startswith("clang builtin"), names[:40])
    it = complete("    desc", 8, 60)
    d1 = next((i for i in it if i["label"] == "describe"), None)
    check(label + "completion: documentation is not in the list", d1 is not None and "documentation" not in d1, d1)
    if d1:
        rs = c.request("completionItem/resolve", d1)
        check(label + "completion: resolve adds the documentation", rs and "Describes" in rs.get("documentation", {}).get("value", "") and rs["label"] == "describe", rs)

    # inside an f-string's interpolation: completion, and code colours
    it = complete('    io::println(f"p {c.} and {n + 1} {describe(n)}")', 23, 11)
    check(label + "completion: inside an f-string", {i["label"] for i in it} == {"x", "y", "norm1"}, it)
    c.pump(0.3)
    how = [n["params"]["how"] for n in c.notes if n["method"] == "$/kals/completed"]
    check(label + "completion: every one of them from the index", len(how) >= 6 and set(how) == {"index"}, how)
    fs = "\n".join(lines[:l] + ['    io::println(f"p {c.norm1()} and {n + 1} {describe(n)}")'] + lines[l:])
    c.change(M, 12, fs)
    ft = [x for x in tokens(c, M, fs) if x[0] == l]
    kinds = {(w, ty) for _, _, w, ty, _ in ft}
    check(label + "f-string: names inside are code", ("c", "variable") in kinds and ("norm1", "method") in kinds and ("describe", "function") in kinds, ft)
    check(label + "f-string: numbers and operators", ("1", "number") in kinds and ("+", "operator") in kinds, ft)
    check(label + "f-string: the text is still a string", any(ty == "string" and "and" in w for w, ty in kinds), ft)
    check(label + "f-string: overload mark survives", any(w == "describe" and "overloaded" in m for _, _, w, _, m in ft), ft)

    # imports: path segments from the search roots, then a file's names
    def imp(text_line, ch, version):
        c.change(M, version, text_line + "\n" + src)
        return [i["label"] for i in c.request("textDocument/completion", c.at(M, 0, ch))["items"]]
    names = imp("import ", 7, 13)
    check(label + "import completion: roots", "shapes" in names and "std" in names, names)
    names = imp("import std::", 12, 14)
    check(label + "import completion: a library's modules", "io" in names and "module" not in names, names)
    names = imp("import shapes::", 15, 15)
    check(label + "import completion: a file's declarations", {"Point", "describe", "tier", "Color"} <= set(names), names)
    names = imp("import shapes::{Point, ", 23, 16)
    check(label + "import completion: inside braces", "describe" in names and "std" not in names, names)
    c.change(M, 17, src)

    # --- formatting is kfmt's
    f = c.request("textDocument/formatting", {"textDocument": {"uri": c.uri(M)}, "options": {"tabSize": 4, "insertSpaces": True}})
    check(label + "formatting: a minimal edit, not the whole file", isinstance(f, list) and (not f or len(f[0]["newText"]) < len(src)), f)
    rf = c.request("textDocument/rangeFormatting", {"textDocument": {"uri": c.uri(M)}, "range": {"start": {"line": 0, "character": 0}, "end": {"line": 2, "character": 0}}, "options": {"tabSize": 4, "insertSpaces": True}})
    check(label + "range formatting: nothing outside the range", rf == [] or all(e["range"]["end"]["line"] <= 3 for e in rf), rf)

    # --- cancellation: a parked request is answered "cancelled"
    # A file nothing has analysed yet: its first request always waits, so
    # the cancel reaches a request that is still parked.
    open(os.path.join(root, "src", "scratch.k"), "w").write("fn lonely() -> i32 { return 1 }\n")
    c.open("src/scratch.k")
    c.id += 1
    cid = c.id
    c.send({"jsonrpc": "2.0", "id": cid, "method": "textDocument/hover", "params": c.at("src/scratch.k", 0, 4)})
    c.notify("$/cancelRequest", {"id": cid})
    got = None
    end = time.time() + 20
    while time.time() < end and got is None:
        try:
            m = c.q.get(timeout=0.1)
        except Exception:
            continue
        if m and m.get("id") == cid:
            got = m
        elif m and "method" in m:
            c.notes.append(m)
    check(label + "cancellation: a waiting request is cancelled, not computed", got is not None and got.get("error", {}).get("code") == -32800, got)
    c.notify("textDocument/didClose", {"textDocument": {"uri": c.uri("src/scratch.k")}})
    os.remove(os.path.join(root, "src", "scratch.k"))
    c.change(M, 91, src)
    tokens(c, M, src)
    check(label + "log: the client is told what the server is doing", any(n["method"] == "window/logMessage" and "kals started" in n["params"]["message"] for n in c.notes), [n["method"] for n in c.notes][:6])

    check(label + "clean shutdown", c.stop() == 0, c.stderr[-5:])


def stale_index(exe, root):
    """One syntax error must not blank hover and jump in the whole
    file. While it stays broken the last good index answers on the lines the
    edit did not touch, above it as they were and below it moved by the
    lines the edit added; on the broken line, and for a target in it, there
    is no answer; once it parses again every answer is exact."""
    c = Client(exe, root)
    c.start()
    M = "src/main.k"
    src = c.open(M)
    c.settle()
    line = lambda text, needle, nth=0: pos(text, needle, 0, nth)[0]
    hov = lambda text, needle, off=0, nth=0: c.request("textDocument/hover", c.at(M, *pos(text, needle, off, nth)))
    dfn = lambda text, needle, off=0, nth=0: c.request("textDocument/definition", c.at(M, *pos(text, needle, off, nth)))

    # One line becomes two broken ones: everything below moves down by one.
    broken = src.replace("    var c = a + b\n", "    var c = a + + ;\n    var junk = ) ;\n")
    assert broken.count("\n") == src.count("\n") + 1
    c.change(M, 2, broken)
    c.settle()
    check("stale index: the buffer does not parse", any(x["severity"] == 1 for x in c.diagnostics(M) or []), c.diagnostics(M))

    h = hov(broken, "LIMIT {", 0)
    check("stale index: hover above the edit answers, on its line",
          h and "LIMIT" in h["contents"]["value"] and h["range"]["start"]["line"] == line(broken, "if v > LIMIT"), h)
    d = dfn(broken, "LIMIT {", 0)
    check("stale index: definition above the edit answers", d and d["range"]["start"]["line"] == line(broken, "const LIMIT"), d)

    h = hov(broken, "clamp(c")
    check("stale index: hover below the edit answers, on the moved line",
          h and "fn clamp" in h["contents"]["value"] and h["range"]["start"]["line"] == line(broken, "clamp(c") == line(src, "clamp(c") + 1, h)
    d = dfn(broken, "clamp(c")
    check("stale index: definition below the edit, of a target above it", d and d["range"]["start"]["line"] == line(broken, "fn clamp"), d)
    d = dfn(broken, "describe(n)", 9)
    check("stale index: definition below the edit, of a target below it, at the target's current line",
          d and d["range"]["start"]["line"] == line(broken, "var n") == line(src, "var n") + 1, d)
    d = dfn(broken, "c.norm1", 0)
    check("stale index: no definition for a target on the broken line", d is None, d)

    h = hov(broken, "var c", 4)
    check("stale index: hover on the broken line gives nothing", h is None, h)
    d = dfn(broken, "a + +", 0)
    check("stale index: definition on the broken line gives nothing", d is None, d)

    bl = broken.split("\n")
    hl = c.request("textDocument/documentHighlight", c.at(M, *pos(broken, "describe(n)", 9)))
    check("stale index: highlights below the edit, every one on the current text",
          isinstance(hl, list) and len(hl) == 3 and all(bl[x["range"]["start"]["line"]][x["range"]["start"]["character"]:x["range"]["end"]["character"]] == "n" for x in hl), hl)
    refs = c.request("textDocument/references", dict(c.at(M, *pos(broken, "describe(n)", 9)), context={"includeDeclaration": True}))
    check("stale index: references below the edit, on the current text",
          isinstance(refs, list) and len(refs) == 3 and all(bl[x["range"]["start"]["line"]][x["range"]["start"]["character"]:x["range"]["end"]["character"]] == "n" for x in refs), refs)
    pr = c.request("textDocument/prepareRename", c.at(M, *pos(broken, "clamp(c")))
    check("stale index: rename still refuses (its edits would miss the changed lines)", pr is None, pr)

    # Fixed: exact again, at the original lines.
    c.change(M, 3, src)
    c.settle()
    d = dfn(src, "describe(n)", 9)
    check("stale index: fixed, definitions are exact again", d and d["range"]["start"]["line"] == line(src, "var n"), d)
    d = dfn(src, "c.norm1", 0)
    check("stale index: fixed, the once-broken target answers again", d and d["range"]["start"]["line"] == line(src, "var c"), d)
    h = hov(src, "var c", 4)
    check("stale index: fixed, hover on the once-broken line answers", h and "var c: Point" in h["contents"]["value"], h)
    check("stale index: clean shutdown", c.stop() == 0)


BROKEN_UTIL = """pub fn helper(v: i32) -> i32 {
    return v + 1
}
"""

BROKEN_OTHER = """import util::helper

pub fn other(v: i32) -> i32 {
    return helper(v) * 2
}
"""

BROKEN_FILE = """import util::helper

pub fn above(v: i32) -> i32 {
    return helper(v)
}

pub fn poisoned(v: i32) -> i32 {
    var w = v + ;
    return w
}

pub fn below(v: i32) -> i32 {
    return above(v) + 1
}
"""

BROKEN_MAIN = """import broken::{
    above,
    below,
}
import other::other

fn main() -> i32 {
    return above(1) + below(2) + other(3)
}
"""


def broken_from_start(exe, base):
    """Case B: a graph with a file that was broken before the server
    ever indexed it. Its errors are all inside one function body that kept
    them (the body ends at its own `}`), so the file is checked without that
    body: hover, definition and full semantic tokens answer on the healthy
    declarations above and below it, nothing answers inside it, and the
    files that import it (and the rest of the graph) answer as usual."""
    root = os.path.join(base, "broken")
    os.makedirs(os.path.join(root, "src"))
    for name, text in (("util", BROKEN_UTIL), ("other", BROKEN_OTHER), ("broken", BROKEN_FILE), ("main", BROKEN_MAIN)):
        open(os.path.join(root, "src", name + ".k"), "w").write(text)
    open(os.path.join(root, "kairo_compile.json"), "w").write(
        '{ "version": 1, "entries": [ { "entry": "src/main.k", "args": ["-I", "src"] } ] }\n')
    c = Client(exe, root)
    c.start()
    B, O, M = "src/broken.k", "src/other.k", "src/main.k"
    broken = c.open(B)
    other = c.open(O)
    main = c.open(M)
    c.settle()
    hov = lambda rel, text, needle, off=0: c.request("textDocument/hover", c.at(rel, *pos(text, needle, off)))
    dfn = lambda rel, text, needle, off=0: c.request("textDocument/definition", c.at(rel, *pos(text, needle, off)))
    check("broken from the start: the syntax error is reported", any(x["severity"] == 1 for x in c.diagnostics(B) or []), c.diagnostics(B))

    h = hov(O, other, "helper(v)")
    check("broken from the start: a sibling of the broken file answers hover", h and "fn helper" in h["contents"]["value"], h)
    d = dfn(O, other, "helper(v)")
    check("broken from the start: a sibling jumps into the broken file's import",
          d and d["uri"].endswith("/util.k") and d["range"]["start"]["line"] == 0, d)
    t = {(l, col): ty for l, col, w, ty, m in tokens(c, O, other)}
    check("broken from the start: the sibling's semantic tokens are the full ones",
          t.get(pos(other, "helper(v)")) == "function" and t.get(pos(other, "v) * 2")) == "parameter", t)

    h = hov(B, broken, "helper(v)")
    check("broken from the start: hover answers above the error, in the broken file", h and "fn helper" in h["contents"]["value"], h)
    d = dfn(B, broken, "above(v)")
    check("broken from the start: definition answers below the error, in the broken file",
          d and d["uri"].endswith("/broken.k") and d["range"]["start"]["line"] == pos(broken, "fn above")[0], d)
    h = hov(B, broken, "w = v", 0)
    check("broken from the start: nothing answers inside the broken body", h is None, h)
    h = hov(B, broken, "return w", 7)
    check("broken from the start: nor on a use inside it", h is None, h)
    t = {(l, col): ty for l, col, w, ty, m in tokens(c, B, broken)}
    check("broken from the start: the broken file's healthy parts have the full semantic tokens",
          t.get(pos(broken, "helper(v)")) == "function" and t.get(pos(broken, "above(v)")) == "function"
          and t.get(pos(broken, "fn poisoned")) == "keyword", t)

    h = hov(M, main, "other(3)")
    check("broken from the start: an importer of the broken file answers hover", h and "fn other" in h["contents"]["value"], h)
    d = dfn(M, main, "below(2)")
    check("broken from the start: an importer jumps into the broken file",
          d and d["uri"].endswith("/broken.k") and d["range"]["start"]["line"] == pos(broken, "fn below")[0], d)

    pr = c.request("textDocument/prepareRename", c.at(O, *pos(other, "helper(v)")))
    check("broken from the start: rename refuses while the index lacks the broken body's uses", pr is None, pr)

    # Broken another way, a line further down: the errors shown are of THIS
    # text. (A live worker keeps the text it first read, broken as it was,
    # and cannot re-check the file in place: what its copy holds is then
    # the kept text's diagnostics, which are not an answer about this one.)
    moved = "// a line above\n" + broken.replace("var w = v + ;", "var w = v + + ;")
    c.change(B, 2, moved)
    c.settle()
    c.pump(0.5)
    es = [x["range"]["start"]["line"] for x in c.diagnostics(B) or [] if x["severity"] == 1 and str(x.get("code", "")).startswith("S")]
    check("broken from the start: broken another way, the syntax errors are at their lines in this text",
          es and all(l == pos(moved, "var w = v + + ;")[0] for l in es), (es, c.diagnostics(B)))

    # Fixed, then broken again in the same body: the complete index of the
    # fixed text stays (a partial one would erase the body's answers), and
    # the untouched line of the body answers from it (case A).
    fixed = broken.replace("var w = v + ;", "var w = v + 1")
    c.change(B, 3, fixed)
    c.settle()
    h = hov(B, fixed, "return w", 7)
    check("broken from the start: fixed, the body answers", h and "w: i32" in h["contents"]["value"], h)
    c.change(B, 4, broken)
    c.settle()
    h = hov(B, broken, "return w", 7)
    check("broken from the start: broken again, the last complete index still answers in the body",
          h and "w: i32" in h["contents"]["value"], h)
    check("broken from the start: clean shutdown", c.stop() == 0)


def broken_unchecked(exe, base):
    """Case B, a file whose error is NOT kept inside a body (the `(`
    left open runs the body past its own `}`): it and its importers are
    unchecked and answer nothing, the broken buffer keeps its syntax pass's
    colours, the rest of the graph answers, and rename refuses."""
    root = os.path.join(base, "unchecked")
    os.makedirs(os.path.join(root, "src"))
    bad = BROKEN_FILE.replace("var w = v + ;", "var w = (v + ;")
    for name, text in (("util", BROKEN_UTIL), ("other", BROKEN_OTHER), ("broken", bad), ("main", BROKEN_MAIN)):
        open(os.path.join(root, "src", name + ".k"), "w").write(text)
    open(os.path.join(root, "kairo_compile.json"), "w").write(
        '{ "version": 1, "entries": [ { "entry": "src/main.k", "args": ["-I", "src"] } ] }\n')
    c = Client(exe, root)
    c.start()
    B, O, M = "src/broken.k", "src/other.k", "src/main.k"
    broken = c.open(B)
    other = c.open(O)
    main = c.open(M)
    c.settle()
    h = c.request("textDocument/hover", c.at(O, *pos(other, "helper(v)")))
    check("unchecked: a sibling of the broken file answers hover", h and "fn helper" in h["contents"]["value"], h)
    h = c.request("textDocument/hover", c.at(B, *pos(broken, "helper(v)")))
    check("unchecked: the broken file answers nothing", h is None, h)
    lex = {ty for l, col, w, ty, m in tokens(c, B, broken)}
    check("unchecked: the broken file keeps its syntax pass's colours", "keyword" in lex, lex)
    h = c.request("textDocument/hover", c.at(M, *pos(main, "other(3)")))
    check("unchecked: an importer of the broken file answers nothing", h is None, h)
    pr = c.request("textDocument/prepareRename", c.at(O, *pos(other, "helper(v)")))
    check("unchecked: rename refuses", pr is None, pr)
    check("unchecked: clean shutdown", c.stop() == 0)



def half_typed_line(exe, base):
    """`var w = v +` with the body's `}` on the next line, the most
    common half-typed line. The failed operand leaves the `}` for the body,
    so the body closes on its own brace and keeps its error: the file is
    checked without that body (partial, not unchecked). Hover answers on the
    healthy function below the half-typed line and in the importer."""
    root = os.path.join(base, "half_typed")
    os.makedirs(os.path.join(root, "src"))
    bad = BROKEN_FILE.replace("var w = v + ;\n    return w\n", "var w = v +\n")
    for name, text in (("util", BROKEN_UTIL), ("other", BROKEN_OTHER), ("broken", bad), ("main", BROKEN_MAIN)):
        open(os.path.join(root, "src", name + ".k"), "w").write(text)
    open(os.path.join(root, "kairo_compile.json"), "w").write(
        '{ "version": 1, "entries": [ { "entry": "src/main.k", "args": ["-I", "src"] } ] }\n')
    c = Client(exe, root)
    c.start()
    B, M = "src/broken.k", "src/main.k"
    broken = c.open(B)
    main = c.open(M)
    c.settle()
    errs = [x for x in c.diagnostics(B) or [] if x["severity"] == 1]
    check("half-typed line: one syntax error, on the line after it", len(errs) == 1
          and errs[0]["range"]["start"]["line"] == pos(bad, "var w = v +")[0] + 1, errs)
    h = c.request("textDocument/hover", c.at(B, *pos(bad, "above(v) + 1")))
    check("half-typed line: hover answers on the healthy function below it", h and "fn above" in h["contents"]["value"], h)
    h = c.request("textDocument/hover", c.at(M, *pos(main, "below(2)")))
    check("half-typed line: an importer of the file answers hover", h and "fn below" in h["contents"]["value"], h)
    check("half-typed line: clean shutdown", c.stop() == 0)

FFI_H = """#pragma once
int p874_twice(int v);
"""

FFI_K = """ffi "c" import "p874.h"
ffi "c++" import "cstdio"

fn main() -> i32 {
    return 0
}
"""


def import_links(exe, root):
    """An ffi header string links to the header clang resolved, and
    go-to-definition on it opens that file, like clangd on an `#include`;
    definition on an import's module path opens the module it names."""
    H, F, M = "src/p874.h", "src/p874.k", "src/main.k"
    open(os.path.join(root, H), "w").write(FFI_H)
    open(os.path.join(root, F), "w").write(FFI_K)
    c = Client(exe, root)
    c.start()
    try:
        c.open(F, FFI_K)
        c.settle()
        links = c.request("textDocument/documentLink", {"textDocument": {"uri": c.uri(F)}}) or []
        by_line = {x["range"]["start"]["line"]: x for x in links}
        mine = by_line.get(0, {})
        check("import links: an ffi header string links to the header beside it",
              mine.get("target", "").endswith("/src/p874.h") and mine["range"]["start"]["character"] == FFI_K.index('"p874.h"'), links)
        std = by_line.get(1, {})
        check("import links: a system header string links to the header clang found",
              std.get("target", "").endswith("/cstdio") and os.path.isfile(urllib.parse.unquote(std["target"][len("file://"):])), links)
        d = c.request("textDocument/definition", c.at(F, 0, FFI_K.index("p874.h")))
        check("import links: definition on an ffi header string opens the header", d and d["uri"].endswith("/src/p874.h") and d["range"]["start"] == {"line": 0, "character": 0}, d)
        src = c.open(M)
        c.settle()
        d = c.request("textDocument/definition", c.at(M, *pos(src, "shapes::{", 2)))
        check("import links: definition on an import's module path opens the module", d and d["uri"].endswith("/src/shapes.k") and d["range"]["start"] == {"line": 0, "character": 0}, d)
        check("import links: clean shutdown", c.stop() == 0)
    finally:
        os.remove(os.path.join(root, H))
        os.remove(os.path.join(root, F))


def crash(exe, root):
    """A worker that dies must cost one stale answer, not the server."""
    c = Client(exe, root, env={"KAIRO_DEBUG_FORCE_ICE": "1"})
    c.start()
    M = "src/main.k"
    src = c.open(M)
    good = tokens(c, M, src)
    bad = src.replace("var col = Color::Green", 'var col: i32 = "no"')   # an error makes the hook fire
    c.change(M, 2, bad)
    r = c.request("textDocument/semanticTokens/full", {"textDocument": {"uri": c.uri(M)}}, raw=True, timeout=90)
    check("crash: the server stays up and does not send stale tokens", len(good) > 20 and isinstance(r, dict) and r.get("__error__", {}).get("code") == -32801, (len(good), str(r)[:200]))
    # A crashing compiler symbolizes its own stack before it exits, which
    # takes seconds; the request above was answered (stale) before that.
    end = time.time() + 60
    while time.time() < end and not any(n["method"] == "window/logMessage" for n in c.notes):
        c.pump(0.2)
    check("crash: it is reported", any(n["method"] == "window/logMessage" for n in c.notes), [n["method"] for n in c.notes])
    c.change(M, 3, src)
    c.settle()
    h = c.request("textDocument/hover", c.at(M, *pos(src, "describe(n)")))
    check("crash: and recovers on the next good run", h and "fn describe" in h["contents"]["value"], h)
    check("crash: clean shutdown", c.stop() == 0)


def fnv1a(text):
    h = 14695981039346656037
    for b in text.encode():
        h = ((h ^ b) * 1099511628211) & 0xFFFFFFFFFFFFFFFF
    return str(h)


def lsp_index(text, line, ch):
    """(line, UTF-16 character) -> index into the str, clamped as the server
    clamps: to the line's content, a CR before the LF excluded."""
    lines = text.split("\n")
    if line >= len(lines):
        return len(text)
    start = sum(len(l) + 1 for l in lines[:line])
    content = lines[line][:-1] if lines[line].endswith("\r") and line + 1 < len(lines) else lines[line]
    units, i = 0, 0
    while i < len(content) and units < ch:
        units += 2 if ord(content[i]) > 0xFFFF else 1
        i += 1
    return start + i


def lsp_pos(text, index):
    """index into the str -> (line, UTF-16 character)."""
    before = text[:index]
    line = before.count("\n")
    col = before[before.rfind("\n") + 1:]
    return line, sum(2 if ord(ch) > 0xFFFF else 1 for ch in col)


def edits(exe, root):
    """Incremental didChange: the server's text must equal a reference copy
    after every kind of edit, compared by hash through `$/kals/text`."""
    import random
    c = Client(exe, root)
    c.start()
    E = "src/edit.k"
    text = "fn f() -> i32 {\n    return 1\n}\n"
    open(os.path.join(root, E), "w").write(text)
    c.open(E, text)
    ver = [1]

    def apply(changes):
        nonlocal text
        cc = []
        for (sl, sc, el, ec, new) in changes:
            a, b = lsp_index(text, sl, sc), lsp_index(text, el, ec)
            text = text[:a] + new + text[b:]
            cc.append({"range": {"start": {"line": sl, "character": sc}, "end": {"line": el, "character": ec}}, "text": new})
        ver[0] += 1
        c.notify("textDocument/didChange", {"textDocument": {"uri": c.uri(E), "version": ver[0]}, "contentChanges": cc})

    def same(name):
        r = c.request("$/kals/text", {"textDocument": {"uri": c.uri(E)}})
        check("edits: " + name, r and r["hash"] == fnv1a(text) and r["size"] == len(text.encode()) and r["lines"] == text.count("\n") + 1, (r, len(text.encode()), text[:80]))

    apply([(1, 4, 1, 4, "var x = 2\n    ")]); same("insert")
    apply([(1, 4, 2, 4, "")]); same("delete")
    apply([(0, 3, 2, 1, "g() -> i32 {\n    a\n    b\n}")]); same("multi-line replace")
    apply([(0, 0, 0, 0, "// head\n")]); same("edit at the start")
    n = text.count("\n")
    apply([(n, 0, n, 0, "// tail")]); same("edit at the end")
    apply([(0, 0, 0, 0, "// crlf\r\nfn h() {\r\n}\r\n")]); same("CRLF lines")
    apply([(1, 6, 1, 6, "é中😀")]); same("non-ASCII inserted")
    l, ch = lsp_pos(text, text.index("😀") + 1)
    apply([(l, ch, l, ch, "Z")]); same("a UTF-16 column after a surrogate pair")
    alphabet = ["a", "b", " ", "\n", "é", "中", "😀", "\r\n", "{", "}", "xyz"]
    rnd = random.Random(1234)
    for k in range(1000):
        a = rnd.randrange(0, len(text) + 1)
        b = min(len(text), a + rnd.choice([0, 0, 1, 2, 5, 20]))
        # never split a CRLF: the server's line table keeps the CR with its line
        if 0 < a < len(text) and text[a - 1] == "\r" and text[a] == "\n":
            a -= 1
        if 0 < b < len(text) and text[b - 1] == "\r" and text[b] == "\n":
            b += 1
        new = "".join(rnd.choice(alphabet) for _ in range(rnd.randrange(0, 4)))
        sl, sc = lsp_pos(text, a)
        el, ec = lsp_pos(text, b)
        apply([(sl, sc, el, ec, new)])
        if k % 250 == 249:
            same(f"random edits ({k + 1})")
    # Past the initial gap (4 KB of bytes, 256 line slots): both grow, and
    # edits far apart move the gaps a long way.
    big = "".join(f"line {i} é中😀\r\n" if i % 3 == 0 else f"    var v{i} = {i}\n" for i in range(600))
    l, ch = lsp_pos(text, len(text) // 2)
    apply([(l, ch, l, ch, big)]); same("a 13 KB, 600-line insert grows both gaps")
    for k in range(300):
        a = rnd.randrange(0, len(text) + 1)
        b = min(len(text), a + rnd.choice([0, 1, 30, 400]))
        if 0 < a < len(text) and text[a - 1] == "\r" and text[a] == "\n":
            a -= 1
        if 0 < b < len(text) and text[b - 1] == "\r" and text[b] == "\n":
            b += 1
        new = rnd.choice(["", "x", "\n", big[:rnd.randrange(0, 3000)]])
        sl, sc = lsp_pos(text, a)
        el, ec = lsp_pos(text, b)
        apply([(sl, sc, el, ec, new)])
    same("300 edits far apart on a large buffer")
    n = text.count("\n")
    apply([(0, 0, n, 0, "")]); same("deleting nearly all of it")
    # several changes in one notification, applied in order
    apply([(0, 0, 0, 0, "A\n"), (0, 1, 0, 1, "B"), (1, 0, 1, 0, "C")]); same("several changes in one message")
    fr = c.request("textDocument/foldingRange", {"textDocument": {"uri": c.uri(E)}})
    check("edits: a text request reads the edited text", isinstance(fr, list), fr)
    c.notify("textDocument/didClose", {"textDocument": {"uri": c.uri(E)}})
    os.remove(os.path.join(root, E))
    check("edits: clean shutdown", c.stop() == 0)


MLIB = """pub macro seven!() { 7 }
pub macro hello!() { "hi" }
"""

MACROS = """import self::mlib

macro double!(x) {
    x + x
}

macro twice!(s) {
    var a1 = s
    var a2 = s
}

macro quad!(y) {
    double!(y) * 2
}

fn main() -> i32 {
    var a = double!(5)
    twice!(a)
    var s = mlib::hello!()
    var q = quad!(mlib::seven!())
    return a
}
"""

# a re-export chain for completion: mre_wild.k re-exports every macro of
# mre_base.k, mre_named.k the one it names
MRE_BASE = """pub macro mre_deep!() { 1 }
pub macro mre_left!() { 2 }
"""
MRE_WILD = "pub import self::mre_base::*\n"
MRE_NAMED = "pub import self::mre_base::mre_deep!\n"

# (the import, what completion offers bare, what it must not, the check);
# the compiler expands exactly the first set, bare
MRE_CASES = (
    ("import self::mre_wild::*", {"mre_deep!", "mre_left!"}, set(),
     "macro: completion through `import self::mre_wild::*` offers what it re-exports"),
    ("import self::mre_named::*", {"mre_deep!"}, {"mre_left!"},
     "macro: completion through `import self::mre_named::*` offers what it re-exports, and not what it leaves out"),
    ("import self::mre_base::mre_deep!", {"mre_deep!"}, {"mre_left!"},
     "macro: completion through a named macro import offers that macro alone"),
    ("import self::mre_base", set(), {"mre_deep!", "mre_left!"},
     "macro: completion through a module import offers none of its macros bare (R013E)"),
)


def mre_use(imp):
    return f"{imp}\n\nfn main() -> i32 {{\n    return 0\n}}\n"


def macros(exe, root):
    c = Client(exe, root)
    c.start()
    X = "src/macros.k"
    open(os.path.join(root, "src", "mlib.k"), "w").write(MLIB)
    open(os.path.join(root, X), "w").write(MACROS)
    c.open(X, MACROS)
    h = c.request("textDocument/hover", c.at(X, *pos(MACROS, "double!(5)", 2)))
    v = (h or {}).get("contents", {}).get("value", "")
    check("macro: hover shows the expansion", "Expands to" in v and "```kairo\n5 + 5\n```" in v, h)
    h2 = c.request("textDocument/hover", c.at(X, *pos(MACROS, "twice!(a)", 1)))
    v2 = (h2 or {}).get("contents", {}).get("value", "")
    check("macro: a multi-line expansion keeps its lines", "var a1 = a\nvar a2 = a" in v2, h2)
    h3 = c.request("textDocument/hover", c.at(X, *pos(MACROS, "mlib::hello!()", 8)))
    check("macro: an imported macro's string literal", '```kairo\n"hi"\n```' in ((h3 or {}).get("contents", {}).get("value", "")), h3)
    h4 = c.request("textDocument/hover", c.at(X, *pos(MACROS, "quad!(mlib", 1)))
    check("macro: a nested invocation shows the whole expansion, imported literal included",
          "```kairo\n7 + 7 * 2\n```" in ((h4 or {}).get("contents", {}).get("value", "")), h4)
    l, ch = pos(MACROS, "double!(5)")
    rng = {"start": {"line": l, "character": ch + 1}, "end": {"line": l, "character": ch + 1}}
    acts = c.request("textDocument/codeAction", {"textDocument": {"uri": c.uri(X)}, "range": rng, "context": {"diagnostics": []}}) or []
    view = next((a for a in acts if a["title"] == "View expanded macro"), None)
    here = next((a for a in acts if a["title"] == "Expand macro here"), None)
    check("macro: 'View expanded macro' runs kairo.showMacroExpansion with [uri, range, text]",
          view and view["command"]["command"] == "kairo.showMacroExpansion" and view["command"]["arguments"][0] == c.uri(X)
          and view["command"]["arguments"][1]["start"] == {"line": l, "character": ch}
          and view["command"]["arguments"][1]["end"] == {"line": l, "character": ch + len("double!(5)")}
          and view["command"]["arguments"][2] == "5 + 5", acts)
    check("macro: 'Expand macro here' is an edit", here and list(here["edit"]["changes"].values())[0][0]["newText"] == "5 + 5", acts)
    if here:
        e = list(here["edit"]["changes"].values())[0][0]
        a, b = lsp_index(MACROS, e["range"]["start"]["line"], e["range"]["start"]["character"]), lsp_index(MACROS, e["range"]["end"]["line"], e["range"]["end"]["character"])
        expanded = MACROS[:a] + e["newText"] + MACROS[b:]
        c.change(X, 2, expanded)
        c.settle()
        d = c.diagnostics(X)
        check("macro: the expanded text parses and checks", "var a = 5 + 5" in expanded and not [x for x in d or [] if x["severity"] == 1], d)
    c.notify("textDocument/didClose", {"textDocument": {"uri": c.uri(X)}})
    os.remove(os.path.join(root, X))
    # completion offers the macros an import brings in bare, through what
    # it re-exports too, and none the compiler rejects (R013E)
    for name, text in (("mre_base.k", MRE_BASE), ("mre_wild.k", MRE_WILD), ("mre_named.k", MRE_NAMED)):
        open(os.path.join(root, "src", name), "w").write(text)
    for i, (imp, want, refused, label) in enumerate(MRE_CASES):
        U = f"src/use_mre{i}.k"
        text = mre_use(imp)
        open(os.path.join(root, U), "w").write(text)
        start = len(c.notes)
        c.open(U, text)
        # waits for the first check: the "index" answer below reads the
        # file's tables, before that a compiler run answers (with the same
        # macros, Tests/cli/kals/macro_completion_compiler_path.k)
        check(label + " (the file is analysed)", wait_for(lambda: any(n["method"] == "$/kals/analysed" and n["params"]["entry"].endswith(U[4:])
                                                                      for n in c.notes[start:]), 120, c), U)
        if i == 0:
            links = c.request("textDocument/documentLink", {"textDocument": {"uri": c.uri(U)}}) or []
            check("import links: a `self::` import's path links to its file",
                  any(x.get("target", "").endswith("/src/mre_wild.k") and x["range"]["start"] == {"line": 0, "character": len("import self::")} for x in links), links)
        c.change(U, 2, text.replace("    return 0\n", "    mre_\n    return 0\n"))
        start = len(c.notes)
        r = c.request("textDocument/completion", c.at(U, 3, len("    mre_")))
        c.pump(0.2)
        got = {i["label"] for i in (r if isinstance(r, list) else (r or {}).get("items", []))}
        how = [n["params"].get("how") for n in c.notes[start:] if n["method"] == "$/kals/completed"]
        check(label, "index" in how and want <= got and not (refused & got), (sorted(x for x in got if x.startswith("mre_")), how))
        c.notify("textDocument/didClose", {"textDocument": {"uri": c.uri(U)}})
        os.remove(os.path.join(root, U))
    for name in ("mre_base.k", "mre_wild.k", "mre_named.k"):
        os.remove(os.path.join(root, "src", name))
    os.remove(os.path.join(root, "src", "mlib.k"))
    check("macro: clean shutdown", c.stop() == 0)


def waiting(exe, root):
    """A request on a file whose own entry cannot start yet (another entry's
    first run holds the slot, so can_start refuses it) waits for that entry's
    first index. The loop must not spin on the refused entry's passed
    deadline: when it did, its turns were 1 ms and a wait counted in turns
    gave up after about 3 s instead of two minutes."""
    c = Client(exe, root, env={"KALS_DEBUG_INDEX_DELAY_MS": "2500"})
    c.start()
    c.open("src/main.k")
    W = "alone.k"   # under no root of the project's entry: its own entry at once
    text = "/// Alone.\nfn alone() -> i32 { return 1 }\n"
    open(os.path.join(root, W), "w").write(text)
    c.open(W, text)
    t = time.time()
    h = c.request("textDocument/hover", c.at(W, 1, 4), timeout=60)
    check("waiting: a request parked behind another entry's run gets its answer", h and "fn alone" in h["contents"]["value"], (h, time.time() - t))
    c.notify("textDocument/didClose", {"textDocument": {"uri": c.uri(W)}})
    os.remove(os.path.join(root, W))
    check("waiting: clean shutdown", c.stop() == 0)


def first_pending(exe, base):
    """A request for a file whose candidate entry is still on its FIRST run
    (no entry holds the file yet) waits for that run, as a request on an
    entry's first index does. Answering NoEntry, or a null hover after
    PARK_LIMIT_MS (3 s) with no snapshot, is the failure this guards. Every run is
    held back 4 s (KALS_DEBUG_INDEX_DELAY_MS), so the 3 s limit falls
    inside the first run whatever the machine's load."""
    root = os.path.join(base, "first_pending")
    project(root)
    c = Client(exe, root, env={"KALS_DEBUG_INDEX_DELAY_MS": "4000"})
    c.start()
    # The entry imports shapes.k: its first run is what holds the file.
    src = c.open("src/shapes.k")
    t = time.time()
    h = c.request("textDocument/hover", c.at("src/shapes.k", *pos(src, "fn norm1", 4)), timeout=120)
    took = time.time() - t
    check("first_pending: a file the candidate's first run holds is answered after that run, not null at 3 s",
          h and "norm1" in h["contents"]["value"] and took >= 3.5, (h, took))
    check("first_pending: clean shutdown", c.stop() == 0)
    # A file the entry does not import, opened on a fresh server (smoke's
    # macro hover): the candidate's first run, which does not hold it, then
    # the file's own entry's.
    c = Client(exe, root, env={"KALS_DEBUG_INDEX_DELAY_MS": "4000"})
    c.start()
    W = "src/stray.k"
    text = "macro double!(x) {\n    x + x\n}\n\nfn stray() -> i32 {\n    return double!(5)\n}\n"
    open(os.path.join(root, W), "w").write(text)
    c.open(W, text)
    h = c.request("textDocument/hover", c.at(W, *pos(text, "double!(5)", 2)), timeout=120)
    v = (h or {}).get("contents", {}).get("value", "")
    check("first_pending: a file no candidate holds is answered from its own entry's first run",
          "```kairo\n5 + 5\n```" in v, h)
    check("first_pending: clean shutdown of the second server", c.stop() == 0)


def reruns(exe, root):
    """What starts a run of an entry, and what does not. A run is a
    whole compile of the entry's graph, so: saving a buffer, or opening or
    closing one whose text is what the last run read from the disk, starts
    none; and a change made during a slow run kills it, so the new text is
    analysed once, not after the stale run has been waited out."""
    c = Client(exe, root, env={"KALS_DEBUG_INDEX_DELAY_MS": "2500"})
    c.start()
    text = c.open("src/main.k")
    c.settle()

    def runs():
        return sum(1 for n in c.notes if n["method"] == "$/kals/analysed")

    n = runs()
    c.notify("textDocument/didSave", {"textDocument": {"uri": c.uri("src/main.k")}})
    c.pump(4)
    check("reruns: saving a buffer starts no run", runs() == n, runs() - n)
    c.open("src/shapes.k")
    c.pump(4)
    check("reruns: opening a file as it is on disk starts no run", runs() == n, runs() - n)
    h = c.request("textDocument/hover", c.at("src/shapes.k", *pos(SHAPES, "Shape")), timeout=20)
    check("reruns: and the file opened that way is answered for", bool(h), h)
    c.notify("textDocument/didClose", {"textDocument": {"uri": c.uri("src/shapes.k")}})
    c.pump(4)
    check("reruns: closing an unedited buffer starts no run", runs() == n, runs() - n)

    c.change("src/main.k", 2, text + "\n// one\n")
    c.pump(1.2)   # past the debounce: the run of "one" is in its delay
    c.change("src/main.k", 3, text + "\n// one two\n")
    ok = c.settle()
    c.pump(1)
    check("reruns: a change during a slow run replaces it (one result, not two)", ok and runs() == n + 1, runs() - n)
    c.change("src/main.k", 4, text)
    c.settle()
    check("reruns: clean shutdown", c.stop() == 0)


def reparse_outline(exe, root):
    """The declaration list of a file that is re-parsed repeatedly stays
    whole: each edit re-parses the open file, and the outline (read from the
    parsed declaration context) after the second and later parses names the
    same declarations as the first, with no crash or empty list."""
    c = Client(exe, root)
    c.start()
    text = c.open("src/main.k")
    c.settle()

    def outline():
        sy = c.request("textDocument/documentSymbol", {"textDocument": {"uri": c.uri("src/main.k")}})
        return [s["name"] for s in sy] if sy else None

    first = outline()
    check("reparse_outline: the first parse has declarations", bool(first), first)
    for v in (2, 3, 4):
        c.change("src/main.k", v, text + "\n// edit " + str(v) + "\n")
        c.settle()
        check("reparse_outline: parse " + str(v) + " names the same declarations", outline() == first, outline())
    c.change("src/main.k", 5, text)
    c.settle()
    check("reparse_outline: clean shutdown", c.stop() == 0)


FIXIT = '''class Box {
    pub var v: i32
    pub fn Box(self) = default
    @copy
    pub fn Box(self, other: Self) {
        self.v = other.v
    }
    pub fn Box(self, v: i32) {
        self.v = v
    }

    pub fn op + (self, other: Self) -> Self {
        return Box(self.v + other.v)
    }
}

fn main() -> i32 {
    var b = Box(1) + Box(2)
    return b.v
}
'''


def fixits(exe, root):
    """An insertion fix-it inserts: its edit is zero-width, where the
    diagnostic's own range is widened to be drawn. Widened, "make 'other'
    const" replaced the `o`: `const ther`."""
    F = "fixit.k"
    open(os.path.join(root, F), "w").write(FIXIT)
    c = Client(exe, root)
    c.start()
    c.open(F, FIXIT)
    c.settle()
    ds = [d for d in c.diagnostics(F) or [] if d.get("code") == "SC224W"]
    check("fixits: the never-mutated parameter is reported", len(ds) >= 1, c.diagnostics(F))
    out = None
    if ds:
        acts = c.request("textDocument/codeAction", {"textDocument": {"uri": c.uri(F)}, "range": ds[-1]["range"], "context": {"diagnostics": ds[-1:]}})
        for a in acts or []:
            for es in (a.get("edit", {}).get("changes", {}) or {}).values():
                for e in es:
                    if e["newText"].startswith("const"):
                        out = apply_edits(FIXIT, [e])
    check("fixits: applying an insertion keeps the character after it", out is not None and "const other: Self) -> Self" in out and "ther: Self) -> Self" in out and "const ther" not in out, out)
    c.notify("textDocument/didClose", {"textDocument": {"uri": c.uri(F)}})
    os.remove(os.path.join(root, F))
    check("fixits: clean shutdown", c.stop() == 0)


HEADS = '''interface Plus {
    fn op + (self, Self) -> Self
}

interface Minus {
    fn op - (self, Self) -> Self
}

interface Arith derives Minus + Plus { }

class Root {
    pub var b: i32
    pub fn Root(self) = default
}

pub class Leaf derives Root impl Plus {
    pub var v: i32
    pub fn Leaf(self) = default
    pub fn op + (self, const other: Self) -> Self {
        var r = Leaf()
        r.v = self.v + other.v
        return r
    }
}

struct <T> Duo {
    var a: T
    var b: T
}

enum <T> Maybe { Some { v: T }, None }

fn main() -> i32 {
    var x = Leaf()
    var p = Duo<i32>{ a: 1, b: 2 }
    return x.v + p.a
}
'''


def heads(exe, root):
    """A type's hover head is the head as written: generic parameters,
    `derives` and `impl` lists. And the name read back out of that line
    (hierarchies) is still the type's own."""
    F = "heads.k"
    open(os.path.join(root, F), "w").write(HEADS)
    c = Client(exe, root)
    c.start()
    c.open(F, HEADS)
    c.settle()

    def head(needle, name):
        line, ch = pos(HEADS, needle)
        h = c.request("textDocument/hover", c.at(F, line, ch + HEADS.split("\n")[line][ch:].index(name) + 1), timeout=20)
        v = (h or {}).get("contents", {}).get("value", "")
        return ([x for x in v.split("\n") if x and not x.startswith("```")] or [""])[0]

    for needle, name, want in [
        ("interface Arith", "Arith", "interface Arith derives Minus + Plus {"),
        ("class Leaf", "Leaf", "pub class Leaf derives Root impl Plus {"),
        ("struct <T> Duo", "Duo", "struct <T> Duo {"),
        ("enum <T> Maybe", "Maybe", "enum <T> Maybe {"),
        ("class Root", "Root", "class Root {"),
    ]:
        got = head(needle, name)
        check("heads: " + want, got == want, got)
    line, ch = pos(HEADS, "class Leaf")
    th = c.request("textDocument/prepareTypeHierarchy", c.at(F, line, ch + 7), timeout=20)
    check("heads: the hierarchy item of a class with bases is named for the class", bool(th) and th[0]["name"] == "Leaf", th)
    c.notify("textDocument/didClose", {"textDocument": {"uri": c.uri(F)}})
    os.remove(os.path.join(root, F))
    check("heads: clean shutdown", c.stop() == 0)


PRIMS = '''class Cell {
    pub var v: i32
    pub var name: string
    pub fn Cell(self) = default
    pub fn same(self, const other: Self) -> bool {
        return self.v == other.v
    }
}

fn main() -> i32 {
    var c = Cell()
    return c.v
}
'''


def prims(exe, root):
    """Primitives and the builtin library's types take the standard keyword
    token type (every client colours it without a rule of its own); `self`
    and `Self` keep theirs."""
    F = "prims.k"
    open(os.path.join(root, F), "w").write(PRIMS)
    c = Client(exe, root)
    c.start()
    c.open(F, PRIMS)
    c.settle()
    ty = {}
    for _, _, w, t, ms in tokens(c, F, PRIMS):
        ty.setdefault(w, set()).add((t, "defaultLibrary" in ms))
    check("prims: i32 and bool are keyword + defaultLibrary", ty.get("i32") == {("keyword", True)} and ty.get("bool") == {("keyword", True)}, ty)
    check("prims: string (builtin library) is keyword + defaultLibrary", ty.get("string") == {("keyword", True)}, ty.get("string"))
    check("prims: self and Self keep their own types", {t for t, _ in ty.get("self", set())} == {"selfKeyword"} and {t for t, _ in ty.get("Self", set())} == {"builtinType"}, (ty.get("self"), ty.get("Self")))
    check("prims: a user class is still a class", {t for t, _ in ty.get("Cell", set())} <= {"class", "method", "function"} and ("class" in {t for t, _ in ty.get("Cell", set())}), ty.get("Cell"))
    c.notify("textDocument/didClose", {"textDocument": {"uri": c.uri(F)}})
    os.remove(os.path.join(root, F))
    check("prims: clean shutdown", c.stop() == 0)


REFS_H = '''struct RefThing { int v; };
inline void by_ref(int& a, const RefThing& b, RefThing&& c, int d) {}
inline int& ret_ref(int& a) { return a; }
inline int ptrs(int* p, const int* q) { return *q; }
'''

REFS = '''ffi "c++" import "refs_smoke.h"

fn main() -> i32 {
    var a: i32 = 1
    var t = RefThing()
    by_ref(&a, t, RefThing(), 2)
    var r = ret_ref(&a)
    var z = ptrs(unsafe &a, unsafe &a)
    return a
}
'''


def cxx_refs(exe, root):
    """A C++ signature in a hover is written the way Kairo passes it:
    `T&` is `@inout x: T`, `T&&` is `@move x: T`, `const T&` is `const x: T`.
    A reference RETURN keeps its `&`: no Kairo spelling yet."""
    F = "refs_smoke.k"
    open(os.path.join(root, "refs_smoke.h"), "w").write(REFS_H)
    open(os.path.join(root, F), "w").write(REFS)
    c = Client(exe, root)
    c.start()
    c.open(F, REFS)
    c.settle()

    def head(name):
        line, ch = pos(REFS, name + "(")
        h = c.request("textDocument/hover", c.at(F, line, ch + 1), timeout=20)
        v = (h or {}).get("contents", {}).get("value", "")
        return ([x for x in v.split("\n") if x and not x.startswith("```")] or [""])[0]

    got = head("by_ref")
    check("cxx refs: T& / const T& / T&& parameters read as @inout / const / @move",
          got == "fn by_ref(@inout a: i32, const b: RefThing, @move c: RefThing, d: i32)", got)
    got = head("ret_ref")
    check("cxx refs: a reference return reads as ffi::ref (P872)", got == "fn ret_ref(@inout a: i32) -> ffi::ref<i32>", got)
    by = {(l, col): (ty, m) for l, col, w, ty, m in tokens(c, F, REFS)}
    amp = lambda needle, off, nth=0: by.get(pos(REFS, needle, off, nth), ("", set()))
    t, m = amp("by_ref(&a", 7)
    check("cxx refs: & to a C++ T& is an inout operator that mutates", t == "operator" and {"inout", "mutates"} <= m and "pointer" not in m, (t, m))
    t, m = amp("ptrs(unsafe &a", 12)
    check("cxx refs: unsafe & to a C++ T* is an unsafe pointer", t == "operator" and {"pointer", "unsafe"} <= m and "readonly" not in m, (t, m))
    t, m = amp("ptrs(unsafe &a, unsafe &a)", 23)
    check("cxx refs: unsafe & to a C++ const T* is an unsafe readonly pointer", t == "operator" and {"pointer", "unsafe", "readonly"} <= m and "mutates" not in m, (t, m))
    c.notify("textDocument/didClose", {"textDocument": {"uri": c.uri(F)}})
    os.remove(os.path.join(root, F))
    os.remove(os.path.join(root, "refs_smoke.h"))
    check("cxx refs: clean shutdown", c.stop() == 0)


def import_names(exe, root):
    """A name in an import list is a use of what it brings in: coloured as
    that declaration, and a jump to it."""
    M = "src/main.k"
    c = Client(exe, root)
    c.start()
    src = c.open(M)
    c.settle()
    lines = src.split("\n")
    head = {}   # word -> token type, on the import lines only
    for l, _, w, t, _ in tokens(c, M, src):
        if l < lines.index("}"):
            head[w] = t
    check("imports: listed names take their declaration's kind",
          head.get("Point") == "class" and head.get("Color") == "enum" and head.get("tier") == "function" and head.get("shapes") == "namespace", head)
    line, ch = pos(src, "    Point,")
    d = c.request("textDocument/definition", c.at(M, line, ch + 5))
    check("imports: a listed name jumps to its declaration", bool(d) and (d[0] if isinstance(d, list) else d)["uri"].endswith("shapes.k"), d)
    check("imports: clean shutdown", c.stop() == 0)


def syntax(exe, root):
    """The syntax-only pass: errors before the run, never overwritten by an
    older run, replaced by the run's when the text parses again. Every run
    is held back 1.5 s (KALS_DEBUG_INDEX_DELAY_MS) so the order is certain.
    Also: progress for the first analysis when the client takes it."""
    c = Client(exe, root, env={"KALS_DEBUG_INDEX_DELAY_MS": "1500"})
    c.start({"syntaxDebounceMs": 50, "debounceMs": 100}, progress=True)
    M = "src/main.k"
    src = c.open(M)
    c.settle()
    # The end follows the run's `$/kals/analysed`: waited for by itself.
    at = lambda kind: [i for i, n in enumerate(c.notes) if n["method"] == "$/progress" and n["params"]["value"]["kind"] == kind]
    made = lambda: [i for i, n in enumerate(c.notes) if n["method"] == "window/workDoneProgress/create"]
    token = lambda i: c.notes[i]["params"]["token"]
    wait_for(lambda: made() and any(token(i) == token(made()[0]) for i in at("end")), 60, c)
    begins, ends, created = at("begin"), at("end"), made()
    # LSP: the token is created before any `$/progress` of it.
    check("progress: the first analysis shows begin and end", begins and ends and created
          and c.notes[begins[0]]["params"]["value"]["title"] == "Indexing Kairo"
          and token(begins[0]) == token(ends[0]) == token(created[0])
          and created[0] < begins[0] < ends[0], [n["method"] for n in c.notes][:12])

    def syntax_errors():
        return [x for x in c.diagnostics(M) or [] if x["code"].startswith("S") and not x["code"].startswith("SC")]

    # A valid edit starts a run (held 1.5 s); a broken one lands meanwhile.
    valid = src.replace("var t = tier(n)", "var t = tier(n + 1)")
    c.change(M, 2, valid)
    c.pump(0.5)
    broken = valid.replace("var t = tier(n + 1)", "var t = tier(n + 1")
    mark = len(c.notes)
    c.change(M, 3, broken)
    end = time.time() + 20
    early = None
    while time.time() < end and early is None:
        for n in c.notes[mark:]:
            if n["method"] == "$/kals/analysed":
                early = False
                break
            if n["method"] == "textDocument/publishDiagnostics" and n["params"]["uri"] == c.uri(M) and any(x["code"].startswith("S") for x in n["params"]["diagnostics"]):
                early = True
                break
        c.pump(0.05)
    check("syntax pass: errors for an unparseable buffer arrive before the run", early is True, [n["method"] for n in c.notes[mark:]])
    # The run of the valid text (older) is slow, so the broken edit killed it
    # (reruns); a fast one would land here. Either way the next result
    # must not overwrite the syntax errors.
    end = time.time() + 30
    landed = None
    while time.time() < end and landed is None:
        for n in c.notes[mark:]:
            if n["method"] == "$/kals/analysed":
                landed = n
        c.pump(0.05)
    check("syntax pass: an older run does not overwrite the newer syntax errors", landed is not None and syntax_errors(), (landed, c.diagnostics(M)))
    r = c.request("textDocument/semanticTokens/full", {"textDocument": {"uri": c.uri(M)}}, raw=True)
    lx = decode(r["data"], broken) if isinstance(r, dict) and "data" in r else []
    check("syntax pass: lexical tokens while it does not parse", lx and {"fn", "var", "return"} <= {w for _, _, w, _, _ in lx}, r)
    # It parses again, with a semantic warning: the run's diagnostics replace the syntax ones.
    fixed = src.replace("var n = clamp(c.norm1())", "var n = clamp(c.norm1() as i32)")
    c.change(M, 4, fixed)
    c.settle()
    ds = c.diagnostics(M) or []
    check("syntax pass: replaced by the run's diagnostics once it parses", [x["code"] for x in ds] == ["SC031W"], ds)
    check("syntax pass: clean shutdown", c.stop() == 0)


IFACE = """import std::io

/// A counter.
pub class Counter {
    pub var n: i32 = 0

    pub fn Counter(self) = default

    pub fn op finally(self) { }

    /// Adds one.
    pub fn bump(self) {
        self.n += 1
    }

    pub fn <T> add(self, v: T) -> i32 requires sizeof(T) > 4 {
        return 1
    }

    pub fn get(const self) -> i32 {
        return self.n
    }

    pub fn risky(self, x: i32) panic -> i32 {
        return x
    }

    pub static fn zero() -> i32 {
        return 0
    }

    fn hidden(self) -> i32 {
        return 0
    }
}

extend Counter {
    pub fn twice(const self) -> i32 {
        return self.n * 2
    }
}

pub interface IOther {
    fn ping(const self) -> i32
}

pub class Other {
    pub fn ping(const self) -> i32 { return 1 }
}
"""


def apply_edits(text, edits):
    spans = sorted(((lsp_index(text, e["range"]["start"]["line"], e["range"]["start"]["character"]),
                     lsp_index(text, e["range"]["end"]["line"], e["range"]["end"]["character"]), e["newText"]) for e in edits),
                   reverse=True)
    for a, b, new in spans:
        text = text[:a] + new + text[b:]
    return text


STYLES = """@deprecated("use fresh()")
fn stale() -> i32 { return 1 }

fn fresh() -> i32 { return 2 }

fn bump(@inout x: i32) { x = x + 1 }

fn poke(p: *i32) -> i32 { return *p }

fn peek(p: *const i32) -> i32 { return *p }

fn raw(p: unsafe *i32) -> i32 { return 0 }

fn rawc(p: unsafe *const i32) -> i32 { return 0 }

fn maybe(p: *i32?) -> i32 { return 0 }

fn maybec(p: *const i32?) -> i32 { return 0 }

fn two(p: *i32, q: *const i32) -> i32 { return *q }

type CPtr = *const i32

class Cell {
    pub var v: i32
    pub fn Cell(self, @inout x: i32, p: *const i32) { self.v = *p; x = 0 }
}

fn peek_alias(p: CPtr) -> i32 { return *p }

struct Pair { var a: i32; var b: i32 }

class Acc {
    pub var t: i32
    pub fn Acc(self) = default
    pub fn add(self, @inout x: i32, p: *i32) { x = x + *p }
}

fn risky(v: i32) panic -> i32 {
    if v < 0 {
        panic "negative"
    }
    return v
}

fn wrap() panic -> i32 { return risky(1) }

enum Shade { Dim, Lit }

eval sx = 7

const gc: i32 = 3

var gv: i32 = 1

thread gt: i32 = 0

class Slot {
    pub static ss: i32 = 1
    pub thread tl: i32 = 0
    pub eval ev: i32 = 2
}

fn main() -> i32 {
    var n: i32 = 0
    const k: i32 = 2
    static ls: i32 = 0
    const kc: i32 = 4
    bump(&n)
    var a = poke(&n)
    var u: unsafe *i32 = unsafe &n
    var b = peek(&n)
    var r1 = raw(unsafe &n)
    var r2 = rawc(unsafe &n)
    var g = maybe(&n)
    var pr = Pair { a: 1, b: 2 }
    bump(&pr.a)
    var h = poke(&pr.b)
    var acc = Acc()
    acc.add(&n, &pr.a)
    var q = peek(&k)
    var vs: [i32] = [1, 2]
    bump(x: &n)
    var w = two(q: &n, p: &vs[0])
    var al = peek_alias(&n)
    var ce = Cell(&n, &k)
    var mc = maybec(&n)
    return stale() + fresh() + n + k + a + b + r1 + r2 + g + h + q + w + al
}
"""


# Hover layouts and heads. The file is also a program: its main
# prints each type's sizeof / alignof. LAYOUT_TRUTH is what it printed when
# compiled with the release kairo (x86_64-linux-musl); with KALS_SMOKE_KAIRO
# set to a kairo binary, hovers() compiles and runs it and checks against that
# output instead. The hover must show exactly these numbers, or none at all.
LAYOUTS = '''import std::io

enum Color { Red, Green }
enum E8d derives u8 { A, B }
enum E16 derives u16 { A, B }
enum Op { Add { v: i32 }, Nop }
enum Sh { Circle { r: f64 }, Rect { w: f64, h: f64 } }
enum NP { Some_ { p: unsafe *i32 }, None_ }
union U { var v1: i32; var x2: f32; var x3: u32 }
union UW { var d: f64; var c: u8 }
@packed
pub struct Pk { var a: u8; var b: i32 }
struct FA { var a: u8; @align(8) var b: u8 }
class Box {
    pub var v: i32
    pub fn Box(self) = default
    @copy
    pub fn Box(self, other: Self) {
        self.v = other.v
    }
    pub fn bump(self, @inout x: i32) { x = self.v }
    @deprecated("use bump")
    pub fn old(self) { }
}
class Der derives Box { var w: i64 }
struct <T> Gen { var t: T }

fn main() -> i32 {
    io::println(f"Color {sizeof Color} {alignof Color}")
    io::println(f"E8d {sizeof E8d} {alignof E8d}")
    io::println(f"E16 {sizeof E16} {alignof E16}")
    io::println(f"Op {sizeof Op} {alignof Op}")
    io::println(f"Sh {sizeof Sh} {alignof Sh}")
    io::println(f"NP {sizeof NP} {alignof NP}")
    io::println(f"U {sizeof U} {alignof U}")
    io::println(f"UW {sizeof UW} {alignof UW}")
    io::println(f"Pk {sizeof Pk} {alignof Pk}")
    io::println(f"FA {sizeof FA} {alignof FA}")
    io::println(f"Box {sizeof Box} {alignof Box}")
    io::println(f"Der {sizeof Der} {alignof Der}")
    return 0
}
'''

LAYOUT_TRUTH = {"Color": (1, 1), "E8d": (1, 1), "E16": (2, 2), "Op": (8, 4), "Sh": (24, 8), "NP": (8, 8),
                "U": (4, 4), "UW": (8, 8), "Pk": (5, 1), "FA": (16, 8), "Box": (4, 4), "Der": (16, 8)}


def layout_truth(root, text=None, truth=None, args=()):
    kairo = os.environ.get("KALS_SMOKE_KAIRO")
    if not kairo:
        return truth or LAYOUT_TRUTH
    src, exe = os.path.join(root, "layouts_prog.k"), os.path.join(root, "layouts_prog")
    open(src, "w").write(text or LAYOUTS)
    subprocess.run([kairo, src, "-o", exe, *args], check=True, capture_output=True, timeout=600)
    out = subprocess.run([exe], check=True, capture_output=True, text=True).stdout
    for f in (src, exe):
        os.remove(f)
    return {n: (int(a), int(b)) for n, a, b in (l.split() for l in out.splitlines() if l.strip())}


# C++ layouts and generic instances on hover: clang's numbers for an
# imported record, enum and template instance, a Kairo record holding them,
# a Kairo generic instance named at a use, a C++ alias. Its own header, so
# the numbers are x86_64 ABI facts, not a standard library's. FOREIGN_TRUTH
# is what the program printed built by the debug kairo (x86_64-linux-gnu);
# KALS_SMOKE_KAIRO recompiles it as for LAYOUTS.
FOREIGN_HH = '''#pragma once
struct HPad { char a; double b; short c; };
template <class T> struct HBox { T v; char tag; };
enum class HCol : unsigned short { R, G };
union HU { int i; double d; };
struct HVirt { virtual ~HVirt() {} int x; };
typedef HBox<long> HBoxL;
struct HCB { long a; char b; };
struct HL { long a; };
struct HC { char c; };
'''

FOREIGN = '''import std::io
ffi "c++" import "foreign.hh"

class KW { pub var p: HPad; pub var b: u8 }
class <T> Pair { pub var a: T; pub var b: u8 }
class KP { pub var p: Pair<i64>; pub var h: HBox<i32> }
class KB { pub var a: i64; pub var b: u8 }
class KD derives KB { pub var c: u8 }
class DC derives HCB { var c: u8 }
class DCV derives HVirt { var c: u8 }
class P2 { pub var p: HL; pub var q: HC }
class DP2 derives P2 { var c: u8 }
class P3 { pub var p: HL; pub var q: HC; fn P3(self) { } }
class DP3 derives P3 { var c: u8 }
class P4 { pub var p: HL; pub var q: HC; fn P4(self) = default }
class DP4 derives P4 { var c: u8 }
class P5 { var p: HL; var q: HC; fn P5(self) = default }
class DP5 derives P5 { var c: u8 }
class P7 { pub var p: HL; pub var q: HC; fn op finally (self) { } }
class DP7 derives P7 { var c: u8 }
@packed
struct PK2 { var a: u8; var s: P2 }
@packed
struct PK3 { var a: u8; var s: P3 }

fn main() -> i32 {
    var hb: HBoxL = HBoxL()
    io::println(f"HPad {sizeof HPad} {alignof HPad}")
    io::println(f"HBoxi32 {sizeof HBox<i32>} {alignof HBox<i32>}")
    io::println(f"HCol {sizeof HCol} {alignof HCol}")
    io::println(f"HU {sizeof HU} {alignof HU}")
    io::println(f"HVirt {sizeof HVirt} {alignof HVirt}")
    io::println(f"HBoxL {sizeof HBoxL} {alignof HBoxL}")
    io::println(f"KW {sizeof KW} {alignof KW}")
    io::println(f"Pairi64 {sizeof Pair<i64>} {alignof Pair<i64>}")
    io::println(f"KP {sizeof KP} {alignof KP}")
    io::println(f"KD {sizeof KD} {alignof KD}")
    io::println(f"DC {sizeof DC} {alignof DC}")
    io::println(f"DCV {sizeof DCV} {alignof DCV}")
    io::println(f"DP2 {sizeof DP2} {alignof DP2}")
    io::println(f"DP3 {sizeof DP3} {alignof DP3}")
    io::println(f"DP4 {sizeof DP4} {alignof DP4}")
    io::println(f"DP5 {sizeof DP5} {alignof DP5}")
    io::println(f"DP7 {sizeof DP7} {alignof DP7}")
    io::println(f"PK2 {sizeof PK2} {alignof PK2}")
    io::println(f"PK3 {sizeof PK3} {alignof PK3}")
    return 0
}
'''

FOREIGN_TRUTH = {"HPad": (24, 8), "HBoxi32": (8, 4), "HCol": (2, 2), "HU": (8, 8), "HVirt": (16, 8),
                 "HBoxL": (16, 8), "KW": (32, 8), "Pairi64": (16, 8), "KP": (24, 8), "KD": (16, 8),
                 "DC": (24, 8), "DCV": (16, 8), "DP2": (24, 8), "DP3": (16, 8), "DP4": (24, 8),
                 "DP5": (16, 8), "DP7": (16, 8), "PK2": (17, 1), "PK3": (24, 8)}


def foreign_hovers(exe, root):
    X = "src/foreign.k"
    open(os.path.join(root, "src", "foreign.hh"), "w").write(FOREIGN_HH)
    open(os.path.join(root, X), "w").write(FOREIGN)
    truth = layout_truth(root, FOREIGN, FOREIGN_TRUTH, ("-I", os.path.join(root, "src")))
    c = Client(exe, root)
    c.start()
    c.open(X, FOREIGN)
    c.settle()
    hv = lambda needle, off: (c.request("textDocument/hover", c.at(X, *pos(FOREIGN, needle, off))) or {}).get("contents", {}).get("value", "")
    cases = [("HPad", "sizeof HPad", 7, "an imported C++ struct", ""),
             ("HBoxi32", "sizeof HBox<i32>", 7, "a C++ template instance named at a use", " (`HBox<i32>`)"),
             ("HCol", "sizeof HCol", 7, "an imported C++ enum class", ""),
             ("HU", "sizeof HU", 7, "an imported C++ union", ""),
             ("HVirt", "sizeof HVirt", 7, "an imported C++ class with a vtable", ""),
             ("HBoxL", "sizeof HBoxL", 7, "a C++ typedef of an instance", ""),
             ("KW", "class KW", 6, "a Kairo class with a C++ field", ""),
             ("Pairi64", "sizeof Pair<i64>", 7, "a Kairo generic instance named at a use", " (`Pair<i64>`)"),
             ("KP", "class KP", 6, "a Kairo class of instance fields", ""),
             # A base's POD bit, as clang reads the emitted class: each pair
             # flips one input (a constructor with a body, `= default`, a
             # private field, op finally), and a POD base keeps its tail.
             ("DC", "class DC", 6, "a class with a C++ POD base (no tail reuse)", ""),
             ("DCV", "class DCV", 6, "a class with a C++ base with a vtable", ""),
             ("DP2", "class DP2", 6, "a base that is POD as emitted (C++ fields, no constructor)", ""),
             ("DP3", "class DP3", 6, "the same base with a constructor (non-POD: tail reused)", ""),
             ("DP4", "class DP4", 6, "the same base with only `= default` (still POD)", ""),
             ("DP5", "class DP5", 6, "the same base with private fields (non-POD)", ""),
             ("DP7", "class DP7", 6, "the same base with op finally (non-POD)", ""),
             ("PK2", "struct PK2", 7, "a @packed struct packs a POD member", ""),
             ("PK3", "struct PK3", 7, "a @packed struct does not pack a non-POD member", "")]
    for name, needle, off, what, suffix in cases:
        h = hv(needle, off)
        want = "size %d bytes, align %d%s" % (truth[name] + (suffix,))
        check("hover layout: %s is the compiled size (%s)" % (what, want), want in h, h)
    h = hv("class <T> Pair", 10)
    check("hover layout: the generic pattern itself shows no size", "size " not in h, h)
    h = hv("class KD", 6)
    want = "size %d bytes, align %d" % truth["KD"]
    check("hover layout: a Kairo class with a base reuses the base's tail padding (%s)" % want, want in h, h)
    c.stop()


# Classes with bases and virtual methods on hover: clang lays out a
# twin of the class the compiler emits (EnumLayoutQuery::_twin_record), so
# tail padding a non-POD base lends, the vtable pointer, virtual bases, empty
# bases and what a packed record packs are clang's numbers. No ffi import:
# the twin is built in a set reached through the imports. BASES_TRUTH is
# what the program printed built by the release kairo (x86_64-linux-musl);
# KALS_SMOKE_KAIRO recompiles it as for LAYOUTS.
BASES = """import std::io

class B1 { var a: i64; var b: u8 }
class D1 derives B1 { var c: u8 }
class E0 { }
class DE derives E0 { var x: i32 }
class DEE derives E0 { pub var e: E0; pub var x: u8 }
class V { var x: i32; virtual fn f(self) -> i32 { return 1 } }
class DV derives V { var y: i64; override fn f(self) -> i32 { return 2 } }
class B2 { var a: i64 }
class M2 derives B1, B2 { var m: u8 }
class NV { var q: u8 }
class MV derives NV, V { var r: u8 }
class OV derives NV { var r: u8; virtual fn g(self) -> i32 { return 3 } }
class <T> GB { var t: T; var c: u8 }
class DG derives GB<i64> { var d: u8 }
class Abs { var a: i32; virtual fn f(self) -> i32 }
class Conc derives Abs { var b: i32; override fn f(self) -> i32 { return 1 } }
interface PI { fn pk(self) -> i32 }
class ImP impl PI { pub var n: i32 = 0; fn ImP(self) { } fn pk(self) -> i32 { return 1 } }
@packed
class PD derives B1 { var c: u8; var d: i32 }
@packed
class PB { var a: i64; var b: u8 }
class DPB derives PB { var c: u8 }
@align(16)
class AD derives B1 { var c: u8 }
class VA derives virtual NV { var s: i64 }
class VB derives virtual NV { var t: i64 }
class VD derives VA, VB { }
struct N1 { var d: D1; var b: u8 }
enum EA { One { d: D1 }, Two }
struct S1 { var a: i64; var b: u8 }
@packed
struct PS { var a: u8; var s: S1 }
union UU { var a: i64; var b: u8 }
struct HU { var e: UU }
class SB { var s: string; var n: i32 }
class DSB derives SB { var k: u8 }
class Fin { var a: i64; var b: u8; fn Fin(self) { } fn op finally (self) { } }
class DFin derives Fin { var c: u8 }
class VF { var a: i32; virtual fn op finally (self) { } }
class DVF derives VF { var b: i32 }
enum T8 { A { v: i64 }, B }
enum T1 { A { v: u8 }, B }
class HT { pub var a: T8; pub var b: T1 }
class DHT derives HT { var c: u8 }
enum NP8 { Some_ { p: unsafe *i32 }, None_ }
enum NB { Some_ { b: bool }, None_ }
class HNI { pub var a: NP8; pub var b: NB }
class DHNI derives HNI { var c: u8 }
class HNU { pub var a: i64?; pub var b: u8? }
class DHNU derives HNU { var c: u8 }
@packed
struct PT { var a: u8; var e: T8 }
@packed
struct PU { var a: u8; var e: (unsafe *i64)? }
@align(16)
class AB { var a: i64; var b: u8 }
class DAB derives AB { var c: u8 }

fn main() -> i32 {
    io::println(f"D1 {sizeof D1} {alignof D1}")
    io::println(f"DE {sizeof DE} {alignof DE}")
    io::println(f"DEE {sizeof DEE} {alignof DEE}")
    io::println(f"V {sizeof V} {alignof V}")
    io::println(f"DV {sizeof DV} {alignof DV}")
    io::println(f"M2 {sizeof M2} {alignof M2}")
    io::println(f"MV {sizeof MV} {alignof MV}")
    io::println(f"OV {sizeof OV} {alignof OV}")
    io::println(f"DG {sizeof DG} {alignof DG}")
    io::println(f"Abs {sizeof Abs} {alignof Abs}")
    io::println(f"Conc {sizeof Conc} {alignof Conc}")
    io::println(f"ImP {sizeof ImP} {alignof ImP}")
    io::println(f"PD {sizeof PD} {alignof PD}")
    io::println(f"DPB {sizeof DPB} {alignof DPB}")
    io::println(f"AD {sizeof AD} {alignof AD}")
    io::println(f"VD {sizeof VD} {alignof VD}")
    io::println(f"N1 {sizeof N1} {alignof N1}")
    io::println(f"EA {sizeof EA} {alignof EA}")
    io::println(f"PS {sizeof PS} {alignof PS}")
    io::println(f"HU {sizeof HU} {alignof HU}")
    io::println(f"DSB {sizeof DSB} {alignof DSB}")
    io::println(f"DFin {sizeof DFin} {alignof DFin}")
    io::println(f"DVF {sizeof DVF} {alignof DVF}")
    io::println(f"DHT {sizeof DHT} {alignof DHT}")
    io::println(f"DHNI {sizeof DHNI} {alignof DHNI}")
    io::println(f"DHNU {sizeof DHNU} {alignof DHNU}")
    io::println(f"PT {sizeof PT} {alignof PT}")
    io::println(f"PU {sizeof PU} {alignof PU}")
    io::println(f"DAB {sizeof DAB} {alignof DAB}")
    return 0
}
"""

BASES_TRUTH = {"D1": (16, 8), "DE": (4, 4), "DEE": (1, 1), "V": (16, 8), "DV": (24, 8), "M2": (32, 8),
               "MV": (16, 8), "OV": (16, 8), "DG": (16, 8), "Abs": (16, 8), "Conc": (16, 8), "ImP": (4, 4),
               "PD": (16, 8), "DPB": (10, 1), "AD": (16, 16), "VD": (40, 8), "N1": (24, 8), "EA": (24, 8),
               "PS": (24, 8), "HU": (8, 8), "DSB": (24, 8), "DFin": (16, 8), "DVF": (16, 8),
               "DHT": (24, 8), "DHNI": (16, 8), "DHNU": (24, 8), "PT": (24, 8), "PU": (16, 8),
               "DAB": (16, 16)}


def base_hovers(exe, root):
    X = "src/bases.k"
    open(os.path.join(root, X), "w").write(BASES)
    truth = layout_truth(root, BASES, BASES_TRUTH)
    c = Client(exe, root)
    c.start()
    c.open(X, BASES)
    c.settle()
    hv = lambda text, needle, off: (c.request("textDocument/hover", c.at(X, *pos(text, needle, off))) or {}).get("contents", {}).get("value", "")
    cases = [("D1", "class D1", 6, "a derived class in a non-POD base's tail padding"),
             ("DE", "class DE", 6, "an empty base"),
             ("DEE", "class DEE", 6, "an empty base and a member of its type (both take no byte)"),
             ("V", "class V ", 6, "a class with a virtual method"),
             ("DV", "class DV", 6, "a derived virtual with an added field"),
             ("M2", "class M2", 6, "two bases"),
             ("MV", "class MV", 6, "a dynamic second base (the primary base)"),
             ("OV", "class OV", 6, "a first virtual over a non-dynamic base"),
             ("DG", "class DG", 6, "a base that is a generic instance"),
             ("Abs", "class Abs", 6, "an abstract class"),
             ("Conc", "class Conc", 6, "a class implementing an abstract one"),
             ("ImP", "class ImP", 6, "a class implementing an interface"),
             ("PD", "class PD", 6, "a @packed derived class (a base is never packed)"),
             ("DPB", "class DPB", 6, "a class deriving a @packed base"),
             ("AD", "class AD", 6, "an @align(16) derived class"),
             ("VD", "class VD", 6, "a virtual-base diamond"),
             ("N1", "struct N1", 7, "a field of a derived class's type"),
             ("EA", "enum EA", 5, "a derived class in an ADT payload"),
             ("PS", "struct PS", 7, "a @packed struct with a non-POD member (clang does not pack it)"),
             ("HU", "struct HU", 7, "a union as a field"),
             ("DSB", "class DSB", 6, "a base holding a string"),
             ("DFin", "class DFin", 6, "a base with a constructor and op finally"),
             ("DVF", "class DVF", 6, "a base with a virtual op finally"),
             # An ADT or a `T?` member is non-POD (each is emitted with
             # constructors): a base made only of them lends its tail, and a
             # packed record keeps it aligned. Tagged, niche, `T?` both ways.
             ("DHT", "class DHT", 6, "a base of tagged ADT members (non-POD: tail reused)"),
             ("DHNI", "class DHNI", 6, "a base of niche ADT members (non-POD: tail reused)"),
             ("DHNU", "class DHNU", 6, "a base of `T?` members (non-POD: tail reused)"),
             ("PT", "struct PT", 7, "a @packed struct does not pack an ADT member"),
             ("PU", "struct PU", 7, "a @packed struct does not pack a `T?` member"),
             ("DAB", "class DAB", 6, "a class deriving an @align(16) base")]
    for name, needle, off, what in cases:
        h = hv(BASES, needle, off)
        want = "size %d bytes, align %d" % truth[name]
        check("hover layout: %s is the compiled size (%s)" % (what, want), want in h, h)
    # An edit of the base reaches the derived class's hover: the twin is
    # built per query, never kept.
    grown = BASES.replace("class B1 { var a: i64; var b: u8 }", "class B1 { var a: i64; var b: u8; var w: u64 }")
    c.change(X, 2, grown)
    c.settle()
    h = hv(grown, "class D1", 6)
    check("hover layout: after the base grows, the derived class's layout follows", "size 32 bytes, align 8" in h, h)
    c.stop()


def hovers(exe, root):
    """A type's size is the compiler's layout query; attributes,
    visibility and written modes come through on the declaration and on
    every member."""
    X = "src/layouts.k"
    open(os.path.join(root, X), "w").write(LAYOUTS)
    truth = layout_truth(root)
    c = Client(exe, root)
    c.start()
    c.open(X, LAYOUTS)
    c.settle()
    hv = lambda needle, off: (c.request("textDocument/hover", c.at(X, *pos(LAYOUTS, needle, off))) or {}).get("contents", {}).get("value", "")
    cases = [("Color", "enum Color", 5, "a plain enum"), ("E8d", "enum E8d", 5, "a derives u8 enum"),
             ("E16", "enum E16", 5, "a derives u16 enum"), ("Op", "enum Op", 5, "an ADT with a payload-free variant"),
             ("Sh", "enum Sh", 5, "an ADT whose every variant has a payload"),
             ("NP", "enum NP", 5, "a niche-filled ADT"), ("U", "union U {", 6, "a union"),
             ("UW", "union UW", 6, "a union of mixed widths"), ("Pk", "struct Pk", 7, "a @packed struct"),
             ("FA", "struct FA", 7, "a struct with a member @align"), ("Box", "class Box", 6, "a plain class")]
    for name, needle, off, what in cases:
        h = hv(needle, off)
        want = "size %d bytes, align %d" % truth[name]
        check("hover layout: %s is the compiled size (%s)" % (what, want), want in h, h)
    h = hv("class Der", 6)
    want = "size %d bytes, align %d" % truth["Der"]
    check("hover layout: a class with a base is clang's layout of the emitted class (%s)" % want, want in h, h)
    h = hv("struct <T> Gen", 11)
    check("hover layout: a generic pattern shows no size (each instance has its own)", "struct <T> Gen" in h and "size " not in h, h)
    h = hv("class Box", 6)
    check("hover head: a member's attribute, as written", "    @copy pub fn Box(self, other: Self)\n" in h, h)
    check("hover head: an attribute's arguments, as written", '    @deprecated("use bump") pub fn old(self)\n' in h, h)
    check("hover head: a written @inout, and = default", "    pub fn bump(self, @inout x: i32)\n" in h and "    pub fn Box(self) = default\n" in h, h)
    check("hover head: no mode the source did not write", "@inout other" not in h, h)
    h = hv("pub fn Box(self, other", 7)
    check("hover head: the hovered declaration's own attribute", h.startswith("```kairo\n@copy pub fn Box(self, other: Self)\n"), h)
    h = hv("struct Pk", 7)
    check("hover head: a type's attribute and visibility", h.startswith("```kairo\n@packed pub struct Pk {"), h)
    h = hv("struct FA", 7)
    check("hover head: a field's attribute", "    @align(8) var b: u8\n" in h, h)
    c.stop()


INLAY_SRC = '''struct <T> Wrap { var v: T }

fn foo(arg: string) -> i32 { return 0 }
fn fb(blob: [const u8;]) -> i32 { return 0 }
fn two(first: string, second: string) -> i32 { return 0 }
fn fc(ch: char) -> i32 { return 0 }
fn deep() -> Wrap<Wrap<Wrap<Wrap<Wrap<Wrap<i32>>>>>> { return Wrap<Wrap<Wrap<Wrap<Wrap<Wrap<i32>>>>>>() }

fn main() -> i32 {
    var s = "x"
    var a = foo(f"")
    var b = foo(r"raw")
    var c = fb(b"by")
    var d = foo(f"a" + s)
    var e = two(s, rf"z")
    var f = foo(s)
    var g = fb(B"by")
    var h = foo("plain")
    var i = fc(r'x')
    var w = deep()
    return a + b + c + d + e + f + g + h
}
'''


def inlay_hints(exe, root):
    """Parameter hints sit before the whole argument, a text literal's prefix
    included; a type hint longer than inlayHintMaxLength is cut to it with an
    ellipsis and its full type is the tooltip."""
    X = "src/inlays.k"
    open(os.path.join(root, X), "w").write(INLAY_SRC)
    lines = INLAY_SRC.split("\n")

    def hints(options=None):
        c = Client(exe, root)
        c.start(options=options)
        c.open(X, INLAY_SRC)
        c.settle()
        r = c.request("textDocument/inlayHint", {"textDocument": {"uri": c.uri(X)}, "range": {}})
        c.stop()
        return r

    def before(rs, label, needle, off=0):
        l, ch = pos(INLAY_SRC, needle, off)
        return any(h["label"] == label and h["position"] == {"line": l, "character": ch} for h in rs)

    rs = hints()
    check("inlay: a hint goes before an f-string's prefix", before(rs, "arg:", 'foo(f""', 4), [(h["label"], h["position"]) for h in rs])
    check("inlay: ... an r-string's", before(rs, "arg:", 'foo(r"raw"', 4), rs)
    check("inlay: ... a bytes literal's", before(rs, "blob:", 'fb(b"by"', 3), rs)
    check("inlay: ... a two-letter prefix", before(rs, "second:", 'rf"z"'), rs)
    check("inlay: ... a prefixed literal that starts a larger expression", before(rs, "arg:", 'foo(f"a" + s', 4), rs)
    check("inlay: ... an upper-case prefix", before(rs, "blob:", 'fb(B"by"', 3), rs)
    check("inlay: ... a prefixed char literal", before(rs, "ch:", "fc(r'x'", 3), rs)
    check("inlay: a plain literal and a name keep their place", before(rs, "arg:", 'foo("plain"', 4) and before(rs, "first:", "two(s,", 4), rs)
    check("inlay: no hint inside a prefix", not any(lines[h["position"]["line"]][h["position"]["character"] - 1:h["position"]["character"]] in "fr" and lines[h["position"]["line"]][h["position"]["character"]] == '"' for h in rs if h["label"].endswith(":")), rs)

    deep = [h for h in rs if h["position"]["line"] == pos(INLAY_SRC, "var w")[0]]
    long_ty = "Wrap<Wrap<Wrap<Wrap<Wrap<Wrap<i32>>>>>>"
    check("inlay: a long type hint is cut to 39 characters with an ellipsis", len(deep) == 1 and deep[0]["label"].endswith("\u2026") and len(deep[0]["label"]) == 39, deep)
    check("inlay: ... its tooltip is the full type", deep and deep[0].get("tooltip", {}).get("value") == "```kairo\n" + long_ty + "\n```", deep)
    short = [h for h in rs if h["label"] == ": i32"]
    check("inlay: a short type hint is whole and still has its tooltip", short and "\u2026" not in short[0]["label"] and short[0]["tooltip"]["value"] == "```kairo\ni32\n```", short)
    check("inlay: a parameter hint has no tooltip", all("tooltip" not in h for h in rs if h["label"].endswith(":")), rs)
    rs = hints({"inlayHintMaxLength": 0})
    deep = [h for h in rs if h["position"]["line"] == pos(INLAY_SRC, "var w")[0]]
    check("inlay: inlayHintMaxLength 0 shows the whole type", deep and deep[0]["label"] == ": " + long_ty, deep)
    rs = hints({"inlayHintMaxLength": 10})
    deep = [h for h in rs if h["position"]["line"] == pos(INLAY_SRC, "var w")[0]]
    check("inlay: inlayHintMaxLength 10 cuts to 10 characters", deep and len(deep[0]["label"]) == 10 and deep[0]["label"].endswith("\u2026"), deep)
    os.remove(os.path.join(root, X))


# A file with a type error is never lowered: the enums are laid out alone, so
# an ADT, a `T?` field and what holds them still show their size. LAYOUT_ERR
# is the same program with the error left out; its truth is what it printed.
LAYOUT_ERR = '''import std::io

enum Op { Add { v: i32 }, Nop }
enum <T> Res { Ok { v: T }, Err { m: string } }
enum Big derives u64 { A = 1, B = 2 }
union UA { var o: i64; var d: f64 }
struct HasAdt { var o: Op; var a: u8 }
struct HasNull { var o: Op?; var a: u8 }
struct HasInst { var r: Res<i32>; var n: i32? }
class HasMix { var u: UA; var b: Big; var n: Res<i64>? }
enum Nest { A { r: HasNull }, B { o: Op } }
struct HasNest { var n: Nest }

fn main() -> i32 {
    io::println(f"Op {sizeof Op} {alignof Op}")
    io::println(f"Big {sizeof Big} {alignof Big}")
    io::println(f"UA {sizeof UA} {alignof UA}")
    io::println(f"HasAdt {sizeof HasAdt} {alignof HasAdt}")
    io::println(f"HasNull {sizeof HasNull} {alignof HasNull}")
    io::println(f"HasInst {sizeof HasInst} {alignof HasInst}")
    io::println(f"HasMix {sizeof HasMix} {alignof HasMix}")
    io::println(f"Nest {sizeof Nest} {alignof Nest}")
    io::println(f"HasNest {sizeof HasNest} {alignof HasNest}")
    return 0
}
'''

LAYOUT_ERR_TRUTH = {"Op": (8, 4), "Big": (8, 8), "UA": (8, 8), "HasAdt": (12, 4), "HasNull": (12, 4),
                    "HasInst": (32, 8), "HasMix": (48, 8), "Nest": (16, 4), "HasNest": (16, 4)}


def hover_layout_errors(exe, root):
    """The sizes of ADTs, nullables and the records holding them when the
    file has a type error (so it is not lowered)."""
    X = "src/layout_err.k"
    bad = LAYOUT_ERR + "\nfn broken() -> i32 {\n    return \"x\"\n}\n"
    open(os.path.join(root, X), "w").write(bad)
    truth = layout_truth(root, text=LAYOUT_ERR, truth=LAYOUT_ERR_TRUTH)
    c = Client(exe, root)
    c.start()
    c.open(X, bad)
    c.settle()
    hv = lambda needle, off: (c.request("textDocument/hover", c.at(X, *pos(bad, needle, off))) or {}).get("contents", {}).get("value", "")
    for name, needle, off, what in [("Op", "enum Op", 5, "an ADT"), ("Big", "enum Big", 5, "an enum with a wide tag"),
                                    ("UA", "union UA", 6, "a union"), ("HasAdt", "struct HasAdt", 7, "a struct with an ADT field"),
                                    ("HasNull", "struct HasNull", 7, "a struct with a nullable ADT field"),
                                    ("HasInst", "struct HasInst", 7, "a struct with a generic ADT instance and a `T?`"),
                                    ("HasMix", "class HasMix", 6, "a class with a union, an enum and a nullable instance"),
                                    ("Nest", "enum Nest", 5, "an ADT holding a record that holds an ADT"),
                                    ("HasNest", "struct HasNest", 7, "a record of that ADT")]:
        want = "size %d bytes, align %d" % truth[name]
        h = hv(needle, off)
        check("hover layout (file with an error): %s is the compiled size (%s)" % (what, want), want in h, h)
    c.stop()
    os.remove(os.path.join(root, X))


def styles(exe, root):
    """The style table's modifiers (section 5): what the server sends."""
    X = "src/styles.k"
    open(os.path.join(root, X), "w").write(STYLES)
    for want in (True, False):
        c = Client(exe, root)
        c.start(options={"highlightPanics": want})
        c.open(X, STYLES)
        c.settle()
        by = {(l, col): (w, ty, m) for l, col, w, ty, m in tokens(c, X, STYLES)}
        tok = lambda needle, off=0, nth=0: by.get(pos(STYLES, needle, off, nth), ("", "", set()))
        if want:
            check("styles: deprecated use is struck through", "deprecated" in tok("stale() +")[2], tok("stale() +"))
            check("styles: a plain call is not deprecated", "deprecated" not in tok("fresh() +")[2], tok("fresh() +"))
            check("styles: @inout marker mutates", "mutates" in tok("&n)")[2], tok("&n)"))
            check("styles: address of a mutable to a pointer parameter mutates", "mutates" in tok("&n)", 0, 1)[2], tok("&n)", 0, 1))
            check("styles: var binding is mutable", "mutable" in tok("n: i32")[2], tok("n: i32"))
            check("styles: const binding is not mutable", "mutable" not in tok("k: i32")[2], tok("k: i32"))
            check("styles: the unsafe keyword is unsafe", "unsafe" in tok("unsafe &n")[2], tok("unsafe &n"))
            check("styles: the operator unsafe permits is unsafe", "unsafe" in tok("unsafe &n", 7)[2], tok("unsafe &n", 7))
            # The `&` of a call argument carries its parameter's kind.
            amp = lambda needle, off: (tok(needle, off)[1], tok(needle, off)[2])
            t, m = amp("bump(&n)", 5)
            check("styles: & to @inout is an inout operator that mutates", t == "operator" and {"inout", "mutates"} <= m and "pointer" not in m, (t, m))
            t, m = amp("poke(&n)", 5)
            check("styles: & of a mutable to *T is a pointer that mutates", t == "operator" and {"pointer", "mutates"} <= m and not ({"inout", "unsafe", "readonly"} & m), (t, m))
            t, m = amp("peek(&n)", 5)
            check("styles: & to *const T is a readonly pointer, never mutates", t == "operator" and {"pointer", "readonly"} <= m and not ({"mutates", "inout", "unsafe"} & m), (t, m))
            t, m = amp("peek(&k)", 5)
            check("styles: & of a const to *const T is a readonly pointer", t == "operator" and {"pointer", "readonly"} <= m and "mutates" not in m, (t, m))
            t, m = amp("raw(unsafe &n)", 11)
            check("styles: unsafe & to unsafe *T is an unsafe pointer", t == "operator" and {"pointer", "unsafe"} <= m and not ({"mutates", "inout", "readonly"} & m), (t, m))
            t, m = amp("rawc(unsafe &n)", 12)
            check("styles: unsafe & to unsafe *const T is an unsafe readonly pointer", t == "operator" and {"pointer", "unsafe", "readonly"} <= m and "mutates" not in m, (t, m))
            t, m = amp("maybe(&n)", 6)
            check("styles: & to *T? is a pointer that mutates", t == "operator" and {"pointer", "mutates"} <= m, (t, m))
            t, m = amp("bump(&pr.a)", 5)
            check("styles: & of a field to @inout is inout", t == "operator" and {"inout", "mutates"} <= m, (t, m))
            t, m = amp("poke(&pr.b)", 5)
            check("styles: & of a field to *T is a pointer that mutates", t == "operator" and {"pointer", "mutates"} <= m, (t, m))
            t, m = amp("acc.add(&n", 8)
            check("styles: & to a method's @inout parameter is inout (self is not an argument)", t == "operator" and {"inout", "mutates"} <= m and "pointer" not in m, (t, m))
            t, m = amp("acc.add(&n, &pr.a)", 12)
            check("styles: & to a method's *T parameter is a pointer", t == "operator" and {"pointer", "mutates"} <= m and "inout" not in m, (t, m))
            t, m = amp("bump(x: &n)", 8)
            check("styles: a named argument's & to @inout is inout", t == "operator" and {"inout", "mutates"} <= m, (t, m))
            t, m = amp("two(q: &n", 7)
            check("styles: a reordered named argument is tagged by its own parameter (*const T)", t == "operator" and {"pointer", "readonly"} <= m and "mutates" not in m, (t, m))
            t, m = amp("p: &vs[0]", 3)
            check("styles: & of an element to *T is a pointer that mutates", t == "operator" and {"pointer", "mutates"} <= m and "readonly" not in m, (t, m))
            t, m = amp("peek_alias(&n)", 11)
            check("styles: & to an alias of *const T is a readonly pointer (the canonical type is read)", t == "operator" and {"pointer", "readonly"} <= m and "mutates" not in m, (t, m))
            t, m = amp("maybec(&n)", 7)
            check("styles: & to *const T? is a readonly pointer", t == "operator" and {"pointer", "readonly"} <= m and "mutates" not in m, (t, m))
            t, m = amp("Cell(&n, &k)", 5)
            check("styles: & to a constructor's @inout parameter is inout", t == "operator" and {"inout", "mutates"} <= m and "pointer" not in m, (t, m))
            t, m = amp("Cell(&n, &k)", 9)
            check("styles: & to a constructor's *const T parameter is a readonly pointer", t == "operator" and {"pointer", "readonly"} <= m and "mutates" not in m, (t, m))
            t, m = amp("unsafe *i32 = unsafe &n", 21)
            check("styles: an & that is not an argument carries no parameter kind", not ({"pointer", "inout"} & m), (t, m))
            # One storage kind per variable: eval, static, global, thread-local.
            kinds = {"constant", "static", "global", "threadLocal"}
            kind = lambda needle, off=0: tok(needle, off)[2] & kinds
            check("styles: an enum variant carries no storage kind", kind("Lit }") == set(), tok("Lit }"))
            check("styles: an eval value is constant only", kind("sx = 7") == {"constant"} and "readonly" in tok("sx = 7")[2], tok("sx = 7"))
            check("styles: a const local is readonly, not constant", kind("kc: i32") == set() and "readonly" in tok("kc: i32")[2], tok("kc: i32"))
            check("styles: a static local is static", kind("ls: i32") == {"static"}, tok("ls: i32"))
            check("styles: a static field is static", kind("ss: i32") == {"static"}, tok("ss: i32"))
            check("styles: a file-scope var is global", kind("gv: i32") == {"global"}, tok("gv: i32"))
            check("styles: a file-scope const is global and readonly", kind("gc: i32") == {"global"} and "readonly" in tok("gc: i32")[2], tok("gc: i32"))
            check("styles: a file-scope thread is threadLocal, not static", kind("gt: i32") == {"threadLocal"}, tok("gt: i32"))
            check("styles: a thread field is threadLocal, not static", kind("tl: i32") == {"threadLocal"}, tok("tl: i32"))
            check("styles: an eval field is constant only", kind("ev: i32") == {"constant"}, tok("ev: i32"))
            check("styles: a call to a panic function panics (asked for)", "panics" in tok("risky(1)")[2], tok("risky(1)"))
        else:
            check("styles: panics not sent unless asked", "panics" not in tok("risky(1)")[2], tok("risky(1)"))
        c.stop()


TEST_MEMBER = """class Flags {
    var bits: u32 = 0
    pub fn Flags(self) { }
    pub fn test(const self, i: u32) -> bool { return (self.bits & (1 as u32 << i)) != 0 }
}

fn probe() -> bool {
    var b = Flags()
    return b.test(3)
}

test "flags start clear" {
}
"""


MSTYLE_LIB = """pub macro twice!(x) {
    x + x
}
"""

MSTYLE = """import self::mstyle_lib::twice!

macro double!(x) {
    x + x
}

macro greeting! {
    "hello"
}

fn plain(x: i32) -> i32 { return x }

fn main() -> i32 {
    var a = double!(5)
    var g = greeting!
    var b = twice!(2)
    var s = stringify!(abc)
    var c = plain(1)
    if a != b { return 1 }
    return a + b + c
}
"""


def member_test_name(exe, root):
    """`test` naming a member is a method, not the test-block keyword."""
    X = "src/test_member.k"
    open(os.path.join(root, X), "w").write(TEST_MEMBER)
    c = Client(exe, root)
    c.start()
    c.open(X, TEST_MEMBER)
    c.settle()
    by = {(l, col): (w, ty, m) for l, col, w, ty, m in tokens(c, X, TEST_MEMBER)}
    tok = lambda needle, off=0, nth=0: by.get(pos(TEST_MEMBER, needle, off, nth), ("", "", set()))
    check("tokens: a method named test, declared", tok("test(const")[1] == "method", tok("test(const"))
    check("tokens: a method named test, called", tok("test(3)")[1] == "method", tok("test(3)"))
    check("tokens: a test block's test is a keyword", tok('test "flags')[1] == "keyword", tok('test "flags'))
    c.stop()


def macro_styles(exe, root):
    """A macro name and its `!` are one `macro` token, in the run's tokens and
    in the syntax-only pass's alike; a plain call is not a macro."""
    X, L = "src/mstyle.k", "src/mstyle_lib.k"
    open(os.path.join(root, L), "w").write(MSTYLE_LIB)
    open(os.path.join(root, X), "w").write(MSTYLE)
    c = Client(exe, root)
    c.start()
    c.open(X, MSTYLE)
    c.settle()

    def run(label, text, toks):
        by = {(l, col): (w, ty, m) for l, col, w, ty, m in toks}
        tok = lambda needle, off=0: by.get(pos(text, needle, off), ("", "", set()))
        w, t, m = tok("double!(5)")
        check(label + "a user macro invocation is one macro token with its !", (w, t) == ("double!", "macro") and not m, (w, t, m))
        w, t, m = tok("var g = greeting!", 8)
        check(label + "an invocation with no arguments is a macro", (w, t) == ("greeting!", "macro"), (w, t, m))
        w, t, m = tok("twice!(2)")
        check(label + "an imported macro's invocation is a macro", (w, t) == ("twice!", "macro") and "defaultLibrary" not in m, (w, t, m))
        w, t, m = tok("stringify!(abc)")
        check(label + "a builtin macro is a defaultLibrary macro", (w, t) == ("stringify!", "macro") and "defaultLibrary" in m, (w, t, m))
        w, t, m = tok("macro double!", 6)
        check(label + "a macro definition's name is a macro declaration", (w, t) == ("double!", "macro") and "declaration" in m, (w, t, m))
        w, t, m = tok("import self::mstyle_lib::twice!", 25)
        check(label + "an imported macro's name in the import is a macro", (w, t) == ("twice!", "macro"), (w, t, m))
        w, t, m = tok("plain(1)")
        check(label + "a plain call is not a macro", t != "macro", (w, t, m))
        w, t, m = tok("a != b", 0)
        check(label + "x != y is not a macro", t != "macro", (w, t, m))

    run("macro styles: ", MSTYLE, tokens(c, X, MSTYLE))
    # A file that never parsed has no index: its tokens are the raw lex's.
    B = "src/mstyle_broken.k"
    broken = MSTYLE + "fn half( {\n"
    open(os.path.join(root, B), "w").write(broken)
    c.open(B, broken)
    c.settle()
    r = c.request("textDocument/semanticTokens/full", {"textDocument": {"uri": c.uri(B)}}, raw=True)
    lx = decode(r["data"], broken) if isinstance(r, dict) and "data" in r else []
    check("macro styles (syntax-only pass): the answer is the raw lex's (no identifier classified)",
          lx and not any(ty == "function" for _, _, _, ty, _ in lx), lx[:12])
    run("macro styles (syntax-only pass): ", broken, lx)
    c.stop()
    for f in (X, L, B):
        os.remove(os.path.join(root, f))


def interfaces(exe, root):
    """Generate interface for 'Name': the edit, applied, still type-checks."""
    c = Client(exe, root)
    c.start()
    X = "src/iface.k"
    open(os.path.join(root, X), "w").write(IFACE)
    c.open(X, IFACE)
    c.settle()
    l, ch = pos(IFACE, "class Counter", 7)
    rng = {"start": {"line": l, "character": ch}, "end": {"line": l, "character": ch}}
    acts = c.request("textDocument/codeAction", {"textDocument": {"uri": c.uri(X)}, "range": rng, "context": {"diagnostics": []}}) or []
    gen = next((a for a in acts if a["title"] == "Generate interface for 'Counter'"), None)
    check("interface: offered on a class name, as refactor.extract", gen and gen["kind"] == "refactor.extract", acts)
    l2, ch2 = pos(IFACE, "pub var n", 9)
    acts2 = c.request("textDocument/codeAction", {"textDocument": {"uri": c.uri(X)}, "range": {"start": {"line": l2, "character": ch2}, "end": {"line": l2, "character": ch2}}, "context": {"diagnostics": []}}) or []
    check("interface: not offered off a type name", not any(a["title"].startswith("Generate interface") for a in acts2), acts2)
    if gen:
        edits = list(gen["edit"]["changes"].values())[0]
        new = apply_edits(IFACE, edits)
        body = new[new.find("pub interface ICounter"):]
        body = body[:body.find("}") + 1]
        check("interface: public instance methods with their docs and exact signatures",
              "    /// Adds one.\n    fn bump(self)\n" in body and "fn <T> add(self, v: T) -> i32 requires sizeof(T) > 4" in body
              and "fn get(const self) -> i32" in body, body)
        check("interface: no constructor, destructor, static, private or extension method",
              all(w not in body for w in ("Counter(self)", "finally", "zero", "hidden", "twice")), body)
        check("interface: a bare-panic method is left out with a note", "// risky:" in body and "fn risky" not in body, body)
        check("interface: above the class and its doc, and the class gains impl",
              "}\n\n/// A counter.\npub class Counter impl ICounter {" in new, new[:400])
        c.change(X, 2, new)
        c.settle()
        ds = [x for x in (c.diagnostics(X) or []) if x.get("severity") == 1]
        check("interface: the edited file still type-checks", not ds, ds)
        l3, ch3 = pos(new, "class Other", 7)
        acts3 = c.request("textDocument/codeAction", {"textDocument": {"uri": c.uri(X)}, "range": {"start": {"line": l3, "character": ch3}, "end": {"line": l3, "character": ch3}}, "context": {"diagnostics": []}}) or []
        g3 = next((a for a in acts3 if a["title"].startswith("Generate interface")), None)
        txt = "".join(e["newText"] for e in list(g3["edit"]["changes"].values())[0]) if g3 else ""
        check("interface: IName taken, so NameInterface", "pub interface OtherInterface {" in txt and "impl OtherInterface" in txt, acts3)
    check("interface: clean shutdown", c.stop() == 0)


BR_A = """/// Adds.
pub fn add(a: i32, b: i32) -> i32 {
    return a + b
}

pub struct Point {
    pub var x: i32
    pub var y: i32
}
"""

BR_B = """#include "a.k"

int use() { return a::add(1, 2); }
"""


def bundled_clang(exe):
    c = os.path.join(os.path.dirname(exe), "clang++")
    return c if os.path.exists(c) else shutil.which("clang++")


def wait_for(pred, seconds, c=None):
    end = time.time() + seconds
    while time.time() < end:
        if pred():
            return True
        if c:
            c.pump(0.2)
        else:
            time.sleep(0.2)
    return pred()


def process_gone(pid):
    """Whether the process pid has ended: no such process, or a zombie its parent has
    not reaped yet (Linux /proc)."""
    try:
        return open("/proc/%d/stat" % pid).read().rsplit(")", 1)[-1].split()[0] == "Z"
    except OSError:
        return True


def bridge(exe, base):
    """The clangd bridge (section 15): a.k, b.cc including it, and
    compile_commands.json; the header and the overlay, an edit through
    didChange, the bundled clang through the overlay, and clangd if present."""
    root = os.path.realpath(os.path.join(base, "bridge"))
    os.makedirs(root)
    open(os.path.join(root, "a.k"), "w").write(BR_A)
    open(os.path.join(root, "b.cc"), "w").write(BR_B)
    json.dump([{"directory": root, "file": "b.cc", "command": "clang++ -std=c++20 -c b.cc"}],
              open(os.path.join(root, "compile_commands.json"), "w"))
    cache = os.path.join(root, ".kairo", "clangd")
    ov, hdr, ak = os.path.join(cache, "overlay.yaml"), os.path.join(cache, "a.hh"), os.path.join(root, "a.k")
    read = lambda p: open(p).read() if os.path.exists(p) else ""
    c = Client(exe, root)
    c.start()
    ok = wait_for(lambda: os.path.exists(ov) and os.path.exists(hdr), 90, c)
    check("bridge: header and overlay written for the .k file b.cc includes", ok, os.listdir(root))
    h = read(hdr)
    lines = h.split("\n")
    at = next((i for i, l in enumerate(lines) if "add(signed int a" in l), -1)
    # clangd reports physical lines, so each declaration sits on the
    # physical line it has in a.k (add: line 2), and what the emitter invents
    # is in a.hh.prelude, included from line 1.
    check("bridge: add is on the header's physical line 2, its line in a.k", at == 1, lines[:3])
    check("bridge: invented text is in the prelude, included from line 1",
          lines[0] == '#include "%s.prelude"' % hdr and "#pragma once" in read(hdr + ".prelude"), lines[:2])
    o = read(ov)
    check("bridge: overlay maps a.k to its header, external names off at the top and per entry",
          ("'name': '%s'" % ak) in o and ("'external-contents': '%s'" % hdr) in o
          and "'use-external-names': false" in o and "'use-external-name': false" in o, o)
    # The .clangd is written after the overlay.
    cdp = os.path.join(root, ".clangd")
    seen_cd = [""]

    def clangd_written():
        seen_cd[0] = read(cdp)
        return ("-ivfsoverlay, '%s'" % ov) in seen_cd[0]
    wait_for(clangd_written, 60, c)
    cd = seen_cd[0]
    check("bridge: a .clangd fragment adds -ivfsoverlay", cd.startswith("# Written by kals") and ("-ivfsoverlay, '%s'" % ov) in cd, cd)
    mt = os.path.getmtime(ov)
    # An edit of the buffer, not saved: the header follows it.
    c.open("a.k", BR_A)
    edited = "pub fn twice(v: i32) -> i32 {\n    return v * 2\n}\n\n" + BR_A
    c.change("a.k", 2, edited)
    # The header the check reads is the one the wait saw.
    seen = [""]

    def regenerated():
        seen[0] = read(hdr)
        return "twice(signed int v)" in seen[0]
    ok = wait_for(regenerated, 60, c)
    h2 = seen[0].split("\n")
    at2 = next((i for i, l in enumerate(h2) if "add(signed int a" in l), -1)
    check("bridge: an unsaved edit regenerates the header, add moves to physical line 6", ok and at2 == 5, h2[:8])
    check("bridge: overlay not rewritten when the set of files did not change", os.path.getmtime(ov) == mt)
    # A buffer that does not parse keeps the last good header.
    good = read(hdr)
    c.change("a.k", 3, edited + "\npub fn broken( {\n")
    c.pump(3)
    check("bridge: a .k that does not parse keeps its last good header", read(hdr) == good)
    c.change("a.k", 4, edited)
    open(ak, "w").write(edited)
    c.pump(2)
    cl = bundled_clang(exe)
    if cl:
        r = subprocess.run([cl, "-std=c++20", "-fsyntax-only", "-ivfsoverlay", ov, "-I" + cache, os.path.join(root, "b.cc")], capture_output=True, text=True)
        check("bridge: clang resolves #include \"a.k\" through the overlay", r.returncode == 0, r.stderr[-800:])
        bad = os.path.join(root, "bad.cc")
        open(bad, "w").write('#include "a.k"\nint f() { return a::add("x", 2); }\n')
        r = subprocess.run([cl, "-std=c++20", "-fsyntax-only", "-ivfsoverlay", ov, "-I" + cache, bad], capture_output=True, text=True)
        check("bridge: clang names a.k:6 for add (#line + external names off)", ("%s:6:" % ak) in r.stderr, r.stderr[-800:])
        os.remove(bad)
    check("bridge: clean shutdown", c.stop() == 0)
    cdx = find_clangd()
    if not cdx:
        # Without clangd, what its jump reads: the physical line of add in the
        # header (0-based 5) is its line in the saved a.k.
        h3 = read(hdr).split("\n")
        at3 = next((i for i, l in enumerate(h3) if "add(signed int a" in l), -1)
        check("bridge: (no clangd) add's physical header line is its a.k line", at3 == 5, h3[:8])
        return
    d = ClangdClient(cdx, root)
    d.start()
    d.notify("textDocument/didOpen", {"textDocument": {"uri": d.uri("b.cc"), "languageId": "cpp", "version": 1, "text": BR_B}})
    l, ch = pos(BR_B, "add(", 1)
    r = d.request("textDocument/definition", d.at("b.cc", l, ch), timeout=90)
    r = r if isinstance(r, list) else ([r] if r else [])
    check("bridge: clangd's definition of a::add is in a.k, not the header",
          bool(r) and r[0].get("uri", r[0].get("targetUri")) == "file://" + ak, r)
    # clangd reports the header's physical line and ignores #line:
    # the layout puts add on its a.k line (6, 0-based 5).
    line = (r[0].get("range") or r[0].get("targetSelectionRange"))["start"]["line"] if r else -1
    check("bridge: clangd's line for a::add is its a.k line (5)", line == 5, line)
    d.stop()


# A .k realistic enough that its header's prelude pulls in the runtime
# (rt/*.h), a std module's C header and a standard C++ header: the case the
# tiny a.k above never reached.
BR_REAL_K = """import std::io::{
    println,
}

ffi "c++" import "vector"

pub struct Pt { var x: i32; var y: i32 }

pub class Box {
    pub var v: i32
    pub fn Box(self) = default
    pub fn Box(self, v: i32) {
        self.v = v
    }
}

pub fn is_zero(x: i32) -> bool { return x == 0 }

fn hidden(x: i32) -> bool { return false }

fn main() -> i32 {
    var vec = cxx::std::vector<Box>()
    vec.push_back(Box(10))
    println(f"{is_zero(vec[0].v)}")
    return 0
}
"""
BR_REAL_MAIN = """#include "test.k"
#include <vector>

int main() {
    std::vector<test::Box> v;
    v.push_back(test::Box(3));
    return test::is_zero(v[0].v) ? 0 : 1;
}
"""
BR_REAL_BAD = """#include "test.k"

int f() { return test::is_zero(0) + test::hidden(1); }
"""
BR_REAL_C = "int plain(void) { return 0; }\n"


def clangd_add_words(text):
    """The `Add:` words of each fragment of a .clangd, as (path regexes or
    None, words): enough YAML for what kals writes."""
    import re
    out = []
    for frag in text.split("\n---\n"):
        pm = re.search(r"PathMatch: \[(.*)\]", frag)
        ad = re.search(r"Add: \[(.*)\]", frag)
        word = lambda m: m.group(1).replace("''", "'") if m.group(1) is not None else m.group(2)
        split = lambda t: [word(m) for m in re.finditer(r"'((?:[^']|'')*)'|([^,\s]+)", t)]
        if ad:
            out.append((split(pm.group(1)) if pm else None, split(ad.group(1))))
    return out


def bridge_real(exe, base):
    """The clangd bridge on a real file: the header's prelude needs
    kcc's roots (the runtime's rt/*.h, the sysroot's libc++), which the
    .clangd gives the sources that include a .k and nothing else; bundled
    clang with exactly those words and, when present, clangd itself report
    what kcc does and jump into the .k file. Then the hint for a .clangd a
    person wrote: said once, and not at all when it has the flags."""
    root = os.path.realpath(os.path.join(base, "bridge_real"))
    os.makedirs(root)
    files = {"test.k": BR_REAL_K, "main.cc": BR_REAL_MAIN, "bad.cc": BR_REAL_BAD, "plain.c": BR_REAL_C}
    for n, t in files.items():
        open(os.path.join(root, n), "w").write(t)
    cache = os.path.join(root, ".kairo", "clangd")
    hdr, cdf, tk = os.path.join(cache, "test.hh"), os.path.join(root, ".clangd"), os.path.join(root, "test.k")
    read = lambda p: open(p).read() if os.path.exists(p) else ""
    c = Client(exe, root)
    c.start()
    ok = wait_for(lambda: "PathMatch" in read(cdf) and "bad" in read(cdf), 120, c)
    c.pump(1)
    check("bridge real: .clangd scopes kcc's flags to the sources that include a .k", ok, read(cdf))
    check("bridge real: the prelude needs the runtime root (rt/ includes)", '"rt/' in read(hdr + ".prelude"), read(hdr + ".prelude")[:300])
    frags = clangd_add_words(read(cdf))
    glob_w = [w for pm, ws in frags if pm is None for w in ws]
    scoped = [(pm, ws) for pm, ws in frags if pm is not None]
    pms = scoped[0][0] if scoped else []
    kw = scoped[0][1] if scoped else []
    check("bridge real: PathMatch names main.cc and bad.cc, not plain.c",
          sorted(pms) == ["bad\\.cc", "main\\.cc"], pms)
    check("bridge real: kcc's words carry a libc++ root, the runtime root and -std, no action or input",
          any(w.endswith("/c++/v1") for w in kw) and "-I" in kw and any(w.startswith("-std=") for w in kw)
          and not any(w in ("-c", "-o", "-fsyntax-only", "-x") for w in kw), kw)
    c.stop()
    cl = bundled_clang(exe)
    if cl:
        run = lambda f: subprocess.run([cl, "-fsyntax-only"] + glob_w + kw + [os.path.join(root, f)], capture_output=True, text=True, cwd=root)
        r = run("main.cc")
        check("bridge real: bundled clang accepts main.cc with the .clangd words", r.returncode == 0, r.stderr[-1500:])
        r = run("bad.cc")
        check("bridge real: bundled clang reports only test::hidden (not pub) in bad.cc",
              r.returncode != 0 and r.stderr.count("error:") == 1 and "hidden" in r.stderr, r.stderr[-1500:])
    cdx = find_clangd()
    if cdx:
        d = ClangdClient(cdx, root)
        d.start()
        for n in ("main.cc", "bad.cc", "plain.c"):
            d.notify("textDocument/didOpen", {"textDocument": {"uri": d.uri(n), "languageId": "c" if n.endswith(".c") else "cpp", "version": 1, "text": files[n]}})
        ok = wait_for(lambda: all(d.diagnostics(n) is not None for n in ("main.cc", "bad.cc", "plain.c")), 120, d)
        dm, db, dc = d.diagnostics("main.cc"), d.diagnostics("bad.cc"), d.diagnostics("plain.c")
        # Every diagnostic, not only errors: a warning from the generated
        # header or its prelude would be one kcc never gives.
        check("bridge real: clangd reports nothing in main.cc", ok and dm == [], dm)
        check("bridge real: clangd reports exactly test::hidden in bad.cc",
              db is not None and len(db) == 1 and "hidden" in db[0]["message"], db)
        check("bridge real: clangd reports nothing in plain.c (kcc's -std is scoped away)", dc == [], dc)
        kl = BR_REAL_K.split("\n")
        for needle, decl in (("is_zero(", "pub fn is_zero"), ("Box>", "pub class Box")):
            l, ch = pos(BR_REAL_MAIN, needle, 0)
            r = d.request("textDocument/definition", d.at("main.cc", l, ch), timeout=90)
            r = r if isinstance(r, list) else ([r] if r else [])
            want = next(i for i, x in enumerate(kl) if x.startswith(decl))
            got = (r[0].get("uri", r[0].get("targetUri")), (r[0].get("range") or r[0].get("targetSelectionRange"))["start"]["line"]) if r else None
            check("bridge real: clangd's definition of test::%s is test.k line %d" % (needle.rstrip("(>"), want + 1),
                  got == ("file://" + tk, want), got)
        d.stop()
    else:
        print("note: no clangd on PATH; the clangd checks of bridge real were skipped")

    # A .clangd a person wrote: never touched; the lines to add are said
    # once however many bridge passes run, and not at all when present.
    def hints_with(user_text, label, want):
        open(cdf, "w").write(user_text)
        c = Client(exe, root)
        c.start()
        c.open("test.k", BR_REAL_K)
        wait_for(lambda: False, 6, c)
        hints = lambda: [n for n in c.notes if n["method"] in ("window/logMessage", "window/showMessage")
                         and "for clangd to resolve them" in n["params"]["message"]]
        for v in (2, 3):
            c.change("test.k", v, BR_REAL_K + "\npub fn extra%d() -> i32 { return %d }\n" % (v, v))
            wait_for(lambda: ("extra%d" % v) in read(hdr), 60, c)
            c.pump(1)
        # The hint is said by the bridge pass after a header job, which may
        # land after the header it waited for.
        if want:
            wait_for(lambda: len(hints()) >= want, 30, c)
        hs = hints()
        c.stop()
        check("bridge real: " + label, len(hs) == want and read(cdf) == user_text, [h["params"]["message"][:300] for h in hs])
        return hs

    ov = os.path.join(cache, "overlay.yaml")
    hs = hints_with("CompileFlags:\n  Add: [-ivfsoverlay, %s]\n" % ov,
                    "an overlay-only .clangd a person wrote gets the missing lines once, over several passes", 1)
    if hs:
        msg = hs[0]["params"]["message"]
        frag = msg[msg.index(":\n") + 2:]
        hints_with("# mine\n" + frag, "a .clangd a person wrote that has every flag gets no hint", 0)


# Doc comments reach the generated header. box.k's class doc opens the
# file (lines 1-4), where the header's prelude include and pragma sit, so it
# goes on the forward declaration in the prelude; the method's and the
# function's fit on their own lines. pair.k's class doc sits lower and fits.
BR_DOC_BOX = """/// # This is a comment
///
/// - Params:
/// idk
pub class Box {
    pub var v: i32
    pub fn Box(self) = default
    /// Adds two boxes.
    pub fn op + (self, const other: Self) -> Self { var r = Box(); r.v = self.v + other.v; return r }
}
/// True when x is zero.
pub fn is_zero(x: i32) -> bool { return x == 0 }
"""
BR_DOC_PAIR = """// The class doc below has room above the class in the header.

/// A pair of ints, documented in place.
///
/// Second paragraph.
pub struct Pair { pub var a: i32; pub var b: i32 }
"""
# An enum and a union with a documented field. An enum's variants share the
# enum's header line, so their docs are not carried (a limit, not checked).
BR_DOC_KINDS = """// kinds: an enum and a union.

/// A colour.
pub enum Color {
    Red,
    Green,
}

/// Raw bits.
pub union Bits {
    /// As an int.
    pub var i: i32
    pub var f: f32
}
"""
BR_DOC_USE = """#include "box.k"
#include "pair.k"
#include "kinds.k"
int main() { box::Box a; a.v = 1; box::Box c = a + a; pair::Pair p; p.a = 0; kinds::Color k = kinds::Color::Red; kinds::Bits u; u.i = 0;
             return box::is_zero(c.v) ? p.a + u.i + (int)k : 1; }
"""


def bridge_docs(exe, base):
    """A `///` doc above an exported declaration is above it in the
    overlay header, on its .k lines (never shifting a declaration), or on
    the class's forward declaration in the prelude when those lines are
    taken; clangd's hover from C++ shows it."""
    root = os.path.realpath(os.path.join(base, "bridge_docs"))
    os.makedirs(root)
    files = {"box.k": BR_DOC_BOX, "pair.k": BR_DOC_PAIR, "kinds.k": BR_DOC_KINDS, "use.cc": BR_DOC_USE}
    for n, t in files.items():
        open(os.path.join(root, n), "w").write(t)
    cache = os.path.join(root, ".kairo", "clangd")
    read = lambda p: open(p).read() if os.path.exists(p) else ""
    bh, ph = os.path.join(cache, "box.hh"), os.path.join(cache, "pair.hh")
    c = Client(exe, root)
    c.start()
    ok = wait_for(lambda: all(n in read(os.path.join(cache, "overlay.yaml")) for n in ("pair.k", "box.k", "kinds.k")), 120, c)
    c.pump(1)
    c.stop()
    check("bridge docs: both headers mapped", ok, os.listdir(cache) if os.path.isdir(cache) else root)
    B, P = read(bh).split("\n"), read(ph).split("\n")
    bl, pl = BR_DOC_BOX.split("\n"), BR_DOC_PAIR.split("\n")
    # Each doc line on its own .k line, the declaration right below it.
    check("bridge docs: the method's doc is on its box.k line, above the method",
          len(B) > 8 and B[7].strip() == "/// Adds two boxes." and "operator+" in B[8], B[6:10])
    check("bridge docs: the function's doc is on its box.k line, above it, the namespace opener above that",
          len(B) > 11 and B[10].strip() == "/// True when x is zero." and "is_zero(" in B[11]
          and B[11].lstrip().startswith("__attribute__") and B[9].strip().endswith("namespace box {"), B[8:12])
    check("bridge docs: the class doc that cannot fit (lines 1-4) is on its forward declaration in the prelude",
          "/// # This is a comment\n    ///\n    /// - Params:\n    /// idk\n    class Box;" in read(bh + ".prelude")
          and "This is a comment" not in read(bh), read(bh + ".prelude")[-200:])
    check("bridge docs: pair's class doc is on lines 3-5 of the header, the struct on line 6",
          len(P) > 5 and [x.strip() for x in P[2:5]] == [x for x in pl[2:5]] and "struct Pair" in P[5]
          and "#line" not in "".join(P[2:5]), P[:7])
    cdx = find_clangd()
    if not cdx:
        print("note: no clangd on PATH; the hover checks of bridge docs were skipped")
        return
    d = ClangdClient(cdx, root)
    d.start()
    d.notify("textDocument/didOpen", {"textDocument": {"uri": d.uri("use.cc"), "languageId": "cpp", "version": 1, "text": BR_DOC_USE}})
    wait_for(lambda: d.diagnostics("use.cc") is not None, 120, d)
    check("bridge docs: clangd reports nothing in use.cc", d.diagnostics("use.cc") == [], d.diagnostics("use.cc"))
    for needle, off, want in (("Box a", 0, "# This is a comment"), ("Box a", 0, "- Params:"), ("+ a", 0, "Adds two boxes."),
                              ("is_zero", 0, "True when x is zero."), ("Pair p", 0, "A pair of ints, documented in place."),
                              ("Color k", 0, "A colour."), ("Bits u", 0, "Raw bits."), ("i = 0", 0, "As an int.")):
        l, ch = pos(BR_DOC_USE, needle, off)
        got = ""
        # The header's preamble may still be building: ask again, bounded.
        end = time.time() + 60
        while time.time() < end:
            r = d.request("textDocument/hover", d.at("use.cc", l, ch), timeout=60)
            got = ((r or {}).get("contents") or {}).get("value", "")
            if want in got:
                break
            d.pump(0.5)
        check("bridge docs: clangd's hover on %s shows %r" % (needle.split(" ")[0], want), want in got, got[:300])
    l, ch = pos(BR_DOC_USE, "is_zero")
    r = d.request("textDocument/definition", d.at("use.cc", l, ch), timeout=60)
    r = r if isinstance(r, list) else ([r] if r else [])
    line = (r[0].get("range") or r[0].get("targetSelectionRange"))["start"]["line"] if r else -1
    check("bridge docs: clangd's definition of is_zero is still box.k line 12", line == 11, r)
    d.stop()


# An enum's variants each on their own .k line (the enum's `};` is
# anchored at the enum, so each variant needs its own line), and a
# function above the types it names moved up past the enum's niche
# specialization (which used to bar every prototype above it).
BR_LAY_K = """// layout probe: enum variants, functions on either side of the types.

/// Picks a colour.
pub fn pick(c: Color) -> i32 { return 1 }

/// A colour.
pub enum Color {
    /// The red one.
    Red,
    /// The green one.
    Green,
}

pub class Holder {
    pub var c: i32
    pub fn Holder(self) = default
}

/// After the class.
pub fn after(h: Holder) -> i32 { return 3 }
"""
BR_LAY_USE = """#include "lay.k"
int main() { lay::Color k = lay::Color::Green; lay::Holder h; return lay::pick(k) + lay::after(h); }
"""


def bridge_layout(exe, base):
    """Clangd's definition of an enum variant, of a function declared
    above the enum it names and of one declared after a class is its own
    .k line; hover on a variant shows the variant's doc."""
    root = os.path.realpath(os.path.join(base, "bridge_layout"))
    os.makedirs(root)
    for n, t in (("lay.k", BR_LAY_K), ("use.cc", BR_LAY_USE)):
        open(os.path.join(root, n), "w").write(t)
    cache = os.path.join(root, ".kairo", "clangd")
    read = lambda p: open(p).read() if os.path.exists(p) else ""
    c = Client(exe, root)
    c.start()
    ok = wait_for(lambda: "lay.k" in read(os.path.join(cache, "overlay.yaml")), 120, c)
    c.pump(1)
    c.stop()
    check("bridge layout: the header is mapped", ok, os.listdir(cache) if os.path.isdir(cache) else root)
    H, kl = read(os.path.join(cache, "lay.hh")).split("\n"), BR_LAY_K.split("\n")
    line_of = lambda s: next(i for i, x in enumerate(kl) if x.strip().startswith(s))
    check("bridge layout: each variant on its .k line, its doc above it",
          len(H) > 10 and H[line_of("Red")].strip().startswith("Red") and H[line_of("Green")].strip().startswith("Green")
          and H[line_of("/// The green one.")].strip() == "/// The green one.", H[5:12])
    cdx = find_clangd()
    if not cdx:
        print("note: no clangd on PATH; the clangd checks of bridge layout were skipped")
        return
    d = ClangdClient(cdx, root)
    d.start()
    d.notify("textDocument/didOpen", {"textDocument": {"uri": d.uri("use.cc"), "languageId": "cpp", "version": 1, "text": BR_LAY_USE}})
    wait_for(lambda: d.diagnostics("use.cc") is not None, 120, d)
    check("bridge layout: clangd reports nothing in use.cc", d.diagnostics("use.cc") == [], d.diagnostics("use.cc"))
    for needle, decl in (("Green;", "Green,"), ("pick(", "pub fn pick"), ("after(", "pub fn after")):
        l, ch = pos(BR_LAY_USE, needle)
        r = d.request("textDocument/definition", d.at("use.cc", l, ch), timeout=60)
        r = r if isinstance(r, list) else ([r] if r else [])
        got = (r[0].get("uri", r[0].get("targetUri")), (r[0].get("range") or r[0].get("targetSelectionRange"))["start"]["line"]) if r else None
        want = line_of(decl)
        check("bridge layout: clangd's definition of %s is lay.k line %d" % (needle.rstrip("(;"), want + 1),
              got == ("file://" + os.path.join(root, "lay.k"), want), got)
    l, ch = pos(BR_LAY_USE, "Green;")
    got, end = "", time.time() + 60
    while time.time() < end:
        r = d.request("textDocument/hover", d.at("use.cc", l, ch), timeout=60)
        got = ((r or {}).get("contents") or {}).get("value", "")
        if "The green one." in got:
            break
        d.pump(0.5)
    check("bridge layout: clangd's hover on a variant shows its doc", "The green one." in got, got[:300])
    d.stop()


BR_BOD_K = """// layout probe: definitions the emitter writes out of line.

pub class Counter {
    pub var n: i32
    pub fn Counter(self) = default

    /// Its count.
    pub inline fn count(const self) -> i32 { return self.n }
}

/// The first of two.
pub fn <T> first(a: T, b: T) -> T { return a }

extend i32 {
    /// Twice the value.
    pub inline fn twice(const self) -> i32 { return self * 2 }
}

/// A square, at compile time.
pub eval fn square(x: i32) -> i32 { return x * x }
"""
BR_BOD_USE = """#include "bod.k"
static_assert(bod::square(3) == 9);
int main() { bod::Counter c; int v = 2; return c.count() + bod::first(1, 2) + bod::__kairo_ext_i32::twice(&v); }
"""


def bridge_bodies(exe, base):
    """Clangd's definition of an inline method, a function template and
    an extend block's function is its own .k line (the header leaves out the
    bodies the emitter writes after every class), its hover keeps the doc,
    and a consteval function C++ evaluates keeps its body."""
    root = os.path.realpath(os.path.join(base, "bridge_bodies"))
    os.makedirs(root)
    for n, t in (("bod.k", BR_BOD_K), ("use.cc", BR_BOD_USE)):
        open(os.path.join(root, n), "w").write(t)
    cache = os.path.join(root, ".kairo", "clangd")
    read = lambda p: open(p).read() if os.path.exists(p) else ""
    c = Client(exe, root)
    c.start()
    ok = wait_for(lambda: "bod.k" in read(os.path.join(cache, "overlay.yaml")), 120, c)
    c.pump(1)
    c.stop()
    check("bridge bodies: the header is mapped", ok, os.listdir(cache) if os.path.isdir(cache) else root)
    cdx = find_clangd()
    if not cdx:
        print("note: no clangd on PATH; the clangd checks of bridge bodies were skipped")
        return
    kl = BR_BOD_K.split("\n")
    line_of = lambda s: next(i for i, x in enumerate(kl) if x.strip().startswith(s))
    d = ClangdClient(cdx, root)
    d.start()
    d.notify("textDocument/didOpen", {"textDocument": {"uri": d.uri("use.cc"), "languageId": "cpp", "version": 1, "text": BR_BOD_USE}})
    wait_for(lambda: d.diagnostics("use.cc") is not None, 120, d)
    check("bridge bodies: clangd reports nothing in use.cc (the static_assert holds)",
          d.diagnostics("use.cc") == [], d.diagnostics("use.cc"))
    for needle, decl in (("count(", "pub inline fn count"), ("first(", "pub fn <T> first"), ("twice(", "pub inline fn twice")):
        l, ch = pos(BR_BOD_USE, needle)
        r = d.request("textDocument/definition", d.at("use.cc", l, ch), timeout=60)
        r = r if isinstance(r, list) else ([r] if r else [])
        got = (r[0].get("uri", r[0].get("targetUri")), (r[0].get("range") or r[0].get("targetSelectionRange"))["start"]["line"]) if r else None
        want = line_of(decl)
        check("bridge bodies: clangd's definition of %s is bod.k line %d" % (needle.rstrip("("), want + 1),
              got == ("file://" + os.path.join(root, "bod.k"), want), got)
    l, ch = pos(BR_BOD_USE, "count(")
    got, end = "", time.time() + 60
    while time.time() < end:
        r = d.request("textDocument/hover", d.at("use.cc", l, ch), timeout=60)
        got = ((r or {}).get("contents") or {}).get("value", "")
        if "Its count." in got:
            break
        d.pump(0.5)
    check("bridge bodies: clangd's hover on the inline method shows its doc", "Its count." in got, got[:300])
    d.stop()


def overlay_entries(text):
    """{.k path: header} of an overlay.yaml kals wrote."""
    import re
    q = lambda s: s.replace("''", "'")
    return {q(m.group(1)): q(m.group(2)) for m in re.finditer(r"'name': '((?:[^']|'')*)', 'external-contents': '((?:[^']|'')*)'", text)}


def bridge_shared(exe, base):
    """overlay.yaml is shared by every kals on a root (two editors).
    A rewrite keeps the entries another process (or an earlier session)
    wrote while their .k and header exist, drops the ones that are gone,
    puts back its own when another process's write lost them, and two
    processes settle on one file instead of taking turns."""
    root = os.path.realpath(os.path.join(base, "bridge_shared"))
    cache = os.path.join(root, ".kairo", "clangd")
    os.makedirs(cache)
    for n in ("sa", "sb", "other"):
        open(os.path.join(root, n + ".k"), "w").write("pub fn %s_f(x: i32) -> i32 { return x }\n" % n)
    open(os.path.join(root, "x.cc"), "w").write('#include "sa.k"\nint x() { return sa::sa_f(1); }\n')
    open(os.path.join(root, "y.cc"), "w").write('#include "sb.k"\nint y() { return sb::sb_f(1); }\n')
    ov = os.path.join(cache, "overlay.yaml")
    read = lambda p: open(p).read() if os.path.exists(p) else ""
    k = lambda n: os.path.join(root, n + ".k")
    # What another kals (or an earlier session) left: other.k, whose header
    # exists, and gone.k, whose header does not.
    open(os.path.join(cache, "other.hh"), "w").write("#pragma once\nnamespace other { int other_f(int x); }\n")
    open(k("gone"), "w").write("pub fn g() {}\n")
    prior = ("{\n  'version': 0,\n  'case-sensitive': 'true',\n  'use-external-names': false,\n  'roots': [\n"
             "    { 'type': 'file', 'name': '%s', 'external-contents': '%s', 'use-external-name': false },\n"
             "    { 'type': 'file', 'name': '%s', 'external-contents': '%s', 'use-external-name': false }\n  ]\n}\n"
             % (k("other"), os.path.join(cache, "other.hh"), k("gone"), os.path.join(cache, "gone.hh")))
    open(ov, "w").write(prior)
    c = Client(exe, root)
    c.start()
    ents = lambda: overlay_entries(read(ov))
    ok = wait_for(lambda: k("sa") in ents() and k("sb") in ents(), 120, c)
    check("bridge shared: both own headers mapped", ok, ents())
    check("bridge shared: another process's entry with a header is kept", ents().get(k("other")) == os.path.join(cache, "other.hh"), ents())
    check("bridge shared: an entry whose header is gone is dropped", k("gone") not in ents(), ents())
    check("bridge shared: entries sorted by .k path", list(ents()) == sorted(ents()), list(ents()))
    # Another process's write that lost this one's entries (it read the file
    # before this one's rename): merged back on the next look (2 s).
    open(ov, "w").write(prior)
    ok = wait_for(lambda: k("sa") in ents() and k("sb") in ents() and k("other") in ents(), 10, c)
    check("bridge shared: entries another process's write lost are merged back while idle", ok, ents())
    # A second kals on the same root: both run their jobs and write.
    d = Client(exe, root)
    d.start()
    d.open("sa.k")
    wait_for(lambda: False, 1, d)
    for i in range(3):
        d.change("sa.k", 2 + i, "pub fn sa_f(x: i32) -> i32 { return x }\npub fn sa_g%d() -> i32 { return %d }\n" % (i, i))
        wait_for(lambda: ("sa_g%d" % i) in read(os.path.join(cache, "sa.hh")), 60, d)
        c.pump(0.5)
    end = time.time() + 6
    while time.time() < end:
        c.pump(0.2)
        d.pump(0.2)
    m0, e0 = os.path.getmtime(ov), ents()
    end = time.time() + 6
    while time.time() < end:
        c.pump(0.2)
        d.pump(0.2)
    check("bridge shared: two kals on one root end with every entry", set(e0) == {k("sa"), k("sb"), k("other")}, e0)
    check("bridge shared: and settle (no rewrite for 6 s, no turn-taking)", os.path.getmtime(ov) == m0 and ents() == e0)
    check("bridge shared: no temporary overlay left behind", not [f for f in os.listdir(cache) if f.endswith(".tmp")], os.listdir(cache))
    d.stop()
    c.stop()


def bridge_order(exe, base):
    """Header jobs run one at a time; the .k open in the editor goes
    first, then those included by the C/C++ source reported changed most
    recently, then scan order."""
    root = os.path.realpath(os.path.join(base, "bridge_order"))
    os.makedirs(root)
    names = ["o%d" % i for i in range(1, 7)]
    for n in names:
        open(os.path.join(root, n + ".k"), "w").write("pub fn %s_f(x: i32) -> i32 { return x }\n" % n)
    open(os.path.join(root, "a.cc"), "w").write("".join('#include "%s.k"\n' % n for n in names[:5]) + "int a() { return 0; }\n")
    open(os.path.join(root, "b.cc"), "w").write('#include "o6.k"\nint b() { return 0; }\n')
    cache = os.path.join(root, ".kairo", "clangd")
    c = Client(exe, root)
    c.start()
    c.open("o4.k")
    c.notify("workspace/didChangeWatchedFiles", {"changes": [{"uri": c.uri("b.cc"), "type": 2}]})
    seen = []
    end = time.time() + 180
    while time.time() < end and len(seen) < len(names):
        for n in names:
            if n not in seen and os.path.exists(os.path.join(cache, n + ".hh")):
                seen.append(n)
        c.pump(0.1)
    c.stop()
    check("bridge order: the open .k first, then the one the changed source includes, then scan order",
          seen == ["o4", "o6", "o1", "o2", "o3", "o5"], seen)


def bridge_through(exe, base):
    """A source that reaches a .k only through a header it includes
    gets kcc's words (it failed with 'rt/crash.h' file not found); a C
    source gets kcc's C set, not the C++ one (`-std=c++..` is an error for
    C); and sources whose .k files belong to entries with different flags
    each get their entry's set."""
    root = os.path.realpath(os.path.join(base, "bridge_through"))
    os.makedirs(root)
    files = {
        "c.k": "pub class Cell {\n    pub var v: i32\n    pub fn Cell(self) = default\n}\npub fn cf(x: i32) -> i32 { return x + 1 }\n",
        "b.h": '#pragma once\n#include "c.k"\ninline int bh() { return c::cf(1); }\n',
        "a.cc": '#include "b.h"\nint main() { c::Cell k; k.v = 2; return c::cf(k.v) + bh(); }\n',
        "e.h": '#pragma once\n#ifdef __cplusplus\n#include "c.k"\n#endif\nint eh(void);\n',
        "d.c": '#include "e.h"\nint eh(void) { return 0; }\n',
        "m1.k": "pub fn one() -> i32 { return 1 }\n",
        "m2.k": "pub fn two() -> i32 { return 2 }\n",
        "x1.cc": '#include "m1.k"\nint x1() { return m1::one(); }\n',
        "x2.cc": '#include "m2.k"\nint x2() { return m2::two(); }\n',
    }
    for n, t in files.items():
        open(os.path.join(root, n), "w").write(t)
    open(os.path.join(root, "kairo_compile.json"), "w").write(json.dumps({"version": 1, "entries": [
        {"entry": "m1.k", "args": ["--cxx-flags=-DM1_ONLY"]}, {"entry": "m2.k", "args": ["--cxx-flags=-DM2_ONLY"]}],
        "default_args": []}))
    cdf = os.path.join(root, ".clangd")
    read = lambda p: open(p).read() if os.path.exists(p) else ""
    frags = lambda: [(pm, ws) for pm, ws in clangd_add_words(read(cdf)) if pm is not None]
    words_of = lambda rx: next((ws for pm, ws in frags() if rx in pm), None)
    has = lambda rx, w: any(w in x for x in (words_of(rx) or []))
    c = Client(exe, root)
    c.start()
    ok = wait_for(lambda: all(words_of(rx) for rx in ("a\\.cc", "d\\.c", "x1\\.cc", "x2\\.cc")), 180, c)
    # A source's own .k's job may come after another's (whose set it takes
    # meanwhile): wait for each entry's own words.
    wait_for(lambda: has("x1\\.cc", "M1_ONLY") and has("x2\\.cc", "M2_ONLY"), 120, c)
    c.pump(1)
    c.stop()
    check("bridge through: a.cc (through b.h) and d.c (through e.h) are listed", ok, read(cdf))
    wa, wd, w1, w2 = (words_of(rx) or [] for rx in ("a\\.cc", "d\\.c", "x1\\.cc", "x2\\.cc"))
    std = lambda ws: [w for w in ws if w.startswith("-std=")]
    check("bridge through: a.cc gets the C++ set (a c++ -std, the runtime root)",
          any("c++" in w for w in std(wa)) and "-I" in wa, wa)
    check("bridge through: d.c gets the C set (no c++ -std, no libc++ root)",
          bool(wd) and not any("c++" in w for w in std(wd)) and not any(w.endswith("/c++/v1") for w in wd), wd)
    check("bridge through: each entry's sources get that entry's flags",
          any("M1_ONLY" in w for w in w1) and not any("M2_ONLY" in w for w in w1)
          and any("M2_ONLY" in w for w in w2) and not any("M1_ONLY" in w for w in w2), (w1, w2))
    # A restart: every job is due again, and until each runs the sources
    # must keep kcc's words (the .clangd never loses an includer).
    listed = lambda: {rx for pm, ws in frags() for rx in pm}
    before = listed()
    c = Client(exe, root)
    c.start()
    lost = set()
    end = time.time() + 25
    while time.time() < end:
        lost |= before - listed()
        c.pump(0.1)
    # The overlay maps a .k only once its header job has run; under load that
    # can be after the 25 s, and clangd would read c.k as C++. Stop kals only
    # when the overlay maps it.
    ovf = os.path.join(root, ".kairo", "clangd", "overlay.yaml")
    mapped = wait_for(lambda: any(os.path.basename(k) == "c.k" for k in overlay_entries(read(ovf))), 180, c)
    c.stop()
    check("bridge through: a restart never drops an includer from the .clangd", not lost and listed() == before, (lost, listed()))
    check("bridge through: the overlay maps c.k after the restart (clangd reads it through the overlay)", mapped, read(ovf))
    cdx = find_clangd()
    if not cdx:
        print("note: no clangd on PATH; the clangd checks of bridge through were skipped")
        return
    d = ClangdClient(cdx, root)
    d.start()
    for n in ("a.cc", "d.c"):
        d.notify("textDocument/didOpen", {"textDocument": {"uri": d.uri(n), "languageId": "c" if n.endswith(".c") else "cpp", "version": 1, "text": files[n]}})
    ok = wait_for(lambda: all(d.diagnostics(n) is not None for n in ("a.cc", "d.c")), 120, d)
    check("bridge through: clangd reports nothing in a.cc (reaches c.k through b.h)", ok and d.diagnostics("a.cc") == [], d.diagnostics("a.cc"))
    check("bridge through: clangd reports nothing in d.c (C set)", d.diagnostics("d.c") == [], d.diagnostics("d.c"))
    l, ch = pos(files["a.cc"], "cf(")
    r = d.request("textDocument/definition", d.at("a.cc", l, ch), timeout=60)
    r = r if isinstance(r, list) else ([r] if r else [])
    got = (r[0].get("uri", r[0].get("targetUri")), (r[0].get("range") or r[0].get("targetSelectionRange"))["start"]["line"]) if r else None
    check("bridge through: clangd's definition of c::cf from a.cc is c.k line 5", got == ("file://" + os.path.join(root, "c.k"), 4), got)
    d.stop()


def syntax_server(exe, base):
    """The persistent syntax worker (section 11, 2a), without the server:
    answers equal the per-process pass, a newer buffer of a file supersedes
    a queued older one, and it exits at EOF."""
    f = os.path.join(base, "syn.k")
    open(f, "w").write(SHAPES)
    p = subprocess.Popen([exe, "--worker", "--syntax-server", "--"], stdin=subprocess.PIPE, stdout=subprocess.PIPE)

    def send(obj):
        b = json.dumps(obj).encode()
        p.stdin.write(b"Content-Length: %d\r\n\r\n" % len(b) + b)
        p.stdin.flush()

    def recv():
        n = None
        while True:
            l = p.stdout.readline()
            if l in (b"\r\n", b""):
                break
            if l.lower().startswith(b"content-length"):
                n = int(l.split(b":")[1])
        return json.loads(p.stdout.read(n))

    def one(text):
        tmp, out = os.path.join(base, "syn.tmp.k"), os.path.join(base, "syn.json")
        open(tmp, "w").write(text)
        subprocess.run([exe, "--worker", out, "--syntax-only", f, "--overlay", f, tmp, "--", f])
        return json.load(open(out))

    broken = SHAPES + "\npub fn broken( {\n"
    for i, text in enumerate([SHAPES, broken, SHAPES]):
        send({"id": i, "file": f, "text": text})
        a = recv()
        b = one(text)
        check("syntax server: pass %d equals the per-process pass" % i, a.pop("id") == i and a == b, (a, b))
    # One write, so both are buffered before either is parsed.
    frames = b"".join(b"Content-Length: %d\r\n\r\n" % len(b) + b for b in
                      (json.dumps(o).encode() for o in ({"id": 10, "file": f, "text": broken}, {"id": 11, "file": f, "text": SHAPES})))
    p.stdin.write(frames)
    p.stdin.flush()
    got = [recv(), recv()]
    check("syntax server: a newer buffer supersedes a queued one", got[0] == {"id": 10, "superseded": True}
          and got[1]["id"] == 11 and got[1]["parsed"], got)
    p.stdin.close()
    check("syntax server: exits at EOF", p.wait(timeout=10) == 0)


def persistent_syntax(exe, base):
    """The server's use of the persistent syntax worker (section 11, 2a):
    syntax diagnostics arrive with no debounce through it; a killed worker
    still yields that edit's diagnostics (the per-process fallback) and is
    restarted; 300 edits sent at once leave the final revision's
    diagnostics and nothing stale after them. Both debounces are 5 s, so
    only the persistent path can answer inside the 3 s waits here."""
    root = os.path.join(base, "psyn")
    os.makedirs(root)
    F = "p.k"
    good = "pub fn ok() -> i32 { return 0 }\n"
    open(os.path.join(root, F), "w").write(good)
    c = Client(exe, root)
    c.start({"syntaxDebounceMs": 5000, "debounceMs": 5000})
    c.open(F, good)
    u = c.uri(F)

    def syn_lines():
        d = c.diagnostics(F)
        return None if d is None else sorted({x["range"]["start"]["line"] for x in d if x["code"].startswith("S") and not x["code"].startswith("SC")})

    def worker():
        out = subprocess.run(["pgrep", "-P", str(c.p.pid), "-f", "syntax-server"], capture_output=True, text=True).stdout.split()
        return int(out[0]) if out else None

    def broken_at(k, n=12):
        return "".join(("pub fn bad%d( {\n" % i) if i == k else ("pub fn g%d() -> i32 { return %d }\n" % (i, i)) for i in range(n))

    t = time.time()
    c.change(F, 2, broken_at(3))
    got = wait_for(lambda: (syn_lines() or [None])[0] == 3, 3, c)
    check("persistent syntax: diagnostics with no debounce (5 s fallback debounce not waited)", got and (time.time() - t) < 3, syn_lines())
    w = worker()
    check("persistent syntax: one syntax-server child is running", w is not None, w)
    if w:
        os.kill(w, 9)
        wait_for(lambda: process_gone(w), 5)
        c.change(F, 3, broken_at(7))
        check("persistent syntax: a killed worker still yields this edit's diagnostics", wait_for(lambda: (syn_lines() or [None])[0] == 7, 3, c), syn_lines())
        check("persistent syntax: the worker is restarted", wait_for(lambda: worker() not in (None, w), 3, c), worker())
        check("persistent syntax: the restart is logged",
              wait_for(lambda: any(n["method"] == "window/logMessage" and "syntax worker" in n["params"]["message"] for n in c.notes), 10, c))
    for k in range(300):
        c.change(F, 10 + k, broken_at(k % 12 if k < 299 else 11, 12))
    final_ok = wait_for(lambda: syn_lines() == [11], 3, c)
    c.pump(1.0)
    pubs = [n for n in c.notes if n["method"] == "textDocument/publishDiagnostics" and n["params"]["uri"] == u]
    last = pubs[-1]["params"]["diagnostics"] if pubs else []
    check("persistent syntax: 300 rapid edits end on the final revision's diagnostics", final_ok and sorted({x["range"]["start"]["line"] for x in last if x["code"].startswith("S")}) == [11], last[:2])
    c.stop()


LIVE_BASE = """/// The base value.
pub fn base_val(x: i32) -> i32 {
    return x + 1
}

pub class Cell {
    pub var v: i32 = 0
}
"""

LIVE_MID = """import base::{
    Cell,
    base_val,
}

/// One step up.
pub fn mid_val(x: i32) -> i32 {
    var c = Cell { v: x }
    return base_val(c.v)
}
"""

LIVE_SIDE = """/// Beside the chain.
pub fn side_val() -> i32 {
    return 7
}
"""

LIVE_MAIN = """import mid::mid_val
import side::side_val

fn main() -> i32 {
    var a = mid_val(1)
    var b = side_val()
    return a + b
}
"""


def live_project(base, wide=0):
    """main.k -> mid.k -> base.k, main.k -> side.k; with `wide`, that many
    more leaf files imported by main.k (a graph over WIDE_INDEX_LIMIT)."""
    os.makedirs(os.path.join(base, "src"))
    main = LIVE_MAIN
    for i in range(wide):
        open(os.path.join(base, "src", "w%d.k" % i), "w").write("/// Leaf %d.\npub fn w%d() -> i32 {\n    return %d\n}\n" % (i, i, i))
        main = "import w%d::w%d\n" % (i, i) + main
    for name, text in (("base.k", LIVE_BASE), ("mid.k", LIVE_MID), ("side.k", LIVE_SIDE), ("main.k", main)):
        open(os.path.join(base, "src", name), "w").write(text)
    open(os.path.join(base, "kairo_compile.json"), "w").write(
        '{ "version": 1, "entries": [ { "entry": "src/main.k", "args": ["-I", "src"] } ] }\n')
    return main


def last_analysed(c):
    for n in reversed(c.notes):
        if n["method"] == "$/kals/analysed":
            return n["params"]
    return {}


def snapshot_of(c, rel):
    """The installed snapshot, in a form two servers' can be compared in:
    each file's rows by path, the diagnostics as a sorted list."""
    r = c.request("$/kals/snapshot", {"textDocument": {"uri": c.uri(rel)}})
    if not isinstance(r, dict):
        return None
    return {"files": {f["path"]: f for f in r["files"]},
            "diagnostics": sorted(json.dumps(d, sort_keys=True) for d in r["diagnostics"]),
            "deps": sorted(r["deps"])}


def live_edits(c, main):
    """One editing session; each step's (name, analysed params)."""
    steps = []

    def step(name, rel, version, text):
        start = len(c.notes)
        c.change(rel, version, text)
        ok = c.settle()
        # `first`: the answer for the edited file (a live worker's first
        # tier); the entry itself is the last one, with nothing pending.
        every = [n["params"] for n in c.notes[start:] if n["method"] == "$/kals/analysed"]
        steps.append((name, dict(last_analysed(c), settled=ok, first=every[0] if every else {}, answers=len(every))))

    c.open("src/main.k", main)
    ok = c.settle()
    steps.append(("first", dict(last_analysed(c), settled=ok)))
    step("entry body", "src/main.k", 2, main.replace("mid_val(1)", "mid_val(2)"))
    main2 = main.replace("mid_val(1)", "mid_val(2)")
    c.open("src/side.k", LIVE_SIDE)
    step("leaf body", "src/side.k", 2, LIVE_SIDE.replace("return 7", "return 8"))
    c.open("src/base.k", LIVE_BASE)
    broken = LIVE_BASE.replace("base_val(x: i32)", "base_val(x: i32, y: i32)")
    step("signature breaks an importer", "src/base.k", 2, broken)
    steps.append(("mid diagnostics", c.diagnostics("src/mid.k")))
    step("signature fixed", "src/base.k", 3, LIVE_BASE.replace("return x + 1", "return x + 2"))
    steps.append(("mid diagnostics fixed", c.diagnostics("src/mid.k")))
    step("does not parse", "src/main.k", 3, main2.replace("var b = side_val()", "var b = side_val( + ;"))
    steps.append(("main diagnostics broken", c.diagnostics("src/main.k")))
    step("parses again", "src/main.k", 4, main2.replace("var b = side_val()", "var b = side_val() + 1"))
    c.notify("textDocument/didClose", {"textDocument": {"uri": c.uri("src/side.k")}})
    step("after a close", "src/main.k", 5, main2.replace("var b = side_val()", "var b = side_val() + 2"))
    return steps


def live(exe, base):
    """The live index worker (initializationOptions.liveCheck): an edit is
    re-checked in place by a process that stays up, the edited file and the
    files that import it, and what it installs is what a process per run
    installs for the same text."""
    root = os.path.join(base, "live")
    main = live_project(root)
    c = Client(exe, root, env={"KALS_LIVE_CHECK": "1"})
    c.start({"liveCheck": True, "debounceMs": 50})
    steps = dict(live_edits(c, main))
    a = steps["first"]
    check("live: the first check is a whole one", a.get("settled") and a.get("mode") == "full" and a.get("rechecked") == a.get("rechecked", 0) >= 4, a)
    a = steps["entry body"]
    check("live: an edit of the entry re-checks one file, in place", a.get("mode") == "refresh" and a.get("rechecked") == 1 and a.get("pending") == 0, a)
    a = steps["leaf body"]
    f = a.get("first", {})
    check("live: an edit of a leaf re-checks the leaf first, alone, with its importer pending",
          f.get("mode") == "refresh" and f.get("rechecked") == 1 and f.get("pending") == 1, a)
    check("live: and then its importer, in the background", a.get("mode") == "refresh" and a.get("pending") == 0 and a.get("answers", 0) >= 2, a)
    a = steps["signature breaks an importer"]
    f = a.get("first", {})
    check("live: a signature edit re-checks the file first, with every importer pending, however far",
          f.get("mode") == "refresh" and f.get("rechecked") == 1 and f.get("pending") == 2, a)
    check("live: and the importers after it", a.get("mode") == "refresh" and a.get("pending") == 0, a)
    d = steps["mid diagnostics"]
    check("live: the importer it breaks gets its error, though no buffer is open for it",
          d and any(x["severity"] == 1 for x in d), d)
    d = steps["mid diagnostics fixed"]
    check("live: and the error goes when the signature is fixed", d == [], d)
    a = steps["does not parse"]
    check("live: a buffer that does not parse starts no process: the worker tries it aside",
          a.get("settled") and a.get("mode") == "refresh" and a.get("rechecked") == 0 and a.get("aside") in ("partial", "unchecked"), a)
    d = steps["main diagnostics broken"]
    check("live: and its errors are shown", d and any(x["severity"] == 1 for x in d), d)
    a = steps["parses again"]
    check("live: once it parses the live worker takes over again, in place", a.get("mode") == "refresh" and a.get("rechecked") == 1, a)
    a = steps["after a close"]
    check("live: an edit after a buffer closed is still in place", a.get("mode") == "refresh", a)
    h = c.request("textDocument/hover", c.at("src/main.k", *pos(main, "mid_val(", 0, 0)))
    check("live: hover answers from the installed rows", h and "fn mid_val" in h["contents"]["value"], h)
    got = snapshot_of(c, "src/main.k")
    check("live: clean shutdown", c.stop() == 0)

    # The same session against a process per run: what is installed at the
    # end is the same, rows and diagnostics.
    shutil.rmtree(root)
    main = live_project(root)
    p = Client(exe, root, env={"KALS_LIVE_CHECK": "0"})
    p.start({"debounceMs": 50})
    psteps = dict(live_edits(p, main))
    check("live: (the comparison run is a process per run)", all("mode" not in v for v in psteps.values() if isinstance(v, dict)), psteps)
    a = psteps["does not parse"]
    check("live: (and there a buffer that does not parse is a run)", a.get("settled") and "mode" not in a and "aside" not in a, a)
    want = snapshot_of(p, "src/main.k")
    check("live: clean shutdown of the comparison run", p.stop() == 0)
    same = bool(got) and bool(want) and got["deps"] == want["deps"] and got["diagnostics"] == want["diagnostics"] \
        and sorted(got["files"]) == sorted(want["files"]) and all(got["files"][k] == want["files"][k] for k in want["files"])
    detail = ""
    if not same and got and want:
        detail = {"deps": got["deps"] == want["deps"], "diagnostics": (got["diagnostics"], want["diagnostics"]),
                  "files": (sorted(got["files"]), sorted(want["files"])),
                  "differ": [k for k in want["files"] if got["files"].get(k) != want["files"][k]]}
        # Which member of which file: said first, the lists above are long.
        parts = [(os.path.basename(k), m) for k in want["files"] if k in got["files"]
                 for m in sorted(set(want["files"][k]) | set(got["files"][k])) if got["files"][k].get(m) != want["files"][k].get(m)]
        detail = (parts, detail)
    check("live: the final snapshot equals a process-per-run server's (rows, diagnostics, files)", same, detail)

    # Pre-emption. Each background slice is held back 1.5 s, so the second
    # edit lands while base.k's importers are still queued: its own file is
    # re-checked at once, ahead of them, and the queue is drained after.
    shutil.rmtree(root)
    main = live_project(root)
    c = Client(exe, root, env={"KALS_DEBUG_LIVE_SLICE_DELAY_MS": "1500", "KALS_LIVE_CHECK": "1"})
    c.start({"liveCheck": True, "debounceMs": 50})
    c.open("src/main.k", main)
    c.open("src/base.k", LIVE_BASE)
    c.open("src/side.k", LIVE_SIDE)
    c.settle()
    start = len(c.notes)
    c.change("src/base.k", 2, LIVE_BASE.replace("base_val(x: i32)", "base_val(x: i32, y: i32)"))
    end = time.time() + 30
    got = lambda: [n["params"] for n in c.notes[start:] if n["method"] == "$/kals/analysed"]
    while time.time() < end and not got():
        c.pump(0.02)
    first = (got() or [{}])[0]
    check("live, pre-emption: the edited file is answered with its importers pending", first.get("rechecked") == 1 and first.get("pending") == 2, first)
    check("live, pre-emption: an importer's old diagnostics stay until its turn", not c.diagnostics("src/mid.k"), c.diagnostics("src/mid.k"))
    pr = c.request("textDocument/prepareRename", c.at("src/main.k", *pos(main, "mid_val(", 0, 0)))
    check("live, pre-emption: rename waits while files are pending", pr is None, pr)
    mark = len(c.notes)
    c.change("src/side.k", 2, LIVE_SIDE.replace("return 7", "return 9"))
    ok = c.settle()
    after = [n["params"] for n in c.notes[mark:] if n["method"] == "$/kals/analysed"]
    mine = [a for a in after if a["revision"] >= a["current"]]
    check("live, pre-emption: the second edit's file is re-checked before the queued importers",
          ok and mine and mine[0].get("rechecked") == 1 and mine[0].get("pending", 0) >= 2, after)
    check("live, pre-emption: and the queue is drained afterwards", after and after[-1].get("pending") == 0 and after[-1].get("mode") == "refresh", after)
    d = c.diagnostics("src/mid.k")
    check("live, pre-emption: the broken importer has its error once its turn came", d and any(x["severity"] == 1 for x in d), d)
    # A buffer stops parsing while files are queued: its text is tried
    # aside, and the slices still coming (of the text before it) must not
    # take its errors away.
    c.change("src/base.k", 3, LIVE_BASE.replace("base_val(x: i32)", "base_val(x: i32, z: i32)"))
    start = len(c.notes)
    end = time.time() + 30
    while time.time() < end and not got():
        c.pump(0.02)
    c.change("src/main.k", 2, main.replace("var b = side_val()", "var b = side_val( + ;"))
    ok = c.settle()
    c.pump(5)   # the held-back slices arrive after the process run
    d = c.diagnostics("src/main.k")
    check("live, pre-emption: a buffer broken during a drain keeps its errors (the parse error stays)",
          ok and d and any(x["severity"] == 1 for x in d), d)
    h = c.request("textDocument/hover", c.at("src/side.k", *pos(LIVE_SIDE, "side_val")), timeout=20)
    check("live, pre-emption: and the entry still answers", h and "fn side_val" in h["contents"]["value"], h)
    c.change("src/main.k", 3, main)
    c.settle()
    c.change("src/base.k", 4, LIVE_BASE)
    c.settle()
    check("live, pre-emption: and loses it when the signature is fixed", c.diagnostics("src/mid.k") == [], c.diagnostics("src/mid.k"))
    check("live, pre-emption: with nothing left of the parse error", not c.diagnostics("src/main.k"), c.diagnostics("src/main.k"))
    pr = c.request("textDocument/prepareRename", c.at("src/main.k", *pos(main, "mid_val(", 0, 0)))
    check("live, pre-emption: rename answers again once nothing is pending", bool(pr), pr)
    check("live, pre-emption: clean shutdown", c.stop() == 0)

    # A graph over the wide limit: only open buffers are in the snapshot,
    # but the worker walked every file under the root, so opening one is
    # answered with nothing re-checked.
    wroot = os.path.join(base, "livewide")
    wmain = live_project(wroot, wide=100)
    c = Client(exe, wroot, env={"KALS_LIVE_CHECK": "1"})
    c.start({"liveCheck": True, "debounceMs": 50})
    c.open("src/main.k", wmain)
    c.settle()
    a = last_analysed(c)
    check("live, wide graph: the first check", a.get("mode") == "full" and a.get("rechecked", 0) > 100, a)
    wtext = open(os.path.join(wroot, "src", "w5.k")).read()
    c.open("src/w5.k", wtext)
    h = c.request("textDocument/hover", c.at("src/w5.k", *pos(wtext, "w5")), timeout=60)
    a = last_analysed(c)
    check("live, wide graph: a file opened later is answered for", h and "fn w5" in h["contents"]["value"], h)
    check("live, wide graph: and nothing was re-checked to do it", a.get("mode") == "refresh" and a.get("rechecked") == 0, a)
    c.change("src/w5.k", 2, wtext.replace("return 5", "return 55"))
    c.settle()
    a = last_analysed(c)
    check("live, wide graph: an edit of a leaf re-checks it and its importer, not a hundred files",
          a.get("mode") == "refresh" and a.get("rechecked") == 1 and a.get("pending") == 0, a)
    check("live, wide graph: clean shutdown", c.stop() == 0)


TYPING_WORK = """/// Healthy.
pub fn healthy(x: i32) -> i32 {
    var h = x + 1
    return h
}

pub fn typing(x: i32) -> i32 {
    var t = x * 2
    var u = t + 1
    return u
}

pub fn below(x: i32) -> i32 {
    var w = healthy(x)
    return w
}
"""

TYPING_MAIN = """import work::below
import base::base_val

fn main() -> i32 {
    return below(1) + base_val(2)
}
"""


def apply_token_edits(data, edits):
    out = list(data)
    for e in sorted(edits, key=lambda e: -e["start"]):
        out[e["start"]:e["start"] + e["deleteCount"]] = e.get("data", [])
    return out


def broken_buffer(exe, base, live_mode):
    """A buffer that does not parse (LanguageServer.md sections 9 and 10).
    What the editor draws from the last good index stays on every line the
    edits left alone, at the line's place in the buffer: inlay hints, code
    lenses, semantic colours; hover answers there. With a live worker no
    process is started for it: the text is tried aside, its diagnostics are
    that check's, and the fix is one re-check in place."""
    tag = "broken buffer (%s)" % ("live" if live_mode else "process per run")
    root = os.path.join(base, "broken-live" if live_mode else "broken-run")
    os.makedirs(os.path.join(root, "src"))
    for name, text in (("base.k", LIVE_BASE), ("work.k", TYPING_WORK), ("main.k", TYPING_MAIN)):
        open(os.path.join(root, "src", name), "w").write(text)
    open(os.path.join(root, "kairo_compile.json"), "w").write(
        '{ "version": 1, "entries": [ { "entry": "src/main.k", "args": ["-I", "src"] } ] }\n')
    c = Client(exe, root, env={"KALS_LIVE_CHECK": "1" if live_mode else "0"})
    c.start({"liveCheck": live_mode, "debounceMs": 50})
    rel = "src/work.k"
    doc = {"textDocument": {"uri": c.uri(rel)}}
    whole = {"start": {"line": 0, "character": 0}, "end": {"line": 999, "character": 0}}
    hints = lambda: sorted((h["position"]["line"], h["position"]["character"], h["label"] if isinstance(h["label"], str) else "".join(p["value"] for p in h["label"]))
                           for h in (c.request("textDocument/inlayHint", dict(doc, range=whole)) or []))
    lenses = lambda: sorted((l["range"]["start"]["line"], l["command"]["title"]) for l in (c.request("textDocument/codeLens", doc) or []))
    c.open("src/main.k", TYPING_MAIN)
    c.open(rel, TYPING_WORK)
    ok = c.settle()
    h0, l0 = hints(), lenses()
    t0 = c.request("textDocument/semanticTokens/full", doc)
    d0 = decode(t0["data"], TYPING_WORK)
    check(tag + ": the healthy file has its hints, lenses and colours", ok and len(h0) >= 4 and len(l0) >= 3
          and any(t[2] == "healthy" and t[3] == "function" for t in d0), (h0, l0))
    errs = lambda: sorted((d["range"]["start"]["line"], d.get("code")) for d in (c.diagnostics(rel) or []) if d["severity"] == 1)
    e0 = errs()
    check(tag + ": and no error", e0 == [], e0)

    # One line is typed into, and a line added under it: the body of
    # `typing` is broken in its middle, with complete statements after it,
    # which are one line further down than the index has them.
    tl = pos(TYPING_WORK, "var t = x * 2")[0]
    down = lambda l: l if l < tl else l + 1

    def broken(line):
        return TYPING_WORK.replace("    var t = x * 2\n", line + "\n    // typed\n")

    def at_line(text, needle):
        return pos(text, needle)[0]

    version = [1]

    def edit(text):
        version[0] += 1
        start = len(c.notes)
        c.change(rel, version[0], text)
        ok = c.settle()
        return ok, [n["params"] for n in c.notes[start:] if n["method"] == "$/kals/analysed"]

    text = broken("    var t = = 2")
    ok, runs = edit(text)
    bl = at_line(text, "var t = = 2")
    if live_mode:
        check(tag + ": no process is started, the worker tries the text aside",
              ok and runs and all("mode" in r for r in runs) and runs[-1].get("aside") == "partial" and runs[-1].get("rechecked") == 0, runs)
    e = errs()
    check(tag + ": the syntax error is shown on the broken line", any(l == bl and str(code).startswith("S") for l, code in e), e)
    h = c.request("textDocument/hover", c.at(rel, *pos(text, "healthy(x: i32)")))
    check(tag + ": hover on a healthy declaration answers", h and "fn healthy" in h["contents"]["value"], h)
    h = c.request("textDocument/hover", c.at(rel, *pos(text, "below(x: i32)")))
    check(tag + ": and on one under the broken line, at its new line", h and "fn below" in h["contents"]["value"], h)
    h = c.request("textDocument/hover", c.at("src/main.k", *pos(TYPING_MAIN, "below(1)")))
    check(tag + ": an importer keeps answering", h and "fn below" in h["contents"]["value"], h)
    pr = c.request("textDocument/prepareRename", c.at("src/main.k", *pos(TYPING_MAIN, "below(1)")))
    check(tag + ": rename is refused while a file is not whole", pr is None, pr)
    h1 = hints()
    moved = sorted((down(l), ch, label) for l, ch, label in h0 if l != tl)
    check(tag + ": the hints of every other line stay, each on its line in the buffer", h1 == moved and len(h1) == len(h0) - 1, (h1, moved))
    check(tag + ": the broken line has none", not any(l == bl for l, _, _ in h1), h1)
    l1 = lenses()
    check(tag + ": the lenses stay too, moved with their lines", l1 == sorted((down(l), t) for l, t in l0), (l1, l0))
    t1 = c.request("textDocument/semanticTokens/full", doc)
    d1 = decode(t1["data"], text)
    want = sorted((down(l), ch, w, ty, tuple(sorted(m))) for l, ch, w, ty, m in d0 if l != tl)
    got = sorted((l, ch, w, ty, tuple(sorted(m))) for l, ch, w, ty, m in d1 if l != bl and l != bl + 1)
    check(tag + ": names on untouched lines keep their semantic colours, at their lines", got == want, (got[:6], want[:6]))
    on_broken = [t for t in d1 if t[0] == bl]
    check(tag + ": the broken line has the lexical ones only", on_broken and all(t[3] in ("keyword", "number", "operator", "string", "comment") for t in on_broken), on_broken)

    # The same, with an error in a function that is whole: what Sema says of
    # the rest of the file is part of the answer (the live worker's check of
    # this very text; a process per run reports it too).
    text_sem = text.replace("var h = x + 1", "var h = x + nope")
    ok, runs = edit(text_sem)
    e = errs()
    check(tag + ": a healthy function's own error is reported beside the syntax error, at its line",
          ok and any(l == 2 and not str(code).startswith("S") for l, code in e) and any(l == bl and str(code).startswith("S") for l, code in e), e)
    ok, runs = edit(text)
    t1 = c.request("textDocument/semanticTokens/full", doc)

    # More of the same line, then a shape that may leave the file unchecked.
    text2 = broken("    var t = = 2 +")
    ok, runs = edit(text2)
    if live_mode:
        check(tag + ": typing on is still no process", ok and runs and all("mode" in r for r in runs) and runs[-1].get("aside") in ("partial", "unchecked"), runs)
    dl = c.request("textDocument/semanticTokens/full/delta", dict(doc, previousResultId=t1["resultId"]))
    t2 = c.request("textDocument/semanticTokens/full", doc)
    check(tag + ": a delta after an edit of the broken line rebuilds the full answer",
          isinstance(dl, dict) and (apply_token_edits(t1["data"], dl["edits"]) if "edits" in dl else dl.get("data")) == t2["data"], dl)
    text3 = broken("    var t = (x * 2")
    ok, runs = edit(text3)
    if live_mode:
        check(tag + ": an unclosed parenthesis is no process either", ok and runs and all("mode" in r for r in runs)
              and runs[-1].get("aside") in ("partial", "unchecked"), runs)
    h = c.request("textDocument/hover", c.at(rel, *pos(text3, "healthy(x: i32)")))
    check(tag + ": and hover on the healthy declaration still answers", h and "fn healthy" in h["contents"]["value"], h)
    t3 = c.request("textDocument/semanticTokens/full", doc)

    # Errors the lexer reports: a stray backslash, a string left open.
    for name, line in (("a stray backslash", "    var t = x * 2 \\"), ("a string left open", '    var t = "abc')):
        tx = broken(line)
        ok, runs = edit(tx)
        if live_mode:
            check(tag + ": " + name + " is no process and no whole check", ok and runs and all(r.get("mode") == "refresh" for r in runs)
                  and runs[-1].get("aside") in ("partial", "unchecked"), runs)
        e = errs()
        check(tag + ": " + name + " is reported", any(str(code).startswith("S") for _, code in e), e)
        hx = hints()
        check(tag + ": " + name + ": the hints of the other lines stay", hx == moved, (hx, moved))

    # The fix: every hint exact again, one re-check in place.
    fixed = TYPING_WORK.replace("    var t = x * 2\n", "    var t = x * 3\n    // typed\n")
    ok, runs = edit(fixed)
    if live_mode:
        check(tag + ": the fix is one re-check in place", ok and runs and runs[0].get("mode") == "refresh" and runs[0].get("rechecked") == 1
              and "aside" not in runs[-1], runs)
    e = errs()
    check(tag + ": the errors are gone", e == [], e)
    c.pump(0.3)
    hf = hints()
    check(tag + ": every hint is back, exact", hf == sorted((down(l) if l != tl else l, ch, label) for l, ch, label in h0), (hf, h0))
    dl = c.request("textDocument/semanticTokens/full/delta", dict(doc, previousResultId=t3["resultId"]))
    t4 = c.request("textDocument/semanticTokens/full", doc)
    check(tag + ": a delta after the fix rebuilds the full answer",
          isinstance(dl, dict) and (apply_token_edits(t3["data"], dl["edits"]) if "edits" in dl else dl.get("data")) == t4["data"], dl)
    d4 = decode(t4["data"], fixed)
    check(tag + ": and the colours are the semantic ones everywhere", any(t[2] == "t" and t[3] == "variable" for t in d4), d4[:8])

    # An error outside every body: the file cannot be checked at all.
    outside = fixed + "pub fn (\n"
    ok, runs = edit(outside)
    if live_mode:
        check(tag + ": an error outside a body is no process: unchecked, the last good index answers",
              ok and runs and all("mode" in r for r in runs) and runs[-1].get("aside") == "unchecked", runs)
    e = errs()
    check(tag + ": its syntax errors are shown", any(str(code).startswith("S") for _, code in e), e)
    h = c.request("textDocument/hover", c.at(rel, *pos(outside, "healthy(x: i32)")))
    check(tag + ": hover still answers above it", h and "fn healthy" in h["contents"]["value"], h)
    ok, runs = edit(fixed)
    check(tag + ": and it is whole again when the line goes", ok and errs() == [], errs())
    pr = c.request("textDocument/prepareRename", c.at("src/main.k", *pos(TYPING_MAIN, "below(1)")))
    check(tag + ": rename answers again", bool(pr), pr)
    check(tag + ": clean shutdown", c.stop() == 0)


def unsure_syntax(exe, base):
    """A text the one-file syntax pass accepts only because it cannot see
    another file's macros: `two!()` from an import expands to `* /`,
    which is S052E in the graph. The pass says it parses, but `unsure`; the
    live worker's COPY tries it first. Before, the worker kept it: a whole
    check for the broken text and another for its fix. A text whose
    imported macro expands well is kept once the copy has checked it."""
    root = os.path.join(base, "unsure")
    os.makedirs(os.path.join(root, "src"))
    good = "import m::*\n\nfn main() -> i32 {\n    var x = mf()\n    return x\n}\n"
    bad = good.replace("mf()", "two!()")
    fixed = good.replace("mf()", "mf() + 1")
    fine = good.replace("mf()", "three!()")
    open(os.path.join(root, "src", "m.k"), "w").write("pub macro two!() { * / }\n\npub macro three!() { 3 }\n\npub fn mf() -> i32 { return 2 }\n")
    open(os.path.join(root, "src", "main.k"), "w").write(good)
    open(os.path.join(root, "kairo_compile.json"), "w").write('{ "version": 1, "entries": [ { "entry": "src/main.k", "args": ["-I", "src"] } ] }\n')
    c = Client(exe, root, env={"KALS_LIVE_CHECK": "1"})
    c.start({"debounceMs": 50})
    M = "src/main.k"
    c.open(M, good)
    c.settle()
    ver = [1]

    def step(text, want_kept):
        """Changes the buffer; the `$/kals/analysed` answers that follow,
        until one is of this text and nothing is queued (and, with
        want_kept, one that re-checked a file)."""
        ver[0] += 1
        start = len(c.notes)
        c.change(M, ver[0], text)

        def done():
            an = [n["params"] for n in c.notes[start:] if n["method"] == "$/kals/analysed"]
            ok = [a for a in an if a["revision"] >= a["current"] and a.get("pending", 0) == 0]
            if want_kept:
                ok = [a for a in ok if a.get("rechecked", 0) > 0]
            return ok

        wait_for(done, 120, c)
        c.pump(0.5)
        return [n["params"] for n in c.notes[start:] if n["method"] == "$/kals/analysed"]

    an = step(bad, False)
    d = c.diagnostics(M) or []
    check("unsure syntax: a text that parses only alone is tried in the copy, no whole check",
          an and not [a for a in an if a.get("mode") == "full"] and any((a.get("aside") or "") in ("partial", "unchecked") for a in an), an)
    check("unsure syntax: and its in-graph syntax error is shown", any(x.get("code") == "S052E" for x in d), d)
    an = step(fixed, True)
    d = c.diagnostics(M) or []
    check("unsure syntax: its fix is one re-check in place, not a whole check",
          an and not [a for a in an if a.get("mode") == "full"] and any(a.get("rechecked", 0) > 0 for a in an), an)
    check("unsure syntax: (no error left)", not [x for x in d if x.get("severity") == 1], d)
    an = step(fine, True)
    d = c.diagnostics(M) or []
    check("unsure syntax: a text whose imported macro expands well is kept, after the copy checked it",
          an and not [a for a in an if a.get("mode") == "full"] and any(a.get("rechecked", 0) > 0 for a in an)
          and not [x for x in d if x.get("severity") == 1], (an, d))
    h = c.request("textDocument/hover", c.at(M, *pos(fine, "three!()", 1)))
    check("unsure syntax: and is indexed (the macro's hover)", "```kairo\n3\n```" in ((h or {}).get("contents", {}).get("value", "")), h)
    check("unsure syntax: clean shutdown", c.stop() == 0)


def many_imports(exe, base):
    """A file with more imports than --max-errors (20). Parsed alone, as the
    syntax pass parses it, none of them resolves, and the engine stopped
    delivering errors after twenty: the parser's errors of a broken body
    were never seen and the pass said `parsed` (so a live worker was handed
    the broken text to keep: a whole check per keystroke). And a name typed
    in the first function under the imports is a name, not an import path."""
    root = os.path.join(base, "many-imports")
    os.makedirs(os.path.join(root, "src"))
    names = ["m%02d" % i for i in range(26)]
    for n in names:
        open(os.path.join(root, "src", n + ".k"), "w").write("pub fn %s() -> i32 {\n    return 1\n}\n" % n)
    head = "".join("import %s::%s\n" % (n, n) for n in names)
    good = head + "\nfn main() -> i32 {\n    var total = m00()\n    return total\n}\n"
    open(os.path.join(root, "src", "main.k"), "w").write(good)
    open(os.path.join(root, "kairo_compile.json"), "w").write(
        '{ "version": 1, "entries": [ { "entry": "src/main.k", "args": ["-I", "src"] } ] }\n')
    c = Client(exe, root)
    c.start({"debounceMs": 50})
    c.open("src/main.k", good)
    c.settle()
    bad = good.replace("var total = m00()", "var total = m00() +")
    start = len(c.notes)
    c.change("src/main.k", 2, bad)
    ok = c.settle()
    c.pump(0.5)
    d = c.diagnostics("src/main.k") or []
    check("many imports: a broken body is reported though the file has more imports than --max-errors",
          ok and any(str(x.get("code", "")).startswith("S") for x in d), d)
    if os.environ.get("KALS_LIVE_CHECK") == "1":
        runs = [n["params"] for n in c.notes[start:] if n["method"] == "$/kals/analysed"]
        check("many imports: and the live worker is not handed the broken text to keep (no whole check)",
              runs and all(r.get("mode") == "refresh" for r in runs) and runs[-1].get("aside") in ("partial", "unchecked"), runs)
    typed = good.replace("    return total", "    tot\n    return total")
    c.change("src/main.k", 3, typed)
    it = c.request("textDocument/completion", c.at("src/main.k", pos(typed, "    tot\n".rstrip("\n"))[0], 7))
    c.pump(0.3)
    labels = [i["label"] for i in (it or {}).get("items", [])] if isinstance(it, dict) else []
    how = [n["params"]["how"] for n in c.notes if n["method"] == "$/kals/completed"]
    check("many imports: a name typed under the imports completes as a name, not as an import path",
          "total" in labels and how and how[-1] != "text", (labels[:8], how))
    check("many imports: clean shutdown", c.stop() == 0)


def no_error_limit(exe, base):
    """The server lifts the compiler's limit on delivered errors (twenty by
    default): a file with sixty errors shows sixty, and a limit in the
    entry's own arguments does not bring the cap back."""
    root = os.path.join(base, "no-error-limit")
    os.makedirs(os.path.join(root, "src"))
    body = "".join("    var a%d: i32 = nope%d\n" % (i, i) for i in range(60))
    text = "fn main() -> i32 {\n" + body + "    return 0\n}\n"
    open(os.path.join(root, "src", "main.k"), "w").write(text)
    open(os.path.join(root, "kairo_compile.json"), "w").write(
        '{ "version": 1, "entries": [ { "entry": "src/main.k", "args": ["--cmax-errors=5"] } ] }\n')
    c = Client(exe, root)
    c.start({"debounceMs": 50})
    c.open("src/main.k", text)
    ok = c.settle()
    c.pump(0.5)
    d = [x for x in (c.diagnostics("src/main.k") or []) if x.get("severity") == 1]
    lines = {x["range"]["start"]["line"] for x in d}
    check("no error limit: all sixty errors of a file are published",
          ok and len(lines) == 60 and not [x for x in d if "too many errors" in x.get("message", "")], (len(d), len(lines)))
    check("no error limit: clean shutdown", c.stop() == 0)


def completion_target_names(exe, base):
    """The names of the compile's target: clang's builtins that no Kairo file
    declares (`__builtin_alloca`), offered where an expression is expected,
    and, inside `defined!(`, the target's predefined macros and the
    command line's `-D` names. Both come from the compiler's own tables
    (BuiltinsSet), through the snapshot."""
    root = os.path.join(base, "target-names")
    os.makedirs(os.path.join(root, "src"))
    main = "fn main() -> i32 {\n    return 0\n}\n"
    open(os.path.join(root, "src", "main.k"), "w").write(main)
    open(os.path.join(root, "kairo_compile.json"), "w").write(
        '{ "version": 1, "entries": [ { "entry": "src/main.k", "args": ["-I", "src", "-D", "MYFLAG"] } ] }\n')
    M = "src/main.k"
    tail = "    return 0\n"
    label = "target names: "
    c = Client(exe, root)
    c.start({"debounceMs": 50})
    c.open(M, main)
    c.settle()
    check(label + "(the entry is analysed)", wait_for(lambda: any(n["method"] == "$/kals/analysed" for n in c.notes), 120, c))
    ver = [10]

    def ask(line):
        ver[0] += 1
        c.change(M, ver[0], main.replace(tail, line + "\n" + tail, 1))
        start = len(c.notes)
        r = c.request("textDocument/completion", c.at(M, 1, len(line)), timeout=120)
        c.pump(0.2)
        done = [n["params"] for n in c.notes[start:] if n["method"] == "$/kals/completed"]
        return {i["label"]: i for i in (r or {}).get("items", [])}, (done[-1] if done else {})

    on_linux = sys.platform.startswith("linux")
    got, d = ask("    var p = __builtin_al")
    check(label + "an expression offers a clang builtin, told apart from Kairo's, and the index answers",
          d.get("how") == "index" and "__builtin_alloca" in got and "__builtin_alloca_with_align" in got
          and got["__builtin_alloca"].get("detail", "").startswith("clang builtin"), (d, sorted(got)[:30]))
    got, d = ask("    var p = __builtin_exp")
    check(label + "a builtin a Kairo file declares is the Kairo one, once",
          "__builtin_expect" in got and not got["__builtin_expect"].get("detail", "").startswith("clang builtin"), got.get("__builtin_expect"))
    got, d = ask("    var p = __builtin_coro_")
    check(label + "the coroutine builtins are there", any(n.startswith("__builtin_coro_") for n in got), sorted(got)[:30])
    if on_linux:
        got, d = ask("    var p = __builtin_ms_")
        check(label + "no __builtin_ms_ name off Windows", not any(n.startswith("__builtin_ms_") for n in got), sorted(got)[:30])
    got, d = ask("    var p = alloc")
    check(label + "a name that is not reserved is no builtin's", "__builtin_alloca" not in got, sorted(got)[:30])
    got, d = ask("    var t: __builtin_al")
    check(label + "a type position offers no builtin", "__builtin_alloca" not in got, sorted(got)[:30])
    got, d = ask("    eval if defined!(MY")
    check(label + "defined!( offers the command line's -D names", d.get("how") == "index" and "MYFLAG" in got, (d, sorted(got)[:30]))
    got, d = ask("    eval if defined!(__")
    check(label + "defined!( offers the target's predefined macros",
          (("__linux__" in got) or not on_linux) and any(n.startswith("__kairo_env_") for n in got), (d, sorted(got)[:30]))
    check(label + "and neither keywords nor builtins", "return" not in got and "fn" not in got and "__builtin_alloca" not in got, sorted(got)[:30])
    got, d = ask("    var t: __lin")
    check(label + "a type position offers no macro name", "__linux__" not in got and "MYFLAG" not in got, sorted(got)[:30])
    got, d = ask("    var q = __lin")
    check(label + "an expression outside defined!( offers no macro name", "__linux__" not in got and "MYFLAG" not in got, sorted(got)[:30])
    check(label + "clean shutdown", c.stop() == 0)


LITERALS = r"""eval A = 3 * 4 + 1
eval B = A * 2

fn main() -> i32 {
    var a = 42u8
    var h = 0xFF
    var b = 0b1010
    var f = 1.5
    var g: f32 = 2.5
    var c = '\n'
    var u = '\u00e9'
    var t = true
    var s = "caf\u00e9"
    var r = r"a\nb"
    var x = f"n = {a}"
    var y = b"\x01AB"
    var n: i32? = null
    var l = [1, 2, 3]
    var m = {"k": 1}
    var tp = (1, "two")
    var z = A + B
    return 0
}
"""


def literal_hovers(exe, base):
    """Hover on a literal says its type and value (the compiler's own: the
    type Sema gave it, the bytes its lexer decoded), and on an eval binding
    the value the constant evaluator folded. Both come from the worker's
    snapshot: the server has no compiler to ask."""
    root = os.path.join(base, "literal-hovers")
    os.makedirs(os.path.join(root, "src"))
    open(os.path.join(root, "src", "main.k"), "w").write(LITERALS)
    open(os.path.join(root, "kairo_compile.json"), "w").write(
        '{ "version": 1, "entries": [ { "entry": "src/main.k", "args": [] } ] }\n')
    M = "src/main.k"
    label = "literal hover: "
    c = Client(exe, root)
    c.start({"debounceMs": 50})
    c.open(M, LITERALS)
    c.settle()
    check(label + "(the entry is analysed)", wait_for(lambda: any(n["method"] == "$/kals/analysed" for n in c.notes), 120, c))

    def hv(needle, off=0, nth=0):
        h = c.request("textDocument/hover", c.at(M, *pos(LITERALS, needle, off, nth)), timeout=120)
        return ((h or {}).get("contents") or {}).get("value", ""), h

    v, h = hv("42u8", 1)
    check(label + "an integer: its suffixed type, and decimal, hex and binary",
          "(literal) 42u8: u8" in v and "decimal 42, hex 0x2A, binary 0b101010" in v, h)
    v, h = hv("0xFF", 2)
    check(label + "a hex integer: the inferred type and the other bases",
          "(literal) 0xFF: i32" in v and "decimal 255, hex 0xFF, binary 0b11111111" in v, h)
    v, h = hv("0b1010", 3)
    check(label + "a binary integer", "decimal 10, hex 0xA, binary 0b1010" in v, h)
    v, h = hv("1.5", 1)
    check(label + "a float: its type and value", "(literal) 1.5: f64" in v and "value 1.5" in v, h)
    v, h = hv("2.5", 1)
    check(label + "a float typed by its context", "(literal) 2.5: f32" in v and "value 2.5" in v, h)
    v, h = hv(r"'\n'", 1)
    check(label + "a char: the escape resolved to its code point",
          r"(literal) '\n': char" in v and "U+000A, decimal 10, 1 byte in UTF-8" in v, h)
    v, h = hv(r"'\u00e9'", 1)
    check(label + "a char outside ASCII: code point and UTF-8 length",
          "U+00E9, decimal 233, 2 bytes in UTF-8" in v, h)
    v, h = hv("true", 1)
    check(label + "a bool", "(literal) true: bool" in v and "value true" in v, h)
    v, h = hv('"caf', 2)
    check(label + "a string: byte and character counts, and the decoded text",
          "5 bytes, 4 characters" in v and "decoded:" in v and "caf\u00e9" in v.split("decoded:")[-1] and ": string" in v, h)
    v, h = hv('r"a', 2)
    check(label + "a raw string: the prefix keeps backslashes", "4 bytes, 4 characters" in v and "the `r` prefix keeps backslashes" in v, h)
    v, h = hv('f"n', 3)
    check(label + "a format string: the bytes its buffer reserves", "format string, size 8 bytes" in v and "hole" not in v, h)
    v, h = hv("{a}", 1)
    check(label + "a name in a format string's hole keeps its own hover", "var a: u8" in v and "(literal)" not in v, h)
    v, h = hv('b"\\x', 3)
    check(label + "a byte string: its type, length and bytes",
          "[const u8;]" in v and "byte string" in v and "3 bytes" in v and "bytes 01 41 42" in v, h)
    v, h = hv('b"\\x', 0)
    check(label + "a byte string's prefix hovers as the literal", "byte string" in v, h)
    v, h = hv("null", 1)
    check(label + "null: its target type", "(literal) null: i32?" in v, h)
    v, h = hv("[1, 2, 3]", 0)
    check(label + "a list: its type, length and element type", "3 elements of `i32`" in v, h)
    v, h = hv("(1, ", 0)
    check(label + "a tuple: its length", "2 elements" in v, h)
    v, h = hv('{"k"', 0)
    check(label + "a map: its entries", "1 entry" in v, h)
    v, h = hv("A = 3", 0)
    check(label + "an eval binding at its declaration: the folded value",
          "decimal 13, hex 0xD, binary 0b1101" in v, h)
    v, h = hv("A + B", 4)
    check(label + "an eval binding at a use: the value folded through another binding",
          "decimal 26, hex 0x1A, binary 0b11010" in v, h)
    check(label + "clean shutdown", c.stop() == 0)


def completion_marker(exe, root):
    """The compiler's own completion (the marker path), with the index
    path off: what answers a receiver the tables do not type, and what
    Dev/completion_oracle.py compares the index path with."""
    live_on = os.environ.get("KALS_LIVE_CHECK") == "1"
    label = "marker completion: "
    c = Client(exe, root)
    c.start({"indexCompletion": False})
    M = "src/main.k"
    src = c.open(M)
    c.settle()
    l, _ = pos(src, "return 0", 0, 0)
    lines = src.split("\n")
    ver = [5]

    def complete(text_line, ch):
        ver[0] += 1
        c.change(M, ver[0], "\n".join(lines[:l] + [text_line] + lines[l:]))
        return c.request("textDocument/completion", c.at(M, l, ch))["items"]

    it = complete("    c.", 6)
    check(label + "members", {i["label"] for i in it} == {"x", "y", "norm1"}, it)
    c.pump(0.3)   # the notification follows the answer
    how = [n["params"]["how"] for n in c.notes if n["method"] == "$/kals/completed"]
    check(label + ("the live worker tried the marked buffer aside, no process" if live_on else "a process per request"),
          how and how[-1] == ("live" if live_on else "run"), how)
    it = complete("    c.no", 8)
    check(label + "members with a prefix typed", "norm1" in {i["label"] for i in it}, it)
    # `c.no` is `c.`'s marked buffer (the marker replaces the word): the
    # last answer's items, no second re-check.
    c.pump(0.3)
    how = [n["params"]["how"] for n in c.notes if n["method"] == "$/kals/completed"]
    check(label + "the word grown: from the last answer", how and how[-1] == "memo", how)
    it = complete("    io::", 8)
    check(label + "module contents", "println" in {i["label"] for i in it} and "write_line_" not in {i["label"] for i in it}, it)
    it = complete("    Color::", 11)
    check(label + "enum variants", {"Red", "Green", "Blue"} <= {i["label"] for i in it}, it)
    it = complete("    cl", 6)
    names = [i["label"] for i in it]
    check(label + "scope", all(n in names for n in ("clamp", "c", "col", "LIMIT", "Point", "describe", "return")), names[:40])
    check(label + "locals first", names.index("col") < names.index("Point"), names[:20])
    check(label + "the locals are this function's (not the one above's)", "v" not in names, names[:12])
    check(label + "items say what they replace", all("textEdit" in i for i in it), it[:2])
    it = complete("    desc", 8)
    d1 = next((i for i in it if i["label"] == "describe"), None)
    check(label + "documentation is not in the list", d1 is not None and "documentation" not in d1, d1)
    if d1:
        rs = c.request("completionItem/resolve", d1)
        check(label + "resolve adds the documentation", rs and "Describes" in rs.get("documentation", {}).get("value", "") and rs["label"] == "describe", rs)
    it = complete('    io::println(f"p {c.} and {n + 1} {describe(n)}")', 23)
    check(label + "inside an f-string", {i["label"] for i in it} == {"x", "y", "norm1"}, it)
    c.pump(0.3)
    how = [n["params"]["how"] for n in c.notes if n["method"] == "$/kals/completed"]
    # `c.no` and `desc` are the marked buffers of `c.` and `cl`
    check(label + "every one of them the same way", len(how) >= 7 and set(how) == {"live" if live_on else "run", "memo"}
          and how.count("memo") == 2, how)
    check(label + "clean shutdown", c.stop() == 0)


COMP_VAULT = """/// A vault.
pub class Vault {
    priv var code: i32 = 0
    prot var mid: i32 = 0
    pub var name: i32 = 0

    priv fn hidden(const self) -> i32 {
        return self.code
    }

    /// Opens the vault.
    pub fn open(const self) -> i32 {
        return self.hidden()
    }
}

pub class Strong derives Vault {
    pub var bolts: i32 = 0
}

pub class Sealed derives priv Vault {
    pub var wax: i32 = 0
}

pub fn make_vault() -> Vault {
    var v = Vault {}
    return v
}

pub fn pick(v: i32) -> Vault {
    return make_vault()
}

pub fn pick(const s: Strong) -> Strong {
    return s
}

priv fn file_private() -> i32 {
    return 1
}

pub class Shelf {
    pub var rows: [Vault]
    pub var spare_: Vault

    pub fn op [] (self, i: usize) -> Vault {
        return self.rows[i]
    }
}

pub fn all_vaults() -> [Vault] {
    var out: [Vault]
    return out
}
"""

COMP_EXT = """import vault::Vault

extend Vault {
    pub fn extra_power(const self) -> i32 {
        return self.name
    }
}

extend i32 {
    pub static fn from_vault(const v: Vault) -> i32 {
        return v.name
    }
}
"""

COMP_MAIN = """import std::io
import vault
import vault::{
    Sealed,
    Strong,
    Vault,
    make_vault,
    pick,
}
import ext

ffi "c++" import "geometry.hh"

macro twice!(x) { x + x }

const LIMIT: i32 = 10

fn helper(v: i32) -> i32 {
    return v
}

class Mine derives Vault {
    pub var own: i32 = 0

    fn peek(const self) -> i32 {
        return self.own
    }
}

fn main() -> i32 {
    var box = make_vault()
    var strong = Strong {}
    var sealed = Sealed {}
    var count = helper(twice!(2))
    for step in 0..3 {
        var inner = step
        count = count + inner
    }

    var boxes: [Vault]
    return count
}
"""

COMP_OTHER = """import vault::{
    Vault,
    make_vault,
}

pub fn other() -> i32 {
    var box = make_vault()
    return box.name
}
"""


def completion_index(exe, base):
    """Completion answered from the index: the declaration tables,
    the file's scope rows and the buffer's text, with no compile and no
    worker; the compiler is asked only for a receiver the tables do not
    type. Run in both modes: the index path is the same, the fallback is the
    live worker's copy or a run."""
    root = os.path.join(base, "completion")
    os.makedirs(os.path.join(root, "src"))
    os.makedirs(os.path.join(root, "inc", "shapes"))
    for name, text in (("vault.k", COMP_VAULT), ("ext.k", COMP_EXT), ("main.k", COMP_MAIN), ("other.k", COMP_OTHER)):
        open(os.path.join(root, "src", name), "w").write(text)
    open(os.path.join(root, "inc", "geometry.hh"), "w").write("inline int area(int w, int h) { return w * h; }\n")
    open(os.path.join(root, "inc", "shapes", "circle.hh"), "w").write("inline int circle() { return 3; }\n")
    open(os.path.join(root, "kairo_compile.json"), "w").write(
        '{ "version": 1, "entries": [ { "entry": "src/main.k", "args": ["-I", "src", "--cxx-include", "inc"] },'
        ' { "entry": "src/other.k", "args": ["-I", "src"] } ] }\n')
    live_on = os.environ.get("KALS_LIVE_CHECK") == "1"
    c = Client(exe, root)
    c.start({"debounceMs": 50})
    M, O, V = "src/main.k", "src/other.k", "src/vault.k"
    c.open(M, COMP_MAIN)
    c.open(O, COMP_OTHER)
    c.open(V, COMP_VAULT)
    c.settle()
    # Both entries' first checks: the index path needs each one's tables.
    both = lambda: {os.path.basename(n["params"]["entry"]) for n in c.notes if n["method"] == "$/kals/analysed"} >= {"main.k", "other.k"}
    check("index completion: (both entries are analysed)", wait_for(both, 120, c))
    ver = [10]

    def ask(rel, text, needle, col=None, settle=False):
        """Changes `rel` to `text` and completes at the end of the first
        line holding `needle` (or at column `col` of it)."""
        ver[0] += 1
        c.change(rel, ver[0], text)
        if settle:
            c.settle()
        rows = text.split("\n")
        line = next((i for i, l in enumerate(rows) if l == needle), None)
        if line is None:
            line = next(i for i, l in enumerate(rows) if needle in l)
        ch = len(rows[line]) if col is None else col
        start = len(c.notes)
        r = c.request("textDocument/completion", c.at(rel, line, ch))
        c.pump(0.2)
        done = [n["params"] for n in c.notes[start:] if n["method"] == "$/kals/completed"]
        return (r or {}).get("items", []), (done[-1] if done else {})

    def names(items):
        return [i["label"] for i in items]

    tail = "    return count\n"
    with_line = lambda line, src=COMP_MAIN: src.replace(tail, line + "\n" + tail)

    # --- a plain name, in a buffer that parses and in one that does not
    it, d = ask(M, with_line("    co"), "    co")
    n = names(it)
    check("index completion: a plain name is answered from the index", d.get("how") == "index" and d.get("what") == "name", d)
    check("index completion: locals, parameters' file, imports, builtins", all(x in n for x in ("count", "box", "strong", "helper", "LIMIT", "Vault", "make_vault", "io", "string")), n[:30])
    check("index completion: a local of a block that has closed is not offered", "inner" not in n and "step" not in n, n[:12])
    check("index completion: the list is whole (the client filters it)", isinstance(it, list) and len(n) > 50, len(n))
    it, d = ask(M, with_line("    var broken = (1 +\n    co"), "    co")
    n = names(it)
    check("index completion: a plain name in a buffer that does not parse", d.get("how") == "index" and all(x in n for x in ("count", "box", "helper", "Vault")), (d, n[:12]))
    check("index completion: under 50 ms of server time", 0 < d.get("us", 10 ** 9) < 50000, d)

    # --- loop variables
    in_loop = COMP_MAIN.replace("        count = count + inner\n", "        st\n        count = count + inner\n")
    it, d = ask(M, in_loop, "        st")
    check("index completion: a `for .. in` variable inside its loop", d.get("how") == "index" and {"step", "inner", "count"} <= set(names(it)), (d, names(it)[:8]))
    it, d = ask(M, with_line("    for var idx: i32 = 0; idx < 3; ++idx {\n        id\n    }"), "        id")
    check("index completion: a `for var i = ..; ..; ..` variable inside its loop", d.get("how") == "index" and "idx" in names(it), (d, names(it)[:8]))
    it, d = ask(M, with_line("    for var idx: i32 = 0; idx < 3; ++idx {\n        count = idx\n    }\n    co"), "    co")
    check("index completion: and not after it", d.get("how") == "index" and "idx" not in names(it) and "count" in names(it), (d, names(it)[:8]))

    # --- the cursor in the middle of a name (what a backspace leaves)
    text = with_line("    var again = helper(count)")
    line = next(i for i, l in enumerate(text.split("\n")) if "var again" in l)
    col = text.split("\n")[line].index("helper") + 3
    it, d = ask(M, text, "var again", col)
    h = next((i for i in it if i["label"] == "helper"), None)
    check("index completion: inside a name, after a deletion", d.get("how") == "index" and h is not None, (d, names(it)[:8]))
    check("index completion: the item replaces the name up to the cursor",
          h and h["textEdit"]["range"]["start"]["character"] == col - 3 and h["textEdit"]["range"]["end"]["character"] == col, h)

    # --- members: access, extensions, inheritance
    it, d = ask(M, with_line("    box."), "    box.")
    n = set(names(it))
    check("index completion: members from the index", d.get("how") == "index" and d.get("what") == "member" and {"name", "open"} <= n, (d, n))
    check("index completion: a priv member is not offered from another file", "code" not in n and "hidden" not in n, n)
    check("index completion: nor a prot one outside its module", "mid" not in n, n)
    check("index completion: an extension member is offered where its file is imported", "extra_power" in n, n)
    it, d = ask(O, COMP_OTHER.replace("    return box.name", "    box.\n    return box.name"), "    box.")
    n = set(names(it))
    check("index completion: and not where it is not", d.get("how") == "index" and "extra_power" not in n and "name" in n, (d, n))
    it, d = ask(V, COMP_VAULT.replace("    var v = Vault {}", "    var v = Vault {}\n    v."), "    v.")
    n = set(names(it))
    check("index completion: in its own file a priv member is offered", d.get("how") == "index" and {"code", "hidden", "mid", "name", "open"} <= n, (d, n))
    it, d = ask(M, with_line("    strong."), "    strong.")
    n = set(names(it))
    check("index completion: inherited members", d.get("how") == "index" and {"bolts", "name", "open"} <= n and "code" not in n, (d, n))
    in_sub = COMP_MAIN.replace("        return self.own\n", "        self.\n        return self.own\n")
    it, d = ask(M, in_sub, "        self.")
    n = set(names(it))
    check("index completion: a subclass in another file reaches its base's prot members, not its priv ones",
          d.get("how") == "index" and {"own", "mid", "name", "open", "peek"} <= n and "code" not in n and "hidden" not in n, (d, n))
    it, d = ask(M, with_line("    sealed."), "    sealed.")
    n = set(names(it))
    check("index completion: a base's members behind a `derives priv` edge are not offered from another file",
          d.get("how") == "index" and "wax" in n and "name" not in n and "open" not in n, (d, n))
    it, d = ask(M, with_line("    vault::"), "    vault::")
    n = set(names(it))
    check("index completion: a module's names, without its file-private ones", d.get("how") == "index" and {"Vault", "make_vault"} <= n and "file_private" not in n, (d, n))
    it, d = ask(M, with_line("    make_vault()."), "    make_vault().")
    check("index completion: a call's result", d.get("how") == "index" and {"name", "open"} <= set(names(it)), (d, names(it)))
    op = next((i for i in it if i["label"] == "open"), None)
    it2, d2 = ask(M, with_line("    pick(strong)."), "    pick(strong).")
    check("index completion: overloads that return different types are the compiler's to choose between",
          d2.get("how") == ("live" if live_on else "run") and {"bolts", "name"} <= set(names(it2)), (d2, names(it2)))
    it2, d2 = ask(M, with_line("    make_vault."), "    make_vault.")
    check("index completion: a function that is not called is not its result", d2.get("how") != "index" and "open" not in names(it2), (d2, names(it2)))
    rs = c.request("completionItem/resolve", op) if op else None
    check("index completion: resolve reads the `///` block", rs and "Opens the vault" in rs.get("documentation", {}).get("value", ""), rs)
    check("index completion: items carry the signature", op and op.get("detail") == "fn open(const self) -> i32", op)

    # --- the index of a text that was checked with an error in it (a name
    # still being typed) has no type for an inferred local: its
    # initialiser is read instead
    ver[0] += 1
    c.change(M, ver[0], with_line("    co"))
    c.settle()
    c.pump(0.5)
    it, d = ask(M, with_line("    co\n    box."), "    box.")
    check("index completion: an inferred local's members when the file was last checked with an error in it",
          d.get("how") == "index" and {"name", "open"} <= set(names(it)) and "code" not in names(it), (d, names(it)))
    ver[0] += 1
    c.change(M, ver[0], COMP_MAIN)
    c.settle()

    # --- a name typed since the index was built
    it, d = ask(M, with_line("    var fresh = Vault {}\n    fre"), "    fre")
    check("index completion: a local typed since the last index", d.get("how") == "index" and "fresh" in names(it), (d, names(it)[:8]))
    it, d = ask(M, with_line("    var fresh = Vault {}\n    fresh."), "    fresh.")
    check("index completion: and its members, from its initialiser", d.get("how") == "index" and {"name", "open"} <= set(names(it)), (d, names(it)))

    it, d = ask(M, with_line("    var twice_of = fn (seed: i32) -> i32 {\n        se\n    }"), "        se")
    check("index completion: a closure's parameter, typed since", d.get("how") == "index" and "seed" in names(it) and "count" in names(it), (d, names(it)[:8]))
    it, d = ask(M, with_line("    var twice_of = fn (seed: i32) -> i32 {\n        return seed\n    }\n    co"), "    co")
    check("index completion: and not after the closure has closed", d.get("how") == "index" and "seed" not in names(it) and "twice_of" in names(it), (d, names(it)[:8]))

    # --- subscripted and parenthesised receivers, from the tables
    it, d = ask(M, with_line("    boxes[0]."), "    boxes[0].")
    check("index completion: a `[T]` local's element, from the index",
          d.get("how") == "index" and {"name", "open"} <= set(names(it)) and "code" not in names(it), (d, names(it)))
    it, d = ask(M, with_line("    var by_name: {string: Vault}\n    by_name[\"a\"]."), "    by_name[")
    check("index completion: a `{K: V}` local's value, typed since the last index",
          d.get("how") == "index" and {"name", "open"} <= set(names(it)), (d, names(it)))
    it, d = ask(M, with_line("    var shelf = vault::Shelf {}\n    shelf.rows[1]."), "    shelf.rows[")
    check("index completion: a field's element, from its table row",
          d.get("how") == "index" and {"name", "open"} <= set(names(it)), (d, names(it)))
    it, d = ask(M, with_line("    vault::all_vaults()[0]."), "    vault::all_vaults()")
    check("index completion: the element of what a call returns",
          d.get("how") == "index" and {"name", "open"} <= set(names(it)), (d, names(it)))
    it, d = ask(M, with_line("    (box)."), "    (box).")
    check("index completion: a parenthesised receiver", d.get("how") == "index" and {"name", "open"} <= set(names(it)), (d, names(it)))
    it, d = ask(M, with_line("    (boxes[0]).na"), "    (boxes[0]).na")
    check("index completion: a parenthesised subscript", d.get("how") == "index" and {"name", "open"} <= set(names(it)), (d, names(it)))

    it, d = ask(M, with_line("    var shelf = vault::Shelf {}\n    shelf[0]."), "    shelf[0].")
    check("index completion: a type's own `op []`, from its row", d.get("how") == "index" and {"name", "open"} <= set(names(it)), (d, names(it)))

    in_shelf = COMP_VAULT.replace("        return self.rows[i]\n", "        self[0].\n        return self.rows[i]\n")
    it, d = ask(V, in_shelf, "        self[0].")
    check("index completion: `self[i]`, the enclosing type's own `op []` (P1002)",
          d.get("how") == "index" and {"name", "open", "code"} <= set(names(it)), (d, names(it)))
    it, d = ask(M, with_line("    var maybe: Vault? = make_vault()\n    maybe?."), "    maybe?.")
    check("index completion: a nullable's safe access `x?.` (P1002)", d.get("how") == "index" and {"name", "open"} <= set(names(it)), (d, names(it)))
    it, d = ask(M, with_line("    var shelf = vault::Shelf {}\n    shelf.spare_."), "    shelf.spare_.")
    check("index completion: a step named with a trailing underscore is typed through, from another file (P1002)",
          d.get("how") == "index" and {"name", "open"} <= set(names(it)), (d, names(it)))
    it, d = ask(M, with_line("    var shelf = vault::Shelf {}\n    shelf."), "    shelf.")
    check("index completion: (though it is not offered there)", d.get("how") == "index" and "rows" in names(it) and "spare_" not in names(it), (d, names(it)))
    it, d = ask(M, with_line("    var at = &box\n    (*at)."), "    (*at).")
    check("index completion: a dereferenced pointer `(*p).` (P1002)", d.get("how") == "index" and {"name", "open"} <= set(names(it)), (d, names(it)))

    # --- a receiver the tables do not type: the compiler answers
    it, d = ask(M, with_line("    boxes[0..1]."), "    boxes[0..1].")
    check("index completion: a range subscript (a slice, not an element) falls back to the compiler" + (" (the live worker's copy)" if live_on else " (a run)"),
          d.get("how") == ("live" if live_on else "run") and "name" not in names(it), (d, names(it)))
    it, d = ask(M, with_line("    (box as Vault)."), "    (box as Vault).")
    check("index completion: a parenthesised expression that is not a chain falls back", d.get("how") != "index", d)

    # --- a primitive's name before `::`: its associated constants,
    # the compiler's own list, and the statics of the `extend` blocks of it
    # the file sees; from the index, where it went to the compiler
    it, d = ask(M, with_line("    usize::"), "    usize::")
    n = set(names(it))
    check("index completion: `usize::` from the index: its limits", d.get("how") == "index" and {"MAX", "MIN", "BITS"} <= n and "EPSILON" not in n, (d, n))
    mx = next((i for i in it if i["label"] == "MAX"), None)
    check("index completion: a limit says its type", mx and mx.get("detail") == "const MAX: usize", mx)
    it, d = ask(M, with_line("    f64::"), "    f64::")
    n = set(names(it))
    check("index completion: `f64::` offers a float's limits", d.get("how") == "index" and {"EPSILON", "NAN", "INFINITY", "MAX", "DIGITS"} <= n, (d, n))
    it, d = ask(M, with_line("    i32::"), "    i32::")
    n = set(names(it))
    check("index completion: `i32::` offers an `extend i32` static where its file is imported", d.get("how") == "index" and {"MAX", "from_vault"} <= n, (d, n))
    it, d = ask(O, COMP_OTHER.replace("    return box.name", "    i32::\n    return box.name"), "    i32::")
    n = set(names(it))
    check("index completion: and not where it is not", d.get("how") == "index" and "MAX" in n and "from_vault" not in n, (d, n))

    # --- the type a local typed since the last index plainly has
    it, d = ask(M, with_line("    var fresh = Vault {}\n    var seven = 7\n    var half = 0.5\n    var word = \"w\"\n    var made = make_vault()\n    var same = \"a\" == \"b\"\n    fre"), "    fre")
    det = {i["label"]: i.get("detail", "") for i in it}
    check("index completion: a local typed since shows a construction's type", det.get("fresh") == "fresh: Vault", det.get("fresh"))
    check("index completion: and a literal's default type",
          det.get("seven") == "seven: i32" and det.get("half") == "half: f64" and det.get("word") == "word: string", (det.get("seven"), det.get("half"), det.get("word")))
    check("index completion: but not a call's (the function's to say), nor a comparison of literals",
          not det.get("made", "").startswith("made:") and not det.get("same", "").startswith("same:"), (det.get("made"), det.get("same")))

    # --- a `case` pattern's bindings typed since the last index
    it, d = ask(M, with_line("    match count {\n        case var bound where bound > 1 {\n            bo\n        }\n        default { }\n    }"), "            bo")
    check("index completion: a `case` binding typed since, inside its arm", d.get("how") == "index" and "bound" in names(it), (d, names(it)[:8]))
    it, d = ask(M, with_line("    match count {\n        case var bound where bound > 1 {\n            count = bound\n        }\n        default { }\n    }\n    bo"), "    bo")
    check("index completion: and not after the arm", d.get("how") == "index" and "bound" not in names(it) and "boxes" in names(it), (d, names(it)[:8]))

    # --- a macro's name typed before its `!`: the item replaces the `!` too
    text = with_line("    var tw_ = tw!(1)")
    line = next(i for i, l in enumerate(text.split("\n")) if "var tw_" in l)
    col = text.split("\n")[line].index("tw!(") + 2
    it, d = ask(M, text, "var tw_", col)
    tw = next((i for i in it if i["label"] == "twice!"), None)
    check("index completion: a macro before an existing `!` replaces it, and inserts no second one",
          tw and tw["textEdit"]["range"]["end"]["character"] == col + 1 and tw["textEdit"]["newText"] == "twice!"
          and "insertTextFormat" not in tw, tw)
    hp = next((i for i in it if i["label"] == "helper"), None)
    check("index completion: (the other items there do not)", hp and hp["textEdit"]["range"]["end"]["character"] == col, hp)
    text = with_line("    var ne = count!=1")
    line = next(i for i, l in enumerate(text.split("\n")) if "var ne" in l)
    col = text.split("\n")[line].index("count!=") + 3
    it, d = ask(M, text, "var ne", col)
    tw = next((i for i in it if i["label"] == "twice!"), None)
    check("index completion: not before `!=`", tw and tw["textEdit"]["range"]["end"]["character"] == col, tw)

    # --- keywords, by position
    it, d = ask(M, with_line("    re"), "    re")
    n = names(it)
    check("index completion: statement keywords at a statement's start", {"return", "var", "if", "for"} <= set(n) and "import" not in n and "derives" not in n, [x for x in n if x in ("return", "import", "derives")])
    it, d = ask(M, with_line("    var typed: "), "    var typed: ")
    n = names(it)
    check("index completion: a type position offers types", {"i32", "Vault", "string"} <= set(n) and "return" not in n and "count" not in n and "helper" not in n, n[:20])
    it, d = ask(M, COMP_MAIN + "\np", "p")
    n = names(it)
    check("index completion: declaration keywords at file level", {"pub", "priv", "fn", "class"} <= set(n) and "return" not in n, [x for x in n if x in ("pub", "fn", "return")])
    it, d = ask(M, with_line("    var nn"), "    var nn")
    check("index completion: nothing where a name is being declared", d.get("what") == "none" and it == [], (d, names(it)[:5]))
    it, d = ask(M, with_line("    // co"), "    // co")
    check("index completion: nothing in a comment", d.get("what") == "none" and it == [], d)
    it, d = ask(M, with_line('    io::println("co'), 'io::println("co')
    check("index completion: nothing in a string", d.get("what") == "none" and it == [], d)

    # --- a trigger character answers only where it means its trigger
    text = with_line("    var half = count /")
    ver[0] += 1
    c.change(M, ver[0], text)
    line = next(i for i, l in enumerate(text.split("\n")) if l == "    var half = count /")
    params = c.at(M, line, len("    var half = count /"))
    params["context"] = {"triggerKind": 2, "triggerCharacter": "/"}
    r = c.request("textDocument/completion", params)
    check("index completion: `/` typed as a division asks for nothing", (r or {}).get("items") == [], r)
    params = c.at(M, line, len("    var half = count /"))
    r = c.request("textDocument/completion", params)
    check("index completion: (asked for by hand there, names are offered)", len((r or {}).get("items", [])) > 50, r)

    # --- attributes
    it, d = ask(M, with_line("    @"), "    @")
    n = names(it)
    al = next((i for i in it if i["label"] == "align"), None)
    check("index completion: attributes after `@`", d.get("what") == "attribute" and {"deprecated", "align", "likely", "pure", "no_warn"} <= set(n), (d, n))
    check("index completion: an attribute says how it is written and what it does",
          al and al.get("detail") == "@align(N)" and "alignment" in al.get("documentation", {}).get("value", ""), al)
    it, d = ask(M, COMP_MAIN.replace("fn helper", "@\nfn helper"), "@", 1)
    n = names(it)
    check("index completion: before a function, the attributes a function takes", {"pure", "deprecated", "no_inline"} <= set(n) and "packed" not in n and "likely" not in n, n)

    # --- macros
    it, d = ask(M, with_line("    tw"), "    tw")
    tw = next((i for i in it if i["label"] == "twice!"), None)
    st = next((i for i in it if i["label"] == "stringify!"), None)
    check("index completion: the file's macros", tw and tw.get("detail") == "twice!(x)", (tw, d, names(it)[:6]))
    check("index completion: the builtin macros, each with a line on what it does",
          st and st.get("detail") == "stringify!(a)" and "string literal" in st.get("documentation", {}).get("value", ""), st)

    # --- imports and headers
    it, d = ask(M, "import va\n" + COMP_MAIN, "import va")
    check("index completion: an import's path", d.get("what") == "import" and "vault" in names(it), (d, names(it)))
    it, d = ask(M, "import vault::{Vault, ma\n" + COMP_MAIN, "import vault::{Vault, ma")
    check("index completion: an import's names", d.get("what") == "import" and "make_vault" in names(it), (d, names(it)))
    it, d = ask(M, 'ffi "c++" import "\n' + COMP_MAIN, 'ffi "c++" import "')
    n = names(it)
    check("index completion: a C++ header: the project's and the library's", d.get("what") == "header" and {"geometry.hh", "shapes", "vector", "cstdio"} <= set(n), (d, n[:20]))
    it, d = ask(M, 'ffi "c++" import "shapes/\n' + COMP_MAIN, 'ffi "c++" import "shapes/')
    check("index completion: a header's directory", d.get("what") == "header" and names(it) == ["circle.hh"], (d, names(it)))
    it, d = ask(M, 'ffi "c" import "std\n' + COMP_MAIN, 'ffi "c" import "std')
    n = names(it)
    check("index completion: a C header", {"stdio.h", "stdlib.h"} <= set(n) and "vector" not in n, n[:20])

    c.change(M, 900, COMP_MAIN)
    check("index completion: clean shutdown", c.stop() == 0)

    # --- the answer an editor gets: one that reads the list's default
    # range and takes snippets (VS Code, Zed). The client above declares
    # neither, so every item carried its own textEdit and plain text.
    c = Client(exe, root)
    c.start({"debounceMs": 50}, capabilities={"textDocument": {"completion": {
        "completionItem": {"snippetSupport": True},
        "completionList": {"itemDefaults": ["commitCharacters", "editRange", "insertTextFormat"]}}}})
    c.open(M, COMP_MAIN)
    c.settle()

    def ask_list(text, needle):
        ver[0] += 1
        c.change(M, ver[0], text)
        rows = text.split("\n")
        line = next(i for i, l in enumerate(rows) if l == needle)
        return c.request("textDocument/completion", c.at(M, line, len(needle))), line

    r, line = ask_list(with_line("    tw"), "    tw")
    its = (r or {}).get("items", [])
    rng = (r or {}).get("itemDefaults", {}).get("editRange")
    check("index completion: the range is stated once for the list, where the client reads it there",
          rng == {"start": {"line": line, "character": 4}, "end": {"line": line, "character": 6}} and its and not any("textEdit" in i for i in its), (rng, its[:1]))
    tw = next((i for i in its if i["label"] == "twice!"), None)
    check("index completion: a macro is a snippet with a placeholder per parameter",
          tw and tw.get("insertTextFormat") == 2 and tw.get("textEditText") == "twice!(${1:x})", tw)
    plain = next((i for i in its if i["label"] == "helper"), None)
    check("index completion: an item whose text is its label carries no text of its own",
          plain and "textEditText" not in plain and "insertTextFormat" not in plain, plain)
    r, line = ask_list(with_line("    @"), "    @")
    its = (r or {}).get("items", [])
    al = next((i for i in its if i["label"] == "align"), None)
    pk = next((i for i in its if i["label"] == "packed"), None)
    check("index completion: an attribute with an argument is a snippet", al and al.get("insertTextFormat") == 2 and al.get("textEditText") == "align(${1:N})", al)
    check("index completion: one without is plain text", pk and "insertTextFormat" not in pk and "textEditText" not in pk, pk)
    check("index completion: clean shutdown of the editor-shaped client", c.stop() == 0)

    # --- the compiler's list, when the index path is turned off
    c = Client(exe, root)
    c.start({"debounceMs": 50, "indexCompletion": False})
    c.open(M, COMP_MAIN)
    c.settle()
    it, d = ask(M, with_line("    box."), "    box.")
    n = set(names(it))
    check("index completion off: the compiler's list, with the same access and extensions",
          d.get("how") == ("live" if live_on else "run") and {"name", "open", "extra_power"} <= n and "code" not in n and "hidden" not in n and "mid" not in n, (d, n))
    it, d = ask(M, COMP_MAIN.replace("        return self.own\n", "        self.\n        return self.own\n"), "        self.")
    n = set(names(it))
    check("index completion off: a subclass in another file reaches its base's prot members, not its priv ones",
          {"own", "mid", "name", "open", "peek"} <= n and "code" not in n and "hidden" not in n, (d, n))
    it, d = ask(M, with_line("    sealed."), "    sealed.")
    n = set(names(it))
    check("index completion off: nor a base's members behind a `derives priv` edge", "wax" in n and "name" not in n and "open" not in n, (d, n))
    it, d = ask(M, with_line("    strong."), "    strong.")
    n = set(names(it))
    check("index completion off: inherited members", {"bolts", "name", "open", "extra_power"} <= n and "code" not in n, (d, n))
    it, d = ask(M, with_line("    vault::"), "    vault::")
    n = set(names(it))
    check("index completion off: a module's names, without its file-private ones", {"Vault", "make_vault"} <= n and "file_private" not in n, (d, n))
    it, d = ask(M, COMP_MAIN.replace("        count = count + inner\n", "        st\n        count = count + inner\n"), "        st")
    check("index completion off: a `for .. in` variable inside its loop", {"step", "inner"} <= set(names(it)), (d, names(it)[:8]))
    it, d = ask(M, with_line("    i32::"), "    i32::")
    n = set(names(it))
    check("index completion off: `i32::` lists the limits and the `extend i32` statics (P1004)",
          d.get("how") != "index" and {"MAX", "MIN", "BITS", "from_vault"} <= n and "EPSILON" not in n, (d, n))
    it, d = ask(M, with_line("    co"), "    co")
    n = names(it)
    check("index completion off: and the function's locals", d.get("how") != "index" and {"count", "box", "strong", "helper"} <= set(n), n[:12])
    check("index completion off: a local of a block that has closed is not offered (P1002)", "inner" not in n and "step" not in n, n[:12])
    in_field = COMP_MAIN.replace("        return self.own\n    }\n", "        var peeked = self.own\n        return peeked\n    }\n\n    pub var later: i32 = pe\n")
    it, d = ask(M, in_field, "    pub var later: i32 = pe")
    n = names(it)
    check("index completion off: a field's initialiser after a method is not inside that method (P1002)",
          d.get("how") != "index" and "peeked" not in n and "own" in n, n[:12])
    check("index completion off: clean shutdown", c.stop() == 0)


COND_LIB = """pub class Vault {
    pub var name: i32 = 0
}

pub interface Small {
    fn small(const self) -> i32
}

pub class A {
    pub fn A(self) { }
}

pub class B {
    pub fn B(self) { }
}

extend A impl Small {
    fn small(const self) -> i32 = 1
}

pub class <T> Box {
    pub var v: T
}

extend <T impl Small> Box<T> {
    pub fn shrink(self) -> i32 = 1
}

extend <T> Box<T> {
    pub fn every(self) -> i32 = 2
}

pub fn small_box() -> Box<A> {
    return Box<A> { v: A() }
}

pub fn plain_box() -> Box<B> {
    return Box<B> { v: B() }
}
"""

COND_GATE = """import lib::Vault

extend Vault requires __builtin_is_declared<cxx::std::string>() {
    pub fn cx_only(self) -> i32 { return 1 }
}

extend Vault {
    pub fn plain_ext(self) -> i32 { return 2 }
}
"""

COND_MAIN = """import lib::{
    A,
    B,
    Box,
    Vault,
    plain_box,
    small_box,
}
import gate
import plain
ffi "c++" import "string"

fn main() -> i32 {
    var vault = Vault()
    var ba = Box<A> { v: A() }
    var bb = Box<B> { v: B() }
    var fa = small_box()
    var fb = plain_box()
    return 0
}
"""

COND_PLAIN = """import lib::Vault
import gate

pub fn plain() -> i32 {
    var vault = Vault()
    return 0
}
"""


def completion_conditional(exe, base):
    """An `extend` block that exists only somewhere: a conditional one
    (`requires __builtin_is_declared<P>()`) in the files that declare P, a
    bounded one (`extend <T impl Small> Box<T>`) for the instances that meet
    its bounds. Its members are offered only there, as the compiler judged
    them in the file's last check, on both paths; a receiver the index has
    no verdict for (a local typed since) is the compiler's to list."""
    live_on = os.environ.get("KALS_LIVE_CHECK") == "1"
    root = os.path.join(base, "conditional")
    os.makedirs(os.path.join(root, "src"))
    for name, text in (("lib.k", COND_LIB), ("gate.k", COND_GATE), ("main.k", COND_MAIN), ("plain.k", COND_PLAIN)):
        open(os.path.join(root, "src", name), "w").write(text)
    open(os.path.join(root, "kairo_compile.json"), "w").write(
        '{ "version": 1, "entries": [ { "entry": "src/main.k", "args": ["-I", "src"] } ] }\n')
    M, P = "src/main.k", "src/plain.k"
    tail = "    return 0\n"
    for index in (True, False):
        label = "conditional completion" + ("" if index else " (index off)") + ": "
        c = Client(exe, root)
        c.start({"debounceMs": 50, "indexCompletion": index})
        c.open(M, COND_MAIN)
        c.open(P, COND_PLAIN)
        c.settle()
        check(label + "(the entry is analysed)", wait_for(lambda: any(n["method"] == "$/kals/analysed" for n in c.notes), 120, c))
        ver = [10]

        def ask(rel, src, line):
            ver[0] += 1
            text = src.replace(tail, line + "\n" + tail, 1)
            c.change(rel, ver[0], text)
            rows = text.split("\n")
            last = line.split("\n")[-1]
            ln = next(i for i, l in enumerate(rows) if l == last)
            start = len(c.notes)
            r = c.request("textDocument/completion", c.at(rel, ln, len(last)), timeout=120)
            c.pump(0.2)
            done = [n["params"] for n in c.notes[start:] if n["method"] == "$/kals/completed"]
            return {i["label"] for i in (r or {}).get("items", [])}, (done[-1] if done else {})

        via = (lambda d: d.get("how") == "index") if index else (lambda d: d.get("how") in ("live", "run"))
        n, d = ask(M, COND_MAIN, "    vault.")
        check(label + "a conditional block's member where its path is declared", via(d) and {"cx_only", "plain_ext", "name"} <= n, (d, n))
        n, d = ask(P, COND_PLAIN, "    vault.")
        check(label + "and not in a file of the same build that does not declare it", via(d) and "cx_only" not in n and {"plain_ext", "name"} <= n, (d, n))
        n, d = ask(M, COND_MAIN, "    ba.")
        check(label + "a bounded block's member for an instance that meets its bounds", via(d) and {"shrink", "every", "v"} <= n, (d, n))
        n, d = ask(M, COND_MAIN, "    bb.")
        check(label + "and not for one that does not", via(d) and "shrink" not in n and {"every", "v"} <= n, (d, n))
        n, d = ask(M, COND_MAIN, "    fa.")
        check(label + "a local typed by a call's result: its bounds hold", via(d) and "shrink" in n, (d, n))
        n, d = ask(M, COND_MAIN, "    fb.")
        check(label + "a local typed by a call's result: its bounds fail", via(d) and "shrink" not in n and "every" in n, (d, n))
        n, d = ask(M, COND_MAIN, "    plain_box().")
        check(label + "a call's result", via(d) and "shrink" not in n and "every" in n, (d, n))
        n, d = ask(M, COND_MAIN, "    var nb = Box<B> { v: B() }\n    nb.")
        check(label + "a local typed since the last check is the compiler's to list",
              d.get("how") == ("live" if live_on else "run") and "shrink" not in n and "every" in n, (d, n))
        check(label + "clean shutdown", c.stop() == 0)


MEMB_LIB = """pub class Vault {
    pub var name: i32 = 0
    priv var code: i32 = 0

    pub fn Vault(self) { }

    pub fn open(self) -> i32 {
        return self.code
    }

    pub static fn make() -> Vault {
        return Vault()
    }

    pub class Inner { }
}

pub struct Point {
    pub var px: i32
    priv var secret: i32
}

extend Point {
    pub fn norm(self) -> i32 = self.px
}

pub enum Color { Red, Green }

pub class Shape {
    pub fn Shape(self) { }
    pub static fn unit() -> i32 = 1
    pub virtual fn area(const self) -> i32 {
        return 0
    }
}

pub class Base {
    pub fn Base(self) { }
    pub fn step(self) -> i32 = 1
}

pub class Child derives Base {
    pub fn Child(self) { }
    pub fn hop(self) -> i32 = 2
}
"""

MEMB_HEADER = """#pragma once
/// Adds three numbers.
inline int add3(int a, int b, int c) { return a + b + c; }
class CxxBox {
public:
    CxxBox() { }
    ~CxxBox() { }
    int pub_field;
    int pub_m() { return 1; }
    static int stat_m() { return 0; }
    bool operator==(const CxxBox &) const { return true; }
private:
    int priv_field;
    int priv_m() { return 2; }
protected:
    int prot_field;
};
class CxxPlain {
public:
    int m() { return 1; }
    static int s() { return 0; }
};
class CxxVirt {
public:
    virtual int vm() { return 1; }
    virtual ~CxxVirt() { }
};
"""

MEMB_MAIN = """import lib::{
    Color,
    Point,
    Vault,
}
ffi "c++" import "box.h"
ffi "c++" import "vector"

fn main() -> i32 {
    var vault = Vault()
    var pt = Point { px: 1 }
    var col = Color::Red
    var text: string = "hi"
    var nums: [i32] = [1, 2]
    var cb = CxxBox()
    var cv = cxx::std::vector<i32>()
    return 0
}

class Derived derives CxxBox {
    fn peek(self) -> i32 {
        return 1
    }
}
"""


def completion_members(exe, base):
    """Member completion offers what the code at the cursor may name
    through the receiver: never a constructor (a type is constructed by its
    own name), after `.` on a value no nested type or enum variant, the
    fields and methods of a Kairo struct, and of an imported C++ class its
    public members only (C++ access is clang's, not AccessCheck's). Both
    paths: the index, and the compiler's walk."""
    root = os.path.join(base, "members")
    os.makedirs(os.path.join(root, "src"))
    os.makedirs(os.path.join(root, "inc"))
    open(os.path.join(root, "src", "lib.k"), "w").write(MEMB_LIB)
    open(os.path.join(root, "src", "main.k"), "w").write(MEMB_MAIN)
    open(os.path.join(root, "inc", "box.h"), "w").write(MEMB_HEADER)
    open(os.path.join(root, "kairo_compile.json"), "w").write(
        '{ "version": 1, "entries": [ { "entry": "src/main.k", "args": ["-I", "src", "--cxx-include", "inc"] } ] }\n')
    M = "src/main.k"
    tail = "    return 0\n"
    for index in (True, False):
        label = "member completion" + ("" if index else " (index off)") + ": "
        c = Client(exe, root)
        c.start({"debounceMs": 50, "indexCompletion": index})
        c.open(M, MEMB_MAIN)
        c.settle()
        check(label + "(the entry is analysed)", wait_for(lambda: any(n["method"] == "$/kals/analysed" for n in c.notes), 120, c))
        ver = [10]

        def ask(line):
            ver[0] += 1
            text = MEMB_MAIN.replace(tail, line + "\n" + tail, 1)
            c.change(M, ver[0], text)
            rows = text.split("\n")
            ln = next(i for i, l in enumerate(rows) if l == line)
            start = len(c.notes)
            r = c.request("textDocument/completion", c.at(M, ln, len(line)), timeout=120)
            c.pump(0.2)
            done = [n["params"] for n in c.notes[start:] if n["method"] == "$/kals/completed"]
            return {i["label"] for i in (r or {}).get("items", [])}, (done[-1] if done else {})

        kairo_how = (lambda d: d.get("how") == "index") if index else (lambda d: d.get("how") in ("live", "run"))
        n, d = ask("    vault.")
        check(label + "a class's members, its statics with them", kairo_how(d) and {"name", "open", "make"} <= n, (d, n))
        check(label + "never its constructor, nor a nested type after `.`", "Vault" not in n and "Inner" not in n and "code" not in n, n)
        n, d = ask("    pt.")
        check(label + "a struct's fields and the methods of its extensions", kairo_how(d) and {"px", "norm"} <= n, (d, n))
        check(label + "not its priv field from another file, nor the type", "secret" not in n and "Point" not in n, n)
        n, d = ask("    col.")
        check(label + "no enum variant after `.` on a value", "Red" not in n and "Green" not in n, (d, n))
        n, d = ask("    text.")
        check(label + "a builtin type's constructor is not a member", kairo_how(d) and "size" in n and "string" not in n, (d, n))
        n, d = ask("    nums.")
        check(label + "nor a builtin vector's", kairo_how(d) and "push" in n and "Vector" not in n, (d, n))
        n, d = ask("    cb.")
        check(label + "an imported C++ class's public members", {"pub_field", "pub_m", "stat_m"} <= n, (d, n))
        check(label + "not its private or protected ones, its constructor, destructor or operators",
              not (n & {"priv_field", "priv_m", "prot_field", "CxxBox", "~CxxBox"}) and not any("operator" in x or x.startswith("op ") for x in n), n)
        ver[0] += 1
        text = MEMB_MAIN.replace("        return 1\n", "        self.\n        return 1\n", 1)
        c.change(M, ver[0], text)
        ln = text.split("\n").index("        self.")
        r = c.request("textDocument/completion", c.at(M, ln, 13), timeout=120)
        n = {i["label"] for i in (r or {}).get("items", [])}
        check(label + "a Kairo class deriving a C++ class reaches its protected members, not its private ones",
              {"prot_field", "pub_m", "peek"} <= n and not (n & {"priv_field", "priv_m"}), sorted(n))
        n, d = ask("    cv.")
        check(label + "a C++ class template instance's methods", {"push_back", "size", "begin"} <= n, (d, n))
        check(label + "without its constructor or its member types",
              not any(x.startswith("vector") or x in ("allocator_type", "iterator", "size_type", "value_type") for x in n), sorted(n))
        ver[0] += 1
        text = MEMB_MAIN.replace(tail, "    ad\n" + tail, 1)
        c.change(M, ver[0], text)
        ln = text.split("\n").index("    ad")
        r = c.request("textDocument/completion", c.at(M, ln, 6), timeout=120)
        it = next((i for i in (r or {}).get("items", []) if i["label"] == "add3"), None)
        rs = c.request("completionItem/resolve", it) if it else None
        doc = (rs or {}).get("documentation", {})
        doc = doc.get("value", "") if isinstance(doc, dict) else (doc or "")
        check(label + "a C++ function's item resolves to its documentation", "Adds three" in doc, (it, rs))
        check(label + "clean shutdown", c.stop() == 0)


SCOPE_MAIN = MEMB_MAIN.replace("ffi \"c++\" import \"box.h\"", "import lib\nffi \"c++\" import \"box.h\"") + """
class Sub derives lib::Base {
    fn go(self) -> i32 {
        return 2
    }
}
"""


def completion_scopes(exe, base):
    """Completion after a TYPE or a NAMESPACE: after `::` a type offers its
    statics, nested types and variants, not its instance methods, instance
    fields or constructors; a module or a
    C++ namespace every name it declares in every reopening, `cxx::` its
    `std`; after `.` neither offers anything (R027E), answered at once. A
    list past the cap (Tuning.k, MEMBER_ITEMS_CAP) is cut to the names the
    typed prefix starts, then the rest by label, and is `isIncomplete`."""
    root = os.path.join(base, "scopes")
    os.makedirs(os.path.join(root, "src"))
    os.makedirs(os.path.join(root, "inc"))
    open(os.path.join(root, "src", "lib.k"), "w").write(MEMB_LIB)
    open(os.path.join(root, "src", "main.k"), "w").write(SCOPE_MAIN)
    open(os.path.join(root, "inc", "box.h"), "w").write(MEMB_HEADER)
    open(os.path.join(root, "kairo_compile.json"), "w").write(
        '{ "version": 1, "entries": [ { "entry": "src/main.k", "args": ["-I", "src", "--cxx-include", "inc"] } ] }\n')
    M = "src/main.k"
    tail = "    return 0\n"
    for index in (True, False):
        label = "scope completion" + ("" if index else " (index off)") + ": "
        c = Client(exe, root)
        c.start({"debounceMs": 50, "indexCompletion": index})
        c.open(M, SCOPE_MAIN)
        c.settle()
        check(label + "(the entry is analysed)", wait_for(lambda: any(n["method"] == "$/kals/analysed" for n in c.notes), 120, c))
        ver = [10]

        def ask(line):
            ver[0] += 1
            text = SCOPE_MAIN.replace(tail, line + "\n" + tail, 1)
            c.change(M, ver[0], text)
            rows = text.split("\n")
            ln = next(i for i, l in enumerate(rows) if l == line)
            start = len(c.notes)
            r = c.request("textDocument/completion", c.at(M, ln, len(line)), timeout=120)
            c.pump(0.2)
            done = [n["params"] for n in c.notes[start:] if n["method"] == "$/kals/completed"]
            return (r or {}), (done[-1] if done else {})

        labels = lambda r: {i["label"] for i in r.get("items", [])}
        kairo_how = (lambda d: d.get("how") == "index") if index else (lambda d: d.get("how") in ("live", "run"))
        r, d = ask("    Vault::")
        n = labels(r)
        check(label + "a type's statics and nested types after `::`", kairo_how(d) and {"make", "Inner"} <= n, (d, n))
        check(label + "not an instance method or field, nor its constructor", not (n & {"open", "name", "Vault", "code"}), n)
        r, d = ask("    var t = Vault.")
        check(label + "nothing after `.` on a type, answered at once", kairo_how(d) and not labels(r), (d, labels(r)))
        r, d = ask("    Color::")
        check(label + "an enum's variants", kairo_how(d) and {"Red", "Green"} <= labels(r), (d, labels(r)))
        r, d = ask("    lib::")
        check(label + "a module's declarations", kairo_how(d) and {"Vault", "Point", "Color"} <= labels(r), (d, labels(r)))
        r, d = ask("    var m = lib.")
        check(label + "nothing after `.` on a module", kairo_how(d) and not labels(r), (d, labels(r)))
        r, d = ask("    var g = cxx::")
        check(label + "`cxx::` offers C++'s `std`", labels(r) == {"std"}, (d, labels(r)))
        r, d = ask("    var h = cxx::std::vec")
        items = sorted(r.get("items", []), key=lambda i: i.get("sortText", ""))
        check(label + "a C++ namespace's names past the cap: cut, and marked incomplete",
              r.get("isIncomplete") is True and len(items) == 200, (d, r.get("isIncomplete"), len(items)))
        check(label + "the names the typed prefix starts come first", items and items[0]["label"] == "vector", [i["label"] for i in items[:5]])
        check(label + "then the rest by label", [i["label"] for i in items[1:]] == sorted(i["label"] for i in items[1:]), [i["label"] for i in items[1:8]])
        r2, d2 = ask("    var h = cxx::std::al")
        check(label + "a C++ namespace's names, from every header that reopens it",
              {"vector", "allocator"} <= labels(r) | labels(r2), sorted(labels(r2))[:20])
        check(label + "no deduction guide among them", not any(x.startswith("<") for x in labels(r)), [x for x in labels(r) if x.startswith("<")][:3])
        r, d = ask("    var b = cxx::std.")
        check(label + "nothing after `.` on a C++ namespace", not labels(r), (d, labels(r)))
        r, d = ask("    var e = cxx::std::vector::")
        n = labels(r)
        check(label + "a C++ class template's member types after `::`", {"size_type", "iterator", "value_type"} <= n, (d, sorted(n)))
        check(label + "not its instance methods nor its constructor",
              not (n & {"push_back", "size", "begin"}) and not any(x.startswith("vector") for x in n), sorted(n))
        r, d = ask("    var s = CxxBox::")
        n = labels(r)
        check(label + "a C++ class a Kairo class derives: its statics and methods after `::`", {"stat_m", "pub_m"} <= n, (d, n))
        check(label + "not its fields, constructor or private members", not (n & {"pub_field", "CxxBox", "priv_m"}), (d, n))
        r, d = ask("    var p = CxxPlain::")
        n = labels(r)
        check(label + "a plain C++ class: its static member function after `::`, not its methods", "s" in n and "m" not in n, (d, n))
        r, d = ask("    var q = CxxVirt::")
        check(label + "a C++ class with a virtual function: its methods after `::`", "vm" in labels(r), (d, labels(r)))
        r, d = ask("    lib::Shape::")
        items = sorted(r.get("items", []), key=lambda i: i.get("sortText", ""))
        order = [i["label"] for i in items]
        check(label + "a class with a virtual method: its methods after `::`, after its statics",
              "area" in order and "unit" in order and order.index("unit") < order.index("area"), (d, order))
        r, d = ask("    lib::Child::")
        check(label + "a class that has a base: its methods after `::`", "hop" in labels(r), (d, labels(r)))
        ver[0] += 1
        text = SCOPE_MAIN.replace("        return 2\n", "        lib::Base::\n        return 2\n", 1)
        c.change(M, ver[0], text)
        ln = text.split("\n").index("        lib::Base::")
        r = c.request("textDocument/completion", c.at(M, ln, 19), timeout=120) or {}
        check(label + "a base class from inside a method of a class deriving it: its methods after `::`", "step" in labels(r), sorted(labels(r)))
        r, d = ask("    var s = CxxBox.")
        check(label + "nothing after `.` on a C++ class", not labels(r), (d, labels(r)))
        r, d = ask("    vault.")
        check(label + "a short list is the whole set", r.get("isIncomplete") is False and {"name", "open"} <= labels(r), (d, labels(r)))
        check(label + "clean shutdown", c.stop() == 0)


def launch_failures(exe, base):
    """A worker that cannot be started leaves its work due: it is
    tried again, with a backoff, instead of the first refusal dropping that
    work until the next edit. KALS_DEBUG_LAUNCH_FAIL refuses the first n
    launches of a kind. Process mode (KALS_LIVE_CHECK=0): a live worker is
    not a launch."""
    # The first index of an entry: the request waits for the retried run
    # and gets the real answer, not "no index for this file".
    root = os.path.join(base, "lfidx")
    project(root)
    c = Client(exe, root, env={"KALS_DEBUG_LAUNCH_FAIL": "index=1", "KALS_LIVE_CHECK": "0"})
    c.start()
    src = c.open("src/main.k")
    h = c.request("textDocument/hover", c.at("src/main.k", *pos(src, "describe(n)")), timeout=60)
    check("launch failures: an index run that could not start is retried, and the request gets its answer",
          h and "fn describe" in h["contents"]["value"], h)
    check("launch failures: the refusal is logged", any(n["method"] == "window/logMessage" and "cannot start" in n["params"]["message"] for n in c.notes))
    check("launch failures: index, clean shutdown", c.stop() == 0)

    # A syntax pass on the fallback path (no persistent worker): the pass
    # for this edit still comes, well before the Sema run's 5 s debounce.
    root = os.path.join(base, "lfsyn")
    os.makedirs(root)
    good = "pub fn ok() -> i32 { return 0 }\n"
    bad = "pub fn ok() -> i32 { return 0 }\npub fn g0() -> i32 { return 0 }\npub fn bad( {\n"
    open(os.path.join(root, "p.k"), "w").write(good)
    c = Client(exe, root, env={"KALS_DEBUG_LAUNCH_FAIL": "syntax-server=1,syntax=1", "KALS_LIVE_CHECK": "0"})
    c.start({"syntaxDebounceMs": 50, "debounceMs": 5000})
    c.open("p.k", good)
    c.change("p.k", 2, bad)
    t = time.time()
    lines = lambda: sorted({x["range"]["start"]["line"] for x in (c.diagnostics("p.k") or []) if x["code"].startswith("S") and not x["code"].startswith("SC")})
    got = wait_for(lambda: lines() == [2], 3, c)
    check("launch failures: a syntax pass that could not start is retried (fallback path)", got and (time.time() - t) < 4, (lines(), time.time() - t))
    check("launch failures: syntax, clean shutdown", c.stop() == 0)

    # A header job of the clangd bridge: the header is still written.
    root = os.path.realpath(os.path.join(base, "lfhdr"))
    os.makedirs(root)
    open(os.path.join(root, "a.k"), "w").write(BR_A)
    open(os.path.join(root, "b.cc"), "w").write(BR_B)
    json.dump([{"directory": root, "file": "b.cc", "command": "clang++ -std=c++20 -c b.cc"}],
              open(os.path.join(root, "compile_commands.json"), "w"))
    hdr = os.path.join(root, ".kairo", "clangd", "a.hh")
    c = Client(exe, root, env={"KALS_DEBUG_LAUNCH_FAIL": "header=1", "KALS_LIVE_CHECK": "0"})
    c.start()
    check("launch failures: a header job that could not start is retried", wait_for(lambda: os.path.exists(hdr), 60, c), os.listdir(root))
    check("launch failures: header, clean shutdown", c.stop() == 0)


def entry_identity(exe, base):
    """Entries are named by id, not by their place in the list.
    A run in flight when the project file is reloaded belongs to no entry of
    the new list: it lands nowhere, even where the new list puts another
    entry at its old index. A retired ad-hoc entry's run in flight is
    disowned. Each run is held back 2.5 s (KALS_DEBUG_INDEX_DELAY_MS)."""
    root = os.path.join(base, "ids")
    project(root)
    other = "/// Beside.\npub fn other() -> i32 {\n    return 3\n}\n\nfn main() -> i32 {\n    return other()\n}\n"
    open(os.path.join(root, "src", "other.k"), "w").write(other)
    pf = os.path.join(root, "kairo_compile.json")
    c = Client(exe, root, env={"KALS_DEBUG_INDEX_DELAY_MS": "2500"})
    c.start({"debounceMs": 50})
    src = c.open("src/main.k")
    c.settle()
    analysed = lambda start: [n["params"] for n in c.notes[start:] if n["method"] == "$/kals/analysed"]
    c.change("src/main.k", 2, src + "\n// during the reload\n")
    c.pump(1.0)   # the run of this text is in its delay
    # The new list puts another entry first, at the old one's index.
    open(pf, "w").write('{ "version": 1, "entries": [ { "entry": "src/other.k", "args": ["-I", "src"] },'
                        ' { "entry": "src/main.k", "args": ["-I", "src"] } ] }\n')
    mark = len(c.notes)
    c.notify("textDocument/didSave", {"textDocument": {"uri": "file://" + pf}})
    c.pump(5)     # past the old run's end
    stray = [a for a in analysed(mark) if a["entry"].endswith("other.k")]
    check("entry ids: a run in flight at a project reload lands in no entry of the new list", not stray, stray)
    h = c.request("textDocument/hover", c.at("src/main.k", *pos(src, "describe(n)")), timeout=60)
    check("entry ids: and the reloaded entry answers for its file", h and "fn describe" in h["contents"]["value"], h)
    check("entry ids: reload, clean shutdown", c.stop() == 0)

    # An ad-hoc file the project entry later imports. Its own run is in
    # flight when the project entry's run, whose graph now holds it, lands:
    # that run is disowned, and the file is answered from the project entry
    # at its BUFFER's positions (the run read it from the disk: it runs again
    # with the buffer overlaid).
    root = os.path.join(base, "retire")
    project(root)
    extra_disk = "/// Extra.\npub fn extra() -> i32 {\n    return 1\n}\n"
    extra_buf = "// two lines\n// the disk does not have\n" + extra_disk
    open(os.path.join(root, "src", "extra.k"), "w").write(extra_disk)
    c = Client(exe, root, env={"KALS_DEBUG_INDEX_DELAY_MS": "2500"})
    c.start({"debounceMs": 50})
    src = c.open("src/main.k")
    c.settle()
    c.open("src/extra.k", extra_buf)
    end = time.time() + 60
    while time.time() < end and not any(a["entry"].endswith("extra.k") for a in analysed(0)):
        c.pump(0.2)
    check("entry ids: (the file is first checked on its own)", any(a["entry"].endswith("extra.k") for a in analysed(0)))
    c.settle()
    mark = len(c.notes)
    c.change("src/main.k", 2, "import extra::extra\n" + src)
    c.pump(1.0)   # the project entry's run is in its delay
    c.change("src/extra.k", 2, extra_buf + "\n")
    c.pump(8)     # both runs land, the project entry's first
    tomb = [a for a in analysed(mark) if a["entry"] == ""]
    check("entry ids: a retired ad-hoc entry's run lands nowhere", not tomb, analysed(mark))
    c.settle()
    text = extra_buf + "\n"
    h = c.request("textDocument/hover", c.at("src/extra.k", *pos(text, "extra()")), timeout=60)
    check("entry ids: the adopted file is answered at its buffer's positions", h and "fn extra" in h["contents"]["value"], h)
    check("entry ids: retire, clean shutdown", c.stop() == 0)


def reload_republish(exe, base):
    """A project reload clears every published diagnostic; the open
    buffers' entries are analysed again at once, so their errors come back
    with no request or edit. Without the republish they would stay cleared
    until a request or edit arrived."""
    root = os.path.join(base, "reload")
    os.makedirs(os.path.join(root, "src"))
    text = "fn main() -> i32 {\n    return nope\n}\n"
    open(os.path.join(root, "src", "main.k"), "w").write(text)
    cfg = '{ "version": 1, "entries": [ { "entry": "src/main.k", "args": ["-I", "src"] } ] }\n'
    open(os.path.join(root, "kairo_compile.json"), "w").write(cfg)
    c = Client(exe, root)
    c.start({"debounceMs": 50})
    M = "src/main.k"
    c.open(M, text)
    c.settle()
    errs = lambda: [x for x in (c.diagnostics(M) or []) if x.get("severity") == 1]
    check("reload: (the open file's error is published)", wait_for(lambda: bool(errs()), 60, c), c.diagnostics(M))
    open(os.path.join(root, "kairo_compile.json"), "w").write(cfg.replace('"src"]', '"src", "-I", "."]'))
    start = len(c.notes)
    c.notify("workspace/didChangeWatchedFiles", {"changes": [{"uri": c.uri("kairo_compile.json"), "type": 2}]})
    u = c.uri(M)
    pubs = lambda: [n["params"]["diagnostics"] for n in c.notes[start:] if n["method"] == "textDocument/publishDiagnostics" and n["params"]["uri"] == u]
    back = wait_for(lambda: len(pubs()) >= 2 and any(x.get("severity") == 1 for x in pubs()[-1]), 60, c)
    check("reload: the open file's errors are published again with no request or edit", back, pubs())
    check("reload: clean shutdown", c.stop() == 0)


def stale_syntax(exe, base):
    """The process-per-pass syntax path (no persistent worker: forced with
    KALS_DEBUG_LAUNCH_FAIL) drops an answer for a text the buffer no longer
    holds, as the persistent path does: its positions are the
    old text's. Each pass is held back 1.5 s (KALS_DEBUG_SYNTAX_DELAY_MS);
    the Sema run's debounce (5 s) keeps it out of the way."""
    root = os.path.join(base, "stsyn")
    os.makedirs(root)
    good = "pub fn ok() -> i32 { return 0 }\n"
    broken_at = lambda k: "".join(("pub fn bad%d( {\n" % i) if i == k else ("pub fn g%d() -> i32 { return %d }\n" % (i, i)) for i in range(10))
    open(os.path.join(root, "p.k"), "w").write(good)
    c = Client(exe, root, env={"KALS_DEBUG_LAUNCH_FAIL": "syntax-server=1", "KALS_DEBUG_SYNTAX_DELAY_MS": "1500"})
    c.start({"syntaxDebounceMs": 50, "debounceMs": 5000})
    c.open("p.k", good)
    c.pump(2.5)   # the open's pass lands
    u = c.uri("p.k")
    c.change("p.k", 2, broken_at(3))
    c.pump(0.4)   # its pass is in its delay
    mark = len(c.notes)
    c.change("p.k", 3, broken_at(7))
    lines = lambda d: sorted({x["range"]["start"]["line"] for x in d if x["code"].startswith("S") and not x["code"].startswith("SC")})
    got = wait_for(lambda: (lines(c.diagnostics("p.k") or []) or [None])[0] == 7, 4.4, c)
    pubs = [lines(n["params"]["diagnostics"]) for n in c.notes[mark:] if n["method"] == "textDocument/publishDiagnostics" and n["params"]["uri"] == u]
    check("stale syntax: the fallback path drops the pass of a text the buffer no longer holds", not any(p and p[0] == 3 for p in pubs), pubs)
    check("stale syntax: and publishes the current text's", got, pubs)
    check("stale syntax: clean shutdown", c.stop() == 0)


def lifecycle(exe, base):
    """The protocol's lifecycle (LSP 3.17 "Lifecycle Messages"):
    a request before `initialize` is answered ServerNotInitialized (-32002)
    and a notification dropped; a second `initialize` is InvalidRequest
    (-32600); `shutdown` ends the work in flight (the worker is killed, its
    progress ended); a request after it is InvalidRequest; `exit` after it
    exits 0. Each run is held back 2.5 s (KALS_DEBUG_INDEX_DELAY_MS)."""
    root = os.path.join(base, "life")
    project(root)
    c = Client(exe, root, env={"KALS_DEBUG_INDEX_DELAY_MS": "2500", "KALS_LIVE_CHECK": "0"})
    r = c.request("textDocument/hover", c.at("src/main.k", 0, 0), raw=True, timeout=10)
    check("lifecycle: a request before initialize is ServerNotInitialized", isinstance(r, dict) and r.get("__error__", {}).get("code") == -32002, r)
    c.open("src/main.k", MAIN + "// dropped\n")
    caps = {"window": {"workDoneProgress": True}}
    init = {"processId": os.getpid(), "rootUri": "file://" + root, "capabilities": caps, "initializationOptions": {"debounceMs": 50}}
    r = c.request("initialize", init, raw=True)
    check("lifecycle: initialize is answered", isinstance(r, dict) and "capabilities" in r, str(r)[:200])
    r = c.request("initialize", init, raw=True, timeout=10)
    check("lifecycle: a second initialize is InvalidRequest", isinstance(r, dict) and r.get("__error__", {}).get("code") == -32600, r)
    c.notify("initialized", {})
    t = c.request("$/kals/text", {"textDocument": {"uri": c.uri("src/main.k")}}, raw=True, timeout=10)
    check("lifecycle: a notification before initialize was dropped (no buffer)", t is None, t)
    c.open("src/main.k")
    end = time.time() + 30
    begun = lambda: [n["params"]["token"] for n in c.notes if n["method"] == "$/progress" and n["params"]["value"]["kind"] == "begin"]
    while time.time() < end and not begun():
        c.pump(0.1)
    workers = lambda: subprocess.run(["pgrep", "-P", str(c.p.pid), "-f", " --worker "], capture_output=True, text=True).stdout.split()
    busy = [w for w in workers()]
    r = c.request("shutdown", None, raw=True, timeout=10)
    check("lifecycle: shutdown during a run is answered", r is None, r)
    c.pump(0.5)
    ended = {n["params"]["token"] for n in c.notes if n["method"] == "$/progress" and n["params"]["value"]["kind"] == "end"}
    check("lifecycle: (a run with progress was in flight)", bool(begun()) and bool(busy), (begun(), busy))
    check("lifecycle: shutdown ends every progress it began", set(begun()) <= ended, (begun(), ended))
    left = [w for w in workers() if w in busy]
    check("lifecycle: shutdown stops the workers", not left, left)
    r = c.request("textDocument/hover", c.at("src/main.k", 0, 0), raw=True, timeout=10)
    check("lifecycle: a request after shutdown is InvalidRequest", isinstance(r, dict) and r.get("__error__", {}).get("code") == -32600, r)
    c.notify("exit", None)
    try:
        rc = c.p.wait(timeout=10)
    except subprocess.TimeoutExpired:
        c.p.kill()
        rc = -9
    check("lifecycle: exit after shutdown exits 0", rc == 0, rc)


def library_files(exe, base):
    """The library's own sources, opened from a copy of the checkout's Lib/
    (as an editor opens Lib/ of a source tree, beside the copy the toolchain
    stages): each file is checked against the copy it is in, not the staged
    one (no duplicate module root), and as library code (a builtin file
    gets none of the user-code errors), and the features answer in it."""
    root = os.path.join(base, "libcopy")
    # rt/ too: builtin's ffi imports name its headers beside the builtin
    # root. Links are kept as links (a submodule there can be one).
    for lib in ("builtin", "std", "os", "rt"):
        if lib == "os" and not os.path.isdir(os.path.join(ROOT, "Lib", lib)):
            continue
        shutil.copytree(os.path.join(ROOT, "Lib", lib), os.path.join(root, "Lib", lib), symlinks=True)
    c = Client(exe, root)
    c.start()
    for rel, needle in (("Lib/builtin/string.k", "validate_(b, n)"),
                        ("Lib/std/io.k", "write_line_(1, s)")):
        text = c.open(rel)
        c.settle()
        errs = [x for x in c.diagnostics(rel) or [] if x["severity"] == 1]
        check("library files: %s has no errors" % rel, not errs, errs)
        name = needle[:needle.index("(")]
        d = c.request("textDocument/definition", c.at(rel, *pos(text, needle)))
        check("library files: definition in %s stays in the opened copy" % rel,
              d and d["uri"] == c.uri(rel) and d["range"]["start"]["line"] == pos(text, "fn " + name)[0], d)
        h = c.request("textDocument/hover", c.at(rel, *pos(text, needle)))
        check("library files: hover in %s" % rel, h and ("fn " + name) in h["contents"]["value"], h)
    check("library files: clean shutdown", c.stop() == 0)


SUBSCRIPT_SRC = """pub class Grid {
    var d: [i32; 8]
    pub fn Grid(self) { }
    pub fn op [] (const self, i: usize) -> i32 { return self.d[i] }
    pub fn op []= (self, i: usize, v: i32) { self.d[i] = v }
}

fn main() -> i32 {
    var g = Grid()
    var arr: [i32; 4]
    var n: i32 = 1
    var x = g[n as usize]
    var y = g[g[1] as usize]
    var z = g[
        2
    ]
    g[3] = x + y + z
    var w = arr[1]
    var v = arr[1..3]
    return w
}
"""


def subscripts(exe, base):
    """An overloaded subscript (P1038): the brackets are operator tokens
    and the whole `[...]` reaches the operator's declaration, except where
    the index has a symbol of its own; a builtin subscript is unmarked."""
    root = os.path.join(base, "subscripts")
    os.makedirs(os.path.join(root, "src"))
    open(os.path.join(root, "src", "main.k"), "w").write(SUBSCRIPT_SRC)
    open(os.path.join(root, "kairo_compile.json"), "w").write(
        '{ "version": 1, "entries": [ { "entry": "src/main.k", "args": ["-I", "src"] } ] }\n')
    c = Client(exe, root)
    c.start()
    M = "src/main.k"
    src = c.open(M)
    c.settle()
    lines = src.split("\n")
    errs = [x for x in c.diagnostics(M) or [] if x["severity"] == 1]
    check("subscripts: the source has no errors", not errs, errs)
    by = {(l, col): (w, ty, m) for l, col, w, ty, m in tokens(c, M, src)}
    tok = lambda l, ch: by.get((l, ch), ("", "", set()))
    ln = lambda needle: pos(src, needle)[0]

    def brackets(needle, lb_off):
        l, ch = pos(src, needle)
        return l, ch + lb_off
    l, ch = brackets("g[n as usize]", 1)
    close = ch + len("n as usize") + 1
    check("subscripts: `[` of a read is an overloaded operator", tok(l, ch)[1] == "operator" and "overloaded" in tok(l, ch)[2], tok(l, ch))
    check("subscripts: `]` of a read is an overloaded operator", tok(l, close)[1] == "operator" and "overloaded" in tok(l, close)[2], tok(l, close))
    check("subscripts: the index keeps its own tokens", tok(l, ch + 1)[0] == "n", tok(l, ch + 1))
    d_read = pos(src, "fn op [] ")[0]
    d_set = pos(src, "fn op []= ")[0]

    def goto(l, ch):
        r = c.request("textDocument/definition", c.at(M, l, ch))
        if isinstance(r, list):
            r = r[0] if r else None
        return r["range"]["start"]["line"] if r else None
    check("subscripts: definition on `[` reaches op []", goto(l, ch) == d_read, goto(l, ch))
    check("subscripts: definition on `]` reaches op []", goto(l, close) == d_read, goto(l, close))
    check("subscripts: definition on the index's own symbol is not the operator",
          goto(l, ch + 1) is not None and goto(l, ch + 1) != d_read, goto(l, ch + 1))
    h = c.request("textDocument/hover", c.at(M, l, ch + 4))
    check("subscripts: hover on `as` inside the brackets reaches op []",
          h is not None and "op []" in h["contents"]["value"], h)
    h = c.request("textDocument/hover", c.at(M, l, ch + 1))
    check("subscripts: hover on the index's variable is the variable's",
          h is not None and "op []" not in h["contents"]["value"], h)
    # nested
    l2, ch2 = brackets("g[g[1] as usize]", 1)
    inner = ch2 + 2
    check("subscripts: nested, the outer and inner `[` are both operators",
          tok(l2, ch2)[1] == "operator" and tok(l2, inner)[1] == "operator", (tok(l2, ch2), tok(l2, inner)))
    check("subscripts: nested, the outer `]` is an operator", tok(l2, ch2 + len("g[1] as usize") + 1)[1] == "operator", tok(l2, ch2 + 14))
    check("subscripts: nested, the space after the inner `]` reaches the outer op []",
          goto(l2, ch2 + 5) == d_read, goto(l2, ch2 + 5))
    # multi-line
    lm = ln("var z = g[")
    chm = lines[lm].index("[")
    check("subscripts: a multi-line `[` is an operator", tok(lm, chm)[1] == "operator", tok(lm, chm))
    check("subscripts: the closing `]` on its own line is an operator", tok(lm + 2, 4)[1] == "operator", tok(lm + 2, 4))
    check("subscripts: definition from the middle line's blank reaches op []", goto(lm + 1, 2) == d_read, goto(lm + 1, 2))
    check("subscripts: definition on the closing `]` line reaches op []", goto(lm + 2, 4) == d_read, goto(lm + 2, 4))
    # setter form
    ls = ln("g[3] = ")
    chs = lines[ls].index("[")
    check("subscripts: the setter form reaches op []=", goto(ls, chs) == d_set, goto(ls, chs))
    check("subscripts: the setter form's brackets mutate", "mutates" in tok(ls, chs)[2], tok(ls, chs))
    # builtin
    lb = ln("arr[1]")
    chb = lines[lb].index("[")
    check("subscripts: a builtin subscript is unmarked", tok(lb, chb)[1] != "operator" or "overloaded" not in tok(lb, chb)[2], tok(lb, chb))
    check("subscripts: a builtin subscript does not reach an operator", goto(lb, chb) not in (d_read, d_set), goto(lb, chb))
    refs = c.request("textDocument/references", {**c.at(M, l, ch), "context": {"includeDeclaration": False}}) or []
    check("subscripts: references of op [] list each use once", len({(r["range"]["start"]["line"], r["range"]["start"]["character"]) for r in refs}) == len(refs) and len(refs) == 4, refs)
    lv = ln("arr[1..3]")
    chv = lines[lv].index("[")
    # An array's range subscript is the library's own `op []`: marked as one.
    check("subscripts: a range subscript's `]` is an operator", tok(lv, chv + 5)[1] == "operator", tok(lv, chv + 5))
    h = c.request("textDocument/hover", c.at(M, lv, chv + 2))
    check("subscripts: hover on the range's `..` reaches the library op []", h is not None and "op []" in h["contents"]["value"], h)
    check("subscripts: clean shutdown", c.stop() == 0)
DOCS_HH = r'''#pragma once
/// \brief Adds three numbers.
///
/// Wraps on overflow, as \c int does.
/// \param a the first
/// \param[in] b the second
/// \param c the third
/// \return the sum of \p a, \p b and \p c
/// \code
/// int s = add3(1, 2, 3);
/// \endcode
inline int add3(int a, int b, int c) { return a + b + c; }

/**
 * Multiplies.
 * @param x left
 * @param y right
 */
inline int mul3(int x, int y) { return x * y; }

/*!
 @abstract Negates a value.
 @result The value with its sign flipped.
 */
inline int neg3(int v) { return -v; }

struct DocHP {
    int f; ///< a field
};
'''

DOCS_K = '''ffi "c++" import "docs.hh"

/// Splits `s` at each occurrence of `sep`.
///
/// Adjacent separators produce empty pieces.
///
/// ### Parameters
/// - `s`: the text to split
/// - `sep`: the separator
///
/// ### Returns
/// The pieces, in order.
fn split2(const s: string, const sep: string) -> i32 {
    return 0
}

enum DocMode {
    Read,   ///< open for reading
    Write,  ///< open for writing
}

/**
 * A growable buffer of bytes.
 */
class DocBuf {
    var n: i32 = 0
}

fn main() -> i32 {
    var p = DocHP{}
    var m = DocMode::Write
    var b = DocBuf()
    var r = split2("a,b", ",")
    return add3(1, 2, 3) + mul3(3, 4) + neg3(1) + p.f + r
}
'''


def doc_render(exe, root):
    """Documentation comments render as Markdown: Kairo's as written,
    Doxygen and HeaderDoc (a C++ header's) converted; `///<` and `/** */`
    are read; signature help takes a parameter's item; a client without
    Markdown gets plain text."""
    X = "src/docs.k"
    open(os.path.join(root, "src", "docs.hh"), "w").write(DOCS_HH)
    open(os.path.join(root, X), "w").write(DOCS_K)
    c = Client(exe, root)
    c.start()
    c.open(X, DOCS_K)
    c.settle()
    hv = lambda needle, off: (c.request("textDocument/hover", c.at(X, *pos(DOCS_K, needle, off))) or {}).get("contents", {})
    h = hv("add3(1", 1)
    v = h.get("value", "")
    check("doc render: Doxygen from a C++ header is Markdown", h.get("kind") == "markdown"
          and "Adds three numbers.\n\nWraps on overflow, as `int` does." in v
          and "### Parameters\n- `a`: the first\n- `b` (in): the second\n- `c`: the third" in v
          and "### Returns\nthe sum of `a`, `b` and `c`" in v and "```cpp\nint s = add3(1, 2, 3);\n```" in v
          and "\\brief" not in v and "\\param" not in v, v)
    v = hv("mul3(3", 1).get("value", "")
    check("doc render: a /** */ block with @param", "Multiplies.\n\n### Parameters\n- `x`: left\n- `y`: right" in v, v)
    v = hv("neg3(1", 1).get("value", "")
    check("doc render: HeaderDoc @abstract / @result", "Negates a value.\n\n### Returns\nThe value with its sign flipped." in v, v)
    v = hv("p.f", 2).get("value", "")
    check("doc render: a C++ field's trailing ///<", v.endswith("\n\n---\n\na field"), v)
    v = hv("DocMode::Write", 9).get("value", "")
    check("doc render: a Kairo enumerator's trailing ///<", v.endswith("---\n\nopen for writing"), v)
    v = hv("class DocBuf", 6).get("value", "")
    check("doc render: a Kairo /** */ block", "---\n\nA growable buffer of bytes." in v, v)
    v = hv("fn split2", 3).get("value", "")
    check("doc render: Kairo Markdown is shown as written", v.endswith(
        "---\n\nSplits `s` at each occurrence of `sep`.\n\nAdjacent separators produce empty pieces.\n\n"
        "### Parameters\n- `s`: the text to split\n- `sep`: the separator\n\n### Returns\nThe pieces, in order."), v)
    l, ch = pos(DOCS_K, 'split2("a,b", ",")', 7)
    sh = c.request("textDocument/signatureHelp", c.at(X, l, ch)) or {}
    sig = (sh.get("signatures") or [{}])[0]
    ps = sig.get("parameters") or []
    check("doc render: signature help has the function's documentation",
          "Splits `s`" in sig.get("documentation", {}).get("value", ""), sh)
    check("doc render: signature help takes each parameter's item",
          len(ps) == 2 and ps[0].get("documentation", {}).get("value") == "the text to split"
          and ps[1].get("documentation", {}).get("value") == "the separator", ps)
    sh = c.request("textDocument/signatureHelp", c.at(X, *pos(DOCS_K, "add3(1, 2", 8))) or {}
    ps = ((sh.get("signatures") or [{}])[0]).get("parameters") or []
    check("doc render: a C++ function's \\param in signature help",
          len(ps) == 3 and ps[1].get("documentation", {}).get("value") == "(in) the second", sh)
    # Completion documentation, on resolve.
    t = DOCS_K.replace("    return add3", "    spl\n    return add3")
    c.change(X, 2, t)
    c.settle()
    rows = t.split("\n")
    ln = rows.index("    spl")
    it = (c.request("textDocument/completion", c.at(X, ln, 7)) or {}).get("items", [])
    s2 = next((i for i in it if i["label"] == "split2"), None)
    rs = c.request("completionItem/resolve", s2) if s2 else {}
    dv = (rs or {}).get("documentation", {})
    check("doc render: completion documentation of a Kairo function", dv.get("kind") == "markdown"
          and dv.get("value", "").startswith("Splits `s` at each occurrence of `sep`."), (s2, rs))
    c.stop()

    # A client whose format lists leave Markdown out gets plain text.
    c = Client(exe, root)
    c.start(capabilities={"textDocument": {"hover": {"contentFormat": ["plaintext"]},
                                           "completion": {"completionItem": {"documentationFormat": ["plaintext"]}},
                                           "signatureHelp": {"signatureInformation": {"documentationFormat": ["plaintext"]}}}})
    c.open(X, DOCS_K)
    c.settle()
    h = (c.request("textDocument/hover", c.at(X, *pos(DOCS_K, "add3(1", 1))) or {}).get("contents", {})
    v = h.get("value", "")
    check("doc render: plain text for a client without Markdown", h.get("kind") == "plaintext"
          and "```" not in v and "**" not in v and "Parameters:\n- a: the first" in v, h)
    sh = c.request("textDocument/signatureHelp", c.at(X, l, ch)) or {}
    sig = (sh.get("signatures") or [{}])[0]
    check("doc render: signature help in plain text too", sig.get("documentation", {}).get("kind") == "plaintext"
          and "Parameters:" in sig.get("documentation", {}).get("value", ""), sh)
    t = DOCS_K.replace("    return add3", "    spl\n    return add3")
    c.change(X, 2, t)
    c.settle()
    rows = t.split("\n")
    it = (c.request("textDocument/completion", c.at(X, rows.index("    spl"), 7)) or {}).get("items", [])
    s2 = next((i for i in it if i["label"] == "split2"), None)
    dv = ((c.request("completionItem/resolve", s2) if s2 else {}) or {}).get("documentation", {})
    check("doc render: completion documentation in plain text too", dv.get("kind") == "plaintext"
          and "Parameters:\n- s: the text to split" in dv.get("value", ""), dv)
    c.stop()


AUTHOR_K = '''/// Sums.
fn sum3(a: i32, b: i32) -> i32 {
    return a + b
}

fn <T> pick(x: T, y: T) panic -> T {
    return x
}

@inline
pub fn bare(n: i32) {
}

/// Has one.
fn has_doc(q: i32) {
}

class <K> Store {
    pub fn put(self, k: K) {
    }
}

fn main() -> i32 {
    // fn not_this(z: i32)
    var s = "/// #"
    return 0
}
'''


def doc_authoring(exe, root):
    """Completion inside a `///` comment, the stub on `///`, and the
    "Generate documentation" code action, as plain text and as a snippet."""
    X = "src/author.k"
    open(os.path.join(root, X), "w").write(AUTHOR_K)
    c = Client(exe, root)
    c.start(capabilities={"textDocument": {"completion": {"completionItem": {"snippetSupport": True}}}})
    c.open(X, AUTHOR_K)
    c.settle()
    ver = [1]

    def complete(text, needle, trig=None):
        ver[0] += 1
        c.change(X, ver[0], text)
        rows = text.split("\n")
        line = next(i for i, l in enumerate(rows) if l.endswith(needle) and (needle != "///" or l.strip() == "///"))
        ctx = {"triggerKind": 2, "triggerCharacter": trig} if trig else {"triggerKind": 1}
        p = c.at(X, line, len(rows[line]))
        p["context"] = ctx
        r = c.request("textDocument/completion", p) or {}
        return r.get("items", []) if isinstance(r, dict) else r, line

    def apply(text, line, item):
        rows = text.split("\n")
        e = item["textEdit"]
        r = rows[line]
        rows[line] = r[:e["range"]["start"]["character"]] + e["newText"] + r[e["range"]["end"]["character"]:]
        return "\n".join(rows)

    # `#` after `/// ` above pick: the headings that fit, in order, and not one already there.
    t = AUTHOR_K.replace("fn <T> pick", "/// Picks.\n///\n/// ### Parameters\n/// #\nfn <T> pick")
    it, line = complete(t, "/// #", "#")
    labels = [i["label"] for i in it]
    check("doc authoring: `#` offers the headings that fit, in order",
          labels == ["### Type parameters", "### Returns", "### Panics", "### Example"], it)
    t = AUTHOR_K.replace("fn sum3", "/// #\nfn sum3").replace("/// Sums.\n", "")
    it, line = complete(t, "/// #", "#")
    check("doc authoring: a function with no type parameters or panics",
          [i["label"] for i in it] == ["### Parameters", "### Returns", "### Example"], it)
    if it:
        new = apply(t, line, it[0])
        check("doc authoring: a heading replaces the `#` typed", "/// ### Parameters\nfn sum3" in new, new[:80])
    t = AUTHOR_K.replace("/// Sums.\n", "/// Sums.\n///\n/// **\n")
    it, line = complete(t, "/// **", "*")
    check("doc authoring: `**` offers the inline labels",
          [i["label"] for i in it] == ["**Note:**", "**Warning:**", "**Precondition:**", "**Postcondition:**", "**Invariant:**"], it)
    if it:
        check("doc authoring: a label replaces the stars", apply(t, line, it[0]).count("/// **Note:** \nfn sum3") == 1,
              apply(t, line, it[0])[:80])
    t = AUTHOR_K.replace("/// Sums.\n", "/// Sums.\n///\n/// ### Parameters\n/// - `a`: one\n/// -\n")
    it, line = complete(t, "/// -", "-")
    check("doc authoring: `-` under ### Parameters offers the parameters not yet listed",
          [i["textEdit"]["newText"] for i in it] == ["- `b`: "], it)
    t = AUTHOR_K.replace("fn <T> pick", "/// Picks.\n///\n/// ### Type parameters\n/// -\nfn <T> pick")
    it, line = complete(t, "/// -", "-")
    check("doc authoring: `-` under ### Type parameters offers the type parameters",
          [i["textEdit"]["newText"] for i in it] == ["- `T`: "], it)
    # The characters that trigger only here answer nothing elsewhere.
    t = AUTHOR_K.replace("    var s = \"/// #\"\n", "    var s = \"/// #\"\n    var k = 2 *\n")
    it, line = complete(t, "    var k = 2 *", "*")
    check("doc authoring: `*` in code answers nothing", it == [], it)
    t = AUTHOR_K.replace('    var s = "/// #"\n', '    var s = """\n/// #\n"""\n')
    it, line = complete(t, "/// #", "#")
    check("doc authoring: not in a string", it == [], it)
    t = AUTHOR_K.replace("    // fn not_this(z: i32)\n", "    // #\n")
    it, line = complete(t, "    // #", "#")
    check("doc authoring: not in a plain // comment", it == [], it)

    # `///` typed above an undocumented declaration: the stub, as a snippet.
    t = AUTHOR_K.replace("fn <T> pick", "///\nfn <T> pick")
    it, line = complete(t, "///", "/")
    stub = next((i for i in it if i["label"] == "/// Generate documentation"), None)
    check("doc authoring: `///` above a declaration offers the stub as a snippet", stub is not None
          and stub.get("insertTextFormat") == 2 and stub["textEdit"]["newText"] ==
          "/// ${1:Summary.}\n///\n/// ### Type parameters\n/// - `T`: $2\n///\n/// ### Parameters\n/// - `x`: $3\n"
          "/// - `y`: $4\n///\n/// ### Returns\n/// ${5:What it returns.}\n///\n/// ### Panics\n"
          "/// ${6:Each panic type and when it is raised.}", it)
    t = AUTHOR_K.replace("    pub fn put", "    ///\n    pub fn put")
    it, line = complete(t, "    ///", "/")
    stub = next((i for i in it if i["label"] == "/// Generate documentation"), None)
    check("doc authoring: a method's stub is indented as the method",
          stub is not None and "\n    /// ### Parameters\n    /// - `k`: $2" in stub["textEdit"]["newText"], it)
    t = AUTHOR_K.replace("/// Has one.\n", "/// Has one.\n///\n")
    it, line = complete(t, "///", "/")
    check("doc authoring: no stub inside an existing comment",
          not any(i["label"] == "/// Generate documentation" for i in it), it)
    c.stop()

    # The code action: plain text for a client without snippet edits.
    c = Client(exe, root)
    c.start()
    c.open(X, AUTHOR_K)
    c.settle()

    def actions(needle, off=0, text=AUTHOR_K):
        l, ch = pos(text, needle, off)
        rng = {"start": {"line": l, "character": ch}, "end": {"line": l, "character": ch}}
        acts = c.request("textDocument/codeAction", {"textDocument": {"uri": c.uri(X)}, "range": rng, "context": {"diagnostics": []}}) or []
        return [a for a in acts if a["title"] == "Generate documentation"]

    g = actions("pub fn bare", 7)
    check("doc authoring: the action is offered on an undocumented function, as refactor.rewrite",
          len(g) == 1 and g[0]["kind"] == "refactor.rewrite", g)
    if g:
        edits = list(g[0]["edit"]["changes"].values())[0]
        new = apply_edits(AUTHOR_K, edits)
        check("doc authoring: the stub goes above the attribute line, plain text",
              "}\n\n/// Summary.\n///\n/// ### Parameters\n/// - `n`:\n@inline\npub fn bare" in new, new[:300])
    check("doc authoring: also from the attribute line", len(actions("@inline", 1)) == 1)
    check("doc authoring: not on a documented declaration", actions("fn has_doc", 4) == [])
    check("doc authoring: not off a declaration's head", actions("return a + b", 2) == [])
    check("doc authoring: not in a comment", actions("// fn not_this", 6) == [])
    g = actions("class <K> Store", 11)
    if g:
        new = apply_edits(AUTHOR_K, list(g[0]["edit"]["changes"].values())[0])
        check("doc authoring: a generic class's stub", "/// Summary.\n///\n/// ### Type parameters\n/// - `K`:\nclass <K> Store" in new, new)
    else:
        check("doc authoring: a generic class's stub", False, g)
    c.stop()
    c = Client(exe, root)
    c.start(capabilities={"workspace": {"workspaceEdit": {"snippetEditSupport": True}, "semanticTokens": {"refreshSupport": True}}})
    c.open(X, AUTHOR_K)
    c.settle()
    g = actions("fn sum3", 4)
    check("doc authoring: no action on a documented function", g == [], g)
    g = actions("pub fn put", 8)
    dc = (g[0]["edit"].get("documentChanges") or [{}])[0] if g else {}
    e = (dc.get("edits") or [{}])[0]
    check("doc authoring: a snippet edit for a client that takes them",
          e.get("snippet", {}).get("kind") == "snippet"
          and e["snippet"]["value"] == "    /// ${1:Summary.}\n    ///\n    /// ### Parameters\n    /// - `k`: $2\n"
          and e["range"]["start"] == {"line": pos(AUTHOR_K, "pub fn put")[0], "character": 0}, g)
    c.stop()


# A parser error with a fix-it.
FIXES_SYNTAX = """fn main() -> i32 {
    assert static sizeof u32 == 4
    return 0
}
"""


def syntax_fixes(exe, base):
    """The syntax pass's fix-its are offered before the entry's first run,
    and while the pass has read a later text than the last run."""
    root = os.path.join(base, "synfix")
    os.makedirs(os.path.join(root, "src"))
    M = "src/main.k"
    clean = FIXES_SYNTAX.replace("assert static", "eval assert")
    open(os.path.join(root, "src", "main.k"), "w").write(FIXES_SYNTAX)
    open(os.path.join(root, "kairo_compile.json"), "w").write('{ "version": 1, "entries": [ { "entry": "src/main.k" } ] }\n')

    def shown(c):
        return any(x["code"] == "S117E" for x in c.diagnostics(M) or [])

    def fixed(c, text):
        l, ch = pos(text, "assert static")
        rng = {"start": {"line": l, "character": ch}, "end": {"line": l, "character": ch}}
        acts = c.request("textDocument/codeAction", {"textDocument": {"uri": c.uri(M)}, "range": rng, "context": {"diagnostics": []}}, timeout=60) or []
        qf = [a for a in acts if a.get("kind") == "quickfix"]
        return (apply_edits(text, list(qf[0]["edit"]["changes"].values())[0]) if qf else None), acts

    for first, label in ((True, "before the first run"), (False, "of a text newer than the last run")):
        c = Client(exe, root)
        c.start({"syntaxDebounceMs": 50, "debounceMs": 60000})
        if first:
            c.open(M, FIXES_SYNTAX)
        else:
            c.open(M, clean)
            c.settle()
            c.change(M, 2, FIXES_SYNTAX)
        mark = len(c.notes)
        check("syntax fixes: (the syntax error is shown, %s)" % label, wait_for(lambda: shown(c), 60, c), c.diagnostics(M))
        new, acts = fixed(c, FIXES_SYNTAX)
        early = not any(n["method"] == "$/kals/analysed" for n in c.notes[mark:])
        check("syntax fixes: the quick fix %s" % label, (early or not first) and new is not None and "eval assert sizeof" in new, (early, acts))
        check("syntax fixes: clean shutdown (%s)" % label, c.stop() == 0)


LOOP_MAIN = MEMB_MAIN.replace("    return 0\n", """    var pts: [Point] = [pt]
    var grid: [[Point]] = [[pt]]
    var byid: {i32: Point} = {1: pt}
    var der = Derived()
    var rows: {i32: [Point]} = {1: [pt]}
    var keys: {i32} = {1}
    var bag = Bag()
    var count: usize = 2
    for r in pts {
        var u = r.px
    }
    return 0
""", 1) + """
class Bag {
    var pts: [Point]
    pub fn Bag(self) { }
    pub fn op in (const self) -> yield Point {
        for p in self.pts { yield p }
    }
}

fn each_point() -> yield Point {
    yield Point { px: 2 }
}
"""


def completion_loops(exe, base):
    """A `for .. in` variable on lines typed since the last check is
    completed from the index: an element of the list or array its loop
    iterates (a nested list's too), the type its binder writes, a map's key
    or value, what a record's `op in` yields, or a range's bound type. A
    map's loop with one binder is an error (SC298E): the compiler is asked."""
    root = os.path.join(base, "loops")
    os.makedirs(os.path.join(root, "src"))
    os.makedirs(os.path.join(root, "inc"))
    open(os.path.join(root, "src", "lib.k"), "w").write(MEMB_LIB)
    open(os.path.join(root, "src", "main.k"), "w").write(LOOP_MAIN)
    open(os.path.join(root, "inc", "box.h"), "w").write(MEMB_HEADER)
    open(os.path.join(root, "kairo_compile.json"), "w").write(
        '{ "version": 1, "entries": [ { "entry": "src/main.k", "args": ["-I", "src", "--cxx-include", "inc"] } ] }\n')
    M = "src/main.k"
    tail = "    return 0\n"
    label = "loop completion: "
    c = Client(exe, root)
    c.start({"debounceMs": 50})
    c.open(M, LOOP_MAIN)
    c.settle()
    check(label + "(the entry is analysed)", wait_for(lambda: any(n["method"] == "$/kals/analysed" for n in c.notes), 120, c))
    ver = [10]

    def ask(lines):
        """Inserts `lines` before `return 0` and completes at their `|`."""
        ver[0] += 1
        text = LOOP_MAIN.replace(tail, lines + "\n" + tail, 1)
        k = text.index("|")
        text = text[:k] + text[k + 1:]
        ln = text.count("\n", 0, k)
        c.change(M, ver[0], text)
        start = len(c.notes)
        r = c.request("textDocument/completion", c.at(M, ln, k - (text.rfind("\n", 0, k) + 1)), timeout=120)
        c.pump(0.2)
        done = [n["params"] for n in c.notes[start:] if n["method"] == "$/kals/completed"]
        return {i["label"] for i in (r or {}).get("items", [])}, (done[-1] if done else {})

    n, d = ask("    for q in pts {\n        q.|")
    check(label + "a new loop's variable over a list, from the index, in a buffer that does not parse",
          d.get("how") == "index" and {"px", "norm"} <= n and "secret" not in n, (d, n))
    n, d = ask("    for q in pts {\n        q.|\n    }")
    check(label + "the same in a buffer that parses", d.get("how") == "index" and {"px", "norm"} <= n, (d, n))
    n, d = ask("    for q: Point in pts {\n        q.|\n    }")
    check(label + "a binder with a written type", d.get("how") == "index" and {"px", "norm"} <= n, (d, n))
    n, d = ask("    for const q in pts {\n        q.|\n    }")
    check(label + "a const binder", d.get("how") == "index" and {"px", "norm"} <= n, (d, n))
    n, d = ask("    for row in grid {\n        for p in row {\n            p.|\n        }\n    }")
    check(label + "the inner loop over a nested list", d.get("how") == "index" and {"px", "norm"} <= n, (d, n))
    n, d = ask("    for p in grid[0] {\n        p.|\n    }")
    check(label + "a loop over an element of a nested list", d.get("how") == "index" and {"px", "norm"} <= n, (d, n))
    n, d = ask("    for v in nums {\n        v.|\n    }")
    check(label + "a loop over a list of a primitive", d.get("how") == "index", (d, n))
    for what, lines in (
        ("a map's value", "    for (k, v) in byid {\n        v.|\n    }"),
        ("a pointer to a map's value", "    for (const *k, *v) in byid {\n        v.|\n    }"),
        ("a pointer binder over a list", "    for *q in pts {\n        q.|\n    }"),
        ("a loop over the list a map holds", "    for (k, row) in rows {\n        for p in row {\n            p.|\n        }\n    }"),
        ("what a record's op in yields", "    for q in bag {\n        q.|\n    }"),
        ("what a generator's call yields", "    for q in each_point() {\n        q.|\n    }"),
    ):
        n, d = ask(lines)
        check(label + what, d.get("how") == "index" and {"px", "norm"} <= n and "secret" not in n, (d, n))
    for what, lines in (
        ("a map's key", "    for (k, v) in byid {\n        k.|\n    }"),
        ("a set's key", "    for x in keys {\n        x.|\n    }"),
        ("a range of literals", "    for i in 0..3 {\n        i.|\n    }"),
        ("a range up to a local", "    for i in 0..=count {\n        i.|\n    }"),
    ):
        n, d = ask(lines)
        check(label + what, d.get("how") == "index" and "px" not in n, (d, n))
    n, d = ask("    for kv in byid {\n        kv.|\n    }")
    check(label + "a loop over a map binds pairs, not values: the compiler is asked",
          d.get("how") != "index" and "px" not in n, (d, n))
    # A C++ receiver in a block left open: the live copy refuses the text for
    # its syntax, and a process would only find nothing after a whole compile.
    live_on = os.environ.get("KALS_LIVE_CHECK") == "1"
    n, d = ask("    if true {\n        cv.|")
    check(label + "a C++ member where the text does not parse: answered by the live copy's refusal, no process",
          d.get("how") == ("live" if live_on else "run") and not n, (d, n))
    check(label + "clean shutdown", c.stop() == 0)

    # A client that reads `itemDefaults.editRange`: the compiler's list
    # states the range once, as the index's does.
    c = Client(exe, root)
    c.start({"debounceMs": 50}, capabilities={"textDocument": {"completion": {"completionList": {"itemDefaults": ["editRange"]}}}})
    c.open(M, LOOP_MAIN)
    c.settle()
    text = LOOP_MAIN.replace(tail, "    cv.\n" + tail, 1)
    c.change(M, 20, text)
    r = c.request("textDocument/completion", c.at(M, text.split("\n").index("    cv."), 7), timeout=120) or {}
    items = r.get("items", [])
    check(label + "the compiler's list states the range once, in itemDefaults",
          "editRange" in r.get("itemDefaults", {}) and "push_back" in {i["label"] for i in items}
          and not any("textEdit" in i for i in items), (r.get("itemDefaults"), items[:2]))
    check(label + "clean shutdown (item defaults)", c.stop() == 0)


def main():
    exe = find_kals()
    print("kals:", exe)
    # The live index worker is the server's default, and so is this file's:
    # run plain, every server a check starts without a mode of its own is
    # live; KALS_LIVE_CHECK=0 in the environment runs the suite with a
    # process per run. The gate is BOTH, and the mode is always stated to
    # the servers (the checks that are about one mode set their own).
    if os.environ.get("KALS_LIVE_CHECK") != "0":
        os.environ["KALS_LIVE_CHECK"] = "1"
    print("mode:", "live index worker (the default)" if os.environ["KALS_LIVE_CHECK"] == "1" else "a process per run (KALS_LIVE_CHECK=0)")
    base = tempfile.mkdtemp(prefix="kals-smoke-")
    # kals adopts the nearest kairo_compile.json above a workspace (as clangd
    # does compile_commands.json) and keeps its cache beside it. A temp root
    # under such a project would have the tests write into that project's
    # .kairo/: refuse to run there.
    up = os.path.dirname(os.path.realpath(base))
    while True:
        if os.path.exists(os.path.join(up, "kairo_compile.json")):
            shutil.rmtree(base, ignore_errors=True)
            print("TMPDIR is inside a Kairo project (%s): point TMPDIR outside it" % up)
            return 2
        if os.path.dirname(up) == up:
            break
        up = os.path.dirname(up)
    want = lambda name: (not ONLY) or (name in ONLY)
    try:
        real = os.path.join(base, "proj")
        project(real)
        t0 = time.time()
        if want("features"):
            features(exe, real, "")
        # The same workspace reached through a symlink: the editor's spelling
        # of a path and the compiler's differ, and nothing may depend on it.
        link = os.path.join(base, "link")
        os.symlink(real, link)
        if want("features"):
            features(exe, link, "symlink: ")
        if want("crash"):
            crash(exe, real)
        if want("stale_index"):
            stale_index(exe, real)
        if want("broken_from_start"):
            broken_from_start(exe, base)
        if want("broken_unchecked"):
            broken_unchecked(exe, base)
        if want("half_typed_line"):
            half_typed_line(exe, base)
        if want("import_links"):
            import_links(exe, real)
        if want("syntax"):
            syntax(exe, real)
        if want("edits"):
            edits(exe, real)
        if want("macros"):
            macros(exe, real)
        if want("interfaces"):
            interfaces(exe, real)
        if want("hover_layout_errors"):
            hover_layout_errors(exe, real)
        if want("inlay_hints"):
            inlay_hints(exe, real)
        if want("styles"):
            styles(exe, real)
        if want("member_test_name"):
            member_test_name(exe, real)
        if want("library_files"):
            library_files(exe, base)
        if want("subscripts"):
            subscripts(exe, base)
        if want("macro_styles"):
            macro_styles(exe, real)
        if want("bridge"):
            bridge(exe, base)
        if want("bridge_real"):
            bridge_real(exe, base)
        if want("bridge_docs"):
            bridge_docs(exe, base)
        if want("bridge_layout"):
            bridge_layout(exe, base)
        if want("bridge_bodies"):
            bridge_bodies(exe, base)
        if want("bridge_shared"):
            bridge_shared(exe, base)
        if want("bridge_order"):
            bridge_order(exe, base)
        if want("bridge_through"):
            bridge_through(exe, base)
        if want("syntax_server"):
            syntax_server(exe, base)
        if want("persistent_syntax"):
            persistent_syntax(exe, base)
        if want("waiting"):
            waiting(exe, real)
        if want("first_pending"):
            first_pending(exe, base)
        if want("reruns"):
            reruns(exe, real)
        if want("reparse_outline"):
            reparse_outline(exe, real)
        if want("fixits"):
            fixits(exe, real)
        if want("heads"):
            heads(exe, real)
        if want("prims"):
            prims(exe, real)
        if want("cxx_refs"):
            cxx_refs(exe, real)
        if want("import_names"):
            import_names(exe, real)
        if want("hovers"):
            hovers(exe, real)
        if want("foreign_hovers"):
            foreign_hovers(exe, real)
        if want("base_hovers"):
            base_hovers(exe, real)
        if want("doc_render"):
            doc_render(exe, real)
        if want("doc_authoring"):
            doc_authoring(exe, real)
        if want("launch_failures"):
            launch_failures(exe, base)
        if want("stale_syntax"):
            stale_syntax(exe, base)
        if want("reload_republish"):
            reload_republish(exe, base)
        if want("lifecycle"):
            lifecycle(exe, base)
        if want("entry_identity"):
            entry_identity(exe, base)
        if want("live"):
            live(exe, base)
        if want("many_imports"):
            many_imports(exe, base)
        if want("no_error_limit"):
            no_error_limit(exe, base)
        if want("unsure_syntax"):
            unsure_syntax(exe, base)
        if want("completion_index"):
            completion_index(exe, base)
        if want("completion_target_names"):
            completion_target_names(exe, base)
        if want("literal_hovers"):
            literal_hovers(exe, base)
        if want("completion_marker"):
            completion_marker(exe, real)
        if want("completion_conditional"):
            completion_conditional(exe, base)
        if want("completion_members"):
            completion_members(exe, base)
        if want("completion_scopes"):
            completion_scopes(exe, base)
        if want("completion_loops"):
            completion_loops(exe, base)
        if want("syntax_fixes"):
            syntax_fixes(exe, base)
        if want("broken_buffer"):
            broken_buffer(exe, base, False)
            broken_buffer(exe, base, True)
        print("%.1fs" % (time.time() - t0))
    finally:
        shutil.rmtree(base, ignore_errors=True)
    if failures:
        print("%d check(s) failed" % len(failures))
        return 1
    print("all checks passed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
