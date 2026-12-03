/// --- The Kairo Project -------------------- Sema/Verify/NamingStyle.k --- ///
///
/// The naming conventions SC388W reports (variables.mdx, Naming
/// Conventions): variables and functions snake_case, constants
/// UPPER_SNAKE_CASE, types PascalCase.
///
///   \detail
///     Plain functions over a spelling. CxxNameCheck walks the declarations
///     and decides which style a name owes and whether it is checked at all;
///     everything about the case of the letters is here.
///
///     Lenient on purpose: leading and trailing `_` and a `#` escape are
///     not part of the test, digits never matter, only ASCII letters decide.
///       snake_case        no uppercase letter
///       UPPER_SNAKE_CASE  no lowercase letter
///       PascalCase        first letter uppercase, no `_` inside
///     so `HTTPServer`, `T` and `Vec3` are PascalCase, and `N` is both
///     PascalCase and UPPER_SNAKE_CASE.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import AST::ForeignReservedWords::is_cxx_keyword

pub enum NameStyle derives u8 {
    Snake = 0,  ///< variables, parameters, fields, functions.
    UpperSnake, ///< constants.
    Pascal,     ///< types and generic type parameters.
}

/// Which bindings are constants: every `eval` binding, and a `const` at
/// file scope (a script's top level included, its bindings stay globals).
/// A `const` local or field is a variable. The one place that says so:
/// every binding kind asks here.
pub fn binding_name_style(is_eval: bool, is_const: bool, file_scope: bool) -> NameStyle {
    if is_eval || (is_const && file_scope) {
        return NameStyle::UpperSnake
    }

    return NameStyle::Snake
}

/// The message for `what` named `s` when the name breaks `style`, else "".
/// It names the conforming spelling when name_style_suggestion has one.
pub fn name_style_message(const what: string, const s: string, style: NameStyle) -> string {
    if follows_name_style(s, style) {
        return ""
    }

    var msg  = f"{what} '{s}' is not {name_style_word(style)}"
    var good = name_style_suggestion(s, style)
    if !good.is_empty() {
        msg += f"; the convention is '{good}'"
    }

    return msg
}

/// The spelling `s` is renamed to, or "" for none: it must conform, differ
/// from `s` and not be a C++ keyword (which SC004E would refuse).
pub fn name_style_suggestion(const s: string, style: NameStyle) -> string {
    var good = spell_in_name_style(s, style)
    if good.is_empty()
        || good == s
        || !follows_name_style(good, style)
        || is_cxx_keyword(_core(good)) {
        return ""
    }

    return good
}

pub fn name_style_word(style: NameStyle) -> string {
    if style == NameStyle::Snake {
        return "snake_case"
    }

    if style == NameStyle::UpperSnake {
        return "UPPER_SNAKE_CASE"
    }

    return "PascalCase"
}

pub fn follows_name_style(const s: string, style: NameStyle) -> bool {
    var core = _core(s)
    var n    = core.size()
    var seen = false       ///< a letter came before: `_` after one is inside the name.
    for var i: usize = 0; i < n; ++i {
        var c = core.data()[i]
        if style == NameStyle::Snake && _upper(c) {
            return false
        }

        if style == NameStyle::UpperSnake && _lower(c) {
            return false
        }

        if style == NameStyle::Pascal {
            if !seen && _lower(c) {
                return false
            }

            if c == ('_' as u8) {
                return false
            }
        }

        if _upper(c) || _lower(c) {
            seen = true
        }
    }

    return true
}

/// `s` respelled in `style`, its leading `_`/`#` and trailing `_` kept.
/// Words split at `_`, at a lowercase letter or digit followed by an
/// uppercase one, and before the last capital of a run followed by a
/// lowercase letter (`HTTPServer` is `HTTP` `Server`).
pub fn spell_in_name_style(const s: string, style: NameStyle) -> string {
    var n            = s.size()
    var start        = _lead(s)
    var end          = n - _trail(s, start)
    var out:  string = ""
    out += s[0..start]
    if style == NameStyle::Pascal {
        _pascal_words(s, start, end, &out)
    } else {
        _snake_words(s, start, end, style == NameStyle::UpperSnake, &out)
    }

    out += s[end..n]
    return out
}

priv fn _snake_words(const s: string, start: usize, end: usize, upper: bool, out: *string) {
    var at_sep = true ///< the last byte written is a separator, or nothing was.
    for var i: usize = start; i < end; ++i {
        var c = s.data()[i]
        if c == ('_' as u8) {
            if !at_sep {
                out->push('_' as u8)
                at_sep = true
            }

            continue
        }

        if _upper(c) && i > start && !at_sep {
            var p      = s.data()[i - 1]
            var next_l = i + 1 < end && _lower(s.data()[i + 1])
            if _lower(p) || _digit(p) || (_upper(p) && next_l) {
                out->push('_' as u8)
            }
        }

        if upper && _lower(c) {
            out->push(c - ('a' as u8) + ('A' as u8))
        } else if !upper && _upper(c) {
            out->push(c - ('A' as u8) + ('a' as u8))
        } else {
            out->push(c)
        }

        at_sep = false
    }
}

/// Each `_`-separated segment starts uppercase; a segment with no
/// lowercase letter (`MAX`) keeps only its first capital, any other keeps
/// its inner capitals (`httpServer` is `HttpServer`).
priv fn _pascal_words(const s: string, start: usize, end: usize, out: *string) {
    var i = start
    while i < end {
        if s.data()[i] == ('_' as u8) {
            i++
            continue
        }

        var j         = i
        var has_lower = false
        while j < end && s.data()[j] != ('_' as u8) {
            has_lower = has_lower || _lower(s.data()[j])
            j++
        }

        for var k: usize = i; k < j; ++k {
            var c = s.data()[k]
            if k == i && _lower(c) {
                out->push(c - ('a' as u8) + ('A' as u8))
            } else if k > i && !has_lower && _upper(c) {
                out->push(c - ('A' as u8) + ('a' as u8))
            } else {
                out->push(c)
            }
        }

        i = j
    }
}

/// `s` without its leading `_`/`#` and trailing `_`: the part the
/// convention is about.
priv fn _core(const s: string) -> string {
    var start        = _lead(s)
    var end          = s.size() - _trail(s, start)
    var r:    string = ""
    r += s[start..end]
    return r
}

priv fn _lead(const s: string) -> usize {
    var i: usize = 0
    while i < s.size() && (s.data()[i] == ('_' as u8) || s.data()[i] == ('#' as u8)) {
        i++
    }

    return i
}

/// Trailing `_` count, never reaching back past `start`.
priv fn _trail(const s: string, start: usize) -> usize {
    var k: usize = 0
    while s.size() - k > start && s.data()[s.size() - k - 1] == ('_' as u8) {
        k++
    }

    return k
}

priv fn _upper(c: u8) -> bool {
    return c >= ('A' as u8) && c <= ('Z' as u8)
}

priv fn _lower(c: u8) -> bool {
    return c >= ('a' as u8) && c <= ('z' as u8)
}

priv fn _digit(c: u8) -> bool {
    return c >= ('0' as u8) && c <= ('9' as u8)
}
