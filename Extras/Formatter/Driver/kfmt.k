/// --- The Kairo Project --------------- Extras/Formatter/Driver/kfmt.k --- ///
///
///   kfmt: the Kairo formatter's driver. Format.k prints; this file decides
///   whether what it printed may replace the file.
///
///   Nothing is written (and `--check` reports the file as refused) unless
///   the output passes every check of README 1.1-1.5 and 16.3-16.4:
///
///     1. it parses, with no syntax error (1.1);
///     2. it re-lexes to the same code tokens, modulo what the rules may
///        change: `;` (13.1), a `,` before a closer (4.2), the order and
///        brace form of imports, compared as a multiset (5.1-5.4), and,
///        under `--normalize-parens`, parentheses (9.5);
///     3. it has the same comments in the same order (1.3), a comment that
///        travels with its import (5.4) compared with that import;
///     4. it parses to the same tree: every top-level item dumped by the
///        compiler's own AST printer, compared line for line (1.2, 16.3).
///        This is the check that catches a line break that changes parsing
///        (4.5) or a paren removal that changes the operator tree (9.5);
///     5. formatting it again changes nothing (1.4);
///     6. no line of code is indented less than the `{ }` blocks it is in,
///        unless the input already had such a line. Checks 2-4 compare
///        the output with the input's parse, so they pass a file the parser
///        misread; its layout is where that shows.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "Native/Log.hh"
ffi "c++" import "Native/Types.hh"
ffi "c" import "stdlib.h"
ffi "c" import "string.h"
ffi "c++" import "filesystem"
ffi "c++" import "llvm/Support/FileSystem.h"
ffi "c++" import "llvm/Support/InitLLVM.h"
ffi "c++" import "llvm/Support/TargetSelect.h"
ffi "c++" import "llvm/Support/raw_ostream.h"
ffi "c++" import "vector"

import API::EnvNames::EnvNames
import API::FS::LinkFS
import AST::Context::ASTContext::*
import AST::Context::TranslationUnit::*
import AST::Node::Base::*
import AST::Node::Program::*
import AST::Printer::PrintCore::*
import AST::Printer::Printers::*
import Diagnostic::Consumer::*
import Diagnostic::Severity::*
import DocIR::*
import Driver::CompilerGraph
import Driver::CompilerInstance::*
import Driver::TUStage::*
import Format::*
import Native::GlobalRecycler::GlobalRecycler
import Native::Locale::init_process_locale
import Options::*
import Renderer::*
import Resolution::ModulePath::*
import Support::Ascii::copy_strings
import Support::FileIO::AtomicFile::replace_file
import Support::FileIO::Path::*
import Support::NullAddr::is_null_addr
import Token::TokenKind::*
import Tooling::ParseAPI::*
import Tooling::ToolDiagnostics::*
import std
import std::c_char
import std::env
import std::io

pub enum FmtMode derives u8 {
    Check,  ///< list files that would change; exit 1 if any
    Write,  ///< rewrite them in place
    Stdout, ///< print the formatted file
}

/// One file through the preprocessor and parser alone.
pub struct Parsed {
    var fid:   u32               = u32::MAX
    var ctx:   *ASTContext?      = null
    var tu:    *TranslationUnit? = null
    var diags: [ToolDiag]
}

fn diag_line(const d: ToolDiag) -> string {
    var head: string = ""
    if d.has_loc {
        head = f"{d.file}:{d.line}:{d.column}: "
    }

    if d.code.is_empty() {
        return f"{head}{d.message}"
    }

    return f"{head}{d.code}: {d.message}"
}

fn is_error(const d: ToolDiag) -> bool {
    return d.severity == DiagSeverity::Error || d.severity == DiagSeverity::Fatal
}

/// `fid` through the preprocessor and parser alone: no dependency scan, no
/// import graph. Imports stay unresolved, which formatting never needs, and a
/// module whose files import each other (builtin) formats file by file.
fn parse_fid(ci: *CompilerInstance, fid: u32) -> Parsed {
    var u = Parsed{}
    u.fid = fid

    var *collector = @create ToolDiagConsumer(ci->sm())
    var saved      = ci->diag()->take_consumers()
    ci->diag()->add_consumer(collector)
    finally {
        ci->diag()->restore_consumers(saved)
        @destroy collector
    }

    if unwrap!(ci->pp())->preprocess_one(fid, ModulePath()) {
        u.ctx = ci->global_scope()->get_context(fid)
        if u.ctx != &null {
            ci->parse_one(fid)
            u.ctx->diag_sink.drain_into(ci->diag(), u.ctx->sm)
            u.tu = u.ctx->tu
        }
    }

    u.diags = std::move(collector->diags)
    return u
}

/// Syntax errors (and fatals) in `u`, printed to stderr when `show`; 0
/// when clean. An import that does not resolve from here says nothing
/// about the text.
fn syntax_errors(const u: Parsed, show: bool) -> u32 {
    var bad: u32 = 0
    for var i: usize = 0; i < u.diags.size(); ++i {
        var *d = &u.diags[i]
        if !is_error(*d) {
            continue
        }

        if d->severity == DiagSeverity::Fatal
            || d->code.size() > 0 && d->code.data()[0] == ('S' as u8) {
            if show {
                io::eprintln(f"  {diag_line(*d)}")
            }

            bad += 1
        }
    }

    return bad
}

/// The tree of `u` as the compiler's printer dumps it (no source
/// locations), comment annotations dropped: rule 12.4 may move a comment to
/// another line, which can change the node it annotates without changing
/// the code. Comments are compared on their own (check 3).
fn tree_dump(const u: Parsed) -> string {
    var opts = PrintOptions{}
    opts.style = PrintStyle::Debug
    opts.color = false

    var out:  string = ""
    var *prog        = unwrap!(unwrap!(u.tu)->program)
    for var i: usize = 0; i < prog->items.size(); ++i {
        var *item = prog->items.get(i)
        if is_null_addr(item) {
            continue
        }

        var s: string = ""
        match item->get_kind() {
            case TopLevelKind::Decl {
                s = DeclPrinter::print(item->as_decl(), unwrap!(u.ctx), opts)
            } case TopLevelKind::Stmt {
                s = StmtPrinter::print(item->as_stmt(), unwrap!(u.ctx), opts)
            } case TopLevelKind::Expr {
                s = ExprPrinter::print(item->as_expr(), unwrap!(u.ctx), opts)
            }
        }

        out += s
        out += "\n"
    }

    // drop the comment-annotation rows
    var kept: string = ""
    var a:    usize  = 0
    while a < out.size() {
        var b = a
        while b < out.size() && out.data()[b] != ('\n' as u8) {
            b += 1
        }

        var row = out[a..b].copy()
        var drop = find_str(row, "doc-comment") < row.size()
            || find_str(row, "line-comment") < row.size()
            || find_str(row, "block-comment") < row.size()
            || find_str(row, "<annotation>") < row.size()
        if !drop {
            kept += row
            kept += "\n"
        }

        a = b + 1
    }

    return kept
}

/// What checks 2, 3 and 6 compare, read from one lexed file.
pub struct Sig {
    var code:   [string]     ///< code tokens, in order
    var code_l: [usize]      ///< the line of each entry of `code`
    var ragged: usize    = 0 ///< the first code line indented less than its `{ }` depth; 0: none
    var cmts:   [string]     ///< comments not travelling with an import, in order
    var imps:   [string]     ///< Kairo imports + their comments, sorted (a multiset)
    var ffis:   [string]     ///< ffi imports + their comments, in order
}

/// Comment tokens that travel with import `im` (5.4): the own-line ones
/// directly above it, and one trailing its last line. Marked in `used`.
fn import_comments(f: *Formatter, const im: ImportInfo, used: *[u8]) -> string {
    var s: string = ""
    // above: walk back over whitespace / newlines; a comment ending on the
    // line just above, which starts its own line, is part of the import
    var i    = f->_lb(im.start)
    var line = f->_line(im.start)
    while i > 0 {
        var j = i
        while j > 0 {
            var k = f->toks[j - 1].kind
            if k != TokenKind::TkWhitespace && k != TokenKind::TkNewLine {
                break
            }

            j -= 1
        }

        if j == 0 || f->toks[j - 1].kind != TokenKind::AtComment {
            break
        }

        var c = f->toks[j - 1]
        if f->_line(c.end - 1) + 1 != line || f->in_header(f->_line(c.end - 1)) {
            break
        }

        // own line: nothing but whitespace before it on its line
        var p   = j - 1
        var own = true
        while p > 0 {
            var k = f->toks[p - 1].kind
            if k == TokenKind::TkWhitespace {
                p -= 1
                continue
            }

            own = k == TokenKind::TkNewLine
            break
        }

        if !own {
            break
        }

        s              = f->_trimmed(c.start, c.end) + "\n" + s
        (*used)[j - 1] = 1
        line           = f->_line(c.start)
        i              = j - 1
    }

    // trailing
    var t = f->_lb(im.end)
    while t < f->toks.size() && f->toks[t].kind == TokenKind::TkWhitespace {
        t += 1
    }

    if t < f->toks.size()
        && f->toks[t].kind == TokenKind::AtComment
        && f->_line(f->toks[t].start) == f->_line(im.end - 1) {
        s += "|" + f->_trimmed(f->toks[t].start, f->toks[t].end)
        (*used)[t] = 1
    }

    return s
}

/// Kairo import `im` as a set of `path::item` names, in a canonical order:
/// `import a::{x, y}`, `import a::{y, x}` and, for one name, the 5.1 forms
/// all read the same.
fn import_names(const im: ImportInfo) -> string {
    var s:  string   = im.vis.copy() + "|" + im.anchor + "|"
    var xs: [string]
    if im.braced {
        for var i: usize = 0; i < im.items.size(); ++i {
            xs.push(im.path.copy() + "::" + im.items[i])
        }
    } else if im.star {
        xs.push(im.path.copy() + "::*")
    } else if im.alias.size() > 0 {
        xs.push(im.path.copy() + " as " + im.alias)
    } else {
        xs.push(im.path.copy())
    }

    sort_strings(&xs)
    for var i: usize = 0; i < xs.size(); ++i {
        s += xs[i].copy() + ","
    }

    return s
}

/// Columns of the blanks in `s`: a space is one, a tab tab_cols (2.3).
fn blank_cols(const s: string, set: Settings) -> usize {
    var cols: usize = 0
    for var k: usize = 0; k < s.size(); ++k {
        cols += if s.data()[k] == ('\t' as u8) => tab_cols(set) as usize else => 1
    }

    return cols
}

fn signature(f: *Formatter, set: Settings) -> Sig {
    var g = Sig{}
    var n = f->toks.size()
    // u8, not bool: a vector of bool hands out proxies, not bools
    var used:   [u8]
    var in_imp: [u8]
    for var i: usize = 0; i < n; ++i {
        used.push(0)
        in_imp.push(0)
    }

    for var x: usize = 0; x < f->imps.size(); ++x {
        var *im = &f->imps[x]
        // not understood: not restyled or moved, so compared as code
        if im->raw {
            continue
        }

        for var i = f->_lb(im->start); i < n && f->toks[i].start < im->end; ++i {
            in_imp[i] = 1
        }

        var cm = import_comments(f, *im, &used)
        if im->is_ffi {
            var t: string = ""
            for var i = f->_lb(im->start); i < n && f->toks[i].start < im->core; ++i {
                if Formatter::trivia(f->toks[i].kind) {
                    continue
                }

                t += f->tok_text(i) + " "
            }

            g.ffis.push(t.copy() + "#" + cm)
        } else {
            g.imps.push(import_names(*im) + "#" + cm)
        }
    }

    sort_strings(&g.imps)

    var have      = false
    var prev: u32 = 0
    // the indentation check (verify's check 6)
    var fresh         = true
    var indent: usize = 0
    var depth:  usize = 0
    for var i: usize = 0; i < n; ++i {
        var t = f->toks[i]
        if have && in_imp[i] == 0 {
            // non-blank text the lexer left between two tokens (a chained
            // string segment) is code too
            var gtxt = f->_trimmed(prev, t.start)
            if gtxt.size() > 0 {
                g.code.push("\x01" + squeeze(gtxt.copy()))
                g.code_l.push(f->_line(prev))
            }
        }

        prev = t.end
        have = true

        if t.kind == TokenKind::TkNewLine {
            // the token may carry the next line's indentation after its `\n`
            var nl  = f->tok_text(i)
            var cut = nl.size()
            while cut > 0 && nl.data()[cut - 1] != ('\n' as u8) {
                cut -= 1
            }

            fresh  = true
            indent = blank_cols(nl[cut..].copy(), set)
            continue
        }

        if t.kind == TokenKind::TkWhitespace {
            if fresh {
                indent += blank_cols(f->tok_text(i), set)
            }

            continue
        }

        if t.kind == TokenKind::AtComment {
            fresh = false
            if used[i] == 0 {
                g.cmts.push(f->_trimmed(t.start, t.end))
            }

            continue
        }

        // a code token that starts a line: a level per open `{`, one fewer
        // on a line that starts with the `}`. Columns as the renderer counts
        // them, so a tab-indented input is measured, not taken as ragged.
        // Comments are skipped: a doc block may sit anywhere.
        if t.kind == TokenKind::OpRBrace && depth > 0 {
            depth -= 1
        }

        if fresh && g.ragged == 0 && indent < depth * (indent_cols(set) as usize) {
            g.ragged = f->_line(t.start)
        }

        fresh = false
        if t.kind == TokenKind::OpLBrace {
            depth += 1
        }

        if in_imp[i] != 0 {
            continue
        }

        if t.kind == TokenKind::OpSemicolon {
            continue
        }

        if t.kind == TokenKind::OpComma {
            // a trailing comma: the next code token closes the list
            var k = f->_kind_at(f->_sig_after(t.end))
            if k == TokenKind::OpRParen || k == TokenKind::OpRSquare || k == TokenKind::OpRBrace {
                continue
            }
        }

        if set.normalize_parens
            && (t.kind == TokenKind::OpLParen || t.kind == TokenKind::OpRParen) {
            continue
        }

        g.code.push(f->tok_text(i))
        g.code_l.push(f->_line(t.start))
    }

    return g
}

/// `s` with each run of whitespace outside double quotes made one space:
/// the pieces of a chained string (`"a "\n    "b"`) are re-indented with
/// their statement, and only their text is the code.
fn squeeze(const s: string) -> string {
    var out: string = ""
    var q           = false
    var sp          = false
    var i:   usize  = 0
    var run: usize  = 0     // start of the bytes of s not yet copied to out
    while i < s.size() {
        var c = s.data()[i]
        if q {
            if c == ('\\' as u8) && i + 1 < s.size() {
                i += 2
                continue
            }

            if c == ('"' as u8) {
                q = false
            }

            i += 1
            continue
        }

        if c == (' ' as u8) || c == ('\t' as u8) || c == ('\n' as u8) || c == ('\r' as u8) {
            out += s[run..i]
            sp = true
            i += 1
            run = i
            continue
        }

        if sp && out.size() > 0 {
            out.push(' ')
        }

        sp = false
        if c == ('"' as u8) {
            q = true
        }

        i += 1
    }

    out += s[run..]
    return out
}

/// `al` / `bl`: the line of each entry of `a` / `b`, or empty.
fn same_list(const a:    [string],
             const b:    [string],
             const al:   [usize],
             const bl:   [usize],
             const what: string,
             why:        *string) -> bool {
    var n        = if a.size() < b.size() => a.size() else => b.size()
    var i: usize = 0
    while i < n && a[i] == b[i] {
        i += 1
    }

    if i == n && a.size() == b.size() {
        return true
    }

    // the entries before it: `f` became `f` alone does not say where
    var ctx: string = ""
    var k           = if i > 4 => i - 4 else => 0
    while k < i {
        ctx += a[k].copy() + " "
        k += 1
    }

    if i < n {
        *why = f"{what} differ at #{i} (after `{ctx}`): `{a[i]}` became `{b[i]}`"
        if i < al.size() && i < bl.size() {
            *why += f", input line {al[i]}, output line {bl[i]}"
        }
    } else if i < a.size() {
        *why = f"{what}: {a.size()} became {b.size()}, from #{i} (after `{ctx}`): `{a[i]}` dropped"
        if i < al.size() {
            *why += f", input line {al[i]}"
        }
    } else {
        *why = f"{what}: {a.size()} became {b.size()}, from #{i} (after `{ctx}`): `{b[i]}` added"
        if i < bl.size() {
            *why += f", output line {bl[i]}"
        }
    }

    return false
}

/// The first differing line of two dumps, for the refusal message.
fn first_diff(a: string, b: string) -> string {
    var i:    usize = 0
    var line: usize = 1
    var ls:   usize = 0
    while i < a.size() && i < b.size() && a.data()[i] == b.data()[i] {
        if a.data()[i] == ('\n' as u8) {
            line += 1
            ls = i + 1
        }

        i += 1
    }

    var e = ls
    while e < a.size() && a.data()[e] != ('\n' as u8) {
        e += 1
    }

    return f"dump line {line}: `{a[ls..e].copy()}`"
}

/// Checks 1-6 on `out`, the formatting of a file whose signature and tree
/// dump are `a` and `ta` (taken before the file was released: the output
/// is parsed in the same instance, and a file that declares a `module` would
/// otherwise meet its own macros twice). `why` gets the first failure.
fn verify(ci:             *CompilerInstance,
          const name:     string,
          const a:        Sig,
          const ta:       string,
          const file_dir: string,
          const roots:    [string],
          const out:      string,
          set:            Settings,
          buf:            *string,
          why:            *string) -> bool {
    // the source manager keeps the pointer, not the bytes: `buf` belongs
    // to the caller and outlives the virtual file
    *buf = string::from_bytes_unchecked(out.data(), out.size())
    var vfid = ci->sm()->load_virtual(
        Path(name.copy() + ".kfmt-check.k", false),
        unsafe (buf->data() as kairo::std::ConstPtr<u8>),
        buf->size(),
    )

    if vfid == u32::MAX {
        *why = "the output could not be loaded"
        return false
    }

    // 1. it parses
    var v = parse_fid(ci, vfid)
    if syntax_errors(v, false) > 0 || v.tu == &null || v.tu->program == &null {
        syntax_errors(v, true)
        *why = "the output does not parse"
        return false
    }

    var f2 = Formatter(unwrap!(v.ctx), ci, vfid, set)
    f2.file_dir = file_dir.copy()
    f2.roots    = roots.copy()
    if !f2.prepare() {
        *why = "the output does not lex"
        return false
    }

    // 2, 3. the same code, comments and imports
    var b                 = signature(&f2, set)
    var no_lines: [usize]
    if !same_list(a.code, b.code, a.code_l, b.code_l, "code tokens", why) {
        return false
    }

    if !same_list(a.cmts, b.cmts, no_lines, no_lines, "comments", why) {
        return false
    }

    if !same_list(a.imps, b.imps, no_lines, no_lines, "imports", why) {
        return false
    }

    if !same_list(a.ffis, b.ffis, no_lines, no_lines, "ffi imports", why) {
        return false
    }

    // 6. the layout shows the nesting: a line indented less than its block
    // reads as outside it. Same tokens and same tree pass a file the parser
    // itself misread; this is what such a file looks like. Only for an input
    // that kept the rule, or a hand-dedented input could never be formatted.
    if a.ragged == 0 && b.ragged != 0 {
        *why = f"output line {b.ragged} is indented less than the blocks it is in"
        return false
    }

    // 4. the same tree
    var tb = tree_dump(v)
    if ta != tb {
        *why = f"the tree changed ({first_diff(ta.copy(), tb.copy())})"
        return false
    }

    // 5. idempotent
    var again = f2.run(unwrap!(v.tu->program))
    if again != out {
        *why = "not idempotent: formatting the output changes it again"
        var d = env_text(getenv(r"KFMT_REFUSED_DIR"))
        if d.size() > 0 {
            Path::write_file(
                Path::join_str(d, Path::filename_of(name) + ".kfmt-again"),
                again,
            )
        }

        return false
    }

    return true
}

/// The text of a `getenv` result; "" when the variable is unset.
fn env_text(p: unsafe *c_char) -> string {
    if p == &null {
        return ""
    }

    return string::from_bytes_unchecked(
        unsafe ((p as unsafe *const u8) as *const u8),
        strlen(p),
    )
}

/// `s` as a decimal number; -1 when it is empty, holds a non-digit or has
/// more than 9 digits (so the value always fits).
fn digits_value(const s: string) -> i64 {
    if s.size() == 0 || s.size() > 9 {
        return -1
    }

    var v: i64 = 0
    for var k: usize = 0; k < s.size(); ++k {
        var c = s.data()[k]
        if c < ('0' as u8) || c > ('9' as u8) {
            return -1
        }

        v = v * 10 + ((c - ('0' as u8)) as i64)
    }

    return v
}

/// `s` with the blanks at the start of line `line` (1-based) removed; `s`
/// when it has fewer lines.
fn dedent_line(const s: string, line: usize) -> string {
    var i: usize = 0
    var l: usize = 1
    while l < line && i < s.size() {
        if s.data()[i] == ('\n' as u8) {
            l += 1
        }

        i += 1
    }

    if l < line {
        return s.copy()
    }

    var e = i
    while e < s.size() && (s.data()[e] == (' ' as u8) || s.data()[e] == ('\t' as u8)) {
        e += 1
    }

    return s[0..i].copy() + s[e..].copy()
}

/// 0 unchanged, 1 changed (reformatted, or would be), 2 refused or failed.
/// `at` is the file `name` stands for, where its imports are looked for.
fn format_one_file(ci:          *CompilerInstance,
                   const name:  string,
                   const at:    string,
                   mode:        FmtMode,
                   set:         Settings,
                   const roots: [string]) -> i32 {
    // the checked output's bytes: declared before the release below so they
    // outlive the virtual file that points at them
    var buf: string
    finally {
        // Per-file release: nothing is held across files.
        release_all(ci, TUStage::Lexing)
        ci->diag()->clear_retained()
    }

    var fid = load(ci, Path(name))
    if fid == u32::MAX {
        io::eprintln(f"kfmt: {name}: cannot read")
        return 2
    }

    var u = parse_fid(ci, fid)
    if syntax_errors(u, true) > 0 {
        io::eprintln(f"kfmt: {name}: syntax errors, not formatting")
        return 2
    }

    if u.tu == &null || u.tu->program == &null {
        io::eprintln(f"kfmt: {name}: no translation unit")
        return 2
    }

    var fmt = Formatter(unwrap!(u.ctx), ci, fid, set)
    fmt.file_dir = Path::parent_of(Path::absolute_if_exists(at.copy()))
    fmt.roots    = roots.copy()
    if !fmt.prepare() {
        io::eprintln(f"kfmt: {name}: could not lex")
        return 2
    }

    var out  = fmt.run(unwrap!(u.tu->program))
    var orig = fmt.source()
    // A test hook, not a knob: $KFMT_DEDENT_LINE=N strips the indentation of
    // output line N, the one way a test reaches check 6 without a layout bug.
    var dl = digits_value(env_text(getenv(r"KFMT_DEDENT_LINE")))
    if dl > 0 {
        out = dedent_line(out, dl as usize)
    }

    if out == orig {
        if mode == FmtMode::Stdout {
            io::print(out)
        }

        return 0
    }

    var sig = signature(&fmt, set)
    var ta  = tree_dump(u)
    release_all(ci, TUStage::Lexing)

    var why: string = ""
    if !verify(ci, name, sig, ta, fmt.file_dir, roots, out, set, &buf, &why) {
        io::eprintln(f"kfmt: {name}: refused, {why}; left unchanged")
        // A developer aid, not a knob: $KFMT_REFUSED_DIR gets the refused
        // output, so a kfmt bug can be read off a diff. Its own suffix, so
        // pointing the variable at a source directory overwrites nothing.
        var d = env_text(getenv(r"KFMT_REFUSED_DIR"))
        if d.size() > 0 {
            Path::write_file(
                Path::join_str(d, Path::filename_of(name) + ".kfmt-refused"),
                out,
            )
        }

        return 2
    }

    match mode {
        case FmtMode::Stdout {
            io::print(out)
        } case FmtMode::Check {
            io::println(name)
        } case FmtMode::Write {
            // an editor may have saved the file since it was loaded; one that
            // holds `out` was named twice
            var now: string
            if !LinkFS::read(name, &now) || now != orig && now != out {
                io::eprintln(
                    f"kfmt: {name}: changed while it was being formatted; left unchanged",
                )

                return 2
            }

            if now != out && !replace_file(name, out, &why) {
                io::eprintln(f"kfmt: {name}: cannot write: {why}")
                return 2
            }
        }
    }

    return 1
}

/// ### Returns
/// the InitLLVM guard; main destroys it before returning.
///
/// Kairo.k's init_runtime: see there for why the guard is returned
/// rather than kept in a static.
fn init_runtime(@inout argc: i32, @inout argv: unsafe *(unsafe *c_char)) -> unsafe *llvm::InitLLVM {
    var unsafe *init_llvm = @cxx::new llvm::InitLLVM(&argc, &argv)
    llvm::InitializeAllTargetInfos()
    llvm::InitializeAllTargets()
    llvm::InitializeAllTargetMCs()
    llvm::InitializeAllAsmParsers()
    llvm::InitializeAllAsmPrinters()

    llvm::setBugReportMsg(
        "PLEASE submit a bug report to https://github.com/kairolang/kairo/issues and include the crash backtrace.\n",
    )

    init_process_locale()

    return init_llvm
}

fn usage() {
    io::eprintln(
        "Usage: kfmt [--check | --write | --stdout] [--no-align] [--indent=spaces|tabs] [--tab-size=N]",
    )

    io::eprintln(
        "            [--normalize-parens] [--call-width=N] <file.k | dir>... [kairo flags ...]",
    )
}

/// The value of `--name=value` in `arg`, or "" when `arg` is not that flag.
fn flag_value(const arg: string, const name: string) -> string {
    var p = name.copy() + "="
    if arg.size() <= p.size() || !arg.starts_with(p) {
        return ""
    }

    return arg[p.size()..].copy()
}

pub fn main(argc: i32, argv: unsafe *(unsafe *c_char)) -> i32 {
    if argc < 2 {
        usage()
        return 1
    }

    kairo::Logger::init(kairo::Logger::Level::Warn)
    var unsafe *llvm_init = init_runtime(&argc, &argv)

    finally {
        kairo::Logger::shutdown()
        GlobalRecycler::shutdown_allocator_runtime()
        @cxx::delete llvm_init
    }

    // kfmt's own flags come out of argv before the rest reaches kairo's parser
    var mode               = FmtMode::Check
    var set                = Settings{}
    var tab_size_given     = false
    var n:             i32 = 1
    for var i: i32 = 1; i < argc; ++i {
        var a = string::from_bytes_unchecked(
            unsafe ((argv[i] as unsafe *const u8) as *const u8),
            strlen(argv[i]),
        )

        if a == "--write" {
            mode = FmtMode::Write
            continue
        }

        if a == "--check" {
            mode = FmtMode::Check
            continue
        }

        if a == "--stdout" {
            mode = FmtMode::Stdout
            continue
        }

        if a == "--no-align" {
            set.align = false
            continue
        }

        if a == "--normalize-parens" {
            set.normalize_parens = true
            continue
        }

        if a == "--help" || a == "-h" {
            usage()
            return 0
        }

        var ind = flag_value(a, "--indent")
        if ind.size() > 0 {
            if ind == "tabs" {
                set.use_tabs = true
            } else if ind == "spaces" {
                set.use_tabs = false
            } else {
                io::eprintln(
                    f"kfmt: --indent takes spaces or tabs, not '{ind}\x27",
                )

                return 1
            }

            continue
        }

        var ts = flag_value(a, "--tab-size")
        if ts.size() > 0 {
            var v = digits_value(ts)
            if ts.size() > 2 || v < 1 || v > 16 {
                io::eprintln(
                    f"kfmt: --tab-size takes a number from 1 to 16, not '{ts}\x27",
                )

                return 1
            }

            set.tab_size   = v as i32
            tab_size_given = true
            continue
        }

        // 2.8: the compiler tree's pass uses 100 (the full line width)
        var cw = flag_value(a, "--call-width")
        if cw.size() > 0 {
            var v = digits_value(cw)
            if cw.size() > 3 || v < 40 || v > (line_width() as i64) {
                io::eprintln(
                    f"kfmt: --call-width takes a number from 40 to {line_width()}, not '{cw}'",
                )

                return 1
            }

            set.call_width = v as i32
            continue
        }

        argv[n] = argv[i]
        n += 1
    }

    // 2.4: one level is 4 spaces, or 1 tab
    if set.use_tabs && !tab_size_given {
        set.tab_size = 1
    }

    // One instance for the whole walk.
    var *ci = @create CompilerInstance(n, argv)
    finally {
        @destroy ci
    }

    if !ci->args_ok() {
        return 1
    }

    var inputs = copy_strings(ci->invocation()->input_files)
    if inputs.is_empty() {
        io::eprintln("kfmt: no input path")
        return 1
    }

    // kals formats a copy of an editor's buffer and names the file the copy
    // stands for: what lies around that file decides what an import means,
    // and the build's directories arrive as -I. The directory kals was
    // started in says nothing about them, so the copy's own stands in for it.
    var stands_for = LinkFS::env(EnvNames::kfmt_source_path())
    if mode != FmtMode::Stdout
        || inputs.size() != 1
        || Path::extension_of(inputs[0].copy()) != ".k" {
        stands_for = ""
    } else if !stands_for.is_empty() {
        var scratch = Path::parent_of(
            Path::absolute_if_exists(inputs[0].copy()),
        )

        llvm::sys::fs::set_current_path(llvm::Twine(kairo::sref(scratch)))
    }

    ci->initialize(Path::cwd())
    unwrap!(ci->imp())->ignore_pins() // formatting needs no import

    // the -I directories, for the 5.1 module-collision test
    var roots: [string]
    for *r in ci->invocation()->include_dirs {
        roots.push(r->copy())
    }

    // every .k file named, or under a named directory; sorted so runs agree
    var files:     [string]
    var bad_paths: usize    = 0
    for var x: usize = 0; x < inputs.size(); ++x {
        var target_path = inputs[x].copy()
        var path = cxx::std::filesystem::path(kairo::sref(target_path).str())
        if !cxx::std::filesystem::exists(path) {
            io::eprintln(f"kfmt: path does not exist: {target_path}")
            bad_paths += 1
            continue
        }

        if cxx::std::filesystem::is_directory(path) {
            var found: [string]
            for entry in cxx::std::filesystem::recursive_directory_iterator(path) {
                if !entry.is_regular_file() {
                    continue
                }

                var ext_text = entry.path().extension().generic_string()
                var ext      = string(ext_text.c_str())
                if ext != ".k" {
                    continue
                }

                var path_text = entry.path().generic_string()
                found.push(string(path_text.c_str()))
            }

            sort_strings(&found)
            files.append(found)
        } else {
            if Path::extension_of(target_path) != ".k" {
                io::eprintln(f"kfmt: not a .k file: {target_path}")
                bad_paths += 1
                continue
            }

            files.push(target_path)
        }
    }

    var changed: usize = 0
    var failed:  usize = 0
    for var i: usize = 0; i < files.size(); ++i {
        var at = if (stands_for.is_empty()) => files[i].copy() else => stands_for.copy()
        var r = format_one_file(ci, files[i], at, mode, set, roots)
        if r == 1 {
            changed += 1
        }

        if r == 2 {
            failed += 1
        }
    }

    if mode != FmtMode::Stdout {
        var what = if mode == FmtMode::Write => "reformatted" else => "would change"
        io::eprintln(
            f"kfmt: {files.size()} file(s): {changed} {what}, {failed} refused",
        )
    }

    if failed > 0 || bad_paths > 0 {
        return 1
    }

    if mode == FmtMode::Check && changed > 0 {
        return 1
    }

    return 0
}
