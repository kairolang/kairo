/// --- The Kairo Project ------------------- Analyzer/Index/LiteralHovers.k --- ///
///
///   Hover text of literals (type and value) and of eval and const bindings
///   (the value the compiler folded).
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///


ffi "c++" import "Native/Types.hh"
ffi "c++" import "vector"

import AST::Node::Base::{
    Decl,
    Expr,
}
import AST::Node::Casting::{
    cast,
    isa,
}
import AST::Node::Declarations
import AST::Node::PrimaryExpressions::{
    BooleanLiteralExpr,
    CharacterLiteralExpr,
    FloatingLiteralExpr,
    IntegerLiteralExpr,
    NullLiteralExpr,
    StringLiteralExpr,
}
import Index::Hovers::*
import Index::Indexer::*
import Index::Inlays::*
import Index::Refs::*
import Index::Snapshot::*
import Lexer::Immediate::{
    Immediate,
    string_chain_bytes,
}
import Location::SourceRange::SourceRange
import Sema::Check::ConstEval::ConstEval
import Sema::Lower::FString::FStringLowering
import Token::TokenKind::TokenKind

/// How much of a decoded string or byte string a hover shows.
const LIT_SHOW_BYTES: usize = 120

/// `v` written in `base` (2, 10 or 16), no prefix, upper-case hex digits.
fn lit_digits(v: u64, base: u64) -> string {
    if v == 0 {
        return "0"
    }

    var ds:  [u8]
    var rest      = v
    while rest > 0 {
        var d = (rest % base) as u8
        if d < 10 {
            ds.push(0x30 + d)
        } else {
            ds.push(0x41 + (d - 10))
        }

        rest = rest / base
    }

    var out = ""
    for var i: usize = ds.size(); i > 0; --i {
        out.push(ds[i - 1])
    }

    return out
}

/// `s` with zeros in front up to `width` characters.
fn lit_pad(const s: string, width: usize) -> string {
    var out = ""
    for var i: usize = s.size(); i < width; ++i {
        out.push(0x30)
    }

    out += s
    return out
}

/// "1 byte", "2 bytes".
fn lit_count(n: usize, const noun: string) -> string {
    var out = f"{n} " + noun
    if n != 1 {
        out += "s"
    }

    return out
}

/// The code point of the UTF-8 sequence at the front of `b`, 0 when `b` is empty.
fn lit_first_cp(b: *const [u8]) -> u32 {
    var n = b->size()
    if n == 0 {
        return 0
    }

    var c0 = (*b)[0] as u32
    if (c0 < 0xC0) || (n < 2) {
        return c0
    }

    var c1 = ((*b)[1] as u32) & 0x3F
    if (c0 < 0xE0) || (n < 3) {
        return ((c0 & 0x1F) << 6) | c1
    }

    var c2 = ((*b)[2] as u32) & 0x3F
    if (c0 < 0xF0) || (n < 4) {
        return ((c0 & 0x0F) << 12) | (c1 << 6) | c2
    }

    var c3 = ((*b)[3] as u32) & 0x3F
    return ((c0 & 0x07) << 18) | (c1 << 12) | (c2 << 6) | c3
}

/// Code points in UTF-8 `b`: every byte that is not a continuation byte.
fn lit_chars(b: *const [u8]) -> usize {
    var n: usize = 0
    for var i: usize = 0; i < b->size(); ++i {
        if ((*b)[i] & 0xC0) != 0x80 {
            n += 1
        }
    }

    return n
}

/// The first `LIT_SHOW_BYTES` of `b`, cut at a character, with a control
/// character as its escape (`\n`, `\xNN`) so the line stays one line.
fn lit_shown(b: *const [u8]) -> string {
    var out = ""
    var n   = b->size()
    if n > LIT_SHOW_BYTES {
        n = LIT_SHOW_BYTES
        while (n > 0) && (((*b)[n] & 0xC0) == 0x80) {
            n -= 1
        }
    }

    for var i: usize = 0; i < n; ++i {
        var c = (*b)[i]
        if c == 0x0A {
            out += "\\n"
        } else if c == 0x09 {
            out += "\\t"
        } else if c == 0x0D {
            out += "\\r"
        } else if (c < 0x20) || (c == 0x7F) {
            out += "\\x" + lit_pad(lit_digits(c as u64, 16), 2)
        } else if c < 0x80 {
            out.push(c)
        } else {
            // push() takes a char: a UTF-8 byte goes in as itself.
            out += string::from_bytes_unchecked(const &(*b)[i], 1)
        }
    }

    if n < b->size() {
        out += f"  ... (the first {n} of {b->size()} bytes)"
    }

    return out
}

/// A fence longer than any run of backticks in `s`, so `s` cannot close it.
fn lit_fence(const s: string) -> string {
    var longest: usize = 0
    var run:     usize = 0
    for var i: usize = 0; i < s.size(); ++i {
        if s.data()[i] == 0x60 {
            run += 1
            if run > longest {
                longest = run
            }
        } else {
            run = 0
        }
    }

    var fence = "```"
    for var i: usize = 3; i <= longest; ++i {
        fence += "`"
    }

    return fence
}

/// An integer constant as the hover writes it: decimal, and for a
/// non-negative one hex and binary as well.
fn lit_int_text(neg: bool, mag: u64) -> string {
    var sign = ""
    if neg {
        sign = "-"
    }

    var out = "decimal " + sign + lit_digits(mag, 10)
    out += ", hex " + sign + "0x" + lit_digits(mag, 16)
    out += ", binary " + sign + "0b" + lit_digits(mag, 2)
    return out
}

extend IndexWalker {
    /// Records the hover `md` for the literal at `r` (one line of the
    /// indexed file), stored once however many literals say the same.
    fn lit_row_(self, r: SourceRange, const md: string) {
        var off = self.own_off_(r.start)
        var len = r.size() as u32
        if (off == u32::MAX) || (len == 0) {
            return
        }

        // The range starts at the quote: the prefix hovers as the literal too.
        var start = self.with_text_prefix_(off)
        len += off - start
        off = start

        // A hover range is one line: a literal across lines gets none.
        var *text = &self.files[0].text
        if (off as usize) + (len as usize) > text->size() {
            return
        }

        for var i: usize = off as usize; i < (off as usize) + (len as usize); ++i {
            if text->data()[i] == 0x0A {
                return
            }
        }

        var row = LitRow{}
        row.off = off
        row.len = len
        var hit = self.lit_hover_of_.get(md)
        if hit != null {
            row.hover = *hit
        } else {
            self.hovers.push(md.copy())
            row.hover                     = (self.hovers.size() - 1) as u32
            self.lit_hover_of_[md.copy()] = row.hover
        }

        self.lits.push(row)
    }

    /// The hover's code block: "(literal) `src`: `ty`".
    fn lit_head_(self, r: SourceRange, e: *Expr) -> string {
        var out = "```kairo\n(literal) " + self.source_text_(r)
        var ty  = self.type_str_(e->type_, self.ast_())
        if !ty.is_empty() {
            out += ": " + ty
        }

        out += "\n```"
        return out
    }

    /// A literal the compiler made (a limit such as `u64::MAX`), or one the
    /// parser could not finish, has no text of its own in the file to show.
    fn lit_made_(self, e: *Expr, pinned: bool) -> bool {
        return pinned || (e->is_poisoned())
    }

    fn int_literal_(self, n: *IntegerLiteralExpr) {
        if self.lit_made_(n, n->is_pinned())
            || (n->foreign != u32::MAX)
            || (n->token.kind == TokenKind::TkMacroExpand) {
            return
        }

        var md = self.lit_head_(n->range, n)
        var lo = n->get_value_lo()
        var hi = n->get_value_hi()
        if n->is_big() {
            md += "\n\nwider than 128 bits"
        } else if hi != 0 {
            // Past 64 bits: hex from both words, no decimal or binary.
            var hex = lit_digits(hi, 16) + lit_pad(lit_digits(lo, 16), 16)
            md += "\n\nhex 0x" + hex + " (wider than 64 bits)"
        } else {
            md += "\n\n" + lit_int_text(n->is_negative(), lo)
        }

        self.lit_row_(n->range, md)
    }

    fn float_literal_(self, n: *FloatingLiteralExpr) {
        if self.lit_made_(n, n->is_pinned()) || (n->token.kind == TokenKind::TkMacroExpand) {
            return
        }

        var md = self.lit_head_(n->range, n)
        var ty = self.type_str_(n->type_, self.ast_())
        if !n->is_big() {
            var v = n->get_value_ieee()
            if ty == "f64" {
                md += f"\n\nvalue {v}"
            } else if ty == "f32" {
                md += f"\n\nvalue {(v as f32)}"
            }
        }

        self.lit_row_(n->range, md)
    }

    fn bool_literal_(self, n: *BooleanLiteralExpr) {
        if self.lit_made_(n, false) {
            return
        }

        var md = self.lit_head_(n->range, n)
        if n->value {
            md += "\n\nvalue true"
        } else {
            md += "\n\nvalue false"
        }

        self.lit_row_(n->range, md)
    }

    fn null_literal_(self, n: *NullLiteralExpr) {
        if self.lit_made_(n, false) {
            return
        }

        var md = self.lit_head_(n->range, n)
        if n->is_ref {
            md += "\n\nthe null pointer"
        } else {
            md += "\n\nthe empty nullable"
        }

        self.lit_row_(n->range, md)
    }

    fn char_literal_(self, n: *CharacterLiteralExpr) {
        if self.lit_made_(n, false) || (n->token.kind == TokenKind::TkMacroExpand) {
            return
        }

        // The node's imm is never set (only the token carries the payload):
        // read the CharData the way IntegerLiteralExpr::create reads its own.
        var tbl = n->ctx->get_payload_table(n->token)
        if tbl == &null {
            return
        }

        var unsafe *d = unwrap!(tbl)->get<Immediate::CharData>(n->ctx->unwrap_token(n->token).imm)
        var out: [u8]
        var view      = self.sm->get_view(d->body)
        if !Immediate::decode_escapes(
            view.data(),
            view.size(),
            false,
            false,
            &out,
        ) {
            return
        }

        var cp = lit_first_cp(&out)
        var md = self.lit_head_(n->range, n)
        md += "\n\nU+" + lit_pad(lit_digits(cp as u64, 16), 4)
        var width = lit_count(out.size(), "byte")
        md += f", decimal {cp}, {width} in UTF-8"
        self.lit_row_(n->range, md)
    }

    fn string_literal_(self, n: *StringLiteralExpr) {
        if self.lit_made_(n, false)
            || (n->imm == &null)
            || (n->token.kind == TokenKind::TkMacroExpand) {
            return
        }

        var md = self.lit_head_(n->range, n)
        if n->is_format() {
            md += "\n\nformat string"
            // The size is what the lowering reserves: its own bound, so the
            // two cannot drift. Holes Sema did not type have no bound.
            if (self.sc != &null)
                && !n->is_poisoned()
                && (n->type_ != &null)
                && (n->parts.size() > 0)
                && (n->fmt_holes.size() == n->parts.size()) {
                var fl = FStringLowering(unwrap!(self.sc))
                md += ", size " + lit_count(fl.static_bound(n) as usize, "byte")
                for var i: usize = 0; i < n->fmt_holes.size(); ++i {
                    if fl.adds_len(n->fmt_holes.get(i)) {
                        md += " plus the length of each string hole"
                        break
                    }
                }
            }

            self.lit_row_(n->range, md)
            return
        }

        var *tbl = unwrap!(self.sc)->imm_table()
        if n->ctx != &null {
            tbl = unwrap!(n->ctx->get_payload_table(n->token))
        }

        var out: [u8]
        if !string_chain_bytes(tbl, self.sm, n->imm, &out) {
            return
        }

        if n->is_bytes() {
            md += "\n\nbyte string: a read-only view of " + lit_count(
                out.size(),
                "byte",
            )

            md += ", no terminator"
            var hex = ""
            for var i: usize = 0; (i < out.size()) && (i < 16); ++i {
                if i > 0 {
                    hex += " "
                }

                hex += lit_pad(lit_digits(out[i] as u64, 16), 2)
            }

            if out.size() > 16 {
                hex += " ..."
            }

            md += "\n\nbytes " + hex
            self.lit_row_(n->range, md)
            return
        }

        md += "\n\n" + lit_count(out.size(), "byte")
        md += ", " + lit_count(lit_chars(&out), "character")
        if n->is_raw() {
            md += "; the `r` prefix keeps backslashes as written"
        }

        if n->has_next() {
            md += "; adjacent literals joined into one"
        }

        // The decoded text, when it differs from what was written: escapes
        // resolved, a raw literal's own bytes need no second copy.
        var body = n->get_body_text()
        var seen = lit_shown(&out)
        if n->has_next() || (!n->is_raw() && (seen != body)) {
            var fence = lit_fence(seen)
            md += "\n\ndecoded:\n\n" + fence + "\n" + seen + "\n" + fence
        }

        self.lit_row_(n->range, md)
    }

    /// A list, tuple, set or map literal: its type, how many elements (or
    /// entries) it has, and for a list the element type.
    fn collection_literal_(self, e: *Expr, count: usize, const noun: string, first: *Expr?) {
        if self.lit_made_(e, false) {
            return
        }

        var ty = self.type_str_(e->type_, self.ast_())
        if ty.is_empty() {
            return
        }

        var md = "```kairo\n(literal) " + ty + "\n```"
        md += "\n\n" + lit_count(count, noun)
        var et = self.elem_type_(e->type_)
        if (et == &null) && (first != &null) {
            et = unwrap!(first)->type_
        }

        var es = self.type_str_(et, self.ast_())
        if (!es.is_empty()) && (es != ty) {
            md += " of `" + es + "`"
        }

        self.lit_row_(e->range, md)
    }

    /// What the compiler folded `d` to, as a hover paragraph: the value of
    /// an `eval` or `const` binding whose initializer is integer arithmetic
    /// over literals and other such bindings (the constant evaluator). Empty
    /// for any other initializer: a call, a float, a string, an aggregate is
    /// not folded before the backend runs.
    fn eval_value_(self, d: *Decl?) -> string {
        if (d == &null) || d->is_implicit {
            return ""
        }

        var init: *Expr? = null
        if isa<Declarations::VariableDecl>(d) {
            var *v = cast<Declarations::VariableDecl>(d)
            if v->is_eval() || v->is_const() {
                init = v->init
            }
        } else if isa<Declarations::FieldDecl>(d) {
            var *f = cast<Declarations::FieldDecl>(d)
            if f->is_eval() {
                init = f->init
            }
        }

        if (init == &null) || (self.sc == &null) {
            return ""
        }

        var c = ConstEval(unwrap!(self.sc)).eval_int(init)
        if (!c.ok) || c.overflow {
            return ""
        }

        return "value: " + lit_int_text(c.neg, c.mag)
    }
}
