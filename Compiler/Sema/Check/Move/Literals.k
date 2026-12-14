/// --- The Kairo Project ------------------- Sema/Check/Move/Literals.k --- ///
///
///   MoveCheck, part: literals. A fixed array, or a slice's backing array, is
///   initialized element by element, so a MOVE element is moved in. A vector,
///   set or map literal either moves each element into the container it builds
///   (_owner_literal) or copies them out of a backing array, which elements
///   that cannot be copied do not allow (SC182E). A tuple literal is its
///   record's initializer; one that is a match's scrutinee is never built.
///
///   \par Boundary
///     Called by the class's literal hooks. Transfers through Transfers.k and
///     Pending.k; writes SemaContext::built_literals and filled_literals.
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
import AST::LangItems::WellKnownType
import AST::Node::Base::{
    Decl,
    Expr,
    Type,
}
import AST::Node::Expressions
import Diagnostic::NoteText::type_declared_here
import Diagnostic::Registry::DiagID
import Sema::Check::ClassLifecycle::{
    LifecycleFacts,
    moves_on_pass,
}
import Sema::Check::Move::Copies
import Sema::Check::Move::MoveCheck::MoveCheck
import Sema::Check::Move::Pending
import Sema::Check::Move::Places
import Sema::Check::Move::Report
import Sema::Check::Move::Transfers
import Support::NullAddr::is_null_addr

extend MoveCheck {
    /// A fixed array, or a slice's backing array, is initialized element by
    /// element, so a MOVE element is moved in. A vector's elements go the
    /// way _owner_literal decides.
    prot fn _walk_list_literal(self,
                               n: *Expressions::ListLiteralExpr) -> *Expressions::ListLiteralExpr {
        // `[x; n]` evaluates `x` once per element: a prvalue is built in
        // each one, a place is copied into each (LiteralTyping refused one
        // that is not Copyable), so nothing is moved
        if n->repeat_count != &null {
            for var i: usize = 0; i < n->elements.size() && !self.stop; ++i {
                self.dispatch_expr(n->elements[i])
            }

            if !self.stop {
                self.dispatch_expr(unwrap!(n->repeat_count))
            }

            return n
        }

        var vec = n->elements.size() > 0 && n->type_ != &null && self._tu.is_vector_like(n->type_)
        var moved = vec
            && self._owner_literal(
                n,
                WellKnownType::Vector,
                "vector",
                self._tu.container_elem(n->type_),
                &null,
            )

        for var i: usize = 0; i < n->elements.size(); ++i {
            if self.stop {
                break
            }

            var *el = n->elements[i]
            self.dispatch_expr(el)
            if moved {
                self._move_elem(el, "vector literal")
            } else if !vec && !is_null_addr(el) && moves_on_pass(self.sc, el->type_) {
                self._move_elem(el, "array")
            } else if !vec && !is_null_addr(el) {
                // a generic element is the array's own copy: handed over at
                // its last use like any transfer, or a move-only instance
                // gets a deleted copy in the backend
                self._dependent_transfer(el)
            }
        }

        return n
    }

    /// A tuple literal is its record's initializer: each MOVE element is
    /// moved into its field, and an lvalue of a COPY type is copied there.
    /// A tuple that is a match's scrutinee is never built (MatchLowering
    /// binds each element as its own column), so nothing leaves its
    /// elements.
    prot fn _walk_tuple_literal(self,
                                n: *Expressions::TupleLiteralExpr) -> *Expressions::TupleLiteralExpr {
        var built = n != self._unbuilt_tuple
        for var i: usize = 0; i < n->elements.size(); ++i {
            if self.stop {
                break
            }

            var *el = n->elements[i]
            self.dispatch_expr(el)
            if !built || is_null_addr(el) {
                continue
            }

            if moves_on_pass(self.sc, el->type_) {
                self._move_elem(el, "tuple")
            } else {
                self._deprecated_copy_place(el, "into the tuple")
                self._dependent_transfer(el)
            }
        }

        return n
    }

    prot fn _walk_set_literal(self,
                              n: *Expressions::SetLiteralExpr) -> *Expressions::SetLiteralExpr {
        var moved = n->elements.size() > 0
            && n->type_ != &null
            && self._tu.is_set_like(n->type_)
            && self._owner_literal(
                n,
                WellKnownType::HashSet,
                "set",
                self._tu.container_elem(n->type_),
                &null,
            )

        for var i: usize = 0; i < n->elements.size(); ++i {
            if self.stop {
                break
            }

            self.dispatch_expr(n->elements[i])
            if moved {
                self._move_elem(n->elements[i], "set literal")
            }
        }

        return n
    }

    prot fn _walk_map_literal(self,
                              n: *Expressions::MapLiteralExpr) -> *Expressions::MapLiteralExpr {
        var kt: *Type? = null
        var vt: *Type? = null
        var moved = n->entries.size() > 0
            && n->type_ != &null
            && self._tu.map_key_value(n->type_, &kt, &vt)
            && self._owner_literal(n, WellKnownType::HashMap, "map", kt, vt)

        for var i: usize = 0; i < n->entries.size(); ++i {
            if self.stop {
                break
            }

            var *en = n->entries.get(i)
            self.dispatch_expr(en->key)
            if moved {
                self._move_elem(en->key, "map literal")
            }

            if self.stop {
                break
            }

            self.dispatch_expr(en->value)
            if moved {
                self._move_elem(en->value, "map literal")
            }
        }

        return n
    }

    /// How the non-empty vector, set or map literal `e` (a lang record
    /// `k` of `a` elements, a map of `a` keys and `b` values) takes
    /// its elements. True when it is built by TypeUtil::literal_build and
    /// each element is moved in, which the caller records element by
    /// element. False when the container copies the elements out of a
    /// backing array (ListLiteralLowering), which elements that cannot be
    /// copied do not allow: reported here, naming the element type, not in
    /// clang.
    ///
    /// A literal that fills the local it initializes transfers no container
    /// (TypeUtil::literal_fills). Any other is built in a local of its own
    /// and moved out of the expression, so its container must be a MOVE
    /// type.
    priv fn _owner_literal(self,
                           e:          *Expr,
                           k:          WellKnownType,
                           const what: string,
                           a:          *Type?,
                           b:          *Type?) -> bool {
        if e->is_poisoned() {
            return false
        }

        // The two-word library has one way to build a literal, whatever its
        // elements: LiteralTyping bound the calls.
        var two = self.sc->well_known->two_word()
        var by_move = two
            || !self._why_no_copy(a).is_empty()
            || b != &null && !self._why_no_copy(b).is_empty()
        var built = if (two) => (self.sc->literal_calls.count(e as usize as u64) != 0)
                    else => self._tu.literal_build(k).add != &null
        if !by_move || !built {
            if !self._literal_elems(e, a, what) && b != &null {
                self._literal_elems(e, b, what)
            }

            return false
        }

        if self._tu.literal_fills(self._init_owner, e) {
            self.sc->built_literals.insert(e as usize as u64)
            self.sc->filled_literals.insert(e as usize as u64)
            return true
        }

        var why = if (moves_on_pass(self.sc, e->type_)) => ("") else => self._why_no_copy(e->type_)
        if why.is_empty() {
            self.sc->built_literals.insert(e as usize as u64)
            return true
        }

        var ts = self._tu.str(self._tu.as_value(e->type_))
        var r = self.sc->diag->report(
            DiagID::SC182E,
            e->range.start,
            f"a {what} literal of elements that cannot be copied is built in place, so here it can only initialize a 'var' of type '{ts}': '{ts}' cannot be moved out of the expression, and it cannot be copied ({why})",
        )

        r.first(e->range)
        r.note(
            e->range.start,
            f"declare a 'var' of type '{ts}' with this literal as its whole initializer, and use the variable here",
        )

        r.emit()
        e->poison()
        self.n_errored += 1
        return false
    }

    /// The element `e` of a literal (`what`) that takes its elements by
    /// move: a transfer into it. A const element cannot be moved from, and
    /// only an explicit copy can stand in its place.
    priv fn _move_elem(self, e: *Expr?, const what: string) {
        if e == &null || e->is_poisoned() {
            return
        }

        var *x? = self._tu.strip_parens(e)
        if x == &null
            || x->value_category != Expr::ValueCategory::LValue
            || !moves_on_pass(self.sc, e->type_)
            || !(self._const_place(x) || self._const_root(e) || place_has_const_root(x)) {
            self._transfer(e, f"into the {what}")
            return
        }

        var ts   = self._tu.str(self._tu.as_value(e->type_))
        var name = self._spelled(x)
        var b = self.sc->diag->report(
            DiagID::SC182E,
            e->range.start,
            f"'{name}' is const, so it cannot be moved into the {what}, and a '{ts}' is never copied implicitly: only an explicit copy, '{name}.copy()', can be an element here",
        )

        b.first(e->range)
        if self._copies_itself(e) {
            self._copy_fix(
                &b,
                e,
                f"'{ts}' has a 'copy' method: write '{self._copy_text(e)}' to put a copy of '{name}' in the {what}",
                "copy it explicitly",
            )
        } else {
            b.note(
                e->range.start,
                f"'{ts}' declares no public 'fn copy(const self) -> Self'",
            )
        }

        var pl = self._place(e)
        if pl.d != &null {
            b.note(pl.d->range.start, "declared const here")->child_first(
                pl.d->range,
            )
        }

        b.emit()
        e->poison()
        self.n_errored += 1
    }

    /// The copy-out build of a vector, set or map literal: SC182E when
    /// `elem` cannot be copied (true), else the deprecated-copy warning.
    priv fn _literal_elems(self, e: *Expr, elem: *Type?, const what: string) -> bool {
        if elem == &null || e->is_poisoned() {
            return false
        }

        var tf             = LifecycleFacts()
        var rd:     *Decl? = null
        var *facts?        = self._uncopyable_facts(elem, &tf, &rd)
        if facts == &null {
            self._deprecated_copy(
                e->range,
                elem,
                f"the {what} copies each element out of the literal",
                &null,
            )

            return false
        }

        var ts = self._tu.str(self._tu.as_value(elem))
        var b = self.sc->diag->report(
            DiagID::SC182E,
            e->range.start,
            f"a {what} literal of '{ts}' elements cannot be built yet: the {what} copies each element out of the literal, and '{ts}' cannot be copied ({facts->why_not_copyable})",
        )

        b.first(e->range)
        b.note(
            e->range.start,
            f"build the {what} empty and add each element instead",
        )

        if rd != &null {
            b.note(rd->range.start, type_declared_here())->child_first(
                unwrap!(rd)->range,
            )
        }

        b.emit()
        e->poison()
        self.n_errored += 1
        return true
    }
}
