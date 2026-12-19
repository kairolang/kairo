/// --- The Kairo Project ---------------------------- Sema/Lower/Iter.k --- ///
///
/// `for x in xs` becomes a plain loop over a once-evaluated iterable.
///
///   \detail
///     X classified the iterable (`RangedForStmt::iter_kind`), recorded its
///     element type (`iter_elem`) and, for a user `op in`, the operator it
///     selected (`iter_op`). This pass decides nothing: it renders one shape
///     per kind, a block holding the hidden locals and a `while` whose body
///     opens with the binder.
///
///       a..b    { T lo = a; T hi = b; T i = lo;
///                 while (i < hi) { T x = i; ++i; BODY } }
///
///       a..=b   { T lo = a; T hi = b; T i = lo; bool more = (lo <= hi);
///                 while (more) { T x = i; more = (i != hi); if (more) { ++i } BODY } }
///
///       a..b, a..=b, a Range value, over a Step type that is not an integer:
///               { T it = a; T end = b; bool more = true;
///                 while (more) { more = !(it == end);
///                                if (more || inclusive) { T x = it; if (more) { ++it } BODY } } }
///
///       [T; N]  { usize n = N; usize k = 0;
///                 while (k < n) { T x = arr[k]; ++k; BODY } }
///
///       [T;]    { Slice<T> s = xs; T* p = s.data; usize n = s.len; usize k = 0;
///                 while (k < n) { T x = p[k]; ++k; BODY } }
///
///       op in   { Yield<T> it = xs.__kairo_iter();
///                 while (it.next()) { T x = *it.current(); BODY } }
///
///       C++     { R* rng = &xs; B it = (*rng).begin(); E end = (*rng).end();
///                 while (it != end) { T x = *it; ++it; BODY } }
///               ([stmt.ranged]; `begin(*rng)` / `end(*rng)` when ADL found
///               free ones). X resolved both calls and typed the three
///               operations; this pass places them, lowering the operators
///               itself: they enter the tree after OperatorLowering ran.
///
///     Every loop advances BEFORE the body, so `continue`, which jumps to the
///     loop test, needs no step clause. The inclusive range never computes a
///     value past `hi`, so `lo..=T::MAX` cannot overflow; the exclusive one
///     only increments while `i < hi`.
///
///   \par Evaluation and lifetime
///     The iterable is evaluated once. An array lvalue that is pure is indexed
///     in place (re-reading a pure path changes nothing); an impure one is
///     reached through a pointer bound once; an array prvalue (a list literal)
///     is bound to a local, and a field of a temporary is read in it (_held).
///     A Slice is copied: it is a view, the copy is two
///     words, and the copy drops a `const` the binding may carry. A prvalue
///     receiver of `op in` is bound to a local first: the generator holds its
///     address for the whole loop. A C++ range is reached through its
///     address when it is an lvalue, keeping its cv so `begin()` is the one
///     X chose, and is bound to a local when it is a prvalue (C++'s
///     `auto&& __range`, which extends a temporary to the end of the loop).
///
///     Every temporary the header creates lives until the loop ends: the
///     receiver of the iterated call, its arguments, and what those are built
///     from. A generator borrows its receiver and its `const` parameters for
///     the whole loop, so `for l in make().lines()` and `for p in s.split(';')`
///     read them on every `resume`. The hidden local that takes a header
///     expression is marked (VariableDecl::header_scope) unless the
///     expression is a pure path, and SequenceLowering binds each temporary
///     of a marked initializer to a local of the loop's block, declared
///     ahead of it (SequenceLowering::_lift_header).
///
///   \par Binders
///     One binder. Plain `x` is a copy of the element, except over a
///     generator value (a call of a `-> yield T` function, a `Yield<T>`):
///     the generator gives each value up when it is resumed, so a MOVE
///     value is moved into `x` (_given). A binder that borrows
///     (VariableDecl::borrows: `const x`, or a plain `x` whose type cannot
///     be copied) is `const T& x = element`, and one whose mode the instance
///     decides (VariableDecl::borrow_inst) is declared through
///     LowerTargets::binder_type by EmitIR. `*x` is the element's address,
///     except over a range, where it is the address of a per-iteration copy:
///     the counter itself is not the user's to write. `_` binds nothing.
///
///   \par Labels
///     A labeled loop keeps its label on the minted `while`:
///     `{ locals; label: while ... }`.
///
///   \par Not lowered here
///     Vector, set, map and string that declare no `op in (self)` (a
///     declared one makes the loop IterKind::User, above) ICE naming what
///     they wait on; FeatureGateCheck (SC116E) rejects them first, so the ICE is an invariant. An iterable only the instance can type (iter_kind None, no type) is
///     refused by FeatureGateCheck (SC116E) first. An imported C++ instance over the
///     generic's parameter (cxx_dependent) is not lowered: EmitIR spells C++'s
///     own range-for.
///
///   Phase: LOWER, after CallLowering and before ExtensionLowering: a user
///   `op in` declared in an extension is called here through a chain, and
///   ExtensionLowering turns that into the free call. Before
///   ListLiteralLowering: an array literal bound here is rendered there.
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

import AST::Context::DeclContext::DeclContext
import AST::Context::InstantiationRegistry::InstanceEntry
import AST::Context::SymbolTable::DeclName
import AST::DeclFacts::peel_ref
import AST::ExprFacts::runtime_array_of
import AST::Kind::StmtKind::to_string
import AST::Kind::TypeKind::to_string
import AST::LangItems::{
    LangMembers,
    LowerTargets,
    WellKnownType,
    to_string,
}
import AST::Mixin::Annotation::VisibilityKind
import AST::Node::Base::{
    Decl,
    Expr,
    Stmt,
    Type,
}
import AST::Node::CanonicalNodes::{
    BuiltinKind,
    BuiltinType,
    QUAL_CONST,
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
    FnModifier,
    FunctionDecl,
    ParamDecl,
    StorageClass,
    VariableDecl,
}
import AST::Node::Expressions::{
    AssignOperatorExpr,
    BinaryOperatorExpr,
    CallExpr,
    CastMode,
    ClosureExpr,
    IfExpr,
    ListLiteralExpr,
    ParenExpr,
    RangeExpr,
    SubscriptExpr,
    TypeCastExpr,
    UnaryOperatorExpr,
}
import AST::Node::PrimaryExpressions::{
    ChainExpr,
    NamedIdentExpr,
}
import AST::Node::Program::TopLevelItem
import AST::Node::Statements::{
    Binding,
    BindingShorthand,
    CompoundStmt,
    ConditionalStmt,
    DeclStmt,
    ExpressionStmt,
    IterKind,
    IterYield,
    LabeledStmt,
    RangedForStmt,
    WhileLoopStmt,
    YieldStmt,
}
import AST::Node::Types::{
    CXXLValueRefType,
    CXXRValueRefType,
    FixedArrayType,
    PointerType,
}
import AST::Visitor::ASTWriter::{
    ASTWriter,
    ListBuilder,
}
import AST::Visitor::RecursiveASTVisitor::RecursiveASTVisitor
import Location::SourceRange::SourceRange
import Sema::Check::ClassLifecycle::moves_on_pass
import Sema::Check::ConstEval::ConstEval
import Sema::Lower::LowerStep::LowerStep
import Sema::Lower::LowerSynth::LowerSynth
import Sema::Lower::Operator::OperatorLowering
import Sema::Resolve::NameLookup::NameLookup
import Sema::SemaContext::{
    SemaContext,
    SemaPhase,
}
import Sema::Type::TypeUtil::TypeUtil
import Support::NullAddr::is_null_addr
import Token::TokenKind::TokenKind

/// The shifts in a range loop's body whose count is the loop's binder, and
/// whether the body could change the binder (SHIFT spec §4): an assignment
/// or `++`/`--` to it, its address (`&x`, an `inout` marker), or a closure
/// naming it. The binder is a per-iteration copy and may be writable, so a
/// write anywhere voids the range fact for every shift.
pub class ShiftBinderScan derives RecursiveASTVisitor<ShiftBinderScan> {
    pub var  binder:    *Decl?                = null
    pub var  written:   bool                  = false
    pub var  shifts:    [*BinaryOperatorExpr]
    pub var  assigns:   [*AssignOperatorExpr]
    priv var _closures: u32                   = 0

    fn ShiftBinderScan(self) { }

    /// `e` is the binder, parens aside.
    priv fn _is_binder(self, e: *Expr) -> bool {
        var *x = e
        while !is_null_addr(x) && isa<ParenExpr>(x) {
            x = cast<ParenExpr>(x)->inner
        }

        return !is_null_addr(x)
            && isa<NamedIdentExpr>(x)
            && cast<NamedIdentExpr>(x)->resolved_decl == self.binder
    }

    /// The local a write through `e` reaches: `x`, `x.f`, `x[i]`.
    priv fn _root_is_binder(self, e: *Expr) -> bool {
        var *x = e
        while !is_null_addr(x) {
            if isa<ParenExpr>(x) {
                x = cast<ParenExpr>(x)->inner
                continue
            }

            if isa<ChainExpr>(x) {
                x = unwrap!(cast<ChainExpr>(x)->base)
                continue
            }

            if isa<SubscriptExpr>(x) {
                x = cast<SubscriptExpr>(x)->base
                continue
            }

            break
        }

        return self._is_binder(x)
    }

    priv fn _shift(self, k: TokenKind) -> bool {
        return k == TokenKind::OpLessLess || k == TokenKind::OpGreaterGreater
    }

    fn visit_binary_operator_expr(self, n: *BinaryOperatorExpr) -> bool {
        if self._shift(n->op_token.kind) && n->resolved_op == &null && self._is_binder(n->rhs) {
            self.shifts.push(n)
        }

        return true
    }

    fn visit_assign_operator_expr(self, n: *AssignOperatorExpr) -> bool {
        if self._root_is_binder(n->lhs) {
            self.written = true
        }

        var k  = n->op_token.kind
        var sh = k == TokenKind::OpLessLessEqual || k == TokenKind::OpGreaterGreaterEqual
        if sh && n->resolved_op == &null && self._is_binder(n->rhs) {
            self.assigns.push(n)
        }

        return true
    }

    fn visit_unary_operator_expr(self, n: *UnaryOperatorExpr) -> bool {
        var k = n->op_token.kind
        if (k == TokenKind::OpAmp || k == TokenKind::OpPlusPlus || k == TokenKind::OpMinusMinus)
            && self._root_is_binder(n->operand) {
            self.written = true
        }

        return true
    }

    fn visit_named_ident_expr(self, n: *NamedIdentExpr) -> bool {
        if self._closures > 0 && n->resolved_decl == self.binder {
            self.written = true
        }

        return true
    }

    fn traverse_closure_expr(self, n: *ClosureExpr) -> *ClosureExpr {
        self._closures += 1
        var *r = RecursiveASTVisitor<ShiftBinderScan>::traverse_closure_expr(
            self,
            n,
        )

        self._closures -= 1
        return r
    }
}

pub class IterLowering derives ASTWriter<IterLowering> {
    pub var  sc:    *SemaContext
    priv var tu:    TypeUtil
    priv var synth: LowerSynth

    fn IterLowering(self, sc: *SemaContext) {
        self.sc    = sc
        self.ctx   = sc->ctx
        self.tu    = TypeUtil(sc)
        self.synth = LowerSynth(sc)
    }

    fn run(self) {
        self.sc->require_phase(SemaPhase::Checked)
        self.sc->begin_lower(LowerStep::Iter)
        if self.sc->tu == &null {
            return
        }

        var run_tu = unwrap!(self.sc->tu)
        ASTWriter<IterLowering>::run(self, run_tu)
        if self._gens.size() == 0 || run_tu->program == &null {
            return
        }

        // At the end of the file: EmitIR writes every consteval body ahead
        // of the rest, and the passes after this one walk the item list.
        for var i: usize = 0; i < self._gens.size(); ++i {
            unwrap!(run_tu->program)->items.push(TopLevelItem::from_decl(self._gens[i]))
        }

        self._resync_tu_decls(run_tu)
    }

    /// The eval generators _step_gen minted, for run to place in the file.
    priv var _gens: [*FunctionDecl]

    /// # entry points

    /// > 0 inside an `eval fn`, which runs at compile time already: an `eval
    /// for` there is an ordinary loop (Compiler/Spec/Eval.md#evalusagechecking), so its bounds may be the
    /// function's parameters.
    priv var _in_eval_fn: u32 = 0
    /// The binder being written takes a generator's own value (_given).
    priv var _give: bool = false

    fn transform_function_decl(self, n: *FunctionDecl) -> [*Decl] {
        if n->is_eval() {
            self._in_eval_fn += 1
        }

        var out = ASTWriter<IterLowering>::transform_function_decl(self, n)
        if n->is_eval() {
            self._in_eval_fn -= 1
        }

        return out
    }

    fn transform_ranged_for_stmt(self, n: *RangedForStmt) -> [*Stmt] {
        if n->is_eval && self._in_eval_fn > 0 {
            n->is_eval = false
        }

        // An `eval for` stays for EmitIR's expansion (Compiler/Spec/Eval.md#eval-for); only the
        // loops in its body are lowered, and a range's bounds are kept: an
        // integer range's as they are, a Step type's as the call of an eval
        // generator that walks from one to the other (_step_gen).
        if n->is_eval {
            var *r? = dyn_cast_if_present<RangeExpr>(
                self.tu.strip_parens(n->iterable),
            )

            if n->iter_kind == IterKind::RangeLit && r != &null && n->step_eq != &null {
                n->iterable  = self._step_gen(n, unwrap!(r))
                n->iter_kind = IterKind::User
            } else if n->iter_kind == IterKind::RangeLit && r != &null {
                var pre = self.list_builder<*Stmt>()
                self._eval_bounds(n, unwrap!(r), &pre)
                n->body = cast<CompoundStmt>(unwrap!(self.transform_stmt_scalar(n->body)))
                pre.push(n)
                return self._one_stmt(self._block(n->range, &pre))
            }

            n->body = cast<CompoundStmt>(unwrap!(self.transform_stmt_scalar(n->body)))
            if n->iterable != &null {
                n->iterable = self.transform_expr(n->iterable)
            }

            return self._one_stmt(n)
        }

        self._children(n)
        var pre     = self.list_builder<*Stmt>()
        var *#loop? = self._lower(n, &pre)
        if #loop == &null {
            return self._one_stmt(n)
        }

        IterLowering::_mark_bounded(n, #loop)
        pre.push(#loop)
        return self._one_stmt(self._block(n->range, &pre))
    }

    /// The label stays on the loop: `{ locals; label: while ... }`.
    fn transform_labeled_stmt(self, n: *LabeledStmt) -> [*Stmt] {
        var *rf? = dyn_cast<RangedForStmt>(n->inner)
        if rf == &null || rf->is_eval {
            return ASTWriter<IterLowering>::transform_labeled_stmt(self, n)
        }

        self._children(rf)
        var pre     = self.list_builder<*Stmt>()
        var *#loop? = self._lower(rf, &pre)
        if #loop == &null {
            return self._one_stmt(n)
        }

        IterLowering::_mark_bounded(rf, #loop)
        n->inner = #loop
        pre.push(n)
        return self._one_stmt(self._block(n->range, &pre))
    }

    /// A loop over a range, a fixed array or a slice runs at most its
    /// length's count of times: its counter and its end are hidden locals
    /// the body cannot name, and every shape advances before the body
    /// (WhileLoopStmt::bounded). A generator or a C++ range decides its own
    /// end, and so does a range over a Step type: nothing proves its `++`
    /// reaches the end.
    priv static fn _mark_bounded(n: *RangedForStmt, lowered: *Stmt) {
        var k = n->iter_kind
        if n->step_eq != &null {
            return
        }

        if k != IterKind::RangeLit
            && k != IterKind::RangeValue
            && k != IterKind::Array
            && k != IterKind::Slice {
            return
        }

        var *w? = dyn_cast<WhileLoopStmt>(lowered)
        if w != &null {
            w->bounded = true
        }
    }

    /// Children first: a `for` inside the body or the iterable is lowered on
    /// its own before this one is.
    priv fn _children(self, n: *RangedForStmt) {
        if n->iterable != &null {
            n->iterable = self.transform_expr(n->iterable)
        }

        n->body = cast<CompoundStmt>(unwrap!(self.transform_stmt_scalar(n->body)))
    }

    /// # dispatch

    /// The minted loop, its hidden locals pushed onto `pre`; null leaves the
    /// node as it is (untyped or poisoned: already diagnosed, or dependent).
    priv fn _lower(self, n: *RangedForStmt, pre: *ListBuilder<*Stmt>) -> *Stmt? {
        if n->iterable == &null {
            return &null
        }

        if n->iter_kind == IterKind::Pack {
            return &null
        }

        if n->cxx_dependent { // C++'s own range-for, per instance: EmitIR::_cxx_dependent_for.
            return &null
        }

        if unwrap!(n->iterable)->is_poisoned() || unwrap!(n->iterable)->type_ == &null {
            return &null
        }

        if n->is_eval {
            kairo::std::ice_fail(
                "IterLowering: an eval for reached the loop lowering; transform_ranged_for_stmt keeps it for EmitIR",
            )
        }

        match n->iter_kind {
            case IterKind::RangeLit {
                return self._range(n, pre)
            } case IterKind::Array {
                return self._array(n, pre)
            } case IterKind::Slice {
                return self._slice(n, pre)
            } case IterKind::User {
                return self._user(n, pre)
            } case IterKind::Cxx {
                return self._cxx(n, pre)
            } case IterKind::RangeValue {
                return self._range_value(n, pre)
            } case IterKind::Vector {
                kairo::std::ice_fail(
                    "IterLowering: iterating a Vector waits on Vector's constructor bodies and a by-reference view of an lvalue Vector",
                )
            } case IterKind::Set {
                kairo::std::ice_fail(
                    "IterLowering: iterating a set; the container migration owns it",
                )
            } case IterKind::Map {
                kairo::std::ice_fail(
                    "IterLowering: iterating a map; the container migration and tuple lowering own it",
                )
            } case IterKind::String {
                kairo::std::ice_fail(
                    "IterLowering: iterating a string (UTF-8 decode to char) is not lowered yet",
                )
            } case IterKind::None {
                kairo::std::ice_fail(
                    "IterLowering: a typed iterable X did not classify; StmtTyping::iter_elem_type gate failure",
                )
            } case IterKind::Pack { // C++ unrolls it: EmitIR's fold over the pack.
                return &null
            }
        }
    }

    /// # shapes

    priv fn _range(self, n: *RangedForStmt, pre: *ListBuilder<*Stmt>) -> *Stmt {
        var *r  = cast<RangeExpr>(unwrap!(self.tu.strip_parens(n->iterable)))
        var *t? = n->iter_elem
        var at  = n->range
        if t == &null {
            kairo::std::ice_fail("IterLowering: range with no element type")
        }

        if n->step_eq != &null {
            return self._step(
                n,
                pre,
                r->begin,
                r->end,
                self.synth.bool_literal(at, r->is_inclusive),
            )
        }

        self._prove_binder_shifts(n, r)
        var *lo = self._local(pre, at, "lo", t, r->begin)
        var *hi = self._local(pre, at, "hi", t, r->end)
        self._header(lo, r->begin)
        self._header(hi, r->end)
        var *i = self._local(pre, at, "i", t, self._use(lo, at))

        var body = self.list_builder<*Stmt>()
        self._bind(n, &body, at, self._use(i, at), false)

        if !r->is_inclusive {
            body.push(self._expr_stmt(self.synth.pre_inc(self._use(i, at))))
            body.push(n->body)
            return self._while(
                at,
                self._cmp(
                    at,
                    self._use(i, at),
                    self._use(hi, at),
                    TokenKind::OpLess,
                ),
                &body,
            )
        }

        var *more = self._local(
            pre,
            at,
            "more",
            self._bool(),
            self._cmp(
                at,
                self._use(lo, at),
                self._use(hi, at),
                TokenKind::OpLessEqual,
            ),
        )

        body.push(
            self._expr_stmt(
                self._assign(
                    at,
                    self._use(more, at),
                    self._cmp(
                        at,
                        self._use(i, at),
                        self._use(hi, at),
                        TokenKind::OpExclaimEqual,
                    ),
                ),
            ),
        )

        var step = self.list_builder<*Stmt>()
        step.push(self._expr_stmt(self.synth.pre_inc(self._use(i, at))))
        body.push(
            ConditionalStmt::create(
                self.ctx,
                at,
                self._use(more, at),
                self._block(at, &step),
                &null,
            ),
        )

        body.push(n->body)
        return self._while(at, self._use(more, at), &body)
    }

    /// A shift in the body of `for x in lo..hi` whose count is `x` has its
    /// count proven in [lo, hi) (SHIFT spec §4): with lo a constant >= 0 and
    /// hi a constant at most the shifted type's width, it is no_wrap, and
    /// EmitIR leaves its mask out: `for i in 0..32 { m |= 1 << i }` costs
    /// nothing on ARM32. `..=hi` bounds it by hi + 1. One plain binder only,
    /// and none if the body could write it (ShiftBinderScan).
    priv fn _prove_binder_shifts(self, n: *RangedForStmt, r: *RangeExpr) {
        if n->bindings.size() != 1 {
            return
        }

        var *b = n->bindings.get(0)
        if is_null_addr(b) || b->is_discard || b->type_ != &null || b->decl == &null {
            return
        }

        if !b->shorthand.empty() {
            return
        }

        var ce = ConstEval(self.sc)
        var lo = ce.eval_int(r->begin)
        if !lo.ok || lo.neg || lo.overflow {
            return
        }

        var hi = ConstEval(self.sc).eval_int(r->end)
        if !hi.ok || hi.neg || hi.overflow {
            return
        }

        var bound = hi.mag
        if r->is_inclusive {
            bound = bound + (1 as u64)
        }

        var scan = ShiftBinderScan()
        scan.binder = b->decl
        scan.dyn()->dispatch_stmt(n->body)
        if scan.written {
            return
        }

        for var i: usize = 0; i < scan.shifts.size(); ++i {
            var *sh = scan.shifts[i]
            var w   = self.tu.int_bits(unwrap!(self.tu.as_value(sh->type_)))
            if w != 0 && bound <= (w as u64) {
                sh->no_wrap = true
            }
        }

        for var i: usize = 0; i < scan.assigns.size(); ++i {
            var *asg = scan.assigns[i]
            var w    = self.tu.int_bits(unwrap!(self.tu.as_value(asg->lhs->type_)))
            if w != 0 && bound <= (w as u64) {
                asg->no_wrap = true
            }
        }
    }

    /// A Range value: `inclusive` is read at run time. One loop serves both,
    /// over `last`, the final value it yields. `last` is computed only when the
    /// range is non-empty, so `hi - 1` cannot underflow at `T::MIN`, and the
    /// loop never computes past `last`, so `..=T::MAX` cannot overflow.
    ///
    ///   { Range<T> r = value; T i = r.begin; T hi = r.end; bool inc = r.inclusive;
    ///     bool more = (i < hi); if (inc) { more = (i <= hi); }
    ///     T last = hi; if (more) { if (inc) { } else { last = (hi - 1); } }
    ///     while (more) { T x = i; more = (i != last); if (more) { ++i } BODY } }
    priv fn _range_value(self, n: *RangedForStmt, pre: *ListBuilder<*Stmt>) -> *Stmt {
        var at   = n->range
        var *t?  = n->iter_elem
        var *rt? = canon_unqual(unwrap!(n->iterable)->type_)
        if t == &null || rt == &null {
            kairo::std::ice_fail("IterLowering: Range value with no type")
        }

        var *r = self._local(pre, at, "rng", rt, n->iterable)
        self._header(r, n->iterable)
        if n->step_eq != &null {
            return self._step(
                n,
                pre,
                self._range_field(r, at, LangMembers::range_begin(), t),
                self._range_field(r, at, LangMembers::range_end(), t),
                self._range_field(
                    r,
                    at,
                    LangMembers::range_inclusive(),
                    self._bool(),
                ),
            )
        }

        var *tb? = dyn_cast_if_present<BuiltinType>(canon_unqual(t))
        if tb == &null {
            kairo::std::ice_fail(
                "IterLowering: Range over a non-builtin element with no Step loop; StmtTyping::_step_loop gate failure",
            )
        }

        var *i = self._local(
            pre,
            at,
            "i",
            t,
            self._range_field(r, at, LangMembers::range_begin(), t),
        )

        var *hi = self._local(
            pre,
            at,
            "hi",
            t,
            self._range_field(r, at, LangMembers::range_end(), t),
        )

        var *inc = self._local(
            pre,
            at,
            "inc",
            self._bool(),
            self._range_field(
                r,
                at,
                LangMembers::range_inclusive(),
                self._bool(),
            ),
        )

        var *more = self._local(
            pre,
            at,
            "more",
            self._bool(),
            self._cmp(
                at,
                self._use(i, at),
                self._use(hi, at),
                TokenKind::OpLess,
            ),
        )

        var to_le = self.list_builder<*Stmt>()
        to_le.push(
            self._expr_stmt(
                self._assign(
                    at,
                    self._use(more, at),
                    self._cmp(
                        at,
                        self._use(i, at),
                        self._use(hi, at),
                        TokenKind::OpLessEqual,
                    ),
                ),
            ),
        )

        pre->push(
            ConditionalStmt::create(
                self.ctx,
                at,
                self._use(inc, at),
                self._block(at, &to_le),
                &null,
            ),
        )

        var *last = self._local(pre, at, "last", t, self._use(hi, at))
        var dec   = self.list_builder<*Stmt>()
        // `hi - 1` runs only when the range is non-empty (i < hi), so it
        // cannot underflow: no_wrap.
        var *hm1 = self._arith(
            at,
            self._use(hi, at),
            self.synth.int_literal(at, 1, tb->builtin),
            TokenKind::OpMinus,
            t,
        )

        if isa<BinaryOperatorExpr>(hm1) {
            cast<BinaryOperatorExpr>(hm1)->no_wrap = true
        }

        dec.push(self._expr_stmt(self._assign(at, self._use(last, at), hm1)))
        var keep = self.list_builder<*Stmt>()
        var excl = self.list_builder<*Stmt>()
        excl.push(
            ConditionalStmt::create(
                self.ctx,
                at,
                self._use(inc, at),
                self._block(at, &keep),
                self._block(at, &dec),
            ),
        )

        pre->push(
            ConditionalStmt::create(
                self.ctx,
                at,
                self._use(more, at),
                self._block(at, &excl),
                &null,
            ),
        )

        var body = self.list_builder<*Stmt>()
        self._bind(n, &body, at, self._use(i, at), false)
        body.push(
            self._expr_stmt(
                self._assign(
                    at,
                    self._use(more, at),
                    self._cmp(
                        at,
                        self._use(i, at),
                        self._use(last, at),
                        TokenKind::OpExclaimEqual,
                    ),
                ),
            ),
        )

        var step = self.list_builder<*Stmt>()
        step.push(self._expr_stmt(self.synth.pre_inc(self._use(i, at))))
        body.push(
            ConditionalStmt::create(
                self.ctx,
                at,
                self._use(more, at),
                self._block(at, &step),
                &null,
            ),
        )

        body.push(n->body)
        return self._while(at, self._use(more, at), &body)
    }

    /// A field of the Range value held in `r`.
    priv fn _range_field(self,
                         r:          *VariableDecl,
                         at:         SourceRange,
                         const name: string,
                         ty:         *Type?) -> *Expr {
        return self.synth.field_of(
            at,
            self._use(r, at),
            self._lang_member(WellKnownType::Range, name),
            ty,
        )
    }

    /// A range over a type that is not an integer steps through its Step,
    /// `==` and `++` (StmtTyping::_step_loop typed both over the hidden `it`
    /// and `end`), and tests the bounds' order first when the type has one.
    /// One loop serves `..`, `..=` and a Range value, `inc` the inclusive
    /// flag:
    ///
    ///   { T it = begin; T end = end; bool inc = inc;
    ///     bool more = it < end || inc && !(end < it);   // `true` with no order
    ///     while (more) { more = !(it == end);
    ///                    if (more || inc) { T x = it; if (more) { ++it } BODY } } }
    ///
    /// `==` runs once per value and `++` only off the end, so the loop never
    /// steps past `end`: `a..a` runs no time and `a..=a` once, and `b..a`
    /// with b after a none. With no order the type cannot say `end` comes
    /// before `begin`: the loop steps until it reaches `end`. `continue`
    /// jumps to the test with `more` already set.
    ///
    /// `walk`: the body of an `eval for`'s generator instead (_step_gen),
    /// which visits each value with a `yield it` in place of the binders and
    /// BODY.
    priv fn _step(self,
                  n:     *RangedForStmt,
                  pre:   *ListBuilder<*Stmt>,
                  begin: *Expr?,
                  end:   *Expr?,
                  inc:   *Expr,
                  walk:  bool = false) -> *Stmt {
        var at = n->range
        if n->step_it == &null || n->step_end == &null || n->step_next == &null {
            kairo::std::ice_fail(
                "IterLowering: a Step range with no loop pieces; StmtTyping::_step_loop gate failure",
            )
        }

        var *itv  = unwrap!(n->step_it)
        var *endv = unwrap!(n->step_end)
        self.synth.init_local(itv, begin)
        self.synth.init_local(endv, end)
        self._header(itv, begin)
        self._header(endv, end)
        pre->push(DeclStmt::create(self.ctx, at, itv))
        pre->push(DeclStmt::create(self.ctx, at, endv))
        var *incv = self._local(pre, at, "inc", self._bool(), inc)

        var ops          = OperatorLowering(self.sc)
        var *eq?         = ops.transform_expr(n->step_eq)
        var *next?       = ops.transform_expr(n->step_next)
        var guard: *Expr = self.synth.bool_literal(at, true)
        if n->step_lt != &null && n->step_gt != &null {
            var *lt? = ops.transform_expr(n->step_lt)
            var *gt? = ops.transform_expr(n->step_gt)
            guard = self.synth.bool_binary(
                at,
                unwrap!(lt),
                self.synth.bool_binary(
                    at,
                    self._use(incv, at),
                    self.synth.logical_not(at, unwrap!(gt)),
                    TokenKind::OpAmpAmp,
                ),
                TokenKind::OpPipePipe,
            )
        }

        var *more = self._local(pre, at, "more", self._bool(), guard)

        var step = self.list_builder<*Stmt>()
        step.push(self._expr_stmt(unwrap!(next)))

        var each = self.list_builder<*Stmt>()
        if walk {
            each.push(YieldStmt::create(self.ctx, at, self._use(itv, at)))
        } else {
            self._bind(n, &each, at, self._use(itv, at), false)
        }

        each.push(
            ConditionalStmt::create(
                self.ctx,
                at,
                self._use(more, at),
                self._block(at, &step),
                &null,
            ),
        )

        if !walk {
            each.push(n->body)
        }

        var body = self.list_builder<*Stmt>()
        body.push(
            self._expr_stmt(
                self._assign(
                    at,
                    self._use(more, at),
                    self.synth.logical_not(at, unwrap!(eq)),
                ),
            ),
        )

        body.push(
            ConditionalStmt::create(
                self.ctx,
                at,
                self.synth.bool_binary(
                    at,
                    self._use(more, at),
                    self._use(incv, at),
                    TokenKind::OpPipePipe,
                ),
                self._block(at, &each),
                &null,
            ),
        )

        return self._while(at, self._use(more, at), &body)
    }

    /// `eval for x in a..b` over a Step type that is not an integer: an eval
    /// generator that walks the range from its parameters, yielding each
    /// value (_step's `walk`), and the call `g(a, b)` that becomes the
    /// loop's iterable. EmitIR expands it as any eval generator's, one copy
    /// per value. The bounds are arguments, so they are read where the loop
    /// is, and the generator names nothing of the function around it.
    priv fn _step_gen(self, n: *RangedForStmt, r: *RangeExpr) -> *Expr {
        var at       = n->range
        var *elem?   = n->iter_elem
        var *file_dc = unsafe (unwrap!(self.sc->tu) as *DeclContext)
        if elem == &null || unwrap!(elem)->is_dependent() {
            kairo::std::ice_fail(
                "IterLowering: an eval for over a Step range of a dependent type; EvalUsageChecking refuses its non-eval operators",
            )
        }

        var *g = FunctionDecl::create_synth(
            self.ctx,
            at,
            self.synth.ident(
                at,
                LowerTargets::step_range_gen(self._gens.size()),
            ),
            file_dc,
        )

        g->semantic_dc        = file_dc
        g->lexical_dc         = file_dc
        g->visibility         = VisibilityKind::Public
        g->is_implicit        = true
        g->modifiers          = g->modifiers | FnModifier::IsEval
        g->return_type        = self._yield_of(elem)
        g->is_generator       = true
        g->has_yield          = true
        g->is_this_definition = true
        var *lo = ParamDecl::create(
            self.ctx,
            at,
            self.synth.ident(at, "lo"),
            elem,
            0,
        )

        var *hi = ParamDecl::create(
            self.ctx,
            at,
            self.synth.ident(at, "hi"),
            elem,
            1,
        )

        var ps = self.list_builder<*ParamDecl>()
        ps.push(lo)
        ps.push(hi)
        ps.freeze_into(&g->params)

        var walk = self.list_builder<*Stmt>()
        var *w = self._step(
            n,
            &walk,
            self._param_use(lo, at),
            self._param_use(hi, at),
            self.synth.bool_literal(at, r->is_inclusive),
            true,
        )

        walk.push(w)
        g->body_block = self._block(at, &walk)
        self._gens.push(g)

        var args = self.list_builder<*Expr>()
        // Raw: transform_ranged_for_stmt lowers the iterable, the call, next.
        args.push(unwrap!(r->begin))
        args.push(unwrap!(r->end))
        return self.synth.free_call(at, g, &args, g->return_type)
    }

    /// An `eval for` over an integer range: its bounds as eval locals in
    /// `pre`, the upper one clamped so that `hi - lo` (`+ 1` when
    /// inclusive), the count EmitIR expands, is zero for a range whose end
    /// is below its start: `lo` then, or `lo - 1` for `..=`, which cannot
    /// wrap, since a value below `lo` exists. An inclusive range over a
    /// type that is not a builtin integer (a dependent one) is not clamped.
    priv fn _eval_bounds(self, n: *RangedForStmt, r: *RangeExpr, pre: *ListBuilder<*Stmt>) {
        var at  = n->range
        var *t  = unwrap!(canon_unqual(n->iter_elem))
        var *lo = self._local(pre, at, "lo", t, self.transform_expr(r->begin))
        var *hi = self._local(pre, at, "hi", t, self.transform_expr(r->end))
        lo->storage = StorageClass::Eval
        hi->storage = StorageClass::Eval
        var *floor = self._use(lo, at)
        var *tb?   = dyn_cast<BuiltinType>(t)
        if r->is_inclusive && tb != &null {
            floor = self._arith(
                at,
                self._use(lo, at),
                self.synth.int_literal(at, 1, unwrap!(tb)->builtin),
                TokenKind::OpMinus,
                t,
            )

            cast<BinaryOperatorExpr>(floor)->no_wrap = true
        }

        var *pick = IfExpr::create(
            self.ctx,
            at,
            self._cmp(
                at,
                self._use(hi, at),
                self._use(lo, at),
                TokenKind::OpLess,
            ),
            floor,
            self._use(hi, at),
        )

        pick->type_          = t
        pick->value_category = Expr::ValueCategory::RValue
        var *end = self._local(pre, at, "end", t, pick)
        end->storage = StorageClass::Eval
        n->ev_lo     = self._use(lo, at)
        n->ev_hi     = self._use(end, at)
        n->ev_incl   = r->is_inclusive
        n->iterable  = &null
    }

    /// A read of parameter `p`.
    priv fn _param_use(self, p: *ParamDecl, at: SourceRange) -> *Expr {
        var *use = NamedIdentExpr::create(self.ctx, at, p->name)
        use->resolved_decl  = p
        use->type_          = p->type_
        use->value_category = Expr::ValueCategory::LValue
        return use
    }

    priv fn _array(self, n: *RangedForStmt, pre: *ListBuilder<*Stmt>) -> *Stmt {
        var at     = n->range
        var *elem? = n->iter_elem
        var *arr?  = canon_unqual(unwrap!(n->iterable)->type_)
        if arr == &null || !isa<FixedArrayType>(arr) {
            kairo::std::ice_fail(
                "IterLowering: Array kind on a non-array iterable",
            )
        }

        var *fa = cast<FixedArrayType>(arr)
        if fa->is_incomplete {
            kairo::std::ice_fail("IterLowering: iterating an incomplete array")
        }

        // The array, read once per iteration through `base`.
        // a runtime array that is no bare name (a row) is held by its view
        var base: *Expr? = null
        // (a value parameter is a constant, so no lvalue, but read in place too)
        if unwrap!(n->iterable)->is_lvalue() && LowerSynth::pure(n->iterable)
            || LowerSynth::rereadable_place(n->iterable) {
            base = n->iterable
        } else if unwrap!(n->iterable)->is_lvalue() && !fa->runtime_extent {
            var *pa = self._local(
                pre,
                at,
                "pa",
                self.sc->types->pointer(arr),
                self.synth.addr_of(unwrap!(n->iterable)),
            )

            self._header(pa, n->iterable)
            base = self._deref(self._use(pa, at), arr)
        } else {
            base = self._use(self._held(pre, at, unwrap!(n->iterable)), at)
        }

        // An eval-call extent, or a run-time one, has no number here: count
        // by its view's length. Rows have no slice view: count them by
        // `base.size()`, which reads the array's own length.
        // (a void element has no Slice: its data would be a `*void`)
        var rows = fa->runtime_extent
            && (runtime_array_of(fa->element) != &null || self.tu.is_void(fa->element))
        if !rows && (self.tu.extent_in_view(arr) || fa->runtime_extent) {
            var *v = self.synth.array_view_of(unwrap!(base))
            return self._slice_over(n, pre, v)
        }

        var *len = self.synth.int_literal(
            at,
            fa->size_bits as u64,
            BuiltinKind::USize,
        )

        if rows {
            var none = self.list_builder<*Expr>()
            len = self.synth.member_call(
                at,
                unwrap!(base),
                self._lang_member(WellKnownType::Slice, "size"),
                &none,
                self._usize(),
            )
        }

        var *cnt = self._local(pre, at, "n", self._usize(), len)

        var *k = self._local(
            pre,
            at,
            "k",
            self._usize(),
            self.synth.int_literal(at, 0, BuiltinKind::USize),
        )

        // `k < n`, n the extent, holds wherever the element is read: the
        // subscript needs no bounds check (SubscriptExpr::in_bounds).
        var *elem_at = self._subscript(at, base, self._use(k, at), elem)
        cast<SubscriptExpr>(elem_at)->in_bounds = true
        var body = self.list_builder<*Stmt>()
        self._bind(n, &body, at, elem_at, true)

        body.push(self._expr_stmt(self.synth.pre_inc(self._use(k, at))))
        body.push(n->body)
        return self._while(
            at,
            self._cmp(
                at,
                self._use(k, at),
                self._use(cnt, at),
                TokenKind::OpLess,
            ),
            &body,
        )
    }

    /// Slice member `name` as the slice type `st` declares it: `[const
    /// T;]` may be a specialization with members of its own.
    priv fn _slice_member(self, st: *Type?, const name: string) -> *Decl {
        var *m? = self.tu.own_member(st, name)
        if m != &null {
            return m
        }

        return self._lang_member(WellKnownType::Slice, name)
    }

    /// `s.m`, or `s.m()` when the library declares `m` as an accessor
    /// (LangMembers::slice_data), typed `ty`.
    priv fn _slice_read(self, at: SourceRange, s: *VariableDecl, m: *Decl, ty: *Type?) -> *Expr {
        if !isa<FunctionDecl>(m) {
            return self.synth.field_of(at, self._use(s, at), m, ty)
        }

        var none = self.list_builder<*Expr>()
        return self.synth.member_call(at, self._use(s, at), m, &none, ty)
    }

    priv fn _slice(self, n: *RangedForStmt, pre: *ListBuilder<*Stmt>) -> *Stmt {
        return self._slice_over(n, pre, unwrap!(n->iterable))
    }

    /// The loop `n` over the slice `src`: the iterable itself, or an
    /// array's view (_array).
    priv fn _slice_over(self, n: *RangedForStmt, pre: *ListBuilder<*Stmt>, src: *Expr) -> *Stmt {
        var at     = n->range
        var *elem? = n->iter_elem
        var *st?   = canon_unqual(src->type_)
        // The cursor has the slice's own `data` type: iter_elem is
        // unqualified, and a `[const T;]` holds a `*const T` that no `*T`
        // local accepts.
        var sargs = self.tu.record_args(st)
        var *pe? = if (sargs.size() == 1 && !is_null_addr(sargs[0])) => (sargs[0]) else => elem
        var *ptr? = self.sc->types->pointer(pe)

        var *s = self._local(pre, at, "seq", st, src)
        self._header(s, src)
        self.synth.mark_extended(src)

        var *data = self._slice_member(
            st,
            LangMembers::slice_data(self.sc->well_known->two_word()),
        )

        var *len = self._slice_member(
            st,
            LangMembers::slice_count(self.sc->well_known->two_word()),
        )

        var *p = self._local(
            pre,
            at,
            "p",
            ptr,
            self._slice_read(at, s, data, ptr),
        )

        var *cnt = self._local(
            pre,
            at,
            "n",
            self._usize(),
            self._slice_read(at, s, len, self._usize()),
        )

        var *k = self._local(
            pre,
            at,
            "k",
            self._usize(),
            self.synth.int_literal(at, 0, BuiltinKind::USize),
        )

        var body = self.list_builder<*Stmt>()
        self._bind(
            n,
            &body,
            at,
            self._subscript(at, self._use(p, at), self._use(k, at), elem),
            true,
        )

        body.push(self._expr_stmt(self.synth.pre_inc(self._use(k, at))))
        body.push(n->body)
        return self._while(
            at,
            self._cmp(
                at,
                self._use(k, at),
                self._use(cnt, at),
                TokenKind::OpLess,
            ),
            &body,
        )
    }

    priv fn _user(self, n: *RangedForStmt, pre: *ListBuilder<*Stmt>) -> *Stmt {
        var at      = n->range
        var *elem?  = n->iter_elem
        var *gen_ty = self._yield_of(elem)
        var gk      = WellKnownType::Yield
        if n->panic_it != &null {
            // A generator that may panic: the handle PanicLowering typed the
            // local with, or the pointer to it.
            gk = WellKnownType::PanicYield
            var *pt? = dyn_cast_if_present<PointerType>(
                canon_unqual(unwrap!(n->panic_it)->type_),
            )

            gen_ty = if (pt != &null) => (pt->pointee) else => unwrap!(unwrap!(n->panic_it)->type_)
        }

        // The generator the loop drives. A record's `op in` makes one from
        // the iterable; a Yield<T> value IS one (StmtTyping::_iter_classify
        // selects no op for it).
        var it:     *VariableDecl? = null
        var by_addr                = false
        if n->iter_op == &null {
            var *src? = n->iterable
            if unwrap!(src)->is_lvalue() {
                // In place, through its address: Yield is move-only, and the
                // loop advances the generator the caller holds.
                var *addr = UnaryOperatorExpr::create(
                    self.ctx,
                    unwrap!(src)->range,
                    src,
                    self.synth.punct(unwrap!(src)->range, TokenKind::OpAmp),
                    UnaryOperatorExpr::Fix::Prefix,
                )

                addr->type_          = self.sc->types->pointer(gen_ty, false)
                addr->value_category = Expr::ValueCategory::RValue
                it      = self._gen_local(n, pre, at, "gen", unwrap!(addr->type_), addr, false)
                by_addr = true
            } else {
                it = self._gen_local(n, pre, at, "it", gen_ty, unwrap!(src), true)
            }

            self._header(it, src)
        } else {
            var recv: *Expr = unwrap!(n->iterable)
            if !recv->is_lvalue() {
                recv = self._use(self._held(pre, at, recv), at)
            }

            // `op in (const self)` chosen for a mutable object (a loop with
            // no mutable pointer binder, StmtTyping::_binders_take_const):
            // C++ picks a member overload by the object's own cv, so the
            // call goes through a pointer to const.
            var *opf? = dyn_cast_if_present<FunctionDecl>(n->iter_op)
            if opf != &null && opf->is_const() && !canon_has_const(peel_ref(recv->type_)) {
                var *ct? = self.sc->types->qualified(
                    canon_unqual(self.tu.as_value(recv->type_)),
                    QUAL_CONST,
                )

                recv = self._deref(
                    self.synth.cast_to(
                        at,
                        self.synth.addr_of(recv),
                        self.sc->types->pointer(ct),
                        CastMode::Default,
                    ),
                    ct,
                )
            }

            var none = self.list_builder<*Expr>()
            var *call = self.synth.member_call(
                at,
                recv,
                n->iter_op,
                &none,
                gen_ty,
            )

            cast<CallExpr>(call)->instance = n->iter_inst
            cast<CallExpr>(call)->recv_reads = opf != &null
                && !opf->is_const()
                && self._reads_through_const(n)
            it = self._gen_local(n, pre, at, "it", gen_ty, call, true)
            // An lvalue receiver is read in place, inside this call.
            self._header(it, recv)
        }

        var *next_d = self._lang_member(
            gk,
            LangMembers::yield_step(self.sc->well_known->two_word()),
        )

        var *cur_d = self._lang_member(gk, LangMembers::yield_current())

        var *gen_cur = if (by_addr) => (self._deref(self._use(it, at), gen_ty))
                       else => self._use(it, at)
        var *gen_next = if (by_addr) => (self._deref(self._use(it, at), gen_ty))
                        else => self._use(it, at)

        var no_cur = self.list_builder<*Expr>()
        var *cur = self.synth.member_call(
            at,
            gen_cur,
            cur_d,
            &no_cur,
            self.sc->types->pointer(elem),
        )

        var body = self.list_builder<*Stmt>()
        self._gen_panic_head(n, &body)
        var *got = self._deref(cur, elem)
        if n->iter_yield == IterYield::Pointer || n->iter_yield == IterYield::UnsafePointer {
            // `-> yield *T`: the element is what the yielded pointer points
            // at, so a `*x` binder is that pointer and never the address of
            // the generator's own slot.
            var *pe? = self.tu.pointee(elem)
            if n->bindings.size() == 1 && self._binds_pointer(n->bindings.get(0)) {
                var *b  = n->bindings.get(0)
                var *vd = cast<VariableDecl>(unwrap!(b->decl))
                vd->init = got
                body.push(DeclStmt::create(self.ctx, b->range, vd))
            } else {
                self._bind(n, &body, at, self._deref(got, pe), true)
            }
        } else if n->iter_yield == IterYield::Tuple {
            self._bind_tuple_yield(n, &body, at, got)
        } else if n->binds_yielded_ptr {
            // A generator of pointers: `*x` is the pointer it yielded
            // (StmtTyping typed it so), never the address of its slot.
            var *b  = n->bindings.get(0)
            var *vd = cast<VariableDecl>(unwrap!(b->decl))
            vd->init = got
            body.push(DeclStmt::create(self.ctx, b->range, vd))
        } else {
            // A generator's own value, made for this step: the binder
            // takes it. A record's `op in` is asked for its elements,
            // which stay the record's.
            self._give = n->iter_op == &null
            self._bind(n, &body, at, got, true)
            self._give = false
        }

        body.push(n->body)

        var no_next = self.list_builder<*Expr>()
        return self._while(
            at,
            self.synth.member_call(at, gen_next, next_d, &no_next, self._bool()),
            &body,
        )
    }

    priv fn _cxx(self, n: *RangedForStmt, pre: *ListBuilder<*Stmt>) -> *Stmt {
        var at = n->range
        if (n->cxx_it == &null
            || n->cxx_end == &null
            || n->cxx_cond == &null
            || n->cxx_deref == &null
            || n->cxx_next == &null) {
            kairo::std::ice_fail(
                "IterLowering: a C++ range with no protocol pieces; StmtTyping::_cxx_range gate failure",
            )
        }

        var *itv  = cast<VariableDecl>(unwrap!(n->cxx_it))
        var *endv = cast<VariableDecl>(unwrap!(n->cxx_end))

        var rng:  *VariableDecl? = null
        var *obj?                = peel_ref(unwrap!(n->iterable)->type_)
        if unwrap!(n->iterable)->is_lvalue() {
            var *addr = UnaryOperatorExpr::create(
                self.ctx,
                unwrap!(n->iterable)->range,
                n->iterable,
                self.synth.punct(unwrap!(n->iterable)->range, TokenKind::OpAmp),
                UnaryOperatorExpr::Fix::Prefix,
            )

            addr->type_          = self.sc->types->pointer(obj, false)
            addr->value_category = Expr::ValueCategory::RValue
            rng = self._local(pre, at, "rng", addr->type_, addr)
            self._header(rng, n->iterable)
            // The place's constness is C++'s to deduce: a field read through a
            // `const self` has a non-const Kairo type but a const address, and
            // its begin()/end() are the const overloads, so a spelled `T*` or
            // `iterator` would not bind.
            rng->auto_copy  = true
            itv->auto_copy  = true
            endv->auto_copy = true
        } else {
            rng = self._held(pre, at, unwrap!(n->iterable))
        }

        itv->init = self._cxx_call(
            n,
            at,
            rng,
            obj,
            n->cxx_begin_fn,
            n->cxx_begin_inst,
            itv->type_,
        )

        endv->init = self._cxx_call(
            n,
            at,
            rng,
            obj,
            n->cxx_end_fn,
            n->cxx_end_inst,
            endv->type_,
        )

        pre->push(DeclStmt::create(self.ctx, at, itv))

        pre->push(DeclStmt::create(self.ctx, at, endv))

        var ops     = OperatorLowering(self.sc)
        var *cond?  = ops.transform_expr(n->cxx_cond)
        var *place? = ops.transform_expr(n->cxx_deref)
        var *next?  = ops.transform_expr(n->cxx_next)

        var body = self.list_builder<*Stmt>()
        self._bind(n, &body, at, unwrap!(place), unwrap!(n->cxx_deref)->is_lvalue())
        body.push(self._expr_stmt(unwrap!(next)))
        body.push(n->body)
        return self._while(at, cond, &body)
    }

    /// The range object, read through `rng`: `*rng` for an lvalue's
    /// address, the local itself for a prvalue's copy.
    priv fn _cxx_range_obj(self, at: SourceRange, rng: *VariableDecl, obj: *Type?) -> *Expr {
        var *use = self._use(rng, at)
        if isa_and_present<PointerType>(canon_unqual(rng->type_)) {
            return self._deref(use, obj)
        }

        return use
    }

    /// `(*rng).f()` for a member, `f(*rng)` for a free function ADL found.
    priv fn _cxx_call(self,
                      n:    *RangedForStmt,
                      at:   SourceRange,
                      rng:  *VariableDecl,
                      obj:  *Type?,
                      f:    *Decl?,
                      inst: *InstanceEntry?,
                      ty:   *Type?) -> *Expr {
        var *recv = self._cxx_range_obj(at, rng, obj)
        if !n->cxx_free {
            var none  = self.list_builder<*Expr>()
            var *call = self.synth.member_call(at, recv, f, &none, ty)
            cast<CallExpr>(call)->instance = inst
            return call
        }

        var *callee = NamedIdentExpr::create(
            self.ctx,
            at,
            self.synth.ident(at, self.tu.decl_name(f)),
        )

        callee->resolved_decl = f
        var *c   = CallExpr::create(self.ctx, at, callee)
        var args = self.list_builder<*Expr>()
        args.push(recv)
        args.freeze_into(&c->args)
        c->instance       = inst
        c->type_          = ty
        c->value_category = Expr::ValueCategory::RValue
        // StmtTyping found it among the argument-dependent candidates, and
        // a hidden friend can only be called unqualified.
        c->via_adl = true
        return c
    }

    /// # the binder

    /// The binders' declarations, initialized from `place`, the element as
    /// an lvalue. `stable`: `place` is the element itself, so `*x` may take
    /// its address; otherwise (a range counter) `*x` points at a copy.
    ///
    /// `for (k, v) in xs` destructures a tuple element the way TupleLowering
    /// destructures a value: the element once, into a hidden local (a
    /// reference to a stable element, with the element's own constness so
    /// `*q` can point into a mutable one; a copy of an unstable one), then
    /// one local per binder off its fields `_i`. The per-binder local is a
    /// field of a local, so it is stable either way.
    priv fn _bind(self,
                  n:      *RangedForStmt,
                  body:   *ListBuilder<*Stmt>,
                  at:     SourceRange,
                  place:  *Expr,
                  stable: bool) {
        if n->bindings.size() == 1 {
            self._bind_one(n->bindings.get(0), body, at, place, stable)

            return
        }

        var *t? = canon_unqual(self.tu.as_value(place->type_))
        if !self.tu.is_tuple(t) {
            kairo::std::ice_fail(
                "IterLowering: a binder list over a non-tuple element; StmtTyping::_bind_list gate failure",
            )
        }

        var elems = self.tu.tuple_elems(t)
        if elems.size() != n->bindings.size() {
            kairo::std::ice_fail(
                "IterLowering: binder count differs from the element's arity; StmtTyping::_bind_list gate failure",
            )
        }

        var *lt? = t
        if stable && place->is_lvalue() {
            var *rt? = if (canon_has_const(place->type_)) => (self.sc->types->qualified(
                           t,
                           QUAL_CONST,
                       ))
                       else => t
            lt = self.sc->types->cxx_lref(rt)
        }

        var *el = self._local(body, at, "e", lt, place)
        for var i: usize = 0; i < n->bindings.size(); ++i {
            var *b = n->bindings.get(i)
            if is_null_addr(b) || b->is_discard {
                continue
            }

            var *fd? = self.tu.tuple_field(t, i)
            if fd == &null {
                kairo::std::ice_fail(
                    "IterLowering: tuple record with fewer fields than its arity",
                )
            }

            var *pi = self.synth.field_of(
                b->range,
                self._use(el, at),
                fd,
                elems[i],
            )

            self._bind_one(b, body, at, pi, true)
        }
    }

    /// `for (k, *v) in m` over `-> yield (*const K, *V)`: the yielded tuple
    /// is named once by reference, and each binder takes its element: over
    /// a pointer element `*v` is the pointer itself and `v` a copy of what
    /// it points at; over a value element (as declared: a `T` that is a
    /// pointer in this instance included), the element as _bind does.
    priv fn _bind_tuple_yield(self,
                              n:    *RangedForStmt,
                              body: *ListBuilder<*Stmt>,
                              at:   SourceRange,
                              got:  *Expr) {
        if n->bindings.size() == 1 { // `for _ in m`: StmtTyping refused any other lone binder.
            return
        }

        var *t?   = canon_unqual(self.tu.as_value(got->type_))
        var elems = self.tu.tuple_elems(t)
        if !self.tu.is_tuple(t) || elems.size() != n->bindings.size() {
            kairo::std::ice_fail(
                "IterLowering: a tuple yield's binders do not match its elements; StmtTyping::_bind_tuple_yield gate failure",
            )
        }

        var forms = self.tu.fn_iter_yield_elems(
            dyn_cast_if_present<FunctionDecl>(self.tu.pattern_of(n->iter_op)),
        )

        if forms.size() != elems.size() {
            kairo::std::ice_fail(
                "IterLowering: a tuple yield whose declaration is not a tuple; StmtTyping::_iter_yield_rule gate failure",
            )
        }

        var *el = self._local(body, at, "e", self.sc->types->cxx_lref(t), got)

        for var i: usize = 0; i < n->bindings.size(); ++i {
            var *b = n->bindings.get(i)
            if is_null_addr(b) || b->is_discard {
                continue
            }

            var *fd? = self.tu.tuple_field(t, i)
            if fd == &null {
                kairo::std::ice_fail(
                    "IterLowering: tuple record with fewer fields than its arity",
                )
            }

            var *pi = self.synth.field_of(
                b->range,
                self._use(el, at),
                fd,
                elems[i],
            )

            var pe: *Type? = null
            if forms[i] != IterYield::Value {
                pe = self.tu.pointee(elems[i])
            }

            if pe == &null {
                self._bind_one(b, body, at, pi, true)
            } else if self._binds_pointer(b) {
                var *vd = cast<VariableDecl>(unwrap!(b->decl))
                vd->init = pi
                body->push(DeclStmt::create(self.ctx, b->range, vd))
            } else {
                self._bind_one(b, body, at, self._deref(pi, pe), true)
            }
        }
    }

    priv fn _bind_one(self,
                      b:      *Binding,
                      body:   *ListBuilder<*Stmt>,
                      at:     SourceRange,
                      place:  *Expr,
                      stable: bool) {
        if b->is_discard {
            return
        }

        if b->shorthand.has(BindingShorthand::Nullable) {
            kairo::std::ice_fail(
                "IterLowering: a nullable binder; NullableTypeLowering owns it",
            )
        }

        var *vd? = dyn_cast_if_present<VariableDecl>(b->decl)
        if vd == &null {
            kairo::std::ice_fail("IterLowering: binder with no declaration")
        }

        if vd->type_ == &null {
            kairo::std::ice_fail(
                "IterLowering: untyped binder; StmtTyping::_bind_one gate failure",
            )
        }

        var as_ptr = b->shorthand.has(BindingShorthand::Pointer)
        if vd->borrows && !as_ptr {
            // A borrowing binder (StmtTyping::_binder_modes) is a reference
            // to const to the element; the `const` is in the type, so the
            // storage keyword would be a second one.
            vd->type_ = self.sc->types->cxx_lref(
                self.sc->types->qualified(canon_unqual(vd->type_), QUAL_CONST),
            )

            vd->storage = StorageClass::Var
            vd->init    = place
        } else if !as_ptr {
            vd->init = if (self._give) => (self._given(place, vd->type_)) else => place
        } else if stable {
            vd->init = self.synth.addr_of(place)
        } else {
            var *copy = self._local(
                body,
                at,
                "v",
                canon_unqual(place->type_),
                place,
            )

            vd->init = self.synth.addr_of(self._use(copy, at))
        }

        vd->init = self.synth.binder_converted(vd, vd->init)

        body->push(DeclStmt::create(self.ctx, b->range, vd))
    }

    /// `place`, a value a generator yielded, as the initializer of a plain
    /// binder of type `bt`. The generator gives each value up when it is
    /// resumed, so a MOVE value is moved into the binder (C++ would copy the
    /// lvalue, and a MOVE record has no copy constructor). A value of a
    /// generic parameter's type moves at the instances that cannot copy it
    /// and is copied at every other (TypeCastExpr::instance_move); a COPY
    /// value is copied, as the binder of every other loop is.
    priv fn _given(self, place: *Expr, bt: *Type?) -> *Expr {
        var *t? = canon_unqual(place->type_)
        if t == &null || bt == &null || canon_unqual(bt) != t {
            return place
        }

        var dep = unwrap!(place->type_)->is_dependent() || unwrap!(place->type_)->is_instantiation_dependent()
        if !dep && !moves_on_pass(self.sc, t) {
            return place
        }

        var *c = self.synth.cast_to(
            place->range,
            place,
            self.sc->types->cxx_rref(t),
            CastMode::Default,
        )

        c->value_category                    = Expr::ValueCategory::XValue
        cast<TypeCastExpr>(c)->instance_move = dep
        return c
    }

    /// The loop over `n`'s `op in (self)` would bind the same binders
    /// through the type's `op in (const self)`: there is one, and no binder
    /// is a mutable safe pointer (`*x`), the one binder only `self` gives.
    priv fn _reads_through_const(self, n: *RangedForStmt) -> bool {
        for var i: usize = 0; i < n->bindings.size(); ++i {
            var *b = n->bindings.get(i)
            if !is_null_addr(b)
                && !b->is_discard
                && !b->is_const
                && b->shorthand.has(BindingShorthand::Pointer)
                && !b->shorthand.has(BindingShorthand::Unsafe) {
                return false
            }
        }

        return self.tu.iteration_form(unwrap!(n->iterable)->type_, true) != &null
    }

    /// A named `*x` / `unsafe *x` binder.
    priv fn _binds_pointer(self, b: *Binding?) -> bool {
        return b != &null
            && !b->is_discard
            && b->decl != &null
            && b->shorthand.has(BindingShorthand::Pointer)
            && !b->shorthand.has(BindingShorthand::Nullable)
    }

    /// # lang-item members

    /// A member of a lang record by name, looked up in the pattern's scope.
    priv fn _lang_member(self, k: WellKnownType, const name: string) -> *Decl {
        var *m? = self.tu.lang_member(k, name)
        if m == &null {
            kairo::std::ice_fail(
                f"IterLowering: '{to_string(k)}' is unbound or has no member '{name}'; Lib/builtin and the lowering disagree",
            )
        }

        return m
    }

    /// The local that holds the generator `init` makes for the loop `n`,
    /// declared on `pre`. Over a generator that may panic it is the local
    /// PanicLowering minted and built the loop's test on
    /// (RangedForStmt::panic_it), declared with the handle type it gave it
    /// (`PanicYield<T, E...>`, or a pointer to one: Compiler/Spec/Panic.md#generators),
    /// which the test reads. Such a loop keeps its generator object: it is not
    /// marked `gen_iter`.
    priv fn _gen_local(self,
                       n:          *RangedForStmt,
                       pre:        *ListBuilder<*Stmt>,
                       at:         SourceRange,
                       const hint: string,
                       gen_ty:     *Type,
                       init:       *Expr,
                       gen_iter:   bool) -> *VariableDecl {
        if n->panic_it == &null {
            var *it = self._local(pre, at, hint, gen_ty, init)
            it->gen_iter = gen_iter
            return it
        }

        var *pit = unwrap!(n->panic_it)
        pit->init      = init
        pit->auto_copy = true
        pre->push(DeclStmt::create(self.ctx, at, pit))
        return pit
    }

    /// The test PanicLowering put at the head of the body of a loop over a
    /// generator that may panic (RangedForStmt::panic_head), moved to
    /// `body`, ahead of the binders: it runs right after a step, and a step
    /// that failed yielded nothing to bind.
    priv fn _gen_panic_head(self, n: *RangedForStmt, body: *ListBuilder<*Stmt>) {
        if n->panic_head == &null {
            return
        }

        var rest  = self.list_builder<*Stmt>()
        var found = false
        for var i: usize = 0; i < n->body->body.size(); ++i {
            if !found && n->body->body[i] == n->panic_head {
                found = true
                continue
            }

            rest.push(n->body->body[i])
        }

        if !found {
            kairo::std::ice_fail(
                "IterLowering: the test of a generator that may panic is not in the loop's body; a pass after PanicLowering replaced it",
            )
        }

        rest.freeze_into(&n->body->body)
        body->push(unwrap!(n->panic_head))
    }

    priv fn _yield_of(self, elem: *Type?) -> *Type {
        var a: [*Type]
        a.push(unwrap!(elem))
        var *t? = self.sc->lang_record(WellKnownType::Yield, &a)
        if t == &null {
            kairo::std::ice_fail("IterLowering: the Yield lang item is unbound")
        }

        return t
    }

    /// # minting

    priv fn _local(self,
                   pre:        *ListBuilder<*Stmt>,
                   at:         SourceRange,
                   const hint: string,
                   ty:         *Type?,
                   init:       *Expr?) -> *VariableDecl {
        var *vd = self.synth.local(at, hint, ty, init)
        pre->push(DeclStmt::create(self.ctx, at, vd))

        return vd
    }

    /// The local that holds `src`, an iterable that is a value, for the
    /// whole loop. A field of a temporary (`make().xs`) is read where it
    /// is, the temporary kept to the end of the loop (_header): an array
    /// has no copy, and a move-only field is not the loop's to take.
    priv fn _held(self, pre: *ListBuilder<*Stmt>, at: SourceRange, src: *Expr) -> *VariableDecl {
        var *vd = self._local(
            pre,
            at,
            "seq",
            canon_unqual(peel_ref(src->type_)),
            src,
        )

        vd->place_ref = src->value_category == Expr::ValueCategory::XValue
            && isa_and_present<ChainExpr>(self.tu.strip_parens(src))
        self._header(vd, src)
        return vd
    }

    /// `vd` takes `src`, an expression of the loop's header: when `src`
    /// can create a temporary, `vd` is marked for SequenceLowering to keep
    /// every one alive until the loop ends (VariableDecl::header_scope). A
    /// pure path, and a list of them, creates none.
    priv fn _header(self, vd: *VariableDecl, src: *Expr?) {
        var *x? = self.tu.strip_parens(src)
        if x == &null || LowerSynth::pure(x) {
            return
        }

        var *l? = dyn_cast<ListLiteralExpr>(x)
        if l != &null {
            var plain = true
            for var i: usize = 0; i < l->elements.size(); ++i {
                if !LowerSynth::pure(l->elements[i]) {
                    plain = false
                }
            }

            if plain {
                return
            }
        }

        vd->header_scope = true
    }

    priv fn _use(self, vd: *VariableDecl?, at: SourceRange) -> *Expr {
        return self.synth.use_of(unwrap!(vd), at, Expr::ValueCategory::LValue)
    }

    priv fn _bool(self) -> *Type? {
        return self.sc->builtin(BuiltinKind::Bool)
    }

    priv fn _usize(self) -> *Type? {
        return self.sc->builtin(BuiltinKind::USize)
    }

    priv fn _cmp(self, at: SourceRange, lhs: *Expr, rhs: *Expr, k: TokenKind) -> *Expr {
        var *b = BinaryOperatorExpr::create(
            self.ctx,
            at,
            lhs,
            rhs,
            self.synth.punct(at, k),
        )

        b->type_          = self._bool()
        b->value_category = Expr::ValueCategory::RValue
        return b
    }

    priv fn _arith(self,
                   at:  SourceRange,
                   lhs: *Expr,
                   rhs: *Expr,
                   k:   TokenKind,
                   ty:  *Type) -> *Expr {
        var *b = BinaryOperatorExpr::create(
            self.ctx,
            at,
            lhs,
            rhs,
            self.synth.punct(at, k),
        )

        b->type_          = ty
        b->value_category = Expr::ValueCategory::RValue
        return b
    }

    priv fn _assign(self, at: SourceRange, lhs: *Expr, rhs: *Expr) -> *Expr {
        var *a = AssignOperatorExpr::create(
            self.ctx,
            at,
            lhs,
            rhs,
            self.synth.punct(at, TokenKind::OpEqual),
        )

        a->type_          = lhs->type_
        a->value_category = Expr::ValueCategory::LValue
        return a
    }

    priv fn _deref(self, e: *Expr, ty: *Type?) -> *Expr {
        var *u = UnaryOperatorExpr::create(
            self.ctx,
            e->range,
            e,
            self.synth.punct(e->range, TokenKind::OpStar),
            UnaryOperatorExpr::Fix::Prefix,
        )

        u->type_          = ty
        u->value_category = Expr::ValueCategory::LValue
        return u
    }

    priv fn _subscript(self, at: SourceRange, base: *Expr?, index: *Expr, ty: *Type?) -> *Expr {
        var *s = SubscriptExpr::create(self.ctx, at, unwrap!(base), index)
        s->type_          = ty
        s->value_category = Expr::ValueCategory::LValue
        return s
    }

    priv fn _expr_stmt(self, e: *Expr) -> *Stmt {
        return ExpressionStmt::create(self.ctx, e->range, e)
    }

    priv fn _block(self, at: SourceRange, @inout stmts: ListBuilder<*Stmt>) -> *CompoundStmt {
        var *c = CompoundStmt::create(self.ctx, at)
        stmts.freeze_into(&c->body)
        return c
    }

    priv fn _while(self, at: SourceRange, cond: *Expr?, body: *ListBuilder<*Stmt>) -> *Stmt {
        return WhileLoopStmt::create(
            self.ctx,
            at,
            unwrap!(cond),
            self._block(at, &*body),
        )
    }
}
