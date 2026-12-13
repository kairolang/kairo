/// --- The Kairo Project -------------------- Sema/Check/Move/Binders.k --- ///
///
///   MoveCheck, part: copies of binders. `yield` of a place, and the copy a
///   plain `for` binder makes of each element: SC182E when the element type
///   cannot be copied, a transfer or a deprecated-copy warning otherwise.
///
///   \par Boundary
///     Called by the class's traverse_yield_stmt hook and by Stmts.k
///     (RangedForStmt). Writes `_inst_binders`; transfers through Transfers.k
///     and Pending.k.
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

import AST::DeclFacts::place_has_const_root
import AST::Node::Base::{
    Decl,
    Expr,
}
import AST::Node::CanonicalNodes::{
    canon_has_const,
    canon_unqual,
}
import AST::Node::Casting::dyn_cast_if_present
import AST::Node::Declarations::FunctionDecl
import AST::Node::Statements
import AST::Node::Statements::IterKind
import AST::OperatorFacts::OperatorFacts
import Diagnostic::NoteText::type_declared_here
import Diagnostic::Registry::DiagID
import Sema::Check::ClassLifecycle::{
    LifecycleFacts,
    moves_on_pass,
}
import Sema::Check::Move::Copies
import Sema::Check::Move::Flow
import Sema::Check::Move::MoveCheck::MoveCheck
import Sema::Check::Move::Pending
import Sema::Check::Move::Places
import Sema::Check::Move::Report
import Sema::Check::Move::Transfers
import Support::NullAddr::is_null_addr
import Token::TokenKind::TokenKind

extend MoveCheck {
    /// `yield e` of a const lvalue: the generator copies it to a frame local
    /// (EmitIR::_yield; the promise's `T&` cannot bind it and its `T&&`
    /// cannot take an lvalue), so a type that cannot be copied is refused
    /// here. A temporary is yielded by `T&&` and copies nothing.
    ///
    /// A loop over a generator moves each value it yields into its binder
    /// (IterLowering::_given), so in a `-> yield T` function with a MOVE
    /// `T`, `yield x` of a local or a by-value parameter is a move out of
    /// it: `x` is moved-from until it is assigned again. Any other place of
    /// a MOVE type (`self.f`, `*p`, an element) is not the generator's to
    /// give up, and cannot be copied either. A COPY value, and a non-const
    /// lvalue in a record's `op in` (whose loop copies each value it
    /// yields), is yielded by address.
    prot fn _walk_yield(self, n: *Statements::YieldStmt) -> *Statements::YieldStmt {
        var out = self._base_traverse_yield_stmt(n)
        // A generator destroyed while suspended here leaves every open block.
        self._exit_check_between(self._block_locals.size(), 0)
        if is_null_addr(n->value) || n->value->is_poisoned() || n->value->type_ == &null {
            return out
        }

        // `yield x as T` of an x of type T yields x (_through_identity)
        var *x? = self._tu.strip_parens(self._through_identity(n->value))
        if x == &null || x->value_category != Expr::ValueCategory::LValue {
            return out
        }

        if canon_has_const(x->type_) || self._const_place(x) || place_has_const_root(x) {
            if !self._no_copy(
                n->value,
                f"'{self._spelled(x)}' is const, and a generator yields a const value by copying it",
            ) {
                self._deprecated_copy_place(n->value, "out of the generator")
            }

            return out
        }

        if self._fn == &null
            || (self._fn->is_operator && OperatorFacts::single_kind(self._fn) == TokenKind::KwIn) {
            return out
        }

        // A value of a generic parameter's type moves at the instances that
        // cannot copy it (_dependent_transfer).
        // An untyped one is left to C++, which moves a returned local
        // itself: the instance helper would copy it wherever it can.
        if !moves_on_pass(self.sc, n->value->type_) {
            if self._returned_local(x) && n->value->type_ != &null {
                self._dependent_transfer(n->value)
            }

            return out
        }

        if self._returned_local(x) {
            self._transfer(
                n->value,
                "out of the generator, to the loop reading it",
            )

            return out
        }

        self._no_copy(
            n->value,
            f"a generator gives up the value it yields, and '{self._spelled(x)}' is not a local or a by-value parameter it can move from",
        )

        return out
    }

    /// `for x in xs`: a plain binder is a copy of each element (IterLowering,
    /// Binders), so an element type that cannot be copied is refused at the
    /// binder rather than in clang. The element is a place for an
    /// array, a slice and what a generator points at (`-> yield *T`), and
    /// for a C++ range whose `*it` is an lvalue; a C++ `*it` that returns a
    /// value builds the binder in place, and the value of a generator (a
    /// `-> yield T` function called for the loop, a `Yield<T>`) is moved
    /// into it. `*x` binds the address and copies nothing.
    ///
    /// A binder list destructures each element, and each plain binder is a
    /// copy of its part: over a pointer part (`op in` yielding
    /// `(*const K, *V)`) a copy of what it points at, over a value part a
    /// copy of the part. Over a generator value the parts are moved, as a
    /// lone binder is.
    prot fn _for_binder_copies(self, n: *Statements::RangedForStmt) {
        var k = n->iter_kind
        if k != IterKind::Array
            && k != IterKind::Slice
            && k != IterKind::User
            && k != IterKind::Cxx {
            return
        }

        if k == IterKind::Cxx
            && (n->cxx_deref == &null
                || unwrap!(n->cxx_deref)->value_category != Expr::ValueCategory::LValue) {
            return
        }

        for var i: usize = 0; i < n->bindings.size(); ++i {
            var *ib? = n->bindings.get(i)->decl
            if ib != &null && ib->borrow_inst {
                self._inst_binders.push(ib)
            }
        }

        if n->bindings.size() == 1 {
            self._for_binder_copy(n, n->bindings.get(0), false)

            return
        }

        // A generator value's tuple is given up at the next step, and its
        // parts are moved into the binders (IterLowering::_given). A pointer
        // part binds the pointer itself, which copies.
        if k == IterKind::User
            && n->iter_op == &null
            && n->iter_yield != Statements::IterYield::Pointer
            && n->iter_yield != Statements::IterYield::UnsafePointer {
            return
        }

        for var i: usize = 0; i < n->bindings.size(); ++i {
            var *bn = n->bindings.get(i)
            if is_null_addr(bn) || bn->is_discard {
                continue
            }

            self._for_binder_copy(n, bn, self._tuple_yield_pointer_part(n, i))
        }
    }

    /// Part `i` of `n`'s tuple yield is a pointer (`-> yield (*const K, *V)`),
    /// so a `const *k` binder takes it without copying what it points at.
    priv fn _tuple_yield_pointer_part(self, n: *Statements::RangedForStmt, i: usize) -> bool {
        if n->iter_yield != Statements::IterYield::Tuple || n->iter_op == &null {
            return false
        }

        var forms = self._tu.fn_iter_yield_elems(
            dyn_cast_if_present<FunctionDecl>(self._tu.pattern_of(n->iter_op)),
        )

        return i < forms.size() && forms[i] != Statements::IterYield::Value
    }

    /// One plain binder `bn` of `n`, a copy of its element or part:
    /// refused (SC182E) when that cannot be copied. `pointer_part`: `bn`
    /// destructures a pointer part of a tuple yield, so `const *` before its
    /// name binds the pointer.
    priv fn _for_binder_copy(self,
                             n:            *Statements::RangedForStmt,
                             bn:           *Statements::Binding,
                             pointer_part: bool) {
        var *bd? = bn->decl
        if bd == &null || bd->type_ == &null || bd->is_poisoned() {
            return
        }

        // A borrowing binder copies nothing (StmtTyping::_binder_modes).
        if bd->borrows || bd->borrow_inst {
            return
        }

        var k = n->iter_kind
        var *t? = if (unwrap!(bd->type_)->canonical != &null) => (unwrap!(bd->type_)->canonical)
                        else => bd->type_
        var tf             = LifecycleFacts()
        var rd:     *Decl? = null
        var *facts?        = self._uncopyable_facts(t, &tf, &rd)
        if facts == &null {
            self._deprecated_copy(
                bn->range,
                t,
                f"the loop binder '{self.sc->ctx->get_spelling(bd->name)}' is a copy of each element",
                &null,
            )

            return
        }

        // A generator value gives each value it yields up at the next
        // step: a binder of the element's own type takes it by move
        // (IterLowering::_given). A record's `op in` is asked for the
        // record's elements, which stay where they are, and are copied.
        if n->bindings.size() == 1
            && k == IterKind::User
            && n->iter_op == &null
            && n->iter_elem != &null
            && canon_unqual(n->iter_elem) == canon_unqual(t) {
            return
        }

        var nm = self.sc->ctx->get_spelling(bd->name)
        var ts = self._tu.str(self._tu.as_value(t))
        var b = self.sc->diag->report(
            DiagID::SC182E,
            bn->range.start,
            f"cannot copy a value of type '{ts}': {facts->why_not_copyable}",
        )

        b.first(bn->range)
        // A value-yielding `op in` takes no `*x` binder (StmtTyping::
        // _iter_yield_rule): the element's address comes from `-> yield *T`.
        // `const *k` fits a pointer part through either `op in` form.
        var how = f"bind '*{nm}' for the element's address instead"
        // `*x` is refused (SC298E) where the element is read-only: through
        // `op in (const self)` on a const iterable or a type with no other
        // form, or as a `*const T` (a const vector, a set).
        if n->iter_yield == Statements::IterYield::Pointer
            && self._tu.pointer_binder_refused(n, 0) {
            how = f"bind 'const *{nm}' for a pointer to it instead"
        }

        if pointer_part {
            how = f"bind 'const *{nm}' for a pointer to it instead"
        } else if n->iter_yield == Statements::IterYield::Value
            || n->iter_yield == Statements::IterYield::Tuple {
            // Where a `*x` binder keeps the loop on `op in (const self)`,
            // that form has to yield `*const T` and the binder is `const *x`.
            var pt = "*"
            var pb = "*"
            if self._tu.const_form_kept(n) {
                pt = "*const "
                pb = "const *"
            }

            how = f"its 'op in' yields values; declare it '-> yield {pt}{ts}' and bind '{pb}{nm}' for the element's address"
        }

        var what = if (n->bindings.size() == 1) => ("each element")
                   else => ("its part of each element")
        b.note(
            bn->range.start,
            f"the loop binder '{nm}' is a copy of {what}; {how}",
        )

        if pointer_part && bn->shorthand.empty() && bn->type_ == &null {
            var ins = if (bn->is_explicit) => ("*") else => ("const *")
            if !bn->is_explicit || bn->is_const {
                b.insert(
                    unwrap!(bn->name)->range.start,
                    ins,
                    f"bind a pointer to the part",
                )
            }
        }

        if rd != &null {
            b.note(rd->range.start, type_declared_here())->child_first(
                unwrap!(rd)->range,
            )
        }

        b.emit()
        bd->poison()
        self.n_errored += 1
    }
}
