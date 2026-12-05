/// --- The Kairo Project -------- Sema/Foreign/MacroConst/TestFixture.k --- ///
///
/// Fixture for the macro-constant tests: a test row's C text split into
/// CTokens, and the macros, constants and types the rows name.
///
///   \detail
///     Production input comes from clang's lexer; the splitter here only has
///     to cut the rows the tests write, so it knows pp-numbers (digit
///     separators and exponent signs included), character and string
///     literals with an encoding prefix, identifiers and the punctuators of
///     C expressions. Nothing outside the tests calls it.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import Sema::Foreign::MacroConst::CToken::{
    CToken,
    CTokenKind,
    c_token,
}
import Sema::Foreign::MacroConst::CTypes::{
    CRank,
    CTarget,
    CValue,
}
import Sema::Foreign::MacroConst::Lookup::{
    CIdentLookup,
    CTypeLookup,
    CTypeLookupKind,
    MacroDef,
    MacroDefKind,
}
import Support::Ascii::{
    is_blank,
    is_digit,
    is_ident_char,
    is_ident_start,
}

/// The end of the quoted literal whose opening quote is at `i`.
priv fn quoted_end(const s: string, i: usize) -> usize {
    var q = s.data()[i]
    var j = i + 1
    while j < s.size() && s.data()[j] != q {
        if s.data()[j] == ('\\' as u8) {
            j += 1
        }

        j += 1
    }

    return if (j < s.size()) => (j + 1) else => (s.size())
}

priv fn slice(const s: string, from: usize, to: usize) -> string {
    var r = ""
    for var k = from; k < to; ++k {
        r.push(s.data()[k])
    }

    return r
}

pub fn lex_c(const s: string) -> [CToken] {
    var out: [CToken]
    var *p            = s.data()
    var n             = s.size()
    var twos          = ["<<", ">>", "<=", ">=", "==", "!=", "&&", "||", "->", "++", "--"]
    var i:   usize    = 0
    while i < n {
        var c = p[i]
        if is_blank(c) {
            i += 1
            continue
        }

        var start = i
        if is_digit(c) || (c == ('.' as u8) && i + 1 < n && is_digit(p[i + 1])) {
            i += 1
            while i < n {
                var d = p[i]
                var sign = (d == ('+' as u8) || d == ('-' as u8))
                    && (p[i - 1] == ('e' as u8)
                        || p[i - 1] == ('E' as u8)
                        || p[i - 1] == ('p' as u8)
                        || p[i - 1] == ('P' as u8))
                var sep = d == ('\'' as u8) && i + 1 < n && is_ident_char(p[i + 1])
                if !is_ident_char(d) && d != ('.' as u8) && !sign && !sep {
                    break
                }

                i += 1
            }

            out.push(c_token(CTokenKind::Number, slice(s, start, i)))
            continue
        }

        if is_ident_start(c) {
            while i < n && is_ident_char(p[i]) {
                i += 1
            }

            // An encoding prefix (`L'x'`, `u8"s"`) belongs to the literal.
            if i < n && (p[i] == ('\'' as u8) || p[i] == ('"' as u8)) {
                var e = quoted_end(s, i)
                var k = if (p[i] == ('\'' as u8)) => (CTokenKind::Char) else => (CTokenKind::String)
                out.push(c_token(k, slice(s, start, e)))
                i = e
                continue
            }

            out.push(c_token(CTokenKind::Ident, slice(s, start, i)))
            continue
        }

        if c == ('\'' as u8) || c == ('"' as u8) {
            i = quoted_end(s, i)
            var k = if (c == ('\'' as u8)) => (CTokenKind::Char) else => (CTokenKind::String)
            out.push(c_token(k, slice(s, start, i)))
            continue
        }

        if i + 1 < n {
            var two = slice(s, i, i + 2)
            if two in twos {
                out.push(c_token(CTokenKind::Punct, two))
                i += 2
                continue
            }
        }

        i += 1
        out.push(c_token(CTokenKind::Punct, slice(s, start, i)))
    }

    return out
}

/// The fixture's `#define`s. `S` names itself and an enum constant;
/// `CA` and `CB` name each other and nothing else.
pub fn fixture_macro(const name: string) -> MacroDef {
    var body = ""
    if name == "H" {
        body = "0x40"
    } else if name == "A" {
        body = "0x08"
    } else if name == "FLAGS" {
        body = "(H | A)"
    } else if name == "ALIAS" {
        body = "FLAGS"
    } else if name == "BASE" {
        body = "4000"
    } else if name == "DEV_PORT" {
        body = "(BASE + 5)"
    } else if name == "EMPTY" {
        return MacroDef::object(lex_c(""))
    } else if name == "S" {
        body = "S"
    } else if name == "CA" {
        body = "CB"
    } else if name == "CB" {
        body = "CA"
    } else if name == "CALLS_FN" {
        body = "(FN + 1)"
    } else if name == "FN" {
        return MacroDef::with_kind(MacroDefKind::FunctionLike)
    } else {
        return MacroDef::with_kind(MacroDefKind::NotMacro)
    }

    return MacroDef::object(lex_c(body))
}

/// The fixture's enum constants: `E1` is 5, `S` is 3.
pub fn fixture_name(const name: string, t: CTarget) -> CIdentLookup {
    if name == "E1" {
        return CIdentLookup::of(CValue::of_low(t.int_type(), 5))
    }

    if name == "S" {
        return CIdentLookup::of(CValue::of_low(t.int_type(), 3))
    }

    return CIdentLookup{}
}

/// The fixture's typedefs: `my_t` is `unsigned short`, `ptr_t` a pointer,
/// `enum color` an enum whose underlying type is `unsigned int`.
pub fn fixture_type(const name: string, t: CTarget) -> CTypeLookup {
    if name == "my_t" {
        return CTypeLookup::integer(t.of(CRank::Short, false))
    }

    if name == "ptr_t" {
        return CTypeLookup::with_kind(CTypeLookupKind::NonInteger)
    }

    if name == "enum color" {
        return CTypeLookup::integer(t.of(CRank::Int, false))
    }

    return CTypeLookup{}
}
