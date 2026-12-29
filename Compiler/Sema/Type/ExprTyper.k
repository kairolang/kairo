/// --- The Kairo Project ------------------------ Sema/Type/ExprTyper.k --- ///
///
/// The expression typer. One pass, one class, every mixin: the
/// demand-driven `type_of` and the state the mixins share.
///
///   \detail
///     type_of(e, expected) is memoized per node, walks children itself, and
///     writes exactly these slots, each a fact some later pass reads instead
///     of deciding again:
///
///       any expression     Expr::type_, value_category, expr_flags, poisoned
///       inferred decls     the type of a VariableDecl / ClosureExpr /
///                          expr-bodied FunctionDecl / binder decl (the
///                          canonical node itself), or its poison bit
///       functions          is_generator, has_yield, no_unwind
///       enum variants      EnumVariantDecl::value
///       patterns           AstPattern::type_ / resolved_decl / field_decl
///                          (PatternTyping)
///       callees            the promotion candidate_cell -> resolved_decl
///       calls              CallExpr::arg_map / pack_len / instance /
///                          ctor_decl; UnaryOperatorExpr::is_mode_marker
///       operators          resolved_op / op_via_free / op_instance on a
///                          binary, unary or assignment operator, op_rewrite
///                          on a binary one; resolved_op / op_via_free on a
///                          SubscriptExpr; resolved_op / op_via_free /
///                          resolved_ctor / widening on a TypeCastExpr
///       chains, typeof,    ChainExpr::Step::resolved_type,
///         ranges           TypeOfExpr::resolved_type, RangeExpr::as_index
///       literals           StringLiteralExpr::string_ctor / fmt_holes /
///                          fmt_ctor / fmt_text / fmt_finish / fmt_len;
///                          ListLiteralExpr::owner_ctor / slice_ctor / storage
///       variant            variant_decl on the NamedInitializerExpr,
///         construction     NamedIdentExpr or ChainExpr it was written as,
///                          and InitField::field_decl on each field
///       loops              RangedForStmt::iter_kind / iter_op / iter_elem,
///                          and a C++ range's cxx_* slots
///       narrowed reads     NamedIdentExpr / ChainExpr::Step narrowed_from,
///                          with the read's `type_` rewritten to the `T`
///                          (NullnessFlow::read_value, Compiler/Spec/Nullables.md#narrowed-reads)
///
///     Nothing else in the tree. Outside it: its own side tables, sc.rstate
///     for the decls it infers, and instances it asks the registry for.
///
///     It allocates AST nodes in one place: a C++ range's iterator locals
///     and its `!=` / `*` / `++` expressions (StmtTyping::_cxx_range). It
///     types them itself and leaves them on the loop for IterLowering.
///
///     The RAV drives the walk over the TU so that scope-carrying overrides
///     (StmtTyping) push frames; `dispatch_expr` is overridden to route
///     every expression through type_of, which makes the RAV's own pre-order
///     visit a memo hit for anything a statement already typed with an
///     expected type.
///
///     `expected` is bidirectional only where a node consumes it: literals,
///     initializers, closures, `null`. Everything else ignores it. A node has
///     one parent, so one expected type, so memoizing on the node is sound.
///
///     Four terminal states for a node, and every mixin returns to one:
///       typed      type_ set.
///       poisoned   diagnosed here or below; type_ null.
///       unknown    IsInstantiationDependent set, type_ null, not poisoned:
///                  dependent (M2), foreign (clang), or a hole owned by a
///                  later pass. Consumers skip checks on it.
///       type/module  the expression names a type or module; recorded in
///                  the side tables so a callee/initializer can read it.
///
///   Phase: CHECK stage, after TypeResolution + ChainBinding, before
///          ShadowCheck (which reads what this writes).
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
ffi "c++" import "llvm/Support/Allocator.h"
ffi "c++" import "Native/Types.hh"
ffi "c++" import "vector"

import AST::ASTSupport::FrozenList
import AST::Context::InstantiationRegistry::InstanceEntry
import AST::DeclFacts::{
    decl_builtin_id,
    decl_extension_of,
    decl_fields,
    decl_has_no_instance,
    decl_is_imported,
    decl_methods,
    decl_name_tok,
    decl_takes_no_args,
    null_flow_is_global,
    peel_ref,
}
import AST::ExprFacts::{
    needs_parens_before_postfix,
    runtime_array_of,
    value_arms_of,
}
import AST::Kind::DeclKind::{
    DeclKind,
    to_string,
}
import AST::Kind::ExprKind::{
    ExprKind,
    to_string,
}
import AST::Kind::TypeKind::to_string
import AST::LangItems::{
    LangAttrs,
    WellKnownType,
    to_string,
}
import AST::Mixin::Annotation::AnnotationKind
import AST::Node::Base::{
    Decl,
    Expr,
    Type,
}
import AST::Node::CanonicalNodes::{
    BuiltinKind,
    BuiltinType,
    QUAL_CONST,
    RecordType,
    builtin_for_token,
    canon_has_atomic,
    canon_has_const,
    canon_quals,
    canon_unqual,
    is_reserved_lane_name,
}
import AST::Node::Casting::{
    cast,
    dyn_cast,
    dyn_cast_if_present,
    is_recovery,
    isa,
    isa_and_present,
}
import AST::Node::Declarations::{
    EnumDecl,
    EnumVariantDecl,
    ExtensionDecl,
    FieldDecl,
    FnBodyKind,
    FunctionDecl,
    GenericParamDecl,
    InterfaceDecl,
    ModuleDecl,
    ParamDecl,
    TypeAliasDecl,
    VariableDecl,
}
import AST::Node::Expressions
import AST::Node::PrimaryExpressions::{
    BooleanLiteralExpr,
    ChainExpr,
    CharacterLiteralExpr,
    FloatingLiteralExpr,
    IntegerLiteralExpr,
    NamedIdentExpr,
    NullLiteralExpr,
    StringLiteralExpr,
}
import AST::Node::Program::TopLevelKind
import AST::Node::Types::{
    CXXLValueRefType,
    CXXRValueRefType,
    ChainType,
    FixedArrayType,
    FunctionPointerType,
    NullableType,
}
import AST::OperatorFacts::OperatorFacts
import AST::ParamMode::ParamMode
import AST::VisibilityFacts::decl_in_library
import AST::Visitor::RecursiveASTVisitor::RecursiveASTVisitor
import Codegen::Spell::Spell::Speller
import Diagnostic::Code::DiagCode
import Diagnostic::DiagBuilder::DiagBuilder
import Diagnostic::NoteText::named_declared_here
import Diagnostic::Registry::DiagID
import Location::FullSourceLocation::FullSourceLocation
import Location::SourceLocation::SourceLocation
import Location::SourceRange::SourceRange
import Sema::Check::CaptureAnalysis::{
    closure_declares,
    copies_script_var,
    script_top_var,
}
import Sema::Check::ClassLifecycle::{
    CValueAt,
    no_c_value_form,
}
import Sema::Check::EffectPropagation::{
    canonical_set,
    panic_gen_handle,
    panic_home,
    panic_yield_canonical,
}
import Sema::Check::FieldNumber::FieldNumber
import Sema::Lower::LowerSynth::LowerSynth
import Sema::Resolve::ChainBinding::ChainBinding
import Sema::Resolve::GenericArgs::GenericArgs
import Sema::Resolve::MemberLookup::MemberLookup
import Sema::Resolve::NameLookup::NameLookup
import Sema::SemaContext::{
    SemaContext,
    SemaPhase,
}
import Sema::Type::ArgumentDeduction::Deduction
import Sema::Type::Call::CallTyping
import Sema::Type::Cast::CastTyping
import Sema::Type::Control::ControlTyping
import Sema::Type::Conversion::{
    ConvClass,
    Conversion,
    ImplicitRank,
}
import Sema::Type::LaneRules::LaneOps
import Sema::Type::Literal::{
    LiteralTyping,
    NullTarget,
}
import Sema::Type::Member::{
    ChainInfo,
    MemberTyping,
}
import Sema::Type::NullnessFlow::{
    NULL_READ_NARROWED,
    NULL_READ_NONE,
    NULL_READ_REFUSED,
    NullEnv,
    NullnessFlow,
    null_env_copy,
    null_flow_type_is_nullable,
}
import Sema::Type::Operator::OperatorTyping
import Sema::Type::OverloadResolution::{
    ArgInfo,
    OverloadResolution,
    literal_shape_of,
}
import Sema::Type::Pattern::PatternTyping
import Sema::Type::Stmt::{
    StmtTyping,
    TyperFrame,
}
import Sema::Type::Substitution::Substitution
import Sema::Type::TypeUtil::{
    TypeUtil,
    eval_cond_tests_param,
    note_no_bound,
    report_needs_bound,
}
import Sema::Type::ValueCopy::{
    FieldCopy,
    ValueCopy,
}
import Support::NullAddr::is_null_addr
import Token::TokenKind::{
    TokenKind,
    is_annotation,
}

/// `path:line:col` for an ICE message. The I011W reported just before an
/// ICE is buffered and dies with the abort; this is what reaches the user.
pub fn ice_source_loc(sc: *SemaContext?, loc: SourceLocation) -> string {
    if sc == &null || is_null_addr(sc->ctx) || is_null_addr(sc->ctx->sm) {
        return "<unknown location>"
    }

    var *sm                      = sc->ctx->sm
    var full: FullSourceLocation = sm->get_line_col(loc)
    return f"{full.path.full_path()}:{full.line}:{full.column}"
}

/// An expression the typer left in no terminal state (finish, and an
/// expression body that was never typed): a typer bug, already reported
/// as I011W at `e`. A debug build of the compiler aborts there, so the
/// bug is found; a release build reports it as an internal error at
/// `e`, poisons it and goes on, so the file stops before its lowerings
/// and the language server keeps running.
pub fn typer_hole(sc: *SemaContext, e: *Expr, const msg: string) {
    eval if !defined!(NDEBUG) {
        kairo::std::ice_fail(msg)
    }

    sc->diag->report(
        DiagID::I003E,
        e->range.start,
        f"internal compiler error: {msg}; this is a bug in the Kairo compiler",
    ).first(e->range)->emit()
    e->poison()
}

/// ExprTyper's exit test for expression bodies: every expr-bodied
/// FunctionDecl in the TU, extension and nested record methods
/// included, ends with its body typed, poisoned or dependent.
///
///        A body the typer never visited never passes through finish(),
///        so finish()'s own gate cannot see it. ExprBodyDesugar would then
///        move it untyped into a `return`, and EmitIR would ICE naming
///        itself. Report I011W at the function, then typer_hole: in a debug
///        build the ICE text carries the same location, which is what
///        survives the abort.
///
///        Runs in every build: the walk is one visit per function, and
///        release builds pass -DNDEBUG (see NameBindingVerifier).
pub class ExprBodyVerifier derives RecursiveASTVisitor<ExprBodyVerifier> {
    pub var sc: *SemaContext
    pub var tu: *TypeUtil

    fn ExprBodyVerifier(self, sc: *SemaContext, tu: *TypeUtil) {
        self.sc = sc
        self.tu = tu
    }

    fn run(self) {
        var *tu? = self.sc->tu
        if tu == &null {
            return
        }

        if tu->program == &null {
            return
        }

        var *items = &unwrap!(tu->program)->items
        for var i: usize = 0; i < items->size(); ++i {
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

    fn visit_function_decl(self, n: *FunctionDecl) -> bool {
        if is_null_addr(n) {
            return true
        }

        if n->body_kind != FnBodyKind::Expr {
            return true
        }

        if n->is_poisoned() { // traverse_function_decl skips it.
            return true
        }

        var *e? = n->body_expr
        if e == &null {
            return true
        }

        // its own TU typed it; null there was reported there (fn_return_type).
        if self.tu->is_foreign(n) {
            return true
        }

        if e->type_ != &null || e->is_poisoned() || e->is_instantiation_dependent() {
            return true
        }

        var nm = self.tu->decl_name(n)
        self.sc->diag->report(
            DiagID::I011W,
            n->range.start,
            f"internal: the body of '{nm}' left ExprTyper untyped, unpoisoned and non-dependent; typer bug",
        ).first(e->range)->emit()
        typer_hole(
            self.sc,
            e,
            f"ExprTyper: expression body of '{nm}' ({to_string(e->kind)}) was never typed, at {ice_source_loc(self.sc, n->range.start)}",
        )

        n->poison()
        return true
    }
}

/// Memo states, keyed by node address.
pub enum TyperState derives u8 {
    Untouched = 0,
    InProgress,
    Done,
}

pub class ExprTyper
  derives StmtTyping<ExprTyper>,          // brings the RAV with it
          LiteralTyping<ExprTyper>,
          OperatorTyping<ExprTyper>,
          CallTyping<ExprTyper>,
          MemberTyping<ExprTyper>,
          CastTyping<ExprTyper>,
          ControlTyping<ExprTyper>,
          PatternTyping<ExprTyper> {
    /// ## context + components

    pub var sc:   *SemaContext
    pub var tu:   TypeUtil
    pub var conv: Conversion
    pub var ovl:  OverloadResolution
    /// The head of the construction being typed (`Box` of `Box(4)`, `Bx` of
    /// `Bx { v: 4 }`): a generic record or alias named there with no list,
    /// or a short one, is the seed its arguments are inferred into
    /// (CallTyping::construction_seed). Null elsewhere.
    pub var ctor_head: *Expr?       = null
    pub var ml:        MemberLookup
    pub var cb:        ChainBinding
    /// The nullness analysis (Compiler/Spec/Nullables.md#nullness-analysis): the mixins report into it
    /// and ask it at each use; it owns every fact.
    pub var flow: NullnessFlow

    /// ## scope state

    /// The unsafe scope (`unsafe` blocks and operands, an unsafe fn's
    /// body) is ovl's: overload resolution reads it (in_unsafe_scope).
    pub var frames: [TyperFrame]
    /// Generators typed ahead of the walk, for a `for *x` above them
    /// (StmtTyping::type_generator_early): the walk skips each. `early_now`
    /// is the one being typed that way, which its own traversal must not skip.
    pub var early_typed: [*FunctionDecl]
    pub var early_now:   *FunctionDecl?  = null
    /// The enum (representative) whose discriminant is being typed, or null.
    /// Inside it a variant of that enum names its VALUE, typed as the
    /// underlying integer (C++ [dcl.enum]/5), so `RW = Read | Write` is a
    /// builtin `|`. One writer: StmtTyping::traverse_enum_variant_decl.
    pub var discr_enum: *Decl? = null
    /// The initializer or pattern head being typed right now, or null. A
    /// variant named there is what the enclosing construct builds or
    /// matches, so ControlTyping::type_variant_value does not make it a
    /// construction of its own. One writer: ControlTyping::type_head.
    pub var variant_head: *Expr? = &null
    /// The slots the values being typed right now go into, innermost last
    /// (push_null_target). Only `&null` reads it: when it lands in a safe
    /// pointer, the error names the slot and offers its fix-it there.
    pub var null_targets: [NullTarget]
    /// The `&null` operand of the `==` / `<` being typed, or null. It takes
    /// the other operand's pointer type without storing anything in it, so a
    /// comparison is never the "`&null` into a `*T`" error (LiteralTyping).
    pub var null_compared: *Expr? = &null
    /// The right side of the plain `=` statement whose left side is being
    /// typed, for the subscript that left side is (PlaceCtx::Store): a
    /// setter takes it as an argument. Set by OperatorTyping::type_assign,
    /// taken by MemberTyping::type_subscript; null otherwise.
    pub var store_value: *Expr? = null
    /// The arm of a value `if`, `match` or `try` being typed, parentheses
    /// aside, or null, and what it is without its cast (ControlTyping::
    /// _type_arm sets both, CastTyping::_lint_widening writes the second).
    pub var arm:      *Expr? = &null
    pub var arm_bare: *Type? = &null
    /// The value being typed is given to a field of a generic record. A
    /// specialization in any file may give the field another type, and a cast in
    /// the value decides the number its instance gets: none is redundant
    /// (CastTyping::_lint_redundant). Set by ControlTyping::_init_fields.
    pub var cast_decides: bool = false
    /// The conditions of the `eval if`s around the statement being typed,
    /// innermost last (StmtTyping::traverse_conditional_stmt). Read by
    /// check_convertible: a value into a parameter one of them tests is the
    /// instance's to judge.
    pub var eval_conds: [*Expr]

    /// ## side tables
    /// Keyed by expr address: a pointer can never be DenseMap's reserved
    /// ~0 / ~0-1, and nothing here is iterated, so hash order never shows.

    priv var _memo: llvm::DenseMap<u64, u8>
    /// ChainInfo lives in _chain_arena, the map holds its address: callers
    /// keep a *ChainInfo across type_of() recursion that inserts more chains,
    /// and a DenseMap rehash moves its values.
    priv var _chains:      llvm::DenseMap<u64, *ChainInfo>
    priv var _chain_arena: llvm::SpecificBumpPtrAllocator<ChainInfo>
    priv var _typeexp:     llvm::DenseMap<u64, *Type> ///< expr -> the type it denotes.
    priv var _modexp:      llvm::DenseSet<u64> ///< expr denotes a module.
    priv var _panics:      [*Expr] ///< asserting downcasts.
    /// `as` into a closed enum typed before the enum's variant values were
    /// written (the enum is declared below the cast): checked after the
    /// walk, when every value is (CastTyping::check_closed_enum_cast).
    priv var _enum_casts:    [*Expressions::TypeCastExpr]
    priv var _lang_reported: [string]
    priv var _scratch_ded:   Deduction

    /// ## counters for the dump

    pub var n_typed:   usize = 0
    pub var n_unknown: usize = 0
    pub var n_errored: usize = 0

    fn ExprTyper(self, sc: *SemaContext) {
        self.sc             = sc
        self.tu             = TypeUtil(sc)
        self.conv           = Conversion(sc)
        self.ovl            = OverloadResolution(sc, &self.conv)
        self.ovl.eval_conds = &self.eval_conds
        self.ml             = MemberLookup(sc)
        self.cb             = ChainBinding(sc)
        self._scratch_ded   = Deduction(sc, &self.conv)
        self.flow           = NullnessFlow(sc, &self.tu, &self.ml)
        self.discr_enum     = &null
        self.variant_head   = &null
        self.null_compared  = &null
    }

    /// `root` is about to be typed into a slot declared `written` (as
    /// written, or null) by `owner`. Pair every push with a pop_null_target
    /// once `root` is typed: the stack holds the slots being typed into
    /// right now, nothing older.
    fn push_null_target(self, root: *Expr, written: *Type?, owner: *Decl?) {
        var t = NullTarget{}
        t.root    = root
        t.written = written
        t.owner   = owner
        self.null_targets.push(t)
    }

    fn pop_null_target(self) {
        if !self.null_targets.is_empty() {
            self.null_targets.pop()
        }
    }

    /// The type of a variant of `ed` used as a value: the enum, except
    /// inside `ed`'s own discriminants, where it is the underlying type.
    fn variant_value_type(self, ed: *Decl) -> *Type? {
        var *rep? = NameLookup::representative(ed)
        if self.discr_enum != &null && rep == self.discr_enum {
            var *en? = dyn_cast_if_present<EnumDecl>(rep)
            if en != &null && en->underlying != &null && unwrap!(en->underlying)->canonical != &null {
                return unwrap!(en->underlying)->canonical
            }

            return self.tu.builtin(BuiltinKind::U32)
        }

        var a: [*Type]
        return self.sc->types->record(rep, unsafe &a)
    }

    /// PRE: TypesResolved (canonicals exist, chain steps with declared
    /// bases are bound). POST: every reachable expression is typed, poisoned
    /// or unknown; inferred decl slots filled; callee cells promoted.
    fn run(self) {
        self.sc->require_phase(SemaPhase::TypesResolved)
        var *tu? = self.sc->tu
        if tu == &null {
            return
        }

        if tu->program == &null {
            return
        }

        self.ml.index_extensions()
        self.cb.prepare()

        var *items = &unwrap!(tu->program)->items
        for var i: usize = 0; i < items->size(); ++i {
            if self.stop {
                break
            }

            // Every ArgInfo naming a range of list_shapes is a local of the
            // call being typed, and none is live between two items.
            self.ovl.list_shapes.clear()
            var item = *items->get(i)
            match item.get_kind() {
                case TopLevelKind::Decl {
                    self.dispatch_decl(item.as_decl())
                } case TopLevelKind::Stmt {
                    self.dispatch_stmt(item.as_stmt())
                } case TopLevelKind::Expr {
                    self.type_of(item.as_expr(), &null)
                }
            }
        }

        if self.stop {
            return
        }

        for var i: usize = 0; i < self._enum_casts.size(); ++i {
            var *c = self._enum_casts[i]
            self.check_closed_enum_cast(c, self.closed_enum_of(c))
        }

        self._enum_casts.clear()
        self._check_typeof_types()

        var v = ExprBodyVerifier(self.sc, &self.tu)
        v.run()
    }

    /// A `typeof e` type that typing left without a canonical: one nested
    /// in another type (`*typeof x`), or in a parameter, return, field or
    /// cast type. Only a variable's whole declared type is resolved so far
    /// (StmtTyping::resolve_typeof_type); the rest would reach codegen as
    /// an unresolved type.
    priv fn _check_typeof_types(self) {
        var *ts = &self.sc->typeof_types
        for var i: usize = 0; i < ts->size(); ++i {
            var *t = (*ts)[i]
            if is_null_addr(t) || t->canonical != &null || t->is_poisoned() {
                continue
            }

            self.sc->diag->report(
                DiagID::SC270E,
                t->range.start,
                "'typeof' is supported only as the whole declared type of a variable ('var y: typeof x'); write this type out",
            ).first(t->range)->emit()
            t->poison()
        }

        ts->clear()
    }

    fn panic_sites(self) -> *[*Expr] {
        return &self._panics
    }

    /// # the entry

    /// The core. Idempotent per node; children walked by the mixins.
    /// `e` has been typed (or is being). OperatorTyping asks before walking a
    /// left-leaning operator chain bottom-up.
    fn is_memoized(self, e: *Expr) -> bool {
        return self._memo.find((e as usize as u64)) != self._memo.end()
    }

    fn type_of(self, e: *Expr?, expected: *Type?) -> *Type? {
        if e == &null {
            return &null
        }

        var key = (e as usize as u64)
        var it  = self._memo.find(key)
        if it != self._memo.end() {
            if (it->second as TyperState) == TyperState::InProgress {
                // an expression that reaches itself (only via a demand path):
                // the demand helper reported the cycle; stay quiet.
                return &null
            }

            return e->type_
        }

        self._memo[key] = (TyperState::InProgress as u8)

        var t: *Type? = null
        if is_recovery(e) {
            e->poison() // parser diagnosed.
        } else if e->is_poisoned() {
            0 // an earlier pass diagnosed.
        } else {
            t = self._dispatch(e, expected)
            if t != &null && self.tu.is_never(t) {
                self.flow.no_return()
            }
        }

        self.finish(e, t)
        return e->type_
    }

    /// Record the outcome on the node. Public so a mixin that typed a child
    /// out of band (the `-literal` fold) can commit it.
    fn finish(self, e: *Expr, t: *Type?) {
        var key = (e as usize as u64)
        self._memo[key] = (TyperState::Done as u8)
        if e->is_poisoned() {
            e->type_ = &null
            self.n_errored += 1
            return
        }

        if t == &null {
            if !e->is_instantiation_dependent() {
                // a type/module-denoting expr or a callable has no type by
                // design; anything else with a null type is a hole to count.
                var k = key
                if self._typeexp.find(k) == self._typeexp.end()
                    && self._modexp.find(k) == self._modexp.end() {
                    var ci = self._chains.find(k)
                    var callable = ci != self._chains.end() && ci->second->callable_cands.size() > 0
                    if !callable {
                        // Every arm ends typed, poisoned (with its diagnostic) or
                        // mark_unknown'd. A node in none of those reaches EmitIR
                        // untyped, where the ICE names EmitIR, not the source.
                        self.sc->diag->report(
                            DiagID::I011W,
                            e->range.start,
                            f"internal: {to_string(e->kind)} left untyped, unpoisoned and non-dependent; typer bug",
                        ).first(e->range)->emit()
                        typer_hole(
                            self.sc,
                            e,
                            f"ExprTyper: {to_string(e->kind)} reached finish() in no terminal state, at {ice_source_loc(self.sc, e->range.start)}",
                        )

                        self.n_errored += 1
                        return
                    }
                }
            } else {
                self.n_unknown += 1
            }

            return
        }

        // A `T?` value is a `Null<T>` to C++: with no builtin root it is
        // missing its lang item at its first use, as a string or a tuple is.
        if isa_and_present<NullableType>(canon_unqual(t)) && self.nullable_unbound() {
            self.missing_lang_item(e, "Null")
            e->type_ = &null
            self.n_errored += 1
            return
        }

        if t->is_dependent() {
            e->expr_flags.set(Expr::ExprFlags::IsDependent)
            e->expr_flags.set(Expr::ExprFlags::IsInstantiationDependent)
        }

        if e->value_category == Expr::ValueCategory::Unknown {
            e->value_category = self._default_category(e, t)
        }

        e->type_ = self._atomic_result(e, t)
        self.n_typed += 1
    }

    /// The type of `e`, whose arm gave `t`. Only an expression that names an
    /// atomic place keeps the `atomic`: what a literal or a call makes is a
    /// plain T, and an assignment, an update or an `unwrap!` of the place
    /// gives the value it wrote or read, which has no address.
    priv fn _atomic_result(self, e: *Expr, t: *Type) -> *Type {
        var on:   *Expr? = null
        var names        = false
        match e->kind {
            case ExprKind::NamedIdentExpr, ExprKind::ChainExpr, ExprKind::SubscriptExpr, ExprKind::ParenExpr {
                names = true
            } case ExprKind::UnsafeExpr { // `unsafe a[i] = x`: the place itself.
                names = e->value_category == Expr::ValueCategory::LValue
            } case ExprKind::AssignOperatorExpr {
                on = cast<Expressions::AssignOperatorExpr>(e)->lhs
            } case ExprKind::UnwrapExpr {
                on = cast<Expressions::UnwrapExpr>(e)->operand
            } case ExprKind::UnaryOperatorExpr {
                var *u = cast<Expressions::UnaryOperatorExpr>(e)
                names = u->op_token.kind == TokenKind::OpStar
                if u->op_token.kind == TokenKind::OpPlusPlus
                    || u->op_token.kind == TokenKind::OpMinusMinus {
                    on = u->operand
                }
            } default {
                0
            }
        }

        if on != &null && canon_has_atomic(on->type_) {
            e->value_category = Expr::ValueCategory::RValue
        }

        return if (names || !canon_has_atomic(t)) => (t) else => unwrap!(canon_unqual(t))
    }

    /// The category of a typed expression whose arm did not set one.
    ///
    ///   1. By TYPE. An expression of C++ reference type is the referent
    ///      ([expr.type]/1): `T&` an lvalue, `T&&` an xvalue. Only imported
    ///      signatures produce these, and every kind can: a call, an
    ///      operator (`cout << 1` is `ostream&`, and the next `<<` binds it
    ///      to `ostream&`), or a member, so it is decided here once.
    ///   2. By KIND. What only ever makes a new value is a prvalue: literals,
    ///      by-value calls, temporaries, casts, arithmetic, control
    ///      expressions. The kinds whose category is whatever they NAME
    ///      (identifiers, chains, subscripts, parens, assignments) get
    ///      nothing: their arm decides, and ValueCategoryPass ICEs on one
    ///      that did not. A default there would hide the missing arm.
    priv fn _default_category(self, e: *Expr, t: *Type) -> Expr::ValueCategory {
        if isa<CXXLValueRefType>(t) {
            return Expr::ValueCategory::LValue
        }

        if isa<CXXRValueRefType>(t) {
            return Expr::ValueCategory::XValue
        }

        var k = e->kind
        if k == ExprKind::NamedIdentExpr
            || k == ExprKind::ChainExpr
            || k == ExprKind::SubscriptExpr
            || k == ExprKind::ParenExpr
            || k == ExprKind::AssignOperatorExpr {
            return Expr::ValueCategory::Unknown
        }

        return Expr::ValueCategory::RValue
    }

    priv fn _dispatch(self, e: *Expr, expected: *Type?) -> *Type? {
        match e->kind {
            case ExprKind::IntegerLiteralExpr {
                return self.type_int_literal(
                    cast<IntegerLiteralExpr>(e),
                    expected,
                    false,
                )
            } case ExprKind::FloatingLiteralExpr {
                return self.type_float_literal(
                    cast<FloatingLiteralExpr>(e),
                    expected,
                )
            } case ExprKind::StringLiteralExpr {
                return self.type_string_literal(
                    cast<StringLiteralExpr>(e),
                    expected,
                )
            } case ExprKind::CharacterLiteralExpr {
                return self.type_char_literal(
                    cast<CharacterLiteralExpr>(e),
                    expected,
                )
            } case ExprKind::BooleanLiteralExpr {
                return self.type_bool_literal(
                    cast<BooleanLiteralExpr>(e),
                    expected,
                )
            } case ExprKind::NullLiteralExpr {
                return self.type_null_literal(
                    cast<NullLiteralExpr>(e),
                    expected,
                )
            } case ExprKind::ListLiteralExpr {
                return self.type_list_literal(
                    cast<Expressions::ListLiteralExpr>(e),
                    expected,
                )
            } case ExprKind::TupleLiteralExpr {
                return self.type_tuple_literal(
                    cast<Expressions::TupleLiteralExpr>(e),
                    expected,
                )
            } case ExprKind::SetLiteralExpr {
                return self.type_set_literal(
                    cast<Expressions::SetLiteralExpr>(e),
                    expected,
                )
            } case ExprKind::MapLiteralExpr {
                return self.type_map_literal(
                    cast<Expressions::MapLiteralExpr>(e),
                    expected,
                )
            } case ExprKind::NamedInitializerExpr {
                return self.type_named_init(
                    cast<Expressions::NamedInitializerExpr>(e),
                    expected,
                )
            } case ExprKind::AnonInitializerExpr {
                return self.type_anon_init(
                    cast<Expressions::AnonInitializerExpr>(e),
                    expected,
                )
            } case ExprKind::ChainExpr {
                var *cn    = cast<ChainExpr>(e)
                var *over? = self.flow.chain_begins(cn)
                var *nt?   = self.type_chain(cn, expected)
                self.flow.chain_typed(cn, over)
                return nt
            } case ExprKind::CallExpr {
                // Any call may write any global (Compiler/Spec/Nullables.md#globals). After the
                // call: its own arguments were read before it ran.
                if self.reject_array_value(e) {
                    return &null
                }

                self.place_array_args(cast<Expressions::CallExpr>(e))
                var *ct? = self.type_call(
                    cast<Expressions::CallExpr>(e),
                    expected,
                )

                self.flow.after_call(e->range)
                self.flow.generator_made(cast<Expressions::CallExpr>(e))
                return ct
            } case ExprKind::SubscriptExpr {
                var *sn  = cast<Expressions::SubscriptExpr>(e)
                var *st? = self.type_subscript(sn, expected)
                // A receiver's form is not known yet (_settle_walk).
                if sn->place_ctx != Expressions::PlaceCtx::Recv as u8
                    && !self.flow.starts_chain(sn) {
                    self.flow.subscripted(sn)
                }

                return st
            } case ExprKind::NamedIdentExpr {
                return self._type_ident(cast<NamedIdentExpr>(e), expected)
            } case ExprKind::UnaryOperatorExpr {
                var *un  = cast<Expressions::UnaryOperatorExpr>(e)
                var *ut? = self.type_unary(un, expected)
                var uk   = un->op_token.kind
                if uk == TokenKind::OpPlusPlus || uk == TokenKind::OpMinusMinus {
                    self.flow.modified(un->operand)
                }

                if un->resolved_op != &null { // a user operator is a call.
                    self.flow.operator_call(
                        un->resolved_op,
                        un->operand,
                        e->range,
                    )

                    self.flow.after_call(e->range)
                }

                return ut
            } case ExprKind::BinaryOperatorExpr {
                var *bn = cast<Expressions::BinaryOperatorExpr>(e)
                // null_compared names THIS comparison's literal while its
                // operands are typed; an operand that is a comparison sets
                // its own, and the enclosing one's comes back after it.
                var outer_null = self.null_compared
                var *bt?       = self.type_binary(bn, expected)
                self.null_compared = outer_null
                if bn->resolved_op != &null {
                    self.flow.still_bound(bn->lhs)
                    // `x in xs` runs on `xs`.
                    self.flow.operator_call(
                        bn->resolved_op,
                        if (bn->op_token.kind == TokenKind::KwIn) => (bn->rhs) else => bn->lhs,
                        e->range,
                    )

                    self.flow.after_call(e->range)
                }

                return bt
            } case ExprKind::AssignOperatorExpr {
                var *an  = cast<Expressions::AssignOperatorExpr>(e)
                var *at? = self.type_assign(an, expected)
                // `=` reports itself (NullnessFlow::assign); a compound one
                // writes its left side in place.
                if an->op_token.kind != TokenKind::OpEqual {
                    self.flow.modified(an->lhs)
                }

                if an->resolved_op != &null {
                    self.flow.operator_call(an->resolved_op, an->lhs, e->range)
                    self.flow.after_call(e->range)
                }

                return at
            } case ExprKind::ConstraintExpr {
                return self.type_constraint(e, expected)
            } case ExprKind::IfExpr {
                return self.type_if_expr(cast<Expressions::IfExpr>(e), expected)
            } case ExprKind::TryCatchExpr {
                return self.type_try_expr(
                    cast<Expressions::TryCatchExpr>(e),
                    expected,
                )
            } case ExprKind::MatchExpr {
                return self.type_match_expr(
                    cast<Expressions::MatchExpr>(e),
                    expected,
                )
            } case ExprKind::RangeExpr {
                return self.type_range(
                    cast<Expressions::RangeExpr>(e),
                    expected,
                )
            } case ExprKind::ClosureExpr {
                return self.type_closure(
                    cast<Expressions::ClosureExpr>(e),
                    expected,
                )
            } case ExprKind::AwaitExpr {
                return self.type_await(
                    cast<Expressions::AwaitExpr>(e),
                    expected,
                )
            } case ExprKind::UnwrapExpr {
                return self.type_unwrap(
                    cast<Expressions::UnwrapExpr>(e),
                    expected,
                )
            }

            // EvalIfFolding folded every one; a bool if one is ever left.
            case ExprKind::DefinedExpr {
                return self.tu.builtin(BuiltinKind::Bool)
            } case ExprKind::AttributedExpr {
                // No expression attribute has a meaning yet: FeatureGateCheck
                // reports each one (SC116E), and that error stops the
                // schedule before any lowering. The operand is NOT typed as
                // an ordinary expression: an attribute may give it another
                // meaning (`@create i32(10)` constructs an i32, where a plain
                // `i32(10)` is SC037E), so typing it here would report
                // errors in code the attribute defines. Its names were
                // resolved (N), so a misspelling is still caught.
                self.mark_unknown(e)
                return &null
            } case ExprKind::SpawnExpr {
                return self.type_spawn(
                    e,
                    cast<Expressions::SpawnExpr>(e)->operand,
                    expected,
                )
            } case ExprKind::ThreadExpr {
                return self.type_spawn(
                    e,
                    cast<Expressions::ThreadExpr>(e)->operand,
                    expected,
                )
            } case ExprKind::SizeOfExpr {
                return self.type_sizeof(
                    cast<Expressions::SizeOfExpr>(e),
                    expected,
                )
            } case ExprKind::AlignOfExpr {
                return self.type_alignof(
                    cast<Expressions::AlignOfExpr>(e),
                    expected,
                )
            } case ExprKind::TypeTraitExpr {
                return self.type_type_trait(
                    cast<Expressions::TypeTraitExpr>(e),
                    expected,
                )
            } case ExprKind::CxxNewExpr {
                return self.type_cxx_new(
                    cast<Expressions::CxxNewExpr>(e),
                    expected,
                )
            } case ExprKind::TypeOfExpr {
                return self.type_typeof(
                    cast<Expressions::TypeOfExpr>(e),
                    expected,
                )
            } case ExprKind::OffsetOfExpr {
                return self.type_offsetof(
                    cast<Expressions::OffsetOfExpr>(e),
                    expected,
                )
            } case ExprKind::EvalExpr {
                return self.type_eval(cast<Expressions::EvalExpr>(e), expected)
            } case ExprKind::UnsafeExpr {
                return self.type_unsafe(
                    cast<Expressions::UnsafeExpr>(e),
                    expected,
                )
            } case ExprKind::StmtExpr {
                return self.type_stmt_expr(
                    cast<Expressions::StmtExpr>(e),
                    expected,
                )
            } case ExprKind::DeleteExpr {
                return self.type_delete(
                    cast<Expressions::DeleteExpr>(e),
                    expected,
                )
            } case ExprKind::TypeCastExpr {
                if self.reject_array_value(e) {
                    return &null
                }

                var *tc  = cast<Expressions::TypeCastExpr>(e)
                var *tt? = self.type_cast(tc, expected)
                self.flow.implied_call(tc->resolved_op, tc->operand, e->range)
                if tc->resolved_ctor != &null && !decl_in_library(tc->resolved_ctor) {
                    self.flow.after_call(e->range)
                }

                return tt
            } case ExprKind::PackExpansionExpr {
                self.type_of(
                    cast<Expressions::PackExpansionExpr>(e)->operand,
                    &null,
                )

                self.mark_unknown(e)
                return &null
            } case ExprKind::ImplicitBoundaryCastExpr {
                var *c = cast<Expressions::ImplicitBoundaryCastExpr>(e)
                self.type_of(c->original, &null)
                return if (!is_null_addr(c->target_type)) => (c->target_type->canonical)
                       else => &null
            } case ExprKind::ParenExpr {
                var *p  = cast<Expressions::ParenExpr>(e)
                var *t? = self.type_of(p->inner, expected)
                if self.propagate(e, p->inner) {
                    return &null
                }

                if !is_null_addr(p->inner) {
                    e->value_category = p->inner->value_category
                    var *d? = self.denoted_type(p->inner)
                    if d != &null {
                        self.note_type_expr(e, d)
                    }
                }

                return t
            } case ExprKind::VerbatimExpr {
                self.mark_unknown(e)
                return &null
            } default {
                self.fail(e, DiagID::SC093E, "expression kind is not typable")
                return &null
            }
        }
    }

    /// # identifiers

    /// The type a USE of `p` has: TypeUtil::param_value_type (a pack reads
    /// as its Slice<E>), cv-qualified for a `const` binding. A `const`
    /// binding is a const OBJECT, and an object's type carries its cv: `&x`
    /// on a const param is `*const T`, and `T&` deduces `const T` from it.
    /// The receiver is exempt: a const method's `self` already has type
    /// `const Record` (TypeResolve::_synthesize_receiver, DeclImport). Null
    /// when the type is unknown, which includes a pack over a dependent
    /// element: instantiation-dependent, never poisoned.
    fn param_value_type(self, p: *ParamDecl?) -> *Type? {
        var *t? = self.tu.param_value_type(p)
        if t == &null {
            return &null
        }

        if unwrap!(p)->is_const && !unwrap!(p)->is_self {
            t = self.sc->types->qualified(t, QUAL_CONST)
        }

        return t
    }

    priv fn _type_ident(self, n: *NamedIdentExpr, expected: *Type?) -> *Type? {
        if n->is_deferred() {
            // an overload set as a value: only a callee may read a cell.
            var all_mod = true
            for var i: usize = 0; i < unwrap!(n->candidate_cell)->size(); ++i {
                if !isa_and_present<ModuleDecl>(unwrap!(n->candidate_cell)->get(i)) {
                    all_mod = false
                    break
                }
            }

            if all_mod {
                self.note_module_expr(n)
                return &null
            }

            var *ci = self.new_chain_info_for_ident(n)
            for var i: usize = 0; i < unwrap!(n->candidate_cell)->size(); ++i {
                ci->callable_cands.push(unwrap!(unwrap!(n->candidate_cell)->get(i)))
            }

            return &null
        }

        // A lane form or lane type named outside a call: N left it unbound
        // for CallTyping, which only a call reaches.
        if !n->is_bound() && !n->is_poisoned() {
            var nm = self.sc->ctx->get_spelling(n->name)
            if is_reserved_lane_name(nm) {
                LaneOps(self.sc, &self.tu).report_lane_name_as_value(n, nm)
                n->poison()
                return &null
            }
        }

        if !n->is_bound() {
            self.mark_unknown(n)
            return &null
        }

        var *d? = n->resolved_decl
        match unwrap!(d)->kind {
            case DeclKind::ParamDecl {
                var *p = cast<ParamDecl>(unwrap!(d))
                n->value_category = Expr::ValueCategory::LValue
                var *t? = self.param_value_type(p)
                if t == &null {
                    self.mark_unknown(n)
                    return &null
                }

                var *pv? = self._capture_view(d, t)
                if pv != &null {
                    n->capture_ptr = true
                    return pv
                }

                self._note_place_read(n, d, t)
                self.flow.note_use(n, d)
                return t
            } case DeclKind::VariableDecl {
                n->value_category = Expr::ValueCategory::LValue
                var *v  = cast<VariableDecl>(unwrap!(d))
                var *t? = self.var_type(v)
                if t == &null {
                    self.mark_untyped_use(n, unwrap!(d))
                } else if v->is_const() {
                    t = self.sc->types->qualified(t, QUAL_CONST)
                }

                if t != &null {
                    var *pv? = self._capture_view(d, t)
                    if pv != &null {
                        n->capture_ptr = true
                        return pv
                    }

                    self._note_place_read(n, d, t)
                    self.flow.note_use(n, d)
                }

                return t
            } case DeclKind::FieldDecl {
                // reachable only as a static field or from a type body default.
                var *f = cast<FieldDecl>(unwrap!(d))
                n->value_category = Expr::ValueCategory::LValue
                if f->type_ == &null {
                    self.mark_unknown(n)
                    return &null
                }

                return unwrap!(f->type_)->canonical
            } case DeclKind::EnumVariantDecl {
                var *edc? = unwrap!(d)->semantic_dc
                var *ed? = if (edc != &null) => (edc->owner_decl()) else => &null
                if ed == &null {
                    self.mark_unknown(n)
                    return &null
                }

                n->value_category = Expr::ValueCategory::RValue // a variant is a value, not storage.
                return self.type_variant_value(
                    n,
                    cast<EnumVariantDecl>(unwrap!(d)),
                    self.variant_value_type(ed),
                )
            } case DeclKind::FunctionDecl {
                // A builtin has no address: clang lowers each call in place.
                // CallTyping's name arm binds a callee without typing it, so
                // reaching here at all means a use that is not a direct call.
                if decl_builtin_id(d) != 0 {
                    self.fail(
                        n,
                        DiagID::SC109E,
                        f"'{self.sc->ctx->get_spelling(n->name)}' is a clang builtin; it can only be called directly",
                    )

                    return &null
                }

                if decl_has_no_instance(d) {
                    self.poison_only(n)
                    return &null
                }

                var *f = cast<FunctionDecl>(unwrap!(d))
                if self._ffi_c_runtime_array_value(n, f) {
                    return &null
                }

                var *ci = self.new_chain_info_for_ident(n)
                ci->callable_cands.push(unwrap!(d))
                n->value_category = Expr::ValueCategory::RValue // as a value: the fn pointer.
                if !f->is_method() && f->generic_params.size() == 0 {
                    return self.fn_pointer_type(f)
                }

                // `pick<i32>`: one instance, a value as a plain function is.
                // Short of that it stays a callable, which only a callee
                // reads (propagate rejects it as an operand).
                if !f->is_method() {
                    return self.generic_fn_value_type(f, &n->generic_args)
                }

                return &null
            } case DeclKind::GenericParamDecl {
                // A TYPE parameter denotes its type, as a record's name does:
                // `T::make()` is a static of T's bounds called with T as its
                // qualifier, and MemberTyping reads the receiver off this. An
                // `eval N: T` value parameter is a constant of its declared
                // type (Compiler/Spec/Eval.md#generic-value-parameters): a prvalue, the same in every instance.
                var *gp = cast<GenericParamDecl>(unwrap!(d))

                if self.refuse_param_arg_list(n, unwrap!(d)) {
                    self.poison_only(n)
                    return &null
                }

                if gp->is_const_param
                    && gp->value_type != &null
                    && unwrap!(gp->value_type)->canonical != &null {
                    n->value_category = Expr::ValueCategory::RValue
                    return unwrap!(gp->value_type)->canonical
                }

                if gp->is_const_param || gp->owner == &null {
                    self.mark_unknown(n)
                    return &null
                }

                var *gt? = self.sc->types->generic_param(
                    NameLookup::representative(gp->owner),
                    gp->index,
                    gp->is_pack,
                )

                if gp->is_pack && !self.sc->in_pack_loop(gt) {
                    self.mark_unknown(n)
                    return &null
                }

                self.note_type_expr(n, gt)
                return &null
            } case DeclKind::ModuleDecl {
                // A module used as a value is the typer's own (still open)
                // question and stays silent here. `cxx` is not: it is the C++
                // std overlay, its one member is `std`, and naming it alone
                // denotes nothing: that is answerable now, so answer it.
                if self.sc->tu != &null && d == unwrap!(self.sc->tu)->cxx_module {
                    self.sc->diag->report(
                        DiagID::R053E,
                        n->range.start,
                        "'cxx' names the C++ std overlay; write `cxx::std`",
                    ).first(n->range)->emit()
                    n->poison()
                    return &null
                }

                self.note_module_expr(n)
                return &null
            } case DeclKind::ExtensionDecl {
                // `Self` inside an extend: denotes the target type.
                var *t? = self.type_from_type_decl(
                    d,
                    n->generic_args,
                    n->has_arg_list(),
                    n,
                )

                if t != &null {
                    self.note_type_expr(n, t)
                }

                return &null
            } default {
                if self.tu.is_type_decl(d) {
                    var *t? = self.type_from_type_decl(
                        d,
                        n->generic_args,
                        n->has_arg_list(),
                        n,
                    )

                    if t == &null {
                        return &null
                    }

                    self.note_type_expr(n, t)
                    return &null
                }

                self.fail(
                    n,
                    DiagID::SC094E,
                    f"'{self.tu.decl_name(d)}' is not a value",
                )

                return &null
            }
        }
    }

    /// Inside a closure that captures `d` by pointer (`|*x|`, `|*|`, or
    /// `|const *x|`), the name is that pointer, `*T` (closures.md: the body
    /// reads and writes the original through `*x`): its type there, or null
    /// when `d` is not captured by pointer here. An inner closure that
    /// copies an outer one's pointer capture sees the pointer too. Only
    /// closures between the use and `d`'s own body count.
    priv fn _capture_view(self, d: *Decl?, t: *Type?) -> *Type? {
        if d == &null || t == &null {
            return &null
        }

        var top = self.script_top_capture(d)
        var i   = self.frames.size()
        while i > 0 {
            i = i - 1
            var *c? = self.frames[i].closure
            if c == &null { // a function body: d is its own or a global.
                return &null
            }

            if closure_declares(c, d) {
                return &null
            }

            for var k: usize = 0; k < c->captures.size(); ++k {
                var *cap = c->captures.get(k)
                if !cap->by_ptr {
                    continue
                }

                var named = cap->name != &null && unwrap!(cap->name)->resolved_decl == d
                var all   = cap->name == &null
                if !named && !all {
                    continue
                }

                // A global is named, not captured; `self` keeps its own
                // receiver type: every closure holds it as the pointer it
                // already is (ClosureCaptures, CaptureMode::Receiver). The
                // exception is a script's own top-level `var` seen from the
                // top-level code: there it is the script's local to
                // the reader (closures.mdx `|*|`, ownership.mdx), so `|*|`
                // views it as the pointer and EmitIR names its address.
                if all
                    && (null_flow_is_global(d) && (!top)
                        || isa<ParamDecl>(d) && cast<ParamDecl>(d)->is_self) {
                    continue
                }

                var *pointee? = t
                if cap->is_const {
                    pointee = self.sc->types->qualified(t, QUAL_CONST)
                }

                return self.sc->types->pointer(pointee, false)
            }
        }

        return &null
    }

    /// `d` is a top-level `var` of the script this TU is, and the use sits
    /// in the top-level code itself (no function frame under the closures):
    /// the one place a global reads as a local, so `|*|` takes its address.
    /// A function in the script names it as the global it is, captured or
    /// not; `static`, `thread` and `eval` bindings stay globals everywhere.
    fn script_top_capture(self, d: *Decl) -> bool {
        if is_null_addr(self.sc) || !script_top_var(self.sc->script_root, d) {
            return false
        }

        for var k: usize = 0; k < self.frames.size(); ++k {
            if self.frames[k].fn_decl != &null {
                return false
            }
        }

        return true
    }

    /// Closure `n` captures the script variable `d` by copy: `d`
    /// reads as a local here (script_top_capture), and `n` and every
    /// closure around it ask for a copy. ClosureCaptures::_open_copy is the
    /// same rule over its own walk; the closure's type (raw or not) and its
    /// capture list must agree.
    fn script_copy_capture(self, n: *Expressions::ClosureExpr, d: *Decl) -> bool {
        if (!self.script_top_capture(d)) || (!copies_script_var(n, d)) {
            return false
        }

        for var k: usize = 0; k < self.frames.size(); ++k {
            var *c? = self.frames[k].closure
            if c != &null && c != n && (!copies_script_var(c, d)) {
                return false
            }
        }

        return true
    }

    /// The script variable `d` is a closure's local inside `n`: the
    /// outermost closure around `n` (the use in the top-level code) copied
    /// it, so in there the name is that copy and `n` captures it as a
    /// closure in a function captures a local.
    /// ClosureCaptures::_resolve applies the same rule (script_local).
    fn script_local_capture(self, n: *Expressions::ClosureExpr, d: *Decl) -> bool {
        if !self.script_top_capture(d) {
            return false
        }

        for var k: usize = 0; k < self.frames.size(); ++k {
            var *c? = self.frames[k].closure
            if c == &null {
                continue
            }

            return c != n && copies_script_var(c, d)
        }

        return false
    }

    /// A use of the nullable place `d`: the analysis remembers its state
    /// here, for the consumer that may need the value (NullnessFlow::
    /// read_value). The use itself stays `T?`: `x?`, `x = null` and a `T?`
    /// argument never read the value.
    priv fn _note_place_read(self, n: *NamedIdentExpr, d: *Decl, t: *Type) {
        if !null_flow_type_is_nullable(t) {
            return
        }

        var place: [*Decl]
        place.push(d)
        self.flow.note_read(n, &place)
    }

    /// The consumer of `e` needs its value: narrow it when its place is
    /// proven non-null here, else the §4 error (NullnessFlow::read_value).
    /// Returns `e`'s type after (the `T` when narrowed), or null when the
    /// error was reported and `e` poisoned.
    fn read_value(self, e: *Expr?) -> *Type? {
        if e == &null {
            return &null
        }

        if self.flow.read_value(e, true) == NULL_READ_REFUSED {
            return &null
        }

        return e->type_
    }

    /// `read_value` for a consumer that takes no `T?` at all (the iterable
    /// of a `for`, the right side of `in`, a subscript's base): what is still
    /// nullable after it (`f()`, `p->xs`, a checked `(T?)?`) is refused too,
    /// since no later rule reports it
    fn require_value(self, e: *Expr?) -> *Type? {
        if e == &null || e->is_poisoned() {
            return &null
        }

        var *written? = e->type_
        var *t?       = self.read_value(e)
        if t == &null || self.tu.nullable_inner(self.ml.peel_ref(t)) == &null {
            return t
        }

        self.flow.refuse_still_nullable(e, t != written)
        return &null
    }

    /// `a` and `b` are one type in every instance of the body being
    /// typed: spelled alike, or two types it knows only by their bounds
    /// (`T`, `J::Item`) that a `requires __builtin_is_same` of the
    /// declaration equates. A `T?` handed to such a `T` is a read of its
    /// value, decidable before instantiation: no instance makes `T?` a `T`.
    fn same_rigid(self, a: *Type?, b: *Type?) -> bool {
        if a == &null || b == &null {
            return false
        }

        var *ca? = canon_unqual(self.tu.as_value(a))
        var *cb? = canon_unqual(self.tu.as_value(b))
        if ca == cb {
            return true
        }

        if !self.conv.is_rigid(ca) || !self.conv.is_rigid(cb) {
            return false
        }

        return canon_unqual(self.conv.unified(ca)) == canon_unqual(
            self.conv.unified(cb),
        )
    }

    /// `from` is a nullable no instance of the body being typed converts to
    /// the dependent `to`: a `T?` where its own `T` is wanted (same_rigid),
    /// or a nullable pointer where a pointer is.
    fn drops_null(self, from: *Type?, to: *Type?) -> bool {
        var *inner? = self.flow.narrowed_type(from)
        return inner != &null
            && (self.same_rigid(inner, to)
                || self.tu.pointee(inner) != &null && self.tu.pointee(to) != &null)
    }

    /// `e`, typed `t`, as a consumer that takes the nullable as well as
    /// its value sees it: the `T` when `e` is a nullable place proven
    /// non-null here (narrowed), else `t` unchanged and no error.
    fn value_if_proven(self, e: *Expr, t: *Type?) -> *Type? {
        if t == &null || self.tu.nullable_inner(t) == &null {
            return t
        }

        if self.flow.read_value(e, false) == NULL_READ_NARROWED {
            return e->type_
        }

        return t
    }

    /// `e`, typed with `hint`, as an operand that needs its value but takes
    /// no §4 error for a nullable not proven: a range bound, an array extent
    /// or a repeat count. A place proven non-null here is its value
    /// (Compiler/Spec/Nullables.md#narrowed-reads), before it hints or
    /// unifies with a neighbour; one not proven stays the nullable, which
    /// the integer check of the caller rejects.
    fn operand_type(self, e: *Expr, hint: *Type?) -> *Type? {
        return self.value_if_proven(e, self.type_of(e, hint))
    }

    /// # type-denoting expressions

    /// The record a type decl denotes in expression position, applying
    /// explicit generic args or leaving the pattern. The args go through
    /// GenericArgs, the rule a type position uses: `std::vector<i32>()` is
    /// legal because _Alloc has a default. `written`: a list was written
    /// (has_arg_list), so `Seq<>` is the empty instance and bare `Seq` the
    /// pattern. `site` is where an argument-count error points (`at`'s
    /// range when invalid).
    fn type_from_type_decl(self,
                           d:       *Decl?,
                           gargs:   FrozenList<ChainType::GenericArg>,
                           written: bool,
                           at:      *Expr,
                           site:    SourceRange = SourceRange::invalid()) -> *Type? {
        var arity_at = if (site.is_valid()) => (site) else => at->range
        if isa_and_present<ExtensionDecl>(d) {
            var *e = cast<ExtensionDecl>(unwrap!(d))
            if e->target == &null || unwrap!(e->target)->canonical == &null {
                self.mark_unknown(at)
                return &null
            }

            return unwrap!(e->target)->canonical
        }

        if decl_has_no_instance(d) {
            self.poison_only(at)
            return &null
        }

        if isa_and_present<TypeAliasDecl>(d) {
            var *td = cast<TypeAliasDecl>(unwrap!(d))
            if td->aliased == &null || unwrap!(td->aliased)->canonical == &null {
                self.mark_unknown(at)
                return &null
            }

            // with a list written, a non-generic alias (`A<>` too) is refused
            // by check_arity below, as in a type position
            var *body? = unwrap!(td->aliased)->canonical
            if !written {
                return body
            }

            // A generic alias APPLIED in an expression (`KA<i32>(x)`,
            // `kairo::std::Atomic<*T>(&null)`): its body with the arguments
            // substituted in, as TypeResolve::_apply_alias does for a type
            // position. Returning the body bare made the call construct the
            // PATTERN (`Box<T>`), a dependent type in non-generic code: the
            // constructor went unselected and `&null` had no pointer type.
            var gps                   = td->generic_params
            var ga                    = GenericArgs(self.sc)
            var written_args: [*Type]
            if self._short_head(d, gargs, at, &written_args) {
                // the seed of a construction that infers the rest
                // (CallTyping::construction_seed): the alias's unwritten
                // parameters stay its own
                var sd = Deduction(self.sc, &null)
                sd.keep_unbound = true
                for var i: usize = 0; i < written_args.size(); ++i {
                    sd.bind(
                        NameLookup::representative(d),
                        gps[i]->index,
                        written_args[i],
                    )
                }

                return sd.substitute(body)
            }

            if !ga.check_arity(
                d,
                self.tu.decl_name(d),
                gps,
                gargs.size(),
                true,
                arity_at,
            ) {
                self.poison_only(at)
                return &null
            }

            for var i: usize = 0; i < gargs.size(); ++i {
                var *g = gargs.get(i)
                if is_null_addr(g->ty) || g->ty->is_poisoned() {
                    self.poison_only(at)
                    return &null
                }
            }

            var args: [*Type]
            if !ga.collect(d, gps, gargs, true, &args) {
                self.poison_only(at)
                return &null
            }

            var ded             = Deduction(self.sc, &null)
            var owners: [*Decl]
            owners.push(unwrap!(d))
            var *rep? = NameLookup::representative(d)
            if rep != d {
                owners.push(unwrap!(rep))
            }

            for var o: usize = 0; o < owners.size(); ++o {
                if !ded.bind_params(owners[o], gps, args) {
                    return body
                }
            }

            var *applied? = ded.substitute(body)
            return if (applied != &null) => (applied) else => body
        }

        var *rep?                 = NameLookup::representative(d)
        var gps                   = self.tu.generic_params_of(rep)
        var args:         [*Type]
        var dep                   = false
        var written_args: [*Type]
        if written && self._short_head(rep, gargs, at, &written_args) {
            // the seed of a construction that infers the rest
            // (CallTyping::construction_seed): `P<i64>` of `class <T, U> P`
            // is P<i64, U>, U still P's own
            for var i: usize = written_args.size(); i < gps.size(); ++i {
                written_args.push(
                    unwrap!(self.sc->types->generic_param(rep, gps[i]->index, gps[i]->is_pack)),
                )
            }

            return self.sc->types->record(rep, unsafe &written_args)
        }

        if written {
            var ga = GenericArgs(self.sc)
            if !ga.check_arity(
                unwrap!(rep),
                self.tu.decl_name(rep),
                gps,
                gargs.size(),
                true,
                arity_at,
            ) {
                self.poison_only(at)
                return &null
            }

            for var i: usize = 0; i < gargs.size(); ++i {
                var *g = gargs.get(i)
                if is_null_addr(g->ty) || g->ty->is_poisoned() {
                    self.poison_only(at)
                    return &null
                }
            }

            if !ga.collect(rep, gps, gargs, true, &args) {
                self.poison_only(at)
                return &null
            }

            dep = ga.inst_dependent
        } else {
            for var i: usize = 0; i < gps.size(); ++i {
                var *gp = gps[i]
                if is_null_addr(gp) {
                    continue
                }

                dep = true
                args.push(
                    unwrap!(self.sc->types->generic_param(rep, gp->index, gp->is_pack)),
                )
            }
        }

        return self.record_at(rep, unsafe &args, dep)
    }

    /// Record `rep` (a representative) at `args`, its parameters in order
    /// and a pack flat: the registered instance, or the record over `args`
    /// itself while `dep` or an argument no instance may be formed with
    /// yet keeps it open.
    fn record_at(self, rep: *Decl?, args: unsafe *[*Type], dep_in: bool) -> *Type? {
        var dep = dep_in
        for var i: usize = 0; i < args->size(); ++i {
            if (*args)[i]->is_open_arg() || (*args)[i]->is_instantiation_dependent() {
                dep = true
            }
        }

        // `Seq<>` has no args and is still an instance
        if dep || self.tu.generic_params_of(rep).size() == 0 {
            return self.sc->types->record(rep, args)
        }

        var *e? = GenericArgs::instance(self.sc, rep, args)

        var *inst? = if (e != &null) => (e->decl) else => rep
        return self.sc->types->record(inst, args)
    }

    /// `at` is the head of the construction being typed (ctor_head) and
    /// `gargs`, positional and resolved, leave a parameter of `d` with no
    /// default unfilled: the written arguments, to `out`. False for any
    /// other list, which is checked as written; `Box<>` is a list too, one
    /// that gives nothing (R032E).
    priv fn _short_head(self,
                        d:     *Decl?,
                        gargs: FrozenList<ChainType::GenericArg>,
                        at:    *Expr,
                        out:   *[*Type]) -> bool {
        if at != self.ctor_head
            || gargs.size() == 0
            || !GenericArgs::leaves_required(d, gargs.size()) {
            return false
        }

        for var i: usize = 0; i < gargs.size(); ++i {
            var *g = gargs.get(i)
            if is_null_addr(g->ty)
                || g->ty->is_poisoned()
                || g->name_range.is_valid()
                || g->ty->canonical == &null {
                return false
            }

            out->push(unwrap!(g->ty->canonical))
        }

        return true
    }

    /// The type `d`, a type decl named on a `::` path in an expression,
    /// denotes; `written`: a list was written. With none, a generic record
    /// or alias of one where GenericArgs::bare_path_listed() holds (`Box`
    /// in `Box::sz()`, `Gin` in `Outer<i32>::Gin::sz()` or
    /// `Outer<i32>::Gin(4)`) is read as if `<>` were written, as a computed
    /// value's path reads it: R032E at `site` unless every parameter has a
    /// default. In a body of its own, with no instance before it, it is the
    /// current instance instead (GenericArgs::own_instance). Null, `at`
    /// poisoned, when the list does not fit.
    fn path_type_from_decl(self,
                           d:        *Decl?,
                           gargs:    FrozenList<ChainType::GenericArg>,
                           written:  bool,
                           not_last: bool,
                           in_inst:  bool,
                           at:       *Expr,
                           site:     SourceRange) -> *Type? {
        // The last name of a construction's head is inferred through an
        // instance too (`Outer<i32>::Gin(4)`, CallTyping::construction_seed).
        var listed = written
        if !written
            && GenericArgs::bare_path_listed(
                not_last,
                false,
                in_inst && at != self.ctor_head,
            )
            && self.needs_list(d) {
            if !in_inst {
                var *own? = self.own_instance(d, gargs, at, site)
                if own != &null {
                    return own
                }
            }

            listed = true
        }

        // `at` is the whole path: a name before its last is no construction's
        // head, and its list is checked as written
        var *head? = self.ctor_head
        if not_last {
            self.ctor_head = &null
        }

        var *t? = self.type_from_type_decl(d, gargs, listed, at, site)
        self.ctor_head = head
        return t
    }

    /// `d` is a generic class, struct or union, or a generic alias of one:
    /// the kinds whose bare name on a path is the pattern, whose
    /// parameters are in scope only inside its own body.
    fn needs_list(self, d: *Decl?) -> bool {
        var *rep? = NameLookup::representative(d)
        if rep == &null || self.tu.generic_params_of(rep).size() == 0 {
            return false
        }

        var *td? = dyn_cast<TypeAliasDecl>(unwrap!(rep))
        if td == &null {
            return GenericArgs::is_record_decl(rep)
        }

        if td->is_associated || td->aliased == &null {
            return false
        }

        var *rt? = dyn_cast_if_present<RecordType>(canon_unqual(unwrap!(td->aliased)->canonical))
        return rt != &null
            && GenericArgs::is_record_decl(
                NameLookup::representative(self.tu.pattern_of(rt->decl)),
            )
    }

    /// GenericArgs::own_instance at the typer's position: what `Self`
    /// denotes in each type body enclosing a frame (a class, an `extend`,
    /// an out-of-line member's class), as NameResolution binds `Self` and
    /// type_from_type_decl types it. A use outside any function (a field's
    /// initializer) lies in the record's range, where Self is the pattern.
    fn own_instance(self,
                    d:     *Decl?,
                    gargs: FrozenList<ChainType::GenericArg>,
                    at:    *Expr,
                    site:  SourceRange) -> *Type? {
        var selfs: [*Type]
        for var i: usize = 0; i < self.frames.size(); ++i {
            var o: *Decl? = self.frames[i].fn_decl
            while o != &null {
                var *dc? = o->semantic_dc
                o = if (dc != &null) => (dc->dc_owner) else => &null
                var t:    *Type? = null
                var *ext?        = dyn_cast_if_present<ExtensionDecl>(o)
                if ext != &null && ext->target != &null {
                    t = unwrap!(ext->target)->canonical
                } else if GenericArgs::is_record_decl(o) {
                    t = self.type_from_type_decl(o, gargs, false, at)
                }

                if t != &null {
                    selfs.push(unwrap!(t))
                }
            }
        }

        var *rep? = NameLookup::representative(d)
        if rep != &null && rep->range.contains(site.start) {
            var *t? = self.type_from_type_decl(rep, gargs, false, at)
            if t != &null {
                selfs.push(unwrap!(t))
            }
        }

        return GenericArgs::own_instance(d, selfs)
    }

    fn note_type_expr(self, e: *Expr, t: *Type?) {
        self._typeexp[e as usize as u64] = unwrap!(t)
    }

    fn note_module_expr(self, e: *Expr) {
        self._modexp.insert(e as usize as u64)
    }

    /// The type `e` denotes, or null when it is a value / unknown.
    fn denoted_type(self, e: *Expr?) -> *Type? {
        if e == &null {
            return &null
        }

        self.type_of(e, &null)
        var it = self._typeexp.find(e as usize as u64)
        if it == self._typeexp.end() {
            // A bare primitive (`u32` in `typeof T == u32`): N leaves
            // the head unbound on purpose (CallTyping: `u32(x)`); it still
            // names its builtin.
            var *id? = dyn_cast<NamedIdentExpr>(e)
            if id != &null && is_annotation(id->name.kind) && !id->is_poisoned() {
                var *b? = self.tu.builtin(builtin_for_token(id->name.kind))

                if b != &null {
                    self.note_type_expr(e, b)
                }

                return b
            }

            return &null
        }

        return it->second
    }

    /// `e`, already typed, names a type (`P`, `ns::P`, `T`, `(P)`) or is
    /// `typeof x` where a VALUE is required: an initializer, an argument,
    /// an operand, a converted value. A type-denoting expression has
    /// no type by design (finish: the callee or member base that reads it
    /// takes it from the side table), so every value consumer saw "unknown"
    /// and let it through untyped to codegen. Reported here, `e` poisoned,
    /// so the consumer propagates.
    ///
    /// `ctor_fixit` false: no `()` fix-it, for a site where `T()` would not
    /// be the value meant (`*T`, `&T`: a temporary deref'd or addressed).
    ///
    /// ### Returns
    /// reported (or already poisoned
    /// by this).
    fn reject_type_value(self, e: *Expr?, ctor_fixit: bool = true) -> bool {
        if e == &null || e->is_poisoned() || e->type_ != &null {
            return false
        }

        var *x? = self.tu.strip_parens(e)
        if x == &null {
            return false
        }

        // A module or namespace names a scope: it has no value to read.
        if self.denotes_module(x) || self.denotes_module(e) {
            var mtext = self.sc->ctx->get_spelling(e->range)
            self.sc->diag->report(
                DiagID::SC094E,
                e->range.start,
                f"'{mtext}' is a module, not a value",
            ).first(e->range, "a module is used here where a value is required")->emit()
            e->poison()
            return true
        }

        if isa<Expressions::TypeOfExpr>(x) {
            // TypeInfo (type-system.mdx) is the value form; it does not exist
            // yet. An operand that left typeof unknown is the generic's.
            if x->is_instantiation_dependent()
                && self._typeexp.find(x as usize as u64) == self._typeexp.end() {
                return false
            }

            self.sc->diag->report(
                DiagID::SC271E,
                x->range.start,
                "'typeof' as a value is a 'TypeInfo', which is not implemented yet; as a type ('var y: typeof x') it is supported",
            ).first(x->range)->emit()
            e->poison()
            return true
        }

        var t: *Type? = null
        var it        = self._typeexp.find(e as usize as u64)
        if it != self._typeexp.end() {
            t = it->second
        } else {
            // A bare primitive (`x == u32`): N leaves it unbound on
            // purpose (denoted_type), so it never reaches the side table and
            // every value consumer saw "unknown" and passed it on silently.
            var *id? = dyn_cast<NamedIdentExpr>(x)
            if id == &null || (!is_annotation(id->name.kind)) {
                return false
            }

            t = self.tu.builtin(builtin_for_token(id->name.kind))
            if t == &null {
                return false
            }
        }

        var text = self.sc->ctx->get_spelling(e->range)
        var b = self.sc->diag->report(
            DiagID::SC094E,
            e->range.start,
            f"'{text}' is a type, not a value",
        )

        b.first(e->range, "a type is used here where a value is required")
        // A Kairo record's name is one `()` away from its default-constructed
        // value, which is the likely intent (`var p = P` for `var p = P()`).
        // Anything else (a builtin, a pointer, a parameter T) has no single
        // obvious edit.
        var *c? = canon_unqual(t)
        if ctor_fixit
            && c != &null
            && isa<RecordType>(c)
            && !isa_and_present<InterfaceDecl>(cast<RecordType>(c)->decl) {
            b.insert(e->range.end, "()", f"construct a '{text}'")
        }

        b.emit()
        e->poison()
        return true
    }

    /// `e` names a type, a module or a callable where a value is required:
    /// reported once at `e` (reject_callable_value, reject_type_value), `e`
    /// poisoned. Every value consumer that receives an untyped child asks
    /// this, directly or through propagate, so none returns null with no
    /// outcome (finish). `want` is the type the value converts to, null
    /// when inferred or not known.
    fn reject_non_value(self, e: *Expr, want: *Type? = null) -> bool {
        return self.reject_callable_value(e, want) || self.reject_type_value(e)
    }

    fn denotes_module(self, e: *Expr?) -> bool {
        if e == &null {
            return false
        }

        return self._modexp.contains(e as usize as u64)
    }

    /// # chain side table

    fn new_chain_info(self, n: *ChainExpr) -> *ChainInfo {
        return self._fresh_chain((n) as usize as u64)
    }

    fn new_chain_info_for_ident(self, n: *NamedIdentExpr) -> *ChainInfo {
        return self._fresh_chain((n) as usize as u64)
    }

    /// A reset ChainInfo for `key` at a stable address. Re-typing an expr
    /// resets its existing record in place, as the by-value map did, so a
    /// pointer handed out earlier still names the live one.
    priv fn _fresh_chain(self, key: u64) -> *ChainInfo {
        var unsafe **slot = unsafe &self._chains[key]
        if !is_null_addr(*slot) {
            **slot = ChainInfo()
            return *slot
        }

        var unsafe *p = self._chain_arena.Allocate(1)
        __builtin_construct_at<ChainInfo>(unsafe (p as unsafe *u8))
        *slot = unsafe (p as *ChainInfo)
        return unsafe (p as *ChainInfo)
    }

    fn chain_info(self, n: *ChainExpr) -> *ChainInfo? {
        var it = self._chains.find((n) as usize as u64)
        if it == self._chains.end() {
            return &null
        }

        return it->second
    }

    fn ded_scratch(self) -> *Deduction {
        self._scratch_ded = Deduction(self.sc, &self.conv)
        return &self._scratch_ded
    }

    /// `f`, an `ffi "c"` function with a runtime-array parameter, read as
    /// a value at `n`. C's ABI passes such an array as its pointer alone, so
    /// only a direct call, which knows the length, can check it.
    priv fn _ffi_c_runtime_array_value(self, n: *Expr, f: *FunctionDecl) -> bool {
        if !f->is_ffi_c() {
            return false
        }

        for var i: usize = 0; i < f->params.size(); ++i {
            var *p = f->params[i]
            if is_null_addr(p) || p->type_ == &null || runtime_array_of(unwrap!(p->type_)->canonical) == &null {
                continue
            }

            self.fail(
                n,
                DiagID::SC418E,
                f"'{self.sc->ctx->get_spelling(f->name)}' takes a runtime-sized array with C's ABI, which passes no length; call it directly",
            )

            return true
        }

        return false
    }

    /// The fn-pointer canonical of a non-generic function. The receiver is
    /// not a parameter of the type; every other parameter's MODE is.
    /// `raw` false gives the `fn` value of the same signature, which a
    /// generic one's pattern is unified against when the target is a `fn`
    /// value (callable_for_targets): unify never narrows `fn` to raw.
    fn fn_pointer_type(self, f: *FunctionDecl, raw: bool = true) -> *Type? {
        var ps: [*Type]
        var ms: [ParamMode]
        for var i: usize = 0; i < f->params.size(); ++i {
            var *p = f->params[i]
            if is_null_addr(p) || p->is_self {
                continue
            }

            if p->type_ == &null || unwrap!(p->type_)->canonical == &null {
                return &null
            }

            // a function type has no top-level cv on its parameters ([dcl.fct]/5)
            ps.push(unwrap!(canon_unqual(unwrap!(p->type_)->canonical)))
            ms.push(p->mode)
        }

        var *r0? = self.fn_return_type(f)
        if r0 == &null {
            return &null
        }

        // A generator with a declared set returns the handle that carries
        // it, and its call cannot panic: the value's type has no set.
        var *r?    = panic_gen_handle(&self.tu, f, r0)
        var panics = f->is_panic() && r == r0

        // The effect is part of the type (Compiler/Spec/Panic.md#declared-sets): the DECLARED set.
        // A bare `panic` function's set is inferred only past the Typed
        // barrier, so its value type carries `panic` with no set here, and
        // PanicEffectChecking rejects such a function used as a value.
        var pset: [*Type]
        if panics {
            canonical_set(
                &self.tu,
                &unwrap!(panic_home(f))->panic_set,
                &pset,
            )
        }

        // A named function is a function pointer: the raw `unsafe fn`, which
        // widens to a `fn` value wherever one is wanted (Conversion).
        // Its calling convention is part of that type (either link of the
        // chain may carry it; RedeclMerge holds them to one).
        var cc = f->call_conv
        if cc == 0 && f->canonical_decl() != &null {
            cc = f->canonical_decl()->call_conv
        }

        return self.sc->types->func(
            &ps,
            unsafe &ms,
            r,
            panics,
            unsafe &pset,
            raw,
            cc,
        )
    }

    /// The fn-pointer canonical of generic `f`'s instance at the arguments
    /// `gl` names (`pick<i32>` as a value): fn_pointer_type over the
    /// signature with every parameter bound. Null, so the name stays a
    /// callable, unless every generic parameter is given positionally and is
    /// a type: a pack's or a value parameter's argument is not modelled
    /// here, and a partial list leaves the rest to a call's deduction.
    fn generic_fn_value_type(self,
                             f:  *FunctionDecl,
                             gl: *FrozenList<ChainType::GenericArg>) -> *Type? {
        if is_null_addr(gl) || gl->size() == 0 || gl->size() != f->generic_params.size() {
            return &null
        }

        var *rep? = NameLookup::representative(f)
        var sub   = Substitution(self.sc)
        for var i: usize = 0; i < gl->size(); ++i {
            var *gp = f->generic_params[i]
            var *ga = gl->get(i)
            if is_null_addr(gp) || gp->is_pack || gp->is_const_param {
                return &null
            }

            if ga->name_range.start.is_valid() {
                return &null
            }

            if is_null_addr(ga->ty) || ga->ty->canonical == &null {
                return &null
            }

            sub.bind(rep, gp->index, ga->ty->canonical)
        }

        var ps: [*Type]
        var ms: [ParamMode]
        for var i: usize = 0; i < f->params.size(); ++i {
            var *p = f->params[i]
            if is_null_addr(p) || p->is_self {
                continue
            }

            if p->type_ == &null || unwrap!(p->type_)->canonical == &null {
                return &null
            }

            var *pt? = sub.substitute(unwrap!(p->type_)->canonical)
            if pt == &null {
                return &null
            }

            ps.push(unwrap!(canon_unqual(pt)))
            ms.push(p->mode)
        }

        var *r0? = self.fn_return_type(f)
        if r0 == &null {
            return &null
        }

        // fn_pointer_type's rule: a generator with a declared set returns
        // its handle and has no set; one naming the parameters is read at
        // the arguments with the rest of the result.
        var *h0?   = panic_gen_handle(&self.tu, f, r0)
        var panics = f->is_panic() && h0 == r0
        var *r?    = panic_yield_canonical(&self.tu, sub.substitute(h0))
        if r == &null {
            return &null
        }

        var pset0: [*Type]
        var pset:  [*Type]
        if panics {
            canonical_set(
                &self.tu,
                &unwrap!(panic_home(f))->panic_set,
                &pset0,
            )
        }

        for var i: usize = 0; i < pset0.size(); ++i {
            var *e? = sub.substitute(pset0[i])
            if e == &null {
                return &null
            }

            pset.push(e)
        }

        var cc = f->call_conv
        if cc == 0 && f->canonical_decl() != &null {
            cc = f->canonical_decl()->call_conv
        }

        return self.sc->types->func(
            &ps,
            unsafe &ms,
            r,
            panics,
            unsafe &pset,
            true,
            cc,
        )
    }

    /// `e` came back as a callable with no type: a generic function short
    /// of its arguments, an overload set or a method (finish).
    fn names_callable(self, e: *Expr?) -> bool {
        if e == &null || e->is_poisoned() || e->type_ != &null || e->is_instantiation_dependent() {
            return false
        }

        var it = self._chains.find(e as usize as u64)
        return it != self._chains.end() && it->second->callable_cands.size() > 0
    }

    /// The parameter of `f` that takes argument `pos`, as its canonical, or
    /// null past the last one. `skip_self`: a receiver is bound apart, so
    /// argument 0 is the first parameter after `self`.
    fn param_target(self, f: *FunctionDecl, pos: usize, skip_self: bool) -> *Type? {
        var k: usize = 0
        for var i: usize = 0; i < f->params.size(); ++i {
            var *p = f->params[i]
            if is_null_addr(p) || (skip_self && p->is_self) {
                continue
            }

            if k == pos {
                return if (p->type_ != &null) => (unwrap!(p->type_)->canonical) else => &null
            }

            k += 1
        }

        return &null
    }

    /// [over.over], [temp.deduct.funcaddr]: `e` names a Kairo generic
    /// function, or a C++ function template or overload set at a raw
    /// function pointer, where a value of a type in `targets` is wanted: a
    /// declared variable, a `return`, an assignment, a parameter (`take(
    /// two)`, as `cout << endl` passes endl to `operator<<(basic_ostream&
    /// (*)(basic_ostream&))`). The member some target picks is bound, a
    /// generic one's instance registered from the arguments the target
    /// deduced, and `e` typed as that member's function pointer, which is
    /// returned. Null, `e` left a callable for its consumer to refuse
    /// (SC094E), when the targets pick no member or two different ones.
    fn callable_for_targets(self, e: *Expr?, targets: *[*Type]) -> *Type? {
        if e == &null || !self.names_callable(e) {
            return &null
        }

        var pick:   *Decl?  = null
        var picked: *Type?  = null
        var iargs:  [*Type]
        for var i: usize = 0; i < targets->size(); ++i {
            var d:  *Decl?  = null
            var da: [*Type]
            var *t?         = self._callable_for_target(unwrap!(e), (*targets)[i], &d, &da)
            if t == &null {
                continue
            }

            if pick != &null && NameLookup::representative(pick) != NameLookup::representative(d) {
                return &null
            }

            // Two instances of one Kairo generic: no target is preferred.
            if picked != &null && picked != t && !decl_is_imported(d) {
                return &null
            }

            pick   = d
            picked = t
            iargs.clear()
            for var k: usize = 0; k < da.size(); ++k {
                iargs.push(da[k])
            }
        }

        if pick == &null {
            return &null
        }

        // A Kairo generic's instance is Kairo's to decide and to spell
        // (EmitIR, from value_instance); an imported template's arguments
        // are C++'s to deduce from the same target, as for a call.
        var inst: *InstanceEntry? = null
        var *pf?                  = dyn_cast_if_present<FunctionDecl>(pick)
        if pf != &null && pf->generic_params.size() > 0 && !decl_is_imported(pf) {
            inst = self.sc->instances->instance_for(
                NameLookup::representative(pick),
                unsafe &iargs,
                self.sc->ctx->fid,
                NameLookup::ctx_of(pick),
            )

            if inst == &null {
                return &null
            }
        }

        // Promoted as a call promotes its callee: EmitIR names the member
        // bound here.
        var *x?  = self.tu.strip_parens(e)
        var *id? = dyn_cast_if_present<NamedIdentExpr>(x)
        if id != &null {
            id->resolved_decl  = pick
            id->candidate_cell = &null
            id->value_instance = inst
        }

        var *ch? = dyn_cast_if_present<ChainExpr>(x)
        if ch != &null && ch->steps.size() > 0 {
            var *st = ch->steps.get(ch->steps.size() - 1)
            st->resolved_decl  = pick
            st->candidate_cell = &null
            st->value_instance = inst
        }

        // A paren around it was a callable too (propagate): each level is
        // the value now.
        var *cur? = e
        while cur != &null {
            cur->value_category = Expr::ValueCategory::RValue
            self.finish(unwrap!(cur), picked)
            if cur == x || !isa<Expressions::ParenExpr>(cur) {
                break
            }

            cur = cast<Expressions::ParenExpr>(unwrap!(cur))->inner
        }

        return picked
    }

    /// `e` names one Kairo generic function, and every type in `targets` is a
    /// raw function pointer that leaves a generic argument of it unbound. C++
    /// deduces no more from such a pointer than Kairo does, so a C++ call
    /// cannot take the name.
    fn underdeduced_at(self, e: *Expr?, targets: *[*Type]) -> bool {
        if targets->size() == 0 || !self.names_callable(e) {
            return false
        }

        var it = self._chains.find(unwrap!(e) as usize as u64)
        if it->second->callable_cands.size() != 1 {
            return false
        }

        var *f? = dyn_cast<FunctionDecl>(it->second->callable_cands[0])
        if f == &null || f->is_method() || f->generic_params.size() == 0 || decl_is_imported(f) {
            return false
        }

        var *pat? = self.fn_pointer_type(unwrap!(f), true)
        if pat == &null {
            return false
        }

        for var i: usize = 0; i < targets->size(); ++i {
            var *tf? = dyn_cast_if_present<FunctionPointerType>(
                canon_unqual(peel_ref((*targets)[i])),
            )

            if tf == &null || !tf->is_raw || tf->is_unprototyped || tf->is_dependent() {
                return false
            }

            var *ded = self.ded_scratch()
            if ded->unify(pat, tf, true) == ImplicitRank::None || ded->is_complete(f) {
                return false
            }
        }

        return true
    }

    /// callable_for_targets with the one target `to`: what a value
    /// converted to `to` (check_convertible, an assignment) is typed as.
    fn callable_for_target(self, e: *Expr?, to: *Type?) -> *Type? {
        if to == &null {
            return &null
        }

        var targets: [*Type]
        targets.push(unwrap!(to))
        return self.callable_for_targets(e, &targets)
    }

    /// callable_for_targets for one target: the member of `e`'s set a
    /// value of type `target` takes, a generic one's arguments deduced from
    /// it (`iargs`, empty for a non-generic member). A raw `unsafe fn`
    /// target (a C or C++ parameter) takes a member of exactly its type; a
    /// `fn` value takes one whose pointer converts to it. A Kairo set is
    /// picked from at either target, a C or C++ one only at a raw one.
    /// [over.over]/5: a non-generic match beats every generic one; two
    /// matches of one kind are ambiguous (null). Returns the member's raw
    /// function pointer type, the type a named function has.
    priv fn _callable_for_target(self,
                                 e:            *Expr,
                                 target:       *Type?,
                                 @inout pick:  *Decl?,
                                 @inout iargs: [*Type]) -> *Type? {
        var *tf? = dyn_cast_if_present<FunctionPointerType>(
            canon_unqual(peel_ref(target)),
        )

        if tf == &null || tf->is_unprototyped || tf->is_dependent() {
            return &null
        }

        var raw = tf->is_raw
        var it  = self._chains.find(e as usize as u64)
        if it == self._chains.end() {
            return &null
        }

        var *cands        = &it->second->callable_cands
        var found: *Type? = null
        // set once `found` is a non-generic member: generic ones lose to it
        var plain = false
        for var i: usize = 0; i < cands->size(); ++i {
            var *f? = dyn_cast<FunctionDecl>((*cands)[i])
            if f == &null || f->is_method() {
                return &null
            }

            // a C or C++ set is only a raw pointer parameter's to pick from
            if decl_is_imported(f) && !raw {
                return &null
            }

            var gen = f->generic_params.size() > 0
            if gen && plain {
                continue
            }

            var *ft? = self.fn_pointer_type(unwrap!(f))
            if ft == &null {
                continue
            }

            var fa: [*Type]
            if f->generic_params.size() > 0 {
                // [temp.deduct.funcaddr]: P is the generic's function type,
                // A the target's; the deduced instance must be A itself, or
                // convert to it when A is a `fn` value.
                var *pat? = self.fn_pointer_type(unwrap!(f), raw)
                if pat == &null {
                    continue
                }

                var *ded = self.ded_scratch()
                if ded->unify(pat, tf, true) == ImplicitRank::None {
                    continue
                }

                ded->fill_ffi_defaults(f)
                if !ded->is_complete(f) {
                    continue
                }

                if !decl_is_imported(f) && !ded->bound_args(unwrap!(f), &fa) {
                    continue
                }

                ft = canon_unqual(ded->substitute(ft))
                if ft == &null {
                    continue
                }
            }

            if raw && ft != tf {
                var *nf? = dyn_cast<FunctionPointerType>(ft)
                if nf == &null
                    || self.conv.name_rank(f, unwrap!(nf), unwrap!(tf)) == ImplicitRank::None {
                    continue
                }
            }

            if !raw && self.conv.implicit(ft, tf) == ImplicitRank::None {
                continue
            }

            // a non-generic match drops the generic one found before it
            if found != &null && (gen || plain) {
                var *had? = NameLookup::representative(pick)
                if had != NameLookup::representative(f) {
                    // C++ overloads of one Kairo type, by `noexcept` alone:
                    // the target is the type of the one that asks for none
                    if ft != found || gen || !decl_is_imported(f) || !decl_is_imported(had) {
                        return &null
                    }

                    if ExprTyper::_takes_noexcept(f) {
                        continue
                    }

                    if !ExprTyper::_takes_noexcept(cast<FunctionDecl>(unwrap!(had))) {
                        return &null
                    }
                }
            }

            plain = !gen
            pick  = f
            found = ft
            iargs.clear()
            for var k: usize = 0; k < fa.size(); ++k {
                iargs.push(fa[k])
            }
        }

        return found
    }

    priv static fn _takes_noexcept(f: *FunctionDecl) -> bool {
        for var i: usize = 0; i < f->params.size(); ++i {
            if f->params[i]->cxx_noexcept_fn {
                return true
            }
        }

        return false
    }

    /// `e` is a callable every candidate of which is a method: it needs an
    /// object, and no target supplies one, so it is no value anywhere.
    fn names_method(self, e: *Expr?) -> bool {
        if !self.names_callable(e) {
            return false
        }

        var it = self._chains.find(unwrap!(e) as usize as u64)
        for var i: usize = 0; i < it->second->callable_cands.size(); ++i {
            var *f? = dyn_cast<FunctionDecl>(it->second->callable_cands[i])
            if f == &null || !f->is_method() {
                return false
            }
        }

        return true
    }

    /// `child` came back as a callable, not a value, where its parent needs
    /// a value: an operand, a cast's source. A callable has no type
    /// by design (finish), and every such parent returned null with no
    /// diagnostic, which finish() reported as an internal error. A function
    /// with a type (a plain function, a generic one's instance) never gets
    /// here.
    ///
    /// `want` is the type the value converts to, null when not known.
    ///
    /// ### Returns
    /// reported.
    fn reject_callable_value(self, child: *Expr, want: *Type? = null) -> bool {
        if !self.names_callable(child) {
            return false
        }

        var it   = self._chains.find(child as usize as u64)
        var text = self.sc->ctx->get_spelling(child->range)
        var *f?  = dyn_cast<FunctionDecl>(it->second->callable_cands[0])
        var msg  = f"'{text}' is a function, not a value here; call it"
        var gen  = false
        if it->second->callable_cands.size() == 1
            && f != &null
            && !f->is_method()
            && f->generic_params.size() > 0 {
            msg = f"'{text}' is a generic function; it is a value only as one instance, with every generic argument written"
            gen = true
        } else if it->second->callable_cands.size() > 1 {
            msg = f"'{text}' names an overloaded function, not a value; call it"
        }

        var b = self.sc->diag->report(
            DiagID::SC094E,
            child->range.start,
            msg.copy(),
        )

        b.first(child->range)
        // `var k: i32 = s.len` / an overload set where exactly one candidate
        // takes no arguments and returns what `want` takes: the call is the
        // likely intent. With `want` unknown (`var m = s.len`) the method
        // itself may be meant, and a function-typed `want` takes the
        // function, which no result converts to: no edit for either. A
        // generic one still needs its arguments written.
        if !gen && want != &null {
            var nzero: usize = 0
            for var k: usize = 0; k < it->second->callable_cands.size(); ++k {
                var *z? = dyn_cast<FunctionDecl>(it->second->callable_cands[k])
                if z == &null || z->generic_params.size() > 0 || z->return_type == &null {
                    continue
                }

                if !decl_takes_no_args(unwrap!(z)) {
                    continue
                }

                if self.conv.implicit(unwrap!(z->return_type)->canonical, want) != ImplicitRank::None {
                    nzero += 1
                }
            }

            if nzero == 1 {
                b.insert(child->range.end, "()", "call it")
            }
        }

        // Three notes at most: a C++ overload set (`cxx::std::abs`) has a
        // candidate per header overload, and the error is the same at each.
        var i: usize = 0
        while i < it->second->callable_cands.size() && i < 3 {
            var *c? = dyn_cast<FunctionDecl>(it->second->callable_cands[i])

            i = i + 1
            // An operator has no name token to point at (FunctionDecl::name).
            if c == &null || c->is_operator || !c->name.range.is_valid() {
                continue
            }

            var nm = self.sc->ctx->get_spelling(c->name.range)
            if gen {
                var n    = c->generic_params.size()
                var noun = if (n == 1) => ("generic parameter") else => ("generic parameters")
                b.note(
                    c->name.range.start,
                    f"'{nm}' is declared here with {n} {noun}; write its arguments, as in '{nm}<...>'",
                )->child_first(c->name.range)
            } else {
                b.note(c->name.range.start, f"'{nm}' is declared here")->child_first(
                    c->name.range,
                )
            }
        }

        b.emit()
        child->poison()
        return true
    }

    /// # outcomes

    fn fail(self, e: *Expr?, id: DiagID, const msg: string) {
        self.fail_needing_bool(e, id, msg, &null)
    }

    /// `fail`, where a bool was needed from `operand`: when that is a
    /// comparison whose declared operator returns another type, the note
    /// names the operator, since the use alone does not show why.
    fn fail_needing_bool(self, e: *Expr?, id: DiagID, const msg: string, operand: *Expr?) {
        if e == &null {
            return
        }

        if !e->is_poisoned() {
            var b = self.sc->diag->report(id, e->range.start, msg.copy())
            b.first(e->range)
            self.note_comparison_result(&b, operand)
            b.emit()
        }

        e->poison()
    }

    /// The declared operator `e` calls when `e` is a comparison and that
    /// operator's result is no bool (a comparison returns whatever its
    /// operator declares), else null. A derived comparison is a bool. Kairo
    /// operators only.
    fn non_bool_comparison(self, e: *Expr?) -> *FunctionDecl? {
        var *c? = dyn_cast_if_present<Expressions::BinaryOperatorExpr>(
            self.tu.strip_parens(e),
        )

        if c == &null
            || c->op_rewrite != Expressions::OpRewrite::None
            || c->type_ == &null
            || self.tu.is_bool(c->type_) {
            return &null
        }

        // An imported operator keeps C++'s rules (its result may convert,
        // and C++ may declare `operator&&` on it): not this note's case.
        var *f? = dyn_cast_if_present<FunctionDecl>(c->resolved_op)
        if f == &null
            || !f->is_operator
            || decl_is_imported(f)
            || !OperatorFacts::is_comparison(OperatorFacts::op_kind(f)) {
            return &null
        }

        return f
    }

    /// A note at the operator non_bool_comparison finds for `e`, if any.
    fn note_comparison_result(self, b: *DiagBuilder, e: *Expr?) {
        var *f? = self.non_bool_comparison(e)
        if f == &null {
            return
        }

        var sym = OperatorFacts::symbol(unwrap!(f))
        var ts  = self.tu.str(unwrap!(self.tu.strip_parens(e))->type_)
        b->note(
            f->range.start,
            f"'op {sym}' is declared here returning '{ts}'; a comparison is a 'bool' only when its operator returns one",
        )->child_first(f->range)
    }

    fn warn(self, e: *Expr?, id: DiagID, const msg: string) {
        if e == &null {
            return
        }

        self.sc->diag->report(id, e->range.start, msg.copy()).first(e->range)->emit()
    }

    /// `e` asks a bounds-checked parameter `gp` (TypeUtil::checked_param)
    /// for something only a bound can grant (Compiler/Spec/Generics.md#decisions): an operator, a
    /// conversion, an interpolation. `msg` says what and which requirement
    /// would grant it. R051E when `gp` has no bound at all (R051's "not its
    /// operators"); R025E when it has bounds and none declares it (the
    /// bounds are the scope, and the scope was searched). The note points at
    /// the parameter, which is where the fix goes. No fix-it: which
    /// interface should carry the requirement is the author's call.
    fn needs_bound(self, e: *Expr?, gp: *Decl, bounded: bool, const msg: string) {
        if e == &null {
            return
        }

        if e->is_poisoned() {
            return
        }

        // A branch under `typeof T == X` drops its diagnostics, each instance
        // checks the one it takes: a poison nothing reported ICEs in codegen.
        if self.sc->diag->is_suppressed() {
            self.mark_unknown(e)
            return
        }

        report_needs_bound(self.sc, e->range, gp, bounded, msg)
        e->poison()
    }

    // StmtTyping is a CRTP base, and a member call on a list field through
    // self.dyn() does not reach the backend: it pushes and pops through these
    pub fn enter_eval_cond(self, cond: *Expr) {
        self.eval_conds.push(cond)
    }

    pub fn leave_eval_cond(self) {
        self.eval_conds.pop()
    }

    /// The innermost enclosing `eval if` condition that tests `g`, else null.
    fn enclosing_eval_cond(self, g: *GenericParamDecl) -> *Expr? {
        var i: usize = self.eval_conds.size()
        while i > 0 {
            i -= 1
            if eval_cond_tests_param(self.eval_conds[i], g) {
                return self.eval_conds[i]
            }
        }

        return &null
    }

    /// The R051N notes of an R051E on `gp`, a parameter with no bound, for
    /// a use typed here.
    fn no_bound_note(self, b: *DiagBuilder, gp: *Decl) {
        note_no_bound(self.sc, b, gp, "")
    }

    /// `e` is a function where a value of `want` is expected, and calling
    /// it with no arguments (defaults filling the rest) gives one: `if
    /// ready`, `requires A || f<T>`, `var b: bool = f`
    /// (Conversion::uncalled_fn_name). Every such site reports this one error, with the
    /// `()` fix-it, in place of its own type mismatch. False, and nothing
    /// reported, when `e` is no such function.
    fn uncalled_fn(self, e: *Expr?, want: *Type?) -> bool {
        var *xn? = self.conv.uncalled_fn_name(e, want)
        if xn == &null {
            return false
        }

        var *x = unwrap!(xn)
        // An overload set names functions too; a variable, a field or any
        // other value only holds one.
        var *d?  = self.tu.name_decl(x)
        var set  = false
        var *id? = dyn_cast<NamedIdentExpr>(x)
        if id != &null {
            set = id->candidate_cell != &null
        }

        var *ch? = dyn_cast<ChainExpr>(x)
        if ch != &null && ch->steps.size() > 0 {
            var *st = ch->steps.get(ch->steps.size() - 1)
            set = st->name != &null && unwrap!(st->name)->candidate_cell != &null
        }

        var text = self.sc->ctx->get_spelling(x->range)
        var what = if (set || isa_and_present<FunctionDecl>(d)) => ("is a function")
                   else => "holds a function"
        var b = self.sc->diag->report(
            DiagID::SC493E,
            x->range.start,
            f"'{text}' {what}; did you mean to call it?",
        )

        b.first(x->range)
        b.insert(x->range.end, "()", "call it")
        if d != &null {
            b.note(
                d->range.start,
                named_declared_here(self.tu.decl_name(unwrap!(d))),
            )->child_first(decl_name_tok(d).range)
        }

        b.emit()
        unwrap!(e)->poison()
        return true
    }

    /// Poison without a diagnostic: the child already reported.
    /// `T<i32>` / `T<>`: a generic param takes no arguments, in an expression
    /// as in a type position (the parser keeps the list, T is generic to it).
    /// reports R032E and returns true when `id` writes a list; the caller
    /// poisons its own node, the name or the call through it.
    fn refuse_param_arg_list(self, id: *NamedIdentExpr, d: *Decl) -> bool {
        if !id->has_arg_list() {
            return false
        }

        var ga = GenericArgs(self.sc)
        ga.check_arity(
            d,
            self.tu.decl_name(d),
            self.tu.generic_params_of(d), // none: a parameter's own list is empty
            id->generic_args.size(),
            true,
            id->range,
        )

        return true
    }

    fn poison_only(self, e: *Expr?) {
        if e != &null {
            e->poison()
        }
    }

    /// LowerSynth::unwraps_in_place, for OperatorTyping: its file importing
    /// LowerSynth would put LaneRules' types below their first use.
    fn unwraps_in_place(self, e: *Expr) -> bool {
        return LowerSynth::unwraps_in_place(e)
    }

    /// LowerSynth::unwraps_by_binding, for the same reason.
    fn unwraps_by_binding(self, e: *Expr) -> bool {
        return LowerSynth::unwraps_by_binding(self.sc, e)
    }

    fn mark_unknown(self, e: *Expr?) {
        if e == &null {
            return
        }

        e->expr_flags.set(Expr::ExprFlags::IsInstantiationDependent)
    }

    /// A use `e` of `decl` left with no type (var_type, or a call's result
    /// type): poisoned when its declaration failed (decl itself, its written
    /// type, or what its type is inferred from: a variable's initializer,
    /// an expression-bodied fn's body; that error is already out), else
    /// unknown, typed per instance. Errored alone can't tell them apart: a
    /// demand-typed duck local ends Errored too. True when poisoned.
    fn mark_untyped_use(self, e: *Expr?, decl: *Decl) -> bool {
        var failed = decl->is_poisoned()
        if isa<VariableDecl>(decl) {
            var *v = cast<VariableDecl>(decl)
            failed = failed
                || (v->type_ != &null && unwrap!(v->type_)->is_poisoned())
                || (v->init != &null && unwrap!(v->init)->is_poisoned())
        } else if isa<FunctionDecl>(decl) {
            var *f = cast<FunctionDecl>(decl)
            failed = failed || self.inferred_return_failed(f->return_type, f->body_expr, false)
        }

        if failed {
            self.poison_only(e)
        } else {
            self.mark_unknown(e)
        }

        return failed
    }

    /// An inferred return type failed: none is written (`written` null) and
    /// what it is inferred from is reported, the expression body or a
    /// returned value of a closure's block (`value_reported`). The error is
    /// already out; the fn's or closure's uses are poisoned, never void.
    fn inferred_return_failed(self,
                              written:        *Type?,
                              body_expr:      *Expr?,
                              value_reported: bool) -> bool {
        return written == &null && (value_reported || (body_expr != &null && unwrap!(body_expr)->is_poisoned()))
    }

    /// Lift a child's poison / unknown onto `e`. True when `e` cannot be typed.
    fn propagate(self, e: *Expr, child: *Expr?) -> bool {
        if child == &null {
            return false
        }

        if child->is_poisoned() {
            e->poison()
            return true
        }

        // A callable read as a value. A paren is no consumer: it is
        // a callable too (a callee `(f)` is one), and its parent asks.
        if isa<Expressions::ParenExpr>(e) {
            var ci = self._chains.find(child as usize as u64)
            if child->type_ == &null
                && ci != self._chains.end()
                && ci->second->callable_cands.size() > 0 {
                var *info = ci->second // before the insert below moves the buckets.
                self._chains[e as usize as u64] = info
            }
        } else if self.reject_non_value(child) {
            e->poison()
            return true
        }

        if child->type_ == &null && child->is_instantiation_dependent() {
            self.mark_unknown(e)
            return true
        }

        if child->is_dependent() {
            e->expr_flags.add_all(child->expr_flags)
        }

        return false
    }

    fn is_lvalue(self, e: *Expr) -> bool {
        var *x? = self.tu.strip_parens(e)
        if x == &null {
            return false
        }

        return x->value_category == Expr::ValueCategory::LValue
    }

    /// `e`, accepted into `to`, converts through a user `@implicit op as`:
    /// record which (SemaContext::implicit_convs), for FnPurityCheck and for
    /// ImplicitConvLowering, which writes the call where C++ cannot find it
    /// (an extension's operator) or `e` is a temporary. The identity and every
    /// builtin rung leave it. A source other than a record has no member: only
    /// an extension can convert it, and only where no builtin rung does.
    priv fn _note_implicit_op(self, e: *Expr, from: *Type, to: *Type) {
        var *fu? = self.tu.as_value(from)
        var *tv? = self.tu.as_value(to)
        if fu == &null || tv == &null || fu == tv {
            return
        }

        if !isa<RecordType>(fu) && self.conv.implicit_builtin(fu, tv) != ImplicitRank::None {
            return
        }

        var all: [*FunctionDecl]
        self.conv.implicit_ops(fu, tv, &all)
        if all.size() == 0 {
            return
        }

        self.sc->implicit_convs[e as usize as u64] = all[0]
        // A builtin rung that also takes the value there (`T -> T?`) is the
        // one applied; the lowering writes a call only for the user rung.
        if self.conv.implicit_builtin(fu, tv) == ImplicitRank::None {
            self.flow.converted(e, all[0])
            self.sc->implicit_conv_targets[e as usize as u64] = unwrap!(canon_unqual(tv))
            var *inst? = self.conversion_instance(all[0], fu)
            if inst != &null {
                self.sc->implicit_conv_instances[e as usize as u64] = unwrap!(inst)
            }
        }

        self.report_ambiguous_conversion(e->range, fu, tv, &all)
    }

    /// A value C's `...` cannot carry: one the backend cannot copy as its
    /// bytes (not trivially copyable, or not trivially destroyed). Reported
    /// with the way the type offers to a pointer: its one `@implicit op as`
    /// to a pointer, spelled through the one public no-argument const method
    /// returning the same pointee when there is one, else as the cast. A
    /// dependent type has no answer before its instance.
    fn reject_c_vararg_value(self, e: *Expr, ty: *Type?, at: SourceRange) -> bool {
        var *t? = canon_unqual(self.tu.as_value(ty))
        if !no_c_value_form(self.sc, t, CValueAt::Tail) {
            return false
        }

        var tn                   = self.tu.str(t)
        var conv: *FunctionDecl? = self._sole_pointer_conv(unwrap!(self.tu.as_value(ty)))
        var get: *FunctionDecl? = if (conv != &null) => (self._pointer_getter(unwrap!(t), unwrap!(conv))) else => &null
        var hint: string = "pass one of its fields or a pointer to it"
        if get != &null {
            hint = f"pass its pointer with '.{self.tu.decl_name(unwrap!(get))}()'"
        } else if conv != &null {
            hint = f"pass its pointer with 'as {self.tu.str(unwrap!(conv)->return_type)}'"
        }

        var b = self.sc->diag->report(
            DiagID::SC245E,
            at.start,
            f"a '{tn}' cannot pass through C's '...'; {hint}",
        )

        b.first(at)
        if conv != &null {
            var wrap         = needs_parens_before_postfix(e, get != &null)
            var open: string = if (wrap) => ("(") else => ""
            var shut: string = if (wrap) => (")") else => ""
            if get != &null {
                if wrap {
                    b.insert(at.start, open, "parenthesize the argument")
                }

                b.insert(
                    at.end,
                    shut + f".{self.tu.decl_name(unwrap!(get))}()",
                    "pass the pointer the class gives",
                )
            } else {
                b.insert(at.start, "(" + open, "convert the argument")
                b.insert(
                    at.end,
                    shut + f" as {self.tu.str(unwrap!(conv)->return_type)})",
                    "pass the pointer the class converts to",
                )
            }
        }

        // The containers and the tuple are the language's own records:
        // their declaration says nothing the message does not.
        var *d? = self.tu.record_decl(t)
        if d != &null
            && !self.tu.is_vector_like(t)
            && !self.tu.is_map_like(t)
            && !self.tu.is_set_like(t)
            && !self.tu.is_tuple(t) {
            b.note(
                unwrap!(d)->range.start,
                named_declared_here(self.tu.decl_name(unwrap!(d))),
            )->child_first(decl_name_tok(d).range)
        }

        b.emit()
        return true
    }

    /// The one `@implicit op as` of `t` whose result is a pointer, or null
    /// when there is none or more than one. A result that depends on a
    /// generic parameter is left out: no pointer type can be spelled for it.
    priv fn _sole_pointer_conv(self, t: *Type) -> *FunctionDecl? {
        var all: [*FunctionDecl]
        self.conv.implicit_ops(t, &null, &all)
        var one: *FunctionDecl? = null
        var n:   usize          = 0
        for var i: usize = 0; i < all.size(); ++i {
            var *rt? = all[i]->return_type
            if rt == &null || rt->canonical == &null || unwrap!(rt->canonical)->is_dependent() {
                continue
            }

            if self.tu.pointee(rt->canonical) != &null {
                one = all[i]
                ++n
            }
        }

        return if (n == 1) => (one) else => &null
    }

    /// The one public no-argument const method of `t` (not an operator,
    /// not generic) that returns a pointer to what `conv`'s pointer points
    /// at, cv aside; null when there is none or more than one.
    priv fn _pointer_getter(self, t: *Type, conv: *FunctionDecl) -> *FunctionDecl? {
        var *want? = canon_unqual(self.tu.pointee(unwrap!(conv->return_type)->canonical))
        var ms                  = decl_methods(self.tu.record_decl(t))
        var one: *FunctionDecl? = null
        var n:   usize          = 0
        for var i: usize = 0; i < ms.size(); ++i {
            var *m? = ms[i]
            if m == &null
                || m->is_poisoned()
                || m->is_operator
                || !m->is_public()
                || !m->is_const()
                || m->generic_params.size() > 0
                || m->return_type == &null
                || unwrap!(m->return_type)->canonical == &null {
                continue
            }

            var args: usize = 0
            for var k: usize = 0; k < m->params.size(); ++k {
                if !is_null_addr(m->params[k]) && !m->params[k]->is_self {
                    ++args
                }
            }

            if args == 0 && canon_unqual(self.tu.pointee(unwrap!(m->return_type)->canonical)) == want {
                one = m
                ++n
            }
        }

        return if (n == 1) => (one) else => &null
    }

    /// The registered instance of `f`, an `op as` of a generic extension
    /// (`extend <T> [T]`), for a source of type `from`: its arguments are
    /// what `from` gives the extension's parameters. ExtensionLowering
    /// spells the call's template arguments from it. Null when `f`'s
    /// extension is not generic. Formed here and not by typing a call: the
    /// result of one that names a C++ template with a defaulted argument
    /// left out (`-> cxx::std::vector<T>`) is not a type Sema can form, and
    /// a call typed that way registers nothing.
    fn conversion_instance(self, f: *FunctionDecl, from: *Type) -> *InstanceEntry? {
        var *ext? = decl_extension_of(f)
        if ext == &null || ext->generic_params.size() == 0 || f->generic_params.size() > 0 {
            return &null
        }

        var args: [*Type?]
        if !self.conv.extension_binds(f, canon_unqual(from), &args) {
            return &null
        }

        var bound: [*Type]
        for var i: usize = 0; i < args.size(); ++i {
            bound.push(unwrap!(args[i]))
        }

        return self.sc->instances->instance_for(
            NameLookup::representative(f),
            unsafe &bound,
            self.sc->ctx->fid,
            NameLookup::ctx_of(f),
        )
    }

    /// SC340E when `ops`, every `op as` that takes `from` to `to` in
    /// lookup order, come from more than one place: the type's body and an
    /// extension, or two extensions. Nothing ranks one above another, and a
    /// member is never silently replaced by an extension a file happens to
    /// import. A `const self` / `self` pair of one place is one conversion.
    /// True when it reported.
    fn report_ambiguous_conversion(self,
                                   at:   SourceRange,
                                   from: *Type,
                                   to:   *Type,
                                   ops:  *[*FunctionDecl]) -> bool {
        if ops->size() < 2 {
            return false
        }

        var *a                = (*ops)[0]
        var b: *FunctionDecl? = null
        for var i: usize = 1; i < ops->size(); ++i {
            var *o = (*ops)[i]
            // An inherited member is hidden by the type's own, as any member is.
            if decl_extension_of(o) == &null && decl_extension_of(a) == &null {
                continue
            }

            if decl_extension_of(o) != decl_extension_of(a) {
                b = o
                break
            }
        }

        if b == &null {
            return false
        }

        var d = self.sc->diag->report(
            DiagID::SC340E,
            at.start,
            f"the conversion from '{self.tu.str(from)}' to '{self.tu.str(to)}' is ambiguous: {self._conv_homes(a, b)} both declare it",
        )

        d.first(at)
        d.note(
            DiagCode(DiagID::SC340N),
            a->range.start,
            "one 'op as' is declared here",
        )->child_first(a->range)

        d.note(
            DiagCode(DiagID::SC340N),
            b->range.start,
            "another is declared here",
        )->child_first(b->range)

        d.emit()
        return true
    }

    /// Where the two operators report_ambiguous_conversion names are
    /// declared, as the subject of its message.
    priv fn _conv_homes(self, a: *FunctionDecl, b: *FunctionDecl) -> string {
        if decl_extension_of(a) != &null && decl_extension_of(b) != &null {
            return "two extensions"
        }

        return "the type's body and an extension"
    }

    /// A tuple LITERAL converts element by element, each by the conversion
    /// an initialization of that element allows: `(&k, &v)` is a
    /// `(*const K, *V)` where one is expected. Only a literal: a tuple value
    /// of another type converts to nothing. On success the literal (and
    /// each paren around it) is retyped to the target tuple, which
    /// TupleLowering builds; false, with nothing changed or diagnosed, when
    /// `e` is no such literal.
    priv fn _convert_tuple_literal(self, e: *Expr, to: *Type) -> bool {
        if !self.conv.tuple_literal_fits(e, to) {
            return false
        }

        var *lit = cast<Expressions::TupleLiteralExpr>(
            unwrap!(self.tu.strip_parens(e)),
        )

        var *tt? = self.conv.tuple_literal_target(to, lit->elements.size())

        var elems = self.tu.tuple_elems(tt)
        var ok    = true
        for var i: usize = 0; i < lit->elements.size(); ++i {
            if !self.check_convertible(lit->elements[i], elems[i]) {
                ok = false
            }
        }

        if !ok {
            return false
        }

        var *x = e
        while !is_null_addr(x) {
            x->type_ = tt
            if !isa<Expressions::ParenExpr>(x) {
                break
            }

            x = cast<Expressions::ParenExpr>(x)->inner
        }

        return self.conv.implicit(tt, to) != ImplicitRank::None
    }

    /// `e` goes to `to` as Conversion::noexcept_value says: each name,
    /// closure and null in it, and each expression around them, is typed as
    /// `to` is, so codegen writes a name as a pointer of the type it has there
    /// (EmitIR::_fn_ref_adapter), in an arm and in a generic call alike. False,
    /// with nothing changed, when it does not.
    fn take_noexcept(self, e: *Expr?, from: *Type?, to: *Type?) -> bool {
        if self.conv.noexcept_value(e, from, to) == ImplicitRank::None {
            return false
        }

        self._retype_named(e, unwrap!(self.tu.as_value(to)))
        return true
    }

    /// Types `e`, and what a value of it is made of, as `want`; a part that
    /// converts by its own type keeps it.
    priv fn _retype_named(self, e: *Expr?, want: *Type) {
        if e == &null || self.conv.implicit(e->type_, want) != ImplicitRank::None {
            return
        }

        var *bare? = self.tu.strip_nullable(want)
        var nullable = self.tu.nullable_inner(e->type_) != &null || isa<NullLiteralExpr>(e)
        e->type_ = if (nullable) => (want) else => unwrap!(bare)
        if isa<Expressions::ParenExpr>(e) {
            self._retype_named(cast<Expressions::ParenExpr>(e)->inner, want)
        } else if isa<Expressions::UnsafeExpr>(e) {
            self._retype_named(cast<Expressions::UnsafeExpr>(e)->operand, want)
        } else if isa<Expressions::BinaryOperatorExpr>(e) {
            self._retype_named(
                cast<Expressions::BinaryOperatorExpr>(e)->rhs,
                want,
            )
        } else {
            var arms: [*Expr?]
            value_arms_of(unwrap!(e), &arms)
            for var i: usize = 0; i < arms.size(); ++i {
                self._retype_named(arms[i], want)
            }
        }
    }

    /// SC310W: the expression `&x`, a `*T`, converted where a pointer to
    /// const is expected. `const &x` says the pointer is read-only at the
    /// site; the fix-it inserts the `const`. Not for the `@inout` marker,
    /// `const &x` itself, an `&` a macro expansion wrote (its range is the
    /// invocation's, so an edit there would land in the wrong text), or
    /// library code.
    priv fn _lint_addr_to_const(self, e: *Expr, from: *Type, to: *Type) {
        if !self.sc->const_addr_lint_on() {
            return
        }

        var *u? = dyn_cast_if_present<Expressions::UnaryOperatorExpr>(
            self.tu.strip_parens(e),
        )

        if u == &null
            || !u->is_prefix()
            || u->op_token.kind != TokenKind::OpAmp
            || u->is_mode_marker
            || u->const_addr
            || u->materialize {
            return
        }

        var *fv? = canon_unqual(self.tu.as_value(from))
        var *fp? = self.tu.pointee(fv)
        if fp == &null || self.tu.is_unsafe_ptr(fv) || self.tu.has_const(fp) {
            return
        }

        var *tv? = canon_unqual(
            self.tu.strip_nullable(canon_unqual(self.tu.as_value(to))),
        )

        var *tp? = self.tu.pointee(tv)
        if tp == &null || !self.tu.has_const(tp) {
            return
        }

        var *sm = self.sc->ctx->sm
        if is_null_addr(sm) || sm->get_text(u->op_token.range) != "&" {
            return
        }

        var b = self.sc->diag->report(
            DiagID::SC310W,
            u->range.start,
            f"'&' makes a '{self.tu.str(fv)}' where a '{self.tu.str(to)}' is expected; write 'const &' to take a pointer to const",
        )

        b.first(u->range)
        b.insert(u->op_token.range.start, "const ", "take the address as const")
        b.emit()
    }

    /// The bounds in force decide what converts in the statement being typed.
    /// Not inside an `eval if`, whose branch an instance may never take and
    /// whose condition may say what a parameter is.
    fn bounds_decide(self) -> bool {
        return self.eval_conds.size() == 0 && !self.sc->diag->is_suppressed()
    }

    /// Conversion::never_converts where the bounds decide.
    fn never_converts(self, from: *Type?, to: *Type?) -> bool {
        return self.bounds_decide() && self.conv.never_converts(from, to)
    }

    /// Implicit-convert check at a use site. Diagnoses and poisons `e` on
    /// failure; silent on unknown / already poisoned.
    fn check_convertible(self, e: *Expr?, to: *Type?) -> bool {
        if e == &null || to == &null {
            return true
        }

        if e->is_poisoned() {
            return false
        }

        var *from? = e->type_
        if from == &null {
            // A generic function or an overload set takes the member `to`
            // picks (callable_for_targets); else unknown: nothing to check
            // here, and a type, a module or a callable is no value.
            from = self.callable_for_target(e, to)
            if from == &null {
                return !self.reject_non_value(unwrap!(e), to)
            }
        }

        // Two types the body knows only by their bounds (`T`, `J::Item`)
        // are one type when they are spelled alike or a `requires
        // __builtin_is_same` of the declaration equates them; otherwise no
        // instance decides the conversion, and it is judged below as any
        // other. A concrete value into a checked parameter is judged below
        // too (concrete_into_param), and so are two types no bound makes one
        // (Conversion::never_converts). Every other dependent target is C++'s
        // to judge per instance. A `T?` takes null or what its `T` takes, so
        // it is judged as that `T` is.
        var *head?  = self.tu.strip_nullable(to)
        var *value? = self.tu.as_value(from)
        if self.tu.nullable_inner(to) != &null {
            value = self.tu.strip_nullable(value)
        }

        var rigid  = self.conv.is_rigid(head) && self.conv.is_rigid(value)
        var *into? = self.tu.concrete_into_param(from, head)
        // Inside an `eval if typeof T == X` branch T is decided per instance
        // and the branch's diagnostics are dropped: a value of X into T is
        // the instance's to judge, and a poison here would reach codegen
        // unreported.
        if into != &null {
            var *ig? = dyn_cast<GenericParamDecl>(unwrap!(into))
            if ig != &null && self.enclosing_eval_cond(unwrap!(ig)) != &null {
                into = &null
            }
        }

        // The same branch drops the error for two parameters, whichever of
        // them it tests.
        if self.sc->diag->is_suppressed() {
            rigid = false
            into  = &null
        }

        if to->is_dependent() && !rigid && into == &null && !self.never_converts(from, to) {
            if !self.drops_null(from, to) {
                return true
            }

            // A place is read as its value, as below, unless the value in it
            // is no `to` either: a safe pointer where a raw one is wanted.
            var o = NULL_READ_NONE
            if !self.tu.is_unsafe_ptr(to) || self.same_rigid(self.flow.narrowed_type(from), to) {
                o = self.flow.read_value(e, true)
            }

            // A value that is no place (a call's result) has nothing to
            // check and is refused below, but only where the bounds decide:
            // a poison whose error is dropped would reach codegen.
            if o != NULL_READ_NONE || !self.bounds_decide() {
                return o != NULL_READ_REFUSED
            }
        }

        var r = self.conv.implicit(from, to)
        if r != ImplicitRank::None {
            self._note_implicit_op(e, from, to)
            self._lint_addr_to_const(e, from, to)
            return true
        }

        if self.take_noexcept(e, from, to) {
            return true
        }

        if self._convert_tuple_literal(e, to) {
            return true
        }

        if self.uncalled_fn(e, to) {
            return false
        }

        // A `T?` place where a `T` is wanted is a read of its value (§4):
        // narrowed when proven non-null here, else the nullness error in
        // place of "cannot convert". Only when the value would convert.
        var *nin? = self.flow.narrowed_type(from)
        if nin != &null && self.conv.implicit(nin, to) != ImplicitRank::None {
            var o = self.flow.read_value(e, true)
            if o == NULL_READ_REFUSED {
                return false
            }

            if o == NULL_READ_NARROWED {
                return true
            }
        }

        // `fn` -> `unsafe fn`: no conversion, and the reason is the capture.
        var *ffp? = dyn_cast_if_present<FunctionPointerType>(canon_unqual(from))
        var *tfp? = dyn_cast_if_present<FunctionPointerType>(canon_unqual(to))
        // Across calling conventions, either way: a caller through the
        // target type would save the wrong registers (Conversion).
        if ffp != &null && tfp != &null && ffp->call_conv != tfp->call_conv {
            var fs = self.tu.str(from)
            var ts = self.tu.str(to)
            var fc = LangAttrs::call_conv_name(ffp->call_conv)
            var tc = LangAttrs::call_conv_name(tfp->call_conv)
            var fcs = if (fc.size() == 0) => ("the default calling convention")
                      else => "'@" + fc + "'"
            var tcs = if (tc.size() == 0) => ("the default calling convention")
                      else => "'@" + tc + "'"
            var b = self.sc->diag->report(
                DiagID::SC028E,
                e->range.start,
                f"cannot convert '{fs}' to '{ts}': the calling conventions differ",
            )

            b.first(e->range)
            b.note(
                e->range.start,
                f"the value has {fcs}; the target type has {tcs}",
            )

            b.emit()
            e->poison()
            return false
        }

        if ffp != &null && tfp != &null && self.conv.raw_effect_differs(ffp, tfp) {
            var fs = self.tu.str(from)
            var ts = self.tu.str(to)
            var b = self.sc->diag->report(
                DiagID::SC028E,
                e->range.start,
                f"cannot convert '{fs}' to '{ts}': a raw 'unsafe fn' keeps its panic set exactly",
            )

            b.first(e->range)
            b.note(
                e->range.start,
                "a raw function pointer holds no wrapper that widens the set; convert to a 'fn' value, or declare the same set",
            )

            b.emit()
            e->poison()
            return false
        }

        var *nxp? = dyn_cast_if_present<FunctionPointerType>(
            canon_unqual(self.tu.strip_nullable(to)),
        )

        if ffp != &null
            && nxp != &null
            && nxp->is_noexcept
            && ffp->is_raw
            && !ffp->is_noexcept
            && self.conv.implicit(
                self.sc->types->fn_with_raw(ffp, true, true),
                to,
            ) != ImplicitRank::None {
            var ts = self.tu.str(to)
            var b = self.sc->diag->report(
                DiagID::SC028E,
                e->range.start,
                f"cannot convert '{self.tu.str(from)}' to '{ts}': it may unwind",
            )

            b.first(e->range)
            b.note(
                e->range.start,
                f"only a function that cannot unwind converts by itself; for any other value write 'unsafe (value as {ts})'",
            )

            b.emit()
            e->poison()
            return false
        }

        if ffp != &null && tfp != &null && tfp->is_raw && !ffp->is_raw {
            var what = "a 'fn' value may hold a capturing closure, which has no function pointer"
            if isa_and_present<Expressions::ClosureExpr>(
                self.tu.strip_parens(e),
            ) {
                what = "this closure captures, so it has no function pointer"
            }

            var b = self.sc->diag->report(
                DiagID::SC258E,
                e->range.start,
                f"cannot convert '{self.tu.str(from)}' to the raw '{self.tu.str(to)}': {what}",
            )

            b.first(e->range)
            b.note(
                e->range.start,
                "only a named function or a closure that captures nothing is a raw 'unsafe fn'",
            )

            b.emit()
            e->poison()
            return false
        }

        // C++ initialises a class from a value through ONE user-defined
        // conversion ([dcl.init]/17.6.3, [over.best.ics]); Kairo applies it
        // only under -fcxx-implicit-conv, exactly as at a call argument,
        // and initialisation, assignment and return reach the same
        // C++ boundary. -fimplicit-conv is the Kairo-side rules and
        // has no say here. Without the flag the error says which conversion
        // C++ would have used and the fix-it writes the cast.
        var via = self._cxx_user_conv(e, from, to)
        if via != "" {
            if self.sc->cxx_implicit_conv_on() {
                // C++ performs the conversion, so the value goes as written:
                // a literal as its bytes, the `const char[N]` C++ converts
                // from (as CallTyping does for a user_convs argument). Typed
                // as a Kairo string it would be a builtin::string, which no
                // C++ constructor takes.
                var *sl? = self.tu.c_string_literal(e)
                if sl != &null {
                    self.tu.mark_c_string(sl)
                }

                return true
            }

            var tn = self.tu.str(to)
            var b = self.sc->diag->report(
                DiagID::SC028E,
                e->range.start,
                f"cannot convert '{self.tu.str(from)}' to '{tn}'",
            )

            b.first(e->range)
            var *ue? = self.tu.strip_parens(e)
            if isa_and_present<Expressions::BinaryOperatorExpr>(ue)
                || isa_and_present<Expressions::AssignOperatorExpr>(ue)
                || isa_and_present<Expressions::RangeExpr>(ue) {
                b.insert(e->range.start, "(", "convert explicitly")
                b.insert(e->range.end, f") as {tn}", "convert explicitly")
            } else {
                b.insert(e->range.end, f" as {tn}", "convert explicitly")
            }

            b.note(
                e->range.start,
                f"C++ would convert the value to '{tn}' implicitly through {via}; Kairo applies no C++ implicit conversion unless -fcxx-implicit-conv is given: write 'as {tn}', or pass -fcxx-implicit-conv",
            )

            b.emit()
            e->poison()
            return false
        }

        // The advice on a nullable is the advice on the value in it, where
        // the nullable itself can follow it: its address is no pointer to
        // that value, and of the casts only 'as unsafe *T' takes a null.
        var *val?      = self.tu.strip_nullable(from)
        var maybe_null = self.tu.nullable_inner(from) != &null
        var hint       = ""
        // A C++ `u64&` reads as its referee: kind_of sees a reference,
        // not a builtin, and the lossy-conversion hint was never chosen.
        var fk = self.tu.kind_of(self.tu.as_value(from))
        var tk = self.tu.kind_of(to)
        if fk != BuiltinKind::COUNT && tk != BuiltinKind::COUNT {
            match self.conv.classify(fk, tk) {
                case ConvClass::E {
                    hint = "; the conversion may lose value and needs an explicit 'as'"
                } case ConvClass::U {
                    hint = "; the conversion needs 'as' inside an unsafe context"
                } case ConvClass::W {
                    hint = "; implicit conversions are disabled (-fno-implicit-conv), write 'as'"
                } default {
                    0
                }
            }
        } else if maybe_null && self.conv.implicit(val, to) != ImplicitRank::None {
            hint = "; the value may be null, use '??' or 'unwrap!()'"
        } else if self.tu.pointee(to) != &null && self.tu.pointee(from) == &null && !maybe_null {
            hint = "; take the address with '&'"
        } else if self.tu.pointee(val) != &null && self.tu.pointee(to) != &null {
            // Safety first: `unsafe *T -> *T` is one record on both sides,
            // and derives_from(T, T) holds, so the record test would call it
            // a downcast.
            var *fd?   = self.tu.record_decl(self.tu.pointee(from))
            var *td?   = self.tu.record_decl(self.tu.pointee(to))
            var *lost? = self._dropped_qual(from, to)
            if lost != &null && self.tu.is_unsafe_ptr(to) && self.tu.is_unsafe_ptr(from) {
                // No implicit conversion drops a qualifier, unsafe or not:
                // the drop is a written reinterpret, and the block is what
                // lets that cast through.
                var what = if (self.tu.atomic_mismatch(from, to).size() > 0) => ("atomic")
                           else => if (canon_has_const(lost)) => ("const") else => "volatile"
                var how = if (self.in_unsafe()) => ("write 'as unsafe *T'")
                          else => "write 'as unsafe *T' inside an 'unsafe' block"
                hint = f"; the conversion drops '{what}' from the pointee '{self.tu.str(lost)}', which only a cast does: {how}"
            } else if self.tu.is_unsafe_ptr(to) && !self.tu.is_unsafe_ptr(val) {
                hint = "; a safe pointer becomes a raw one only explicitly: 'unsafe &x', or 'as unsafe *T' inside an unsafe block"
            } else if self.tu.is_unsafe_ptr(from) && !self.tu.is_unsafe_ptr(to) {
                hint = "; a raw pointer becomes safe only by 'as *T' inside an unsafe block"
            } else if fd != &null
                && td != &null
                && fd != td
                && Substitution(self.sc).derives_from(
                    self.tu.pointee(to),
                    self.tu.pointee(from),
                ) {
                hint = "; a base-to-derived pointer needs an explicit 'as'"
            }
        }

        if into != &null {
            var pname = self.tu.decl_name(unwrap!(into))
            hint = f"; no bound of '{pname}' converts a value to it, construct it with '{pname}(...)' through a bound's constructor requirement"
        }

        var b = self.sc->diag->report(
            DiagID::SC028E,
            e->range.start,
            f"cannot convert '{self.tu.str_apart(from, to)}' to '{self.tu.str_apart(to, from)}'{hint}",
        )

        b.first(e->range)
        self._deduced_const_note(&b, e, from, to)
        var racy = self.tu.atomic_mismatch(from, to)
        if racy.size() > 0 {
            b.note(e->range.start, racy)
        }

        if into != &null {
            if Substitution(self.sc).bound_scopes(unwrap!(head)).size() > 0 {
                var pname = self.tu.decl_name(unwrap!(into))
                b.note(
                    unwrap!(into)->range.start,
                    f"'{pname}' is declared here; its bounds are all the body knows of it",
                )->child_first(unwrap!(into)->range)
            } else {
                self.no_bound_note(&b, unwrap!(into))
            }
        }

        b.emit()
        e->poison()
        return false
    }

    /// A binding whose type is inferred as a growable array of const elements
    /// (`var v = to_vector(arr[0..])`, E deduced as `const i32`): a vector owns
    /// its elements and moves them in and out, so no such array can be built, and
    /// the backend only fails on it deep inside the vector's body. True when `e`
    /// was rejected.
    fn reject_const_vector(self, e: *Expr, t: *Type) -> bool {
        if !self.tu.is_vector_like(t) {
            return false
        }

        var *el? = self.tu.container_elem(t)
        if el == &null || !canon_has_const(el) {
            return false
        }

        var b = self.sc->diag->report(
            DiagID::SC001E,
            e->range.start,
            f"'{self.tu.str(t)}' is a growable array of const elements, which cannot be built",
        )

        b.first(e->range)
        self._deduced_const_note(&b, e, t, &null)
        b.emit()
        e->poison()
        return true
    }

    /// `e` is a call of a generic function whose result `[E]` differs from
    /// `to` only in the const of one type parameter's deduced type, and an
    /// argument gave the parameter that const (`E := const i32` from a
    /// `[const i32;]`): the note says where it came from and what spells the
    /// parameter for const and mutable callers alike.
    ///
    /// `to` null: the result's const alone is the trouble (`var v = to_vector(r)`), whatever
    /// it would be without.
    priv fn _deduced_const_note(self, b: *DiagBuilder, e: *Expr, from: *Type, to: *Type?) {
        var *c? = dyn_cast_if_present<Expressions::CallExpr>(
            self.tu.strip_parens(e),
        )

        if c == &null || unwrap!(c)->instance == &null {
            return
        }

        var *inst = unwrap!(unwrap!(c)->instance)
        var *f?   = dyn_cast_if_present<FunctionDecl>(inst->primary)
        if f == &null || unwrap!(f)->return_type == &null || unwrap!(unwrap!(f)->return_type)->canonical == &null {
            return
        }

        var *rep?        = NameLookup::representative(f)
        var gps          = self.tu.generic_params_of(f)
        var first: usize = 0
        var *ext?        = decl_extension_of(f)
        if ext != &null {
            first = self.tu.generic_params_of(ext).size()
        }

        var rt = unwrap!(unwrap!(f)->return_type)->canonical
        for var i: usize = 0; i < gps.size(); ++i {
            var *gp = gps[i]
            if is_null_addr(gp) || gp->is_pack || first + i >= inst->args.size() {
                continue
            }

            var *got? = inst->args[first + i]
            if got == &null || !canon_has_const(got) {
                continue
            }

            // The result with this one argument unqualified is what the target wants.
            var args = inst->args.copy()
            args[first + i] = unwrap!(canon_unqual(got))
            var d = Substitution(self.sc)
            d.bind_instance_args(f, args, false)
            if to != &null && canon_unqual(d.substitute(rt)) != canon_unqual(to) {
                continue
            }

            // The argument that gave it: deduce each one against its parameter alone.
            var a:  *Expr? = &null
            var pt: *Type? = &null
            for var j: usize = 0; j < unwrap!(f)->params.size() && j < unwrap!(c)->arg_map.size(); ++j {
                var m   = unwrap!(c)->arg_map[j]
                var *p? = unwrap!(f)->params[j]
                if m < 0 || m as usize >= unwrap!(c)->args.size() || p == &null || unwrap!(p)->type_ == &null {
                    continue
                }

                var *ptc? = unwrap!(unwrap!(p)->type_)->canonical
                var *at?  = unwrap!(c)->args[m as usize]->type_
                if ptc == &null || at == &null || !unwrap!(ptc)->is_dependent() {
                    continue
                }

                var dd = Deduction(self.sc, &self.conv)
                if dd.unify(canon_unqual(ptc), canon_unqual(at), true) == ImplicitRank::None
                    && dd.unify_view(ptc, at) == ImplicitRank::None {
                    continue
                }

                var *bound? = dd.lookup(rep, gp->index)
                if bound != &null && canon_has_const(bound) {
                    a  = unwrap!(c)->args[m as usize]
                    pt = ptc
                    break
                }
            }

            if a == &null {
                continue
            }

            var pn  = self.tu.decl_name(gp)
            var fix = Substitution(self.sc)
            fix.bind(
                rep,
                gp->index,
                self.sc->types->qualified(
                    self.sc->types->generic_param(rep, gp->index, false),
                    QUAL_CONST,
                ),
            )

            var spelled = self.tu.str(fix.substitute(pt))
            var text = f"'{pn}' was deduced as '{self.tu.str(got)}' from this argument; declare the parameter '{spelled}'"
            var *view? = d.substitute(pt)
            if self.ovl.read_range_of_mutable(a, unwrap!(a)->type_, view) {
                text += "; " + self.ovl.range_view_hint(unwrap!(a), view)
            }

            b->note(unwrap!(a)->range.start, text)->child_first(unwrap!(a)->range)
            return
        }
    }

    /// How C++ would initialise the C++ class `to` from `e` (of type
    /// `from`) with ONE user-defined conversion (`'View(const char *)'`
    /// or `'operator C'`) or "" when it would not, or when either side is
    /// not C++'s to judge. Only what C++ itself sees at the boundary: a
    /// string literal (`const char[N]`, decayed) or a C++ class value; a
    /// Kairo `string` VALUE has `.c_str()` and no implicit route into C++
    /// (c-cpp.mdx). OverloadResolution::_cxx_conv_via is the call-argument
    /// twin; clang answers here, under the class's own header set.
    priv fn _cxx_user_conv(self, e: *Expr, from: *Type, to: *Type) -> string {
        var *tu? = canon_unqual(to)
        if tu == &null || (!isa<RecordType>(tu)) || (!self._is_cxx_class(tu)) {
            return ""
        }

        var lit  = self.tu.c_string_literal(e) != &null
        var *fv? = self.tu.as_value(from)
        var *fu? = if (fv != &null) => (canon_unqual(fv)) else => &null
        if (!lit) && (fu == &null || (!isa<RecordType>(fu)) || (!self._is_cxx_class(fu))) {
            return ""
        }

        if !lit {
            if self.conv.cxx_conversion_op(fv, tu) != &null {
                return f"'operator {self.tu.str(to)}\x27"
            }
        }

        if self.sc->foreign == &null {
            return ""
        }

        var src:   *Type? = fv
        var cat           = e->value_category
        var lit_n: u64    = 0
        if lit {
            src = unwrap!(self.tu.c_string_ptr_type())
            cat = Expr::ValueCategory::RValue
            lit_n = LowerSynth(self.sc).c_literal_extent(
                self.tu.c_string_literal(e),
            )
        }

        var *d? = self.tu.record_decl(tu)
        if unwrap!(self.sc->foreign)->cxx_converts(d, src, cat, tu, lit_n) {
            return f"'{self.tu.str(to)}({self.tu.str(src)})\x27"
        }

        var *pd? = self.tu.pattern_of(d)
        if pd != &null && pd != d && unwrap!(self.sc->foreign)->cxx_converts(pd, src, cat, tu, lit_n) {
            return f"'{self.tu.str(to)}({self.tu.str(src)})\x27"
        }

        return ""
    }

    priv fn _is_cxx_class(self, t: *Type) -> bool {
        var *d? = self.tu.record_decl(t)
        if d == &null {
            return false
        }

        return decl_is_imported(d) || decl_is_imported(self.tu.pattern_of(d))
    }

    /// The first pointee level (outermost first) of `from` carrying a
    /// qualifier the same level of `to` lacks, or &null. Walks while both
    /// sides are pointers, so `*const u8 -> *void` drops at the first level
    /// although the pointees differ.
    priv fn _dropped_qual(self, from: *Type, to: *Type) -> *Type? {
        var *fp? = self.tu.pointee(canon_unqual(from))
        var *tp? = self.tu.pointee(canon_unqual(to))
        if fp == &null || tp == &null {
            return &null
        }

        if (canon_quals(fp) & ~canon_quals(tp)) != 0 {
            return fp
        }

        return self._dropped_qual(fp, tp)
    }

    /// # lang items / panic sites

    /// `T?` has no lang item to lower to: no builtin root declares Null.
    /// A file of the builtin root itself may be typed before the one that
    /// declares it.
    fn nullable_unbound(self) -> bool {
        if self.sc->well_known->has(WellKnownType::Null) {
            return false
        }

        return is_null_addr(self.sc->g) || !self.sc->g->is_builtin_fid(self.sc->ctx->fid)
    }

    /// One report per unbound lang item per TU: the "error at USE" rule from
    /// SemaContext.k, without a repeat on every use in the file.
    fn missing_lang_item(self, e: *Expr, const name: string) {
        for var i: usize = 0; i < self._lang_reported.size(); ++i {
            if self._lang_reported[i] == name {
                self.poison_only(e)
                return
            }
        }

        self._lang_reported.push(name.copy())
        self.sc->diag->report(
            DiagID::SC032E,
            e->range.start,
            f"this expression needs the '{name}' lang item, which is not bound in this build",
        ).first(e->range)->note(
            e->range.start,
            "the builtin module that defines it is not in the import set; further uses in this file are not reported",
        )->emit()
        e->poison()
    }

    /// An asserting downcast is a panic site. PanicEffectChecking reads
    /// panic_sites() when it lands; until then the list is inert.
    fn note_panic_site(self, e: *Expr) {
        self._panics.push(e)
    }

    fn defer_enum_cast(self, n: *Expressions::TypeCastExpr) {
        self._enum_casts.push(n)
    }

    /// # the number types of a field

    /// Copies of the values braces on `rec`, a generic record with
    /// specializations, give its fields: one for each number type a declaration of
    /// the record gives the field, made before anything types the value. None
    /// outside a generic body's run-time code, where one type is all there is,
    /// and none of a value the field's type does not reach or of a constant that is
    /// written once for all of those types.
    fn field_copies(self, rec: *Type?, fields: FrozenList<Expressions::InitField>) -> [FieldCopy] {
        var out: [FieldCopy]
        var *d?              = self.tu.record_decl(rec)
        if d == &null || fields.is_empty() || !self._in_run_time_body() {
            return out
        }

        var decls = Speller::declarations(
            self.tu.pattern_of(d),
            self.sc->instances,
        )

        for var i: usize = 0; decls.size() > 1 && i < fields.size(); ++i {
            var *f = fields.get(i)
            if f->value == &null {
                continue
            }

            var name                   = self.sc->ctx->get_spelling(f->name)
            var in_class               = false
            var numbers                = true
            var same:    [*FieldDecl]
            var kinds:   [BuiltinKind]
            for var k: usize = 0; k < decls.size(); ++k {
                var fs = decl_fields(decls[k])
                for var j: usize = 0; j < fs.size(); ++j {
                    var *fd = fs[j]
                    if !is_null_addr(fd)
                        && !fd->is_static()
                        && fd->type_ != &null
                        && self.sc->ctx->get_spelling(fd->name) == name {
                        same.push(fd)
                        var *leaf? = canon_unqual(unwrap!(fd->type_)->canonical)
                        while isa_and_present<FixedArrayType>(leaf) {
                            leaf = canon_unqual(cast<FixedArrayType>(unwrap!(leaf))->element)
                        }

                        in_class = in_class || !Speller::number_slot(leaf, leaf)
                        kinds.push(Speller::held_number(self.sc->ctx, leaf))
                        numbers = numbers && kinds[kinds.size() - 1] != BuiltinKind::COUNT
                    }
                }
            }

            var first = out.size()
            if !numbers {
                kinds.clear()
            }

            for var k: usize = 0; k < same.size(); ++k {
                self._copy_for(
                    i,
                    same[k],
                    unwrap!(same[k]->type_)->canonical,
                    unwrap!(f->value),
                    kinds,
                    &out,
                )
            }

            for var k = first; k < out.size(); ++k {
                out[k].in_class = in_class
            }
        }

        return out
    }

    /// The body being typed runs, and no evaluator reads it.
    priv fn _in_run_time_body(self) -> bool {
        var k = self.sc->rstate.stack.size()
        var *v? = if (k > 0) => (dyn_cast_if_present<VariableDecl>(
                      self.sc->rstate.stack[k - 1].decl,
                  ))
                  else => &null
        if v != &null && v->is_eval() {
            return false
        }

        var i = self.frames.size()
        while i > 0 {
            i -= 1
            var *f? = self.frames[i].fn_decl
            if f != &null {
                return !f->is_eval() && !f->is_eval_maybe()
            }
        }

        return false
    }

    /// field_copies for value `e` of a field, or a part of one, of type `t`. `kinds`
    /// are the number types the field holds, none where a declaration gives it no number.
    priv fn _copy_for(self,
                      at:          usize,
                      fd:          *FieldDecl,
                      t:           *Type?,
                      e:           *Expr,
                      const kinds: [BuiltinKind],
                      @inout out:  [FieldCopy]) {
        var *c? = canon_unqual(t)
        var *l? = dyn_cast_if_present<Expressions::ListLiteralExpr>(
            self.tu.strip_parens(e),
        )

        var *a? = dyn_cast_if_present<FixedArrayType>(c)
        if a != &null && l != &null {
            for var i: usize = 0; i < l->elements.size(); ++i {
                self._copy_for(at, fd, a->element, l->elements[i], kinds, &out)
            }

            return
        }

        if !isa_and_present<BuiltinType>(c) || !Speller::number_slot(c, c) {
            return
        }

        for var i: usize = 0; i < out.size(); ++i {
            if out[i].of == e && out[i].number == c {
                return
            }
        }

        var a_ = ArgInfo()
        if literal_shape_of(self.sc->ctx, e, &a_)
            || !kinds.is_empty() && FieldNumber::in_each(self.sc->ctx, e, kinds, "").size() > 0 {
            return
        }

        var vc  = ValueCopy(self.sc->ctx)
        var *q? = vc.copy(e)
        if q == &null || !vc.typed_by_field {
            return
        }

        var x = FieldCopy{}
        x.at     = at
        x.of     = e
        x.number = c
        x.field  = fd
        x.value  = q
        x.from   = vc.from
        x.made   = vc.made
        out.push(x)
    }

    /// The values of field `f`, the `at`th of braces its declared type `ft`
    /// was just typed for, in each other number type: `copies` typed as the field's
    /// value is, with `env` what was known of nullables ahead of it. One that does
    /// not type, or that comes out as the value in the tree did, leaves nothing
    /// behind. `own`: the value was typed for its field, and with `env`.
    fn type_field_forms(self,
                        f:      *Expressions::InitField,
                        at:     usize,
                        ft:     *Type?,
                        copies: *[FieldCopy],
                        env:    *NullEnv,
                        own:    bool) {
        var forms: [Expressions::ValueForm]
        for var i: usize = 0; i < copies->size(); ++i {
            var *c = &(*copies)[i]
            if c->at != at || c->of == &null || c->value == &null || c->number == &null {
                continue
            }

            if self._number_at(ft, unwrap!(f->value), unwrap!(c->of)) == c->number {
                eval if !defined!(NDEBUG) {
                    if own {
                        self._check_copy(c, env)
                    }
                }

                continue
            }

            if self._type_form(c, env) && !self._typed_alike(c) {
                forms.push(Expressions::ValueForm {
                    of:     unwrap!(c->of),
                    number: unwrap!(c->number),
                    value:  unwrap!(c->value),
                    in_class: c->in_class,
                })
            }
        }

        if forms.size() > 0 {
            f->forms.from_vec(&forms, self.sc->ctx)
        }
    }

    /// The type of `of`, a part of value `e`, in a field of type `t`.
    priv fn _number_at(self, t: *Type?, e: *Expr, of: *Expr) -> *Type? {
        if e == of {
            return canon_unqual(t)
        }

        var *l? = dyn_cast_if_present<Expressions::ListLiteralExpr>(
            self.tu.strip_parens(e),
        )

        var *a? = dyn_cast_if_present<FixedArrayType>(canon_unqual(t))
        for var i: usize = 0; l != &null && a != &null && i < l->elements.size(); ++i {
            var *r? = self._number_at(a->element, l->elements[i], of)
            if r != &null {
                return r
            }
        }

        return &null
    }

    /// Types copy `c` for its number, into a sink of its own. False when that
    /// reports an error: the instance is then refused where it is used.
    priv fn _type_form(self, c: *FieldCopy, env: *NullEnv) -> bool {
        var *value = unwrap!(c->value)
        var *fd?   = dyn_cast_if_present<FieldDecl>(c->field)
        var *real  = self.sc->hold_diags()
        var lang   = self._lang_reported.size()
        var early  = self.sc->early_partials.size()
        var counts = [self.n_typed, self.n_unknown, self.n_errored]
        var after  = self.flow.trial_enter(env)
        self.push_null_target(
            value,
            if (fd != &null) => (fd->type_) else => &null,
            fd,
        )

        self.type_of(value, c->number)
        self.pop_null_target()
        var ok = value->type_ != &null
            && !value->is_poisoned()
            && self.check_convertible(value, c->number)
        self.flow.trial_leave(after)
        self.n_typed   = counts[0]
        self.n_unknown = counts[1]
        self.n_errored = counts[2]
        while self._lang_reported.size() > lang {
            self._lang_reported.pop()
        }

        while self.sc->early_partials.size() > early {
            self.sc->early_partials.pop()
            self.sc->early_partials_at.pop()
        }

        return self.sc->drop_held(real) && ok
    }

    /// Every node of the copy has the type its node of the value has.
    priv fn _typed_alike(self, c: *FieldCopy) -> bool {
        for var i: usize = 0; i < c->from.size() && i < c->made.size(); ++i {
            if canon_unqual(c->from[i]->type_) != canon_unqual(
                c->made[i]->type_,
            ) {
                return false
            }
        }

        return true
    }

    /// A copy typed for the type the field has in the declaration the braces
    /// are checked against is typed like the value itself: what a copy leaves
    /// out of a node shows here. Whether the value fits the field says nothing of
    /// the copy: the braces ask that of the value after this.
    priv fn _check_copy(self, c: *FieldCopy, env: *NullEnv) {
        if self.sc->diag->error_count() != 0 || unwrap!(c->of)->type_ == &null {
            return
        }

        self._type_form(c, env)
        if self._typed_alike(c) {
            return
        }

        kairo::std::ice_fail(
            f"ExprTyper: the copy of a field's value types unlike it, at {ice_source_loc(self.sc, unwrap!(c->of)->range.start)}",
        )
    }

    /// # RAV routing

    /// Every expression the RAV reaches goes through type_of. A statement
    /// override already typed most of them with an expected type; those are
    /// memo hits. Anything left (an attribute argument, a generic default in
    /// expression position, a requires conjunct) is typed with none.
    fn dispatch_expr(self, en: *Expr?) -> *Expr? {
        if en == null {
            return null
        }

        var e: *Expr = en

        self.type_of(e, &null)
        return e
    }

    /// Closures are expressions and are typed through type_of, which pushes
    /// the frame and walks the body itself. The base traversal must not
    /// walk the body a second time with no frame.
    fn traverse_closure_expr(self, n: *Expressions::ClosureExpr) -> *Expressions::ClosureExpr {
        if is_null_addr(n) {
            return n
        }

        self.type_of(n, &null)
        return n
    }

    /// Attribute arguments hang off the annotation mixin; the RAV never
    /// walks them. Type them so a user macro's arguments are not a blind
    /// spot; a miss there is not an error (the attribute checker decides).
    fn visit_decl(self, n: *Decl) -> bool {
        if is_null_addr(n) {
            return true
        }

        for var i: usize = 0; i < n->annotations.size(); ++i {
            var *a = n->annotations.get(i)
            if is_null_addr(a) || a->kind != AnnotationKind::Attribute {
                continue
            }

            // args is a FrozenList<*void>: the annotation mixin cannot name
            // Expr (AST/Mixin/Annotation.k), but every element is one. A
            // keyword argument (`in: A`) is no expression of its own: its
            // value is.
            for var j: usize = 0; j < a->args.size(); ++j {
                var *arg = a->args[j]
                if !is_null_addr(arg) && isa<Expressions::NamedArgExpr>(arg) {
                    arg = cast<Expressions::NamedArgExpr>(arg)->value
                }

                self.type_of(arg, &null)
            }
        }

        return true
    }
}
