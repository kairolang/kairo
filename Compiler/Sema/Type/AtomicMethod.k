/// --- The Kairo Project ------------------- Sema/Type/AtomicMethod.k --- ///
///
/// The methods an `atomic T` place has of its own: the backend helper each is
/// and the memory orders each accepts.
///
///     `class <T, D> Atomic` (base/atomics.k) declares them, so a call of one
///     is looked up, resolved and typed as any method's. Each is one backend
///     helper (is_atomic_helper): CallTyping puts it on the call, and
///     AtomicLowering writes the helper's call.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import AST::DeclFacts::peel_ref
import AST::ExprFacts::strip_parens
import AST::LangItems::{
    LowerTargets,
    PreambleHelper,
    WellKnownType,
}
import AST::Node::Base::{
    Decl,
    Expr,
    Type,
}
import AST::Node::CanonicalNodes::{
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
    FunctionDecl,
    VariableDecl,
}
import AST::Node::Expressions::{
    CallExpr,
    NamedInitializerExpr,
}
import AST::Node::PrimaryExpressions::{
    ChainExpr,
    NamedIdentExpr,
}
import AST::Node::Types::{
    NullableType,
    PointerType,
}
import AST::Visitor::RecursiveASTVisitor::named_call_arg_value
import Sema::Type::TypeUtil::TypeUtil

/// The helper that the function `d` is, None unless `d` is a method the
/// library declares for atomics.
pub fn atomic_method(tu: *TypeUtil, d: *Decl?) -> PreambleHelper {
    if d == &null || !isa_and_present<FunctionDecl>(d) {
        return PreambleHelper::None
    }

    var *dc? = d->semantic_dc
    if dc == &null || !tu->is_lang_decl(dc->owner_decl(), WellKnownType::Atomic) {
        return PreambleHelper::None
    }

    var name = tu->decl_name(d)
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

/// How many values method `h` takes, ahead of its memory orders.
pub fn atomic_values(h: PreambleHelper) -> usize {
    if h == PreambleHelper::AtomicLoad {
        return 0
    }

    return if (atomic_exchanges(h)) => 2 else => 1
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

/// Why `h`, called `name`, cannot move the atomic pointer `t` by a `by`, the
/// type of its count when that is not the `isize` a pointer's method declares:
/// `T` was open where the call is written. "" when it can, for any other
/// method and for any other `t`.
pub fn atomic_move_error(tu:         *TypeUtil,
                         h:          PreambleHelper,
                         const name: string,
                         t:          *Type?,
                         by:         *Type?) -> string {
    var *to? = tu->pointee(t)
    if to == &null || h != PreambleHelper::AtomicFetchAdd && h != PreambleHelper::AtomicFetchSub {
        return ""
    }

    if tu->is_void(to) {
        return f"'{name}' moves a pointer by elements, and an 'atomic {tu->str(t)}' has none of a known size"
    }

    if !isa_and_present<PointerType>(canon_unqual(by)) {
        return ""
    }

    return f"'{name}' moves an 'atomic {tu->str(t)}' by a count of elements, an 'isize', not by a '{tu->str(by)}'"
}

/// # memory orders, as the values of `MemoryOrder`

const ORDER_RELAXED: u64 = 0
const ORDER_CONSUME: u64 = 1
const ORDER_ACQUIRE: u64 = 2
const ORDER_RELEASE: u64 = 3
const ORDER_ACQ_REL: u64 = 4
const ORDER_SEQ_CST: u64 = 5

/// The variant of `en`, the library's `MemoryOrder`, that `e` is, through the
/// `const` names it goes by; null when only the running program knows it.
fn memory_order_of(tu: *TypeUtil, en: *EnumDecl, e: *Expr?) -> *EnumVariantDecl? {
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
fn atomic_refuses(h: PreambleHelper, failure: bool, o: u64) -> bool {
    if failure || h == PreambleHelper::AtomicLoad {
        return o == ORDER_RELEASE || o == ORDER_ACQ_REL
    }

    return h == PreambleHelper::AtomicStore
        && (o == ORDER_CONSUME || o == ORDER_ACQUIRE || o == ORDER_ACQ_REL)
}

/// The strongest order a failed exchange may have beside `success`, and the
/// one it has when it is left out.
fn atomic_failure(success: u64) -> u64 {
    if success == ORDER_ACQ_REL {
        return ORDER_ACQUIRE
    }

    return if (success == ORDER_RELEASE) => (ORDER_RELAXED) else => success
}

/// The memory orders of a call of an atomic's method.
pub struct AtomicOrders {
    pub var success: u64 = ORDER_SEQ_CST
    pub var failure: u64 = ORDER_SEQ_CST
    /// The argument that is no order the method takes, null when each is.
    pub var bad: *Expr? = null
    /// Why `bad` is refused.
    pub var why: string = ""
}

/// The orders `o` as the helper `h` takes them (CallExpr::helper_arg); null for
/// sequentially consistent, its own default.
pub fn atomic_order_arg(tu: *TypeUtil, h: PreambleHelper, const o: AtomicOrders) -> *Type? {
    if o.success == ORDER_SEQ_CST && o.failure == ORDER_SEQ_CST {
        return &null
    }

    return tu->sc->types->value_arg(
        false,
        if (atomic_exchanges(h)) => (LowerTargets::atomic_orders(
            o.success,
            o.failure,
        ))
        else => o.success,
    )
}

/// The argument of the resolved call `n` for parameter `p` of its callee, 0
/// being `self`; null when it is left out.
pub fn atomic_arg(n: *CallExpr, p: usize) -> *Expr? {
    if p >= n->arg_map.size() || n->arg_map[p] < 0 {
        return &null
    }

    var *a  = n->args[n->arg_map[p] as usize]
    var *v? = named_call_arg_value(a)
    return if (v != &null) => (v) else => a
}

/// The orders the resolved call `n` of method `h`, called `name`, asks for.
/// What a signature cannot say is refused here: an order only the running
/// program knows, and one the operation cannot have.
pub fn atomic_orders(tu:         *TypeUtil,
                     n:          *CallExpr,
                     h:          PreambleHelper,
                     const name: string) -> AtomicOrders {
    var out   = AtomicOrders {}
    var first = atomic_values(h) + 1
    for var p = first; p < n->arg_map.size(); ++p {
        var *e? = atomic_arg(n, p)
        if e == &null {
            continue
        }

        var failure = p > first
        var *en?    = dyn_cast_if_present<EnumDecl>(tu->record_decl(e->type_))
        var *v?     = if (en != &null) => (memory_order_of(tu, unwrap!(en), e)) else => &null
        if v == &null {
            out.why = "the memory order must be a constant"
        } else if atomic_refuses(h, failure, v->index as u64) {
            var what = if (failure) => ("a failed exchange") else => f"'{name}'"
            out.why = f"{what} cannot take MemoryOrder::{tu->decl_name(v)}"
        } else if failure && v->index as u64 > out.failure {
            out.why = "the failure order cannot be stronger than the success order"
        }

        if out.why.size() > 0 {
            out.bad = e
            return out
        }

        // The discriminants are the positions.
        out.failure = unwrap!(v)->index as u64
        if !failure {
            out.success = out.failure
            out.failure = atomic_failure(out.success)
        }
    }

    return out
}
