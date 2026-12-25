/// --- The Kairo Project ----------------------------- Sema/Lower/Zst.k --- ///
///
/// Zero-sized types (AST/ZeroSized.k) in bodies: every place their layout
/// changes what a use means, rewritten into core nodes and two named
/// runtime-support calls, so the backend prints and decides nothing.
///
///   \detail
///     A field not stored as its type (zst_field_form Wrapped or Member) is
///     read through its member wrapper; the chain is cut at that step:
///       x.f.g        ->  mv(x.f).g             (PreambleHelper::MemberValue)
///       &x.f         ->  &mv(x.f)
///       put(x.f, s)  ->  put(*&mv(x.f), s)     a deferred f-string hole's put
///     A member of a zero-sized union (zst_union_member) has no storage:
///       u.a          ->  *(&u as unsafe *A)
///       U { a: e }   ->  ({ e; U {} })         every impure value, in written order
///     A pointer whose pointee is zero-sized steps by 0. Zero-sized in every
///     instance, the step goes and its operand is still evaluated:
///       p + i        ->  ({ i; p })            `p` when `i` is pure
///       p[i]         ->  *({ i; p })
///       ++p, p++     ->  p
///     Decided per instance, the integer becomes `zst_step<T>(i)`, which is
///     `i` where `sizeof T != 0` and 0 otherwise (PreambleHelper::Step):
///       p + i        ->  p + step<T>(i)
///       ++p / p++    ->  p += step<T>(1)  /  (p += step<T>(1)) - step<T>(1)
///     `sizeof T`: 0 for a T zero-sized in every instance; per instance the
///     node is stamped (SizeOfExpr::instance_sized). `alignof T` is stamped
///     wherever T may be zero-sized (`void` has no backend alignment).
///
///     Each written operand is evaluated once, in the order written:
///     SequenceLowering left at most one operand with an effect per node.
///
///     A field value of a struct literal is deferred
///     (UnaryOperatorExpr::deferred) where something other than a plain
///     member takes it: the memberwise constructor of a record that declares
///     a constructor, or a zero-sized field's wrapper. Each evaluates it
///     where it builds the field, so every literal builds its values in
///     place, in declared order, with the defaults in their places:
///       R { y: f(), a: A() }  ->  R { y: defer f(), a: defer A() }
///     _defer_fields has when a value may be. The elements of a zero-sized
///     array's literal are deferred alike: its class takes them.
///
///     The same walk adds `@overlap` to every field the layout overlaps,
///     which is what the record printer renders, and stamps
///     FieldDecl::zst_offset for a wrapped field of a record whose layout
///     Sema knows; the wrapper reads its value there.
///
///   \par Postcondition
///     No chain step reads a wrapped field or a zero-sized union's member
///     directly, and no builtin pointer step over a zero-sized pointee
///     remains, except a `.` step only an instance resolves (no decl): a
///     member reached through it, or its address, is taken through `mv`,
///     so it is the value's; read as a value it is the wrapper, which the
///     backend rejects where a value is needed.
///
///   Phase: LOWER, after StringLowering. Every chain a lowering mints is final here, and a
///   user operator is a call, so a pointer operator left is the builtin one.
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
ffi "c++" import "llvm/ADT/DenseMap.h"

import AST::ASTSupport::FrozenList
import AST::DeclFacts::{
    decl_is_imported,
    decl_is_instance,
    decl_stored_fields,
    peel_ref,
    representative,
}
import AST::LangItems::PreambleHelper
import AST::Node::Base::{
    Decl,
    Expr,
    Stmt,
    Type,
}
import AST::Node::CanonicalNodes::{
    BuiltinKind,
    QUAL_CONST,
    RecordType,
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
    ParamDecl,
    StructDecl,
    UnionDecl,
}
import AST::Node::Expressions::{
    AlignOfExpr,
    AnonInitializerExpr,
    AssignOperatorExpr,
    BinaryOperatorExpr,
    CallExpr,
    CastMode,
    ClosureExpr,
    IfExpr,
    InitField,
    InitListExpr,
    ListLiteralExpr,
    MatchExpr,
    NamedInitializerExpr,
    ParenExpr,
    SizeOfExpr,
    StmtExpr,
    SubscriptExpr,
    TryCatchExpr,
    UnaryOperatorExpr,
    UnsafeExpr,
    raw_ordered,
    set_in_braces,
    set_values_apart,
}
import AST::Node::PrimaryExpressions::{
    ChainExpr,
    NamedIdentExpr,
}
import AST::Node::Statements::{
    CompoundStmt,
    ExpressionStmt,
}
import AST::Node::Types::{
    CXXLValueRefType,
    CXXRValueRefType,
    FixedArrayType,
    FunctionPointerType,
    GenericParamType,
    PointerType,
}
import AST::Visitor::ASTWriter::{
    ASTWriter,
    ListBuilder,
}
import AST::Visitor::RecursiveASTVisitor::RecursiveASTVisitor
import AST::ZeroSized::{
    ZstFieldForm,
    ZstVerdict,
    zst_align_queried,
    zst_decl_verdict,
    zst_field_form,
    zst_pointee_verdict,
    zst_union_member,
    zst_verdict,
}
import Codegen::Spell::Spell::Speller
import Diagnostic::Code::DiagCode
import Diagnostic::Registry::DiagID
import Location::SourceRange::SourceRange
import Optimize::EnumLayout::EnumLayoutQuery
import Sema::Check::ClassLifecycle::{
    LifecycleTri,
    cannot_move,
    lifecycle_of,
    never_moves,
}
import Sema::Check::ControlFlowAnalysis::leaves_or_suspends
import Sema::Lower::LowerStep::LowerStep
import Sema::Lower::LowerSynth::LowerSynth
import Sema::Lower::Sequence::moved_place
import Sema::SemaContext::{
    SemaContext,
    SemaPhase,
}
import Sema::Type::Substitution::Substitution
import Sema::Type::TypeUtil::TypeUtil
import Support::NullAddr::is_null_addr
import Token::TokenKind::TokenKind

/// Whether a field value holds, below its root, an object that lives to the
/// end of the statement the value is written in: a class temporary, a
/// literal's backing array, a closure. A nested initializer's field values
/// are built in place, and a block's locals end with the block, so neither
/// counts.
pub class TempScan derives RecursiveASTVisitor<TempScan> {
    pub var  found:  bool        = false
    priv var _synth: *LowerSynth
    /// A value whose instance decides what it is counts (instance_object).
    priv var _generic: bool
    /// The values built in place: the root, and what stands for it.
    priv var _placed: [*Expr]
    /// What a block that is not built in place comes to: that object alone is
    /// left out, not one an arm in it makes.
    priv var _excused: [*Expr]

    fn TempScan(self, synth: *LowerSynth, generic: bool) {
        self._synth   = synth
        self._generic = generic
    }

    pub fn holds(self, root: *Expr) -> bool {
        self._place(root)
        self.dispatch_expr(root)
        return self.found
    }

    priv fn _place(self, e: *Expr?) {
        if e != &null {
            self._placed.push(unwrap!(e))
        }
    }

    priv fn _hit(self) -> bool {
        self.found = true
        self.stop  = true
        return false
    }

    fn visit_expr(self, n: *Expr) -> bool {
        if TempScan::_has(self._placed, n) || TempScan::_has(self._excused, n) {
            return true
        }

        // a `T?` holds its `T`
        var tu  = TypeUtil(self._synth->sc)
        var *c? = canon_unqual(tu.strip_nullables(n->type_))
        if n->value_category == Expr::ValueCategory::RValue
            && (self._synth->is_class_value(c)
                || self._generic && self._synth->instance_object(c)) {
            return self._hit()
        }

        return true
    }

    fn visit_paren_expr(self, n: *ParenExpr) -> bool {
        self._pass(n, n->inner)
        return true
    }

    fn visit_unsafe_expr(self, n: *UnsafeExpr) -> bool {
        self._pass(n, n->operand)
        return true
    }

    /// The arm taken is the object the conditional makes.
    fn visit_if_expr(self, n: *IfExpr) -> bool {
        if TempScan::_has(self._placed, n) {
            self._place(n->then_expr)
            self._place(n->else_expr)
            for var i: usize = 0; i < n->else_ifs.size(); ++i {
                self._place(n->else_ifs.get(i)->body)
            }
        }

        return true
    }

    /// `inner` is the value of `n`, or of a field of it: in place, or left out,
    /// when `n` is.
    priv fn _pass(self, n: *Expr, inner: *Expr?) {
        if TempScan::_has(self._placed, n) {
            self._place(inner)
        } else if inner != &null && TempScan::_has(self._excused, n) {
            self._excused.push(unwrap!(inner))
        }
    }

    priv static fn _has(const list: [*Expr], e: *Expr) -> bool {
        for var i: usize = 0; i < list.size(); ++i {
            if list[i] == e {
                return true
            }
        }

        return false
    }

    fn visit_named_initializer_expr(self, n: *NamedInitializerExpr) -> bool {
        self._pass_fields(n, n->fields)
        return true
    }

    fn visit_anon_initializer_expr(self, n: *AnonInitializerExpr) -> bool {
        self._pass_fields(n, n->fields)
        return true
    }

    priv fn _pass_fields(self, n: *Expr, fields: FrozenList<InitField>) {
        for var i: usize = 0; i < fields.size(); ++i {
            self._pass(n, fields.get(i)->value)
        }
    }

    fn visit_init_list_expr(self, n: *InitListExpr) -> bool {
        return self._hit()
    }

    fn visit_list_literal_expr(self, n: *ListLiteralExpr) -> bool {
        return self._hit()
    }

    fn visit_closure_expr(self, n: *ClosureExpr) -> bool {
        return self._hit()
    }

    fn traverse_unary_operator_expr(self, n: *UnaryOperatorExpr) -> *UnaryOperatorExpr {
        // judged when it was deferred
        if n->deferred {
            return n
        }

        if n->materialize {
            self._hit()
            return n
        }

        return RecursiveASTVisitor<TempScan>::traverse_unary_operator_expr(
            self,
            n,
        )
    }

    /// Each is lowered to a block, whose temporaries end inside it.
    fn traverse_try_catch_expr(self, n: *TryCatchExpr) -> *TryCatchExpr {
        return n
    }

    fn traverse_match_expr(self, n: *MatchExpr) -> *MatchExpr {
        return n
    }

    fn traverse_stmt_expr(self, n: *StmtExpr) -> *StmtExpr {
        var k = n->body->body.size()
        var *last? = if (k > 0) => (dyn_cast_if_present<ExpressionStmt>(
                         n->body->body[k - 1],
                     ))
                     else => &null
        if last != &null {
            if TempScan::_has(self._placed, n) {
                self._place(last->expr)
            } else {
                self._excused.push(last->expr)
            }

            self.dispatch_expr(last->expr)
        }

        return n
    }
}

pub class ZstLowering derives ASTWriter<ZstLowering> {
    pub var  sc:    *SemaContext
    priv var tu:    TypeUtil
    priv var synth: LowerSynth
    /// A split constructor's first block (CtorInitLowering) and its record:
    /// there `self.x` is x's slot, not yet a member, so it is not cut.
    priv var _pre:       *CompoundStmt? = null
    priv var _pre_owner: *Decl?         = null
    priv var _in_pre:    bool           = false
    /// The records whose fields are stamped (transform_field_decl).
    priv var _laid: llvm::DenseMap<*Decl, bool>

    fn ZstLowering(self, sc: *SemaContext) {
        self.sc    = sc
        self.ctx   = sc->ctx
        self.tu    = TypeUtil(sc)
        self.synth = LowerSynth(sc)
    }

    fn run(self) {
        self.sc->require_phase(SemaPhase::Checked)
        self.sc->begin_lower(LowerStep::Zst)
        if self.sc->tu == &null {
            return
        }

        var run_tu = unwrap!(self.sc->tu)
        ASTWriter<ZstLowering>::run(self, run_tu)
    }

    /// # the split constructor's slots

    fn transform_function_decl(self, n: *FunctionDecl) -> [*Decl] {
        var *saved?  = self._pre
        var *sowner? = self._pre_owner
        self._pre       = &null
        self._pre_owner = &null
        var *b? = n->body_block
        if n->ci_cut && b != &null && unwrap!(b)->body.size() == 2 {
            self._pre = dyn_cast<CompoundStmt>(unwrap!(b)->body[0])
            if n->semantic_dc != &null {
                self._pre_owner = representative(unwrap!(n->semantic_dc)->owner_decl())
            }
        }

        var out = ASTWriter<ZstLowering>::transform_function_decl(self, n)
        self._pre       = saved
        self._pre_owner = sowner
        return out
    }

    fn transform_compound_stmt(self, n: *CompoundStmt) -> [*Stmt] {
        var was = self._in_pre
        if self._pre != &null && n == unwrap!(self._pre) {
            self._in_pre = true
        }

        var out = ASTWriter<ZstLowering>::transform_compound_stmt(self, n)
        self._in_pre = was
        return out
    }

    /// `self.x`, x a field of the record whose split constructor's first
    /// block is being walked: x's slot. A base's field is built already.
    priv fn _slot(self, n: *ChainExpr, d: *Decl?) -> bool {
        if !self._in_pre || n->base == &null || d == &null {
            return false
        }

        var *base? = dyn_cast<NamedIdentExpr>(unwrap!(n->base))
        var *p? = if (base != &null) => (dyn_cast_if_present<ParamDecl>(
                      base->resolved_decl,
                  ))
                  else => &null
        if p == &null || !p->is_self || unwrap!(d)->semantic_dc == &null {
            return false
        }

        return representative(unwrap!(unwrap!(d)->semantic_dc)->owner_decl()) == self._pre_owner
    }

    /// # field reads

    fn transform_chain_expr(self, n: *ChainExpr) -> *Expr {
        var *out = ASTWriter<ZstLowering>::transform_chain_expr(self, n)
        if out != n {
            return out
        }

        return self._cut(n)
    }

    /// `n` cut at its first step that reads a wrapped field or a zero-sized
    /// union's member, the rest of `n` taken from that value; again on the
    /// rest. `n` itself when it has no such step.
    priv fn _cut(self, n: *ChainExpr) -> *Expr {
        for var k: usize = 0; k < n->steps.size(); ++k {
            var *st = n->steps.get(k)
            if st->access_kind == ChainExpr::AccessKind::ColonColon {
                continue
            }

            var *d? = st->resolved_decl
            var un  = zst_union_member(d)
            // a member the instance resolves, read through: its value
            var through = k + 1 < n->steps.size()
                && self._instance_step(st)
                && self._instance_step(n->steps.get(k + 1))
            if !un && !through && zst_field_form(d) == ZstFieldForm::Plain {
                continue
            }

            if k == 0 && self._slot(n, d) {
                continue
            }

            var last = k + 1 == n->steps.size()
            var *v = if (un) => (self._union_read(n, k)) else => self._member_value(n, k, last)
            if through {
                // still the instance's: the printer roots the rest by it
                v->expr_flags = n->expr_flags
            }

            if last {
                return v
            }

            var *rest = ChainExpr::create(self.sc->ctx, n->range, v)
            var steps = ListBuilder<ChainExpr::Step>(self.sc->ctx)
            for var i: usize = k + 1; i < n->steps.size(); ++i {
                steps.push(*n->steps.get(i))
            }

            steps.freeze_into(&rest->steps)
            rest->expr_flags     = n->expr_flags
            rest->type_          = n->type_
            rest->value_category = n->value_category
            return self._cut(rest)
        }

        return n
    }

    /// The chain `n` through step `k`; `n` itself when `k` is its last.
    priv fn _through(self, n: *ChainExpr, k: usize, last: bool) -> *Expr {
        if last {
            return n
        }

        var *st = n->steps.get(k)
        var *pre = ChainExpr::create(
            self.sc->ctx,
            SourceRange(n->range.start, st->range.end),
            n->base,
        )

        var steps = ListBuilder<ChainExpr::Step>(self.sc->ctx)
        for var i: usize = 0; i <= k; ++i {
            steps.push(*n->steps.get(i))
        }

        steps.freeze_into(&pre->steps)
        pre->expr_flags     = n->expr_flags
        pre->type_          = st->resolved_type
        pre->value_category = Expr::ValueCategory::LValue
        return pre
    }

    /// `mv(n through k)`: the wrapped field as its value.
    priv fn _member_value(self, n: *ChainExpr, k: usize, last: bool) -> *Expr {
        var *st  = n->steps.get(k)
        var *pre = self._through(n, k, last)
        return self.synth.preamble_call(
            pre->range,
            PreambleHelper::MemberValue,
            [pre],
            &null,
            st->resolved_type,
            pre->value_category,
        )
    }

    /// `*(&u as unsafe *A)`, `u` the chain before step `k`, A its member's
    /// type: the member is the value at the union's address.
    priv fn _union_read(self, n: *ChainExpr, k: usize) -> *Expr {
        var *st = n->steps.get(k)
        var *u  = if (k == 0) => (unwrap!(n->base)) else => self._through(n, k - 1, false)
        var *a? = st->resolved_type
        if self.tu.has_const(u->type_) {
            a = self.sc->types->qualified(a, QUAL_CONST)
        }

        var *pa? = self.sc->types->pointer(a, true)
        var *at = self.synth.cast_to(
            n->range,
            self.synth.addr_of(u),
            pa,
            CastMode::Unsafe,
        )

        return self.synth.deref(n->range, at, st->resolved_type)
    }

    /// A deferred f-string hole's put (CallExpr::fmt_dyn) binds its value
    /// by reference and may print its address: a wrapped field goes as the
    /// place `*&mv(x.f)`, as `x.f` would, or the backend's by-value argument
    /// rule copies a call's result and the put sees the copy. Only here:
    /// a by-value parameter makes that copy anyway, and a non-const `&`
    /// elsewhere would read as a write of `x` to ParamPassInference.
    fn transform_call_expr(self, n: *CallExpr) -> *Expr {
        var *out = ASTWriter<ZstLowering>::transform_call_expr(self, n)
        if out != n || !n->fmt_dyn {
            return out
        }

        for var i: usize = 0; i < n->args.size(); ++i {
            var *a = n->args[i]
            var *hc? = if (!is_null_addr(a)) => (dyn_cast<CallExpr>(a)) else => &null
            if hc != &null && hc->helper_call == PreambleHelper::MemberValue && a->is_lvalue() {
                (*n->args.get(i)) = self.synth.deref(
                    a->range,
                    self.synth.addr_of(a),
                    a->type_,
                )
            }
        }

        return n
    }

    /// `U { a: e }`, U a zero-sized union: `({ e; U {} })`. Any other
    /// initializer: its values deferred (_defer_fields).
    fn transform_named_initializer_expr(self, n: *NamedInitializerExpr) -> *Expr {
        var *out = ASTWriter<ZstLowering>::transform_named_initializer_expr(
            self,
            n,
        )

        if out != n {
            return out
        }

        self._defer_fields(n, n->fields)
        return self._union_init(n, &n->fields)
    }

    fn transform_anon_initializer_expr(self, n: *AnonInitializerExpr) -> *Expr {
        var *out = ASTWriter<ZstLowering>::transform_anon_initializer_expr(
            self,
            n,
        )

        if out != n {
            return out
        }

        self._defer_fields(n, n->fields)
        return self._union_init(n, &n->fields)
    }

    priv fn _union_init(self, n: *Expr, fields: *FrozenList<InitField>) -> *Expr {
        var *rt? = dyn_cast_if_present<RecordType>(canon_unqual(n->type_))
        if fields->size() == 0
            || rt == &null
            || !isa_and_present<UnionDecl>(rt->decl)
            || zst_decl_verdict(rt->decl) != ZstVerdict::Yes {
            return n
        }

        var stmts = ListBuilder<*Stmt>(self.sc->ctx)
        for var i: usize = 0; i < fields->size(); ++i {
            // a pure value has nothing to run
            var *v? = fields->get(i)->value
            if v != &null && !LowerSynth::pure(v) {
                stmts.push(ExpressionStmt::create(self.sc->ctx, v->range, v))
            }
        }

        var none = ListBuilder<InitField>(self.sc->ctx)
        none.freeze_into(&*fields)
        stmts.push(ExpressionStmt::create(self.sc->ctx, n->range, n))
        return self.synth.stmt_expr(n, &stmts, n->type_)
    }

    /// # deferred values

    /// A literal of a zero-sized array, in whatever position: the array's
    /// constructor takes the elements, so each class value and each array is
    /// deferred to be built once, in it. Where a copy runs no code there is
    /// nothing to save, and a part built in the order written (raw_ordered)
    /// is in place.
    fn transform_init_list_expr(self, n: *InitListExpr) -> *Expr {
        var *out = ASTWriter<ZstLowering>::transform_init_list_expr(self, n)
        if out != n || raw_ordered(n) || zst_verdict(n->type_) != ZstVerdict::Yes {
            return out
        }

        var facts = lifecycle_of(self.sc)->facts_of_type(canon_unqual(n->type_))
        if facts.trivially_copyable == LifecycleTri::Yes
            && facts.trivial_dtor == LifecycleTri::Yes {
            return n
        }

        var whole = n->elements.size() > 0 && isa<InitListExpr>(n->elements[0])
        if !(whole || self._builds_class(n)) || !self._deferrable(n, n->type_) {
            return n
        }

        return self._defer(n, n->type_)
    }

    /// The values of `fields`, record initializer `n`'s, deferred where a
    /// constructor or a wrapper takes them, in place.
    ///
    /// Through the memberwise constructor it is every value, or those from
    /// the first that cannot be moved on (_defer_pinned): one left where it is
    /// written runs before every deferred one, whatever the declared order.
    /// A constant, and a place read when the field is built, have no order
    /// and stay as they are. None too when it could not tell: no class value
    /// to build in place, and no default left to run between the written ones.
    ///
    /// shortcut: a record with dependent fields keeps its values where they
    /// are written, but for one that cannot be moved (_defer_pinned); defer
    /// them all once a generic record's members are lowered per instance
    ///
    /// shortcut: beside a field that cannot move, a temporary of type `T` in
    /// another value ends with that value, hold it ahead of the statement
    /// once SequenceLowering knows which values are deferred
    priv fn _defer_fields(self, n: *Expr, fields: FrozenList<InitField>) {
        if n->is_poisoned() || fields.size() == 0 || n->type_ == &null {
            return
        }

        if Speller::dependent_record(n->type_) != &null {
            self._defer_generic(n, fields)
            return
        }

        if unwrap!(n->type_)->is_dependent() || unwrap!(n->type_)->is_instantiation_dependent() {
            return
        }

        var *rt? = dyn_cast_if_present<RecordType>(canon_unqual(n->type_))
        if rt == &null {
            return
        }

        var *layout? = Speller::checked_layout(unwrap!(rt), self.sc->instances)
        if (!isa_and_present<StructDecl>(layout)) && !isa_and_present<ClassDecl>(layout) {
            return
        }

        var at: [usize]
        if decl_is_imported(layout) || !self.synth.declared_positions(n, fields, &at) {
            return
        }

        var declared = decl_stored_fields(layout)
        // Built in the order written, each value is already evaluated where
        // its field is: there too only a wrapper takes one.
        var raw = raw_ordered(n)
        if raw || !Speller::braces_call(layout) {
            for var i: usize = 0; i < fields.size(); ++i {
                var *fd = declared[at[i]]
                var *f  = fields.get(i)
                if f->value != &null
                    && !(raw && (raw_ordered(f->value) || isa_and_present<InitListExpr>(f->value)))
                    && zst_field_form(fd) == ZstFieldForm::Wrapped
                    && self._builds_class(f->value)
                    && self._deferrable(unwrap!(f->value), fd->type_) {
                    f->value = self._defer(unwrap!(f->value), fd->type_)
                }
            }

            return
        }

        // a value that cannot move is built nowhere but in its field
        var moves = true
        for var i: usize = 0; moves && i < at.size(); ++i {
            moves = !cannot_move(
                self.sc,
                self._object_type(declared[at[i]]->type_),
            )
        }

        var need = false
        var any  = false
        for var i: usize = 0; i < fields.size(); ++i {
            var *v? = fields.get(i)->value
            if v == &null {
                return
            }

            if LowerSynth::orderless(unwrap!(v)) {
                continue
            }

            if !self._deferrable(unwrap!(v), declared[at[i]]->type_, moves) {
                self._defer_pinned(
                    n,
                    fields,
                    at,
                    self._slot_types(unwrap!(rt), unwrap!(layout)),
                    false,
                    false,
                    false,
                )

                return
            }

            any  = true
            need = need || self._builds_class(v)
        }

        for var j: usize = 0; any && !need && j < declared.size(); ++j {
            need = !(j in at) && self.synth.default_runs(declared[j])
        }

        if !any || !need {
            return
        }

        for var i: usize = 0; i < fields.size(); ++i {
            var *f = fields.get(i)
            if !LowerSynth::orderless(unwrap!(f->value)) {
                f->value = self._defer(
                    unwrap!(f->value),
                    declared[at[i]]->type_,
                )
            }
        }
    }

    /// The type each stored field of `layout`, the declaration that serves
    /// record `rt`, has in `rt`.
    priv fn _slot_types(self, rt: *RecordType, layout: *Decl) -> [*Type?] {
        var out: [*Type?]
        var sub           = Substitution(self.sc)
        sub.bind_from_record(rt)
        var fs = decl_stored_fields(layout)
        for var i: usize = 0; i < fs.size(); ++i {
            var *t? = fs[i]->type_
            if t != &null
                && (unwrap!(t)->is_dependent() || unwrap!(t)->is_instantiation_dependent()) {
                t = sub.substitute(self._slot_type(t))
            }

            out.push(t)
        }

        return out
    }

    /// _defer_pinned for a generic record, where a declaration that can serve
    /// an instance builds braces through its memberwise constructor.
    /// SequenceLowering::_order_fields left in place only values every
    /// declaration stores in the order written, so the deferred ones run in it
    /// whichever serves.
    priv fn _defer_generic(self, n: *Expr, fields: FrozenList<InitField>) {
        var *rt              = unwrap!(Speller::dependent_record(n->type_))
        var *layout?         = Speller::checked_layout(rt, self.sc->instances)
        var ask              = Speller::braces_ask(rt, self.sc->instances)
        var at:      [usize]
        if raw_ordered(n) || !self.synth.declared_positions(n, fields, &at) {
            return
        }

        if layout != &null && self._apart(fields, at, self._slot_types(rt, unwrap!(layout))) {
            set_values_apart(n)
        }

        if !ask && !Speller::braces_call(layout) {
            return
        }

        // no memberwise constructor takes such an array's elements one by one
        var stored = decl_stored_fields(layout)
        for var i: usize = 0; ask && i < at.size(); ++i {
            if Speller::param_array_field(stored[at[i]]) {
                set_in_braces(n, false)
                return
            }
        }

        var ds    = Speller::serving(rt, self.sc->instances)
        var whole = false
        for var i: usize = 0; i < ds.size(); ++i {
            whole = whole || ask && !Speller::braces_call(ds[i])
        }

        // every declaration's own positions, one list of them after another
        var from: [*Decl]
        var all           = at.copy()
        from.push(unwrap!(layout))
        self.synth.spec_positions(n, fields, &all, &from)
        var runs = false
        for var i: usize = 0; i < from.size(); ++i {
            runs = runs || self.synth.default_ahead(from[i], fields, all, i * at.size()) != &null
        }

        self._defer_pinned(
            n,
            fields,
            at,
            self._slot_types(rt, unwrap!(layout)),
            whole,
            runs,
            ask && !Speller::braces_call(layout),
        )
    }

    /// `fields` have a `[x; N]`, and every value of theirs could stand in a function
    /// of its own (_deferrable): Expressions::values_apart. `at` and `types` as in
    /// _defer_pinned.
    priv fn _apart(self,
                   fields:      FrozenList<InitField>,
                   const at:    [usize],
                   const types: [*Type?]) -> bool {
        var any = false
        for var i: usize = 0; i < fields.size(); ++i {
            any = any || ZstLowering::_repeats(fields.get(i)->value)
        }

        for var i: usize = 0; any && i < fields.size(); ++i {
            var *v? = fields.get(i)->value
            any = v != &null && self._deferrable(unwrap!(v), types[at[i]], true)
        }

        return any
    }

    /// `v` is an array literal `[x; N]` of more than one element, or has one.
    priv static fn _repeats(v: *Expr?) -> bool {
        var *il? = dyn_cast_if_present<InitListExpr>(v)
        if il == &null {
            return false
        }

        var any = il->repeat && il->repeat_n > 1
        for var i: usize = 0; !any && i < il->elements.size(); ++i {
            any = ZstLowering::_repeats(il->elements[i])
        }

        return any
    }

    /// The values of `fields` from the first that cannot be moved on,
    /// deferred, `at` each one's place among the fields its class stores and
    /// `types` those fields' types: they run after those before them, in the
    /// order the class stores their fields. One that means something else in
    /// a function of its own (_deferrable) would run ahead of the others where
    /// it is written: an error, or with `braces` left to the instances whose
    /// class is an aggregate (Expressions::in_braces), which build every field
    /// in place, in order. The use that makes any other instance is refused
    /// (ExtentInstanceCheck), but for one _serves_unset holds for.
    ///
    /// It starts sooner with `braces`, or when all of them can be deferred:
    /// with `runs`, a default left out has its turn ahead of one of them, at the
    /// first that has an order; with `whole`, a class that serves is an
    /// aggregate, at the first that makes a class object, moves or reads one, or
    /// has a type only the instance knows, which an aggregate's braces build in
    /// place.
    priv fn _defer_pinned(self,
                          n:           *Expr,
                          fields:      FrozenList<InitField>,
                          const at:    [usize],
                          const types: [*Type?],
                          whole:       bool,
                          runs:        bool,
                          braces:      bool) {
        // where the instance picks the class, storage ahead of the statement
        // holds such an object (SequenceLowering::writes_block)
        var open  = runs && !Speller::braces_ask(n->type_, self.sc->instances)
        var first = usize::MAX
        var pin   = usize::MAX
        for var i: usize = 0; i < fields.size(); ++i {
            var *v? = fields.get(i)->value
            if v == &null || at[i] >= first {
                continue
            }

            if self._pinned(v)
                || whole
                    && (self._builds_class(v) || self._moves(v) || self._open_value(v) || self._reads_class(v))
                || runs && !LowerSynth::orderless(unwrap!(v)) {
                first = at[i]
                pin   = i
            }
        }

        if pin == usize::MAX {
            return
        }

        for var i: usize = 0; i < fields.size(); ++i {
            var *v? = fields.get(i)->value
            if at[i] >= first
                && v != &null
                && !LowerSynth::orderless(unwrap!(v))
                && !self._deferrable(unwrap!(v), types[at[i]], open) {
                if braces {
                    set_in_braces(n, self._serves_unset(n, fields))
                } else if whole || runs {
                    self._defer_pinned(
                        n,
                        fields,
                        at,
                        types,
                        false,
                        false,
                        false,
                    )
                } else {
                    self._report_in_place(
                        n,
                        unwrap!(v),
                        unwrap!(fields.get(pin)->value),
                    )
                }

                return
            }
        }

        for var i: usize = 0; i < fields.size(); ++i {
            var *f = fields.get(i)
            if at[i] >= first && f->value != &null && !LowerSynth::orderless(unwrap!(f->value)) {
                f->value = self._defer(unwrap!(f->value), types[at[i]])
            }
        }
    }

    /// Braces `n` can assign `fields` to an object whose class keeps a field
    /// unset, where such a class serves an instance: no value leaves the closure
    /// that asks the class.
    priv fn _serves_unset(self, n: *Expr, fields: FrozenList<InitField>) -> bool {
        for var i: usize = 0; i < fields.size(); ++i {
            if leaves_or_suspends(self.sc, fields.get(i)->value) {
                return false
            }
        }

        return Speller::dependent_unset(n->type_, self.sc->instances)
    }

    /// Initializer `n` hands its values to a constructor, and `v` has to be
    /// evaluated inside it but cannot be (_deferrable). `pin`, `v` or a value
    /// before it, is the one no reference can hand over: it cannot be moved.
    priv fn _report_in_place(self, n: *Expr, v: *Expr, pin: *Expr) {
        if v->is_poisoned() || pin->is_poisoned() {
            return
        }

        var out = leaves_or_suspends(self.sc, v)
        var b = self.sc->diag->report(
            DiagID::SC116E,
            v->range.start,
            if (out) => ("a value that leaves the function or a loop, or waits, is not yet supported in braces that build a field in place inside a constructor")
            else => "a value that uses a temporary, or has a type only the instance knows, is not yet supported in braces that build a field in place inside a constructor",
        )

        b.first(v->range)
        b.note(
            DiagCode(DiagID::SC116N),
            pin->range.start,
            if (v == pin) => ("its type can be neither copied nor moved, so the constructor evaluates it where the field is; compute what it is built from in a local first")
            else => "this value's type can be neither copied nor moved, so the constructor evaluates it where the field is, and every value that runs after it too; compute the other value in a local first",
        )->child_first(pin->range)
        b.emit()
        n->poison()
    }

    /// `v`, or an element of an array literal `v`, makes an object that cannot
    /// be moved.
    priv fn _pinned(self, v: *Expr?) -> bool {
        var *il? = dyn_cast_if_present<InitListExpr>(v)
        if il != &null {
            for var i: usize = 0; i < il->elements.size(); ++i {
                if self._pinned(il->elements[i]) {
                    return true
                }
            }

            return false
        }

        return v != &null && !v->is_lvalue() && never_moves(self.sc, v->type_)
    }

    /// `v` makes an object of a type only the instance knows.
    priv fn _open_value(self, v: *Expr?) -> bool {
        return v != &null
            && !v->is_lvalue()
            && v->type_ != &null
            && unwrap!(v->type_)->is_dependent()
    }

    /// `v` is a place that holds a class object or a value of a type only the
    /// instance knows.
    priv fn _reads_class(self, v: *Expr?) -> bool {
        return v != &null
            && v->is_lvalue()
            && v->type_ != &null
            && (unwrap!(v->type_)->is_dependent() || self.synth.is_class_value(canon_unqual(v->type_)))
    }

    /// The canonical type of the object a field declared `t` is.
    priv fn _slot_type(self, t: *Type?) -> *Type? {
        if t == &null || t->canonical == &null {
            return canon_unqual(t)
        }

        return canon_unqual(t->canonical)
    }

    /// _slot_type, and of an array its elements'.
    priv fn _object_type(self, t: *Type?) -> *Type? {
        var c = self._slot_type(t)
        while isa_and_present<FixedArrayType>(c) {
            c = canon_unqual(cast<FixedArrayType>(unwrap!(c))->element)
        }

        return c
    }

    /// `v`, or an element of an array literal `v`, makes a class object.
    priv fn _builds_class(self, v: *Expr?) -> bool {
        var *il? = dyn_cast_if_present<InitListExpr>(v)
        if il != &null {
            for var i: usize = 0; i < il->elements.size(); ++i {
                if self._builds_class(il->elements[i]) {
                    return true
                }
            }

            return false
        }

        return v != &null && !v->is_lvalue() && self.synth.is_class_value(canon_unqual(v->type_))
    }

    /// `v`, or an element of an array literal `v`, is a move of a place.
    priv fn _moves(self, v: *Expr?) -> bool {
        var *il? = dyn_cast_if_present<InitListExpr>(v)
        if il == &null {
            var *x? = self.tu.strip_parens(v)
            return x != &null && moved_place(unwrap!(x)) != &null
        }

        for var i: usize = 0; i < il->elements.size(); ++i {
            if self._moves(il->elements[i]) {
                return true
            }
        }

        return false
    }

    /// `v`, the value of a field of type `t`, means the same evaluated in
    /// a function of its own that returns it: control does not leave it, and
    /// it makes no object the rest of the statement could see. An array is
    /// its elements, as no function returns one. A type only the instance
    /// knows is a class's or a parameter itself, and the value's own: what a
    /// conversion makes of it is not known here. With `generic`, an object only
    /// an instance makes counts too.
    priv fn _deferrable(self, v: *Expr, t: *Type?, generic: bool = false) -> bool {
        if t == &null || v->is_poisoned() || v->type_ == &null {
            return false
        }

        var open = unwrap!(v->type_)->is_dependent()
        if open != unwrap!(t)->is_dependent() {
            return false
        }

        var *c? = self._slot_type(t)
        var *a? = dyn_cast_if_present<FixedArrayType>(c)
        if a != &null {
            var *il? = dyn_cast<InitListExpr>(v)
            if il == &null {
                return false
            }

            for var i: usize = 0; i < il->elements.size(); ++i {
                if !self._deferrable(il->elements[i], a->element, generic) {
                    return false
                }
            }

            return true
        }

        if c == &null
            || open
                && (canon_unqual(peel_ref(canon_unqual(v->type_))) != c
                    || !isa<RecordType>(c) && !isa<GenericParamType>(c))
            || isa<CXXLValueRefType>(c)
            || isa<CXXRValueRefType>(c)
            || isa<FunctionPointerType>(c)
            || leaves_or_suspends(self.sc, v) {
            return false
        }

        var scan = TempScan(&self.synth, generic)
        return !scan.holds(v)
    }

    /// `v` deferred (_deferrable held): an array literal's every element,
    /// anything else as a whole, once. A number keeps its own type
    /// (Speller::number_slot).
    priv fn _defer(self, v: *Expr, t: *Type?) -> *Expr {
        if isa<UnaryOperatorExpr>(v) && cast<UnaryOperatorExpr>(v)->deferred {
            return v
        }

        var *c?  = self._slot_type(t)
        var *a?  = dyn_cast_if_present<FixedArrayType>(c)
        var *il? = dyn_cast<InitListExpr>(v)
        if a != &null && il != &null {
            for var i: usize = 0; i < il->elements.size(); ++i {
                var **slot = il->elements.get(i)
                *slot = self._defer(*slot, a->element)
            }

            return v
        }

        var *u = UnaryOperatorExpr::create(
            self.sc->ctx,
            v->range,
            v,
            self.synth.punct(v->range, TokenKind::OpPlus),
            UnaryOperatorExpr::Fix::Prefix,
        )

        u->deferred = true
        u->type_ = if (Speller::number_slot(v->type_, c)) => (v->type_) else => c
        u->value_category = Expr::ValueCategory::RValue
        return u
    }

    /// # pointer steps

    fn transform_binary_operator_expr(self, n: *BinaryOperatorExpr) -> *Expr {
        var *out = ASTWriter<ZstLowering>::transform_binary_operator_expr(
            self,
            n,
        )

        var k = n->op_token.kind
        if out != n
            || n->resolved_op != &null
            || (k != TokenKind::OpPlus && k != TokenKind::OpMinus) {
            return out
        }

        // a pointer and an integer, the integer the step (`p - q` is SC404E's)
        var lp = self._is_ptr(n->lhs->type_)
        var rp = self._is_ptr(n->rhs->type_)
        if lp == rp || (rp && k == TokenKind::OpMinus) {
            return n
        }

        var *p = if (lp) => (n->lhs) else => n->rhs
        var *i = if (lp) => (n->rhs) else => n->lhs
        var v  = zst_pointee_verdict(p->type_)
        if v == ZstVerdict::Yes {
            return self._keep(n, i, p, n->type_)
        }

        if v == ZstVerdict::PerInstance {
            if lp {
                n->rhs = self._step(i, p->type_)
            } else {
                n->lhs = self._step(i, p->type_)
            }
        }

        return n
    }

    fn transform_assign_operator_expr(self, n: *AssignOperatorExpr) -> *Expr {
        var *out = ASTWriter<ZstLowering>::transform_assign_operator_expr(
            self,
            n,
        )

        var k = n->op_token.kind
        if out != n
            || n->resolved_op != &null
            || (k != TokenKind::OpPlusEqual && k != TokenKind::OpMinusEqual)
            || !self._is_ptr(n->lhs->type_) {
            return out
        }

        var v = zst_pointee_verdict(n->lhs->type_)
        if v == ZstVerdict::Yes {
            return self._keep(n, n->rhs, n->lhs, n->type_)
        }

        if v == ZstVerdict::PerInstance {
            n->rhs = self._step(n->rhs, n->lhs->type_)
        }

        return n
    }

    fn transform_unary_operator_expr(self, n: *UnaryOperatorExpr) -> *Expr {
        var *out = ASTWriter<ZstLowering>::transform_unary_operator_expr(
            self,
            n,
        )

        var k = n->op_token.kind
        // `&x.m` where only the instance resolves `m` (a `: type` body):
        // the instance's `m` may be a wrapped field, whose value is not at
        // its wrapper's address, so the address is taken of what `mv` reads
        if out == n
            && k == TokenKind::OpAmp
            && n->is_prefix()
            && n->resolved_op == &null
            && self._instance_member(n->operand) {
            var *mv = self.synth.preamble_call(
                n->operand->range,
                PreambleHelper::MemberValue,
                [n->operand],
                &null,
                n->operand->type_,
                n->operand->value_category,
            )

            // still the instance's, as in _cut: a local initialised from
            // `&mv(x.m)` is `auto`, and a call through it the instance's
            mv->expr_flags = n->operand->expr_flags
            n->operand     = mv
            return n
        }

        if out != n
            || n->resolved_op != &null
            || (k != TokenKind::OpPlusPlus && k != TokenKind::OpMinusMinus)
            || !self._is_ptr(n->operand->type_) {
            return out
        }

        var *p = n->operand
        var v  = zst_pointee_verdict(p->type_)
        if v == ZstVerdict::Yes {
            return p
        }

        if v != ZstVerdict::PerInstance {
            return n
        }

        var up = k == TokenKind::OpPlusPlus
        var *a = AssignOperatorExpr::create(
            self.sc->ctx,
            n->range,
            p,
            self._step(self._one(n->range), p->type_),
            self.synth.punct(
                n->range,
                if (up) => (TokenKind::OpPlusEqual) else => TokenKind::OpMinusEqual,
            ),
        )

        a->type_          = p->type_
        a->value_category = Expr::ValueCategory::LValue
        if n->is_prefix() {
            return a
        }

        // the old value: one step back from the new one
        var *b = BinaryOperatorExpr::create(
            self.sc->ctx,
            n->range,
            a,
            self._step(self._one(n->range), p->type_),
            self.synth.punct(
                n->range,
                if (up) => (TokenKind::OpMinus) else => TokenKind::OpPlus,
            ),
        )

        b->type_          = n->type_
        b->value_category = Expr::ValueCategory::RValue
        return b
    }

    fn transform_subscript_expr(self, n: *SubscriptExpr) -> *Expr {
        var *out = ASTWriter<ZstLowering>::transform_subscript_expr(self, n)
        if out != n || n->resolved_op != &null || !self._is_ptr(n->base->type_) {
            return out
        }

        var v = zst_pointee_verdict(n->base->type_)
        if v == ZstVerdict::Yes {
            return self.synth.deref(
                n->range,
                self._keep(n, n->index, n->base, n->base->type_),
                n->type_,
            )
        }

        if v == ZstVerdict::PerInstance {
            n->index = self._step(n->index, n->base->type_)
        }

        return n
    }

    /// `e` is a chain whose last step is a data member no declaration binds:
    /// the instance resolves it (Codegen::Emit::Names, _dependent_step).
    priv fn _instance_member(self, e: *Expr) -> bool {
        var *ch? = dyn_cast<ChainExpr>(e)
        return ch != &null
            && ch->steps.size() > 0
            && self._instance_step(ch->steps.get(ch->steps.size() - 1))
    }

    /// `st` is a `.` or `->` member step no declaration binds.
    priv fn _instance_step(self, st: *ChainExpr::Step) -> bool {
        var k = st->access_kind
        return st->resolved_decl == &null
            && st->name != &null
            && st->candidate_cell == &null
            && (k == ChainExpr::AccessKind::Dot || k == ChainExpr::AccessKind::Arrow)
    }

    /// `t` is a pointer, through a reference.
    priv fn _is_ptr(self, t: *Type?) -> bool {
        if t == &null || unwrap!(t)->canonical == &null {
            return false
        }

        var *r? = peel_ref(unwrap!(t)->canonical)
        return isa_and_present<PointerType>(canon_unqual(r))
    }

    /// `value`, `effect` evaluated first: `({ effect; value })`, or `value`
    /// alone when `effect` has none. `value` has no effect when `effect`
    /// does (SequenceLowering), so the order written is kept.
    priv fn _keep(self, orig: *Expr, effect: *Expr, value: *Expr, ty: *Type?) -> *Expr {
        if LowerSynth::pure(effect) {
            return value
        }

        var stmts = ListBuilder<*Stmt>(self.sc->ctx)
        stmts.push(ExpressionStmt::create(self.sc->ctx, effect->range, effect))
        stmts.push(ExpressionStmt::create(self.sc->ctx, value->range, value))
        return self.synth.stmt_expr(orig, &stmts, ty)
    }

    /// `step<T>(i)`, T the pointee of the pointer type `pt`.
    priv fn _step(self, i: *Expr, pt: *Type?) -> *Expr {
        var *p = cast<PointerType>(
            unwrap!(canon_unqual(peel_ref(unwrap!(pt)->canonical))),
        )

        return self.synth.preamble_call(
            i->range,
            PreambleHelper::Step,
            [i],
            p->pointee,
            i->type_,
            Expr::ValueCategory::RValue,
        )
    }

    priv fn _one(self, at: SourceRange) -> *Expr {
        return self.synth.int_literal(at, 1, BuiltinKind::USize)
    }

    /// # type queries

    fn transform_size_of_expr(self, n: *SizeOfExpr) -> *Expr {
        var *out = ASTWriter<ZstLowering>::transform_size_of_expr(self, n)
        if out != n || is_null_addr(n->type_arg) {
            return out
        }

        return self.synth.zst_sized(n)
    }

    fn transform_align_of_expr(self, n: *AlignOfExpr) -> *Expr {
        var *out = ASTWriter<ZstLowering>::transform_align_of_expr(self, n)
        if out != n || is_null_addr(n->type_arg) {
            return out
        }

        n->instance_sized = zst_align_queried(n->type_arg)
        return n
    }

    /// # field offsets

    /// A field the layout overlaps (zst_field_form not Plain) gets
    /// `@overlap`, the one fact the record printer reads; in a generic
    /// pattern a field decided per instance too, overlapping in the
    /// instances where it is zero-sized. What puts a record's fields at
    /// their offsets past zero-sized ones is stamped for the whole record at
    /// the first of them (EnumLayoutQuery::stamp_zst_fields). A generic
    /// record's offsets are its instance's.
    fn transform_field_decl(self, n: *FieldDecl) -> [*Decl] {
        var out = ASTWriter<ZstLowering>::transform_field_decl(self, n)
        if n->semantic_dc == &null || n->is_static() {
            return out
        }

        self.synth.overlap_stamp(n)

        var *owner? = unwrap!(n->semantic_dc)->owner_decl()
        if owner == &null || decl_is_instance(owner) {
            return out
        }

        // a layout reads declarations and types, which this pass leaves
        // as they are: one stamp answers for every field of the record
        if self._laid.try_emplace(unwrap!(owner), true).second {
            var q = EnumLayoutQuery(self.sc)
            q.instances = true
            q.stamp_zst_fields(unwrap!(owner))
        }

        return out
    }
}
