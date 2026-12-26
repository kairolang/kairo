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
///     exactly when its root does. ScopeEscapeCheck (pointers, SC225W),
///     ArenaEscapeCheck (owning values, SC368E) and GeneratorEscapeCheck (a
///     generator against what it borrows) all ask this question, and
///     MoveSourceScan asks only for the root. The three checks keep the
///     walked function's locals by block the same way (BlockLocal).
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import AST::DeclFacts::{
    is_global_storage,
    peel_ref,
}
import AST::ExprFacts::{
    strip_parens,
    strip_place,
}
import AST::LangItems::PreambleHelper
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
    CallExpr,
    SubscriptExpr,
    UnaryOperatorExpr,
}
import AST::Node::PrimaryExpressions::{
    ChainExpr,
    NamedIdentExpr,
}
import AST::ParamMode::ParamMode
import Sema::Lower::LowerSynth::LowerSynth
import Sema::Type::AtomicMethod::{
    atomic_arg,
    atomic_exchanges,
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
    /// The place may be storage the root only refers to: the path crosses
    /// a pointer, a reference, or a subscript of anything but a builtin
    /// container or an array (a slice, an `unsafe *`, a user's `op []`).
    pub var borrowed: bool = false
}

/// How a caller reads roots.
pub struct PlaceRules {
    /// `self` is the object whose arena is the open scope: inner.
    pub var self_inside: bool = false
    /// A pointer local of the scope stands for the place its initializer
    /// points at (`var p = &x`, `var p = q`).
    pub var pointer_locals: bool = false
}

/// A local of the function being walked. `depth` is the block that
/// declares it (the body is 1). `origin` is the depth of the block whose
/// end what the local holds dies with, 0 when it holds nothing that does;
/// `src` is the expression that tied it there, for a note.
pub struct BlockLocal {
    pub var decl:   *Decl? = null
    pub var depth:  u32    = 0
    pub var origin: u32    = 0
    pub var src:    *Expr? = null
    /// The tie is a plain address, a view or a record literal's field: any
    /// later use of the local can replace it, so the tie ends there.
    pub var weak: bool = false
    /// A string known to hold bytes of its own, which die with it. One that is
    /// a literal or a view of another's text does not.
    pub var owns: bool = false
}

/// The index of `d` in `locals`, locals.size() when it is none of them.
pub fn local_index(const locals: [BlockLocal], d: *Decl?) -> usize {
    for var i: usize = 0; i < locals.size(); ++i {
        if locals[i].decl == d {
            return i
        }
    }

    return locals.size()
}

/// The block at `depth` ends: its locals die, and so do those of every
/// block inside it.
pub fn end_block_locals(@inout locals: [BlockLocal], depth: u32) {
    while locals.size() > 0 && locals[locals.size() - 1].depth >= depth {
        locals.pop()
    }
}

/// Where a store to `target` lands, when that outlives the block at depth
/// `origin`: store_phrase's phrase, "" when the target dies with the block
/// or cannot be told. Outer is every local of `locals` declared above that
/// block. A store to a by-value parameter itself replaces the callee's own
/// copy, which nothing reads after the call; an `@inout` or `@move` one is
/// the caller's object.
pub fn store_outlives(tu:                *TypeUtil,
                      const locals:      [BlockLocal],
                      target:            *Expr?,
                      origin:            u32,
                      const param_where: string,
                      const outer_where: string) -> string {
    var outer: [*Decl?] = []
    for var i: usize = 0; i < locals.size(); ++i {
        if locals[i].depth < origin {
            outer.push(locals[i].decl)
        }
    }

    var r    = place_home(tu, target, outer, PlaceRules {})
    var *rp? = dyn_cast_if_present<ParamDecl>(r.decl)
    if r.home == PlaceHome::Param && r.whole && rp != &null && rp->mode == ParamMode::Value {
        return ""
    }

    return store_phrase(tu, r, param_where, outer_where)
}

/// `r` is the function's own copy of a by-value parameter, or a part that
/// lives in it: the copy is destroyed as soon as the body ends, and nothing
/// else reads it. An `@inout` or `@move` parameter is the caller's object.
pub fn own_copy(tu: *TypeUtil, const r: PlaceRoot) -> bool {
    var *p? = dyn_cast_if_present<ParamDecl>(r.decl)
    return r.home == PlaceHome::Param
        && p != &null
        && !p->is_self
        && p->mode == ParamMode::Value
        && !r.borrowed
        && !is_cxx_ref(p->type_)
}

/// The operand of a prefix `&` (an address, or the `@inout` marker of an
/// argument); null for anything else.
pub fn address_operand(e_in: *Expr?) -> *Expr? {
    var *e? = strip_parens(e_in)
    if e == &null || !isa<UnaryOperatorExpr>(e) {
        return &null
    }

    var *u = cast<UnaryOperatorExpr>(e)
    if u->op_token.kind != TokenKind::OpAmp || u->fix != UnaryOperatorExpr::Fix::Prefix {
        return &null
    }

    return u->operand
}

/// The value that call `n` of an atomic's method writes, as `=` would, with the
/// atomic in `*place`; null for any other call. An update (`fetch_add`) moves
/// the value the atomic has.
pub fn atomic_stored(tu: *TypeUtil, n: *CallExpr, place: *(*Expr?)) -> *Expr? {
    var h    = n->helper_call
    var swap = atomic_exchanges(h)
    if !swap && h != PreambleHelper::AtomicStore && h != PreambleHelper::AtomicExchange {
        return &null
    }

    var synth = LowerSynth(tu->sc)
    var *ce   = cast<ChainExpr>(unwrap!(strip_parens(n->callee)))
    var *p    = unwrap!(synth.chain_receiver(ce))
    var dot = ce->steps.get(ce->steps.size() - 1)->access_kind == ChainExpr::AccessKind::Dot
    *place = if (dot) => (p) else => synth.deref(p->range, p, tu->pointee(p->type_))
    return atomic_arg(n, if (swap) => (2 as usize) else => 1)
}

/// The declaration place `e` is rooted at, through parentheses, an `unsafe`
/// prefix written on a subscript, member steps, indexing and prefix `*`;
/// null for anything else.
pub fn place_root_decl(e: *Expr?) -> *Decl? {
    var *x? = strip_place(e)
    while x != &null {
        if isa<NamedIdentExpr>(x) {
            return cast<NamedIdentExpr>(x)->resolved_decl
        }

        if isa<ChainExpr>(x) {
            x = strip_place(cast<ChainExpr>(x)->base)
        } else if isa<SubscriptExpr>(x) {
            x = strip_place(cast<SubscriptExpr>(x)->base)
        } else if is_deref(x) {
            x = strip_place(cast<UnaryOperatorExpr>(x)->operand)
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
    var *e? = strip_place(e_in)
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
        var ref = false              // a step after the first leaves the root's storage
        for var i: usize = 0; i < ch->steps.size(); ++i {
            var *st  = ch->steps.get(i)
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
                ref = ref || i > 0
            }

            // A pointer named last is storage of the place's own; one that
            // is stepped through is not, nor is a C++ reference member.
            var *st_t? = st->resolved_type
            if is_cxx_ref(st_t) || (i + 1 < ch->steps.size() && refers(tu, st_t)) {
                ref = true
            }
        }

        var r = base_home(tu, ch->base, via, true, outer, rules)
        r.borrowed = r.borrowed || ref
        return r
    }

    if isa<SubscriptExpr>(e) {
        var *sb? = cast<SubscriptExpr>(e)->base
        var r    = base_home(tu, sb, false, true, outer, rules)
        if sb == &null || !holds_elements(tu, sb->type_) {
            r.borrowed = true
        }

        return r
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

    var *to? = address_operand(init)
    if to != &null {
        *place = true
        return to
    }

    return init
}

/// The type `d` (a parameter or a variable) was declared with, or its
/// initializer's.
fn decl_type(d: *Decl?) -> *Type? {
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

    return t
}

/// `d`'s declared type is a pointer.
pub fn holds_pointer(tu: *TypeUtil, d: *Decl?) -> bool {
    var *t? = decl_type(d)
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
                    r          = base_home(tu, to, true, true, outer, rules)
                    r.borrowed = true
                }

                r.whole = r.whole && place && !part
                return r
            }
        }
    }

    var r = place_home(tu, base, outer, rules)
    r.whole       = false
    r.via_pointer = r.via_pointer || via
    r.borrowed    = r.borrowed || leaves(tu, b, via)
    return r
}

/// A step from `b` leaves the storage `b` names: `b` is a pointer or a
/// reference, or the step is an overloaded `->`. A closure names a value it
/// holds by pointer as that pointer, but the place is the value's own: the
/// declaration's type tells.
fn leaves(tu: *TypeUtil, b: *Expr?, via: bool) -> bool {
    if b == &null {
        return true
    }

    var ptr = refers(tu, b->type_)
    if ptr && isa<NamedIdentExpr>(b) {
        return refers(tu, decl_type(cast<NamedIdentExpr>(b)->resolved_decl))
    }

    return ptr || via
}

fn is_cxx_ref(t: *Type?) -> bool {
    if t == &null {
        return false
    }

    var *c? = t->canonical
    return peel_ref(c) != c
}

/// A value of type `t` is a pointer, a nullable one, or a C++ reference: a
/// step through it leaves the value's own storage.
fn refers(tu: *TypeUtil, t: *Type?) -> bool {
    return is_cxx_ref(t) || points(tu, t)
}

/// A value of type `t` is a pointer, or a nullable one.
pub fn points(tu: *TypeUtil, t: *Type?) -> bool {
    return tu->pointee(tu->strip_nullable(t)) != &null
}

/// `t[i]` names storage that goes with the `t` it is read from.
fn holds_elements(tu: *TypeUtil, t: *Type?) -> bool {
    return tu->is_vector_like(t) || tu->is_map_like(t) || tu->viewable_array(t) != &null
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

pub fn is_deref(e: *Expr) -> bool {
    if !isa<UnaryOperatorExpr>(e) {
        return false
    }

    var *u = cast<UnaryOperatorExpr>(e)
    return u->op_token.kind == TokenKind::OpStar && u->fix == UnaryOperatorExpr::Fix::Prefix
}
