/// --- The Kairo Project ---------------------------- Lexer/LineMarks.k --- ///
///
///   Reads a file's `@line` and `@file` directives.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import Diagnostic::Engine::DiagEngine
import Lexer::Immediate::{
    Immediate,
    ImmediateTable,
}
import Lexer::Lexer::Lexer
import Location::LineMark::{
    LineMark,
    LineMarkForm,
}
import Location::SourceManager::{
    FileID,
    SourceManager,
}
import Location::SourceRange::SourceRange
import Token::Token::Token
import Token::TokenKind::TokenKind

/// The largest N of `@line(N)`: the backend keeps a line in 31 bits.
pub fn max_line_mark() -> u64 {
    return 2147483647
}

/// The N of `@line(N)`, 0 when `t` is no positive integer literal in range.
priv fn line_value(imm: *ImmediateTable, t: Token) -> usize {
    if t.kind != TokenKind::LitInt {
        return 0
    }

    var unsafe *d = imm->get<Immediate::IntData>(t.imm)
    if d->big != &null || d->value_hi != 0 || d->value_lo > max_line_mark() {
        return 0
    }

    return d->value_lo as usize
}

/// The path of `@file("path")`, escapes decoded; "" when `t` is no plain
/// string literal or names nothing.
priv fn file_value(sm: *SourceManager, imm: *ImmediateTable, t: Token) -> string {
    if t.kind != TokenKind::LitString {
        return ""
    }

    var unsafe *d = imm->get<Immediate::StringData>(t.imm)
    if d->prefix_kind.bits != 0 || d->next != u32::MAX || !d->body.is_valid() {
        return ""
    }

    var view      = sm->get_view(d->body)
    var out: [u8]
    if !Immediate::decode_escapes(view.data(), view.size(), false, false, &out) {
        return ""
    }

    var s = ""
    for b in out {
        if b == 0 {
            return ""
        }

        s.push(b)
    }

    return s
}

/// Appends the directives of `fid` to `out`, in file order. Runs inside
/// SourceManager::line_mark, so it must not ask for a reported location or
/// take the load lock: the lex is quiet, and leaves the UTF-8 check and its
/// errors to the parse.
pub fn read_line_marks(sm: *SourceManager, fid: FileID, out: *[LineMark]) {
    var toks: [Token]
    var *diag         = @create DiagEngine()
    var *imm          = @create ImmediateTable()
    imm->initialize(sm)
    var *lx = @create Lexer(sm, &null, diag, imm)
    finally {
        @destroy lx
        @destroy imm
        diag->clear_retained()
        @destroy diag
    }

    if !lx->open(fid, true) {
        return
    }

    var t = Token()
    while lx->next(&t) {
        toks.push(t)
        if t.kind == TokenKind::TkEof {
            break
        }
    }

    lx->close()

    var buf? = sm->get_buffer(fid)
    if buf == null {
        return
    }

    var unsafe *p          = buf.data()
    var        size        = buf.size()
    var        base        = sm->get_loc(fid, 0).raw()
    var        line: usize = 1
    var        seen: usize = 0
    var        n           = toks.size()
    for var i: usize = 0; i + 1 < n; ++i {
        if toks[i].kind != TokenKind::OpAt
            || toks[i + 1].kind != TokenKind::LitIdentifier
            || toks[i + 1].range.start != toks[i].range.end {
            continue
        }

        var word    = sm->get_text(toks[i + 1].range)
        var is_line = word == "line"
        if !is_line && word != "file" {
            continue
        }

        var m = LineMark()
        m.at = toks[i].range.start.raw() - base
        while seen < (m.at as usize) {
            if p[seen] == ('\n' as u8) {
                line += 1
            }

            seen += 1
        }

        m.line = line
        m.next = line + 1
        if out->size() > 0 {
            var *prev = &(*out)[out->size() - 1]
            m.next = prev->next + (line - prev->line)
            m.path = prev->path.copy()
        }

        var end = m.at as usize
        while end < size && p[end] != ('\n' as u8) {
            end += 1
        }

        m.from = (if end < size => end + 1 else => size) as u32

        // `(` value `)`, then nothing but a comment on the line
        var after = i + 5
        if i + 4 >= n
            || toks[i + 2].kind != TokenKind::OpLParen
            || toks[i + 4].kind != TokenKind::OpRParen {
            m.form = LineMarkForm::BadValue
            after  = i + 2
        }

        while after < n && toks[after].kind == TokenKind::AtComment {
            after += 1
        }

        if m.form == LineMarkForm::Good
            && (after < n
                && toks[after].kind != TokenKind::TkNewLine
                && toks[after].kind != TokenKind::TkEof
                || i > 0 && toks[i - 1].kind != TokenKind::TkNewLine) {
            m.form = LineMarkForm::NotAlone
        }

        if m.form == LineMarkForm::Good && is_line {
            var v = line_value(imm, toks[i + 3])
            if v == 0 {
                m.form = LineMarkForm::BadValue
            } else {
                m.next = v
            }
        } else if m.form == LineMarkForm::Good {
            var path = file_value(sm, imm, toks[i + 3])
            if path.is_empty() {
                m.form = LineMarkForm::BadValue
            } else {
                m.path = path.copy()
            }
        }

        out->push(m)
    }
}
