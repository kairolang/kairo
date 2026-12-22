/// --- The Kairo Project --------------------- Sema/Check/Move/Places.k --- ///
///
///   MoveCheck, part: places. The storage an expression names (MovePlace): a
///   binding, a field path under it, what a pointer on the path points at, or
///   the container of an element. Queries on a place: whether a binding is
///   tracked (locals and parameters, `self` included; not fields, not statics),
///   const, the builtin dereference, the same type, a local the body owns.
///
///   \par Boundary
///     Pure queries: reads the TypeUtil and the function being walked, writes
///     nothing. Called by every part that judges a transfer or a read.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "Native/Types.hh"
ffi "c++" import "vector"

import AST::DeclFacts::{
    is_global_storage,
    peel_ref,
}
import AST::Node::Base::{
    Decl,
    Expr,
    Type,
}
import AST::Node::CanonicalNodes::{
    canon_has_const,
    canon_unqual,
}
import AST::Node::Casting::{
    cast,
    dyn_cast_if_present,
    isa,
    isa_and_present,
}
import AST::Node::Declarations::{
    FieldDecl,
    ParamDecl,
    StorageClass,
    VariableDecl,
}
import AST::Node::Expressions
import AST::Node::PrimaryExpressions::{
    ChainExpr,
    NamedIdentExpr,
}
import AST::ParamMode::ParamMode
import Sema::Check::Move::MoveCheck::MoveCheck
import Support::NullAddr::is_null_addr
import Token::TokenKind::TokenKind

/// What an expression names in a body's bindings: a binding, and the path of
/// `.field`, `->field` and `*` steps under it. A subscript ends the path:
/// which element is not tracked, so the place is the container (`elem`).
pub class MovePlace {
    pub var d:     *Decl?           = null ///< the root binding; null when the expression names none.
    pub var name:  *NamedIdentExpr? = null ///< the root's name node.
    pub var path:  string           = ""
    pub var shown: string           = ""
    /// Every step of the expression is part of the place. False when a
    /// method, a static or an operator step follows: the path is then the
    /// storage that step reads.
    pub var whole: bool = false
    pub var elem:  bool = false ///< a subscript was crossed: path and shown name the container.
    /// A pointer is followed on the way: `ptr_path` / `ptr_shown` name the
    /// last one, the storage a store through the place reads.
    pub var has_ptr:   bool   = false
    pub var ptr_path:  string = ""
    pub var ptr_shown: string = ""
    /// `shown` ends in a dereference (`*p`), so a field after it is spelled
    /// `p->f`; `starred` when the pointer followed was itself spelled `*q`.
    pub var deref:   bool = false
    pub var starred: bool = false
    /// `path` step by step: the field per `.field`, null per pointer followed.
    pub var segs: [*Decl?]
    /// Steps of the expression that are not part of the place (0 when
    /// `whole`); `opaque` when the first of them is a user `op ->`, whose
    /// result is storage of its own.
    pub var rest:   usize = 0
    pub var opaque: bool  = false
    fn MovePlace(self) { }

    /// The place `self` points at.
    fn through(self) {
        if self.elem {
            return
        }

        self.has_ptr   = true
        self.ptr_path  = self.path.copy()
        self.ptr_shown = self.shown.copy()
        self.starred   = self.deref
        self.path = if (self.path.size() == 0) => ("*") else => self.path.copy() + ".*"
        self.shown = "*" + self.shown
        self.deref = true
        var none: *Decl? = null
        self.segs.push(none)
    }

    /// The field `f` of `self`, declared by `fd`.
    fn field(self, const f: string, fd: *Decl?) {
        if self.elem {
            return
        }

        self.segs.push(fd)

        self.path = if (self.path.size() == 0) => (f.copy()) else => self.path.copy() + "." + f
        if !self.deref {
            self.shown += "." + f
            return
        }

        self.shown = if (self.starred) => (f"({self.ptr_shown})->{f}")
                     else => f"{self.ptr_shown}->{f}"
        self.deref = false
    }
}

extend MoveCheck {
    /// `t`'s canonical type, or `t` when it has none.
    prot fn _canon(self, t: *Type?) -> *Type? {
        if t != &null && t->canonical != &null {
            return t->canonical
        }

        return t
    }

    /// `d` is a binding the closure being checked captures.
    priv fn _captured(self, d: *Decl) -> bool {
        if self._closure == &null {
            return false
        }

        var *c = unwrap!(self._closure)
        for var i: usize = 0; i < c->held.size(); ++i {
            if c->held[i].decl == d {
                return true
            }
        }

        return false
    }

    /// `x` names a local variable or a by-value parameter of the function
    /// or closure being checked: what C++ moves from when it is returned by
    /// name. In a closure body a capture names the enclosing body's
    /// binding, never one of the closure's own.
    prot fn _returned_local(self, x: *Expr?) -> bool {
        if !isa_and_present<NamedIdentExpr>(x) || (self._fn == &null && self._closure == &null) {
            return false
        }

        var *d? = cast<NamedIdentExpr>(unwrap!(x))->resolved_decl
        if d == &null {
            return false
        }

        if isa<ParamDecl>(d) {
            var *p = cast<ParamDecl>(d)
            if p->is_self || p->mode != ParamMode::Value {
                return false
            }

            if self._closure == &null {
                return true
            }

            var *c = unwrap!(self._closure)
            for var i: usize = 0; i < c->params.size(); ++i {
                if *c->params.get(i) == p {
                    return true
                }
            }

            return false
        }

        // A borrowing binder (VariableDecl::borrows, borrow_inst) holds no
        // value of its own to move. The body's range holds its own locals
        // and none it captures, which are declared before it, except inside
        // a macro expansion, where every token has the invocation's range: a
        // global or a captured local the expansion made is in it too.
        if isa<VariableDecl>(d) {
            var *v = cast<VariableDecl>(d)
            var range = if (self._closure != &null) => (unwrap!(self._closure)->range)
                        else => unwrap!(self._fn)->range
            return v->storage == StorageClass::Var
                && !v->borrows
                && !v->borrow_inst
                && !is_global_storage(v)
                && !self._captured(v)
                && range.contains(v->range.start)
        }

        return false
    }

    /// `e` is a part of a const binding (`other.v` in a copy constructor's
    /// `const other`): its fields are not typed const, but C++ makes them
    /// so, and a `T&&` cast of one does not compile.
    prot fn _const_root(self, e: *Expr) -> bool {
        // What a const pointer binding points at is not const by it.
        var pl = self._place(e)
        if pl.d == &null || !pl.whole || pl.elem || pl.has_ptr {
            return false
        }

        var *d? = pl.d

        if isa<VariableDecl>(d) {
            return cast<VariableDecl>(d)->is_const()
        }

        if isa<ParamDecl>(d) {
            return cast<ParamDecl>(d)->is_const
        }

        return false
    }

    /// A const binding, or a place typed const: `const T`, or a C++
    /// `const T&` (an element through a const container's `operator[]`).
    prot fn _const_place(self, x: *Expr) -> bool {
        if x->type_ != &null
            && (canon_has_const(x->type_) || canon_has_const(peel_ref(canon_unqual(x->type_)))) {
            return true
        }

        if !isa<NamedIdentExpr>(x) {
            return false
        }

        var *d? = cast<NamedIdentExpr>(x)->resolved_decl
        if d == &null {
            return false
        }

        if isa<VariableDecl>(d) {
            return cast<VariableDecl>(d)->is_const()
        }

        if isa<ParamDecl>(d) {
            return cast<ParamDecl>(d)->is_const
        }

        return isa<FieldDecl>(d) && cast<FieldDecl>(d)->is_const()
    }

    /// `*p` on a pointer: the builtin dereference, not a user `op *` and not
    /// a call-site mode marker.
    prot fn _is_deref(self, u: *Expressions::UnaryOperatorExpr) -> bool {
        return u->op_token.kind == TokenKind::OpStar
            && u->fix == Expressions::UnaryOperatorExpr::Fix::Prefix
            && !u->is_mode_marker
            && u->resolved_op == &null
            && !is_null_addr(u->operand)
            && u->operand->type_ != &null
            && self._tu.pointee(u->operand->type_) != &null
    }

    /// `e` without its parentheses, and with every `unwrap!` around it
    /// looked through: `unwrap!(x)` is `x`'s own storage (an lvalue when `x`
    /// is a place, OperatorTyping::type_unwrap), so what a transfer of it
    /// moves out of is `x`'s.
    prot fn _unwrapped(self, e: *Expr?) -> *Expr? {
        var *x? = self._tu.strip_parens(e)
        var *u? = dyn_cast_if_present<Expressions::UnwrapExpr>(x)
        while u != &null && !is_null_addr(u->operand) {
            x = self._tu.strip_parens(u->operand)
            u = dyn_cast_if_present<Expressions::UnwrapExpr>(x)
        }

        return x
    }

    /// The place `e` names (MovePlace); its `d` is null when `e` is not
    /// rooted at a tracked binding.
    prot fn _place(self, e: *Expr?) -> MovePlace {
        var out = MovePlace()
        var *x? = self._tu.strip_parens(e)
        if x == &null {
            return out
        }

        if isa<NamedIdentExpr>(x) {
            var *n  = cast<NamedIdentExpr>(x)
            var *d? = n->resolved_decl
            if isa_and_present<FieldDecl>(d) {
                return self._default_place(n, cast<FieldDecl>(unwrap!(d)))
            }

            if d == &null || !self._tracked(d) {
                return out
            }

            out.d     = d
            out.name  = n
            out.shown = self.sc->ctx->get_spelling(n->name)
            out.whole = true
            return out
        }

        if isa<Expressions::UnaryOperatorExpr>(x) {
            var *u = cast<Expressions::UnaryOperatorExpr>(x)
            if !self._is_deref(u) {
                return out
            }

            out = self._place(u->operand)
            if out.d == &null || !out.whole {
                return MovePlace()
            }

            out.through()
            return out
        }

        if isa<Expressions::SubscriptExpr>(x) {
            var *sx = cast<Expressions::SubscriptExpr>(x)
            // `p[i]` on a pointer is pointer arithmetic over storage the
            // program manages itself (a container's buffer, moved out of
            // and destroyed element by element): which elements are live
            // is not a property of `p`.
            if is_null_addr(sx->base)
                || sx->base->type_ == &null
                || self._tu.pointee(sx->base->type_) != &null {
                return out
            }

            out = self._place(sx->base)
            if out.d == &null || !out.whole {
                return MovePlace()
            }

            out.elem = true
            return out
        }

        if !isa<ChainExpr>(x) {
            return out
        }

        var *c = cast<ChainExpr>(x)
        if c->base == &null {
            return out
        }

        // `unwrap!(x).f` is `x`'s storage as `x.f` is.
        out = self._place(self._unwrapped(c->base))
        if out.d == &null || !out.whole {
            return MovePlace()
        }

        var *cur?       = unwrap!(c->base)->type_
        var i:    usize = 0
        while i < c->steps.size() {
            var *st   = c->steps.get(i)
            var arrow = st->access_kind == ChainExpr::AccessKind::Arrow
            if !arrow && st->access_kind != ChainExpr::AccessKind::Dot {
                break
            }

            // `->` on a pointer; a user `op ->` returns storage of its own.
            if arrow {
                if cur == &null || self._tu.pointee(cur) == &null {
                    out.opaque = true
                    break
                }

                out.through()
            }

            var *fd? = dyn_cast_if_present<FieldDecl>(st->resolved_decl)
            if fd == &null || fd->is_static() {
                break
            }

            // `t.1` is bound to the tuple's field `_1` but has no name node
            // (an ordinal is not an identifier): the path spells the ordinal.
            if st->is_tuple_index() {
                out.field(f"{st->index}", fd)
            } else {
                out.field(self.sc->ctx->get_spelling(unwrap!(st->name)->name), fd)
            }

            cur = st->resolved_type
            i += 1
        }

        out.whole = i == c->steps.size()
        out.rest  = c->steps.size() - i
        return out
    }

    /// `n`, the field `f` named bare, which only a field's default does: the
    /// same storage `self.f` is in a method. A default has no `self`, so the
    /// record stands for the object and every default of it shares that root.
    priv fn _default_place(self, n: *NamedIdentExpr, f: *FieldDecl) -> MovePlace {
        var out    = MovePlace()
        var *dc?   = f->semantic_dc
        var *root? = if (dc != &null) => (dc->owner_decl()) else => &null
        if root == &null || f->is_static() {
            return out
        }

        out.d     = root
        out.name  = n
        out.path  = self.sc->ctx->get_spelling(n->name)
        out.shown = out.path.copy()
        out.whole = true
        out.segs.push(f)
        return out
    }

    /// Locals and parameters, `self` included. Not fields, not statics.
    prot fn _tracked(self, d: *Decl?) -> bool {
        if isa_and_present<ParamDecl>(d) {
            return true
        }

        if isa_and_present<VariableDecl>(d) {
            return !cast<VariableDecl>(unwrap!(d))->is_static()
        }

        return false
    }

    /// `a` and `b` are one type, cv aside; false when either is unknown.
    prot fn _same_type(self, a: *Type?, b: *Type?) -> bool {
        if a == &null || b == &null {
            return false
        }

        var *ca? = canon_unqual(
            if (a->canonical != &null) => (a->canonical) else => a,
        )

        var *cb? = canon_unqual(
            if (b->canonical != &null) => (b->canonical) else => b,
        )

        return ca != &null && ca == cb
    }
}
