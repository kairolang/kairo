/// --- The Kairo Project ------------------- Sema/Resolve/TypeResolve.k --- ///
///
/// Phase T: every non-dependent Type node becomes canonical.
///
///   \detail
///     T assigns types to type NODES only (Compiler/Spec/Pipeline.md#sema-pass-order "T"). Typing
///     expressions (inference, coercion, operator resolution) is
///     TypeInference/M2 territory and never happens here.
///
///     T NEVER REWRITES A NODE. It fills exactly four kinds of slot:
///       Type::canonical           the uniqued, unqualified identity
///       Type::type_flags          dependence, propagated up from components
///       ChainType::ChainSegment::resolved_*  what each `::` segment bound to
///       Type::poisoned            when a diagnostic was emitted
///     `T` inside `fn foo<T>()` stays a ChainType whose canonical is a
///     GenericParamType. Rewriting node kinds through a RAV is unsafe (the
///     parent already holds the old pointer type) and buys nothing: every
///     consumer reads `->canonical`, not `->kind`. One exception, and it
///     keeps the kind: the `T` minted for `@create E::V { f: v }`'s
///     storage call loses its variant segment, so it is the enum
///     (_create_variant_head).
///
///   \par Demand-driven, not two-phase
///     Resolution recurses: `type A = B` needs B canonical first, and B may
///     live three files away. `resolve()` is memoized on ResolutionState and
///     `_expand_alias` claims the alias decl before descending, so
///     `type A = B; type B = A` is a DIAGNOSTIC (with the whole chain as
///     notes), not a hang. The whole-TU walk in run() is just a driver that
///     visits every node once; any node may already be Resolved by the time
///     the walk reaches it because something else demanded it first.
///
///   \par Post-order
///     dispatch_type is overridden to walk children THEN resolve the parent.
///     That is the whole ordering discipline: by the time `_resolve_pointer`
///     runs, `pointee->canonical` is set, so the store is only ever handed
///     canonical components: its one contract.
///
///   \par Cross-TU nodes
///     T never dispatches a node it does not own. An imported alias body or
///     a default on an imported primary is READ through its slots; DAG order
///     (CompilerInstance::_sema) is what guarantees those slots are filled.
///     `_foreign` is the gate.
///
///   \par One error, one home
///     Unknown-type-name, generic arity, alias cycle, builtin-with-args,
///     value-param-as-type, non-type-in-type-position: HERE. Unresolved
///     value idents: N. Conformance of bases/impls: ConformanceChecking.
///     Whether a const generic arg is actually constant: the evaluator.
///
///   Phase: RESOLVE (T)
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
ffi "c++" import "llvm/ADT/DenseMap.h"

import AST::ASTSupport::{
    FrozenList,
    create_empty_frozen_list,
}
import AST::AttrFacts::AttrFacts
import AST::Context::ASTContext::ASTContext
import AST::Context::DeclContext::{
    DeclContext,
    DeclContextKind,
}
import AST::Context::InstantiationRegistry::{
    BuiltValue,
    InstanceEntry,
    InstanceLatch,
}
import AST::Context::SymbolTable::{
    DeclName,
    OverloadCell,
}
import AST::DeclFacts::{
    decl_enclosing_extension,
    decl_generic_params,
    decl_has_ffi_linkage,
    decl_has_no_instance,
    decl_heads_type,
    decl_instantiated_from,
    decl_is_imported,
    decl_is_instance,
    decl_name,
    decl_name_imm,
    decl_name_tok,
    decl_pattern,
    decl_requires_clause,
    decl_set_instantiated_from,
    decl_set_spec_kind,
    decl_spec_args,
    decl_spec_kind,
    decl_unbounded,
    for_each_unwrapped_decl,
    misplaced_pack,
    param_is_type_pack,
}
import AST::EnumNiche::plain_enum_width
import AST::ExprFacts::{
    CalleeOpt,
    callee_decl,
    callee_generic_args,
    construction_of,
    explicit_canon_args,
    lane_query_of,
    runtime_array_of,
    strip_parens,
}
import AST::Kind::DeclKind::{
    DeclKind,
    to_string,
}
import AST::Kind::ExprKind::{
    ExprKind,
    to_string,
}
import AST::Kind::TypeKind::{
    TypeKind,
    to_string,
}
import AST::LangItems::{
    LangAttrs,
    WellKnownType,
    to_string,
    tuple_field_name,
}
import AST::Mixin::Annotation::VisibilityKind
import AST::Mixin::TypeQual::TypeQual
import AST::Node::Base::{
    Decl,
    Expr,
    Type,
}
import AST::Node::CanonicalNodes::{
    BuiltinInfo,
    BuiltinKind,
    BuiltinType,
    QUAL_CONST,
    QUAL_VOLATILE,
    QualifiedType,
    RecordType,
    builtin_for_token,
    builtin_info,
    canon_unqual,
    lane_shape_of,
}
import AST::Node::Casting::{
    cast,
    dyn_cast,
    dyn_cast_if_present,
    is_recovery,
    isa,
    isa_and_present,
}
import AST::Node::Declarations
import AST::Node::Expressions::{
    AlignOfExpr,
    BinaryOperatorExpr,
    CallExpr,
    ClosureExpr,
    ConstraintExpr,
    CxxNewExpr,
    InitListExpr,
    ListLiteralExpr,
    NamedInitializerExpr,
    ParenExpr,
    SizeOfExpr,
    SubscriptExpr,
    TupleLiteralExpr,
    TypeCastExpr,
    UnaryOperatorExpr,
}
import AST::Node::PrimaryExpressions::{
    BooleanLiteralExpr,
    ChainExpr,
    CharacterLiteralExpr,
    FloatingLiteralExpr,
    IntegerLiteralExpr,
    NamedIdentExpr,
    StringLiteralExpr,
}
import AST::Node::Statements::{
    CompoundStmt,
    DeclStmt,
    RangedForStmt,
    ReturnStmt,
}
import AST::Node::Types::{
    CXXLValueRefType,
    CXXRValueRefType,
    ChainType,
    FixedArrayType,
    FunctionPointerType,
    GenericParamType,
    MapType,
    NullableType,
    OpaqueFFIType,
    PackExpansionType,
    PointerType,
    SelfType,
    SetType,
    SubstGenericParamType,
    TupleType,
    TypeExpr,
    TypeOfType,
    ValueOp,
    VariadicPackType,
    VectorType,
}
import AST::OperatorFacts::OperatorFacts
import AST::ParamMode::ParamMode
import AST::PrimitiveLimits::{
    PrimLimit,
    PrimitiveLimits,
}
import AST::RuntimeShape::{
    ExtentRefs,
    is_instance_field,
    is_integer_type,
}
import AST::VisibilityFacts::visibility_word
import AST::Visitor::RecursiveASTVisitor::{
    RecursiveASTVisitor,
    named_call_arg_value,
}
import Diagnostic::Code::DiagCode
import Diagnostic::DiagBuilder::DiagBuilder
import Diagnostic::NoteText::{
    declared_here,
    named_declared_here,
    previously_declared_here,
}
import Diagnostic::Registry::DiagID
import Lexer::Immediate::{
    Immediate,
    string_chain_bytes,
}
import Location::SourceLocation::SourceLocation
import Location::SourceRange::SourceRange
import Native::UTF8Decode::decode_utf8_lut
import Sema::Check::ConstEval::ConstEval
import Sema::Check::EffectPropagation::canonical_set
import Sema::Check::EvalUsage::has_eval_ctor
import Sema::Check::Pack::PackChecking
import Sema::Check::ValueSlot::{
    LIST_MAX,
    SlotMiss,
    ValueSlot,
}
import Sema::Foreign::MacroConst::CTypes::{
    c_spelling_is_alias,
    c_spelling_of,
    c_type_item,
}
import Sema::Foreign::MacroConst::Suggest::suggest_macro_use
import Sema::Resolve::GenericArgs::GenericArgs
import Sema::Resolve::ImportResolution::{
    QualifiedHead,
    qualified_head,
    report_pinned_place,
}
import Sema::Resolve::MemberLookup::MemberLookup
import Sema::Resolve::NameLookup::{
    NameLookup,
    QualifiedUse,
    SemaLookupResult,
}
import Sema::Resolve::NameResolution::LocalScope
import Sema::Resolve::NameSuggest::{
    NameSuggester,
    ReachedFiles,
    SuggestWant,
}
import Sema::Resolve::ResolutionState::ResolveState
import Sema::Resolve::ValueRun::{
    RunCall,
    RunFrame,
}
import Sema::SemaContext::{
    FoldWaitingType,
    OnceMention,
    SemaContext,
    SemaPhase,
}
import Sema::Type::ArgumentDeduction::Deduction
import Sema::Type::Conversion::float_suffix_kind
import Sema::Type::LaneForm::LaneFormKind
import Sema::Type::LaneRules::{
    as_lane,
    lane_dependent,
    lane_elem_of,
    lane_form_kind,
    lane_mask_of,
    lane_query_kind,
    lane_type,
    lane_type_needed,
    report_form_written,
    report_lane_fault,
}
import Sema::Type::PanicSets::PanicSets
import Sema::Type::Substitution::Substitution
import Sema::Type::TargetFeatures::has_float_format
import Sema::Type::TypeUtil::{
    TypeUtil,
    conjuncts,
}
import Support::FlagSet::FlagSet
import Support::NullAddr::is_null_addr
import Token::Token::Token
import Token::TokenKind::{
    TokenKind,
    is_annotation,
}

/// SC415E at `at`: a pointer to a runtime array would not carry its length.
/// `view` is the slice to use in place of `at`, or empty where none can be
/// spelled.
pub fn report_runtime_array_pointer(sc:          *SemaContext,
                                    at:          SourceRange,
                                    const view:  string,
                                    const title: string) {
    var b = sc->diag->report(
        DiagID::SC415E,
        at.start,
        "a pointer to a runtime-sized array has no length; take a slice",
    )

    b.first(at)
    if view.size() > 0 {
        b.fix(at, view.copy(), title.copy())
    }

    b.emit()
}

/// One generic-parameter scope on T's lexical stack. Generic params are
/// NOT in any symbol table (they come off the declaring node), so T
/// keeps its own stack exactly as N keeps a locals stack.
pub class GenericFrame {
    pub var owner:  *Decl?                                      = null ///< the declaring decl; null for a closure with no generic parameters.
    pub var params: FrozenList<*Declarations::GenericParamDecl>
    pub var ctx:    *ASTContext?                                = null ///< where `params`' names live; null for this TU.

    fn GenericFrame(self) { }
}

/// The resolver's lexical state as it was before _enter_decl_scope; handed
/// back to _leave_decl_scope unchanged.
pub class SavedDeclScope {
    pub var cur_dc: *DeclContext?  = null
    pub var frames: [GenericFrame]
    pub var selfs:  [*Type]
    pub var ltypes: [LocalScope]
    fn SavedDeclScope(self) { }
}

/// The computed-value walk's state (TypeResolution::_vx_enter) as it was
/// before a nested walk; handed back to _vx_leave unchanged.
pub class SavedValueWalk {
    pub var bad:     *Expr?                       = null
    pub var why:     string
    pub var fn_:     *Declarations::FunctionDecl? = null
    pub var in_call: u32                          = 0
    pub var unres:   bool                         = false
    pub var running: bool                         = false
    pub var early:   bool                         = false
    fn SavedValueWalk(self) { }
}

/// The pack expansions under a partial's written pattern argument: every
/// one (`all`), and those that end a generic argument list (`last`:
/// `Tup<A, Rest...>`), nested lists included. The registry binds a pack
/// from an expansion that ends its list (InstantiationRegistry::
/// _match_seq), so _register_type_spec registers a pattern only when the
/// two agree. An expansion's own pattern is not looked into.
pub class PatternPacks derives RecursiveASTVisitor<PatternPacks> {
    pub var all:  [*Type]
    pub var last: [*Type]

    fn PatternPacks(self) { }

    fn visit_type(self, n: *Type) -> bool {
        if is_null_addr(n) {
            return false
        }

        if isa<PackExpansionType>(n) {
            self.all.push(n)
            return false
        }

        if isa<ChainType>(n) {
            var *c = cast<ChainType>(n)
            for var i: usize = 0; i < c->segments.size(); ++i {
                var *seg = c->segments.get(i)
                var k    = seg->generic_args.size()
                if k == 0 {
                    continue
                }

                var *t? = seg->generic_args.get(k - 1)->ty
                if t != &null && isa<PackExpansionType>(t) {
                    self.last.push(t)
                }
            }
        }

        return true
    }
}

/// The T pass. One instance per TU per run.
///
///        State is three cursors, all save/restored by the traverse_*
///        overrides:
///          cur_dc: innermost TABLE-owning scope, for unqualified lookup.
///          frames: generic-param frames, innermost last.
///          _selfs: what `Self` and the `self` receiver denote in each
///                     enclosing type body, innermost last. A TYPE, not a
///                     decl: a record body is its own record over its own
///                     params, but `extend <T> Wrap<Box<T>>` is Wrap<Box<T>>
///                     and `extend i32` is i32, neither of which a decl can
///                     say.
pub class TypeResolution derives RecursiveASTVisitor<TypeResolution> {
    pub var sc: *SemaContext

    var cur_dc: *DeclContext? = null
    /// Where the out-of-line definition being resolved was WRITTEN, while its
    /// owning scope (cur_dc) lives in another TU; null otherwise. Mirrors
    /// NameResolution::_ool_lexical; handed to NameLookup::unqualified_in_body.
    priv var _ool_lexical: *DeclContext?  = null
    var      frames:       [GenericFrame]
    prot var _selfs:       [*Type]
    /// The local-type stack: one frame per brace scope, holding the type
    /// decls written at statement scope. They sit in no table and are not
    /// generic params, so no other lookup source finds them.
    var ltypes: [LocalScope]

    /// The files this one reaches through its imports, for the import
    /// suggestion on an unknown type name: walked on the first, then reused.
    priv var _reached: ReachedFiles

    /// How many alias-through-alias expansions are in flight right now. The
    /// resolution stack cannot answer this: it counts EVERY decl T descends
    /// into, so a two-link alias chain reached from inside a deep generic body
    /// would trip a budget the user set for alias depth alone. Bounded by
    /// sc->opts.max_type_alias_depth (--cmax-type-alias-depth).
    priv var _alias_depth: usize = 0

    /// The late fold's last re-resolution (resolve_fold_waiting): nothing
    /// waits any more, a name still undecided is the error it is.
    priv var _fold_final: bool = false

    /// Counters for the driver's summary line.
    pub var n_canonical: usize = 0
    pub var n_dependent: usize = 0
    pub var n_errored:   usize = 0

    pub fn TypeResolution(self, sc: *SemaContext?) {
        self.sc = unwrap!(sc)
    }

    /// The generic ARGUMENT that is resolved (`N` of `Buf<N>` or
    /// `Buf<N...>`), or the part of a tuple or an array in it: only a chain
    /// that is one may read as a value, a generic value parameter there is an
    /// argument, not a misused type
    /// (Compiler/Spec/Eval.md#generic-value-parameters). Never a chain nested
    /// in another type: the `M` of `E<*M>` is a type operand and stays
    /// R023E. Null outside an argument.
    priv var _arg_top: *Type? = null

    /// Set `_arg_top` for argument `t`; returns the outer one for
    /// _leave_arg. Every argument walk goes through this pair.
    priv fn _enter_arg(self, t: *Type?) -> *Type? {
        var *saved? = self._arg_top
        var *px?    = dyn_cast_if_present<PackExpansionType>(t)
        self._arg_top = if (px != &null) => (px->pattern) else => t
        return saved
    }

    priv fn _leave_arg(self, saved: *Type?) {
        self._arg_top = saved
    }

    priv fn _is_arg(self, t: *Type) -> bool {
        return self._arg_top == t
    }

    /// Part `t` of argument `n`, a tuple or an array: it stands where the
    /// argument does, so `Span<(N, M)>` is two values (_value_list). A pack in
    /// one has no length yet and stays a type.
    priv fn _part_of(self, n: *Type, t: *Type?) {
        if !self._is_arg(n) || isa_and_present<PackExpansionType>(t) {
            self.dispatch_type(t)
            return
        }

        var *saved? = self._enter_arg(t)
        self.dispatch_type(t)
        self._leave_arg(saved)
    }

    fn traverse_tuple_type(self, n: *TupleType) -> *TupleType {
        for var i: usize = 0; i < n->elements.size() && !self.stop; ++i {
            self._part_of(n, n->elements[i])
        }

        return n
    }

    fn traverse_vector_type(self, n: *VectorType) -> *VectorType {
        self._part_of(n, n->element)
        return n
    }

    fn traverse_fixed_array_type(self, n: *FixedArrayType) -> *FixedArrayType {
        if n->is_incomplete {
            self.dispatch_type(n->element)
        } else {
            self._part_of(n, n->element)
        }

        if n->size_expr != &null {
            self.dispatch_expr(n->size_expr)
        }

        return n
    }

    /// A value parameter's default is an argument (`<eval N: usize = CAP>`).
    fn traverse_generic_param_decl(self,
                                   n: *Declarations::GenericParamDecl) -> *Declarations::GenericParamDecl {
        if n->is_const_param && n->default_type != &null {
            var *saved? = self._enter_arg(n->default_type)
            self.dispatch_type(n->default_type)
            self._leave_arg(saved)
        }

        return RecursiveASTVisitor<TypeResolution>::traverse_generic_param_decl(
            self,
            n,
        )
    }

    fn traverse_generic_arg(self, a: *ChainType::GenericArg) {
        var *saved? = self._enter_arg(a->ty)
        RecursiveASTVisitor<TypeResolution>::traverse_generic_arg(self, a)
        self._leave_arg(saved)
    }

    /// `E<3, [M]>` of a type in an expression: the list of values is refused
    /// for a type parameter here, with the names that do not resolve, as the
    /// same arguments of a written type are.
    fn traverse_named_ident_expr(self, n: *NamedIdentExpr) -> *NamedIdentExpr {
        RecursiveASTVisitor<TypeResolution>::traverse_named_ident_expr(self, n)
        if n->generic_args.size() == 0
            || n->resolved_decl == &null
            || isa_and_present<Declarations::FunctionDecl>(n->resolved_decl) {
            return n
        }

        var gps = decl_generic_params(n->resolved_decl)
        for var i: usize = 0; i < n->generic_args.size(); ++i {
            var *a   = n->generic_args.get(i)
            var slot = GenericArgs::positional_slot(gps, i)
            if a->name != &null
                || is_null_addr(a->ty)
                || a->ty->canonical == &null
                || slot >= gps.size()
                || is_null_addr(gps[slot])
                || gps[slot]->is_const_param
                || !GenericArgs::is_value(unwrap!(a->ty->canonical)) {
                continue
            }

            if GenericArgs(self.sc).value_in_type(a->ty) {
                a->ty->poison()
            }
        }

        return n
    }

    /// A specialization's pattern argument fills one slot of the primary,
    /// exactly as a use's argument does: `class <eval M: usize, P> E<M, *P>`.
    fn traverse_spec_arg(self, t: *Type?) {
        var *saved? = self._enter_arg(t)
        RecursiveASTVisitor<TypeResolution>::traverse_spec_arg(self, t)
        self._leave_arg(saved)
    }

    /// The `T` of `@create E::V { f: v }`'s storage call while that
    /// expression is walked. AllocSugarDesugar mints it from the
    /// initializer's head before names resolve, so it reads `E::V`; only
    /// this one node takes a variant path as its enum (_create_variant_head).
    priv var _create_head: *ChainType? = null

    fn traverse_cxx_new_expr(self, n: *CxxNewExpr) -> *CxxNewExpr {
        var *saved? = self._create_head
        self._create_head = self._created_init_type(n)
        var *out = RecursiveASTVisitor<TypeResolution>::traverse_cxx_new_expr(
            self,
            n,
        )

        self._create_head = saved
        return out
    }

    /// The storage call's first generic argument when `n` is `@create` of an
    /// initializer (`T { f: v }`, written with its head); null otherwise.
    priv fn _created_init_type(self, n: *CxxNewExpr) -> *ChainType? {
        var *ini? = dyn_cast_if_present<NamedInitializerExpr>(
            construction_of(n->init),
        )

        var *st? = dyn_cast_if_present<CallExpr>(n->storage)
        if ini == &null || ini->is_dotted || st == &null {
            return &null
        }

        var *id? = dyn_cast_if_present<NamedIdentExpr>(st->callee)
        if id == &null || id->generic_args.size() == 0 {
            return &null
        }

        return dyn_cast_if_present<ChainType>(id->generic_args.get(0)->ty)
    }

    /// `@create E::V { f: v }` builds an E, so in the storage call's `T`
    /// (_create_head) a path whose last segment `d` is a payload variant
    /// names the variant's enum: the chain is cut to its prefix and
    /// resolved as that, `Node` / `Opt<i64>`. True when it was. Anywhere
    /// else a variant path stays a value (_vx_name).
    priv fn _create_variant_head(self, ct: *ChainType, i: usize, d: *Decl?) -> bool {
        if self._create_head != ct || i + 1 != ct->segments.size() || i == 0 {
            return false
        }

        var *ev? = dyn_cast_if_present<Declarations::EnumVariantDecl>(d)
        if ev == &null {
            return false
        }

        var *en? = self._variant_enum(unwrap!(ev))
        if en == &null || !en->is_adt {
            return false
        }

        ct->segments.truncate(i)
        self._resolve_chain(ct)
        return true
    }

    /// The enum a variant belongs to, null when its context is no enum.
    priv fn _variant_enum(self, v: *Declarations::EnumVariantDecl) -> *Declarations::EnumDecl? {
        var *vdc? = v->semantic_dc
        if vdc == &null {
            return &null
        }

        return dyn_cast_if_present<Declarations::EnumDecl>(vdc->owner_decl())
    }

    fn traverse_chain_type(self, n: *ChainType) -> *ChainType {
        if self.dyn()->walkup_chain_type(n) == false {
            return n
        }

        for var i: usize = 0; i < n->segments.size(); i++ {
            if self.stop {
                break
            }

            var *seg = n->segments.get(i)
            for var j: usize = 0; j < seg->generic_args.size(); j++ {
                if self.stop {
                    break
                }

                var *arg = seg->generic_args.get(j)
                if is_null_addr(arg->ty) {
                    continue
                }

                var *saved? = self._enter_arg(arg->ty)
                self.dyn()->dispatch_type(arg->ty)
                self._leave_arg(saved)
            }
        }

        return n
    }

    /// Entry point. PRE: NamesResolved (redecl chains linked, out-of-line
    /// attached; both needed so a name resolves to the DEFINITION). POST
    /// (advanced by the driver): every non-dependent Type node canonical.
    fn run(self) {
        self.sc->require_phase(SemaPhase::NamesResolved)
        var *tu? = self.sc->tu
        if tu == &null {
            return
        }

        if tu->program == &null {
            return
        }

        eval if !defined!(NDEBUG) {
            if is_null_addr(self.sc->types) {
                kairo::std::ice_fail(
                    r"TypeResolution: canonical store not wired",
                )
            }
        }

        self.cur_dc = tu
        self._register_specs_in(tu)

        self.run(tu)
    }

    /// # The post-order hook

    /// Children first (base dispatch recurses), then this node. Every other
    /// method in this file may assume its components are already canonical.
    fn dispatch_type(self, e: *Type?) -> *Type? {
        if e == &null {
            return e
        }

        if self.stop {
            return e
        }

        var *out? = RecursiveASTVisitor<TypeResolution>::dispatch_type(self, e)

        self.resolve(out)
        return out
    }

    /// Resolve ONE node whose children are already resolved. Idempotent via
    /// rstate: a node demanded twice is computed once.
    ///
    /// ### Returns
    /// the canonical, or null for dependent / errored.
    fn resolve(self, t: *Type?) -> *Type? {
        if t == &null {
            return &null
        }

        if self.sc->rstate.type_done(t) {
            return t->canonical
        }

        if is_recovery(t) {
            // A failed PARSE. Already diagnosed by the parser; poison so
            // consumers degrade, say nothing.
            t->poison()
            self.sc->rstate.set_type_state(t, ResolveState::Errored)
            self.n_errored += 1
            return &null
        }

        if t->is_atomic() {
            self._reject_atomic(t)
        }

        match t->kind {
            case TypeKind::ChainType {
                self._resolve_chain(cast<ChainType>(t))
            } case TypeKind::BuiltinType { // canonical by construction.
                0
            } case TypeKind::RecordType { // canonical by construction.
                0
            } case TypeKind::PointerType {
                self._resolve_pointer(cast<PointerType>(t))
            } case TypeKind::NullableType {
                self._resolve_nullable(cast<NullableType>(t))
            } case TypeKind::VectorType {
                self._resolve_vector(cast<VectorType>(t))
            } case TypeKind::SetType {
                self._resolve_set(cast<SetType>(t))
            } case TypeKind::MapType {
                self._resolve_map(cast<MapType>(t))
            } case TypeKind::TupleType {
                self._resolve_tuple(cast<TupleType>(t))
            } case TypeKind::FixedArrayType {
                self._resolve_array(cast<FixedArrayType>(t))
            } case TypeKind::FunctionPointerType {
                self._resolve_fnptr(cast<FunctionPointerType>(t))
            } case TypeKind::SelfType {
                self._resolve_self(cast<SelfType>(t))
            } case TypeKind::GenericParamType {
                self._resolve_gparam_node(cast<GenericParamType>(t))
            } case TypeKind::SubstGenericParamType {
                self._resolve_subst(cast<SubstGenericParamType>(t))
            } case TypeKind::VariadicPackType {
                self._resolve_variadic(cast<VariadicPackType>(t))
            } case TypeKind::PackExpansionType {
                self._resolve_pack_expansion(cast<PackExpansionType>(t))
            } case TypeKind::CXXLValueRefType {
                self._resolve_cxx_lref(cast<CXXLValueRefType>(t))
            } case TypeKind::CXXRValueRefType {
                self._resolve_cxx_rref(cast<CXXRValueRefType>(t))
            } case TypeKind::OpaqueFFIType {
                self._resolve_opaque(cast<OpaqueFFIType>(t))
            } case TypeKind::QualifiedType { // canonical by construction.
                0
            } case TypeKind::InferredType { // TypeInference owns; no canonical here.
                0
            } case TypeKind::TypeOfType {
                self._mark_inst_dependent(t)
                self.sc->typeof_types.push(t)
            } // needs expr typing (StmtTyping::resolve_typeof_type).

            case TypeKind::TypeExpr {
                self._resolve_value_arg(cast<TypeExpr>(t))
            } default {
                0
            }
        }

        // The written cv-qualifiers, onto the canonical. Every kind but
        // four: a canonical carries its own; a reference cannot be
        // qualified (`const T&` qualifies the REFEREE, and the ref arms do
        // that themselves); and a function type's remaining qualifiers are
        // effects, which are not cv.
        if t->canonical != &null && !t->is_poisoned() {
            var k = t->kind
            if k != TypeKind::QualifiedType
                && k != TypeKind::CXXLValueRefType
                && k != TypeKind::CXXRValueRefType
                && k != TypeKind::FunctionPointerType {
                var q = self._canon_quals(t)
                if q != 0 {
                    t->canonical = self.sc->types->qualified(t->canonical, q)
                }
            }
        }

        // The written effect qualifiers are sugar for a DECLARED type, as
        // `[T]` is for Vector: `yield T` is Yield<T>, `async T` is Future<T>.
        // Without this the canonical was the bare T, so `upto(5)` typed as
        // i32 and `g.next()` / `g.current()` were R025E on it. Only the
        // written qualifier lowers; the frame and ReturnPathCheck still read
        // it off the syntax node (TypeUtil::is_generator_return).
        if t->canonical != &null && !t->is_poisoned() {
            if t->is_yield() || t->is_async() {
                var ek = if (t->is_yield()) => (WellKnownType::Yield) else => WellKnownType::Future
                var ea: [*Type]
                ea.push(unwrap!(t->canonical))
                t->canonical = self._lang_record(t, ek, &ea)
            }
        }

        if t->waits_for_fold() && !t->is_poisoned() {
            var w = FoldWaitingType{}
            w.t       = t
            w.dc      = self.cur_dc
            w.arg_top = self._is_arg(t)
            self.sc->fold_waiting.push(w)
        }

        var st = ResolveState::Resolved
        if t->is_poisoned() {
            st = ResolveState::Errored
            self.n_errored += 1
        } else if t->canonical != &null {
            self.n_canonical += 1
        } else if t->is_dependent() || t->is_instantiation_dependent() {
            self.n_dependent += 1
        }

        self.sc->rstate.set_type_state(t, st)
        return t->canonical
    }

    /// # Structural kinds
    ///
    /// Shape of every one: read the component's canonical; if null, inherit
    /// its dependence/poison and stop; else ask the store.

    priv fn _resolve_pointer(self, n: *PointerType) {
        if !self._component_ok(n, n->pointee) || self._rt_component(n, n->pointee) {
            return
        }

        n->canonical = self.sc->types->pointer(
            n->pointee->canonical,
            n->is_unsafe_ptr,
        )
    }

    priv fn _resolve_nullable(self, n: *NullableType) {
        if !self._component_ok(n, n->inner) || self._rt_component(n, n->inner) {
            return
        }

        // `T?` is `Null<T>` to C++ (NullableTypeLowering): with no
        // builtin root to declare it, nothing could lower it. A file of the
        // builtin root itself may be typed before the one that declares it.
        if !self.sc->well_known->has(WellKnownType::Null)
            && (is_null_addr(self.sc->g) || !self.sc->g->is_builtin_fid(self.sc->ctx->fid)) {
            self.sc->diag->report(
                DiagID::R055E,
                n->range.start,
                f"lang item '{to_string(WellKnownType::Null)}' is not declared in the builtin root",
            ).first(n->range)->emit()
            n->poison()
            return
        }

        n->canonical = self.sc->types->nullable(n->inner->canonical)
    }

    /// The canonical RECORD for a container lang item, or null with `n`
    /// poisoned when the builtin root does not declare it.
    ///
    /// `[T]`, `{T}` and `{K: V}` are sugar for a DECLARED type, so an unbound
    /// item is a real error at the use rather than a quiet fall back to a
    /// structural canonical: the two would be different identities for the
    /// same written type, and the mismatch would surface far from here.
    ///
    /// The unbound item is diagnosed HERE, where there is a written node to
    /// point at; SemaContext::lang_record returns null for it and has no
    /// range of its own. Everything else (trimming to the arity, and
    /// registering a concrete instance) is that one builder's, so a written
    /// `[T;]` and one a literal takes are the same canonical.
    priv fn _lang_record(self, n: *Type, k: WellKnownType, args: *[*Type]) -> *Type? {
        var *d? = self.sc->well_known->get(k)
        if d == &null {
            self.sc->diag->report(
                DiagID::R055E,
                n->range.start,
                f"lang item '{to_string(k)}' is not declared in the builtin root",
            ).first(n->range)->emit()
            n->poison()
            return &null
        }

        return self.sc->lang_record(k, args)
    }

    priv fn _resolve_vector(self, n: *VectorType) {
        if !self._component_ok(n, n->element) || self._rt_component(n, n->element) {
            return
        }

        var args: [*Type]
        args.push(unwrap!(n->element->canonical))
        if self._value_list(n, unsafe &args, TokenKind::OpLSquare) {
            return
        }

        n->canonical = self._lang_record(n, WellKnownType::Vector, &args)
    }

    priv fn _resolve_set(self, n: *SetType) {
        if !self._component_ok(n, n->element) || self._rt_component(n, n->element) {
            return
        }

        var args: [*Type]
        args.push(unwrap!(n->element->canonical))
        n->canonical = self._lang_record(n, WellKnownType::HashSet, &args)
    }

    priv fn _resolve_cxx_lref(self, n: *CXXLValueRefType) {
        if !self._component_ok(n, n->referee) {
            return
        }

        // A reference has no cv of its own: `const T&` qualifies the
        // referee. The written qualifier lands there, and resolve()'s
        // central wrap skips reference kinds so it is not applied twice.
        var *referee? = self.sc->types->qualified(
            n->referee->canonical,
            self._canon_quals(n),
        )

        n->canonical = self.sc->types->cxx_lref(referee)
    }

    priv fn _resolve_cxx_rref(self, n: *CXXRValueRefType) {
        if !self._component_ok(n, n->referee) {
            return
        }

        var *referee? = self.sc->types->qualified(
            n->referee->canonical,
            self._canon_quals(n),
        )

        n->canonical = self.sc->types->cxx_rref(referee)
    }

    /// `atomic T` names no type. The word is never dropped in silence: a plain
    /// `T` shared by threads loses updates. Reported at each written word.
    priv fn _reject_atomic(self, t: *Type) {
        for var i: usize = 0; i < t->spans.size(); ++i {
            var *span = t->spans.at(i)
            if span->qual_flag != (TypeQual<Type>::Flags::IsAtomic as u16) {
                continue
            }

            var b = self.sc->diag->report(
                DiagID::SC507E,
                span->range.start,
                "'atomic' types are not supported yet",
            )

            b.first(span->range)
            b.note(
                "for a value that threads share, 'var n = cxx::std::#atomic<i64>(0)', captured as '|*n|', then 'n->fetch_add(1)' (with 'ffi \"c++\" import \"atomic\"')",
            )

            b.note(
                "or 'var m: i64 = 0', captured as '|*m|', then '__builtin_atomic_fetch_add(m, 1 as i64, MemoryOrder::SeqCst)'",
            )

            b.emit()
        }
    }

    /// The bits of a syntax node's TypeQual that enter identity. Only
    /// const and volatile: restrict, eval and the effects are facts about a
    /// declaration or a use, not about which type it is. `atomic` is refused
    /// (_reject_atomic).
    priv fn _canon_quals(self, t: *Type) -> u8 {
        var q: u8 = 0
        if t->is_const() {
            q = q | QUAL_CONST
        }

        if t->is_volatile() {
            q = q | QUAL_VOLATILE
        }

        return q
    }

    priv fn _resolve_map(self, n: *MapType) {
        var ok_k = self._component_ok(n, n->key)
        var ok_v = self._component_ok(n, n->value)
        if !(ok_k && ok_v) || self._rt_component(n, n->key) || self._rt_component(n, n->value) {
            return
        }

        var args: [*Type]
        args.push(unwrap!(n->key->canonical))
        args.push(unwrap!(n->value->canonical))
        n->canonical = self._lang_record(n, WellKnownType::HashMap, &args)
    }

    priv fn _resolve_tuple(self, n: *TupleType) {
        var elems: [*Type]
        var ok             = true
        for var i: usize = 0; i < n->elements.size(); ++i {
            var *e = n->elements[i]
            if !self._component_ok(n, e) {
                ok = false
                continue
            }

            if self._rt_component(n, e) {
                return
            }

            elems.push(unwrap!(e->canonical))
        }

        if !ok || self._value_list(n, unsafe &elems, TokenKind::OpLParen) {
            return
        }

        // A tuple is its arity's record, `Tuple2<A, B>` (TupleRecords): the
        // one builder every tuple canonical goes through, so this written
        // type and the one a literal takes are one identity.
        var *t? = self.sc->tuple_record(&elems)
        if t == &null {
            // TypeParse caps arity at the written type (S055E) and a
            // one-element tuple cannot be parsed, so the record is missing
            // only when there is no builtin root to home it in; the
            // same failure as any unbound lang item.
            self.sc->diag->report(
                DiagID::R055E,
                n->range.start,
                f"a tuple of {elems.size()} elements has no record; the builtin root is not loaded",
            ).first(n->range)->emit()
            n->poison()
            return
        }

        n->canonical = t
    }

    /// Argument `n`, a tuple or an array of the names `parts`: where they are
    /// values it is their list, as `(1, N)` is, else a type. False for a type;
    /// a mix of the two is reported.
    priv fn _value_list(self, n: *Type, parts: unsafe *[*Type], open: TokenKind) -> bool {
        var values: usize = 0
        for var i: usize = 0; i < parts->size(); ++i {
            if GenericArgs::is_value((*parts)[i]) {
                values += 1
            }
        }

        if values == 0 {
            return false
        }

        if values < parts->size() {
            GenericArgs(self.sc).value_in_type(n)
            n->poison()
            return true
        }

        n->canonical = ConstEval(self.sc).value_node(
            ValueOp::List,
            open,
            &null,
            parts,
            &null,
        )

        return true
    }

    /// `sizeof T` or `alignof T`: the number, or the node the instance or the
    /// backend computes. `sizeof a` of an object is not read here: its type is
    /// known only later, and a runtime array's size is a run-time value.
    priv fn _vx_measure(self, e: *Expr) -> *Type? {
        var size = isa<SizeOfExpr>(e)
        var *t = if (size) => (cast<SizeOfExpr>(e)->type_arg) else => cast<AlignOfExpr>(e)->type_arg
        if is_null_addr(t) {
            return self._vx_fail(e, "this has no type to measure", true)
        }

        var kw = if (size) => ("sizeof") else => "alignof"
        if isa<TypeOfType>(t) {
            return self._vx_fail(
                e,
                f"'{kw}' of an object is not computed here; name its type",
            )
        }

        var *c? = self._vx_type(t)
        if t->is_poisoned() || c == &null {
            return self._vx_fail(
                e,
                "the type measured here does not resolve",
                true,
            )
        }

        if runtime_array_of(c) != &null {
            return self._vx_fail(
                e,
                f"'{kw}' of a runtime-sized array is a run-time value",
            )
        }

        // C++ measures a class only past its body
        var *d? = NameLookup::representative(
            ConstEval(self.sc).tu.record_decl(c),
        )

        if d != &null && self.cur_dc != &null && unwrap!(self.cur_dc)->is_type_scope() {
            for var i: usize = 0; i < self._selfs.size(); ++i {
                if NameLookup::representative(
                    self._self_decl_of(self._selfs[i]),
                ) == d {
                    return self._vx_fail(
                        e,
                        f"'{ConstEval(self.sc).tu.decl_name(d)}' has no size inside its own body",
                        true,
                    )
                }
            }
        }

        var ops: [*Type]
        ops.push(unwrap!(c))
        return ConstEval(self.sc).value_node(
            if (size) => (ValueOp::SizeOf) else => ValueOp::AlignOf,
            TokenKind::TkUnknown,
            &null,
            unsafe &ops,
            &null,
        )
    }

    /// The count of `[v; count]`, a repeated value. False, with the reason
    /// kept (_vx_fail), when it is no constant of at most LIST_MAX.
    priv fn _vx_repeat(self, count: *Expr?, out: *u64) -> bool {
        var n     = ConstEval(self.sc).eval_int(count)
        var mag   = n.mag
        var known = n.ok && !n.overflow && !n.neg
        if !n.ok {
            known = self._counted(self._vx(count), &mag)
        }

        if !known || mag > LIST_MAX {
            self._vx_fail(
                count,
                f"a repeated value here has a constant count, at most {LIST_MAX}",
            )

            return false
        }

        *out = mag
        return true
    }

    /// Value node `v` as the number of elements it counts. False when it is
    /// null, no integer, negative, or the instance's or the backend's to
    /// compute.
    priv fn _counted(self, v: *Type?, out: *u64) -> bool {
        var neg = false
        var why = BuiltValue()
        return self._exact(v, &neg, out, &why) && !neg
    }

    /// Value node `v` as the integer it computes: its sign and magnitude.
    /// False when it is null, no integer, or the instance's or the backend's
    /// to compute; `out` then says where the walk stopped and why.
    priv fn _exact(self, v: *Type?, neg: *bool, mag: *u64, out: *BuiltValue) -> bool {
        if v == &null || !self._vx_counts(unwrap!(v)) {
            out->why = "it is not an integer"
            return false
        }

        var slot = ValueSlot(self.sc)
        var *t?  = dyn_cast_if_present<TypeExpr>(slot.built(unwrap!(v)))
        if t == &null {
            out->at = slot.run_at
            out->why = if (slot.run_why.size() > 0) => (slot.run_why.copy()) else => slot.why.copy()
            return false
        }

        if !t->is_exact() {
            out->why = "it has no value at compile time"
            return false
        }

        *neg = t->vneg
        *mag = t->vmag
        return true
    }

    /// ValueOracle::length, for a walk that is new: the count of a repeat
    /// literal is computed as `[T; e]`'s length is (_resolve_array).
    pub fn length_of(self, e: *Expr, out: *u64) -> bool {
        return self._counted(self._value_expr(e), out)
    }

    /// ValueOracle::integer, for a walk that is new: `e` as the value node
    /// _value_expr gives, run. A callee that is not `eval` is named in `why`.
    pub fn integer_of(self, e: *Expr, neg: *bool, mag: *u64, out: *BuiltValue) -> bool {
        var *v? = self._value_expr(e)
        if v == &null {
            out->at  = if (self._vx_bad != &null) => (self._vx_bad->range) else => e->range
            out->why = self._vx_why.copy()
            return false
        }

        return self._exact(v, neg, mag, out)
    }

    /// ValueOracle::is_length: value nodes are interned, so one expression
    /// is one node.
    pub fn is_length(self, e: *Expr, extent: *Type) -> bool {
        var *v? = self._value_expr(e)
        return v != &null && unwrap!(v) == extent
    }

    /// `[T; N]` has an identity only once N is a known constant. A literal,
    /// or anything ConstEval folds: an `eval` name, arithmetic over those
    /// (Compiler/Spec/Eval.md#what-sema-folds: an extent is type identity, so Sema computes it). A
    /// length that names a generic value parameter, an eval call or an eval
    /// constant that does not fold is C++'s to compute: its canonical is the
    /// interned expression (Compiler/Spec/Eval.md#value-nodes), and EmitPlan defines what it
    /// names ahead of any declaration spelling it (Compiler/Spec/Eval.md#value-nodes). Anything
    /// else is an error here: a `const` name (not eval-able, Compiler/Spec/Eval.md#generic-value-parameters;
    /// fix-it to `eval`), a call of a non-eval fn, or a run-time value. A foreign
    /// header's array is left as it was. `[T;]` (incomplete, C interop)
    /// never has an extent and canonicalizes as extent 0 with the
    /// is_incomplete flag preserved on the SYNTAX node.
    priv fn _resolve_array(self, n: *FixedArrayType) {
        if !self._component_ok(n, n->element) {
            return
        }

        var *elem? = n->element->canonical
        if elem != &null && GenericArgs::is_value(unwrap!(elem)) {
            self._vx_bad = &null
            self._vx_fn  = &null
            var times: u64 = 0
            if !self._vx_repeat(n->size_expr, &times) {
                var ce = ConstEval(self.sc)
                self._report_value(
                    unwrap!(n->size_expr),
                    &ce,
                    Declarations::IntConst{},
                    "a generic value argument",
                )

                n->poison()
                return
            }

            var ops: [*Type]
            for var i: u64 = 0; i < times; ++i {
                ops.push(unwrap!(elem))
            }

            n->canonical = ConstEval(self.sc).value_node(
                ValueOp::List,
                TokenKind::OpLSquare,
                &null,
                unsafe &ops,
                &null,
            )

            return
        }

        if n->is_incomplete {
            // `[T;]` written in a KAIRO file is the Slice lang item. In an
            // FFI-imported header it is C's incomplete array and must stay
            // structural: rewriting it would stop the imported signature
            // matching the header it came from.
            if self.sc->tu != &null && unwrap!(self.sc->tu)->is_foreign {
                n->canonical = self.sc->types->incomplete_array(elem)
                return
            }

            var sargs: [*Type]
            sargs.push(unwrap!(elem))
            n->canonical = self._lang_record(n, WellKnownType::Slice, &sargs)

            return
        }

        var extent: u64 = 0
        var known       = false
        if n->size_expr != &null && isa_and_present<IntegerLiteralExpr>(n->size_expr) {
            var *lit = cast<IntegerLiteralExpr>(unwrap!(n->size_expr))
            // a C macro use goes through ConstEval, which reports it
            if lit->foreign == u32::MAX
                && lit->imm != &null
                && !lit->is_big()
                && !lit->is_negative() {
                extent = lit->get_value_lo()
                known  = true
            }
        }

        if !known && n->size_expr != &null && self.sc->tu != &null && !unwrap!(self.sc->tu)->is_foreign {
            var ce = ConstEval(self.sc)
            var c  = ce.eval_int(n->size_expr)
            if c.ok && !c.overflow && !c.neg && ce.const_decl == &null {
                self._vx_check_folded(&ce)
                if !self._runtime_rows(n, elem) {
                    self._set_extent(n, elem, c.mag)
                }

                return
            }

            if self._waits_on_fold(n, &ce, c) {
                return
            }

            // A `const` with a constant initializer is no compile-time
            // value: where a run-time extent is allowed the array is a
            // runtime array, with the fix-it that makes it a fixed one.
            if c.ok && !c.overflow && !c.neg && ce.const_decl != &null && self._rt_allowed(n) {
                self._const_extent_warning(n, &ce)
                self._runtime_array(n, elem)
                return
            }

            // A value (a `const` read, a negative one) is wrong, not unknown.
            if c.ok || ce.quiet() {
                self._bad_extent(n, &ce, c, "an array length")
                n->poison()
                return
            }

            if self._own_class_constant(n, &ce) {
                n->poison()
                return
            }

            // Not Sema's to compute (Compiler/Spec/Eval.md#value-nodes): a value parameter (`[T;
            // N]`, substituted per instance, Compiler/Spec/Eval.md#generic-value-parameters), an expression over
            // them (`N + 1`), an eval constant that does not fold, an eval
            // call. Its canonical is the interned expression; C++ computes
            // it.
            var *vx? = self._value_expr(n->size_expr)
            if vx != &null && !self._vx_counts(unwrap!(vx)) {
                vx = self._vx_fail(n->size_expr, "a length is an integer")
            }

            if vx == &null
                && !self._vx_unresolved
                && !self._bad_const_init(&ce)
                && self._rt_allowed(n) {
                self._runtime_array(n, elem)
                return
            }

            if vx == &null {
                self._report_value(
                    unwrap!(n->size_expr),
                    &ce,
                    c,
                    "an array length",
                )

                n->poison()
                return
            }

            // `[i32; three()]` is `[i32; 3]` where the walk computes it
            var slot = ValueSlot(self.sc)
            var *bv? = slot.built(unwrap!(vx))
            if bv == &null {
                var b = self.sc->diag->report(
                    slot.diag(),
                    unwrap!(n->size_expr)->range.start,
                    f"an array length must be computed at compile time; this one is {slot.why}",
                )

                b.first(unwrap!(n->size_expr)->range)
                slot.explain(&b)
                b.emit()
                n->poison()
                return
            }

            var *vt? = dyn_cast_if_present<TypeExpr>(bv)
            if vt != &null && vt->is_exact() {
                // Folded here where ConstEval stops (`/`, `%`): a number.
                if vt->vneg {
                    self.sc->diag->report(
                        DiagID::SC193E,
                        unwrap!(n->size_expr)->range.start,
                        f"an array length must be a non-negative constant that fits 64 bits; this one is -{vt->vmag}, which is negative",
                    ).first(unwrap!(n->size_expr)->range)->emit()
                    n->poison()
                    return
                }

                if !self._runtime_rows(n, elem) {
                    self._set_extent(n, elem, vt->vmag)
                }

                return
            }

            if vx->is_dependent() {
                self._mark_dependent(n)
            }

            n->canonical = self.sc->types->array_of_param(elem, vx)
            return
        }

        if !known {
            self._mark_inst_dependent(n)
            return
        }

        if !self._runtime_rows(n, elem) {
            self._set_extent(n, elem, extent)
        }
    }

    /// `n` is `[elem; extent]` with an extent Sema knows: its canonical, unless
    /// the array is larger than the largest object of the target, which the
    /// backend would refuse with an error that names no Kairo rule.
    priv fn _set_extent(self, n: *FixedArrayType, elem: *Type?, extent: u64) {
        var why = ConstEval(self.sc).tu.array_too_large(elem, extent)
        if !why.is_empty() {
            var at = if (n->size_expr != &null) => (unwrap!(n->size_expr)->range) else => n->range
            self.sc->diag->report(DiagID::SC498E, at.start, why).first(at)->emit()
            n->poison()
            return
        }

        n->canonical = self.sc->types->array(elem, extent)
    }

    /// `[[T; n]; 4]`: rows of a run-time length give the array a run-time
    /// size whatever its own length is, so it is a runtime array too, its
    /// length evaluated where the declaration runs. True when `n` became one.
    priv fn _runtime_rows(self, n: *FixedArrayType, elem: *Type?) -> bool {
        if runtime_array_of(elem) == &null || !self._rt_allowed(n) {
            return false
        }

        self._runtime_array(n, elem)
        return true
    }

    /// The array types written where a run-time extent is allowed: the
    /// declared type of a variable that is not `eval` and of a parameter, and the
    /// arrays nested in it as elements (`[[T; n]; m]`). Anywhere else a
    /// run-time extent stays SC192E.
    priv var _rt_ok: [*Type]

    /// Marks `t` and its element arrays; the mark is handed to _rt_pop.
    /// Arrays behind a pointer, in a nullable, a tuple or a container are
    /// marked too, so they resolve as runtime arrays and the enclosing
    /// type rejects them with its own error (_rt_component) instead of
    /// the extent's SC192E.
    priv fn _rt_push(self, t: *Type?) -> usize {
        var mark = self._rt_ok.size()
        self._rt_mark(t)
        return mark
    }

    priv fn _rt_mark(self, t: *Type?) {
        if t == &null || is_null_addr(t) {
            return
        }

        match t->kind {
            case TypeKind::FixedArrayType {
                var *a = cast<FixedArrayType>(unwrap!(t))
                if !a->is_incomplete {
                    self._rt_ok.push(unwrap!(t))
                    self._rt_mark(a->element)
                }
            } case TypeKind::PointerType {
                self._rt_mark(cast<PointerType>(unwrap!(t))->pointee)
            } case TypeKind::NullableType {
                self._rt_mark(cast<NullableType>(unwrap!(t))->inner)
            } case TypeKind::VectorType {
                self._rt_mark(cast<VectorType>(unwrap!(t))->element)
            } case TypeKind::SetType {
                self._rt_mark(cast<SetType>(unwrap!(t))->element)
            } case TypeKind::MapType {
                self._rt_mark(cast<MapType>(unwrap!(t))->key)
                self._rt_mark(cast<MapType>(unwrap!(t))->value)
            } case TypeKind::TupleType {
                var *tt = cast<TupleType>(unwrap!(t))
                for var i: usize = 0; i < tt->elements.size(); ++i {
                    self._rt_mark(tt->elements[i])
                }
            } default {
                0
            }
        }
    }

    /// `e`, a component of `n`, is a runtime array, which `n` cannot hold:
    /// a pointer has no length to carry (the fix-it takes a slice), and a
    /// nullable, tuple or container holds values, which a runtime array is
    /// not. Reported once, at the array; true when `n` was poisoned.
    priv fn _rt_component(self, n: *Type, e: *Type?) -> bool {
        var *a? = runtime_array_of(e)
        if a == &null {
            return false
        }

        var arr = self.sc->ctx->sm->get_text(unwrap!(e)->range)
        if isa<PointerType>(n) {
            // the written array's element: the canonical one has no source text
            var view = ""
            var *wa? = dyn_cast<FixedArrayType>(unwrap!(e))
            if wa != &null && wa->element->range.is_valid() {
                view = f"[{self.sc->ctx->sm->get_text(wa->element->range)};]"
            }

            report_runtime_array_pointer(
                self.sc,
                n->range,
                view,
                f"view '{arr}' through a slice",
            )
        } else {
            self.sc->diag->report(
                DiagID::SC416E,
                unwrap!(e)->range.start,
                f"'{arr}' is a runtime-sized array, which is not a value; it cannot be held in '{self.sc->ctx->sm->get_text(n->range)}'",
            ).first(unwrap!(e)->range)->emit()
        }

        n->poison()
        return true
    }

    priv fn _rt_pop(self, mark: usize) {
        while self._rt_ok.size() > mark {
            self._rt_ok.pop()
        }
    }

    priv fn _rt_allowed(self, n: *Type) -> bool {
        for var i: usize = 0; i < self._rt_ok.size(); ++i {
            if self._rt_ok[i] == n {
                return true
            }
        }

        return false
    }

    /// `e` is a cast to a type that does not resolve (reported there).
    priv fn _bad_cast(self, e: *Expr?) -> bool {
        var *x? = strip_parens(e)
        if x == &null || !isa<TypeCastExpr>(x) {
            return false
        }

        var *c = cast<TypeCastExpr>(unwrap!(x))
        return !is_null_addr(c->target) && c->target->is_poisoned()
    }

    /// The length reads a constant whose initializer is a cast to a type
    /// that does not resolve: that is reported, and the length stays an
    /// error rather than a run-time value.
    priv fn _bad_const_init(self, ce: *ConstEval) -> bool {
        var *vd? = dyn_cast_if_present<Declarations::VariableDecl>(ce->bad_decl)
        if vd == &null {
            return false
        }

        return self._bad_cast(unwrap!(vd)->init)
    }

    /// `n` is a runtime array: one canonical per element type, the length
    /// evaluated from n's size_expr where the declaration runs.
    priv fn _runtime_array(self, n: *FixedArrayType, elem: *Type?) {
        n->runtime_extent = true
        n->canonical      = self.sc->types->runtime_array(elem)
        self._field_extent(n)
    }

    /// `[i32; C]` with `C` a `const`: legal, a runtime array, which is
    /// rarely what was meant, so it is said, with the fix-it to `eval`.
    priv fn _const_extent_warning(self, n: *FixedArrayType, ce: *ConstEval) {
        var *vd? = ce->const_decl
        var nm   = self.sc->ctx->get_spelling(unwrap!(vd)->name)
        var at = if (ce->const_at != &null) => (unwrap!(ce->const_at)->range) else => unwrap!(n->size_expr)->range
        var arr = self.sc->ctx->sm->get_text(n->range)
        var b = self.sc->diag->report(
            DiagID::SC406W,
            at.start,
            f"'{nm}' is 'const', so '{arr}' is a runtime-sized array; write 'eval' for a fixed array",
        )

        b.first(at)
        b.note(
            DiagCode(DiagID::SC406N),
            unwrap!(vd)->name.range.start,
            f"'{nm}' is declared 'const' here",
        )->child_first(vd->name.range)
        var kw = unwrap!(vd)->storage_kw
        if kw.is_valid()
            && unwrap!(vd)->storage == Declarations::StorageClass::Const
            && !unwrap!(vd)->const_binding
            && !self._foreign(vd) {
            b.fix(kw, "eval", f"declare '{nm}' as 'eval'")
        }

        b.emit()
    }

    /// `[i32; K]` as a field of K's own class, where K's value does not fold
    /// and C++ must compute it (Compiler/Spec/Eval.md#eval-bindings): inside its class body K is
    /// declared but the class is incomplete, so it is no constant expression
    /// there, in any C++ version. Reported (SC116E) with a fix-it hoisting K
    /// to module scope. One that folds is spelled as its value and is fine;
    /// a method body is a complete-class context and is fine too.
    priv fn _own_class_constant(self, n: *FixedArrayType, ce: *ConstEval) -> bool {
        if self._cur_field == &null || ce->bad_decl == &null {
            return false
        }

        var *k? = dyn_cast_if_present<Declarations::FieldDecl>(ce->bad_decl)
        if k == &null || !k->is_eval() {
            return false
        }

        if k->semantic_dc != self._cur_field->semantic_dc {
            return false
        }

        var *dc?    = k->semantic_dc
        var *owner? = if (dc != &null) => (dc->owner_decl()) else => &null
        var kn      = self.sc->ctx->get_spelling(k->name)
        var on      = if (owner == &null) => ("its class") else => f"'{ce->tu.decl_name(owner)}'"
        var b = self.sc->diag->report(
            DiagID::SC116E,
            unwrap!(n->size_expr)->range.start,
            f"an array length computed by C++ from '{kn}', an 'eval' constant of the field's own class, is not supported: {on} is incomplete inside its own body",
        )

        b.first(unwrap!(n->size_expr)->range)
        b.note(
            DiagCode(DiagID::SC193N),
            k->name.range.start,
            f"'{kn}' is declared here; its value is computed by C++, which reads it only once the class is complete",
        )->child_first(k->name.range)
        if owner != &null && k->type_ != &null && k->init != &null && !self._foreign(k) {
            var *sm = self.sc->ctx->sm
            var hoist = f"eval {kn}: {sm->get_text(unwrap!(k->type_)->range)} = {sm->get_text(unwrap!(k->init)->range)}\n"
            b.insert(
                self._with_vis(owner),
                hoist,
                f"move '{kn}' to module scope, where it is complete before the class",
            )

            b.remove(
                SourceRange::from_bounds(self._with_vis(k), k->range.end),
                f"and remove it from the class",
            )
        }

        b.emit()
        return true
    }

    /// Where `d` starts, its visibility keyword included when one is
    /// written right before it: a declaration's range starts after `pub`,
    /// and a fix-it that moves the declaration must take the keyword along.
    /// A keyword that is not adjacent is a group's (`pub { ... }` records
    /// its keyword on every member) and stays where it is.
    priv fn _with_vis(self, d: *Decl) -> SourceLocation {
        var at = d->range.start
        var vr = d->visibility_range()
        if !vr.is_valid() || !(vr.end.advance(1) == at) {
            return at
        }

        return vr.start
    }

    /// A generic VALUE argument written as a name or a `::` path
    /// (`Ring<CAP>`, `Arr<Grid::W>`, `Arr<Box<i16>::K>`, `define<FlagKind::
    /// Bool>()`) parses as a type, and `d`, what `seg` names last, may be a
    /// value (Compiler/Spec/Eval.md#generic-value-parameters): an `eval`
    /// variable or field, or a plain enum's variant, is read as the same
    /// path reads in an expression (_vx_name; `recv` is the type the path
    /// names `d` through, so `Box<i16>::K` keeps its instance, as
    /// _vx_qualifier keeps it for `[i32; Box<i16>::K]`). Any other variable
    /// is reported as not eval-able. True when `ct` is settled (a value, or
    /// reported and poisoned); false when `d` is no value, so the caller
    /// goes on and reports it as no type.
    priv fn _value_arg_decl(self,
                            ct:   *ChainType,
                            seg:  *ChainType::ChainSegment,
                            d:    *Decl?,
                            recv: *Type?) -> bool {
        var variant = isa_and_present<Declarations::EnumVariantDecl>(d)
        if !variant
            && !isa_and_present<Declarations::VariableDecl>(d)
            && !isa_and_present<Declarations::FieldDecl>(d) {
            return false
        }

        var *at = seg->name
        var ce  = ConstEval(self.sc)
        var c   = Declarations::IntConst{}
        // a variant stays its name (C++ reads the enumerator), never its number
        if !variant {
            c = ce.eval_decl(at, d)
            if c.ok && !c.overflow && ce.const_decl == &null {
                seg->resolved_decl = d
                ct->canonical      = self.sc->types->value_arg(c.neg, c.mag)
                return true
            }
        }

        // An eval constant C++ computes (one that calls an eval fn, reads
        // the instance's parameters, or is an eval class's object,
        // Compiler/Spec/Eval.md#value-nodes): its value node.
        if variant || !c.ok && !ce.quiet() {
            self._vx_bad = &null
            self._vx_fn  = &null
            var *vx? = self._vx_name(at, d, self._vx_declarer(d, recv))

            if vx != &null {
                seg->resolved_decl = d
                ct->canonical      = vx
                return true
            }
        }

        if variant {
            self._report_value(at, &ce, c, "a generic value argument")
        } else {
            self._bad_value(at, &ce, c, "a generic value argument")
        }

        ct->poison()
        return true
    }

    /// A generic VALUE argument (`4` of `Buf<4>`, `N` of `Buf<N>` written as
    /// an expression): folded like an array length (Compiler/Spec/Eval.md#what-sema-folds: an
    /// instance's identity), to a canonical value_arg. One that stops at a
    /// value parameter is that parameter; anything else is reported as an
    /// array length is.
    priv fn _resolve_value_arg(self, n: *TypeExpr) {
        if n->is_value {
            return
        }

        if n->expr == &null || self.sc->tu == &null || unwrap!(self.sc->tu)->is_foreign {
            self._mark_inst_dependent(n)
            return
        }

        var ce = ConstEval(self.sc)
        var c  = ce.eval_int(n->expr)
        if c.ok && !c.overflow && ce.const_decl == &null {
            self._vx_check_folded(&ce)
            n->canonical = self.sc->types->value_arg(c.neg, c.mag)
            return
        }

        if self._waits_on_fold(n, &ce, c) {
            return
        }

        if c.ok || ce.quiet() {
            self._bad_value(unwrap!(n->expr), &ce, c, "a generic value argument")
            n->poison()
            return
        }

        // As an array length (_resolve_array): a value parameter, an
        // expression over them, an eval constant or call C++ computes; the
        // instance's identity is the interned expression (Compiler/Spec/Eval.md#value-nodes).
        var *vx? = self._value_expr(n->expr)
        if vx == &null {
            self._report_value(
                unwrap!(n->expr),
                &ce,
                c,
                "a generic value argument",
            )

            n->poison()
            return
        }

        if vx->is_dependent() {
            self._mark_dependent(n)
        }

        n->canonical = vx
    }

    /// # Computed values (Compiler/Spec/Eval.md#value-nodes)

    /// Why _value_expr failed: the sub-expression and a phrase, and a
    /// callee that is not `eval` (a fix-it target).
    priv var _vx_bad: *Expr?                       = null
    priv var _vx_why: string
    priv var _vx_fn:  *Declarations::FunctionDecl? = null

    /// Set with _vx_bad when the operand at fault does not resolve: such an
    /// extent stays an error rather than becoming a run-time one.
    priv var _vx_unresolved: bool = false

    prot fn _vx_fail(self, e: *Expr?, const why: string, unresolved: bool = false) -> *Type? {
        if self._vx_bad == &null {
            self._vx_bad        = e
            self._vx_why        = why.copy()
            self._vx_unresolved = unresolved
        }

        if self._running {
            self._run_fail(
                if (e != &null) => (e->range) else => SourceRange::invalid(),
                why,
            )
        }

        return &null
    }

    /// The canonical value node of `e0`, an array length or generic value
    /// argument ConstEval could not fold: literals, value parameters, eval
    /// constants (folded when their initializer folds), the binding of an
    /// enclosing `eval for`, calls of eval fns, the builtin integer
    /// operators and `as` to an integer type, over those. Null when `e0`
    /// is none of that (_vx_bad says where). Every operand is interned, so
    /// the node's identity is the expression's structure.
    priv fn _value_expr(self, e0: *Expr?) -> *Type? {
        self._vx_bad        = &null
        self._vx_why        = ""
        self._vx_unresolved = false
        self._vx_fn         = &null
        self._vx_in_call    = 0

        // an argument of a type a run body names is a value of its own, and
        // the scope it is written in is already entered
        var running = self._running
        var *home?  = self._vx_home
        self._running = false
        self._vx_home = &null
        var *v? = self._vx(e0)
        self._running = running
        self._vx_home = home
        return v
    }

    /// `e0` as a value node; inside a body that is run (_running), its value
    /// there, where `want` is expected.
    prot fn _vx(self, e0: *Expr?, want: *Type? = null) -> *Type? {
        return if (self._running) => (self._run_expr(e0, want)) else => self._vx_node(e0)
    }

    prot fn _vx_node(self, e0: *Expr?) -> *Type? {
        if e0 == &null || e0->is_poisoned() {
            return self._vx_fail(e0, "it does not resolve", true)
        }

        var *e? = strip_parens(e0)

        if e == &null || e->is_poisoned() {
            return self._vx_fail(e0, "it does not resolve", true)
        }

        var ce = ConstEval(self.sc)

        if isa<IntegerLiteralExpr>(e) {
            var c = ce.eval_int(e)
            if !c.ok || c.overflow {
                return self._vx_fail(e, "this literal does not fit 64 bits")
            }

            return self.sc->types->value_arg(c.neg, c.mag)
        }

        if isa<BooleanLiteralExpr>(e) {
            return ce.scalar_node(
                BuiltinKind::Bool,
                if (cast<BooleanLiteralExpr>(e)->value) => (1 as u64) else => (0 as u64),
            )
        }

        if isa<CharacterLiteralExpr>(e) {
            var cp: u64 = 0
            if !self._vx_char(cast<CharacterLiteralExpr>(e), &cp) {
                return self._vx_fail(e, "this literal does not decode")
            }

            return ce.scalar_node(BuiltinKind::Char, cp)
        }

        if isa<FloatingLiteralExpr>(e) {
            return self._vx_float(cast<FloatingLiteralExpr>(e))
        }

        // A string literal (Compiler/Spec/Eval.md#eval-classes, §11, USER): `Widget<Config(4,
        // "small")>`. Its node is its decoded bytes, so equal literals are
        // one value; C++ gets the string built over `__kairo_estr<...>`
        // (Speller::value). Only as an argument: a string is no length.
        if isa<StringLiteralExpr>(e) {
            var *sl = cast<StringLiteralExpr>(e)
            if self._vx_in_call == 0 && !self._running {
                return self._vx_fail(
                    e,
                    "a string is computed at compile time here only as an argument of an 'eval' call",
                )
            }

            if sl->imm == &null || sl->is_format() {
                return self._vx_fail(
                    e,
                    "an f-string is not computed at compile time",
                )
            }

            if sl->is_bytes() {
                return self._vx_fail(
                    e,
                    "a byte string is not computed at compile time yet",
                )
            }

            var *st? = ce.tu.string_type()
            if st == &null {
                return self._vx_fail(e, "the string lang item is not declared")
            }

            var bytes: [u8]
            if !self._vx_string_bytes(sl, &bytes) {
                return self._vx_fail(e, "this literal does not decode")
            }

            return self.sc->types->value_bytes(ValueOp::Str, bytes, st)
        }

        if isa<NamedIdentExpr>(e) {
            return self._vx_name(e, cast<NamedIdentExpr>(e)->resolved_decl)
        }

        if isa<ChainExpr>(e) {
            var *ch   = cast<ChainExpr>(e)
            var *obj? = self._vx_member(ch)
            if obj != &null {
                return obj
            }

            if !isa_and_present<NamedIdentExpr>(strip_parens(ch->base)) {
                return self._vx_fail(e, "this is not computed at compile time")
            }

            var d: *Decl? = null
            if ch->steps.size() > 0 {
                d = ch->steps.get(ch->steps.size() - 1)->resolved_decl
            }

            if d == &null {
                d = self._path_decl(ch)
            }

            // `Box<i64>::K`: as for a call, the record it is named through
            // keeps the path's arguments; the decl alone is the pattern's.
            var qbad   = false
            var *qual? = self._vx_qualifier(e, d, &qbad)
            if qbad {
                return self._vx_fail(
                    e,
                    "a generic argument of this name's path does not resolve",
                    true,
                )
            }

            return self._vx_name(e, d, qual)
        }

        if isa<SubscriptExpr>(e) {
            var *s = cast<SubscriptExpr>(e)
            if s->resolved_op != &null {
                return self._vx_fail(e, "a user operator is not computed here")
            }

            var *o? = self._vx(s->base)
            if o == &null {
                return &null
            }

            var *i? = self._vx(s->index)
            if i == &null {
                return &null
            }

            var slot = ValueSlot(self.sc)
            var *x?  = slot.element(unwrap!(o), unwrap!(i))
            return if (x != &null) => (x) else => self._vx_fail(e, f"this is {slot.why}")
        }

        if isa<SizeOfExpr>(e) || isa<AlignOfExpr>(e) {
            return self._vx_measure(unwrap!(e))
        }

        // `[1.0, 2.0]`, `[0; 4]` and `(1, true)`, as written and as another
        // module's lowered constant. Nothing types them here: the parameter
        // or constant they fill does (ValueSlot).
        var items      = create_empty_frozen_list<*Expr>()
        var times: u64 = 1
        var open       = TokenKind::OpLSquare
        if self._vx_items(unwrap!(e), &items, &times, &open) {
            if times == u64::MAX {
                return &null
            }

            var ops: [*Type]
            for var i: usize = 0; i < items.size(); ++i {
                var *x? = self._vx(items[i])
                if x == &null {
                    return &null
                }

                for var k: u64 = 0; k < times; ++k {
                    ops.push(x)
                }
            }

            return ce.value_node(ValueOp::List, open, &null, unsafe &ops, &null)
        }

        if isa<NamedInitializerExpr>(e) {
            return self._vx_struct(cast<NamedInitializerExpr>(e))
        }

        if isa<UnaryOperatorExpr>(e) {
            var *u = cast<UnaryOperatorExpr>(e)
            var k  = TypeResolution::_vx_op(u->op_token.kind)

            if !u->is_prefix()
                || u->resolved_op != &null
                || k != TokenKind::OpMinus
                    && k != TokenKind::OpPlus
                    && k != TokenKind::OpTilde
                    && k != TokenKind::OpExclaim {
                return self._vx_fail(
                    e,
                    f"'{self.sc->ctx->get_spelling(u->op_token)}' is not computed at compile time here",
                )
            }

            var *x? = self._vx(u->operand)
            if x == &null {
                return &null
            }

            if k == TokenKind::OpPlus {
                return x
            }

            if k == TokenKind::OpExclaim {
                var slot = ValueSlot(self.sc)
                x = slot.typed(unwrap!(x), unwrap!(ce.tu.builtin(BuiltinKind::Bool)))
                if x == &null {
                    return self._vx_fail(e, f"the operand is {slot.why}")
                }
            }

            var ops: [*Type]
            ops.push(x)
            return self._vx_arith(e, ValueOp::Unary, k, unsafe &ops)
        }

        if isa<BinaryOperatorExpr>(e) {
            var *b    = cast<BinaryOperatorExpr>(e)
            var k     = TypeResolution::_vx_op(b->op_token.kind)
            var truth = ValueSlot::gives_bool(k)
            if b->resolved_op != &null || !TypeResolution::_vx_folds(k) {
                return self._vx_fail(
                    e,
                    f"'{self.sc->ctx->get_spelling(b->op_token)}' is not computed at compile time here",
                )
            }

            var *l? = self._vx(b->lhs)
            if l == &null {
                return &null
            }

            var *r? = self._vx(b->rhs)
            if r == &null {
                return &null
            }

            var ops: [*Type]
            ops.push(l)
            ops.push(r)
            if truth {
                var slot = ValueSlot(self.sc)
                var ok   = true
                if k == TokenKind::OpAmpAmp || k == TokenKind::OpPipePipe {
                    var *bt = unwrap!(ce.tu.builtin(BuiltinKind::Bool))
                    ok = slot.typed(ops[0], bt) != &null && slot.typed(ops[1], bt) != &null
                } else {
                    ok = slot.pair(&ops[0], &ops[1])
                }

                if !ok {
                    return self._vx_fail(e, f"an operand is {slot.why}")
                }
            }

            return self._vx_arith(e, ValueOp::Binary, k, unsafe &ops)
        }

        if isa<TypeCastExpr>(e) {
            var *c        = cast<TypeCastExpr>(e)
            var t: *Type? = null
            if !is_null_addr(c->target) {
                t = self._vx_type(c->target)
            }

            var *ut? = if (t != &null) => (canon_unqual(t)) else => &null
            var slot = ValueSlot(self.sc)
            if c->resolved_op != &null || !slot.scalar_type(ut) || ce.tu.is_bool(ut) {
                return self._vx_fail(
                    e,
                    "only a cast to an integer, `byte` or a float type is computed at compile time here",
                    self._bad_cast(e),
                )
            }

            var *x? = self._vx(c->operand)
            if x == &null {
                return &null
            }

            var ops: [*Type]
            ops.push(slot.operand(unwrap!(x), if (ce.tu.is_float(ut)) => (ut) else => &null))
            return ce.value_node(
                ValueOp::Cast,
                TokenKind::TkUnknown,
                &null,
                unsafe &ops,
                ut,
            )
        }

        if isa<CallExpr>(e) {
            var *call = cast<CallExpr>(e)
            // `__builtin_simd_lane_count<V>`: N for a lane type, the
            // instance's N for a type parameter.
            if lane_query_kind(call) == LaneFormKind::LaneCount {
                var lq   = lane_query_of(call)
                var *lv? = as_lane(lq.t)
                if lq.t != &null && lane_dependent(lq.t) {
                    var lops: [*Type]
                    lops.push(unwrap!(lq.t))
                    return ce.value_node(
                        ValueOp::LaneCount,
                        TokenKind::TkUnknown,
                        &null,
                        unsafe &lops,
                        &null,
                    )
                }

                if lv == &null || call->args.size() != 0 {
                    return self._vx_fail(
                        e,
                        "'__builtin_simd_lane_count' needs a lane vector or mask type here",
                    )
                }

                return self.sc->types->value_arg(false, lv->lanes as u64)
            }

            // An eval class's constructor (`Widget<Config(4)>`, Compiler/Spec/Eval.md#eval-classes):
            // the node names the class, as C++ spells the call.
            var *rec? = self._vx_record_callee(call)
            if rec != &null {
                var bad    = false
                var *inst? = self._vx_made(call, rec, &bad)
                if bad {
                    return self._vx_fail(
                        e,
                        "a generic argument of this class does not resolve",
                        true,
                    )
                }

                var c              = RunCall()
                var cargs: [*Type]
                self._vx_choose(call, rec, inst, &c)
                if !self._vx_args(call, &c, &cargs) {
                    return &null
                }

                return ce.value_node(
                    ValueOp::Call,
                    TokenKind::TkUnknown,
                    rec,
                    unsafe &cargs,
                    inst,
                )
            }

            var *f? = self._vx_callee(call)
            if f == &null {
                return self._vx_fail(
                    e,
                    "the function this calls is not known here",
                )
            }

            // An initializer read through its eval binding (_vx_name) may be
            // LOWERED already, when it is another module's: a string literal
            // is then its `string(bytes, len, cp)` construction, and an eval
            // class's construction names the constructor. Both are the nodes
            // the written forms give, or identity would differ by module.
            var *ls? = self._vx_lowered_string(call, f)
            if ls != &null {
                return ls
            }

            var *own? = self._vx_ctor_owner(f)
            if own != &null {
                // The instance it constructs, as the written form carries it.
                var *orec? = dyn_cast_if_present<RecordType>(canon_unqual(
                    if (call->type_ != &null) => (unwrap!(call->type_)->canonical) else => &null,
                ))

                var oinst: *Type? = null
                if orec != &null && orec->args.size() > 0 {
                    oinst = orec
                }

                var c              = RunCall()
                var oargs: [*Type]
                self._vx_choose(call, own, oinst, &c)
                if !self._vx_args(call, &c, &oargs) {
                    return &null
                }

                return ce.value_node(
                    ValueOp::Call,
                    TokenKind::TkUnknown,
                    own,
                    unsafe &oargs,
                    oinst,
                )
            }

            if !f->has_eval_body() {
                self._vx_fn = f
                return self._vx_fail(
                    e,
                    f"'{self.sc->ctx->get_spelling(f->name)}' is not an 'eval' function",
                )
            }

            // The explicit generic arguments lead the operands: dropped,
            // `sz<i32>()` reaches the backend as `sz()`, which cannot deduce.
            var args: [*Type]
            if !self._vx_explicit(call->callee, &args) {
                return self._vx_fail(
                    e,
                    "a generic argument of this call does not resolve",
                    true,
                )
            }

            // `Box<i64>::sz()`: the record it is named through carries the
            // arguments written on the path; dropped, it reaches the backend
            // as `Box::sz()`, a class template with no arguments.
            var qbad   = false
            var *qual? = self._vx_qualifier(call->callee, f, &qbad)
            if qbad {
                return self._vx_fail(
                    e,
                    "a generic argument of this call's path does not resolve",
                    true,
                )
            }

            var c = RunCall()
            c.inst = qual
            for var i: usize = 0; i < args.size(); ++i {
                c.own.push(args[i])
            }

            // what the call's arguments deduce is written out too
            self._vx_bind(call, f, &c)
            for var i = args.size(); i < c.own.size(); ++i {
                args.push(c.own[i])
            }

            var nexp = args.size() as u64
            if !self._vx_args(call, &c, &args) {
                return &null
            }

            return ce.value_node(
                ValueOp::Call,
                TokenKind::TkUnknown,
                f,
                unsafe &args,
                qual,
                nexp,
            )
        }

        return self._vx_fail(e, "this is not computed at compile time")
    }

    /// The elements of list or tuple literal `e`, how often each is repeated,
    /// and the bracket it opens with. False for any other expression; `times`
    /// is u64::MAX, reported, for a count that is no constant here.
    prot fn _vx_items(self,
                      e:     *Expr,
                      items: *FrozenList<*Expr>,
                      times: *u64,
                      open:  *TokenKind) -> bool {
        if isa<ListLiteralExpr>(e) {
            var *l = cast<ListLiteralExpr>(e)
            *items = l->elements
            if l->repeat_count != &null && !self._vx_repeat(l->repeat_count, times) {
                *times = u64::MAX
            }

            return true
        }

        if isa<InitListExpr>(e) {
            var *l = cast<InitListExpr>(e)
            *items = l->elements
            *times = if (l->repeat) => (l->repeat_n as u64) else => 1
            return !l->repeat || *times <= LIST_MAX
        }

        if isa<TupleLiteralExpr>(e) {
            *items = cast<TupleLiteralExpr>(e)->elements
            *open  = TokenKind::OpLParen
            return true
        }

        return false
    }

    /// Operator `k` by its symbol, where a word spells it too (`and`).
    prot static fn _vx_op(k: TokenKind) -> TokenKind {
        match k {
            case TokenKind::KwCompl {
                return TokenKind::OpTilde
            } case TokenKind::KwNot {
                return TokenKind::OpExclaim
            } case TokenKind::KwBitor {
                return TokenKind::OpPipe
            } case TokenKind::KwBitand {
                return TokenKind::OpAmp
            } case TokenKind::KwXor {
                return TokenKind::OpCaret
            } case TokenKind::KwAnd {
                return TokenKind::OpAmpAmp
            } case TokenKind::KwOr {
                return TokenKind::OpPipePipe
            } default {
                return k
            }
        }
    }

    /// Binary operator `k` is one a value node has.
    prot static fn _vx_folds(k: TokenKind) -> bool {
        return ValueSlot::gives_bool(k) && k != TokenKind::OpExclaim
            || k == TokenKind::OpPlus
            || k == TokenKind::OpMinus
            || k == TokenKind::OpStar
            || k == TokenKind::OpSlash
            || k == TokenKind::OpPercent
            || k == TokenKind::OpPipe
            || k == TokenKind::OpAmp
            || k == TokenKind::OpCaret
            || k == TokenKind::OpLessLess
            || k == TokenKind::OpGreaterGreater
    }

    /// Operator `k` of `e` over `ops`, computed at the integer type `e` has, as
    /// the run time does.
    priv fn _vx_arith(self, e: *Expr, vk: ValueOp, k: TokenKind, ops: unsafe *[*Type]) -> *Type {
        var t: *Type? = null
        if !ValueSlot::gives_bool(k) && k != TokenKind::OpExclaim {
            t = self._vx_int_type(e)
        }

        return ValueSlot(self.sc).arith(vk, k, ops, t)
    }

    /// ConstEval::int_type of `e0`, and the type of a field of an object or an
    /// element of an array in it (`C.size * 2`), which only the value walk reads.
    priv fn _vx_int_type(self, e0: *Expr?) -> *Type? {
        var ce  = ConstEval(self.sc)
        var *t? = ce.int_type(e0)
        var *e? = strip_parens(e0)
        if t != &null || e == &null {
            return t
        }

        if isa<UnaryOperatorExpr>(e) {
            return self._vx_int_type(cast<UnaryOperatorExpr>(e)->operand)
        }

        if isa<BinaryOperatorExpr>(e) {
            var *b = cast<BinaryOperatorExpr>(e)
            var k  = b->op_token.kind
            t = self._vx_int_type(b->lhs)
            if t != &null || k == TokenKind::OpLessLess || k == TokenKind::OpGreaterGreater {
                return t
            }

            return self._vx_int_type(b->rhs)
        }

        var slot        = ValueSlot(self.sc)
        var f:   *Type? = null
        if isa<ChainExpr>(e) {
            f = self._vx_member(cast<ChainExpr>(e), true)
        } else if isa<SubscriptExpr>(e) {
            // every element has one type, so the index is not read
            f = self._vx(cast<SubscriptExpr>(e)->base)
            if f != &null {
                f = slot.element(unwrap!(f), self.sc->types->value_arg(false, 0), true)
            }
        }

        t = if (f != &null) => (slot.type_of(f)) else => &null
        return if (ce.tu.is_integer(t)) => (t) else => &null
    }

    /// Field `f`'s default as a value, at its type `t`: its initializer,
    /// which a lowered module keeps folded or in a thunk (FieldInit), or else
    /// the default of `t`. Null when it has none (_vx_bad unset), or one that
    /// is not computed at compile time.
    prot fn _vx_default(self, f: *Declarations::FieldDecl, t: *Type?) -> *Type? {
        if f->init != &null {
            var *home? = self._vx_home
            self._vx_home = f
            var *v? = self._vx(f->init, t)
            self._vx_home = home
            return v
        }

        match f->init_fold {
            case Declarations::FieldFold::Int {
                return self.sc->types->value_arg(f->init_neg, f->init_mag)
            } case Declarations::FieldFold::True, Declarations::FieldFold::False {
                return ConstEval(self.sc).scalar_node(
                    BuiltinKind::Bool,
                    if (f->init_fold == Declarations::FieldFold::True) => (1 as u64)
                    else => (0 as u64),
                )
            } case Declarations::FieldFold::Thunk {
                return self._vx_thunk(f->init_thunk, t)
            } case Declarations::FieldFold::Elems {
                var ops: [*Type]
                var *a? = dyn_cast_if_present<FixedArrayType>(canon_unqual(t))
                var el: *Type? = null
                if a != &null {
                    el = a->element
                }

                for var i: usize = 0; i < f->init_elems.size(); ++i {
                    var *x? = self._vx_thunk(f->init_elems[i], el)

                    if x == &null {
                        return &null
                    }

                    ops.push(x)
                }

                return ConstEval(self.sc).value_node(
                    ValueOp::List,
                    TokenKind::OpLSquare,
                    &null,
                    unsafe &ops,
                    &null,
                )
            } default {
                return self._vx_zero(t, 0)
            }
        }
    }

    /// The expression default thunk `d` returns (FieldInit::_thunk) as a value.
    /// Its types are read in the thunk's scope, the one the default is
    /// written in (_vx_type).
    prot fn _vx_thunk(self, d: *Decl?, want: *Type? = null) -> *Type? {
        var *f? = dyn_cast_if_present<Declarations::FunctionDecl>(d)
        var *b? = if (f != &null) => (f->body_block) else => &null
        if b == &null || b->body.size() != 1 || !isa<ReturnStmt>(b->body[0]) {
            return &null
        }

        var *home? = self._vx_home
        self._vx_home = d
        var *v? = self._vx(cast<ReturnStmt>(b->body[0])->value, want)
        self._vx_home = home
        return v
    }

    /// The value a field of type `t` with no initializer has: 0, and for an
    /// array, a tuple or a struct that of each part. Null for a type with no
    /// default (`bool`, an enum, a class).
    prot fn _vx_zero(self, t: *Type?, depth: u32) -> *Type? {
        var *c?  = canon_unqual(t)
        var slot = ValueSlot(self.sc)
        var ce   = ConstEval(self.sc)
        if c == &null || depth > 8 || ce.tu.is_bool(c) {
            return &null
        }

        if slot.scalar_type(c) {
            return self.sc->types->value_arg(false, 0)
        }

        // its constructor with no arguments, where it has one
        var ops: [*Type]
        var *rd?         = ce.tu.record_decl(c)
        if isa_and_present<Declarations::ClassDecl>(rd) || has_eval_ctor(self.sc, rd) {
            var all: [*Declarations::FunctionDecl]
            self._vx_ctors(rd, 0, &all)
            return if (all.size() == 0) => &null
                   else => ce.value_node(
                       ValueOp::Call,
                       TokenKind::TkUnknown,
                       rd,
                       unsafe &ops,
                       c,
                   )
        }

        var *fa? = dyn_cast<FixedArrayType>(c)
        if fa != &null {
            var *x? = self._vx_zero(fa->element, depth + 1)
            if x == &null || !fa->has_number() || fa->size_bits > LIST_MAX {
                return &null
            }

            for var i: u64 = 0; i < fa->size_bits; ++i {
                ops.push(x)
            }

            return ce.value_node(
                ValueOp::List,
                TokenKind::OpLSquare,
                &null,
                unsafe &ops,
                &null,
            )
        }

        self._run_ready(unwrap!(c))
        var fields = slot.fields_of(unwrap!(c))
        var sub    = Substitution(self.sc)
        sub.bind_from_record(c)
        for var i: usize = 0; i < fields.size(); ++i {
            var *ft? = if (fields[i]->type_ != &null) => (unwrap!(fields[i]->type_)->canonical) else => &null
            ft = if (ft != &null) => (sub.substitute(ft)) else => &null
            var *x? = self._vx_default(fields[i], ft)
            x = if (x != &null) => (sub.substitute(x)) else => &null
            var *o? = if (x != &null) => (slot.fit_part(unwrap!(x), ft)) else => &null
            if o == &null {
                return &null
            }

            ops.push(o)
        }

        return if (ops.size() > 0) => (slot.list_of(unsafe &ops, unwrap!(c))) else => &null
    }

    /// `Point { x: 1, y: 2 }`, and a tuple another module lowered: a value for
    /// each field in declaration order, so the order they are written in and
    /// a default written out name the same instance.
    prot fn _vx_struct(self, n: *NamedInitializerExpr) -> *Type? {
        var *t? = self._vx_struct_type(n)
        if t == &null {
            return &null
        }

        self._run_ready(unwrap!(t))
        var slot   = ValueSlot(self.sc)
        var fields = slot.fields_of(unwrap!(t))
        var sub    = Substitution(self.sc)
        sub.bind_from_record(t)

        var types: [*Type?]
        var given: [*Type?]
        for var i: usize = 0; i < fields.size(); ++i {
            var *ft? = if (fields[i]->type_ != &null) => (unwrap!(fields[i]->type_)->canonical) else => &null
            types.push(if (ft != &null) => (sub.substitute(ft)) else => &null)
            given.push(&null)
        }

        // each value in the order it is written in: one may change what the
        // next reads
        for var k: usize = 0; k < n->fields.size(); ++k {
            var nm = self.sc->ctx->get_spelling(n->fields[k].name)
            var at = usize::MAX
            for var i: usize = 0; i < fields.size(); ++i {
                if self.sc->ctx->get_spelling(fields[i]->name) == nm {
                    at = i
                }
            }

            if at == usize::MAX || given[at] != &null {
                return self._vx_fail(
                    n,
                    f"a field is not one of '{ConstEval(self.sc).tu.str(t)}', or is written twice",
                )
            }

            var *x? = self._vx(n->fields[k].value, types[at])
            if x == &null {
                return &null
            }

            given[at] = x
        }

        var ops: [*Type]
        for var i: usize = 0; i < fields.size(); ++i {
            var *f   = fields[i]
            var nm   = self.sc->ctx->get_spelling(f->name)
            var *ft? = types[i]
            var *x?  = given[i]
            if x == &null {
                // the default is written over the struct's own parameters
                x = self._vx_default(f, ft)
                x = if (x != &null) => (sub.substitute(x)) else => &null
                if x == &null {
                    return self._vx_fail(
                        n,
                        f"field '{nm}' has no value here and no default",
                    )
                }
            }

            var *o? = if (self._running) => (self._run_fit(n->range, unwrap!(x), ft))
                      else => slot.fit_part(unwrap!(x), ft)
            if o == &null {
                return self._vx_fail(n, f"field '{nm}' is {slot.why}")
            }

            ops.push(o)
        }

        return slot.list_of(unsafe &ops, unwrap!(t))
    }

    /// The struct type initializer `n` builds; null when it is none, or when
    /// it is a generic struct with no arguments written.
    prot fn _vx_struct_type(self, n: *NamedInitializerExpr) -> *Type? {
        var t:  *Type? = if (n->type_ != &null) => (unwrap!(n->type_)->canonical) else => &null
        var *h?        = strip_parens(n->type_expr)
        if t == &null && h != &null && !n->is_dotted {
            var bad        = false
            var d:  *Decl? = null
            if isa<NamedIdentExpr>(h) {
                d = cast<NamedIdentExpr>(h)->resolved_decl
                t = self._vx_written_record(
                    d,
                    &cast<NamedIdentExpr>(h)->generic_args,
                    unwrap!(h)->range,
                    &bad,
                )
            } else if isa<ChainExpr>(h) {
                var *ch = cast<ChainExpr>(h)
                d = self._path_decl(ch)
                t = self._vx_path_type(ch, ch->steps.size() + 1, false, &bad)
            }

            if bad || d == &null {
                return self._vx_fail(
                    n,
                    "the struct this names does not resolve",
                    true,
                )
            }

            if t == &null {
                t = ValueSlot(self.sc).record_of(d)
            }
        }

        t = canon_unqual(self._run_sub(t))
        if t == &null
            || !isa_and_present<Declarations::StructDecl>(
                ConstEval(self.sc).tu.record_decl(t),
            ) {
            return self._vx_fail(
                n,
                "only a struct whose generic arguments are written is built at compile time here",
            )
        }

        return t
    }

    /// `P.first.x`, `cfg::TABLE.size`, `PAIR.0`, `make().data`: the fields of a
    /// value parameter, of an eval constant or of any other value of a class,
    /// struct or tuple type. Null when `ch` is no such path. `named` as in
    /// ValueSlot::member, for the last one.
    priv fn _vx_member(self, ch: *ChainExpr, named: bool = false) -> *Type? {
        var *b? = strip_parens(ch->base)
        if b == &null {
            return &null
        }

        // the `::` steps before the first field name a constant
        var at: usize = 0
        while at < ch->steps.size()
            && ch->steps.get(at)->access_kind == ChainExpr::AccessKind::ColonColon {
            at += 1
        }

        if at == ch->steps.size() {
            return &null
        }

        for var i: usize = at; i < ch->steps.size(); ++i {
            var *st = ch->steps.get(i)
            if st->access_kind != ChainExpr::AccessKind::Dot
                || st->name == &null && !st->is_tuple_index()
                || st->generic_args.size() > 0 {
                return &null
            }
        }

        var o: *Type? = null
        if isa<NamedIdentExpr>(b) {
            var *d? = if (at == 0) => (cast<NamedIdentExpr>(unwrap!(b))->resolved_decl)
                      else => self._path_decl(ch, at)
            if !isa_and_present<Declarations::GenericParamDecl>(d)
                && !isa_and_present<Declarations::VariableDecl>(d) {
                return &null
            }

            o = self._vx_name(unwrap!(b), d)
        } else if at == 0 {
            o = self._vx(b)
        }

        for var i: usize = at; i < ch->steps.size() && o != &null; ++i {
            var *st = ch->steps.get(i)
            var nm = if (st->is_tuple_index()) => (tuple_field_name(st->index as usize))
                     else => self.sc->ctx->get_spelling(unwrap!(st->name)->name)
            o = ValueSlot(self.sc).member(
                unwrap!(o),
                nm,
                named && i + 1 == ch->steps.size(),
            )

            if o == &null {
                var said = if (st->is_tuple_index()) => (f"{st->index}") else => nm
                return self._vx_fail(
                    ch,
                    f"the value before '.{said}' has no such field",
                )
            }
        }

        return o
    }

    /// A name in a computed value.
    /// `qual`: the record a static member is named through
    /// (_vx_qualifier), kept on a node that does not fold.
    prot fn _vx_name(self, e: *Expr, d: *Decl?, qual: *Type? = null) -> *Type? {
        if d == &null {
            return self._vx_fail(e, "this name does not resolve here", true)
        }

        var *gp? = dyn_cast<Declarations::GenericParamDecl>(d)
        if gp != &null {
            if !gp->is_const_param || gp->owner == &null {
                return self._vx_fail(
                    e,
                    f"'{self.sc->ctx->get_spelling(gp->name)}' is a type parameter, not a value",
                )
            }

            return self.sc->types->generic_param(gp->owner, gp->index, false)
        }

        // An `eval for` binding is a constant in each copy (Compiler/Spec/Eval.md#eval-for).
        for var i: usize = 0; i < self._ef_binds.size(); ++i {
            if self._ef_binds[i] == d {
                return self.sc->types->value_expr(
                    ValueOp::Decl,
                    TokenKind::TkUnknown,
                    d,
                    &null,
                    &null,
                )
            }
        }

        // A plain enum's variant (`FlagKind::Bool`): a constant whose
        // value StmtTyping writes later, so it stands as its name, which C++
        // reads as the enumerator. One variant is one node, so two uses name
        // one instance. An ADT variant is no constant.
        var *ev0? = dyn_cast<Declarations::EnumVariantDecl>(d)
        if ev0 != &null {
            var *en? = self._variant_enum(ev0)
            if en == &null || en->is_adt {
                return self._vx_fail(
                    e,
                    f"'{ConstEval(self.sc).tu.decl_name(d)}' is a variant of an enum with payloads, not a constant",
                )
            }

            return self.sc->types->value_expr(
                ValueOp::Decl,
                TokenKind::TkUnknown,
                d,
                &null,
                &null,
            )
        }

        var *vd? = dyn_cast<Declarations::VariableDecl>(d)
        var *fd? = dyn_cast<Declarations::FieldDecl>(d)
        var ev = vd != &null && (vd->is_eval() || vd->ffi_value.ok) || fd != &null && fd->is_eval()
        if !ev {
            return self._vx_fail(
                e,
                f"'{ConstEval(self.sc).tu.decl_name(d)}' is not an 'eval' constant",
            )
        }

        var ce = ConstEval(self.sc)
        var c  = ce.eval_decl(e, d)
        if c.ok && !c.overflow {
            return self.sc->types->value_arg(c.neg, c.mag)
        }

        var *init? = if (vd != &null) => (vd->init) else => &null
        var *ty?   = if (vd != &null) => (vd->type_) else => &null
        if fd != &null {
            init = fd->init
            ty   = fd->type_
        }

        var *seen? = self._vx_through(unwrap!(d), init, ty)
        if seen != &null {
            return seen
        }

        return self.sc->types->value_expr(
            ValueOp::Decl,
            TokenKind::TkUnknown,
            d,
            &null,
            qual,
        )
    }

    /// Bound while _vx_through reads an initializer: how deep, so `eval A =
    /// B` / `eval B = A` stops (the Decl node stands then).
    priv var _vx_through_depth: u32 = 0
    /// The constant or field whose initializer the walk reads: what its types
    /// name is that declaration's scope to say (_vx_type, _run_type).
    prot var _vx_home: *Decl? = null
    /// Inside the arguments of a Call node: where a string is a value.
    priv var _vx_in_call: u32 = 0

    /// The declaration whose scope what the walk reads is written in: that
    /// constant or field, else the running body. Null for the user's own.
    prot fn _vx_scope(self) -> *Decl? {
        if self._vx_home != &null || !self._running || self._run.size() == 0 {
            return self._vx_home
        }

        return self._run[self._run.size() - 1].d
    }

    /// Type `t` written in the value the walk reads, canonical or null: read in
    /// the scope it is written in, never the user's. A name's id is its own
    /// file's, so an imported `sizeof Two` looked up here finds any type, and
    /// its number is wrong.
    priv fn _vx_type(self, t: *Type) -> *Type? {
        if self._running {
            return self._run_type(t)
        }

        if self._vx_home != &null {
            return self._demand(t, false, self._vx_home)
        }

        self.dispatch_type(t)
        return t->canonical
    }

    /// Starts a computed-value walk nested in the running one (an eval
    /// binding's initializer, a callee's generic value argument): the
    /// running walk's failure and call depth are saved and the nested one
    /// starts outside any call. Every _vx_enter is paired with _vx_leave
    /// before the running walk reads that state again, or a nested failure
    /// is reported for the outer expression and a string argument of the
    /// outer call is refused.
    prot fn _vx_enter(self) -> SavedValueWalk {
        var saved = SavedValueWalk()
        saved.bad        = self._vx_bad
        saved.why        = self._vx_why.copy()
        saved.fn_        = self._vx_fn
        saved.in_call    = self._vx_in_call
        saved.unres      = self._vx_unresolved
        saved.running    = self._running
        saved.early      = self._run_early
        self._running    = false
        self._vx_in_call = 0
        return saved
    }

    prot fn _vx_leave(self, saved: *SavedValueWalk) {
        self._vx_in_call    = saved->in_call
        self._vx_bad        = saved->bad
        self._vx_why        = saved->why.copy()
        self._vx_fn         = saved->fn_
        self._vx_unresolved = saved->unres
        self._running       = saved->running
        self._run_early     = saved->early
    }

    /// Eval constant `d` (initializer `init`, declared type `ty`) whose
    /// initializer is a constructor call over literals (`eval SMALL =
    /// Config(4, "small")`) IS that call's value
    /// (Compiler/Spec/Eval.md#eval-classes): `Widget<SMALL>` and
    /// `Widget<Config(4, "small")>` are one type, as they are one C++
    /// specialization (a class-type template argument is its value). So is
    /// one that folds to a bool, a char, a byte, a float or an integer its
    /// type holds, or names an enum variant. Only a closed node (literals, strings, constructor calls
    /// over those) is seen through: a constant computed by an eval fn keeps
    /// its Decl node, whose identity is its name
    /// (Compiler/Spec/Eval.md#value-nodes). Null otherwise.
    priv fn _vx_through(self, d: *Decl, init: *Expr?, ty: *Type?) -> *Type? {
        if init == &null || self._vx_through_depth >= 8 {
            return &null
        }

        // A use above `d` reads it before the walk does: what a type written
        // in it names is its own scope's to say.
        var *want? = self._demand(ty, false, d)
        var own    = !self._foreign(d)
        var scope  = SavedDeclScope()
        if own {
            scope = self._enter_decl_scope(d)
        }

        var saved  = self._vx_enter()
        var *home? = self._vx_home
        self._vx_home = d
        self._vx_through_depth += 1
        var *iv? = self._vx(init)
        self._vx_through_depth -= 1
        self._vx_home = home
        self._vx_leave(&saved)
        if own {
            self._leave_decl_scope(&scope)
        }

        if iv == &null {
            return &null
        }

        iv = ValueSlot(self.sc).operand(unwrap!(iv), want)
        var *v? = dyn_cast<TypeExpr>(iv)
        if v == &null || v->vop == ValueOp::Str {
            return &null
        }

        // One its type cannot hold keeps its name: ConstEval says why.
        if v->is_exact() {
            var ce  = ConstEval(self.sc)
            var *w? = canon_unqual(want)
            var ok = if (w == &null) => (ty == &null)
                     else => ce.tu.is_integer(w) && ce.fits(ce.make(v->vneg, v->vmag), w)
            return if ok => iv else => &null
        }

        // An array is its elements even where an eval fn computes one: the
        // constant's own name is no array record (ValueSlot::fit). An object a
        // constructor built is its fields, which are computed too.
        var elems = v->vop == ValueOp::List && isa_and_present<FixedArrayType>(canon_unqual(v->vty))
        var built = (v->vop == ValueOp::Call || v->vop == ValueOp::List)
            && has_eval_ctor(
                self.sc,
                if (v->vop == ValueOp::Call) => (v->vdecl)
                else => ConstEval(self.sc).tu.record_decl(v->vty),
            )

        if !elems && !built && !self._vx_closed(iv) {
            return &null
        }

        return iv
    }

    /// `v` may be an array length: it is not a bool, a float or a byte.
    priv fn _vx_counts(self, v: *Type) -> bool {
        var *t? = ValueSlot(self.sc).type_of(v)
        return !ValueSlot::untyped_float(v) && (t == &null || ConstEval(self.sc).tu.is_integer(t))
    }

    /// The code point of character literal `n`, into `cp`; false when it
    /// does not decode.
    priv fn _vx_char(self, n: *CharacterLiteralExpr, cp: *u64) -> bool {
        var unsafe *d = unwrap!(n->ctx->get_payload_table(n->token))->get<Immediate::CharData>(
            n->ctx->unwrap_token(n->token).imm,
        )

        if d == &null || !d->body.is_valid() {
            return false
        }

        var view        = self.sc->ctx->sm->get_view(d->body)
        var bytes: [u8]
        if !Immediate::decode_escapes(
            view.data(),
            view.size(),
            false,
            false,
            &bytes,
        )
            || bytes.size() == 0 {
            return false
        }

        var r = decode_utf8_lut(
            unsafe (&bytes[0] as unsafe *const u8),
            bytes.size(),
        )

        *cp = (r.chr as u32) as u64
        return r.ok && (r.len as usize) == bytes.size()
    }

    /// Float literal `n`: at its type when a suffix or a limit (`f32::MAX`)
    /// gives it one, else its text.
    prot fn _vx_float(self, n: *FloatingLiteralExpr) -> *Type? {
        var ce          = ConstEval(self.sc)
        var ty:  *Type? = null
        var text        = ""
        if n->limit != 0 {
            ty = ce.tu.builtin(n->pinned_kind as BuiltinKind)
            text = PrimitiveLimits::float_number(
                n->pinned_kind as BuiltinKind,
                n->limit as PrimLimit,
            )
        } else {
            if n->imm == &null || !n->imm->body.is_valid() {
                return self._vx_fail(n, "this literal has no digits to read")
            }

            var sep = false
            text = n->imm->number_text(self.sc->ctx->sm, &sep)
            if n->has_suffix() {
                ty = ce.tu.builtin(float_suffix_kind(n->get_suffix_text()))
            }
        }

        var *v = ce.float_node(text, &null)
        if ty == &null {
            return v
        }

        var *t? = ce.float_of(v, ty)
        return if (t != &null) => (t)
               else => self._vx_fail(n, "its type does not hold this literal")
    }

    /// The instance of record `rec` that `call` constructs, as far as its
    /// callee writes the arguments. On a path, the class is read through the
    /// instances written before it: `Outer<i32>::Gin<i64>(4)` builds the
    /// Gin<i64> of Outer<i32>, which the pattern's Gin alone does not name.
    /// `bad` when one does not resolve.
    prot fn _vx_made(self, call: *CallExpr, rec: *Decl?, bad: *bool) -> *Type? {
        var *e?  = strip_parens(call->callee)
        var *ch? = dyn_cast_if_present<ChainExpr>(e)
        var *t? = if (ch != &null) => (self._vx_path_type(unwrap!(ch), ch->steps.size() + 1, false, bad, true))
                   else => self._vx_written_record(
                       rec,
                       &cast<NamedIdentExpr>(unwrap!(e))->generic_args,
                       call->callee->range,
                       bad,
                   )

        if *bad {
            return &null
        }

        return self._vx_inferred(call, rec, t, bad)
    }

    /// The constructor of `rec`, read through `inst`, that `call` selects,
    /// to `c`: the one its argument count leaves, or overload resolution's.
    /// None when that is not known here; the run says why.
    priv fn _vx_choose(self, call: *CallExpr, rec: *Decl?, inst: *Type?, c: *RunCall) {
        var all: [*Declarations::FunctionDecl]
        self._vx_ctors(rec, call->args.size(), &all, true)
        var *t? = if (inst != &null) => (inst) else => ValueSlot(self.sc).record_of(rec)
        c->inst = inst
        c->wide = all.size() > 1
        if all.size() == 0 || t == &null && all.size() > 1 {
            return
        }

        var cands: [*Decl]
        for var i: usize = 0; i < all.size(); ++i {
            cands.push(all[i])
        }

        self._vx_select(call, &cands, t, c)
    }

    /// The parameters `call` fills of `f`, its one callee, to `c`.
    priv fn _vx_bind(self, call: *CallExpr, f: *Declarations::FunctionDecl, c: *RunCall) {
        var cands: [*Decl]
        cands.push(f)
        self._vx_select(call, &cands, &null, c)
    }

    priv fn _vx_select(self, call: *CallExpr, cands: *[*Decl], recv: *Type?, c: *RunCall) {
        if self.sc->value_oracle == &null
            && (cands->size() > 1 || self._run_deduces((*cands)[0], c)) {
            return
        }

        if self._run.size() == 0 {
            self._run_types.clear()
        }

        // an argument that names a constant with no written type has the type
        // its initializer gives, which only a run reads
        var running = self._running
        self._running = running || self._run_deduces((*cands)[0], c)
        var held = self._run_hold()
        var ok   = self._run_select(call, 0, cands, recv != &null, recv, c)
        self._run_resume(&held)
        self._running = running
        if !ok {
            c->f = &null
            c->at.clear()
        }
    }

    /// The node of argument `x`, whose operators have a value already: what
    /// it fails on is no failure.
    priv fn _vx_node_of(self, x: *Expr) -> *Type? {
        var saved = self._vx_enter()
        self._vx_in_call = 1
        var *n? = self._vx(x)
        self._vx_leave(&saved)
        return n
    }

    /// Argument `a`, an operator over values, computed as a body computes it
    /// where `want` is the parameter's type: `1 / 2` of an f64 is 0.5, and
    /// `~0` is an i32. Null for any other argument, for one over a generic
    /// parameter, and when it has no value: the node says the rest.
    priv fn _vx_typed(self, a: *Expr?, want: *Type?) -> *Type? {
        var *e? = strip_parens(a)
        if self._run.size() > 0
            || self.sc->value_oracle == &null
            || !isa_and_present<UnaryOperatorExpr>(e)
                && !isa_and_present<BinaryOperatorExpr>(e)
                && !isa_and_present<TypeCastExpr>(e) {
            return &null
        }

        // its own budget, as a value of its own has (ValueBuilding::build)
        self._run_types.clear()
        var *o    = unwrap!(self.sc->value_oracle)
        var steps = o->steps
        o->steps = 0
        var held  = self._run_hold()
        var saved = self._vx_enter()
        self._running = true
        var *v? = self._run_arg(unwrap!(e), want)
        self._vx_leave(&saved)
        self._run_resume(&held)
        o->steps = steps
        return if (v != &null && !v->is_dependent()) => (v) else => &null
    }

    /// The arguments of `call` as value nodes, in the order of `c`'s
    /// parameters, pushed to `out`: each at the type its parameter has, so
    /// `Cfg(1.5)` and `Cfg(1.50)` are one value. With no callee in `c` a float
    /// literal is an f64. False when one is not computed at compile time.
    prot fn _vx_args(self, call: *CallExpr, c: *RunCall, out: *[*Type]) -> bool {
        var slot           = ValueSlot(self.sc)
        var n              = call->args.size()
        var vals: [*Type?]
        for var i: usize = 0; i < n; ++i {
            vals.push(&null)
        }

        for var i: usize = 0; i < n; ++i {
            var known   = c->f != &null && i < c->at.size()
            var at      = if known => (c->at[i]) else => i
            var *want?  = if known => (self._run_param(c, at)) else => &null
            var *named? = named_call_arg_value(call->args[i])
            var *x      = if (named != &null && known) => (unwrap!(named)) else => call->args[i]
            if at >= n || vals[at] != &null {
                self._vx_fail(
                    x,
                    "an argument before this one is left to its default",
                )

                return false
            }

            self._vx_in_call += 1
            var *t? = self._vx_typed(x, want)
            var *a? = if (t != &null) => (self._vx_node_of(x)) else => self._vx(x)
            self._vx_in_call -= 1
            a = if (a != &null) => (slot.argument(unwrap!(a), t, want)) else => t
            if a == &null {
                return false
            }

            // a value of another type is the call's own check's to report; one
            // out of range it would convert
            var *o = slot.operand(unwrap!(a), want)
            if !slot.holds(o, want) && slot.miss == SlotMiss::Range {
                self._vx_fail(x, f"this argument is {slot.why}")
                return false
            }

            // an integer's node does not say its type, which picked this one
            // of several constructors
            var *oe? = dyn_cast<TypeExpr>(o)
            if c->wide
                && known
                && oe != &null
                && oe->is_exact()
                && ConstEval(self.sc).tu.is_integer(want) {
                var ops: [*Type]
                ops.push(o)
                o = self.sc->types->value_expr(
                    ValueOp::Cast,
                    TokenKind::OpLBrace,
                    &null,
                    unsafe &ops,
                    canon_unqual(want),
                )
            }

            vals[at] = o
        }

        for var i: usize = 0; i < n; ++i {
            out->push(unwrap!(vals[i]))
        }

        return true
    }

    /// `t` holds nothing but literals, strings and eval constructor calls.
    priv fn _vx_closed(self, t: *Type) -> bool {
        var *v? = dyn_cast<TypeExpr>(t)
        if v == &null || !v->is_value {
            return false
        }

        if v->is_exact()
            || v->vop == ValueOp::Str
            || v->scalar() != &null
            || v->is_float() && v->vty != &null
            || v->vop == ValueOp::Decl && isa_and_present<Declarations::EnumVariantDecl>(v->vdecl) {
            return true
        }

        if v->vop != ValueOp::Call && v->vop != ValueOp::List {
            return false
        }

        if v->vop == ValueOp::Call
            && !isa_and_present<Declarations::ClassDecl>(v->vdecl)
            && !isa_and_present<Declarations::StructDecl>(v->vdecl) {
            return false
        }

        for var i: usize = 0; i < v->vops.size(); ++i {
            if !self._vx_closed(v->vops[i]) {
                return false
            }
        }

        return true
    }

    /// The decoded bytes of string literal `sl`, every chained part, as
    /// StringLowering would build them (a part with owned text is already
    /// decoded). False when an escape does not decode.
    priv fn _vx_string_bytes(self, sl: *StringLiteralExpr, out: *[u8]) -> bool {
        // The writing file's table: sl->range is the invocation for a
        // literal from a macro body, which may be another file's.
        var *tbl = self.sc->imm_table()
        if !is_null_addr(sl->ctx) {
            tbl = unwrap!(sl->ctx->get_payload_table(sl->token))
        }

        return string_chain_bytes(tbl, self.sc->ctx->sm, sl->imm, out)
    }

    /// `string(bytes, len, cp)`, a string literal StringLowering already
    /// rewrote (another module's initializer, read by _vx_through), as the
    /// Str node of its bytes; null for any other call.
    prot fn _vx_lowered_string(self, call: *CallExpr, f: *Declarations::FunctionDecl) -> *Type? {
        var *sd? = self.sc->well_known->get(WellKnownType::String)
        if sd == &null || call->args.size() != 3 {
            return &null
        }

        var *dc? = f->semantic_dc
        if dc == &null || !dc->is_type_scope() || dc->owner_decl() != sd {
            return &null
        }

        var *a = call->args[0]
        while !is_null_addr(a) && (isa<ParenExpr>(a) || isa<TypeCastExpr>(a)) {
            if isa<ParenExpr>(a) {
                a = cast<ParenExpr>(a)->inner
            } else {
                a = cast<TypeCastExpr>(a)->operand
            }
        }

        if is_null_addr(a) || !isa<StringLiteralExpr>(a) {
            return &null
        }

        var *sl = cast<StringLiteralExpr>(a)
        if sl->imm == &null || !sl->imm->has_owned_text() {
            return &null
        }

        var *st? = ConstEval(self.sc).tu.string_type()
        if st == &null {
            return &null
        }

        var bytes: [u8]
        for var i: usize = 0; i < (sl->imm->owned_len as usize); ++i {
            bytes.push(sl->imm->owned_ptr[i])
        }

        return self.sc->types->value_bytes(ValueOp::Str, bytes, st)
    }

    /// The record `f` constructs, when it is an `eval` constructor (a
    /// lowered construction names it, Compiler/Spec/Eval.md#eval-classes); null otherwise.
    prot fn _vx_ctor_owner(self, f: *Declarations::FunctionDecl) -> *Decl? {
        if !f->is_eval() {
            return &null
        }

        var *dc? = f->semantic_dc
        if dc == &null || !dc->is_type_scope() {
            return &null
        }

        var *owner? = dc->owner_decl()
        if owner == &null
            || (!isa<Declarations::ClassDecl>(owner)) && !isa<Declarations::StructDecl>(owner) {
            return &null
        }

        var tu = ConstEval(self.sc).tu
        if tu.decl_name(f) != tu.decl_name(owner) {
            return &null
        }

        return owner
    }

    /// The function `c` calls, when names alone say: one declaration (a
    /// call's overloads are X's to pick, and a computed value is resolved
    /// before X).
    prot fn _vx_callee(self, c: *CallExpr) -> *Declarations::FunctionDecl? {
        var *d? = callee_decl(
            c,
            FlagSet<CalleeOpt, u8>(CalleeOpt::CandidateCell),
        )

        // A path whose last step is not bound yet: the scopes it names say.
        if d == &null {
            var *ch? = dyn_cast_if_present<ChainExpr>(strip_parens(c->callee))
            if ch != &null {
                d = self._path_decl(ch)
            }
        }

        return dyn_cast_if_present<Declarations::FunctionDecl>(d)
    }

    /// The canonicals of the explicit generic arguments on `callee`'s name
    /// (`sz<i32>()`, `m::sz<4>()`), pushed to `out`. False when one is
    /// named or does not resolve. An argument is resolved in a nested walk
    /// (_vx_enter): a value one that does not fold is a computed value of
    /// its own (`scaled<N + 1>()`).
    prot fn _vx_explicit(self, callee: *Expr?, out: *[*Type]) -> bool {
        var *gargs? = callee_generic_args(callee)
        if gargs == &null {
            return true
        }

        self._vx_resolve_args(unwrap!(gargs))
        return explicit_canon_args(gargs, out)
    }

    /// Resolves the positional arguments of a generic-argument list written
    /// in a computed value, each in a nested walk (_vx_enter): a value one
    /// that does not fold is a computed value of its own.
    priv fn _vx_resolve_args(self, gargs: *FrozenList<ChainType::GenericArg>) {
        // an argument is read in the scope it is written in: read here, a name
        // that scope sees is R021E
        var *home? = self._vx_scope()

        for var i: usize = 0; i < gargs->size(); ++i {
            var *a = gargs->get(i)
            if a->name == &null && !is_null_addr(a->ty) {
                var saved = self._vx_enter()
                if home != &null {
                    self._demand(a->ty, false, home)
                } else {
                    self.resolve(a->ty)
                }

                self._vx_leave(&saved)
            }
        }
    }

    /// The type `d` names with `gargs` written on it in a computed value
    /// (`Cfg<i32>` of `Cfg<i32>(4)`, `Box<i64>` of `Box<i64>::sz()`): a
    /// generic record's instance, or the pattern over dependent arguments
    /// (GenericArgs::written_record); a generic alias's body with the
    /// arguments in, as a type position applies it (`BB<i64>` of
    /// `type <U> BB = Box<U>` is `Box<i64>`). Null with nothing written,
    /// `d` neither, or a list that does not apply to it (reported); `bad`
    /// when an argument does not resolve. `listed`: `d` is a name on a
    /// path, which a type position never reads as a generic record or
    /// alias without its list: nothing written is checked as an empty
    /// list (R032E unless every parameter has a default).
    prot fn _vx_written_record(self,
                               d:      *Decl?,
                               gargs:  *FrozenList<ChainType::GenericArg>,
                               range:  SourceRange,
                               bad:    *bool,
                               listed: bool = false) -> *Type? {
        *bad = false
        if gargs->size() == 0 && !listed {
            return &null
        }

        // Reported here: nothing types a computed value's path after T.
        self._vx_resolve_args(gargs)
        var ga  = GenericArgs(self.sc)
        var dep = false
        var nm = ConstEval(self.sc).tu.decl_name(NameLookup::representative(d))
        var *td? = dyn_cast_if_present<Declarations::TypeAliasDecl>(d)
        if td == &null {
            return ga.written_record(d, nm, gargs, range, &dep, bad)
        }

        if td->is_associated {
            return &null
        }

        var args: [*Type]
        if ga.written_args(d, nm, gargs, range, &args, &dep, bad) == &null {
            return &null
        }

        var *body? = self._expand_alias(unwrap!(td), range)
        return self._apply_alias(unwrap!(td), td->generic_params, args, body)
    }

    /// The record static member `m` is named through, when the path before
    /// it (`path`, a call's callee or a name) names a generic record's
    /// instance (`Box<i64>::sz()`, `m::Box<i64>::K`, an alias of one,
    /// `Box<T>::sz()` in a generic body): GenericArgs::instance_qualifier,
    /// the rule an ordinary call takes. Null for any other member; `bad`
    /// when an argument written on the path does not resolve. The path is
    /// read by _vx_path_type.
    prot fn _vx_qualifier(self, path: *Expr?, m: *Decl?, bad: *bool) -> *Type? {
        *bad = false
        var *ch? = dyn_cast_if_present<ChainExpr>(strip_parens(path))
        if m == &null || ch == &null || ch->steps.size() == 0 {
            return &null
        }

        var n = ch->steps.size()
        if ch->steps.get(n - 1)->access_kind != ChainExpr::AccessKind::ColonColon {
            return &null
        }

        var *recv? = self._vx_path_type(unwrap!(ch), n, true, bad)
        if recv == &null && !*bad {
            recv = self._plain_record(self._path_decl(unwrap!(ch), n - 1))
        }

        return self._vx_declarer(m, recv)
    }

    /// The record a computed value spells static member `m` through when a
    /// path names it through `recv`: an inherited one through the base
    /// instance that declares it, as a call does.
    priv fn _vx_declarer(self, m: *Decl?, recv: *Type?) -> *Type? {
        return GenericArgs::instance_qualifier(
            m,
            Substitution(self.sc).declaring_record(recv, m),
            true,
        )
    }

    /// The type of record `d` when it has no generic parameters; null for
    /// any other declaration.
    priv fn _plain_record(self, d: *Decl?) -> *Type? {
        if !GenericArgs::is_record_decl(NameLookup::representative(d)) {
            return &null
        }

        return ValueSlot(self.sc).record_of(d)
    }

    /// ConstEval::scope_path with the bases of each class on the path
    /// resolved first: a member may be a base's, and this phase resolves
    /// a base only when it is asked for.
    prot fn _path_decl(self, ch: *ChainExpr, count: usize = usize::MAX) -> *Decl? {
        var ce = ConstEval(self.sc)
        for var i: usize = 0; i < ch->steps.size() && i < count; ++i {
            var *d?  = ce.scope_path(ch, i, true)
            var *td? = dyn_cast_if_present<Declarations::TypeAliasDecl>(d)
            if td != &null && !td->is_associated {
                // an alias may follow its use, as a class may
                d = decl_pattern(
                    ce.tu.record_decl(
                        canon_unqual(self._expand_alias(td, ch->range)),
                    ),
                )
            }

            self._ready_bases(d, 0)
        }

        return ce.scope_path(ch, count, true)
    }

    /// Every base class `d` has, resolved. Another file's already are.
    /// Bounded as _in_bases is.
    prot fn _ready_bases(self, d: *Decl?, depth: u32) {
        var *cd? = dyn_cast_if_present<Declarations::ClassDecl>(
            NameLookup::representative(d),
        )

        if cd == &null || depth > 32 || self._foreign(cd) {
            return
        }

        for var i: usize = 0; i < cd->derives_list.size(); ++i {
            var *e = cd->derives_list.get(i)
            if is_null_addr(e) || is_null_addr(e->base) {
                continue
            }

            self._resolve_base(unwrap!(cd), e)
            self._ready_bases(
                self.sc->record_body(e->base->canonical),
                depth + 1,
            )
        }
    }

    /// The paths a folded computed value read with a generic argument list
    /// written on them (ConstEval::listed_paths, `[i32; Plain<i32>::K]`):
    /// the fold takes the pattern's member and drops the list, so each
    /// list is checked as the walk checks it (_vx_qualifier), R032E on a
    /// record that takes none or a wrong count. The value stays the fold's.
    priv fn _vx_check_folded(self, ce: *ConstEval) {
        for var i: usize = 0; i < ce->listed_paths.size(); ++i {
            var *ch = ce->listed_paths[i]
            var *d? = ch->steps.get(ch->steps.size() - 1)->resolved_decl
            if d == &null {
                d = self._path_decl(ch)
            }

            var bad = false
            self._vx_qualifier(ch, d, &bad)
        }
    }

    /// The type the first `names` names of path `ch` name in a computed
    /// value (the head is name 0, step k - 1 is name k; every step `::`),
    /// with the generic arguments written on each. A record nested in a
    /// generic one is read through the instances written on the names
    /// before it, as a type position reads its last segment
    /// (_read_through): `Outer<i32>::Inner` is the Inner of Outer<i32>,
    /// `Outer<i32>::Gin<i64>` the Gin<i64> of Outer<i32>. A generic record
    /// or alias written with no list is R032E on any name before the last,
    /// as in a type position; on the last under `last_listed`, or when a
    /// name before it is a generic record's instance (`Outer<i32>::Gin(4)`,
    /// `Self::Gin(4)` in Outer): a construction's class may be deduced only
    /// where nothing before it carries arguments, the backend cannot deduce
    /// a member template of an instance (GenericArgs::bare_path_listed).
    /// Inside a body of its own, with no instance before it, the name is
    /// the current instance (GenericArgs::own_instance): `Box::sz()` in
    /// Box reads as `Self::sz()`. Null when the names do not say,
    /// `bad` when a written argument does not resolve.
    priv fn _vx_path_type(self,
                          ch:          *ChainExpr,
                          names:       usize,
                          last_listed: bool,
                          bad:         *bool,
                          made:        bool = false) -> *Type? {
        *bad = false
        var through: [*Type]
        var recv:    *Type?  = null
        var d:       *Decl?  = null
        var owner:   *Type?  = null  // what the name before this one names
        var in_inst          = false
        for var k: usize = 0; k < names; ++k {
            var gargs: *FrozenList<ChainType::GenericArg>? = null
            var range                                      = ch->range
            if k == 0 {
                var *id? = dyn_cast_if_present<NamedIdentExpr>(ch->base)
                if id == &null {
                    return &null
                }

                d     = id->resolved_decl
                gargs = &id->generic_args
                range = id->range
            } else {
                var *st = ch->steps.get(k - 1)
                if st->access_kind != ChainExpr::AccessKind::ColonColon {
                    return &null
                }

                d     = self._path_decl(ch, k)
                gargs = &st->generic_args
                range = st->range

                // `N::In::J`, In a member of N's base `P<i32>`: read at it
                var *home? = Substitution(self.sc).declaring_record(owner, d)
                if home != &null && home != canon_unqual(owner) {
                    through.push(unwrap!(home))
                    in_inst = true
                }
            }

            // `made`: the last name is a construction's class, a seed its
            // arguments are inferred into through an instance too
            // (_vx_inferred).
            var seed = made && k + 1 == names && gargs->size() == 0
            var listed = GenericArgs::bare_path_listed(
                k + 1 < names,
                last_listed,
                in_inst && !seed,
            )

            var t: *Type? = null
            var *td? = dyn_cast_if_present<Declarations::TypeAliasDecl>(d)
            var *hd? = if (k == 0) => (dyn_cast_if_present<NamedIdentExpr>(ch->base)) else => &null
            if hd != &null && self.sc->ctx->unwrap_token(hd->name).kind == TokenKind::BiSelf {
                // `Self::sz()`: the enclosing type with its own arguments, as
                // a type position reads `Self`; its decl alone is the
                // generic record with no list.
                t = self._current_self()
            } else if td != &null
                && gargs->size() == 0
                && (td->is_associated || td->generic_params.size() == 0) {
                if !td->is_associated {
                    t = self._expand_alias(unwrap!(td), range)
                }
            } else {
                if listed && !in_inst && gargs->size() == 0 {
                    t = GenericArgs::own_instance(d, self._selfs)
                }

                if t == &null {
                    t = self._vx_written_record(d, unwrap!(gargs), range, bad, listed)
                }
            }

            if *bad {
                return &null
            }

            if k + 1 < names {
                var *rt? = dyn_cast_if_present<RecordType>(canon_unqual(t))
                if rt != &null {
                    through.push(unwrap!(rt))
                    in_inst = in_inst || rt->args.size() > 0 || rt->outer != &null
                }

                owner = if (t != &null) => (t) else => self._plain_record(d)
                continue
            }

            // `Outer<i32>::Inner`: a non-generic record named with no list
            // is the pattern's, read through the instances before it.
            var *rd? = NameLookup::representative(d)
            if t == &null
                && through.size() > 0
                && gargs->size() == 0
                && GenericArgs::is_record_decl(rd)
                && decl_generic_params(rd).size() == 0 {
                var none: [*Type]
                t = self.sc->types->record(rd, unsafe &none)
            }

            if t == &null
                && seed
                && GenericArgs::is_record_decl(rd)
                && decl_generic_params(rd).size() > 0 {
                t = GenericArgs::own_pattern(self.sc, rd)
            }

            // As a type position keeps it: unread when substitution fails.
            recv = t
            if recv != &null && through.size() > 0 {
                var *sub? = self._read_through(through, d, recv, seed)
                if sub != &null {
                    recv = sub
                }
            }
        }

        return recv
    }

    /// The class `c` constructs, when it names a record with an `eval`
    /// constructor taking that many arguments (Compiler/Spec/Eval.md#eval-classes); null otherwise.
    priv fn _vx_record_callee(self, c: *CallExpr) -> *Decl? {
        var *d? = self._vx_record_named(c)

        var all: [*Declarations::FunctionDecl]
        self._vx_ctors(d, c->args.size(), &all)
        return if (all.size() > 0) => (d) else => &null
    }

    /// The class or struct `c`'s callee names, a name or a `::` path
    /// (`Outer<i32>::Gin<i64>(4)`); null when it is something else.
    prot fn _vx_record_named(self, c: *CallExpr) -> *Decl? {
        var *e?        = strip_parens(c->callee)
        var d:  *Decl? = null
        if isa_and_present<NamedIdentExpr>(e) {
            d = cast<NamedIdentExpr>(unwrap!(e))->resolved_decl
        } else if isa_and_present<ChainExpr>(e) {
            d = self._path_decl(cast<ChainExpr>(unwrap!(e)))
        }

        return if (isa_and_present<Declarations::ClassDecl>(d)
                   || isa_and_present<Declarations::StructDecl>(d)) => (d)
               else => &null
    }

    /// The `eval` constructors of class or struct `d` that take `args`
    /// arguments, defaults filling the rest, pushed to `out`; with `any`,
    /// those that are not `eval` too.
    prot fn _vx_ctors(self,
                      d:    *Decl?,
                      args: usize,
                      out:  *[*Declarations::FunctionDecl],
                      any:  bool = false) {
        var ms: unsafe *FrozenList<*Declarations::FunctionDecl> = &null
        if isa_and_present<Declarations::ClassDecl>(d) {
            ms = unsafe &cast<Declarations::ClassDecl>(unwrap!(d))->methods
        } else if isa_and_present<Declarations::StructDecl>(d) {
            ms = unsafe &cast<Declarations::StructDecl>(unwrap!(d))->methods
        } else {
            return
        }

        var ce = ConstEval(self.sc)
        var on = ce.tu.decl_name(d)
        for var i: usize = 0; i < ms->size(); ++i {
            var *m = (*ms)[i]
            if is_null_addr(m) || m->is_operator || !any && !m->is_eval() {
                continue
            }

            if ce.tu.decl_name(m) != on {
                continue
            }

            var n:    usize = 0
            var need: usize = 0
            for var i: usize = 0; i < m->params.size(); ++i {
                var *p = m->params[i]
                if is_null_addr(p) || p->is_self {
                    continue
                }

                n += 1
                if p->default_val == &null && p->default_thunk == &null && !p->has_default {
                    need = n
                }
            }

            if need <= args && args <= n {
                out->push(m)
            }
        }
    }

    /// # Bodies run at compile time (ValueRun.k)

    /// The running bodies, the innermost last, while _vx computes in one
    /// (_running). A constructor in a generic value argument, and what it
    /// calls: an instance is named by the fields they leave.
    prot var _run:     [RunFrame]
    prot var _running: bool       = false

    /// _run_fail's: the first failure, and one that only an instance decides.
    prot var _run_bad:  bool = false
    prot var _run_open: bool = false
    /// The first failure is one for any evaluator (BuiltValue::wrong).
    prot var _run_wrong: bool = false
    /// The failure is a type this phase has not resolved yet.
    prot var _run_early: bool = false
    /// RunFrame::types of an argument that is not in a body.
    prot var _run_types: llvm::DenseMap<u64, unsafe *Type>
    prot var _run_at:  SourceRange = SourceRange::invalid()
    prot var _run_why: string

    /// A jump is on its way to RunFrame::to, down through nested blocks.
    prot var _run_seek: bool = false

    /// Why a computed value has no node: a non-eval callee (with a fix-it),
    /// else ConstEval's reason, else _vx's.
    priv fn _report_value(self,
                          e:          *Expr,
                          ce:         *ConstEval,
                          c:          Declarations::IntConst,
                          const what: string) {
        if self._vx_fn != &null {
            var *f? = self._vx_fn
            var nm  = self.sc->ctx->get_spelling(f->name)
            var at  = if (self._vx_bad != &null) => (self._vx_bad->range) else => e->range
            var b = self.sc->diag->report(
                DiagID::SC192E,
                at.start,
                f"{what} can call only 'eval' functions; '{nm}' is not 'eval'",
            )

            b.first(at)
            b.note(
                DiagCode(DiagID::SC192N),
                f->range.start,
                named_declared_here(nm),
            )->child_first(f->name.range)

            if !self._foreign(f)
                && !f->is_implicit
                && f->body_kind == Declarations::FnBodyKind::Block {
                b.insert(f->range.start, "eval ", f"make '{nm}' an 'eval fn'")
            }

            b.emit()
            return
        }

        // `sizeof Missing`: the type has said so itself
        var *so? = dyn_cast_if_present<SizeOfExpr>(self._vx_bad)
        var *ao? = dyn_cast_if_present<AlignOfExpr>(self._vx_bad)
        if so != &null && !is_null_addr(so->type_arg) && so->type_arg->is_poisoned()
            || ao != &null && !is_null_addr(ao->type_arg) && ao->type_arg->is_poisoned() {
            return
        }

        // a struct, a list, a tuple and a part of one are _vx's alone, and so
        // is the reason
        var *path? = dyn_cast_if_present<ChainExpr>(ce->bad)
        var field = path != &null
            && path->steps.size() > 0
            && path->steps.get(path->steps.size() - 1)->access_kind == ChainExpr::AccessKind::Dot
        if ce->bad != &null
            && !field
            && !isa_and_present<CallExpr>(ce->bad)
            && !isa_and_present<SubscriptExpr>(ce->bad)
            && !isa_and_present<SizeOfExpr>(ce->bad)
            && !isa_and_present<AlignOfExpr>(ce->bad)
            && !isa_and_present<NamedInitializerExpr>(ce->bad)
            && !isa_and_present<ListLiteralExpr>(ce->bad)
            && !isa_and_present<TupleLiteralExpr>(ce->bad) {
            self._bad_value(e, ce, c, what)
            return
        }

        var *at2 = if (self._vx_bad != &null) => (self._vx_bad) else => e
        self.sc->diag->report(
            DiagID::SC192E,
            at2->range.start,
            f"{what} must be computed at compile time: {self._vx_why}",
        ).first(at2->range)->emit()
    }

    /// Why `[T; e]` has no extent, at the part of `e` that is at fault.
    priv fn _bad_extent(self,
                        n:          *FixedArrayType,
                        ce:         *ConstEval,
                        c:          Declarations::IntConst,
                        const what: string) {
        self._bad_value(unwrap!(n->size_expr), ce, c, what)
    }

    /// Why `e` is no compile-time value where `what` must be one (an
    /// array length, a generic value argument), at the part at fault.
    priv fn _bad_value(self,
                       e:          *Expr,
                       ce:         *ConstEval,
                       c:          Declarations::IntConst,
                       const what: string) {
        if ce->quiet() {
            return
        }

        if c.ok && ce->const_decl != &null {
            var *vd? = ce->const_decl
            var nm   = self.sc->ctx->get_spelling(unwrap!(vd)->name)
            var at   = if (ce->const_at != &null) => (unwrap!(ce->const_at)->range) else => e->range
            var b = self.sc->diag->report(
                DiagID::SC192E,
                at.start,
                f"{what} must be an 'eval' constant; '{nm}' is 'const', which is not evaluated at compile time",
            )

            b.first(at)
            b.note(
                DiagCode(DiagID::SC192N),
                unwrap!(vd)->name.range.start,
                f"'{nm}' is declared 'const' here",
            )->child_first(vd->name.range)
            var kw = unwrap!(vd)->storage_kw
            if kw.is_valid()
                && unwrap!(vd)->storage == Declarations::StorageClass::Const
                && !unwrap!(vd)->const_binding
                && !self._foreign(vd) {
                b.fix(kw, "eval", f"declare '{nm}' as 'eval'")
            }

            b.emit()
            return
        }

        if c.ok {
            var why = if (c.overflow) => ("a value wider than 64 bits")
                      else => f"{ce->str(c)}, which is negative"
            self.sc->diag->report(
                DiagID::SC193E,
                e->range.start,
                f"{what} must be a non-negative constant that fits 64 bits; this one is {why}",
            ).first(e->range)->emit()
            return
        }

        var *bad? = if (ce->bad != &null) => (ce->bad) else => e
        var *bvd? = if (ce->bad_decl != &null) => (dyn_cast_if_present<Declarations::VariableDecl>(
                        ce->bad_decl,
                    ))
                    else => &null
        if bvd != &null && !bvd->is_const() && !bvd->is_eval() {
            var vn = self.sc->ctx->get_spelling(bvd->name)
            var vb = self.sc->diag->report(
                DiagID::SC192E,
                unwrap!(bad)->range.start,
                f"{what} must be an 'eval' constant; '{vn}' is a variable",
            )

            vb.first(unwrap!(bad)->range)
            vb.note(
                DiagCode(DiagID::SC192N),
                bvd->name.range.start,
                named_declared_here(vn),
            )->child_first(bvd->name.range)
            vb.emit()
            return
        }

        if isa_and_present<CallExpr>(bad) {
            self.sc->diag->report(
                DiagID::SC116E,
                unwrap!(bad)->range.start,
                f"{what} computed by a call is not yet supported",
            ).first(bad->range)->emit()
            return
        }

        var b = self.sc->diag->report(
            DiagID::SC192E,
            unwrap!(bad)->range.start,
            f"{what} must be a compile-time constant: {ce->bad_why}",
        )

        b.first(unwrap!(bad)->range)
        if ce->bad_decl != &null {
            var dn = ce->tu.decl_name(ce->bad_decl)
            b.note(
                DiagCode(DiagID::SC192N),
                unwrap!(ce->bad_decl)->range.start,
                named_declared_here(dn),
            )->child_first(unwrap!(ce->bad_decl)->range)
        }

        b.emit()
    }

    /// An unprototyped `fn()` from a C header canonicalizes as a zero-param
    /// function: Kairo has no "unknown parameters" identity and the C rule
    /// (any args) has no type-level meaning worth inventing. Callers that
    /// care check `is_unprototyped` on the syntax node.
    ///
    /// The written modes go into the key with the params. The parser fills
    /// `modes` parallel to `params` even when empty; a mismatch is a parser
    /// bug, not a user error.
    priv fn _resolve_fnptr(self, n: *FunctionPointerType) {
        if n->modes.size() != n->params.size() {
            kairo::std::ice_fail(
                "TypeResolution: FunctionPointerType::modes not parallel to params",
            )
        }

        var params: [*Type]
        var modes:  [ParamMode]
        var ok                  = true
        for var i: usize = 0; i < n->params.size(); ++i {
            var *p = n->params[i]
            if !self._component_ok(n, p) {
                ok = false
                continue
            }

            params.push(unwrap!(p->canonical))
            modes.push(n->modes[i])
        }

        var ret: *Type? = null
        if n->return_type != &null {
            if !self._component_ok(n, n->return_type) {
                ok = false
            } else {
                ret = unwrap!(n->return_type)->canonical
            }
        } else {
            ret = self.sc->builtin(BuiltinKind::Void)
        }

        // A declared `panic(E1, E2)`: its elements are types and resolve
        // like the parameters, and a bad one poisons the `fn` type with
        // them. The effect is in the key (Compiler/Spec/Panic.md#declared-sets): `panic` and its
        // set, canonical, so `fn() panic(A, B)` and `fn() panic(B, A)` are
        // one type and `fn() panic(A)` another.
        for var i: usize = 0; i < n->panic_set.size(); ++i {
            if !self._component_ok(n, n->panic_set[i]) {
                ok = false
            }
        }

        if !ok {
            return
        }

        var pset: [*Type]
        if n->is_panic() {
            var tu = TypeUtil(self.sc)
            canonical_set(&tu, &n->panic_set, &pset)
        }

        // A convention makes the type raw (FunctionPointerType::call_conv).
        n->canonical = self.sc->types->func(
            &params,
            unsafe &modes,
            ret,
            n->is_panic(),
            unsafe &pset,
            n->is_raw || n->call_conv != 0,
            n->call_conv,
            AttrFacts::type_has_unwind(n, true, self.sc->imm_table()),
        )
    }

    /// `@unwind(never)` is written on `t` or on a type an alias of it names: a
    /// `fn` value's canonical does not carry it, and its raw form must. The
    /// bound ends a cyclic alias, which is diagnosed elsewhere.
    priv fn _written_never(self, t: *Type?) -> bool {
        var *at?  = t
        var *tbl? = self.sc->imm_table()
        for var i: u32 = 0; i < 32 && at != &null && tbl != &null; ++i {
            if AttrFacts::type_has_unwind(unwrap!(at), true, unwrap!(tbl)) {
                return true
            }

            var *ct?  = dyn_cast_if_present<ChainType>(at)
            var *seg? = if (ct != &null) => (unwrap!(ct)->last()) else => &null
            var *ta? = if (seg != &null) => (
                dyn_cast_if_present<Declarations::TypeAliasDecl>(unwrap!(seg)->resolved_decl)
            ) else => &null

            if ta == &null {
                return false
            }

            // the alias is written in its own file's words
            at  = unwrap!(ta)->aliased
            tbl = AttrFacts::table_of(unwrap!(ta), tbl)
        }

        return false
    }

    /// An `ffi "c"` function's `fn` parameters and result are raw: a
    /// C caller passes, and expects back, `R(*)(A)`, never a `__kairo_fn`
    /// object. Written `fn(A) -> R` or `unsafe fn(A) -> R`, the canonical
    /// is the raw one, so its body calls through the pointer and a Kairo
    /// caller's capturing closure is SC001E at the call (ExprTyper).
    priv fn _ffi_c_raw_fns(self, n: *Declarations::FunctionDecl) {
        var unsafe *c = n->canonical_decl()
        if !n->is_ffi_c() && (c == &null || !c->is_ffi_c()) {
            return
        }

        for var i: usize = 0; i < n->params.size(); ++i {
            var *p = n->params[i]
            if is_null_addr(p) || p->type_ == &null || unwrap!(p->type_)->canonical == &null {
                continue
            }

            unwrap!(p->type_)->canonical = self.sc->types->fn_with_raw(
                unwrap!(p->type_)->canonical,
                true,
                self._written_never(p->type_),
            )
        }

        if n->return_type != &null && unwrap!(n->return_type)->canonical != &null {
            unwrap!(n->return_type)->canonical = self.sc->types->fn_with_raw(
                unwrap!(n->return_type)->canonical,
                true,
                self._written_never(n->return_type),
            )
        }
    }

    priv fn _resolve_opaque(self, n: *OpaqueFFIType) {
        n->canonical = self.sc->types->opaque(
            self.sc->imm_table()->get_ident(n->name),
        )
    }

    priv fn _resolve_subst(self, n: *SubstGenericParamType) {
        // create() already pointed canonical at the replacement's canonical;
        // re-derive in case the replacement was resolved after this node was
        // built (M2 constructs these, so today this is future-proofing).
        if !self._component_ok(n, n->replacement) {
            return
        }

        n->canonical = n->replacement->canonical
    }

    /// Reads a child's outcome onto the parent. Returns true iff the child has
    /// a canonical to build with. On false the parent has already been marked
    /// poisoned or dependent to match, so the caller just returns.
    ///
    /// Dependence ALWAYS flows up, canonical or not: `[T]` is dependent
    /// because `T` is, and it still has a canonical (vector(genparam)). Only
    /// propagating on the no-canonical path left every resolved `[T]`, `*T`,
    /// `(T, i32)` claiming to be concrete.
    priv fn _component_ok(self, parent: *Type, child: *Type?) -> bool {
        if child == &null {
            // Missing child on a non-recovery node: the parser promised one.
            // Treat as poisoned-and-silent; the parse diagnostic already fired.
            parent->poison()
            return false
        }

        if child->is_poisoned() {
            parent->poison()
            return false
        }

        parent->type_flags.add_all(child->type_flags)

        if child->canonical == &null {
            // Dependent, or awaiting M2. The flags above say which.
            if !(parent->is_dependent() || parent->is_instantiation_dependent()) {
                // A resolved, non-dependent, unpoisoned child with no canonical
                // is an ICE in T, not a user error.
                self.sc->diag->report(
                    DiagID::I002F,
                    child->range.start,
                    "internal: type node resolved with neither a canonical nor a dependence flag "
                    "(TypeResolution invariant violation, please report)",
                ).first(child->range)->emit()
                parent->poison()
            }

            return false
        }

        return true
    }

    priv fn _mark_inst_dependent(self, t: *Type) {
        t->type_flags.set(Type::TypeFlags::IsInstantiationDependent)
    }

    priv fn _mark_dependent(self, t: *Type) {
        t->type_flags.set(Type::TypeFlags::IsDependent)
        t->type_flags.set(Type::TypeFlags::IsInstantiationDependent)
    }

    /// # Self

    priv fn _resolve_self(self, n: *SelfType) {
        var *owner? = self._current_self()
        if owner == &null {
            self.sc->diag->report(
                DiagID::R030E,
                n->range.start,
                "'Self' used outside of a type body",
            ).first(n->range)->emit()
            n->poison()
            return
        }

        n->canonical = owner
    }

    priv fn _current_self(self) -> *Type? {
        if self._selfs.is_empty() {
            return &null
        }

        return self._selfs[self._selfs.size() - 1]
    }

    /// The record whose members a bare name inside the innermost type body
    /// reaches: Self's decl, or the body an instance Self selects (as
    /// _lookup_in_selfs walks it). Null outside a type body and for a
    /// non-record Self.
    priv fn _self_owner(self) -> *Decl? {
        var *t? = self._current_self()
        if t == &null {
            return &null
        }

        var *d? = self._self_decl_of(t)
        if d == &null {
            return &null
        }

        var *b? = self.sc->record_body(t)
        if b != &null {
            return b
        }

        return d
    }

    /// The decl a Self type's members live in: its record's. Null for a
    /// non-record Self (`extend i32`), which has no scope to look into.
    priv fn _self_decl_of(self, t: *Type?) -> *Decl? {
        if t == &null {
            return &null
        }

        var *u? = canon_unqual(t)
        if u == &null || !isa<RecordType>(u) {
            return &null
        }

        return cast<RecordType>(u)->decl
    }

    /// What Self denotes inside the type scope `d` owns. An extension is
    /// its TARGET, already resolved (traverse_extension_decl resolves it
    /// before its body); null while it is not, so the caller pushes nothing
    /// rather than the extension decl's own params.
    priv fn _self_of_scope(self, d: *Decl?) -> *Type? {
        if d == &null {
            return &null
        }

        if isa<Declarations::ExtensionDecl>(d) {
            var *e = cast<Declarations::ExtensionDecl>(d)
            if e->target == &null || unwrap!(e->target)->is_poisoned() {
                return &null
            }

            return unwrap!(e->target)->canonical
        }

        return self._self_record(d)
    }

    /// The record type a type body denotes for itself: Foo for a non-generic
    /// Foo, Foo<T, U> (with its OWN params as the args) for a generic one.
    /// The generic case is dependent by construction and the RecordType
    /// carries that flag through the store's flag absorption.
    priv fn _self_record(self, owner: *Decl?) -> *Type? {
        var *canon? = NameLookup::representative(owner)
        var *spec?  = self._spec_self_record(canon)
        if spec != &null {
            return spec
        }

        var gps           = decl_generic_params(canon)
        var args: [*Type]
        for var i: usize = 0; i < gps.size(); ++i {
            var *gp = gps[i]
            if is_null_addr(gp) {
                continue
            }

            args.push(
                unwrap!(self.sc->types->generic_param(canon, gp->index, gp->is_pack)),
            )
        }

        return self.sc->types->record(canon, unsafe &args)
    }

    /// Self inside a registered specialization is the instance it stands
    /// for, spelled through the primary as every other mention of it is:
    /// `<P> Store<*P>` is `Store<*P>` (dependent, the primary's; member
    /// lookup selects the partial back from the pattern) and `<> Store<bool>`
    /// is `Store<bool>`, the very canonical a use names. A record over the
    /// spec's own parameters instead would substitute into `Store<i32>` for
    /// `Store<*i32>` (the partial's P against the primary's slot) and
    /// spell `Store<P>` in C++, the primary. Null for anything else, or for
    /// a spec whose pattern did not resolve.
    priv fn _spec_self_record(self, canon: *Decl?) -> *Type? {
        var k = decl_spec_kind(canon)
        if k != Declarations::SpecKind::Partial && k != Declarations::SpecKind::Explicit {
            return &null
        }

        var *primary? = decl_instantiated_from(canon)
        if primary == &null {
            return &null
        }

        var sargs         = decl_spec_args(canon)
        var args: [*Type]
        for var i: usize = 0; i < sargs.size(); ++i {
            if is_null_addr(sargs[i]) || sargs[i]->canonical == &null {
                return &null
            }

            args.push(unwrap!(sargs[i]->canonical))
        }

        if k == Declarations::SpecKind::Explicit {
            return self.sc->types->record(canon, unsafe &args)
        }

        return self.sc->types->record(
            NameLookup::representative(primary),
            unsafe &args,
        )
    }

    /// # Generic params

    /// A parser-built GenericParamType (only `...T` today). The parser could
    /// not bind it; find the declaring frame by NAME and fill owner+index, then
    /// canonicalize on (owner, index).
    priv fn _resolve_gparam_node(self, n: *GenericParamType) {
        var owner: *Decl? = n->owner
        var index         = n->param_index

        if owner == &null {
            if n->param_name == &null {
                n->poison()
                return
            }

            var imm = self._name_imm(unwrap!(n->param_name)->name)
            var hit = self._lookup_generic(imm)
            if hit.decl == &null {
                var nm = self.sc->ctx->get_spelling(unwrap!(n->param_name)->name)
                self.sc->diag->report(
                    DiagID::R022E,
                    n->range.start,
                    f"use of undeclared generic parameter '{nm}'",
                ).first(n->range)->emit()
                n->poison()
                return
            }

            owner          = unwrap!(hit.owner)
            index          = hit.decl->index
            n->owner       = owner
            n->param_index = index
            if hit.decl->is_pack {
                n->is_pack = true
            }
        }

        n->canonical = self.sc->types->generic_param(owner, index, n->is_pack)
        self._mark_dependent(n)
    }

    priv fn _resolve_variadic(self, n: *VariadicPackType) {
        if is_null_addr(n->param) {
            n->poison()
            return
        }

        // The inner GenericParamType was NOT dispatched by the RAV (it is a
        // back-ref, skipped), so resolve it on demand here.
        self.resolve(n->param)
        if n->param->is_poisoned() {
            n->poison()
            return
        }

        // A pack type in declaration position has no canonical of its own: it
        // is the pack, and identity lives on the GenericParamType it wraps.
        n->canonical = n->param->canonical
        self._mark_dependent(n)
        n->type_flags.set(Type::TypeFlags::ContainsUnexpandedPack)
    }

    priv fn _resolve_pack_expansion(self, n: *PackExpansionType) {
        if is_null_addr(n->pattern) {
            n->poison()
            return
        }

        if n->pattern->is_poisoned() {
            n->poison()
            return
        }

        // Expansion produces N types, not one; there is no single canonical
        // until instantiation. Dependent, unexpanded-pack bit CLEARED (this
        // node consumed it), exactly as create() set up.
        self._mark_dependent(n)
        // A bare pack, `T...`, the one form an argument list takes today:
        // its canonical is the pack parameter, which stands for its
        // expansion wherever it is an argument (Deduction::substitute
        // splices the elements in; Speller spells `T...`).
        var *pc? = canon_unqual(n->pattern->canonical)
        if pc != &null && isa<GenericParamType>(pc) && cast<GenericParamType>(pc)->is_pack {
            n->canonical = pc
            return
        }

        // A pattern over the pack (`Box<T>...`) has no expansion: refused and
        // poisoned here, at resolution, so a call, a `for` over the pack and
        // codegen all see an errored type and add no error of their own.
        if !PackChecking(self.sc).expansion_ok(n->pattern, n->range) {
            n->poison()
        }
    }

    /// Result of a frame lookup: the param and the decl that owns it.
    class GenericHit {
        pub var decl:  *Declarations::GenericParamDecl? = null
        pub var owner: *Decl?                           = null
        fn GenericHit(self) { }
    }

    /// Innermost frame first: a method's `<T>` shadows its class's `<T>`.
    priv fn _lookup_generic(self, imm: u32) -> Self::GenericHit {
        var out = Self::GenericHit()
        if imm == u32::MAX {
            return out
        }

        var n = self.frames.size()
        for var i: usize = 0; i < n; ++i {
            var *fr = &self.frames[n - 1 - i]
            for var j: usize = 0; j < fr->params.size(); ++j {
                var *gp = fr->params[j]
                if is_null_addr(gp) {
                    continue
                }

                if NameLookup::imm_in(self.sc->ctx, fr->ctx, gp->name) == imm {
                    out.decl  = gp
                    out.owner = fr->owner
                    return out
                }
            }
        }

        return out
    }

    /// # Target portability

    /// Reject a primitive whose REPRESENTATION does not exist on the target.
    ///
    /// `f16`, `bf16` and an `f80` where floats are soft are has_float_format's
    /// question; the rest is `f80`'s. f80 is the x87 80-bit extended format,
    /// 1/15/64 with an explicit integer bit, which no IEEE interchange format
    /// has, and it lowers to C++ `long double`, so it exists exactly where the
    /// target ABI's `long double` is x87 extended.
    /// That is an ABI fact, not an ISA fact: x86_64-windows-msvc has x87
    /// hardware and a binary64 `long double`, x86_64-linux-android has a
    /// binary128 one, and off x86 it is binary64 (Apple, MSVC), binary128
    /// (AArch64/RISC-V Linux, s390x) or IBM double-double (PPC64). The answer
    /// comes from clang::TargetInfo via target.long_double_is_x87; is_x86 is
    /// only consulted to word the message.
    ///
    /// The alternative to erroring is picking a replacement, and both
    /// available replacements are wrong in a way the user cannot see: f128 is
    /// IEEE binary128, a different format whose every operation is a
    /// compiler-rt libcall, and f64 silently drops 11 bits of significand.
    /// A quiet precision change is worse than a failed build, so this is a
    /// hard error at the SPELLING, before anything downstream can depend on
    /// the type. CanonicalNodes.k's BuiltinKind::F80 comment promises exactly
    /// this behaviour, and this check implements it.
    ///
    /// Gated on `target.resolved`: a hand-built invocation that never reached
    /// CompilerInstance::_apply_invocation has no target facts, and guessing
    /// "not x87" there would reject f80 on the very host it works on.
    priv fn _target_supports(self, bk: BuiltinKind, ct: *ChainType) -> bool {
        if !has_float_format(self.sc, bk, ct->range) {
            return false
        }

        if bk != BuiltinKind::F80 || is_null_addr(self.sc->ctx) || self.sc->ctx->target_has_f80() {
            return true
        }

        var *t   = &self.sc->ctx->ci->target
        var tri  = t->describe()
        var arch = t->arch_name.copy()
        var ld   = t->long_double_fmt_name.copy()

        // Two different failures. The hardware may have x87 and the ABI still
        // not expose it: f80 lowers to C++ `long double`, so the ABI is the
        // fact that decides, not the ISA.
        var msg = ""
        if t->is_x86 {
            msg = f"'f80' is unavailable on '{tri}': x87 exists but this ABI's 'long double' is {ld}"
        } else {
            msg = f"'f80' requires x87, which {arch} does not have"
        }

        var why = f"the effective target is '{tri}'"
        why += " (--target if given, else the host triple, after -m32/-m64)"

        // Point at the type that actually equals C's `long double` here, since
        // FFI is the common reason for spelling f80 at all. Never suggest f128
        // where the target has no __float128: arm64-windows-msvc, for one.
        var fix = ""
        if ld == "binary64" {
            fix = "use 'f64' (what C's 'long double' is on this target)"
            if t->has_float128 {
                fix += ", or 'f128' for range beyond f64"
            }
        } else if ld == "binary128" {
            fix = "use 'f128' (what C's 'long double' is on this target)"
        } else {
            fix = f"C's 'long double' here is {ld}, which has no Kairo builtin; bind it through FFI"
            if t->has_float128 {
                fix += ", or use 'f128'"
            }
        }

        fix += "; see --explain P003E"

        self.sc->diag->report(DiagID::P003E, ct->range.start, msg.copy()).first(
            ct->range,
        )->note(ct->range.start, why)->note(ct->range.start, fix)->emit()
        return false
    }

    /// # ChainType: the real work

    /// R025E: segment `name` of `ct` names no type in the scope the
    /// segment before it, `owner`, opened. Poisons `ct`.
    priv fn _no_member_type(self, ct: *ChainType, name: *NamedIdentExpr, owner: *NamedIdentExpr) {
        var snm = self.sc->ctx->get_spelling(name->name)
        var pnm = self.sc->ctx->get_spelling(owner->name)
        self.sc->diag->report(
            DiagID::R025E,
            name->range.start,
            f"no type named '{snm}' in '{pnm}'",
        ).first(name->range)->emit()
        ct->poison()
    }

    /// R025E: segment `seg` of `ct` is a primitive keyword (`i32` of
    /// `cxx::std::i32<N>`). A primitive is in no scope, so the fix-it names
    /// it bare, without the qualification or generic arguments it cannot
    /// take. Poisons `ct`.
    priv fn _primitive_member(self,
                              ct:   *ChainType,
                              seg:  *ChainType::ChainSegment,
                              prev: *ChainType::ChainSegment) {
        var sp  = self.sc->ctx->get_spelling(seg->name->name)
        var pnm = self.sc->ctx->get_spelling(prev->name->name)
        var b = self.sc->diag->report(
            DiagID::R025E,
            seg->name->range.start,
            f"no type named '{sp}' in '{pnm}'",
        )

        b.first(seg->range)
        // `f8` is a reserved keyword that names no format (see the head case
        // in _resolve_chain), so the bare spelling would be no fix.
        if seg->name->name.kind == TokenKind::AtF8 {
            b.note(
                seg->name->range.start,
                "'f8' is a reserved primitive keyword; an 8-bit float names its format: 'f8e4m3' or 'f8e5m2'",
            )

            b.fix(
                ct->range,
                "f8e4m3",
                "write the primitive 'f8e4m3' on its own",
            )
        } else {
            b.note(
                seg->name->range.start,
                f"'{sp}' is a primitive type: it belongs to no scope and takes no generic arguments",
            )

            b.fix(ct->range, sp, f"write the primitive '{sp}' on its own")
        }

        b.emit()
        ct->poison()
    }

    /// `__builtin_f32x4` and the other 41: true when `seg0`
    /// has the reserved shape, resolved or diagnosed. A shape outside the
    /// tables is R021E with the counts its lane comes in.
    priv fn _resolve_lane(self, ct: *ChainType, seg0: *ChainType::ChainSegment, n: usize) -> bool {
        var sp = self.sc->ctx->get_spelling(seg0->name->name)
        if sp.starts_with("__builtin_simd_") {
            self._resolve_lane_query(ct, seg0, n, sp)
            return true
        }

        var ls = lane_shape_of(sp)
        if !ls.reserved {
            return false
        }

        if !ls.ok {
            var b = self.sc->diag->report(
                DiagID::R021E,
                seg0->name->range.start,
                f"unknown type name '{sp}'",
            )

            b.first(seg0->name->range)
            var counts = ""
            if ls.lane != BuiltinKind::COUNT {
                var w = builtin_info(ls.lane)->bits as u64
                counts = f"x{128 / w}, x{256 / w} and x{512 / w}"
            }

            if counts.size() > 0 {
                var what = if (ls.is_mask) => (f"'m{ls.bits}' masks")
                           else => (f"'{builtin_info(ls.lane)->spelling}' lanes")
                b.note(seg0->name->range.start, f"{what} come as {counts}")
            } else {
                b.note(
                    seg0->name->range.start,
                    "lane types are i8, u8, i16, u16, i32, u32, i64, u64, f32 and f64; masks are m8, m16, m32 and m64",
                )
            }

            b.emit()
            ct->poison()
            return true
        }

        if n > 1 || ChainType::seg_has_arg_list(seg0) {
            self.sc->diag->report(
                DiagID::R024E,
                ct->range.start,
                f"'{sp}' is a primitive type; it has no members and takes no generic arguments",
            ).first(ct->range)->emit()
            ct->poison()
            return true
        }

        var *t? = lane_type(self.sc, ls.lane, ls.count as u32, ls.is_mask)
        seg0->resolved_type = t
        seg0->seg_kind      = ChainType::SegmentKind::Named
        ct->canonical       = t
        return true
    }

    /// A `__builtin_simd_` name in a type position: the lane type
    /// `__builtin_simd_lane<T>` and the mask `__builtin_simd_mask<T>` of a
    /// lane vector or mask T, seen through an alias. Any other form is a
    /// value; a T that is not one of the 42 is a type-argument error.
    priv fn _resolve_lane_query(self,
                                ct:       *ChainType,
                                seg0:     *ChainType::ChainSegment,
                                n:        usize,
                                const sp: string) {
        var k  = lane_form_kind(sp)
        var at = seg0->name->range
        if k == LaneFormKind::Unknown {
            var b = self.sc->diag->report(
                DiagID::R020E,
                at.start,
                f"unknown intrinsic '{sp}'",
            )

            b.first(at)
            b.note(
                at.start,
                "the forms are splat, select, any, all, bitmask, min, max, abs, sqrt, fma, reduce_add, reduce_mul, reduce_min, reduce_max, reduce_and, reduce_or, reduce_xor, shuffle, lookup, is_vector, is_mask, lane_count, lane and mask",
            )

            b.emit()
            ct->poison()
            return
        }

        if k != LaneFormKind::Lane && k != LaneFormKind::Mask {
            self.sc->diag->report(
                DiagID::SC463E,
                at.start,
                f"'{sp}' is a value and cannot be used as a type",
            ).first(at)->emit()
            ct->poison()
            return
        }

        if n > 1 || seg0->generic_args.size() != 1 || is_null_addr(seg0->generic_args.get(0)->ty) {
            report_form_written(self.sc, ct->range, sp, "<T>")
            ct->poison()
            return
        }

        var *a = seg0->generic_args.get(0)->ty
        self.resolve(a)
        if a->is_poisoned() || a->canonical == &null {
            ct->poison()
            return
        }

        // Over a type parameter: an opaque type of the body, each instance's
        // lane type or mask.
        if lane_dependent(a) {
            var *dq? = self.sc->types->lane_query(
                a->canonical,
                k == LaneFormKind::Mask,
            )

            seg0->resolved_type = dq
            seg0->seg_kind      = ChainType::SegmentKind::Named
            ct->canonical       = dq
            return
        }

        var *v? = as_lane(a)
        if v == &null {
            var tu = TypeUtil(self.sc)
            report_lane_fault(
                self.sc,
                ct->range,
                lane_type_needed(&tu, sp, false, a->canonical),
            )

            ct->poison()
            return
        }

        var *t? = if (k == LaneFormKind::Lane) => (lane_elem_of(self.sc, unwrap!(v)))
                  else => lane_mask_of(self.sc, unwrap!(v))
        seg0->resolved_type = t
        seg0->seg_kind      = ChainType::SegmentKind::Named
        ct->canonical       = t
    }

    priv fn _resolve_chain(self, ct: *ChainType) {
        var n = ct->segments.size()
        if n == 0 {
            ct->poison()
            return
        }

        var *seg0 = ct->segments.get(0)
        if is_null_addr(seg0) || is_null_addr(seg0->name) {
            ct->poison()
            return
        }

        var tok = seg0->name->name

        /// ## 1. builtins resolve by TOKEN KIND, before any lookup
        /// `i32` is AtI32, not an identifier: it is in no table, and a user
        /// decl can never shadow it. This is the only place that fact is
        /// enforced; everything after this line is name-domain.
        var bk = builtin_for_token(tok.kind)
        if bk != BuiltinKind::COUNT {
            if n > 1 || ChainType::seg_has_arg_list(seg0) {
                var sp = builtin_info(bk)->spelling.copy()
                self.sc->diag->report(
                    DiagID::R024E,
                    ct->range.start,
                    f"'{sp}' is a primitive type; it has no members and takes no generic arguments",
                ).first(ct->range)->emit()
                ct->poison()
                return
            }

            if !self._target_supports(bk, ct) {
                ct->poison()
                return
            }

            var *b? = self.sc->builtin(bk)
            seg0->resolved_type = b
            seg0->seg_kind      = ChainType::SegmentKind::Named
            ct->canonical       = b
            return
        }

        // A lane vector or mask spelling is answered before any table, so
        // nothing can shadow, import or qualify it.
        if self._resolve_lane(ct, seg0, n) {
            return
        }

        // `f8` is a reserved primitive keyword (the lexer has a token for it)
        // but names no format: an 8-bit float is ambiguous between E4M3 and
        // E5M2, and the docs define only `f8e4m3` / `f8e5m2`. It maps to no
        // BuiltinKind, and as a keyword it is in no lookup table either, so
        // without this it fell through with an unresolved type that reached
        // EmitIR as an ICE.
        if tok.kind == TokenKind::AtF8 {
            var b = self.sc->diag->report(
                DiagID::R021E,
                seg0->name->range.start,
                "unknown type name 'f8'",
            )

            b.first(seg0->name->range)
            b.fix(
                seg0->name->range,
                "f8e4m3",
                "an 8-bit float names its format: 'f8e4m3' or 'f8e5m2'",
            )

            b.emit()
            ct->poison()
            return
        }

        // `Self` / `self` in type position: the enclosing type. Bare, it IS the
        // record (with its own params as args, dependent if generic). With
        // `::` after it, it is a HEAD like any other type decl: `Self::Inner`
        // steps into the enclosing body exactly as `Foo::Inner` would.
        var head:       *Decl? = null
        var head_owner: *Decl? = null // set iff head is a generic param.
        // A path to a module the file does not import (`std::io::File`):
        // its names up to the module are the head, the walk starts after.
        var q                 = QualifiedHead{}
        var first_step: usize = 1

        // Every scope the CURRENT segment denotes when its cell is all
        // ModuleDecls. A namespace reopened across files, or across the
        // headers of one ffi closure (libc++ opens `std` in dozens), is one
        // namespace over N tables, and the `::` walk has to search all of
        // them: ChainBinding's Anchor.scopes rule, in type position
        // (Compiler/Spec/Imports.md#overlays-and-visibility). Empty whenever the segment is anything else.
        var mods: [*DeclContext]

        var utk = self.sc->ctx->unwrap_token(tok).kind // `Self` from a macro argument is wrapped
        // `self::util::T`: a file beside this one, when the walk found one;
        // otherwise `self` is the enclosing type, as `Self`.
        if utk == TokenKind::KwSelf && n > 1 {
            q = self._qualified_type_head(ct, n, &mods)
        }

        if q.decl != &null {
            head       = q.decl
            first_step = q.count
        } else if utk == TokenKind::KwSelf || utk == TokenKind::BiSelf {
            var sp = self.sc->ctx->get_spelling(tok)
            if ChainType::seg_has_arg_list(seg0) {
                self.sc->diag->report(
                    DiagID::R032E,
                    seg0->range.start,
                    f"'{sp}' takes no generic arguments; it already denotes the enclosing type with its own",
                ).first(seg0->range)->emit()
                ct->poison()
                return
            }

            var *owner? = self._current_self()
            if owner == &null {
                self.sc->diag->report(
                    DiagID::R030E,
                    ct->range.start,
                    f"'{sp}' used as a type outside of a type body",
                ).first(ct->range)->emit()
                ct->poison()
                return
            }

            var *owner_decl? = self._self_decl_of(owner)
            seg0->resolved_decl = owner_decl
            if n == 1 {
                ct->canonical       = owner
                seg0->resolved_type = ct->canonical
                return
            }

            // `Self::X` inside `extend i32`: Self is a type, but one with no
            // scope of its own to walk.
            if owner_decl == &null {
                self.sc->diag->report(
                    DiagID::R026E,
                    seg0->range.start,
                    f"'{sp}' does not name a scope; '::' can only follow a type, module, or enum",
                ).first(seg0->range)->emit()
                ct->poison()
                return
            }

            // `Self::Inner`: walk from here. Inside `extend Box<i32>` the self
            // decl is an INSTANCE node whose table is empty until M2; its
            // nested types are on the pattern, so walk that (#12). An
            // instance of an IMPORTED template is clang's to fill, and must
            // be filled before that choice: its pattern's `size_type` is the
            // dependent spelling, not clang's `unsigned long`.
            head = owner_decl
            MemberLookup::ensure_filled(self.sc, owner_decl)
            var *body? = self.sc->record_body(owner) // unfilled instance, or a partial's dependent Self.
            if body != &null {
                head = body
            }
        } else {
            /// ### 2. head: generic frames, then the DC chain + overlay
            var imm = self._name_imm(tok)
            if imm == u32::MAX {
                ct->poison()
                return
            } // recovery/synthetic name; parser diagnosed.

            // `::m::I` starts at the file's root: no generic parameter or
            // local type can be its head, and the walk begins at the TU, as
            // ChainBinding anchors `::m::f()` in an expression.
            var rooted = ct->accesses_global_scope()
            // A head the compiler minted already bound (the fields of
            // `@allocator`, ScopedAllocatorExpand): its name may
            // be one this file cannot see, and nothing it declares may
            // capture it.
            var *bound? = seg0->name->resolved_decl
            var gh      = Self::GenericHit()
            if !rooted && bound == &null {
                gh = self._lookup_generic(imm)
            }

            if gh.decl != &null {
                head       = gh.decl
                head_owner = gh.owner
            } else if bound != &null {
                head = bound
            } else {
                if !rooted {
                    head = self._lookup_local_type(imm)
                }

                if head == &null {
                    // The spelled head, for --dump-import-uses (NameLookup::use_at).
                    var saved_at = self.sc->lookup.use_at
                    self.sc->lookup.use_at = seg0->name->range.start.id
                    var *from? = if rooted => (unwrap!(self.sc->tu))
                                       else => self.cur_dc
                    var r = self.sc->lookup.unqualified_in_body(
                        from,
                        imm,
                        self._ool_lexical,
                        self.sc->ctx->get_imm_table(),
                    )

                    self.sc->lookup.use_at = saved_at
                    // An `extend` body's DeclContext parents to the TU, so the
                    // walk above never reaches the type being extended. Its
                    // nested types and aliases ARE in scope there: `Nested`
                    // inside `extend Foo` means `Self::Nested`, exactly as it
                    // does inside `class Foo`. `_selfs` already holds the
                    // target (traverse_extension_decl pushed it); for a class
                    // body this is a no-op, the DC chain answered first.
                    if !r.found() && !rooted {
                        r = self._lookup_in_selfs(
                            imm,
                            self.sc->ctx->get_spelling(tok),
                        )
                    }

                    if !r.found() && !rooted && n > 1 {
                        q = self._qualified_type_head(ct, n, &mods)
                        if q.decl != &null {
                            head       = q.decl
                            first_step = q.count
                        }
                    }

                    if !r.found() && q.decl == &null {
                        var nm = self.sc->ctx->get_spelling(tok)
                        // A member type of a base class is not in scope by
                        // its bare name; say which base holds it.
                        var inh_base = ""
                        var has_base = false
                        var *sd?     = self._self_decl_of(self._current_self())

                        if !rooted && sd != &null && isa<Declarations::ClassDecl>(sd) {
                            var through: [*Type]
                            var ir = self._in_bases(
                                cast<Declarations::ClassDecl>(sd),
                                self._current_self(),
                                imm,
                                nm,
                                0,
                                &through,
                            )

                            if ir.found() && through.size() > 0 {
                                has_base = true
                                inh_base = TypeUtil(self.sc).str(
                                    through[through.size() - 1],
                                )
                            }
                        }

                        if n == 1 && !has_base && self._lone_closure_param(ct) {
                            var lone = self.sc->diag->report(
                                DiagID::SC087E,
                                seg0->name->range.start,
                                f"closure parameter '{nm}' needs a type annotation",
                            )

                            lone.first(
                                seg0->name->range,
                                f"read as a type, and no type has this name; write '{nm}: <type>'",
                            )

                            lone.emit()
                            ct->poison()
                            return
                        }

                        var msg = f"unknown type name '{nm}'"
                        if has_base {
                            var sn = TypeUtil(self.sc).str(self._current_self())
                            msg = f"'{nm}' is not a member of '{sn}'; '{inh_base}::{nm}' is"
                        }

                        var b = self.sc->diag->report(
                            DiagID::R021E,
                            seg0->name->range.start,
                            msg,
                        )

                        b.first(seg0->name->range)
                        if has_base {
                            b.fix(
                                seg0->name->range,
                                f"{inh_base}::{nm}",
                                f"name the member type through its base: '{inh_base}::{nm}'",
                            )
                        }

                        MemberLookup::note_failed_headers(
                            self.sc,
                            &b,
                            seg0->name->range,
                        )

                        if !has_base && !suggest_macro_use(self.sc, &b, nm, seg0->name->range) {
                            self._suggest_type(&b, nm, from, seg0->name->range)
                        }

                        b.emit()
                        ct->poison()
                        return
                    }

                    if q.decl == &null {
                        // The use-site half of a header-only collision
                        // (ImportResolution::_add), as N does for a value.
                        if r.via_overlay
                            && MemberLookup::report_lazy_ambiguity(
                                self.sc,
                                r.found_in,
                                imm,
                                self.sc->ctx->get_spelling(tok),
                                seg0->name->range,
                            ) {
                            ct->poison()
                            return
                        }

                        // `Buf<W>`, `W` declared by each branch of an undecided
                        // `eval if`: the argument waits for the late fold.
                        if self._is_arg(ct)
                            && n == 1
                            && !ChainType::seg_has_arg_list(seg0)
                            && self._fold_waits(r.cell) {
                            self._mark_waiting(ct)
                            return
                        }

                        // A generic VALUE argument written as a name (`Ring<CAP>`).
                        if self._is_arg(ct)
                            && n == 1
                            && !ChainType::seg_has_arg_list(seg0)
                            && unwrap!(r.cell)->size() == 1
                            && self._value_arg_decl(
                                ct,
                                seg0,
                                unwrap!(r.cell)->get(0),
                                &null,
                            ) {
                            return
                        }

                        head = self._pick_type_candidate(r, seg0->name)
                        if head == &null {
                            ct->poison()
                            return
                        } // diagnosed inside.

                        // The scope exception's readability lint: `-> Node`
                        // resolves, and says `Self::Node` would read better.
                        var *so? = self._self_owner()
                        if MemberLookup::is_member_type_of(head, so) {
                            MemberLookup::warn_unqualified_member_type(
                                self.sc,
                                seg0->name->range,
                                head,
                                so,
                            )
                        }

                        self._append_module_scopes(r, &mods)
                    }
                }
            }

            seg0->resolved_decl = head
        }

        /// ## 3. walk `::` segments
        var *cur?          = head
        var *cur_owner?    = head_owner
        var went_dependent = false
        // Kairo generic records the walk stepped THROUGH with arguments
        // (`L<i32>` of `L<i32>::M::P`), outermost first.
        var through: [*Type]

        for var i: usize = 1; i < first_step; ++i {
            ct->segments.get(i)->resolved_decl = head
        }

        for var i: usize = first_step; i < n; ++i {
            var *seg = ct->segments.get(i)
            if is_null_addr(seg) || is_null_addr(seg->name) {
                ct->poison()
                return
            }

            // `T::Item` / `Foo<T>::Inner`: a member of something we cannot see
            // into until instantiation. Mark and stop; M2 owns it (hard
            // invariant #5: dependent = deferred, not failed).
            var *prev = ct->segments.get(i - 1)
            // `cxx::std::i32<N>`: a primitive keyword names no identifier, so
            // no scope can hold it. Diagnosed here, before any branch below
            // poisons the chain on its missing name without a word.
            if is_annotation(seg->name->name.kind)
                || lane_shape_of(self.sc->ctx->get_spelling(seg->name->name)).reserved {
                self._primitive_member(ct, seg, prev)
                return
            }

            // `Self::Item::Inner` (or bare `Item::Inner`) inside the
            // interface: Item is abstract here, and what follows it is
            // named through ITS bounds, as through `T::Item` outside.
            if isa_and_present<Declarations::TypeAliasDecl>(cur)
                && cast<Declarations::TypeAliasDecl>(unwrap!(cur))->is_associated {
                var *ta0  = cast<Declarations::TypeAliasDecl>(unwrap!(cur))
                var *at0? = self._assoc_in_iface(ct, ta0, prev)
                if at0 == &null { // diagnosed, poisoned.
                    return
                }

                prev->resolved_type = at0
                self._ready_assoc_clause(ta0)
                var bx0: [*ConstraintExpr]
                TypeUtil(self.sc).assoc_own_bounds(ta0, &bx0)
                var bt0 = Substitution(self.sc).bound_ifaces(at0)
                self._assoc_through(
                    ct,
                    at0,
                    TypeUtil(self.sc).str(at0),
                    bx0,
                    bt0,
                    ta0->range,
                    i,
                )

                return
            }

            if isa_and_present<Declarations::GenericParamDecl>(cur) {
                // `T::Node` with T bounded: the associated type its bound
                // declares, checked here once against the bounds (Compiler/Spec/Generics.md
                // D0). Only a `: type` parameter, or one with a `derives`
                // bound (a C++ base's nested type), keeps today's deferral.
                if self._assoc_through_param(
                    ct,
                    cast<Declarations::GenericParamDecl>(unwrap!(cur)),
                    cur_owner,
                    i,
                ) {
                    return
                }

                seg->seg_kind  = ChainType::SegmentKind::Dependent
                went_dependent = true
                break
            }

            // `traits::size_type` with traits an imported class template:
            // C++ names no member of a template without its arguments.
            if !ChainType::seg_has_arg_list(prev)
                && decl_is_imported(cur)
                && !decl_is_instance(cur)
                && decl_generic_params(cur).size() > 0
                && !self._check_arity(cur, decl_generic_params(cur), prev, ct) {
                return
            }

            // `Foo<Args>::Inner` with Foo IMPORTED and every arg concrete:
            // clang can answer now, so step into the registry instance and
            // let _scope_of fill it. A Kairo primary stays deferred to M2; so
            // does an instance clang could not fill (its table is empty and
            // the pattern's spellings are dependent; today's behaviour).
            if ChainType::seg_has_arg_list(prev) {
                var *inst? = self._foreign_instance_of(ct, cur, prev)
                if ct->is_poisoned() { // arity / arg errors, diagnosed inside.
                    return
                }

                if inst != &null {
                    self._scope_of(inst, seg->range) // the fill trigger.
                }

                // `L<i32>::P` with L a Kairo generic record: its member types
                // live on the pattern, so the walk stays there and the
                // instance's arguments are read into the result at the end
                // (GH#91). Dropped, they made `L<i32>::P` the pattern's P,
                // whose `k` is a `K`.
                if inst == &null {
                    var *kt? = self._kairo_instance_of(ct, cur, prev)
                    if ct->is_poisoned() {
                        return
                    }

                    if kt != &null {
                        through.push(kt)
                        prev->resolved_type = kt
                        // The body the instance selects: a partial
                        // specialization's members are its own.
                        var *body0? = self.sc->record_body(kt)
                        if body0 != &null {
                            cur = body0
                        }

                        var *scope0? = self._scope_of(cur, seg->range)
                        if scope0 == &null {
                            ct->poison()
                            return
                        }

                        var simm0 = self._name_imm(seg->name->name)
                        if simm0 == u32::MAX {
                            ct->poison()
                            return
                        }

                        var sspell0 = self.sc->ctx->get_spelling(
                            seg->name->name,
                        )

                        var sr0 = self.sc->lookup.in_context(
                            scope0,
                            DeclName::ident(simm0),
                            sspell0,
                        )

                        // Inherited: `Der<i32>::Inner` with `Inner` a
                        // member type of `Base<T>`, read at `Base<i32>`.
                        if !sr0.found() && isa_and_present<Declarations::ClassDecl>(cur) {
                            sr0 = self._in_bases(
                                cast<Declarations::ClassDecl>(unwrap!(cur)),
                                kt,
                                simm0,
                                sspell0,
                                0,
                                &through,
                            )

                            if self._report_base_ambiguity(
                                ct,
                                seg->name,
                                TypeUtil(self.sc).str(kt),
                            ) {
                                return
                            }
                        }

                        // `extend Wrap<Seq> { type Alias = i32 }`: an
                        // extension's member types are the instance's too.
                        if !sr0.found() {
                            sr0 = self._extension_member(
                                cur,
                                kt,
                                simm0,
                                sspell0,
                            )
                        }

                        // Not in the body chosen here, but a specialization
                        // Kairo does not select may hold the member, so it
                        // stays deferred rather than a false R025E.
                        if !sr0.found() && self._unselected_specialization(prev, kt) {
                            seg->seg_kind  = ChainType::SegmentKind::Dependent
                            went_dependent = true
                            break
                        }

                        if !sr0.found() {
                            self._no_member_type(ct, seg->name, prev->name)
                            return
                        }

                        if self._create_head == ct
                            && unwrap!(sr0.cell)->size() == 1
                            && self._create_variant_head(
                                ct,
                                i,
                                unwrap!(sr0.cell)->get(0),
                            ) {
                            return
                        }

                        // `Arr<Box<i16>::K>`: read at the instance.
                        if self._is_arg(ct)
                            && i + 1 == n
                            && !ChainType::seg_has_arg_list(seg)
                            && unwrap!(sr0.cell)->size() == 1
                            && self._value_arg_decl(
                                ct,
                                seg,
                                unwrap!(sr0.cell)->get(0),
                                kt,
                            ) {
                            return
                        }

                        cur = self._pick_type_candidate(sr0, seg->name)
                        if cur == &null {
                            ct->poison()
                            return
                        }

                        cur_owner          = &null
                        seg->resolved_decl = cur
                        mods.clear()
                        continue
                    }
                }

                if inst == &null || MemberLookup::unfilled(inst) {
                    seg->seg_kind  = ChainType::SegmentKind::Dependent
                    went_dependent = true
                    break
                }

                cur = inst
            }

            // `Alias::Member` with `type Alias = L<i32>`, L a Kairo generic:
            // the instance's table is empty (M2 fills it lazily), and its
            // members live on the pattern. Walk the pattern, exactly as
            // `L<i32>::Member` does, and read the instance's arguments into
            // the result afterwards; probing the empty instance reported a
            // member the class plainly declares as missing.
            var *xinst? = prev->resolved_type
            if isa_and_present<Declarations::TypeAliasDecl>(cur) && !self._foreign(cur) {
                var *ac? = canon_unqual(
                    self._expand_alias(
                        cast<Declarations::TypeAliasDecl>(unwrap!(cur)),
                        seg->range,
                    ),
                )

                // `Node<i32>::Next::Next`: the alias is the pattern's, over
                // Node's parameters, so it is read at the instance the walk
                // came through before it is walked. Once the walk steps into
                // the read instance, that instance names the rest of the
                // chain, and only it: kept beside it, the first binding of
                // Node's T would win at the end. A walk that does not step
                // in keeps `through` for the end of the chain to read.
                var read = false
                if ac != &null
                    && through.size() > 0
                    && (ac->is_dependent() || ac->is_instantiation_dependent()) {
                    var *ra? = canon_unqual(
                        self._read_through(through, cur, ac),
                    )

                    if ra != &null && !ra->is_dependent() && !ra->is_instantiation_dependent() {
                        ac   = ra
                        read = true
                    }
                }

                if ac != &null {
                    xinst = ac
                }

                if ac != &null && isa<RecordType>(ac) {
                    var *ad? = cast<RecordType>(ac)->decl
                    var *apat? = if (ad != &null) => (decl_instantiated_from(ad)) else => &null
                    if apat != &null && decl_is_instance(ad) {
                        // An imported template's instance is filled by clang,
                        // never read off a pattern: only a read one clang
                        // can fill is stepped into. `S<i64>::V::value_type`
                        // with `type V = vector<T>` walked unread names
                        // vector<T>'s table, and value_type stays its `_Tp`.
                        var imported = MemberLookup::primary_is_imported(
                            NameLookup::representative(apat),
                        )

                        var abody: *Decl? = null
                        if !imported && MemberLookup::unfilled(ad) {
                            abody = self.sc->record_body(ac)
                        }

                        if abody != &null && abody != ad {
                            if read {
                                through.clear()
                            }

                            through.push(ac)
                            prev->resolved_type = ac
                            cur                 = abody
                        } else if read && (!imported || MemberLookup::ensure_filled(self.sc, ad)) {
                            // The alias itself would be walked unread.
                            through.clear()
                            prev->resolved_type = ac
                            cur                 = ad
                        }
                    }
                }
            }

            var *scope? = self._scope_of(cur, seg->range)
            if scope == &null {
                if !unwrap!(cur)->is_poisoned() {
                    var pnm = self.sc->ctx->get_spelling(prev->name->name)
                    self.sc->diag->report(
                        DiagID::R026E,
                        prev->name->range.start,
                        f"'{pnm}' does not name a scope; '::' can only follow a type, module, or enum",
                    ).first(prev->name->range)->emit()
                }

                ct->poison()
                return
            }

            var simm = self._name_imm(seg->name->name)
            if simm == u32::MAX {
                ct->poison()
                return
            }

            // `scope` may live in another TU (`import lib` then `lib::Foo`),
            // and its table is keyed by ITS imms. Hand the spelling along so
            // the probe re-interns rather than trusting index agreement:
            // without it `lib::Aaa` silently resolved to whichever of lib's
            // decls happened to share this TU's index for `Aaa`.
            var sspell = self.sc->ctx->get_spelling(seg->name->name)
            var sr = self.sc->lookup.in_context(
                scope,
                DeclName::ident(simm),
                sspell,
            )

            // `Self::Node` inside `interface Big derives Graph`: an associated
            // type is a member of every interface that derives its own.
            if !sr.found()
                && isa_and_present<Declarations::InterfaceDecl>(cur)
                && mods.size() <= 1 {
                var *inh? = self._find_assoc(
                    cast<Declarations::InterfaceDecl>(unwrap!(cur)),
                    simm,
                    sspell,
                    0,
                )

                if inh != &null {
                    cur                = inh
                    cur_owner          = &null
                    seg->resolved_decl = cur
                    mods.clear()
                    continue
                }
            }

            // `Derived::Nested` where the nested type belongs to a base of
            // the class (`clang::TargetInfo::IntType` is declared in
            // TransferrableTargetInfo): a member type is inherited like any
            // other member, so a miss in the class's own table walks the
            // bases, the aliased class's for an alias. AccessCheck judges
            // the edge it was reached through.
            var *holder? = cur
            if isa_and_present<Declarations::TypeAliasDecl>(cur) && !self._foreign(cur) {
                holder = TypeUtil(self.sc).record_decl(xinst)
            }

            if !sr.found() && mods.size() <= 1 && isa_and_present<Declarations::ClassDecl>(holder) {
                sr = self._in_bases(
                    cast<Declarations::ClassDecl>(unwrap!(holder)),
                    &null,
                    simm,
                    sspell,
                    0,
                    &through,
                )

                if self._report_base_ambiguity(
                    ct,
                    seg->name,
                    TypeUtil(self.sc).decl_name(cur),
                ) {
                    return
                }
            }

            var next_mods: [*DeclContext]
            if mods.size() > 1 {
                // Every reopening. The first that has the name answers: a
                // type found in two is ONE entity, bound into each table by
                // the ForeignRegistry (or RedeclMerge). An all-module hit
                // carries its own reopenings on to the next segment.
                for var m: usize = 0; m < mods.size(); ++m {
                    var hit = self.sc->lookup.in_context(
                        mods[m],
                        DeclName::ident(simm),
                        sspell,
                    )

                    if !hit.found() {
                        continue
                    }

                    if !sr.found() {
                        sr = hit
                    }

                    self._append_module_scopes(hit, &next_mods)
                }
            } else {
                self._append_module_scopes(sr, &next_mods)
            }

            // `std::c_char` with std's module.k `pub import cchars::{c_char, ...}`: a
            // module's pub/prot imports are its surface too, but they live in
            // its TU's overlay, not the table probed above. Same step the
            // `mod::name` expression takes (ChainBinding's module anchor).
            if !sr.found() && isa_and_present<Declarations::ModuleDecl>(cur) {
                var ml   = MemberLookup(self.sc)
                var *rx? = ml.reexport_lookup(scope, sspell)
                for var m: usize = 0; rx == &null && m < mods.size(); ++m {
                    rx = ml.reexport_lookup(mods[m], sspell)
                }

                if rx != &null {
                    sr.cell     = rx
                    sr.found_in = scope
                    self._append_module_scopes(sr, &next_mods)
                }
            }

            // `Seq::A` with `extend Seq { type A = i32 }`; through an alias
            // to an instance (`W::Alias`, `type W = Wrap<Seq>`), the
            // instance's extensions, not only the pattern's, whether or not
            // the instance is filled yet.
            if !sr.found() && mods.size() <= 1 {
                sr = self._extension_member(cur, xinst, simm, sspell)
                if sr.found() && xinst != &null {
                    // The instance a generic extension's parameters are
                    // read at (_read_through), and the one its bounds are
                    // checked at (ConformanceChecking::visit_type).
                    prev->resolved_type = xinst
                    var *xe? = dyn_cast_if_present<Declarations::ExtensionDecl>(
                        unwrap!(sr.found_in)->dc_owner,
                    )

                    if xe != &null
                        && decl_generic_params(xe).size() > 0
                        && (through.size() == 0 || through[through.size() - 1] != xinst) {
                        through.push(xinst)
                    }
                }
            }

            if !sr.found() {
                self._no_member_type(ct, seg->name, prev->name)
                return
            }

            if self._create_head == ct
                && unwrap!(sr.cell)->size() == 1
                && self._create_variant_head(ct, i, unwrap!(sr.cell)->get(0)) {
                return
            }

            // A generic VALUE argument written as a path (`define<FlagKind::
            // Bool>()`, `Arr<Grid::W>`, `Arr<Alias::K>`).
            if self._is_arg(ct)
                && i + 1 == n
                && !ChainType::seg_has_arg_list(seg)
                && unwrap!(sr.cell)->size() == 1
                && self._value_arg_decl(
                    ct,
                    seg,
                    unwrap!(sr.cell)->get(0),
                    self._named_through(prev, holder, through),
                ) {
                return
            }

            cur = self._pick_type_candidate(sr, seg->name)
            if cur == &null {
                ct->poison()
                return
            }

            cur_owner          = &null
            seg->resolved_decl = cur
            mods               = next_mods
        }

        if went_dependent {
            self._mark_dependent(ct)
            return
        }

        /// ## 4. the final decl becomes a type
        var *last = ct->segments.get(n - 1)
        ct->canonical = self._type_of_decl(ct, cur, cur_owner, last)
        // ...read through the instances it was named through: the pattern's
        // `P` becomes `L<i32>::P` (Substitution's InGenericOwner rule), an
        // alias `type Key = K` becomes i32. Substitution's rule, no second
        // mechanism (Compiler/Spec/Generics.md#decisions).
        if through.size() > 0 && ct->canonical != &null && !ct->is_poisoned() {
            // a parameter of the scope around (`U` of `O<i32>::I<U>`) is no
            // instance's to bind: it stays
            var *sub? = self._read_through(through, cur, ct->canonical, true)
            if sub != &null {
                ct->canonical = sub
            }
        }

        if last->resolved_type == &null {
            last->resolved_type = ct->canonical
        }
    }

    /// `t`, the type of member `member` as its declaration spells it, read
    /// through the instances a chain walked (`through`, outermost first);
    /// null when substitution cannot say. A member an extension declares
    /// (`extend <T> Wrap<Box<T>> { type U = T }`) is over the extension's
    /// parameters, bound by matching its target against the instance it
    /// was found in, the last one; one that does not match reads nothing.
    priv fn _read_through(self,
                          const through: [*Type],
                          member:        *Decl?,
                          t:             *Type?,
                          keep:          bool = false) -> *Type? {
        var ded = Deduction(self.sc, &null)
        ded.keep_unbound = keep // a seed's own parameters, left to infer
        for var i: usize = 0; i < through.size(); ++i {
            ded.bind_own(through[i])
        }

        var *ext? = decl_enclosing_extension(member)
        if ext != &null
            && through.size() > 0
            && !ded.bind_extension_target(ext, through[through.size() - 1]) {
            return &null
        }

        return ded.substitute(t)
    }

    /// The type segment `seg` names, of declaration `d`, as the path before
    /// a member names it: what the walk kept on it, else plain record `d`
    /// read through the instances before it (`N::In`, `P<i32>::In`).
    priv fn _named_through(self,
                           seg:           *ChainType::ChainSegment,
                           d:             *Decl?,
                           const through: [*Type]) -> *Type? {
        if seg->resolved_type != &null {
            return seg->resolved_type
        }

        var *t? = self._plain_record(d)
        if t == &null || through.size() == 0 {
            return t
        }

        var *sub? = self._read_through(through, d, t)
        return if (sub != &null) => (sub) else => t
    }

    /// The member types `name` (`simm`, spelled `spell`) that an `extend`
    /// block of `d` declares, from the first block whose target matches
    /// `inst`, the instance `d` was named as (extends.md: `extend <T>
    /// Wrap<Box<T>>` gives `Wrap<Box<i32>>` its members and `Wrap<i32>`
    /// none). With `inst` unknown, only a non-generic block matches. The
    /// block's bounds are checked at the use (ConformanceChecking).
    priv fn _extension_member(self,
                              d:           *Decl?,
                              inst:        *Type?,
                              simm:        u32,
                              const spell: string) -> SemaLookupResult {
        var out  = SemaLookupResult::not_found()
        var ml   = MemberLookup(self.sc)
        var *xd? = self._self_decl_of(inst)

        var exts: [*Declarations::ExtensionDecl]
        ml.extensions_declaring(
            if (xd != &null) => (xd) else => d,
            DeclName::ident(simm),
            spell,
            &exts,
        )

        for var i: usize = 0; i < exts.size(); ++i {
            var *e = exts[i]
            if inst == &null {
                if decl_generic_params(e).size() > 0 {
                    continue
                }
            } else {
                var ded = Deduction(self.sc, &null)
                if !ded.bind_extension_target(e, inst) {
                    continue
                }
            }

            out.cell     = ml.in_scope(e, DeclName::ident(simm), spell)
            out.found_in = e
            return out
        }

        return out
    }

    /// The primary `seg` names, read at `kt`, may take its members from a
    /// specialization the registry does not select for `kt`: one it refused
    /// (SC116E at the partial, which stays poisoned and unregistered), or
    /// any one while `kt`'s selection is not final (dependent arguments, a
    /// selection that waits on a conformance, an ambiguous or undecided
    /// one). Every other partial is registered, so a member missed in the
    /// selected body is missing.
    priv fn _unselected_specialization(self, seg: *ChainType::ChainSegment, kt: *Type?) -> bool {
        var *d? = seg->resolved_decl
        if d == &null || d->semantic_dc == &null || is_null_addr(seg->name) {
            return false
        }

        var any = kt == &null || kt->is_dependent() || kt->is_instantiation_dependent()
        if !any {
            var *e? = self.sc->instances->entry_of(self._self_decl_of(kt))
            any = true
            if e != &null {
                any = e->pending
                    || e->provisional
                    || e->ambiguous_a != &null
                    || e->undecided != &null
            }
        }

        var imm = self._name_imm(seg->name->name)
        if imm == u32::MAX {
            return false
        }

        var r = self.sc->lookup.in_context(
            d->semantic_dc,
            DeclName::ident(imm),
            self.sc->ctx->get_spelling(seg->name->name),
        )

        if !r.found() {
            return false
        }

        for var i: usize = 0; i < unwrap!(r.cell)->size(); ++i {
            var *s? = unwrap!(r.cell)->get(i)
            if s != &null && NameLookup::is_specialization(s) && (any || unwrap!(s)->is_poisoned()) {
                return true
            }
        }

        return false
    }

    /// `L<i32>` as the qualifier of a member type: the type of Kairo generic
    /// record `d` at `seg`'s arguments: its registry instance when they
    /// are concrete (so the instance is the one every other spelling of
    /// `L<i32>` names), the dependent record otherwise. Null when `d` is
    /// not a Kairo generic record (an alias, an interface, a foreign
    /// template: their old paths apply).
    priv fn _kairo_instance_of(self,
                               ct:  *ChainType,
                               d:   *Decl?,
                               seg: *ChainType::ChainSegment) -> *Type? {
        if d == &null
            || !(isa<Declarations::ClassDecl>(d)
                || isa<Declarations::StructDecl>(d)
                || isa<Declarations::UnionDecl>(d)
                || isa<Declarations::EnumDecl>(d)) {
            return &null
        }

        var *canon? = NameLookup::representative(d)
        var gps     = decl_generic_params(canon)
        // `Plain<i8>::K`, `S<i8>::In` with a record that takes no list,
        // Kairo's or imported: R032E here, else the walk marks the chain
        // dependent and it reaches the backend unresolved
        if gps.size() == 0 {
            self._check_arity(canon, gps, seg, ct)
            return &null
        }

        if MemberLookup::primary_is_imported(canon) {
            return &null
        }

        if !self._check_arity(canon, gps, seg, ct) {
            return &null
        }

        var args: [*Type]
        if !self._collect_args(seg, ct, canon, gps, &args) {
            return &null
        }

        for var i: usize = 0; i < args.size(); ++i {
            if args[i]->is_open_arg() || args[i]->is_instantiation_dependent() {
                return self.sc->types->record(canon, unsafe &args)
            }
        }

        var *e? = GenericArgs::instance(self.sc, canon, unsafe &args)

        if e == &null {
            return &null
        }

        self._instance_named(unwrap!(e), seg->range, true)
        return self.sc->types->record(e->decl, unsafe &args)
    }

    /// Registry instance `e` is written at `at`, as a type or (`member`) as
    /// the qualifier of a member type (`Amb<*i32, *i8>::Left`). Its
    /// selection's report (an ambiguity, an undecided clause) goes to the
    /// first written mention, either kind. A selection that waits on a
    /// conformance is recorded at the mention, for the report when the
    /// real answer differs; a qualifier also records one another mention
    /// already read on an assumed answer, since the member read next takes
    /// that answer too.
    priv fn _instance_named(self, e: *InstanceEntry, at: SourceRange, member: bool) {
        // The null tests first: this runs at every generic mention, and
        // only a rare entry has a selection to report.
        if e->ambiguous_a != &null || e->undecided != &null {
            self.report_selection(e, at)
        }

        if e->pending || (member && e->provisional) {
            self.sc->note_early_partial(e, at)
        }
    }

    /// # Associated types (interfaces.md, Associated Types)

    /// The associated type whose DEFAULT is being resolved right now, or
    /// null: the order rule (a default sees only associated types declared
    /// before it) is checked against it.
    priv var _assoc_default: *Declarations::TypeAliasDecl? = null

    /// `Self::Node` (or bare `Node`) naming associated type `td`: the
    /// abstract AssocType over the innermost Self, which must be an
    /// interface; outside one there is no Self for it to belong to.
    priv fn _assoc_in_iface(self,
                            ct:  *ChainType,
                            td:  *Declarations::TypeAliasDecl,
                            seg: *ChainType::ChainSegment) -> *Type? {
        var nm = self.sc->ctx->get_spelling(td->name)
        // A generic associated type is named with its arguments
        // (`Self::Map<K>`), exactly its own arity.
        if !self._check_arity(td, td->generic_params, seg, ct) {
            return &null
        }

        var gargs: [*Type]
        if td->generic_params.size() > 0 {
            if !self._collect_args(seg, ct, td, td->generic_params, &gargs) {
                ct->poison()
                return &null
            }
        }

        var *self_t?        = canon_unqual(self._current_self())
        var *sd?            = self._self_decl_of(self_t)
        var sdp:     *Decl? = null
        if sd != &null {
            sdp = NameLookup::representative(decl_pattern(sd))
        }

        if sdp == &null || !isa<Declarations::InterfaceDecl>(sdp) {
            var home: *Decl? = null
            if td->semantic_dc != &null {
                home = (unwrap!(td->semantic_dc))->owner_decl()
            }

            var hn = "its interface"
            if home != &null && isa<Declarations::InterfaceDecl>(home) {
                hn = self.sc->ctx->get_spelling(
                    cast<Declarations::InterfaceDecl>(home)->name,
                )
            }

            var b = self.sc->diag->report(
                DiagID::R065E,
                seg->range.start,
                f"associated type '{nm}' of '{hn}' is named outside the interface; name it through a type parameter bounded by '{hn}' ('T::{nm}')",
            )

            b.first(seg->range)
            b.note(td->range.start, declared_here())->child_first(td->range)
            b.emit()
            ct->poison()
            return &null
        }

        // The order rule: a default sees only associated types declared
        // before it (so no cycle can form), and never itself.
        var *cur? = self._assoc_default
        if cur != &null && td->semantic_dc == cur->semantic_dc && !self._declared_before(td, cur) {
            var cn = self.sc->ctx->get_spelling(cur->name)
            var b = self.sc->diag->report(
                DiagID::R066E,
                seg->range.start,
                f"the default of associated type '{cn}' names '{nm}', which is not declared before it; defaults resolve in declaration order",
            )

            b.first(seg->range)
            b.note(td->range.start, named_declared_here(nm))->child_first(
                td->range,
            )

            b.emit()
            ct->poison()
            return &null
        }

        // A derived interface's default for an inherited associated type
        // (`type Node = i64` in `interface D derives G`) is G's Node, not a
        // second one: one entity, one canonical.
        var *req  = td
        var *inh? = self._inherited_assoc(td, 0)
        if inh != &null {
            req = inh
        }

        var tu   = TypeUtil(self.sc)
        var *ai? = tu.assoc_iface(self_t, req)
        if ai == &null {
            ai = self._declaring_through(self_t, req, 0)
        }

        if ai == &null {
            self._assoc_inherited_generic(ct, req, seg->range)
            return &null
        }

        self._mark_dependent(ct)
        return Substitution(self.sc).assoc_type(self_t, ai, req, unsafe &gargs)
    }

    /// The instance of requirement `req`'s declaring interface that
    /// interface type `q` reaches it through, its `derives` edges read
    /// through q's arguments hop by hop (`IntSource` -> `Source<i32>`,
    /// `Wrapped<i8>` -> `Source<i8>`), or null. Walked here rather than read
    /// off the composed list: T resolves an interface's own requirements
    /// before InterfaceComposition has composed it.
    priv fn _declaring_through(self, q: *Type?, req: *Decl?, depth: u32) -> *Type? {
        if q == &null || req == &null || req->semantic_dc == &null || depth > 32 {
            return &null
        }

        var *home? = NameLookup::representative(
            (unwrap!(req->semantic_dc))->owner_decl(),
        )

        var *qr? = canon_unqual(q)
        if !isa_and_present<RecordType>(qr) {
            return &null
        }

        var qd: *Declarations::InterfaceDecl? = dyn_cast_if_present<Declarations::InterfaceDecl>(
            NameLookup::representative(decl_pattern(cast<RecordType>(unwrap!(qr))->decl)),
        )

        if qd == &null {
            return &null
        }

        if unwrap!(qd) == home {
            return qr
        }

        for var k: usize = 0; k < qd->derives_list.size(); ++k {
            var *e = qd->derives_list.get(k)
            if is_null_addr(e) || is_null_addr(e->base) {
                continue
            }

            self._resolve_base(qd, e)
            if e->base->canonical == &null {
                continue
            }

            var *bt? = canon_unqual(e->base->canonical)
            if unwrap!(bt)->is_dependent() {
                var ded = Deduction(self.sc, &null)
                ded.bind_own(qr)
                var *sb? = ded.substitute(bt)
                if sb != &null {
                    bt = canon_unqual(sb)
                }
            }

            var *r? = self._declaring_through(bt, req, depth + 1)
            if r != &null {
                return r
            }
        }

        return &null
    }

    /// An associated type inherited from a GENERIC interface: its interface's
    /// arguments as the deriving one sees them are not computed yet.
    priv fn _assoc_inherited_generic(self,
                                     ct: *ChainType,
                                     td: *Declarations::TypeAliasDecl,
                                     at: SourceRange) {
        var nm = self.sc->ctx->get_spelling(td->name)
        var b = self.sc->diag->report(
            DiagID::SC116E,
            at.start,
            f"associated type '{nm}' is inherited from a generic interface, which is not supported yet",
        )

        b.first(at)
        b.note(DiagCode(DiagID::SC116N), td->range.start, declared_here())->child_first(
            td->range,
        )

        b.emit()
        ct->poison()
    }

    /// The associated type an interface's `type Node ...` redeclares: the
    /// one a base interface declares under that name (interfaces.md,
    /// "Associated types and inheritance"), or null.
    /// `depth` is the hops already taken through _find_assoc, so its limit
    /// holds over a cycle of redeclarations.
    priv fn _inherited_assoc(self,
                             td:    *Declarations::TypeAliasDecl?,
                             depth: u32) -> *Declarations::TypeAliasDecl? {
        if td == &null || !td->is_associated || td->semantic_dc == &null {
            return &null
        }

        var *id? = dyn_cast_if_present<Declarations::InterfaceDecl>(
            (unwrap!(td->semantic_dc))->owner_decl(),
        )

        if id == &null {
            return &null
        }

        var imm = self._name_imm(td->name)
        if imm == u32::MAX {
            return &null
        }

        var sp = self.sc->ctx->get_spelling(td->name)
        for var k: usize = 0; k < id->derives_list.size(); ++k {
            var *e = id->derives_list.get(k)
            if is_null_addr(e) || is_null_addr(e->base) {
                continue
            }

            self._resolve_base(id, e)
            if e->base->canonical == &null {
                continue
            }

            var *bt? = canon_unqual(e->base->canonical)
            if !isa_and_present<RecordType>(bt) {
                continue
            }

            var *bd? = dyn_cast_if_present<Declarations::InterfaceDecl>(
                NameLookup::representative(
                    decl_pattern(cast<RecordType>(unwrap!(bt))->decl),
                ),
            )

            var *inh? = self._find_assoc(bd, imm, sp, depth)
            if inh != &null {
                return inh
            }
        }

        return &null
    }

    /// `type Node = X` in `interface D derives G` where G declares Node: a
    /// derived interface gives an inherited associated type a default
    /// (interfaces.md, "Associated types and inheritance"). It is not a
    /// second Node: InterfaceComposition merges it into G's requirement as
    /// that requirement's default, every `Self::Node` names G's
    /// (_assoc_in_iface), and Substitution::assoc_witness takes the default
    /// from the interface a conformer declares. Anything else written there
    /// is an error at the redeclaration: no default (it would only restate
    /// the requirement), its own bounds (they would not be G's), a default
    /// G already gives ("may not change a default that is already given").
    priv fn _redeclares_inherited_assoc(self, td: *Declarations::TypeAliasDecl) -> bool {
        var *inh? = self._inherited_assoc(td, 0)
        if inh == &null {
            return false
        }

        var sp = self.sc->ctx->get_spelling(td->name)
        // One inherited from a GENERIC interface (`interface IntSource
        // derives Source<i32> { type Item = Cell }`) is the same: its uses
        // are declared at the instance the derived interface names
        // (_declaring_through), and the default is taken by the same rule.
        var why = ""
        if td->aliased == &null {
            why = f"'{sp}' is inherited; a derived interface may only give it a default ('type {sp} = ...')"
        } else if td->requires_clause != &null {
            why = f"'{sp}' is inherited with its bounds; a derived interface may give it a default but not bounds of its own"
        } else if inh->aliased != &null {
            why = f"'{sp}' already has a default where it is declared; a derived interface may not change it"
        }

        if why.size() == 0 {
            return false
        }

        var b = self.sc->diag->report(
            DiagID::SC170E,
            td->name.range.start,
            why.copy(),
        )

        b.first(td->name.range)
        b.note(
            inh->range.start,
            "the inherited associated type is declared here",
        )->child_first(inh->range)

        // Restating it, or restating a default it has: the line says nothing
        // the inherited declaration does not, or contradicts it.
        if td->aliased == &null || inh->aliased != &null {
            b.remove(td->range, f"remove this redeclaration of '{sp}'")
        }

        b.emit()
        td->poison()
        return true
    }

    /// `a` is declared strictly before `b` in their (one) interface body.
    priv fn _declared_before(self,
                             a: *Declarations::TypeAliasDecl,
                             b: *Declarations::TypeAliasDecl) -> bool {
        if a == b {
            return false
        }

        var *dc? = b->semantic_dc
        if dc == &null {
            return false
        }

        for var i: usize = 0; i < dc->dc_decls.size(); ++i {
            var *d = *dc->dc_decls.get(i)
            if d == a {
                return true
            }

            if d == b {
                return false
            }
        }

        return false
    }

    /// `T::Node` (segment `i` names Node) on generic parameter `gp` of
    /// `owner`: resolved through T's interface bounds, or diagnosed. False
    /// for the cases that keep the old deferral: a `: type` parameter (C++
    /// checks each instance) and one with a `derives` bound (a C++ base
    /// class's nested type is C++'s to find).
    priv fn _assoc_through_param(self,
                                 ct:    *ChainType,
                                 gp:    *Declarations::GenericParamDecl,
                                 owner: *Decl?,
                                 i:     usize) -> bool {
        if gp->kind_bound == Declarations::GenericParamKindBound::Duck {
            return false
        }

        var conj: [*ConstraintExpr]
        if owner != &null {
            self._param_conjuncts(decl_requires_clause(owner), gp, owner, &conj)
        }

        var bounds = llvm::SmallVector<*ConstraintExpr, 2>()
        for var k: usize = 0; k < conj.size(); ++k {
            if conj[k]->is_derives() {
                return false
            }

            bounds.push_back(conj[k])
        }

        // The bound table is ConstraintExtraction's, after T: read the
        // clause, resolving each bound on demand.
        var btys = llvm::SmallVector<*Type, 2>()
        for var k: usize = 0; k < bounds.size(); ++k {
            var *c = bounds[k]
            if is_null_addr(c->rhs) {
                continue
            }

            if !self.sc->rstate.type_done(c->rhs) {
                self.dispatch_type(c->rhs)
            }

            if c->rhs->canonical != &null {
                btys.push_back(unwrap!(canon_unqual(c->rhs->canonical)))
            }
        }

        var *base? = self.sc->types->generic_param(
            owner,
            gp->index,
            gp->is_pack,
        )

        return self._assoc_through(
            ct,
            base,
            self.sc->ctx->get_spelling(gp->name),
            Slice<const *ConstraintExpr>(bounds.data(), bounds.size()),
            Slice<const *Type>(btys.data(), btys.size()),
            gp->range,
            i,
        )
    }

    /// `H::A::B...` from segment `i` on, for a dependent head `base` (a
    /// bounded parameter, or an associated type already formed) spelled
    /// `hname`, whose bounds are `btys` (written as `bexprs`, for the
    /// notes; `decl_at` is the head's declaration). Each segment names an
    /// associated type one of the current head's bounds declares, and the
    /// type it names is the head for the next: `T::Item::Inner` is Inner
    /// through Item's own bounds, read through `T::Item` (one rule,
    /// Substitution::bound_ifaces, at every depth). A generic one takes its
    /// arguments (`T::Map<K>`). Always true: resolved or diagnosed.
    priv fn _assoc_through(self,
                           ct:             *ChainType,
                           base_in:        *Type?,
                           const hname_in: string,
                           bexprs_in:      [const *ConstraintExpr;],
                           btys_in:        [const *Type;],
                           decl_at_in:     SourceRange,
                           i0:             usize) -> bool {
        var *base?                    = base_in
        var hname                     = hname_in.copy()
        var bexprs: [*ConstraintExpr]
        for var k: usize = 0; k < bexprs_in.size(); ++k {
            bexprs.push((bexprs_in)[k])
        }

        var btys: [*Type]
        for var k: usize = 0; k < btys_in.size(); ++k {
            btys.push((btys_in)[k])
        }

        var decl_at                                   = decl_at_in
        var head_assoc: *Declarations::TypeAliasDecl? = null
        for var i: usize = i0; i < ct->segments.size(); ++i {
            var *seg = ct->segments.get(i)
            if is_null_addr(seg) || is_null_addr(seg->name) {
                ct->poison()
                return true
            }

            var simm = self._name_imm(seg->name->name)
            if simm == u32::MAX {
                ct->poison()
                return true
            }

            var sspell = self.sc->ctx->get_spelling(seg->name->name)

            // Every bound declaring the name; one entity found twice (a bound
            // and an interface deriving it) is one hit.
            var hit:       *Declarations::TypeAliasDecl? = null
            var hit_iface: *Type?                        = null
            for var k: usize = 0; k < btys.size(); ++k {
                var *bt = btys[k]
                if !isa<RecordType>(bt) {
                    continue
                }

                var *bd? = dyn_cast_if_present<Declarations::InterfaceDecl>(
                    NameLookup::representative(
                        decl_pattern(cast<RecordType>(bt)->decl),
                    ),
                )

                if bd == &null {
                    continue
                }

                var *td? = self._find_assoc(bd, simm, sspell, 0)
                if td == &null {
                    continue
                }

                if hit == &null {
                    hit       = td
                    hit_iface = bt
                    continue
                }

                if NameLookup::representative(td) == NameLookup::representative(
                    hit,
                ) {
                    continue
                }

                // interfaces.md, Name collisions between bounds: two bounds'
                // `Node`s are different types, and T::Node names neither.
                var b = self.sc->diag->report(
                    DiagID::R028E,
                    seg->name->range.start,
                    f"'{hname}::{sspell}' is ambiguous: more than one bound of '{hname}' declares an associated type '{sspell}'",
                )

                b.first(seg->name->range)
                b.note(
                    DiagCode(DiagID::R028N),
                    hit->range.start,
                    "one is declared here",
                )->child_first(hit->range)

                b.note(
                    DiagCode(DiagID::R028N),
                    td->range.start,
                    "another is declared here",
                )->child_first(td->range)

                b.emit()
                ct->poison()
                return true
            }

            if hit == &null {
                var b = self.sc->diag->report(
                    DiagID::R025E,
                    seg->name->range.start,
                    f"no associated type named '{sspell}' in the bounds of '{hname}'",
                )

                b.first(seg->name->range)
                if bexprs.size() == 0 {
                    if head_assoc == &null {
                        b.note(
                            decl_at.start,
                            f"'{hname}' has no interface bound; a generic body may use only what its bounds declare",
                        )->child_first(decl_at)
                    } else {
                        b.note(
                            decl_at.start,
                            f"'{hname}' is declared with no bound; add 'impl <Interface>' to give it associated types",
                        )->child_first(decl_at)
                    }
                } else {
                    for var k: usize = 0; k < bexprs.size(); ++k {
                        b.note(bexprs[k]->range.start, "bound here")->child_first(
                            bexprs[k]->range,
                        )
                    }
                }

                b.emit()
                ct->poison()
                return true
            }

            // A generic associated type takes exactly its own arity, and a
            // plain one none (GenericArgs' arity error, as any template).
            if !self._check_arity(hit, hit->generic_params, seg, ct) {
                return true
            }

            var args: [*Type]
            if hit->generic_params.size() > 0 {
                if !self._collect_args(seg, ct, hit, hit->generic_params, &args) {
                    ct->poison()
                    return true
                }
            }

            seg->resolved_decl = hit
            var tu   = TypeUtil(self.sc)
            var *ai? = tu.assoc_iface(hit_iface, hit)

            // Inherited from a GENERIC interface: its instance as the bound
            // sees it, walked on the derives edges (T runs before
            // InterfaceComposition composes the lists).
            if ai == &null {
                ai = self._declaring_through(hit_iface, hit, 0)
            }

            if ai == &null {
                self._assoc_inherited_generic(ct, hit, seg->range)
                return true
            }

            // Its bounds are the next head's, so its clause must be resolved
            // before the type is formed (the bound cache is filled then).
            self._ready_assoc_clause(hit)
            var *at? = Substitution(self.sc).assoc_type(
                base,
                ai,
                hit,
                unsafe &args,
            )

            seg->resolved_type = at
            if i + 1 == ct->segments.size() {
                self._mark_dependent(ct)
                ct->canonical = at
                return true
            }

            // The next segment is a member of `at`: what its own bounds
            // declare, read through what it was reached by.
            base  = at
            hname = TypeUtil(self.sc).str(at)
            bexprs.clear()
            TypeUtil(self.sc).assoc_own_bounds(hit, &bexprs)
            btys       = Substitution(self.sc).bound_ifaces(unwrap!(at))
            decl_at    = hit->range
            head_assoc = hit
        }

        return true
    }

    /// Associated types whose clause _ready_assoc_clause is resolving: a
    /// clause that reaches its own associated type through a member
    /// (`type Item impl P<Self::Item::X>`) sees it unresolved, not again.
    priv var _readying: [*Declarations::TypeAliasDecl]

    /// Resolve associated type `ta`'s own clause now, in its declaration
    /// scope, if the walk has not reached it yet: its bounds are what a
    /// member named through it (`T::Item::Inner`) is looked up in. An
    /// imported one is already resolved (its TU's T ran first).
    priv fn _ready_assoc_clause(self, ta: *Declarations::TypeAliasDecl?) {
        if ta == &null || ta->requires_clause == &null || self._foreign(ta) {
            return
        }

        var cs: [*ConstraintExpr]
        TypeUtil(self.sc).impl_conjuncts(ta->requires_clause, &cs)
        var todo = false
        for var k: usize = 0; k < cs.size(); ++k {
            if !is_null_addr(cs[k]->rhs) && !self.sc->rstate.type_done(cs[k]->rhs) {
                todo = true
            }
        }

        if !todo {
            return
        }

        for var k: usize = 0; k < self._readying.size(); ++k {
            if self._readying[k] == ta {
                return
            }
        }

        self._readying.push(ta)
        var sv = self._enter_decl_scope(ta)
        for var k: usize = 0; k < ta->generic_params.size(); ++k {
            self.dyn()->dispatch_decl(*ta->generic_params.get(k))
        }

        ta->requires_clause = self.dyn()->dispatch_expr(ta->requires_clause)
        self._leave_decl_scope(&sv)
        self._readying.pop()
    }

    /// The `impl` / `derives` conjuncts of `e` that constrain `gp`, in
    /// clause order (RequiresDesugar hoisted the inline bounds in).
    /// ConstraintExtraction's partition, read early: it runs after T.
    priv fn _param_conjuncts(self,
                             e:     *Expr?,
                             gp:    *Declarations::GenericParamDecl,
                             owner: *Decl?,
                             out:   *[*ConstraintExpr]) {
        if e == &null {
            return
        }

        if e->kind == ExprKind::BinaryOperatorExpr {
            var *b = cast<BinaryOperatorExpr>(e)
            if b->op_token.kind == TokenKind::OpAmpAmp || b->op_token.kind == TokenKind::KwAnd {
                self._param_conjuncts(b->lhs, gp, owner, out)
                self._param_conjuncts(b->rhs, gp, owner, out)
            }

            return
        }

        if e->kind != ExprKind::ConstraintExpr {
            return
        }

        var *c   = cast<ConstraintExpr>(e)
        var *id? = dyn_cast<NamedIdentExpr>(c->lhs)
        if id == &null {
            return
        }

        if id->resolved_decl == gp {
            out->push(c)
            return
        }

        // The clause is the OWNER's (its representative's), whose parameter
        // objects need not be the ones the walk is in (another redecl's):
        // the same position among the owner's own parameters is the same T.
        var *g2? = dyn_cast_if_present<Declarations::GenericParamDecl>(
            id->resolved_decl,
        )

        if g2 == &null || g2->index != gp->index || owner == &null {
            return
        }

        var gps = decl_generic_params(owner)
        for var i: usize = 0; i < gps.size(); ++i {
            if gps[i] == g2 {
                out->push(c)
                return
            }
        }
    }

    /// Associated type `imm` declared by interface `id` or one it derives
    /// (its bases' already-resolved types), or null.
    priv fn _find_assoc(self,
                        id:             *Declarations::InterfaceDecl?,
                        imm:            u32,
                        const spelling: string,
                        depth:          u32) -> *Declarations::TypeAliasDecl? {
        if id == &null || depth > 32 {
            return &null
        }

        var r = self.sc->lookup.in_context(id, DeclName::ident(imm), spelling)

        if r.found() {
            for var k: usize = 0; k < unwrap!(r.cell)->size(); ++k {
                var *ta? = dyn_cast_if_present<Declarations::TypeAliasDecl>(
                    unwrap!(r.cell)->get(k),
                )

                if ta == &null || !ta->is_associated {
                    continue
                }

                // A derived interface's `type Node = X` is the base's Node
                // with a default (_redeclares_inherited_assoc): the entity,
                // and its bounds, are the base's.
                var *inh? = self._inherited_assoc(ta, depth + 1)
                if inh != &null {
                    return inh
                }

                return ta
            }
        }

        for var k: usize = 0; k < id->derives_list.size(); ++k {
            var *e = id->derives_list.get(k)
            if is_null_addr(e) || is_null_addr(e->base) || e->base->canonical == &null {
                continue
            }

            var *bt? = canon_unqual(e->base->canonical)
            if !isa_and_present<RecordType>(bt) {
                continue
            }

            var *bd? = dyn_cast_if_present<Declarations::InterfaceDecl>(
                NameLookup::representative(
                    decl_pattern(cast<RecordType>(unwrap!(bt))->decl),
                ),
            )

            var *f? = self._find_assoc(bd, imm, spelling, depth + 1)
            if f != &null {
                return f
            }
        }

        return &null
    }

    /// An implicit instantiation M2 has not filled: empty table, empty base
    /// list. Its names live on `instantiated_from` until then.
    priv fn _is_unfilled_instance(self, d: *Decl) -> bool {
        return MemberLookup::unfilled(d)
    }

    /// The registry instance a middle segment `Foo<Args>` names, when Foo is
    /// an IMPORTED template and every arg is concrete; null otherwise (a
    /// Kairo primary, or a dependent arg: both M2's). Arity and arg errors
    /// are diagnosed here and poison `ct`.
    priv fn _foreign_instance_of(self,
                                 ct:  *ChainType,
                                 d:   *Decl?,
                                 seg: *ChainType::ChainSegment) -> *Decl? {
        if d == &null || isa<Declarations::TypeAliasDecl>(d) {
            return &null
        }

        var *canon? = NameLookup::representative(d)
        if !MemberLookup::primary_is_imported(canon) {
            return &null
        }

        var gps = decl_generic_params(canon)
        if gps.size() == 0 {
            return &null
        }

        if !self._check_arity(canon, gps, seg, ct) {
            return &null
        }

        var args: [*Type]
        if !self._collect_args(seg, ct, canon, gps, &args) {
            return &null
        }

        for var i: usize = 0; i < args.size(); ++i {
            if args[i]->is_open_arg() || args[i]->is_instantiation_dependent() {
                return &null
            }
        }

        var *e? = GenericArgs::instance(self.sc, canon, unsafe &args)

        if e == &null {
            return &null
        }

        seg->resolved_type = self.sc->types->record(e->decl, unsafe &args)
        return e->decl
    }

    /// A cell in TYPE position: functions/vars are not types, and two type
    /// decls under one name are a redefinition N already reported. Collapse a
    /// redecl chain to its canonical (definition) link.
    priv fn _pick_type_candidate(self, r: SemaLookupResult, at: *NamedIdentExpr) -> *Decl? {
        var best: *Decl? = null
        var spec: *Decl? = null
        for var i: usize = 0; i < unwrap!(r.cell)->size(); ++i {
            var *d? = unwrap!(r.cell)->get(i)
            if d == &null {
                continue
            }

            if !decl_heads_type(d) {
                continue
            }

            if NameLookup::is_specialization(d) {
                if spec == &null {
                    spec = d
                }

                continue // never the answer to a NAME; M1 pairs it with the primary.
            }

            var *rep? = NameLookup::representative(d)
            if best == &null {
                best = rep
                continue
            }

            if best != rep { // N(a) diagnosed the redefinition; pick the first.
                break
            }
        }

        if best == &null && spec != &null {
            // One fault, one error (GH#75): the specialization's own R042E
            // (_primary_of_spec) or this one, whichever is met first; the
            // reporter poisons the specialization.
            if spec->is_poisoned() {
                return &null
            }

            spec->poison()
            var nm = self.sc->ctx->get_spelling(at->name)
            self.sc->diag->report(
                DiagID::R042E,
                at->range.start,
                f"'{nm}' has a specialization but no primary template in scope",
            ).first(at->range)->note(
                DiagCode(DiagID::R042N),
                spec->range.start,
                "specialization declared here",
            )->child_first(spec->range)->emit()
            return &null
        }

        if best == &null {
            GenericArgs(self.sc).not_a_type(
                self.sc->ctx->get_spelling(at->name),
                at->range,
                unwrap!(r.cell->get(0)),
            )

            return &null
        }

        return best
    }

    /// "did you mean" for the unknown type name `nm` at `at`, looked up from
    /// `from`: the local types, innermost first, then each enclosing
    /// scope's table, the out-of-line definition's own file and the
    /// imports, types only (NameSuggester); an exact match in a file reached
    /// through the imports suggests importing it.
    priv fn _suggest_type(self,
                          b:        *DiagBuilder,
                          const nm: string,
                          from:     *DeclContext?,
                          at:       SourceRange) {
        var ns = NameSuggester(nm, SuggestWant::Type)
        var nl = self.ltypes.size()
        for var i: usize = 0; i < nl; ++i {
            var *frame = &self.ltypes[nl - 1 - i]
            for var k: usize = 0; k < frame->names.size(); ++k {
                ns.offer_decl(
                    self.sc->imm_table()->get_ident(frame->names[k]),
                    frame->decls[k],
                    i,
                    "",
                )
            }
        }

        var depth               = nl
        var dc:   *DeclContext? = from
        while dc != &null {
            ns.offer_table(dc, depth)
            depth += 1
            dc = dc->dc_parent
        }

        dc = self._ool_lexical
        while dc != &null {
            ns.offer_table(dc, depth)
            depth += 1
            dc = dc->dc_parent
        }

        ns.offer_overlay(self.sc->tu, depth)
        ns.offer_unimported(self.sc, self._reached.of(self.sc))
        ns.emit(self.sc, b, at)
    }

    /// qualified_head for `ct`'s first `n` names, recorded for R079W: the
    /// module path as written and what shortening it to the module's own
    /// name deletes (T asks only for a head nothing else names, so that
    /// name is a type's only when the file declares one, which the lint's
    /// file-scope check sees). Every file of a module several files pin
    /// goes into `mods`, which the walk searches as one module.
    priv fn _qualified_type_head(self,
                                 ct:          *ChainType,
                                 n:           usize,
                                 @inout mods: [*DeclContext]) -> QualifiedHead {
        var segs: [string]
        for var i: usize = 0; i < n; ++i {
            var *seg = ct->segments.get(i)
            if is_null_addr(seg) || is_null_addr(seg->name) {
                break
            }

            segs.push(self.sc->ctx->get_spelling(seg->name->name))
        }

        var q = qualified_head(self.sc, segs)
        if q.decl == &null {
            return q
        }

        report_pinned_place(self.sc, q, ct->segments.get(0)->name->range)
        if q.decls.size() > 1 {
            var have = llvm::DenseSet<u64>()
            for *d in q.decls {
                NameLookup::module_scopes_once(*d, &have, &mods)
            }
        }

        var *seg0 = ct->segments.get(0)
        var u     = QualifiedUse{}
        u.origin = q.origin
        u.at     = seg0->name->range
        if q.count > 1 {
            var *last = ct->segments.get(q.count - 1)
            u.at.end = last->name->range.end
            u.cut = SourceRange(
                seg0->name->range.start,
                last->name->range.start,
            )
        }

        self.sc->lookup.qualified_uses.push(u)
        return q
    }

    /// Append the scope of every decl in `r`'s cell when ALL of them are
    /// modules (`mods` in the qualified walk); append nothing otherwise.
    priv fn _append_module_scopes(self, r: SemaLookupResult, @inout out: [*DeclContext]) {
        if !r.found() {
            return
        }

        for var i: usize = 0; i < unwrap!(r.cell)->size(); ++i {
            if !isa_and_present<Declarations::ModuleDecl>(unwrap!(r.cell)->get(i)) {
                return
            }
        }

        // Each entry's whole reopening ring, deduped: `Util::SomeType` must
        // see a type declared in any `module Util { }` block, not only the
        // one the cell's entry is.
        // Entries of one ring all expand to the same scopes, so a ring is
        // expanded once per cell: the repeat calls were pure re-walks.
        var heads: [*Decl]
        for var i: usize = 0; i < unwrap!(r.cell)->size(); ++i {
            var *head = unsafe (cast<Declarations::ModuleDecl>(unwrap!(r.cell->get(i)))->first_decl() as *Declarations::ModuleDecl)
            var done = false
            for var j: usize = 0; j < heads.size(); ++j {
                if heads[j] == head {
                    done = true
                    break
                }
            }

            if done {
                continue
            }

            heads.push(head)
            NameLookup::module_scopes(unwrap!(r.cell)->get(i), &out)
        }
    }

    /// The DeclContext a `::` step looks INTO. Aliases are expanded first
    /// (NameLookup::context_of returns null for them on purpose; expansion is
    /// T's job and this is where it happens).
    ///
    /// Every `::` step in type position comes through here: an alias
    /// target, a generic argument, a bare `X::Y` in a signature, so this is
    /// the one place a foreign shell is filled before its table is read
    /// (MemberLookup::ensure_filled; a failed fill leaves the table empty and
    /// the step misses as it always did).
    /// Set by _in_bases when two bases of the class it was asked about hold
    /// different entities under the name: the entities and the bases they
    /// were found in. Reported by _report_base_ambiguity.
    priv var _amb_first:       *Decl? = null
    priv var _amb_second:      *Decl? = null
    priv var _amb_first_base:  *Type? = null
    priv var _amb_second_base: *Type? = null

    /// `cd`'s nested name `simm` through its base classes, depth-first in
    /// declaration order, as a member named in an expression is found. A
    /// type found by two paths is one entity; two different entities found
    /// through two bases are ambiguous, as in C++ ([class.member.lookup]):
    /// the first is returned and the _amb_ fields name both. `of` is the
    /// type `cd` was named as (`Der<i32>`), or null: a base is read through
    /// its arguments (Substitution::base_through), and `via` receives the
    /// base the name was found in, at those arguments, so the result is
    /// read through it too. Bounded so a malformed cycle cannot spin.
    priv fn _in_bases(self,
                      cd:             *Declarations::ClassDecl,
                      of:             *Type?,
                      simm:           u32,
                      const spelling: string,
                      depth:          u32,
                      via:            *[*Type]) -> SemaLookupResult {
        var none = SemaLookupResult::not_found()
        if depth > 32 {
            return none
        }

        if depth == 0 {
            self._amb_first  = &null
            self._amb_second = &null
        }

        var found              = none
        var found_via: [*Type]
        var found_bc:  *Type?  = null
        for var i: usize = 0; i < cd->derives_list.size(); ++i {
            var *e = cd->derives_list.get(i)
            if is_null_addr(e) || is_null_addr(e->base) {
                continue
            }

            self._resolve_base(cd, e)
            var *bc? = canon_unqual(e->base->canonical)
            if of != &null {
                var *h? = Substitution(self.sc).base_through(of, e)

                if h != &null {
                    bc = canon_unqual(h)
                }
            }

            if bc == &null || !isa<RecordType>(bc) {
                continue
            }

            var *bd? = cast<RecordType>(bc)->decl
            if bd == &null {
                continue
            }

            // An instance of a Kairo generic holds its member types on the
            // body its arguments select; an imported one is clang's to fill.
            MemberLookup::ensure_filled(self.sc, bd)
            var *body? = bd
            var *pat?  = decl_instantiated_from(bd)
            if pat != &null
                && decl_is_instance(bd)
                && !MemberLookup::primary_is_imported(
                    NameLookup::representative(pat),
                )
                && MemberLookup::unfilled(bd) {
                var *rb? = self.sc->record_body(bc)
                if rb != &null {
                    body = rb
                }
            }

            var hit           = none
            var path: [*Type]
            var *bdc?         = NameLookup::context_of(body)
            if bdc != &null {
                hit = self.sc->lookup.in_context(
                    bdc,
                    DeclName::ident(simm),
                    spelling,
                )

                if hit.found() {
                    path.push(bc)
                }
            }

            if !hit.found() && isa<Declarations::ClassDecl>(body) {
                hit = self._in_bases(
                    cast<Declarations::ClassDecl>(body),
                    bc,
                    simm,
                    spelling,
                    depth + 1,
                    &path,
                )
            }

            if !hit.found() {
                continue
            }

            if !found.found() {
                found     = hit
                found_via = path
                found_bc  = bc
                continue
            }

            var *a? = NameLookup::representative(unwrap!(found.cell)->get(0))
            var *b? = NameLookup::representative(unwrap!(hit.cell)->get(0))
            if a != b && self._amb_first == &null && !self._same_member_type(a, b) {
                self._amb_first       = unwrap!(found.cell)->get(0)
                self._amb_second      = unwrap!(hit.cell)->get(0)
                self._amb_first_base  = found_bc
                self._amb_second_base = bc
            }
        }

        for var k: usize = 0; k < found_via.size(); ++k {
            via->push(found_via[k])
        }

        return found
    }

    /// Two member types found through two bases name one type: a typedef
    /// of the other, or two typedefs of the same type (`typedef int T` in
    /// each base), which C++ does not call ambiguous.
    priv fn _same_member_type(self, a: *Decl?, b: *Decl?) -> bool {
        var *ta? = self._member_type_of(a)
        var *tb? = self._member_type_of(b)
        if ta != &null && tb != &null {
            return ta == tb && self._same_cxx_target(a, b)
        }

        return self._names_record(ta, b) || self._names_record(tb, a)
    }

    /// Two imported typedefs of one Kairo type also name one C++ type, when
    /// both come from one header set (whose canonical types are unique).
    /// Unknown counts as the same.
    priv fn _same_cxx_target(self, a: *Decl?, b: *Decl?) -> bool {
        if !isa_and_present<Declarations::TypeAliasDecl>(a)
            || !isa_and_present<Declarations::TypeAliasDecl>(b) {
            return true
        }

        var *da = cast<Declarations::TypeAliasDecl>(unwrap!(a))
        var *db = cast<Declarations::TypeAliasDecl>(unwrap!(b))
        if da->cxx_target == &null || db->cxx_target == &null || da->origin_set != db->origin_set {
            return true
        }

        return da->cxx_target == db->cxx_target
    }

    /// `t` is the record type of `d`.
    priv fn _names_record(self, t: *Type?, d: *Decl?) -> bool {
        if t == &null || !isa<RecordType>(t) || cast<RecordType>(t)->decl == &null {
            return false
        }

        return NameLookup::representative(cast<RecordType>(t)->decl) == d
    }

    /// The canonical type the member type `d` names, or null when it is no
    /// type or does not resolve.
    priv fn _member_type_of(self, d: *Decl?) -> *Type? {
        if d == &null {
            return &null
        }

        if isa<Declarations::TypeAliasDecl>(d) {
            var *t? = self._expand_alias(
                cast<Declarations::TypeAliasDecl>(d),
                d->range,
            )

            return if (t != &null) => (canon_unqual(t)) else => &null
        }

        return &null
    }

    /// The name `name` of `owner`, found by _in_bases, is ambiguous between
    /// two bases: the error names both, with a note at each declaration.
    /// False, and nothing said, when the last walk found no ambiguity.
    priv fn _report_base_ambiguity(self,
                                   ct:          *ChainType,
                                   name:        *NamedIdentExpr,
                                   const owner: string) -> bool {
        if self._amb_first == &null || self._amb_second == &null {
            return false
        }

        var tu  = TypeUtil(self.sc)
        var snm = self.sc->ctx->get_spelling(name->name)
        var b1  = tu.str(self._amb_first_base)
        var b2  = tu.str(self._amb_second_base)
        var b = self.sc->diag->report(
            DiagID::R028E,
            name->range.start,
            f"'{snm}' is ambiguous in '{owner}': its bases '{b1}' and '{b2}' both declare a member '{snm}'",
        )

        b.first(name->range)
        b.note(
            DiagCode(DiagID::R028N),
            self._amb_first->range.start,
            f"declared in '{b1}' here",
        )->child_first(self._amb_first->range)

        b.note(
            DiagCode(DiagID::R028N),
            self._amb_second->range.start,
            f"declared in '{b2}' here",
        )->child_first(self._amb_second->range)

        b.note(
            f"name it as '{b1}::{snm}' or '{b2}::{snm}', or declare '{snm}' in '{owner}'",
        )

        b.emit()
        self._amb_first  = &null
        self._amb_second = &null
        ct->poison()
        return true
    }

    priv fn _scope_of(self, d: *Decl?, at: SourceRange) -> *DeclContext? {
        if d == &null {
            return &null
        }

        if isa<Declarations::TypeAliasDecl>(d) {
            var *c? = canon_unqual(
                self._expand_alias(cast<Declarations::TypeAliasDecl>(d), at),
            )

            if c == &null {
                return &null
            }

            if !isa<RecordType>(c) {
                return &null
            }

            var *rd? = cast<RecordType>(c)->decl
            MemberLookup::ensure_filled(self.sc, rd)
            return NameLookup::context_of(rd)
        }

        MemberLookup::ensure_filled(self.sc, d)
        return NameLookup::context_of(d)
    }

    /// Turn the decl the final segment bound to into a canonical type,
    /// checking whatever the decl kind demands.
    priv fn _type_of_decl(self,
                          ct:     *ChainType,
                          d:      *Decl?,
                          gowner: *Decl?,
                          seg:    *ChainType::ChainSegment) -> *Type? {
        if d == &null {
            ct->poison()
            return &null
        }

        /// ### generic parameter
        if isa<Declarations::GenericParamDecl>(d) {
            var *gp = cast<Declarations::GenericParamDecl>(d)
            if ChainType::seg_has_arg_list(seg) {
                var nm = self.sc->ctx->get_spelling(gp->name)
                self.sc->diag->report(
                    DiagID::R032E,
                    seg->range.start,
                    f"generic parameter '{nm}' cannot itself take generic arguments",
                ).first(seg->range)->emit()
                ct->poison()
                return &null
            }

            // A value parameter as a generic argument (`Buf<N>`): the
            // parameter itself stands in, as a type parameter does.
            if gp->is_const_param && self._is_arg(ct) {
                self._mark_dependent(ct)
                return self.sc->types->generic_param(gowner, gp->index, false)
            }

            if gp->is_const_param {
                GenericArgs(self.sc).not_a_type(
                    self.sc->ctx->get_spelling(gp->name),
                    seg->range,
                    gp,
                )

                ct->poison()
                return &null
            }

            self._mark_dependent(ct)
            if gp->is_pack {
                ct->type_flags.set(Type::TypeFlags::ContainsUnexpandedPack)
            }

            return self.sc->types->generic_param(gowner, gp->index, gp->is_pack)
        }

        /// ### module: a scope, never a type
        if isa<Declarations::ModuleDecl>(d) {
            var nm = self.sc->ctx->get_spelling(
                cast<Declarations::ModuleDecl>(d)->name,
            )

            // `cxx` is the C++ std overlay, whose ONE member is `std`
            // (Compiler/Spec/Interop.md#ffi-imports). Naming it alone denotes nothing, and the
            // generic "is a module, not a type" leaves the reader guessing
            // which module and what to write instead.
            if self.sc->tu != &null && d == unwrap!(self.sc->tu)->cxx_module {
                self.sc->diag->report(
                    DiagID::R053E,
                    seg->range.start,
                    "'cxx' names the C++ std overlay; write `cxx::std`",
                ).first(seg->range)->emit()
                ct->poison()
                return &null
            }

            self.sc->diag->report(
                DiagID::R023E,
                seg->range.start,
                f"'{nm}' is a module, not a type",
            ).first(seg->range)->emit()
            ct->poison()
            return &null
        }

        /// ### associated type
        /// `Self::Node` / bare `Node` inside the interface. Never expanded:
        /// `aliased` is the DEFAULT, which only an explicit conformer takes;
        /// inside the interface the type is abstract.
        if isa<Declarations::TypeAliasDecl>(d)
            && cast<Declarations::TypeAliasDecl>(d)->is_associated {
            return self._assoc_in_iface(
                ct,
                cast<Declarations::TypeAliasDecl>(d),
                seg,
            )
        }

        /// ### alias
        if isa<Declarations::TypeAliasDecl>(d) {
            var *td = cast<Declarations::TypeAliasDecl>(d)
            var gps = td->generic_params
            if gps.size() > 0 {
                // Generic alias APPLICATION: the aliased body with the
                // arguments substituted in, so `Mat<i32>` of `type <T> Mat =
                // [[T]]` IS `[[i32]]`: the same canonical, the same
                // instance, as if written out. `Mat<U>` in a generic body is
                // `[[U]]`, dependent like any other use of U.
                if !self._check_arity(d, gps, seg, ct) {
                    return &null
                }

                var args: [*Type]
                if !self._collect_args(seg, ct, d, gps, &args) {
                    return &null
                }

                var *body? = self._expand_alias(td, seg->range)
                if body == &null
                    && (td->is_poisoned()
                        || self.sc->rstate.decl_state(td) == ResolveState::Errored) {
                    ct->poison()
                    return &null
                }

                var *applied? = self._apply_alias(td, gps, args, body)
                if applied != &null {
                    ct->type_flags.add_all(applied->type_flags)
                    return applied
                }

                // `type <T> Arr = [T; W]`, W undecided: the use waits with
                // the body and is resolved again after the fold.
                if body == &null && td->aliased != &null && unwrap!(td->aliased)->waits_for_fold() {
                    self._mark_waiting(ct)
                    return &null
                }

                // A body substitution cannot rewrite (a raw dependent
                // composite with no canonical): the use stays
                // instantiation-dependent, as every application was before.
                // Not an error.
                self._mark_inst_dependent(ct)
                return &null
            }

            if ChainType::seg_has_arg_list(seg) {
                var nm = self.sc->ctx->get_spelling(td->name)
                self.sc->diag->report(
                    DiagID::R032E,
                    seg->range.start,
                    f"type alias '{nm}' is not generic and takes no arguments",
                ).first(seg->range)->note(
                    DiagCode(DiagID::R032N),
                    td->range.start,
                    declared_here(),
                )->child_first(td->range)->emit()
                ct->poison()
                return &null
            }

            var *c? = self._expand_alias(td, seg->range)
            if c == &null {
                if td->is_poisoned()
                    || td->aliased == &null
                    || self.sc->rstate.decl_state(td) == ResolveState::Errored {
                    ct->poison()
                } else {
                    // Alias of a dependent type: inherit.
                    ct->type_flags.add_all(unwrap!(td->aliased)->type_flags)
                }
            }

            return c
        }

        /// ### nominal types
        var *canon? = NameLookup::representative(d)
        var gps     = decl_generic_params(canon)

        if !self._check_arity(canon, gps, seg, ct) {
            return &null
        }

        var args: [*Type]
        if !self._collect_args(seg, ct, canon, gps, &args) {
            return &null
        }

        var dep = ct->is_dependent() || ct->is_instantiation_dependent()
        for var i: usize = 0; i < args.size(); ++i {
            ct->type_flags.add_all(args[i]->type_flags)
            // `vector<Op>` / `[Op]` in L<T>'s body, Op being L<T>::Op, is a
            // pattern like `vector<T>`: an imported one could never be
            // filled (`size_type` stays an unmapped <ffi type>), a Kairo one
            // names an unbound T in its explicit instantiation.
            // Substitution forms the instance over L<i32>::Op.
            if args[i]->is_open_arg() || args[i]->is_instantiation_dependent() {
                dep = true
            }
        }

        // The Panic lang item (Compiler/Spec/Panic.md#the-result-type): the compiler forms every
        // instance; source names one only under the test hook, and then its
        // set is formed as the compiler forms one: canonical, and checked
        // for colliding type ids (PanicSets).
        var psets = PanicSets(self.sc)
        if psets.is_panic(unwrap!(canon)) {
            if !self.sc->opts.test_panic_type && !self.sc->g->is_builtin_fid(self.sc->ctx->fid) {
                var b = self.sc->diag->report(
                    DiagID::SC116E,
                    seg->range.start,
                    "a panic result type cannot be named yet; a panicking call is handled with 'try' or propagated",
                )

                b.first(
                    seg->range,
                    "'Panic' is the result type of a 'panic' function, written by the compiler",
                )

                b.note(
                    DiagCode(DiagID::SC116N),
                    unwrap!(canon)->range.start,
                    "the builtin result type, declared here",
                )->child_first(canon->range)
                b.emit()
                ct->poison()
                return &null
            }

            if !dep && psets.canonicalize(&args) && !psets.check_collisions(seg->range, args) {
                ct->poison()
                return &null
            }
        }

        // #12. A CONCRETE instance points at the decl that IS the instance:
        // the explicit spec if one was registered for these args, else the
        // implicit node minted on this first mention. A dependent use keeps
        // the primary (a pattern) and is deferred (#5).
        var *inst? = canon
        if !dep && gps.size() > 0 {
            var *e? = GenericArgs::instance(self.sc, canon, unsafe &args)

            if e != &null {
                inst = unwrap!(e->decl)
                self._instance_named(unwrap!(e), seg->range, false)
            }
        }

        var *rt? = self.sc->types->record(inst, unsafe &args)
        if psets.is_panic(unwrap!(canon)) && !dep {
            psets.note_formed(seg->range, rt)
        }

        return rt
    }

    /// `body` (an alias's canonical, over its own parameters) with `args`
    /// bound to them; null when substitution cannot say. A pack parameter
    /// takes every argument from its position on, as an instance's do
    /// (Substitution::bind_from_record). Both the alias and its
    /// representative own the parameters a redeclared alias's body names.
    priv fn _apply_alias(self,
                         td:         *Declarations::TypeAliasDecl,
                         gps:        FrozenList<*Declarations::GenericParamDecl>,
                         const args: [*Type],
                         body:       *Type?) -> *Type? {
        if body == &null {
            return &null
        }

        var ded    = Deduction(self.sc, &null)
        var owners = llvm::SmallVector<*Decl, 2>()
        owners.push_back(td)
        var *rep? = NameLookup::representative(td)

        if rep != td {
            owners.push_back(unwrap!(rep))
        }

        for var o: usize = 0; o < owners.size(); ++o {
            if !ded.bind_params(owners[o], gps, args) {
                return &null
            }
        }

        return ded.substitute(body)
    }

    /// # Generic arguments

    /// Arity against the primary's parameter list: at least the required
    /// count (no default, not a pack), at most the total unless a pack makes
    /// it unbounded. Named args are counted, not positioned: positioning is
    /// _collect_args' job.
    /// GenericArgs::check_arity, poisoning `ct` on a miss, and without a
    /// report for a `d` whose declaration is the error (decl_has_no_instance).
    priv fn _check_arity(self,
                         d:   *Decl?,
                         gps: FrozenList<*Declarations::GenericParamDecl>,
                         seg: *ChainType::ChainSegment,
                         ct:  *ChainType) -> bool {
        if decl_has_no_instance(d) {
            ct->poison()
            return false
        }

        var ga = GenericArgs(self.sc)
        if ga.check_arity(
            unwrap!(d),
            decl_name(d, self.sc->ctx),
            gps,
            seg->generic_args.size(),
            ChainType::seg_has_arg_list(seg),
            seg->range,
        ) {
            return true
        }

        ct->poison()
        return false
    }

    /// Resolve every argument type in place (they were already dispatched by
    /// the RAV; this reads the outcome). False if any is poisoned.
    priv fn _resolve_args(self, seg: *ChainType::ChainSegment, ct: *ChainType) -> bool {
        for var i: usize = 0; i < seg->generic_args.size(); ++i {
            var *a = seg->generic_args.get(i)
            if is_null_addr(a->ty) {
                continue
            }

            self.resolve(a->ty)
            if a->ty->is_poisoned() {
                ct->poison()
                return false
            }

            // GenericArgs has no slot for an argument with no canonical:
            // the whole use waits with it.
            if a->ty->waits_for_fold() {
                self._mark_waiting(ct)
                return false
            }
        }

        return true
    }

    /// GenericArgs::collect over `seg`, poisoning `ct` on a miss. The
    /// defaults are demanded HERE first: GenericArgs only reads them, and a
    /// Kairo primary's default resolves in the PRIMARY's scope, which only T
    /// can set up (_demand).
    priv fn _collect_args(self,
                          seg:     *ChainType::ChainSegment,
                          ct:      *ChainType,
                          primary: *Decl?,
                          gps:     FrozenList<*Declarations::GenericParamDecl>,
                          out:     *[*Type]) -> bool {
        if !self._resolve_args(seg, ct) {
            return false
        }

        self._demand_value_types(gps, primary)
        if seg->generic_args.size() < gps.size() {
            for var i: usize = 0; i < gps.size(); ++i {
                var *gp = gps[i]
                if !is_null_addr(gp) {
                    self._demand(gp->default_type, gp->is_const_param, primary)
                }
            }
        }

        var ga = GenericArgs(self.sc)
        if !ga.collect(primary, gps, seg->generic_args, false, out) {
            ct->poison()
            return false
        }

        if ga.inst_dependent {
            self._mark_inst_dependent(ct)
        }

        return true
    }

    /// The types of `primary`'s value parameters `gps`, which an argument is
    /// fitted to (GenericArgs::slot_value): a use or a specialization above
    /// the class reads them before the walk gets to its list.
    priv fn _demand_value_types(self,
                                gps:     FrozenList<*Declarations::GenericParamDecl>,
                                primary: *Decl?) {
        for var i: usize = 0; i < gps.size(); ++i {
            var *gp = gps[i]
            if !is_null_addr(gp) && gp->is_const_param {
                self._demand(gp->value_type, false, primary)
            }
        }
    }

    /// `t` of `primary`'s parameter list, a default (a `value` or a type) or
    /// a value parameter's type, canonical or null. Resolved
    /// in the PRIMARY's scope with the primary's own params in frame (`<T,
    /// U = T>`), never in the use site's. A foreign primary's were
    /// resolved by its own TU: read the slot.
    prot fn _demand(self, t: *Type?, value: bool, primary: *Decl?) -> *Type? {
        if t == &null {
            return &null
        }

        if self._foreign(primary) {
            return t->canonical
        }

        if self.sc->rstate.type_done(t) {
            return t->canonical
        }

        var saved = self._enter_decl_scope(unwrap!(primary))
        self._run_ltypes(unwrap!(primary))
        var arg: *Type? = null
        if value {
            arg = t
        }

        var *argt? = self._enter_arg(arg)
        self.dispatch_type(t)
        self._leave_arg(argt)
        self._leave_decl_scope(&saved)
        return t->canonical
    }

    /// # Aliases (the demand-driven core)

    /// Canonical of what `td` names, expanding through any chain of aliases,
    /// or null. Null + Errored state = diagnosed (cycle or bad target).
    /// Null + Resolved state = the target is dependent.
    priv fn _expand_alias(self, td: *Declarations::TypeAliasDecl, at: SourceRange) -> *Type? {
        if self._foreign(td) {
            if td->aliased == &null {
                return &null
            }

            return unwrap!(td->aliased)->canonical // its own TU's T already settled it.
        }

        var st = self.sc->rstate.decl_state(td)
        if st == ResolveState::Resolved {
            if td->aliased == &null {
                return &null
            }

            return unwrap!(td->aliased)->canonical
        }

        if st == ResolveState::Errored {
            return &null
        }

        if st == ResolveState::InProgress {
            self._report_alias_cycle(td, at)
            return &null
        }

        // Alias-chain depth has its own budget, checked BEFORE the resolution
        // stack's: it is the tighter of the two by default (64 vs 256) and the
        // one whose message can name a flag that actually helps. A chain of
        // re-exported aliases is the realistic way to hit this, and it says
        // nothing about how deeply nested the surrounding scopes are.
        var alias_cap = (self.sc->opts.max_type_alias_depth as usize)
        if alias_cap > 0 && self._alias_depth >= alias_cap {
            var nm    = self.sc->ctx->get_spelling(td->name)
            var wider = alias_cap * 2
            self.sc->diag->report(
                DiagID::R036E,
                at.start,
                f"type alias '{nm}' expands through more than {alias_cap} nested aliases",
            ).first(at)->note(
                DiagCode(DiagID::R036N),
                td->range.start,
                f"'{nm}' is declared here; the chain continues from its target",
            )->child_first(td->range)->fix(
                f"flatten the alias chain, or raise the limit with --cmax-type-alias-depth={wider}",
            )->emit()
            self.sc->rstate.fail_decl(td)
            return &null
        }

        // Backstop for the case the alias budget cannot catch: the alias sits
        // so deep inside other resolution work that the shared stack fills up
        // first. Different cause, so a different flag to name.
        if self.sc->rstate.at_depth_limit(td) {
            var nm2  = self.sc->ctx->get_spelling(td->name)
            var scap = self.sc->rstate.max_depth_for(td)
            self.sc->diag->report(
                DiagID::R036E,
                at.start,
                f"resolving type alias '{nm2}' exceeded the nested scope limit ({scap})",
            ).first(at)->fix(
                "raise the limit with --cmax-scope-depth, or reduce the nesting around this alias",
            )->emit()
            self.sc->rstate.fail_decl(td)
            return &null
        }

        if td->aliased == &null {
            // Index-mode node or parse recovery; parser diagnosed.
            self.sc->rstate.fail_decl(td)
            return &null
        }

        if !self.sc->rstate.begin_decl(td, at) {
            return &null
        }

        // Resolve in the ALIAS's scope, not the use site's: `type X = Inner`
        // inside module M means M::Inner regardless of who wrote `X`, and the
        // `T` in `class <T> Box { type Elem = T }` is Box's whoever demands
        // Elem first. Self inside an alias body is its ENCLOSING type.
        var saved           = self._enter_decl_scope(td)
        var *saved_default? = self._assoc_default
        if td->is_associated {
            self._assoc_default = td
        }

        ++self._alias_depth
        self.dispatch_type(td->aliased)
        --self._alias_depth
        self._assoc_default = saved_default
        self._leave_decl_scope(&saved)

        var ok = !unwrap!(td->aliased)->is_poisoned()
        if !ok {
            td->poison()
        }

        // C's plain `char` has no Kairo keyword: the builtin root declares
        // it as this lang alias, and the alias denotes BuiltinKind::CChar
        // whatever its written body. Stamped on the body node, so a foreign
        // TU reading `aliased->canonical` (above) gets the same type. The
        // same for wchar_t, char16_t and char8_t, and for std::ctypes' C
        // types that follow the target (`long` is i32 on Windows).
        if ok && !is_null_addr(self.sc->well_known) {
            var cb = self._c_character_alias(td)
            if cb == BuiltinKind::COUNT {
                cb = self._c_type_alias(td)
            }

            if cb != BuiltinKind::COUNT {
                unwrap!(td->aliased)->canonical = self.sc->builtin(cb)
            }
        }

        self.sc->rstate.finish_decl(td, ok)
        return if (ok) => (unwrap!(td->aliased)->canonical) else => &null
    }

    /// The C character type `td` is the lang alias of, or COUNT.
    priv fn _c_character_alias(self, td: *Decl) -> BuiltinKind {
        var *wk = self.sc->well_known
        if wk->get(WellKnownType::CChar) == td {
            return BuiltinKind::CChar
        }

        if wk->get(WellKnownType::CWChar) == td {
            return BuiltinKind::CWChar
        }

        if wk->get(WellKnownType::CChar16) == td {
            return BuiltinKind::CChar16
        }

        if wk->get(WellKnownType::CChar8) == td {
            return BuiltinKind::CChar8
        }

        return BuiltinKind::COUNT
    }

    /// The Kairo type the std::ctypes alias `td` names on this target, or
    /// COUNT to keep its written body. `long` / `ulong` are as wide as C's
    /// `long` (target.long_bits: 32 on Windows and every 32-bit target).
    /// `longdouble` is C's `long double` by format, as an imported one is
    /// (Compiler/Spec/Interop.md#type-mapping): f80 for x87, f64 for
    /// binary64, f128 for binary128; any other format keeps the body.
    /// `longlong` / `ulonglong` are i64 / u64 everywhere: their bodies.
    priv fn _c_type_alias(self, td: *Decl) -> BuiltinKind {
        var k = c_type_item(self.sc->well_known, td)
        if k != WellKnownType::CLong
            && k != WellKnownType::CULong
            && k != WellKnownType::CLongDouble {
            return BuiltinKind::COUNT
        }

        if is_null_addr(self.sc->ctx) || is_null_addr(self.sc->ctx->ci) {
            return BuiltinKind::COUNT
        }

        var *t = &self.sc->ctx->ci->target
        if !t->resolved {
            return BuiltinKind::COUNT
        }

        if k == WellKnownType::CLongDouble {
            if t->long_double_is_x87 {
                return BuiltinKind::F80
            }

            if t->long_double_fmt_name == "binary64" {
                return BuiltinKind::F64
            }

            if t->long_double_fmt_name == "binary128" {
                return BuiltinKind::F128
            }

            return BuiltinKind::COUNT
        }

        var narrow = t->long_bits == (32 as usize)
        if k == WellKnownType::CLong {
            return if (narrow) => (BuiltinKind::I32) else => BuiltinKind::I64
        }

        return if (narrow) => (BuiltinKind::U32) else => BuiltinKind::U64
    }

    /// `...xs: Box<T>` is `...xs: Box<T>...`, a pattern over the pack:
    /// refused here, beside the expansions _resolve_pack_expansion refuses,
    /// so one compile reports every pattern (a T error ends the run before
    /// the checks). `...xs: T` is the one pack parameter a bare pack types.
    priv fn _pack_param_patterns(self, n: *Declarations::FunctionDecl) {
        for var i: usize = 0; i < n->params.size(); ++i {
            var *p = n->params[i]
            if is_null_addr(p) || !p->is_pack || p->type_ == &null || p->is_poisoned() {
                continue
            }

            if unwrap!(p->type_)->is_poisoned() || param_is_type_pack(p) {
                continue
            }

            if !PackChecking(self.sc).expansion_ok(p->type_, unwrap!(p->type_)->range) {
                p->poison()
            }
        }
    }

    /// A bodiless function that Kairo declares with an FFI linkage is the C
    /// or C++ function of that name, which a header may declare too: where
    /// a parameter or the result is written with a std::ctypes alias, the
    /// declaration must carry that C type, never the Kairo type's own
    /// spelling. On Windows `fn labs(x: ctypes::long) -> ctypes::long` is
    /// `long labs(long)`; spelled from i32 it would be `int labs(int)`, a
    /// conflicting declaration of the C library's function. Recorded as an
    /// imported function's are (FFILinkage::cxx_param_spellings, value
    /// parameters only, "" where the Kairo type spells it), and with the
    /// same alias marks, so a call casts a pointer argument to the C type
    /// and overload resolution ranks it as it ranks an imported one.
    priv fn _ffi_c_type_spellings(self, n: *Declarations::FunctionDecl) {
        if !decl_has_ffi_linkage(n) || decl_is_imported(n) || n->has_body() {
            return
        }

        var spells: [string]
        var any              = false
        for var i: usize = 0; i < n->params.size(); ++i {
            var *p = n->params[i]
            if is_null_addr(p) || p->is_self {
                continue
            }

            var ptr  = false
            var base = ""
            var sp   = ""
            if p->mode == ParamMode::Value && !p->is_pack {
                sp = c_spelling_of(self.sc->well_known, p->type_, &ptr, &base)
            }

            if !sp.is_empty() {
                any = true
                var alias = c_spelling_is_alias(p->type_, base, ptr)
                var fl    = base == "long double"
                p->cxx_alias_ptr   = ptr && alias
                p->cxx_int_alias   = !ptr && alias && !fl
                p->cxx_float_alias = !ptr && alias && fl
            }

            spells.push(sp.copy())
        }

        var rptr  = false
        var rbase = ""
        var rsp = c_spelling_of(
            self.sc->well_known,
            n->return_type,
            &rptr,
            &rbase,
        )

        if !any && rsp.is_empty() {
            return
        }

        // n is this TU's own decl, in its ast_alloc
        var *ctx = self.sc->ctx
        n->cxx_param_spellings.from_vec_owned(
            &spells,
            &ctx->ast_alloc,
            ctx->ast_cleanups(),
        )

        n->cxx_return_spelling = rsp.copy()
    }


    /// # Alias visibility

    /// Visibility as an ordinal, widest last.
    ///
    /// `None` means no keyword was written, and the default then depends on
    /// where the decl sits (pub at top level, priv for a class member, pub for
    /// a struct member). The laundering check never has to settle that: it
    /// fires only when a target's visibility was written DOWN explicitly, so an
    /// unwritten one ranks as the widest thing it could be and the check stays
    /// quiet. The bias is deliberate: a false positive here rejects a legal
    /// program, and the member defaults belong to AccessCheck, not to T.
    priv fn _vis_rank(self, v: VisibilityKind) -> i32 {
        match v {
            case VisibilityKind::Private {
                return 0
            } case VisibilityKind::Protected {
                return 1
            } case VisibilityKind::Internal {
                return 2
            } default { // Public, and None-as-widest.
                return 3
            }
        }
    }

    /// An alias introduces a second NAME, not a second entity, so it must not
    /// publish what its target did not. `pub type B = A` over a `priv A` hands
    /// every importer a usable name for A: they can declare values of it, name
    /// it in their own signatures and reach its members, none of which the
    /// author of A allowed.
    ///
    /// Reported at the alias, once, rather than at each use: the use sites are
    /// in other files and the mistake is not theirs, and diagnosing there would
    /// repeat one error per caller.
    priv fn _check_alias_visibility(self, td: *Declarations::TypeAliasDecl?) {
        if td == &null {
            return
        }

        if td->aliased == &null {
            return
        }

        if td->is_poisoned() {
            return
        }

        var alias_rank = self._vis_rank(td->visibility)
        if alias_rank <= 0 { // a priv alias can widen nothing.
            return
        }

        var worst:     *Decl? = null
        var worst_rank        = alias_rank
        self._narrowest_in_type(td->aliased, &worst, &worst_rank)
        if worst == &null {
            return
        }

        var anm = self.sc->ctx->get_spelling(td->name)
        var tnm = decl_name(worst, self.sc->ctx)
        var aw  = visibility_word(td->visibility)
        var tw  = visibility_word(unwrap!(worst)->visibility)

        var b = self.sc->diag->report(
            DiagID::R050E,
            td->range.start,
            f"{aw} type alias '{anm}' names '{tnm}', which is {tw}",
        )

        b.first(td->range)
        b.note(
            DiagCode(DiagID::R050N),
            unwrap!(worst)->range.start,
            f"'{tnm}' is declared {tw} here",
        )->child_first(unwrap!(worst)->range)
        // The narrowing edit is the safe one to offer: widening the target
        // publishes a second entity, which is a decision only its author makes.
        if td->visibility_range().is_valid() {
            b.fix(
                td->visibility_range(),
                tw,
                f"make the alias {tw}, matching '{tnm}'",
            )
        }

        b.emit()
    }

    /// Narrowest decl named anywhere in `t`, recorded through the out-params.
    ///
    /// Walks the SYNTACTIC target, never its canonical: canonicalization erases
    /// both the intermediate aliases and the module path segments, and each of
    /// those launders exactly as well as the final type does. `pub type C = B`
    /// over a `priv type B` leaks through B; `pub type D = M::T` leaks through a
    /// priv M. Every component counts too: a pointer, vector, tuple, map or
    /// generic argument hands the target over just as directly.
    priv fn _narrowest_in_type(self, t: *Type?, worst: *(*Decl?), worst_rank: *i32) {
        if t == &null {
            return
        }

        match t->kind {
            case TypeKind::ChainType {
                var *ct = cast<ChainType>(t)
                for var i: usize = 0; i < ct->segments.size(); ++i {
                    var *seg = ct->segments.get(i)
                    self._consider_vis(seg->resolved_decl, worst, worst_rank)
                    for var j: usize = 0; j < seg->generic_args.size(); ++j {
                        self._narrowest_in_type(
                            seg->generic_args.get(j)->ty,
                            worst,
                            worst_rank,
                        )
                    }
                }
            } case TypeKind::RecordType {
                self._consider_vis(cast<RecordType>(t)->decl, worst, worst_rank)
                var *rt = cast<RecordType>(t)
                for var i: usize = 0; i < rt->args.size(); ++i {
                    self._narrowest_in_type(*rt->args.get(i), worst, worst_rank)
                }
            } case TypeKind::PointerType {
                self._narrowest_in_type(
                    cast<PointerType>(t)->pointee,
                    worst,
                    worst_rank,
                )
            } case TypeKind::NullableType {
                self._narrowest_in_type(
                    cast<NullableType>(t)->inner,
                    worst,
                    worst_rank,
                )
            }

            // These three stay even though `[T]`, `{T}` and `{K: V}` now
            // CANONICALIZE to records: this walk is over the alias's SYNTAX,
            // where they are still Vector/Set/Map nodes. The RecordType arm
            // above never sees them, so dropping these let `pub type L = [P]`
            // leak a priv P without a word.
            case TypeKind::VectorType {
                self._narrowest_in_type(
                    cast<VectorType>(t)->element,
                    worst,
                    worst_rank,
                )
            } case TypeKind::SetType {
                self._narrowest_in_type(
                    cast<SetType>(t)->element,
                    worst,
                    worst_rank,
                )
            } case TypeKind::MapType {
                var *mt = cast<MapType>(t)
                self._narrowest_in_type(mt->key, worst, worst_rank)
                self._narrowest_in_type(mt->value, worst, worst_rank)
            } case TypeKind::FixedArrayType {
                self._narrowest_in_type(
                    cast<FixedArrayType>(t)->element,
                    worst,
                    worst_rank,
                )
            } case TypeKind::TupleType {
                var *tt = cast<TupleType>(t)
                for var i: usize = 0; i < tt->elements.size(); ++i {
                    self._narrowest_in_type(
                        *tt->elements.get(i),
                        worst,
                        worst_rank,
                    )
                }
            } case TypeKind::FunctionPointerType {
                var *ft = cast<FunctionPointerType>(t)
                for var i: usize = 0; i < ft->params.size(); ++i {
                    self._narrowest_in_type(
                        *ft->params.get(i),
                        worst,
                        worst_rank,
                    )
                }

                self._narrowest_in_type(ft->return_type, worst, worst_rank)
            } case TypeKind::CXXLValueRefType {
                self._narrowest_in_type(
                    cast<CXXLValueRefType>(t)->referee,
                    worst,
                    worst_rank,
                )
            } case TypeKind::CXXRValueRefType {
                self._narrowest_in_type(
                    cast<CXXRValueRefType>(t)->referee,
                    worst,
                    worst_rank,
                )
            } case TypeKind::QualifiedType {
                self._narrowest_in_type(
                    cast<QualifiedType>(t)->inner,
                    worst,
                    worst_rank,
                )
            }
            default { }
        }
    }

    priv fn _consider_vis(self, d: *Decl?, worst: *(*Decl?), worst_rank: *i32) {
        if d == &null {
            return
        }

        // A generic parameter of the alias itself has no visibility to leak;
        // whatever it is instantiated with is checked at the instantiation.
        if isa<Declarations::GenericParamDecl>(d) {
            return
        }

        var r = self._vis_rank(d->visibility)
        if r < *worst_rank {
            *worst_rank = r
            *worst      = d
        }
    }

    /// One error at the use that closed the loop, one note per link, in the
    /// order the resolver walked them. Every decl on the loop is marked
    /// Errored so no other use of any of them reports again.
    priv fn _report_alias_cycle(self, td: *Declarations::TypeAliasDecl, at: SourceRange) {
        var idx = self.sc->rstate.cycle_index(td)
        var nm  = self.sc->ctx->get_spelling(td->name)

        var b = self.sc->diag->report(
            DiagID::R035E,
            at.start,
            f"type alias '{nm}' is defined in terms of itself",
        )

        b.first(at)

        if idx != usize::MAX {
            var *stack = &self.sc->rstate.stack
            for var i: usize = idx; i < stack->size(); ++i {
                var fr = (*stack)[i]
                if fr.decl == &null {
                    continue
                }

                var lnm = decl_name(fr.decl, self.sc->ctx)
                b.note(
                    DiagCode(DiagID::R035N),
                    fr.decl->range.start,
                    f"'{lnm}' is declared here and refers to the next alias in the cycle",
                )->child_first(fr.decl->range)
                fr.decl->poison()
                self.sc->rstate.fail_decl(fr.decl)
            }
        }

        b.emit()
        td->poison()
        self.sc->rstate.fail_decl(td)
    }

    /// # Scope cursor management (mirrors NameResolution)

    /// The field whose type is being resolved, for Compiler/Spec/Eval.md#eval-bindings
    /// (_own_class_constant); null elsewhere.
    priv var _cur_field: *Declarations::FieldDecl? = null
    /// Eval fn bodies around the walk: an `eval for` there is a plain loop,
    /// whose binding is no constant.
    priv var _eval_fns: u32 = 0
    /// Bindings of the unrolled `eval for`s around the walk: each copy's
    /// constant (Compiler/Spec/Eval.md#eval-for), usable in a computed value.
    priv var _ef_binds: [*Decl]

    fn traverse_ranged_for_stmt(self, n: *RangedForStmt) -> *RangedForStmt {
        var pushed = false
        if !is_null_addr(n)
            && n->is_eval
            && self._eval_fns == 0
            && n->bindings.size() == 1
            && n->bindings[0].decl != &null {
            self._ef_binds.push(unwrap!(n->bindings[0].decl))
            pushed = true
        }

        // the pack the loop runs over (SemaContext::pack_loops)
        var of: *Type? = null
        if !is_null_addr(n) {
            var *pk? = TypeUtil(self.sc).type_pack_ref(n->iterable)
            if pk != &null && pk->type_ != &null {
                of = canon_unqual(unwrap!(pk->type_)->canonical)
            }
        }

        if of != &null {
            self.sc->pack_loops.push(unwrap!(of))
        }

        var *r = RecursiveASTVisitor<TypeResolution>::traverse_ranged_for_stmt(
            self,
            n,
        )

        if of != &null {
            self.sc->pack_loops.pop()
        }

        if pushed {
            self._ef_binds.pop()
        }

        return r
    }

    /// `T derives I` with an interface `I` (SC353E): no class derives one, so
    /// nothing meets it, and `I` is no base whose members a body could use.
    priv fn _report_derives_iface(self, n: *ConstraintExpr, d: *Decl) {
        var ts = TypeUtil(self.sc).str(canon_unqual(n->rhs->canonical))
        var b = self.sc->diag->report(
            DiagID::SC353E,
            n->rhs->range.start,
            f"'{ts}' is an interface; 'derives' tests for a base class, and 'impl' tests conformance to an interface",
        )

        b.first(n->rhs->range)
        var tok = decl_name_tok(d)
        b.note(
            DiagCode(DiagID::SC353N),
            tok.range.start,
            f"'{ts}' is declared here",
        )->child_first(tok.range)

        // An inline bound keeps no range of its keyword: it is the word
        // before the type, unless a modifier or a comment stands there.
        var text = self.sc->ctx->sm->get_text(
            SourceRange(n->range.start, n->rhs->range.start),
        )

        var head = text.trim_end()
        if head.ends_with("derives") {
            var end = n->range.start.with_offset(head.size() as i64)
            b.fix(
                SourceRange(end.with_offset(-7), end),
                "impl",
                f"write 'impl {ts}'",
            )
        }

        b.emit()
        n->rhs->poison()
        n->poison()
    }

    /// `T impl X`, in a bound, a `requires` clause or a condition, tests X's
    /// requirements, which only an interface has (SC166E otherwise);
    /// `T derives X` names no interface (_report_derives_iface).
    /// Poisoned, so a clause walked again is reported once.
    fn traverse_constraint_expr(self, n: *ConstraintExpr) -> *ConstraintExpr {
        var *r = RecursiveASTVisitor<TypeResolution>::traverse_constraint_expr(
            self,
            n,
        )

        if n->is_poisoned()
            || is_null_addr(n->rhs)
            || n->rhs->is_poisoned()
            || n->rhs->canonical == &null {
            return r
        }

        var *c?  = canon_unqual(n->rhs->canonical)
        var *rt? = dyn_cast_if_present<RecordType>(c)
        var *d? = if (rt != &null) => (NameLookup::representative(
                      decl_pattern(rt->decl),
                  ))
                  else => &null
        var is_iface = isa_and_present<Declarations::InterfaceDecl>(d)
        if n->is_derives() && is_iface {
            self._report_derives_iface(n, unwrap!(d))
        }

        if n->is_derives() || is_iface {
            return r
        }

        var ts = TypeUtil(self.sc).str(c)
        var b = self.sc->diag->report(
            DiagID::SC166E,
            n->rhs->range.start,
            f"'{ts}' is not an interface; 'impl' tests conformance to an interface",
        )

        b.first(n->rhs->range)
        if isa_and_present<Declarations::ClassDecl>(d) {
            b.note(
                n->rhs->range.start,
                f"'derives {ts}' asks for a class that derives '{ts}'",
            )
        }

        b.emit()
        n->rhs->poison()
        n->poison()
        return r
    }

    /// `sizeof [T; n]` takes a run-time length (its value is `n * sizeof T`);
    /// `alignof [T; n]` too, never evaluating it.
    fn traverse_size_of_expr(self, n: *SizeOfExpr) -> *SizeOfExpr {
        var mark = self._rt_push(n->type_arg)
        var *r = RecursiveASTVisitor<TypeResolution>::traverse_size_of_expr(
            self,
            n,
        )

        self._rt_pop(mark)
        return r
    }

    fn traverse_align_of_expr(self, n: *AlignOfExpr) -> *AlignOfExpr {
        var mark = self._rt_push(n->type_arg)
        var *r = RecursiveASTVisitor<TypeResolution>::traverse_align_of_expr(
            self,
            n,
        )

        self._rt_pop(mark)
        return r
    }

    /// `x as [T; n]` takes a run-time length: it builds the array a
    /// declaration holds (StmtTyping::_build_array), and is an error where
    /// it stands for a value (CastTyping).
    fn traverse_type_cast_expr(self, n: *TypeCastExpr) -> *TypeCastExpr {
        var mark = self._rt_push(n->target)
        var *r = RecursiveASTVisitor<TypeResolution>::traverse_type_cast_expr(
            self,
            n,
        )

        self._rt_pop(mark)
        return r
    }

    fn traverse_param_decl(self, n: *Declarations::ParamDecl) -> *Declarations::ParamDecl {
        if is_null_addr(n) {
            return n
        }

        var mark = self._rt_push(n->type_)
        var *r? = RecursiveASTVisitor<TypeResolution>::traverse_param_decl(
            self,
            n,
        )

        self._rt_pop(mark)
        return r
    }

    /// An instance field of a struct or class may be a runtime array whose
    /// length reads earlier fields of the same object (a runtime-shaped
    /// record); a foreign record's field never is.
    fn traverse_field_decl(self, n: *Declarations::FieldDecl) -> *Declarations::FieldDecl {
        var *saved? = self._cur_field
        self._cur_field = n
        var *odc?   = n->semantic_dc
        var *owner? = if (odc != &null) => (odc->owner_decl()) else => &null
        var shaped = is_instance_field(n)
            && !self._foreign(n)
            && (isa_and_present<Declarations::StructDecl>(owner)
                || isa_and_present<Declarations::ClassDecl>(owner))
        var mark = if (shaped) => (self._rt_push(n->type_)) else => self._rt_ok.size()
        var *r? = RecursiveASTVisitor<TypeResolution>::traverse_field_decl(
            self,
            n,
        )

        self._rt_pop(mark)
        self._cur_field = saved
        return r
    }

    /// A field's run-time length is read from the object it sizes: it may
    /// name only integer instance fields declared before the field, and
    /// compile-time values (SC411E at each other name).
    priv fn _field_extent(self, n: *FixedArrayType) {
        var *f? = self._cur_field
        if f == &null || n->size_expr == &null {
            return
        }

        var refs = ExtentRefs()
        refs.dispatch_expr(unwrap!(n->size_expr))
        for var i: usize = 0; i < refs.refs.size(); ++i {
            var *d  = refs.refs[i]
            var *g? = dyn_cast_if_present<Declarations::FieldDecl>(d)
            if g != &null && is_instance_field(g) && g->semantic_dc == f->semantic_dc {
                if g->index < f->index && is_integer_type(g->type_) {
                    continue
                }
            } else if self._compile_time_name(d) {
                continue
            }

            var nm  = self.sc->ctx->get_spelling(f->name)
            var dn  = decl_name(d, self.sc->ctx)
            var *at = refs.at[i]
            var b = self.sc->diag->report(
                DiagID::SC411E,
                at->range.start,
                f"the length of '{nm}' can name only integer fields declared before it; '{dn}' is not one",
            )

            b.first(at->range)
            var nt = decl_name_tok(d)
            var nr = if (nt.range.is_valid()) => (nt.range) else => d->range
            b.note(DiagCode(DiagID::SC411N), nr.start, named_declared_here(dn))->child_first(
                nr,
            )

            b.emit()
            n->poison()
            return
        }
    }

    /// A name whose value is known at compile time: an `eval` variable,
    /// field or function, or a generic parameter.
    priv fn _compile_time_name(self, d: *Decl) -> bool {
        if isa<Declarations::GenericParamDecl>(d) {
            return true
        }

        var *v? = dyn_cast<Declarations::VariableDecl>(d)
        if v != &null {
            return v->is_eval()
        }

        var *g? = dyn_cast<Declarations::FieldDecl>(d)
        if g != &null {
            return g->is_eval()
        }

        var *fd? = dyn_cast<Declarations::FunctionDecl>(d)
        return fd != &null && fd->has_eval_body()
    }

    fn traverse_function_decl(self, n: *Declarations::FunctionDecl) -> *Declarations::FunctionDecl {
        if is_null_addr(n) {
            return n
        }

        var *saved_dc?  = self.cur_dc
        var *saved_ool? = self._ool_lexical
        if n->semantic_dc != &null && n->semantic_dc != n->lexical_dc {
            self.cur_dc = n->semantic_dc
            // Owning scope in another TU: see NameLookup::unqualified_out_of_line.
            var *lex? = n->lexical_dc
            if lex != &null && NameLookup::tu_of(self.cur_dc) != NameLookup::tu_of(lex) {
                self._ool_lexical = lex
            }
        } else {
            self.cur_dc = n
        }

        // An out-of-line method's Self is the class it was written FOR.
        var pushed_self = false
        // `fn <T> Box<T>::get`: its `T` is Box's (N(a) checked the args
        // spell Box's params), so Box's frame goes under the method's own,
        // as for a method written in the class.
        var owner_frames: usize = 0
        if n->semantic_dc != &null && n->semantic_dc != n->lexical_dc {
            var *home? = n->semantic_dc
            if NameLookup::sees_owner_params(n) {
                var owners: [*Decl]
                NameLookup::scope_owners(home, &owners)
                owner_frames = self._push_owner_frames(&owners, false, true)
            }

            if unwrap!(home)->is_type_scope() && unwrap!(home)->owner_decl() != &null {
                var *hs? = self._self_of_scope(
                    NameLookup::representative(unwrap!(home)->owner_decl()),
                )

                if hs != &null {
                    self._selfs.push(hs)
                    pushed_self = true
                }
            }
        }

        self._push_frame(NameLookup::representative(n), n->generic_params)

        // The `self` receiver has no written type (ParamDecl::create_self). T
        // is the one writer of ParamDecl::type_ for it: a SelfType node whose
        // canonical is the enclosing record. This is what lets N bind
        // `self.x` without asking T a question at every use.
        self._synthesize_receiver(n)

        // #68: spec args on a `<> f<...>` head are types to resolve; on a
        // Primary-classified head with NO bound params they DECLARE params
        // and must not be looked up. Pre-mark them done so dispatch skips.
        self._premark_primary_spec_args(
            n->spec_kind,
            n->generic_params,
            n->spec_args,
        )

        if n->has_eval_body() {
            self._eval_fns += 1
        }

        // A returned runtime array resolves as one, so the return check
        // says it is returned (SC044E) instead of the extent's SC192E.
        var rt_mark = self._rt_push(n->return_type)
        var *out = RecursiveASTVisitor<TypeResolution>::traverse_function_decl(
            self,
            n,
        )

        self._rt_pop(rt_mark)
        if n->has_eval_body() {
            self._eval_fns -= 1
        }

        self._pack_param_patterns(n)
        // an imported C++ template keeps its own parameter order
        // (`template <class... A, class = enable_if_t<...>>`): clang deduces it
        if !n->is_imported() {
            self._pack_is_last(n, n->generic_params, false)
        }

        self._ffi_c_raw_fns(n)
        self._ffi_c_type_spellings(n)

        self._refine_spec_kind(n, n->generic_params, n->spec_args)

        self._pop_frame()
        for var i: usize = 0; i < owner_frames; ++i {
            self._pop_frame()
        }

        if pushed_self {
            self._selfs.pop()
        }

        self.cur_dc       = saved_dc
        self._ool_lexical = saved_ool
        return out
    }

    fn traverse_closure_expr(self, n: *ClosureExpr) -> *ClosureExpr {
        if is_null_addr(n) {
            return n
        }

        self._push_frame(self._closure_owner(n), n->generic_params)
        var *around? = self._closure
        self._closure = n
        var *out = RecursiveASTVisitor<TypeResolution>::traverse_closure_expr(
            self,
            n,
        )

        self._closure = around
        self._pop_frame()
        return out
    }

    /// The innermost closure being walked.
    priv var _closure: *ClosureExpr? = null

    /// `t` is all that is written of a parameter of the closure being
    /// walked: `x` of `fn (x) = x + 1`.
    priv fn _lone_closure_param(self, t: *Type) -> bool {
        var *n? = self._closure
        for var i: usize = 0; n != &null && i < n->params.size(); ++i {
            var *p = n->params[i]
            if !is_null_addr(p) && p->unname && p->type_ == t {
                return true
            }
        }

        return false
    }

    /// What a generic closure's parameters are uniqued on
    /// (ClosureExpr::generic_owner), made on the first walk: a function in
    /// no table that shares the closure's parameters, result and body, so
    /// deduction, substitution, the instance registry and the speller read
    /// them as a function template's. ControlTyping names it after the
    /// variable it is stored in. Null for a closure with none.
    priv fn _closure_owner(self, n: *ClosureExpr) -> *Decl? {
        if n->generic_params.size() == 0 {
            return &null
        }

        if n->generic_owner == &null {
            var tok = Token()
            tok.kind  = TokenKind::LitIdentifier
            tok.range = SourceRange::from_bounds(n->range.start, 2 as u32)
            tok.imm   = self.sc->imm_table()->intern_ident_copy("fn")
            var *f = Declarations::FunctionDecl::create(
                self.sc->ctx,
                n->range,
                tok,
                self.cur_dc,
            )

            f->semantic_dc    = self.cur_dc
            f->lexical_dc     = self.cur_dc
            f->is_implicit    = true
            f->generic_params = n->generic_params
            f->params         = n->params
            f->return_type    = n->return_type
            f->body_kind      = n->body_kind
            f->body_block     = n->body_block
            f->body_expr      = n->body_expr
            f->closure_of     = n
            n->generic_owner  = f
        }

        return n->generic_owner
    }

    /// The header is done: the body's members are in scope from here on.
    fn enter_type_members(self, n: *Decl, dc: *DeclContext) {
        self.cur_dc = dc
    }

    /// Enter record `n` for the walk: it is `Self`, its generic parameters
    /// are in frame, and a primary's spec args are premarked. The enclosing
    /// scope stays current for the header; enter_type_members moves into
    /// the body.
    ///
    /// ### Returns
    /// the scope to hand _leave_record.
    priv fn _enter_record(self,
                          n:    *Decl,
                          kind: Declarations::SpecKind,
                          gps:  FrozenList<*Declarations::GenericParamDecl>,
                          args: FrozenList<*Type>) -> *DeclContext? {
        var *saved? = self.cur_dc
        self._selfs.push(unwrap!(self._self_record(NameLookup::representative(n))))
        self._push_frame(NameLookup::representative(n), gps)
        self._premark_primary_spec_args(kind, gps, args)
        return saved
    }

    /// Leave record `n`, entered with _enter_record, after its body was
    /// walked.
    priv fn _leave_record(self,
                          n:     *Decl,
                          gps:   FrozenList<*Declarations::GenericParamDecl>,
                          args:  FrozenList<*Type>,
                          saved: *DeclContext?) {
        self._refine_spec_kind(n, gps, args)
        // a partial's own parameters are checked with its pattern
        if args.size() == 0 {
            self._pack_is_last(n, gps, false)
        }

        // A primary the parser could not tell from a specialization is only
        // classified here. Registered this late, a use that already minted
        // an implicit node for these args gets the "after instantiation"
        // error, the right answer for a specialization written below its
        // first use.
        if decl_spec_kind(n) == Declarations::SpecKind::Explicit
            && decl_instantiated_from(n) == &null {
            self._register_type_spec(n)
        }

        self._pop_frame()
        self._selfs.pop()
        self.cur_dc = saved
    }

    fn traverse_class_decl(self, n: *Declarations::ClassDecl) -> *Declarations::ClassDecl {
        if is_null_addr(n) {
            return n
        }

        var *saved? = self._enter_record(
            n,
            n->spec_kind,
            n->generic_params,
            n->spec_args,
        )

        var *out = RecursiveASTVisitor<TypeResolution>::traverse_class_decl(
            self,
            n,
        )

        self._leave_record(n, n->generic_params, n->spec_args, saved)
        return out
    }

    fn traverse_struct_decl(self, n: *Declarations::StructDecl) -> *Declarations::StructDecl {
        if is_null_addr(n) {
            return n
        }

        var *saved? = self._enter_record(
            n,
            n->spec_kind,
            n->generic_params,
            n->spec_args,
        )

        var *out = RecursiveASTVisitor<TypeResolution>::traverse_struct_decl(
            self,
            n,
        )

        self._leave_record(n, n->generic_params, n->spec_args, saved)
        return out
    }

    fn traverse_union_decl(self, n: *Declarations::UnionDecl) -> *Declarations::UnionDecl {
        if is_null_addr(n) {
            return n
        }

        var *saved? = self._enter_record(
            n,
            n->spec_kind,
            n->generic_params,
            n->spec_args,
        )

        var *out = RecursiveASTVisitor<TypeResolution>::traverse_union_decl(
            self,
            n,
        )

        self._leave_record(n, n->generic_params, n->spec_args, saved)
        return out
    }

    fn traverse_interface_decl(self,
                               n: *Declarations::InterfaceDecl) -> *Declarations::InterfaceDecl {
        if is_null_addr(n) {
            return n
        }

        var *saved? = self.cur_dc
        self._selfs.push(unwrap!(self._self_record(NameLookup::representative(n))))
        self._push_frame(NameLookup::representative(n), n->generic_params)
        var *out = RecursiveASTVisitor<TypeResolution>::traverse_interface_decl(
            self,
            n,
        )

        self._pack_is_last(n, n->generic_params, false)

        self._pop_frame()
        self._selfs.pop()
        self.cur_dc = saved
        return out
    }

    fn traverse_enum_decl(self, n: *Declarations::EnumDecl) -> *Declarations::EnumDecl {
        if is_null_addr(n) {
            return n
        }

        var *saved? = self.cur_dc
        self._selfs.push(unwrap!(self._self_record(NameLookup::representative(n))))
        self._push_frame(NameLookup::representative(n), n->generic_params)
        var *out = RecursiveASTVisitor<TypeResolution>::traverse_enum_decl(
            self,
            n,
        )

        self._check_enum_underlying(n)
        self._merge_enum_open(n)
        self._pick_enum_backing(n)
        self._pack_is_last(n, n->generic_params, false)
        self._pop_frame()
        self._selfs.pop()
        self.cur_dc = saved
        return out
    }

    /// `extend Foo<T> { }`: the target is resolved FIRST, in the enclosing
    /// scope (its own params in frame), and then becomes Self for the rest
    /// of the header and the body.
    fn traverse_extension_decl(self,
                               n: *Declarations::ExtensionDecl) -> *Declarations::ExtensionDecl {
        if is_null_addr(n) {
            return n
        }

        var *saved? = self.cur_dc

        self._push_frame(NameLookup::representative(n), n->generic_params)
        if n->target != &null {
            self.dispatch_type(n->target)
            self._reject_unextendable_target(n)
            self._reject_generic_array_target(n)
        }

        // Self is the target as WRITTEN, args and all, after it resolved:
        // `extend <T> Wrap<Box<T>>` reads `self.inner` as Box<T>, and the T
        // there is the extension's, the one its signatures name. Any target,
        // not just a record: extending primitives and builtins is legal,
        // and `Self` inside `extend i32` is i32.
        var *self_ty? = self._self_of_scope(n)
        var pushed    = false
        if self_ty != &null {
            self._selfs.push(self_ty)
            pushed = true
        }

        var *out = RecursiveASTVisitor<TypeResolution>::traverse_extension_decl(
            self,
            n,
        )

        if pushed {
            self._selfs.pop()
        }

        self._pop_frame()
        self.cur_dc = saved
        return out
    }

    /// The targets an `extend` cannot have, each its own code:
    ///   - a pointer, `*T` / `*const T` / `unsafe *T` (SC282E): its members
    ///     are its pointee's, reached with `->`. A container OF pointers
    ///     (`extend <T> [*T]`) is an ordinary record target and stays legal.
    ///   - a function type, `fn(A) -> R` / `unsafe fn(A) -> R` (SC283E):
    ///     the type of a function pointer or closure, which has no scope to
    ///     hold members (an ICE in Speller::ext_scope_name before this).
    ///   - a bare type parameter, `extend <T> T` with or without bounds, and
    ///     `extend <T> T?` (SC284E): a target that matches every type (or
    ///     every nullable one) would join the member lookup of all of them.
    ///   - a union, plain or generic, and through an alias (SC361E): a union
    ///     is a raw memory overlay with no behavior (unions.mdx, No Extends).
    /// A nullable of anything else is an ordinary target (`extend i32?`,
    /// `extend <T> [T]?`). A nullable POINTER is still a pointer.
    priv fn _reject_unextendable_target(self, n: *Declarations::ExtensionDecl) {
        var *t? = n->target
        if t == &null || t->canonical == &null || n->is_poisoned() {
            return
        }

        var *c?      = canon_unqual(t->canonical)
        var nullable = false
        if isa_and_present<NullableType>(c) && !is_null_addr(cast<NullableType>(unwrap!(c))->inner) {
            var *inner = cast<NullableType>(unwrap!(c))->inner
            c = canon_unqual(
                if (inner->canonical != &null) => (inner->canonical) else => inner,
            )

            nullable = true
        }

        var id   = DiagID::SC282E
        var msg  = ""
        var what = ""
        if isa_and_present<PointerType>(c) {
            msg = "a pointer type cannot be extended; extend the type it points to, and call those members through the pointer with '->'"
            what = "pointer target"
        } else if isa_and_present<FunctionPointerType>(c) {
            id = DiagID::SC283E
            msg = "a function type cannot be extended; write a free function that takes the function as a parameter, or wrap it in a struct or class and extend that"
            what = "function type target"
        } else if !nullable && self._is_union_target(c) {
            id = DiagID::SC361E
            msg = "a union cannot be extended; unions are raw memory overlays with no behavior: wrap the union in a struct or class and add the behavior there"
            what = "union target"
        } else if isa_and_present<GenericParamType>(c)
            || isa_and_present<SubstGenericParamType>(c) {
            id = DiagID::SC284E
            var sp    = self.sc->ctx->get_spelling(t->range)
            var every = if (nullable) => ("every nullable type") else => "every type"
            var whom = if (nullable) => ("a nullable of a bare type parameter")
                       else => "a bare type parameter"
            msg = f"ambiguous extend: '{sp}' is {whom}, so this would add members to {every}; extend a named type or a generic type such as '[T]' or 'Box<T>', or write a free generic function"
            what = f"matches {every}"
        } else {
            if nullable {
                self._reject_nullable_operators(n, c)
            }

            return
        }

        var b = self.sc->diag->report(id, t->range.start, msg.copy())
        b.first(t->range, what)
        b.emit()
        // The block is poisoned, not its target: a generic block is walked
        // again and would report twice, while the target keeps its type so
        // `Self` and `self` in the body still mean what was written and
        // cascade nothing. The TU has an error, so nothing is emitted.
        n->poison()
    }

    /// `c` names a union, or an instance of a generic one (unions.mdx, No
    /// Extends).
    priv fn _is_union_target(self, c: *Type?) -> bool {
        if c == &null || !isa<RecordType>(c) {
            return false
        }

        var *d? = cast<RecordType>(c)->decl
        if d != &null && decl_is_instance(d) {
            d = decl_instantiated_from(d)
        }

        return d != &null && isa<Declarations::UnionDecl>(d)
    }

    /// An operator in an `extend T?` block. Operator typing
    /// reads a nullable operand as a value (`a + 1` on a maybe-null `a` is
    /// the nullness error, and the operator is looked up on T), except a
    /// BINARY operator the nullable itself declares when T is a record the
    /// program declares, in a non-generic block:
    /// OperatorTyping::_nullable_own_op selects it, and reports a use where
    /// T has the operator too (which of the two wins is not decided). Every
    /// other operator is refused here, where the answer is known: a
    /// primitive's builtin operator always competes (`extend i32? { op + }`),
    /// `==` / `!=` / `===` / `??` compare nullables natively, `<=>` would
    /// need its derived relationals, and a unary or compound operator is
    /// typed on paths that still read the value. `inner` is T, canonical.
    priv fn _reject_nullable_operators(self, n: *Declarations::ExtensionDecl, inner: *Type?) {
        // A record the program declares, in a non-generic block: a generic
        // one (`extend <T> Box<T>?`) is not deduced on this path (SC063E
        // "not an instance this extension applies to"), and on a library
        // container's nullable (`[i32]?`) the emitted operator meets an
        // incomplete Vector<int> in clang. Both stay refused.
        var tu = TypeUtil(self.sc)
        var record = inner != &null
            && isa<RecordType>(inner)
            && n->generic_params.size() == 0
            && (!tu.is_vector_like(inner))
            && (!tu.is_map_like(inner))
            && (!tu.is_set_like(inner))
            && (!tu.is_slice(inner))
            && !tu.is_string(inner)
        for var i: usize = 0; i < n->methods.size(); ++i {
            var *f = n->methods[i]
            if is_null_addr(f) || !f->is_operator || f->is_implicit {
                continue
            }

            if record && self._nullable_binary_op(f) {
                continue
            }

            var b = self.sc->diag->report(
                DiagID::SC380E,
                f->range.start,
                "an extension of a nullable type cannot declare an operator yet; write a method, or extend the non-nullable type",
            )

            b.first(f->range, "operator in an extension of a nullable type")
            b.emit()
            f->poison()
        }
    }

    /// `f` is a binary operator OperatorTyping selects on a nullable
    /// receiver: one operand besides `self`, and a kind whose operands
    /// type_binary reads as values (OperatorTyping::_reads_operands, less
    /// `<=>`, `&&` and `||`, which are not overloadable).
    priv fn _nullable_binary_op(self, f: *Declarations::FunctionDecl) -> bool {
        if OperatorFacts::arity(f) != 1 {
            return false
        }

        var k = OperatorFacts::single_kind(f)
        return k == TokenKind::OpPlus
            || k == TokenKind::OpMinus
            || k == TokenKind::OpStar
            || k == TokenKind::OpSlash
            || k == TokenKind::OpPercent
            || k == TokenKind::OpAmp
            || k == TokenKind::OpPipe
            || k == TokenKind::OpCaret
            || k == TokenKind::KwBitand
            || k == TokenKind::KwBitor
            || k == TokenKind::KwXor
            || k == TokenKind::OpLessLess
            || k == TokenKind::OpGreaterGreater
            || k == TokenKind::OpLess
            || k == TokenKind::OpLessEqual
            || k == TokenKind::OpGreater
            || k == TokenKind::OpGreaterEqual
    }

    /// `extend <T> [T; 2]`, `extend <T, eval N: usize> [T; N]`: the
    /// extension index keys a non-record target by its one exact canonical
    /// (MemberLookup::_index_ext), so a pattern over arrays matched no
    /// array and every member was "no member named" (R025E) at the use.
    /// Matching one needs an array arm in the index and in the receiver's
    /// deduction, and a generic static scope in codegen; until then the
    /// block itself is the error, which names the concrete form that works
    /// (extends.mdx: "a generic `[T; N]` extension ... not supported yet").
    priv fn _reject_generic_array_target(self, n: *Declarations::ExtensionDecl) {
        var *t? = n->target
        if t == &null
            || t->canonical == &null
            || n->is_poisoned()
            || n->generic_params.size() == 0 {
            return
        }

        var *c? = canon_unqual(t->canonical)
        if (!isa_and_present<FixedArrayType>(c)) || (!unwrap!(c)->is_dependent()) {
            return
        }

        var b = self.sc->diag->report(
            DiagID::SC116E,
            t->range.start,
            "a generic extension of a fixed array is not supported yet; extend each array type it is for, such as 'extend [i32; 2]'",
        )

        b.first(t->range, "generic array target")
        b.emit()
        n->poison()
    }

    /// True when `d`'s names live in another TU. DAG order guarantees that
    /// TU's T already ran, so its Type nodes are READ, never dispatched:
    /// re-dispatching consults a per-TU memo that says "unresolved", re-runs
    /// lookups from the wrong TU, and reports foreign errors into this sink.
    prot fn _foreign(self, d: *Decl?) -> bool {
        var *c? = NameLookup::ctx_of(d)
        return c != &null && c != self.sc->ctx
    }

    /// `owner`'s `derives` edge `e`, resolved now when `owner` is this TU's
    /// and the walk has not reached it yet (a class or interface further down
    /// the file), in `owner`'s own scope, as the walk will resolve it. A
    /// foreign owner's edge is only read: its TU resolved it in its own
    /// scope, and resolving it again from here rewrites another TU's tree
    /// with this TU's names, so what that TU compiles would follow its
    /// importers.
    priv fn _resolve_base(self, owner: *Decl, e: *Declarations::InheritEdge) {
        if self.sc->rstate.type_state(e->base) != ResolveState::Unresolved || self._foreign(owner) {
            return
        }

        var saved = self._enter_decl_scope(owner)
        self.dispatch_type(e->base)
        self._leave_decl_scope(&saved)
    }

    fn traverse_module_decl(self, n: *Declarations::ModuleDecl) -> *Declarations::ModuleDecl {
        if is_null_addr(n) {
            return n
        }

        var *saved? = self.cur_dc
        if !n->is_anonymous {
            self.cur_dc = n
        }

        var *out? = RecursiveASTVisitor<TypeResolution>::traverse_module_decl(
            self,
            n,
        )

        self.cur_dc = saved
        return out
    }

    /// Route the whole-TU walk through the same demand path a use would take,
    /// so the alias's state is consistent however it is first reached.
    fn traverse_type_alias_decl(self,
                                n: *Declarations::TypeAliasDecl) -> *Declarations::TypeAliasDecl {
        if is_null_addr(n) {
            return n
        }

        if self.dyn()->walkup_type_alias_decl(n) == false {
            return n
        }

        // requires_clause + generic param bounds walk normally; the body goes
        // through _expand_alias (which sets up the frame itself).
        self._push_frame(NameLookup::representative(n), n->generic_params)
        for var i: usize = 0; i < n->generic_params.size(); ++i {
            self.dyn()->dispatch_decl(*n->generic_params.get(i))
        }

        if n->requires_clause != &null {
            n->requires_clause = self.dyn()->dispatch_expr(n->requires_clause)
        }

        self._pop_frame()
        self._pack_is_last(n, n->generic_params, false)
        if n->is_associated && self._redeclares_inherited_assoc(n) {
            return n
        }

        self._expand_alias(n, n->range)
        self._check_alias_visibility(n)
        return n
    }

    /// ## frame helpers

    priv fn _push_frame(self, owner: *Decl?, params: FrozenList<*Declarations::GenericParamDecl>) {
        var fr = GenericFrame()
        fr.owner  = owner
        fr.params = params
        self.frames.push(fr)

        // THE one place a param learns its declarer. Every canonical
        // GenericParamType is uniqued on (fr.owner, index) (see
        // _type_of_decl), so stamping from the same value here is what makes
        // `param -> owner` and `canonical -> owner` the same answer, which is
        // what ChainBinding's bound lookup stands on. Guarded on null so a
        // closure's frame with no generic parameters (owner null) never
        // clears a real owner and a re-entered frame is idempotent.
        if owner == &null {
            return
        }

        for var i: usize = 0; i < params.size(); ++i {
            var *gp = params[i]
            if is_null_addr(gp) {
                continue
            }

            if gp->owner == &null {
                gp->owner = owner
            }
        }
    }

    priv fn _pop_frame(self) {
        if !self.frames.is_empty() {
            self.frames.pop()
        }
    }

    /// Set the resolver's lexical state to `d`'s DECLARATION scope, for
    /// resolving its types outside walk order: cur_dc to its semantic dc, the
    /// generic frames and selfs of every enclosing type scope and function,
    /// outermost first, then `d`'s own generic params. Pair with
    /// _leave_decl_scope, which restores exactly what this returns.
    ///
    /// The rule (Compiler/Spec/TypeResolution.md#type-resolution): demand order may change WHEN a
    /// declaration's types resolve, never WHAT they resolve to. So the demand
    /// site's frames are cleared, not kept underneath: a `T` visible where
    /// the alias was USED is a different `T`.
    ///
    /// The owner walk skips Block and Lambda scopes rather than stopping at
    /// them: a statement-scope decl sits in a Block, and the function's
    /// params (`fn <T> f() { type A = *T }`) are past it. A closure's
    /// generic params are not rebuilt (no scope is its generic_owner).
    ///
    /// A decl with no semantic dc (a statement-scope alias) keeps the whole
    /// current state: see the branch below for why that state is its own.
    ///
    /// `ltypes` is the one exception to "cleared": it is KEPT for a local
    /// decl. Local types live on that stack and in no table, so clearing it
    /// would lose `fn f() { struct S { } type A = S }`; and a local decl can
    /// only be demanded from inside its own function, where the stack is
    /// already the right one. For any other decl it is cleared.
    priv fn _enter_decl_scope(self, d: *Decl) -> SavedDeclScope {
        return self._enter_scope(d->semantic_dc, d)
    }

    /// _enter_decl_scope from scope `home` itself; `d`, when not null, is
    /// the declaration whose own generic params go in frame last.
    priv fn _enter_scope(self, home: *DeclContext?, d: *Decl?) -> SavedDeclScope {
        var saved = SavedDeclScope()
        saved.cur_dc = self.cur_dc
        saved.frames = self.frames.copy()
        saved.selfs  = self._selfs.copy()
        saved.ltypes = self.ltypes.copy()

        if home == &null {
            if d == &null {
                return saved
            }

            // No scope home: a statement-scope ALIAS (the parser tables and
            // links local classes, not local aliases). Its name enters
            // ltypes only when the walk reaches its DeclStmt, which resolves
            // it there and then, so every later use is a memo hit. It is
            // therefore only ever resolved in walk order, where the walk's
            // state already IS its declaration scope: keep it.
            var own0 = decl_generic_params(d)
            if own0.size() > 0 {
                self._push_frame(NameLookup::representative(d), own0)
            }

            return saved
        }

        self.cur_dc = home
        self.frames.clear()
        self._selfs.clear()

        // Innermost first; pushed reversed by _push_owner_frames.
        var owners: [*Decl]
        if !NameLookup::scope_owners(home, &owners) {
            self.ltypes.clear()
        }

        // An out-of-line definition sees its home's Self always and its
        // home's type parameters only as its qualifier names them, as the
        // walk does (traverse_function_decl).
        self._push_owner_frames(&owners, true, NameLookup::sees_owner_params(d))

        if d != &null {
            var own = decl_generic_params(d)
            if own.size() > 0 {
                self._push_frame(NameLookup::representative(d), own)
            }
        }

        return saved
    }

    /// # The late fold's types

    /// Every entry of `todo` (SemaContext::fold_waiting, children first)
    /// resolved again now that the late fold has decided an `eval if` and
    /// bound its names again: each from the scope T met it in, from
    /// scratch, so a parent reads its child's new canonical. One whose names
    /// are still undecided waits again (filed anew); under `last` nothing
    /// waits and such a name is reported as any extent that does not
    /// evaluate.
    pub fn resolve_fold_waiting(self, todo: *[FoldWaitingType], last: bool) {
        self._fold_final = last
        for var i: usize = 0; i < todo->size(); ++i {
            var *t?     = (*todo)[i].t
            var *dc?    = (*todo)[i].dc
            var arg_top = (*todo)[i].arg_top
            if t == &null || t->is_poisoned() {
                continue
            }

            // Every flag below is derived again by the resolution; the rest
            // are added from the same components and come out the same.
            t->type_flags.clear(Type::TypeFlags::WaitsForFold)
            t->type_flags.clear(Type::TypeFlags::IsInstantiationDependent)
            t->type_flags.clear(Type::TypeFlags::IsDependent)
            t->canonical = &null
            self.sc->rstate.set_type_state(t, ResolveState::Unresolved)

            var saved     = self._enter_scope(dc, &null)
            var *saved_a? = self._arg_top
            self._arg_top = if (arg_top) => (t) else => &null
            self.resolve(t)
            self._arg_top = saved_a
            self._leave_decl_scope(&saved)
        }

        self._fold_final = false
    }

    /// `cell`, what a name in an extent or a generic value argument found,
    /// holds two or more declarations, every one in a branch of an
    /// undecided `eval if`: which of them exists is the late fold's to say.
    /// One pending declaration is not waited on: it is that name's value
    /// today, and RedeclMerge compares signatures holding it before the fold.
    priv fn _fold_waits(self, cell: *OverloadCell?) -> bool {
        return !self._fold_final
            && cell != &null
            && cell->size() > 1
            && self.sc->eval_branches.all_pending(cell)
    }

    /// ConstEval `ce` stopped (`c` not ok) at a name `_fold_waits` holds
    /// back, anywhere in an extent or value argument (`[u8; W]`, `Buf<W *
    /// 2>`): `n` waits for the fold instead of being reported.
    priv fn _waits_on_fold(self, n: *Type, ce: *ConstEval, c: Declarations::IntConst) -> bool {
        var *id? = dyn_cast_if_present<NamedIdentExpr>(ce->bad)
        if c.ok || id == &null || !self._fold_waits(id->candidate_cell) {
            return false
        }

        self._mark_waiting(n)
        return true
    }

    /// `t` waits for the late fold (Type::TypeFlags::WaitsForFold): no
    /// canonical, no diagnostic; resolve() files it.
    priv fn _mark_waiting(self, t: *Type) {
        t->type_flags.set(Type::TypeFlags::WaitsForFold)
        t->type_flags.set(Type::TypeFlags::IsInstantiationDependent)
    }

    /// Push the generic frame of each of `owners` (innermost first, as
    /// NameLookup::scope_owners lists them), outermost first: the same
    /// values the walk's traverse_* push, from the same helpers. With
    /// `selfs`, each type's Self too; without `frames`, only that. Returns
    /// the frames pushed.
    priv fn _push_owner_frames(self, owners: *[*Decl], selfs: bool, frames: bool) -> usize {
        var n             = owners->size()
        var pushed: usize = 0
        for var i: usize = 0; i < n; ++i {
            var *o    = (*owners)[n - 1 - i]
            var *rep? = NameLookup::representative(o)
            if frames {
                // An owner from another file (`fn <T> Box<T>::get` beside an
                // imported Box): _lookup_generic keys its names there.
                self._push_frame(rep, decl_generic_params(o))
                var *oc? = NameLookup::ctx_of(o)
                if oc != self.sc->ctx {
                    self.frames[self.frames.size() - 1].ctx = oc
                }

                pushed += 1
            }

            if selfs && !isa<Declarations::FunctionDecl>(o) {
                var *st? = self._self_of_scope(rep)
                if st != &null {
                    self._selfs.push(st)
                }
            }
        }

        return pushed
    }

    priv fn _leave_decl_scope(self, saved: *SavedDeclScope) {
        self.cur_dc = saved->cur_dc
        self.frames = saved->frames.copy()
        self._selfs = saved->selfs.copy()
        self.ltypes = saved->ltypes.copy()
    }

    /// # Receiver synthesis

    priv fn _synthesize_receiver(self, f: *Declarations::FunctionDecl) {
        var *owner? = self._current_self()
        for var i: usize = 0; i < f->params.size(); ++i {
            var *p = f->params[i]
            if is_null_addr(p) {
                continue
            }

            if !p->is_self {
                continue
            }

            if p->type_ != &null { // idempotent re-run.
                continue
            }

            if owner == &null { // free fn with self: N diagnosed.
                continue
            }

            var *st = SelfType::create(self.sc->ctx, p->range)
            st->canonical = owner
            // `const self` is the implicit object parameter of a const method:
            // its object is `const Record`, and that is its canonical, as an
            // imported const method's `this` pointee is. Overload resolution
            // ranks the receiver on it ([over.match.funcs]/4).
            if st->canonical != &null && p->is_const {
                st->canonical = self.sc->types->qualified(
                    st->canonical,
                    QUAL_CONST,
                )
            }

            if st->canonical == &null {
                self._mark_dependent(st)
            }

            // Record the outcome so the RAV's later visit of this ParamDecl
            // (it dispatches type_) finds it done rather than re-resolving.
            self.sc->rstate.set_type_state(st, ResolveState::Resolved)
            if st->canonical != &null {
                self.n_canonical += 1
            } else {
                self.n_dependent += 1
            }

            p->type_ = st
        }
    }

    /// # #68: specialization refinement

    priv fn _premark_primary_spec_args(self,
                                       kind: Declarations::SpecKind,
                                       gps:  FrozenList<*Declarations::GenericParamDecl>,
                                       args: FrozenList<*Type>) {
        if kind != Declarations::SpecKind::Primary {
            return
        }

        if gps.size() > 0 { // `<P> Box<P>`: P IS bound; resolve normally.
            return
        }

        // `<> Box<T>`: T declares. Nothing to resolve; do not look it up.
        for var i: usize = 0; i < args.size(); ++i {
            var *a = args[i]
            if is_null_addr(a) {
                continue
            }

            self.sc->rstate.set_type_state(a, ResolveState::Resolved)
            self._mark_dependent(a)
        }
    }

    /// The parser could only say "all simple idents" (Primary candidate).
    /// After resolution: every arg bound to a type variable of the head ->
    /// stays Primary; any arg bound to a concrete type -> Explicit. This is
    /// the name-resolution fact the parser deferred to sema (#68).
    priv fn _refine_spec_kind(self,
                              d:    *Decl,
                              gps:  FrozenList<*Declarations::GenericParamDecl>,
                              args: FrozenList<*Type>) {
        var kind = decl_spec_kind(d)
        if kind != Declarations::SpecKind::Primary {
            return
        }

        if gps.size() == 0 { // `<> Box<T>` stays Primary by construction.
            return
        }

        var concrete = false
        for var i: usize = 0; i < args.size(); ++i {
            var *a = args[i]
            if is_null_addr(a) {
                continue
            }

            if !isa<ChainType>(a) {
                concrete = true
                break
            }

            var *ct = cast<ChainType>(a)
            if ct->segments.is_empty() {
                continue
            }

            var *seg = ct->segments.get(0)
            if seg->resolved_decl == &null {
                continue
            }

            if !isa_and_present<Declarations::GenericParamDecl>(
                seg->resolved_decl,
            ) {
                concrete = true
                break
            }
        }

        if concrete {
            decl_set_spec_kind(d, Declarations::SpecKind::Explicit)
        }
    }

    /// # Enum underlying

    /// `@open` on any declaration of an enum opens all of them: the forward
    /// declaration `@open enum E derives u8` and the definition are one
    /// enum, and whichever decl a reader reaches must answer alike. Every
    /// link is visited, so the last visit leaves the whole ring agreed.
    prot fn _merge_enum_open(self, n: *Declarations::EnumDecl) {
        var links: [*Decl]
        NameLookup::collect_chain(n, &links)
        var any = false
        for var i: usize = 0; i < links.size(); ++i {
            if cast<Declarations::EnumDecl>(links[i])->is_open {
                any = true
            }
        }

        if !any {
            return
        }

        // `@open enum E` may forward-declare an ADT: the
        // parser saw no body, so it could not reject it there.
        var unsafe *def = n->definition()
        if def != &null && def->is_adt {
            if n->is_open {
                var k = self.sc->imm_table()->find_ident(LangAttrs::open_enum())
                var ar = if (k != u32::MAX) => (n->attribute_range(k)) else => n->range
                if !ar.is_valid() {
                    ar = n->range
                }

                var an = "'@" + LangAttrs::open_enum() + "'"
                var b = self.sc->diag->report(
                    DiagID::SC244E,
                    ar.start,
                    an.copy() + " does not apply to an ADT enum: no cast makes its tag, so it is always closed",
                )

                b.first(ar)
                b.note(
                    def->name.range.start,
                    "its definition has payload variants",
                )

                b.remove(ar, "remove " + an)
                b.emit()
                n->is_open = false
            }

            return
        }

        for var i: usize = 0; i < links.size(); ++i {
            cast<Declarations::EnumDecl>(links[i])->is_open = true
        }
    }

    /// A plain enum without `derives` gets its word here, before X types
    /// any cast to it (EnumDecl::backing), when its values are known
    /// without typing: an open one, one with no variants, or one with no
    /// discriminant (its values are its positions). A closed one with a
    /// discriminant waits for its values (StmtTyping::enum_backing).
    /// After _merge_enum_open: a forward `@open` opens the definition.
    prot fn _pick_enum_backing(self, n: *Declarations::EnumDecl) {
        if n->is_adt || n->underlying != &null || !n->is_this_definition || n->is_imported() {
            return
        }

        var count = n->variants.size()
        if !n->is_open {
            for var i: usize = 0; i < count; ++i {
                if !is_null_addr(n->variants[i]) && n->variants[i]->discriminant != &null {
                    return
                }
            }
        }

        var max: u64 = if (count > 0) => ((count - 1) as u64) else => 0
        n->backing = self.sc->builtin(plain_enum_width(n->is_open, count, max))
    }

    priv fn _check_enum_underlying(self, n: *Declarations::EnumDecl) {
        if n->underlying == &null {
            return
        }

        var *c? = canon_unqual(unwrap!(n->underlying)->canonical)
        if c == &null { // poisoned or dependent; already handled.
            return
        }

        if isa<BuiltinType>(c) && builtin_info(cast<BuiltinType>(c)->builtin)->is_integer() {
            if n->is_adt {
                self._check_adt_tag_fits(
                    n,
                    builtin_info(cast<BuiltinType>(c)->builtin),
                )
            }

            return
        }

        self.sc->diag->report(
            DiagID::R046E,
            unwrap!(n->underlying)->range.start,
            "an enum's underlying type must be a primitive integer type",
        ).first(unwrap!(n->underlying)->range)->emit()
        unwrap!(n->underlying)->poison()
    }

    /// An ADT's `derives` type is its tag's (EnumLayoutLowering), and its
    /// tags are the variant positions `0..N-1`: a type with fewer than N
    /// non-negative values cannot hold them. A plain enum's values are
    /// checked as literals of the type instead (LiteralTyping).
    priv fn _check_adt_tag_fits(self, n: *Declarations::EnumDecl, bi: *BuiltinInfo) {
        var bits = bi->bits
        if bi->is_signed() && bits > 0 {
            bits = bits - 1
        }

        if bits == 0 || bits >= 32 { // the target-width pair is at least 32 bits.
            return
        }

        var cap   = (1 as usize) << bits
        var count = n->variants.size()
        if count <= cap {
            return
        }

        var want = if (count <= 65536) => ("u16") else => "u32"
        var b = self.sc->diag->report(
            DiagID::R067E,
            unwrap!(n->underlying)->range.start,
            f"an enum's underlying type is its tag's, and '{bi->spelling}' cannot hold its {count} variants",
        )

        b.first(unwrap!(n->underlying)->range, f"holds {cap} tag values")
        b.note(
            n->name.range.start,
            f"'{decl_name(n, self.sc->ctx)}' declares {count} variants, tagged 0 to {count - 1}",
        )

        b.fix(unwrap!(n->underlying)->range, want, f"declare it 'derives {want}'")
        b.emit()
        unwrap!(n->underlying)->poison()
    }

    /// # Decl helpers

    /// Probe the enclosing type bodies, innermost first, for `imm`. The escape
    /// hatch for a scope the DC chain cannot reach: today only an `extend`
    /// body, whose parent is the TU rather than the type it extends.
    ///
    /// An unfilled instance (`extend Box<i32>` before M2) has an empty table;
    /// its nested types live on the pattern it was instantiated from, so walk
    /// that instead (#12), the same substitution `Self::Inner` makes above.
    /// An instance of an IMPORTED template is filled first (`extend
    /// cont<i32>` then bare `size_type`), and its table lives in the
    /// header's TU, keyed by that TU's imms, so the probe carries the
    /// spelling, as the `::` walk does, rather than trusting index agreement.
    priv fn _lookup_in_selfs(self, imm: u32, const spelling: string) -> SemaLookupResult {
        var n = self._selfs.size()
        for var i: usize = 0; i < n; ++i {
            var *d? = self._self_decl_of(self._selfs[n - 1 - i])
            if d == &null { // `extend i32`: no scope to look in.
                continue
            }

            MemberLookup::ensure_filled(self.sc, d)
            // An unfilled instance, or a dependent `Store<*P>` (a partial's
            // own Self, `extend <P> Store<*P>`): the body the args select.
            var *b? = self.sc->record_body(self._selfs[n - 1 - i])
            if b != &null {
                d = b
            }

            var *dc? = NameLookup::context_of(d)
            if dc == &null {
                continue
            }

            var r = self.sc->lookup.in_context(
                dc,
                DeclName::ident(imm),
                spelling,
            )

            if r.found() {
                return r
            }
        }

        return SemaLookupResult::not_found()
    }

    priv fn _lookup_local_type(self, imm: u32) -> *Decl? {
        if imm == u32::MAX {
            return &null
        }

        var n = self.ltypes.size()
        for var i: usize = 0; i < n; ++i {
            var *d? = self.ltypes[n - 1 - i].find(imm)
            if d != &null {
                return d
            }
        }

        return &null
    }

    /// The name a type declaration written at statement scope is found
    /// by; u32::MAX for any other kind.
    prot fn _local_type_imm(self, d: *Decl) -> u32 {
        if !(isa<Declarations::ClassDecl>(d)
            || isa<Declarations::StructDecl>(d)
            || isa<Declarations::UnionDecl>(d)
            || isa<Declarations::InterfaceDecl>(d)
            || isa<Declarations::EnumDecl>(d)
            || isa<Declarations::TypeAliasDecl>(d)) {
            return u32::MAX
        }

        return decl_name_imm(d, self.sc->ctx)
    }

    /// Declared BEFORE its body is walked so a self-referential local type
    /// (`class Node { var next: *Node }`) resolves.
    fn traverse_decl_stmt(self, n: *DeclStmt) -> *DeclStmt {
        if is_null_addr(n) {
            return n
        }

        if self.dyn()->walkup_decl_stmt(n) == false {
            return n
        }

        if is_null_addr(n->decl) {
            return n
        }

        var imm = self._local_type_imm(n->decl)
        if imm != u32::MAX && !self.ltypes.is_empty() {
            self.ltypes[self.ltypes.size() - 1].declare(imm, n->decl)
        }

        n->decl = unwrap!(self.dyn()->dispatch_decl(n->decl))
        return n
    }

    /// Every variable but an `eval` one may be a runtime array: a local, a
    /// global, a `static` or a `thread` variable (the last three are
    /// built by a start-up or first-use initializer).
    fn traverse_variable_decl(self, n: *Declarations::VariableDecl) -> *Declarations::VariableDecl {
        if is_null_addr(n) || n->storage == Declarations::StorageClass::Eval {
            return RecursiveASTVisitor<TypeResolution>::traverse_variable_decl(
                self,
                n,
            )
        }

        var mark = self._rt_push(n->type_)
        var *r = RecursiveASTVisitor<TypeResolution>::traverse_variable_decl(
            self,
            n,
        )

        self._rt_pop(mark)
        return r
    }

    /// Every brace scope is a frame. A function body pushes one too (via
    /// this, from traverse_block); a frame per block is cheap and makes
    /// shadowing between sibling blocks right for free.
    fn traverse_compound_stmt(self, n: *CompoundStmt) -> *CompoundStmt {
        if is_null_addr(n) {
            return n
        }

        self.ltypes.push(LocalScope())
        var *out = RecursiveASTVisitor<TypeResolution>::traverse_compound_stmt(
            self,
            n,
        )

        self.ltypes.pop()
        return out
    }

    /// Same keyword handling as N: `self` is KwSelf, not an identifier.
    priv fn _name_imm(self, tok: Token) -> u32 {
        return self.sc->ctx->get_ident_imm(tok)
    }

    /// # specialization registration

    priv fn _register_specs_in(self, dc: *DeclContext?) {
        if dc == &null {
            return
        }

        var type_body = dc->is_type_scope()
        for var i: usize = 0; i < dc->dc_decls.size(); ++i {
            var *d = *dc->dc_decls.get(i)
            if is_null_addr(d) {
                continue
            }

            if type_body && isa<Declarations::VisibilityGroupDecl>(d) { // same rule as N(a) / RAV.
                continue
            }

            for_each_unwrapped_decl(
                d,
                fn (x: *Decl) { self._register_spec_decl(x) },
            )
        }
    }

    priv fn _register_spec_decl(self, d: *Decl) {
        if isa<Declarations::ModuleDecl>(d) {
            self._register_specs_in(NameLookup::context_of(d))
            return
        }

        var k = decl_spec_kind(d)
        // `extend <> Store<bool>` / `extend <P> Store<*P>` are extensions
        // whose TARGET is the specialization; they specialize nothing
        // themselves. Registered, they found no primary and were poisoned
        // silently, which hid their members from codegen (lookup ignores
        // the poison; EmitPlan's scope walk does not).
        if (k == Declarations::SpecKind::Explicit || k == Declarations::SpecKind::Partial)
            && (!isa<Declarations::FunctionDecl>(d))
            && !isa<Declarations::ExtensionDecl>(d) {
            self._register_type_spec(d) // function specs: OverloadResolution's.
        }

        var *child? = NameLookup::context_of(d)
        if child != &null && child->is_type_scope() {
            self._register_specs_in(child)
        }
    }

    /// Resolve a spec's args in ITS scope, find its primary, register.
    /// Idempotent: `instantiated_from` doubles as the done-mark, so the
    /// position warning below fires once per specialization however many
    /// times registration is attempted.
    priv fn _register_type_spec(self, d: *Decl) {
        if d->is_poisoned() {
            return
        }

        if decl_instantiated_from(d) != &null {
            return
        }

        self._warn_if_local_spec(d)
        var *primary? = self._primary_of_spec(d)
        if primary == &null {
            d->poison()
            return
        } // diagnosed inside.

        decl_set_instantiated_from(d, primary)
        var *prim = unwrap!(primary)
        self._demand_value_types(decl_generic_params(prim), prim)

        var saved = self._enter_decl_scope(d)

        var sargs         = decl_spec_args(d)
        var args: [*Type]
        var ok            = true
        var dep           = false
        var packs         = PatternPacks()
        for var i: usize = 0; i < sargs.size(); ++i {
            var *a = sargs[i]
            if is_null_addr(a) {
                ok = false
                continue
            }

            self.traverse_spec_arg(a) // memoized; the main walk's dispatch is then a no-op.
            if a->is_poisoned() || a->canonical == &null {
                ok = false
                continue
            }

            // `X<A, Rest>` for `X<A, Rest...>`: a pack named bare. Its
            // canonical is the expansion's, so it is refused here, before
            // the registry could match it as one.
            if !PackChecking(self.sc).pattern_arg(a, d) {
                ok = false
                continue
            }

            // A value slot takes a value or a value parameter, a type slot a
            // type, as at a use; a mismatch would reach the backend as a
            // template argument of the wrong kind.
            if !isa<PackExpansionType>(a) {
                var pgs = decl_generic_params(prim)
                var slot = GenericArgs::positional_slot(pgs, i)
                var gp: *Declarations::GenericParamDecl? = null
                if slot != usize::MAX {
                    gp = pgs[slot]
                }

                var ga = GenericArgs(self.sc)
                if !ga.kind_fits(prim, gp, unwrap!(a->canonical), a) {
                    ok = false
                    continue
                }

                var *v? = ga.slot_value(prim, gp, unwrap!(a->canonical), &args, a->range)
                if v == &null {
                    ok = false
                    continue
                }

                a->canonical = v
            }

            packs.dispatch_type(a)
            if isa<PackExpansionType>(a) && i + 1 == sargs.size() {
                packs.last.push(a)
            }

            if a->is_dependent() || a->is_instantiation_dependent() {
                dep = true
            }

            args.push(unwrap!(a->canonical))
        }

        // The pack shapes the registry matches (InstantiationRegistry::
        // _match_seq). Any other is refused rather than registered: the
        // registry would never select it while clang selected it per
        // instance, so a member the two bodies disagree on would be a
        // false error in Kairo or a different type in C++.
        if ok && !self._pattern_packs_ok(d, &packs) {
            ok = false
        }

        // A `requires`-selected partial's clause is read by the registry's
        // selection (Compiler/Spec/Generics.md#where-groups-on-generic-functions): resolve its types here, in the partial's
        // scope, before any instance is selected against it.
        if decl_requires_clause(d) != &null {
            self.dyn()->dispatch_expr(decl_requires_clause(d))
        }

        self._leave_decl_scope(&saved)
        if !ok {
            d->poison()
            return
        }

        if decl_spec_kind(d) == Declarations::SpecKind::Partial || dep {
            // A `requires`-selected partial (Compiler/Spec/Generics.md#where-groups-on-generic-functions): the registry
            // selects it where its pattern matches AND its clause holds at
            // the instance's arguments (InstantiationRegistry::
            // requires_holds). A conjunct `P impl I` on one of its own
            // type parameters is Sema's to answer (SemaContext::
            // settle_entry); any other conformance is refused at the
            // partial.
            var *bad? = self._unselectable_conformance(d)
            if bad != &null {
                self._requires_partial_unsupported(d, bad)
                d->poison()
                return
            }

            // `<T, ...R> Seq<T, R...>` beside `<T, ...R> Seq` with no
            // clause to select it: the primary written again. The parser
            // files an expansion as a pattern (it cannot count the
            // primary's parameters), so the redefinition N reports for
            // `<T> Box<T>` is reported here.
            if self._is_primary_form(d, primary) {
                var nm = decl_name(d, self.sc->ctx)
                self.sc->diag->report(
                    DiagID::R029E,
                    d->range.start,
                    f"redefinition of '{nm}'",
                ).first(d->range)->note(
                    DiagCode(DiagID::R029N),
                    primary->range.start,
                    f"previous definition of '{nm}' is here",
                )->child_first(primary->range)->emit()
                d->poison()
                return
            }

            if self._undeducible_param(d, &args) {
                d->poison()
                return
            }

            if self._check_partial_twin(prim, d, args) {
                return
            }

            // A pattern: the registry matches it against each concrete
            // instance's args as the instance is minted. Never a
            // RecordType::decl. The representative, because its params'
            // GenericParamType owner is, and matching binds by owner.
            self.sc->instances->register_partial(
                primary,
                NameLookup::representative(d),
            )

            return
        }

        var *e? = self.sc->instances->register_explicit(
            primary,
            unsafe &args,
            d,
            self.sc->ctx->fid,
        )

        if e == &null {
            return
        }

        if e->decl == d { // first spec for these args.
            self._check_spec_twin(primary, unwrap!(e), d)
            return
        }

        var nm = decl_name(d, self.sc->ctx)
        if !e->is_explicit {
            self.sc->diag->report(
                DiagID::R043E,
                d->range.start,
                f"explicit specialization of '{nm}' after it was already instantiated with these arguments",
            ).first(d->range)->note(
                DiagCode(DiagID::R043N),
                unwrap!(e->decl)->range.start,
                "first instantiated here; a specialization must precede every use of it",
            )->child_first(unwrap!(e->decl)->range)->emit()
            d->poison()
            return
        }

        if e->home_fid != self.sc->ctx->fid {
            self.sc->diag->report(
                DiagID::R044E,
                d->range.start,
                f"explicit specialization of '{nm}' redeclared in a different file",
            ).first(d->range)->note(
                DiagCode(DiagID::R044N),
                unwrap!(e->decl)->range.start,
                previously_declared_here(),
            )->child_first(unwrap!(e->decl)->range)->emit()
            d->poison()
            return
        }

        // Same file, same args, second explicit spec: fwd + def, or a redefinition.
        self._link_spec(e, unwrap!(e->decl), d)
    }

    /// An explicit specialization written inside a function, closure, or
    /// block body. LEGAL in Kairo and unambiguously GLOBAL: specialization
    /// matching is structural on the arguments and not scope-sensitive, so
    /// once the spec exists in a translation unit every use of those
    /// arguments matches it, including uses that cannot see this
    /// declaration, and including C++ code that includes the emitted header.
    /// There is no scope-restricted form to offer instead, which is why C++
    /// forbids the position outright ([temp.expl.spec]).
    ///
    /// Warned rather than rejected so the message can say what the semantics
    /// ARE, which an error could not. Promote to an error if users ask for
    /// it: warn-to-error is a compatible tightening and the reverse is not.
    ///
    /// Placed in _register_type_spec rather than in traverse_class_decl
    /// because the same late-registration block is duplicated in
    /// traverse_struct_decl and traverse_union_decl; one call site here
    /// covers all three.
    priv fn _warn_if_local_spec(self, d: *Decl) {
        var *dc? = d->lexical_dc
        if dc == &null {
            return
        }

        if dc->is_type_scope() {
            return
        }

        if dc->is_translation_unit() {
            return
        }

        if dc->dc_kind == DeclContextKind::Module {
            return
        }

        var nm = decl_name(d, self.sc->ctx)
        self.sc->diag->report(
            DiagID::R045W,
            d->range.start,
            f"explicit specialization of '{nm}' is written inside a function body",
        ).first(d->range)->note(
            DiagCode(DiagID::R045N),
            d->range.start,
            f"specializations are global regardless of where they are written; this one applies to every use of '{nm}' in the program, including uses that cannot see this declaration",
        )->note(
            DiagCode(DiagID::R045N),
            d->range.start,
            "write it at module scope to make that visible",
        )->emit()
    }

    /// Partial `d` has no `requires` clause and its pattern is `primary`'s
    /// parameter list over its own parameters: each in order, a pack
    /// where the primary has one. It specializes nothing.
    priv fn _is_primary_form(self, d: *Decl, primary: *Decl) -> bool {
        if decl_requires_clause(d) != &null {
            return false
        }

        var sargs = decl_spec_args(d)
        var gps   = decl_generic_params(d)
        var pgs   = decl_generic_params(primary)
        if sargs.size() != gps.size() || gps.size() != pgs.size() {
            return false
        }

        var *rep? = NameLookup::representative(d)
        for var i: usize = 0; i < sargs.size(); ++i {
            if is_null_addr(sargs[i]) || is_null_addr(pgs[i]) {
                return false
            }

            var *g? = dyn_cast_if_present<GenericParamType>(sargs[i]->canonical)
            if g == &null
                || NameLookup::representative(g->owner) != rep
                || (g->param_index as usize) != i
                || g->is_pack != pgs[i]->is_pack {
                return false
            }
        }

        return true
    }

    /// Partial `d` has a generic parameter its pattern (`args`, canonical)
    /// never names, directly or inside another argument: no argument list
    /// binds it, so the registry would never select `d` and every instance
    /// would take the primary without a word. Ill-formed at the
    /// declaration, as C++ makes it ([temp.spec.partial.match]). One
    /// error per such parameter.
    priv fn _undeducible_param(self, d: *Decl, args: *[*Type]) -> bool {
        var *rep? = NameLookup::representative(d)
        if rep == &null {
            return false
        }

        var unbound: [usize]
        if !self.sc->instances->unbound_params(unwrap!(rep), *args, &unbound)
            || unbound.size() == 0 {
            return false
        }

        var gps   = decl_generic_params(d)
        var sargs = decl_spec_args(d)
        var nm    = decl_name(d, self.sc->ctx)
        var pat   = d->range
        if sargs.size() > 0 && !is_null_addr(sargs[0]) && !is_null_addr(sargs[sargs.size() - 1]) {
            pat = SourceRange(
                sargs[0]->range.start,
                sargs[sargs.size() - 1]->range.end,
            )
        }

        var reported = false
        for var i: usize = 0; i < unbound.size(); ++i {
            var ix = unbound[i]
            if ix >= gps.size() || is_null_addr(gps[ix]) {
                continue
            }

            var *gp = gps[ix]
            var pn  = self.sc->ctx->get_spelling(gp->name)
            var b = self.sc->diag->report(
                DiagID::SC466E,
                gp->range.start,
                f"partial specialization of '{nm}' never names its generic parameter '{pn}' in its pattern, so '{pn}' cannot be deduced",
            )

            b.first(gp->range)
            b.note(
                DiagCode(DiagID::SC466N),
                pat.start,
                f"the pattern binds no argument to '{pn}'; this partial specialization would never be selected",
            )->child_first(pat)

            b.emit()
            reported = true
        }

        return reported
    }

    /// Whether partial `d`'s pack expansions are ones the registry binds a
    /// pack from: each expands `d`'s own type pack, bare, and ends its
    /// argument list, and the pack is `d`'s last generic parameter (its
    /// bindings are laid out as an instance's arguments are, a pack's
    /// elements last). One SC116E at the first that is not, false then.
    priv fn _pattern_packs_ok(self, d: *Decl, packs: *PatternPacks) -> bool {
        var *rep? = NameLookup::representative(d)
        if !self._pack_is_last(d, decl_generic_params(d), true) {
            return false
        }

        for var i: usize = 0; i < packs->all.size(); ++i {
            var *pk  = packs->all[i]
            var ends = false
            for var k: usize = 0; k < packs->last.size(); ++k {
                if packs->last[k] == pk {
                    ends = true
                    break
                }
            }

            var *g? = dyn_cast_if_present<GenericParamType>(
                canon_unqual(pk->canonical),
            )

            var own = g != &null && g->is_pack && NameLookup::representative(g->owner) == rep
            if ends && own {
                continue
            }

            self._pattern_pack_unsupported(
                d,
                pk->range,
                if (own) => ("a partial specialization whose pattern expands its pack before the end of an argument list is not yet supported")
                else => "a partial specialization whose pattern expands a pack that is not its own type pack is not yet supported",
                "this partial specialization is never selected; end the argument list with the pack (`X<A, Rest...>`), or write an explicit specialization per argument list",
            )

            return false
        }

        return true
    }

    /// Whether `d`'s type pack, if any, is its last generic parameter (a
    /// misplaced_pack gets no arguments of its own). One SC116E at the
    /// first pack that is not last, false then. `partial`: `d` is a partial
    /// specialization, which is then never selected.
    priv fn _pack_is_last(self,
                          d:       *Decl,
                          gps:     FrozenList<*Declarations::GenericParamDecl>,
                          partial: bool) -> bool {
        var *pk? = misplaced_pack(gps)
        if pk == &null {
            return true
        }

        var nm = decl_name(d, self.sc->ctx)
        if partial {
            self._pattern_pack_unsupported(
                d,
                pk->range,
                "a partial specialization whose type pack is not its last generic parameter is not yet supported",
                "this partial specialization is never selected; declare the pack last",
            )
        } else {
            var what = if (isa<Declarations::FunctionDecl>(d)) => ("function") else => "type"
            // every use is poisoned (decl_has_no_instance), so the rest of
            // the file still gets its checks
            self.sc->contained_errors += 1
            self._pattern_pack_unsupported(
                d,
                pk->range,
                f"a generic {what} whose type pack is not its last generic parameter is not yet supported",
                f"'{nm}' has no instance; declare the pack last",
            )
        }

        return false
    }

    priv fn _pattern_pack_unsupported(self,
                                      d:          *Decl,
                                      at:         SourceRange,
                                      const what: string,
                                      const help: string) {
        var b = self.sc->diag->report(DiagID::SC116E, at.start, what.copy())
        b.first(at)
        b.note(DiagCode(DiagID::SC116N), d->range.start, help.copy())->child_first(
            d->range,
        )

        b.emit()
    }

    /// The first conjunct of partial `d`'s clause that holds a conformance
    /// selection does not decide, or null. Decided: a top-level conjunct
    /// `P impl I`, P one of `d`'s own type parameters and not its pack,
    /// which Sema answers per instance and the emitted clause repeats as
    /// I's concept. Not decided: `derives`, a conformance of anything
    /// else (`P::Item impl I`), and one inside `!`, `||` or parentheses.
    priv fn _unselectable_conformance(self, d: *Decl) -> *Expr? {
        var leaves: [*Expr]
        conjuncts(decl_requires_clause(d), &leaves)
        var gps = decl_generic_params(d)
        for var i: usize = 0; i < leaves.size(); ++i {
            var *c? = dyn_cast<ConstraintExpr>(leaves[i])
            if c == &null {
                if self._has_conformance_conjunct(leaves[i]) {
                    return leaves[i]
                }

                continue
            }

            if c->is_derives() {
                return leaves[i]
            }

            var *id? = dyn_cast_if_present<NamedIdentExpr>(c->lhs)
            var *gp? = if (id != &null) => (dyn_cast_if_present<Declarations::GenericParamDecl>(
                           id->resolved_decl,
                       ))
                       else => &null
            var mine = false
            for var k: usize = 0; k < gps.size(); ++k {
                if gp != &null && gps[k] == gp && !gp->is_pack {
                    mine = true
                }
            }

            if !mine {
                return leaves[i]
            }
        }

        return &null
    }

    /// A conformance (`P impl I`, `P derives B`) anywhere under `rc`.
    priv fn _has_conformance_conjunct(self, rc: *Expr?) -> bool {
        if rc == &null {
            return false
        }

        if isa<ConstraintExpr>(rc) {
            return true
        }

        if isa<ParenExpr>(rc) {
            return self._has_conformance_conjunct(cast<ParenExpr>(rc)->inner)
        }

        if isa<BinaryOperatorExpr>(rc) {
            var *b = cast<BinaryOperatorExpr>(rc)
            return self._has_conformance_conjunct(b->lhs) || self._has_conformance_conjunct(b->rhs)
        }

        if isa<UnaryOperatorExpr>(rc) {
            return self._has_conformance_conjunct(
                cast<UnaryOperatorExpr>(rc)->operand,
            )
        }

        return false
    }

    /// `struct <P> X<*P> requires P derives B`: a partial selected by a
    /// conformance selection does not decide (_unselectable_conformance),
    /// `at` the conjunct.
    priv fn _requires_partial_unsupported(self, d: *Decl, at: *Expr) {
        var *c?     = dyn_cast<ConstraintExpr>(at)
        var by_base = c != &null && c->is_derives()
        var b = self.sc->diag->report(
            DiagID::SC116E,
            d->range.start,
            if (by_base) => ("a partial specialization selected by a 'derives' bound is not yet supported")
            else => "a partial specialization selected by a conformance other than 'P impl I' on one of its own type parameters is not yet supported",
        )

        b.first(at->range)
        b.note(
            DiagCode(DiagID::SC116N),
            d->range.start,
            "a 'requires' clause that selects a partial may hold `P impl I` on its own type parameters and tests of sizes, alignments and constants (`requires sizeof P <= 8`); the primary is used for every instance",
        )

        b.emit()
    }

    /// `e`'s partial selection (an ambiguity, or a clause that could not be
    /// decided), met at the written mention `at`: reported once per build,
    /// by the first mention in the one-thread order of files. On the driver
    /// that is whoever claims first, as here. In a parallel front it is not
    /// (the fronts of files that do not import each other race), so the
    /// mention is only recorded, unless both latches are gone already, and
    /// the driver claims it at the group's turn (FrontendAction::
    /// _settle_once, which calls back with the log unset).
    pub fn report_selection(self, e: *InstanceEntry, at: SourceRange) {
        // A selection that waits on a conformance, or rests on one assumed
        // while types are being resolved, is not final: ConformanceChecking
        // settles it and reports it at the instance's use.
        if e->pending || e->provisional {
            return
        }

        if self.sc->once_log != &null {
            var amb = e->ambiguous_a != &null
                && !self.sc->instances->taken(e, InstanceLatch::Ambiguity)
            var und = e->undecided != &null
                && !self.sc->instances->taken(e, InstanceLatch::Undecided)
            if amb || und {
                var m = OnceMention{}
                m.sc    = self.sc
                m.entry = e
                m.at    = at
                self.sc->once_log->push(m)
            }

            return
        }

        if e->ambiguous_a != &null && self.sc->instances->claim(e, InstanceLatch::Ambiguity) {
            self._ambiguous_partials(e, at)
        }

        if e->undecided != &null && self.sc->instances->claim(e, InstanceLatch::Undecided) {
            self._undecided_partial(e, at)
        }
    }

    /// A partial matched `e`'s arguments by pattern, but its clause could
    /// not be decided there (InstanceEntry::undecided): not selected, and
    /// reported once, at the first written mention, so C++ never picks a
    /// body Kairo did not type against. The caller holds the claim.
    priv fn _undecided_partial(self, e: *InstanceEntry, at: SourceRange) {
        var nm = decl_name(e->primary, self.sc->ctx)
        var b = self.sc->diag->report(
            DiagID::SC158E,
            at.start,
            f"cannot decide whether a partial specialization of '{nm}' applies to these arguments",
        )

        b.first(at)
        b.note(
            DiagCode(DiagID::SC158N),
            unwrap!(e->undecided)->range.start,
            self.sc->undecided_partial_note(e),
        )

        b.emit()
    }

    /// Two partial specializations match `e`'s args and neither is more
    /// specialized than the other: C++ rejects the instance, so Kairo does,
    /// at the first written mention of it (one report per instance; later
    /// mentions and unwritten ones, such as a substitution, stay quiet). The
    /// caller holds the claim.
    priv fn _ambiguous_partials(self, e: *InstanceEntry, at: SourceRange) {
        var nm = decl_name(e->primary, self.sc->ctx)
        var b = self.sc->diag->report(
            DiagID::SC157E,
            at.start,
            f"ambiguous partial specializations of '{nm}' for these arguments",
        )

        b.first(at)
        b.note(
            DiagCode(DiagID::SC157N),
            unwrap!(e->ambiguous_a)->range.start,
            "matches this partial specialization",
        )

        b.note(
            DiagCode(DiagID::SC157N),
            unwrap!(e->ambiguous_b)->range.start,
            "and this one, and neither is more specialized than the other",
        )

        b.emit()
    }

    /// The primary this spec specializes: same name, same kind, not itself a
    /// spec, visible from the spec's scope. Sole home of "no primary".
    priv fn _primary_of_spec(self, d: *Decl) -> *Decl? {
        var *scope? = d->semantic_dc
        var imm     = self._decl_name_imm(d)
        if scope == &null || imm == u32::MAX {
            return &null
        }

        // A Kairo spec of an IMPORTED primary has its semantic scope in the
        // header's TU, keyed by that TU's imms: probe it by spelling, then
        // fall back to where the spec was written (unqualified_out_of_line).
        // A spec whose scope is this TU's walks exactly as before.
        var r     = SemaLookupResult::not_found()
        var *lex? = d->lexical_dc
        if lex != &null && NameLookup::tu_of(scope) != NameLookup::tu_of(lex) {
            var *imms? = self.sc->ctx->get_imm_table()
            var sp     = if (imms != &null) => (imms->get_ident(imm)) else => ""
            r = self.sc->lookup.unqualified_out_of_line(
                scope,
                DeclName::ident(imm),
                sp,
                lex,
            )
        } else {
            r = self.sc->lookup.unqualified(scope, DeclName::ident(imm))
        }

        if r.found() {
            for var i: usize = 0; i < unwrap!(r.cell)->size(); ++i {
                var *c? = unwrap!(r.cell)->get(i)
                if c == &null || c->kind != d->kind {
                    continue
                }

                if NameLookup::is_specialization(c) {
                    continue
                }

                return NameLookup::representative(c)
            }
        }

        // A use of it may have reported this first (see the use-site R042E).
        if d->is_poisoned() {
            return &null
        }

        d->poison()
        var nm = decl_name(d, self.sc->ctx)
        self.sc->diag->report(
            DiagID::R042E,
            d->range.start,
            f"'{nm}' is declared as a specialization, but no primary template named '{nm}' is visible here",
        ).first(d->range)->emit()
        return &null
    }

    /// `d`, the first explicit specialization for its arguments, beside an
    /// earlier one of the same primary whose arguments are the same C++
    /// types (TypeUtil::cxx_same): `class <> V<*P>` and `class <> V<unsafe
    /// *P>` are both the C++ class `V<P*>`, defined twice in the backend.
    priv fn _check_spec_twin(self, primary: *Decl?, e: *InstanceEntry, d: *Decl) {
        var all: [*InstanceEntry]
        self.sc->instances->explicits_of(primary, &all)
        for var i: usize = 0; i < all.size(); ++i {
            var *o = all[i]
            if o == e || o->decl == &null {
                continue
            }

            if self._report_spec_twin(unwrap!(o->decl), d, o->args, e->args) {
                return
            }
        }
    }

    /// Partial `d` (its pattern `args`, canonical) beside an earlier partial
    /// of `primary` with one pattern: R029E when the two are one pattern over
    /// renamed parameters (`<X> V<*X>` twice), R052E when they differ only in
    /// what the backend cannot tell apart (`<X> V<*X>` and `<X> V<unsafe *X>`
    /// are both the C++ partial `V<X*>`). `d`'s parameters are read over the
    /// earlier partial's, position by position. Bounded partials and ones
    /// with a `requires` clause are ordered by constraint, never compared.
    /// True when reported; `d` is poisoned then.
    priv fn _check_partial_twin(self, primary: *Decl, d: *Decl, const args: [*Type]) -> bool {
        var *rep? = NameLookup::representative(d)
        if rep == &null || !decl_unbounded(d) {
            return false
        }

        var unsafe *ps = self.sc->instances->partials_of(primary)
        if ps == &null {
            return false
        }

        for var i: usize = 0; i < ps->size(); ++i {
            var *o = (*ps)[i]
            if o == rep || o->is_poisoned() || !decl_unbounded(o) {
                continue
            }

            var oargs = decl_spec_args(o)
            if oargs.size() != args.size() {
                continue
            }

            var sub = Substitution(self.sc)
            if !sub.bind_redecl(o, unwrap!(rep)) {
                continue
            }

            var theirs: [*Type]
            var mine:   [*Type]
            var exact           = true
            for var k: usize = 0; k < args.size(); ++k {
                var *b? = sub.substitute(args[k])
                if is_null_addr(oargs[k]) || oargs[k]->canonical == &null || b == &null {
                    break
                }

                theirs.push(unwrap!(oargs[k]->canonical))
                mine.push(unwrap!(b))
                if theirs[k] != mine[k] {
                    exact = false
                }
            }

            if mine.size() != args.size() {
                continue
            }

            if !exact {
                if self._report_spec_twin(o, d, theirs, mine) {
                    return true
                }

                continue
            }

            var ka = self._spec_label(d, theirs)
            var kb = self._spec_label(d, args)
            self.sc->diag->report(
                DiagID::R029E,
                d->range.start,
                f"redefinition of partial specialization '{kb}'",
            ).first(d->range)->note(
                DiagCode(DiagID::R029N),
                o->range.start,
                f"previous definition of '{ka}' is here",
            )->child_first(o->range)->emit()
            d->poison()
            return true
        }

        return false
    }

    /// R052E at `d`, its note at `o`, when two specializations of one
    /// primary at `oargs` and `dargs` (canonical, `d`'s read over `o`'s
    /// parameters for a partial) are one C++ specialization. True when
    /// reported.
    priv fn _report_spec_twin(self,
                              o:           *Decl,
                              d:           *Decl,
                              const oargs: [*Type],
                              const dargs: [*Type]) -> bool {
        if oargs.size() != dargs.size() {
            return false
        }

        var tu = TypeUtil(self.sc)
        for var k: usize = 0; k < dargs.size(); ++k {
            if !tu.cxx_same(oargs[k], dargs[k], true) {
                return false
            }
        }

        var ka = self._spec_label(d, oargs)
        var kb = self._spec_label(d, dargs)
        tu.report_cxx_twin(
            o,
            d,
            f"'{ka}' and '{kb}' are the same C++ specialization on this target",
            f"'{ka}' declared here",
        )

        return true
    }

    /// `V<*P>`: specialization `d`'s name over `args`.
    priv fn _spec_label(self, d: *Decl, const args: [*Type]) -> string {
        var tu = TypeUtil(self.sc)
        var s  = decl_name(d, self.sc->ctx) + "<"
        for var k: usize = 0; k < args.size(); ++k {
            if k > 0 {
                s += ", "
            }

            s += tu.str(args[k])
        }

        return s + ">"
    }

    /// Link `b` into `a`'s redeclaration ring (a forward-declared
    /// specialization and its definition) and point the ring's canonical at
    /// the definition, or at the first declaration when none defines. True
    /// when both define.
    // TODO(DUCK-GENERIC): T uses canonical_decl, definition, first_decl, is_this_definition, retarget_canonical, set_prev.
    priv static fn <T: type> _link_spec_pair(a: *T, b: *T) -> bool {
        if a->canonical_decl() != b->canonical_decl() {
            b->set_prev(unsafe (a as unsafe *T))
        }

        var        both = a->is_this_definition && b->is_this_definition
        var unsafe *def = a->definition()
        a->retarget_canonical(
            if (def != &null) => (def) else => a->first_decl(),
        )

        return both
    }

    /// fwd-declared spec + its definition. Both define -> redefinition.
    priv fn _link_spec(self, e: *InstanceEntry, prev: *Decl, cur: *Decl) {
        var both = false
        if isa<Declarations::ClassDecl>(prev) {
            both = TypeResolution::_link_spec_pair<Declarations::ClassDecl>(
                cast<Declarations::ClassDecl>(prev),
                cast<Declarations::ClassDecl>(cur),
            )
        } else if isa<Declarations::StructDecl>(prev) {
            both = TypeResolution::_link_spec_pair<Declarations::StructDecl>(
                cast<Declarations::StructDecl>(prev),
                cast<Declarations::StructDecl>(cur),
            )
        } else if isa<Declarations::UnionDecl>(prev) {
            both = TypeResolution::_link_spec_pair<Declarations::UnionDecl>(
                cast<Declarations::UnionDecl>(prev),
                cast<Declarations::UnionDecl>(cur),
            )
        } else {
            return
        }

        if both {
            var nm = decl_name(cur, self.sc->ctx)
            var rb = self.sc->diag->report(
                DiagID::R029E,
                cur->range.start,
                f"redefinition of specialization '{nm}'",
            )

            rb.first(cur->range)->note(
                DiagCode(DiagID::R029N),
                prev->range.start,
                "previous definition is here",
            )->child_first(prev->range)
            self.sc->note_macro_origin(&rb, cur)
            rb.emit()
            cur->poison()
            return
        }

        self.sc->instances->retarget(e, NameLookup::representative(prev))
    }

    /// The name a specialization's primary is looked up by: a record's,
    /// an enum's or an interface's; u32::MAX for any other kind.
    priv fn _decl_name_imm(self, d: *Decl) -> u32 {
        if !(isa<Declarations::ClassDecl>(d)
            || isa<Declarations::StructDecl>(d)
            || isa<Declarations::UnionDecl>(d)
            || isa<Declarations::EnumDecl>(d)
            || isa<Declarations::InterfaceDecl>(d)) {
            return u32::MAX
        }

        return decl_name_imm(d, self.sc->ctx)
    }
}
