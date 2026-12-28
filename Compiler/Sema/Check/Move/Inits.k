/// --- The Kairo Project ---------------------- Sema/Check/Move/Inits.k --- ///
///
///   MoveCheck, part: initializers. A variable's initializer and a field's
///   default are a transfer into it (Transfers.k), and a local initialised from
///   a call holds the call's outcome (Conds.k). An initializer's fields and a
///   `@create` construction's operands are transfers into the field or the
///   created object, walked as one operand list (_open_list).
///
///   \par Boundary
///     Called by the class's hooks. Writes `_init_owner`, `_init_var`,
///     `_link_call` / `_link_got`, `_list_mark`.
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
import AST::ExprFacts::construction_of
import AST::Node::Base::{
    Expr,
    Type,
}
import AST::Node::Casting::dyn_cast_if_present
import AST::Node::Declarations::{
    FieldDecl,
    VariableDecl,
}
import AST::Node::Expressions
import Sema::Check::Move::Calls
import Sema::Check::Move::Closures
import Sema::Check::Move::Conds
import Sema::Check::Move::Lifecycle
import Sema::Check::Move::MoveCheck::MoveCheck
import Sema::Check::Move::State::{
    MoveKind,
    MoveState,
    MovedPart,
    move_join,
}
import Sema::Check::Move::Transfers
import Sema::Lower::LowerSynth::LowerSynth
import Support::NullAddr::is_null_addr

/// The declared type of the field an initializer field fills, the `dest`
/// a transfer into it is judged against; null before ControlTyping bound
/// it, which keeps the transfer not real (the safe direction).
priv fn _init_field_type(fl: *Expressions::InitField) -> *Type? {
    var *fd? = dyn_cast_if_present<FieldDecl>(fl->field_decl)
    if fd == &null {
        return &null
    }

    return unwrap!(fd)->type_
}

extend MoveCheck {
    /// `var b = a` moves a MOVE `a` into `b`. The declaration also makes `b`
    /// a new, live binding: in a loop body, last iteration's move of it
    /// says nothing about this one.
    prot fn _walk_variable(self, n: *VariableDecl) -> *VariableDecl {
        if is_null_addr(n) {
            return n
        }

        var *saved_lc? = self._link_call
        var *saved_io? = self._init_owner
        var *target?   = self._link_target(n)
        self._link_call  = target
        self._init_owner = n
        // before the initializer is walked: the braces it leaves fields
        // unset in are this local's to follow, not a use at once
        var unset = self._local_unset_parts(n)
        var *out? = self._base_traverse_variable_decl(n)

        self._link_call  = saved_lc
        self._init_owner = saved_io
        if n->init != &null {
            self._init_var = n
            var into = f"into '{self.sc->ctx->get_spelling(n->name)}'"
            // A compiler-made local is no name of the source.
            if n->is_implicit {
                into = "into the assigned places"
            }

            self._transfer(n->init, into, n->type_)

            self._init_var = &null
        }

        self._st.forget(n)
        self._declared.push(n)
        if !self._st.dead && self.sc->dead_defaults.count(n as usize as u64) != 0 {
            self._st.dead_defaults.push(n)
        }

        // Declared with no object in it (_delays_init): unbuilt on every
        // path from here, until a whole assignment builds it (_remake).
        if n->starts_empty && self._ends.has(n) {
            var mp = MovedPart()
            mp.d     = n
            mp.path  = ""
            mp.shown = self.sc->ctx->get_spelling(n->name)
            mp.at    = n->name.range
            mp.how   = "declared without an initializer"
            mp.kind  = MoveKind::Unbuilt
            self._st.moved.push(mp)
            self._st.ended.push(n)
        }

        var *iv? = n->init
        self._mark_unset(
            n,
            unset,
            if (iv != &null) => (iv->range) else => n->name.range,
        )

        self._hold_move_fn(n, n->init)
        if target != &null && self._link_got == target {
            self._link_got = &null
            if !self._st.dead && self._link.parts.size() > 0 {
                self._link.d = n
                self._st.links.push(self._link.copy())
            }
        }

        return out
    }

    /// `var k: M = m` in a record moves a MOVE `m`, an earlier field, into
    /// `k`. The defaults run one after the other in declaration order, the
    /// order a record's fields are walked in, so a later default that reads
    /// `m` reads it moved-from. A field is walked once: a second walk would
    /// meet its own move.
    prot fn _walk_field(self, n: *FieldDecl) -> *FieldDecl {
        if is_null_addr(n) || self._walked.count(n as usize as u64) != 0 {
            return n
        }

        self._walked.insert(n as usize as u64)
        var *out = self._base_traverse_field_decl(n)
        self._transfer(
            n->init,
            f"into '{self.sc->ctx->get_spelling(n->name)}'",
            n->type_,
        )

        return out
    }

    /// A field of a struct literal or a variant's payload is initialized
    /// from its value, as a variable is: a whole local moved into a field
    /// of its own type is a real transfer (the field is move-constructed
    /// from it in place).
    prot fn _walk_named_init(self,
                             n: *Expressions::NamedInitializerExpr) -> *Expressions::NamedInitializerExpr {
        if is_null_addr(n) {
            return n
        }

        if n->type_expr != &null {
            self.dispatch_expr(n->type_expr)
        }

        self._unset_whole_use(n)
        self._init_fields(n, n->fields, true)
        return n
    }

    prot fn _walk_anon_init(self,
                            n: *Expressions::AnonInitializerExpr) -> *Expressions::AnonInitializerExpr {
        if is_null_addr(n) {
            return n
        }

        self._unset_whole_use(n)
        self._init_fields(n, n->fields, false)
        return n
    }

    /// The fields of the initializer `n`, in the order written: each value
    /// is read, then transferred into its field, so a field written later
    /// meets the binding moved-from (a read of it is SC052E, a second
    /// move of it too). `named` puts the field's name in the note.
    ///
    /// The fields do not always run as the walk does. C++ runs them in
    /// declaration order; SequenceLowering binds the ones with an effect
    /// ahead of the rest, in the order written, and PanicLowering a
    /// variant's. So a field that can leave may run before a moved local
    /// written ahead of it, and once one can leave no move among the
    /// fields is placed (LocalEnds::unplaced_since). Where the fields are
    /// not known to run in the order written (LowerSynth::runs_as_written:
    /// no lowering orders them, or the order they are declared in cannot
    /// be told), a move may also run before a field written ahead of it,
    /// whether one leaves or not.
    priv fn _init_fields(self, n: *Expr, fields: FrozenList<Expressions::InitField>, named: bool) {
        var mark    = self._ends.clock
        var leaves0 = self._leaves
        var outer   = self._open_list()
        for var i: usize = 0; i < fields.size(); ++i {
            if self.stop {
                break
            }

            var *fl = fields.get(i)
            if fl->value == &null {
                continue
            }

            var how: string = "into a field"
            if named {
                how = f"into the field '{self.sc->ctx->get_spelling(fl->name)}'"
            }

            var ahead = if fl->forms.is_empty() => MoveState() else => self._st.copy()
            self.dispatch_expr(fl->value)
            self._transfer(fl->value, how, _init_field_type(fl))
            self._walk_forms(fl, ahead)
        }

        self._list_mark = outer
        var written = self._synth.runs_as_written(n, fields)
        if self._leaves != leaves0 || !written {
            self._ends.unplaced_since(
                mark,
                written && LowerSynth::orders_fields(n, fields),
            )
        }
    }

    /// The values of `fl` in its other number types, one of which an instance
    /// runs in the place of the value in the tree: arms of one choice, as
    /// _if_expr has them, `ahead` the state in front of it. A move in one is
    /// recorded as any other; what is wrong with one is said of the value.
    priv fn _walk_forms(self, fl: *Expressions::InitField, const ahead: MoveState) {
        self.sc->diag->push_suppress()
        for var i: usize = 0; i < fl->forms.size(); ++i {
            var *v = fl->forms.get(i)
            if !v->dropped {
                var done = self._st.copy()
                self._st = ahead.copy()
                self.dispatch_expr(v->value)
                self._st = move_join(done, self._st)
            }
        }

        self.sc->diag->pop_suppress()
    }

    /// `@create T(v)` with `v` already a T builds `v` in the block
    /// (ControlTyping::_lone_created_value): the object is initialized from
    /// `v` as a `var` is, so a MOVE local or param is moved in and a const
    /// or pointer-reached MOVE place is refused. A construction (`T(args)`,
    /// an initializer) is never a place and is checked as itself.
    ///
    /// PanicLowering computes an operand of the construction that can
    /// leave ahead of the block, and so ahead of every pure operand written
    /// before it (a moved local among them): once one can leave, no move
    /// among the operands is placed (LocalEnds::unplaced_since).
    prot fn _walk_cxx_new(self, n: *Expressions::CxxNewExpr) -> *Expressions::CxxNewExpr {
        if is_null_addr(n) {
            return n
        }

        // The storage call first, as C++ evaluates it.
        if n->storage != &null {
            self.dispatch_expr(n->storage)
        }

        var mark    = self._ends.clock
        var leaves0 = self._leaves
        var outer   = self._open_list()
        if !self.stop && n->init != &null {
            self.dispatch_expr(n->init)
        }

        self._list_mark = outer
        if self._leaves != leaves0 {
            self._ends.unplaced_since(mark, true)
        }

        if !self.stop && n->elem_size != &null {
            self.dispatch_expr(n->elem_size)
        }

        if !self.stop && n->count != &null {
            self.dispatch_expr(n->count)
        }

        if n->is_array() || n->init == &null || n->type_ == &null {
            return n
        }

        // `@create unsafe T(v)` with v a T builds v itself, under the prefix
        var *built? = construction_of(n->init)
        var *x?     = self._tu.strip_parens(built)
        if x != &null && x->value_category == Expr::ValueCategory::LValue {
            self._transfer(
                built,
                "into the created object",
                self._tu.pointee(n->type_),
            )
        }

        return n
    }
}
