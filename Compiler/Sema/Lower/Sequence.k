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
///     header still runs per iteration. Its block is also the scope of every
///     temporary an argument needs, which is what lets a slice literal be
///     hoisted at all (see LowerSynth::mark_extended).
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
import AST::Context::DeclContext::DeclContextKind
import AST::DeclFacts::{
    decl_bases,
    decl_fields,
    decl_is_ctor,
    decl_is_imported,
    decl_stored_fields,
}
import AST::Kind::ExprKind::ExprKind
import AST::Kind::TypeKind::TypeKind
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
    ClassDecl,
    EnumDecl,
    EnumVariantDecl,
    FieldDecl,
    FunctionDecl,
    LocalDtor,
    ParamDecl,
    StorageClass,
    StructDecl,
    VariableDecl,
}
import AST::Node::Expressions
import AST::Node::PrimaryExpressions::{
    ChainExpr,
    NamedIdentExpr,
}
import AST::Node::Statements::{
    CompoundStmt,
    DeclStmt,
    ExpressionStmt,
    ReturnStmt,
}
import AST::Node::Types::{
    CXXLValueRefType,
    CXXRValueRefType,
    FixedArrayType,
    FunctionPointerType,
    PointerType,
}
import AST::ParamMode::ParamMode
import AST::Visitor::ASTWriter::{
    ASTWriter,
    ListBuilder,
}
import AST::Visitor::RecursiveASTVisitor::RecursiveASTVisitor
import Codegen::CodegenICE::codegen_ice
import Codegen::Spell::Spell::Speller
import Diagnostic::Code::DiagCode
import Diagnostic::Registry::DiagID
import Location::SourceRange::SourceRange
import Optimize::LocalDisposition::{
    disarm_storage_refusal,
    names_cxx_member_type,
}
import Sema::Check::ClassLifecycle::{
    cannot_copy,
    cannot_move,
    moves_on_pass,
}
import Sema::Lower::LowerStep::LowerStep
import Sema::Lower::LowerSynth::LowerSynth
import Sema::SemaContext::{
    SemaContext,
    SemaPhase,
}
import Sema::Type::TypeUtil::TypeUtil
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
priv fn _moved_place(e: *Expr) -> *Expr? {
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
        var *p? = _moved_place(n)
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
    /// parallel to `ops` when given.
    pub fn plan(self, ops: *[*Expr], hoist: *[u8], places: *[u8], forced: *[u8]? = null) -> bool {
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
        var last = n
        while last > 1 && !self._effect((*ops)[last - 1], forced, last - 1) {
            last -= 1
        }

        if last < 2 {
            return false
        }

        last -= 1

        // a write by name only matters to a pure operand ahead of the last
        // effect; none, no scan
        var reader = false
        for var i: usize = 0; i < last; ++i {
            if !self._effect((*ops)[i], forced, i) {
                reader = true
            }
        }

        var saved = if (reader) => (self.beside(*ops)) else => self._beside.copy()
        var any = false
        for var i: usize = 0; i < last; ++i {
            var *e = (*ops)[i]
            var st = if ((*places)[i] != 0) => (self.place_moves(e)) else => self.reads_state(e)
            var h = self._effect(e, forced, i) || st
            (*hoist)[i] = h as u8
            if h {
                any = true
            }
        }

        self.end_beside(saved)
        return any
    }

    priv fn _effect(self, e: *Expr, forced: *[u8]?, i: usize) -> bool {
        return !self.synth.pure_read(e)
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
        if e == &null || e->type_ == &null {
            return true
        }

        var *c? = canon_unqual(e->type_)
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

        // As EmitIR::_is_local: no semantic scope is a body's own local.
        var *dc? = d->semantic_dc
        if dc != &null
            && !isa<ParamDecl>(d)
            && !dc->is_function()
            && dc->dc_kind != DeclContextKind::Block
            && dc->dc_kind != DeclContextKind::Lambda {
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
    /// field (`consumed`) is moved into it.
    pub fn hoist_value(self,
                       e:          *Expr,
                       stmts:      *ListBuilder<*Stmt>,
                       consumed:   bool,
                       place:      bool,
                       const hint: string) -> *Expr {
        // `&x` for an `inout` parameter: the marker stays, its place is bound.
        var *mk? = dyn_cast<Expressions::UnaryOperatorExpr>(e)
        if mk != &null && mk->is_mode_marker {
            mk->operand = self.hoist_value(
                mk->operand,
                stmts,
                false,
                true,
                hint,
            )

            return e
        }

        // An array literal: its elements, the ones that are not the same
        // value wherever they run.
        var al: *Expressions::ListLiteralExpr? = null
        if !place {
            al = self.array_literal(e)
        }

        // `[x; N]` builds every element from `x` in place: bound ahead it
        // would run once. shortcut: its order against effects beside it is
        // the backend's argument order, give `x` a binding of its own only
        // if that ever has to be fixed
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
        var borrow = !place
            && e->is_lvalue()
            && !self.materialized(e)
            && e->type_ != &null
            && !unwrap!(e->type_)->is_dependent()
            && !unwrap!(e->type_)->is_instantiation_dependent()
            && (moves_on_pass(self.synth.sc, e->type_) || cannot_copy(self.synth.sc, e->type_))
        if (place || borrow)
            && e->is_lvalue()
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
        // of a dependent type: copied as `auto`, the type C++ deduces.
        var pv   = e->type_ != &null && !self.materialized(e)
        var *pc? = if (pv) => (canon_unqual(e->type_)) else => &null
        var record = pc != &null
            && pc->kind == TypeKind::RecordType
            && !isa_and_present<EnumDecl>(cast<RecordType>(pc)->decl)
        var scalar = pc != &null && (isa<BuiltinType>(pc) || isa<PointerType>(pc))
        if pv
            && !record
            && (!scalar || unwrap!(e->type_)->is_dependent() || unwrap!(e->type_)->is_instantiation_dependent()) {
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

    /// Argument `a`, bound ahead of its call, is a place (hoist_value):
    /// an lvalue for a parameter that takes it by reference (`lref`,
    /// lref_param), so the callee binds the object (a snapshot would hand
    /// it a copy: a deleted copy constructor at clang, or writes lost on a
    /// copy), or a call returning an imported `T&`, so the referent is
    /// passed on (an `auto` snapshot of `llvm::outs()` copies a
    /// non-copyable raw_fd_ostream into a `raw_ostream&` parameter).
    pub fn arg_place(self, a: *Expr, lref: bool) -> bool {
        return a->is_lvalue()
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

    fn transform_function_decl(self, n: *FunctionDecl) -> [*Decl] {
        var saved      = self.plan.enter_fn(n)
        var *saved_fn? = self._fn
        self._fn = n
        var out = ASTWriter<SequenceLowering>::transform_function_decl(self, n)
        self._fn = saved_fn
        self.plan.leave_fn(saved)
        return out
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
        vd->init = self._lift_header(vd->init, &lifted)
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

        var out = ASTWriter<SequenceLowering>::transform_variable_decl(self, n)
        while self._raw_ok.size() > mark {
            self._raw_ok.pop()
        }

        if !n->place_ref && !n->header_scope {
            n->init = self._copied(n->init)
        }

        return out
    }

    /// `v`, a variable declared at file or module scope (a `var`, `const`
    /// or `static`) outside every function, can start as storage with no
    /// object in it: its object is built in that storage by a function the
    /// backend runs as the variable's dynamic initialization, and `v` is a
    /// reference bound to it. Not an `eval` constant (a compile-time value,
    /// which no run-time build can make), a `thread` variable (each
    /// thread's object is made where that thread first reaches it), an
    /// array (its declarator has no reference form both its `extern` and
    /// its definition spell), one with an attribute (`@align` and the rest
    /// describe the object the name declares), nor one whose type names a
    /// C++ class's member type, which EmitIR spells `auto`.
    priv fn _raw_global(self, v: *VariableDecl) -> bool {
        if self._fn != &null || v->init == &null || v->is_poisoned() {
            return false
        }

        // a local has no semantic_dc, a closure's in a global's
        // initializer included: only a file's or module's own variable
        var *dc? = v->semantic_dc
        if dc == &null
            || dc->dc_kind != DeclContextKind::TranslationUnit
                && dc->dc_kind != DeclContextKind::Module {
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

        var lrefs = self._lref_params(n, self._member_recv(n) != &null, true)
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

        var *layout? = Speller::layout_of(rt->decl, self.sc->instances)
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
            self.tu.strip_parens(_moved_place(unwrap!(e))),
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
    /// its storage is a plain local the arm assigns. Only a record or
    /// scalar prvalue of a concrete type; anything else is left as it is.
    priv fn _bind_arm(self, e: *Expr?, out: *[*Stmt]) -> *Expr? {
        if e == &null || e->type_ == &null {
            return e
        }

        var record = self.plan.record_prvalue(e)
        if !record && !self._scalar_prvalue(e) {
            return e
        }

        if unwrap!(e->type_)->is_dependent() || unwrap!(e->type_)->is_instantiation_dependent() {
            return e
        }

        var *t? = canon_unqual(e->type_)
        var *vd = self.plan.synth.local(e->range, "arm", t, &null)
        if record {
            vd->dtor_mode    = LocalDtor::Flagged
            vd->starts_empty = true
        }

        vd->header_scope = true
        out->push(DeclStmt::create(self.ctx, e->range, vd))

        var *asg = Expressions::AssignOperatorExpr::create(
            self.ctx,
            e->range,
            self.plan.synth.use_of(vd, e->range, Expr::ValueCategory::LValue),
            e,
            self.plan.synth.punct(e->range, TokenKind::OpEqual),
        )

        asg->type_          = t
        asg->value_category = Expr::ValueCategory::LValue
        if record {
            asg->remake = Expressions::REMAKE_DEAD
        }

        var stmts = self.list_builder<*Stmt>()
        stmts.push(ExpressionStmt::create(self.ctx, e->range, asg))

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
                var *ch?  = self._member_recv(n)
                var recv  = ch != &null
                if recv {
                    unwrap!(ch)->base = self._lift_header(unwrap!(ch)->base, out)
                    if self.plan.record_prvalue(unwrap!(ch)->base) {
                        unwrap!(ch)->base = self._bind_header(unwrap!(ch)->base, false, out)
                    }

                    quiet = self.plan.synth.pure_read(unwrap!(ch)->base)
                }

                var borrowed = self._lref_params(n, recv, true)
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
                        a = unwrap!(self._bind_header(a, true, out))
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
    /// written.
    priv fn _mark_call_places(self, n: *Expressions::CallExpr) {
        if !is_null_addr(n->callee) {
            self._places.push(unwrap!(self.tu.strip_parens(n->callee)))
        }

        if n->is_poisoned() {
            return
        }

        var lrefs = self._lref_params(n, self._member_recv(n) != &null)
        for var i: usize = 0; i < n->args.size() && i < lrefs.size(); ++i {
            if lrefs[i] != 0 && !is_null_addr(n->args[i]) {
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
                var *r? = self._member_recv(n)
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
    /// change (SeqPlan::observes). Otherwise nothing is moved.
    priv fn _sink_arg(self, n: *Expressions::CallExpr, r: *Expr) -> *Expr {
        if n->is_poisoned()
            || SequenceLowering::ref_result(n) && self._is_place(n)
            || !self._sinkable(n->type_) && !self.plan.record_prvalue(n) {
            return r
        }

        // `r` is `n`, or `({ <operands bound ahead>; n })`.
        var *rs? = dyn_cast_if_present<Expressions::StmtExpr>(r)
        if r != n && (rs == &null || !self._yields(unwrap!(rs), n)) {
            return r
        }

        var *recv? = self._member_recv(n)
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
        if n->is_poisoned() || SequenceLowering::dependent_result(n) {
            return out
        }

        if !self._result_sequenceable(n) {
            return out
        }

        var recv            = self._member_recv(n)
        var ops:    [*Expr]
        var places: [u8]
        self._call_operands(n, recv, &ops, &places)
        var lrefs = self._lref_params(n, recv != &null)

        var hoist:  [u8]
        var planned      = self.plan.plan(&ops, &hoist, &places)
        if n->recv_last && ops.size() == 2 && hoist.size() == 2 {
            planned = self._plan_recv_last(ops, &hoist, places)
        }

        if !planned {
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
                )

                if prv {
                    self._bound_temp = true
                }
            }

            k = 1
        }

        var held = self._lref_params(n, recv != &null, true)
        var args = self.list_builder<*Expr>()
        for var i: usize = 0; i < n->args.size(); ++i {
            var *a = n->args[i]
            var ref_call = self.plan.arg_place(
                a,
                i < lrefs.size() && lrefs[i] != 0,
            )

            // A record prvalue passed to a `const` parameter is bound by
            // value in this block, and the result may point into it, as it
            // may into a receiver's.
            if hoist[k + i] != 0 && i < held.size() && held[i] != 0 && self.plan.record_prvalue(a) {
                self._held_temp = true
            }

            args.push(
                if (hoist[k + i] != 0) => (self._hoist(a, &stmts, true, ref_call)) else => a,
            )
        }

        args.freeze_into(&n->args) // arg_map is empty after CallLowering.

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
        if n->is_mode_marker
            || n->resolved_op == &null
                && (k == TokenKind::OpAmp
                    || k == TokenKind::OpPlusPlus
                    || k == TokenKind::OpMinusMinus) {
            self._places.push(unwrap!(self.tu.strip_parens(n->operand)))
        }

        var *out = ASTWriter<SequenceLowering>::transform_unary_operator_expr(
            self,
            n,
        )

        self._places.truncate(pmark)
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
    /// those are ordered here like `=`. SequenceCheck reads the same rule.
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

        if SequenceLowering::wrap_ordered(n, &self.tu) {
            return out
        }

        // A duck-generic compound: EmitIR::_dep_update binds the place first.
        if n->op_token.kind != TokenKind::OpEqual
            && SequenceLowering::dependent_type(n->lhs->type_) {
            return out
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
            return out
        }

        var stmts = self.list_builder<*Stmt>()
        n->lhs = self._hoist(n->lhs, &stmts, false, true)
        return self._close_lvalue(n, &stmts, self._stmt_top == n)
    }

    /// The assignment's place has an effect (`a[i++]`, `a[c.bump()]`,
    /// `*next()`) and its value is not a constant, so the value could read
    /// what the effect changes, a local included (`c.bump()` writes `c`
    /// through its receiver, which no address-of shows). SequenceCheck reads
    /// the same rule.
    static fn target_first(n: *Expressions::AssignOperatorExpr, synth: *LowerSynth) -> bool {
        return !synth->pure_read(n->lhs) && !LowerSynth::constant_value(n->rhs)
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

        var stmts = self.list_builder<*Stmt>()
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
    /// order they run in.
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

        if !LowerSynth::orders_fields(n, fields, true) || !self.plan.synth.out_of_order(n, fields) {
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
                bind = self._move_ordered(&moves, i, v) || impure && self.plan.observes(v)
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

    /// `v` is a value with no type: a call a duck-typed generic body
    /// resolves per instance.
    priv fn _untyped_value(self, v: *Expr?) -> bool {
        return v != &null && v->type_ == &null
    }

    /// Initializer operand `later` is declared ahead of `before`, written
    /// before it, and both run in place (_keep_in_place). `local_helps`:
    /// a local initialized with this value would be built in the order
    /// written (_raw_body, _raw_record).
    /// `spec`: the specialization that declares them in that order, when
    /// the record's own declaration does not.
    /// `untyped`: one of them runs in place because its type is known only
    /// per instance, not because it cannot be moved.
    priv fn _report_pinned(self,
                           later:       SourceRange,
                           before:      SourceRange,
                           local_helps: bool,
                           spec:        *Decl?,
                           untyped:     bool = false) {
        var why = if (untyped) => ("a field whose type is known only per instance of the generic body is left where it is written")
                  else => "a field whose type cannot be moved is built in place"
        var b = self.sc->diag->report(
            DiagID::SC480E,
            later.start,
            "this field cannot run in the order written: " + why + ", so it and the fields after it run in declaration order",
        )

        b.first(later)
        if spec != &null {
            b.note(
                DiagCode(DiagID::SC480N),
                before.start,
                "written before it, but a specialization that serves some instances of this initializer declares it after it; write the fields in an order every declaration of the record shares",
            )->child_first(before)
            b.note(
                DiagCode(DiagID::SC480N),
                unwrap!(spec)->range.start,
                "this specialization declares the fields in another order",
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

    /// Per positional argument of `n` (args are positional after
    /// CallLowering): whether its parameter is an imported `T&` or
    /// `const T&`, or a Kairo `inout`. `bound_recv`: `obj.m(...)`, whose `self` is no argument.
    /// `borrows` widens it to every parameter a callee can keep a
    /// reference through: a `const` one and an imported `T&&` too.
    priv fn _lref_params(self,
                         n:          *Expressions::CallExpr,
                         bound_recv: bool,
                         borrows:    bool = false) -> [u8] {
        // u8, not bool: the self-host migration rewrites vec<bool> to vec<u8>
        // by name, and a local named like a field (`out`) dragged the field along.
        var lrs: [u8]
        var f:   *FunctionDecl? = null
        var is_ctor = n->ctor_decl != &null && isa_and_present<FunctionDecl>(n->ctor_decl)
        if is_ctor {
            f = cast<FunctionDecl>(unwrap!(n->ctor_decl))
        } else {
            var *c? = self.tu.strip_parens(n->callee)
            if c != &null && isa<NamedIdentExpr>(c) {
                f = dyn_cast_if_present<FunctionDecl>(
                    cast<NamedIdentExpr>(c)->resolved_decl,
                )
            } else if c != &null && isa<ChainExpr>(c) {
                var *ce = cast<ChainExpr>(c)
                if ce->steps.size() > 0 {
                    f = dyn_cast_if_present<FunctionDecl>(
                        ce->steps.get(ce->steps.size() - 1)->resolved_decl,
                    )
                }
            }
        }

        if f == &null {
            return lrs
        }

        var skip_self = is_ctor || bound_recv && f->is_method()
        for var i: usize = 0; i < f->params.size(); ++i {
            var *p = f->params[i]
            if is_null_addr(p) {
                continue
            }

            if p->is_self && skip_self {
                continue
            }

            if p->is_pack {
                break
            }

            var lr = self.plan.lref_param(p, borrows)
            if lr {
                lrs.push(1)
            } else {
                lrs.push(0)
            }
        }

        return lrs
    }

    /// Operand `e` bound ahead of its node, in `stmts`; returns what reads
    /// it. The temporaries it needs kept alive and a bit-field place are
    /// this pass's; the binding itself is SeqPlan::hoist_value's.
    priv fn _hoist(self,
                   e:        *Expr,
                   stmts:    *ListBuilder<*Stmt>,
                   consumed: bool,
                   place:    bool) -> *Expr {
        // `&x` for an `inout` parameter: the marker stays, its place is bound.
        var *mk? = dyn_cast<Expressions::UnaryOperatorExpr>(e)
        if mk != &null && mk->is_mode_marker {
            mk->operand = self._hoist(mk->operand, stmts, false, true)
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
            return self._hoist(self._opened(e, unwrap!(tb)), stmts, consumed, place)
        }

        // An array literal is bound by its elements (SeqPlan::array_literal),
        // each through here: it may hold temporaries of its own to keep.
        var al: *Expressions::ListLiteralExpr? = null
        if !place {
            al = self.plan.array_literal(e)
        }

        // `[x; N]` builds every element from `x` in place: bound ahead it
        // would run once. shortcut: its order against effects beside it is
        // the backend's argument order, give `x` a binding of its own only
        // if that ever has to be fixed
        if al != &null && unwrap!(al)->repeat_count != &null {
            return e
        }

        if al != &null {
            for var i: usize = 0; i < al->elements.size(); ++i {
                var **slot = al->elements.get(i)
                if !is_null_addr(*slot) && !self.plan.fixed(*slot) {
                    *slot = self._hoist(*slot, stmts, true, false)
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

        // A lane place: the vector is bound as a place, the lane stepped to
        // again (a reference to a lane is refused, CL001E).
        if place && self.plan.lane_elem(e) {
            var *ls = cast<Expressions::SubscriptExpr>(unwrap!(self.tu.strip_parens(e)))
            ls->base = self._hoist(ls->base, stmts, false, true)
            return e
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
    /// that can keep a reference to it (_lref_params' `borrows`) is bound to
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

        var recv = self._member_recv(unwrap!(n))
        var held = self._lref_params(unwrap!(n), recv != &null, true)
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
                    self._bound_temp = true
                }
            } else if hoist[k + i] != 0 {
                a = self._hoist(a, stmts, true, places[k + i] != 0)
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

        var held = self._lref_params(unwrap!(c), self._member_recv(unwrap!(c)) != &null, true)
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

        var lrefs = self._lref_params(n, recv != &null)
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
    priv fn _member_recv(self, n: *Expressions::CallExpr) -> *ChainExpr? {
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

        var *c? = canon_unqual(e->type_)
        if c == &null {
            return false
        }

        var *b? = dyn_cast<BuiltinType>(c)
        return (b != &null && b->lang_decl == &null) || isa<PointerType>(c)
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

        // A statement expression copy-initializes its value from its last
        // expression even when the value is discarded, so a record lvalue (a
        // `T?` is one) ending the block is copied: a copy a move-only record
        // does not have (`**p = X()`, `v[i] = v[j]`: CL001E). As a statement,
        // a record's store ends the block inside a block of its own, which
        // leaves the statement expression no value (void) to copy. A type
        // that depends on a parameter is a record at some instance, so it
        // takes the same form.
        if as_stmt {
            var *inner = CompoundStmt::create(self.ctx, n->range)
            var one    = self.list_builder<*Stmt>()
            one.push(ExpressionStmt::create(self.ctx, n->range, n))
            one.freeze_into(&inner->body)
            stmts->push(inner)
            return self.plan.synth.stmt_expr(
                n,
                &*stmts,
                self.sc->builtin(BuiltinKind::Void),
            )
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
                if (self._built_in_place(v->type_)) => (1 as u8) else => (0 as u8),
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

            if impure {
                bound[i] = self.plan.moved(
                    self.plan.bind(n->fields[i], &stmts, "ord"),
                )
            } else {
                bound[i] = self._hoist(n->fields[i], &stmts, true, false)
            }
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
/// first). Two known holes are exempt too, because a statement expression
/// cannot order them without changing them: a call with a reference result
/// (SequenceLowering::ref_result) and a generic call whose result C++
/// decides per instance (dependent_result).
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

    priv fn _fx(self, e: *Expr?) -> u32 {
        if e == &null || self.synth.pure_read(e) {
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

        var c = self._fx(n->lhs) + self._fx(n->rhs)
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

        if SequenceLowering::ref_result(n) || SequenceLowering::dependent_result(n) {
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
