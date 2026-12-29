"""
Reads the *.diag.toml files and writes the diagnostic registry as Stage 1 Kairo:

  --output       Compiler/Diagnostic/Registry.k: DiagID, diag_meta, diag_explain,
                 diag_from_string and Diag::<category>. What every compiler file imports.
  --data-output  the tables those read, as one C file build.py compiles into every tool.
                 Data, for the compile time: a `match` arm a code cost the build
                 60,000 lines to type and to compile.

Usage:
    python3 Scripts/gen.py diag Compiler/Diagnostic/TableGen \\
        --output=Compiler/Diagnostic/Registry.k --data-output=build/registry/registry_data.c

DiagID values are compute_hash::<"CODE">() folded at generation time
(Scripts/gen/eval_hash.py, the same function as Support/EvalHash.k), so the enum
needs no compile-time evaluation. A file is rewritten only when its text changes, so an
unchanged TOML set recompiles nothing.
"""

import sys, tomllib, textwrap, os, argparse

from common import write_if_changed
from gen.eval_hash import compute_hash, FNV_OFFSET_BASIS, FNV_PRIME, GOLDEN_RATIO_MIX, RESERVED_LOW

CAT_MAP = {
    "S": "Syntax", "U": "Uncategorized", "C": "CodeGen",
    "M": "Memory", "R": "Resolution", "L": "Linker",
    "SC": "Semantic", "P": "Portability", "CL": "Lowering",
    "OPT": "Optimization", "I": "Internal"
}
SEV_MAP = {
    "I": "Ignored", "R": "Remark", "V": "Verbose",
    "N": "Note", "D": "Debug", "W": "Warning",
    "E": "Error", "F": "Fatal",
}

def parse_base_code(code: str):
    for prefix in sorted(CAT_MAP.keys(), key=len, reverse=True):
        if code.startswith(prefix):
            num = code[len(prefix):]
            return prefix, CAT_MAP[prefix], int(num)
    raise ValueError(f"bad code: {code}")


def parse_args():
    p = argparse.ArgumentParser()
    p.add_argument("folder")
    p.add_argument("--output", required=True,
                   help="the registry module, Compiler/Diagnostic/Registry.k")
    p.add_argument("--data-output",
                   help="the tables it reads, a C file build.py compiles into every tool")
    return p.parse_args()


def load_diags(folder):
    merged_toml = ""
    toml_files = sorted(os.path.join(folder, f) for f in os.listdir(folder) if f.endswith(".diag.toml"))
    for toml_file in toml_files:
        with open(toml_file, "rb") as f:
            merged_toml += f.read().decode("utf-8") + "\n"

    data = tomllib.loads(merged_toml)

    diags = []
    seen = set()
    seen_ident = {}

    for base_code, entry in data.items():
        if not isinstance(entry, dict):
            print(f"ERROR: expected table for '{base_code}'", file=sys.stderr)
            sys.exit(1)

        prefix, cat, num = parse_base_code(base_code)
        brief = entry.get("brief", "")
        group = entry.get("group", "")

        for sev_char, sev_entry in entry.items():
            if sev_char in ("brief", "group"):
                continue
            if sev_char not in SEV_MAP:
                print(f"ERROR: unknown key '{sev_char}' in {base_code}", file=sys.stderr)
                sys.exit(1)
            if not isinstance(sev_entry, dict):
                print(f"ERROR: expected table for '{base_code}.{sev_char}'", file=sys.stderr)
                sys.exit(1)

            full_code = f"{base_code}{sev_char}"
            if full_code in seen:
                print(f"ERROR: duplicate {full_code}", file=sys.stderr)
                sys.exit(1)
            seen.add(full_code)
            # A code is its category, number and severity; the key's zero
            # padding is only spelling (C0195 prints as C195). Two keys that
            # differ in padding alone would be one code to --explain and to
            # the -W/-A policy lists, which match on the number.
            ident = (prefix, num, sev_char)
            if ident in seen_ident:
                print(f"ERROR: {full_code} duplicates {seen_ident[ident]} (same category, number and severity)", file=sys.stderr)
                sys.exit(1)
            seen_ident[ident] = full_code

            explain = textwrap.dedent(sev_entry.get("explain", "")).strip()
            diags.append((full_code, cat, num, SEV_MAP[sev_char], brief, group, explain))

    return diags, merged_toml


def license_header():
    return [
        "/// --- The Kairo Project ------------------------ Diagnostic/Registry.k --- ///",
        "///",
        "///   The diagnostic registry, generated from Diagnostic/TableGen/*.diag.toml:",
        "///   every DiagID with its code, severity, message and explain text.",
        "///",
        "///   Part of the Kairo Project, under the Apache License v2.0 with the",
        "///   Kairo Runtime Library Exception.",
        "///",
        "///   See: https://www.kairolang.org/LICENSE",
        "///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception",
        "///   Copyright (c) 2026 Dhruvan Kartik",
        "///",
        "/// ------------------------------------------------------------------------ ///",
        "",
    ]


def autogen_banner():
    return [
        "////////////////////////////////////////////////////////////////////////////////",
        "///--------------------------------------------------------------------------///",
        "/// This file is auto-generated by Scripts/gen.py diag. Do NOT edit manually ///",
        "///--------------------------------------------------------------------------///",
        "////////////////////////////////////////////////////////////////////////////////",
        "",
    ]


def hashed(code):
    return f'{compute_hash(code)} /* "{code}" */'


def kairo_imports(uses):
    """Kairo import lines for {module path: [names]}, in the formatter's layout
    (Extras/Formatter/README rules 5.1-5.4): sorted by path; one name is
    `import A::b;`; two to six names, or any long one, are the block form, one
    per line with a trailing comma and no `;` after the `}`; more than six
    short names are the grid form, column-aligned rows under the 80-column
    width. Only names the generated code uses: a wildcard would import a
    module's whole surface into this file for three of its names."""
    width, indent, short = 80, 4, 24
    out = []
    for path in sorted(uses):
        names = sorted(set(uses[path]))
        if len(names) == 1:
            out.append(f"import {path}::{names[0]};")
            continue
        out.append(f"import {path}::{{")
        if len(names) <= 6 or any(len(n) > short for n in names):
            out += [f"{' ' * indent}{n}," for n in names]
        else:
            cells = [f"{n}," for n in names]
            col = max(len(c) for c in cells) + 1
            per_row = max(1, (width - indent) // col)
            for i in range(0, len(cells), per_row):
                row = cells[i:i + per_row]
                out.append(" " * indent + "".join(c.ljust(col) for c in row[:-1]) + row[-1])
        out.append("}")
    return out


def gen_decls(diags):
    """The imports (an `ffi` import goes first, rule 5.3), then DiagID."""
    uses = {"Diagnostic::Category": ["DiagCategory"], "Diagnostic::Meta": ["DiagMeta"],
            "Diagnostic::Severity": ["DiagSeverity"]}
    lines = []
    lines += license_header()
    lines += autogen_banner()
    lines += ['ffi "c++" import "Native/RegistryData.hh";', 'ffi "c++" import "Native/Types.hh";', ""]
    lines += kairo_imports(uses)
    lines += [
        "",
        # @open: diag_from_string casts any hash to DiagID, and an unknown code's hash
        # names no variant.
        "@open pub enum DiagID derives u32 {",
        "  Invalid = 0,",
    ]
    for code, *_ in diags:
        lines.append(f"  {code} = {hashed(code)},")
    lines.append("}")
    return lines


def gen_registry(diags):
    """DiagID and the bodies, which read the tables of gen_data through
    Native/RegistryData.hh. Nothing here grows with a diagnostic's text."""
    lines = gen_decls(diags)
    cats, sevs = list(CAT_MAP.values()), list(SEV_MAP.values())
    lines += [
        "",
        "priv fn text_at(i: u32) -> string {",
        "  const from: usize = kairo::registry::start(i) as usize;",
        "  const to:   usize = kairo::registry::start(i + 1) as usize;",
        "  unsafe { return string((kairo::registry::text() + from) as *const u8, to - from); }",
        "}",
        "",
        "/// The row of `id`, or kairo::registry::count(): DiagID is @open, and the hash of an",
        "/// unknown code (diag_from_string) names no variant.",
        "priv fn row_of(id: DiagID) -> u32 {",
        "  const key: u32 = id as u32;",
        "  var lo: u32 = 0;",
        "  var hi: u32 = kairo::registry::count();",
        "  while lo < hi {",
        "    const mid: u32 = lo + ((hi - lo) / 2);",
        "    if kairo::registry::word(mid, 0) < key { lo = mid + 1; } else { hi = mid; }",
        "  }",
        "  if lo < kairo::registry::count() && kairo::registry::word(lo, 0) == key { return lo; }",
        "  return kairo::registry::count();",
        "}",
        "",
        "priv fn category_of(kind: u32) -> DiagCategory {",
        "  match (kind >> 16) & 0xFF {",
        *(f"    case {i} {{ return DiagCategory::{c}; }}" for i, c in enumerate(cats)),
        '    default { kairo::std::ice_fail("a category the registry does not number"); }',
        "  }",
        "}",
        "",
        "priv fn severity_of(kind: u32) -> DiagSeverity {",
        "  match kind >> 24 {",
        *(f"    case {i} {{ return DiagSeverity::{s}; }}" for i, s in enumerate(sevs)),
        '    default { kairo::std::ice_fail("a severity the registry does not number"); }',
        "  }",
        "}",
        "",
        "pub fn diag_meta(id: DiagID) -> DiagMeta {",
        "  const at: u32 = row_of(id);",
        "  if at == kairo::registry::count() { return DiagMeta{}; }",
        "  const kind: u32 = kairo::registry::word(at, 1);",
        "  return DiagMeta{",
        "    brief: text_at(kairo::registry::word(at, 2)),",
        "    group: text_at(kairo::registry::word(at, 3)),",
        "    number: kind & 0xFFFF,",
        "    hash: id as u32,",
        "    category: category_of(kind),",
        "    severity: severity_of(kind)",
        "  };",
        "}",
        "",
        "pub fn diag_explain(id: DiagID) -> string {",
        "  const at: u32 = row_of(id);",
        '  if at == kairo::registry::count() { return ""; }',
        "  return text_at(kairo::registry::word(at, 4));",
        "}",
        "",
        # DiagID derives u32 and the hash is u64: a cast to an enum is only from its
        # underlying type (SC127E), so narrow first
        "/// EvalHash.k's run-time compute_hash(*const string), written out: a tool that",
        "/// links the registry need not compile EvalHash.k. An empty spelling is HASH_MAX there.",
        "pub fn diag_from_string(const code_str: string) -> DiagID {",
        "  const len: usize = code_str.size();",
        "  if len == 0 { return (0xFFFFFFFF as u32) as DiagID; }",
        f"  var h: u64 = {FNV_OFFSET_BASIS:#x};",
        "  for var i: usize = 0; i < len; ++i {",
        "    h = h ^ (code_str.data()[i] as u64);",
        f"    h = h * {FNV_PRIME:#x};",
        "    h = h ^ (i as u64);",
        "  }",
        f"  h = (h ^ ((len as u64) * {GOLDEN_RATIO_MIX:#x})) + {RESERVED_LOW:#x};",
        "  return (((h >> 32) ^ h) as u32) as DiagID;",
        "}",
        "",
        "priv fn id_of(num: u32, cat: DiagCategory, sev: DiagSeverity) -> DiagID {",
        "  for var i: u32 = 0; i < kairo::registry::count(); ++i {",
        "    const kind: u32 = kairo::registry::word(i, 1);",
        "    if (kind & 0xFFFF) == num && category_of(kind) == cat && severity_of(kind) == sev {",
        "      return kairo::registry::word(i, 0) as DiagID;",
        "    }",
        "  }",
        '  kairo::std::ice_fail("invalid diag number for this category and severity");',
        "}",
        "",
        "pub module Diag {",
        *(f"  pub fn {prefix}(num: u32, sev: DiagSeverity) -> DiagID {{ return id_of(num, DiagCategory::{cat}, sev); }}"
          for prefix, cat in CAT_MAP.items()),
        "}",
    ]
    return "\n".join(lines) + "\n"


def gen_data(diags):
    """The tables, as C data (Native/RegistryData.hh says what each holds): every text once,
    and a row of five words a code, sorted by DiagID for a binary search."""
    texts = {}
    index = lambda t: texts.setdefault(t, len(texts))
    cats, sevs = list(CAT_MAP.values()), list(SEV_MAP.values())
    rows = []
    for code, cat, num, sev, brief, group, explain in diags:
        assert num < 1 << 16, f"{code}: the number does not fit its 16 bits"
        rows.append((compute_hash(code), num | cats.index(cat) << 16 | sevs.index(sev) << 24,
                     index(brief), index(group), index(explain)))
    rows.sort()
    starts, at = [0], 0
    for t in texts:
        at += len(t.encode())
        starts.append(at)
    # Octal for every byte outside printable ASCII: C's `\x` has no length limit
    quoted = lambda t: '"' + "".join(chr(b) if 32 <= b < 127 and b not in b'"\\?' else f"\\{b:03o}" for b in t.encode()) + '"'
    return "\n".join([
        "/* Written by Scripts/gen.py diag from Compiler/Diagnostic/TableGen. */",
        f"const unsigned kairo_registry_count = {len(rows)};",
        "const unsigned kairo_registry_rows[][5] = {",
        *(f"  {{{', '.join(map(str, r))}}}," for r in rows),
        "};",
        "const unsigned kairo_registry_starts[] = {",
        *("  " + ", ".join(map(str, starts[i:i + 16])) + "," for i in range(0, len(starts), 16)),
        "};",
        "const char kairo_registry_text[] =",
        *(f"  {quoted(t)}" for t in texts),
        "  ;",
    ]) + "\n"


def main():
    args = parse_args()
    diags, _ = load_diags(args.folder)
    write_if_changed(args.output, gen_registry(diags))
    if args.data_output:
        write_if_changed(args.data_output, gen_data(diags))

