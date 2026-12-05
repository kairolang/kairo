/// --- The Kairo Project ----------------------- Sema/Check/Move/Args.k --- ///
///
///   MoveCheck, part: one argument and its parameter. An argument to a `@move`
///   parameter moves, whatever its type, and its type must be movable
///   (lifecycle_of(sc)->facts_of): an error names the type and why. A MOVE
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
    decl_name,
    peel_ref,
    place_has_const_root,
}
import AST::LangItems::LangAttrs
import AST::Node::Base::{
    Decl,
    Expr,
    Type,
}
import AST::Node::CanonicalNodes::{
    RecordType,
    canon_quals,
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
    GenericParamType,
}
import AST::ParamMode::ParamMode
import Diagnostic::NoteText::type_declared_here
import Diagnostic::Registry::DiagID
import Sema::Check::ClassLifecycle::{
    LifecycleFacts,
    LifecycleTri,
    lifecycle_of,
    moves_on_pass,
}
import Sema::Check::EffectPropagation::{
    panic_bind_call,
    panic_call_receiver,
    panic_dep,
}
import Sema::Check::Move::Marks
import Sema::Check::Move::MoveCheck::MoveCheck
import Sema::Check::Move::Panics
import Sema::Check::Move::Places
import Sema::Check::Move::Report
import Sema::Check::Move::State::MoveKind
import Sema::Check::Move::Transfers
import Sema::Type::ArgumentDeduction::Deduction

extend MoveCheck {
    /// `e` passed to `p` (null for a pack tail) in `mode`. By value
    /// means a Kairo `x: T`, a C++ `T`, a pack tail, or a C++ `T&&`, which a
    /// MOVE argument binds as an xvalue (CallTyping::arg_info). A C++
    /// `const T&` / `T&` borrows. A COPY argument is copied, or against a
    /// forwarding reference deduces `T&`; _transfer passes over it.
    prot fn _pass(self, e: *Expr, p: *ParamDecl?, mode: ParamMode, callee: *FunctionDecl? = null) {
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
        if e->value_category == Expr::ValueCategory::LValue && self._returns_forwarded(callee, p) {
            self._mark_addr(e)
            return
        }

        var rref = p != &null && self._rref_param(p)
        // A Kairo `const x: T` is a reference to the caller's object for the
        // whole call (Doc: Functions, Parameter passing modes): a MOVE
        // argument is borrowed, not moved, and stays live. So is one of a
        // dependent type, which a MOVE instance must be free to read again.
        if !rref && p != &null && p->is_const && !p->is_pack {
            var *at? = canon_unqual(e->type_)
            if moves_on_pass(self.sc, e->type_)
                || at != &null && (at->is_dependent() || at->is_instantiation_dependent()) {
                return
            }
        }

        // A C++ `T&&` binds an xvalue (`std::move(x)`), and a Kairo `const x: T`
        // is a `const T&`, and a pack forwards (`create<T>(...args)`): none copies, so a deleted copy constructor is
        // not in play (only a plain by-value parameter copies its argument).
        var borrows = rref || p != &null && (p->is_const || p->is_pack)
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

            return
        }

        self._transfer_checked(
            e,
            if (rref) => ("into a " + LangAttrs::quoted(LangAttrs::param_move()) + " parameter")
            else => "into a by-value parameter",
            !borrows,
                 if (p == &null) => (MoveKind::UnknownParam)
            else if (rref || p->is_pack) => (MoveKind::RefParam)
            else => MoveKind::Transfer,
            if (p != &null) => (self._pass_dest(p)) else => &null,
        )
    }

    /// The type of `p` as the call being bound instantiates it
    /// (`_pass_call`): the callee's own parameters read at the call's
    /// arguments and its receiver's, so a transfer into `v: T` of
    /// `Vector<C>::push` is one into a `C`. `p`'s written type when it
    /// names no parameter, or when one it names is not bound here.
    prot fn _pass_dest(self, p: *ParamDecl) -> *Type? {
        if p->type_ == &null || self._pass_call == &null || self._pass_fn == &null {
            return p->type_
        }

        if !panic_dep(p->type_) {
            return p->type_
        }

        var *n?    = self._pass_call
        var *f?    = self._pass_fn
        var *recv? = panic_call_receiver(&self._tu, n, f)
        var d      = Deduction(self.sc, &null)
        // An extension's own parameters are the receiver's arguments its
        // target names; a constructor's record is the type it builds.
        var *rr? = dyn_cast_if_present<RecordType>(canon_unqual(recv))
        if rr != &null {
            d.bind_extension_of(f, rr)
        }

        if n->ctor_decl != &null && n->type_ != &null && recv == &null {
            d.bind_from_record(n->type_)
        }

        if !panic_bind_call(&self._tu, &d, f, n, recv) {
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
        if via_free || !f->is_method() {
            ops.push(lhs)
        }

        ops.push(rhs)
        self._pass_operands(unwrap!(f), ops)
        self._operator_panics(opd)
    }

    /// `x as T` through a converting constructor is the construction
    /// `T(x)` (OperatorLowering): `x` is its one argument, so a MOVE `x`
    /// moves into a by-value parameter exactly as in a written `T(x)`.
    prot fn _ctor_cast_operand(self, n: *Expressions::TypeCastExpr) {
        var *f? = dyn_cast_if_present<FunctionDecl>(n->resolved_ctor)
        if f == &null || n->operand == &null || n->is_poisoned() {
            return
        }

        var ops: [*Expr]
        ops.push(n->operand)
        self._pass_operands(unwrap!(f), ops)
    }

    /// Each of `ops` passed to the parameter of `f` at its position, `self`
    /// not counted: the operands of a call that has no argument list.
    priv fn _pass_operands(self, f: *FunctionDecl, const ops: [*Expr]) {
        var view: [*ParamDecl]
        for var i: usize = 0; i < f->params.size(); ++i {
            if f->params[i] != &null && !f->params[i]->is_self {
                view.push(f->params[i])
            }
        }

        for var i: usize = 0; i < ops.size() && i < view.size(); ++i {
            if ops[i] != &null {
                self._pass(ops[i], view[i], view[i]->mode, f)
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

    /// `p` is a C++ forwarding reference (`S&&` on an unqualified template
    /// parameter `S`) and `f` returns `S&` or `S&&`: the argument comes back.
    priv fn _returns_forwarded(self, f: *FunctionDecl?, p: *ParamDecl?) -> bool {
        if f == &null || p == &null || f->return_type == &null || !self._rref_param(p) {
            return false
        }

        var *s?  = peel_ref(canon_unqual(self._canon(p->type_)))
        var *rt? = canon_unqual(self._canon(f->return_type))
        var *r?  = peel_ref(rt)
        if r == rt
            || canon_quals(s) != 0
            || !isa_and_present<GenericParamType>(canon_unqual(s))
            || !isa_and_present<GenericParamType>(canon_unqual(r)) {
            return false
        }

        var *a = cast<GenericParamType>(unwrap!(canon_unqual(s)))
        var *b = cast<GenericParamType>(unwrap!(canon_unqual(r)))
        return a == b || a->owner == b->owner && a->param_index == b->param_index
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

        if e->type_ != &null {
            var *c?  = canon_unqual(e->type_)
            var *rd? = self._tu.record_decl(c)
            if rd != &null {
                // A tuple's facts are its elements' folded (ClassLifecycle::
                // facts_of_type); its pattern's hang on the parameters.
                var is_tup = self._tu.is_tuple(c)
                var tf     = lifecycle_of(self.sc)->facts_of_type(c)
                var unsafe *facts = if (is_tup) => (unsafe &tf)
                                    else => unsafe (lifecycle_of(self.sc)->facts_of(rd) as unsafe *LifecycleFacts)
                // A definite No only. An instance has facts of its own (ClassLifecycle, Instances); only a pattern reads Unknown.
                if facts->movable == LifecycleTri::No {
                    var b = self.sc->diag->report(
                        DiagID::SC051E,
                        e->range.start,
                        f"cannot move a value of type '{self._tu.str(c)}': {facts->why_not_movable}",
                    )

                    b.first(e->range)
                    if !is_tup { // a tuple is declared nowhere.
                        b.note(rd->range.start, type_declared_here())->child_first(
                            rd->range,
                        )
                    }

                    b.emit()
                    e->poison()
                    self.n_errored += 1
                    return
                }
            }
        }

        // A const place cannot be left moved-from (and C++ binds no `T&&`
        // to it), whatever its type.
        var *x? = self._tu.strip_parens(e)
        if x != &null
            && x->value_category == Expr::ValueCategory::LValue
            && (self._const_place(x) || self._const_root(e) || place_has_const_root(x)) {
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
            return
        }

        self._mark(
            e,
            "into a " + LangAttrs::quoted(LangAttrs::param_move()) + " parameter",
            MoveKind::MoveParam,
        )
    }
}
