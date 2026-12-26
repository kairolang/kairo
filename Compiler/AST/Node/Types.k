/// --- The Kairo Project ----------------------------- AST/Node/Types.k --- ///
///
///   The syntactic type AST nodes: pointers, nullable, tuple, array, function
///   pointer, generic parameter, chain and the other non-canonical types.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///
//  TypeKind::RecoveryType                                                   ///
//  TypeKind::ChainType                                                      ///
//  TypeKind::GenericParamType                                               ///
//  TypeKind::SubstGenericParamType                                          ///
//  TypeKind::TypeOfType                                                     ///
//  TypeKind::VariadicPackType                                               ///
//  TypeKind::PackExpansionType                                              ///
//  TypeKind::PointerType                                                    ///
//  TypeKind::NullableType                                                   ///
//  TypeKind::TupleType                                                      ///
//  TypeKind::FixedArrayType                                                 ///
//  TypeKind::VectorType                                                     ///
//  TypeKind::MapType                                                        ///
//  TypeKind::SetType                                                        ///
//  TypeKind::SelfType                                                       ///
//  TypeKind::FunctionPointerType                                            ///
//  TypeKind::InferredType                                                   ///
//  TypeKind::CXXLValueRefType                                               ///
//  TypeKind::CXXRValueRefType                                               ///
//  TypeKind::OpaqueFFIType                                                  ///
//  TypeKind::TypeExpr                                                       ///

ffi "c++" import "Native/Types.hh"

import AST::ASTSupport::{
    FrozenList,
    create_empty_frozen_list,
}
import AST::Context::ASTContext::ASTContext
import AST::Kind::TypeKind::TypeKind
import AST::Node::Base::{
    Decl,
    Expr,
    Type,
}
import AST::Node::CanonicalNodes::canon_unqual
import AST::Node::Casting::{
    cast,
    isa,
}
import AST::Node::PrimaryExpressions::NamedIdentExpr
import AST::ParamMode::ParamMode
import Location::SourceRange::SourceRange
import Support::FlagSet::FlagSet
import Support::NullAddr::unset_ptr
import Token::TokenKind::TokenKind

///
///  Helper propagate type_flags from children into a parent node.
///  Call this after setting all child type pointers on a newly created node.
///
pub fn propagate_flags(parent: *Type, child: *Type) {
    parent->type_flags.add_all(child->type_flags)
}

///
///  GenericParamType
///  T inside fn foo<T>(x: T) unresolved generic parameter.
///  Always dependent. Sema substitutes at instantiation.
///
pub class GenericParamType derives Type {
    /// The GenericParamDecl this refers to. Null on parser-built nodes
    /// (`...T` in _parse_variadic_type, where the binding is not yet known);
    /// ALWAYS set on canonical nodes from CanonicalTypeStore, which unique on
    /// (owner, param_index). *Decl: the owner is any generic decl kind.
    pub var owner:       *Decl?           = null
    pub var param_name:  *NamedIdentExpr?         ///< The declared param name, e.g. T.
    pub var param_index: u32                      ///< Index in the generic param list.
    pub var is_pack:     bool             = false ///< True if this is a variadic pack param ...T.
    /// The pack this is one element of, in an argument list where the pack
    /// itself would be all of them: `Seq<T>` in the body of a loop over
    /// `...xs: T`, beside `Seq<T...>`. Canonical nodes only
    /// (CanonicalTypeStore::pack_element); is_pack is set as well.
    pub var element_of: *GenericParamType? = null


    pub static fn create(ctx:         *ASTContext,
                         range:       SourceRange,
                         param_name:  *NamedIdentExpr,
                         param_index: u32,
                         is_pack:     bool) -> *GenericParamType {
        var *node = unsafe (ctx->alloc<GenericParamType>() as *GenericParamType)
        node->kind  = TypeKind::GenericParamType
        node->range = range
        node->init_annotations(&ctx->ast_alloc)
        node->init_spans(&ctx->ast_alloc)
        node->param_name  = param_name
        node->param_index = param_index
        node->is_pack     = is_pack
        /// always dependent
        node->type_flags = FlagSet<Type::TypeFlags, u8>()
        node->type_flags.set(Type::TypeFlags::IsDependent)
        node->type_flags.set(Type::TypeFlags::IsInstantiationDependent)
        if is_pack {
            node->type_flags.set(Type::TypeFlags::ContainsUnexpandedPack)
        }

        return node
    }

    static fn create_error(ctx: *ASTContext, range: SourceRange) -> *GenericParamType {
        var *node = unsafe (ctx->alloc<GenericParamType>() as *GenericParamType)
        node->kind          = TypeKind::RecoveryType
        node->recovery_kind = TypeKind::GenericParamType
        node->range         = range
        node->init_annotations(&ctx->ast_alloc)
        node->init_spans(&ctx->ast_alloc)
        return node
    }

    /* OVERRIDE */
    static fn classof(ptr: *const Type) -> bool {
        return ptr->kind == TypeKind::GenericParamType
    }

    /* OVERRIDE */
    static fn type_kind() -> TypeKind {
        return TypeKind::GenericParamType
    }
}

///
///  SubstGenericParamType
///  Post-substitution wrapper: records that this type resulted from
///  substituting a concrete type for a generic param. Sema wraps the
///  replacement so diagnostics can report which param was substituted.
///  Canonical points to the replacement type directly.
///
pub class SubstGenericParamType derives Type {
    pub var original:    *GenericParamType = unset_ptr<GenericParamType>() ///< The param that was substituted.
    pub var replacement: *Type             = unset_ptr<Type>() ///< The concrete type substituted in.

    static fn create(ctx:         *ASTContext,
                     range:       SourceRange,
                     original:    *GenericParamType,
                     replacement: *Type) -> *SubstGenericParamType {
        var *node = unsafe (ctx->alloc<SubstGenericParamType>() as *SubstGenericParamType)
        node->kind  = TypeKind::SubstGenericParamType
        node->range = range
        node->init_annotations(&ctx->ast_alloc)
        node->init_spans(&ctx->ast_alloc)
        node->original    = original
        node->replacement = replacement
        node->canonical = if (replacement->canonical != &null) => (replacement->canonical)
                          else => replacement
        propagate_flags(node, replacement)
        return node
    }

    static fn create_error(ctx: *ASTContext, range: SourceRange) -> *SubstGenericParamType {
        var *node = unsafe (ctx->alloc<SubstGenericParamType>() as *SubstGenericParamType)
        node->kind          = TypeKind::RecoveryType
        node->recovery_kind = TypeKind::SubstGenericParamType
        node->range         = range
        node->init_annotations(&ctx->ast_alloc)
        node->init_spans(&ctx->ast_alloc)
        return node
    }

    /* OVERRIDE */
    static fn classof(ptr: *const Type) -> bool {
        return ptr->kind == TypeKind::SubstGenericParamType
    }

    /* OVERRIDE */
    static fn type_kind() -> TypeKind {
        return TypeKind::SubstGenericParamType
    }
}

///
///  TypeOfType
///  typeof(foo()) in type position.
///  Sema evaluates expr and sets canonical to the resolved type.
///
pub class TypeOfType derives Type {
    pub var expr:     *Expr  = unset_ptr<Expr>() ///< The expression whose type is queried.
    pub var resolved: *Type? = &null             ///< Set by sema after expr type is known.

    pub static fn create(ctx: *ASTContext, range: SourceRange, expr: *Expr) -> *TypeOfType {
        var *node = unsafe (ctx->alloc<TypeOfType>() as *TypeOfType)
        node->kind  = TypeKind::TypeOfType
        node->range = range
        node->init_annotations(&ctx->ast_alloc)
        node->init_spans(&ctx->ast_alloc)
        node->expr     = expr
        node->resolved = &null
        return node
    }

    pub static fn create_error(ctx: *ASTContext, range: SourceRange) -> *TypeOfType {
        var *node = unsafe (ctx->alloc<TypeOfType>() as *TypeOfType)
        node->kind          = TypeKind::RecoveryType
        node->recovery_kind = TypeKind::TypeOfType
        node->range         = range
        node->init_annotations(&ctx->ast_alloc)
        node->init_spans(&ctx->ast_alloc)
        return node
    }

    /* OVERRIDE */
    static fn classof(ptr: *const Type) -> bool {
        return ptr->kind == TypeKind::TypeOfType
    }

    /* OVERRIDE */
    static fn type_kind() -> TypeKind {
        return TypeKind::TypeOfType
    }
}

///
///  VariadicPackType
///  ...T at declaration site the bare pack parameter in a generic signature.
///  Always sets IsDependent and ContainsUnexpandedPack.
///  This is the declaration-site node; PackExpansionType is the use-site node.
///
pub class VariadicPackType derives Type {
    pub var param: *GenericParamType = unset_ptr<GenericParamType>() ///< The pack param this refers to.

    pub static fn create(ctx:   *ASTContext,
                         range: SourceRange,
                         param: *GenericParamType) -> *VariadicPackType {
        var *node = unsafe (ctx->alloc<VariadicPackType>() as *VariadicPackType)
        node->kind  = TypeKind::VariadicPackType
        node->range = range
        node->init_annotations(&ctx->ast_alloc)
        node->init_spans(&ctx->ast_alloc)
        node->param      = param
        node->type_flags = FlagSet<Type::TypeFlags, u8>()
        node->type_flags.set(Type::TypeFlags::IsDependent)
        node->type_flags.set(Type::TypeFlags::IsInstantiationDependent)
        node->type_flags.set(Type::TypeFlags::ContainsUnexpandedPack)
        return node
    }

    pub static fn create_error(ctx: *ASTContext, range: SourceRange) -> *VariadicPackType {
        var *node = unsafe (ctx->alloc<VariadicPackType>() as *VariadicPackType)
        node->kind          = TypeKind::RecoveryType
        node->recovery_kind = TypeKind::VariadicPackType
        node->range         = range
        node->init_annotations(&ctx->ast_alloc)
        node->init_spans(&ctx->ast_alloc)
        return node
    }

    /* OVERRIDE */
    static fn classof(ptr: *const Type) -> bool {
        return ptr->kind == TypeKind::VariadicPackType
    }

    /* OVERRIDE */
    static fn type_kind() -> TypeKind {
        return TypeKind::VariadicPackType
    }
}

///
///  PackExpansionType
///  pattern... use-site expansion of a pack in type position.
///  e.g. std::vector<Ts>... where pattern is std::vector<Ts>.
///  Clears ContainsUnexpandedPack on itself (expansion consumed it)
///  but remains IsDependent since result still varies per instantiation.
///
pub class PackExpansionType derives Type {
    pub var pattern: *Type = unset_ptr<Type>() ///< The type pattern being expanded.

    pub static fn create(ctx:     *ASTContext,
                         range:   SourceRange,
                         pattern: *Type) -> *PackExpansionType {
        var *node = unsafe (ctx->alloc<PackExpansionType>() as *PackExpansionType)
        node->kind  = TypeKind::PackExpansionType
        node->range = range
        node->init_annotations(&ctx->ast_alloc)
        node->init_spans(&ctx->ast_alloc)
        node->pattern = pattern
        /// propagate flags from pattern then clear unexpanded pack
        /// this node IS the expansion, so the pack is expanded here
        propagate_flags(node, pattern)
        node->type_flags.clear(Type::TypeFlags::ContainsUnexpandedPack)
        /// still dependent
        node->type_flags.set(Type::TypeFlags::IsDependent)
        node->type_flags.set(Type::TypeFlags::IsInstantiationDependent)
        return node
    }

    pub static fn create_error(ctx: *ASTContext, range: SourceRange) -> *PackExpansionType {
        var *node = unsafe (ctx->alloc<PackExpansionType>() as *PackExpansionType)
        node->kind          = TypeKind::RecoveryType
        node->recovery_kind = TypeKind::PackExpansionType
        node->range         = range
        node->init_annotations(&ctx->ast_alloc)
        node->init_spans(&ctx->ast_alloc)
        return node
    }

    /* OVERRIDE */
    static fn classof(ptr: *const Type) -> bool {
        return ptr->kind == TypeKind::PackExpansionType
    }

    /* OVERRIDE */
    static fn type_kind() -> TypeKind {
        return TypeKind::PackExpansionType
    }
}

///
///  PointerType
///  *T fat pointer. length set by sema if size is statically known.
///
pub class PointerType derives Type {
    pub var pointee: *Type = unset_ptr<Type>()
    pub var length:  usize = 0                 ///< Statically known length. 0 = unknown.

    /// `unsafe *T` is a DIFFERENT TYPE from `*T`, not the same type wearing a
    /// qualifier: the conversion lattice refuses to cross between them and the
    /// `as unsafe *` ladder exists precisely to cross it deliberately. That
    /// makes safety part of the canonical identity, so it lives in a field the
    /// store can key on. The IsUnsafe bit in `flags` (`is_unsafe()`) is the
    /// written qualifier: the parser copies it here, the printer reads it, and
    /// a pointer the canonical store makes has this field without the bit.
    pub var is_unsafe_ptr: bool = false

    pub static fn create(ctx:       *ASTContext,
                         range:     SourceRange,
                         pointee:   *Type,
                         is_unsafe: bool = false) -> *PointerType {
        var *node = unsafe (ctx->alloc<PointerType>() as *PointerType)
        node->kind  = TypeKind::PointerType
        node->range = range
        node->init_annotations(&ctx->ast_alloc)
        node->init_spans(&ctx->ast_alloc)
        node->pointee       = pointee
        node->length        = 0
        node->is_unsafe_ptr = is_unsafe
        propagate_flags(node, pointee)
        return node
    }

    pub static fn create_error(ctx: *ASTContext, range: SourceRange) -> *PointerType {
        var *node = unsafe (ctx->alloc<PointerType>() as *PointerType)
        node->kind          = TypeKind::RecoveryType
        node->recovery_kind = TypeKind::PointerType
        node->range         = range
        node->init_annotations(&ctx->ast_alloc)
        node->init_spans(&ctx->ast_alloc)
        return node
    }

    /* OVERRIDE */
    static fn classof(ptr: *const Type) -> bool {
        return ptr->kind == TypeKind::PointerType
    }

    /* OVERRIDE */
    static fn type_kind() -> TypeKind {
        return TypeKind::PointerType
    }
}

///
///  NullableType
///  T? lowered to std::Optional<T> by sema.
///
pub class NullableType derives Type {
    pub var inner: *Type = unset_ptr<Type>()
    /// On a canonical: the `::builtin::Null<inner>` record this `T?` IS
    /// to C++, or null before NullableTypeLowering. Every pass up to that
    /// one asks the NullableType (Compiler/Spec/Nullables.md#the-canonical-type-and-its-record); codegen spells and plans
    /// the record instead. A slot rather than a rewrite: canonicals are
    /// build-wide and interned, and `Box<i32?>`'s instance key holds this
    /// node. Written once, through CanonicalTypes::set_nullable_lowered.
    pub var lowered: *Type? = null
    /// On a canonical: the earliest import group (its rank in the
    /// one-thread order, InstantiationRegistry's sema_mint_rank) that
    /// interned it; 0 before Sema. NullableTypeLowering lowers every `T?`
    /// interned so far, build-wide, so a TU lowers only the ones a
    /// one-thread run would have interned by then: TUs later in the order
    /// intern theirs on other threads, ahead of it.
    pub var seen_rank: u64 = u64::MAX

    pub static fn create(ctx: *ASTContext, range: SourceRange, inner: *Type) -> *NullableType {
        var *node = unsafe (ctx->alloc<NullableType>() as *NullableType)
        node->kind  = TypeKind::NullableType
        node->range = range
        node->init_annotations(&ctx->ast_alloc)
        node->init_spans(&ctx->ast_alloc)
        node->inner = inner
        propagate_flags(node, inner)
        return node
    }

    pub static fn create_error(ctx: *ASTContext, range: SourceRange) -> *NullableType {
        var *node = unsafe (ctx->alloc<NullableType>() as *NullableType)
        node->kind          = TypeKind::RecoveryType
        node->recovery_kind = TypeKind::NullableType
        node->range         = range
        node->init_annotations(&ctx->ast_alloc)
        node->init_spans(&ctx->ast_alloc)
        return node
    }

    /* OVERRIDE */
    static fn classof(ptr: *const Type) -> bool {
        return ptr->kind == TypeKind::NullableType
    }

    /* OVERRIDE */
    static fn type_kind() -> TypeKind {
        return TypeKind::NullableType
    }
}

/// `T?` -> `T`, `(T?)?` -> `T`, every level, each read unqualified; a
/// non-nullable is itself. The type a nullable's transfer is: a present
/// `T?` copies, moves or is borrowed as its `T` is.
pub fn strip_nullables(t: *Type?) -> *Type? {
    var *cur? = t
    var *u?   = canon_unqual(cur)
    while u != &null && isa<NullableType>(u) {
        cur = cast<NullableType>(u)->inner
        u   = canon_unqual(cur)
    }

    return cur
}

///
///  TupleType
///  (i32, str, f64)
///
pub class TupleType derives Type {
    pub var elements: FrozenList<*Type>

    pub static fn create(ctx: *ASTContext, range: SourceRange) -> *TupleType {
        var *node = unsafe (ctx->alloc<TupleType>() as *TupleType)
        node->kind  = TypeKind::TupleType
        node->range = range
        node->init_annotations(&ctx->ast_alloc)
        node->init_spans(&ctx->ast_alloc)

        return node
    }

    pub static fn create_error(ctx: *ASTContext, range: SourceRange) -> *TupleType {
        var *node = unsafe (ctx->alloc<TupleType>() as *TupleType)
        node->kind          = TypeKind::RecoveryType
        node->recovery_kind = TypeKind::TupleType
        node->range         = range
        node->init_annotations(&ctx->ast_alloc)
        node->init_spans(&ctx->ast_alloc)
        return node
    }

    /* OVERRIDE */
    static fn classof(ptr: *const Type) -> bool {
        return ptr->kind == TypeKind::TupleType
    }

    /* OVERRIDE */
    static fn type_kind() -> TypeKind {
        return TypeKind::TupleType
    }
}

///
///  FixedArrayType
///  [i32; 6] fixed size. [i32;] incomplete (FFI/C interop only),
///  indicated by is_incomplete = true and size_expr = null.
///
pub class FixedArrayType derives Type {
    pub var element:       *Type  = unset_ptr<Type>()
    pub var size_expr:     *Expr?                     ///< Null if is_incomplete.
    pub var is_incomplete: bool   = false             ///< True for C-style int buf[].
    /// CANONICAL only: the generic value parameter the extent is (`[i32; N]`
    /// in `class <eval N: usize>`), a GenericParamType; null when the
    /// extent is the value in size_bits. Substituted per instance (Compiler/Spec/Eval.md#generic-value-parameters).
    pub var extent_param: *Type?
    /// A run-time extent (`[i32; n]`, a runtime array): set by
    /// type resolution on the syntax node, whose size_expr the declaration
    /// evaluates, and on its canonical, which is one per element type and
    /// carries no length.
    pub var runtime_extent: bool = false

    /// CANONICAL: the extent is a number Sema knows (size_bits). False for
    /// `[T;]`, an extent C++ computes, and a run-time extent.
    pub fn has_number(const self) -> bool {
        return !self.is_incomplete && !self.runtime_extent && self.extent_param == &null
    }

    pub static fn create(ctx:       *ASTContext,
                         range:     SourceRange,
                         element:   *Type,
                         size_expr: *Expr) -> *FixedArrayType {
        var *node = unsafe (ctx->alloc<FixedArrayType>() as *FixedArrayType)
        node->kind  = TypeKind::FixedArrayType
        node->range = range
        node->init_annotations(&ctx->ast_alloc)
        node->init_spans(&ctx->ast_alloc)
        node->element       = element
        node->size_expr     = size_expr
        node->is_incomplete = false
        node->extent_param  = &null
        propagate_flags(node, element)
        return node
    }

    pub static fn create_incomplete(ctx:     *ASTContext,
                                    range:   SourceRange,
                                    element: *Type) -> *FixedArrayType {
        var *node = unsafe (ctx->alloc<FixedArrayType>() as *FixedArrayType)
        node->kind  = TypeKind::FixedArrayType
        node->range = range
        node->init_annotations(&ctx->ast_alloc)
        node->init_spans(&ctx->ast_alloc)
        node->element       = element
        node->size_expr     = &null
        node->is_incomplete = true
        node->extent_param  = &null
        propagate_flags(node, element)
        return node
    }

    pub static fn create_error(ctx: *ASTContext, range: SourceRange) -> *FixedArrayType {
        var *node = unsafe (ctx->alloc<FixedArrayType>() as *FixedArrayType)
        node->kind          = TypeKind::RecoveryType
        node->recovery_kind = TypeKind::FixedArrayType
        node->range         = range
        node->init_annotations(&ctx->ast_alloc)
        node->init_spans(&ctx->ast_alloc)
        return node
    }

    /* OVERRIDE */
    static fn classof(ptr: *const Type) -> bool {
        return ptr->kind == TypeKind::FixedArrayType
    }

    /* OVERRIDE */
    static fn type_kind() -> TypeKind {
        return TypeKind::FixedArrayType
    }
}

///
///  VectorType
///  [i32] growable. Lowered to std::vector<T> or equivalent.
///
pub class VectorType derives Type {
    pub var element: *Type = unset_ptr<Type>()

    pub static fn create(ctx: *ASTContext, range: SourceRange, element: *Type) -> *VectorType {
        var *node = unsafe (ctx->alloc<VectorType>() as *VectorType)
        node->kind  = TypeKind::VectorType
        node->range = range
        node->init_annotations(&ctx->ast_alloc)
        node->init_spans(&ctx->ast_alloc)
        node->element = element
        propagate_flags(node, element)
        return node
    }

    pub static fn create_error(ctx: *ASTContext, range: SourceRange) -> *VectorType {
        var *node = unsafe (ctx->alloc<VectorType>() as *VectorType)
        node->kind          = TypeKind::RecoveryType
        node->recovery_kind = TypeKind::VectorType
        node->range         = range
        node->init_annotations(&ctx->ast_alloc)
        node->init_spans(&ctx->ast_alloc)
        return node
    }

    /* OVERRIDE */
    static fn classof(ptr: *const Type) -> bool {
        return ptr->kind == TypeKind::VectorType
    }

    /* OVERRIDE */
    static fn type_kind() -> TypeKind {
        return TypeKind::VectorType
    }
}

///
///  MapType
///  {str: i32}
///
pub class MapType derives Type {
    pub var key:   *Type = unset_ptr<Type>()
    pub var value: *Type = unset_ptr<Type>()

    pub static fn create(ctx:   *ASTContext,
                         range: SourceRange,
                         key:   *Type,
                         value: *Type) -> *MapType {
        var *node = unsafe (ctx->alloc<MapType>() as *MapType)
        node->kind  = TypeKind::MapType
        node->range = range
        node->init_annotations(&ctx->ast_alloc)
        node->init_spans(&ctx->ast_alloc)
        node->key   = key
        node->value = value
        propagate_flags(node, key)
        propagate_flags(node, value)
        return node
    }

    pub static fn create_error(ctx: *ASTContext, range: SourceRange) -> *MapType {
        var *node = unsafe (ctx->alloc<MapType>() as *MapType)
        node->kind          = TypeKind::RecoveryType
        node->recovery_kind = TypeKind::MapType
        node->range         = range
        node->init_annotations(&ctx->ast_alloc)
        node->init_spans(&ctx->ast_alloc)
        return node
    }

    /* OVERRIDE */
    static fn classof(ptr: *const Type) -> bool {
        return ptr->kind == TypeKind::MapType
    }

    /* OVERRIDE */
    static fn type_kind() -> TypeKind {
        return TypeKind::MapType
    }
}

///
///  SetType
///  {i32}
///
pub class SetType derives Type {
    pub var element: *Type = unset_ptr<Type>()

    pub static fn create(ctx: *ASTContext, range: SourceRange, element: *Type) -> *SetType {
        var *node = unsafe (ctx->alloc<SetType>() as *SetType)
        node->kind  = TypeKind::SetType
        node->range = range
        node->init_annotations(&ctx->ast_alloc)
        node->init_spans(&ctx->ast_alloc)
        node->element = element
        propagate_flags(node, element)
        return node
    }

    pub static fn create_error(ctx: *ASTContext, range: SourceRange) -> *SetType {
        var *node = unsafe (ctx->alloc<SetType>() as *SetType)
        node->kind          = TypeKind::RecoveryType
        node->recovery_kind = TypeKind::SetType
        node->range         = range
        node->init_annotations(&ctx->ast_alloc)
        node->init_spans(&ctx->ast_alloc)
        return node
    }

    /* OVERRIDE */
    static fn classof(ptr: *const Type) -> bool {
        return ptr->kind == TypeKind::SetType
    }

    /* OVERRIDE */
    static fn type_kind() -> TypeKind {
        return TypeKind::SetType
    }
}

///
///  SelfType
///  Self inside class/interface bodies. Sema resolves to the implementing type.
///  Canonical set by sema to the enclosing type.
///
pub class SelfType derives Type {
    pub static fn create(ctx: *ASTContext, range: SourceRange) -> *SelfType {
        var *node = unsafe (ctx->alloc<SelfType>() as *SelfType)
        node->kind  = TypeKind::SelfType
        node->range = range
        node->init_annotations(&ctx->ast_alloc)
        node->init_spans(&ctx->ast_alloc)
        /// SelfType is instantiation-dependent inside generic types
        node->type_flags = FlagSet<Type::TypeFlags, u8>()
        node->type_flags.set(Type::TypeFlags::IsInstantiationDependent)
        return node
    }

    static fn create_error(ctx: *ASTContext, range: SourceRange) -> *SelfType {
        var *node = unsafe (ctx->alloc<SelfType>() as *SelfType)
        node->kind          = TypeKind::RecoveryType
        node->recovery_kind = TypeKind::SelfType
        node->range         = range
        node->init_annotations(&ctx->ast_alloc)
        node->init_spans(&ctx->ast_alloc)
        return node
    }

    /* OVERRIDE */
    static fn classof(ptr: *const Type) -> bool {
        return ptr->kind == TypeKind::SelfType
    }

    /* OVERRIDE */
    static fn type_kind() -> TypeKind {
        return TypeKind::SelfType
    }
}

///
///  FunctionPointerType
///  fn(i32, str) -> bool | fn(@inout i32, @move Foo) -> void
///  is_unprototyped = true for C headers with no param info: int foo()
///
pub class FunctionPointerType derives Type {
    pub var params:          FrozenList<*Type>
    pub var return_type:     *Type?
    pub var is_unprototyped: bool              = false ///< True for C-style no-proto fn imports.
    /// `unsafe fn(A) -> R`: the plain function pointer `R(*)(A)`, which no
    /// capturing closure can be, instead of the `fn` value (`__kairo_fn`)
    /// that holds either. In the canonical key (CanonicalTypeStore::func).
    /// Imported C/C++ function pointers are raw (TypeImport), and so are the
    /// `fn` parameters and result of an `ffi "c"` function (TypeResolve).
    pub var is_raw: bool = false
    /// `@unwind(never) unsafe fn(A) -> R`: the pointer no exception leaves,
    /// `R(*)(A) noexcept`. Set on a CANONICAL raw type only, and part of its
    /// key; a syntax node says it with the attribute.
    pub var is_noexcept: bool = false
    /// `fn(A) @preserve_most -> R`: the calling convention, as
    /// FunctionDecl::call_conv (0 the default). In the canonical key, and a
    /// type with one is always raw: a closure cannot carry a convention, so
    /// only a named function can be its value.
    pub var call_conv: u8
    /// Per-parameter passing mode, PARALLEL to `params` (same count, same
    /// order). In the canonical key: `fn(@inout i32)` and `fn(i32)` are two
    /// canonicals (CanonicalTypeStore::func). Populated by whoever populates
    /// `params`: the parser via from_buf (even when empty), the store via
    /// from_raw. A count mismatch is an ICE in TypeResolution.
    pub var modes: FrozenList<ParamMode>
    /// `fn(i32) panic(E1, E2) -> T`: the declared set, as written (Compiler/Spec/Panic.md
    /// §2.2). Empty for a bare `panic` qualifier and for no `panic` at all.
    /// Each element resolves like a parameter type, and a poisoned one
    /// poisons this node. On a CANONICAL node it is the canonical set
    /// (each type once, in the one order), and part of the key with
    /// `canon_panics`: two `fn` types that differ in their sets are two
    /// types, converted by subset (Conversion).
    pub var panic_set: FrozenList<*Type>
    /// A CANONICAL fn type panics (with `panic_set`, which a bare `panic`
    /// leaves empty). A syntax node says so with its `panic` qualifier
    /// (is_panic()) instead; this field is the store's.
    pub var canon_panics: bool = false
    /// On a CANONICAL node that panics with a set: what a value of this
    /// type returns in C++, `Panic<R, E...>` (Compiler/Spec/Panic.md#paniclowering), so the value
    /// is `__kairo_fn<Panic<R, E...>(A...)>`. Formed once, by the first
    /// PanicLowering to meet the type (types are shared by every TU, and
    /// the form is canonical, so every TU forms the same one). Null
    /// otherwise; Speller spells `return_type` then.
    pub var panic_result: *Type? = null

    pub static fn create(ctx:         *ASTContext,
                         range:       SourceRange,
                         return_type: *Type?) -> *FunctionPointerType {
        var *node = unsafe (ctx->alloc<FunctionPointerType>() as *FunctionPointerType)
        node->kind  = TypeKind::FunctionPointerType
        node->range = range
        node->init_annotations(&ctx->ast_alloc)
        node->init_spans(&ctx->ast_alloc)
        node->return_type     = return_type
        node->is_unprototyped = false
        node->is_raw          = false
        node->is_noexcept     = false
        node->call_conv       = 0
        if return_type != &null {
            propagate_flags(node, return_type)
        }

        return node
    }

    static fn create_unprototyped(ctx: *ASTContext, range: SourceRange) -> *FunctionPointerType {
        var *node = unsafe (ctx->alloc<FunctionPointerType>() as *FunctionPointerType)
        node->kind  = TypeKind::FunctionPointerType
        node->range = range
        node->init_annotations(&ctx->ast_alloc)
        node->init_spans(&ctx->ast_alloc)
        node->is_unprototyped = true
        node->is_raw          = false
        node->is_noexcept     = false
        node->call_conv       = 0
        return node
    }

    pub static fn create_error(ctx: *ASTContext, range: SourceRange) -> *FunctionPointerType {
        var *node = unsafe (ctx->alloc<FunctionPointerType>() as *FunctionPointerType)
        node->kind          = TypeKind::RecoveryType
        node->recovery_kind = TypeKind::FunctionPointerType
        node->range         = range
        node->is_raw        = false
        node->is_noexcept   = false
        node->call_conv     = 0
        node->init_annotations(&ctx->ast_alloc)
        node->init_spans(&ctx->ast_alloc)
        return node
    }

    /* OVERRIDE */
    static fn classof(ptr: *const Type) -> bool {
        return ptr->kind == TypeKind::FunctionPointerType
    }

    /* OVERRIDE */
    static fn type_kind() -> TypeKind {
        return TypeKind::FunctionPointerType
    }
}

///
///  InferredType
///  _ or omitted annotation. Sema assigns concrete type by solving constraints.
///  Each node carries a unique infer_id for the constraint solver.
///
pub class InferredType derives Type {
    pub var infer_id: u32 ///< Unique ID assigned by parser/sema for solver tracking.

    pub static fn create(ctx: *ASTContext, range: SourceRange, infer_id: u32) -> *InferredType {
        var *node = unsafe (ctx->alloc<InferredType>() as *InferredType)
        node->kind  = TypeKind::InferredType
        node->range = range
        node->init_annotations(&ctx->ast_alloc)
        node->init_spans(&ctx->ast_alloc)
        node->infer_id = infer_id
        return node
    }

    static fn create_error(ctx: *ASTContext, range: SourceRange) -> *InferredType {
        var *node = unsafe (ctx->alloc<InferredType>() as *InferredType)
        node->kind          = TypeKind::RecoveryType
        node->recovery_kind = TypeKind::InferredType
        node->range         = range
        node->init_annotations(&ctx->ast_alloc)
        node->init_spans(&ctx->ast_alloc)
        return node
    }

    /* OVERRIDE */
    static fn classof(ptr: *const Type) -> bool {
        return ptr->kind == TypeKind::InferredType
    }

    /* OVERRIDE */
    static fn type_kind() -> TypeKind {
        return TypeKind::InferredType
    }
}

///
///  CXXLValueRefType
///  T& imported from C++ headers. Sema treats as a reference, not a pointer.
///  const T& is a reference whose referee is const T; the const is on the
///  referee's canonical, never here.
///
pub class CXXLValueRefType derives Type {
    pub var referee: *Type = unset_ptr<Type>()
    /// Written `ffi::ref<T>` / `ffi::mref<T>` in Kairo source, not
    /// imported: the printer spells it back, FfiRefReturnCheck judges where.
    pub var ffi_spelled: bool = false

    pub static fn create(ctx:     *ASTContext,
                         range:   SourceRange,
                         referee: *Type) -> *CXXLValueRefType {
        var *node = unsafe (ctx->alloc<CXXLValueRefType>() as *CXXLValueRefType)
        node->kind  = TypeKind::CXXLValueRefType
        node->range = range
        node->init_annotations(&ctx->ast_alloc)
        node->init_spans(&ctx->ast_alloc)
        node->referee = referee
        propagate_flags(node, referee)
        return node
    }

    static fn create_error(ctx: *ASTContext, range: SourceRange) -> *CXXLValueRefType {
        var *node = unsafe (ctx->alloc<CXXLValueRefType>() as *CXXLValueRefType)
        node->kind          = TypeKind::RecoveryType
        node->recovery_kind = TypeKind::CXXLValueRefType
        node->range         = range
        node->init_annotations(&ctx->ast_alloc)
        node->init_spans(&ctx->ast_alloc)
        return node
    }

    /* OVERRIDE */
    static fn classof(ptr: *const Type) -> bool {
        return ptr->kind == TypeKind::CXXLValueRefType
    }

    /* OVERRIDE */
    static fn type_kind() -> TypeKind {
        return TypeKind::CXXLValueRefType
    }
}

///
///  CXXRValueRefType
///  T&& imported from C++ headers.
///
pub class CXXRValueRefType derives Type {
    pub var referee: *Type = unset_ptr<Type>()
    /// Written `ffi::ref<T>` / `ffi::mref<T>` in Kairo source, not
    /// imported: the printer spells it back, FfiRefReturnCheck judges where.
    pub var ffi_spelled: bool = false

    pub static fn create(ctx:     *ASTContext,
                         range:   SourceRange,
                         referee: *Type) -> *CXXRValueRefType {
        var *node = unsafe (ctx->alloc<CXXRValueRefType>() as *CXXRValueRefType)
        node->kind  = TypeKind::CXXRValueRefType
        node->range = range
        node->init_annotations(&ctx->ast_alloc)
        node->init_spans(&ctx->ast_alloc)
        node->referee = referee
        propagate_flags(node, referee)
        return node
    }

    static fn create_error(ctx: *ASTContext, range: SourceRange) -> *CXXRValueRefType {
        var *node = unsafe (ctx->alloc<CXXRValueRefType>() as *CXXRValueRefType)
        node->kind          = TypeKind::RecoveryType
        node->recovery_kind = TypeKind::CXXRValueRefType
        node->range         = range
        node->init_annotations(&ctx->ast_alloc)
        node->init_spans(&ctx->ast_alloc)
        return node
    }

    /* OVERRIDE */
    static fn classof(ptr: *const Type) -> bool {
        return ptr->kind == TypeKind::CXXRValueRefType
    }

    /* OVERRIDE */
    static fn type_kind() -> TypeKind {
        return TypeKind::CXXRValueRefType
    }
}

///
///  OpaqueFFIType
///  Opaque type from ffi "c++" sema treats as a black box.
///  name is the original C++ type spelling for diagnostics and codegen.
///
pub class OpaqueFFIType derives Type {
    /// Low 32 bits of the spelling's hash: an identity aid only. NOT an imm
    /// index: imm tables are per file, so an imported spelling interned in
    /// one file's table and read back through another's names a different
    /// identifier. The spelling itself is sp / sp_len, read by text().
    pub var name:   u32
    pub var sp:     kairo::std::ConstPtr<u8> = &null ///< the C++ spelling's bytes, NUL-terminated, owned by the canonical store's arena
    pub var sp_len: u32                      = 0
    /// The opaque of the canonical type when this one is keyed by sugar
    /// (`::MP` for `typedef int S::*MP`), null otherwise. clang hands back
    /// the canonical type from anything it computes (a fill's members,
    /// `std::move`'s return), so the two have to be one type to Sema while
    /// diagnostics keep the name the header wrote. Never a chain: the
    /// target is itself keyed by a canonical spelling. Set once, by
    /// CanonicalTypeStore::alias_opaque.
    pub var alias: *Type? = null
    /// `text` is the type's label and no spelling of it: a class with no name,
    /// a closure's, one declared in a function's body, an instance over one
    /// (TypeImport::_nameless), and a type keyed by a hash
    /// (TypeImport::opaque_key). Set by CanonicalTypeStore::opaque.
    pub var nameless: bool = false

    /// The original C++ spelling, e.g. "std::FILE", independent of any file.
    pub fn text(self) -> string {
        if self.sp_len == 0 {
            return ""
        }

        return string::from_bytes_unchecked(unsafe ((self.sp as unsafe *const u8) as *const u8), (self.sp_len as usize))
    }

    static fn create(ctx: *ASTContext, range: SourceRange, name: u32) -> *OpaqueFFIType {
        var *node = unsafe (ctx->alloc<OpaqueFFIType>() as *OpaqueFFIType)
        node->kind  = TypeKind::OpaqueFFIType
        node->range = range
        node->init_annotations(&ctx->ast_alloc)
        node->init_spans(&ctx->ast_alloc)
        node->name     = name
        node->alias    = &null
        node->nameless = false
        return node
    }

    static fn create_error(ctx: *ASTContext, range: SourceRange) -> *OpaqueFFIType {
        var *node = unsafe (ctx->alloc<OpaqueFFIType>() as *OpaqueFFIType)
        node->kind          = TypeKind::RecoveryType
        node->recovery_kind = TypeKind::OpaqueFFIType
        node->range         = range
        node->alias         = &null
        node->nameless      = false
        node->init_annotations(&ctx->ast_alloc)
        node->init_spans(&ctx->ast_alloc)
        return node
    }

    /* OVERRIDE */
    static fn classof(ptr: *const Type) -> bool {
        return ptr->kind == TypeKind::OpaqueFFIType
    }

    /* OVERRIDE */
    static fn type_kind() -> TypeKind {
        return TypeKind::OpaqueFFIType
    }
}

/// What a canonical value node (TypeExpr, is_value) is (Compiler/Spec/Eval.md#value-nodes, 3).
/// Literal is an exact integer (vneg / vmag); every other kind is an
/// expression Sema keeps for C++ to compute: an array extent or generic
/// value argument that does not fold, interned so that type identity is
/// structural equality of the expression (`[i32; f(3)]` is `[i32; f(3)]`
/// and not `[i32; 3]`, as C++ treats a dependent expression before
/// instantiation).
pub enum ValueOp derives u8 {
    Literal = 0,
    Decl,   ///< vdecl: an eval constant whose initializer does not fold, or an `eval for` binding.
    Call,   ///< vdecl: the eval fn; vops: explicit generic args (vmag), then the args.
    Unary,  ///< vtok: `-`, `~` or `!`; vops[0].
    Binary, ///< vtok: the operator; vops[0], vops[1].
    /// vty: the target; vops[0]. vtok `{`: an implicit one, of a literal to
    /// the type parameter its slot is declared with (ValueSlot::_later).
    Cast,
    /// A string literal (Compiler/Spec/Eval.md#eval-classes, §11): vbytes / vmag its decoded bytes
    /// and their count, vty the string lang record. Identity is the bytes.
    /// Only an argument of a Call: a string is no length or integer.
    Str,
    /// `__builtin_simd_lane_count<V>` of a type parameter:
    /// vops[0] is V; an instance with a lane type folds it to N.
    LaneCount,
    /// A float: vbytes / vmag its text. With vty, the value in that type,
    /// in FloatFold's one text per value; without, a literal as written,
    /// which takes the type of the parameter it ends up in (ValueSlot).
    Float,
    Member, ///< vdecl: a field; vops[0]: the object it is read from.
    /// `[1.0, 2.0]`: vops its elements, each at its lane's type once vty,
    /// the lane vector or mask it fills, is known (ValueSlot).
    List,
    Element, ///< vops[0]: an array; vops[1]: the index (ValueSlot::element).
    SizeOf,  ///< vops[0]: the type measured, as AlignOf's is.
    AlignOf,
}

pub class TypeExpr derives Type {
    pub var expr: *Expr?
    /// CANONICAL only (CanonicalTypeStore::value_arg / value_expr): a
    /// generic VALUE argument or a computed array extent. A Literal is the
    /// exact integer, `4` of `Buf<4>` (Compiler/Spec/Eval.md#generic-value-parameters); any other ValueOp is an
    /// interned expression over value parameters (GenericParamType
    /// operands), eval names and eval calls (Compiler/Spec/Eval.md#value-nodes). The syntax node
    /// has `expr` and is_value false.
    pub var is_value: bool              = false
    pub var vneg:     bool              = false
    pub var vmag:     u64
    pub var vop:      ValueOp           = ValueOp::Literal
    pub var vtok:     TokenKind         = TokenKind::TkUnknown
    pub var vdecl:    *Decl?            = null
    pub var vty:      *Type?            = null
    pub var vops:     FrozenList<*Type>
    /// ValueOp::Str and Float only: the bytes (vmag of them), owned by the store.
    pub var vbytes: kairo::std::ConstPtr<u8> = &null
    /// What names this value in a type, the number it computes to or the node
    /// itself; null until something asks (CanonicalTypeStore::settle), and
    /// again once a file is read anew (sweep).
    pub var settled: *Type? = null

    /// A canonical exact integer (value_arg), the only value Sema itself
    /// reads.
    pub fn is_exact(self) -> bool {
        return self.is_value && self.vop == ValueOp::Literal
    }

    /// A float value or literal (ValueOp::Float).
    pub fn is_float(self) -> bool {
        return self.is_value && self.vop == ValueOp::Float
    }

    /// The exact integer a `bool`, `char` or `byte` value is a cast of
    /// (ConstEval::scalar_node); null for any other node. A cast of an
    /// exact integer to another integer type is folded, never a node, and
    /// one to a type parameter is no value until that is known.
    pub fn scalar(self) -> *TypeExpr? {
        if !self.is_value
            || self.vop != ValueOp::Cast
            || self.vops.size() != 1
            || self.is_dependent() {
            return &null
        }

        var *t = self.vops[0]
        if t->kind != TypeKind::TypeExpr {
            return &null
        }

        var *v = cast<TypeExpr>(t)
        if !v->is_exact() {
            return &null
        }

        return v
    }

    /// A value the backend computes: no exact integer, scalar (`true`) or
    /// float of a type, so two spellings may name one value of it.
    pub fn is_computed(self) -> bool {
        if self.is_value && self.vop == ValueOp::List {
            for var i: usize = 0; i < self.vops.size(); ++i {
                var *o = self.vops[i]
                if o->kind != TypeKind::TypeExpr || cast<TypeExpr>(o)->is_computed() {
                    return true
                }
            }

            return self.vty == &null
        }

        return self.is_value
            && !self.is_exact()
            && self.scalar() == &null
            && (!self.is_float() || self.vty == &null)
    }

    /// ValueOp::Float's text.
    pub fn text(self) -> string {
        var s = ""
        for var i: usize = 0; i < (self.vmag as usize); ++i {
            s.push(self.vbytes[i])
        }

        return s
    }

    pub static fn create(ctx: *ASTContext, range: SourceRange, expr: *Expr) -> *TypeExpr {
        var *node = unsafe (ctx->alloc<TypeExpr>() as *TypeExpr)
        node->kind  = TypeKind::TypeExpr
        node->range = range
        node->init_annotations(&ctx->ast_alloc)
        node->init_spans(&ctx->ast_alloc)
        node->expr     = expr
        node->is_value = false
        node->vneg     = false
        node->vmag     = (0)
        node->vop      = ValueOp::Literal
        node->vtok     = TokenKind::TkUnknown
        node->vdecl    = &null
        node->vty      = &null
        node->vops     = create_empty_frozen_list<*Type>()
        node->vbytes   = &null
        node->settled  = &null
        return node
    }

    pub static fn create_error(ctx: *ASTContext, range: SourceRange) -> *TypeExpr {
        var *node = unsafe (ctx->alloc<TypeExpr>() as *TypeExpr)
        node->kind          = TypeKind::RecoveryType
        node->recovery_kind = TypeKind::TypeExpr
        node->range         = range
        node->init_annotations(&ctx->ast_alloc)
        node->init_spans(&ctx->ast_alloc)
        return node
    }

    /* OVERRIDE */
    static fn classof(ptr: *const Type) -> bool {
        return ptr->kind == TypeKind::TypeExpr
    }

    /* OVERRIDE */
    static fn type_kind() -> TypeKind {
        return TypeKind::TypeExpr
    }
}

///
///  ChainType
///  i32 | Foo | Foo::Bar | ::std::String | Foo<i32>::slice::Underlying
///
///  Unified type path node. Replaces NamedType, DependentNameType, and
///  GenericInstanceType. A single unqualified name like `i32` is a one-segment
///  chain. Use is_simple() to fast-path that case in sema.
///
///  examples:
///    var foo: Foo::ISomething              2 segments, no generics
///    var foo: Foo<i32>::slice              2 segments, first has generic args
///    var bar: Foo<i32>::slice::Underlying   3 segments
///    var str: std::bad::string             3 segments
///    var x:   ::GlobalType                 1 segment, sep = ColonColon
///    var y:   i32                          1 segment, is_simple() = true
///
pub class ChainType derives Type {
    /// the operator prefixing a segment in the type path.
    pub enum SegmentSeparator derives u8 {
        None = 0,   ///< first segment in the chain.
        ColonColon, ///< `::` scope resolution.
    }

    /// cached categorization of the segment's type node.
    pub enum SegmentKind derives u8 {
        Named = 0,  ///< simple identifier (`string`, `Underlying`).
        GenericApp, ///< generic instantiation (`Foo<i32>`, `Map<K, V>`).
        Dependent,  ///< dependent type requiring deferred resolution after
        ///  template instantiation.
    }

    /// a single argument in a generic argument list, optionally named.
    ///
    /// positional: `Vec<i32>`       -> name = null, type = i32
    /// named:      `Map<Key: str>`  -> name = "Key", type = str
    pub struct GenericArg {
        pub var name:       *NamedIdentExpr? ///< set by sema for positional args.
        pub var name_range: SourceRange ///< range of the name token, invalid if positional.
        pub var ty:         *Type            = unset_ptr<Type>() ///< the type argument.
    }

    /// a single component in the type path.
    pub struct ChainSegment {
        pub var name: *NamedIdentExpr = unset_ptr<NamedIdentExpr>() ///< the identifier for this segment.
        pub var generic_args:  FrozenList<GenericArg> ///< generic arguments, empty if non-generic.
        pub var resolved_type: *Type?                 ///< resolved type after sema, null before.
        pub var resolved_decl: *Decl?                 ///< resolved declaration (TypeAlias, Class,
        ///  Enum, etc.).
        pub var range:    SourceRange      ///< range covering the separator and segment.
        pub var sep:      SegmentSeparator ///< operator used to reach this segment.
        pub var seg_kind: SegmentKind      ///< semantic role of this segment.
    }

    pub var segments: FrozenList<Self::ChainSegment>

    /// A list was written on `seg`, `<>` included: generic_args alone
    /// misses the empty one, which a name taking no arguments refuses too.
    pub static fn seg_has_arg_list(seg: *Self::ChainSegment) -> bool {
        return seg->seg_kind == Self::SegmentKind::GenericApp || !seg->generic_args.is_empty()
    }

    /// allocates a new ChainType from a temporary vector of segments.
    pub static fn create(ctx: *ASTContext, range: SourceRange) -> *ChainType {
        var *node = unsafe (ctx->alloc<ChainType>() as *ChainType)
        node->kind  = TypeKind::ChainType
        node->range = range
        node->init_annotations(&ctx->ast_alloc)
        node->init_spans(&ctx->ast_alloc)
        return node
    }

    /// creates a ChainType node tagged as a RecoveryType for error
    /// resilience.
    pub static fn create_error(ctx: *ASTContext, range: SourceRange) -> *ChainType {
        var *node = unsafe (ctx->alloc<ChainType>() as *ChainType)
        node->kind          = TypeKind::RecoveryType
        node->recovery_kind = TypeKind::ChainType
        node->range         = range
        node->init_annotations(&ctx->ast_alloc)
        node->init_spans(&ctx->ast_alloc)
        return node
    }

    /* OVERRIDE */
    static fn classof(ptr: *const Type) -> bool {
        return ptr->kind == TypeKind::ChainType
    }

    /* OVERRIDE */
    static fn type_kind() -> TypeKind {
        return TypeKind::ChainType
    }

    fn get_segments(self) -> FrozenList<Self::ChainSegment> {
        return self.segments
    }

    fn size(self) -> usize {
        return self.segments.size()
    }

    pub fn last(self) -> *Self::ChainSegment? {
        if self.segments.is_empty() {
            return null
        }

        return self.segments.get(self.segments.size() - 1)
    }

    fn first(self) -> *Self::ChainSegment? {
        if self.segments.is_empty() {
            return null
        }

        return self.segments.get(0)
    }

    /// returns true if the chain starts with a leading `::`.
    pub fn accesses_global_scope(self) -> bool {
        if self.segments.is_empty() {
            return false
        }

        return self.segments[0].sep == Self::SegmentSeparator::ColonColon
    }

    /// returns true if any segment carries generic arguments.
    pub fn has_generic_args(self) -> bool {
        return self.segments.any(
            fn(x: unsafe *Self::ChainSegment) -> bool {
                return !x->generic_args.is_empty()
            },
        )
    }

    /// returns true if any segment is marked dependent.
    fn has_dependent_segments(self) -> bool {
        return self.segments.any(
            fn(x: unsafe *Self::ChainSegment) -> bool {
                return x->seg_kind == Self::SegmentKind::Dependent
            },
        )
    }

    /// returns true if this is a single unqualified name with no
    /// generics (e.g., just `i32` or `Foo`). fast path for sema.
    pub fn is_simple(self) -> bool {
        return self.segments.size() == 1
            && self.segments[0].sep == Self::SegmentSeparator::None
            && self.segments[0].generic_args.is_empty()
    }

    /// The name when this is a bare `T`: is_simple, and no `const` or other
    /// flag on it (`const P` is a pattern over `P`, not `P`). Null for
    /// anything structured.
    pub fn bare_name(self) -> *NamedIdentExpr? {
        if !self.is_simple() || !self.flags.empty() {
            return &null
        }

        return self.segments[0].name
    }

    /// returns true if this is a single name with generic args
    /// (e.g., `Vec<i32>`). replaces GenericInstanceType check.
    fn is_generic_instance(self) -> bool {
        return self.segments.size() == 1
            && self.segments[0].sep == Self::SegmentSeparator::None
            && !self.segments[0].generic_args.is_empty()
    }

    /// returns the identifier of the final segment.
    /// this is the actual type name in most resolution paths.
    pub fn trailing_name(self) -> *NamedIdentExpr? {
        var *seg? = self.last()
        if seg == null {
            return &null
        }

        return seg->name
    }
}
