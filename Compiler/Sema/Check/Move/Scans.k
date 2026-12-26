/// --- The Kairo Project ---------------------- Sema/Check/Move/Scans.k --- ///
///
///   The small visitors MoveCheck runs over a statement or an expression: the
///   writes to plain binders whose mode each instance decides, and whether a
///   body only reads a local (BinderWriteScan, also asked by ArrayIndexCheck,
///   InitElision and ExtentFold), whether a statement assigns a binding whole
///   (WholeAssignScan, for delayed initialization) and whether an expression
///   names a binding (NameScan).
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

import AST::ASTSupport::FrozenList
import AST::Context::InstantiationRegistry::InstanceEntry
import AST::DeclFacts::param_is_type_pack
import AST::ExprFacts::{
    lane_form_callee,
    setter_store_target,
}
import AST::LangItems::FormatKind
import AST::Node::Base::{
    Decl,
    Expr,
    Stmt,
    Type,
}
import AST::Node::CanonicalNodes::{
    LaneVectorType,
    canon_unqual,
}
import AST::Node::Casting::{
    cast,
    dyn_cast,
    dyn_cast_if_present,
    isa,
}
import AST::Node::Declarations::{
    FieldDecl,
    FunctionDecl,
    VariableDecl,
}
import AST::Node::Expressions
import AST::Node::PrimaryExpressions::{
    ChainExpr,
    NamedIdentExpr,
    StringLiteralExpr,
}
import AST::Node::Statements
import AST::Node::Types::{
    CXXLValueRefType,
    CXXRValueRefType,
    FixedArrayType,
    FunctionPointerType,
    PointerType,
    strip_nullables,
}
import AST::ParamMode::ParamMode
import AST::Visitor::RecursiveASTVisitor::RecursiveASTVisitor
import Sema::Check::ParamEscape::{
    call_param_arg,
    called_fn,
    param_borrows,
}
import Sema::SemaContext::SemaContext
import Sema::Type::Substitution::Substitution
import Sema::Type::TypeUtil::TypeUtil
import Support::NullAddr::is_null_addr
import Token::TokenKind::TokenKind

/// What a body does to locals it names (`binders`), for two askers.
///
/// MoveCheck reads `sites`: the known writes to a generic body's plain
/// binders whose mode each instance decides (VariableDecl::borrow_inst): an
/// assignment or compound assignment to the binder or a part of it, `++` /
/// `--`, its address taken for writing (`&x`, an `@inout` marker), and a
/// call of a method that is not `const` on it. An instance that cannot copy
/// the binder's type binds it read-only, so each of these is an error there
/// (ConformanceChecking::_check_reuse), and a mention that may or may not
/// write is not one.
///
/// A proof that a local keeps its value asks `only_reads`, where such a
/// mention counts as a write. A mention is a read only where the node around
/// it is known to take the value: an operand of a builtin operator, an
/// index, a range's end, a `match` scrutinee, an f-string hole, an
/// initializer, an argument whose parameter is a copy (_pass). Every other
/// mention may write, one through a reference to const too: C++ reached
/// through it may cast the `const` away. So a `const self` call, a
/// `const x: T` argument, a user operator's receiver and `yield x` each
/// count as a write, and so does a node this class does not know.
pub class BinderWriteScan derives RecursiveASTVisitor<BinderWriteScan> {
    pub var binders: [*Decl]
    pub var sites:   [*Expr]
    pub var of:      [*Decl]
    /// Set by only_reads alone: null leaves `sites` the only answer.
    priv var _sc: *SemaContext? = null
    /// The mentions a parent has claimed as reads and the walk has not
    /// reached yet: a parent is visited before its operands.
    priv var _reads: [*Expr]
    priv var _doubt: bool    = false

    fn BinderWriteScan(self) { }

    /// Every mention in `body` of `d`, a local of a scalar type, is known to
    /// be a read, so `d` holds one value throughout `body`.
    pub static fn only_reads(sc: *SemaContext, d: *Decl, body: *Stmt) -> bool {
        var scan = BinderWriteScan()
        scan._sc = sc
        scan.binders.push(d)
        scan.dyn()->dispatch_stmt(body)
        return scan.sites.size() == 0 && !scan._doubt
    }

    /// The binder of `binders` that `e`, a place, is rooted at: `x`,
    /// `x.f`, `x[i]`, parens aside.
    priv fn _root(self, e: *Expr?) -> *Decl? {
        var *x? = e
        while x != &null {
            if isa<Expressions::ParenExpr>(x) {
                x = cast<Expressions::ParenExpr>(x)->inner
            } else if isa<ChainExpr>(x) {
                x = cast<ChainExpr>(x)->base
            } else if isa<Expressions::SubscriptExpr>(x) {
                x = cast<Expressions::SubscriptExpr>(x)->base
            } else {
                break
            }
        }

        if x == &null || !isa<NamedIdentExpr>(x) {
            return &null
        }

        var *d? = cast<NamedIdentExpr>(x)->resolved_decl
        for var i: usize = 0; i < self.binders.size(); ++i {
            if self.binders[i] == d {
                return d
            }
        }

        return &null
    }

    priv fn _note(self, site: *Expr, place: *Expr?) {
        var *d? = self._root(place)
        if d != &null {
            self.sites.push(site)
            self.of.push(d)
        }
    }

    /// `e` is taken for its value: a binder it names, through parentheses,
    /// a cast to its own type, the sides of a `??` and the arms of an `if` or
    /// a `match`, is read there. Not where an `op as` converts it, whose
    /// `self` is the variable, nor for the pointer a closure holds of what it
    /// captured by `|*x|`.
    priv fn _read(self, e0: *Expr?) {
        if self._sc == &null {
            return
        }

        var *e? = e0
        while e != &null {
            if unwrap!(self._sc)->implicit_conv_of(e) != &null {
                return
            }

            if isa<Expressions::ParenExpr>(e) {
                e = cast<Expressions::ParenExpr>(e)->inner
            } else if isa<Expressions::NamedArgExpr>(e) {
                e = cast<Expressions::NamedArgExpr>(e)->value
            } else if isa<Expressions::TypeCastExpr>(e)
                && cast<Expressions::TypeCastExpr>(e)->identity {
                e = cast<Expressions::TypeCastExpr>(e)->operand
            } else {
                break
            }
        }

        if e == &null {
            return
        }

        var *id? = dyn_cast<NamedIdentExpr>(e)
        if id != &null {
            if !id->capture_ptr && self._root(e) != &null {
                self._reads.push(e)
            }

            return
        }

        // `a ?? b` is the side it picks, not a copy of it.
        var *o? = dyn_cast<Expressions::BinaryOperatorExpr>(e)
        if o != &null
            && o->resolved_op == &null
            && o->op_token.kind == TokenKind::OpQuestionQuestion
            && self._holds(o->type_, &null, &null) {
            self._read(o->lhs)
            self._read(o->rhs)
            return
        }

        var *c? = dyn_cast<Expressions::IfExpr>(e)
        if c != &null && self._holds(c->type_, &null, &null) {
            self._read(c->then_expr)
            for var i: usize = 0; i < c->else_ifs.size(); ++i {
                self._read(c->else_ifs.get(i)->body)
            }

            self._read(c->else_expr)
            return
        }

        var *m? = dyn_cast<Expressions::MatchExpr>(e)
        if m != &null && self._holds(m->type_, &null, &null) {
            for var i: usize = 0; i < m->cases.size(); ++i {
                self._read(m->cases.get(i)->expression)
            }
        }
    }

    /// A `t` made from a binder's value holds a copy of it. `t` is read
    /// through the instance `inst` and the record `on` that declares it. Not a
    /// C++ reference, nor a C++ record, whose constructor may take one, nor a
    /// type still open, which an instance may make either.
    priv fn _holds(self, t0: *Type?, inst: *InstanceEntry?, on: *Type?) -> bool {
        if self._sc == &null || t0 == &null {
            return false
        }

        var *t? = if (t0->canonical != &null) => (t0->canonical) else => t0
        if unwrap!(t)->is_dependent() && (inst != &null || on != &null) {
            var s = Substitution(unwrap!(self._sc))
            s.keep_unbound = true
            if inst != &null {
                s.bind_instance_args(inst->primary, inst->args, true)
            }

            if on != &null {
                s.bind_from_record(
                    canon_unqual(
                        if (on->canonical != &null) => (on->canonical) else => on,
                    ),
                )
            }

            t = s.substitute(t)
        }

        var *u? = canon_unqual(strip_nullables(t))
        if u == &null || u->is_dependent() || isa<CXXLValueRefType>(u) || isa<CXXRValueRefType>(u) {
            return false
        }

        return !TypeUtil(unwrap!(self._sc)).is_cxx_record(u)
    }

    /// `e` passed to parameter `i` of `f`: read where the parameter is a
    /// copy. Not a pack, whose elements C++ deduces as references in a call
    /// that an instance resolves.
    priv fn _pass(self, e: *Expr?, f: *FunctionDecl, i: usize, inst: *InstanceEntry?, on: *Type?) {
        var *p? = f->params[i]
        if e != &null
            && p != &null
            && !p->is_pack
            && !param_is_type_pack(p)
            && self._holds(p->type_, inst, on)
            && !param_borrows(f, i) {
            self._read(e)
        }
    }

    /// The operands of the user operator `opd` that it copies: `lhs` is a
    /// member's receiver, never a copy, and a free one's first argument, `rhs`
    /// the other (null for a unary).
    priv fn _operands(self,
                      opd:      *Decl?,
                      via_free: bool,
                      lhs:      *Expr?,
                      rhs:      *Expr?,
                      inst:     *InstanceEntry?) {
        var *f? = dyn_cast_if_present<FunctionDecl>(opd)
        if self._sc == &null || f == &null || lhs == &null {
            return
        }

        var free       = via_free || !f->is_method()
        var at:  usize = if (free) => 0 else => 1
        for var i: usize = 0; i < f->params.size(); ++i {
            var *p = f->params[i]
            if is_null_addr(p) {
                continue
            }

            if p->is_self && !free {
                continue
            }

            if at < 2 {
                self._pass(if (at == 0) => lhs else => rhs, unwrap!(f), i, inst, lhs->type_)
            }

            at += 1
        }
    }

    /// The arguments of `n` that its callee copies. A callee that is not known
    /// yet (a call an instance resolves) claims none.
    priv fn _arguments(self, n: *Expressions::CallExpr) {
        if self._sc == &null {
            return
        }

        if lane_form_callee(n) != "" {
            for var i: usize = 0; i < n->args.size(); ++i {
                self._read(n->args[i])
            }

            return
        }

        var *f? = if (n->functor_op != &null) => (dyn_cast_if_present<FunctionDecl>(
                      n->functor_op,
                  ))
                  else => (called_fn(n))
        var tu = TypeUtil(unwrap!(self._sc))
        if f != &null {
            var *on? = tu.receiver_type(n->callee)
            for var i: usize = 0; i < f->params.size(); ++i {
                var recv  = false
                var *arg? = call_param_arg(n, unwrap!(f), i, &recv)
                if !recv {
                    self._pass(arg, unwrap!(f), i, n->instance, on)
                }
            }

            // A C `...` takes copies.
            if f->ffi_c_variadic {
                for var i: usize = f->params.size(); i < n->args.size(); ++i {
                    self._read(n->args[i])
                }
            }

            return
        }

        if is_null_addr(n->callee) || n->callee->type_ == &null {
            return
        }

        var *fp? = dyn_cast_if_present<FunctionPointerType>(
            canon_unqual(tu.strip_nullable(n->callee->type_)),
        )

        if fp == &null {
            return
        }

        for var i: usize = 0; i < n->args.size() && i < fp->params.size() && i < fp->modes.size(); ++i {
            if fp->modes[i] == ParamMode::Value && self._holds(fp->params[i], &null, &null) {
                self._read(n->args[i])
            }
        }
    }

    /// The fields of an initializer of record type `t`.
    priv fn _fields(self, fields: *FrozenList<Expressions::InitField>, t: *Type?) {
        for var i: usize = 0; i < fields->size(); ++i {
            var *x  = fields->get(i)
            var *f? = dyn_cast_if_present<FieldDecl>(x->field_decl)
            if f != &null && self._holds(f->type_, &null, t) {
                self._read(x->value)
            }
        }
    }

    /// The elements of a literal. Under -fcxx-implicit-conv an element may be
    /// built by a C++ constructor, which no element records.
    priv fn _elements(self, es: *FrozenList<*Expr>) {
        if self._sc == &null || unwrap!(self._sc)->cxx_implicit_conv_on() {
            return
        }

        for var i: usize = 0; i < es->size(); ++i {
            self._read(*es->get(i))
        }
    }

    fn visit_named_ident_expr(self, n: *NamedIdentExpr) -> bool {
        if self._sc == &null || self._root(n) == &null {
            return true
        }

        for var i: usize = 0; i < self._reads.size(); ++i {
            if self._reads[i] == n {
                self._reads[i] = self._reads[self._reads.size() - 1]
                self._reads.pop()
                return true
            }
        }

        self._doubt = true
        return true
    }

    /// Foreign code can name any local, and the tree holds only its text.
    fn visit_inline_block_stmt(self, n: *Statements::InlineBlockStmt) -> bool {
        self._doubt = true
        return true
    }

    fn visit_binary_operator_expr(self, n: *Expressions::BinaryOperatorExpr) -> bool {
        var is_in = n->op_token.kind == TokenKind::KwIn
        if n->resolved_op == &null {
            if n->op_token.kind != TokenKind::OpQuestionQuestion
                && self._holds(n->lhs->type_, &null, &null)
                && self._holds(n->rhs->type_, &null, &null) {
                self._read(n->lhs)
                self._read(n->rhs)
            }
        } else if !is_in {
            self._operands(
                n->resolved_op,
                n->op_via_free,
                n->lhs,
                n->rhs,
                n->op_instance,
            )
        } else if !n->op_via_free {
            // `x in xs` runs on `xs`.
            self._operands(
                n->resolved_op,
                false,
                n->rhs,
                n->lhs,
                n->op_instance,
            )
        }

        return true
    }

    fn visit_subscript_expr(self, n: *Expressions::SubscriptExpr) -> bool {
        if n->resolved_op != &null {
            self._operands(
                n->resolved_op,
                n->op_via_free,
                n->base,
                n->index,
                n->op_instance,
            )

            return true
        }

        var *t? = n->base->type_
        if t != &null && t->canonical != &null {
            t = t->canonical
        }

        var *u? = canon_unqual(t)
        if u != &null && (isa<FixedArrayType>(u) || isa<PointerType>(u) || isa<LaneVectorType>(u)) {
            self._read(n->index)
        }

        return true
    }

    fn visit_type_cast_expr(self, n: *Expressions::TypeCastExpr) -> bool {
        if n->resolved_op != &null {
            self._operands(
                n->resolved_op,
                n->op_via_free,
                n->operand,
                &null,
                n->op_instance,
            )
        } else if !n->identity
            && n->resolved_ctor == &null
            && self._holds(n->target, &null, &null) {
            self._read(n->operand)
        }

        return true
    }

    fn visit_range_expr(self, n: *Expressions::RangeExpr) -> bool {
        self._read(n->begin)
        self._read(n->end)
        return true
    }

    fn visit_match_expr(self, n: *Expressions::MatchExpr) -> bool {
        self._read(n->scrutinee)
        return true
    }

    fn visit_match_stmt(self, n: *Statements::MatchStmt) -> bool {
        self._read(n->scrutinee)
        return true
    }

    fn visit_string_literal_expr(self, n: *StringLiteralExpr) -> bool {
        for var i: usize = 0; i < n->parts.size() && i < n->fmt_holes.size(); ++i {
            // An `op as` prints through its `self`, the variable. A
            // deferred hole with a kind is a plain enum's, read as a value.
            var *h = n->fmt_holes.get(i)
            if h->conv == &null && (!h->deferred || h->kind != FormatKind::None) {
                self._read(n->parts[i])
            }
        }

        return true
    }

    fn visit_named_initializer_expr(self, n: *Expressions::NamedInitializerExpr) -> bool {
        self._fields(&n->fields, n->type_)
        return true
    }

    fn visit_anon_initializer_expr(self, n: *Expressions::AnonInitializerExpr) -> bool {
        self._fields(&n->fields, n->type_)
        return true
    }

    fn visit_list_literal_expr(self, n: *Expressions::ListLiteralExpr) -> bool {
        self._elements(&n->elements)
        self._read(n->repeat_count)
        return true
    }

    fn visit_tuple_literal_expr(self, n: *Expressions::TupleLiteralExpr) -> bool {
        self._elements(&n->elements)
        return true
    }

    fn visit_set_literal_expr(self, n: *Expressions::SetLiteralExpr) -> bool {
        self._elements(&n->elements)
        return true
    }

    /// An explicit copy, `|x|`; `|*x|` and `|const *x|` hold its address.
    fn visit_closure_expr(self, n: *Expressions::ClosureExpr) -> bool {
        for var i: usize = 0; i < n->captures.size(); ++i {
            var *c = n->captures.get(i)
            if !c->by_ptr && c->name != &null {
                self._read((c->name as *Expr?))
            }
        }

        return true
    }

    fn visit_variable_decl(self, n: *VariableDecl) -> bool {
        if self._holds(n->type_, &null, &null) {
            self._read(n->init)
        }

        return true
    }

    fn visit_return_stmt(self, n: *Statements::ReturnStmt) -> bool {
        self._read(n->value)
        return true
    }

    /// The extent of a written `[T; n]`.
    fn visit_fixed_array_type(self, n: *FixedArrayType) -> bool {
        self._read(n->size_expr)
        return true
    }

    fn visit_assign_operator_expr(self, n: *Expressions::AssignOperatorExpr) -> bool {
        self._note(n, n->lhs)
        var *s? = setter_store_target(n)
        if s != &null {
            var *f = cast<FunctionDecl>(unwrap!(s->resolved_op))
            self._pass(
                n->rhs,
                f,
                f->params.size() - 1,
                s->op_instance,
                s->base->type_,
            )
        } else if n->resolved_op != &null {
            self._operands(
                n->resolved_op,
                n->op_via_free,
                n->lhs,
                n->rhs,
                n->op_instance,
            )
        } else if self._holds(n->lhs->type_, &null, &null) {
            self._read(n->rhs)
        }

        return true
    }

    fn visit_unary_operator_expr(self, n: *Expressions::UnaryOperatorExpr) -> bool {
        var k = n->op_token.kind
        if k == TokenKind::OpPlusPlus
            || k == TokenKind::OpMinusMinus
            || k == TokenKind::OpAmp && !n->const_addr {
            self._note(n, n->operand)
        } else if n->resolved_op != &null {
            self._operands(
                n->resolved_op,
                n->op_via_free,
                n->operand,
                &null,
                n->op_instance,
            )
        } else if k == TokenKind::OpMinus
            || k == TokenKind::OpPlus
            || k == TokenKind::OpExclaim
            || k == TokenKind::OpTilde
            || k == TokenKind::KwNot {
            self._read(n->operand)
        }

        return true
    }

    fn visit_call_expr(self, n: *Expressions::CallExpr) -> bool {
        self._arguments(n)
        var *c? = dyn_cast<ChainExpr>(n->callee)
        if c == &null || c->steps.size() == 0 {
            return true
        }

        var *f? = dyn_cast_if_present<FunctionDecl>(
            c->steps.get(c->steps.size() - 1)->resolved_decl,
        )

        if f != &null && f->mutates_receiver() {
            self._note(n, c->base)
        }

        return true
    }
}

/// Whether a statement assigns the whole of one binding anywhere inside
/// it (`x = e`, a closure's body included), and whether the binding can
/// then start with no object (MoveCheck::_delays_init). Not when one of
/// those assignments stands in a `finally` body, which FinallyLowering
/// moves into a record's destructor, where the local is reached through a
/// pointer and cannot be built in place; nor when one writes the name in
/// parentheses (`(x) = e`), which EmitIR does not build in place.
pub class WholeAssignScan derives RecursiveASTVisitor<WholeAssignScan> {
    pub var  d:       *Decl? = null
    pub var  found:   bool   = false
    pub var  refused: bool   = false
    priv var _fin:    usize  = 0

    fn WholeAssignScan(self) { }

    fn traverse_finally_stmt(self, n: *Statements::FinallyStmt) -> *Statements::FinallyStmt {
        self._fin += 1
        var out = RecursiveASTVisitor<WholeAssignScan>::traverse_finally_stmt(
            self,
            n,
        )

        self._fin -= 1
        return out
    }

    fn visit_assign_operator_expr(self, n: *Expressions::AssignOperatorExpr) -> bool {
        if n->op_token.kind != TokenKind::OpEqual {
            return true
        }

        var *x? = n->lhs
        while x != &null && isa<Expressions::ParenExpr>(x) {
            x = cast<Expressions::ParenExpr>(x)->inner
        }

        if x != &null
            && isa<NamedIdentExpr>(x)
            && cast<NamedIdentExpr>(x)->resolved_decl == self.d {
            self.found = true
            if self._fin > 0 || x != n->lhs {
                self.refused = true
            }
        }

        return true
    }
}

/// Whether an expression names one binding anywhere inside it.
pub class NameScan derives RecursiveASTVisitor<NameScan> {
    pub var d:     *Decl? = null
    pub var found: bool   = false

    fn NameScan(self) { }

    fn visit_named_ident_expr(self, n: *NamedIdentExpr) -> bool {
        if n->resolved_decl == self.d {
            self.found = true
        }

        return true
    }
}
