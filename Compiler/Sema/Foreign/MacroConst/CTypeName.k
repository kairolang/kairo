/// --- The Kairo Project ---------- Sema/Foreign/MacroConst/CTypeName.k --- ///
///
/// The type name inside a parenthesis, `(unsigned long long)` or
/// `(my_t)`: whether the parenthesis is a cast, and to what.
///
///   \detail
///     After flattening, `(X)` is a cast only if X is a type name. The
///     builtin keyword types are decided here from the target description,
///     in any order C allows (`long unsigned int`, `signed char`,
///     `short int`, `unsigned`), along with `_Bool` / `bool` and, with
///     Microsoft extensions, `__int8` `__int16` `__int32` (clang's aliases
///     of char, short and int) and `__int64` (a long long width). A plain
///     `char` is the target's plain char. Everything else, a typedef or an
///     elaborated `enum E`, is the type callback's to answer; a name it does
///     not know as a type makes the parenthesis an ordinary one, so
///     `((E1)-1)` with E1 an enum constant is a subtraction.
///
///     A pointer declarator, `void`, a floating type or a struct or union
///     tag makes a type that is no integer, and a cast to it is not
///     importable. A parenthesis that starts like a type name but is not
///     one (`(int x)`, `(signed char long)`) is not an expression.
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
import Sema::Foreign::MacroConst::CTypes::{
    CIntType,
    CRank,
    CTarget,
    test_target_llp64,
    test_target_lp64,
}
import Sema::Foreign::MacroConst::Lookup::{
    CTypeLookup,
    CTypeLookupKind,
    TypeLookupFn,
}
import Sema::Foreign::MacroConst::TestFixture::{
    fixture_type,
    lex_c,
}
import std::io

/// What parse_type_name found at a parenthesis.
pub struct CTypeName {
    pub var end:   usize           = 0 ///< the closing `)`, when it is a type name
    pub var ty:    CIntType
    pub var kind:  CTypeLookupKind = CTypeLookupKind::NotAType
    pub var error: bool            = false ///< it starts as a type name and does not end as one
}

/// The counts of each builtin specifier keyword in one type name.
struct Specifiers {
    var n_signed:   u32 = 0
    var n_unsigned: u32 = 0
    var n_char:     u32 = 0
    var n_short:    u32 = 0
    var n_int:      u32 = 0
    var n_long:     u32 = 0
    var n_bool:     u32 = 0
    var n_other:    u32 = 0 ///< void and the floating types
    var n_tag:      u32 = 0 ///< struct, union, class
}

/// Counts `w` into `sp` when it is a builtin specifier keyword.
priv fn count_specifier(const w: string, t: CTarget, @inout sp: Specifiers) -> bool {
    if w == "signed" || w == "__signed" || w == "__signed__" {
        sp.n_signed += 1
    } else if w == "unsigned" {
        sp.n_unsigned += 1
    } else if w == "char" || (t.ms_ext && w == "__int8") {
        sp.n_char += 1
    } else if w == "short" || (t.ms_ext && w == "__int16") {
        sp.n_short += 1
    } else if w == "int" || (t.ms_ext && w == "__int32") {
        sp.n_int += 1
    } else if w == "long" {
        sp.n_long += 1
    } else if t.ms_ext && w == "__int64" {
        sp.n_long += 2
    } else if w == "_Bool" || w == "bool" {
        sp.n_bool += 1
    } else if w == "void" || w == "float" || w == "double" || w == "_Float16" || w == "__float128" {
        sp.n_other += 1
    } else {
        return false
    }

    return true
}

priv fn is_qualifier(const w: string) -> bool {
    return w == "const" || w == "volatile"
}

/// A keyword that can only begin a type name: a value never starts with
/// one, so a body that is one of these is no expression.
pub fn is_type_keyword(const w: string, t: CTarget) -> bool {
    var sp = Specifiers{}
    return count_specifier(w, t, &sp)
        || is_qualifier(w)
        || w == "struct"
        || w == "union"
        || w == "class"
        || w == "enum"
}

/// The integer type the counted keywords spell, or `error` when C allows
/// no such combination.
priv fn builtin_type(sp: Specifiers, t: CTarget) -> CTypeName {
    var r = CTypeName{}
    r.kind = CTypeLookupKind::Integer
    var is_signed = sp.n_unsigned == 0
    if sp.n_signed + sp.n_unsigned > 1 {
        r.error = true
    } else if sp.n_bool > 0 {
        r.error = sp.n_bool > 1
            || sp.n_signed + sp.n_unsigned + sp.n_char + sp.n_short + sp.n_int + sp.n_long > 0
        r.ty = t.of(CRank::Bool, false)
    } else if sp.n_char > 0 {
        r.error = sp.n_char > 1 || sp.n_short + sp.n_int + sp.n_long > 0
        r.ty = if (sp.n_signed + sp.n_unsigned == 0) => (t.plain_char())
               else => (t.of(CRank::Char, is_signed))
    } else if sp.n_short > 0 {
        r.error = sp.n_short > 1 || sp.n_long > 0 || sp.n_int > 1
        r.ty    = t.of(CRank::Short, is_signed)
    } else if sp.n_long > 0 {
        r.error = sp.n_long > 2 || sp.n_int > 1
        r.ty = t.of(
            if (sp.n_long == 1) => (CRank::Long) else => (CRank::LongLong),
            is_signed,
        )
    } else {
        r.error = sp.n_int > 1
        r.ty    = t.of(CRank::Int, is_signed)
    }

    return r
}

priv fn failed() -> CTypeName {
    var r = CTypeName{}
    r.error = true
    return r
}

priv fn is_punct(const toks: [CToken], i: usize, const p: string) -> bool {
    return i < toks.size() && toks[i].kind == CTokenKind::Punct && toks[i].text == p
}

/// The type name that starts at `at`, the token after a `(`.
pub fn parse_type_name(const toks: [CToken],
                       at:         usize,
                       t:          CTarget,
                       types:      TypeLookupFn) -> CTypeName {
    var sp        = Specifiers{}
    var named     = CTypeLookup{}
    var has_named = false
    var any       = false
    var i         = at
    while i < toks.size() && toks[i].kind == CTokenKind::Ident {
        var w = toks[i].text.copy()
        if is_qualifier(w) {
            i += 1
            continue
        }

        if count_specifier(w, t, &sp) {
            any = true
            i += 1
            continue
        }

        if w == "struct" || w == "union" || w == "class" {
            sp.n_tag += 1
            any = true
            i += 1
            if i < toks.size() && toks[i].kind == CTokenKind::Ident {
                i += 1
            }

            continue
        }

        if w == "enum" {
            if has_named || any || i + 1 >= toks.size() || toks[i + 1].kind != CTokenKind::Ident {
                return failed()
            }

            named = types("enum " + toks[i + 1].text)
            if named.kind == CTypeLookupKind::NotAType {
                return failed()
            }

            has_named = true
            i += 2
            continue
        }

        if any || has_named {
            break
        }

        named = types(w)
        if named.kind == CTypeLookupKind::NotAType {
            if i == at {
                return CTypeName{}
            }

            return failed()
        }

        has_named = true
        i += 1
    }

    if !any && !has_named {
        return CTypeName{}
    }

    var pointer = false
    while i < toks.size() {
        if is_punct(toks, i, "*") {
            pointer = true
        } else if toks[i].kind != CTokenKind::Ident || !is_qualifier(toks[i].text) {
            break
        }

        i += 1
    }

    if !is_punct(toks, i, ")") || (has_named && any) {
        return failed()
    }

    var r = CTypeName{}
    if has_named {
        r.kind = named.kind
        r.ty   = named.ty
    } else if sp.n_other > 0 || sp.n_tag > 0 {
        r.kind = CTypeLookupKind::NonInteger
    } else {
        r = builtin_type(sp, t)
    }

    if pointer {
        r.kind = CTypeLookupKind::NonInteger
    }

    r.end = i
    return r
}

priv fn expect(const tn:   string,
               t:          CTarget,
               const text: string,
               const want: string,
               bits:       u32) -> i32 {
    var toks = lex_c(text)
    var r = parse_type_name(
        toks,
        1,
        t,
        fn (n: string) -> CTypeLookup = fixture_type(n, t),
    )

    var got = ""
    if r.error {
        got = "error"
    } else if r.kind == CTypeLookupKind::NotAType {
        got = "not a type"
    } else if r.kind == CTypeLookupKind::NonInteger {
        got = "non-integer"
    } else {
        got = r.ty.name()
    }

    var got_bits = if (r.kind == CTypeLookupKind::Integer && !r.error) => (r.ty.bits) else => (0)
    if got != want
        || got_bits != bits
        || (r.kind != CTypeLookupKind::NotAType && !r.error && r.end + 1 != toks.size()) {
        io::println(
            f"CTypeName {tn}: {text}: got {got} ({got_bits} bits), expected {want} ({bits} bits)",
        )

        return 1
    }

    return 0
}

priv fn common_rows(const tn: string, t: CTarget) -> i32 {
    var f = 0
    f += expect(tn, t, "(unsigned long long)", "unsigned long long", 64)
    f += expect(tn, t, "(long long unsigned int)", "unsigned long long", 64)
    f += expect(tn, t, "(signed char)", "signed char", 8)
    f += expect(tn, t, "(unsigned char)", "unsigned char", 8)
    f += expect(tn, t, "(char)", "signed char", 8)
    f += expect(tn, t, "(short int)", "short", 16)
    f += expect(tn, t, "(unsigned)", "unsigned int", 32)
    f += expect(tn, t, "(signed)", "int", 32)
    f += expect(tn, t, "(const int)", "int", 32)
    f += expect(tn, t, "(long int)", "long", t.long_bits)
    f += expect(tn, t, "(_Bool)", "bool", 8)
    f += expect(tn, t, "(bool)", "bool", 8)
    f += expect(tn, t, "(my_t)", "unsigned short", 16)
    f += expect(tn, t, "(const my_t)", "unsigned short", 16)
    f += expect(tn, t, "(enum color)", "unsigned int", 32)
    f += expect(tn, t, "(my_t *)", "non-integer", 0)
    f += expect(tn, t, "(void*)", "non-integer", 0)
    f += expect(tn, t, "(void)", "non-integer", 0)
    f += expect(tn, t, "(double)", "non-integer", 0)
    f += expect(tn, t, "(long double)", "non-integer", 0)
    f += expect(tn, t, "(struct s *)", "non-integer", 0)
    f += expect(tn, t, "(ptr_t)", "non-integer", 0)
    f += expect(tn, t, "(E1)", "not a type", 0)
    f += expect(tn, t, "(1)", "not a type", 0)
    f += expect(tn, t, "(int x)", "error", 0)
    f += expect(tn, t, "(signed unsigned)", "error", 0)
    f += expect(tn, t, "(long long long)", "error", 0)
    f += expect(tn, t, "(short long)", "error", 0)
    f += expect(tn, t, "(char int)", "error", 0)
    f += expect(tn, t, "(my_t int)", "error", 0)
    f += expect(tn, t, "(enum nothing)", "error", 0)
    f += expect(tn, t, "(int[2])", "error", 0)
    return f
}

pub fn Test() -> i32 {
    var l = test_target_lp64()
    var w = test_target_llp64()
    var f = common_rows("lp64", l) + common_rows("llp64", w)
    f += expect("llp64", w, "(unsigned __int64)", "unsigned long long", 64)
    f += expect("llp64", w, "(__int64)", "long long", 64)
    f += expect("llp64", w, "(__int8)", "signed char", 8)
    f += expect("llp64", w, "(unsigned __int8)", "unsigned char", 8)
    f += expect("llp64", w, "(__int16)", "short", 16)
    f += expect("llp64", w, "(__int32)", "int", 32)
    f += expect("lp64", l, "(__int64)", "not a type", 0)
    return f
}
