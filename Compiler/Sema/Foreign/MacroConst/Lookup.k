/// --- The Kairo Project ------------- Sema/Foreign/MacroConst/Lookup.k --- ///
///
/// What the macro-constant evaluator asks its caller, and the shapes of the
/// answers: a name's macro definition, a name's integer constant, and a
/// name's type.
///
///   \detail
///     The evaluator and the flattener never look anything up themselves.
///     Which `#define` of a name is visible to a use (only one in the using
///     file's header closure, the latest when it was redefined), which
///     declarations are enum constants and which typedefs are integers are
///     the importer's to decide; these callbacks are the whole interface.
///
///     A type callback names a type by its spelling: a typedef (`my_t`), or
///     an elaborated `enum E` passed as that text. The builtin keyword types
///     (`unsigned long long`, `__int64`) are decided from the target
///     description and never reach it.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import Sema::Foreign::MacroConst::CToken::CToken
import Sema::Foreign::MacroConst::CTypes::{
    CIntType,
    CValue,
}

pub enum MacroDefKind derives u8 {
    NotMacro = 0,
    ObjectLike,
    FunctionLike,
}

/// A name's visible macro definition; `body` only for ObjectLike.
pub struct MacroDef {
    pub var kind: MacroDefKind = MacroDefKind::NotMacro
    pub var body: [CToken]
}

/// A name's value as an integer constant (an enum constant, a constexpr
/// variable); `value` only when `found`.
pub struct CIdentLookup {
    pub var found: bool   = false
    pub var value: CValue
}

pub enum CTypeLookupKind derives u8 {
    NotAType = 0,
    Integer,    ///< an integer or enum type: `ty` says which
    NonInteger, ///< a pointer, floating, aggregate or function type
}

pub struct CTypeLookup {
    pub var kind: CTypeLookupKind = CTypeLookupKind::NotAType
    pub var ty:   CIntType
}

pub type MacroLookupFn = fn(string) -> MacroDef
pub type NameLookupFn = fn(string) -> CIdentLookup
pub type TypeLookupFn = fn(string) -> CTypeLookup

extend MacroDef {
    pub static fn object(body: [CToken]) -> MacroDef {
        var d = MacroDef{}
        d.kind = MacroDefKind::ObjectLike
        d.body = body
        return d
    }

    pub static fn with_kind(k: MacroDefKind) -> MacroDef {
        var d = MacroDef{}
        d.kind = k
        return d
    }
}

extend CIdentLookup {
    pub static fn of(v: CValue) -> CIdentLookup {
        var r = CIdentLookup{}
        r.found = true
        r.value = v
        return r
    }
}

extend CTypeLookup {
    pub static fn integer(ty: CIntType) -> CTypeLookup {
        var r = CTypeLookup{}
        r.kind = CTypeLookupKind::Integer
        r.ty   = ty
        return r
    }

    pub static fn with_kind(k: CTypeLookupKind) -> CTypeLookup {
        var r = CTypeLookup{}
        r.kind = k
        return r
    }
}
