/// --- The Kairo Project ----------------------------- Sema/Type/Stmt.k --- ///
///
/// The statement half: function frames, `return` against the
/// signature, declarations that infer, conditions that must be bool,
/// binders that take their type from what they iterate or destructure.
///
///   \detail
///     Statements are typed here. A statement never has a
///     type; it decides what its expressions are expected to be and hands
///     that down. The RAV drives the walk; every override here calls
///     `type_of` with the right expected type BEFORE the base traversal
///     could reach the expression with none.
///
///     Frames: one per function or closure body, carrying the declared
///     return type (or null when inferring) and the join of the returns seen
///     so far. `fn_return_type(f)` is the demand entry other mixins use for a
///     callee: declared -> canonical; `-> !` -> Never; expression-bodied with
///     no annotation -> typed on demand under a rstate cycle guard, so a
///     recursive `fn f() = f()` is one diagnostic rather than a stack.
///
///     Inferred slots receive the canonical node itself. A canonical is
///     self-canonical, so every consumer that reads `->canonical` is
///     unchanged, and no node is allocated.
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
ffi "c++" import "llvm/ADT/SmallVector.h"

import AST::ASTSupport::FrozenList
import AST::AttrFacts::AttrFacts
import AST::Context::DeclContext::DeclContext
import AST::Context::InstantiationRegistry::InstanceEntry
import AST::Context::SymbolTable::DeclName
import AST::DeclFacts::{
    decl_extension_of,
    decl_is_ctor,
    decl_is_cxx_instance,
    decl_is_file_main,
    decl_is_imported,
    decl_is_instance,
    is_global_storage,
    peel_ref,
    place_has_const_root,
}
import AST::EnumNiche::{
    enum_niche_kind,
    plain_enum_width,
}
import AST::ExprFacts::{
    callee_decl,
    expr_instance_typed,
    for_by_pointer,
    runtime_array_of,
    strip_parens,
    subscript_of,
}
import AST::Kind::ExprKind::ExprKind
import AST::LangItems::{
    LangAttrs,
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
    QUAL_ATOMIC,
    QUAL_CONST,
    RecordType,
    canon_has_atomic,
    canon_has_const,
    canon_unqual,
    is_c_character,
    written_quals,
}
import AST::Node::Casting::{
    cast,
    cast_present,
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
    FnBodyKind,
    FunctionDecl,
    IntConst,
    ParamDecl,
    VariableDecl,
    pointer_shorthand_spelling,
}
import AST::Node::Expressions::{
    AssignOperatorExpr,
    AwaitExpr,
    BinaryOperatorExpr,
    CallExpr,
    ClosureExpr,
    ConstraintExpr,
    ListLiteralExpr,
    RangeExpr,
    SubscriptExpr,
    TypeCastExpr,
    UnaryOperatorExpr,
    UnwrapExpr,
}
import AST::Node::PrimaryExpressions::{
    BooleanLiteralExpr,
    ChainExpr,
    NamedIdentExpr,
    NullLiteralExpr,
}
import AST::Node::Statements
import AST::Node::Types::{
    CXXLValueRefType,
    CXXRValueRefType,
    FixedArrayType,
    FunctionPointerType,
    MapType,
    NullableType,
    PointerType,
    SetType,
    TupleType,
    TypeOfType,
    VectorType,
}
import AST::OperatorFacts::OperatorFacts
import AST::ParamMode::ParamMode
import AST::RuntimeShape::length_field_named
import AST::Visitor::ASTWriter::ListBuilder
import AST::Visitor::RecursiveASTVisitor::RecursiveASTVisitor
import Diagnostic::Code::DiagCode
import Diagnostic::DiagBuilder::DiagBuilder
import Diagnostic::NoteText::named_declared_here
import Diagnostic::Registry::DiagID
import Location::SourceRange::SourceRange
import Sema::Check::Attribute::{
    Marking,
    attr_marking,
}
import Sema::Check::ClassLifecycle::{
    binder_mode_by_instance,
    cannot_copy,
    copy_only_move_failure,
    copy_only_record,
    moves_on_pass,
}
import Sema::Check::Conformance::ConformanceChecking
import Sema::Check::ConstEval::ConstEval
import Sema::Check::EffectPropagation::panic_in_generic
import Sema::Check::FfiRefReturn::check_ref_return_value
import Sema::Expand::ScopedAllocator::ScopedAllocatorExpand
import Sema::Foreign::ForeignInstantiate::ForeignInstantiate
import Sema::Lower::LowerSynth::LowerSynth
import Sema::Resolve::NameLookup::NameLookup
import Sema::Resolve::ResolutionState::ResolveState
import Sema::SemaContext::SemaContext
import Sema::Type::ArrayConvert::{
    ArrayConvert,
    is_size_of,
    same_read,
    to_array_call,
    to_array_cast,
    to_array_name,
}
import Sema::Type::Conversion::{
    Conversion,
    ImplicitRank,
}
import Sema::Type::Member::{
    SUB_BIND,
    SUB_RECV,
    SUB_SOFT,
    SUB_STORE,
}
import Sema::Type::NullnessFlow::{
    NullFall,
    null_env_copy,
}
import Sema::Type::OverloadResolution::{
    ArgInfo,
    OvlOutcome,
    OvlResult,
}
import Sema::Type::TypeUtil::conjuncts
import Support::NullAddr::is_null_addr
import Token::TokenKind::TokenKind
import std

/// The first name in a default argument that binds to a parameter of `fn`,
/// `self` included. A default is evaluated by a nullary thunk (CallLowering),
/// so it has no parameters to read; this is a language rule, not a lowering
/// limit. With `from` set, only the parameters from that index on count: a
/// runtime-array parameter's length may read the ones before it.
pub class DefaultRefScan derives RecursiveASTVisitor<DefaultRefScan> {
    pub var fn_decl: *FunctionDecl?   = null
    pub var hit:     *NamedIdentExpr? = null
    pub var from:    usize            = 0

    fn visit_named_ident_expr(self, n: *NamedIdentExpr) -> bool {
        if self.hit != &null || is_null_addr(n) {
            return true
        }

        var *p? = dyn_cast_if_present<ParamDecl>(n->resolved_decl)
        if p == &null {
            return true
        }

        for var i: usize = self.from; i < unwrap!(self.fn_decl)->params.size(); ++i {
            if unwrap!(self.fn_decl)->params[i] == p {
                self.hit = n
                return true
            }
        }

        return true
    }
}

pub class TyperFrame {
    pub var fn_decl:          *FunctionDecl? = null  ///< null for a closure.
    pub var closure:          *ClosureExpr?  = null
    pub var declared:         *Type?         = null  ///< return type, null = infer.
    pub var inferred:         *Type?         = null  ///< join of `return e` seen so far.
    pub var saw_return_value: bool           = false
    pub var saw_bare_return:  bool           = false
    /// An inferring frame's `return e` whose value is reported: the join is
    /// unknown, so the closure is poisoned rather than inferred void.
    pub var return_reported: bool = false
    /// `-> yield T`: `declared` is the canonical, which carries cv only and
    /// drops the qualifier, so the frame keeps it here.
    pub var is_generator: bool = false
    /// A generator's element: `T` of its Yield<T>, what each `yield` is
    /// typed against. Null otherwise, and null for a closure (which cannot
    /// yield yet).
    pub var yield_elem: *Type? = null
    /// SemaContext::same_types as the enclosing body had it, put back when
    /// this frame is popped.
    pub var outer_same: [*Type]
    /// SemaContext::clause_bounds as the enclosing body had it, put back
    /// when this frame is popped.
    pub var outer_clauses: [*ConstraintExpr]
    /// SemaContext::pack_loops as the enclosing body had it, put back when this
    /// frame is popped: a body typed on demand stands in none of its loops.
    pub var outer_loops: [*Type]
    fn TyperFrame(self) { }
}

/// Derives the RAV rather than sitting beside it: these traverse_ methods are
/// OVERRIDES, and two sibling bases declaring the same name is an ambiguity in
/// the emitted C++, not an override. ExprTyper therefore reaches the visitor
/// through this mixin and does not derive it a second time.
// TODO(DUCK-GENERIC): T uses arg_info, call_result_type, check_convertible, conv, ded_scratch, discr_enum, dispatch_stmt, fail, flow, frames, mark_list_storage, match_arm_enter, ... (30). Stage 0 was duck-typed; bound it or keep `: type`.
pub class <T: type> StmtTyping derives RecursiveASTVisitor<T> {
    @move
    fn StmtTyping(self, other: Self) = default
    fn StmtTyping(self) = default
    priv inline fn dyn(self) -> unsafe *T {
        return unsafe ((&self) as *T)
    }

    /// # frames

    fn push_fn_frame(self, f: *FunctionDecl?, declared: *Type?) {
        var fr = TyperFrame()
        fr.fn_decl  = f
        fr.declared = declared
        fr.is_generator = f != &null && self.dyn()->tu.is_generator_return(f->return_type)
        if f != &null {
            fr.declared = self._effect_inner(f->return_type, declared)
        }

        if fr.is_generator
            && declared != &null
            && self.dyn()->tu.is_lang(declared, WellKnownType::Yield) {
            var args = self.dyn()->tu.record_args(declared)
            if args.size() > 0 {
                fr.yield_elem = args[0]
            }
        }

        // typed: a generic base's body resolves members by name
        var same: *[*Type] = &self.dyn()->sc->same_types
        fr.outer_same = (*same).copy()
        var facts = fr.outer_same.copy()
        self.dyn()->conv.same_type_facts(f, unsafe &facts)
        *same = facts.copy()
        var clauses: [*ConstraintExpr] = self.dyn()->tu.enter_body(unwrap!(f))

        fr.outer_clauses = clauses
        var loops: *[*Type] = &self.dyn()->sc->pack_loops
        fr.outer_loops = (*loops).copy()
        *loops         = []
        var *yields?               = fr.yield_elem
        var frames:  *[TyperFrame] = &self.dyn()->frames
        frames->push(fr)
        self._sync_unsafe_fn()
        // A body starts knowing nothing about any nullable.
        self.dyn()->flow.enter(&null, yields)
    }

    fn push_closure_frame(self, c: *ClosureExpr?, declared: *Type?) {
        var fr = TyperFrame()
        fr.closure  = c
        fr.declared = declared
        fr.is_generator = c != &null && self.dyn()->tu.is_generator_return(c->return_type)
        if c != &null {
            fr.declared = self._effect_inner(c->return_type, declared)
        }

        var frames: *[TyperFrame] = &self.dyn()->frames
        frames->push(fr)
        self._sync_unsafe_fn()
        // A closure may run anywhere: what it captures is Maybe inside it
        // (Compiler/Spec/Nullables.md#aliases-and-closures), which a fresh state says.
        self.dyn()->flow.enter(c)
    }

    /// `-> async T` canonicalizes to Future<T> (TypeResolve), but the body
    /// `return`s a T: the Future is what the CALLER sees. Unwrap it for the
    /// frame. A generator keeps Yield<T>; its returns are bare and the
    /// is_generator branch owns them.
    priv fn _effect_inner(self, written: *Type?, declared: *Type?) -> *Type? {
        if written == &null || declared == &null {
            return declared
        }

        if !written->is_async() {
            return declared
        }

        if !self.dyn()->tu.is_lang(declared, WellKnownType::Future) {
            return declared
        }

        var args = self.dyn()->tu.record_args(declared)
        return if (args.size() > 0) => (args[0]) else => declared
    }

    fn pop_frame(self) {
        var frames: *[TyperFrame] = &self.dyn()->frames
        if !frames->is_empty() {
            var *fr = &(*frames)[frames->size() - 1]
            // A closure's frame took no copy: it reads its function's.
            if fr->closure == &null {
                var same: *[*Type] = &self.dyn()->sc->same_types
                // The frame is popped below: what it saved is handed back, not copied.
                *same = std::move(fr->outer_same)
                var loops: *[*Type] = &self.dyn()->sc->pack_loops
                *loops = std::move(fr->outer_loops)
                self.dyn()->tu.leave_body(std::move(fr->outer_clauses))
            }

            frames->truncate(frames->size() - 1)
            self._sync_unsafe_fn()
            self.dyn()->flow.leave()
        }
    }

    fn cur_frame(self) -> *TyperFrame? {
        var frames: *[TyperFrame] = &self.dyn()->frames
        if frames->is_empty() {
            return &null
        }

        return &(*frames)[frames->size() - 1]
    }

    /// The current frame's inferring `return e` had a reported value
    /// (TyperFrame.return_reported); false with no frame.
    fn frame_return_reported(self) -> bool {
        var fr: *TyperFrame? = self.cur_frame()
        if fr == &null {
            return false
        }

        return fr->return_reported
    }

    fn frame_inferred_return(self) -> *Type? {
        var fr: *TyperFrame? = self.cur_frame()
        if fr == &null {
            return &null
        }

        if fr->inferred == &null && !fr->saw_return_value {
            return self.dyn()->tu.builtin(BuiltinKind::Void)
        }

        return fr->inferred
    }

    fn in_unsafe(self) -> bool {
        return self.dyn()->ovl.in_unsafe_scope()
    }

    /// ovl.unsafe_fn follows the innermost frame: an unsafe fn's body is
    /// unsafe scope, a closure's frame is not. ovl.use_fn is the innermost
    /// function's, around any closure.
    priv fn _sync_unsafe_fn(self) {
        var fr: *TyperFrame? = self.cur_frame()
        self.dyn()->ovl.unsafe_fn = fr != &null && fr->fn_decl != &null && unwrap!(fr->fn_decl)->is_unsafe()

        var frames: *[TyperFrame]  = &self.dyn()->frames
        var use_fn: *FunctionDecl? = null
        for var i = frames->size(); i > 0 && use_fn == &null; --i {
            use_fn = (*frames)[i - 1].fn_decl
        }

        self.dyn()->ovl.use_fn = use_fn
    }

    /// # return type on demand

    /// PRE: T ran. Declared -> canonical; `!` -> Never; expr-bodied without an
    /// annotation -> typed now under a cycle guard; a foreign one is read.
    fn fn_return_type(self, f: *FunctionDecl?) -> *Type? {
        if f == &null {
            return &null
        }

        if f->is_noreturn {
            return self.dyn()->tu.builtin(BuiltinKind::Never)
        }

        if f->return_type != &null {
            return unwrap!(f->return_type)->canonical
        }

        if f->body_kind != FnBodyKind::Expr {
            return self.dyn()->tu.builtin(BuiltinKind::Void)
        }

        if f->body_expr == &null {
            return self.dyn()->tu.builtin(BuiltinKind::Void)
        }

        if self.dyn()->tu.is_foreign(f) {
            // DAG order: its own TU typed it and wrote the slot. Null here means
            // it failed there, and that TU reported it.
            return if (unwrap!(f->body_expr)->type_ != &null) => (unwrap!(f->body_expr)->type_) else => &null
        }

        var st = self.dyn()->sc->rstate.decl_state(f)
        if st == ResolveState::Resolved {
            return if (f->return_type != &null) => (unwrap!(f->return_type)->canonical)
                   else => unwrap!(f->body_expr)->type_
        }

        if st == ResolveState::Errored {
            return &null
        }

        if st == ResolveState::InProgress {
            self.dyn()->sc->diag->report(
                DiagID::SC043E,
                f->range.start,
                f"cannot infer the return type of '{self.dyn()->tu.decl_name((unsafe (f as *Decl)))}': its body refers to itself; annotate the return type",
            ).first(f->range)->emit()
            f->poison()
            self.dyn()->sc->rstate.fail_decl(f)
            return &null
        }

        if !self.dyn()->sc->rstate.begin_decl(f, f->range) {
            self._inference_capped(unsafe (f as *Decl))
            return &null
        }

        self.push_fn_frame(f, &null)
        var saved_unsafe = self.dyn()->ovl.unsafe_depth
        self.dyn()->ovl.unsafe_depth = 0
        var t: *Type? = self.dyn()->type_of(f->body_expr, &null)
        if t == &null {
            self.dyn()->reject_non_value(unwrap!(f->body_expr))
        }

        self.dyn()->ovl.unsafe_depth = saved_unsafe
        self.pop_frame()

        var ok = t != &null && !unwrap!(f->body_expr)->is_poisoned()
        if ok { // inferred slot := canonical.
            f->return_type = canon_unqual(t)
        }

        self.dyn()->sc->rstate.finish_decl(
            f,
            ok || !unwrap!(f->body_expr)->is_poisoned(),
        )

        return t
    }

    /// The demand to infer `d` met a full resolution stack (begin_decl's
    /// only refusal once Unresolved is tested). Returning null quietly here
    /// left every declaration that waited on `d` untyped with no error at
    /// all, and the program accepted. Failed, so the chain above it stays
    /// quiet behind this one report.
    priv fn _inference_capped(self, d: *Decl) {
        var nm  = self.dyn()->tu.decl_name(d)
        var cap = self.dyn()->sc->rstate.max_depth_for(d)
        self.dyn()->sc->diag->report(
            DiagID::SC385E,
            d->range.start,
            f"inferring the type of '{nm}' exceeded the nested scope limit ({cap})",
        ).first(d->range)->fix(
            f"write the type of '{nm}' out, or raise the limit with --cmax-scope-depth",
        )->emit()
        d->poison()
        self.dyn()->sc->rstate.fail_decl(d)
    }

    /// A variable's canonical, inferring a file-scope `var x = e` on demand
    /// when a use precedes its declaration in walk order.
    fn var_type(self, v: *VariableDecl?) -> *Type? {
        if v == &null {
            return &null
        }

        if v->type_ != &null {
            if unwrap!(v->type_)->canonical == &null {
                return self.resolve_typeof_type(v->type_)
            }

            return unwrap!(v->type_)->canonical
        }

        if v->init == &null {
            return &null
        }

        if self.dyn()->tu.is_foreign(v) {
            return unwrap!(v->init)->type_
        }

        var st = self.dyn()->sc->rstate.decl_state(v)
        if st == ResolveState::Errored {
            return &null
        }

        if st == ResolveState::InProgress {
            self.dyn()->sc->diag->report(
                DiagID::SC043E,
                v->range.start,
                f"cannot infer the type of '{self.dyn()->tu.decl_name((unsafe (v as *Decl)))}': its initializer refers to itself",
            ).first(v->range)->emit()
            v->poison()
            self.dyn()->sc->rstate.fail_decl(v)
            return &null
        }

        if st == ResolveState::Resolved {
            return if (v->type_ != &null) => (unwrap!(v->type_)->canonical) else => &null
        }

        if !self.dyn()->sc->rstate.begin_decl(v, v->range) {
            self._inference_capped(unsafe (v as *Decl))
            return &null
        }

        if !self._shorthand_has_source(v) {
            self.dyn()->sc->rstate.finish_decl(v, false)
            return &null
        }

        // Typed on demand from wherever the use is: the initializer must
        // not see that body's nullness facts.
        self.dyn()->flow.enter()
        var t: *Type? = self.dyn()->type_of(v->init, &null)
        self.dyn()->flow.leave()
        if t == &null {
            self._reject_non_value(v)
        }

        self.dyn()->mark_list_storage(unwrap!(v->init))
        self._reject_array_copy(unwrap!(v), t)
        var ok = t != &null
        if t != &null {
            v->type_ = self._shorthand_type(unwrap!(v), t)
            ok = !self.dyn()->reject_const_vector(unwrap!(v->init), t)
        }

        self.dyn()->sc->rstate.finish_decl(v, ok)
        return if (t != &null && v->nullable_shorthand) => (v->type_) else => t
    }

    /// A written `typeof e`: the type of `e` as `var y = e` would
    /// infer it (TypeUtil::typeof_operand_type), with the cv written on the
    /// typeof itself. T cannot do this: it runs before
    /// any expression has a type, so the node leaves T with no canonical
    /// and is filled here, where the declaration it types is typed (the
    /// walk, or a use that demands the variable first). Only a variable's
    /// whole declared type comes here; anywhere else is _check_typeof_types.
    ///
    /// ### Returns
    /// the canonical, or null (reported, poisoned).
    fn resolve_typeof_type(self, t: *Type?) -> *Type? {
        if t == &null {
            return &null
        }

        if t->canonical != &null {
            return t->canonical
        }

        if t->is_poisoned() || !isa<TypeOfType>(t) {
            return &null
        }

        var *tt = cast<TypeOfType>(t)
        var st  = self.dyn()->sc->rstate.type_state(t)
        if st == ResolveState::InProgress {
            // `var x: typeof x`: the operand needs the type it is to name.
            self.dyn()->sc->diag->report(
                DiagID::SC043E,
                t->range.start,
                "cannot take 'typeof' of an expression whose type depends on this declaration's own type",
            ).first(t->range)->emit()
            t->poison()
            return &null
        }

        if is_null_addr(tt->expr) {
            t->poison()
            return &null
        }

        self.dyn()->sc->rstate.set_type_state(t, ResolveState::InProgress)
        // The operand is never evaluated, and its type is the declared one:
        // no nullness fact of the surrounding body narrows it.
        self.dyn()->flow.enter()
        var et: *Type? = self.dyn()->type_of(tt->expr, &null)
        self.dyn()->flow.leave()
        if t->is_poisoned() {
            self.dyn()->sc->rstate.set_type_state(t, ResolveState::Errored)
            return &null
        }

        if et == &null || tt->expr->is_poisoned() {
            // an overloaded or generic function's name has no one type
            if !tt->expr->is_poisoned() && !self.dyn()->reject_callable_value(tt->expr) {
                self.dyn()->sc->diag->report(
                    DiagID::SC270E,
                    t->range.start,
                    "the type of this expression is not known until the generic is instantiated; 'typeof' of it is not supported yet, write the type out",
                ).first(t->range)->emit()
            }

            t->poison()
            self.dyn()->sc->rstate.set_type_state(t, ResolveState::Errored)
            return &null
        }

        var ft: *Type? = self.fn_value_decay(tt->expr, unwrap!(et))
        var c:  *Type? = self.dyn()->tu.typeof_operand_type(ft)
        var q          = written_quals(t)
        if q != 0 {
            c = self.dyn()->sc->types->qualified(c, q)
        }

        t->canonical = c
        tt->resolved = c
        // T marked the node instantiation-dependent while its type was
        // unknown; a concrete answer is not, or a non-generic body would
        // carry a "dependent" declaration into template-only paths.
        if !(unwrap!(c)->is_dependent() || unwrap!(c)->is_instantiation_dependent()) {
            t->type_flags.clear(Type::TypeFlags::IsInstantiationDependent)
        }

        self.dyn()->sc->rstate.set_type_state(t, ResolveState::Resolved)
        return c
    }

    /// `var i = P` / `var info = typeof x` / `var g = f` (f generic, short
    /// of its arguments, or an overload set): an initializer that names a
    /// type (typeof as a value is a TypeInfo) or a callable types to nothing
    /// by design, so the variable would reach codegen with no type.
    /// ExprTyper::reject_non_value reports it.
    ///
    /// `var f = x.copy` (x concrete, with no member `copy`) is left untyped
    /// and unpoisoned: it names x's copy constructor, which
    /// ConformanceChecking reports with its own message (SC001E), and an
    /// SC094E here would poison the chain before that pass sees it.
    ///
    /// ### Returns
    /// reported.
    priv fn _reject_non_value(self, v: *VariableDecl?) -> bool {
        if v == &null || v->init == &null || unwrap!(v->init)->is_poisoned() {
            return false
        }

        var unsafe *ch = dyn_cast_if_present<ChainExpr>(
            self.dyn()->tu.strip_parens(v->init),
        )

        if self.dyn()->tu.lang_copy_receiver(ch) != &null {
            return false
        }

        if !self.dyn()->reject_non_value(unwrap!(v->init)) {
            return false
        }

        v->poison()
        return true
    }

    /// The inferred slot of `var g = f` (a named function) or `var g = fn
    /// (...) {...}` (a closure that captures nothing), and what `typeof f`
    /// names: the `fn` value, not the raw `unsafe fn` the expression is typed
    /// as (ExprTyper::fn_pointer_type, ControlTyping::type_closure). Nobody
    /// wrote `unsafe`, and `g = <a capturing closure>` later must still be
    /// legal. A value that IS raw by its declaration (a C struct's callback
    /// field, an `unsafe fn` variable) keeps its type.
    fn fn_value_decay(self, init: *Expr, t: *Type) -> *Type? {
        var *c? = canon_unqual(t)
        if c == &null || (!isa<FunctionPointerType>(c)) || !cast<FunctionPointerType>(c)->is_raw {
            return t
        }

        var e                         = self.dyn()->tu.strip_parens(init)
        var names_fn                  = isa_and_present<ClosureExpr>(e)
        var ni:      *NamedIdentExpr? = dyn_cast_if_present<NamedIdentExpr>(e)
        if ni != &null
            && ni->resolved_decl != &null
            && isa_and_present<FunctionDecl>(ni->resolved_decl) {
            names_fn = true
        }

        var ch: *ChainExpr? = dyn_cast_if_present<ChainExpr>(e)
        if ch != &null && ch->steps.size() > 0 {
            var *last = ch->steps.get(ch->steps.size() - 1)
            if last->resolved_decl != &null && isa_and_present<FunctionDecl>(last->resolved_decl) {
                names_fn = true
            }
        }

        if !names_fn {
            return t
        }

        return self.dyn()->sc->types->fn_with_raw(c, false)
    }

    /// The inferred slot of `var x = e` / `var x? = e`. The shorthand wraps
    /// ONE level and never a second: `typeof(e)` is already the nullable
    /// when `e` is one (`var b? = find()` with `find() -> i32?` is `i32?`,
    /// not `(i32?)?`), because the shorthand says "this may be null", not
    /// "add a level". A deliberate `(T?)?` is still writable as a type.
    priv fn _shorthand_type(self, v: *VariableDecl, t: *Type?) -> *Type? {
        var *c? = canon_unqual(t)
        if v->pointer_depth > 0 {
            self._check_pointer_shorthand(v, self._cxx_referee(c))
        }

        // A copy, as `typeof e` already reads it and as C++'s `auto` does:
        // `var c = v.at(i)` is the value `v.at(i)` refers to, never the
        // C++ reference (`unsafe *DirEntry&` from an unordered_map's
        // `op []` failed to unify with a plain `unsafe *DirEntry` arm).
        if !v->nullable_shorthand {
            return self._cxx_referee(c)
        }

        if self.dyn()->nullable_unbound() {
            if v->init != &null {
                self.dyn()->missing_lang_item(unwrap!(v->init), "Null")
            }

            return self._cxx_referee(c)
        }

        // `var *p? = ptrs[0]` of a `vector<*Node?>`: the `?` is about the
        // value the reference refers to, and a nullable reference is no
        // type at all, so the slot is the referee's nullable: `*Node?`,
        // already one, not `(*Node?&)?`.
        return self._nullable_once(self._cxx_referee(c))
    }

    /// `c`, or what it refers to when it is a C++ reference: the stars of
    /// `var *p = ptrs.at(0)` state the pointer `ptrs.at(0)` refers to
    /// (`*Node&`), as for any other read of a reference.
    priv fn _cxx_referee(self, c: *Type?) -> *Type? {
        var *r? = peel_ref(c)
        if r != c {
            return canon_unqual(r)
        }

        return c
    }

    /// `var *y = e` (Compiler/Spec/Nullables.md#declaration-shorthands): the stars state the pointer depth of
    /// `e`'s type, and `unsafe` its outermost pointer's safety. A marker,
    /// never a conversion: `y` is `typeof(e)` whatever is written, and a
    /// wrong marker is an error with a fix-it but does NOT poison `y`, so
    /// its uses type as they would without the stars and nothing cascades.
    ///
    /// Dependent types are decided on the type as written, like `var x? =
    /// t` (1.6): `p: **T` has depth 2 and `var *q = p` is wrong even though
    /// no `T` makes it right. What is NOT decidable is a pointer prefix that
    /// ends in an opaque parameter: `var **q = p` with `p: *T` is right for
    /// `T = *U` and wrong for `T = i32`. Such a decl is accepted when it has
    /// at least the visible stars, and nothing re-checks it per instance
    /// (bodies are typed once, on the dependent type): deferred means
    /// unchecked.
    priv fn _check_pointer_shorthand(self, v: *VariableDecl, c: *Type?) {
        if c == &null {
            return
        }

        var nm = self.dyn()->tu.decl_name(v)
        var wrote = pointer_shorthand_spelling(
            v->pointer_depth,
            v->pointer_unsafe,
        )

        // `var *y = e` with `e: (*T)?`: the value may be null and nothing
        // on the name says so. The `?` is what is missing, not a star.
        var base:  *Type? = c
        var inner: *Type? = self.dyn()->tu.nullable_inner(c)
        if inner != &null {
            base = canon_unqual(inner)
        }

        var shape        = self.dyn()->tu.pointer_shape(unwrap!(base))
        var depth        = shape.depth
        var outer_unsafe = shape.outer_unsafe
        var leaf         = shape.leaf
        var opaque       = leaf != &null && self._is_opaque_dependent(leaf)

        var depth_ok = v->pointer_depth == depth || opaque && v->pointer_depth > depth
        if inner != &null && !v->nullable_shorthand {
            // The `?` and the stars are ONE fix when both are wrong: `var
            // unsafe *x = <*T?>` wants `*x?`. Two separate fix-its, the `?`
            // one restating the written `unsafe *`, left a tool that applies
            // only the first with a nullable RAW pointer.
            var stars_ok = depth == 0 || depth_ok && v->pointer_unsafe == outer_unsafe
            var fixd     = if (depth_ok) => (v->pointer_depth) else => depth
            var want0 = if (stars_ok) => (wrote.copy())
                        else => pointer_shorthand_spelling(fixd, outer_unsafe)
            var b = self.dyn()->sc->diag->report(
                DiagID::SC266E,
                v->name.range.start,
                f"'{wrote}{nm}' is initialized with a nullable '{self.dyn()->tu.str(c)}'; write '{want0}{nm}?' so the declaration says it may be null",
            )

            b.first(v->name.range)
            b.second(unwrap!(v->init)->range, f"this has type '{self.dyn()->tu.str(c)}'")
            if !stars_ok {
                b.fix(v->pointer_range, want0.copy(), f"write '{want0}'")
            }

            b.insert(v->name.range.end, "?", "mark the binding nullable")
            b.emit()
            if !stars_ok {
                return
            }
        }

        if depth == 0 && opaque { // `var *y = t`, `t: T`: undecidable here.
            return
        }

        if depth == 0 {
            var b = self.dyn()->sc->diag->report(
                DiagID::SC266E,
                v->pointer_range.start,
                f"'{wrote}{nm}' declares a pointer, but its initializer has type '{self.dyn()->tu.str(c)}', which is not one",
            )

            b.first(v->pointer_range)
            b.second(unwrap!(v->init)->range, f"this has type '{self.dyn()->tu.str(c)}'")
            b.remove(v->pointer_range, "remove the shorthand")
            b.emit()
            return
        }

        if depth_ok && v->pointer_unsafe == outer_unsafe {
            return
        }

        // One fix-it rewrites both the count and the safety: what the
        // initializer's type spells (the visible stars when it is opaque).
        var want_depth = if (depth_ok) => (v->pointer_depth) else => depth
        var want        = pointer_shorthand_spelling(want_depth, outer_unsafe)
        var msg: string = ""
        if !depth_ok {
            msg = f"'{wrote}{nm}' states a pointer of depth {v->pointer_depth}, but its initializer is '{self.dyn()->tu.str(c)}', a pointer of depth {depth}; write '{want}{nm}'"
        } else if outer_unsafe {
            msg = f"'{wrote}{nm}' declares a safe pointer, but its initializer is the unsafe pointer '{self.dyn()->tu.str(c)}'; write '{want}{nm}'"
        } else {
            msg = f"'{wrote}{nm}' declares an unsafe pointer, but its initializer is the safe pointer '{self.dyn()->tu.str(c)}'; write '{want}{nm}'"
        }

        var b = self.dyn()->sc->diag->report(
            DiagID::SC266E,
            v->pointer_range.start,
            msg.copy(),
        )

        b.first(v->pointer_range)
        b.second(unwrap!(v->init)->range, f"this has type '{self.dyn()->tu.str(c)}'")
        b.fix(v->pointer_range, want, f"write '{want}'")
        b.emit()
    }

    /// A dependent type with no visible shape: a generic parameter (or a
    /// type computed from one) that some argument could make a pointer.
    /// A dependent record, tuple, array or function pointer is never one.
    priv fn _is_opaque_dependent(self, t: *Type?) -> bool {
        if t == &null || !t->is_dependent() {
            return false
        }

        if isa<RecordType>(t) || isa<TupleType>(t) || isa<FixedArrayType>(t) {
            return false
        }

        if isa<VectorType>(t) || isa<MapType>(t) || isa<SetType>(t) {
            return false
        }

        if isa<FunctionPointerType>(t) || isa<NullableType>(t) {
            return false
        }

        return true
    }

    /// `T` -> `T?`, `T?` -> `T?`: what every `?` shorthand (declaration or
    /// binder) makes of the type it infers.
    priv fn _nullable_once(self, c: *Type?) -> *Type? {
        if c == &null || self.dyn()->tu.nullable_inner(c) != &null {
            return c
        }

        return self.dyn()->sc->types->nullable(c)
    }

    /// `var x? = null` (or `&null`): the shorthand infers the payload from
    /// the initializer, and a null literal has none. Caught before typing
    /// the literal so the error names the shorthand, not the generic
    /// "annotate the target" SC076E that `type_null_literal` would give;
    /// same code, it is the same mistake (nothing to infer from).
    priv fn _shorthand_has_source(self, v: *VariableDecl) -> bool {
        if !v->nullable_shorthand || v->init == &null {
            return true
        }

        var e = self.dyn()->tu.strip_parens(v->init)
        if e == &null || !isa_and_present<NullLiteralExpr>(e) {
            return true
        }

        var nm = self.dyn()->tu.decl_name(v)
        var lit = if (cast_present<NullLiteralExpr>(e)->is_ref) => ("&null") else => "null"
        var b = self.dyn()->sc->diag->report(
            DiagID::SC076E,
            unwrap!(v->init)->range.start,
            f"nothing to infer the nullable's type from: '{nm}?' takes its type from the initializer, and '{lit}' has none",
        )

        b.first(unwrap!(v->init)->range)
        b.second(v->range, f"declare the type instead: 'var {nm}: T? = null'")
        b.emit()
        v->poison()
        return false
    }

    priv fn _reject_array_return(self, f: *FunctionDecl, t: *Type?) {
        // A generator yields its element the way a function returns its
        // value, so an array element is refused at the written yield type.
        if f->is_generator && t != &null && self.dyn()->tu.is_generator_handle(t) {
            var args        = self.dyn()->tu.record_args(t)
            var e:   *Type? = null
            if args.size() > 0 {
                e = canon_unqual(args[0])
            }

            if e == &null || !isa<FixedArrayType>(e) || f->return_type == &null {
                return
            }

            {
                var at = unwrap!(f->return_type)->range
                self.dyn()->sc->diag->report(
                    DiagID::SC044E,
                    at.start,
                    f"'{self.dyn()->tu.decl_name((unsafe (f as *Decl)))}' yields an array; an array is not yielded by value, yield '[T]' or a record that holds the array",
                ).first(at)->emit()
            }

            return
        }

        var *c? = canon_unqual(t)
        if c == &null || !isa<FixedArrayType>(c) {
            return
        }

        self.dyn()->sc->diag->report(
            DiagID::SC044E,
            f->range.start,
            f"'{self.dyn()->tu.decl_name((unsafe (f as *Decl)))}' returns an array; an array is not returned by value, return '[T]' or fill an {LangAttrs::quoted(LangAttrs::param_inout())} parameter",
        ).first(f->name.range)->emit()
    }

    /// `t`, held by value at `at` (`what`: "parameter 'a'", "the return
    /// value of 'f'", "field 'x'"), is an abstract class (SC249E, as constructing one is)
    /// or a record only ever forward-declared (SC227E, as a by-value field
    /// of one is in TypeCycleCheck): reported with a note at the method
    /// that keeps it abstract, or at the forward declaration. `forward`:
    /// check the forward-declared case too.
    fn reject_unheld_by_value(self, t: *Type?, at: SourceRange, const what: string, forward: bool) {
        var *c? = if (t != &null && t->canonical != &null) => (canon_unqual(
                      t->canonical,
                  ))
                  else => &null
        if c == &null || !isa<RecordType>(c) {
            return
        }

        var *d? = cast<RecordType>(c)->decl
        if d == &null {
            return
        }

        var dn = self.dyn()->tu.str(c)
        if self.dyn()->sc->only_forward(d) {
            if !forward {
                return
            }

            var b = self.dyn()->sc->diag->report(
                DiagID::SC227E,
                at.start,
                f"{what} holds '{dn}' by value, but '{dn}' is only forward-declared, so its size is unknown",
            )

            b.first(at)
            // On the declaration the body comes from: a body-less partial for
            // an instance it serves, not the instance's range (the primary's).
            var fwd = self.dyn()->sc->body_range(d)
            b.note(
                DiagCode(DiagID::SC227N),
                fwd.start,
                f"'{dn}' is forward-declared here and never defined",
            )->child_first(fwd)
            b.emit()
            return
        }

        var pure: *FunctionDecl? = self.dyn()->tu.first_pure_left(d, c)
        if pure == &null {
            return
        }

        var mname = self.dyn()->tu.decl_name(unwrap!(pure))
        var b = self.dyn()->sc->diag->report(
            DiagID::SC249E,
            at.start,
            f"{what} holds an object of abstract class '{dn}' by value; hold a pointer to it instead",
        )

        b.first(at)
        b.note(
            DiagCode(DiagID::SC249N),
            unwrap!(pure)->range.start,
            f"'{mname}' is pure virtual and nothing overrides it, so '{dn}' is abstract",
        )->child_first(pure->range)
        b.emit()
    }

    /// An array is initialized from a list literal and from nothing else
    /// (LiteralTyping::reject_array_copy, shared with a field initializer).
    priv fn _reject_array_copy(self, v: *VariableDecl, t: *Type?) {
        self.dyn()->reject_array_copy(unwrap!(v->init), t, v->type_)
    }

    /// # traversal overrides (scope)

    fn traverse_function_decl(self, n: *FunctionDecl) -> *FunctionDecl {
        if is_null_addr(n) {
            return n
        }

        if n->is_poisoned() {
            return n
        }

        // Typed already, ahead of the walk, for a loop above it.
        if n != self.dyn()->early_now {
            var early: *[*FunctionDecl] = &self.dyn()->early_typed
            for var i: usize = 0; i < early->size(); ++i {
                if (*early)[i] == n {
                    return n
                }
            }
        }

        // a generic record the signature names is an instance of it, under
        // the bounds the body gets (a member's clause included); a
        // synthesized function's types are checked where they were written.
        if !n->is_implicit {
            var saved: [*ConstraintExpr] = self.dyn()->tu.enter_body(n)
            for var i: usize = 0; i < n->params.size(); ++i {
                var *p = n->params[i]
                if !is_null_addr(p) && !p->is_self {
                    self.dyn()->check_type_bounds(p->type_)
                }
            }

            self.dyn()->check_type_bounds(n->return_type)
            self.dyn()->tu.leave_body(saved)
        }

        // signature pieces first: defaults against their param types. A
        // default may not read another parameter or `self`, and may not be a
        // slice literal (its thunk would return a view of a dead array).
        for var i: usize = 0; i < n->params.size(); ++i {
            var *p = n->params[i]
            if is_null_addr(p) || p->default_val == &null {
                continue
            }

            var *pt? = if (p->type_ != &null) => (unwrap!(p->type_)->canonical) else => &null
            self.dyn()->push_null_target(unwrap!(p->default_val), p->type_, p)
            self.dyn()->type_of(p->default_val, pt)
            self.dyn()->pop_null_target()
            if self.dyn()->reject_slice_literal(
                unwrap!(p->default_val),
                "used as a default argument",
            ) {
                continue
            }

            if pt != &null {
                self.dyn()->check_convertible(p->default_val, pt)
            }

            var scan = DefaultRefScan()
            scan.fn_decl = n
            scan.dispatch_expr(p->default_val)
            if scan.hit != &null {
                var *rp = cast<ParamDecl>(unwrap!(scan.hit->resolved_decl))
                var what = if (rp->is_self) => ("'self'")
                           else => f"parameter '{self.dyn()->tu.param_name(rp)}'"
                self.dyn()->fail(
                    scan.hit,
                    DiagID::SC106E,
                    f"a default argument cannot refer to {what}; a default is evaluated with no access to the call's other arguments",
                )
            }
        }

        // `[T; N]` is a C array: by value it would decay to a pointer and
        // pass by reference. `const` and `@inout` say what is meant.
        for var i: usize = 0; i < n->params.size(); ++i {
            var *p = n->params[i]
            if is_null_addr(p) || p->is_self || p->type_ == &null {
                continue
            }

            var *pc? = canon_unqual(unwrap!(p->type_)->canonical)
            if pc == &null || !isa<FixedArrayType>(pc) {
                continue
            }

            if p->is_const || p->mode != ParamMode::Value {
                continue
            }

            self.dyn()->sc->diag->report(
                DiagID::SC045E,
                p->range.start,
                f"parameter '{self.dyn()->tu.param_name(p)}' takes an array by value; write 'const', {LangAttrs::quoted(LangAttrs::param_inout())}, or take a slice",
            ).first(p->range)->emit()
        }

        // A runtime-array parameter's length is computed from the parameters
        // before it when the call binds them; it reads no later one.
        for var i: usize = 0; i < n->params.size(); ++i {
            var *p = n->params[i]
            if is_null_addr(p) || p->is_self || p->type_ == &null {
                continue
            }

            self.type_runtime_extents(p->type_)
            var *s? = p->type_
            while s != &null && isa<FixedArrayType>(s) {
                var *a = cast<FixedArrayType>(unwrap!(s))
                if a->runtime_extent && a->size_expr != &null {
                    var scan = DefaultRefScan()
                    scan.fn_decl = n
                    scan.from    = i
                    scan.dispatch_expr(a->size_expr)
                    if scan.hit != &null {
                        var pn = self.dyn()->tu.param_name(p)
                        var b = self.dyn()->sc->diag->report(
                            DiagID::SC409E,
                            scan.hit->range.start,
                            f"the length of '{pn}' can name only earlier parameters",
                        )

                        b.first(scan.hit->range)
                        b.note(
                            DiagCode(DiagID::SC409N),
                            p->range.start,
                            f"'{pn}' is declared here",
                        )->child_first(p->range)

                        b.emit()
                    }
                }

                s = a->element
            }
        }

        self._reject_move_of_copy_only(n)

        // A definition takes and returns by value only what can be an
        // object: not an abstract class, not a record only ever forward-
        // declared. Left to clang, both were CL001E on the
        // generated C++. A declaration with no body may name either, as in
        // C++; `const` and `@inout` parameters are references.
        if n->body_kind == FnBodyKind::Block || n->body_kind == FnBodyKind::Expr {
            for var i: usize = 0; i < n->params.size(); ++i {
                var *p = n->params[i]
                if is_null_addr(p)
                    || p->is_self
                    || p->type_ == &null
                    || p->is_const
                    || p->mode != ParamMode::Value {
                    continue
                }

                self.reject_unheld_by_value(
                    p->type_,
                    p->range,
                    f"parameter '{self.dyn()->tu.param_name(p)}'",
                    true,
                )
            }

            if n->return_type != &null && !n->is_noreturn {
                var rr = if (unwrap!(n->return_type)->range.is_valid()) => (unwrap!(n->return_type)->range)
                         else => n->name.range
                // Abstract only: a return of a record never defined is still
                // clang's (CL001E "incomplete result type"), which
                // Tests/codegen/method_name_byte.k leans on until it moves.
                self.reject_unheld_by_value(
                    n->return_type,
                    rr,
                    f"the return value of '{self.dyn()->tu.decl_name((unsafe (n as *Decl)))}'",
                    false,
                )
            }
        }

        self._stamp_no_unwind(n)

        // The generator fact, before anything reads it: the body's `yield`s
        // and `return`s below, then ReturnPathCheck and EmitIR. The WRITTEN
        // `-> yield T` decides, not the canonical Yield<T> (see
        // TypeUtil::is_generator_return).
        n->is_generator = self.dyn()->tu.is_generator_return(n->return_type)
        n->has_yield    = false
        if n->is_generator {
            self._check_generator_kind(n)
        }

        if self._is_main(n) {
            self._check_main_shape(n)
        }

        if n->requires_clause != &null {
            // With the clause in force: `J impl It && J::Item impl Eq` on a
            // member names J::Item through the first conjunct.
            var outer: [*ConstraintExpr] = self.dyn()->tu.enter_body(n)

            var bool_t = self.dyn()->tu.builtin(BuiltinKind::Bool)
            self.dyn()->type_of(n->requires_clause, bool_t)
            // `requires small<T>`: a lone function operand. One inside `||`
            // or `&&` was reported by its operator.
            var leaves: [*Expr]
            conjuncts(n->requires_clause, &leaves)
            for var i: usize = 0; i < leaves.size(); ++i {
                self.dyn()->uncalled_fn(leaves[i], bool_t)
            }

            self.dyn()->tu.leave_body(outer)
        }

        if n->where_clause != &null {
            self.dyn()->require_bool(unwrap!(n->where_clause), "a 'where' clause")
        }

        // `shape { n: e }`: each value as its length field's type; what the
        // clause names is RuntimeShapeCheck's
        var sdc:   *DeclContext? = n->semantic_dc
        var owner: *Decl?        = null
        if sdc != &null {
            owner = sdc->owner_decl()
        }

        for var i: usize = 0; i < n->shape_values.size(); ++i {
            var lf: *FieldDecl? = length_field_named(
                owner,
                n->shape_names[i],
                self.dyn()->sc->ctx,
            )

            var want: *Type? = null
            if lf != &null {
                var lt: *Type? = lf->type_
                if lt != &null {
                    want = lt->canonical
                }
            }

            self.dyn()->type_of(n->shape_values[i], want)
            if want != &null {
                self.dyn()->check_convertible(n->shape_values[i], want)
            }
        }

        var declared: *Type? = null
        if n->return_type != &null {
            declared = unwrap!(n->return_type)->canonical
        }

        if n->is_noreturn {
            declared = self.dyn()->tu.builtin(BuiltinKind::Never)
        }

        if n->return_type == &null && !n->is_noreturn && n->body_kind != FnBodyKind::Expr {
            declared = self.dyn()->tu.builtin(BuiltinKind::Void)
        }

        // An expression body abbreviates `{ return e }` (ExprBodyDesugar), so a
        // written return type types it exactly as that `return` would. Only
        // an unwritten one goes through the demand path, which owns the
        // inference slot; routing a declared one there too would make a
        // recursive call in the body read its own InProgress state (SC043E).
        if n->body_kind == FnBodyKind::Expr {
            if declared == &null {
                self.fn_return_type(n)
                if n->return_type != &null {
                    self._reject_array_return(n, unwrap!(n->return_type)->canonical)
                }

                return n
            }

            self._reject_array_return(n, declared)
            if n->body_expr == &null {
                return n
            }

            self.push_fn_frame(n, declared)
            var saved_unsafe_e = self.dyn()->ovl.unsafe_depth
            self.dyn()->ovl.unsafe_depth = 0
            var *want?        = unwrap!(self.cur_frame())->declared
            var bt:    *Type? = self.dyn()->type_of(n->body_expr, want)
            self.dyn()->reject_slice_literal(
                unwrap!(n->body_expr),
                "returned from a function",
                want,
            )

            if want != &null && self.dyn()->tu.is_void(want) {
                // desugars to `return e;` in a void function: legal C++ only
                // for a void (or never-returning) `e`.
                if bt != &null && !self.dyn()->tu.is_void(bt) && !self.dyn()->tu.is_never(bt) {
                    self.dyn()->sc->diag->report(
                        DiagID::SC050E,
                        unwrap!(n->body_expr)->range.start,
                        f"an expression body of type '{self.dyn()->tu.str(bt)}' in a function returning 'void'",
                    ).first(unwrap!(n->body_expr)->range)->emit()
                }
            } else if want != &null {
                self.dyn()->check_convertible(n->body_expr, want)
            }

            self.dyn()->ovl.unsafe_depth = saved_unsafe_e
            self.pop_frame()
            return n
        }

        self._reject_array_return(n, declared)

        self.push_fn_frame(n, declared)
        var saved_unsafe = self.dyn()->ovl.unsafe_depth
        self.dyn()->ovl.unsafe_depth = 0
        if n->body_block != &null {
            self.dyn()->dispatch_stmt(unwrap!(n->body_block))
            ScopedAllocatorExpand::settle_lead(
                self.dyn()->sc,
                unwrap!(n->body_block),
            )
        }

        self.dyn()->ovl.unsafe_depth = saved_unsafe
        self.pop_frame()
        return n
    }

    /// `@move` on a parameter of a copy-only class: the class has no move,
    /// so the mode promises a hand-off the type cannot make (Doc: Parameter
    /// Modes, `@move` is checked). Patterns only: an instance's `T` is a
    /// generic `@move x: T`, which every type may fill. A C++ declaration
    /// (ffi linkage or a header's) spells its own `T&&` and is left alone.
    priv fn _reject_move_of_copy_only(self, n: *FunctionDecl) {
        if n->has_ffi_linkage() || n->clang_decl != &null || decl_is_instance(n) {
            return
        }

        for var i: usize = 0; i < n->params.size(); ++i {
            var *p = n->params[i]
            if is_null_addr(p) || p->is_self || p->type_ == &null || p->mode != ParamMode::Move {
                continue
            }

            // type written out: inferred through dyn() it stays unresolved in
            // this `: type` body, and unwrap! can't be emitted
            var rd: *Decl? = copy_only_record(
                self.dyn()->sc,
                unwrap!(p->type_)->canonical,
            )

            if rd == &null {
                continue
            }

            var x = copy_only_move_failure(
                self.dyn()->sc,
                unwrap!(rd),
                self.dyn()->tu.param_name(p),
            )

            var at = p->mode_range
            if !at.is_valid() {
                at = p->range
            }

            var b = self.dyn()->sc->diag->report(x.id, at.start, x.msg.copy())
            b.first(p->range)
            x.put_notes(&b)
            if p->mode_range.is_valid() {
                b.remove(
                    p->mode_range,
                    f"remove '{LangAttrs::at(LangAttrs::param_move())}'; a plain parameter takes the copy",
                )
            }

            b.emit()
        }
    }

    /// Writes FunctionDecl::no_unwind, whether the function is spelled
    /// `noexcept` (Conversion::spelled_noexcept), on the whole redeclaration
    /// chain, because C++ requires every declaration of a function to agree
    /// and an attribute may be written on only one of them. `@unwind` and
    /// `@unwind(never)` (or `@no_unwind`) on one function is SC267E.
    priv fn _stamp_no_unwind(self, n: *FunctionDecl) {
        var spell = self.dyn()->conv.spelled_noexcept(n)
        if n->has_ffi_linkage() || n->clang_decl != &null {
            n->no_unwind = spell
            return
        }

        var ring:  [*Decl]
        var no_at: *FunctionDecl? = null
        var un_at: *FunctionDecl? = null
        // Typed: an `@inout` argument binds only where the callee is known.
        var conv: *Conversion = &self.dyn()->conv
        conv->unwind_links(n, &ring, &no_at, &un_at)

        // Reported once, from the link that carries `@unwind`.
        var *off? = no_at
        if off != &null && un_at == n {
            var nm  = self.dyn()->tu.decl_name(n)
            var tbl = self.dyn()->sc->imm_table()
            var old = AttrFacts::find(off, LangAttrs::no_unwind(), tbl) != &null
            var word = if (old) => (LangAttrs::no_unwind())
                       else => LangAttrs::unwind() + "(" + LangAttrs::unwind_never() + ")"
            var never_ = LangAttrs::quoted(word)
            var b = self.dyn()->sc->diag->report(
                DiagID::SC267E,
                n->range.start,
                f"'{nm}' is marked both {LangAttrs::quoted(LangAttrs::unwind())} and {never_}",
            )

            b.first(n->range)
            b.note(
                DiagCode(DiagID::SC267N),
                off->range.start,
                never_ + " is here; it wins: the function is 'noexcept'",
            )->child_first(off->range)
            b.emit()
        }

        var unsafe *head = n->first_decl()
        if decl_is_imported(unsafe (head as *FunctionDecl?)) {
            n->ffi_header_twin = ForeignInstantiate::decl_c_unspecified(
                unsafe (head as *FunctionDecl?),
            )
        }

        for var i: usize = 0; i < ring.size(); ++i {
            cast<FunctionDecl>(ring[i])->no_unwind = spell
        }
    }

    /// The functions that cannot be generators, each for a reason C++ makes
    /// fatal or Kairo makes meaningless. One error, at the name.
    priv fn _check_generator_kind(self, n: *FunctionDecl) {
        var why = ""
        if n->is_operator && n->op_token.size() > 0 && n->op_token[0].kind == TokenKind::KwFinally {
            why = "a destructor cannot be a generator; it runs to completion when the object dies"
        } else if decl_is_ctor(n, self.dyn()->sc->ctx) {
            why = "a constructor cannot be a generator; it returns the object it builds, not a sequence"
        } else if self._is_main(n) {
            why = "'main' cannot be a generator; it returns the process's exit status"
        } else if n->ffi_c_variadic {
            why = "a C-variadic function cannot be a generator; its '...' arguments do not outlive the call"
        } else if n->is_noreturn {
            why = "a function returning '!' cannot be a generator; a generator ends"
        }

        if why.size() == 0 {
            return
        }

        var at = if (n->is_operator) => (n->range) else => n->name.range
        self.dyn()->sc->diag->report(DiagID::SC112E, at.start, why.copy()).first(
            at,
        )->emit()
    }

    /// A free function named `main` at file scope; one in a
    /// `module foo { }` block is the ordinary `foo::main`.
    priv fn _is_main(self, f: *FunctionDecl) -> bool {
        return decl_is_file_main(f, self.dyn()->sc->ctx)
    }

    /// `main` is C++'s `int main`, whose shape C++ fixes: not a template, a
    /// result that converts to `int`, and at most `argc` (`i32`) then `argv`
    /// and `envp` (pointers to pointers to `c_char`). Anything else would be
    /// a backend error, so it is reported here, at the Kairo source.
    priv fn _check_main_shape(self, n: *FunctionDecl) {
        if n->generic_params.size() > 0 {
            self._main_err(
                n->generic_params[0]->range,
                "'main' cannot be generic: it is the program's one entry point",
            )

            return
        }

        if n->return_type != &null && !n->is_generator && !n->is_noreturn {
            var *rt? = unwrap!(n->return_type)->canonical
            if !self._exit_status_type(rt) {
                var ts = self.dyn()->tu.str(rt)
                var at = if (unwrap!(n->return_type)->range.is_valid()) => (unwrap!(n->return_type)->range)
                         else => n->name.range
                self._main_err(
                    at,
                    f"'main' returns the program's exit status, a number; '{ts}' is not one",
                )
            }
        }

        if n->params.size() > 3 {
            self._main_err(
                n->params[3]->range,
                "'main' takes at most three parameters: the argument count, the argument array and the environment",
            )

            return
        }

        for var i: usize = 0; i < n->params.size(); ++i {
            var *p = n->params[i]
            if is_null_addr(p) || p->type_ == &null {
                continue
            }

            var *t? = unwrap!(p->type_)->canonical
            if i == 0 {
                if p->mode != ParamMode::Value || self.dyn()->tu.kind_of(t) != BuiltinKind::I32 {
                    self._main_err(
                        p->range,
                        "the first parameter of 'main' is the argument count, an 'i32'",
                    )
                }

                continue
            }

            var *inner? = self.dyn()->tu.pointee(self.dyn()->tu.pointee(t))
            if p->mode != ParamMode::Value || self.dyn()->tu.kind_of(inner) != BuiltinKind::CChar {
                var what = if (i == 1) => ("argument array") else => "environment"
                self._main_err(
                    p->range,
                    f"parameter {i + 1} of 'main' is the {what}, an 'unsafe *unsafe *c_char'",
                )
            }
        }
    }

    /// A result C++ converts to `main`'s `int`: none, a number, `bool` or
    /// a character.
    priv fn _exit_status_type(self, t: *Type?) -> bool {
        var k = self.dyn()->tu.kind_of(t)
        return self.dyn()->tu.is_void(t)
            || self.dyn()->tu.is_never(t)
            || self.dyn()->tu.is_integer(t)
            || self.dyn()->tu.is_float(t)
            || k == BuiltinKind::Bool
            || k == BuiltinKind::Char
            || is_c_character(k)
    }

    priv fn _main_err(self, at: SourceRange, const msg: string) {
        self.dyn()->sc->diag->report(DiagID::SC001E, at.start, msg.copy()).first(
            at,
        )->emit()
    }

    fn traverse_field_decl(self, n: *FieldDecl) -> *FieldDecl {
        if is_null_addr(n) {
            return n
        }

        if !n->is_implicit {
            self.dyn()->check_type_bounds(n->type_)
        }

        // A field of an abstract class. One only ever forward-declared
        // is TypeCycleCheck's SC227E, which walks every by-value field.
        if n->type_ != &null {
            var fr = if (unwrap!(n->type_)->range.is_valid()) => (unwrap!(n->type_)->range) else => n->range
            self.reject_unheld_by_value(
                n->type_,
                fr,
                f"field '{self.dyn()->sc->ctx->get_spelling(n->name)}'",
                false,
            )
        }

        if n->init != &null {
            var *ft? = if (n->type_ != &null) => (unwrap!(n->type_)->canonical) else => &null
            self.dyn()->flow.enter() // a default runs in no body's state.
            self.dyn()->push_null_target(unwrap!(n->init), n->type_, n)
            self.dyn()->type_of(n->init, ft)
            self.dyn()->pop_null_target()
            self.dyn()->reject_slice_literal(unwrap!(n->init), "used as a field default", ft)
            // An array field is initialized from a list literal, as a `var`
            // is (collections.mdx: an array is not copyable).
            var copied = ft != &null && self.dyn()->reject_array_copy(unwrap!(n->init), ft)
            if ft != &null && !copied {
                self.dyn()->check_convertible(n->init, ft)
            }

            self.dyn()->flow.leave()
        }

        return n
    }

    fn traverse_enum_variant_decl(self, n: *EnumVariantDecl) -> *EnumVariantDecl {
        if is_null_addr(n) {
            return n
        }

        var *edc? = n->semantic_dc
        var *ed? = if (edc != &null) => (dyn_cast_if_present<EnumDecl>(
                       edc->owner_decl(),
                   ))
                   else => &null
        // A closed enum with a discriminant is typed whole, once, by the
        // first ask for its word: this walk or a cast above it.
        if ed != &null && self._values_pick_backing(unwrap!(ed)) {
            self.enum_backing(unwrap!(ed))
            return n
        }

        self._type_variant(n, ed)
        return n
    }

    /// # plain enum word

    /// The word plain enum `en` is stored in: `derives`, else
    /// EnumDecl::backing (EnumNiche::enum_niche_kind). TypeResolve picked
    /// it unless `en` is closed and has a discriminant; then the first ask
    /// types every variant and picks it from their values
    /// (EnumNiche::plain_enum_width). An ask from inside those values (a
    /// cast to `en` in a discriminant) gets u32, the type they are typed in.
    fn enum_backing(self, en: *EnumDecl) -> *Type? {
        var unsafe *def           = en->definition()
        var        d:   *EnumDecl = if (def != &null) => (unsafe (def as *EnumDecl)) else => en
        if d->backing == &null && self._values_pick_backing(d) {
            if self.dyn()->sc->rstate.decl_state(d) == ResolveState::Unresolved
                && self.dyn()->sc->rstate.begin_decl(d, d->range) {
                var max: u64 = 0
                var ok       = true
                for var i: usize = 0; i < d->variants.size(); ++i {
                    var *v = d->variants[i]
                    if is_null_addr(v) {
                        continue
                    }

                    self._type_variant(v, d)
                    if !v->value.ok {
                        ok = false
                    } else if v->value.mag > max {
                        max = v->value.mag
                    }
                }

                d->backing = self.dyn()->tu.builtin(
                    plain_enum_width(d->is_open, d->variants.size(), max),
                )

                self.dyn()->sc->rstate.finish_decl(d, ok)
            }
        }

        return self.dyn()->tu.builtin(enum_niche_kind(en))
    }

    /// `ed`'s variants are typed by enum_backing, not one by one: a plain
    /// enum of this TU with no `derives` whose word TypeResolve left open,
    /// or one enum_backing has already started.
    priv fn _values_pick_backing(self, ed: *EnumDecl) -> bool {
        if ed->is_adt || ed->underlying != &null || ed->is_imported() {
            return false
        }

        if self.dyn()->tu.is_foreign(ed) { // its own TU typed it.
            return false
        }

        return ed->backing == &null
            || self.dyn()->sc->rstate.decl_state(ed) != ResolveState::Unresolved
    }

    /// Type variant `n` of `ed`: its discriminant in the type its values
    /// are checked in (`derives`, else u32), then its value.
    priv fn _type_variant(self, n: *EnumVariantDecl, ed: *EnumDecl?) {
        var u32_t: *Type? = self.dyn()->tu.builtin(BuiltinKind::U32)
        var under: *Type  = unwrap!(u32_t)
        if ed != &null && ed->underlying != &null && unwrap!(ed->underlying)->canonical != &null {
            under = unwrap!(unwrap!(ed->underlying)->canonical)
        }

        var typed_ok = true
        if n->discriminant != &null {
            // An earlier variant named here is its integer value, not an enum
            // object; see ExprTyper::discr_enum.
            var saved = self.dyn()->discr_enum
            self.dyn()->discr_enum = if (ed != &null) => (NameLookup::representative(
                                         ed,
                                     ))
                                     else => null
            self.dyn()->type_of(n->discriminant, under)
            typed_ok = self.dyn()->check_convertible(n->discriminant, under)
            self.dyn()->discr_enum = saved
        }

        self._enum_variant_value(n, ed, under, typed_ok)
        for var i: usize = 0; i < n->payload.size(); ++i {
            self.traverse_field_decl(n->payload[i])
        }
    }

    /// Write EnumVariantDecl::value (this is its one writer): the
    /// discriminant's value, else the previous variant's plus one, else 0.
    /// The RAV visits `variants` in order, so the previous variant's slot,
    /// and every slot a discriminant may name, is already written. An
    /// imported C++ enum is clang's to number and is left alone.
    priv fn _enum_variant_value(self,
                                n:        *EnumVariantDecl,
                                ed:       *EnumDecl?,
                                under:    *Type,
                                typed_ok: bool) {
        n->value = IntConst{}
        if ed != &null && ed->is_imported() {
            return
        }

        var ce  = ConstEval(self.dyn()->sc)
        var pos = (n->index as usize)
        if ed != &null {
            for var i: usize = 0; i < ed->variants.size(); ++i {
                if ed->variants[i] == n {
                    pos = i
                    break
                }
            }
        }

        if n->discriminant != &null {
            // X has already said what is wrong with a discriminant that
            // did not type or convert (SC075E for `256` in a u8 enum).
            if !typed_ok || unwrap!(n->discriminant)->is_poisoned() {
                return
            }

            var c = ce.eval_discriminant(n->discriminant, ed, pos)
            if c.ok && ce.fits(c, under) {
                n->value = c
                self._reject_duplicate_value(n, ed, pos)
                return
            }

            if !c.ok && ce.quiet() {
                return
            }

            if !c.ok {
                var at: *Expr? = if (ce.bad != &null) => (ce.bad) else => n->discriminant
                var why = if (ce.bad_why.size() > 0) => (ce.bad_why.copy())
                          else => "it is not a constant"
                var b = self.dyn()->sc->diag->report(
                    DiagID::SC128E,
                    unwrap!(at)->range.start,
                    f"an enum discriminant must be an integer constant that fits '{self.dyn()->tu.str(under)}'; this one does not evaluate: {why}",
                )

                b.first(unwrap!(at)->range)
                if ce.bad_decl != &null {
                    b.note(
                        ce.bad_decl->range.start,
                        named_declared_here(
                            self.dyn()->tu.decl_name(ce.bad_decl),
                        ),
                    )
                }

                b.emit()
                return
            }

            self._report_value_misfit(
                ed,
                under,
                unwrap!(n->discriminant)->range,
                f"it is {ce.str(c)}",
            )

            return
        }

        if pos == 0 {
            n->value = ce.make(false, 0)
            return
        }

        var *prev? = if (ed != &null
                         && pos < ed->variants.size()) => (ed->variants[pos - 1] as *EnumVariantDecl?)
                     else => &null
        if prev == &null || !prev->value.ok { // the previous one failed, and said so.
            return
        }

        var c = ce.add(prev->value, ce.make(false, 1))
        if ce.fits(c, under) {
            n->value = c
            self._reject_duplicate_value(n, ed, pos)
            return
        }

        // C++ rejects the enumerator too; say it here, where the cause is.
        self._report_value_misfit(
            ed,
            under,
            n->name.range,
            f"'{self.dyn()->tu.decl_name((unsafe (n as *Decl)))}' is one past '{self.dyn()->tu.decl_name((unsafe (prev as *Decl)))}', so it is {ce.str(c)}",
        )
    }

    /// SC130E when `n`, just given its value, repeats the value of a
    /// variant above it. A closed-enum match switches on the enumerators, so
    /// two with one value would be two case labels with one value, which
    /// C++ rejects in the emitted switch, and no arm could tell the two
    /// apart anyway. How either value came about does not matter: written,
    /// computed, or one past the previous. Only the variants above are
    /// compared, so each pair is reported once, at the later one. A variant
    /// whose value failed has no ok slot and takes no part; its error is
    /// already out. An ADT is not checked: its match switches on the tag,
    /// which is the variant's position (MatchLowering), never its value.
    priv fn _reject_duplicate_value(self, n: *EnumVariantDecl, ed: *EnumDecl?, pos: usize) {
        if ed == &null || ed->is_adt || !n->value.ok {
            return
        }

        var lim = if (pos < ed->variants.size()) => (pos) else => ed->variants.size()
        for var i: usize = 0; i < lim; ++i {
            var *a = ed->variants[i]
            if is_null_addr(a) || a == n || !a->value.ok || a->value.overflow {
                continue
            }

            if a->value.neg != n->value.neg || a->value.mag != n->value.mag {
                continue
            }

            var ce = ConstEval(self.dyn()->sc)
            var an = self.dyn()->tu.decl_name(a)
            var b = self.dyn()->sc->diag->report(
                DiagID::SC130E,
                n->name.range.start,
                f"'{self.dyn()->tu.decl_name((unsafe (n as *Decl)))}' has the same value as '{an}' ({ce.str(n->value)})",
            )

            b.first(n->name.range)
            b.note(
                DiagCode(DiagID::SC130N),
                a->name.range.start,
                named_declared_here(an),
            )

            b.emit()
            return
        }
    }

    /// SC128E for a value outside the underlying type, with a note on
    /// where that type comes from.
    priv fn _report_value_misfit(self,
                                 ed:         *EnumDecl?,
                                 under:      *Type,
                                 at:         SourceRange,
                                 const what: string) {
        var b = self.dyn()->sc->diag->report(
            DiagID::SC128E,
            at.start,
            f"an enum discriminant must be an integer constant that fits '{self.dyn()->tu.str(under)}'; {what}, which does not fit",
        )

        b.first(at)
        if ed != &null && ed->underlying != &null && unwrap!(ed->underlying)->range.is_valid() {
            b.note(
                unwrap!(ed->underlying)->range.start,
                "the underlying type is declared here",
            )
        } else if ed != &null {
            b.note(
                ed->name.range.start,
                f"'{self.dyn()->tu.decl_name((unsafe (ed as *Decl)))}' has the default underlying type 'u32'; name a wider one with 'derives'",
            )
        }

        b.emit()
    }

    /// End `n`'s resolution the way it began: with its own frame, or (at the
    /// depth cap) as a bare outcome.
    priv fn _release_local(self, n: *VariableDecl, framed: bool, ok: bool) {
        if framed {
            self.dyn()->sc->rstate.finish_decl(n, ok)
        } else {
            self.dyn()->sc->rstate.settle_decl(n, ok)
        }
    }

    /// `var t = a[i..j]` binds the place form of a split subscript when `a`
    /// is mutable: the binding is a view that may be written
    /// through; `const t = a[i..j]` binds the read form. A declared type
    /// that is a read-only view keeps the read form.
    priv fn _mark_range_binding(self, n: *VariableDecl, declared: *Type?) {
        if n->is_const() || n->init == &null {
            return
        }

        var s: *SubscriptExpr? = subscript_of(n->init)
        if s == &null
            || is_null_addr(s->index)
            || !isa_and_present<RangeExpr>(
                self.dyn()->tu.strip_parens(s->index),
            ) {
            return
        }

        if declared != &null {
            var unsafe *e = self.dyn()->tu.container_elem(declared)
            if !self.dyn()->tu.is_slice(declared) || e == &null || self.dyn()->tu.has_const(e) {
                return
            }
        }

        self.dyn()->mark_subscript_use(unwrap!(n->init), SUB_BIND)
    }

    /// `var b: typeof a` over a runtime array `a`: the type has no length,
    /// so it declares nothing; the length is written out instead.
    priv fn _typeof_runtime_array(self, n: *VariableDecl) {
        var *to? = dyn_cast_if_present<TypeOfType>(n->type_)
        var *ra? = runtime_array_of(n->type_)
        if to == &null || ra == &null || !unwrap!(to)->range.is_valid() {
            return
        }

        var *sc = self.dyn()->sc
        var src = sc->ctx->sm->get_text(unwrap!(to)->expr->range)
        var el  = self.dyn()->tu.str(unwrap!(ra)->element)
        sc->diag->report(
            DiagID::SC410E,
            unwrap!(to)->range.start,
            f"a runtime array's length is not part of its type; write '[{el}; {src}.size()]'",
        ).first(unwrap!(to)->range)->emit()
        unwrap!(n->type_)->poison()
    }

    /// The run-time lengths in `t`, a local's or a parameter's declared type
    /// (`[u8; n]`, `[[u8; n]; m]`), typed where the declaration runs. Each is
    /// an integer of any type, converted to `usize` when it is evaluated.
    fn type_runtime_extents(self, t: *Type?) {
        var *s? = t
        while s != &null && isa<FixedArrayType>(s) {
            var *a = cast<FixedArrayType>(unwrap!(s))
            if a->runtime_extent && a->size_expr != &null {
                var *x   = unwrap!(a->size_expr)
                var *et? = self.dyn()->operand_type(x, &null)
                if et != &null && !x->is_poisoned() && !self.dyn()->tu.is_integer(et) {
                    self.dyn()->sc->diag->report(
                        DiagID::SC407E,
                        x->range.start,
                        f"an array length must be an integer; this is '{self.dyn()->tu.str(et)}'",
                    ).first(x->range)->emit()
                }
            }

            s = a->element
        }
    }

    /// The statements that go ahead of the one being typed: what an array
    /// conversion or a run-time length's test stands for (ArrayConvert).
    /// Already typed; type_block_stmts places them.
    prot var _lead: [*Stmt]
    /// The statement being typed that has another before it in its block.
    priv var _follows: *Stmt? = null
    /// How many arrays took statements of their own, for their names.
    prot var _arrays: usize = 0
    /// _build_array gave a fixed array the repeat literal of a conversion.
    prot var _array_loop: bool = false
    /// The call that is all of the statement being typed (_whole_call), and
    /// the locals its converted arguments were built in.
    prot var _whole:       *CallExpr? = null
    prot var _array_temps: [*Decl]

    /// `n`, declared `declared`, as the array its initializer builds:
    /// `x as [T; e]` and `x.to_arr()` become a repeat literal that copies
    /// `x`, and a list for a run-time length gets the test of the two
    /// lengths (ArrayConvert). Any other initializer is left alone. False
    /// when it was reported.
    priv fn _build_array(self, n: *VariableDecl, @inout declared: *Type?) -> bool {
        var sc:   *SemaContext   = self.dyn()->sc
        var call: *CallExpr?     = to_array_call(sc, n->init)
        var as_:  *TypeCastExpr? = to_array_cast(n->init)
        if call == &null && as_ == &null {
            return self._counted_list(n, declared)
        }

        var at = unwrap!(n->init)->range
        // `[1, 2, 3] as [T; e]` is that literal in a `[T; e]`
        if as_ != &null && isa_and_present<ListLiteralExpr>(strip_parens(as_->operand)) {
            self.type_runtime_extents(as_->target)
            if declared == &null {
                n->type_ = as_->target
                declared = as_->target->canonical
            } else if canon_unqual(declared) != canon_unqual(
                as_->target->canonical,
            )
                || runtime_array_of(declared) != &null
                    && !self._same_extent(n->type_, as_->target) {
                return self._array_gate(
                    at,
                    "a list literal converted to one array type and declared another",
                )
            }

            n->init = as_->operand
            return self._counted_list(n, declared)
        }

        var conv: ArrayConvert = ArrayConvert(sc, at, self._arrays)
        var x:    *Expr        = conv.source(call, as_)
        var inner: *CallExpr? = if (as_ != &null) => (to_array_call(sc, x)) else => &null
        if inner != &null { // `s.to_arr() as [T; e]` copies `s` once
            x = conv.receiver(unwrap!(inner))
        }

        var st: *Type? = self.dyn()->type_of(x, &null)
        if x->is_poisoned() {
            return false
        }

        if st == &null {
            return self._array_gate(
                at,
                "converting a value only the instance can type to an array",
            )
        }

        var seq:  *Type?           = canon_unqual(self.dyn()->tu.as_value(unwrap!(st)))
        var from: *FixedArrayType? = dyn_cast_if_present<FixedArrayType>(seq)
        var el:   *Type?           = self._sequence_elem(seq)
        // no sequence, or a member the program declares itself: typed as
        // written
        if el == &null || (call != &null || inner != &null) && self._declares_to_array(unwrap!(seq)) {
            return true
        }

        var to: *FixedArrayType? = if (as_ != &null) => (dyn_cast_if_present<FixedArrayType>(
                                       as_->target->canonical,
                                   ))
                                   else => from
        if to == &null {
            to = runtime_array_of(sc->types->runtime_array(el))
        }

        var ts = self.dyn()->tu.str(unwrap!(to))
        if canon_unqual(unwrap!(to)->element) != el {
            self.dyn()->fail(
                n->init,
                DiagID::SC027E,
                f"no conversion from '{self.dyn()->tu.str(seq)}' to '{ts}': the elements are copied as they are",
            )

            return false
        }

        if from != &null
            && from->has_number()
            && to->has_number()
            && from->size_bits != to->size_bits {
            return self._array_error(
                at,
                f"'{self.dyn()->tu.str(from)}' cannot become '{ts}': the lengths differ",
            )
        }

        var want: *FixedArrayType? = dyn_cast_if_present<FixedArrayType>(
            canon_unqual(declared),
        )

        if declared != &null && want != to {
            if want == &null {
                return self._not_in_place(at)
            }

            // `[T; 3]` for a `[T; n]`, the reverse, or another element
            unwrap!(n->init)->type_ = to
            if !self.dyn()->reject_array_copy(unwrap!(n->init), declared, n->type_) {
                return true
            }

            return false
        }

        var runtime = to->runtime_extent
        var dt: *FixedArrayType? = dyn_cast_if_present<FixedArrayType>(n->type_)
        var dx: *Expr? = if (runtime && declared != &null && dt != &null) => (dt->size_expr)
                         else => &null
        if dx != &null && as_ == &null {
            var src = sc->ctx->sm->get_text(at)
            var tn  = sc->ctx->sm->get_text(unwrap!(n->type_)->range)
            return self._array_error(
                at,
                f"'{src}' has the length of what it copies; a declared length takes 'as': write '{src} as {tn}'",
            )
        }

        if is_global_storage(n) {
            return self._array_gate(
                at,
                "converting to an array in a global, 'static' or 'thread' variable",
            )
        }

        var copy: *Decl? = null
        if !self._array_elem_copy(at, unwrap!(el), &copy) {
            return false
        }

        // the source, read through one view; a temporary vector is kept
        var x0: *Expr = x
        if self.dyn()->tu.is_vector_like(seq) && !x->is_lvalue() {
            x = conv.use(conv.bind("arrown", seq, x))
        }

        var src: *VariableDecl = conv.bind(
            "arrsrc",
            self.dyn()->tu.slice_of(sc->types->qualified(unwrap!(el), QUAL_CONST)),
            x,
        )

        // the source's own length, unless the array's is another value
        var count: *Expr = if (to->has_number()) => (conv.number(
                               to->size_bits as u64,
                           ))
                           else => conv.size(src)
        if as_ != &null && (runtime || from != to) {
            self.type_runtime_extents(as_->target)
            var wt: *FixedArrayType? = dyn_cast_if_present<FixedArrayType>(
                as_->target,
            )

            var ext: *Expr? = if (wt != &null) => (wt->size_expr) else => &null
            if !to->has_number() && ext == &null {
                return self._array_gate(
                    at,
                    "converting to an array type named through another name",
                )
            }

            var proven = runtime && is_size_of(sc, ext, x0)
            if !proven && from != &null && from->has_number() && runtime {
                var want_n: u64 = 0
                if self._known_length(ext, &want_n) {
                    proven = want_n == from->size_bits as u64
                    if !proven {
                        return self._array_error(
                            at,
                            f"'{self.dyn()->tu.str(from)}' cannot become '{sc->ctx->sm->get_text(as_->target->range)}': the lengths differ",
                        )
                    }
                }
            }

            if !proven {
                var need: *VariableDecl? = null
                if runtime {
                    need = conv.length(unwrap!(ext))
                } else if !to->has_number() {
                    need = conv.bind(
                        "arrlen",
                        sc->builtin(BuiltinKind::USize),
                        unwrap!(ext),
                    )
                }

                if !self._array_check(&conv, src, need, to->size_bits as u64) {
                    return false
                }
            }

            if dx != &null && !same_read(sc, dx, ext) {
                var also: *VariableDecl = conv.length(unwrap!(dx))
                if !self._array_check(&conv, src, also, 0) {
                    return false
                }
            }
        }

        if dx != &null {
            unwrap!(dt)->size_expr = conv.size(src)
        }

        n->init = conv.elements(src, copy, count)
        if declared == &null && !runtime {
            n->type_ = to
            declared = to
        }

        self._place_lead(&conv)
        self._array_loop = !runtime
        if dx != &null {
            self.type_runtime_extents(n->type_)
        }

        return true
    }

    /// `var a: [T; e] = [..]` with a run-time `e`: the count against `e`,
    /// tested before an element is built. No test when the list is `[x; e]`.
    priv fn _counted_list(self, n: *VariableDecl, declared: *Type?) -> bool {
        var l: *ListLiteralExpr? = dyn_cast_if_present<ListLiteralExpr>(
            strip_parens(n->init),
        )

        var ra: *FixedArrayType? = runtime_array_of(declared)
        var t:  *FixedArrayType? = dyn_cast_if_present<FixedArrayType>(n->type_)
        if l == &null
            || l->is_poisoned()
            || ra == &null
            || t == &null
            || t->size_expr == &null
            || runtime_array_of(ra->element) != &null
            || is_global_storage(n) {
            return true // FeatureGate's, where it has no lowering
        }

        n->init = l
        var have_n = l->elements.size() as u64
        var known  = true
        if l->repeat_count != &null {
            var ct: *Type? = self.dyn()->operand_type(
                unwrap!(l->repeat_count),
                &null,
            )

            if unwrap!(l->repeat_count)->is_poisoned() {
                return false
            }

            if same_read(self.dyn()->sc, l->repeat_count, t->size_expr)
                || !self.dyn()->tu.is_integer(ct) { // SC407E, from the literal
                return true
            }

            known = self._known_length(l->repeat_count, &have_n)
        }

        var need_n: u64 = 0
        if known && self._known_length(t->size_expr, &need_n) {
            if have_n == need_n {
                // nothing tests the list against a second read of a volatile
                // length, so the array has the length compared here
                var ce = ConstEval(self.dyn()->sc)
                if !ce.eval_int(t->size_expr).ok || ce.reads_volatile {
                    t->size_expr = ArrayConvert(
                        self.dyn()->sc,
                        l->range,
                        self._arrays,
                    ).number(need_n)
                    self.type_runtime_extents(n->type_)
                }

                return true
            }

            self.dyn()->fail(
                l,
                DiagID::SC079E,
                f"'{self.dyn()->sc->ctx->sm->get_text(t->range)}' needs {need_n} elements; the list has {have_n}",
            )

            return false
        }

        var conv: ArrayConvert = ArrayConvert(
            self.dyn()->sc,
            l->range,
            self._arrays,
        )

        var need: *VariableDecl = conv.length(unwrap!(t->size_expr))
        t->size_expr = conv.use(need)
        var have: *VariableDecl? = null
        if l->repeat_count != &null {
            self._arrays += 1
            var more: ArrayConvert = ArrayConvert(
                self.dyn()->sc,
                l->range,
                self._arrays,
            )

            have = more.length(unwrap!(l->repeat_count))
            conv.lead.push(more.lead[0])
            l->repeat_count = more.use(unwrap!(have))
        }

        if !self._array_check(&conv, have, need, l->elements.size() as u64) {
            return false
        }

        self._place_lead(&conv)
        self.type_runtime_extents(n->type_)
        return true
    }

    /// The value of length `e`, when it is a constant (a `const` name with a
    /// constant initializer is one).
    priv fn _known_length(self, e: *Expr?, @inout out: u64) -> bool {
        if e == &null {
            return false
        }

        var sc: *SemaContext = self.dyn()->sc
        var ce               = ConstEval(sc)
        var c                = ce.eval_int(e)
        if !c.ok || c.overflow || c.neg {
            return false
        }

        out = c.mag
        return true
    }

    /// Runtime arrays `a` and `b`, as written, have the same length.
    priv fn _same_extent(self, a: *Type?, b: *Type?) -> bool {
        var x: *FixedArrayType? = dyn_cast_if_present<FixedArrayType>(a)
        var y: *FixedArrayType? = dyn_cast_if_present<FixedArrayType>(b)
        return x != &null && y != &null && same_read(self.dyn()->sc, x->size_expr, y->size_expr)
    }

    /// The test of `have` elements against `need`: a view's `size()`, a
    /// count's variable, or `n` for the one that is null.
    priv fn _array_check(self,
                         conv: *ArrayConvert,
                         have: *VariableDecl?,
                         need: *VariableDecl?,
                         n:    u64) -> bool {
        var d: *Decl? = self.dyn()->sc->well_known->get(
            WellKnownType::ArraySizeError,
        )

        if d == &null {
            return self._array_gate(
                conv->at(),
                "a length tested at run time without the builtin library's 'ArraySizeError'",
            )
        }

        conv->check(
            unwrap!(d),
            self._array_length(conv, have, n),
            self._array_length(conv, have, n),
            self._array_length(conv, need, n),
            self._array_length(conv, need, n),
        )

        return true
    }

    priv fn _array_length(self, conv: *ArrayConvert, v: *VariableDecl?, n: u64) -> *Expr {
        if v == &null {
            return conv->number(n)
        }

        return if (self.dyn()->tu.is_slice(v->type_)) => (conv->size(unwrap!(v))) else => conv->use(unwrap!(v))
    }

    /// Types what `conv` minted and leaves it for type_block_stmts.
    priv fn _place_lead(self, conv: *ArrayConvert) {
        self._arrays += 1
        for var i: usize = 0; i < conv->lead.size(); ++i {
            self.dyn()->dispatch_stmt(conv->lead[i]) // discard
            self._lead.push(conv->lead[i])
        }
    }

    /// How an element `el` is copied: as a plain read when its type copies
    /// implicitly (`copy` stays null), else through builtin's `copy`, whose
    /// bound asks a type parameter for Copyable. False: SC083E.
    priv fn _array_elem_copy(self, at: SourceRange, el: *Type, @inout copy: *Decl?) -> bool {
        var sc: *SemaContext = self.dyn()->sc
        if !el->is_dependent() && !el->is_instantiation_dependent() {
            var *id?          = sc->well_known->get(WellKnownType::Copyable)
            var none: [*Type]
            if isa<FixedArrayType>(el)
                || id != &null
                    && !self.conforms_to(
                        el,
                        sc->types->record(
                            NameLookup::representative(id),
                            unsafe &none,
                        ),
                    ) {
                var b = sc->diag->report(
                    DiagID::SC083E,
                    at.start,
                    f"'{self.dyn()->tu.str(el)}' is not Copyable; an array built from a sequence copies its elements",
                )

                b.first(at)
                b.emit()
                return false
            }

            if !moves_on_pass(sc, el) {
                return true
            }
        }

        copy = sc->well_known->get(WellKnownType::CopyFn)
        return copy != &null
            || self._array_gate(
                at,
                "copying elements without the builtin library's 'copy'",
            )
    }

    fn conforms_to(self, t: *Type, iface: *Type?) -> bool {
        var sc:   *SemaContext = self.dyn()->sc
        var *row?              = ConformanceChecking(sc).conforms(t, iface)
        return row != &null && row->ok
    }

    /// The element of `t`, a slice, a vector or an array, with no `const`;
    /// null for any other type.
    priv fn _sequence_elem(self, t: *Type?) -> *Type? {
        var *tu = &self.dyn()->tu
        if t == &null
            || !tu->is_slice(t) && !tu->is_vector_like(t) && !isa<FixedArrayType>(unwrap!(t)) {
            return &null
        }

        return canon_unqual(tu->container_elem(t))
    }

    /// An `extend` gives `t`, or the view an array is read through, a
    /// `to_arr` of its own.
    priv fn _declares_to_array(self, t: *Type) -> bool {
        var name = DeclName::ident(
            self.dyn()->sc->imm_table()->intern_ident_copy(to_array_name()),
        )

        var view:  *Type?  = self.dyn()->tu.array_view(t)
        var found: [*Decl]
        self.dyn()->ml.lookup(
            if (view != &null) => (view) else => t,
            name,
            &found,
        )

        return found.size() > 0
    }

    /// `e`, in a place that takes a value, builds an array: SC001E, and
    /// true. ExprTyper asks before it types a call or a cast as itself;
    /// the one that is an array's initializer never gets here.
    fn reject_array_value(self, e: *Expr) -> bool {
        var call: *CallExpr?     = to_array_call(self.dyn()->sc, e)
        var as_:  *TypeCastExpr? = to_array_cast(e)
        if call == &null && as_ == &null {
            return false
        }

        var conv: ArrayConvert = ArrayConvert(
            self.dyn()->sc,
            e->range,
            self._arrays,
        )

        var x: *Expr = conv.source(call, as_)
        if as_ != &null && to_array_call(self.dyn()->sc, x) != &null {
            self._not_in_place(e->range)
            e->poison()
            return true
        }

        // a literal takes a fixed array's type from the cast
        var to: *Type? = null
        if as_ != &null {
            to = as_->target->canonical
        }

        if as_ != &null
            && runtime_array_of(to) == &null
            && isa_and_present<ListLiteralExpr>(strip_parens(x)) {
            return false
        }

        var st: *Type? = self.dyn()->type_of(x, to)
        if x->is_poisoned() {
            e->poison()
            return true
        }

        if st == &null {
            return false
        }

        var seq: *Type? = canon_unqual(self.dyn()->tu.as_value(unwrap!(st)))
        // `a as [i32; 3]` with `a` one already: a redundant cast
        if self._sequence_elem(seq) == &null
            || call != &null && self._declares_to_array(unwrap!(seq))
            || as_ != &null && seq == to && runtime_array_of(to) == &null {
            return false
        }

        self._not_in_place(e->range)
        e->poison()
        return true
    }

    priv fn _not_in_place(self, at: SourceRange) -> bool {
        return self._array_error(
            at,
            f"'{self.dyn()->sc->ctx->sm->get_text(at)}' builds an array in place; it can only initialise an array declaration",
        )
    }

    priv fn _array_error(self, at: SourceRange, const msg: string) -> bool {
        self.dyn()->sc->diag->report(DiagID::SC001E, at.start, msg.copy()).first(
            at,
        )->emit()
        return false
    }

    priv fn _array_gate(self, at: SourceRange, const what: string, const how: string = "") -> bool {
        var b = self.dyn()->sc->diag->report(
            DiagID::SC116E,
            at.start,
            f"{what} is not yet supported",
        )

        b.first(at)
        if how != "" {
            b.note(how.copy())
        }

        b.emit()
        return false
    }

    /// Records `e`, all of a statement's expression, when it is a call, or
    /// `x = f(..)` to a plain place: one of the call's arguments may be a
    /// converted array (place_array_args).
    priv fn _whole_call(self, e: *Expr?) {
        var x: *Expr? = strip_parens(e)
        var asn: *AssignOperatorExpr? = dyn_cast_if_present<AssignOperatorExpr>(
            x,
        )

        if asn != &null && asn->op_token.kind == TokenKind::OpEqual && LowerSynth::pure(asn->lhs) {
            x = strip_parens(asn->rhs)
        }

        self._whole = dyn_cast_if_present<CallExpr>(x)
    }

    /// `f(s as [T; n])` and `f(s.to_arr())`: the array is a local built
    /// ahead of the statement, when the call is the whole of it and nothing
    /// that runs before the argument has an effect the order would show.
    fn place_array_args(self, n: *CallExpr) {
        var sc:   *SemaContext = self.dyn()->sc
        var whole              = self._whole == n
        var quiet              = LowerSynth::pure(n->callee)
        self._whole = &null
        for var i: usize = 0; i < n->args.size(); ++i {
            var a: *Expr = n->args[i]
            if is_null_addr(a) {
                continue
            }

            if to_array_call(sc, a) == &null && to_array_cast(a) == &null
                || isa_and_present<ListLiteralExpr>(
                    strip_parens(
                        if (to_array_cast(a) != &null) => (unwrap!(to_array_cast(a))->operand) else => a,
                    ),
                ) {
                quiet = quiet && LowerSynth::pure(a)
                continue
            }

            if !whole || !quiet {
                self._array_gate(
                    a->range,
                    "converting to an array in an argument of a call that is part of a larger expression, or after an argument with an effect,",
                    "build the array in a 'const' ahead of the statement and pass that",
                )

                a->poison()
                continue
            }

            var conv: ArrayConvert = ArrayConvert(sc, a->range, self._arrays)
            self._arrays += 1
            var v: *VariableDecl = conv.bind("arrarg", &null, a)
            self.dyn()->dispatch_stmt(conv.lead[0])
            if unwrap!(v->init)->is_poisoned() {
                a->poison()
                continue
            }

            self._lead.push(conv.lead[0])
            self._array_temps.push(v)
            *n->args.get(i) = conv.use(v)
        }
    }

    /// `e` is a converted argument's local (place_array_args), given to a
    /// parameter of type `t`, which is no array: SC001E, and true.
    fn reject_array_arg(self, e: *Expr?, t: *Type?) -> bool {
        var *id? = dyn_cast_if_present<NamedIdentExpr>(e)
        if id == &null || t == &null || isa_and_present<FixedArrayType>(canon_unqual(t)) {
            return false
        }

        for var i: usize = 0; i < self._array_temps.size(); ++i {
            if id->resolved_decl == self._array_temps[i] {
                self._not_in_place(id->range)
                return true
            }
        }

        return false
    }

    fn traverse_variable_decl(self, n: *VariableDecl) -> *VariableDecl {
        if is_null_addr(n) {
            return n
        }

        if n->is_poisoned() {
            return n
        }

        var declared: *Type? = null
        if n->type_ != &null {
            if unwrap!(n->type_)->canonical == &null {
                self.resolve_typeof_type(n->type_)
            }

            self.type_runtime_extents(n->type_)
            self._typeof_runtime_array(n)

            if unwrap!(n->type_)->is_poisoned() {
                if n->init != &null {
                    self.dyn()->type_of(n->init, &null)
                }

                return n
            }

            declared = unwrap!(n->type_)->canonical
            if !n->is_implicit {
                self.dyn()->check_type_bounds(n->type_)
            }
        }

        if n->init == &null {
            if n->type_ == &null {
                var nm = self.dyn()->tu.decl_name((unsafe (n as *Decl)))
                self.dyn()->sc->diag->report(
                    DiagID::SC046E,
                    n->range.start,
                    if (n->default_init.is_valid()) => (f"'= default' takes its value from the type, and '{nm}' declares none; write '{nm}: T = default'")
                    else => f"'{nm}' has neither a type nor an initializer",
                ).first(n->range)->emit()
                n->poison()
            }

            self.dyn()->flow.define(n) // `var x: T?` starts null.
            return n
        }

        var st = self.dyn()->sc->rstate.decl_state(n)
        if st != ResolveState::Unresolved { // demand-typed already.
            return n
        }

        // Refused only at the depth cap (Unresolved is tested above): the
        // walk types the declaration anyway, it needs no frame to, but then
        // it owns none to pop.
        var framed = self.dyn()->sc->rstate.begin_decl(n, n->range)
        if !self._shorthand_has_source(n) {
            self._release_local(n, framed, false)
            return n
        }

        if !self._build_array(n, &declared) {
            unwrap!(n->init)->poison()
            self._release_local(n, framed, false)
            return n
        }

        // a converted array is filled in a loop, whatever its length
        var *fill? = dyn_cast_if_present<ListLiteralExpr>(n->init)
        var loops  = self._array_loop
        self._array_loop = false
        self._mark_range_binding(n, declared)
        if !is_global_storage(n) {
            self._whole_call(n->init)
        }

        self.dyn()->push_null_target(unwrap!(n->init), n->type_, n)
        var t: *Type? = self.dyn()->type_of(n->init, declared)
        self.dyn()->pop_null_target()
        if loops && fill != &null {
            fill->repeat_known  = false
            fill->repeat_extent = true
        }

        self.dyn()->mark_list_storage(unwrap!(n->init))
        self._reject_array_copy(
            n,
            if (declared != &null) => (declared) else => t,
        )

        var ok = true
        if declared != &null
            && (self.dyn()->reject_temp_array_view(
                    unwrap!(n->init),
                    declared,
                    "used to initialize a variable",
                )
                || self.dyn()->reject_temp_conv_pointer(
                    unwrap!(n->init),
                    declared,
                    n->range.start,
                )) {
            ok = false
        } else if declared != &null {
            ok = self.dyn()->check_convertible(n->init, declared)
        } else if t != &null {
            // `var x = f()` with a `void` call is a `void` local like any other.
            // `var *d = x` states a pointer, not a nullable: a proven `x:
            // *T?` is read as its value, as `var d: *T = x` reads it.
            // Unproven, `x` stays `*T?` and the shorthand check reports it.
            if n->pointer_depth > 0 && !n->nullable_shorthand {
                t = self.dyn()->value_if_proven(unwrap!(n->init), t)
            }

            n->type_ = self._shorthand_type( // inferred slot := the value's type (a copy has no cv), `?` applied.
                unsafe (n as *VariableDecl),
                self.fn_value_decay(unwrap!(n->init), unwrap!(t)),
            )

            if self.dyn()->reject_const_vector(unwrap!(n->init), unwrap!(t)) {
                ok = false
            }
        } else if self._reject_non_value(n) {
            ok = false
        } else if unwrap!(n->init)->is_poisoned() {
            ok = false
        }

        self._release_local(n, framed, ok)
        if ok { // the value SETS the state (Compiler/Spec/Nullables.md#definitions-and-conditions).
            self.dyn()->flow.define(n)
        }

        return n
    }

    /// # statements

    fn traverse_expression_stmt(self,
                                n: *Statements::ExpressionStmt) -> *Statements::ExpressionStmt {
        if is_null_addr(n) || is_null_addr(n->expr) {
            return n
        }

        // Read before `n` is typed: a block inside it sets its own.
        var follows = self._follows == unsafe (n as *Stmt)
        self._mark_store(n->expr)
        self._whole_call(n->expr)
        var t: *Type? = self.dyn()->type_of(n->expr, &null)
        if t != &null && self.dyn()->tu.is_never(t) { // a `-> !` call ends the path.
            self.dyn()->flow.diverge()
        }

        if t == &null {
            self.dyn()->reject_non_value(n->expr)
        }

        // An attributed statement (`@note` NL `p`) was written to be there.
        if t != &null && !n->has_attribute() && self._discards_pure_value(n->expr) {
            // `x = a` NEWLINE `+ b` is two statements (a newline ends one), and
            // the value of the first is not what the two lines read as. That has
            // a code of its own, an error by default (_apply_invocation)
            var continues = follows && self._opens_as_continuation(n->expr)
            var b = self.dyn()->sc->diag->report(
                if (continues) => (DiagID::SC520W) else => (DiagID::SC268W),
                n->expr->range.start,
                if (continues) => ("a newline ends a statement: an operator that continues the line above belongs at the end of that line")
                else => ("expression result unused; the statement has no effect"),
            )

            b.first(n->expr->range)
            b.emit()
        } else if t != &null && !n->has_attribute() {
            self._warn_dropped_must_use(n->expr)
        }

        return n
    }

    /// Whether the statement `e` reads as the rest of the line above: it
    /// opens its line with an operator or `(`, and that line holds code.
    priv fn _opens_as_continuation(self, e: *Expr) -> bool {
        var *sm = self.dyn()->sc->ctx->sm
        var at  = sm->get_line_col(e->range.start)
        if at.line < 2 || at.column < 1 {
            return false
        }

        var fid           = sm->resolve(e->range.start).fid as u32
        var above: string = sm->get_line_text(fid, (at.line - 1) as u32)
        var j             = self._indent_of(above)
        if j == above.size()
            || j + 1 < above.size()
                && above[j] == ('/' as u8)
                && (above[j + 1] == ('/' as u8) || above[j + 1] == ('*' as u8)) {
            return false
        }

        // the last line of a block comment holds no code
        if above.trim().ends_with("*/") && !("/*" in above) {
            return false
        }

        var line  = sm->get_line_text(fid, at.line as u32)
        var first = self._indent_of(line)
        var col   = (at.column - 1) as usize
        if first > col || col >= line.size() {
            return false
        }

        // the statement's own range starts inside its parentheses
        for var k: usize = first; k < col; ++k {
            if line[k] != ('(' as u8) {
                return false
            }
        }

        // `!` and `~` are only ever a prefix: nothing above goes on with them
        var opens = "+-*/%&|^<>=?.("
        for var k: usize = 0; k < opens.size(); ++k {
            if line[first] == opens[k] {
                return true
            }
        }

        return false
    }

    priv fn _indent_of(self, const line: string) -> usize {
        var i: usize = 0
        while i < line.size() && (line[i] == (' ' as u8) || line[i] == ('\t' as u8)) {
            ++i
        }

        return i
    }

    /// The statement `e` is a call (through `await` or `!`) of a function
    /// marked `@must_use` that returns a value: dropping it warns, and
    /// `var _ = e` keeps it on purpose. The callee is the declaration the call
    /// is bound to, so a call through a pointer or a virtual override is judged
    /// by the declaration it names.
    priv fn _warn_dropped_must_use(self, e_in: *Expr) {
        var e: *Expr? = strip_parens(e_in)
        while true {
            var *aw? = dyn_cast_if_present<AwaitExpr>(e)
            if aw != &null {
                e = strip_parens(aw->operand)
                continue
            }

            var *uw? = dyn_cast_if_present<UnwrapExpr>(e)
            if uw != &null {
                e = strip_parens(uw->operand)
                continue
            }

            break
        }

        var *call? = dyn_cast_if_present<CallExpr>(e)
        if call == &null || call->is_poisoned() || call->is_instantiation_dependent() {
            return
        }

        if !e_in->range.start.is_valid() || self.dyn()->tu.is_void(call->type_) {
            return
        }

        var *f? = dyn_cast_if_present<FunctionDecl>(callee_decl(call))
        if f == &null {
            return
        }

        var m: Marking = attr_marking(self.dyn()->sc, f, LangAttrs::must_use())
        var *mark? = m.entry
        if mark == &null {
            return
        }

        var nm = self.dyn()->tu.decl_name(unsafe (unwrap!(f) as *Decl))
        var b = self.dyn()->sc->diag->report(
            DiagID::SC268W,
            e_in->range.start,
            f"the result of '{nm}' is dropped, and '{nm}' is marked {LangAttrs::quoted(LangAttrs::must_use())}",
        )

        b.first(e_in->range)
        b.note(unwrap!(mark)->range.start, f"'{nm}' was marked {LangAttrs::quoted(LangAttrs::must_use())} here")
        b.insert(
            e_in->range.start,
            "var _ = ",
            "write 'var _ = ...' to drop the result on purpose",
        )

        b.emit()
    }

    /// `e` is evaluated for its effect only (a whole statement, a `for`
    /// loop's update). When it is a plain `x[k] = v`, nothing reads the
    /// assignment's result, so the subscript may store through the setter
    /// form of `op []=`: marked STORE. An assignment in any other position
    /// keeps the place form.
    priv fn _mark_store(self, e: *Expr) {
        var asn: *AssignOperatorExpr? = dyn_cast_if_present<AssignOperatorExpr>(
            self.dyn()->tu.strip_parens(e),
        )

        if asn == &null || asn->op_token.kind != TokenKind::OpEqual || is_null_addr(asn->lhs) {
            return
        }

        var target: *SubscriptExpr? = subscript_of(asn->lhs)
        if target != &null {
            target->place_ctx = SUB_STORE
        }
    }

    /// `e` computes a value and does nothing else: a literal, a bare name (not
    /// a `void` one),
    /// or a BUILTIN unary / binary operator (not `++`/`--`, not a user `op`,
    /// which may act, and not `&&` / `||` / `??`, which are control flow).
    priv fn _discards_pure_value(self, e_in: *Expr) -> bool {
        var e: *Expr? = self.dyn()->tu.strip_parens(e_in)
        if e == &null || e->is_poisoned() || e->is_instantiation_dependent() {
            return false
        }

        if !e->range.start.is_valid() { // synthesized, not written.
            return false
        }

        // The unit value is the point of `void`: naming it is legal.
        if self.dyn()->tu.is_void(e->type_) {
            return false
        }

        var k = e->kind
        if k == ExprKind::IntegerLiteralExpr
            || k == ExprKind::FloatingLiteralExpr
            || k == ExprKind::StringLiteralExpr
            || k == ExprKind::CharacterLiteralExpr
            || k == ExprKind::BooleanLiteralExpr
            || k == ExprKind::NullLiteralExpr
            || k == ExprKind::NamedIdentExpr {
            return true
        }

        if k == ExprKind::UnaryOperatorExpr {
            var *u = cast<UnaryOperatorExpr>(e)
            if u->is_mode_marker || u->resolved_op != &null {
                return false
            }

            var uk = u->op_token.kind
            if uk == TokenKind::OpPlusPlus || uk == TokenKind::OpMinusMinus {
                return false
            }

            return u->fix == UnaryOperatorExpr::Fix::Prefix
        }

        if k == ExprKind::BinaryOperatorExpr {
            var *bo = cast<BinaryOperatorExpr>(e)
            if bo->resolved_op != &null {
                return false
            }

            var bk = bo->op_token.kind
            if bk == TokenKind::OpAmpAmp
                || bk == TokenKind::OpPipePipe
                || bk == TokenKind::OpQuestionQuestion {
                return false
            }

            return true
        }

        return false
    }

    fn traverse_return_stmt(self, n: *Statements::ReturnStmt) -> *Statements::ReturnStmt {
        if is_null_addr(n) {
            return n
        }

        self._type_return(n)
        self.dyn()->flow.diverge()
        return n
    }

    fn traverse_break_stmt(self, n: *Statements::BreakStmt) -> *Statements::BreakStmt {
        if is_null_addr(n) {
            return n
        }

        self.dyn()->flow.on_break(
            if (n->has_label) => (self.dyn()->sc->ctx->get_spelling(n->label)) else => "",
        )

        return n
    }

    fn traverse_continue_stmt(self, n: *Statements::ContinueStmt) -> *Statements::ContinueStmt {
        if is_null_addr(n) {
            return n
        }

        self.dyn()->flow.on_continue(
            if (n->has_label) => (self.dyn()->sc->ctx->get_spelling(n->label)) else => "",
        )

        return n
    }

    priv fn _type_return(self, n: *Statements::ReturnStmt) -> *Statements::ReturnStmt {
        var fr: *TyperFrame? = self.cur_frame()
        if fr == &null {
            if n->value != &null {
                self.dyn()->type_of(n->value, &null)
            }

            return n
        }

        // A generator's `-> yield T` types what it YIELDS. A bare `return`
        // ends the sequence early (functions.md); a value has nowhere to go.
        if fr->is_generator {
            if n->value == &null {
                fr->saw_bare_return = true
                return n
            }

            self.dyn()->type_of(n->value, &null)
            self.dyn()->sc->diag->report(
                DiagID::SC269E,
                n->range.start,
                "a generator ends with 'return' and yields its values; it has no return value",
            ).first(n->range)->emit()
            return n
        }

        if n->value == &null {
            fr->saw_bare_return = true
            if fr->declared != &null && self.dyn()->tu.is_never(fr->declared) {
                self.dyn()->sc->diag->report(
                    DiagID::SC049E,
                    n->range.start,
                    "a function returning '!' cannot return",
                ).first(n->range)->emit()
            } else if fr->declared != &null && !self.dyn()->tu.is_void(fr->declared) {
                self.dyn()->sc->diag->report(
                    DiagID::SC048E,
                    n->range.start,
                    f"'return' with no value in a function returning '{self.dyn()->tu.str(fr->declared)}'",
                ).first(n->range)->emit()
            }

            return n
        }

        fr->saw_return_value = true
        var rw: *Type? = if (fr->fn_decl != &null) => (unwrap!(fr->fn_decl)->return_type) else => &null
        var fn_of: *FunctionDecl? = fr->fn_decl
        var owner: *Decl?         = null
        if fn_of != null {
            owner = unwrap!(fn_of)
        }

        self._whole_call(n->value)
        self.dyn()->push_null_target(unwrap!(n->value), rw, owner)
        var t: *Type? = self.dyn()->type_of(n->value, fr->declared)
        self.dyn()->pop_null_target()
        // Re-read: typing a closure in the value pushes its frame, and a
        // `frames` that grew moved this one. The old pointer read freed
        // memory (an inferred return wrote to it), harmless only while
        // nothing reused the block.
        fr = self.cur_frame()
        self.dyn()->reject_slice_literal(
            unwrap!(n->value),
            "returned from a function",
            unwrap!(fr)->declared,
            true,
            n->range.start,
        )

        if unwrap!(fr)->declared != &null {
            if self.dyn()->tu.is_never(unwrap!(fr)->declared) {
                self.dyn()->sc->diag->report(
                    DiagID::SC049E,
                    n->range.start,
                    "a function returning '!' cannot return",
                ).first(n->range)->emit()
                return n
            }

            if self.dyn()->tu.is_void(unwrap!(fr)->declared) {
                if t != &null && !self.dyn()->tu.is_void(t) {
                    self.dyn()->sc->diag->report(
                        DiagID::SC050E,
                        n->range.start,
                        f"'return' with a value of type '{self.dyn()->tu.str(t)}' in a function returning 'void'",
                    ).first(n->range)->emit()
                } else if t == &null {
                    self.dyn()->reject_non_value(unwrap!(n->value))
                }

                return n
            }

            self.dyn()->check_convertible(n->value, unwrap!(fr)->declared)
            check_ref_return_value(self.dyn()->sc, n, unwrap!(fr)->fn_decl, unwrap!(fr)->declared)
            return n
        }

        // inferring
        if t == &null {
            self.dyn()->reject_non_value(unwrap!(n->value))
            if unwrap!(n->value)->is_poisoned() {
                unwrap!(fr)->return_reported = true
            }

            return n
        }

        var j = self.dyn()->conv.join(unwrap!(fr)->inferred, t)
        if j == &null {
            self.dyn()->sc->diag->report(
                DiagID::SC039E,
                n->range.start,
                f"this 'return' has type '{self.dyn()->tu.str(t)}', which does not unify with an earlier return of type '{self.dyn()->tu.str(unwrap!(fr)->inferred)}'",
            ).first(n->range)->emit()
            return n
        }

        unwrap!(fr)->inferred = j
        return n
    }

    /// The branches start from the condition's true and false sets, and
    /// the code after from their join; a branch that diverges contributes
    /// nothing (Compiler/Spec/Nullables.md#definitions-and-conditions).
    fn traverse_conditional_stmt(self,
                                 n: *Statements::ConditionalStmt) -> *Statements::ConditionalStmt {
        if is_null_addr(n) {
            return n
        }

        if !is_null_addr(n->cond) {
            self.dyn()->require_bool(n->cond, "the 'if' condition")
        }

        // An `eval if` over `typeof T == U` (Compiler/Spec/Eval.md "Type-based branching"):
        // the unselected branches are not type-checked. Decided here (0/1),
        // the untaken branch is dropped from the tree, so no later pass and
        // no C++ compile sees code that is invalid for these types. Decided
        // only per instance (2: a generic parameter), every branch is typed
        // with its diagnostics dropped; the tree still gets its terminal
        // states, and `if constexpr (__is_same(T, U))` lets C++ check the
        // one branch each instance takes.
        var sel = if (n->is_eval) => (self._type_cmp_truth(n->cond)) else => -1
        if sel == 1 {
            n->else_      = &null
            n->eval_taken = Statements::EvalTaken::Then
        }

        if sel == 0 && !is_null_addr(n->then_) {
            n->then_ = Statements::CompoundStmt::create(
                self.dyn()->sc->ctx,
                n->then_->range,
            )

            n->eval_taken = Statements::EvalTaken::Else
        }

        if sel == 2 {
            self.dyn()->sc->diag->push_suppress()
        }

        var c = self.dyn()->flow.cond_of(n->cond)
        // check_convertible reads these. Popped after the else, which is a
        // branch too.
        var in_eval = n->is_eval && !is_null_addr(n->cond)
        if in_eval {
            self.dyn()->enter_eval_cond(n->cond)
        }

        self.dyn()->flow.env = null_env_copy(c.t)
        if !is_null_addr(n->then_) {
            var held: usize = 0
            if in_eval {
                held = self.dyn()->tu.enter_branch(n->cond)
            }

            self.dyn()->dispatch_stmt(n->then_)
            if in_eval {
                self.dyn()->tu.leave_branch(held)
            }
        }

        if sel == 2 {
            self.dyn()->sc->diag->pop_suppress()
        }

        var then_env = null_env_copy(self.dyn()->flow.env)
        self.dyn()->flow.env = null_env_copy(c.f)
        // An else-if link is a ConditionalStmt of its own, decided when it
        // is dispatched; a final `else` here is the dependent chain's.
        var sup_else = sel == 2
            && n->else_ != &null
            && !isa_and_present<Statements::ConditionalStmt>(n->else_)
        if sup_else {
            self.dyn()->sc->diag->push_suppress()
        }

        if n->else_ != &null {
            self.dyn()->dispatch_stmt(n->else_)
        }

        if sup_else {
            self.dyn()->sc->diag->pop_suppress()
        }

        if in_eval {
            self.dyn()->leave_eval_cond()
        }

        var else_env = null_env_copy(self.dyn()->flow.env)
        self.dyn()->flow.env = self.dyn()->flow.join(&then_env, &else_env)
        return n
    }

    /// `e`, an `eval if` condition built of `typeof T == U` comparisons
    /// (OperatorTyping wrote type_cmp_lhs/rhs), `!`, `&&`, `||`, parentheses
    /// and bool literals: 1 / 0 when it is decided here, 2 when it depends
    /// on a generic parameter, -1 when it is not such a condition (it stays
    /// an ordinary `eval if`).
    priv fn _type_cmp_truth(self, e0: *Expr) -> i32 {
        var e: *Expr? = self.dyn()->tu.strip_parens(e0)
        if e == &null || e->is_poisoned() {
            return -1
        }

        if isa_and_present<BooleanLiteralExpr>(e) {
            return if (cast_present<BooleanLiteralExpr>(e)->value) => (1) else => 0
        }

        var *u? = dyn_cast_if_present<UnaryOperatorExpr>(e)
        if u != &null
            && u->is_prefix()
            && (u->op_token.kind == TokenKind::OpExclaim || u->op_token.kind == TokenKind::KwNot) {
            var v = self._type_cmp_truth(u->operand)
            if v == 0 || v == 1 {
                return 1 - v
            }

            return v
        }

        var *b? = dyn_cast_if_present<BinaryOperatorExpr>(e)
        if b == &null {
            return -1
        }

        if b->type_cmp_lhs != &null {
            if unwrap!(b->type_cmp_lhs)->is_dependent() || unwrap!(b->type_cmp_rhs)->is_dependent() {
                return 2
            }

            var same = b->type_cmp_lhs == b->type_cmp_rhs
            if b->op_token.kind != TokenKind::OpEqualEqual {
                same = !same
            }

            return if (same) => (1) else => 0
        }

        var k      = b->op_token.kind
        var is_and = k == TokenKind::OpAmpAmp || k == TokenKind::KwAnd
        var is_or  = k == TokenKind::OpPipePipe || k == TokenKind::KwOr
        if !is_and && !is_or {
            return -1
        }

        var l = self._type_cmp_truth(b->lhs)
        var r = self._type_cmp_truth(b->rhs)
        if l == -1 || r == -1 {
            return -1
        }

        // A decided side settles it when it is the absorbing value.
        if is_and && (l == 0 || r == 0) {
            return 0
        }

        if is_or && (l == 1 || r == 1) {
            return 1
        }

        if l == 2 || r == 2 {
            return 2
        }

        return if (is_and) => (1) else => 0
    }

    /// `outer: while ...`: the loop's `break outer` joins into it, not into
    /// whichever loop is innermost (Compiler/Spec/Nullables.md#loops).
    fn traverse_labeled_stmt(self, n: *Statements::LabeledStmt) -> *Statements::LabeledStmt {
        if is_null_addr(n) {
            return n
        }

        self.dyn()->flow.label_next(self.dyn()->sc->ctx->get_spelling(n->label))
        if !is_null_addr(n->inner) {
            self.dyn()->dispatch_stmt(n->inner)
        }

        self.dyn()->flow.label_next("")
        return n
    }

    /// The head holds what every back edge brings (NullnessFlow::
    /// loop_enter); the condition, typed there, narrows the body; after the
    /// loop, its false set joined with each `break`.
    fn traverse_while_loop_stmt(self, n: *Statements::WhileLoopStmt) -> *Statements::WhileLoopStmt {
        if is_null_addr(n) {
            return n
        }

        self.dyn()->flow.loop_enter(n->body, &null)
        if !is_null_addr(n->cond) {
            self.dyn()->require_bool(n->cond, "the 'while' condition")
        }

        var c = self.dyn()->flow.cond_of(n->cond)
        self.dyn()->flow.env = null_env_copy(c.t)
        if !is_null_addr(n->body) {
            self.dyn()->dispatch_stmt(n->body)
        }

        self.dyn()->flow.env = self.dyn()->flow.loop_leave(&c.f)
        return n
    }

    /// `loop { }`: left only by a `break` (or not at all).
    fn traverse_loop_stmt(self, n: *Statements::LoopStmt) -> *Statements::LoopStmt {
        if is_null_addr(n) {
            return n
        }

        self.dyn()->flow.loop_enter(n->body, &null)
        if !is_null_addr(n->body) {
            self.dyn()->dispatch_stmt(n->body)
        }

        var never = self.dyn()->flow.dead_env()
        self.dyn()->flow.env = self.dyn()->flow.loop_leave(&never)
        return n
    }

    fn traverse_indexed_for_stmt(self,
                                 n: *Statements::IndexedForStmt) -> *Statements::IndexedForStmt {
        if is_null_addr(n) {
            return n
        }

        if n->init != &null {
            self.dyn()->dispatch_stmt(n->init)
        }

        self.dyn()->flow.loop_enter(n->body, n->update)
        var head = null_env_copy(self.dyn()->flow.env)
        if !is_null_addr(n->cond) {
            self.dyn()->require_bool(n->cond, "the loop condition")
        }

        var c = self.dyn()->flow.cond_of(n->cond)
        // The update runs after the body or a `continue`: the head's state
        // (which already assumes the body's assignments) covers both.
        self.dyn()->flow.env = null_env_copy(head)
        if !is_null_addr(n->update) {
            self._mark_store(n->update)
            self.dyn()->type_of(n->update, &null)
            self.dyn()->flow.loop_updated()
        }

        self.dyn()->flow.env = null_env_copy(c.t)
        if !is_null_addr(n->body) {
            self.dyn()->dispatch_stmt(n->body)
        }

        self.dyn()->flow.env = self.dyn()->flow.loop_leave(&c.f)
        return n
    }

    /// The element type an iterable yields, or null (diagnosed). With `rf`,
    /// also records on the loop how IterLowering walks it.
    fn iter_elem_type(self,
                      at: *Expr,
                      t:  *Type?,
                      rf: *Statements::RangedForStmt? = null) -> *Type? {
        if t == &null {
            return &null
        }

        var kind                  = Statements::IterKind::None
        var _op:  *Decl?          = null
        var inst: *InstanceEntry? = null
        var *elem? = self._iter_classify(
            at,
            t,
            unsafe &kind,
            unsafe &_op,
            &inst,
            rf,
        )

        if rf != &null && elem != &null {
            rf->iter_kind = kind
            rf->iter_op   = _op
            rf->iter_inst = inst
            rf->iter_elem = canon_unqual(elem)
        }

        return elem
    }

    /// `fn op in (self) -> yield T` on `t`: the element type it yields, with
    /// `kind` / `_op` / `inst` set to the call, or null when `t`
    /// declares none. The iteration form takes `self` only; `op in (self, x)`
    /// is containment and is never picked here. `rf`, when given, is the
    /// loop whose binders may ask for the const form (_binders_take_const).
    priv fn _iter_own_op(self,
                         at:   *Expr,
                         t:    *Type,
                         kind: unsafe *Statements::IterKind,
                         _op:  unsafe *(*Decl?),
                         inst: *(*InstanceEntry?),
                         rf:   *Statements::RangedForStmt? = null) -> *Type? {
        var cands: [*Decl]
        self.dyn()->ml.lookup(
            t,
            DeclName::op_name(TokenKind::KwIn, TokenKind::TkUnknown),
            &cands,
        )

        // Every iteration form first, then one resolution among them on the
        // iterable's own cv: a const one picks `op in (const self)`, and
        // with only `op in (self)` the loop is SC063E here ("'op in' is not
        // const"). Dropping the const would let clang accept the loop in
        // the emitted code (`for x in m` with `const m: {K: V}`).
        var forms: [*Decl]
        var yelem          = llvm::SmallVector<*Type, 2>()
        for var i: usize = 0; i < cands.size(); ++i {
            var *f? = dyn_cast<FunctionDecl>(cands[i])
            if f == &null {
                continue
            }

            var extra: usize = 0
            for var p: usize = 0; p < f->params.size(); ++p {
                if !is_null_addr(f->params[p]) && !f->params[p]->is_self {
                    extra += 1
                }
            }

            if extra != 0 {
                continue
            }

            var *rt? = self.fn_return_type(f)
            if rt == &null {
                continue
            }

            rt = self.dyn()->ded_scratch()->member_through(t, rt)
            if !self.dyn()->tu.is_lang(rt, WellKnownType::Yield) {
                continue
            }

            var args = self.dyn()->tu.record_args(rt)
            if args.size() == 0 {
                continue
            }

            forms.push(cands[i])
            yelem.push_back(args[0])
        }

        if forms.size() == 0 {
            return &null
        }

        // The winner is resolved once more for its instance and its result
        // through the receiver: a generic one (an extension's on `[T]`
        // above all, the form a builtin's iteration takes) is called with
        // X's arguments, never clang's (ExtensionLowering refuses it without
        // them), and its `T` is the extension's, which member_through does
        // not reach.
        var none:   [ArgInfo]
        var recv:   *Type?    = canon_unqual(t)
        var *qrecv?           = recv
        // const to its `op in`: a const binding, a `const` parameter, a field
        // reached through `const self`, a `const T&`
        if self.dyn()->tu.const_object(t) || self._binders_take_const(rf, &forms) {
            qrecv = self.dyn()->sc->types->qualified(recv, QUAL_CONST)
        }

        var r: OvlResult = self.dyn()->ovl.resolve(
            &forms,
            &none,
            true,
            at->range,
            "op in",
            qrecv,
        )

        if r.outcome == OvlOutcome::NoViable {
            at->poison() // reported; the shapes below must not iterate it anyway.
            return &null
        }

        var pick: usize = 0
        if r.outcome == OvlOutcome::Selected {
            for var i: usize = 0; i < forms.size(); ++i {
                if forms[i] == unwrap!(r.decl) {
                    pick = i
                }
            }
        }

        var *elem = yelem[pick]
        if r.outcome == OvlOutcome::Selected {
            r.ded.bind_from_record(recv)
            var srt: *Type? = self.dyn()->call_result_type(unwrap!(r.decl), &r)
            *inst = r.instance
            if srt != &null && self.dyn()->tu.is_generator_handle(srt) {
                var sargs = self.dyn()->tu.record_args(srt)
                if sargs.size() > 0 {
                    elem = sargs[0]
                }
            }
        }

        *kind = Statements::IterKind::User
        *_op  = forms[pick]
        return elem
    }

    /// The form is picked by what the loop does, as a subscript's is: a
    /// loop that only reads (`for x`, `for const x`, `for const *x`, value
    /// tuple binders) goes through `op in (const self)` when the type
    /// declares one, over a mutable object too. Only a mutable pointer
    /// binder (`*x`, `unsafe *x`, alone or in a tuple binder) takes
    /// `op in (self)`, the one form that can bind it. A loop that only reads
    /// a by-value parameter is then a read of it for ParamPassInference,
    /// which passes the parameter as `const T&`.
    priv fn _binders_take_const(self, rf: *Statements::RangedForStmt?, forms: *[*Decl]) -> bool {
        if rf == &null {
            return false
        }

        for var i: usize = 0; i < rf->bindings.size(); ++i {
            var *b = rf->bindings.get(i)
            if is_null_addr(b) || b->is_discard {
                continue
            }

            if !b->is_const && b->shorthand.has(Statements::BindingShorthand::Pointer) {
                return false
            }
        }

        for var i: usize = 0; i < forms->size(); ++i {
            var *f? = dyn_cast<FunctionDecl>((*forms)[i])
            if f != &null && f->is_const() {
                return true
            }
        }

        return false
    }

    priv fn _iter_classify(self,
                           at:   *Expr,
                           t:    *Type,
                           kind: unsafe *Statements::IterKind,
                           _op:  unsafe *(*Decl?),
                           inst: *(*InstanceEntry?),
                           rf:   *Statements::RangedForStmt?) -> *Type? {
        var arr: *Type? = self.dyn()->tu.element_of(t)
        if arr != &null {
            // A length known only at run time is counted through the array's
            // slice view (IterLowering::_array).
            var *fa = cast<FixedArrayType>(unwrap!(canon_unqual(t)))
            if (fa->runtime_extent || self.dyn()->tu.extent_in_view(t))
                && !self.dyn()->sc->well_known->has(WellKnownType::Slice) {
                self.dyn()->missing_lang_item(at, "Slice")
                return &null
            }

            *kind = Statements::IterKind::Array
            return arr
        }

        // A record's own `op in` wins, the builtin containers' included: the
        // shapes below are only what a lang record that declares no
        // iteration form falls back to, so Lib/builtin can give `[T]` or
        // `string` a real `op in` without a compiler change and without the
        // gate in FeatureGateCheck (SC116E) refusing it. Asked only of a
        // record: an array (above), a pointer or a builtin has no members.
        if self.dyn()->tu.record_decl(t) != &null {
            var was   = at->is_poisoned()
            var *own? = self._iter_own_op(at, t, kind, _op, inst, rf)
            if own != &null {
                return own
            }

            if (!was) && at->is_poisoned() { // its only `op in` refused the receiver: reported.
                return &null
            }
        }

        if self.dyn()->tu.is_slice(t) {
            *kind = Statements::IterKind::Slice
            return self.dyn()->tu.container_elem(t)
        }

        if self.dyn()->tu.is_vector_like(t) {
            *kind = Statements::IterKind::Vector
            return self.dyn()->tu.container_elem(t)
        }

        if self.dyn()->tu.is_set_like(t) {
            *kind = Statements::IterKind::Set
            return self.dyn()->tu.container_elem(t)
        }

        var k: *Type? = null
        var v: *Type? = null
        if self.dyn()->tu.map_key_value(t, &k, &v) {
            *kind = Statements::IterKind::Map
            var e: [*Type]
            e.push(unwrap!(k))
            e.push(unwrap!(v))
            return self.dyn()->tu.tuple_of(&e)
        }

        if self.dyn()->tu.is_string(t) {
            *kind = Statements::IterKind::String
            return self.dyn()->tu.builtin(BuiltinKind::Char)
        }

        if self.dyn()->tu.is_lang(t, WellKnownType::Range) {
            var r: *RangeExpr? = dyn_cast_if_present<RangeExpr>(
                self.dyn()->tu.strip_parens(at),
            )

            if r != &null {
                if r->begin == &null || r->end == &null {
                    self.dyn()->fail(
                        at,
                        DiagID::SC095E,
                        "an open range cannot be iterated; give it both bounds",
                    )

                    return &null
                }

                *kind = Statements::IterKind::RangeLit
            } else {
                *kind = Statements::IterKind::RangeValue
            }

            var args = self.dyn()->tu.record_args(t)
            var el: *Type? = if (args.size() > 0) => (args[0])
                             else => self.dyn()->tu.builtin(BuiltinKind::I32)
            if rf != &null
                && el != &null
                && !self.dyn()->tu.is_integer(el)
                && !self._step_loop(at, unwrap!(el), unwrap!(rf)) {
                return &null
            }

            return el
        }

        // A Yield<T> value is a generator already: a call of a `-> yield T`
        // function, or a variable holding one, so the loop drives it with
        // no `op in` to call (IterLowering::_user reads the null op).
        if self.dyn()->tu.is_generator_handle(t) {
            var yargs = self.dyn()->tu.record_args(t)
            if yargs.size() > 0 {
                *kind = Statements::IterKind::User
                *_op  = &null
                return yargs[0]
            }
        }

        var cxx_ok = false
        var *ce?   = self._cxx_range(at, t, rf, &cxx_ok)
        if cxx_ok {
            *kind = Statements::IterKind::Cxx
            return ce
        }

        if rf != &null && (rf->cxx_dependent || at->is_poisoned()) { // left to C++, or _dependent_for_shape reported.
            return &null
        }

        if ce == &null && at->is_poisoned() { // the protocol applied and failed: reported.
            return &null
        }

        // A Kairo type has one iteration protocol, so its message names one.
        var how = "no 'op in (self) -> yield T'"
        if self._is_cxx_record(t) {
            how = "no 'op in (self) -> yield T' and no 'begin()'/'end()'"
        }

        self.dyn()->fail(
            at,
            DiagID::SC095E,
            f"'{self.dyn()->tu.str(t)}' is not iterable; it has {how}",
        )

        return &null
    }

    /// ## C++'s range protocol

    /// [stmt.ranged]/1 for a class: a member named `begin` or `end` makes the
    /// loop `r.begin()` / `r.end()`; with neither, `begin(r)` / `end(r)` by
    /// argument-dependent lookup. X does what a C++ compiler does there:
    /// resolves both calls on the range's own cv (a const vector's `begin()
    /// const` returns a const_iterator), mints `__it` / `__end`, and types
    /// `__it != __end`, `*__it` and `++__it` over them, so every overload
    /// (a free operator template, C++20's `!=` from `==`) is resolved the
    /// way any expression's is. The element is `*__it` read as a value; `*x`
    /// binds its address.
    ///
    /// Imported C++ records only. A Kairo type has exactly one way to be
    /// iterable, `op in (self) -> yield T`: a second protocol would need a
    /// precedence rule when a class has both, would silently reroute a class
    /// that defines begin()/end() only for its C++ callers, and would put
    /// iterator records and pointer steps outside `op in` where Tether does
    /// not follow them. A Kairo class's begin()/end() are ordinary methods.
    ///
    /// `ok`: the protocol applied and every piece typed. Not applying (a
    /// Kairo type, or no begin or end anywhere) reports nothing, so the
    /// caller's SC095E speaks; applying and failing reports, and poisons `at`.
    priv fn _cxx_range(self,
                       at: *Expr,
                       t:  *Type,
                       rf: *Statements::RangedForStmt?,
                       ok: *bool) -> *Type? {
        *ok = false
        // The object, cv kept: a const range must pick `begin() const`, so
        // only a reference is looked through (peel_ref would drop the const).
        var *obj = t
        if isa<CXXLValueRefType>(obj) {
            obj = cast<CXXLValueRefType>(obj)->referee
        } else if isa<CXXRValueRefType>(obj) {
            obj = cast<CXXRValueRefType>(obj)->referee
        }

        if !self._is_cxx_record(obj) {
            return &null
        }

        // An instance over the generic's own parameter (`vector<T>`): a
        // member call on it is left to C++ per instance (untyped), so
        // begin()/end()/`*it` have no type here and the loop is C++'s own
        // range-for. Poisoning it here would give no diagnostic and ICE later.
        var *oc? = canon_unqual(obj)
        if rf != &null && oc != &null && (oc->is_dependent() || oc->is_instantiation_dependent()) {
            if self._dependent_for_shape(rf) {
                rf->cxx_dependent = true
            }

            return &null
        }

        var mb: [*Decl]
        var me: [*Decl]
        var kb          = LowerTargets::cxx_range_begin()
        var ke          = LowerTargets::cxx_range_end()
        var nb          = self._cxx_name(kb)
        var ne          = self._cxx_name(ke)
        self.dyn()->ml.lookup(obj, nb, &mb)
        self.dyn()->ml.lookup(obj, ne, &me)
        // A hidden friend `friend It begin(R&)` sits in the class's table but
        // is no member ([stmt.ranged] asks for a MEMBER named begin): it is
        // one of the free candidates, which ADL alone would never reach.
        var hb: [*Decl]
        var he: [*Decl]
        self._split_friends(&mb, &hb)
        self._split_friends(&me, &he)

        var bt:  *Type?          = null
        var et:  *Type?          = null
        var bf:  *FunctionDecl?  = null
        var ef:  *FunctionDecl?  = null
        var bi:  *InstanceEntry? = null
        var ei:  *InstanceEntry? = null
        var free                 = false
        if mb.size() > 0 || me.size() > 0 {
            // Members, both or neither: one alone is not a fallback to the
            // free pair ([stmt.ranged]/1.2), it is an error.
            if mb.size() == 0 || me.size() == 0 {
                var have = kb.copy()
                var miss = ke.copy()
                if mb.size() == 0 {
                    have = ke.copy()
                    miss = kb.copy()
                }

                self.dyn()->fail(
                    at,
                    DiagID::SC095E,
                    f"'{self.dyn()->tu.str(t)}' has a member '{have}' but no '{miss}'; a C++ range needs both",
                )

                return &null
            }

            bf = self._cxx_member(at, obj, &mb, kb, &bt, &bi)

            ef = self._cxx_member(at, obj, &me, ke, &et, &ei)
        } else {
            var scopes: [*DeclContext]
            self.dyn()->ml.associated_scopes(obj, &scopes)
            var fb = hb.copy()
            var fe = he.copy()
            self.dyn()->ml.adl_candidates(&scopes, nb, kb.copy(), &hb, &fb)
            self.dyn()->ml.adl_candidates(&scopes, ne, ke.copy(), &he, &fe)
            if fb.size() == 0 && fe.size() == 0 {
                return &null
            }

            // A `begin` that cannot take this range is some other type's:
            // ADL reaches every free `begin` in the namespace. Not iterable,
            // not a failed call.
            var probe: [ArgInfo]
            probe.push(self.dyn()->arg_info(at))
            var nofree: [*Decl]
            if !self.dyn()->ovl.any_viable(&nofree, &probe, false, &fb, &probe) {
                return &null
            }

            if fb.size() == 0 || fe.size() == 0 {
                var have = kb.copy()
                var miss = ke.copy()
                if fb.size() == 0 {
                    have = ke.copy()
                    miss = kb.copy()
                }

                self.dyn()->fail(
                    at,
                    DiagID::SC095E,
                    f"'{self.dyn()->tu.str(t)}' has a free '{have}' but no '{miss}'; a C++ range needs both",
                )

                return &null
            }

            free = true
            bf   = self._cxx_free(at, &fb, kb, &bt, &bi)
            ef   = self._cxx_free(at, &fe, ke, &et, &ei)
        }

        if bf == &null || ef == &null {
            self.dyn()->poison_only(at)
            return &null
        }

        var synth = LowerSynth(self.dyn()->sc)
        var r     = at->range
        var *it   = synth.local(r, "it", bt, &null)
        var *end  = synth.local(r, "end", et, &null)

        var ctx = self.dyn()->sc->ctx
        var cond = (BinaryOperatorExpr::create(
            ctx,
            r,
            synth.use_of(it, r, Expr::ValueCategory::LValue),
            synth.use_of(end, r, Expr::ValueCategory::LValue),
            synth.punct(r, TokenKind::OpExclaimEqual),
        ))

        var deref = (UnaryOperatorExpr::create(
            ctx,
            r,
            synth.use_of(it, r, Expr::ValueCategory::LValue),
            synth.punct(r, TokenKind::OpStar),
            UnaryOperatorExpr::Fix::Prefix,
        ))

        var next = (UnaryOperatorExpr::create(
            ctx,
            r,
            synth.use_of(it, r, Expr::ValueCategory::LValue),
            synth.punct(r, TokenKind::OpPlusPlus),
            UnaryOperatorExpr::Fix::Prefix,
        ))

        self.dyn()->require_bool(cond, "a C++ range's 'begin() != end()'")
        var elem: *Type? = self.dyn()->type_of(deref, &null)
        // A pointer iterator (std::array, span, a C array member) steps by
        // C++'s builtin `++`. Kairo has no `++` on pointers for user code, and
        // this one is the loop's own step over [begin, end), so it is minted
        // typed rather than offered to the operator table.
        if isa_and_present<PointerType>(canon_unqual(bt)) {
            next->type_          = bt
            next->value_category = Expr::ValueCategory::LValue
        } else {
            self.dyn()->type_of(next, &null)
        }

        if cond->is_poisoned() || deref->is_poisoned() || next->is_poisoned() || elem == &null {
            self.dyn()->poison_only(at)
            return &null
        }

        if rf != &null {
            rf->cxx_begin_fn   = bf
            rf->cxx_end_fn     = ef
            rf->cxx_free       = free
            rf->cxx_begin_inst = bi
            rf->cxx_end_inst   = ei
            rf->cxx_it         = it
            rf->cxx_end        = end
            rf->cxx_cond       = cond
            rf->cxx_deref      = deref
            rf->cxx_next       = next
        }

        *ok = true
        return self.dyn()->tu.as_value(elem)
    }

    /// A loop over a range of a type that is not an integer steps through
    /// its Step (ControlTyping::_steps took the bounds): X mints the counter
    /// and the end and types `it == end` and `++it` over them like any
    /// other expression, so the type's own `op ==` and `op l++` (through
    /// its bounds in a generic body, its extension's for `char`) are the
    /// ones called; and `it < end`, `end < it` when it has an order
    /// (OperatorTyping::has_less). IterLowering::_step places them, in the
    /// loop or in an `eval for`'s compile-time walk. False when one does
    /// not type: diagnosed, the iterable poisoned.
    priv fn _step_loop(self, at: *Expr, elem: *Type, rf: *Statements::RangedForStmt) -> bool {
        var synth = LowerSynth(self.dyn()->sc)
        var r     = at->range
        var *it   = synth.local(r, "it", elem, &null)
        var *end  = synth.local(r, "end", elem, &null)
        var ctx   = self.dyn()->sc->ctx
        var eq = (BinaryOperatorExpr::create(
            ctx,
            r,
            synth.use_of(it, r, Expr::ValueCategory::LValue),
            synth.use_of(end, r, Expr::ValueCategory::LValue),
            synth.punct(r, TokenKind::OpEqualEqual),
        ))

        var next = (UnaryOperatorExpr::create(
            ctx,
            r,
            synth.use_of(it, r, Expr::ValueCategory::LValue),
            synth.punct(r, TokenKind::OpPlusPlus),
            UnaryOperatorExpr::Fix::Prefix,
        ))

        self.dyn()->require_bool(eq, "a range's 'op ==' over its Step type")
        self.dyn()->type_of(next, &null)
        if eq->is_poisoned() || next->is_poisoned() || eq->type_ == &null || next->type_ == &null {
            self.dyn()->poison_only(at)
            return false
        }

        rf->step_it   = it
        rf->step_end  = end
        rf->step_eq   = eq
        rf->step_next = next
        if !self.dyn()->has_less(elem) {
            return true
        }

        // An ordered type tests its bounds first: `b..a` with b after a holds
        // nothing, and stepping from b would never meet a.
        var lt = (BinaryOperatorExpr::create(
            ctx,
            r,
            synth.use_of(it, r, Expr::ValueCategory::LValue),
            synth.use_of(end, r, Expr::ValueCategory::LValue),
            synth.punct(r, TokenKind::OpLess),
        ))

        var gt = (BinaryOperatorExpr::create(
            ctx,
            r,
            synth.use_of(end, r, Expr::ValueCategory::LValue),
            synth.use_of(it, r, Expr::ValueCategory::LValue),
            synth.punct(r, TokenKind::OpLess),
        ))

        self.dyn()->require_bool(lt, "a range's '<' over its Step type")
        self.dyn()->require_bool(gt, "a range's '<' over its Step type")
        if lt->is_poisoned() || gt->is_poisoned() {
            self.dyn()->poison_only(at)
            return false
        }

        rf->step_lt = lt
        rf->step_gt = gt
        return true
    }

    /// The binders a C++ range-for over a dependent range can spell: one
    /// name (a copy, `auto x`), one `*x` (the element's address) or `_`, or
    /// plain names destructured (`auto [a, b]`). Anything else is reported
    /// here, the iterable poisoned.
    priv fn _dependent_for_shape(self, rf: *Statements::RangedForStmt) -> bool {
        var n = rf->bindings.size()
        for var i: usize = 0; i < n; ++i {
            var *b    = rf->bindings.get(i)
            var plain = b->type_ == &null && b->shorthand.empty()
            var ptr = n == 1
                && b->type_ == &null
                && b->shorthand.has(Statements::BindingShorthand::Pointer)
                && (!b->shorthand.has(Statements::BindingShorthand::Nullable))
            if (!plain) && (!ptr) && (!b->is_discard) {
                self.dyn()->sc->diag->report(
                    DiagID::SC386E,
                    b->range.start,
                    "a loop over a C++ range that depends on a type parameter binds a name, '*name' or '_' (no type, no '?', '*' only on a single binder)",
                ).first(b->range)->emit()
                self.dyn()->poison_only(rf->iterable)
                return false
            }
        }

        return true
    }

    /// A record imported from a C++ header, or an instance of an imported
    /// template (only its primary carries the import stamp).
    priv fn _is_cxx_record(self, t: *Type) -> bool {
        var *c = t
        if !is_null_addr(c) && isa<CXXLValueRefType>(c) {
            c = cast<CXXLValueRefType>(c)->referee
        } else if !is_null_addr(c) && isa<CXXRValueRefType>(c) {
            c = cast<CXXRValueRefType>(c)->referee
        }

        var d = self.dyn()->tu.record_decl(c)
        if d == &null {
            return false
        }

        if decl_is_imported(d) {
            return true
        }

        return decl_is_cxx_instance(d)
    }

    /// Move the non-methods member lookup found (hidden friends) to `frees`.
    priv fn _split_friends(self, @inout found: [*Decl], @inout frees: [*Decl]) {
        var keep: [*Decl]
        for var i: usize = 0; i < found.size(); ++i {
            var *f? = dyn_cast<FunctionDecl>((found)[i])
            if f != &null && !f->is_method() {
                frees.push((found)[i])
                continue
            }

            keep.push((found)[i])
        }

        (found) = keep
    }

    /// This TU's DeclName for the identifier `s`.
    priv fn _cxx_name(self, const s: string) -> DeclName {
        return DeclName::ident(
            self.dyn()->sc->imm_table()->intern_ident_copy(s.copy()),
        )
    }

    /// `obj.<name>()` resolved on `obj`'s cv: the method, its result type
    /// read as the value the hidden local holds, and the instance.
    priv fn _cxx_member(self,
                        at:         *Expr,
                        obj:        *Type,
                        cands:      *[*Decl],
                        const name: string,
                        ty:         *(*Type?),
                        inst:       *(*InstanceEntry?)) -> *FunctionDecl? {
        var args: [ArgInfo]
        var r: OvlResult = self.dyn()->ovl.resolve(
            cands,
            &args,
            true,
            at->range,
            name.copy(),
            obj,
        )

        if r.outcome != OvlOutcome::Selected {
            return &null
        }

        r.ded.bind_from_record(canon_unqual(obj))
        var rt: *Type? = self.dyn()->call_result_type(unwrap!(r.decl), &r)
        if rt == &null {
            return &null
        }

        *ty   = canon_unqual(self.dyn()->tu.as_value(rt))
        *inst = r.instance
        return r.decl
    }

    /// `<name>(r)` among the ADL candidates `cands`, the range as its one
    /// argument.
    priv fn _cxx_free(self,
                      at:         *Expr,
                      cands:      *[*Decl],
                      const name: string,
                      ty:         *(*Type?),
                      inst:       *(*InstanceEntry?)) -> *FunctionDecl? {
        var args: [ArgInfo]
        args.push(self.dyn()->arg_info(at))
        var r: OvlResult = self.dyn()->ovl.resolve(
            cands,
            &args,
            false,
            at->range,
            name.copy(),
        )

        if r.outcome != OvlOutcome::Selected {
            return &null
        }

        var rt: *Type? = self.dyn()->call_result_type(unwrap!(r.decl), &r)
        if rt == &null {
            return &null
        }

        *ty   = canon_unqual(self.dyn()->tu.as_value(rt))
        *inst = r.instance
        return r.decl
    }

    /// Apply binding shorthands and write the binder's type.
    ///
    /// A written type (`for y: i64 in xs`) is the binder's declared type, as
    /// in `var y: i64 = elem`: the value the binder takes (the element, or
    /// its address for `*x`, or the nullable for `x?`) converts to it
    /// implicitly, and SC041E reports one that does not.
    priv fn _bind_one(self, b: *Statements::Binding?, t: *Type?, const_elem: bool = false) {
        if b == &null || b->is_discard || b->decl == &null {
            return
        }

        var *vd? = dyn_cast_if_present<VariableDecl>(b->decl)
        if vd == &null {
            return
        }

        vd->loaded = canon_has_atomic(t) && !b->shorthand.has(Statements::BindingShorthand::Pointer)
        var *shaped? = if (t != &null) => (self._shape_binder(b, t, const_elem)) else => &null
        self._type_binder(b, vd, shaped)
    }

    /// Write `vd`, the declaration of binder `b`, the type of the value it
    /// takes (`shaped`, null when unknown), or the type written on it, which
    /// that value must convert to.
    priv fn _type_binder(self, b: *Statements::Binding, vd: *VariableDecl, shaped: *Type?) {
        if b->type_ == &null {
            if shaped != &null {
                vd->type_ = shaped
            }

            return
        }

        if unwrap!(b->type_)->canonical == &null {
            // Unresolved: TypeResolution reported it.
            vd->poison()
            return
        }

        vd->type_ = canon_unqual(unwrap!(b->type_)->canonical)
        var dep = shaped == &null || shaped->is_dependent() || unwrap!(vd->type_)->is_dependent()
        if dep {
            return
        }

        if !self.dyn()->conv.convertible(unwrap!(shaped), unwrap!(vd->type_)) {
            self.dyn()->sc->diag->report(
                DiagID::SC041E,
                b->range.start,
                f"cannot convert '{self.dyn()->tu.str(shaped)}' to '{self.dyn()->tu.str(vd->type_)}', the type written on the binding",
            ).first(b->range)->emit()
            vd->poison()
            return
        }

        // A member's `@implicit op as` is a C++ conversion function, which
        // C++ applies to the initializer itself; an extension's is a call
        // the tree has to hold (ImplicitConvLowering's rule for a value).
        var        fu: *Type? = self.dyn()->tu.as_value(shaped)
        var unsafe *tv        = self.dyn()->tu.as_value(vd->type_)
        if fu == &null || tv == &null || canon_unqual(fu) == canon_unqual(tv) {
            return
        }

        if self.dyn()->conv.implicit_builtin(fu, tv) != ImplicitRank::None {
            return
        }

        var ops: [*FunctionDecl]
        self.dyn()->conv.implicit_ops(unwrap!(fu), tv, &ops)
        if ops.size() == 0 || decl_extension_of(unsafe (ops[0] as *Decl)) == &null {
            return
        }

        var key = vd as usize as u64
        self.dyn()->sc->binder_convs[key] = ops[0]
        var inst: *InstanceEntry? = self.dyn()->conversion_instance(ops[0], unwrap!(fu))
        if inst? {
            var conv: *InstanceEntry = inst
            self.dyn()->sc->binder_conv_instances[key] = conv
        }
    }

    /// The type a binder takes from element type `t` before any written
    /// type applies: `*x` the element's address (to const when the element
    /// is reached read-only, to an atomic when it is one), `x?` the nullable.
    priv fn _shape_binder(self, b: *Statements::Binding, t: *Type, const_elem: bool) -> *Type? {
        var *shaped? = canon_unqual(t)
        if b->shorthand.has(Statements::BindingShorthand::Pointer) {
            // An element reached through a `const T&` (a std::set's iterator)
            // is not writable: the binder points at a `const T`, or C++
            // refuses the `const T*` into a `T*`.
            if const_elem {
                shaped = self.dyn()->sc->types->qualified(shaped, QUAL_CONST)
            }

            if canon_has_atomic(t) {
                shaped = self.dyn()->sc->types->qualified(shaped, QUAL_ATOMIC)
            }

            shaped = self.dyn()->sc->types->pointer(
                shaped,
                b->shorthand.has(Statements::BindingShorthand::Unsafe),
            )
        }

        if b->shorthand.has(Statements::BindingShorthand::Nullable) {
            shaped = self._nullable_once(shaped)
        }

        return shaped
    }

    /// Type the binders in `list` from `t`, the type of the value `at` they
    /// take apart. A failed `at` poisons each binder with no written type,
    /// as a failed written type does (_type_binder): its error is out, and
    /// a binder left untyped would read as typed per instance
    /// (expr_instance_typed). One with a written type keeps it.
    priv fn _bind_list(self,
                       list:       *FrozenList<Statements::Binding>,
                       t:          *Type?,
                       at:         *Expr,
                       const_elem: bool = false) {
        if at->is_poisoned() {
            for var i: usize = 0; i < list->size(); ++i {
                if list->get(i)->decl != &null && list->get(i)->type_ == &null {
                    unwrap!(list->get(i)->decl)->poison()
                }
            }
        }

        if list->size() == 1 {
            self._bind_one(list->get(0), t, const_elem)

            return
        }

        var *tu_? = canon_unqual(t)
        var have  = tu_ != &null && self.dyn()->tu.is_tuple(tu_)
        var elems = self.dyn()->tu.tuple_elems(tu_)
        if have && elems.size() != list->size() {
            self.dyn()->fail(
                at,
                DiagID::SC042E,
                f"{list->size()} binding(s) but '{self.dyn()->tu.str(t)}' has {elems.size()} element(s)",
            )

            have = false
        }

        if tu_ != &null && !self.dyn()->tu.is_tuple(tu_) {
            self.dyn()->fail(
                at,
                DiagID::SC096E,
                f"cannot destructure '{self.dyn()->tu.str(t)}' into {list->size()} bindings",
            )
        }

        // Each binder of the tuple points into the same const element:
        // `for (k, *v) in xs` over a const owner is `*const V` too.
        for var i: usize = 0; i < list->size(); ++i {
            self._bind_one(
                list->get(i),
                if (have) => (elems[i]) else => &null,
                const_elem,
            )
        }
    }

    /// A binder `b` of an array type holds a copy of what it takes, and an
    /// array is not copyable (SC083E): `how` says how to read it in place.
    /// A binder already reported or poisoned is left alone.
    priv fn _reject_array_binder(self,
                                 b:         *Statements::Binding,
                                 vd:        *VariableDecl,
                                 const how: string) {
        if vd->is_poisoned() || !isa_and_present<FixedArrayType>(canon_unqual(vd->type_)) {
            return
        }

        self.dyn()->sc->diag->report(
            DiagID::SC083E,
            b->range.start,
            f"an array is not copyable; {how}",
        ).first(b->range)->emit()
        vd->poison()
    }

    /// The plain binders of a destructuring declaration copy their parts:
    /// one that takes an array part is SC083E, where `*name` points at it
    /// (`assigns`: the binders are hidden, and a place takes no array).
    priv fn _reject_array_parts(self, list: *FrozenList<Statements::Binding>, assigns: bool) {
        for var i: usize = 0; i < list->size(); ++i {
            var *b = list->get(i)
            if is_null_addr(b) || b->is_discard || b->decl == &null {
                continue
            }

            var *vd? = dyn_cast_if_present<VariableDecl>(b->decl)
            if vd == &null {
                continue
            }

            var nm  = self.dyn()->sc->ctx->get_spelling(vd->name)
            var how = f"bind '*{nm}' to point at the part"
            if assigns {
                how = "assign its elements, or go through a slice"
            }

            self._reject_array_binder(b, vd, how)
        }
    }

    fn traverse_ranged_for_stmt(self, n: *Statements::RangedForStmt) -> *Statements::RangedForStmt {
        if is_null_addr(n) {
            return n
        }

        // `for *e in x[a..b]` points into the elements: a split subscript
        // there takes its place form on a mutable container. By
        // value, the iterable is the receiver of its `op in`: the place form
        // is taken provisionally and settled once that `op in` is chosen.
        var by_ptr = for_by_pointer(n)
        self.dyn()->mark_subscript_use(
            unwrap!(n->iterable),
            if (by_ptr) => (SUB_SOFT) else => SUB_RECV,
        )

        // Marked before it is typed: a range bound only the instance can type
        // leaves the iterable untyped for `_instance_range` (or EvalUsage) to
        // judge, where a range value would need a type of its own.
        var ri: *RangeExpr? = dyn_cast_if_present<RangeExpr>(
            self.dyn()->tu.strip_parens(n->iterable),
        )

        if ri != &null {
            ri->as_iterable = true
        }

        var it: *Type? = self.dyn()->type_of(n->iterable, &null)

        // The loop reads the iterable's value (Compiler/Spec/Nullables.md#narrowed-reads).
        // A pack is no one value: its elements may be nullable
        var reads_nullable = it != &null
            && self.dyn()->tu.type_pack_ref(n->iterable) == &null
            && self.dyn()->tu.nullable_inner(self.dyn()->ml.peel_ref(it)) != &null

        if reads_nullable {
            it = self.dyn()->require_value(n->iterable)
        }

        var elem: *Type? = if (it != &null) => (self.iter_elem_type(unwrap!(n->iterable), it, n)) else => &null
        if it == &null {
            self._instance_range(n)
        }

        if !by_ptr {
            self.dyn()->settle_iterable_subscript(unwrap!(n->iterable), n->iter_op)
        }

        // `for x in xs` over a type pack: one copy of the body per element,
        // each with its own type, so `x` is typed as the pack (dependent,
        // like any generic body) and C++ unrolls it (EmitIR::_pack_for).
        var pk: *ParamDecl? = self.dyn()->tu.type_pack_ref(n->iterable)
        if pk != &null {
            n->iter_kind = Statements::IterKind::Pack
            n->iter_elem = canon_unqual(unwrap!(pk->type_)->canonical)
            elem = n->iter_elem
        } else if it == &null && !n->is_eval {
            self.dyn()->reject_non_value(unwrap!(n->iterable))
        }

        self._by_value_abstract(n, elem)
        n->iter_yield = self._iter_yield_rule(n, elem)
        if by_ptr {
            self.type_generator_early(n)
        }

        if n->iter_yield == Statements::IterYield::Pointer
            || n->iter_yield == Statements::IterYield::UnsafePointer {
            // The binders take the pointee: `for x` copies it, `for *x` is
            // the yielded pointer, read-only through `op in (const self)`.
            var unsafe *pe  = self.dyn()->tu.pointee(elem)
            var        *of? = dyn_cast_if_present<FunctionDecl>(n->iter_op)
            self._bind_list(
                &n->bindings,
                pe,
                unwrap!(n->iterable),
                (of != &null && of->is_const()) || self.dyn()->tu.has_const(pe),
            )
        } else if n->iter_yield == Statements::IterYield::Tuple {
            var *of? = dyn_cast_if_present<FunctionDecl>(n->iter_op)
            self._bind_tuple_yield(n, elem, of != &null && of->is_const())
        } else if self._binds_yielded_pointer(n, elem) {
            // `for *k in m.keys()`: the yielded pointer itself.
            n->binds_yielded_ptr = true
            var vd: *VariableDecl? = dyn_cast_if_present<VariableDecl>(
                n->bindings.get(0)->decl,
            )

            if vd != &null {
                self._type_binder(n->bindings.get(0), unwrap!(vd), canon_unqual(elem))
            }
        } else {
            var stored = self._stored_generator_readonly(n)
            self._bind_list(
                &n->bindings,
                elem,
                unwrap!(n->iterable),
                stored
                    || self._cxx_yields_const(n)
                    || self._const_owner_iter(n, it)
                    || self._user_yields_readonly(n)
                    || self._const_slice_iter(it),
            )
        }

        self._binder_modes(n)

        self.dyn()->flow.iterated(
            unwrap!(n->iterable),
            if (n->iter_op != &null) => (n->iter_op) else => n->cxx_begin_fn,
            n->range,
        )

        // No condition refines it; it may run zero times, so after it is
        // the head's state joined with each `break`.
        self.dyn()->flow.loop_enter(n->body, &null)
        self.dyn()->flow.still_bound(n->iterable)
        // A value read out of a nullable once ('unwrap!(x)') is not asked again
        if reads_nullable && it != &null {
            self.dyn()->flow.read_at_head(unwrap!(n->iterable))
        }

        var head = null_env_copy(self.dyn()->flow.env)
        if !is_null_addr(n->body) {
            if n->iter_kind == Statements::IterKind::Pack {
                self.dyn()->sc->pack_loops.push(unwrap!(n->iter_elem))
            }

            self.dyn()->dispatch_stmt(n->body)
            if n->iter_kind == Statements::IterKind::Pack {
                self.dyn()->sc->pack_loops.pop()
            }
        }

        if reads_nullable && it != &null {
            self.dyn()->flow.read_again(unwrap!(n->iterable))
        }

        self.dyn()->flow.env = self.dyn()->flow.loop_leave(&head)
        return n
    }

    /// `for i in a..b` where a bound only the instance can type (a duck call
    /// in a mixin body): the range has no type here, so the loop variable
    /// takes the type of the bound that has one of its own (operators.mdx,
    /// Ranges), the other bound's or else, per instance, the instance
    /// bound's. EmitIR spells that loop (`_inst_range_for`), and each
    /// instance checks that the type is an integer and converts the other
    /// bound without narrowing. Left unmarked, the loop reaches EmitIR with
    /// no lowering. The binder is untyped, as every value the instance types
    /// is, so it takes no written type and no shorthand.
    priv fn _instance_range(self, n: *Statements::RangedForStmt) {
        var r: *RangeExpr? = dyn_cast_if_present<RangeExpr>(
            self.dyn()->tu.strip_parens(n->iterable),
        )

        if r == &null || n->is_eval || unwrap!(n->iterable)->is_poisoned() || r->is_poisoned() {
            return
        }

        if r->begin == &null || r->end == &null {
            return
        }

        var b_inst = expr_instance_typed(r->begin)
        var e_inst = expr_instance_typed(r->end)
        if (!b_inst) && (!e_inst) {
            return
        }

        var own: *Expr? = null
        if !b_inst {
            own = r->begin
        } else if !e_inst {
            own = r->end
        }

        var elem: *Type? = null
        if own != &null {
            var unsafe *ot = self.dyn()->value_if_proven(own, own->type_)
            if ot == &null || !self.dyn()->tu.is_integer(canon_unqual(ot)) {
                if ot != &null {
                    self.dyn()->fail(
                        own,
                        DiagID::SC085E,
                        f"range bounds must be integers, not '{self.dyn()->tu.str(ot)}'",
                    )
                }

                self.dyn()->poison_only(n->iterable)
                return
            }

            var shape = ArgInfo()
            if !self.dyn()->is_untyped_literal(own)
                && !self.dyn()->literal_expr_shape(own, &shape) {
                elem = canon_unqual(ot)
            }
        }

        for var i: usize = 0; i < n->bindings.size(); ++i {
            var *b = n->bindings.get(i)
            if n->bindings.size() != 1
                || (!b->is_discard) && (b->type_ != &null || !b->shorthand.empty()) {
                self.dyn()->sc->diag->report(
                    DiagID::SC386E,
                    b->range.start,
                    "a loop over a range whose bound only the instance can type binds one name or '_' (no type, no '*' or '?')",
                ).first(b->range)->emit()
                self.dyn()->poison_only(n->iterable)
                return
            }
        }

        n->inst_range = true
        n->inst_elem  = elem
    }

    /// Whether each binder of `n` copies its element or borrows it
    /// (control-flow.mdx, Loop binders). Where the loop reads elements that
    /// stay where they are (an array, a slice, a record's `op in`, what a
    /// generator points at, a C++ range whose `*it` is an lvalue), a
    /// `const` binder borrows, and so does a plain one whose type cannot be
    /// copied (cannot_copy): a reference to const, read-only
    /// (VariableDecl::borrows). A plain binder of a generic parameter's type
    /// is decided per instance (VariableDecl::borrow_inst). A plain binder
    /// of any other type is a copy.
    ///
    /// A range's binder is a copy of a counter the loop advances before the
    /// body, and a generator value gives each value up to its binder
    /// (IterLowering::_given): neither is borrowed. A binder with a written
    /// type converts the element, and a `*x` binder is a pointer.
    priv fn _binder_modes(self, n: *Statements::RangedForStmt) {
        var k = n->iter_kind
        if k != Statements::IterKind::Array
            && k != Statements::IterKind::Slice
            && k != Statements::IterKind::User
            && k != Statements::IterKind::Cxx {
            return
        }

        if k == Statements::IterKind::Cxx
            && (n->cxx_deref == &null
                || unwrap!(n->cxx_deref)->value_category != Expr::ValueCategory::LValue) {
            return
        }

        if n->binds_yielded_ptr {
            return
        }

        var by_ptr = n->iter_yield == Statements::IterYield::Pointer
            || n->iter_yield == Statements::IterYield::UnsafePointer
        var generator = k == Statements::IterKind::User && n->iter_op == &null && !by_ptr
        for var i: usize = 0; i < n->bindings.size(); ++i {
            var *b = n->bindings.get(i)
            if is_null_addr(b)
                || b->is_discard
                || b->decl == &null
                || b->shorthand.has(Statements::BindingShorthand::Pointer)
                || b->shorthand.has(Statements::BindingShorthand::Nullable) {
                continue
            }

            var *vd? = dyn_cast_if_present<VariableDecl>(b->decl)
            if vd == &null || vd->type_ == &null {
                continue
            }

            if b->type_ != &null {
                var nm = self.dyn()->sc->ctx->get_spelling(vd->name)
                self._reject_array_binder(
                    b,
                    vd,
                    f"drop the written type and '{nm}' borrows the element, or bind '*{nm}' to point at it",
                )

                continue
            }

            // A generator's own value (`-> yield T`, a `Yield<T>`): each one
            // is given to the binder, which owns it.
            if generator
                && (n->bindings.size() > 1
                    || n->iter_elem != &null
                        && canon_unqual(n->iter_elem) == canon_unqual(vd->type_)) {
                continue
            }

            if b->is_const || cannot_copy(self.dyn()->sc, vd->type_) {
                vd->borrows = true
            } else if binder_mode_by_instance(vd->type_) {
                vd->borrow_inst = true
            }
        }
    }

    /// # the binder rule of a record's `op in`

    /// Which binders a loop over a record's own `op in` may write, read off
    /// what it yields and whether the selected form takes `const self`:
    ///
    ///   yield T             `for x`; through `const self` also `for const x`
    ///   yield *T            `for x` (a copy), `for *x`; through `const self`
    ///                       `for x`, `for const x`, `for const *x`
    ///   yield unsafe *T     `for unsafe *x`; through `const self` also
    ///                       `for const unsafe *x`
    ///   yield (A, B, ...)   with a pointer element: a binder list, one
    ///                       binder per element, each held to the row of its
    ///                       own element
    ///
    /// A pointer to const (`*const T`, `unsafe *const T`) is read-only
    /// through either form, so it takes the `const self` row. Every other
    /// binder is SC298E, with the spelling the form takes. Free (no rule)
    /// for a loop that is not over a record's `op in`. The builtin
    /// containers are held to the rule like any other type.
    priv fn _iter_yield_rule(self,
                             n:    *Statements::RangedForStmt,
                             elem: *Type?) -> Statements::IterYield {
        var free = Statements::IterYield::Free
        if n->iter_kind != Statements::IterKind::User || n->iter_op == &null || elem == &null {
            return free
        }

        var f: *FunctionDecl? = dyn_cast_if_present<FunctionDecl>(n->iter_op)
        if f == &null {
            return free
        }

        var unsafe *home = self.dyn()->tu.pattern_of(n->iter_op)
        var unsafe *hf   = dyn_cast_if_present<FunctionDecl>(home)
        var        form  = self.dyn()->tu.fn_iter_yield(hf)
        if form == Statements::IterYield::Free {
            return free
        }

        var by_const = f->is_const()
        if form == Statements::IterYield::Tuple {
            self._check_tuple_binders(n, unwrap!(f), hf, unwrap!(elem), by_const)
            return form
        }

        var ro = by_const
        if form != Statements::IterYield::Value {
            ro = ro || self.dyn()->tu.has_const(self.dyn()->tu.pointee(elem))
        }

        for var i: usize = 0; i < n->bindings.size(); ++i {
            var *b = n->bindings.get(i)
            if !is_null_addr(b) && !b->is_discard {
                self._check_iter_binder(n, unwrap!(f), b, unwrap!(elem), form, by_const, ro)
            }
        }

        return form
    }

    /// The binders of a loop over a tuple yield with a pointer element (see
    /// _iter_yield_rule): a lone binder is SC298E, since nothing would say
    /// whether it is the tuple of pointers or a copy of what they point at;
    /// a list of the tuple's arity holds each binder to its element's row.
    /// Another arity is _bind_tuple_yield's SC042E.
    priv fn _check_tuple_binders(self,
                                 n:        *Statements::RangedForStmt,
                                 f:        *FunctionDecl,
                                 hf:       *FunctionDecl?,
                                 elem:     *Type,
                                 by_const: bool) {
        var elems = self.dyn()->tu.tuple_elems(canon_unqual(elem))
        var forms: [Statements::IterYield] = self.dyn()->tu.fn_iter_yield_elems(
            hf,
        )

        if n->bindings.size() == 1 {
            var *b = n->bindings.get(0)
            if is_null_addr(b) || b->is_discard {
                return
            }

            self._whole_tuple_binder(n, f, b, elem, elems.size(), by_const)
            return
        }

        if elems.size() != n->bindings.size() || forms.size() != elems.size() {
            return
        }

        for var i: usize = 0; i < n->bindings.size(); ++i {
            var *b = n->bindings.get(i)
            if is_null_addr(b) || b->is_discard {
                continue
            }

            var ro = by_const
            if forms[i] != Statements::IterYield::Value {
                ro = ro || self.dyn()->tu.has_const(self.dyn()->tu.pointee(elems[i]))
            }

            self._check_iter_binder(
                n,
                f,
                b,
                elems[i],
                forms[i],
                by_const,
                ro,
                true,
            )
        }
    }

    /// `for e in m` over a tuple yield with a pointer element: SC298E, with
    /// the binder list of the tuple's arity it takes instead.
    priv fn _whole_tuple_binder(self,
                                n:        *Statements::RangedForStmt,
                                f:        *FunctionDecl,
                                b:        *Statements::Binding,
                                elem:     *Type,
                                arity:    usize,
                                by_const: bool) {
        var nm = if (b->name != &null) => (self.dyn()->sc->ctx->get_spelling(
                     unwrap!(b->name)->name,
                 ))
                 else => "_"
        var names = ""
        for var i: usize = 0; i < arity; ++i {
            if i > 0 {
                names = names + ", "
            }

            names = names + f"{nm}{i}"
        }

        var have = self._binder_spelling(
            b->is_const,
            b->shorthand.has(Statements::BindingShorthand::Pointer),
            b->shorthand.has(Statements::BindingShorthand::Unsafe),
            nm,
        )

        var recv = if (by_const) => ("const self") else => "self"
        var ys   = self.dyn()->tu.str(elem)
        var d = self.dyn()->sc->diag->report(
            DiagID::SC298E,
            b->range.start,
            f"'for {have}' does not bind what 'op in ({recv})' yields: '{ys}' holds a pointer, so it binds one binder per element, as 'for ({names})'",
        )

        d.first(b->range)
        d.note(
            DiagCode(DiagID::SC298N),
            f->range.start,
            f"'op in ({recv})' is declared here",
        )->child_first(f->range)
        d.emit()
        if b->decl != &null {
            unwrap!(b->decl)->poison()
        }
    }

    /// One binder against the rule (see _iter_yield_rule): SC298E with the
    /// nearest spelling the form takes, a note at the `op in`, and the edit.
    /// `elem` and `form` are the binder's own: the whole yield, or its
    /// element of a tuple yield. `ro`: what a pointer binder reaches is
    /// read-only (the const form, or a `*const T`). `in_tuple`: `elem` is
    /// an element of a tuple yield.
    priv fn _check_iter_binder(self,
                               n:        *Statements::RangedForStmt,
                               f:        *FunctionDecl,
                               b:        *Statements::Binding,
                               elem:     *Type,
                               form:     Statements::IterYield,
                               by_const: bool,
                               ro:       bool,
                               in_tuple: bool = false) {
        var cst = b->is_const
        var ptr = b->shorthand.has(Statements::BindingShorthand::Pointer)
        var uns = b->shorthand.has(Statements::BindingShorthand::Unsafe)

        var nm = if (b->name != &null) => (self.dyn()->sc->ctx->get_spelling(
                     unwrap!(b->name)->name,
                 ))
                 else => "_"
        var want_cst = cst
        var want_ptr = ptr
        var want_uns = false
        var takes    = ""
        if form == Statements::IterYield::Value {
            want_ptr = false
            want_cst = cst && by_const
            takes = if (by_const) => (f"'for {nm}' or 'for const {nm}'") else => f"only 'for {nm}'"
        } else if form == Statements::IterYield::Pointer {
            if ro {
                want_cst = cst || ptr
                takes    = f"'for {nm}', 'for const {nm}' or 'for const *{nm}'"
            } else {
                want_cst = false
                takes    = f"'for {nm}' or 'for *{nm}'"
            }
        } else {
            want_ptr = true
            want_uns = true
            want_cst = cst && ro
            takes = if (ro) => (f"'for unsafe *{nm}' or 'for const unsafe *{nm}'")
                    else => f"only 'for unsafe *{nm}'"
        }

        if want_cst == cst && want_ptr == ptr && want_uns == uns {
            return
        }

        var have = self._binder_spelling(cst, ptr, uns, nm)
        var recv = if (by_const) => ("const self") else => "self"
        var ys   = self.dyn()->tu.str(elem)
        // One binder of a tuple list is named on its own: `(a, *c)`.
        var who = if (n->bindings.size() > 1) => (f"the binder '{have}'") else => f"'for {have}'"
        var msg = f"{who} does not bind what 'op in ({recv})' yields: '{ys}' binds {takes}"
        if form == Statements::IterYield::Value && ptr {
            var pt = if (by_const) => ("*const ") else => "*"
            msg = if (in_tuple) => (msg + f"; to bind a pointer to it, declare that element '{pt}{ys}'")
                  else => msg + f"; to bind a pointer to the element, declare 'op in ({recv}) -> yield {pt}{ys}'"
        } else if ro && form == Statements::IterYield::Pointer && ptr && !cst {
            msg = if (by_const) => (msg + "; through 'const self' the element is read-only")
                  else => msg + "; it points at a read-only element"
        } else if cst && !want_cst && !by_const {
            var ts = self.dyn()->tu.str(
                canon_unqual(self.dyn()->tu.as_value(unwrap!(n->iterable)->type_)),
            )

            msg = if (self._has_const_iter_form(
                      unwrap!(n->iterable)->type_,
                  )) => (msg + "; a '*' binder beside it keeps the loop on 'op in (self)'")
                  else => msg + f"; '{ts}' declares no 'op in (const self)'"
        }

        var d = self.dyn()->sc->diag->report(
            DiagID::SC298E,
            b->range.start,
            msg.copy(),
        )

        d.first(b->range)
        d.note(
            DiagCode(DiagID::SC298N),
            f->range.start,
            f"'op in ({recv})' is declared here",
        )->child_first(f->range)
        self._binder_fix(&d, n, b, want_cst, want_ptr, want_uns)
        d.emit()
        if b->decl != &null {
            unwrap!(b->decl)->poison()
        }
    }

    /// The edit that respells binder `b` of loop `n` as the one wanted.
    /// The binder's range covers its own `var` / `const` only when it
    /// wrote one; a leading keyword of the whole header is outside it.
    /// So a change of const is an edit inside the range: the binder's
    /// own keyword rewritten, or `const ` added to an element of a list
    /// (valid under any header keyword) or to a lone binder written
    /// right after `for ` (no header keyword to clash with).
    priv fn _binder_fix(self,
                        d:        *DiagBuilder,
                        n:        *Statements::RangedForStmt,
                        b:        *Statements::Binding,
                        want_cst: bool,
                        want_ptr: bool,
                        want_uns: bool) {
        var cst = b->is_const
        var nm = if (b->name != &null) => (self.dyn()->sc->ctx->get_spelling(
                     unwrap!(b->name)->name,
                 ))
                 else => "_"
        var bare = n->bindings.size() > 1 || self._bare_for_header(n, b)
        if want_cst == cst || b->is_explicit || (want_cst && !cst && bare) {
            var kw = ""
            if b->is_explicit || want_cst != cst {
                kw = if (want_cst) => ("const ") else => "var "
            }

            var want = self._binder_spelling(want_cst, want_ptr, want_uns, nm)
            d->fix(
                b->range,
                kw + self._binder_spelling(false, want_ptr, want_uns, nm),
                f"write 'for {want}'",
            )
        }
    }

    /// The header of loop `n` writes no `var` / `const` of its own before
    /// its lone binder `b`: from the loop's start to the binder the source
    /// is the `for` keyword (after `eval`, on an eval loop) and blanks,
    /// however many. False when that text is not the file's own, which only
    /// withholds a fix-it.
    priv fn _bare_for_header(self, n: *Statements::RangedForStmt, b: *Statements::Binding) -> bool {
        var text = self.dyn()->sc->ctx->get_spelling(
            SourceRange(n->range.start, b->range.start),
        )

        var seen_for       = false
        var i:       usize = 0
        while i < text.size() {
            var c = text[i]
            if c == (' ' as u8) || c == ('\t' as u8) || c == ('\n' as u8) || c == ('\r' as u8) {
                i += 1
                continue
            }

            var rest = string(
                unsafe ((text.data() as unsafe *const u8) + i) as *const u8,
                text.size() - i,
            )

            if (!seen_for) && rest.starts_with("for") {
                seen_for = true
                i += 3
                continue
            }

            if (!seen_for) && n->is_eval && rest.starts_with("eval") {
                i += 4
                continue
            }

            return false
        }

        return seen_for
    }

    /// `t` (the iterable's type) declares `op in (const self)`.
    priv fn _has_const_iter_form(self, t: *Type?) -> bool {
        var cands: [*Decl]
        self.dyn()->ml.lookup(
            self.dyn()->tu.as_value(t),
            DeclName::op_name(TokenKind::KwIn, TokenKind::TkUnknown),
            &cands,
        )

        for var i: usize = 0; i < cands.size(); ++i {
            var *f? = dyn_cast<FunctionDecl>(cands[i])
            if f != &null && f->is_const() && OperatorFacts::is_iteration(f) {
                return true
            }
        }

        return false
    }

    /// The binders of a loop over a tuple yield with a pointer element, one
    /// per element: over a pointer element the binder takes its pointee
    /// (`v` a copy, `*v` the yielded pointer), read-only through `by_const`
    /// or a `*const T`; over a value element, the element. Which elements
    /// are pointers is read off the declaration (fn_iter_yield_elems).
    priv fn _bind_tuple_yield(self, n: *Statements::RangedForStmt, elem: *Type?, by_const: bool) {
        var *tt?  = canon_unqual(elem)
        var elems = self.dyn()->tu.tuple_elems(tt)
        var forms: [Statements::IterYield] = self.dyn()->tu.fn_iter_yield_elems(
            dyn_cast_if_present<FunctionDecl>(
                self.dyn()->tu.pattern_of(n->iter_op),
            ),
        )

        if n->bindings.size() == 1 {
            self._bind_one(n->bindings.get(0), tt, by_const)

            return
        }

        if elems.size() != n->bindings.size() || forms.size() != elems.size() {
            self.dyn()->fail(
                n->iterable,
                DiagID::SC042E,
                f"{n->bindings.size()} binding(s) but '{self.dyn()->tu.str(tt)}' has {elems.size()} element(s)",
            )

            return
        }

        for var i: usize = 0; i < n->bindings.size(); ++i {
            var pe: *Type? = null
            if forms[i] != Statements::IterYield::Value {
                pe = self.dyn()->tu.pointee(elems[i])
            }

            if pe == &null {
                self._bind_one(n->bindings.get(i), elems[i], by_const)
            } else {
                self._bind_one(
                    n->bindings.get(i),
                    pe,
                    by_const || self.dyn()->tu.has_const(pe),
                )
            }
        }
    }

    /// `const unsafe *x`, `*x`, `x`: a binder as it is written.
    priv fn _binder_spelling(self, cst: bool, ptr: bool, uns: bool, const nm: string) -> string {
        var out = ""
        if cst {
            out = "const "
        }

        if uns {
            out = out + "unsafe "
        }

        if ptr {
            out = out + "*"
        }

        return out + nm
    }

    /// A C++ range whose `*it` is a reference to const (std::set, a
    /// const_iterator): what `for *x` may point at is read-only. The
    /// element type itself is kept unqualified (canonicals carry no quals),
    /// so the constness is read off the loop's own `*it` here.
    priv fn _cxx_yields_const(self, n: *Statements::RangedForStmt) -> bool {
        if n->iter_kind != Statements::IterKind::Cxx || n->cxx_deref == &null {
            return false
        }

        var *d? = unwrap!(n->cxx_deref)->type_
        if d == &null {
            return false
        }

        if isa<CXXLValueRefType>(d) {
            d = cast<CXXLValueRefType>(d)->referee
        } else if isa<CXXRValueRefType>(d) {
            d = cast<CXXRValueRefType>(d)->referee
        } else if unwrap!(n->cxx_deref)->value_category != Expr::ValueCategory::LValue {
            // A prvalue element is copied into a loop temporary; that copy
            // is the binder's to point at, mutable.
            return false
        }

        // A pointer iterator (a `const T*` from `begin() const`) derefs to
        // an lvalue of its pointee, cv kept, with no reference around it.
        return self.dyn()->tu.has_const(d)
    }

    /// A user generator's `for *x` points at what its `yield` hands over:
    /// the generator's own place for a mutable lvalue, a frame copy for one
    /// const by type or by root (EmitIR::_yield), a temporary for anything
    /// else. A write through `x` reaches neither the container nor a later
    /// read, so unless every `yield` names a mutable place `x` points to
    /// const. Read off the generator's typed body (type_generator_early
    /// types one declared below the loop first). A yield a generic body
    /// leaves to the instance names no place known here, so it reads as
    /// const too, but only once the body has been walked: one still being
    /// typed (the loop is inside it) has yields not reached yet. Outside a
    /// generic body an untyped yield is a foreign value or a later pass's
    /// hole and still says nothing.
    priv fn _user_yields_readonly(self, n: *Statements::RangedForStmt) -> bool {
        if n->iter_kind != Statements::IterKind::User {
            return false
        }

        var f: *FunctionDecl? = self._loop_generator(n, false)
        if f == &null || f->body_kind != FnBodyKind::Block || f->body_block == &null {
            return false
        }

        var g:   *FunctionDecl = unwrap!(f)
        var scan               = YieldPlaceScan()
        scan.instance_readonly = g->has_yield && !self._being_typed(g) && panic_in_generic(g)
        return scan.any_readonly(g->body_block)
    }

    /// `f`'s body is on the frame stack: typing it now, around this point.
    priv fn _being_typed(self, f: *FunctionDecl) -> bool {
        var frames: *[TyperFrame] = &self.dyn()->frames
        for var i: usize = 0; i < frames->size(); ++i {
            if (*frames)[i].fn_decl == f {
                return true
            }
        }

        return false
    }

    /// A generator value the loop cannot see into (a local, a field, a
    /// call of a function that returns a `Yield<T>`): no `yield` is in
    /// view, so nothing says each step hands over a place and not a
    /// temporary. A pointer binder there points to const, and one that does
    /// not say so is an error with the `const` to add. A direct call of a
    /// generator is read off its yields instead (_user_yields_readonly).
    priv fn _stored_generator_readonly(self, n: *Statements::RangedForStmt) -> bool {
        if n->iter_kind != Statements::IterKind::User
            || n->iter_op != &null
            || n->iterable == &null
            || unwrap!(n->iterable)->is_poisoned()
            || self._generator_called(unwrap!(n->iterable), true) != &null {
            return false
        }

        for var i: usize = 0; i < n->bindings.size(); ++i {
            var *b = n->bindings.get(i)
            if !is_null_addr(b)
                && !b->is_discard
                && !b->is_const
                && b->shorthand.has(Statements::BindingShorthand::Pointer) {
                self._stored_generator_binder(n, b)
            }
        }

        return true
    }

    /// The error for one mutable pointer binder over a stored generator
    /// (_stored_generator_readonly), at the binder, with a note at the
    /// variable that holds the generator when the loop names one.
    priv fn _stored_generator_binder(self, n: *Statements::RangedForStmt, b: *Statements::Binding) {
        var uns = b->shorthand.has(Statements::BindingShorthand::Unsafe)
        var nm = if (b->name != &null) => (self.dyn()->sc->ctx->get_spelling(
                     unwrap!(b->name)->name,
                 ))
                 else => "_"
        var have = self._binder_spelling(false, true, uns, nm)
        var want = self._binder_spelling(true, true, uns, nm)
        var src  = self.dyn()->sc->ctx->get_spelling(unwrap!(n->iterable)->range)
        var d = self.dyn()->sc->diag->report(
            DiagID::SC387E,
            b->range.start,
            f"'for {have}' over the generator value '{src}' points to const: the loop cannot see what it yields, so a write through '{nm}' could be lost; write 'for {want}'",
        )

        d.first(b->range)
        // typed locals: a narrowed read in this generic body reaches the
        // backend as the nullable wrapper, and a C++ template deduces it
        var held: *VariableDecl? = &null
        var u_or: *Expr?         = self.dyn()->tu.strip_parens(n->iterable)
        if u_or != &null {
            var u: *Expr = unwrap!(u_or)
            if isa<NamedIdentExpr>(u) {
                held = dyn_cast_if_present<VariableDecl>(
                    cast<NamedIdentExpr>(u)->resolved_decl,
                )
            }
        }

        if held != &null {
            var hv: *VariableDecl = unwrap!(held)
            d.note(
                hv->range.start,
                f"'{src}' holds the generator; iterate a call of it in the loop header to write through what it yields",
            )->child_first(hv->range)
        }

        self._binder_fix(&d, n, b, true, true, uns)
        d.emit()
    }

    /// The function a user `for` iterates through: its `op in`, else the
    /// generator its iterable is a direct call of (_generator_called).
    priv fn _loop_generator(self, n: *Statements::RangedForStmt, written: bool) -> *FunctionDecl? {
        var *f? = dyn_cast_if_present<FunctionDecl>(n->iter_op)
        if f == &null {
            f = self._generator_called(unwrap!(n->iterable), written)
        }

        return f
    }

    /// A `for *x` over a generator declared below the loop in this TU: its
    /// body is not typed yet, and its yields decide whether `x` points to
    /// const before the loop body is typed. Typed now; the walk skips it
    /// when it gets there. A generic one is typed the same way, against its
    /// bounds; its instances share that body. One being typed right now (the
    /// loop is inside it) keeps the mutable `x`.
    fn type_generator_early(self, n: *Statements::RangedForStmt) {
        if n->iter_kind != Statements::IterKind::User {
            return
        }

        var f: *FunctionDecl? = self._loop_generator(n, true)
        if f == &null
            || f->is_poisoned()
            || f->has_yield
            || f->body_kind != FnBodyKind::Block
            || f->body_block == &null
            || !self.dyn()->tu.is_generator_return(f->return_type) {
            return
        }

        // A generic function, a member of a generic record and a member of
        // an extension (generic or not) read only their own decl's
        // parameters and clauses, the extension's through lexical_dc
        // (push_fn_frame), so each types here as it would in the walk.
        if self.dyn()->tu.is_foreign(unwrap!(f))
            || decl_is_instance(f) {
            return
        }

        var early: *[*FunctionDecl] = &self.dyn()->early_typed
        for var i: usize = 0; i < early->size(); ++i {
            if (*early)[i] == f {
                return
            }
        }

        if self._being_typed(unwrap!(f)) {
            return
        }

        // No yield typed (has_yield) and one with a value left untyped: the
        // walk has not been there. A generator with no such yield has
        // nothing to decide.
        var scan = YieldPlaceScan()
        scan.any_readonly(f->body_block)
        if !scan.untyped {
            return
        }

        // Expression-level state of whatever encloses the loop: the body
        // typed here must neither see it nor leave its own behind.
        var saved_now   = self.dyn()->early_now
        var saved_discr = self.dyn()->discr_enum
        var saved_head  = self.dyn()->variant_head
        var saved_cmp   = self.dyn()->null_compared
        var saved_store = self.dyn()->store_value
        self.dyn()->discr_enum    = &null
        self.dyn()->variant_head  = &null
        self.dyn()->null_compared = &null
        self.dyn()->store_value   = &null
        early->push(unwrap!(f))
        self.dyn()->early_now = f
        self.dyn()->traverse_function_decl(unwrap!(f))
        self.dyn()->early_now     = saved_now
        self.dyn()->discr_enum    = saved_discr
        self.dyn()->variant_head  = saved_head
        self.dyn()->null_compared = saved_cmp
        self.dyn()->store_value   = saved_store
    }

    /// A `[const T;]`: its elements are const whatever the slice binding is.
    priv fn _const_slice_iter(self, it: *Type?) -> bool {
        var unsafe *o = canon_unqual(self.dyn()->tu.as_value(it))
        if o == &null || !self.dyn()->tu.is_slice(o) {
            return false
        }

        var args = self.dyn()->tu.record_args(o)
        return args.size() == 1 && args[0] != &null && canon_has_const(args[0])
    }

    /// TypeUtil::for_binds_yielded_pointer, with a call's generator read off
    /// its declaration as an `op in` is: `-> yield T` at `T = *P` yields
    /// values, so `*x` there is the address of the yielded value.
    priv fn _binds_yielded_pointer(self, n: *Statements::RangedForStmt, elem: *Type?) -> bool {
        if !self.dyn()->tu.for_binds_yielded_pointer(n, elem) {
            return false
        }

        var *g? = self._generator_called(unwrap!(n->iterable))
        if g == &null {
            return true
        }

        var unsafe *gp = dyn_cast_if_present<FunctionDecl>(
            self.dyn()->tu.pattern_of(unsafe (g as *Decl)),
        )

        if gp == &null {
            gp = g
        }

        return self.dyn()->tu.fn_iter_yield(gp) == Statements::IterYield::Pointer
    }

    /// The generator a `Yield<T>` iterable is a direct call of
    /// (`for *x in b.squares()`), or null. `written`: read off the declared
    /// `-> yield T` (an instance's pattern's: the instance may not carry the
    /// written form), for one whose body (which sets is_generator) is not
    /// typed yet.
    priv fn _generator_called(self, e: *Expr, written: bool = false) -> *FunctionDecl? {
        var unsafe *d = callee_decl(
            dyn_cast_if_present<CallExpr>(self.dyn()->tu.strip_parens(e)),
        )

        var f: *FunctionDecl? = dyn_cast_if_present<FunctionDecl>(d)
        if f == &null {
            return &null
        }

        var pf: *FunctionDecl? = dyn_cast_if_present<FunctionDecl>(
            self.dyn()->tu.pattern_of(unsafe (f as *Decl)),
        )

        var g = f->is_generator
        if written {
            g = false
            if pf != &null {
                // typed local: a narrowed read in this generic body reaches
                // the backend as the nullable wrapper
                var p: *FunctionDecl = unwrap!(pf)
                g = self.dyn()->tu.is_generator_return(p->return_type)
            }
        }

        return if (g) => (f) else => &null
    }

    /// A const array or vector owns its elements, so what `for *x` points
    /// at through one is const, as `&a[i]` is. The builtin vector
    /// iterates through its own `op in (const self)` (IterKind::User), which
    /// says nothing about the element's const: without this a `for *e` over
    /// a const `[T]` wrote the elements and compiled. A slice is a view over
    /// storage it does not own and keeps its elements' own const.
    priv fn _const_owner_iter(self, n: *Statements::RangedForStmt, it: *Type?) -> bool {
        if it == &null {
            return false
        }

        var *o? = it
        if isa<CXXLValueRefType>(o) {
            o = cast<CXXLValueRefType>(o)->referee
        } else if isa<CXXRValueRefType>(o) {
            o = cast<CXXRValueRefType>(o)->referee
        }

        if !self.dyn()->tu.has_const(o) {
            return false
        }

        return n->iter_kind == Statements::IterKind::Array
            || n->iter_kind == Statements::IterKind::Vector
            || self.dyn()->tu.is_vector_like(canon_unqual(o))
    }

    /// `for h in *arr` over a C++ range whose element is an abstract class
    /// (toml::array yields toml::node): `h` binds a COPY, which C++ cannot
    /// make, and the failure would surface as clang's "variable type is an
    /// abstract class" in emitted code. Said here, at the binding,
    /// with the `for *h` that iterates by pointer.
    priv fn _by_value_abstract(self, n: *Statements::RangedForStmt, elem: *Type?) {
        if elem == &null || n->iter_kind != Statements::IterKind::Cxx || n->bindings.size() != 1 {
            return
        }

        var *b = n->bindings.get(0)
        if is_null_addr(b) || b->is_discard || b->name == &null || b->type_ != &null {
            return
        }

        if b->shorthand.has(Statements::BindingShorthand::Pointer) {
            return
        }

        var cd: *ClassDecl? = dyn_cast_if_present<ClassDecl>(
            self.dyn()->tu.record_decl(canon_unqual(elem)),
        )

        if cd == &null || (!unwrap!(cd)->is_abstract) {
            return
        }

        var bn = self.dyn()->sc->ctx->get_spelling(unwrap!(b->name)->name)
        var tn = self.dyn()->tu.str(elem)
        var d = self.dyn()->sc->diag->report(
            DiagID::SC249E,
            b->range.start,
            f"cannot bind '{bn}' by value: '{tn}' is abstract; iterate by pointer",
        )

        d.first(b->range)
        d.note(unwrap!(cd)->name.range.start, f"'{tn}' is declared abstract here")
        d.insert(b->range.start, "*", "bind a pointer to each element")
        d.emit()
        if b->decl != &null {
            unwrap!(b->decl)->poison()
        }
    }

    /// `(a, b) = e` needs a tuple `e` with a part for each place: SC028E
    /// otherwise, its hidden binders poisoned.
    priv fn _assign_arity(self, n: *Statements::DestructuringDeclStmt, t: *Type?) -> bool {
        var *tu_? = canon_unqual(t)
        if tu_ == &null || n->value->is_poisoned() {
            return true
        }

        var count = n->bindings.size()
        if self.dyn()->tu.is_tuple(tu_) && self.dyn()->tu.tuple_elems(tu_).size() == count {
            return true
        }

        self.dyn()->fail(
            n->value,
            DiagID::SC028E,
            f"cannot convert '{self.dyn()->tu.str(t)}' to a tuple of {count} places",
        )

        for var i: usize = 0; i < count; ++i {
            if n->bindings.get(i)->decl != &null {
                unwrap!(n->bindings.get(i)->decl)->poison()
            }
        }

        return false
    }

    fn traverse_destructuring_decl_stmt(self,
                                        n: *Statements::DestructuringDeclStmt) -> *Statements::DestructuringDeclStmt {
        if is_null_addr(n) {
            return n
        }

        var t: *Type? = self.dyn()->type_of(n->value, &null)
        if n->kind_ != Statements::DestructureKind::Struct {
            var assigns = n->kind_ == Statements::DestructureKind::Assign
            if assigns && !self._assign_arity(n, t) {
                return n
            }

            self._bind_list(&n->bindings, t, n->value)
            self._reject_array_parts(&n->bindings, assigns)
            return n
        }

        // struct destructure: by field name. A binder takes the field of its
        // own name; a field no binder names is left unread.
        var d = self.dyn()->tu.record_decl(self.dyn()->tu.as_value(t))
        if t != &null && (d == &null || !self.dyn()->tu.is_named_struct(d)) {
            self.dyn()->fail(
                n->value,
                DiagID::SC096E,
                f"cannot destructure '{self.dyn()->tu.str(t)}' by field name",
            )

            return n
        }

        for var i: usize = 0; i < n->bindings.size(); ++i {
            var *b = n->bindings.get(i)
            if is_null_addr(b) || b->is_discard || b->name == &null {
                continue
            }

            var ft: *Type? = null
            if d != &null {
                var spelled             = self.dyn()->sc->ctx->get_spelling(unwrap!(b->name)->name)
                var fd:     *FieldDecl? = self.dyn()->tu.field_named(d, spelled)
                if fd == &null {
                    self.dyn()->sc->diag->report(
                        DiagID::SC040E,
                        b->range.start,
                        f"'{self.dyn()->tu.decl_name(d)}' has no field named '{spelled}'",
                    ).first(b->range)->emit()
                    unwrap!(b->decl)->poison()
                    continue
                }

                if unwrap!(fd)->type_ != &null {
                    var fd_t: *Type? = fd->type_
                    ft = self.dyn()->ded_scratch()->member_through(
                        t,
                        unwrap!(fd_t)->canonical,
                    )
                }
            }

            self._bind_one(unsafe (b as *Statements::Binding?), ft)
        }

        return n
    }

    fn traverse_context_binding_stmt(self,
                                     n: *Statements::ContextBindingStmt) -> *Statements::ContextBindingStmt {
        if is_null_addr(n) {
            return n
        }

        var t: *Type? = self.dyn()->type_of(n->value, &null)
        // enter/exit protocol lowering is a lang-item question; the binder
        // takes the value's type until ContextLowering says otherwise.
        self._bind_list(&n->bindings, t, n->value)
        if !is_null_addr(n->body) {
            self.dyn()->dispatch_stmt(n->body)
        }

        return n
    }

    /// Each arm starts from the state before the match, refined by what its
    /// pattern proves (Compiler/Spec/Nullables.md#match: on a `T?`, `case null` sees the
    /// place Null and every later arm NonNull; on a `T?` place proven
    /// non-null the match is on its `T` and a `case null` arm is
    /// unreachable) and by its guard's true set.
    /// After it, the join of the arms' ends, a diverging arm excluded: the
    /// state before the match is not joined in, since a match is exhaustive
    /// (a non-exhaustive one is SC120E), so no path skips every arm.
    fn traverse_match_stmt(self, n: *Statements::MatchStmt) -> *Statements::MatchStmt {
        if is_null_addr(n) {
            return n
        }

        var decl: *Type? = self.dyn()->type_of(n->scrutinee, &null)
        decl = self.dyn()->match_infer_column(n->scrutinee, &n->cases, decl)
        var st: *Type? = self.dyn()->match_proven_column(
            n->scrutinee,
            &n->cases,
            decl,
        )

        var entry = null_env_copy(self.dyn()->flow.env)
        if st != decl {
            n->null_arm = self.dyn()->match_proven_null_arm(&n->cases)
        } else {
            n->null_arm = self.dyn()->match_null_first(
                n->scrutinee,
                &n->cases,
                st,
                n->range,
                true,
            )
        }

        self.dyn()->flow.match_enter(n->scrutinee, &n->cases, &entry)
        var fell:    [NullFall]
        var bad_null            = self.dyn()->match_null_missed(n->null_arm, st)
        var acc                 = self.dyn()->flow.dead_env()
        for var i: usize = 0; i < n->cases.size(); ++i {
            var *mc = n->cases.get(i)
            var col: *Type? = self.dyn()->match_arm_enter(
                n->null_arm,
                n->scrutinee,
                mc,
                i,
                st,
                &entry,
            )

            if self.dyn()->match_arm_dropped(n->null_arm, st, i) {
                self.dyn()->flow.env = self.dyn()->flow.dead_env()
                col                  = decl
            }

            for var j: usize = 0; j < mc->patterns.size(); ++j {
                self.dyn()->type_pattern(mc->patterns[j], col)
            }

            self.dyn()->match_bind(n->scrutinee, &n->cases, i, &entry, &fell)

            if mc->body != &null {
                self.dyn()->dispatch_stmt(unwrap!(mc->body))
            }

            if mc->expression != &null {
                self.dyn()->type_of(mc->expression, &null)
            }

            var end = null_env_copy(self.dyn()->flow.env)
            acc = self.dyn()->flow.join(&acc, &end)
        }

        if n->cases.size() == 0 {
            acc = null_env_copy(entry)
        }

        self.dyn()->flow.env = null_env_copy(acc)
        if bad_null {
            self.dyn()->flow.restore_place(&entry, n->scrutinee)
            n->scrutinee->poison()
        }

        return n
    }

    /// The binder `decl` of a `catch` arm (a statement's or an
    /// expression's) takes its type: the arm's filter `filter`, or the bare
    /// Panic record for an arm with none. A binder already typed, or no
    /// binder, is left alone.
    fn type_catch_binder(self, decl: *Decl?, filter: *Type?) {
        var *vd? = dyn_cast_if_present<VariableDecl>(decl)
        if vd == &null || vd->type_ != &null {
            return
        }

        var ft: *Type? = null
        if filter != &null && filter->canonical != &null {
            ft = filter->canonical
        }

        if ft == &null {
            var a: [*Type]
            ft = self.dyn()->tu.lang_record(WellKnownType::Panic, &a)
        }

        if ft != &null {
            vd->type_ = canon_unqual(ft)
        }
    }

    /// A `catch` arm starts from the state before the `try` with whatever
    /// the body assigns assumed (it may throw anywhere); after the
    /// statement, the body's end joined with every arm's.
    fn traverse_try_catch_stmt(self, n: *Statements::TryCatchStmt) -> *Statements::TryCatchStmt {
        if is_null_addr(n) {
            return n
        }

        var entry = null_env_copy(self.dyn()->flow.env)
        var since = self.dyn()->flow.mark()
        if !is_null_addr(n->try_body) {
            self.dyn()->dispatch_stmt(n->try_body)
        }

        var acc = null_env_copy(self.dyn()->flow.env)
        var arm_entry = self.dyn()->flow.try_entry(
            &entry,
            n->try_body,
            &null,
            since,
        )

        for var i: usize = 0; i < n->arms.size(); ++i {
            var *arm = n->arms.get(i)
            self.type_catch_binder(arm->decl, arm->filter)
            self.dyn()->flow.env = null_env_copy(arm_entry)
            if arm->body != &null {
                self.dyn()->dispatch_stmt(unwrap!(arm->body))
            }

            var end = null_env_copy(self.dyn()->flow.env)
            acc = self.dyn()->flow.join(&acc, &end)
        }

        self.dyn()->flow.env = null_env_copy(acc)
        return n
    }

    fn traverse_unsafe_block_stmt(self,
                                  n: *Statements::UnsafeBlockStmt) -> *Statements::UnsafeBlockStmt {
        if is_null_addr(n) {
            return n
        }

        self.dyn()->ovl.unsafe_depth += 1
        if !is_null_addr(n->body) {
            self.dyn()->dispatch_stmt(n->body)
        }

        self.dyn()->ovl.unsafe_depth -= 1
        return n
    }

    /// A block: its statements in order, then its end, where the `finally`
    /// bodies typed in it run (NullnessFlow::block_leave).
    fn traverse_compound_stmt(self, n: *Statements::CompoundStmt) -> *Statements::CompoundStmt {
        if is_null_addr(n) || self.dyn()->walkup_compound_stmt(n) == false {
            return n
        }

        self.type_block_stmts(n, n->body.size())
        self.dyn()->flow.block_leave(n)
        return n
    }

    /// The first `count` statements of the block `n`, in order. A `finally`
    /// body runs at the block's exits, after any part of the rest of it,
    /// so it is typed from the state the rest may leave (finally_enter),
    /// and the statements after it continue from the state before it
    /// (finally_leave). The caller ends the block (flow.block_leave).
    ///
    /// The statements a statement needs ahead of it (_lead) join the block
    /// once all are typed: in front of a declaration, else in a block of
    /// their own around the statement, so they end with it.
    fn type_block_stmts(self, n: *Statements::CompoundStmt, count: usize) {
        var lead: [*Stmt]
        var from: [usize]
        for var i: usize = 0; i < count; i++ {
            if self.stop {
                break
            }

            var *s = *n->body.get(i)
            if !isa<Statements::FinallyStmt>(s) {
                var mark = self._lead.size()
                self._follows = if (i > 0) => (s) else => null
                self.dyn()->dispatch_stmt(s) // discard
                for var k: usize = mark; k < self._lead.size(); ++k {
                    lead.push(self._lead[k])
                    from.push(i)
                }

                while self._lead.size() > mark {
                    self._lead.pop()
                }

                continue
            }

            var open = self.dyn()->flow.finally_enter(n, i + 1)
            self.dyn()->dispatch_stmt(s) // discard
            self.dyn()->flow.finally_leave(
                cast<Statements::FinallyStmt>(s)->body,
                open,
            )
        }

        if lead.size() == 0 {
            return
        }

        var *ctx        = self.dyn()->sc->ctx
        var synth       = LowerSynth(self.dyn()->sc)
        var out         = ListBuilder<*Stmt>(ctx)
        var k:    usize = 0
        for var i: usize = 0; i < n->body.size(); ++i {
            var *s           = *n->body.get(i)
            var own: [*Stmt]
            while k < lead.size() && from[k] == i {
                own.push(lead[k])
                k += 1
            }

            if own.size() > 0 && !isa<Statements::DeclStmt>(s) {
                own.push(s)
                out.push(synth.block(s->range, own))
                continue
            }

            for var j: usize = 0; j < own.size(); ++j {
                out.push(own[j])
            }

            out.push(s)
        }

        out.freeze_into(&n->body)
    }

    /// SC296E: `inline "asm"` outside an unsafe context. Nothing checks what
    /// the assembly does, so the docs put it in `unsafe` (c-cpp-calling.mdx,
    /// "Inline ASM"); accepting it anywhere left that promise unenforced.
    /// Only assembly: the other inline languages are their own
    /// matter (c-cpp-calling.mdx says `inline "c++"` is not supported).
    fn traverse_inline_block_stmt(self,
                                  n: *Statements::InlineBlockStmt) -> *Statements::InlineBlockStmt {
        if is_null_addr(n) || n->lang != Statements::FFILang::Asm || self.dyn()->in_unsafe() {
            return n
        }

        var b = self.dyn()->sc->diag->report(
            DiagID::SC296E,
            n->range.start,
            "an inline assembly block must be inside 'unsafe': the compiler cannot check what the assembly does",
        )

        b.first(n->range)
        b.insert(n->range.start, "unsafe { ", "wrap it in an unsafe block")
        b.insert(n->range.end, " }", "close the unsafe block")
        b.emit()
        return n
    }

    fn traverse_runtime_assert_stmt(self,
                                    n: *Statements::RuntimeAssertStmt) -> *Statements::RuntimeAssertStmt {
        if is_null_addr(n) {
            return n
        }

        if !is_null_addr(n->condition) {
            self.dyn()->require_bool(n->condition, "an 'assert' condition")
        }

        // The message is evaluated when the assertion fails, as a `string`.
        // No path through it reaches the next statement, so nothing it checks,
        // assigns or leaves by counts there
        if n->message != &null {
            var after = null_env_copy(self.dyn()->flow.env)
            var c     = self.dyn()->flow.cond_of(n->condition)
            self.dyn()->flow.env = null_env_copy(c.f)
            var unsafe *st = self.dyn()->tu.string_type()
            self.dyn()->type_of(n->message, st)
            self.dyn()->check_convertible(n->message, st)
            self.dyn()->flow.env = null_env_copy(after)
        }

        return n
    }

    fn traverse_static_assert_stmt(self,
                                   n: *Statements::StaticAssertStmt) -> *Statements::StaticAssertStmt {
        if is_null_addr(n) {
            return n
        }

        if !is_null_addr(n->condition) {
            self.dyn()->require_bool(n->condition, "a static assertion")
        }

        if n->message != &null {
            self.dyn()->type_of(n->message, self.dyn()->tu.string_type())
        }

        if n->unknown_body {
            self.dyn()->flow.diverge()
        }

        return n
    }

    fn traverse_panic_stmt(self, n: *Statements::PanicStmt) -> *Statements::PanicStmt {
        if is_null_addr(n) {
            return n
        }

        if !is_null_addr(n->payload) {
            self.dyn()->type_of(n->payload, &null)
        }

        self.dyn()->flow.diverge()
        return n
    }

    /// `yield e` types against the enclosing generator's element. Every
    /// other place a `yield` can sit is an error here, so EmitIR only ever
    /// meets one inside a function it knows is a generator.
    fn traverse_yield_stmt(self, n: *Statements::YieldStmt) -> *Statements::YieldStmt {
        if is_null_addr(n) {
            return n
        }

        var fr: *TyperFrame? = self.cur_frame()
        if fr == &null || fr->closure != &null || !fr->is_generator {
            if !is_null_addr(n->value) {
                self.dyn()->type_of(n->value, &null)
                // re-read: a closure in the value pushes its frame, and a
                // `frames` that grew moved this one
                fr = self.cur_frame()
            }

            if fr == &null {
                self.dyn()->sc->diag->report(
                    DiagID::SC111E,
                    n->range.start,
                    "'yield' outside a function",
                ).first(n->range)->emit()
            } else if fr->closure != &null {
                // Lifts when closures are emitted at all; a closure frame has
                // no FunctionDecl to carry the generator fact yet.
                self.dyn()->sc->diag->report(
                    DiagID::SC111E,
                    n->range.start,
                    "a closure cannot yield yet",
                ).first(n->range)->emit()
            } else {
                var *f? = fr->fn_decl
                var b = self.dyn()->sc->diag->report(
                    DiagID::SC111E,
                    n->range.start,
                    "'yield' in a function that does not return 'yield T'",
                )

                b.first(n->range)
                if f != &null && f->return_type != &null && unwrap!(f->return_type)->range.is_valid() {
                    b.note(
                        unwrap!(f->return_type)->range.start,
                        "declare the return type 'yield T' to make this a generator",
                    )->child_first(unwrap!(f->return_type)->range)
                } else if f != &null && !f->is_operator {
                    b.note(
                        f->name.range.start,
                        "this function has no return type; declare '-> yield T' to make it a generator",
                    )->child_first(f->name.range)
                }

                b.emit()
            }

            return n
        }

        if fr->fn_decl != &null {
            unwrap!(fr->fn_decl)->has_yield = true
        }

        if is_null_addr(n->value) {
            return n
        }

        var *elem? = fr->yield_elem
        self.dyn()->type_of(n->value, elem)
        // No instance yields this nullable as the element, so it is judged
        // here, where every other dependent value is the instance's question.
        if elem != &null && elem->is_dependent() && self.dyn()->drops_null(n->value->type_, elem) {
            self.dyn()->check_convertible(n->value, elem)
        }

        // The backing array of `[1, 2]` as a slice dies at the suspension.
        if self.dyn()->reject_slice_literal(
            n->value,
            "yielded from a generator",
            elem,
            false,
        ) {
            return n
        }

        // Either side dependent is the instance's question.
        var *vt? = n->value->type_
        if elem != &null && !elem->is_dependent() && !(vt != &null && vt->is_dependent()) {
            self.dyn()->check_convertible(n->value, elem)
        }

        self.dyn()->flow.suspended(n->value, n->range)
        return n
    }
}

/// The `yield`s of one generator body: whether any hands over something
/// other than a mutable lvalue (StmtTyping::_user_yields_readonly). A yield
/// not typed yet says nothing.
class YieldPlaceScan derives RecursiveASTVisitor<YieldPlaceScan> {
    pub var readonly: bool = false
    pub var untyped:  bool = false ///< a yield's value is not typed yet.
    /// The body has been walked: a value left untyped for the instance
    /// (expr_instance_typed) names no place known here, so it is read-only.
    pub var instance_readonly: bool = false

    fn YieldPlaceScan(self) { }

    pub fn any_readonly(self, body: *Statements::CompoundStmt?) -> bool {
        self.traverse_compound_stmt(unwrap!(body))
        return self.readonly
    }

    fn visit_yield_stmt(self, n: *Statements::YieldStmt) -> bool {
        var *v = n->value
        if is_null_addr(v) {
            return true
        }

        if self.instance_readonly && expr_instance_typed(v) {
            self.readonly = true
            return true
        }

        if v->type_ == &null {
            if !v->is_poisoned() {
                self.untyped = true
            }

            return true
        }

        if v->value_category != Expr::ValueCategory::LValue
            || canon_has_const(v->type_)
            || place_has_const_root(v) {
            self.readonly = true
        }

        return true
    }
}
