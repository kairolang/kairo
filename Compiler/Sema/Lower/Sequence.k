/// --- The Kairo Project ------------------------ Sema/Lower/Sequence.k --- ///
///
/// Make evaluation order explicit.
///
///   \detail
///     Kairo evaluates left to right: a call's receiver, then its arguments
///     as written; a binary operator's left operand, then its right; a
///     subscript's base, then its index; an assignment's place, then its
///     value, then the store; an initializer's fields as written. C++ does
///     not promise any of that (`=` even runs its right side first), and
///     clang and gcc disagree in practice (`f(g(), g())` is 1020 on one and
///     2010 on the other). Nothing is asked of clang: the order is written
///     into the tree.
///
///       f(g(), x, h())
///     ->
///       ({ T0 __kairo_ord0 = g(); f(__kairo_ord0, x, h()); })
///
///     Every operand before the last one with an effect that has an effect,
///     or reads state the effect could change, is bound in order (_plan);
///     the last effectful operand and the rest stay in place.
///
///     A statement expression, not hoisted statements: it sits where the call
///     sat, so `c && f(g(), h())` still short-circuits and a call in a loop
///     header still runs per iteration. A temporary whose end can be seen
///     does not end with that block: it lives to the end of the statement
///     (_keep_temps), one made in a hole of an f-string as any other. The
///     rest are the block's, which is what lets a slice literal be hoisted
///     at all (see LowerSynth::mark_extended).
///
///     A literal, an eval constant, an eval call on constants (it runs at
///     compile time), a local nothing else can reach and `&x` never need
///     binding, so almost every node is untouched. "Nothing
///     else" includes the node's other operands: a local one of them
///     assigns, increments, moves or calls a changing method on is state
///     for the rest (SeqPlan::beside). The receiver of `x.m(...)` is
///     operand zero for a member call, and argument zero for an extension
///     call after ExtensionLowering. A place is bound as
///     `auto&&` (VariableDecl::place_ref), a value by value; a value of a
///     type that cannot be copied is borrowed instead, and one of a generic
///     parameter's type is a copy or a borrow per instance
///     (VariableDecl::snap_inst).
///
///   \par Places in storage that moves
///     An element of a library vector or map lies in storage the container
///     moves when it grows, so its address is no part of the place that an
///     operand after it may leave behind. Where such an operand runs code,
///     the parts of the place run at its turn, once and in order: the
///     container is bound, each index is bound and checked. The address is
///     formed from them where the place is used, after the last operand that
///     runs code. One function binds every position (SeqPlan::late):
///
///       xs[i()].n = f()
///     ->
///       ({ usize i = i(); auto&& c = xs[i]; xs[i].n = f(); })
///
///     It covers an assignment's target, a compound one (its old value is
///     read before the value runs), a receiver, an `inout` argument, and a
///     `const` argument or operand that is read in place. A callee that grows
///     the container while it holds the reference is not covered, nor is a
///     view of the elements, nor a type whose `op []` the program wrote.
///
///   \par The old value of a compound assignment
///     `x op= y` is `x = x op y` with `x` evaluated once. An operator C++
///     writes itself (`&= |= ^=`, and every one on a float, a lane vector or
///     a pointer) reads the place after its value has run, so where the value
///     can write the place, the old value is read into a local first.
///
///   \par Results
///     A record prvalue leaves the block by C++17's guaranteed elision (no
///     copy or move is asked of the type); an lvalue result (an imported
///     `T&` return) leaves it as its address, dereferenced, so the node is
///     still the place. Only an xvalue result keeps C++'s order. A record
///     assignment that is a whole statement ends the block inside a block
///     of its own, so the statement expression is void: C++ would
///     otherwise copy the store's result out, which a move-only record
///     cannot.
///
///   \par Not rewritten
///     An integer `+= -= *= /= %= <<= >>=` is EmitIR's: its wrap form binds
///     the place before it reads the value (wrap_ordered). A pure accessor
///     call (LowerSynth::pure_read) is no effect, but reads state.
///
///   \par Checked
///     SequenceCheck, at the end of this file, runs right after this pass
///     and ICEs on any node it left with two effectful operands in an order
///     C++ does not fix; after it, LowerSynth's call minters ICE on minting
///     one (SemaContext::sequenced).
///
///   \par Variant payloads
///     An enum variant's payload is built from a braced list, which C++
///     evaluates in declaration order; Kairo runs the fields in the order they
///     were written. When the two differ and a field has side effects, every
///     field is bound first, in written order, and the payload reads the
///     locals. The construction is a prvalue of the enum that clang builds in
///     place, so unlike a call's record result it may end the statement
///     expression: nothing is copied or moved out of the block.
///
///   Phase: LOWER, after OperatorLowering (user operators are calls by then)
///   and before ListLiteralLowering (a hoisted slice literal is marked
///   Extended here and given its backing there).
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
ffi "c++" import "llvm/ADT/SmallVector.h"

import AST::ASTSupport::FrozenList
import AST::Context::DeclContext::{
    DeclContext,
    DeclContextKind,
}
import AST::Context::SymbolTable::DeclName
import AST::DeclFacts::{
    dc_of,
    decl_bases,
    decl_fields,
    decl_generic_params,
    decl_has_partials,
    decl_is_ctor,
    decl_is_imported,
    decl_is_local,
    decl_name,
    decl_name_tok,
    decl_pattern,
    decl_spec_args,
    decl_stored_fields,
    decl_type_owner,
    decl_written_type,
    extents_decl,
    fn_body_is_template,
    peel_ref,
}
import AST::ExprFacts::{
    CalleeOpt,
    callee_decl,
    ffi_runtime_array,
    is_temporary,
    params_of_args,
    runtime_array_of,
    runtime_param_extent,
    strip_unsafe,
    subscript_of,
    value_arms_of,
    write_target,
    written_root,
}
import AST::Kind::ExprKind::ExprKind
import AST::Kind::StmtKind::StmtKind
import AST::Kind::TypeKind::TypeKind
import AST::LangItems::{
    LowerTargets,
    WellKnownType,
}
import AST::Node::Base::{
    Decl,
    Expr,
    Stmt,
    Type,
}
import AST::Node::CanonicalNodes::{
    BuiltinKind,
    BuiltinType,
    LaneVectorType,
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
    AdtRole,
    ClassDecl,
    EnumDecl,
    EnumVariantDecl,
    FieldDecl,
    FnModifier,
    FunctionDecl,
    LocalDtor,
    ParamDecl,
    SlotType,
    StorageClass,
    StructDecl,
    VariableDecl,
}
import AST::Node::Expressions
import AST::Node::PrimaryExpressions::{
    ChainExpr,
    NamedIdentExpr,
    NullLiteralExpr,
    StringLiteralExpr,
}
import AST::Node::Statements::{
    CompoundStmt,
    ConditionalStmt,
    DeclStmt,
    ExpressionStmt,
    IndexedForStmt,
    IterKind,
    LabelIntrinsicStmt,
    RangedForStmt,
    ReturnStmt,
    SwitchDispatchStmt,
    WhileLoopStmt,
    YieldStmt,
}
import AST::Node::Types::{
    CXXLValueRefType,
    CXXRValueRefType,
    FixedArrayType,
    FunctionPointerType,
    GenericParamType,
    PointerType,
}
import AST::OperatorFacts::OperatorFacts
import AST::ParamMode::ParamMode
import AST::RuntimeShape::ExtentRefs
import AST::Visitor::ASTWriter::{
    ASTWriter,
    ListBuilder,
}
import AST::Visitor::RecursiveASTVisitor::RecursiveASTVisitor
import Codegen::CodegenICE::codegen_ice
import Codegen::Spell::Spell::Speller
import Codegen::Spell::Types::ParamPass
import Diagnostic::Code::DiagCode
import Diagnostic::Registry::DiagID
import Location::SourceRange::SourceRange
import Optimize::LocalDisposition::{
    disarm_storage_refusal,
    names_cxx_member_type,
}
import Sema::Check::BaseInit::{
    base_init_ctor_of,
    base_init_stmt,
}
import Sema::Check::ClassLifecycle::{
    LifecycleTri,
    cannot_copy,
    cannot_move,
    lifecycle_of,
    moves_on_pass,
}
import Sema::Check::ControlFlowAnalysis::leaves_or_suspends
import Sema::Check::EffectPropagation::{
    panic_call_receiver,
    panic_call_type,
}
import Sema::Lower::LowerStep::LowerStep
import Sema::Lower::LowerSynth::LowerSynth
import Sema::Resolve::MemberLookup::MemberLookup
import Sema::Resolve::NameLookup::NameLookup
import Sema::SemaContext::{
    SemaContext,
    SemaPhase,
}
import Sema::Type::Substitution::Substitution
import Sema::Type::TypeUtil::TypeUtil
import Support::FlagSet::FlagSet
import Support::NullAddr::is_null_addr
import Token::TokenKind::TokenKind

/// The name a place is rooted at: `x` of `x`, `x.f`, `x[i]`, parens aside.
/// Null when it is rooted at no name. `via_calls` also walks a call to its
/// receiver (`x` of `x.at(i)`, of `x.get().f`): a write through what a
/// method hands back can land in its receiver.
priv fn _place_root(e: *Expr?, via_calls: bool = false) -> *NamedIdentExpr? {
    var *x? = e
    while x != &null {
        if isa<Expressions::ParenExpr>(x) {
            x = cast<Expressions::ParenExpr>(x)->inner
            continue
        }

        if via_calls && isa<Expressions::CallExpr>(x) {
            var *ch? = dyn_cast_if_present<ChainExpr>(
                cast<Expressions::CallExpr>(x)->callee,
            )

            if ch == &null {
                break
            }

            x = ch
            continue
        }

        if isa<ChainExpr>(x) {
            x = cast<ChainExpr>(x)->base
            continue
        }

        if isa<Expressions::SubscriptExpr>(x) {
            x = cast<Expressions::SubscriptExpr>(x)->base
            continue
        }

        break
    }

    return dyn_cast_if_present<NamedIdentExpr>(x)
}

/// The place `e` moves out of when `e` is a move, `x as T&&`: the cast
/// CopyMoveLowering makes at a move site, or a lowering's own of a local
/// it minted. Null for anything else.
pub fn moved_place(e: *Expr) -> *Expr? {
    var *c? = dyn_cast<Expressions::TypeCastExpr>(e)
    if c == &null || c->resolved_op != &null || c->resolved_ctor != &null {
        return &null
    }

    if c->instance_move {
        return c->operand
    }

    if c->type_ == &null || !isa_and_present<CXXRValueRefType>(canon_unqual(c->type_)) {
        return &null
    }

    return c->operand
}

/// The locals a function's body can change other than by assigning them by
/// name: their address is taken (`&x`, `&x.f`, `&x[i]`, an `inout` marker)
/// or a closure names them. Conservative: one such use anywhere counts for
/// the whole function.
pub class SeqAddrScan derives RecursiveASTVisitor<SeqAddrScan> {
    pub var  out:       [*Decl]
    priv var _closures: u32     = 0

    fn SeqAddrScan(self) { }

    priv fn _add(self, d: *Decl?) {
        if d == &null {
            return
        }

        for var i: usize = 0; i < self.out.size(); ++i {
            if self.out[i] == d {
                return
            }
        }

        self.out.push(d)
    }

    /// The local an address-of reaches: `x`, `x.f`, `x[i]`, parens aside.
    priv fn _root(self, e: *Expr) {
        var *r? = _place_root(e)
        if r != &null {
            self._add(r->resolved_decl)
        }
    }

    fn visit_unary_operator_expr(self, n: *Expressions::UnaryOperatorExpr) -> bool {
        if n->op_token.kind == TokenKind::OpAmp {
            self._root(n->operand)
        }

        return true
    }

    fn visit_named_ident_expr(self, n: *NamedIdentExpr) -> bool {
        if self._closures > 0 {
            self._add(n->resolved_decl)
        }

        return true
    }

    fn traverse_closure_expr(self, n: *Expressions::ClosureExpr) -> *Expressions::ClosureExpr {
        self._closures += 1
        var *r = RecursiveASTVisitor<SeqAddrScan>::traverse_closure_expr(
            self,
            n,
        )

        self._closures -= 1
        return r
    }
}

/// What the moves inside an expression empty, and what it reads besides:
/// `moved` gets the binding each move is rooted at (`x` of `x as T&&`, of
/// `x.f as T&&`), `read` every other name the expression uses. `written`
/// gets the binding each write by name is rooted at: an assignment's
/// target, a builtin `++` / `--`, and the receiver of a call whose method
/// may change it (one not known to be `const`). A write through a pointer
/// or an `inout` argument is not here: SeqAddrScan counts those locals as
/// state for the whole function.
pub class SeqMoveScan derives RecursiveASTVisitor<SeqMoveScan> {
    pub var moved:   [*Decl]
    pub var read:    [*Decl]
    pub var written: [*Decl]
    /// The name the move being walked is rooted at: the move, not a read.
    priv var _at: *NamedIdentExpr? = null

    fn SeqMoveScan(self) { }

    priv fn _write(self, e: *Expr?) {
        var *r? = _place_root(e, true)
        if r != &null && r->resolved_decl != &null {
            self.written.push(unwrap!(r->resolved_decl))
        }
    }

    fn visit_assign_operator_expr(self, n: *Expressions::AssignOperatorExpr) -> bool {
        self._write(n->lhs)
        return true
    }

    fn visit_unary_operator_expr(self, n: *Expressions::UnaryOperatorExpr) -> bool {
        var k = n->op_token.kind
        if n->resolved_op == &null && (k == TokenKind::OpPlusPlus || k == TokenKind::OpMinusMinus) {
            self._write(n->operand)
        }

        return true
    }

    fn visit_call_expr(self, n: *Expressions::CallExpr) -> bool {
        var *ch? = dyn_cast_if_present<ChainExpr>(n->callee)
        if ch == &null || ch->base == &null || ch->steps.size() == 0 {
            return true
        }

        var *f? = dyn_cast_if_present<FunctionDecl>(
            ch->steps.get(ch->steps.size() - 1)->resolved_decl,
        )

        if f == &null || f->mutates_receiver() {
            self._write(ch->base)
        }

        return true
    }

    fn traverse_type_cast_expr(self, n: *Expressions::TypeCastExpr) -> *Expressions::TypeCastExpr {
        var *p? = moved_place(n)
        var *r? = if (p != &null) => (_place_root(p)) else => &null
        if r != &null {
            var *d? = r->resolved_decl
            if d != &null {
                self.moved.push(d)
                self._at = r
            }
        }

        return RecursiveASTVisitor<SeqMoveScan>::traverse_type_cast_expr(
            self,
            n,
        )
    }

    fn visit_named_ident_expr(self, n: *NamedIdentExpr) -> bool {
        if n == self._at {
            self._at = &null
            return true
        }

        var *d? = n->resolved_decl
        if d != &null {
            self.read.push(d)
        }

        return true
    }
}

/// The operands of one node whose order C++ does not take from the source
/// (an initializer's fields, which run in declaration order), each scanned
/// by SeqMoveScan under the position it is written at. A move has no
/// other effect, so an operand that only moves stays where it is unless
/// another operand names the binding it empties:
///
///   - an operand that reads the binding (`reader`) is bound ahead of the
///     node, so it reads the value and not what the move left. MoveCheck
///     refuses a read of what was moved written after the move: it is
///     written before it, or reads another part.
///   - an operand written after the move that names the binding
///     (`named_later`) may assign it again, which MoveCheck accepts. The
///     move is then bound too, by value, at the position it is written,
///     so the assignment meets the binding moved-from.
///   - an operand written after the move that only reads state
///     (`state_read`) may read what the move's constructor wrote there.
///     The move is bound the same way (`read_later`), so it has run by
///     then. An operand with an effect does not count: it is bound
///     ahead of a move written before it, which stays where it is.
pub class SeqMoves {
    priv var _moved: [*Decl]
    priv var _m_at:  [usize]
    priv var _read:  [*Decl]
    priv var _r_at:  [usize]
    /// The last position state_read() was told of; usize::MAX for none.
    priv var _sr: usize = usize::MAX

    fn SeqMoves(self) { }

    /// The operand written at position `i` is `e`.
    pub fn add(self, i: usize, e: *Expr) {
        var scan = SeqMoveScan()
        scan.dyn()->dispatch_expr(e)
        for var k: usize = 0; k < scan.moved.size(); ++k {
            self._moved.push(scan.moved[k])
            self._m_at.push(i)
        }

        for var k: usize = 0; k < scan.read.size(); ++k {
            self._read.push(scan.read[k])
            self._r_at.push(i)
        }
    }

    /// The operand written at position `i` reads state and has no effect.
    /// Positions are given in rising order.
    pub fn state_read(self, i: usize) {
        self._sr = i
    }

    /// Some operand moves a binding.
    pub fn any(self) -> bool {
        return self._moved.size() != 0
    }

    /// Operand `i` reads a binding another operand moves.
    pub fn reader(self, i: usize) -> bool {
        for var r: usize = 0; r < self._read.size(); ++r {
            if self._r_at[r] != i {
                continue
            }

            for var m: usize = 0; m < self._moved.size(); ++m {
                if self._moved[m] == self._read[r] && self._m_at[m] != i {
                    return true
                }
            }
        }

        return false
    }

    /// Operand `i` moves a binding an operand written after it names.
    pub fn named_later(self, i: usize) -> bool {
        for var m: usize = 0; m < self._moved.size(); ++m {
            if self._m_at[m] != i {
                continue
            }

            for var r: usize = 0; r < self._read.size(); ++r {
                if self._read[r] == self._moved[m] && self._r_at[r] > i {
                    return true
                }
            }
        }

        return false
    }

    /// Operand `i` moves a binding and an operand written after it reads
    /// state (state_read).
    pub fn read_later(self, i: usize) -> bool {
        if self._sr == usize::MAX || self._sr <= i {
            return false
        }

        for var m: usize = 0; m < self._moved.size(); ++m {
            if self._m_at[m] == i {
                return true
            }
        }

        return false
    }
}

/// Whether an instance may give an expression a type other than the one its
/// generic body was checked with: `found` at a member that a specialization
/// declares with a type of its own, at a call whose overload each instance
/// picks, and at a lowering's local that holds such a value
class SeqTypeScan derives RecursiveASTVisitor<SeqTypeScan> {
    pub var  found: bool         = false
    priv var _sc:   *SemaContext
    /// The locals whose initializer a use has been followed to
    priv var _met: [*VariableDecl]

    fn SeqTypeScan(self, sc: *SemaContext) {
        self._sc = sc
    }

    fn visit_chain_expr(self, n: *ChainExpr) -> bool {
        var *b?          = n->base
        var from: *Type? = &null
        if b != &null {
            from = b->type_
        }

        for var i: usize = 0; i < n->steps.size(); ++i {
            var *step = n->steps.get(i)
            if step->access_kind == ChainExpr::AccessKind::Arrow {
                from = TypeUtil(self._sc).pointee(from)
            }

            self._ask(step->resolved_decl, from)
            from = step->resolved_type
        }

        return true
    }

    fn visit_call_expr(self, n: *Expressions::CallExpr) -> bool {
        // `b(x)` names its `op ()` in no step
        self._ask(n->functor_op, n->callee->type_)
        var *f? = dyn_cast_if_present<FunctionDecl>(
            callee_decl(n, FlagSet<CalleeOpt, u8>(CalleeOpt::FunctorOp)),
        )

        if f != &null
            && n->instance == &null
            && SeqTypeScan::_asks_instance(n)
            && (decl_is_imported(f)
                || self._has_rival(unwrap!(f), f->semantic_dc)
                || self._has_rival(unwrap!(f), self._home_of(n->callee))) {
            self.found = true
        }

        return true
    }

    fn visit_named_ident_expr(self, n: *NamedIdentExpr) -> bool {
        var *v? = dyn_cast_if_present<VariableDecl>(n->resolved_decl)
        if v == &null
            || v->init == &null
            || unwrap!(v) in self._met
            || !decl_name(v, self._sc->ctx).starts_with(LowerTargets::reserved_prefix()) {
            return true
        }

        self._met.push(unwrap!(v))
        self.dyn()->dispatch_expr(unwrap!(v->init))
        return true
    }

    fn traverse_closure_expr(self, n: *Expressions::ClosureExpr) -> *Expressions::ClosureExpr {
        return n
    }

    /// `e` calls a requirement that returns `Self`, as every one of its name in
    /// the witness does. The result is the first argument that the witness is
    /// named with (`Fancy_witness<C, i32>::me` gives a `C`), in the primary
    /// template and for each conformer, and the body holds that same type. Any
    /// other result is a type of its own, which an instance may work out
    /// differently: through `Low<Box<U>>` the body reads a `-> T::Item` off
    /// `Box<T>`, and the instance off a specialization
    fn gives_self(self, e: *Expr?) -> bool {
        var *n? = dyn_cast_if_present<Expressions::CallExpr>(strip_unsafe(e))
        if n == &null || canon_unqual(n->type_) != canon_unqual(n->witness_self) {
            return false
        }

        var *r? = dyn_cast_if_present<RecordType>(
            canon_unqual(n->witness_iface),
        )

        var *f? = dyn_cast_if_present<FunctionDecl>(callee_decl(n))
        if r == &null || f == &null {
            return false
        }

        var *home? = NameLookup::representative(decl_pattern(r->decl))
        return SeqTypeScan::_value_of(unwrap!(f)) == TypeUtil(self._sc).self_record(home)
            && !self._has_rival(unwrap!(f), dc_of(home))
    }

    /// `found` where a specialization respells the member `m`, read off a
    /// value of type `from`: one of the type that declares `m`, or of a type
    /// between the two, which can declare its own. A type that depends on no
    /// parameter has its own member already
    priv fn _ask(self, m: *Decl?, from: *Type?) {
        var *owner? = decl_type_owner(m)
        if self.found
            || m == &null
            || owner == &null
            || from != &null && !SeqTypeScan::_depends(from) {
            return
        }

        var *r? = dyn_cast_if_present<RecordType>(
            canon_unqual(TypeUtil(self._sc).object_of(from)),
        )

        if self._respelled(unwrap!(m), unwrap!(owner))
            || r != &null && self._respelled_above(unwrap!(m), decl_pattern(r->decl), unwrap!(owner)) {
            self.found = true
        }
    }

    /// _respelled for `d`, or for a type it derives from, ahead of `owner`
    priv fn _respelled_above(self, m: *Decl, d: *Decl?, owner: *Decl) -> bool {
        if d == &null || d == owner {
            return false
        }

        if self._respelled(m, unwrap!(d)) {
            return true
        }

        for b in SeqTypeScan::_above(d) {
            if self._respelled_above(m, b, owner) {
                return true
            }
        }

        return false
    }

    /// The records that `d` derives from, a generic one as its first declaration
    priv static fn _above(d: *Decl?) -> [*Decl] {
        var out:  [*Decl]
        var bases         = decl_bases(d)
        for var i: usize = 0; i < bases.size(); ++i {
            var *base = bases.get(i)->base
            if is_null_addr(base) {
                continue
            }

            var *b? = dyn_cast_if_present<RecordType>(
                canon_unqual(base->canonical),
            )

            var *p? = if (b != &null) => (decl_pattern(b->decl)) else => &null
            if p != &null {
                out.push(unwrap!(p))
            }
        }

        return out
    }

    /// The scope of the record that `x.m` / `p->m` calls a method on
    priv fn _home_of(self, callee: *Expr) -> *DeclContext? {
        var tu = TypeUtil(self._sc)
        var *r? = dyn_cast_if_present<RecordType>(
            canon_unqual(tu.object_of(tu.receiver_type(callee))),
        )

        return if (r != &null) => (dc_of(decl_pattern(r->decl))) else => &null
    }

    /// The type of an argument of `n` is the instance's, so the overload can be
    priv static fn _asks_instance(n: *Expressions::CallExpr) -> bool {
        for var i: usize = 0; i < n->args.size(); ++i {
            var *t? = n->args[i]->type_
            if t == &null || SeqTypeScan::_depends(t) {
                return true
            }
        }

        return false
    }

    priv static fn _depends(t: *Type?) -> bool {
        return t != &null && (t->is_dependent() || t->is_instantiation_dependent())
    }

    /// A specialization that may serve an instance of `owner` declares its
    /// member `m` with another type than `owner` gives it there
    priv fn _respelled(self, m: *Decl, owner: *Decl) -> bool {
        var ds = Speller::declarations(owner, self._sc->instances)
        for var i: usize = 1; i < ds.size(); ++i {
            var sargs         = decl_spec_args(ds[i])
            var args: [*Type]
            for var k: usize = 0; k < sargs.size(); ++k {
                if !is_null_addr(sargs[k]) && sargs[k]->canonical != &null {
                    args.push(unwrap!(sargs[k]->canonical))
                }
            }

            var at = Substitution(self._sc)
            at.keep_unbound = true
            at.bind_params(ds[0], decl_generic_params(ds[0]), args)
            var like: [*Type?] = [SeqTypeScan::_value_at(m, &at)]
            for o in self._named(m, dc_of(ds[0])) {
                like.push(SeqTypeScan::_value_at(o, &at))
            }

            if !self._declares(ds[i], m, like) {
                return true
            }
        }

        return false
    }

    /// Each member of `d` with the name and the kind of `m` gives a value of one
    /// of the canonical types `like`, or `d` has none of that name to call
    priv fn _declares(self, d: *Decl, m: *Decl, const like: [*Type?]) -> bool {
        var ms = self._named(m, dc_of(d))
        if ms.is_empty() {
            return decl_bases(d).size() == 0
        }

        var any = false
        for o in ms {
            if o->kind != m->kind {
                continue
            }

            any = false
            for var i: usize = 0; i < like.size() && !any; ++i {
                any = SeqTypeScan::_value_of(o) == like[i]
            }

            if !any {
                return false
            }
        }

        return any
    }

    /// _value_of `m` where `at` replaces the parameters of its record
    priv static fn _value_at(m: *Decl, at: *Substitution) -> *Type? {
        var *t? = SeqTypeScan::_value_of(m)
        return if (t != &null) => (canon_unqual(at->substitute(t))) else => &null
    }

    /// The scope `home`, or that of a record it derives from, has another
    /// function of `f`'s name, with another result type. The two of a `const`
    /// and a plain method are one
    priv fn _has_rival(self, f: *FunctionDecl, home: *DeclContext?) -> bool {
        for o in self._named(f, home) {
            if isa<FunctionDecl>(o) && SeqTypeScan::_value_of(o) != SeqTypeScan::_value_of(f) {
                return true
            }
        }

        var *d? = if (home != &null) => (home->owner_decl()) else => &null
        for b in SeqTypeScan::_above(d) {
            if self._has_rival(f, dc_of(b)) {
                return true
            }
        }

        return false
    }

    /// The declarations of `m`'s name in the scope `home`
    priv fn _named(self, m: *Decl, home: *DeclContext?) -> [*Decl] {
        var out: [*Decl]
        if home == &null {
            return out
        }

        var nm  = decl_name(m, self._sc->ctx)
        var *f? = dyn_cast<FunctionDecl>(m)
        var key = if (f != &null) => (NameLookup::member_key(self._sc->ctx, unwrap!(f), unwrap!(home)))
                  else => DeclName::ident(self._sc->ctx->get_ident_imm(decl_name_tok(m)))
        var *cell? = MemberLookup(self._sc).in_scope(home, key, nm)
        for var i: usize = 0; cell != &null && i < cell->size(); ++i {
            var *o? = cell->get(i)
            if o != &null {
                out.push(unwrap!(o))
            }
        }

        return out
    }

    /// The canonical type of the value `m` gives, with no reference and no
    /// `const` on it: a function's result, a field's or a variable's type.
    /// Null for none
    priv static fn _value_of(m: *Decl) -> *Type? {
        var *f? = dyn_cast<FunctionDecl>(m)
        var *t? = if (f != &null) => (unwrap!(f)->return_type) else => decl_written_type(m)
        return if (t == &null) => (&null) else => canon_unqual(peel_ref(t->canonical))
    }
}

/// Whether an expression can run code that grows or moves a library container
/// something else in its statement points into: `found` at a call that is no
/// element read, no pure accessor and no vector method that keeps its storage
/// (keeps_storage), at a store of a class value, and where the function can be
/// suspended. Short of that, whether it can change a value a place holds:
/// `wrote` at an assignment, a builtin `++` / `--`, and a vector method that
/// takes an element out. A closure's body runs at its call.
class SeqGrowScan derives RecursiveASTVisitor<SeqGrowScan> {
    pub var  found: bool        = false
    pub var  wrote: bool        = false
    priv var synth: *LowerSynth

    fn SeqGrowScan(self, synth: *LowerSynth) {
        self.synth = synth
    }

    fn visit_call_expr(self, n: *Expressions::CallExpr) -> bool {
        if self.synth->element_call(n) == &null
            && self.synth->accessor_receiver(n) == &null
            && !self.synth->keeps_storage(n)
            && !LowerSynth::eval_call_on_constants(n) {
            self._seen()
        }

        self.wrote = self.wrote || self.synth->takes_element(n)
        return true
    }

    priv fn _seen(self) {
        self.found = true
        self.stop  = true
    }

    fn visit_assign_operator_expr(self, n: *Expressions::AssignOperatorExpr) -> bool {
        self.wrote = true
        var *t? = canon_unqual(n->lhs->type_)
        if t == &null || self.synth->is_class_value(t) {
            self._seen()
        }

        return true
    }

    fn visit_unary_operator_expr(self, n: *Expressions::UnaryOperatorExpr) -> bool {
        var k = n->op_token.kind
        self.wrote = self.wrote || k == TokenKind::OpPlusPlus || k == TokenKind::OpMinusMinus
        return true
    }

    fn visit_await_expr(self, n: *Expressions::AwaitExpr) -> bool {
        self._seen()
        return true
    }

    fn visit_spawn_expr(self, n: *Expressions::SpawnExpr) -> bool {
        self._seen()
        return true
    }

    fn traverse_closure_expr(self, n: *Expressions::ClosureExpr) -> *Expressions::ClosureExpr {
        return n
    }
}

/// The hoisting rule, one copy for every lowering that writes Kairo's
/// left-to-right order into the tree (SequenceLowering, and FStringLowering
/// for the holes of an f-string), and the facts about state it reads.
/// enter_fn / leave_fn bracket each function: whether a local is state
/// free depends on the function's own address-of and closure uses.
pub class SeqPlan {
    pub var tu:    TypeUtil
    pub var synth: LowerSynth
    /// The locals of the function being lowered whose value something
    /// other than a plain write can change (SeqAddrScan): a read of one is a
    /// state read.
    priv var _escaped: [*Decl]
    /// The locals an operand of the node being ordered writes by name
    /// (beside): a read of one in another operand is a state read too, as
    /// the write lands at its own operand's turn.
    priv var _beside: [*Decl]
    /// The blocks that yield the address of a late place whose own index
    /// runs code (`nested[0][g()]`): what binds the place opens the block.
    pub var late_blocks: [*Expressions::StmtExpr]

    fn SeqPlan(self, sc: *SemaContext) {
        self.tu    = TypeUtil(sc)
        self.synth = LowerSynth(sc)
    }

    /// The escaped locals of `n` in force; returns the ones it replaces,
    /// for leave_fn.
    pub fn enter_fn(self, n: *FunctionDecl) -> [*Decl] {
        var saved = self._escaped.copy()
        var scan  = SeqAddrScan()
        scan.dyn()->dispatch_decl(n)
        self._escaped = move(scan.out)
        return saved
    }

    pub fn leave_fn(self, saved: [*Decl]) {
        self._escaped = saved
    }

    /// The locals the operands `ops` of one node write by name (SeqMoveScan:
    /// moves, assignments, `++` / `--`, receiver-changing calls) in force
    /// for reads_state until end_beside; returns the set it replaces. Only
    /// an operand with an effect can write, so only those are scanned. A
    /// node nested in an operand is ordered on its own, before or after,
    /// so the set is the node's own, never merged with an outer one.
    pub fn beside(self, const ops: [*Expr]) -> [*Decl] {
        var saved         = self._beside.copy()
        var out:  [*Decl]
        for var i: usize = 0; i < ops.size(); ++i {
            var *e? = ops[i]
            if e == &null || self.synth.pure_read(e) {
                continue
            }

            var scan = SeqMoveScan()
            scan.dyn()->dispatch_expr(unwrap!(e))
            for var k: usize = 0; k < scan.moved.size(); ++k {
                out.push(scan.moved[k])
            }

            for var k: usize = 0; k < scan.written.size(); ++k {
                out.push(scan.written[k])
            }
        }

        self._beside = out
        return saved
    }

    pub fn end_beside(self, saved: [*Decl]) {
        self._beside = saved
    }

    /// `ops` in evaluation order; `hoist` gets, per operand, whether it is
    /// bound ahead of the node. False when nothing is: with at most one
    /// operand that has an effect and no state read ahead of it, C++'s
    /// unspecified order cannot be observed. Otherwise every operand before
    /// the last effectful one that has an effect or reads state (the effect
    /// could change what it reads) is bound in order; the last effectful
    /// operand and everything after it stay where they are, which keeps a
    /// lone constructing argument's prvalue elided. An operand `forced`
    /// marks counts as an effect whatever its expression is (an f-string's
    /// converted hole, a temporary _pin_borrowed binds); `forced` is
    /// parallel to `ops` when given. The caller binds the last of the first
    /// `upto` operands whatever it is, so an effect ahead of that one is
    /// bound too, the last effect included.
    pub fn plan(self,
                ops:    *[*Expr],
                hoist:  *[u8],
                places: *[u8],
                forced: *[u8]? = null,
                upto:   usize  = 0) -> bool {
        var n = ops->size()
        for var i: usize = 0; i < n; ++i {
            hoist->push(0)
            if is_null_addr((*ops)[i]) {
                return false
            }
        }

        // From the end, and nothing stands ahead of the first operand: on
        // `a + b + ...` the long left side is walked only where the right
        // one has an effect, not at every step.
        var first: usize = if (upto > 0) => 0 else => 1
        var last         = n
        while last > first
            && !self._effect(
                (*ops)[last - 1],
                forced,
                last - 1,
                (*places)[last - 1] != 0,
            ) {
            last -= 1
        }

        if last <= first {
            return false
        }

        // the last effect stays in the node, unless `upto` stands after it
        if last > upto {
            last -= 1
        }

        // a write by name only matters to a pure operand ahead of the last
        // effect; none, no scan
        var reader = false
        for var i: usize = 0; i < last; ++i {
            if !self._effect((*ops)[i], forced, i, (*places)[i] != 0) {
                reader = true
            }
        }

        var saved = if (reader) => (self.beside(*ops)) else => self._beside.copy()
        var any = false
        for var i: usize = 0; i < last; ++i {
            var *e = (*ops)[i]
            var st = if ((*places)[i] != 0) => (self.place_moves(e)) else => self.reads_state(e)
            var h = self._effect(e, forced, i, (*places)[i] != 0) || st
            (*hoist)[i] = h as u8
            if h {
                any = true
            }
        }

        self.end_beside(saved)
        return any
    }

    priv fn _effect(self, e: *Expr, forced: *[u8]?, i: usize, named: bool) -> bool {
        return !self.synth.pure_read(e, named)
            || forced != &null && i < forced->size() && (*forced)[i] != 0
    }

    /// Pure `e` reads a place an effect elsewhere in the expression could
    /// change: anything but a constant (LowerSynth::constant_value), or a
    /// local whose value only its own writes change (_escaped) and that no other
    /// operand of the node writes by name (_beside), its fields and its
    /// array elements included.
    pub fn reads_state(self, e_in: *Expr?) -> bool {
        var *e? = self.tu.strip_parens(e_in)
        if e == &null || LowerSynth::constant_value(e) {
            return false
        }

        match e->kind {
            case ExprKind::IntegerLiteralExpr {
                return false
            } case ExprKind::FloatingLiteralExpr {
                return false
            } case ExprKind::CharacterLiteralExpr {
                return false
            } case ExprKind::BooleanLiteralExpr {
                return false
            } case ExprKind::NullLiteralExpr {
                return false
            } case ExprKind::StringLiteralExpr {
                return false
            } case ExprKind::SizeOfExpr {
                return false
            } case ExprKind::AlignOfExpr {
                return false
            } case ExprKind::TypeTraitExpr {
                return false
            } case ExprKind::OffsetOfExpr {
                return self.reads_state(
                    cast<Expressions::OffsetOfExpr>(e)->addr,
                )
            } case ExprKind::NamedIdentExpr {
                var *d? = cast<NamedIdentExpr>(e)->resolved_decl
                if d == &null {
                    return true
                }

                if isa<FunctionDecl>(d) || isa<EnumVariantDecl>(d) {
                    return false
                }

                var *vd? = dyn_cast<VariableDecl>(d)
                if vd != &null && vd->is_eval() {
                    return false
                }

                return !self.state_free_local(d)
            } case ExprKind::TypeCastExpr {
                return self.reads_state(
                    cast<Expressions::TypeCastExpr>(e)->operand,
                )
            } case ExprKind::UnaryOperatorExpr {
                var *u = cast<Expressions::UnaryOperatorExpr>(e)
                if u->op_token.kind == TokenKind::OpStar { // through a pointer: anything may change it.
                    return true
                }

                if u->op_token.kind == TokenKind::OpAmp { // an address is not a read.
                    return false
                }

                return self.reads_state(u->operand)
            } case ExprKind::BinaryOperatorExpr {
                var *b = cast<Expressions::BinaryOperatorExpr>(e)
                return self.reads_state(b->lhs) || self.reads_state(b->rhs)
            } case ExprKind::ChainExpr {
                // A field of a value local; through a pointer (which `.`
                // reaches too) it is memory anything may write.
                var *c = cast<ChainExpr>(e)
                for var i: usize = 0; i < c->steps.size(); ++i {
                    if c->steps.get(i)->access_kind != ChainExpr::AccessKind::Dot {
                        return true
                    }
                }

                if self.pointer_typed(c->base) || c->steps.size() > 1 {
                    return true
                }

                return self.reads_state(c->base)
            } case ExprKind::SubscriptExpr {
                var *s = cast<Expressions::SubscriptExpr>(e)
                if s->base->type_ == &null
                    || !isa_and_present<FixedArrayType>(
                        canon_unqual(s->base->type_),
                    ) {
                    return true
                }

                return self.reads_state(s->base) || self.reads_state(s->index)
            } case ExprKind::CallExpr {
                // A pure accessor (PureAccessors) reads its object and only
                // that: as stateful as the object, and anything it reaches
                // through a pointer is memory anything may write.
                var *r? = self.synth.accessor_receiver(e)
                if r == &null {
                    return true
                }

                return self.pointer_typed(r) || self.reads_state(r)
            } case ExprKind::IfExpr {
                var *n = cast<Expressions::IfExpr>(e)
                for var i: usize = 0; i < n->numbers.size(); ++i {
                    if self.reads_state(n->arm(i)) {
                        return true
                    }
                }

                return n->field_of == &null || self.reads_state(n->else_expr)
            } case ExprKind::ListLiteralExpr {
                // As stateful as its elements: the list itself is built
                // where it stands.
                var *l = cast<Expressions::ListLiteralExpr>(e)
                for var i: usize = 0; i < l->elements.size(); ++i {
                    if self.reads_state(l->elements[i]) {
                        return true
                    }
                }

                return false
            } default {
                return true
            }
        }
    }

    /// `e` has an effect or reads state: where it runs against another
    /// effect can be told.
    pub fn observes(self, e: *Expr) -> bool {
        return !self.synth.pure_read(e) || self.reads_state(e)
    }

    /// `e` is the same value wherever it runs: it has no effect, reads no
    /// state and names no binding, which a move or an assignment by name
    /// written beside it could change.
    pub fn fixed(self, e: *Expr) -> bool {
        if self.observes(e) {
            return false
        }

        var scan = SeqMoveScan()
        scan.dyn()->dispatch_expr(e)
        return scan.moved.size() == 0 && scan.read.size() == 0
    }

    /// `e` when it is a list literal that builds a fixed array, else null.
    /// An array is built in place from its literal and is never copied, so
    /// no local can hold one: where the literal is to be bound ahead of
    /// its node its elements are, each as a value of its own, and the
    /// literal stays where it is (hoist_value).
    pub fn array_literal(self, e: *Expr) -> *Expressions::ListLiteralExpr? {
        var *l? = dyn_cast_if_present<Expressions::ListLiteralExpr>(
            self.tu.strip_parens(e),
        )

        if l == &null
            || l->type_ == &null
            || !isa_and_present<FixedArrayType>(canon_unqual(l->type_)) {
            return &null
        }

        return l
    }

    /// array_literal, of an array a local can be declared with a length for:
    /// null for a run-time one.
    priv fn _sized_literal(self, e: *Expr) -> *Expressions::ListLiteralExpr? {
        var *l? = self.array_literal(e)
        if l != &null && cast<FixedArrayType>(unwrap!(canon_unqual(l->type_)))->runtime_extent {
            return &null
        }

        return l
    }

    /// `e` is a `[x; N]` that builds a fixed array. `x` runs once per
    /// element, so its elements cannot be bound ahead of it: where the array
    /// is only borrowed it is bound whole (_bind_array).
    pub fn fills(self, e: *Expr) -> bool {
        var *l? = self._sized_literal(e)
        return l != &null && l->repeat_count != &null
    }

    /// The array the literal `l` builds, as a local of its own:
    /// `T __kairo_<hint>K[N] = { .. };` into `stmts`. Returns the name that
    /// reads it, a place: for an array that is borrowed and not handed on.
    priv fn _bind_array(self,
                        l:          *Expressions::ListLiteralExpr,
                        stmts:      *ListBuilder<*Stmt>,
                        const hint: string) -> *Expr {
        var *vd = self.synth.local(l->range, hint, canon_unqual(l->type_), l)
        stmts->push(DeclStmt::create(self.synth.sc->ctx, l->range, vd))
        return self.synth.use_of(vd, l->range, Expr::ValueCategory::LValue)
    }

    /// The array a slice `e` views, when that is a literal written in place
    /// (`[a(), b()].sum()`), bound first: a local `e` is bound to would end
    /// it at its own `;`.
    priv fn _bind_viewed(self, e: *Expr, stmts: *ListBuilder<*Stmt>, const hint: string) {
        var *c? = dyn_cast_if_present<Expressions::ImplicitBoundaryCastExpr>(
            self.tu.strip_parens(e),
        )

        var *l? = if (c != &null) => (self._sized_literal(c->original)) else => &null
        if c != &null && l != &null {
            c->original = self._bind_array(unwrap!(l), stmts, hint)
        }
    }

    /// Pure place `e` (bound by address, not read) may name another object
    /// once an effect has run: only through a pointer or an index it reads.
    /// A variable's address is fixed, global or not.
    pub fn place_moves(self, e_in: *Expr?) -> bool {
        var *e? = self.tu.strip_parens(e_in)
        if e == &null {
            return false
        }

        if isa<NamedIdentExpr>(e) {
            return false
        }

        if isa<ChainExpr>(e) {
            // `.` reaches through a pointer base as well (`self.x` is
            // `this->x`): then the pointer's value is read.
            var *c = cast<ChainExpr>(e)
            for var i: usize = 0; i < c->steps.size(); ++i {
                var *st = c->steps.get(i)
                if st->access_kind != ChainExpr::AccessKind::Dot
                    && st->access_kind != ChainExpr::AccessKind::Arrow {
                    return true
                }
            }

            if self.pointer_typed(c->base) || c->steps.size() > 1 {
                return self.reads_state(c->base) || c->steps.size() > 1
            }

            return self.place_moves(c->base)
        }

        if isa<Expressions::SubscriptExpr>(e) {
            var *s = cast<Expressions::SubscriptExpr>(e)
            if self.reads_state(s->index) {
                return true
            }

            if s->base->type_ != &null
                && isa_and_present<FixedArrayType>(canon_unqual(s->base->type_)) {
                return self.place_moves(s->base)
            }

            return self.reads_state(s->base)
        }

        if isa<Expressions::UnaryOperatorExpr>(e) {
            var *u = cast<Expressions::UnaryOperatorExpr>(e)
            if u->op_token.kind == TokenKind::OpStar {
                return self.reads_state(u->operand)
            }
        }

        return true
    }

    pub fn pointer_typed(self, e: *Expr?) -> bool {
        return e == &null || self._pointer(e->type_)
    }

    priv fn _pointer(self, t: *Type?) -> bool {
        var *c? = canon_unqual(t)
        return c == &null
            || isa<PointerType>(c)
            || isa<CXXLValueRefType>(c)
            || isa<CXXRValueRefType>(c)
    }

    /// `d` is a local or parameter of the function being lowered that no
    /// pointer, `inout` argument or closure can reach, and that no operand
    /// of the node being ordered writes by name (beside).
    pub fn state_free_local(self, d: *Decl) -> bool {
        if (!isa<ParamDecl>(d)) && !isa<VariableDecl>(d) {
            return false
        }

        if !decl_is_local(d) {
            return false
        }

        // A parameter passed as a reference (`@inout`, `@move`, a `const`
        // record as `const T&`) names the caller's object: a write through
        // another name, a global or a pointer, changes what it reads.
        var *p? = dyn_cast<ParamDecl>(d)
        if p != &null
            && !p->is_self
            && (p->mode != ParamMode::Value || Speller::by_ref_value_param(p)) {
            return false
        }

        for var i: usize = 0; i < self._escaped.size(); ++i {
            if self._escaped[i] == d {
                return false
            }
        }

        for var i: usize = 0; i < self._beside.size(); ++i {
            if self._beside[i] == d {
                return false
            }
        }

        return true
    }

    /// Operand `e` bound ahead of its node in `stmts`, as a local named
    /// `__kairo_<hint>K`; returns what reads it. The one binding rule for
    /// every lowering that binds an operand to keep Kairo's order
    /// (SequenceLowering::_hoist, CallLowering's named arguments). A `place`
    /// (an assignment's target, a receiver, an `inout` or imported `T&`
    /// argument) is bound by reference, so it is evaluated once and written
    /// through; a value is copied, which is the snapshot a later effect must
    /// not change, unless its type cannot be copied (then it is borrowed,
    /// here or per instance). A record value bound for an argument or a
    /// field (`consumed`) is moved into it. `late`: a later operand can
    /// move the storage a late place (late_operand) lies in, and every
    /// operand after `e` that runs code is bound as well, so such a place is
    /// formed where it is read (late).
    pub fn hoist_value(self,
                       e:          *Expr,
                       stmts:      *ListBuilder<*Stmt>,
                       consumed:   bool,
                       place:      bool,
                       const hint: string,
                       late:       bool = false) -> *Expr {
        // `&x` for an `inout` parameter: the marker stays, its place is bound.
        var *mk? = dyn_cast<Expressions::UnaryOperatorExpr>(e)
        if mk != &null && mk->is_mode_marker {
            mk->operand = self.hoist_value(
                mk->operand,
                stmts,
                false,
                true,
                hint,
                late,
            )

            return e
        }

        if late && self.late_operand(e, place) {
            var *ad? = self._address_of(e)
            if ad == &null {
                return self.late(e, stmts, hint)
            }

            ad->operand = self.late(ad->operand, stmts, hint)
            return e
        }

        // An array literal: its elements, the ones that are not the same
        // value wherever they run. One read in place (the base of a
        // subscript, an argument) is bound whole.
        var *al? = if (place) => (self._sized_literal(e)) else => self.array_literal(e)
        if al != &null && place {
            return self._bind_array(unwrap!(al), stmts, hint)
        }

        // `[x; N]` builds every element from `x` in place: bound ahead it
        // would run once. In a payload it is pinned where it stands
        // (SequenceLowering::_repeats_in_place). shortcut: in a struct's
        // field its order against effects beside it is the backend's
        // argument order, pin it there too when that has to be fixed
        if al != &null && unwrap!(al)->repeat_count != &null {
            return e
        }

        if al != &null {
            for var i: usize = 0; i < al->elements.size(); ++i {
                var **slot = al->elements.get(i)
                if !is_null_addr(*slot) && !self.fixed(*slot) {
                    *slot = self.hoist_value(*slot, stmts, true, false, hint)
                }
            }

            return e
        }

        // No type: a generic body's duck call, typed only per instance. Its
        // local is deduced: `auto&&` for a place, an `auto` copy (the
        // snapshot) for a value, which is what C++ gives it in each instance.
        if e->type_ == &null && !self.materialized(e) {
            var *nv = self.synth.local(e->range, hint, &null, e)
            if place {
                nv->place_ref = true
            } else {
                nv->auto_copy = true
            }

            stmts->push(DeclStmt::create(self.synth.sc->ctx, e->range, nv))

            return self.synth.use_of(nv, e->range, Expr::ValueCategory::LValue)
        }

        // A value of a generic parameter's type, read in place by a borrow
        // (a `const` parameter, an operator's operand): its instance decides
        // whether it can be copied, so the local is a snapshot where it can
        // and a reference to const where it cannot, as a non-dependent MOVE
        // value below is. An xvalue keeps its `auto` local and its cast.
        if !place
            && e->is_lvalue()
            && !self.materialized(e)
            && e->type_ != &null
            && (unwrap!(e->type_)->is_dependent() || unwrap!(e->type_)->is_instantiation_dependent())
            && !isa_and_present<CXXRValueRefType>(e->type_)
            && !self.bitfield(e)
            && !self.lane_elem(e) {
            var *sv = self.synth.local(e->range, hint, e->type_, e)
            sv->snap_inst = true
            stmts->push(DeclStmt::create(self.synth.sc->ctx, e->range, sv))

            return self.synth.use_of(sv, e->range, Expr::ValueCategory::LValue)
        }

        // A value whose type cannot be copied (a MOVE record, or one with no
        // transfer at all, such as an imported class whose copy and move
        // constructors are deleted) is read where it is: the operand is a
        // borrow (a `const` parameter, a receiver, an operator's operand),
        // and a snapshot of it would be a copy the type does not have. A
        // later operand that changes it is the program's aliasing, as it is
        // through a reference parameter.
        if ((place || self._borrowed(e)) && e->is_lvalue() || place && self._array_value(e))
            && !self.materialized(e)
            && e->type_ != &null
            && !self.bitfield(e)
            && !self.lane_elem(e) {
            // `auto&& p = (e);`: the place itself, its cv and its reference
            // type kept (an imported `T&` return, a const field), and a
            // prvalue C++ sees (a by-value receiver) extended to the block.
            var *vd = self.synth.local(e->range, hint, e->type_, e)
            vd->place_ref = true
            stmts->push(DeclStmt::create(self.synth.sc->ctx, e->range, vd))

            return self.synth.use_of(vd, e->range, Expr::ValueCategory::LValue)
        }

        // A value that is no builtin, pointer or record (an enum, an ADT's
        // tag, whose type may only be spelled through a generic pattern), or
        // of a dependent type: copied as `auto`, the type C++ deduces. Not a
        // `T?` made of a `T` an instance decides: it is written as the `T`
        // (TypeCastExpr::nullable_wrap), which is what `auto` would deduce.
        var pv = e->type_ != &null && !self.materialized(e)
        var dep = pv
            && (unwrap!(e->type_)->is_dependent() || unwrap!(e->type_)->is_instantiation_dependent())
        var *tc? = dyn_cast_if_present<Expressions::TypeCastExpr>(
            self.tu.strip_parens(e),
        )

        var wrap = tc != &null && tc->nullable_wrap
        var *pc? = if (pv) => (canon_unqual(e->type_)) else => &null
        var record = pc != &null
            && pc->kind == TypeKind::RecordType
            && !isa_and_present<EnumDecl>(cast<RecordType>(pc)->decl)
        var scalar = pc != &null && (isa<BuiltinType>(pc) || isa<PointerType>(pc))
        if pv && !record && (if (dep) => !wrap else => !scalar) {
            var *dv = self.synth.local(e->range, hint, e->type_, e)
            dv->auto_copy = true
            stmts->push(DeclStmt::create(self.synth.sc->ctx, e->range, dv))

            var *du = self.synth.use_of(
                dv,
                e->range,
                Expr::ValueCategory::LValue,
            )

            // An xvalue (`cxx::std::move(x)`, an imported `T&&` return) is copied into an
            // `auto` local, a named lvalue: handed on bare it would COPY again, which a
            // move-only type (`unique_ptr`) forbids. It is passed on as the `T&&` it was.
            if consumed && isa_and_present<CXXRValueRefType>(e->type_) {
                return self.synth.cast_to(
                    e->range,
                    du,
                    e->type_,
                    Expressions::CastMode::Default,
                )
            }

            // Consumed, the local is read once: a `fn` value or an ADT is
            // moved on, as a record is (moved).
            return if (consumed) => (self.moved(du)) else => du
        }

        // never moved when materialized: `*__kairo_tmp(e)` is a non-const
        // extension operator's receiver, its parameter `X&`, and an xvalue
        // binds no `X&`: `mk() + mk()` would be CL001E at `__kairo_self`
        var *use = self.bind(e, stmts, hint)
        if consumed && !self.materialized(e) {
            return self.moved(use)
        }

        return use
    }

    /// A value operand `e` is read in place (hoist_value): its type has no
    /// copy to take ahead of the read.
    priv fn _borrowed(self, e: *Expr) -> bool {
        return e->is_lvalue()
            && !self.materialized(e)
            && e->type_ != &null
            && !unwrap!(e->type_)->is_dependent()
            && !unwrap!(e->type_)->is_instantiation_dependent()
            && (moves_on_pass(self.synth.sc, e->type_) || cannot_copy(self.synth.sc, e->type_))
    }

    /// # places in storage that moves

    /// `e` runs nothing that can move the elements of a library container
    /// (SeqGrowScan), so an address in one is good after it. With `values`,
    /// nothing that can change what is stored at the address either.
    pub fn quiet(self, e: *Expr, values: bool = false) -> bool {
        if self.synth.pure_read(e) {
            return true
        }

        var scan = SeqGrowScan(&self.synth)
        scan.dyn()->dispatch_expr(e)
        return !scan.found && !(values && scan.wrote)
    }

    /// What the place `e` is a part of, at a distance a call cannot change:
    /// `x` of `x.f`, of `x[i]` where `x` is an array, a lane vector or a
    /// library container, and of a nullable's payload. Null for any other
    /// place, one reached through a pointer included. `to` takes its place.
    priv fn _within(self, e: *Expr, to: *Expr? = &null) -> *Expr? {
        var *ch? = dyn_cast<ChainExpr>(e)
        if ch == &null {
            var *s? = dyn_cast<Expressions::SubscriptExpr>(e)
            if s != &null {
                var *bt? = self.tu.as_value(s->base->type_)
                if s->resolved_op != &null
                    || !isa_and_present<FixedArrayType>(bt)
                        && !isa_and_present<LaneVectorType>(bt) {
                    return &null
                }

                if to != &null {
                    s->base = unwrap!(to)
                }

                return s->base
            }

            if self.synth.element_call(e) == &null && self.synth.accessor_receiver(e) == &null {
                return &null
            }

            ch = dyn_cast<ChainExpr>(cast<Expressions::CallExpr>(e)->callee)
        } else {
            var *t? = if (ch->base != &null) => (unwrap!(ch->base)->type_) else => &null
            for var i: usize = 0; i < ch->steps.size(); ++i {
                var *st = ch->steps.get(i)
                if st->access_kind != ChainExpr::AccessKind::Dot
                    || st->is_operator()
                    || self._pointer(t) {
                    return &null
                }

                t = st->resolved_type
            }
        }

        if to != &null {
            unwrap!(ch)->base = to
        }

        return unwrap!(ch)->base
    }

    /// `*({ ..; &p; })` whose block is one of late_blocks: the block.
    priv fn _late_block(self, e: *Expr) -> *Expressions::StmtExpr? {
        var *u? = dyn_cast<Expressions::UnaryOperatorExpr>(e)
        if u == &null || u->op_token.kind != TokenKind::OpStar {
            return &null
        }

        var *se? = dyn_cast_if_present<Expressions::StmtExpr>(
            self.tu.strip_parens(u->operand),
        )

        for var i: usize = 0; i < self.late_blocks.size(); ++i {
            if self.late_blocks[i] == se {
                return se
            }
        }

        return &null
    }

    /// `e` is a place inside an element of a library container
    /// (LowerSynth::element_call), whose address a later operand that grows
    /// the container would leave behind: the element, its fields, the
    /// elements of an array in it, the payload of a nullable in it.
    pub fn late_place(self, e_in: *Expr?) -> bool {
        var *e? = self.tu.strip_parens(e_in)
        if e == &null || !e->is_lvalue() {
            return false
        }

        if self._late_block(unwrap!(e)) != &null {
            return true
        }

        var *w? = self._within(unwrap!(e))
        return w != &null
            && w->is_lvalue()
            && (self.synth.element_call(e) != &null || self.late_place(w))
    }

    /// The late place `e` lies in an entry of a library map.
    pub fn in_map(self, e_in: *Expr) -> bool {
        var *e? = self.tu.strip_parens(e_in)
        while e != &null {
            var *el? = self.synth.element_call(e)
            if el != &null
                && self.tu.is_lang_decl(
                    self.tu.method_record(cast<FunctionDecl>(unwrap!(callee_decl(el)))),
                    WellKnownType::HashMap,
                ) {
                return true
            }

            e = self.tu.strip_parens(self._within(unwrap!(e)))
        }

        return false
    }

    /// `&x` that is no mode marker: the node, null for anything else.
    priv fn _address_of(self, e: *Expr) -> *Expressions::UnaryOperatorExpr? {
        var *u? = dyn_cast_if_present<Expressions::UnaryOperatorExpr>(
            self.tu.strip_parens(e),
        )

        if u == &null
            || u->op_token.kind != TokenKind::OpAmp
            || u->resolved_op != &null
            || u->materialize {
            return &null
        }

        return u
    }

    /// Operand `e` is a late place its node takes by address: a `place`, a
    /// value read in place (_borrowed), or the operand of `&`.
    pub fn late_operand(self, e: *Expr, place: bool) -> bool {
        var *ad? = self._address_of(e)
        if ad != &null {
            return self.late_place(ad->operand)
        }

        return (place || self._borrowed(e)) && self.late_place(e)
    }

    /// The late place `e` (late_place), for a node whose later operands can
    /// move the storage it lies in. Its parts run here, in `stmts`, once and
    /// in order: the container is bound, each index is bound and checked
    /// against the container as it is at this point. The place returned is
    /// formed from those parts where it is written, so it has to stand
    /// after every operand that runs code.
    ///
    ///   rows[i()].n = f()
    /// ->
    ///   ({ usize __kairo_atord0 = i(); auto&& __kairo_ord1 = rows[__kairo_atord0];
    ///      rows[__kairo_atord0].n = f(); })
    pub fn late(self, e: *Expr, stmts: *ListBuilder<*Stmt>, const hint: string) -> *Expr {
        var bound = self.synth.pure_read(e)
        var *p    = self.settle(e, stmts, hint)
        if !bound {
            self._check(p, stmts, hint)
        }

        return p
    }

    /// late() without the last check: the parts of `e` bound, and the place
    /// over them.
    pub fn settle(self, e_in: *Expr, stmts: *ListBuilder<*Stmt>, const hint: string) -> *Expr {
        var *e   = unwrap!(self.tu.strip_parens(e_in))
        var *se? = self._late_block(e)
        if se != &null {
            var n = se->body->body.size()
            for var i: usize = 0; i + 1 < n; ++i {
                stmts->push(se->body->body[i])
            }

            return cast<Expressions::UnaryOperatorExpr>(
                cast<ExpressionStmt>(se->body->body[n - 1])->expr,
            )->operand
        }

        var *w = unwrap!(self.tu.strip_parens(self._within(e)))
        if self.late_place(w) {
            w = self.settle(w, stmts, hint)
        } else if !self._stays(w) {
            w = self.hoist_value(w, stmts, false, true, hint)
        }

        self._within(e, w)

        var *el? = self.synth.element_call(e)
        if el != &null {
            var **slot = el->args.get(0)
            *slot = self.bound_index(*slot, w, stmts, hint)
            return e
        }

        var *s? = dyn_cast<Expressions::SubscriptExpr>(e)
        if s != &null && !self.fixed(s->index) {
            s->index = self.bound_index(s->index, w, stmts, hint)
        }

        return e
    }

    /// The index `k` of a place in `w`, bound by value. One that runs code
    /// runs after `w` was checked, and can move it.
    pub fn bound_index(self,
                       k:          *Expr,
                       w:          *Expr,
                       stmts:      *ListBuilder<*Stmt>,
                       const hint: string) -> *Expr {
        if self.synth.settled_index(k) {
            return k
        }

        if !self.quiet(k) && self.late_place(w) {
            self._check(w, stmts, hint)
        }

        return self.hoist_value(
            k,
            stmts,
            false,
            false,
            LowerSynth::index_hint() + hint,
        )
    }

    /// `w` names the same object wherever it is written: a variable, or a
    /// field of one or of `self`.
    priv fn _stays(self, w: *Expr) -> bool {
        if isa<NamedIdentExpr>(w) {
            return true
        }

        var *ch? = dyn_cast<ChainExpr>(w)
        if ch == &null
            || ch->steps.size() != 1
            || ch->steps.get(0)->is_operator()
            || ch->steps.get(0)->access_kind != ChainExpr::AccessKind::Dot {
            return false
        }

        var *id? = dyn_cast_if_present<NamedIdentExpr>(ch->base)
        if id == &null {
            return false
        }

        var *p? = dyn_cast_if_present<ParamDecl>(id->resolved_decl)
        return p != &null && p->is_self || !self.pointer_typed(id)
    }

    /// `auto&& __kairo_<hint>K = (xs[i]);` for the outermost element of the
    /// settled place `p`: the container's own check, and the entry a map's
    /// place form adds, at this point. Nothing reads the local.
    priv fn _check(self, p: *Expr, stmts: *ListBuilder<*Stmt>, const hint: string) {
        var *x = p
        while self.synth.element_call(x) == &null {
            x = unwrap!(self._within(x))
        }

        var *vd = self.synth.local(x->range, hint, x->type_, self.again(x))
        vd->place_ref = true
        stmts->push(DeclStmt::create(self.synth.sc->ctx, x->range, vd))
    }

    /// The settled place `e` (settle) written once more: new nodes for all
    /// but a constant index, which nothing rewrites.
    pub fn again(self, e: *Expr) -> *Expr {
        var *ctx = self.synth.sc->ctx
        var *id? = dyn_cast<NamedIdentExpr>(e)
        if id != &null {
            var *u = NamedIdentExpr::create(ctx, e->range, id->name)
            u->adopt_sema(id)
            u->resolved_decl = id->resolved_decl
            return u
        }

        var *ch? = dyn_cast<ChainExpr>(e)
        if ch != &null {
            var *c    = ChainExpr::create(ctx, e->range, self.again(unwrap!(ch->base)))
            var steps = ListBuilder<ChainExpr::Step>(ctx)
            for var i: usize = 0; i < ch->steps.size(); ++i {
                steps.push(*ch->steps.get(i))
            }

            steps.freeze_into(&c->steps)
            c->adopt_sema(ch)
            return c
        }

        var *s? = dyn_cast<Expressions::SubscriptExpr>(e)
        if s != &null {
            var *b = Expressions::SubscriptExpr::create(
                ctx,
                e->range,
                self.again(s->base),
                if (self.synth.settled_index(s->index)) => (self.again(s->index)) else => s->index,
            )

            b->adopt_sema(s)
            b->place_ctx = s->place_ctx
            b->in_bounds = s->in_bounds
            return b
        }

        var *call? = dyn_cast<Expressions::CallExpr>(e)
        if call == &null {
            kairo::std::ice_fail("SeqPlan::again: not a settled place")
        }

        var *k = Expressions::CallExpr::create(
            ctx,
            e->range,
            self.again(call->callee),
        )

        var args = ListBuilder<*Expr>(ctx)
        for var i: usize = 0; i < call->args.size(); ++i {
            args.push(self.again(call->args[i]))
        }

        args.freeze_into(&k->args)
        k->adopt_sema(call)
        k->instance = call->instance
        return k
    }

    /// Whether parameter `p` takes its argument by reference: an imported
    /// `T&` or `const T&`, or a Kairo `inout`. `borrows` widens it to every
    /// parameter a callee can keep a reference through: a `const` one and
    /// an imported `T&&` too.
    pub fn lref_param(self, p: *ParamDecl, borrows: bool) -> bool {
        // An `inout` parameter is a C++ `T&` too, marked with `&` or not:
        // bound by value, the argument is a copy the callee writes to.
        var lr = p->is_inout()
        if p->type_ != &null {
            var *t? = if (unwrap!(p->type_)->canonical != &null) => (unwrap!(p->type_)->canonical)
                            else => p->type_
            lr = lr || isa_and_present<CXXLValueRefType>(canon_unqual(t))
            if borrows {
                lr = lr || isa_and_present<CXXRValueRefType>(canon_unqual(t))
            }
        }

        return lr || borrows && p->is_const && !p->is_self
    }

    /// Parameter `p` refers to the argument's own object: lref_param with
    /// `borrows`, and with `moves` a `@move` one, which binds it too. A
    /// `const` pack of Kairo's takes its elements by value.
    pub fn refers(self, p: *ParamDecl, borrows: bool, moves: bool) -> bool {
        return (self.lref_param(p, borrows) || moves && p->mode == ParamMode::Move)
            && !(p->is_pack && p->is_const)
    }

    /// Argument `a` of a call is lent whatever its parameter is: an array,
    /// which no function takes by value.
    pub fn only_lent(self, a: *Expr) -> bool {
        return isa_and_present<FixedArrayType>(canon_unqual(a->type_))
    }

    /// A value of type `t` can hold an address: a pointer, a `string` or a
    /// slice, or a record with a part that can. `depth` ends a record that
    /// reaches itself through its type arguments (`Node { kid: Own<Node> }`).
    pub fn holds_address(self, t: *Type?, depth: u32 = 0) -> bool {
        var *c? = canon_unqual(t)
        if c == &null || depth > 6 || self.tu.is_string(c) {
            return true
        }

        if isa<BuiltinType>(c) || isa<LaneVectorType>(c) {
            return false
        }

        var *inner? = self.tu.nullable_inner(c)
        if inner != &null {
            return self.holds_address(inner, depth + 1)
        }

        if isa<FixedArrayType>(c) {
            return self.holds_address(
                cast<FixedArrayType>(c)->element,
                depth + 1,
            )
        }

        if self.tu.is_vector_like(c) {
            var *el? = canon_unqual(self.tu.container_elem(c))
            return !isa_and_present<BuiltinType>(el) || self.tu.is_string(el)
        }

        var *r? = dyn_cast<RecordType>(c)
        if r == &null {
            return true
        }

        if !self.synth.is_class_value(c) {
            return false
        }

        for var i: usize = 0; i < r->args.size(); ++i {
            if self.holds_address(r->args[i], depth + 1) {
                return true
            }
        }

        var *d? = decl_pattern(r->decl)
        if !isa_and_present<StructDecl>(d) && !isa_and_present<ClassDecl>(d)
            || decl_is_imported(unwrap!(d))
            || decl_has_partials(d)
            || decl_bases(d).size() > 0 {
            return true
        }

        var fields = decl_fields(d)
        for var i: usize = 0; i < fields.size(); ++i {
            if is_null_addr(fields[i]) || fields[i]->is_static() {
                continue
            }

            // the arguments are asked above, but not those of a class around it
            var *ft? = if (fields[i]->type_ != &null) => (canon_unqual(
                           unwrap!(fields[i]->type_)->canonical,
                       ))
                       else => &null
            var *g? = dyn_cast_if_present<GenericParamType>(ft)
            if (g == &null || g->owner != d) && self.holds_address(ft, depth + 1) {
                return true
            }
        }

        return false
    }

    /// What call `n` leaves can point into one of its arguments.
    pub fn leaves_address(self, n: *Expressions::CallExpr) -> bool {
        return n->type_ == &null || self.holds_address(n->type_)
    }

    /// Operand `e`, as hoist_value left it, is lent to the parameter it goes
    /// to (VariableDecl::lent), or with `lends` false taken over by it, by a
    /// field or by an element (VariableDecl::handed_on). Nothing to say where
    /// no local was minted for it.
    pub fn passed(self, e: *Expr?, lends: bool) {
        var *x? = self.tu.strip_parens(e)
        if x == &null {
            return
        }

        var *from? = moved_place(unwrap!(x))
        if from != &null {
            x = self.tu.strip_parens(from)
        }

        var *ni? = dyn_cast_if_present<NamedIdentExpr>(x)
        var *d? = if (ni != &null) => (dyn_cast_if_present<VariableDecl>(
                      ni->resolved_decl,
                  ))
                  else => &null
        if d == &null || !LowerTargets::holds_operand(decl_name(d, self.synth.sc->ctx)) {
            return
        }

        if lends {
            d->lent = true
        } else {
            d->handed_on = true
        }
    }

    /// `e` is an array inside a temporary, or the one an `if` picks: no
    /// local can hold a copy of it, only refer to it.
    priv fn _array_value(self, e: *Expr) -> bool {
        var *a? = dyn_cast_if_present<FixedArrayType>(canon_unqual(e->type_))
        return a != &null && !a->runtime_extent && !e->is_lvalue() && self.array_literal(e) == &null
    }

    /// Argument `a`, bound ahead of its call, is a place (hoist_value):
    /// an array only borrowed (fills, _array_value), which no function takes
    /// by value, or an lvalue for a parameter that takes it by reference (`lref`,
    /// lref_param), so the callee binds the object (a snapshot would hand
    /// it a copy: a deleted copy constructor at clang, or writes lost on a
    /// copy), or a call returning an imported `T&`, so the referent is
    /// passed on (an `auto` snapshot of `llvm::outs()` copies a
    /// non-copyable raw_fd_ostream into a `raw_ostream&` parameter).
    pub fn arg_place(self, a: *Expr, lref: bool) -> bool {
        return lref && self.fills(a)
            || self._array_value(a)
            || a->is_lvalue()
                && (lref || isa_and_present<Expressions::CallExpr>(self.tu.strip_parens(a)))
    }

    /// A call's receiver, bound ahead of it, is a place: an lvalue reached
    /// by value, or through an imported `T&` (`info.getSM().loc(x)`), which
    /// is the referee itself, not a pointer: copied, it would snapshot a
    /// record that may not be copyable.
    pub fn recv_place(self, b: *Expr) -> bool {
        return b->is_lvalue() && (!self.pointer_typed(b) || self.lref_typed(b))
    }

    /// `e` is typed as an imported `T&` (a call returning one).
    pub fn lref_typed(self, e: *Expr?) -> bool {
        if e == &null || e->type_ == &null {
            return false
        }

        var *c? = canon_unqual(e->type_)
        return c != &null && isa<CXXLValueRefType>(c)
    }

    /// `e` is a field step that is an imported bit-field: no reference binds
    /// it, so it is never hoisted as a place (_plan leaves its node alone).
    pub fn bitfield(self, e: *Expr) -> bool {
        var *c? = dyn_cast_if_present<ChainExpr>(self.tu.strip_parens(e))
        if c == &null || c->steps.size() == 0 {
            return false
        }

        var *fd? = dyn_cast_if_present<FieldDecl>(
            c->steps.get(c->steps.size() - 1)->resolved_decl,
        )

        return fd != &null && fd->is_bitfield
    }

    /// `e` is a lane of a lane vector (`v[i]`): no reference binds it, so it
    /// is never hoisted as a place; the vector is, and the lane is stepped to
    /// again from that.
    pub fn lane_elem(self, e: *Expr) -> bool {
        var *s? = dyn_cast_if_present<Expressions::SubscriptExpr>(
            self.tu.strip_parens(e),
        )

        return s != &null
            && s->resolved_op == &null
            && !is_null_addr(s->base)
            && isa_and_present<LaneVectorType>(
                Speller::strip_ref(s->base->type_),
            )
    }

    /// `*__kairo_tmp(p)` / `__kairo_tmp(p)`: _bind's own case, never bound by
    /// address (the temporary would end at the declaration's `;`).
    pub fn materialized(self, e: *Expr) -> bool {
        var *x? = dyn_cast_if_present<Expressions::UnaryOperatorExpr>(
            self.tu.strip_parens(e),
        )

        if x == &null {
            return false
        }

        if x->materialize {
            return true
        }

        if x->op_token.kind != TokenKind::OpStar || !x->is_prefix() {
            return false
        }

        var *inner? = dyn_cast_if_present<Expressions::UnaryOperatorExpr>(
            self.tu.strip_parens(x->operand),
        )

        return inner != &null && inner->materialize
    }

    /// `T __kairo_<hint>K = e;` into `stmts`; returns the name that reads it.
    pub fn bind(self, e: *Expr, stmts: *ListBuilder<*Stmt>, const hint: string) -> *Expr {
        // `__kairo_tmp(p)` / `*__kairo_tmp(p)`: an extension call's prvalue
        // receiver. A pointer local would end the temporary at its own `;`, so
        // the PRVALUE is bound (elided: no copy or move asked of the type) and
        // its address, or the object, is handed back.
        var *x?   = self.tu.strip_parens(e)
        var *u?   = dyn_cast_if_present<Expressions::UnaryOperatorExpr>(x)
        var deref = false
        if u != &null
            && u->is_prefix()
            && u->resolved_op == &null
            && u->op_token.kind == TokenKind::OpStar {
            var *inner? = dyn_cast_if_present<Expressions::UnaryOperatorExpr>(
                self.tu.strip_parens(u->operand),
            )

            u     = if (inner != &null && inner->materialize) => (inner) else => &null
            deref = true
        }

        if u != &null && u->materialize {
            if u->operand->type_ == &null {
                kairo::std::ice_fail("SeqPlan: untyped materialized receiver")
            }

            var *vd = self.synth.local(
                e->range,
                hint,
                u->operand->type_,
                u->operand,
            )

            self.synth.mark_extended(u->operand)
            self._bind_viewed(u->operand, stmts, hint)
            stmts->push(DeclStmt::create(self.synth.sc->ctx, e->range, vd))

            var *use = self.synth.use_of(
                vd,
                e->range,
                Expr::ValueCategory::LValue,
            )

            if deref {
                return use
            }

            var *a = Expressions::UnaryOperatorExpr::create(
                self.synth.sc->ctx,
                e->range,
                use,
                self.synth.punct(e->range, TokenKind::OpAmp),
                Expressions::UnaryOperatorExpr::Fix::Prefix,
            )

            a->type_          = u->type_
            a->value_category = Expr::ValueCategory::RValue
            return a
        }

        var *t? = e->type_
        var *vd = self.synth.local(e->range, hint, t, e)
        self.synth.mark_extended(e) // a slice literal's backing lives in this block.
        self._bind_viewed(e, stmts, hint)
        stmts->push(DeclStmt::create(self.synth.sc->ctx, e->range, vd))

        return self.synth.use_of(vd, e->range, Expr::ValueCategory::LValue)
    }

    /// A bound local of type `t` is moved into the one thing that reads it:
    /// a record or an ADT, a `fn` value (one holding a closure with a MOVE
    /// capture traps when copied), a value of a dependent type (a move-only
    /// instance has no copy), and a nullable of any of them, which transfers
    /// as its payload does. A payload-free enum is an `enum class`, read as
    /// it is.
    priv fn _moves_on(self, t: *Type?) -> bool {
        var *c?  = canon_unqual(self.tu.strip_nullables(t))
        var *fp? = dyn_cast_if_present<FunctionPointerType>(c)
        return fp != &null && !fp->is_raw
            || self.synth.is_class_value(c)
            || SequenceLowering::dependent_type(c)
    }

    /// A local bound for one argument or payload field is moved into it:
    /// nothing else reads it. A reference-typed local already names its
    /// referent.
    pub fn moved(self, use: *Expr) -> *Expr {
        var *t? = use->type_
        if t == &null || isa<CXXLValueRefType>(t) || isa<CXXRValueRefType>(t) {
            return use
        }

        if !self._moves_on(t) {
            return use
        }

        return self.synth.rref(use->range, use, t)
    }

    /// `e` is a typed, non-dependent record (no enum) prvalue: a temporary.
    pub fn record_prvalue(self, e: *Expr?) -> bool {
        if e == &null || e->is_lvalue() || self.materialized(e) || e->type_ == &null {
            return false
        }

        if unwrap!(e->type_)->is_dependent() || unwrap!(e->type_)->is_instantiation_dependent() {
            return false
        }

        var *c? = canon_unqual(e->type_)
        if c == &null || c->kind != TypeKind::RecordType {
            return false
        }

        return !isa_and_present<EnumDecl>(cast<RecordType>(c)->decl)
    }

    /// `e` is `R().m(..)` (or `R().m(..).n(..)`, any depth) whose innermost
    /// receiver is a record prvalue: that prvalue is bound into its own local
    /// `__kairo_<hint>K` in `stmts` and the chain's base rewritten to read
    /// it, so it lives to the end of the block `stmts` opens. Returns whether
    /// one was bound.
    pub fn extend_receiver_temp(self,
                                e:          *Expr?,
                                stmts:      *ListBuilder<*Stmt>,
                                const hint: string) -> bool {
        var *x?                = self.tu.strip_parens(e)
        var *call?             = dyn_cast_if_present<Expressions::CallExpr>(x)
        var ch:    *ChainExpr? = null
        if call != &null {
            ch = dyn_cast_if_present<ChainExpr>(
                self.tu.strip_parens(call->callee),
            )
        } else {
            ch = dyn_cast_if_present<ChainExpr>(x)
        }

        if ch == &null || ch->base == &null {
            return false
        }

        var *b? = ch->base
        // A deeper chain first (`make().a().first(1)`): its own base is the temporary.
        if self.pointer_typed(b) && unwrap!(b)->type_ != &null {
            return self.extend_receiver_temp(b, stmts, hint)
        }

        if !self.record_prvalue(b) {
            return false
        }

        var *vd = self.synth.local(unwrap!(b)->range, hint, unwrap!(b)->type_, b)
        stmts->push(
            DeclStmt::create(self.synth.sc->ctx, unwrap!(b)->range, vd),
        )

        ch->base = self.synth.use_of(vd, unwrap!(b)->range, Expr::ValueCategory::LValue)
        return true
    }
}

pub class SequenceLowering derives ASTWriter<SequenceLowering> {
    pub var  sc: *SemaContext
    priv var tu: TypeUtil

    @copy fn SequenceLowering(self, const other: Self) = delete
    @move fn SequenceLowering(self, other: Self) = delete

    fn SequenceLowering(self, sc: *SemaContext) {
        self.sc   = sc
        self.ctx  = sc->ctx
        self.tu   = TypeUtil(sc)
        self.plan = SeqPlan(sc)
    }

    fn run(self) {
        self.sc->require_phase(SemaPhase::Checked)
        self.sc->begin_lower(LowerStep::Sequence)
        if self.sc->tu == &null {
            return
        }

        var run_tu = unwrap!(self.sc->tu)
        ASTWriter<SequenceLowering>::run(self, run_tu)
    }

    /// # the rewrite

    /// The hoisting rule and the state facts it reads (SeqPlan).
    // every local this pass makes comes from plan.synth: one counter, or a
    // `__kairo_ordK` bound by hoist_value repeats one made here (CL001E)
    pub var plan: SeqPlan
    /// The expression that is a whole statement: an assignment there needs
    /// no address of its result.
    priv var _stmt_top: *Expr? = null
    /// The update of the `for` loop being written, whose value is dropped.
    priv var _for_update: *Expr? = null
    /// Set when a hoist bound a receiver's record prvalue
    /// (SeqPlan::extend_receiver_temp), so the call's block is noted in _temp_blocks.
    priv var _bound_temp: bool = false
    /// Call blocks holding such a prvalue: their result points into it, so a
    /// call made on that result, a `*` or field read through it, or a call
    /// it is passed to is moved INTO the block (_sink, _sink_arg) rather than
    /// run after the block, and the prvalue, has ended. A block bound to a
    /// local of another block has its statements spliced in there (_hoist).
    priv var _temp_blocks: [*Expressions::StmtExpr]
    /// Set when the block being built holds a temporary its call's result
    /// may point into: a record prvalue bound for a borrowing parameter, or
    /// such a block's locals spliced in by _hoist. Notes the block in
    /// _temp_blocks only when the call's result is a pointer.
    priv var _held_temp: bool = false
    /// Expressions that are places (an assignment's target, the operand of
    /// `&`, `++`, `--`, a callee, an argument to a reference parameter): a
    /// statement expression yields a prvalue, so none is sunk into a block.
    priv var _places: [*Expr]
    /// How many arms of an `if`, `&&` or `||` of a `for` header
    /// _lift_header is inside: a temporary there is built only when its
    /// arm runs, so it is bound to storage that starts empty (_bind_arm).
    priv var _hdr_arm: u32 = 0
    /// The function whose body is being written; null outside one.
    priv var _fn: *FunctionDecl? = null
    /// The initializers that may be built in the order written
    /// (Expressions::raw_ordered): the initializer of a local being
    /// declared, a borrowed temporary (_raw_borrowed) and, through either,
    /// each field value and array element that is an initializer too
    /// (_raw_chain). Every other initializer is a prvalue, which the
    /// backend builds in declaration order.
    priv var _raw_ok: [*Expr]
    /// Inside a `for` header's hidden local (VariableDecl::header_scope),
    /// whose temporaries live until the loop ends: one under an arm has a
    /// slot that only a prvalue can fill (_bind_arm), so no borrowed
    /// temporary there is built in the order written.
    priv var _in_header: bool = false
    /// _lift_header is in a hole of an f-string: the statement around it
    /// holds what an arm there makes (StmtTemps).
    priv var _in_hole: bool = false
    /// The statement being written holds a block, so a temporary in it may
    /// end before the statement does (_keep_temps).
    priv var _blocks: bool = false
    /// The body of a lowering's block about to be written, and whether the
    /// statements being written stand in one: their temporaries are the
    /// enclosing statement's.
    priv var _held_body: *Stmt? = null
    priv var _outer:     bool   = false
    /// The statement whose value a block written in the source yields.
    priv var _yielded: *Stmt? = null
    /// In the initializer of an `eval` constant, which has no placement for
    /// union storage.
    priv var _no_union: bool = false
    /// The declaration of the C-style `for` being lowered. It has no room
    /// for a second one, so the block _keep_init writes around the loop
    /// declares the storage of its temporaries. A statement of a block or a
    /// closure inside its initializer holds its own, as any other does.
    priv var _for_init: *Stmt? = null
    /// Inside the initializer of a global (_file_var).
    priv var _in_global: bool = false
    /// Each held temporary being written has a pointer beside its storage,
    /// `_note` the last one declared, that is set once it is made
    /// (_hold_decl).
    priv var _noted: bool           = false
    priv var _note:  *VariableDecl? = null

    fn transform_function_decl(self, n: *FunctionDecl) -> [*Decl] {
        var saved      = self.plan.enter_fn(n)
        var *saved_fn? = self._fn
        var blocks     = self.plan.late_blocks.size()
        self._fn = n
        var out = ASTWriter<SequenceLowering>::transform_function_decl(self, n)
        self._fn = saved_fn
        self.plan.late_blocks.truncate(blocks)
        self.plan.leave_fn(saved)
        return out
    }

    /// A statement ends its own temporaries, except one that stands in a
    /// lowering's block: its temporaries belong to the statement the block
    /// is an operand of.
    fn transform_stmt(self, sn: *Stmt?) -> [*Stmt] {
        var outer  = self._outer
        var blocks = self._blocks
        var body   = sn != &null && isa<CompoundStmt>(sn)
        self._outer  = body && sn == self._held_body
        self._blocks = false
        var out = ASTWriter<SequenceLowering>::transform_stmt(self, sn)
        self._outer = outer
        if !outer && !body && sn != self._for_init && out.size() > 0 {
            var all = out
            out = []
            if all.size() > 1 || self._opens_block(all[0]) {
                // the locals lifted ahead of a header's own can point into
                // what they make too
                for var i: usize = 0; i < all.size(); ++i {
                    self._hold(all[i], &out)
                    out.push(all[i])
                }
            } else if self._blocks {
                self._keep_temps(all[0], &out)
            } else {
                out.push(all[0])
            }

            if out.size() == 1 {
                out[0] = self._keep_init(out[0])
            }
        }

        self._blocks = self._blocks || blocks
        return out
    }

    /// `s` declares what the block a lowering wrote is about: the hidden
    /// local of a `for` header, or the value a `match` tests. The
    /// temporaries of its initializer live as long as it does.
    priv fn _opens_block(self, s: *Stmt) -> bool {
        var *ds? = dyn_cast<DeclStmt>(s)
        var *d? = if (ds != &null) => (dyn_cast_if_present<VariableDecl>(ds->decl)) else => &null
        if d == &null || d->init == &null {
            return false
        }

        if d->header_scope {
            return true
        }

        // LowerTargets::match_scrutinee and match_column, and the nullable a
        // `match` with a `null` arm tests first
        var nm = decl_name(unwrap!(d), self.ctx)
        var p  = LowerTargets::reserved_prefix()
        if nm.starts_with(f"{p}coal") {
            return true
        }

        var at = p.size() + 1
        return nm.size() > at
            && nm.starts_with(f"{p}m")
            && nm.data()[at] >= ('0' as u8)
            && nm.data()[at] <= ('9' as u8)
    }

    /// Every temporary of the declaration `s` built in storage `out`
    /// declares ahead of it, so it ends with the block and not with `s`.
    priv fn _hold(self, s: *Stmt, out: *[*Stmt]) {
        if !self._union_ok() {
            return
        }

        var w = StmtTemps(&self, out)
        w.inner = 1
        w.operands_of(s)
    }

    /// The temporaries of a C-style `for`'s declaration live until the loop
    /// ends. Its one declaration has no room for their storage, so a block
    /// around the loop declares it.
    priv fn _keep_init(self, s: *Stmt) -> *Stmt {
        var *f? = dyn_cast<IndexedForStmt>(s)
        if f == &null || f->is_eval || f->init == &null {
            return s
        }

        var held: [*Stmt]
        self._hold(unwrap!(f->init), &held)
        if held.size() == 0 {
            return s
        }

        held.push(s)
        return self.plan.synth.block(s->range, held)
    }

    fn transform_stmt_expr(self, n: *Expressions::StmtExpr) -> *Expr {
        var *held?    = self._held_body
        var *yielded? = self._yielded
        self._held_body = &null
        if self.lowered_block(n) {
            self._held_body = n->body
        } else if !is_null_addr(n->body) && n->body->body.size() > 0 {
            self._yielded = n->body->body[n->body->body.size() - 1]
        }

        var *out = ASTWriter<SequenceLowering>::transform_stmt_expr(self, n)
        self._held_body = held
        self._yielded   = yielded
        return out
    }

    fn transform_expr(self, e: *Expr?) -> *Expr? {
        var *out? = ASTWriter<SequenceLowering>::transform_expr(self, e)
        self._blocks = self._blocks
            || isa_and_present<Expressions::StmtExpr>(out)
            || self.writes_block(out)
        return out
    }

    /// `e` is written as a block of its own after this pass, so what its
    /// operands make ends inside it: EmitIR's binding forms
    /// (EmitIR::_form_open: a checked division, an operator an instance
    /// decides, a place written through an operator), a variant whose payload
    /// a closure builds, a call made in a closure of its caller
    /// (EmitIR::_adapting_call), a record literal whose form an instance
    /// decides (Speller::dependent_unset) or whose class it does
    /// (Speller::braces_ask: ZstLowering may put a value in a function of its
    /// own), and a list literal built element by element
    /// (ListLiteralLowering::_build).
    pub fn writes_block(self, e: *Expr?) -> bool {
        if e == &null {
            return false
        }

        match e->kind {
            case ExprKind::BinaryOperatorExpr {
                var *n = cast<Expressions::BinaryOperatorExpr>(e)
                var k  = n->op_token.kind
                if n->resolved_op != &null
                    || n->type_cmp_lhs != &null
                    || k == TokenKind::OpAmpAmp
                    || k == TokenKind::OpPipePipe {
                    return false
                }

                return k == TokenKind::OpSlash
                    || k == TokenKind::OpPercent
                    || self._instance_typed(n->lhs)
                    || self._instance_typed(n->rhs)
            } case ExprKind::AssignOperatorExpr {
                var *n = cast<Expressions::AssignOperatorExpr>(e)
                var k  = n->op_token.kind
                if n->resolved_op != &null || n->remake != 0 {
                    return false
                }

                // One lane of a mask is no place a reference binds.
                if k == TokenKind::OpEqual {
                    var *s? = dyn_cast_if_present<Expressions::SubscriptExpr>(
                        self.tu.strip_parens(n->lhs),
                    )

                    var *l? = if (s != &null) => (dyn_cast_if_present<LaneVectorType>(
                                  canon_unqual(s->base->type_),
                              ))
                              else => &null
                    return l != &null && l->is_mask
                }

                // A name that is a local's is updated where it is; any other
                // place is bound first.
                var *ni? = dyn_cast_if_present<NamedIdentExpr>(
                    self.tu.strip_parens(n->lhs),
                )

                var *v? = dyn_cast_if_present<LaneVectorType>(
                    canon_unqual(n->lhs->type_),
                )

                return k == TokenKind::OpSlashEqual
                    || k == TokenKind::OpPercentEqual
                    || ni == &null
                    || ni->resolved_decl == &null
                    || !decl_is_local(unwrap!(ni->resolved_decl))
                    || self._instance_typed(n->lhs)
                    || v != &null && OperatorFacts::lane_update_binds(
                        v->is_mask,
                        OperatorFacts::compound_base(k),
                    )
            } case ExprKind::UnaryOperatorExpr {
                var *n = cast<Expressions::UnaryOperatorExpr>(e)
                var k  = n->op_token.kind
                if n->resolved_op != &null || n->materialize || n->is_mode_marker {
                    return false
                }

                if k == TokenKind::OpPlusPlus || k == TokenKind::OpMinusMinus {
                    return !isa_and_present<NamedIdentExpr>(
                        self.tu.strip_parens(n->operand),
                    )
                }

                return (k == TokenKind::OpMinus || k == TokenKind::OpTilde)
                    && self._instance_typed(n->operand)
            } case ExprKind::NamedInitializerExpr, ExprKind::AnonInitializerExpr {
                return Speller::dependent_unset(e->type_, self.sc->instances)
                    || Speller::braces_ask(e->type_, self.sc->instances)
            } case ExprKind::VariantInitExpr {
                return cast<Expressions::VariantInitExpr>(e)->in_closure()
            } case ExprKind::CallExpr {
                return cast<Expressions::CallExpr>(e)->lane_adapt
            } default {
                return self.sc->built_literals.count(e as usize as u64) != 0
            }
        }
    }

    priv fn _instance_typed(self, e: *Expr?) -> bool {
        return e != &null
            && (e->type_ == &null
                || unwrap!(e->type_)->is_dependent()
                || unwrap!(e->type_)->is_instantiation_dependent())
    }

    fn transform_indexed_for_stmt(self, n: *IndexedForStmt) -> [*Stmt] {
        var *saved? = self._for_init
        self._for_init = n->init
        var *init? = self.transform_stmt_scalar(n->init)
        self._for_init = saved
        n->init        = &null
        var *update? = self._for_update
        if !is_null_addr(n->update) {
            self._for_update = n->update
        }

        var out = ASTWriter<SequenceLowering>::transform_indexed_for_stmt(
            self,
            n,
        )

        self._for_update = update

        n->init = init
        return out
    }

    /// # temporaries that live to the end of their statement

    /// A local declared here can take flagged union storage. Not in an
    /// `eval` or constexpr function, which has no placement. An `async`
    /// one can: a frame destroyed while it waits runs the hooks of the
    /// storage in scope, and each reads its flag. A block in a global's
    /// initializer is the body of a function the backend calls.
    priv fn _union_ok(self) -> bool {
        var *f? = self._fn
        return !self._no_union
            && (if (f == &null) => (self._in_global) else => !f->is_eval() && !f->is_constexpr())
    }

    /// `d` was minted by a lowering; with `operand`, to hold an operand it
    /// binds ahead of its node.
    priv fn _minted(self, d: *VariableDecl, operand: bool) -> bool {
        var nm = decl_name(d, self.ctx)
        return if (operand) => (LowerTargets::holds_operand(nm))
               else => nm.starts_with(LowerTargets::reserved_prefix())
    }

    /// `d` holds an operand a lowering reads twice: the nullable of a `??` or
    /// a `?.`, the generator a step is made on.
    priv fn _minted_twice(self, d: *VariableDecl) -> bool {
        var nm = decl_name(d, self.ctx)
        var p  = LowerTargets::reserved_prefix()
        return nm.starts_with(f"{p}coal") || nm.starts_with(f"{p}safe") || nm.starts_with(f"{p}g")
    }

    /// Nothing sees the end of `e`, the value of an f-string's hole that the
    /// text is a copy of: a `string`, or what an instance prints a hole
    /// from (CallExpr::fmt_dyn), which is a `string`, a builtin or a
    /// reference to the hole's own value.
    pub fn plain_text(self, e: *Expr?) -> bool {
        var *c? = dyn_cast_if_present<Expressions::CallExpr>(e)
        return e != &null && self.tu.is_string(e->type_) || c != &null && c->fmt_dyn
    }

    /// `n` is the block an f-string is built in (FStringLowering).
    pub fn builds_text(self, n: *Expressions::StmtExpr) -> bool {
        for var i: usize = 0; i < n->body->body.size(); ++i {
            var *ds? = dyn_cast<DeclStmt>(n->body->body[i])
            var *d? = if (ds != &null) => (dyn_cast_if_present<VariableDecl>(
                          ds->decl,
                      ))
                      else => &null
            if d != &null
                && decl_name(unwrap!(d), self.ctx).starts_with(
                    f"{LowerTargets::reserved_prefix()}fmt",
                ) {
                return true
            }
        }

        return false
    }

    /// `n` is a block a lowering wrote: it opens with a local of the
    /// lowering's and declares no other kind, or it is a `void` call and the
    /// unit after it, or the writes of a split assignment. A block from the
    /// source ends the temporaries of its own statements.
    pub fn lowered_block(self, n: *Expressions::StmtExpr) -> bool {
        if n->is_jump || is_null_addr(n->body) || n->body->body.size() == 0 {
            return false
        }

        for var i: usize = 0; i < n->body->body.size(); ++i {
            var *ds? = dyn_cast<DeclStmt>(n->body->body[i])
            var *d? = if (ds != &null) => (dyn_cast_if_present<VariableDecl>(
                          ds->decl,
                      ))
                      else => &null
            if d == &null {
                if ds != &null || i == 0 && !n->unit_after {
                    return false
                }

                continue
            }

            if !self._minted(unwrap!(d), false) {
                return false
            }
        }

        return true
    }

    /// The end of the temporary `e` can be seen: its type has a destructor,
    /// or is one an instance decides. The end of any other class value is
    /// seen only through what still points into it, so it counts when
    /// `read`: the value the statement around `e` leaves can hold an
    /// address. `unsafe p` and an `if` of two places are typed values and are
    /// still those places: holding one would copy it, and a callee that
    /// keeps the address would keep the copy's.
    /// shortcut: a call that stores such an address and leaves a plain
    /// number is not seen; follow the store (ParamEscape) if that matters
    pub fn ends_seen(self, e: *Expr?, read: bool) -> bool {
        if e == &null
            || e->value_category != Expr::ValueCategory::RValue
            || !is_temporary(e, true)
            || e->type_ == &null
            || self.plan.materialized(e) {
            return false
        }

        var *l? = self.plan.array_literal(unwrap!(e))
        if l != &null {
            return self.array_seen(unwrap!(l), read)
        }

        var *c? = canon_unqual(e->type_)
        if c == &null
            || isa<PointerType>(c)
            || isa<FixedArrayType>(c)
            || isa<CXXLValueRefType>(c)
            || isa<CXXRValueRefType>(c)
            || names_cxx_member_type(c)
            || self._unspelled(c) {
            return false
        }

        // a `U?` holds its `U`
        var *inner? = self.tu.nullable_inner(c)
        var *v?     = if (inner != &null) => (canon_unqual(inner)) else => c
        if c->is_dependent() || c->is_instantiation_dependent() {
            // whatever `U` is, a `[U;]` and a `*U?` have no destructor
            return !self.tu.is_slice(v)
                && !isa_and_present<PointerType>(v)
                && self.plan.synth.instance_object(c)
        }

        // a literal's bytes are static
        if isa_and_present<StringLiteralExpr>(self.tu.strip_parens(e)) {
            return false
        }

        if lifecycle_of(self.sc)->drops(c) {
            return true
        }

        // neither a slice nor a range is what a pointer read off it points
        // into
        if !read
            || self.tu.is_slice(v)
            || self.tu.is_lang(v, WellKnownType::Range)
            || self.tu.is_lang(v, WellKnownType::RangeFrom)
            || self.tu.is_lang(v, WellKnownType::RangeTo) {
            return false
        }

        return self.plan.synth.is_class_value(v)
    }

    /// Storage of type `t` has no spelling in the body being written. Nothing
    /// befriends the initializer of a file's variable, which is in no function.
    priv fn _unspelled(self, t: *Type?) -> bool {
        return Speller::names_nested(t, true, self._fn)
    }

    /// The end of the array the literal `l` builds, or the array behind the
    /// slice it is, can be seen: that of one of its elements can, or it is
    /// `read` (ends_seen).
    pub fn array_seen(self, l: *Expressions::ListLiteralExpr, read: bool) -> bool {
        var *c?  = canon_unqual(l->type_)
        var *fa? = dyn_cast_if_present<FixedArrayType>(c)
        var *el? = canon_unqual(
            if (fa != &null) => (fa->element) else => self.tu.container_elem(c),
        )

        if el == &null
            || l->length() == 0
            || l->repeat_extent
            || fa != &null && fa->runtime_extent
            || names_cxx_member_type(el)
            || self._unspelled(el)
            || Expressions::raw_ordered(l) {
            return false
        }

        if read || el->is_dependent() || el->is_instantiation_dependent() {
            return true
        }

        // a literal's bytes are static
        for var i: usize = 0; i < l->elements.size(); ++i {
            if !isa_and_present<StringLiteralExpr>(
                self.tu.strip_parens(l->elements[i]),
            ) {
                return lifecycle_of(self.sc)->drops(el)
            }
        }

        return false
    }

    /// The array behind the slice literal `l` built in storage `out`
    /// declares (slot_of), and the slice over it.
    pub fn slot_behind(self, l: *Expressions::ListLiteralExpr, out: *[*Stmt]) -> *Expr {
        var *arr = Expressions::ListLiteralExpr::create(self.ctx, l->range)
        arr->elements     = l->elements
        arr->repeat_count = l->repeat_count
        arr->repeat_n     = l->repeat_n
        arr->repeat_known = l->repeat_known
        arr->type_ = self.sc->types->array(
            canon_unqual(self.tu.container_elem(canon_unqual(l->type_))),
            l->length() as u64,
        )

        arr->value_category = Expr::ValueCategory::RValue
        return self.plan.synth.array_view_of(self.slot_of(arr, out), l->type_)
    }

    /// `vd` declared on `out` as storage with no object in it, which only
    /// the assignment _build makes fills; the end of the block `out` opens
    /// destroys the object only if that ran.
    priv fn _empty(self, vd: *VariableDecl, out: *[*Stmt]) {
        vd->dtor_mode    = LocalDtor::Flagged
        vd->starts_empty = true
        out->push(DeclStmt::create(self.ctx, vd->range, vd))
        if !self._noted || vd->slot_type == SlotType::Instance {
            return
        }

        var *pt? = self.sc->types->pointer(vd->type_, true)
        self._note = self.plan.synth.local(
            vd->range,
            "heldp",
            pt,
            self._null_of(vd->range, pt),
        )

        out->push(DeclStmt::create(self.ctx, vd->range, unwrap!(self._note)))
    }

    /// The null pointer of the pointer type `pt`.
    priv fn _null_of(self, at: SourceRange, pt: *Type?) -> *Expr {
        var *z = NullLiteralExpr::create(self.ctx, at, true)
        z->type_          = pt
        z->value_category = Expr::ValueCategory::RValue
        return z
    }

    /// `vd = e`, a construction in place where `vd` starts empty; noted,
    /// `p = &(vd = e)`.
    priv fn _build(self, vd: *VariableDecl, e: *Expr) -> *Expr {
        var *asg = Expressions::AssignOperatorExpr::create(
            self.ctx,
            e->range,
            self.plan.synth.use_of(vd, e->range, Expr::ValueCategory::LValue),
            e,
            self.plan.synth.punct(e->range, TokenKind::OpEqual),
        )

        asg->type_          = vd->type_
        asg->value_category = Expr::ValueCategory::LValue
        if vd->starts_empty {
            asg->remake = Expressions::REMAKE_DEAD
        }

        if !self._noted || vd->slot_type == SlotType::Instance {
            return asg
        }

        var *p = unwrap!(self._note)
        var *note = Expressions::AssignOperatorExpr::create(
            self.ctx,
            e->range,
            self.plan.synth.use_of(p, e->range, Expr::ValueCategory::LValue),
            self.plan.synth.addr_of(asg),
            self.plan.synth.punct(e->range, TokenKind::OpEqual),
        )

        note->type_          = p->type_
        note->value_category = Expr::ValueCategory::LValue
        return note
    }

    /// The temporary `e` built in storage `out` declares: the
    /// construction stands where `e` did and reads as the object, so what
    /// `e` itself borrows still lives to the end of the expression around it.
    pub fn slot_of(self, e: *Expr, out: *[*Stmt]) -> *Expr {
        var *vd = self.plan.synth.local(
            e->range,
            "held",
            canon_unqual(e->type_),
            &null,
        )

        vd->slot_type = self._slot_type(e, false)
        self._empty(vd, out)
        var *made = self._build(vd, e)
        return if (self._noted && vd->slot_type != SlotType::Instance) => (self.plan.synth.deref(
                   e->range,
                   made,
                   vd->type_,
               ))
               else => made
    }

    /// What the storage of `e`, or a lambda that returns it, does where an
    /// instance gives `e` another type than its own. The storage can keep that
    /// type where a member of a specialization or an overload is known to give
    /// it (SeqTypeScan), and where only what fills it reads it, not a name
    /// (`named`). Every other value that is written with a type of its own is
    /// compared: what the scan does not know, a specialization in C++ say, is
    /// an error at the instance and never a value cut to the body's type
    priv fn _slot_type(self, e: *Expr, named: bool) -> SlotType {
        // `Box<T>::make()` has no part whose type depends on `T`, so the body is
        // asked. An initializer outside a function can be a generic record's
        if is_null_addr(self.sc->instances)
            || self._fn != &null && !fn_body_is_template(self._fn)
            || isa_and_present<FunctionPointerType>(canon_unqual(e->type_))
            || !self._own_text(e) {
            return SlotType::Body
        }

        var scan = SeqTypeScan(self.sc)
        if scan.gives_self(e) {
            return SlotType::Body
        }

        scan.dyn()->dispatch_expr(e)
        return if (scan.found && !named) => (SlotType::Instance) else => SlotType::Same
    }

    /// `e` as EmitIR writes it has the type its instance gives it: a call, a
    /// member, or a block or an `if` whose value is one. A literal has none,
    /// C++ gives an operator on a `u8` an `int`, and a `T` on its way into a
    /// `T?` is written as the `T`: the storage converts those. A kind in doubt
    /// is one with a type of its own, because a wrong `true` is an error at
    /// compile time and a wrong `false` can cut a value with no message
    priv fn _own_text(self, e: *Expr?) -> bool {
        var *x? = strip_unsafe(e)
        if x == &null {
            return false
        }

        var *t? = canon_unqual(peel_ref(x->type_))
        match x->kind {
            case ExprKind::IntegerLiteralExpr,   ExprKind::FloatingLiteralExpr,
                 ExprKind::StringLiteralExpr,    ExprKind::CharacterLiteralExpr,
                 ExprKind::BooleanLiteralExpr,   ExprKind::NullLiteralExpr,
                 ExprKind::ListLiteralExpr,      ExprKind::TupleLiteralExpr,
                 ExprKind::SetLiteralExpr,       ExprKind::MapLiteralExpr,
                 ExprKind::NamedInitializerExpr, ExprKind::AnonInitializerExpr,
                 ExprKind::InitListExpr,         ExprKind::VariantInitExpr,
                 ExprKind::RangeExpr,            ExprKind::ClosureExpr,
                 ExprKind::BinaryOperatorExpr,   ExprKind::ImplicitBoundaryCastExpr {
                return false
            } case ExprKind::UnaryOperatorExpr {
                var *u = cast<Expressions::UnaryOperatorExpr>(x)
                return self.tu.nullable_inner(t) == &null
                    && u->is_prefix()
                    && (u->op_token.kind == TokenKind::OpStar
                        || u->op_token.kind == TokenKind::OpAmp)
            } case ExprKind::TypeCastExpr {
                var *to = cast<Expressions::TypeCastExpr>(x)
                return (to->instance_move
                    || !is_null_addr(to->target)
                        && isa_and_present<CXXRValueRefType>(
                            to->target->canonical,
                        ))
                    && self._own_arm(to->operand, t)
            } case ExprKind::StmtExpr {
                var *last? = dyn_cast_if_present<ExpressionStmt>(
                    LowerSynth::tail_stmt(cast<Expressions::StmtExpr>(x)),
                )

                return last != &null && self._own_arm(last->expr, t)
            } case ExprKind::IfExpr {
                var *c = cast<Expressions::IfExpr>(x)
                for var i: usize = 0; i <= c->arm_count(); ++i {
                    if !self._own_arm(c->arm(i), t) {
                        return false
                    }
                }

                return c->field_of == &null
            } case ExprKind::NamedIdentExpr, ExprKind::AssignOperatorExpr {
                // the node of a name that goes into a `T?` has that type, and its
                // text is the `T`. The conversion cuts nothing: a name has the type
                // that the body gives it at every instance
                return self.tu.nullable_inner(t) == &null
            } case ExprKind::ChainExpr,         ExprKind::CallExpr,     ExprKind::SubscriptExpr,
                   ExprKind::TryCatchExpr,      ExprKind::MatchExpr,    ExprKind::AwaitExpr,
                   ExprKind::SpawnExpr,         ExprKind::ThreadExpr,   ExprKind::ConstraintExpr,
                   ExprKind::SizeOfExpr,        ExprKind::AlignOfExpr,  ExprKind::TypeOfExpr,
                   ExprKind::EvalExpr,          ExprKind::UnsafeExpr,   ExprKind::DeleteExpr,
                   ExprKind::PackExpansionExpr, ExprKind::ParenExpr,    ExprKind::VerbatimExpr,
                   ExprKind::NamedArgExpr,      ExprKind::UnwrapExpr,   ExprKind::DefinedExpr,
                   ExprKind::AttributedExpr,    ExprKind::PanicOpExpr,  ExprKind::TypeTraitExpr,
                   ExprKind::CxxNewExpr,        ExprKind::OffsetOfExpr, ExprKind::RecoveryExpr,
                   ExprKind::ExprKindCount {
                return true
            }
        }
    }

    /// _own_text of `e`, the value of a block or of an arm, where the whole has
    /// the type `t`. An arm that does not return gives none, and a move that
    /// the instance decides can have none written down
    priv fn _own_arm(self, e: *Expr?, t: *Type?) -> bool {
        var *a? = if (e != &null) => (canon_unqual(peel_ref(e->type_))) else => &null
        var *b? = dyn_cast_if_present<BuiltinType>(a)
        return b != &null && b->builtin == BuiltinKind::Never
            || (a == &null || a == t) && self._own_text(e)
    }

    /// `s` declares, in a block inside a statement, a local that holds an
    /// operand's temporary: null when it does not. With `out`, the local is
    /// declared there and what stands in place of `s` builds it. `read` as
    /// for ends_seen, of the block's value.
    pub fn held_local(self, s: *DeclStmt, out: *[*Stmt]?, read: bool) -> *Stmt? {
        var *d? = dyn_cast_if_present<VariableDecl>(s->decl)
        // a value built field by field is a Cleanup local's from the start
        // (LowerSynth::init_local)
        if d == &null
            || d->dtor_mode != LocalDtor::Scope && !Expressions::raw_ordered(d->init)
            || d->place_ref
            || d->snap_inst
            || d->handed_on
            || !self.ends_seen(d->init, read)
            || !self._minted(unwrap!(d), true) && !self._minted_twice(unwrap!(d)) {
            return &null
        }

        if out == &null {
            return s
        }

        var *v = unwrap!(d)
        var *e = unwrap!(v->init)
        v->init      = &null
        v->auto_copy = false
        v->type_     = canon_unqual(e->type_)
        v->slot_type = self._slot_type(e, true)
        self._empty(v, unwrap!(out))
        return ExpressionStmt::create(self.ctx, s->range, self._build(v, e))
    }

    /// `s`, pushed on `out`, with the temporaries that would end with a
    /// block inside it held to its own end: the storage of what any of its
    /// expressions makes stands ahead of it, in a block around both
    /// (StmtParts). Only these are held another way:
    ///
    ///   - a declaration, which that block would hide: its value is a block
    ///     (_whole), or the storage ends by hand after it (_hold_decl);
    ///   - a condition, whose temporaries end before the branch it takes,
    ///     each time it is tested, and the step of a `for`;
    ///   - the value of a block from the source, which has to stay its last
    ///     statement;
    ///   - a yielded value, which is read while the generator is suspended,
    ///     so nothing it needs can end with a block of its own;
    ///   - a base initializer, which runs ahead of every statement;
    ///   - what an arm of a `try` puts into its slot, which is read after the
    ///     arm: the expression around the `try` holds it (StmtTemps::_puts).
    ///
    /// What is evaluated at compile time makes no temporary to hold.
    priv fn _keep_temps(self, s: *Stmt, out: *[*Stmt]) {
        if !self._union_ok() {
            out->push(s)
            return
        }

        var held: [*Stmt]
        match s->kind {
            case StmtKind::DeclStmt {
                var *d? = dyn_cast_if_present<VariableDecl>(
                    cast<DeclStmt>(s)->decl,
                )

                if d != &null && !d->is_eval() {
                    if d->place_ref {
                        self._hold(s, out)
                    } else if self._unyielded(d->init) {
                        self._hold_decl(unwrap!(d), s, out)
                        return
                    } else {
                        d->init = self._whole(d->init)
                    }
                }
            } case StmtKind::ExpressionStmt {
                var *x     = cast<ExpressionStmt>(s)
                var *base? = base_init_stmt(x)
                if base != &null {
                    self._base_args(unwrap!(base))
                } else if s == self._yielded {
                    x->expr = unwrap!(self._whole(x->expr))
                } else if self.slot_put(x->expr) == &null {
                    x->expr = self.held_ahead(x->expr, &held)
                }
            } case StmtKind::ConditionalStmt {
                var *c = cast<ConditionalStmt>(s)
                if !c->is_eval {
                    c->cond = unwrap!(self._whole(c->cond))
                }
            } case StmtKind::WhileLoopStmt {
                var *w = cast<WhileLoopStmt>(s)
                w->cond = unwrap!(self._whole(w->cond))
            } case StmtKind::IndexedForStmt {
                var *f = cast<IndexedForStmt>(s)
                if !f->is_eval {
                    if !is_null_addr(f->cond) {
                        f->cond = unwrap!(self._whole(f->cond))
                    }

                    if !is_null_addr(f->update) {
                        f->update = unwrap!(self._whole(f->update, true))
                    }
                }
            } case StmtKind::SwitchDispatchStmt {
                var *d = cast<SwitchDispatchStmt>(s)
                d->value = unwrap!(self._whole(d->value))
            } case StmtKind::YieldStmt {
                var *y = cast<YieldStmt>(s)
                y->value = self._held_in(y->value, &held)
            } case StmtKind::RangedForStmt {
                var *r = cast<RangedForStmt>(s)
                if !r->is_eval && r->iter_kind != IterKind::Pack {
                    StmtParts(&self, &held).run(s)
                }
            } case StmtKind::StaticAssertStmt { }
            default { StmtParts(&self, &held).run(s) }
        }

        if held.size() == 0 {
            out->push(s)
            return
        }

        held.push(s)
        out->push(self.plan.synth.block(s->range, held))
    }

    /// `e`, the whole of an expression of a statement, with its temporaries
    /// in storage `out` declares, for the block around the statement. Those
    /// of a lowering's block that is all of `e` end with that block, unless
    /// the statement reads (`read`) what the block leaves and that can point
    /// into them.
    pub fn held_ahead(self, e: *Expr, out: *[*Stmt], read: bool = false) -> *Expr {
        var *se? = dyn_cast_if_present<Expressions::StmtExpr>(
            self.tu.strip_parens(e),
        )

        if se == &null || read && self.plan.holds_address(se->type_) {
            return self._held_in(e, out)
        }

        if self.lowered_block(unwrap!(se)) {
            self._hold_block(unwrap!(se))
        }

        return e
    }

    /// No block can yield `e`: a braced list has no type of its own, the
    /// array a slice literal views ends with the block, an array is no
    /// block's value, a place whose type has no copy cannot leave one, and
    /// a value built field by field is built where it is kept.
    priv fn _unyielded(self, e: *Expr?) -> bool {
        var *x? = self.tu.strip_parens(e)
        if x == &null {
            return false
        }

        if isa<Expressions::AnonInitializerExpr>(x)
            || isa<Expressions::InitListExpr>(x)
            || Expressions::raw_ordered(x) {
            return true
        }

        if isa<Expressions::ListLiteralExpr>(x)
            && (x->type_ == &null || self.tu.is_slice(x->type_)) {
            return true
        }

        if x->type_ != &null && isa_and_present<FixedArrayType>(canon_unqual(x->type_)) {
            return true
        }

        return x->is_lvalue()
            && (x->type_ == &null
                || unwrap!(x->type_)->is_dependent()
                || cannot_copy(self.sc, x->type_))
    }

    /// `s`, the declaration of `d` with a value no block can yield, pushed
    /// on `out`: the storage of its temporaries goes ahead of it, and each
    /// ends after it, the last made first.
    ///
    ///   var a: [i32; 2] = [g(D(1)) / n(2), g(D(2))]
    /// ->
    ///   <empty D> x; var p = null; <empty D> y; var q = null
    ///   var a: [i32; 2] = [g(*(p = &(x = D(1)))) / n(2), g(*(q = &(y = D(2))))]
    ///   if q != null { y.finally() }
    ///   if p != null { x.finally() }
    ///
    /// The pointer is what tells a temporary under an arm that did not run,
    /// or in a static's initializer on a later pass: `finally()` ends the
    /// object without a look at the storage's flag. An exit in the middle of
    /// the initializer leaves them to the storage. Storage that an instance
    /// types has no pointer: its end reads the flag (SlotType::Instance)
    priv fn _hold_decl(self, d: *VariableDecl, s: *Stmt, out: *[*Stmt]) {
        var held: [*Stmt]
        self._noted = true
        d->init     = self._held_in(unwrap!(d->init), &held)
        self._noted = false
        for var i: usize = 0; i < held.size(); ++i {
            out->push(held[i])
        }

        out->push(s)
        var i = held.size()
        while i > 0 {
            var *p = cast<VariableDecl>(cast<DeclStmt>(held[i - 1])->decl)
            if p->slot_type == SlotType::Instance {
                out->push(
                    ExpressionStmt::create(
                        self.ctx,
                        s->range,
                        self.plan.synth.end_of(p, s->range),
                    ),
                )

                i -= 1
                continue
            }

            var *x = cast<VariableDecl>(cast<DeclStmt>(held[i - 2])->decl)
            i -= 2
            var *made = self.plan.synth.bool_binary(
                s->range,
                self.plan.synth.use_of(p, s->range, Expr::ValueCategory::LValue),
                self._null_of(s->range, p->type_),
                TokenKind::OpExclaimEqual,
            )

            var end: [*Stmt]
            end.push(
                ExpressionStmt::create(
                    self.ctx,
                    s->range,
                    self.plan.synth.end_of(x, s->range),
                ),
            )

            out->push(
                ConditionalStmt::create(
                    self.ctx,
                    s->range,
                    made,
                    self.plan.synth.block(s->range, end),
                    &null,
                ),
            )
        }
    }

    /// The arguments of the base initializer `n`. The base is built ahead of
    /// every statement of the constructor, so what they hold is storage of
    /// the initializer itself (_outlived).
    priv fn _base_args(self, n: *Expressions::CallExpr) {
        for var i: usize = 0; i < n->args.size(); ++i {
            var **slot = n->args.get(i)
            if !is_null_addr(*slot) {
                *slot = self._outlived(*slot)
            }
        }
    }

    /// `e`, a part of an expression no statement can stand ahead of, with
    /// the temporaries a block inside it would end held in storage that ends
    /// with the whole expression (StmtExpr::outlives):
    ///
    ///   Base::Base(self, view(D(1).all(), n(2)))
    /// ->
    ///   Base::Base(self, ({ <empty D> x; view((x = D(1)).all(), n(2)); }))
    ///
    /// where `x` ends once the base is built. A list stays the list it is
    /// written as, each of its parts held the same way. The block is a
    /// lambda (EmitIR::_outliving), so no `return` may be in it:
    /// BaseInitCheck refuses each one.
    priv fn _outlived(self, e: *Expr) -> *Expr {
        var *x = unwrap!(self.tu.strip_parens(e))
        if self._each_part(x, true) || !x->is_lvalue() && self._unyielded(x) {
            return e
        }

        var look = StmtTemps(&self, &null)
        look.transform_expr(e)
        if !look.found || e->type_ == &null {
            return e
        }

        var out: [*Stmt]
        var *r           = self._held_in(e, &out)
        var lb           = self.list_builder<*Stmt>()
        for var i: usize = 0; i < out.size(); ++i {
            lb.push(out[i])
        }

        if r->is_lvalue() {
            var *d = self._close_lvalue(r, &lb, false)
            cast<Expressions::StmtExpr>(
                cast<Expressions::UnaryOperatorExpr>(d)->operand,
            )->outlives = true

            return d
        }

        lb.push(ExpressionStmt::create(self.ctx, r->range, r))
        var *se = self.plan.synth.stmt_expr(r, &lb, self.tu.as_value(r->type_))
        var *of = cast<Expressions::StmtExpr>(se)
        of->outlives = true
        // a name keeps `-> T`: C++ moves a local out of a lambda whose result is
        // deduced in a template, and builds it in place for a written one
        var how = self._slot_type(r, false)
        if how == SlotType::Instance || !isa_and_present<NamedIdentExpr>(self.tu.strip_parens(r)) {
            of->value_type = how
        }

        return se
    }

    /// `e`, the whole of an expression a statement evaluates (its value
    /// unused when `as_stmt`), with every temporary a block inside it would
    /// end built in storage of the outermost block instead:
    ///
    ///   h(({ i32 a = g(D(1)); a + g(D(2)); }))
    /// ->
    ///   ({ <empty D> x; <empty D> y; h(({ i32 a = g(x = D(1)); a + g(y = D(2)); })); })
    ///
    /// Storage is declared in the order the temporaries are made, so they are
    /// destroyed last made first, and each only if it was made: an arm not
    /// taken and an exit in the middle leave it empty. A temporary no block
    /// ends early is C++'s own, unless one beside it is held: then all are,
    /// which keeps the order among them.
    /// shortcut: each held temporary has a flag, even one that is always
    /// made; give those plain storage if the test ever shows in a profile
    priv fn _whole(self, e: *Expr?, as_stmt: bool = false) -> *Expr? {
        var *x? = self.tu.strip_parens(e)
        if x == &null {
            return e
        }

        var *se? = dyn_cast<Expressions::StmtExpr>(x)
        if se == &null {
            if self._each_part(unwrap!(x), false) || !as_stmt && self._unyielded(x) {
                return e
            }

            var out: [*Stmt]
            var *r           = self._held_in(unwrap!(e), &out)
            if out.size() == 0 {
                return e
            }

            var lb = self.list_builder<*Stmt>()
            for var i: usize = 0; i < out.size(); ++i {
                lb.push(out[i])
            }

            if as_stmt && r->is_lvalue() {
                return self._close_lvalue(r, &lb, true)
            }

            lb.push(ExpressionStmt::create(self.ctx, r->range, r))
            return self.plan.synth.stmt_expr(r, &lb, self.tu.as_value(r->type_))
        }

        if self.lowered_block(unwrap!(se)) {
            self._hold_block(unwrap!(se))
        }

        return e
    }

    /// The temporaries of `se`, a lowering's block, end with the block: its
    /// own locals live as long as storage declared in it, each ahead of the
    /// statement that fills it. A jump inside the block may not pass a
    /// declaration, so there the storage comes first.
    priv fn _hold_block(self, se: *Expressions::StmtExpr) {
        var *body = se->body
        var nb    = body->body.size()
        var jumps = false
        for var i: usize = 0; i < nb; ++i {
            jumps = jumps
                || isa<LabelIntrinsicStmt>(body->body[i])
                || isa<SwitchDispatchStmt>(body->body[i])
        }

        var first: [*Stmt]
        var rest:  [*Stmt]
        var added          = false
        for var i: usize = 0; i < nb; ++i {
            var out: [*Stmt]
            var *s           = body->body[i]
            var *last? = if (i + 1 == nb) => (dyn_cast<ExpressionStmt>(s)) else => &null
            if last != &null {
                last->expr = self._held_in(last->expr, &out)
            } else {
                self._hold(s, &out)
            }

            for var k: usize = 0; k < out.size(); ++k {
                if jumps {
                    first.push(out[k])
                } else {
                    rest.push(out[k])
                }

                added = true
            }

            rest.push(s)
        }

        if added {
            var lb = self.list_builder<*Stmt>()
            for var i: usize = 0; i < first.size(); ++i {
                lb.push(first[i])
            }

            for var i: usize = 0; i < rest.size(); ++i {
                lb.push(rest[i])
            }

            lb.freeze_into(&body->body)
        }
    }

    /// `e` with its temporaries held in storage `out` declares, when a
    /// block inside it would end one early.
    priv fn _held_in(self, e: *Expr, out: *[*Stmt]) -> *Expr {
        var look = StmtTemps(&self, &null)
        look.transform_expr(e)
        if !look.found {
            return e
        }

        var w = StmtTemps(&self, out)
        w.inner = 1
        return unwrap!(w.transform_expr(e))
    }

    /// `x` is a list, or a value built field by field, that no block can
    /// yield (_unyielded): each of its parts is held to its own end (_part),
    /// or to the end of the expression around `x` when `outlived`. False for
    /// any other expression.
    /// shortcut: held to its own end, a part's temporaries end before the
    /// next part runs; that is only the list a block from the source yields
    priv fn _each_part(self, x: *Expr, outlived: bool) -> bool {
        if !self._unyielded(x) {
            return false
        }

        var *l? = dyn_cast<Expressions::ListLiteralExpr>(x)
        if l != &null {
            for var i: usize = 0; i < l->elements.size(); ++i {
                var **slot = l->elements.get(i)
                if !is_null_addr(*slot) {
                    *slot = if (outlived) => (self._outlived(*slot))
                            else => unwrap!(self._part(*slot))
                }
            }

            return true
        }

        var fields: FrozenList<Expressions::InitField>
        if isa<Expressions::AnonInitializerExpr>(x) {
            fields = cast<Expressions::AnonInitializerExpr>(x)->fields
        } else if isa<Expressions::NamedInitializerExpr>(x) {
            fields = cast<Expressions::NamedInitializerExpr>(x)->fields
        } else {
            return false
        }

        for var i: usize = 0; i < fields.size(); ++i {
            var *f = fields.get(i)
            if f->value != &null {
                f->value = if (outlived) => (self._outlived(unwrap!(f->value)))
                           else => self._part(f->value)
            }
        }

        return true
    }

    /// `e`, one part of a list that is written with no block around it. The
    /// list is the whole initializer, so what `e` leaves is stored, and
    /// nothing after it in the statement reads through it.
    priv fn _part(self, e: *Expr?) -> *Expr? {
        if e == &null || e->type_ == &null && !self._unyielded(e) {
            return e
        }

        return self._whole(e)
    }

    fn transform_expression_stmt(self, n: *ExpressionStmt) -> [*Stmt] {
        var *saved? = self._stmt_top
        self._stmt_top = n->expr
        var out = ASTWriter<SequenceLowering>::transform_expression_stmt(
            self,
            n,
        )

        self._stmt_top = saved
        return out
    }

    /// A `for` header's hidden local (VariableDecl::header_scope): every
    /// temporary of its initializer lives until the loop ends. C++ ends one
    /// with the declaration, so each is bound to a local of the loop's
    /// block, ahead of the declaration: the receiver of a call, an argument
    /// to a `const` or reference parameter, and every local this pass bound
    /// inside a block of its own, which would end at that block's `}`. A
    /// generator handed any of them by reference reads it on every step.
    fn transform_decl_stmt(self, n: *DeclStmt) -> [*Stmt] {
        var *rv? = dyn_cast_if_present<VariableDecl>(n->decl)
        var mark = self._raw_ok.size()
        if rv != &null && self._raw_local(rv) {
            self._raw_chain(rv->init, rv->type_)
        }

        var in_header = self._in_header
        self._in_header = in_header || rv != &null && rv->header_scope
        var out = ASTWriter<SequenceLowering>::transform_decl_stmt(self, n)
        self._in_header = in_header
        while self._raw_ok.size() > mark {
            self._raw_ok.pop()
        }

        // Built in the order written, the local's storage starts with no
        // object in it: union storage, which the declaration's own hook
        // ends once every field is built.
        if rv != &null && Expressions::raw_ordered(rv->init) && rv->dtor_mode == LocalDtor::Scope {
            rv->dtor_mode = LocalDtor::Cleanup
        }

        var *vd? = dyn_cast<VariableDecl>(n->decl)
        if out.size() != 1 || vd == &null || !vd->header_scope || vd->init == &null {
            return out
        }

        var lifted: [*Stmt]
        self._in_hole = self._minted(vd, true) && self._union_ok()
        vd->init      = self._lift_header(vd->init, &lifted)
        self._in_hole = false
        if lifted.size() == 0 {
            return out
        }

        lifted.push(n)
        return lifted
    }

    /// A namespace-scope variable's initializer can be built field by
    /// field too, in storage of the variable's own that EmitIR::_global_var
    /// declares and binds the variable to (_raw_global): it goes onto
    /// _raw_ok, and through it each field value that is an initializer.
    /// A local's declaration comes here as well, with _raw_global false.
    fn transform_variable_decl(self, n: *VariableDecl) -> [*Decl] {
        var mark = self._raw_ok.size()
        if self._raw_global(n) {
            self._raw_chain(n->init, n->type_)
        }

        var saved = self._no_union
        self._no_union = saved || n->is_eval()
        var global    = self._file_var(n)
        var in_global = self._in_global
        self._in_global = in_global || global
        var out = ASTWriter<SequenceLowering>::transform_variable_decl(self, n)
        while self._raw_ok.size() > mark {
            self._raw_ok.pop()
        }

        if !n->place_ref && !n->header_scope {
            n->init = self._copied(n->init)
        }

        if global && self._union_ok() && n->init != &null {
            // no statement stands ahead of a file's variable, and no block
            // yields a list
            var *x = unwrap!(self.tu.strip_parens(n->init))
            if !self._each_part(x, true) {
                n->init = self._whole(n->init)
            }
        }

        self._no_union  = saved
        self._in_global = in_global
        return out
    }

    /// `v` is a variable with an initializer, declared at file or module
    /// scope (a `var`, `const` or `static`) outside every function.
    priv fn _file_var(self, v: *VariableDecl) -> bool {
        if self._fn != &null || v->init == &null || v->is_poisoned() {
            return false
        }

        // a local has no semantic_dc, a closure's in a global's
        // initializer included: only a file's or module's own variable
        var *dc? = v->semantic_dc
        return dc != &null
            && (dc->dc_kind == DeclContextKind::TranslationUnit
                || dc->dc_kind == DeclContextKind::Module)
    }

    /// `v`, a _file_var, can start as storage with no object in it: its
    /// object is built in that storage by a function the backend runs as the
    /// variable's dynamic initialization, and `v` is a reference bound to
    /// it. Not an `eval` constant (a compile-time value, which no run-time
    /// build can make), a `thread` variable (each thread's object is made
    /// where that thread first reaches it), an
    /// array (its declarator has no reference form both its `extern` and
    /// its definition spell), one with an attribute (`@align` and the rest
    /// describe the object the name declares), nor one whose type names a
    /// C++ class's member type, which EmitIR spells `auto`.
    priv fn _raw_global(self, v: *VariableDecl) -> bool {
        if !self._file_var(v) {
            return false
        }

        if v->is_thread || v->storage == StorageClass::Eval || v->has_attribute() {
            return false
        }

        if v->type_ == &null || unwrap!(v->type_)->canonical == &null {
            return false
        }

        var *c? = canon_unqual(unwrap!(v->type_)->canonical)
        if c == &null || c->kind == TypeKind::FixedArrayType {
            return false
        }

        return !names_cxx_member_type(v->type_)
    }

    /// The function being lowered can build a value field by field in a
    /// local's storage: a constant evaluation cannot (it has no placement),
    /// and a constructor's local may be carried in a slot instead.
    priv fn _raw_body(self) -> bool {
        var *f? = self._fn
        if f == &null {
            return false
        }

        return !f->is_eval() && !f->is_constexpr() && !decl_is_ctor(f, self.ctx)
    }

    /// The local `v` can start as storage with no object in it, for its
    /// initializer to be built into field by field: it takes union
    /// storage, in a body that can build in place. An array takes it too
    /// (its elements are built one by one), and so does a C-style `for`'s
    /// variable, which EmitIR::_for declares ahead of its loop.
    priv fn _raw_local(self, v: *VariableDecl) -> bool {
        if !self._raw_body() || v->init == &null {
            return false
        }

        return disarm_storage_refusal(v, true).size() == 0
    }

    /// The arguments of `n` that are borrowed temporaries: an initializer
    /// passed to a `const` or reference parameter, or the receiver an
    /// extension call takes by address (`__kairo_tmp(T { .. })`). Each is
    /// on _raw_ok while `n` is written (_raw_borrowed).
    priv fn _raw_borrowed_args(self, n: *Expressions::CallExpr) {
        if !self._raw_body() || n->is_poisoned() {
            return
        }

        var lrefs = self.lref_params(n, self.member_recv(n) != &null, true)
        for var i: usize = 0; i < n->args.size(); ++i {
            var *x? = self.tu.strip_parens(n->args[i])
            var *u? = dyn_cast_if_present<Expressions::UnaryOperatorExpr>(x)
            if u != &null && u->materialize {
                self._raw_borrowed(u->operand)
            } else if i < lrefs.size() && lrefs[i] != 0 {
                self._raw_borrowed(x)
            }
        }
    }

    /// `e`, a temporary only borrowed where it is used (a `const`
    /// argument, a receiver, the record a field is read from), onto
    /// _raw_ok when it is a record's initializer: it may be built in the
    /// order written, in storage declared ahead of its statement, and held
    /// to the end of the full-expression as any temporary is
    /// (EmitIR::_raw_temps).
    priv fn _raw_borrowed(self, e: *Expr?) {
        var *x? = self.tu.strip_parens(e)
        if x == &null || !self._raw_body() || self._in_header {
            return
        }

        if isa<Expressions::NamedInitializerExpr>(x) || isa<Expressions::AnonInitializerExpr>(x) {
            self._raw_chain(x, x->type_)
        }
    }

    /// Marks `n` as built in the order written, and its function as
    /// holding one (FunctionDecl::raw_temps, which EmitIR reads to look
    /// for borrowed temporaries).
    priv fn _set_raw(self, n: *Expr) {
        Expressions::set_raw_order(n)
        if self._fn != &null {
            unwrap!(self._fn)->raw_temps = true
        }
    }

    /// The record the initializer `e` builds, when it can be built field
    /// by field: a struct or class declared in Kairo, of a known type,
    /// with no base and every array field of a known length. A base has
    /// no field to build it by, a variant's payload is its enum's to
    /// place, and an imported record's field defaults are C++'s own, which
    /// only its own initialization runs.
    priv fn _raw_record(self, e: *Expr) -> *Decl? {
        if e->type_ == &null
            || unwrap!(e->type_)->is_dependent()
            || unwrap!(e->type_)->is_instantiation_dependent()
            || Expressions::variant_decl_of(e) != &null {
            return &null
        }

        var *rt? = dyn_cast_if_present<RecordType>(canon_unqual(e->type_))
        if rt == &null || rt->decl == &null {
            return &null
        }

        var *layout? = Speller::checked_layout(unwrap!(rt), self.sc->instances)
        if !isa_and_present<ClassDecl>(layout) && !isa_and_present<StructDecl>(layout) {
            return &null
        }

        if decl_bases(layout).size() > 0 || decl_is_imported(layout) {
            return &null
        }

        // An array field sized by a value parameter has no element count
        // to build its default by.
        var declared = decl_fields(layout)
        for var i: usize = 0; i < declared.size(); ++i {
            var fd: *FieldDecl? = declared[i]
            if fd != &null && fd->type_ != &null && Speller::param_extent(
                canon_unqual(unwrap!(fd->type_)->canonical),
            ) {
                return &null
            }
        }

        return layout
    }

    /// `e`, the value kept in a slot of declared type `slot` (the local,
    /// a field, an array's element), onto _raw_ok when it is a record's
    /// initializer of that very type, and through it every field value
    /// and array element that is one. A value of another type converts on
    /// its way into the slot (to a nullable, say), so it is a value of its
    /// own, built whole.
    priv fn _raw_chain(self, e: *Expr?, slot: *Type?) {
        if e == &null || e->is_poisoned() || !self._slot_type(slot, e->type_) {
            return
        }

        if unwrap!(e->type_)->is_dependent() || unwrap!(e->type_)->is_instantiation_dependent() {
            return
        }

        if isa<Expressions::ListLiteralExpr>(e) {
            var *a? = dyn_cast_if_present<FixedArrayType>(
                canon_unqual(e->type_),
            )

            if a == &null {
                return
            }

            var *l = cast<Expressions::ListLiteralExpr>(e)
            for var i: usize = 0; i < l->elements.size(); ++i {
                self._raw_chain(l->elements[i], a->element)
            }

            return
        }

        var named = isa<Expressions::NamedInitializerExpr>(e)
        if !named && !isa<Expressions::AnonInitializerExpr>(e) {
            return
        }

        var *layout? = self._raw_record(e)
        if layout == &null {
            return
        }

        self._raw_ok.push(e)
        var fields = if (named) => (cast<Expressions::NamedInitializerExpr>(e)->fields)
                     else => cast<Expressions::AnonInitializerExpr>(e)->fields
        var at: [usize]
        if !self.plan.synth.declared_positions(e, fields, &at) {
            return
        }

        // The list declared_positions indexes.
        var declared = decl_stored_fields(layout)
        for var i: usize = 0; i < fields.size(); ++i {
            var fd: *FieldDecl? = declared[at[i]]
            if fd != &null {
                self._raw_chain(fields.get(i)->value, fd->type_)
            }
        }
    }

    /// A slot declared with type `slot` keeps a value of type `t` as it
    /// is: they are one type, qualifiers aside.
    priv fn _slot_type(self, slot: *Type?, t: *Type?) -> bool {
        if slot == &null || t == &null {
            return false
        }

        var a: *Type? = slot->canonical
        if a == &null {
            a = slot
        }

        var b: *Type? = t->canonical
        if b == &null {
            b = t
        }

        return canon_unqual(a) == canon_unqual(b)
    }

    /// The initializer `n` is one _raw_chain found.
    priv fn _raw_capable(self, n: *Expr) -> bool {
        for var i: usize = 0; i < self._raw_ok.size(); ++i {
            if self._raw_ok[i] == n {
                return true
            }
        }

        return false
    }

    /// `a` moves a local _lift_header has put ahead of the declaration.
    priv fn _moves_lifted(self, a: *Expr) -> bool {
        var *e? = self.tu.strip_parens(a)
        var *n? = if (e != &null) => (dyn_cast_if_present<NamedIdentExpr>(
            self.tu.strip_parens(moved_place(unwrap!(e))),
        )) else => &null

        if n == &null {
            return false
        }

        var *v? = dyn_cast_if_present<VariableDecl>(n->resolved_decl)
        return v != &null && v->header_scope
    }

    /// `e`, an operand of a `for` header, bound to a local that `out`
    /// takes; returns what reads it. As _hoist binds it, marked as the
    /// header's own local is.
    priv fn _bind_header(self, e: *Expr?, consumed: bool, out: *[*Stmt]) -> *Expr? {
        if self._hdr_arm > 0 {
            return self._bind_arm(e, out)
        }

        var stmts  = self.list_builder<*Stmt>()
        var *use   = self._hoist(unwrap!(e), &stmts, consumed, false)
        var frozen = FrozenList<*Stmt>()
        stmts.freeze_into(&frozen)
        for var i: usize = 0; i < frozen.size(); ++i {
            var *ds? = dyn_cast<DeclStmt>(frozen[i])
            if ds != &null && !is_null_addr(ds->decl) && isa<VariableDecl>(ds->decl) {
                cast<VariableDecl>(ds->decl)->header_scope = true
            }

            out->push(frozen[i])
        }

        return use
    }

    /// `e`, a temporary under an arm of an `if`, `&&` or `||` of a `for`
    /// header: it may not be built at all, so it cannot be bound ahead of
    /// the declaration. Its storage can: flagged union storage that starts
    /// empty (VariableDecl::starts_empty), declared ahead and taken by
    /// `out`. The arm builds `e` in it, in place, and reads it there:
    /// `*({ slot = e; &slot })`, the assignment a construction
    /// (REMAKE_DEAD). The end of the loop's block destroys it only if the
    /// arm ran. A builtin or pointer value (one passed to a `const T`
    /// parameter, a C++ `const T&` a generator keeps) has no destructor:
    /// its storage is a plain local the arm assigns. Only a record, nullable
    /// or scalar prvalue of a concrete type; anything else is left as it is.
    /// `moved`: read as the rvalue `e` is, which a `fn` value's `T&&` binds.
    priv fn _bind_arm(self, e: *Expr?, out: *[*Stmt], moved: bool = false) -> *Expr? {
        if e == &null || e->type_ == &null {
            return e
        }

        var record = self.plan.record_prvalue(e)
            || !e->is_lvalue()
                && !self.plan.materialized(e)
                && self.tu.nullable_inner(canon_unqual(e->type_)) != &null
        if !record && !self._scalar_prvalue(e) {
            return e
        }

        if unwrap!(e->type_)->is_dependent() || unwrap!(e->type_)->is_instantiation_dependent() {
            return e
        }

        if self._in_hole && self.ends_seen(e, true) {
            return e
        }

        var *t? = canon_unqual(e->type_)
        var *vd = self.plan.synth.local(e->range, "arm", t, &null)
        vd->header_scope = true
        if record {
            vd->slot_type = self._slot_type(unwrap!(e), true)
            self._empty(vd, out)
        } else {
            out->push(DeclStmt::create(self.ctx, e->range, vd))
        }

        var *made = self._build(vd, unwrap!(e))
        if moved {
            return self.plan.moved(made)
        }

        var stmts = self.list_builder<*Stmt>()
        stmts.push(ExpressionStmt::create(self.ctx, e->range, made))

        var *addr = self.plan.synth.addr_of(
            self.plan.synth.use_of(vd, e->range, Expr::ValueCategory::LValue),
        )

        stmts.push(ExpressionStmt::create(self.ctx, e->range, addr))

        var *se = self.plan.synth.stmt_expr(e, &stmts, addr->type_)
        return self.plan.synth.deref(e->range, se, t)
    }

    /// `e` under an arm of an `if`, `&&` or `||`: _lift_header with its
    /// temporaries bound by _bind_arm.
    priv fn _lift_arm(self, e: *Expr, out: *[*Stmt]) -> *Expr? {
        self._hdr_arm += 1
        var *r? = self._lift_header(e, out)
        self._hdr_arm -= 1
        return r
    }

    /// `e`, part of a `for` header's initializer that is evaluated
    /// whenever the initializer is, with its temporaries moved to `out` in
    /// evaluation order: the locals of a block this pass wrote (the block
    /// replaced by its value), a record prvalue a call is made on, and a
    /// value passed to a `const` or reference parameter. Only where the move
    /// keeps the order: an operand is bound ahead of the declaration when
    /// nothing before it in its call has an effect (_plan bound whatever
    /// had one), or when it is pure itself. An operand of `&&`, `||` or an
    /// `if` is not reached: it may not run.
    priv fn _lift_header(self, e: *Expr?, out: *[*Stmt]) -> *Expr? {
        if e == &null {
            return null
        }

        match e->kind {
            case ExprKind::ParenExpr {
                var *p = cast<Expressions::ParenExpr>(e)
                p->inner = unwrap!(self._lift_header(p->inner, out))
                return e
            } case ExprKind::UnsafeExpr {
                var *u = cast<Expressions::UnsafeExpr>(e)
                u->operand = unwrap!(self._lift_header(u->operand, out))
                return e
            } case ExprKind::UnaryOperatorExpr {
                var *u = cast<Expressions::UnaryOperatorExpr>(e)
                if u->resolved_op == &null {
                    u->operand = unwrap!(self._lift_header(u->operand, out))
                }

                return e
            } case ExprKind::ChainExpr {
                // A field read off a temporary (`make().n`).
                var *c = cast<ChainExpr>(e)
                if c->base != &null {
                    c->base = self._lift_header(c->base, out)
                    if self.plan.record_prvalue(c->base) {
                        c->base = self._bind_header(c->base, false, out)
                    }
                }

                return e
            } case ExprKind::SubscriptExpr {
                // An element read through a pointer (`view(make())[i]`).
                var *s = cast<Expressions::SubscriptExpr>(e)
                if s->resolved_op == &null {
                    s->base = unwrap!(self._lift_header(s->base, out))
                }

                return e
            } case ExprKind::StmtExpr {
                var *se = cast<Expressions::StmtExpr>(e)
                // Its locals are hoisted to run ahead: never under an arm.
                if self._hdr_arm > 0
                    || se->is_jump
                    || is_null_addr(se->body)
                    || se->body->body.size() == 0 {
                    return e
                }

                var nb     = se->body->body.size()
                var *last? = dyn_cast<ExpressionStmt>(se->body->body[nb - 1])

                if last == &null || is_null_addr(last->expr) {
                    return e
                }

                for var i: usize = 0; i + 1 < nb; ++i {
                    var *ds? = dyn_cast<DeclStmt>(se->body->body[i])
                    if ds == &null || is_null_addr(ds->decl) || !isa<VariableDecl>(ds->decl) {
                        return e
                    }

                    var *d = cast<VariableDecl>(ds->decl)
                    if d->init == &null || d->raw_slot {
                        return e
                    }
                }

                for var i: usize = 0; i + 1 < nb; ++i {
                    var *d = cast<VariableDecl>(
                        cast<DeclStmt>(se->body->body[i])->decl,
                    )

                    d->header_scope = true
                    d->init         = self._lift_header(d->init, out)
                    out->push(se->body->body[i])
                }

                return self._lift_header(last->expr, out)
            } case ExprKind::CallExpr {
                var *n    = cast<Expressions::CallExpr>(e)
                var quiet = true
                var *ch?  = self.member_recv(n)
                var recv  = ch != &null
                if recv {
                    unwrap!(ch)->base = self._lift_header(unwrap!(ch)->base, out)
                    if self.plan.record_prvalue(unwrap!(ch)->base) {
                        unwrap!(ch)->base = self._bind_header(unwrap!(ch)->base, false, out)
                    }

                    quiet = self.plan.synth.pure_read(unwrap!(ch)->base)
                }

                var borrowed = self.lent_args(n, false)
                var args     = self.list_builder<*Expr>()
                for var i: usize = 0; i < n->args.size(); ++i {
                    var *a = n->args[i]
                    if is_null_addr(a) {
                        args.push(a)
                        continue
                    }

                    if quiet {
                        a = unwrap!(self._lift_header(a, out))
                    }

                    var *to? = if (i < borrowed.size() && borrowed[i] != 0) => (self.wrapped_to(
                                   n,
                                   i,
                                   a,
                               ))
                               else => &null
                    if to != &null {
                        a = self.wrapped(a, to)
                    }

                    // An extension's receiver (`__kairo_tmp(e)`) is borrowed
                    // whatever its parameter says. The move of a local that
                    // is lifted already is no temporary: bound again, it
                    // would be a second object with a destructor of its own.
                    var held = self.plan.materialized(a)
                        || !a->is_lvalue() && i < borrowed.size() && borrowed[i] != 0
                    var *mk? = dyn_cast<Expressions::UnaryOperatorExpr>(a)
                    if held
                        && !self._moves_lifted(a)
                        && (mk == &null || !mk->is_mode_marker)
                        && (quiet || self.plan.synth.pure_read(a))
                        && !isa_and_present<NamedIdentExpr>(
                            self.tu.strip_parens(a),
                        ) {
                        var in_place = self._hdr_arm > 0 && self._callee_fn(n) == &null
                        var *kept? = if in_place => (self._bind_arm(
                                         a,
                                         out,
                                         true,
                                     ))
                                     else => self._bind_header(a, true, out)
                        a = unwrap!(kept)
                        self._passed(n, self.lent_args(n), i, a)
                    }

                    quiet = quiet && self.plan.synth.pure_read(a)
                    args.push(a)
                }

                args.freeze_into(&n->args)
                return e
            } case ExprKind::IfExpr {
                // The condition runs whenever the `if` does; each arm only
                // when it is taken.
                var *ie = cast<Expressions::IfExpr>(e)
                ie->then_expr = unwrap!(self._lift_arm(ie->then_expr, out))
                for var i: usize = 0; i < ie->else_ifs.size(); ++i {
                    var *ei = ie->else_ifs.get(i)
                    ei->body = unwrap!(self._lift_arm(ei->body, out))
                }

                ie->else_expr = unwrap!(self._lift_arm(ie->else_expr, out))
                return e
            } case ExprKind::BinaryOperatorExpr {
                // `a && b`, `a || b`: `b` runs only on one outcome of `a`.
                var *b = cast<Expressions::BinaryOperatorExpr>(e)
                var k  = b->op_token.kind
                var logical = k == TokenKind::OpAmpAmp
                    || k == TokenKind::OpPipePipe
                    || k == TokenKind::KwAnd
                    || k == TokenKind::KwOr
                if b->resolved_op == &null && logical {
                    b->rhs = unwrap!(self._lift_arm(b->rhs, out))
                }

                return e
            } case ExprKind::ListLiteralExpr {
                // `[make().view(), make().view()]`: every element runs, left
                // to right. Its temporaries are lifted, and an element that
                // still has an effect is bound ahead too, so the next
                // element's temporaries are not built before it runs. Under
                // an arm nothing moves ahead (_bind_arm builds in place), so
                // only the temporaries are bound.
                var *l = cast<Expressions::ListLiteralExpr>(e)
                // `[x; N]`: lifted, `x` would run once for N elements
                if l->repeat_count != &null {
                    return e
                }

                for var i: usize = 0; i < l->elements.size(); ++i {
                    var **slot = l->elements.get(i)
                    if is_null_addr(*slot) {
                        continue
                    }

                    *slot = unwrap!(self._lift_header(*slot, out))
                    if self._hdr_arm == 0
                        && i + 1 < l->elements.size()
                        && !self.plan.synth.pure_read(*slot) {
                        *slot = unwrap!(self._bind_header(*slot, true, out))
                    }
                }

                return e
            } default {
                return e
            }
        }
    }

    fn transform_call_expr(self, n: *Expressions::CallExpr) -> *Expr {
        // Children first: an inner call `f(g(h(), k()))` is sequenced on its
        // own, and this call then sees it as one impure argument.
        var mark  = self._raw_ok.size()
        var pmark = self._places.size()
        self._raw_borrowed_args(n)
        self._mark_call_places(n)
        var *out = ASTWriter<SequenceLowering>::transform_call_expr(self, n)
        while self._raw_ok.size() > mark {
            self._raw_ok.pop()
        }

        self._places.truncate(pmark)

        // `({ B t = make(); B* p = t.first(1); p->note(..) })->emit()`
        // would run emit after `t` ended. A call on such a block's result is
        // moved into the block's tail: `({ ...; p->note(..)->emit() })`. The
        // order is unchanged (the block's statements, its tail, then this
        // call's own operands), and the temporary now outlives the chain.
        var *host? = self._temp_block_recv(n)
        var *r     = self._sequence_call(n, out)
        if host == &null {
            var *s = self._sink_arg(n, r)
            // `(*list(make(), side()))[0]`: an element, read as any place is.
            return if (s == n && SequenceLowering::ref_result(n)) => (self._sink_read(n)) else => s
        }

        var *last = self._tail(unwrap!(host))
        last->expr           = r
        host->type_          = r->type_
        host->value_category = Expr::ValueCategory::RValue
        return host
    }

    /// The callee of `n` and its arguments to a reference parameter (an
    /// imported `T&`, an `inout`) onto _places while `n`'s operands are
    /// written. A write to a lane or a bit-field is passed by value: the
    /// reference is to a copy.
    priv fn _mark_call_places(self, n: *Expressions::CallExpr) {
        if !is_null_addr(n->callee) {
            self._places.push(unwrap!(self.tu.strip_parens(n->callee)))
        }

        if n->is_poisoned() {
            return
        }

        var lrefs = self.lref_params(n, self.member_recv(n) != &null)
        for var i: usize = 0; i < n->args.size() && i < lrefs.size(); ++i {
            if lrefs[i] != 0 && !is_null_addr(n->args[i]) && !self._no_address(n->args[i]) {
                self._places.push(unwrap!(self.tu.strip_parens(n->args[i])))
            }
        }
    }

    /// `e`, parens aside, when it is a block in _temp_blocks: a block whose
    /// locals hold a temporary its value may point into.
    priv fn _temp_block(self, e: *Expr?) -> *Expressions::StmtExpr? {
        var *se? = dyn_cast_if_present<Expressions::StmtExpr>(
            self.tu.strip_parens(e),
        )

        if se == &null {
            return &null
        }

        for var i: usize = 0; i < self._temp_blocks.size(); ++i {
            if self._temp_blocks[i] == se {
                return se
            }
        }

        return &null
    }

    /// What the place `x` is read through: `p` of `*p`, `&p`, `unsafe p`,
    /// `p.f`, `p->f` and `p[i]`, and the receiver of a call that returns a
    /// reference; null for any other expression. `to` takes its place.
    priv fn _step(self, x: *Expr, to: *Expr? = &null) -> *Expr? {
        match x->kind {
            case ExprKind::ParenExpr {
                var *p = cast<Expressions::ParenExpr>(x)
                if to != &null {
                    p->inner = unwrap!(to)
                }

                return p->inner
            } case ExprKind::UnsafeExpr {
                var *u = cast<Expressions::UnsafeExpr>(x)
                if to != &null {
                    u->operand = unwrap!(to)
                }

                return u->operand
            } case ExprKind::UnaryOperatorExpr {
                var *u = cast<Expressions::UnaryOperatorExpr>(x)
                var k  = u->op_token.kind
                if !u->is_prefix()
                    || u->resolved_op != &null
                    || u->materialize
                    || k != TokenKind::OpStar && k != TokenKind::OpAmp {
                    return &null
                }

                if to != &null {
                    u->operand = unwrap!(to)
                }

                return u->operand
            } case ExprKind::ChainExpr {
                var *c = cast<ChainExpr>(x)
                for var i: usize = 0; i < c->steps.size(); ++i {
                    var ak = c->steps.get(i)->access_kind
                    if ak != ChainExpr::AccessKind::Arrow && ak != ChainExpr::AccessKind::Dot {
                        return &null
                    }
                }

                if to != &null {
                    c->base = to
                }

                return c->base
            } case ExprKind::SubscriptExpr {
                var *s = cast<Expressions::SubscriptExpr>(x)
                if s->resolved_op != &null {
                    return &null
                }

                if to != &null {
                    s->base = unwrap!(to)
                }

                return s->base
            } case ExprKind::CallExpr {
                var *n  = cast<Expressions::CallExpr>(x)
                var *r? = self.member_recv(n)
                if r == &null || !SequenceLowering::ref_result(n) {
                    return &null
                }

                if to != &null {
                    r->base = to
                }

                return r->base
            } default {
                return &null
            }
        }
    }

    /// The block in _temp_blocks that `e` is or is read through: the block
    /// of `(*first(make(), side())).name[i]`. What reads the place has to
    /// run in that block, whose temporary the place is a part of.
    priv fn _through(self, e: *Expr?) -> *Expressions::StmtExpr? {
        if self._temp_blocks.size() == 0 {
            return &null
        }

        var *x? = e
        while x != &null {
            var *se? = self._temp_block(x)
            if se != &null {
                return se
            }

            x = self._step(unwrap!(x))
        }

        return &null
    }

    /// `e`, read through the block `se` (_through), reading through
    /// `se`'s tail value instead: what `e` is inside the block.
    priv fn _opened(self, e: *Expr, se: *Expressions::StmtExpr) -> *Expr {
        var *tail = self._tail(se)->expr
        if self._temp_block(e) == se {
            return tail
        }

        var *x = e
        while self._temp_block(self._step(x)) != se {
            x = unwrap!(self._step(x))
        }

        self._step(x, tail)
        return e
    }

    /// The place `n`, read for its value: moved into the block it is read
    /// through (_sink), when there is one and the value can leave it.
    priv fn _sink_read(self, n: *Expr) -> *Expr {
        if self._is_place(n) || !self._sinkable(n->type_) {
            return n
        }

        var *se? = self._through(n)
        if se == &null {
            return n
        }

        return self._sink(unwrap!(se), self._opened(n, unwrap!(se)))
    }

    /// `e`, the value of a local, a field, an element, an assignment or a
    /// `return`: a record read whole through a block in _temp_blocks
    /// (`var r = *first(make(), side())`) is copied inside the block, while
    /// the temporary it is a part of is alive. That is the one copy the use
    /// makes: the block's value is a prvalue. A record that is no copy
    /// (moved on, or neither) stays where it is.
    priv fn _copied(self, e: *Expr?) -> *Expr? {
        if e == &null || !e->is_lvalue() || e->type_ == &null {
            return e
        }

        var *se? = self._through(e)
        if se == &null
            || unwrap!(e->type_)->is_dependent()
            || unwrap!(e->type_)->is_instantiation_dependent()
            || !self.plan.synth.is_class_value(canon_unqual(e->type_))
            || moves_on_pass(self.sc, e->type_)
            || cannot_copy(self.sc, e->type_) {
            return e
        }

        var *r = self._sink(unwrap!(se), self._opened(unwrap!(e), unwrap!(se)))
        r->type_ = self.tu.as_value(r->type_)
        return r
    }

    /// The statement whose value a block in _temp_blocks yields: its last,
    /// an expression (_sequence_call writes every one so).
    priv fn _tail(self, se: *Expressions::StmtExpr) -> *ExpressionStmt {
        return cast<ExpressionStmt>(se->body->body[se->body->body.size() - 1])
    }

    /// `e` is used where it is: an assignment's target, an operand of `&`,
    /// `++` or `--`, a callee, an argument to a reference parameter.
    priv fn _is_place(self, e: *Expr) -> bool {
        for var i: usize = 0; i < self._places.size(); ++i {
            if self._places[i] == e {
                return true
            }
        }

        return false
    }

    /// A value of `t` can be a statement expression's value as it is: a
    /// builtin (void included), a pointer or an enum with no payload. A
    /// record place would be copied out of the block, a copy its type may
    /// not have (_copied); a record prvalue is built in its destination.
    priv fn _sinkable(self, t: *Type?) -> bool {
        if t == &null || unwrap!(t)->is_dependent() || unwrap!(t)->is_instantiation_dependent() {
            return false
        }

        var *c? = canon_unqual(t)
        return c != &null
            && (isa<BuiltinType>(c)
                || isa<PointerType>(c)
                || isa<RecordType>(c) && !self.plan.synth.is_class_value(c))
    }

    /// `use`, whose operand that was the block `se` is now `se`'s tail
    /// value, moved into `se` as its tail: `*({ R t = make(); first(t) })`
    /// becomes `({ R t = make(); *first(t) })`, so `t` lives until `use` has
    /// read through the pointer. The order is unchanged: `se`'s statements
    /// ran first before as well. `se` stays in _temp_blocks only while its
    /// value can still point into `t`.
    priv fn _sink(self, se: *Expressions::StmtExpr, use: *Expr) -> *Expr {
        self._tail(se)->expr = use
        se->type_            = use->type_
        se->value_category   = Expr::ValueCategory::RValue
        se->expr_flags       = use->expr_flags
        if use->type_ == &null || !self.plan.pointer_typed(use) {
            for var i: usize = 0; i < self._temp_blocks.size(); ++i {
                if self._temp_blocks[i] == se {
                    self._temp_blocks.swap_remove(i)
                    break
                }
            }
        }

        return se
    }

    /// `n` (sequenced into `r`) passes a block in _temp_blocks, or a place
    /// read through one (`use(*first(..))`), as an argument:
    /// `use(first(make(), side()))` would read through the pointer after `make()`'s temporary ended. `n` is moved into that
    /// block, or the block's statements into `r` ahead of `n`, so the
    /// temporary lives until `n` returns. Every operand before it then runs
    /// after the block's statements: each is one _sequence_call bound in
    /// `r`, or one that has no effect and reads no state an effect could
    /// change (SeqPlan::observes). Otherwise nothing is moved. A base
    /// initializer is no value a block can hold: what its arguments make is
    /// held by the initializer itself (_base_args).
    priv fn _sink_arg(self, n: *Expressions::CallExpr, r: *Expr) -> *Expr {
        if n->is_poisoned()
            || base_init_ctor_of(n) != &null
            || SequenceLowering::ref_result(n) && self._is_place(n)
            || !self._sinkable(n->type_) && !self.plan.record_prvalue(n) {
            return r
        }

        // `r` is `n`, or `({ <operands bound ahead>; n })`.
        var *rs? = dyn_cast_if_present<Expressions::StmtExpr>(r)
        if r != n && (rs == &null || !self._yields(unwrap!(rs), n)) {
            return r
        }

        var *recv? = self.member_recv(n)
        if recv != &null && recv->base != &null && self.plan.observes(unwrap!(recv->base)) {
            return r
        }

        var at = usize::MAX
        for var i: usize = 0; i < n->args.size() && at == usize::MAX; ++i {
            var *a? = n->args[i]
            if a == &null {
                return r
            }

            if self._through(a) != &null {
                at = i
            } else if self.plan.observes(unwrap!(a)) {
                return r
            }
        }

        if at == usize::MAX {
            return r
        }

        var *se  = unwrap!(self._through(n->args[at]))
        var args = self.list_builder<*Expr>()
        for var i: usize = 0; i < n->args.size(); ++i {
            args.push(
                if (i == at) => (self._opened(n->args[i], se)) else => n->args[i],
            )
        }

        args.freeze_into(&n->args)
        if r == n {
            return self._sink(se, n)
        }

        // The block's statements go ahead of `n`, after the operands bound
        // before it.
        var *blk  = unwrap!(rs)
        var stmts = self.list_builder<*Stmt>()
        var nr    = blk->body->body.size()
        for var i: usize = 0; i + 1 < nr; ++i {
            stmts.push(blk->body->body[i])
        }

        var ns = se->body->body.size()
        for var i: usize = 0; i + 1 < ns; ++i {
            stmts.push(se->body->body[i])
        }

        stmts.push(blk->body->body[nr - 1])
        stmts.freeze_into(&blk->body->body)
        if self.plan.pointer_typed(n) && self._temp_block(blk) == &null {
            self._temp_blocks.push(blk)
        }

        return r
    }

    /// The block `se`'s value is the expression `e`, written as its last
    /// statement.
    priv fn _yields(self, se: *Expressions::StmtExpr, e: *Expr) -> bool {
        var nb = se->body->body.size()
        if nb == 0 {
            return false
        }

        var *last? = dyn_cast<ExpressionStmt>(se->body->body[nb - 1])
        return last != &null && last->expr == e
    }

    /// `n`'s receiver, when it is a block in _temp_blocks whose result is a
    /// pointer, or a place read through one (`(*first(..)).get()`): the
    /// block is replaced by its tail expression there and returned, for
    /// transform_call_expr to finish around `n`. Not a place whose call
    /// returns a reference: the block would yield a copy of the referent.
    priv fn _temp_block_recv(self, n: *Expressions::CallExpr) -> *Expressions::StmtExpr? {
        if is_null_addr(n->callee) || !isa<ChainExpr>(n->callee) {
            return &null
        }

        var *ch = cast<ChainExpr>(n->callee)
        if ch->base == &null || ch->steps.size() == 0 {
            return &null
        }

        var *se? = self._temp_block(ch->base)
        if se == &null
            && !SequenceLowering::ref_result(n)
            && !SequenceLowering::dependent_result(n) {
            se = self._through(ch->base)
        }

        if se == &null || se->body->body.size() == 0 {
            return &null
        }

        var *last? = dyn_cast<ExpressionStmt>(
            se->body->body[se->body->body.size() - 1],
        )

        if last == &null || is_null_addr(last->expr) {
            return &null
        }

        ch->base = self._opened(unwrap!(ch->base), unwrap!(se))
        return se
    }

    priv fn _sequence_call(self, n: *Expressions::CallExpr, out: *Expr) -> *Expr {
        if n->is_poisoned() || base_init_ctor_of(n) != &null {
            return out
        }

        var *lr? = self._late_ref_call(n)
        if lr != &null {
            return lr
        }

        if SequenceLowering::dependent_result(n) {
            return out
        }

        if !self._result_sequenceable(n) {
            return out
        }

        var recv = self.member_recv(n)
        self._whole_receiver(n, recv)
        var ops:    [*Expr]
        var places: [u8]
        self._call_operands(n, recv, &ops, &places)
        var lrefs = self.lref_params(n, recv != &null)

        var hoist: [u8]
        var lens        = self._length_args(n)
        var planned = self.plan.plan(&ops, &hoist, &places, upto: lens.size())
        var lates: [u8]

        if n->recv_last && ops.size() == 2 && hoist.size() == 2 {
            planned = self._plan_recv_last(ops, &hoist, places)
        } else if hoist.size() == ops.size() {
            planned = self._plan_late(n, recv != &null, ops, places, &hoist, &lates) || planned
        }

        if !planned && lens.size() == 0 {
            return out
        }

        var stmts             = self.list_builder<*Stmt>()
        var k:          usize = 0
        var saved_bound       = self._bound_temp
        var saved_held        = self._held_temp
        self._bound_temp = false
        self._held_temp  = false
        if recv != &null {
            if hoist[0] != 0 {
                // A record prvalue receiver (`make().first(1, <default>)`) is
                // bound by value in this block, and the call's result may point
                // into it: noted, so a call on the result is sunk in.
                var prv = self.plan.record_prvalue(recv->base)
                recv->base = self._hoist(
                    unwrap!(recv->base),
                    &stmts,
                    false,
                    places[0] != 0,
                    lates.size() > 0 && lates[0] != 0,
                )

                if prv {
                    self._bound_temp = true
                }
            }

            k = 1
        }

        var held = self.lent_args(n, false)
        var lent = self.lent_args(n)
        var args = self.list_builder<*Expr>()
        for var i: usize = 0; i < n->args.size(); ++i {
            var *a = n->args[i]
            var ref_call = self.plan.arg_place(
                a,
                i < lrefs.size() && lrefs[i] != 0
                    || self._callee_fn(n) != &null && self.plan.fills(a),
            )

            if i < lens.size() && lens[i] != &null {
                ref_call = ref_call
                    || self.plan.array_literal(a) != &null && !self._runs_after(n, i)
                    || self._length_place(a, unwrap!(lens[i]), hoist[k + i] != 0)
                hoist[k + i] = 1
            }

            // A record prvalue passed to a `const` parameter is bound by
            // value in this block, and the result may point into it, as it
            // may into a receiver's.
            if hoist[k + i] != 0 && i < held.size() && held[i] != 0 && self.plan.record_prvalue(a) {
                self._held_temp = true
            }

            if hoist[k + i] != 0 {
                a = self._hoist(
                    a,
                    &stmts,
                    true,
                    ref_call,
                    k + i < lates.size() && lates[k + i] != 0,
                )

                self._passed(n, lent, i, a)
            }

            // the length check reads a literal by name. One with an effect after
            // it had its elements bound, as in any other call
            if i < lens.size() && lens[i] != &null && self.plan.array_literal(a) != &null {
                a = self.plan.hoist_value(a, &stmts, false, true, "ord")
            }

            args.push(a)
        }

        args.freeze_into(&n->args) // arg_map is empty after CallLowering.

        // the length check reads a late place ahead of the call, so it is
        // formed here, after every operand that can move what it lies in
        for var i: usize = 0; i < lens.size() && k + i < lates.size(); ++i {
            if lens[i] != &null && lates[k + i] != 0 {
                var **slot = n->args.get(i)
                *slot = self.plan.hoist_value(*slot, &stmts, false, true, "ord")
            }
        }

        stmts.push(ExpressionStmt::create(self.ctx, n->range, n))

        var *body = CompoundStmt::create(self.ctx, n->range)
        stmts.freeze_into(&body->body)

        var *se = Expressions::StmtExpr::create(self.ctx, n->range, body)
        se->type_          = n->type_
        se->value_category = Expr::ValueCategory::RValue
        se->expr_flags     = n->expr_flags
        if self._bound_temp || self._held_temp && n->type_ != &null && self.plan.pointer_typed(n) {
            self._temp_blocks.push(se)
        }

        self._bound_temp = saved_bound
        self._held_temp  = saved_held
        return se
    }

    /// `xs[0].a.m(f())` where `f` can grow `xs`: the receiver `xs[0].a` is one
    /// operand, so the steps ahead of the method belong to its expression.
    /// Bound at `xs[0]` alone, they would be read after `f` ran.
    priv fn _whole_receiver(self, n: *Expressions::CallExpr, recv: *ChainExpr?) {
        if recv == &null
            || n->recv_last
            || recv->steps.size() < 2
            || !self.plan.late_place(recv->base) {
            return
        }

        var last = recv->steps.size() - 1
        for var i: usize = 0; i < last; ++i {
            var *st = recv->steps.get(i)
            if st->is_operator()
                || st->resolved_type == &null
                || st->access_kind != ChainExpr::AccessKind::Dot
                    && st->access_kind != ChainExpr::AccessKind::Arrow {
                return
            }
        }

        var quiet = true
        for var i: usize = 0; i < n->args.size(); ++i {
            quiet = quiet && self.plan.quiet(n->args[i])
        }

        if quiet {
            return
        }

        var *whole? = self.plan.synth.chain_receiver(recv)
        var one     = self.list_builder<ChainExpr::Step>()
        one.push(*recv->steps.get(last))
        recv->base = whole
        one.freeze_into(&recv->steps)
    }

    /// Which operands of the call `n` are formed after the others ran
    /// (`lates`, SeqPlan::late): each late place ahead of an operand that can
    /// move what it lies in. C++ forms a call's operands in order, so every
    /// operand up to the last one that runs code is bound then, that one
    /// included. False, with nothing changed, when there is none, or when
    /// that last one cannot be bound (_bindable).
    priv fn _plan_late(self,
                       n:            *Expressions::CallExpr,
                       member:       bool,
                       const ops:    [*Expr],
                       const places: [u8],
                       hoist:        *[u8],
                       lates:        *[u8]) -> bool {
        var last = ops.size()
        while last > 1 && self.plan.synth.pure_read(ops[last - 1]) {
            last -= 1
        }

        if last < 2 {
            return false
        }

        var at:  [u8]
        var end: usize = 0 // one past the last late place
        for var i: usize = 0; i < ops.size(); ++i {
            at.push(
                (i + 1 < last && self.plan.late_operand(ops[i], places[i] != 0)) as u8,
            )

            if at[i] != 0 {
                end = i + 1
            }
        }

        if end == 0 {
            return false
        }

        var loud = false
        var any  = false
        for var i: usize = last; i > 0; --i {
            if i <= end {
                at[i - 1] = (loud && at[i - 1] != 0) as u8
                any       = any || at[i - 1] != 0
            }

            loud = loud || !self.plan.quiet(ops[i - 1])
        }

        if !any {
            return false
        }

        var held = self.lref_params(n, member, true, true)
        var arg  = last - 1 - (if (member) => (1 as usize) else => (0 as usize))
        if !self._bindable(ops[last - 1], arg < held.size() && held[arg] != 0) {
            return false
        }

        for var i: usize = 0; i < at.size(); ++i {
            if at[i] != 0 {
                (*hoist)[i] = 1
            }
        }

        (*hoist)[last - 1] = 1
        for var i: usize = 0; i < at.size(); ++i {
            lates->push(at[i])
        }

        return true
    }

    /// The last operand of a call that runs code can be bound ahead of the
    /// call: its parameter takes it by reference (`held`), or the one move
    /// from the local into the parameter runs no code of the program, which
    /// building it in the parameter would not have run.
    priv fn _bindable(self, a: *Expr, held: bool) -> bool {
        if a->type_ == &null {
            return false
        }

        var *al? = self.plan.array_literal(a)
        if al != &null && al->repeat_count != &null {
            return false
        }

        return held || self._moves_unseen(a->type_, 0)
    }

    /// Moving a value of `t` and ending what the move left runs no code the
    /// program wrote.
    /// shortcut: an enum with a payload and an instance of a generic record
    /// count as running some unless trivial; walk their fields as the
    /// instance has them if a stale place there matters
    priv fn _moves_unseen(self, t: *Type?, depth: u32) -> bool {
        var *c? = canon_unqual(self.tu.strip_nullables(t))
        if c == &null || c->is_dependent() || c->is_instantiation_dependent() || depth > 8 {
            return false
        }

        var *arr? = dyn_cast<FixedArrayType>(unwrap!(c))
        if arr != &null {
            return self._moves_unseen(arr->element, depth + 1)
        }

        if !self.plan.synth.is_class_value(c)
            || self.tu.is_lang(c, WellKnownType::String)
            || self.tu.is_lang(c, WellKnownType::Vector)
            || self.tu.is_lang(c, WellKnownType::HashMap)
            || self.tu.is_lang(c, WellKnownType::HashSet)
            || self.tu.is_lang(c, WellKnownType::Slice) {
            return true
        }

        var f = lifecycle_of(self.sc)->facts_of_type(c)
        if f.trivially_copyable == LifecycleTri::Yes && f.trivial_dtor == LifecycleTri::Yes {
            return true
        }

        var *d? = cast<RecordType>(unwrap!(c))->decl
        if f.user_transfer
            || f.has_user_dtor
            || !isa_and_present<StructDecl>(d) && !isa_and_present<ClassDecl>(d)
            || decl_is_imported(d)
            || decl_pattern(d) != d
            || decl_bases(d).size() != 0 {
            return false
        }

        var fields = decl_stored_fields(d)
        for var i: usize = 0; i < fields.size(); ++i {
            if !self._moves_unseen(fields[i]->type_, depth + 1) {
                return false
            }
        }

        return true
    }

    /// The calls whose result is a reference (ref_result) and that are
    /// ordered all the same, because the reference is to the place they were
    /// made on and never to an argument: an element whose index can move its
    /// container (_late_element), and the store of a temporary into a
    /// nullable, whose receiver is an assignment's target. Null for every
    /// other call.
    priv fn _late_ref_call(self, n: *Expressions::CallExpr) -> *Expr? {
        var *recv? = self.member_recv(n)
        if recv == &null || n->args.size() != 1 {
            return &null
        }

        if self.plan.synth.element_call(n) != &null {
            return self._late_element(n, recv->base, n->args[0])
        }

        var *f? = self._callee_fn(n)
        if f == &null || f->adt_role != AdtRole::ValueAssign || self.plan.quiet(n->args[0]) {
            return &null
        }

        self._whole_receiver(n, recv)
        if !self.plan.late_place(recv->base) {
            return &null
        }

        var stmts = self.list_builder<*Stmt>()
        recv->base = self._hoist(unwrap!(recv->base), &stmts, false, true, true)
        var **arg = n->args.get(0)
        *arg = self._hoist(*arg, &stmts, true, false)
        self.plan.passed(*arg, false)
        return self._close_lvalue(n, &stmts, self._stmt_top == n)
    }

    ///   nested[0][g()]
    /// ->
    ///   *({ usize i = 0; auto&& c = nested[i]; usize j = g(); &nested[i][j]; })
    ///
    /// The element `n` of `base` at an `index` that can move what `base` lies
    /// in; null for any other element.
    priv fn _late_element(self, n: *Expr, base: *Expr?, index: *Expr) -> *Expr? {
        if !self.plan.late_place(base)
            || self.plan.quiet(index)
            || !self.plan.late_place(n)
            || self._through(n) != &null
            || self._through(index) != &null {
            return &null
        }

        self._blocks = true
        var stmts = self.list_builder<*Stmt>()
        var *p    = self.plan.settle(n, &stmts, "ord")
        var *d    = self._close_lvalue(p, &stmts, false)
        self.plan.late_blocks.push(
            cast<Expressions::StmtExpr>(
                cast<Expressions::UnaryOperatorExpr>(d)->operand,
            ),
        )

        return d
    }

    /// `T { .. }.v` and `T { .. }.m(..)`: the record is only read through,
    /// a borrowed temporary (_raw_borrowed).
    fn transform_chain_expr(self, n: *ChainExpr) -> *Expr {
        var mark = self._raw_ok.size()
        if n->steps.size() > 0
            && n->steps.get(0)->access_kind != ChainExpr::AccessKind::ColonColon {
            self._raw_borrowed(n->base)
        }

        var *out = ASTWriter<SequenceLowering>::transform_chain_expr(self, n)
        while self._raw_ok.size() > mark {
            self._raw_ok.pop()
        }

        // `first(make(), side())->v`: the field is read inside the block
        // whose local the pointer points into (_sink).
        if out != n || n->steps.size() == 0 {
            return out
        }

        return self._sink_read(n)
    }

    /// `*first(make(), side())`: the pointer is read inside the block whose
    /// local it points into (_sink). The operand of `&`, `++` and `--` is a
    /// place, and so is a mode marker's.
    fn transform_unary_operator_expr(self, n: *Expressions::UnaryOperatorExpr) -> *Expr {
        var pmark = self._places.size()
        var k     = n->op_token.kind
        if k == TokenKind::OpPlusPlus || k == TokenKind::OpMinusMinus {
            var *split? = self._split_write(n)
            if split != &null {
                return unwrap!(self.transform_expr(split))
            }

            n->operand = self._bare_lane(n->operand)
        }

        // a materialized operand that writes is read for its value: the
        // temporary is a copy
        if n->is_mode_marker
            || n->resolved_op == &null
                && (k == TokenKind::OpAmp && !(n->materialize && write_target(n->operand) != &null)
                    || k == TokenKind::OpPlusPlus
                    || k == TokenKind::OpMinusMinus) {
            self._places.push(unwrap!(self.tu.strip_parens(n->operand)))
        }

        var *out = ASTWriter<SequenceLowering>::transform_unary_operator_expr(
            self,
            n,
        )

        self._places.truncate(pmark)
        // `rows[0][g()]++` on a lane: its parts are bound ahead of the step,
        // as an assignment to it binds them (_store_after).
        if n->resolved_op == &null
            && (k == TokenKind::OpPlusPlus || k == TokenKind::OpMinusMinus)
            && self._late_lane(n->operand) {
            var stmts = self.list_builder<*Stmt>()
            n->operand = self._hoist(n->operand, &stmts, false, true, true)
            stmts.push(ExpressionStmt::create(self.ctx, n->range, n))

            return self.plan.synth.stmt_expr(n, &stmts, n->type_)
        }

        if k == TokenKind::OpPlusPlus || k == TokenKind::OpMinusMinus {
            return self._written_value(n, out)
        }

        if out != n
            || !n->is_prefix()
            || n->resolved_op != &null
            || n->materialize
            || k != TokenKind::OpStar {
            return out
        }

        return self._sink_read(n)
    }

    /// `x in xs` through a user `op in`: the call is `xs.op_in(x)` (or
    /// `op_in(xs, x)`), operand zero the source's RIGHT operand, and C++
    /// evaluates a receiver before the arguments. `ops` is that pair, C++
    /// order; Kairo evaluates `x` first. `x` is bound ahead of the call
    /// when the two can observe each other: one has an effect and the other
    /// has one or reads state. `xs` stays in place, evaluated after the
    /// local.
    priv fn _plan_recv_last(self,
                            const ops:    [*Expr],
                            @inout hoist: [u8],
                            const places: [u8]) -> bool {
        var *late    = (ops)[0]
        var *early   = (ops)[1]
        var late_fx  = !self.plan.synth.pure_read(late)
        var early_fx = !self.plan.synth.pure_read(early)
        var saved    = self.plan.beside(ops)
        var late_st = late_fx
            || (if ((places)[0] != 0) => (self.plan.place_moves(late))
                else => self.plan.reads_state(late))
        var early_st = early_fx || self.plan.reads_state(early)
        self.plan.end_beside(saved)
        var need = late_fx && early_st || early_fx && late_st
        (hoist)[0] = 0
        (hoist)[1] = (need && early->type_ != &null) as u8
        return (hoist)[1] != 0
    }

    ///   f() - g()   ->   ({ T __kairo_ord0 = f(); __kairo_ord0 - g(); })
    ///
    /// C++ leaves a binary operator's operands unsequenced; Kairo evaluates
    /// the left first. `&&` and `||` short-circuit and are already ordered.
    fn transform_binary_operator_expr(self, n: *Expressions::BinaryOperatorExpr) -> *Expr {
        var *out = ASTWriter<SequenceLowering>::transform_binary_operator_expr(
            self,
            n,
        )

        // `typeof a == typeof b` evaluates neither side
        var k = n->op_token.kind
        if k == TokenKind::OpAmpAmp || k == TokenKind::OpPipePipe || n->type_cmp_lhs != &null {
            return out
        }

        // A dependent operand (a generic body) is ordered too: its local is
        // `auto` (_hoist), and the operator C++ resolves per instance runs
        // after it, typed or not (a duck `t.f() + t.g()` has no type until
        // an instance does; the statement expression needs none).
        if n->is_poisoned() || n->type_ == &null && !n->is_instantiation_dependent() {
            return out
        }

        var ops: [*Expr]
        ops.push(n->lhs)
        ops.push(n->rhs)
        var places: [u8]
        places.push(0)
        places.push(0)
        var hoist: [u8]
        if !self.plan.plan(&ops, &hoist, &places) {
            return out
        }

        var stmts = self.list_builder<*Stmt>()
        n->lhs = self._hoist(n->lhs, &stmts, false, false)
        stmts.push(ExpressionStmt::create(self.ctx, n->range, n))

        return self.plan.synth.stmt_expr(n, &stmts, n->type_)
    }

    /// A compound assignment EmitIR orders itself: an integer `+= -= *= /=
    /// %= <<= >>=`, whose wrap form (EmitIR::_compound_op / _compound_form)
    /// binds the place before it reads the value. `&= |= ^=` have no wrap
    /// form and print C++'s own operator, which evaluates the value first:
    /// those are ordered here (_reads_after_value, else like `=`).
    /// SequenceCheck reads the same rule.
    static fn wrap_ordered(n: *Expressions::AssignOperatorExpr, tu: *TypeUtil) -> bool {
        var k = n->op_token.kind
        if k == TokenKind::OpEqual || !tu->is_integer(n->lhs->type_) {
            return false
        }

        return k == TokenKind::OpPlusEqual
            || k == TokenKind::OpMinusEqual
            || k == TokenKind::OpStarEqual
            || k == TokenKind::OpSlashEqual
            || k == TokenKind::OpPercentEqual
            || k == TokenKind::OpLessLessEqual
            || k == TokenKind::OpGreaterGreaterEqual
    }

    ///   a[i()] = v()   ->   ({ auto&& __kairo_ord0 = (a[i()]); __kairo_ord0 = v(); })
    ///   a[i++] = i     ->   ({ auto&& __kairo_ord0 = (a[i++]); __kairo_ord0 = i; })
    ///
    /// The place first, then the value, then the store: C++17 evaluates the
    /// right side of `=` and `op=` first. So the place is bound whenever an
    /// operand needs it by _plan's rule, and also whenever the place has an
    /// effect and the value is not a constant (target_first): _plan leaves
    /// the last effectful operand in place, and here that operand would run
    /// after the value. A compound assignment EmitIR orders itself
    /// (wrap_ordered) is left to it.
    fn transform_assign_operator_expr(self, n: *Expressions::AssignOperatorExpr) -> *Expr {
        var *split? = self._split_write(n)
        if split != &null {
            return unwrap!(self.transform_expr(split))
        }

        n->lhs = self._bare_lane(n->lhs)
        var pmark = self._places.size()
        self._places.push(unwrap!(self.tu.strip_parens(n->lhs)))
        var *out = ASTWriter<SequenceLowering>::transform_assign_operator_expr(
            self,
            n,
        )

        self._places.truncate(pmark)

        if n->is_poisoned() || n->lhs->type_ == &null {
            return out
        }

        n->rhs = unwrap!(self._copied(n->rhs))

        if self._assigns_late(n) || self._divides_lane(n) || self._late_lane(n->lhs) {
            return self._store_after(n)
        }

        if SequenceLowering::wrap_ordered(n, &self.tu) {
            return self._written_value(n, out)
        }

        // A duck-generic compound: EmitIR::_dep_update binds the place first.
        if n->op_token.kind != TokenKind::OpEqual
            && SequenceLowering::dependent_type(n->lhs->type_) {
            return out
        }

        if self._reads_after_value(n) {
            return self._store_after(n)
        }

        var ops: [*Expr]
        ops.push(n->lhs)
        ops.push(n->rhs)
        var places: [u8]
        places.push(1)
        places.push(0)
        var hoist: [u8]
        if !self.plan.plan(&ops, &hoist, &places)
            && !SequenceLowering::target_first(n, &self.plan.synth) {
            return self._written_value(n, out)
        }

        var stmts = self.list_builder<*Stmt>()
        n->lhs = self._hoist(n->lhs, &stmts, false, true)
        return self._close_assign(
            n,
            &stmts,
            self._stmt_top == n,
            self._is_place(n),
        )
    }

    /// The value of `n` can move the storage its place lies in. A compound
    /// one of a dependent type keeps the order its instance is given.
    priv fn _assigns_late(self, n: *Expressions::AssignOperatorExpr) -> bool {
        return self.plan.late_place(n->lhs)
            && !self.plan.quiet(n->rhs)
            && (n->op_token.kind == TokenKind::OpEqual
                || !unwrap!(n->lhs->type_)->is_dependent()
                    && !unwrap!(n->lhs->type_)->is_instantiation_dependent())
    }

    /// `e` is a lane of a vector in a container (`rows[0][g()]`) at an index
    /// that can move what the container holds.
    priv fn _late_lane(self, e: *Expr) -> bool {
        var *s? = dyn_cast_if_present<Expressions::SubscriptExpr>(
            self.tu.strip_parens(e),
        )

        return s != &null
            && self.plan.lane_elem(e)
            && self.plan.late_place(e)
            && !self.plan.quiet(s->index)
    }

    /// `/=` or `%=` on an integer lane: its checked form takes the place by
    /// reference, which a lane does not give, so it divides a copy.
    priv fn _divides_lane(self, n: *Expressions::AssignOperatorExpr) -> bool {
        var k = n->op_token.kind
        return (k == TokenKind::OpSlashEqual || k == TokenKind::OpPercentEqual)
            && self.tu.is_integer(n->lhs->type_)
            && self.plan.lane_elem(n->lhs)
    }

    /// A builtin compound assignment that is C++'s own operator, which reads
    /// the place after the value, with a value that can write the place. An
    /// operator the program or a header declares takes the place by
    /// reference, and reads it when it runs.
    priv fn _reads_after_value(self, n: *Expressions::AssignOperatorExpr) -> bool {
        return n->op_token.kind != TokenKind::OpEqual
            && n->resolved_op == &null
            && !self.plan.synth.is_class_value(self.tu.as_value(n->lhs->type_))
            && !self.plan.quiet(n->rhs, true)
    }

    ///   x |= f()
    /// ->
    ///   ({ auto&& p = x; T v = p; v |= f(); p = v; })
    ///   xs[i()] = f()
    /// ->
    ///   ({ usize i = i(); auto&& c = xs[i]; xs[i] = f(); })
    ///   xs[i()] += f()
    /// ->
    ///   ({ usize i = i(); auto&& c = xs[i]; T v = xs[i]; v += f(); xs[i] = v; })
    ///
    /// C++ runs the value of `=` first and forms the place after it, which
    /// is the order a late place needs (SeqPlan::late). A compound one reads
    /// the old value ahead of `f`, as `x = x | f()` does. A class value's
    /// compound here is an imported operator, called on the place. A value
    /// that moves no storage leaves the address good, and the place is bound
    /// by it: in `xs[0] |= xs.remove(0)` the element may be gone by then. A
    /// map's entries move when the value adds one, so theirs is formed late.
    priv fn _store_after(self, n: *Expressions::AssignOperatorExpr) -> *Expr {
        var top   = self._stmt_top == n
        var place = self._is_place(n)
        var late = !self.plan.quiet(n->rhs) || self._late_lane(n->lhs) || self.plan.in_map(n->lhs)

        var stmts = self.list_builder<*Stmt>()
        var *p    = self._hoist(n->lhs, &stmts, false, true, late)
        var *vt?  = self.tu.as_value(n->lhs->type_)
        n->lhs = p
        if n->op_token.kind == TokenKind::OpEqual || self.plan.synth.is_class_value(vt) {
            return self._close_assign(n, &stmts, top, place)
        }

        var *vd = self.plan.synth.bind(
            n->range,
            "ord",
            vt,
            self.plan.again(p),
            &stmts,
        )

        var *store = Expressions::AssignOperatorExpr::create(
            self.ctx,
            n->range,
            p,
            self.plan.synth.use_of(vd, n->range, Expr::ValueCategory::LValue),
            self.plan.synth.punct(n->op_token.range, TokenKind::OpEqual),
        )

        store->adopt_sema(n)
        n->lhs = self.plan.synth.use_of(
            vd,
            n->range,
            Expr::ValueCategory::LValue,
        )

        stmts.push(ExpressionStmt::create(self.ctx, n->range, n))
        return self._close_assign(store, &stmts, top, place)
    }

    /// _close_lvalue for the assignment `n`. A lane or a bit-field has no
    /// address to yield, so an assignment to one that is read ends the block
    /// itself, and the block's value is what the place then holds. One that
    /// is a `place` (under `&`, as a method's receiver is) keeps the
    /// address, which the backend refuses: a value there would take what is
    /// written to it.
    ///
    ///   q = (v[1] |= f())
    /// ->
    ///   q = ({ auto&& c = v; T x = c[1]; x |= f(); c[1] = x; })
    priv fn _close_assign(self,
                          n:       *Expressions::AssignOperatorExpr,
                          stmts:   *ListBuilder<*Stmt>,
                          as_stmt: bool,
                          place:   bool) -> *Expr {
        if as_stmt || place || !self._no_address(n) {
            return self._close_lvalue(n, stmts, as_stmt)
        }

        stmts->push(ExpressionStmt::create(self.ctx, n->range, n))
        return self.plan.synth.stmt_expr(n, &*stmts, n->type_)
    }

    /// `e` writes a lane or a bit-field (an assignment, `++`, `--`): neither
    /// has an address, and what C++ makes of the lvalue it yields is not the
    /// place.
    priv fn _no_address(self, e: *Expr) -> bool {
        if write_target(e) == &null {
            return false
        }

        var *at = self._bare_lane(unwrap!(written_root(e)))
        return self.plan.lane_elem(at) || self.plan.bitfield(at)
    }

    /// `out`, the lowered write `n`, where it is read: a lane's or a
    /// bit-field's value and no lvalue. Clang gives a reference bound to an
    /// assignment of a vector element the address of the whole vector, so a
    /// `const T&` parameter would read lane 0 and a `T&` one write it.
    ///
    ///   f(v[1] |= x)   ->   f(static_cast<T>(v[1] |= x))
    priv fn _written_value(self, n: *Expr, out: *Expr) -> *Expr {
        // a cast of a dropped value is an unused-value warning
        if self._dropped(self._stmt_top, n)
            || self._dropped(self._for_update, n)
            || n->type_ == &null
            || self._is_place(n)
            || !self._no_address(n) {
            return out
        }

        // the cast hides the write from transform_expr, and a statement with a
        // block in it holds its temporaries to its end (_keep_temps)
        self._blocks = self._blocks || self.writes_block(out)

        return self.plan.synth.cast_to(
            n->range,
            out,
            self.tu.as_value(n->type_),
            Expressions::CastMode::Default,
        )
    }

    /// Nothing reads the value of `n`, `top` being a statement's or a `for`
    /// update's expression: `n` is `top`, or what parentheses, `unsafe` and
    /// the arms of an `if` around it yield.
    priv fn _dropped(self, top: *Expr?, n: *Expr) -> bool {
        var *e? = strip_unsafe(top)
        if e == n {
            return true
        }

        var *i? = dyn_cast_if_present<Expressions::IfExpr>(e)
        if i == &null {
            return false
        }

        for var k: usize = 0; k < i->else_ifs.size(); ++k {
            if self._dropped(i->else_ifs.get(k)->body, n) {
                return true
            }
        }

        return self._dropped(i->then_expr, n) || self._dropped(i->else_expr, n)
    }

    /// A write whose target is itself a write of a lane or a bit-field: no
    /// reference binds that place, so each write is a statement on it, the
    /// innermost first, over parts that run once. Null for any other write.
    ///
    ///   (v[i()] = a) += b
    /// ->
    ///   ({ auto&& c = v; usize i = i(); c[i] = a; c[i] += b; })
    priv fn _split_write(self, n: *Expr) -> *Expr? {
        var *target? = write_target(n)
        if n->is_poisoned() || target == &null || !self._no_address(unwrap!(target)) {
            return &null
        }

        var writes: [*Expr]
        var *at             = n
        while write_target(at) != &null {
            writes.push(at)
            at = unwrap!(self.tu.strip_parens(write_target(at)))
        }

        var stmts = self.list_builder<*Stmt>()
        var *p    = self._hoist(self._bare_lane(at), &stmts, false, true, true)
        for var i: usize = writes.size(); i > 0; --i {
            var *w = writes[i - 1]
            var *to = if (i == writes.size()) => (p) else => (self.plan.again(p))
            var *a? = dyn_cast<Expressions::AssignOperatorExpr>(w)
            if a != &null {
                a->lhs = to
            } else {
                cast<Expressions::UnaryOperatorExpr>(w)->operand = to
            }

            stmts.push(ExpressionStmt::create(self.ctx, w->range, w))
        }

        var *se = self.plan.synth.stmt_expr(n, &stmts, n->type_)
        cast<Expressions::StmtExpr>(se)->unit_after = true
        return se
    }

    /// The place `e` an assignment, `++` or `--` writes, without the `unsafe`
    /// prefix where it is a lane: the prefix drops no check on a lane, and
    /// every rule here and the backend take the subscript.
    priv fn _bare_lane(self, e: *Expr) -> *Expr {
        var *s? = subscript_of(e)
        if s != &null && self.plan.lane_elem(unwrap!(s)) {
            return unwrap!(s)
        }

        return e
    }

    /// The assignment's place has an effect (`a[i++]`, `a[c.bump()]`,
    /// `*next()`) and its value is not a constant, so the value could read
    /// what the effect changes, a local included (`c.bump()` writes `c`
    /// through its receiver, which no address-of shows). SequenceCheck reads
    /// the same rule.
    static fn target_first(n: *Expressions::AssignOperatorExpr, synth: *LowerSynth) -> bool {
        return !synth->pure_read(n->lhs, true) && !LowerSynth::constant_value(n->rhs)
    }

    ///   p()[i()]   ->   (*({ T* __kairo_ord0 = p(); &__kairo_ord0[i()]; }))
    fn transform_subscript_expr(self, n: *Expressions::SubscriptExpr) -> *Expr {
        var *out = ASTWriter<SequenceLowering>::transform_subscript_expr(
            self,
            n,
        )

        if n->is_poisoned() || n->type_ == &null {
            return out
        }

        if n->resolved_op != &null {
            return out
        }

        // A lane has no address, so no block yields it as a place. One that is
        // written is left to the node that writes it, which binds its parts
        // (_hoist); one that is read is bound the same way and read inside.
        var lane = n->is_lvalue() && self.plan.lane_elem(n)
        if !lane {
            var *late? = self._late_element(n, n->base, n->index)
            if late != &null {
                return late
            }
        }

        var ops: [*Expr]
        ops.push(n->base)
        ops.push(n->index)
        var places: [u8]
        places.push(
            (n->base->type_ != &null
                && isa_and_present<FixedArrayType>(canon_unqual(n->base->type_))) as u8,
        )

        places.push(0)
        var hoist: [u8]
        if !self.plan.plan(&ops, &hoist, &places) {
            return self._sink_read(n)
        }

        if lane && self._is_place(n) {
            return n
        }

        var stmts = self.list_builder<*Stmt>()
        if lane {
            var *x = self._hoist(n, &stmts, false, true, true)
            stmts.push(ExpressionStmt::create(self.ctx, n->range, x))

            return self.plan.synth.stmt_expr(n, &stmts, n->type_)
        }

        self._bound_temp = false
        self._held_temp  = false
        n->base          = self._hoist(n->base, &stmts, false, places[0] != 0)
        if !n->is_lvalue() {
            stmts.push(ExpressionStmt::create(self.ctx, n->range, n))

            return self.plan.synth.stmt_expr(n, &stmts, n->type_)
        }

        // `first(make(), side())[i()]`: the address the block yields can
        // point into the temporary bound with the base.
        var temp = self._bound_temp || self._held_temp
        var *d   = self._close_lvalue(n, &stmts, false)
        if !temp {
            return d
        }

        self._temp_blocks.push(
            cast<Expressions::StmtExpr>(
                cast<Expressions::UnaryOperatorExpr>(d)->operand,
            ),
        )

        return if (self._is_place(n)) => (d) else => self._sink_read(d)
    }

    /// Each arm is the value of the `if`, copied where its temporary lives.
    /// An `if` that is a place keeps its arms places.
    fn transform_if_expr(self, n: *Expressions::IfExpr) -> *Expr {
        var *out = ASTWriter<SequenceLowering>::transform_if_expr(self, n)
        if n->is_lvalue() {
            return out
        }

        n->then_expr = unwrap!(self._copied(n->then_expr))
        for var i: usize = 0; i < n->else_ifs.size(); ++i {
            var *arm = n->else_ifs.get(i)
            arm->body = unwrap!(self._copied(arm->body))
        }

        n->else_expr = unwrap!(self._copied(n->else_expr))
        return out
    }

    fn transform_return_stmt(self, n: *ReturnStmt) -> [*Stmt] {
        var out = ASTWriter<SequenceLowering>::transform_return_stmt(self, n)
        n->value = self._copied(n->value)
        return out
    }

    /// Each element is copied in as a local's value is (_copied).
    fn transform_list_literal_expr(self, n: *Expressions::ListLiteralExpr) -> *Expr {
        var *out = ASTWriter<SequenceLowering>::transform_list_literal_expr(
            self,
            n,
        )

        for var i: usize = 0; i < n->elements.size(); ++i {
            var **slot = n->elements.get(i)
            if !is_null_addr(*slot) {
                *slot = unwrap!(self._copied(*slot))
            }
        }

        // `[x; N]` runs `x` once per element, and one storage cannot hold
        // N temporaries: each run holds its own.
        if n->repeat_count != &null && self._union_ok() {
            for var i: usize = 0; i < n->elements.size(); ++i {
                var **slot = n->elements.get(i)
                *slot = unwrap!(self._part(*slot))
            }
        }

        return out
    }

    ///   T { b: f(), a: g() }   (declared a, b)
    /// ->
    ///   ({ B __kairo_ord0 = f(); A __kairo_ord1 = g(); T { a: __kairo_ord1, b: __kairo_ord0 }; })
    ///
    /// EmitIR writes a designated initializer in declaration order, which
    /// C++ evaluates in; Kairo evaluates the fields as written. When the two
    /// differ, every field that has an effect or reads state is bound in
    /// written order (_order_fields).
    fn transform_named_initializer_expr(self, n: *Expressions::NamedInitializerExpr) -> *Expr {
        var *out = ASTWriter<SequenceLowering>::transform_named_initializer_expr(
            self,
            n,
        )

        return self._order_fields(n, &n->fields, out)
    }

    /// `{ .b: f(), .a: g() }`: the same initializer with its type taken
    /// from where it is used, ordered the same way.
    fn transform_anon_initializer_expr(self, n: *Expressions::AnonInitializerExpr) -> *Expr {
        var *out = ASTWriter<SequenceLowering>::transform_anon_initializer_expr(
            self,
            n,
        )

        return self._order_fields(n, &n->fields, out)
    }

    /// The initializer `n` with its `fields` bound in the order written,
    /// where that is not declaration order and has to be kept; `out`, the
    /// node as it stands, otherwise. Bound: a field with an effect and,
    /// once one has an effect, a field that reads state. A field that
    /// moves a local has no effect of that kind and stays where it is,
    /// but the fields it has an order against are bound (_move_ordered).
    /// A field whose value cannot be moved stays where it is too
    /// (_keep_in_place), and so does one whose value has no type to bind
    /// it with; the fields left are then put in declaration order, the
    /// order they run in. Fields written in the order they run in are bound
    /// only where one leaves the statement behind a move (_bind_leaving).
    priv fn _order_fields(self,
                          n:             *Expr,
                          @inout fields: FrozenList<Expressions::InitField>,
                          out:           *Expr) -> *Expr {
        for var i: usize = 0; i < fields.size(); ++i {
            var *f = fields.get(i)
            f->value = self._copied(f->value)
        }

        // A field value built in the order written has no prvalue to
        // hand on: it is built where this initializer's field is, so this
        // one is built field by field too, around it.
        for var i: usize = 0; i < fields.size(); ++i {
            if Expressions::raw_ordered(fields.get(i)->value) {
                if !self._raw_capable(n) {
                    codegen_ice(
                        self.sc->ctx,
                        n->range,
                        "SequenceLowering: a field value built in the order written inside an initializer that is not; _raw_chain marks a field only through its initializer",
                    )
                }

                self._set_raw(n)
                return out
            }
        }

        if !LowerSynth::orders_fields(n, fields, true) {
            return out
        }

        var apart = self.plan.synth.out_of_order(n, fields)
        if !apart && !self._taken_by_reference(n) {
            return out
        }

        var at: [usize]
        if !self.plan.synth.declared_positions(n, fields, &at) {
            return out
        }

        // What one field writes by name is state for the others.
        var vals: [*Expr]
        for var i: usize = 0; i < fields.size(); ++i {
            var *v? = fields.get(i)->value
            if v != &null {
                vals.push(unwrap!(v))
            }
        }

        var saved  = self.plan.beside(vals)
        var impure = false
        var moves  = SeqMoves()
        for var i: usize = 0; i < fields.size(); ++i {
            var *v? = fields.get(i)->value
            if v == &null {
                continue
            }

            if !self.plan.synth.pure_read(v) {
                impure = true
            }

            self._scan_operand(&moves, i, v)
        }

        var binds:  [u8]
        var pinned: [u8]
        var free:   [u8]
        for var i: usize = 0; i < fields.size(); ++i {
            var *v?  = fields.get(i)->value
            var bind = false
            var pin  = false
            var fx   = true
            if v != &null {
                bind = apart
                    && (self._move_ordered(&moves, i, v) || impure && self.plan.observes(v))

                // A value with no type (a duck-typed body's call, typed per
                // instance) has no local to be bound to: it stays where it
                // stands, as one built in place does.
                pin = self._untyped_value(v) || self._built_in_place(v->type_)
                fx  = self.plan.fixed(v)
            }

            binds.push(if (bind) => (1 as u8) else => (0 as u8))
            pinned.push(if (pin) => (1 as u8) else => (0 as u8))
            free.push(if (fx) => (1 as u8) else => (0 as u8))
        }

        if !apart {
            self._bind_leaving(fields, &moves, &binds)
        }

        self.plan.end_beside(saved)

        var asked        = binds.copy()
        var kept         = self._keep_in_place(pinned, free, at, &binds)
        var spec: *Decl? = null
        if kept.size() > 0 && kept[0] == usize::MAX {
            // a dependent initializer's in-place fields run in the order of
            // whichever declaration serves the instance: each must run them
            // as written, not only the primary
            var all:  [usize]
            var from: [*Decl]
            self.plan.synth.spec_positions(n, fields, &all, &from)
            var w = fields.size()
            for var s: usize = 0; w > 0 && s + w <= all.size(); s += w {
                var at_s: [usize]
                for var i: usize = 0; i < w; ++i {
                    at_s.push(all[s + i])
                }

                var b_s = asked.copy()
                var k_s = self._keep_in_place(pinned, free, at_s, &b_s)
                if k_s.size() > 0 && k_s[0] != usize::MAX {
                    kept = k_s
                    spec = from[s / w]
                    break
                }
            }
        }

        if kept.size() > 0 && kept[0] != usize::MAX {
            // No prvalue runs these fields as written. A local's or a
            // global's own storage can: each field is built in it, in
            // place, in the order written, and nothing is bound. Not one a
            // specialization declares otherwise: a field left out is built
            // from the primary's default.
            if spec == &null && self._raw_capable(n) {
                self._set_raw(n)
                return out
            }

            self._report_pinned(
                fields.get(kept[0])->range,
                fields.get(kept[1])->range,
                spec == &null && self._raw_body() && self._raw_record(n) != &null,
                spec,
                self._untyped_value(fields.get(kept[0])->value)
                    || self._untyped_value(fields.get(kept[1])->value),
            )

            // still out of order: SequenceCheck would take it for a missed
            // binding and ICE, so it skips the node
            n->poison()
            out->poison()
            return out
        }

        var any = false
        for var i: usize = 0; i < binds.size(); ++i {
            any = any || binds[i] != 0
        }

        if !any && kept.size() == 0 {
            return out
        }

        var stmts = self.list_builder<*Stmt>()
        for var i: usize = 0; i < fields.size(); ++i {
            if binds[i] == 0 {
                continue
            }

            var *f = fields.get(i)
            f->value = self._hoist(unwrap!(f->value), &stmts, true, false)
            self.plan.passed(f->value, false)
        }

        // A field left where it stands runs in declaration order: the
        // fields are written in it from here on, so nothing after this
        // pass reads them as out of order.
        if kept.size() > 0 {
            var ordered = self.list_builder<Expressions::InitField>()
            for var pos: usize = 0; ordered.size() < fields.size(); ++pos {
                for var i: usize = 0; i < fields.size(); ++i {
                    if at[i] == pos {
                        ordered.push(*fields.get(i))
                    }
                }
            }

            ordered.freeze_into(&fields)
        }

        if !any {
            return out
        }

        stmts.push(ExpressionStmt::create(self.ctx, n->range, n))

        return self.plan.synth.stmt_expr(n, &stmts, n->type_)
    }

    /// The class of the initializer `n` is built by its memberwise constructor,
    /// which takes a moved place by reference and moves from it once every value
    /// has run. An aggregate's braces move where the value is written, also
    /// where a specialization of it has the constructor.
    priv fn _taken_by_reference(self, n: *Expr) -> bool {
        var *rt? = dyn_cast_if_present<RecordType>(canon_unqual(n->type_))
        return rt != &null
            && Speller::braces_call(Speller::checked_layout(unwrap!(rt), self.sc->instances))
    }

    /// `v` is a move of a place, or an `if` with an arm that is one.
    priv fn _gives_place(self, v: *Expr?) -> bool {
        var *x?            = self.tu.strip_parens(v)
        var arms: [*Expr?]
        if x == &null {
            return false
        }

        if !isa<Expressions::IfExpr>(x) || !value_arms_of(unwrap!(x), &arms) {
            return moved_place(unwrap!(x)) != &null
        }

        for var i: usize = 0; i < arms.size(); ++i {
            if self._gives_place(arms[i]) {
                return true
            }
        }

        return false
    }

    /// SeqPlan::observes, of an `if` by its conditions and its arms: a choice
    /// between places has no effect of its own.
    priv fn _observes(self, v: *Expr) -> bool {
        var *x = unwrap!(self.tu.strip_parens(v))
        if !isa<Expressions::IfExpr>(x) {
            if moved_place(x) == &null {
                return self.plan.observes(v)
            }

            // the binding it moves is written beside it by the move itself; a
            // later value that names it is asked for apart (named_later)
            var none: [*Expr]
            var saved         = self.plan.beside(none)
            var out           = self.plan.observes(v)
            self.plan.end_beside(saved)
            return out
        }

        var *n = cast<Expressions::IfExpr>(x)
        for var i: usize = 0; i < n->else_ifs.size(); ++i {
            var *a = n->else_ifs.get(i)
            if self._observes(a->condition) || self._observes(a->body) {
                return true
            }
        }

        return self._observes(n->condition)
            || self._observes(n->then_expr)
            || self._observes(n->else_expr)
    }

    /// `binds` for `fields` written in the order they run in, for a class
    /// that takes a place by reference (_taken_by_reference): the last value
    /// that can leave the statement and each one ahead of it that observes run
    /// before the braces where a move is written ahead of it. The moved binding
    /// has given up its destructor once the braces are entered, and a value that
    /// leaves them there would let nothing end it. The move itself stays where
    /// it is: bound, it would leave an emptied local behind for a type whose
    /// moved-from object is still destroyed. Where a later value
    /// names the moved binding again (`x = other`), the class would move what
    /// that value left there, so every move up to it is bound too.
    ///
    /// Nothing is bound where a move observes, whose order the binding would
    /// change.
    priv fn _bind_leaving(self,
                          fields:       FrozenList<Expressions::InitField>,
                          moves:        *SeqMoves,
                          @inout binds: [u8]) {
        var last = fields.size()
        while last > 0 && !leaves_or_suspends(self.sc, fields.get(last - 1)->value) {
            last -= 1
        }

        var given        = false
        var again: usize = 0
        for var i: usize = 0; i < fields.size(); ++i {
            if self._gives_place(fields.get(i)->value) {
                given = given || i + 1 < last
                if moves->named_later(i) {
                    again = i + 1
                }
            }
        }

        if !given && again == 0 {
            return
        }

        var ahead = binds.copy()
        var end   = if (last > again) => last else => again
        for var i: usize = 0; i < end; ++i {
            var *v?   = fields.get(i)->value
            var place = self._gives_place(v)
            if v == &null
                || i + 1 != last && !(place && again != 0) && !self._observes(unwrap!(v)) {
                continue
            }

            if v->type_ == &null || place && again == 0 {
                return
            }

            ahead[i] = 1
        }

        binds = ahead
    }

    /// Per operand in written order: `binds`, the ones bound ahead of
    /// their node (they run first, in written order); `pinned`, the ones
    /// whose value cannot be moved, so no local can hand it on: it is
    /// built where it stands, in the node, which runs its operands in
    /// declaration order (`at`, each operand's declaration position); and
    /// `free`, the ones with no order to keep (SeqPlan::fixed). A pinned
    /// operand is never bound, and neither is a bound operand written
    /// after it, which would run before it: both are kept in place.
    ///
    /// Returns empty when no operand is kept. Else every pair of operands
    /// left in place, not free and one of them kept, must be declared in
    /// the order written: the result is { usize::MAX } when they are, or
    /// { j, i } for operand j written after kept or pinned operand i and
    /// declared before it, which no form runs as written.
    priv fn _keep_in_place(self,
                           const pinned: [u8],
                           const free:   [u8],
                           const at:     [usize],
                           @inout binds: [u8]) -> [usize] {
        var out:  [usize]
        var first         = usize::MAX
        for var i: usize = 0; i < binds.size(); ++i {
            if binds[i] != 0 && pinned[i] != 0 {
                first = i
                break
            }
        }

        if first == usize::MAX {
            return out
        }

        var kept: [u8]
        for var j: usize = 0; j < binds.size(); ++j {
            var k = j >= first && binds[j] != 0
            if k {
                binds[j] = 0
            }

            kept.push(if (k) => (1 as u8) else => (0 as u8))
        }

        // In written order: the latest declaration among the in-place
        // operands seen, and among the kept ones, each with the operand
        // that has it.
        var any_hi          = false
        var all_high: usize = 0
        var all_at:   usize = 0
        var kept_hi         = false
        var k_high:   usize = 0
        var k_at:     usize = 0
        for var j: usize = 0; j < binds.size(); ++j {
            // a free operand is the same value wherever it runs, kept or
            // not: it has no order against anything
            if binds[j] != 0 || free[j] != 0 {
                continue
            }

            if kept[j] != 0 && any_hi && at[j] < all_high {
                out.push(j)
                out.push(all_at)
                return out
            }

            if kept[j] == 0 && kept_hi && at[j] < k_high {
                out.push(j)
                out.push(k_at)
                return out
            }

            if !any_hi || at[j] > all_high {
                any_hi   = true
                all_high = at[j]
                all_at   = j
            }

            if kept[j] != 0 && (!kept_hi || at[j] > k_high) {
                kept_hi = true
                k_high  = at[j]
                k_at    = j
            }
        }

        out.push(usize::MAX)
        return out
    }

    /// A value of type `t` is built where it is kept, so no local can
    /// hand it on: `t` cannot be moved, or is an array of such a type,
    /// whose literal builds each element in its place (binding the
    /// elements, as SeqPlan::array_literal has an array bound, would move
    /// each one).
    priv fn _built_in_place(self, t: *Type?) -> bool {
        var c: *Type? = canon_unqual(t)
        while isa_and_present<FixedArrayType>(c) {
            c = canon_unqual(cast<FixedArrayType>(unwrap!(c))->element)
        }

        return cannot_move(self.sc, c)
    }

    /// `e` is or holds a `[x; N]` whose `x` is not the same value wherever
    /// it runs. `x` runs once for each element, where the array is built: no
    /// binding ahead of the node (_hoist) keeps its order.
    priv fn _repeats_in_place(self, e: *Expr) -> bool {
        var *l? = self.plan.array_literal(e)
        if l == &null || self.plan.fixed(e) {
            return false
        }

        if l->repeat_count != &null {
            return true
        }

        for var i: usize = 0; i < l->elements.size(); ++i {
            var *x = l->elements[i]
            if !is_null_addr(x) && self._repeats_in_place(x) {
                return true
            }
        }

        return false
    }

    /// `v` is a value with no type: a call a duck-typed generic body
    /// resolves per instance.
    priv fn _untyped_value(self, v: *Expr?) -> bool {
        return v != &null && v->type_ == &null
    }

    /// Initializer operand `later` is declared ahead of `before`, written
    /// before it, and both run in place (_keep_in_place). `local_helps`:
    /// a local initialized with this value would be built in the order
    /// written (_raw_body, _raw_record).
    /// `spec`: the specialization that stores them in that order, when the
    /// record's own declaration does not.
    /// `untyped`: one of them runs in place because its type is known only
    /// per instance, not because it cannot be moved; `repeats`, because it
    /// is a `[x; N]` (_repeats_in_place).
    priv fn _report_pinned(self,
                           later:       SourceRange,
                           before:      SourceRange,
                           local_helps: bool,
                           spec:        *Decl?,
                           untyped:     bool = false,
                           repeats:     bool = false) {
        var why =      if (untyped) => ("a field whose type is known only per instance of the generic body is left where it is written")
                  else if (repeats) => ("the elements of a '[x; N]' are built in place, one 'x' each")
                  else => "a field whose type cannot be moved is built in place"
        var b = self.sc->diag->report(
            DiagID::SC480E,
            later.start,
            "this field cannot run in the order written: " + why + ", so it and the fields after it run in declaration order",
        )

        b.first(later)
        if spec != &null {
            // a record with nothing built by code is stored widest field first
            var stored = decl_stored_fields(spec)
            var moved  = false
            var fs     = decl_fields(spec)
            for var i: usize = 0; i < fs.size(); ++i {
                moved = moved || fs[i] != stored[i]
            }

            b.note(
                DiagCode(DiagID::SC480N),
                before.start,
                if (moved) => ("written before it, but a specialization that serves some instances of this initializer stores it after it; write the fields in an order every declaration of the record stores them in, or mark the specialization '@layout(declared)'")
                else => "written before it, but a specialization that serves some instances of this initializer declares it after it; write the fields in an order every declaration of the record shares",
            )->child_first(before)
            b.note(
                DiagCode(DiagID::SC480N),
                unwrap!(spec)->range.start,
                if (moved) => ("this specialization stores the fields in another order")
                else => "this specialization declares the fields in another order",
            )

            b.emit()
            return
        }

        b.note(
            DiagCode(DiagID::SC480N),
            before.start,
            if (local_helps) => ("written before it, but declared after it; write the fields in declaration order, or initialize a local with this value: a local is built in the order written")
            else => "written before it, but declared after it; write the fields in declaration order",
        )->child_first(before)
        b.emit()
    }

    /// Operand `e`, written at position `at`, scanned into `moves`.
    priv fn _scan_operand(self, moves: *SeqMoves, at: usize, e: *Expr) {
        moves->add(at, e)
        if self.plan.synth.pure_read(e) && self.plan.reads_state(e) {
            moves->state_read(at)
        }
    }

    /// With no effect among the operands scanned into `moves`, operand
    /// `e`, written at position `at`, still has an order to keep against
    /// a move among them: it reads the moved binding; it is the move and
    /// a later operand names its binding or reads state (SeqMoves); or it
    /// reads state, which the move's constructor may write and through
    /// which a pointer may reach the binding. Such an operand is bound in
    /// written order.
    priv fn _move_ordered(self, moves: *SeqMoves, at: usize, e: *Expr) -> bool {
        return moves->reader(at)
            || moves->named_later(at)
            || moves->read_later(at)
            || moves->any() && self.plan.reads_state(e)
    }

    /// # the hoisting rule

    /// The function `n` calls: its constructor, the `op ()` of the object it
    /// calls, or the one its callee names. Null for a `fn` value and a callee
    /// only an instance knows.
    priv fn _callee_fn(self, n: *Expressions::CallExpr) -> *FunctionDecl? {
        if n->ctor_decl != &null && isa_and_present<FunctionDecl>(n->ctor_decl) {
            return cast<FunctionDecl>(unwrap!(n->ctor_decl))
        }

        if n->functor_op != &null {
            return dyn_cast_if_present<FunctionDecl>(n->functor_op)
        }

        var *c? = self.tu.strip_parens(n->callee)
        if c != &null && isa<NamedIdentExpr>(c) {
            return dyn_cast_if_present<FunctionDecl>(
                cast<NamedIdentExpr>(c)->resolved_decl,
            )
        }

        if c != &null && isa<ChainExpr>(c) {
            var *ce = cast<ChainExpr>(c)
            if ce->steps.size() > 0 {
                return dyn_cast_if_present<FunctionDecl>(
                    ce->steps.get(ce->steps.size() - 1)->resolved_decl,
                )
            }
        }

        return &null
    }

    /// Per positional argument of `n` (args are positional after
    /// CallLowering): whether its parameter is an imported `T&` or
    /// `const T&`, or a Kairo `inout`. `bound_recv`: `obj.m(...)`, whose `self` is no argument.
    /// `borrows` widens it to every parameter a callee can keep a
    /// reference through: a `const` one and an imported `T&&` too. `moves`
    /// adds a `@move` one, which binds the argument's own object. A pack's
    /// answer stands once for each argument it takes.
    pub fn lref_params(self,
                       n:          *Expressions::CallExpr,
                       bound_recv: bool,
                       borrows:    bool = false,
                       moves:      bool = false) -> [u8] {
        // u8, not bool: the self-host migration rewrites vec<bool> to vec<u8>
        // by name, and a local named like a field (`out`) dragged the field along.
        var lrs:  [u8]
        var taken      = self._arg_params(n, bound_recv)
        for var i: usize = 0; i < taken.size(); ++i {
            var *p = taken[i]
            lrs.push(self.plan.refers(p, borrows, moves) as u8)
        }

        return lrs
    }

    /// Per argument of `n`, its parameter when the length check
    /// RuntimeArrayLowering writes ahead of `n` reads the argument, else
    /// null: a runtime array that crosses as the pointer alone
    /// (ffi_runtime_array), and what its extent names. Up to the last such
    /// argument, so empty for any other call; every argument where an extent
    /// reads state, which one after the array could change ahead of the check.
    /// The extents are extents_decl's, as the check's are.
    priv fn _length_args(self, n: *Expressions::CallExpr) -> [*ParamDecl?] {
        var out: [*ParamDecl?]
        var *f? = dyn_cast_if_present<FunctionDecl>(callee_decl(n))
        if f == &null || !f->is_ffi_c() {
            return out
        }

        var *g          = extents_decl(unwrap!(f))
        var ps          = params_of_args(n, unwrap!(f))
        var named       = ExtentRefs()
        var last: usize = 0
        var state       = false
        for var i: usize = 0; i < ps.size(); ++i {
            if ffi_runtime_array(f, ps[i]) != &null {
                var *ext = unwrap!(runtime_param_extent(g->params[ps[i]->index as usize]))
                named.dispatch_expr(ext)
                state = state || self.plan.reads_state(ext)
                last  = i + 1
            }
        }

        if state {
            last = ps.size()
        }

        for var i: usize = 0; i < last; ++i {
            var read = ffi_runtime_array(f, ps[i]) != &null
                || (g->params[ps[i]->index as usize] in named.refs)
            var at: *ParamDecl? = null
            if read {
                at = ps[i]
            }

            out.push(at)
        }

        return out
    }

    /// The parameter each positional argument of `n` goes to, a pack's once
    /// for each argument it takes; empty where _callee_fn is null.
    priv fn _arg_params(self, n: *Expressions::CallExpr, bound_recv: bool) -> [*ParamDecl] {
        var *f? = self._callee_fn(n)
        if f == &null {
            var none: [*ParamDecl]
            return none
        }

        var skip_self = n->ctor_decl != &null && isa_and_present<FunctionDecl>(n->ctor_decl)
            || n->functor_op != &null
            || bound_recv && f->is_method()
        return params_of_args(n, unwrap!(f), !skip_self)
    }

    /// Argument `a`, bound because a length check reads it as parameter `p`
    /// (_length_args), is a place: an array, which is never copied, or a
    /// record, which the call then copies, or takes by reference, as it does
    /// unbound. A record an effect after it could change (`ordered`) is the
    /// snapshot every ordered argument is.
    priv fn _length_place(self, a: *Expr, p: *ParamDecl, ordered: bool) -> bool {
        if !a->is_lvalue() {
            return false
        }

        return runtime_array_of(p->type_) != &null
            || !ordered && self.plan.synth.is_class_value(canon_unqual(a->type_))
    }

    /// An argument of `n` after argument `i` has an effect.
    priv fn _runs_after(self, n: *Expressions::CallExpr, i: usize) -> bool {
        for var j: usize = i + 1; j < n->args.size(); ++j {
            if !self.plan.synth.pure_read(n->args[j]) {
                return true
            }
        }

        return false
    }

    /// The type of the `fn` value `n` calls; null for a constructor and for a
    /// callee that names its function.
    priv fn _fn_value_type(self, n: *Expressions::CallExpr) -> *FunctionPointerType? {
        var *cal? = self.tu.strip_parens(n->callee)
        if cal == &null || n->ctor_decl != &null || self._callee_fn(n) != &null {
            return &null
        }

        return dyn_cast_if_present<FunctionPointerType>(
            canon_unqual(cal->type_),
        )
    }

    /// Argument `i` of `n`, `a` as _hoist left it, is lent to its parameter or
    /// taken over by it (SeqPlan::passed), `lent` being lent_args(n). A callee
    /// nothing is known of may take it as `const`, which shows only in a
    /// result that can point into it.
    priv fn _passed(self, n: *Expressions::CallExpr, const lent: [u8], i: usize, a: *Expr?) {
        var refers = if (i < lent.size()) => (lent[i] != 0) else => self.plan.leaves_address(n)
        self.plan.passed(a, refers || self.plan.only_lent(n->args[i]))
    }

    /// Per positional argument of `n`: whether its parameter refers to the
    /// argument's own object. As lref_params with `borrows`, and through a
    /// `fn` value too, whose type says which are passed by reference. It does not
    /// say which of the others the function takes as `const`: those count where
    /// the result can point into the argument, and so does a `@move` one, whose
    /// function takes the value but not the object.
    pub fn lent_args(self, n: *Expressions::CallExpr, moves: bool = true) -> [u8] {
        var points = self.plan.leaves_address(n)
        var held = self.lref_params(
            n,
            self.member_recv(n) != &null,
            true,
            moves && points,
        )

        var *fp? = self._fn_value_type(n)
        if fp == &null {
            return held
        }

        for var i: usize = 0; i < fp->params.size() && i < fp->modes.size(); ++i {
            var pass = Speller::param_pass(
                fp->params[i],
                fp->modes[i],
                false,
                false,
                1,
            )

            var *pt? = canon_unqual(fp->params[i])
            var by_ref = pass == ParamPass::RRef
                || pass == ParamPass::Ref
                || pass == ParamPass::Wrapped
            var refers = by_ref && (points || fp->modes[i] == ParamMode::Inout)
                || isa_and_present<CXXLValueRefType>(pt)
                || isa_and_present<CXXRValueRefType>(pt)
            held.push(
                (refers && (moves || fp->modes[i] != ParamMode::Move)) as u8,
            )
        }

        return held
    }

    /// The `U?` that argument `i` of `n`, `e`, becomes on its way into a
    /// parameter that refers to it (`f(D())` with `const d: D?`): an object of
    /// its own, which is what the parameter refers to. Null where `e` is the
    /// parameter's type already, and for a string literal, whose bytes are
    /// static.
    pub fn wrapped_to(self, n: *Expressions::CallExpr, i: usize, e: *Expr) -> *Type? {
        var *f?    = self._callee_fn(n)
        var params = self._arg_params(n, self.member_recv(n) != &null)
        if f == &null || i >= params.size() || params[i]->is_pack || params[i]->type_ == &null {
            return &null
        }

        var *lit? = self.tu.strip_parens(e)
        var *pt?  = unwrap!(params[i]->type_)->canonical
        if self.tu.nullable_inner(canon_unqual(pt)) == &null
            || isa_and_present<StringLiteralExpr>(lit)
            || isa_and_present<NullLiteralExpr>(lit) {
            return &null
        }

        var *recv? = if (n->ctor_decl != &null) => (n->type_)
                     else => panic_call_receiver(&self.tu, n, f)
        var *from? = self.tu.as_value(e->type_)
        var *to?   = canon_unqual(panic_call_type(&self.tu, unwrap!(f), n, recv, pt))
        return if (from == &null || self.tu.nullable_inner(from) != &null) => (&null) else => to
    }

    /// `e` as the `to` wrapped_to says it becomes.
    pub fn wrapped(self, e: *Expr, to: *Type?) -> *Expr {
        var *c = cast<Expressions::TypeCastExpr>(
            self.plan.synth.cast_to(
                e->range,
                e,
                to,
                Expressions::CastMode::Default,
            ),
        )

        c->nullable_wrap = true
        return c
    }

    /// Operand `e` bound ahead of its node, in `stmts`; returns what reads
    /// it. The temporaries it needs kept alive and a bit-field place are
    /// this pass's; the binding itself is SeqPlan::hoist_value's.
    priv fn _hoist(self,
                   e:        *Expr,
                   stmts:    *ListBuilder<*Stmt>,
                   consumed: bool,
                   place:    bool,
                   late:     bool = false) -> *Expr {
        self._blocks = true
        // `&x` for an `inout` parameter: the marker stays, its place is bound.
        var *mk? = dyn_cast<Expressions::UnaryOperatorExpr>(e)
        if mk != &null && mk->is_mode_marker {
            mk->operand = self._hoist(mk->operand, stmts, false, true, late)
            return e
        }

        // A block holding a temporary its value points into
        // (`({ R t = make(); first(t) })`) bound to a local here would end
        // `t` at its own `}`, before this block reads through the local, and
        // so would a place read through one (`*({ .. })`). Its statements run
        // here instead, ahead of the binding, in the same order, and its
        // value, or the place, is what is bound.
        var *tb? = self._through(e)
        if tb != &null {
            var nb = tb->body->body.size()
            for var i: usize = 0; i + 1 < nb; ++i {
                stmts->push(tb->body->body[i])
            }

            self._held_temp = true
            return self._hoist(self._opened(e, unwrap!(tb)), stmts, consumed, place, late)
        }

        if late && self.plan.late_operand(e, place) {
            return self.plan.hoist_value(e, stmts, consumed, place, "ord", true)
        }

        // An array literal is bound by its elements (SeqPlan::array_literal),
        // each through here: it may hold temporaries of its own to keep.
        var al: *Expressions::ListLiteralExpr? = null
        if !place {
            al = self.plan.array_literal(e)
        }

        // `[x; N]` builds every element from `x` in place: bound ahead it
        // would run once (SeqPlan::hoist_value).
        if al != &null && unwrap!(al)->repeat_count != &null {
            return e
        }

        if al != &null {
            for var i: usize = 0; i < al->elements.size(); ++i {
                var **slot = al->elements.get(i)
                if !is_null_addr(*slot) && !self.plan.fixed(*slot) {
                    *slot = self._hoist(*slot, stmts, true, false)
                    self.plan.passed(*slot, false)
                }
            }

            return e
        }

        // A pointer or reference read off a record PRVALUE's method
        // (`make().first(1)`, a builder's `-> unsafe *Self`) points into that
        // temporary, which a local bound here would end at its own `;`, before
        // the rest of the statement runs through the pointer. The prvalue is
        // bound first, by value (elided), so it lives to the end of the block
        // the bindings open; the chain then reads off that local.
        if e->type_ != &null
            && self.plan.pointer_typed(e)
            && self.plan.extend_receiver_temp(e, stmts, "ord") {
            self._bound_temp = true
        }

        // A temporary `e` hands to a reference parameter (`Twine(sref(f".."))`:
        // the string sref views, the StringRef Twine holds) would end at the
        // `;` of the local `e` is bound to below, while that local still
        // points into it. Bound first, each lives to the end of the block.
        if !place && e->type_ != &null {
            self._pin_borrowed(e, stmts)
        }

        // A lane place: the vector is bound as a place, then the index, and the
        // lane is stepped to again over them (a reference to a lane is
        // refused, CL001E).
        if place && self.plan.lane_elem(e) {
            var *ls = cast<Expressions::SubscriptExpr>(unwrap!(self.tu.strip_parens(e)))
            ls->base = self._hoist(ls->base, stmts, false, true)
            if !self.plan.fixed(ls->index) {
                ls->index = self.plan.bound_index(
                    ls->index,
                    ls->base,
                    stmts,
                    "ord",
                )
            }

            return e
        }

        // An array inside a temporary (`make().xs`): an array is never a
        // local, and a pointer to its first element would outlive it, so the
        // object is bound and the field stepped to again from that.
        var *af? = dyn_cast_if_present<ChainExpr>(self.tu.strip_parens(e))
        if af != &null
            && !e->is_lvalue()
            && af->base != &null
            && !unwrap!(af->base)->is_lvalue()
            && e->type_ != &null
            && isa_and_present<FixedArrayType>(canon_unqual(e->type_)) {
            var *at = unwrap!(af)
            while true {
                var *up? = dyn_cast_if_present<ChainExpr>(
                    self.tu.strip_parens(at->base),
                )

                if up == &null || up->base == &null || unwrap!(up->base)->is_lvalue() {
                    break
                }

                at = unwrap!(up)
            }

            at->base = self._hoist(unwrap!(at->base), stmts, false, false)
            if !place {
                return e
            }
        }

        // A bit-field place: no reference binds it, so its OBJECT is bound
        // (a place, or the pointer it is reached through) and the field is
        // stepped to again from that.
        if place && self.plan.bitfield(e) {
            var *bc = cast<ChainExpr>(unwrap!(self.tu.strip_parens(e)))
            bc->base = self._hoist(
                unwrap!(bc->base),
                stmts,
                false,
                unwrap!(bc->base)->is_lvalue() && !self.plan.pointer_typed(bc->base),
            )

            return e
        }

        return self.plan.hoist_value(e, stmts, consumed, place, "ord")
    }

    /// `e`'s borrowed temporaries for _hoist: a record prvalue an argument
    /// of the call `e` (any depth through arguments) passes to a parameter
    /// that can keep a reference to it (lref_params' `borrows`) is bound to
    /// its own local in `stmts` and passed on as an rvalue, inner ones
    /// first. Every operand evaluated before one is bound ahead of it, in
    /// order, so nothing runs earlier than it did.
    priv fn _pin_borrowed(self, e: *Expr?, stmts: *ListBuilder<*Stmt>) {
        // an eval call on constants runs at compile time: no temporary of
        // its outlives it, and a local bound here is no constant (CL001E)
        if LowerSynth::constant_value(e) || !self._pins(e, false) {
            return
        }

        var *n? = dyn_cast_if_present<Expressions::CallExpr>(
            self.tu.strip_parens(e),
        )

        var recv = self.member_recv(unwrap!(n))
        var held = self.lent_args(unwrap!(n), false)
        var lent = self.lent_args(unwrap!(n))
        var last = usize::MAX
        for var i: usize = 0; i < n->args.size(); ++i {
            if self._pins(n->args[i], i < held.size() && held[i] != 0) {
                last = i
            }
        }

        if last == usize::MAX {
            return
        }

        // The operands up to the last pinned one, a pinned one counting as an
        // effect: the plan binds what runs before it.
        var ops:    [*Expr]
        var places: [u8]
        self._call_operands(unwrap!(n), recv, &ops, &places)
        var k            = if (recv != &null) => (1 as usize) else => 0
        var forced: [u8]
        for var i: usize = 0; i < k + last + 1; ++i {
            forced.push(
                (i >= k && self._pins(ops[i], i - k < held.size() && held[i - k] != 0)) as u8,
            )
        }

        ops.truncate(k + last + 1)
        places.truncate(k + last + 1)
        // A null operand stops the plan short: nothing is moved then.
        var hoist: [u8]
        self.plan.plan(&ops, &hoist, &places, &forced)
        if hoist.size() != ops.size() {
            return
        }

        if recv != &null && hoist[0] != 0 {
            recv->base = self._hoist(unwrap!(recv->base), stmts, false, places[0] != 0)
        }

        var args = self.list_builder<*Expr>()
        for var i: usize = 0; i < n->args.size(); ++i {
            var *a = n->args[i]
            if is_null_addr(a) || i > last {
                args.push(a)
                continue
            }

            if forced[k + i] != 0 {
                self._pin_borrowed(a, stmts)
                if i < held.size() && held[i] != 0 && self.plan.record_prvalue(a) {
                    a = self.plan.moved(self.plan.bind(a, stmts, "ord"))
                    self._passed(unwrap!(n), lent, i, a)
                    self._bound_temp = true
                }
            } else if hoist[k + i] != 0 {
                a = self._hoist(a, stmts, true, places[k + i] != 0)
                self._passed(unwrap!(n), lent, i, a)
            }

            args.push(a)
        }

        args.freeze_into(&n->args)
    }

    /// Argument `a` (passed to a parameter that can keep a reference to it
    /// when `by_ref`) is, or holds in its own arguments, a temporary
    /// _pin_borrowed binds. Only through a call whose result can hold a
    /// reference (a pointer, a reference, a class value: `Twine(sref(s))`):
    /// an `i32` result cannot outlive what its arguments borrow, and their
    /// temporaries end after it is computed, with the local's own `;`.
    priv fn _pins(self, a: *Expr?, by_ref: bool) -> bool {
        if a == &null {
            return false
        }

        if by_ref && self.plan.record_prvalue(a) {
            return true
        }

        var *c? = dyn_cast_if_present<Expressions::CallExpr>(
            self.tu.strip_parens(a),
        )

        if c == &null || c->is_poisoned() || SequenceLowering::dependent_result(unwrap!(c)) {
            return false
        }

        if c->type_ == &null
            || !self.plan.pointer_typed(c)
                && !self.plan.synth.is_class_value(canon_unqual(c->type_)) {
            return false
        }

        var held = self.lent_args(unwrap!(c), false)
        for var i: usize = 0; i < c->args.size(); ++i {
            if self._pins(c->args[i], i < held.size() && held[i] != 0) {
                return true
            }
        }

        return false
    }

    /// `n`'s operands in evaluation order, and per operand whether it is a
    /// place. The receiver of `x.m(...)` is operand zero; an extension
    /// call's is argument zero, ExtensionLowering having moved it there.
    /// The receiver object is a place; a pointer it is reached through is a
    /// value, read once. A receiver reached through an imported `T&`
    /// (`info.getSM().loc(x)`) is the referee itself, not a pointer: copied,
    /// it would snapshot a record that may not be copyable. An lvalue
    /// argument for an imported `T&` or an `inout` parameter is a place.
    priv fn _call_operands(self,
                           n:      *Expressions::CallExpr,
                           recv:   *ChainExpr?,
                           ops:    *[*Expr],
                           places: *[u8]) {
        if recv != &null {
            ops->push(unwrap!(recv->base))
            places->push(self.plan.recv_place(unwrap!(recv->base)) as u8)
        }

        var lrefs = self.lref_params(n, recv != &null)
        for var i: usize = 0; i < n->args.size(); ++i {
            ops->push(n->args[i])
            places->push(
                (!is_null_addr(n->args[i])
                    && n->args[i]->is_lvalue()
                    && i < lrefs.size()
                    && lrefs[i] != 0) as u8,
            )
        }
    }

    /// The receiver chain of `x.m(...)`, null for a free or `::` call.
    pub fn member_recv(self, n: *Expressions::CallExpr) -> *ChainExpr? {
        if is_null_addr(n->callee) || !isa<ChainExpr>(n->callee) {
            return &null
        }

        var *ch = cast<ChainExpr>(n->callee)
        if ch->base == &null
            || ch->steps.size() == 0
            || ch->steps.get(0)->access_kind == ChainExpr::AccessKind::ColonColon {
            return &null
        }

        return ch
    }

    /// `e` is a prvalue of a builtin type with no lang item (one that is no
    /// class, such as `string`) or of a pointer type.
    priv fn _scalar_prvalue(self, e: *Expr?) -> bool {
        if e == &null || e->is_lvalue() || self.plan.materialized(e) || e->type_ == &null {
            return false
        }

        return self.plan.synth.is_scalar(canon_unqual(e->type_))
    }

    /// `n`, an lvalue, after the bindings in `stmts`: as a statement the
    /// node itself ends the block; used as a value or a place, the block
    /// yields its address and is dereferenced, so it stays an lvalue.
    priv fn _close_lvalue(self, n: *Expr, stmts: *ListBuilder<*Stmt>, as_stmt: bool) -> *Expr {
        var *vt? = canon_unqual(n->type_)
        if as_stmt
            && self.tu.record_decl(vt) == &null
            && self.tu.nullable_inner(vt) == &null
            && (vt == &null || !vt->is_dependent()) {
            stmts->push(ExpressionStmt::create(self.ctx, n->range, n))
            return self.plan.synth.stmt_expr(n, &*stmts, n->type_)
        }

        // A record (a `T?` is one), or a type that depends on a parameter and
        // is a record at some instance.
        if as_stmt {
            return self.plan.synth.store_stmts(n, &*stmts)
        }

        var *pt? = self.sc->types->pointer(n->type_)
        var *addr = Expressions::UnaryOperatorExpr::create(
            self.ctx,
            n->range,
            n,
            self.plan.synth.punct(n->range, TokenKind::OpAmp),
            Expressions::UnaryOperatorExpr::Fix::Prefix,
        )

        addr->type_          = pt
        addr->value_category = Expr::ValueCategory::RValue
        stmts->push(ExpressionStmt::create(self.ctx, n->range, addr))

        var *blk = self.plan.synth.stmt_expr(n, &*stmts, pt)
        var *d = Expressions::UnaryOperatorExpr::create(
            self.ctx,
            n->range,
            blk,
            self.plan.synth.punct(n->range, TokenKind::OpStar),
            Expressions::UnaryOperatorExpr::Fix::Prefix,
        )

        d->type_          = n->type_
        d->value_category = Expr::ValueCategory::LValue
        return d
    }

    ///   Shape::Rect { h: g(), w: f() }
    /// ->
    ///   ({ i32 __kairo_ord0 = g(); i32 __kairo_ord1 = f(); Shape::Rect { w: __kairo_ord1, h: __kairo_ord0 }; })
    ///
    /// With no effect among the fields, a field that has an order to keep
    /// against a move among them is still bound, as in a designated
    /// initializer (_move_ordered); the rest stay where they are.
    fn transform_variant_init_expr(self, n: *Expressions::VariantInitExpr) -> *Expr {
        var *out = ASTWriter<SequenceLowering>::transform_variant_init_expr(
            self,
            n,
        )

        if n->is_poisoned() || n->type_ == &null {
            return out
        }

        var count    = n->fields.size()
        var in_order = true
        var impure   = false
        for var i: usize = 0; i < count; ++i {
            var **slot = n->fields.get(i)
            *slot = unwrap!(self._copied(*slot))
            if (n->source_order[i] as usize) != i {
                in_order = false
            }

            if !self.plan.synth.pure_read(n->fields[i]) {
                impure = true
            }
        }

        if in_order {
            return out
        }

        // Every field must have a type to declare its local with.
        for var i: usize = 0; i < count; ++i {
            if n->fields[i]->type_ == &null {
                return out
            }
        }

        var order = self.plan.synth.written_order(n)
        var moves = SeqMoves()
        for var k: usize = 0; k < order.size(); ++k {
            self._scan_operand(&moves, k, n->fields[order[k]])
        }

        var any          = impure
        var binds:  [u8]
        var pinned: [u8]
        var free:   [u8]
        for var k: usize = 0; k < order.size(); ++k {
            var *v = n->fields[order[k]]
            var mo = self._move_ordered(&moves, k, v)
            any = any || mo
            binds.push(if (impure || mo) => (1 as u8) else => (0 as u8))
            pinned.push(
                if (self._built_in_place(v->type_) || self._repeats_in_place(v)) => (1 as u8)
                else => (0 as u8),
            )

            free.push(if (self.plan.fixed(v)) => (1 as u8) else => (0 as u8))
        }

        if !any {
            return out
        }

        var kept = self._keep_in_place(pinned, free, order, &binds)
        if kept.size() > 0 && kept[0] != usize::MAX {
            self._report_pinned(
                n->fields[order[kept[0]]]->range,
                n->fields[order[kept[1]]]->range,
                false,
                null,
                false,
                self._repeats_in_place(n->fields[order[kept[0]]])
                    || self._repeats_in_place(n->fields[order[kept[1]]]),
            )

            // still out of order: SequenceCheck would take it for a missed
            // binding and ICE, so it skips the node
            n->poison()
            out->poison()
            return out
        }

        var stmts = self.list_builder<*Stmt>()
        var bound = llvm::SmallVector<*Expr, 8>()
        // One placeholder per field: the written order rebinds each slot
        // it binds below, and a field left where it is keeps its own.
        for var i: usize = 0; i < count; ++i {
            bound.push_back(n->fields[i])
        }

        for var k: usize = 0; k < order.size(); ++k {
            var i = order[k]
            if binds[k] == 0 {
                continue
            }

            bound[i] = self._hoist(n->fields[i], &stmts, true, false)
            self.plan.passed(bound[i], false)
        }

        return self.plan.synth.variant_over(
            n,
            Slice<const *Expr>(bound.data(), bound.size()),
            &stmts,
        )
    }

    /// A call whose result is a reference (an lvalue or xvalue: an
    /// imported `T&` / `T&&` return). This pass leaves its arguments in
    /// C++'s order (_result_sequenceable), and SequenceCheck skips it: the reference may name an
    /// argument, and an argument bound ahead of the call dies with the
    /// statement expression. The one known hole in the invariant; ordering
    /// these needs the bound arguments to live to the end of the enclosing
    /// full-expression.
    /// A call in a generic body whose own result C++ decides per instance
    /// (no type, or a dependent one: a duck member call, an imported
    /// template's): left in C++'s order, since a statement expression would
    /// turn a reference result into a copy. One with a known result (a
    /// witness `==`'s bool) is ordered like any call. SequenceCheck exempts
    /// exactly these.
    static fn dependent_result(n: *Expressions::CallExpr) -> bool {
        if !n->is_instantiation_dependent() {
            return false
        }

        var *t? = n->type_
        return t == &null || t->is_dependent() || t->is_instantiation_dependent()
    }

    /// `t` is a generic parameter or a witness's member type.
    static fn dependent_type(t: *Type?) -> bool {
        if t == &null || t->canonical == &null {
            return false
        }

        var *c? = canon_unqual(t->canonical)
        return c != &null
            && (c->kind == TypeKind::GenericParamType || c->kind == TypeKind::AssocType)
    }

    /// `e` as what an arm of a `try` puts into the slot of its value
    /// (PanicLowering::_slot_put), else null. Not the error put into the slot
    /// the `catch` arms read: it is a `Panic`, whose payload is computed by
    /// the put, so what that makes ends with the put.
    pub fn slot_put(self, e: *Expr?) -> *Expressions::PanicOpExpr? {
        var *p? = dyn_cast_if_present<Expressions::PanicOpExpr>(e)
        if p == &null || p->which != Expressions::PanicOp::SlotPut || p->slot == &null {
            return &null
        }

        return if (self.tu.is_lang(unwrap!(p->slot)->type_, WellKnownType::Panic)) => (&null)
               else => p
    }

    static fn ref_result(n: *Expressions::CallExpr) -> bool {
        if n->value_category == Expr::ValueCategory::LValue
            || n->value_category == Expr::ValueCategory::XValue {
            return true
        }

        var *t? = n->type_
        return t != &null && (isa<CXXLValueRefType>(t) || isa<CXXRValueRefType>(t))
    }

    /// A statement expression is a prvalue of its last statement's type.
    /// A record prvalue is fine: the block's last expression initializes
    /// the block's result, and that the object it initializes, both from a
    /// prvalue of the same type, so C++17's guaranteed elision builds the
    /// record straight in its destination: clang accepts it for a type
    /// with deleted copy and move. A reference result (an imported `T&` /
    /// `T&&` return) keeps C++'s order: it may name an argument (`std::min`
    /// returns one of its `const T&` parameters), and a bound argument is a
    /// local of the block, dead once the block yields the reference.
    /// SequenceCheck exempts exactly these (ref_result).
    priv fn _result_sequenceable(self, n: *Expressions::CallExpr) -> bool {
        if SequenceLowering::ref_result(n) {
            return false
        }

        return true
    }
}

/// The temporaries of one expression, met in the order they are made:
/// `found` when a block inside it would end one before the expression ends,
/// and, given `out`, each built in storage `out` declares instead
/// (SequenceLowering::_whole). A temporary is a value only borrowed where it
/// is used: a receiver, an argument its parameter binds, an operand of a
/// builtin operator, a local a lowering binds such an operand to. An argument
/// passed by value is its parameter's, which ends when the call returns.
/// Closures, and blocks the source wrote, hold statements of their own.
pub class StmtTemps derives ASTWriter<StmtTemps> {
    priv var _seq: *SequenceLowering
    priv var _out: *[*Stmt]?
    /// How many blocks that end what is made in them the walk is inside.
    pub var inner: u32  = 0
    pub var found: bool = false
    /// The value the innermost statement being walked leaves can hold an
    /// address, so it can point into a temporary of that statement.
    priv var _read: bool = false
    /// As `_read`, into an array: a `string` holds bytes of its own or
    /// static ones.
    priv var _view: bool = false
    /// The walk is in the value of a local of a lowering's inner block,
    /// whose own value can hold an address into an array when
    /// `_inner_view`. A slice literal bound there ends with that block
    /// (ListStorage::Extended), unlike one that is a `var`'s.
    priv var _inner:      bool = false
    priv var _inner_view: bool = false

    fn StmtTemps(self, seq: *SequenceLowering, out: *[*Stmt]?) {
        self._seq = seq
        self._out = out
        self.ctx  = seq->ctx
    }

    /// The value something after the statement or the block being walked
    /// reads has type `t`, or is a `place`
    priv fn _left(self, t: *Type?, place: bool) {
        self._read = place || self._seq->plan.holds_address(t)
        self._view = place || self._read && !self._seq->plan.tu.is_string(t)
    }

    /// `read` of the temporary `e` (SequenceLowering::ends_seen). An array
    /// whose elements have no destructor is only bytes: C++'s own temporary
    /// will do unless a block inside the statement ends it.
    priv fn _read_of(self, e: *Expr?) -> bool {
        if e == &null || self._seq->plan.array_literal(unwrap!(e)) == &null {
            return self._read
        }

        return self._view && self._nested()
    }

    /// The walk is inside a block that is itself inside the expression:
    /// writing, it starts in the block around the storage.
    priv fn _nested(self) -> bool {
        return self.inner > (if (self._out == &null) => (0 as u32) else => 1)
    }

    /// The temporary `e`: itself, or the address of the storage it is built
    /// in, typed `ptr` when that is wanted in place of the object.
    priv fn _temp(self, e: *Expr?, ptr: *Type? = &null) -> *Expr? {
        if self.inner == 0 || !self._seq->ends_seen(e, self._read_of(e)) {
            return e
        }

        self.found = true
        if self._out == &null {
            return e
        }

        var *v = self._seq->slot_of(unwrap!(e), unwrap!(self._out))
        if isa_and_present<FixedArrayType>(canon_unqual(v->type_)) {
            return v
        }

        if ptr != &null {
            var *addr = self._seq->plan.synth.addr_of(v)
            addr->type_ = ptr
            return addr
        }

        // an rvalue still: a field read off it moves, and a `T&&` binds it
        return self._seq->plan.moved(v)
    }

    /// The operands of `s`, a statement of a lowering's block. A statement
    /// inside a nested `{ }` ends its own temporaries.
    pub fn operands_of(self, s: *Stmt) {
        if isa<DeclStmt>(s) {
            var *d? = dyn_cast_if_present<VariableDecl>(cast<DeclStmt>(s)->decl)
            // a place bound by value is copied out of its temporary
            if d != &null && d->init != &null {
                d->init = self._leaves(
                    d->init,
                    d->place_ref || isa_and_present<CXXLValueRefType>(canon_unqual(d->type_)),
                )
            }
        } else if isa<ExpressionStmt>(s) {
            var *x = cast<ExpressionStmt>(s)
            x->expr = unwrap!(self._leaves(x->expr, x->expr->is_lvalue()))
        } else if isa<ConditionalStmt>(s) {
            var *c = cast<ConditionalStmt>(s)
            c->cond = unwrap!(self._leaves(c->cond, false))
            self._puts(c->then_)
            self._puts(c->else_)
        } else {
            self._puts(s)
        }
    }

    /// `e`, the whole of a statement whose value something after it reads:
    /// as a place (`place`), or as a value of its type.
    priv fn _leaves(self, e: *Expr?, place: bool) -> *Expr? {
        var saved = self._read
        var view  = self._view
        self._left(if (e != &null) => (e->type_) else => &null, place)
        var *out? = self.transform_expr(e)
        self._read = saved
        self._view = view
        return out
    }

    /// The values the arms of a `try` leave in its slot
    /// (PanicLowering::_slot_put), each in a block of its own.
    priv fn _puts(self, s: *Stmt?) {
        if s == &null {
            return
        }

        if isa<CompoundStmt>(s) {
            var *b = cast<CompoundStmt>(s)
            for var i: usize = 0; i < b->body.size(); ++i {
                self._puts(b->body[i])
            }
        } else if isa<ConditionalStmt>(s) {
            var *c = cast<ConditionalStmt>(s)
            self._puts(c->then_)
            self._puts(c->else_)
        } else if isa<ExpressionStmt>(s) {
            var *p? = self._seq->slot_put(cast<ExpressionStmt>(s)->expr)
            if p != &null {
                p->operand = self._leaves(p->operand, false)
            }
        }
    }

    fn transform_type(self, t: *Type?) -> *Type? {
        return t
    }

    fn transform_expr(self, e: *Expr?) -> *Expr? {
        // Never evaluated, or evaluated by a closure or another thread.
        if e == &null
            || isa<Expressions::ClosureExpr>(e)
            || isa<Expressions::SpawnExpr>(e)
            || isa<Expressions::ThreadExpr>(e)
            || isa<Expressions::EvalExpr>(e)
            || isa<Expressions::SizeOfExpr>(e)
            || isa<Expressions::AlignOfExpr>(e)
            || isa<Expressions::OffsetOfExpr>(e)
            || isa<Expressions::TypeOfExpr>(e)
            || isa<Expressions::TypeTraitExpr>(e)
            || isa<Expressions::DefinedExpr>(e) {
            return e
        }

        if !self._seq->writes_block(e) {
            return ASTWriter<StmtTemps>::transform_expr(self, e)
        }

        // the block binds a place, or leaves a value of `e`'s type
        var saved = self._read
        var view  = self._view
        self._left(
            e->type_,
            isa<Expressions::AssignOperatorExpr>(e) || isa<Expressions::UnaryOperatorExpr>(e),
        )

        self.inner += 1
        var *out? = ASTWriter<StmtTemps>::transform_expr(self, e)
        self.inner -= 1
        self._read = saved
        self._view = view
        return out
    }

    fn transform_stmt_expr(self, n: *Expressions::StmtExpr) -> *Expr {
        if !self._seq->lowered_block(n) {
            return n
        }

        var saved      = self._read
        var view       = self._view
        var inner      = self._inner
        var inner_view = self._inner_view
        // the text of an f-string points into none of its holes
        var text = self._seq->builds_text(n)
        self._left(n->type_, false)
        self._read       = self._read && !text
        self._view       = self._view && !text
        self._inner_view = self._view
        self.inner += 1
        for var i: usize = 0; i < n->body->body.size(); ++i {
            var **slot = n->body->body.get(i)
            var *ds?   = dyn_cast<DeclStmt>(*slot)
            self._inner = ds != &null
            self.operands_of(*slot)
            if ds == &null {
                continue
            }

            var *d? = dyn_cast_if_present<VariableDecl>(ds->decl)
            if text && d != &null && self._seq->plain_text(d->init) {
                continue
            }

            if d != &null && d->place_ref {
                d->init = self._temp(d->init)
            }

            var *b? = self._seq->held_local(
                unwrap!(ds),
                self._out,
                self._read_of(if (d != &null) => (d->init) else => &null),
            )

            if b != &null {
                self.found = true
                *slot      = unwrap!(b)
            }
        }

        self.inner -= 1
        self._read       = saved
        self._view       = view
        self._inner      = inner
        self._inner_view = inner_view
        return n
    }

    fn transform_call_expr(self, n: *Expressions::CallExpr) -> *Expr {
        // an eval call on constants runs at compile time
        if n->is_poisoned() || LowerSynth::constant_value(n) {
            return n
        }

        if !is_null_addr(n->callee) {
            n->callee = unwrap!(self.transform_expr(n->callee))
            // the object whose `op ()` runs
            if n->functor_op != &null {
                n->callee = unwrap!(self._temp(n->callee))
            }
        }

        var held = self._seq->lent_args(n)

        for var i: usize = 0; i < n->args.size(); ++i {
            var **slot = n->args.get(i)
            if is_null_addr(*slot) {
                continue
            }

            *slot = unwrap!(self.transform_expr(*slot))
            // a function takes no array by value: it is borrowed
            if i < held.size() && (held[i] != 0 || self._seq->plan.array_literal(*slot) != &null) {
                *slot = self._lent(n, i, *slot)
            }
        }

        return n
    }

    /// Argument `i` of `n`, `e`, which its parameter refers to: held, and
    /// where a nullable is made of it on the way in, that is held too.
    priv fn _lent(self, n: *Expressions::CallExpr, i: usize, e: *Expr) -> *Expr {
        var *a = unwrap!(self._temp(e))
        var *to? = if (self.inner > 0) => (self._seq->wrapped_to(n, i, a)) else => &null
        if to == &null {
            return a
        }

        var *w = self._seq->wrapped(a, to)
        var *h = unwrap!(self._temp(w))
        return if (h == w) => (a) else => h
    }

    /// `[a(), b()][i()]`: the element is read out of the array.
    fn transform_subscript_expr(self, n: *Expressions::SubscriptExpr) -> *Expr {
        n->base = unwrap!(self.transform_expr(n->base))
        if self._seq->plan.array_literal(n->base) != &null {
            n->base = unwrap!(self._temp(n->base))
        }

        n->index = unwrap!(self.transform_expr(n->index))
        return n
    }

    /// The slice an array literal is viewed as.
    fn transform_implicit_boundary_cast_expr(self,
                                             n: *Expressions::ImplicitBoundaryCastExpr) -> *Expr {
        n->original = unwrap!(self.transform_expr(n->original))
        if self._seq->plan.array_literal(n->original) != &null {
            n->original = unwrap!(self._temp(n->original))
        }

        return n
    }

    fn transform_chain_expr(self, n: *ChainExpr) -> *Expr {
        if n->base != &null {
            n->base = self.transform_expr(n->base)
            if n->steps.size() > 0
                && n->steps.get(0)->access_kind != ChainExpr::AccessKind::ColonColon {
                n->base = self._temp(n->base)
            }
        }

        return n
    }

    fn transform_unary_operator_expr(self, n: *Expressions::UnaryOperatorExpr) -> *Expr {
        n->operand = unwrap!(self.transform_expr(n->operand))
        if !n->materialize {
            return n
        }

        var *a = unwrap!(self._temp(n->operand, n->type_))
        if a == n->operand {
            return n
        }

        return a
    }

    fn transform_binary_operator_expr(self, n: *Expressions::BinaryOperatorExpr) -> *Expr {
        if n->type_cmp_lhs != &null {
            return n
        }

        n->lhs = unwrap!(self.transform_expr(n->lhs))
        if n->resolved_op == &null {
            n->lhs = unwrap!(self._temp(n->lhs))
        }

        n->rhs = unwrap!(self.transform_expr(n->rhs))
        if n->resolved_op == &null {
            n->rhs = unwrap!(self._temp(n->rhs))
        }

        return n
    }

    /// `e as const T&`, the right side of a `??` read in place
    /// (CoalesceLowering::_borrowed): the reference binds the temporary.
    fn transform_type_cast_expr(self, n: *Expressions::TypeCastExpr) -> *Expr {
        n->operand = unwrap!(self.transform_expr(n->operand))
        if isa_and_present<CXXLValueRefType>(n->target) {
            n->operand = unwrap!(self._temp(n->operand))
        }

        return n
    }

    /// `[x; N]` runs `x` once per element: one storage cannot hold them.
    /// The array behind a slice literal is a temporary like any other, made
    /// once its elements are. Not the run of a pack: its values are the
    /// callee's, as an argument passed by value is.
    fn transform_list_literal_expr(self, n: *Expressions::ListLiteralExpr) -> *Expr {
        if n->repeat_count == &null {
            ASTWriter<StmtTemps>::transform_list_literal_expr(self, n)
        }

        var bound = n->storage == Expressions::ListStorage::Extended
        if self.inner == 0
            || n->type_ == &null
            || n->storage == Expressions::ListStorage::Pack
            || bound && !self._inner
            || !self._seq->plan.tu.is_slice(n->type_)
            || !self._seq->array_seen(
                n,
                if (bound) => (self._inner_view) else => self._view && self._nested(),
            ) {
            return n
        }

        self.found = true
        return if (self._out == &null) => n
               else => self._seq->slot_behind(n, unwrap!(self._out))
    }
}

/// Every expression `run`'s statement itself evaluates, with its temporaries
/// held in storage `out` declares ahead of the statement
/// (SequenceLowering::held_ahead). The statements nested in it have kept
/// their own.
pub class StmtParts derives ASTWriter<StmtParts> {
    priv var _seq: *SequenceLowering
    priv var _out: *[*Stmt]
    /// The statement goes on after its expressions have run: an `assert`
    /// prints its message, a `for` steps through its range.
    priv var _read: bool = false

    fn StmtParts(self, seq: *SequenceLowering, out: *[*Stmt]) {
        self._seq = seq
        self._out = out
        self.ctx  = seq->ctx
    }

    fn run(self, s: *Stmt) {
        self._read = !isa<ReturnStmt>(s)
        ASTWriter<StmtParts>::transform_stmt(self, s)
    }

    fn transform_stmt(self, s: *Stmt?) -> [*Stmt] {
        var same: [*Stmt]
        if s != &null {
            same.push(unwrap!(s))
        }

        return same
    }

    fn transform_expr(self, e: *Expr?) -> *Expr? {
        return if (e == &null) => e else => self._seq->held_ahead(
            unwrap!(e),
            self._out,
            self._read,
        )
    }

    fn transform_type(self, t: *Type?) -> *Type? {
        return t
    }
}

/// The post-pass half of the evaluation-order invariant, run once over the
/// whole tree right after SequenceLowering (Sema.k): every node whose
/// operands C++ evaluates in an unspecified order: a binary operator's
/// two, an assignment's place and value (C++17 even runs the value first),
/// a call's arguments, a designated or variant initializer written out of
/// declaration order, has at most one operand with an effect left, the
/// rest bound ahead of it in order. Two or more is an ordering bug
/// SequenceLowering let through: an ICE (I003E) at the node.
///
/// "Effect" is LowerSynth::pure_read, SequenceLowering's own test, so a
/// pure accessor counts as none. Not checked, because C++ already orders
/// them as Kairo does: `&&` / `||`, shifts and a builtin subscript (C++17
/// sequences the left operand first), a braced initializer in declaration
/// order, a call's receiver against its arguments (the postfix expression
/// is sequenced first; `recv_last` is the one exception, checked), and the
/// compound assignments EmitIR orders itself (SequenceLowering::
/// wrap_ordered; a duck-generic place, which EmitIR::_dep_update binds
/// first). Three known holes are exempt too, because a statement expression
/// cannot order them without changing them: a call with a reference result
/// (SequenceLowering::ref_result), a generic call whose result C++ decides
/// per instance (dependent_result), and the call that builds a base, which
/// is no expression to EmitIR but known by its shape (base_init_ctor_of).
/// shortcut: a base's arguments run in the target's own order, last first
/// under the Microsoft C++ ABI; EmitIR has to brace them there
pub class SequenceCheck derives RecursiveASTVisitor<SequenceCheck> {
    pub var  sc:    *SemaContext
    priv var tu:    TypeUtil
    priv var synth: LowerSynth

    fn SequenceCheck(self, sc: *SemaContext) {
        self.sc    = sc
        self.tu    = TypeUtil(sc)
        self.synth = LowerSynth(sc)
    }

    fn run(self) {
        self.sc->begin_lower(LowerStep::SequenceCheck)
        self.run(self.sc->tu)
    }

    priv fn _fx(self, e: *Expr?, named: bool = false) -> u32 {
        if e == &null || self.synth.pure_read(e, named) {
            return 0
        }

        return 1
    }

    priv fn _skip(self, n: *Expr?) -> bool {
        return n == &null || n->is_poisoned()
    }

    /// The values in a type are constants: they run in the compiler, where no
    /// order shows, and SequenceLowering leaves them as written. Only the
    /// length of a runtime array runs with the program.
    fn visit_type(self, t: *Type) -> bool {
        var *fa? = dyn_cast<FixedArrayType>(t)
        return fa != &null && fa->runtime_extent
    }

    priv fn _fail(self, n: *Expr, const what: string, k: u32) {
        codegen_ice(
            self.sc->ctx,
            n->range,
            f"SequenceCheck: {what} has {k} operands with an effect in an order C++ leaves unspecified, and SequenceLowering left them unbound (Kairo evaluates left to right)",
        )
    }

    fn visit_binary_operator_expr(self, n: *Expressions::BinaryOperatorExpr) -> bool {
        if self._skip(n) {
            return true
        }

        var k = n->op_token.kind
        if k == TokenKind::OpAmpAmp || k == TokenKind::OpPipePipe || n->type_cmp_lhs != &null {
            return true
        }

        if k == TokenKind::OpLessLess || k == TokenKind::OpGreaterGreater {
            return true
        }

        // the right side first: the left one is the long side of a chain
        if self._fx(n->rhs) != 0 && self._fx(n->lhs) != 0 {
            self._fail(n, "a binary operator", 2)
        }

        return true
    }

    fn visit_assign_operator_expr(self, n: *Expressions::AssignOperatorExpr) -> bool {
        if self._skip(n) || is_null_addr(n->lhs) || n->lhs->type_ == &null {
            return true
        }

        if SequenceLowering::wrap_ordered(n, &self.tu) {
            return true
        }

        if n->op_token.kind != TokenKind::OpEqual
            && SequenceLowering::dependent_type(n->lhs->type_) {
            return true
        }

        var c = self._fx(n->lhs, true) + self._fx(n->rhs)
        if c >= (2 as u32) {
            self._fail(n, "an assignment", c)
        }

        if c == (1 as u32) && SequenceLowering::target_first(n, &self.synth) {
            self._fail(n, "an assignment whose place runs after its value", c)
        }

        return true
    }

    fn visit_call_expr(self, n: *Expressions::CallExpr) -> bool {
        if self._skip(n) {
            return true
        }

        if SequenceLowering::ref_result(n)
            || SequenceLowering::dependent_result(n)
            || base_init_ctor_of(n) != &null {
            return true
        }

        var c: u32 = 0
        for var i: usize = 0; i < n->args.size(); ++i {
            c += self._fx(n->args[i])
        }

        if n->recv_last {
            var *ch? = dyn_cast<ChainExpr>(n->callee)
            if ch != &null && ch->base != &null {
                c += self._fx(ch->base)
            }
        }

        if c >= (2 as u32) {
            self._fail(n, "a call", c)
        }

        return true
    }

    fn visit_named_initializer_expr(self, n: *Expressions::NamedInitializerExpr) -> bool {
        if self._skip(n) || n->type_ == &null {
            return true
        }

        self._check_fields(n, n->fields)
        return true
    }

    /// One SequenceLowering orders (LowerSynth::orders_fields); the rest
    /// run in declaration order.
    fn visit_anon_initializer_expr(self, n: *Expressions::AnonInitializerExpr) -> bool {
        if self._skip(n) || !LowerSynth::orders_fields(n, n->fields) {
            return true
        }

        self._check_fields(n, n->fields)
        return true
    }

    priv fn _check_fields(self, n: *Expr, fields: FrozenList<Expressions::InitField>) {
        // Built field by field, each field is a statement of its own.
        if Expressions::raw_ordered(n) || !self.synth.out_of_order(n, fields) {
            return
        }

        var c:  u32  = 0
        var fx: [u8]
        for var i: usize = 0; i < fields.size(); ++i {
            var e = self._fx(fields.get(i)->value)
            c += e
            fx.push(e as u8)
        }

        if c < (2 as u32) {
            return
        }

        // A dependent one is out of order for some declaration that may
        // serve it; fields left in place (SequenceLowering::_keep_in_place)
        // run as written when every declaration orders them as written.
        var *t? = n->type_
        if t != &null
            && (t->is_dependent() || t->is_instantiation_dependent())
            && self.synth.marked_run_as_written(n, fields, fx) {
            return
        }

        self._fail(n, "an initializer written out of declaration order", c)
    }

    fn visit_variant_init_expr(self, n: *Expressions::VariantInitExpr) -> bool {
        if self._skip(n) {
            return true
        }

        var in_order = true
        for var i: usize = 0; i < n->source_order.size(); ++i {
            if (n->source_order[i] as usize) != i {
                in_order = false
            }
        }

        if in_order {
            return true
        }

        var c: u32 = 0
        for var i: usize = 0; i < n->fields.size(); ++i {
            c += self._fx(n->fields[i])
        }

        if c >= (2 as u32) {
            self._fail(
                n,
                "a variant payload written out of declaration order",
                c,
            )
        }

        return true
    }
}
