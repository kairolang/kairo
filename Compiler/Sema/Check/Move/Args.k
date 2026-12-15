/// --- The Kairo Project ----------------------- Sema/Check/Move/Args.k --- ///
///
///   MoveCheck, part: one argument and its parameter. An argument to a `@move`
///   parameter moves, whatever its type, and its type must be movable
///   (Copies.k, _unmovable): an error names the type and why. A MOVE
///   value passed to a by-value parameter or a C++ `T&&` is a transfer
///   (Transfers.k); a C++ `T&` or `const T&` borrows, and its address is taken
///   (Marks.k). A user operator's operands are its arguments: binary, compound
///   assignment and subscript alike; so is the operand of a cast through a
///   converting constructor.
///
///   \par Boundary
///     Called by Calls.k, Assign.k, Exprs.k (operators) and Callees.k
///     (_lref_param). Reads `_pass_call` / `_pass_fn`, writes no field of its
///     own.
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
    decl_is_imported,
    decl_name,
    place_has_const_root,
    returns_forwarded,
}
import AST::ExprFacts::callee_expr_decl
import AST::LangItems::LangAttrs
import AST::Node::Base::{
    Decl,
    Expr,
    Type,
}
import AST::Node::CanonicalNodes::{
    RecordType,
    canon_unqual,
}
import AST::Node::Casting::{
    cast,
    dyn_cast_if_present,
    isa,
    isa_and_present,
}
import AST::Node::Declarations::{
    FunctionDecl,
    ParamDecl,
}
import AST::Node::Expressions
import AST::Node::PrimaryExpressions::{
    ChainExpr,
    NamedIdentExpr,
}
import AST::Node::Types::{
    CXXLValueRefType,
    CXXRValueRefType,
    FixedArrayType,
}
import AST::ParamMode::ParamMode
import AST::Visitor::RecursiveASTVisitor::named_call_arg_value
import Diagnostic::Registry::DiagID
import Sema::Check::ClassLifecycle::moves_on_pass
import Sema::Check::EffectPropagation::{
    panic_bind_call,
    panic_call_receiver,
    panic_dep,
}
import Sema::Check::Move::Copies
import Sema::Check::Move::Marks
import Sema::Check::Move::MoveCheck::MoveCheck
import Sema::Check::Move::Panics
import Sema::Check::Move::Places
import Sema::Check::Move::Report
import Sema::Check::Move::State::MoveKind
import Sema::Check::Move::Transfers
import Sema::Type::ArgumentDeduction::Deduction
import Sema::Type::Conversion::Conversion
import Support::NullAddr::is_null_addr

extend MoveCheck {
    /// `e` passed to `p` (null for a pack tail) in `mode`. By value
    /// means a Kairo `x: T`, a C++ `T`, a pack tail, or a C++ `T&&`, which a
    /// MOVE argument binds as an xvalue (CallTyping::arg_info). A C++
    /// `const T&` / `T&` borrows. A COPY argument is copied, or against a
    /// forwarding reference deduces `T&`; _transfer passes over it.
    /// `recv`: the type of the object an operator with no call of its own
    /// runs on (_pass_dest).
    prot fn _pass(self,
                  e:      *Expr,
                  p:      *ParamDecl?,
                  mode:   ParamMode,
                  callee: *FunctionDecl? = null,
                  recv:   *Type?         = null) {
        if mode == ParamMode::Move {
            self._move_arg(e)
            return
        }

        if mode == ParamMode::Inout {
            self._mark_addr(e)
            return
        }

        if mode != ParamMode::Value {
            return
        }

        // A receiver passed as written (`Scalable::scale(a, 2)`) is the
        // object the method runs on, by address: nothing leaves it.
        if p != &null && p->is_self {
            return
        }

        if p != &null && self._lref_param(p) {
            self._mark_addr(e)
            return
        }

        // An lvalue at a forwarding reference `S&&` deduces `S = U&`
        // ([temp.deduct.call]/3) and binds as a `U&`. Read as a borrow only
        // when the callee hands that same parameter back by reference
        // (`_Stream&& operator<<(_Stream&&, const T&)`, so `out << s` leaves
        // `out` usable); any other forwarding callee (`std::move`) moves.
        if e->value_category == Expr::ValueCategory::LValue && returns_forwarded(callee, p) {
            self._mark_addr(e)
            return
        }

        var rref = p != &null && self._rref_param(p)
        // the hand-off leaves its argument moved-from as a `@move` parameter
        // does. a const MOVE place can't be: C++ would copy it out of the
        // const xvalue through a deleted copy ctor. a COPY one is copied.
        // as_value: a C++ container's element is typed `const T&`
        if rref
            && self._handoff
            && moves_on_pass(self.sc, self._tu.as_value(e->type_))
            && self._const_move_arg(e) {
            return
        }

        // A Kairo `const x: T` is a reference to the caller's object for the
        // whole call (Doc: Functions, Parameter passing modes): a MOVE
        // argument is borrowed, not moved, and stays live. So is one of a
        // dependent type, which a MOVE instance must be free to read again.
        // An argument the parameter's type wraps is no borrow: the reference
        // binds a new `T?` the value goes into, as for a by-value `x: T?`.
        var wraps = !rref && p != &null && self._wraps_arg(e, p, callee, recv)
        if !rref && p != &null && p->is_const && !p->is_pack && !wraps {
            var *at? = canon_unqual(e->type_)
            if moves_on_pass(self.sc, e->type_)
                || at != &null && (at->is_dependent() || at->is_instantiation_dependent()) {
                return
            }
        }

        // A C++ `T&&` binds an xvalue (`std::move(x)`), and a Kairo `const x: T`
        // is a `const T&`, and a pack forwards (`create<T>(...args)`): none copies, so a deleted copy constructor is
        // not in play (only a plain by-value parameter copies its argument).
        var borrows = rref || p != &null && (p->is_const && !wraps || p->is_pack)
        // The one argument `__builtin_construct_at<T>(ptr, x)` builds its
        // `T` from, when it is a `T`: the pack forwards it to `T`'s
        // transfer constructor, a real transfer of the whole of it.
        if p != &null && !rref && self._constructs_from(e) {
            self._transfer_checked(
                e,
                "into the object it constructs",
                false,
                MoveKind::Transfer,
                e->type_,
            )

            self._note_forward(e)
            return
        }

        self._transfer_checked(
            e,
                 if (rref) => ("into a " + LangAttrs::quoted(
                LangAttrs::param_move(),
            ) + " parameter")
            else if (wraps) => (f"into the '{self._tu.str(self._pass_dest(unwrap!(p), callee, recv))}' a 'const' parameter takes")
            else => "into a by-value parameter",
            !borrows,
                 if (p == &null) => (MoveKind::UnknownParam)
            else if (rref || p->is_pack) => (MoveKind::RefParam)
            else => MoveKind::Transfer,
            if (p != &null) => (self._pass_dest(p)) else => &null,
        )

        // a call that answers an xvalue may hand `x` itself back, and
        // `x = f(move(x))` would build it from what it is replacing
        var *pc? = self._pass_call
        if rref
            && self._moves_local(e)
            && (pc == &null || unwrap!(pc)->value_category != Expr::ValueCategory::XValue) {
            self._note_forward(e)
        }

        if p == &null && callee == &null {
            self._note_taker(e)
        }
    }

    /// `e` at the `const` parameter `p` is wrapped: `p` is a `T?` and `e` a
    /// `T` (Conversion::wraps). The conversion builds a new value from `e`,
    /// so `e` is transferred; any other argument of `p` is read where it is.
    prot fn _wraps_arg(self,
                       e:      *Expr,
                       p:      *ParamDecl,
                       callee: *FunctionDecl?,
                       recv:   *Type? = null) -> bool {
        if !p->is_const || p->is_pack || p->is_self || e->type_ == &null || e->is_poisoned() {
            return false
        }

        return Conversion(self.sc).wraps(
            self._canon(e->type_),
            self._canon(self._pass_dest(p, callee, recv)),
        )
    }

    /// The type of `p` as the call being bound instantiates it
    /// (`_pass_call`): the callee's own parameters read at the call's
    /// arguments and its receiver's, so a transfer into `v: T` of
    /// `Vector<C>::push` is one into a `C`. An operator has no call:
    /// `callee` is its function and `recv` the type it runs on. `p`'s
    /// written type when it names no parameter, or when one it names is not
    /// bound here.
    prot fn _pass_dest(self,
                       p:      *ParamDecl,
                       callee: *FunctionDecl? = null,
                       recv:   *Type?         = null) -> *Type? {
        var *n? = self._pass_call
        var *f? = if (n != &null) => (self._pass_fn) else => callee
        if p->type_ == &null || f == &null || !panic_dep(p->type_) {
            return p->type_
        }

        var *on? = if (n != &null) => (panic_call_receiver(&self._tu, n, f)) else => recv
        var d = Deduction(self.sc, &null)
        // An extension's own parameters are the receiver's arguments its
        // target names; a constructor's record is the type it builds.
        var *rr? = dyn_cast_if_present<RecordType>(canon_unqual(on))
        if rr != &null {
            d.bind_extension_of(f, rr)
        }

        if n != &null && n->ctor_decl != &null && n->type_ != &null && on == &null {
            d.bind_from_record(n->type_)
        }

        if !panic_bind_call(&self._tu, &d, f, n, on) {
            return p->type_
        }

        var *t? = d.substitute(
            if (unwrap!(p->type_)->canonical != &null) => (unwrap!(p->type_)->canonical) else => p->type_,
        )

        return if (t != &null) => (t) else => p->type_
    }

    /// `e` is the single value `__builtin_construct_at<T>(ptr, e)` builds
    /// its object from and is itself a `T` (`_pass_call` is that call).
    priv fn _constructs_from(self, e: *Expr?) -> bool {
        var *n? = self._pass_call
        var *f? = self._pass_fn
        if n == &null || f == &null || e == &null || e->type_ == &null || n->args.size() != 2 {
            return false
        }

        if n->args[1] != e || decl_name(f) != "__builtin_construct_at" {
            return false
        }

        // The type it builds is its first type argument: the instance's,
        // or as written where the call names a generic parameter.
        var built: *Type? = null
        if n->instance != &null && unwrap!(n->instance)->args.size() > 0 {
            built = unwrap!(n->instance)->args[0]
        } else if n->dep_args.size() > 0 {
            built = n->dep_args[0]
        } else {
            var *c?  = self._tu.strip_parens(n->callee)
            var *ni? = dyn_cast_if_present<NamedIdentExpr>(c)
            var *ch? = dyn_cast_if_present<ChainExpr>(c)
            if ni != &null && ni->generic_args.size() > 0 {
                built = ni->generic_args.get(0)->ty
            } else if ch != &null
                && ch->steps.size() > 0
                && ch->steps.get(ch->steps.size() - 1)->generic_args.size() > 0 {
                built = ch->steps.get(ch->steps.size() - 1)->generic_args.get(0)->ty
            }
        }

        return self._same_type(built, e->type_)
    }

    /// `e` is `f(x)` with `x` a whole local or parameter of the function's
    /// own, so a C++ `T&&` parameter may bind `x` in place of a temporary
    /// `f` moved it into. Nothing the callee reaches otherwise can be `x`,
    /// where an element (`v.insert(it, move(v[0]))`), a pointee or an
    /// `@inout` parameter may be storage the callee shifts as it runs. A
    /// fixed array is spelled as its record only as a value.
    priv fn _moves_local(self, e: *Expr) -> bool {
        var *c? = dyn_cast_if_present<Expressions::CallExpr>(
            self._tu.strip_parens(e),
        )

        if c == &null
            || c->args.size() != 1
            || is_null_addr(c->args[0])
            || isa_and_present<FixedArrayType>(canon_unqual(e->type_)) {
            return false
        }

        var *x? = dyn_cast_if_present<NamedIdentExpr>(
            self._tu.strip_parens(c->args[0]),
        )

        if x == &null || self._place(x).d == &null {
            return false
        }

        var *p? = dyn_cast_if_present<ParamDecl>(x->resolved_decl)
        return p == &null || p->mode != ParamMode::Inout
    }

    /// `e` is a call of the builtin `move` given to what builds or takes its
    /// object through a reference, `__builtin_construct_at` or a C++ `T&&`
    /// parameter: its argument gets there as it is (SemaContext::
    /// forward_sites). The call's result is a prvalue the reference would
    /// bind and the callee move again, a second move and a destroy of a
    /// temporary. The argument stays moved-from and keeps its destructor
    /// (MoveKind::MoveParam), which frees what a callee did not take.
    priv fn _note_forward(self, e: *Expr) {
        if self._is_move_call(e) {
            self.sc->forward_sites.insert(
                unwrap!(self._tu.strip_parens(e)) as usize as u64,
            )
        }
    }

    /// `e` is `move(x)`, a call of the builtin `move`.
    priv fn _is_move_call(self, e: *Expr) -> bool {
        var *c? = dyn_cast_if_present<Expressions::CallExpr>(
            self._tu.strip_parens(e),
        )

        if c == &null || is_null_addr(unwrap!(c)->callee) || unwrap!(c)->args.size() != 1 {
            return false
        }

        if is_null_addr(unwrap!(c)->args[0]) || named_call_arg_value(unwrap!(c)->args[0]) != &null {
            return false
        }

        var *f? = dyn_cast_if_present<FunctionDecl>(callee_expr_decl(unwrap!(c)->callee))
        return f != &null && self._tu.is_builtin_move(unwrap!(f))
    }

    /// `e` is `move(x)` of a local, the one argument of a member call on a
    /// C++ record of a dependent type, whose overload only the instance
    /// picks: kept with the call (SemaContext::forward_takers). A `T&&`
    /// member may bind `x` as in _note_forward; a `const T&` one must not,
    /// `x` is released with the call and not at the end of its scope.
    priv fn _note_taker(self, e: *Expr) {
        var *n? = self._pass_call
        if n == &null || n->args.size() != 1 || !self._moves_local(e) || !self._is_move_call(e) {
            return
        }

        var *ch? = dyn_cast_if_present<ChainExpr>(
            self._tu.strip_parens(n->callee),
        )

        if ch == &null || ch->steps.size() == 0 {
            return
        }

        var *st = ch->steps.get(ch->steps.size() - 1)
        if st->name == &null
            || st->generic_args.size() > 0
            || st->access_kind != ChainExpr::AccessKind::Dot
                && st->access_kind != ChainExpr::AccessKind::Arrow {
            return
        }

        var *r? = canon_unqual(panic_call_receiver(&self._tu, n, &null))
        if r != &null
            && isa<RecordType>(r)
            && r->is_dependent()
            && decl_is_imported(cast<RecordType>(r)->decl) {
            self.sc->forward_takers[unwrap!(self._tu.strip_parens(e)) as usize as u64] = unwrap!(n) as usize as u64
        }
    }

    /// A user operator is a call: its operands are its arguments, the left
    /// one the receiver when the operator is a member. Binary operators,
    /// compound assignments (`acc += s`) and subscripts (`acc[t]`, the base
    /// the left operand) alike.
    prot fn _operator_operands(self, opd: *Decl?, via_free: bool, lhs: *Expr, rhs: *Expr) {
        var *f? = dyn_cast_if_present<FunctionDecl>(opd)
        if f == &null {
            return
        }

        var ops: [*Expr]
        var free         = via_free || !f->is_method()
        if free {
            ops.push(lhs)
        }

        ops.push(rhs)
        var *recv? = if (!free) => (lhs->type_) else => &null
        self._pass_operands(unwrap!(f), ops, recv)
        self._operator_panics(opd)
    }

    /// The operand of a cast that takes it by value. `x as T` through a
    /// converting constructor is the construction `T(x)` (OperatorLowering):
    /// `x` is its one argument, so a MOVE `x` moves into a by-value
    /// parameter exactly as in a written `T(x)`. `x as T?` from a `T`
    /// (TypeCastExpr::nullable_wrap) is the implicit wrap, so `x` transfers
    /// into the nullable as in `var y: T? = x`.
    prot fn _cast_operand(self, n: *Expressions::TypeCastExpr) {
        if is_null_addr(n->operand) || n->is_poisoned() {
            return
        }

        if n->nullable_wrap {
            self._transfer(
                n->operand,
                f"into the '{self._tu.str(n->type_)}' of the cast",
                n->type_,
            )

            return
        }

        var *f? = dyn_cast_if_present<FunctionDecl>(n->resolved_ctor)
        if f == &null {
            return
        }

        var ops: [*Expr]
        ops.push(n->operand)
        self._pass_operands(unwrap!(f), ops, n->type_)
    }

    /// Each of `ops` passed to the parameter of `f` at its position, `self`
    /// not counted: the operands of a call that has no argument list.
    /// `recv` is the type `f` runs on, or builds.
    priv fn _pass_operands(self, f: *FunctionDecl, const ops: [*Expr], recv: *Type?) {
        var view: [*ParamDecl]
        for var i: usize = 0; i < f->params.size(); ++i {
            if !is_null_addr(f->params[i]) && !f->params[i]->is_self {
                view.push(f->params[i])
            }
        }

        for var i: usize = 0; i < ops.size() && i < view.size(); ++i {
            if !is_null_addr(ops[i]) {
                self._pass(ops[i], view[i], view[i]->mode, f, recv)
            }
        }
    }

    /// `p` reaches the caller's object by reference: an `@inout` or a C++
    /// `T&` / `const T&` parameter. What the body leaves moved-from in it
    /// is moved-from in the caller's argument (_record_out).
    prot fn _by_ref_param(self, p: *ParamDecl) -> bool {
        return p->mode == ParamMode::Inout || self._lref_param(p)
    }

    /// `p` is a C++ `T&` or `const T&` parameter.
    prot fn _lref_param(self, p: *ParamDecl) -> bool {
        if p->type_ == &null {
            return false
        }

        var *t? = if (unwrap!(p->type_)->canonical != &null) => (unwrap!(p->type_)->canonical) else => p->type_
        return isa_and_present<CXXLValueRefType>(canon_unqual(t))
    }

    /// `p` is a C++ `T&&` parameter (a forwarding reference included).
    priv fn _rref_param(self, p: *ParamDecl) -> bool {
        if p->type_ == &null {
            return false
        }

        var *t? = if (unwrap!(p->type_)->canonical != &null) => (unwrap!(p->type_)->canonical) else => p->type_
        return isa_and_present<CXXRValueRefType>(canon_unqual(t))
    }

    /// `obj.m(...)` / `p->m(...)` bind the receiver; `Type::m(obj, ...)` does not.
    prot fn _callee_binds_receiver(self, callee: *Expr) -> bool {
        var *c? = self._tu.strip_parens(callee)
        if c == &null || !isa<ChainExpr>(c) {
            return false
        }

        var *ce = cast<ChainExpr>(c)
        if ce->steps.size() == 0 {
            return false
        }

        var *last = ce->steps.get(ce->steps.size() - 1)
        return last->access_kind != ChainExpr::AccessKind::ColonColon
    }

    /// (a) movability of the type; (b) the binding becomes moved-from.
    priv fn _move_arg(self, e: *Expr) {
        if e->is_poisoned() {
            return
        }

        self.n_moves += 1
        if self._unmovable(e) {
            return
        }

        // A const place cannot be left moved-from (and C++ binds no `T&&`
        // to it), whatever its type.
        if self._const_move_arg(e) {
            return
        }

        self._mark(
            e,
            "into a " + LangAttrs::quoted(LangAttrs::param_move()) + " parameter",
            MoveKind::MoveParam,
        )
    }

    /// SC301E when `e`, an argument that leaves its place moved-from (a
    /// `@move` parameter, the hand-off `cxx::std::move(x)`), is a const
    /// place. True when reported.
    priv fn _const_move_arg(self, e: *Expr) -> bool {
        var *x? = self._tu.strip_parens(e)
        if x == &null
            || x->value_category != Expr::ValueCategory::LValue
            || !(self._const_place(x) || self._const_root(e) || place_has_const_root(x)) {
            return false
        }

        var mv = LangAttrs::quoted(LangAttrs::param_move())
        var b = self.sc->diag->report(
            DiagID::SC301E,
            e->range.start,
            f"'{self._spelled(x)}' is const, so it cannot be passed to a {mv} parameter, which leaves its argument moved-from",
        )

        b.first(e->range)
        var pl = self._place(e)
        if pl.d != &null {
            b.note(pl.d->range.start, "declared const here")->child_first(
                pl.d->range,
            )
        }

        b.emit()
        e->poison()
        self.n_errored += 1
        return true
    }
}
