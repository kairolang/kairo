/// --- The Kairo Project ------------ Sema/Foreign/MacroConst/Flatten.k --- ///
///
/// Flattening: a macro's body with every object-like macro it names
/// replaced by that macro's body, recursively, before the evaluator parses
/// it.
///
///   \detail
///     A name is expanded from what the lookup callback answers for it, so
///     which definition is visible (and, after `#undef` and a new `#define`,
///     which one is current) is the callback's. An empty macro expands to
///     nothing. A function-like macro anywhere in the expansion makes the
///     whole macro not importable, even where C would leave a name with no
///     `(` after it alone.
///
///     While a macro's body is being expanded its name is in progress, and
///     a use of a name in progress is not expanded again (C11 6.10.3.4p2):
///     it stays an identifier, marked `no_expand`, for the evaluator's name
///     callback. So `#define S S` reads the enum constant S, and
///     `#define A B` with `#define B A` leaves a marked `A` that nothing
///     defines, which the evaluator reports as a cycle.
///
///     Each expansion copies a body, so a chain of macros that each name the
///     next twice doubles at every step; past MAX_TOKENS the macro is
///     refused rather than flattened.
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
}
import Sema::Foreign::MacroConst::Lookup::{
    MacroDef,
    MacroDefKind,
    MacroLookupFn,
}
import Sema::Foreign::MacroConst::Outcome::{
    MacroFail,
    MacroFailReason,
}
import Sema::Foreign::MacroConst::TestFixture::{
    fixture_macro,
    lex_c,
}
import std::io

/// No integer constant needs more tokens than this.
const MAX_TOKENS: usize = 65536

pub struct FlattenResult {
    pub var ok:     bool      = false
    pub var tokens: [CToken]
    pub var fail:   MacroFail
}

/// Appends `toks`, expanded, to `out`. `active` holds the names in
/// progress, innermost last.
priv fn expand(const toks:    [CToken],
               @inout active: [string],
               lookup:        MacroLookupFn,
               @inout out:    [CToken]) -> MacroFail {
    for var i: usize = 0; i < toks.size(); ++i {
        if out.size() >= MAX_TOKENS {
            return MacroFail::of(MacroFailReason::ExpansionTooLarge, active[0])
        }

        var tok = toks[i].copy()
        if tok.kind != CTokenKind::Ident || tok.no_expand {
            out.push(tok)
            continue
        }

        if tok.text in active {
            tok.no_expand = true
            out.push(tok)
            continue
        }

        var d = lookup(tok.text.copy())
        if d.kind == MacroDefKind::NotMacro {
            out.push(tok)
            continue
        }

        if d.kind == MacroDefKind::FunctionLike {
            return MacroFail::of(MacroFailReason::FunctionLike, tok.text)
        }

        active.push(tok.text.copy())
        var f = expand(d.body, &active, lookup, &out)
        active.pop()
        if f.reason != MacroFailReason::None {
            return f
        }
    }

    return MacroFail{}
}

/// `body` of the macro `name`, flattened; `name` is in progress throughout.
pub fn flatten_body(const name: string,
                    const body: [CToken],
                    lookup:     MacroLookupFn) -> FlattenResult {
    var active: [string]
    active.push(name.copy())
    var r = FlattenResult{}
    r.fail = expand(body, &active, lookup, &r.tokens)
    r.ok   = r.fail.reason == MacroFailReason::None
    return r
}

/// The macro `name`, as the lookup defines it, flattened.
pub fn flatten_macro(const name: string, lookup: MacroLookupFn) -> FlattenResult {
    var d = lookup(name.copy())
    var r = FlattenResult{}
    if d.kind == MacroDefKind::NotMacro {
        r.fail = MacroFail::of(MacroFailReason::NotAMacro, name)
        return r
    }

    if d.kind == MacroDefKind::FunctionLike {
        r.fail = MacroFail::of(MacroFailReason::FunctionLike, name)
        return r
    }

    return flatten_body(name, d.body, lookup)
}

/// The flattened tokens as one string: spellings joined by a space, a
/// no_expand name marked with a leading `!`.
priv fn spell(const toks: [CToken]) -> string {
    var s = ""
    for var i: usize = 0; i < toks.size(); ++i {
        if i > 0 {
            s.push(' ' as u8)
        }

        if toks[i].no_expand {
            s.push('!' as u8)
        }

        s.push_str(toks[i].text)
    }

    return s
}

priv fn expect(const name: string, lookup: MacroLookupFn, const want: string) -> i32 {
    var r = flatten_macro(name, lookup)
    if !r.ok {
        io::println(
            f"Flatten: {name}: refused ({r.fail.reason as u8} {r.fail.detail}), expected '{want}'",
        )

        return 1
    }

    var got = spell(r.tokens)
    if got != want {
        io::println(f"Flatten: {name}: got '{got}', expected '{want}'")
        return 1
    }

    return 0
}

priv fn refuse(const name:   string,
               lookup:       MacroLookupFn,
               want:         MacroFailReason,
               const detail: string) -> i32 {
    var r = flatten_macro(name, lookup)
    if r.ok {
        io::println(
            f"Flatten: {name}: got '{spell(r.tokens)}', expected a refusal ({want as u8})",
        )

        return 1
    }

    if r.fail.reason != want || r.fail.detail != detail {
        io::println(
            f"Flatten: {name}: refused for {r.fail.reason as u8} '{r.fail.detail}', expected {want as u8} '{detail}'",
        )

        return 1
    }

    return 0
}

pub fn Test() -> i32 {
    var fx = fn (n: string) -> MacroDef = fixture_macro(n)
    var f  = 0
    f += expect("FLAGS", fx, "( 0x40 | 0x08 )")
    f += expect("ALIAS", fx, "( 0x40 | 0x08 )")
    f += expect("DEV_PORT", fx, "( 4000 + 5 )")
    f += expect("EMPTY", fx, "")
    f += expect("S", fx, "!S")
    f += expect("CA", fx, "!CA")
    f += refuse("CALLS_FN", fx, MacroFailReason::FunctionLike, "FN")
    f += refuse("FN", fx, MacroFailReason::FunctionLike, "FN")
    f += refuse("NOPE", fx, MacroFailReason::NotAMacro, "NOPE")

    // `(EMPTY my_t)0x0001`: the empty macro leaves the typedef's name.
    var cast = flatten_body("ROW", lex_c("(EMPTY my_t)0x0001"), fx)
    if !cast.ok || spell(cast.tokens) != "( my_t ) 0x0001" {
        io::println(f"Flatten: (EMPTY my_t)0x0001: got '{spell(cast.tokens)}'")
        f += 1
    }

    // `#define X 1`, `#undef X`, `#define X 2`: the lookup answers with the
    // definition current at the use, and flattening takes what it answers.
    var x_body = "1"
    var x = fn (n: string)|*| -> MacroDef {
        if n == "X" {
            return MacroDef::object(lex_c(*x_body))
        }

        return MacroDef::with_kind(MacroDefKind::NotMacro)
    }

    f += expect("X", x, "1")
    x_body = "2"
    f += expect("X", x, "2")

    // `#define D2 D1 D1` ... doubles at each step: 2^17 tokens is past the cap.
    var grow = fn (n: string) -> MacroDef {
        if n.size() < 2 || n.data()[0] != ('D' as u8) {
            return MacroDef::with_kind(MacroDefKind::NotMacro)
        }

        var level: u32 = 0
        for var i: usize = 1; i < n.size(); ++i {
            level = level * 10 + ((n.data()[i] - ('0' as u8)) as u32)
        }

        if level == 0 {
            return MacroDef::object(lex_c("1"))
        }

        var prev = f"D{level - 1}"
        return MacroDef::object(lex_c(f"{prev} {prev}"))
    }

    f += refuse("D17", grow, MacroFailReason::ExpansionTooLarge, "D17")
    return f
}
