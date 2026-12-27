/// --- The Kairo Project ------------------ Sema/Expand/EvalIfFolding.k --- ///
///
/// `eval if` folded like `#if`: the untaken branches are discarded,
/// the taken branch's declarations are hoisted into the enclosing
/// scope: before name resolution, or, for a declaration-scope
/// condition that reads a type fact, once types are resolved.
///
///   \detail
///     Compiler/Spec/Eval.md#folding-eval-if. One writer, two evaluators, two slots:
///
///       run()       first in phase E: after I (an imported `eval` constant
///                   is reachable through the overlay) and before V and N,
///                   so no later pass sees an untaken branch. Those may name
///                   what does not exist on this target; they are never
///                   resolved.
///       run_late()  EvalIfLateFolding, in the T stage right after
///                   TypeResolve and RedeclMerge, before InterfaceComposition,
///                   ConstraintExtraction and ChainBinding (Compiler/Spec/Eval.md#deferred-conditions):
///                   the `eval if`s run() deferred (Type facts, below).
///
///       eval if WIDE { eval LINE = 64  fn f() {} } else { eval LINE = 128 }
///     ->
///       eval LINE = 64
///       fn f() {}
///
///     Where the `eval if` stands decides what hoisting means:
///       file scope    the taken statements replace the item; a declaration
///                     other than a variable becomes a Decl item, as the
///                     parser would have made it (EmitPlan reads dc_decls).
///       module body   the carrier EvalBlockDecl is replaced by the taken
///                     declarations in the module's dc_decls.
///       class body    likewise, and each `var` (statement grammar parsed
///                     it, so it is a VariableDecl) becomes a FieldDecl of
///                     the class, each `fn` one of its methods.
///       interface     likewise, each `fn` one of its requirements (an
///                     associated type stays in dc_decls, where
///                     InterfaceComposition reads it); a `var` is SC231E.
///       extension     likewise, each `fn` one of its methods.
///       function body the taken statements are spliced into the enclosing
///                     block: a fold has no scope of its own, as `#if` has
///                     none. An untaken branch's local fn / class leaves the
///                     function's dc_decls.
///
///     \par Tables
///       Frozen tables are never mutated. The parser indexed EVERY branch's
///       declarations into the enclosing table (ASTParse::_index_eval_branches),
///       so each one has its member table and dc links already; this pass
///       builds a new frozen table for every scope it folded in, without
///       the discarded declarations and with each class branch's
///       VariableDecl replaced by its FieldDecl, and swaps it in (the TU's
///       and its module_self's together). ImportResolution::_bind_cxx is
///       the precedent.
///
///     \par Conditions
///       Literals, `!` `&&` `||`, comparisons, the integer arithmetic
///       ConstEval does, parentheses, and an `eval` name (looked up as N
///       would, minus what this pass already discarded) whose initializer
///       folds. `defined!(X)` reaches here as the preprocessor's literal.
///       A condition that does not fold is an error at declaration scope,
///       where the branches decide which declarations exist; in a function
///       body the statement stays and is C++ `if constexpr`.
///
///     \par Type facts (Compiler/Spec/Eval.md#deferred-conditions)
///       `sizeof`, `alignof`, `is_trivially_copyable!`,
///       `is_trivially_destructible!` and, at declaration scope, a
///       comparison of types (`typeof A == B`, `A == B`), directly or in the
///       initializer of an `eval` constant the condition reads, need resolved
///       types, which phase E does not have. At declaration scope such an `eval if` is
///       DEFERRED: it stays where it is with every branch indexed, marked
///       eval_deferred and filed in sc->eval_branches. Its branches are
///       walked now (a nested `eval if` that folds does, and every
///       `defined!` becomes its literal), a class branch's `var` becomes its
///       FieldDecl now (N then binds the field), and a branch may not
///       declare a type, which T would resolve before anything decides
///       whether it exists. A condition naming an `eval` constant that only
///       a deferred branch declares is deferred with it. N, T and
///       RedeclMerge see every branch; two declarations in sibling branches
///       never conflict (EvalBranchTable::exclusive). A function-body
///       `eval if` that reads a fact is marked eval_deferred too, but filed
///       nowhere (sc->deferred_body_ifs counts them): N and T see both
///       branches, each in its own scope, and the late fold keeps the taken
///       branch as a block after a static assertion of each decided
///       condition (_body_late_fold). One the late fold cannot answer (a
///       type parameter, a layout C++ chooses) stays C++ `if constexpr`,
///       which clang decides with its own layouts.
///
///       run_late() answers the facts: `sizeof` / `alignof` from the layout
///       Sema predicts for the target (EnumLayoutQuery::size_of: builtins,
///       pointers, arrays, plain enums and plain records of them), the two
///       triviality facts from ClassLifecycle (facts_of_type_concrete). A
///       fact about a record whose own member set another deferred `eval if`
///       still decides, or a name only such branches declare, waits: the
///       walk repeats while a round folds something, the lifecycle memo is
///       forgotten after each round that changed a member set, and whatever
///       still waits when a round folds nothing is an error (two `eval if`s
///       that decide each other). After each round that decided something,
///       every name N bound to a declaration the fold discarded is bound
///       again to the one that survived under that name (LateFoldRebind),
///       and every type T left waiting on such a name (an extent `[u8; W]`,
///       a value argument `Buf<W>`, and whatever holds one) is resolved
///       again (TypeResolution::resolve_fold_waiting): a record holding one
///       by value waits like a record whose member set is undecided.
///
///   Phase: EXPAND (first), and RESOLVE (EvalIfLateFolding)
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "vector"

import AST::ASTSupport::FrozenList
import AST::Context::ASTContext::ASTContext
import AST::Context::DeclContext::{
    DC_DECLS_SLAB,
    DeclContext,
    DeclContextKind,
}
import AST::Context::SymbolTable::{
    DeclName,
    OverloadCell,
    SymbolTable,
}
import AST::Context::TranslationUnit::ForeignMacroState
import AST::DeclFacts::{
    decl_fields,
    decl_generic_params,
    decl_name,
    decl_name_tok,
}
import AST::ExprFacts::{
    lane_query_of,
    lane_query_value,
}
import AST::Node::Base::{
    Decl,
    Expr,
    Stmt,
    Type,
}
import AST::Node::CanonicalNodes::{
    BuiltinKind,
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
import AST::Node::Declarations
import AST::Node::Expressions::{
    AlignOfExpr,
    BinaryOperatorExpr,
    CallExpr,
    ClosureExpr,
    DefinedExpr,
    OffsetOfExpr,
    ParenExpr,
    SizeOfExpr,
    TypeTraitExpr,
    TypeTraitKind,
    UnaryOperatorExpr,
}
import AST::Node::PrimaryExpressions::{
    BooleanLiteralExpr,
    ChainExpr,
    IntegerLiteralExpr,
    NamedIdentExpr,
}
import AST::Node::Program::{
    TopLevelItem,
    TopLevelKind,
}
import AST::Node::Statements::{
    CompoundStmt,
    ConditionalStmt,
    DeclStmt,
    StaticAssertStmt,
}
import AST::Node::Types::FixedArrayType
import AST::Visitor::ASTWriter::{
    ASTWriter,
    ListBuilder,
}
import AST::Visitor::RecursiveASTVisitor::RecursiveASTVisitor
import Diagnostic::Code::DiagCode
import Diagnostic::NoteText::named_declared_here
import Diagnostic::Registry::DiagID
import Interop::Clang::HeaderSet::HeaderSet
import Interop::Clang::Subtarget::feature_words
import Location::SourceLocation::SourceLocation
import Location::SourceRange::SourceRange
import Macro::UnknownMacro::{
    label_unknown_macro,
    unknown_macro_message,
}
import Memory::ArenaList::ArenaList
import Optimize::EnumLayout::EnumLayoutQuery
import Sema::Check::ClassLifecycle::{
    LifecycleTri,
    lifecycle_of,
}
import Sema::Check::ConstEval::ConstEval
import Sema::Expand::DeclaredQuery::DeclaredQuery
import Sema::Expand::PrimitiveLimit::report_refused_limit
import Sema::Foreign::MacroConst::Report::report_use
import Sema::Lower::LowerSynth::LowerSynth
import Sema::Resolve::NameLookup::NameLookup
import Sema::Resolve::TypeResolve::TypeResolution
import Sema::SemaContext::{
    FoldWaitingType,
    LimitRefusal,
    SemaContext,
}
import Sema::Type::LaneRules::{
    lane_form_is_query,
    lane_query_kind,
}
import Sema::Type::TargetFeatures::this_file_line_adds
import Sema::Type::TypeUtil::TypeUtil
import Support::NullAddr::is_null_addr
import Token::Token::Token
import Token::TokenKind::{
    TokenKind,
    is_annotation,
}

/// What folding a condition came to.
pub enum FoldKind derives u8 {
    /// It does not fold: the reason is EvalIfFolding's `_why`, or none for
    /// an integer that overflowed.
    Failed = 0,
    /// Not decided yet: a type fact E cannot answer, or (late) a fact or a
    /// name another deferred `eval if` still decides. Not a failure.
    Deferred,
    Bool, ///< `b`.
    Int,  ///< `i` (a `defined!` is the literal `1` / `0`).
}

/// A folded condition's value: a bool, or an integer (true when it is not
/// zero). Built only by EvalIfFolding's _no / _defer / _waits / _bool /
/// _int, so `kind` always says which payload is meaningful.
pub struct FoldVal {
    var kind: FoldKind               = FoldKind::Failed
    var b:    bool                   = false
    var i:    Declarations::IntConst
    /// The integer type of `i`, at which an operator on it wraps
    /// (ConstEval::fold_binary); null for a literal.
    var ty: *Type? = null
}

fn fold_ok(const v: FoldVal) -> bool {
    return v.kind == FoldKind::Bool || v.kind == FoldKind::Int
}

fn fold_is_int(const v: FoldVal) -> bool {
    return v.kind == FoldKind::Int
}

fn fold_deferred(const v: FoldVal) -> bool {
    return v.kind == FoldKind::Deferred
}

/// The `{` of each branch of chain `n` but `kept`, where it is spelled; with
/// `extent`, the whole body of each such branch instead.
priv fn dropped_branches(n: *ConditionalStmt, kept: *CompoundStmt?, extent: bool) -> [SourceRange] {
    var out: [SourceRange]
    var *c?                = n
    while c != &null {
        if c->then_ != kept {
            out.push(if (extent) => (c->then_->range) else => c->then_brace)
        }

        var *next? = dyn_cast_if_present<ConditionalStmt>(c->else_)
        if next == &null && c->else_ != &null && c->else_ != kept {
            out.push(if (extent) => (unwrap!(c->else_)->range) else => c->else_brace)
        }

        c = next
    }

    return out
}

/// `brace` opens a branch the diagnostic sits in: it is one of `branches`
/// (DeferredMacroError::branches). False when there are none.
priv fn brace_in(brace: SourceRange, branches: *[SourceRange]?) -> bool {
    if branches == &null {
        return false
    }

    for *b in *unwrap!(branches) {
        if brace.start.raw() == b->start.raw() {
            return true
        }
    }

    return false
}

/// Which fold EvalIfFolding is running: run() is Early; run_late()
/// is Late, then LateFinal for its last round, where nothing may
/// wait any more and a wait is a failure, reported with its reason.
pub enum FoldMode derives u8 {
    Early = 0, ///< E: type facts defer.
    Late,      ///< T: the type facts are answered.
    LateFinal, ///< T, the last round.
}

/// After the late fold (file header, Type facts): every name N bound to a
/// declaration the fold discarded is bound again, to the one that survived
/// under that name in that scope (a sibling branch's), or reported as
/// undeclared, which it now is. N bound such names before anything could
/// say which branch stays: `W` with `eval W` in both branches was a cell of
/// two (candidate_cell, into the table the fold replaced), and a name only
/// one branch declares was bound to it.
pub class LateFoldRebind derives RecursiveASTVisitor<LateFoldRebind> {
    pub var  sc:       *SemaContext
    priv var _dropped: unsafe *[*Decl] = &null

    fn LateFoldRebind(self, sc: *SemaContext, dropped: unsafe *[*Decl]) {
        self.sc       = sc
        self._dropped = dropped
    }

    fn run(self) {
        var *tu? = self.sc->tu
        if tu == &null || tu->program == &null {
            return
        }

        var *items = &unwrap!(tu->program)->items
        for var i: usize = 0; i < items->size(); ++i {
            if self.stop {
                break
            }

            var item = *items->get(i)
            match item.get_kind() {
                case TopLevelKind::Decl {
                    self.dyn()->dispatch_decl(item.as_decl())
                } case TopLevelKind::Stmt {
                    self.dyn()->dispatch_stmt(item.as_stmt())
                } case TopLevelKind::Expr {
                    self.dyn()->dispatch_expr(item.as_expr())
                }
            }
        }
    }

    fn visit_named_ident_expr(self, n: *NamedIdentExpr) -> bool {
        if is_null_addr(n) || n->is_poisoned() {
            return true
        }

        if n->resolved_decl != &null {
            if self._gone(n->resolved_decl) {
                self._rebind(n, unwrap!(n->resolved_decl))
            }

            return true
        }

        var *cell? = n->candidate_cell
        if cell == &null {
            return true
        }

        for var i: usize = 0; i < cell->size(); ++i {
            var *d? = cell->get(i)
            if d != &null && self._gone(d) {
                self._rebind(n, d)
                return true
            }
        }

        return true
    }

    priv fn _gone(self, d: *Decl?) -> bool {
        for var i: usize = 0; i < self._dropped->size(); ++i {
            if (*self._dropped)[i] == d {
                return true
            }
        }

        return false
    }

    /// `n`'s name looked up again in the scope `was` (a discarded
    /// declaration) was declared in: its new table holds the survivors only.
    /// One is bound as N binds one; several stay a cell, as N leaves an
    /// overload set; none is the undeclared name it now is.
    priv fn _rebind(self, n: *NamedIdentExpr, was: *Decl) {
        n->resolved_decl  = &null
        n->candidate_cell = &null
        var *dc? = was->semantic_dc
        var imm  = self.sc->ctx->get_ident_imm(n->name)
        var nm   = self.sc->ctx->get_spelling(n->name)
        if dc != &null && imm != u32::MAX {
            var r = self.sc->lookup.in_context(dc, DeclName::ident(imm), nm)
            if r.single() {
                n->resolved_decl = NameLookup::representative(r.first())
                return
            }

            if r.found() {
                n->candidate_cell = r.cell
                return
            }
        }

        var b = self.sc->diag->report(
            DiagID::R020E,
            n->range.start,
            f"use of undeclared identifier '{nm}'",
        )

        b.first(n->range)
        b.note(
            DiagCode(DiagID::R020N),
            was->range.start,
            f"'{nm}' is declared only in a branch of an 'eval if' that is not taken",
        )->child_first(was->range)
        b.emit()
        n->poison()
    }
}

pub class EvalIfFolding derives ASTWriter<EvalIfFolding> {
    pub var  sc:  *SemaContext
    priv var _ce: ConstEval
    priv var _tu: TypeUtil
    priv var _dq: DeclaredQuery

    /// The scopes a name in a condition is looked up from, innermost last.
    priv var _dcs: [*DeclContext]
    /// > 0 inside a function or closure body.
    priv var _body_depth: u32 = 0
    /// Every declaration in an untaken branch.
    priv var _dropped: [*Decl]
    /// A class branch's VariableDecl and the FieldDecl it became.
    priv var _from: [*Decl]
    priv var _to:   [*Decl]
    /// Scopes whose table holds a branch's declarations (to rebuild).
    priv var _dirty: [*DeclContext]
    /// Why the last condition did not fold, and where.
    priv var _why:    string
    priv var _why_at: *Expr? = null
    /// The declaration the reason is about (a non-eval name), for a note.
    priv var _why_decl: *Decl? = null
    /// The condition failed on a C macro use whose own error is already
    /// out: SC230E would be a second error for one mistake.
    priv var _why_said: bool = false
    /// The branch the last _choose took.
    priv var _taken: *CompoundStmt? = null
    /// Per folded `eval if`, two entries: its whole range, then the range
    /// of the branch it kept (invalid when it kept none).
    priv var _folded: [SourceRange]
    /// Per folded `eval if`, the `{` of each branch it discarded
    /// (ConditionalStmt::then_brace), for a chain a macro made.
    priv var _dropped_braces: [[SourceRange]]
    /// The same, the whole body of each discarded branch (a condition is
    /// no part of one).
    priv var _dropped_spans: [[SourceRange]]
    /// E only: the range of each `eval if` left to the late fold.
    priv var _waits_at: [SourceRange]
    /// E only: each of those in a generic body, where the late fold may
    /// leave it to the instances. Inner ones first.
    priv var _waits_generic: [*ConditionalStmt]
    /// Each `eval if` of this run that stays `if constexpr` in a generic
    /// body: each instance instantiates only the branch it takes. Inner
    /// ones first.
    priv var _per_instance: [*ConditionalStmt]
    /// Each condition the last _choose decided, and its truth, in chain
    /// order: what a late body fold pins (_body_pins).
    priv var _decided:     [*Expr]
    priv var _decided_val: [u8]
    /// The last lookup found only declarations a deferred `eval if` may
    /// still discard: the condition waits for it rather than fails.
    priv var _pending_name: bool     = false
    priv var _mode:         FoldMode = FoldMode::Early ///< run() is Early; run_late() moves it on.
    /// This late round folded something / left something waiting.
    priv var _progress: bool = false
    priv var _waiting:  bool = false
    /// The failure _report is about is a fact about a type parameter
    /// (SC132E), not a condition that does not fold.
    priv var _dep: bool = false
    /// Type-fact leaves the late fold has answered so far: _ref compares it
    /// around an initializer to know whether a constant read one (_pin).
    priv var _leaves: u32 = 0

    /// run_late(): the type facts are answered, not deferred.
    priv fn _late(self) -> bool {
        return self._mode != FoldMode::Early
    }

    /// The last late round: nothing may wait any more.
    priv fn _final(self) -> bool {
        return self._mode == FoldMode::LateFinal
    }

    // Never transferred: a pass is built where it runs. ASTWriter is
    // copyable, which a non-transferable class may derive and a move-only
    // one may not.
    @copy fn EvalIfFolding(self, const other: Self) = delete
    @move fn EvalIfFolding(self, other: Self) = delete

    fn EvalIfFolding(self, sc: *SemaContext) {
        self.sc  = sc
        self.ctx = sc->ctx
        self._ce = ConstEval(sc)
        self._tu = TypeUtil(sc)
        self._dq = DeclaredQuery(sc)
    }

    fn run(self) {
        if self.sc->tu == &null {
            return
        }

        if !self._has_eval_if() {
            return
        }

        self._dcs.push(unwrap!(self.sc->tu))
        var run_tu = unwrap!(self.sc->tu)
        ASTWriter<EvalIfFolding>::run(self, run_tu)
        for var i: usize = 0; i < self._dirty.size(); ++i {
            self._rebuild_table(self._dirty[i])
        }

        self._drop_out_of_line()
        self._report_deferred_macros()
        self._report_limit_refusals()
    }

    /// Each diagnostic the preprocessor left to Sema
    /// (TranslationUnit::deferred_macro_errors) that no fold of this run
    /// discarded. A compile_* diagnostic in an `eval if` that waits for the
    /// late fold waits with it (sc->held_macro_diags), and so does an unknown
    /// macro there in a generic body, once its branch no longer holds what
    /// the macro left unparsed (_drop_unknown). An unknown macro elsewhere is
    /// reported now: N and T would only add errors about what it would have
    /// declared. In an `eval if` that stays `if constexpr` a diagnostic is
    /// its instances' in a generic body (_per_instance_diag), else reported
    /// now, since every branch is kept.
    priv fn _report_deferred_macros(self) {
        self.sc->held_macro_diags.clear()
        var count = unwrap!(self.sc->tu)->deferred_macro_errors.size()
        for var i: usize = 0; i < count; ++i {
            var *entry = unwrap!(self.sc->tu)->deferred_macro_errors.get(i)
            var at     = entry->site.start
            if self._discarded(at, &entry->branches) {
                continue
            }

            if self._inside_waiting(at)
                && (entry->code != (DiagID::R013E as u32) || self._drop_unknown(i)) {
                self.sc->held_macro_diags.push(i)
                continue
            }

            if !self._per_instance_diag(i) {
                self._report_deferred(i)
            }
        }

        self._place_foreign_unknowns()
    }

    /// Each limit PrimitiveLimitDesugar refused (sc->limit_refusals) that no
    /// fold of this run discarded with its branch. One in an `eval if` that
    /// waits for the late fold waits with it; the late fold keeps no waiting
    /// list (`_waits_at` is E's), so it reports what is left.
    priv fn _report_limit_refusals(self) {
        var held: [LimitRefusal]
        for *r in self.sc->limit_refusals {
            if self._discarded(r->range.start, null, true) {
                continue
            }

            if self._inside_waiting(r->range.start) {
                held.push(*r)
                continue
            }

            report_refused_limit(self.sc, r->range, r->b, r->k)
        }

        self.sc->limit_refusals = held
    }

    /// A bare `NAME!` of a file with an ffi import is a C macro use, and one
    /// no header defines is an unknown macro too, known since
    /// ForeignMacroResolve: the same rule, for a branch that each instance
    /// decides or that waits in a generic body. Anywhere else the use is
    /// reported where its literal is read (report_foreign_use).
    priv fn _place_foreign_unknowns(self) {
        self.sc->held_foreign_uses.clear()
        var *uses = &unwrap!(self.sc->tu)->foreign_macro_uses
        for var i: usize = 0; i < uses->size(); ++i {
            var *u = uses->get(i)
            if u->state != ForeignMacroState::Failed
                || u->diags.size() == 0
                || u->diags[0].code != (DiagID::R013E as u32)
                || self._discarded(u->site.start) {
                continue
            }

            var *waits? = self._branch_of(
                &self._waits_generic,
                u->site.start,
                null,
            )

            var *b? = self._innermost(
                waits,
                self._branch_of(&self._per_instance, u->site.start, null),
            )

            if b == &null {
                continue
            }

            self._replace_unknown(unwrap!(b), u->site, unknown_macro_message(u->name))
            if waits != &null {
                self.sc->held_foreign_uses.push(i)
            }
        }
    }

    /// The late fold's half of _report_deferred_macros: each held
    /// diagnostic (and limit refusal) that no late fold discarded. One the
    /// late fold could not decide either (`if constexpr`) is in a kept branch.
    priv fn _report_held_macros(self) {
        for var k: usize = 0; k < self.sc->held_macro_diags.size(); ++k {
            var i      = self.sc->held_macro_diags[k]
            var *entry = unwrap!(self.sc->tu)->deferred_macro_errors.get(i)
            if !self._discarded(entry->site.start, &entry->branches)
                && !self._per_instance_diag(i) {
                self._report_deferred(i)
            }
        }

        self.sc->held_macro_diags.clear()
        for var i in self.sc->held_foreign_uses {
            var *u = unwrap!(self.sc->tu)->foreign_macro_uses.get(i)
            if !self._discarded(u->site.start)
                && self._branch_of(&self._per_instance, u->site.start, null) == &null {
                report_use(self.sc, u)
            }
        }

        self.sc->held_foreign_uses.clear()
        self._report_limit_refusals()
    }

    /// `at` is in a branch a fold of this run discarded. In a chain a macro
    /// made every branch reads at the invocation, so the kept branch's
    /// range holds `at` too: there the branch is the one whose `{` is among
    /// `branches` (DeferredMacroError::branches), when the caller has them.
    ///
    /// shortcut: one invocation that expands the same macro-made chain
    /// twice gives both copies the same `{`, so a branch one copy dropped
    /// drops the other copy's diagnostics too; upgrade by naming a branch
    /// per expansion if that shape shows up.
    ///
    /// `in_body`: only a discarded branch's body counts, not the condition
    /// of a statement that folded (a limit refusal there is the condition's
    /// own error).
    priv fn _discarded(self,
                       at:       SourceLocation,
                       branches: *[SourceRange]? = null,
                       in_body:  bool = false) -> bool {
        for var j: usize = 0; j < self._folded.size(); j += 2 {
            if !self._folded[j].contains(at) {
                continue
            }

            if !(self._folded[j + 1].is_valid() && self._folded[j + 1].contains(at)) {
                if !in_body {
                    return true
                }

                for *sp in self._dropped_spans[j / 2] {
                    if sp->contains(at) {
                        return true
                    }
                }

                continue
            }

            for *d in self._dropped_braces[j / 2] {
                if brace_in(*d, branches) {
                    return true
                }
            }
        }

        return false
    }

    /// `at` is in an `eval if` E left to the late fold.
    priv fn _inside_waiting(self, at: SourceLocation) -> bool {
        for var j: usize = 0; j < self._waits_at.size(); ++j {
            if self._waits_at[j].contains(at) {
                return true
            }
        }

        return false
    }

    /// Entry `i`, when it sits in a branch of an `eval if` that stays
    /// `if constexpr` in a generic body (_per_instance): becomes a statement
    /// at the head of that branch instead of a diagnostic now. An instance
    /// instantiates only the branch it takes ([stmt.if]/2), and the statement
    /// names no parameter and is checked only when instantiated, so the
    /// backend reports it at each instance that takes the branch and at no
    /// other. A compile_error! is `eval assert false, "msg"`; the others are
    /// a StaticAssertStmt::report, an unknown macro's in place of the whole
    /// body. False when `i` is no such entry: it is reported now.
    priv fn _per_instance_diag(self, i: usize) -> bool {
        var *entry = unwrap!(self.sc->tu)->deferred_macro_errors.get(i)
        if is_null_addr(self.ctx->sm) {
            return false
        }

        var *b? = self._branch_of(
            &self._per_instance,
            entry->site.start,
            &entry->branches,
        )

        if b == &null {
            return false
        }

        var *branch = unwrap!(b)
        if entry->code == (DiagID::R013E as u32) {
            // held from E: already there
            if !self._late() {
                self._replace_unknown(
                    branch,
                    entry->site,
                    self._unknown_text(i),
                )
            }

            return true
        }

        var error = entry->code == (DiagID::R010E as u32)
        var *sa = self._instance_stmt(
            entry->site,
            entry->code,
            if (error) => (entry->value.copy()) else => entry->message.copy(),
        )

        var body = ListBuilder<*Stmt>(self.sc->ctx)
        body.push(sa)
        for var k: usize = 0; k < branch->body.size(); ++k {
            body.push(branch->body[k])
        }

        body.freeze_into(&branch->body)
        if error {
            sa->message = sa->report
            sa->report  = &null
        }

        return true
    }

    /// Entry `i`, an unknown macro, when an `eval if` in a generic body that
    /// waits for the late fold holds it: its branch becomes the diagnostic
    /// now, before N and T read the branch. The late fold drops it with the
    /// branch, leaves it to the instances, or reports it (_report_held_macros).
    priv fn _drop_unknown(self, i: usize) -> bool {
        var *entry = unwrap!(self.sc->tu)->deferred_macro_errors.get(i)
        if is_null_addr(self.ctx->sm) {
            return false
        }

        var at = entry->site.start
        var *waits? = self._branch_of(
            &self._waits_generic,
            at,
            &entry->branches,
        )

        if waits == &null {
            return false
        }

        var *b? = self._innermost(
            waits,
            self._branch_of(&self._per_instance, at, &entry->branches),
        )

        self._replace_unknown(unwrap!(b), entry->site, self._unknown_text(i))
        return true
    }

    priv fn _unknown_text(self, i: usize) -> string {
        var *entry = unwrap!(self.sc->tu)->deferred_macro_errors.get(i)
        return unknown_macro_message(self.ctx->sm->get_text(entry->name))
    }

    /// `branch` holds an unknown macro: its body becomes the diagnostic, with
    /// the ones already put there. The rest of the body reads whatever the
    /// macro would have made, so it is neither resolved nor typed.
    priv fn _replace_unknown(self, branch: *CompoundStmt, site: SourceRange, const text: string) {
        var *sa = self._instance_stmt(site, DiagID::R013E as u32, text)
        sa->unknown_body = true
        var body = ListBuilder<*Stmt>(self.sc->ctx)
        for var k: usize = 0; k < branch->body.size(); ++k {
            var *old? = dyn_cast<StaticAssertStmt>(branch->body[k])
            if old != &null && old->report_code != 0 {
                body.push(branch->body[k])
            }
        }

        body.push(sa)
        body.freeze_into(&branch->body)
    }

    /// The statement that reports `text` under `code` for an instance.
    priv fn _instance_stmt(self,
                           site:       SourceRange,
                           code:       u32,
                           const text: string) -> *StaticAssertStmt {
        var bytes: [u8]
        for var k: usize = 0; k < text.size(); ++k {
            bytes.push(text.data()[k])
        }

        var synth = LowerSynth(self.sc)
        var *sa = StaticAssertStmt::create(
            self.sc->ctx,
            site,
            BooleanLiteralExpr::create(self.sc->ctx, site, false),
            &null,
        )

        sa->report      = synth.bytes_literal(site, &bytes, &null)
        sa->report_code = code
        return sa
    }

    /// The innermost branch of `chains` that holds `at`, or null.
    priv fn _branch_of(self,
                       chains:   *[*ConditionalStmt],
                       at:       SourceLocation,
                       branches: *[SourceRange]?) -> *CompoundStmt? {
        var found: *CompoundStmt? = null
        for var k: usize = 0; k < chains->size(); ++k {
            found = self._innermost(
                found,
                self._branch_at((*chains)[k], at, branches),
            )
        }

        return found
    }

    /// The inner of two branches that hold one place: an outer branch holds
    /// an inner one's range. Nested chains a macro made share one range; the
    /// chains are listed inner first, so an equal range keeps `a`.
    priv fn _innermost(self, a: *CompoundStmt?, b: *CompoundStmt?) -> *CompoundStmt? {
        if a == &null || b == &null {
            return if (a == &null) => (b) else => a
        }

        var ra = unwrap!(a)->range
        var rb = unwrap!(b)->range
        return if (ra.contains(rb.start) && !rb.contains(ra.start)) => (b) else => a
    }

    /// The branch of chain `n` that holds `at`. A chain a macro made shares
    /// the invocation's range in every branch, so there the branch is the
    /// one whose `{` is among `branches`, as in _discarded. Null when no
    /// branch holds `at`, or more than one does and none is so named.
    priv fn _branch_at(self,
                       n:        *ConditionalStmt,
                       at:       SourceLocation,
                       branches: *[SourceRange]?) -> *CompoundStmt? {
        var found:  *CompoundStmt? = null
        var braced: *CompoundStmt? = null
        var hits:   u32            = 0
        var *c?                    = n
        while c != &null {
            if !is_null_addr(c->then_) && c->then_->range.contains(at) {
                found = c->then_
                hits += 1
                if brace_in(c->then_brace, branches) {
                    braced = c->then_
                }
            }

            if c->else_ == &null {
                break
            }

            if isa_and_present<ConditionalStmt>(c->else_) {
                c = cast<ConditionalStmt>(unwrap!(c->else_))
                continue
            }

            var *eb? = dyn_cast_if_present<CompoundStmt>(c->else_)
            if eb != &null && eb->range.contains(at) {
                found = eb
                hits += 1
                if brace_in(c->else_brace, branches) {
                    braced = eb
                }
            }

            break
        }

        return if (hits == 1) => (found) else => braced
    }

    /// Entry `i` of TranslationUnit::deferred_macro_errors, reported as the
    /// preprocessor would have reported it.
    priv fn _report_deferred(self, i: usize) {
        var *entry = unwrap!(self.sc->tu)->deferred_macro_errors.get(i)
        if entry->code == (DiagID::R013E as u32) {
            var nm = string()
            if !is_null_addr(self.ctx->sm) {
                nm = self.ctx->sm->get_text(entry->name)
            }

            var u = self.sc->diag->report(
                DiagID::R013E,
                entry->site.start,
                unknown_macro_message(nm),
            )

            label_unknown_macro(&u, entry->site, entry->written)
            u.emit()
            return
        }

        var b = self.sc->diag->report(
            entry->code as DiagID,
            entry->site.start,
            entry->message.copy(),
        )

        b.first(entry->site)
        if entry->site.start.id != entry->written.start.id {
            b.note(
                entry->written.start,
                "diagnostic emitted from this macro body",
            )->child_first(entry->written)
        }

        b.emit()
    }

    /// EvalIfLateFolding (file header, Type facts). Each round walks the TU
    /// once and folds every deferred `eval if` it can answer; a round that
    /// folds nothing while something waits is followed by one last round
    /// that reports what waits.
    fn run_late(self) {
        var *tu? = self.sc->tu
        if tu == &null {
            return
        }

        if self.sc->eval_branches.pending() == 0 && self.sc->deferred_body_ifs == 0 {
            self._report_held_macros()
            return
        }

        // An error above (an unresolved type in a condition, a redefinition)
        // stops the schedule at the end of this stage; folding over it would
        // only add a second error for the same mistake. What E held for
        // this fold is dropped: its branch was never decided.
        if self.sc->errored() {
            self.sc->held_macro_diags.clear()
            self.sc->limit_refusals.clear()
            return
        }

        self._mode = FoldMode::Late
        while true {
            self._progress = false
            self._waiting  = false
            self._dcs.clear()
            self._dcs.push(tu)
            ASTWriter<EvalIfFolding>::run(self, tu)
            for var i: usize = 0; i < self._dirty.size(); ++i {
                self._rebuild_table(self._dirty[i])
            }

            self._dirty.clear()
            self._drop_out_of_line()
            // A member set changed: a fact computed this round about a record
            // that holds the folded one by value describes the old set, and
            // so does one about a record whose field's extent was waiting.
            if self._progress {
                self._settle(false)
                lifecycle_of(self.sc)->forget_facts()
            }

            if !self._waiting || self._final() {
                break
            }

            if !self._progress {
                self._mode = FoldMode::LateFinal
            }
        }

        // Nothing decides another `eval if` now: a type still waiting reads
        // a name that never got decided. With an error above (the SC230E
        // for that `eval if`) the stage stops at its end, so the type
        // needs no second report; otherwise it is reported as such.
        if self.sc->fold_waiting.size() > 0 && !self.sc->errored() {
            self._settle(true)
        }

        self._report_held_macros()
    }

    /// After a round that decided something: names bound to a discarded
    /// declaration bound again (LateFoldRebind), then every type T left for
    /// this fold (SemaContext::fold_waiting) resolved again with them, so
    /// the next round's facts and every pass after T read final
    /// canonicals. A type in a discarded branch is gone with it.
    priv fn _settle(self, last: bool) {
        if self._dropped.size() > 0 {
            var rb = LateFoldRebind(self.sc, unsafe &self._dropped)
            rb.run()
        }

        if self.sc->fold_waiting.size() == 0 {
            return
        }

        var todo: [FoldWaitingType]
        for var i: usize = 0; i < self.sc->fold_waiting.size(); ++i {
            var *t? = self.sc->fold_waiting[i].t
            if t != &null && !self._discarded(t->range.start) {
                todo.push(self.sc->fold_waiting[i])
            }
        }

        self.sc->fold_waiting.clear()
        var tr = TypeResolution(self.sc)
        tr.resolve_fold_waiting(&todo, last)
    }

    /// # scopes

    fn transform_module_decl(self, n: *Declarations::ModuleDecl) -> [*Decl] {
        self._dcs.push(n)
        var out = ASTWriter<EvalIfFolding>::transform_module_decl(self, n)
        self._dcs.pop()
        return out
    }

    fn transform_class_decl(self, n: *Declarations::ClassDecl) -> [*Decl] {
        self._dcs.push(n)
        var out = ASTWriter<EvalIfFolding>::transform_class_decl(self, n)
        self._dcs.pop()
        self._members_from_branches(n, &n->fields, &n->methods)
        return out
    }

    fn transform_struct_decl(self, n: *Declarations::StructDecl) -> [*Decl] {
        self._dcs.push(n)
        var out = ASTWriter<EvalIfFolding>::transform_struct_decl(self, n)
        self._dcs.pop()
        self._members_from_branches(n, &n->fields, &n->methods)
        return out
    }

    fn transform_interface_decl(self, n: *Declarations::InterfaceDecl) -> [*Decl] {
        self._dcs.push(n)
        var out = ASTWriter<EvalIfFolding>::transform_interface_decl(self, n)
        self._dcs.pop()
        self._methods_from_branches(n, &n->methods, "an interface")
        return out
    }

    fn transform_extension_decl(self, n: *Declarations::ExtensionDecl) -> [*Decl] {
        self._dcs.push(n)
        var out = ASTWriter<EvalIfFolding>::transform_extension_decl(self, n)
        self._dcs.pop()
        self._methods_from_branches(n, &n->methods, "an extension")
        return out
    }

    fn transform_function_decl(self, n: *Declarations::FunctionDecl) -> [*Decl] {
        // A body's `eval if` was folded by E, or is one E deferred on a type
        // fact (deferred_body_ifs), or is `if constexpr`.
        if self._late() && self.sc->deferred_body_ifs == 0 {
            return self._one_decl(n)
        }

        self._dcs.push(n)
        self._body_depth += 1
        var out = ASTWriter<EvalIfFolding>::transform_function_decl(self, n)
        self._body_depth -= 1
        self._dcs.pop()
        self._drop_from_dc(n)
        return out
    }

    fn transform_closure_expr(self, n: *ClosureExpr) -> *Expr {
        self._body_depth += 1
        var *out = ASTWriter<EvalIfFolding>::transform_closure_expr(self, n)

        self._body_depth -= 1
        return out
    }

    /// # the fold

    /// A file-scope or function-body `eval if`.
    fn transform_conditional_stmt(self, n: *ConditionalStmt) -> [*Stmt] {
        if !n->is_eval {
            return ASTWriter<EvalIfFolding>::transform_conditional_stmt(self, n)
        }

        // The late fold decides only what E deferred. What E left to the
        // instances is listed again: a diagnostic E held may be in it.
        if self._late() && !n->eval_deferred {
            var out = ASTWriter<EvalIfFolding>::transform_conditional_stmt(
                self,
                n,
            )

            if self._body_depth > 0 && self._generic_owner(false) != &null {
                self._per_instance.push(n)
            }

            return out
        }

        var r = self._choose(n)
        if r != 1 {
            if self._body_depth > 0 {
                self._body_undecided(n, r)
                // `if constexpr`: both branches stay, and are resolved and typed.
                var out = ASTWriter<EvalIfFolding>::transform_conditional_stmt(
                    self,
                    n,
                )

                if self._generic_owner(false) != &null {
                    if n->eval_deferred {
                        self._waits_generic.push(n)
                    } else {
                        self._per_instance.push(n)
                    }
                }

                return out
            }

            // A type fact (r == 2) waits; anything else was reported, and the
            // schedule stops at the end of this stage.
            if r == 2 {
                self._wait(n, self._record_of_top())
            }

            return self._one_stmt(n)
        }

        var *taken? = self._taken
        if self._body_depth == 0 {
            self._mark_dirty(self._dcs[self._dcs.size() - 1])
        }

        if self._late() && self._body_depth > 0 {
            var kept = self._body_late_fold(n, taken)
            self.sc->folded_eval_ifs.push(kept.copy())
            return kept
        }

        var out: [*Stmt]
        if taken == &null {
            return out
        }

        for var i: usize = 0; i < taken->body.size(); ++i {
            var rs = self.dyn()->transform_stmt(taken->body[i])
            for var j: usize = 0; j < rs.size(); ++j {
                out.push(rs[j])
            }
        }

        if self._body_depth > 0 {
            self.sc->folded_eval_ifs.push(out.copy())
        }

        return out
    }

    /// A function-body `eval if` _choose did not decide (`r`: 2 waits on
    /// a type fact, 0 does not fold). E leaves one that waits to the late
    /// fold, which sees resolved types; what the late fold cannot decide
    /// either stays C++ `if constexpr`, which clang decides with its own
    /// layouts.
    priv fn _body_undecided(self, n: *ConditionalStmt, r: i32) {
        if !self._late() {
            if r == 2 && !n->eval_deferred {
                n->eval_deferred = true
                self.sc->deferred_body_ifs += 1
            }

            if r == 2 {
                self._waits_at.push(n->range)
            }

            return
        }

        if !n->eval_deferred {
            return
        }

        if r == 2 && !self._final() {
            self._waiting = true
            return
        }

        self._body_settled(n)
    }

    priv fn _body_settled(self, n: *ConditionalStmt) {
        n->eval_deferred = false
        if self.sc->deferred_body_ifs > 0 {
            self.sc->deferred_body_ifs -= 1
        }
    }

    /// The late fold of a function-body `eval if`: `taken` stays a block,
    /// since N bound its names in the branch's own scope, after a static
    /// assertion of each decided condition (_body_pins). The untaken
    /// branches are neither typed nor emitted, as in E's fold.
    priv fn _body_late_fold(self, n: *ConditionalStmt, taken: *CompoundStmt?) -> [*Stmt] {
        self._body_settled(n)
        var out = self._body_pins()
        if taken == &null {
            return out
        }

        var rs = self.dyn()->transform_stmt(taken)
        for var i: usize = 0; i < rs.size(); ++i {
            out.push(rs[i])
        }

        return out
    }

    /// `eval assert` of each condition the last _choose decided, negated
    /// where it was false. The fold read a layout Sema predicts
    /// (EnumLayoutQuery::size_of) or a fact ClassLifecycle infers; clang
    /// checks the same condition with its own, so a disagreement is a build
    /// error instead of the wrong branch run in silence.
    priv fn _body_pins(self) -> [*Stmt] {
        var out:  [*Stmt]
        var synth         = LowerSynth(self.sc)
        for var i: usize = 0; i < self._decided.size(); ++i {
            var *c = self._decided[i]
            if is_null_addr(c) {
                continue
            }

            if self._decided_val[i] == 0 {
                c = synth.logical_not(c->range, c)
                // X types the pin: the operand under it is not typed yet.
                c->type_          = &null
                c->value_category = Expr::ValueCategory::Unknown
            }

            out.push(StaticAssertStmt::create(self.sc->ctx, c->range, c, &null))
        }

        return out
    }

    /// A module- or class-body `eval if` (the carrier holds it). An `eval
    /// for` there stays for FeatureGateCheck.
    fn transform_eval_block_decl(self, n: *Declarations::EvalBlockDecl) -> [*Decl] {
        if n->stmt == &null || !isa_and_present<ConditionalStmt>(n->stmt) {
            return ASTWriter<EvalIfFolding>::transform_eval_block_decl(self, n)
        }

        var *c = cast<ConditionalStmt>(unwrap!(n->stmt))
        if self._late() && !c->eval_deferred {
            return self._one_decl(n)
        }

        var r = self._choose(c)
        if r != 1 {
            // A local class's (in a function body) is not deferred, as a
            // body's `eval if` is not: it stays.
            if r == 2 && self._body_depth == 0 {
                self._wait(c, self._record_of_top())
            }

            return self._one_decl(n)
        }

        var *taken? = self._taken
        self._mark_dirty(self._dcs[self._dcs.size() - 1])
        var out: [*Decl]
        if taken == &null {
            return out
        }

        for var i: usize = 0; i < taken->body.size(); ++i {
            var rs = self.dyn()->transform_stmt(taken->body[i])
            for var j: usize = 0; j < rs.size(); ++j {
                var *ds? = dyn_cast<DeclStmt>(rs[j])
                if ds != &null && !is_null_addr(ds->decl) {
                    out.push(ds->decl)
                    continue
                }

                // A nested deferred `eval if` that still waits keeps a
                // carrier, as the parser gave it one, for the next round; an
                // `eval assert` keeps one for codegen.
                var *w? = dyn_cast<ConditionalStmt>(rs[j])
                if (w != &null && w->eval_deferred) || isa<StaticAssertStmt>(rs[j]) {
                    out.push(self._carrier(rs[j]))
                    continue
                }

                self._not_a_member(rs[j])
            }
        }

        return out
    }

    /// `s` (a waiting `eval if`, or an `eval assert`) hoisted from a taken
    /// branch at declaration scope: in an EvalBlockDecl of the scope being
    /// folded, as the parser carries one written there.
    priv fn _carrier(self, s: *Stmt) -> *Declarations::EvalBlockDecl {
        var *carrier = Declarations::EvalBlockDecl::create(self.ctx, s->range)
        carrier->stmt        = s
        carrier->lexical_dc  = self._dcs[self._dcs.size() - 1]
        carrier->semantic_dc = self._dcs[self._dcs.size() - 1]
        return carrier
    }

    /// File scope: a hoisted declaration other than a variable is a Decl
    /// item, as the parser makes it, so the TU's dc_decls holds it. A
    /// hoisted `eval assert` is a check of the file, never a statement of
    /// its script: a Decl item too, in its carrier.
    fn rebuild_toplevel_items(self, items: *ArenaList<TopLevelItem>) {
        ASTWriter<EvalIfFolding>::rebuild_toplevel_items(self, items)
        var buf = ArenaList<TopLevelItem>()
        buf.set_allocator(&self.ctx->ast_alloc)
        for var i: usize = 0; i < items->size(); i++ {
            var item = *items->get(i)
            if item.kind == TopLevelKind::Stmt {
                var *ds? = dyn_cast<DeclStmt>(item.as_stmt())
                // Only a fold puts a non-variable DeclStmt at file scope: the
                // parser makes every other declaration a Decl item.
                if ds != &null
                    && !is_null_addr(ds->decl)
                    && !isa<Declarations::VariableDecl>(ds->decl) {
                    buf.push(TopLevelItem::from_decl(ds->decl))
                    continue
                }

                // Only a fold puts one there too: the parser carries it.
                if isa<StaticAssertStmt>(item.as_stmt()) {
                    buf.push(
                        TopLevelItem::from_decl(self._carrier(item.as_stmt())),
                    )

                    continue
                }
            }

            buf.push(item)
        }

        *items = buf
    }

    /// Which branch `n` takes, into `_taken` (null: none). 1 when decided;
    /// 0 when the condition does not fold (reported, unless in a function
    /// body); 2 when it waits: for the late fold (E), or for another
    /// deferred `eval if` (a late round). An else-if chain waits at its first
    /// link that does: an earlier link that folded false is seen again.
    priv fn _choose(self, n: *ConditionalStmt) -> i32 {
        var *c                     = n
        var chosen: *CompoundStmt? = null
        var found                  = false
        self._decided.clear()
        self._decided_val.clear()
        while !is_null_addr(c) && !found {
            self._why          = ""
            self._why_at       = &null
            self._why_decl     = &null
            self._why_said     = false
            self._pending_name = false
            self._dep          = false
            var v = self._fold(c->cond, 0)
            if fold_deferred(v) {
                return 2
            }

            if !fold_ok(v) {
                if self._body_depth == 0 && !self._why_said {
                    self._report(c)
                }

                // Reported: what waits on it goes on (the error stops the run
                // anyway) rather than add a second error for one mistake. Not
                // in the last round, where each waiting one is reported itself.
                if self._late() && !self._final() {
                    self.sc->eval_branches.retire(n)
                }

                return 0
            }

            self._decided.push(c->cond)
            self._decided_val.push(
                if (self._truth(v)) => (1 as u8) else => (0 as u8),
            )

            if self._truth(v) {
                chosen = c->then_
                found  = true
                break
            }

            if c->else_ == &null {
                break
            }

            if isa_and_present<ConditionalStmt>(c->else_) {
                c = cast<ConditionalStmt>(unwrap!(c->else_))
                continue
            }

            chosen = dyn_cast_if_present<CompoundStmt>(c->else_)
            found  = true
        }

        self._drop_untaken(n, chosen)
        self._taken = chosen
        self._folded.push(n->range)
        self._folded.push(
            if (chosen != &null) => (chosen->range) else => SourceRange::invalid(),
        )

        self._dropped_braces.push(dropped_branches(n, chosen, false))
        self._dropped_spans.push(dropped_branches(n, chosen, true))

        if self._late() {
            self.sc->eval_branches.retire(n)
            self._progress = true
        }

        return 1
    }

    priv fn _truth(self, v: FoldVal) -> bool {
        if fold_is_int(v) {
            return v.i.mag != (0 as u64)
        }

        return v.b
    }

    priv fn _report(self, c: *ConditionalStmt) {
        var *at = if (self._why_at != &null) => (self._why_at) else => c->cond
        if self._dep {
            self._report_dependent(at)
            return
        }

        var why = if (self._why.size() > 0) => (self._why.copy())
                  else => "it is not a compile-time constant"
        var by_when = if (self._late()) => ("must fold once types are resolved")
                      else => "must fold before names are resolved"
        var b = self.sc->diag->report(
            DiagID::SC230E,
            at->range.start,
            f"the condition of an 'eval if' outside a function body {by_when}; {why}",
        )

        b.first(at->range)
        var *vd? = if (self._why_decl != &null) => (dyn_cast<Declarations::VariableDecl>(
                       self._why_decl,
                   ))
                   else => &null
        if vd != &null {
            var nm = self.ctx->get_spelling(vd->name)
            b.note(
                DiagCode(DiagID::SC230N),
                vd->name.range.start,
                named_declared_here(nm),
            )->child_first(vd->name.range)
            // A `const` that folds is one keyword from usable (Compiler/Spec/Eval.md#generic-value-parameters).
            if vd->storage == Declarations::StorageClass::Const
                && !vd->const_binding
                && vd->storage_kw.is_valid() {
                b.fix(vd->storage_kw, "eval", f"declare '{nm}' as 'eval'")
            }
        }

        // A layout the late fold does not predict: in a function body the
        // same condition is C++'s `if constexpr`, which sees every layout.
        if self._late() && (isa<SizeOfExpr>(at) || isa<AlignOfExpr>(at) || isa<OffsetOfExpr>(at)) {
            b.note(
                DiagCode(DiagID::SC230N),
                at->range.start,
                "in a function body the same condition is decided after layout, so it can read this",
            )->child_first(at->range)
        }

        b.emit()
    }

    /// SC132E (Compiler/Spec/Eval.md#deferred-conditions, Compiler/Spec/Generics.md#decisions): a generic is one C++ template for
    /// every instance, and C++ has no `if constexpr` at class scope, so the
    /// members of one cannot differ per instance. What can: a partial
    /// specialization per member set, chosen by a requires clause, which C++
    /// selects for each instance. The note spells it on the generic.
    priv fn _report_dependent(self, at: *Expr) {
        var b = self.sc->diag->report(
            DiagID::SC132E,
            at->range.start,
            "a declaration-scope 'eval if' cannot depend on a type parameter; select a type instead",
        )

        b.first(at->range)
        var *owner? = self._generic_owner(true)
        // An interface has no partial specializations to select a member
        // set with, so it gets no note.
        if owner != &null && isa<Declarations::ExtensionDecl>(owner) {
            var *ed = cast<Declarations::ExtensionDecl>(owner)
            var at  = if (ed->target != &null) => (unwrap!(ed->target)->range) else => owner->range
            var ps  = self._param_list(owner)
            b.note(
                DiagCode(DiagID::SC132N),
                at.start,
                f"declare 'extend <{ps}> ... requires <condition>' once per member set: each an extension whose body holds that set",
            )->child_first(at)
        } else if owner != &null && !isa<Declarations::InterfaceDecl>(owner) {
            var nt = decl_name_tok(owner)
            var nm = self.ctx->get_spelling(nt)
            var ps = self._param_list(owner)
            var kw = if (isa<Declarations::StructDecl>(owner)) => ("struct") else => "class"
            b.note(
                DiagCode(DiagID::SC132N),
                nt.range.start,
                f"declare '{kw} <{ps}> {nm}<{ps}> requires <condition>' once per member set: each a partial specialization of '{nm}' whose body holds that set",
            )->child_first(nt.range)
        }

        b.emit()
    }

    /// The innermost generic declaration around the `eval if` being
    /// walked: with `records_only`, a generic record (or extension or
    /// interface); else a generic function too.
    priv fn _generic_owner(self, records_only: bool) -> *Decl? {
        var i = self._dcs.size()
        while i > 0 {
            i -= 1
            var *dc = self._dcs[i]
            if is_null_addr(dc) || (records_only && !dc->is_type_scope()) {
                continue
            }

            var *o? = dc->owner_decl()
            if o != &null && decl_generic_params(o).size() > 0 {
                return o
            }
        }

        return &null
    }

    /// `tok` is a type parameter of a declaration this scope stands in.
    priv fn _names_type_param(self, tok: Token) -> bool {
        var imm = self.ctx->get_ident_imm(tok)
        for var i: usize = 0; i < self._dcs.size(); ++i {
            var *dc = self._dcs[i]
            if is_null_addr(dc) || dc->owner_decl() == &null {
                continue
            }

            var gps = decl_generic_params(dc->owner_decl())
            for var j: usize = 0; j < gps.size(); ++j {
                if !gps[j]->is_const_param
                    && self.ctx->get_ident_imm(decl_name_tok(gps[j])) == imm {
                    return true
                }
            }
        }

        return false
    }

    /// `T, U`: `d`'s generic parameters as written.
    priv fn _param_list(self, d: *Decl) -> string {
        var gps = decl_generic_params(d)
        var s   = ""
        for var i: usize = 0; i < gps.size(); ++i {
            if i > 0 {
                s += ", "
            }

            s += self.ctx->get_spelling(decl_name_tok(gps[i]))
        }

        return s
    }

    /// # deferred (file header, Type facts)

    /// `head` waits: in E it is deferred and filed; in a late round it waits
    /// for the next one. `record` is the class or struct whose body holds
    /// it, or null.
    priv fn _wait(self, head: *ConditionalStmt, record: *Decl?) {
        if self._late() {
            self._waiting = true
            return
        }

        self._waits_at.push(head->range)
        self._defer_node(head, record)
    }

    /// The class or struct whose body is the innermost scope, or null (file
    /// scope, a module body): where a branch's `var` is a field.
    priv fn _record_of_top(self) -> *Decl? {
        var *dc = self._dcs[self._dcs.size() - 1]
        if is_null_addr(dc) || !dc->is_type_scope() {
            return &null
        }

        var *o? = dc->owner_decl()
        if o != &null && (isa<Declarations::ClassDecl>(o) || isa<Declarations::StructDecl>(o)) {
            return o
        }

        return &null
    }

    /// E's half of a deferred `eval if` at declaration scope. Its branches
    /// are walked here because nothing else in E reaches them; a class's
    /// (`record`) become members' shapes now; then it is filed, so N(a),
    /// RedeclMerge and the late fold know which declarations exclude each
    /// other.
    priv fn _defer_node(self, head: *ConditionalStmt, record: *Decl?) {
        self._walk_branches(head)
        if record != &null {
            self._fieldize(head)
            self._mark_dirty(self._dcs[self._dcs.size() - 1])
        }

        self._no_types(head)
        head->eval_deferred = true
        var at = self.sc->eval_branches.add_if(
            head,
            self._dcs[self._dcs.size() - 1],
        )

        self._file_arms(at, head)
    }

    /// Each link's condition and branch through this writer, but not the
    /// link itself: it is the deferred `eval if`, not a statement to fold.
    priv fn _walk_branches(self, head: *ConditionalStmt) {
        var *c = head
        while !is_null_addr(c) {
            if !is_null_addr(c->cond) {
                c->cond = unwrap!(self.dyn()->transform_expr(c->cond))
            }

            if !is_null_addr(c->then_) {
                c->then_ = cast<CompoundStmt>(
                    unwrap!(self.dyn()->transform_stmt_scalar(c->then_)),
                )
            }

            if c->else_ == &null {
                break
            }

            if isa_and_present<ConditionalStmt>(c->else_) {
                c = cast<ConditionalStmt>(unwrap!(c->else_))
                continue
            }

            c->else_ = self.dyn()->transform_stmt_scalar(c->else_)
            break
        }
    }

    /// A class branch's `var`s become FieldDecls now, a nested `eval if`'s
    /// included: N binds the field, and the late fold hoists FieldDecls.
    /// Each is indexed when it joins `fields` (_members_from_branches).
    priv fn _fieldize(self, s: *Stmt?) {
        if s == &null {
            return
        }

        if isa<ConditionalStmt>(s) {
            var *c = cast<ConditionalStmt>(s)
            self._fieldize(c->then_)
            self._fieldize(c->else_)
            return
        }

        if !isa<CompoundStmt>(s) {
            return
        }

        var *b = cast<CompoundStmt>(s)
        for var i: usize = 0; i < b->body.size(); ++i {
            var *st = b->body[i]
            if is_null_addr(st) {
                continue
            }

            if isa<ConditionalStmt>(st) {
                self._fieldize(st)
                continue
            }

            if !isa<DeclStmt>(st) {
                continue
            }

            var *ds = cast<DeclStmt>(st)
            if is_null_addr(ds->decl) || !isa<Declarations::VariableDecl>(ds->decl) {
                continue
            }

            var *f? = self._as_field(
                cast<Declarations::VariableDecl>(ds->decl),
                0,
            )

            if f != &null {
                ds->decl = f
            }
        }
    }

    /// A deferred branch may not declare a type: T resolves every name of
    /// one before the fold decides whether it exists, and a canonical type
    /// cannot be bound again to the survivor afterwards.
    priv fn _no_types(self, s: *Stmt?) {
        if s == &null {
            return
        }

        if isa<ConditionalStmt>(s) {
            var *c = cast<ConditionalStmt>(s)
            self._no_types(c->then_)
            self._no_types(c->else_)
            return
        }

        if !isa<CompoundStmt>(s) {
            return
        }

        var *b = cast<CompoundStmt>(s)
        for var i: usize = 0; i < b->body.size(); ++i {
            var *st = b->body[i]
            if is_null_addr(st) {
                continue
            }

            if isa<ConditionalStmt>(st) {
                self._no_types(st)
                continue
            }

            if !isa<DeclStmt>(st) {
                continue
            }

            var *d = cast<DeclStmt>(st)->decl
            if is_null_addr(d) {
                continue
            }

            var is_type = isa<Declarations::ClassDecl>(d)
                || isa<Declarations::StructDecl>(d)
                || isa<Declarations::UnionDecl>(d)
                || isa<Declarations::EnumDecl>(d)
            if isa<Declarations::InterfaceDecl>(d)
                || isa<Declarations::TypeAliasDecl>(d)
                || isa<Declarations::ModuleDecl>(d) {
                is_type = true
            }

            if !is_type {
                continue
            }

            var tok = decl_name_tok(d)
            var at  = if (tok.range.is_valid()) => (tok.range) else => d->range
            var nm = if (tok.range.is_valid()) => (self.ctx->get_spelling(tok)) else => "this type"
            var bld = self.sc->diag->report(
                DiagID::SC231E,
                at.start,
                f"'{nm}' is declared in an 'eval if' whose condition reads a type fact; such a condition is decided after types are resolved, so its branches may declare only functions, constants and fields",
            )

            bld.first(at)
            bld.emit()
        }
    }

    /// Every declaration under each branch of `head` (filed at `at`), a
    /// nested `eval if`'s included: one row per (declaration, branch).
    priv fn _file_arms(self, at: usize, head: *Stmt) {
        var *c = cast<ConditionalStmt>(head)
        while !is_null_addr(c) {
            self._file_decls(at, c->then_, c->then_)
            if c->else_ == &null {
                break
            }

            if isa_and_present<ConditionalStmt>(c->else_) {
                c = cast<ConditionalStmt>(unwrap!(c->else_))
                continue
            }

            self._file_decls(at, c->else_, c->else_)
            break
        }
    }

    priv fn _file_decls(self, at: usize, arm: *Stmt?, s: *Stmt?) {
        if s == &null {
            return
        }

        if isa<DeclStmt>(s) {
            var *d = cast<DeclStmt>(s)->decl
            if !is_null_addr(d) {
                self.sc->eval_branches.add_decl(at, unwrap!(arm), d)
            }

            return
        }

        if isa<CompoundStmt>(s) {
            var *b = cast<CompoundStmt>(s)
            for var i: usize = 0; i < b->body.size(); ++i {
                self._file_decls(at, arm, b->body[i])
            }

            return
        }

        if isa<ConditionalStmt>(s) {
            var *c = cast<ConditionalStmt>(s)
            self._file_decls(at, arm, c->then_)
            self._file_decls(at, arm, c->else_)
        }
    }

    /// # defined!

    /// Every `defined!` the preprocessor passed on, wherever it stands, is a
    /// bool literal from here on: nothing after this pass sees one.
    fn transform_defined_expr(self, n: *DefinedExpr) -> *Expr {
        var *b = BooleanLiteralExpr::create(
            self.ctx,
            n->range,
            self._macro(n->name),
        )

        return b
    }

    /// Clang's answer for `name` (Compiler/Spec/Eval.md#defined): the TU's HeaderSet when
    /// it has ffi headers (its preprocessor holds the target's predefines
    /// at the file's level and every header's #defines), else the target's
    /// predefines alone. Kairo's own macros never get here: the
    /// preprocessor answered those.
    priv fn _macro(self, name: Token) -> bool {
        var nm   = self.ctx->get_spelling(name)
        var *tu? = self.sc->tu
        if unwrap!(tu)->header_set != &null {
            var unsafe *hs = unsafe (unwrap!(tu)->header_set as unsafe *HeaderSet)
            if hs->macros_known() { // a released set's snapshot too.
                return hs->macro_defined(nm)
            }
        }

        // No header set: a `@set_file_target` line raises the file's level,
        // so a feature macro its features define is defined here, as it is
        // in the file's own compile.
        if tu != &null && !unwrap!(tu)->file_target.is_empty() && self.sc->builtins != &null {
            var words = feature_words(this_file_line_adds(self.sc))
            if !words.is_empty() && unwrap!(self.sc->builtins)->macro_predefined_with(words, nm) {
                return true
            }
        }

        if self.sc->builtins != &null {
            return unwrap!(self.sc->builtins)->macro_predefined(nm)
        }

        return false
    }

    /// # conditions

    priv fn _no(self, at: *Expr?, const why: string) -> FoldVal {
        if self._why_at == &null {
            self._why_at = at
            self._why    = why.copy()
        }

        var v = FoldVal{}
        v.kind = FoldKind::Failed
        return v
    }

    /// Not decided yet (FoldVal::deferred). In the last late round (_final)
    /// nothing may wait any more: it is a failure, with `why`.
    priv fn _defer(self, at: *Expr?, const why: string) -> FoldVal {
        if self._final() {
            return self._no(at, why)
        }

        var v = FoldVal{}
        v.kind = FoldKind::Deferred
        return v
    }

    /// A combination one of whose operands waits: it waits too.
    priv fn _waits(self) -> FoldVal {
        var v = FoldVal{}
        v.kind = FoldKind::Deferred
        return v
    }

    /// A lookup that found nothing usable: it waits when what it found is a
    /// deferred `eval if`'s to keep or discard (_one_live), else it fails.
    priv fn _no_or_wait(self, at: *Expr?) -> FoldVal {
        if self._pending_name {
            self._pending_name = false
            return self._defer(at, self._why)
        }

        return self._no(at, self._why)
    }

    priv fn _bool(self, b: bool) -> FoldVal {
        var v = FoldVal{}
        v.kind = FoldKind::Bool
        v.b    = b
        return v
    }

    priv fn _int(self, c: Declarations::IntConst, ty: *Type? = null) -> FoldVal {
        var v = FoldVal{}
        v.ty   = ty
        v.kind = if (c.ok && !c.overflow) => (FoldKind::Int) else => FoldKind::Failed
        v.i    = c
        return v
    }

    priv fn _fold(self, e0: *Expr?, depth: u32) -> FoldVal {
        if e0 == &null {
            return self._no(null, "it is empty")
        }

        var *e? = e0
        while e != &null && isa<ParenExpr>(e) {
            e = cast<ParenExpr>(e)->inner
        }

        if isa_and_present<BooleanLiteralExpr>(e) {
            return self._bool(cast<BooleanLiteralExpr>(unwrap!(e))->value)
        }

        if isa_and_present<DefinedExpr>(e) {
            return self._bool(self._macro(cast<DefinedExpr>(unwrap!(e))->name))
        }

        if isa_and_present<IntegerLiteralExpr>(e) {
            var r = self._ce.eval_int(e)
            if !r.ok {
                // a C macro use that failed (ConstEval reported it)
                self._why_said = self._why_said || self._ce.quiet()
                return self._no(e, "this literal has no value")
            }

            return self._int(r)
        }

        if isa_and_present<UnaryOperatorExpr>(e) {
            var *u = cast<UnaryOperatorExpr>(unwrap!(e))
            var k  = u->op_token.kind
            var x  = self._fold(u->operand, depth)
            if !fold_ok(x) {
                return x
            }

            if k == TokenKind::OpExclaim || k == TokenKind::KwNot {
                return self._bool(!self._truth(x))
            }

            if k == TokenKind::OpMinus && fold_is_int(x) {
                return self._int(self._ce.fold_unary(k, x.i, x.ty), x.ty)
            }

            if k == TokenKind::OpPlus && fold_is_int(x) {
                return x
            }

            return self._no(
                e,
                f"'{self.ctx->get_spelling(u->op_token)}' does not fold here",
            )
        }

        if isa_and_present<BinaryOperatorExpr>(e) {
            return self._binary(cast<BinaryOperatorExpr>(unwrap!(e)), depth)
        }

        if isa_and_present<NamedIdentExpr>(e) {
            var *id = cast<NamedIdentExpr>(unwrap!(e))
            // `T == i32`: names bind after this fold, so a comparison of
            // types is known for one, and answered, in the late fold only.
            if !self._late()
                && self._body_depth == 0
                && (is_annotation(id->name.kind) || self._names_type_param(id->name)) {
                return self._defer(e, "")
            }

            var *d? = self._lookup(id->name, e)
            if !self._late() && self._body_depth == 0 && self._tu.is_type_decl(d) {
                return self._defer(e, "")
            }

            if d == &null {
                return self._no_or_wait(e)
            }

            return self._ref(e, d, depth)
        }

        if isa_and_present<ChainExpr>(e) {
            var *d? = self._chain(cast<ChainExpr>(unwrap!(e)))
            if d == &null {
                if self._pending_name {
                    return self._no_or_wait(e)
                }

                return self._no(
                    e,
                    "this name is not an 'eval' constant reachable here",
                )
            }

            return self._ref(e, d, depth)
        }

        if isa_and_present<CallExpr>(e) && self._dq.call_of(unwrap!(e)) != &null {
            return self._declared(cast<CallExpr>(unwrap!(e)))
        }

        if isa_and_present<CallExpr>(e) && lane_form_is_query(lane_query_kind(cast<CallExpr>(unwrap!(e)))) {
            return self._lane_query_fact(unwrap!(e))
        }

        if isa_and_present<CallExpr>(e) {
            return self._no(
                e,
                "a call is computed by C++ after names are resolved; use an 'eval' constant, a literal or 'defined!' here",
            )
        }

        // Compiler/Spec/Eval.md#deferred-conditions: a type fact. E cannot answer one (types are not
        // resolved), so the `eval if` waits for the late fold, which can.
        if isa_and_present<SizeOfExpr>(e) || isa_and_present<AlignOfExpr>(e) {
            if !self._late() {
                return self._defer(e, "")
            }

            var is_size = isa_and_present<SizeOfExpr>(e)
            var *ta = if (is_size) => (cast<SizeOfExpr>(unwrap!(e))->type_arg)
                             else => cast<AlignOfExpr>(unwrap!(e))->type_arg
            return self._layout_fact(e, ta, is_size)
        }

        if isa_and_present<TypeTraitExpr>(e) {
            if !self._late() {
                return self._defer(e, "")
            }

            return self._trait_fact(cast<TypeTraitExpr>(unwrap!(e)))
        }

        if isa_and_present<OffsetOfExpr>(e) {
            if !self._late() {
                return self._defer(e, "")
            }

            return self._offset_fact(cast<OffsetOfExpr>(unwrap!(e)))
        }

        return self._no(e, "this does not fold before names are resolved")
    }

    /// `__builtin_is_declared<P>()` in a condition: P looked up from the
    /// scope the `eval if` stands in, minus what this pass discarded. A path
    /// only an undecided `eval if` declares waits for it.
    priv fn _declared(self, c: *CallExpr) -> FoldVal {
        var *e = c
        // A type has one member list in every file that sees it, so the
        // list cannot follow what the file asking happens to declare. The
        // answer here would be this file's, once, which reads as if it were
        // the importer's; an extension is where members come and go.
        var *dc = self._dcs[self._dcs.size() - 1]
        if self._body_depth == 0
            && (dc->dc_kind == DeclContextKind::Class
                || dc->dc_kind == DeclContextKind::Struct
                || dc->dc_kind == DeclContextKind::Interface) {
            self._dq.refuse(
                e,
                "the members of a type are the same in every file, so they cannot depend on what a file declares; put them in an extension",
            )

            return self._bool(false)
        }

        var segs:     [string]
        var primitive          = false
        if !self._dq.path_of(c, &segs, &primitive) {
            return self._bool(false)
        }

        if primitive {
            return self._bool(true)
        }

        var found: [*Decl]
        if self._dq.resolve(dc, segs, unsafe &self._dropped, &found) {
            return self._bool(true)
        }

        if self._dq.pending {
            self._pending_name = true
            self._why = f"'{segs[segs.size() - 1]}' is declared in a branch of an 'eval if' that is not decided yet"
            return self._no_or_wait(e)
        }

        return self._bool(false)
    }

    priv fn _binary(self, b: *BinaryOperatorExpr, depth: u32) -> FoldVal {
        if self._tu.compares_types(b) {
            return self._typeof_fact(b)
        }

        var *e = b
        var k  = b->op_token.kind
        var l  = self._fold(b->lhs, depth)
        // A failure decides; a side that waits does not, unless the other
        // side fails (reported now) or settles `&&` / `||` by itself.
        if !fold_ok(l) && !fold_deferred(l) {
            return l
        }

        if k == TokenKind::OpAmpAmp || k == TokenKind::KwAnd {
            if fold_ok(l) && !self._truth(l) {
                return self._bool(false)
            }

            var r = self._fold(b->rhs, depth)
            if !fold_ok(r) && !fold_deferred(r) {
                return r
            }

            if fold_ok(r) && !self._truth(r) {
                return self._bool(false)
            }

            if fold_deferred(l) || fold_deferred(r) {
                return self._waits()
            }

            return self._bool(self._truth(r))
        }

        if k == TokenKind::OpPipePipe || k == TokenKind::KwOr {
            if fold_ok(l) && self._truth(l) {
                return self._bool(true)
            }

            var r = self._fold(b->rhs, depth)
            if !fold_ok(r) && !fold_deferred(r) {
                return r
            }

            if fold_ok(r) && self._truth(r) {
                return self._bool(true)
            }

            if fold_deferred(l) || fold_deferred(r) {
                return self._waits()
            }

            return self._bool(self._truth(r))
        }

        var r = self._fold(b->rhs, depth)
        if !fold_ok(r) && !fold_deferred(r) {
            return r
        }

        if fold_deferred(l) || fold_deferred(r) {
            return self._waits()
        }

        if k == TokenKind::OpEqualEqual || k == TokenKind::OpExclaimEqual {
            var eq = false
            if fold_is_int(l) && fold_is_int(r) {
                eq = ConstEval::order(l.i, r.i) == 0
            } else if !fold_is_int(l) && !fold_is_int(r) {
                eq = l.b == r.b
            } else {
                return self._no(e, "it compares a bool with an integer")
            }

            return self._bool(
                if (k == TokenKind::OpEqualEqual) => (eq) else => !eq,
            )
        }

        if !fold_is_int(l) || !fold_is_int(r) {
            return self._no(
                e,
                f"'{self.ctx->get_spelling(b->op_token)}' needs integer operands",
            )
        }

        if k == TokenKind::OpLess {
            return self._bool(ConstEval::order(l.i, r.i) < 0)
        }

        if k == TokenKind::OpLessEqual {
            return self._bool(ConstEval::order(l.i, r.i) <= 0)
        }

        if k == TokenKind::OpGreater {
            return self._bool(ConstEval::order(l.i, r.i) > 0)
        }

        if k == TokenKind::OpGreaterEqual {
            return self._bool(ConstEval::order(l.i, r.i) >= 0)
        }

        var shift = k == TokenKind::OpLessLess || k == TokenKind::OpGreaterGreater
        if shift
            || k == TokenKind::OpPlus
            || k == TokenKind::OpMinus
            || k == TokenKind::OpStar
            || k == TokenKind::OpPipe
            || k == TokenKind::KwBitor
            || k == TokenKind::OpAmp
            || k == TokenKind::KwBitand
            || k == TokenKind::OpCaret
            || k == TokenKind::KwXor {
            var *t? = if (l.ty == &null && !shift) => (r.ty) else => l.ty
            // A count past the width of a typed operand is the constant
            // evaluator's SC262E; folding on keeps one mistake to one error.
            if shift && l.ty != &null {
                var *named? = dyn_cast_if_present<NamedIdentExpr>(
                    self._tu.strip_parens(b->rhs),
                )

                self._ce.shift_count_in_range(
                    e,
                    b->rhs,
                    unwrap!(l.ty),
                    self._tu.int_bits(unwrap!(l.ty)),
                    r.i,
                    if (named != &null) => (self._lookup(named->name, named)) else => &null,
                )
            }

            return self._int(self._ce.fold_binary(k, l.i, r.i, t), t)
        }

        return self._no(
            e,
            f"'{self.ctx->get_spelling(b->op_token)}' does not fold here",
        )
    }

    /// # type facts (late)

    /// `sizeof` / `alignof` of `ta`, from the layout Sema predicts for the
    /// types whose layout is target arithmetic (EnumLayoutQuery::size_of).
    /// Any other layout is C++'s to choose, so a declaration-scope
    /// condition cannot read it.
    priv fn _layout_fact(self, e: *Expr, ta: *Type?, is_size: bool) -> FoldVal {
        var kw = if (is_size) => ("sizeof") else => "alignof"
        if ta != &null && ta->waits_for_fold() {
            return self._defer(e, self._waiting_why())
        }

        if ta == &null || ta->canonical == &null {
            return self._no(e, f"the type of this '{kw}' is not resolved")
        }

        var *c? = ta->canonical
        if unwrap!(c)->is_dependent() || unwrap!(c)->is_instantiation_dependent() {
            return self._dependent_fact(e)
        }

        var *held? = self._held_by_pending(c, 0)
        if held != &null {
            return self._defer(e, self._held_why(held))
        }

        var q       = EnumLayoutQuery(self.sc)
        var sz: u64 = 0
        var al: u64 = 0
        if !q.size_of(ta, &sz, &al) {
            var tn = self._tu.str(c)
            return self._no(
                e,
                f"the layout of '{tn}' is C++'s to choose: a declaration-scope condition reads only the layout of builtins, pointers, arrays, and plain enums and records of them",
            )
        }

        self._leaves += 1
        return self._int(
            self._ce.make(false, if (is_size) => (sz) else => al),
            self._tu.builtin(BuiltinKind::USize),
        )
    }

    /// `offsetof S.f.g` of a plain record: each field's offset in the layout
    /// the size fold reads, summed. Name resolution has bound the head; the
    /// fields are found by name here, since member chains bind after this
    /// fold. Anything else waits for the backend, as a struct's size does.
    priv fn _offset_fact(self, n: *OffsetOfExpr) -> FoldVal {
        var *e                    = n
        var *ch?                  = dyn_cast<ChainExpr>(n->operand)
        var id:  *NamedIdentExpr? = null
        if ch != &null {
            id = dyn_cast_if_present<NamedIdentExpr>(ch->base)
        }

        var *d? = if (id != &null) => (NameLookup::representative(id->resolved_decl)) else => &null
        if ch == &null
            || id == &null
            || id->generic_args.size() > 0
            || !(isa_and_present<Declarations::StructDecl>(d)
                || isa_and_present<Declarations::ClassDecl>(d)) {
            return self._no(
                e,
                "a declaration-scope condition reads 'offsetof' of a record named alone, 'offsetof S.field'; the offset in an object is an address, known at run time",
            )
        }

        var none: [*Type]
        var path: [*Declarations::FieldDecl]
        var *head? = self.sc->types->record(d, unsafe &none)
        var *rec?  = d
        for var i: usize = 0; i < ch->steps.size(); ++i {
            var *st = ch->steps.get(i)
            rec = NameLookup::representative(rec)
            if st->access_kind != ChainExpr::AccessKind::Dot || st->name == &null || rec == &null {
                return self._no(
                    e,
                    "only a path of fields, 'offsetof S.a.b', folds here",
                )
            }

            var *held? = self._held_by_pending(
                self.sc->types->record(rec, unsafe &none),
                0,
            )

            if held != &null {
                return self._defer(e, self._held_why(held))
            }

            var nm                           = self.ctx->get_spelling(unwrap!(st->name)->name)
            var f: *Declarations::FieldDecl? = null
            var fs                           = decl_fields(rec)
            for var j: usize = 0; j < fs.size(); ++j {
                if !is_null_addr(fs[j]) && !fs[j]->is_static() && decl_name(fs[j], self.ctx) == nm {
                    f = fs[j]
                }
            }

            if f == &null {
                return self._no(
                    e,
                    f"'{self._tu.decl_name(rec)}' has no field '{nm}'",
                )
            }

            path.push(unwrap!(f))
            var *ft? = unwrap!(f)->type_
            rec = if (ft != &null) => (self._tu.record_decl(
                      canon_unqual(ft->canonical),
                  ))
                  else => &null
        }

        var off: u64 = 0
        if !EnumLayoutQuery(self.sc).path_offset(head, &path, &off) {
            return self._no(
                e,
                f"the layout of '{self._tu.decl_name(d)}' is C++'s to choose: a declaration-scope condition reads only the layout of builtins, pointers, arrays, and plain enums and records of them",
            )
        }

        self._leaves += 1
        return self._int(
            self._ce.make(false, off),
            self._tu.builtin(BuiltinKind::USize),
        )
    }

    /// A lane query of a concrete type: a type fact, answered from
    /// the type itself once types are resolved.
    priv fn _lane_query_fact(self, e: *Expr) -> FoldVal {
        if !self._late() {
            return self._defer(e, "")
        }

        var q = lane_query_of(e)
        if q.t == &null {
            return self._no(e, "the type of this query is not resolved")
        }

        if unwrap!(q.t)->is_dependent() || unwrap!(q.t)->is_instantiation_dependent() {
            return self._dependent_fact(e)
        }

        var v = lane_query_value(q)
        if q.word == "lane_count" && v == 0 {
            return self._no(
                e,
                f"'{self._tu.str(q.t)}' is not a lane vector or mask",
            )
        }

        self._leaves += 1
        if q.word == "lane_count" {
            return self._int(
                self._ce.make(false, v),
                self._tu.builtin(BuiltinKind::USize),
            )
        }

        return self._bool(v == 1)
    }

    /// `is_trivially_copyable!` / `is_trivially_destructible!` of a concrete
    /// type: ClassLifecycle's facts, which C++'s builtins agree with.
    priv fn _trait_fact(self, n: *TypeTraitExpr) -> FoldVal {
        var *e  = n
        var *ta = n->type_arg
        if !is_null_addr(ta) && ta->waits_for_fold() {
            return self._defer(e, self._waiting_why())
        }

        if is_null_addr(ta) || ta->canonical == &null {
            return self._no(e, "the type of this fact is not resolved")
        }

        var *c? = ta->canonical
        if unwrap!(c)->is_dependent() || unwrap!(c)->is_instantiation_dependent() {
            return self._dependent_fact(e)
        }

        var *held? = self._held_by_pending(c, 0)
        if held != &null {
            return self._defer(e, self._held_why(held))
        }

        var f = lifecycle_of(self.sc)->facts_of_type_concrete(
            c,
            "EvalIfLateFolding",
        )

        var t = if (n->fact == TypeTraitKind::TriviallyCopyable) => (f.trivially_copyable)
                else => f.trivial_dtor
        if t == LifecycleTri::Unknown {
            return self._no(
                e,
                f"'{self._tu.str(c)}' has no answer to this before it is instantiated",
            )
        }

        var yes = t == LifecycleTri::Yes
        // --test-fold-lie: read the fact inverted, as a LifecycleFacts bug
        // would, so a test can show the pin (_pin) failing the build.
        if self.sc->opts.test_fold_lie {
            yes = !yes
        }

        self._leaves += 1
        return self._bool(yes)
    }

    /// `typeof A == B`, `A == B` / `!=`, at declaration scope. In a function body the
    /// typer decides it, or each instance does (StmtTyping::
    /// _type_cmp_truth), and the statement stays. A side no name spells
    /// (`typeof f()`) has no type until expressions are typed.
    priv fn _typeof_fact(self, b: *BinaryOperatorExpr) -> FoldVal {
        var *e = b
        if self._body_depth > 0 {
            return self._no(
                e,
                "a 'typeof' comparison is decided once expressions are typed",
            )
        }

        if !self._late() {
            return self._defer(e, "")
        }

        var *l? = self._tu.typeof_side_type(b->lhs)
        var *r? = self._tu.typeof_side_type(b->rhs)
        if l == &null || r == &null {
            return self._defer(
                e,
                "only primitives, type names and type aliases without arguments are compared by 'typeof' here",
            )
        }

        if unwrap!(l)->is_dependent() || unwrap!(r)->is_dependent() {
            return self._no(
                e,
                "it depends on a type parameter, and the members it chooses are the same for every instance",
            )
        }

        self._leaves += 1
        return self._bool(
            (l == r) == (b->op_token.kind == TokenKind::OpEqualEqual),
        )
    }

    /// A fact about a type parameter: one answer per instance, while a
    /// declaration-scope `eval if` chooses members once for all of them.
    priv fn _dependent_fact(self, e: *Expr) -> FoldVal {
        if self._why_at == &null {
            self._dep = true
        }

        return self._no(
            e,
            "it depends on a type parameter, and the members it chooses are the same for every instance",
        )
    }

    /// The record whose member set a still-deferred `eval if` decides, when
    /// `t`'s facts or layout read it: `t` itself, or a record it holds by
    /// value (field, base, array element, type argument). Null when none
    /// does. A pointer stops the walk: what it points at is no part of the
    /// fact. Very deep by-value nesting is cut off and reads as held, which
    /// only costs a wait (and a report if nothing else ever folds).
    priv fn _held_by_pending(self, t: *Type?, depth: u32) -> *Decl? {
        if t == &null {
            return &null
        }

        var *c? = canon_unqual(t)
        if c == &null {
            return &null
        }

        if isa<FixedArrayType>(c) {
            return self._held_by_pending(
                cast<FixedArrayType>(c)->element,
                depth + 1,
            )
        }

        if !isa<RecordType>(c) {
            return &null
        }

        var *d? = cast<RecordType>(c)->decl
        if d == &null {
            return &null
        }

        var *body? = NameLookup::representative(self._tu.pattern_of(d))
        if body == &null {
            return &null
        }

        if depth > (32 as u32) {
            return body
        }

        if self.sc->eval_branches.pending_in(NameLookup::context_of(body)) {
            return body
        }

        var args = self._tu.record_args(c)
        for var i: usize = 0; i < args.size(); ++i {
            var *h? = self._held_by_pending(*args.get(i), depth + 1)
            if h != &null {
                return h
            }
        }

        var *cd? = dyn_cast<Declarations::ClassDecl>(body)
        if cd != &null {
            for var i: usize = 0; i < cd->derives_list.size(); ++i {
                var *be = cd->derives_list.get(i)
                if is_null_addr(be) || is_null_addr(be->base) {
                    continue
                }

                var *h? = self._held_by_written(be->base, body, depth)

                if h != &null {
                    return h
                }
            }
        }

        var fields: unsafe *FrozenList<*Declarations::FieldDecl> = &null
        if cd != &null {
            fields = unsafe &cd->fields
        } else if isa<Declarations::StructDecl>(body) {
            fields = unsafe &cast<Declarations::StructDecl>(body)->fields
        }

        if fields != &null {
            for var i: usize = 0; i < fields->size(); ++i {
                var *fd = (*fields)[i]
                if is_null_addr(fd) || fd->is_static() || fd->type_ == &null {
                    continue
                }

                var *h? = self._held_by_written(fd->type_, body, depth)

                if h != &null {
                    return h
                }
            }
        }

        var *en? = dyn_cast<Declarations::EnumDecl>(body)
        if en != &null {
            for var i: usize = 0; i < en->variants.size(); ++i {
                var *v = en->variants[i]
                if is_null_addr(v) {
                    continue
                }

                for var j: usize = 0; j < v->payload.size(); ++j {
                    var *pf = v->payload[j]
                    if is_null_addr(pf) || pf->type_ == &null {
                        continue
                    }

                    var *h? = self._held_by_written(pf->type_, body, depth)

                    if h != &null {
                        return h
                    }
                }
            }
        }

        return &null
    }

    /// _held_by_pending of a member `body` declares with written type `t`
    /// (a field, a payload, a base). `[u8; W]` with `W` undecided has no
    /// canonical and no layout yet: `body` waits on it.
    priv fn _held_by_written(self, t: *Type?, body: *Decl, depth: u32) -> *Decl? {
        if t == &null {
            return &null
        }

        if t->waits_for_fold() {
            return body
        }

        return self._held_by_pending(t->canonical, depth + 1)
    }

    /// Why a fact over a type that waits for the late fold (`sizeof [u8;
    /// W]`, Type::TypeFlags::WaitsForFold) waits too.
    priv fn _waiting_why(self) -> string {
        return "its type reads an 'eval' constant that an 'eval if' that is not decided yet chooses"
    }

    priv fn _held_why(self, d: *Decl) -> string {
        return f"it reads the members of '{self._tu.decl_name(d)}', which an 'eval if' that is not decided yet chooses"
    }

    /// `d`'s value as this fold read it through a type fact, for codegen to
    /// assert against clang's (VariableDecl::fold_pin, Compiler/Spec/Eval.md#deferred-conditions): a
    /// disagreement then fails the build instead of Kairo keeping a branch
    /// C++ would not. This TU's constants only: another TU's definition is
    /// not written here, and its own late fold pins what it read.
    priv fn _pin(self, d: *Decl, v: FoldVal) {
        var *home? = d->semantic_dc
        if home == &null {
            return
        }

        if NameLookup::tu_of(home) != self.sc->tu {
            return
        }

        var k = (1 as u8)
        if fold_is_int(v) {
            k = (3)
        } else if v.b {
            k = (2)
        }

        var *vd? = dyn_cast<Declarations::VariableDecl>(d)
        var *fd? = dyn_cast<Declarations::FieldDecl>(d)
        if vd != &null {
            vd->fold_pin     = k
            vd->fold_pin_neg = v.i.neg
            vd->fold_pin_mag = v.i.mag
        }

        if fd != &null {
            fd->fold_pin     = k
            fd->fold_pin_neg = v.i.neg
            fd->fold_pin_mag = v.i.mag
        }
    }

    /// An `eval` variable or field: its initializer, folded where IT stands.
    priv fn _ref(self, at: *Expr, d: *Decl, depth: u32) -> FoldVal {
        if depth > 16 {
            return self._no(at, "its initializer refers back to itself")
        }

        var init: *Expr? = null
        var nm           = ""
        var *vd?         = dyn_cast<Declarations::VariableDecl>(d)
        var *fd?         = dyn_cast<Declarations::FieldDecl>(d)
        if vd != &null {
            nm = self.ctx->get_spelling(vd->name)
            // An imported integer, enumeration or bool `constexpr` variable
            // holds the value clang computed (DeclImport); it has no Kairo
            // initializer to fold, as ConstEval::_ref reads it.
            if vd->ffi_value.ok {
                if self._tu.is_bool(self._tu.as_value(vd->type_)) {
                    return self._bool(vd->ffi_value.mag != (0 as u64))
                }

                return self._int(vd->ffi_value, self._ce.written_int(vd->type_))
            }

            if !vd->is_eval() {
                if self._why_at == &null {
                    self._why_decl = d
                }

                return self._no(at, f"'{nm}' is not an 'eval' constant")
            }

            init = vd->init
        } else if fd != &null {
            nm = self.ctx->get_spelling(fd->name)
            if !fd->is_eval() {
                return self._no(at, f"'{nm}' is not an 'eval' constant")
            }

            init = fd->init
        } else {
            return self._no(at, "this name is not an 'eval' constant")
        }

        if init == &null {
            return self._no(at, f"'{nm}' has no initializer")
        }

        var *home? = d->semantic_dc
        if home != &null {
            self._dcs.push(home)
        }

        var leaves = self._leaves
        var v      = self._fold(init, depth + 1)
        if home != &null {
            self._dcs.pop()
        }

        if !fold_ok(v) && !fold_deferred(v) {
            self._why_at = at
            self._why    = f"the initializer of '{nm}' does not fold: {self._why}"
        }

        if fold_is_int(v) {
            var *wt? = if (vd != &null) => (vd->type_) else => unwrap!(fd)->type_
            if wt != &null {
                v.ty = self._ce.written_int(wt)
            } else if v.ty == &null {
                v.ty = self._ce.literal_int(v.i)
            }
        }

        // A type fact went into this value: codegen pins it (_pin).
        if self._late() && fold_ok(v) && self._leaves != leaves {
            self._pin(d, v)
        }

        return v
    }

    /// `tok` looked up from the innermost scope, as N would, skipping what
    /// this pass discarded. A body local is in no table, so it is not found.
    priv fn _lookup(self, tok: Token, at: *Expr?) -> *Decl? {
        var nm  = self.ctx->get_spelling(tok)
        var imm = self.ctx->get_ident_imm(tok)
        if imm == u32::MAX {
            self._why = f"'{nm}' is not a name"
            return &null
        }

        var *dc = self._dcs[self._dcs.size() - 1]
        var r   = self.sc->lookup.unqualified(dc, DeclName::ident(imm))
        if !r.found() {
            self._why = f"'{nm}' is not an 'eval' constant declared outside a function body"
            return &null
        }

        return self._one_live(unwrap!(r.cell), nm)
    }

    /// The one declaration of `cell` this pass has not discarded. When
    /// every one left sits in a branch of an `eval if` that is not decided
    /// yet, which of them exists is that `eval if`'s to say: null, with
    /// _pending_name set, so the condition waits for it.
    priv fn _one_live(self, cell: *OverloadCell, const nm: string) -> *Decl? {
        var hit:    *Decl? = null
        var n:      usize  = 0
        var waiting        = true
        for var i: usize = 0; i < cell->size(); ++i {
            var *d? = cell->get(i)
            if d == &null || self._is_dropped(d) {
                continue
            }

            n += 1
            if !self.sc->eval_branches.in_pending(d) {
                waiting = false
            }

            hit = d
        }

        if n > 0 && waiting {
            self._pending_name = true
            self._why = f"'{nm}' is declared in a branch of an 'eval if' that is not decided yet"
            return &null
        }

        if n > 1 {
            self._why = f"'{nm}' names more than one declaration"
            return &null
        }

        if hit == &null {
            self._why = f"'{nm}' is declared only in a branch that is not taken"
        }

        return hit
    }

    /// `m::K`: the head looked up, then each `::` step in the scope before it.
    priv fn _chain(self, ch: *ChainExpr) -> *Decl? {
        if ch->base == &null || !isa_and_present<NamedIdentExpr>(ch->base) {
            return &null
        }

        var *d? = self._lookup(
            cast<NamedIdentExpr>(unwrap!(ch->base))->name,
            ch->base,
        )

        for var i: usize = 0; i < ch->steps.size(); ++i {
            var *st = ch->steps.get(i)
            if d == &null
                || st->access_kind != ChainExpr::AccessKind::ColonColon
                || st->name == &null {
                return &null
            }

            var imm = self.ctx->get_ident_imm(unwrap!(st->name)->name)
            if imm == u32::MAX {
                return &null
            }

            var nm                     = self.ctx->get_spelling(unwrap!(st->name)->name)
            var scopes: [*DeclContext]
            if isa<Declarations::ModuleDecl>(d) {
                NameLookup::module_scopes(d, &scopes)
            } else {
                var *sdc? = NameLookup::context_of(d)
                if sdc != &null {
                    scopes.push(sdc)
                }
            }

            var next: *Decl? = null
            for var k: usize = 0; k < scopes.size(); ++k {
                var r = self.sc->lookup.in_context(
                    scopes[k],
                    DeclName::ident(imm),
                    nm,
                )

                if !r.found() {
                    continue
                }

                var *one? = self._one_live(unwrap!(r.cell), nm)
                if one == &null {
                    continue
                }

                if next != &null {
                    return &null
                }

                next = one
            }

            d = next
        }

        return d
    }

    /// # discarding

    /// Every declaration in `s`'s branches other than `keep`, nested
    /// `eval if`s included.
    priv fn _drop_untaken(self, s: *Stmt?, keep: *CompoundStmt?) {
        var keep_s: *Stmt? = keep
        if s == &null {
            return
        }

        if isa<ConditionalStmt>(s) {
            var *c = cast<ConditionalStmt>(s)
            if c->then_ != keep {
                self._drop_all(c->then_)
            }

            if c->else_ == &null {
                return
            }

            if isa_and_present<ConditionalStmt>(c->else_) {
                self._drop_untaken(c->else_, keep)
                return
            }

            if c->else_ != keep_s {
                self._drop_all(c->else_)
            }
        }
    }

    priv fn _drop_all(self, s: *Stmt?) {
        if s == &null {
            return
        }

        if isa<DeclStmt>(s) {
            var *d = cast<DeclStmt>(s)->decl
            if !is_null_addr(d) {
                self._dropped.push(d)
            }

            return
        }

        if isa<CompoundStmt>(s) {
            var *b = cast<CompoundStmt>(s)
            for var i: usize = 0; i < b->body.size(); ++i {
                self._drop_all(b->body[i])
            }

            return
        }

        if isa<ConditionalStmt>(s) {
            var *c = cast<ConditionalStmt>(s)
            // A deferred `eval if` in a discarded branch goes with it and
            // decides nothing any more.
            self.sc->eval_branches.retire(s)
            self._drop_all(c->then_)
            self._drop_all(c->else_)
        }
    }

    priv fn _is_dropped(self, d: *Decl) -> bool {
        for var i: usize = 0; i < self._dropped.size(); ++i {
            if self._dropped[i] == d {
                return true
            }
        }

        return false
    }

    priv fn _mark_dirty(self, dc: *DeclContext?) {
        if dc == &null {
            return
        }

        for var i: usize = 0; i < self._dirty.size(); ++i {
            if self._dirty[i] == dc {
                return
            }
        }

        self._dirty.push(dc)
    }

    /// The untaken branches' local fns and classes leave `dc`'s list
    /// (StmtParse::_attach_local_decl put every branch's there).
    priv fn _drop_from_dc(self, dc: *DeclContext) {
        if self._dropped.size() == 0 {
            return
        }

        var any = false
        for var i: usize = 0; i < dc->dc_decls.size(); ++i {
            if self._is_dropped(*dc->dc_decls.get(i)) {
                any = true
                break
            }
        }

        if !any {
            return
        }

        var buf = ArenaList<*Decl>()
        buf.set_allocator(&self.ctx->ast_alloc, DC_DECLS_SLAB)
        for var i: usize = 0; i < dc->dc_decls.size(); ++i {
            var *d = *dc->dc_decls.get(i)
            if is_null_addr(d) || self._is_dropped(d) {
                continue
            }

            buf.push(d)
        }

        dc->dc_decls = buf
    }

    /// The untaken branches' out-of-line definitions leave the file's list,
    /// which N attaches and RedeclMerge matches: one nested in a `module` or
    /// a type of the branch goes with it.
    priv fn _drop_out_of_line(self) {
        var *tu = unwrap!(self.sc->tu)
        if self._dropped.size() == 0 || tu->out_of_line.size() == 0 {
            return
        }

        var buf = ArenaList<*Decl>()
        buf.set_allocator(&self.ctx->pp_alloc, 8)
        for var i: usize = 0; i < tu->out_of_line.size(); ++i {
            var *d = *tu->out_of_line.get(i)
            if !self._in_dropped(d) {
                buf.push(d)
            }
        }

        tu->out_of_line = buf
    }

    /// `d` or a declaration it is written in is dropped.
    priv fn _in_dropped(self, d: *Decl) -> bool {
        if self._is_dropped(d) {
            return true
        }

        var *dc? = d->lexical_dc
        while dc != &null {
            var *owner? = dc->owner_decl()
            if owner != &null && self._is_dropped(owner) {
                return true
            }

            dc = dc->parent_context()
        }

        return false
    }

    /// # class members

    /// A class branch's statements were spliced into the class's dc_decls:
    /// a `var` becomes a FieldDecl at the end of `fields` (a deferred
    /// branch's already is one, _fieldize), a `fn` joins `methods`; nested
    /// types stay in dc_decls, where the parser keeps them.
    priv fn _members_from_branches(self,
                                   owner:          *Decl,
                                   @inout fields:  FrozenList<*Declarations::FieldDecl>,
                                   @inout methods: FrozenList<*Declarations::FunctionDecl>) {
        var *dc? = NameLookup::context_of(owner)
        if dc == &null {
            return
        }

        var moved = false
        for var i: usize = 0; i < dc->dc_decls.size(); ++i {
            var *d = *dc->dc_decls.get(i)
            if !is_null_addr(d)
                && (isa<Declarations::VariableDecl>(d)
                    || isa<Declarations::FunctionDecl>(d)
                    || isa<Declarations::FieldDecl>(d)) {
                moved = true
                break
            }
        }

        if !moved {
            return
        }

        var fb = ArenaList<*Declarations::FieldDecl>()
        fb.set_allocator(&self.ctx->ast_alloc)
        for var i: usize = 0; i < fields.size(); ++i {
            fb.push((fields)[i])
        }

        var mb = ArenaList<*Declarations::FunctionDecl>()
        mb.set_allocator(&self.ctx->ast_alloc)
        for var i: usize = 0; i < methods.size(); ++i {
            mb.push((methods)[i])
        }

        var rest = ArenaList<*Decl>()
        rest.set_allocator(&self.ctx->ast_alloc, DC_DECLS_SLAB)

        for var i: usize = 0; i < dc->dc_decls.size(); ++i {
            var *d = *dc->dc_decls.get(i)
            if is_null_addr(d) {
                continue
            }

            if isa<Declarations::FunctionDecl>(d) {
                mb.push(cast<Declarations::FunctionDecl>(d))
                continue
            }

            if isa<Declarations::VariableDecl>(d) {
                var *f? = self._as_field(
                    cast<Declarations::VariableDecl>(d),
                    fb.size() as u32,
                )

                if f != &null {
                    fb.push(f)
                }

                continue
            }

            if isa<Declarations::FieldDecl>(d) {
                var *fd = cast<Declarations::FieldDecl>(d)
                fd->index = (fb.size() as u32)
                fb.push(fd)
                continue
            }

            rest.push(d)
        }

        self._fields_in_source_order(&fb, fields.size())
        fields.from_list(&fb, &self.ctx->ast_alloc)
        methods.from_list(&mb, &self.ctx->ast_alloc)
        dc->dc_decls = rest
    }

    /// An interface's or extension's branch statements were spliced into
    /// its dc_decls: a `fn` joins `methods`, which is all that
    /// InterfaceComposition reads as an interface's own requirements and
    /// all that the extension's lowering emits; associated and nested types
    /// stay in dc_decls, where the parser keeps them. Neither holds fields,
    /// so a branch's `var` is SC231E: kept, it would be a declaration
    /// nothing reads.
    priv fn _methods_from_branches(self,
                                   owner:          *Decl,
                                   @inout methods: FrozenList<*Declarations::FunctionDecl>,
                                   const what:     string) {
        var *dc? = NameLookup::context_of(owner)
        if dc == &null {
            return
        }

        var moved = false
        for var i: usize = 0; i < dc->dc_decls.size(); ++i {
            var *d = *dc->dc_decls.get(i)
            if !is_null_addr(d)
                && (isa<Declarations::VariableDecl>(d)
                    || isa<Declarations::FunctionDecl>(d)
                    || isa<Declarations::FieldDecl>(d)) {
                moved = true
                break
            }
        }

        if !moved {
            return
        }

        var mb = ArenaList<*Declarations::FunctionDecl>()
        mb.set_allocator(&self.ctx->ast_alloc)
        for var i: usize = 0; i < methods.size(); ++i {
            mb.push((methods)[i])
        }

        var rest = ArenaList<*Decl>()
        rest.set_allocator(&self.ctx->ast_alloc, DC_DECLS_SLAB)
        for var i: usize = 0; i < dc->dc_decls.size(); ++i {
            var *d = *dc->dc_decls.get(i)
            if is_null_addr(d) {
                continue
            }

            if isa<Declarations::FunctionDecl>(d) {
                mb.push(cast<Declarations::FunctionDecl>(d))
                continue
            }

            if isa<Declarations::VariableDecl>(d) || isa<Declarations::FieldDecl>(d) {
                self._no_field(d, what)
                continue
            }

            rest.push(d)
        }

        methods.from_list(&mb, &self.ctx->ast_alloc)
        dc->dc_decls = rest
    }

    priv fn _no_field(self, d: *Decl, const what: string) {
        var tok = decl_name_tok(d)
        var at  = if (tok.range.is_valid()) => (tok.range) else => d->range
        var nm = if (tok.range.is_valid()) => (self.ctx->get_spelling(tok)) else => "this variable"
        var b = self.sc->diag->report(
            DiagID::SC231E,
            at.start,
            f"'{nm}' is a variable in an 'eval if' of {what} body, which declares functions and types only",
        )

        b.first(at)
        b.emit()
    }

    /// The branch fields (`fb` past its first `kept` entries, which are
    /// the class's own fields in order) moved to where they were written:
    /// each goes before the first own field that starts after it, so
    /// `class C { var a  eval if X { var b }  var c }` is laid out a, b, c
    /// as C++ and an FFI mirror of it expect, not a, c, b. The own
    /// fields keep their relative order whatever their ranges say. Indices
    /// are renumbered to the new positions.
    priv fn _fields_in_source_order(self, fb: *ArenaList<*Declarations::FieldDecl>, kept: usize) {
        var n = fb->size()
        if n == kept || kept == 0 {
            return
        }

        // slot[j]: the own field branch field kept + j goes before (kept: after all).
        var all:  [*Declarations::FieldDecl]
        var slot: [usize]
        for var i: usize = 0; i < n; ++i {
            all.push(*(fb->at(i)))
        }

        for var j: usize = kept; j < n; ++j {
            var *f = all[j]
            var at = kept
            if !is_null_addr(f) && f->range.start.is_valid() {
                for var k: usize = 0; k < kept; ++k {
                    var *o = all[k]
                    if !is_null_addr(o)
                        && o->range.start.is_valid()
                        && f->range.start.raw() < o->range.start.raw() {
                        at = k
                        break
                    }
                }
            }

            slot.push(at)
        }

        fb->clear()
        for var k: usize = 0; k <= kept; ++k {
            for var j: usize = kept; j < n; ++j {
                if slot[j - kept] == k {
                    self._push_field(fb, all[j])
                }
            }

            if k < kept {
                self._push_field(fb, all[k])
            }
        }
    }

    priv fn _push_field(self,
                        fb: *ArenaList<*Declarations::FieldDecl>,
                        f:  *Declarations::FieldDecl?) {
        if f != &null {
            f->index = (fb->size() as u32)
        }

        fb->push(unwrap!(f))
    }

    /// The FieldDecl a class branch's `var` / `eval` / `static` binding is.
    /// A field declares its type (variables.mdx), so one without is an error.
    priv fn _as_field(self,
                      vd:    *Declarations::VariableDecl,
                      index: u32) -> *Declarations::FieldDecl? {
        if vd->type_ == &null {
            var nm = self.ctx->get_spelling(vd->name)
            var b = self.sc->diag->report(
                DiagID::SC231E,
                vd->name.range.start,
                f"a field declares its type; '{nm}' has none",
            )

            b.first(vd->name.range)
            b.emit()
            return &null
        }

        var *f = Declarations::FieldDecl::create(
            self.ctx,
            vd->range,
            vd->name,
            vd->storage,
            vd->type_,
            index,
        )

        f->init          = vd->init
        f->default_init  = vd->default_init
        f->is_thread     = vd->is_thread
        f->const_binding = vd->const_binding
        f->visibility    = vd->visibility
        f->adopt_sema(vd)
        self._from.push(vd)
        self._to.push(f)
        return f
    }

    priv fn _not_a_member(self, s: *Stmt?) {
        if s == &null {
            return
        }

        var b = self.sc->diag->report(
            DiagID::SC231E,
            s->range.start,
            "an 'eval if' in a module or class body holds declarations only",
        )

        b.first(s->range)
        b.emit()
    }

    /// # tables

    /// `dc`'s table without the discarded declarations, and with each class
    /// branch's VariableDecl replaced by its FieldDecl; frozen and swapped in.
    priv fn _rebuild_table(self, dc: *DeclContext) {
        var *old? = dc->dc_symbols
        if old == &null {
            return
        }

        var es: [SymbolTable::Entry]
        old->collect_entries(&es)
        var unsafe *nt = self.ctx->alloc_init_cleanup<SymbolTable>(self.ctx)
        for var i: usize = 0; i < es.size(); ++i {
            var *cell = es[i].cell
            if is_null_addr(cell) {
                continue
            }

            for var k: usize = 0; k < cell->size(); ++k {
                var *d? = cell->get(k)
                if d == &null || self._is_dropped(d) {
                    continue
                }

                nt->append(es[i].name, self._mapped(d))
            }
        }

        nt->freeze()
        dc->set_symbols(unsafe (nt as *SymbolTable?))
        var *tu?                 = self.sc->tu
        var tu_dc: *DeclContext? = tu
        if tu_dc == dc && unwrap!(tu)->module_self != &null {
            var *ms? = NameLookup::context_of(unwrap!(tu)->module_self)
            if ms != &null && ms->dc_symbols == old {
                ms->set_symbols(unsafe (nt as *SymbolTable?))
            }
        }
    }

    priv fn _mapped(self, d: *Decl) -> *Decl {
        for var i: usize = 0; i < self._from.size(); ++i {
            if self._from[i] == d {
                return self._to[i]
            }
        }

        return d
    }

    /// Nothing to do in a TU with no `eval if` (the parser's flag): the
    /// common case costs no rewrite.
    priv fn _has_eval_if(self) -> bool {
        return unwrap!(self.sc->tu)->has_eval_if
    }
}
