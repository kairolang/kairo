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
///           Opt(::__kairo_vt<0>, T v) noexcept requires (<T trivial>)   // AdtCtorForm
///               : __kairo_tag(__kairo_Tag::Some), __kairo_Some{static_cast<T&&>(v)} {}
///           template <class F> Opt(::__kairo_vt<0>, F&& f) noexcept
///               : __kairo_tag(__kairo_Tag::Some), __kairo_Some(static_cast<F&&>(f)()) {}
///           Opt(::__kairo_vt<1>) noexcept : __kairo_tag(__kairo_Tag::None) {}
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
///     (EnumDecl::adt_niche_shape). It is laid out with no tag and no union
///     (the payload struct is the record's one member) when the field
///     has at least as many invalid bit patterns as there are dataless
///     variants (EnumLayoutQuery::niche_of: a pointer's null, a dense plain
///     enum's or a tagged ADT's spare tag values, what a niche-filled ADT
///     leaves) and is trivially copied and destroyed, so every special
///     member stays the defaulted one. Dataless variant j (in declaration
///     order) is the field's pattern j. For `Opt<*Foo>` that is
///     `__kairo_Some.v == nullptr` for None, and `sizeof` is a pointer's.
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
ffi "c++" import "llvm/ADT/SmallVector.h"

import AST::ASTSupport::{
    FrozenList,
    create_empty_frozen_list,
}
import AST::AttrFacts::AttrFacts
import AST::Context::DeclContext::DeclContext
import AST::Context::InstantiationRegistry::InstanceEntry
import AST::Context::TranslationUnit::TranslationUnit
import AST::DeclFacts::{
    adt_expansion_at,
    adt_pack_param,
    adt_pack_variant,
    adt_variant_at,
    adt_variant_pos,
    decl_generic_params,
    decl_is_imported,
    decl_is_instance,
    decl_pattern,
    decl_requires_clause,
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
}
import AST::Kind::DeclKind::to_string
import AST::Kind::TypeKind::TypeKind
import AST::LangItems::{
    LowerTargets,
    WellKnownType,
    to_string,
}
import AST::Mixin::Annotation::VisibilityKind
import AST::Mixin::FFILinkage::ForeignLayout
import AST::Node::Base::{
    Decl,
    Expr,
    Type,
}
import AST::Node::CanonicalNodes::{
    BuiltinKind,
    BuiltinType,
    RecordType,
    canon_quals,
    canon_unqual,
}
import AST::Node::Casting::{
    cast,
    dyn_cast,
    isa,
}
import AST::Node::Declarations
import AST::Node::Expressions::{
    BinaryOperatorExpr,
    CallExpr,
    CastMode,
    PanicOp,
    PanicOpExpr,
    UnaryOperatorExpr,
    VariantInitExpr,
}
import AST::Node::PrimaryExpressions::{
    ChainExpr,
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
import AST::VisibilityFacts::{
    default_visibility_of,
    tu_module_dir,
}
import AST::Visitor::ASTWriter::{
    ASTWriter,
    ListBuilder,
}
import Codegen::Spell::Spell::{
    Speller,
    VIS_INTERNAL,
    VIS_NONE,
    VIS_PRIV,
    VIS_PROT,
    VIS_PUB,
}
import Diagnostic::Registry::DiagID
import Interop::Clang::HeaderSet::HeaderSet
import Location::SourceRange::SourceRange
import Native::Thread::sema_mint_rank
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
import Sema::Type::TypeUtil::TypeUtil
import Token::Token::Token
import Token::TokenKind::TokenKind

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

/// One layout-twin query's memo (EnumLayoutQuery::_twin_record): each
/// canonical record type's twin and its POD-uncertainty, so a type named
/// twice in one class (a base and a field) is one clang record, as it is
/// one class in the emitted C++. Never kept past the query.
pub class TwinMemo {
    pub var keys: [unsafe *Type]
    pub var qs:   [clang::QualType]
    pub var unc:  [u8]

    fn TwinMemo(self) = default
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
    pub var  sc:    *SemaContext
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

    fn EnumLayoutQuery(self) { }

    pub fn EnumLayoutQuery(self, sc: *SemaContext) {
        self.sc    = sc
        self.tu    = TypeUtil(sc)
        self.synth = LowerSynth(sc)
    }

    /// The ADT pattern behind the value type `t` (an instance answers its
    /// pattern: an instance shares its pattern's record), or null.
    fn adt_of(self, t: unsafe *Type) -> unsafe *Declarations::EnumDecl {
        if t == &null {
            return &null
        }

        var unsafe *d = self.tu.record_decl(self.tu.as_value(t))
        if d == &null {
            return &null
        }

        var unsafe *en = dyn_cast<Declarations::EnumDecl>(self.tu.pattern_of(d))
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
                     en:         unsafe *Declarations::EnumDecl,
                     const args: FrozenList<unsafe *Type>,
                     ft:         unsafe *Type) -> unsafe *Type {
        return self._type_at(unsafe (en as unsafe *Decl), args, ft)
    }

    /// field_type_at for any generic record `owner`: its parameters read
    /// as `args`, a pointer as itself, a type naming none as itself.
    priv fn _type_at(self,
                     owner_d:    unsafe *Decl,
                     const args: FrozenList<unsafe *Type>,
                     ft:         unsafe *Type) -> unsafe *Type {
        if ft == &null || ft->canonical == &null {
            return &null
        }

        var unsafe *c = canon_unqual(ft->canonical)
        if c == &null {
            return &null
        }

        var unsafe *gp = dyn_cast<GenericParamType>(c)
        // A pack-expanded variant's field: one type per element, none here.
        if gp != &null && gp->is_pack {
            return &null
        }

        if gp != &null {
            var unsafe *owner = gp->owner
            if owner != &null {
                owner = NameLookup::representative(owner)
            }

            if owner != NameLookup::representative(owner_d)
                || (gp->param_index as usize) >= args.size() {
                return &null
            }

            var unsafe *a = *args.get(gp->param_index as usize)
            if a == &null || a->is_dependent() || a->is_instantiation_dependent() {
                return &null
            }

            return a
        }

        if isa<PointerType>(c) {
            return ft
        }

        if c->is_dependent() || c->is_instantiation_dependent() {
            return &null
        }

        return ft
    }

    /// EnumLayoutLowering built `en`'s record: every query below has an
    /// answer.
    pub fn has_layout(self, en: unsafe *Declarations::EnumDecl) -> bool {
        return en != &null && en->is_adt && en->adt_layout != &null
    }

    /// Whether variant `index` has a payload to read. Every `index`
    /// below is EXPANDED (adt_variant_at): a variant's position, or for
    /// element k of the pack-expanded variant at position p, p + k: its
    /// tag. Without a pack-expanded variant the two are the same.
    pub fn has_payload(self, en: unsafe *Declarations::EnumDecl, index: u32) -> bool {
        var unsafe *v = adt_variant_at(en, index as usize)
        return v != &null && v->adt_member != &null
    }

    /// Tags are the positions `0..N-1`: a switch over them is complete and
    /// clang can index a table by them. Not with explicit tag values.
    fn is_exhaustive_dense(self, en: unsafe *Declarations::EnumDecl) -> bool {
        return self.has_layout(en) && !en->adt_explicit_tags
    }

    /// The discriminant variant `index` is stored as in a value of type
    /// `t`: an ordinary variant's position; element k of a pack-expanded
    /// variant, the variant's position plus k, or under type-id tags
    /// (AdtLayoutKnobs, the Panic lang item) the panic type id of the
    /// element's type at `t` (PanicSets). InterfaceEmitter's constructor
    /// and destroy / copy helpers store and read the same values: this is
    /// the one rule, and `t` must be concrete for an element's.
    fn tag_value(self, t: unsafe *Type, en: unsafe *Declarations::EnumDecl, index: u32) -> u64 {
        var unsafe *v = adt_variant_at(en, index as usize)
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
    fn payload_offset(self, t: unsafe *Type, off: unsafe *u64) -> bool {
        var        sz: u64 = 0
        var        al: u64 = 0
        var unsafe *en     = self.adt_of(t)
        if en == &null || en->adt_union_align == 0 {
            return false
        }

        if !self.size_of(t, unsafe &sz, unsafe &al) {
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
    fn shape_at(self, t: unsafe *Type) -> AdtShape {
        var unsafe *en = self.adt_of(t)
        if en == &null || !en->adt_niche_shape {
            return AdtShape::Tagged
        }

        if en->generic_params.size() == 0 {
            return if (en->adt_niche) => (AdtShape::Niche) else => AdtShape::Tagged
        }

        var unsafe *v = self.tu.as_value(t)
        if v == &null || v->is_dependent() || v->is_instantiation_dependent() {
            return AdtShape::Opaque
        }

        var        args = self.tu.record_args(v)
        var unsafe *pv  = en->variants[adt_niche_payload_variant(en) as usize]
        var unsafe *ft  = self.field_type_at(en, args, pv->payload[0]->type_)
        if ft == &null {
            return AdtShape::Opaque
        }

        var verdict = self.niche_verdict(en, ft)
        if verdict == LifecycleTri::Unknown {
            return AdtShape::Opaque
        }

        return if (verdict == LifecycleTri::Yes) => (AdtShape::Niche) else => AdtShape::Tagged
    }

    /// Whether a niche-shaped `en` whose one payload field has type `ft`
    /// is laid out niche-filled, or Unknown. The rule (spec
    /// ENUMLAYOUT §5.2): the field holds a niche of at least as many
    /// patterns as there are dataless variants, and is trivially copied and
    /// destroyed, which keeps every special member trivial. InterfaceEmitter
    /// writes C++'s side of it as the specialization's constraint.
    fn niche_verdict(self, en: unsafe *Declarations::EnumDecl, ft: unsafe *Type) -> LifecycleTri {
        var n = self.niche_of(ft)
        if n == niche_unknown() {
            return LifecycleTri::Unknown
        }

        if n < adt_niche_dataless(en) {
            return LifecycleTri::No
        }

        return self.trivial(ft)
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
    /// `bool` is not a row: a C++ `bool` cannot hold 2, so it needs a
    /// storage override first. A record's first niche-bearing field (the
    /// spec's struct row) is answered by niche_of_record, which no layout
    /// reads yet: C++ can only build a record holding a pattern by
    /// aggregate initialization, which most Kairo records do not allow.
    fn niche_of(self, t: unsafe *Type) -> u64 {
        if t == &null || t->canonical == &null {
            return niche_unknown()
        }

        var unsafe *c = canon_unqual(t->canonical)
        if c == &null {
            return niche_unknown()
        }

        if isa<NullableType>(c) {
            // Read through the lang item, not the lowered record: an ADT
            // laid out before NullableTypeLowering asks this of a `T?` field.
            var unsafe *nd = self.sc->nullable_enum()
            if !self.has_layout(nd) {
                return niche_unknown()
            }

            var unsafe *inner = cast<NullableType>(c)->inner
            var        v      = self.niche_verdict(nd, inner)
            if v == LifecycleTri::Unknown {
                return niche_unknown()
            }

            if v == LifecycleTri::No {
                return adt_tag_niche_count(nd)
            }

            var n    = self.niche_of(inner)
            var used = adt_niche_dataless(nd)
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

            var unsafe *d  = self.tu.pattern_of(cast<RecordType>(c)->decl)
            var unsafe *en = dyn_cast<Declarations::EnumDecl>(d)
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
                    var unsafe *inner = self._niche_field_type(c, en)
                    var        n      = self.niche_of(inner)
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
    fn niche_of_record(self, t: unsafe *Type) -> u64 {
        var n = self.niche_of(t)
        if n != 0 {
            return n
        }

        var unsafe *d  = self.tu.record_decl(self.tu.as_value(t))
        var unsafe *sd = dyn_cast<Declarations::StructDecl>(d)
        if sd == &null {
            return 0
        }

        for var i: usize = 0; i < sd->fields.size(); ++i {
            var unsafe *f = sd->fields[i]
            if f == &null || f->storage == Declarations::StorageClass::Eval {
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
    priv fn _niche_field_type(self,
                              c:  unsafe *Type,
                              en: unsafe *Declarations::EnumDecl) -> unsafe *Type {
        var unsafe *pv = en->variants[adt_niche_payload_variant(en) as usize]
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
    fn trivial(self, t: unsafe *Type) -> LifecycleTri {
        if t == &null || t->canonical == &null {
            return LifecycleTri::Unknown
        }

        var unsafe *c = canon_unqual(t->canonical)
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
            var unsafe *d  = self.tu.pattern_of(cast<RecordType>(c)->decl)
            var unsafe *en = dyn_cast<Declarations::EnumDecl>(d)
            if en != &null && !en->is_adt {
                return LifecycleTri::Yes
            }

            if en != &null && en->generic_params.size() > 0 {
                var args = self.tu.record_args(c)
                for var i: usize = 0; i < en->variants.size(); ++i {
                    var unsafe *v = en->variants[i]
                    for var j: usize = 0; j < v->payload.size(); ++j {
                        var unsafe *ft = self.field_type_at(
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

    /// The size and alignment in bytes of a value of type `t`, for the
    /// types whose layout is plain arithmetic: builtins, pointers, plain
    /// enums, and ADTs made of them. False for anything else; nothing then
    /// pins a size. Public for kals, whose hover shows this size (and
    /// nothing where it says false).
    pub fn size_of(self, t: unsafe *Type, size: unsafe *u64, align: unsafe *u64) -> bool {
        if t == &null || t->canonical == &null {
            return false
        }

        var unsafe *c = canon_unqual(t->canonical)
        if c == &null {
            return false
        }

        if isa<NullableType>(c) {
            var unsafe *lw = cast<NullableType>(c)->lowered
            if lw == &null {
                return false
            }

            return self.size_of(lw, size, align)
        }

        if isa<BuiltinType>(c) || isa<PointerType>(c) {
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
            var unsafe *fa = cast<FixedArrayType>(c)
            if fa->is_incomplete || fa->extent_param != &null {
                return false
            }

            var es: u64 = 0
            var ea: u64 = 0
            if !self.size_of(fa->element, unsafe &es, unsafe &ea) {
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

        if self.foreign
            && decl_is_instance(cast<RecordType>(c)->decl)
            && !decl_is_imported(cast<RecordType>(c)->decl)
            && dyn_cast<Declarations::EnumDecl>(
                self.tu.pattern_of(cast<RecordType>(c)->decl),
            ) == &null {
            return self._instance_size(c, size, align)
        }

        var unsafe *en = dyn_cast<Declarations::EnumDecl>(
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
                self.sc->builtin(enum_niche_kind(en)),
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
        if !self.size_of(
            self.sc->builtin(adt_tag_kind(en)),
            unsafe &ts,
            unsafe &ta,
        ) {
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
            var unsafe *v = en->variants[i]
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

            for var e: usize = 0; e < nel; ++e {
                var off: u64 = if (prefix) => (ts) else => 0
                var sal: u64 = if (prefix) => (ta) else => 1
                for var j: usize = 0; j < v->payload.size(); ++j {
                    var unsafe *ft = v->payload[j]->type_
                    var unsafe *pg = dyn_cast<GenericParamType>(
                        canon_unqual(ft->canonical),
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

                    if !vu && (ft == &null || !self.size_of(ft, unsafe &fs, unsafe &fa)) {
                        return false
                    }

                    off = self._round(off, fa) + fs
                    if fa > sal {
                        sal = fa
                    }
                }

                var ssz = self._round(off, sal)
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
    priv fn _plain_fields(self,
                          d_in: unsafe *Decl) -> unsafe *FrozenList<unsafe *Declarations::FieldDecl> {
        var unsafe *d = NameLookup::representative(d_in)
        if d == &null || decl_is_imported(d) || decl_is_instance(d) {
            return &null
        }

        if decl_generic_params(d).size() > 0 {
            return &null
        }

        var fields:  unsafe *FrozenList<unsafe *Declarations::FieldDecl>    = &null
        var methods: unsafe *FrozenList<unsafe *Declarations::FunctionDecl> = &null
        var unsafe *sd = dyn_cast<Declarations::StructDecl>(d)
        var unsafe *cd = dyn_cast<Declarations::ClassDecl>(d)
        if sd != &null {
            if sd->adt_of != &null || sd->tuple_arity > 0 {
                return &null
            }

            fields  = unsafe &sd->fields
            methods = unsafe &sd->methods
        } else if cd != &null {
            if cd->derives_list.size() > 0 {
                return &null
            }

            fields  = unsafe &cd->fields
            methods = unsafe &cd->methods
        } else {
            return &null
        }

        for var i: usize = 0; i < methods->size(); ++i {
            var unsafe *m = (*methods)[i]
            if m != &null
                && (m->abi == Declarations::AbiKind::Virtual
                    || m->abi == Declarations::AbiKind::Override
                    || m->body_kind == Declarations::FnBodyKind::Virtual) {
                return &null
            }
        }

        return fields
    }

    /// The per-object fields of the plain record `d` (_plain_fields), in
    /// declaration order, each with its size and alignment as size_of
    /// answers for its type. False when `d` is not plain or any field's
    /// size is unknown. Layout attributes are not applied: a caller that
    /// cares refuses an `@packed` / `@align` record itself.
    pub fn record_fields(self,
                         d:      unsafe *Decl,
                         out:    unsafe *[unsafe *Declarations::FieldDecl],
                         sizes:  unsafe *[u64],
                         aligns: unsafe *[u64]) -> bool {
        var unsafe *fields = self._plain_fields(d)
        if fields == &null {
            return false
        }

        for var i: usize = 0; i < fields->size(); ++i {
            var unsafe *f = (*fields)[i]
            if f == &null || f->is_static() {
                continue
            }

            var fs: u64 = 0
            var fa: u64 = 0
            if !self.size_of(f->type_, unsafe &fs, unsafe &fa) {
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
    pub fn payload_start(self,
                         en:    unsafe *Declarations::EnumDecl,
                         off:   unsafe *u64,
                         align: unsafe *u64) -> bool {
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
    /// in declaration order, each at its alignment, the whole rounded to
    /// the widest; empty is one byte. Only the shape _plain_fields admits;
    /// anything else is not answered. What reads this pins it: an ADT
    /// instance's predicted size is a static_assert beside it.
    priv fn _plain_record_size(self,
                               d_in:  unsafe *Decl,
                               size:  unsafe *u64,
                               align: unsafe *u64) -> bool {
        var unsafe *fields = self._plain_fields(d_in)
        if fields == &null {
            return false
        }

        var unsafe *d = NameLookup::representative(d_in)

        // `@packed` / `@align(N)` (AttrFacts), as clang lays out the
        // `__attribute__((packed, aligned(N)))` Speller writes: a packed
        // record's members sit at alignment 1 unless a member's own
        // `@align` says otherwise; a member's `@align` raises its alignment
        // (in a packed record it IS its alignment); the record's `@align`
        // raises the whole, and the size rounds up to it.
        var packed     = AttrFacts::is_packed(d)
        var want       = AttrFacts::align_of(d)
        var off:   u64 = 0
        var al:    u64 = 1
        var any        = false
        for var i: usize = 0; i < fields->size(); ++i {
            var unsafe *f = (*fields)[i]
            if f == &null || f->is_static() {
                continue
            }

            var fs: u64 = 0
            var fa: u64 = 0
            if !self.size_of(f->type_, unsafe &fs, unsafe &fa) {
                return false
            }

            var fal = AttrFacts::align_of(f)
            if packed {
                fa = if (fal != 0) => (fal) else => 1
            } else if fal > fa {
                fa = fal
            }

            off = self._round(off, fa) + fs
            if fa > al {
                al = fa
            }

            any = true
        }

        if want > al {
            al = want
        }

        *size  = if (any) => (self._round(off, al)) else => self._round(1, al)
        *align = al
        return true
    }

    /// Foreign mode: `d_in` is an imported record (or a filled instance
    /// shell of an imported template) whose clang layout DeclImport kept.
    priv fn _foreign_size(self, d_in: unsafe *Decl, size: unsafe *u64, align: unsafe *u64) -> bool {
        var unsafe *d = d_in
        if d == &null || !decl_is_imported(d) {
            d = NameLookup::representative(d_in)
            if d == &null || !decl_is_imported(d) {
                return false
            }
        }

        var lay: unsafe *ForeignLayout = &null
        if isa<Declarations::ClassDecl>(d) {
            lay = unsafe &cast<Declarations::ClassDecl>(d)->layout
        } else if isa<Declarations::StructDecl>(d) {
            lay = unsafe &cast<Declarations::StructDecl>(d)->layout
        } else if isa<Declarations::UnionDecl>(d) {
            lay = unsafe &cast<Declarations::UnionDecl>(d)->layout
        }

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
    priv fn _instance_size(self, c: unsafe *Type, size: unsafe *u64, align: unsafe *u64) -> bool {
        var unsafe *d   = cast<RecordType>(c)->decl
        var unsafe *pat = NameLookup::representative(decl_pattern(d))
        if pat == &null || pat == d || decl_is_imported(pat) || self._any_attr(pat) {
            return false
        }

        var fields:  unsafe *FrozenList<unsafe *Declarations::FieldDecl>    = &null
        var methods: unsafe *FrozenList<unsafe *Declarations::FunctionDecl> = &null
        var unsafe *sd = dyn_cast<Declarations::StructDecl>(pat)
        var unsafe *cd = dyn_cast<Declarations::ClassDecl>(pat)
        if sd != &null {
            if sd->adt_of != &null || sd->tuple_arity > 0 {
                return false
            }

            fields  = unsafe &sd->fields
            methods = unsafe &sd->methods
        } else if cd != &null {
            if cd->derives_list.size() > 0 {
                return false
            }

            fields  = unsafe &cd->fields
            methods = unsafe &cd->methods
        } else {
            return false
        }

        for var i: usize = 0; i < methods->size(); ++i {
            var unsafe *m = (*methods)[i]
            if m != &null
                && (m->abi == Declarations::AbiKind::Virtual
                    || m->abi == Declarations::AbiKind::Override
                    || m->body_kind == Declarations::FnBodyKind::Virtual) {
                return false
            }
        }

        var args     = self.tu.record_args(c)
        var off: u64 = 0
        var al:  u64 = 1
        var any      = false
        for var i: usize = 0; i < fields->size(); ++i {
            var unsafe *f = (*fields)[i]
            if f == &null || f->is_static() {
                continue
            }

            var unsafe *ft     = self._type_at(pat, args, f->type_)
            var        fs: u64 = 0
            var        fa: u64 = 0
            if ft == &null || !self.size_of(ft, unsafe &fs, unsafe &fa) {
                return false
            }

            off = self._round(off, fa) + fs
            if fa > al {
                al = fa
            }

            any = true
        }

        *size  = if (any) => (self._round(off, al)) else => 1
        *align = al
        return true
    }

    /// `d`, or one of its fields, carries an attribute (a layout one or
    /// not: the instance path does not tell them apart).
    priv fn _any_attr(self, d: unsafe *Decl) -> bool {
        if d->has_attribute() {
            return true
        }

        var unsafe *cd = dyn_cast<Declarations::ClassDecl>(d)
        var unsafe *sd = dyn_cast<Declarations::StructDecl>(d)
        if cd != &null {
            for var i: usize = 0; i < cd->fields.size(); ++i {
                if cd->fields[i] != &null
                    && unsafe (cd->fields[i] as unsafe *Decl)->has_attribute() {
                    return true
                }
            }
        } else if sd != &null {
            for var i: usize = 0; i < sd->fields.size(); ++i {
                if sd->fields[i] != &null
                    && unsafe (sd->fields[i] as unsafe *Decl)->has_attribute() {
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
    priv fn _needs_twin(self, c: unsafe *Type) -> bool {
        var unsafe *d = cast<RecordType>(c)->decl
        if d == &null || decl_is_imported(d) {
            return false
        }

        var unsafe *pat = NameLookup::representative(decl_pattern(d))
        if pat == &null || decl_is_imported(pat) || isa<Declarations::EnumDecl>(pat) {
            return false
        }

        // A union: size_of has no rule for one (kals' own union rule covers
        // a union's hover, not a field of union type); clang lays it out.
        if isa<Declarations::UnionDecl>(pat) {
            return true
        }

        var unsafe *cd = dyn_cast<Declarations::ClassDecl>(pat)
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
    priv fn _compiler_needs_twin(self, c: unsafe *Type) -> bool {
        var unsafe *d = NameLookup::representative(cast<RecordType>(c)->decl)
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
    priv fn _packed_record_member(self, pat: unsafe *Decl) -> bool {
        if !AttrFacts::is_packed(pat) {
            return false
        }

        var fields = self._twin_fields_of(pat)
        for var i: usize = 0; i < fields.size(); ++i {
            var unsafe *f = fields[i]
            if f == &null || f->is_static() || f->type_ == &null || f->type_->canonical == &null {
                continue
            }

            var unsafe *ft = canon_unqual(f->type_->canonical)
            while ft != &null && isa<FixedArrayType>(ft) {
                ft = canon_unqual(cast<FixedArrayType>(ft)->element)
            }

            if ft != &null && (isa<RecordType>(ft) || isa<NullableType>(ft)) {
                return true
            }
        }

        return false
    }

    /// The header sets a twin may be built in, best first: the asking TU's
    /// own (it names what the record's C++ parts need), the record's TU's,
    /// then the nearest one through the asking TU's imports: a file with
    /// no `ffi` import still has a clang AST in reach (the builtins' sets),
    /// and a twin of Kairo-only parts needs nothing more than the target.
    priv fn _twin_sets(self, d: unsafe *Decl) -> [unsafe *HeaderSet] {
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

        if out.size() > 0 || mine == &null || self.sc->g == &null {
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
    priv fn _twin_size(self, c: unsafe *Type, size: unsafe *u64, align: unsafe *u64) -> bool {
        var sets = self._twin_sets(cast<RecordType>(c)->decl)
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
            var unc  = false
            var q = self._twin_type(unsafe &tx, c, unsafe &memo, 0, unsafe &unc)
            var ok = (!q.isNull()) && tx.twin_measure(q, size, align)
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
                       tx:    unsafe *TypeExport,
                       t:     unsafe *Type,
                       memo:  unsafe *TwinMemo,
                       depth: u32,
                       unc:   unsafe *bool) -> clang::QualType {
        *unc = false
        if t == &null || depth > 64 {
            return clang::QualType()
        }

        var unsafe *c = canon_unqual(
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
            var unsafe *ld = NameLookup::representative(
                cast<BuiltinType>(c)->lang_decl,
            )

            if ld == &null || self.sc->types == &null {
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
            var unsafe *fa = cast<FixedArrayType>(c)
            if fa->is_incomplete || fa->extent_param != &null || fa->size_bits == 0 {
                return clang::QualType()
            }

            var el = self._twin_type(tx, fa->element, memo, depth + 1, unc)
            if el.isNull() {
                return el
            }

            return tx->twin_array(el, (fa->size_bits as u64))
        }

        var unsafe *d = cast<RecordType>(c)->decl
        if d == &null {
            return clang::QualType()
        }

        var unsafe *pat = NameLookup::representative(decl_pattern(d))
        if decl_is_imported(d) || (pat != &null && decl_is_imported(pat)) {
            return tx->twin_foreign(c)
        }

        var unsafe *en = dyn_cast<Declarations::EnumDecl>(pat)
        if en != &null {
            if !en->is_adt {
                return tx->twin_scalar(self.sc->builtin(enum_niche_kind(en)))
            }

            return self._twin_blob(tx, c)
        }

        return self._twin_record(tx, c, memo, depth, unc)
    }

    /// A non-POD blob of `c`'s size and alignment (an ADT, a `T?`).
    priv fn _twin_blob(self, tx: unsafe *TypeExport, c: unsafe *Type) -> clang::QualType {
        var s: u64 = 0
        var a: u64 = 0
        if !self.size_of(c, unsafe &s, unsafe &a) {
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
                         tx:    unsafe *TypeExport,
                         c:     unsafe *Type,
                         memo:  unsafe *TwinMemo,
                         depth: u32,
                         unc:   unsafe *bool) -> clang::QualType {
        for var i: usize = 0; i < memo->keys.size(); ++i {
            if memo->keys[i] == c {
                *unc = memo->unc[i] != 0
                return memo->qs[i]
            }
        }

        var unsafe *d   = cast<RecordType>(c)->decl
        var unsafe *pat = NameLookup::representative(decl_pattern(d))
        if pat == &null {
            return clang::QualType()
        }

        var inst = decl_is_instance(d) && pat != NameLookup::representative(d)
        if (!inst) && decl_generic_params(pat).size() > 0 {
            return clang::QualType()
        }

        var        args = self.tu.record_args(c)
        var unsafe *sd  = dyn_cast<Declarations::StructDecl>(pat)
        var unsafe *cd  = dyn_cast<Declarations::ClassDecl>(pat)
        var unsafe *ud  = dyn_cast<Declarations::UnionDecl>(pat)
        if sd != &null && (sd->adt_of != &null || sd->tuple_arity > 0 || sd->is_adt_payload) {
            return clang::QualType()
        }

        if sd == &null && cd == &null && ud == &null {
            return clang::QualType()
        }

        var        packed  = AttrFacts::is_packed(pat)
        var        any_unc = false
        var unsafe *rd     = tx->twin_begin(ud != &null)

        if cd != &null && cd->derives_list.size() > 0 {
            var bq   = llvm::SmallVector<clang::QualType, 2>()
            var virt = llvm::SmallVector<u8, 2>()
            for var i: usize = 0; i < cd->derives_list.size(); ++i {
                var unsafe *e = cd->derives_list.get(i)
                if e == &null || e->base == &null {
                    return clang::QualType()
                }

                var unsafe *bt = e->base
                if inst {
                    bt = self._type_at(pat, args, e->base)
                }

                var bunc = false
                var bqt = self._twin_type(tx, bt, memo, depth + 1, unsafe &bunc)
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

        var fields        = self._twin_fields_of(pat)
        var payload       = sd != &null && sd->is_adt_payload
        var first         = true
        var n:      usize = 0
        for var i: usize = 0; i < fields.size(); ++i {
            var unsafe *f = fields[i]
            if f == &null || f->is_static() {
                continue
            }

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
                var unsafe *t = f->type_
                if inst {
                    t = self._type_at(pat, args, f->type_)
                }

                ft    = self._twin_type(tx, t, memo, depth + 1, unsafe &fu)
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

            tx->twin_field(rd, ft, nsd, pub_ != 0, AttrFacts::align_of(f), n)
            n += 1
        }

        var sm = self._twin_user_special(pat)
        if sm < 0 {
            any_unc = true
        }

        if sm > 0 {
            tx->twin_user_dtor(rd)
        }

        var q = tx->twin_end(rd, packed, AttrFacts::align_of(pat))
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
                             tx:         unsafe *TypeExport,
                             pat:        unsafe *Decl,
                             const args: FrozenList<unsafe *Type>,
                             inst:       bool,
                             f:          unsafe *Declarations::FieldDecl,
                             memo:       unsafe *TwinMemo,
                             depth:      u32,
                             unc:        unsafe *bool) -> clang::QualType {
        *unc = false
        if f->type_ == &null || f->type_->canonical == &null {
            return clang::QualType()
        }

        var unsafe *uc = canon_unqual(f->type_->canonical)
        if uc == &null || !isa<RecordType>(uc) {
            return clang::QualType()
        }

        var unsafe *u = dyn_cast<Declarations::UnionDecl>(
            NameLookup::representative(cast<RecordType>(uc)->decl),
        )

        if u == &null {
            return clang::QualType()
        }

        var unsafe *rd       = tx->twin_begin(true)
        var        n:  usize = 0
        for var i: usize = 0; i < u->fields.size(); ++i {
            var unsafe *m = u->fields[i]
            if m == &null || m->is_static() {
                continue
            }

            var unsafe *t = m->type_
            if inst {
                t = self._type_at(pat, args, m->type_)
            }

            var mu = false
            var mt = self._twin_type(tx, t, memo, depth + 1, unsafe &mu)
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
    /// member, or a field _twin_zero_by_default names. Never in an ADT's
    /// payload struct.
    priv fn _twin_nsdmi(self,
                        f:        unsafe *Declarations::FieldDecl,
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

        return self._twin_zero_by_default(f)
    }

    /// InterfaceEmitter::_zero_by_default, the rule that writes `{}` on a
    /// field with no initializer: a number, a pointer, a plain enum, a
    /// union, a type parameter, an array of those; never a const field, a
    /// struct or class, an ADT or an imported type. Kept identical.
    priv fn _twin_zero_by_default(self, f: unsafe *Declarations::FieldDecl) -> bool {
        if f->is_const() || f->init != &null || f->type_ == &null {
            return false
        }

        var unsafe *c = if (f->type_->canonical != &null) => (f->type_->canonical) else => f->type_
        c = canon_unqual(c)
        while c != &null && isa<FixedArrayType>(c) {
            c = canon_unqual(cast<FixedArrayType>(c)->element)
        }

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
            } case TypeKind::GenericParamType {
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

        var unsafe *rd = cast<RecordType>(c)->decl
        if rd != &null && decl_is_instance(rd) {
            rd = decl_pattern(rd)
        }

        rd = NameLookup::representative(rd)
        if rd == &null {
            return false
        }

        if isa<Declarations::UnionDecl>(rd) {
            return true
        }

        if !isa<Declarations::EnumDecl>(rd) {
            return false
        }

        return !cast<Declarations::EnumDecl>(rd)->is_adt
    }

    /// The emitted field is public: 1, 0, or -1 when that is not certain
    /// here (a compiler-made field keeps whatever access it was made with). A struct's or union's fields always are, and a class's
    /// when it writes no constructor (Speller::cxx_vis, an aggregate);
    /// otherwise its Kairo visibility as InterfaceEmitter::_cxx_vis and
    /// _access spell it: `pub` and `internal` public, `priv` private, an
    /// unmarked variable private unless its default is protected, `prot`
    /// public in a module and protected outside one.
    priv fn _twin_public(self,
                         f:   unsafe *Declarations::FieldDecl,
                         pat: unsafe *Decl,
                         cd:  unsafe *Declarations::ClassDecl) -> i8 {
        if cd == &null {
            return 1
        }

        var has_ctor = false
        for var i: usize = 0; i < cd->methods.size(); ++i {
            var unsafe *m = cd->methods[i]
            if m != &null && self._twin_is_ctor(m, pat) {
                has_ctor = true
                break
            }
        }

        if !has_ctor {
            return 1
        }

        var unsafe *fdl = unsafe (f as unsafe *Decl)
        if fdl->is_implicit {
            return -1
        }

        var v = (visibility_decl(fdl)->visibility as u8)

        if v == VIS_PUB() || v == VIS_INTERNAL() {
            return 1
        }

        if v == VIS_PRIV() {
            return 0
        }

        if v == VIS_PROT() {
            return if (tu_module_dir(Speller::tu_of(fdl)).is_empty()) => (0) else => 1
        }

        if v == VIS_NONE() {
            return if (default_visibility_of(fdl) == VisibilityKind::Protected) => (1) else => 0
        }

        return -1
    }

    /// `m` is a constructor of `owner`: a method named after it.
    priv fn _twin_is_ctor(self,
                          m:     unsafe *Declarations::FunctionDecl,
                          owner: unsafe *Decl) -> bool {
        if m->is_operator || !m->is_method() {
            return false
        }

        return sema_dump_decl_name(self.sc->ctx, unsafe (m as unsafe *Decl)) == sema_dump_decl_name(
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
    priv fn _twin_user_special(self, pat: unsafe *Decl) -> i8 {
        var methods = create_empty_frozen_list<unsafe *Declarations::FunctionDecl>()
        var        form = Declarations::AssignForm::Implicit
        var unsafe *cd  = dyn_cast<Declarations::ClassDecl>(pat)
        var unsafe *sd  = dyn_cast<Declarations::StructDecl>(pat)
        var unsafe *ud  = dyn_cast<Declarations::UnionDecl>(pat)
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
            var unsafe *m = methods[i]
            if m == &null {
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
    priv fn _twin_own_virtual(self, d: unsafe *Decl) -> bool {
        var unsafe *cd = dyn_cast<Declarations::ClassDecl>(d)
        if cd == &null {
            return false
        }

        for var i: usize = 0; i < cd->methods.size(); ++i {
            var unsafe *m = cd->methods[i]
            if m == &null {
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

    priv fn _twin_fields_of(self, d: unsafe *Decl) -> FrozenList<unsafe *Declarations::FieldDecl> {
        if isa<Declarations::ClassDecl>(d) {
            return cast<Declarations::ClassDecl>(d)->fields
        }

        if isa<Declarations::StructDecl>(d) {
            return cast<Declarations::StructDecl>(d)->fields
        }

        if isa<Declarations::UnionDecl>(d) {
            return cast<Declarations::UnionDecl>(d)->fields
        }

        return create_empty_frozen_list<unsafe *Declarations::FieldDecl>()
    }

    /// Every generic ADT instance the registry holds gets the shape and size
    /// predicted for it (InstanceEntry::adt_shape / adt_size), which
    /// InterfaceEmitter pins with static_asserts. Run once, after the last
    /// lowering: an instance minted late (a `T?` NullableTypeLowering gives
    /// its record) is in the registry by then.
    pub fn sweep(self) {
        if self.sc->instances == &null {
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

        var all: [*InstanceEntry]
        self.sc->instances->collect_upto(cap, &all)
        for var i: usize = 0; i < all.size(); ++i {
            var        *e  = all[i]
            var unsafe *en = dyn_cast<Declarations::EnumDecl>(e->primary)
            if en == &null || !self.has_layout(en) || e->decl == &null {
                continue
            }

            var unsafe *t = self.sc->types->record(e->decl, unsafe &e->args) // an instance's type names its shell and its arguments.
            if t == &null || t->is_dependent() || t->is_instantiation_dependent() {
                continue
            }

            var shape = self.shape_at(t)
            if shape == AdtShape::Opaque {
                continue
            }

            e->adt_shape = if (shape == AdtShape::Niche) => (2) else => 1
            var sz: u64 = 0
            var al: u64 = 0
            if self.size_of(t, unsafe &sz, unsafe &al) {
                e->adt_size = sz
            }

            if en->adt_explicit_tags {
                self._sweep_type_ids(e, en, t, sz)
            }

            if en->adt_union_align > 0 {
                var po: u64 = 0
                if self.payload_offset(t, unsafe &po) {
                    e->payload_offset = po
                }
            }
        }
    }

    /// A type-id-tagged instance (the Panic lang item): its elements' ids
    /// and spelling keys, which InterfaceEmitter writes as `__kairo_tid`
    /// specializations: C++ reads the ids Sema computed, never hashes. And
    /// the register cliff (Compiler/Spec/Panic.md#layout): past 16 bytes the result is
    /// returned through memory, which only a remark tells the user, at the
    /// set's formation (InstanceEntry::formed_at), in that TU only.
    priv fn _sweep_type_ids(self,
                            e:    *InstanceEntry,
                            en:   unsafe *Declarations::EnumDecl,
                            t:    unsafe *Type,
                            size: u64) {
        var p = adt_pack_param(en)
        if p == usize::MAX {
            return
        }

        // Every TU's sweep visits every instance: the first fills the ids;
        // the remark is the forming TU's, whichever sweeps first.
        if e->type_ids.size() == 0 {
            var ps              = PanicSets(self.sc)
            var ids:   [u32]
            var keys:  [u64]
            var names: [string]
            for var i: usize = p; i < e->args.size(); ++i {
                var id = ps.type_id(e->args[i])
                if id == (0 as u32) {
                    return
                }

                ids.push(id)
                keys.push(ps.type_key(e->args[i]))
                names.push(self.tu.str(e->args[i]))
            }

            for var i: usize = 0; i < ids.size(); ++i {
                e->type_ids.push_back(ids[i])
                e->type_keys.push_back(keys[i])
                e->type_names.push_back(names[i].copy())
            }
        }

        if size <= 16 || e->formed_fid != self.sc->ctx->fid || !e->formed_at.is_valid() {
            return
        }

        // Not for a set first formed in a builtin library file
        // (`Panic<F256, ParseError>`, F256::try_from_str): whoever reads the
        // remark cannot change those types. A builtin generic met at a
        // program's own type forms its set at the program's call, and is
        // reported there.
        if self.sc->g != &null && self.sc->g->is_builtin_fid(e->formed_fid) {
            return
        }

        // The payload that pushed it over: the widest.
        var widest: unsafe *Type = &null
        var wsz:    u64          = 0
        for var i: usize = 0; i < e->args.size(); ++i {
            var        fs: u64 = 0
            var        fa: u64 = 0
            var unsafe *a      = e->args[i]
            if i == 0 && self.tu.is_void(a) {
                continue
            }

            if self.size_of(a, unsafe &fs, unsafe &fa) && fs > wsz {
                wsz    = fs
                widest = a
            }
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
    }

    /// # reads and tests

    /// The tag as stored, typed as the tag enum: `x.__kairo_tag`, or
    /// `x.__kairo_which()` where C++ picks the layout. Null when the layout
    /// has no tag.
    fn tag_read(self, at: SourceRange, x: *Expr, en: unsafe *Declarations::EnumDecl) -> *Expr? {
        var unsafe *tag = en->adt_tag_field
        if tag == &null {
            kairo::std::ice_fail(
                "EnumLayoutQuery: tag_read on an ADT with no layout; EnumLayoutLowering runs first",
            )
        }

        match self.shape_at(x->type_) {
            case AdtShape::Niche {
                return &null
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
    priv fn _tag_lvalue(self,
                        at: SourceRange,
                        x:  *Expr,
                        en: unsafe *Declarations::EnumDecl) -> *Expr {
        var unsafe *tag = en->adt_tag_field
        if en->adt_tag_member != &null {
            var unsafe *tm = en->adt_tag_member
            var        *t  = self.synth.field_of(at, x, tm, tm->type_)
            return self.synth.field_of(at, t, en->adt_prefix_tag, tag->type_)
        }

        return self.synth.field_of(at, x, tag, tag->type_)
    }

    /// The tag as a `u32`, which is what a switch dispatches on and a case
    /// label is written in (tag_case). Null when the layout has no tag: a
    /// match then tests each variant in turn (variant_test).
    pub fn tag_word(self, at: SourceRange, x: *Expr, en: unsafe *Declarations::EnumDecl) -> *Expr? {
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
                    t:     unsafe *Type,
                    en:    unsafe *Declarations::EnumDecl,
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
                        en:    unsafe *Declarations::EnumDecl,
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

        var        p   = adt_niche_payload_variant(en)
        var unsafe *pv = en->variants[p as usize]
        var unsafe *f  = pv->payload[0]
        var unsafe *ft = self._niche_field_type(self.tu.as_value(x->type_), en)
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
                   en:    unsafe *Declarations::EnumDecl,
                   index: u32) -> *Expr {
        if !self.has_payload(en, index) {
            kairo::std::ice_fail(
                "EnumLayoutQuery: payload_ref of a variant with no payload",
            )
        }

        var unsafe *m = adt_variant_at(en, index as usize)->adt_member
        var        *r = self.synth.field_of(at, x, m, m->type_)
        // Element k's payload is the member's k-th (EmitIR spells the getter).
        var k = adt_expansion_at(en, index as usize)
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
                     en:    unsafe *Declarations::EnumDecl,
                     index: u32,
                     field: unsafe *Declarations::FieldDecl,
                     ty:    unsafe *Type) -> *Expr {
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
                        en:  unsafe *Declarations::EnumDecl,
                        tok: Token) -> *Expr {
        var *l? = self.tag_read(a->range, a, en)
        var *r? = self.tag_read(b->range, b, en)
        if l == &null {
            l = self._which(a->range, a, en)
        }

        if r == &null {
            r = self._which(b->range, b, en)
        }

        var *cmp = BinaryOperatorExpr::create(self.sc->ctx, at, l, r, tok)

        return cmp
    }

    /// `x.__kairo_which()`, typed as the tag enum.
    priv fn _which(self, at: SourceRange, x: *Expr, en: unsafe *Declarations::EnumDecl) -> *Expr {
        if en->adt_which == &null {
            kairo::std::ice_fail(
                "EnumLayoutQuery: no __kairo_which() on an ADT whose layout needs it; EnumLayoutLowering mints it",
            )
        }

        var args = ListBuilder<*Expr>(self.sc->ctx)
        return self.synth.member_call(
            at,
            x,
            unsafe (en->adt_which as unsafe *Decl),
            &args,
            en->adt_tag_field->type_,
        )
    }

    /// The lvalue `e` of type `ft` holds its niche pattern `i` (or, `neg`, does not). Each row is the C++ trait's `test` for the same type
    /// (InterfaceEmitter), written out so a reader of the C++ sees the
    /// compare: null for a pointer, `N + i` for a plain enum or a tagged
    /// ADT's tag, and a niche-filled ADT's own field at its pattern past
    /// the ones its dataless variants use.
    priv fn _pattern_test(self,
                          at:  SourceRange,
                          e:   *Expr,
                          ft:  unsafe *Type,
                          i:   u64,
                          neg: bool) -> *Expr {
        var        cmp_op = if (neg) => (TokenKind::OpExclaimEqual) else => TokenKind::OpEqualEqual
        var unsafe *c     = canon_unqual(ft->canonical)
        if isa<NullableType>(c) {
            return self._pattern_test(
                at,
                e,
                cast<NullableType>(c)->lowered,
                i,
                neg,
            )
        }

        if isa<PointerType>(c) || isa<FunctionPointerType>(c) {
            var *nul = NullLiteralExpr::create(self.sc->ctx, at, true)
            nul->type_          = ft
            nul->value_category = Expr::ValueCategory::RValue
            return self._bin(at, e, nul, cmp_op)
        }

        var unsafe *en = dyn_cast<Declarations::EnumDecl>(
            self.tu.pattern_of(cast<RecordType>(c)->decl),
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

        var        p   = adt_niche_payload_variant(en)
        var unsafe *f  = en->variants[p as usize]->payload[0]
        var unsafe *it = self._niche_field_type(c, en)
        return self._pattern_test(
            at,
            self.field_ref(at, e, en, p, f, it),
            it,
            adt_niche_dataless(en) + i,
            neg,
        )
    }

    /// # the Panic lang item (Compiler/Spec/Panic.md#layout; PanicLowering)

    /// The Panic lang item a result type `t` is an instance of, or null.
    pub fn panic_adt(self, t: unsafe *Type) -> unsafe *Declarations::EnumDecl {
        var unsafe *en = self.adt_of(t)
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
    fn panic_elem_index(self, t: unsafe *Type, e: unsafe *Type) -> u32 {
        var unsafe *en = self.panic_adt(t)
        if en == &null {
            kairo::std::ice_fail(
                "EnumLayoutQuery: panic_elem_index on a type that is no panic result",
            )
        }

        var        p     = adt_pack_param(en)
        var        args  = self.tu.record_args(self.tu.as_value(t))
        var unsafe *want = canon_unqual(e)
        var        pos   = adt_variant_pos(en, adt_pack_variant(en))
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
        var unsafe *en = self.panic_adt(x->type_)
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
    pub fn panic_holds(self, at: SourceRange, x: *Expr, e: unsafe *Type) -> *Expr? {
        var unsafe *en = self.panic_adt(x->type_)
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
    priv fn _panic_dependent(self, t: unsafe *Type) -> bool {
        var args = self.tu.record_args(self.tu.as_value(t))
        for var i: usize = 1; i < args.size(); ++i {
            var unsafe *a = args[i]
            if a != &null && (a->is_dependent() || a->is_instantiation_dependent()) {
                return true
            }
        }

        return false
    }

    priv fn _panic_op(self,
                      at: SourceRange,
                      k:  PanicOp,
                      x:  *Expr,
                      e:  unsafe *Type,
                      ty: unsafe *Type,
                      vc: Expr::ValueCategory) -> *Expr {
        var *n = PanicOpExpr::create(self.sc->ctx, at, k, x, &null)
        n->elem           = canon_unqual(e)
        n->type_          = ty
        n->value_category = vc
        return n
    }

    /// The Ok value of `x`, an lvalue of `ty` (the result's T).
    pub fn panic_value_ref(self, at: SourceRange, x: *Expr, ty: unsafe *Type) -> *Expr {
        var unsafe *en = self.panic_adt(x->type_)
        if en == &null {
            kairo::std::ice_fail(
                "EnumLayoutQuery: panic_value_ref on a value that is no panic result",
            )
        }

        var unsafe *ok = self._panic_ok(en)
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
    pub fn panic_error_ref(self, at: SourceRange, x: *Expr, e: unsafe *Type) -> *Expr {
        var unsafe *en = self.panic_adt(x->type_)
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

        var unsafe *pv = adt_pack_variant(en)
        return self.field_ref(
            at,
            x,
            en,
            self.panic_elem_index(x->type_, e),
            pv->payload[0],
            e,
        )
    }

    /// The site word of `x` (§1.4), an lvalue `u32`.
    fn panic_site_ref(self, at: SourceRange, x: *Expr) -> *Expr {
        var unsafe *en = self.panic_adt(x->type_)
        if en == &null || en->adt_site_field == &null {
            kairo::std::ice_fail(
                "EnumLayoutQuery: panic_site_ref on a value with no site slot",
            )
        }

        var unsafe *sf = en->adt_site_field
        return self.synth.field_of(at, x, sf, sf->type_)
    }

    /// `Ok { value: v }` as the panic result `t`; `v` null for a `void`
    /// T, whose unit payload is built empty (§1.6).
    pub fn panic_ok(self, at: SourceRange, t: unsafe *Type, v: *Expr?) -> *Expr {
        var unsafe *en = self.panic_adt(t)
        if en == &null {
            kairo::std::ice_fail(
                "EnumLayoutQuery: panic_ok of a type that is no panic result",
            )
        }

        var unsafe *ok = self._panic_ok(en)
        var *n = VariantInitExpr::create(
            self.sc->ctx,
            at,
            unsafe (en as unsafe *Decl),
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
    pub fn panic_err(self,
                     at:   SourceRange,
                     t:    unsafe *Type,
                     e:    unsafe *Type,
                     site: u32,
                     v:    *Expr) -> *Expr {
        var unsafe *en = self.panic_adt(t)
        if en == &null {
            kairo::std::ice_fail(
                "EnumLayoutQuery: panic_err of a type that is no panic result",
            )
        }

        var unsafe *pv = adt_pack_variant(en)
        var        pos = adt_variant_pos(en, pv)
        var        idx = self.panic_elem_index(t, e)
        var *n = VariantInitExpr::create(self.sc->ctx, at, en, pos as u32)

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
    priv fn _panic_ok(self,
                      en: unsafe *Declarations::EnumDecl) -> unsafe *Declarations::EnumVariantDecl {
        for var i: usize = 0; i < en->variants.size(); ++i {
            var unsafe *v = en->variants[i]
            if v != &null && !v->is_pack_expansion {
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
    fn transform_enum_decl(self, n: unsafe *Declarations::EnumDecl) -> [unsafe *Decl] {
        var out = ASTWriter<EnumLayoutLowering>::transform_enum_decl(self, n)
        if self._wants_layout(n) {
            self._build(n)
        }

        return out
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

        var unsafe *en = dyn_cast<Declarations::EnumDecl>(n->en)
        if en == &null || !en->is_adt || (n->variant as usize) >= en->variants.size() {
            return out
        }

        if self._wants_layout(en) {
            self._build(en)
        }

        var unsafe *v = en->variants[n->variant as usize]
        if v == &null || v->adt_ctor != Declarations::AdtCtorForm::Both || n->type_ == &null {
            return out
        }

        if n->type_->is_dependent() || n->type_->is_instantiation_dependent() {
            return out
        }

        var q    = EnumLayoutQuery(self.sc)
        var args = self.tu.record_args(n->type_)
        for var i: usize = 0; i < v->payload.size(); ++i {
            var unsafe *ft = q.field_type_at(en, args, v->payload[i]->type_)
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
            var        *fe = n->fields[i]
            var unsafe *ft = q.field_type_at(en, args, v->payload[i]->type_)
            if fe == &null || fe->type_ == &null || ft == &null {
                continue
            }

            var unsafe *fu = canon_unqual(ft)
            var unsafe *au = canon_unqual(fe->type_)
            if !isa<BuiltinType>(fu) || !isa<BuiltinType>(au) {
                continue
            }

            if fu != au || self._literal_retyped(fe, cast<BuiltinType>(au)->builtin) {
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

        var unsafe *cd = NameLookup::representative(callee->resolved_decl)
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

    priv fn _is_lang(self, d: unsafe *Decl, k: WellKnownType) -> bool {
        var unsafe *ld = self.sc->well_known->get(k)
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
                ) + "' needs a type every TU spells the same way; this one depends on a generic parameter or has no C++ type",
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
    priv fn _kairo_trait_kind(self, d: unsafe *Decl) -> WellKnownType {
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

    /// A Kairo-only type query -> a literal. Only Sema knows the answer (C++
    /// spells a safe and an unsafe pointer, a class, a struct and an ADT
    /// alike), so a T that depends on a generic parameter has none here: the
    /// call is answered before any instantiation, as NicheOf's is.
    priv fn _kairo_trait(self, n: *CallExpr, k: WellKnownType) -> *Expr {
        var *ie?              = n->instance
        var t:   unsafe *Type = &null
        if ie != &null && ie->args.size() == 1 {
            t = ie->args[0]
        }

        if t != &null && t->canonical != &null {
            t = t->canonical
        }

        if t == &null || t->is_dependent() || t->is_instantiation_dependent() {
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
            var unsafe *u  = canon_unqual(t)
            var unsafe *rd = self.tu.record_decl(u)
            if k == WellKnownType::IsSafePointer {
                v = isa<PointerType>(u) && !self.tu.is_unsafe_ptr(u)
            }

            if k == WellKnownType::IsUnsafePointer {
                v = self.tu.is_unsafe_ptr(u)
            }

            if k == WellKnownType::IsNullable {
                v = isa<NullableType>(u)
            }

            if k == WellKnownType::IsTuple {
                v = arity > 0
            }

            if rd != &null {
                var unsafe *pd = self.tu.pattern_of(
                    NameLookup::representative(rd),
                )

                if k == WellKnownType::IsAdtEnum {
                    v = isa<Declarations::EnumDecl>(pd) && cast<Declarations::EnumDecl>(pd)->is_adt
                }

                if k == WellKnownType::IsClass {
                    v = isa<Declarations::ClassDecl>(pd)
                }

                if k == WellKnownType::IsStruct {
                    v = isa<Declarations::StructDecl>(pd) && arity == 0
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
    priv fn _wants_layout(self, en: unsafe *Declarations::EnumDecl) -> bool {
        if !en->is_adt || en->is_poisoned() {
            return false
        }

        var unsafe *d = unsafe (en as unsafe *Decl)
        if decl_is_instance(d) {
            return false
        }

        if NameLookup::representative(d) != d {
            return false
        }

        if en->adt_layout != &null {
            return false
        }

        for var i: usize = 0; i < en->variants.size(); ++i {
            var unsafe *v = en->variants[i]
            if v == &null || v->is_poisoned() {
                return false
            }

            for var j: usize = 0; j < v->payload.size(); ++j {
                var unsafe *f = v->payload[j]
                if f == &null || f->is_poisoned() {
                    return false
                }

                if f->type_ == &null || f->type_->canonical == &null {
                    return false
                }
            }
        }

        return true
    }

    /// # the record

    priv fn _build(self, en: unsafe *Declarations::EnumDecl) {
        var at      = en->name.range
        var *edc    = unsafe (en as *Declarations::EnumDecl)
        var generic = en->generic_params.size() > 0

        // The enum's own name and generic parameters: to C++ this record IS
        // the enum, so anything that asks it for either gets the enum's.
        var unsafe *lay = Declarations::StructDecl::create(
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
        var *ldc = unsafe (lay as *Declarations::StructDecl)

        var        knobs = self._knobs(en)
        var unsafe *tag  = self._tag_enum(en, at, edc, &knobs)
        ldc->add_decl(unsafe (tag as unsafe *Decl))

        // The layout's shape, decided before anything is minted: a
        // niche-filled ADT has no tag at all, a prefix-tagged one keeps it
        // inside each payload (file header).
        var shaped = !knobs.any() && self._niche_shaped(en)
        var niche  = false
        if shaped && !generic {
            var unsafe *npv = en->variants[adt_niche_payload_variant(en) as usize]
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
            var unsafe *gpv = en->variants[adt_niche_payload_variant(en) as usize]
            var unsafe *gft = gpv->payload[0]->type_
            if gft != &null
                && gft->canonical != &null
                && (!gft->canonical->is_dependent())
                && !gft->canonical->is_instantiation_dependent() {
                self._prebuild(gft)
                if EnumLayoutQuery(self.sc).niche_verdict(en, gft) == LifecycleTri::No {
                    shaped = false
                }
            }
        }

        var prefix = !generic && !niche && !knobs.any() && self._prefix_ok(en)
        var unsafe *ttype = self._type_of(tag)

        // A struct and a union member for each variant that has a payload.
        var members = self.list_builder<unsafe *Declarations::FieldDecl>()
        var mvec: [unsafe *Declarations::FieldDecl]
        for var i: usize = 0; i < en->variants.size(); ++i {
            var unsafe *v = en->variants[i]
            if v->payload.is_empty() {
                continue
            }

            var vn = self.tu.decl_name(unsafe (v as unsafe *Decl))
            var unsafe *ps = self._payload_struct(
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
            var unsafe *m = Declarations::FieldDecl::create(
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
            v->adt_ctor = if (v->is_pack_expansion
                              || knobs.void_payload) => (Declarations::AdtCtorForm::Lambda)
                          else => self._ctor_form(v, generic)
        }

        var fields = self.list_builder<unsafe *Declarations::FieldDecl>()
        var unsafe *tf = Declarations::FieldDecl::create(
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
            var unsafe *sf = Declarations::FieldDecl::create(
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
            var unsafe *po = Declarations::FieldDecl::create(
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
        var unsafe *un = Declarations::UnionDecl::create(
            self.ctx,
            at,
            Token(),
            edc,
        )

        un->mark_definition()
        self._place(un, edc, VisibilityKind::Public, at)
        un->is_anonymous = true
        un->methods = create_empty_frozen_list<unsafe *Declarations::FunctionDecl>()
        un->generic_params = create_empty_frozen_list<unsafe *Declarations::GenericParamDecl>()
        un->spec_args = create_empty_frozen_list<unsafe *Type>()
        if prefix {
            // The tag-only member, first: reading the tag through it is the
            // common-initial-sequence read every payload struct allows.
            var unsafe *ts = Declarations::StructDecl::create(
                self.ctx,
                at,
                self.synth.ident(at, LowerTargets::adt_tag_only_type()),
                edc,
            )

            ts->mark_definition()
            self._place(ts, edc, VisibilityKind::Public, at)
            self._no_members(ts)
            ts->is_adt_payload = true
            var tsl = self.list_builder<unsafe *Declarations::FieldDecl>()
            var unsafe *pt = Declarations::FieldDecl::create(
                self.ctx,
                at,
                self.synth.ident(at, LowerTargets::adt_tag_field()),
                Declarations::StorageClass::Var,
                ttype,
                0,
            )

            self._place(
                pt,
                unsafe (ts as *Declarations::StructDecl),
                VisibilityKind::Public,
                at,
            )

            tsl.push(pt)
            tsl.freeze_into(&ts->fields)
            ldc->add_decl(ts)
            var unsafe *tm = Declarations::FieldDecl::create(
                self.ctx,
                at,
                self.synth.ident(at, LowerTargets::adt_tag_member()),
                Declarations::StorageClass::Var,
                self._type_of(ts),
                0,
            )

            self._place(tm, edc, VisibilityKind::Public, at)
            var all = self.list_builder<unsafe *Declarations::FieldDecl>()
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

        var unsafe *uf = Declarations::FieldDecl::create(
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

        var methods = self.list_builder<unsafe *Declarations::FunctionDecl>()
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
        if generic || en->adt_niche {
            var unsafe *w = self._role(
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
    }

    /// `enum class __kairo_Tag : u8 { V0, V1, ... }`: every variant, payload
    /// or not, by its own name and in order. No discriminants, so each value
    /// is the variant's position and InterfaceEmitter writes the names bare.
    /// The narrowest word that holds them (_tag_kind): the tag sits before
    /// the union, so every byte past it is padding a small payload pays.
    priv fn _tag_enum(self,
                      en:    unsafe *Declarations::EnumDecl,
                      at:    SourceRange,
                      edc:   *DeclContext,
                      knobs: *AdtLayoutKnobs) -> unsafe *Declarations::EnumDecl {
        var unsafe *tag = Declarations::EnumDecl::create(
            self.ctx,
            at,
            self.synth.ident(at, LowerTargets::adt_tag_type()),
            edc,
        )

        self._place(tag, edc, VisibilityKind::Public, at)
        tag->underlying = self.sc->builtin(
            if (knobs->tag_kind_set) => (knobs->tag_kind) else => self._tag_kind(en),
        )

        tag->generic_params = create_empty_frozen_list<unsafe *Declarations::GenericParamDecl>()
        tag->spec_args = create_empty_frozen_list<unsafe *Type>()
        var *tdc = unsafe (tag as *Declarations::EnumDecl)
        var vs   = self.list_builder<unsafe *Declarations::EnumVariantDecl>()
        // The tag enum is nested in the record, which C++ writes inside
        // `template <class T>`: an enumerator named like a type parameter
        // shadows it, which is ill-formed. Such a one gets `_`
        // appended, repeated while the name is still a parameter's or a
        // variant's; the tag is positional (InterfaceEmitter::_tag_leaf
        // reads the enumerator by position), so the Kairo variant keeps its
        // name and nothing else sees the change.
        var taken: [string]
        for var i: usize = 0; i < en->generic_params.size(); ++i {
            taken.push(
                self.tu.decl_name(
                    unsafe (en->generic_params[i] as unsafe *Decl),
                ),
            )
        }

        var nparams = taken.size()
        for var i: usize = 0; i < en->variants.size(); ++i {
            taken.push(
                self.tu.decl_name(unsafe (en->variants[i] as unsafe *Decl)),
            )
        }

        for var i: usize = 0; i < en->variants.size(); ++i {
            var unsafe *v    = en->variants[i]
            var        nm    = v->name
            var        vn    = self.tu.decl_name(unsafe (v as unsafe *Decl))
            var        clash = false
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

            var unsafe *tv = Declarations::EnumVariantDecl::create(
                self.ctx,
                v->range,
                nm,
                i as u32,
            )

            self._place(tv, tdc, VisibilityKind::Public, v->name.range)
            tv->payload = create_empty_frozen_list<unsafe *Declarations::FieldDecl>()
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
    priv fn _knobs(self, en: unsafe *Declarations::EnumDecl) -> AdtLayoutKnobs {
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
    priv fn _prefix_ok(self, en: unsafe *Declarations::EnumDecl) -> bool {
        for var i: usize = 0; i < en->variants.size(); ++i {
            var unsafe *v = en->variants[i]
            for var j: usize = 0; j < v->payload.size(); ++j {
                var unsafe *t = v->payload[j]->type_
                if t == &null || t->canonical == &null {
                    return false
                }

                var unsafe *c = canon_unqual(t->canonical)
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
                    var unsafe *pe = dyn_cast<Declarations::EnumDecl>(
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
    priv fn _niche_shaped(self, en: unsafe *Declarations::EnumDecl) -> bool {
        var payloads: usize = 0
        var dataless: usize = 0
        for var i: usize = 0; i < en->variants.size(); ++i {
            var unsafe *v = en->variants[i]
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
            var unsafe *gp = en->generic_params[i]
            if gp == &null || gp->is_pack {
                return false
            }
        }

        return true
    }

    /// Build the layout of every ADT `t` holds by value first, so a
    /// non-generic enum's verdict reads its field's real shape whatever
    /// order the walk meets the declarations in. By-value ADT cycles are
    /// TypeCycleCheck's to reject, so this terminates.
    priv fn _prebuild(self, t: unsafe *Type) {
        if t == &null || t->canonical == &null {
            return
        }

        var unsafe *c = canon_unqual(t->canonical)
        if c == &null {
            return
        }

        if isa<NullableType>(c) {
            var unsafe *nd = self.sc->nullable_enum()
            if nd != &null && self._wants_layout(nd) {
                self._build(nd)
            }

            self._prebuild(cast<NullableType>(c)->inner)
            return
        }

        if !isa<RecordType>(c) {
            return
        }

        var unsafe *r = cast<RecordType>(c)
        var unsafe *en = dyn_cast<Declarations::EnumDecl>(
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
    priv fn _tag_kind(self, en: unsafe *Declarations::EnumDecl) -> BuiltinKind {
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
                       v:       unsafe *Declarations::EnumVariantDecl,
                       generic: bool) -> Declarations::AdtCtorForm {
        for var j: usize = 0; j < v->payload.size(); ++j {
            var unsafe *t = v->payload[j]->type_
            if t == &null
                || t->canonical == &null
                || isa<FixedArrayType>(canon_unqual(t->canonical)) {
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
    priv fn _moves(self, t: unsafe *Type) -> bool {
        if t == &null || t->canonical == &null {
            return false
        }

        if isa<FixedArrayType>(canon_unqual(t->canonical)) {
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

    /// `struct __kairo_<V>_t` over the variant's own payload FieldDecls (file
    /// header). is_adt_payload is what gives it its placement operator new.
    /// A prefix-tagged ADT's (`prefix_tag`, the tag enum's type) starts
    /// with a tag of its own: the common initial sequence the union's
    /// tag-only member reads.
    priv fn _payload_struct(self,
                            v:          unsafe *Declarations::EnumVariantDecl,
                            const vn:   string,
                            edc:        *DeclContext,
                            prefix_tag: unsafe *Type) -> unsafe *Declarations::StructDecl {
        var unsafe *ps = Declarations::StructDecl::create(
            self.ctx,
            v->range,
            self.synth.ident(v->name.range, LowerTargets::adt_payload_type(vn)),
            edc,
        )

        ps->mark_definition()
        self._place(ps, edc, VisibilityKind::Public, v->name.range)
        self._no_members(ps)
        ps->is_adt_payload = true
        var *pdc = unsafe (ps as *Declarations::StructDecl)
        var fs   = self.list_builder<unsafe *Declarations::FieldDecl>()
        if prefix_tag != &null {
            var unsafe *pt = Declarations::FieldDecl::create(
                self.ctx,
                v->name.range,
                self.synth.ident(v->name.range, LowerTargets::adt_tag_field()),
                Declarations::StorageClass::Var,
                prefix_tag,
                0,
            )

            self._place(
                pt,
                unsafe (ps as *Declarations::StructDecl),
                VisibilityKind::Public,
                v->name.range,
            )

            fs.push(pt)
        }

        for var j: usize = 0; j < v->payload.size(); ++j {
            var unsafe *f = v->payload[j]
            fs.push(f)
            // A variant is not a DeclContext, so the parser leaves its
            // payload fields with no scope at all. To C++ they are members
            // of this struct, and that is where a spelling of one
            // (Speller::leaf reads the name in its scope's TU) and a use of
            // one (EmitPlan::_member_owner) must find it. This is the only
            // writer: a scope already here means a second one exists, and
            // whichever ran last would silently decide where the field lives.
            var unsafe *fd = unsafe (f as unsafe *Decl)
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
                  fields:     *ListBuilder<unsafe *Declarations::FieldDecl>) {
        var unsafe *f = Declarations::FieldDecl::create(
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
    priv fn _is_nullable(self, en: unsafe *Declarations::EnumDecl) -> bool {
        var unsafe *nd = self.sc->nullable_enum()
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
                              methods: *ListBuilder<unsafe *Declarations::FunctionDecl>,
                              en:      unsafe *Declarations::EnumDecl) {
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

        var unsafe *from = self._role(
            en,
            en->name,
            Declarations::AdtRole::NullFrom,
            Declarations::AdtForm::Body,
            0,
            VisibilityKind::Public,
        )

        var unsafe *nt = self.sc->well_known->get(WellKnownType::NullT)
        if nt == &null {
            kairo::std::ice_fail(
                "EnumLayoutLowering: the Null lang item without null_t; Lib/builtin declares both",
            )
        }

        var ps = self.list_builder<unsafe *Declarations::ParamDecl>()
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
                    methods: *ListBuilder<unsafe *Declarations::FunctionDecl>,
                    en:      unsafe *Declarations::EnumDecl) {
        var unsafe *f = lifecycle_of(self.sc)->facts_of(en)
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
                   methods: *ListBuilder<unsafe *Declarations::FunctionDecl>,
                   en:      unsafe *Declarations::EnumDecl,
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
                  en:      unsafe *Declarations::EnumDecl,
                  name:    Token,
                  role:    Declarations::AdtRole,
                  form:    Declarations::AdtForm,
                  variant: u32,
                  vis:     VisibilityKind) -> unsafe *Declarations::FunctionDecl {
        var *edc = unsafe (en as *Declarations::EnumDecl)
        var unsafe *f = Declarations::FunctionDecl::create(
            self.ctx,
            name.range,
            name,
            edc,
        )

        self._place(f, edc, vis, name.range)
        f->params = create_empty_frozen_list<unsafe *Declarations::ParamDecl>()
        f->op_token = create_empty_frozen_list<Token>()
        f->generic_params = create_empty_frozen_list<unsafe *Declarations::GenericParamDecl>()
        f->spec_args       = create_empty_frozen_list<unsafe *Type>()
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
                    methods: *ListBuilder<unsafe *Declarations::FunctionDecl>,
                    f:       unsafe *Declarations::FunctionDecl) {
        ldc->add_decl(unsafe (f as unsafe *Decl))
        methods->push(f)
    }

    /// # minting

    /// Every minted decl belongs to the enum, so it is spelled and planned as
    /// a member of it (a tag enum's variants belong to the tag enum). None
    /// joins a symbol table: nothing finds them by name.
    priv fn _place(self, d: unsafe *Decl, dc: *DeclContext, vis: VisibilityKind, at: SourceRange) {
        d->semantic_dc = dc
        d->lexical_dc  = dc
        d->set_visibility(vis, at)
    }

    priv fn _no_members(self, s: unsafe *Declarations::StructDecl) {
        s->fields = create_empty_frozen_list<unsafe *Declarations::FieldDecl>()
        s->methods = create_empty_frozen_list<unsafe *Declarations::FunctionDecl>()
        s->implements = create_empty_frozen_list<Declarations::InheritEdge>()
        s->generic_params = create_empty_frozen_list<unsafe *Declarations::GenericParamDecl>()
        s->spec_args = create_empty_frozen_list<unsafe *Type>()
    }

    priv fn _type_of(self, d: unsafe *Decl) -> unsafe *Type {
        return self.sc->types->record(d, &null)
    }
}
