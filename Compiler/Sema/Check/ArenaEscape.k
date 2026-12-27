/// --- The Kairo Project --------------------- Sema/Check/ArenaEscape.k --- ///
///
/// A value that owns memory from an allocator scope or from an object's
/// arena, leaving it by value: SC368E.
///
///   \detail
///     A scope (`@allocator(A)` on a function or block, or a
///     hand-written `__builtin_set_scoped_allocator<A>`) serves every allocation made while
///     it is open. A block still out when it closes goes on being grown and
///     freed by the scope's allocator, but closing lets that allocator use
///     the memory again (`A::leave`). A method of a
///     `@allocator(A)` class or struct allocates from the
///     object's arena, which is freed with the object (Lib/builtin/base/
///     alloc.k). A string, a container, or any value whose destructor frees
///     memory, built in either and kept past it, holds blocks that another
///     allocation may overwrite, or frees and grows an arena's with the arena
///     closed, where the global allocator gets a block it never served. Each
///     of these is an error:
///
///       an owning value returned, or raised with `panic`, while a scope or
///         an arena is open: the value is built (copied or moved) before the
///         scope closes;
///       an owning value stored with `=` to a place that outlives the
///         innermost open scope: a static or `thread` variable, a local
///         declared before the scope opened, or a place reached through a
///         parameter or one of those locals. In a method with the object's
///         arena open, a place under `self` belongs to the object and is
///         not reported;
///       a field of an arena record whose type owns memory, reached other
///         than through `self` of the record's own method (or the source of
///         its `@move` constructor, whose arena that constructor took): a
///         call of a method that is not `const` on it, an assignment to it
///         (or to an owning part of it, or to an element through an
///         operator that is not `const`, such as a map's `op []=`, which
///         inserts), or a move out of it or of a part of it. A const use,
///         and a copy, which allocates where it is made, are fine. All but
///         the move are fine too when the innermost scope serves the
///         allocator the record declares and the object dies inside it (a
///         local declared after the guard, or `self` of a method whose
///         arena is that scope): the block comes from the scope and goes
///         back before it closes;
///       inside an allocator scope (not an object's arena), a change to an
///         owning value that outlives the innermost one: a local declared
///         before its guard, a parameter or `self` of the function, what a
///         pointer parameter points at (made before the call), or a
///         static, reached whole or through `.` steps, indexing, or a
///         pointer local's initializer. A change is a call of a method
///         that is not `const`, an element store or compound assignment
///         through an operator that is not `const`, or the value given to
///         an `@inout` parameter or, by pointer, to a parameter that
///         points at a value that is not `const`. In a method of an arena
///         record, a field of `self` changed inside a scope opened in the
///         method is one of these: the scope, not the object's arena,
///         serves the growth, whatever allocator it names. An empty
///         container takes its first block from the scope in effect, and
///         would point into memory the allocator may reuse after the scope.
///         `v = w` needs no rule of its own: the store rule above reports an
///         owning value stored to an outer local.
///
///     A by-value parameter, or a part that lives in it, may be changed and
///     stored to in a scope that closes with the function's body: the
///     parameter is destroyed as soon as the body ends, before anything else
///     allocates, and its blocks go back to the scope's allocator. In a
///     scope that closes earlier the body can still read it.
///
///     A pointer local stands for what its initializer points at
///     (`var p = &l.items`, `var p = out`); one assigned after it is
///     declared is not followed. Where a place's root lives against a
///     scope is ScopePlace's, the same question ScopeEscapeCheck asks.
///
///     A move out of a field whose type has `copy(const self)` is offered
///     `.copy()`, a copy made with the allocator in effect there.
///
///     "Owns memory" is the lifecycle fact: a destructor that is not trivial.
///     A string literal owns none: its bytes are read-only data.
///     An arena record itself does not count: its blocks live in its own
///     arena, which moves with it. A type that depends on a generic
///     parameter is not judged. Intraprocedural, by the shapes above only:
///     a value carried out by a panic raised in a callee is not followed,
///     nor a container reached through a pointer local declared before the
///     scope. A closure's body is walked only while an allocator scope is
///     open, and only for changes to outer values. Pointers from a scope
///     are ScopeEscapeCheck's (SC225W).
///
///   Phase: CHECK (after MoveCheck: reads SemaContext::move_sites and the
///          lifecycle facts; before every lowering, so it sees only what the
///          user wrote and the guards the attribute minted)
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import AST::DeclFacts::decl_is_instance
import AST::ExprFacts::callee_decl
import AST::LangItems::WellKnownType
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
    ExtensionDecl,
    FieldDecl,
    FunctionDecl,
    ParamDecl,
    StorageClass,
    TransferKind,
    VariableDecl,
}
import AST::Node::Expressions::{
    AssignOperatorExpr,
    CallExpr,
    CaptureMode,
    ClosureExpr,
    SubscriptExpr,
    UnaryOperatorExpr,
}
import AST::Node::PrimaryExpressions::{
    ChainExpr,
    NamedIdentExpr,
    StringLiteralExpr,
}
import AST::Node::Statements::{
    CompoundStmt,
    PanicStmt,
    ReturnStmt,
}
import AST::Visitor::RecursiveASTVisitor::RecursiveASTVisitor
import Diagnostic::Code::DiagCode
import Diagnostic::DiagBuilder::DiagBuilder
import Diagnostic::Registry::DiagID
import Location::SourceRange::SourceRange
import Sema::Check::ClassLifecycle::{
    LifecycleTri,
    lifecycle_of,
}
import Sema::Check::Conformance::ConformanceChecking
import Sema::Check::ParamEscape::call_param_arg
import Sema::Check::ScopeEscape::{
    ScopeGuardKind,
    scope_guard_kind,
}
import Sema::Check::ScopePlace::{
    BlockLocal,
    PlaceHome,
    PlaceRoot,
    PlaceRules,
    address_operand,
    end_block_locals,
    holds_pointer,
    own_copy,
    place_home,
    pointee_home,
    pointer_target,
    store_phrase,
}
import Sema::Expand::ScopedAllocator::ScopedAllocatorExpand
import Sema::SemaContext::{
    SemaContext,
    SemaPhase,
}
import Sema::Type::TypeUtil::TypeUtil
import Support::NullAddr::is_null_addr
import Token::TokenKind::TokenKind

/// A value of `t` owns memory: its destructor is not trivial (the
/// lifecycle fact), and it is not an arena record, whose blocks stay in its
/// own arena.
pub fn owns_memory(sc: *SemaContext, tu: *TypeUtil, t: *Type?) -> bool {
    if t == &null || t->canonical == &null || unwrap!(t->canonical)->is_dependent() {
        return false
    }

    if lifecycle_of(sc)->facts_of_type(t->canonical).trivial_dtor != LifecycleTri::No {
        return false
    }

    return !is_arena_record(sc, tu, tu->record_decl(t->canonical))
}

/// `d` (or its pattern) carries `@allocator`: it has the arena
/// field the attribute adds.
pub fn is_arena_record(sc: *SemaContext, tu: *TypeUtil, d: *Decl?) -> bool {
    if d == &null {
        return false
    }

    return ScopedAllocatorExpand::arena_field(
        sc->well_known,
        tu->pattern_of(d),
        false,
    ) != &null
}

/// An open scope or arena: its guard, the index of the guard in the
/// function's locals (every local before it outlives it), the depth of the
/// block that closes it, its kind, and for an object's arena the record
/// (pattern) that owns it.
struct ArenaScopeOpen {
    pub var guard:  *VariableDecl? = null
    pub var at:     usize          = 0
    pub var depth:  u32            = 0
    pub var record: *Decl?         = null
    pub var kind:   ScopeGuardKind = ScopeGuardKind::None
}

/// A field of an arena record, reached where the record's arena is not
/// open. `whole`: the place is the field itself, not a part of it.
struct ArenaFieldUse {
    pub var field:  *FieldDecl? = null
    pub var record: *Decl?      = null
    pub var at:     SourceRange = SourceRange::invalid()
    pub var whole:  bool        = false
}

pub class ArenaEscapeCheck derives RecursiveASTVisitor<ArenaEscapeCheck> {
    pub var  sc:  *SemaContext
    priv var _tu: TypeUtil

    /// Block nesting inside the current function body (the body is 1).
    priv var _depth: u32 = 0
    /// The open scopes and arenas, outermost first.
    priv var _scopes: [ArenaScopeOpen]
    /// The current function's live locals, in declaration order.
    priv var _locals: [BlockLocal]
    /// The function whose body is walked; null outside every body.
    priv var _fn: *FunctionDecl? = null
    /// The closures being walked, innermost last. Inside one only the
    /// outer-value rule runs (a closure made in a scope can grow an outer
    /// value while the scope is open); what each holds tells a by-pointer
    /// capture (the outer value) from a copy (the closure's own).
    priv var _closures: [*ClosureExpr]

    fn ArenaEscapeCheck(self, sc: *SemaContext) {
        self.sc  = sc
        self._tu = TypeUtil(sc)
    }

    fn run(self) {
        self.sc->require_phase(SemaPhase::TypesResolved)
        var *tu? = self.sc->tu
        if tu == &null {
            return
        }

        if tu->program == &null {
            return
        }

        // Nothing opens a scope or an arena where alloc.k was never loaded.
        if is_null_addr(self.sc->g) || is_null_addr(self.sc->well_known) {
            return
        }

        self.run(tu)
    }

    /// # structure

    /// Each function starts clean, and the enclosing one's state comes
    /// back after it. An instance repeats its pattern's body: the pattern
    /// is walked once, and a dependent type is not judged.
    fn visit_function_decl(self, n: *FunctionDecl) -> bool {
        if is_null_addr(n) || n->is_poisoned() || decl_is_instance(n) {
            return false
        }

        var s_depth  = self._depth
        var s_scopes = move(self._scopes)
        var s_locals = move(self._locals)
        var *s_fn?   = self._fn
        self._depth  = 0
        self._scopes = []
        self._locals = []
        self._fn     = n

        if n->body_block != &null {
            self.dyn()->traverse_block(unwrap!(n->body_block))
        }

        self._depth  = s_depth
        self._scopes = s_scopes
        self._locals = s_locals
        self._fn     = s_fn
        return false
    }

    /// A closure's body is walked only while an allocator scope is open,
    /// and only for the outer-value rule.
    fn traverse_closure_expr(self, n: *ClosureExpr) -> *ClosureExpr {
        if is_null_addr(n) || self._alloc_scope_at() == self._scopes.size() {
            return n
        }

        self._closures.push(n)
        var *out = RecursiveASTVisitor<ArenaEscapeCheck>::traverse_closure_expr(
            self,
            n,
        )

        self._closures.pop()
        return out
    }

    fn traverse_compound_stmt(self, n: *CompoundStmt) -> *CompoundStmt {
        if is_null_addr(n) {
            return n
        }

        self._depth += 1
        var *out = RecursiveASTVisitor<ArenaEscapeCheck>::traverse_compound_stmt(
            self,
            n,
        )

        end_block_locals(&self._locals, self._depth)

        while self._scopes.size() > 0
            && self._scopes[self._scopes.size() - 1].depth >= self._depth {
            self._scopes.pop()
        }

        self._depth -= 1
        return out
    }

    /// The initializer is walked first: it runs before the local exists.
    fn traverse_variable_decl(self, n: *VariableDecl) -> *VariableDecl {
        if is_null_addr(n) {
            return n
        }

        var *out? = RecursiveASTVisitor<ArenaEscapeCheck>::traverse_variable_decl(
            self,
            n,
        )

        if self._depth == 0 {
            return out
        }

        if n->storage == StorageClass::Static || n->is_thread {
            if self._closures.size() == 0 && self._scopes.size() > 0 && self._owned_value(n->init) {
                self._report_scope(
                    n->init,
                    "initializes the static variable '" + self._tu.decl_name(n) + "'",
                )
            }

            return out
        }

        var k = scope_guard_kind(self.sc, &self._tu, n)
        if k != ScopeGuardKind::None {
            var rec: *Decl? = null
            if k == ScopeGuardKind::Arena {
                rec = self._record_of(self._fn)
            }

            self._scopes.push(
                ArenaScopeOpen {
                    guard:  n,
                    at:     self._locals.size(),
                    depth:  self._depth,
                    record: rec,
                    kind:   k,
                },
            )
        }

        self._locals.push(BlockLocal { decl: n, depth: self._depth })
        return out
    }

    /// # values leaving a scope

    fn visit_return_stmt(self, n: *ReturnStmt) -> bool {
        if !is_null_addr(n)
            && self._closures.size() == 0
            && self._scopes.size() > 0
            && self._owned_value(n->value) {
            self._report_scope(n->value, "is returned from " + self._where())
        }

        return true
    }

    fn visit_panic_stmt(self, n: *PanicStmt) -> bool {
        if !is_null_addr(n)
            && self._closures.size() == 0
            && self._scopes.size() > 0
            && self._owned_value(n->payload) {
            self._report_scope(n->payload, "is raised out of " + self._where())
        }

        return true
    }

    fn visit_assign_operator_expr(self, n: *AssignOperatorExpr) -> bool {
        if is_null_addr(n) {
            return true
        }

        var *sop? = self._mutating_subscript(n->lhs)

        // A field of an arena record assigned to from outside its arena,
        // unless the scope in effect serves the record's allocator and the
        // object dies inside it.
        var hit = self._outside_field(n->lhs)
        if self._closures.size() == 0 && hit.field != &null && !self._folds(hit, n->lhs) {
            if hit.whole || self._owns(n->lhs->type_) {
                var how = "it is assigned to"
                if !hit.whole {
                    how = "a part of it that owns memory is assigned to"
                }

                self._report_field(hit, how)
                return true
            }

            // An element written through an operator that is not const: a
            // map inserts the key, which may grow the field.
            if sop != &null {
                self._report_field(
                    hit,
                    "it is changed by " + self._not_const(sop),
                )

                return true
            }
        }

        // An outer value changed in an allocator scope by an operator that
        // is not const: an element store, or a compound assignment.
        if sop != &null {
            var *sb = cast<SubscriptExpr>(unwrap!(self._tu.strip_parens(n->lhs)))->base
            if self._check_outer(
                sb->type_,
                sb,
                sb->range | n->range,
                self._not_const(sop) + ", writes an element of",
            ) {
                return true
            }
        } else if n->op_token.kind != TokenKind::OpEqual {
            var *cop? = dyn_cast_if_present<FunctionDecl>(n->resolved_op)
            if cop != &null
                && cop->mutates_receiver()
                && self._check_outer(
                    n->lhs->type_,
                    n->lhs,
                    n->range,
                    self._not_const(cop) + ", is applied to",
                ) {
                return true
            }
        }

        if self._closures.size() > 0
            || n->op_token.kind != TokenKind::OpEqual
            || self._scopes.size() == 0
            || !self._owned_value(n->rhs) {
            return true
        }

        var si = self._scopes.size() - 1
        var r  = self._home(n->lhs, si, self._top().record != &null)
        if self._dies_at_close(r, si) {
            return true
        }

        var why = store_phrase(&self._tu, r, self._where(), self._where())

        if why != "" {
            self._report_scope(n->rhs, why)
        }

        return true
    }

    /// # fields of an arena record used from outside it

    /// A method that is not `const`, called on such a field (or a part of
    /// it): it may grow, replace or free the field's blocks.
    fn visit_call_expr(self, n: *CallExpr) -> bool {
        if is_null_addr(n) {
            return true
        }

        var *f? = dyn_cast_if_present<FunctionDecl>(callee_decl(n))
        if f == &null {
            return true
        }

        self._inout_args(n, f)
        if !f->mutates_receiver() {
            return true
        }

        var *callee? = self._tu.strip_parens(n->callee)
        if callee == &null || !isa<ChainExpr>(callee) {
            return true
        }

        var *ch = cast<ChainExpr>(callee)
        if ch->steps.size() == 0 {
            return true
        }

        var hit = self._field_in_chain(ch, ch->steps.size() - 1)
        if hit.field == &null {
            hit = self._outside_field(ch->base)
        }

        if hit.field != &null {
            if self._closures.size() == 0 && !self._folds(hit, callee) {
                self._report_field(
                    hit,
                    "it is changed by " + self._not_const(f),
                )
            }

            return true
        }

        self._check_outer(
            self._tu.receiver_type(ch),
            callee,
            n->range,
            self._not_const(f) + ", is called on",
        )

        return true
    }

    /// An outer value handed in a scope to a parameter the callee may grow
    /// it through: an `@inout` parameter, or a pointer to a value that is
    /// not `const`. The argument is the value (`v`, `&v`) or a pointer to it
    /// (a pointer parameter, or a pointer local of the scope, which stands
    /// for what its initializer points at).
    priv fn _inout_args(self, n: *CallExpr, f: *FunctionDecl) {
        var si = self._alloc_scope_at()
        if si == self._scopes.size() {
            return
        }

        for var i: usize = 0; i < f->params.size(); ++i {
            var *p = f->params[i]
            if p->is_pack {
                // the arguments a pack takes; none are known beside an expansion
                var first = if (i < n->arg_map.size()) => (n->arg_map[i]) else => -1
                for var k: usize = 0; first >= 0 && k < (n->pack_len as usize); ++k {
                    self._handed_to(si, f, p, n->args[(first as usize) + k])
                }

                continue
            }

            var by_recv = false
            var *given? = call_param_arg(n, f, i, &by_recv)
            if !by_recv {
                self._handed_to(si, f, p, given)
            }
        }
    }

    /// _inout_args for the argument `given` of parameter `p` of `f`, in the
    /// scope `si`
    priv fn _handed_to(self, si: usize, f: *FunctionDecl, p: *ParamDecl, given: *Expr?) {
        var *pointee? = self._grown_through(p)
        var *arg?     = self._tu.strip_parens(given)
        if arg == &null || !p->is_inout() && pointee == &null {
            return
        }

        var fname = self._tu.decl_name(f)
        var pname = self._tu.decl_name(p)
        var how   = f"the '@inout' parameter '{pname}' of '{fname}' is given"
        if !p->is_inout() {
            how = f"the parameter '{pname}' of '{fname}', a pointer to a value that is not 'const', is given a pointer to"
        }

        var *place? = address_operand(arg)
        if place == &null && !p->is_inout() {
            self._outer_changed(
                si,
                pointee,
                pointee_home(
                    &self._tu,
                    arg,
                    self._outer_decls(si),
                    PlaceRules { pointer_locals: true },
                ),
                isa<NamedIdentExpr>(arg),
                arg->range,
                how,
            )

            return
        }

        var *on = if (place != &null) => (unwrap!(place)) else => unwrap!(arg)
        self._check_outer(on->type_, on, arg->range, how)
    }

    /// The type a call may grow through parameter `p` when `p` is a pointer
    /// to a value that is not `const`; null otherwise.
    priv fn _grown_through(self, p: *ParamDecl) -> *Type? {
        var *t? = p->type_
        if t == &null || unwrap!(t)->canonical == &null {
            return &null
        }

        var *pt? = self._tu.pointee(unwrap!(t)->canonical)
        if pt == &null || canon_has_const(pt) {
            return &null
        }

        return pt
    }

    /// A move out of such a field, or of a part of it, takes its blocks out
    /// of the object.
    fn visit_chain_expr(self, n: *ChainExpr) -> bool {
        if is_null_addr(n) || n->steps.size() == 0 || self._closures.size() > 0 {
            return true
        }

        var key = unsafe (n as unsafe *Expr) as usize as u64
        if self.sc->move_sites.count(key) == 0 && self.sc->instance_move_sites.count(key) == 0 {
            return true
        }

        var hit = self._field_in_chain(n, n->steps.size())
        if hit.field != &null {
            var how = "it is moved out"
            if !hit.whole {
                how = "a part of it is moved out"
            }

            self._report_field(hit, how, n)
        }

        return true
    }

    /// # outer values changed inside an allocator scope

    /// The index of the innermost open allocator scope (hand-written or
    /// from the attribute; an object's arena is not one), or the size of
    /// `_scopes` when none is open.
    priv fn _alloc_scope_at(self) -> usize {
        var i = self._scopes.size()
        while i > 0 {
            i -= 1
            if self._scopes[i].kind == ScopeGuardKind::Scope {
                return i
            }
        }

        return self._scopes.size()
    }

    /// Where place `e` is rooted against open scope `si`: the locals
    /// declared before its guard are outer, a pointer local of the scope
    /// stands for its initializer's place, and `self_inside` makes `self`
    /// the object whose arena is open.
    priv fn _home(self, e: *Expr?, si: usize, self_inside: bool) -> PlaceRoot {
        return place_home(
            &self._tu,
            e,
            self._outer_decls(si),
            PlaceRules { self_inside: self_inside, pointer_locals: true },
        )
    }

    /// A place rooted at `r` goes away as scope `si` closes: it is the
    /// function's own copy of a by-value parameter, and the scope closes with
    /// the body. Only other guards may come before the scope's, as a local
    /// declared there outlives it and may read the parameter when it dies.
    /// An `async` function's parameters live in its frame, which is freed
    /// later and maybe on another thread. An object's arena is not such a
    /// scope: once it closes its blocks are no longer routed to it.
    priv fn _dies_at_close(self, const r: PlaceRoot, si: usize) -> bool {
        var *f? = self._fn
        return self._scopes[si].kind == ScopeGuardKind::Scope
            && self._scopes[si].depth == 1
            && self._scopes[si].at == si
            && f != &null
            && !f->is_async()
            && own_copy(&self._tu, r)
    }

    /// The locals declared before open scope `si`'s guard.
    priv fn _outer_decls(self, si: usize) -> [*Decl?] {
        var outer: [*Decl?] = []
        for var i: usize = 0; i < self._scopes[si].at && i < self._locals.size(); ++i {
            outer.push(self._locals[i].decl)
        }

        return outer
    }

    /// A value whose blocks `how` may grow, reached through `place`,
    /// inside an allocator scope: SC368E when the value owns memory and its
    /// root outlives the innermost scope (_outer_changed). True when
    /// reported.
    priv fn _check_outer(self,
                         recv_t:    *Type?,
                         place:     *Expr?,
                         at:        SourceRange,
                         const how: string) -> bool {
        var si = self._alloc_scope_at()
        if si == self._scopes.size() {
            return false
        }

        return self._outer_changed(
            si,
            recv_t,
            self._home(place, si, false),
            self._is_whole(place),
            at,
            how,
        )
    }

    /// A value of type `recv_t` rooted at `r`, which `how` may grow inside
    /// open allocator scope `si`: SC368E when the value owns memory and
    /// outlives the scope: a local declared before the scope opened, a
    /// parameter or `self` of the function, a static, or what a pointer
    /// parameter points at, which was made before the call. A block
    /// allocated there comes from the scope, so an empty container would
    /// hold the scope's memory past its end; a by-value parameter that goes
    /// away as the scope closes may. Any other root reached through
    /// a pointer it holds (a pointer local) is not followed. `whole`: the
    /// value is the root, or the pointer parameter's pointee, itself. True
    /// when reported.
    priv fn _outer_changed(self,
                           si:        usize,
                           recv_t:    *Type?,
                           const r:   PlaceRoot,
                           whole:     bool,
                           at:        SourceRange,
                           const how: string) -> bool {
        if !self._owns(recv_t) {
            return false
        }

        // A generator or a future holds a coroutine frame, which no scope
        // serves; what a resumed body allocates is the body's own.
        if self._tu.is_generator_handle(recv_t) || self._tu.is_lang(recv_t, WellKnownType::Future) {
            return false
        }

        if r.home == PlaceHome::Unknown || r.home == PlaceHome::Inner || r.decl == &null {
            return false
        }

        if self._dies_at_close(r, si) {
            return false
        }

        var *root    = unwrap!(r.decl)
        var *p?      = dyn_cast_if_present<ParamDecl>(root)
        var through  = r.via_pointer && holds_pointer(&self._tu, root)
        var by_param = through && p != &null && !p->is_self
        if (through && !by_param) || self._copied_in_closure(root) {
            return false
        }

        if p != &null && !self._own_param(p) {
            return false
        }

        // an arena record's fields are the field rule's, except under `self`
        // of its own method: the field rule sees the arena open there, but a
        // scope opened inside the method serves the growth, not the arena.
        // only while no arena opened after that scope, the innermost serves it
        var own_self = p != &null && p->is_self
        for var i = si + 1; own_self && i < self._scopes.size(); ++i {
            if self._scopes[i].record != &null {
                own_self = false
            }
        }

        if !own_self && self._is_arena_record(self._tu.record_decl(self._value_type(root))) {
            return false
        }

        var noun = "'" + self._tu.decl_name(root) + "'"
        if r.home == PlaceHome::Static {
            noun = "the static variable " + noun
        } else if r.home == PlaceHome::Param && (p == &null || !p->is_self) {
            noun = "the parameter " + noun
        }

        var declared = f"{noun} is declared here, outside the allocator scope"
        if by_param {
            declared = f"{noun} is declared here; the value it points at was made before the allocator scope opened"
            noun = "the value " + noun + " points at"
        }

        var on = noun.copy()
        if !whole {
            on = "a part of " + noun
        }

        var tn = self._tu.str(canon_unqual(unwrap!(recv_t)->canonical))
        var b = self.sc->diag->report(
            DiagID::SC368E,
            at.start,
            f"'{tn}' owns memory, and {how} {on} inside an allocator scope that {noun} outlives; a block allocated there comes from the scope's allocator, which may reuse its memory once the scope closes",
        )

        b.first(at)
        if root->range.is_valid() {
            b.note(DiagCode(DiagID::SC368N), root->range.start, declared.copy())->child_first(
                root->range,
            )
        }

        self._note_guard(&b, self._scopes[si].guard)
        b.emit()
        return true
    }

    /// The innermost closure being walked that holds `d` holds a copy of
    /// it (or took it by move): a change in the body changes the closure's
    /// own value, which dies with the closure.
    priv fn _copied_in_closure(self, d: *Decl) -> bool {
        var i = self._closures.size()
        while i > 0 {
            i -= 1
            var *c = self._closures[i]
            for var k: usize = 0; k < c->held.size(); ++k {
                var h = c->held[k]
                if h.decl == d {
                    return h.mode == CaptureMode::Copy || h.mode == CaptureMode::Move
                }
            }
        }

        return false
    }

    /// `p` is a parameter of the function being walked (not of a closure
    /// inside it).
    priv fn _own_param(self, p: *ParamDecl) -> bool {
        var *f? = self._fn
        if f == &null {
            return false
        }

        for var i: usize = 0; i < f->params.size(); ++i {
            if f->params[i] == p {
                return true
            }
        }

        return false
    }

    /// The type of the value `d` names, through the pointer `self` is.
    priv fn _value_type(self, d: *Decl) -> *Type? {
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
            return &null
        }

        var *pt? = self._tu.pointee(t->canonical)
        if pt != &null {
            return pt
        }

        return t->canonical
    }

    /// `place` names its root whole: `v`, `*v` (the whole pointee of a
    /// pointer parameter), or `v.m` where `m` is the method called.
    priv fn _is_whole(self, place: *Expr?) -> bool {
        var *e? = self._tu.strip_parens(place)
        if e == &null {
            return false
        }

        if isa<UnaryOperatorExpr>(e)
            && cast<UnaryOperatorExpr>(e)->op_token.kind == TokenKind::OpStar
            && cast<UnaryOperatorExpr>(e)->fix == UnaryOperatorExpr::Fix::Prefix {
            e = self._tu.strip_parens(cast<UnaryOperatorExpr>(e)->operand)
        }

        if e != &null && isa<NamedIdentExpr>(e) {
            return true
        }

        if e == &null || !isa<ChainExpr>(e) {
            return false
        }

        if !isa<ChainExpr>(e) {
            return false
        }

        var *ch = cast<ChainExpr>(e)
        if ch->steps.size() != 1
            || !isa_and_present<FunctionDecl>(ch->steps.get(0)->resolved_decl) {
            return false
        }

        var *b? = self._tu.strip_parens(ch->base)
        return b != &null && isa<NamedIdentExpr>(b)
    }

    /// # one allocator for a record and a scope

    /// A use of field `hit` from outside its record's methods is the scope's
    /// own business when the innermost open scope serves the allocator the
    /// record declares and the object `place` is rooted at dies inside
    /// that scope: a block the use allocates comes from the scope and goes
    /// back to it before the scope closes.
    priv fn _folds(self, const hit: ArenaFieldUse, place: *Expr?) -> bool {
        if self._scopes.size() == 0 {
            return false
        }

        var top = self._top()
        var *a? = self._scope_allocator(top)
        var *b? = self._record_allocator(hit.record)
        if a == &null || b == &null || a != b {
            return false
        }

        var arena_self = top.kind == ScopeGuardKind::Arena && top.record != &null
        var r          = self._home(place, self._scopes.size() - 1, arena_self)
        if r.home != PlaceHome::Inner || r.decl == &null || r.via_pointer {
            return false
        }

        var *p? = dyn_cast_if_present<ParamDecl>(r.decl)
        return p == &null || (p->is_self && self._own_param(p))
    }

    /// The allocator type scope `o` serves: the argument of its guard's
    /// type (`__builtin_set_scoped_allocator<A>`, `__builtin_set_scoped_allocator_arena_scope<A>`).
    priv fn _scope_allocator(self, const o: ArenaScopeOpen) -> *Type? {
        var *g? = o.guard
        if g == &null {
            return &null
        }

        var t: *Type? = null
        if g->type_ != &null && unwrap!(g->type_)->canonical != &null {
            t = unwrap!(g->type_)->canonical
        } else {
            var *gi? = g->init
            if gi != &null {
                t = gi->type_
            }
        }

        var args = self._tu.record_args(t)
        if args.size() == 0 {
            return &null
        }

        return canon_unqual(args[0])
    }

    /// The allocator type arena record `rec` takes its arenas from: the
    /// argument of the __builtin_set_scoped_allocator_arena<A> field the attribute added.
    priv fn _record_allocator(self, rec: *Decl?) -> *Type? {
        var *f? = ScopedAllocatorExpand::arena_field(
            self.sc->well_known,
            rec,
            false,
        )

        if f == &null || f->type_ == &null {
            return &null
        }

        var args = self._tu.record_args(unwrap!(f->type_)->canonical)
        if args.size() == 0 {
            return &null
        }

        return canon_unqual(args[0])
    }

    /// # queries

    /// `e` is a value that owns memory. A plain string literal does not:
    /// its bytes are read-only data, never allocated or freed. An f-string
    /// builds its text, and a suffixed literal calls its operator, so
    /// either may allocate.
    priv fn _owned_value(self, e: *Expr?) -> bool {
        if e == &null {
            return false
        }

        var *bare? = self._tu.strip_parens(e)
        if bare != &null
            && isa<StringLiteralExpr>(bare)
            && !cast<StringLiteralExpr>(bare)->string_kind.has(
                StringLiteralExpr::StringKind::Format,
            )
            && cast<StringLiteralExpr>(bare)->udl_op == &null {
            return false
        }

        return self._owns(e->type_)
    }

    /// A value of `t` owns memory (owns_memory).
    priv fn _owns(self, t: *Type?) -> bool {
        return owns_memory(self.sc, &self._tu, t)
    }

    /// `d` (or its pattern) is an arena record (is_arena_record).
    priv fn _is_arena_record(self, d: *Decl?) -> bool {
        return is_arena_record(self.sc, &self._tu, d)
    }

    /// The record (pattern) `f` is a member of, through an `extend` too;
    /// null for a free function.
    priv fn _record_of(self, f: *FunctionDecl?) -> *Decl? {
        if f == &null {
            return &null
        }

        var *dc? = f->semantic_dc
        if dc == &null {
            return &null
        }

        var *o?   = dc->owner_decl()
        var *ext? = dyn_cast_if_present<ExtensionDecl>(o)
        if ext != &null {
            if ext->target == &null || unwrap!(ext->target)->canonical == &null {
                return &null
            }

            o = self._tu.record_decl(unwrap!(ext->target)->canonical)
        }

        if o == &null {
            return &null
        }

        return self._tu.pattern_of(o)
    }

    /// The arena record (pattern) that declares field `fd`, or null.
    priv fn _arena_owner(self, fd: *FieldDecl) -> *Decl? {
        var *dc? = fd->semantic_dc
        if dc == &null {
            return &null
        }

        var *o? = dc->owner_decl()
        if !self._is_arena_record(o) {
            return &null
        }

        return self._tu.pattern_of(o)
    }

    /// The arena of record `rec` is open here: the walk is inside one of
    /// its methods.
    priv fn _arena_open(self, rec: *Decl?) -> bool {
        for var i: usize = 0; i < self._scopes.size(); ++i {
            if self._scopes[i].record != &null && self._scopes[i].record == rec {
                return true
            }
        }

        return false
    }

    /// `base` reaches the object whose arena is open: `self` in a method
    /// of `rec` with its arena open, or the source of a `@move`
    /// constructor of `rec`, which took that object's arena first.
    priv fn _inside(self, base_in: *Expr?, rec: *Decl?) -> bool {
        var *b? = self._tu.strip_parens(base_in)
        var *f? = self._fn
        if b == &null || f == &null || !isa<NamedIdentExpr>(b) {
            return false
        }

        var *p? = dyn_cast_if_present<ParamDecl>(
            cast<NamedIdentExpr>(b)->resolved_decl,
        )

        if p == &null || self._record_of(f) != rec {
            return false
        }

        if p->is_self {
            return self._arena_open(rec)
        }

        return f->transfer == TransferKind::Move && f->params.size() > 1 && f->params[1] == p
    }

    /// The first step of `ch` below `upto` that names an owning field of
    /// an arena record from outside that record's arena.
    priv fn _field_in_chain(self, ch: *ChainExpr, upto: usize) -> ArenaFieldUse {
        for var i: usize = 0; i < upto; ++i {
            var *st  = ch->steps.get(i)
            var *fd? = dyn_cast_if_present<FieldDecl>(st->resolved_decl)
            if fd == &null || fd->is_implicit || fd->storage == StorageClass::Static {
                continue
            }

            var *rec? = self._arena_owner(fd)
            if rec == &null {
                continue
            }

            var *ft? = st->resolved_type
            if ft == &null {
                ft = fd->type_
            }

            if !self._owns(ft) || (i == 0 && self._inside(ch->base, rec)) {
                continue
            }

            var at   = st->range
            var *cb? = ch->base
            if cb != &null {
                at = cb->range | st->range
            }

            return ArenaFieldUse {
                field:  fd,
                record: rec,
                at:     at,
                whole:  i + 1 == ch->steps.size(),
            }
        }

        return ArenaFieldUse {}
    }

    /// The operator of subscript place `e` when it is a method that is not
    /// `const` (`op []=`), or null.
    priv fn _mutating_subscript(self, e_in: *Expr?) -> *FunctionDecl? {
        var *bare? = self._tu.strip_parens(e_in)
        if bare == &null || !isa<SubscriptExpr>(bare) {
            return null
        }

        var *f? = dyn_cast_if_present<FunctionDecl>(
            cast<SubscriptExpr>(bare)->resolved_op,
        )

        if f == &null || !f->mutates_receiver() {
            return null
        }

        return f
    }

    /// The first owning field of an arena record from outside its arena on
    /// the way down to place `e`'s root: through member steps, indexing,
    /// parentheses, and a pointer local's initializer.
    priv fn _outside_field(self, e_in: *Expr?) -> ArenaFieldUse {
        var *e? = self._tu.strip_parens(e_in)
        if e == &null {
            return ArenaFieldUse {}
        }

        if isa<ChainExpr>(e) {
            var *ch = cast<ChainExpr>(e)
            var hit = self._field_in_chain(ch, ch->steps.size())
            if hit.field != &null {
                return hit
            }

            hit       = self._outside_field(ch->base)
            hit.whole = false
            return hit
        }

        if isa<SubscriptExpr>(e) {
            var hit = self._outside_field(cast<SubscriptExpr>(e)->base)
            hit.whole = false
            return hit
        }

        if isa<UnaryOperatorExpr>(e) {
            var *u = cast<UnaryOperatorExpr>(e)
            if u->op_token.kind == TokenKind::OpStar && u->fix == UnaryOperatorExpr::Fix::Prefix {
                return self._outside_field(u->operand)
            }

            return ArenaFieldUse {}
        }

        // A pointer local stands for what its initializer points at; the
        // error lands on the use.
        if isa<NamedIdentExpr>(e) {
            var place = false
            var *to? = pointer_target(
                &self._tu,
                cast<NamedIdentExpr>(e)->resolved_decl,
                &place,
            )

            if to == &null {
                return ArenaFieldUse {}
            }

            var hit = self._outside_field(to)
            if !place {
                hit.whole = false
            }

            if hit.field != &null {
                hit.at = e->range
            }

            return hit
        }

        return ArenaFieldUse {}
    }

    priv fn _top(self) -> ArenaScopeOpen {
        return self._scopes[self._scopes.size() - 1]
    }

    /// The innermost scope, as the error names it.
    priv fn _where(self) -> string {
        if self._top().record != &null {
            return "the method"
        }

        return "the allocator scope"
    }

    /// # reporting

    /// "'op', which is not 'const'": the method or operator a change goes
    /// through, as every message here names it.
    priv fn _not_const(self, f: *FunctionDecl) -> string {
        return "'" + self._tu.decl_name(f) + "', which is not 'const'"
    }

    /// `what`: the rest of "this value of it <what>", against the innermost
    /// open scope.
    priv fn _report_scope(self, at_e: *Expr?, const what: string) {
        if at_e == &null || at_e->type_ == &null {
            return
        }

        var top = self._top()
        var tn  = self._tu.str(canon_unqual(unwrap!(at_e->type_)->canonical))
        var msg = f"'{tn}' owns memory, and this value of it " + what
        if top.record != &null {
            var rn = self._tu.decl_name(top.record)
            msg = msg + f"; a method of '{rn}' allocates it in the object's arena, which nothing outside the object can grow or free"
        } else {
            msg = msg + "; its memory comes from the scope's allocator, which may reuse it once the scope closes"
        }

        var b = self.sc->diag->report(
            DiagID::SC368E,
            at_e->range.start,
            msg.copy(),
        )

        b.first(at_e->range)
        if top.record != &null {
            self._note_record(&b, top.record)
        } else {
            self._note_guard(&b, top.guard)
        }

        b.emit()
    }

    /// `how`: the rest of "... open only in the methods of R: here <how>".
    /// `moved`: the place moved out, given an insert of `.copy()` when its
    /// type copies itself; the copy is made with the allocator in effect
    /// where the place is read.
    priv fn _report_field(self, const hit: ArenaFieldUse, const how: string, moved: *Expr? = null) {
        var fname = self._tu.decl_name(hit.field)
        var rn    = self._tu.decl_name(hit.record)
        var b = self.sc->diag->report(
            DiagID::SC368E,
            hit.at.start,
            f"the field '{fname}' of '{rn}' holds memory from the object's arena, which is open only in the methods of '{rn}': here " + how,
        )

        b.first(hit.at)
        self._note_record(&b, hit.record)
        if moved != &null && moved->type_ != &null {
            var *vt? = self._tu.as_value(moved->type_)
            if vt != &null
                && !vt->is_dependent()
                && ConformanceChecking(self.sc).copy_method(vt) != &null {
                b.insert(moved->range.end, ".copy()", "copy it instead")
            }
        }

        b.emit()
    }

    priv fn _note_guard(self, b: *DiagBuilder, g: *VariableDecl?) {
        if g == &null {
            return
        }

        b->note(
            DiagCode(DiagID::SC368N),
            g->range.start,
            "the allocator scope opens here",
        )->child_first(g->range)
    }

    priv fn _note_record(self, b: *DiagBuilder, rec: *Decl?) {
        var *attr? = ScopedAllocatorExpand::record_attr(self.sc, rec)
        if attr == &null {
            return
        }

        var rn = self._tu.decl_name(rec)
        b->note(
            DiagCode(DiagID::SC368N),
            attr->range.start,
            f"each '{rn}' allocates in an arena of its own from here",
        )->child_first(attr->range)
    }
}
