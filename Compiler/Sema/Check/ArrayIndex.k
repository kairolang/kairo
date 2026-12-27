/// --- The Kairo Project ---------------------- Sema/Check/ArrayIndex.k --- ///
///
/// A constant index past the end of a fixed array (SC291E), and a
/// divisor that is 0 at compile time (SC470E).
///
///   \detail
///     `var a: [i32; 2]` then `a[5] = 1` or `return a[7]`: the extent and
///     the index are both known here, and the access can only fail, so it
///     is an error at the index. Left to C++ it would be clang's C047W
///     at best, and the program read or wrote past the array.
///
///     Only a builtin subscript (no `op []`) on a canonical FixedArrayType
///     with a known extent, whose index ConstEval folds to an integer: a
///     generic extent (`[T; N]`), an index that is not a constant and a
///     slice (`a[1..9]`, a RangeExpr) are not this check's.
///
///     Runs after CtorInitCheck, which reports the same mistake in its own
///     terms (SC176E) for an element write that builds an array field and
///     poisons that subscript: a poisoned subscript is skipped here, so the
///     index is reported once.
///
///     Every other builtin subscript of a fixed array is checked at run
///     time (EmitIR::_subscript). This pass marks the ones it proves in
///     range, which need no check (SubscriptExpr::in_bounds): a constant
///     index below the extent, and the binder of an enclosing
///     `for i in lo..hi` / `lo..=hi` whose bounds are constants inside
///     `0..N`, when every mention of the binder in the body is known to be
///     a read (BinderWriteScan::only_reads). A volatile variable's
///     initializer proves neither.
///     A runtime array `a` gets the second proof alone, for
///     `for i in lo..a.size()` with a non-negative constant `lo`: its length
///     is fixed when it is built, so an unwritten `i` indexes `a` in range.
///     The same constant bound proves a shift count: `x << i` needs no mask
///     (BinaryOperatorExpr::no_wrap) when `i` stays below the width of `x`.
///
///     SC363E is the same mistake made with a safe pointer: `p + k` or
///     `p - k` with a constant `k`, where `p` is `&a[c]` for a constant `c`
///     (in place, or the initializer of a local nothing assigns to, takes
///     the mutable address of, or steps), landing before `a[0]` or past one
///     past its end. Uses of a local are judged at the end of the pass,
///     once every write to it in the TU has been seen.
///
///     SC079E at an instance: a list literal that is `[T; N]` with N a
///     value parameter's extent is counted only once N is known. This pass
///     records each such literal under its generic (ExtentLiteral);
///     ExtentInstanceCheck, past Conformance, which makes instances live,
///     counts it at every live instance, with TypeUtil::list_extent_error,
///     the check ExprTyper makes against a known extent.
///
///     A deferred f-string hole is judged at an instance the same way: this
///     pass records it beside the literals, and ExtentInstanceCheck applies
///     the concrete hole's rule (FormatRule) to its type at each instance
///     (SC081E, SC063E).
///
///     Braces on a generic record are typed against one declaration of it.
///     A specialization that serves the instance declares fields of its own:
///     a value for a field it does not have (SC040E) or that its field's
///     type does not take (SC028E), a field left out that has no default
///     there (SC371E) or is read before it is set (SC179E), and a class of
///     its own with a constructor (SC088E) are errors there.
///
///     SC470E: an integer `/` or `%` whose divisor is 0 at compile time, a
///     constant ConstEval folds to 0 or `sizeof` of a zero-sized type, in
///     code no type fact around it rules out. The walk keeps the conditions
///     it is under (`if`, a value `if`, and the statements after an `if`);
///     ConformanceChecking::guard_rules_out decides each, so `if sizeof T == 0
///     { return 0 }` leaves out what follows where T is zero-sized. `sizeof`
///     of a type only an instance knows is recorded with the conditions
///     only an instance decides, and ExtentInstanceCheck judges it at each.
///
///     An instance has only the `eval if` branches it takes, so each site
///     it alone can judge is filed with the branches around it (SiteGuard):
///     those above, the transfers and binder writes MoveCheck left to the
///     instance, and each `try`, whose arms PanicEffectChecking compares.
///
///     What such a branch calls is live by nobody, since the backend
///     instantiates it from the branch, so no live instance judges its
///     holes, divisions and literals. SureCode lists, per generic function,
///     those of its sites and calls that every call of it reaches, and
///     ExtentInstanceCheck follows them from each instance a non-generic
///     use names with a fixed array argument (_follow).
///
///   Phase: CHECK (after ExprTyper and CtorInitCheck); ExtentInstanceCheck
///   in the late checks.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "llvm/ADT/DenseMap.h"
ffi "c++" import "llvm/ADT/DenseSet.h"
ffi "c++" import "Native/Placement.hh" // construct_at, via ArenaCleanups::make
ffi "c++" import "vector"

import AST::ASTSupport::FrozenList
import AST::Context::InstantiationRegistry::{
    ConformanceRow,
    ExtentLiteral,
    GuardKind,
    InstanceEntry,
    InstanceLatch,
    OwnerUse,
    SiteGuard,
    SpecUnsetRead,
    SureSite,
}
import AST::Context::SymbolTable::DeclName
import AST::DeclFacts::{
    decl_extension_of,
    decl_fields,
    decl_is_generic,
    decl_stored_fields,
    decl_type_owner,
    is_global_storage,
    record_keeps_unset,
}
import AST::ExprFacts::{
    callee_decl,
    callee_generic_args,
    explicit_canon_args,
    field_choice,
    given_value,
    init_fields,
    runtime_array_of,
    strip_parens,
    value_arms_of,
    written_value,
}
import AST::Kind::ExprKind::ExprKind
import AST::Kind::StmtKind::StmtKind
import AST::LangItems::FormatKind
import AST::Node::Base::{
    Decl,
    Expr,
    Stmt,
    Type,
}
import AST::Node::CanonicalNodes::{
    BuiltinType,
    LaneQueryType,
    LaneVectorType,
    RecordType,
    builtin_info,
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
    ClassDecl,
    FieldDecl,
    FunctionDecl,
    IntConst,
    StructDecl,
    UnionDecl,
    VariableDecl,
}
import AST::Node::Expressions::{
    AnonInitializerExpr,
    AssignOperatorExpr,
    BinaryOperatorExpr,
    CallExpr,
    IfExpr,
    InitField,
    ListLiteralExpr,
    NamedInitializerExpr,
    RangeExpr,
    SizeOfExpr,
    SubscriptExpr,
    TryCatchExpr,
    TupleLiteralExpr,
    TypeCastExpr,
    UnaryOperatorExpr,
    ValueForm,
}
import AST::Node::PrimaryExpressions::{
    ChainExpr,
    FormatHole,
    NamedIdentExpr,
    StringLiteralExpr,
}
import AST::Node::Statements::{
    CompoundStmt,
    ConditionalStmt,
    DeclStmt,
    IterKind,
    RangedForStmt,
    TryCatchStmt,
}
import AST::Node::Types::{
    FixedArrayType,
    FunctionPointerType,
    MapType,
    NullableType,
    PointerType,
    SetType,
    TupleType,
    TypeExpr,
    VectorType,
}
import AST::Visitor::RecursiveASTVisitor::RecursiveASTVisitor
import AST::ZeroSized::{
    ZstVerdict,
    zst_verdict,
}
import Codegen::Spell::Spell::Speller
import Diagnostic::Code::DiagCode
import Diagnostic::NoteText::named_declared_here
import Diagnostic::Registry::DiagID
import Location::SourceRange::SourceRange
import Memory::ArenaAllocator::ArenaAllocator
import Memory::ArenaCleanups::ArenaCleanups
import Sema::Check::ClassLifecycle::{
    any_drops,
    never_moves,
}
import Sema::Check::Conformance::ConformanceChecking
import Sema::Check::ConstEval::ConstEval
import Sema::Check::ControlFlowAnalysis::leaves_or_suspends
import Sema::Check::EffectPropagation::{
    PanicKnown,
    PanicWalk,
    panic_callee_fn,
    panic_dep,
    panic_generator,
    panic_in_duck,
    panic_set_of_fn,
    panic_yield_step,
    pset_add,
    pset_names,
}
import Sema::Check::FieldNumber::{
    BracePart,
    FieldNumber,
    MOST_TEXTS,
}
import Sema::Check::Move::Scans::BinderWriteScan
import Sema::Check::PanicEffect::PanicEffectChecking
import Sema::Check::ValueSlot::{
    SlotMiss,
    ValueSlot,
}
import Sema::Lower::LowerSynth::LowerSynth
import Sema::Lower::Zst::TempScan
import Sema::Resolve::AccessCheck::AccessCheck
import Sema::Resolve::MemberLookup::MemberLookup
import Sema::Resolve::NameLookup::NameLookup
import Sema::SemaContext::SemaContext
import Sema::Type::ArgumentDeduction::Deduction
import Sema::Type::Conversion::{
    Conversion,
    ImplicitRank,
}
import Sema::Type::FormatRule::FormatRule
import Sema::Type::LaneForm::{
    LaneForm,
    LaneFormKind,
}
import Sema::Type::LaneRules::{
    LaneFormFault,
    LaneIndexSource,
    LaneOps,
    as_lane,
    lane_dependent,
    lane_form_fault,
    lane_form_is_query,
    lane_form_word,
    lane_index_node,
    lane_index_source,
    lane_query_kind,
}
import Sema::Type::OverloadResolution::{
    ArgInfo,
    LitKind,
    OverloadResolution,
    literal_result_of,
    literal_shape_of,
    number_leaves,
}
import Sema::Type::Substitution::Substitution
import Sema::Type::TypeUtil::TypeUtil
import Support::NullAddr::is_null_addr
import Token::TokenKind::TokenKind

pub class ArrayIndexCheck derives RecursiveASTVisitor<ArrayIndexCheck> {
    pub var  sc:  *SemaContext
    priv var _ce: ConstEval
    priv var _tu: TypeUtil
    /// The binders of the bounded range loops seen so far, with the bound
    /// each stays below (`hi`, or `hi + 1` for `..=`), parallel. A binder
    /// is used only inside its own loop's body, so nothing is removed.
    priv var _loop_binder: [*Decl]
    priv var _loop_hi:     [u64]
    /// The binders of `for i in lo..a.size()` over a runtime array `a`,
    /// with `a`'s declaration, parallel: its length never changes, so `i`
    /// indexes `a` in range.
    priv var _rt_binder: [*Decl]
    priv var _rt_array:  [*Decl]
    /// `p + k` on a local `p` (SC363E), judged once the pass has seen every
    /// write: the locals assigned, stepped or taken `&` of (_ptr_written).
    priv var _ptr_site:    [*BinaryOperatorExpr]
    priv var _ptr_written: [*Decl]
    /// The functions and records being walked, innermost last: the
    /// generic a list literal belongs to (_generic_owner).
    priv var _owners: [*Decl]
    /// The conditions the walk is under, innermost last. A zero divisor is
    /// reported only where no type fact among them rules its code out
    /// (_zero_divisor).
    priv var _guard: [SiteGuard]
    /// The transfers and binder writes left to the instance in the functions
    /// seen so far (FunctionDecl::move_reuse_site, binder_write_site), and
    /// the TU's reads of what braces leave unset in a specialization
    /// (SemaContext::spec_unset_reads).
    priv var _moves: llvm::DenseSet<u64>
    /// The holes, divisors and list literals recorded so far, by `site`.
    priv var _sites: llvm::DenseSet<u64>

    fn ArrayIndexCheck(self, sc: *SemaContext) {
        self.sc  = sc
        self._ce = ConstEval(sc)
        self._tu = TypeUtil(sc)
    }

    fn run(self) {
        var *tu? = self.sc->tu
        if tu == &null || tu->program == &null {
            return
        }

        for var i: usize = 0; i < self.sc->spec_unset_reads.size(); ++i {
            self._moves.insert(
                unwrap!(self.sc->spec_unset_reads[i].read) as usize as u64,
            )
        }

        self.run(tu)
        for var i: usize = 0; i < self._ptr_site.size(); ++i {
            self._check_offset(self._ptr_site[i], true)
        }
    }

    /// The fixed array of known extent `e` points into when it is `&a[c]`
    /// with a constant `c` in range, with `c` in `*at`; else null.
    priv fn _array_element(self, e: *Expr?, at: *u64) -> *FixedArrayType? {
        var *u? = dyn_cast_if_present<UnaryOperatorExpr>(
            self._tu.strip_parens(e),
        )

        if u == &null || u->op_token.kind != TokenKind::OpAmp || is_null_addr(u->operand) {
            return &null
        }

        var *s? = dyn_cast_if_present<SubscriptExpr>(
            self._tu.strip_parens(u->operand),
        )

        if s == &null
            || s->resolved_op != &null
            || is_null_addr(s->base)
            || is_null_addr(s->index) {
            return &null
        }

        if s->base->type_ == &null || s->index->kind == ExprKind::RangeExpr {
            return &null
        }

        var *bt? = unwrap!(s->base->type_)->canonical
        if bt == &null {
            bt = s->base->type_
        }

        var *a? = dyn_cast_if_present<FixedArrayType>(canon_unqual(bt))
        if a == &null || !a->has_number() {
            return &null
        }

        var c = self._ce.eval_int(s->index)
        if !c.ok || c.overflow || c.neg || c.mag >= (a->size_bits as u64) {
            return &null
        }

        *at = c.mag
        return a
    }

    /// The local variable `e` names, when it is one this check can follow:
    /// not a global or static, with an initializer.
    priv fn _local_pointer(self, e: *Expr) -> *VariableDecl? {
        var *x? = dyn_cast_if_present<NamedIdentExpr>(self._tu.strip_parens(e))
        if x == &null {
            return &null
        }

        var *v? = dyn_cast_if_present<VariableDecl>(x->resolved_decl)
        if v == &null || v->init == &null || is_global_storage(v) {
            return &null
        }

        return v
    }

    /// The pointer operand of `n`, a builtin `p + k`, `k + p` or `p - k` on
    /// a safe pointer, else null.
    priv fn _pointer_operand(self, n: *BinaryOperatorExpr) -> *Expr? {
        var k = n->op_token.kind
        if n->resolved_op != &null || is_null_addr(n->lhs) || is_null_addr(n->rhs) {
            return &null
        }

        if k != TokenKind::OpPlus && k != TokenKind::OpMinus {
            return &null
        }

        if self._safe_pointer(n->lhs) {
            return n->lhs
        }

        if k == TokenKind::OpPlus && self._safe_pointer(n->rhs) {
            return n->rhs
        }

        return &null
    }

    priv fn _safe_pointer(self, e: *Expr?) -> bool {
        if e == &null || e->type_ == &null || unwrap!(e->type_)->canonical == &null {
            return false
        }

        var *p? = dyn_cast_if_present<PointerType>(canon_unqual(unwrap!(e->type_)->canonical))
        return p != &null && !p->is_unsafe_ptr
    }

    /// Reports `n` when its constant offset leaves the array its pointer is
    /// an element of. `through_local`: the pointer may be a local whose
    /// initializer is the element (only once its writes are known).
    priv fn _check_offset(self, n: *BinaryOperatorExpr, through_local: bool) {
        var *p? = self._pointer_operand(n)
        if p == &null {
            return
        }

        var *ke = if (p == n->lhs) => (n->rhs) else => n->lhs
        var kc  = self._ce.eval_int(ke)
        if !kc.ok || kc.overflow {
            return
        }

        var at:      u64 = 0
        var *origin?     = p
        var *a?          = self._array_element(p, &at)
        if a == &null && through_local {
            var *v? = self._local_pointer(p)
            if v == &null {
                return
            }

            for var i: usize = 0; i < self._ptr_written.size(); ++i {
                if self._ptr_written[i] == v {
                    return
                }
            }

            origin = v->init
            a      = self._array_element(v->init, &at)
        }

        if a == &null {
            return
        }

        var len = a->size_bits as u64
        var k   = kc.mag as i128
        if kc.neg != (n->op_token.kind == TokenKind::OpMinus) {
            k = -k
        }

        var r = (at as i128) + k
        if r >= 0 && r <= (len as i128) {
            return
        }

        var rc = IntConst()
        rc.ok  = true
        rc.neg = r < 0
        var m = if (rc.neg) => (-r) else => r
        rc.mag = if (m > (u64::MAX as i128)) => (u64::MAX) else => (m as u64)
        var b = self.sc->diag->report(
            DiagID::SC363E,
            n->range.start,
            f"offset {self._ce.str(rc)} is outside '{self._tu.str(a)}', which allows 0 to {len}",
        )

        b.first(n->range)
        b.note(
            unwrap!(origin)->range.start,
            f"the pointer is element {at} of the array, here",
        )->child_first(origin->range)
        b.emit()
    }

    /// A builtin shift of a `t` whose count is the binder of a recorded loop
    /// that stays below the width of `t`: the count needs no mask (no_wrap).
    priv fn _binder_count(self, k: TokenKind, count: *Expr?, t: *Type?) -> bool {
        if k != TokenKind::OpLessLess
            && k != TokenKind::OpGreaterGreater
            && k != TokenKind::OpLessLessEqual
            && k != TokenKind::OpGreaterGreaterEqual {
            return false
        }

        var *v? = self._tu.as_value(t)
        if v == &null || count == &null {
            return false
        }

        var w = self._tu.int_bits(unwrap!(v))
        return w != 0 && self._binder_bound(unwrap!(count)) <= w as u64
    }

    /// `p + k` on a safe pointer: judged now when the pointer is written in
    /// place, at the end of the pass when it is a local.
    fn visit_binary_operator_expr(self, n: *BinaryOperatorExpr) -> bool {
        self._zst_diff_site(n)

        if n->resolved_op == &null {
            self._zero_divisor(n, n->op_token.kind, n->rhs, n->type_)
            if self._binder_count(n->op_token.kind, n->rhs, n->type_) {
                n->no_wrap = true
            }
        }

        var *p? = self._pointer_operand(n)

        if p == &null {
            return true
        }

        var at: u64 = 0
        if self._array_element(p, &at) != &null {
            self._check_offset(n, false)
        } else if self._local_pointer(p) != &null {
            self._ptr_site.push(n)
        }

        return true
    }

    /// `p - q` in a generic body on pointers whose pointee an instance
    /// decides: recorded for ExtentInstanceCheck, which reports SC404E at an
    /// instance where it is zero-sized (Operator.k reports a known one).
    priv fn _zst_diff_site(self, n: *BinaryOperatorExpr) {
        if n->op_token.kind != TokenKind::OpMinus
            || n->resolved_op != &null
            || is_null_addr(n->lhs)
            || is_null_addr(n->rhs) {
            return
        }

        var *lp? = self._pointer_type(n->lhs)
        var *rp? = self._pointer_type(n->rhs)
        if lp == &null || rp == &null || zst_verdict(lp->pointee) != ZstVerdict::PerInstance {
            return
        }

        var *o? = self._generic_owner()
        if o == &null {
            return
        }

        var x = ExtentLiteral()
        x.owner = o
        x.type_    = unwrap!(n->lhs->type_)->canonical
        x.at       = n->range
        x.zst_diff = true
        self._record(&x, n as usize as u64)
    }

    priv fn _pointer_type(self, e: *Expr) -> *PointerType? {
        if e->type_ == &null || unwrap!(e->type_)->canonical == &null {
            return &null
        }

        return dyn_cast_if_present<PointerType>(canon_unqual(unwrap!(e->type_)->canonical))
    }

    /// A local written after its initializer, which then says nothing of
    /// where it points.
    priv fn _written(self, place: *Expr) {
        var *x? = dyn_cast_if_present<NamedIdentExpr>(
            self._tu.strip_parens(place),
        )

        if x != &null && x->resolved_decl != &null && self._safe_pointer(place) {
            self._ptr_written.push(unwrap!(x->resolved_decl))
        }
    }

    fn visit_assign_operator_expr(self, n: *AssignOperatorExpr) -> bool {
        if n->resolved_op == &null && !is_null_addr(n->lhs) {
            self._zero_divisor(n, n->op_token.kind, n->rhs, n->lhs->type_)
            if self._binder_count(n->op_token.kind, n->rhs, n->lhs->type_) {
                n->no_wrap = true
            }
        }

        self._written(n->lhs)
        return true
    }

    fn visit_unary_operator_expr(self, n: *UnaryOperatorExpr) -> bool {
        var k = n->op_token.kind
        if k == TokenKind::OpPlusPlus
            || k == TokenKind::OpMinusMinus
            || k == TokenKind::OpAmp && !n->const_addr {
            self._written(n->operand)
        }

        return true
    }

    /// Records `for i in lo..hi` whose binder stays inside `lo..hi`: both
    /// bounds constants, `lo` not negative, and the body never writes `i`.
    fn visit_ranged_for_stmt(self, n: *RangedForStmt) -> bool {
        if n->iter_kind != IterKind::RangeLit || n->bindings.size() != 1 || is_null_addr(n->body) {
            return true
        }

        var *vd? = n->bindings.get(0)->decl
        var *r? = dyn_cast_if_present<RangeExpr>(
            self._tu.strip_parens(n->iterable),
        )

        if vd == &null || r == &null || r->begin == &null || r->end == &null {
            return true
        }

        var lo = self._ce.value_of(r->begin)
        if !lo.ok || lo.overflow || lo.neg {
            return true
        }

        var rt: *Decl? = null
        if !r->is_inclusive {
            rt = self._ce.runtime_size_of(r->end)
        }

        var hi = self._ce.value_of(r->end)
        if rt == &null
            && (!hi.ok || hi.overflow || hi.neg || (r->is_inclusive && hi.mag == u64::MAX)) {
            return true
        }

        if !BinderWriteScan::only_reads(self.sc, unsafe (vd as *Decl), n->body) {
            return true
        }

        if rt != &null {
            self._rt_binder.push(vd)
            self._rt_array.push(unwrap!(rt))
            return true
        }

        self._loop_binder.push(vd)
        self._loop_hi.push(if (r->is_inclusive) => (hi.mag + 1) else => hi.mag)

        return true
    }

    /// The bound `e` stays below when it names a recorded loop binder,
    /// else u64::MAX.
    priv fn _binder_bound(self, e: *Expr) -> u64 {
        var *x? = dyn_cast_if_present<NamedIdentExpr>(self._tu.strip_parens(e))
        if x == &null || x->resolved_decl == &null {
            return u64::MAX
        }

        for var i: usize = 0; i < self._loop_binder.size(); ++i {
            if self._loop_binder[i] == x->resolved_decl {
                return self._loop_hi[i]
            }
        }

        return u64::MAX
    }

    /// `a[i]` with `i` the binder of a recorded `for i in lo..a.size()`.
    priv fn _rt_in_range(self, n: *SubscriptExpr) -> bool {
        var *a? = dyn_cast_if_present<NamedIdentExpr>(
            self._tu.strip_parens(n->base),
        )

        var *i? = dyn_cast_if_present<NamedIdentExpr>(
            self._tu.strip_parens(n->index),
        )

        if a == &null || i == &null || a->resolved_decl == &null || i->resolved_decl == &null {
            return false
        }

        for var k: usize = 0; k < self._rt_binder.size(); ++k {
            if self._rt_binder[k] == i->resolved_decl && self._rt_array[k] == a->resolved_decl {
                return true
            }
        }

        return false
    }

    fn visit_subscript_expr(self, n: *SubscriptExpr) -> bool {
        if n->resolved_op != &null
            || n->is_poisoned()
            || is_null_addr(n->index)
            || is_null_addr(n->base) {
            return true
        }

        if n->base->type_ == &null || n->index->kind == ExprKind::RangeExpr {
            return true
        }

        var *bt? = unwrap!(n->base->type_)->canonical
        if bt == &null {
            bt = n->base->type_
        }

        bt = canon_unqual(bt)
        if runtime_array_of(bt) != &null {
            if self._rt_in_range(n) {
                n->in_bounds = true
            }

            return true
        }

        // A lane vector or mask indexes its lanes like an array of N.
        var len: u64 = 0
        var unit     = "elements"
        if isa_and_present<LaneVectorType>(bt) {
            len  = cast<LaneVectorType>(unwrap!(bt))->lanes as u64
            unit = "lanes"
        } else {
            if bt == &null || !isa<FixedArrayType>(bt) {
                return true
            }

            var *a = cast<FixedArrayType>(bt)
            if !a->has_number() {
                return true
            }

            len = a->size_bits
        }

        var c = self._ce.eval_int(n->index)
        if !c.ok || c.overflow {
            if self._binder_bound(n->index) <= (len as u64) {
                n->in_bounds = true
            }

            return true
        }

        if (!c.neg) && c.mag < (len as u64) {
            // the element read is the one the run time computes
            var v = self._ce.value_of(n->index)
            n->in_bounds = v.ok && !v.overflow && !v.neg && v.mag < (len as u64)
            return true
        }

        var b = self.sc->diag->report(
            DiagID::SC291E,
            n->index->range.start,
            f"index {self._ce.str(c)} is out of range for '{self._tu.str(bt)}', which has {len} {unit}",
        )

        b.first(n->index->range)
        b.emit()
        return true
    }

    /// # zero divisors

    /// An integer `/` or `%` (`k`, or its compound form) whose divisor
    /// `rhs` is zero at compile time, in code no type fact around it rules
    /// out (`if sizeof T == 0 { return 0 }`, an `eval if` left for the
    /// instance): SC470E. Zero is a divisor ConstEval folds to 0, or
    /// `sizeof` of a zero-sized type; `sizeof` of a type only an instance
    /// knows is recorded for ExtentInstanceCheck. A float divided by 0 is
    /// IEEE's infinity or NaN, never this.
    priv fn _zero_divisor(self, n: *Expr, k: TokenKind, rhs: *Expr?, t: *Type?) {
        if k != TokenKind::OpSlash
            && k != TokenKind::OpPercent
            && k != TokenKind::OpSlashEqual
            && k != TokenKind::OpPercentEqual {
            return
        }

        if n->is_poisoned() || rhs == &null || is_null_addr(rhs) || rhs->is_poisoned() {
            return
        }

        var *v? = self._tu.as_value(t)
        if v == &null || !self._tu.is_integer(v) {
            return
        }

        var x: *Type? = null
        var c         = self._ce.eval_int(rhs)
        if !c.ok || c.overflow || c.mag != (0 as u64) {
            var *s? = dyn_cast_if_present<SizeOfExpr>(
                self._tu.strip_parens(rhs),
            )

            if s == &null || is_null_addr(s->type_arg) {
                return
            }

            x = if (s->type_arg->canonical != &null) => (s->type_arg->canonical) else => s->type_arg
            if unwrap!(x)->is_dependent() || unwrap!(x)->is_instantiation_dependent() {
                self._record_divisor(n, rhs, unwrap!(x))
                return
            }

            if !self._tu.is_zero_sized(x) {
                return
            }
        }

        var cc = ConformanceChecking(self.sc)
        var d  = Deduction(self.sc, &null)
        for var i: usize = 0; i < self._guard.size(); ++i {
            if cc.guard_rules_out(&self._guard[i], &d) == 1 {
                return
            }
        }

        var what = zero_division_word(n)
        var msg  = f"integer {what} by zero: the divisor is 0"
        if x != &null {
            var xs = self._tu.str(x)
            msg = f"integer {what} by zero: 'sizeof {xs}' is 0"
        }

        var b = self.sc->diag->report(
            DiagID::SC470E,
            rhs->range.start,
            msg.copy(),
        )

        if x != &null {
            b.first(rhs->range, f"'{self._tu.str(x)}' is zero-sized")
        } else {
            b.first(rhs->range, "this divisor is 0")
            var *nd? = self._tu.name_decl(self._tu.strip_parens(rhs))
            if nd != &null && nd->range.is_valid() {
                b.note(
                    nd->range.start,
                    named_declared_here(self._tu.decl_name(nd)),
                )
            }
        }

        b.emit()
    }

    /// `n`, dividing by `sizeof x` with `x` known only to an instance,
    /// recorded under its generic for ExtentInstanceCheck: the division,
    /// and each guard around it that only an instance decides. Nothing
    /// when a guard rules it out for every instance.
    priv fn _record_divisor(self, n: *Expr, rhs: *Expr, x: *Type) {
        var *o? = self._generic_owner()
        if o == &null || is_null_addr(self.sc->instances) {
            return
        }

        var site = ExtentLiteral()
        site.owner = o
        site.type_ = x
        site.at    = rhs->range
        site.div   = n
        site.site  = n as usize as u64
        var cc                = ConformanceChecking(self.sc)
        var d                 = Deduction(self.sc, &null)
        var open: [SiteGuard]
        for var i: usize = 0; i < self._guard.size(); ++i {
            var r = cc.guard_rules_out(&self._guard[i], &d)
            if r == 1 {
                return
            }

            if r < 0 {
                open.push(self._guard[i])
            }
        }

        self._sites.insert(site.site)
        self.sc->instances->add_extent_literal(site)
        for var j: usize = 0; j < open.size(); ++j {
            open[j].owner = o
            self.sc->instances->add_site_guard(site.site, open[j])
        }
    }

    /// Files `x`, judged at each instance of its owner, under `node` with
    /// the `eval if` branches around it.
    priv fn _record(self, x: *ExtentLiteral, node: u64) {
        x->site = node
        for var i: usize = 0; i < self._owners.size(); ++i {
            var *f? = dyn_cast<FunctionDecl>(self._owners[i])
            if f != &null && f->requires_clause != &null {
                x->member = f
            }
        }

        self._file_branches(node, x->owner)
        self.sc->instances->add_extent_literal(*x)
    }

    /// The `eval if` branches the walk is in, filed under `node`, a site in
    /// generic `o` that only an instance can judge.
    priv fn _file_branches(self, node: u64, o: *Decl?) {
        if o == &null || is_null_addr(self.sc->instances) {
            return
        }

        for var i: usize = 0; i < self._guard.size(); ++i {
            if self._guard[i].eval_if {
                var g = self._guard[i]
                g.owner = o
                self.sc->instances->add_site_guard(node, g)
            }
        }
    }

    fn visit_expr(self, n: *Expr) -> bool {
        var node = n as usize as u64
        if self._guard.size() > 0 && self._moves.contains(node) {
            self._file_branches(node, self._generic_owner())
        }

        return true
    }

    fn visit_try_catch_stmt(self, n: *TryCatchStmt) -> bool {
        self._file_branches(n as usize as u64, self._generic_owner())
        return true
    }

    fn visit_try_catch_expr(self, n: *TryCatchExpr) -> bool {
        self._file_branches(n as usize as u64, self._generic_owner())
        return true
    }

    priv fn _push_guard(self, c: *Expr?, k: GuardKind, at: *Stmt?, eval_if: bool = false) {
        if c == &null || is_null_addr(c) {
            return
        }

        var g = SiteGuard()
        g.kind    = k
        g.cond    = c
        g.stmt    = at
        g.eval_if = eval_if
        self._guard.push(g)
    }

    priv fn _pop_guards(self, to: usize) {
        while self._guard.size() > to {
            self._guard.pop()
        }
    }

    /// Each branch under its condition.
    fn traverse_conditional_stmt(self, n: *ConditionalStmt) -> *ConditionalStmt {
        if self.walkup_conditional_stmt(n) == false {
            return n
        }

        var depth = self._guard.size()
        if !is_null_addr(n->cond) {
            self.dispatch_expr(n->cond)
        }

        self._push_guard(n->cond, GuardKind::WhenTrue, &null, n->is_eval)
        self.traverse_block(n->then_)
        self._pop_guards(depth)
        if n->else_ != &null {
            self._push_guard(n->cond, GuardKind::WhenFalse, &null, n->is_eval)
            self.dispatch_stmt(n->else_)
            self._pop_guards(depth)
        }

        return n
    }

    /// The statements after an `if` run only on a path out of it: under an
    /// After guard to the end of the block, or to a `label!`, which a
    /// `jump!` may reach from anywhere.
    fn traverse_compound_stmt(self, n: *CompoundStmt) -> *CompoundStmt {
        if self.walkup_compound_stmt(n) == false {
            return n
        }

        var depth = self._guard.size()
        for var i: usize = 0; i < n->body.size(); i++ {
            if self.stop {
                break
            }

            var *st = *n->body.get(i)
            if is_null_addr(st) {
                continue
            }

            if st->kind == StmtKind::LabelIntrinsicStmt {
                self._pop_guards(depth)
            }

            self.dispatch_stmt(st)
            var *c? = dyn_cast<ConditionalStmt>(st)
            if c != &null {
                self._push_guard(c->cond, GuardKind::After, st)
            }
        }

        self._pop_guards(depth)
        return n
    }

    /// `body` under `cond`; then, for the arms after it, `cond` is false.
    priv fn _arm(self, cond: *Expr?, body: *Expr?) {
        var at = self._guard.size()
        self._push_guard(cond, GuardKind::WhenTrue, &null)
        if body != &null && !is_null_addr(body) {
            self.dispatch_expr(body)
        }

        if self._guard.size() > at {
            self._guard[at].kind = GuardKind::WhenFalse
        }
    }

    /// Each arm of a value `if` under its condition and the false ones
    /// before it.
    fn traverse_if_expr(self, n: *IfExpr) -> *IfExpr {
        if self.walkup_if_expr(n) == false {
            return n
        }

        var depth = self._guard.size()
        if !is_null_addr(n->condition) {
            self.dispatch_expr(n->condition)
        }

        self._arm(n->condition, n->then_expr)
        for var i: usize = 0; i < n->else_ifs.size() && !self.stop; i++ {
            var *arm = n->else_ifs.get(i)
            if !is_null_addr(arm->condition) {
                self.dispatch_expr(arm->condition)
            }

            self._arm(arm->condition, arm->body)
        }

        if !self.stop && !is_null_addr(n->else_expr) {
            self.dispatch_expr(n->else_expr)
        }

        self._pop_guards(depth)
        return n
    }

    /// # list literals over a value-parameter extent

    fn traverse_function_decl(self, n: *FunctionDecl) -> *FunctionDecl {
        self._owners.push(n)
        for var i: usize = 0; i < n->move_reuse_site.size(); ++i {
            self._moves.insert(n->move_reuse_site[i] as usize as u64)
        }

        for var i: usize = 0; i < n->move_reuse_read.size(); ++i {
            self._moves.insert(n->move_reuse_read[i] as usize as u64)
        }

        for var i: usize = 0; i < n->binder_write_site.size(); ++i {
            self._moves.insert(n->binder_write_site[i] as usize as u64)
        }

        var *r = RecursiveASTVisitor<ArrayIndexCheck>::traverse_function_decl(
            self,
            n,
        )

        // A call of an async function or a generator runs none of its body, and
        // a C++ exception may leave an `@unwind` function at any expression.
        if decl_is_generic(n)
            && !n->is_async()
            && !panic_generator(&self._tu, n)
            && n->no_unwind
            && !is_null_addr(self.sc->instances) {
            var sure = SureCode(&self._sites, &self._tu, n->is_panic())
            sure.walk(n)
            if sure.found.size() > 0 {
                self.sc->instances->set_sure_sites(
                    unwrap!(NameLookup::representative(n)),
                    sure.found,
                )
            }
        }

        self._owners.pop()
        return r
    }

    fn traverse_class_decl(self, n: *ClassDecl) -> *ClassDecl {
        self._owners.push(n)
        var *r = RecursiveASTVisitor<ArrayIndexCheck>::traverse_class_decl(
            self,
            n,
        )

        self._owners.pop()
        return r
    }

    fn traverse_struct_decl(self, n: *StructDecl) -> *StructDecl {
        self._owners.push(n)
        var *r = RecursiveASTVisitor<ArrayIndexCheck>::traverse_struct_decl(
            self,
            n,
        )

        self._owners.pop()
        return r
    }

    fn traverse_union_decl(self, n: *UnionDecl) -> *UnionDecl {
        self._owners.push(n)
        var *r = RecursiveASTVisitor<ArrayIndexCheck>::traverse_union_decl(
            self,
            n,
        )

        self._owners.pop()
        return r
    }

    /// The innermost generic around the walk, as an instance entry names
    /// it (its representative): a generic function, or the generic record
    /// a field or method belongs to, an out-of-line method's included. A
    /// local function's body is instantiated with its enclosing generic. A
    /// plain record inside a generic has instances of its own, only where it
    /// is used: not the enclosing generic's.
    ///
    /// With `braces`, for the owner braces are judged by, such a record's are
    /// the enclosing generic's too, and a generic extension's method is a
    /// generic of its own: its instances carry the extension's arguments.
    priv fn _generic_owner(self, braces: bool = false) -> *Decl? {
        var i = self._owners.size()
        while i > 0 {
            i -= 1
            var *d = self._owners[i]
            if decl_is_generic(d) || braces && decl_is_generic(decl_extension_of(d)) {
                return NameLookup::representative(d)
            }

            if !braces && !isa<FunctionDecl>(d) {
                return &null
            }

            var *o? = decl_type_owner(d)
            if o != &null && decl_is_generic(o) {
                return NameLookup::representative(o)
            }
        }

        return &null
    }

    /// A member named through a `: type` parameter binds at no tree, so its
    /// access rule is the instance's: filed per step for ExtentInstanceCheck,
    /// with the `eval if` branches around it.
    fn visit_chain_expr(self, n: *ChainExpr) -> bool {
        var *o? = self._generic_owner()
        if o == &null || n->is_poisoned() || is_null_addr(self.sc->instances) {
            return true
        }

        var any = false
        for var i: usize = 0; !any && i < n->steps.size(); ++i {
            var *st = n->steps.get(i)
            any = !is_null_addr(st) && st->resolved_decl == &null && st->name != &null
        }

        if !any {
            return true
        }

        var ac = AccessCheck(self.sc)
        for var i: usize = 0; i < n->steps.size(); ++i {
            var *t? = ac.deferred_through(n, i)
            if t == &null {
                continue
            }

            var *st = n->steps.get(i)
            var x   = ExtentLiteral()
            x.owner    = o
            x.type_    = t
            x.at       = st->range
            x.access   = st->name
            x.use_site = self._owners[self._owners.size() - 1]
            self._record(&x, st as usize as u64)
        }

        return true
    }

    /// A deferred f-string hole (FormatHole::dep): its formatter is the
    /// instance's, so it is recorded for ExtentInstanceCheck. An untyped
    /// one has no type to substitute and is left to C++.
    fn visit_string_literal_expr(self, n: *StringLiteralExpr) -> bool {
        if !n->is_format()
            || is_null_addr(self.sc->instances)
            || n->fmt_holes.size() != n->parts.size() {
            return true
        }

        for var i: usize = 0; i < n->fmt_holes.size(); ++i {
            var *h = n->fmt_holes.get(i)
            if !h->deferred || h->dep == &null {
                continue
            }

            var *o? = self._generic_owner()
            if o == &null {
                return true
            }

            var x = ExtentLiteral()
            x.owner = o
            x.type_ = h->dep
            x.at    = n->parts[i]->range
            x.hole  = true
            self._sites.insert(n->parts[i] as usize as u64)
            self._record(&x, n->parts[i] as usize as u64)
        }

        return true
    }

    /// `n` calls a member of a value nothing types here: whether it panics is
    /// the instance's to say. A duck body's calls are C++'s to refuse
    /// (LowerTargets::nopanic_call).
    priv fn _untyped_call(self, n: *CallExpr) {
        var *ch? = dyn_cast<ChainExpr>(n->callee)
        if n->type_ != &null || ch == &null || ch->steps.size() == 0 {
            return
        }

        var *st = ch->steps.get(ch->steps.size() - 1)
        var *o? = self._generic_owner()
        if st->resolved_decl != &null
            || st->name == &null
            || ch->receiver_type() != &null
            || o == &null
            || panic_in_duck(unwrap!(o)) {
            return
        }

        var x = ExtentLiteral()
        x.owner        = o
        x.at           = n->range
        x.untyped_call = n
        self._record(&x, n as usize as u64)
    }

    /// A lane form whose lane rules wait for the instance: its type
    /// argument, written or the first argument's that a type parameter
    /// fixes, and the call are recorded for ExtentInstanceCheck.
    fn visit_call_expr(self, n: *CallExpr) -> bool {
        if n->is_poisoned() || is_null_addr(self.sc->instances) {
            return true
        }

        self._untyped_call(n)
        var k = lane_query_kind(n)
        if k == LaneFormKind::Unknown || k == LaneFormKind::IsVector || k == LaneFormKind::IsMask {
            return true
        }

        if k == LaneFormKind::Shuffle {
            self._shuffle_indices(n)
        }

        var v:      *Type?  = null
        var *gargs?         = callee_generic_args(n->callee)
        var targs:  [*Type]
        if gargs != &null && unwrap!(gargs)->size() == 1 && explicit_canon_args(unwrap!(gargs), &targs) {
            v = targs[0]
        } else {
            // form_waits' choice: the first argument a lane type or a type
            // parameter fixes.
            for var i: usize = 0; v == &null && i < n->args.size(); ++i {
                var *t? = n->args[i]->type_
                if as_lane(t) != &null {
                    return true
                }

                if lane_dependent(t) {
                    v = t
                }
            }
        }

        if !lane_dependent(v) {
            return true
        }

        var *o? = self._generic_owner()
        if o == &null {
            return true
        }

        var x = ExtentLiteral()
        x.owner = o
        x.type_     = if (unwrap!(v)->canonical != &null) => (unwrap!(v)->canonical) else => v
        x.at        = n->range
        x.lane_form = (k as u8) + 1
        x.lane_call = n
        self._record(&x, n as usize as u64)
        return true
    }

    /// `__builtin_simd_lane<V>` or `__builtin_simd_mask<V>` as a generic's
    /// parameter, result or local type: a type-argument error at an instance where V is
    /// no lane vector or mask, recorded for ExtentInstanceCheck.
    fn visit_function_decl(self, n: *FunctionDecl) -> bool {
        for var i: usize = 0; i < n->params.size(); ++i {
            var *p = *n->params.get(i)
            if !is_null_addr(p) {
                self._lane_query_type(
                    p->type_,
                    p->name.range,
                    p as usize as u64,
                )
            }
        }

        self._lane_query_type(n->return_type, n->name.range, n as usize as u64)
        return true
    }

    fn visit_variable_decl(self, n: *VariableDecl) -> bool {
        self._lane_query_type(n->type_, n->name.range, n as usize as u64)
        self._written_array_size(n->type_, n as usize as u64)
        return true
    }

    fn visit_field_decl(self, n: *FieldDecl) -> bool {
        self._written_array_size(n->type_, n as usize as u64)
        return true
    }

    /// `[T; N]` written as a declared type (an inferred one comes from the
    /// literal that gives it, recorded there): see _record_array_size.
    priv fn _written_array_size(self, t: *Type?, node: u64) {
        var *w? = dyn_cast_if_present<FixedArrayType>(t)
        if w == &null || w->size_expr == &null {
            return
        }

        self._record_array_size(t, unwrap!(w->size_expr)->range, node)
    }

    /// A fixed array of known length whose size is not known in the generic
    /// body (a dependent element, or a length that is a value parameter) is
    /// recorded for ExtentInstanceCheck, which judges it at each instance
    /// with TypeUtil::array_too_large. `at` is its length.
    priv fn _record_array_size(self, t: *Type?, at: SourceRange, node: u64) {
        if t == &null || is_null_addr(self.sc->instances) {
            return
        }

        var *c? = canon_unqual(
            if (unwrap!(t)->canonical != &null) => (unwrap!(t)->canonical) else => t,
        )

        var *a? = dyn_cast_if_present<FixedArrayType>(c)
        if a == &null || a->is_incomplete || a->runtime_extent {
            return
        }

        var *el? = canon_unqual(
            if (a->element->canonical != &null) => (a->element->canonical) else => a->element,
        )

        if a->extent_param == &null
            && (el == &null || !(el->is_dependent() || el->is_instantiation_dependent())) {
            return
        }

        var *o? = self._generic_owner()
        if o == &null {
            return
        }

        var x = ExtentLiteral()
        x.owner      = o
        x.type_      = a
        x.at         = at
        x.array_size = true
        self._record(&x, node)
    }

    priv fn _lane_query_type(self, t: *Type?, at: SourceRange, node: u64) {
        if t == &null || is_null_addr(self.sc->instances) {
            return
        }

        var *c? = if (unwrap!(t)->canonical != &null) => (unwrap!(t)->canonical) else => t
        var *o? = self._generic_owner()
        if o == &null {
            return
        }

        self._lane_queries_in(canon_unqual(c), at, unwrap!(o), node)
    }

    /// Records each lane query over a type parameter in `t`: at the top, or nested
    /// in a pointer target, a nullable, an array or container element, a tuple, a
    /// function value's signature or a generic argument. A nested one reaches the
    /// backend at a non-lane instance exactly as a top-level one does. `node`:
    /// the declaration of that type.
    priv fn _lane_queries_in(self, t: *Type?, at: SourceRange, o: *Decl, node: u64) {
        if t == &null || !lane_dependent(t) {
            return
        }

        var *u? = canon_unqual(t)
        var *q? = dyn_cast_if_present<LaneQueryType>(u)
        if q != &null {
            if !lane_dependent(q->base) {
                return
            }

            var x = ExtentLiteral()
            x.owner = o
            x.type_ = q->base
            x.at    = at
            x.lane_form = (if (q->is_mask) => (LaneFormKind::Mask)
                           else => LaneFormKind::Lane) as u8 + 1
            self._record(&x, node)
            return
        }

        var kids: [*Type?]
        if isa_and_present<PointerType>(u) {
            kids.push(cast<PointerType>(unwrap!(u))->pointee)
        } else if isa_and_present<NullableType>(u) {
            kids.push(cast<NullableType>(unwrap!(u))->inner)
        } else if isa_and_present<FixedArrayType>(u) {
            kids.push(cast<FixedArrayType>(unwrap!(u))->element)
        } else if isa_and_present<VectorType>(u) {
            kids.push(cast<VectorType>(unwrap!(u))->element)
        } else if isa_and_present<SetType>(u) {
            kids.push(cast<SetType>(unwrap!(u))->element)
        } else if isa_and_present<MapType>(u) {
            kids.push(cast<MapType>(unwrap!(u))->key)
            kids.push(cast<MapType>(unwrap!(u))->value)
        } else if isa_and_present<TupleType>(u) {
            var *tt = cast<TupleType>(unwrap!(u))
            for var i: usize = 0; i < tt->elements.size(); ++i {
                kids.push(tt->elements[i])
            }
        } else if isa_and_present<FunctionPointerType>(u) {
            var *ft = cast<FunctionPointerType>(unwrap!(u))
            for var i: usize = 0; i < ft->params.size(); ++i {
                kids.push(ft->params[i])
            }

            kids.push(ft->return_type)
        } else if isa_and_present<RecordType>(u) {
            var *rt = cast<RecordType>(unwrap!(u))
            for var i: usize = 0; i < rt->args.size(); ++i {
                kids.push(rt->args[i])
            }
        }

        for var i: usize = 0; i < kids.size(); ++i {
            self._lane_queries_in(kids[i], at, o, node)
        }
    }

    /// The indices of a shuffle that name a generic value parameter
    /// each recorded with its value node and `2N` (`count`, 0 when
    /// the operands' type is a type parameter): an instance's argument is
    /// checked for range there.
    priv fn _shuffle_indices(self, n: *CallExpr) {
        var *ix? = dyn_cast_if_present<ListLiteralExpr>(
            strip_parens(n->args[2]),
        )

        if ix == &null {
            return
        }

        var *o? = self._generic_owner()
        if o == &null {
            return
        }

        var *v? = as_lane(n->args[0]->type_)
        for var i: usize = 0; i < ix->elements.size(); ++i {
            var *el = ix->elements[i]
            if lane_index_source(el, 0) != LaneIndexSource::ValueParam {
                continue
            }

            var *node? = lane_index_node(self.sc, el, 0)
            if node == &null || !unwrap!(node)->is_dependent() {
                continue
            }

            var x = ExtentLiteral()
            x.owner      = o
            x.type_      = node
            x.count      = if (v != &null) => ((v->lanes as usize) * 2) else => 0
            x.at         = el->range
            x.lane_form  = (LaneFormKind::Shuffle as u8) + 1
            x.lane_call  = n
            x.lane_index = true
            self._record(&x, el as usize as u64)
        }
    }

    fn visit_named_initializer_expr(self, n: *NamedInitializerExpr) -> bool {
        self._dependent_braces(n)
        return true
    }

    fn visit_anon_initializer_expr(self, n: *AnonInitializerExpr) -> bool {
        self._dependent_braces(n)
        return true
    }

    /// Braces on a record type only an instance knows, recorded for
    /// ExtentInstanceCheck when a specialization may serve it, or when they
    /// leave out a field whose type the instance decides
    priv fn _dependent_braces(self, n: *Expr) {
        if n->is_poisoned() || is_null_addr(self.sc->instances) {
            return
        }

        var *rt? = Speller::dependent_record(n->type_)
        var *o?  = self._generic_owner(true)
        if rt == &null || o == &null {
            return
        }

        if Speller::serving(rt, self.sc->instances).size() < 2 {
            var *rd? = self._tu.default_record(rt)
            if rd == &null {
                return
            }

            var sub = Substitution(self.sc)
            if sub.by_instance(sub.omitted_fields(n, unwrap!(rd))).is_empty() {
                return
            }
        }

        var given: [InitField]
        var fs                 = init_fields(n)
        for var i: usize = 0; i < fs.size(); ++i {
            given.push(*fs.get(i))
        }

        var reads: [SpecUnsetRead]
        for var i: usize = 0; i < self.sc->spec_unset_reads.size(); ++i {
            if self.sc->spec_unset_reads[i].braces == n {
                reads.push(self.sc->spec_unset_reads[i])
            }
        }

        var x = ExtentLiteral()
        x.owner  = o
        x.type_  = rt
        x.at     = n->range
        x.braces = n
        x.given.from_vec(&given, self.sc->ctx)
        x.unset_reads.from_vec(&reads, self.sc->ctx)
        self._record(&x, n as usize as u64)
    }

    /// `[1, 2, 3]` as `[i32; N]`: ExprTyper could not count it against N,
    /// so it is recorded for ExtentInstanceCheck.
    fn visit_list_literal_expr(self, n: *ListLiteralExpr) -> bool {
        if n->type_ == &null || is_null_addr(self.sc->instances) {
            return true
        }

        if n->repeat_count != &null {
            self._record_array_size(
                n->type_,
                unwrap!(n->repeat_count)->range,
                n as usize as u64,
            )
        }

        var *t? = unwrap!(n->type_)->canonical
        if t == &null {
            t = n->type_
        }

        var *a? = dyn_cast_if_present<FixedArrayType>(canon_unqual(t))
        if a == &null || a->is_incomplete || a->extent_param == &null {
            return true
        }

        // FeatureGate refuses any other count only an instance knows
        if n->repeat_count != &null && !n->repeat_known && !n->repeat_extent {
            return true
        }

        var *o? = self._generic_owner()
        if o == &null {
            return true
        }

        var x = ExtentLiteral()
        x.owner = o
        x.type_ = a
        x.count = n->length()
        x.fills = n->repeat_extent
        x.at    = n->range
        self._sites.insert(n as usize as u64)
        self._record(&x, n as usize as u64)
        return true
    }
}

/// "division" for `/` and `/=`, "remainder" for `%` and `%=`.
fn zero_division_word(n: *Expr?) -> string {
    var *b? = dyn_cast_if_present<BinaryOperatorExpr>(n)
    var k   = TokenKind::OpSlash
    if b != &null {
        k = b->op_token.kind
    } else {
        var *a? = dyn_cast_if_present<AssignOperatorExpr>(n)
        if a != &null {
            k = a->op_token.kind
        }
    }

    if k == TokenKind::OpPercent || k == TokenKind::OpPercentEqual {
        return "remainder"
    }

    return "division"
}

/// How many functions ExtentInstanceCheck follows from one use: a generic
/// that names ever larger instances of itself has no last one.
eval FOLLOW_MAX: usize = 256

/// The SureSites of one generic function: its body in the order it runs, up
/// to the first run-time condition. Each side of an `eval if` is read under
/// its condition, and what follows one side's `return` under the other's.
/// Nothing is sure to run after a call that never returns or, in a `panic`
/// function, after one that may panic.
///
/// A closure's body is left out: nothing here knows whether it is called.
///
/// shortcut: a site in or after a run-time `if`, a loop, a `match` or a
/// `try` is left out, and so is a method of a generic record, since nothing
/// here knows whether a program runs it.
class SureCode derives RecursiveASTVisitor<SureCode> {
    pub var  found:   [SureSite]
    priv var _sites:  *llvm::DenseSet<u64>
    priv var _tu:     *TypeUtil
    priv var _panics: bool                     ///< the function is `panic`: a call may leave it.
    priv var _path:   [SiteGuard]
    priv var _depth:  u32                  = 0 ///< the `eval if`s the walk is in.

    fn SureCode(self, sites: *llvm::DenseSet<u64>, tu: *TypeUtil, panics: bool) {
        self._sites  = sites
        self._tu     = tu
        self._panics = panics
    }

    fn walk(self, f: *FunctionDecl) {
        if f->body_block != &null {
            self.dispatch_stmt(f->body_block)
        } else {
            self.dispatch_expr(f->body_expr)
        }
    }

    priv fn _side(self, c: *ConditionalStmt, k: GuardKind) {
        var g = SiteGuard()
        g.kind = k
        g.cond = c->cond
        self._path.push(g)
    }

    priv fn _cut(self, to: usize) {
        while self._path.size() > to {
            self._path.pop()
        }
    }

    /// Side `s` of `c`. False when the code after `c` does not run on
    /// every path through it: the side ends the function, or goes on only
    /// under a condition of its own.
    priv fn _passes(self, c: *ConditionalStmt, k: GuardKind, s: *Stmt?) -> bool {
        var at = self._path.size()
        self._side(c, k)
        self.dispatch_stmt(s)
        var out = !self.stop && self._path.size() == at + 1
        self.stop = false
        self._cut(at)
        return out
    }

    fn traverse_conditional_stmt(self, n: *ConditionalStmt) -> *ConditionalStmt {
        if !n->is_eval || is_null_addr(n->cond) {
            self.stop = true
            return n
        }

        self._depth += 1
        var then_ = self._passes(n, GuardKind::WhenTrue, n->then_)
        var else_ = self._passes(n, GuardKind::WhenFalse, n->else_)
        self._depth -= 1
        if !then_ && !else_ {
            self.stop = true
        } else if !then_ {
            self._side(n, GuardKind::WhenFalse)
        } else if !else_ {
            self._side(n, GuardKind::WhenTrue)
        }

        return n
    }

    fn dispatch_stmt(self, s: *Stmt?) -> *Stmt? {
        if s == &null || self.stop {
            return s
        }

        var k = s->kind
        if k == StmtKind::DeclStmt && !isa_and_present<VariableDecl>(cast<DeclStmt>(unwrap!(s))->decl) {
            return s
        }

        if k == StmtKind::CompoundStmt
            || k == StmtKind::ExpressionStmt
            || k == StmtKind::DeclStmt
            || k == StmtKind::ReturnStmt
            || k == StmtKind::ConditionalStmt
            || k == StmtKind::UnsafeBlockStmt
            || k == StmtKind::DestructuringDeclStmt {
            RecursiveASTVisitor<SureCode>::dispatch_stmt(self, s)
            self.stop = self.stop || k == StmtKind::ReturnStmt
        } else {
            self.stop = true
        }

        return s
    }

    /// An operand that may not be evaluated ends the walk; a node is filed
    /// once every operand of it has been.
    fn dispatch_expr(self, e: *Expr?) -> *Expr? {
        if e == &null || self.stop {
            return e
        }

        var *n = unwrap!(e)
        if n->kind == ExprKind::SizeOfExpr
            || n->kind == ExprKind::AlignOfExpr
            || n->kind == ExprKind::ClosureExpr {
            return e
        }

        if n->is_poisoned() || !self._runs_whole(n) {
            self.stop = true
            return e
        }

        RecursiveASTVisitor<SureCode>::dispatch_expr(self, n)
        if self.stop {
            return e
        }

        var s = SureSite()
        s.path   = self._path.copy()
        s.at     = n->range
        s.branch = self._depth > 0
        if self._sites->contains(n as usize as u64) {
            s.site = n as usize as u64
            self.found.push(s.copy())
        }

        var *c? = dyn_cast<CallExpr>(n)
        if c != &null && c->dep_args.size() > 0 {
            s.site = 0
            s.callee = callee_decl(unwrap!(c))
            s.args = c->dep_args
            self.found.push(s)
        }

        self.stop = self._tu->is_never(n->type_) || self._panics && self._may_panic(n)
        return e
    }

    /// Whether `e` itself, its operands aside, may leave the function by a
    /// panic: a call or a user operator that is not known never to.
    priv fn _may_panic(self, e: *Expr) -> bool {
        match e->kind {
            case ExprKind::CallExpr {
                return self._fn_may_panic(panic_callee_fn(cast<CallExpr>(e)))
            } case ExprKind::UnaryOperatorExpr {
                var *u = cast<UnaryOperatorExpr>(e)
                return u->op_token.kind != TokenKind::OpAmp
                    && self._op_may_panic(
                        u->resolved_op,
                        u->operand,
                        u->operand,
                    )
            } case ExprKind::BinaryOperatorExpr {
                var *b = cast<BinaryOperatorExpr>(e)
                return self._op_may_panic(b->resolved_op, b->lhs, b->rhs)
            } case ExprKind::AssignOperatorExpr {
                var *a = cast<AssignOperatorExpr>(e)
                return self._op_may_panic(a->resolved_op, a->lhs, a->rhs)
            } case ExprKind::SubscriptExpr {
                var *s = cast<SubscriptExpr>(e)
                return self._op_may_panic(s->resolved_op, s->base, s->index)
            } case ExprKind::TypeCastExpr {
                var *t = cast<TypeCastExpr>(e)
                return self._op_may_panic(
                    t->resolved_op,
                    t->operand,
                    t->operand,
                )
            } default {
                return false
            }
        }
    }

    /// An operator with no function chosen is the language's own, unless an
    /// operand's type is the instance's: the operator is chosen there.
    priv fn _op_may_panic(self, op_: *Decl?, a: *Expr, b: *Expr) -> bool {
        if op_ == &null {
            return self._open(a) || self._open(b)
        }

        return self._fn_may_panic(dyn_cast_if_present<FunctionDecl>(op_))
    }

    priv fn _fn_may_panic(self, f: *FunctionDecl?) -> bool {
        var s: [*Type]
        return panic_yield_step(self._tu, f) || panic_set_of_fn(self._tu, f, &s) != PanicKnown::No
    }

    priv fn _open(self, e: *Expr) -> bool {
        if is_null_addr(e) {
            return true
        }

        var *t? = canon_unqual(e->type_)
        return t == &null || panic_dep(t) && !isa<PointerType>(t)
    }

    /// Nothing a type holds is run.
    fn dispatch_type(self, t: *Type?) -> *Type? {
        return t
    }

    /// Whether evaluating `e` evaluates every operand of it.
    priv fn _runs_whole(self, e: *Expr) -> bool {
        match e->kind {
            case ExprKind::BinaryOperatorExpr {
                var k = cast<BinaryOperatorExpr>(e)->op_token.kind
                return k != TokenKind::OpAmpAmp
                    && k != TokenKind::KwAnd
                    && k != TokenKind::OpPipePipe
                    && k != TokenKind::KwOr
                    && k != TokenKind::OpQuestionQuestion
            } case ExprKind::CallExpr {
                return cast<CallExpr>(e)->safe_result == &null
            } case ExprKind::IntegerLiteralExpr,   ExprKind::FloatingLiteralExpr,
                   ExprKind::StringLiteralExpr,    ExprKind::CharacterLiteralExpr,
                   ExprKind::BooleanLiteralExpr,   ExprKind::NullLiteralExpr,
                   ExprKind::ListLiteralExpr,      ExprKind::TupleLiteralExpr,
                   ExprKind::NamedInitializerExpr, ExprKind::AnonInitializerExpr,
                   ExprKind::ChainExpr,            ExprKind::NamedIdentExpr,
                   ExprKind::SubscriptExpr,        ExprKind::UnaryOperatorExpr,
                   ExprKind::AssignOperatorExpr,   ExprKind::TypeCastExpr,
                   ExprKind::UnsafeExpr,           ExprKind::ParenExpr,
                   ExprKind::NamedArgExpr,         ExprKind::ImplicitBoundaryCastExpr {
                return true
            } default {
                return false
            }
        }
    }
}

/// A deferred hole that is an error at one instance: its value's type
/// there, and SC081E's text for one with no formatter, or the failed row of
/// the interface the hole asks for (ConformanceChecking::asked).
class HoleFault {
    var lit:  *ExtentLiteral?  = null
    var x:    *Type?           = null
    var why:  string           = ""
    var miss: *ConformanceRow? = null

    fn HoleFault(self) { }
}

/// SC079E at each live instance: a list literal ArrayIndexCheck recorded
/// (`[i32; N] = [1, 2, 3]`) whose type, at the instance's arguments, is a
/// fixed array of known extent the literal does not fill exactly. One
/// report per instance, at the use that made it live, with a note at each
/// such literal and one per instantiation hop
/// (Compiler/Spec/Generics.md#instance-diagnostics), once per instance for
/// the build (InstanceLatch::ExtentChecked).
///
/// The same walk judges a deferred f-string hole at each instance by the
/// concrete hole's rule (FormatRule): a type with no formatter is SC081E,
/// one whose `repr` or `op as` does not fit its interface is SC162E, each
/// at the instance's use. A type that does not substitute here is left to
/// C++, whose put refuses it per instance.
///
/// And each field a generic constructor leaves to its default
/// (CtorInitCheck): SC173E at an instance where nothing builds its type.
///
///   Phase: CHECKED, after PanicEffectChecking: Conformance, which makes
///   this TU's instances live, has run.
pub class ExtentInstanceCheck {
    pub var  sc:  *SemaContext
    priv var _tu: TypeUtil
    priv var _ce: ConstEval
    /// Where the receiver being judged is used (_judge_receivers).
    priv var _receiver_at: SourceRange = SourceRange::invalid()
    /// The type _value_fits found a number to be worked out in that is not the
    /// field's and can give another result; null for any other refusal.
    priv var _worked_in: *Type? = null
    /// The field takes a value of type _worked_in unasked: a cast to it is one.
    /// Not an element of a tuple, which has exactly its own type.
    priv var _cast_held: bool = false
    /// The number has more results than FieldNumber compares.
    priv var _too_many: bool = false
    /// Those of the field being judged (InitField::forms).
    priv var _forms: FrozenList<ValueForm>

    fn ExtentInstanceCheck(self, sc: *SemaContext) {
        self.sc  = sc
        self._tu = TypeUtil(sc)
        self._ce = ConstEval(sc)
    }

    fn run(self) {
        var *reg? = self.sc->instances
        if reg == &null {
            return
        }

        var all_lits: [ExtentLiteral]
        reg->extent_literals(&all_lits)
        if all_lits.size() == 0 {
            return
        }

        var cc = ConformanceChecking(self.sc)
        // Extensions are indexed at the first literal that needs them, since
        // the index walks every TU.
        var ml   = MemberLookup(self.sc)
        var conv = Conversion(self.sc)
        var ovl  = OverloadResolution(self.sc, &conv)
        var rule = FormatRule(self.sc, &self._tu)

        // Each owner's literals, in record order, found once per run.
        var by_owner         = llvm::DenseMap<u64, [u64]>()
        var owners:  [*Decl]
        for var j: usize = 0; j < all_lits.size(); ++j {
            var k = (if (all_lits[j].owner != null) => (unwrap!(all_lits[j].owner) as usize) else => (0 as usize)) as u64
            var it = by_owner.find(k)
            if it == by_owner.end() {
                owners.push(unwrap!(all_lits[j].owner))
                by_owner[k].push(j as u64)
            } else {
                it->second.push(j as u64)
            }
        }

        // Only entries no TU has claimed whose body can own a literal; a
        // dependent entry, a use inside a generic body at no instance of the
        // program, is never handed out.
        var all: [*InstanceEntry]
        reg->sure_owners(&owners)
        reg->pending(InstanceLatch::ExtentChecked, &all, u64::MAX, &owners)
        for var i: usize = 0; i < all.size(); ++i {
            var *e = all[i]
            // An explicit specialization's body is its own, with no literal
            // of the primary's.
            if is_null_addr(e)
                || e->depth == 0
                || e->primary == &null
                || e->failed
                || e->is_explicit {
                continue
            }

            // Only the body the instance takes: a partial's literals at an
            // instance it serves, never the primary's.
            var pattern_args: [*Type?]
            var *body?                 = cc.instance_body(e, &pattern_args)
            var *owner?                = NameLookup::representative(body)
            var lits:         [usize]
            if owner != &null {
                var it = by_owner.find(unwrap!(owner) as usize as u64)
                if it != by_owner.end() {
                    for var j: usize = 0; j < it->second.size(); ++j {
                        lits.push(it->second[j] as usize)
                    }
                }
            }

            // Asked before the claim: a generic whose TU has not recorded
            // its literals yet (a later member of an import cycle) leaves
            // the entry for that TU.
            if lits.size() == 0 && !reg->has_sure_sites(owner)
                || !reg->claim(e, InstanceLatch::ExtentChecked) {
                continue
            }

            if self._starts(e) {
                self._follow(&cc, &rule, &all_lits, &by_owner, e)
            }

            if lits.size() == 0 {
                continue
            }

            var d = Deduction(self.sc, &null)
            cc.bind_body(&d, e, body, pattern_args, true)
            var bad:    [*ExtentLiteral]
            var bad_at: [*FixedArrayType]
            var holes:  [HoleFault]
            for var k: usize = 0; k < lits.size(); ++k {
                var *lit = &all_lits[lits[k]]
                if self._dropped(&cc, e, lit->member) {
                    continue
                }

                // No code of this instance. Where Kairo cannot tell, C++,
                // which has only the branch taken, refuses a hole or a lane
                // form itself, so it is left to it.
                var out = cc.site_ruled_out(lit->site, &d)
                if out == 1
                    || out < 0
                        && (lit->hole
                            || lit->lane_form != 0
                            || lit->untyped_call != &null
                            || lit->braces != &null
                            || lit->access != &null) {
                    continue
                }

                if lit->access != &null {
                    var *t? = d.substitute(lit->type_)
                    if t != &null {
                        AccessCheck(self.sc).check_instance(lit, unwrap!(t), e, &cc)
                    }

                    continue
                }

                if lit->untyped_call != &null {
                    ml.index_extensions()
                    self._untyped_panic(&cc, &ml, &d, e, lit)
                    continue
                }

                var *x? = d.substitute(lit->type_)
                if lit->unset_ctor != &null {
                    if x != &null {
                        self._unset_field_fault(&cc, e, lit, unwrap!(x))
                    }

                    continue
                }

                if lit->braces != &null {
                    if x != &null && self._braces_fault(&cc, &d, &conv, &ovl, e, lit, unwrap!(x)) {
                        break
                    }

                    continue
                }

                if lit->div != &null {
                    if x != &null && self._tu.is_zero_sized(x) {
                        self._report_zero_div(&cc, e, lit, unwrap!(x))
                    }

                    continue
                }

                if lit->lane_form != 0 {
                    if x != &null && self._lane_fault(&cc, &d, e, lit, unwrap!(x)) {
                        break
                    }

                    continue
                }

                if lit->array_size {
                    var *s? = dyn_cast_if_present<FixedArrayType>(
                        canon_unqual(x),
                    )

                    if s != &null && s->has_number() {
                        var why = self._tu.array_too_large(
                            s->element,
                            s->size_bits as u64,
                        )

                        if !why.is_empty() {
                            self._report_extent(
                                &cc,
                                e,
                                lit,
                                DiagID::SC498E,
                                why,
                                &null,
                            )
                        }
                    } else if s != &null && s->extent_param != &null {
                        // A length that stays its call here had no value
                        // anywhere (Substitution::_run_ctor).
                        var slot = ValueSlot(self.sc)
                        if slot.built(unwrap!(s->extent_param)) == &null
                            && slot.miss == SlotMiss::Run {
                            self._report_extent(
                                &cc,
                                e,
                                lit,
                                DiagID::SC192E,
                                f"an array length must be computed at compile time; this one is {slot.why}",
                                &slot,
                            )
                        }
                    }

                    continue
                }

                if lit->zst_diff {
                    if x != &null && self._zst_diff_fault(&cc, e, lit, unwrap!(x)) {
                        break
                    }

                    continue
                }

                if lit->hole {
                    if x != &null {
                        self._judge_hole(&cc, &rule, e, lit, unwrap!(x), &holes)
                    }

                    continue
                }

                var *a? = dyn_cast_if_present<FixedArrayType>(canon_unqual(x))
                if a == &null || !a->has_number() {
                    continue
                }

                if self._extent_error(unwrap!(a), lit) != "" {
                    bad.push(lit)
                    bad_at.push(a)
                }
            }

            if bad.size() > 0 {
                self._report(&cc, e, &bad, &bad_at)
            }

            if holes.size() > 0 {
                self._report_holes(&cc, e, &holes)
            }
        }

        self._judge_receivers(&cc, &conv, &ovl, &all_lits, owners)
    }

    /// Braces in a member template of a generic record whose type only the
    /// receiver decides (`Box<A>::both<X>` and `Box<B>::both<X>` are one
    /// entry), judged once per receiver.
    priv fn _judge_receivers(self,
                             cc:           *ConformanceChecking,
                             conv:         *Conversion,
                             ovl:          *OverloadResolution,
                             lits:         *[ExtentLiteral],
                             const owners: [*Decl]) {
        var *reg             = self.sc->instances
        var uses: [OwnerUse]
        reg->take_owner_uses(owners, &uses)
        for var i: usize = 0; i < uses.size(); ++i {
            var *e                        = uses[i].entry
            var records: [*InstanceEntry]
            var reached: [*InstanceEntry]
            if e->primary == &null
                || e->failed
                || e->is_explicit
                || !reg->owner_reach_of(e, uses[i].at, &records, &reached) {
                continue
            }

            var pattern_args: [*Type?]
            var *body?                 = cc->instance_body(e, &pattern_args)
            var *owner?                = NameLookup::representative(body)
            var alone                  = Deduction(self.sc, &null)
            var d                      = Deduction(self.sc, &null)
            cc->bind_body(&alone, e, body, pattern_args, true)
            cc->bind_body(&d, e, body, pattern_args, true)
            var live = true
            for var k: usize = 0; k < records.size(); ++k {
                var *o               = records[k]
                var oargs:  [*Type?]
                var *obody?          = cc->instance_body(o, &oargs)
                cc->bind_body(&d, o, obody, oargs, true)
                live = live && o->depth != 0 && !o->failed
            }

            self._receiver_at = uses[i].site
            for var j: usize = 0; live && j < lits->size(); ++j {
                var *lit = &(*lits)[j]
                if lit->braces == &null
                    || lit->owner != owner
                    || cc->site_ruled_out(lit->site, &d) != 0 {
                    continue
                }

                // one the member's own arguments decide is judged with them
                var *own? = alone.substitute(lit->type_)
                var *x?   = d.substitute(lit->type_)
                if own != &null && !own->is_dependent() || x == &null || x->is_dependent() {
                    continue
                }

                if self._braces_fault(
                    cc,
                    &d,
                    conv,
                    ovl,
                    e,
                    lit,
                    unwrap!(x),
                ) {
                    break
                }
            }

            self._receiver_at = SourceRange::invalid()
        }
    }

    /// Whether `e` is followed (_follow): a function a non-generic use names,
    /// with a fixed array argument, the one type a branch is decided for.
    priv fn _starts(self, e: *InstanceEntry) -> bool {
        if e->via != &null || !isa_and_present<FunctionDecl>(e->primary) {
            return false
        }

        for var i: usize = 0; i < e->args.size(); ++i {
            if isa_and_present<FixedArrayType>(canon_unqual(e->args[i])) {
                return true
            }
        }

        return false
    }

    /// Judges what a call of live `root` is sure to run behind the `eval if`
    /// branches it takes (SureSite), through the functions called there: the
    /// holes, divisions and list literals, each by the rule of a live
    /// instance's, reported at `root`'s use with a note per hop. A function
    /// reached so stays as live as it was: the copy of its entry made here
    /// carries the use and the hops for the report alone.
    priv fn _follow(self,
                    cc:   *ConformanceChecking,
                    rule: *FormatRule,
                    all:  *[ExtentLiteral],
                    by:   *llvm::DenseMap<u64, [u64]>,
                    root: *InstanceEntry) {
        var *reg                   = self.sc->instances
        var arena                  = ArenaAllocator(4096)
        var made                   = ArenaCleanups()
        var seen                   = llvm::DenseSet<u64>()
        var todo: [*InstanceEntry]
        // Parallel: live by this use too, so its own check reports what no
        // `eval if` guards.
        var live: [bool]
        todo.push(root)
        live.push(true)
        seen.insert(root as usize as u64)
        for var i: usize = 0; i < todo.size() && i < FOLLOW_MAX; ++i {
            var *e              = todo[i]
            var none:  [*Type?]
            var *body?          = cc->instance_body(e, &none)
            var *f              = unwrap!(NameLookup::representative(body))

            var sites: [SureSite]
            reg->sure_sites(f, &sites)
            if sites.size() == 0 {
                continue
            }

            // A call's arguments and a site's type read a pack differently
            // (Substitution::bind_instance_args).
            var calls = Deduction(self.sc, &null)
            calls.bind_instance_args(e->primary, e->args, false)
            var d = Deduction(self.sc, &null)
            d.bind_instance_args(e->primary, e->args, true)
            var bad:    [*ExtentLiteral]
            var bad_at: [*FixedArrayType]
            var holes:  [HoleFault]
            for var j: usize = 0; j < sites.size(); ++j {
                var *s = &sites[j]
                if !cc->takes_path(&s->path, &calls) {
                    continue
                }

                if s->callee != &null {
                    var *n? = cc->called_instance(e, s, &calls)
                    if n == &null
                        || n->is_explicit
                        || !isa_and_present<FunctionDecl>(n->primary)
                        || seen.contains(unwrap!(n) as usize as u64) {
                        continue
                    }

                    seen.insert(unwrap!(n) as usize as u64)
                    var *v = unsafe (made.make<InstanceEntry>(&arena) as *InstanceEntry)
                    v->primary = n->primary
                    v->decl    = n->decl
                    v->args    = n->args.copy()
                    v->use_at  = root->use_at
                    v->via     = e
                    v->via_at  = s->at
                    todo.push(v)
                    live.push(
                        live[i] && !s->branch || n->depth > 0 && n->use_at == root->use_at,
                    )

                    continue
                }

                var *lit? = self._literal_at(all, by, f, s->site)
                if lit == &null {
                    continue
                }

                // A live instance's own check leaves out only a hole under a
                // condition it cannot decide.
                if live[i] && (!lit->hole || cc->site_ruled_out(s->site, &d) == 0) {
                    continue
                }

                var *x? = d.substitute(lit->type_)
                if x == &null || x->is_dependent() || x->is_instantiation_dependent() {
                    continue
                }

                if lit->hole {
                    self._judge_hole(cc, rule, e, unwrap!(lit), unwrap!(x), &holes)
                } else if lit->div != &null {
                    if self._tu.is_zero_sized(x) {
                        self._report_zero_div(cc, e, unwrap!(lit), unwrap!(x))
                    }
                } else {
                    var *a? = dyn_cast<FixedArrayType>(unwrap!(canon_unqual(x)))
                    if a != &null
                        && a->has_number()
                        && self._extent_error(unwrap!(a), unwrap!(lit)) != "" {
                        bad.push(unwrap!(lit))
                        bad_at.push(unwrap!(a))
                    }
                }
            }

            if bad.size() > 0 {
                self._report(cc, e, &bad, &bad_at)
            }

            if holes.size() > 0 {
                self._report_holes(cc, e, &holes)
            }
        }

        made.run()
    }

    /// The hole, divisor or list literal of `owner` recorded at `site`. An
    /// array's written length may be recorded there as well.
    priv fn _literal_at(self,
                        all:   *[ExtentLiteral],
                        by:    *llvm::DenseMap<u64, [u64]>,
                        owner: *Decl,
                        site:  u64) -> *ExtentLiteral? {
        var it = by->find(owner as usize as u64)
        if it == by->end() {
            return &null
        }

        for var i: usize = 0; i < it->second.size(); ++i {
            var *lit = &(*all)[it->second[i] as usize]
            if lit->site == site && !lit->array_size {
                return lit
            }
        }

        return &null
    }

    /// SC221E at the untyped member call `lit` records, where the method it
    /// is in the instance `e` (substitution `d`) panics: the body typed no
    /// value, so no handler was checked for it. Where Kairo cannot name the
    /// method the backend form refuses a panic result itself
    /// (LowerTargets::nopanic_untyped_call).
    priv fn _untyped_panic(self,
                           cc:  *ConformanceChecking,
                           ml:  *MemberLookup,
                           d:   *Deduction,
                           e:   *InstanceEntry,
                           lit: *ExtentLiteral) {
        var *n             = cast<CallExpr>(unwrap!(lit->untyped_call))
        var fs:    [*Decl]
        var *recv?         = self._site_callees(ml, d, n, &fs, 0)
        if recv == &null {
            return
        }

        var set: [*Type]
        for var i: usize = 0; i < fs.size(); ++i {
            var s: [*Type]
            var k = panic_set_of_fn(
                &self._tu,
                dyn_cast<FunctionDecl>(fs[i]),
                &s,
            )

            if k != PanicKnown::Set || s.size() == 0 {
                return
            }

            for var j: usize = 0; j < s.size(); ++j {
                pset_add(&self._tu, &set, s[j])
            }
        }

        var inst = cc->inst_name(e)
        var nm   = self._tu.decl_name(fs[0])
        var rs   = self._tu.str(recv)
        var b = self.sc->diag->report(
            DiagID::SC221E,
            lit->at.start,
            f"unhandled panic: in '{inst}' this calls '{nm}' of '{rs}', which may panic with {pset_names(&self._tu, &set)}, and the value it is called on has no type in the generic body, so no handler was checked; give it one first, as in 'var v: T = ...'",
        )

        b.first(lit->at, f"may panic in '{inst}'")
        if e->use_at.start.is_valid() {
            b.note(
                DiagCode(DiagID::SC221N),
                e->use_at.start,
                f"'{inst}' is instantiated here",
            )->child_first(e->use_at)
        }

        cc->chain_notes(&b, e)
        b.emit()
    }

    /// What member call `n` may call in the instance `d` binds, into `out`,
    /// and the type it is called on; null where that is not known here.
    priv fn _site_callees(self,
                          ml:    *MemberLookup,
                          d:     *Deduction,
                          n:     *CallExpr,
                          out:   *[*Decl],
                          depth: u32) -> *Type? {
        var *ch? = dyn_cast<ChainExpr>(n->callee)
        if ch == &null || ch->steps.size() == 0 {
            return &null
        }

        var *r? = self._site_members(ml, d, unwrap!(ch), ch->steps.size(), out, depth)
        for var i: usize = 0; i < out->size(); ++i {
            if !isa<FunctionDecl>((*out)[i]) {
                return &null
            }
        }

        return r
    }

    /// The members step `k` (counted from 1) of `ch` names in the instance
    /// `d` binds, and the type they are read from, as `.` and `->` read it.
    priv fn _site_members(self,
                          ml:    *MemberLookup,
                          d:     *Deduction,
                          ch:    *ChainExpr,
                          k:     usize,
                          out:   *[*Decl],
                          depth: u32) -> *Type? {
        var *st = ch->steps.get(k - 1)
        if st->name == &null
            || (st->access_kind != ChainExpr::AccessKind::Dot
                && st->access_kind != ChainExpr::AccessKind::Arrow) {
            return &null
        }

        var *t? = self._site_chain(ml, d, ch, k - 1, depth)
        var *r? = canon_unqual(ml->peel_ref(t))
        if r != &null && isa<PointerType>(r) {
            r = canon_unqual(ml->peel_ref(self._tu.pointee(r)))
        } else if st->access_kind == ChainExpr::AccessKind::Arrow {
            r = canon_unqual(
                ml->peel_ref(Substitution(self.sc).arrow_target(t, ml)),
            )
        }

        var *imms? = self.sc->ctx->get_imm_table()
        if r == &null || r->is_dependent() || r->is_instantiation_dependent() || imms == &null {
            return &null
        }

        // the body may be another file's: its own table spells the name
        var nm = ch->ctx->get_spelling(unwrap!(st->name)->name)
        if !ml->lookup(r, DeclName::ident(unwrap!(imms)->intern_ident_copy(nm)), out) {
            return &null
        }

        return r
    }

    /// The type of `ch` after its first `k` steps in the instance `d` binds.
    priv fn _site_chain(self,
                        ml:    *MemberLookup,
                        d:     *Deduction,
                        ch:    *ChainExpr,
                        k:     usize,
                        depth: u32) -> *Type? {
        if k == 0 {
            return self._site_type(ml, d, ch->base, depth + 1)
        }

        var *t? = ch->steps.get(k - 1)->resolved_type
        if t != &null {
            return d->substitute(
                if (t->canonical != &null) => (t->canonical) else => t,
            )
        }

        var ms: [*Decl]
        var *r?         = self._site_members(ml, d, ch, k, &ms, depth)
        if r == &null || ms.size() != 1 {
            return &null
        }

        var *f? = dyn_cast<FieldDecl>(ms[0])
        return if (f != &null) => (self._read_through(r, f->type_)) else => &null
    }

    /// The type of `e` in the instance `d` binds: its own where the body
    /// typed it, else an untyped local's initializer's, a field's, or the one
    /// result every overload of a member call has. Null: not known here.
    priv fn _site_type(self, ml: *MemberLookup, d: *Deduction, e_in: *Expr?, depth: u32) -> *Type? {
        var *e? = self._tu.strip_parens(e_in)
        if e == &null || e->is_poisoned() || depth > 32 {
            return &null
        }

        var *t? = e->type_
        if t != &null {
            return d->substitute(
                if (t->canonical != &null) => (t->canonical) else => t,
            )
        }

        var *id? = dyn_cast<NamedIdentExpr>(e)
        if id != &null {
            var *v? = dyn_cast_if_present<VariableDecl>(id->resolved_decl)
            return if (v != &null && v->type_ == &null) => (self._site_type(
                       ml,
                       d,
                       v->init,
                       depth + 1,
                   ))
                   else => &null
        }

        var *ch? = dyn_cast<ChainExpr>(e)
        if ch != &null {
            return self._site_chain(ml, d, unwrap!(ch), ch->steps.size(), depth)
        }

        var *c? = dyn_cast<CallExpr>(e)
        if c == &null {
            return &null
        }

        var fs:  [*Decl]
        var *r?          = self._site_callees(ml, d, unwrap!(c), &fs, depth)
        var out: *Type?  = null
        for var i: usize = 0; r != &null && i < fs.size(); ++i {
            var *x? = canon_unqual(
                ml->peel_ref(
                    self._read_through(
                        r,
                        cast<FunctionDecl>(fs[i])->return_type,
                    ),
                ),
            )

            if x == &null || out != &null && out != x {
                return &null
            }

            out = x
        }

        return out
    }

    /// `t`, a member's type as its record declares it, read through `r`.
    priv fn _read_through(self, r: *Type?, t: *Type?) -> *Type? {
        if t == &null {
            return &null
        }

        var d = Deduction(self.sc, &null)
        d.bind_from_record(r)
        return d.substitute(
            if (t->canonical != &null) => (t->canonical) else => t,
        )
    }

    /// SC470E at the divisor `lit` records: `sizeof` of a type that is `x`,
    /// zero-sized, in the instance `e`, with the use that made it.
    priv fn _report_zero_div(self,
                             cc:  *ConformanceChecking,
                             e:   *InstanceEntry,
                             lit: *ExtentLiteral,
                             x:   *Type) {
        var inst = cc->inst_name(e)
        var ps   = self._tu.str(lit->type_)
        var xs   = self._tu.str(x)
        var b = self.sc->diag->report(
            DiagID::SC470E,
            lit->at.start,
            f"integer {zero_division_word(lit->div)} by zero in '{inst}': 'sizeof {ps}' is 0 there, as '{ps}' is '{xs}', which is zero-sized",
        )

        b.first(lit->at, f"0 in '{inst}'")
        if e->use_at.start.is_valid() {
            b.note(e->use_at.start, f"'{inst}' is instantiated here")->child_first(
                e->use_at,
            )
        }

        cc->chain_notes(&b, e)
        b.note(
            f"a 'sizeof {ps} == 0' branch before the {zero_division_word(lit->div)} leaves it out for zero-sized types",
        )

        b.emit()
    }

    /// The lane rules of the form `lit` at the instance `e` (substitution
    /// `d`), reported at the use that made it: the lane-kind and type-argument errors for
    /// its type argument, which is `x` there, then the operand rules of the
    /// definition on the substituted
    /// argument types; for a shuffle index, the not-constant and out-of-range errors. True: reported
    /// (one report per instance). A type still dependent is the next
    /// instance's.
    priv fn _lane_fault(self,
                        cc:  *ConformanceChecking,
                        d:   *Deduction,
                        e:   *InstanceEntry,
                        lit: *ExtentLiteral,
                        x:   *Type) -> bool {
        var *v? = self._tu.as_value(x)
        if v == &null || unwrap!(v)->is_dependent() || unwrap!(v)->is_instantiation_dependent() {
            return false
        }

        var k      = ((lit->lane_form - 1) as LaneFormKind)
        var name   = "__builtin_simd_" + lane_form_word(k)
        var *call? = dyn_cast_if_present<CallExpr>(lit->lane_call)
        var fault  = LaneFormFault{}
        if lit->lane_index && call != &null {
            fault = self._index_fault(d, lit, unwrap!(call), unwrap!(v))
        } else {
            fault = lane_form_fault(&self._tu, k, name, v)
            if fault.msg.size() == 0 && call != &null && !lane_form_is_query(k) {
                fault = self._operand_fault(d, k, name, unwrap!(call))
            }
        }

        if fault.msg.size() == 0 {
            return false
        }

        var inst = cc->inst_name(e)
        var at = if (e->use_at.start.is_valid()) => (e->use_at) else => lit->at
        var b = self.sc->diag->report(
            fault.code.copy(),
            at.start,
            fault.msg.copy(),
        )

        b.first(at, f"'{inst}' is instantiated here")
        // An index reads as its number, a type argument as its type.
        var pname = self._tu.str(lit->type_)
        var what  = f"'{self._tu.str(v)}'"
        if lit->lane_index {
            var *te? = dyn_cast<TypeExpr>(unwrap!(v))
            what = if (te != &null && te->is_exact()) => (self._tu.str(v))
                   else => "computed by an 'eval fn'"
        }

        b.note(lit->at.start, f"in the instance made here, '{pname}' is {what}")->child_first(
            lit->at,
        )

        if fault.note.size() > 0 {
            b.note(lit->at.start, fault.note.copy())
        }

        cc->chain_notes(&b, e)
        b.emit()
        return true
    }

    /// `id` at the length `lit` records, naming the instance `e` that gives
    /// it a size it cannot have, with the use that made the instance and
    /// `slot`'s note when the length has no value. SC498E: the array is
    /// larger than the largest object of the target (`what` is
    /// TypeUtil::array_too_large's text; a size only the backend knows, an
    /// element that is a C++ type, counts as 1 byte there, as in a plain
    /// body). SC192E: the length is computed and has no value at `e`.
    priv fn _report_extent(self,
                           cc:   *ConformanceChecking,
                           e:    *InstanceEntry,
                           lit:  *ExtentLiteral,
                           id:   DiagID,
                           what: string,
                           slot: *ValueSlot?) {
        var inst = cc->inst_name(e)
        var b = self.sc->diag->report(id, lit->at.start, f"in '{inst}': {what}")

        b.first(lit->at)
        if e->use_at.start.is_valid() {
            b.note(e->use_at.start, f"'{inst}' is instantiated here")->child_first(
                e->use_at,
            )
        }

        cc->chain_notes(&b, e)
        if slot != &null {
            unwrap!(slot)->explain(&b)
        }

        b.emit()
    }

    /// The record instance `e` has no method `m`: its `requires` is false
    /// there. False for a null `m` and for an instance that is no record.
    priv fn _dropped(self, cc: *ConformanceChecking, e: *InstanceEntry, m: *Decl?) -> bool {
        var *f? = dyn_cast_if_present<FunctionDecl>(m)
        if f == &null || e->decl == &null || isa_and_present<FunctionDecl>(e->primary) {
            return false
        }

        return cc->dropped_at(unwrap!(f), self.sc->types->record(e->decl, unsafe &e->args))
    }

    /// SC173E at the instance `e`, reported at the use that made it, when
    /// nothing builds `x`, the type of a field a constructor of `e`'s
    /// pattern leaves to its default. A type that can be built with parts
    /// unset (`bool`, a pointer) is value-initialized and not reported.
    priv fn _unset_field_fault(self,
                               cc:  *ConformanceChecking,
                               e:   *InstanceEntry,
                               lit: *ExtentLiteral,
                               x:   *Type) {
        var sub = Substitution(self.sc)
        var why = sub.why_no_default(x)
        if why.is_empty() || sub.can_leave_unset(x) {
            return
        }

        if self._dropped(cc, e, lit->unset_ctor) {
            return
        }

        var inst = cc->inst_name(e)
        var nm = self.sc->ctx->get_spelling(
            cast<FieldDecl>(unwrap!(lit->unset_field))->name,
        )

        var at = if (e->use_at.start.is_valid()) => (e->use_at) else => lit->at
        var what = if (lit->unset_written) => (f"field '{nm}' is not initialized on every path through the constructor of '{inst}', and {why}")
                   else => f"constructor of '{inst}' does not initialize field '{nm}', and {why}"
        var b = self.sc->diag->report(DiagID::SC173E, at.start, what)
        b.first(at, f"'{inst}' is instantiated here")
        b.note(
            lit->at.start,
            f"this constructor leaves '{nm}' to its default; assign it whole on every path before the object is used, or give it an initializer",
        )->child_first(lit->at)
        cc->chain_notes(&b, e)
        b.emit()
    }

    /// SC404E at the instance `e`, reported at the use that made it, when
    /// `p - q` at `lit` subtracts pointers `x` to a zero-sized type there.
    /// True: reported (one report per instance).
    priv fn _zst_diff_fault(self,
                            cc:  *ConformanceChecking,
                            e:   *InstanceEntry,
                            lit: *ExtentLiteral,
                            x:   *Type) -> bool {
        var *v? = self._tu.as_value(x)
        if v == &null
            || unwrap!(v)->is_dependent()
            || unwrap!(v)->is_instantiation_dependent()
            || !self._tu.is_zero_sized(self._tu.pointee(v)) {
            return false
        }

        var inst = cc->inst_name(e)
        var at = if (e->use_at.start.is_valid()) => (e->use_at) else => lit->at
        var b = self.sc->diag->report(
            DiagID::SC404E,
            at.start,
            self._tu.zst_diff_message(v),
        )

        b.first(at, f"'{inst}' is instantiated here")
        b.note(lit->at.start, "the difference is taken here")->child_first(
            lit->at,
        )

        cc->chain_notes(&b, e)
        b.emit()
        return true
    }

    /// The braces of `lit` do not build `x`, their type at the instance
    /// `e`, reported at the use that made it: another declaration serves `x`
    /// than the one they were checked against, or a field they leave out has
    /// no value there. True: reported (one report per instance)
    priv fn _braces_fault(self,
                          cc:   *ConformanceChecking,
                          d:    *Deduction,
                          conv: *Conversion,
                          ovl:  *OverloadResolution,
                          e:    *InstanceEntry,
                          lit:  *ExtentLiteral,
                          x:    *Type) -> bool {
        var *n        = unwrap!(lit->braces)
        var *body?    = self._tu.default_record(x)
        var *checked? = self.sc->record_body(lit->type_)
        if body == &null || x->is_dependent() {
            return false
        }

        // checked already but for what the braces leave out
        if body == checked {
            return self._left_out_fault(cc, d, e, lit, x, unwrap!(body))
        }

        var ty = self._tu.str(x)
        if isa<ClassDecl>(body) && self._tu.declares_ctor(unwrap!(body)) {
            return self._report_braces(
                cc,
                e,
                lit,
                DiagID::SC088E,
                f"'{ty}' declares a constructor, so it cannot be built with a brace initializer",
                lit->at,
                unwrap!(body)->range,
                named_declared_here(ty),
            )
        }

        if self._not_in_place(cc, e, lit, ty, body, checked) {
            return true
        }

        for var i: usize = 0; i < lit->given.size(); ++i {
            var *f   = lit->given.get(i)
            var nm   = self.sc->ctx->get_spelling(f->name)
            var *fd? = self._field_named(body, nm)
            if fd == &null {
                return self._report_braces(
                    cc,
                    e,
                    lit,
                    DiagID::SC040E,
                    f"'{ty}' has no field named '{nm}'",
                    f->range,
                    unwrap!(body)->range,
                    named_declared_here(ty),
                )
            }

            var *own? = self._field_named(checked, nm)
            if Speller::braces_call(body)
                && (Speller::param_array_field(fd) || Speller::param_array_field(own)) {
                return self._report_braces(
                    cc,
                    e,
                    lit,
                    DiagID::SC116E,
                    f"a value for '{nm}', an array field sized by a value parameter, is not yet supported in braces that '{ty}' builds through a constructor",
                    f->range,
                    unwrap!(fd)->range,
                    named_declared_here(nm),
                )
            }

            self._forms = f->forms
            var *want? = self._field_type(x, fd)
            var *was?  = self._field_type(lit->type_, own)

            if was != &null {
                was = d->substitute(was)
            }

            if f->value == &null
                || want == &null
                || self._value_fits(d, conv, ovl, f->value, was, unwrap!(want)) {
                continue
            }

            var *have? = d->substitute(unwrap!(f->value)->type_)
            var gives  = f"the braces give it a '{self._tu.str(have)}'"
            if self._worked_in != &null {
                gives = f"the braces work its value out in a '{self._tu.str(self._worked_in)}', which can give another number"
                if self._too_many {
                    gives += f": it has more than {MOST_TEXTS} results, too many to compare"
                }

                if self._cast_held {
                    gives += f"; cast the value 'as {self._tu.str(self._worked_in)}' to take that one"
                }
            }

            self._worked_in = &null
            return self._report_braces(
                cc,
                e,
                lit,
                DiagID::SC028E,
                f"field '{nm}' of '{ty}' is a '{self._tu.str(want)}', and {gives}",
                f->range,
                unwrap!(fd)->range,
                named_declared_here(nm),
            )
        }

        return self._left_out_fault(cc, d, e, lit, x, unwrap!(body))
    }

    /// Of _braces_fault: `body`, which serves `x`, has no value for a field
    /// the braces leave out: one with no default, or one that stays unset and
    /// is read before anything sets it
    priv fn _left_out_fault(self,
                            cc:   *ConformanceChecking,
                            d:    *Deduction,
                            e:    *InstanceEntry,
                            lit:  *ExtentLiteral,
                            x:    *Type,
                            body: *Decl) -> bool {
        var *n   = unwrap!(lit->braces)
        var ty   = self._tu.str(x)
        var fs   = decl_fields(body)
        var sub  = Substitution(self.sc)
        var left = sub.omitted_fields(n, body)
        for var i: usize = 0; i < left.size(); ++i {
            var why = Substitution(self.sc).why_omitted_field_has_no_default(
                x,
                left[i],
            )

            if why.is_empty() {
                continue
            }

            var nm = self.sc->ctx->get_spelling(left[i]->name)
            return self._report_braces(
                cc,
                e,
                lit,
                DiagID::SC371E,
                f"this initializer leaves out field '{nm}' of '{ty}', which then needs a default, and {why}",
                lit->at,
                left[i]->range,
                f"'{nm}' is declared here {left[i]->no_value_text()}",
            )
        }

        // delayed init's error, at a read MoveCheck kept for the instances
        // this body serves
        for var i: usize = 0; i < lit->unset_reads.size(); ++i {
            var *r    = lit->unset_reads.get(i)
            var *f    = unwrap!(r->field)
            var *read = unwrap!(r->read)
            var here  = false
            for var j: usize = 0; !here && j < fs.size(); ++j {
                here = fs[j] == f
            }

            if !here || cc->site_ruled_out(read as usize as u64, d) != 0 {
                continue
            }

            var nm = self.sc->ctx->get_spelling(f->name)
            var s  = Substitution(self.sc)
            s.collect_unset_field(x, f, nm)
            if s.unset.size() == 0 {
                continue
            }

            // with several parts unset, a store may have set the first
            var path = if (s.unset.size() == 1) => (s.unset.paths[0].copy()) else => nm.copy()
            return self._report_braces(
                cc,
                e,
                lit,
                DiagID::SC179E,
                f"a '{ty}' is used before its field '{path}' is set, and {s.unset.whys[0]}",
                lit->at,
                f->range,
                f"'{nm}' is declared here without an initializer",
                read->range,
            )
        }

        return false
    }

    /// Of _braces_fault: `body` takes the values through a constructor, where
    /// the aggregate `checked` has them in braces. A class object, or a value of
    /// a type only the instance knows, is built inside that constructor, and
    /// every value stored after it is evaluated there too: none of them can leave
    /// the function the braces stand in, nor use a temporary of its statement.
    /// So it is for all of them where a default left out runs between them.
    /// Values written in another order than the fields are stored in run ahead of
    /// the braces, but for one that cannot be moved. Where no value leaves, a
    /// `body` that keeps a field unset is served beside the aggregate
    /// (serves_unset), a temporary or not.
    priv fn _not_in_place(self,
                          cc:       *ConformanceChecking,
                          e:        *InstanceEntry,
                          lit:      *ExtentLiteral,
                          const ty: string,
                          body:     *Decl?,
                          checked:  *Decl?) -> bool {
        if !Speller::braces_call(body) || Speller::braces_call(checked) {
            return false
        }

        var fs    = decl_stored_fields(checked)
        var synth = LowerSynth(self.sc)
        var apart = synth.out_of_order(unwrap!(lit->braces), lit->given)
        var *between? = if (!apart) => (self._default_between(&synth, lit, unwrap!(checked))) else => &null
        var fixed        = false
        var pin:  *Expr? = &null
        var unset        = record_keeps_unset(body)
        for var i: usize = 0; unset && i < lit->given.size(); ++i {
            var *v? = lit->given.get(i)->value
            unset = !leaves_or_suspends(self.sc, v) && !self._panics_out(v)
        }

        for var j: usize = 0; j < fs.size(); ++j {
            var nm = self.sc->ctx->get_spelling(fs[j]->name)
            for var i: usize = 0; i < lit->given.size(); ++i {
                var *v? = lit->given.get(i)->value
                if v == &null || self.sc->ctx->get_spelling(lit->given.get(i)->name) != nm {
                    continue
                }

                var stays = !v->is_lvalue() && never_moves(self.sc, v->type_)
                if pin == &null && (stays || !apart && self._object_value(&synth, v->type_)) {
                    pin   = v
                    fixed = stays
                }

                if pin == &null && between == &null {
                    continue
                }

                var out = leaves_or_suspends(self.sc, v) || self._panics_out(v)
                if out || !(unset && !fixed) && !isa<ListLiteralExpr>(v) && TempScan(&synth, false).holds(unwrap!(v)) {
                    var what: string = if (out) => ("a value that leaves the function or a loop, or waits,")
                                       else => "a value that uses a temporary"
                    var why: string =      if (pin == &null) => ("the braces leave this field out, and its default runs between their values, so")
                                      else if (fixed) => "this value's type can be neither copied nor moved, so"
                                      else => "this value makes an object, and"
                    return self._report_braces(
                        cc,
                        e,
                        lit,
                        DiagID::SC116E,
                        what + f" is not yet supported in braces that build a field in place inside the constructor of '{ty}'",
                        v->range,
                        if (pin == &null) => (unwrap!(between)->range) else => pin->range,
                        why + " the constructor evaluates it where the field is, and every value that runs after it too; compute the other value in a local first",
                    )
                }
            }
        }

        return false
    }

    /// The field the braces of `lit` leave out whose default runs ahead of one of
    /// their values in a declaration that can serve them; null for none.
    priv fn _default_between(self,
                             synth:   *LowerSynth,
                             lit:     *ExtentLiteral,
                             checked: *Decl) -> *FieldDecl? {
        var *n            = unwrap!(lit->braces)
        var at:   [usize]
        var from: [*Decl]
        if !synth->declared_positions(n, lit->given, &at) {
            return &null
        }

        from.push(checked)
        synth->spec_positions(n, lit->given, &at, &from)
        for var i: usize = 0; i < from.size(); ++i {
            var *f? = synth->default_ahead(
                from[i],
                lit->given,
                at,
                i * lit->given.size(),
            )

            if f != &null {
                return f
            }
        }

        return &null
    }

    /// A value of type `t`, or an element of an array of it, is a class object
    /// or has a type only the instance knows.
    priv fn _object_value(self, synth: *LowerSynth, t: *Type?) -> bool {
        var *c? = canon_unqual(t)
        while isa_and_present<FixedArrayType>(c) {
            c = canon_unqual(cast<FixedArrayType>(unwrap!(c))->element)
        }

        return c != &null && (c->is_dependent() || synth->is_class_value(c))
    }

    /// A call or a `panic` in `v` can panic past every `try` in it.
    priv fn _panics_out(self, v: *Expr?) -> bool {
        var w = PanicWalk(self.sc)
        w.walk_expr(v)
        return w.escape.size() > 0
    }

    /// The instance field `nm` of the record `rd` declares, or null.
    priv fn _field_named(self, rd: *Decl?, const nm: string) -> *FieldDecl? {
        var fs = decl_fields(rd)
        for var i: usize = 0; i < fs.size(); ++i {
            if !is_null_addr(fs[i])
                && !fs[i]->is_static()
                && self.sc->ctx->get_spelling(fs[i]->name) == nm {
                return fs[i]
            }
        }

        return &null
    }

    /// The type of `f` as a field of the record type `of`.
    priv fn _field_type(self, of: *Type?, f: *FieldDecl?) -> *Type? {
        if f == &null || f->type_ == &null {
            return &null
        }

        return Substitution(self.sc).member_through(of, unwrap!(f->type_)->canonical)
    }

    /// `v0` is an untyped literal, or arithmetic over such literals alone, which
    /// a field works out in its own type `want`: every literal has to fit it, and
    /// it has to have the operators (`100 + 100` wraps in an i8, `300 - 200` does
    /// not fit). A shift wraps too, its count below the type's width, and a
    /// fraction must not round to an infinity. Clears `fits` where one does
    /// not. With `kept` one that `want` has not the operators for fits too, by the
    /// number of its own type: a `-` for an unsigned type, an operator on integers
    /// for a float. False for any other value.
    priv fn _constant_fits(self,
                           ovl:  *OverloadResolution,
                           v0:   *Expr?,
                           want: *Type,
                           kept: bool,
                           fits: *bool) -> bool {
        var *v? = given_value(v0, true)
        var a   = ArgInfo()
        if v == &null {
            return false
        }

        if literal_shape_of(self.sc->ctx, unwrap!(v), &a) {
            // a number that is an infinity there is Converted
            var number = a.lit == LitKind::Int || a.lit == LitKind::Float
            *fits = *fits && ovl->literal_takes(&a, want, !number)
            return true
        }

        var *n?   = dyn_cast_if_present<NullableType>(canon_unqual(want))
        var *t?   = canon_unqual(if (n != &null) => (n->inner) else => want)
        var *bt?  = dyn_cast_if_present<BuiltinType>(t)
        var whole = bt != &null && builtin_info(bt->builtin)->is_integer()
        var real  = bt != &null && builtin_info(bt->builtin)->is_float()
        var *u?   = dyn_cast_if_present<UnaryOperatorExpr>(v)
        if u != &null {
            var flip = u->op_token.kind == TokenKind::OpTilde
            if u->resolved_op != &null
                || !flip && u->op_token.kind != TokenKind::OpMinus
                || !self._constant_fits(ovl, u->operand, want, kept, fits) {
                return false
            }

            *fits = *fits
                && (if (whole) => (flip || kept || builtin_info(unwrap!(bt)->builtin)->is_signed())
                    else => (!flip || kept) && real)
            return true
        }

        var *b? = dyn_cast_if_present<BinaryOperatorExpr>(v)
        if b == &null
            || b->resolved_op != &null
            || !self._constant_fits(ovl, b->lhs, want, kept, fits)
            || !self._constant_fits(ovl, b->rhs, want, kept, fits) {
            return false
        }

        var k = b->op_token.kind
        if k == TokenKind::OpPlus
            || k == TokenKind::OpMinus
            || k == TokenKind::OpStar
            || k == TokenKind::OpSlash {
            *fits = *fits && (whole || real)
            return true
        }

        *fits = *fits && (whole || kept && real)
        if k == TokenKind::OpLessLess || k == TokenKind::OpGreaterGreater {
            *fits = *fits
                && (real
                    || literal_result_of(b->rhs, &a)
                        && !a.lit_neg
                        && a.lit_lo < unwrap!(bt)->size_bits)
            return true
        }

        return k == TokenKind::OpPercent
            || k == TokenKind::OpAmp
            || k == TokenKind::OpPipe
            || k == TokenKind::OpCaret
    }

    /// `v` initializes a field of type `want` by the rules ControlTyping
    /// holds a field's value to: an untyped constant by the type it is given,
    /// a list or tuple literal element by element, any other value by its
    /// type at the instance. An operator whose type does not fit can have it
    /// from the field it was checked against: the numbers it is worked out from
    /// have to fit then (number_leaves), and what it comes to is converted.
    /// `was`: the type of that field, at the instance; the same type takes the
    /// same values. A wider field takes an operator from it only where that one
    /// works it out to the same number (FieldNumber); `_worked_in` is its type where
    /// it does not. True too for a value whose type is open here: the backend
    /// refuses it. `at`: what `v0` is a value of.
    priv fn _value_fits(self,
                        d:    *Deduction,
                        conv: *Conversion,
                        ovl:  *OverloadResolution,
                        v0:   *Expr?,
                        was:  *Type?,
                        want: *Type,
                        at:   BracePart = BracePart::Field) -> bool {
        // worked out in the field's own type there
        var *own?    = written_value(v0)
        var *choice? = field_choice(v0)
        for var i: usize = 0; choice != &null && i < choice->numbers.size(); ++i {
            if choice->numbers[i] == canon_unqual(want) && !any_drops(self.sc, choice->open, d) {
                return true
            }
        }

        for var i: usize = 0; i < self._forms.size(); ++i {
            var *f = self._forms.get(i)
            if !f->dropped
                && f->of == own
                && f->number == canon_unqual(want)
                && !any_drops(self.sc, f->open, d) {
                return true
            }
        }

        var *v? = given_value(own, false)
        if v == &null
            || v->is_poisoned()
            || want->is_dependent()
            || was != &null && canon_unqual(was) == canon_unqual(want) {
            return true
        }

        // a list, a tuple and a nullable are built of numbers their own type has
        var kept = at == BracePart::Field && !isa_and_present<NullableType>(canon_unqual(want))
        var fits = true
        if self._constant_fits(ovl, v, want, kept, &fits) {
            return fits
        }

        var arms: [*Expr?]
        if value_arms_of(unwrap!(v), &arms) {
            for var i: usize = 0; i < arms.size(); ++i {
                if !self._value_fits(d, conv, ovl, arms[i], was, want, at) {
                    return false
                }
            }

            return true
        }

        var *l?    = dyn_cast<ListLiteralExpr>(unwrap!(v))
        var *arr?  = dyn_cast_if_present<FixedArrayType>(canon_unqual(want))
        var *have? = d->substitute(v->type_)
        if arr != &null {
            // an array is initialized from a list literal and nothing else
            if l == &null || !arr->has_number() {
                return l != &null
            }

            var *from? = dyn_cast_if_present<FixedArrayType>(canon_unqual(have))
            if from != &null && from->has_number() && from->size_bits != arr->size_bits {
                return false
            }

            var part: *Type? = &null
            if from != &null {
                part = from->element
            }

            for var i: usize = 0; i < l->elements.size(); ++i {
                if !self._value_fits(
                    d,
                    conv,
                    ovl,
                    l->elements[i],
                    part,
                    arr->element,
                    if (at == BracePart::Tuple) => (at) else => BracePart::Element,
                ) {
                    return false
                }
            }

            return true
        }

        var *t? = dyn_cast<TupleLiteralExpr>(unwrap!(v))
        if t != &null {
            var *tt? = conv->tuple_literal_target(want, t->elements.size())
            if tt != &null {
                var to   = self._tu.tuple_elems(tt)
                var from = self._tu.tuple_elems(have)
                for var i: usize = 0; i < t->elements.size(); ++i {
                    var part: *Type? = &null
                    if i < from.size() {
                        part = from[i]
                    }

                    if !self._value_fits(
                        d,
                        conv,
                        ovl,
                        t->elements[i],
                        part,
                        to[i],
                        BracePart::Tuple,
                    ) {
                        return false
                    }
                }

                return true
            }
        }

        if have == &null || have->is_dependent() {
            return true
        }

        // a view of a literal or a temporary array would outlive it
        if self._tu.is_slice(want) && (l != &null || self._tu.views_temp_storage(v, want)) {
            return false
        }

        var held = conv->implicit(have, want) != ImplicitRank::None
        var taken = held || was != &null && conv->implicit(was, want) != ImplicitRank::None
        var leaves: [*Expr]
        if !taken
            && (!number_leaves(self.sc->ctx, v, &leaves)
                || !Speller::number_slot(have, want, true)) {
            return false
        }

        self._too_many = false
        if !FieldNumber::same(
            self.sc->ctx,
            &self._ce,
            d,
            unwrap!(v),
            was,
            want,
            at,
            &self._too_many,
        ) {
            self._worked_in = have
            self._cast_held = held && at != BracePart::Tuple
            return false
        }

        if taken {
            return true
        }

        for var i: usize = 0; i < leaves.size(); ++i {
            if !self._value_fits(d, conv, ovl, leaves[i], was, want, at) {
                return false
            }
        }

        return true
    }

    /// The report of _braces_fault: `at` the part of the braces it is about,
    /// `decl` the declaration that refuses it, `used` where the value is
    /// read when that is the fault. Always true.
    priv fn _report_braces(self,
                           cc:         *ConformanceChecking,
                           e:          *InstanceEntry,
                           lit:        *ExtentLiteral,
                           id:         DiagID,
                           what:       string,
                           at:         SourceRange,
                           decl:       SourceRange,
                           const says: string,
                           used:       SourceRange = SourceRange::invalid()) -> bool {
        var inst = cc->inst_name(e)
        var use_ =      if (self._receiver_at.start.is_valid()) => (self._receiver_at)
                   else if (e->use_at.start.is_valid()) => (e->use_at)
                   else => lit->at
        var b = self.sc->diag->report(id, use_.start, what)
        b.first(use_, f"'{inst}' is instantiated here")
        b.note(at.start, "the braces are written here")->child_first(at)
        if used.start.is_valid() && !(used == at) {
            b.note(used.start, "the value is used here")->child_first(used)
        }

        b.note(decl.start, says)->child_first(decl)
        cc->chain_notes(&b, e)
        b.emit()
        return true
    }

    /// The definition's operand rules (LaneOps::form_result) for the
    /// dependent form `call` of kind `k`, on its written type argument and
    /// argument types as the substitution `d` makes them.
    priv fn _operand_fault(self,
                           d:          *Deduction,
                           k:          LaneFormKind,
                           const name: string,
                           call:       *CallExpr) -> LaneFormFault {
        var f = LaneForm{}
        f.kind = k
        f.name = name.copy()
        f.ok   = true
        var *gargs?         = callee_generic_args(call->callee)
        var targs:  [*Type]
        if gargs != &null && unwrap!(gargs)->size() == 1 && explicit_canon_args(unwrap!(gargs), &targs) {
            f.v = self._tu.as_value(d->substitute(targs[0]))
        }

        var types: [*Type?]
        for var i: usize = 0; i < call->args.size(); ++i {
            var *t? = call->args[i]->type_
            if t != &null && lane_dependent(t) {
                t = d->substitute(if (unwrap!(t)->canonical != &null) => (unwrap!(t)->canonical) else => t)
            }

            // A shuffle's index list is untyped (CallTyping).
            if lane_dependent(t) {
                return LaneFormFault{}
            }

            types.push(if (t != &null) => (self._tu.as_value(t)) else => &null)
        }

        return LaneOps(self.sc, &self._tu).instance_fault(call, &f, types)
    }

    /// The not-constant and out-of-range errors for a shuffle index whose value at the instance is
    /// `x`: a number in `0 .. 2N - 1`, N the operands' lanes there.
    /// Operands that are no lane vector there are the form's own fault.
    priv fn _index_fault(self,
                         d:    *Deduction,
                         lit:  *ExtentLiteral,
                         call: *CallExpr,
                         x:    *Type) -> LaneFormFault {
        var out   = LaneFormFault{}
        var count = lit->count
        if count == 0 {
            var *t? = call->args[0]->type_
            if t != &null {
                t = d->substitute(if (unwrap!(t)->canonical != &null) => (unwrap!(t)->canonical) else => t)
            }

            var *vl? = as_lane(self._tu.as_value(t))
            if vl == &null {
                return out
            }

            count = (vl->lanes as usize) * 2
        }

        var *te? = dyn_cast<TypeExpr>(x)
        if te == &null || !te->is_exact() {
            out.msg = "a shuffle index is an integer constant the compiler computes itself; this one calls an 'eval fn'"
            out.code = DiagCode(DiagID::SC430E)
            return out
        }

        if !te->vneg && te->vmag < (count as u64) {
            return out
        }

        var sign = if (te->vneg) => ("-") else => ""
        out.msg = f"shuffle index {sign}{te->vmag} is out of range: the operands have {count / 2} lanes each, so an index is 0 to {count - 1}"
        out.code = DiagCode(DiagID::SC429E)
        return out
    }

    /// Judges the deferred hole `lit`, whose value is `x` in the instance
    /// `e`: a fault goes to `holes`, and a conversion the hole prints through
    /// is held to its interface's panic set.
    priv fn _judge_hole(self,
                        cc:    *ConformanceChecking,
                        rule:  *FormatRule,
                        e:     *InstanceEntry,
                        lit:   *ExtentLiteral,
                        x:     *Type,
                        holes: *[HoleFault]) {
        var f = HoleFault()
        if self._hole_fault(rule, lit, x, &f) {
            holes->push(f)
            return
        }

        for var r: usize = 0; r < rule->rows.size(); ++r {
            PanicEffectChecking(self.sc).hold_row(
                rule->rows[r],
                e->use_at,
                self._hole_text(cc, e, lit, x),
                e,
                lit->at,
            )
        }
    }

    /// Whether the deferred hole `lit`, whose value is `x` at this
    /// instance, is an error by the concrete hole's rule, the fault in `f`.
    /// A type still dependent is C++'s to judge.
    priv fn _hole_fault(self,
                        rule: *FormatRule,
                        lit:  *ExtentLiteral,
                        x:    *Type,
                        f:    *HoleFault) -> bool {
        var *v? = self._tu.as_value(x)
        if v == &null || unwrap!(v)->is_dependent() || unwrap!(v)->is_instantiation_dependent() {
            return false
        }

        f->lit = lit
        f->x   = x
        rule->rows.clear()
        var h = FormatHole{}
        h.kind     = FormatKind::None
        h.deferred = false
        if !rule->classify(unwrap!(v), &h, &f->why) {
            return f->why != ""
        }

        if h.deferred || h.kind != FormatKind::None && !rule->prints_name(unwrap!(v)) {
            return false
        }

        // a deferred hole takes no spec, so never `?`
        rule->asks(unwrap!(v), false, &f->miss)
        return f->miss != &null
    }

    /// What the deferred hole `lit` prints in the instance `e`: an `x`.
    priv fn _hole_text(self,
                       cc:  *ConformanceChecking,
                       e:   *InstanceEntry,
                       lit: *ExtentLiteral,
                       x:   *Type) -> string {
        return f"this hole is '{self._tu.str(lit->type_)}', which is '{self._tu.str(x)}' in '{cc->inst_name(e)}'"
    }

    /// The instance's deferred holes, at its use: SC162E for each whose type
    /// misses the interface asked for, and one SC081E, as _report, for those
    /// with no formatter, from the first; every further one a note.
    priv fn _report_holes(self, cc: *ConformanceChecking, e: *InstanceEntry, holes: *[HoleFault]) {
        var inst         = cc->inst_name(e)
        var bad: [usize]
        for var i: usize = 0; i < holes->size(); ++i {
            var *f = &(*holes)[i]
            if f->miss == &null {
                bad.push(i)
                continue
            }

            var *l = unwrap!(f->lit)
            cc->report_miss(
                if (e->use_at.start.is_valid()) => (e->use_at) else => l->at,
                unwrap!(f->miss),
                e,
                self._hole_text(cc, e, l, unwrap!(f->x)),
                l->at,
            )
        }

        if bad.size() == 0 {
            return
        }

        var *first = &(*holes)[bad[0]]
        var *lit   = unwrap!(first->lit)
        var at = if (e->use_at.start.is_valid()) => (e->use_at) else => lit->at
        var b = self.sc->diag->report(
            DiagID::SC081E,
            at.start,
            first->why.copy(),
        )

        b.first(at, f"'{inst}' is instantiated here")
        b.note(
            lit->at.start,
            self._hole_text(cc, e, lit, unwrap!(first->x)),
        )->child_first(lit->at)

        for var i: usize = 1; i < bad.size(); ++i {
            var *f = &(*holes)[bad[i]]
            var *l = unwrap!(f->lit)
            b.note(l->at.start, f"this hole too: {f->why}")->child_first(l->at)
        }

        cc->chain_notes(&b, e)
        b.emit()
    }

    /// TypeUtil::list_extent_error for `lit` as the array `a`.
    priv fn _extent_error(self, a: *FixedArrayType, lit: *ExtentLiteral) -> string {
        return self._tu.list_extent_error(
            a,
            if (lit->fills) => (a->size_bits as usize) else => lit->count,
        )
    }

    /// One SC079E per instance, at its use: every bad literal of the body
    /// sits at that one use, and the engine drops a second report with the
    /// same code, place and text, so each literal is a note of the one
    /// report, never a report of its own.
    priv fn _report(self,
                    cc:  *ConformanceChecking,
                    e:   *InstanceEntry,
                    lit: *[*ExtentLiteral],
                    a:   *[*FixedArrayType]) {
        var inst   = cc->inst_name(e)
        var *first = (*lit)[0]
        var at = if (e->use_at.start.is_valid()) => (e->use_at) else => first->at
        var b = self.sc->diag->report(
            DiagID::SC079E,
            at.start,
            self._extent_error((*a)[0], first),
        )

        b.first(at, f"'{inst}' is instantiated here")
        b.note(
            first->at.start,
            f"this literal is '{self._tu.str(first->type_)}', which is '{self._tu.str((*a)[0])}' in '{inst}'",
        )->child_first(first->at)
        for var i: usize = 1; i < lit->size(); ++i {
            var *l = (*lit)[i]
            b.note(
                l->at.start,
                f"this literal too: {self._extent_error((*a)[i], l)}",
            )->child_first(l->at)
        }

        cc->chain_notes(&b, e)
        b.emit()
    }
}
