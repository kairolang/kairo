/// --- The Kairo Project ------------------------ Optimize/EnumLayout.k --- ///
///
/// An ADT enum gets the record C++ sees: a tag, its payloads in an
/// anonymous union, a constructor per variant, and the special
/// members its payloads allow.
///
///   \detail
///     Every ADT pattern gets one StructDecl, EnumDecl::adt_layout, which
///     InterfaceEmitter writes under the enum's own name and template head
///     in place of an `enum class`. For `enum <T> Opt { Some { v: T }, None }`:
///
///       template <class T> struct Opt {
///           enum class __kairo_Tag : u8 { Some, None };
///           struct __kairo_Some_t { <placement operator new>  T v; };
///           __kairo_Tag __kairo_tag;
///           union { __kairo_Some_t __kairo_Some; };
///           static constexpr bool __kairo_trivial_copy = __is_trivially_copyable(__kairo_Some_t);
///           ...                                       // four more flags
///           Opt(::__kairo_adt_variant<0>, T v) noexcept requires (<T trivial>)   // AdtCtorForm
///               : __kairo_tag(__kairo_Tag::Some), __kairo_Some{static_cast<T&&>(v)} {}
///           template <class F> Opt(::__kairo_adt_variant<0>, F&& f) noexcept
///               : __kairo_tag(__kairo_Tag::Some), __kairo_Some(static_cast<F&&>(f)()) {}
///           Opt(::__kairo_adt_variant<1>) noexcept : __kairo_tag(__kairo_Tag::None) {}
///           Opt(const Opt&) requires __kairo_trivial_copy = default;
///           Opt(const Opt& o) requires (!__kairo_trivial_copy && __kairo_copyable)
///               : __kairo_tag(o.__kairo_tag) { __kairo_construct_from(o); }
///           Opt(const Opt&) requires (!__kairo_trivial_copy && !__kairo_copyable) = delete;
///           ...                                       // move, both assignments, destructor
///       private:
///           void __kairo_destroy() noexcept;          // a switch on the tag
///           template <class O> void __kairo_construct_from(O&& o);
///       };
///
///     The tag enum has no discriminants: a tag is its variant's position,
///     which is what MatchLowering switches on. A variant with no payload
///     gets no struct and no union member, and its adt_member stays null.
///     A payload struct's fields are the variant's own payload FieldDecls,
///     not copies: PatternCompilation's occurrences and MatchLowering's
///     `s.__kairo_<V>.<field>` chains name those decls, and that identity is
///     what makes a match read the union member. Every minted decl belongs
///     to the enum (its semantic_dc), because to C++ the record IS the
///     enum. Nothing is retargeted: every RecordType keeps naming the
///     EnumDecl, and codegen reaches the record only through adt_layout.
///
///   \par The special members
///     A generic ADT cannot know what its payloads allow until clang
///     instantiates it, so it declares all three forms of each special
///     member (defaulted, with a body, or deleted) and constraints on the
///     five flags select exactly one. A non-generic ADT declares only the
///     form its lifecycle facts (ClassLifecycle) select, and has no flags:
///
///       trivially copyable   copy, move and both assignments defaulted
///       COPY                 copy and move with a body
///       MOVE                 move with a body, copy deleted
///       NON_TRANSFER         copy and move deleted
///
///     Each assignment takes its constructor's form; a body destroys the
///     old payload and builds the new one, and does nothing on
///     self-assignment. The destructor is defaulted when trivial, a body
///     when destructible, deleted otherwise.
///
///   \par The tag
///     The enum's `derives` type, else u8 (u16 past 256 variants): the tag
///     sits before the union, so each byte past what it needs is padding a
///     small payload pays. Its values are the variant positions, dense, in
///     declaration order: the match switch and its jump table index by them.
///
///   \par The tag in the common prefix
///     A non-generic ADT that is not niche-filled, whose payload fields are
///     all builtins, pointers or plain enums (_prefix_ok), keeps its tag in
///     its payloads instead of beside them: each payload struct starts with
///     `__kairo_Tag __kairo_tag`, the union gains a first member `__kairo_t`
///     holding only that tag, and the tag is read as `x.__kairo_t.__kairo_tag`
///     (EnumDecl::adt_tag_member / adt_prefix_tag). Every payload struct is
///     standard-layout, so the common-initial-sequence rule defines that
///     read whichever payload is live, and the payload's padding absorbs
///     the tag (`{u8, u16} | {u8}` is 4 bytes, not 6). Its fields are
///     trivial, so the special members are the defaulted ones and no
///     helper switches on a tag that isn't a member of its own.
///     A generic ADT keeps the external tag: whether its payloads are
///     standard-layout is per instance.
///
///   \par Niche layout
///     An ADT with exactly one payload variant, whose payload is one field,
///     beside at least one dataless variant, is niche-shaped
///     (EnumDecl::adt_niche_shape). It is laid out with no tag when the
///     field has at least as many invalid bit patterns as there are dataless
///     variants (EnumLayoutQuery::_field_niche: a `bool`'s bytes past 1, a
///     pointer's null, a dense plain enum's or a tagged ADT's spare tag
///     values, what a niche-filled ADT leaves) and is trivially copied and
///     destroyed, so every special member stays the defaulted one. Dataless
///     variant j (in declaration order) is the field's pattern j. For
///     `Opt<*Foo>` that is `__kairo_Some.v == nullptr` for None, and
///     `sizeof` is a pointer's. The payload struct is the record's one
///     member, except over a `bool`, where a union lays a byte on it, so
///     that no `bool` is read where a pattern is stored.
///
///     A non-generic ADT is decided here (EnumDecl::adt_niche). A generic
///     one cannot be: Sema does not see every instance (a generic body's are
///     clang's), so InterfaceEmitter writes the niche-filled record as a
///     partial specialization constrained on the same rule, over the
///     `__kairo_niche<T>` trait, and C++ picks per instance: the same pick
///     in every TU and C++ host. EnumLayoutQuery predicts it to read and
///     test values directly; where it cannot (a dependent type, facts only
///     an instance has) it asks `__kairo_which()`, which both forms answer.
///     sweep() records each instance's predicted shape and size, and the
///     static_asserts beside its instantiation make a wrong prediction a
///     compile error.
///
///   \par Roles, not bodies
///     None of these members has a Kairo spelling: a forwarding reference,
///     a union member initialized from a prvalue, placement new into a union
///     member, a constraint over a C++ type trait. So each is a FunctionDecl
///     with no Kairo body, marked with its adt_role and adt_form, and
///     InterfaceEmitter renders the C++ from those. The constraints are C++
///     mechanics, not Kairo constraints: no role function has a
///     requires_clause.
///
///   Phase: LOWER, before every body rewrite: every later pass and EmitPlan
///   must see the record's members (MatchLowering reads adt_tag_field and
///   adt_member, OperatorLowering adt_tag_field). It touches no body, so its
///   place beside
///   VariantInitLowering, which reads nothing it builds, is free.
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
ffi "c++" import "clang/AST/DeclCXX.h" // the layout twins' QualType (foreign mode)
ffi "c++" import "clang/AST/Type.h"
ffi "c++" import "llvm/ADT/DenseMap.h"
ffi "c++" import "llvm/ADT/SmallVector.h"

import AST::ASTSupport::{
    FrozenList,
    create_empty_frozen_list,
}
import AST::AttrFacts::AttrFacts
import AST::Context::DeclContext::DeclContext
import AST::Context::InstantiationRegistry::{
    InstanceEntry,
    InstanceLatch,
}
import AST::Context::TranslationUnit::TranslationUnit
import AST::DeclFacts::{
    adt_expansion_at,
    adt_pack_param,
    adt_pack_variant,
    adt_variant_at,
    adt_variant_pos,
    decl_fields,
    decl_generic_params,
    decl_has_ffi_linkage,
    decl_is_ctor_of,
    decl_is_imported,
    decl_is_instance,
    decl_layout,
    decl_methods,
    decl_name,
    decl_pattern,
    decl_requires_clause,
    decl_spec_kind,
    decl_stored_fields,
    decl_type_owner,
    field_list_init_refused,
    field_zero_by_default,
    variant_stored_payload,
    visibility_decl,
}
import AST::EnumNiche::{
    adt_declared_tag_kind,
    adt_first_spare_tag,
    adt_niche_dataless,
    adt_niche_pattern_of,
    adt_niche_payload_variant,
    adt_tag_kind,
    adt_tag_niche_count,
    enum_niche_count,
    enum_niche_kind,
    niche_bool_count,
    niche_is_bool,
    plain_enum_storage,
}
import AST::Kind::DeclKind::to_string
import AST::Kind::TypeKind::TypeKind
import AST::LangItems::{
    LangAttrs,
    LowerTargets,
    PreambleHelper,
    WellKnownType,
    to_string,
}
import AST::Mixin::Annotation::VisibilityKind
import AST::Node::Base::{
    Decl,
    Expr,
    Type,
}
import AST::Node::CanonicalNodes::{
    BuiltinKind,
    BuiltinType,
    LaneVectorType,
    RecordType,
    canon_has_atomic,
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
    AnonInitializerExpr,
    BinaryOperatorExpr,
    CallExpr,
    CastMode,
    NamedInitializerExpr,
    OffsetOfExpr,
    PanicOp,
    PanicOpExpr,
    ParenExpr,
    TypeCastExpr,
    UnaryOperatorExpr,
    VariantInitExpr,
}
import AST::Node::PrimaryExpressions::{
    BooleanLiteralExpr,
    ChainExpr,
    CharacterLiteralExpr,
    FloatingLiteralExpr,
    IntegerLiteralExpr,
    NamedIdentExpr,
    NullLiteralExpr,
}
import AST::Node::Types::{
    FixedArrayType,
    FunctionPointerType,
    GenericParamType,
    NullableType,
    PointerType,
}
import AST::ParamMode::ParamMode
import AST::VisibilityFacts::{
    default_visibility_of,
    tu_module_dir,
}
import AST::Visitor::ASTWriter::{
    ASTWriter,
    ListBuilder,
}
import AST::ZeroSized::{
    ZstFieldForm,
    adt_payloads_zero_sized,
    adt_zero_sized,
    decl_methods_have_vtable,
    zst_field_form,
    zst_record_eligible,
}
import Codegen::Spell::Spell::{
    Speller,
    vis_internal,
    vis_none,
    vis_priv,
    vis_prot,
    vis_pub,
}
import Diagnostic::Code::DiagCode
import Diagnostic::Registry::DiagID
import Interop::Clang::HeaderSet::HeaderSet
import Location::SourceRange::SourceRange
import Native::Thread::sema_mint_rank
import Optimize::FieldOrder::{
    field_barrier,
    field_free,
    field_order_declared,
    field_order_pick,
    field_order_size,
}
import Sema::Check::ClassLifecycle::{
    LifecycleCategory,
    LifecycleTri,
    lifecycle_of,
    lifecycle_open,
    lifecycle_tri,
}
import Sema::Foreign::TypeExport::TypeExport
import Sema::Lower::LowerStep::LowerStep
import Sema::Lower::LowerSynth::LowerSynth
import Sema::Resolve::NameLookup::NameLookup
import Sema::SemaContext::{
    SemaContext,
    SemaPhase,
}
import Sema::SemaDump::sema_dump_decl_name
import Sema::Type::PanicSets::PanicSets
import Sema::Type::Substitution::Substitution
import Sema::Type::TypeUtil::TypeUtil
import Support::NullAddr::is_null_addr
import Support::NullAddr::unset_ptr
import Token::Token::Token
import Token::TokenKind::TokenKind
import std

/// How an ADT value is laid out at one type (EnumLayoutQuery::shape_at).
///   Tagged  a tag field and a payload union: the tag is read directly.
///   Niche   no tag (EnumLayoutLowering's header, "Niche layout"): a
///           dataless variant is a value the payload's one field never
///           holds, so a test compares that field against it.
///   Opaque  a generic ADT whose instance C++ lays out (a dependent type,
///           or one whose facts Sema cannot settle): the value is asked
///           through `__kairo_which()`, which both layouts answer.
pub enum AdtShape derives u8 {
    Tagged = 0,
    Niche,
    Opaque,
}

/// How a record stores its fields (EnumLayoutQuery::field_plan).
///   fields     its per-object fields, in declaration order
///   order      the positions of `fields` in the order stored
///   reordered  `order` is not declaration order
///   quiet      Declarations::fields_quiet holds for the record
///   sized      `size` and `align` are known from the declarations alone
pub class FieldPlan {
    pub var fields:    [*Declarations::FieldDecl]
    pub var order:     [usize]
    pub var reordered: bool                       = false
    pub var quiet:     bool                       = false
    pub var sized:     bool                       = false
    pub var size:      u64                        = 0
    pub var align:     u64                        = 1

    fn FieldPlan(self) = default
}

/// A record's layout as EnumLayoutQuery::record_walk / instance_walk saw
/// it: its per-object `fields`, `offs` each one's offset (same index), and
/// the first stored field the backend puts elsewhere. The backend's member
/// for a zero-sized field is `[[no_unique_address]]`, so it never moves the
/// next field; the layout rule rounds the offset up to the zero-sized
/// field's alignment and the next field follows from there. A stored field
/// past such a run gets an alignment stamp (ZstLowering) that moves it:
///   need     per field, the alignment a record Sema lays out stamps on it
///            (FieldDecl::zst_next_align), 0 none; such a record never skews
///   pattern  set by instance_walk: the backend form is the generic
///            pattern's stamp (zst_run_before), the same for every instance
///   skewed   index of a stored field no stamp places, usize::MAX when none
///   zst      index of the widest zero-sized field before it, the one that
///            moved it; `zst_align` its alignment
///   backend  where the backend puts `fields[skewed]`
pub class ZstWalk {
    pub var fields:    [*Declarations::FieldDecl]
    pub var offs:      [u64]
    pub var need:      [u64]
    pub var pattern:   bool                       = false
    pub var skewed:    usize                      = usize::MAX
    pub var zst:       usize                      = usize::MAX
    pub var zst_align: u64                        = 0
    pub var backend:   u64                        = 0

    pub fn ZstWalk(self) = default
}

/// One layout-twin query's memo (EnumLayoutQuery::_twin_record): each
/// canonical record type's twin and its POD-uncertainty, so a type named
/// twice in one class (a base and a field) is one clang record, as it is
/// one class in the emitted C++. Never kept past the query.
///   pack    the record whose twin's fields each carry `packed` themselves;
///           null for a twin as the class is emitted
///   wide    a tuple has a twin too, and a record with a bit-field is a blob of
///           the size the compiler gives it
pub class TwinMemo {
    pub var keys: [*Type]
    pub var qs:   [clang::QualType]
    pub var unc:  [u8]
    pub var pack: *Type?            = null
    pub var wide: bool              = false

    fn TwinMemo(self) = default
}

/// A record as clang lays it out: its size, its alignment, and its fields'
/// offsets in bits
pub class TwinLayout {
    pub var size:  u64   = 0
    pub var align: u64   = 0
    pub var offs:  [u64]

    pub fn TwinLayout(self) = default

    pub fn same(const self, const o: Self) -> bool {
        return self.size == o.size && self.align == o.align && self.offs == o.offs
    }
}

/// The field `f` is not public to C++: code outside its record cannot
/// name it (`offsetof` at namespace scope, a static_assert).
pub fn cxx_hidden_field(f: *Declarations::FieldDecl) -> bool {
    return !f->is_public()
        && (f->has_visibility() || default_visibility_of(f) != VisibilityKind::Public)
}

/// The position in `fields` of each field of `stored` found there, in the
/// order of `stored`.
pub fn stored_positions(const fields: [*Declarations::FieldDecl],
                        stored:       FrozenList<*Declarations::FieldDecl>) -> [usize] {
    var at: llvm::DenseMap<*Declarations::FieldDecl, usize>
    for var k: usize = 0; k < fields.size(); ++k {
        at.try_emplace(fields[k], k)
    }

    var out: [usize]
    for var i: usize = 0; i < stored.size(); ++i {
        var it = at.find(unsafe (stored[i] as unsafe *Declarations::FieldDecl))
        if it != at.end() {
            out.push(it->second)
        }
    }

    return out
}

/// "No answer": a niche count that depends on what only C++ instantiates.
pub fn niche_unknown() -> u64 {
    return ~(0 as u64)
}

/// The layout's query surface: every pass that reads or tests an ADT value
/// goes through it, and none spells the layout itself. The layout is not
/// uniform: the tag's width, its values and whether there is a tag at
/// all are this file's decisions, so a consumer that wrote
/// `x.__kairo_tag` or `x.__kairo_<V>.f` by hand would be right only for
/// the shape it was written against. Every answer is for the value's own
/// type (`x->type_`): a generic ADT's instances need not share a shape.
///
///   tag_read(x)              the discriminant as stored, typed as the tag
///                            enum; null when the layout has no tag
///   tag_value(t, V)          the discriminant V is stored as at type t
///   variant_test(x, V)       bool: "x holds V"
///   payload_ref(x, V)        lvalue of V's payload struct
///   field_ref(x, V, f)       lvalue of one payload field
///   variant_of(x)            the variant x holds: tag_read, else which()
///   same_variant(a, b)       bool: an ADT's built-in `==` (no `op ==`)
///   is_exhaustive_dense(E)   tags are 0..N-1 in declaration order, so a
///                            switch or a table over them is complete
///   niche_of(T)              how many bit patterns T never holds (spec
///                            ENUMLAYOUT §5.1), the layout engine's input
///
/// Construction is the VariantInitExpr VariantInitLowering builds; how it
/// is rendered is read off the variant's facts by EmitIR, so no lowering
/// spells a constructor either.
///
/// Consumers: MatchLowering, OperatorLowering (an ADT's `==`), and
/// PanicLowering when it lands. The Null lang item's surface
/// (`is_null()`, `__value()`, its constructors) is layout-independent by
/// construction and is named through SemaContext::nullable_member.
pub class EnumLayoutQuery {
    pub var  sc:    *SemaContext = unset_ptr<SemaContext>()
    priv var tu:    TypeUtil
    priv var synth: LowerSynth

    /// Off for the compiler, on for a tool (kals' hover): size_of also
    /// answers from what clang already decided and mono already filled --
    /// an imported record's ForeignLayout (DeclImport::_layout, clang's
    /// getASTRecordLayout, on a filled template instance's shell too), an
    /// imported enum's integer type, and a filled Kairo generic instance
    /// laid out by the same rule as its pattern. Off, nothing changes for
    /// the compiler's readers: a declaration-scope `eval if` still refuses
    /// a C++ layout, and no ADT instance's static_assert depends on one.
    /// (One twin is asked in both modes: a `@packed` record with a record
    /// member, _compiler_needs_twin, which no plain rule gets right.)
    /// Read only after the TU's lowerings and mono (on_lowered), on the
    /// driver thread, as CopyMoveLowering reads the triviality bits.
    pub var foreign: bool = false
    /// size_of answers a Kairo generic instance outside foreign mode too
    /// (_instance_layout), and path_offset steps through one: the type
    /// form of `offsetof` and a wrapped field's offset (ZstLowering) read
    /// the same layout the backend is pinned to (ZeroSizedTypes, layout).
    pub var instances: bool = false

    fn EnumLayoutQuery(self) { }

    pub fn EnumLayoutQuery(self, sc: *SemaContext) {
        self.sc    = sc
        self.tu    = TypeUtil(sc)
        self.synth = LowerSynth(sc)
    }

    /// The ADT pattern behind the value type `t` (an instance answers its
    /// pattern: an instance shares its pattern's record), or null.
    fn adt_of(self, t: *Type?) -> *Declarations::EnumDecl? {
        if t == &null {
            return &null
        }

        var *d? = self.tu.record_decl(self.tu.as_value(t))
        if d == &null {
            return &null
        }

        var *en? = dyn_cast_if_present<Declarations::EnumDecl>(
            self.tu.pattern_of(d),
        )

        if en == &null || !en->is_adt {
            return &null
        }

        return en
    }

    /// A payload field's type at an instance of `en` with arguments `args`:
    /// a parameter of the enum's is its argument, a type that names none is
    /// itself, and a pointer is a pointer whatever it points at, which is
    /// all a layout question asks of one. Null for anything else built from
    /// a parameter: the question has no answer before C++ instantiates it.
    fn field_type_at(self,
                     en:         *Declarations::EnumDecl?,
                     const args: FrozenList<*Type>,
                     ft:         *Type?) -> *Type? {
        return self._type_at(en, args, ft)
    }

    /// field_type_at for any generic record `owner` (TypeUtil::type_at).
    priv fn _type_at(self, owner_d: *Decl?, const args: FrozenList<*Type>, ft: *Type?) -> *Type? {
        return self.tu.type_at(owner_d, args, ft)
    }

    /// EnumLayoutLowering built `en`'s record: every query below has an
    /// answer.
    pub fn has_layout(self, en: *Declarations::EnumDecl?) -> bool {
        return en != &null && en->is_adt && en->adt_layout != &null
    }

    /// Whether variant `index` has a payload to read. Every `index`
    /// below is EXPANDED (adt_variant_at): a variant's position, or for
    /// element k of the pack-expanded variant at position p, p + k: its
    /// tag. Without a pack-expanded variant the two are the same.
    pub fn has_payload(self, en: *Declarations::EnumDecl?, index: u32) -> bool {
        var *v? = adt_variant_at(en, index as usize)
        return v != &null && v->adt_member != &null
    }

    /// Tags are the positions `0..N-1`: a switch over them is complete and
    /// clang can index a table by them. Not with explicit tag values.
    fn is_exhaustive_dense(self, en: *Declarations::EnumDecl) -> bool {
        return self.has_layout(en) && !en->adt_explicit_tags
    }

    /// The discriminant variant `index` is stored as in a value of type
    /// `t`: an ordinary variant's position; element k of a pack-expanded
    /// variant, the variant's position plus k, or under type-id tags
    /// (AdtLayoutKnobs, the Panic lang item) the panic type id of the
    /// element's type at `t` (PanicSets). InterfaceEmitter's constructor
    /// and destroy / copy helpers store and read the same values: this is
    /// the one rule, and `t` must be concrete for an element's.
    fn tag_value(self, t: *Type?, en: *Declarations::EnumDecl, index: u32) -> u64 {
        var *v? = adt_variant_at(en, index as usize)
        if v == &null {
            kairo::std::ice_fail(
                "EnumLayoutQuery: tag_value past the last variant",
            )
        }

        var k = adt_expansion_at(en, index as usize)
        if k < 0 {
            return v->adt_tag_value
        }

        if !en->adt_explicit_tags {
            return v->adt_tag_value + (k as u64)
        }

        var args = self.tu.record_args(self.tu.as_value(t))
        var p    = adt_pack_param(en)
        if p == usize::MAX || p + (k as usize) >= args.size() {
            kairo::std::ice_fail(
                "EnumLayoutQuery: a type-id tag at a type without that element; the test reads a dependent instance",
            )
        }

        var id = PanicSets(self.sc).type_id(args[p + (k as usize)])
        if id == (0 as u32) {
            kairo::std::ice_fail(
                "EnumLayoutQuery: a type-id-tagged element whose type has no id; a dependent instance reached a test",
            )
        }

        return id
    }

    /// Where every payload of a value of type `t` starts, for an ADT
    /// whose union a lang item aligns (AdtLayoutKnobs::union_floor):
    /// `max(floor, alignof(payloads))`, which is also the union's own
    /// alignment, so the tag word before it never moves it further. The
    /// C++ record states the same as `__kairo_payload_offset`. False when
    /// a payload's alignment is not known here.
    fn payload_offset(self, t: *Type, off: *u64) -> bool {
        var sz:  u64 = 0
        var al:  u64 = 0
        var *en?     = self.adt_of(t)
        if en == &null || en->adt_union_align == 0 {
            return false
        }

        if !self.size_of(t, &sz, &al) {
            return false
        }

        *off = al
        return true
    }

    /// # shape

    /// The layout of ADT values of type `t`. A non-generic ADT's is its
    /// declaration's. A generic one's is per instance and C++ picks it
    /// (InterfaceEmitter's constrained specialization); this predicts the
    /// pick from the same facts, and says Opaque where it cannot.
    fn shape_at(self, t: *Type?) -> AdtShape {
        var *en? = self.adt_of(t)
        if en == &null || !en->adt_niche_shape {
            return AdtShape::Tagged
        }

        if en->generic_params.size() == 0 {
            return if (en->adt_niche) => (AdtShape::Niche) else => AdtShape::Tagged
        }

        var *v? = self.tu.as_value(t)
        if v == &null || v->is_dependent() || v->is_instantiation_dependent() {
            return AdtShape::Opaque
        }

        var args = self.tu.record_args(v)
        var *pv  = en->variants[adt_niche_payload_variant(en) as usize]
        var *ft? = self.field_type_at(en, args, pv->payload[0]->type_)
        if ft == &null {
            return AdtShape::Opaque
        }

        var verdict = self.niche_verdict(en, ft)
        if verdict == LifecycleTri::Unknown {
            return AdtShape::Opaque
        }

        return if (verdict == LifecycleTri::Yes) => (AdtShape::Niche) else => AdtShape::Tagged
    }

    /// The instance of an adt_zst_spec ADT at `args` takes C++'s zero-sized
    /// specialization (InterfaceEmitter): its one payload field is
    /// zero-sized there and the niche form was not picked, which the caller
    /// (size_of, past the Niche shape) has already ruled out.
    priv fn _zst_spec_at(self, en: *Declarations::EnumDecl, const args: FrozenList<*Type>) -> bool {
        if !en->adt_zst_spec || !en->adt_niche_shape {
            return false
        }

        var *pv  = en->variants[adt_niche_payload_variant(en) as usize]
        var *ft? = self.field_type_at(en, args, pv->payload[0]->type_)
        return ft != &null && self.is_zero_sized(ft)
    }

    /// Whether a niche-shaped `en` whose one payload field has type `ft`
    /// is laid out niche-filled, or Unknown. The rule (spec
    /// ENUMLAYOUT §5.2): the field holds a niche of at least as many
    /// patterns as there are dataless variants, and is trivially copied and
    /// destroyed, which keeps every special member trivial. InterfaceEmitter
    /// writes C++'s side of it as the specialization's constraint.
    fn niche_verdict(self, en: *Declarations::EnumDecl?, ft: *Type?) -> LifecycleTri {
        var n = self._field_niche(ft)
        if n == niche_unknown() {
            return LifecycleTri::Unknown
        }

        if n < adt_niche_dataless(unwrap!(en)) {
            return LifecycleTri::No
        }

        return self.trivial(ft)
    }

    /// The patterns a niche-filled record can put in its field of type
    /// `ft`: niche_of's, except for a `bool`, which the record stores in a
    /// byte of its own (EnumNiche::niche_is_bool).
    priv fn _field_niche(self, ft: *Type?) -> u64 {
        return if (niche_is_bool(ft)) => (niche_bool_count()) else => self.niche_of(ft)
    }

    /// A niche-filled value of type `t` keeps its patterns in a `bool`'s
    /// byte, itself or through the niche-filled ADTs it nests. No Kairo
    /// lvalue may read that byte, so such a value answers `__kairo_which()`.
    priv fn _bool_niche(self, t: *Type?) -> bool {
        if niche_is_bool(t) {
            return true
        }

        if t == &null || t->canonical == &null {
            return false
        }

        var *c? = canon_unqual(t->canonical)
        if isa_and_present<NullableType>(c) {
            var *inner = cast<NullableType>(unwrap!(c))->inner
            return self.niche_verdict(self.sc->nullable_enum(), inner) == LifecycleTri::Yes
                && self._bool_niche(inner)
        }

        var *en? = self.adt_of(t)
        return en != &null
            && self.shape_at(t) == AdtShape::Niche
            && self._bool_niche(self._niche_field_type(self.tu.as_value(t), en))
    }

    /// # niche_of

    /// How many bit patterns a value of type `t` never holds, as the C++
    /// trait `__kairo_niche<T>` counts them (InterfaceEmitter), or
    /// niche_unknown(). v1 rows (spec ENUMLAYOUT §5.1):
    ///
    ///   a pointer                              1: null
    ///   a plain enum with values 0..N-1        the rest of its word
    ///   a tagged ADT                           the tag values past its N
    ///   a niche-filled ADT                     its field's, less the
    ///                                          patterns its dataless use
    ///   anything else                          none
    ///
    /// `bool` is not a row: a C++ `bool` cannot hold 2. A niche-filled
    /// record whose field is one stores a byte instead (_field_niche), so
    /// that record, a `bool?` among them, has the byte's spare values. A
    /// record's first niche-bearing field (the
    /// spec's struct row) is answered by niche_of_record, which no layout
    /// reads yet: C++ can only build a record holding a pattern by
    /// aggregate initialization, which most Kairo records do not allow.
    fn niche_of(self, t: *Type?) -> u64 {
        if t == &null || t->canonical == &null {
            return niche_unknown()
        }

        var *c? = canon_unqual(t->canonical)
        if c == &null {
            return niche_unknown()
        }

        if isa<NullableType>(c) {
            // Read through the lang item, not the lowered record: an ADT
            // laid out before NullableTypeLowering asks this of a `T?` field.
            var *nd? = self.sc->nullable_enum()
            if !self.has_layout(nd) {
                return niche_unknown()
            }

            var *inner = cast<NullableType>(c)->inner
            var v      = self.niche_verdict(nd, inner)
            if v == LifecycleTri::Unknown {
                return niche_unknown()
            }

            if v == LifecycleTri::No {
                return adt_tag_niche_count(unwrap!(nd))
            }

            var n    = self._field_niche(inner)
            var used = adt_niche_dataless(unwrap!(nd))
            return if (n > used) => (n - used) else => 0
        }

        if isa<PointerType>(c) {
            return 1
        }

        if isa<FunctionPointerType>(c) {
            // A raw pointer's null is free; a `fn` value is a record.
            return if (cast<FunctionPointerType>(c)->is_unprototyped
                       || cast<FunctionPointerType>(c)->is_raw) => (1)
                   else => 0
        }

        if isa<RecordType>(c) {
            if c->is_dependent() || c->is_instantiation_dependent() {
                return niche_unknown()
            }

            var *d?  = self.tu.pattern_of(cast<RecordType>(c)->decl)
            var *en? = dyn_cast_if_present<Declarations::EnumDecl>(d)
            if en == &null {
                return 0
            }

            // A plain enum: the values past a closed one's variants; none for
            // an `@open` one, which `as` may fill with any value (EnumNiche).
            if !en->is_adt {
                return enum_niche_count(en)
            }

            if !self.has_layout(en) {
                return niche_unknown()
            }

            match self.shape_at(c) {
                case AdtShape::Tagged {
                    return adt_tag_niche_count(en)
                } case AdtShape::Niche {
                    var *inner? = self._niche_field_type(c, en)
                    var n       = self._field_niche(inner)
                    if n == niche_unknown() {
                        return n
                    }

                    var used = adt_niche_dataless(en)
                    return if (n > used) => (n - used) else => 0
                } default {
                    0
                }
            }

            return niche_unknown()
        }

        if c->is_dependent() || c->is_instantiation_dependent() {
            return niche_unknown()
        }

        return 0
    }

    /// The spec's struct row, answered but read by no layout (niche_of): a
    /// record's first field with a niche, at that field.
    fn niche_of_record(self, t: *Type?) -> u64 {
        var n = self.niche_of(t)
        if n != 0 {
            return n
        }

        var *d?  = self.tu.record_decl(self.tu.as_value(t))
        var *sd? = dyn_cast_if_present<Declarations::StructDecl>(d)
        if sd == &null {
            return 0
        }

        for var i: usize = 0; i < sd->fields.size(); ++i {
            var *f = sd->fields[i]
            if is_null_addr(f) || f->storage == Declarations::StorageClass::Eval {
                continue
            }

            var k = self.niche_of_record(f->type_)
            if k != 0 {
                return k
            }
        }

        return 0
    }

    /// A niche-filled ADT type `c`'s one payload field type.
    priv fn _niche_field_type(self, c: *Type?, en: *Declarations::EnumDecl) -> *Type? {
        var *pv = en->variants[adt_niche_payload_variant(en) as usize]
        if en->generic_params.size() == 0 {
            return pv->payload[0]->type_
        }

        var args = self.tu.record_args(c)
        return self.field_type_at(en, args, pv->payload[0]->type_)
    }

    /// `t` is trivially copied and destroyed, or Unknown. Read off
    /// the structure for what C++ decides by the structure (an ADT is
    /// trivial exactly when its payloads are: its special members are
    /// defaulted then), off ClassLifecycle for a record.
    pub fn trivial(self, t: *Type?) -> LifecycleTri {
        if t == &null || t->canonical == &null {
            return LifecycleTri::Unknown
        }

        var *c? = canon_unqual(t->canonical)
        if c == &null {
            return LifecycleTri::Unknown
        }

        if isa<NullableType>(c) {
            return self.trivial(cast<NullableType>(c)->inner)
        }

        if isa<BuiltinType>(c) || isa<PointerType>(c) {
            return LifecycleTri::Yes
        }

        if isa<FunctionPointerType>(c) {
            return lifecycle_tri(
                cast<FunctionPointerType>(c)->is_unprototyped
                    || cast<FunctionPointerType>(c)->is_raw,
            )
        }

        if isa<FixedArrayType>(c) {
            return self.trivial(cast<FixedArrayType>(c)->element)
        }

        if c->is_dependent() || c->is_instantiation_dependent() {
            return LifecycleTri::Unknown
        }

        if isa<RecordType>(c) {
            var *d?  = self.tu.pattern_of(cast<RecordType>(c)->decl)
            var *en? = dyn_cast_if_present<Declarations::EnumDecl>(d)
            if en != &null && !en->is_adt {
                return LifecycleTri::Yes
            }

            if en != &null && en->generic_params.size() > 0 {
                var args = self.tu.record_args(c)
                for var i: usize = 0; i < en->variants.size(); ++i {
                    var *v = en->variants[i]
                    for var j: usize = 0; j < v->payload.size(); ++j {
                        var *ft? = self.field_type_at(
                            en,
                            args,
                            v->payload[j]->type_,
                        )

                        if ft == &null {
                            return LifecycleTri::Unknown
                        }

                        var k = self.trivial(ft)
                        if k != LifecycleTri::Yes {
                            return k
                        }
                    }
                }

                return LifecycleTri::Yes
            }
        }

        var f = lifecycle_of(self.sc)->facts_of_type(c)
        if f.trivially_copyable == LifecycleTri::Unknown
            || f.trivial_dtor == LifecycleTri::Unknown {
            return LifecycleTri::Unknown
        }

        return lifecycle_tri(
            f.trivially_copyable == LifecycleTri::Yes && f.trivial_dtor == LifecycleTri::Yes,
        )
    }

    /// `t` occupies no storage (TypeUtil::is_zero_sized).
    pub fn is_zero_sized(self, t: *Type?) -> bool {
        return self.tu.is_zero_sized(t)
    }

    /// The size and alignment in bytes of a value of type `t`, for the
    /// types whose layout is plain arithmetic: builtins, pointers, plain
    /// enums, and ADTs made of them. False for anything else; nothing then
    /// pins a size. Public for kals, whose hover shows this size (and
    /// nothing where it says false).
    pub fn size_of(self, t: *Type?, size: *u64, align: *u64) -> bool {
        if t == &null || t->canonical == &null {
            return false
        }

        // An atomic is aligned to its size, where the ABI may align a plain
        // T to less (i64 on 32-bit x86): one operation never spans two lines.
        if canon_has_atomic(t->canonical) {
            if !self.size_of(canon_unqual(t->canonical), size, align) {
                return false
            }

            if *size > *align {
                *align = *size
            }

            return true
        }

        var *c? = canon_unqual(t->canonical)
        if c == &null {
            return false
        }

        if isa<NullableType>(c) {
            var *lw? = cast<NullableType>(c)->lowered
            if lw == &null {
                return false
            }

            return self.size_of(lw, size, align)
        }

        // void holds nothing (ZeroSizedTypes: which types are zero-sized).
        if self.tu.is_void(c) {
            *size  = 0
            *align = 1
            return true
        }

        // A lane vector or mask is target arithmetic too.
        if isa<BuiltinType>(c) || isa<PointerType>(c) || isa<LaneVectorType>(c) {
            if isa<BuiltinType>(c) && cast<BuiltinType>(c)->lang_decl != &null {
                return false
            }

            if c->size_bits == 0 || c->align_bits == 0 || c->size_bits % 8 != 0 {
                return false
            }

            *size  = ((c->size_bits / 8) as u64)
            *align = ((c->align_bits / 8) as u64)
            return true
        }

        if isa<FixedArrayType>(c) {
            // N elements back to back: a C++ array has no padding of its own.
            var *fa = cast<FixedArrayType>(c)
            if !fa->has_number() {
                return false
            }

            var es: u64 = 0
            var ea: u64 = 0
            if !self.size_of(fa->element, &es, &ea) {
                return false
            }

            *size  = es * (fa->size_bits as u64)
            *align = ea
            return true
        }

        if !isa<RecordType>(c) || c->is_dependent() || c->is_instantiation_dependent() {
            return false
        }

        if self.foreign && self._foreign_size(cast<RecordType>(c)->decl, size, align) {
            return true
        }

        // a zero-sized union is memberless in C++: size 0, its members'
        // widest alignment
        if isa_and_present<Declarations::UnionDecl>(cast<RecordType>(c)->decl)
            && self.is_zero_sized(c) {
            return self._zst_union_size(cast<RecordType>(c)->decl, size, align)
        }

        // A class with a base or a virtual method, or a record the plain
        // rule would get wrong: only clang lays out what EmitIR writes for
        // it, so clang is asked, about a layout twin (_twin_size). No
        // answer is no answer, never the plain rule's.
        if self.foreign && self._needs_twin(c) {
            return self._twin_size(c, size, align)
        }

        // The compiler's readers pin what this answers (an ADT instance's
        // static_assert), and the one record shape the plain rule below
        // answers wrongly is a packed record with a record member: clang is
        // asked about it here as well, and no answer is no answer.
        if (!self.foreign) && self._compiler_needs_twin(c) {
            return self._twin_size(c, size, align)
        }

        if (self.foreign || self.instances)
            && decl_is_instance(cast<RecordType>(c)->decl)
            && !decl_is_imported(cast<RecordType>(c)->decl)
            && dyn_cast_if_present<Declarations::EnumDecl>(
                self.tu.pattern_of(cast<RecordType>(c)->decl),
            ) == &null {
            return self._instance_size(c, size, align)
        }

        var *en? = dyn_cast_if_present<Declarations::EnumDecl>(
            self.tu.pattern_of(cast<RecordType>(c)->decl),
        )

        if en == &null {
            return self._plain_record_size(
                cast<RecordType>(c)->decl,
                size,
                align,
            )
        }

        if !en->is_adt {
            if decl_is_imported(en) {
                // A C++ enum is the integer type clang gave it
                // (DeclImport: getIntegerType), fixed or deduced.
                if self.foreign && en->underlying != &null {
                    return self.size_of(en->underlying, size, align)
                }

                return false
            }

            return self.size_of(
                self.sc->builtin(plain_enum_storage(en)),
                size,
                align,
            )
        }

        if !self.has_layout(en) {
            return false
        }

        var shape = self.shape_at(c)
        if shape == AdtShape::Opaque {
            return false
        }

        var args     = self.tu.record_args(c)
        var ts:  u64 = 0
        var ta:  u64 = 0
        if !self.size_of(self.sc->builtin(adt_tag_kind(en)), &ts, &ta) {
            return false
        }

        var prefix = en->adt_tag_member != &null
        // The payload union: each variant's struct laid out field by field,
        // after its own tag in the common prefix. A pack-expanded variant is
        // one struct per element of this instance.
        var usz: u64 = if (prefix) => (ts) else => 0
        var ual: u64 = if (prefix) => (ta) else => 1
        var pp       = adt_pack_param(en)
        for var i: usize = 0; i < en->variants.size(); ++i {
            var *v = en->variants[i]
            if v->payload.size() == 0 {
                continue
            }

            var nel: usize = 1
            if v->is_pack_expansion {
                if pp == usize::MAX || args.size() < pp {
                    return false
                }

                nel = args.size() - pp
            }

            // In the order the payload struct stores them.
            var stored = variant_stored_payload(v)
            for var e: usize = 0; e < nel; ++e {
                var off: u64 = if (prefix) => (ts) else => 0
                var sal: u64 = if (prefix) => (ta) else => 1
                for var j: usize = 0; j < stored.size(); ++j {
                    var *ft? = stored[j]->type_
                    var *pg? = dyn_cast_if_present<GenericParamType>(
                        canon_unqual(unwrap!(ft)->canonical),
                    )

                    if v->is_pack_expansion && pg != &null && pg->is_pack {
                        ft = args[pp + e]
                    } else if en->generic_params.size() > 0 {
                        ft = self.field_type_at(en, args, ft)
                    }

                    var fs: u64 = 0
                    var fa: u64 = 0
                    // `Panic<void, E...>`'s Ok holds an empty struct
                    // (AdtLayoutKnobs::void_payload): one byte.
                    var vu = en->adt_void_unit && ft != &null && self.tu.is_void(ft)
                    if vu {
                        fs = 1
                        fa = 1
                    }

                    if !vu && !self._field_bytes(stored[j], ft, &fs, &fa) {
                        return false
                    }

                    off = self._round(off, fa) + fs
                    if fa > sal {
                        sal = fa
                    }
                }

                // a payload struct is never zero-sized: all-wrapped is one byte
                var ssz = self._round(self._cxx_floor(false, off), sal)
                if ssz > usz {
                    usz = ssz
                }

                if sal > ual {
                    ual = sal
                }
            }
        }

        if shape == AdtShape::Niche || prefix {
            *size  = usz
            *align = ual
            return true
        }

        // payloads in `__kairo_zs`, no union: the tag alone, and with one
        // variant not even that
        if adt_payloads_zero_sized(en) || self._zst_spec_at(en, args) {
            usz = 0
            if adt_zero_sized(en) {
                ts = 0
                ta = 1
            }
        }

        // A lang item's knobs (AdtLayoutKnobs): the u32 site slot after the
        // tag, and the union's own alignment.
        if en->adt_site_field != &null {
            ts = self._round(ts, 4) + 4
            if ta < 4 {
                ta = 4
            }
        }

        if (en->adt_union_align as u64) > ual {
            ual = (en->adt_union_align)
            usz = self._round(usz, ual)
        }

        var al = if (ta > ual) => (ta) else => ual
        *size  = self._round(self._round(ts, ual) + usz, al)
        *align = al
        return true
    }

    /// The fields of `d_in` when it is a plain Kairo struct or class: one
    /// C++ lays out field by field in declaration order -- no generic
    /// parameters, no base, no virtual method, not from C++, not a record
    /// the compiler minted for an ADT or a tuple. Null for anything else.
    /// _plain_record_size and record_fields share it, so the size a lint
    /// reports is the size the static_asserts pin.
    priv fn _plain_fields(self, d_in: *Decl?) -> *FrozenList<*Declarations::FieldDecl>? {
        var *d? = NameLookup::representative(d_in)
        if d == &null || decl_is_imported(d) || decl_is_instance(d) {
            return &null
        }

        if decl_generic_params(d).size() > 0 {
            return &null
        }

        return self._shape_fields(unwrap!(d))
    }

    /// The fields of `d` when it has the shape Sema lays out: a struct
    /// that is no ADT's and no tuple, or a class with no base, and no
    /// vtable either way. Null on anything else.
    priv fn _shape_fields(self, d: *Decl) -> *FrozenList<*Declarations::FieldDecl>? {
        var fields:  *FrozenList<*Declarations::FieldDecl>?    = null
        var methods: *FrozenList<*Declarations::FunctionDecl>? = null
        var *sd? = dyn_cast<Declarations::StructDecl>(d)
        var *cd? = dyn_cast<Declarations::ClassDecl>(d)
        if sd != &null {
            if sd->adt_of != &null || sd->tuple_arity > 0 {
                return &null
            }

            fields  = &sd->fields
            methods = &sd->methods
        } else if cd != &null {
            if cd->derives_list.size() > 0 {
                return &null
            }

            fields  = &cd->fields
            methods = &cd->methods
        } else {
            return &null
        }

        if decl_methods_have_vtable(*methods) {
            return &null
        }

        return fields
    }

    /// The per-object fields of the plain record `d` (_plain_fields), in
    /// declaration order, each with its size and alignment as size_of
    /// answers for its type. False when `d` is not plain or any field's
    /// size is unknown. Layout attributes are not applied: a caller that
    /// cares refuses an `@packed` / `@align` record itself.
    pub fn record_fields(self,
                         d:      *Decl,
                         out:    *[*Declarations::FieldDecl],
                         sizes:  *[u64],
                         aligns: *[u64]) -> bool {
        var *fields? = self._plain_fields(d)
        if fields == &null {
            return false
        }

        for var i: usize = 0; i < fields->size(); ++i {
            var *f = (*fields)[i]
            if is_null_addr(f) || f->is_static() {
                continue
            }

            var fs: u64 = 0
            var fa: u64 = 0
            if !self._field_bytes(f, f->type_, &fs, &fa) {
                return false
            }

            out->push(f)
            sizes->push(fs)
            aligns->push(fa)
        }

        return true
    }

    /// Where variant payloads of the laid-out ADT `en` start inside their
    /// payload struct, and the alignment that start imposes: after the tag
    /// when the tag sits in the payloads' common prefix, else 0 and 1.
    /// False when `en` has no layout yet.
    pub fn payload_start(self, en: *Declarations::EnumDecl, off: *u64, align: *u64) -> bool {
        if !self.has_layout(en) {
            return false
        }

        if en->adt_tag_member == &null {
            *off   = 0
            *align = 1
            return true
        }

        return self.size_of(self.sc->builtin(adt_tag_kind(en)), off, align)
    }

    /// A plain Kairo struct or class laid out as C++ lays out its fields:
    /// in the order they are stored (field_plan), each at its alignment,
    /// the whole rounded to the widest (_cxx_floor for one that holds
    /// nothing). Only the shape _plain_fields admits; anything else is not
    /// answered. What reads this
    /// pins it: an ADT instance's predicted size is a static_assert beside
    /// it.
    priv fn _plain_record_size(self, d_in: *Decl?, size: *u64, align: *u64) -> bool {
        return self._plain_layout(d_in, size, align, &null, &null)
    }

    /// Where the field `f` of the plain record `d_in` starts, in bytes, in
    /// the layout _plain_record_size answers the size of (the stored
    /// order, `@packed` and `@align` applied). False wherever that answers
    /// no size, and for a field that is not one of `d_in`'s per-object ones.
    pub fn field_offset(self, d_in: *Decl?, f: *Declarations::FieldDecl, off: *u64) -> bool {
        var sz: u64 = 0
        var al: u64 = 0
        return self._plain_layout(d_in, &sz, &al, f, off)
    }

    /// Where the last of `path` starts in a `t`, in bytes: each field's
    /// field_offset in the record that holds it, summed, `path[i + 1]` being
    /// a field of `path[i]`'s type. False where a record on the way is a
    /// generic instance (its layout is the backend's) or field_offset
    /// answers nothing.
    pub fn path_offset(self, t_in: *Type?, path: *[*Declarations::FieldDecl], off: *u64) -> bool {
        var *t?      = t_in
        var sum: u64 = 0
        for var i: usize = 0; i < path->size(); ++i {
            var *c? = if (t != &null && unwrap!(t)->canonical != &null) => (unwrap!(t)->canonical) else => t
            var *rt?     = dyn_cast_if_present<RecordType>(canon_unqual(c))
            var fo:  u64 = 0
            var sz:  u64 = 0
            var al:  u64 = 0
            var *f       = (*path)[i]
            // a dependent instance has no layout until the backend instantiates it
            if rt == &null || unwrap!(rt)->is_dependent() {
                return false
            }

            // an explicit spec is a plain record: its own fields, as written
            if rt->args.size() > 0 && decl_spec_kind(rt->decl) != Declarations::SpecKind::Explicit {
                if !self.instances || !self._instance_layout(unwrap!(rt), &sz, &al, f, &fo) {
                    return false
                }

                t = self._field_type_in(unwrap!(rt), f->type_)
            } else {
                if !self.field_offset(rt->decl, f, &fo) {
                    return false
                }

                t = f->type_
            }

            sum += fo
        }

        *off = sum
        return true
    }

    /// _plain_record_size, and the offset of `want` into `at` when it is
    /// one of the record's fields (false when it is not).
    priv fn _plain_layout(self,
                          d_in:  *Decl?,
                          size:  *u64,
                          align: *u64,
                          want:  *Declarations::FieldDecl?,
                          at:    *u64?,
                          walk:  *ZstWalk? = null) -> bool {
        if self._plain_fields(d_in) == &null {
            return false
        }

        var *d            = unwrap!(NameLookup::representative(d_in))
        var plan          = self.field_plan(d)
        var sizes:  [u64]
        var aligns: [u64]
        var k:      usize = usize::MAX
        for var i: usize = 0; i < plan.fields.size(); ++i {
            var fs: u64 = 0
            var fa: u64 = 0
            if !self._field_bytes(
                plan.fields[i],
                plan.fields[i]->type_,
                &fs,
                &fa,
            ) {
                return false
            }

            if want != &null && plan.fields[i] == want {
                k = i
            }

            sizes.push(fs)
            aligns.push(fa)
        }

        if want != &null && k == usize::MAX {
            return false
        }

        if walk != &null {
            unwrap!(walk)->fields = plan.fields.copy()
        }

        self._record_extent(
            d,
            plan.fields,
            plan.order,
            sizes,
            aligns,
            size,
            align,
            k,
            at,
            walk,
        )

        return true
    }

    /// The plain record `d` (the shape field_offset answers) as laid out:
    /// its fields' offsets and the first one the backend puts elsewhere
    /// (ZstWalk). False where field_offset answers nothing.
    pub fn record_walk(self, d: *Decl?, walk: *ZstWalk) -> bool {
        var sz: u64 = 0
        var al: u64 = 0
        return self._plain_layout(d, &sz, &al, &null, &null, walk)
    }

    /// record_walk for the generic instance `c` (`instances` set): its
    /// pattern laid out at its arguments, as _instance_size does.
    pub fn instance_walk(self, c: *Type, walk: *ZstWalk) -> bool {
        var sz: u64 = 0
        var al: u64 = 0
        return self._instance_layout(c, &sz, &al, &null, &null, walk)
    }

    /// The fields of `fields` (a generic pattern's per-object fields, in
    /// declared order) whose alignment the backend form gives `fields[k]`:
    /// the run of fields zero-sized in every instance (stored wrapped)
    /// right before it, less those aligned to 1 in every instance. Their
    /// member never moves the field after it, so taking their alignment
    /// puts `fields[k]` where the layout does, in every instance: each is
    /// size 0 in all of them. Empty for a field of such a run itself; a
    /// field zero-sized only per instance ends the run (SC442E where it
    /// moves the next field).
    pub fn zst_run_before(self, const fields: [*Declarations::FieldDecl], k: usize) -> [usize] {
        var run: [usize]
        if zst_field_form(fields[k]) == ZstFieldForm::Wrapped {
            return run
        }

        var j = k
        while j > 0 {
            j -= 1
            var *z = fields[j]
            if zst_field_form(z) != ZstFieldForm::Wrapped {
                break
            }

            var s:  u64 = 0
            var a:  u64 = 0
            var *t?     = z->type_
            if t == &null
                || t->is_dependent()
                || t->is_instantiation_dependent()
                || !self.size_of(t, &s, &a)
                || a > 1 {
                run.push(j)
            }
        }

        return run
    }

    /// Stamps every per-object field of the record `d` with what puts it
    /// at its offset past zero-sized fields, which do not move it: one walk
    /// of the whole record, never one per field. A generic pattern (or
    /// partial specialization) gets zst_next_like, the fields zst_run_before
    /// gives each field, decided for every instance. Any other record
    /// record_walk lays out gets zst_next_align, the alignment that puts a
    /// field at its offset (0 where it is there already), and zst_offset on
    /// each field the layout overlaps (zst_field_form not Plain). A record
    /// with no overlapped field keeps its defaults.
    pub fn stamp_zst_fields(self, d: *Decl) {
        if decl_generic_params(d).size() > 0 {
            var *fields? = self._pattern_fields(d)
            if fields == &null {
                return
            }

            var fl: [*Declarations::FieldDecl]
            for var i: usize = 0; i < fields->size(); ++i {
                var *g = (*fields)[i]
                if !is_null_addr(g) && !g->is_static() {
                    fl.push(g)
                }
            }

            for var k: usize = 0; k < fl.size(); ++k {
                var run = self.zst_run_before(fl, k)
                if run.is_empty() {
                    continue
                }

                var b = ListBuilder<*Declarations::FieldDecl>(self.sc->ctx)
                for var r: usize = 0; r < run.size(); ++r {
                    b.push(fl[run[r]])
                }

                b.freeze_into(&fl[k]->zst_next_like)
            }

            return
        }

        var *fields? = self._plain_fields(d)
        if fields == &null {
            return
        }

        var overlapped = false
        for var i: usize = 0; i < fields->size() && !overlapped; ++i {
            var *g = (*fields)[i]
            overlapped = !is_null_addr(g) && zst_field_form(g) != ZstFieldForm::Plain
        }

        var w = ZstWalk()
        if !overlapped || !self.record_walk(d, &w) {
            return
        }

        for var i: usize = 0; i < w.fields.size(); ++i {
            var *f = w.fields[i]
            f->zst_next_align = w.need[i]
            if zst_field_form(f) != ZstFieldForm::Plain {
                f->zst_offset       = w.offs[i]
                f->zst_offset_known = true
            }
        }
    }

    /// The fields of the generic pattern (or partial specialization) `pat`
    /// when instance layouts read them: declared in this module, with no
    /// layout attribute, of a shape _shape_fields admits.
    priv fn _pattern_fields(self, pat: *Decl?) -> *FrozenList<*Declarations::FieldDecl>? {
        if pat == &null || decl_is_imported(pat) || self._any_attr(unwrap!(pat)) {
            return &null
        }

        return self._shape_fields(unwrap!(pat))
    }

    /// SC442E for `w` (a walk with a skewed field), the record named `rec`.
    /// `inst_at` valid: `rec` is a generic instance and that is the use
    /// that made it, where it is reported; else at the field.
    pub fn report_zst_skew(self, w: *ZstWalk, const rec: string, inst_at: SourceRange) {
        var *f  = w->fields[w->skewed]
        var *z  = w->fields[w->zst]
        var fnm = decl_name(f, self.sc->ctx)
        var znm = decl_name(z, self.sc->ctx)
        var k   = w->offs[w->skewed]
        var al  = w->zst_align
        var at  = if (inst_at.start.is_valid()) => (inst_at) else => f->range
        var b = self.sc->diag->report(
            DiagID::SC442E,
            at.start,
            f"'{fnm}' in '{rec}' is at offset {k}, but the backend stores it at offset {w->backend}: the zero-sized field '{znm}' before it is aligned to {al} and does not move the field after it",
        )

        if inst_at.start.is_valid() {
            b.first(at, f"'{rec}' is instantiated here")
            b.note(f->range.start, f"'{fnm}' is declared here")->child_first(
                f->range,
            )
        } else {
            b.first(at)
        }

        b.note(
            DiagCode(DiagID::SC442N),
            z->range.start,
            f"'{znm}' is zero-sized and aligned to {al}",
        )->child_first(z->range)
        b.note(f"put '{znm}' last, or give '{fnm}' '@align({al})'")
        b.emit()
    }

    /// The size and alignment of the plain record `d`, its per-object
    /// `fields` laid out in `order`, each with its own size and natural
    /// alignment. The attributes apply as clang lays out what Speller
    /// writes for them:
    ///
    ///   - a member's alignment is capped at the record's member_cap (1
    ///     for `@packed` / `@pack(1)`, N for `@pack(N)`), then raised to its
    ///     own `@align`; the record's `@align` raises the whole, and the
    ///     size rounds up to the record's alignment;
    ///   - a `@fieldwidth(N)` field takes N bits of a storage unit of its
    ///     type. Itanium: it starts at the next free bit, or at the next
    ///     unit boundary of its alignment when it would cross one (never
    ///     when packed). Microsoft: it shares the open unit only when the
    ///     unit is of the same size and has N bits left, else it opens a
    ///     new one at its alignment. The field after a bit-field starts at
    ///     the next byte (Itanium) or after the unit (Microsoft). Which
    ///     rule is SemaContext::ms_bitfields; MinGW's ms_struct and the
    ///     MSVC ABI part only on zero-width fields, which no `@fieldwidth`
    ///     is, and on unions, which are not laid out here.
    ///
    /// Where `fields[field]` starts goes to `at` when both are given (a
    /// bit-field's is the byte its first bit is in); every field's offset,
    /// and the first stored one the backend puts elsewhere, to `walk`.
    priv fn _record_extent(self,
                           d:            *Decl,
                           const fields: [*Declarations::FieldDecl],
                           const order:  [usize],
                           const sizes:  [u64],
                           const aligns: [u64],
                           size:         *u64,
                           align:        *u64,
                           field:        usize     = usize::MAX,
                           at:           *u64?     = null,
                           walk:         *ZstWalk? = null) {
        var cap       = AttrFacts::member_cap(d)
        var want      = AttrFacts::align_of(d)
        var ms        = self.sc->ms_bitfields()
        var bits: u64 = 0 // the end of what is laid out, in bits
        var unit: u64 = 0 // Microsoft: the open bit-field unit's size, 0 for none
        var left: u64 = 0 // Microsoft: the bits still free in it
        var al:   u64 = 1
        // the backend's offset: a zero-sized member (size 0 here, so
        // [[no_unique_address]]) never moves it
        var boff: u64   = 0
        var zal:  u64   = 0
        var zk:   usize = usize::MAX
        if walk != &null {
            unwrap!(walk)->offs.clear()
            unwrap!(walk)->need.clear()
            for var i: usize = 0; i < fields.size(); ++i {
                unwrap!(walk)->offs.push(0)
                unwrap!(walk)->need.push(0)
            }
        }

        for var i: usize = 0; i < order.size(); ++i {
            var k   = order[i]
            var fa  = aligns[k]
            var fal = AttrFacts::align_of(fields[k])
            if cap != 0 && fa > cap {
                fa = cap
            }

            if fal > fa {
                fa = fal
            }

            var w        = AttrFacts::bitfield_of(fields[k])
            var start    = bits
            var unit_end = self._round((bits + 7) / 8, fa) + sizes[k]
            if w == 0 {
                unit  = 0
                start = (unit_end - sizes[k]) * 8
                bits  = unit_end * 8
            } else if ms {
                if unit == sizes[k] && w <= left {
                    start = bits - left
                    left -= w
                } else {
                    start = (unit_end - sizes[k]) * 8
                    bits  = unit_end * 8
                    unit  = sizes[k]
                    left  = sizes[k] * 8 - w
                }
            } else {
                if cap != 1 && bits % (fa * 8) + w > sizes[k] * 8 {
                    bits = self._round(bits, fa * 8)
                }

                start = bits
                bits += w
            }

            if k == field && at != &null {
                *at = start / 8
            }

            // a zero-sized field is never a bit-field: `off` is a byte offset
            var off = start / 8
            if walk != &null {
                var *wk = unwrap!(walk)
                wk->offs[k] = off
                if sizes[k] == 0 {
                    if fa > zal {
                        zal = fa
                        zk  = k
                    }
                } else if w != 0 {
                    // a bit-field sits where Kairo's bits say on both sides
                    // (no zero-sized field shares its record, SC477E)
                    boff = (bits + 7) / 8
                    zal  = 0
                    zk   = usize::MAX
                } else {
                    // equal up to the first zero-sized field that rounds
                    // `off` up, so that field is one since the last stored
                    // one. The stamp's alignment moves it: a pattern's is
                    // its run's alignments at these arguments, a laid-out
                    // record's is the run's widest wherever it is needed
                    var b       = self._round(boff, fa)
                    var st: u64 = 0
                    if wk->pattern {
                        var run = self.zst_run_before(fields, k)
                        for var r: usize = 0; r < run.size(); ++r {
                            if aligns[run[r]] > st {
                                st = aligns[run[r]]
                            }
                        }
                    } else if b != off {
                        st          = zal
                        wk->need[k] = zal
                    }

                    if st > fa {
                        b = self._round(boff, st)
                    }

                    if b != off && wk->skewed == usize::MAX {
                        wk->skewed    = k
                        wk->zst       = zk
                        wk->zst_align = zal
                        wk->backend   = b
                    }

                    boff = b + sizes[k]
                    zal  = 0
                    zk   = usize::MAX
                }
            }

            if fa > al {
                al = fa
            }
        }

        if want > al {
            al = want
        }

        var end = (bits + 7) / 8
        *size  = self._round(self._cxx_floor(zst_record_eligible(d), end), al)
        *align = al
    }

    /// The bytes the field `f` takes, its type in this record or instance
    /// being `t`: size_of(t), except a zero-sized `t` the emitter stores as
    /// itself (zst_field_form Plain) is an empty C++ member, one byte.
    priv fn _field_bytes(self, f: *Decl?, t: *Type?, size: *u64, align: *u64) -> bool {
        if t == &null || !self.size_of(t, size, align) {
            return false
        }

        if *size == 0 && zst_field_form(f) == ZstFieldForm::Plain {
            *size = self._round(1, *align)
        }

        return true
    }

    /// A zero-sized union `d`: 0 bytes, aligned to its widest member.
    priv fn _zst_union_size(self, d: *Decl?, size: *u64, align: *u64) -> bool {
        var al: u64 = 1
        var fs      = decl_fields(d)
        for var i: usize = 0; i < fs.size(); ++i {
            var *f = fs[i]
            if is_null_addr(f) || f->is_static() {
                continue
            }

            var s: u64 = 0
            var a: u64 = 0
            if !self.size_of(f->type_, &s, &a) {
                return false
            }

            if a > al {
                al = a
            }
        }

        *size  = 0
        *align = al
        return true
    }

    /// A record's end offset `off` as C++ sees it: a class whose members
    /// all hold nothing is still one byte in C++, which is the size of a
    /// record that cannot be zero-sized (an `ffi` record, an ADT payload);
    /// a zero-sized one is 0 (its marker makes `__kairo_sizeof` say so).
    priv fn _cxx_floor(self, zst_ok: bool, off: u64) -> u64 {
        return if (off == 0 && !zst_ok) => (1) else => off
    }

    /// # field order

    /// How the record `d` stores its fields: `fields`, its per-object
    /// fields as declared, and `order`, the positions of `fields` in the
    /// order stored. The one decision every reader of a record's layout
    /// shares: the size above, the emitters (through
    /// DeclFacts::decl_stored_fields, which reads what this writes on the
    /// declaration), the order an initializer's fields run in, and the
    /// padding lint.
    ///
    /// A record is reordered when all of these hold, and keeps its declared
    /// order otherwise:
    ///
    ///   - it is a Kairo struct or class the user wrote, with no generic
    ///     parameter of its own or around it, no base and no virtual
    ///     method (_plain_fields): one C++ lays out field by field, the
    ///     same in every use. A union's members overlap, an imported or
    ///     `ffi` record's order is the C or C++ declaration's, and a
    ///     generic record is one C++ template for every instance;
    ///   - neither it nor a field carries `@packed` or `@align`: that
    ///     layout is the one asked for;
    ///   - every field has a size known from its declaration alone
    ///     (_stable_size);
    ///   - the picked order (field_order_pick) is smaller than the
    ///     declared one. A barrier keeps its place and no field crosses
    ///     it, so the fields stored before it are the ones declared before
    ///     it: a field whose default runs code, since defaults run in
    ///     storage order and may read the fields declared before them, and
    ///     a field whose type is not plain bytes (Declarations::
    ///     fields_quiet), since it is built and destroyed in storage
    ///     order, which a program can observe, and an initializer's value
    ///     of such a type may have no local to wait in while the fields
    ///     stored before it run.
    ///
    /// The answer is a function of the declaration and of the declarations
    /// of its fields' types, never of what a pass has computed by the time
    /// of asking: every TU, in any order, and a compile of another set of
    /// files reach the same layout. It is written on the declaration once
    /// Sema is past its parallel front (SemaPhase::Typed); before that it
    /// is computed per call. EnumLayoutLowering asks for every record of
    /// its TU, so a record's order is on it before FieldInitLowering takes
    /// the initializers the barrier rule reads.
    pub fn field_plan(self, d: *Decl?) -> FieldPlan {
        var stack: [*Decl]
        return self._plan(d, &stack)
    }

    /// field_plan under `stack`, the records being planned around this
    /// one: a record met again holds itself by value (reported elsewhere)
    /// and has no size.
    priv fn _plan(self, d_in: *Decl?, stack: *[*Decl]) -> FieldPlan {
        var plan = FieldPlan()
        var *d?  = NameLookup::representative(d_in)
        var *sd? = dyn_cast_if_present<Declarations::StructDecl>(d)
        var *cd? = dyn_cast_if_present<Declarations::ClassDecl>(d)
        if d == &null || (sd == &null && cd == &null) {
            return plan
        }

        var all = decl_fields(d)
        for var i: usize = 0; i < all.size(); ++i {
            if !is_null_addr(all[i]) && !all[i]->is_static() {
                plan.fields.push(all[i])
            }
        }

        plan.order = field_order_declared(plan.fields.size())
        var state   = if (sd != &null) => (sd->order_state) else => unwrap!(cd)->order_state
        var decided = (state & Declarations::fields_decided()) != 0
        for var i: usize = 0; i < stack->size(); ++i {
            if (*stack)[i] == d {
                return plan
            }
        }

        // Not a record this rule orders: nothing is written on it either
        // (an imported record, a generic pattern and an instance are read
        // by every TU, the ones in their parallel front too).
        if self._plain_fields(d) == &null {
            return plan
        }

        // What keeps the declared order whatever the sizes are.
        var movable = !d->is_implicit
            && !decl_has_ffi_linkage(d)
            && !AttrFacts::custom_packing(d)
            && AttrFacts::align_of(d) == 0
            && !AttrFacts::keeps_declared_order(d)
            && !self._in_generic(d)
            && (sd == &null || !sd->is_adt_payload)
        var quiet         = !self._own_special(d)
        var known         = true
        var sizes:  [u64]
        var aligns: [u64]
        var kinds:  [u8]
        stack->push(d)
        for var i: usize = 0; i < plan.fields.size(); ++i {
            var *f      = plan.fields[i]
            var fs: u64 = 0
            var fa: u64 = 0
            var fq      = false
            if f->is_anonymous_union || !self._stable_size(f->type_, &fs, &fa, &fq, stack) {
                known = false
                break
            }

            if AttrFacts::align_of(f) != 0 {
                movable = false
            }

            // A field built or destroyed by code, or whose default runs
            // code, keeps its place; the plain fields between two such
            // fields are ordered among themselves.
            var free = fq && self._default_constant(f)

            if !free {
                quiet = false
            }

            sizes.push(fs)
            aligns.push(fa)
            kinds.push(if (free) => (field_free()) else => field_barrier())
        }

        stack->pop()
        if !known {
            self._plan_keep(d, &plan, decided)
            return plan
        }

        if decided {
            self._plan_stored(d, &plan)
        } else if movable {
            var pick = field_order_pick(kinds, sizes, aligns, 0)
            if field_order_size(pick, sizes, aligns, 0, 1) < field_order_size(
                plan.order,
                sizes,
                aligns,
                0,
                1,
            ) {
                plan.order     = pick
                plan.reordered = true
            }
        }

        // A decided record's `quiet` is the one written with its order:
        // FieldInitLowering has since taken the defaults it was read from.
        plan.sized = !self._packed_record_member(d)
        if !decided {
            plan.quiet = quiet && plan.sized
        }

        if plan.sized {
            self._record_extent(
                d,
                plan.fields,
                plan.order,
                sizes,
                aligns,
                &plan.size,
                &plan.align,
            )
        }

        if !decided {
            self._plan_write(d, &plan)
        }

        return plan
    }

    /// Stamps what `d`'s `@pack(N)`, N above 1, caps: each field with the
    /// alignment its C++ declaration states (FieldDecl::pack_align), and the
    /// class whose own vtable pointer it caps (ClassDecl::pack_vptr). The
    /// result is the layout `#pragma pack(N)` gives on both C++ ABIs. What
    /// no attribute caps is SC477E, never a record laid out without its cap:
    /// a base above N and the rest of _pack_shape_why, a field whose alignment is not known
    /// here. A field a generic argument sizes asks the backend per instance.
    /// AttributeCheck calls it past every TU's typing.
    pub fn stamp_pack_caps(self, d: *Decl) {
        var n = AttrFacts::pack_of(d)
        if n < 2 || decl_is_instance(d) {
            return
        }

        var vptr = false
        var why  = self._pack_shape_why(d, n, &vptr)
        if !why.is_empty() {
            var *e = unwrap!(AttrFacts::find(d, LangAttrs::pack()))
            var b = self.sc->diag->report(
                DiagID::SC477E,
                e->range.start,
                f"'@pack({n})' cannot cap {why}",
            )

            b.first(e->range)
            b.note(d->range.start, "the record is declared here")
            b.emit()
            return
        }

        if vptr {
            cast<Declarations::ClassDecl>(d)->pack_vptr = true
        }

        var fields = decl_fields(d)
        for var i: usize = 0; i < fields.size(); ++i {
            var *f = fields[i]
            if is_null_addr(f) || f->is_static() {
                continue
            }

            var *t? = f->type_
            if t != &null
                && unwrap!(t)->canonical != &null
                && (unwrap!(unwrap!(t)->canonical)->is_dependent() || unwrap!(unwrap!(t)->canonical)->is_instantiation_dependent())
                && !isa_and_present<PointerType>(canon_unqual(unwrap!(t)->canonical)) {
                f->pack_align = Declarations::pack_align_by_type()
                continue
            }

            var fs: u64 = 0
            var fa: u64 = 0
            if f->is_anonymous_union || !self.size_of(t, &fs, &fa) {
                var nm = self.sc->ctx->get_spelling(f->name)
                var b = self.sc->diag->report(
                    DiagID::SC477E,
                    f->range.start,
                    f"'@pack({n})' cannot cap field '{nm}': its alignment is not known where the record is declared",
                )

                b.first(f->range)
                b.note(d->range.start, "the record is declared here")
                b.emit()
                continue
            }

            // in a `packed` class every field states its alignment
            if fa > n {
                f->pack_align = n as u32
            } else if vptr {
                f->pack_align = fa as u32
            }
        }
    }

    /// What in the record `d` besides its plain fields `@pack(n)` cannot cap,
    /// or "". No C++ attribute lowers a base, so each must be aligned to `n`
    /// or less. `vptr`: `d` has a vtable pointer of its own aligned above
    /// `n`, which `packed` on the class lowers; that moves a second base on
    /// the Microsoft ABI, so there may be none. A bit-field under the pragma
    /// crosses a storage unit on Itanium, and no attribute says so.
    priv fn _pack_shape_why(self, d: *Decl, n: u64, vptr: *bool) -> string {
        var *cd?  = dyn_cast<Declarations::ClassDecl>(d)
        var bases = if (cd != &null) => (unwrap!(cd)->derives_list.size()) else => 0
        if AttrFacts::has_bitfield(d)
            && (bases > 0
                || self._twin_own_virtual(d)
                || decl_generic_params(d).size() > 0
                || self._in_generic(d)) {
            return "the '@fieldwidth' fields of a generic record or a class with a base or a virtual method: '#pragma pack' lets a bit-field cross its storage unit, and no attribute does"
        }

        if cd == &null {
            return ""
        }

        for var i: usize = 0; i < bases; ++i {
            var *e = unwrap!(cd)->derives_list.get(i)
            var bn = self.tu.str(e->base)
            if e->is_virtual {
                return f"the virtual base '{bn}', which the Microsoft ABI places by its own alignment"
            }

            var ba: u64 = 0
            if !self._class_align(e->base, &ba) {
                return f"the base '{bn}': its alignment is not known where the record is declared"
            }

            if ba > n {
                return f"the base '{bn}', which is aligned to {ba}: a base keeps its own alignment"
            }
        }

        var ps: u64 = 0
        var pa: u64 = 0
        if !self._twin_own_virtual(d)
            || !self.size_of(self.sc->builtin(BuiltinKind::USize), &ps, &pa)
            || pa <= n {
            return ""
        }

        if bases > 1 {
            return f"the vtable pointer, which is aligned to {pa}, of a class with more than one base"
        }

        *vptr = true
        return ""
    }

    /// The alignment of `t` as a base: size_of's, or that of a Kairo class
    /// size_of does not lay out because it has a base or a virtual method.
    /// False when a part's is not known, and with a virtual base anywhere,
    /// whose place depends on more than alignments.
    priv fn _class_align(self, t: *Type?, al: *u64, depth: u32 = 0) -> bool {
        var s: u64 = 0
        if self.size_of(t, &s, al) {
            return true
        }

        if t == &null {
            return false
        }

        var *d?  = NameLookup::representative(self.tu.record_decl(unwrap!(t)->canonical))
        var *cd? = dyn_cast_if_present<Declarations::ClassDecl>(d)
        if cd == &null
            || depth > 64
            || decl_is_imported(cd)
            || decl_is_instance(cd)
            || decl_generic_params(cd).size() > 0
            || AttrFacts::is_packed(cd) {
            return false
        }

        var a: u64 = 1
        if self._twin_own_virtual(unwrap!(cd)) && !self.size_of(self.sc->builtin(BuiltinKind::USize), &s, &a) {
            return false
        }

        var fields = decl_fields(cd)
        for var i: usize = 0; i < fields.size(); ++i {
            var *f = fields[i]
            if is_null_addr(f) || f->is_static() {
                continue
            }

            var fa: u64 = 0
            if f->is_anonymous_union || !self.size_of(f->type_, &s, &fa) {
                return false
            }

            if fa > a {
                a = fa
            }
        }

        // the class's own cap, then what `@align` raises past it
        var cap = AttrFacts::pack_of(cd)
        if cap != 0 && a > cap {
            a = cap
        }

        for var i: usize = 0; i < fields.size(); ++i {
            if !is_null_addr(fields[i])
                && !fields[i]->is_static()
                && AttrFacts::align_of(fields[i]) > a {
                a = AttrFacts::align_of(fields[i])
            }
        }

        if AttrFacts::align_of(cd) > a {
            a = AttrFacts::align_of(cd)
        }

        for var i: usize = 0; i < unwrap!(cd)->derives_list.size(); ++i {
            var *e      = unwrap!(cd)->derives_list.get(i)
            var ba: u64 = 0
            if e->is_virtual || !self._class_align(e->base, &ba, depth + 1) {
                return false
            }

            if ba > a {
                a = ba
            }
        }

        *al = a
        return true
    }

    /// `plan` for a record that keeps its declared order: the order
    /// already written on `d`, else that verdict written.
    priv fn _plan_keep(self, d: *Decl, plan: *FieldPlan, decided: bool) {
        if decided {
            self._plan_stored(d, plan)
        } else {
            self._plan_write(d, plan)
        }
    }

    /// `plan` takes the order and the facts written on `d`.
    priv fn _plan_stored(self, d: *Decl, plan: *FieldPlan) {
        var *sd? = dyn_cast<Declarations::StructDecl>(d)
        var state = if (sd != &null) => (sd->order_state)
                    else => cast<Declarations::ClassDecl>(d)->order_state
        plan->quiet = (state & Declarations::fields_quiet()) != 0
        if (state & Declarations::fields_reordered()) == 0 {
            return
        }

        var order = stored_positions(plan->fields, decl_stored_fields(d))
        if order.size() == plan->fields.size() {
            plan->order     = order
            plan->reordered = true
        }
    }

    /// `plan` written on `d`, for every later reader. Not before
    /// SemaPhase::Typed: until then other TUs' Sema runs beside this one
    /// and a field's type may still be unresolved, so the plan is computed
    /// per call. A per-object field moves to its place in storage order; a
    /// static one keeps its place in the list.
    priv fn _plan_write(self, d: *Decl, plan: *FieldPlan) {
        if (self.sc->phase as u8) < (SemaPhase::Typed as u8) {
            return
        }

        var state = Declarations::fields_decided()
        if plan->quiet {
            state = state | Declarations::fields_quiet()
        }

        var out: [*Declarations::FieldDecl]
        if plan->reordered {
            state = state | Declarations::fields_reordered()
            var all         = decl_fields(d)
            var next: usize = 0
            for var i: usize = 0; i < all.size(); ++i {
                if is_null_addr(all[i]) || all[i]->is_static() {
                    out.push(all[i])
                    continue
                }

                out.push(plan->fields[plan->order[next]])
                next += 1
            }
        }

        // In the record's own arena: it may outlive the TU that asked.
        var *ctx? = NameLookup::ctx_of(d)
        if ctx == &null {
            ctx = self.sc->ctx
        }

        var *sd? = dyn_cast<Declarations::StructDecl>(d)
        if sd != &null {
            sd->stored.from_vec(const &out, unwrap!(ctx))
            sd->order_state = state
        } else {
            var *cd = cast<Declarations::ClassDecl>(d)
            cd->stored.from_vec(const &out, unwrap!(ctx))
            cd->order_state = state
        }
    }

    /// `d` is declared inside a generic record: a member of a C++ template.
    priv fn _in_generic(self, d: *Decl) -> bool {
        var *o? = decl_type_owner(d)
        while o != &null {
            if decl_generic_params(o).size() > 0 || decl_is_instance(o) {
                return true
            }

            o = decl_type_owner(o)
        }

        return false
    }

    /// `d` declares a constructor or an operator (`op finally` among them;
    /// both are members of the body, never an extension's): building,
    /// copying or destroying a value of it may run code.
    priv fn _own_special(self, d: *Decl) -> bool {
        var ms = decl_methods(d)
        for var i: usize = 0; i < ms.size(); ++i {
            var *m = ms[i]
            if !is_null_addr(m) && (m->is_operator || decl_is_ctor_of(m, d, self.sc->ctx)) {
                return true
            }
        }

        return false
    }

    /// `f` has no default, or one that is a constant: building it runs no
    /// code and reads no other field. Read off the initializer as written
    /// (a literal, a variant of a plain enum, a `::` path), so the answer
    /// is the same before and after the lowerings that rewrite an
    /// expression; once FieldInitLowering has taken the initializer, off
    /// what it left. A field of record or array type counts only with no
    /// default at all.
    priv fn _default_constant(self, f: *Declarations::FieldDecl) -> bool {
        var *c? = if (f->type_ != &null && unwrap!(f->type_)->canonical != &null) => (canon_unqual(
                      unwrap!(f->type_)->canonical,
                  ))
                  else => &null
        var scalar = c != &null
            && (isa<BuiltinType>(c)
                || isa<PointerType>(c)
                || isa<NullableType>(c)
                || isa_and_present<Declarations::EnumDecl>(
                    if (isa<RecordType>(c)) => (cast<RecordType>(c)->decl) else => &null,
                ))

        if f->init == &null {
            if f->init_fold == Declarations::FieldFold::None {
                return true
            }

            return scalar
                && f->init_fold != Declarations::FieldFold::Thunk
                && f->init_fold != Declarations::FieldFold::Elems
        }

        if !scalar {
            return false
        }

        var *e? = f->init
        while e != &null {
            if isa<ParenExpr>(e) {
                e = cast<ParenExpr>(e)->inner
            } else if isa<TypeCastExpr>(e) {
                e = cast<TypeCastExpr>(e)->operand
            } else if isa<UnaryOperatorExpr>(e)
                && (cast<UnaryOperatorExpr>(e)->op_token.kind == TokenKind::OpMinus
                    || cast<UnaryOperatorExpr>(e)->op_token.kind == TokenKind::OpPlus) {
                e = cast<UnaryOperatorExpr>(e)->operand
            } else {
                break
            }
        }

        if e == &null {
            return false
        }

        if isa<IntegerLiteralExpr>(e)
            || isa<FloatingLiteralExpr>(e)
            || isa<BooleanLiteralExpr>(e)
            || isa<CharacterLiteralExpr>(e)
            || isa<NullLiteralExpr>(e) {
            return true
        }

        // `&null`
        if isa<UnaryOperatorExpr>(e) && isa<NullLiteralExpr>(cast<UnaryOperatorExpr>(e)->operand) {
            return true
        }

        // `.V`
        var *ni? = dyn_cast<NamedInitializerExpr>(e)
        if ni != &null {
            return ni->is_dotted && ni->fields.size() == 0
        }

        // A variant named bare, which is also what `.V` and `E::V` of a
        // plain enum are once VariantInitLowering has run.
        var *id? = dyn_cast<NamedIdentExpr>(e)
        if id != &null {
            return isa_and_present<Declarations::EnumVariantDecl>(
                id->resolved_decl,
            )
        }

        // `E::V`, `Limits::MAX`: a path names no field of this object.
        var *ch? = dyn_cast<ChainExpr>(e)
        if ch == &null || !isa_and_present<NamedIdentExpr>(ch->base) {
            return false
        }

        for var i: usize = 0; i < ch->steps.size(); ++i {
            var *st = ch->steps.get(i)
            if st->access_kind != ChainExpr::AccessKind::ColonColon
                || st->target != ChainExpr::StepTarget::Name
                || st->has_arg_list() {
                return false
            }
        }

        return ch->steps.size() > 0
    }

    /// size_of for a size that names a type (`Buf<sizeof P>`): only what
    /// _stable_size answers, so every file gets the one number.
    pub fn declared_size(self, t: *Type?, size: *u64, align: *u64) -> bool {
        var quiet          = false
        var stack: [*Decl]
        return self._stable_size(t, size, align, &quiet, &stack)
    }

    /// The size and alignment of a value of type `t` as its declaration
    /// alone gives them, and `quiet`: whether such a value is plain bytes
    /// that building by default runs no code for (Declarations::
    /// fields_quiet). Narrower than size_of on purpose: field_plan reads
    /// only this, so a record's order never depends on which lowering has
    /// run. Answered: a builtin, a pointer, a nullable pointer (the
    /// pointer alone, its null the null value), a plain enum, a fixed
    /// array of these, and a plain record of these (_plan). Not answered:
    /// an ADT and any other `T?` (their layout is EnumLayoutLowering's, and
    /// a `T?`'s record is minted by whichever TU lowers it first), a
    /// generic instance, a C++ type.
    priv fn _stable_size(self,
                         t:     *Type?,
                         size:  *u64,
                         align: *u64,
                         quiet: *bool,
                         stack: *[*Decl]) -> bool {
        if t == &null || t->canonical == &null {
            return false
        }

        // size_of's rule for an atomic, over the T this one answers.
        if canon_has_atomic(t->canonical) {
            if !self._stable_size(
                canon_unqual(t->canonical),
                size,
                align,
                quiet,
                stack,
            ) {
                return false
            }

            if *size > *align {
                *align = *size
            }

            return true
        }

        var *c? = canon_unqual(t->canonical)
        if c == &null {
            return false
        }

        if isa<NullableType>(c) {
            var *inner = cast<NullableType>(c)->inner
            if !self._nullable_is_pointer(inner) {
                return false
            }

            *quiet = true
            return self.size_of(inner, size, align)
        }

        if isa<BuiltinType>(c) || isa<PointerType>(c) {
            *quiet = true
            return self.size_of(c, size, align)
        }

        if isa<FixedArrayType>(c) {
            var *fa = cast<FixedArrayType>(c)
            if !fa->has_number() {
                return false
            }

            var es: u64 = 0
            var ea: u64 = 0
            if !self._stable_size(fa->element, &es, &ea, quiet, stack) {
                return false
            }

            *size  = es * (fa->size_bits as u64)
            *align = ea
            return true
        }

        if !isa<RecordType>(c) || c->is_dependent() || c->is_instantiation_dependent() {
            return false
        }

        var *d? = NameLookup::representative(cast<RecordType>(c)->decl)
        if d == &null || decl_is_imported(d) || decl_is_instance(d) {
            return false
        }

        var *en? = dyn_cast<Declarations::EnumDecl>(d)
        if en != &null {
            if en->is_adt {
                return false
            }

            *quiet = true
            return self.size_of(
                self.sc->builtin(plain_enum_storage(en)),
                size,
                align,
            )
        }

        var plan = self._plan(d, stack)
        if !plan.sized {
            return false
        }

        *size  = plan.size
        *align = plan.align
        *quiet = plan.quiet
        return true
    }

    /// `inner?` is the pointer `inner` alone, null its null value: the
    /// Null lang item is niche-filled over a field with a spare bit
    /// pattern (niche_verdict), which a pointer has.
    priv fn _nullable_is_pointer(self, inner: *Type?) -> bool {
        if inner == &null || inner->canonical == &null {
            return false
        }

        if !isa_and_present<PointerType>(canon_unqual(inner->canonical)) {
            return false
        }

        var *nd? = self.sc->nullable_enum()
        return nd != &null
            && self.has_layout(nd)
            && nd->adt_niche_shape
            && self.niche_verdict(nd, inner) == LifecycleTri::Yes
    }

    /// The order `v`'s payload struct stores its fields in, as positions
    /// in `v->payload`, when that is smaller than the declared order;
    /// empty otherwise, and for every variant of an `@layout(declared)`
    /// enum `en`. `start` and `sal`: where the payload starts in its
    /// struct and the alignment that start imposes (a tag in the common
    /// prefix). Only for a variant built whole from its fields' values
    /// (AdtCtorForm::Fields: every field moves as its bytes and is
    /// destroyed as nothing), whose order no program observes.
    fn payload_order(self,
                     en:    *Declarations::EnumDecl,
                     v:     *Declarations::EnumVariantDecl,
                     start: u64,
                     sal:   u64) -> [usize] {
        var none: [usize]
        if AttrFacts::keeps_declared_order(en) {
            return none
        }

        var sizes:  [u64]
        var aligns: [u64]
        var kinds:  [u8]
        var stack:  [*Decl]
        for var j: usize = 0; j < v->payload.size(); ++j {
            var *f      = v->payload[j]
            var fs: u64 = 0
            var fa: u64 = 0
            var fq      = false
            if is_null_addr(f)
                || AttrFacts::align_of(f) != 0
                || !self._stable_size(f->type_, &fs, &fa, &fq, &stack) {
                return none
            }

            sizes.push(fs)
            aligns.push(fa)
            kinds.push(field_free())
        }

        var pick = field_order_pick(kinds, sizes, aligns, start)
        if field_order_size(pick, sizes, aligns, start, sal) >= field_order_size(
            field_order_declared(sizes.size()),
            sizes,
            aligns,
            start,
            sal,
        ) {
            return none
        }

        return pick
    }

    /// Foreign mode: `d_in` is an imported record (or a filled instance
    /// shell of an imported template) whose clang layout DeclImport kept.
    priv fn _foreign_size(self, d_in: *Decl?, size: *u64, align: *u64) -> bool {
        var *d? = d_in
        if d == &null || !decl_is_imported(d) {
            d = NameLookup::representative(d_in)
            if d == &null || !decl_is_imported(d) {
                return false
            }
        }

        var *lay? = decl_layout(d)
        if lay == &null || !lay->known || lay->align_bytes == 0 {
            return false
        }

        *size  = lay->size_bytes
        *align = lay->align_bytes
        return true
    }

    /// Foreign mode: a Kairo generic instance (`Pair<i64>`). Sema never
    /// fills a Kairo instance's shell (C++ instantiates the template the
    /// compiler emits), so it is its pattern laid out by the
    /// _plain_record_size rule, each field's type at the instance's
    /// arguments (_type_at, the substitution ADT instances use). Refused
    /// past what that rule covers: a base, a virtual method, an attribute
    /// on the pattern or a field (they may be layout ones), a field type
    /// built from a parameter other than a pointer.
    priv fn _instance_size(self, c: *Type, size: *u64, align: *u64) -> bool {
        return self._instance_layout(c, size, align, &null, &null)
    }

    /// _instance_size, and where the pattern's field `want` starts in the
    /// instance when both are given (false when it is no field of it).
    priv fn _instance_layout(self,
                             c:     *Type,
                             size:  *u64,
                             align: *u64,
                             want:  *Declarations::FieldDecl?,
                             at:    *u64?,
                             walk:  *ZstWalk? = null) -> bool {
        var *d?            = cast<RecordType>(c)->decl
        var bound: [*Type]
        var *pat?          = self.tu.instance_body(c, &bound)
        if pat == d {
            return false
        }

        var *fields? = self._pattern_fields(pat)
        if fields == &null {
            return false
        }

        // the pattern has no attribute (_any_attr), so _record_extent's
        // `@packed` / `@align` rules change nothing here
        var fl:     [*Declarations::FieldDecl]
        var sizes:  [u64]
        var aligns: [u64]
        var k:      usize                      = usize::MAX
        for var i: usize = 0; i < fields->size(); ++i {
            var *f = (*fields)[i]
            if is_null_addr(f) || f->is_static() {
                continue
            }

            var *ft?     = self._field_type_in(c, f->type_)
            var fs:  u64 = 0
            var fa:  u64 = 0
            if ft == &null || !self._field_bytes(f, ft, &fs, &fa) {
                return false
            }

            if f == want {
                k = fl.size()
            }

            fl.push(f)
            sizes.push(fs)
            aligns.push(fa)
        }

        if want != &null && k == usize::MAX {
            return false
        }

        if walk != &null {
            unwrap!(walk)->fields  = fl.copy()
            unwrap!(walk)->pattern = true
        }

        self._record_extent(
            unwrap!(pat),
            fl,
            field_order_declared(fl.size()),
            sizes,
            aligns,
            size,
            align,
            k,
            at,
            walk,
        )

        return true
    }

    /// The body's field type `ft` at the instance `c` (TypeUtil::
    /// instance_body: a selected partial's fields are typed over its own
    /// parameters, bound as the selection bound them): _type_at, and
    /// with `instances` any type built from the parameters (`Pair<T>`,
    /// `[T; 0]`) through Substitution, which names the instance it reaches
    /// as typing a member of `c` would.
    priv fn _field_type_in(self, c: *Type, ft: *Type?) -> *Type? {
        var bound: [*Type]
        var *pat?                    = self.tu.instance_body(c, &bound)
        var args:  FrozenList<*Type>
        if bound.size() > 0 {
            args.from_raw(unsafe (unwrap!(bound.c_ptr_mutable()) as unsafe *(*Type)), bound.size())
        }

        var *t? = self._type_at(pat, args, ft)
        if t != &null {
            return t
        }

        if !self.instances || ft == &null {
            return &null
        }

        var s = Substitution(self.sc)
        s.bind_from_record(c)
        var *r? = s.substitute(if (unwrap!(ft)->canonical != &null) => (unwrap!(ft)->canonical) else => ft)
        if r == &null || r->is_dependent() || r->is_instantiation_dependent() {
            return &null
        }

        return r
    }

    /// `d`, or one of its fields, carries an attribute (a layout one or
    /// not: the instance path does not tell them apart), `@overlap` aside.
    priv fn _any_attr(self, d: *Decl) -> bool {
        if d->has_attribute() {
            return true
        }

        var *cd? = dyn_cast<Declarations::ClassDecl>(d)
        var *sd? = dyn_cast<Declarations::StructDecl>(d)
        if cd != &null {
            for var i: usize = 0; i < cd->fields.size(); ++i {
                if !is_null_addr(cd->fields[i]) && AttrFacts::has_attr_but_overlap(cd->fields[i]) {
                    return true
                }
            }
        } else if sd != &null {
            for var i: usize = 0; i < sd->fields.size(); ++i {
                if !is_null_addr(sd->fields[i]) && AttrFacts::has_attr_but_overlap(sd->fields[i]) {
                    return true
                }
            }
        }

        return false
    }

    priv fn _round(self, n: u64, a: u64) -> u64 {
        if a <= 1 {
            return n
        }

        return (n + a - 1) / a * a
    }

    /// # layout twins (foreign mode; and _compiler_needs_twin)
    ///
    /// The class EmitIR writes for a Kairo record with a base or a virtual
    /// method has a layout only clang computes: the Itanium rules for
    /// bases, the vtable pointer's place, and above all tail padding: a
    /// derived class's fields go into a NON-POD base's tail padding, and
    /// whether the emitted base is POD is clang's verdict on what the
    /// emitter wrote (a default member initializer, a constructor, a
    /// private field each make it non-POD). So a twin of the emitted class
    /// is built in a header set's ASTContext (TypeExport, "layout twins")
    /// with every input those rules read, mirrored from
    /// InterfaceEmitter::_record_def, and clang lays it out. A twin is
    /// built per query and never reused (TypeExport's twin_begin). What
    /// cannot be mirrored exactly is refused, never guessed.

    /// `c` is a Kairo record (or an instance of a generic one) only a twin
    /// answers: a class with a base or a virtual method of its own, a
    /// pattern with a layout attribute behind an instance, or a `@packed`
    /// record with a field of record type (clang does not pack a non-POD
    /// class member, which _plain_record_size would).
    priv fn _needs_twin(self, c: *Type) -> bool {
        var *d? = cast<RecordType>(c)->decl
        if d == &null || decl_is_imported(d) {
            return false
        }

        var *pat? = NameLookup::representative(decl_pattern(d))
        if pat == &null || decl_is_imported(pat) || isa<Declarations::EnumDecl>(pat) {
            return false
        }

        // A union: size_of has no rule for one (kals' own union rule covers
        // a union's hover, not a field of union type); clang lays it out.
        if isa<Declarations::UnionDecl>(pat) {
            return true
        }

        var *cd? = dyn_cast<Declarations::ClassDecl>(pat)
        if cd != &null && cd->derives_list.size() > 0 {
            return true
        }

        if self._twin_own_virtual(pat) {
            return true
        }

        if decl_is_instance(d) && pat != d && self._any_attr(pat) {
            return true
        }

        return self._packed_record_member(pat)
    }

    /// Compiler mode's share of _needs_twin: a plain (non-generic, local)
    /// struct or class _plain_record_size would otherwise answer, packed,
    /// with a record member. Everything else _needs_twin names is refused
    /// by the plain rule already.
    priv fn _compiler_needs_twin(self, c: *Type) -> bool {
        var *d? = NameLookup::representative(cast<RecordType>(c)->decl)
        if d == &null || decl_is_imported(d) || decl_is_instance(d) {
            return false
        }

        if (!isa<Declarations::StructDecl>(d)) && !isa<Declarations::ClassDecl>(d) {
            return false
        }

        return self._packed_record_member(d)
    }

    /// `pat` is a `@packed` Kairo record with a field of record type (or
    /// an array of one, or a `T?`). Whether clang packs that member is its
    /// POD verdict on the member's EMITTED class: a default member
    /// initializer the emitter writes (`{}` on every number), a constructor,
    /// a private field each make it non-POD, and a non-POD member keeps its
    /// own alignment (and on some targets clang packs it anyway). Only a
    /// twin knows that, so the compiler's own size_of asks one here too:
    /// the plain rule packed every member, and an ADT over such a
    /// record failed the static_assert beside it.
    priv fn _packed_record_member(self, pat: *Decl) -> bool {
        if !AttrFacts::is_packed(pat) {
            return false
        }

        var fields = self._twin_fields_of(pat)
        for var i: usize = 0; i < fields.size(); ++i {
            var *f = fields[i]
            if is_null_addr(f) || f->is_static() || f->type_ == &null || unwrap!(f->type_)->canonical == &null {
                continue
            }

            var *ft? = canon_unqual(unwrap!(f->type_)->canonical)
            while ft != &null && isa<FixedArrayType>(ft) {
                ft = canon_unqual(cast<FixedArrayType>(ft)->element)
            }

            if ft != &null && (isa<RecordType>(ft) || isa<NullableType>(ft)) {
                return true
            }
        }

        return false
    }

    /// A packed record of one byte and the field `f`, whose type has the twin
    /// `ft`, `f` packed itself when `pack`. Null where the type has none
    priv fn _twin_member(self,
                         tx:   *TypeExport,
                         ft:   clang::QualType,
                         f:    *Declarations::FieldDecl,
                         pack: bool) -> clang::QualType {
        if ft.isNull() {
            return ft
        }

        var unsafe *rd = tx->twin_begin(false)
        tx->twin_field(
            rd,
            tx->twin_scalar(self.sc->builtin(BuiltinKind::U8)),
            true,
            true,
            0,
            0,
        )

        tx->twin_field(rd, ft, true, true, AttrFacts::align_of(f), 1, pack)
        return tx->twin_end(rd, true, 0)
    }

    /// The first base of the packed class `pat`, laid out as `c`, that clang
    /// leaves at its alignment, or null. The Itanium layout packs no base, the
    /// Microsoft one each. A base whose layout is not known is passed over
    priv fn _unpacked_base(self, c: *Type, pat: *Decl, inst: bool) -> *Declarations::InheritEdge? {
        var *cd? = dyn_cast<Declarations::ClassDecl>(pat)
        if cd == &null || self.sc->ms_abi() {
            return &null
        }

        for var i: usize = 0; i < cd->derives_list.size(); ++i {
            var *e = cd->derives_list.get(i)
            if is_null_addr(e) || is_null_addr(e->base) {
                continue
            }

            var *bt? = if (inst) => (self._field_type_in(c, e->base)) else => (e->base)
            var *rec? = if (bt != &null) => (canon_unqual(unwrap!(bt)->canonical)) else => &null
            var lay   = TwinLayout()
            if rec != &null
                && isa<RecordType>(rec)
                && self._twin_layout(unwrap!(rec), &lay, true)
                && lay.align > 1 {
                return e
            }
        }

        return &null
    }

    /// SC518W at the first field of the `@packed` record `t` that clang leaves
    /// at its type's alignment on this target: `packed` on the class does not
    /// reach a field of non-POD class type, `packed` on the field does, and
    /// the packed layout named is that one. The Darwin and Microsoft layouts
    /// pack every field, so nothing is said there; a base is named before any
    /// field (_unpacked_base). Once per record; for a generic one once per
    /// instance, `inst_at` the use that made it
    pub fn report_unpacked(self, t: *Type, inst_at: SourceRange) {
        var *c? = canon_unqual(t)
        var *d? = if (c != &null && isa<RecordType>(c)) => (cast<RecordType>(c)->decl) else => &null
        var *pat? = NameLookup::representative(decl_pattern(d))
        if pat == &null || !AttrFacts::is_packed(pat) {
            return
        }

        // a partial specialization has fields of its own, which no twin has
        var inst           = decl_is_instance(d)
        var bound: [*Type]
        if inst && self.tu.instance_body(unwrap!(c), &bound) != pat {
            return
        }

        var real = TwinLayout()
        var full = TwinLayout()
        var known = self._twin_layout(unwrap!(c), &real, true)
            && self._twin_layout(unwrap!(c), &full, true, true)
        if known && real.same(full) {
            return
        }

        var rec = self.tu.str(t)
        var *e? = self._unpacked_base(unwrap!(c), unwrap!(pat), inst)
        if e != &null {
            var base = self.tu.str(e->base)
            self._unpacked_at(
                e->range,
                f"base '{base}'",
                "a base class keeps its alignment here",
                "Windows (msvc) packs a base; macOS, Linux, FreeBSD, Windows (gnu), WebAssembly and UEFI do not",
                f"hold it as an array field, which is packed on every target: '[{base}; 1]'",
                rec,
                &real,
                &full,
                known,
                inst_at,
            )

            return
        }

        var fields = self._twin_fields_of(pat)
        for var i: usize = 0; i < fields.size(); ++i {
            var *f = fields[i]
            if is_null_addr(f) || f->is_static() || f->is_anonymous_union || f->type_ == &null {
                continue
            }

            var *ft? = if (inst) => (self._field_type_in(unwrap!(c), f->type_)) else => (f->type_)
            ft = if (ft != &null) => (canon_unqual(unwrap!(ft)->canonical)) else => &null
            var kept = TwinLayout()
            var want = TwinLayout()
            if ft == &null
                || !self._twin_layout(unwrap!(ft), &kept, true, false, f)
                || !self._twin_layout(unwrap!(ft), &want, true, true, f)
                || kept.same(want) {
                continue
            }

            self._unpacked_at(
                f->range,
                f"field '{decl_name(f, self.sc->ctx)}'",
                "a field of record type keeps its alignment here",
                "macOS and Windows (msvc) pack such a field; Linux, FreeBSD, Windows (gnu), WebAssembly and UEFI do not",
                f"an array is packed on every target: '[{self.tu.str(f->type_)}; 1]'",
                rec,
                &real,
                &full,
                known,
                inst_at,
            )

            return
        }
    }

    /// The report of report_unpacked at `at`, where `who` stands in the record
    /// `rec`, laid out as `real` and packed as `full` where both are `known`.
    /// `why` labels it, `which` names the targets, `way` the spelling that is
    /// packed on all of them
    priv fn _unpacked_at(self,
                         at:          SourceRange,
                         const who:   string,
                         const why:   string,
                         const which: string,
                         const way:   string,
                         const rec:   string,
                         real:        *TwinLayout,
                         full:        *TwinLayout,
                         known:       bool,
                         inst_at:     SourceRange) {
        var how = f"the size of '{rec}' is not known here"
        if known && real->size != full->size {
            how = f"'{rec}' is {real->size} bytes; packed, it would be {full->size}"
        } else if known && real->align != full->align {
            how = f"'{rec}' is aligned to {real->align}; packed, it would be aligned to {full->align}"
        } else if known {
            var k: usize = 0
            while real->offs[k] == full->offs[k] {
                k += 1
            }

            how = f"'{rec}' has a field at offset {real->offs[k] / 8}; packed, that field would be at {full->offs[k] / 8}"
        }

        var b = self.sc->diag->report(
            DiagID::SC518W,
            at.start,
            f"{who} is not packed on this target: {how}",
        )

        b.first(at, why)
        if inst_at.start.is_valid() {
            b.note(inst_at.start, f"'{rec}' is instantiated here")->child_first(
                inst_at,
            )
        }

        b.note(which)
        b.note(way)
        b.emit()
    }

    /// The header sets a twin may be built in, best first: the asking TU's
    /// own (it names what the record's C++ parts need), the record's TU's,
    /// then the nearest one through the asking TU's imports: a file with
    /// no `ffi` import still has a clang AST in reach (the builtins' sets),
    /// and a twin of Kairo-only parts needs nothing more than the target.
    priv fn _twin_sets(self, d: *Decl?) -> [unsafe *HeaderSet] {
        var out:   [unsafe *HeaderSet]
        var *mine?                     = self.sc->tu
        if mine != &null && mine->header_set != &null {
            out.push(unsafe (mine->header_set as unsafe *HeaderSet))
        }

        var *dtu? = Speller::tu_of(d)
        if dtu != &null && dtu->header_set != &null {
            var unsafe *hs = unsafe (dtu->header_set as unsafe *HeaderSet)
            if out.size() == 0 || out[0] != hs {
                out.push(hs)
            }
        }

        if out.size() > 0 || mine == &null || is_null_addr(self.sc->g) {
            return out
        }

        // Breadth first over the import edges, nearest TU first; bounded.
        var queue: [*TranslationUnit]
        var seen:  [u32]
        queue.push(mine)
        seen.push(mine->fid)
        var at: usize = 0
        while at < queue.size() && at < 512 {
            var *tu = queue[at]
            at += 1
            if tu->header_set != &null {
                out.push(unsafe (tu->header_set as unsafe *HeaderSet))
                return out
            }

            for var i: usize = 0; i < tu->import_edges.size(); ++i {
                var fid = tu->import_edges.get(i)->target_fid
                var dup = false
                for var j: usize = 0; j < seen.size(); ++j {
                    if seen[j] == fid {
                        dup = true
                        break
                    }
                }

                if dup {
                    continue
                }

                seen.push(fid)
                var *ctx? = self.sc->g->get_context(fid)
                if ctx != &null && ctx->tu != &null {
                    queue.push(unwrap!(ctx->tu))
                }
            }
        }

        return out
    }

    /// size_of for a record _needs_twin names: its twin's clang layout, in
    /// the first set that can spell every part of it.
    priv fn _twin_size(self, c: *Type, size: *u64, align: *u64) -> bool {
        var lay = TwinLayout()
        if !self._twin_layout(c, &lay) {
            return false
        }

        *size  = lay.size
        *align = lay.align
        return true
    }

    /// _twin_size with the fields' offsets. `wide`: TwinMemo::wide. `pack`: as if each field of `c` were
    /// packed itself. `member`, a field of type `c`: the layout of a packed
    /// record of one byte and that field, which tells whether clang packs it
    priv fn _twin_layout(self,
                         c:      *Type,
                         out:    *TwinLayout,
                         wide:   bool                     = false,
                         pack:   bool                     = false,
                         member: *Declarations::FieldDecl? = null) -> bool {
        var *at? = if (member != &null) => (unsafe (member as *Decl))
                   else => (cast<RecordType>(c)->decl)
        var sets = self._twin_sets(at)
        for var i: usize = 0; i < sets.size() && i < 3; ++i {
            var unsafe *hs = sets[i]
            if hs == &null || !hs->alive() {
                continue
            }

            var unsafe *cctx = hs->ast()
            if cctx == &null {
                continue
            }

            // The set's AST is shared with every TU's parallel Sema: the
            // twin is built under its lock, as a fill is (ForeignInstantiate).
            var slock = kairo::std::LockGuard(*hs->sema_lock())
            var tx   = TypeExport(cctx, hs->sema(), unsafe (hs as unsafe *void))
            var was  = tx.twin_quiet(true)
            var memo = TwinMemo()
            memo.wide = wide
            if pack && member == &null {
                memo.pack = c
            }

            var unc = false
            var q   = self._twin_type(&tx, c, &memo, 0, &unc)
            if member != &null {
                q = self._twin_member(&tx, q, unwrap!(member), pack)
            }

            var ok = (!q.isNull()) && tx.twin_measure(q, &out->size, &out->align)
            if ok {
                tx.twin_offsets(q, &out->offs)
            }

            tx.twin_quiet(was)
            if ok {
                return true
            }
        }

        return false
    }

    /// The twin of a field's or base's type `t`: a scalar as itself, a
    /// Kairo record as its own twin, an ADT or `T?` as a non-POD blob of the
    /// compiler's size, an imported type as clang has it. `unc` is set
    /// when the result is a record whose POD bit is not certain (see
    /// _twin_record); null on anything else.
    priv fn _twin_type(self,
                       tx:    *TypeExport,
                       t:     *Type?,
                       memo:  *TwinMemo,
                       depth: u32,
                       unc:   *bool) -> clang::QualType {
        *unc = false
        if t == &null || depth > 64 {
            return clang::QualType()
        }

        var *c? = canon_unqual(
            if (t->canonical != &null) => (t->canonical) else => t,
        )

        if c == &null {
            return clang::QualType()
        }

        // Pointer-shaped whatever it points at (`unsafe *T` in an instance's
        // field still names the parameter): a pointer's layout is its own.
        if isa<PointerType>(c) || isa<FunctionPointerType>(c) {
            return tx->twin_scalar(c)
        }

        if c->is_dependent() || c->is_instantiation_dependent() {
            return clang::QualType()
        }

        if isa<NullableType>(c) {
            return self._twin_blob(tx, c)
        }

        if isa<BuiltinType>(c) && cast<BuiltinType>(c)->lang_decl != &null {
            // `string` and the other lang items: the record they are.
            var *ld? = NameLookup::representative(
                cast<BuiltinType>(c)->lang_decl,
            )

            if ld == &null || is_null_addr(self.sc->types) {
                return clang::QualType()
            }

            return self._twin_type(
                tx,
                self.sc->types->record(ld, &null),
                memo,
                depth + 1,
                unc,
            )
        }

        if !isa<RecordType>(c) && !isa<FixedArrayType>(c) {
            return tx->twin_scalar(c)
        }

        if isa<FixedArrayType>(c) {
            var *fa = cast<FixedArrayType>(c)
            if !fa->has_number() || fa->size_bits == 0 {
                return clang::QualType()
            }

            var el = self._twin_type(tx, fa->element, memo, depth + 1, unc)
            if el.isNull() {
                return el
            }

            return tx->twin_array(el, (fa->size_bits as u64))
        }

        var *d? = cast<RecordType>(c)->decl
        if d == &null {
            return clang::QualType()
        }

        var *pat? = NameLookup::representative(decl_pattern(d))
        if decl_is_imported(d) || (pat != &null && decl_is_imported(pat)) {
            return tx->twin_foreign(c)
        }

        var *en? = dyn_cast_if_present<Declarations::EnumDecl>(pat)
        if en != &null {
            if !en->is_adt {
                return tx->twin_scalar(self.sc->builtin(enum_niche_kind(en)))
            }

            return self._twin_blob(tx, c)
        }

        var q = self._twin_record(tx, c, memo, depth, unc)
        if q.isNull() && memo->wide && AttrFacts::has_bitfield(pat) && !AttrFacts::is_packed(pat) {
            return self._twin_blob(tx, c)
        }

        return q
    }

    /// A non-POD blob of `c`'s size and alignment (an ADT, a `T?`).
    priv fn _twin_blob(self, tx: *TypeExport, c: *Type) -> clang::QualType {
        var s: u64 = 0
        var a: u64 = 0
        if !self.size_of(c, &s, &a) {
            return clang::QualType()
        }

        return tx->twin_blob(s, a)
    }

    /// The twin of Kairo struct, class or union type `c` (an instance:
    /// its pattern's members at its arguments), as InterfaceEmitter::
    /// _record_def writes the class:
    ///
    ///   - its bases in `derives` order, each `virtual` as written (every
    ///     base is public: InterfaceEmitter::_base_access);
    ///   - a virtual method when it declares one (abi virtual / override, or
    ///     `= virtual`): clang places the vtable pointer and picks the
    ///     primary base, as for the emitted class;
    ///   - every non-static field in order, with its `@align`, a default
    ///     member initializer exactly where the emitter writes one
    ///     (_twin_nsdmi), at the access it is written at (_twin_public);
    ///     an anonymous union as a member of its union's twin;
    ///   - a user-provided special member when the class has one (a
    ///     constructor or `op finally` with a body, a derived `op =` with
    ///     one): only its effect on the POD bit is mirrored;
    ///   - `@packed` / `@align` on the record.
    ///
    /// `unc`: the POD bit clang gives the twin may differ from the emitted
    /// class's: some input was not certain (a compiler-made field's
    /// access, a constrained `op =`) and the twin came out POD, the
    /// side that input could flip. It only matters where the POD bit is
    /// read: this record as a base, or as a member of a packed record. The
    /// record's own size never depends on its own POD bit.
    priv fn _twin_record(self,
                         tx:    *TypeExport,
                         c:     *Type,
                         memo:  *TwinMemo,
                         depth: u32,
                         unc:   *bool) -> clang::QualType {
        for var i: usize = 0; i < memo->keys.size(); ++i {
            if memo->keys[i] == c {
                *unc = memo->unc[i] != 0
                return memo->qs[i]
            }
        }

        var *d?   = cast<RecordType>(c)->decl
        var *pat? = NameLookup::representative(decl_pattern(d))
        if pat == &null {
            return clang::QualType()
        }

        var inst = decl_is_instance(d) && pat != NameLookup::representative(d)
        if (!inst) && decl_generic_params(pat).size() > 0 {
            return clang::QualType()
        }

        var args = self.tu.record_args(c)
        var *sd? = dyn_cast<Declarations::StructDecl>(pat)
        var *cd? = dyn_cast<Declarations::ClassDecl>(pat)
        var *ud? = dyn_cast<Declarations::UnionDecl>(pat)
        if sd != &null
            && (sd->adt_of != &null || (sd->tuple_arity > 0 && !memo->wide) || sd->is_adt_payload) {
            return clang::QualType()
        }

        if sd == &null && cd == &null && ud == &null {
            return clang::QualType()
        }

        // A twin carries no bit-field width and no cap of `@pack(N)` above
        // 1, so it would answer another layout: no answer.
        if AttrFacts::pack_of(pat) > 1 || AttrFacts::has_bitfield(pat) {
            return clang::QualType()
        }

        var        packed  = AttrFacts::is_packed(pat)
        var        any_unc = false
        var unsafe *rd     = tx->twin_begin(ud != &null)

        if cd != &null && cd->derives_list.size() > 0 {
            var bq   = llvm::SmallVector<clang::QualType, 2>()
            var virt = llvm::SmallVector<u8, 2>()
            for var i: usize = 0; i < cd->derives_list.size(); ++i {
                var *e = cd->derives_list.get(i)
                if is_null_addr(e) || is_null_addr(e->base) {
                    return clang::QualType()
                }

                var *bt? = e->base
                if inst {
                    bt = self._type_at(pat, args, e->base)
                    if bt == &null && self.instances {
                        bt = self._field_type_in(c, e->base)
                    }
                }

                var bunc = false
                var bqt  = self._twin_type(tx, bt, memo, depth + 1, &bunc)
                // A base lays out by its data size, which only a record
                // has, and by its POD bit, which must be certain.
                if bqt.isNull() || bqt->getAsCXXRecordDecl() == &null || bunc {
                    return clang::QualType()
                }

                bq.push_back(bqt)
                virt.push_back(
                    if (e->is_virtual) => (1 as u8) else => (0 as u8),
                )
            }

            if !tx->twin_bases(
                rd,
                Slice<const clang::QualType>(bq.data(), bq.size()),
                Slice<const u8>(virt.data(), virt.size()),
            ) {
                return clang::QualType()
            }
        }

        if self._twin_own_virtual(pat) {
            tx->twin_virtual(rd)
        }

        var fields          = self._twin_fields_of(pat)
        var payload         = sd != &null && sd->is_adt_payload
        var first           = true
        var own_align       = false
        var n:        usize = 0
        for var i: usize = 0; i < fields.size(); ++i {
            var *f = fields[i]
            if is_null_addr(f) || f->is_static() {
                continue
            }

            own_align = own_align || AttrFacts::align_of(f) > 1
            var ft  = clang::QualType()
            var fu  = false
            var nsd = false
            if f->is_anonymous_union {
                ft = self._twin_anon_union(
                    tx,
                    pat,
                    args,
                    inst,
                    f,
                    memo,
                    depth,
                    unsafe &fu,
                )
            } else {
                var *t? = f->type_
                if inst {
                    t = self._type_at(pat, args, f->type_)
                    if t == &null && self.instances {
                        t = self._field_type_in(c, f->type_)
                    }
                }

                // a wrapped zero-sized member overlaps its neighbours and
                // takes no byte: left out, unless over-aligned, which the
                // twin cannot say without a member, so no answer
                if zst_field_form(f) != ZstFieldForm::Plain && self.is_zero_sized(t) {
                    var zsz: u64 = 0
                    var zal: u64 = 0
                    if !self.size_of(t, &zsz, &zal) || zal > 1 {
                        return clang::QualType()
                    }

                    continue
                }

                ft    = self._twin_type(tx, t, memo, depth + 1, &fu)
                nsd   = self._twin_nsdmi(f, ud != &null, first, payload)
                first = false
            }

            if ft.isNull() {
                return clang::QualType()
            }

            // A packed record packs a member of POD class type and not one
            // of non-POD type: the member's bit must be certain.
            if fu && packed {
                return clang::QualType()
            }

            if fu {
                any_unc = true
            }

            var pub_ = self._twin_public(f, pat, cd)
            if pub_ < 0 {
                any_unc = true
            }

            tx->twin_field(
                rd,
                ft,
                nsd,
                pub_ != 0,
                AttrFacts::align_of(f),
                n,
                memo->pack == c,
            )

            n += 1
        }

        var sm = self._twin_user_special(pat)
        if sm < 0 {
            any_unc = true
        }

        if sm > 0 {
            tx->twin_user_dtor(rd)
        }

        // `#pragma pack(1)` packs a base too, but takes a field's own
        // `@align` with it: such a class has no packed twin
        var bases = memo->pack == c && cd != &null && cd->derives_list.size() > 0
        if bases && own_align {
            return clang::QualType()
        }

        var q = tx->twin_end(rd, packed, AttrFacts::align_of(pat), bases)
        if q.isNull() {
            return q
        }

        *unc = any_unc && TypeExport::twin_pod(q)
        memo->keys.push(c)
        memo->qs.push(q)
        memo->unc.push(if (*unc) => (1 as u8) else => (0 as u8))
        return q
    }

    /// The anonymous union field `f` of `pat` (`union { ... }` in the
    /// emitted class, _anon_union_field): a union of its members, none
    /// with an initializer, each public.
    priv fn _twin_anon_union(self,
                             tx:         *TypeExport,
                             pat:        *Decl,
                             const args: FrozenList<*Type>,
                             inst:       bool,
                             f:          *Declarations::FieldDecl,
                             memo:       *TwinMemo,
                             depth:      u32,
                             unc:        unsafe *bool) -> clang::QualType {
        *unc = false
        if f->type_ == &null || unwrap!(f->type_)->canonical == &null {
            return clang::QualType()
        }

        var *uc? = canon_unqual(unwrap!(f->type_)->canonical)
        if uc == &null || !isa<RecordType>(uc) {
            return clang::QualType()
        }

        var *u? = dyn_cast_if_present<Declarations::UnionDecl>(
            NameLookup::representative(cast<RecordType>(uc)->decl),
        )

        if u == &null {
            return clang::QualType()
        }

        var unsafe *rd       = tx->twin_begin(true)
        var        n:  usize = 0
        for var i: usize = 0; i < u->fields.size(); ++i {
            var *m = u->fields[i]
            if is_null_addr(m) || m->is_static() {
                continue
            }

            var *t? = m->type_
            if inst {
                t = self._type_at(pat, args, m->type_)
            }

            var mu = false
            var mt = self._twin_type(tx, t, memo, depth + 1, &mu)
            if mt.isNull() || mu {
                return clang::QualType()
            }

            tx->twin_field(rd, mt, false, true, 0, n)
            n += 1
        }

        return tx->twin_end(rd, false, 0)
    }

    /// The emitted field has a default member initializer: a folded one
    /// (InterfaceEmitter::_field_default), else `{}`: a union's first
    /// member, or a field field_zero_by_default names, else `= T()` for one
    /// field_list_init_refused names. Never in an ADT's payload struct.
    priv fn _twin_nsdmi(self,
                        f:        *Declarations::FieldDecl,
                        is_union: bool,
                        first:    bool,
                        payload:  bool) -> bool {
        if f->init_fold != Declarations::FieldFold::None {
            return true
        }

        if payload {
            return false
        }

        if is_union {
            return first
        }

        return field_zero_by_default(f) || field_list_init_refused(f)
    }

    /// The emitted field is public: 1, 0, or -1 when that is not certain
    /// here (a compiler-made field keeps whatever access it was made with). A struct's or union's fields always are, and a class's
    /// when it writes no constructor (Speller::cxx_vis, an aggregate);
    /// otherwise its Kairo visibility as InterfaceEmitter::_cxx_vis and
    /// _access spell it: `pub` and `internal` public, `priv` private, an
    /// unmarked variable private unless its default is protected, `prot`
    /// public in a module and protected outside one.
    priv fn _twin_public(self,
                         f:   *Declarations::FieldDecl,
                         pat: *Decl,
                         cd:  *Declarations::ClassDecl?) -> i8 {
        if cd == &null {
            return 1
        }

        var has_ctor = false
        for var i: usize = 0; i < cd->methods.size(); ++i {
            var *m = cd->methods[i]
            if !is_null_addr(m) && self._twin_is_ctor(m, pat) {
                has_ctor = true
                break
            }
        }

        if !has_ctor {
            return 1
        }

        var fdl: *Decl = f
        if fdl->is_implicit {
            return -1
        }

        var v = (unwrap!(visibility_decl(fdl))->visibility as u8)

        if v == vis_pub() || v == vis_internal() {
            return 1
        }

        if v == vis_priv() {
            return 0
        }

        if v == vis_prot() {
            return if (tu_module_dir(Speller::tu_of(fdl)).is_empty()) => (0) else => 1
        }

        if v == vis_none() {
            return if (default_visibility_of(fdl) == VisibilityKind::Protected) => (1) else => 0
        }

        return -1
    }

    /// `m` is a constructor of `owner`: a method named after it.
    priv fn _twin_is_ctor(self, m: *Declarations::FunctionDecl, owner: *Decl) -> bool {
        if m->is_operator || !m->is_method() {
            return false
        }

        return sema_dump_decl_name(self.sc->ctx, m) == sema_dump_decl_name(
            self.sc->ctx,
            owner,
        )
    }

    /// The emitted class has a user-provided special member: 1, 0, or -1
    /// when that depends on the instance (a constrained `op =`). A
    /// constructor or `op finally` is user-provided unless `= default` or
    /// `= delete` (clang keeps a defaulted one POD, areDefaultedSMFStillPOD);
    /// the derived `op =` is when it has a body (AssignForm::Body). The
    /// defaulted transfers _implicit_transfers writes are not.
    priv fn _twin_user_special(self, pat: *Decl) -> i8 {
        var methods = create_empty_frozen_list<*Declarations::FunctionDecl>()
        var form    = Declarations::AssignForm::Implicit
        var *cd?    = dyn_cast<Declarations::ClassDecl>(pat)
        var *sd?    = dyn_cast<Declarations::StructDecl>(pat)
        var *ud?    = dyn_cast<Declarations::UnionDecl>(pat)
        if cd != &null {
            methods = cd->methods
            form    = cd->assign_form
        } else if sd != &null {
            methods = sd->methods
            form    = sd->assign_form
        } else if ud != &null {
            methods = ud->methods
        }

        for var i: usize = 0; i < methods.size(); ++i {
            var *m = methods[i]
            if is_null_addr(m) {
                continue
            }

            var dtor = m->is_operator
                && m->op_token.size() > 0
                && m->op_token[0].kind == TokenKind::KwFinally
            if (!dtor) && !self._twin_is_ctor(m, pat) {
                continue
            }

            if m->body_kind != Declarations::FnBodyKind::Default
                && m->body_kind != Declarations::FnBodyKind::Delete {
                return 1
            }
        }

        if form == Declarations::AssignForm::Body {
            return 1
        }

        if form == Declarations::AssignForm::Constrained {
            return -1
        }

        return 0
    }

    /// `d` declares a virtual method itself (TypeExport::_own_virtual).
    priv fn _twin_own_virtual(self, d: *Decl) -> bool {
        var *cd? = dyn_cast<Declarations::ClassDecl>(d)
        if cd == &null {
            return false
        }

        for var i: usize = 0; i < cd->methods.size(); ++i {
            var *m = cd->methods[i]
            if is_null_addr(m) {
                continue
            }

            if m->abi == Declarations::AbiKind::Virtual
                || m->abi == Declarations::AbiKind::Override
                || m->body_kind == Declarations::FnBodyKind::Virtual {
                return true
            }
        }

        return false
    }

    /// The fields a twin of `d` declares, in the order `d` stores them.
    priv fn _twin_fields_of(self, d: *Decl) -> FrozenList<*Declarations::FieldDecl> {
        return decl_stored_fields(d)
    }

    /// Every generic ADT instance the registry holds gets the shape and size
    /// predicted for it (InstanceEntry::adt_shape / adt_size), which
    /// InterfaceEmitter pins with static_asserts. Run once, after the last
    /// lowering: an instance minted late (a `T?` NullableTypeLowering gives
    /// its record) is in the registry by then.
    ///
    /// Once per entry for the build (InstanceLatch::LayoutSwept): an entry
    /// is claimed when every fact it can get is written, and never laid out
    /// again; one still missing a fact (no layout yet, an opaque shape, a
    /// size or id this TU cannot know) is asked again by the next sweep.
    /// The entries whose panic set was formed in this TU are swept here
    /// whatever their latch: the register-cliff remark is this TU's.
    pub fn sweep(self) {
        if is_null_addr(self.sc->instances) {
            return
        }

        // Only entries keyed at or before this group's rank: a later
        // group's front may be minting and TYPING the records an entry it
        // minted names (size_of walks their fields) on another thread right
        // now. Its own sweep, after its front, sees them whole, and nothing
        // before it reads adt_shape (InterfaceEmitter, after all of Sema).
        // A one-thread run holds nothing past the group: same output. The
        // whole of this group's rank (high 32 bits; the low ones are the
        // schedule step, sema_sub): every member of it is on this thread.
        var cap: u64 = *sema_mint_rank()
        if cap != u64::MAX {
            cap = cap | 0xFFFFFFFF
        }

        var *reg                  = self.sc->instances
        var all: [*InstanceEntry]
        reg->pending(
            InstanceLatch::LayoutSwept,
            &all,
            cap,
            &null,
            self.sc->ctx->fid,
        )

        for var i: usize = 0; i < all.size(); ++i {
            var *e   = all[i]
            var *en? = dyn_cast_if_present<Declarations::EnumDecl>(e->primary)
            if en == &null {
                if self._sweep_record(e) {
                    reg->claim(e, InstanceLatch::LayoutSwept)
                }

                continue
            }

            if !self.has_layout(en) || e->decl == &null {
                continue
            }

            var *t? = self.sc->types->record(e->decl, unsafe &e->args) // an instance's type names its shell and its arguments.
            if t == &null {
                continue
            }

            // Dependent for good: canonical args do not change.
            if t->is_dependent() || t->is_instantiation_dependent() {
                reg->claim(e, InstanceLatch::LayoutSwept)
                continue
            }

            var shape = self.shape_at(t)
            if shape == AdtShape::Opaque {
                continue
            }

            e->adt_shape = if (shape == AdtShape::Niche) => (2) else => 1
            var sz:  u64 = 0
            var al:  u64 = 0
            var done     = self.size_of(t, &sz, &al)
            if done {
                e->adt_size = sz
            }

            if en->adt_explicit_tags && !self._sweep_type_ids(e, en, t, sz) {
                done = false
            }

            if en->adt_union_align > 0 {
                var po: u64 = 0
                if self.payload_offset(t, &po) {
                    e->payload_offset = po
                } else {
                    done = false
                }
            }

            if done {
                reg->claim(e, InstanceLatch::LayoutSwept)
            }
        }
    }

    /// A struct or class instance `e` in the sweep. Its pattern laid out at
    /// its arguments (instance_walk): a stored field the backend puts
    /// elsewhere is SC442E at the use that made it live; else each
    /// zero-sized-capable field C++ can name from outside gets its offset
    /// (InstanceEntry::zst_fields / zst_offsets), which InterfaceEmitter
    /// pins against the one the backend computes. True: done with `e`. A
    /// skewed instance nothing has needed yet waits for a use to report at.
    priv fn _sweep_record(self, e: *InstanceEntry) -> bool {
        if !isa_and_present<Declarations::StructDecl>(e->primary)
            && !isa_and_present<Declarations::ClassDecl>(e->primary) {
            return true
        }

        if e->dep_args || e->decl == &null {
            return true
        }

        var *t? = self.sc->types->record(e->decl, unsafe &e->args)
        if t == &null || t->is_dependent() || t->is_instantiation_dependent() {
            return true
        }

        var q = EnumLayoutQuery(self.sc)
        q.instances = true
        if AttrFacts::is_packed(e->primary) {
            // instance_walk answers nothing for a pattern with an attribute
            if e->depth == 0 {
                return false
            }

            q.report_unpacked(unwrap!(t), e->use_at)
            return true
        }

        var w = ZstWalk()
        if !q.instance_walk(unwrap!(t), &w) {
            return true
        }

        if w.skewed != usize::MAX {
            if e->depth == 0 {
                return false
            }

            self.report_zst_skew(&w, self.tu.str(t), e->use_at)
            return true
        }

        var fs:   [*Declarations::FieldDecl]
        var offs: [u64]
        for var i: usize = 0; i < w.fields.size(); ++i {
            var *f = w.fields[i]
            if zst_field_form(f) != ZstFieldForm::Plain && !cxx_hidden_field(f) {
                fs.push(f)
                offs.push(w.offs[i])
            }
        }

        self.sc->instances->set_zst_offsets(e, &fs, &offs)
        return true
    }

    /// A type-id-tagged instance (the Panic lang item): its elements' ids
    /// and spelling keys, which InterfaceEmitter writes as `__kairo_tid`
    /// specializations: C++ reads the ids Sema computed, never hashes. And
    /// the register cliff (Compiler/Spec/Panic.md#layout): past 16 bytes the result is
    /// returned through memory, which only a remark tells the user, at the
    /// set's formation (InstanceEntry::formed_at), in that TU only.
    /// False while an element has no id yet: a later sweep fills them.
    priv fn _sweep_type_ids(self,
                            e:    *InstanceEntry,
                            en:   *Declarations::EnumDecl,
                            t:    *Type,
                            size: u64) -> bool {
        var p = adt_pack_param(en)
        if p == usize::MAX {
            return true
        }

        // The first sweep that knows every id fills them; the remark is the
        // forming TU's, which sweeps the entry whether or not it is done.
        if e->type_ids.size() == 0 {
            var ps              = PanicSets(self.sc)
            var ids:   [u32]
            var keys:  [u64]
            var names: [string]
            for var i: usize = p; i < e->args.size(); ++i {
                var id = ps.type_id(e->args[i])
                if id == (0 as u32) {
                    return false
                }

                ids.push(id)
                keys.push(ps.guard_key(e->args[i]))
                names.push(self.tu.str(e->args[i]))
            }

            self.sc->instances->set_type_ids(e, &ids, &keys, &names)
        }

        if size <= 16 || e->formed_fid != self.sc->ctx->fid || !e->formed_at.is_valid() {
            return true
        }

        // Not for a set first formed in an imported library
        // (`Panic<F256, ParseError>`, F256::try_from_string): whoever reads it
        // cannot change that code. A builtin generic met at a program's own
        // type forms its set at the program's call, and a program's function
        // that returns a library's set takes the place (note_formed).
        if self.sc->in_imported_library() {
            return true
        }

        // The payload that pushed it over: the widest. Each error type over
        // 8 bytes is warned too: one such type is what moves every function
        // returning a set that holds it out of registers.
        var widest: *Type? = null
        var wsz:    u64    = 0
        for var i: usize = 0; i < e->args.size(); ++i {
            var fs: u64 = 0
            var fa: u64 = 0
            var *a      = e->args[i]
            if i == 0 && self.tu.is_void(a) {
                continue
            }

            if !self.size_of(a, &fs, &fa) {
                continue
            }

            if fs > wsz {
                wsz    = fs
                widest = a
            }

            if i >= p && fs > 8 && !self._library_error(a) {
                self._warn_wide_payload(e->formed_at, a, fs)
            }
        }

        // nor when the library's own error type is what makes it wide
        if self._library_error(widest) {
            return true
        }

        var ts  = self.tu.str(t)
        var why = ""
        if widest != &null {
            var wn = self.tu.str(widest)
            why = f"; its widest payload, '{wn}', is {wsz} bytes"
        }

        var b = self.sc->diag->report(
            DiagID::OPT002R,
            e->formed_at.start,
            f"'{ts}' is {size} bytes, so a function returning it returns through memory, not in two registers" + why,
        )

        b.first(e->formed_at, "every payload at most 8 bytes keeps it at 16")
        b.emit()
        return true
    }

    /// `t` is ArraySizeError: a program cannot make it smaller.
    priv fn _library_error(self, t: *Type?) -> bool {
        var *d? = self.tu.record_decl(t)
        return d != &null
            && !is_null_addr(self.sc->well_known)
            && d == self.sc->well_known->get(WellKnownType::ArraySizeError)
    }

    /// SC482W: the error type `a` of a panic set formed at `at` is `size`
    /// bytes, past the 8 a register return holds beside the tag word.
    priv fn _warn_wide_payload(self, at: SourceRange, a: *Type, size: u64) {
        var an = self.tu.str(a)
        var b = self.sc->diag->report(
            DiagID::SC482W,
            at.start,
            f"panic payload '{an}' is {size} bytes; one over 8 bytes makes every function whose panic set holds it return through memory",
        )

        b.first(at)
        var *rt? = dyn_cast_if_present<RecordType>(canon_unqual(a->canonical))
        if rt != &null && rt->decl != &null && unwrap!(rt->decl)->range.is_valid() {
            b.note(
                unwrap!(rt->decl)->range.start,
                f"'{an}' is declared here; keep its bulky part behind a pointer to make it 8 bytes or less",
            )->child_first(unwrap!(rt->decl)->range)
        }

        b.emit()
    }

    /// # reads and tests

    /// The tag as stored, typed as the tag enum: `x.__kairo_tag`, or
    /// `x.__kairo_which()` where C++ picks the layout. Null when the layout
    /// has no tag.
    fn tag_read(self, at: SourceRange, x: *Expr, en: *Declarations::EnumDecl) -> *Expr? {
        var *tag? = en->adt_tag_field
        if tag == &null {
            kairo::std::ice_fail(
                "EnumLayoutQuery: tag_read on an ADT with no layout; EnumLayoutLowering runs first",
            )
        }

        // a zero-sized enum has one variant and no tag to read
        if adt_zero_sized(en) {
            return self.synth.cast_to(
                at,
                self.synth.int_literal(at, 0, BuiltinKind::U32),
                unwrap!(tag)->type_,
                CastMode::Default,
            )
        }

        match self.shape_at(x->type_) {
            case AdtShape::Niche {
                return if (self._bool_niche(x->type_)) => (self._which(at, x, en)) else => &null
            } case AdtShape::Opaque {
                return self._which(at, x, en)
            } default {
                0
            }
        }

        return self._tag_lvalue(at, x, en)
    }

    /// The stored tag of a tagged `en` value `x`: `x.__kairo_tag`, or in
    /// the common prefix, `x.__kairo_t.__kairo_tag`.
    priv fn _tag_lvalue(self, at: SourceRange, x: *Expr, en: *Declarations::EnumDecl) -> *Expr {
        var *tag? = en->adt_tag_field
        if en->adt_tag_member != &null {
            var *tm? = en->adt_tag_member
            var *t   = self.synth.field_of(at, x, tm, unwrap!(tm)->type_)
            return self.synth.field_of(at, t, en->adt_prefix_tag, unwrap!(tag)->type_)
        }

        return self.synth.field_of(at, x, tag, unwrap!(tag)->type_)
    }

    /// The tag as a `u32`, which is what a switch dispatches on and a case
    /// label is written in (tag_case). Null when the layout has no tag: a
    /// match then tests each variant in turn (variant_test).
    pub fn tag_word(self, at: SourceRange, x: *Expr, en: *Declarations::EnumDecl) -> *Expr? {
        var *t? = self.tag_read(at, x, en)
        if t == &null {
            return &null
        }

        return self.synth.cast_to(
            at,
            t,
            self.sc->builtin(BuiltinKind::U32),
            CastMode::Default,
        )
    }

    /// Variant `index`'s discriminant in a value of type `t`, as a case
    /// label of tag_word.
    pub fn tag_case(self,
                    at:    SourceRange,
                    t:     *Type?,
                    en:    *Declarations::EnumDecl,
                    index: u32) -> *Expr {
        return self.synth.int_literal(
            at,
            self.tag_value(t, en, index),
            BuiltinKind::U32,
        )
    }

    /// `x` holds variant `index`. Niche-filled: a dataless variant is its
    /// pattern in the field (`x.__kairo_Value.v == nullptr`), the payload
    /// variant every pattern's absence.
    pub fn variant_test(self,
                        at:    SourceRange,
                        x:     *Expr,
                        en:    *Declarations::EnumDecl,
                        index: u32) -> *Expr? {
        var *w? = self.tag_word(at, x, en)
        if w != &null {
            return self._bin(
                at,
                w,
                self.tag_case(at, x->type_, en, index),
                TokenKind::OpEqualEqual,
            )
        }

        var p    = adt_niche_payload_variant(en)
        var *pv  = en->variants[p as usize]
        var *f   = pv->payload[0]
        var *ft? = self._niche_field_type(self.tu.as_value(x->type_), en)
        if ft == &null {
            kairo::std::ice_fail(
                "EnumLayoutQuery: a niche-filled ADT whose field type has no answer; shape_at said Niche",
            )
        }

        if index != p {
            return self._pattern_test(
                at,
                self.field_ref(at, x, en, p, f, ft),
                ft,
                adt_niche_pattern_of(en, index),
                false,
            )
        }

        var c: *Expr? = null
        var d         = adt_niche_dataless(en)
        for var k: u64 = 0; k < d; ++k {
            var *one = self._pattern_test(
                at,
                self.field_ref(at, x, en, p, f, ft),
                ft,
                k,
                true,
            )

            c = if (c == &null) => (one) else => self._bin(at, c, one, TokenKind::OpAmpAmp)
        }

        return c
    }

    /// `x.__kairo_<V>`. A variant with no payload has nothing to read.
    fn payload_ref(self,
                   at:    SourceRange,
                   x:     *Expr,
                   en:    *Declarations::EnumDecl?,
                   index: u32) -> *Expr {
        if !self.has_payload(en, index) {
            kairo::std::ice_fail(
                "EnumLayoutQuery: payload_ref of a variant with no payload",
            )
        }

        var *m? = unwrap!(adt_variant_at(en, index as usize))->adt_member
        var *r  = self.synth.field_of(at, x, m, unwrap!(m)->type_)
        // Element k's payload is the member's k-th (EmitIR spells the getter).
        var k = adt_expansion_at(unwrap!(en), index as usize)
        if k >= 0 {
            cast<ChainExpr>(r)->steps.get(0)->pack_index = k
        }

        return r
    }

    /// `x.__kairo_<V>.<field>`, typed `ty` (the occurrence's type: an
    /// instance's field type, not the pattern's).
    pub fn field_ref(self,
                     at:    SourceRange,
                     x:     *Expr,
                     en:    *Declarations::EnumDecl?,
                     index: u32,
                     field: *Declarations::FieldDecl?,
                     ty:    *Type?) -> *Expr {
        return self.synth.field_of(
            at,
            self.payload_ref(at, x, en, index),
            field,
            ty,
        )
    }

    /// An ADT's built-in `==` / `!=`: the variants compared, under the
    /// written token. Each operand appears once, so each runs once. Without
    /// a tag, each side's variant is asked of it (`__kairo_which()`).
    pub fn same_variant(self,
                        at:  SourceRange,
                        a:   *Expr,
                        b:   *Expr,
                        en:  *Declarations::EnumDecl,
                        tok: Token) -> *Expr {
        return BinaryOperatorExpr::create(
            self.sc->ctx,
            at,
            self.variant_of(a->range, a, en),
            self.variant_of(b->range, b, en),
            tok,
        )
    }

    /// The variant `en` value `x` holds, as the layout keeps it: its tag,
    /// or without one `x.__kairo_which()`, typed as the tag enum. An ADT's
    /// `==` compares two of these and its `hash` hashes one.
    pub fn variant_of(self, at: SourceRange, x: *Expr, en: *Declarations::EnumDecl) -> *Expr {
        var *t? = self.tag_read(at, x, en)
        return if (t != &null) => (unwrap!(t)) else => self._which(at, x, en)
    }

    /// `x.__kairo_which()`, typed as the tag enum.
    priv fn _which(self, at: SourceRange, x: *Expr, en: *Declarations::EnumDecl) -> *Expr {
        if en->adt_which == &null {
            kairo::std::ice_fail(
                "EnumLayoutQuery: no __kairo_which() on an ADT whose layout needs it; EnumLayoutLowering mints it",
            )
        }

        var args = ListBuilder<*Expr>(self.sc->ctx)
        return self.synth.member_call(
            at,
            x,
            en->adt_which,
            &args,
            unwrap!(en->adt_tag_field)->type_,
        )
    }

    /// The lvalue `e` of type `ft` holds its niche pattern `i` (or, `neg`, does not). Each row is the C++ trait's `test` for the same type
    /// (InterfaceEmitter), written out so a reader of the C++ sees the
    /// compare: null for a pointer, `N + i` for a plain enum or a tagged
    /// ADT's tag, and a niche-filled ADT's own field at its pattern past
    /// the ones its dataless variants use.
    priv fn _pattern_test(self, at: SourceRange, e: *Expr, ft: *Type, i: u64, neg: bool) -> *Expr {
        var cmp_op = if (neg) => (TokenKind::OpExclaimEqual) else => TokenKind::OpEqualEqual
        var *c?    = canon_unqual(ft->canonical)
        if isa_and_present<NullableType>(c) {
            return self._pattern_test(
                at,
                e,
                unwrap!(cast<NullableType>(unwrap!(c))->lowered),
                i,
                neg,
            )
        }

        if isa_and_present<PointerType>(c) || isa_and_present<FunctionPointerType>(c) {
            var *nul = NullLiteralExpr::create(self.sc->ctx, at, true)
            nul->type_          = ft
            nul->value_category = Expr::ValueCategory::RValue
            return self._bin(at, e, nul, cmp_op)
        }

        var *en? = dyn_cast_if_present<Declarations::EnumDecl>(
            self.tu.pattern_of(cast<RecordType>(unwrap!(c))->decl),
        )

        if en == &null {
            kairo::std::ice_fail(
                "EnumLayoutQuery: a niche pattern in a type niche_of gives none",
            )
        }

        // A plain enum's niche is the values past its variants; an ADT's,
        // its first spare tag (EnumNiche), the one place that arithmetic is.
        var n = if (en->is_adt) => (adt_first_spare_tag(en)) else => (en->variants.size() as u64)
        if !en->is_adt {
            var *lit = self.synth.int_literal(at, n + i, enum_niche_kind(en))

            return self._bin(
                at,
                e,
                self.synth.cast_to(at, lit, ft, CastMode::Default),
                cmp_op,
            )
        }

        if self.shape_at(c) == AdtShape::Tagged {
            var *tw = self.synth.cast_to(
                at,
                self._tag_lvalue(at, e, en),
                self.sc->builtin(BuiltinKind::U32),
                CastMode::Default,
            )

            return self._bin(
                at,
                tw,
                self.synth.int_literal(at, n + i, BuiltinKind::U32),
                cmp_op,
            )
        }

        var p    = adt_niche_payload_variant(en)
        var *f   = en->variants[p as usize]->payload[0]
        var *it? = self._niche_field_type(c, en)
        return self._pattern_test(
            at,
            self.field_ref(at, e, en, p, f, it),
            unwrap!(it),
            adt_niche_dataless(en) + i,
            neg,
        )
    }

    /// # the Panic lang item (Compiler/Spec/Panic.md#layout; PanicLowering)

    /// The Panic lang item a result type `t` is an instance of, or null.
    pub fn panic_adt(self, t: *Type?) -> *Declarations::EnumDecl? {
        var *en? = self.adt_of(t)
        if en == &null || !PanicSets(self.sc).is_panic(en) {
            return &null
        }

        if !self.has_layout(en) {
            kairo::std::ice_fail(
                "EnumLayoutQuery: a panic result before EnumLayoutLowering built the lang item's record",
            )
        }

        return en
    }

    /// The expanded index of error type `e` in the panic result type `t`:
    /// the pack variant's position plus e's place in t's canonical set
    /// (§1.3). The set is the FORMED type's, so the index is the one C++
    /// reads (`__kairo_get<K>`). ICE when `e` is not in it: every caller
    /// tests a type the set was checked to hold.
    fn panic_elem_index(self, t: *Type?, e: *Type?) -> u32 {
        var *en? = self.panic_adt(t)
        if en == &null {
            kairo::std::ice_fail(
                "EnumLayoutQuery: panic_elem_index on a type that is no panic result",
            )
        }

        var p      = adt_pack_param(en)
        var args   = self.tu.record_args(self.tu.as_value(t))
        var *want? = canon_unqual(e)
        var pos    = adt_variant_pos(en, adt_pack_variant(en))
        for var i: usize = p; i < args.size(); ++i {
            if canon_unqual(args[i]) == want {
                return (pos + (i - p)) as u32
            }
        }

        kairo::std::ice_fail(
            "EnumLayoutQuery: '" + self.tu.str(e) + "' is outside the panic result '" + self.tu.str(
                t,
            ) + "'; PanicEffectChecking routed it here",
        )
    }

    /// `x` is Ok: its tag is 0 (§1.1a).
    pub fn panic_is_ok(self, at: SourceRange, x: *Expr) -> *Expr? {
        var *en? = self.panic_adt(x->type_)
        if en == &null {
            kairo::std::ice_fail(
                "EnumLayoutQuery: panic_is_ok on a value that is no panic result",
            )
        }

        return self.variant_test(
            at,
            x,
            en,
            adt_variant_pos(en, self._panic_ok(en)) as u32,
        )
    }

    /// `x` holds error `e`: the tag compared with e's type id, the one
    /// compare a `catch e: E` is in every set that holds E.
    pub fn panic_holds(self, at: SourceRange, x: *Expr, e: *Type) -> *Expr? {
        var *en? = self.panic_adt(x->type_)
        if en == &null {
            kairo::std::ice_fail(
                "EnumLayoutQuery: panic_holds on a value that is no panic result",
            )
        }

        // A dependent set (a generic body, Compiler/Spec/Panic.md#generic-bodies): e's id, and where
        // C++ put it, are the instance's. C++ answers (`::builtin::is<E>`).
        if self._panic_dependent(x->type_) {
            return self._panic_op(
                at,
                PanicOp::Holds,
                x,
                e,
                self.sc->builtin(BuiltinKind::Bool),
                Expr::ValueCategory::RValue,
            )
        }

        return self.variant_test(at, x, en, self.panic_elem_index(x->type_, e))
    }

    /// `t` names a type parameter among its elements: its canonical order
    /// is C++'s to compute at each instance (Speller spells it through the
    /// sorting alias), so no element index or tag of Sema's applies.
    priv fn _panic_dependent(self, t: *Type?) -> bool {
        var args = self.tu.record_args(self.tu.as_value(t))
        for var i: usize = 1; i < args.size(); ++i {
            var *a = args[i]
            if !is_null_addr(a) && (a->is_dependent() || a->is_instantiation_dependent()) {
                return true
            }
        }

        return false
    }

    priv fn _panic_op(self,
                      at: SourceRange,
                      k:  PanicOp,
                      x:  *Expr,
                      e:  *Type,
                      ty: *Type?,
                      vc: Expr::ValueCategory) -> *Expr {
        var *n = PanicOpExpr::create(self.sc->ctx, at, k, x, &null)
        n->elem           = canon_unqual(e)
        n->type_          = ty
        n->value_category = vc
        return n
    }

    /// The Ok value of `x`, an lvalue of `ty` (the result's T).
    pub fn panic_value_ref(self, at: SourceRange, x: *Expr, ty: *Type?) -> *Expr {
        var *en? = self.panic_adt(x->type_)
        if en == &null {
            kairo::std::ice_fail(
                "EnumLayoutQuery: panic_value_ref on a value that is no panic result",
            )
        }

        var *ok = self._panic_ok(en)
        return self.field_ref(
            at,
            x,
            en,
            adt_variant_pos(en, ok) as u32,
            ok->payload[0],
            ty,
        )
    }

    /// Error `e` held by `x`, an lvalue of `e`: the union's element at
    /// e's place in the set.
    pub fn panic_error_ref(self, at: SourceRange, x: *Expr, e: *Type) -> *Expr {
        var *en? = self.panic_adt(x->type_)
        if en == &null {
            kairo::std::ice_fail(
                "EnumLayoutQuery: panic_error_ref on a value that is no panic result",
            )
        }

        if self._panic_dependent(x->type_) {
            return self._panic_op(
                at,
                PanicOp::ErrorRef,
                x,
                e,
                canon_unqual(e),
                Expr::ValueCategory::LValue,
            )
        }

        var *pv? = adt_pack_variant(en)
        return self.field_ref(
            at,
            x,
            en,
            self.panic_elem_index(x->type_, e),
            unwrap!(pv)->payload[0],
            e,
        )
    }

    /// The site word of `x` (§1.4), an lvalue `u32`.
    fn panic_site_ref(self, at: SourceRange, x: *Expr) -> *Expr {
        var *en? = self.panic_adt(x->type_)
        if en == &null || en->adt_site_field == &null {
            kairo::std::ice_fail(
                "EnumLayoutQuery: panic_site_ref on a value with no site slot",
            )
        }

        var *sf? = en->adt_site_field
        return self.synth.field_of(at, x, sf, unwrap!(sf)->type_)
    }

    /// `Ok { value: v }` as the panic result `t`; `v` null for a `void`
    /// T, whose unit payload is built empty (§1.6).
    pub fn panic_ok(self, at: SourceRange, t: *Type?, v: *Expr?) -> *Expr {
        var *en? = self.panic_adt(t)
        if en == &null {
            kairo::std::ice_fail(
                "EnumLayoutQuery: panic_ok of a type that is no panic result",
            )
        }

        var *ok = self._panic_ok(en)
        var *n = VariantInitExpr::create(
            self.sc->ctx,
            at,
            en,
            adt_variant_pos(en, ok) as u32,
        )

        var fs = ListBuilder<*Expr>(self.sc->ctx)
        var so = ListBuilder<u32>(self.sc->ctx)
        if v != &null {
            fs.push(v)
            so.push(0 as u32)
        }

        fs.freeze_into(&n->fields)
        so.freeze_into(&n->source_order)
        n->type_          = t
        n->value_category = Expr::ValueCategory::RValue
        return n
    }

    /// `Err { error: v }` holding error type `e`, as the panic result `t`,
    /// with site id `site` in its word 0 (§1.4; 0 for none).
    pub fn panic_err(self, at: SourceRange, t: *Type?, e: *Type?, site: u32, v: *Expr) -> *Expr {
        var *en? = self.panic_adt(t)
        if en == &null {
            kairo::std::ice_fail(
                "EnumLayoutQuery: panic_err of a type that is no panic result",
            )
        }

        var *pv? = adt_pack_variant(en)
        var pos  = adt_variant_pos(en, pv)
        var idx  = self.panic_elem_index(t, e)
        var *n   = VariantInitExpr::create(self.sc->ctx, at, en, pos as u32)

        var fs = ListBuilder<*Expr>(self.sc->ctx)
        var so = ListBuilder<u32>(self.sc->ctx)
        fs.push(v)
        so.push(0 as u32)
        fs.freeze_into(&n->fields)
        so.freeze_into(&n->source_order)
        n->pack_index     = ((idx - (pos as u32)) as i32)
        n->pack_elem      = canon_unqual(e)
        n->site           = site
        n->type_          = t
        n->value_category = Expr::ValueCategory::RValue
        return n
    }

    /// The lang item's ordinary variant: Ok.
    priv fn _panic_ok(self, en: *Declarations::EnumDecl) -> *Declarations::EnumVariantDecl {
        for var i: usize = 0; i < en->variants.size(); ++i {
            var *v = en->variants[i]
            if !is_null_addr(v) && !v->is_pack_expansion {
                return v
            }
        }

        kairo::std::ice_fail(
            "EnumLayoutQuery: the Panic lang item without its Ok variant",
        )
    }

    priv fn _bin(self, at: SourceRange, l: *Expr, r: *Expr, k: TokenKind) -> *Expr {
        var *b = BinaryOperatorExpr::create(
            self.sc->ctx,
            at,
            l,
            r,
            self.synth.punct(at, k),
        )

        b->type_          = self.sc->builtin(BuiltinKind::Bool)
        b->value_category = Expr::ValueCategory::RValue
        return b
    }
}

/// Lang-item overrides of an ADT's layout (spec ENUMLAYOUT §7), keyed on
/// the decl by EnumLayoutLowering::_knobs. Every default is the layout every
/// other ADT gets; the Panic lang item (Compiler/Spec/Panic.md#layout) sets all of them.
/// Any knob also rules out the niche and the common-prefix layouts: word 0
/// is the tag and the site, which neither keeps.
pub class AdtLayoutKnobs {
    /// A pack-expanded variant's elements are tagged by their panic type id
    /// (Compiler/Spec/Panic.md#canonical-sets) rather than by position; ordinary variants keep
    /// their positions (Panic's Ok is 0, which no id is). Per instance, so
    /// it is a rule (EnumLayoutQuery::tag_value), not a list of values.
    pub var type_id_tags: bool        = false
    pub var tag_kind_set: bool        = false
    pub var tag_kind:     BuiltinKind = BuiltinKind::U32
    /// The payload union is aligned to at least this, and to every
    /// payload's alignment: `max(floor, alignof(P)...)`, per instance, so
    /// C++ computes it (`__kairo_payload_offset`) and Sema predicts it
    /// (EnumLayoutQuery::size_of). 0 = natural.
    pub var union_floor: u32  = 0
    pub var site_slot:   bool = false ///< a u32 `__kairo_site` between the tag and the union.
    /// A payload field whose type is a bare type parameter holds an empty
    /// struct when the argument is `void` (`Panic<void, E...>`'s Ok), and
    /// every variant is built through its lambda constructor, which never
    /// takes the field by value.
    pub var void_payload: bool = false

    fn AdtLayoutKnobs(self) { }

    fn any(self) -> bool {
        return self.type_id_tags
            || self.tag_kind_set
            || self.union_floor > 0
            || self.site_slot
            || self.void_payload
    }
}

pub class EnumLayoutLowering derives ASTWriter<EnumLayoutLowering> {
    pub var  sc:    *SemaContext
    priv var tu:    TypeUtil
    priv var synth: LowerSynth
    /// ADTs whose _build is on the stack: adt_layout is set only at its end,
    /// so without this a payload reaching its own enum (`Loop { body: [Op] }`)
    /// re-enters _build until the stack runs out
    priv var building: [*Declarations::EnumDecl]
    /// Records and functions around the walk: 0 at namespace scope.
    priv var _scopes: u32 = 0

    fn EnumLayoutLowering(self, sc: *SemaContext) {
        self.sc    = sc
        self.ctx   = sc->ctx
        self.tu    = TypeUtil(sc)
        self.synth = LowerSynth(sc)
    }

    @move fn EnumLayoutLowering(self, other: Self) = default

    fn run(self) {
        self.sc->require_phase(SemaPhase::Checked)
        self.sc->begin_lower(LowerStep::EnumLayout)
        if self.sc->tu == &null {
            return
        }

        var run_tu = unwrap!(self.sc->tu)
        ASTWriter<EnumLayoutLowering>::run(self, run_tu)
    }

    /// # entry point

    /// Wherever the walk finds one: at file scope, in a module, nested in a
    /// record.
    fn transform_enum_decl(self, n: *Declarations::EnumDecl) -> [*Decl] {
        var out = ASTWriter<EnumLayoutLowering>::transform_enum_decl(self, n)
        if self._wants_layout(n) {
            self._build(n)
        }

        return out
    }

    /// Every record of the TU has its field order on it from here
    /// (EnumLayoutQuery::field_plan): before FieldInitLowering takes the
    /// field initializers the order is decided from.
    fn transform_struct_decl(self, n: *Declarations::StructDecl) -> [*Decl] {
        self._scopes += 1
        var out = ASTWriter<EnumLayoutLowering>::transform_struct_decl(self, n)
        self._scopes -= 1
        EnumLayoutQuery(self.sc).field_plan(n)
        return out
    }

    fn transform_class_decl(self, n: *Declarations::ClassDecl) -> [*Decl] {
        self._scopes += 1
        var out = ASTWriter<EnumLayoutLowering>::transform_class_decl(self, n)
        self._scopes -= 1
        EnumLayoutQuery(self.sc).field_plan(n)
        return out
    }

    fn transform_function_decl(self, n: *Declarations::FunctionDecl) -> [*Decl] {
        self._scopes += 1
        var out = ASTWriter<EnumLayoutLowering>::transform_function_decl(
            self,
            n,
        )

        self._scopes -= 1
        return out
    }

    /// The type form of `offsetof` becomes its constant wherever the plain
    /// layout rule knows the record, a generic instance's included
    /// (path_offset) except through a non-public field at namespace scope,
    /// the field order being decided by now: the backend's
    /// own offsetof checks access, and a namespace-scope initializer is no
    /// friend of the record. Elsewhere (a record the rule cannot lay out)
    /// the layout is the backend's alone, so a field C++ sees as non-public
    /// is refused at namespace scope, where nothing could reach it, and a
    /// wrapped field is refused anywhere: the backend's offsetof is its
    /// wrapper's, not the address its value is read at
    /// (Speller::field_offsets).
    fn transform_offset_of_expr(self, n: *OffsetOfExpr) -> *Expr {
        var *out = ASTWriter<EnumLayoutLowering>::transform_offset_of_expr(
            self,
            n,
        )

        var *ch? = n->head_chain()
        if n->type_arg == &null || n->is_folded || ch == &null || n->operand != ch {
            return out
        }

        var path: [*Declarations::FieldDecl]
        for var i = (n->path_start as usize); i < unwrap!(ch)->steps.size(); ++i {
            var *f? = dyn_cast_if_present<Declarations::FieldDecl>(
                unwrap!(ch)->steps.get(i)->resolved_decl,
            )

            if f == &null {
                return out
            }

            path.push(unwrap!(f))
        }

        // a field C++ sees as non-public, at namespace scope: an instance's
        // offset stays the backend's there, so it is refused below as before
        var hide = if (self._scopes > 0) => (usize::MAX) else => self._hidden(&path)
        var off: u64 = 0
        var q        = EnumLayoutQuery(self.sc)
        q.instances = hide == usize::MAX
        if q.path_offset(n->type_arg, &path, &off) {
            n->folded    = off
            n->is_folded = true
            return out
        }

        if hide != usize::MAX {
            var *f  = path[hide]
            var nm  = decl_name(f, self.sc->ctx)
            var *st = unwrap!(ch)->steps.get((n->path_start as usize) + hide)
            var b = self.sc->diag->report(
                DiagID::SC483E,
                st->range.start,
                f"'offsetof' of '{nm}' cannot be taken at namespace scope: only the backend knows its record's layout, and '{nm}' is not public; take it in a function, or make '{nm}' 'pub'",
            )

            b.first(st->range)
            b.note(f->range.start, f"'{nm}' is declared here")->child_first(
                f->range,
            )

            b.emit()
            n->poison()
            return out
        }

        // a field typed by a parameter of the enclosing body is decided in
        // each instance, not here
        var *tc? = unwrap!(n->type_arg)->canonical
        if tc != &null && unwrap!(tc)->is_dependent() {
            return out
        }

        for var i: usize = 0; i < path.size(); ++i {
            var *f = path[i]
            if zst_field_form(f) == ZstFieldForm::Plain {
                continue
            }

            var nm  = decl_name(f, self.sc->ctx)
            var *st = unwrap!(ch)->steps.get((n->path_start as usize) + i)
            var b = self.sc->diag->report(
                DiagID::SC441E,
                st->range.start,
                f"the offset of the zero-sized field '{nm}' is not known here: the compiler cannot lay out the record that holds it; take it through an object, 'offsetof x.{nm}'",
            )

            b.first(st->range)
            b.note(f->range.start, f"'{nm}' is declared here")->child_first(
                f->range,
            )

            b.emit()
            n->poison()
            return out
        }

        return out
    }

    /// The first field of `path` C++ sees as non-public, or usize::MAX.
    priv fn _hidden(self, path: *[*Declarations::FieldDecl]) -> usize {
        for var i: usize = 0; i < path->size(); ++i {
            if cxx_hidden_field((*path)[i]) {
                return i
            }
        }

        return usize::MAX
    }

    /// An initializer's record has its field order on it too, wherever it
    /// is declared: SequenceLowering and EmitIR read the order off the
    /// declaration, and a record of another TU of this import cycle may
    /// not have been reached by that TU's own walk yet.
    fn transform_named_initializer_expr(self, n: *NamedInitializerExpr) -> *Expr {
        var *out = ASTWriter<EnumLayoutLowering>::transform_named_initializer_expr(
            self,
            n,
        )

        self._plan_built(n->type_)
        return out
    }

    fn transform_anon_initializer_expr(self, n: *AnonInitializerExpr) -> *Expr {
        var *out = ASTWriter<EnumLayoutLowering>::transform_anon_initializer_expr(
            self,
            n,
        )

        self._plan_built(n->type_)
        return out
    }

    priv fn _plan_built(self, t: *Type?) {
        // any declaration of the record may serve an instance
        var ds = Speller::serving(t, self.sc->instances)
        for var i: usize = 0; i < ds.size(); ++i {
            EnumLayoutQuery(self.sc).field_plan(ds[i])
        }

        if t == &null || t->is_dependent() || t->is_instantiation_dependent() {
            return
        }

        var *rt? = dyn_cast_if_present<RecordType>(canon_unqual(t))
        if rt != &null && rt->decl != &null {
            EnumLayoutQuery(self.sc).field_plan(
                Speller::layout_of(rt->decl, self.sc->instances),
            )
        }
    }

    /// A construction: a generic variant built both ways (AdtCtorForm::Both)
    /// calls its field constructor where the instance is concrete and every
    /// field moves. The layout is built first if the walk has not reached
    /// the enum yet, so a construction above its enum is decided the same
    /// way as one below it.
    fn transform_variant_init_expr(self, n: *VariantInitExpr) -> *Expr {
        var *out = ASTWriter<EnumLayoutLowering>::transform_variant_init_expr(
            self,
            n,
        )

        var *en? = dyn_cast_if_present<Declarations::EnumDecl>(n->en)
        if en == &null || !en->is_adt || (n->variant as usize) >= en->variants.size() {
            return out
        }

        if self._wants_layout(en) {
            self._build(en)
        }

        var *v = en->variants[n->variant as usize]
        if is_null_addr(v) || v->adt_ctor != Declarations::AdtCtorForm::Both || n->type_ == &null {
            return out
        }

        if unwrap!(n->type_)->is_dependent() || unwrap!(n->type_)->is_instantiation_dependent() {
            return out
        }

        var q    = EnumLayoutQuery(self.sc)
        var args = self.tu.record_args(n->type_)
        for var i: usize = 0; i < v->payload.size(); ++i {
            var *ft? = q.field_type_at(en, args, v->payload[i]->type_)
            if ft == &null || !self._moves(ft) {
                return out
            }
        }

        n->field_ctor = true
        // Each field goes in at the instance's type. A builtin argument that
        // C++ sees at another type (an unsuffixed literal Sema typed i64 is
        // still an int to C++, and so is an i32 value) is an exact match
        // only for the lambda constructor beside the field one (`template
        // <class F> E(vt, F&&)`), which then won and C++ called the int.
        // Written out, the conversion makes the field constructor
        // the exact match.
        for var i: usize = 0; i < v->payload.size() && i < n->fields.size(); ++i {
            var *fe  = n->fields[i]
            var *ft? = q.field_type_at(en, args, v->payload[i]->type_)
            if is_null_addr(fe) || fe->type_ == &null || ft == &null {
                continue
            }

            var *fu? = canon_unqual(ft)
            var *au? = canon_unqual(fe->type_)
            if !isa_and_present<BuiltinType>(fu) || !isa_and_present<BuiltinType>(au) {
                continue
            }

            if fu != au || self._literal_retyped(fe, cast<BuiltinType>(unwrap!(au))->builtin) {
                (*n->fields.get(i)) = self.synth.cast_to(
                    fe->range,
                    fe,
                    fu,
                    CastMode::Default,
                )
            }
        }

        return out
    }

    /// `e` is an unsuffixed numeric literal (or one negated) that C++
    /// reads at another type than `k`, the one Sema gave it: an integer
    /// literal is an `int` to C++ unless typed i32, a floating one a
    /// `double` unless typed f64 (EmitIR::_int_lit spells them bare).
    priv fn _literal_retyped(self, e: *Expr, k: BuiltinKind) -> bool {
        var *x? = self.tu.strip_parens(e)
        var *u? = if (x != &null) => (dyn_cast<UnaryOperatorExpr>(x)) else => &null
        if u != &null && u->op_token.kind == TokenKind::OpMinus {
            x = self.tu.strip_parens(u->operand)
        }

        if x == &null {
            return false
        }

        if isa<IntegerLiteralExpr>(x) {
            return k != BuiltinKind::I32
        }

        if isa<FloatingLiteralExpr>(x) {
            return k != BuiltinKind::F64
        }

        return false
    }

    /// `__builtin_niche_of<T>()` -> the count, a `u64` literal (the lang
    /// item's own body is never what answers). The layouts T holds are
    /// built first, so the answer is the one a layout reading it would get.
    fn transform_call_expr(self, n: *CallExpr) -> *Expr {
        var *out = ASTWriter<EnumLayoutLowering>::transform_call_expr(self, n)

        if out != n {
            return out
        }

        var *callee? = dyn_cast<NamedIdentExpr>(n->callee)
        if callee == &null || callee->resolved_decl == &null {
            return out
        }

        var *cd? = NameLookup::representative(callee->resolved_decl)
        if self._is_lang(cd, WellKnownType::TypeIdOf) {
            return self._type_id_of(n)
        }

        if self._is_lang(cd, WellKnownType::PanicSiteOf) {
            return self._panic_site_of(n)
        }

        var tk = self._kairo_trait_kind(cd)
        if tk != WellKnownType::COUNT {
            return self._kairo_trait(n, tk)
        }

        if !self._is_lang(cd, WellKnownType::NicheOf) {
            return out
        }

        // A dependent call (a generic body's) has no instance entry: its T is
        // the instance's, which is the case reported below.
        var *ie? = n->instance
        if ie != &null && ie->args.size() != 1 {
            kairo::std::ice_fail(
                "EnumLayoutLowering: __builtin_niche_of instance without its one argument",
            )
        }

        var cnt = niche_unknown()
        if ie != &null {
            self._prebuild(ie->args[0])
            cnt = EnumLayoutQuery(self.sc).niche_of_record(ie->args[0])
        }

        if cnt == niche_unknown() {
            // A generic body's T: the count is the instance's, and nothing
            // here can name it (the call is answered before C++ instantiates).
            var b = self.sc->diag->report(
                DiagID::SC233E,
                n->range.start,
                "'" + to_string(
                    WellKnownType::NicheOf,
                ) + "' needs a type whose layout is known here; this one depends on a generic parameter",
            )

            b.first(
                n->range,
                "answered at compile time, before any instantiation",
            )

            b.emit()
            cnt = 0
        }

        var *lit = self.synth.int_literal(n->range, cnt, BuiltinKind::U64)

        lit->adopt_sema(n)
        return lit
    }

    priv fn _is_lang(self, d: *Decl?, k: WellKnownType) -> bool {
        var *ld? = self.sc->well_known->get(k)
        return ld != &null && d == NameLookup::representative(ld)
    }

    /// `__builtin_type_id<T>()` -> T's panic type id, a `u32` literal
    /// (Compiler/Spec/Panic.md#canonical-sets; PanicSets is the one place an id is computed). A
    /// compiler test hook: what a `catch e: T` will compare the tag with.
    priv fn _type_id_of(self, n: *CallExpr) -> *Expr {
        var *ie? = n->instance
        if ie != &null && ie->args.size() != 1 {
            kairo::std::ice_fail(
                "EnumLayoutLowering: __builtin_type_id instance without its one argument",
            )
        }

        var id: u32 = 0
        if ie != &null {
            id = PanicSets(self.sc).type_id(ie->args[0])
        }

        if id == (0 as u32) {
            var b = self.sc->diag->report(
                DiagID::SC233E,
                n->range.start,
                "'" + to_string(
                    WellKnownType::TypeIdOf,
                ) + "' needs a concrete type every translation unit names the same way; this one depends on a generic parameter or is not concrete",
            )

            b.first(
                n->range,
                "answered at compile time, before any instantiation",
            )

            b.emit()
        }

        var *lit = self.synth.int_literal(n->range, id, BuiltinKind::U32)
        lit->adopt_sema(n)
        return lit
    }

    /// Which Kairo-only type query `d` is, or COUNT.
    priv fn _kairo_trait_kind(self, d: *Decl?) -> WellKnownType {
        if self._is_lang(d, WellKnownType::IsSafePointer) {
            return WellKnownType::IsSafePointer
        }

        if self._is_lang(d, WellKnownType::IsUnsafePointer) {
            return WellKnownType::IsUnsafePointer
        }

        if self._is_lang(d, WellKnownType::IsNullable) {
            return WellKnownType::IsNullable
        }

        if self._is_lang(d, WellKnownType::IsAdtEnum) {
            return WellKnownType::IsAdtEnum
        }

        if self._is_lang(d, WellKnownType::IsClass) {
            return WellKnownType::IsClass
        }

        if self._is_lang(d, WellKnownType::IsStruct) {
            return WellKnownType::IsStruct
        }

        if self._is_lang(d, WellKnownType::IsTuple) {
            return WellKnownType::IsTuple
        }

        if self._is_lang(d, WellKnownType::TupleArity) {
            return WellKnownType::TupleArity
        }

        return WellKnownType::COUNT
    }

    /// The helper that answers query `k` for a T that depends on a generic
    /// parameter, or None where only Sema can answer. Each member of the
    /// family above has its row here, the one place that says which of them
    /// a generic body may ask: C++ spells a safe and an unsafe pointer, a
    /// class, a struct and an ADT alike, and a tuple record carries nothing
    /// that marks it, so those stay SC233E for a dependent T; a `T?` is the
    /// Null record, which C++ tells by its members (LowerTargets::nullable_probe),
    /// so C++ decides it for each instance.
    priv static fn _per_instance(k: WellKnownType) -> PreambleHelper {
        if k == WellKnownType::IsNullable {
            return PreambleHelper::IsNullable
        }

        return PreambleHelper::None
    }

    /// A Kairo-only type query -> a literal. Only Sema knows the answer (C++
    /// spells a safe and an unsafe pointer, a class, a struct and an ADT
    /// alike), so a T that depends on a generic parameter has none here: the
    /// call is answered before any instantiation, as NicheOf's is. Where
    /// C++ can answer it (_per_instance) the call stays a test C++ decides
    /// for each instance.
    priv fn _kairo_trait(self, n: *CallExpr, k: WellKnownType) -> *Expr {
        var *ie?        = n->instance
        var t:   *Type? = null
        if ie != &null && ie->args.size() == 1 {
            t = ie->args[0]
        }

        if t != &null && t->canonical != &null {
            t = t->canonical
        }

        var dep = t == &null || t->is_dependent() || t->is_instantiation_dependent()
        var ph = EnumLayoutLowering::_per_instance(k)
        if dep && ph != PreambleHelper::None {
            var *ni? = dyn_cast<NamedIdentExpr>(n->callee)
            if ni != &null && ni->generic_args.size() == 1 {
                var *call = self.synth.preamble_call(
                    n->range,
                    ph,
                    [],
                    ni->generic_args[0].ty,
                    n->type_,
                    Expr::ValueCategory::RValue,
                )

                call->adopt_sema(n)
                return call
            }
        }

        if dep {
            var b = self.sc->diag->report(
                DiagID::SC233E,
                n->range.start,
                "'" + to_string(
                    k,
                ) + "' needs a concrete type; this one depends on a generic parameter",
            )

            b.first(
                n->range,
                "answered at compile time, before any instantiation",
            )

            b.emit()
            t = &null
        }

        var arity: usize = 0
        if t != &null {
            arity = self.tu.tuple_arity(t)
        }

        if k == WellKnownType::TupleArity {
            var *lit = self.synth.int_literal(
                n->range,
                arity as u64,
                BuiltinKind::USize,
            )

            lit->adopt_sema(n)
            return lit
        }

        var v = false
        if t != &null {
            var *u?  = canon_unqual(t)
            var *rd? = self.tu.record_decl(u)
            if k == WellKnownType::IsSafePointer {
                v = isa_and_present<PointerType>(u) && !self.tu.is_unsafe_ptr(u)
            }

            if k == WellKnownType::IsUnsafePointer {
                v = self.tu.is_unsafe_ptr(u)
            }

            if k == WellKnownType::IsNullable {
                v = isa_and_present<NullableType>(u)
            }

            if k == WellKnownType::IsTuple {
                v = arity > 0
            }

            if rd != &null {
                var *pd? = self.tu.pattern_of(NameLookup::representative(rd))

                if k == WellKnownType::IsAdtEnum {
                    v = isa_and_present<Declarations::EnumDecl>(pd) && cast<Declarations::EnumDecl>(unwrap!(pd))->is_adt
                }

                if k == WellKnownType::IsClass {
                    v = isa_and_present<Declarations::ClassDecl>(pd)
                }

                if k == WellKnownType::IsStruct {
                    v = isa_and_present<Declarations::StructDecl>(pd) && arity == 0
                }
            }
        }

        var *bl = self.synth.bool_literal(n->range, v)
        bl->adopt_sema(n)
        return bl
    }

    /// `__builtin_panic_site()` -> the id of the site this call is at, a
    /// `u32` literal, registered in the TU's site table as a `panic` is
    /// (Compiler/Spec/Panic.md#site-ids). A compiler test hook until PanicLowering exists.
    priv fn _panic_site_of(self, n: *CallExpr) -> *Expr {
        var id   = PanicSets(self.sc).site_id(n->range.start)
        var *lit = self.synth.int_literal(n->range, id, BuiltinKind::U32)
        lit->adopt_sema(n)
        return lit
    }

    /// An ADT's pattern, once. An instance shares its pattern's record; a
    /// redeclaration chain is built at its representative, the decl every
    /// RecordType names; a decl the walk reaches twice (a visibility group
    /// lists its members again) already has its record. A poisoned enum or
    /// an unresolved payload type was reported, and an error keeps the
    /// lowerings from running at all, so that test is only a guard.
    priv fn _wants_layout(self, en: *Declarations::EnumDecl) -> bool {
        if !en->is_adt || en->is_poisoned() {
            return false
        }

        var d: *Decl = en
        if decl_is_instance(d) {
            return false
        }

        if NameLookup::representative(d) != d {
            return false
        }

        if en->adt_layout != &null || en in self.building {
            return false
        }

        for var i: usize = 0; i < en->variants.size(); ++i {
            var *v = en->variants[i]
            if is_null_addr(v) || v->is_poisoned() {
                return false
            }

            for var j: usize = 0; j < v->payload.size(); ++j {
                var *f = v->payload[j]
                if is_null_addr(f) || f->is_poisoned() {
                    return false
                }

                if f->type_ == &null || unwrap!(f->type_)->canonical == &null {
                    return false
                }
            }
        }

        return true
    }

    /// # the record

    priv fn _build(self, en: *Declarations::EnumDecl) {
        var at      = en->name.range
        var *edc    = en
        var generic = en->generic_params.size() > 0

        // The enum's own name and generic parameters: to C++ this record IS
        // the enum, so anything that asks it for either gets the enum's.
        var *lay = Declarations::StructDecl::create(
            self.ctx,
            en->range,
            en->name,
            edc,
        )

        // Synthesized whole, so a definition (decl_only_forward reads a
        // record with no defining link as only forward-declared).
        lay->mark_definition()
        self._place(lay, edc, VisibilityKind::Public, at)
        self._no_members(lay)
        lay->generic_params = en->generic_params
        lay->adt_of         = en
        var *ldc = lay
        self.building.push(en)

        var knobs = self._knobs(en)
        var *tag  = self._tag_enum(en, at, edc, &knobs)
        ldc->add_decl(tag)

        // The layout's shape, decided before anything is minted: a
        // niche-filled ADT has no tag at all, a prefix-tagged one keeps it
        // inside each payload (file header).
        var shaped = !knobs.any() && self._niche_shaped(en)
        var niche  = false
        if shaped && !generic {
            var *npv = en->variants[adt_niche_payload_variant(en) as usize]
            self._prebuild(npv->payload[0]->type_)
            niche = EnumLayoutQuery(self.sc).niche_verdict(
                en,
                npv->payload[0]->type_,
            ) == LifecycleTri::Yes
        }

        // A generic ADT whose niche field names no parameter (`enum <T> GK
        // { A { x: i32 }, B }`) has one verdict for every instance, and its
        // specialization's constraint and body are not dependent: clang
        // checks them where the template is written, so a field with no
        // niche made `__kairo_niche<int>::pattern` an error at the
        // declaration. Known to be no niche, it is a plain tagged
        // generic ADT; an unknown verdict keeps the specialization (shape_at
        // then predicts nothing).
        if shaped && generic {
            var *gpv  = en->variants[adt_niche_payload_variant(en) as usize]
            var *gft? = gpv->payload[0]->type_
            if gft != &null
                && gft->canonical != &null
                && (!unwrap!(gft->canonical)->is_dependent())
                && !unwrap!(gft->canonical)->is_instantiation_dependent() {
                self._prebuild(gft)
                if EnumLayoutQuery(self.sc).niche_verdict(en, gft) == LifecycleTri::No {
                    shaped = false
                }
            }
        }

        var prefix  = !generic && !niche && !knobs.any() && self._prefix_ok(en)
        var *ttype? = self._type_of(tag)

        // A struct and a union member for each variant that has a payload.
        var members = self.list_builder<*Declarations::FieldDecl>()
        var mvec: [*Declarations::FieldDecl]
        for var i: usize = 0; i < en->variants.size(); ++i {
            var *v = en->variants[i]
            if v->payload.is_empty() {
                continue
            }

            var vn = self.tu.decl_name(v)
            var form = if (v->is_pack_expansion
                           || knobs.void_payload) => (Declarations::AdtCtorForm::Lambda)
                       else => self._ctor_form(v, generic)
            if form == Declarations::AdtCtorForm::Fields {
                self._store_payload(en, v, prefix)
            }

            var *ps = self._payload_struct(
                v,
                vn,
                edc,
                if (prefix) => (ttype) else => &null,
            )

            // `Err { e: E }...`: the struct is a template over one element,
            // and its union member holds one per element (InterfaceEmitter).
            if v->is_pack_expansion {
                ps->adt_pack_param = en->generic_params[adt_pack_param(en)]
            }

            ldc->add_decl(ps)
            var *m = Declarations::FieldDecl::create(
                self.ctx,
                v->name.range,
                self.synth.ident(
                    v->name.range,
                    LowerTargets::adt_payload_field(vn),
                ),
                Declarations::StorageClass::Var,
                self._type_of(ps),
                members.size() as u32,
            )

            self._place(m, edc, VisibilityKind::Public, v->name.range)
            members.push(m)
            mvec.push(m)
            v->adt_member = m
            v->adt_ctor   = form
        }

        var fields = self.list_builder<*Declarations::FieldDecl>()
        var *tf = Declarations::FieldDecl::create(
            self.ctx,
            at,
            self.synth.ident(at, LowerTargets::adt_tag_field()),
            Declarations::StorageClass::Var,
            self._type_of(tag),
            0,
        )

        self._place(tf, edc, VisibilityKind::Public, at)
        ldc->add_decl(tf)
        fields.push(tf)
        if knobs.site_slot {
            var *sf = Declarations::FieldDecl::create(
                self.ctx,
                at,
                self.synth.ident(at, LowerTargets::adt_site_field()),
                Declarations::StorageClass::Var,
                self.sc->builtin(BuiltinKind::U32),
                1,
            )

            self._place(sf, edc, VisibilityKind::Public, at)
            ldc->add_decl(sf)
            fields.push(sf)
            en->adt_site_field = sf
        }

        en->adt_union_align = knobs.union_floor
        en->adt_void_unit   = knobs.void_payload
        if knobs.union_floor > 0 {
            // The union's alignment, which is where every payload starts
            // (Compiler/Spec/Panic.md#layout, §4.6: read from here, never assumed to be 8).
            // Before the union: its `alignas` names it.
            var *po = Declarations::FieldDecl::create(
                self.ctx,
                at,
                self.synth.ident(at, LowerTargets::adt_payload_offset()),
                Declarations::StorageClass::Eval,
                self.sc->builtin(BuiltinKind::U32),
                fields.size() as u32,
            )

            self._place(po, edc, VisibilityKind::Public, at)
            ldc->add_decl(po)
            fields.push(po)
            en->adt_payload_offset = po
        }

        // No name, and declared only by the field that holds it: its members
        // are the record's to C++, and that field is in no field_of chain
        // (FieldDecl::is_anonymous_union).
        var *un = Declarations::UnionDecl::create(self.ctx, at, Token(), edc)

        un->mark_definition()
        self._place(un, edc, VisibilityKind::Public, at)
        un->is_anonymous = true
        un->methods = create_empty_frozen_list<*Declarations::FunctionDecl>()
        un->generic_params = create_empty_frozen_list<*Declarations::GenericParamDecl>()
        un->spec_args = create_empty_frozen_list<*Type>()
        if prefix {
            // The tag-only member, first: reading the tag through it is the
            // common-initial-sequence read every payload struct allows.
            var *ts = Declarations::StructDecl::create(
                self.ctx,
                at,
                self.synth.ident(at, LowerTargets::adt_tag_only_type()),
                edc,
            )

            ts->mark_definition()
            self._place(ts, edc, VisibilityKind::Public, at)
            self._no_members(ts)
            ts->is_adt_payload = true
            var tsl = self.list_builder<*Declarations::FieldDecl>()
            var *pt = Declarations::FieldDecl::create(
                self.ctx,
                at,
                self.synth.ident(at, LowerTargets::adt_tag_field()),
                Declarations::StorageClass::Var,
                ttype,
                0,
            )

            self._place(pt, ts, VisibilityKind::Public, at)

            tsl.push(pt)
            tsl.freeze_into(&ts->fields)
            ldc->add_decl(ts)
            var *tm = Declarations::FieldDecl::create(
                self.ctx,
                at,
                self.synth.ident(at, LowerTargets::adt_tag_member()),
                Declarations::StorageClass::Var,
                self._type_of(ts),
                0,
            )

            self._place(tm, edc, VisibilityKind::Public, at)
            var all = self.list_builder<*Declarations::FieldDecl>()
            all.push(tm)
            for var i: usize = 0; i < mvec.size(); ++i {
                all.push(mvec[i])
            }

            all.freeze_into(&un->fields)
            en->adt_tag_member = tm
            en->adt_prefix_tag = pt
        } else {
            members.freeze_into(&un->fields)
        }

        ldc->add_decl(un)

        var *uf = Declarations::FieldDecl::create(
            self.ctx,
            at,
            Token(),
            Declarations::StorageClass::Var,
            self._type_of(un),
            fields.size() as u32,
        )

        uf->is_anonymous_union = true
        self._place(uf, edc, VisibilityKind::Public, at)
        ldc->add_decl(uf)
        fields.push(uf)

        // What a generic ADT's constraints test. No expression stands behind
        // a flag: InterfaceEmitter writes its initializer from the payload
        // structs, so the field only names it.
        if generic {
            self._flag(LowerTargets::adt_trivial_dtor(), at, edc, ldc, &fields)
            self._flag(LowerTargets::adt_trivial_copy(), at, edc, ldc, &fields)
            self._flag(LowerTargets::adt_destructible(), at, edc, ldc, &fields)
            self._flag(LowerTargets::adt_copyable(), at, edc, ldc, &fields)
            self._flag(LowerTargets::adt_movable(), at, edc, ldc, &fields)
        }

        fields.freeze_into(&lay->fields)

        var methods = self.list_builder<*Declarations::FunctionDecl>()
        for var i: usize = 0; i < en->variants.size(); ++i {
            self._member(
                ldc,
                &methods,
                self._role(
                    en,
                    en->name,
                    Declarations::AdtRole::VariantCtor,
                    Declarations::AdtForm::Body,
                    i as u32,
                    VisibilityKind::Public,
                ),
            )
        }

        if generic {
            self._three(ldc, &methods, en, Declarations::AdtRole::CopyCtor)
            self._three(ldc, &methods, en, Declarations::AdtRole::MoveCtor)
            self._three(ldc, &methods, en, Declarations::AdtRole::CopyAssign)
            self._three(ldc, &methods, en, Declarations::AdtRole::MoveAssign)
            self._three(ldc, &methods, en, Declarations::AdtRole::Dtor)
        } else {
            self._chosen(ldc, &methods, en)
        }

        // What the bodies above call; nothing outside the record may.
        self._member(
            ldc,
            &methods,
            self._role(
                en,
                self.synth.ident(at, LowerTargets::adt_destroy()),
                Declarations::AdtRole::Destroy,
                Declarations::AdtForm::Body,
                0,
                VisibilityKind::Private,
            ),
        )

        self._member(
            ldc,
            &methods,
            self._role(
                en,
                self.synth.ident(at, LowerTargets::adt_construct_from()),
                Declarations::AdtRole::ConstructFrom,
                Declarations::AdtForm::Body,
                0,
                VisibilityKind::Private,
            ),
        )

        if self._is_nullable(en) {
            self._nullable_surface(ldc, &methods, en)
        }

        // Niche layout (file header). The facts are set before which() is
        // minted: a generic ADT may be laid out either way per instance, a
        // niche-filled one has no tag to read, and both answer which().
        en->adt_tag_field   = tf
        en->adt_niche_shape = shaped
        en->adt_niche       = niche
        // the zero-sized shapes, which codegen prints from these alone
        en->adt_unstored_payloads = adt_payloads_zero_sized(en)
        // the payload members sit in no record ZstLowering walks
        for var i: usize = 0; i < en->variants.size(); ++i {
            var *v = en->variants[i]
            if !is_null_addr(v) && v->adt_member != &null {
                self.synth.overlap_stamp(unwrap!(v->adt_member))
            }
        }

        en->adt_tagless  = adt_zero_sized(en)
        en->adt_zst_spec = generic && self._is_nullable(en)
        if generic || en->adt_niche {
            var *w = self._role(
                en,
                self.synth.ident(at, LowerTargets::adt_which()),
                Declarations::AdtRole::Which,
                Declarations::AdtForm::Body,
                0,
                VisibilityKind::Public,
            )

            self._member(ldc, &methods, w)
            en->adt_which = w
        }

        methods.freeze_into(&lay->methods)

        en->adt_layout    = lay
        en->adt_tag_field = tf
        self.building.pop()
    }

    /// `enum class __kairo_Tag : u8 { V0, V1, ... }`: every variant, payload
    /// or not, by its own name and in order. No discriminants, so each value
    /// is the variant's position and InterfaceEmitter writes the names bare.
    /// The narrowest word that holds them (_tag_kind): the tag sits before
    /// the union, so every byte past it is padding a small payload pays.
    priv fn _tag_enum(self,
                      en:    *Declarations::EnumDecl,
                      at:    SourceRange,
                      edc:   *DeclContext,
                      knobs: *AdtLayoutKnobs) -> *Declarations::EnumDecl {
        var *tag = Declarations::EnumDecl::create(
            self.ctx,
            at,
            self.synth.ident(at, LowerTargets::adt_tag_type()),
            edc,
        )

        self._place(tag, edc, VisibilityKind::Public, at)
        tag->underlying = self.sc->builtin(
            if (knobs->tag_kind_set) => (knobs->tag_kind) else => self._tag_kind(en),
        )

        tag->generic_params = create_empty_frozen_list<*Declarations::GenericParamDecl>()
        tag->spec_args = create_empty_frozen_list<*Type>()
        var *tdc = tag
        var vs   = self.list_builder<*Declarations::EnumVariantDecl>()
        // The tag enum is nested in the record, which C++ writes inside
        // `template <class T>`: an enumerator named like a type parameter
        // shadows it, which is ill-formed. Such a one gets `_`
        // appended, repeated while the name is still a parameter's or a
        // variant's; the tag is positional (InterfaceEmitter::_tag_leaf
        // reads the enumerator by position), so the Kairo variant keeps its
        // name and nothing else sees the change.
        var taken: [string]
        for var i: usize = 0; i < en->generic_params.size(); ++i {
            taken.push(self.tu.decl_name(en->generic_params[i]))
        }

        var nparams = taken.size()
        for var i: usize = 0; i < en->variants.size(); ++i {
            taken.push(self.tu.decl_name(en->variants[i]))
        }

        for var i: usize = 0; i < en->variants.size(); ++i {
            var *v    = en->variants[i]
            var nm    = v->name
            var vn    = self.tu.decl_name(v)
            var clash = false
            for var k: usize = 0; k < nparams; ++k {
                if taken[k] == vn {
                    clash = true
                }
            }

            if clash {
                var fresh = vn + "_"
                var again = true
                while again {
                    again = false
                    for var k: usize = 0; k < taken.size(); ++k {
                        if taken[k] == fresh {
                            again = true
                        }
                    }

                    if again {
                        fresh = fresh + "_"
                    }
                }

                taken.push(fresh.copy())
                nm = self.synth.ident(v->name.range, fresh)
            }

            var *tv = Declarations::EnumVariantDecl::create(
                self.ctx,
                v->range,
                nm,
                i as u32,
            )

            self._place(tv, tdc, VisibilityKind::Public, v->name.range)
            tv->payload = create_empty_frozen_list<*Declarations::FieldDecl>()
            vs.push(tv)
        }

        vs.freeze_into(&tag->variants)
        // Type-id tags: a pack element's tag is no enumerator (it is its
        // type's id, per instance); the pack variant's enumerator only
        // names the variant, and nothing stores or compares it.
        en->adt_explicit_tags = knobs->type_id_tags
        return tag
    }

    /// `en`'s layout overrides (AdtLayoutKnobs), by identity with the lang
    /// item that wants them, never by name: a user may declare an enum
    /// called Panic. The Panic lang item (Compiler/Spec/Panic.md#layout): type-id tags in
    /// a u32, the u32 site beside it (word 0, one 64-bit store), the union
    /// at `max(8, alignof(...))`, and a `void` Ok.
    priv fn _knobs(self, en: *Declarations::EnumDecl) -> AdtLayoutKnobs {
        var k = AdtLayoutKnobs()
        if PanicSets(self.sc).panic_enum() == en {
            if adt_pack_variant(en) == &null {
                kairo::std::ice_fail(
                    "EnumLayoutLowering: the Panic lang item without its pack-expanded Err; Lib/builtin declares it",
                )
            }

            k.type_id_tags = true
            k.tag_kind_set = true
            k.tag_kind     = BuiltinKind::U32
            k.union_floor  = 8
            k.site_slot    = true
            k.void_payload = true
        }

        return k
    }

    /// `en` can keep its tag in its payloads' common prefix (spec
    /// ENUMLAYOUT §6): every payload field a builtin, a pointer or a plain
    /// enum, so every payload struct is standard-layout (the
    /// common-initial-sequence read needs that) and trivially copied, so
    /// the special members are the defaulted ones and no body switches on
    /// a tag that isn't a member of its own. Anything else keeps the
    /// external tag. v1: non-generic only; a generic ADT's payloads are
    /// standard-layout per instance, which only a third C++ form could ask.
    priv fn _prefix_ok(self, en: *Declarations::EnumDecl) -> bool {
        for var i: usize = 0; i < en->variants.size(); ++i {
            var *v = en->variants[i]
            for var j: usize = 0; j < v->payload.size(); ++j {
                var *t? = v->payload[j]->type_
                if t == &null || t->canonical == &null {
                    return false
                }

                var *c? = canon_unqual(t->canonical)
                if c == &null || canon_quals(t->canonical) != 0 {
                    return false
                }

                // The variant constructor is then the field one (_ctor_form
                // asks the same), which is the only form the prefix renders.
                if !self._moves(t) {
                    return false
                }

                if isa<BuiltinType>(c) || isa<PointerType>(c) {
                    continue
                }

                if isa<RecordType>(c) {
                    var *pe? = dyn_cast_if_present<Declarations::EnumDecl>(
                        cast<RecordType>(c)->decl,
                    )

                    if pe != &null && !pe->is_adt {
                        continue
                    }
                }

                return false
            }
        }

        return true
    }

    /// `en` could be laid out without a tag (spec ENUMLAYOUT §5.2): exactly
    /// one variant carries a payload, that payload is one field (v1: a
    /// record's first-field niche, which would lift this, is answered but
    /// not laid out, see EnumLayoutQuery::niche_of), at least one variant has
    /// none, and no generic parameter is a pack. Whether it IS is the
    /// field's niche and triviality, per instance for a generic enum.
    priv fn _niche_shaped(self, en: *Declarations::EnumDecl) -> bool {
        var payloads: usize = 0
        var dataless: usize = 0
        for var i: usize = 0; i < en->variants.size(); ++i {
            var *v = en->variants[i]
            if v->payload.size() == 0 {
                dataless += 1
                continue
            }

            payloads += 1
            if v->payload.size() != 1 {
                return false
            }
        }

        if payloads != 1 || dataless == 0 {
            return false
        }

        // The specialization's head carries the niche constraint; a declared
        // one beside it would be a second requires-clause.
        if decl_requires_clause(en) != &null {
            return false
        }

        for var i: usize = 0; i < en->generic_params.size(); ++i {
            var *gp = en->generic_params[i]
            if is_null_addr(gp) || gp->is_pack {
                return false
            }
        }

        return true
    }

    /// Build the layout of every ADT `t` holds by value first, so a
    /// non-generic enum's verdict reads its field's real shape whatever
    /// order the walk meets the declarations in. Every template argument is
    /// walked, a vector's or a map's element too, which no layout holds by
    /// value: an enum met again while its own _build runs is skipped
    /// (_wants_layout). A by-value cycle is SC002 before this pass runs.
    priv fn _prebuild(self, t: *Type?) {
        if t == &null || t->canonical == &null {
            return
        }

        var *c? = canon_unqual(t->canonical)
        if c == &null {
            return
        }

        if isa<NullableType>(c) {
            var *nd? = self.sc->nullable_enum()
            if nd != &null && self._wants_layout(nd) {
                self._build(nd)
            }

            self._prebuild(cast<NullableType>(c)->inner)
            return
        }

        if !isa<RecordType>(c) {
            return
        }

        var *r = cast<RecordType>(c)
        var *en? = dyn_cast_if_present<Declarations::EnumDecl>(
            NameLookup::representative(self.tu.pattern_of(r->decl)),
        )

        if en != &null && en->is_adt && self._wants_layout(en) {
            self._build(en)
        }

        for var i: usize = 0; i < r->args.size(); ++i {
            self._prebuild(*r->args.get(i))
        }
    }

    /// The tag word (EnumNiche: adt_declared_tag_kind, which TypeExport's
    /// phase-A stand-in reads too, before this pass has run).
    priv fn _tag_kind(self, en: *Declarations::EnumDecl) -> BuiltinKind {
        return adt_declared_tag_kind(en)
    }

    /// How variant `v` is constructed (AdtCtorForm). A non-generic ADT knows
    /// its fields' facts: every one trivially copied and destroyed, the field
    /// constructor alone, else the lambda one. A generic ADT's are per
    /// instance, so it gets both, the field constructor constrained on them.
    /// An array field is never passed by value: a C++ parameter of array
    /// type is a pointer.
    ///
    /// Trivial, not merely movable: the field constructor moves each
    /// argument out of its parameter into the payload, and then destroys the
    /// parameter. The lambda form builds the payload in place and does
    /// neither. A Kairo `@move` constructor or `op delete` is user code that
    /// can count (Codegen/adt/categories.k and smoke.k do), so only for a
    /// field whose move is its bytes and whose destruction is nothing are
    /// the two forms the same program.
    priv fn _ctor_form(self,
                       v:       *Declarations::EnumVariantDecl,
                       generic: bool) -> Declarations::AdtCtorForm {
        for var j: usize = 0; j < v->payload.size(); ++j {
            var *t? = v->payload[j]->type_
            if t == &null
                || t->canonical == &null
                || isa_and_present<FixedArrayType>(canon_unqual(t->canonical)) {
                return Declarations::AdtCtorForm::Lambda
            }
        }

        if generic {
            return Declarations::AdtCtorForm::Both
        }

        for var j: usize = 0; j < v->payload.size(); ++j {
            if !self._moves(v->payload[j]->type_) {
                return Declarations::AdtCtorForm::Lambda
            }
        }

        return Declarations::AdtCtorForm::Fields
    }

    /// `t` moves as its bytes and is destroyed as nothing, and is no array
    /// (_ctor_form).
    priv fn _moves(self, t: *Type?) -> bool {
        if t == &null || t->canonical == &null {
            return false
        }

        if isa_and_present<FixedArrayType>(canon_unqual(t->canonical)) {
            return false
        }

        // A non-generic ADT's payload: concrete, so an open fact would pick
        // the Lambda form silently (Asked too early, ClassLifecycle).
        var f = lifecycle_of(self.sc)->facts_of_type_concrete(
            t->canonical,
            "EnumLayoutLowering::_moves",
        )

        return f.movable == LifecycleTri::Yes
            && f.trivially_copyable == LifecycleTri::Yes
            && f.trivial_dtor == LifecycleTri::Yes
    }

    /// The order `v`'s payload is stored in, written on it
    /// (EnumVariantDecl::stored) when it is smaller than the declared one
    /// (EnumLayoutQuery::payload_order). `prefix`: the payload struct
    /// starts with the enum's tag. Before the payload struct is minted:
    /// its fields are in this order.
    priv fn _store_payload(self,
                           en:     *Declarations::EnumDecl,
                           v:      *Declarations::EnumVariantDecl,
                           prefix: bool) {
        var q          = EnumLayoutQuery(self.sc)
        var start: u64 = 0
        var sal:   u64 = 1
        if prefix && !q.size_of(self.sc->builtin(self._tag_kind(en)), &start, &sal) {
            return
        }

        var order = q.payload_order(en, v, start, sal)
        if order.size() == 0 {
            return
        }

        var out: [*Declarations::FieldDecl]
        for var i: usize = 0; i < order.size(); ++i {
            out.push(v->payload[order[i]])
        }

        // In the enum's own arena, as its layout record's parts are not:
        // this list is read long after, by every TU that sizes the enum.
        var *ctx? = NameLookup::ctx_of(en)
        if ctx == &null {
            ctx = self.sc->ctx
        }

        v->stored.from_vec(const &out, unwrap!(ctx))
    }

    /// `struct __kairo_<V>_t` over the variant's own payload FieldDecls (file
    /// header). is_adt_payload is what gives it its placement operator new.
    /// A prefix-tagged ADT's (`prefix_tag`, the tag enum's type) starts
    /// with a tag of its own: the common initial sequence the union's
    /// tag-only member reads.
    priv fn _payload_struct(self,
                            v:          *Declarations::EnumVariantDecl,
                            const vn:   string,
                            edc:        *DeclContext,
                            prefix_tag: *Type?) -> *Declarations::StructDecl {
        var *ps = Declarations::StructDecl::create(
            self.ctx,
            v->range,
            self.synth.ident(v->name.range, LowerTargets::adt_payload_type(vn)),
            edc,
        )

        ps->mark_definition()
        self._place(ps, edc, VisibilityKind::Public, v->name.range)
        self._no_members(ps)
        ps->is_adt_payload = true
        var *pdc = ps
        var fs   = self.list_builder<*Declarations::FieldDecl>()
        if prefix_tag != &null {
            var *pt = Declarations::FieldDecl::create(
                self.ctx,
                v->name.range,
                self.synth.ident(v->name.range, LowerTargets::adt_tag_field()),
                Declarations::StorageClass::Var,
                prefix_tag,
                0,
            )

            self._place(pt, ps, VisibilityKind::Public, v->name.range)

            fs.push(pt)
        }

        var stored = variant_stored_payload(v)
        for var j: usize = 0; j < stored.size(); ++j {
            var *f = stored[j]
            fs.push(f)
            // A variant is not a DeclContext, so the parser leaves its
            // payload fields with no scope at all. To C++ they are members
            // of this struct, and that is where a spelling of one
            // (Speller::leaf reads the name in its scope's TU) and a use of
            // one (EmitPlan::_member_owner) must find it. This is the only
            // writer: a scope already here means a second one exists, and
            // whichever ran last would silently decide where the field lives.
            var fd: *Decl = f
            if fd->semantic_dc != &null || fd->lexical_dc != &null {
                kairo::std::ice_fail(
                    "EnumLayoutLowering: payload field already has a scope; this pass is its only writer",
                )
            }

            fd->semantic_dc = pdc
            fd->lexical_dc  = pdc
        }

        fs.freeze_into(&ps->fields)
        return ps
    }

    /// A generic ADT's flag: a compile-time bool (eval, C++'s `static
    /// constexpr`) whose initializer InterfaceEmitter writes.
    priv fn _flag(self,
                  const name: string,
                  at:         SourceRange,
                  edc:        *DeclContext,
                  ldc:        *DeclContext,
                  fields:     *ListBuilder<*Declarations::FieldDecl>) {
        var *f = Declarations::FieldDecl::create(
            self.ctx,
            at,
            self.synth.ident(at, name),
            Declarations::StorageClass::Eval,
            self.sc->builtin(BuiltinKind::Bool),
            fields->size() as u32,
        )

        self._place(f, edc, VisibilityKind::Public, at)
        ldc->add_decl(f)
        fields->push(f)
    }

    /// # the Null lang item

    /// By identity with the lang item, never by name: a user may declare an
    /// enum called Null.
    priv fn _is_nullable(self, en: *Declarations::EnumDecl) -> bool {
        var *nd? = self.sc->nullable_enum()
        return nd != &null && nd == en
    }

    /// `T?`'s C++ surface on top of the ADT (Compiler/Spec/Nullables.md#the-library-type): the ADT
    /// already holds a real T only while present and transfers it as T
    /// does; these are the constructors every implicit conversion into a
    /// nullable is, and the primitives the desugars and a C++ host call.
    /// The null constructor's parameter is a real ParamDecl so its null_t is
    /// spelled like any type; the rest are rendered from the payload.
    priv fn _nullable_surface(self,
                              ldc:     *DeclContext,
                              methods: *ListBuilder<*Declarations::FunctionDecl>,
                              en:      *Declarations::EnumDecl) {
        var at = en->name.range
        self._member(
            ldc,
            methods,
            self._role(
                en,
                en->name,
                Declarations::AdtRole::NullDefault,
                Declarations::AdtForm::Body,
                0,
                VisibilityKind::Public,
            ),
        )

        var *from = self._role(
            en,
            en->name,
            Declarations::AdtRole::NullFrom,
            Declarations::AdtForm::Body,
            0,
            VisibilityKind::Public,
        )

        var *nt? = self.sc->well_known->get(WellKnownType::NullT)
        if nt == &null {
            kairo::std::ice_fail(
                "EnumLayoutLowering: the Null lang item without null_t; Lib/builtin declares both",
            )
        }

        var ps = self.list_builder<*Declarations::ParamDecl>()
        ps.push(
            Declarations::ParamDecl::create(
                self.ctx,
                at,
                self.synth.ident(at, LowerTargets::nullable_null_param()),
                self._type_of(NameLookup::representative(nt)),
                0,
            ),
        )

        ps.freeze_into(&from->params)
        self._member(ldc, methods, from)
        self._member(
            ldc,
            methods,
            self._role(
                en,
                en->name,
                Declarations::AdtRole::ValueCopy,
                Declarations::AdtForm::Body,
                0,
                VisibilityKind::Public,
            ),
        )

        self._member(
            ldc,
            methods,
            self._role(
                en,
                en->name,
                Declarations::AdtRole::ValueMove,
                Declarations::AdtForm::Body,
                0,
                VisibilityKind::Public,
            ),
        )

        var *assign = self._role(
            en,
            self.synth.ident(at, LowerTargets::nullable_assign_temp()),
            Declarations::AdtRole::ValueAssign,
            Declarations::AdtForm::Body,
            0,
            VisibilityKind::Public,
        )

        // Called by Kairo code (NullableTypeLowering), so it declares the
        // parameter a call is matched against: the payload, moved in.
        var av = self.list_builder<*Declarations::ParamDecl>()
        for var i: usize = 0; i < en->variants.size(); ++i {
            var *v = en->variants[i]
            if is_null_addr(v) || v->payload.size() != 1 {
                continue
            }

            var *ap = Declarations::ParamDecl::create(
                self.ctx,
                at,
                self.synth.ident(at, "v"),
                v->payload[0]->type_,
                0,
            )

            ap->mode = ParamMode::Move
            av.push(ap)
        }

        av.freeze_into(&assign->params)
        self._member(ldc, methods, assign)

        var is_null = self.synth.ident(at, LowerTargets::nullable_is_null())
        var value   = self.synth.ident(at, LowerTargets::nullable_value())
        self._member(
            ldc,
            methods,
            self._role(
                en,
                is_null,
                Declarations::AdtRole::IsNull,
                Declarations::AdtForm::Body,
                0,
                VisibilityKind::Public,
            ),
        )

        self._member(
            ldc,
            methods,
            self._role(
                en,
                value,
                Declarations::AdtRole::ValueRef,
                Declarations::AdtForm::Body,
                0,
                VisibilityKind::Public,
            ),
        )

        self._member(
            ldc,
            methods,
            self._role(
                en,
                value,
                Declarations::AdtRole::ValueCref,
                Declarations::AdtForm::Body,
                0,
                VisibilityKind::Public,
            ),
        )

        self._member(
            ldc,
            methods,
            self._role(
                en,
                en->name,
                Declarations::AdtRole::Equal,
                Declarations::AdtForm::Body,
                0,
                VisibilityKind::Public,
            ),
        )
    }

    /// # the special members

    /// The one form of each special member a non-generic ADT's facts select
    /// (file header). Each assignment takes its constructor's form.
    priv fn _chosen(self,
                    ldc:     *DeclContext,
                    methods: *ListBuilder<*Declarations::FunctionDecl>,
                    en:      *Declarations::EnumDecl) {
        var *f = lifecycle_of(self.sc)->facts_of(en)
        // Nothing in a non-generic enum's own declaration waits on a
        // parameter. An Unknown comes from a payload whose facts do (an
        // instance of a generic record reads its pattern's until facts are
        // computed per instance), and a form picked for it would be a guess.
        // FeatureGateCheck reports exactly this case (the same
        // lifecycle_open), so reaching it means that gate has a hole.
        if lifecycle_open(f) {
            kairo::std::ice_fail(
                "EnumLayoutLowering: non-generic ADT with unknown lifecycle facts",
            )
        }

        var copy_form = Declarations::AdtForm::Trivial
        var move_form = Declarations::AdtForm::Trivial
        var dtor_form = Declarations::AdtForm::Trivial
        if f->trivially_copyable != LifecycleTri::Yes {
            copy_form = if (f->category == LifecycleCategory::Copy) => (Declarations::AdtForm::Body)
                        else => Declarations::AdtForm::Deleted
            move_form = if (f->category == LifecycleCategory::NonTransfer) => (Declarations::AdtForm::Deleted)
                        else => Declarations::AdtForm::Body
        } else if f->category != LifecycleCategory::Copy {
            // Every payload's bytes copy, but one is MOVE: a defaulted copy
            // would be implicitly deleted, so the pair is not defaulted.
            copy_form = Declarations::AdtForm::Deleted
        }

        if f->trivial_dtor != LifecycleTri::Yes {
            dtor_form = if (f->destructible == LifecycleTri::Yes) => (Declarations::AdtForm::Body)
                        else => Declarations::AdtForm::Deleted
        }

        self._member(
            ldc,
            methods,
            self._role(
                en,
                en->name,
                Declarations::AdtRole::CopyCtor,
                copy_form,
                0,
                VisibilityKind::Public,
            ),
        )

        self._member(
            ldc,
            methods,
            self._role(
                en,
                en->name,
                Declarations::AdtRole::MoveCtor,
                move_form,
                0,
                VisibilityKind::Public,
            ),
        )

        self._member(
            ldc,
            methods,
            self._role(
                en,
                en->name,
                Declarations::AdtRole::CopyAssign,
                copy_form,
                0,
                VisibilityKind::Public,
            ),
        )

        self._member(
            ldc,
            methods,
            self._role(
                en,
                en->name,
                Declarations::AdtRole::MoveAssign,
                move_form,
                0,
                VisibilityKind::Public,
            ),
        )

        self._member(
            ldc,
            methods,
            self._role(
                en,
                en->name,
                Declarations::AdtRole::Dtor,
                dtor_form,
                0,
                VisibilityKind::Public,
            ),
        )
    }

    /// A generic ADT's three forms of `role`, in the order InterfaceEmitter
    /// writes them.
    priv fn _three(self,
                   ldc:     *DeclContext,
                   methods: *ListBuilder<*Declarations::FunctionDecl>,
                   en:      *Declarations::EnumDecl,
                   role:    Declarations::AdtRole) {
        self._member(
            ldc,
            methods,
            self._role(
                en,
                en->name,
                role,
                Declarations::AdtForm::Trivial,
                0,
                VisibilityKind::Public,
            ),
        )

        self._member(
            ldc,
            methods,
            self._role(
                en,
                en->name,
                role,
                Declarations::AdtForm::Body,
                0,
                VisibilityKind::Public,
            ),
        )

        self._member(
            ldc,
            methods,
            self._role(
                en,
                en->name,
                role,
                Declarations::AdtForm::Deleted,
                0,
                VisibilityKind::Public,
            ),
        )
    }

    /// A function with no Kairo body, rendered from `role` and `form`.
    /// Never an operator, whatever C++ it becomes (`~E`, `operator=`): its
    /// name is an identifier token, which is all a minted decl can spell. A
    /// defaulted or deleted form carries that body kind; the others none.
    priv fn _role(self,
                  en:      *Declarations::EnumDecl,
                  name:    Token,
                  role:    Declarations::AdtRole,
                  form:    Declarations::AdtForm,
                  variant: u32,
                  vis:     VisibilityKind) -> *Declarations::FunctionDecl {
        var *edc = en
        var *f = Declarations::FunctionDecl::create(
            self.ctx,
            name.range,
            name,
            edc,
        )

        self._place(f, edc, vis, name.range)
        f->params   = create_empty_frozen_list<*Declarations::ParamDecl>()
        f->op_token = create_empty_frozen_list<Token>()
        f->generic_params = create_empty_frozen_list<*Declarations::GenericParamDecl>()
        f->spec_args       = create_empty_frozen_list<*Type>()
        f->requires_clause = &null
        f->is_implicit     = true
        f->body_kind       = Declarations::FnBodyKind::None
        if form == Declarations::AdtForm::Trivial {
            f->body_kind = Declarations::FnBodyKind::Default
        }

        if form == Declarations::AdtForm::Deleted {
            f->body_kind = Declarations::FnBodyKind::Delete
        }

        f->adt_role    = role
        f->adt_form    = form
        f->adt_variant = variant
        return f
    }

    priv fn _member(self,
                    ldc:     *DeclContext,
                    methods: *ListBuilder<*Declarations::FunctionDecl>,
                    f:       *Declarations::FunctionDecl) {
        ldc->add_decl(f)
        methods->push(f)
    }

    /// # minting

    /// Every minted decl belongs to the enum, so it is spelled and planned as
    /// a member of it (a tag enum's variants belong to the tag enum). None
    /// joins a symbol table: nothing finds them by name.
    priv fn _place(self, d: *Decl, dc: *DeclContext, vis: VisibilityKind, at: SourceRange) {
        d->semantic_dc = dc
        d->lexical_dc  = dc
        d->set_visibility(vis, at)
    }

    priv fn _no_members(self, s: *Declarations::StructDecl) {
        s->fields     = create_empty_frozen_list<*Declarations::FieldDecl>()
        s->methods    = create_empty_frozen_list<*Declarations::FunctionDecl>()
        s->implements = create_empty_frozen_list<Declarations::InheritEdge>()
        s->generic_params = create_empty_frozen_list<*Declarations::GenericParamDecl>()
        s->spec_args = create_empty_frozen_list<*Type>()
    }

    priv fn _type_of(self, d: *Decl?) -> *Type? {
        return self.sc->types->record(d, &null)
    }
}
