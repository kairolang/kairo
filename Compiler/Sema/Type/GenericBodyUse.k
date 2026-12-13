/// --- The Kairo Project ------------------- Sema/Type/GenericBodyUse.k --- ///
///
/// A generic body that uses a value of a type parameter in a way only
/// some instances allow: a copy, when a call binds it to a fixed array,
/// and a write, when a call binds it to a const type.
///
///   \detail
///     A generic body is typed once, over its parameters, so a use that
///     some instance cannot make passes there and only that instance
///     fails. CallTyping asks this scan at each call whose deduction binds
///     a parameter to such a type, and reports the call.
///
///     BodyUse::CopiesArray. An array is not a value type (collections.mdx):
///     it is initialized from a list literal and from nothing else
///     (LiteralTyping::reject_array_copy, SC083E). `fn <T> f(const a: T)
///     { var b: T = a }` passes over T, and only `T = [i32; 2]` copies an
///     array. A copy is a variable initialized from anything but a list
///     literal, or an `=` assignment, of a type that is exactly such a
///     parameter. A by-value parameter of it is SC045E at the argument
///     (CallTyping::_array_by_value) and a result of it is CallTyping's own
///     check.
///
///     BodyUse::WritesConst. `[T;]` from a `[const u64;]` and `*T` from a
///     `*const i64` deduce `T = const ...`; a body that writes a place of
///     exactly T writes a const value in that instance (SC071E). A write is
///     an assignment of any kind or a `++` / `--` whose target is such a
///     place, and a `&` that can write one: the `@inout` marker, and `&s[i]`
///     on a slice or a vector, which takes the place form of the subscript.
///     `const &` cannot write.
///
///     A use inside a callee the body calls is that callee's call, and a
///     generic record's members are not scanned here (their parameters are
///     the record's, bound by its instance, not by a call). The body may
///     not be typed yet (a callee defined after its caller): a place's type
///     then comes from the declared type of the binding it names, through
///     `*p` and through a subscript of an array, a slice or a vector.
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

import AST::DeclFacts::decl_pattern
import AST::ExprFacts::strip_parens
import AST::Node::Base::{
    Decl,
    Expr,
    Type,
}
import AST::Node::CanonicalNodes::{
    RecordType,
    canon_has_const,
    canon_unqual,
}
import AST::Node::Casting::{
    cast,
    dyn_cast,
    dyn_cast_if_present,
    isa,
    isa_and_present,
}
import AST::Node::Declarations::{
    FunctionDecl,
    ParamDecl,
    VariableDecl,
}
import AST::Node::Expressions::{
    AssignOperatorExpr,
    ListLiteralExpr,
    SubscriptExpr,
    UnaryOperatorExpr,
}
import AST::Node::PrimaryExpressions::NamedIdentExpr
import AST::Node::Types::{
    FixedArrayType,
    GenericParamType,
    NullableType,
    PointerType,
}
import AST::Visitor::RecursiveASTVisitor::RecursiveASTVisitor
import Sema::Type::Substitution::DeducedBinding
import Support::NullAddr::is_null_addr
import Token::TokenKind::TokenKind

/// What the scan looks for, and which bindings it is about.
pub enum BodyUse derives u8 {
    CopiesArray, ///< a copy of a parameter bound to a fixed array (SC083E).
    WritesConst, ///< a write to a parameter bound to a const type (SC071E).
}

/// `t` through its canonical, top-level qualifiers off.
fn plain_canon(t: *Type?) -> *Type? {
    if t == &null {
        return &null
    }

    return if (t->canonical != &null) => (canon_unqual(t->canonical)) else => canon_unqual(t)
}

pub class GenericBodyUseScan derives RecursiveASTVisitor<GenericBodyUseScan> {
    priv var _bindings: [DeducedBinding]
    priv var _use:      BodyUse
    /// Representatives of the records whose subscript is their element
    /// (slice, vector): an untyped `s[i]` reads its type off them.
    priv var _views: [*Decl]

    /// The first use found, or null; `what` says what it is.
    pub var site: *Expr? = null
    pub var what: string = ""
    /// The parameter it uses, and the type the call binds it to.
    pub var param: *GenericParamType? = null
    pub var bound: *Type?             = null

    fn GenericBodyUseScan(self,
                          const bindings: [DeducedBinding],
                          use:            BodyUse,
                          const views:    [*Decl]) {
        self._bindings = bindings.copy()
        self._use      = use
        self._views    = views.copy()
    }

    /// `b` is a binding this scan is about. A const binding counts only
    /// for a function's own parameter: a record's is bound by its instance,
    /// and its constructor initializes a const field, which is no write.
    pub fn binds(self, b: *DeducedBinding) -> bool {
        var *t? = b->ty
        if t == &null {
            return false
        }

        if self._use == BodyUse::CopiesArray {
            return isa_and_present<FixedArrayType>(plain_canon(t))
        }

        if !isa_and_present<FunctionDecl>(b->owner) {
            return false
        }

        var *c? = if (t->canonical != &null) => (t->canonical) else => t
        return canon_has_const(c)
    }

    /// `t` is exactly a type parameter this scan is about: recorded.
    pub fn bound_param(self, t: *Type?) -> bool {
        var *g? = dyn_cast_if_present<GenericParamType>(plain_canon(t))
        if g == &null || g->is_pack {
            return false
        }

        for var i: usize = 0; i < self._bindings.size(); ++i {
            var *b = &self._bindings[i]
            if b->owner != g->owner || b->index != g->param_index || b->ty == &null {
                continue
            }

            if !self.binds(b) {
                return false
            }

            self.param = g
            self.bound = if (self._use == BodyUse::CopiesArray) => (plain_canon(
                             b->ty,
                         ))
                         else => b->ty
            return true
        }

        return false
    }

    /// `t` names the parameter `g` anywhere in its structure: `T`, `*T`,
    /// `[T;]`, `[T; N]`, `T?`, a record over T. The argument of a
    /// parameter so declared is one T is deduced from.
    pub fn mentions(self, t: *Type?, g: *GenericParamType?) -> bool {
        var *c? = plain_canon(t)
        if c == &null || g == &null {
            return false
        }

        var *cg? = dyn_cast<GenericParamType>(c)
        if cg != &null {
            return cg->owner == g->owner && cg->param_index == g->param_index
        }

        var *pt? = dyn_cast<PointerType>(c)
        if pt != &null {
            return self.mentions(pt->pointee, g)
        }

        var *nt? = dyn_cast<NullableType>(c)
        if nt != &null {
            return self.mentions(nt->inner, g)
        }

        var *at? = dyn_cast<FixedArrayType>(c)
        if at != &null {
            return self.mentions(at->element, g)
        }

        var *rt? = dyn_cast<RecordType>(c)
        if rt != &null {
            for var i: usize = 0; i < rt->args.size(); ++i {
                if self.mentions(rt->args[i], g) {
                    return true
                }
            }
        }

        return false
    }

    priv fn _found(self, site: *Expr?, what: string) {
        self.site = site
        self.what = what
        self.stop = true
    }

    fn visit_variable_decl(self, n: *VariableDecl) -> bool {
        if self._use != BodyUse::CopiesArray || self.site != &null || n->init == &null {
            return true
        }

        var *v? = strip_parens(n->init)
        if v == &null || isa<ListLiteralExpr>(v) {
            return true
        }

        // `var b = a` before the body is typed: its type is the init's.
        var *t? = if (n->type_ != &null) => (n->type_) else => self._place_type(n->init)
        if self.bound_param(t) {
            self._found(n->init, "this initializer copies")
        }

        return true
    }

    fn visit_assign_operator_expr(self, n: *AssignOperatorExpr) -> bool {
        if self.site != &null || is_null_addr(n->lhs) {
            return true
        }

        if self._use == BodyUse::CopiesArray && n->op_token.kind != TokenKind::OpEqual {
            return true
        }

        if self.bound_param(self._place_type(n->lhs)) {
            var what = if (self._use == BodyUse::CopiesArray) => ("this assignment copies")
                       else => "this assignment writes"
            self._found(n, what)
        }

        return true
    }

    fn visit_unary_operator_expr(self, n: *UnaryOperatorExpr) -> bool {
        if self._use != BodyUse::WritesConst || self.site != &null || is_null_addr(n->operand) {
            return true
        }

        var k = n->op_token.kind
        if k == TokenKind::OpPlusPlus || k == TokenKind::OpMinusMinus {
            if self.bound_param(self._place_type(n->operand)) {
                self._found(n, "this writes")
            }

            return true
        }

        if k != TokenKind::OpAmp || n->const_addr {
            return true
        }

        // the marker passes the place to an `@inout` parameter, and `&s[i]`
        // on a slice or a vector takes the place form (`op []=`), which a
        // view of const elements does not have: either can write it
        if !n->is_mode_marker {
            var *sub? = dyn_cast_if_present<SubscriptExpr>(
                strip_parens(n->operand),
            )

            if sub == &null || self._view_arg(self._place_type(sub->base)) == &null {
                return true
            }
        }

        if self.bound_param(self._place_type(n->operand)) {
            self._found(n, "this takes a pointer that can write")
        }

        return true
    }

    /// The type of the place `e`: its own, or, before the body is typed,
    /// the declared type of the binding it names, through `*p` and a
    /// subscript of an array, a slice or a vector.
    priv fn _place_type(self, e: *Expr?) -> *Type? {
        var *x? = strip_parens(e)
        if x == &null {
            return &null
        }

        if x->type_ != &null {
            return x->type_
        }

        var *u? = dyn_cast<UnaryOperatorExpr>(x)
        if u != &null {
            if u->op_token.kind != TokenKind::OpStar || u->fix != UnaryOperatorExpr::Fix::Prefix {
                return &null
            }

            var *pt? = dyn_cast_if_present<PointerType>(
                plain_canon(self._place_type(u->operand)),
            )

            return if (pt != &null) => (pt->pointee) else => &null
        }

        var *s? = dyn_cast<SubscriptExpr>(x)
        if s != &null {
            return self._element_of(self._place_type(s->base))
        }

        if !isa<NamedIdentExpr>(x) {
            return &null
        }

        var *d? = cast<NamedIdentExpr>(x)->resolved_decl
        if d != &null && isa<ParamDecl>(d) {
            return cast<ParamDecl>(d)->type_
        }

        if d != &null && isa<VariableDecl>(d) {
            return cast<VariableDecl>(d)->type_
        }

        return &null
    }

    /// The element `c[i]` names on a `c` of type `t`: an array's, or the
    /// argument of a slice or a vector. Null for anything else, whose
    /// `op []` only the typed body knows.
    priv fn _element_of(self, t: *Type?) -> *Type? {
        var *c?  = plain_canon(t)
        var *at? = dyn_cast_if_present<FixedArrayType>(c)
        if at != &null {
            return at->element
        }

        return self._view_arg(c)
    }

    /// The element of `t` when it is a slice or a vector; null otherwise.
    priv fn _view_arg(self, t: *Type?) -> *Type? {
        var *rt? = dyn_cast_if_present<RecordType>(plain_canon(t))
        if rt == &null || rt->args.size() != 1 {
            return &null
        }

        var *p? = decl_pattern(rt->decl)
        for var i: usize = 0; i < self._views.size(); ++i {
            if self._views[i] == p {
                return rt->args[0]
            }
        }

        return &null
    }
}
