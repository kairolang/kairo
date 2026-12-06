/// --- The Kairo Project --------- Sema/Foreign/MacroConst/MacroFacts.k --- ///
///
/// What one file's C macro uses need from its header set, copied out of
/// clang (MacroSource) so the flattener and the evaluator run with no lock
/// and no clang type: each name's macro as the file's ffi closure sees it,
/// the enumerators and type names the bodies reach, the target, and where
/// every directive and declaration a diagnostic names was written.
///
///   \detail
///     Visibility is rule A: a name's definition is the newest `#define` or
///     `#undef` of it located in the file's ffi closure. Nested names follow
///     the same rule, so two files sharing one set can read one name
///     differently, and the facts belong to one file.
///
///     The answers to the evaluator's three callbacks (Lookup.k) come from
///     macro_def, ident and type_name. A name the closure cannot see answers
///     as unknown there; its fact keeps why, and where the definition it
///     cannot see is, for the note.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import Location::SourceRange::SourceRange
import Sema::Foreign::MacroConst::CToken::CToken
import Sema::Foreign::MacroConst::CTypes::{
    CRank,
    CTarget,
    CValue,
}
import Sema::Foreign::MacroConst::Lookup::{
    CIdentLookup,
    CTypeLookup,
    MacroDef,
    MacroDefKind,
}

/// Where a directive or a declaration was written.
pub struct CSite {
    /// The name as written there; invalid in a file with no Kairo fid.
    pub var range: SourceRange
    /// The header's Kairo fid; 0 for none (the predefines buffer).
    pub var kfid: u32 = 0
    /// clang's name for the file: a header's path, or `<built-in>`.
    pub var path: string
    /// In the predefines buffer (`<built-in>`, `<command line>`), or a
    /// builtin macro with no location (`__LINE__`). Never in a closure.
    pub var predefined: bool = false
}

pub enum CDirectiveKind derives u8 {
    Define = 0,
    Undef,
}

pub struct CDirective {
    pub var kind: CDirectiveKind = CDirectiveKind::Define
    pub var site: CSite
}

/// What a name is as a macro to one file.
pub enum MacroVisibility derives u8 {
    NotMacro = 0, ///< no `#define` of the name anywhere: the unknown-macro error
    ObjectLike, ///< the chosen directive is an object-like `#define`; `body` holds it
    FunctionLike, ///< the chosen directive is a function-like `#define`
    Undefined, ///< the chosen directive is an `#undef`: not defined for this file
    OutsideOnly, ///< no directive in the closure; `outside` is the newest `#define` in a header outside it
    PredefinedOnly, ///< no directive in the closure, and every `#define` is predefined; `outside` is the newest
    HeadersFailed, ///< the set's headers did not compile, and the name was defined there
}

pub struct MacroFact {
    pub var name: string
    pub var vis:  MacroVisibility = MacroVisibility::NotMacro
    /// ObjectLike: the replacement list.
    pub var body: [CToken]
    /// ObjectLike, FunctionLike, Undefined: the chosen directive.
    pub var def: CSite
    /// OutsideOnly, PredefinedOnly: the definition this file cannot see.
    pub var outside: CSite
    /// ObjectLike, FunctionLike, Undefined: the directives outside the
    /// closure that are newer than the chosen one, newest first, without a
    /// `#define` token-identical to the chosen one. Non-empty means another
    /// header redefines or undefines the name after the definition used.
    pub var passed: [CDirective]
}

/// Whether a declaration found by name is the file's to read.
pub enum CDeclVisibility derives u8 {
    None = 0, ///< no such declaration, or none the evaluator can use
    Visible,  ///< declared in a header of the closure
    Outside,  ///< declared only in headers outside the closure; `site` is one
}

/// An identifier a body reaches, as a value and as a type name. An
/// elaborated `enum E` is a fact of its own, named `"enum E"`, with only
/// the type side filled, as the type callback asks for it.
pub struct IdentFact {
    pub var name: string
    /// An enumerator: its value, in its enum's promotion type.
    pub var value_vis:  CDeclVisibility = CDeclVisibility::None
    pub var value:      CValue
    pub var value_site: CSite
    /// A typedef or an enum (a record answers NonInteger).
    pub var type_vis:  CDeclVisibility = CDeclVisibility::None
    pub var type_:     CTypeLookup
    pub var type_site: CSite
}

pub enum MacroSourceState derives u8 {
    Ready = 0,     ///< copied from a live instance
    HeadersFailed, ///< the set's headers did not compile: only NotMacro and HeadersFailed facts
    Unavailable,   ///< the set has no instance and no record of its macros: every fact NotMacro
}

pub struct MacroFacts {
    pub var state:  MacroSourceState = MacroSourceState::Ready
    pub var target: CTarget
    /// Bit `r` (a CRank) set: that rank's type, signed or unsigned, is not
    /// the one Kairo spells its width with (TypeImport::is_int_alias).
    pub var alias_signed:   u8 = 0
    pub var alias_unsigned: u8 = 0
    /// One per name asked for and per name a copied body reaches.
    pub var macros: [MacroFact]
    /// One per identifier a copied body reaches, and per `enum E` in one.
    pub var idents: [IdentFact]
    /// Name -> first index in `macros` / `idents`, filled up to
    /// `macros_seen` / `idents_seen` entries on demand (a lookup is O(1),
    /// the facts are only ever appended to).
    var macro_at:    {string: usize}
    var ident_at:    {string: usize}
    var macros_seen: usize
    var idents_seen: usize
}

extend CSite impl Copyable {
    pub fn copy(const self) -> CSite {
        return CSite {
            range:      self.range,
            kfid:       self.kfid,
            path:       self.path.copy(),
            predefined: self.predefined,
        }
    }
}

extend CDirective impl Copyable {
    pub fn copy(const self) -> CDirective {
        return CDirective { kind: self.kind, site: self.site.copy() }
    }
}

extend MacroFacts {
    /// The fact for `name`; null for a name nothing asked for or reached.
    pub fn macro_fact(self, const name: string) -> *MacroFact? {
        for ; self.macros_seen < self.macros.size(); ++self.macros_seen {
            var *m = &self.macros[self.macros_seen]
            if self.macro_at.get(m->name) == null {
                self.macro_at.insert(m->name.copy(), self.macros_seen)
            }
        }

        var hit? = self.macro_at.get(name)
        if hit == null {
            return null
        }

        const at: *const usize = hit
        return &self.macros[*at]
    }

    pub fn ident_fact(self, const name: string) -> *IdentFact? {
        for ; self.idents_seen < self.idents.size(); ++self.idents_seen {
            var *d = &self.idents[self.idents_seen]
            if self.ident_at.get(d->name) == null {
                self.ident_at.insert(d->name.copy(), self.idents_seen)
            }
        }

        var hit? = self.ident_at.get(name)
        if hit == null {
            return null
        }

        const at: *const usize = hit
        return &self.idents[*at]
    }

    /// The macro callback: only an object-like or function-like definition
    /// the closure sees is a macro; every other fact reads as no macro, so
    /// the name stays an identifier for the name callback.
    pub fn macro_def(self, const name: string) -> MacroDef {
        var *f? = self.macro_fact(name)
        if f == null {
            return MacroDef::with_kind(MacroDefKind::NotMacro)
        }

        if unwrap!(f)->vis == MacroVisibility::FunctionLike {
            return MacroDef::with_kind(MacroDefKind::FunctionLike)
        }

        if unwrap!(f)->vis != MacroVisibility::ObjectLike {
            return MacroDef::with_kind(MacroDefKind::NotMacro)
        }

        var body: [CToken]
        for var i: usize = 0; i < unwrap!(f)->body.size(); ++i {
            body.push(unwrap!(f)->body[i].copy())
        }

        return MacroDef::object(body)
    }

    /// The name callback: a visible enumerator's value.
    pub fn ident(self, const name: string) -> CIdentLookup {
        var *f? = self.ident_fact(name)
        if f == null || unwrap!(f)->value_vis != CDeclVisibility::Visible {
            return CIdentLookup{}
        }

        return CIdentLookup::of(unwrap!(f)->value)
    }

    /// The type callback: a visible typedef's or enum's type.
    pub fn type_name(self, const name: string) -> CTypeLookup {
        var *f? = self.ident_fact(name)
        if f == null || unwrap!(f)->type_vis != CDeclVisibility::Visible {
            return CTypeLookup{}
        }

        return unwrap!(f)->type_
    }

    /// Whether the C type of rank `r` is an alias spelling for its width.
    pub fn is_alias(self, r: CRank, is_signed: bool) -> bool {
        var bits = if (is_signed) => (self.alias_signed) else => (self.alias_unsigned)
        return (bits & ((1 as u8) << (r as u8))) != (0 as u8)
    }
}
