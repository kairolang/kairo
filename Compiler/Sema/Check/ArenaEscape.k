/// --- The Kairo Project --------------------- Sema/Check/ArenaEscape.k --- ///
///
/// A value that owns memory from an allocator scope or from an object's
/// arena, leaving it by value: SC368E.
///
///   \detail
///     A scope (`@set_scoped_allocator(A)` on a function or block, or a
///     hand-written `AllocatorScope<A>`) serves every allocation made while
///     it is open, and closing it frees them all. A method of a
///     `@set_scoped_allocator(A)` class or struct allocates from the
///     object's arena, which is freed with the object (Lib/builtin/base/
///     alloc.k). A string, a container, or any value whose destructor frees
///     memory, built in either and kept past it, is destroyed later with its
///     blocks already gone, or frees and grows them with the arena closed,
///     where the global allocator gets a block it never served. Each of these
///     is an error:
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
///         before its guard, a parameter or `self` of the function, or a
///         static, reached whole or through `.` steps, indexing, or a
///         pointer local's initializer. A change is a call of a method
///         that is not `const`, an element store or compound assignment
///         through an operator that is not `const`, or the value given to
///         an `@inout` parameter. An empty container takes its first block
///         from the scope in effect, and would point into freed memory
///         after the scope. `v = w` needs no rule of its own: the store
///         rule above reports an owning value stored to an outer local.
///
///     A pointer local stands for what its initializer points at
///     (`var p = &l.items`, `var p = out`); one assigned after it is
///     declared is not followed.
///
///     A move out of a field whose type has `copy(const self)` is offered
///     `.copy()`, a copy made with the allocator in effect there.
///
///     "Owns memory" is the lifecycle fact: a destructor that is not trivial.
///     A string literal owns none: its bytes are read-only data.
///     An arena record itself does not count: its blocks live in its own
///     arena, which moves with it. A type that depends on a generic
///     parameter is not judged. Intraprocedural, by the shapes above only:
///     a value passed into a call or carried out by a panic raised in a
///     callee is not followed, nor a container reached through a pointer
///     parameter. A closure's body is walked only while an allocator scope
///     is open, and only for changes to outer values. Pointers from a scope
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

import AST::DeclFacts::{
    decl_is_instance,
    is_global_storage,
}
import AST::ExprFacts::callee_decl
import AST::LangItems::WellKnownType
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
    dyn_cast,
    isa,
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
import Sema::Check::ScopeEscape::{
    ScopeGuardKind,
    scope_guard_kind,
}
import Sema::Expand::ScopedAllocator::ScopedAllocatorExpand
import Sema::SemaContext::{
    SemaContext,
    SemaPhase,
}
import Sema::Type::TypeUtil::TypeUtil
import Token::TokenKind::TokenKind

/// An open scope or arena: its guard, the index of the guard in the
/// function's locals (every local before it outlives it), the depth of the
/// block that closes it, and for an object's arena the record (pattern)
/// that owns it.
struct ArenaScopeOpen {
    pub var guard:  unsafe *VariableDecl = &null
    pub var at:     usize                = 0
    pub var depth:  u32                  = 0
    pub var record: unsafe *Decl         = &null
    pub var kind:   ScopeGuardKind       = ScopeGuardKind::None
}

/// A local of the function being walked, and the block that declares it.
struct ArenaScopeLocal {
    pub var decl:  unsafe *Decl = &null
    pub var depth: u32          = 0
}

/// A field of an arena record, reached where the record's arena is not
/// open. `whole`: the place is the field itself, not a part of it.
struct ArenaFieldUse {
    pub var field:  unsafe *FieldDecl = &null
    pub var record: unsafe *Decl      = &null
    pub var at:     SourceRange       = SourceRange::invalid()
    pub var whole:  bool              = false
}

pub class ArenaEscapeCheck derives RecursiveASTVisitor<ArenaEscapeCheck> {
    pub var  sc:  *SemaContext
    priv var _tu: TypeUtil

    /// Block nesting inside the current function body (the body is 1).
    priv var _depth: u32 = 0
    /// The open scopes and arenas, outermost first.
    priv var _scopes: [ArenaScopeOpen]
    /// The current function's live locals, in declaration order.
    priv var _locals: [ArenaScopeLocal]
    /// The function whose body is walked; null outside every body.
    priv var _fn: unsafe *FunctionDecl = &null
    /// Closures being walked: inside one only the outer-value rule runs
    /// (a closure made in a scope can grow an outer value while the scope
    /// is open), every other rule treats the body as its own function.
    priv var _closure_depth: u32 = 0
    /// The closures being walked, innermost last: what each holds tells a
    /// by-pointer capture (the outer value) from a copy (the closure's own).
    priv var _closures: [unsafe *ClosureExpr]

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
        if self.sc->g == &null || self.sc->well_known == &null {
            return
        }

        self.run(tu)
    }

    /// # structure

    /// Each function starts clean, and the enclosing one's state comes
    /// back after it. An instance repeats its pattern's body: the pattern
    /// is walked once, and a dependent type is not judged.
    fn visit_function_decl(self, n: unsafe *FunctionDecl) -> bool {
        if n == &null || n->is_poisoned() || decl_is_instance(unsafe (n as unsafe *Decl)) {
            return false
        }

        var        s_depth  = self._depth
        var        s_scopes = move(self._scopes)
        var        s_locals = move(self._locals)
        var unsafe *s_fn    = self._fn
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

    fn visit_closure_expr(self, n: *ClosureExpr) -> bool {
        return true
    }

    /// A closure's body is walked only while an allocator scope is open,
    /// and only for the outer-value rule.
    fn traverse_closure_expr(self, n: *ClosureExpr) -> *ClosureExpr {
        if n == &null || self._alloc_scope_at() == self._scopes.size() {
            return n
        }

        self._closure_depth += 1
        self._closures.push(unsafe (n as unsafe *ClosureExpr))
        var *out = RecursiveASTVisitor<ArenaEscapeCheck>::traverse_closure_expr(
            self,
            n,
        )

        self._closures.pop()
        self._closure_depth -= 1
        return out
    }

    fn traverse_compound_stmt(self, n: *CompoundStmt) -> *CompoundStmt {
        if n == &null {
            return n
        }

        self._depth += 1
        var *out = RecursiveASTVisitor<ArenaEscapeCheck>::traverse_compound_stmt(
            self,
            n,
        )

        while self._locals.size() > 0
            && self._locals[self._locals.size() - 1].depth >= self._depth {
            self._locals.pop()
        }

        while self._scopes.size() > 0
            && self._scopes[self._scopes.size() - 1].depth >= self._depth {
            self._scopes.pop()
        }

        self._depth -= 1
        return out
    }

    /// The initializer is walked first: it runs before the local exists.
    fn traverse_variable_decl(self, n: unsafe *VariableDecl) -> unsafe *VariableDecl {
        if n == &null {
            return n
        }

        var unsafe *out = RecursiveASTVisitor<ArenaEscapeCheck>::traverse_variable_decl(
            self,
            n,
        )

        if self._depth == 0 {
            return out
        }

        var unsafe *d = unsafe (n as unsafe *Decl)
        if n->storage == StorageClass::Static || n->is_thread {
            if self._closure_depth == 0 && self._scopes.size() > 0 && self._owned_value(n->init) {
                self._report_scope(
                    n->init,
                    "initializes the static variable '" + self._tu.decl_name(d) + "'",
                )
            }

            return out
        }

        var k = scope_guard_kind(self.sc, unsafe &self._tu, n)
        if k != ScopeGuardKind::None {
            var rec: unsafe *Decl = &null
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

        self._locals.push(ArenaScopeLocal { decl: d, depth: self._depth })
        return out
    }

    /// # values leaving a scope

    fn visit_return_stmt(self, n: *ReturnStmt) -> bool {
        if self._closure_depth > 0 {
            return true
        }

        if n != &null && self._scopes.size() > 0 && self._owned_value(n->value) {
            self._report_scope(n->value, "is returned from " + self._where())
        }

        return true
    }

    fn visit_panic_stmt(self, n: *PanicStmt) -> bool {
        if self._closure_depth > 0 {
            return true
        }

        if n != &null && self._scopes.size() > 0 && self._owned_value(n->payload) {
            self._report_scope(n->payload, "is raised out of " + self._where())
        }

        return true
    }

    fn visit_assign_operator_expr(self, n: *AssignOperatorExpr) -> bool {
        if n == &null || n->lhs == &null {
            return true
        }

        var unsafe *sop = self._mutating_subscript(n->lhs)

        // A field of an arena record assigned to from outside its arena,
        // unless the scope in effect serves the record's allocator and the
        // object dies inside it.
        var hit = self._outside_field(n->lhs)
        if self._closure_depth == 0
            && hit.field != &null
            && !self._folds(hit, self._place_root(n->lhs)) {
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
                    "it is changed by '" + self._tu.decl_name(sop) + "', which is not 'const'",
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
                "'" + self._tu.decl_name(sop) + "', which is not 'const', writes an element of",
            ) {
                return true
            }
        } else if n->op_token.kind != TokenKind::OpEqual {
            var unsafe *cop = dyn_cast<FunctionDecl>(n->resolved_op)
            if cop != &null
                && cop->is_method()
                && !cop->is_const()
                && self._check_outer(
                    n->lhs->type_,
                    n->lhs,
                    n->range,
                    "'" + self._tu.decl_name(
                        n->resolved_op,
                    ) + "', which is not 'const', is applied to",
                ) {
                return true
            }
        }

        if self._closure_depth > 0
            || n->op_token.kind != TokenKind::OpEqual
            || self._scopes.size() == 0 {
            return true
        }

        if !self._owned_value(n->rhs) {
            return true
        }

        var why = self._outlives(n->lhs)
        if why != "" {
            self._report_scope(n->rhs, why)
        }

        return true
    }

    /// # fields of an arena record used from outside it

    /// A method that is not `const`, called on such a field (or a part of
    /// it): it may grow, replace or free the field's blocks.
    fn visit_call_expr(self, n: *CallExpr) -> bool {
        if n == &null {
            return true
        }

        var unsafe *f = dyn_cast<FunctionDecl>(callee_decl(n))
        if f == &null {
            return true
        }

        self._inout_args(n, f)
        if !f->is_method() || f->is_const() {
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

        var        fname = self._tu.decl_name(unsafe (f as unsafe *Decl))
        var unsafe *root = self._chain_root(ch)
        if hit.field != &null {
            if self._closure_depth == 0 && !self._folds(hit, root) {
                self._report_field(
                    hit,
                    "it is changed by '" + fname + "', which is not 'const'",
                )
            }

            return true
        }

        self._check_outer(
            self._receiver_type(ch),
            callee,
            n->range,
            "'" + fname + "', which is not 'const', is called on",
        )

        return true
    }

    /// An outer value handed to an `@inout` parameter in a scope: the
    /// callee may grow it there.
    priv fn _inout_args(self, n: *CallExpr, f: unsafe *FunctionDecl) {
        if self._alloc_scope_at() == self._scopes.size() {
            return
        }

        var fname = self._tu.decl_name(unsafe (f as unsafe *Decl))
        for var i: usize = 0; i < f->params.size() && i < n->arg_map.size(); ++i {
            var unsafe *p = f->params[i]
            var        ai = n->arg_map[i]
            if p == &null || !p->is_inout() || ai < 0 || (ai as usize) >= n->args.size() {
                continue
            }

            var *arg? = self._tu.strip_parens(n->args[ai as usize])
            if arg == &null {
                continue
            }

            var *place? = arg
            if isa<UnaryOperatorExpr>(arg)
                && cast<UnaryOperatorExpr>(arg)->op_token.kind == TokenKind::OpAmp
                && cast<UnaryOperatorExpr>(arg)->fix == UnaryOperatorExpr::Fix::Prefix {
                place = cast<UnaryOperatorExpr>(arg)->operand
            }

            if place == &null {
                continue
            }

            var pname = self._tu.decl_name(unsafe (p as unsafe *Decl))
            self._check_outer(
                place->type_,
                place,
                arg->range,
                f"the '@inout' parameter '{pname}' of '{fname}' is given",
            )
        }
    }

    /// A move out of such a field, or of a part of it, takes its blocks out
    /// of the object.
    fn visit_chain_expr(self, n: *ChainExpr) -> bool {
        if n == &null || n->steps.size() == 0 || self._closure_depth > 0 {
            return true
        }

        var unsafe *ne = unsafe (n as unsafe *Expr)
        var        key = ne as usize as u64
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

    /// A value whose blocks `how` may grow, reached through `place`,
    /// inside an allocator scope: SC368E when the value owns memory and its
    /// root outlives the innermost scope (a local declared before the
    /// scope opened, a parameter or `self` of the function, a static). A
    /// block allocated there comes from the scope, so an empty container
    /// would hold the scope's memory past its end. True when reported.
    priv fn _check_outer(self,
                         recv_t:    unsafe *Type,
                         place:     *Expr?,
                         at:        SourceRange,
                         const how: string) -> bool {
        var si = self._alloc_scope_at()
        if si == self._scopes.size() || !self._owns(recv_t) {
            return false
        }

        // A generator or a future holds a coroutine frame, which no scope
        // serves; what a resumed body allocates is the body's own.
        if self._tu.is_lang(recv_t, WellKnownType::Yield)
            || self._tu.is_lang(recv_t, WellKnownType::Future) {
            return false
        }

        var unsafe *root = self._place_root(place)
        if root == &null || self._is_arena_record(self._record_of_value(root)) {
            return false
        }

        var noun = self._outer_noun(self._scopes[si], root)
        if noun == "" {
            return false
        }

        var tn = self._tu.str(canon_unqual(recv_t->canonical))
        var on = noun.copy()
        if !self._is_whole(place) {
            on = "a part of " + noun
        }

        var b = self.sc->diag->report(
            DiagID::SC368E,
            at.start,
            f"'{tn}' owns memory, and {how} {on} inside an allocator scope that {noun} outlives; a block allocated there comes from the scope, which frees it when it closes",
        )

        b.first(at)
        if root->range.is_valid() {
            b.note(
                DiagCode(DiagID::SC368N),
                root->range.start,
                f"{noun} is declared here, outside the allocator scope",
            )->child_first(root->range)
        }

        var unsafe *g = self._scopes[si].guard
        if g != &null {
            b.note(
                DiagCode(DiagID::SC368N),
                g->range.start,
                "the allocator scope opens here",
            )->child_first(g->range)
        }

        b.emit()
        return true
    }

    /// How the error names `root` when it outlives scope `o`, or "" when it
    /// dies inside it or is not this function's.
    priv fn _outer_noun(self, const o: ArenaScopeOpen, root: unsafe *Decl) -> string {
        var        nm = "'" + self._tu.decl_name(root) + "'"
        var unsafe *p = dyn_cast<ParamDecl>(root)
        if p != &null {
            if !self._own_param(p) {
                return ""
            }

            if p->is_self {
                return "'self'"
            }

            return "the parameter " + nm
        }

        var unsafe *v = dyn_cast<VariableDecl>(root)
        if v == &null || self._copied_in_closure(root) {
            return ""
        }

        if is_global_storage(v) {
            return "the static variable " + nm
        }

        for var i: usize = 0; i < self._locals.size(); ++i {
            if self._locals[i].decl == root {
                if i < o.at {
                    return nm
                }

                return ""
            }
        }

        return ""
    }

    /// The innermost closure being walked that holds `d` holds a copy of
    /// it (or took it by move): a change in the body changes the closure's
    /// own value, which dies with the closure.
    priv fn _copied_in_closure(self, d: unsafe *Decl) -> bool {
        var i = self._closures.size()
        while i > 0 {
            i -= 1
            var unsafe *c = self._closures[i]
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
    priv fn _own_param(self, p: unsafe *ParamDecl) -> bool {
        if self._fn == &null {
            return false
        }

        for var i: usize = 0; i < self._fn->params.size(); ++i {
            if self._fn->params[i] == p {
                return true
            }
        }

        return false
    }

    /// The record (pattern) of the value `d` names, through a pointer for
    /// `self`; null when it is not a record.
    priv fn _record_of_value(self, d: unsafe *Decl) -> unsafe *Decl {
        var        t: unsafe *Type = &null
        var unsafe *p              = dyn_cast<ParamDecl>(d)
        var unsafe *v              = dyn_cast<VariableDecl>(d)
        if p != &null {
            t = p->type_
        } else if v != &null {
            if v->type_ != &null {
                t = v->type_
            } else {
                var *vi? = v->init
                if vi != &null {
                    t = vi->type_
                }
            }
        }

        if t == &null || t->canonical == &null {
            return &null
        }

        var unsafe *pt = self._tu.pointee(t->canonical)
        var unsafe *u  = canon_unqual(t->canonical)
        if pt != &null {
            u = canon_unqual(pt)
        }

        if u == &null || !isa<RecordType>(u) {
            return &null
        }

        return self._tu.pattern_of(cast<RecordType>(u)->decl)
    }

    /// `place` names its root whole: `v`, or `v.m` where `m` is the method
    /// called.
    priv fn _is_whole(self, place: *Expr?) -> bool {
        var *e? = self._tu.strip_parens(place)
        if e == &null {
            return false
        }

        if isa<NamedIdentExpr>(e) {
            return true
        }

        if !isa<ChainExpr>(e) {
            return false
        }

        var *ch = cast<ChainExpr>(e)
        if ch->steps.size() != 1 || !isa<FunctionDecl>(ch->steps.get(0)->resolved_decl) {
            return false
        }

        var *b? = self._tu.strip_parens(ch->base)
        return b != &null && isa<NamedIdentExpr>(b)
    }

    /// The type of the object method chain `ch` is called on.
    priv fn _receiver_type(self, ch: *ChainExpr) -> unsafe *Type {
        var n               = ch->steps.size()
        var t: unsafe *Type = &null
        if n >= 2 {
            t = ch->steps.get(n - 2)->resolved_type
        } else {
            var *b? = ch->base
            if b != &null {
                t = b->type_
            }
        }

        if t == &null || t->canonical == &null {
            return &null
        }

        var k = ch->steps.get(n - 1)->access_kind
        if k == ChainExpr::AccessKind::Arrow || k == ChainExpr::AccessKind::QuestionArrow {
            return self._tu.pointee(t->canonical)
        }

        return t
    }

    /// The declaration place `e` belongs to: a local, parameter or static
    /// reached through member steps, indexing and parentheses, or through a
    /// pointer local to what its initializer points at. Null when the
    /// place is reached through any other pointer, so whose it is cannot be
    /// told.
    priv fn _place_root(self, e_in: *Expr?) -> unsafe *Decl {
        var *e? = self._tu.strip_parens(e_in)
        if e == &null {
            return &null
        }

        if isa<NamedIdentExpr>(e) {
            return cast<NamedIdentExpr>(e)->resolved_decl
        }

        if isa<ChainExpr>(e) {
            return self._chain_root(cast<ChainExpr>(e))
        }

        if isa<SubscriptExpr>(e) {
            return self._place_root(cast<SubscriptExpr>(e)->base)
        }

        if isa<UnaryOperatorExpr>(e) {
            var *u = cast<UnaryOperatorExpr>(e)
            if u->op_token.kind == TokenKind::OpStar && u->fix == UnaryOperatorExpr::Fix::Prefix {
                return self._pointer_root(u->operand)
            }
        }

        return &null
    }

    /// The root of chain `ch`'s place. A `->` on the first step follows the
    /// base pointer; one further in, or a `::` step, leaves it unknown.
    priv fn _chain_root(self, ch: *ChainExpr) -> unsafe *Decl {
        for var i: usize = 0; i < ch->steps.size(); ++i {
            var k = ch->steps.get(i)->access_kind
            if k == ChainExpr::AccessKind::ColonColon {
                return &null
            }

            if k == ChainExpr::AccessKind::Arrow || k == ChainExpr::AccessKind::QuestionArrow {
                if i == 0 {
                    return self._pointer_root(ch->base)
                }

                return &null
            }
        }

        return self._place_root(ch->base)
    }

    /// The root of the place pointer `e` points at: only a pointer local
    /// initialized with `&x` (or with another such pointer) is followed.
    priv fn _pointer_root(self, e_in: *Expr?) -> unsafe *Decl {
        var *e? = self._tu.strip_parens(e_in)
        if e == &null || !isa<NamedIdentExpr>(e) {
            return &null
        }

        // A local that is no pointer itself, reached through `->`: a
        // closure's by-pointer capture of it.
        var unsafe *d = cast<NamedIdentExpr>(e)->resolved_decl
        var unsafe *v = dyn_cast<VariableDecl>(d)
        if v != &null
            && v->type_ != &null
            && v->type_->canonical != &null
            && self._tu.pointee(v->type_->canonical) == &null {
            return d
        }

        var place = false
        var *to?  = self._pointer_target(d, &place)
        if to == &null {
            return &null
        }

        if place {
            return self._place_root(to)
        }

        return self._pointer_root(to)
    }

    /// # one allocator for a record and a scope

    /// A use of field `hit` from outside its record's methods is the scope's
    /// own business when the innermost open scope serves the allocator the
    /// record declares and `root`, the object, dies inside that scope: a
    /// block the use allocates comes from the scope and goes back to it
    /// before the scope closes.
    priv fn _folds(self, const hit: ArenaFieldUse, root: unsafe *Decl) -> bool {
        if self._scopes.size() == 0 || root == &null {
            return false
        }

        var        top = self._top()
        var unsafe *a  = self._scope_allocator(top)
        var unsafe *b  = self._record_allocator(hit.record)
        if a == &null || b == &null || a != b {
            return false
        }

        var unsafe *p = dyn_cast<ParamDecl>(root)
        if p != &null {
            return p->is_self
                && top.kind == ScopeGuardKind::Arena
                && top.record != &null
                && self._own_param(p)
        }

        for var i: usize = 0; i < self._locals.size(); ++i {
            if self._locals[i].decl == root {
                return i >= top.at
            }
        }

        return false
    }

    /// The allocator type scope `o` serves: the argument of its guard's
    /// type (`AllocatorScope<A>`, `ObjectArenaScope<A>`).
    priv fn _scope_allocator(self, const o: ArenaScopeOpen) -> unsafe *Type {
        if o.guard == &null {
            return &null
        }

        var t: unsafe *Type = &null
        if o.guard->type_ != &null && o.guard->type_->canonical != &null {
            t = o.guard->type_->canonical
        } else {
            var *vi? = o.guard->init
            if vi != &null {
                t = vi->type_
            }
        }

        return self._first_arg(t)
    }

    /// The allocator type arena record `rec` takes its arenas from: the
    /// argument of the ObjectArena<A> field the attribute added.
    priv fn _record_allocator(self, rec: unsafe *Decl) -> unsafe *Type {
        var unsafe *f = ScopedAllocatorExpand::arena_field(
            self.sc->well_known,
            rec,
            false,
        )

        if f == &null || f->type_ == &null {
            return &null
        }

        return self._first_arg(f->type_->canonical)
    }

    priv fn _first_arg(self, t: unsafe *Type) -> unsafe *Type {
        var unsafe *u = canon_unqual(t)
        if u == &null || !isa<RecordType>(u) {
            return &null
        }

        var unsafe *rt = cast<RecordType>(u)
        if rt->args.size() == 0 {
            return &null
        }

        return canon_unqual(rt->args[0])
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

    /// A value of `t` owns memory: its destructor is not trivial, and it
    /// is not an arena record, whose blocks stay in its own arena.
    priv fn _owns(self, t: unsafe *Type) -> bool {
        if t == &null || t->canonical == &null || t->canonical->is_dependent() {
            return false
        }

        var facts = lifecycle_of(self.sc)->facts_of_type(t->canonical)
        if facts.trivial_dtor != LifecycleTri::No {
            return false
        }

        var unsafe *u = canon_unqual(t->canonical)
        if u != &null && isa<RecordType>(u) && self._is_arena_record(cast<RecordType>(u)->decl) {
            return false
        }

        return true
    }

    /// `d` (or its pattern) carries `@set_scoped_allocator`: it has the
    /// arena field the attribute adds.
    priv fn _is_arena_record(self, d: unsafe *Decl) -> bool {
        if d == &null {
            return false
        }

        return ScopedAllocatorExpand::arena_field(
            self.sc->well_known,
            self._tu.pattern_of(d),
            false,
        ) != &null
    }

    /// The record (pattern) `f` is a member of, through an `extend` too;
    /// null for a free function.
    priv fn _record_of(self, f: unsafe *FunctionDecl) -> unsafe *Decl {
        if f == &null {
            return &null
        }

        var *dc? = f->semantic_dc
        if dc == &null {
            return &null
        }

        var unsafe *o = dc->owner_decl()
        if o == &null {
            return &null
        }

        // A method of an `extend` belongs to the extended record.
        var unsafe *ext = dyn_cast<ExtensionDecl>(o)
        if ext != &null {
            if ext->target == &null || ext->target->canonical == &null {
                return &null
            }

            var unsafe *rt = dyn_cast<RecordType>(
                canon_unqual(ext->target->canonical),
            )

            if rt == &null || rt->decl == &null {
                return &null
            }

            o = rt->decl
        }

        return self._tu.pattern_of(o)
    }

    /// The arena record (pattern) that declares field `fd`, or null.
    priv fn _arena_owner(self, fd: unsafe *FieldDecl) -> unsafe *Decl {
        var *dc? = fd->semantic_dc
        if dc == &null {
            return &null
        }

        var unsafe *o = dc->owner_decl()
        if o == &null || !self._is_arena_record(o) {
            return &null
        }

        return self._tu.pattern_of(o)
    }

    /// The arena of record `rec` is open here: the walk is inside one of
    /// its methods.
    priv fn _arena_open(self, rec: unsafe *Decl) -> bool {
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
    priv fn _inside(self, base_in: *Expr?, rec: unsafe *Decl) -> bool {
        var *b? = self._tu.strip_parens(base_in)
        if b == &null || self._fn == &null {
            return false
        }

        if !isa<NamedIdentExpr>(b) {
            return false
        }

        var unsafe *p = dyn_cast<ParamDecl>(
            cast<NamedIdentExpr>(b)->resolved_decl,
        )

        if p == &null || self._record_of(self._fn) != rec {
            return false
        }

        if p->is_self {
            return self._arena_open(rec)
        }

        return self._fn->transfer == TransferKind::Move
            && self._fn->params.size() > 1
            && self._fn->params[1] == p
    }

    /// The first step of `ch` below `upto` that names an owning field of
    /// an arena record from outside that record's arena.
    priv fn _field_in_chain(self, ch: *ChainExpr, upto: usize) -> ArenaFieldUse {
        for var i: usize = 0; i < upto; ++i {
            var unsafe *st = ch->steps.get(i)
            var unsafe *fd = dyn_cast<FieldDecl>(st->resolved_decl)
            if fd == &null || fd->is_implicit || fd->storage == StorageClass::Static {
                continue
            }

            var unsafe *rec = self._arena_owner(fd)
            if rec == &null {
                continue
            }

            var unsafe *ft = st->resolved_type
            if ft == &null {
                ft = fd->type_
            }

            if !self._owns(ft) {
                continue
            }

            if i == 0 && self._inside(ch->base, rec) {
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
    priv fn _mutating_subscript(self, e_in: *Expr?) -> unsafe *Decl {
        var *bare? = self._tu.strip_parens(e_in)
        if bare == &null || !isa<SubscriptExpr>(bare) {
            return &null
        }

        var unsafe *sop = cast<SubscriptExpr>(bare)->resolved_op
        var unsafe *f   = dyn_cast<FunctionDecl>(sop)
        if f == &null || !f->is_method() || f->is_const() {
            return &null
        }

        return sop
    }

    /// What pointer local `d` was initialized to point at: for
    /// `var p = &x` the place `x` (`place` set), for `var p = q` the
    /// pointer expression `q`; null for anything else. Only the
    /// initializer is followed: a pointer local assigned later is not.
    priv fn _pointer_target(self, d: unsafe *Decl, place: *bool) -> *Expr? {
        *place = false
        var unsafe *v = dyn_cast<VariableDecl>(d)
        if v == &null || v->init == &null || is_global_storage(v) {
            return null
        }

        var t: unsafe *Type = &null
        if v->type_ != &null && v->type_->canonical != &null {
            t = v->type_->canonical
        } else {
            var *vi? = v->init
            if vi != &null {
                t = vi->type_
            }
        }

        if t == &null || self._tu.pointee(t) == &null {
            return null
        }

        var *init? = self._tu.strip_parens(v->init)
        if init == &null {
            return null
        }

        if isa<UnaryOperatorExpr>(init)
            && cast<UnaryOperatorExpr>(init)->op_token.kind == TokenKind::OpAmp
            && cast<UnaryOperatorExpr>(init)->fix == UnaryOperatorExpr::Fix::Prefix {
            *place = true
            return cast<UnaryOperatorExpr>(init)->operand
        }

        return init
    }

    /// The first owning field of an arena record from outside its arena on
    /// the way down to place `e`'s root: through member steps, indexing
    /// and parentheses.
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
            var *to? = self._pointer_target(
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

    /// Where a store to `target` lands, if that outlives the innermost
    /// open scope: the phrase for the error, or "" when the target dies
    /// with the scope, belongs to the object whose arena is open, or cannot
    /// be told.
    priv fn _outlives(self, target: *Expr?) -> string {
        var *e? = self._tu.strip_parens(target)
        if e == &null {
            return ""
        }

        if isa<NamedIdentExpr>(e) {
            var unsafe *d = cast<NamedIdentExpr>(e)->resolved_decl
            if d == &null {
                return ""
            }

            var nm = "'" + self._tu.decl_name(d) + "'"
            if isa<ParamDecl>(d) {
                return "is stored to the parameter " + nm + ", which outlives " + self._where()
            }

            if !isa<VariableDecl>(d) {
                return ""
            }

            if is_global_storage(cast<VariableDecl>(d)) {
                return "is stored to the static variable " + nm
            }

            if self._outer_local(d) {
                return "is stored to " + nm + ", which is declared outside " + self._where()
            }

            return ""
        }

        if isa<ChainExpr>(e) {
            var *ch = cast<ChainExpr>(e)
            if ch->steps.size() > 0 {
                var unsafe *sd = ch->steps.get(ch->steps.size() - 1)->resolved_decl
                var unsafe *sv = dyn_cast<VariableDecl>(sd)
                var unsafe *sf = dyn_cast<FieldDecl>(sd)
                if (sv != &null && is_global_storage(sv))
                    || (sf != &null && sf->storage == StorageClass::Static) {
                    return "is stored to the static variable '" + self._tu.decl_name(
                        sd,
                    ) + "'"
                }
            }

            return self._base_outlives(ch->base)
        }

        if isa<SubscriptExpr>(e) {
            return self._base_outlives(cast<SubscriptExpr>(e)->base)
        }

        if isa<UnaryOperatorExpr>(e) {
            var *u = cast<UnaryOperatorExpr>(e)
            if u->op_token.kind == TokenKind::OpStar && u->fix == UnaryOperatorExpr::Fix::Prefix {
                return self._base_outlives(u->operand)
            }
        }

        return ""
    }

    /// A store through `base` outlives the innermost scope when `base`
    /// does: a parameter (`self` too, unless the scope is that object's
    /// own arena), a static, or a local declared before the scope opened.
    priv fn _base_outlives(self, base_in: *Expr?) -> string {
        var *b? = self._tu.strip_parens(base_in)
        if b == &null {
            return ""
        }

        if isa<ChainExpr>(b) || isa<SubscriptExpr>(b) {
            return self._outlives(b)
        }

        if !isa<NamedIdentExpr>(b) {
            return ""
        }

        var unsafe *d = cast<NamedIdentExpr>(b)->resolved_decl
        if d == &null {
            return ""
        }

        var nm = "'" + self._tu.decl_name(d) + "'"
        if isa<ParamDecl>(d) {
            if cast<ParamDecl>(d)->is_self && self._top().record != &null {
                return ""
            }

            return "is stored through the parameter " + nm + ", which outlives " + self._where()
        }

        if !isa<VariableDecl>(d) {
            return ""
        }

        if is_global_storage(cast<VariableDecl>(d)) {
            return "is stored through the static variable " + nm
        }

        if self._outer_local(d) {
            return "is stored through " + nm + ", which is declared outside " + self._where()
        }

        // A pointer local declared in the scope: the store lands where its
        // initializer points.
        var place = false
        var *to?  = self._pointer_target(d, &place)
        if to == &null {
            return ""
        }

        if place {
            return self._outlives(to)
        }

        return self._base_outlives(to)
    }

    /// `d` is a live local declared before the innermost scope opened, so
    /// it is destroyed after the scope closes.
    priv fn _outer_local(self, d: unsafe *Decl) -> bool {
        var top = self._top()
        for var i: usize = 0; i < self._locals.size(); ++i {
            if self._locals[i].decl == d {
                return i < top.at
            }
        }

        return false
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

    /// `what`: the rest of "this value of it <what>", against the innermost
    /// open scope.
    priv fn _report_scope(self, at_e: *Expr?, const what: string) {
        if at_e == &null || at_e->type_ == &null {
            return
        }

        var top = self._top()
        var tn  = self._tu.str(canon_unqual(at_e->type_->canonical))
        var msg = f"'{tn}' owns memory, and this value of it " + what
        if top.record != &null {
            var rn = self._tu.decl_name(top.record)
            msg = msg + f"; a method of '{rn}' allocates it in the object's arena, which nothing outside the object can grow or free"
        } else {
            msg = msg + "; the scope allocates it, and frees it when it closes"
        }

        var b = self.sc->diag->report(
            DiagID::SC368E,
            at_e->range.start,
            msg.copy(),
        )

        b.first(at_e->range)
        if top.record != &null {
            self._note_record(unsafe &b, top.record)
        } else if top.guard != &null {
            b.note(
                DiagCode(DiagID::SC368N),
                top.guard->range.start,
                "the allocator scope opens here",
            )->child_first(top.guard->range)
        }

        b.emit()
    }

    /// `how`: the rest of "... open only in the methods of R: here <how>".
    /// `moved`: the place moved out, given an insert of `.copy()` when its
    /// type copies itself; the copy is made with the allocator in effect
    /// where the place is read.
    priv fn _report_field(self, const hit: ArenaFieldUse, const how: string, moved: *Expr? = null) {
        var fname = self._tu.decl_name(unsafe (hit.field as unsafe *Decl))
        var rn    = self._tu.decl_name(hit.record)
        var b = self.sc->diag->report(
            DiagID::SC368E,
            hit.at.start,
            f"the field '{fname}' of '{rn}' holds memory from the object's arena, which is open only in the methods of '{rn}': here " + how,
        )

        b.first(hit.at)
        self._note_record(unsafe &b, hit.record)
        if moved != &null && moved->type_ != &null {
            var unsafe *vt = self._tu.as_value(moved->type_)
            if vt != &null
                && !vt->is_dependent()
                && ConformanceChecking(self.sc).copy_method(vt) != &null {
                b.insert(moved->range.end, ".copy()", "copy it instead")
            }
        }

        b.emit()
    }

    priv fn _note_record(self, b: unsafe *DiagBuilder, rec: unsafe *Decl) {
        var unsafe *attr = ScopedAllocatorExpand::record_attr(self.sc, rec)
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
