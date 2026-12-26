/// --- The Kairo Project --------------------------- Sema/Lower/Match.k --- ///
///
/// Every `match` becomes labels, gotos and switches over a
/// once-evaluated scrutinee: PatternCompilation's decision DAG,
/// rendered. This pass decides nothing about the patterns.
///
///   \detail
///     Statement form:
///
///       { T __kairo_mN_s = e;                     // or const T& for a class lvalue
///         <root node>                             // every node ends in a goto
///         __kairo_mN_tK: <node>
///         __kairo_mN_fail: __builtin_trap();      // UnmatchedPolicy, when reachable
///         __kairo_mN_a0: { binders; body } goto __kairo_mN_end;
///         ...
///         __kairo_mN_aL: { binders; body }
///         __kairo_mN_end:; }
///
///     Value form, the same nodes with every leaf `arm = k; goto D;`:
///
///       ({ T __kairo_mN_s = e; u32 __kairo_mN_arm;
///          <nodes>
///          __kairo_mN_end:;
///          (arm == 0 ? ({ binders; (e0); }) : arm == 1 ? ... : ({ ...; (eL); })); })
///
///     clang folds the index away at -O2: the leaves become the arms. Two
///     cheaper shapes are taken when they apply: a tree that is one leaf is
///     `({ s; binders; (e); })`, and a single test between two leaves is
///     `({ s; (test ? A : B); })`.
///
///   \par Rules every match keeps
///     - The scrutinee is evaluated once: a scalar or prvalue into a local,
///       a class lvalue by `const T&`. A tuple literal is never built; each
///       element is its own local, in order.
///     - A switch holds only gotos, and every label sits at the match's top
///       level with the arm bodies in blocks of their own: no goto crosses
///       an initialization, and a `break`/`continue` in an arm reaches the
///       enclosing loop, not a switch.
///     - Labels come from LowerTargets with a per-function match number: C++
///       labels are function-scoped.
///     - A binder `var x` copies its occurrence; `const x` is `const T&` to
///       it, as is a `var x` of a type that cannot be copied, and a `var x`
///       of a builtin scalar type that the arm never assigns when nothing in
///       the arm can write the scrutinee (_arm_reads_only): a copy and the
///       reference then read the same value. Where the arm may write it, a
///       `const x` that copies as its bytes (BinderBorrow::binder_copies) is
///       a copy. A guard reads its binders as its own, by the same rule. One
///       that may write the scrutinee has a binder that copies filled into a
///       local before it runs, `__kairo_mN_vI`, which the arm reads too: the
///       payload is not read again.
///     - A `var x` that takes its payload (VariableDecl::moves_payload: the
///       match owns its scrutinee and an arm moves `x` out) is `T& x` to
///       its occurrence, and a class lvalue scrutinee is then bound by
///       `T&`: the payload moves at each transfer of `x`, cast there.
///     - A `var` binder that is an arm's whole value is moved out:
///       `(static_cast<T&&>(x))`.
///     - Statement-expression tails are parenthesized: `({ ...; R(k); })`
///       would parse as a declaration.
///
///   \par Paths that differ
///     An arm reached on several paths whose binders sit at different
///     occurrences (alternatives: `case (var x, 0), (0, var x)`) reads them
///     through pointer slots, `const T* __kairo_mN_pI`, declared before the
///     first goto and set on each path before it jumps. A guard reached on
///     several paths is emitted once: each path sets a continuation index,
///     `__kairo_mN_k`, and the failure dispatches on it.
///
///   \par Tests
///       enum           switch; a complete `@open` (or imported) enum's
///                      default is UnmatchedPolicy, so an undeclared
///                      discriminant traps at -O0..-O2 and is unreachable at
///                      -O3. A closed plain enum holds no undeclared value
///                      (`as` into it is checked), so its default is the
///                      ADT tag's policy below.
///       ADT tag        switch on EnumLayoutQuery::tag_word; a complete
///                      one's default is unreachable (no value holds another
///                      tag), a trap under --hardening=enum-tags.
///       integer        switch with GNU `case lo ... hi:`, keys un-biased to
///                      typed literals; i64's minimum is `(-9223372036854775807 - 1)`.
///       bool           `if`.
///       string         switch on `len`, then `__builtin_memcmp(data, "..", n) == 0`
///                      per length bucket: bytes, never `cp_len`.
///       opaque         `if` on `==`, or a range's two compares. On a record
///                      column the `==` is the one X typed for the pattern
///                      (SemaContext::pattern_eqs): the user `op ==`, as a
///                      call (_eq_test).
///
///   \par Not lowered here
///     Nothing of a tuple's: a tuple VALUE is its arity's record and reads
///     through the Field path like any struct (TupleLowering gives the
///     index step a field name later); a tuple LITERAL scrutinee is never
///     built (above). An ADT's tag and payloads always have their record
///     by the time this runs: EnumLayoutLowering runs before every body
///     rewrite.
///
///   Phase: LOWER, after IterLowering and RangeLowering; before
///   SequenceLowering (which orders the scrutinee local) and StringLowering
///   (a string pattern's bytes are read here, before its literal becomes a
///   constructor call).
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
import AST::Context::SymbolTable::DeclName
import AST::DeclFacts::{
    adt_variant_at,
    peel_ref,
    representative,
}
import AST::ExprFacts::callee_decl
import AST::Kind::ExprKind::ExprKind
import AST::Kind::PatternKind::{
    PatternKind,
    to_string,
}
import AST::Kind::StmtKind::StmtKind
import AST::Kind::TypeKind::to_string
import AST::LangItems::{
    LangMembers,
    LowerTargets,
    WellKnownType,
    to_string,
}
import AST::Node::Base::{
    AstPattern,
    Decl,
    Expr,
    Stmt,
    Type,
}
import AST::Node::CanonicalNodes::{
    BuiltinKind,
    BuiltinType,
    QUAL_CONST,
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
    EnumDecl,
    EnumVariantDecl,
    FieldDecl,
    FunctionDecl,
    StorageClass,
    VariableDecl,
}
import AST::Node::Expressions::{
    AssignOperatorExpr,
    BinaryOperatorExpr,
    CallExpr,
    CrashCause,
    IfExpr,
    MatchExpr,
    ParenExpr,
    StmtExpr,
    SubscriptExpr,
    TupleLiteralExpr,
    TypeCastExpr,
    UnaryOperatorExpr,
}
import AST::Node::Patterns::{
    BindingPattern,
    ConstructorPattern,
    LiteralPattern,
    RangePattern,
}
import AST::Node::PrimaryExpressions::{
    ChainExpr,
    NamedIdentExpr,
}
import AST::Node::Statements::{
    CompoundStmt,
    ConditionalStmt,
    DeclStmt,
    DispatchCase,
    ExpressionStmt,
    JumpIntrinsicStmt,
    LabelIntrinsicStmt,
    LoopStmt,
    MatchCase,
    MatchStmt,
    ReturnStmt,
    SwitchDispatchStmt,
    WhileLoopStmt,
}
import AST::Node::Types::{
    CXXLValueRefType,
    CXXRValueRefType,
    FixedArrayType,
    PointerType,
}
import AST::ParamMode::ParamMode
import AST::Visitor::ASTWriter::{
    ASTWriter,
    ListBuilder,
}
import Config::CodeGen::UnmatchedPolicy
import Location::SourceRange::SourceRange
import Optimize::EnumLayout::EnumLayoutQuery
import Optimize::PatternCompilation::{
    DEdge,
    DKind,
    DNode,
    DecisionTree,
    OccKind,
    pattern_string_bytes,
}
import Sema::Check::PatternSpace::{
    CtorKind,
    Domain,
    DomainKind,
    PatternSpace,
}
import Sema::Lower::LowerStep::LowerStep
import Sema::Lower::LowerSynth::LowerSynth
import Sema::Lower::Operator::OperatorLowering
import Sema::Resolve::NameLookup::NameLookup
import Sema::SemaContext::{
    SemaContext,
    SemaPhase,
}
import Sema::Type::BinderBorrow::{
    binder_address_taken,
    binder_copies,
    binder_kept,
    match_in_place,
}
import Sema::Type::TypeUtil::TypeUtil
import Support::NullAddr::is_null_addr
import Support::NullAddr::unset_ptr
import Token::Token::Token
import Token::TokenKind::TokenKind

/// What one arm needs from the rendering.
pub struct ArmPlan {
    var reached: bool  = false
    var slots:   bool  = false ///< binders differ between paths: read through slots.
    var rep:     i32   = -1    ///< a Leaf/Guard node whose binders stand for every path.
    var used:    bool  = false ///< its label is a goto target.
    var label:   Token
    var guards:  [u32]         ///< its Guard nodes.
    var glabel:  Token         ///< the shared guard block, when guards.size() > 1.
}

/// A local for one decl of one arm: a binder slot, `const T* __kairo_mN_pI`,
/// or the copy a guarded arm keeps, `T __kairo_mN_vI`.
pub struct Slot {
    var arm:  u32            = 0
    var decl: *VariableDecl? = null
    var var_: *VariableDecl? = null
}

pub class MatchLowering derives ASTWriter<MatchLowering> {
    pub var  sc:          *SemaContext
    priv var tu:          TypeUtil
    priv var ps:          PatternSpace
    priv var synth:       LowerSynth
    priv var layout:      EnumLayoutQuery ///< every read and test of an ADT value.
    priv var ops:         OperatorLowering ///< a record pattern's `op ==` test (_eq_test); one instance per run, so minted names stay unique.
    priv var _fn_matches: usize            = 0 ///< matches lowered so far in this function.

    /// # one match

    priv var _n:       usize                         = 0
    priv var _t:       *DecisionTree                 = unset_ptr<DecisionTree>()
    priv var _cases:   unsafe *FrozenList<MatchCase> = &null
    priv var _at:      SourceRange
    priv var _value:   bool                          = false
    priv var _ty:      *Type?                        = null ///< value form: the match's type.
    priv var _columns: usize                         = 0
    /// A binder of this match takes its payload by move
    /// (VariableDecl::moves_payload): the scrutinee is read in place
    /// through a mutable reference, so the payload can be moved out.
    priv var _owns:   bool             = false
    priv var _locals: [*VariableDecl?] ///< by occurrence; null when reached through a parent.
    /// By occurrence: the `bool` that says its local is filled, for an atomic
    /// in a payload, which holds nothing until its variant is known.
    priv var _filled:    [*VariableDecl?]
    priv var _labels:    [Token]                  ///< by node.
    priv var _queued:    [u8]
    priv var _queue:     [u32]
    priv var _arms:      [ArmPlan]
    priv var _slots:     [Slot]
    priv var _kept:      [Slot]
    priv var _arm_ix:    *VariableDecl?   = null
    priv var _cont:      *VariableDecl?   = null
    priv var _fail:      Token
    priv var _fail_used: bool             = false
    /// A jump to the fail block from a test that is not an ADT tag's: the
    /// block then takes the general policy, not the ADT one (_policy).
    priv var _fail_general: bool     = false
    priv var _adt_ctx:      bool     = false ///< the test now rendering is over a variant-only enum (_holds_only_variants).
    priv var _end:          Token
    priv var _buckets:      usize    = 0
    priv var _qi:           usize    = 0 ///< next queued node to emit.
    priv var _ro_written:   [*Decl?] ///< locals the arm _arm_reads_only scanned assigns.
    /// The function being lowered, and whether its body only reads
    /// (_fn_reads_only): null until something asks.
    priv var _fn:       *FunctionDecl? = null
    priv var _fn_reads: bool?          = null

    // Never transferred: a pass is built where it runs. ASTWriter is
    // copyable, which a non-transferable class may derive and a move-only
    // one may not.
    @copy fn MatchLowering(self, const other: Self) = delete
    @move fn MatchLowering(self, other: Self) = delete

    fn MatchLowering(self, sc: *SemaContext) {
        self.sc     = sc
        self.ctx    = sc->ctx
        self.tu     = TypeUtil(sc)
        self.ps     = PatternSpace(sc)
        self.synth  = LowerSynth(sc)
        self.layout = EnumLayoutQuery(sc)
        self.ops    = OperatorLowering(sc)
    }

    fn run(self) {
        self.sc->require_phase(SemaPhase::Checked)
        self.sc->begin_lower(LowerStep::Match)
        if self.sc->tu == &null {
            return
        }

        var run_tu = unwrap!(self.sc->tu)
        ASTWriter<MatchLowering>::run(self, run_tu)
    }

    /// # entry points

    /// Labels are function-scoped, so the match number restarts per function.
    fn transform_function_decl(self, n: *FunctionDecl) -> [*Decl] {
        var saved    = self._fn_matches
        var *s_fn?   = self._fn
        var s_reads? = self._fn_reads
        self._fn_matches = 0
        self._fn         = n
        self._fn_reads   = null
        var out = ASTWriter<MatchLowering>::transform_function_decl(self, n)
        self._fn_matches = saved
        self._fn         = s_fn
        self._fn_reads   = s_reads
        return out
    }

    fn transform_match_stmt(self, n: *MatchStmt) -> [*Stmt] {
        ASTWriter<MatchLowering>::transform_match_stmt(self, n) // inner matches, guards, bodies first.
        var *out? = self._lower(
            n->scrutinee,
            unsafe &n->cases,
            n->decision,
            n->range,
            false,
            &null,
        )

        if out == &null {
            return self._one_stmt(n)
        }

        return self._one_stmt(out)
    }

    fn transform_match_expr(self, n: *MatchExpr) -> *Expr {
        ASTWriter<MatchLowering>::transform_match_expr(self, n)
        var *out? = self._lower(
            n->scrutinee,
            unsafe &n->cases,
            n->decision,
            n->range,
            true,
            n->type_,
        )

        if out == &null {
            return n
        }

        var *se = cast<StmtExpr>(
            cast<ExpressionStmt>(cast<CompoundStmt>(out)->body[0])->expr,
        )

        se->adopt_sema(n)
        se->type_          = n->type_
        se->value_category = Expr::ValueCategory::RValue
        return se
    }

    /// A value-form match whose value is discarded is the statement form:
    /// no arm index, no ternary.
    fn transform_expression_stmt(self, n: *ExpressionStmt) -> [*Stmt] {
        var *m? = dyn_cast_if_present<MatchExpr>(self.tu.strip_parens(n->expr))
        if m == &null {
            return ASTWriter<MatchLowering>::transform_expression_stmt(self, n)
        }

        ASTWriter<MatchLowering>::transform_match_expr(self, m)
        var *out? = self._lower(
            m->scrutinee,
            unsafe &m->cases,
            m->decision,
            m->range,
            false,
            &null,
        )

        if out == &null {
            return self._one_stmt(n)
        }

        return self._one_stmt(out)
    }

    /// # one match

    /// The lowered block (statement form), or a block holding one
    /// ExpressionStmt of the StmtExpr (value form); null leaves the match.
    priv fn _lower(self,
                   scrutinee: *Expr?,
                   cases:     unsafe *FrozenList<MatchCase>,
                   decision:  unsafe *void,
                   at:        SourceRange,
                   value:     bool,
                   ty:        *Type?) -> *CompoundStmt? {
        if decision == &null {
            return &null
        }

        self._t     = unsafe ((decision as unsafe *DecisionTree) as *DecisionTree)
        self._cases = cases
        self._at    = at
        self._value = value
        self._ty    = ty
        self._n     = self._fn_matches
        self._reset()
        self._owns = false
        for var i: usize = 0; i < self._t->binds.size(); ++i {
            var *bd? = dyn_cast_if_present<VariableDecl>(
                unwrap!(self._t->binds[i].pat)->decl,
            )

            if bd != &null && bd->moves_payload {
                self._owns = true
            }
        }

        var pre: [*Stmt]
        self._bind_scrutinee(scrutinee, 0, &pre)
        if !self._renderable() {
            return &null
        }

        self._load_atomics(&pre)

        self._fn_matches += 1

        self._plan_arms()
        if self._value {
            var *short_? = self._short_value()
            if short_ != &null {
                return self._wrap_value(pre, short_, &null)
            }
        }

        self._declare_state(&pre)

        var code: [*Stmt]
        var root          = self._t->nodes[self._t->root as usize]
        var skip_root = !self._value
            && root.kind == DKind::Leaf
            && !self._arms[root.arm as usize].slots
        if !skip_root {
            self._node(self._t->root, &code)
        }

        self._drain(&code)
        self._shared_guards(&code)
        if self._fail_used {
            code.push(self._label_stmt(self._fail))
            code.push(self._policy(!self._fail_general))
        }

        if self._value {
            if self._t->nodes.size() == 0 {
                kairo::std::ice_fail("MatchLowering: empty decision tree")
            }

            code.push(self._label_stmt(self._end))
            return self._wrap_value(pre, self._ternary(), &code)
        }

        // Arms, in source order; the last one falls into the end label.
        var last: i32 = -1
        for var k: usize = 0; k < self._arms.size(); ++k {
            if self._arms[k].reached {
                last = (k as i32)
            }
        }

        var end_used = false
        for var k: usize = 0; k < self._arms.size(); ++k {
            if !self._arms[k].reached {
                continue
            }

            if self._arms[k].used {
                code.push(self._label_stmt(self._arms[k].label))
            }

            code.push(self._arm_block(k as u32))
            if (k as i32) != last {
                code.push(self._jump(self._end))
                end_used = true
            }
        }

        if end_used {
            code.push(self._label_stmt(self._end))
        }

        var all: [*Stmt]
        for var i: usize = 0; i < pre.size(); ++i {
            all.push(pre[i])
        }

        for var i: usize = 0; i < code.size(); ++i {
            all.push(code[i])
        }

        return self.synth.block(self._at, all)
    }

    priv fn _reset(self) {
        var nn = self._t->nodes.size()
        self._columns = 0
        self._locals  = []
        self._filled  = []
        for var i: usize = 0; i < self._t->occs.size(); ++i {
            self._locals.push(&null)
            self._filled.push(&null)
        }

        self._labels = []
        self._queued = []
        for var i: usize = 0; i < nn; ++i {
            self._labels.push(self._name(LowerTargets::match_node(self._n, i)))

            self._queued.push(0)
        }

        self._queue = []
        self._arms  = []
        for var k: usize = 0; k < self._cases->size(); ++k {
            var a = ArmPlan{}
            a.label  = self._name(LowerTargets::match_arm(self._n, k))
            a.glabel = self._name(LowerTargets::match_guard(self._n, k))
            self._arms.push(a)
        }

        self._slots        = []
        self._kept         = []
        self._arm_ix       = &null
        self._cont         = &null
        self._fail         = self._name(LowerTargets::match_fail(self._n))
        self._fail_used    = false
        self._fail_general = false
        self._adt_ctx      = false
        self._end          = self._name(LowerTargets::match_end(self._n))
        self._buckets      = 0
        self._qi           = 0
    }

    /// # the scrutinee

    /// Bind `e0` once. A tuple literal binds each element instead, in order;
    /// an element no pattern reaches is still evaluated.
    priv fn _bind_scrutinee(self, e0: *Expr?, occ: i32, pre: *[*Stmt]) {
        var *e? = self.tu.strip_parens(e0)
        var *e_ = unwrap!(e)

        var *tl? = dyn_cast<TupleLiteralExpr>(e_)
        if tl != &null {
            // PatternCompilation opened element i as the record's field
            // `_i` (a tuple is its arity's record); the element's own local
            // stands in for that occurrence.
            var *tt? = canon_unqual(peel_ref(tl->type_))
            for var i: usize = 0; i < tl->elements.size(); ++i {
                var child: i32 = -1
                if occ >= 0 {
                    child = self._find_occ_field(
                        occ as u32,
                        self.tu.tuple_field(tt, i),
                    )
                }

                self._bind_scrutinee(tl->elements[i], child, pre)
            }

            return
        }

        var name = LowerTargets::match_scrutinee(self._n)
        if occ != 0 || self._columns > 0 {
            name = LowerTargets::match_column(self._n, self._columns)
        }

        self._columns += 1

        var *vt? = canon_unqual(peel_ref(e_->type_))
        var *lt? = vt
        if match_in_place(e_, vt) {
            lt = if (self._owns) => (self.sc->types->cxx_lref(vt))
                 else => self.sc->types->cxx_lref(
                     self.sc->types->qualified(vt, QUAL_CONST),
                 )
        }

        var *vd = VariableDecl::create(
            self.ctx,
            self._at,
            self._name(name),
            StorageClass::Var,
        )

        vd->type_ = lt
        vd->init  = e
        pre->push(DeclStmt::create(self.ctx, self._at, vd))

        if occ >= 0 {
            self._locals[occ as usize] = vd
        }
    }

    /// An atomic field is read once in a match, into a local: a second read
    /// could find a value that the test before it did not accept.
    priv fn _load_atomics(self, pre: *[*Stmt]) {
        for var i: usize = 0; i < self._t->occs.size(); ++i {
            var o = i as u32
            if self._locals[i] != &null
                || !LowerSynth::atomic_type(self._occ_type(o, true))
                || !self._occ_ok(o) {
                continue
            }

            var late = false
            for var k = i as i32; !late && k >= 0; k = self._t->occs[k as usize].parent {
                late = self._t->occs[k as usize].kind == OccKind::Payload
            }

            var *first? = &null as *Expr?
            if !late {
                first = self.synth.atomic_load(self._occ(o, true))
            }

            var *vd = self.synth.local(
                self._at,
                "field",
                self._occ_type(o),
                first,
            )

            pre->push(DeclStmt::create(self.ctx, self._at, vd))
            self._locals[i] = vd
            if late {
                var *has = self.synth.local(
                    self._at,
                    "filled",
                    self._bool(),
                    self.synth.bool_literal(self._at, false),
                )

                pre->push(DeclStmt::create(self.ctx, self._at, has))
                self._filled[i] = has
            }
        }
    }

    /// `*({ if !filled { local = load(field); filled = true } &local })`.
    priv fn _filled_local(self, o: u32, local: *VariableDecl, has: *VariableDecl) -> *Expr {
        var *use = self.synth.use_of(
            local,
            self._at,
            Expr::ValueCategory::LValue,
        )

        var *put = self.synth.use_of(
            local,
            self._at,
            Expr::ValueCategory::LValue,
        )

        var *was = self.synth.use_of(has, self._at, Expr::ValueCategory::LValue)
        var *set = self.synth.use_of(has, self._at, Expr::ValueCategory::LValue)
        var fill: [*Stmt]
        fill.push(
            self._expr_stmt(
                self._assign(put, self.synth.atomic_load(self._occ(o, true))),
            ),
        )

        fill.push(
            self._expr_stmt(
                self._assign(set, self.synth.bool_literal(self._at, true)),
            ),
        )

        var *addr = self.synth.addr_of(use)
        var stmts = self.list_builder<*Stmt>()
        stmts.push(
            ConditionalStmt::create(
                self.ctx,
                self._at,
                self.synth.logical_not(self._at, was),
                self.synth.block(self._at, fill),
                &null,
            ),
        )

        stmts.push(self._expr_stmt(addr))
        return self.synth.deref(
            self._at,
            self.synth.stmt_expr(addr, &stmts, addr->type_),
            local->type_,
        )
    }

    /// The Field occurrence of `f` under `parent`, or -1 when no pattern
    /// reached it (its element is still evaluated, into a local nothing reads).
    priv fn _find_occ_field(self, parent: u32, f: *FieldDecl?) -> i32 {
        if f == &null {
            return -1
        }

        for var i: usize = 0; i < self._t->occs.size(); ++i {
            var o = self._t->occs[i]
            if o.parent == (parent as i32) && o.kind == OccKind::Field && o.field == f {
                return i as i32
            }
        }

        return -1
    }

    priv fn _find_occ(self, parent: u32, kind: OccKind, index: u32) -> i32 {
        for var i: usize = 0; i < self._t->occs.size(); ++i {
            var o = self._t->occs[i]
            if o.parent == (parent as i32) && o.kind == kind && o.index == index {
                return i as i32
            }
        }

        return -1
    }

    /// A class value is bound by reference; a scalar or a plain enum is copied.
    priv fn _is_class(self, t: *Type?) -> bool {
        return self.synth.is_class_value(t)
    }

    /// # what can be rendered

    /// Every occurrence the tree reads has a C++ path, and every enum it
    /// tests by tag has its record. See the file header.
    priv fn _renderable(self) -> bool {
        var *t = self._t
        for var i: usize = 0; i < t->nodes.size(); ++i {
            var n = t->nodes[i]
            if n.kind == DKind::Switch || n.kind == DKind::Test {
                if !self._occ_ok(n.occ) {
                    return false
                }

                for var k: u32 = 0; k < n.nedge; ++k {
                    var e = t->edges[(n.edge0 + k) as usize]
                    if e.kind == CtorKind::Variant && !self._tag_ok(n.occ) {
                        return false
                    }
                }
            }

            if n.kind == DKind::Leaf || n.kind == DKind::Guard {
                for var k: u32 = 0; k < n.nbind; ++k {
                    if !self._occ_ok(t->binds[(n.bind0 + k) as usize].occ) {
                        return false
                    }
                }
            }
        }

        return true
    }

    priv fn _occ_ok(self, o: u32) -> bool {
        if self._locals[o as usize] != &null {
            return true
        }

        var d = self._t->occs[o as usize]
        match d.kind {
            case OccKind::Field {
                return self._occ_ok(d.parent as u32)
            } case OccKind::Payload {
                if !self._occ_ok(d.parent as u32) {
                    return false
                }

                return self.layout.has_payload(
                    self._enum_at(d.parent as u32),
                    d.index,
                )
            } default { // the root of a tuple literal: never bound, its elements are.
                return false
            }
        }
    }

    priv fn _tag_ok(self, o: u32) -> bool {
        var *en? = self._enum_at(o)
        if en == &null {
            return false
        }

        if !en->is_adt {
            return true
        }

        return self.layout.has_layout(en)
    }

    /// No value of `en` is outside its variants: an ADT (no cast writes a
    /// tag) or a closed plain enum (`as` into it is checked, CastTyping). An
    /// `@open` enum, and every imported one, may hold any value of its
    /// underlying type, so its complete match keeps UnmatchedPolicy.
    priv fn _holds_only_variants(self, en: *EnumDecl?) -> bool {
        if en == &null {
            return false
        }

        return en->is_adt || !en->is_open
    }

    priv fn _enum_at(self, o: u32) -> *EnumDecl? {
        return self.ps.domain_of(self._occ_type(o)).en
    }

    priv fn _variant_of(self, o: u32, index: u32) -> *EnumVariantDecl? {
        var *en? = self._enum_at(o)
        return adt_variant_at(en, index as usize) // `index` is expanded (EnumLayoutQuery).
    }

    /// # arms

    /// Which arms are reached, which read their binders through slots, and
    /// which guards more than one path shares.
    priv fn _plan_arms(self) {
        var *t = self._t
        for var i: usize = 0; i < t->nodes.size(); ++i {
            var n = t->nodes[i]
            if n.kind != DKind::Leaf && n.kind != DKind::Guard {
                continue
            }

            var *a = &self._arms[n.arm as usize]
            a->reached = true
            if n.kind == DKind::Guard {
                a->guards.push(i as u32)
            }

            if a->rep < 0 {
                a->rep = (i as i32)
                continue
            }

            if !self._same_binds(a->rep as u32, (i as u32)) {
                a->slots = true
            }
        }
    }

    priv fn _same_binds(self, a: u32, b: u32) -> bool {
        var na = self._t->nodes[a as usize]
        var nb = self._t->nodes[b as usize]
        if na.nbind != nb.nbind {
            return false
        }

        for var i: u32 = 0; i < na.nbind; ++i {
            var x     = self._t->binds[(na.bind0 + i) as usize]
            var found = false
            for var j: u32 = 0; j < nb.nbind; ++j {
                var y = self._t->binds[(nb.bind0 + j) as usize]
                if unwrap!(x.pat)->decl == unwrap!(y.pat)->decl && x.occ == y.occ {
                    found = true
                    break
                }
            }

            if !found {
                return false
            }
        }

        return true
    }

    /// Slots, the arm index and the guard continuation: declared before the
    /// first goto, all trivially constructible.
    priv fn _declare_state(self, @inout pre: [*Stmt]) {
        var any_shared = false
        for var k: usize = 0; k < self._arms.size(); ++k {
            var *a = &self._arms[k]
            if a->guards.size() > 1 {
                any_shared = true
            }

            if !a->reached {
                continue
            }

            self._declare_kept(k as u32, &pre)
            if !a->slots {
                continue
            }

            var rep = self._t->nodes[a->rep as usize]
            for var i: u32 = 0; i < rep.nbind; ++i {
                var b   = self._t->binds[(rep.bind0 + i) as usize]
                var *vd = cast<VariableDecl>(unwrap!(unwrap!(b.pat)->decl))
                var s   = Slot{}
                s.arm  = (k as u32)
                s.decl = vd
                s.var_ = VariableDecl::create(
                    self.ctx,
                    self._at,
                    self._name(
                        LowerTargets::match_slot(self._n, self._slots.size()),
                    ),
                    StorageClass::Var,
                )

                // A binder that takes its payload names it through the slot.
                var *pt? = self._binder_type(vd)
                if !vd->moves_payload {
                    pt = self.sc->types->qualified(pt, QUAL_CONST)
                }

                s.var_->type_ = self.sc->types->pointer(pt)

                s.var_->init = &null
                pre.push(DeclStmt::create(self.ctx, self._at, s.var_))

                self._slots.push(s)
            }
        }

        if self._value {
            self._arm_ix = VariableDecl::create(
                self.ctx,
                self._at,
                self._name(LowerTargets::match_arm_index(self._n)),
                StorageClass::Var,
            )

            self._arm_ix->type_ = self._u32()
            unwrap!(self._arm_ix)->init  = &null
            pre.push(
                DeclStmt::create(
                    self.ctx,
                    self._at,
                    unwrap!(self._arm_ix),
                ),
            )
        }

        if any_shared {
            self._cont = VariableDecl::create(
                self.ctx,
                self._at,
                self._name(LowerTargets::match_cont(self._n)),
                StorageClass::Var,
            )

            self._cont->type_ = self._u32()
            unwrap!(self._cont)->init  = &null
            pre.push(
                DeclStmt::create(
                    self.ctx,
                    self._at,
                    unwrap!(self._cont),
                ),
            )
        }
    }

    /// The locals of `arm` that its guard fills before it runs, one for each
    /// binder it would read again from what the guard may have written.
    priv fn _declare_kept(self, arm: u32, @inout pre: [*Stmt]) {
        var *a = &self._arms[arm as usize]
        if a->guards.size() == 0 || self._guard_reads_only(arm) {
            return
        }

        var rep = self._t->nodes[a->rep as usize]
        for var i: u32 = 0; i < rep.nbind; ++i {
            var b   = self._t->binds[(rep.bind0 + i) as usize]
            var *vd = cast<VariableDecl>(unwrap!(unwrap!(b.pat)->decl))
            if vd->address_kept
                || !a->slots && !self._in_place(b.occ)
                || !binder_kept(&self.tu, self._cases->get(arm as usize), vd) {
                continue
            }

            var s = Slot{}
            s.arm  = arm
            s.decl = vd
            s.var_ = VariableDecl::create(
                self.ctx,
                self._at,
                self._name(LowerTargets::match_kept(self._n, self._kept.size())),
                StorageClass::Var,
            )

            s.var_->type_ = self._binder_type(vd)
            s.var_->init  = &null
            pre.push(DeclStmt::create(self.ctx, self._at, s.var_))
            self._kept.push(s)
        }
    }

    /// The occurrence `o` is a part of the scrutinee where it lies, not of a
    /// copy the match made of it (_bind_scrutinee).
    priv fn _in_place(self, o: u32) -> bool {
        var i = o as usize
        while self._locals[i] == &null {
            i = self._t->occs[i].parent as usize
        }

        return isa_and_present<CXXLValueRefType>(unwrap!(self._locals[i])->type_)
    }

    /// A binder's value type: what X typed it, before this pass makes a
    /// `const` binder a reference.
    priv fn _binder_type(self, vd: *VariableDecl) -> *Type? {
        return canon_unqual(peel_ref(vd->type_))
    }

    /// The statements that point `arm`'s slots at node `i`'s occurrences.
    priv fn _set_slots(self, arm: u32, i: u32, @inout out: [*Stmt]) {
        if !self._arms[arm as usize].slots {
            return
        }

        var n = self._t->nodes[i as usize]
        for var k: u32 = 0; k < n.nbind; ++k {
            var b   = self._t->binds[(n.bind0 + k) as usize]
            var *s? = self._slot(arm, cast<VariableDecl>(unwrap!(unwrap!(b.pat)->decl)))
            out.push(
                self._expr_stmt(
                    self._assign(
                        self.synth.use_of(
                            unwrap!(s),
                            self._at,
                            Expr::ValueCategory::LValue,
                        ),
                        self.synth.addr_of(self._occ(b.occ)),
                    ),
                ),
            )
        }
    }

    priv fn _slot(self, arm: u32, vd: *VariableDecl) -> *VariableDecl? {
        var *s? = self._find_slot(&self._slots, arm, vd)
        if s != &null {
            return s
        }

        kairo::std::ice_fail(
            "MatchLowering: a binder with no slot; alternatives must bind the same names (PatternBindingCheck)",
        )
    }

    priv fn _find_slot(self, list: *[Slot], arm: u32, vd: *VariableDecl) -> *VariableDecl? {
        for var i: usize = 0; i < list->size(); ++i {
            if (*list)[i].arm == arm && (*list)[i].decl == vd {
                return (*list)[i].var_
            }
        }

        return &null
    }

    /// `vd`'s initializer for arm `arm`: the copy its guard kept, or what it
    /// matched.
    priv fn _binder_init(self, arm: u32, vd: *VariableDecl) -> *Expr {
        var *kept? = self._find_slot(&self._kept, arm, vd)
        if kept != &null {
            return self.synth.use_of(unwrap!(kept), self._at, Expr::ValueCategory::LValue)
        }

        return self._matched(arm, vd)
    }

    /// What `vd` matched: its occurrence on the representative path of
    /// `arm`, or through its slot.
    priv fn _matched(self, arm: u32, vd: *VariableDecl) -> *Expr {
        var *a = &self._arms[arm as usize]
        if a->slots {
            var *s? = self._slot(arm, vd)
            return self.synth.deref(
                self._at,
                self.synth.use_of(unwrap!(s), self._at, Expr::ValueCategory::LValue),
                self._binder_type(vd),
            )
        }

        var rep = self._t->nodes[a->rep as usize]
        for var k: u32 = 0; k < rep.nbind; ++k {
            var b = self._t->binds[(rep.bind0 + k) as usize]
            if unwrap!(b.pat)->decl == vd {
                return self._occ(b.occ)
            }
        }

        kairo::std::ice_fail(
            "MatchLowering: a binder its representative path does not bind",
        )
    }

    /// The arm's binder declarations, in the mode each was written with.
    priv fn _arm_binders(self, arm: u32, @inout out: [*Stmt]) {
        var *a  = &self._arms[arm as usize]
        var rep = self._t->nodes[a->rep as usize]
        self._ro_written.clear()
        var ro = rep.nbind > 0 && self._arm_reads_only(arm)
        for var k: u32 = 0; k < rep.nbind; ++k {
            var b    = self._t->binds[(rep.bind0 + k) as usize]
            var *vd  = cast<VariableDecl>(unwrap!(unwrap!(b.pat)->decl))
            var *vt? = self._binder_type(vd)
            vd->init = self._binder_init(arm, vd)
            // `case const v`, and `case var v` of a type that cannot be
            // copied (PatternTyping::_type_binder), read in place. So is a
            // scalar `var v` the arm never writes, in an arm that cannot
            // write the scrutinee (_arm_reads_only): the read then happens
            // at each use. When the scrutinee is reached through a pointer
            // or a computed index, clang cannot prove that load safe to run
            // before the arm's branches, so `if c => v else => w` stays a
            // predicted branch instead of a select whose result waits on
            // `c`. A local scrutinee may still become a select, as a copy
            // does.
            // A `const v` of a type a copy costs nothing for keeps the value
            // it matched: read in place only in an arm that writes nothing,
            // or whose `&v` is a pointer to the payload itself, taken there or
            // by a call that keeps it.
            if b.pat->is_const
                && !ro
                && self._copies(vt)
                && !vd->address_kept
                && !binder_address_taken(self._cases->get(arm as usize), vd) {
                vd->type_   = self.sc->types->qualified(vt, QUAL_CONST)
                vd->storage = StorageClass::Var
            } else if b.pat->is_const || vd->borrows || (ro && self._reads_in_place(vd, vt)) {
                vd->type_ = self.sc->types->cxx_lref(
                    self.sc->types->qualified(vt, QUAL_CONST),
                )

                vd->storage = StorageClass::Var // the `const` is in the type; a keyword too would be `const const`.
            } else if vd->moves_payload {
                // MoveCheck::_take_payload: the binder names the payload in
                // the scrutinee the match owns, and each transfer of it
                // MoveCheck recorded moves out of it there, where MoveCheck
                // marks the scrutinee moved-from. A copy made at entry
                // would empty the payload before an earlier read of the
                // scrutinee in the arm.
                vd->type_ = self.sc->types->cxx_lref(vt)
            } else {
                vd->type_ = vt
            }

            out.push(DeclStmt::create(self.ctx, b.pat->range, vd))
        }
    }

    priv fn _copies(self, t: *Type?) -> bool {
        return binder_copies(&self.tu, self._ro_canon(t))
    }

    /// A `var` binder that _arm_binders may bind as `const T&`: a builtin
    /// scalar (no constructor, destructor or move to keep), not taking or
    /// borrowing its payload, and never assigned in the arm.
    priv fn _reads_in_place(self, vd: *VariableDecl, vt: *Type?) -> bool {
        if vd->moves_payload || vd->borrow_inst || !self._ro_scalar(vt) {
            return false
        }

        for var i: usize = 0; i < self._ro_written.size(); ++i {
            if self._ro_written[i] == vd {
                return false
            }
        }

        return true
    }

    /// No statement or expression of the arm can change the scrutinee's
    /// storage, so a binder read at its use sees what a copy made at entry
    /// would hold. Default deny: a call (but for _ro_call), closure, `&`, overloaded operator or
    /// conversion, any store but to a builtin scalar local, a local of any
    /// other type (its destructor runs user code), and every node kind not
    /// listed. A scalar local is an object of its own, never part of the
    /// scrutinee; the locals assigned are collected in _ro_written.
    priv fn _arm_reads_only(self, arm: u32) -> bool {
        var *mc = self._cases->get(arm as usize)
        if mc->body != &null {
            return self._ro_stmt(mc->body)
        }

        return self._ro_expr(mc->expression)
    }

    /// `c` calls the very function the match is in, with values that need no
    /// conversion, and that function only reads: a recursive walk of a tree.
    priv fn _ro_call(self, c: *CallExpr) -> bool {
        var *f? = self._fn
        if f == &null
            || !isa_and_present<NamedIdentExpr>(self.tu.strip_parens(c->callee))
            || representative(callee_decl(c)) != representative(f)
            || c->args.size() != f->params.size()
            || !self._ro_plain(c->type_) {
            return false
        }

        for var i: usize = 0; i < c->args.size(); ++i {
            var *p = f->params[i]
            var *a = c->args[i]
            if p->mode != ParamMode::Value
                || p->is_pack
                || !self._ro_plain(p->type_)
                || self._ro_canon(p->type_) != self._ro_canon(a->type_)
                || !self._ro_expr(a) {
                return false
            }
        }

        return self._fn_reads_only()
    }

    /// The whole body of the function being lowered reads only, by the same
    /// rule; a call of itself in it does when the rest does.
    priv fn _fn_reads_only(self) -> bool {
        if self._fn_reads == null {
            var *f = unwrap!(self._fn)
            self._fn_reads = true
            self._fn_reads = !f->is_generator
                && !f->is_async()
                && (f->body_block != &null || f->body_expr != &null)
                && self._ro_stmt(f->body_block)
                && self._ro_expr(f->body_expr)
        }

        return self._fn_reads ?? false
    }

    /// A value of `t` is a number, a `bool`, a `char` or a pointer: passing or
    /// returning one runs no code.
    priv fn _ro_plain(self, t: *Type?) -> bool {
        return self._ro_scalar(t) || isa_and_present<PointerType>(self._ro_canon(t))
    }

    /// A match whose arms only read, over patterns that run no operator.
    priv fn _ro_match(self, scrutinee: *Expr?, cases: *FrozenList<MatchCase>) -> bool {
        if !self._ro_expr(scrutinee) {
            return false
        }

        for var i: usize = 0; i < cases->size(); ++i {
            var *mc = cases->get(i)
            for var j: usize = 0; j < mc->patterns.size(); ++j {
                if !self._ro_pattern(mc->patterns[j]) {
                    return false
                }
            }

            if !self._ro_expr(mc->guard)
                || !self._ro_stmt(mc->body)
                || !self._ro_expr(mc->expression) {
                return false
            }
        }

        return true
    }

    priv fn _ro_pattern(self, p: *AstPattern) -> bool {
        match p->kind {
            case PatternKind::WildcardPattern {
                return true
            } case PatternKind::BindingPattern {
                var *b = cast<BindingPattern>(p)
                return b->is_const || self._ro_plain(p->type_)
            } case PatternKind::ConstructorPattern {
                var *c = cast<ConstructorPattern>(p)
                for var i: usize = 0; i < c->subpatterns.size(); ++i {
                    if !self._ro_pattern(c->subpatterns[i]) {
                        return false
                    }
                }

                return true
            } default {
                return false
            }
        }
    }

    /// What `t` means, unqualified: a written type (`var i: i32`) is a
    /// syntax node whose canonical link says what it names.
    priv fn _ro_canon(self, t: *Type?) -> *Type? {
        if t == &null {
            return &null
        }

        if t->canonical != &null {
            return canon_unqual(t->canonical)
        }

        return canon_unqual(t)
    }

    priv fn _ro_scalar(self, t: *Type?) -> bool {
        var *c? = self._ro_canon(t)
        return c != &null && isa<BuiltinType>(c)
    }

    priv fn _ro_stmt(self, s: *Stmt?) -> bool {
        if s == &null {
            return true
        }

        match s->kind {
            case StmtKind::CompoundStmt {
                var *c = cast<CompoundStmt>(s)
                for var i: usize = 0; i < c->body.size(); ++i {
                    if !self._ro_stmt(c->body[i]) {
                        return false
                    }
                }

                return true
            } case StmtKind::ExpressionStmt {
                return self._ro_expr(cast<ExpressionStmt>(s)->expr)
            } case StmtKind::DeclStmt {
                var *vd? = dyn_cast<VariableDecl>(cast<DeclStmt>(s)->decl)
                return vd != &null && self._ro_scalar(vd->type_) && self._ro_expr(vd->init)
            } case StmtKind::ConditionalStmt {
                var *c = cast<ConditionalStmt>(s)
                return !c->is_eval
                    && self._ro_expr(c->cond)
                    && self._ro_stmt(c->then_)
                    && self._ro_stmt(c->else_)
            } case StmtKind::WhileLoopStmt {
                var *w = cast<WhileLoopStmt>(s)
                return self._ro_expr(w->cond) && self._ro_stmt(w->body)
            } case StmtKind::LoopStmt {
                return self._ro_stmt(cast<LoopStmt>(s)->body)
            } case StmtKind::BreakStmt {
                return true
            } case StmtKind::ContinueStmt {
                return true
            } case StmtKind::MatchStmt {
                var *m = cast<MatchStmt>(s)
                return self._ro_match(m->scrutinee, &m->cases)
            } case StmtKind::ReturnStmt {
                var *v? = cast<ReturnStmt>(s)->value
                return v == &null || (self._ro_scalar(v->type_) && self._ro_expr(v))
            } default {
                return false
            }
        }
    }

    priv fn _ro_expr(self, e: *Expr?) -> bool {
        if e == &null {
            return true
        }

        match e->kind {
            case ExprKind::IntegerLiteralExpr {
                return true
            } case ExprKind::FloatingLiteralExpr {
                return true
            } case ExprKind::CharacterLiteralExpr {
                return true
            } case ExprKind::BooleanLiteralExpr {
                return true
            } case ExprKind::NullLiteralExpr {
                return true
            } case ExprKind::NamedIdentExpr {
                return true
            } case ExprKind::ParenExpr {
                return self._ro_expr(cast<ParenExpr>(e)->inner)
            } case ExprKind::ChainExpr {
                // Field reads only: any other step may run code.
                var *c = cast<ChainExpr>(e)
                for var i: usize = 0; i < c->steps.size(); ++i {
                    var *st = c->steps.get(i)
                    if (st->access_kind != ChainExpr::AccessKind::Dot
                        && st->access_kind != ChainExpr::AccessKind::Arrow)
                        || st->hop_conv != &null
                        || st->hop_type != &null
                        || st->resolved_decl == &null
                        || !isa_and_present<FieldDecl>(st->resolved_decl) {
                        return false
                    }
                }

                return self._ro_expr(c->base)
            } case ExprKind::UnaryOperatorExpr {
                var *u = cast<UnaryOperatorExpr>(e)
                if u->resolved_op != &null || u->op_token.kind == TokenKind::OpAmp {
                    return false
                }

                if u->op_token.kind == TokenKind::OpPlusPlus
                    || u->op_token.kind == TokenKind::OpMinusMinus {
                    return self._ro_local_write(u->operand)
                }

                return self._ro_expr(u->operand)
            } case ExprKind::BinaryOperatorExpr {
                var *b = cast<BinaryOperatorExpr>(e)
                return b->resolved_op == &null
                    && self._ro_scalar(e->type_)
                    && self._ro_expr(b->lhs)
                    && self._ro_expr(b->rhs)
            } case ExprKind::SubscriptExpr {
                // An element of a fixed array or a pointer: a library
                // container's subscript may insert, and so move, the storage
                // a scrutinee reference points into.
                var *s = cast<SubscriptExpr>(e)
                if s->resolved_op != &null || is_null_addr(s->base) {
                    return false
                }

                var *bt? = self._ro_canon(
                    peel_ref(self._ro_canon(s->base->type_)),
                )

                return bt != &null
                    && (isa<FixedArrayType>(bt) || isa<PointerType>(bt))
                    && self._ro_expr(s->base)
                    && self._ro_expr(s->index)
            } case ExprKind::TypeCastExpr {
                var *c = cast<TypeCastExpr>(e)
                return c->resolved_op == &null
                    && c->resolved_ctor == &null
                    && self._ro_scalar(e->type_)
                    && self._ro_expr(c->operand)
            } case ExprKind::IfExpr {
                var *f = cast<IfExpr>(e)
                if !self._ro_scalar(e->type_)
                    || !self._ro_expr(f->condition)
                    || !self._ro_expr(f->then_expr) {
                    return false
                }

                for var i: usize = 0; i < f->else_ifs.size(); ++i {
                    var ei = f->else_ifs[i]
                    if !self._ro_expr(ei.condition) || !self._ro_expr(ei.body) {
                        return false
                    }
                }

                return self._ro_expr(f->else_expr)
            } case ExprKind::MatchExpr {
                var *m = cast<MatchExpr>(e)
                return self._ro_plain(e->type_) && self._ro_match(m->scrutinee, &m->cases)
            } case ExprKind::CallExpr {
                return self._ro_call(cast<CallExpr>(e))
            } case ExprKind::AssignOperatorExpr {
                var *a = cast<AssignOperatorExpr>(e)
                return a->resolved_op == &null
                    && self._ro_local_write(a->lhs)
                    && self._ro_expr(a->rhs)
            } default {
                return false
            }
        }
    }

    /// `x` alone, a local of builtin scalar type: the one store an arm
    /// that reads its binders in place may make.
    priv fn _ro_local_write(self, lhs: *Expr) -> bool {
        var *ni? = dyn_cast_if_present<NamedIdentExpr>(
            self.tu.strip_parens(lhs),
        )

        if ni == &null {
            return false
        }

        var *vd? = dyn_cast_if_present<VariableDecl>(ni->resolved_decl)
        if vd == &null || !self._ro_scalar(vd->type_) {
            return false
        }

        self._ro_written.push(ni->resolved_decl)
        return true
    }

    /// The guard of `arm` can change nothing (_ro_expr).
    priv fn _guard_reads_only(self, arm: u32) -> bool {
        self._ro_written.clear()
        return self._ro_expr(self._cases->get(arm as usize)->guard)
    }

    /// The guard's own binders: `const T& x = <occurrence>`, or a copy where
    /// the guard may write the scrutinee (_copies, _declare_kept); never the
    /// arm's decls, which are declared in the arm block in their own mode.
    priv fn _guard_binders(self, arm: u32, @inout out: [*Stmt]) {
        var *a  = &self._arms[arm as usize]
        var rep = self._t->nodes[a->rep as usize]
        var ro  = rep.nbind > 0 && self._guard_reads_only(arm)
        for var k: u32 = 0; k < rep.nbind; ++k {
            var b   = self._t->binds[(rep.bind0 + k) as usize]
            var *vd = cast<VariableDecl>(unwrap!(unwrap!(b.pat)->decl))
            var *g = VariableDecl::create(
                self.ctx,
                b.pat->range,
                vd->name,
                StorageClass::Var,
            )

            var *vt?   = self._binder_type(vd)
            var *ct?   = self.sc->types->qualified(vt, QUAL_CONST)
            var *kept? = self._find_slot(&self._kept, arm, vd)
            if kept != &null {
                out.push(
                    self._expr_stmt(
                        self._assign(
                            self._binder_init(arm, vd),
                            self._matched(arm, vd),
                        ),
                    ),
                )
            }

            g->type_ = if (!ro && kept == &null && self._copies(vt)) => (ct)
                       else => self.sc->types->cxx_lref(ct)
            g->init = self._binder_init(arm, vd)
            out.push(DeclStmt::create(self.ctx, b.pat->range, g))
        }
    }

    /// Statement form: `{ binders; body }`.
    priv fn _arm_block(self, arm: u32) -> *CompoundStmt {
        var *mc          = self._cases->get(arm as usize)
        var out: [*Stmt]
        self._arm_binders(arm, &out)
        if mc->body != &null {
            for var i: usize = 0; i < unwrap!(mc->body)->body.size(); ++i {
                out.push(unwrap!(mc->body)->body[i])
            }
        } else if mc->expression != &null {
            out.push(self._expr_stmt(unwrap!(mc->expression)))
        }

        return self.synth.block(self._at, out)
    }

    /// Value form: the arm's value, `({ binders; (e); })` when it binds.
    priv fn _arm_value(self, arm: u32) -> *Expr {
        var *mc = self._cases->get(arm as usize)
        if mc->expression == &null {
            kairo::std::ice_fail(
                "MatchLowering: a value-form arm with no expression",
            )
        }

        var stmts: [*Stmt]
        self._arm_binders(arm, &stmts)
        var *e = self._moved_tail(arm, unwrap!(mc->expression))
        if stmts.size() == 0 {
            return e
        }

        stmts.push(self._expr_stmt(self._paren(e)))
        var lb = self.list_builder<*Stmt>()
        for var i: usize = 0; i < stmts.size(); ++i {
            lb.push(stmts[i])
        }

        return self.synth.stmt_expr(unwrap!(mc->expression), &lb, unwrap!(mc->expression)->type_)
    }

    /// `case .Error(var m) => m`: the binder copied the payload, so the
    /// value moves out of the binder instead of copying it again.
    priv fn _moved_tail(self, arm: u32, e: *Expr) -> *Expr {
        var *s? = dyn_cast_if_present<NamedIdentExpr>(self.tu.strip_parens(e))
        if s == &null {
            return e
        }

        var *a  = &self._arms[arm as usize]
        var rep = self._t->nodes[a->rep as usize]
        for var k: u32 = 0; k < rep.nbind; ++k {
            var b = self._t->binds[(rep.bind0 + k) as usize]
            if unwrap!(b.pat)->decl != s->resolved_decl || unwrap!(b.pat)->is_const {
                continue
            }

            // A borrowing binder holds no value of its own to move.
            if cast<VariableDecl>(unwrap!(unwrap!(b.pat)->decl))->borrows
                || cast<VariableDecl>(unwrap!(unwrap!(b.pat)->decl))->borrow_inst {
                return e
            }

            var *vt? = self._binder_type(cast<VariableDecl>(unwrap!(unwrap!(b.pat)->decl)))
            if !self._is_class(vt) {
                return e
            }

            return self.synth.rref(e->range, e, vt)
        }

        return e
    }

    /// # value form

    /// One leaf: the arm itself. One test between two leaves: a ternary.
    /// Null when neither applies.
    priv fn _short_value(self) -> *Expr? {
        var *t   = self._t
        var root = t->nodes[t->root as usize]
        if root.kind == DKind::Leaf {
            if self._arms[root.arm as usize].slots {
                return &null
            }

            return self._arm_value(root.arm)
        }

        var cond: *Expr? = null
        var yes:  i32    = -1
        var no:   i32    = -1
        if root.kind == DKind::Test {
            var e = t->edges[root.edge0 as usize]
            yes = (e.child as i32)
            no  = root.other
            if !(self._plain_leaf(yes) && self._plain_leaf(no)) {
                return &null
            }

            cond = self._cond(root.occ, e)
        } else if root.kind == DKind::Switch {
            if root.strings {
                return &null
            }

            if root.nedge == 2
                && root.other < 0
                && t->edges[root.edge0 as usize].kind == CtorKind::Bool {
                var e0 = t->edges[root.edge0 as usize]
                var e1 = t->edges[(root.edge0 + 1) as usize]
                yes = if (e0.lo == (1 as u64)) => (e0.child as i32) else => (e1.child as i32)
                no  = if (e0.lo == (1 as u64)) => (e1.child as i32) else => (e0.child as i32)
                if !(self._plain_leaf(yes) && self._plain_leaf(no)) {
                    return &null
                }

                cond = self._occ(root.occ)
            } else if root.nedge == 1 && root.other >= 0 {
                var e = t->edges[root.edge0 as usize]
                yes = (e.child as i32)
                no  = root.other
                if !(self._plain_leaf(yes) && self._plain_leaf(no)) {
                    return &null
                }

                cond = self._cond(root.occ, e)
            } else {
                return &null
            }
        } else {
            return &null
        }

        var ay = t->nodes[yes as usize].arm
        var an = t->nodes[no as usize].arm
        if ay == an {
            return &null
        }

        var *ie = IfExpr::create(
            self.ctx,
            self._at,
            unwrap!(cond),
            self._arm_value(ay),
            self._arm_value(an),
        )

        ie->type_          = self._ty
        ie->value_category = Expr::ValueCategory::RValue
        return ie
    }

    /// A Leaf whose arm reads its binders directly.
    priv fn _plain_leaf(self, i: i32) -> bool {
        if i < 0 {
            return false
        }

        var n = self._t->nodes[i as usize]
        return n.kind == DKind::Leaf && !self._arms[n.arm as usize].slots
    }

    /// `arm == 0 ? A0 : arm == 1 ? A1 : ... : AL` over the reached arms.
    priv fn _ternary(self) -> *Expr {
        var reached: [u32]
        for var k: usize = 0; k < self._arms.size(); ++k {
            if self._arms[k].reached {
                reached.push(k as u32)
            }
        }

        if reached.size() == 0 {
            kairo::std::ice_fail(
                "MatchLowering: a value-form match no arm of which is reached",
            )
        }

        if reached.size() == 1 {
            return self._arm_value(reached[0])
        }

        var *ie = IfExpr::create(
            self.ctx,
            self._at,
            self._is_arm(reached[0]),
            self._arm_value(reached[0]),
            self._arm_value(reached[reached.size() - 1]),
        )

        var elifs = self.list_builder<IfExpr::ElseIf>()
        for var i: usize = 1; i + 1 < reached.size(); ++i {
            var ei = IfExpr::ElseIf{}
            ei.condition = self._is_arm(reached[i])
            ei.body      = self._arm_value(reached[i])
            ei.range     = self._at
            elifs.push(ei)
        }

        elifs.freeze_into(&ie->else_ifs)
        ie->type_          = self._ty
        ie->value_category = Expr::ValueCategory::RValue
        return ie
    }

    priv fn _is_arm(self, k: u32) -> *Expr {
        return self._eq(
            self.synth.use_of(
                unwrap!(self._arm_ix),
                self._at,
                Expr::ValueCategory::LValue,
            ),
            self.synth.int_literal(self._at, k, BuiltinKind::U32),
        )
    }

    /// `({ pre; code; (value); })` as a block holding its one statement,
    /// the shape _lower returns.
    priv fn _wrap_value(self, const pre: [*Stmt], value: *Expr, code: *[*Stmt]?) -> *CompoundStmt {
        var lb = self.list_builder<*Stmt>()
        for var i: usize = 0; i < pre.size(); ++i {
            lb.push((pre)[i])
        }

        if code != &null {
            for var i: usize = 0;
            i < code->size();
            ++i {
                lb.push((*code)[i])
            }
        }

        lb.push(self._expr_stmt(self._paren(value)))
        var *body = CompoundStmt::create(self.ctx, self._at)
        lb.freeze_into(&body->body)
        var *se = StmtExpr::create(self.ctx, self._at, body)
        se->type_          = self._ty
        se->value_category = Expr::ValueCategory::RValue
        var one: [*Stmt]
        one.push(self._expr_stmt(se))
        return self.synth.block(self._at, one)
    }

    /// # nodes

    /// Node `i`'s code. Every path through it ends in a goto (or the
    /// noreturn policy call), so the order nodes are emitted in is free.
    priv fn _node(self, i: u32, out: *[*Stmt]) {
        var n = self._t->nodes[i as usize]
        match n.kind {
            case DKind::Fail {
                out->push(self._policy(false))
            } case DKind::Leaf {
                self._accept(n.arm, i, out)
            } case DKind::Guard {
                self._guard(i, out)
            } case DKind::Test {
                var e = self._t->edges[n.edge0 as usize]
                self._if_goto(self._cond(n.occ, e), e.child as i32, &*out)
                self._adt_ctx = e.kind == CtorKind::Variant
                    && self._holds_only_variants(self._enum_at(n.occ))
                out->push(self._jump(self._target(n.other)))
                self._adt_ctx = false
            } case DKind::Switch {
                self._switch(i, out)
            }
        }
    }

    /// Taking arm `arm` from node `i`: point the slots, then jump to the
    /// arm (statement form) or record it and jump to the join (value form).
    priv fn _accept(self, arm: u32, i: u32, out: *[*Stmt]) {
        self._set_slots(arm, i, &*out)
        if self._value {
            out->push(
                self._expr_stmt(
                    self._assign(
                        self.synth.use_of(
                            unwrap!(self._arm_ix),
                            self._at,
                            Expr::ValueCategory::LValue,
                        ),
                        self.synth.int_literal(self._at, arm, BuiltinKind::U32),
                    ),
                ),
            )

            out->push(self._jump(self._end))
            return
        }

        self._arms[arm as usize].used = true
        out->push(self._jump(self._arms[arm as usize].label))
    }

    /// A guard reached on one path is emitted where it is reached. One
    /// reached on several is a shared block (_shared_guards); each path
    /// points the slots, records which path it is, and jumps there.
    priv fn _guard(self, i: u32, out: *[*Stmt]) {
        var n  = self._t->nodes[i as usize]
        var *a = &self._arms[n.arm as usize]
        if a->guards.size() > 1 {
            self._set_slots(n.arm, i, &*out)
            var j: usize = 0
            while a->guards[j] != i {
                j += 1
            }

            out->push(
                self._expr_stmt(
                    self._assign(
                        self.synth.use_of(
                            unwrap!(self._cont),
                            self._at,
                            Expr::ValueCategory::LValue,
                        ),
                        self.synth.int_literal(
                            self._at,
                            j as u64,
                            BuiltinKind::U32,
                        ),
                    ),
                ),
            )

            out->push(self._jump(a->glabel))
            return
        }

        self._set_slots(n.arm, i, &*out)
        out->push(self._guard_block(n.arm))
        out->push(self._jump(self._target(n.other)))
    }

    /// `{ const T& x = ...; if (guard) { <accept> } }`
    priv fn _guard_block(self, arm: u32) -> *CompoundStmt {
        var *mc            = self._cases->get(arm as usize)
        var inner: [*Stmt]
        self._guard_binders(arm, &inner)
        var take: [*Stmt]
        if self._value {
            take.push(
                self._expr_stmt(
                    self._assign(
                        self.synth.use_of(
                            unwrap!(self._arm_ix),
                            self._at,
                            Expr::ValueCategory::LValue,
                        ),
                        self.synth.int_literal(self._at, arm, BuiltinKind::U32),
                    ),
                ),
            )

            take.push(self._jump(self._end))
        } else {
            self._arms[arm as usize].used = true
            take.push(self._jump(self._arms[arm as usize].label))
        }

        inner.push(
            ConditionalStmt::create(
                self.ctx,
                unwrap!(mc->guard)->range,
                mc->guard,
                self.synth.block(self._at, take),
                &null,
            ),
        )

        return self.synth.block(self._at, inner)
    }

    /// The blocks of guards reached on several paths: the guard once, then
    /// a dispatch on the continuation to the failing path's next node.
    priv fn _shared_guards(self, out: *[*Stmt]) {
        for var k: usize = 0; k < self._arms.size(); ++k {
            var *a = &self._arms[k]
            if a->guards.size() < 2 {
                continue
            }

            out->push(self._label_stmt(a->glabel))
            out->push(self._guard_block(k as u32))
            var cases: [DispatchCase]
            for var j: usize = 0; j + 1 < a->guards.size(); ++j {
                var c = DispatchCase{}
                c.lo = self.synth.int_literal(
                    self._at,
                    j as u64,
                    BuiltinKind::U32,
                )

                c.hi = &null
                c.target = self._target(
                    self._t->nodes[a->guards[j] as usize].other,
                )

                cases.push(c)
            }

            var last = self._t->nodes[a->guards[a->guards.size() - 1] as usize].other
            out->push(
                self._dispatch(
                    self.synth.use_of(
                        unwrap!(self._cont),
                        self._at,
                        Expr::ValueCategory::LValue,
                    ),
                    cases,
                    last,
                    false,
                ),
            )
        }

        self._drain(out) // their failures may reach nodes nothing else did.
    }

    /// Emit every queued node not yet emitted, each under its label. A
    /// node's code can queue more; the loop takes them too.
    priv fn _drain(self, out: *[*Stmt]) {
        while self._qi < self._queue.size() {
            var k = self._queue[self._qi]
            self._qi += 1
            out->push(self._label_stmt(self._labels[k as usize]))
            self._node(k, out)
        }
    }

    /// # switches

    priv fn _switch(self, i: u32, out: *[*Stmt]) {
        var n = self._t->nodes[i as usize]
        if n.strings {
            self._switch_strings(n, out)
            return
        }

        var d = self.ps.domain_of(self._occ_type(n.occ))

        if d.kind == DomainKind::Bool {
            var yes = n.other
            var no  = n.other
            for var k: u32 = 0; k < n.nedge; ++k {
                var e = self._t->edges[(n.edge0 + k) as usize]
                if e.lo == (1 as u64) {
                    yes = (e.child as i32)
                } else {
                    no = (e.child as i32)
                }
            }

            self._if_goto(self._occ(n.occ), yes, &*out)
            out->push(self._jump(self._target(no)))
            return
        }

        var value: *Expr? = null
        if d.kind == DomainKind::ClosedEnum {
            value = self._enum_value(n.occ, unwrap!(d.en))
            if value == &null {
                self._chain(n, out)
                return
            }
        } else if d.kind == DomainKind::Int {
            value = self._occ(n.occ)
        } else {
            kairo::std::ice_fail(
                "MatchLowering: a switch over a domain PatternCompilation never switches on",
            )
        }

        var cases: [DispatchCase]
        var count                 = n.nedge
        var other                 = n.other
        // A complete integer switch has no default of its own: the last
        // edge takes it. A complete enum's default is UnmatchedPolicy.
        if other < 0 && d.kind == DomainKind::Int && count > 0 {
            other = (self._t->edges[(n.edge0 + count - 1) as usize].child as i32)
            count = count - 1
        }

        for var k: u32 = 0; k < count; ++k {
            var e = self._t->edges[(n.edge0 + k) as usize]
            var c = DispatchCase{}
            c.target = self._target(e.child as i32)
            if d.kind == DomainKind::ClosedEnum {
                c.lo = self._enum_case(unwrap!(d.en), e.index, self._occ_type(n.occ))
                c.hi = &null
            } else {
                var *t? = self._occ_type(n.occ)
                c.lo = self._int_value(d, e.lo, t)
                c.hi = if (e.lo == e.hi) => (&null) else => self._int_value(d, e.hi, t)
            }

            cases.push(c)
        }

        out->push(
            self._dispatch(
                value,
                cases,
                other,
                d.kind == DomainKind::ClosedEnum && self._holds_only_variants(d.en),
            ),
        )
    }

    /// An ADT with no tag to switch on (niche-filled; EnumLayoutQuery): an
    /// `if` per variant, from variant_test, in edge order. When nothing but
    /// the policy follows the last edge, the last edge is taken untested:
    /// it is the only variant left, which is the switch's unreachable
    /// default spelled as control flow.
    priv fn _chain(self, n: DNode, out: *[*Stmt]) {
        var count    = n.nedge
        var other    = n.other
        var open_end = other < 0 || self._t->nodes[other as usize].kind == DKind::Fail
        var *en?     = self._enum_at(n.occ)
        for var k: u32 = 0; k < count; ++k {
            var e = self._t->edges[(n.edge0 + k) as usize]
            if k + 1 == count
                && open_end
                && self.sc->opts.adt_unmatched == UnmatchedPolicy::Unreachable {
                out->push(self._jump(self._target(e.child as i32)))
                return
            }

            self._if_goto(
                self.layout.variant_test(
                    self._at,
                    self._occ(n.occ),
                    unwrap!(en),
                    e.index,
                ),
                e.child as i32,
                &*out,
            )
        }

        if open_end {
            out->push(self._policy(true))
            return
        }

        out->push(self._jump(self._target(other)))
    }

    /// The switch operand for an enum: the value itself, or for an ADT the
    /// word its layout dispatches on (EnumLayoutQuery::tag_word); null for
    /// an ADT with no tag (_chain).
    priv fn _enum_value(self, occ: u32, en: *EnumDecl) -> *Expr? {
        if !en->is_adt {
            return self._occ(occ)
        }

        return self.layout.tag_word(self._at, self._occ(occ), en)
    }

    /// A case value: the enumerator, or for an ADT the variant's stored
    /// discriminant (EnumLayoutQuery::tag_case).
    priv fn _enum_case(self, en: *EnumDecl, index: u32, ty: *Type?) -> *Expr {
        if en->is_adt {
            return self.layout.tag_case(self._at, ty, en, index)
        }

        return self._decl_ref(en->variants[index as usize], ty)
    }

    /// Strings: `switch (s.len)` into one bucket per length, each a run of
    /// `memcmp`s; whatever no bucket takes goes to the default.
    priv fn _switch_strings(self, n: DNode, out: *[*Stmt]) {
        // Each edge's text, decoded once: edge k's is texts[k].
        var texts: [[u8]]
        for var k: u32 = 0; k < n.nedge; ++k {
            var b: [u8]
            pattern_string_bytes(
                self.sc,
                self._t->edges[(n.edge0 + k) as usize].pat,
                &b,
            )

            texts.push(b)
        }

        var lens:   [usize]
        var bucket: [Token]
        for var k: u32 = 0; k < n.nedge; ++k {
            var *b   = &texts[k as usize]
            var seen = false
            for var j: usize = 0; j < lens.size(); ++j {
                if lens[j] == b->size() {
                    seen = true
                    break
                }
            }

            if !seen {
                lens.push(b->size())
                bucket.push(
                    self._name(
                        LowerTargets::match_node(
                            self._n,
                            self._t->nodes.size() + self._buckets,
                        ),
                    ),
                )

                self._buckets += 1
            }
        }

        var cases: [DispatchCase]
        for var j: usize = 0; j < lens.size(); ++j {
            var c = DispatchCase{}
            c.lo = self.synth.int_literal(
                self._at,
                lens[j] as u64,
                BuiltinKind::USize,
            )

            c.hi     = &null
            c.target = bucket[j]
            if lens[j] == 0 {
                // Length alone settles the empty string: no bucket, no memcmp.
                for var k: u32 = 0; k < n.nedge; ++k {
                    if texts[k as usize].size() == 0 {
                        c.target = self._target(
                            self._t->edges[(n.edge0 + k) as usize].child as i32,
                        )

                        break
                    }
                }
            }

            cases.push(c)
        }

        out->push(
            self._dispatch(
                self._string_call(
                    n.occ,
                    LangMembers::string_size(self.sc->well_known->two_word()),
                    self._usize(),
                ),
                cases,
                n.other,
                false,
            ),
        )

        for var j: usize = 0; j < lens.size(); ++j {
            if lens[j] == 0 {
                continue
            }

            out->push(self._label_stmt(bucket[j]))
            for var k: u32 = 0; k < n.nedge; ++k {
                if texts[k as usize].size() != lens[j] {
                    continue
                }

                self._if_goto(
                    self._memcmp_eq(n.occ, &texts[k as usize]),
                    self._t->edges[(n.edge0 + k) as usize].child as i32,
                    &*out,
                )
            }

            out->push(self._jump(self._target(n.other)))
        }
    }

    /// # tests

    /// The condition under which the value at `occ` takes edge `e`.
    priv fn _cond(self, occ: u32, e: DEdge) -> *Expr? {
        match e.kind {
            case CtorKind::Bool {
                if e.lo == (1 as u64) {
                    return self._occ(occ)
                }

                return self.synth.logical_not(self._at, self._occ(occ))
            } case CtorKind::Int {
                var d   = self.ps.domain_of(self._occ_type(occ))
                var *t? = self._occ_type(occ)
                if e.lo == e.hi {
                    return self._eq(self._occ(occ), self._int_value(d, e.lo, t))
                }

                var c: *Expr? = null
                if e.lo > (0 as u64) {
                    c = self.synth.bool_binary(
                        self._at,
                        self._occ(occ),
                        self._int_value(d, e.lo, t),
                        TokenKind::OpGreaterEqual,
                    )
                }

                if e.hi < d.max_key {
                    c = self._and(
                        c,
                        self.synth.bool_binary(
                            self._at,
                            self._occ(occ),
                            self._int_value(d, e.hi, t),
                            TokenKind::OpLessEqual,
                        ),
                    )
                }

                if c == &null {
                    return self.synth.bool_literal(self._at, true)
                }

                return c
            } case CtorKind::Variant {
                var *en? = self._enum_at(occ)
                if unwrap!(en)->is_adt {
                    return self.layout.variant_test(
                        self._at,
                        self._occ(occ),
                        unwrap!(en),
                        e.index,
                    )
                }

                return self._eq(
                    self._enum_value(occ, unwrap!(en)),
                    self._enum_case(unwrap!(en), e.index, self._occ_type(occ)),
                )
            } case CtorKind::Opaque {
                return self._opaque_cond(occ, unwrap!(e.pat))
            } default {
                0
            }
        }

        kairo::std::ice_fail(
            "MatchLowering: a test on a constructor with no test (tuple or record)",
        )
    }

    /// An opaque head's test, read off the pattern. Its operands are
    /// literals and constant names (X: SC126E for range bounds), leaves no
    /// later pass rewrites, so reading them on more than one path is safe.
    priv fn _opaque_cond(self, occ: u32, p: *AstPattern) -> *Expr {
        var *t? = self._occ_type(occ)
        if t != &null && self.tu.is_string(t) {
            var b: [u8]
            if !pattern_string_bytes(self.sc, p, &b) {
                kairo::std::ice_fail(
                    "MatchLowering: a string head with no bytes; PatternCompilation gate failure",
                )
            }

            var *len = self._eq(
                self._string_call(
                    occ,
                    LangMembers::string_size(self.sc->well_known->two_word()),
                    self._usize(),
                ),
                self.synth.int_literal(
                    self._at,
                    b.size() as u64,
                    BuiltinKind::USize,
                ),
            )

            if b.size() == 0 {
                return len
            }

            return self._and(len, self._memcmp_eq(occ, &b))
        }

        var it = self.sc->pattern_eqs.find(p as usize as u64)
        if it != self.sc->pattern_eqs.end() {
            return self._eq_test(occ, p, cast<BinaryOperatorExpr>(it->second))
        }

        match p->kind {
            case PatternKind::LiteralPattern {
                return self._eq(self._occ(occ), cast<LiteralPattern>(p)->value)
            } case PatternKind::RangePattern {
                var *r        = cast<RangePattern>(p)
                var c: *Expr? = null
                if r->lo != &null {
                    c = self.synth.bool_binary(
                        self._at,
                        self._occ(occ),
                        r->lo,
                        TokenKind::OpGreaterEqual,
                    )
                }

                if r->hi != &null {
                    var k = if (r->is_inclusive) => (TokenKind::OpLessEqual)
                            else => TokenKind::OpLess
                    c = self._and(
                        c,
                        self.synth.bool_binary(
                            self._at,
                            self._occ(occ),
                            r->hi,
                            k,
                        ),
                    )
                }

                if c == &null {
                    return self.synth.bool_literal(self._at, true)
                }

                return c
            } case PatternKind::ConstructorPattern {
                return self._eq(
                    self._occ(occ),
                    self._decl_ref(p->resolved_decl, t),
                )
            } case PatternKind::UnresolvedConstructorPattern {
                return self._eq(
                    self._occ(occ),
                    self._decl_ref(p->resolved_decl, t),
                )
            } default {
                0
            }
        }

        kairo::std::ice_fail(
            "MatchLowering: an opaque pattern kind with no test",
        )
    }

    /// A literal or constant head on a record column: the `==` X typed for
    /// it (PatternTyping::_type_eq_test), rebuilt over this occurrence and
    /// lowered the way OperatorLowering would have, which has already run.
    /// The user `op ==` (or the `op <=>` it derives from) is the call; a
    /// plain enum's builtin `==` stays an operator node. Fresh operands on
    /// every call: a test rendered on two paths is two trees.
    priv fn _eq_test(self, occ: u32, p: *AstPattern, typed: *BinaryOperatorExpr) -> *Expr {
        var rhs: *Expr? = null
        if p->kind == PatternKind::LiteralPattern {
            rhs = cast<LiteralPattern>(p)->value
        } else {
            rhs = self._decl_ref(
                p->resolved_decl,
                if (typed->rhs->type_ != &null) => (typed->rhs->type_) else => self._occ_type(occ),
            )
        }

        var *b = BinaryOperatorExpr::create(
            self.ctx,
            self._at,
            self._occ(occ),
            rhs,
            typed->op_token,
        )

        b->type_          = typed->type_
        b->value_category = Expr::ValueCategory::RValue
        b->adopt_operator(typed)
        if b->resolved_op == &null && !b->tag_eq {
            return b
        }

        return self.ops.lower_one(b)
    }

    /// `__builtin_memcmp(s.data(), "<bytes>", n) == 0`.
    priv fn _memcmp_eq(self, occ: u32, bytes: *[u8]) -> *Expr {
        var *f = self._builtin(LowerTargets::clang_memcmp())
        var *pu8? = self.sc->types->pointer(
            self.sc->types->qualified(
                self.sc->builtin(BuiltinKind::U8),
                QUAL_CONST,
            ),
        )

        var args = self.list_builder<*Expr>()
        args.push(
            self._string_call(
                occ,
                LangMembers::string_data(self.sc->well_known->two_word()),
                pu8,
            ),
        )

        args.push(self.synth.bytes_literal(self._at, bytes, pu8))
        args.push(
            self.synth.int_literal(
                self._at,
                bytes->size() as u64,
                BuiltinKind::USize,
            ),
        )

        var *call = self._call(f, &args)
        return self._eq(
            call,
            self.synth.int_literal(self._at, 0, BuiltinKind::I32),
        )
    }

    /// `s.name()`, a no-argument string accessor.
    priv fn _string_call(self, occ: u32, const name: string, ty: *Type?) -> *Expr {
        var none = self.list_builder<*Expr>()
        return self.synth.member_call(
            self._at,
            self._occ(occ),
            self._lang_member(WellKnownType::String, name),
            &none,
            ty,
        )
    }

    /// Key `key` of `d` as a literal of type `t`: the bias undone, a
    /// negative value as `(-mag)`, and i64's minimum as `(-(2^63 - 1) - 1)`,
    /// since `2^63` has no signed 64-bit literal.
    priv fn _int_value(self, d: Domain, key: u64, t: *Type?) -> *Expr {
        var kind = self._builtin_kind(t)
        if !d.signed_ {
            return self.synth.int_literal(self._at, key, kind)
        }

        var bias = (1 as u64) << ((d.bits - 1) as u64)
        if key >= bias {
            return self.synth.int_literal(self._at, key - bias, kind)
        }

        var mag = bias - key
        if d.bits == 64 && mag == bias {
            var *adjacent = self._neg(
                self.synth.int_literal(self._at, bias - (1 as u64), kind),
                t,
            )

            return self._arith(
                adjacent,
                self.synth.int_literal(self._at, 1, kind),
                TokenKind::OpMinus,
                t,
            )
        }

        return self._neg(self.synth.int_literal(self._at, mag, kind), t)
    }

    priv fn _builtin_kind(self, t: *Type?) -> BuiltinKind {
        var *b? = dyn_cast_if_present<BuiltinType>(
            canon_unqual(self.tu.as_value(t)),
        )

        if b == &null {
            kairo::std::ice_fail(
                "MatchLowering: an integer column whose type is not a builtin integer",
            )
        }

        return b->builtin
    }

    /// # occurrences

    /// The value at occurrence `o`, a fresh tree on every call: a node has
    /// one parent. `place`: the field itself, not the local that holds an
    /// atomic one's value.
    priv fn _occ(self, o: u32, place: bool = false) -> *Expr {
        var *local? = self._locals[o as usize]
        if local != &null && !place {
            var *has? = self._filled[o as usize]
            if has != &null {
                return self._filled_local(o, local, has)
            }

            var *use = self.synth.use_of(
                local,
                self._at,
                Expr::ValueCategory::LValue,
            )

            use->type_ = canon_unqual(peel_ref(local->type_))
            return use
        }

        var d = self._t->occs[o as usize]
        match d.kind {
            case OccKind::Field {
                return self.synth.field_of(
                    self._at,
                    self._occ(d.parent as u32),
                    d.field,
                    self._occ_type(o, place),
                )
            } case OccKind::Payload {
                return self.layout.field_ref(
                    self._at,
                    self._occ(d.parent as u32),
                    self._enum_at(d.parent as u32),
                    d.index,
                    d.field,
                    self._occ_type(o, place),
                )
            } default {
                0
            }
        }

        kairo::std::ice_fail(
            "MatchLowering: an occurrence with no C++ path; _renderable gate failure",
        )
    }

    priv fn _occ_type(self, o: u32, place: bool = false) -> *Type? {
        var d   = self._t->occs[o as usize]
        var *t? = d.type_
        if t == &null && d.field != &null {
            t = d.field->type_
        }

        return if (!place && LowerSynth::atomic_type(t)) => (canon_unqual(peel_ref(t))) else => t
    }

    /// # jumps

    /// The label a jump to node `i` lands on: the fail block, an arm
    /// (statement form, a leaf with nothing to do first), or the node's own
    /// label, queueing the node.
    priv fn _target(self, i: i32) -> Token {
        if i < 0 {
            kairo::std::ice_fail("MatchLowering: a jump to no node")
        }

        var n = self._t->nodes[i as usize]
        if n.kind == DKind::Fail {
            self._fail_used = true
            if !self._adt_ctx {
                self._fail_general = true
            }

            return self._fail
        }

        if n.kind == DKind::Leaf && !self._value && !self._arms[n.arm as usize].slots {
            self._arms[n.arm as usize].used = true
            return self._arms[n.arm as usize].label
        }

        if self._queued[i as usize] == 0 {
            self._queued[i as usize] = 1
            self._queue.push(i as u32)
        }

        return self._labels[i as usize]
    }

    /// `if (c) { goto <child>; }`
    priv fn _if_goto(self, c: *Expr?, child: i32, @inout out: [*Stmt]) {
        var take: [*Stmt]
        take.push(self._jump(self._target(child)))
        out.push(
            ConditionalStmt::create(
                self.ctx,
                self._at,
                c,
                self.synth.block(self._at, take),
                &null,
            ),
        )
    }

    /// `switch (v) { case ...: goto ...; default: goto <other>; }`; a
    /// negative `other`, or one that is a Fail node, puts UnmatchedPolicy
    /// in the default itself: the ADT one when `adt`, the switch being
    /// over a tag (_policy).
    priv fn _dispatch(self,
                      value:       *Expr,
                      const cases: [DispatchCase],
                      other:       i32,
                      adt:         bool) -> *Stmt {
        var *s = SwitchDispatchStmt::create(self.ctx, self._at, value)
        var lb = self.list_builder<DispatchCase>()
        for var i: usize = 0; i < cases.size(); ++i {
            lb.push((cases)[i])
        }

        lb.freeze_into(&s->cases)
        if other < 0 || self._t->nodes[other as usize].kind == DKind::Fail {
            s->default_stmt = self._policy(adt)
        } else {
            s->default_target = self._target(other)
        }

        return s
    }

    /// `__builtin_trap();` or `__builtin_unreachable();`, by UnmatchedPolicy:
    /// for an ADT's tag or a closed plain enum (`adt`, _holds_only_variants)
    /// the policy that defaults to unreachable, for anything else the one
    /// that follows -O. Sema proved the match covers every variant, and no
    /// value of the enum holds another, so the trap only kept a range check
    /// in front of every table load
    /// (CodeGenOptions::adt_tag_policy; --hardening=enum-tags restores it).
    priv fn _policy(self, adt: bool) -> *Stmt {
        var pol = if (adt) => (self.sc->opts.adt_unmatched) else => self.sc->opts.unmatched
        var name = if (pol == UnmatchedPolicy::Unreachable) => (LowerTargets::clang_unreachable())
                   else => LowerTargets::clang_trap()
        var none = self.list_builder<*Expr>()
        var *c   = self._call(self._builtin(name), &none)
        cast<CallExpr>(c)->crash = CrashCause::Unmatched
        return self._expr_stmt(c)
    }

    priv fn _builtin(self, const name: string) -> *FunctionDecl {
        if self.sc->builtins == &null {
            kairo::std::ice_fail(
                "MatchLowering: no builtin importer; the driver must initialize BuiltinImport before sema",
            )
        }

        var e = unwrap!(self.sc->builtins)->resolve(name)
        if e.decl == &null {
            kairo::std::ice_fail(
                f"MatchLowering: '{name}' did not resolve as a clang builtin: {e.why}",
            )
        }

        return e.decl
    }

    priv fn _call(self, f: *FunctionDecl, @inout args: ListBuilder<*Expr>) -> *Expr {
        var *callee = NamedIdentExpr::create(
            self.ctx,
            self._at,
            self.synth.ident(self._at, self.tu.decl_name(f)),
        )

        callee->resolved_decl = f
        var *c = CallExpr::create(self.ctx, self._at, callee)
        args.freeze_into(&c->args)
        c->type_          = f->return_type
        c->value_category = Expr::ValueCategory::RValue
        return c
    }

    /// # lang-item members (IterLowering::_lang_member)

    priv fn _lang_member(self, k: WellKnownType, const name: string) -> *Decl {
        var *m? = self.tu.lang_member(k, name)
        if m == &null {
            kairo::std::ice_fail(
                f"MatchLowering: '{to_string(k)}' is unbound or has no member '{name}'; Lib/builtin and the lowering disagree",
            )
        }

        return m
    }

    /// # minting

    priv fn _name(self, const s: string) -> Token {
        return self.synth.ident(self._at, s)
    }

    priv fn _u32(self) -> *Type? {
        return self.sc->builtin(BuiltinKind::U32)
    }

    priv fn _usize(self) -> *Type? {
        return self.sc->builtin(BuiltinKind::USize)
    }

    priv fn _bool(self) -> *Type? {
        return self.sc->builtin(BuiltinKind::Bool)
    }

    priv fn _label_stmt(self, t: Token) -> *Stmt {
        return LabelIntrinsicStmt::create(self.ctx, self._at, t)
    }

    priv fn _jump(self, t: Token) -> *Stmt {
        return JumpIntrinsicStmt::create(self.ctx, self._at, t)
    }

    priv fn _expr_stmt(self, e: *Expr) -> *Stmt {
        return ExpressionStmt::create(self.ctx, e->range, e)
    }

    priv fn _paren(self, e: *Expr) -> *Expr {
        var *p = ParenExpr::create(self.ctx, e->range, e)
        p->type_          = e->type_
        p->value_category = e->value_category
        return p
    }

    /// A name for an enumerator or a constant, spelled by EmitIR from the decl.
    priv fn _decl_ref(self, d: *Decl?, ty: *Type?) -> *Expr {
        var *r = NamedIdentExpr::create(
            self.ctx,
            self._at,
            self.synth.ident(self._at, self.tu.decl_name(d)),
        )

        r->resolved_decl  = d
        r->type_          = ty
        r->value_category = Expr::ValueCategory::RValue
        return r
    }

    priv fn _eq(self, l: *Expr?, r: *Expr) -> *Expr {
        return self.synth.bool_binary(self._at, unwrap!(l), r, TokenKind::OpEqualEqual)
    }

    /// `l && r`; a null `l` is `r`.
    priv fn _and(self, l: *Expr?, r: *Expr) -> *Expr {
        if l == &null {
            return r
        }

        return self.synth.bool_binary(self._at, l, r, TokenKind::OpAmpAmp)
    }

    priv fn _neg(self, e: *Expr, t: *Type?) -> *Expr {
        var *u = UnaryOperatorExpr::create(
            self.ctx,
            self._at,
            e,
            self.synth.punct(self._at, TokenKind::OpMinus),
            UnaryOperatorExpr::Fix::Prefix,
        )

        u->type_          = t
        u->value_category = Expr::ValueCategory::RValue
        return u
    }

    priv fn _arith(self, l: *Expr, r: *Expr, k: TokenKind, t: *Type?) -> *Expr {
        var *b = BinaryOperatorExpr::create(
            self.ctx,
            self._at,
            l,
            r,
            self.synth.punct(self._at, k),
        )

        b->type_          = t
        b->value_category = Expr::ValueCategory::RValue
        return b
    }

    priv fn _assign(self, l: *Expr, r: *Expr) -> *Expr {
        var *a = AssignOperatorExpr::create(
            self.ctx,
            self._at,
            l,
            r,
            self.synth.punct(self._at, TokenKind::OpEqual),
        )

        a->type_          = l->type_
        a->value_category = Expr::ValueCategory::LValue
        return a
    }
}
