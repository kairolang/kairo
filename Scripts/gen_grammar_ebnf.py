#!/usr/bin/env python3
"""Regenerate Compiler/Spec/Grammar.ebnf from the tree-sitter grammar.

    python3 Scripts/gen_grammar_ebnf.py --grammar PATH          # writes --ebnf
    python3 Scripts/gen_grammar_ebnf.py --grammar PATH --check  # exit 1 if --ebnf is out of date
    python3 Scripts/gen_grammar_ebnf.py --docs DEST [--ebnf SRC]  # the copy for kairo-docs: rules only

Input is tree-sitter's normalized grammar, src/grammar.json, which `tree-sitter
generate` writes from grammar.js in tree-sitter-kairo/ of the kairo-lsp repository
(https://github.com/kairolang/kairo-lsp). Without --grammar it is read from
Extras/LSPClients/tree-sitter-kairo/, for a checkout placed there. Output is
W3C-style EBNF (`name ::= ...`, `|`, `?`, `*`, `+`, quoted literals, /regex/
tokens). Rule order follows grammar.js; the first rule is the start symbol.

tree-sitter constructs with no EBNF meaning are dropped, not translated:
precedence and associativity (prec, prec.left, prec.right, prec.dynamic),
field names, token()/token.immediate() wrappers, and aliases (the aliased
content is printed, or the alias where the content is a scanner token).
A rule's leading `_` (hidden in the syntax tree) is not printed, and no
printed line is longer than WIDTH unless one token is. Precedence lives in
grammar.js and in the parser. --ebnf defaults to Compiler/Spec/Grammar.ebnf.
Standard library only.
"""
import argparse
import json
import sys
import textwrap
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SRC = ROOT / "Extras" / "LSPClients" / "tree-sitter-kairo" / "src" / "grammar.json"
OUT = ROOT / "Compiler" / "Spec" / "Grammar.ebnf"
WIDTH = 72

# The scanner tokens that are not one quoted text, as the docs show them.
SCANNER_RULES = {
    "_newline": ("newline", r'"\n"'),
    "_dot_float": ("dot_float", r"/\.[0-9][0-9_]*([eE][+-]?[0-9_]+)?[a-zA-Z0-9_]*/"),
    "block_comment": ("block_comment", '"/*" ( block_comment | /[\\s\\S]/ )* "*/"'),
    "raw_block": ("raw_block", '"{" ( raw_block | /[^{}]/ )* "}"'),
    "_fstring": ("fstring", "\n".join([
        """/[fF]/ '"'""",
        r'    ( /[^"\\{]/ | /\\./ | "{{"',
        r'    | "{" expression ( ":" /[^}]*/ )? "}" )*',
        """    '"' /[a-zA-Z_][a-zA-Z0-9_]*/?""",
    ])),
}

# A form only the toolchain's own build may use is a rule of this prefix, an
# alternative by itself in the rule that takes it. It is not printed.
TOOLCHAIN = "_toolchain_"

WRAPPERS = {"FIELD", "TOKEN", "IMMEDIATE_TOKEN", "PREC", "PREC_LEFT", "PREC_RIGHT",
            "PREC_DYNAMIC"}


def literal(s: str) -> str:
    if '"' not in s:
        return '"' + s.replace("\\", "\\\\") + '"'
    if "'" not in s:
        return "'" + s.replace("\\", "\\\\") + "'"
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"') + '"'


def printed(name: str) -> str:
    """The name a rule or a scanner token is printed under."""
    return SCANNER_RULES[name][0] if name in SCANNER_RULES else name.removeprefix("_")


# A form is ("atom", text), ("seq", forms), ("alt", forms) or
# ("group", form, suffix), which prints as `( form )suffix`.
def form(n: dict, scanner: set[str]) -> tuple:
    while n["type"] in WRAPPERS:
        n = n["content"]
    t = n["type"]
    if t == "ALIAS":
        inner = n["content"]
        while inner["type"] in WRAPPERS:
            inner = inner["content"]
        if inner["type"] == "SYMBOL" and inner["name"] in scanner:
            # a token with a rule of its own is named, whatever node it gives
            if inner["name"] in SCANNER_RULES:
                return ("atom", printed(inner["name"]))
            return ("atom", printed(n["value"]) if n["named"] else literal(n["value"]))
        return form(inner, scanner)
    if t == "STRING":
        return ("atom", literal(n["value"]))
    if t == "PATTERN":
        return ("atom", "/" + n["value"].replace("/", "\\/") + "/")
    if t == "SYMBOL":
        return ("atom", printed(n["name"]))
    if t == "BLANK":
        return ("atom", "ε")
    if t == "SEQ":
        parts = []
        for m in n["members"]:
            f = form(m, scanner)
            if f == ("atom", "ε"):
                continue
            parts += f[1] if f[0] == "seq" else [("group", f, "") if f[0] == "alt" else f]
        if not parts:
            return ("atom", "ε")
        return ("seq", parts) if len(parts) > 1 else parts[0]
    if t in ("REPEAT", "REPEAT1"):
        return suffixed(form(n["content"], scanner), "*" if t == "REPEAT" else "+")
    if t == "CHOICE":
        alts = []
        for m in n["members"]:
            if m.get("name", "").startswith(TOOLCHAIN):
                continue
            f = form(m, scanner)
            alts += f[1] if f[0] == "alt" else [f]
        optional = ("atom", "ε") in alts
        # two tokens that print alike are one alternative
        alts = [a for i, a in enumerate(alts) if a != ("atom", "ε") and a not in alts[:i]]
        if not alts:
            return ("atom", "ε")
        body = ("alt", alts) if len(alts) > 1 else alts[0]
        return suffixed(body, "?") if optional else body
    raise SystemExit(f"gen_grammar_ebnf: unhandled node type {t}")


def suffixed(f: tuple, suffix: str) -> tuple:
    if f[0] == "atom":
        return ("atom", f[1] + suffix)
    return ("group", f, suffix)


def one_line(f: tuple) -> str:
    kind = f[0]
    if kind == "atom":
        return f[1]
    if kind == "group":
        return f"( {one_line(f[1])} ){f[2]}"
    return (" " if kind == "seq" else " | ").join(one_line(p) for p in f[1])


def layout(f: tuple, col: int, tail: int) -> list[str]:
    """The lines of `f` written from column `col`, with `tail` columns kept
    free after the last one. The first line carries no indentation."""
    text = one_line(f)
    if col + len(text) + tail <= WIDTH or f[0] == "atom":
        return [text]
    if f[0] == "group":
        lines = layout(f[1], col + 2, tail + 2 + len(f[2]))
        lines[0] = "( " + lines[0]
        lines[-1] += " )" + f[2]
        return lines
    if f[0] == "alt":
        lines = []
        for i, alt in enumerate(f[1]):
            sub = layout(alt, col, tail if i == len(f[1]) - 1 else 0)
            if i:
                sub[0] = " " * (col - 2) + "| " + sub[0]
            lines += sub
        return lines
    lines, used = [""], col
    for i, part in enumerate(f[1]):
        keep = tail if i == len(f[1]) - 1 else 0
        word = one_line(part)
        gap = 1 if lines[-1] else 0
        if used + gap + len(word) + keep <= WIDTH:
            lines[-1] += " " * gap + word
            used += gap + len(word)
            continue
        sub = layout(part, col, keep)
        if lines[-1]:
            lines.append(" " * col + sub[0])
        else:
            lines[-1] = sub[0]
        lines += sub[1:]
        used = len(lines[-1]) + (col if len(lines) == 1 else 0)
    return lines


def rule(name: str, body: dict, scanner: set[str]) -> str:
    head = f"{printed(name)} ::= "
    f = form(body, scanner)
    one = head + one_line(f)
    if len(one) <= WIDTH:
        return one
    # one alternative per line, each `|` under the `=`
    out = head + "\n".join(layout(f, len(head), 0))
    long_head = f[0] != "alt" and len(head) > WIDTH // 3
    # a long token needs the columns the name takes
    if long_head or max(map(len, out.split("\n"))) > WIDTH:
        return head.rstrip() + "\n    " + "\n".join(layout(f, 4, 0))
    return out


def wrap_comment(text: str) -> list[str]:
    return textwrap.wrap(text, WIDTH, initial_indent="// ", subsequent_indent="// ",
                         break_long_words=False, break_on_hyphens=False)


def header(g: dict, scanner: set[str]) -> str:
    extras = [one_line(form(e, scanner)) for e in g.get("extras", [])]
    lines = [
        "// Kairo grammar, W3C-style EBNF.",
        "//",
        *wrap_comment("Generated by Scripts/gen_grammar_ebnf.py from grammar.js in "
                      "tree-sitter-kairo/ of the kairo-lsp repository. Do not edit: change "
                      "grammar.js, run `tree-sitter generate`, then rerun the script."),
        "//",
        *wrap_comment("The parser in Compiler/Parser/ is the authority for syntax (see "
                      "Compiler/Spec/Parsing.md), and the language reference for meaning. "
                      "Where this grammar and the parser disagree, the parser wins."),
        "//",
        *wrap_comment("Notation: `::=` defines, `|` separates alternatives, `?` `*` `+` "
                      "are optional, zero-or-more and one-or-more, `( )` groups, quoted text "
                      "is literal, /.../ is a regular expression over characters."),
        "//",
        *wrap_comment("Not expressed here: operator precedence and associativity, the "
                      "positions where a line break ends a statement, what the compiler refuses by "
                      "position or meaning (a free function named `test`, an open range as an "
                      f"operand), and the choice between the {len(g.get('conflicts', []))} declared "
                      "ambiguities."),
        *wrap_comment(f"The start symbol is `{printed(next(iter(g['rules'])))}`. Keywords are "
                      f"lexed as the word token `{printed(g.get('word', 'identifier'))}`, and a reserved "
                      "one is never a name."),
    ]
    if extras:
        lines.append("//")
        lines += wrap_comment("Allowed between any two tokens: " + ", ".join(extras) + ".")
    return "\n".join(lines) + "\n"


def generate(src: Path) -> str:
    g = json.loads(src.read_text(encoding="utf-8"))
    scanner = {e["name"] for e in g.get("externals", []) if "name" in e}
    g["rules"] = {n: r for n, r in g["rules"].items() if not n.startswith(TOOLCHAIN)}
    names = [printed(n) for n in g["rules"]]
    # a token between any two others, a comment, is named only by the extras
    used = json.dumps([g["rules"], g.get("extras", [])])
    extra = [(n, text) for token, (n, text) in SCANNER_RULES.items()
             if token in scanner and token not in g["rules"] and f'"{token}"' in used]
    clashes = sorted({n for n in names if names.count(n) > 1} | ({n for n, _ in extra} & set(names)))
    if clashes:
        raise SystemExit("gen_grammar_ebnf: two rules print as " + ", ".join(clashes))
    body = [rule(name, r, scanner) for name, r in g["rules"].items()]
    body += [f"{n} ::= {text}" for n, text in extra]
    return header(g, scanner) + "\n" + "\n\n".join(body) + "\n"


def docs_copy(text: str) -> str:
    """The rules of `text` under a header that names this script: what the docs pages show."""
    body = "\n".join(line for line in text.split("\n") if not line.startswith("//"))
    head = "// Generated by Scripts/gen_grammar_ebnf.py --docs from the grammar of the compiler. Do not edit.\n"
    return head + "\n" + body.strip("\n") + "\n"


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--check", action="store_true", help="exit 1 if --ebnf is out of date")
    ap.add_argument("--grammar", type=Path, default=SRC, help="tree-sitter's src/grammar.json")
    ap.add_argument("--docs", type=Path, help="write the docs' copy of --ebnf here, without its comments")
    ap.add_argument("--ebnf", type=Path, default=OUT,
                    help="the grammar that --grammar writes and --docs copies")
    a = ap.parse_args()
    if a.docs:
        a.docs.write_text(docs_copy(a.ebnf.read_text(encoding="utf-8")), encoding="utf-8")
        print(f"wrote {a.docs}")
        return 0
    if not a.grammar.is_file():
        ap.error(f"no {a.grammar}: the grammar lives in https://github.com/kairolang/kairo-lsp; "
                 "run `tree-sitter generate` in its tree-sitter-kairo/ and pass --grammar <that>/src/grammar.json")
    text = generate(a.grammar)
    if a.check:
        ok = a.ebnf.exists() and a.ebnf.read_text(encoding="utf-8") == text
        print(f"{a.ebnf}: {'up to date' if ok else 'OUT OF DATE'}")
        return 0 if ok else 1
    a.ebnf.write_text(text, encoding="utf-8")
    print(f"wrote {a.ebnf} ({text.count(chr(10))} lines, from {a.grammar})")
    return 0


if __name__ == "__main__":
    sys.exit(main())
