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
import AST::Node::Declarations::FunctionDecl
import Interop::Clang::Subtarget::{
    TargetFamily,
    feature_words,
    find_target_level,
    join_words,
    subtarget_feature_names,
    subtarget_features,
    target_family,
}
import Sema::Foreign::ForeignInstantiate::ForeignInstantiate
import Sema::SemaContext::SemaContext
import Support::Ascii::{
    split,
    trim,
}

/// A target string read by the target string grammar, before any feature name is
/// checked against the target.
pub class TargetParse {
    /// The feature elements, in order, each once.
    pub var names: [string]
    /// The `arch=` level, or "".
    pub var level: string
    /// The grammar's errors (the target-string texts), in order.
    pub var errors: [string]
    /// A second `arch=`.
    pub var twice_arch: bool = false
}

/// `text` by the target string grammar: elements separated by commas, each a feature
/// name or one `arch=<level>`. Spaces, `+` and anything else a name cannot
/// hold stay in the name, which the target then does not know.
pub fn parse_target_text(const text: string) -> TargetParse {
    var p = TargetParse{}
    if text.is_empty() {
        p.errors.push("'@target' has an empty feature name")
        return p
    }

    var parts = split(text, ',' as u8, true)
    if text.data()[text.size() - 1] == (',' as u8) {
        parts.push("")
    }

    for var e in parts {
        if e.is_empty() {
            if !("'@target' has an empty feature name" in p.errors) {
                p.errors.push("'@target' has an empty feature name")
            }

            continue
        }

        if e.starts_with("arch=") {
            if !p.level.is_empty() {
                p.twice_arch = true
                continue
            }

            p.level = e.subslice(5, e.size() - 5)
            if p.level.is_empty() {
                p.errors.push("'@target' has an empty feature name")
            }

            continue
        }

        if e.starts_with("cpu=") || e.starts_with("tune=") {
            p.errors.push("'@target' does not take 'cpu=' or 'tune='")
            continue
        }

        if e.starts_with("no-") {
            p.errors.push(
                f"'@target' only adds features: '{e}' is not accepted",
            )

            continue
        }

        if e in p.names {
            p.errors.push(f"target feature '{e}' is named twice")
            continue
        }

        p.names.push(e.copy())
    }

    return p
}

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

    var w = target_words(sc)
    if !w.ok {
        return out
    }

    var known = subtarget_feature_names(w.triple)
    for var n in expand_target_text(text, w.triple) {
        if n in known {
            out.push(n.copy())
        }
    }

    return out
}

/// What the target string `text` adds on `triple`, by the grammar and the
/// levels table alone: its feature names, then its level's features. No
/// name is checked against the target (TargetCheck has done that).
pub fn expand_target_text(const text: string, const triple: string) -> [string] {
    var p   = parse_target_text(text)
    var out = p.names.copy()
    if p.level.is_empty() {
        return out
    }

    var lv = find_target_level(target_family(triple), p.level)
    if lv == null {
        return out
    }

    for const *n in unwrap!(lv).adds {
        if !(*n in out) {
            out.push(n->copy())
        }
    }

    return out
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

    var known = subtarget_feature_names(w.triple)
    for var n in expand_target_text(text, w.triple) {
        if n in known {
            out.push(n.copy())
        }
    }

    return out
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
