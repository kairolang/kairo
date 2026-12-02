/// --- The Kairo Project ---------------------- Sema/Check/ScopePlace.k --- ///
///
/// Where a place lives against an open allocator scope.
///
///   \detail
///     A place expression (`x`, `x.f`, `x[i]`, `x->f`, `*p`, parentheses
///     aside) is reached from one declaration, its root. Against a scope
///     the root is a static, a parameter, a local declared before the scope
///     opened (outer), or something that dies with the scope (inner). A
///     store to the place, or a block allocated into it, outlives the scope
///     exactly when its root does. ScopeEscapeCheck (pointers, SC225W) and
///     ArenaEscapeCheck (owning values, SC368E) both ask this question, and
///     MoveSourceScan asks only for the root.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import AST::DeclFacts::is_global_storage
import AST::ExprFacts::strip_parens
import AST::Node::Base::{
    Decl,
    Expr,
    Type,
}
import AST::Node::Casting::{
    cast,
    dyn_cast_if_present,
    isa,
}
import AST::Node::Declarations::{
    FieldDecl,
    ParamDecl,
    StorageClass,
    VariableDecl,
}
import AST::Node::Expressions::{
    SubscriptExpr,
    UnaryOperatorExpr,
}
import AST::Node::PrimaryExpressions::{
    ChainExpr,
    NamedIdentExpr,
}
import Sema::Type::TypeUtil::TypeUtil
import Token::TokenKind::TokenKind

/// Where a place's root lives against the open scope.
pub enum PlaceHome derives u8 {
    Unknown = 0, ///< not a place, or reached through something not followed
    Inner,       ///< dies with the scope, or is the object whose arena is open
    Static,      ///< a static or `thread` variable, or a static member
    Param,       ///< a parameter of the function
    Outer,       ///< a local declared before the scope opened
}

/// A place's root and how the place hangs off it.
pub struct PlaceRoot {
    pub var home: PlaceHome = PlaceHome::Unknown
    pub var decl: *Decl?    = null
    /// The place is the root itself, not a part of it or its pointee.
    pub var whole: bool = false
    /// The path crosses a pointer (`->`, prefix `*`): past it the place is
    /// a pointee, not storage of the root's own.
    pub var via_pointer: bool = false
}

/// How a caller reads roots.
pub struct PlaceRules {
    /// `self` is the object whose arena is the open scope: inner.
    pub var self_inside: bool = false
    /// A pointer local of the scope stands for the place its initializer
    /// points at (`var p = &x`, `var p = q`).
    pub var pointer_locals: bool = false
}

/// The declaration place `e` is rooted at, through parentheses, member
/// steps, indexing and prefix `*`; null for anything else.
pub fn place_root_decl(e: *Expr?) -> *Decl? {
    var *x? = strip_parens(e)
    while x != &null {
        if isa<NamedIdentExpr>(x) {
            return cast<NamedIdentExpr>(x)->resolved_decl
        }

        if isa<ChainExpr>(x) {
            x = strip_parens(cast<ChainExpr>(x)->base)
        } else if isa<SubscriptExpr>(x) {
            x = strip_parens(cast<SubscriptExpr>(x)->base)
        } else if is_deref(x) {
            x = strip_parens(cast<UnaryOperatorExpr>(x)->operand)
        } else {
            return &null
        }
    }

    return &null
}

/// Where place `e` is rooted against a scope that `outer` (the locals
/// declared before it opened) outlives.
pub fn place_home(tu:          *TypeUtil,
                  e_in:        *Expr?,
                  const outer: [*Decl?],
                  const rules: PlaceRules) -> PlaceRoot {
    var *e? = strip_parens(e_in)
    if e == &null {
        return PlaceRoot {}
    }

    if isa<NamedIdentExpr>(e) {
        return classify_root(
            cast<NamedIdentExpr>(e)->resolved_decl,
            outer,
            rules,
        )
    }

    if isa<ChainExpr>(e) {
        var *ch = cast<ChainExpr>(e)
        var via = false
        for var i: usize = 0; i < ch->steps.size(); ++i {
            var unsafe *st = ch->steps.get(i)
            var *sv? = dyn_cast_if_present<VariableDecl>(st->resolved_decl)
            var *sf? = dyn_cast_if_present<FieldDecl>(st->resolved_decl)
            // A static member (`T::cache`) is a global like any other.
            if i + 1 == ch->steps.size()
                && ((sv != &null && is_global_storage(sv))
                    || (sf != &null && sf->storage == StorageClass::Static)) {
                return PlaceRoot { home: PlaceHome::Static, decl: st->resolved_decl, whole: true }
            }

            if st->access_kind == ChainExpr::AccessKind::Arrow
                || st->access_kind == ChainExpr::AccessKind::QuestionArrow {
                via = true
            }
        }

        return base_home(tu, ch->base, via, true, outer, rules)
    }

    if isa<SubscriptExpr>(e) {
        return base_home(
            tu,
            cast<SubscriptExpr>(e)->base,
            false,
            true,
            outer,
            rules,
        )
    }

    if is_deref(e) {
        return base_home(
            tu,
            cast<UnaryOperatorExpr>(e)->operand,
            true,
            false,
            outer,
            rules,
        )
    }

    return PlaceRoot {}
}

/// Where the value pointer expression `ptr` points at is rooted: as
/// place_home for `*ptr`, so a pointer local of the scope stands for what
/// its initializer points at when the rules say so.
pub fn pointee_home(tu:          *TypeUtil,
                    ptr:         *Expr?,
                    const outer: [*Decl?],
                    const rules: PlaceRules) -> PlaceRoot {
    return base_home(tu, ptr, true, false, outer, rules)
}

/// The phrase for a store to a place with root `r`: "is stored to …" for
/// the root itself, "is stored through …" for a part or a pointee; "" when
/// the root dies with the scope or cannot be told. `param_where` and
/// `outer_where` name the scope as the caller's message does.
pub fn store_phrase(tu:                *TypeUtil,
                    const r:           PlaceRoot,
                    const param_where: string,
                    const outer_where: string) -> string {
    var verb = "is stored through "
    if r.whole {
        verb = "is stored to "
    }

    var nm = "'" + tu->decl_name(r.decl) + "'"
    if r.home == PlaceHome::Static {
        return verb + "the static variable " + nm
    }

    if r.home == PlaceHome::Param {
        return verb + "the parameter " + nm + ", which outlives " + param_where
    }

    if r.home == PlaceHome::Outer {
        return verb + nm + ", which is declared outside " + outer_where
    }

    return ""
}

/// What pointer local `d` was initialized to point at: for `var p = &x`
/// the place `x` (`place` set), for `var p = q` the pointer expression
/// `q`; null for anything else. Only the initializer is followed.
pub fn pointer_target(tu: *TypeUtil, d: *Decl?, place: *bool) -> *Expr? {
    *place = false
    var *v? = dyn_cast_if_present<VariableDecl>(d)
    if v == &null || is_global_storage(v) {
        return null
    }

    var *vi? = v->init
    if vi == &null {
        return null
    }

    var t: *Type? = vi->type_
    if v->type_ != &null && unwrap!(v->type_)->canonical != &null {
        t = unwrap!(v->type_)->canonical
    }

    if t == &null || tu->pointee(t) == &null {
        return null
    }

    var *init? = strip_parens(vi)
    if init == &null {
        return null
    }

    if isa<UnaryOperatorExpr>(init)
        && cast<UnaryOperatorExpr>(init)->op_token.kind == TokenKind::OpAmp
        && cast<UnaryOperatorExpr>(init)->fix == UnaryOperatorExpr::Fix::Prefix {
        *place = true
        return cast<UnaryOperatorExpr>(init)->operand
    }

    return init
}

/// `d`'s declared type is a pointer.
pub fn holds_pointer(tu: *TypeUtil, d: *Decl?) -> bool {
    var t:  *Type? = null
    var *p?        = dyn_cast_if_present<ParamDecl>(d)
    var *v?        = dyn_cast_if_present<VariableDecl>(d)
    if p != &null {
        t = p->type_
    } else if v != &null {
        t = v->type_
        var *vi? = v->init
        if t == &null && vi != &null {
            t = vi->type_
        }
    }

    if t == &null || t->canonical == &null {
        return false
    }

    return tu->pointee(t->canonical) != &null
}

/// The root of place `base`, of which the place is a part (`part`) or,
/// `via`, a pointee. A pointer local of the scope is replaced by what it
/// points at when the rules say so: `*p` for `var p = &x` is `x` whole.
fn base_home(tu:          *TypeUtil,
             base:        *Expr?,
             via:         bool,
             part:        bool,
             const outer: [*Decl?],
             const rules: PlaceRules) -> PlaceRoot {
    var *b? = strip_parens(base)
    if b != &null && rules.pointer_locals && isa<NamedIdentExpr>(b) {
        var *d? = cast<NamedIdentExpr>(b)->resolved_decl
        if classify_root(d, outer, rules).home == PlaceHome::Inner {
            var place = false
            var *to?  = pointer_target(tu, d, &place)
            if to != &null {
                var r = PlaceRoot {}
                if place {
                    r = place_home(tu, to, outer, rules)
                } else {
                    r = base_home(tu, to, true, true, outer, rules)
                }

                r.whole = r.whole && place && !part
                return r
            }
        }
    }

    var r = place_home(tu, base, outer, rules)
    r.whole       = false
    r.via_pointer = r.via_pointer || via
    return r
}

/// Where declaration `d`, named whole, lives.
fn classify_root(d: *Decl?, const outer: [*Decl?], const rules: PlaceRules) -> PlaceRoot {
    if d == &null {
        return PlaceRoot {}
    }

    var *p? = dyn_cast_if_present<ParamDecl>(d)
    if p != &null {
        if p->is_self && rules.self_inside {
            return PlaceRoot { home: PlaceHome::Inner, decl: d, whole: true }
        }

        return PlaceRoot { home: PlaceHome::Param, decl: d, whole: true }
    }

    var *v? = dyn_cast_if_present<VariableDecl>(d)
    if v == &null {
        return PlaceRoot {}
    }

    if is_global_storage(v) {
        return PlaceRoot { home: PlaceHome::Static, decl: d, whole: true }
    }

    for var i: usize = 0; i < outer.size(); ++i {
        if outer[i] == d {
            return PlaceRoot { home: PlaceHome::Outer, decl: d, whole: true }
        }
    }

    return PlaceRoot { home: PlaceHome::Inner, decl: d, whole: true }
}

fn is_deref(e: *Expr) -> bool {
    if !isa<UnaryOperatorExpr>(e) {
        return false
    }

    var *u = cast<UnaryOperatorExpr>(e)
    return u->op_token.kind == TokenKind::OpStar && u->fix == UnaryOperatorExpr::Fix::Prefix
}
