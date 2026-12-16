/// --- The Kairo Project ---------------- Sema/Type/TargetFeatures.k --- ///
///
/// The target features a function is built with: its file's level `B` and
/// `FS(f)`, `B` plus what its `@target` adds and what that implies.
///
///   \detail
///     `B` is the compile line's CPU and feature words (`--target`,
///     `--march`, `--mcpu`, `--mfeatures`), as the backend makes its
///     subtarget from them. A `@target("avx2,fma")` string adds features:
///     each named one, and an `arch=<level>` element's features from the
///     levels table (Interop/Clang/Subtarget.k). Implication and validity
///     are the backend's; nothing here keeps a feature table. Every set is
///     the backend's enabled feature names, sorted.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "vector"

import AST::AttrFacts::AttrFacts
import AST::DeclFacts::{
    decl_is_imported,
    tu_of,
}
import AST::Node::Base::Decl
import AST::Node::CanonicalNodes::{
    BuiltinKind,
    builtin_info,
}
import AST::Node::Declarations::FunctionDecl
import Diagnostic::Registry::DiagID
import Interop::Clang::Subtarget::{
    TargetFamily,
    feature_words,
    join_words,
    line_feature_names,
    subtarget_feature_names,
    subtarget_features,
    target_family,
}
import Location::SourceRange::SourceRange
import Sema::Foreign::ForeignInstantiate::ForeignInstantiate
import Sema::SemaContext::SemaContext
import Support::Ascii::{
    split,
    trim,
}
import Support::NullAddr::is_null_addr

/// The compile line's target words: triple, CPU and feature words.
pub class TargetWords {
    pub var triple: string
    pub var cpu:    string
    pub var feats:  string
    /// False when no oracle answers (a hand-built invocation): every check
    /// that needs the target stands down.
    pub var ok: bool = false
}

/// `sc`'s compile line, as the backend makes its subtarget from it.
pub fn target_words(sc: *SemaContext) -> TargetWords {
    var w = TargetWords{}
    if sc->builtins == &null {
        return w
    }

    w.ok = unwrap!(sc->builtins)->target_words(&w.triple, &w.cpu, &w.feats)
    if w.triple.is_empty() {
        w.ok = false
    }

    return w
}

/// The compile's family, Other when the target is not known.
pub fn compile_family(sc: *SemaContext) -> TargetFamily {
    var w = target_words(sc)
    if !w.ok {
        return TargetFamily::Other
    }

    return target_family(w.triple)
}

/// Whether an f80 is missing only because the compile's floats are soft: the
/// target's `long double` is x87 extended, and no x87 code may be emitted.
pub fn soft_f80(sc: *SemaContext) -> bool {
    if is_null_addr(sc->ctx) || is_null_addr(sc->ctx->ci) {
        return false
    }

    var *ci = sc->ctx->ci
    return ci->soft_float() && ci->target.long_double_is_x87
}

/// P003E at `range` for `what`, an f80 or C's `long double`, where soft_f80.
pub fn refuse_soft_f80(sc: *SemaContext, range: SourceRange, const what: string) {
    sc->diag->report(
        DiagID::P003E,
        range.start,
        f"{what} needs x87, which {sc->ctx->ci->soft_float_option()} turns off",
    ).first(range)->note(
        range.start,
        f"the effective target is '{sc->ctx->ci->target.describe()}'; with {sc->ctx->ci->soft_float_option()} its f32 and f64 are computed in integer registers, and nothing computes x87's 80-bit format there",
    )->note(
        range.start,
        f"use 'f64', or build without {sc->ctx->ci->soft_float_option()}; see --explain P003E",
    )->emit()
}

/// Whether the compile has the float format `bk`, with P003E at `range` when
/// it does not. Asked of f16 and bf16, which x86 has without SSE2 only where
/// floats are soft, and f16 in 32-bit x87 code too (ClangFloat128.hh), and of
/// f80 where floats are soft. Every
/// spelling that gives a value one of them asks (the type, a literal's suffix,
/// `f16::MAX`), so a program that names none never hears of it.
pub fn has_float_format(sc: *SemaContext, bk: BuiltinKind, range: SourceRange) -> bool {
    if bk == BuiltinKind::F80 && soft_f80(sc) {
        refuse_soft_f80(sc, range, "'f80'")
        return false
    }

    if bk != BuiltinKind::F16 && bk != BuiltinKind::BF16 {
        return true
    }

    if is_null_addr(sc->ctx)
        || is_null_addr(sc->ctx->ci)
        || !sc->ctx->ci->target.no_sse2
        || sc->ctx->ci->soft_float()
        || (bk == BuiltinKind::F16 && !sc->ctx->ci->target.is_x86_64) {
        return true
    }

    var *ci  = sc->ctx->ci
    var sp   = builtin_info(bk)->spelling.copy()
    var why  = f"the effective target is '{ci->target.describe()}', compiled without SSE2"
    var lift = "build for a CPU that has SSE2 (--mcpu=pentium4 or later)"
    if ci->codegen.kernel_mode {
        why += ": --kernel-mode turns it off"
        lift = "build without --kernel-mode"
    }

    sc->diag->report(
        DiagID::P003E,
        range.start,
        f"'{sp}' needs SSE2, which this compile does not have",
    ).first(range)->note(range.start, why)->note(
        range.start,
        f"compute in 'f32' and store the encoding in a 'u16', or {lift}; see --explain P003E",
    )->emit()
    return false
}

/// Whether `f` carries a `@target` (on any declaration of its chain or its
/// pattern) or is declared in a file with a `@set_file_target` line; cheap,
/// no target query.
pub fn has_target(f: *FunctionDecl?) -> bool {
    if AttrFacts::target_entry(f) != &null {
        return true
    }

    return !file_line_text(f).is_empty()
}

/// The `@set_file_target` string of the file declaring `d`, "" without one.
pub fn file_line_text(d: *Decl?) -> string {
    if d == &null {
        return ""
    }

    var *tu? = tu_of(unwrap!(d)->semantic_dc)
    if tu == &null {
        tu = tu_of(unwrap!(d)->lexical_dc)
    }

    if tu == &null {
        return ""
    }

    return unwrap!(tu)->file_target.copy()
}

/// The features an imported function's own target attribute adds (its
/// `+name` and plain-name elements), and in `always_inline` whether the
/// backend must inline it. Empty for a Kairo function.
pub fn imported_target(f: *FunctionDecl?, @inout always_inline: bool) -> [string] {
    var out: [string]
    (always_inline) = false
    if f == &null || !decl_is_imported(f) {
        return out
    }

    var text = ForeignInstantiate::decl_target(unwrap!(f), &always_inline)
    for var e in split(text, ',' as u8, false) {
        var n = trim(e)
        if n.starts_with("+") {
            n = n.subslice(1, n.size() - 1)
        }

        if n.is_empty() || n.starts_with("no-") || "=" in n {
            continue
        }

        if !(n in out) {
            out.push(n.copy())
        }
    }

    return out
}

/// The backend feature names `f`'s `@target` adds: its named features the
/// target knows, then its level's. For an imported function, its own
/// target attribute's (imported_target). Empty without either.
pub fn target_adds(sc: *SemaContext, f: *FunctionDecl?) -> [string] {
    var line = file_line_adds(sc, f)
    var own  = _own_adds(sc, f)
    for const *n in own {
        if !(*n in line) {
            line.push(n->copy())
        }
    }

    return line
}

/// What `f`'s own `@target` (or an imported function's attribute) adds.
priv fn _own_adds(sc: *SemaContext, f: *FunctionDecl?) -> [string] {
    var out: [string]
    var text          = AttrFacts::target_text(f)
    if text.is_empty() {
        var forced = false
        var named  = imported_target(f, &forced)
        if named.is_empty() {
            return out
        }

        var w = target_words(sc)
        if !w.ok {
            return out
        }

        var known = subtarget_feature_names(w.triple)
        for const *n in named {
            if *n in known {
                out.push(n->copy())
            }
        }

        return out
    }

    return _known_adds(sc, text)
}

/// What the `@set_file_target` line of the file declaring `d` adds,
/// its names the target knows; none when that file has no line.
pub fn file_line_adds(sc: *SemaContext, d: *Decl?) -> [string] {
    var out: [string]
    if d == &null {
        return out
    }

    var *tu? = tu_of(unwrap!(d)->semantic_dc)
    if tu == &null {
        tu = tu_of(unwrap!(d)->lexical_dc)
    }

    if tu == &null || unwrap!(tu)->file_target.is_empty() {
        return out
    }

    return _known_adds(sc, unwrap!(tu)->file_target)
}

/// What the line of the file being checked adds; none without one.
pub fn this_file_line_adds(sc: *SemaContext) -> [string] {
    var out: [string]
    var *tu?          = sc->tu
    if tu == &null || unwrap!(tu)->file_target.is_empty() {
        return out
    }

    return _known_adds(sc, unwrap!(tu)->file_target)
}

/// What `text` adds that the target knows.
priv fn _known_adds(sc: *SemaContext, const text: string) -> [string] {
    var out: [string]
    var w             = target_words(sc)
    if !w.ok {
        return out
    }

    return line_feature_names(text, w.triple)
}

/// `B`: every feature the file's level has on, the compile line's and its
/// `@set_file_target` line's.
pub fn level_set(sc: *SemaContext) -> [string] {
    var none: [string]
    return level_set_with(sc, none)
}

/// The compile line's level alone, without any file's line: what a file
/// with no line is built at.
pub fn line_level_set(sc: *SemaContext) -> [string] {
    var w = target_words(sc)
    if !w.ok {
        var none: [string]
        return none
    }

    return subtarget_features(w.triple, w.cpu, w.feats)
}

/// The compile line's level with the features `adds` (and what they
/// imply), without any file's line.
pub fn level_set_with_words(sc: *SemaContext, const adds: [string]) -> [string] {
    var w = target_words(sc)
    if !w.ok {
        var none: [string]
        return none
    }

    return subtarget_features(
        w.triple,
        w.cpu,
        join_words(w.feats, feature_words(adds)),
    )
}

/// `B` with the features `adds` added, and what they imply.
pub fn level_set_with(sc: *SemaContext, const adds: [string]) -> [string] {
    var w = target_words(sc)
    if !w.ok {
        var none: [string]
        return none
    }

    var all = this_file_line_adds(sc)
    for const *a in adds {
        if !(*a in all) {
            all.push(a->copy())
        }
    }

    return subtarget_features(
        w.triple,
        w.cpu,
        join_words(w.feats, feature_words(all)),
    )
}

/// `FS(f)`: `B` for a null `f` (a closure, code outside any function).
/// A Kairo function: the compile line, its declaring file's line and its
/// own `@target`, never the checked file's line, since an `inline`
/// body or generic instance from another file is built with exactly that
/// in every object (Speller::fn_attrs). An imported C function: this
/// file's `B` plus its own attribute.
pub fn fn_set(sc: *SemaContext, f: *FunctionDecl?) -> [string] {
    if f == &null || decl_is_imported(f) {
        return level_set_with(sc, target_adds(sc, f))
    }

    return level_set_with_words(sc, target_adds(sc, f))
}

/// The names in `a` that `b` lacks, in `a`'s order.
pub fn set_minus(const a: [string], const b: [string]) -> [string] {
    var out: [string]
    for const *n in a {
        if !(*n in b) {
            out.push(n->copy())
        }
    }

    return out
}

/// `names` as a message lists them: `'avx2'`, `'avx2' and 'fma'`.
pub fn quoted_list(const names: [string]) -> string {
    var out = ""
    for var i: usize = 0; i < names.size(); ++i {
        if i > 0 {
            out += if (i + 1 == names.size()) => (" and ") else => ", "
        }

        out += "'" + names[i] + "'"
    }

    return out
}
