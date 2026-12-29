/// --- The Kairo Project ------------------------------ AST/DeclFacts.k --- ///
///
/// Reading the CRTP mixin slots off a `*Decl`.
///
///   \detail
///     TemplateParams, FFILinkage and Redeclarable are mixins: each decl kind
///     derives its own instantiation, so there is no base a `*Decl` can be
///     read through, and every consumer that needed `generic_params` off a
///     base pointer wrote the same eight-arm switch. Those switches lived in
///     TypeResolve, ChainBinding, TypeUtil, MemberLookup, TypeExport,
///     ForeignInstantiate, DeclImport and RedeclMerge, and disagreed on which
///     kinds they covered. This is the one copy.
///
///     Every accessor answers for EVERY kind that carries the slot, and the
///     empty / null / false answer for every kind that does not. A caller
///     that wants a narrower set filters on kind itself.
///
///   Layer: AST. Imports AST only.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "Native/Types.hh" // kairo::std::ice_fail
ffi "c++" import "llvm/ADT/StringMap.h"
ffi "c++" import "vector"

import AST::ASTSupport::{
    FrozenList,
    create_empty_frozen_list,
}
import AST::Context::ASTContext::ASTContext
import AST::Context::DeclContext::{
    DeclContext,
    DeclContextKind,
}
import AST::Context::TranslationUnit::TranslationUnit
import AST::Kind::TypeKind::TypeKind
import AST::LangItems::{
    LowerTargets,
    WellKnownDecls,
    WellKnownType,
    cxx_root_name,
    entry_point_name,
}
import AST::Mixin::Annotation::VisibilityKind
import AST::Mixin::FFILinkage::{
    ForeignLayout,
    LinkageKind,
}
import AST::Mixin::TemplateParams::ForeignFill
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
    canon_has_const,
    canon_quals,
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
    ParenExpr,
    SubscriptExpr,
}
import AST::Node::PrimaryExpressions::{
    ChainExpr,
    NamedIdentExpr,
}
import AST::Node::Statements::{
    CompoundStmt,
    ConditionalStmt,
    DeclStmt,
    IndexedForStmt,
    RangedForStmt,
    StaticAssertStmt,
}
import AST::Node::Types::{
    CXXLValueRefType,
    CXXRValueRefType,
    ChainType,
    FixedArrayType,
    FunctionPointerType,
    GenericParamType,
    NullableType,
    OpaqueFFIType,
    PackExpansionType,
    PointerType,
    TupleType,
    VariadicPackType,
}
import AST::OperatorFacts::OperatorFacts
import AST::ParamMode::ParamMode
import Support::NullAddr::is_null_addr
import Token::Token::Token
import Token::TokenKind::TokenKind

/// # Namespace scopes

/// The declarations `d` stands for in a namespace scope, pushed on `out`
/// in source order: `d` itself, or, for a wrapper, what it holds: a
/// `module` block's decls, a visibility group's members, an `eval` block's
/// body, flattened through nested wrappers. A pass that walks the file's
/// top-level items for generic declarations calls this on each, so a
/// declaration inside `module m { }` is reached as one at file scope is
/// (RequiresDesugar, ConstraintExtraction: a bound there was dropped).
pub fn scope_decls(d: *Decl?, @inout out: [*Decl]) {
    if d == &null {
        return
    }

    if isa<Declarations::ModuleDecl>(d) {
        var *m = cast<Declarations::ModuleDecl>(d)
        for var i: usize = 0; i < m->dc_decls.size(); i++ {
            scope_decls(*m->dc_decls.get(i), &out)
        }

        return
    }

    if isa<Declarations::VisibilityGroupDecl>(d) {
        var *g = cast<Declarations::VisibilityGroupDecl>(d)
        for var i: usize = 0; i < g->members.size(); i++ {
            scope_decls(*g->members.get(i), &out)
        }

        return
    }

    if isa<Declarations::EvalBlockDecl>(d) {
        var *b = cast<Declarations::EvalBlockDecl>(d)
        for var i: usize = 0; i < b->body.size(); i++ {
            scope_decls(*b->body.get(i), &out)
        }

        return
    }

    out.push(d)
}

/// Every declaration in `s`, an `eval if` or `eval for` of a file, a module
/// or an extension as the parser left it, pushed on `out` in source order:
/// each branch's, whichever one the condition takes, and those of the
/// statements nested in a branch. Such a declaration joins its scope's
/// dc_decls only when EvalIfFolding hoists the branch.
pub fn eval_stmt_decls(s: *Stmt?, @inout out: [*Decl]) {
    if s == &null {
        return
    }

    var *ds? = dyn_cast<DeclStmt>(s)
    if ds != &null {
        if !is_null_addr(ds->decl) {
            out.push(ds->decl)
        }

        return
    }

    var *b? = dyn_cast<CompoundStmt>(s)
    if b != &null {
        for var i: usize = 0; i < b->body.size(); ++i {
            eval_stmt_decls(b->body[i], &out)
        }

        return
    }

    var *c? = dyn_cast<ConditionalStmt>(s)
    if c != &null && c->is_eval {
        eval_stmt_decls(c->then_, &out)
        eval_stmt_decls(c->else_, &out)
        return
    }

    var *r? = dyn_cast<RangedForStmt>(s)
    if r != &null && r->is_eval {
        eval_stmt_decls(r->body, &out)
        return
    }

    var *x? = dyn_cast<IndexedForStmt>(s)
    if x != &null && x->is_eval {
        eval_stmt_decls(x->body, &out)
    }
}

/// The `eval assert` that `d` carries at file scope, in a module or in a
/// type body (an EvalBlockDecl whose `stmt` is the assertion), or null for
/// any other declaration, an `eval if` / `eval for` carrier included.
pub fn eval_assert_of(d: *Decl?) -> *StaticAssertStmt? {
    var *b? = dyn_cast_if_present<Declarations::EvalBlockDecl>(d)
    if b == &null {
        return &null
    }

    return dyn_cast_if_present<StaticAssertStmt>(b->stmt)
}

/// Reaching a mixin of a Decl whose class is not known: Kairo's mixins are
/// generic over the deriving class and have no common base, so each
/// accessor asks every class that derives one. The two macros write that
/// question once: under `if isa<K>(d)`, the statement `pre cast<K>(d) post`,
/// for each class K that derives the mixin.
priv macro template_params_of!(d, pre, post) {
    if isa<Declarations::ClassDecl>(d) {
        pre cast<Declarations::ClassDecl>(d) post
    }

    if isa<Declarations::StructDecl>(d) {
        pre cast<Declarations::StructDecl>(d) post
    }

    if isa<Declarations::UnionDecl>(d) {
        pre cast<Declarations::UnionDecl>(d) post
    }

    if isa<Declarations::InterfaceDecl>(d) {
        pre cast<Declarations::InterfaceDecl>(d) post
    }

    if isa<Declarations::EnumDecl>(d) {
        pre cast<Declarations::EnumDecl>(d) post
    }

    if isa<Declarations::TypeAliasDecl>(d) {
        pre cast<Declarations::TypeAliasDecl>(d) post
    }

    if isa<Declarations::FunctionDecl>(d) {
        pre cast<Declarations::FunctionDecl>(d) post
    }

    if isa<Declarations::ExtensionDecl>(d) {
        pre cast<Declarations::ExtensionDecl>(d) post
    }
}

priv macro ffi_linkage_of!(d, pre, post) {
    if isa<Declarations::ClassDecl>(d) {
        pre cast<Declarations::ClassDecl>(d) post
    }

    if isa<Declarations::StructDecl>(d) {
        pre cast<Declarations::StructDecl>(d) post
    }

    if isa<Declarations::UnionDecl>(d) {
        pre cast<Declarations::UnionDecl>(d) post
    }

    if isa<Declarations::InterfaceDecl>(d) {
        pre cast<Declarations::InterfaceDecl>(d) post
    }

    if isa<Declarations::EnumDecl>(d) {
        pre cast<Declarations::EnumDecl>(d) post
    }

    if isa<Declarations::TypeAliasDecl>(d) {
        pre cast<Declarations::TypeAliasDecl>(d) post
    }

    if isa<Declarations::FunctionDecl>(d) {
        pre cast<Declarations::FunctionDecl>(d) post
    }

    if isa<Declarations::VariableDecl>(d) {
        pre cast<Declarations::VariableDecl>(d) post
    }
}

/// # TemplateParams
///
/// Function, Struct, Class, Interface, Extension, Enum, Union, TypeAlias.

pub fn decl_generic_params(d: *Decl?) -> FrozenList<*Declarations::GenericParamDecl> {
    if d == &null {
        return create_empty_frozen_list<*Declarations::GenericParamDecl>()
    }

    template_params_of!(d, return, ->generic_params)
    return create_empty_frozen_list<*Declarations::GenericParamDecl>()
}

/// The first type pack in `gps` that is not the last parameter, or null.
/// An instance's arguments are one per parameter with the pack's elements
/// at the end, so such a pack gets no arguments of its own and the
/// parameters after it would be read as its elements.
pub fn misplaced_pack(gps: FrozenList<*Declarations::GenericParamDecl>) -> *Declarations::GenericParamDecl? {
    for var i: usize = 0; i + 1 < gps.size(); ++i {
        if !is_null_addr(gps[i]) && gps[i]->is_pack {
            return gps[i]
        }
    }

    return &null
}

/// `d` is a Kairo generic with a misplaced_pack: SC116E at its declaration
/// and no instance, so every use of it is poisoned without a report. An
/// imported C++ template keeps its own parameter order, clang deduces it.
pub fn decl_has_no_instance(d: *Decl?) -> bool {
    return misplaced_pack(decl_generic_params(d)) != &null && !decl_is_imported(d)
}

/// The decl's `requires` clause (RequiresDesugar hoisted every inline
/// bound into it), or null.
pub fn decl_requires_clause(d: *Decl?) -> *Expr? {
    if d == &null {
        return &null
    }

    template_params_of!(d, return, ->requires_clause)
    return &null
}

/// No parameter of `d` carries a bound and `d` has no `requires` clause.
/// Two templates that differ in their bounds are two constrained C++
/// templates, ordered by constraint, so the twin checks (extension blocks,
/// partial specializations) compare only unbounded pairs.
pub fn decl_unbounded(d: *Decl?) -> bool {
    if decl_requires_clause(d) != &null {
        return false
    }

    var gps = decl_generic_params(d)
    for var i: usize = 0; i < gps.size(); ++i {
        var *gp = gps[i]
        if is_null_addr(gp) || gp->impl_bounds.size() > 0 || gp->derives_bounds.size() > 0 {
            return false
        }
    }

    return true
}

/// The slot itself, for a writer (DeclImport fills it). Null for a kind
/// that has none.
pub fn decl_generic_params_slot(d: *Decl?) -> unsafe *FrozenList<*Declarations::GenericParamDecl> {
    if d == &null {
        return &null
    }

    template_params_of!(d, return unsafe &, ->generic_params)
    return &null
}

pub fn decl_spec_kind(d: *Decl?) -> Declarations::SpecKind {
    if d == &null {
        return Declarations::SpecKind::None
    }

    template_params_of!(d, return, ->spec_kind)
    return Declarations::SpecKind::None
}

pub fn decl_set_spec_kind(d: *Decl?, k: Declarations::SpecKind) {
    if d == &null {
        return
    }

    template_params_of!(d, , ->spec_kind = k; return)
}

pub fn decl_spec_args(d: *Decl?) -> FrozenList<*Type> {
    if d == &null {
        return create_empty_frozen_list<*Type>()
    }

    template_params_of!(d, return, ->spec_args)
    return create_empty_frozen_list<*Type>()
}

/// `instantiated_from`, or null: the primary for a spec, the pattern for an
/// implicit instance, null for a plain decl.
pub fn decl_instantiated_from(d: *Decl?) -> *Decl? {
    if d == &null {
        return &null
    }

    template_params_of!(d, return, ->instantiated_from)
    return &null
}

pub fn decl_set_instantiated_from(d: *Decl?, p: *Decl?) {
    if d == &null {
        return
    }

    template_params_of!(d, , ->instantiated_from = p; return)
}

/// The primary `d` has a partial specialization (TemplateParams::
/// has_partials): its instance's fields need not be its own.
pub fn decl_has_partials(d: *Decl?) -> bool {
    if d == &null {
        return false
    }

    template_params_of!(d, return, ->has_partials)
    return false
}

pub fn decl_set_has_partials(d: *Decl?) {
    if d == &null {
        return
    }

    template_params_of!(d, , ->has_partials = true; return)
}

/// The pattern a decl is an instance of, or the decl itself.
pub fn decl_pattern(d: *Decl?) -> *Decl? {
    var *p? = decl_instantiated_from(d)
    return if (p != &null) => (p) else => d
}

/// A value of canonical type `c` is a C++ class object: a class, struct,
/// union or ADT enum. An enum with no payload is a C++ `enum class`, an
/// integer that copies as cheaply as it moves.
pub fn is_class_object(c: *Type?) -> bool {
    if c == &null || !isa<RecordType>(c) {
        return false
    }

    var *en? = dyn_cast_if_present<Declarations::EnumDecl>(
        decl_pattern(cast<RecordType>(c)->decl),
    )

    return en == &null || en->is_adt
}

/// `d`'s pattern has generic parameters. A record type naming it is an
/// instance even with no arguments: the empty pack of an all-pack type
/// (`Seq<>`) is the registry instance, never the pattern.
pub fn decl_is_generic(d: *Decl?) -> bool {
    return decl_generic_params(decl_pattern(d)).size() != 0
}

/// The decl whose generic `extend` blocks (`extend <T> Box<T>`) apply to
/// `d`, besides `d`'s own: its pattern. An explicit specialization is its
/// own declaration and takes none (`d`: only the blocks written for it).
pub fn decl_extension_pattern(d: *Decl?) -> *Decl? {
    if decl_spec_kind(d) == Declarations::SpecKind::Explicit {
        return d
    }

    return decl_pattern(d)
}

pub fn decl_is_instance(d: *Decl?) -> bool {
    return decl_spec_kind(d) == Declarations::SpecKind::Instantiated
}

/// The ForeignFill byte of `d`, or null for a kind that carries none a
/// fill could set (only the record kinds and Interface/Enum do).
priv fn _foreign_fill_slot(d: *Decl?) -> unsafe *u8 {
    if d == &null {
        return &null
    }

    if isa<Declarations::ClassDecl>(d) {
        return unsafe &cast<Declarations::ClassDecl>(d)->foreign_fill
    }

    if isa<Declarations::StructDecl>(d) {
        return unsafe &cast<Declarations::StructDecl>(d)->foreign_fill
    }

    if isa<Declarations::UnionDecl>(d) {
        return unsafe &cast<Declarations::UnionDecl>(d)->foreign_fill
    }

    if isa<Declarations::InterfaceDecl>(d) {
        return unsafe &cast<Declarations::InterfaceDecl>(d)->foreign_fill
    }

    if isa<Declarations::EnumDecl>(d) {
        return unsafe &cast<Declarations::EnumDecl>(d)->foreign_fill
    }

    return &null
}

/// Where clang's fill of `d` stands. An ACQUIRE load: it is read on any
/// Sema thread with no lock while ForeignInstantiate::fill may be
/// publishing it, and a reader that sees Filled goes on to read the tables
/// the fill wrote before its release store (ForeignFill's header).
pub fn decl_foreign_fill(d: *Decl?) -> ForeignFill {
    var unsafe *s = _foreign_fill_slot(d)
    if s == &null {
        return ForeignFill::Shell
    }

    return (__builtin_atomic_load(unsafe (s as *const u8), MemoryOrder::Acquire) as ForeignFill)
}

/// clang has filled `d` (ForeignFill::Filled): its own tables are the
/// answer, not its pattern's.
pub fn decl_instantiated(d: *Decl?) -> bool {
    return decl_foreign_fill(d) == ForeignFill::Filled
}

/// True for a kind ForeignInstantiate cannot fill at all, so a caller
/// asking "did the fill fail" gets "yes, and do not try" for free.
pub fn decl_fill_failed(d: *Decl?) -> bool {
    if d == &null {
        return true
    }

    if !isa<Declarations::ClassDecl>(d)
        && !isa<Declarations::StructDecl>(d)
        && !isa<Declarations::UnionDecl>(d) {
        return true
    }

    return decl_foreign_fill(d) == ForeignFill::FailedSticky
}

/// The one writer of a ForeignFill: `d` leaves Shell for `f`, Filled or
/// FailedSticky, both terminal. ForeignInstantiate calls it holding its
/// `_mu`, which serialises every writer, so a plain store would do for
/// them; it is a RELEASE store for the unlocked readers, and the last
/// write of the fill. Leaving a terminal state is a fill bug (two fills
/// of one shell, or a verdict over a filled one): an ICE in a debug build.
pub fn decl_publish_fill(d: *Decl, f: ForeignFill) {
    var unsafe *s = _foreign_fill_slot(d)
    if s == &null {
        return
    }

    eval if !defined!(NDEBUG) {
        var old = (__builtin_atomic_load(
            unsafe (s as *const u8),
            MemoryOrder::Relaxed,
        ) as ForeignFill)
        if old != ForeignFill::Shell || f == ForeignFill::Shell {
            kairo::std::ice_fail(
                "decl_publish_fill: a ForeignFill leaves Shell once, for Filled or FailedSticky",
            )
        }
    }

    __builtin_atomic_store(unsafe (s as *u8), f as u8, MemoryOrder::Release)
}

/// `import cxx::std::vector`: a plain path through the `cxx` overlay,
/// `first` being path_segments[0] as spelled. No file answers it, so the
/// preprocessor leaves it alone and phase I binds the C++ names
/// (ImportResolution::_resolve_cxx). A macro in the path keeps the
/// preprocessor's R011E: a header's macros belong to no namespace.
pub fn import_names_cxx_overlay(id: *Declarations::ImportDecl, const first: string) -> bool {
    if id->has_ffi_linkage() || id->import_kind != Declarations::ImportKind::Native {
        return false
    }

    if id->path_segments.size() == 0 || first != cxx_root_name() {
        return false
    }

    if id->last_seg_is_macro {
        return false
    }

    for var i: usize = 0; i < id->items.size(); ++i {
        if id->items[i].is_macro {
            return false
        }
    }

    return true
}

/// `d`'s type as written (a variable's, a parameter's or a field's), or
/// null: the node before canonicalisation, so an alias it names is still
/// there to read.
pub fn decl_written_type(d: *Decl?) -> *Type? {
    if d == &null {
        return &null
    }

    var *v? = dyn_cast<Declarations::VariableDecl>(d)
    if v != &null {
        return v->type_
    }

    var *p? = dyn_cast<Declarations::ParamDecl>(d)
    if p != &null {
        return p->type_
    }

    var *f? = dyn_cast<Declarations::FieldDecl>(d)
    if f != &null {
        return f->type_
    }

    return &null
}

/// # FFILinkage
///
/// Function, Variable, Struct, Class, Interface, Enum, Union, TypeAlias,
/// Import.

/// `d` lives in a body: a parameter, a body local, a binder, a generic
/// parameter or a statement-scope declaration. Everything with no
/// symbol-table home.
pub fn decl_is_local(d: *Decl) -> bool {
    if isa<Declarations::ParamDecl>(d) || isa<Declarations::GenericParamDecl>(d) {
        return true
    }

    if !isa<Declarations::VariableDecl>(d) {
        return false
    }

    var *dc? = d->semantic_dc
    return dc == &null
        || dc->is_function()
        || dc->dc_kind == DeclContextKind::Block
        || dc->dc_kind == DeclContextKind::Lambda
}

pub fn decl_is_imported(d: *Decl?) -> bool {
    if d == &null {
        return false
    }

    ffi_linkage_of!(d, return, ->is_imported())
    return false
}

/// `d` is an instance of a C++ template, filled or not: only a successful fill
/// marks the instance itself as imported.
pub fn decl_is_cxx_instance(d: *Decl?) -> bool {
    return decl_is_instance(d) && decl_is_imported(decl_instantiated_from(d))
}

/// `d` is written with a foreign linkage (`ffi "c"` / `ffi "c++"`, alone or
/// in an `ffi { }` block, which stamps every child): C or C++ owns its
/// spelling.
pub fn decl_has_ffi_linkage(d: *Decl?) -> bool {
    if d == &null {
        return false
    }

    ffi_linkage_of!(d, return, ->has_ffi_linkage())
    return false
}

/// The record `d` is a member type of, or null: at namespace scope, in a
/// function, in an extension body (an extension opens no C++ class scope
/// a type could live in), or in an enum (its payload structs and layout
/// record ARE the enum's, laid out by EnumLayoutLowering, never member
/// types named through an instance).
pub fn decl_type_owner(d: *Decl?) -> *Decl? {
    if d == &null {
        return &null
    }

    var *lex? = d->lexical_dc
    if lex != &null && lex->dc_kind == DeclContextKind::Extension {
        return &null
    }

    var *dc? = d->semantic_dc
    if dc == &null || !dc->is_type_scope() {
        return &null
    }

    if dc->dc_kind == DeclContextKind::Extension || dc->dc_kind == DeclContextKind::Enum {
        return &null
    }

    return dc->owner_decl()
}

/// `d` is a record nested, at any depth, in a GENERIC record: its owners'
/// parameters are implicit in it (Type::TypeFlags::InGenericOwner).
pub fn decl_in_generic_owner(d: *Decl?) -> bool {
    if d == &null
        || !(isa<Declarations::ClassDecl>(d)
            || isa<Declarations::StructDecl>(d)
            || isa<Declarations::UnionDecl>(d)
            || isa<Declarations::EnumDecl>(d)) {
        return false
    }

    // An imported template's member type is clang's: each instance's is its
    // own filled decl (TypeResolve::_foreign_instance_of), never a pattern
    // type seen through an instance.
    if decl_is_imported(d) {
        return false
    }

    var *o?        = decl_type_owner(d)
    var depth: u32 = 0
    while o != &null && depth < 64 {
        if decl_generic_params(o).size() > 0 {
            return true
        }

        o = decl_type_owner(o)
        depth += 1
    }

    return false
}

/// `d` is an imported C++ class template, or a record nested at any depth
/// in one. Its members exist per instance, so a Kairo out-of-line
/// definition has no single C++ function to define.
pub fn decl_in_cxx_template(d: *Decl?) -> bool {
    if !decl_is_imported(d) {
        return false
    }

    var *o?        = d
    var depth: u32 = 0
    while o != &null && depth < 64 {
        if decl_generic_params(o).size() > 0 {
            return true
        }

        o = decl_type_owner(o)
        depth += 1
    }

    return false
}

/// FFILinkage::cxx_noexcept_value of `d`; false for a kind without the mixin
pub fn decl_noexcept_value(d: *Decl?) -> bool {
    if d == &null {
        return false
    }

    if isa<Declarations::FieldDecl>(d) {
        return cast<Declarations::FieldDecl>(d)->cxx_noexcept_value
    }

    ffi_linkage_of!(d, return, ->cxx_noexcept_value)
    return false
}

/// The clang decl behind an imported entity, as *void (this layer cannot
/// name clang). Null on a Kairo-authored decl and on kinds without the mixin.
pub fn decl_clang(d: *Decl?) -> unsafe *void {
    if d == &null {
        return &null
    }

    ffi_linkage_of!(d, return, ->clang_decl)
    return &null
}

pub fn decl_origin_set(d: *Decl?) -> unsafe *void {
    if d == &null {
        return &null
    }

    ffi_linkage_of!(d, return, ->origin_set)
    return &null
}

pub fn decl_origin_fid(d: *Decl?) -> u32 {
    if d == &null {
        return 0
    }

    ffi_linkage_of!(d, return, ->origin_fid)
    return 0
}

/// `d` is an imported record declared in an `extern "C"` context
/// (FFILinkage::ffi_c_record).
pub fn decl_is_c_record(d: *Decl?) -> bool {
    if d == &null {
        return false
    }

    ffi_linkage_of!(d, return, ->ffi_c_record)
    return false
}

pub fn decl_cxx_spelling(d: *Decl?) -> string {
    if d == &null {
        return ""
    }

    ffi_linkage_of!(d, return, ->cxx_spelling.copy())
    return ""
}

/// The elaborated keyword of an imported tag whose name is hidden by an
/// ordinary name (FFILinkage::ffi_tag_keyword), or "".
pub fn decl_ffi_tag_keyword(d: *Decl?) -> string {
    if d == &null {
        return ""
    }

    if isa<Declarations::ClassDecl>(d) {
        return cast<Declarations::ClassDecl>(d)->ffi_tag_keyword.copy()
    }

    if isa<Declarations::StructDecl>(d) {
        return cast<Declarations::StructDecl>(d)->ffi_tag_keyword.copy()
    }

    if isa<Declarations::UnionDecl>(d) {
        return cast<Declarations::UnionDecl>(d)->ffi_tag_keyword.copy()
    }

    if isa<Declarations::EnumDecl>(d) {
        return cast<Declarations::EnumDecl>(d)->ffi_tag_keyword.copy()
    }

    return ""
}

pub fn decl_set_ffi_tag_keyword(d: *Decl?, const kw: string) {
    if d == &null {
        return
    }

    if isa<Declarations::ClassDecl>(d) {
        cast<Declarations::ClassDecl>(d)->ffi_tag_keyword = kw.copy()
        return
    }

    if isa<Declarations::StructDecl>(d) {
        cast<Declarations::StructDecl>(d)->ffi_tag_keyword = kw.copy()
        return
    }

    if isa<Declarations::UnionDecl>(d) {
        cast<Declarations::UnionDecl>(d)->ffi_tag_keyword = kw.copy()
        return
    }

    if isa<Declarations::EnumDecl>(d) {
        cast<Declarations::EnumDecl>(d)->ffi_tag_keyword = kw.copy()
        return
    }
}

/// The header tag a bodiless `ffi` record declaration names
/// (FFILinkage::ffi_tag_target), or null.
pub fn decl_ffi_tag_target(d: *Decl?) -> *Decl? {
    if d == &null {
        return &null
    }

    if isa<Declarations::ClassDecl>(d) {
        return unsafe ((cast<Declarations::ClassDecl>(d)->ffi_tag_target as unsafe *Decl) as *Decl)
    }

    if isa<Declarations::StructDecl>(d) {
        return unsafe ((cast<Declarations::StructDecl>(d)->ffi_tag_target as unsafe *Decl) as *Decl)
    }

    if isa<Declarations::UnionDecl>(d) {
        return unsafe ((cast<Declarations::UnionDecl>(d)->ffi_tag_target as unsafe *Decl) as *Decl)
    }

    return &null
}

pub fn decl_set_ffi_tag_target(d: *Decl?, t: *Decl) {
    if d == &null {
        return
    }

    var unsafe *v = unsafe (t as unsafe *void)
    if isa<Declarations::ClassDecl>(d) {
        cast<Declarations::ClassDecl>(d)->ffi_tag_target = v
        return
    }

    if isa<Declarations::StructDecl>(d) {
        cast<Declarations::StructDecl>(d)->ffi_tag_target = v
        return
    }

    if isa<Declarations::UnionDecl>(d) {
        cast<Declarations::UnionDecl>(d)->ffi_tag_target = v
        return
    }
}

/// # C/C++ name hiding
///
/// C and C++ keep tags (struct/class/union/enum names) apart from ordinary
/// names (variables, functions, typedefs, enumerators): `struct timezone`
/// and `extern long timezone` coexist, and the ORDINARY name is what a plain
/// `timezone` means ([basic.scope.hiding], [class.name]). Kairo has one
/// namespace per scope, so every place that sees both under one key applies
/// that rule, and only between IMPORTED decls: a Kairo decl never hides
/// or is hidden this way.

/// `d` sits in an imported decl's scope: an enumerator of an imported enum,
/// a field of an imported record. Neither kind carries FFILinkage, so its
/// owner says where it came from.
pub fn decl_owner_is_imported(d: *Decl?) -> bool {
    if d == &null || d->semantic_dc == &null {
        return false
    }

    var *dc? = d->semantic_dc
    return decl_is_imported(unwrap!(dc)->owner_decl())
}

/// Named by a header: an imported decl, or a field of an imported record.
/// Its name was interned in the table of the file its range lies in
/// (DeclImport::_tok), which a codegen read must pick before the index.
pub fn decl_named_by_header(d: *Decl?) -> bool {
    return decl_is_imported(d)
        || (isa_and_present<Declarations::FieldDecl>(d) && decl_owner_is_imported(d))
}

/// Imported from a header: the FFILinkage kinds, plus an enumerator of an
/// imported enum (EnumVariantDecl carries no mixin of its own).
pub fn decl_is_ffi(d: *Decl?) -> bool {
    if d == &null {
        return false
    }

    if isa<Declarations::EnumVariantDecl>(d) {
        return decl_owner_is_imported(d)
    }

    return decl_is_imported(d)
}

/// An imported C/C++ tag: clang's IDNS_Tag.
pub fn decl_is_ffi_tag(d: *Decl?) -> bool {
    if !decl_is_imported(d) {
        return false
    }

    return isa_and_present<Declarations::StructDecl>(d)
        || isa_and_present<Declarations::ClassDecl>(d)
        || isa_and_present<Declarations::UnionDecl>(d)
        || isa_and_present<Declarations::EnumDecl>(d)
}

/// An imported typedef that names exactly `tag`: `typedef struct X X`
/// is one entity under one name, not a typedef hiding its own tag.
pub fn decl_is_ffi_typedef_of(d: *Decl?, tag: *Decl?) -> bool {
    if d == &null || tag == &null {
        return false
    }

    if !isa<Declarations::TypeAliasDecl>(d) || !decl_is_imported(d) {
        return false
    }

    var *t? = cast<Declarations::TypeAliasDecl>(d)->aliased
    if t == &null || !isa<RecordType>(t) {
        return false
    }

    return cast<RecordType>(t)->decl == tag
}

/// An imported decl in the ORDINARY namespace that hides `tag`: anything
/// imported that is not itself a tag and not a typedef of that very tag.
pub fn decl_ffi_hides_tag(d: *Decl?, tag: *Decl) -> bool {
    if !decl_is_ffi(d) || decl_is_ffi_tag(d) {
        return false
    }

    if isa_and_present<Declarations::ModuleDecl>(d) { // a namespace is not an ordinary name.
        return false
    }

    if decl_is_ffi_typedef_of(d, tag) {
        return false
    }

    // Hiding is between declarations of ONE scope. Two headers' global
    // scopes are two Kairo tables but one C++ scope, so the scope is read
    // off the qualified C++ spelling: `::timezone` and `::timezone` share
    // one, `::tz` and an inline namespace's `::a::tz` do not. C++ calls
    // that pair ambiguous, and so do we.
    var ds = decl_cxx_spelling(d)
    var ts = decl_cxx_spelling(tag)
    if ds.size() > 0 && ts.size() > 0 && ds != ts {
        return false
    }

    return true
}

/// Apply C++'s tag hiding to a candidate set, in place, keeping order:
/// a `typedef struct X X` collapses into its tag, and an imported tag
/// beside an imported ordinary name drops out. Returns true when anything
/// was removed. Kairo decls are never touched.
pub fn ffi_hide_tags(cands: *[*Decl]) -> bool {
    var n = cands->size()
    if n < 2 {
        return false
    }

    // Every drop needs an imported TAG on one side of the pair (the dropped
    // one, or the one it is a typedef of), so classify once and pair only
    // against tags. A `cxx::std::` step has hundreds of candidates (libc++
    // reopens std per header) and no tag: the all-pairs scan was the top of
    // the serial Sema profile. Same keep set, same order.
    var tags:   [usize]
    var is_tag: [u8]
    for var i: usize = 0; i < n; ++i {
        var t = decl_is_ffi_tag((*cands)[i])
        is_tag.push(t as u8)
        if t {
            tags.push(i)
        }
    }

    if tags.size() == 0 {
        return false
    }

    var keep: [*Decl]
    for var i: usize = 0; i < n; ++i {
        var *d   = (*cands)[i]
        var drop = false
        if is_tag[i] != 0 {
            for var j: usize = 0; j < n && !drop; ++j {
                if i == j {
                    continue
                }

                var *o = (*cands)[j]
                if o == d {
                    continue
                }

                if decl_ffi_hides_tag(o, d) {
                    drop = true
                } else if is_tag[j] != 0 && decl_is_ffi_typedef_of(d, o) {
                    drop = true
                }
            }
        } else {
            for var k: usize = 0; k < tags.size() && !drop; ++k {
                var j = tags[k]
                if i == j {
                    continue
                }

                var *o = (*cands)[j]
                if o == d {
                    continue
                }

                if decl_is_ffi_typedef_of(d, o) {
                    drop = true
                }
            }
        }

        if !drop {
            keep.push(d)
        }
    }

    if keep.size() == n {
        return false
    }

    *cands = keep
    return true
}

/// The clang builtin a decl stands for, or 0.
pub fn decl_builtin_id(d: *Decl?) -> u32 {
    if d == &null || !isa<Declarations::FunctionDecl>(d) {
        return 0
    }

    return cast<Declarations::FunctionDecl>(d)->ffi_builtin_id
}

pub fn decl_set_imported(d:         *Decl?,
                         cd:        unsafe *void,
                         const usr: string,
                         const sp:  string,
                         hs:        unsafe *void,
                         fid:       u32) {
    if d == &null {
        return
    }

    if isa<Declarations::ClassDecl>(d) {
        cast<Declarations::ClassDecl>(d)->set_imported(cd, usr, sp, hs, fid)
        return
    }

    if isa<Declarations::StructDecl>(d) {
        cast<Declarations::StructDecl>(d)->set_imported(cd, usr, sp, hs, fid)
        return
    }

    if isa<Declarations::UnionDecl>(d) {
        cast<Declarations::UnionDecl>(d)->set_imported(cd, usr, sp, hs, fid)
        return
    }

    if isa<Declarations::InterfaceDecl>(d) {
        cast<Declarations::InterfaceDecl>(d)->set_imported(cd, usr, sp, hs, fid)
        return
    }

    if isa<Declarations::EnumDecl>(d) {
        cast<Declarations::EnumDecl>(d)->set_imported(cd, usr, sp, hs, fid)
        return
    }

    if isa<Declarations::TypeAliasDecl>(d) {
        cast<Declarations::TypeAliasDecl>(d)->set_imported(cd, usr, sp, hs, fid)
        return
    }

    if isa<Declarations::FunctionDecl>(d) {
        cast<Declarations::FunctionDecl>(d)->set_imported(cd, usr, sp, hs, fid)
        return
    }

    if isa<Declarations::VariableDecl>(d) {
        cast<Declarations::VariableDecl>(d)->set_imported(cd, usr, sp, hs, fid)
        return
    }
}

/// # Names and bases

/// The name token of a named decl. `Token{}` (kind TkUnknown) for the
/// unnamed kinds; callers test the kind, never the imm.
pub fn decl_name_tok(d: *Decl?) -> Token {
    if d == &null {
        return Token()
    }

    if isa<Declarations::ClassDecl>(d) {
        return cast<Declarations::ClassDecl>(d)->name
    }

    if isa<Declarations::StructDecl>(d) {
        return cast<Declarations::StructDecl>(d)->name
    }

    if isa<Declarations::UnionDecl>(d) {
        return cast<Declarations::UnionDecl>(d)->name
    }

    if isa<Declarations::InterfaceDecl>(d) {
        return cast<Declarations::InterfaceDecl>(d)->name
    }

    if isa<Declarations::EnumDecl>(d) {
        return cast<Declarations::EnumDecl>(d)->name
    }

    if isa<Declarations::TypeAliasDecl>(d) {
        return cast<Declarations::TypeAliasDecl>(d)->name
    }

    if isa<Declarations::ModuleDecl>(d) {
        return cast<Declarations::ModuleDecl>(d)->name
    }

    if isa<Declarations::FunctionDecl>(d) {
        return cast<Declarations::FunctionDecl>(d)->name
    }

    if isa<Declarations::ParamDecl>(d) {
        return cast<Declarations::ParamDecl>(d)->name
    }

    if isa<Declarations::VariableDecl>(d) {
        return cast<Declarations::VariableDecl>(d)->name
    }

    if isa<Declarations::FieldDecl>(d) {
        return cast<Declarations::FieldDecl>(d)->name
    }

    if isa<Declarations::EnumVariantDecl>(d) {
        return cast<Declarations::EnumVariantDecl>(d)->name
    }

    if isa<Declarations::GenericParamDecl>(d) {
        return cast<Declarations::GenericParamDecl>(d)->name
    }

    return Token()
}

/// The ASTContext `d`'s names live in, or null when no scope of `d`
/// reaches a file. Names are interned per file, so a decl reached through
/// an import is spelled with this context, never the importing file's.
pub fn decl_ctx(d: *Decl?) -> *ASTContext? {
    if d == &null {
        return &null
    }

    var *dc? = dc_of(d)
    if dc == &null {
        if d->semantic_dc != &null {
            dc = d->semantic_dc
        } else if d->lexical_dc != &null {
            dc = d->lexical_dc
        }
    }

    var *tu? = tu_of(dc)
    if tu == &null {
        return &null
    }

    return tu->ctx
}

/// The spelling of `d`'s name, read in the file that declares `d`
/// (decl_ctx), or in `fallback` when no scope of `d` reaches a file.
/// An operator is "op " and its symbol. "<null>" for a null decl; "<decl>"
/// for an unnamed kind and when there is no context to spell with.
pub fn decl_name(d: *Decl?, fallback: *ASTContext? = null) -> string {
    if d == &null {
        return "<null>"
    }

    // An operator has no name token to spell.
    if isa<Declarations::FunctionDecl>(d) && cast<Declarations::FunctionDecl>(d)->is_operator {
        return "op " + OperatorFacts::symbol(
            cast<Declarations::FunctionDecl>(d),
        )
    }

    var t = decl_name_tok(d)
    if t.kind == TokenKind::TkUnknown {
        return "<decl>"
    }

    var *ctx? = decl_ctx(d)
    if ctx == &null {
        ctx = fallback
    }

    if ctx == &null {
        return "<decl>"
    }

    return ctx->get_spelling(t)
}

/// The identifier imm of `d`'s name in `ctx`, or in the file that
/// declares `d` when `ctx` is null. u32::MAX for a null decl, an
/// operator, an unnamed kind, and a name `ctx` never interned. An imm
/// compares only against imms of the same context.
pub fn decl_name_imm(d: *Decl?, ctx: *ASTContext? = null) -> u32 {
    if d == &null {
        return u32::MAX
    }

    if isa<Declarations::FunctionDecl>(d) && cast<Declarations::FunctionDecl>(d)->is_operator {
        return u32::MAX
    }

    var t = decl_name_tok(d)
    if t.kind == TokenKind::TkUnknown {
        return u32::MAX
    }

    var *c? = ctx
    if c == &null {
        c = decl_ctx(d)
    }

    if c == &null {
        return u32::MAX
    }

    return c->get_ident_imm(t)
}

/// # Scopes and entities

/// The TranslationUnit scope `dc` is in, or null.
pub fn tu_of(dc: *DeclContext?) -> *TranslationUnit? {
    var *c? = dc
    while c != &null {
        if c->dc_kind == DeclContextKind::TranslationUnit {
            return unsafe (((c as unsafe *DeclContext) as unsafe *TranslationUnit) as *TranslationUnit)
        }

        c = c->dc_parent
    }

    return &null
}

/// The scope `d` opens for the declarations written in it: a class,
/// struct, union, enum, interface, module or extension. Null for every
/// other kind, a function included: its DeclContext holds parameters and
/// locals, which no name lookup from outside reaches.
pub fn dc_of(d: *Decl?) -> *DeclContext? {
    if d == &null {
        return &null
    }

    if isa<Declarations::ClassDecl>(d) {
        return (cast<Declarations::ClassDecl>(d))
    }

    if isa<Declarations::StructDecl>(d) {
        return (cast<Declarations::StructDecl>(d))
    }

    if isa<Declarations::EnumDecl>(d) {
        return (cast<Declarations::EnumDecl>(d))
    }

    if isa<Declarations::UnionDecl>(d) {
        return (cast<Declarations::UnionDecl>(d))
    }

    if isa<Declarations::InterfaceDecl>(d) {
        return (cast<Declarations::InterfaceDecl>(d))
    }

    if isa<Declarations::ModuleDecl>(d) {
        return (cast<Declarations::ModuleDecl>(d))
    }

    if isa<Declarations::ExtensionDecl>(d) {
        return (cast<Declarations::ExtensionDecl>(d))
    }

    return &null
}

/// The canonical link of `d`'s redeclaration chain, or null when `d` is
/// not a redeclarable kind. A function's chain is linked after its
/// signature is typed; before that each function is its own canonical.
pub fn chain_canonical(d: *Decl?) -> *Decl? {
    if d == &null {
        return &null
    }

    if isa<Declarations::ClassDecl>(d) {
        return (unsafe (cast<Declarations::ClassDecl>(
            d,
        )->canonical_decl() as *Declarations::ClassDecl))
    }

    if isa<Declarations::StructDecl>(d) {
        return (unsafe (cast<Declarations::StructDecl>(
            d,
        )->canonical_decl() as *Declarations::StructDecl))
    }

    if isa<Declarations::UnionDecl>(d) {
        return (unsafe (cast<Declarations::UnionDecl>(
            d,
        )->canonical_decl() as *Declarations::UnionDecl))
    }

    if isa<Declarations::InterfaceDecl>(d) {
        return (unsafe (cast<Declarations::InterfaceDecl>(
            d,
        )->canonical_decl() as *Declarations::InterfaceDecl))
    }

    if isa<Declarations::EnumDecl>(d) {
        return (unsafe (cast<Declarations::EnumDecl>(
            d,
        )->canonical_decl() as *Declarations::EnumDecl))
    }

    if isa<Declarations::ModuleDecl>(d) {
        return (unsafe (cast<Declarations::ModuleDecl>(
            d,
        )->canonical_decl() as *Declarations::ModuleDecl))
    }

    if isa<Declarations::FunctionDecl>(d) {
        return (unsafe (cast<Declarations::FunctionDecl>(
            d,
        )->canonical_decl() as *Declarations::FunctionDecl))
    }

    return &null
}

/// The one decl that stands for the entity `d` declares: the header's tag
/// for an `ffi` forward declaration of it, else the canonical link of
/// `d`'s redeclaration chain, else `d` itself. Every type and binding is
/// keyed on it.
pub fn representative(d: *Decl?) -> *Decl? {
    var *ft? = decl_ffi_tag_target(d)
    if ft != &null {
        return ft
    }

    var *c? = chain_canonical(d)
    if c == &null {
        return d
    }

    return c
}

/// The declaration of `f` whose parameters' runtime extents count: the
/// definition, or the first declaration of a function this build does not
/// define. Another one may write a parameter's extent differently.
pub fn extents_decl(f: *Declarations::FunctionDecl) -> *Declarations::FunctionDecl {
    var *r? = dyn_cast_if_present<Declarations::FunctionDecl>(representative(f))
    return if (r == &null || r->is_imported()) => (f) else => unwrap!(r)
}

/// `t` is lang item `k`'s record: its canonical record's decl and `k`'s
/// are one entity. False when `k` is unbound (`--no-builtins`).
pub fn is_lang_record(wk: *WellKnownDecls?, t: *Type?, k: WellKnownType) -> bool {
    var *ct? = canon_unqual(t)
    if wk == &null || !isa_and_present<RecordType>(ct) {
        return false
    }

    var *want? = wk->get(k)
    return want != &null
        && representative(cast<RecordType>(unwrap!(ct))->decl) == representative(want)
}

/// An operator `from` (`op ==` or `op <=>`) whose result is `t` derives the
/// comparisons only when `t` is what the derived form reads: `!=` negates
/// an `op ==`'s bool, `<` `<=` `>` `>=` (and `==` / `!=` without an
/// `op ==`) test an `op <=>`'s Ordering against 0. Any other result
/// derives nothing, and those comparisons are missing.
pub fn derives_comparisons(wk: *WellKnownDecls?, from: TokenKind, t: *Type?) -> bool {
    if from == TokenKind::OpLessEqualGreater {
        return is_lang_record(wk, t, WellKnownType::Ordering)
    }

    var *u? = canon_unqual(t)
    return isa_and_present<BuiltinType>(u)
        && cast<BuiltinType>(unwrap!(u))->builtin == BuiltinKind::Bool
}

/// The declaration that says how visible `d`'s entity is: the link of its
/// redeclaration chain that writes a visibility keyword (`d` itself, then
/// the representative, then the others in chain order). With none written
/// it is where a keyword would go: a member function's in-class
/// declaration, else the representative. An out-of-line definition writes
/// no keyword, so a member defined out of line is as visible as its
/// in-class declaration says.
pub fn visibility_decl(d: *Decl?) -> *Decl? {
    if d == &null || d->visibility != VisibilityKind::None {
        return d
    }

    var *r? = representative(d)
    if r == &null {
        return d
    }

    if r->visibility != VisibilityKind::None {
        return r
    }

    var *f? = dyn_cast<Declarations::FunctionDecl>(r)
    if f == &null {
        return r
    }

    var        in_class: *Decl? = null
    var unsafe *head            = f->first_decl()
    var unsafe *cur             = head
    while true {
        if cur->visibility != VisibilityKind::None {
            return unsafe (cur as *Declarations::FunctionDecl)
        }

        if in_class == &null && !cur->is_out_of_line() {
            in_class = unsafe (cur as *Declarations::FunctionDecl)
        }

        cur = cur->next_in_chain()
        if cur == head {
            break
        }
    }

    return if (in_class != &null) => (in_class) else => r
}

/// Calls `visit` on each declaration `d` stands for, in source order:
/// `d` itself, or, for a wrapper that opens no scope of its own, what it
/// holds: a visibility group's members, an `eval` block's body, an `ffi`
/// block's body, through nested wrappers. A module is a scope, not a
/// wrapper: it is visited as one decl (scope_decls flattens it).
pub fn for_each_unwrapped_decl(d: *Decl?, visit: fn(*Decl)) {
    if d == &null {
        return
    }

    if isa<Declarations::VisibilityGroupDecl>(d) {
        var *g = cast<Declarations::VisibilityGroupDecl>(d)
        for var i: usize = 0; i < g->members.size(); i++ {
            for_each_unwrapped_decl(*g->members.get(i), visit)
        }

        return
    }

    if isa<Declarations::EvalBlockDecl>(d) {
        var *b = cast<Declarations::EvalBlockDecl>(d)
        for var i: usize = 0; i < b->body.size(); i++ {
            for_each_unwrapped_decl(*b->body.get(i), visit)
        }

        return
    }

    if isa<Declarations::FFIBlockDecl>(d) {
        var *b = cast<Declarations::FFIBlockDecl>(d)
        for var i: usize = 0; i < b->body.size(); i++ {
            for_each_unwrapped_decl(*b->body.get(i), visit)
        }

        return
    }

    visit(d)
}

/// # Records

/// The fields of a class, struct or union; empty for every other kind.
pub fn decl_fields(d: *Decl?) -> FrozenList<*Declarations::FieldDecl> {
    if d == &null {
        return create_empty_frozen_list<*Declarations::FieldDecl>()
    }

    if isa<Declarations::ClassDecl>(d) {
        return cast<Declarations::ClassDecl>(d)->fields
    }

    if isa<Declarations::StructDecl>(d) {
        return cast<Declarations::StructDecl>(d)->fields
    }

    if isa<Declarations::UnionDecl>(d) {
        return cast<Declarations::UnionDecl>(d)->fields
    }

    return create_empty_frozen_list<*Declarations::FieldDecl>()
}

/// `names` gets the index of each of `fields` by its name, read in `ctx`; of
/// two fields of one name, the first.
pub fn fields_by_name(fields: FrozenList<*Declarations::FieldDecl>,
                      ctx:    *ASTContext,
                      names:  *llvm::StringMap<u64>) {
    for var i: usize = 0; i < fields.size(); ++i {
        var *f = fields[i]
        if !is_null_addr(f) {
            names->try_emplace(
                kairo::sref(ctx->get_spelling(f->name)),
                i as u64,
            )
        }
    }
}

/// decl_fields in the order the record stores them: what C++ sees, in the
/// class body, a braced initializer and the order members are built and
/// destroyed in. Declaration order unless EnumLayoutQuery::field_plan
/// reordered the record. Only an emitter of storage, or a reader of the
/// order C++ runs a record's parts in, asks for this; everything a program
/// can observe reads decl_fields.
pub fn decl_stored_fields(d: *Decl?) -> FrozenList<*Declarations::FieldDecl> {
    if isa_and_present<Declarations::ClassDecl>(d) {
        var *c = cast<Declarations::ClassDecl>(unwrap!(d))
        if c->stored.size() > 0 {
            return c->stored
        }
    }

    if isa_and_present<Declarations::StructDecl>(d) {
        var *s = cast<Declarations::StructDecl>(unwrap!(d))
        if s->stored.size() > 0 {
            return s->stored
        }
    }

    return decl_fields(d)
}

/// A variant's payload fields in the order its payload struct stores them
/// (EnumVariantDecl::stored); declaration order unless EnumLayoutLowering
/// reordered them.
pub fn variant_stored_payload(v: *Declarations::EnumVariantDecl) -> FrozenList<*Declarations::FieldDecl> {
    if v->stored.size() > 0 {
        return v->stored
    }

    return v->payload
}

/// The clang layout facts of a class, struct or union (ForeignLayout;
/// `known` is false on one not imported or not complete), or null for
/// every other kind.
pub fn decl_layout(d: *Decl?) -> *ForeignLayout? {
    if isa_and_present<Declarations::ClassDecl>(d) {
        return &cast<Declarations::ClassDecl>(unwrap!(d))->layout
    }

    if isa_and_present<Declarations::StructDecl>(d) {
        return &cast<Declarations::StructDecl>(unwrap!(d))->layout
    }

    if isa_and_present<Declarations::UnionDecl>(d) {
        return &cast<Declarations::UnionDecl>(unwrap!(d))->layout
    }

    return &null
}

/// Copying or destroying a value of record `d` runs code: clang's answer
/// for an imported one, ClassLifecycle's (StructDecl::own_copy) for any
/// other. False for a union and a plain enum, whose values are bytes.
pub fn record_own_copy(d: *Decl?) -> bool {
    var *l? = decl_layout(d)
    if l != &null && l->known {
        return !l->trivially_copyable || !l->trivial_dtor
    }

    var *cd? = dyn_cast_if_present<Declarations::ClassDecl>(d)
    if cd != &null {
        return cd->own_copy
    }

    var *sd? = dyn_cast_if_present<Declarations::StructDecl>(d)
    return sd != &null && sd->own_copy
}

/// True when `f`, a field with no initializer, gets a `{}` default member
/// initializer: a number, a pointer, a plain enum, a union, a type
/// parameter, an array of those, and, in a record with a user-provided
/// constructor (record_has_user_ctor), an imported C or C++ record that
/// `T t = {};` builds or a Kairo record value-initialization zeroes more
/// of than default-initialization does (_value_init_zeroes_more).
/// variables.mdx: a binding of a type with a default and no initializer is
/// zero-initialized, and C++ default-initialization leaves a scalar member
/// indeterminate in every constructor that does not name it, a user one
/// with an empty body included. On the class, not in each constructor, so
/// a split one's untouched fields read 0 as well. A mem-initializer (a
/// split constructor's) replaces it.
/// The record fields get it only in a record with a user-provided
/// constructor: a default member initializer makes the implicit default
/// constructor non-trivial, so a record with none would stop being POD
/// for layout (a derived class reuses its tail padding, `@packed` stops
/// packing it). It needs none: every way to build it value-initializes it
/// (`T x{}`, `T()`, braces, an element of an array or of another such
/// record), which zeroes such a field already.
/// `{}` on an imported class with a default constructor value-initializes
/// it: fields zeroed when that constructor is not user-provided, only that
/// constructor run when it is. On an aggregate it is aggregate
/// initialization, which copy-list-initializes every member from `{}`, and
/// on an array every element: a member whose chosen default constructor is
/// explicit makes that ill-formed though `T t;` is fine, so the record's
/// own `T t = {};` (ForeignLayout::empty_list_init) decides, and the field
/// of such a record gets `= T()` instead (field_list_init_refused).
/// Left alone: a const field (every constructor builds it; CtorInitCheck),
/// any other Kairo class or struct (its own constructor builds it, and one
/// with no default would make `{}` ill-formed though every constructor
/// builds it), an imported record with no default or no known layout (same
/// reason), one with no `T t = {};` (above), an enum with payloads
/// (likewise), anything else not listed, and a union's members (C++ allows
/// at most one initializer there). The interface emitter writes the `{}`;
/// EnumLayout's twin records must agree with it.
pub fn field_zero_by_default(f: *Declarations::FieldDecl) -> bool {
    if !_field_takes_default(f) {
        return false
    }

    var *c? = _element_canon(f->type_, false)
    if c == &null {
        return false
    }

    match c->kind {
        case TypeKind::BuiltinType {
            return true
        } case TypeKind::PointerType {
            return true
        } case TypeKind::FunctionPointerType {
            return true
        }

        // As `T v;` already did, `T v{}` asks the instance for a
        // default; a class template instantiates it only for a
        // constructor that leaves `v` to it.
        case TypeKind::GenericParamType {
            return true
        } case TypeKind::SubstGenericParamType {
            return true
        } case TypeKind::AssocType {
            return true
        } case TypeKind::RecordType {
            0
        } default {
            return false
        }
    }

    var *rd? = _named_record(c)
    if rd == &null {
        return false
    }

    // A union's members are trivial (unions.mdx), and its first is
    // zeroed by its own `{}` (_record_def).
    if isa<Declarations::UnionDecl>(rd) {
        return true
    }

    if isa<Declarations::EnumDecl>(rd) {
        return !cast<Declarations::EnumDecl>(rd)->is_adt
    }

    if !record_has_user_ctor(_record_of(decl_type_owner(f))) {
        return false
    }

    return _imported_zero_default(c) || _value_init_zeroes_more(rd)
}

/// The record `rd` declares a constructor with a body: the emitted class
/// has a user-provided constructor, so it is not POD for layout, and a
/// field that constructor leaves out is default-initialized. `= default`
/// and `= delete` are not user-provided. An instance answers for its
/// pattern.
pub fn record_has_user_ctor(rd: *Decl?) -> bool {
    var *r? = _record_of(rd)
    var ms  = decl_methods(r)
    for var i: usize = 0; i < ms.size(); ++i {
        var *m = ms[i]
        if is_null_addr(m) || m->adt_role != Declarations::AdtRole::None || !decl_is_ctor_of(m, r) {
            continue
        }

        if m->body_kind == Declarations::FnBodyKind::Block
            || m->body_kind == Declarations::FnBodyKind::Expr {
            return true
        }
    }

    return false
}

/// The record type `c` is an imported record that `T t = {};` builds
/// (ForeignLayout::empty_list_init), with a known layout and a default.
fn _imported_zero_default(c: *Type?) -> bool {
    var *xl? = _imported_layout(c)
    return xl != &null && xl->known && !xl->no_default_ctor && xl->empty_list_init
}

/// `rd` is a Kairo class or struct that `{}` builds by its implicit or a
/// defaulted constructor (_braces_build), in which default-initialization
/// leaves something indeterminate that value-initialization zeroes: a
/// field of an imported record field_zero_by_default leaves alone there
/// (_imported_zero_default), of such a Kairo record, or such a base. A
/// field of it in a record with a user-provided constructor needs `{}`.
fn _value_init_zeroes_more(rd: *Decl?) -> bool {
    var *r? = _record_of(rd)
    if !_braces_build(r) {
        return false
    }

    var bs = decl_bases(r)
    for var i: usize = 0; i < bs.size(); ++i {
        if _value_init_zeroes_more(
            _named_record(_element_canon(bs[i].base, false)),
        ) {
            return true
        }
    }

    var fs = decl_fields(r)
    for var i: usize = 0; i < fs.size(); ++i {
        var *f = fs[i]
        if is_null_addr(f) || f->is_static() || !_field_takes_default(f) {
            continue
        }

        var *c? = _element_canon(f->type_, false)
        if _imported_zero_default(c) || _value_init_zeroes_more(_named_record(c)) {
            return true
        }
    }

    return false
}

/// `rd` is a Kairo class or struct that `{}` builds: it declares no
/// constructor but a defaulted nullary one (variables.mdx: any other one,
/// a transfer one included, leaves it no implicit default), no const field
/// without an initializer (it would delete the default), and every base is
/// one too.
fn _braces_build(rd: *Decl?) -> bool {
    if rd == &null || decl_is_imported(rd) || record_keeps_unset(rd) {
        return false
    }

    if !isa<Declarations::ClassDecl>(rd) && !isa<Declarations::StructDecl>(rd) {
        return false
    }

    var ms = decl_methods(rd)
    for var i: usize = 0; i < ms.size(); ++i {
        var *m = ms[i]
        if is_null_addr(m)
            || m->adt_role != Declarations::AdtRole::None
            || !decl_is_ctor_of(m, rd) {
            continue
        }

        if m->body_kind != Declarations::FnBodyKind::Default
            || m->transfer != Declarations::TransferKind::NotTransfer {
            return false
        }

        for var j: usize = 0; j < m->params.size(); ++j {
            if !m->params[j]->is_self {
                return false
            }
        }
    }

    var fs = decl_fields(rd)
    for var i: usize = 0; i < fs.size(); ++i {
        var *f = fs[i]
        if !is_null_addr(f) && !f->is_static() && f->is_const() && f->init == &null {
            return false
        }
    }

    var bs = decl_bases(rd)
    for var i: usize = 0; i < bs.size(); ++i {
        if !_braces_build(_named_record(_element_canon(bs[i].base, false))) {
            return false
        }
    }

    return true
}

/// `t` has no value to assume: `bool`, a mask (each lane is true or false),
/// a safe pointer `*T` (never null) or a closed enum whose zero is no
/// variant's (enum_without_zero). Nothing builds one from nothing, so
/// a field of it with no initializer in a record that declares no
/// constructor stays unset until a local holding the record sets it.
pub fn no_value_to_assume(t: *Type?) -> bool {
    var *c? = if (t != &null && unwrap!(t)->canonical != &null) => (unwrap!(t)->canonical) else => t
    c = canon_unqual(c)
    var *b? = dyn_cast_if_present<BuiltinType>(c)
    if b != &null {
        return b->builtin == BuiltinKind::Bool
    }

    var *lv? = dyn_cast_if_present<LaneVectorType>(c)
    if lv != &null {
        return lv->is_mask
    }

    if enum_without_zero(c) != &null {
        return true
    }

    var *pt? = dyn_cast_if_present<PointerType>(c)
    return pt != &null && !pt->is_unsafe_ptr
}

/// The plain enum `t` names when zero is no value of it: closed, defined,
/// and with no variant of value 0 (`enum E { A = 1, B = 2 }`). Null for
/// every other type, and for an enum whose variants have no value: one that
/// failed said so, and expression typing has not reached the others, so an
/// answer that counts is asked for after it.
pub fn enum_without_zero(t: *Type?) -> *Declarations::EnumDecl? {
    var *en? = dyn_cast_if_present<Declarations::EnumDecl>(
        _named_record(canon_unqual(t)),
    )

    if en == &null || en->is_adt || en->is_open {
        return &null
    }

    var unsafe *def = en->definition()
    if def == &null || def->is_poisoned() {
        return &null
    }

    for var i: usize = 0; i < def->variants.size(); ++i {
        var *v = def->variants[i]
        if is_null_addr(v) || !v->value.ok || v->value.mag == 0 {
            return &null
        }
    }

    return en
}

/// `rd` is a Kairo class or struct that declares no constructor and whose
/// implicit default construction leaves a part unset: a field
/// field_stays_unset holds for, or a base that is such a record. Its
/// backend form has no default constructor, so C++ cannot build one with
/// a safe pointer null; Kairo code builds it through the reserved
/// constructor (InterfaceEmitter::_unset_ctors). A pattern answers for its
/// instances, which see only the fields no argument decides: a field
/// whose type is a generic parameter is not one.
pub fn record_keeps_unset(rd: *Decl?) -> bool {
    return _keeps_unset(rd, 0)
}

/// Field `f` stays unset when its record is built from nothing: an
/// instance field with no initializer, not const, whose type through
/// arrays has no value to assume or is a record record_keeps_unset holds
/// for.
pub fn field_stays_unset(f: *Declarations::FieldDecl?) -> bool {
    return f != &null && _stays_unset_field(unwrap!(f), 0)
}

/// `t`, through arrays, is a record Kairo code builds from nothing with a
/// part it spells out: one record_keeps_unset holds for (its reserved
/// constructor), or an instance with a field instance_unset_arg names
/// (Speller::value_init).
pub fn type_keeps_unset(t: *Type?) -> bool {
    return _type_keeps_unset(t, 0)
}

/// The argument of record instance `of` that field `f` of its pattern
/// reads as, when that argument is a type type_keeps_unset holds for:
/// `Box<R>`'s `var v: T` gives R. The pattern answers record_keeps_unset
/// from its own fields, so only the instance knows; Kairo code then builds
/// the field from that argument's own unset build. Null for a field with
/// an initializer, one whose type is no generic parameter of the pattern
/// (`[T; 2]`, `Box<T>`) or a pack's, and a record a constructor builds.
pub fn instance_unset_arg(of: *Type?, f: *Declarations::FieldDecl?) -> *Type? {
    return _instance_unset_arg(of, f, 0)
}

fn _type_keeps_unset(t: *Type?, depth: u32) -> bool {
    if depth > 16 {
        return false
    }

    var *c? = _element_canon(t, false)
    if _keeps_unset(_named_record(c), depth) {
        return true
    }

    var *rt? = dyn_cast_if_present<RecordType>(c)
    if rt == &null || rt->args.size() == 0 {
        return false
    }

    var fs = decl_fields(_named_record(c))
    for var i: usize = 0; i < fs.size(); ++i {
        if !is_null_addr(fs[i]) && _instance_unset_arg(c, fs[i], depth) != &null {
            return true
        }
    }

    return false
}

fn _instance_unset_arg(of: *Type?, f: *Declarations::FieldDecl?, depth: u32) -> *Type? {
    var *rt? = dyn_cast_if_present<RecordType>(canon_unqual(of))
    if rt == &null || f == &null || depth > 16 {
        return &null
    }

    var *rd? = _named_record(rt)
    if !_ctorless_kairo_record(rd)
        || f->is_static()
        || f->is_anonymous_union
        || !_field_takes_default(unwrap!(f)) {
        return &null
    }

    var *ft? = if (unwrap!(f->type_)->canonical != &null) => (unwrap!(f->type_)->canonical) else => f->type_
    var *g? = dyn_cast_if_present<GenericParamType>(canon_unqual(ft))
    if g == &null || g->is_pack || _record_of(g->owner) != rd {
        return &null
    }

    // args are flat with packs: an index past a pack is no argument's
    var gps = decl_generic_params(rd)
    var idx = g->param_index as usize
    if idx >= gps.size() || idx >= rt->args.size() {
        return &null
    }

    for var k: usize = 0; k <= idx; ++k {
        if is_null_addr(gps[k]) || gps[k]->is_pack {
            return &null
        }
    }

    var *a = rt->args[idx]
    return if (_type_keeps_unset(a, depth + 1)) => (a) else => &null
}

/// `rd` is a Kairo class or struct its implicit default constructor
/// builds: written by the user, no enum payload, tuple or C layout, and
/// declaring no constructor.
fn _ctorless_kairo_record(rd: *Decl?) -> bool {
    if rd == &null || decl_is_imported(rd) || rd->is_implicit {
        return false
    }

    var *sd? = dyn_cast<Declarations::StructDecl>(rd)
    if sd != &null
        && (sd->is_adt_payload
            || sd->is_null_type
            || sd->tuple_arity > 0
            || sd->has_ffi_linkage()) {
        return false
    }

    if sd == &null && !isa<Declarations::ClassDecl>(rd) {
        return false
    }

    return !record_declares_ctor(rd)
}

/// The class or struct `rd` declares a constructor of any kind, a transfer
/// or a deleted one included; an enum's own are none.
pub fn record_declares_ctor(rd: *Decl?) -> bool {
    var ms = decl_methods(rd)
    for var i: usize = 0; i < ms.size(); ++i {
        var *m = ms[i]
        if !is_null_addr(m)
            && m->adt_role == Declarations::AdtRole::None
            && decl_is_ctor_of(m, rd) {
            return true
        }
    }

    return false
}

/// `depth` bounds the walk: a by-value cycle is TypeCycleCheck's error,
/// which may not have poisoned it yet.
fn _keeps_unset(rd0: *Decl?, depth: u32) -> bool {
    var *rd? = _record_of(rd0)
    if depth > 16 || !_ctorless_kairo_record(rd) {
        return false
    }

    var fs = decl_fields(rd)
    for var i: usize = 0; i < fs.size(); ++i {
        var *f = fs[i]
        if !is_null_addr(f) && _stays_unset_field(f, depth) {
            return true
        }
    }

    var bs = decl_bases(rd)
    for var i: usize = 0; i < bs.size(); ++i {
        if _type_keeps_unset(bs[i].base, depth + 1) {
            return true
        }
    }

    return false
}

fn _stays_unset_field(f: *Declarations::FieldDecl, depth: u32) -> bool {
    if f->is_static() || f->is_anonymous_union || !_field_takes_default(f) {
        return false
    }

    var *c? = _element_canon(f->type_, false)
    return no_value_to_assume(c) || _type_keeps_unset(c, depth + 1)
}

/// `d`'s pattern for an instance, as representative() gives it.
fn _record_of(d: *Decl?) -> *Decl? {
    var *rd? = d
    if rd != &null && decl_is_instance(rd) {
        rd = decl_pattern(rd)
    }

    return representative(rd)
}

/// `t` is an imported C++ record with a default whose `T t = {};` clang
/// refuses (ForeignLayout::empty_list_init), or an array of one: an
/// aggregate with a member whose chosen default constructor is explicit.
/// `T t;` builds it, `{}` does not, so a binding of it is value-initialized
/// as `T()` (members zeroed, then their own constructors run), an array of
/// it element by element (Speller::value_init), hence only an array whose
/// every extent is a number. A field gets the same (InterfaceEmitter's
/// records) as a local does (EmitIR::_var_init).
pub fn list_init_refused(t: *Type?) -> bool {
    var *xl? = _imported_layout(_element_canon(t, true))
    return xl != &null && xl->known && !xl->no_default_ctor && !xl->empty_list_init
}

/// The field `f`, with no initializer and not const, is value-initialized
/// by a `= T()` default member initializer (list_init_refused): what
/// InterfaceEmitter's records write and EnumLayout's twins mirror. So is
/// one whose type keeps a part unset (type_keeps_unset), which has no
/// default constructor: a constructor that leaves it out builds it through
/// that initializer (Speller::value_init).
pub fn field_list_init_refused(f: *Declarations::FieldDecl) -> bool {
    return _field_takes_default(f) && (list_init_refused(f->type_) || type_keeps_unset(f->type_))
}

/// `f` has no initializer of its own and is not const: a constructor that
/// leaves it out gives it its type's default.
fn _field_takes_default(f: *Declarations::FieldDecl) -> bool {
    return !f->is_const() && !field_has_init(f) && f->type_ != &null
}

/// `f` has an initializer at its declaration: still in `init`, or what
/// FieldInitLowering made of it (`init_fold`, `init_thunk`), which nulls
/// `init`. Codegen runs after that lowering, so it must ask this.
pub fn field_has_init(f: *Declarations::FieldDecl) -> bool {
    return f->init != &null
        || f->init_thunk != &null
        || f->init_fold != Declarations::FieldFold::None
}

/// `f` is the method FieldInitLowering made of an instance field's
/// initializer, or of one element of it; false for a static field's, which
/// takes no `self`.
pub fn is_field_init_thunk(f: *Declarations::FunctionDecl) -> bool {
    return f->is_implicit
        && f->params.size() == 1
        && f->params[0]->is_self
        && LowerTargets::is_field_init_thunk(decl_name(f))
}

/// The Kairo enum with payloads `t` names (its pattern), else null. No
/// variant is its default, so nothing builds one from nothing, and its
/// backend form has no default constructor.
pub fn payload_enum_of(t: *Type?) -> *Declarations::EnumDecl? {
    var *u? = canon_unqual(t)
    if u == &null || !isa<RecordType>(u) {
        return &null
    }

    var *rd? = cast<RecordType>(u)->decl
    if decl_is_instance(rd) {
        rd = decl_pattern(rd)
    }

    if rd == &null || !isa<Declarations::EnumDecl>(rd) || decl_is_imported(rd) {
        return &null
    }

    var *en = cast<Declarations::EnumDecl>(rd)
    return if (en->is_adt) => (en) else => &null
}

/// The tuple record `t` is an instance of (`tuple_arity` > 0), else null.
pub fn tuple_decl_of(t: *Type?) -> *Declarations::StructDecl? {
    var *rt? = dyn_cast_if_present<RecordType>(canon_unqual(t))
    if rt == &null || rt->decl == &null {
        return &null
    }

    var *sd? = dyn_cast_if_present<Declarations::StructDecl>(
        representative(decl_pattern(representative(rt->decl))),
    )

    return if (sd != &null && sd->tuple_arity > 0) => (sd) else => &null
}

/// The plain (non-ADT) enum `t` names, Kairo's or a C/C++ one, else null.
/// `t` may be a written type: its canonical form is read.
pub fn plain_enum_of(t: *Type?) -> *Declarations::EnumDecl? {
    if t == &null {
        return &null
    }

    var *c? = canon_unqual(
        if (t->canonical != &null) => (t->canonical) else => t,
    )

    if c == &null || c->kind != TypeKind::RecordType {
        return &null
    }

    var *en? = dyn_cast_if_present<Declarations::EnumDecl>(
        cast<RecordType>(c)->decl,
    )

    return if (en != &null && !en->is_adt) => (en) else => &null
}

/// A union's first member `f` has a default `{}` always builds: a scalar,
/// a pointer, a nullable or a plain enum, not an array, a payload enum or a
/// record, whose default may not exist. That member keeps the union's
/// default (the active member of a constant-evaluated one); any other
/// first member leaves the zeroing to a trailing member (_record_def).
pub fn union_first_default(f: *Declarations::FieldDecl) -> bool {
    if f->is_const() || f->init != &null || f->type_ == &null {
        return false
    }

    return stores_default(f->type_)
}

/// A value of type `t` with no initializer starts as a stored zero, null or
/// first variant, and no code runs for it: a scalar, a pointer, a nullable
/// or a plain enum.
pub fn stores_default(t: *Type?) -> bool {
    if t == &null {
        return false
    }

    var *c? = canon_unqual(
        if (t->canonical != &null) => (t->canonical) else => t,
    )

    if c == &null {
        return false
    }

    match c->kind {
        case TypeKind::BuiltinType {
            return true
        } case TypeKind::PointerType {
            return true
        } case TypeKind::FunctionPointerType {
            return true
        } case TypeKind::NullableType {
            return true
        } case TypeKind::RecordType {
            var *en? = dyn_cast_if_present<Declarations::EnumDecl>(
                _named_record(c),
            )

            return en != &null && !en->is_adt
        } default {
            return false
        }
    }
}

/// `t`'s unqualified canonical, through every array dimension to the
/// element; null for no type, and with `concrete` for an array of no
/// extent or of a generic parameter's.
fn _element_canon(t: *Type?, concrete: bool) -> *Type? {
    if t == &null {
        return &null
    }

    var *c? = if (unwrap!(t)->canonical != &null) => (unwrap!(t)->canonical) else => t
    c = canon_unqual(c)
    while c != &null && isa<FixedArrayType>(c) {
        var *a = cast<FixedArrayType>(unwrap!(c))
        if concrete && !a->has_number() {
            return &null
        }

        c = canon_unqual(a->element)
    }

    return c
}

/// clang's layout of the imported record the record type `c` names; null
/// for a Kairo record and any other type. The layout is on the record clang
/// completed: an instance's own, a pattern has none.
fn _imported_layout(c: *Type?) -> *ForeignLayout? {
    if !decl_is_imported(_named_record(c)) {
        return &null
    }

    return decl_layout(representative(cast<RecordType>(unwrap!(c))->decl))
}

/// The declaration the record type `c` names, an instance's pattern for an
/// instance, as representative() gives it; null for any other type.
fn _named_record(c: *Type?) -> *Decl? {
    if c == &null || !isa<RecordType>(c) {
        return &null
    }

    return _record_of(cast<RecordType>(unwrap!(c))->decl)
}

/// The methods of a class, struct or union; empty for every other kind.
pub fn decl_methods(d: *Decl?) -> FrozenList<*Declarations::FunctionDecl> {
    if d == &null {
        return create_empty_frozen_list<*Declarations::FunctionDecl>()
    }

    if isa<Declarations::ClassDecl>(d) {
        return cast<Declarations::ClassDecl>(d)->methods
    }

    if isa<Declarations::StructDecl>(d) {
        return cast<Declarations::StructDecl>(d)->methods
    }

    if isa<Declarations::UnionDecl>(d) {
        return cast<Declarations::UnionDecl>(d)->methods
    }

    return create_empty_frozen_list<*Declarations::FunctionDecl>()
}

/// The scope a class, struct or union opens; null for every other kind
/// (dc_of answers for every scope-opening kind).
pub fn decl_context(d: *Decl?) -> *DeclContext? {
    if d == &null {
        return &null
    }

    if isa<Declarations::ClassDecl>(d) {
        return (cast<Declarations::ClassDecl>(d))
    }

    if isa<Declarations::StructDecl>(d) {
        return (cast<Declarations::StructDecl>(d))
    }

    if isa<Declarations::UnionDecl>(d) {
        return (cast<Declarations::UnionDecl>(d))
    }

    return &null
}

/// `f` is a constructor: a method (it takes `self`) that is not an
/// operator, declared in a type scope and named after the decl that owns
/// that scope. The two names are compared by spelling, each read in its
/// own file (decl_ctx) or in `fallback` when it reaches none, because
/// imms of different files do not compare. A transfer constructor
/// (`@copy` / `@move`) and an enum variant's constructor (`adt_role`) are
/// constructors here; a caller that excludes them tests that itself.
pub fn decl_is_ctor(f: *Declarations::FunctionDecl?, fallback: *ASTContext? = null) -> bool {
    if f == &null {
        return false
    }

    var *dc? = f->semantic_dc
    if dc == &null || !dc->is_type_scope() {
        return false
    }

    return decl_is_ctor_of(f, dc->dc_owner, fallback)
}

/// `f` would be a constructor of `owner`: a method that is not an operator,
/// named after `owner`. decl_is_ctor's test with the owner given, for a
/// method written outside the owner's body (an extension member).
pub fn decl_is_ctor_of(f:        *Declarations::FunctionDecl?,
                       owner:    *Decl?,
                       fallback: *ASTContext? = null) -> bool {
    if owner == &null {
        return false
    }

    return _ctor_named(f, decl_name_tok(owner), decl_ctx(owner), fallback)
}

/// `f` is callable with no arguments: every parameter but `self` is
/// defaulted or a pack, which takes none
pub fn decl_takes_no_args(f: *Declarations::FunctionDecl) -> bool {
    for var i: usize = 0; i < f->params.size(); ++i {
        var *p = f->params[i]
        if p->is_self || p->is_pack {
            continue
        }

        // A module lowered first has moved the default into its function
        if p->default_val == &null && p->default_thunk == &null && !p->has_default {
            return false
        }
    }

    return true
}

/// The constructor of class or struct `d` callable with no arguments: not an
/// operator, not a transfer (`@copy`/`@move` build from another value, not
/// from none)
pub fn decl_default_ctor(d: *Decl?, fallback: *ASTContext? = null) -> *Declarations::FunctionDecl? {
    var ms = decl_methods(d)
    for var i: usize = 0; i < ms.size(); ++i {
        var *m = ms[i]
        if is_null_addr(m)
            || m->adt_role != Declarations::AdtRole::None
            || m->transfer != Declarations::TransferKind::NotTransfer
            || !decl_is_ctor_of(m, d, fallback) {
            continue
        }

        if decl_takes_no_args(m) {
            return m
        }
    }

    return &null
}

/// decl_default_ctor of the record type `t` names, an instance's pattern for
/// an instance; null for any other type
pub fn type_default_ctor(t: *Type?) -> *Declarations::FunctionDecl? {
    var *c? = if (t != &null && unwrap!(t)->canonical != &null) => (unwrap!(t)->canonical) else => t
    return decl_default_ctor(_named_record(canon_unqual(c)))
}

/// `f` is an unsafe Kairo function the backend names apart
/// (LowerTargets::unsafe_overload). The backend ranks a call by its
/// parameters alone, so an unsafe function sharing a name with a safe one
/// it could rank against would take calls Sema bound across the unsafe
/// axis. Named apart: an unsafe function with a safe namesake
/// (decl_safe_namesake_of); every unsafe virtual, so a base and its
/// overrides (unsafe on both sides, EffectPropagation::overridden_at)
/// agree whatever their classes hold; and every unsafe operator, which
/// operator syntax never calls (only `unsafe x.op+(y)` does, and `unsafe
/// v[i]` for a subscript), so the backend's own operator lookup must never
/// find it. A ctor keeps the one name C++ gives it (one with a safe twin
/// takes the unsafe tag instead, FunctionDecl::unsafe_ctor_tag), an `ffi`
/// export the name it exports (a safe namesake beside one is RedeclMerge's
/// error), and so does `op as`, which C++ calls implicitly. An unsafe `op
/// finally` is refused (decl_unsafe_dtor).
pub fn decl_unsafe_named_apart(f: *Declarations::FunctionDecl?) -> bool {
    if f == &null || f->has_ffi_linkage() || !_may_name_apart(f) {
        return false
    }

    if f->is_operator {
        var k = OperatorFacts::single_kind(f)
        return k != TokenKind::KwAs && k != TokenKind::KwFinally
    }

    if f->abi == Declarations::AbiKind::Virtual
        || f->abi == Declarations::AbiKind::Override
        || f->overrides_virtual {
        return true
    }

    return decl_safe_namesake_of(f) != &null
}

/// `f` is an `op finally` declared `unsafe`. A destructor runs wherever a
/// value ends, where no call is written and so none can say `unsafe`:
/// OperatorSignatureCheck refuses it, and RedeclMerge leaves a safe and an
/// unsafe one to that error.
pub fn decl_unsafe_dtor(f: *Declarations::FunctionDecl?) -> bool {
    return f != &null
        && f->is_operator
        && f->is_unsafe()
        && OperatorFacts::single_kind(f) == TokenKind::KwFinally
}

/// The function Sema bound calls to for `f`: for the backend form of a
/// tagged unsafe constructor (FunctionDecl::unsafe_pair), the constructor as
/// declared, which lookup holds; `f` itself otherwise.
pub fn decl_as_declared(f: *Declarations::FunctionDecl) -> *Declarations::FunctionDecl {
    if !f->unsafe_ctor_tag && f->unsafe_pair != &null {
        return unwrap!(f->unsafe_pair)
    }

    return f
}

/// An unsafe Kairo function that is not a ctor.
priv fn _may_name_apart(f: *Declarations::FunctionDecl) -> bool {
    return f->is_unsafe() && !decl_is_imported(f) && !decl_is_ctor(f)
}

/// The first safe function spelled as the unsafe `f` is (for an
/// operator: the same operator, fixity included), in `f`'s scope or, for a method, in a base of its class (C++ would
/// let `f` override or hide it); null when there is none.
pub fn decl_safe_namesake_of(f: *Declarations::FunctionDecl?) -> *Declarations::FunctionDecl? {
    if f == &null || !_may_name_apart(f) {
        return &null
    }

    var *ext? = decl_extension_of(f)
    var *dc?  = f->semantic_dc
    if ext == &null {
        if dc == &null {
            return &null
        }

        for var i: usize = 0; i < dc->dc_decls.size(); ++i {
            var *g? = _safe_namesake(f, *dc->dc_decls.get(i))
            if g != &null {
                return g
            }
        }

        if !dc->is_type_scope() {
            return &null
        }
    }

    // the record's own methods (a type scope's dc_decls need not hold
    // them), then its bases', breadth first; a cycle is RedeclMerge's
    // error, the cap only keeps this from looping on one. An extension
    // member looks through its block, then the extended record.
    var todo: [*Decl]
    if ext != &null {
        for var j: usize = 0; j < ext->methods.size(); ++j {
            var *g? = _safe_namesake(f, ext->methods[j])
            if g != &null {
                return g
            }
        }

        var *sib? = _sibling_block_namesake(f, unwrap!(ext))
        if sib != &null {
            return sib
        }

        var *et? = ext->target
        if et != &null && et->canonical != &null {
            var *xt? = dyn_cast_if_present<RecordType>(
                canon_unqual(et->canonical),
            )

            if xt != &null && xt->decl != &null {
                todo.push(unwrap!(xt->decl))
            }
        }
    } else if dc != &null && dc->dc_owner != &null {
        todo.push(unwrap!(dc->dc_owner))
    }

    for var k: usize = 0; k < todo.size() && k < 256; ++k {
        var ms = decl_methods(todo[k])
        for var j: usize = 0; j < ms.size(); ++j {
            var *g? = _safe_namesake(f, ms[j])
            if g != &null {
                return g
            }
        }

        var bases = decl_bases(todo[k])
        for var i: usize = 0; i < bases.size(); ++i {
            var *e = bases.get(i)
            if is_null_addr(e) || is_null_addr(e->base) || e->base->canonical == &null {
                continue
            }

            var *rt? = dyn_cast_if_present<RecordType>(
                canon_unqual(e->base->canonical),
            )

            if rt != &null && rt->decl != &null {
                todo.push(unwrap!(rt->decl))
            }
        }
    }

    return &null
}

/// A safe namesake of `f` in another block of `ext`'s scope struct: a
/// block beside `ext` in its parent with its target and its gate. The
/// backend declares every such block in one struct, which a TU sees whole,
/// so each TU names the unsafe side apart alike. Generic blocks own their
/// parameters, so their targets never compare equal here and their pair
/// stays R052E.
priv fn _sibling_block_namesake(f:   *Declarations::FunctionDecl,
                                ext: *Declarations::ExtensionDecl) -> *Declarations::FunctionDecl? {
    var *p?  = ext->dc_parent
    var *et? = ext->target
    if p == &null || et == &null || et->canonical == &null {
        return &null
    }

    var *t? = canon_unqual(et->canonical)

    var blocks: [*Declarations::ExtensionDecl]
    var *out                                   = &blocks
    for var i: usize = 0; i < p->dc_decls.size(); ++i {
        for_each_unwrapped_decl(
            *p->dc_decls.get(i),
            fn (x: *Decl) {
                if isa<Declarations::ExtensionDecl>(x) {
                    out->push(cast<Declarations::ExtensionDecl>(x))
                }
            },
        )
    }

    for var i: usize = 0; i < blocks.size(); ++i {
        var *b = blocks[i]
        if b == ext || !decl_ext_same_gate(b, ext) {
            continue
        }

        var *bt? = b->target
        if bt == &null || bt->canonical == &null || canon_unqual(bt->canonical) != t {
            continue
        }

        for var j: usize = 0; j < b->methods.size(); ++j {
            var *g? = _safe_namesake(f, b->methods[j])
            if g != &null {
                return g
            }
        }
    }

    return &null
}

/// Blocks `a` and `b` are both unconditional or both gated by one
/// scope: a conditional block is a scope struct of its own (its gate's).
pub fn decl_ext_same_gate(a: *Declarations::ExtensionDecl,
                          b: *Declarations::ExtensionDecl) -> bool {
    if (a->gate == &null) != (b->gate == &null) {
        return false
    }

    return a->gate == &null || unwrap!(a->gate)->scope == unwrap!(b->gate)->scope
}

/// `d` as a safe function spelled as `f` is (an operator: the same
/// operator, fixity included); else null.
priv fn _safe_namesake(f: *Declarations::FunctionDecl, d: *Decl?) -> *Declarations::FunctionDecl? {
    var *g? = dyn_cast_if_present<Declarations::FunctionDecl>(d)
    if g == &null || g == f || g->is_unsafe() || g->is_operator != f->is_operator {
        return &null
    }

    if f->is_operator {
        if OperatorFacts::symbol(f) != OperatorFacts::symbol(unwrap!(g))
            || OperatorFacts::is_postfix(f) != OperatorFacts::is_postfix(unwrap!(g)) {
            return &null
        }

        return g
    }

    var *fc? = decl_ctx(f)
    var *gc? = decl_ctx(g)
    if fc == &null || gc == &null || fc->get_spelling(f->name) != gc->get_spelling(g->name) {
        return &null
    }

    return g
}

/// `f` is written as a constructor: decl_is_ctor, or a method of an
/// extension named after the type the extension names (`extend S { fn
/// S(self) }`, which is SC376E). Read off the written target, so it holds
/// before the target is resolved.
pub fn decl_is_written_ctor(f:        *Declarations::FunctionDecl?,
                            fallback: *ASTContext? = null) -> bool {
    if decl_is_ctor(f, fallback) {
        return true
    }

    if f == &null || f->semantic_dc == &null {
        return false
    }

    var *dc = unwrap!(f->semantic_dc)
    if dc->dc_kind != DeclContextKind::Extension {
        return false
    }

    var *ext? = dyn_cast_if_present<Declarations::ExtensionDecl>(dc->dc_owner)
    if ext == &null {
        return false
    }

    var *ct? = dyn_cast_if_present<ChainType>(ext->target)
    if ct == &null || ct->segments.size() == 0 {
        return false
    }

    var *nm? = ct->segments.get(ct->segments.size() - 1)->name
    if nm == &null {
        return false
    }

    return _ctor_named(f, nm->name, decl_ctx(ext), fallback)
}

/// `f` is a method, not an operator, spelled as `ot` (read in `oc`, or
/// `fallback` when either side has no file).
priv fn _ctor_named(f:        *Declarations::FunctionDecl?,
                    ot:       Token,
                    oc:       *ASTContext?,
                    fallback: *ASTContext?) -> bool {
    if f == &null || f->is_operator || !f->is_method() || ot.kind == TokenKind::TkUnknown {
        return false
    }

    var *fc? = decl_ctx(f)
    if fc == &null {
        fc = fallback
    }

    var *tc? = oc
    if tc == &null {
        tc = fallback
    }

    if fc == &null || tc == &null {
        return false
    }

    return fc->get_spelling(f->name) == tc->get_spelling(ot)
}

/// `f` is the explicit C++ hand-off of its argument: an imported `move` /
/// `forward` whose one parameter is a `T&&` (`cxx::std::move`,
/// `cxx::std::forward`). Its argument may name any place and leaves it
/// moved-from, so an element it names is the place form of a split
/// subscript, as for a `@move` parameter. The name is spelled as
/// decl_name does.
pub fn decl_is_cxx_handoff(f: *Declarations::FunctionDecl?, fallback: *ASTContext? = null) -> bool {
    if f == &null || !decl_is_imported(f) || f->params.size() != 1 {
        return false
    }

    var *p = f->params[0]
    if is_null_addr(p) || p->type_ == &null {
        return false
    }

    var *t? = if (unwrap!(p->type_)->canonical != &null) => (unwrap!(p->type_)->canonical) else => p->type_
    if !isa_and_present<CXXRValueRefType>(canon_unqual(t)) {
        return false
    }

    var nm = decl_name(f, fallback)
    return nm == "move" || nm == "forward"
}

/// # Storage

/// `v` has static storage: a `static` or `thread` variable wherever it is
/// declared, or one declared at file, module or type scope. An `eval`
/// constant is a compile-time value, not storage, and is never global. A
/// local is indexed into no scope table, so it has no semantic_dc.
pub fn is_global_storage(v: *Declarations::VariableDecl?) -> bool {
    if v == &null || v->storage == Declarations::StorageClass::Eval {
        return false
    }

    if v->storage == Declarations::StorageClass::Static || v->is_thread {
        return true
    }

    var *dc? = v->semantic_dc
    if dc == &null {
        return false
    }

    return dc->dc_kind == DeclContextKind::TranslationUnit
        || dc->dc_kind == DeclContextKind::Module
        || dc->is_type_scope()
}

/// `d` is a global or a static: a VariableDecl outside every function
/// body, or one declared `static` in one. Any call may write it.
pub fn null_flow_is_global(d: *Decl?) -> bool {
    if d == &null {
        return false
    }

    if isa<Declarations::ParamDecl>(d) {
        return false
    }

    if !isa<Declarations::VariableDecl>(d) {
        return true
    }

    // A `thread` binding is Static storage with is_thread, so it lands here
    // too: code on the same thread can write it during any call.
    if cast<Declarations::VariableDecl>(d)->is_static() {
        return true
    }

    // A local is never tabled, so it has no semantic context (ASTParse
    // indexes only scopes with symbol tables); a global sits in its file's
    // or module's.
    var *dc? = d->semantic_dc
    if dc == &null {
        return false
    }

    var k = dc->dc_kind
    return k != DeclContextKind::Function
        && k != DeclContextKind::Lambda
        && k != DeclContextKind::Block
}

/// `v` is a local whose fields delayed init follows from its construction
/// to their first read (MoveCheck): no static storage, no `eval` constant.
/// A record value it holds may leave a field unset
/// (Substitution::why_no_default_leaving_unset); anywhere else the value is
/// read where nothing tracks it, so every field must be given.
pub fn holds_unset_fields(v: *Declarations::VariableDecl?) -> bool {
    return v != &null && !is_global_storage(v) && v->storage != Declarations::StorageClass::Eval
}

/// `d` names static storage: a variable is_global_storage holds for, or a
/// record's `static` field, which is a FieldDecl and never a VariableDecl.
/// An `eval` field is a compile-time value, as an `eval` variable is.
pub fn names_global_storage(d: *Decl?) -> bool {
    var *f? = dyn_cast_if_present<Declarations::FieldDecl>(d)
    if f != &null {
        return f->is_static() && !f->is_eval()
    }

    return is_global_storage(dyn_cast_if_present<Declarations::VariableDecl>(d))
}

/// # Reference types

/// `t`, or what it refers to when it is a C++ `T&` / `T&&`. One level:
/// cv qualifiers and the canonical form are left as they are. Null for null.
pub fn peel_ref(t: *Type?) -> *Type? {
    if t == &null {
        return &null
    }

    if isa<CXXLValueRefType>(t) {
        return cast<CXXLValueRefType>(t)->referee
    }

    if isa<CXXRValueRefType>(t) {
        return cast<CXXRValueRefType>(t)->referee
    }

    return t
}

/// The raw function type `t` that is `@unwind(never)` itself or takes a
/// function pointer that is; null for any other type.
pub fn never_raw_fn(t: *Type?) -> *FunctionPointerType? {
    var *f? = dyn_cast_if_present<FunctionPointerType>(canon_unqual(t))
    if f == &null || !f->is_raw {
        return &null
    }

    if f->is_noexcept {
        return f
    }

    for var i: usize = 0; i < f->params.size(); ++i {
        var *p? = dyn_cast_if_present<FunctionPointerType>(
            canon_unqual(f->params[i]),
        )

        if p != &null && p->is_noexcept {
            return f
        }
    }

    return &null
}

/// The template parameter `S` when `t` is a C++ forwarding reference of
/// `f`: `S&&` with `S` a cv-unqualified type parameter of `f` itself, not of
/// an enclosing class template ([temp.deduct.call]/3). Null otherwise. An
/// lvalue argument there deduces `S = U&`, and `S&&` collapses to `U&`.
pub fn forwarding_param(f: *Declarations::FunctionDecl?, t: *Type?) -> *GenericParamType? {
    var *u? = canon_unqual(t)
    if f == &null || !isa_and_present<CXXRValueRefType>(u) {
        return &null
    }

    var *s? = cast<CXXRValueRefType>(unwrap!(u))->referee
    if canon_quals(s) != 0 || !isa_and_present<GenericParamType>(canon_unqual(s)) {
        return &null
    }

    var *g = cast<GenericParamType>(unwrap!(canon_unqual(s)))
    if g->owner == &null || representative(g->owner) != representative(f) {
        return &null
    }

    return g
}

/// `p` is a C++ forwarding reference of `f` (forwarding_param) and `f`
/// returns `S&` or `S&&`: the argument comes back (`_Stream&&
/// operator<<(_Stream&&, const T&)`). An lvalue there deduces `S = U&` and
/// is borrowed, never moved: MoveCheck reads the call that way, and
/// overload resolution ranks the argument and shows it to clang as that
/// lvalue, or the two disagree on which `S` it is.
pub fn returns_forwarded(f: *Declarations::FunctionDecl?, p: *Declarations::ParamDecl?) -> bool {
    if f == &null || p == &null || f->return_type == &null || p->type_ == &null {
        return false
    }

    var *pt? = if (unwrap!(p->type_)->canonical != &null) => (unwrap!(p->type_)->canonical) else => p->type_
    var *rt? = if (unwrap!(f->return_type)->canonical != &null) => (unwrap!(f->return_type)->canonical)
               else => f->return_type
    var *a?  = forwarding_param(f, pt)
    var *ru? = canon_unqual(rt)
    var *r?  = peel_ref(ru)
    if a == &null || r == ru || !isa_and_present<GenericParamType>(canon_unqual(r)) {
        return false
    }

    var *b = cast<GenericParamType>(unwrap!(canon_unqual(r)))
    return a == b || unwrap!(a)->owner == b->owner && unwrap!(a)->param_index == b->param_index
}

/// The parameter carrying the `...`, or null when there is none. This is the
/// one walk that answers WHICH parameter is the pack; `is_variadic` is exactly
/// `decl_pack_param(d) != null` and says only that one exists.
pub fn decl_pack_param(d: *Decl?) -> *Declarations::ParamDecl? {
    if d == &null {
        return &null
    }

    if !isa<Declarations::FunctionDecl>(d) {
        return &null
    }

    var *f = cast<Declarations::FunctionDecl>(d)
    for var i: usize = 0; i < f->params.size(); ++i {
        var *p = f->params[i]
        if !is_null_addr(p) && p->is_pack {
            return p
        }
    }

    return &null
}

/// The type pack `p` expands (param_is_type_pack, below), through the one
/// C++ reference an imported pattern may add; null when it is not one.
pub fn param_type_pack_param(p: *Declarations::ParamDecl?) -> *GenericParamType? {
    if p == &null || !p->is_pack || p->type_ == &null || unwrap!(p->type_)->canonical == &null {
        return &null
    }

    var *t? = canon_unqual(peel_ref(canon_unqual(unwrap!(p->type_)->canonical)))

    var *g? = dyn_cast_if_present<GenericParamType>(t)
    if g == &null || !g->is_pack {
        return &null
    }

    return g
}

/// The type every element an entry `t` of a type-argument list stands for has,
/// where that is more than one: the pack `T` itself (`Row<T...>` in Row's own
/// body), or the pattern an expansion repeats. Null for a single type.
pub fn pack_pattern(t: *Type?) -> *Type? {
    var *c? = canon_unqual(t)
    if c == &null {
        return &null
    }

    if isa<PackExpansionType>(c) {
        return canon_unqual(cast<PackExpansionType>(c)->pattern)
    }

    if isa<VariadicPackType>(c) {
        return cast<VariadicPackType>(c)->param
    }

    var *g? = dyn_cast<GenericParamType>(c)
    return if g != &null && g->is_pack && g->element_of == &null => c else => &null
}

/// The type a value of the type argument `t` has: the pack's name for one
/// element of it (GenericParamType::element_of), which is how the loop's
/// binding is typed, and `t` itself for any other argument.
pub fn argument_value_type(t: *Type) -> *Type {
    var *g? = dyn_cast<GenericParamType>(t)
    if g == &null || g->element_of == &null {
        return t
    }

    return unwrap!(g->element_of)
}

/// `...xs: T` with T a TYPE pack (`fn <...T> f(...xs: T)`): a C++
/// parameter pack, `T... xs`, one argument per element. A pack over one
/// type (`...xs: i32`, or a non-pack `U`) is a `Slice<E>` instead
/// (ParamDecl::pack_type); the two never mix, so every reader that builds,
/// spells or passes a pack asks this first.
///
/// An imported C++ pack's element is its expansion's PATTERN, and the
/// pattern can be a reference to the pack (`Args&&... args`, `const Ts&...`):
/// still a C++ parameter pack, one argument per element. Only an import has
/// such a parameter; Kairo spells no C++ reference.
pub fn param_is_type_pack(p: *Declarations::ParamDecl?) -> bool {
    return param_type_pack_param(p) != &null
}

/// A value passed to `p` is only read: by value (a copy), `const`, or a
/// C++ `const T&`. False for `@move`, a `self` that is not `const`, a
/// pack, and a parameter with no type.
pub fn param_only_reads(p: *Declarations::ParamDecl?) -> bool {
    if p == &null || p->is_pack || param_is_type_pack(p) {
        return false
    }

    if p->is_self {
        return p->is_const
    }

    if p->mode == ParamMode::Move {
        return false
    }

    if p->is_const {
        return true
    }

    if p->mode != ParamMode::Value || p->type_ == &null {
        return false
    }

    var *t = unwrap!(p->type_)
    var *c? = canon_unqual(
        if (t->canonical != &null) => (t->canonical) else => t,
    )

    if c == &null || isa<CXXRValueRefType>(c) {
        return false
    }

    if isa<CXXLValueRefType>(c) {
        var *ref = cast<CXXLValueRefType>(c)->referee
        return !is_null_addr(ref)
            && canon_has_const(
                if (ref->canonical != &null) => (ref->canonical) else => ref,
            )
    }

    return true
}

/// `t` is a C++ `T&` that is not const: what it refers to can be written.
pub fn is_mutable_lref(t: *Type?) -> bool {
    var *c? = canon_unqual(t)
    return c != &null
        && isa<CXXLValueRefType>(c)
        && !canon_has_const(cast<CXXLValueRefType>(c)->referee)
}

/// A call of `f` may write the lvalue it is given for `p`: an `@inout`
/// parameter, a `self` that is not `const`, a C++ `T&`, or a forwarding
/// `T&&`, which an lvalue binds as `T&`. Any other `T&&` takes no lvalue, a
/// Kairo pack takes copies, and a `@move` is a move, not a write. A C++ type
/// kept as text may be a reference, so it may write.
pub fn param_may_write(f: *Declarations::FunctionDecl?, p: *Declarations::ParamDecl?) -> bool {
    if p == &null || param_only_reads(p) || p->mode == ParamMode::Move {
        return false
    }

    if p->is_self {
        return f == &null || !f->is_const()
    }

    if p->mode == ParamMode::Inout {
        return true
    }

    if p->type_ == &null {
        return false
    }

    var *w = unwrap!(p->type_)
    var *t? = canon_unqual(
        if (w->canonical != &null) => (w->canonical) else => w,
    )

    if t != &null && isa<PackExpansionType>(t) {
        t = canon_unqual(cast<PackExpansionType>(t)->pattern)
    }

    if t == &null {
        return false
    }

    return is_mutable_lref(t) || forwarding_param(f, t) != &null || isa<OpaqueFFIType>(t)
}

/// The pack-expanded variant of ADT `en` (`Err { e: E }...`), or null.
pub fn adt_pack_variant(en: *Declarations::EnumDecl?) -> *Declarations::EnumVariantDecl? {
    if en == &null {
        return &null
    }

    for var i: usize = 0; i < en->variants.size(); ++i {
        var *v = en->variants[i]
        if !is_null_addr(v) && v->is_pack_expansion {
            return v
        }
    }

    return &null
}

/// The position in `en`'s generic parameters of the type pack its
/// pack-expanded variant expands, or usize(-1) when it has none. An
/// instance's arguments from here on are the pack's elements
/// (InstanceEntry::args keeps packs flat, at the tail).
pub fn adt_pack_param(en: *Declarations::EnumDecl) -> usize {
    if adt_pack_variant(en) == &null {
        return usize::MAX
    }

    for var i: usize = 0; i < en->generic_params.size(); ++i {
        var *gp = en->generic_params[i]
        if !is_null_addr(gp) && gp->is_pack {
            return i
        }
    }

    return usize::MAX
}

/// The position of variant `v` in `en`, or usize(-1).
pub fn adt_variant_pos(en: *Declarations::EnumDecl?, v: *Declarations::EnumVariantDecl?) -> usize {
    if en == &null || v == &null {
        return usize::MAX
    }

    for var i: usize = 0; i < en->variants.size(); ++i {
        if en->variants[i] == v {
            return i
        }
    }

    return usize::MAX
}

/// An ADT's EXPANDED index: its constructors in tag order, which every
/// pattern and layout question indexes by. An ordinary variant's is its
/// position; element k of the pack-expanded variant (always the last, at
/// position p) is p + k, so for an enum without one the two are the same.
/// The variant expanded index `i` belongs to, or null past the last.
pub fn adt_variant_at(en: *Declarations::EnumDecl?, i: usize) -> *Declarations::EnumVariantDecl? {
    if en == &null {
        return &null
    }

    var n = en->variants.size()
    if n == 0 {
        return &null
    }

    if i < n {
        var *v = en->variants[i]
        return v
    }

    var *last = en->variants[n - 1]
    if !is_null_addr(last) && last->is_pack_expansion {
        return last
    }

    return &null
}

/// The pack element expanded index `i` stands for, or -1 for an ordinary
/// variant (adt_variant_at).
pub fn adt_expansion_at(en: *Declarations::EnumDecl, i: usize) -> i32 {
    var *v? = adt_variant_at(en, i)
    if v == &null || !v->is_pack_expansion {
        return -1
    }

    return (i - (en->variants.size() - 1)) as i32
}

/// Where `d`'s arguments become a set (decl_dedup_pack_args): the pack
/// position of an enum with a pack-expanded variant, `d` being it or an
/// instance of it; a lang item that is no enum but holds a set the same
/// way (the PanicYield handle) answers through `ord`; usize(-1) for every
/// other decl.
pub fn decl_pack_set_at(d: *Decl?, ord: unsafe *PackSetOrder = &null) -> usize {
    if d == &null {
        return usize::MAX
    }

    var *p? = decl_instantiated_from(d)
    if p == &null {
        p = d
    }

    var *en? = dyn_cast<Declarations::EnumDecl>(p)
    if en != &null && en->is_adt {
        return adt_pack_param(en)
    }

    if ord == &null {
        return usize::MAX
    }

    return ord->pack_set_at(unwrap!(p))
}

/// How a lang item orders its expanded pack, a set (decl_dedup_pack_args):
/// the Panic item sorts by type id (Sema's PanicTypeIds), which the AST
/// layer cannot compute, so the build's CanonicalTypeStore and
/// InstantiationRegistry hold one, installed by the driver. The default
/// keeps first-occurrence order. Must be stateless and lock-free: it runs
/// inside type formation.
pub class PackSetOrder {
    fn PackSetOrder(self) { }
    virtual fn order(self, d: *Decl, args: unsafe *[*Type]) { }
    /// The pack position of `d` (a primary or an instance), when `d` is a
    /// lang item that holds a set and is no enum (decl_pack_set_at); the
    /// default has none.
    virtual fn pack_set_at(self, d: *Decl) -> usize {
        return usize::MAX
    }
}

/// `R<i32, string, string>` IS `R<i32, string>` when R's pack is expanded
/// into variants (Compiler/Spec/Panic.md#the-result-type: equal types are one variant). The pack is a
/// set, kept in first-occurrence order, so the dedup happens where a type is
/// formed (CanonicalTypes::record, InstantiationRegistry) and every reader
/// after it sees one list: the instance's args, the expansions' tags, C++'s template
/// arguments. `d` is the primary or an instance of it.
pub fn decl_dedup_pack_args(d: *Decl?, args: unsafe *[*Type], ord: unsafe *PackSetOrder = &null) {
    if d == &null || args == &null {
        return
    }

    var at = decl_pack_set_at(d, ord)
    if at == usize::MAX || args->size() <= at + 1 {
        return
    }

    var out: [*Type]
    for var i: usize = 0; i < args->size(); ++i {
        var *a  = (*args)[i]
        var dup = false
        if i > at {
            for var j: usize = at; j < out.size(); ++j {
                if out[j] == a {
                    dup = true
                    break
                }
            }
        }

        if !dup {
            out.push(a)
        }
    }

    if out.size() != args->size() {
        args->clear()
        for var i: usize = 0; i < out.size(); ++i {
            args->push(out[i])
        }
    }

    // A lang item may also fix the set's ORDER (PackSetOrder: the Panic
    // item sorts by type id, Compiler/Spec/Panic.md#canonical-sets), once the duplicates are gone.
    if ord != &null {
        ord->order(d, args)
    }
}

/// The `impl` list a class, struct or union declares; empty for every
/// other kind (an extension's is ExtensionDecl::implements).
pub fn decl_implements(d: *Decl?) -> FrozenList<Declarations::InheritEdge> {
    if d == &null {
        return create_empty_frozen_list<Declarations::InheritEdge>()
    }

    if isa<Declarations::ClassDecl>(d) {
        return cast<Declarations::ClassDecl>(d)->implements
    }

    if isa<Declarations::StructDecl>(d) {
        return cast<Declarations::StructDecl>(d)->implements
    }

    if isa<Declarations::UnionDecl>(d) {
        return cast<Declarations::UnionDecl>(d)->implements
    }

    return create_empty_frozen_list<Declarations::InheritEdge>()
}

/// `derives_list`: the kinds with nominal bases.
pub fn decl_bases(d: *Decl?) -> FrozenList<Declarations::InheritEdge> {
    if d == &null {
        return create_empty_frozen_list<Declarations::InheritEdge>()
    }

    if isa<Declarations::ClassDecl>(d) {
        return cast<Declarations::ClassDecl>(d)->derives_list
    }

    if isa<Declarations::InterfaceDecl>(d) {
        return cast<Declarations::InterfaceDecl>(d)->derives_list
    }

    return create_empty_frozen_list<Declarations::InheritEdge>()
}

/// # Extension membership

/// `d` sits in a generic record or a generic extension, at any depth: a
/// member of a pattern, whose instances C++ re-checks.
pub fn decl_in_generic_scope(d: *Decl) -> bool {
    var *ext? = decl_extension_of(d)
    if ext != &null && decl_generic_params(ext).size() > 0 {
        return true
    }

    var *dc?       = d->semantic_dc
    var depth: u32 = 0
    while dc != &null && depth < 64 {
        var *o? = dc->owner_decl()
        if o == &null {
            break
        }

        if decl_generic_params(o).size() > 0 {
            return true
        }

        if isa<Declarations::ExtensionDecl>(o) {
            var *t? = cast<Declarations::ExtensionDecl>(o)->target
            if t != &null && t->canonical != &null && unwrap!(t->canonical)->is_dependent() {
                return true
            }
        }

        dc = o->semantic_dc
        depth += 1
    }

    return false
}

/// The extension `d` was written in, or null. Lexical: an extension
/// member's C++ home and template parameters are its extension's.
pub fn decl_extension_of(d: *Decl?) -> *Declarations::ExtensionDecl? {
    if d == &null || !isa<Declarations::FunctionDecl>(d) {
        return &null
    }

    return decl_enclosing_extension(d)
}

/// `f` is a function at file scope that is neither a method nor an
/// extension member: one a C symbol can name (an `@export`, a program
/// handler), and what the program's entry point is.
pub fn decl_is_free_fn(f: *Declarations::FunctionDecl) -> bool {
    var d: *Decl = f
    if f->is_method() || decl_extension_of(d) != &null {
        return false
    }

    var *dc? = d->semantic_dc
    return dc != &null && dc->is_translation_unit()
}

/// `d` is a file's `fn main`: a free function named `main`. Only a root
/// input's one is the program's entry (TranslationUnit::root_input); any
/// other is the function `ns::main`. One in a `module foo { }` block is
/// not at file scope, so it is not this.
pub fn decl_is_file_main(d: *Decl?, fallback: *ASTContext? = null) -> bool {
    if d == &null || !isa<Declarations::FunctionDecl>(d) {
        return false
    }

    var f = cast<Declarations::FunctionDecl>(d)
    if f->is_operator || !decl_is_free_fn(f) {
        return false
    }

    return decl_name(d, fallback) == entry_point_name()
}

/// The extension any member `d` was written in (a method, or a type alias
/// `extend <T> Wrap<T> { type G = T }` declares), or null.
pub fn decl_enclosing_extension(d: *Decl?) -> *Declarations::ExtensionDecl? {
    if d == &null {
        return &null
    }

    var *lex? = d->lexical_dc
    if lex == &null || lex->dc_kind != DeclContextKind::Extension {
        return &null
    }

    return dyn_cast_if_present<Declarations::ExtensionDecl>(lex->dc_owner)
}

/// # Interface requirements

/// `m` is a CONSTRUCTOR requirement: a method of an interface named after
/// that interface (`interface Default { fn Default(self) }`). A
/// conformer meets it with its own constructor, named after ITSELF, so a
/// lookup by the requirement's name can never find the witness; Sema and
/// Codegen both branch on this. The owner is the semantic one, the
/// interface that wrote it, so a requirement composed into a derived
/// interface is still one. Names are interned per file and a method shares
/// its interface's file, so the imms compare.
pub fn decl_is_ctor_requirement(m: *Declarations::FunctionDecl?) -> bool {
    if m == &null || m->is_operator || m->semantic_dc == &null {
        return false
    }

    var *owner? = (unwrap!(m->semantic_dc))->owner_decl()
    if owner == &null || !isa<Declarations::InterfaceDecl>(owner) {
        return false
    }

    var a = decl_name_tok(m)
    var b = decl_name_tok(owner)
    if !a.has_imm() || !b.has_imm() {
        return false
    }

    return a.imm == b.imm
}

/// `d` is a member of an interface: a requirement. As a conformance row's
/// WITNESS it means the conformer meets the requirement with no decl of its
/// own: a builtin's own operator or an imported record's native `==`
/// (ConformanceChecking::_native_implementation), a lifecycle slot, so
/// EmitWitness spells the native operation instead of a forwarding call.
pub fn decl_is_requirement(d: *Decl?) -> bool {
    if d == &null || d->semantic_dc == &null {
        return false
    }

    var *owner? = (unwrap!(d->semantic_dc))->owner_decl()
    return owner != &null && isa<Declarations::InterfaceDecl>(owner)
}

/// # Forward declarations

/// A Kairo class, struct or union no link of whose chain has a body: it was
/// only ever forward-declared (`struct Node`), so its size and members are
/// unknown and it can be used through a pointer only. False for a header's
/// record (clang owns completeness) and for an `ffi` forward declaration
/// that names a header tag, which IS that tag.
///
/// A written specialization answers from its own chain: its link to the
/// primary names the template it belongs to, not its body, and a partial
/// is defined while the primary beside it is only declared. An instance
/// answers from its primary here; SemaContext::only_forward answers from
/// the partial selected for it.
pub fn decl_only_forward(d: *Decl?) -> bool {
    if d == &null {
        return false
    }

    var *p? = if (decl_is_instance(d)) => (decl_pattern(d)) else => d
    if decl_is_imported(p) || decl_ffi_tag_target(p) != &null {
        return false
    }

    if isa_and_present<Declarations::ClassDecl>(p) {
        return !cast<Declarations::ClassDecl>(unwrap!(p))->has_definition()
    }

    if isa_and_present<Declarations::StructDecl>(p) {
        return !cast<Declarations::StructDecl>(unwrap!(p))->has_definition()
    }

    if isa_and_present<Declarations::UnionDecl>(p) {
        return !cast<Declarations::UnionDecl>(unwrap!(p))->has_definition()
    }

    return false
}

/// The C++ literal EvalIfLateFolding pinned an `eval` constant to
/// (VariableDecl / FieldDecl::fold_pin), or "" when it pinned none.
pub fn decl_fold_pin(d: *Decl?) -> string {
    if d == &null {
        return ""
    }

    var k:   u8  = (0)
    var neg      = false
    var mag: u64 = (0)
    if isa<Declarations::VariableDecl>(d) {
        var *v = cast<Declarations::VariableDecl>(d)
        k   = v->fold_pin
        neg = v->fold_pin_neg
        mag = v->fold_pin_mag
    } else if isa<Declarations::FieldDecl>(d) {
        var *f = cast<Declarations::FieldDecl>(d)
        k   = f->fold_pin
        neg = f->fold_pin_neg
        mag = f->fold_pin_mag
    }

    if k == (1 as u8) {
        return "false"
    }

    if k == (2 as u8) {
        return "true"
    }

    if k == (3 as u8) {
        if neg {
            return f"-{mag}"
        }

        return f"{mag}"
    }

    return ""
}

/// # Const places

/// `e` is a place the generated C++ sees as const although its Kairo type
/// says nothing: a `const` binding or parameter (`const self` included), a
/// `.field` / `.0` path from one (`p.a.b` of a `const p`), or a path through
/// a `const` field. A field's type carries no const of its own, so C++'s
/// view of `self.n` in a `const self` method is read off the root here.
/// An element: of a fixed array, through to the array; through a user
/// `op []`, a `const self` form's result decides (`*const T` is const, a
/// slice's `*T` is not), and a `self` form's receiver does (C++ calls the
/// `const` overload on a const one). Not through `->`, `*p`, a pointer's
/// `p[i]` or a call: what they reach is another object, whose constness is
/// its own type's.
pub fn place_has_const_root(e: *Expr?) -> bool {
    var *x? = e
    for var guard: usize = 0; x != &null && guard < 256; ++guard {
        if isa<ParenExpr>(x) {
            x = cast<ParenExpr>(x)->inner
            continue
        }

        if isa<SubscriptExpr>(x) {
            var *sx = cast<SubscriptExpr>(x)
            var *opf? = dyn_cast_if_present<Declarations::FunctionDecl>(
                sx->resolved_op,
            )

            if opf != &null {
                var *rt? = opf->return_type
                if rt == &null || rt->canonical == &null {
                    return false
                }

                var *pt? = dyn_cast_if_present<PointerType>(
                    canon_unqual(rt->canonical),
                )

                if pt == &null {
                    return false
                }

                if canon_has_const(pt->pointee) {
                    return true
                }

                // A `const self` form decides by its result (a slice's
                // `*T` is a mutable element). A `self` form bound on a
                // receiver const by its root is not what C++ calls: it
                // takes the `const` overload, so the receiver decides.
                if opf->is_const() {
                    return false
                }

                x = sx->base
                continue
            }

            var *bt? = if (!is_null_addr(sx->base)) => (sx->base->type_) else => &null
            if bt == &null
                || bt->canonical == &null
                || !isa_and_present<FixedArrayType>(canon_unqual(bt->canonical)) {
                return false
            }

            x = sx->base
            continue
        }

        if !isa<ChainExpr>(x) {
            break
        }

        var *c = cast<ChainExpr>(x)
        for var i: usize = 0; i < c->steps.size(); ++i {
            var *st = c->steps.get(i)
            if st->access_kind != ChainExpr::AccessKind::Dot {
                return false
            }

            var *fd? = dyn_cast_if_present<Declarations::FieldDecl>(
                st->resolved_decl,
            )

            if fd == &null || fd->is_static() {
                return false
            }

            if fd->is_const() {
                return true
            }
        }

        x = c->base
    }

    if x == &null || !isa<NamedIdentExpr>(x) {
        return false
    }

    var *d? = cast<NamedIdentExpr>(x)->resolved_decl
    if d == &null {
        return false
    }

    if isa<Declarations::VariableDecl>(d) {
        return cast<Declarations::VariableDecl>(d)->is_const()
    }

    if isa<Declarations::ParamDecl>(d) {
        return cast<Declarations::ParamDecl>(d)->is_const
    }

    return false
}

/// # By-value parameters of a destructive type
///
/// A by-value parameter whose type is destructive (ClassLifecycle: a
/// moved-from object of it needs no destructor) is a C++ `T&&`, and one
/// whose type an instance decides is `::__kairo_param<T>`, which is `T&&`
/// at a destructive instance and `T` at every other
/// (Compiler/Spec/Ownership.md#by-value-parameters). The rule reads the
/// declaration alone, so every declaration of a function, a requirement
/// and what implements it, and a `fn` type and what converts to it agree
/// with no body in sight.

/// `f`'s by-value parameters keep their C++ by-value type whatever their
/// Kairo type: its C++ signature is not Kairo's to choose, or its frame
/// outlives the call and must own what it was passed. A null `f` keeps.
pub fn fn_keeps_value_params(f: *Declarations::FunctionDecl?) -> bool {
    if f == &null || f->is_implicit || f->is_imported() {
        return true
    }

    // The C signature is the contract; a calling convention's too.
    if f->ffi_linkage != LinkageKind::None || f->call_conv != 0 {
        return true
    }

    // A coroutine's frame outlives the full expression that called it: a
    // reference parameter would dangle in it.
    if f->is_generator || f->has_yield || f->is_async() {
        return true
    }

    if f->is_eval() || f->is_operator {
        return true
    }

    // A transfer constructor's `other`, an allocator operator and an ADT's
    // generated member are spelled from their role, not their parameters.
    if f->transfer != Declarations::TransferKind::NotTransfer
        || f->class_alloc_op != 0
        || f->adt_role != Declarations::AdtRole::None {
        return true
    }

    // An override of an imported virtual takes what the C++ base declares.
    if f->overrides_cxx {
        return true
    }

    // The entry point's signature is the C runtime's.
    if !f->is_method() && decl_name(f) == entry_point_name() {
        var *dc? = f->semantic_dc
        var *o?  = if (dc != &null) => (dc->owner_decl()) else => &null
        if o == &null || isa<Declarations::ModuleDecl>(o) {
            return true
        }
    }

    return false
}

/// `f` keeps a by-value parameter whose type a generic parameter decides
/// by value: a member a generic record declares in its own body. C++
/// instantiates such a member's declaration with the class, where the
/// trait `::__kairo_param<T>` asks may have no answer yet (the record's
/// own instance, a class its definition is part of), and deduces a class
/// template's arguments from its constructors' parameters, which
/// `::__kairo_param<T>` gives nothing to. A member an extension declares
/// is a template of its own, instantiated where it is called. A parameter
/// of a type that names no generic parameter is unaffected.
pub fn fn_keeps_dependent_value_params(f: *Declarations::FunctionDecl?) -> bool {
    if f == &null || decl_extension_of(f) != &null {
        return false
    }

    var *dc?       = f->semantic_dc
    var depth: u32 = 0
    while dc != &null && depth < 64 && dc->is_type_scope() {
        var *o? = dc->owner_decl()
        if o == &null {
            break
        }

        if decl_generic_params(o).size() > 0 {
            return true
        }

        dc = o->semantic_dc
        depth += 1
    }

    return false
}

/// `t` names a generic parameter `f` itself declares (`T` of
/// `fn <T> f(x: T)`, of `x: Box<T>`), as opposed to one of the record,
/// extension or interface `f` is a member of. `unknown` for a dependent
/// type this cannot take apart (`Self::Node`): true where a wrong yes is
/// the safe answer (C++ may deduce from it), false where a wrong no is.
pub fn type_names_param_of(t:       *Type?,
                           f:       *Declarations::FunctionDecl?,
                           unknown: bool = true) -> bool {
    if t == &null || f == &null {
        return false
    }

    var *c? = if (t->canonical != &null) => (t->canonical) else => t
    if !unwrap!(c)->is_dependent() && !unwrap!(c)->is_instantiation_dependent() {
        return false
    }

    match unwrap!(c)->kind {
        case TypeKind::GenericParamType {
            var *o? = cast<GenericParamType>(unwrap!(c))->owner
            if o == &null {
                return unknown
            }

            var *of? = dyn_cast<Declarations::FunctionDecl>(o)
            if of == &null {
                return false
            }

            return of == f
                || of->canonical_decl() == f->canonical_decl()
                || decl_pattern(o) == decl_pattern(f)
        } case TypeKind::QualifiedType {
            return type_names_param_of(cast<QualifiedType>(unwrap!(c))->inner, f, unknown)
        } case TypeKind::PointerType {
            return type_names_param_of(cast<PointerType>(unwrap!(c))->pointee, f, unknown)
        } case TypeKind::NullableType {
            return type_names_param_of(cast<NullableType>(unwrap!(c))->inner, f, unknown)
        } case TypeKind::FixedArrayType {
            return type_names_param_of(cast<FixedArrayType>(unwrap!(c))->element, f, unknown)
        } case TypeKind::CXXLValueRefType {
            return type_names_param_of(cast<CXXLValueRefType>(unwrap!(c))->referee, f, unknown)
        } case TypeKind::CXXRValueRefType {
            return type_names_param_of(cast<CXXRValueRefType>(unwrap!(c))->referee, f, unknown)
        } case TypeKind::TupleType {
            var *tt = cast<TupleType>(unwrap!(c))
            for var i: usize = 0; i < tt->elements.size(); ++i {
                if type_names_param_of(*tt->elements.get(i), f, unknown) {
                    return true
                }
            }

            return false
        } case TypeKind::RecordType {
            var *r = cast<RecordType>(unwrap!(c))
            for var i: usize = 0; i < r->args.size(); ++i {
                if type_names_param_of(*r->args.get(i), f, unknown) {
                    return true
                }
            }

            return r->outer != &null && type_names_param_of(r->outer, f, unknown)
        } case TypeKind::FunctionPointerType {
            var *fp = cast<FunctionPointerType>(unwrap!(c))
            for var i: usize = 0; i < fp->params.size(); ++i {
                if type_names_param_of(*fp->params.get(i), f, unknown) {
                    return true
                }
            }

            return type_names_param_of(fp->return_type, f, unknown)
        } default {
            return unknown
        }
    }
}

/// A call of `f` leaves C++ to deduce `f`'s own generic arguments, so a
/// parameter whose type names one must stay deducible (by value): a
/// constructor (C++ takes no template arguments on one), and a function
/// with a pack or a `: type` parameter among its own or its extension's
/// generic parameters (a dependent call has no CallExpr::dep_args to spell
/// then: a pack is never bound whole, and a `: type` body's own recursive
/// call passes values only an instance types, `pow(inv, -(exp + 1))`).
/// A method the C++ coroutine protocol calls (fn_is_coroutine_protocol)
/// too: clang makes that call itself (`await_suspend(handle)`), so nothing
/// names its arguments. Every other call of a generic function names its
/// arguments: the instance's, the written ones, or dep_args in a generic
/// body (EmitIR's callee spelling).
pub fn fn_deduces_own_params(f: *Declarations::FunctionDecl?) -> bool {
    if f == &null || decl_is_ctor(f) || fn_is_coroutine_protocol(f) {
        return true
    }

    var *ext? = decl_extension_of(f)
    return _generic_params_deduce(decl_generic_params(f))
        || _generic_params_deduce(decl_generic_params(ext))
}

/// `f` is a method named as a member the C++ coroutine protocol calls on
/// an awaiter or a promise ([dcl.fct.def.coroutine], [expr.await]): clang
/// writes that call, never Kairo, so its template arguments are deduced.
pub fn fn_is_coroutine_protocol(f: *Declarations::FunctionDecl?) -> bool {
    if f == &null || !f->is_method() || f->is_operator {
        return false
    }

    var n = decl_name(f)
    return n == "await_ready"
        || n == "await_suspend"
        || n == "await_resume"
        || n == "await_transform"
        || n == "yield_value"
        || n == "return_value"
        || n == "return_void"
        || n == "initial_suspend"
        || n == "final_suspend"
        || n == "get_return_object"
        || fn_is_alloc_failure_hook(f)
        || n == "unhandled_exception"
}

/// `f` is the promise member a coroutine calls when its frame cannot be
/// allocated ([dcl.fct.def.coroutine]). A promise that has it makes C++
/// require a non-throwing `operator new` for the frame.
pub fn fn_is_alloc_failure_hook(f: *Declarations::FunctionDecl?) -> bool {
    return f != &null && decl_name(f) == "get_return_object_on_allocation_failure"
}

/// One of `gps` is a pack or `: type` (fn_deduces_own_params).
priv fn _generic_params_deduce(gps: FrozenList<*Declarations::GenericParamDecl>) -> bool {
    for var i: usize = 0; i < gps.size(); ++i {
        if is_null_addr(gps[i])
            || gps[i]->is_pack
            || gps[i]->kind_bound == Declarations::GenericParamKindBound::Duck {
            return true
        }
    }

    return false
}

/// How the plain by-value parameter `p` of `f` may be passed: 0 by value
/// whatever its type, 1 as its type says (`T&&` for a destructive class,
/// `::__kairo_param<T>` for a type a generic parameter decides), 2 as
/// `T&&` only, a type that names a generic parameter staying by value.
/// The last is a parameter C++ deduces template arguments from, which
/// `::__kairo_param<T>` cannot give (its type names a parameter of `f`
/// itself and a call of `f` may deduce it, fn_deduces_own_params), and any
/// parameter of a member a generic record declares in its body
/// (fn_keeps_dependent_value_params). A generic function's own `T`
/// otherwise takes rule 1: its moved-from argument is handed over at a
/// destructive instance, as a plain parameter's is.
/// Codegen/Spell reads the type against the answer
/// (Speller::value_param_form); MoveCheck follows the same parameters.
pub fn value_param_rule(f: *Declarations::FunctionDecl?, p: *Declarations::ParamDecl?) -> u8 {
    if p == &null || fn_keeps_value_params(f) {
        return 0
    }

    if fn_keeps_dependent_value_params(f)
        || type_names_param_of(p->type_, f)
            && (fn_deduces_own_params(f) || !type_names_param_of(p->type_, f, false)) {
        return 2
    }

    return 1
}

/// `f`'s body is compiled into every object that uses it: a generic
/// function, a member of a generic record or extension, a function local
/// to one of those, or an `inline` function. Every other body is compiled
/// once, into the object of the file that defines it.
pub fn fn_body_in_dependents(f: *Declarations::FunctionDecl?) -> bool {
    return _fn_in_dependents(f, true)
}

/// `f`'s body is a template's: a generic function, a member of a generic
/// record or extension, or a function local to one of those. Such a body is
/// instantiated only where its definition has been seen, so a constant
/// expression reaching it needs it written ahead of every non-template body
/// that names it (EmitIR::emit_tu).
pub fn fn_body_is_template(f: *Declarations::FunctionDecl?) -> bool {
    return _fn_in_dependents(f, false)
}

priv fn _fn_in_dependents(f: *Declarations::FunctionDecl?, with_inline: bool) -> bool {
    if f == &null {
        return false
    }

    if (with_inline && f->is_inline()) || f->generic_params.size() > 0 {
        return true
    }

    var *ext? = decl_extension_of(f)
    if ext != &null && decl_generic_params(ext).size() > 0 {
        return true
    }

    var *dc?       = f->semantic_dc
    var depth: u32 = 0
    while dc != &null && depth < 64 {
        var *o? = dc->owner_decl()
        if o == &null {
            break
        }

        if decl_generic_params(o).size() > 0 {
            return true
        }

        var *of? = dyn_cast<Declarations::FunctionDecl>(o)
        if with_inline && of != &null && of->is_inline() {
            return true
        }

        dc = o->semantic_dc
        depth += 1
    }

    return false
}

/// `p` is passed by value with nothing that already makes it a reference:
/// mode by value, not `self`, not `const` (a `const T&`, written or
/// inferred), not a pack.
pub fn param_is_plain_value(p: *Declarations::ParamDecl?) -> bool {
    if p == &null || p->is_self || p->is_const || p->inferred_const || p->is_pack {
        return false
    }

    if p->mode != ParamMode::Value || p->is_poisoned() {
        return false
    }

    return !param_is_type_pack(p) && p->type_ != &null && unwrap!(p->type_)->canonical != &null
}

/// A type that depends on a generic parameter may be a destructive class
/// at some instance: the parameter itself, a Kairo class over it, or a
/// type only an instance names. False for a type that is none at every
/// instance (a pointer, a nullable, a tuple, an array, a `fn` type, a
/// struct, an imported record) and for a type that does not depend on a
/// parameter, whose answer Sema has.
pub fn type_may_be_destructive(t: *Type?) -> bool {
    if t == &null {
        return false
    }

    var *c? = canon_unqual(
        if (t->canonical != &null) => (t->canonical) else => t,
    )

    if c == &null || !c->is_dependent() && !c->is_instantiation_dependent() {
        return false
    }

    match c->kind {
        case TypeKind::PointerType,      TypeKind::NullableType,
             TypeKind::TupleType,        TypeKind::FixedArrayType,
             TypeKind::BuiltinType,      TypeKind::FunctionPointerType,
             TypeKind::VariadicPackType, TypeKind::PackExpansionType,
             TypeKind::CXXLValueRefType, TypeKind::CXXRValueRefType {
            return false
        } case TypeKind::GenericParamType {
            return !cast<GenericParamType>(c)->is_pack
        } case TypeKind::RecordType {
            var *r = cast<RecordType>(c)
            if r->decl == &null {
                return false
            }

            var *pd? = decl_pattern(r->decl)
            return isa_and_present<Declarations::ClassDecl>(pd)
                && !decl_is_imported(r->decl)
                && !decl_is_imported(pd)
        } default {
            return true
        }
    }
}

/// `d` can head a type: a record, interface, enum, alias or generic
/// parameter, or a module (a scope a qualified type path steps through,
/// rejected by type resolution when it ends the path).
pub fn decl_heads_type(d: *Decl?) -> bool {
    if d == &null {
        return false
    }

    return isa<Declarations::ClassDecl>(d)
        || isa<Declarations::StructDecl>(d)
        || isa<Declarations::UnionDecl>(d)
        || isa<Declarations::InterfaceDecl>(d)
        || isa<Declarations::EnumDecl>(d)
        || isa<Declarations::TypeAliasDecl>(d)
        || isa<Declarations::GenericParamDecl>(d)
        || isa<Declarations::ModuleDecl>(d)
}

/// What record, enum, interface or module `d` declares itself, in the
/// order `.` and `::` offer them: its typed member lists, then what is
/// nested in its scope. Not its bases' and not its extensions'.
pub fn decl_own_members(d: *Decl, out: *[*Decl]) {
    if isa<Declarations::ClassDecl>(d) {
        var *c = cast<Declarations::ClassDecl>(d)
        for var i: usize = 0; i < c->fields.size(); ++i {
            out->push(c->fields[i])
        }

        for var i: usize = 0; i < c->methods.size(); ++i {
            out->push(c->methods[i])
        }
    } else if isa<Declarations::StructDecl>(d) {
        var *c = cast<Declarations::StructDecl>(d)
        for var i: usize = 0; i < c->fields.size(); ++i {
            out->push(c->fields[i])
        }

        for var i: usize = 0; i < c->methods.size(); ++i {
            out->push(c->methods[i])
        }
    } else if isa<Declarations::UnionDecl>(d) {
        var *c = cast<Declarations::UnionDecl>(d)
        for var i: usize = 0; i < c->fields.size(); ++i {
            out->push(c->fields[i])
        }

        for var i: usize = 0; i < c->methods.size(); ++i {
            out->push(c->methods[i])
        }
    } else if isa<Declarations::EnumDecl>(d) {
        var *c = cast<Declarations::EnumDecl>(d)
        for var i: usize = 0; i < c->variants.size(); ++i {
            out->push(c->variants[i])
        }
    } else if isa<Declarations::InterfaceDecl>(d) {
        var *c = cast<Declarations::InterfaceDecl>(d)
        for var i: usize = 0; i < c->methods.size(); ++i {
            out->push(c->methods[i])
        }
    }

    // an `extend` block's scope is its own, not the extended type's
    if isa<Declarations::ExtensionDecl>(d) {
        return
    }

    var *dc? = dc_of(d)
    if dc != &null {
        for var i: usize = 0; i < dc->dc_decls.size(); ++i {
            out->push(*dc->dc_decls.get(i))
        }
    }
}
