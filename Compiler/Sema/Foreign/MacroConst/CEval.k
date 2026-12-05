/// --- The Kairo Project -------------- Sema/Foreign/MacroConst/CEval.k --- ///
///
/// The macro-constant evaluator: a flattened C macro body to its value and
/// C type, by precedence climbing over the integer constant expression
/// grammar, or the reason it has none.
///
///   \detail
///     The grammar: integer and character literals, `true` / `false`,
///     identifiers (through the name callback), parentheses, unary
///     `+ - ~ !`, casts to an integer type, the binary operators from `*`
///     down to `||` at C's precedences, and `?:`. Any other token is not
///     importable: `sizeof`, a comma, a subscript, a string, a float.
///
///     `&&`, `||` and `?:` evaluate only the operand they take. A failure
///     that depends on a value (overflow, division by zero, a shift count)
///     in an operand that is not taken is no failure, so
///     `0 ? 1 / 0 : 2` is 2; a token outside the grammar or an unknown name
///     still is. The type of `?:` comes from both branches whichever is
///     taken (the usual arithmetic conversions), and `&&` / `||` are `int`.
///
///     A value whose type is `bool` as a whole (`true`, `(_Bool)5`) is not
///     importable: it is a boolean, not an integer. Inside an expression
///     `true` is 1 and promotes, so `true + 0` and `c ? true : false` are
///     int (C11 6.5.15p5 converts both branches).
///
///     A parenthesis is a cast only when CTypeName finds a type name in it,
///     so `(my_t)-1` converts and `(E1)-1` subtracts. A cast converts modulo
///     the destination width and keeps the destination type, narrower than
///     int included: `(unsigned char)0x1FF` is 255 of type unsigned char.
///
///     An identifier the name callback does not know is a cycle when the
///     flattener marked it as a macro in progress, a type used as a value
///     when the type callback knows it, and an unknown name otherwise.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import Sema::Foreign::MacroConst::CArith::{
    COp,
    binary,
    int_bool,
    unary,
}
import Sema::Foreign::MacroConst::CLiteral::{
    character,
    number,
}
import Sema::Foreign::MacroConst::CToken::{
    CToken,
    CTokenKind,
    spell_tokens,
}
import Sema::Foreign::MacroConst::CTypeName::{
    is_type_keyword,
    parse_type_name,
}
import Sema::Foreign::MacroConst::CTypes::{
    CRank,
    CTarget,
    CValue,
    test_target_llp64,
    test_target_lp64,
}
import Sema::Foreign::MacroConst::Flatten::{
    flatten_body,
    flatten_macro,
}
import Sema::Foreign::MacroConst::Lookup::{
    CIdentLookup,
    CTypeLookup,
    CTypeLookupKind,
    MacroDef,
    MacroDefKind,
    MacroLookupFn,
    NameLookupFn,
    TypeLookupFn,
}
import Sema::Foreign::MacroConst::Outcome::{
    CEvalResult,
    MacroFailReason,
    depends_on_value,
}
import Sema::Foreign::MacroConst::TestFixture::{
    fixture_macro,
    fixture_name,
    fixture_type,
    lex_c,
}
import std::io

/// The binding strength of a binary operator spelled `p`, 0 for none.
priv fn precedence(const p: string) -> u8 {
    if p == "*" || p == "/" || p == "%" {
        return 10
    }

    if p == "+" || p == "-" {
        return 9
    }

    if p == "<<" || p == ">>" {
        return 8
    }

    if p == "<" || p == "<=" || p == ">" || p == ">=" {
        return 7
    }

    if p == "==" || p == "!=" {
        return 6
    }

    if p == "&" {
        return 5
    }

    if p == "^" {
        return 4
    }

    if p == "|" {
        return 3
    }

    if p == "&&" {
        return 2
    }

    if p == "||" {
        return 1
    }

    return 0
}

/// The operator a binary punctuator names; `&&` and `||` have none.
priv fn binary_op(const p: string) -> COp {
    var spellings = [
        "*",  "/", "%",  "+",  "-",  "<<", ">>", "<",
        "<=", ">", ">=", "==", "!=", "&",  "^",  "|",
    ]

    var ops = [
        COp::Mul, COp::Div, COp::Rem, COp::Add, COp::Sub, COp::Shl,    COp::Shr,    COp::Lt,
        COp::Le,  COp::Gt,  COp::Ge,  COp::Eq,  COp::Ne,  COp::BitAnd, COp::BitXor, COp::BitOr,
    ]

    for var i: usize = 0; i < spellings.size(); ++i {
        if spellings[i] == p {
            return ops[i]
        }
    }

    return COp::BitOr
}

/// A punctuator the grammar has a place for: misplaced, it is a syntax
/// error, where any other one is a construct the evaluator lacks.
priv fn in_grammar(const p: string) -> bool {
    return precedence(p) != 0
        || p == "("
        || p == ")"
        || p == "~"
        || p == "!"
        || p == "?"
        || p == ":"
}

/// An operator spelled as a word, which no constant the evaluator reads
/// can contain.
priv fn is_operator_keyword(const w: string) -> bool {
    return w == "sizeof"
        || w == "alignof"
        || w == "_Alignof"
        || w == "__alignof"
        || w == "__alignof__"
        || w == "_Generic"
        || w == "typeof"
        || w == "__typeof__"
        || w == "decltype"
        || w == "noexcept"
}

class CEvaluator {
    var toks:  [CToken]
    var pos:   usize        = 0
    var t:     CTarget
    var names: NameLookupFn
    var types: TypeLookupFn

    fn CEvaluator(self, toks: [CToken], t: CTarget, names: NameLookupFn, types: TypeLookupFn) {
        self.toks  = toks
        self.t     = t
        self.names = names
        self.types = types
    }

    fn at_punct(self, const p: string) -> bool {
        return self.pos < self.toks.size()
            && self.toks[self.pos].kind == CTokenKind::Punct
            && self.toks[self.pos].text == p
    }

    /// `r` from an operand that is evaluated only when `live`: a failure
    /// that depends on a value it does not have becomes a zero of the type.
    fn settle(self, r: CEvalResult, live: bool) -> CEvalResult {
        if !r.ok && !live && depends_on_value(r.fail.reason) {
            return CEvalResult::good(r.value)
        }

        return r
    }

    fn name(self, tok: CToken) -> CEvalResult {
        if tok.text == "true" || tok.text == "false" {
            return CEvalResult::good(
                CValue::of_low(
                    self.t.of(CRank::Bool, false),
                    if (tok.text == "true") => (1 as u64) else => (0),
                ),
            )
        }

        if is_type_keyword(tok.text, self.t) {
            return CEvalResult::bad(MacroFailReason::TypeAsValue, tok.text)
        }

        if is_operator_keyword(tok.text) {
            return CEvalResult::bad(MacroFailReason::UnsupportedToken, tok.text)
        }

        var found = self.names(tok.text.copy())
        if found.found {
            return CEvalResult::good(found.value)
        }

        if tok.no_expand {
            return CEvalResult::bad(MacroFailReason::Cycle, tok.text)
        }

        if self.types(tok.text.copy()).kind != CTypeLookupKind::NotAType {
            return CEvalResult::bad(MacroFailReason::TypeAsValue, tok.text)
        }

        return CEvalResult::bad(MacroFailReason::UnknownName, tok.text)
    }

    fn primary(self, live: bool) -> CEvalResult {
        if self.pos >= self.toks.size() {
            return CEvalResult::bad(
                MacroFailReason::Syntax,
                "the expression ends early",
            )
        }

        var tok = self.toks[self.pos].copy()
        self.pos += 1
        match tok.kind {
            case CTokenKind::Number {
                return number(tok.text, self.t)
            } case CTokenKind::Char {
                return character(tok.text, self.t)
            } case CTokenKind::String {
                return CEvalResult::bad(
                    MacroFailReason::StringLiteral,
                    tok.text,
                )
            } case CTokenKind::Ident {
                return self.name(tok)
            } case CTokenKind::Punct {
                if tok.text == "(" {
                    var inner = self.conditional(live)
                    if !inner.ok {
                        return inner
                    }

                    if !self.at_punct(")") {
                        return CEvalResult::bad(
                            MacroFailReason::Syntax,
                            "a '(' is not closed",
                        )
                    }

                    self.pos += 1
                    return inner
                }

                if in_grammar(tok.text) {
                    return CEvalResult::bad(
                        MacroFailReason::Syntax,
                        f"'{tok.text}' where an operand belongs",
                    )
                }

                return CEvalResult::bad(
                    MacroFailReason::UnsupportedToken,
                    tok.text,
                )
            } default {
                return CEvalResult::bad(
                    MacroFailReason::UnsupportedToken,
                    tok.text,
                )
            }
        }
    }

    fn unary_expr(self, live: bool) -> CEvalResult {
        if self.pos < self.toks.size() && self.toks[self.pos].kind == CTokenKind::Punct {
            var *p = &self.toks[self.pos].text
            if *p == "+" || *p == "-" || *p == "~" || *p == "!" {
                var k = if (*p == "+") => (COp::Plus)
                        else => (if (*p == "-") => (COp::Neg)
                                 else => (if (*p == "~") => (COp::Compl) else => (COp::Not)))
                self.pos += 1
                var v = self.unary_expr(live)
                if !v.ok {
                    return v
                }

                return self.settle(unary(k, v.value, self.t), live)
            }

            if *p == "(" {
                var tn = parse_type_name(
                    self.toks,
                    self.pos + 1,
                    self.t,
                    self.types,
                )

                if tn.error {
                    return CEvalResult::bad(
                        MacroFailReason::Syntax,
                        "a parenthesized type name",
                    )
                }

                // the whole type name: `void *`, never its first word
                if tn.kind == CTypeLookupKind::NonInteger {
                    return CEvalResult::bad(
                        MacroFailReason::CastNonInteger,
                        spell_tokens(self.toks, self.pos + 1, tn.end, false),
                    )
                }

                if tn.kind == CTypeLookupKind::Integer {
                    self.pos = tn.end + 1
                    var v = self.unary_expr(live)
                    if !v.ok {
                        return v
                    }

                    return CEvalResult::good(v.value.to(tn.ty))
                }
            }
        }

        return self.primary(live)
    }

    /// Operators binding at least as tightly as `min`.
    fn binary_expr(self, min: u8, live: bool) -> CEvalResult {
        var lhs = self.unary_expr(live)
        if !lhs.ok {
            return lhs
        }

        while self.pos < self.toks.size() && self.toks[self.pos].kind == CTokenKind::Punct {
            var p    = self.toks[self.pos].text.copy()
            var prec = precedence(p)
            if prec == 0 || prec < min {
                break
            }

            self.pos += 1
            if p == "&&" || p == "||" {
                var lhs_true = !lhs.value.is_zero()
                var take_rhs = if (p == "&&") => (lhs_true) else => (!lhs_true)
                var rhs      = self.binary_expr(prec + 1, live && take_rhs)
                if !rhs.ok {
                    return rhs
                }

                var b = if (take_rhs) => (!rhs.value.is_zero()) else => (lhs_true)
                lhs = CEvalResult::good(int_bool(b, self.t))
                continue
            }

            var rhs = self.binary_expr(prec + 1, live)
            if !rhs.ok {
                return rhs
            }

            lhs = self.settle(
                binary(binary_op(p), lhs.value, rhs.value, self.t),
                live,
            )

            if !lhs.ok {
                return lhs
            }
        }

        return lhs
    }

    fn conditional(self, live: bool) -> CEvalResult {
        var c = self.binary_expr(1, live)
        if !c.ok || !self.at_punct("?") {
            return c
        }

        self.pos += 1
        var take_then = !c.value.is_zero()
        var a         = self.conditional(live && take_then)
        if !a.ok {
            return a
        }

        if !self.at_punct(":") {
            return CEvalResult::bad(
                MacroFailReason::Syntax,
                "a '?' without ':'",
            )
        }

        self.pos += 1
        var b = self.conditional(live && !take_then)
        if !b.ok {
            return b
        }

        var ty = self.t.common(
            self.t.promote(a.value.ty),
            self.t.promote(b.value.ty),
        )

        return CEvalResult::good(
            if (take_then) => (a.value.to(ty)) else => (b.value.to(ty)),
        )
    }

    fn run(self) -> CEvalResult {
        if self.toks.size() == 0 {
            return CEvalResult::bad(MacroFailReason::Empty, "")
        }

        var r = self.conditional(true)
        if r.ok && self.pos >= self.toks.size() && r.value.ty.rank == CRank::Bool {
            // only the whole value: `true + 0`, `!x` and a comparison are int
            return CEvalResult::bad(
                MacroFailReason::BooleanValue,
                r.value.str(),
            )
        }

        if !r.ok || self.pos >= self.toks.size() {
            return r
        }

        var *tok = &self.toks[self.pos]
        if (tok->kind == CTokenKind::Punct && !in_grammar(tok->text))
            || tok->kind == CTokenKind::String
            || tok->kind == CTokenKind::Other {
            return CEvalResult::bad(
                MacroFailReason::UnsupportedToken,
                tok->text,
            )
        }

        return CEvalResult::bad(
            MacroFailReason::Syntax,
            f"'{tok->text}' after a complete expression",
        )
    }
}

/// A flattened body's value. `names` answers identifiers left after
/// flattening; `types` answers names that are not builtin type keywords.
pub fn evaluate(const toks: [CToken],
                t:          CTarget,
                names:      NameLookupFn,
                types:      TypeLookupFn) -> CEvalResult {
    var ev = CEvaluator(toks.copy(), t, names, types)
    return ev.run()
}

/// The macro `name`'s value: flattened through `macros`, then evaluated.
pub fn evaluate_macro(const name: string,
                      t:          CTarget,
                      macros:     MacroLookupFn,
                      names:      NameLookupFn,
                      types:      TypeLookupFn) -> CEvalResult {
    var f = flatten_macro(name, macros)
    if !f.ok {
        return CEvalResult::bad_fail(f.fail)
    }

    return evaluate(f.tokens, t, names, types)
}

/// A test row's body, as the body of a macro named ROW over the fixture.
priv fn run_body(t: CTarget, const body: string) -> CEvalResult {
    var f = flatten_body(
        "ROW",
        lex_c(body),
        fn (n: string) -> MacroDef = fixture_macro(n),
    )

    if !f.ok {
        return CEvalResult::bad_fail(f.fail)
    }

    return evaluate(
        f.tokens,
        t,
        fn (n: string) -> CIdentLookup = fixture_name(n, t),
        fn (n: string) -> CTypeLookup = fixture_type(n, t),
    )
}

priv fn run_macro(t: CTarget, const name: string) -> CEvalResult {
    return evaluate_macro(
        name,
        t,
        fn (n: string) -> MacroDef = fixture_macro(n),
        fn (n: string) -> CIdentLookup = fixture_name(n, t),
        fn (n: string) -> CTypeLookup = fixture_type(n, t),
    )
}

priv fn check(const tn:        string,
              const what:      string,
              r:               CEvalResult,
              const want:      string,
              const want_type: string,
              bits:            u32) -> i32 {
    if !r.ok {
        io::println(
            f"CEval {tn}: {what}: not importable ({r.fail.reason as u8} '{r.fail.detail}'), expected {want} {want_type}",
        )

        return 1
    }

    if r.value.str() != want || r.value.ty.name() != want_type || r.value.ty.bits != bits {
        io::println(
            f"CEval {tn}: {what}: got {r.value.str()} {r.value.ty.name()} ({r.value.ty.bits} bits), expected {want} {want_type} ({bits} bits)",
        )

        return 1
    }

    return 0
}

priv fn check_refused(const tn:   string,
                      const what: string,
                      r:          CEvalResult,
                      want:       MacroFailReason) -> i32 {
    if r.ok {
        io::println(
            f"CEval {tn}: {what}: got {r.value.str()} {r.value.ty.name()}, expected a refusal ({want as u8})",
        )

        return 1
    }

    if r.fail.reason != want {
        io::println(
            f"CEval {tn}: {what}: refused for {r.fail.reason as u8} '{r.fail.detail}', expected {want as u8}",
        )

        return 1
    }

    return 0
}

priv fn expect(const tn:        string,
               t:               CTarget,
               const body:      string,
               const want:      string,
               const want_type: string,
               bits:            u32) -> i32 {
    return check(tn, body, run_body(t, body), want, want_type, bits)
}

priv fn refuse(const tn: string, t: CTarget, const body: string, want: MacroFailReason) -> i32 {
    return check_refused(tn, body, run_body(t, body), want)
}

/// The rows whose answer is the same on both targets.
priv fn common_rows(const tn: string, t: CTarget) -> i32 {
    var f = 0
    f += expect(tn, t, "0100", "64", "int", 32)
    f += expect(tn, t, "0xFFFFFFFF", "4294967295", "unsigned int", 32)
    f += expect(tn, t, "(~0U)", "4294967295", "unsigned int", 32)
    f += expect(tn, t, "~0xFFFFFFFF", "0", "unsigned int", 32)
    f += expect(tn, t, "-0x80000000", "2147483648", "unsigned int", 32)
    f += expect(tn, t, "((int)0xC0000005L)", "-1073741819", "int", 32)
    f += expect(tn, t, "1ULL", "1", "unsigned long long", 64)
    f += expect(tn, t, "(1 << 3)", "8", "int", 32)
    f += check(tn, "FLAGS", run_macro(t, "FLAGS"), "72", "int", 32)
    f += check(tn, "ALIAS", run_macro(t, "ALIAS"), "72", "int", 32)
    f += expect(tn, t, "(BASE + 5)", "4005", "int", 32)
    f += check(tn, "DEV_PORT", run_macro(t, "DEV_PORT"), "4005", "int", 32)
    f += expect(tn, t, "(EMPTY my_t)0x0001", "1", "unsigned short", 16)
    f += expect(tn, t, "(E1 + 1)", "6", "int", 32)
    f += expect(tn, t, "'T'", "84", "int", 32)
    f += check(tn, "S", run_macro(t, "S"), "3", "int", 32)
    f += expect(tn, t, "(1 << 31)", "-2147483648", "int", 32)
    f += expect(tn, t, "(1U << 31)", "2147483648", "unsigned int", 32)
    f += expect(tn, t, "(-2147483647 - 1)", "-2147483648", "int", 32)
    f += expect(
        tn,
        t,
        "0xFFFFFFFFFFFFFFFFULL",
        "18446744073709551615",
        "unsigned long long",
        64,
    )

    f += expect(
        tn,
        t,
        "(-9223372036854775807LL - 1)",
        "-9223372036854775808",
        "long long",
        64,
    )

    f += expect(tn, t, "(-1 < 0U)", "0", "int", 32)
    f += expect(tn, t, "0b101", "5", "int", 32)
    f += expect(tn, t, "((my_t)-1)", "65535", "unsigned short", 16)
    f += expect(tn, t, "((E1)-1)", "4", "int", 32)
    f += expect(tn, t, "(unsigned char)0x1FF", "255", "unsigned char", 8)
    f += expect(tn, t, "(unsigned long long)1", "1", "unsigned long long", 64)

    // Operands that are not taken, and the type `?:` takes from both.
    f += expect(tn, t, "(0 ? 1/0 : 2)", "2", "int", 32)
    f += expect(tn, t, "(1 ? 2 : 1/0)", "2", "int", 32)
    f += expect(tn, t, "(0 && 1/0)", "0", "int", 32)
    f += expect(tn, t, "(1 || (2147483647 + 1))", "1", "int", 32)
    f += expect(tn, t, "(0 ? (1 << 40) : 2)", "2", "int", 32)
    f += expect(tn, t, "(1 ? 1 : 2U)", "1", "unsigned int", 32)
    f += expect(
        tn,
        t,
        "(1 ? -1 : 0ULL)",
        "18446744073709551615",
        "unsigned long long",
        64,
    )

    f += expect(tn, t, "(2 && 3)", "1", "int", 32)
    f += expect(tn, t, "(0 || 0)", "0", "int", 32)

    // Arithmetic, shifts and conversions around the edges.
    f += expect(tn, t, "1'000", "1000", "int", 32)
    f += expect(tn, t, "(-1 >> 1)", "-1", "int", 32)
    f += expect(tn, t, "(-8 >> 1)", "-4", "int", 32)
    f += expect(tn, t, "(-1 << 3)", "-8", "int", 32)
    f += expect(tn, t, "'\\xFF'", "-1", "int", 32)
    f += expect(tn, t, "(7 % -2)", "1", "int", 32)
    f += expect(tn, t, "(-7 / 2)", "-3", "int", 32)
    f += expect(tn, t, "(-7 % 2)", "-1", "int", 32)
    f += expect(tn, t, "(short)70000", "4464", "short", 16)
    f += expect(tn, t, "(signed char)200", "-56", "signed char", 8)
    f += refuse(tn, t, "(_Bool)5", MacroFailReason::BooleanValue)
    f += expect(tn, t, "((_Bool)5 + 0)", "1", "int", 32)
    f += expect(
        tn,
        t,
        "((unsigned char)200 + (unsigned char)100)",
        "300",
        "int",
        32,
    )

    f += expect(tn, t, "(0U - 1)", "4294967295", "unsigned int", 32)
    f += expect(tn, t, "(0xFFFFFFFFU * 0xFFFFFFFFU)", "1", "unsigned int", 32)
    f += expect(
        tn,
        t,
        "(0xFFFFFFFFFFFFFFFFULL + 1)",
        "0",
        "unsigned long long",
        64,
    )

    f += expect(tn, t, "(-(0x80000000))", "2147483648", "unsigned int", 32)
    f += expect(tn, t, "(1 + 2 * 3 - 4 / 2)", "5", "int", 32)
    f += expect(tn, t, "(1 | 2 ^ 3 & 4)", "3", "int", 32)
    f += expect(tn, t, "(1 < 2 == 1)", "1", "int", 32)
    f += expect(tn, t, "(!0 + !5 + ~0)", "0", "int", 32)
    f += expect(tn, t, "(+'a')", "97", "int", 32)
    f += expect(tn, t, "(1 ? 2 : 3 ? 4 : 5)", "2", "int", 32)
    f += refuse(tn, t, "true", MacroFailReason::BooleanValue)
    f += expect(tn, t, "(1 ? true : false)", "1", "int", 32)
    f += expect(tn, t, "(true + 0)", "1", "int", 32)
    f += expect(tn, t, "(!true)", "0", "int", 32)
    f += expect(tn, t, "((int)true)", "1", "int", 32)
    f += expect(tn, t, "(1 == 1)", "1", "int", 32)
    f += expect(tn, t, "(1U << 31 >> 31)", "1", "unsigned int", 32)
    f += expect(tn, t, "((enum color)-1)", "4294967295", "unsigned int", 32)

    // One refusal per reason, and the edges of each.
    f += refuse(tn, t, "FN", MacroFailReason::FunctionLike)
    f += check_refused(
        tn,
        "CALLS_FN",
        run_macro(t, "CALLS_FN"),
        MacroFailReason::FunctionLike,
    )

    f += refuse(tn, t, "sizeof(int)", MacroFailReason::UnsupportedToken)
    f += refuse(tn, t, "((void*)-1)", MacroFailReason::CastNonInteger)
    f += refuse(tn, t, "((ptr_t)0)", MacroFailReason::CastNonInteger)
    f += check_refused(tn, "CA", run_macro(t, "CA"), MacroFailReason::Cycle)
    f += refuse(tn, t, "int", MacroFailReason::TypeAsValue)
    f += refuse(tn, t, "my_t", MacroFailReason::TypeAsValue)
    f += refuse(tn, t, "(1 << 40)", MacroFailReason::ShiftCount)
    f += refuse(tn, t, "(1 << 32)", MacroFailReason::ShiftCount)
    f += refuse(tn, t, "(1 << -1)", MacroFailReason::ShiftCount)
    f += refuse(tn, t, "(1 >> 32)", MacroFailReason::ShiftCount)
    f += refuse(tn, t, "2147483647 + 1", MacroFailReason::SignedOverflow)
    f += refuse(
        tn,
        t,
        "((-2147483647 - 1) / -1)",
        MacroFailReason::SignedOverflow,
    )

    f += refuse(
        tn,
        t,
        "((-2147483647 - 1) % -1)",
        MacroFailReason::SignedOverflow,
    )

    f += refuse(tn, t, "(-(-2147483647 - 1))", MacroFailReason::SignedOverflow)
    f += refuse(tn, t, "(65536 * 65536)", MacroFailReason::SignedOverflow)
    f += refuse(
        tn,
        t,
        "(-9223372036854775807LL - 2)",
        MacroFailReason::SignedOverflow,
    )

    f += refuse(tn, t, "1/0", MacroFailReason::DivideByZero)
    f += refuse(tn, t, "(1 % 0)", MacroFailReason::DivideByZero)
    f += refuse(tn, t, "1.5", MacroFailReason::FloatLiteral)
    f += refuse(tn, t, "\"abc\"", MacroFailReason::StringLiteral)
    f += refuse(tn, t, "9223372036854775808", MacroFailReason::LiteralTooLarge)
    f += refuse(
        tn,
        t,
        "(0 ? 9223372036854775808 : 1)",
        MacroFailReason::LiteralTooLarge,
    )

    f += refuse(tn, t, "(0 ? nothing : 1)", MacroFailReason::UnknownName)
    f += refuse(tn, t, "", MacroFailReason::Empty)
    f += refuse(tn, t, "EMPTY", MacroFailReason::Empty)
    f += refuse(tn, t, "1 2", MacroFailReason::Syntax)
    f += refuse(tn, t, "(1", MacroFailReason::Syntax)
    f += refuse(tn, t, "1 +", MacroFailReason::Syntax)
    f += refuse(tn, t, "(1 ? 2)", MacroFailReason::Syntax)
    f += refuse(tn, t, "(int x)1", MacroFailReason::Syntax)
    f += refuse(tn, t, "1, 2", MacroFailReason::UnsupportedToken)
    f += refuse(tn, t, "x[0]", MacroFailReason::UnknownName)
    f += refuse(tn, t, "(1)[0]", MacroFailReason::UnsupportedToken)
    f += check_refused(
        tn,
        "NOPE",
        run_macro(t, "NOPE"),
        MacroFailReason::NotAMacro,
    )

    return f
}

/// Every row of the work order's value table, plus the edges around each,
/// on LP64 (x86_64 Linux) and LLP64 (x86_64 Windows). Values and types
/// were checked against clang 23 with `static_assert` and `decltype`.
pub fn Test() -> i32 {
    var l = test_target_lp64()
    var w = test_target_llp64()
    var f = common_rows("lp64", l) + common_rows("llp64", w)
    f += expect("lp64", l, "0xC0000005L", "3221225477", "long", 64)
    f += expect("lp64", l, "10035L", "10035", "long", 64)
    f += expect("lp64", l, "(-2147483648)", "-2147483648", "long", 64)
    f += expect("lp64", l, "(1L + 1LL)", "2", "long long", 64)
    f += expect("lp64", l, "(1UL + 1LL)", "2", "unsigned long long", 64)
    f += expect("lp64", l, "(1L + 1U)", "2", "long", 64)
    f += refuse("lp64", l, "1i32", MacroFailReason::BadLiteral)
    f += refuse("lp64", l, "(__int64)1", MacroFailReason::UnknownName)
    f += expect("llp64", w, "0xC0000005L", "3221225477", "unsigned long", 32)
    f += expect("llp64", w, "10035L", "10035", "long", 32)
    f += expect("llp64", w, "(-2147483648)", "-2147483648", "long long", 64)
    f += expect("llp64", w, "(1L + 1LL)", "2", "long long", 64)
    f += expect("llp64", w, "(1UL + 1LL)", "2", "long long", 64)
    f += expect("llp64", w, "(1L + 1U)", "2", "unsigned long", 32)
    f += expect("llp64", w, "(1i8 + 1ui64)", "2", "unsigned long long", 64)
    f += expect(
        "llp64",
        w,
        "(unsigned __int64)1",
        "1",
        "unsigned long long",
        64,
    )

    f += expect("llp64", w, "(__int8)1", "1", "signed char", 8)

    // `#define X 1`, `#undef X`, `#define X 2`: the lookup answers with the
    // definition current at the use.
    var x_body = "1"
    var macros = fn (n: string)|*| -> MacroDef {
        if n == "X" {
            return MacroDef::object(lex_c(*x_body))
        }

        return MacroDef::with_kind(MacroDefKind::NotMacro)
    }

    var lnames = fn (n: string) -> CIdentLookup = fixture_name(n, l)
    var ltypes = fn (n: string) -> CTypeLookup = fixture_type(n, l)
    f += check(
        "lp64",
        "X before #undef",
        evaluate_macro("X", l, macros, lnames, ltypes),
        "1",
        "int",
        32,
    )

    x_body = "2"
    f += check(
        "lp64",
        "X redefined",
        evaluate_macro("X", l, macros, lnames, ltypes),
        "2",
        "int",
        32,
    )

    return f
}
