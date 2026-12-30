/// --- The Kairo Project ---------------------- Codegen/Plan/EmitPlan.k --- ///
///
/// Per emitted TU, work out every declaration the C++ needs, how
/// much of each (`class X;` or the body-less definition), and the
/// order they must appear in.
///
///   \par Where its parts are
///     This file holds the plan's types, the class with its fields, run(),
///     the RecursiveASTVisitor hooks (visit_*, kept in the class body with
///     the base they override), the dump and the predicates every part uses.
///     The rest of its methods are `extend EmitPlan` blocks, one file per
///     concern, reaching the fields as `prot` (Codegen/module.k makes
///     Codegen/ one module); a helper only its own part calls stays `priv`
///     there. Callers in other files use members of every part, so this file
///     re-exports the parts (`pub import`):
///       Homes.k            file order, the import graph, instance homes
///       Friends.k          borrowed hidden decls, record friends
///       Roots.k            own decls, extension scopes, uses, eval vars
///       Witness.k          witness pieces
///       Early.k            early items, visible bodies, a body's admits
///       Admit.k            the working set and its closure
///       Layout.k           layout queries, value-parameter records
///       Order.k            the emission order
///
///   \detail
///     Compiler/Spec/Imports.md#model: imports are erased at name resolution.
///     After N and ChainBinding every use site holds a `*Decl`, and the decl
///     knows its own home through the DeclContext chain. Nothing here reads an
///     `ImportDecl`. What a C++ TU needs is a DECLARATION of everything it
///     names, own decls included, since the class definition text must
///     come from one emitter wherever it lands (invariant 12).
///
///     Four tiers (Compiler/Spec/Codegen.md#tiers plus the instantiation tier):
///
///       0  every namespace-scope type as a forward declaration, and every
///          extension scope (`struct __kairo_ext_X;`) the plan touches
///       1  type definitions, topologically sorted on Complete edges only;
///          an extension scope's definition after its target's
///       2  function and namespace-scope variable declarations (`extern`),
///          any order (extension members are not here: they are static
///          members of their scope)
///       3  explicit instantiations: `template class X<A>;` in the instance's
///          home TU, `extern template ...` everywhere else
///
///     Three modes decide the ROOTS; the closure and ordering are identical:
///
///       Preamble  every own decl (all visibilities) + everything foreign it
///                 reaches. What the TU's .cpp starts with.
///       Header    own `pub` decls + what they reach. What the module's
///                 .hh contains; the emitter turns a foreign Complete entry
///                 into an `#include` and a foreign Fwd entry into a
///                 forward declaration.
///       Include   a Header's roots and bodies, emitted as a Preamble is:
///                 foreign entries inline, no directive. What
///                 `#include "foo.k"` gives a C++ TU (Backend/
///                 IncludeEmitter.k): a priv or internal decl gets there
///                 only when an inline or template body names it.
///
///     A Complete cycle is TypeCycleCheck's to report, in sema; here the
///     sort asserts. Output is ordered by (fid, offset) inside a tier so the
///     same input produces the same plan on every machine.
///
///   Import law: CodegenContext only.
///
///   Phase: CODEGEN (produces CodegenPhase::Planned)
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
ffi "c++" import "llvm/ADT/StringMap.h"
ffi "c++" import "vector"

import AST::ASTSupport::FrozenList
import AST::Context::ASTContext::ASTContext
import AST::Context::DeclContext::{
    DeclContext,
    DeclContextKind,
}
import AST::Context::InstantiationRegistry::{
    ConformanceRow,
    InstanceEntry,
}
import AST::Context::TranslationUnit::TranslationUnit
import AST::DeclFacts
import AST::ExprFacts::{
    callee_decl,
    checked_array_index,
    checked_lane_index,
    lane_form_callee,
    message_literal,
    runtime_array_of,
    strip_parens,
}
import AST::Kind::DeclKind::DeclKind
import AST::Kind::ExprKind::ExprKind
import AST::Kind::TypeKind::TypeKind
import AST::LangItems::{
    LowerTargets,
    PreambleHelper,
    is_atomic_helper,
    is_runtime_array_helper,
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
    LaneVectorType,
    QualifiedType,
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
    AssignOperatorExpr,
    BinaryOperatorExpr,
    CallExpr,
    ClosureExpr,
    ConstraintExpr,
    CxxNewExpr,
    DeleteExpr,
    EvalExpr,
    FinalizeKind,
    IfExpr,
    OffsetOfExpr,
    SizeOfExpr,
    SubscriptExpr,
    TupleLiteralExpr,
    TypeCastExpr,
    TypeTraitExpr,
    UnaryOperatorExpr,
    in_braces,
    raw_ordered,
}
import AST::Node::PrimaryExpressions::{
    ChainExpr,
    NamedIdentExpr,
    StringLiteralExpr,
}
import AST::Node::Statements::{
    ConditionalStmt,
    IterKind,
    RangedForStmt,
    RuntimeAssertStmt,
}
import AST::Node::Types::{
    FixedArrayType,
    NullableType,
    OpaqueFFIType,
    TupleType,
}
import AST::OperatorFacts::OperatorFacts
import AST::VisibilityFacts::{
    default_visibility_of,
    is_operator_fn,
    tu_module_dir,
}
import AST::Visitor::RecursiveASTVisitor::RecursiveASTVisitor
import Codegen::CodegenContext::{
    CodegenContext,
    CodegenPhase,
}
import Codegen::CodegenICE::codegen_ice
import Codegen::Interface::Witness::WitnessPiece
pub import Codegen::Plan::Admit
pub import Codegen::Plan::Early
pub import Codegen::Plan::Friends
pub import Codegen::Plan::Homes
pub import Codegen::Plan::Layout
pub import Codegen::Plan::Order
pub import Codegen::Plan::Roots
import Codegen::Plan::Visitors::{
    EvalFloatScan,
    HoistedLocals,
}
pub import Codegen::Plan::Witness
import Codegen::Sink::EmitSink::EmitSink
import Codegen::Spell::Records::CxxHeap
import Codegen::Spell::Spell::{
    Speller,
    vis_internal,
    vis_none,
    vis_priv,
    vis_pub,
}
import Location::SourceRange::SourceRange
import Support::NullAddr::is_null_addr
import Support::NullAddr::unset_ptr
import Token::TokenKind::TokenKind
import std::io

/// A module's header carries what another module may name. `priv` is out by
/// definition, and so is `internal`: it is visible within its own module and
/// nowhere else, which is exactly what a header crosses.
priv fn _hidden_in_header(v: u8) -> bool {
    return v == vis_priv() || v == vis_internal()
}

pub enum PlanNeed derives u8 {
    Fwd = 0,  ///< `class X;` is enough.
    Complete, ///< the body-less definition must precede.
}

pub enum PlanTier derives u8 {
    FwdDecls = 0,
    Definitions,
    Functions,
    Instantiations,
}

pub enum PlanMode derives u8 {
    Preamble = 0,
    Header,
    Include,
}

/// `struct N::__kairo_ext_X`: every extension member of target X declared in
/// namespace N, as one struct of static members (Compiler/Spec/Generics.md#partial-selection). One per
/// (N, X) and per instance or partial target of a generic X
/// (Speller::ext_scope_name); every extend block of that scope contributes. Always COMPLETE:
/// all its blocks, priv members included, so its text is the same in every
/// TU and header that carries it (invariant 11).
pub class ExtScope {
    pub var ns:   [string]
    pub var name: string   ///< `__kairo_ext_X`.
    /// The target's layout decl for a record (a generic one's primary), or
    /// null for a builtin, which is keyed by `target_ty` instead.
    pub var target: *Decl? = null
    /// The record target's TEMPLATE (EmitPlan::_scope_key): what a scope's
    /// record is matched on; the name tells one instance's struct from another's.
    pub var key:       *Decl? = null
    pub var target_ty: *Type? = null
    /// The first extend block in source order: where the scope sits.
    pub var anchor: *Declarations::ExtensionDecl? = null
    /// Every member, in source order, parallel to the block it was written in.
    pub var members: [*Declarations::FunctionDecl]
    pub var exts:    [*Declarations::ExtensionDecl]
    /// What the definition and its operator forwarders need complete: the
    /// target, and every by-value record a forwarder's signature names (a
    /// forwarder is an inline DEFINITION, and a definition lays them out).
    pub var deps: [*Decl]
    /// A member is reachable from the plan's roots. Header mode defines only
    /// reachable scopes; an unreachable one is declared for a friend line.
    pub var reachable: bool = false

    fn ExtScope(self) { }
}

/// What a record's definition befriends (EmitPlan::file_friends): the
/// entities of its OWN file that may reach its `private:` / `protected:`
/// members, read off that file's declarations alone, so the list, like
/// the rest of the record's text, is the same in every TU, header and
/// include stream that defines the record. Friends change neither layout
/// nor mangling on any target; the access levels do, which is why they
/// cannot vary by view and these lines carry the difference instead.
pub class FileFriends {
    /// The record has a non-public member at all; nothing else is filled
    /// when it has none.
    pub var needed: bool = false
    /// Every other outermost record of the file, and every hoisted local
    /// one (`friend ::ns::X;`, `template <...> friend class ::ns::G;`): a
    /// friend class covers its members and nested classes.
    pub var records: [*Decl]
    /// The file's free functions in the record's namespace, generic ones
    /// and hoisted locals included (unqualified `friend R f(P);`).
    pub var fns: [*Declarations::FunctionDecl]
    /// Parallel to `fns`: befriended by its qualified name, after its own
    /// declaration ahead of every record (EmitPlan::friend_early).
    pub var far: [u8]
    /// One extension of each scope struct in the record's namespace whose
    /// target is another type (unqualified `friend struct __kairo_ext_X;`);
    /// the record's own scopes are friend_scopes_of's.
    pub var scopes: [*Declarations::ExtensionDecl]
    /// The interfaces the file declares the record implements, with what
    /// they derive: their witness primaries forward to its members.
    pub var ifaces: [*Decl]
    /// The file's namespace-scope variables in the record's namespace
    /// initialized through a thunk (GlobalInitReach): the thunk is the
    /// friend (`friend T __kairo_ginit_x();`).
    pub var globals: [*Declarations::VariableDecl]

    fn FileFriends(self) { }
}

pub class PlanEntry {
    pub var decl: *Decl?   = null
    pub var need: PlanNeed = PlanNeed::Fwd
    pub var tier: PlanTier = PlanTier::FwdDecls
    pub var fid:  u32      = 0
    pub var off:  usize    = 0
    pub var own:  bool     = false              ///< declared by the TU being emitted.
    /// Tier 3 only: the instance. `decl` is the primary.
    pub var inst: *InstanceEntry? = null
    /// Tier 3 only: this TU defines the instantiation.
    pub var is_home: bool = false
    /// Tiers 0 and 1: the extension scope this entry declares or defines,
    /// or null. `decl` is then the scope's anchor, for position only.
    pub var scope: *ExtScope? = null
    /// Tiers 0 and 1: the witness piece this entry declares or defines
    /// (Compiler/Spec/Witnesses.md#emission), or null. `decl` is then its InterfaceDecl.
    pub var witness: *WitnessPiece? = null
    /// Tier 0 only, with `witness` a primary: this entry defines its
    /// concept, not its forward declaration.
    pub var is_concept: bool = false
    /// Tier 1 only: an early item (EmitPlan::early, Compiler/Spec/Eval.md#value-nodes): a
    /// compile-time body or an eval binding this entry DEFINES, ahead of
    /// the records whose types need it. `decl` is the item too.
    pub var eval_item: *Decl? = null

    fn PlanEntry(self) { }
}

/// One thing an early item needs (EmitPlan::_early_needs): `val` is an item
/// `item` reads (kind 0), one it evaluates at its definition (1), or a record
/// it needs complete (2).
pub struct EarlyNeed {
    var item: *Decl = unset_ptr<Decl>()
    var kind: u8
    var val:  *Decl = unset_ptr<Decl>()
}

/// A compile-time string literal held by name: its bytes, their count and
/// their LowerTargets::eval_str_hash.
pub struct BigStr {
    var bytes: kairo::std::ConstPtr<u8>
    var len:   usize
    var hash:  u64
    /// A literal object of the two-word library (LowerTargets::lit_str):
    /// the codepoint count goes in front of the bytes.
    var header: bool = false
}

/// _needs_complete(who, *) for one who (EmitPlan::_need_row): true for dep
/// exactly when dep is in `direct` or layout_decl(dep) is in `layout`.
/// `held` is only a preference (EmitPlan::_toposort): no layout needs those,
/// but a body C++ compiles ahead of the rest may. `builds`: who's own
/// definition has such a body. One that has none keeps its place, and `held`
/// is for the witnesses and scopes that build who; `stored` is the part of it
/// such a record prefers itself (LayoutSpine::stored).
pub struct NeedRow {
    var direct: llvm::DenseSet<u64>
    var layout: llvm::DenseSet<u64>
    var held:   llvm::DenseSet<u64>
    var stored: llvm::DenseSet<u64>
    var builds: bool                = false
}

/// One record's value-parameter template names and nested-type owners,
/// memoized (EmitPlan::_vp_row).
pub struct VpNames {
    var vp:   llvm::DenseSet<u64>
    var nest: llvm::DenseSet<u64>
}

/// # Graph-independent order and homes (Compiler/Spec/Incremental.md#shared-across-graphs)
///
/// A TU's stream is its incremental object key, and one cache is shared by
/// every graph that holds the TU (kairo, kcc, kfmt are built from one tree).
/// Two facts of the GRAPH, not of the TU, would otherwise leak into the plan:
/// file ids (minted in the PP walk's order from the entry, so Kairo.k and
/// Kcc.k number the same modules differently) would order every tier, and an
/// instance's home would be its first namer in the one-thread order (which
/// the entry decides too). Both are replaced here for the length of a codegen,
/// set by the driver before any plan runs and read-only after.

/// fid -> its rank in the build's files sorted by module path (set_file_ranks);
/// u32::MAX, or past the end, for a file that has none (it sorts after every
/// ranked file, by fid).
var _file_rank: [u32] = Vector<u32>()
/// The import graph (set_graph): per Kairo module fid, its import edge
/// targets in declaration order (empty for any other file), and the
/// prelude's fid (0: none).
var _g_edges:   [[u32]] = Vector<[u32]>()
var _g_is_mod:  [u8]    = Vector<u8>()
var _g_prelude: u32     = 0
/// InstanceEntry (by address) -> the fid of its codegen home (assign_homes).
/// An instance not in it keeps InstanceEntry::home_fid.
var _homes: llvm::DenseMap<u64, u32> = llvm::DenseMap<u64, u32>()

/// Where a codegen is in setting the facts above: set_file_ranks, then
/// set_graph, then assign_homes (whose homing plans run on Graphed), then
/// reset_graph_facts. All four are the driver thread's, between pool
/// waits, so every plan of the codegen reads them settled. A plan outside
/// that window (a header, --print-cxx, an emptiness probe) runs on Unset
/// and gets fid order and Sema's homes, by design; one between the ranks
/// and the graph would rank by a file table with no import walk to match.
pub enum GraphPhase derives u8 {
    Unset = 0,
    Ranked,
    Graphed,
    Homed,
}

var _g_phase: GraphPhase = GraphPhase::Unset

/// Functions and globals a header leaves out by its root rule (_hidden) that
/// a visible body in ANOTHER file's header names (`prot inline fn
/// scope_push`, called from __builtin_set_scoped_allocator's template bodies in
/// base/alloc.hh). The other header reaches them through an `#include` of
/// their home's, so the HOME header declares them, as it declares a hidden
/// helper its own inline body names: one copy, under the home's `#pragma
/// once`, with the linkage the module's own object gives them. Filled by
/// note_borrowed on the driver thread before any header is made, read-only
/// after; cleared by clear_borrowed.
var _borrowed: [*Decl] = Vector<*Decl>()

/// The headers of this `--emit-headers` run that sit in an include cycle
/// (modules that import each other, the builtin library's among them), by header
/// path, each with the index of its cycle group (strongly connected
/// component, from 1). Filled by note_header_cycles on the driver thread
/// before any header is made, read-only after; cleared by clear_borrowed.
var _hdr_cycle_path: [string] = Vector<string>()
var _hdr_cycle_scc:  [u32]    = Vector<u32>()

pub class EmitPlan derives RecursiveASTVisitor<EmitPlan> {
    prot var _cg:    *CodegenContext
    prot var _spell: Speller
    prot var _mode:  PlanMode        = PlanMode::Preamble
    prot var _home:  u32             = 0

    prot var _set:  [*Decl]
    prot var _need: [PlanNeed]
    /// Per _set entry, the strongest need reached from the declarations
    /// rather than from a body walk (_walk_visible), as a PlanNeed's value;
    /// u8::MAX when only bodies reach it. A header in an include cycle reads
    /// it to split its includes (decl_complete).
    prot var _decl_need: [u8]
    /// The admission in progress comes from a body walk, or from the
    /// expansion of an entry only bodies reach at its strength.
    prot var _in_body: bool             = false
    prot var _queue:   [usize]
    prot var _insts:   [*InstanceEntry]
    /// What is admitted already, by address: _insts' members, and the
    /// member-template instances, which have no tier-3 line.
    prot var _inst_seen: llvm::DenseSet<u64>
    /// Without EmitOptions::lists_reached (_tracks_names): the instances a
    /// declaration or body this unit writes names (names()), member-template
    /// instances included, by address and in the order they were first named.
    /// Naming is the default, and only what is admitted while _reaching is
    /// above 0 is left out: one named by mistake costs a line, one left out
    /// by mistake a second copy of it
    prot var _named_seen: llvm::DenseSet<u64>
    prot var _named:      [*InstanceEntry]
    /// How many reaches the admission in progress is inside: what the
    /// instantiated body of an instance reaches, read off the registry
    /// (_admit_reached, _admit_on_owners). OwnText puts it to 0 for text
    /// this unit writes itself. Nothing is admitted differently for it
    prot var _reaching: u32 = 0
    /// Everything the plan holds is admitted (_require_open)
    prot var _closed: bool = false
    /// The walk is in an arm that a field takes at some instances only
    /// (IfExpr::field_of).
    prot var _in_form: bool = false
    /// _rank_of's walk: fid -> this TU's order (u32::MAX: not met).
    prot var _rank:   [u32]
    prot var _ranked: bool  = false
    /// Admitted member templates' per-receiver reach not taken yet: the entry
    /// and its on_owners index. One is taken when the plan holds every owner
    /// (_admit_on_owners), whichever was admitted first.
    prot var _on_owner:    [*InstanceEntry]
    prot var _on_owner_at: [usize]
    /// Every extension scope the plan touches. Indexed while the closure
    /// runs (it grows); PlanEntry::scope points in only once it is done.
    prot var _scopes: [ExtScope]
    /// Every witness piece the plan holds: interface primaries and row
    /// specializations. Index-based while the closure runs, as _scopes.
    prot var _witnesses: [WitnessPiece]
    /// Rows whose ConformanceRow::assoc_rows _witness_row has followed.
    prot var _assoc_seen: [*ConformanceRow]

    /// Memo for param_by_value: _pbv_ids numbers each record asked about,
    /// _pbv_memo holds the answer per (number, index, held).
    prot var _pbv_ids:  llvm::DenseMap<u64, u64>
    prot var _pbv_memo: llvm::DenseMap<u64, u8>
    /// Records _duck_reach has walked, once each.
    prot var _duck_seen: [*Decl]
    prot var _pbv_depth: usize   = 0

    pub var entries: [PlanEntry]
    /// The type-id-tagged instances _reached_elsewhere left without an entry,
    /// in _insts order. clang instantiates the inline bodies that use one
    /// whether or not it has a line, so InterfaceEmitter writes their
    /// elements' ids all the same. Filled again by each _order_instances
    pub var id_only: [*InstanceEntry]

    /// Some type the plan admits is a Kairo `fn(A) -> R` value (a
    /// signature, a field, a local, a closure in a body): the preamble
    /// must define `::__kairo_fn` (InterfaceEmitter::_fn_value_helper).
    /// Only then, so a TU that names none keeps its text.
    pub var needs_fn_value: bool = false
    /// Set before run(): the plan tells whether the file has a header, not
    /// what its object holds (_declares_atomic_methods).
    pub var for_header: bool = false
    /// A signature C shares names a record's carrier (Speller::c_carrier),
    /// so the preamble defines the carriers.
    pub var needs_c_pass: bool = false
    /// One names a record only an instance knows, so each record's answer is
    /// written too (LowerTargets::c_trait).
    pub var needs_c_trait: bool = false
    /// A body holds a `try`'s raw-storage slot (PanicLowering) with no Panic
    /// result in sight: a `try` with only C++ exception arms whose value is
    /// put in a slot. The preamble must define `::__kairo_raw`, which it
    /// otherwise writes with the Panic lang item's helpers.
    pub var needs_raw_slot: bool = false
    /// A body declares a local with union storage (VariableDecl::dtor_mode
    /// is not Scope): the preamble must define `::__kairo_ul` and its
    /// helpers (InterfaceEmitter::_union_local_helpers).
    pub var needs_union_local: bool = false
    /// A function under a `<T: type>` parameter: its body's member calls
    /// through T go out wrapped in `(::__kairo_nopanic(), call)`, and the
    /// preamble must define the tag (InterfaceEmitter::_nopanic_helpers).
    pub var needs_nopanic: bool = false
    /// A function that returns a value holds an `eval for` or a `for` over
    /// a pack: a `return` out of one of its copies is built into a
    /// `::__kairo_slot<R>` (EmitIR::_ef_slot_decl), so the preamble must
    /// define the constructor slot helpers. Only then, so other TUs keep
    /// their text. `_ef_value_fn` is the walk's current function's answer.
    pub var needs_ef_slot: bool = false
    /// A body holds a deferred f-string hole (CallExpr::fmt_dyn): the
    /// preamble must define `::__kairo_fmt_put` (LowerTargets::fmt_dyn).
    /// Only then, so other TUs keep their text.
    pub var needs_fmt_dyn: bool = false
    /// The admitted instances whose deferred f-string holes have names
    /// (InstanceEntry::fmt_types), tier 3's and member templates' alike:
    /// InterfaceEmitter declares the names, and each named type is admitted.
    pub var fmt_insts: [*InstanceEntry]
    /// A body holds a move its generic instance decides (TypeCastExpr::
    /// instance_move, taker): the preamble must define LowerTargets::
    /// instance_move and move_to.
    /// Only then, so other TUs keep their text.
    pub var needs_instance_move: bool = false
    /// A by-value parameter's helpers may be named (LowerTargets::
    /// value_param and the rest): a signature or a call of the walk has a
    /// by-value parameter that is not by value in C++
    /// (Speller::value_param_form), an argument that may hand its storage
    /// over, or a type a generic parameter decides, which any signature
    /// may pass as `::__kairo_param<T>`. Only then, so other TUs keep
    /// their text.
    pub var needs_value_param: bool = false
    /// The zero-sized helpers may be named: the walk names an array that
    /// may be zero-sized, a pointer whose step may be 0, or `sizeof` /
    /// `alignof` of a type that may be zero-sized (records the TU defines
    /// are InterfaceEmitter::_needs_zst's). Only then, so other TUs keep
    /// their text.
    pub var needs_zst: bool = false
    /// Braces in a generic body hand their values to more than one declaration of
    /// a record, or are built in place for one: they name the helpers a memberwise
    /// constructor does (InterfaceEmitter::_needs_later). Only then, as needs_zst.
    pub var needs_later: bool = false
    /// A declaration the plan expands tests `derives` in its requires
    /// clause (Speller::names_derives), so its head may name LowerTargets::
    /// derives_concept: the preamble must define it. Only then, so other
    /// TUs keep their text.
    pub var needs_derives: bool = false
    /// A body indexes a fixed array with a run-time bounds check
    /// (checked_array_index): the preamble must define LowerTargets::
    /// index_check. Only then, so other TUs keep their text.
    pub var needs_index_check: bool = false
    /// A body has an `assert` whose message is known only at run time
    /// (EmitIR::_assert): the preamble declares LowerTargets::assert_fail, and
    /// the link needs rt/check_fail.c (FrontendAction).
    pub var needs_assert_fail: bool = false
    /// A runtime array is declared or named here: the preamble writes
    /// Interop::_rta_helpers (and index_check and the allocator's, which it
    /// calls).
    pub var needs_runtime_array: bool = false
    /// A body news or deletes a Kairo record with `@cxx::`, or a type only
    /// its instance knows (Speller::cxx_heap): the preamble must define
    /// LowerTargets::cxx_heap and the rest. Only then, so other TUs keep
    /// their text.
    pub var needs_cxx_heap: bool = false
    /// One of those is the instance's to decide: every record of the plan
    /// the answer is yes for is listed in heap_records.
    pub var needs_heap_marks: bool = false
    /// Filled by run() from the whole set of entries, which the emitters
    /// prune (the interface PCH's stream, a TU under it). Preamble only:
    /// in C++-facing text the records have the operators themselves.
    pub var heap_records: [*Decl]
    /// A type the plan admits is a lane vector or mask: the preamble must
    /// define the lane helpers (LowerTargets::lane_vec and the rest). Only
    /// then, so other TUs keep their text.
    pub var needs_lanes: bool = false
    /// An expression the plan walks has a lane type or is a lane form, or a
    /// type needs a lane query: the lane helpers proper, beyond the mask
    /// record (lane_helpers).
    pub var needs_lane_helpers: bool = false
    /// A type the plan admits is an `unsafe *T` to an arithmetic T
    /// (Speller::may_alias_pointee): the preamble must define LowerTargets::
    /// may_alias, and the Speller spells through it (CodegenContext::
    /// may_alias). Only then, so other TUs keep their text.
    pub var needs_may_alias: bool = false
    /// A call the plan admits passes an unmarked argument where another
    /// overload takes an `@inout` (Expr::inout_rivals): the preamble must
    /// define LowerTargets::read_only. Only then, so other TUs keep their
    /// text.
    pub var needs_read_only: bool = false
    /// A type the plan admits is an `atomic T`, or an expression calls one of
    /// its helpers: the preamble must define LowerTargets::atomic_type and its
    /// operations. Only then, so other TUs keep their text.
    pub var needs_atomic: bool = false
    /// A type the plan admits holds a fixed array as a template argument,
    /// a pointee, a runtime array's element or a witness's conformer
    /// (Speller::is_array_record): the preamble must define LowerTargets::
    /// array_record and its conversions. Only then, so other TUs keep their
    /// text.
    pub var needs_array_record: bool = false
    /// A `void` local or parameter, a `fn` type with a `void` parameter or
    /// `()` (Speller::is_unit): the preamble must define LowerTargets::
    /// unit_type. Only then, so other TUs keep their text.
    pub var  needs_unit:   bool = false
    priv var _ef_value_fn: bool = false
    /// A constant expression the backend evaluates (an eval binding or fn,
    /// a constexpr fn, `eval e`, `eval if`, `eval for`, a requires clause)
    /// holds a `+ - * /` EmitIR spells through fop (Speller::
    /// eval_float_arith): the preamble must define the float routines.
    /// Only then, so other TUs keep their text.
    pub var needs_eval_float: bool = false
    /// Compile-time string literals too long for `__kairo_estr<...>`
    /// (LowerTargets::eval_str_inline_max, Compiler/Spec/Eval.md#value-nodes), once each by
    /// content: InterfaceEmitter defines each as a named `inline constexpr`
    /// array at global scope, ahead of every body and type that spells it.
    pub var big_strs: [BigStr]
    /// A type the plan admits holds a string value node (a string literal
    /// in an eval class's value argument, Compiler/Spec/Eval.md#eval-classes): its bytes are
    /// `__kairo_estr<...>`, so the eval helpers are written.
    pub var needs_eval_str: bool = false
    /// Functions a friend line names qualified (FileFriends::far): each is
    /// declared in its own namespace ahead of the records, by its own
    /// declaration's text.
    pub var friend_early: [*Declarations::FunctionDecl]

    /// Nothing of this TU's own to define. Written once, at the end of run().
    prot var _empty: bool = true
    /// run() was called: before it, _empty's true is no verdict.
    prot var _ran: bool = false
    /// This is _find_escaping's own plan, made while it fills the TU's
    /// cxx_escaping: it never fills it itself. The TU's flag says Done only
    /// once the set is whole.
    prot var _escaping_probe: bool = false

    /// The early items (Compiler/Spec/Eval.md#value-nodes): every compile-time body (eval fn,
    /// eval or constexpr method, eval field thunk) and eval binding that a
    /// DECLARATION's type names through a computed value (`[i32; f(3)]`,
    /// `Buf<twice(1)>`, `Grid<Pt(2, 3)>`), and everything those read,
    /// transitively. C++ evaluates such a type where the declaration is
    /// written, in the interface, so each item is defined in tier 1 ahead of
    /// the records needing it (an entry with eval_item), and declared ahead
    /// of all of tier 1 (InterfaceEmitter); EmitIR then skips them.
    pub var early: [*Decl]
    /// What the early bodies name at run time (EarlyNeeds::decls): those of
    /// tier 2 are declared ahead of tier 1 instead.
    pub var early_decls: [*Decl]
    /// Order edges among tier-1 entries that involve an early item:
    /// _eo_who[i] is written after _eo_dep[i].
    prot var _eo_who: [*Decl]
    prot var _eo_dep: [*Decl]
    /// EarlyNeeds per item, flattened: one row per thing an item needs.
    /// _en_at is where an item's run of rows starts, by decl address.
    prot var _en:    [EarlyNeed]
    prot var _en_at: llvm::DenseMap<u64, u64>
    /// _set's index by decl address: _admit asked _index_of for every
    /// use, a linear scan of the set. _set only grows, at one push site.
    prot var _set_at: llvm::DenseMap<u64, u64>
    /// _vp_row per `who`: the decls a record's definition names through a
    /// value-parameter template (vp) or as the owner of a nested type
    /// (nest), from one walk, as _needs_complete asks per pair.
    prot var _vp_memo:   llvm::DenseMap<u64, u64>
    prot var _vp_rows:   [VpNames]
    prot var _need_memo: llvm::DenseMap<u64, u64>
    prot var _need_rows: [NeedRow]
    /// The four tables above are given back (_drop_order_memos).
    prot var _order_memos_dropped: bool = false

    /// An Include plan for a C++ TU inside this TU's module (IncludeEmitter):
    /// `prot` declarations are its to see (AST/VisibilityFacts.k). A Header
    /// has no includer, so it carries `pub` only.
    pub var host_in_module: bool = false
    /// The root rule before the default became `priv` / `prot`: only a
    /// written `priv` (or `internal`) is left out. _find_escaping's nested
    /// plan, whose answer decides which hidden decls go to an anonymous
    /// namespace (Speller::is_anon reads written visibility only).
    pub var legacy_roots: bool = false
    /// Held by the one fill the plan is leased to (PlanLease)
    pub var filling: kairo::std::Mutex

    pub fn EmitPlan(self, cg: *CodegenContext, mode: PlanMode = PlanMode::Preamble) {
        self._cg    = cg
        self._spell = Speller(cg)
        self._mode  = mode
    }

    /// ICE naming the Kairo source at `at` (CodegenICE).
    prot fn _ice(self, at: SourceRange, const msg: string) {
        codegen_ice(self._cg->ctx, at, msg)
    }

    fn mode(self) -> PlanMode {
        return self._mode
    }

    fn home(self) -> u32 {
        return self._home
    }

    /// The tier-3 instances the plan admitted (run() first).
    pub fn instances(self) -> unsafe *[*InstanceEntry] {
        return unsafe &self._insts
    }

    fn spell(self) -> *Speller {
        return &self._spell
    }

    /// The context the plan was made on; its sink is the emitter's to set.
    fn cg(self) -> *CodegenContext {
        return self._cg
    }

    /// # Entry point

    pub fn run(self) {
        self._ran = true
        var *tu? = self._cg->tu
        if tu == &null {
            return
        }

        if tu->program == &null {
            return
        }

        self._home = tu->fid
        if self._cg->instances == &null {
            kairo::std::ice_fail(
                "EmitPlan: no InstantiationRegistry on the CodegenContext",
            )
        }

        if !self._escaping_probe && !tu->cxx_escaping_done && Speller::is_entry_tu(tu) {
            self._find_escaping(tu)
        }

        self._collect_own(tu)
        self._collect_own_globals()
        if self._mode == PlanMode::Preamble {
            self._collect_own_locals()
        }

        if self._mode == PlanMode::Preamble {
            self._collect_uses()
            self._collect_size_pins()
        }

        var elsewhere = self.own_bodies_elsewhere()
        self._settle(&elsewhere)
        self._closed = true
        self._order()
        self._drop_order_memos()
        self._cg->may_alias = self.needs_may_alias
        if self.needs_heap_marks && self._mode == PlanMode::Preamble {
            self._note_heap_records()
        }

        self._note_empty()
    }

    /// Walks the visible bodies and closes over what they name, to a fixed
    /// point: closing can make a record Complete whose inline bodies the walk
    /// has not seen (a kcc include's string, reached only through a
    /// signature), and those are emitted, so what they name must be planned
    /// too. Walking again changes nothing already planned; the set only grows.
    priv fn _settle(self, @inout elsewhere: [*Declarations::FunctionDecl]) {
        var planned = usize::MAX
        while planned != self._set.size() {
            planned = self._set.size()
            self._walk_visible(&elsewhere)
            self._close()
        }
    }

    /// Whether the plan tells the instances its unit names from those only a
    /// body it instantiates reaches: an unoptimized object's plan
    fn _tracks_names(self) -> bool {
        return self._mode == PlanMode::Preamble && !self._cg->opts.lists_reached
    }

    /// A declaration or body this unit writes names `ie`, other than through
    /// the reach of another instance. True for every instance of a plan that
    /// does not track names. Final once run() returns: homes do not change it
    pub fn names(self, ie: *InstanceEntry) -> bool {
        return !self._tracks_names() || self._named_seen.contains(ie as usize as u64)
    }

    /// Before an instance is admitted: _order has not read which ones there
    /// are, or one more would have no line and no type ids
    prot fn _require_open(self) {
        eval if !defined!(NDEBUG) {
            if self._closed {
                kairo::std::ice_fail(
                    r"EmitPlan: an instance admitted after the plan was closed",
                )
            }
        }
    }

    /// Gives back what _order memoized: a plan lives until the build's code
    /// generation ends, and nothing after _order asks (rehome() orders the
    /// instances alone, which needs no layout). Fresh containers, clear()
    /// keeps the capacity.
    priv fn _drop_order_memos(self) {
        self._vp_memo             = llvm::DenseMap<u64, u64>()
        self._vp_rows             = []
        self._need_memo           = llvm::DenseMap<u64, u64>()
        self._need_rows           = []
        self._order_memos_dropped = true
    }

    /// Before a table of _order's is read or filled: it still stands.
    prot fn _require_order_memos(self) {
        eval if !defined!(NDEBUG) {
            if self._order_memos_dropped {
                kairo::std::ice_fail(
                    r"EmitPlan: a layout row asked for after _order() dropped them",
                )
            }
        }
    }

    /// heap_records: what the plan declares at namespace scope, and what is
    /// nested in the records it defines (an undefined owner's member has no
    /// name).
    priv fn _note_heap_records(self) {
        for var i: usize = 0; i < self.entries.size(); ++i {
            var *e  = &self.entries[i]
            var *d? = e->decl
            if d == &null || e->scope != &null || e->witness != &null || e->eval_item != &null {
                continue
            }

            var *dc? = d->semantic_dc
            if e->tier == PlanTier::FwdDecls && (dc == &null || !dc->is_type_scope()) {
                self._note_heap_record(unwrap!(d))
            } else if e->tier == PlanTier::Definitions {
                self._note_nested_heap_records(d)
            }
        }
    }

    /// A generic record is its primary's entry, which answers for every
    /// instance and specialization.
    priv fn _note_heap_record(self, d: *Decl) {
        if DeclFacts::decl_pattern(d) == d && self._spell.takes_cxx_heap(d) {
            self.heap_records.push(d)
        }
    }

    priv fn _note_nested_heap_records(self, d: *Decl?) {
        var *dc? = Speller::dc_of(d)
        if dc == &null {
            return
        }

        for var i: usize = 0; i < dc->dc_decls.size(); ++i {
            var *nd = *dc->dc_decls.get(i)
            if is_null_addr(nd) || !self._is_type_decl(nd) || Speller::rep(nd) != nd {
                continue
            }

            self._note_heap_record(nd)
            self._note_nested_heap_records(nd)
        }
    }

    /// `@cxx::new` / `@cxx::delete` of a `t`: C++ lays the record out and
    /// destroys it here, so it is complete.
    priv fn _note_cxx_heap(self, t: *Type?) {
        var heap = self._spell.cxx_heap(t)
        if heap == CxxHeap::Cxx {
            return
        }

        self.needs_cxx_heap = true
        if heap == CxxHeap::Instance {
            self.needs_heap_marks = true
        } else {
            self._admit_type(t, PlanNeed::Complete)
        }
    }

    /// The one writer of is_empty. Foreign entries alone do not count: they
    /// are only here to support this TU's own bodies, and there are none.
    priv fn _note_empty(self) {
        self._empty = true
        for var i: usize = 0; i < self.entries.size(); ++i {
            var *e = &self.entries[i]
            if e->witness != &null { // own everywhere, and only ever there for this TU's own code.
                continue
            }

            if e->own {
                self._empty = false
                break
            }

            if e->tier == PlanTier::Instantiations && e->is_home {
                self._empty = false
                break
            }
        }

        // `fn C::m` for a C of another file is this object's body
        // (Speller::ool_body_owner) but no entry of its own: it sits in
        // tu->out_of_line, not dc_decls, and the plan admits C, another
        // file's. Counted empty, a file of only such bodies writes no object
        // and every one of them is an undefined symbol at the link.
        var *tu? = self._cg->tu
        if !self._empty || self._mode != PlanMode::Preamble || tu == &null {
            return
        }

        for var i: usize = 0; i < tu->out_of_line.size(); ++i {
            var *f? = dyn_cast_if_present<Declarations::FunctionDecl>(
                *tu->out_of_line.get(i),
            )

            if Speller::ool_body_owner(f) != &null {
                self._empty = false
                return
            }
        }
    }

    /// Tier 3 again, under the homes assign_homes chose. The driver runs
    /// every TU's plan before it assigns them (assign_homes reads the
    /// plans), and is_home is all a home changes in a plan, so the other
    /// tiers stand as run() left them and the plan is the one a run after
    /// assign_homes makes.
    pub fn rehome(self) {
        if !self._ran {
            return
        }

        while self.entries.size() > 0
            && self.entries[self.entries.size() - 1].tier == PlanTier::Instantiations {
            self.entries.remove(self.entries.size() - 1)
        }

        self._order_instances()
        self._note_empty()
    }

    /// Whether the TU surely defines something, read off its own
    /// declarations alone, on a plan that has not run (and is not run
    /// after): a function, a variable or a type of its own always gets an
    /// entry (_order), and an own entry is what is_empty looks for. False
    /// settles nothing: a TU with none can still be an instance's home,
    /// which only run() finds.
    pub fn own_roots_define(self) -> bool {
        var *tu? = self._cg->tu
        if tu == &null || tu->program == &null {
            return false
        }

        self._home = tu->fid
        self._collect_own(tu)
        self._collect_own_globals()
        if self._mode == PlanMode::Preamble {
            self._collect_own_locals()
        }

        for var i: usize = 0; i < self._set.size(); ++i {
            var *d = self._set[i]
            if d->kind != DeclKind::FunctionDecl
                && d->kind != DeclKind::VariableDecl
                && !self._is_type_decl(d) {
                continue
            }

            if self._entry(d, PlanNeed::Fwd, PlanTier::FwdDecls).own {
                return true
            }
        }

        return false
    }

    /// What run() would otherwise fill in place on state OTHER TUs' plans read:
    /// TranslationUnit::cxx_escaping, which Speller::is_anon reads for any
    /// TU's decl. The driver calls this for every TU, on its own thread, before
    /// TUs are emitted side by side (CodegenJob); run() then finds it done and
    /// writes nothing shared. The TU's hoisted locals are listed here too
    /// (TranslationUnit::hoisted_locals), for every plan that reads them.
    pub fn prepare_shared(self) {
        var *tu? = self._cg->tu
        if tu == &null || tu->program == &null {
            return
        }

        // a record's friends read its file's hoisted locals once per record,
        // in every TU that holds it, so the file is walked once here
        if !tu->hoisted_locals_done {
            var hl = HoistedLocals()
            hl.run(tu)
            tu->hoisted_locals      = hl.found
            tu->hoisted_locals_done = true
        }

        if !tu->cxx_escaping_done && Speller::is_entry_tu(tu) {
            self._find_escaping(tu)
        }
    }

    /// Before a plan runs on a codegen worker (CodegenJob): the shared state
    /// run() would otherwise fill in place is filled. A miss is a driver that
    /// skipped prepare_shared, and run() would write the entry TU's
    /// cxx_escaping beside other workers reading it (Speller::is_anon).
    pub fn require_shared(self) {
        eval if !defined!(NDEBUG) {
            var *tu? = self._cg->tu
            if tu != &null
                && tu->program != &null
                && Speller::is_entry_tu(tu)
                && !tu->cxx_escaping_done {
                kairo::std::ice_fail(
                    r"EmitPlan: a codegen worker would fill TranslationUnit::cxx_escaping (prepare_shared skipped)",
                )
            }
        }
    }

    /// TranslationUnit::cxx_escaping for pathless TU `tu`: a Header plan of the
    /// file roots at its pub decls and walks its inline and template bodies to
    /// a fixed point, admitting every hidden decl one names, which is exactly the set.
    /// The nested plan is a probe (_escaping_probe), so it does not recurse,
    /// and the TU is marked done once the set is whole; nothing in planning
    /// reads is_anon.
    priv fn _find_escaping(self, tu: *TranslationUnit) {
        var hcg = CodegenContext(
            self._cg->ctx,
            &null,
            self._cg->psym,
            self._cg->instances,
        )

        var hplan = EmitPlan(&hcg, PlanMode::Header)
        hplan.legacy_roots    = true
        hplan._escaping_probe = true
        hplan.run()
        for var i: usize = 0; i < hplan.entries.size(); ++i {
            var *e = &hplan.entries[i]
            if !e->own || e->decl == &null || e->scope != &null {
                continue
            }

            if !_hidden_in_header(Speller::vis_of(e->decl)) {
                continue
            }

            var ed: *Decl = unwrap!(e->decl)
            if !(ed in tu->cxx_escaping) {
                tu->cxx_escaping.push(ed)
            }
        }

        tu->cxx_escaping_done = true
    }

    /// `d` is no root of a Header or Include plan: C++ outside the module may
    /// not name it (AST/VisibilityFacts.k). `priv` and `internal` never; `prot`
    /// only for a C++ TU of the module (host_in_module); an unmarked decl is
    /// what its file's default makes it. A hidden decl still gets there when a
    /// visible inline or template body names it, as a written `priv` always has.
    fn _hidden(self, d: *Decl?) -> bool {
        if d == &null {
            return false
        }

        var v = Speller::vis_of(d)
        if self.legacy_roots {
            return _hidden_in_header(v)
        }

        if _hidden_in_header(v) {
            return true
        }

        if v == vis_pub() {
            return false
        }

        if v == vis_none() {
            var dv = default_visibility_of(d)
            if dv == VisibilityKind::Public {
                return false
            }

            // An operator C++ probes for stays (VisibilityFacts::is_operator_fn).
            if dv == VisibilityKind::Private {
                return !is_operator_fn(d)
            }
        }

        // prot, written or by default: a module's, never a file-only one's.
        return !self.host_in_module || tu_module_dir(Speller::tu_of(d)).is_empty()
    }

    /// # Dump

    pub fn dump(self, const path: string) {
        var m = if (self._mode == PlanMode::Preamble) => ("preamble")
                else => (if (self._mode == PlanMode::Header) => ("header") else => "include")
        io::println(f"===== EMIT PLAN fid {self._home} ({m}): {path} =====")
        if self.entries.size() == 0 {
            io::println("  (empty)")
            return
        }

        var tier = (255 as u8)
        // Names as the Kairo source spells their modules, not their renamed
        // C++ namespace (`::main::f`, emitted in `namespace main_`).
        self._spell.kairo_top = true
        for var i: usize = 0; i < self.entries.size(); ++i {
            var *e = &self.entries[i]
            if (e->tier as u8) != tier {
                tier = (e->tier as u8)
                io::println(f"  -- {self._tier_name(e->tier)} --")
            }

            var own   = if (e->own) => ("own") else => "foreign"
            var extra = ""
            var nm    = ""
            var kd    = "struct"
            if e->scope != &null {
                // The anchor is an ExtensionDecl, which has no name of its own.
                for var k: usize = 0; k < unwrap!(e->scope)->ns.size(); ++k {
                    nm += "::"
                    nm += if (k == 0) => (Speller::kairo_top_of(unwrap!(e->scope)->ns[k]))
                          else => unwrap!(e->scope)->ns[k].copy()
                }

                nm += "::"
                nm += unwrap!(e->scope)->name
                extra = f" extension scope, {unwrap!(e->scope)->members.size()} members"
            } else {
                nm = self._spell.qual_name(e->decl)
                if e->inst != &null {
                    nm += self._spell.instance_args(e->inst)
                }

                kd = self._kind_name(unwrap!(e->decl))
                if e->inst != &null {
                    extra = if (e->is_home) => (" home") else => " extern"
                }
            }

            io::println(
                f"    {kd} {nm}   [{self._need_name(e->need)}] {own} fid {e->fid} @ {e->off}{extra}",
            )
        }

        self._spell.kairo_top = false
    }

    priv fn _tier_name(self, t: PlanTier) -> string {
        match t {
            case PlanTier::FwdDecls {
                return "tier 0: forward declarations"
            } case PlanTier::Definitions {
                return "tier 1: definitions"
            } case PlanTier::Functions {
                return "tier 2: function declarations"
            } case PlanTier::Instantiations {
                return "tier 3: instantiations"
            }
        }
    }

    priv fn _need_name(self, n: PlanNeed) -> string {
        return if (n == PlanNeed::Complete) => ("complete") else => "fwd"
    }

    priv fn _kind_name(self, d: *Decl) -> string {
        match d->kind {
            case DeclKind::ClassDecl {
                return "class"
            } case DeclKind::StructDecl {
                return "struct"
            } case DeclKind::UnionDecl {
                return "union"
            } case DeclKind::EnumDecl {
                return "enum"
            } case DeclKind::FunctionDecl {
                return "fn"
            } case DeclKind::VariableDecl {
                return "var"
            } default {
                return "decl"
            }
        }
    }

    fn traverse_class_decl(self, n: *Declarations::ClassDecl) -> *Declarations::ClassDecl {
        if self._declares_atomic_methods(n) {
            return n
        }

        return RecursiveASTVisitor<EmitPlan>::traverse_class_decl(self, n)
    }

    /// An instance that only an arm of a field's choice names, and that no
    /// instance takes, was never checked: _admit_instance gives it no line.
    fn traverse_if_expr(self, n: *IfExpr) -> *IfExpr {
        if n->field_of == &null {
            return RecursiveASTVisitor<EmitPlan>::traverse_if_expr(self, n)
        }

        var outer = self._in_form
        self.needs_later = true // EmitIR::_field_choice
        self._in_form    = true
        for var i: usize = 0; i < n->numbers.size(); ++i {
            self.dispatch_expr(n->arm(i))
        }

        self._in_form = outer
        self.dispatch_expr(n->else_expr)
        self.visit_expr(n)
        return n
    }

    /// Every expression: its resolved links, and its TYPE. An expression of
    /// class type is a prvalue or an lvalue clang has to lay out, so a
    /// by-value record type at any expression is Complete: that is how a
    /// call's return type enters at full strength while the callee's
    /// declaration only names it.
    fn visit_expr(self, e: *Expr) -> bool {
        if is_null_addr(e) {
            return true
        }

        if !self.needs_zst {
            self._note_zst_expr(e)
        }

        if !self.needs_later
            && (e->kind == ExprKind::NamedInitializerExpr
                || e->kind == ExprKind::AnonInitializerExpr) {
            self.needs_later = in_braces(e)
                || Speller::serving(e->type_, self._cg->instances).size() > 1
        }

        if e->kind == ExprKind::CallExpr && cast<CallExpr>(e)->fmt_dyn {
            self.needs_fmt_dyn = true
        }

        if e->inout_rivals != 0 {
            self.needs_read_only = true
        }

        // `()`, spelled as the unit class (EmitIR).
        if e->kind == ExprKind::TupleLiteralExpr
            && cast<TupleLiteralExpr>(e)->elements.size() == 0 {
            self.needs_unit = true
        }

        // A lane form spells the preamble's helpers even where no lane type
        // is named (`__builtin_simd_is_vector<T>()` in a generic).
        if e->kind == ExprKind::CallExpr && lane_form_callee(e).size() > 0 {
            self.needs_lanes        = true
            self.needs_lane_helpers = true
        }

        if isa_and_present<LaneVectorType>(Speller::strip_ref(e->type_)) {
            self.needs_lane_helpers = true
        }

        if e->kind == ExprKind::EvalExpr {
            self._eval_expr(cast<EvalExpr>(e)->operand)
        }

        if e->kind == ExprKind::DeleteExpr {
            self._note_cxx_heap(
                Speller::pointee_of(cast<DeleteExpr>(e)->operand->type_),
            )
        }

        if e->kind == ExprKind::CxxNewExpr && cast<CxxNewExpr>(e)->storage == &null {
            var *nw = cast<CxxNewExpr>(e)
            self._note_cxx_heap(
                if (nw->is_array()) => (nw->elem_type()) else => Speller::pointee_of(nw->type_),
            )
        }

        if e->kind == ExprKind::CallExpr
            && is_runtime_array_helper(cast<CallExpr>(e)->helper_call) {
            self.needs_runtime_array = true
            self.needs_index_check   = true
        }

        if e->kind == ExprKind::CallExpr && is_atomic_helper(cast<CallExpr>(e)->helper_call) {
            self.needs_atomic = true
        }

        if e->kind == ExprKind::TypeCastExpr
            && (cast<TypeCastExpr>(e)->instance_move || cast<TypeCastExpr>(e)->taker != &null) {
            self.needs_instance_move = true
        }

        if e->kind == ExprKind::TypeCastExpr && cast<TypeCastExpr>(e)->hand != &null {
            self.needs_value_param = true
        }

        if !self.needs_value_param
            && e->type_ != &null
            && unwrap!(e->type_)->canonical != &null
            && (unwrap!(unwrap!(e->type_)->canonical)->is_dependent()
                || unwrap!(unwrap!(e->type_)->canonical)->is_instantiation_dependent()) {
            self.needs_value_param = true
        }

        // A name at such a type may be a `::__kairo_fn_of` entry (EmitIR::_named_as).
        if (e->kind == ExprKind::NamedIdentExpr || e->kind == ExprKind::ChainExpr)
            && DeclFacts::never_raw_fn(e->type_) != &null {
            self.needs_value_param = true
        }

        if runtime_array_of(e->type_) != &null {
            self.needs_runtime_array = true
            self.needs_index_check   = true
        }

        if e->kind == ExprKind::SubscriptExpr
            && (checked_array_index(cast<SubscriptExpr>(e)) != &null
                || checked_lane_index(cast<SubscriptExpr>(e)) != &null) {
            self.needs_index_check = true
        }

        if plan_untyped_op(e) {
            self.needs_nopanic = true // EmitIR::_nopanic_op_kind
        }

        if e->type_ != &null {
            self._admit_type(e->type_, PlanNeed::Complete)
            self._admit_c_pointer(unwrap!(e->type_))
        }

        // A pointer to a class with bases converts to a base pointer at any
        // return, argument or initializer EmitIR::_value finds a different
        // pointer type at (a `static_cast<Base *>` no node of the tree
        // records), and C++ relates the two only through a complete class
        // ("not related by inheritance" otherwise).
        self._admit_derived_pointee(e->type_)
        match e->kind {
            case ExprKind::NamedIdentExpr {
                var *n = cast<NamedIdentExpr>(e)
                self._admit_use(n->resolved_decl)
                self._admit_cell(n->candidate_cell)
            } case ExprKind::ChainExpr {
                var *c = cast<ChainExpr>(e)
                for var i: usize = 0; i < c->steps.size(); ++i {
                    var *s = c->steps.get(i)
                    if is_null_addr(s) {
                        continue
                    }

                    self._admit_use(s->resolved_decl)
                    self._admit_cell(s->candidate_cell)
                    // `n->k` with k a member of n's BASE: _admit_use made the
                    // base complete, but C++ looks k up in n's own class, so the
                    // receiver is complete too. A `.` on a value is already
                    // complete through its expression type; a `::` step names a
                    // scope, not an object.
                    if s->access_kind != ChainExpr::AccessKind::ColonColon {
                        if i > 0 {
                            self._admit_receiver(
                                c->steps.get(i - 1)->resolved_type,
                            )
                        } else if c->base != &null {
                            self._admit_receiver(unwrap!(c->base)->type_)
                        }
                    }

                    // `Box<int>::count`: the member is looked up in the class,
                    // so the instance is complete here (as CallExpr::qualifier).
                    self._admit_type(s->through, PlanNeed::Complete)
                }
            } case ExprKind::ClosureExpr {
                // A panicking closure's lambda returns its Panic result.
                self._admit_type(
                    cast<ClosureExpr>(e)->panic_result,
                    PlanNeed::Complete,
                )
            } case ExprKind::StringLiteralExpr {
                // A byte literal C++ reads at compile time (Compiler/Spec/Eval.md#strings-at-compile-time): a long
                // one is a named array this plan's interface defines.
                var *sl = cast<StringLiteralExpr>(e)
                if sl->lit_header && sl->imm != &null && sl->imm->has_owned_text() {
                    self.note_lit_str(
                        sl->imm->owned_ptr,
                        sl->imm->owned_len as usize,
                    )
                } else if sl->const_eval && sl->imm != &null && sl->imm->has_owned_text() {
                    self.note_eval_str(
                        sl->imm->owned_ptr,
                        sl->imm->owned_len as usize,
                    )
                }
            } case ExprKind::ConstraintExpr {
                // `eval if A impl I` in a body is I's concept (EmitIR::_constraint),
                // which only a requires clause would otherwise have planned.
                var *ce = cast<ConstraintExpr>(e)
                if !ce->is_derives()
                    && !is_null_addr(ce->rhs)
                    && ce->rhs->canonical != &null
                    && isa_and_present<RecordType>(
                        canon_unqual(ce->rhs->canonical),
                    ) {
                    var *cd? = cast<RecordType>(
                        unwrap!(canon_unqual(ce->rhs->canonical)),
                    )->decl
                    if isa_and_present<Declarations::InterfaceDecl>(
                        Speller::rep(DeclFacts::decl_pattern(Speller::rep(cd))),
                    ) {
                        self._admit(cd, PlanNeed::Complete)
                    }
                }
            } case ExprKind::SizeOfExpr {
                // The operand is laid out, not just named: Complete, whatever
                // visit_type (Fwd, for a type merely spelled) would say.
                self._admit_type(
                    cast<SizeOfExpr>(e)->type_arg,
                    PlanNeed::Complete,
                )
            } case ExprKind::AlignOfExpr {
                self._admit_type(
                    cast<AlignOfExpr>(e)->type_arg,
                    PlanNeed::Complete,
                )
            } case ExprKind::OffsetOfExpr {
                // the type form's record is laid out, as sizeof's is
                var *o = cast<OffsetOfExpr>(e)
                if o->type_arg != &null {
                    self._admit_type(unwrap!(o->type_arg), PlanNeed::Complete)
                }
            } case ExprKind::TypeTraitExpr {
                // clang's trivially-* builtins need the type complete, as sizeof does.
                self._admit_type(
                    cast<TypeTraitExpr>(e)->type_arg,
                    PlanNeed::Complete,
                )
            } case ExprKind::BinaryOperatorExpr {
                // `typeof T == U`: `__is_same` only names its types.
                var *bo = cast<BinaryOperatorExpr>(e)
                if bo->type_cmp_lhs != &null {
                    self._admit_type(bo->type_cmp_lhs, PlanNeed::Fwd)
                    self._admit_type(bo->type_cmp_rhs, PlanNeed::Fwd)
                }
            } case ExprKind::CallExpr {
                // A generic callee's instance: tier 3, homed where it was first
                // named, `extern template` elsewhere. A FUNCTION instance's decl
                // is the primary itself (InstantiationRegistry::_new_instance),
                // so it never comes through _admit's instance-shell path.
                // A constructor's instance is checked (its bounds) but never
                // homed: C++ has no explicit instantiation of a constructor
                // by that spelling, and the call instantiates it implicitly.
                var *ie? = cast<CallExpr>(e)->instance
                if ie != &null && cast<CallExpr>(e)->ctor_decl == &null {
                    self._admit_instance(ie, PlanNeed::Fwd)
                }

                // `Box<int>::zero()`: the member is looked up in the class, so
                // the instance is complete here, and homed like any named one.
                self._admit_type(
                    cast<CallExpr>(e)->qualifier,
                    PlanNeed::Complete,
                )

                // `I::m(x)` on a concrete x: its row rides on the call.
                var *wr? = cast<CallExpr>(e)->witness_row
                if wr != &null {
                    self._witness_row(wr)
                }

                // The extension members an instance may call it through
                // (CallExpr::dep_ext): their scopes, generic bodies included,
                // must be here for clang to try them. A conversion's result
                // is the class the member is then read from.
                var *dc = cast<CallExpr>(e)
                if e->type_ == &null || plan_untyped_call(dc) {
                    self.needs_nopanic = true // EmitIR::_nopanic_call
                }

                if e->type_ == &null {
                    self._duck_result(callee_decl(dc))
                }

                for var i: usize = 0; i < dc->dep_req.size(); ++i {
                    self._admit_use(dc->dep_req.get(i)->req)
                }

                for var i: usize = 0; i < dc->dep_ext.size(); ++i {
                    self._admit_use(dc->dep_ext[i])
                    if e->type_ == &null {
                        self._duck_result(dc->dep_ext[i])
                    }

                    var *cf? = dyn_cast<Declarations::FunctionDecl>(
                        dc->dep_ext[i],
                    )

                    if cf != &null
                        && OperatorFacts::is_implicit_conv(cf)
                        && cf->return_type != &null {
                        self._admit_type(unwrap!(cf->return_type), PlanNeed::Complete)
                    }
                }
            }
            default { }
        }

        return true
    }

    /// Naming a type in syntax declares it; layout strength comes from the
    /// declaration positions in visit_decl.
    fn visit_type(self, t: *Type) -> bool {
        if is_null_addr(t) {
            return true
        }

        self._note_zst(t)
        self._note_array_raw(t)

        var *c? = t->canonical
        if c == &null {
            return true
        }

        if c->is_dependent() || c->is_instantiation_dependent() {
            self.needs_value_param = true
        }

        if c->kind != TypeKind::RecordType {
            return true
        }

        self._admit(cast<RecordType>(c)->decl, PlanNeed::Fwd)
        return true
    }

    /// Whether a `return` from this function's expansion copies carries a
    /// value: EmitIR::_eval_for's has_val, read before its body is walked.
    /// A conditional block's bodies are not this file's own: what they name
    /// (the block's own conversions, C++ types this file's headers may not
    /// declare) enters a plan only where a use made one of them a visible
    /// body (_walk_visible), which walks the body itself.
    fn visit_extension_decl(self, n: *Declarations::ExtensionDecl) -> bool {
        return n->gate == &null
    }

    /// A runtime-array local or parameter needs the preamble's block even
    /// where no expression names it.
    fn visit_variable_decl(self, n: *Declarations::VariableDecl) -> bool {
        var *ra? = runtime_array_of(n->type_)
        if ra != &null {
            self.needs_runtime_array = true
            self.needs_index_check   = true
            self._note_unit(unwrap!(ra)->element)
        }

        return true
    }

    fn visit_runtime_assert_stmt(self, n: *RuntimeAssertStmt) -> bool {
        if n->message != &null && message_literal(n->message) == &null {
            self.needs_assert_fail = true
        }

        return true
    }

    fn visit_param_decl(self, n: *Declarations::ParamDecl) -> bool {
        var *ra? = runtime_array_of(n->type_)
        if ra != &null {
            self.needs_runtime_array = true
            self.needs_index_check   = true
            self._note_unit(unwrap!(ra)->element)
        }

        return true
    }

    fn visit_function_decl(self, n: *Declarations::FunctionDecl) -> bool {
        if is_null_addr(n) {
            return true
        }

        // `fn C::m` defines a member of C: C++ needs C complete there even
        // when the body names none of it, and C may be another file's.
        if n->is_out_of_line() {
            self._admit(Speller::member_owner(n), PlanNeed::Complete)
        }

        var rt: *Type? = null
        if !n->is_noreturn {
            rt = n->return_type
        }

        if n->panic_result != &null {
            rt = n->panic_result
        }

        var val = rt != &null && rt->canonical != &null
        if val {
            var *c? = canon_unqual(unwrap!(rt)->canonical)
            if c != &null && isa<BuiltinType>(c) {
                var k = cast<BuiltinType>(c)->builtin
                if k == BuiltinKind::Void || k == BuiltinKind::Never {
                    val = false
                }
            }
        }

        self._ef_value_fn = val
        if n->is_eval() || n->is_constexpr() {
            self._eval_stmt(n->body_block)
        }

        var vps: [*Expr]
        Speller::value_predicates(n->requires_clause, &vps)
        for var i: usize = 0; i < vps.size(); ++i {
            self._eval_expr(vps[i])
        }

        return true
    }

    fn visit_conditional_stmt(self, n: *ConditionalStmt) -> bool {
        if !is_null_addr(n) && n->is_eval {
            self._eval_expr(n->cond)
        }

        return true
    }

    /// The float routines' decision (InterfaceEmitter): a float `+ - * /`
    /// in an eval context, or any lane type or form, whose float eval forms
    /// run on them. Always where x87 is the only float unit: run-time
    /// arithmetic uses them there (EmitIR::_float_routed).
    fn float_routines(self) -> bool {
        return self._cg->opts.x87_only || self.needs_eval_float || self.lane_helpers()
    }

    /// The lane helpers are written, not only the mask record: a header
    /// whose lanes are all in signatures (spelled inline, Speller::
    /// inline_lanes) gives its includers nothing more. Any other preamble
    /// writes them with the types: its signatures spell the vector alias.
    fn lane_helpers(self) -> bool {
        return self.needs_lanes && (self.needs_lane_helpers || self._mode != PlanMode::Header)
    }

    /// `e` is evaluated by the backend as a constant expression: does it
    /// spell fop (EvalFloatScan)?
    priv fn _eval_expr(self, e: *Expr?) {
        if !self.needs_eval_float && e != &null {
            var scan = EvalFloatScan()
            scan.dispatch_expr(e)
            self.needs_eval_float = scan.found
        }
    }

    /// A compile-time body: as _eval_expr.
    priv fn _eval_stmt(self, b: *Stmt?) {
        if !self.needs_eval_float && b != &null {
            var scan = EvalFloatScan()
            scan.dispatch_stmt(b)
            self.needs_eval_float = scan.found
        }
    }

    fn visit_ranged_for_stmt(self, n: *RangedForStmt) -> bool {
        if is_null_addr(n) {
            return true
        }

        if n->is_eval {
            self._eval_expr(n->iterable)
        }

        if (n->is_eval || n->iter_kind == IterKind::Pack) && self._ef_value_fn {
            self.needs_ef_slot = true
        }

        return true
    }

    /// Declared types are LAYOUT positions: Complete, weakened by the shape.
    fn visit_decl(self, d: *Decl) -> bool {
        if is_null_addr(d) {
            return true
        }

        if !self.needs_value_param && DeclFacts::decl_generic_params(d).size() > 0 {
            self.needs_value_param = true
        }

        if d->kind == DeclKind::VariableDecl {
            self._note_unit(cast<Declarations::VariableDecl>(d)->type_)
        } else if d->kind == DeclKind::ParamDecl {
            self._note_unit(cast<Declarations::ParamDecl>(d)->type_)
        }

        match d->kind {
            case DeclKind::VariableDecl {
                if cast<Declarations::VariableDecl>(d)->is_eval() {
                    self._eval_expr(cast<Declarations::VariableDecl>(d)->init)
                }

                if cast<Declarations::VariableDecl>(d)->raw_slot {
                    self.needs_raw_slot = true
                }

                if cast<Declarations::VariableDecl>(d)->borrow_inst
                    || cast<Declarations::VariableDecl>(d)->snap_inst {
                    self.needs_instance_move = true
                }

                // a global built field by field takes union storage too
                // (EmitIR::_global_var); its dtor_mode stays Scope
                if cast<Declarations::VariableDecl>(d)->dtor_mode != Declarations::LocalDtor::Scope
                    || raw_ordered(cast<Declarations::VariableDecl>(d)->init) {
                    self.needs_union_local = true
                }

                self._admit_type(
                    cast<Declarations::VariableDecl>(d)->type_,
                    PlanNeed::Complete,
                )
            } case DeclKind::FieldDecl {
                self._admit_type(
                    cast<Declarations::FieldDecl>(d)->type_,
                    PlanNeed::Complete,
                )
            } case DeclKind::ParamDecl {
                var *p = cast<Declarations::ParamDecl>(d)
                if !self.needs_value_param
                    && p->type_ != &null
                    && Speller::value_param_form(p->type_) != 0 {
                    self.needs_value_param = true
                }

                self._admit_type(
                    (if (p->is_pack && p->pack_type != &null) => (p->pack_type) else => p->type_),
                    PlanNeed::Complete,
                )
            } case DeclKind::FunctionDecl {
                self._admit_type(
                    cast<Declarations::FunctionDecl>(d)->return_type,
                    PlanNeed::Complete,
                )

                self._admit_type( // Compiler/Spec/Panic.md#paniclowering: what C++ returns.
                    cast<Declarations::FunctionDecl>(d)->panic_result,
                    PlanNeed::Complete,
                )

                self._admit_type( // a generator's error, which its promise names.
                    cast<Declarations::FunctionDecl>(d)->panic_gen,
                    PlanNeed::Complete,
                )

                // a temporary built field by field is in union storage
                if cast<Declarations::FunctionDecl>(d)->raw_temps {
                    self.needs_union_local = true
                }

                if !self.needs_nopanic && plan_under_duck(d) {
                    self.needs_nopanic = true
                }

                // a borrowed temporary built field by field is held in
                // union storage no variable names (EmitIR::_raw_temps)
                if cast<Declarations::FunctionDecl>(d)->raw_temps {
                    self.needs_union_local = true
                }
            } case DeclKind::TypeAliasDecl {
                self._admit_type(
                    cast<Declarations::TypeAliasDecl>(d)->aliased,
                    PlanNeed::Complete,
                )
            }
            default { }
        }

        return true
    }

    /// needs_zst for a type spelled with a zero-sized helper: an array
    /// that may be zero-sized (Speller::zst_array_spelled), or a reference
    /// to one.
    fn _note_zst(self, t: *Type?) {
        if self.needs_zst || t == &null || t->canonical == &null {
            return
        }

        var *u? = DeclFacts::peel_ref(t->canonical)
        if Speller::zst_array_spelled(t) || (u != &null && Speller::zst_array_spelled(u)) {
            self.needs_zst = true
        }
    }

    /// needs_array_record for a parameter's array whose raw form names the
    /// array record's `_raw` (Speller::array_param_open), or a reference to one.
    fn _note_array_raw(self, t: *Type?) {
        if self.needs_array_record || t == &null || t->canonical == &null {
            return
        }

        var *u? = DeclFacts::peel_ref(t->canonical)
        if Speller::array_param_open(t) || (u != &null && Speller::array_param_open(u)) {
            self.needs_array_record = true
        }
    }

    /// needs_zst for an expression that names a zero-sized helper: one of
    /// such a type, a call of one (CallExpr::helper_call), or a query
    /// lowering stamped per instance (SizeOfExpr::instance_sized).
    fn _note_zst_expr(self, e: *Expr) {
        self._note_zst(e->type_)
        var named = false
        match e->kind {
            case ExprKind::SizeOfExpr {
                named = cast<SizeOfExpr>(e)->instance_sized
            } case ExprKind::AlignOfExpr {
                named = cast<AlignOfExpr>(e)->instance_sized
            } case ExprKind::CallExpr {
                var h = cast<CallExpr>(e)->helper_call
                named = h != PreambleHelper::None
                    && h != PreambleHelper::IsNullable
                    && !is_atomic_helper(h)
                    && !is_runtime_array_helper(h)
            }
            default { }
        }

        if named {
            self.needs_zst = true
        }
    }

    /// # Predicates

    /// `d`, a function or a type, is a member of a generic record at any
    /// depth (`Box<T>::f`, `Outer<T>::Gin<U>`, `Outer<T>::Inner::g<U>`); its
    /// own generic params aside. A member of an extension is not: its scope
    /// struct is no template. A generic closure's function
    /// (FunctionDecl::closure_of) counts: its instances are the lambda's
    /// call operator's, which the closure's own body instantiates.
    fn _member_of_template(self, d: *Decl?) -> bool {
        if d == &null || !(isa<Declarations::FunctionDecl>(d) || self._is_type_decl(unwrap!(d))) {
            return false
        }

        var *fd? = dyn_cast_if_present<Declarations::FunctionDecl>(d)
        if fd != &null && fd->closure_of != &null {
            return true
        }

        var *dc? = d->semantic_dc
        if dc == &null || unwrap!(dc)->dc_kind == DeclContextKind::Extension {
            return false
        }

        while dc != &null && unwrap!(dc)->is_type_scope() && unwrap!(dc)->dc_kind != DeclContextKind::Extension {
            var *owner? = unwrap!(dc)->owner_decl()
            if owner != &null && DeclFacts::decl_generic_params(owner).size() > 0 {
                return true
            }

            dc = unwrap!(dc)->dc_parent
        }

        return false
    }

    /// `d` is declared in an interface: a requirement, never a C++ function.
    fn _is_requirement(self, d: *Decl?) -> bool {
        if d == &null || !isa<Declarations::FunctionDecl>(d) || d->semantic_dc == &null {
            return false
        }

        var *home? = (unwrap!(d->semantic_dc))->owner_decl()
        return home != &null && isa<Declarations::InterfaceDecl>(home)
    }

    fn _plannable(self, d: *Decl) -> bool {
        return self._is_type_decl(d) || d->kind == DeclKind::FunctionDecl || self._is_global_var(d)
    }

    /// A variable with namespace scope: its home is the TU or a module. Every
    /// local reaches _admit too (_admit_use on each NamedIdentExpr) and must
    /// stay out; a static data member never gets here (Speller::member_owner
    /// redirects it to its owner). Same predicate as EmitIR::_is_local.
    priv fn _is_global_var(self, d: *Decl) -> bool {
        if d->kind != DeclKind::VariableDecl {
            return false
        }

        var *dc? = d->semantic_dc
        if dc == &null {
            return false
        }

        return dc->dc_kind == DeclContextKind::TranslationUnit
            || dc->dc_kind == DeclContextKind::Module
    }

    /// The kinds with a C++ type. Interfaces are excluded on purpose.
    fn _is_type_decl(self, d: *Decl) -> bool {
        return d->kind == DeclKind::ClassDecl
            || d->kind == DeclKind::StructDecl
            || d->kind == DeclKind::UnionDecl
            || d->kind == DeclKind::EnumDecl
    }

    fn _outermost_type(self, d: *Decl) -> *Decl {
        var *cur = d
        var *dc? = d->semantic_dc
        while dc != &null && dc->is_type_scope() && dc->dc_kind != DeclContextKind::Extension {
            cur = unwrap!(Speller::rep(dc->dc_owner))
            dc = dc->dc_parent
        }

        return cur
    }

    fn _index_of(self, d: *Decl?) -> usize {
        var it = self._set_at.find((if (d != null) => (unwrap!(d) as usize) else => (0 as usize)) as u64)
        if it == self._set_at.end() {
            return usize::MAX
        }

        return it->second as usize
    }

    fn _off_of(self, d: *Decl) -> usize {
        var *sm = self._cg->ctx->sm
        if is_null_addr(sm) {
            return 0
        }

        if !d->range.start.is_valid() {
            return 0
        }

        return sm->get_offset(d->range.start)
    }
}

/// While it lives, what `plan` admits is named by the unit (EmitPlan::names),
/// inside a reach too: a witness and an extension scope are written whole by
/// every unit that needs them, whatever led to them
pub class OwnText {
    priv var _plan: *EmitPlan
    priv var _was:  u32

    fn OwnText(self, plan: *EmitPlan) {
        self._plan      = plan
        self._was       = plan->_reaching
        plan->_reaching = 0
    }

    @copy fn OwnText(self, const other: Self) = delete

    fn op finally(self) {
        self._plan->_reaching = self._was
    }
}

/// A plan run ahead (CodegenJob::make_plan), bound to one stream's
/// sink for one fill and given back as it was found.
///
/// A fill prunes the plan's entries by what its host already holds
/// (the interface PCH's keys, an earlier include's), and the same
/// plan fills again: the interface PCH's stream, then each kind of
/// the TU's compile, then the compile again without the PCH when
/// clang had something to say (CodegenJob::run). Left pruned, a
/// later fill emits a stream missing every declaration the pruning
/// dropped. op finally restores, so no return between the bind and
/// the end of the fill can skip it.
///
///          The context stays Planned (CodegenPhase): it fills again. A
///          plan's fills run one after another whatever thread asks: the
///          interface PCH's stream and the TU's key come side by side, and
///          the second waits here until the first has put the plan back. A
///          fill therefore writes the TU's context only under its lease.
///
///          A null plan leases nothing: the fill planned on its own context,
///          which dies with it.
pub class PlanLease {
    priv var _plan:  *EmitPlan?  = null
    priv var _saved: [PlanEntry]

    fn PlanLease(self, plan: *EmitPlan?, sink: *EmitSink?, ctx: *ASTContext) {
        self._plan = plan
        if plan == &null {
            return
        }

        plan->filling.lock()
        var *cg = plan->cg()
        eval if !defined!(NDEBUG) {
            if cg->sink != &null {
                kairo::std::ice_fail(
                    r"PlanLease: plan already bound to a sink (a fill without a lease)",
                )
            }
        }

        cg->require_phase(CodegenPhase::Planned)
        cg->sink = sink
        unwrap!(sink)->ice_ctx = ctx
        self._saved = plan->entries.copy()
    }

    // Not transferable: op finally restores the plan, and a copy would
    // restore it twice, the second time over a later lease's binding.
    @copy fn PlanLease(self, const other: Self) = delete

    fn op finally(self) {
        if self._plan == &null {
            return
        }

        self._plan->entries = self._saved.copy()
        // The sink is this stream's, gone before the plan fills again.
        self._plan->cg()->sink = &null
        self._plan->filling.unlock()
    }
}

/// "Does this layout reach `target` by value?" over the by-value spine:
/// records, tuples, fixed arrays, and a generic ARGUMENT only where the
/// primary stores that parameter by value. Pointers, references and the
/// (pre-migration) structural containers stop the walk.
pub class LayoutSpine {
    priv var _plan:   *EmitPlan
    priv var _target: *Decl?
    /// Collect mode (EmitPlan::_need_row): every layout decl the walk would
    /// compare against the target goes in here, and nothing answers true,
    /// so the walk covers the whole spine once for every target.
    pub var collect: unsafe *llvm::DenseSet<u64> = &null
    /// With `collect`: walk what building or destroying a value of the type
    /// may instantiate, not only what its layout needs. A record's own bases
    /// and fields follow it, and every argument of an imported template counts:
    /// `~vector<B>()` is constexpr, so clang instantiates it at the first use,
    /// and needs B complete there, not at the end of the unit.
    pub var held: bool = false
    /// With `held`: leave out the arguments of a C++ template that only points
    /// at them. Any other (`std::optional<B>`) may store one, and is complete
    /// with the record that holds it, so B comes before that record.
    pub var stored: bool = false

    fn LayoutSpine(self, plan: *EmitPlan, target: *Decl?) {
        self._plan = plan
        // In the form reaches() compares against: layout_decl's, which for
        // an ADT is its layout record.
        self._target = plan->layout_decl(target)
    }

    fn bases(self, list: *FrozenList<Declarations::InheritEdge>) -> bool {
        for var i: usize = 0; i < list->size(); ++i {
            var *e = list->get(i)
            if is_null_addr(e) {
                continue
            }

            if self.reaches(e->base) {
                return true
            }
        }

        return false
    }

    fn fields(self, list: *FrozenList<*Declarations::FieldDecl>) -> bool {
        for var i: usize = 0; i < list->size(); ++i {
            var *f = *list->get(i)
            if is_null_addr(f) {
                continue
            }

            // An anonymous union's members are laid out inside this record,
            // so they order it exactly as its own fields do.
            if f->is_anonymous_union {
                if self.fields(&unwrap!(self._plan->anon_union_of(f))->fields) {
                    return true
                }

                continue
            }

            if self.reaches(f->type_) {
                return true
            }
        }

        return false
    }

    /// What record `rec` holds by value: its bases and fields, an ADT's
    /// payloads.
    fn parts(self, rec: *Decl) -> bool {
        match rec->kind {
            case DeclKind::ClassDecl {
                var *n = cast<Declarations::ClassDecl>(rec)
                return self.bases(&n->derives_list) || self.fields(&n->fields)
            } case DeclKind::StructDecl {
                return self.fields(&cast<Declarations::StructDecl>(rec)->fields)
            } case DeclKind::UnionDecl {
                return self.fields(&cast<Declarations::UnionDecl>(rec)->fields)
            } case DeclKind::EnumDecl {
                var *n = cast<Declarations::EnumDecl>(rec)
                for var i: usize = 0; i < n->variants.size(); ++i {
                    var *v = *n->variants.get(i)
                    if !is_null_addr(v) && self.fields(&v->payload) {
                        return true
                    }
                }

                return false
            } default {
                return false
            }
        }
    }

    /// A method written with a C++ default argument (`= __kairo_default_f_x()`)
    /// has clang call the thunk where the member is declared, inside the
    /// record's body, so the default's type is defined ahead of the record.
    fn defaults(self, list: *FrozenList<*Declarations::FunctionDecl>) -> bool {
        for var i: usize = 0; i < list->size(); ++i {
            var *m = *list->get(i)
            if is_null_addr(m) || Speller::template_params(m).size() > 0 {
                continue
            }

            for var j: usize = 0; j < m->params.size(); ++j {
                var *p = *m->params.get(j)
                if is_null_addr(p)
                    || p->is_self
                    || p->is_pack
                    || p->default_thunk == &null
                    || !p->default_thunk_home {
                    continue
                }

                if self.reaches(p->type_) {
                    return true
                }
            }
        }

        return false
    }

    fn reaches(self, t: *Type?) -> bool {
        if t == &null {
            return false
        }

        var *c? = t->canonical
        if c == &null {
            c = t
        }

        match c->kind {
            case TypeKind::QualifiedType {
                return self.reaches(cast<QualifiedType>(c)->inner)
            }

            // `T?` holds its record by value (NullableTypeLowering).
            case TypeKind::NullableType {
                return self.reaches(cast<NullableType>(c)->lowered)
            } case TypeKind::RecordType {
                var *r  = cast<RecordType>(c)
                var *d? = self._plan->layout_decl(r->decl)
                var imp = DeclFacts::decl_is_imported(d)
                if self.collect != &null {
                    var fresh = self.collect->insert((if (d != null) => (unwrap!(d) as usize) else => (0 as usize)) as u64).second
                    if self.held && fresh && d != &null && !imp {
                        // A nested record is defined inside its outermost owner.
                        self.collect->insert(
                            self._plan->_outermost_type(d) as usize as u64,
                        )

                        self.parts(unwrap!(d))
                    }
                } else if d == self._target {
                    return true
                }

                // A payload struct is defined inside its ADT's body, so what it
                // holds by value orders the ADT exactly as its own fields
                // would. Its type names the struct, never the ADT.
                var *ps? = dyn_cast_if_present<Declarations::StructDecl>(d)
                if ps != &null && ps->is_adt_payload {
                    return self.fields(&ps->fields)
                }

                if self.stored
                    && imp
                    && LowerTargets::cxx_std_points_at(
                        DeclFacts::decl_cxx_spelling(d),
                    ) {
                    return false
                }

                // An imported C++ template may store an argument inline
                // (`llvm::SmallVector<(A, B), 4>`), which no Kairo field says.
                // A tuple record has no source position to fall into place by,
                // so one as such an argument orders the holder after it (O36b).
                // Other records keep (fid, offset) order: `vector<B>` in A and
                // `vector<A>` in B is valid C++ an edge would make a cycle.
                for var i: usize = 0; i < r->args.size(); ++i {
                    var *a = *r->args.get(i)
                    if imp && self._plan->is_tuple_type(a) {
                        if self.reaches(a) {
                            return true
                        }

                        continue
                    }

                    if !(self.held && imp) && !self._plan->param_by_value(d, i as u32, self.held) {
                        continue
                    }

                    if self.reaches(a) {
                        return true
                    }
                }

                return false
            } case TypeKind::TupleType {
                var *tp = cast<TupleType>(c)
                for var i: usize = 0; i < tp->elements.size(); ++i {
                    if self.reaches(*tp->elements.get(i)) {
                        return true
                    }
                }

                return false
            } case TypeKind::FixedArrayType {
                return self.reaches(cast<FixedArrayType>(c)->element)
            } case TypeKind::BuiltinType {
                // A builtin spelled as a class (`f256` -> F256) is that class
                // held by value: a field of it needs the class defined first.
                var *ld? = cast<BuiltinType>(c)->lang_decl
                if ld == &null {
                    return false
                }

                var *d? = self._plan->layout_decl(ld)
                if self.collect != &null {
                    self.collect->insert((if (d != null) => (unwrap!(d) as usize) else => (0 as usize)) as u64)
                } else if d == self._target {
                    return true
                }

                return false
            } default {
                return false
            }
        }
    }
}

/// `t` says nothing of what the value is: no type at all (a C++ template's
/// result in a generic body), or a C++ type kept only as its spelling (the
/// `auto` of a function whose body returns what a Kairo call returned). Either
/// may be a panic result.
pub fn plan_open_type(t: *Type?) -> bool {
    return t == &null || isa_and_present<OpaqueFFIType>(canon_unqual(t->canonical))
}

/// `d` is a C++ function that declares no result type Kairo knows. One that
/// names its type (`T get()`) returns no panic result.
fn plan_open_result(d: *Decl?) -> bool {
    var *f? = dyn_cast_if_present<Declarations::FunctionDecl>(d)
    return f != &null
        && f->is_imported()
        && f->return_type != &null
        && plan_open_type(f->return_type)
}

/// `n` may return a panic result that no Sema rule has seen: its own type is
/// open (plan_open_type), and it calls a value, a member only the instance
/// can pick, or a C++ function with an open result. A Kairo function is
/// bound, so its panic set was checked.
pub fn plan_untyped_call(n: *CallExpr) -> bool {
    if !plan_open_type(n->type_)
        || n->helper_call != PreambleHelper::None
        || n->fmt_dyn
        || n->finalize != FinalizeKind::None {
        return false
    }

    var *d? = callee_decl(n)
    if d != &null {
        return if (isa<Declarations::FunctionDecl>(d)) => (plan_open_result(d))
               else => !isa<Declarations::TypeAliasDecl>(d)
    }

    var *ch? = dyn_cast_if_present<ChainExpr>(strip_parens(n->callee))
    if ch == &null || ch->steps.size() == 0 {
        return true
    }

    var *last = ch->steps.get(ch->steps.size() - 1)
    var member = last->access_kind == ChainExpr::AccessKind::Dot
        || last->access_kind == ChainExpr::AccessKind::Arrow
    if !member || ch->receiver_type() == &null {
        return true
    }

    // a member of a typed receiver is one of the C++ record's own
    var *cell? = last->candidate_cell
    for var i: usize = 0; cell != &null && i < cell->size(); ++i {
        if plan_open_result(cell->get(i)) {
            return true
        }
    }

    return false
}

/// `x` has no type of its own because a C++ result is in it (plan_open_type).
/// Not a `null`, which takes its type from the other operand, and not a
/// call of a Kairo function by its name: that one is bound, so its panic set
/// is known whatever its pack holds (`n + count(...xs)`).
fn plan_untyped_operand(x: *Expr) -> bool {
    if !plan_open_type(x->type_) {
        return false
    }

    match x->kind {
        case ExprKind::NullLiteralExpr {
            return false
        } case ExprKind::CallExpr {
            var *c = cast<CallExpr>(x)
            var *f? = dyn_cast_if_present<Declarations::FunctionDecl>(
                callee_decl(c),
            )

            return f == &null || f->is_imported() || !isa<NamedIdentExpr>(c->callee)
        } default {
            return true
        }
    }
}

/// Operator `e` on `a` and `b` works on a plan_untyped_operand, or has an
/// open result that no operand explains: a C++ `auto operator+`. The operand
/// that explains one is the call plan_untyped_operand leaves out.
fn plan_open_op(e: *Expr, a: *Expr, b: *Expr) -> bool {
    if plan_untyped_operand(a) || plan_untyped_operand(b) {
        return true
    }

    return plan_open_type(e->type_) && !plan_open_type(a->type_) && !plan_open_type(b->type_)
}

/// `e` is an operator on a value nothing types before the instance
/// (`w.get() + 1` on a C++ template's result), or a C++ operator with an open
/// result (`auto operator+`), so only the instance knows whether it panics.
/// Not `&`, not plain `=`.
pub fn plan_untyped_op(e: *Expr) -> bool {
    match e->kind {
        case ExprKind::UnaryOperatorExpr {
            var *u = cast<UnaryOperatorExpr>(e)
            return !u->is_mode_marker
                && !u->materialize
                && !u->deferred
                && u->op_token.kind != TokenKind::OpAmp
                && plan_open_op(e, u->operand, u->operand)
        } case ExprKind::BinaryOperatorExpr {
            var *b = cast<BinaryOperatorExpr>(e)
            return b->type_cmp_lhs == &null && plan_open_op(e, b->lhs, b->rhs)
        } case ExprKind::AssignOperatorExpr {
            var *a = cast<AssignOperatorExpr>(e)
            return a->op_token.kind != TokenKind::OpEqual && plan_open_op(e, a->lhs, a->rhs)
        } case ExprKind::SubscriptExpr {
            var *s = cast<SubscriptExpr>(e)
            return plan_open_op(e, s->base, s->index)
        } default {
            return false
        }
    }
}

/// `d_in`, or a declaration enclosing it, has a `<T: type>` parameter
/// (Sema's panic_in_duck): the C++-checked regime, whose member calls
/// through T EmitIR wraps (LowerTargets::nopanic_call).
pub fn plan_under_duck(d_in: *Decl?) -> bool {
    var *d? = d_in
    for var depth: u32 = 0; d != &null && depth < 64; ++depth {
        var gps = DeclFacts::decl_generic_params(d)
        for var i: usize = 0; i < gps.size(); ++i {
            if !is_null_addr(gps[i])
                && gps[i]->kind_bound == Declarations::GenericParamKindBound::Duck {
                return true
            }
        }

        var *dc? = d->semantic_dc
        if dc == &null {
            return false
        }

        d = dc->owner_decl()
    }

    return false
}

/// Sema's `destructive` answer for record `d` (ClassDecl::destructive), the
/// one the emitter reads: No for anything that is not a Kairo class and for
/// a class whose facts were never computed.
pub fn plan_dm_fact(d: *Decl?) -> Declarations::DestructiveFact {
    var *r? = Speller::rep(d)
    var *c? = dyn_cast_if_present<Declarations::ClassDecl>(r)
    if c == &null || DeclFacts::decl_is_imported(r) {
        return Declarations::DestructiveFact::No
    }

    if c->destructive == Declarations::DestructiveFact::Unset {
        return Declarations::DestructiveFact::No
    }

    return c->destructive
}

/// plan_dm_fact for a type: Unknown for a type that depends on a generic
/// parameter and for an instance of a generic record (its answer is the
/// trait's, `::__kairo_dm<T>`), No for every type that is not a record.
pub fn plan_dm_type_fact(t: *Type?) -> Declarations::DestructiveFact {
    if t == &null || t->canonical == &null {
        return Declarations::DestructiveFact::No
    }

    var *c? = canon_unqual(t->canonical)
    if unwrap!(c)->is_dependent() || unwrap!(c)->is_instantiation_dependent() {
        return Declarations::DestructiveFact::Unknown
    }

    var *rt? = dyn_cast_if_present<RecordType>(c)
    if rt == &null || rt->decl == &null {
        return Declarations::DestructiveFact::No
    }

    var f = plan_dm_fact(rt->decl)
    if f != Declarations::DestructiveFact::No && (rt->args.size() > 0 || rt->outer != &null) {
        return Declarations::DestructiveFact::Unknown
    }

    return f
}

/// The functions declared directly in `dc`: its record's methods (a
/// record keeps them in its own list, not its scope's), then its
/// scope's. One function may be listed twice.
pub fn plan_scope_fns(dc: *DeclContext) -> [*Declarations::FunctionDecl] {
    var out: [*Declarations::FunctionDecl]
    var *oc? = dyn_cast_if_present<Declarations::ClassDecl>(dc->dc_owner)
    if oc != &null {
        for var i: usize = 0; i < oc->methods.size(); ++i {
            var *m? = oc->methods[i]
            if m != &null {
                out.push(unwrap!(m))
            }
        }
    }

    for var i: usize = 0; i < dc->dc_decls.size(); ++i {
        var *g? = dyn_cast<Declarations::FunctionDecl>(*dc->dc_decls.get(i))
        if g != &null {
            out.push(unwrap!(g))
        }
    }

    return out
}

/// --test-sema-agreement-swap: for `f` named as the flag's first half, the
/// function named as its second half, looked for in the scopes enclosing
/// `f`, innermost first; `f` itself otherwise. The agreement pass is told
/// Kairo bound `f`'s calls to it, and the plan declares it wherever it
/// declares `f`, so a repair finds it in every TU that writes such a call.
pub fn plan_agree_swap(cg: *CodegenContext,
                       f:  *Declarations::FunctionDecl) -> *Declarations::FunctionDecl {
    if f->is_operator || cg->ctx->get_spelling(f->name) != cg->opts.agree_swap_from {
        return f
    }

    var *dc? = f->semantic_dc
    for var depth: u32 = 0; dc != &null && depth < 64; ++depth {
        var fns = plan_scope_fns(unwrap!(dc))
        for var i: usize = 0; i < fns.size(); ++i {
            var *g = fns[i]
            if !g->is_operator && cg->ctx->get_spelling(g->name) == cg->opts.agree_swap_to {
                return g
            }
        }

        dc = dc->dc_parent
    }

    return f
}
