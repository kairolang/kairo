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
///     A literal, an eval constant, a local nothing else can reach and `&x`
///     never need binding, so almost every node is untouched. The receiver
///     of `x.m(...)` is operand zero for a member call, and argument zero for
///     an extension call after ExtensionLowering. A place is bound as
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
    RecordType,
    canon_unqual,
}
import AST::Node::Casting::{
    cast,
    dyn_cast,
    isa,
}
import AST::Node::Declarations::{
    EnumDecl,
    EnumVariantDecl,
    FieldDecl,
    FunctionDecl,
    LocalDtor,
    ParamDecl,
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
}
import AST::Node::Types::{
    CXXLValueRefType,
    CXXRValueRefType,
    FixedArrayType,
    FunctionPointerType,
    PointerType,
}
import AST::Visitor::ASTWriter::{
    ASTWriter,
    ListBuilder,
}
import AST::Visitor::RecursiveASTVisitor::RecursiveASTVisitor
import Codegen::CodegenICE::codegen_ice
import Sema::Check::ClassLifecycle::{
    cannot_copy,
    moves_on_pass,
}
import Sema::Lower::LowerStep::LowerStep
import Sema::Lower::LowerSynth::LowerSynth
import Sema::SemaContext::{
    SemaContext,
    SemaPhase,
}
import Sema::Type::TypeUtil::TypeUtil
import Token::TokenKind::TokenKind

/// The locals a function's body can change other than by assigning them by
/// name: their address is taken (`&x`, `&x.f`, `&x[i]`, an `inout` marker)
/// or a closure names them. Conservative: one such use anywhere counts for
/// the whole function.
pub class SeqAddrScan derives RecursiveASTVisitor<SeqAddrScan> {
    pub var  out:       [unsafe *Decl]
    priv var _closures: u32            = 0

    fn SeqAddrScan(self) { }

    priv fn _add(self, d: unsafe *Decl) {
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
    priv fn _root(self, e: unsafe *Expr) {
        var unsafe *x = e
        while x != &null {
            if isa<Expressions::ParenExpr>(x) {
                x = cast<Expressions::ParenExpr>(x)->inner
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

        if x != &null && isa<NamedIdentExpr>(x) {
            self._add(cast<NamedIdentExpr>(x)->resolved_decl)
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

    fn traverse_closure_expr(self,
                             n: unsafe *Expressions::ClosureExpr) -> unsafe *Expressions::ClosureExpr {
        self._closures += 1
        var unsafe *r = RecursiveASTVisitor<SeqAddrScan>::traverse_closure_expr(
            self,
            n,
        )

        self._closures -= 1
        return r
    }
}

pub class SequenceLowering derives ASTWriter<SequenceLowering> {
    pub var  sc:    *SemaContext
    priv var tu:    TypeUtil
    priv var synth: LowerSynth

    @copy fn SequenceLowering(self, const other: Self) = delete
    @move fn SequenceLowering(self, other: Self) = delete

    fn SequenceLowering(self, sc: *SemaContext) {
        self.sc    = sc
        self.ctx   = sc->ctx
        self.tu    = TypeUtil(sc)
        self.synth = LowerSynth(sc)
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

    /// The locals of the function being lowered whose value something
    /// other than a plain write can change (SeqAddrScan): a read of one is a
    /// state read.
    priv var _escaped: [unsafe *Decl]
    /// The expression that is a whole statement: an assignment there needs
    /// no address of its result.
    priv var _stmt_top: unsafe *Expr = &null
    /// Set when a hoist bound a receiver's record prvalue
    /// (_extend_receiver_temp), so the call's block is noted in _temp_blocks.
    priv var _bound_temp: bool = false
    /// Call blocks holding such a prvalue: their result points into it, so a
    /// call made on that result is moved INTO the block (_sink_into_temp_block)
    /// rather than run after the block, and the prvalue, has ended.
    priv var _temp_blocks: [unsafe *Expressions::StmtExpr]
    /// How many arms of an `if`, `&&` or `||` of a `for` header
    /// _lift_header is inside: a temporary there is built only when its
    /// arm runs, so it is bound to storage that starts empty (_bind_arm).
    priv var _hdr_arm: u32 = 0

    fn transform_function_decl(self, n: unsafe *FunctionDecl) -> cxx::std::vector<unsafe *Decl> {
        var saved = self._escaped.copy()
        var scan  = SeqAddrScan()
        scan.dyn()->dispatch_decl(n)
        self._escaped = move(scan.out)
        var out = ASTWriter<SequenceLowering>::transform_function_decl(self, n)
        self._escaped = saved
        return out
    }

    fn transform_expression_stmt(self, n: *ExpressionStmt) -> cxx::std::vector<*Stmt> {
        var unsafe *saved = self._stmt_top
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
    fn transform_decl_stmt(self, n: *DeclStmt) -> cxx::std::vector<*Stmt> {
        var out = ASTWriter<SequenceLowering>::transform_decl_stmt(self, n)
        var unsafe *vd = dyn_cast<VariableDecl>(n->decl)
        if out.size() != 1 || vd == &null || !vd->header_scope || vd->init == &null {
            return out
        }

        var lifted = cxx::std::vector<*Stmt>()
        vd->init = self._lift_header(vd->init, unsafe &lifted)
        if lifted.size() == 0 {
            return out
        }

        lifted.push_back(n)
        return lifted
    }

    /// `e`, an operand of a `for` header, bound to a local that `out`
    /// takes; returns what reads it. As _hoist binds it, marked as the
    /// header's own local is.
    priv fn _bind_header(self,
                         e:        unsafe *Expr,
                         consumed: bool,
                         out:      unsafe *cxx::std::vector<*Stmt>) -> unsafe *Expr {
        if self._hdr_arm > 0 {
            return self._bind_arm(e, out)
        }

        var        stmts  = self.list_builder<*Stmt>()
        var unsafe *use   = self._hoist(e, unsafe &stmts, consumed, false)
        var        frozen = FrozenList<*Stmt>()
        stmts.freeze_into(&frozen)
        for var i: usize = 0; i < frozen.size(); ++i {
            var *ds? = dyn_cast<DeclStmt>(frozen[i])
            if ds != &null && ds->decl != &null && isa<VariableDecl>(ds->decl) {
                cast<VariableDecl>(ds->decl)->header_scope = true
            }

            out->push_back(frozen[i])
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
    priv fn _bind_arm(self, e: unsafe *Expr, out: unsafe *cxx::std::vector<*Stmt>) -> unsafe *Expr {
        if e == &null || e->type_ == &null {
            return e
        }

        var record = self._record_prvalue(e)
        if !record && !self._scalar_prvalue(e) {
            return e
        }

        if e->type_->is_dependent() || e->type_->is_instantiation_dependent() {
            return e
        }

        var unsafe *t  = canon_unqual(e->type_)
        var unsafe *vd = self.synth.local(e->range, "arm", t, &null)
        if record {
            vd->dtor_mode    = LocalDtor::Flagged
            vd->starts_empty = true
        }

        vd->header_scope = true
        out->push_back(
            DeclStmt::create(self.ctx, e->range, unsafe (vd as unsafe *Decl)),
        )

        var unsafe *asg = Expressions::AssignOperatorExpr::create(
            self.ctx,
            e->range,
            self.synth.use_of(vd, e->range, Expr::ValueCategory::LValue),
            e,
            self.synth.punct(e->range, TokenKind::OpEqual),
        )

        asg->type_          = t
        asg->value_category = Expr::ValueCategory::LValue
        if record {
            asg->remake = Expressions::REMAKE_DEAD
        }

        var stmts = self.list_builder<*Stmt>()
        stmts.push(
            ExpressionStmt::create(
                self.ctx,
                e->range,
                unsafe (asg as unsafe *Expr),
            ),
        )

        var unsafe *addr = self.synth.addr_of(
            self.synth.use_of(vd, e->range, Expr::ValueCategory::LValue),
        )

        stmts.push(ExpressionStmt::create(self.ctx, e->range, addr))

        var unsafe *se = self.synth.stmt_expr(e, &stmts, addr->type_)
        return self.synth.deref(e->range, se, t)
    }

    /// `e` under an arm of an `if`, `&&` or `||`: _lift_header with its
    /// temporaries bound by _bind_arm.
    priv fn _lift_arm(self, e: unsafe *Expr, out: unsafe *cxx::std::vector<*Stmt>) -> unsafe *Expr {
        self._hdr_arm += 1
        var unsafe *r = self._lift_header(e, out)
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
    priv fn _lift_header(self,
                         e:   unsafe *Expr,
                         out: unsafe *cxx::std::vector<*Stmt>) -> unsafe *Expr {
        if e == &null {
            return e
        }

        match e->kind {
            case ExprKind::ParenExpr {
                var unsafe *p = cast<Expressions::ParenExpr>(e)
                p->inner = self._lift_header(p->inner, out)
                return e
            } case ExprKind::UnsafeExpr {
                var unsafe *u = cast<Expressions::UnsafeExpr>(e)
                u->operand = self._lift_header(u->operand, out)
                return e
            } case ExprKind::UnaryOperatorExpr {
                var unsafe *u = cast<Expressions::UnaryOperatorExpr>(e)
                if u->resolved_op == &null {
                    u->operand = self._lift_header(u->operand, out)
                }

                return e
            } case ExprKind::ChainExpr {
                // A field read off a temporary (`make().n`).
                var unsafe *c = cast<ChainExpr>(e)
                if c->base != &null {
                    c->base = self._lift_header(c->base, out)
                    if self._record_prvalue(c->base) {
                        c->base = self._bind_header(c->base, false, out)
                    }
                }

                return e
            } case ExprKind::StmtExpr {
                var unsafe *se = cast<Expressions::StmtExpr>(e)
                // Its locals are hoisted to run ahead: never under an arm.
                if self._hdr_arm > 0
                    || se->is_jump
                    || se->body == &null
                    || se->body->body.size() == 0 {
                    return e
                }

                var nb     = se->body->body.size()
                var *last? = dyn_cast<ExpressionStmt>(se->body->body[nb - 1])

                if last == &null || last->expr == &null {
                    return e
                }

                for var i: usize = 0; i + 1 < nb; ++i {
                    var *ds? = dyn_cast<DeclStmt>(se->body->body[i])
                    if ds == &null || ds->decl == &null || !isa<VariableDecl>(ds->decl) {
                        return e
                    }

                    var unsafe *d = cast<VariableDecl>(ds->decl)
                    if d->init == &null || d->raw_slot {
                        return e
                    }
                }

                for var i: usize = 0; i + 1 < nb; ++i {
                    var unsafe *d = cast<VariableDecl>(
                        cast<DeclStmt>(se->body->body[i])->decl,
                    )

                    d->header_scope = true
                    d->init         = self._lift_header(d->init, out)
                    out->push_back(se->body->body[i])
                }

                return self._lift_header(last->expr, out)
            } case ExprKind::CallExpr {
                var unsafe *n    = cast<Expressions::CallExpr>(e)
                var        quiet = true
                var unsafe *ch   = dyn_cast<ChainExpr>(n->callee)
                var recv = ch != &null
                    && ch->base != &null
                    && ch->steps.size() > 0
                    && ch->steps.get(0)->access_kind != ChainExpr::AccessKind::ColonColon
                if recv {
                    ch->base = self._lift_header(ch->base, out)
                    if self._record_prvalue(ch->base) {
                        ch->base = self._bind_header(ch->base, false, out)
                    }

                    quiet = self.synth.pure_read(ch->base)
                }

                var borrowed = self._lref_params(n, recv, true)
                var args     = self.list_builder<unsafe *Expr>()
                for var i: usize = 0; i < n->args.size(); ++i {
                    var unsafe *a = n->args[i]
                    if a == &null {
                        args.push(a)
                        continue
                    }

                    if quiet {
                        a = self._lift_header(a, out)
                    }

                    // An extension's receiver (`__kairo_tmp(e)`) is borrowed
                    // whatever its parameter says.
                    var held = self._materialized(a)
                        || !a->is_lvalue() && i < borrowed.size() && borrowed[i] != 0
                    var mk = dyn_cast<Expressions::UnaryOperatorExpr>(a)
                    if held
                        && (mk == &null || !mk->is_mode_marker)
                        && (quiet || self.synth.pure_read(a))
                        && !isa<NamedIdentExpr>(self.tu.strip_parens(a)) {
                        a = self._bind_header(a, true, out)
                    }

                    quiet = quiet && self.synth.pure_read(a)
                    args.push(a)
                }

                args.freeze_into(&n->args)
                return e
            } case ExprKind::IfExpr {
                // The condition runs whenever the `if` does; each arm only
                // when it is taken.
                var unsafe *ie = cast<Expressions::IfExpr>(e)
                ie->then_expr = self._lift_arm(ie->then_expr, out)
                for var i: usize = 0; i < ie->else_ifs.size(); ++i {
                    var unsafe *ei = ie->else_ifs.get(i)
                    ei->body = self._lift_arm(ei->body, out)
                }

                ie->else_expr = self._lift_arm(ie->else_expr, out)
                return e
            } case ExprKind::BinaryOperatorExpr {
                // `a && b`, `a || b`: `b` runs only on one outcome of `a`.
                var unsafe *b = cast<Expressions::BinaryOperatorExpr>(e)
                var        k  = b->op_token.kind
                var logical = k == TokenKind::OpAmpAmp
                    || k == TokenKind::OpPipePipe
                    || k == TokenKind::KwAnd
                    || k == TokenKind::KwOr
                if b->resolved_op == &null && logical {
                    b->rhs = self._lift_arm(b->rhs, out)
                }

                return e
            } case ExprKind::ListLiteralExpr {
                // `[make().view(), make().view()]`: every element runs, left
                // to right. Its temporaries are lifted, and an element that
                // still has an effect is bound ahead too, so the next
                // element's temporaries are not built before it runs. Under
                // an arm nothing moves ahead (_bind_arm builds in place), so
                // only the temporaries are bound.
                var unsafe *l = cast<Expressions::ListLiteralExpr>(e)
                for var i: usize = 0; i < l->elements.size(); ++i {
                    var unsafe **slot = l->elements.get(i)
                    if *slot == &null {
                        continue
                    }

                    *slot = self._lift_header(*slot, out)
                    if self._hdr_arm == 0
                        && i + 1 < l->elements.size()
                        && !self.synth.pure_read(*slot) {
                        *slot = self._bind_header(*slot, true, out)
                    }
                }

                return e
            } default {
                return e
            }
        }
    }

    fn transform_call_expr(self, n: unsafe *Expressions::CallExpr) -> unsafe *Expr {
        // Children first: an inner call `f(g(h(), k()))` is sequenced on its
        // own, and this call then sees it as one impure argument.
        var unsafe *out = ASTWriter<SequenceLowering>::transform_call_expr(
            self,
            n,
        )

        // `({ B t = make(); B* p = t.first(1); p->note(..) })->emit()`
        // would run emit after `t` ended. A call on such a block's result is
        // moved into the block's tail: `({ ...; p->note(..)->emit() })`. The
        // order is unchanged (the block's statements, its tail, then this
        // call's own operands), and the temporary now outlives the chain.
        var unsafe *host = self._temp_block_recv(n)
        var unsafe *r    = self._sequence_call(n, out)
        if host == &null {
            return r
        }

        var *last = cast<ExpressionStmt>(
            host->body->body[host->body->body.size() - 1],
        )

        last->expr           = r
        host->type_          = r->type_
        host->value_category = Expr::ValueCategory::RValue
        return host
    }

    /// `n`'s receiver, when it is a block in _temp_blocks whose result is a
    /// pointer: the receiver is replaced by the block's tail expression and
    /// the block returned, for transform_call_expr to finish around `n`.
    priv fn _temp_block_recv(self,
                             n: unsafe *Expressions::CallExpr) -> unsafe *Expressions::StmtExpr {
        if n->callee == &null || !isa<ChainExpr>(n->callee) {
            return &null
        }

        var unsafe *ch = cast<ChainExpr>(n->callee)
        if ch->base == &null || ch->steps.size() == 0 {
            return &null
        }

        var unsafe *se = dyn_cast<Expressions::StmtExpr>(
            self.tu.strip_parens(ch->base),
        )

        if se == &null {
            return &null
        }

        var found = false
        for var i: usize = 0; i < self._temp_blocks.size(); ++i {
            if self._temp_blocks[i] == se {
                found = true
            }
        }

        if !found {
            return &null
        }

        var nb = se->body->body.size()
        if nb == 0 {
            return &null
        }

        var *last? = dyn_cast<ExpressionStmt>(se->body->body[nb - 1])
        if last == &null || last->expr == &null {
            return &null
        }

        ch->base = last->expr
        return se
    }

    priv fn _sequence_call(self,
                           n:   unsafe *Expressions::CallExpr,
                           out: unsafe *Expr) -> unsafe *Expr {
        if n->is_poisoned() || SequenceLowering::dependent_result(n) {
            return out
        }

        if !self._result_sequenceable(n) {
            return out
        }

        // The receiver of `x.m(...)` is operand zero; an extension call's is
        // argument zero, ExtensionLowering having moved it there.
        var recv: unsafe *ChainExpr = &null
        if n->callee != &null && isa<ChainExpr>(n->callee) {
            var unsafe *ch = cast<ChainExpr>(n->callee)
            if ch->base != &null
                && ch->steps.size() > 0
                && ch->steps.get(0)->access_kind != ChainExpr::AccessKind::ColonColon {
                recv = ch
            }
        }

        var ops:    [unsafe *Expr]
        var places: [u8]
        // The receiver object is a place; a pointer it is reached through
        // is a value, read once.
        // A receiver reached through an imported `T&` (`info.getSM().loc(x)`)
        // is the referee itself, not a pointer: copied, it would snapshot a
        // record that may not be copyable.
        if recv != &null {
            ops.push(recv->base)
            places.push(
                (recv->base->is_lvalue()
                    && (!self._pointer_typed(recv->base) || self._lref_typed(recv->base))) as u8,
            )
        }

        var lrefs = self._lref_params(n, recv != &null)
        for var i: usize = 0; i < n->args.size(); ++i {
            ops.push(n->args[i])
            places.push(
                (n->args[i] != &null
                    && n->args[i]->is_lvalue()
                    && i < lrefs.size()
                    && lrefs[i] != 0) as u8,
            )
        }

        var hoist: [u8]
        var planned = self._plan(unsafe &ops, unsafe &hoist, unsafe &places)
        if n->recv_last && ops.size() == 2 && hoist.size() == 2 {
            planned = self._plan_recv_last(ops, &hoist, places)
        }

        if !planned {
            return out
        }

        var stmts             = self.list_builder<*Stmt>()
        var k:          usize = 0
        var saved_bound       = self._bound_temp
        self._bound_temp = false
        if recv != &null {
            if hoist[0] != 0 {
                // A record prvalue receiver (`make().first(1, <default>)`) is
                // bound by value in this block, and the call's result may point
                // into it: noted, so a call on the result is sunk in.
                var prv = self._record_prvalue(recv->base)
                recv->base = self._hoist(
                    recv->base,
                    unsafe &stmts,
                    false,
                    places[0] != 0,
                )

                if prv {
                    self._bound_temp = true
                }
            }

            k = 1
        }

        var args = self.list_builder<unsafe *Expr>()
        for var i: usize = 0; i < n->args.size(); ++i {
            var unsafe *a = n->args[i]
            // A call that returns an imported `T&` is a place (an lvalue):
            // bound `auto&&` so the referent is passed on, not copied. An
            // `auto` snapshot of `llvm::outs()` copies a non-copyable
            // raw_fd_ostream into a `raw_ostream&` parameter (SI1).
            // An lvalue for an imported `T&` / `const T&` parameter is a
            // place too (`FieldDecl::Create(*self.cctx, ...)`): the callee
            // binds the object, so a snapshot would hand it a copy: a
            // deleted copy constructor at clang, or writes lost on a copy.
            var lref_arg = a->is_lvalue() && i < lrefs.size() && lrefs[i] != 0
            var ref_call = a->is_lvalue() && isa<Expressions::CallExpr>(self.tu.strip_parens(a))
                || lref_arg
            args.push(
                if (hoist[k + i] != 0) => (self._hoist(a, unsafe &stmts, true, ref_call)) else => a,
            )
        }

        args.freeze_into(&n->args) // arg_map is empty after CallLowering.

        stmts.push(
            ExpressionStmt::create(
                self.ctx,
                n->range,
                unsafe (n as unsafe *Expr),
            ),
        )

        var *body = CompoundStmt::create(self.ctx, n->range)
        stmts.freeze_into(&body->body)

        var unsafe *se = Expressions::StmtExpr::create(self.ctx, n->range, body)
        se->type_          = n->type_
        se->value_category = Expr::ValueCategory::RValue
        se->expr_flags     = n->expr_flags
        if self._bound_temp {
            self._temp_blocks.push(se)
        }

        self._bound_temp = saved_bound
        return se
    }

    /// `x in xs` through a user `op in`: the call is `xs.op_in(x)` (or
    /// `op_in(xs, x)`), operand zero the source's RIGHT operand, and C++
    /// evaluates a receiver before the arguments. `ops` is that pair, C++
    /// order; Kairo evaluates `x` first. `x` is bound ahead of the call
    /// when the two can observe each other: one has an effect and the other
    /// has one or reads state. `xs` stays in place, evaluated after the
    /// local.
    priv fn _plan_recv_last(self,
                            const ops:    [unsafe *Expr],
                            @inout hoist: [u8],
                            const places: [u8]) -> bool {
        var unsafe *late    = (ops)[0]
        var unsafe *early   = (ops)[1]
        var        late_fx  = !self.synth.pure_read(late)
        var        early_fx = !self.synth.pure_read(early)
        var late_st = late_fx
            || (if ((places)[0] != 0) => (self._place_moves(late)) else => self._reads_state(late))
        var early_st = early_fx || self._reads_state(early)
        var need     = late_fx && early_st || early_fx && late_st
        (hoist)[0] = 0
        (hoist)[1] = (need && early->type_ != &null) as u8
        return (hoist)[1] != 0
    }

    ///   f() - g()   ->   ({ T __kairo_ord0 = f(); __kairo_ord0 - g(); })
    ///
    /// C++ leaves a binary operator's operands unsequenced; Kairo evaluates
    /// the left first. `&&` and `||` short-circuit and are already ordered.
    fn transform_binary_operator_expr(self,
                                      n: unsafe *Expressions::BinaryOperatorExpr) -> unsafe *Expr {
        var unsafe *out = ASTWriter<SequenceLowering>::transform_binary_operator_expr(
            self,
            n,
        )

        var k = n->op_token.kind
        if k == TokenKind::OpAmpAmp || k == TokenKind::OpPipePipe {
            return out
        }

        // A dependent operand (a generic body) is ordered too: its local is
        // `auto` (_hoist), and the operator C++ resolves per instance runs
        // after it, typed or not (a duck `t.f() + t.g()` has no type until
        // an instance does; the statement expression needs none).
        if n->is_poisoned() || n->type_ == &null && !n->is_instantiation_dependent() {
            return out
        }

        var ops: [unsafe *Expr]
        ops.push(n->lhs)
        ops.push(n->rhs)
        var places: [u8]
        places.push(0)
        places.push(0)
        var hoist: [u8]
        if !self._plan(unsafe &ops, unsafe &hoist, unsafe &places) {
            return out
        }

        var stmts = self.list_builder<*Stmt>()
        n->lhs = self._hoist(n->lhs, unsafe &stmts, false, false)
        stmts.push(
            ExpressionStmt::create(
                self.ctx,
                n->range,
                unsafe (n as unsafe *Expr),
            ),
        )

        return self.synth.stmt_expr(
            unsafe (n as unsafe *Expr),
            &stmts,
            n->type_,
        )
    }

    /// A compound assignment EmitIR orders itself: an integer `+= -= *= /=
    /// %= <<= >>=`, whose wrap form (EmitIR::_compound_op / _compound_form)
    /// binds the place before it reads the value. `&= |= ^=` have no wrap
    /// form and print C++'s own operator, which evaluates the value first:
    /// those are ordered here like `=`. SequenceCheck reads the same rule.
    static fn wrap_ordered(n: unsafe *Expressions::AssignOperatorExpr, tu: *TypeUtil) -> bool {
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
    fn transform_assign_operator_expr(self,
                                      n: unsafe *Expressions::AssignOperatorExpr) -> unsafe *Expr {
        var unsafe *out = ASTWriter<SequenceLowering>::transform_assign_operator_expr(
            self,
            n,
        )

        if n->is_poisoned() || n->lhs->type_ == &null {
            return out
        }

        if SequenceLowering::wrap_ordered(n, &self.tu) {
            return out
        }

        // A duck-generic compound: EmitIR::_dep_update binds the place first.
        if n->op_token.kind != TokenKind::OpEqual
            && SequenceLowering::dependent_type(n->lhs->type_) {
            return out
        }

        var ops: [unsafe *Expr]
        ops.push(n->lhs)
        ops.push(n->rhs)
        var places: [u8]
        places.push(1)
        places.push(0)
        var hoist: [u8]
        if !self._plan(unsafe &ops, unsafe &hoist, unsafe &places)
            && !SequenceLowering::target_first(n, &self.synth) {
            return out
        }

        var stmts = self.list_builder<*Stmt>()
        n->lhs = self._hoist(n->lhs, unsafe &stmts, false, true)
        return self._close_lvalue(n, unsafe &stmts, self._stmt_top == n)
    }

    /// The assignment's place has an effect (`a[i++]`, `a[c.bump()]`,
    /// `*next()`) and its value is not a constant, so the value could read
    /// what the effect changes, a local included (`c.bump()` writes `c`
    /// through its receiver, which no address-of shows). SequenceCheck reads
    /// the same rule.
    static fn target_first(n: unsafe *Expressions::AssignOperatorExpr, synth: *LowerSynth) -> bool {
        return !synth->pure_read(n->lhs) && !SequenceLowering::constant_value(n->rhs)
    }

    /// `e` reads no storage at all: a literal, an eval constant, a
    /// function or enum variant name, or a cast or negation of one.
    static fn constant_value(e_in: unsafe *Expr) -> bool {
        var unsafe *e = e_in
        while e != &null && isa<Expressions::ParenExpr>(e) {
            e = cast<Expressions::ParenExpr>(e)->inner
        }

        if e == &null {
            return false
        }

        match e->kind {
            case ExprKind::IntegerLiteralExpr,   ExprKind::FloatingLiteralExpr,
                 ExprKind::CharacterLiteralExpr, ExprKind::BooleanLiteralExpr,
                 ExprKind::NullLiteralExpr,      ExprKind::StringLiteralExpr,
                 ExprKind::SizeOfExpr,           ExprKind::AlignOfExpr,
                 ExprKind::TypeTraitExpr {
                return true
            } case ExprKind::NamedIdentExpr {
                var unsafe *d = cast<NamedIdentExpr>(e)->resolved_decl
                if d == &null {
                    return false
                }

                if isa<FunctionDecl>(d) || isa<EnumVariantDecl>(d) {
                    return true
                }

                var unsafe *vd = dyn_cast<VariableDecl>(d)
                return vd != &null && vd->is_eval()
            } case ExprKind::TypeCastExpr {
                return SequenceLowering::constant_value(
                    cast<Expressions::TypeCastExpr>(e)->operand,
                )
            } case ExprKind::UnaryOperatorExpr {
                var unsafe *u = cast<Expressions::UnaryOperatorExpr>(e)
                return u->resolved_op == &null
                    && u->fix == Expressions::UnaryOperatorExpr::Fix::Prefix
                    && (u->op_token.kind == TokenKind::OpMinus
                        || u->op_token.kind == TokenKind::OpTilde)
                    && SequenceLowering::constant_value(u->operand)
            } default {
                return false
            }
        }

        return false
    }

    ///   p()[i()]   ->   (*({ T* __kairo_ord0 = p(); &__kairo_ord0[i()]; }))
    fn transform_subscript_expr(self, n: unsafe *Expressions::SubscriptExpr) -> unsafe *Expr {
        var unsafe *out = ASTWriter<SequenceLowering>::transform_subscript_expr(
            self,
            n,
        )

        if n->is_poisoned() || n->type_ == &null {
            return out
        }

        if n->resolved_op != &null {
            return out
        }

        var ops: [unsafe *Expr]
        ops.push(n->base)
        ops.push(n->index)
        var places: [u8]
        places.push(
            (n->base->type_ != &null && isa<FixedArrayType>(canon_unqual(n->base->type_))) as u8,
        )

        places.push(0)
        var hoist: [u8]
        if !self._plan(unsafe &ops, unsafe &hoist, unsafe &places) {
            return out
        }

        var stmts = self.list_builder<*Stmt>()
        n->base = self._hoist(n->base, unsafe &stmts, false, places[0] != 0)
        if !n->is_lvalue() {
            stmts.push(
                ExpressionStmt::create(
                    self.ctx,
                    n->range,
                    unsafe (n as unsafe *Expr),
                ),
            )

            return self.synth.stmt_expr(
                unsafe (n as unsafe *Expr),
                &stmts,
                n->type_,
            )
        }

        return self._close_lvalue(
            unsafe (n as unsafe *Expr),
            unsafe &stmts,
            false,
        )
    }

    ///   T { b: f(), a: g() }   (declared a, b)
    /// ->
    ///   ({ B __kairo_ord0 = f(); A __kairo_ord1 = g(); T { a: __kairo_ord1, b: __kairo_ord0 }; })
    ///
    /// EmitIR writes a designated initializer in declaration order, which
    /// C++ evaluates in; Kairo evaluates the fields as written. When the two
    /// differ, every field that has an effect or reads state is bound in
    /// written order.
    fn transform_named_initializer_expr(self,
                                        n: unsafe *Expressions::NamedInitializerExpr) -> unsafe *Expr {
        var unsafe *out = ASTWriter<SequenceLowering>::transform_named_initializer_expr(
            self,
            n,
        )

        if n->is_poisoned() || n->is_instantiation_dependent() || n->type_ == &null {
            return out
        }

        if !self.synth.out_of_order(n) {
            return out
        }

        var impure = false
        for var i: usize = 0; i < n->fields.size(); ++i {
            var unsafe *v = n->fields.get(i)->value
            if v == &null {
                continue
            }

            if v->type_ == &null {
                return out
            }

            if !self.synth.pure_read(v) {
                impure = true
            }
        }

        if !impure {
            return out
        }

        var stmts = self.list_builder<*Stmt>()
        for var i: usize = 0; i < n->fields.size(); ++i {
            var unsafe *f = n->fields.get(i)
            if f->value == &null {
                continue
            }

            if self.synth.pure_read(f->value) && !self._reads_state(f->value) {
                continue
            }

            f->value = self._hoist(f->value, unsafe &stmts, true, false)
        }

        stmts.push(
            ExpressionStmt::create(
                self.ctx,
                n->range,
                unsafe (n as unsafe *Expr),
            ),
        )

        return self.synth.stmt_expr(
            unsafe (n as unsafe *Expr),
            &stmts,
            n->type_,
        )
    }

    /// # the hoisting rule

    /// `ops` in evaluation order; `hoist` gets, per operand, whether it is
    /// bound ahead of the node. False when nothing is: with at most one
    /// operand that has an effect and no state read ahead of it, C++'s
    /// unspecified order cannot be observed. Otherwise every operand before
    /// the last effectful one that has an effect or reads state (the effect
    /// could change what it reads) is bound in order; the last effectful
    /// operand and everything after it stay where they are, which keeps a
    /// lone constructing argument's prvalue elided.
    priv fn _plan(self,
                  ops:    unsafe *[unsafe *Expr],
                  hoist:  unsafe *[u8],
                  places: unsafe *[u8]) -> bool {
        var n             = ops->size()
        var last          = usize::MAX
        var impure: usize = 0
        for var i: usize = 0; i < n; ++i {
            hoist->push(0)
            var unsafe *e = (*ops)[i]
            if e == &null {
                return false
            }

            if !self.synth.pure_read(e) {
                last = i
                impure += 1
            }
        }

        if last == usize::MAX {
            return false
        }

        var any = false
        for var i: usize = 0; i < last; ++i {
            var unsafe *e = (*ops)[i]
            var st = if ((*places)[i] != 0) => (self._place_moves(e)) else => self._reads_state(e)
            var h = !self.synth.pure_read(e) || st
            (*hoist)[i] = h as u8
            if h {
                any = true
            }
        }

        return any
    }

    /// Pure `e` reads a place an effect elsewhere in the expression could
    /// change: anything but a literal, an eval constant, or a local whose
    /// value only its own writes change (_escaped), its fields and its
    /// array elements included.
    priv fn _reads_state(self, e_in: unsafe *Expr) -> bool {
        var unsafe *e = self.tu.strip_parens(e_in)
        if e == &null {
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
            } case ExprKind::NamedIdentExpr {
                var unsafe *d = cast<NamedIdentExpr>(e)->resolved_decl
                if d == &null {
                    return true
                }

                if isa<FunctionDecl>(d) || isa<EnumVariantDecl>(d) {
                    return false
                }

                var unsafe *vd = dyn_cast<VariableDecl>(d)
                if vd != &null && vd->is_eval() {
                    return false
                }

                return !self._state_free_local(d)
            } case ExprKind::TypeCastExpr {
                return self._reads_state(
                    cast<Expressions::TypeCastExpr>(e)->operand,
                )
            } case ExprKind::UnaryOperatorExpr {
                var unsafe *u = cast<Expressions::UnaryOperatorExpr>(e)
                if u->op_token.kind == TokenKind::OpStar { // through a pointer: anything may change it.
                    return true
                }

                if u->op_token.kind == TokenKind::OpAmp { // an address is not a read.
                    return false
                }

                return self._reads_state(u->operand)
            } case ExprKind::BinaryOperatorExpr {
                var unsafe *b = cast<Expressions::BinaryOperatorExpr>(e)
                return self._reads_state(b->lhs) || self._reads_state(b->rhs)
            } case ExprKind::ChainExpr {
                // A field of a value local; through a pointer (which `.`
                // reaches too) it is memory anything may write.
                var unsafe *c = cast<ChainExpr>(e)
                for var i: usize = 0; i < c->steps.size(); ++i {
                    if c->steps.get(i)->access_kind != ChainExpr::AccessKind::Dot {
                        return true
                    }
                }

                if self._pointer_typed(c->base) || c->steps.size() > 1 {
                    return true
                }

                return self._reads_state(c->base)
            } case ExprKind::SubscriptExpr {
                var unsafe *s = cast<Expressions::SubscriptExpr>(e)
                if s->base->type_ == &null || !isa<FixedArrayType>(canon_unqual(s->base->type_)) {
                    return true
                }

                return self._reads_state(s->base) || self._reads_state(s->index)
            } case ExprKind::CallExpr {
                // A pure accessor (PureAccessors) reads its object and only
                // that: as stateful as the object, and anything it reaches
                // through a pointer is memory anything may write.
                var unsafe *r = self.synth.accessor_receiver(e)
                if r == &null {
                    return true
                }

                return self._pointer_typed(r) || self._reads_state(r)
            } default {
                return true
            }
        }
    }

    /// Pure place `e` (bound by address, not read) may name another object
    /// once an effect has run: only through a pointer or an index it reads.
    /// A variable's address is fixed, global or not.
    priv fn _place_moves(self, e_in: unsafe *Expr) -> bool {
        var unsafe *e = self.tu.strip_parens(e_in)
        if e == &null {
            return false
        }

        if isa<NamedIdentExpr>(e) {
            return false
        }

        if isa<ChainExpr>(e) {
            // `.` reaches through a pointer base as well (`self.x` is
            // `this->x`): then the pointer's value is read.
            var unsafe *c = cast<ChainExpr>(e)
            for var i: usize = 0; i < c->steps.size(); ++i {
                var unsafe *st = c->steps.get(i)
                if st->access_kind != ChainExpr::AccessKind::Dot
                    && st->access_kind != ChainExpr::AccessKind::Arrow {
                    return true
                }
            }

            if self._pointer_typed(c->base) || c->steps.size() > 1 {
                return self._reads_state(c->base) || c->steps.size() > 1
            }

            return self._place_moves(c->base)
        }

        if isa<Expressions::SubscriptExpr>(e) {
            var unsafe *s = cast<Expressions::SubscriptExpr>(e)
            if self._reads_state(s->index) {
                return true
            }

            if s->base->type_ != &null && isa<FixedArrayType>(canon_unqual(s->base->type_)) {
                return self._place_moves(s->base)
            }

            return self._reads_state(s->base)
        }

        if isa<Expressions::UnaryOperatorExpr>(e) {
            var unsafe *u = cast<Expressions::UnaryOperatorExpr>(e)
            if u->op_token.kind == TokenKind::OpStar {
                return self._reads_state(u->operand)
            }
        }

        return true
    }

    /// `e` is typed as an imported `T&` (a call returning one).
    priv fn _lref_typed(self, e: unsafe *Expr) -> bool {
        if e == &null || e->type_ == &null {
            return false
        }

        var unsafe *c = canon_unqual(e->type_)
        return c != &null && isa<CXXLValueRefType>(c)
    }

    /// Per positional argument of `n` (args are positional after
    /// CallLowering): whether its parameter is an imported `T&` or
    /// `const T&`, or a Kairo `inout`. `bound_recv`: `obj.m(...)`, whose `self` is no argument.
    /// `borrows` widens it to every parameter a callee can keep a
    /// reference through: a `const` one and an imported `T&&` too.
    priv fn _lref_params(self,
                         n:          unsafe *Expressions::CallExpr,
                         bound_recv: bool,
                         borrows:    bool = false) -> [u8] {
        // u8, not bool: the self-host migration rewrites vec<bool> to vec<u8>
        // by name, and a local named like a field (`out`) dragged the field along.
        var lrs: [u8]
        var f:   unsafe *FunctionDecl = &null
        var is_ctor = n->ctor_decl != &null && isa<FunctionDecl>(n->ctor_decl)
        if is_ctor {
            f = cast<FunctionDecl>(n->ctor_decl)
        } else {
            var unsafe *c = self.tu.strip_parens(n->callee)
            if c != &null && isa<NamedIdentExpr>(c) {
                f = dyn_cast<FunctionDecl>(
                    cast<NamedIdentExpr>(c)->resolved_decl,
                )
            } else if c != &null && isa<ChainExpr>(c) {
                var unsafe *ce = cast<ChainExpr>(c)
                if ce->steps.size() > 0 {
                    f = dyn_cast<FunctionDecl>(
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
            var unsafe *p = f->params[i]
            if p == &null {
                continue
            }

            if p->is_self && skip_self {
                continue
            }

            if p->is_pack {
                break
            }

            // An `inout` parameter is a C++ `T&` too, marked with `&` or not:
            // bound by value, the argument is a copy the callee writes to.
            var lr = p->is_inout()
            if p->type_ != &null {
                var unsafe *t = if (p->type_->canonical != &null) => (p->type_->canonical)
                                else => p->type_
                lr = lr || isa<CXXLValueRefType>(canon_unqual(t))
                if borrows {
                    lr = lr || isa<CXXRValueRefType>(canon_unqual(t))
                }
            }

            if borrows && p->is_const && !p->is_self {
                lr = true
            }

            if lr {
                lrs.push(1)
            } else {
                lrs.push(0)
            }
        }

        return lrs
    }

    priv fn _pointer_typed(self, e: unsafe *Expr) -> bool {
        if e == &null || e->type_ == &null {
            return true
        }

        var unsafe *c = canon_unqual(e->type_)
        return c == &null
            || isa<PointerType>(c)
            || isa<CXXLValueRefType>(c)
            || isa<CXXRValueRefType>(c)
    }

    /// `d` is a local or parameter of the function being lowered that no
    /// pointer, `inout` argument or closure can reach.
    priv fn _state_free_local(self, d: unsafe *Decl) -> bool {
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

        for var i: usize = 0; i < self._escaped.size(); ++i {
            if self._escaped[i] == d {
                return false
            }
        }

        return true
    }

    /// Operand `e` bound ahead of its node, in `stmts`; returns what reads
    /// it. A `place` (an assignment's target, a receiver, an array a
    /// subscript indexes, an `inout` argument) is bound by reference, so it
    /// is evaluated once and written through; a value is copied, which is
    /// the snapshot a later effect must not change, unless its type cannot
    /// be copied (then it is borrowed, here or per instance). A record
    /// value bound for an argument or a field (`consumed`) is moved into it.
    priv fn _hoist(self,
                   e:        unsafe *Expr,
                   stmts:    unsafe *ListBuilder<*Stmt>,
                   consumed: bool,
                   place:    bool) -> unsafe *Expr {
        // `&x` for an `inout` parameter: the marker stays, its place is bound.
        var unsafe *mk = dyn_cast<Expressions::UnaryOperatorExpr>(e)
        if mk != &null && mk->is_mode_marker {
            mk->operand = self._hoist(mk->operand, stmts, false, true)
            return e
        }

        // A pointer or reference read off a record PRVALUE's method
        // (`make().first(1)`, a builder's `-> unsafe *Self`) points into that
        // temporary, which a local bound here would end at its own `;`, before
        // the rest of the statement runs through the pointer. The prvalue is
        // bound first, by value (elided), so it lives to the end of the block
        // the bindings open; the chain then reads off that local.
        if e->type_ != &null && self._pointer_typed(e) {
            self._extend_receiver_temp(e, stmts)
        }

        // A bit-field place: no reference binds it, so its OBJECT is bound
        // (a place, or the pointer it is reached through) and the field is
        // stepped to again from that.
        if place && self._bitfield(e) {
            var unsafe *bc = cast<ChainExpr>(self.tu.strip_parens(e))
            bc->base = self._hoist(
                bc->base,
                stmts,
                false,
                bc->base->is_lvalue() && !self._pointer_typed(bc->base),
            )

            return e
        }

        // No type: a generic body's duck call, typed only per instance. Its
        // local is deduced: `auto&&` for a place, an `auto` copy (the
        // snapshot) for a value, which is what C++ gives it in each instance.
        if e->type_ == &null && !self._materialized(e) {
            var unsafe *nv = self.synth.local(e->range, "ord", &null, e)
            if place {
                nv->place_ref = true
            } else {
                nv->auto_copy = true
            }

            stmts->push(
                DeclStmt::create(
                    self.ctx,
                    e->range,
                    unsafe (nv as unsafe *Decl),
                ),
            )

            return self.synth.use_of(nv, e->range, Expr::ValueCategory::LValue)
        }

        // A value of a generic parameter's type, read in place by a borrow
        // (a `const` parameter, an operator's operand): its instance decides
        // whether it can be copied, so the local is a snapshot where it can
        // and a reference to const where it cannot, as a non-dependent MOVE
        // value below is. An xvalue keeps its `auto` local and its cast.
        if !place
            && e->is_lvalue()
            && !self._materialized(e)
            && e->type_ != &null
            && (e->type_->is_dependent() || e->type_->is_instantiation_dependent())
            && !isa<CXXRValueRefType>(e->type_)
            && !self._bitfield(e) {
            var unsafe *sv = self.synth.local(e->range, "ord", e->type_, e)
            sv->snap_inst = true
            stmts->push(
                DeclStmt::create(
                    self.ctx,
                    e->range,
                    unsafe (sv as unsafe *Decl),
                ),
            )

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
            && !self._materialized(e)
            && e->type_ != &null
            && !e->type_->is_dependent()
            && !e->type_->is_instantiation_dependent()
            && (moves_on_pass(self.sc, e->type_) || cannot_copy(self.sc, e->type_))
        if (place || borrow)
            && e->is_lvalue()
            && !self._materialized(e)
            && e->type_ != &null
            && !self._bitfield(e) {
            // `auto&& p = (e);`: the place itself, its cv and its reference
            // type kept (an imported `T&` return, a const field), and a
            // prvalue C++ sees (a by-value receiver) extended to the block.
            var unsafe *vd = self.synth.local(e->range, "ord", e->type_, e)
            vd->place_ref = true
            stmts->push(
                DeclStmt::create(
                    self.ctx,
                    e->range,
                    unsafe (vd as unsafe *Decl),
                ),
            )

            return self.synth.use_of(vd, e->range, Expr::ValueCategory::LValue)
        }

        // A value that is no builtin, pointer or record (an enum, an ADT's
        // tag, whose type may only be spelled through a generic pattern), or
        // of a dependent type: copied as `auto`, the type C++ deduces.
        var        pv  = e->type_ != &null && !self._materialized(e)
        var unsafe *pc = if (pv) => (canon_unqual(e->type_)) else => &null
        var record = pc != &null
            && pc->kind == TypeKind::RecordType
            && !isa<EnumDecl>(cast<RecordType>(pc)->decl)
        var scalar = pc != &null && (isa<BuiltinType>(pc) || isa<PointerType>(pc))
        if pv
            && !record
            && (!scalar || e->type_->is_dependent() || e->type_->is_instantiation_dependent()) {
            var unsafe *dv = self.synth.local(e->range, "ord", e->type_, e)
            dv->auto_copy = true
            stmts->push(
                DeclStmt::create(
                    self.ctx,
                    e->range,
                    unsafe (dv as unsafe *Decl),
                ),
            )

            var unsafe *du = self.synth.use_of(
                dv,
                e->range,
                Expr::ValueCategory::LValue,
            )

            // An xvalue (`cxx::std::move(x)`, an imported `T&&` return) is copied into an
            // `auto` local, a named lvalue: handed on bare it would COPY again, which a
            // move-only type (`unique_ptr`) forbids. It is passed on as the `T&&` it was.
            if consumed && isa<CXXRValueRefType>(e->type_) {
                return self.synth.cast_to(
                    e->range,
                    du,
                    e->type_,
                    Expressions::CastMode::Default,
                )
            }

            // Consumed, the local is read once: a `fn` value or an ADT is
            // moved on, as a record is (_moved). A `fn` value holding a
            // closure with a MOVE capture traps when copied. A payload-free
            // enum is an `enum class`, read as it is.
            var unsafe *fp = if (pc != &null) => (dyn_cast<FunctionPointerType>(pc)) else => &null
            if consumed
                && (fp != &null && !fp->is_raw || self.synth.is_class_value(pc))
                && !isa<CXXLValueRefType>(e->type_) {
                return self.synth.rref(e->range, du, e->type_)
            }

            return du
        }

        var unsafe *use = self._bind(e, &*stmts)
        if consumed {
            return self._moved(use)
        }

        return use
    }

    /// `e` is `R().m(..)` (or `R().m(..).n(..)`, any depth) whose innermost
    /// receiver is a record prvalue: that prvalue is bound into its own local
    /// in `stmts` and the chain's base rewritten to read it.
    priv fn _extend_receiver_temp(self, e: unsafe *Expr, stmts: unsafe *ListBuilder<*Stmt>) {
        var unsafe *x                      = self.tu.strip_parens(e)
        var unsafe *call                   = dyn_cast<Expressions::CallExpr>(x)
        var        ch:   unsafe *ChainExpr = &null
        if call != &null {
            ch = dyn_cast<ChainExpr>(self.tu.strip_parens(call->callee))
        } else {
            ch = dyn_cast<ChainExpr>(x)
        }

        if ch == &null || ch->base == &null {
            return
        }

        var unsafe *b = ch->base
        // A deeper chain first (`make().a().first(1)`): its own base is the temporary.
        if self._pointer_typed(b) && b->type_ != &null {
            self._extend_receiver_temp(b, stmts)
            return
        }

        if !self._record_prvalue(b) {
            return
        }

        var unsafe *vd = self.synth.local(b->range, "ord", b->type_, b)
        stmts->push(
            DeclStmt::create(self.ctx, b->range, unsafe (vd as unsafe *Decl)),
        )

        ch->base = self.synth.use_of(vd, b->range, Expr::ValueCategory::LValue)
        self._bound_temp = true
    }

    /// `e` is a typed, non-dependent record (no enum) prvalue: a temporary.
    /// `e` is a prvalue of a builtin type with no lang item (one that is no
    /// class, such as `string`) or of a pointer type.
    priv fn _scalar_prvalue(self, e: unsafe *Expr) -> bool {
        if e == &null || e->is_lvalue() || self._materialized(e) || e->type_ == &null {
            return false
        }

        var unsafe *c = canon_unqual(e->type_)
        if c == &null {
            return false
        }

        var unsafe *b = dyn_cast<BuiltinType>(c)
        return (b != &null && b->lang_decl == &null) || isa<PointerType>(c)
    }

    priv fn _record_prvalue(self, e: unsafe *Expr) -> bool {
        if e == &null || e->is_lvalue() || self._materialized(e) || e->type_ == &null {
            return false
        }

        if e->type_->is_dependent() || e->type_->is_instantiation_dependent() {
            return false
        }

        var unsafe *c = canon_unqual(e->type_)
        if c == &null || c->kind != TypeKind::RecordType {
            return false
        }

        return !isa<EnumDecl>(cast<RecordType>(c)->decl)
    }

    /// `e` is a field step that is an imported bit-field: no reference binds
    /// it, so it is never hoisted as a place (_plan leaves its node alone).
    priv fn _bitfield(self, e: unsafe *Expr) -> bool {
        var unsafe *c = dyn_cast<ChainExpr>(self.tu.strip_parens(e))
        if c == &null || c->steps.size() == 0 {
            return false
        }

        var unsafe *fd = dyn_cast<FieldDecl>(
            c->steps.get(c->steps.size() - 1)->resolved_decl,
        )

        return fd != &null && fd->is_bitfield
    }

    /// `*__kairo_tmp(p)` / `__kairo_tmp(p)`: _bind's own case, never bound by
    /// address (the temporary would end at the declaration's `;`).
    priv fn _materialized(self, e: unsafe *Expr) -> bool {
        var unsafe *x = dyn_cast<Expressions::UnaryOperatorExpr>(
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

        var unsafe *inner = dyn_cast<Expressions::UnaryOperatorExpr>(
            self.tu.strip_parens(x->operand),
        )

        return inner != &null && inner->materialize
    }

    /// `n`, an lvalue, after the bindings in `stmts`: as a statement the
    /// node itself ends the block; used as a value or a place, the block
    /// yields its address and is dereferenced, so it stays an lvalue.
    priv fn _close_lvalue(self,
                          n:       unsafe *Expr,
                          stmts:   unsafe *ListBuilder<*Stmt>,
                          as_stmt: bool) -> unsafe *Expr {
        var unsafe *vt = canon_unqual(n->type_)
        if as_stmt && self.tu.record_decl(vt) == &null && (vt == &null || !vt->is_dependent()) {
            stmts->push(ExpressionStmt::create(self.ctx, n->range, n))
            return self.synth.stmt_expr(n, &*stmts, n->type_)
        }

        // A statement expression copy-initializes its value from its last
        // expression even when the value is discarded, so a record lvalue
        // ending the block is copied: a copy a move-only record does not
        // have (`**p = X()`, `v[i] = v[j]`: CL001E). As a statement,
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
            return self.synth.stmt_expr(
                n,
                &*stmts,
                self.sc->builtin(BuiltinKind::Void),
            )
        }

        var unsafe *pt = self.sc->types->pointer(n->type_)
        var unsafe *addr = Expressions::UnaryOperatorExpr::create(
            self.ctx,
            n->range,
            n,
            self.synth.punct(n->range, TokenKind::OpAmp),
            Expressions::UnaryOperatorExpr::Fix::Prefix,
        )

        addr->type_          = pt
        addr->value_category = Expr::ValueCategory::RValue
        stmts->push(
            ExpressionStmt::create(
                self.ctx,
                n->range,
                unsafe (addr as unsafe *Expr),
            ),
        )

        var unsafe *blk = self.synth.stmt_expr(n, &*stmts, pt)
        var unsafe *d = Expressions::UnaryOperatorExpr::create(
            self.ctx,
            n->range,
            blk,
            self.synth.punct(n->range, TokenKind::OpStar),
            Expressions::UnaryOperatorExpr::Fix::Prefix,
        )

        d->type_          = n->type_
        d->value_category = Expr::ValueCategory::LValue
        return d
    }

    ///   Shape::Rect { h: g(), w: f() }
    /// ->
    ///   ({ i32 __kairo_ord0 = g(); i32 __kairo_ord1 = f(); Shape::Rect { w: __kairo_ord1, h: __kairo_ord0 }; })
    fn transform_variant_init_expr(self, n: unsafe *Expressions::VariantInitExpr) -> unsafe *Expr {
        var unsafe *out = ASTWriter<SequenceLowering>::transform_variant_init_expr(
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
            if (n->source_order[i] as usize) != i {
                in_order = false
            }

            if !self.synth.pure_read(n->fields[i]) {
                impure = true
            }
        }

        if in_order || !impure {
            return out
        }

        // Every field must have a type to declare its local with.
        for var i: usize = 0; i < count; ++i {
            if n->fields[i]->type_ == &null {
                return out
            }
        }

        var stmts = self.list_builder<*Stmt>()
        var bound = llvm::SmallVector<unsafe *Expr, 8>()
        bound.resize(count, &null)
        var order = self.synth.written_order(n)
        for var k: usize = 0; k < order.size(); ++k {
            var i = order[k]
            bound[i] = self._moved(self._bind(n->fields[i], &stmts))
        }

        return self.synth.variant_over(
            n,
            Slice<const unsafe *Expr>(bound.data(), bound.size()),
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
    static fn dependent_result(n: unsafe *Expressions::CallExpr) -> bool {
        if !n->is_instantiation_dependent() {
            return false
        }

        var unsafe *t = n->type_
        return t == &null || t->is_dependent() || t->is_instantiation_dependent()
    }

    /// `t` is a generic parameter or a witness's member type.
    static fn dependent_type(t: unsafe *Type) -> bool {
        if t == &null || t->canonical == &null {
            return false
        }

        var unsafe *c = canon_unqual(t->canonical)
        return c != &null
            && (c->kind == TypeKind::GenericParamType || c->kind == TypeKind::AssocType)
    }

    static fn ref_result(n: unsafe *Expressions::CallExpr) -> bool {
        if n->value_category == Expr::ValueCategory::LValue
            || n->value_category == Expr::ValueCategory::XValue {
            return true
        }

        var unsafe *t = n->type_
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
    priv fn _result_sequenceable(self, n: unsafe *Expressions::CallExpr) -> bool {
        if SequenceLowering::ref_result(n) {
            return false
        }

        return true
    }

    /// `T __kairo_ordK = e;` into `stmts`; returns the name that reads it.
    priv fn _bind(self, e: unsafe *Expr, @inout stmts: ListBuilder<*Stmt>) -> unsafe *Expr {
        // `__kairo_tmp(p)` / `*__kairo_tmp(p)`: an extension call's prvalue
        // receiver. A pointer local would end the temporary at its own `;`, so
        // the PRVALUE is bound (elided: no copy or move asked of the type) and
        // its address, or the object, is handed back.
        var unsafe *x    = self.tu.strip_parens(e)
        var unsafe *u    = dyn_cast<Expressions::UnaryOperatorExpr>(x)
        var        deref = false
        if u != &null
            && u->is_prefix()
            && u->resolved_op == &null
            && u->op_token.kind == TokenKind::OpStar {
            var unsafe *inner = dyn_cast<Expressions::UnaryOperatorExpr>(
                self.tu.strip_parens(u->operand),
            )

            u     = if (inner != &null && inner->materialize) => (inner) else => &null
            deref = true
        }

        if u != &null && u->materialize {
            if u->operand->type_ == &null {
                kairo::std::ice_fail(
                    "SequenceLowering: untyped materialized receiver",
                )
            }

            var unsafe *vd = self.synth.local(
                e->range,
                "ord",
                u->operand->type_,
                u->operand,
            )

            self.synth.mark_extended(u->operand)
            stmts.push(
                DeclStmt::create(
                    self.ctx,
                    e->range,
                    unsafe (vd as unsafe *Decl),
                ),
            )

            var unsafe *use = self.synth.use_of(
                vd,
                e->range,
                Expr::ValueCategory::LValue,
            )

            if deref {
                return use
            }

            var unsafe *a = Expressions::UnaryOperatorExpr::create(
                self.ctx,
                e->range,
                use,
                self.synth.punct(e->range, TokenKind::OpAmp),
                Expressions::UnaryOperatorExpr::Fix::Prefix,
            )

            a->type_          = u->type_
            a->value_category = Expr::ValueCategory::RValue
            return a
        }

        var unsafe *t  = e->type_
        var unsafe *vd = self.synth.local(e->range, "ord", t, e)
        self.synth.mark_extended(e) // a slice literal's backing lives in this block.
        stmts.push(
            DeclStmt::create(self.ctx, e->range, unsafe (vd as unsafe *Decl)),
        )

        return self.synth.use_of(vd, e->range, Expr::ValueCategory::LValue)
    }

    /// A record local bound for one payload field is moved into it: nothing
    /// else reads it. A reference-typed local already names its referent.
    priv fn _moved(self, use: unsafe *Expr) -> unsafe *Expr {
        var unsafe *t = use->type_
        if t == &null || isa<CXXLValueRefType>(t) || isa<CXXRValueRefType>(t) {
            return use
        }

        if !self.synth.is_class_value(canon_unqual(t)) {
            return use
        }

        return self.synth.rref(use->range, use, t)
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

    priv fn _fx(self, e: unsafe *Expr) -> u32 {
        if e == &null || self.synth.pure_read(e) {
            return 0
        }

        return 1
    }

    priv fn _skip(self, n: unsafe *Expr) -> bool {
        return n == &null || n->is_poisoned()
    }

    priv fn _fail(self, n: unsafe *Expr, const what: string, k: u32) {
        codegen_ice(
            self.sc->ctx,
            n->range,
            f"SequenceCheck: {what} has {k} operands with an effect in an order C++ leaves unspecified, and SequenceLowering left them unbound (Kairo evaluates left to right)",
        )
    }

    fn visit_binary_operator_expr(self, n: *Expressions::BinaryOperatorExpr) -> bool {
        if self._skip(unsafe (n as unsafe *Expr)) {
            return true
        }

        var k = n->op_token.kind
        if k == TokenKind::OpAmpAmp || k == TokenKind::OpPipePipe {
            return true
        }

        if k == TokenKind::OpLessLess || k == TokenKind::OpGreaterGreater {
            return true
        }

        var c = self._fx(n->lhs) + self._fx(n->rhs)
        if c >= (2 as u32) {
            self._fail(unsafe (n as unsafe *Expr), "a binary operator", c)
        }

        return true
    }

    fn visit_assign_operator_expr(self, n: unsafe *Expressions::AssignOperatorExpr) -> bool {
        if self._skip(n) || n->lhs == &null || n->lhs->type_ == &null {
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

    fn visit_call_expr(self, n: unsafe *Expressions::CallExpr) -> bool {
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
            var unsafe *ch = dyn_cast<ChainExpr>(n->callee)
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
        if self._skip(unsafe (n as unsafe *Expr)) || n->type_ == &null {
            return true
        }

        if !self.synth.out_of_order(
            unsafe (n as unsafe *Expressions::NamedInitializerExpr),
        ) {
            return true
        }

        var c: u32 = 0
        for var i: usize = 0; i < n->fields.size(); ++i {
            c += self._fx(n->fields.get(i)->value)
        }

        if c >= (2 as u32) {
            self._fail(
                unsafe (n as unsafe *Expr),
                "an initializer written out of declaration order",
                c,
            )
        }

        return true
    }

    fn visit_variant_init_expr(self, n: *Expressions::VariantInitExpr) -> bool {
        if self._skip(unsafe (n as unsafe *Expr)) {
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
                unsafe (n as unsafe *Expr),
                "a variant payload written out of declaration order",
                c,
            )
        }

        return true
    }
}
