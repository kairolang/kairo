/// --- The Kairo Project ------------------- Sema/Type/AtomicMethod.k --- ///
///
/// The methods an `atomic T` place has of its own: their names, what they
/// take, the T each works on and the memory orders each accepts.
///
///     Each is one backend helper (is_atomic_helper), so the helper names the
///     method. ChainBinding leaves such a step to the typer, MemberTyping
///     recognises it and CallTyping types the call.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import AST::Context::ASTContext::ASTContext
import AST::DeclFacts::peel_ref
import AST::ExprFacts::strip_parens
import AST::LangItems::PreambleHelper
import AST::Node::Base::{
    Decl,
    Expr,
    Type,
}
import AST::Node::CanonicalNodes::{
    BuiltinKind,
    BuiltinType,
    canon_has_atomic,
    canon_unqual,
}
import AST::Node::Casting::{
    cast,
    dyn_cast_if_present,
    isa,
    isa_and_present,
}
import AST::Node::Declarations::{
    EnumDecl,
    EnumVariantDecl,
    VariableDecl,
}
import AST::Node::Expressions::NamedInitializerExpr
import AST::Node::PrimaryExpressions::{
    ChainExpr,
    NamedIdentExpr,
}
import AST::Node::Types::{
    NullableType,
    PointerType,
}
import Sema::Type::TypeUtil::TypeUtil

/// The method `name`, None when an atomic has none of that name.
pub fn atomic_method(const name: string) -> PreambleHelper {
    if name == "load" {
        return PreambleHelper::AtomicLoad
    }

    if name == "store" {
        return PreambleHelper::AtomicStore
    }

    if name == "swap" {
        return PreambleHelper::AtomicExchange
    }

    if name == "compare_exchange" {
        return PreambleHelper::AtomicCas
    }

    if name == "compare_exchange_weak" {
        return PreambleHelper::AtomicCasWeak
    }

    if name == "fetch_add" {
        return PreambleHelper::AtomicFetchAdd
    }

    if name == "fetch_sub" {
        return PreambleHelper::AtomicFetchSub
    }

    if name == "fetch_and" {
        return PreambleHelper::AtomicFetchAnd
    }

    if name == "fetch_or" {
        return PreambleHelper::AtomicFetchOr
    }

    if name == "fetch_xor" {
        return PreambleHelper::AtomicFetchXor
    }

    if name == "fetch_max" {
        return PreambleHelper::AtomicFetchMax
    }

    return if (name == "fetch_min") => (PreambleHelper::AtomicFetchMin) else => PreambleHelper::None
}

pub fn atomic_exchanges(h: PreambleHelper) -> bool {
    return h == PreambleHelper::AtomicCas || h == PreambleHelper::AtomicCasWeak
}

/// The parameters of method `h`, in order: its values, which a call gives,
/// then its memory orders, which it may leave out.
pub fn atomic_params(h: PreambleHelper) -> [string] {
    if h == PreambleHelper::AtomicLoad {
        return ["order"]
    }

    if atomic_exchanges(h) {
        return ["expected", "desired", "success", "failure"]
    }

    return ["value", "order"]
}

/// How many of atomic_params are values.
pub fn atomic_values(h: PreambleHelper) -> usize {
    if h == PreambleHelper::AtomicLoad {
        return 0
    }

    return if (atomic_exchanges(h)) => (2 as usize) else => 1
}

/// The atomic type of the place the step `st` takes its member from, when the
/// value before it is a `t`: `t` itself after `.`, what it points at after
/// `->` and `?->`. Null when that is no atomic.
pub fn atomic_object(st: *ChainExpr::Step, t: *Type?) -> *Type? {
    var *on? = peel_ref(t)
    var ak   = st->access_kind
    if ak == ChainExpr::AccessKind::Arrow || ak == ChainExpr::AccessKind::QuestionArrow {
        var *p? = canon_unqual(on)
        if ak == ChainExpr::AccessKind::QuestionArrow && isa_and_present<NullableType>(p) {
            p = canon_unqual(cast<NullableType>(unwrap!(p))->inner)
        }

        on = if (isa_and_present<PointerType>(p)) => (cast<PointerType>(unwrap!(p))->pointee)
             else => &null
    } else if ak != ChainExpr::AccessKind::Dot {
        return &null
    }

    return if (canon_has_atomic(on)) => (on) else => &null
}

/// The method of an atomic that the step `st` names after a `t`, None when it
/// names none.
pub fn atomic_method_of(ctx: *ASTContext, st: *ChainExpr::Step, t: *Type?) -> PreambleHelper {
    if st->name == &null || unwrap!(st->name)->is_poisoned() || atomic_object(st, t) == &null {
        return PreambleHelper::None
    }

    return atomic_method(ctx->get_spelling(unwrap!(st->name)->name))
}

/// What the T of the atomic must be for `h`, the text of an error; "" when
/// `t` is that.
pub fn atomic_needs(h: PreambleHelper, t: *Type?) -> string {
    var *b?     = dyn_cast_if_present<BuiltinType>(canon_unqual(t))
    var integer = b != &null && b->info()->is_integer()
    var real    = b != &null && b->info()->is_float()
    match h {
        case PreambleHelper::AtomicFetchAdd, PreambleHelper::AtomicFetchSub {
            var fits = integer || real || isa_and_present<PointerType>(canon_unqual(t))
            return if (fits) => ("") else => "an integer, a float or a pointer"
        } case PreambleHelper::AtomicFetchAnd, PreambleHelper::AtomicFetchOr, PreambleHelper::AtomicFetchXor {
            var fits = integer || b != &null && b->builtin == BuiltinKind::Bool
            return if (fits) => ("") else => "an integer or a 'bool'"
        } case PreambleHelper::AtomicFetchMax, PreambleHelper::AtomicFetchMin {
            return if (integer || real) => ("") else => "an integer or a float"
        } default {
            return ""
        }
    }
}

/// # memory orders, as the values of `MemoryOrder`

pub const ORDER_RELAXED: u64 = 0
pub const ORDER_CONSUME: u64 = 1
pub const ORDER_ACQUIRE: u64 = 2
pub const ORDER_RELEASE: u64 = 3
pub const ORDER_ACQ_REL: u64 = 4
pub const ORDER_SEQ_CST: u64 = 5

/// The variant of `en`, the library's `MemoryOrder`, that `e` is, through the
/// `const` names it goes by; null when only the running program knows it.
pub fn memory_order_of(tu: *TypeUtil, en: *EnumDecl, e: *Expr?) -> *EnumVariantDecl? {
    var *x? = strip_parens(e)
    // A `const` reads only names declared before it, so few steps are enough.
    for var i = 0; i < 16 && x != &null; ++i {
        // By name: the initializer of a `const` written further down may not
        // be typed yet, and its variant_decl not set.
        if isa<NamedInitializerExpr>(x) {
            var *n = cast<NamedInitializerExpr>(unwrap!(x))
            var at = if (n->is_dotted) => (tu->variant_named(
                         en,
                         tu->sc->ctx->get_spelling(n->dotted_name),
                     ))
                     else => -1
            return if (at >= 0) => (en->variants[at as usize]) else => &null
        }

        var *d? = &null as *Decl?
        if isa<ChainExpr>(x) {
            var *c = cast<ChainExpr>(unwrap!(x))
            if c->steps.size() > 0 {
                d = c->steps.get(c->steps.size() - 1)->resolved_decl
            }
        } else if isa<NamedIdentExpr>(x) {
            d = cast<NamedIdentExpr>(unwrap!(x))->resolved_decl
        }

        if isa_and_present<EnumVariantDecl>(d) {
            return cast<EnumVariantDecl>(unwrap!(d))
        }

        var *v? = dyn_cast_if_present<VariableDecl>(d)
        if v == &null || !v->is_const() {
            return &null
        }

        x = strip_parens(v->init)
    }

    return &null
}

/// `h` refuses the order `o`: a load releases nothing, a store acquires
/// nothing, and the read of a failed exchange is a load.
pub fn atomic_refuses(h: PreambleHelper, failure: bool, o: u64) -> bool {
    if failure || h == PreambleHelper::AtomicLoad {
        return o == ORDER_RELEASE || o == ORDER_ACQ_REL
    }

    return h == PreambleHelper::AtomicStore
        && (o == ORDER_CONSUME || o == ORDER_ACQUIRE || o == ORDER_ACQ_REL)
}

/// The strongest order a failed exchange may have beside `success`, and the
/// one it has when it is left out.
pub fn atomic_failure(success: u64) -> u64 {
    if success == ORDER_ACQ_REL {
        return ORDER_ACQUIRE
    }

    return if (success == ORDER_RELEASE) => (ORDER_RELAXED) else => success
}
