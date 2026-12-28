/// --- The Kairo Project --------------- Sema/Type/OverloadResolution.k --- ///
///
/// Pick one function from a candidate set for a call, given the
/// argument types. A component; ExprTyper calls it, nothing else.
///
///   \detail
///     Viability: arity after defaults and packs, every positional and named
///     argument lands on exactly one parameter, and every landed argument
///     reaches its parameter at rank Exact or Converted. A generic candidate
///     is viable when deduction succeeds and binds every non-pack parameter.
///     An imported C `...` function takes any number of trailing positional
///     arguments, each at rank Converted with no parameter to check against.
///
///     Ranking (lattice §7): a candidate's rank is the WORST of its argument
///     ranks. Two ranks, no ordering inside rank 2. Among the best-ranked,
///     one at least as good on every argument and better on one beats the
///     other (_args_better); between two imported functions "good" is the
///     rank C++ gives the conversion (CxxRank), so i16 prefers `int` to
///     `long`. Then the tiebreaks, in C++'s order; only `integer` orders
///     conversions, and only where Kairo's width mapping hid one:
///
///       reference kind  on an argument where both bound a C++ reference at
///                       Exact, an rvalue prefers `T&&` to `const T&` and a
///                       non-const lvalue prefers `T&` to `const T&`
///                       (_ref_better). Needs the argument's VALUE CATEGORY,
///                       which ExprTyper assigns and ArgInfo carries.
///       integer         on an argument where both bound a typed integer at
///                       Exact, the C type the target spells that width
///                       with beats a same-width alias: i32 prefers `int` to
///                       LLP64's `long` (_int_better). C maps by width, so
///                       both are Exact here; to C++ one is a conversion.
///       float literal   on an argument that is an untyped float literal
///                       bound at Exact to a non-dependent float, f64 beats
///                       every other float (_flit_better): the literal is
///                       C++'s double, identity to `double` and a floating
///                       conversion to `float`, so `std::sqrt(16.0)` is the
///                       double overload, as in C++. A lone f32
///                       parameter still takes the literal (§5).
///       generic         a non-generic candidate beats a generic one,
///                       otherwise `fn f(i32)` next to `fn <T> f(T)` is
///                       ambiguous on every call.
///       specialization  among generic ones still tied, the one more
///                       specialized than every other ([temp.func.order],
///                       _partial_order): libc++ declares `==` on its
///                       iterators as `(W<I>, W<I>)` beside `(W<I1>, W<I2>)`,
///                       and every call matches both exactly.
///
///     Everything else that ties is ambiguous and errors, even when one
///     conversion looks "narrower".
///
///     Before any of it, hiding (_hide): a base's method that a derived
///     class's method of the same parameters and `self` constness overrides
///     or hides is no candidate. Member lookup merges the two sets, which is
///     C++'s lookup under the `using Base::m;` the emitted class carries,
///     and that is C++'s rule there ([namespace.udecl]/14).
///
///     Untyped literals rank Exact against any parameter they fit (§5: the
///     literal TAKES the type, it is not converted). After selection the
///     typer types the literal with the parameter type, so the literal's own
///     fit diagnostic still fires at the literal.
///
///     Diagnostics owned here: no viable candidate, ambiguous call, a name
///     that is not callable. The candidate notes are capped so a 40-overload
///     set does not print 40 lines.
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
ffi "c++" import "vector"

import AST::Context::ASTContext::ASTContext
import AST::Context::DeclContext::DeclContextKind
import AST::Context::InstantiationRegistry::InstanceEntry
import AST::Context::SymbolTable::DeclName
import AST::DeclFacts::{
    argument_value_type,
    decl_extension_of,
    decl_generic_params,
    decl_is_ctor,
    decl_is_imported,
    decl_name,
    decl_spec_kind,
    forwarding_param,
    never_raw_fn,
    pack_pattern,
    param_is_type_pack,
    param_type_pack_param,
    returns_forwarded,
}
import AST::ExprFacts::{
    array_length_kinds_differ,
    given_value,
    needs_parens_before_postfix,
    runtime_array_of,
    strip_parens,
    value_arms_of,
}
import AST::LangItems::{
    LangAttrs,
    LowerTargets,
    WellKnownType,
}
import AST::Node::Base::{
    Decl,
    Expr,
    Type,
}
import AST::Node::CanonicalNodes::{
    AssocType,
    BuiltinKind,
    LaneQueryType,
    QUAL_CONST,
    QUAL_VOLATILE,
    RecordType,
    builtin_info,
    canon_has_atomic,
    canon_has_const,
    canon_quals,
    canon_unqual,
    quals_fit,
    self_quals,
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
    CxxDefaultKind,
    EnumDecl,
    FnBodyKind,
    FunctionDecl,
    GenericParamDecl,
    InheritEdge,
    InterfaceDecl,
    ParamDecl,
    SpecKind,
    TransferKind,
    VariableDecl,
}
import AST::Node::Expressions::{
    BinaryOperatorExpr,
    CallExpr,
    ClosureExpr,
    ConstraintExpr,
    PanicOpExpr,
    PlaceCtx,
    RangeExpr,
    StmtExpr,
    SubscriptExpr,
    UnaryOperatorExpr,
}
import AST::Node::PrimaryExpressions::{
    FloatingLiteralExpr,
    IntegerLiteralExpr,
    NamedIdentExpr,
    NullLiteralExpr,
}
import AST::Node::Types::{
    CXXLValueRefType,
    CXXRValueRefType,
    FixedArrayType,
    FunctionPointerType,
    GenericParamType,
    NullableType,
    OpaqueFFIType,
    PointerType,
    TypeExpr,
}
import AST::OperatorFacts::OperatorFacts
import AST::ParamMode::ParamMode
import Diagnostic::Code::DiagCode
import Diagnostic::DiagBuilder::DiagBuilder
import Diagnostic::NoteText::declared_here
import Diagnostic::Registry::DiagID
import Location::SourceLocation::SourceLocation
import Location::SourceRange::SourceRange
import Native::ClangEnableIf::EnableIfState
import Sema::Check::Conformance::{
    ClauseFalse,
    ConformanceChecking,
}
import Sema::Check::ValueSlot::ValueSlot
import Sema::Foreign::ForeignInstantiate::ForeignInstantiate
import Sema::Lower::LowerSynth::LowerSynth
import Sema::Resolve::AccessCheck::AccessCheck
import Sema::Resolve::GenericArgs::GenericArgs
import Sema::Resolve::NameLookup::NameLookup
import Sema::SemaContext::SemaContext
import Sema::Type::ArgumentDeduction::Deduction
import Sema::Type::BinderBorrow::{
    borrowed_binder_of,
    note_borrowed_binder,
}
import Sema::Type::Conversion::{
    Conversion,
    ImplicitRank,
    RefRel,
    float_suffix_kind,
    int_of_width,
    literal_fits_float,
    literal_fits_int,
    suffix_width,
    untyped_float_kind,
    untyped_int_kind,
}
import Sema::Type::LaneRules::{
    as_lane,
    lane_elem_of,
}
import Sema::Type::Substitution::Substitution
import Sema::Type::TypeUtil::TypeUtil
import Support::NullAddr::is_null_addr
import Support::NullAddr::unset_ptr
import Support::Tuning::DERIVES_WALK_DEPTH_MAX
import Token::TokenKind::TokenKind
import std

/// An argument that is an untyped literal carries its shape so the
/// resolver can rank it without a type.
pub enum LitKind derives u8 {
    None = 0,
    Int,     ///< lo/hi/big/negative meaningful.
    Float,   ///< fits any float.
    Null,    ///< `null`: fits any nullable.
    NullPtr, ///< `&null`: fits any pointer or nullable pointer.
    List,    ///< `[...]`: ranked by shape through ArgInfo::elems.
    Variant, ///< `.V`: fits a parameter whose enum has a variant named lit_name.
    /// `a..b` over untyped integer literals: fits the range record of its
    /// form at any integer its bounds fit (LiteralTyping::range_literal_shape).
    Range,
    Set, ///< `{a, b}`: ranked by shape through ArgInfo::elems, as List is.
    /// `{k: v}`: ranked by shape through ArgInfo::elems, which hold each
    /// entry's key and value in turn.
    Map,
    /// `(a, b)` with an element that waits for its type (`null`, `1`,
    /// `[..]`): ranked element by element through ArgInfo::elems against
    /// the parameter's tuple, as the literal converts once it has one.
    Tuple,
}

/// `k` is a collection literal's shape (list, set or map): its elements are
/// ranked against its parameter's element types, and it converts to nothing
/// else.
pub fn is_collection_lit(k: LitKind) -> bool {
    return k == LitKind::List || k == LitKind::Set || k == LitKind::Map
}

/// LitKind::Range: the bounds a range literal writes, in ArgInfo::lit_bits.
pub const RANGE_HAS_BEGIN: u32 = 1
pub const RANGE_HAS_END:   u32 = 2

/// A C++ non-const `T&` parameter IS `@inout x: T` (c-cpp-calling.mdx,
/// functions-parameter-modes.mdx): the argument is marked
/// `&x`, binds by reference (an lvalue of T, or of a class derived from T),
/// is never moved, and a bare variable is SC097E as for a Kairo `@inout`.
/// Imported parameters keep the reference in their TYPE with mode Value
/// (DeclImport), so every reader of the mode asks this too. A bare template
/// `T&` is @inout only when the argument is marked: unmarked, C++'s own
/// deduction (T may become `const U`) still decides, as it did before.
pub fn cxx_lref_inout(f: *FunctionDecl?, p: *ParamDecl?, marked: bool) -> bool {
    if f == &null || p == &null || p->is_self || p->is_pack || p->mode != ParamMode::Value {
        return false
    }

    if !f->is_imported() || p->type_ == &null || unwrap!(p->type_)->canonical == &null {
        return false
    }

    var *c? = canon_unqual(unwrap!(p->type_)->canonical)
    if c == &null || !isa<CXXLValueRefType>(c) {
        return false
    }

    var *r = cast<CXXLValueRefType>(c)->referee
    if is_null_addr(r) || canon_has_const(r) {
        return false
    }

    if isa_and_present<GenericParamType>(canon_unqual(r)) {
        return marked
    }

    return true
}

/// `t` is an imported opaque type, or a C++ reference, pointer or
/// qualified type over one: `std::move`'s `remove_reference_t<T>&&` imports
/// as a reference to an opaque alias. Such a return type has no Kairo shape
/// even after Kairo's deduction (substitution leaves the opaque referee
/// alone), so clang's specialization supplies it (_clang_substitute).
///
/// `deep` also looks into an instance's arguments: `make_pair`'s
/// `pair<typename __unwrap_ref_decay<T1>::type, ...>` imports as a pair of
/// opaques, which only clang's substitution can turn into `pair<i32, i32>`.
/// Off for a parameter, where an opaque argument is the type as written.
pub fn has_opaque_ffi(t: *Type?, deep: bool = false) -> bool {
    var *c? = canon_unqual(t)
    if c == &null {
        return false
    }

    if isa<OpaqueFFIType>(c) {
        return true
    }

    if isa<CXXLValueRefType>(c) {
        return has_opaque_ffi(cast<CXXLValueRefType>(c)->referee, deep)
    }

    if isa<CXXRValueRefType>(c) {
        return has_opaque_ffi(cast<CXXRValueRefType>(c)->referee, deep)
    }

    if isa<PointerType>(c) {
        return has_opaque_ffi(cast<PointerType>(c)->pointee, deep)
    }

    if deep && isa<RecordType>(c) {
        var *r = cast<RecordType>(c)
        for var i: usize = 0; i < r->args.size(); ++i {
            if has_opaque_ffi(r->args[i], true) {
                return true
            }
        }
    }

    return false
}

/// One element of a list literal, ranked by SHAPE. Flat on purpose: ArgInfo
/// is a value passed and copied everywhere, and a container of ArgInfo inside
/// ArgInfo is a type that contains itself: its copies do not survive, and
/// what breaks is every OTHER field, silently, on calls that have no list
/// literal in them at all. Children live in the same pool, named by index.
pub class ListShape {
    pub var lit:      LitKind = LitKind::None
    pub var lit_lo:   u64     = 0
    pub var lit_hi:   u64     = 0
    pub var lit_big:  bool    = false
    pub var lit_bits: u32     = 0 ///< Big_bits of a literal wider than 128 bits.
    pub var lit_neg:  bool    = false
    pub var lit_name: string  = "" ///< LitKind::Variant: the name after the dot.
    pub var lit_text: string  = "" ///< As ArgInfo::lit_text.
    pub var ty:       *Type?  = null ///< set when the element is not an untyped literal.
    pub var expr:     *Expr?  = null ///< set with `ty`: a name may go where its type does not.
    pub var kids_lo:  usize   = 0 ///< a nested list literal's own elements.
    pub var kids_n:   usize   = 0
    fn ListShape(self) { }

    fn copy(const self) -> ListShape {
        var r = ListShape()
        r.lit      = self.lit
        r.lit_lo   = self.lit_lo
        r.lit_hi   = self.lit_hi
        r.lit_big  = self.lit_big
        r.lit_bits = self.lit_bits
        r.lit_neg  = self.lit_neg
        r.lit_name = self.lit_name.copy()
        r.lit_text = self.lit_text.copy()
        r.ty       = self.ty
        r.expr     = self.expr
        r.kids_lo  = self.kids_lo
        r.kids_n   = self.kids_n
        return r
    }

    /// An untyped literal element as the ArgInfo its own literal would get,
    /// for the rankers and defaults that take one; a nested list, range or
    /// tuple names its own elements.
    fn literal_arg(const self) -> ArgInfo {
        var a = ArgInfo()
        a.lit      = self.lit
        a.lit_lo   = self.lit_lo
        a.lit_hi   = self.lit_hi
        a.lit_big  = self.lit_big
        a.lit_bits = self.lit_bits
        a.lit_neg  = self.lit_neg
        a.lit_name = self.lit_name.copy()
        a.lit_text = self.lit_text.copy()
        a.elems_lo = self.kids_lo
        a.elems_n  = self.kids_n
        return a
    }
}

pub class ArgInfo {
    pub var expr: *Expr? = null
    /// The node as it sits in `CallExpr::args`. Differs from `expr` only for
    /// a named argument, where the parser wraps the value (see
    /// CallTyping::arg_info); everything but the dump wants `expr`.
    pub var carrier:    *Expr?      = null
    pub var ty:         *Type?      = null ///< canonical, null for an untyped literal / unknown.
    pub var range:      SourceRange
    pub var name:       string      = "" ///< named argument spelling; "" for positional.
    pub var name_range: SourceRange
    pub var lit:        LitKind     = LitKind::None
    pub var lit_lo:     u64         = 0
    pub var lit_hi:     u64         = 0
    pub var lit_big:    bool        = false
    pub var lit_bits:   u32         = 0 ///< Big_bits of a literal wider than 128 bits.
    pub var lit_neg:    bool        = false
    /// LitKind::Int written in hex, octal or binary, which C++ may type
    /// `unsigned` (_ilit_code).
    pub var lit_based: bool = false
    /// LitKind::Int from a resolved C macro (`NAME!`) only: the BuiltinKind
    /// of its C type, else 255 (a plain literal, _ilit_code), and
    /// whether that C type is an integer alias (is_int_alias). Read only by
    /// the imported-overload tiebreak (_ilit_code) and operand typing order.
    pub var lit_nat:       u8   = 255
    pub var lit_nat_alias: bool = false
    /// A typed argument whose written type is a std::ctypes C type that is
    /// a same-width alias of its Kairo type (CTypes::c_alias_value:
    /// `ctypes::longlong` on 64-bit Linux). Read only by the typed integer
    /// and float tiebreak: to C++ the value is that C type.
    pub var c_alias: bool = false
    /// LitKind::Variant only: the name written after the dot. Written by
    /// ControlTyping::dotted_variant_shape.
    pub var lit_name: string = ""
    /// LitKind::Float: the number text (FloatData::number_text), which picks
    /// the float an untyped literal takes past f64. LitKind::Int: the
    /// magnitude as IntData::float_text. Both decide which float parameters
    /// the literal fits. Written by LiteralTyping::literal_shape; empty for
    /// folded literal arithmetic, which then fits every float.
    pub var lit_text: string = ""
    /// LitKind::List, Set and Map: the element shapes (a map's keys and
    /// values in turn), as a range in OverloadResolution::list_shapes.
    /// Written by LiteralTyping::list_literal_shape.
    pub var elems_lo:  usize = 0
    pub var elems_n:   usize = 0
    pub var dependent: bool  = false ///< type unknowable here; poisons nothing.
    /// A generic function or an overload set named as the argument, which no
    /// candidate's parameter picked before resolution (CallTyping::
    /// _callable_args): it deduces nothing and ranks nothing
    /// ([temp.deduct.call]/6), and the winner's parameter, at what the other
    /// arguments deduced, picks its member (ExprTyper::check_convertible).
    pub var callable: bool = false
    /// The argument's value category (a literal is a prvalue), and for an
    /// lvalue whether it is const. Only reference parameters read them:
    /// they decide which of `T&` / `const T&` / `T&&` the argument binds.
    pub var cat:      Expr::ValueCategory = Expr::ValueCategory::RValue
    pub var is_const: bool                = false
    /// `cat` is XValue only because a MOVE-type lvalue moves when passed
    /// (CallTyping::arg_info): the expression itself is an lvalue, which is
    /// what an `@inout` parameter borrows: an `@inout` argument is never
    /// moved from.
    pub var pass_moves: bool = false
    /// `cat` is LValue only because the argument is an `if` expression of
    /// lvalues, which C++ reads as one lvalue (ExprFacts::if_of_lvalues).
    /// To Kairo it is a value: an `@inout` parameter does not borrow it.
    pub var if_lvalue: bool = false
    /// The `&` MARKER (AST/ParamMode.k). `marked` when the argument as
    /// written is `&e`. `expr` is the whole `&e`, typed as the address-of it
    /// may still turn out to be (against `x: *T` that is what it means);
    /// `inner_*` are the OPERAND's view, which is what an `@inout` parameter
    /// is judged against. Only the `@inout` path reads `inner_*`; every
    /// other parameter reads `ty` / `cat` / `is_const` and sees address-of.
    pub var marked:      bool                = false
    pub var inner_ty:    *Type?              = null
    pub var inner_cat:   Expr::ValueCategory = Expr::ValueCategory::RValue
    pub var inner_const: bool                = false
    pub fn ArgInfo(self) { }

    fn copy(const self) -> ArgInfo {
        var r = ArgInfo()
        r.expr          = self.expr
        r.carrier       = self.carrier
        r.ty            = self.ty
        r.range         = self.range
        r.name          = self.name.copy()
        r.name_range    = self.name_range
        r.lit           = self.lit
        r.lit_lo        = self.lit_lo
        r.lit_hi        = self.lit_hi
        r.lit_big       = self.lit_big
        r.lit_bits      = self.lit_bits
        r.lit_neg       = self.lit_neg
        r.lit_based     = self.lit_based
        r.lit_nat       = self.lit_nat
        r.lit_nat_alias = self.lit_nat_alias
        r.c_alias       = self.c_alias
        r.lit_name      = self.lit_name.copy()
        r.lit_text      = self.lit_text.copy()
        r.elems_lo      = self.elems_lo
        r.elems_n       = self.elems_n
        r.dependent     = self.dependent
        r.callable      = self.callable
        r.cat           = self.cat
        r.is_const      = self.is_const
        r.pass_moves    = self.pass_moves
        r.if_lvalue     = self.if_lvalue
        r.marked        = self.marked
        r.inner_ty      = self.inner_ty
        r.inner_cat     = self.inner_cat
        r.inner_const   = self.inner_const
        return r
    }
}

/// An independent copy of `v`.
pub fn copy_args(const v: [ArgInfo]) -> [ArgInfo] {
    var out: [ArgInfo]
    for var i: usize = 0; i < v.size(); ++i {
        out.push(v[i].copy())
    }

    return out
}

pub enum OvlOutcome derives u8 {
    Selected = 0,
    Ambiguous,
    NoViable,
    Dependent, ///< an argument is dependent: decide at M2, no diagnostic.
    /// defer mode only: the best candidates tie only because a dependent
    /// parameter or argument was assumed viable. Undecidable here, so no
    /// diagnostic and no decl; the instance's C++ picks.
    Deferred,
    Empty, ///< nothing callable under that name.
}

/// Candidate::arg_to_param (and OvlResult's copy): the two entries that are
/// no parameter index. Read past the end of the vector, an argument is the
/// pack tail, as every reader treats it.
pub const ARG_PACK_TAIL: usize = usize::MAX     ///< the Kairo pack parameter's tail.
pub const ARG_C_VARARG:  usize = usize::MAX - 1 ///< a C `...` tail: no parameter at all.

/// Candidate::rank: the candidate's worst argument binding, lower wins. Its
/// own scale, not ImplicitRank's: a user conversion ranks below Converted,
/// where ImplicitRank's third value means "no conversion".
pub const CAND_EXACT:     u8 = 0
pub const CAND_CONVERTED: u8 = 1
pub const CAND_USER_CONV: u8 = 2
/// An imported template that C++ would drop: below every other candidate, one
/// that takes an argument by a user conversion or a C `...` too.
pub const CAND_LAST: u8 = 3
/// ArgJudgment::rank of an argument nothing was ranked for: it depends on a
/// generic body's parameter, or names a function whose member the winner
/// picks. Not known to be as good as any rank.
pub const CAND_UNRANKED: u8 = 254
/// Where the best-rank scan starts: above every rank, so a scan that ends
/// on it found nothing viable.
pub const CAND_NO_VIABLE: u8 = 255

/// How an argument, or the implicit object, bound a reference parameter,
/// for the reference tiebreak (_ref_prefers). The Temp kinds are the same
/// three bound to a converted TEMPORARY (`push_back(x)` with x: i32 into
/// `vector<i64>`): kept apart from the Exact ones, so only two of them are
/// ever compared with each other.
pub enum RefBind derives u8 {
    None = 0,      ///< a value parameter, or not ranked Exact.
    ConstLRef,     ///< `const T&`.
    RRef,          ///< `T&&`.
    LRef,          ///< `T&` (an `@inout` binding is one).
    TempConstLRef, ///< `const T&`, to a converted temporary.
    TempRRef,      ///< `T&&`, to a converted temporary.
    TempLRef,      ///< `T&`, to a converted temporary.
}

/// How an argument ranked Exact looks to C++, where Kairo's rank does not
/// tell two parameters apart (ArgJudgment::int_kind, flit_kind). Natural
/// beats Alias in the tiebreak that reads it; Unjudged takes no part.
pub enum ExactFit derives u8 {
    Unjudged = 0,
    Natural, ///< the identity to C++: the natural C type, the literal's own type.
    Alias,   ///< a same-width alias of it, or a conversion to C++.
}

/// What one winner can beat another on, in the order it is asked: the ranks of
/// the arguments, then the tiebreaks between conversions.
priv enum TieOrder derives u8 {
    Arguments = 0, ///< _args_better.
    Reference,     ///< _ref_better.
    Integer,       ///< _int_better: an integer's C spelling.
    Pointer,       ///< _ptr_better.
    FloatLiteral,  ///< _flit_better.
}

/// The tiebreaks between conversions, in the order they are asked.
priv eval CONVERSION_TIES: [TieOrder; 4] = [
    TieOrder::Reference,
    TieOrder::Integer,
    TieOrder::Pointer,
    TieOrder::FloatLiteral,
]

/// How C++ ranks an argument's conversion to a parameter of an imported
/// function, best first ([over.best.ics], [over.ics.rank]). Kairo's own rank
/// calls everything from Qualification to Conversion Converted.
pub enum CxxRank derives u8 {
    Identity = 0,
    Qualification, ///< `T *` to `const T *`: an exact match, after the identity.
    Promotion,     ///< Conversion::cxx_promotes.
    Conversion,
    User,     ///< a user-defined conversion.
    Ellipsis, ///< taken by a C `...`.
}

/// `k` bound to a converted temporary instead (None stays None).
fn ref_bind_on_temp(k: RefBind) -> RefBind {
    if k == RefBind::ConstLRef {
        return RefBind::TempConstLRef
    }

    if k == RefBind::RRef {
        return RefBind::TempRRef
    }

    if k == RefBind::LRef {
        return RefBind::TempLRef
    }

    return k
}

/// How one argument of a candidate was judged, for the argument by argument
/// comparison, the tiebreaks and the ambiguity diagnostic
/// (Candidate::judged). All are written while the argument is ranked (_judge)
/// and read only after every candidate is.
pub struct ArgJudgment {
    /// CAND_EXACT to CAND_USER_CONV, or CAND_UNRANKED. Read only by
    /// _args_better, as cxx is.
    pub var rank: u8 = CAND_UNRANKED
    /// The same conversion as C++ ranks it; written for an imported candidate.
    pub var cxx: CxxRank = CxxRank::Identity
    /// The reference kind it bound AT EXACT, or (a Temp kind) to a
    /// converted temporary. Read only by the reference tiebreak.
    pub var bind: RefBind = RefBind::None
    /// How a TYPED integer argument bound AT EXACT: Unjudged (not an
    /// integer, not Exact, an untyped literal), Natural its natural C type,
    /// Alias a same-width C alias (ParamDecl::cxx_int_alias); likewise a
    /// typed float, Alias a binary64 `long double` (cxx_float_alias); and how a
    /// string literal bound a C string parameter: Natural `const char *`,
    /// Alias a byte pointer; and a function pointer by its `noexcept`
    /// (_noexcept_fit). Read only by the integer tiebreak
    pub var int_kind: ExactFit = ExactFit::Unjudged
    /// How an untyped FLOAT LITERAL bound at Exact to a non-dependent float
    /// parameter: Natural f64 (C++'s double, the literal's own type),
    /// Alias any other float (a floating conversion to C++), and an
    /// untyped int literal to an imported parameter (_ilit_code). Read only
    /// by the float-literal tiebreak.
    pub var flit_kind: ExactFit = ExactFit::Unjudged
    /// The parameter type it was ranked against, null where nothing was
    /// ranked (a C `...` tail, an assumed argument). Read only by the
    /// ambiguity diagnostic: which enum a `.V` argument took is known only
    /// here, after `self` is skipped and `Self` is read through the receiver.
    pub var target: *Type? = null
}

/// What a candidate's judgment concluded. A rejected candidate keeps no
/// other verdict: every reader of the three viable-but kinds asks a winner,
/// which is viable. The three are exclusive by construction (an assumed
/// candidate is not shown to clang, and clang's dependent-argument answer
/// returns before the soft rejection is decided), which `note` checks.
pub enum Verdict derives u8 {
    Viable = 0,
    /// defer mode: some argument was ASSUMED viable, not ranked. `rank` is
    /// then a lower bound: the instance can only make it worse.
    Assumed,
    /// An imported candidate whose viability is the instance's because an
    /// argument is a generic body's dependent type: a template's SFINAE
    /// verdict (_clang_substitute), or the conversion of a `: type`
    /// parameter's value to a concrete parameter of a non-template one.
    InstanceDeferred,
    /// Clang removed this imported template, but over a Kairo record's
    /// stand-in, which has the record's fields and none of its methods: the
    /// removal may be the stand-in's. Viable, and loses any tie to a
    /// candidate clang kept (resolve_mixed).
    SoftRejected,
    /// Not viable; `reason` / `reason_code` say why.
    Rejected,
}

pub class Candidate {
    pub var  f:        *FunctionDecl? = null
    priv var _verdict: Verdict        = Verdict::Viable
    pub var  rank:     u8             = CAND_EXACT ///< CAND_EXACT / CAND_CONVERTED / CAND_USER_CONV / CAND_LAST.
    pub var  generic:  bool           = false
    pub var  free:     bool           = false ///< from resolve_mixed's free list: judged with no receiver.
    /// Rejected because the object or an `@inout` argument is const.
    pub var const_reject: bool = false
    /// Viable only because a bound or a default, not an argument, gave one of
    /// its generic parameters (ConformanceChecking::deduce_from_bounds,
    /// GenericArgs::fill_defaults): it is set aside whenever a candidate
    /// without that is viable.
    pub var supplied: bool = false
    /// Judged in defer mode: a dependent parameter or argument is viable and
    /// unranked instead of unified. Set before _judge, read by it.
    pub var defer:  bool   = false
    pub var reason: string = ""
    /// Rejected on the number of arguments alone: the call's arguments were
    /// never judged against its parameters.
    pub var bad_count: bool = false
    /// An edit that would make this candidate viable, inserted at `fix_at`;
    /// "" for none. Set for a C string parameter: the reinterpretation of
    /// a byte pointer, or `.c_str()` on a string that is no literal.
    pub var fix_text: string         = ""
    pub var fix_at:   SourceLocation
    /// fix_text closes a parenthesis opened at `fix_open` (an argument
    /// that binds looser than the `as` appended to it).
    pub var fix_paren: bool           = false
    pub var fix_open:  SourceLocation
    /// Which placement rule rejected this candidate, or SC001E (never emitted from here; a pure "no specific rule" sentinel) for anything
    /// else. `_report_no_viable` promotes it to the real diagnostic when there
    /// is exactly ONE candidate; with an overload set the specific rule is a
    /// property of one candidate, not of the call, so it stays a note.
    pub var reason_code: DiagID = DiagID::SC001E
    /// SC107E only: the parameter carrying the skipped C++ default that did
    /// not fold to a constant, for the note naming it.
    pub var unfolded: *ParamDecl? = null
    /// per arg: param index, ARG_PACK_TAIL for the Kairo pack tail,
    /// ARG_C_VARARG for a C `...` tail (no parameter at all;
    /// finish_call_args finds none and types a literal there with its
    /// default, which is C's promotion).
    pub var arg_to_param: [usize]
    /// per arg: how it was judged (ArgJudgment), one entry per argument.
    pub var judged: [ArgJudgment]
    /// The type pack's elements when they were known before any argument was
    /// ranked: written in the call, or the receiver's. Empty when the
    /// arguments deduce them.
    pub var pack_elems: [*Type]
    /// The argument whose conversion rejected this candidate (the one its
    /// "candidate not viable" note names), or usize::MAX.
    pub var fail_arg: usize = usize::MAX
    /// The implicit object parameter, judged like one more reference
    /// argument: ConstLRef `const self`, LRef plain `self`, RRef a `q() &&`,
    /// None not judged (no receiver object known). recv_const is the
    /// OBJECT's constness.
    pub var recv_bind:  RefBind = RefBind::None
    pub var recv_const: bool    = false
    /// The implicit object parameter's own cv (QUAL_CONST / QUAL_VOLATILE),
    /// for the [over.ics.rank]/3.2.6 tie-break; set with recv_bind.
    pub var recv_quals: u8 = 0
    /// The method is the receiver's own type's (or its extension's), so the
    /// object binds with no derived-to-base conversion; set with recv_bind.
    pub var recv_own: bool = false
    /// An argument is an array its deduced parameter cannot take
    /// (_refuses_array): the call is an error when this candidate wins.
    pub var refuses_array: bool = false
    /// Arguments that reached an `@inout` parameter WITHOUT the marker.
    /// Viable (migration tolerance); CallTyping warns after selection. The
    /// two are parallel: arg index, the parameter it landed on.
    pub var inout_unmarked: [usize]
    pub var inout_params:   [*ParamDecl]
    /// Arguments a C++ callee takes through ONE implicit user-defined
    /// conversion (-fcxx-implicit-conv): ranked below every standard
    /// conversion (rank 2), emitted as written for C++ to convert.
    pub var user_convs: [usize]
    /// The subset of user_convs whose parameter Kairo cannot read before
    /// clang substitutes it (`fmt::format_string<T...>`: an alias over the
    /// pack, a non-deduced context): clang checks the conversion against
    /// the specialization's own parameter (_clang_substitute).
    pub var clang_convs: [usize]
    /// Without the flag: the record a C++ user-defined conversion would
    /// have reached ("" none), and how, for the note on the argument.
    pub var uconv_to:  string    = ""
    pub var uconv_via: string    = ""
    pub var ded:       Deduction
    /// An imported template's return type as clang's specialization has it,
    /// when Kairo's import of the declared one is opaque; else null.
    /// Written by _clang_substitute.
    pub var cxx_ret: *Type? = null
    /// An imported template's clang specialization and its HeaderSet, as
    /// _clang_substitute's deduction found them; null when it was not asked.
    pub var cxx_spec:     unsafe *void = &null
    pub var cxx_spec_set: unsafe *void = &null
    /// The parameter an imported template was rejected at because only C++ can
    /// read its type (`typename X<T>::type`); null for any other candidate.
    pub var unread: *ParamDecl? = null
    /// InstanceDeferred, and the dependent argument is a dereference (`*slot`
    /// on `slot: *T`): see OvlResult::deref_dep.
    pub var deref_dep: bool = false
    /// An imported function's enable_if state (EnableIfState): Failed is
    /// rejected in _collect, Satisfied beats None in _enable_if_tiebreak.
    pub var enable_if: u8 = 0
    fn Candidate(self) { }

    pub fn verdict(const self) -> Verdict {
        return self._verdict
    }

    pub fn viable(const self) -> bool {
        return self._verdict != Verdict::Rejected
    }

    /// The worst argument as C++ ranks it, on the scale of `rank`. A `rank`
    /// that keeps the candidate below every other one keeps it there.
    pub fn cxx_rank(const self) -> u8 {
        var worst: u8 = if (self.rank >= CAND_USER_CONV) => (self.rank) else => CAND_EXACT
        for var i: usize = 0; i < self.judged.size(); ++i {
            var k = self.judged[i].cxx
            var r =      if ((k as u8) >= (CxxRank::User as u8)) => (CAND_USER_CONV)
                    else if ((k as u8) >= (CxxRank::Promotion as u8)) => (CAND_CONVERTED)
                    else => CAND_EXACT
            if r > worst {
                worst = r
            }
        }

        return worst
    }

    /// Argument `i` binds at `r`, a CAND_ rank.
    pub fn rank_arg(self, i: usize, r: u8) {
        self.judged[i].rank = r
        if self.rank < r {
            self.rank = r
        }
    }

    /// Out, whatever it was: the one transition from every verdict.
    pub fn reject(self) {
        self._verdict = Verdict::Rejected
    }

    /// One of the viable-but kinds. A rejected candidate stays rejected
    /// (what it would have noted is read only on a viable one); repeating
    /// the same kind is fine (several assumed arguments).
    pub fn note(self, v: Verdict) {
        if self._verdict == Verdict::Rejected {
            return
        }

        eval if !defined!(NDEBUG) {
            if self._verdict != Verdict::Viable && self._verdict != v {
                kairo::std::ice_fail(
                    r"OverloadResolution: a candidate given two viable-but verdicts",
                )
            }
        }

        self._verdict = v
    }
}

pub class OvlResult {
    pub var outcome:      OvlOutcome     = OvlOutcome::Empty
    pub var decl:         *FunctionDecl? = null
    pub var arg_to_param: [usize]
    /// Copied off the winner; see Candidate.
    pub var pack_elems: [*Type]
    pub var via_free:   bool    = false ///< winner came from the free list: arg_to_param indexes fargs.
    /// The receiver was bound to the winner's `self`, which then matched no
    /// argument: arg_to_param indexes the params AFTER `self`.
    /// finish_call_args reads this rather than guessing.
    pub var receiver_bound: bool = false
    /// The call had more than one candidate. A cast on an argument may be what
    /// picked the winner, so the redundant-cast lint (SC031W) stays quiet.
    pub var overloaded: bool = false
    /// Another candidate takes a different type than the winner at some
    /// parameter, so the backend ranks the set again from the call as
    /// written: an integer literal is an int to it, and ties every other
    /// integer, `bool` and pointer parameter (IntegerLiteralExpr::cxx_exact).
    pub var type_rival: bool = false
    /// The winner's places another candidate takes an `@inout` at, passed
    /// over for want of the marker, which the backend, ranking the set again,
    /// does not know of. Copied onto the node (Expr::inout_rivals).
    pub var inout_rivals: u8        = 0
    pub var ded:          Deduction
    /// The type the call was made THROUGH, stripped of nullable and pointer:
    /// `obj.m(x)`'s `obj`. Filled by the caller after resolution, alongside
    /// `ded.bind_from_record`, because it answers a question deduction cannot:
    /// an interface member's `Self` is the receiver, and through a bound
    /// `T impl I` the receiver is `T` rather than any record. Null when the
    /// call had no receiver.
    pub var receiver: *Type? = null
    /// Copied off the winner; see Candidate.
    pub var inout_unmarked: [usize]
    pub var inout_params:   [*ParamDecl]
    pub var user_convs:     [usize]
    /// The instance a GENERIC winner was registered as (call_result_type),
    /// null for a non-generic one or a dependent call.
    pub var instance: *InstanceEntry? = null
    /// A generic winner's arguments when some are still DEPENDENT (a call
    /// from inside a generic body: `inner(Wrap<T>{...})` deduces
    /// [Wrap<T>]), in instance order; empty when `instance` is set.
    pub var dep_args: [*Type]
    /// Copied off the winner (Candidate::cxx_ret): call_result_type's answer
    /// where the declared return type has no Kairo shape.
    pub var cxx_ret: *Type? = null
    /// Copied off the winner (Candidate::cxx_spec / cxx_spec_set).
    pub var cxx_spec:     unsafe *void = &null
    pub var cxx_spec_set: unsafe *void = &null
    /// Copied off the winner (Candidate::deref_dep): clang was not asked,
    /// because an argument is a dereference of a pointer to the enclosing
    /// generic's parameter, so an opaque declared return type is the
    /// instance's to learn (call_result_type).
    pub var deref_dep: bool = false
    fn OvlResult(self) { }
}

/// The construction an infer_construction encloses, put back when it ends.
pub class InferHeld {
    pub var record: *Decl? = null
    pub var seed:   *Type? = null
    pub var owner:  *Decl? = null
    pub var expect: *Type? = null
    fn InferHeld(self) { }
}

/// The ambient context one resolution reads (call_syntax,
/// explicit_args, recv_cat, which CallTyping sets for one call),
/// put back as it was when the scope ends, however it ends. Every
/// field, not the ones a site remembered to save: typing an argument
/// is a call of its own, and one that read the outer call's explicit
/// arguments said "it takes 0 generic argument(s), and 1 were
/// written" (CallTyping::_call_candidates).
pub class OvlCallScope {
    priv var _ovl:         *OverloadResolution
    priv var _call_syntax: bool
    priv var _explicit:    [*Type]
    priv var _recv_cat:    Expr::ValueCategory
    priv var _call_expr:   *Expr?
    priv var _infer:       *Decl?
    priv var _expect:      *Type?
    priv var _bounds:      bool

    fn OvlCallScope(self, ovl: *OverloadResolution) {
        self._ovl         = ovl
        self._expect      = ovl->expect
        self._call_expr   = ovl->call_expr
        self._bounds      = ovl->bounds_decide
        self._infer       = ovl->infer_record
        self._call_syntax = ovl->call_syntax
        self._explicit    = ovl->explicit_args.copy()
        self._recv_cat    = ovl->recv_cat
    }

    @copy fn OvlCallScope(self, const other: Self) = delete

    /// A call of its own inside the scope: no explicit generic arguments
    /// and an lvalue receiver, whatever the enclosing call set. An
    /// argument's own call and a literal's `reserve` / `push` both need
    /// this, since they can be typed while the outer call's are set.
    fn own_call(self) {
        var eargs: *[*Type] = &self._ovl->explicit_args
        eargs->clear()
        self._ovl->recv_cat      = Expr::ValueCategory::LValue
        self._ovl->call_expr     = &null
        self._ovl->bounds_decide = false
        self._ovl->infer_record  = &null
        self._ovl->expect        = &null
    }

    fn op finally (self) {
        self._ovl->expect        = self._expect
        self._ovl->infer_record  = self._infer
        self._ovl->call_expr     = self._call_expr
        self._ovl->bounds_decide = self._bounds
        self._ovl->call_syntax   = self._call_syntax
        self._ovl->explicit_args = self._explicit.copy()
        self._ovl->recv_cat      = self._recv_cat
    }
}

pub class OverloadResolution {
    /// The arguments are a call's, written `f(...)`, where a `&x` marker can
    /// be written: only then is a C++ `T&` parameter `@inout`
    /// (cxx_lref_inout). An operator's operands (`os << x`, whose
    /// `operator<<` takes `raw_ostream&`) and a receiver have no marker to
    /// write and bind a `T&` as C++ does. Set by CallTyping around its
    /// resolution only.
    pub var call_syntax: bool = false
    /// The callee of the call being resolved (`x.bump` of `x.bump()`), so a
    /// failure on a borrowing binder's constness can say why it is const
    /// (BinderBorrow). Set by CallTyping around its resolution only.
    pub var call_callee: *Expr? = null
    /// The call being resolved, when it is call syntax (`f(x)`, `obj.m(x)`,
    /// `T(x)`), or the subscript being resolved (`v[i]`, which ranks on the
    /// unsafe axis as a call does); null for any other operator, a cast, an
    /// implicit call. Set by CallTyping and MemberTyping around their
    /// resolution only.
    pub var call_expr: *Expr? = null
    /// defer mode only: an argument no bound converts to a dependent
    /// parameter (Conversion::never_converts) rejects the candidate. Set by
    /// CallTyping around a constructor's resolution only.
    pub var bounds_decide: bool = false
    /// The operand of the innermost `unsafe e` prefix being typed, null
    /// outside one or when the operand is parenthesized. The call or
    /// subscript that IS this node is prefixed: it ranks on the unsafe axis
    /// (_unsafe_axis). Calls inside it (arguments, a chain's receiver) are
    /// not.
    pub var unsafe_target: *Expr? = null
    /// The receiver of the chain or subscript being typed (`a.f()` of
    /// `a.f().g()`), or the operand of a postfix `++` / `--`: a call or
    /// subscript that is it takes the prefix inside parentheses, `(unsafe
    /// a.f()).g()`, since `unsafe a.f().g()` prefixes `g`.
    pub var chain_receiver: *Expr? = null
    /// The subscript being resolved landed on an unsafe-only form from a use
    /// that could have taken a safe form of the other kind (a soft use, a
    /// store through a setter): the error has no fix-it, the use may be a
    /// mistake.
    pub var soft_subscript: bool = false
    /// Open `unsafe { }` blocks and `unsafe e` operands around the
    /// expression being typed; a function body starts at 0.
    pub var unsafe_depth: u32 = 0
    /// The innermost body being typed is an unsafe fn's.
    pub var unsafe_fn: bool = false
    /// The innermost function whose body is being typed, null outside one: the
    /// use site of the access rule. A closure's is the function around it.
    pub var use_fn: *FunctionDecl? = null
    /// What the call being resolved reaches its members through.
    priv var _through: *Type? = null
    /// _judge passes over a parameter only C++ can read (Candidate::unread)
    /// and leaves its argument unranked: _reject_unread_rival's second look.
    priv var _past_unread: bool = false

    pub var sc:   *SemaContext = unset_ptr<SemaContext>()
    pub var conv: *Conversion?
    pub var tu:   TypeUtil

    /// Every list literal's element shapes, for this TU. Append-only, and
    /// indices into it are stable for exactly that reason: an ArgInfo names
    /// its elements by range, so nothing has to hold a container of itself.
    pub var list_shapes: [ListShape]
    /// The call's explicit generic arguments (`f<3>()`, `f<i32>(x)`), as
    /// canonicals, in order; empty when none were written. Bound into each
    /// generic candidate's deduction before its arguments are judged, so a
    /// parameter no argument mentions (`fn <eval N: usize> width()`) has a
    /// value. CallTyping sets and clears it around one resolve.
    pub var explicit_args: [*Type]
    /// The receiver OBJECT's value category on a method call (ChainInfo::
    /// receiver_cat), which only an imported method with a ref-qualifier
    /// reads (_judge_receiver). LValue is what every other caller means,
    /// unless CallTyping sets it around one resolve.
    pub var recv_cat: Expr::ValueCategory = Expr::ValueCategory::LValue
    /// The generic record whose arguments the construction being resolved
    /// infers (`Box(4)` of `class <T> Box`, infer_construction): its
    /// constructors are judged with the record's parameters deduced from
    /// the arguments, as a generic function's own are. Null on every other
    /// call. `infer_seed` is the record as the construction writes it (a
    /// short list's arguments, an alias's body, the instance a nested
    /// class is named through), `infer_owner` the declaration whose
    /// parameters are inferred: the record, or the alias the construction
    /// names. One of them that no argument deduces and no default fills
    /// makes the candidate not viable.
    pub var infer_record: *Decl? = null
    pub var infer_seed:   *Type? = null
    pub var infer_owner:  *Decl? = null
    /// The type the call being resolved is expected to have (a declared
    /// variable's, a parameter's, a return type), or null. Where only
    /// untyped literals could say what a parameter of the callee is
    /// (`id(3)`, `Box(6)`), the type the result is written to produce, matched
    /// against this, does (_expected_literal_type). Set by CallTyping around
    /// its resolution, and by infer_construction / infer_fields for a
    /// construction; null on every other call.
    pub var expect: *Type? = null
    /// `expect` is one guess among several (CallTyping::_trial_ctor and
    /// _trial_call): an integer literal the guessed type cannot hold is no
    /// match, where for the only expected type it is reported as the literal.
    pub var trial: bool = false
    /// ExprTyper::eval_conds, for _branch_tiebreak; null where no body is
    /// being typed.
    pub var eval_conds: *[*Expr]? = null

    fn OverloadResolution(self) {
        self.conv = &null
    }

    fn OverloadResolution(self, sc: *SemaContext, conv: *Conversion) {
        self.sc   = sc
        self.conv = conv
        self.tu   = TypeUtil(sc)
    }

    /// Unsafe scope: inside an `unsafe { }` block, an `unsafe e` operand
    /// (parenthesized or not) or an unsafe fn's body. Raw operations are
    /// legal there, and a bare call may reach a function whose only
    /// overload is unsafe.
    fn in_unsafe_scope(self) -> bool {
        return self.unsafe_depth > 0 || self.unsafe_fn
    }

    /// Enters the operand of an `unsafe` prefix: unsafe scope, with `target`
    /// the call or subscript the prefix is written directly on (null for a
    /// grouped operand). Returns the target it replaces, for leave_unsafe.
    fn enter_unsafe(self, target: *Expr?) -> *Expr? {
        var outer: *Expr? = self.unsafe_target
        self.unsafe_target = target
        self.unsafe_depth += 1
        return outer
    }

    fn leave_unsafe(self, outer: *Expr?) {
        self.unsafe_depth -= 1
        self.unsafe_target = outer
    }

    /// ### Parameters
    /// - `cands`: the decls under the name; non-functions are skipped
    ///   (a mixed cell was N(a)'s error already).
    /// - `has_receiver`: `obj.m(...)`: the `self` param is bound to the
    ///   receiver and not matched against args. `Type::m(obj)`
    ///   passes false and `self` is an ordinary first param.
    /// - `receiver`: the type `obj` has, already stripped of nullable and
    ///   pointer. Not a duplicate of has_receiver: an interface
    ///   member's `Self` IS this type, and viability has to see
    ///   that: `fn merge(self, other: Self)` reached through a
    ///   `T impl Drawable` takes a T, so ranking the argument
    ///   against `Drawable` would reject a correct call. Null
    ///   when there is no receiver, or when the caller has none
    ///   to offer.
    /// - `qualifier`: the interface instance a qualified requirement call
    ///   names (`Container<i32>::get(b, 0)`): its arguments
    ///   are the requirement's interface parameters, decided
    ///   before any argument is ranked, as an extension's are
    ///   by the receiver. Null on every other call.
    fn resolve(self,
               cands:        unsafe *[*Decl],
               args:         unsafe *[ArgInfo],
               has_receiver: bool,
               at:           SourceRange,
               const name:   string,
               receiver:     *Type? = null,
               qualifier:    *Type? = null) -> OvlResult {
        return self.resolve_mixed(
            cands,
            args,
            has_receiver,
            &null,
            &null,
            at,
            name,
            receiver,
            false,
            qualifier,
        )
    }

    /// resolve() for a call whose callee is DEPENDENT but nameable: a
    /// constructor of `Rec<T>` inside a generic body. A parameter still
    /// dependent after reading it through `receiver`, or a dependent
    /// argument, is viable for anything and unranked: convertibility is the
    /// instance's question, as it is for initializer fields. Concrete pairs
    /// rank normally, so a concrete mismatch is still an error here.
    ///
    /// Selection is resolve()'s plus one rule: an Exact candidate that
    /// assumed nothing beats one that did. Without it every generic record
    /// is ambiguous at the definition, because they all have a transfer
    /// constructor taking `Self`. A tie that exists only through an assumed
    /// candidate is OvlOutcome::Deferred, silently.
    fn resolve_deferred(self,
                        cands:        unsafe *[*Decl],
                        args:         unsafe *[ArgInfo],
                        has_receiver: bool,
                        at:           SourceRange,
                        const name:   string,
                        receiver:     *Type) -> OvlResult {
        return self.resolve_mixed(
            cands,
            args,
            has_receiver,
            &null,
            &null,
            at,
            name,
            receiver,
            true,
        )
    }

    /// One overload set drawn from two argument shapes. `members` are judged
    /// against `margs` exactly as resolve() judges them; `frees` (free
    /// functions, an ADL-found `fn op +(a: A, b: B)`) against `fargs`,
    /// where the receiver operand is an ordinary first argument. Everything
    /// ranks in ONE candidate list: which list a candidate came from is not a
    /// tiebreak, so a member and a free function at the same rank are an
    /// ordinary ambiguity (the C++ rule for operators). The winner's
    /// arg_to_param indexes `fargs` iff OvlResult::via_free. `frees` and
    /// `fargs` may be null.
    /// Whether any candidate is viable for these arguments, reporting
    /// nothing. For a caller that has a fallback when none is: C++20's
    /// `a != b` is `!(a == b)` whenever no `operator!=` takes the operands,
    /// even with `!=` overloads in scope. libc++ declares only `==` on its
    /// iterators, beside a std full of `!=` for optional, variant, pair.
    /// `defer`: judged as resolve_mixed's defer mode judges, so a dependent
    /// argument is assumed and the concrete ones still decide.
    fn any_viable(self,
                  members:      unsafe *[*Decl],
                  margs:        unsafe *[ArgInfo],
                  has_receiver: bool,
                  frees:        unsafe *[*Decl],
                  fargs:        unsafe *[ArgInfo],
                  receiver:     *Type? = null,
                  defer:        bool = false) -> bool {
        if !defer && (self._any_dependent(margs) || self._any_dependent(fargs)) {
            return true
        }

        var cs = self._judge_all(
            members,
            margs,
            has_receiver,
            frees,
            fargs,
            receiver,
            defer,
        )

        for var i: usize = 0; i < cs.size(); ++i {
            if cs[i].viable() {
                return true
            }
        }

        return false
    }

    /// Per argument of `margs`, whether some candidate is rejected at it
    /// (Candidate::fail_arg), reporting nothing: the arguments a "candidate
    /// not viable" note would name. A free candidate's `fargs[k]` is
    /// `margs[k - 1]` (the receiver operand first). `defer` as any_viable's.
    fn blamed_args(self,
                   members:      unsafe *[*Decl],
                   margs:        unsafe *[ArgInfo],
                   has_receiver: bool,
                   frees:        unsafe *[*Decl],
                   fargs:        unsafe *[ArgInfo],
                   receiver:     *Type? = null,
                   defer:        bool = false) -> [bool] {
        var out: [bool]
        for var i: usize = 0; i < margs->size(); ++i {
            out.push(false)
        }

        var cs = self._judge_all(
            members,
            margs,
            has_receiver,
            frees,
            fargs,
            receiver,
            defer,
        )

        for var i: usize = 0; i < cs.size(); ++i {
            var k = cs[i].fail_arg
            if k == usize::MAX || cs[i].viable() {
                continue
            }

            if cs[i].free {
                if k == 0 {
                    continue
                }

                k -= 1
            }

            if k < out.size() {
                out[k] = true
            }
        }

        return out
    }

    /// Every candidate of `members` judged against `margs`, then every one
    /// of `frees` against `fargs` (null for none), reporting nothing.
    priv fn _judge_all(self,
                       members:      unsafe *[*Decl],
                       margs:        unsafe *[ArgInfo],
                       has_receiver: bool,
                       frees:        unsafe *[*Decl],
                       fargs:        unsafe *[ArgInfo],
                       receiver:     *Type?,
                       defer:        bool) -> [Candidate] {
        var cs: [Candidate]
        self._collect(&cs, members, margs, has_receiver, receiver, false, defer)

        if fargs != &null {
            self._collect(&cs, frees, fargs, false, &null, true, defer)
        }

        return cs
    }

    /// `receiver` is a dependent instance of an imported class template
    /// and `members` are its (imported) members.
    priv fn _dependent_foreign_receiver(self, receiver: *Type?, members: unsafe *[*Decl]) -> bool {
        if receiver == &null || members == &null || members->size() == 0 {
            return false
        }

        var *r? = canon_unqual(self.tu.as_value(receiver))
        if r == &null || !isa<RecordType>(r) || !r->is_dependent() {
            return false
        }

        if !decl_is_imported(cast<RecordType>(r)->decl) {
            return false
        }

        for var i: usize = 0; i < members->size(); ++i {
            var *f? = dyn_cast<FunctionDecl>((*members)[i])
            if f != &null && f->is_imported() {
                return true
            }
        }

        return false
    }

    /// The candidates of a call through a const `receiver` (a dependent
    /// instance of an imported class template) when every one in `members` is
    /// a method with a non-const `self`, each rejected with its reason; none
    /// when the object is not const or any candidate is const, static or not
    /// a function, or a free function in `frees` could take the object
    /// instead (_free_may_take): C++ then decides the call per instance.
    priv fn _const_dependent_refusal(self,
                                     members:  unsafe *[*Decl],
                                     frees:    unsafe *[*Decl],
                                     receiver: *Type?) -> [Candidate] {
        if (canon_quals(receiver) & QUAL_CONST) == 0 {
            return []
        }

        for var i: usize = 0; frees != &null && i < frees->size(); ++i {
            var *g? = dyn_cast<FunctionDecl>((*frees)[i])
            if g == &null || self._free_may_take(g, receiver) {
                return []
            }
        }

        var cs: [Candidate]
        for var i: usize = 0; i < members->size(); ++i {
            var *f? = dyn_cast<FunctionDecl>((*members)[i])
            if f == &null {
                return []
            }

            var has_self   = false
            var const_self = false
            for var j: usize = 0; j < f->params.size(); ++j {
                if !is_null_addr(f->params[j]) && f->params[j]->is_self {
                    has_self   = true
                    const_self = f->params[j]->is_const
                    break
                }
            }

            if !has_self || const_self {
                return []
            }

            var c = Candidate()
            c.f = f
            c.reject()
            c.reason       = self.not_const_reason(f)
            c.const_reject = true
            cs.push(c)
        }

        return cs
    }

    /// Whether free function `f` could take `receiver` as an argument. A
    /// template deduces its parameters from the argument without converting
    /// it, so one whose every parameter is a record of another pattern that
    /// `receiver` does not derive from cannot; anything else (a non-template,
    /// whose parameters take conversions, or a parameter that is no record)
    /// might, and is left to C++.
    priv fn _free_may_take(self, f: *FunctionDecl, receiver: *Type?) -> bool {
        var *ar? = dyn_cast_if_present<RecordType>(
            canon_unqual(self.tu.as_value(receiver)),
        )

        if f->generic_params.size() == 0 || ar == &null || unwrap!(ar)->decl == &null {
            return true
        }

        var *own? = NameLookup::representative(self.tu.pattern_of(unwrap!(ar)->decl))
        for var j: usize = 0; j < f->params.size(); ++j {
            var *p = f->params[j]
            var *pr? = if (!is_null_addr(p)) => (dyn_cast_if_present<RecordType>(
                           canon_unqual(self.tu.as_value(p->type_)),
                       ))
                       else => &null
            if pr == &null || unwrap!(pr)->decl == &null {
                return true
            }

            if NameLookup::representative(self.tu.pattern_of(unwrap!(pr)->decl)) == own
                || self._self_upcast(receiver, unwrap!(pr)) != &null {
                return true
            }
        }

        return false
    }

    /// Whether a call through const `receiver` is refused for want of a const
    /// method (_reject_const_dependent), without reporting: a caller that
    /// drops a candidate set none of which is viable keeps this one, so the
    /// refusal is reported at the definition instead of left to the instance.
    fn refuses_const_dependent(self,
                               members:  unsafe *[*Decl],
                               frees:    unsafe *[*Decl],
                               receiver: *Type?) -> bool {
        return self._dependent_foreign_receiver(receiver, members)
            && self._const_dependent_refusal(members, frees, receiver).size() > 0
    }

    /// A call through a const `receiver` that refuses (refuses_const_dependent):
    /// SC063E with one "is not const" note per candidate, true. False,
    /// reporting nothing, when it does not.
    priv fn _reject_const_dependent(self,
                                    members:    unsafe *[*Decl],
                                    frees:      unsafe *[*Decl],
                                    receiver:   *Type?,
                                    at:         SourceRange,
                                    const name: string) -> bool {
        var cs = self._const_dependent_refusal(members, frees, receiver)
        if cs.size() == 0 {
            return false
        }

        self._report_no_viable(&cs, at, name)
        return true
    }

    /// Why a method whose `self` is not const cannot take a const receiver.
    fn not_const_reason(self, f: *FunctionDecl) -> string {
        return f"'{self._callee_name(f)}' is not const; it cannot be called on a const object"
    }

    /// Why the `self` of `f` cannot take `receiver`, whose qualifiers it
    /// lacks.
    priv fn _self_reason(self, f: *FunctionDecl, receiver: *Type?) -> string {
        if canon_has_atomic(receiver) {
            return f"'{self._callee_name(f)}' may write through its 'self'; an atomic is loaded into a const value, which only a 'const self' takes"
        }

        return self.not_const_reason(f)
    }

    /// Why no atomic is passed as an `@inout` parameter of type `pt`.
    fn atomic_inout_reason(self, pt: *Type?) -> string {
        return f"an atomic cannot be passed as '@{LangAttrs::param_inout()} {self.tu.str(pt)}': the callee would read and write it as a plain value"
    }

    /// Argument `a`, marked with `&` or not, names an atomic place.
    priv fn _names_atomic(self, a: *ArgInfo) -> bool {
        return if (a->marked) => (canon_has_atomic(a->inner_ty))
               else => a->expr != &null && canon_has_atomic(unwrap!(a->expr)->type_)
    }

    /// Why argument `a` does not take the pointer `to` when `atomic` is all
    /// that differs, as the rest of a reason.
    priv fn _atomic_hint(self, a: *ArgInfo, to: *Type?) -> string {
        var why = self.tu.atomic_mismatch(a->ty, to)
        return if (why.size() > 0) => ("; " + why) else => ""
    }

    /// The name a candidate's diagnostics spell: an operator's symbol
    /// (`op +=`), since its name token is empty.
    priv fn _callee_name(self, f: *FunctionDecl) -> string {
        if f->is_operator {
            return "op " + OperatorFacts::symbol(f)
        }

        return self.tu.decl_name(f)
    }

    fn resolve_mixed(self,
                     members:      unsafe *[*Decl],
                     margs:        unsafe *[ArgInfo],
                     has_receiver: bool,
                     frees:        unsafe *[*Decl],
                     fargs:        unsafe *[ArgInfo],
                     at:           SourceRange,
                     const name:   string,
                     receiver:     *Type? = null,
                     defer:        bool = false,
                     qualifier:    *Type? = null) -> OvlResult {
        var out = OvlResult()
        // `receiver` carries the OBJECT's cv (a const object's method call
        // ranks on it, _judge_receiver); everything downstream of the
        // result wants the type the call was made through, unqualified.
        out.receiver = canon_unqual(receiver)

        // Whether the call resolves on a dependent C++ receiver is the
        // instance's question (below), except through a const object when
        // every candidate the primary template declares is a non-const
        // method: refused at the definition, as on a concrete instance. The
        // primary decides, as it does for member names (R025E); an explicit
        // specialization that adds a const overload is not consulted.
        if !defer
            && has_receiver
            && self._dependent_foreign_receiver(receiver, members)
            && self._reject_const_dependent(members, frees, receiver, at, name) {
            out.outcome = OvlOutcome::NoViable
            return out
        }

        if !defer && (self._any_dependent(margs) || self._any_dependent(fargs)) {
            out.outcome = OvlOutcome::Dependent
            return out
        }

        // A member of a C++ class template instance over a Kairo parameter
        // (`self.v[i]`, `self.v.size()` on a `vector<T>`): the pattern's
        // signatures are dependent (`operator[](size_type)` with size_type
        // `allocator_traits<A>::size_type`) and import as opaque types no
        // argument converts to. C++ resolves a call on a dependent object
        // per instantiation, and so does Kairo: Dependent, as for a
        // dependent argument. The concrete instance resolves as before.
        if !defer && self._dependent_foreign_receiver(receiver, members) {
            out.outcome = OvlOutcome::Dependent
            return out
        }

        var cs: [Candidate]
        self._collect(
            &cs,
            members,
            margs,
            has_receiver,
            receiver,
            false,
            defer,
            qualifier,
        )

        if fargs != &null {
            self._collect(&cs, frees, fargs, false, &null, true, defer)
        }

        self._hide(&cs)

        if cs.size() == 0 {
            self.sc->diag->report(
                DiagID::SC062E,
                at.start,
                f"'{name}' is not callable",
            ).first(at)->emit()
            out.outcome = OvlOutcome::Empty
            return out
        }

        self._requires_filter(&cs)
        self._prefer_unsupplied(&cs)
        if self._unsafe_axis(&cs, at, name) {
            out.outcome = OvlOutcome::NoViable
            return out
        }

        self._through = receiver
        var winners = self._winners(&cs, false, defer, margs, fargs)
        // Between C++ functions C++'s ranks decide. Where they leave a tie,
        // Kairo's own choice stands: its casts make the call unambiguous.
        if winners.size() > 0 && self._cxx_set(cs) {
            var by_cxx = self._winners(&cs, true, defer, margs, fargs)
            if by_cxx.size() == 1 {
                winners = by_cxx
            }
        }

        if winners.is_empty() {
            // An argument already diagnosed (poisoned) is no candidate's
            // fault: "no matching overload" for it only repeats that error.
            var any_poisoned = false
            if margs != &null {
                for var i: usize = 0; i < margs->size(); ++i {
                    if (*margs)[i].expr != &null && unwrap!((*margs)[i].expr)->is_poisoned() {
                        any_poisoned = true
                    }
                }
            }

            if fargs != &null {
                for var i: usize = 0; i < fargs->size(); ++i {
                    if (*fargs)[i].expr != &null && unwrap!((*fargs)[i].expr)->is_poisoned() {
                        any_poisoned = true
                    }
                }
            }

            if !any_poisoned {
                self._report_no_viable(&cs, at, name, margs, fargs)
            }

            out.outcome = OvlOutcome::NoViable
            return out
        }

        if defer && self._undecided(cs, winners) {
            out.outcome = OvlOutcome::Deferred
            return out
        }

        // Imported candidates whose viability waits on a generic body's
        // parameter: SFINAE may well split a tie of templates at every
        // instance (`on_default(x)` with `x: T`), and a non-template takes
        // a `: type` value only if the instance's type converts
        // (`cxx::std::abs(x)`), so neither is an ambiguity or a mismatch yet.
        // Dependent, as a dependent argument is: decided per instance.
        if self._instance_pending(cs, winners) {
            out.outcome = OvlOutcome::Dependent
            return out
        }

        // A tie in a generic body among candidates whose clauses test an
        // open parameter: the bounds decide nothing between them, and the
        // body is checked against its bounds, not per instance.
        if winners.size() > 1 && self._report_open_tie(&cs, &winners, at, name) {
            out.outcome = OvlOutcome::Ambiguous
            return out
        }

        // A tie kept by a conformance whose witness this file cannot use,
        // where the emitted C++ would still see it: the error is the
        // member's visibility or the missing import, named as such.
        if winners.size() > 1 {
            for var i: usize = 0; i < winners.size(); ++i {
                var *c = &cs[winners[i]]
                if c->generic
                    && c->f != &null
                    && !unwrap!(c->f)->is_imported()
                    && ConformanceChecking(self.sc).report_hidden_tie(
                        c->f,
                        &c->ded,
                        at,
                    ) {
                    out.outcome = OvlOutcome::Ambiguous
                    return out
                }
            }
        }

        if winners.size() > 1 {
            winners = self._branch_tiebreak(&cs, winners, receiver)
        }

        if winners.size() > 1 {
            self._report_ambiguous(&cs, &winners, margs, fargs, at, name)

            out.outcome = OvlOutcome::Ambiguous
            return out
        }

        var *w = &cs[winners[0]]
        // a deleted function takes part in overload resolution, and winning is
        // the error; clang decides an imported one, so only Kairo's are refused here
        if w->f != &null
            && unwrap!(w->f)->body_kind == FnBodyKind::Delete
            && !unwrap!(w->f)->is_imported() {
            self.sc->diag->report(
                DiagID::SC250E,
                at.start,
                f"'{name}' cannot be called: the selected overload is deleted",
            ).first(at)->note(
                DiagCode(DiagID::SC250N),
                unwrap!(w->f)->range.start,
                f"'{name}' is declared '= delete' here",
            )->child_first(unwrap!(w->f)->range)->emit()
            out.outcome = OvlOutcome::NoViable
            return out
        }

        if self._reject_unread_rival(
            &cs,
            w,
            if (w->free) => (fargs) else => margs,
            has_receiver && !w->free,
            if (!w->free) => (receiver) else => &null,
            if (!w->free) => (qualifier) else => &null,
            at,
            name,
        ) {
            out.outcome = OvlOutcome::NoViable
            return out
        }

        out.outcome    = OvlOutcome::Selected
        out.decl       = w->f
        out.overloaded = cs.size() > 1
        out.type_rival = self._type_rival(cs, w)
        out.inout_rivals = self._inout_rivals(
            cs,
            w,
            if (w->free) => (fargs) else => margs,
            has_receiver && !w->free,
        )

        out.arg_to_param   = w->arg_to_param.copy()
        out.pack_elems     = w->pack_elems.copy()
        out.via_free       = w->free
        out.receiver_bound = has_receiver && !w->free
        // `cs` dies at the return below and nothing reads `w->ded` before it.
        out.ded            = std::move(w->ded)
        out.inout_unmarked = w->inout_unmarked.copy()
        out.inout_params   = w->inout_params.copy()
        out.user_convs     = w->user_convs.copy()
        out.cxx_ret        = w->cxx_ret
        out.cxx_spec       = w->cxx_spec
        out.cxx_spec_set   = w->cxx_spec_set
        out.deref_dep      = w->deref_dep
        return out
    }

    /// The viable candidates whose worst argument ranks best (as C++ ranks
    /// it: `cxx`), cut down to those no other beats. Empty when none is viable.
    priv fn _winners(self,
                     cs:    *[Candidate],
                     cxx:   bool,
                     defer: bool,
                     margs: unsafe *[ArgInfo],
                     fargs: unsafe *[ArgInfo]) -> [usize] {
        var best: u8 = CAND_NO_VIABLE
        for var i: usize = 0; i < cs->size(); ++i {
            if (*cs)[i].viable() && self._worst(&(*cs)[i], cxx) < best {
                best = self._worst(&(*cs)[i], cxx)
            }
        }

        var winners: [usize]
        for var i: usize = 0; i < cs->size(); ++i {
            if (*cs)[i].viable() && self._worst(&(*cs)[i], cxx) == best {
                winners.push(i)
            }
        }

        // An assumed candidate's rank is a lower bound, so it can tie an
        // Exact winner at best and never beats one. Only at Exact: a firm
        // Converted winner could still tie an assumed one at the instance.
        if defer && winners.size() > 1 && best == 0 {
            var firm: [usize]
            for var i: usize = 0; i < winners.size(); ++i {
                if (*cs)[winners[i]].verdict() != Verdict::Assumed {
                    firm.push(winners[i])
                }
            }

            if firm.size() > 0 {
                winners = firm
            }
        }

        // A soft-rejected template (Verdict::SoftRejected) yields to any
        // winner clang did not reject: `make_unique<Cp>(4)` keeps the
        // single-object overload over the array ones, whose conditions the
        // stand-in for `Cp` answers truly. Alone, it stands: the concept a
        // Kairo record meets through its methods is not one a stand-in can.
        if winners.size() > 1 {
            var firm: [usize]
            for var i: usize = 0; i < winners.size(); ++i {
                if (*cs)[winners[i]].verdict() != Verdict::SoftRejected {
                    firm.push(winners[i])
                }
            }

            if firm.size() > 0 {
                winners = firm
            }
        }

        // One argument taken better and none worse is C++'s better function
        // ([over.match.best]), whatever the tiebreaks would say.
        if winners.size() > 1 {
            var better = self._tiebreak(
                cs,
                self._unbeaten(TieOrder::Arguments, cs, winners, margs, fargs),
                margs,
                fargs,
            )

            // of (T, i32?), (i32?, i32?) and (i32?, T) the first and the last
            // both beat the middle one and tie each other, then the tiebreaks
            // over all three pick the middle one
            winners = if (better.size() == 1) => (better)
                      else => self._tiebreak(cs, winners, margs, fargs)
        }

        return winners
    }

    /// SC517E, and true, when C++ would never call the winner `w`: a template
    /// _judge dropped for a parameter only C++ can read (Candidate::unread) is
    /// viable there and takes an argument better, and the best viable function
    /// takes none worse than another viable one ([over.match.best]). Judged
    /// again past that parameter, the template counts only when clang deduces
    /// it and converts every argument to it; anything less is no proof, and
    /// `w` stands. Neither is an enable_if clang decides only at the call, or
    /// an argument clang is shown otherwise than `w` is passed it: `&x`, a
    /// string literal, and a MOVE variable, an xvalue that `w` may borrow.
    priv fn _reject_unread_rival(self,
                                 cs:           *[Candidate],
                                 w:            *Candidate,
                                 args:         unsafe *[ArgInfo],
                                 has_receiver: bool,
                                 receiver:     *Type?,
                                 qualifier:    *Type?,
                                 at:           SourceRange,
                                 const name:   string) -> bool {
        if args == &null
            || w->f == &null
            || !unwrap!(w->f)->is_imported()
            || w->verdict() != Verdict::Viable {
            return false
        }

        for var i: usize = 0; i < cs->size(); ++i {
            var *c = &(*cs)[i]
            if c->unread == &null || c->free != w->free {
                continue
            }

            var r = Candidate()
            r.f       = c->f
            r.free    = c->free
            r.generic = true
            r.ded     = Deduction(self.sc, self.conv)
            if !self._bind_explicit(&r) {
                continue
            }

            self._past_unread = true
            self._judge(&r, args, has_receiver, receiver, qualifier)
            self._past_unread = false
            if r.viable() {
                self._enable_if(&r)
            }

            if r.verdict() != Verdict::Viable
                || r.enable_if != EnableIfState::None as u8
                    && r.enable_if != EnableIfState::Satisfied as u8 {
                continue
            }

            var better            = usize::MAX
            var as_passed         = true
            var every:    [usize]
            for var k: usize = 0; k < args->size(); ++k {
                var *a = &(*args)[k]
                if a->marked || a->pass_moves || self.tu.c_string_literal(a->expr) != &null {
                    as_passed = false
                }

                every.push(k)
                if better == usize::MAX && self._arg_order(&r.judged[k], &w->judged[k], true) > 0 {
                    better = k
                }
            }

            if better == usize::MAX || !as_passed {
                continue
            }

            r.clang_convs = std::move(every)
            self._clang_substitute(&r, args, has_receiver, true)
            if r.cxx_spec == &null || r.verdict() != Verdict::Viable {
                continue
            }

            self._report_unread_rival(w, &r, better, &(*args)[better], at, name)
            return true
        }

        return false
    }

    /// `r` takes argument `k` (`a`) better than the winner `w`. Which of the
    /// two C++ calls, or neither, depends on the parameter that is not read,
    /// so the text claims only that it is not `w`.
    priv fn _report_unread_rival(self,
                                 w:          *Candidate,
                                 r:          *Candidate,
                                 k:          usize,
                                 a:          *ArgInfo,
                                 at:         SourceRange,
                                 const name: string) {
        var b = self.sc->diag->report(
            DiagID::SC517E,
            at.start,
            f"C++ does not call the overload of '{name}' that this call selects: a template takes argument {k + 1} better",
        )

        b.first(a->range)
        var *p  = unwrap!(r->unread)
        var *rf = unwrap!(r->f)
        b.note(
            DiagCode(DiagID::SC517N),
            rf->range.start,
            f"this template is not callable from Kairo: only C++ knows its parameter type '{self.tu.str(unwrap!(p->type_)->canonical)}'",
        )->child_first(rf->range)

        var *wf = unwrap!(w->f)
        b.note(
            DiagCode(DiagID::SC517N),
            wf->range.start,
            f"the selected overload converts argument {k + 1} to '{self.tu.str(w->judged[k].target)}'",
        )->child_first(wf->range)

        b.note(
            at.start,
            "to call the selected overload, convert the arguments to its parameter types with 'as'; to call the template, call it from a C++ function in the header",
        )

        b.emit()
    }

    priv fn _worst(self, c: *Candidate, cxx: bool) -> u8 {
        return if (cxx) => (c->cxx_rank()) else => c->rank
    }

    /// Several viable candidates, all C++ functions, with nothing open: none
    /// waits for an instance or was removed by clang over a stand-in.
    priv fn _cxx_set(self, const cs: [Candidate]) -> bool {
        var n: usize = 0
        for var i: usize = 0; i < cs.size(); ++i {
            if !cs[i].viable() {
                continue
            }

            n += 1
            if !unwrap!(cs[i].f)->is_imported() || cs[i].verdict() != Verdict::Viable {
                return false
            }
        }

        return n > 1
    }

    /// `among` cut down by each tiebreak in turn, C++'s order.
    priv fn _tiebreak(self,
                      cs:          *[Candidate],
                      const among: [usize],
                      margs:       unsafe *[ArgInfo],
                      fargs:       unsafe *[ArgInfo]) -> [usize] {
        var winners = among.copy()

        // The orders between conversions, BEFORE the generic tiebreak for the
        // reason C++ orders them so ([over.match.best]: better conversion
        // sequences first, templates after).
        for by in CONVERSION_TIES {
            if winners.size() > 1 {
                winners = self._unbeaten(by, cs, winners, margs, fargs)
            }
        }

        // non-generic beats generic.
        if winners.size() > 1 {
            var nongen: [usize]
            for var i: usize = 0; i < winners.size(); ++i {
                if !self._is_generic(&(*cs)[winners[i]]) {
                    nongen.push(winners[i])
                }
            }

            if nongen.size() > 0 {
                winners = nongen
            }
        }

        if winners.size() > 1 {
            winners = self._partial_order(cs, winners)
        }

        // enable_if, clang's last tiebreak before the ambiguity: see
        // _enable_if_tiebreak.
        if winners.size() > 1 {
            winners = self._enable_if_tiebreak(cs, winners)
        }

        return winners
    }

    /// `unsafe` on a function is its own overload axis, orthogonal to the
    /// parameters. A call written directly after an `unsafe` prefix
    /// (`unsafe f(x)`, not `unsafe (f(x))`) takes the viable unsafe
    /// candidates when there are any, else the safe ones. A bare call takes
    /// the safe ones; when there are none it may take the unsafe ones only
    /// in unsafe scope (in_unsafe_scope), and outside it is an error,
    /// reported here, with true returned: the call has no winner. A bare
    /// call in unsafe scope that has both sides is the safe one, warned:
    /// with two candidates the choice must be written. A subscript is a
    /// call here: `unsafe v[i]` takes the unsafe `op []` or `op []=`. Any
    /// other operator syntax (`a + b`, no written call) never takes an
    /// unsafe operator, in any scope: only the explicit `unsafe a.op+(b)`
    /// does (_operator_axis).
    priv fn _unsafe_axis(self, cs: *[Candidate], at: SourceRange, const name: string) -> bool {
        if self.call_expr == &null {
            for var i: usize = 0; i < cs->size(); ++i {
                var *c = &(*cs)[i]
                if c->viable() && c->f != &null && unwrap!(c->f)->is_operator {
                    return self._operator_axis(cs, at)
                }
            }
        }

        var prefixed = self.call_expr != &null && self.call_expr == self.unsafe_target
        var safe                         = 0 as usize
        var unsafe_n                     = 0 as usize
        var first_unsafe: *FunctionDecl? = null
        for var i: usize = 0; i < cs->size(); ++i {
            var *c = &(*cs)[i]
            if !c->viable() || c->f == &null {
                continue
            }

            if unwrap!(c->f)->is_unsafe() {
                unsafe_n += 1
                if first_unsafe == &null {
                    first_unsafe = c->f
                }
            } else {
                safe += 1
            }
        }

        if unsafe_n == 0 || (safe == 0 && (prefixed || self.in_unsafe_scope())) {
            return false
        }

        // an explicit `x.op+(y)` names its callee by the operator
        var label = name.copy()
        if unwrap!(first_unsafe)->is_operator {
            label = "op " + OperatorFacts::symbol(unwrap!(first_unsafe))
        }

        // a receiver is typed with the place form and may settle on the read
        // form: both report under the read form's name, so once
        var *recv? = dyn_cast_if_present<SubscriptExpr>(self.call_expr)
        if recv != &null && recv->place_ctx == PlaceCtx::Recv as u8 {
            label = "op []"
        }

        if safe == 0 {
            var b = self.sc->diag->report(
                DiagID::SC467E,
                at.start,
                f"'{label}' is declared 'unsafe': the call must be prefixed with 'unsafe'",
            )

            b.first(at)
            if !self.soft_subscript {
                self._prefix_fixit(&b, at, "prefix the call with 'unsafe'")
            }

            for var i: usize = 0; i < cs->size(); ++i {
                var *c = &(*cs)[i]
                if c->viable() && c->f != &null && unwrap!(c->f)->is_unsafe() {
                    b.note(DiagCode(DiagID::SC467N), unwrap!(c->f)->range.start, "declared 'unsafe' here")
                }
            }

            b.emit()
            return true
        }

        // both sides viable: the prefix picks the unsafe side, its absence
        // the safe one
        for var i: usize = 0; i < cs->size(); ++i {
            var *c = &(*cs)[i]
            if !c->viable() || c->f == &null || unwrap!(c->f)->is_unsafe() == prefixed {
                continue
            }

            c->reject()
            c->reason = if (prefixed) => ("a safe overload; the call is prefixed 'unsafe'")
                        else => "an unsafe overload; only a call prefixed 'unsafe' selects it"
        }

        if !prefixed && self.in_unsafe_scope() {
            var w = self.sc->diag->report(
                DiagID::SC469W,
                at.start,
                f"'{label}' has a safe and an unsafe overload: this call selects the safe one; prefix it with 'unsafe' to select the unsafe one",
            )

            w.first(at)
            self._prefix_fixit(&w, at, "select the unsafe overload")

            w.note(
                DiagCode(DiagID::SC469N),
                unwrap!(first_unsafe)->range.start,
                "the unsafe overload is declared here",
            )

            w.emit()
        }

        return false
    }

    /// Operator syntax and unsafe operators: every viable unsafe operator
    /// is rejected. With no safe one left that is an error naming the
    /// explicit form, true returned: the operator has no winner.
    priv fn _operator_axis(self, cs: *[Candidate], at: SourceRange) -> bool {
        var safe                         = 0 as usize
        var first_unsafe: *FunctionDecl? = null
        for var i: usize = 0; i < cs->size(); ++i {
            var *c = &(*cs)[i]
            if !c->viable() || c->f == &null {
                continue
            }

            if !unwrap!(c->f)->is_unsafe() || !unwrap!(c->f)->is_operator {
                safe += 1
                continue
            }

            if first_unsafe == &null {
                first_unsafe = c->f
            }

            c->reject()
            c->reason = "an unsafe operator; operator syntax never selects it"
        }

        if first_unsafe == &null || safe > 0 {
            return false
        }

        var sym = OperatorFacts::symbol(unwrap!(first_unsafe))
        var b = self.sc->diag->report(
            DiagID::SC468E,
            at.start,
            f"'op {sym}' is declared 'unsafe': operator syntax never calls it, not even in unsafe scope; call it as 'unsafe x.op{sym}(...)'",
        )

        b.first(at)
        for var i: usize = 0; i < cs->size(); ++i {
            var *c = &(*cs)[i]
            if c->f != &null && unwrap!(c->f)->is_unsafe() && unwrap!(c->f)->is_operator {
                b.note(DiagCode(DiagID::SC468N), unwrap!(c->f)->range.start, "declared 'unsafe' here")
            }
        }

        b.emit()
        return true
    }

    /// The edit that prefixes the call or subscript at `at` with `unsafe`:
    /// in front of it, or around it when it is a chain's receiver
    /// (chain_receiver). None for any other operator or an implicit call,
    /// which have no call to prefix. A construction under `@create` or
    /// `@cxx::new` is prefixed where it is written: `@create unsafe T(x)`.
    priv fn _prefix_fixit(self, b: *DiagBuilder, at: SourceRange, const msg: string) {
        if self.call_expr == &null {
            return
        }

        if self.call_expr == self.chain_receiver {
            b->insert(at.start, "(unsafe ", msg)
            b->insert(at.end, ")", "close the parentheses")
            return
        }

        b->insert(at.start, "unsafe ", msg)
    }

    /// A bound or a default supplies a parameter only to a call that no
    /// candidate takes without it, so it never outranks or ties one.
    priv fn _prefer_unsupplied(self, cs: *[Candidate]) {
        var plain = false
        for var i: usize = 0; i < cs->size(); ++i {
            plain = plain || (*cs)[i].viable() && !(*cs)[i].supplied
        }

        if !plain {
            return
        }

        for var i: usize = 0; i < cs->size(); ++i {
            var *c = &(*cs)[i]
            if c->viable() && c->supplied {
                c->reject()
                c->reason = "a bound or a default gives a generic argument, so a candidate needing neither is taken"
            }
        }
    }

    /// A generic candidate whose `requires` clause is known false for its
    /// deduced arguments, or a member whose clause is known false for the
    /// instance it is called on, is not viable (requires.mdx: the clause is
    /// a compile-time gate), so overloads with complementary clauses never
    /// tie. Inline bounds are clause conjuncts (RequiresDesugar), so a
    /// failed `<T impl I>` counts the same, and so does a failed bound of
    /// the extension a member comes from. A clause that cannot be decided
    /// leaves the candidate viable. When the clause is the only thing
    /// standing against the one viable candidate it stays selected, and
    /// ConformanceChecking reports the clause at the instance; with
    /// several, each rejection is a note of the no-viable error.
    priv fn _requires_filter(self, cs: *[Candidate]) {
        if cs->size() < 2 {
            return
        }

        var fails: [usize]
        var whys:  [string]
        var held            = 0 as usize
        for var i: usize = 0; i < cs->size(); ++i {
            var *c = &(*cs)[i]
            if !c->viable() {
                continue
            }

            if c->f == &null || unwrap!(c->f)->is_imported() || c->verdict() != Verdict::Viable {
                held += 1
                continue
            }

            var cc   = ConformanceChecking(self.sc)
            var r    = ClauseFalse{}
            var what = "its 'requires' clause"
            if cc.clause_of(c->f) != &null
                && c->ded.is_complete(c->f)
                && (c->generic || self._at_known_instance(c)) {
                r = cc.clause_false(c->f, &c->ded)
            }

            // An extension's bounds are the candidate's too: a member of
            // `extend <T impl I> Box<T>` does not exist for a `Box<X>`
            // whose X is not an I.
            if !r.known {
                r    = cc.extension_clause_false(c->f, &c->ded)
                what = "the bound of its extension"
            }

            if !r.known {
                held += 1
                continue
            }

            fails.push(i)
            whys.push(f"{what} does not hold: {r.why}")
        }

        if fails.size() == 0 || (held == 0 && fails.size() == 1) {
            return
        }

        for var i: usize = 0; i < fails.size(); ++i {
            var *c = &(*cs)[fails[i]]
            c->reject()
            c->reason = whys[i].copy()
        }
    }

    /// [temp.func.order]: of `winners`, all generic and tied (a constructor
    /// whose record is inferred is generic over the record's parameters), the one more
    /// specialized than each of the others, or `winners` unchanged. Only
    /// candidates of one kind are ordered (all members or all free), over the
    /// parameters the call's arguments landed on; a pack or C `...` slot
    /// leaves the tie for the ambiguity diagnostic. Two candidates equally
    /// specialized are ordered by their constraints (_more_specialized).
    priv fn _partial_order(self, cs: *[Candidate], const winners: [usize]) -> [usize] {
        var *first = &(*cs)[(((winners)[0]))]
        for var i: usize = 0; i < winners.size(); ++i {
            var *c = &(*cs)[(((winners)[i]))]
            if !(c->generic || self._of_generic_extension(c->f) || self.infer_record != &null)
                || c->free != first->free {
                return winners.copy()
            }
        }

        for var i: usize = 0; i < winners.size(); ++i {
            var *a   = &(*cs)[(((winners)[i]))]
            var best = true
            for var j: usize = 0; j < winners.size(); ++j {
                if i == j {
                    continue
                }

                var *b = &(*cs)[(((winners)[j]))]
                if !self._more_specialized(a, b) {
                    best = false
                    break
                }
            }

            if best {
                var one: [usize]
                one.push((winners)[i])
                return one
            }
        }

        return winners.copy()
    }

    /// `c` is a template for the generic tiebreak: it has generic parameters
    /// of its own, or the construction infers its record's parameters and a
    /// parameter of `c` mentions them (`Sw(a: T)` of `class <T> Sw`, a
    /// template over T, against `Sw(a: string)`, which is not).
    priv fn _is_generic(self, c: *Candidate) -> bool {
        if c->generic {
            return true
        }

        if self.infer_record == &null || c->f == &null {
            return false
        }

        for var i: usize = 0; i < unwrap!(c->f)->params.size(); ++i {
            var *p = unwrap!(c->f)->params[i]
            if is_null_addr(p) || p->is_self || p->type_ == &null {
                continue
            }

            var *t? = unwrap!(p->type_)->canonical
            if t != &null && unwrap!(t)->is_dependent() {
                return true
            }
        }

        return false
    }

    /// `f` is a member of a generic extension (`extend <T> Box<T>`): a
    /// template in C++ through the extension's parameters, whether or not
    /// it declares its own.
    priv fn _of_generic_extension(self, f: *FunctionDecl?) -> bool {
        if f == &null {
            return false
        }

        var *ext? = decl_extension_of(f)
        return ext != &null && decl_generic_params(ext).size() > 0
    }

    /// Why the call `ded` binds cannot take `gap`'s default, "" when it can.
    /// C++ is never given the default, so the call writes every argument out.
    /// One that depends on its body's own parameters cannot (EmitIR,
    /// _spells_dep_args) beside a pack of `f`'s, or where an argument is the
    /// type of a pack's element.
    priv fn _default_unwritten(self,
                               f:   *FunctionDecl,
                               ded: *Deduction,
                               gap: *GenericParamDecl) -> string {
        var *ext?         = decl_extension_of(f)
        var none: [*Type]
        if (ext == &null || ded->bound_args(unwrap!(ext), &none)) && ded->bound_args(f, &none) {
            return ""
        }

        var name = self.sc->ctx->get_spelling(gap->name)
        var gps  = decl_generic_params(f)
        for var i: usize = 0; i < gps.size(); ++i {
            if is_null_addr(gps[i]) {
                continue
            }

            if gps[i]->is_pack {
                return f"in a generic body '{name}' takes no default beside the parameter pack '{self.sc->ctx->get_spelling(gps[i]->name)}'; write the arguments ahead of the pack, '{self.tu.decl_name(f)}<...>'"
            }

            var *b? = ded->lookup(f, gps[i]->index)
            if b != &null && pack_pattern(unwrap!(b)) != &null {
                return f"'{name}' takes no default where an argument is an element of a parameter pack"
            }
        }

        return ""
    }

    /// [temp.func.order]/2-6: `a` is more specialized than `b` when it is
    /// at least as specialized and `b` is not, or when each is at least as
    /// specialized as the other, their template heads are equivalent, and
    /// `a` is more constrained (ConformanceChecking::more_constrained):
    /// `requires T impl I` over no clause, `requires T impl I && T impl J`
    /// over `requires T impl I`. The emitted C++ heads carry the same
    /// clauses, so clang's own ordering picks the same candidate.
    priv fn _more_specialized(self, a: *Candidate, b: *Candidate) -> bool {
        if !self._as_specialized(a, b) {
            return false
        }

        if !self._as_specialized(b, a) {
            return true
        }

        if !self._equivalent_heads(a, b) || self._clause_open(a) || self._clause_open(b) {
            return false
        }

        return ConformanceChecking(self.sc).more_constrained(a->f, b->f)
    }

    /// `c`'s clause is not known to hold for its arguments
    /// (ConformanceChecking::clause_decided_true). Constraints order only
    /// candidates whose clauses are decided: C++ orders them after the
    /// clauses have admitted both, so one Kairo cannot decide (an open
    /// parameter, the `sizeof` of a class) may be false where C++ decides
    /// it, and C++ would call the other candidate. A tie this leaves in a
    /// generic body is _report_open_tie's.
    priv fn _clause_open(self, c: *Candidate) -> bool {
        if c->f == &null || unwrap!(c->f)->is_imported() {
            return true
        }

        return !ConformanceChecking(self.sc).clause_decided_true(c->f, &c->ded)
    }

    /// `a` and `b`, each at least as specialized as the other, have
    /// equivalent template parameter lists ([temp.over.link]/6): as many
    /// parameters, of the same kinds, and b's parameters deduce from a's
    /// parameter types position for position (`(x: T, y: U)` against `(x:
    /// U, y: T)` is not equivalent, so its constraints order nothing).
    priv fn _equivalent_heads(self, a: *Candidate, b: *Candidate) -> bool {
        var ga = unwrap!(a->f)->generic_params
        var gb = unwrap!(b->f)->generic_params
        if ga.size() != gb.size() || self._own_param_count(a) != self._own_param_count(b) {
            return false
        }

        for var k: usize = 0; k < ga.size(); ++k {
            if is_null_addr(ga[k]) || is_null_addr(gb[k]) {
                return false
            }

            if ga[k]->is_pack != gb[k]->is_pack || ga[k]->is_const_param != gb[k]->is_const_param {
                return false
            }
        }

        var pa = self._ordering_params(a)
        var pb = self._ordering_params(b)
        var d  = Deduction(self.sc, self.conv)
        for var k: usize = 0; k < pa.size() && k < pb.size(); ++k {
            if d.unify(
                self._ordering_type(pb[k]),
                self._ordering_type(pa[k]),
                false,
            ) != ImplicitRank::Exact {
                return false
            }
        }

        var *fa? = NameLookup::representative(a->f)

        for var k: usize = 0; k < gb.size(); ++k {
            var *x? = d.lookup(b->f, k as u32)
            if x == &null {
                x = d.lookup(NameLookup::representative(b->f), k as u32)
            }

            if x == &null {
                continue
            }

            var *g? = dyn_cast_if_present<GenericParamType>(canon_unqual(x))
            if g == &null || g->param_index != k as u32 || g->owner == &null {
                return false
            }

            if NameLookup::representative(g->owner) != fa {
                return false
            }
        }

        return true
    }

    /// `c`'s parameters other than its receiver, defaulted ones included:
    /// two function parameter lists of different lengths are not
    /// equivalent ([temp.over.link]), whatever the call passes.
    priv fn _own_param_count(self, c: *Candidate) -> usize {
        var n: usize = 0
        for var i: usize = 0; i < unwrap!(c->f)->params.size(); ++i {
            var *p = unwrap!(c->f)->params[i]
            if !is_null_addr(p) && !(p->is_self && !c->free) {
                n += 1
            }
        }

        return n
    }

    /// Whether `a` is at least as specialized as `b` ([temp.deduct.partial]):
    /// b's generic parameters deduce from a's parameter types, a's own
    /// generic parameters standing in as the unique types the rule asks for
    /// (a GenericParamType of a's is a type b can bind and never equals one
    /// of b's). References and top-level cv are stripped from both sides
    /// first, and no conversion is allowed: exact unification or nothing.
    priv fn _as_specialized(self, a: *Candidate, b: *Candidate) -> bool {
        // No argument lands on a parameter of either (`b.pick<i32>()`):
        // deduction compares nothing and succeeds both ways
        // ([temp.deduct.partial]/3), so the constraints decide.
        if a->arg_to_param.size() == 0 && b->arg_to_param.size() == 0 {
            return true
        }

        var pa = self._ordering_params(a)
        var pb = self._ordering_params(b)
        if pa.size() == 0 || pa.size() != pb.size() {
            return false
        }

        var d = Deduction(self.sc, self.conv)
        for var k: usize = 0; k < pa.size(); ++k {
            if d.unify(
                self._ordering_type(pb[k]),
                self._ordering_type(pa[k]),
                false,
            ) != ImplicitRank::Exact {
                return false
            }
        }

        return true
    }

    /// The parameter types `c`'s arguments landed on, in argument order;
    /// empty if one landed on a pack or C `...` tail, or a type is missing.
    priv fn _ordering_params(self, c: *Candidate) -> [*Type] {
        var params: [*ParamDecl]
        for var i: usize = 0; i < unwrap!(c->f)->params.size(); ++i {
            var *p = unwrap!(c->f)->params[i]
            if is_null_addr(p) {
                continue
            }

            if p->is_self && !c->free {
                continue
            }

            params.push(p)
        }

        var out: [*Type]
        for var i: usize = 0; i < c->arg_to_param.size(); ++i {
            var k = c->arg_to_param[i]
            if k >= params.size() {
                return Vector<*Type>()
            }

            var *p = params[(k)]
            if p->type_ == &null || unwrap!(p->type_)->canonical == &null {
                return Vector<*Type>()
            }

            out.push(unwrap!(unwrap!(p->type_)->canonical))
        }

        return out
    }

    /// [temp.deduct.partial]/5-7: a reference becomes its referee, then
    /// top-level cv goes.
    priv fn _ordering_type(self, t: *Type) -> *Type? {
        var *c = t
        if isa<CXXLValueRefType>(c) {
            c = cast<CXXLValueRefType>(c)->referee
        } else if isa<CXXRValueRefType>(c) {
            c = cast<CXXRValueRefType>(c)->referee
        }

        return canon_unqual(c)
    }

    /// Another candidate of `cs` takes a different type than the winner `w`
    /// at some parameter. The const and non-const `op []` take the same
    /// types, and leave the backend nothing to tie on an argument.
    priv fn _type_rival(self, const cs: [Candidate], w: *Candidate) -> bool {
        var *wf? = w->f
        if wf == &null {
            return false
        }

        for var i: usize = 0; i < cs.size(); ++i {
            var *rf? = cs[i].f
            if rf == &null || rf == wf {
                continue
            }

            for var k: usize = 0; k < wf->params.size() && k < rf->params.size(); ++k {
                var *wp = wf->params[k]
                var *rp = rf->params[k]
                if is_null_addr(wp) || is_null_addr(rp) || wp->is_self || rp->is_self {
                    continue
                }

                if wp->type_ == &null || rp->type_ == &null {
                    return true
                }

                if canon_unqual(unwrap!(wp->type_)->canonical) != canon_unqual(unwrap!(rp->type_)->canonical) {
                    return true
                }
            }
        }

        return false
    }

    /// OvlResult::inout_rivals for winner `w`, called with `args`, `bound` as
    /// receiver_bound. A rival is any candidate, viable or not (the missing
    /// marker may be the one reason), that takes the arguments the backend is
    /// given, every default written and a type pack's elements each its own,
    /// with Kairo's `@inout` where an unmarked one goes. A C++ `T&` is none:
    /// unmarked, it was ranked as C++ ranks it (cxx_lref_inout).
    priv fn _inout_rivals(self,
                          const cs: [Candidate],
                          w:        *Candidate,
                          args:     unsafe *[ArgInfo],
                          bound:    bool) -> u8 {
        var *wf? = w->f
        if wf == &null || args == &null {
            return 0
        }

        var ws:  usize = if (wf->is_method()) => (1) else => 0
        var pack       = usize::MAX
        for var k: usize = ws; k < wf->params.size(); ++k {
            if param_is_type_pack(wf->params[k]) {
                pack = k - ws
            }
        }

        var run: usize = 0
        for var i: usize = 0; pack != usize::MAX && i < w->arg_to_param.size(); ++i {
            run += if (w->arg_to_param[i] == ARG_PACK_TAIL) => (1) else => 0
        }

        var given = wf->params.size() - ws
        if pack != usize::MAX {
            given = given + run - 1
        }

        var out:  u8    = 0
        var elem: usize = 0
        for var i: usize = 0; i < args->size() && i < w->arg_to_param.size(); ++i {
            var *a = &(*args)[i]
            // `of`: the winner's place; `at`: the argument the backend sees
            var of = w->arg_to_param[i]
            var at = of
            if of == ARG_PACK_TAIL && pack != usize::MAX {
                of = pack
                at = pack + elem
                elem += 1
            } else if of >= wf->params.size() || !bound && of < ws {
                continue
            } else {
                of = if (bound) => (of) else => of - ws
                at = if (pack != usize::MAX && of > pack) => (of + run - 1) else => of
            }

            for var c: usize = 0; !a->marked && c < cs.size(); ++c {
                var *rf? = cs[c].f
                if rf != &null
                    && rf != wf
                    && !rf->is_imported()
                    && self._inout_takes(unwrap!(rf), at, given, a->ty) {
                    out = out | Expr::rival_bit(of)
                }
            }
        }

        return out
    }

    /// Kairo function `f` takes `given` arguments, the one at `at` by an
    /// `@inout` that a `t` could bind. Not when either is a record and they
    /// are neither one record, derived nor converted by C++; every doubt is a
    /// yes.
    priv fn _inout_takes(self, f: *FunctionDecl, at: usize, given: usize, t: *Type?) -> bool {
        var s:    usize = if (f->is_method()) => (1) else => 0
        var need: usize = 0
        var most: usize = 0
        for var k: usize = s; k < f->params.size(); ++k {
            var *p = f->params[k]
            need += if (p->default_val == &null && !p->is_pack) => (1) else => 0
            most = if (p->is_pack || most == usize::MAX) => (usize::MAX) else => most + 1
        }

        if given < need || given > most || at + s >= f->params.size() {
            return false
        }

        var *p = f->params[at + s]
        if p->mode != ParamMode::Inout {
            return false
        }

        // an imported call's `T&` result is the `T` place it names
        var *x? = if (p->type_ != &null) => (self.tu.as_value(unwrap!(p->type_)->canonical)) else => &null
        var *y? = self.tu.as_value(t)
        if x == &null || y == &null || x->is_dependent() || y->is_dependent() {
            return true
        }

        if !isa<RecordType>(x) && !isa<RecordType>(y) {
            return true
        }

        // an imported class converts itself, to a reference too
        if self.conv != &null && unwrap!(self.conv)->cxx_conversion_op(y, unwrap!(x)) != &null {
            return true
        }

        if !isa<RecordType>(x) || !isa<RecordType>(y) {
            return false
        }

        var *xd? = cast<RecordType>(unwrap!(x))->decl
        return xd == cast<RecordType>(unwrap!(y))->decl
            || isa_and_present<InterfaceDecl>(xd)
            || Substitution(self.sc).derives_from(y, x)
    }

    /// defer mode: whether `winners` leave the choice to the instance. A tie
    /// with an assumed candidate in it is not an ambiguity anyone can see
    /// yet. A lone assumed winner is a choice only when it is the ONLY viable
    /// candidate; otherwise the instance may rank it below another.
    priv fn _undecided(self, const cs: [Candidate], const winners: [usize]) -> bool {
        var any_assumed = false
        for var i: usize = 0; i < winners.size(); ++i {
            if (cs)[(((winners)[i]))].verdict() == Verdict::Assumed {
                any_assumed = true
            }
        }

        if !any_assumed {
            return false
        }

        if winners.size() > 1 {
            return true
        }

        var viable: usize = 0
        for var i: usize = 0; i < cs.size(); ++i {
            if (cs)[i].viable() {
                viable += 1
            }
        }

        return viable > 1
    }

    /// `winners` leave the choice to the instance (Verdict::InstanceDeferred):
    /// a non-template among them was not ranked on the deferred argument, so
    /// any instance may rank it differently, even alone (no conversion from
    /// the instance's type, at the instance); a tie of templates is one only
    /// when every winner waits.
    priv fn _instance_pending(self, const cs: [Candidate], const winners: [usize]) -> bool {
        var all = true
        for var i: usize = 0; i < winners.size(); ++i {
            var *c = &cs[winners[i]]
            if c->verdict() != Verdict::InstanceDeferred {
                all = false
            } else if !c->generic {
                return true
            }
        }

        return all && winners.size() > 1
    }

    /// `x` takes every argument at least as well as `y` and one better, by
    /// rank: CxxRank between two imported functions, Kairo's own otherwise,
    /// which orders no two conversions. A set of both kinds is compared pair
    /// by pair, so adding a Kairo overload changes nothing between two C++
    /// ones. An argument `y` takes better by a tiebreak between conversions
    /// (`f64` for `1.0`, `T&&` for a temporary) is not taken as well by `x`.
    ///
    /// The object of an operator is its first operand: a member is compared
    /// with a free operator on it too. Among members it decides nothing here,
    /// a base's method being the derived class's own (_ref_better).
    ///
    /// `x` must be a call that can be made (_surely_callable).
    priv fn _args_better(self,
                         x:     *Candidate,
                         y:     *Candidate,
                         margs: unsafe *[ArgInfo],
                         fargs: unsafe *[ArgInfo]) -> bool {
        var mixed = x->free != y->free
        var n     = self._operands(x, mixed)
        if n != self._operands(y, mixed) {
            return false
        }

        var cxx    = unwrap!(x->f)->is_imported() && unwrap!(y->f)->is_imported()
        var better = false
        for var k: usize = 0; k < n; ++k {
            var jx = self._operand(x, k, mixed)
            var jy = self._operand(y, k, mixed)
            // no whole-candidate tiebreak below compares these two
            if mixed && self._ref_prefers(&(*fargs)[k], jy.bind, jx.bind) {
                return false
            }

            var o = self._arg_order(&jx, &jy, cxx)
            if o < 0 {
                return false
            }

            better = better || o > 0
        }

        if !better || !self._surely_callable(x) {
            return false
        }

        for by in CONVERSION_TIES {
            if self._better(by, y, x, margs, fargs) {
                return false
            }
        }

        return true
    }

    /// How many operands `c` is compared on: its arguments, and for a member
    /// beside a free operator (`mixed`) the object ahead of them.
    priv fn _operands(self, c: *Candidate, mixed: bool) -> usize {
        return if (mixed && !c->free) => (c->judged.size() + 1) else => c->judged.size()
    }

    /// How `c` took operand `k` of _operands. An object reached as a base is
    /// unranked: only the class knows whether a using-declaration makes the
    /// method its own.
    priv fn _operand(self, c: *Candidate, k: usize, mixed: bool) -> ArgJudgment {
        if !mixed || c->free {
            return c->judged[k]
        }

        if k > 0 {
            return c->judged[k - 1]
        }

        var j = ArgJudgment{}
        j.bind = c->recv_bind
        j.rank = if (c->recv_own) => (CAND_EXACT) else => CAND_UNRANKED
        return j
    }

    /// One argument as `x` and as `y` took it: 1 `x` better, 0 alike, -1
    /// `y` better or not known. The best rank by value is as good as an
    /// unknown one, and an unknown one is as good as nothing.
    priv fn _arg_order(self, x: *ArgJudgment, y: *ArgJudgment, cxx: bool) -> i32 {
        if x->rank == CAND_UNRANKED {
            return -1
        }

        var rx = if (cxx) => (x->cxx as u8) else => x->rank
        if y->rank == CAND_UNRANKED {
            return if (rx == 0 && x->bind == RefBind::None) => (0) else => -1
        }

        var ry = if (cxx) => (y->cxx as u8) else => y->rank
        if rx == ry {
            return 0
        }

        return if (rx < ry) => (1) else => -1
    }

    /// `c` can be called at every instance, so it may beat another candidate
    /// however the tiebreaks would order the two: nothing in its judgment
    /// waits for an instance, its clauses are known to hold, it is not
    /// deleted, the use site may name it, and it can take each argument: none
    /// lacks the `&` it asks for or is an array it would copy.
    priv fn _surely_callable(self, c: *Candidate) -> bool {
        if c->verdict() != Verdict::Viable && c->verdict() != Verdict::SoftRejected {
            return false
        }

        if unwrap!(c->f)->body_kind == FnBodyKind::Delete
            || c->refuses_array
            || (self.call_syntax && !c->inout_unmarked.is_empty()) {
            return false
        }

        return unwrap!(c->f)->is_imported()
            || (!self._clause_open(c)
                && !AccessCheck(self.sc).refuses(
                    unwrap!(c->f),
                    self._through,
                    self.use_fn,
                    decl_is_ctor(c->f),
                ))
    }

    /// Argument `a` of `c` gives parameter `p`, ranked at `pt`, an array type
    /// that is refused on a deduced parameter: SC045E by value, SC413E for a
    /// runtime array.
    priv fn _refuses_array(self, c: *Candidate, a: *ArgInfo, p: *ParamDecl, pt: *Type?) -> bool {
        if a->lit != LitKind::List
            && !isa_and_present<FixedArrayType>(
                canon_unqual(self.tu.as_value(a->ty)),
            ) {
            return false
        }

        var *dt? = if (p->type_ != &null) => (unwrap!(p->type_)->canonical) else => &null
        if dt == &null || !(dt->is_dependent() || dt->in_generic_owner()) {
            return false
        }

        var *st? = c->ded.substitute(pt)
        return runtime_array_of(st) != &null || self.array_by_value(unwrap!(c->f), p, st)
    }

    /// `p`, a Kairo parameter whose declared type is generic, takes `pt`,
    /// a fixed array, by value: the case SC045E rejects on a declared
    /// `[T; N]`. A declared array type was reported at the declaration.
    fn array_by_value(self, f: *FunctionDecl, p: *ParamDecl, pt: *Type?) -> bool {
        if pt == &null || p->is_self || p->is_pack || p->is_const || p->mode != ParamMode::Value {
            return false
        }

        if decl_is_imported(unsafe (f as *Decl))
            || (!isa_and_present<FixedArrayType>(canon_unqual(pt))) {
            return false
        }

        var *dt? = if (p->type_ != &null) => (unwrap!(p->type_)->canonical) else => &null
        return dt != &null && !isa_and_present<FixedArrayType>(canon_unqual(dt))
    }

    /// The winners no other winner beats on `by`.
    priv fn _unbeaten(self,
                      by:            TieOrder,
                      cs:            *[Candidate],
                      const winners: [usize],
                      margs:         unsafe *[ArgInfo],
                      fargs:         unsafe *[ArgInfo]) -> [usize] {
        var keep: [usize]
        for var i: usize = 0; i < winners.size(); ++i {
            var *ci    = &(*cs)[winners[i]]
            var beaten = false
            for var j: usize = 0; j < winners.size() && !beaten; ++j {
                beaten = i != j && self._better(by, &(*cs)[winners[j]], ci, margs, fargs)
            }

            if !beaten {
                keep.push(winners[i])
            }
        }

        if keep.size() == 0 { // a strict order never beats everyone; defensive.
            return winners.copy()
        }

        return keep
    }

    /// `x` beats `y` on `by`.
    priv fn _better(self,
                    by:    TieOrder,
                    x:     *Candidate,
                    y:     *Candidate,
                    margs: unsafe *[ArgInfo],
                    fargs: unsafe *[ArgInfo]) -> bool {
        var unsafe *args = if (x->free) => (fargs) else => margs
        match by {
            case TieOrder::Arguments {
                return self._args_better(x, y, margs, fargs)
            } case TieOrder::Reference {
                return self._ref_better(x, y, args)
            } case TieOrder::Integer {
                return self._int_better(x, y)
            } case TieOrder::Pointer {
                return self._ptr_better(x, y, args)
            } default {
                return self._flit_better(x, y)
            }
        }
    }

    /// `x` beats `y` on reference kind: on no argument does `y` bind
    /// better, on at least one `x` does. The only "better" there is, and it
    /// applies only where BOTH bound at Exact ([over.ics.rank]/3.2.3, 3.2.6
    /// reduced): an rvalue argument prefers `T&&` to `const T&`, a non-const
    /// lvalue prefers `T&` to `const T&`. Nothing else is ordered: every
    /// other tie stays a tie, and ambiguity is still reported for it.
    ///
    /// Candidates from different argument lists (a member judged against the
    /// operands minus the receiver, a free function against all of them)
    /// are not position-aligned, so they never beat each other here.
    priv fn _ref_better(self, x: *Candidate, y: *Candidate, args: unsafe *[ArgInfo]) -> bool {
        if x->free != y->free {
            return false
        }

        if args == &null || x->judged.size() != args->size() || y->judged.size() != args->size() {
            return false
        }

        var better = false
        // The implicit object parameter, when both judged it: a non-const
        // object prefers `self` to `const self` exactly as a non-const
        // lvalue prefers `T&` to `const T&`: data() over data() const. The
        // object counts as an lvalue even when it is a temporary
        // ([over.match.funcs]/5).
        // A base's method counts as the derived class's here: it reaches the
        // object through the `using Base::m;` InterfaceEmitter writes, and
        // C++ types such a method's implicit object parameter as the
        // DERIVED class ([over.match.funcs]/4), so a non-const object
        // prefers a base's `self` to the derived class's `const self`.
        // With ref-qualifiers on both ([over.ics.rank]/3.2.3 excludes only
        // an implicit object of a method WITHOUT one), the object is what it
        // is: a temporary prefers `q() &&` to `q() const &`.
        if x->recv_bind != RefBind::None && y->recv_bind != RefBind::None {
            var ra = ArgInfo()
            ra.cat = Expr::ValueCategory::LValue
            if unwrap!(x->f)->ffi_ref_qualifier != 0 && unwrap!(y->f)->ffi_ref_qualifier != 0 {
                ra.cat = self.recv_cat
            }

            ra.is_const = x->recv_const
            if x->recv_quals != y->recv_quals {
                // Different cv: both bind the object, so each covers the
                // object's cv (_judge_receiver), and the less qualified one
                // is better ([over.ics.rank]/3.2.6): data() over data()
                // const for a plain object. recv_bind sees only const: read
                // alone it tied std::atomic's `load() const` and `load()
                // const volatile`, and picked `m() volatile` over `m()
                // const`, which C++ calls ambiguous. Neither a subset of the
                // other stays a tie.
                var xq = x->recv_quals
                var yq = y->recv_quals
                if (xq & ~yq) == 0 {
                    better = true
                } else if (yq & ~xq) == 0 {
                    return false
                }
            } else if self._ref_prefers(&ra, x->recv_bind, y->recv_bind) {
                better = true
            } else if self._ref_prefers(&ra, y->recv_bind, x->recv_bind) {
                return false
            }
        }

        for var k: usize = 0; k < args->size(); ++k {
            var *a = &(*args)[k]
            if self._ref_prefers(a, x->judged[k].bind, y->judged[k].bind) {
                better = true
                continue
            }

            if self._ref_prefers(a, y->judged[k].bind, x->judged[k].bind) {
                return false
            }
        }

        return better
    }

    /// `x` beats `y` on integer spelling: on no argument does `y` bind
    /// its natural C type where `x` binds an alias, on at least one the
    /// reverse. Kairo maps C integers by width, so an i32 is EXACT against
    /// both `int` and, on LLP64, `long`; to C++ only `int` is identity and
    /// `long` is an integral conversion ([over.ics.rank]/4). Without this,
    /// `std::cout << x` with x: i32 tied `operator<<(int)` and
    /// `operator<<(long)` on Windows. Only typed arguments: an untyped
    /// literal ties every integer overload on purpose (§5), and still does.
    /// A typed f64 is judged the same way against `double` and a binary64
    /// `long double`. Same alignment rule as _ref_better.
    priv fn _int_better(self, x: *Candidate, y: *Candidate) -> bool {
        if x->free != y->free {
            return false
        }

        if x->judged.size() != y->judged.size() {
            return false
        }

        var better = false
        for var k: usize = 0; k < x->judged.size(); ++k {
            if x->judged[k].int_kind == ExactFit::Natural
                && y->judged[k].int_kind == ExactFit::Alias {
                better = true
                continue
            }

            if x->judged[k].int_kind == ExactFit::Alias
                && y->judged[k].int_kind == ExactFit::Natural {
                return false
            }
        }

        return better
    }

    /// An imported function whose enable_if condition is false is no
    /// candidate, as in clang (CheckEnableIf). A condition only clang can
    /// decide, one naming a parameter, leaves the candidate viable.
    priv fn _enable_if(self, c: *Candidate) {
        var why   = ""
        var state = ForeignInstantiate::decl_enable_if(unwrap!(c->f), &why)

        c->enable_if = state
        if state != EnableIfState::Failed as u8 {
            return
        }

        c->reject()
        c->reason = if why.size() > 0 => f"its enable_if condition is false: {why}"
                    else => "its enable_if condition is false"
    }

    /// Of tied winners, those whose enable_if conditions all hold, when any
    /// do and some others have no enable_if at all: clang's
    /// compareEnableIfAttrs makes a function with enable_if attributes
    /// better than one without, so libc++'s `_LIBCPP_PREFERRED_OVERLOAD`
    /// `memchr` (`enable_if(true, "")`) beats the C library's. A winner
    /// whose condition clang decides only at the call is neither preferred
    /// nor dropped, and two winners that both have conditions stay tied:
    /// clang orders those by comparing the conditions, which Kairo does not.
    priv fn _enable_if_tiebreak(self, cs: *[Candidate], const winners: [usize]) -> [usize] {
        var held: [usize]
        var none          = false
        for var i: usize = 0; i < winners.size(); ++i {
            var st = (*cs)[winners[i]].enable_if
            if st == EnableIfState::Satisfied as u8 {
                held.push(winners[i])
            } else if st == EnableIfState::None as u8 {
                none = true
            } else {
                return winners.copy()
            }
        }

        if held.size() == 0 || !none {
            return winners.copy()
        }

        return held
    }

    /// `x` beats `y` on the pointer conversions both make at the Converted
    /// rank: on no argument is `x`'s worse, on at least one it is better
    /// (_ptr_order). Same alignment rule as _ref_better.
    priv fn _ptr_better(self, x: *Candidate, y: *Candidate, args: unsafe *[ArgInfo]) -> bool {
        if x->free != y->free {
            return false
        }

        if x->judged.size() != y->judged.size() {
            return false
        }

        var aligned = args != &null && args->size() == x->judged.size()
        var better  = false
        for var k: usize = 0; k < x->judged.size(); ++k {
            var a: *ArgInfo? = null
            if aligned {
                a = &(*args)[k]
            }

            var o = self._ptr_order(x->judged[k].target, y->judged[k].target, a)
            if o < 0 {
                return false
            }

            if o > 0 {
                better = true
            }
        }

        return better
    }

    /// How a pointer argument `a` converted to `tx` compares with the same
    /// argument converted to `ty`: 1 better, -1 worse, 0 unordered. Three
    /// orderings of [over.ics.rank], each between conversions Kairo ranks
    /// alike:
    ///
    /// - Function pointers (3.2.1): `@unwind(never) unsafe fn` beats
    ///   `unsafe fn` for an argument that reaches both, a function that
    ///   cannot unwind. C++ takes its `noexcept` parameter for it, so the
    ///   other choice would run another function than the one checked. An
    ///   argument that is no raw pointer (`&null`) orders only two types of
    ///   one signature. An `@unwind(never)` pointer converts to `unsafe fn`
    ///   and to a `fn` value, where a plain one is exact at the first: the
    ///   raw type beats the value for it too.
    /// - Pointee cv (3.2.1): `*B` beats `*const B`, the first a subsequence
    ///   of the second plus a qualification conversion. A derived pointer
    ///   reaches both, so `cast(p)` with `cast(*Stmt)` beside `cast(*const
    ///   Stmt)` was SC064E for every derived `p`. Only pointers to the same
    ///   unqualified type: a different pointee is a different conversion.
    /// - To void (4.4.2): a pointer to a non-void type converted to a
    ///   pointer to void is worse than the same converted to any other
    ///   pointer: `ss << f.rdbuf()` takes basic_ostream's `operator<<(
    ///   basic_streambuf*)` over its `operator<<(const void*)`. Only for an
    ///   argument known to be such a pointer (`a`; null when unknown), as
    ///   clang has it: `&null` reaches both alike.
    priv fn _ptr_order(self, tx_in: *Type?, ty_in: *Type?, a: *ArgInfo?) -> i32 {
        var *tx? = tx_in
        var *ty? = ty_in
        if tx == &null || ty == &null || tx == ty {
            return 0
        }

        // `*B?` beside `*const B?` orders as `*B` beside `*const B`:
        // the null is carried alike, the pointee's cv is what
        // differs. Only when both are nullable: a `*B` beside a
        // `*const B?` differs in more than the qualification.
        if isa_and_present<NullableType>(canon_unqual(tx))
            && isa_and_present<NullableType>(canon_unqual(ty)) {
            tx = self.tu.strip_nullable(canon_unqual(tx))
            ty = self.tu.strip_nullable(canon_unqual(ty))
            if tx == &null || ty == &null || tx == ty {
                return 0
            }
        }

        var *fx? = dyn_cast_if_present<FunctionPointerType>(canon_unqual(tx))
        var *fy? = dyn_cast_if_present<FunctionPointerType>(canon_unqual(ty))
        if fx != &null && fy != &null {
            var at: *Type? = null
            if a != &null && unwrap!(a)->ty != &null {
                at = canon_unqual(
                    self.tu.strip_nullable(self.tu.as_value(unwrap!(a)->ty)),
                )
            }

            var *fa? = dyn_cast_if_present<FunctionPointerType>(at)
            var raw  = fa != &null && fa->is_raw
            if fa != &null && fa->is_noexcept && fx->is_raw != fy->is_raw {
                return if (fx->is_raw) => (1) else => -1
            }

            if fx->is_noexcept != fy->is_noexcept {
                var never  = fx->is_noexcept
                var *may?  = if (never) => (ty) else => tx
                var *held? = if (never) => (tx) else => ty
                if !raw
                    && self.sc->types->fn_with_raw(
                        canon_unqual(may),
                        true,
                        true,
                    ) != canon_unqual(held) {
                    return 0
                }

                return if (never) => (1) else => -1
            }

            return 0
        }

        var *px? = dyn_cast_if_present<PointerType>(canon_unqual(tx))
        var *py? = dyn_cast_if_present<PointerType>(canon_unqual(ty))
        if px == &null || py == &null || is_null_addr(px->pointee) || is_null_addr(py->pointee) {
            return 0
        }

        var vx = self.tu.is_void(canon_unqual(px->pointee))
        var vy = self.tu.is_void(canon_unqual(py->pointee))
        if vx != vy {
            var at: *Type? = null
            if a != &null && unwrap!(a)->ty != &null {
                at = canon_unqual(self.tu.as_value(unwrap!(a)->ty))
            }

            var *pa? = dyn_cast_if_present<PointerType>(at)
            if pa == &null
                || is_null_addr(pa->pointee)
                || self.tu.is_void(canon_unqual(pa->pointee)) {
                return 0
            }

            return if (vy) => (1) else => -1
        }

        if px->is_unsafe_ptr != py->is_unsafe_ptr {
            return 0
        }

        if canon_unqual(px->pointee) != canon_unqual(py->pointee) {
            return 0
        }

        var qx = canon_quals(px->pointee)
        var qy = canon_quals(py->pointee)
        if qx == qy {
            return 0
        }

        if quals_fit(px->pointee, py->pointee) {
            return 1
        }

        if quals_fit(py->pointee, px->pointee) {
            return -1
        }

        return 0
    }

    /// `x` beats `y` on untyped float literals: on no argument does `y`
    /// bind f64 where `x` binds another float, on at least one the
    /// reverse. Kairo's literal takes any float it is given (§5), so both
    /// rank Exact; C++'s `16.0` is a double, an identity to `double` and a
    /// conversion to `float` / `long double`, which is how `std::sqrt(16.0)`
    /// picks one of libc++'s three overloads. Integer literals are
    /// left alone: C++ converts an int to every float alike, and ties there
    /// too. Same alignment rule as _int_better.
    priv fn _flit_better(self, x: *Candidate, y: *Candidate) -> bool {
        if x->free != y->free {
            return false
        }

        if x->judged.size() != y->judged.size() {
            return false
        }

        var better = false
        for var k: usize = 0; k < x->judged.size(); ++k {
            if x->judged[k].flit_kind == ExactFit::Natural
                && y->judged[k].flit_kind == ExactFit::Alias {
                better = true
                continue
            }

            if x->judged[k].flit_kind == ExactFit::Alias
                && y->judged[k].flit_kind == ExactFit::Natural {
                return false
            }
        }

        return better
    }

    /// ArgJudgment::flit_kind code for float literal `a` ranked Exact
    /// against `pt`, read through a reference and a nullable as
    /// _rank_literal_arg reads it: Natural the float the literal takes with
    /// no expected type (f64 unless it does not fit there). For an imported
    /// candidate (`cxx`) Natural is f64 always: to C++ the literal is a
    /// double whatever its value. `alias`: the parameter is a binary64
    /// `long double` (ParamDecl::cxx_float_alias), an f64 that is not C++'s
    /// `double`, so never Natural. A dependent parameter is not judged: what
    /// the literal deduces there is the generic tiebreak's business, not
    /// this one's.
    priv fn _flit_code(self, a: *ArgInfo, pt: *Type?, cxx: bool, alias: bool) -> ExactFit {
        if pt == &null || pt->is_dependent() {
            return ExactFit::Unjudged
        }

        var *t? = pt
        if isa<CXXLValueRefType>(t) {
            t = cast<CXXLValueRefType>(t)->referee
        } else if isa<CXXRValueRefType>(t) {
            t = cast<CXXRValueRefType>(t)->referee
        }

        t = canon_unqual(self.tu.strip_nullable(canon_unqual(t)))
        if t == &null || !self.tu.is_float(t) {
            return ExactFit::Unjudged
        }

        var natural = if (cxx) => (BuiltinKind::F64)
                      else => untyped_float_kind(self.sc->ctx, a->lit_text)
        return if ((!alias) && self.tu.kind_of(t) == natural) => (ExactFit::Natural)
               else => ExactFit::Alias
    }

    /// ArgJudgment::flit_kind code for int literal `a` ranked Exact against
    /// `pt`, parameter `p` of an imported function: Natural the literal's own C
    /// type, Alias any other type (a conversion to C++). Dependent: not judged,
    /// the identity.
    ///
    /// A C macro has the type it was defined with. A plain literal is an
    /// `int` (i32 spelled `int`, not LLP64's `long` alias), past it a `long`,
    /// or `long long` where `long` is 32 bits. From 2^31 to 2^32 - 1 a hex one
    /// is an `unsigned`, and `-2147483648` is a `long`: C++ negates the long.
    priv fn _ilit_code(self, a: *ArgInfo, pt: *Type?, p: *ParamDecl) -> ExactFit {
        if pt == &null || pt->is_dependent() {
            return ExactFit::Unjudged
        }

        var *t? = pt
        if isa<CXXLValueRefType>(t) {
            t = cast<CXXLValueRefType>(t)->referee
        } else if isa<CXXRValueRefType>(t) {
            t = cast<CXXRValueRefType>(t)->referee
        }

        t = canon_unqual(self.tu.strip_nullable(canon_unqual(t)))
        if t == &null || t->is_dependent() {
            return ExactFit::Unjudged
        }

        var nat   = BuiltinKind::I32
        var alias = a->lit_nat_alias
        if a->lit_nat != 255 {
            nat = a->lit_nat as BuiltinKind
        } else {
            nat = self.tu.kind_of(self._literal_default(a, pt))
            if !a->lit_big && a->lit_hi == 0 && a->lit_lo >> 31 == 1 {
                if !a->lit_based {
                    nat = BuiltinKind::I64
                } else if !a->lit_neg { // a negated one is written exactly typed.
                    nat = BuiltinKind::U32
                }
            }

            // Darwin's `long` is the alias of its `long long` i64.
            alias = (nat == BuiltinKind::I64 || nat == BuiltinKind::U64)
                && self.tu.pointer_width() == 64
                && !self.tu.size_is_fixed(nat == BuiltinKind::I64)
        }

        return if (p->cxx_int_alias == alias && self.tu.kind_of(t) == nat) => (ExactFit::Natural)
               else => ExactFit::Alias
    }

    /// The raw function type of argument `a`, or null
    priv fn _raw_fn_arg(self, a: *ArgInfo) -> *FunctionPointerType? {
        if a->lit != LitKind::None || a->ty == &null {
            return &null
        }

        var *t? = dyn_cast_if_present<FunctionPointerType>(
            canon_unqual(self.tu.strip_nullable(self.tu.as_value(a->ty))),
        )

        return if (t != &null && t->is_raw) => (t) else => &null
    }

    /// How the function pointer `a`, of type `t`, fits parameter `p` of an
    /// imported function. A header's pointer is a plain `unsafe fn` whether or
    /// not it is `noexcept`, so two C++ overloads can have one Kairo type. To
    /// C++ a `noexcept` pointer is the identity at a `noexcept` parameter and
    /// a conversion at a plain one, and a plain pointer has no way to a
    /// `noexcept` one: Kairo takes it there only when nothing else does. A
    /// parameter `T` is deduced as the argument is
    priv fn _noexcept_fit(self, a: *ArgInfo, t: *FunctionPointerType, p: *ParamDecl) -> ExactFit {
        var *pt? = if (p->type_ != &null) => (unwrap!(p->type_)->canonical) else => &null
        if !isa_and_present<FunctionPointerType>(
            canon_unqual(self.tu.strip_nullable(self.tu.as_value(pt))),
        ) {
            return ExactFit::Unjudged
        }

        return if (unwrap!(self.conv)->cxx_noexcept_value(a->expr, t) == p->cxx_noexcept_fn) => (ExactFit::Natural)
               else => ExactFit::Alias
    }

    /// ArgJudgment::cxx for argument `a` at parameter `p` of an imported
    /// function, from what the rest of `j` recorded: where Kairo's rank and
    /// C++'s differ, int_kind and flit_kind already hold C++'s answer.
    priv fn _cxx_rank(self, j: *ArgJudgment, a: *ArgInfo, p: *ParamDecl) -> CxxRank {
        if j->int_kind == ExactFit::Alias || j->flit_kind == ExactFit::Alias {
            return CxxRank::Conversion
        }

        if j->rank == CAND_EXACT || j->int_kind == ExactFit::Natural {
            return CxxRank::Identity
        }

        var *from? = self.tu.as_value(a->ty)
        var *to?   = self.tu.as_value(j->target)
        if a->lit != LitKind::None || from == &null || to == &null {
            return CxxRank::Conversion
        }

        if unwrap!(self.conv)->qualification(from, to) {
            return CxxRank::Qualification
        }

        // `long` where it is as wide as `int` is no promotion, nor is a
        // `long double` as wide as `double`.
        if !p->cxx_int_alias && !p->cxx_float_alias && unwrap!(self.conv)->cxx_promotes(from, to) {
            return CxxRank::Promotion
        }

        return CxxRank::Conversion
    }

    /// `Base::Base(self, other)` in a derived `@copy`/`@move` constructor:
    /// the transfer constructor's source parameter is a reference in C++
    /// (`const Base&`, `Base&&`), so the derived object binds by
    /// derived-to-base conversion, the copy of just the base part C++'s own
    /// implicit transfer constructor makes. Only on a constructor called by
    /// name (no receiver), and only for an argument of a class strictly
    /// derived from the parameter's: an ordinary `Base(d)` is still not a
    /// slicing copy, and a Base argument ranks as it always did.
    priv fn _transfer_upcast(self,
                             f:            *FunctionDecl,
                             p:            *ParamDecl,
                             a:            *ArgInfo,
                             pt:           *Type?,
                             has_receiver: bool) -> bool {
        if has_receiver || f->transfer == TransferKind::NotTransfer || !f->is_method() {
            return false
        }

        if a->ty == &null || a->lit != LitKind::None || pt == &null || pt->is_dependent() {
            return false
        }

        var first: *ParamDecl? = null
        for var i: usize = 0; i < f->params.size(); ++i {
            if !is_null_addr(f->params[i]) && !f->params[i]->is_self {
                first = f->params[i]
                break
            }
        }

        if first != p {
            return false
        }

        var *av? = canon_unqual(self.tu.as_value(a->ty))
        var *pv? = canon_unqual(pt)
        if av == &null || pv == &null || av == pv {
            return false
        }

        return Substitution(self.sc).derives_from(av, pv)
    }

    /// The proper base of record `a` that is an instance of the pattern
    /// the dependent `self` type `pt` names, read through `a`'s
    /// arguments as Substitution::derives_from reads them; null if none.
    priv fn _self_upcast(self, a: *Type?, pt: *Type?) -> *Type? {
        var *pr? = dyn_cast_if_present<RecordType>(canon_unqual(pt))
        var *ar? = dyn_cast_if_present<RecordType>(
            canon_unqual(self.tu.as_value(a)),
        )

        if pr == &null || ar == &null || pr->decl == &null || ar->decl == &null {
            return &null
        }

        var *want? = NameLookup::representative(self.tu.pattern_of(pr->decl))

        if NameLookup::representative(self.tu.pattern_of(ar->decl)) == want {
            return &null
        }

        return Substitution(self.sc).base_instance(ar, want)
    }

    /// Drop every member candidate a method of a class derived from its own
    /// overrides or hides: one with the same parameter types and the same
    /// `self` constness ([namespace.udecl]/14). MemberLookup MERGES a base's
    /// members with the derived class's (Compiler/Spec/Generics.md#partial-selection), which is C++'s
    /// lookup with a `using Base::m;` in the derived class: the
    /// declaration InterfaceEmitter writes for every shared name, and
    /// under a using-declaration a same-signature member of the derived
    /// class hides the base's rather than conflicting with it. Without this
    /// `d.k()` on an `override fn k` was SC064E "ambiguous" between D::k
    /// and A::k, and so was any same-name method, on the derived type.
    /// Different signatures stay and rank as usual: C++ keeps them too.
    /// Free candidates, and two methods of unrelated classes (two bases of
    /// a multiple-inheritance class: C++ calls that ambiguous too), are
    /// never compared.
    priv fn _hide(self, cs: *[Candidate]) {
        for var i: usize = 0; i < cs->size(); ++i {
            var *y = &(*cs)[i]
            if !y->viable() || y->free {
                continue
            }

            var *oy? = self._method_owner(y->f)
            if oy == &null {
                continue
            }

            for var j: usize = 0; j < cs->size(); ++j {
                if i == j {
                    continue
                }

                var *x = &(*cs)[j]
                if x->free {
                    continue
                }

                var *ox? = self._method_owner(x->f)
                if ox == &null || ox == oy {
                    continue
                }

                var seen: [*Decl]
                if !self._class_derives(ox, oy, &seen, 0) {
                    continue
                }

                if !self._same_signature(x, y) {
                    continue
                }

                y->reject()
                y->reason = f"hidden by '{self.tu.decl_name(ox)}::{self.tu.decl_name(x->f)}', which takes the same parameters"
                break
            }
        }
    }

    /// `x` and `y` take the same parameters after `self`, in the same
    /// modes, and the same `self` constness. A parameter that names a
    /// generic one of its record reads through what the call deduced
    /// (`GB<i32>`'s `h(self, t: T)` is `h(self, t: i32)`); one that stays
    /// dependent never matches.
    priv fn _same_signature(self, x: *Candidate, y: *Candidate) -> bool {
        var *fx? = x->f
        var *fy? = y->f
        if unwrap!(fx)->generic_params.size() > 0 || unwrap!(fy)->generic_params.size() > 0 {
            return false
        }

        if unwrap!(fx)->is_method() != unwrap!(fy)->is_method() {
            return false
        }

        // two sides of the unsafe axis are two entities: neither hides
        if unwrap!(fx)->is_unsafe() != unwrap!(fy)->is_unsafe() {
            return false
        }

        if unwrap!(fx)->is_method() && self._self_const(unwrap!(fx)) != self._self_const(unwrap!(fy)) {
            return false
        }

        var px: [*ParamDecl]
        var py: [*ParamDecl]
        for var i: usize = 0; i < unwrap!(fx)->params.size(); ++i {
            if !is_null_addr(unwrap!(fx)->params[i]) && !unwrap!(fx)->params[i]->is_self {
                px.push(unwrap!(fx)->params[i])
            }
        }

        for var i: usize = 0; i < unwrap!(fy)->params.size(); ++i {
            if !is_null_addr(unwrap!(fy)->params[i]) && !unwrap!(fy)->params[i]->is_self {
                py.push(unwrap!(fy)->params[i])
            }
        }

        if px.size() != py.size() {
            return false
        }

        // Kairo's own functions do not say it, so one hides both of a header's
        var cxx = decl_is_imported(fx) && decl_is_imported(fy)
        for var i: usize = 0; i < px.size(); ++i {
            if self._sig_mode(unwrap!(fx), px[i]) != self._sig_mode(unwrap!(fy), py[i])
                || px[i]->is_pack != py[i]->is_pack
                || cxx && px[i]->cxx_noexcept_fn != py[i]->cxx_noexcept_fn {
                return false
            }

            var *tx? = self._sig_type(x, px[i])
            var *ty? = self._sig_type(y, py[i])
            if tx == &null || ty == &null || tx != ty {
                return false
            }
        }

        return true
    }

    /// `const self`: the receiver's own canonical carries the const.
    priv fn _self_const(self, f: *FunctionDecl) -> bool {
        var *p = f->params[0]
        if is_null_addr(p) || p->type_ == &null || unwrap!(p->type_)->canonical == &null {
            return false
        }

        return (canon_quals(unwrap!(p->type_)->canonical) & QUAL_CONST) != 0
    }

    /// A C++ reference parameter is the mode a Kairo override spells it with
    /// (`const lo: T` for `const T&`, `@inout x: T` for `T&`, `@move x: T`
    /// for `T&&`): imported parameters carry the reference in their TYPE and
    /// leave the mode Value. Without this a Kairo `override` of
    /// `BeginSourceFile(const LangOptions&, ...)` never hid the base's
    /// virtual, and every call on the derived type was SC064E.
    priv fn _sig_mode(self, f: *FunctionDecl, p: *ParamDecl) -> ParamMode {
        if !f->is_imported() || p->type_ == &null || unwrap!(p->type_)->canonical == &null {
            return p->mode
        }

        var *c? = canon_unqual(unwrap!(p->type_)->canonical)
        if c == &null {
            return p->mode
        }

        if isa<CXXRValueRefType>(c) {
            return ParamMode::Move
        }

        if isa<CXXLValueRefType>(c) {
            var *r = cast<CXXLValueRefType>(c)->referee
            if !is_null_addr(r) && (canon_quals(r) & QUAL_CONST) == 0 {
                return ParamMode::Inout
            }
        }

        return p->mode
    }

    priv fn _sig_type(self, c: *Candidate, p: *ParamDecl) -> *Type? {
        if p->type_ == &null || unwrap!(p->type_)->canonical == &null {
            return &null
        }

        var *t? = canon_unqual(unwrap!(p->type_)->canonical)
        // The reference itself is the mode (see _sig_mode); the referee is
        // the type, as the Kairo spelling gives it.
        if unwrap!(c->f)->is_imported() && t != &null {
            if isa<CXXLValueRefType>(t) {
                t = cast<CXXLValueRefType>(t)->referee
            } else if isa<CXXRValueRefType>(t) {
                t = cast<CXXRValueRefType>(t)->referee
            }

            if t != &null {
                t = canon_unqual(t)
            }
        }

        if t != &null && t->is_dependent() {
            t = c->ded.substitute(t)
            if t != &null {
                t = canon_unqual(t)
            }
        }

        if t != &null && t->is_dependent() {
            return &null
        }

        return t
    }

    /// Requirements of interfaces that bound the receiver type `t`, tied: in
    /// the taken branch of an `eval if t impl I` the witness is that of I, so
    /// the innermost condition in force that gives one of `winners` keeps
    /// those it gives. Two of one condition, or of the declared bounds, stay
    /// tied.
    priv fn _branch_tiebreak(self, cs: *[Candidate], const winners: [usize], t: *Type?) -> [usize] {
        var *head? = self.tu.as_value(t)
        if self.eval_conds == &null || head == &null {
            return winners.copy()
        }

        var homes: [*Decl]
        for var i: usize = 0; i < winners.size(); ++i {
            var *f?  = (*cs)[winners[i]].f
            var *dc? = if (f != &null) => (f->semantic_dc) else => &null
            var *d?  = if (dc != &null) => (dc->owner_decl()) else => &null
            if !isa_and_present<InterfaceDecl>(d) {
                return winners.copy()
            }

            homes.push(unwrap!(NameLookup::representative(d)))
        }

        var sub = Substitution(self.sc)
        var n   = self.eval_conds->size()
        while n > 0 {
            n -= 1
            var ks: [*ConstraintExpr]
            self.tu.branch_conjuncts((*self.eval_conds)[n], &ks)
            var given: [usize]
            for var i: usize = 0; i < winners.size(); ++i {
                for var j: usize = 0; j < ks.size(); ++j {
                    // a condition whose branch this is not (an `else`) has
                    // no conjunct in force
                    if ks[j] in self.sc->clause_bounds
                        && !is_null_addr(ks[j]->rhs)
                        && self.tu.clause_names(ks[j], unwrap!(head))
                        && sub.iface_reaches(ks[j]->rhs->canonical, homes[i], 0) {
                        given.push(winners[i])
                        break
                    }
                }
            }

            if given.size() > 0 {
                return given
            }
        }

        return winners.copy()
    }

    /// The record `f` is a member of, as its pattern's representative (an
    /// instance's members and the pattern's are one class for this
    /// question), an extension's member of the class it extends; null for
    /// a free function or an interface requirement.
    priv fn _method_owner(self, f: *FunctionDecl?) -> *Decl? {
        var *owner? = self._declaring_type(f)
        return if (isa_and_present<ClassDecl>(owner)) => (owner) else => &null
    }

    /// _method_owner for a member of any type, a struct's too.
    priv fn _declaring_type(self, f: *FunctionDecl?) -> *Decl? {
        if f == &null || f->semantic_dc == &null {
            return &null
        }

        var *dc? = f->semantic_dc
        if !unwrap!(dc)->is_type_scope() {
            return &null
        }

        var *owner? = unwrap!(dc)->owner_decl()
        var *ext?   = decl_extension_of(f)
        if ext != &null {
            owner = self.tu.extended_record(ext)
        }

        if owner == &null {
            return &null
        }

        return NameLookup::representative(self.tu.pattern_of(owner))
    }

    /// `d` (a pattern representative) reaches `base` through `derives`
    /// edges, by entity: the edge's arguments do not matter, because
    /// `base` is a pattern too and only the pattern's relation is asked.
    priv fn _class_derives(self, d: *Decl?, base: *Decl?, seen: *[*Decl], depth: u32) -> bool {
        if d == &null || depth > DERIVES_WALK_DEPTH_MAX || !isa<ClassDecl>(d) {
            return false
        }

        for var i: usize = 0; i < seen->size(); ++i {
            if (*seen)[i] == d {
                return false
            }
        }

        seen->push(d)
        var *cd = cast<ClassDecl>(d)
        for var i: usize = 0; i < cd->derives_list.size(); ++i {
            var *e = cd->derives_list.get(i)
            if is_null_addr(e) || is_null_addr(e->base) || e->base->canonical == &null {
                continue
            }

            var *r? = dyn_cast_if_present<RecordType>(
                canon_unqual(e->base->canonical),
            )

            // A parameter base: by entity it reaches what its bound names,
            // and every class deriving the bound, which an argument may be
            // (a member such a class declares was found through the edge).
            if r == &null && self.tu.param_edge(e) != &null {
                var pb = self.tu.param_edge_bases(&null, e)

                if pb.size() > 0 {
                    r = dyn_cast_if_present<RecordType>(canon_unqual(pb[0]))
                }

                if r != &null && r->decl != &null {
                    var s2: [*Decl]
                    if self._class_derives(
                        base,
                        NameLookup::representative(self.tu.pattern_of(r->decl)),
                        &s2,
                        depth + 1,
                    ) {
                        return true
                    }
                }
            }

            if r == &null || r->decl == &null {
                continue
            }

            var *bd? = NameLookup::representative(self.tu.pattern_of(r->decl))

            if bd == base {
                return true
            }

            if self._class_derives(bd, base, seen, depth + 1) {
                return true
            }
        }

        return false
    }

    priv fn _ref_prefers(self, a: *ArgInfo, bx: RefBind, by: RefBind) -> bool {
        // A safe `&x` is the `@inout` marker (functions-parameter-modes.mdx):
        // binding it as `@inout` beats taking it as the pointer it would
        // otherwise be: `pick(&x)` is `pick(int&)`, not `pick(int*)`;
        // `pick(unsafe &x)` is no marker and takes the pointer.
        if a->marked && bx == RefBind::LRef && by == RefBind::None {
            return true
        }

        // Two bindings of one converted temporary: it is an rvalue, so `T&&`
        // beats `const T&` ([over.ics.rank]/3.2.3), as for an rvalue at Exact.
        if by == RefBind::TempConstLRef {
            return bx == RefBind::TempRRef
        }

        if by != RefBind::ConstLRef { // only ever over `const T&`.
            return false
        }

        var rvalue = a->cat == Expr::ValueCategory::RValue || a->cat == Expr::ValueCategory::XValue
        if bx == RefBind::RRef && rvalue {
            return true
        }

        if bx == RefBind::LRef && a->cat == Expr::ValueCategory::LValue && !a->is_const {
            return true
        }

        return false
    }

    /// The ArgJudgment::bind kind for a parameter of type `pt`.
    priv fn _bind_kind(self, pt: *Type?) -> RefBind {
        if pt == &null {
            return RefBind::None
        }

        if isa<CXXRValueRefType>(pt) {
            return RefBind::RRef
        }

        if isa<CXXLValueRefType>(pt) {
            return if (canon_has_const(cast<CXXLValueRefType>(pt)->referee)) => (RefBind::ConstLRef)
                   else => RefBind::LRef
        }

        return RefBind::None
    }

    /// `a` is a value of a `: type` parameter (`x`, or `&x` as a marker),
    /// passed to concrete parameter type `pt` of imported function `f`.
    /// Checked bodies (`<T>`, `<T impl I>`) never reach this: their values
    /// convert by their bounds, at the definition.
    priv fn _duck_cxx_arg(self, f: *FunctionDecl, a: *ArgInfo, pt: *Type) -> bool {
        if !f->is_imported() || pt->is_dependent() || a->lit != LitKind::None {
            return false
        }

        var t: *Type? = if (a->marked) => (a->inner_ty) else => a->ty
        return self.tu.duck_param(self.tu.as_value(t))
    }

    priv fn _has_callable(self, args: unsafe *[ArgInfo]) -> bool {
        if args == &null {
            return false
        }

        for var i: usize = 0; i < args->size(); ++i {
            if (*args)[i].callable {
                return true
            }
        }

        return false
    }

    /// Argument `a` converts to `pt`, what parameter `p` of a dependent
    /// record is, in no instance the bounds describe (bounds_decide).
    priv fn _bounds_refuse(self, a: *ArgInfo, p: *ParamDecl, pt: *Type?) -> bool {
        if !self.bounds_decide
            || self.conv == &null
            || a->marked
            || a->dependent
            || p->is_self
            || p->mode == ParamMode::Inout {
            return false
        }

        var *from? = a->ty
        if a->lit == LitKind::Int || a->lit == LitKind::Float {
            from = self.tu.builtin(BuiltinKind::I32)
        }

        return unwrap!(self.conv)->never_converts(from, pt)
    }

    priv fn _any_dependent(self, args: unsafe *[ArgInfo]) -> bool {
        if args == &null {
            return false
        }

        for var i: usize = 0; i < args->size(); ++i {
            if (*args)[i].dependent {
                return true
            }
        }

        return false
    }

    /// Judge every function in `cands` against `args` and append it to
    /// `cs`, skipping one `cs` already holds (fwd + def are one entity,
    /// RedeclMerge; and a decl reached as both member and ADL free is one).
    priv fn _collect(self,
                     cs:           *[Candidate],
                     cands:        unsafe *[*Decl],
                     args:         unsafe *[ArgInfo],
                     has_receiver: bool,
                     receiver:     *Type?,
                     free:         bool,
                     defer:        bool = false,
                     qualifier:    *Type? = null) {
        if cands == &null {
            return
        }

        for var i: usize = 0; i < cands->size(); ++i {
            var *f? = dyn_cast<FunctionDecl>((*cands)[i])
            if f == &null {
                continue
            }

            // A `where` group is one candidate with one signature, and a
            // call binds to its lead, the function WhereDispatchLowering
            // makes the dispatcher (FunctionDecl::where_lead).
            if f->where_lead != &null {
                f = f->where_lead
            }

            if unwrap!(f)->is_poisoned() {
                continue
            }

            // A specialization is never a candidate: C++ selects among primary
            // templates, and the call names the primary whose body (or a
            // member specialization's, FunctionDecl::member_spec_of) runs.
            if NameLookup::is_specialization(f)
                || unwrap!(f)->member_spec_of != &null {
                continue
            }

            var seen = false
            for var j: usize = 0; j < cs->size(); ++j {
                if NameLookup::representative((*cs)[j].f) == NameLookup::representative(
                    f,
                ) {
                    seen = true
                    break
                }
            }

            if seen {
                continue
            }

            var c = Candidate()
            c.f     = f
            c.free  = free
            c.defer = defer
            c.generic = unwrap!(f)->generic_params.size() > 0
            c.ded = Deduction(self.sc, self.conv)
            if !self._bind_explicit(&c) {
                cs->push(c)
                continue
            }

            self._judge(&c, args, has_receiver, receiver, qualifier)
            if c.viable() && unwrap!(f)->is_imported() {
                self._enable_if(&c)
            }

            if c.viable() && c.generic && unwrap!(f)->is_imported() && c.verdict() != Verdict::Assumed {
                self._clang_substitute(&c, args, has_receiver)
            }

            cs->push(c)
        }
    }

    /// An imported function template Kairo found viable goes through clang's
    /// own deduction and substitution as well (ForeignInstantiate::
    /// deduce_call), so a substitution failure removes it exactly as in
    /// C++: libc++'s `make_unique` overloads differ only in which
    /// `enable_if_t<...> = 0` fails, and `vector::insert(pos, a, b)` keeps
    /// its iterator template away from two integers the same way. Kairo's
    /// deduction cannot evaluate any of it: the conditions are C++
    /// expressions over the deduced arguments, and asking for one shape
    /// at a time would never end. A Kairo candidate in the same set is not
    /// touched, and neither is the ranking among the survivors.
    ///
    /// The arguments go to clang in C++ order: param slots in declaration
    /// order, a pack's run where the pack is, C `...` extras last. The
    /// implicit object is not one of them (no explicit object parameters
    /// are imported), so a `Type::m(obj, ...)` call drops `obj`. Anything
    /// clang cannot be shown leaves the candidate as Kairo judged it.
    ///
    /// `proof` is deduce_call's: only a certain answer sets `cxx_spec`.
    priv fn _clang_substitute(self,
                              c:            *Candidate,
                              args:         unsafe *[ArgInfo],
                              has_receiver: bool,
                              proof:        bool = false) {
        if self.sc->foreign == &null || args == &null {
            return
        }

        var *f?                  = c->f
        var params: [*ParamDecl]
        for var i: usize = 0; i < unwrap!(f)->params.size(); ++i {
            var *p = unwrap!(f)->params[i]
            if is_null_addr(p) {
                continue
            }

            if p->is_self && has_receiver {
                continue
            }

            params.push(p)
        }

        var order: [usize]
        for var k: usize = 0; k < params.size(); ++k {
            if params[k]->is_self {
                continue
            }

            if params[k]->is_pack {
                for var i: usize = 0; i < args->size(); ++i {
                    if c->arg_to_param[i] == ARG_PACK_TAIL {
                        order.push(i)
                    }
                }

                continue
            }

            for var i: usize = 0; i < args->size(); ++i {
                if c->arg_to_param[i] == k {
                    order.push(i)
                }
            }
        }

        for var i: usize = 0; i < args->size(); ++i {
            if c->arg_to_param[i] == ARG_C_VARARG {
                order.push(i)
            }
        }

        var tys:     [*Type]
        var cats:    [Expr::ValueCategory]
        var conv_at: [usize]
        for var j: usize = 0; j < order.size(); ++j {
            var *a        = &(*args)[order[j]]
            var t: *Type? = null
            // A collection literal becomes whatever container its parameter
            // asks for, which C++ only learns from Kairo's lowering: not shown.
            if is_collection_lit(a->lit) {
                return
            }

            var to_clang = false
            for var q: usize = 0; q < c->clang_convs.size(); ++q {
                if c->clang_convs[q] == order[j] {
                    to_clang = true
                }
            }

            if to_clang {
                conv_at.push(j)
            }

            if self.tu.c_string_literal(a->expr) != &null
                && (to_clang || self._forwards_cstr(c->f, a, c->judged[order[j]].target)) {
                // What EmitIR writes: the literal's bytes, which C++ reads
                // as `const char[N]` decayed (CallTyping, user_convs).
                t = self.tu.c_string_ptr_type()
            } else if a->lit != LitKind::None {
                // A literal takes the type it was ranked at: its default
                // where a deduced parameter reads it, which is what C++
                // deduces from the literal EmitIR writes.
                t = self._literal_default(a, c->judged[order[j]].target)
            } else if a->ty != &null {
                t = canon_unqual(self.tu.as_value(a->ty))
                if a->is_const && a->cat != Expr::ValueCategory::RValue {
                    t = self.sc->types->qualified(t, QUAL_CONST)
                }
            }

            // `&x` as the marker on a C++ `T&` is `x` itself, an lvalue,
            // which is what EmitIR writes and what C++ deduces `T` from:
            // shown as the pointer, `steal(&h)` against `steal(T&)` deduced
            // `T = Res*`.
            var marked_ref = false
            if a->marked && t != &null && a->lit == LitKind::None {
                var k = c->arg_to_param[order[j]]
                if k < params.size() && params[k]->type_ != &null {
                    var *pk? = if (unwrap!(params[k]->type_)->canonical != &null) => (unwrap!(params[k]->type_)->canonical)
                                     else => params[k]->type_
                    var *pe? = self.tu.pointee(t)
                    if isa_and_present<CXXLValueRefType>(canon_unqual(pk)) && pe != &null {
                        t          = pe
                        marked_ref = true
                    }
                }
            }

            if t == &null { // `null`, `.V`: nothing clang can be shown.
                return
            }

            // A generic body's argument (`x: T`): which template survives is
            // each instance's question, exactly as for a dependent call in a
            // C++ template. Flagged, so a tie it leaves defers (resolve_mixed).
            if t->is_dependent() || t->is_instantiation_dependent() {
                c->note(Verdict::InstanceDeferred)
                var *ue? = dyn_cast_if_present<UnaryOperatorExpr>(a->expr)
                if ue != &null && ue->op_token.kind == TokenKind::OpStar {
                    c->deref_dep = true
                }

                return
            }

            var cat = a->cat
            var pk  = c->arg_to_param[order[j]]
            if pk < params.size() {
                cat = self._bound_cat(f, params[pk], a)
            }

            tys.push(t)
            cats.push(
                     if (marked_ref) => (Expr::ValueCategory::LValue)
                else if (a->lit != LitKind::None) => (Expr::ValueCategory::RValue)
                else => cat,
            )
        }

        var why = ""
        // The specialization's return type is wanted only where Kairo's
        // import of it is opaque: a return type that IS the SFINAE
        // (`enable_if_t<cond, int>`, `-> decltype(...)`) has no Kairo shape,
        // and neither has an instance argument spelled through a trait
        // (`make_pair`'s `pair<typename __unwrap_ref_decay<T1>::type, ...>`).
        var want_ret = unwrap!(f)->return_type != &null
            && unwrap!(unwrap!(f)->return_type)->canonical != &null
            && has_opaque_ffi(unwrap!(unwrap!(f)->return_type)->canonical, true)
        // So is one Kairo's deduction cannot finish: a parameter only
        // clang deduces (from a derived-class argument, `out << s` on an
        // ofstream against `basic_ostream<C, T>& operator<<(basic_ostream<C,
        // T>&, const basic_string<C, T, A>&)`) leaves the declared return
        // type dependent, and the call ended untyped.
        if !want_ret
            && unwrap!(f)->return_type != &null
            && unwrap!(unwrap!(f)->return_type)->canonical != &null
            && unwrap!(unwrap!(unwrap!(f)->return_type)->canonical)->is_dependent()
            && c->ded.substitute(unwrap!(unwrap!(f)->return_type)->canonical) == &null {
            want_ret = true
        }

        var ret:      *Type?       = null
        var spec:     unsafe *void = &null
        var spec_set: unsafe *void = &null
        var fid:      i64          = -1
        if !is_null_addr(self.sc->ctx) {
            fid = (self.sc->ctx->fid)
        }

        // The calling TU's own header set: deduce_call's retry when the
        // function's set cannot spell an argument.
        var alt: unsafe *void = &null
        if self.sc->tu != &null {
            alt = unwrap!(self.sc->tu)->header_set
        }

        var keep = unwrap!(self.sc->foreign)->deduce_call(
            f,
            unsafe &self.explicit_args,
            unsafe &tys,
            unsafe &cats,
            self.sc->diag,
            unsafe &why,
            want_ret,
            &ret,
            &spec,
            &spec_set,
            fid,
            alt,
            unsafe &conv_at,
            proof,
        )

        if keep == 1 {
            c->cxx_spec     = spec
            c->cxx_spec_set = spec_set
        }

        // An opaque in clang's answer is taken only when it is not the
        // declared type over again: `std::move(v)` of a `__m128i` returns
        // `__m128i&&`, an opaque but the argument's own type, where the
        // declaration's `__libcpp_remove_reference_t<_Tp>&&` binds nothing.
        // The same opaque as declared (an undeduced `auto`) adds no
        // information and keeps the declared type.
        var same_as_declared = unwrap!(f)->return_type != &null && ret == unwrap!(unwrap!(f)->return_type)->canonical
        if keep == 1 && ret != &null && (!has_opaque_ffi(ret) || !same_as_declared) {
            c->cxx_ret = ret
        }

        if keep == 0 {
            c->reject()
            c->reason = f"template ignored: {why}"
        }

        // Removed over a Kairo record's stand-in: maybe the stand-in's fault
        // (no methods), so it only loses a tie (resolve_mixed).
        if keep == 2 {
            c->note(Verdict::SoftRejected)
        }
    }

    /// The category argument `a` binds parameter `p` of `f` with. A MOVE
    /// lvalue is an xvalue to a call (CallTyping::arg_info: passing it moves
    /// it), but at a forwarding reference `f` hands back (returns_forwarded)
    /// it deduces `S = U&` and stays the caller's: MoveCheck reads it as a
    /// borrow and the backend form passes it as written. Shown to clang as
    /// the xvalue, `oss << n` on a stream with no copy kept libc++'s
    /// `_Stream&& operator<<(_Stream&&, const T&)`, which an lvalue stream
    /// fails, and it outranked the member `operator<<` C++ calls.
    priv fn _bound_cat(self,
                       f: *FunctionDecl?,
                       p: *ParamDecl?,
                       a: *ArgInfo) -> Expr::ValueCategory {
        if a->pass_moves && returns_forwarded(f, p) {
            return Expr::ValueCategory::LValue
        }

        return a->cat
    }

    /// # one candidate

    /// explicit_args into `c`'s deduction, positionally. More arguments than
    /// `c` has generic parameters, or any for a non-generic one, makes it
    /// not viable; a value where a type parameter is (or the reverse) too.
    priv fn _bind_explicit(self, c: *Candidate) -> bool {
        var n = self.explicit_args.size()
        if n == 0 {
            return true
        }

        var gps = unwrap!(c->f)->generic_params
        // A type pack among the parameters takes every written argument from
        // its slot on ([temp.arg.explicit]/9), so the count cannot overflow.
        var has_pack = false
        for var g: usize = 0; g < gps.size(); ++g {
            if !is_null_addr(gps[g]) && gps[g]->is_pack {
                has_pack = true
            }
        }

        if n > gps.size() && !has_pack {
            c->reject()
            c->reason = f"it takes {gps.size()} generic argument(s), and {n} were written"
            return false
        }

        for var i: usize = 0; i < n; ++i {
            var *gp = gps[i]
            var *a  = self.explicit_args[i]
            if is_null_addr(gp) || is_null_addr(a) || gp->owner == &null {
                continue
            }

            // `isa<A, B>(x)` against `template <typename... To, typename From>`:
            // the pack takes every written argument from here and the
            // parameters after it deduce, as clang does. One that also types
            // a Kairo parameter has its arguments ranked against the written
            // elements (_judge). An imported one would have them extended by
            // the arguments' (push_pack appends), which nothing checks yet,
            // so that stays rejected.
            if gp->is_pack {
                var in_params = false
                for var k: usize = 0; k < unwrap!(c->f)->params.size(); ++k {
                    if !is_null_addr(unwrap!(c->f)->params[k]) && unwrap!(c->f)->params[k]->is_pack {
                        in_params = true
                    }
                }

                if in_params && unwrap!(c->f)->is_imported() || gp->is_const_param {
                    c->reject()
                    var pn = self.sc->ctx->get_spelling(gp->name)
                    c->reason = f"'{pn}' is a type pack, deduced from the arguments; it cannot be written as a generic argument yet"
                    return false
                }

                c->ded.open_pack(gp->owner, gp->index)
                for var j: usize = i; j < n; ++j {
                    var *e = self.explicit_args[j]
                    if is_null_addr(e) {
                        continue
                    }

                    var *ce? = canon_unqual(e)
                    if isa_and_present<TypeExpr>(ce) && cast<TypeExpr>(unwrap!(ce))->is_value {
                        c->reject()
                        var pn2 = self.sc->ctx->get_spelling(gp->name)
                        c->reason = f"'{pn2}' is a type pack, and argument {j + 1} is a value"
                        return false
                    }

                    c->ded.push_pack(gp->owner, gp->index, e)
                }

                c->ded.seeded = true
                return true
            }

            // SemaContext::pack_argument, which no parameter but a pack is.
            a = argument_value_type(a)
            if GenericArgs::is_value(a) != gp->is_const_param {
                c->reject()
                var nm = self.sc->ctx->get_spelling(gp->name)
                c->reason = if (gp->is_const_param) => (f"'{nm}' is a generic value parameter, and argument {i + 1} is a type")
                            else => f"'{nm}' is a type parameter, and argument {i + 1} is a value"
                return false
            }

            // The value at the parameter's type, which may name a parameter
            // before it (`<T, eval V: T>`).
            var *av? = a
            if gp->is_const_param && !decl_is_imported(unwrap!(c->f)) {
                var *vt? = gp->value_type
                var *want? = if (vt != &null) => (canon_unqual(vt->canonical)) else => &null
                var read = want != &null && want->is_dependent()
                if read {
                    want = c->ded.substitute(want)
                }

                var slot = ValueSlot(self.sc)
                av = slot.fit(a, want, read)
                if av == &null {
                    c->reject()
                    var vn = self.sc->ctx->get_spelling(gp->name)
                    c->reason = f"'{vn}' is a value parameter of type '{self.tu.str(want)}', and argument {i + 1} is {slot.why}"
                    return false
                }
            }

            c->ded.bind(gp->owner, gp->index, av)
            // As a receiver's args do: a parameter they decide ranks as the
            // type it is, so `gen<i64>(4)` takes the literal as an i64.
            c->ded.seeded = true
        }

        return true
    }

    /// The implicit object parameter ([over.match.funcs]/4): the receiver
    /// OBJECT against `self`, whose canonical carries the method's cv: a
    /// const method's self is `const Record` (TypeResolve's
    /// _synthesize_receiver, and DeclImport through `this`). It binds as a
    /// reference would: a const object cannot bind a plain `self`, and
    /// either object binds `const self`. `receiver`'s own cv is the
    /// object's; null means no object is known, and nothing is judged.
    /// `f` is declared in the body of a partial specialization.
    priv fn _member_of_partial(self, f: *FunctionDecl) -> bool {
        if f->semantic_dc == &null {
            return false
        }

        var *dc? = f->semantic_dc
        if !unwrap!(dc)->is_type_scope() || unwrap!(dc)->dc_kind == DeclContextKind::Extension {
            return false
        }

        var *owner? = unwrap!(dc)->owner_decl()
        return owner != &null && decl_spec_kind(owner) == SpecKind::Partial
    }

    /// `c` is a member whose types' parameters are all bound to concrete
    /// arguments, those of the types around them included. In a generic body
    /// one is open or unbound, and the bounds answer for the clause.
    priv fn _at_known_instance(self, c: *Candidate) -> bool {
        var *dc? = unwrap!(c->f)->semantic_dc
        if dc == &null || !unwrap!(dc)->is_type_scope() {
            return false
        }

        while dc != &null && unwrap!(dc)->is_type_scope() {
            var *owner?         = unwrap!(dc)->owner_decl()
            var args:   [*Type]
            if owner == &null
                || !c->ded.bound_args(unwrap!(NameLookup::representative(owner)), &args) {
                return false
            }

            dc = unwrap!(dc)->dc_parent
        }

        return true
    }

    /// `f` is declared in the body of the pattern `receiver` is a
    /// concrete instance of (`Opt<i32>` for a member of `class <T> Opt`).
    /// An inherited member is not: its parameters are its own record's.
    priv fn _member_of_instance(self, f: *FunctionDecl, receiver: *Type) -> bool {
        if f->semantic_dc == &null {
            return false
        }

        var *dc? = f->semantic_dc
        if !unwrap!(dc)->is_type_scope() || unwrap!(dc)->dc_kind == DeclContextKind::Extension {
            return false
        }

        var *owner? = unwrap!(dc)->owner_decl()
        if owner == &null {
            return false
        }

        var *r? = dyn_cast_if_present<RecordType>(canon_unqual(receiver))
        if r == &null || r->is_dependent() || r->is_instantiation_dependent() {
            return false
        }

        var *own? = NameLookup::representative(owner)
        if r->args.size() > 0 && own == NameLookup::representative(self.tu.pattern_of(r->decl)) {
            return true
        }

        // A member of `L<i32>::Cell`: typed over L's parameters, which the
        // receiver's enclosing instance binds (GH#91).
        if r->outer != &null {
            return true
        }

        // A member of a generic BASE the concrete receiver derives an
        // instance of (CRTP: `s.me()` on `class Seven derives
        // Mixin<Seven>`): bind_from_record reads the receiver's bases too,
        // so Mixin's X is Seven before any argument is ranked.
        if decl_generic_params(own).size() == 0 {
            return false
        }

        return own != NameLookup::representative(self.tu.pattern_of(r->decl))
    }

    /// The instance of `c`'s declaring interface that a bound of the
    /// parameter `receiver` names, read through the bound's `derives` chain
    /// (`C impl Wrapped<i32>` declares Container's `get` at
    /// `Container<Wrap<i32>>`); null when `receiver` is no bounded
    /// parameter or no bound declares the candidate. The first bound that
    /// does wins: two bounds reaching one requirement at different
    /// arguments is a conflict the bounds' own checking owns, not this call.
    priv fn _bound_declaring(self, c: *Candidate, receiver: *Type) -> *Type? {
        var bs = Substitution(self.sc).bound_ifaces(receiver)
        for var i: usize = 0; i < bs.size(); ++i {
            var *di? = c->ded.declaring_instance(c->f, bs[i])
            if di != &null {
                return di
            }
        }

        return &null
    }

    priv fn _judge_receiver(self, c: *Candidate, p: *ParamDecl, receiver: *Type?) {
        if receiver == &null || p->type_ == &null || unwrap!(p->type_)->canonical == &null {
            return
        }

        var sq = canon_quals(unwrap!(p->type_)->canonical)
        // An imported method's constness is clang's own (CXXMethodDecl::
        // isConst, DeclImport::_define_function). In a multi-input build the
        // imported `self` type can come back without its cv (every
        // `array<bool, 256>::operator[]` candidate read sq == 0), and then
        // the const and non-const overloads both bound as non-const and tied
        // in _ref_better. clang's rule needs the method's constness, not the
        // type's.
        if unwrap!(c->f)->is_imported() && p->is_const {
            sq = sq | QUAL_CONST
        }

        var oq = self_quals(receiver)
        if (oq & ~sq) != 0 {
            c->reject()
            c->reason = self._self_reason(unwrap!(c->f), receiver)
            c->const_reject = true
            return
        }

        c->recv_bind  = if ((sq & QUAL_CONST) != 0) => (RefBind::ConstLRef) else => RefBind::LRef
        c->recv_const = (oq & QUAL_CONST) != 0
        c->recv_quals = sq & (QUAL_CONST | QUAL_VOLATILE)
        c->recv_own = self._declaring_type(c->f) == NameLookup::representative(
            self.tu.pattern_of(self.tu.record_decl(receiver)),
        )

        // A ref-qualified method's implicit object parameter IS a reference
        // ([over.match.funcs]/4) and binds like one: `q() &` an lvalue
        // only (`const &` anything), `q() &&` an rvalue only. Without a
        // qualifier any object binds, rvalues included (/5), as above.
        var rq = unwrap!(c->f)->ffi_ref_qualifier
        if rq == 0 {
            return
        }

        var rvalue = self.recv_cat == Expr::ValueCategory::RValue
            || self.recv_cat == Expr::ValueCategory::XValue
        var mname = self._callee_name(unwrap!(c->f))
        if rq == 1 && rvalue && (sq & QUAL_CONST) == 0 {
            c->reject()
            c->reason = f"'{mname}' is '&'-qualified; it cannot be called on a temporary"
            return
        }

        if rq == 2 && !rvalue {
            c->reject()
            c->reason = f"'{mname}' is '&&'-qualified; it can only be called on a temporary"
            return
        }

        if rq == 2 {
            c->recv_bind = RefBind::RRef
        }
    }

    /// The elements of type pack `g` are bound before any argument is ranked:
    /// into `c->pack_elems`, and true. False when the arguments deduce them,
    /// or when an element is itself a pack (`Row<T...>` in Row's own body),
    /// whose length only the instance knows.
    priv fn _known_pack(self, c: *Candidate, g: *GenericParamType) -> bool {
        var els: [*Type]
        if !c->ded.pack_elems(g->owner, g->param_index, &els) {
            return false
        }

        for var i: usize = 0; i < els.size(); ++i {
            if is_null_addr(els[i]) || pack_pattern(els[i]) != &null {
                return false
            }

            els[i] = argument_value_type(els[i])
        }

        c->pack_elems = std::move(els)
        return true
    }

    priv fn _judge(self,
                   c:            *Candidate,
                   args:         unsafe *[ArgInfo],
                   has_receiver: bool,
                   receiver:     *Type?,
                   qualifier:    *Type? = null) {
        var *f? = c->f

        // parameter slots, skipping the receiver when it is bound elsewhere.
        var params: [*ParamDecl]
        for var i: usize = 0; i < unwrap!(f)->params.size(); ++i {
            var *p = unwrap!(f)->params[i]
            if is_null_addr(p) {
                continue
            }

            if p->is_self && has_receiver {
                self._judge_receiver(c, p, receiver)
                if !c->viable() {
                    return
                }

                continue
            }

            params.push(p)
        }

        // An extension's own parameters are the receiver's, decided before any
        // argument is ranked (Deduction::bind_from_extension).
        if !c->ded.bind_from_extension(f, receiver) {
            c->reject()
            c->reason = "the receiver is not an instance this extension applies to"
            return
        }

        // A member of a PARTIAL specialization is over the partial's own
        // parameters, which no argument need name the way it is passed:
        // `Store(self, v: *const P)` called with a `*i32` deduces nothing
        // (the pointee lacks the const), yet `Store<*const i32>` already
        // says P := i32. The receiver binds them before any argument is
        // ranked.
        //
        // A primary's members the same, on a concrete instance: the record's
        // parameters are its arguments, not a guess from the call's. Left to
        // the arguments, `fn Opt(self, v: T)` deduced T := NullT from
        // `Opt<i32>(NullT {})` and tied the exact `fn Opt(self, n: NullT)`;
        // a constructor has no `self` argument to bind T first. A dependent
        // receiver is defer mode's (member_through), or deduces as before.
        if receiver != &null && self._member_of_partial(unwrap!(f)) {
            c->ded.bind_from_record(canon_unqual(receiver))
            c->ded.seeded = true
        } else if receiver != &null && !c->defer && self._member_of_instance(unwrap!(f), receiver) {
            c->ded.bind_from_record(canon_unqual(receiver))
            c->ded.seeded = true
        }

        // `Container<i32>::get(b, 0)`: the requirement's interface parameters
        // are the qualifier's, so `-> T` reads i32 and `x: T` takes one. Left
        // to the arguments, nothing binds a T the parameters never name.
        if qualifier != &null {
            var *di? = c->ded.declaring_instance(f, qualifier)
            if di != &null {
                c->ded.bind_from_record(di)
                c->ded.seeded = true
            }
        } else if receiver != &null {
            // `c.get(1)` through `C impl PW<i32>`: the bound is the qualifier
            // the call did not write. The body is checked once, against its
            // bounds (Compiler/Spec/Generics.md#decisions), so the requirement means what the bound
            // says at the bound's arguments: `-> Wrap<V>` reads `Wrap<i32>`
            // and the result is an ordinary value. Left unbound, V made
            // the result unknown: nothing checked `var z: Q = c.shine()`, and
            // `c.get(1).w` reached codegen with its member step unbound.
            // A non-generic interface has nothing to bind, and its `Self` is
            // call_result_type's (through_receiver), so it is not seeded.
            var *di? = self._bound_declaring(c, receiver)
            if di != &null && self.tu.record_args(di).size() > 0 {
                c->ded.bind_from_record(di)
                c->ded.seeded = true
            }
        }

        if self.infer_record != &null {
            self._seed_inferred(c)
        }

        var nparams = params.size()
        // The pack is wherever it is MARKED, not the last slot: a keyword-only
        // tail sits after it, and treating the last parameter as the pack gave
        // every one of those arguments to the wrong place.
        var pack_at = usize::MAX
        for var i: usize = 0; i < nparams; ++i {
            if params[i]->is_pack {
                pack_at = i
                break
            }
        }

        var filled: [u8]
        for var i: usize = 0; i < nparams; ++i {
            filled.push(0)
        }

        for var i: usize = 0; i < args->size(); ++i {
            c->arg_to_param.push(ARG_PACK_TAIL) // placed below
            c->judged.push(ArgJudgment{})
        }

        // 1. NAMED first, then positional. Placement has to know which slots a
        //    name already claimed before it decides where the positionals
        //    stop, and reading the list once in source order cannot: a name
        //    may appear before the positional it affects.
        for var i: usize = 0; i < args->size(); ++i {
            var *a = &(*args)[i]
            if a->name.size() == 0 {
                continue
            }

            var found = usize::MAX
            for var j: usize = 0; j < nparams; ++j {
                if self.tu.param_name(params[j]) == a->name {
                    found = j
                    break
                }
            }

            if found == usize::MAX {
                c->reject()
                c->reason_code = DiagID::SC019E
                c->reason      = f"no parameter named '{a->name}'"
                return
            }

            if filled[found] != 0 {
                c->reject()
                c->reason_code = DiagID::SC020E
                c->reason      = f"parameter '{a->name}' was already given"
                return
            }

            filled[found]      = 1
            c->arg_to_param[i] = found
        }

        // 2. positional, left to right over the slots no name claimed.
        //    pack_lo/pack_hi/pack_n describe the pack's RUN in `args`, which
        //    CallExpr::arg_map records as a first index plus a length.
        var pos:     usize = 0
        var pack_lo: usize = usize::MAX
        var pack_hi: usize = usize::MAX
        var pack_n:  usize = 0
        for var i: usize = 0; i < args->size(); ++i {
            var *a = &(*args)[i]
            if a->name.size() > 0 {
                continue
            }

            if pack_at != usize::MAX && pos >= pack_at {
                // This argument joins the pack. If it cannot, the useful
                // reading is usually not "bad pack element" but "you meant a
                // keyword-only parameter and wrote it positionally". There
                // is no argument count at which a positional reaches one, so
                // without this the user gets a conversion error naming the
                // pack and no hint that the parameter they wanted exists.
                var kw = self._keyword_only_meant(
                    c,
                    a,
                    &params,
                    pack_at,
                    nparams,
                    receiver,
                )

                if kw != usize::MAX {
                    c->reject()
                    c->reason_code = DiagID::SC018E
                    c->reason = f"parameter '{self.tu.param_name(params[kw])}' can only be given by name; it follows a pack, so this argument joins the pack instead"
                    return
                }

                if pack_lo == usize::MAX {
                    pack_lo = i
                }

                pack_hi = i
                pack_n += 1
                c->arg_to_param[i] = ARG_PACK_TAIL
                filled[pack_at]    = 1
                continue
            }

            while pos < nparams && filled[pos] != 0 {
                pos += 1
            }

            if pos >= nparams {
                // C `...`: a positional argument past the declared ones has
                // no parameter to judge it against; C's default promotions
                // are the callee's contract, not a Kairo conversion.
                if unwrap!(f)->ffi_c_variadic {
                    c->arg_to_param[i] = ARG_C_VARARG
                    continue
                }

                c->reject()
                c->bad_count = true
                c->reason    = f"expects {nparams} argument(s), {args->size()} given"
                return
            }

            filled[pos]        = 1
            c->arg_to_param[i] = pos
            pos += 1
        }

        // 2a. the pack must be one unbroken run. arg_map describes it as a
        //     first index plus a length, so a named argument spliced into the
        //     middle would put a non-member inside that run and CallLowering
        //     would reorder it as a pack element.
        if pack_n > 0 && pack_hi - pack_lo + 1 != pack_n {
            c->reject()
            c->reason_code = DiagID::SC022E
            c->reason = "a named argument cannot appear between two pack arguments; move it after them"
            return
        }

        // 2b. A type pack whose elements are known already, written in the
        //     call (`count<i32, i64>(a, b)`) or the receiver's
        //     (`Row<i32, i64>::make(a, b)`), takes one argument for each, and
        //     argument k is ranked against element k as against any
        //     parameter's type.
        if pack_at != usize::MAX && !unwrap!(f)->is_imported() {
            var *kg? = param_type_pack_param(params[pack_at])
            if kg != &null && self._known_pack(c, unwrap!(kg)) && pack_n != c->pack_elems.size() {
                c->reject()
                c->bad_count = true
                c->reason = f"'{self.tu.param_name(params[pack_at])}' takes {c->pack_elems.size()} argument(s), one for each type given for its pack, and {pack_n} were passed"
                return
            }
        }

        // 3. missing parameters need defaults. A parameter WITHOUT a default is
        //    allowed to follow one with a default, so an unfilled slot here is
        //    never implied by the slots around it. The default is looked for
        //    across the WHOLE chain: defaults accumulate over redeclarations,
        //    and the link judged here need not be the one that wrote it.
        for var j: usize = 0; j < nparams; ++j {
            if filled[j] != 0 {
                continue
            }

            if j == pack_at {
                continue
            }

            if self.tu.param_default(f, self.tu.param_index(unwrap!(f), params[j])) != &null {
                continue
            }

            var pn = self.tu.param_name(params[j])
            c->reason_code = DiagID::SC021E
            c->reject()
            c->bad_count = true
            c->reason    = f"missing argument for parameter '{pn}'"
            return
        }

        // 3b. A C++ function's defaults are clang's, applied by omission, and a
        //     C++ call can only omit TRAILING arguments. An unfilled slot before
        //     a filled one is passed the constant clang folded its default to
        //     (CallLowering); one that did not fold has no C++ spelling. The
        //     folded slot is no argument, so it ranks nothing.
        if unwrap!(f)->is_imported() {
            var skipped: *ParamDecl? = null
            var skip_d:  *ParamDecl? = null
            for var j: usize = 0; j < nparams; ++j {
                if j == pack_at {
                    continue
                }

                if filled[j] == 0 {
                    var *pd? = self.tu.param_default(
                        f,
                        self.tu.param_index(unwrap!(f), params[j]),
                    )

                    if skipped == &null
                        && (pd == &null
                            || unwrap!(pd)->cxx_default.kind == CxxDefaultKind::None) {
                        skipped = params[j]
                        skip_d  = pd
                    }

                    continue
                }

                if skipped != &null {
                    c->reject()
                    c->reason_code = DiagID::SC107E
                    c->reason = f"parameter '{self.tu.param_name(params[j])}' is given but '{self.tu.param_name(skipped)}' before it is left to its C++ default; a C++ call can only leave out trailing defaults"
                    c->unfolded = skip_d
                    return
                }
            }
        }

        // 4. rank every placed argument. A type pack is bound even when no
        //    argument reaches it: `f()` of `fn <...T> f(...xs: T)` is T = {}.
        if pack_at != usize::MAX && param_is_type_pack(params[pack_at]) {
            var *pg? = param_type_pack_param(params[pack_at])
            c->ded.open_pack(unwrap!(pg)->owner, unwrap!(pg)->param_index)
        }

        // A parameter read through an associated type (`v: J::Item`,
        // `v: S::Item?`) or a lane query (`m: __builtin_simd_mask<V>`) is a
        // non-deduced context ([temp.deduct.type]/5.1):
        // it is ranked after every other argument, against its type at what
        // they deduced (J := Count makes it Count's Item).
        // An untyped literal at a Kairo callee's dependent parameter is
        // non-deducing whenever a typed argument deduces that parameter: it
        // waits for them, then takes the type they bound (`add(u, 2)` and
        // `add(2, u)` with `u: usize` are both T := usize), as it takes a
        // concrete parameter's. A type pack's elements keep their order: each
        // one is the next element pushed. An imported template deduces as C++
        // does, from the literal too.
        var order: [usize]
        var lits:  [usize]
        var later: [usize]
        for var i: usize = 0; i < args->size(); ++i {
            var pj              = c->arg_to_param[i]
            var pd: *ParamDecl? = null
            if pj == ARG_PACK_TAIL {
                pd = params[pack_at]
            } else if pj != ARG_C_VARARG {
                pd = params[pj]
            }

            if pd != &null
                && !pd->is_self
                && pd->type_ != &null
                && self._non_deduced(unwrap!(pd->type_)->canonical) {
                later.push(i)
            } else if pd != &null
                && (pj != ARG_PACK_TAIL || !param_is_type_pack(pd))
                && self._lit_waits(&(*args)[i], pd->type_, unwrap!(f)->is_imported()) {
                lits.push(i)
            } else {
                order.push(i)
            }
        }

        for var i: usize = 0; i < lits.size(); ++i {
            order.push(lits[i])
        }

        for var i: usize = 0; i < later.size(); ++i {
            order.push(later[i])
        }

        c->ded.given = c->ded.bindings.size()
        // for each binding, the argument that made it; usize::MAX: none did
        var from: [usize]
        for var oi: usize = 0; oi < order.size(); ++oi {
            while from.size() < c->ded.bindings.size() {
                from.push(if (oi > 0) => (order[oi - 1]) else => usize::MAX)
            }

            var i  = order[oi]
            var *a = &(*args)[i]
            var pi = c->arg_to_param[i]
            if pi == ARG_C_VARARG { // Converted, unchecked.
                c->rank_arg(i, CAND_CONVERTED)
                c->judged[i].cxx = CxxRank::Ellipsis
                continue
            }

            if a->callable {
                continue
            }

            var p:  *ParamDecl = if (pi != ARG_PACK_TAIL) => (params[pi]) else => params[pack_at]
            var pt: *Type?     = null
            if p->type_ != &null {
                pt = unwrap!(p->type_)->canonical
            }

            // Top-level cv on a parameter is not part of the call
            // ([dcl.fct]/5): `f(const i32)` takes an i32. The receiver is
            // exempt: its `const` is `const Foo*`, one level down.
            if pt != &null && !p->is_self {
                pt = canon_unqual(pt)
            }

            if p->type_ != &null && unwrap!(p->type_)->is_poisoned() {
                c->reject()
                c->reason = "parameter type is invalid"
                return
            }

            pt = c->ded.through_receiver(c->f, canon_unqual(receiver), pt) // `other: Self` is `other: <receiver>`.
            // An element known before the arguments is a parameter's type like
            // any other: nothing is deduced from the argument.
            var elem = pi == ARG_PACK_TAIL && c->pack_elems.size() > 0
            if elem {
                pt = canon_unqual(c->pack_elems[i - pack_lo])
            }

            if pt != &null && !c->defer && pt->is_dependent() && self._non_deduced(pt) {
                var *sp? = c->ded.substitute(pt)
                if sp != &null && !sp->is_dependent() {
                    pt = canon_unqual(sp)
                }
            }

            // Defer mode: read the parameter through the call's record
            // arguments (`Box<U>`'s `p: T` is `p: U`), then assume what is
            // still dependent on either side. No unify: the receiver is a
            // pattern, and binding its parameters from an argument would
            // decide what only the instance knows.
            if c->defer {
                if pt != &null && !elem {
                    pt = c->ded.member_through(canon_unqual(receiver), pt)
                }

                if pt == &null || pt->is_dependent() || a->dependent {
                    if pt == &null
                        && (p->type_ == &null
                            || !(unwrap!(p->type_)->is_dependent()
                                || unwrap!(p->type_)->is_instantiation_dependent())) {
                        c->reject()
                        c->reason = "parameter type is unresolved"
                        return
                    }

                    if pi != ARG_PACK_TAIL && self._bounds_refuse(a, p, pt) {
                        var got = if (a->ty != &null) => (self.tu.str(a->ty)) else => "<literal>"
                        c->fail_arg = i
                        c->reject()
                        c->reason = f"cannot convert argument of type '{got}' to parameter '{self.tu.param_name(p)}' of type '{self.tu.str_apart(pt, a->ty)}'"
                        return
                    }

                    c->note(Verdict::Assumed)
                    continue
                }
            }

            if pt == &null {
                // dependent-but-uncanonical parameter (`[T; N]`, an alias
                // application substitution could not rewrite): cannot
                // decide here; accept at Converted and let M2 judge.
                if p->type_ != &null
                    && (unwrap!(p->type_)->is_dependent() || unwrap!(p->type_)->is_instantiation_dependent()) {
                    if c->rank < CAND_CONVERTED {
                        c->rank = CAND_CONVERTED
                    }

                    continue
                }

                c->reject()
                c->reason = "parameter type is unresolved"
                return
            }

            // A `: type` parameter's value at a concrete parameter of a C or
            // C++ function (`cxx::std::abs(x)`): which overload takes it is
            // the instance's question, as SFINAE is for an imported template
            // (_clang_substitute). Not ranked, so _instance_pending defers.
            if !c->defer && !c->generic && !p->is_self && self._duck_cxx_arg(unwrap!(f), a, unwrap!(pt)) {
                c->note(Verdict::InstanceDeferred)
                continue
            }

            // The parameter's mode. A pack tail ranks by value; the receiver
            // never reaches here (bound above, and it takes no mode).
            var mode = if (pi == ARG_PACK_TAIL) => (ParamMode::Value) else => p->mode
            // A C++ `T&` is `@inout x: T` (cxx_lref_inout): judged as one,
            // against its referee, so `&x` is the marker and binds by reference.
            if self.call_syntax
                && pi != ARG_PACK_TAIL
                && isa<CXXLValueRefType>(pt)
                && cxx_lref_inout(f, p, a->marked) {
                mode = ParamMode::Inout
                pt   = canon_unqual(cast<CXXLValueRefType>(pt)->referee)
            }

            c->judged[i].target = pt
            // `Base::m(obj)`: the object is an ordinary argument here, but
            // it is still the implicit object, which C++ binds as `Base&`
            // (`const Base&` for `const self`): a Derived binds by
            // derived-to-base conversion and nothing is sliced or copied.
            // Ranked by value it was not viable at all, and the qualified
            // call is the only way to reach a base's version (no `super`).
            // The object counts as an lvalue even when it is a temporary
            // ([over.match.funcs]/5), as on the receiver path.
            var *rt? = pt
            var *ra  = a
            var obj  = ArgInfo()
            if p->is_self && !unwrap!(pt)->is_dependent() && a->lit == LitKind::None {
                rt      = self.sc->types->cxx_lref(pt)
                obj     = a->copy()
                obj.cat = Expr::ValueCategory::LValue
                ra      = &obj
            } else if pi != ARG_PACK_TAIL && self._bound_cat(f, p, a) != a->cat {
                // A MOVE lvalue at a forwarding reference the callee hands
                // back binds as the lvalue it is: see _bound_cat.
                obj            = a->copy()
                obj.cat        = self._bound_cat(f, p, a)
                obj.pass_moves = false
                ra             = &obj
            } else if a->if_lvalue && p->mode == ParamMode::Inout {
                // Kairo's own `@inout` borrows a place, and an `if`
                // expression is none. A C++ `T&` still binds the lvalue the
                // emitted conditional is, and asks for its marker.
                obj          = a->copy()
                obj.cat      = Expr::ValueCategory::RValue
                obj.is_const = false
                ra           = &obj
            }

            var r = ImplicitRank::None
            if self._transfer_upcast(unwrap!(f), p, a, pt, has_receiver) {
                r = ImplicitRank::Converted
            } else if self._c_string_literal_arg(f, a, pt, mode) {
                // Exact, as in C++: `"ab"` is `const char[3]`, whose decay to
                // `const char *` is an exact-match conversion. At Converted a
                // template `append(const _Tp&)` deduced from the literal's
                // `string` outranked `append(const char *)`, and the literal
                // was then emitted as a builtin::string clang cannot take.
                // Tied at Exact, the non-generic candidate wins.
                r = ImplicitRank::Exact
                // A string literal is taken at `const char *` AND `const u8 *`
                // (unsigned char, char8_t, uint8_t), but to C++ the literal
                // IS `const char[N]`: only the first is viable there. Both
                // here, they tied: `llvm::outs() << "\n"` against
                // raw_ostream's `<<(const char *)` and its deleted
                // `<<(const char8_t *)`. The integer tiebreak orders them:
                // `char` is the natural spelling, a byte pointer the alias.
                var *lp? = self.tu.pointee(canon_unqual(pt))
                c->judged[i].int_kind = if (lp != &null
                                            && self.tu.is_builtin(
                                                canon_unqual(lp),
                                                BuiltinKind::CChar,
                                            )) => (ExactFit::Natural)
                                        else => ExactFit::Alias
            } else {
                r = self._rank_arg(
                    c,
                    ra,
                    rt,
                    pi == ARG_PACK_TAIL && !elem,
                    mode,
                )
            }

            if r == ImplicitRank::None
                && mode != ParamMode::Inout
                && pi != ARG_PACK_TAIL
                && !p->is_self
                && unwrap!(pt)->is_dependent() {
                r = self._rank_decided(c, ra, pt, receiver)
            }

            // A zero-sized value for a `void` parameter: evaluated, dropped.
            if r == ImplicitRank::None
                && mode != ParamMode::Inout
                && self.tu.zst_to_void_arg(a->ty, pt) {
                r = ImplicitRank::Converted
            }

            // `Box<i32>::Box(self, n)` from `class IntBox derives Box<i32>`:
            // a generic record's `self` is `Box<T>`, and unification alone
            // never looks past IntBox for it. C++ deduces against a base of
            // the argument ([temp.deduct.call]/4.3), and so does this.
            if r == ImplicitRank::None && p->is_self && unwrap!(pt)->is_dependent() && a->ty != &null {
                var *up? = self._self_upcast(a->ty, pt)
                if up != &null {
                    r = if (c->ded.unify(
                            canon_unqual(pt),
                            up,
                            true,
                        ) != ImplicitRank::None) => (ImplicitRank::Converted)
                        else => ImplicitRank::None
                }
            }

            // C++ takes an argument through one implicit user-defined
            // conversion ([over.best.ics]); Kairo does only at a C++ callee
            // and only under -fcxx-implicit-conv (crossing into
            // C++ follows C++; -fimplicit-conv is the
            // Kairo-side rules and has no say here). Below every standard
            // conversion, as C++ ranks it. Without the flag the reason says
            // which conversion C++ would have used.
            var uto:     *Type? = null
            var uvia            = ""
            var cxx_conv        = self.sc->cxx_implicit_conv_on()
            if r == ImplicitRank::None && mode != ParamMode::Inout {
                uto = self._cxx_conv_target(f, a, pt)
                if uto != &null {
                    uvia = self._cxx_conv_via(f, a, uto)
                }
            }

            // `fmt::format(fmt: format_string<T...>, args: T&&...)`: the
            // parameter is a C++ alias over the pack, opaque to Kairo, and
            // T... comes from the OTHER arguments. Which class the literal
            // must become is known only once clang has substituted T..., so
            // the conversion is clang's to check at deduction.
            if r == ImplicitRank::None
                && uvia == ""
                && mode != ParamMode::Inout
                && cxx_conv
                && c->generic
                && unwrap!(f)->is_imported()
                && (!a->marked)
                && has_opaque_ffi(pt)
                && (self.tu.c_string_literal(a->expr) != &null
                    || (a->ty != &null
                        && self.tu.is_cxx_record(
                            canon_unqual(self.tu.as_value(a->ty)),
                        ))) {
                c->user_convs.push(i)
                c->clang_convs.push(i)
                c->rank_arg(i, CAND_USER_CONV)
                c->judged[i].cxx = CxxRank::User
                continue
            }

            if uvia != "" && cxx_conv {
                c->user_convs.push(i)
                c->rank_arg(i, CAND_USER_CONV)
                c->judged[i].cxx = CxxRank::User
                continue
            }

            if r == ImplicitRank::None
                && mode != ParamMode::Inout
                && pi != ARG_PACK_TAIL
                && c->generic
                && unwrap!(f)->is_imported()
                && (!a->marked)
                && has_opaque_ffi(pt) {
                if c->unread == &null {
                    c->unread = p
                }

                if self._past_unread {
                    c->judged[i].rank = CAND_UNRANKED
                    continue
                }
            }

            if r == ImplicitRank::None {
                c->fail_arg = i
                var pn = self.tu.param_name(p)
                var got = if (a->ty != &null) => (self.tu.str(a->ty)) else => "<literal>"
                if a->lit == LitKind::Variant {
                    got = "." + a->lit_name
                }

                if mode == ParamMode::Inout {
                    var iv = if (a->marked && a->inner_ty != &null) => (self.tu.str(
                                 a->inner_ty,
                             ))
                             else => got
                    c->reject()
                    c->reason = f"parameter '{pn}' is {LangAttrs::quoted(LangAttrs::param_inout())} and needs a mutable lvalue of type '{self.tu.str(pt)}'; got '{iv}'"
                    c->const_reject = a->ty != &null && canon_has_const(a->ty)
                        || a->inner_ty != &null && canon_has_const(a->inner_ty)
                    var *ca? = dyn_cast_if_present<UnaryOperatorExpr>(a->expr)
                    if ca != &null && ca->const_addr {
                        c->reason = f"parameter '{pn}' is {LangAttrs::quoted(LangAttrs::param_inout())} and writes its argument; 'const &' makes a pointer to const, not the '&' marker"
                    }

                    if self._names_atomic(a) {
                        c->reason       = self.atomic_inout_reason(pt)
                        c->const_reject = false
                    }

                    // `&x[k]` where the type's `op []=` is only the setter
                    // form took the read form: there is no place to pass.
                    var *cs? = if (ca != &null) => (dyn_cast_if_present<SubscriptExpr>(
                                   self.tu.strip_parens(ca->operand),
                               ))
                               else => (&null)
                    var *cf? = if (cs != &null
                                   && cs->resolved_op != &null) => (dyn_cast_if_present<FunctionDecl>(
                                   cs->resolved_op,
                               ))
                               else => null
                    if cf != &null && OperatorFacts::reads_setter_only(cf) {
                        c->reason += "; its type declares only the setter form of 'op []=', so declare the place form, 'fn op []= (self, k: K) -> *V'"
                    }

                    return
                }

                // The type it was ranked against: on `Box<i32>`, `v: T`
                // takes an i32, and "of type 'T'" names nothing the caller
                // can pass. A literal is ranked against what the other
                // arguments deduced: `add(u8_value, 300)` misses a u8, not T.
                var *shown? = pt
                if (c->ded.seeded || a->lit != LitKind::None)
                    && (unwrap!(pt)->is_dependent() || unwrap!(pt)->in_generic_owner()) {
                    var *sp? = c->ded.substitute(pt)
                    if sp != &null && (c->ded.seeded || !sp->is_dependent()) {
                        shown = sp
                    }
                }

                if a->ty != &null && a->lit != LitKind::Variant {
                    got = self.tu.str_apart(a->ty, shown)
                }

                c->reject()
                c->reason = f"cannot convert argument of type '{got}' to parameter '{pn}' of type '{self.tu.str_apart(shown, a->ty)}'"
                c->reason += self._atomic_hint(a, shown)
                var *g? = dyn_cast_if_present<GenericParamType>(shown)
                for var k: usize = 0; g != &null && k < from.size(); ++k {
                    var *b = &c->ded.bindings[k]
                    if from[k] == usize::MAX || b->owner != g->owner || b->index != g->param_index {
                        continue
                    }

                    var at = c->arg_to_param[from[k]]
                    if at < nparams {
                        c->reason += f"; '{self.tu.str(shown)}' is already '{self.tu.str(b->ty)}', from the argument of '{self.tu.param_name(params[at])}'"
                    }

                    break
                }

                if uvia != "" {
                    var tn = self.tu.str(uto)
                    c->uconv_to  = tn.copy()
                    c->uconv_via = uvia.copy()
                    c->fix_at    = a->range.end
                    c->fix_open  = a->range.start
                    c->fix_text  = f" as {tn}"
                    if needs_parens_before_postfix(a->expr, false) {
                        c->fix_text  = ")" + c->fix_text
                        c->fix_paren = true
                        c->fix_open  = a->range.start
                    }
                }

                // A C string parameter takes C chars only: bytes (`*u8`,
                // a string's `data`) or i8s become them by reinterpreting
                // the pointer, which is the edit, inside `unsafe`.
                if array_length_kinds_differ(a->ty, pt) {
                    // A runtime array binds a fixed one only through `as`,
                    // which checks the length (and throws) where it is written.
                    var src = self.sc->ctx->sm->get_text(unwrap!(a->expr)->range)
                    var tn  = self.tu.str(pt)
                    c->reason_code = DiagID::SC414E
                    c->reason = f"'{src}' is '{got}' and the target is '{tn}': convert with '{src} as {tn}', which throws on a length mismatch"
                    c->fix_at   = a->range.end
                    c->fix_open = a->range.start
                    c->fix_text = f" as {tn}"
                    if needs_parens_before_postfix(a->expr, false) {
                        c->fix_text  = ")" + c->fix_text
                        c->fix_paren = true
                    }
                } else if self._c_string_reinterpret(a->ty, pt) {
                    c->reason += "; a C string is '*const c_char' (std::c_char), which no byte or i8 pointer converts to"
                    c->fix_text = f" as {self.tu.str(pt)}"
                    c->fix_at   = a->range.end
                } else if self._raw_fn_from_capturing(a, pt) {
                    // SC258E's wording, which a declaration's initializer
                    // gets: as a bare SC063E a capturing closure handed to
                    // `qsort` said only that the types differ.
                    if a->expr != &null
                        && isa_and_present<ClosureExpr>(
                            self.tu.strip_parens(a->expr),
                        ) {
                        c->reason += "; this closure captures, so it has no function pointer: only a named function or a closure that captures nothing is a raw 'unsafe fn'"
                    } else {
                        c->reason += "; a 'fn' value may hold a capturing closure, which has no function pointer: only a named function or a closure that captures nothing is a raw 'unsafe fn'"
                    }
                } else if self.read_range_of_mutable(a->expr, a->ty, pt) {
                    c->reason += "; " + self.range_view_hint(unwrap!(a->expr), shown)
                } else if unwrap!(f)->is_imported()
                    && a->ty != &null
                    && self.tu.is_string(a->ty)
                    && self.tu.is_c_string_param(pt)
                    && mode != ParamMode::Inout {
                    // Only a literal is its own C string; any other
                    // string hands over its NUL-terminated bytes, O(1).
                    c->reason += "; a string other than a literal passes its bytes with '.c_str()'"
                    c->fix_text = ".c_str()"
                    c->fix_at   = a->range.end
                } else if uvia == "" {
                    // `take(get_n)`: the call's result is what fits.
                    var *un? = unwrap!(self.conv)->uncalled_fn_name(a->expr, shown)
                    if un != &null {
                        var nm = self.sc->ctx->get_spelling(unwrap!(un)->range)
                        c->reason += f"; did you mean to call '{nm}'?"
                        c->fix_text = "()"
                        c->fix_at   = unwrap!(un)->range.end
                    }
                }

                return
            }

            // An unmarked argument reaching `@inout` is TOLERATED (CallTyping
            // warns), never preferred: it ranks as a conversion. At Exact it
            // would tie `f(x: T)` and make `f(a)` ambiguous; ranked as a
            // conversion, the by-value overload wins `f(a)` and `f(&a)` still picks `@inout`.
            // Kairo's own `@inout` only: a C++ `T&` read as one
            // (cxx_lref_inout) ranks as C++ ranks it, so `(int&, const int&)`
            // still picks `int&` for a bare lvalue, and SC097E says the
            // marker is missing, rather than `const int&` winning silently.
            if mode == ParamMode::Inout
                && !a->marked
                && r == ImplicitRank::Exact
                && p->mode == ParamMode::Inout {
                r = ImplicitRank::Converted
            }

            c->rank_arg(
                i,
                if (r == ImplicitRank::Exact) => (CAND_EXACT) else => CAND_CONVERTED,
            )

            // An `@inout` binding IS a `T&` binding for the reference tiebreak.
            if r == ImplicitRank::Exact {
                c->judged[i].bind = if (mode == ParamMode::Inout) => (RefBind::LRef)
                                    else => self._bind_kind(rt)
                // Only a forwarding reference takes an lvalue at `T&&`: T
                // deduces to the lvalue reference and the parameter
                // collapses to it ([dcl.ref]/6), `T&` or `const T&` as the
                // argument is.
                if c->judged[i].bind == RefBind::RRef && ra->cat == Expr::ValueCategory::LValue {
                    c->judged[i].bind = if (ra->is_const) => (RefBind::ConstLRef)
                                        else => RefBind::LRef
                }
            }

            // A reference reached through a conversion binds the converted
            // TEMPORARY, an rvalue whatever the argument was: `push_back(x)`
            // with x: i32 into `vector<i64>`. Recorded apart from the Exact
            // kinds (the Temp ones), so only two such bindings are ever
            // compared (_ref_prefers).
            if r == ImplicitRank::Converted && mode != ParamMode::Inout {
                var bk = self._bind_kind(pt)
                if bk != RefBind::None {
                    c->judged[i].bind = ref_bind_on_temp(bk)
                }
            }

            if r == ImplicitRank::Exact
                && a->lit == LitKind::None
                && a->ty != &null
                && self.tu.is_integer(a->ty) {
                // An argument written as `ctypes::longlong` is C's `long
                // long` to C++, so the alias parameter is its identity.
                c->judged[i].int_kind = if (p->cxx_int_alias != a->c_alias) => (ExactFit::Alias)
                                        else => ExactFit::Natural
            }

            // A typed f64 is EXACT against `double` and, where `long double`
            // is binary64, against `long double` too; to C++ only `double` is
            // the identity, the integer case's order. A `ctypes::longdouble`
            // argument is `long double` to C++: the other way round.
            if r == ImplicitRank::Exact
                && a->lit == LitKind::None
                && a->ty != &null
                && self.tu.is_float(a->ty) {
                c->judged[i].int_kind = if (p->cxx_float_alias != a->c_alias) => (ExactFit::Alias)
                                        else => ExactFit::Natural
            }

            var *af? = self._raw_fn_arg(a)
            if r != ImplicitRank::None && af != &null && unwrap!(f)->is_imported() {
                c->judged[i].int_kind = self._noexcept_fit(a, unwrap!(af), p)
            }

            // usize / isize is C++'s size_t / ptrdiff_t, which Linux and
            // Windows make the natural C type of its width (`unsigned long`
            // on LP64, `unsigned long long` on LLP64; Darwin and wasm32 are
            // the exception below). So
            // against an imported same-width integer parameter it is the
            // identity where that parameter is the natural type and a
            // conversion where it is the other alias. The same order the
            // fixed-width case has at Exact. Without it both converted and
            // `cxx::std::to_string(n)` with n: usize tied `to_string(unsigned
            // long)` and `to_string(unsigned long long)`, which clang does not.
            if r == ImplicitRank::Converted
                && unwrap!(f)->is_imported()
                && a->lit == LitKind::None
                && a->ty != &null {
                var ak = self.tu.kind_of(self.tu.as_value(a->ty))
                if (ak == BuiltinKind::USize || ak == BuiltinKind::ISize)
                    && self.tu.is_integer(pt)
                    && self.tu.int_bits(unwrap!(canon_unqual(pt))) == self.tu.int_bits(
                        unwrap!(canon_unqual(self.tu.as_value(a->ty))),
                    )
                    && self.tu.is_signed_int(pt) == (ak == BuiltinKind::ISize) {
                    // Where size_t / ptrdiff_t is not the natural type of
                    // its width (target.usize_is_fixed: Darwin's `unsigned
                    // long` beside a `long long` uint64_t, wasm32's `long`
                    // beside an `int` one) it is the other one, the alias.
                    var size_is_alias = !self.tu.size_is_fixed(
                        ak == BuiltinKind::ISize,
                    )

                    c->judged[i].int_kind = if (p->cxx_int_alias != size_is_alias) => (ExactFit::Alias)
                                            else => ExactFit::Natural
                }
            }

            if r == ImplicitRank::Exact && a->lit == LitKind::Float {
                c->judged[i].flit_kind = self._flit_code(a, pt, unwrap!(f)->is_imported(), p->cxx_float_alias)
            }

            // An imported overload set is ranked as C++ ranks it (docs:
            // c-cpp.mdx, Overloading), and to C++ an unsuffixed `7` is the
            // identity to its own C type, a conversion to everything else.
            // Kairo's literal takes any integer or float it fits (§5), so
            // without this `f(int)` / `f(unsigned)` / `f(double)` all rank
            // Exact and `f(7)` would be ambiguous. Same code space and
            // tiebreak as a float literal. Kairo's own overloads keep the
            // documented closed list of tiebreaks: none orders an int literal.
            if r == ImplicitRank::Exact && a->lit == LitKind::Int && unwrap!(f)->is_imported() {
                c->judged[i].flit_kind = self._ilit_code(a, pt, p)
            }

            if unwrap!(f)->is_imported() {
                c->judged[i].cxx = self._cxx_rank(&c->judged[i], a, p)
            } else if self._refuses_array(c, a, p, pt) {
                c->refuses_array = true
            }

            if mode == ParamMode::Inout && !a->marked {
                c->inout_unmarked.push(i)
                c->inout_params.push(p)
            }
        }

        // 5. a generic candidate must have deduced every param. In defer mode
        //    an assumed argument deduced nothing, so a gap is assumed too.
        //    An imported template's undeduced defaults are bound first.
        if c->generic && unwrap!(f)->is_imported() {
            c->ded.fill_ffi_defaults(f)
        }

        if c->generic && c->verdict() == Verdict::Assumed && !c->ded.is_complete(f) {
            return
        }

        // A parameter no argument mentions comes from the bounds, then from its
        // default, as a construction's does (_inferred_gap). Not for an
        // operator, a constructor or a call whose home is a generic record or
        // extension left unnamed: such a call names no generic arguments and
        // C++ cannot deduce this one. A bound through a dependent type has no
        // instance to read.
        var open_home = receiver == &null
            && qualifier == &null
            && (self._of_generic_extension(f)
                || decl_generic_params(self._method_owner(f)).size() > 0)
        var bound_why = ""
        if c->generic
            && !open_home
            && !unwrap!(f)->is_imported()
            && !unwrap!(f)->is_operator
            && !decl_is_ctor(f)
            && !c->ded.is_complete(f) {
            if (receiver == &null || !receiver->is_dependent())
                && (qualifier == &null || !qualifier->is_dependent()) {
                bound_why = ConformanceChecking(self.sc).deduce_from_bounds(unwrap!(f), &c->ded)
            }

            var *gap? = c->ded.first_unbound(f)
            var ga    = GenericArgs(self.sc)
            ga.report = false
            ga.fill_defaults(unwrap!(f), &c->ded)
            c->supplied = c->ded.is_complete(f)
            if c->supplied && gap != &null {
                c->reason = self._default_unwritten(unwrap!(f), &c->ded, gap)
                if c->reason.size() > 0 {
                    c->reject()
                    return
                }
            }
        }

        if c->generic && !c->ded.is_complete(f) {
            c->reject()
            c->reason = "could not deduce every generic parameter from the arguments"
            if self._has_callable(args) {
                c->reason += "; a function named as an argument deduces none, write its generic arguments"
            }

            var *gp? = c->ded.first_unbound(f)
            if gp != &null && !unwrap!(f)->is_operator && !decl_is_ctor(f) {
                var pn = self.sc->ctx->get_spelling(unwrap!(gp)->name)
                c->reason += f"; '{pn}' is not deduced, write it, '{self.tu.decl_name(f)}<...>'"
            }

            if bound_why.size() > 0 {
                c->reason += "; " + bound_why
            }

            return
        }

        var *ext? = decl_extension_of(f)
        if ext != &null && !c->ded.is_complete(ext) {
            c->reject()
            c->reason = "could not deduce the extension's generic parameters"
            return
        }

        if c->generic && !decl_is_imported(unwrap!(f)) && !self._values_held(c, unwrap!(f)) {
            return
        }

        if ext != &null && !decl_is_imported(unwrap!(ext)) {
            self._values_held(c, unwrap!(ext))
        }

        if self.infer_record != &null && c->viable() {
            self._inferred_gap(c)
        }
    }

    /// An untyped literal at a Kairo callee's dependent parameter `pt`
    /// waits for the typed arguments, then takes the type they bound
    /// (_judge's order).
    priv fn _lit_waits(self, a: *ArgInfo, pt: *Type?, imported: bool) -> bool {
        return a->lit != LitKind::None && !imported && pt != &null && unwrap!(pt)->is_dependent()
    }

    /// Literal `a` at a parameter `pt` of an imported template whose T another
    /// argument bound: C++ deduces T from the literal as well, and drops the
    /// template where the two disagree. A T that the call wrote, or that the
    /// receiver gives, is not deduced: the literal converts to it.
    priv fn _lit_deduces(self, c: *Candidate, a: *ArgInfo, pt: *Type?) -> bool {
        return c->f != &null
            && unwrap!(c->f)->is_imported()
            && self._plain_lit(a)
            && c->ded.from_argument(pt)
    }

    /// An untyped number or a null.
    priv fn _plain_lit(self, a: *ArgInfo) -> bool {
        return a->lit == LitKind::Int || a->lit == LitKind::Float || a->lit == LitKind::NullPtr
    }

    /// A construction inferring its record's arguments: what its seed
    /// writes (infer_seed) binds the record's parameters before any
    /// argument is ranked, as written generic arguments do. A parameter
    /// the seed leaves as the record's own is left to the arguments; the
    /// instance a nested class is named through binds its owners'.
    priv fn _seed_inferred(self, c: *Candidate) {
        var *rt? = dyn_cast_if_present<RecordType>(
            canon_unqual(self.infer_seed),
        )

        if rt == &null {
            return
        }

        var *rep? = self.infer_record
        var gps   = decl_generic_params(rep)
        for var i: usize = 0; i < rt->args.size() && i < gps.size(); ++i {
            var *gp = gps[i]
            if is_null_addr(gp) || gp->is_pack || GenericArgs::is_own_param(rt->args[i], rep, i) {
                continue
            }

            c->ded.bind(rep, gp->index, rt->args[i])
            c->ded.seeded = true
        }

        if rt->outer != &null {
            c->ded.bind_from_record(rt->outer)
            c->ded.seeded = true
        }
    }

    /// Of a construction inferring its record's arguments: each parameter
    /// of infer_owner that no argument deduced takes its default, as a
    /// written list that stops before it does; one still unbound rejects
    /// `c`, naming it. False when `c` is not viable after.
    priv fn _inferred_gap(self, c: *Candidate) -> bool {
        var *owner?   = self.infer_owner
        var bound_why = ""
        if !c->ded.is_complete(owner) {
            // The record is viable through a bound only where its defaults
            // alone would leave a parameter open.
            var gps = decl_generic_params(owner)
            for var i: usize = 0; i < gps.size(); ++i {
                var *gp = gps[i]
                if !is_null_addr(gp)
                    && !gp->is_pack
                    && !gp->ffi_has_default
                    && gp->default_type == &null
                    && c->ded.lookup(owner, gp->index) == &null {
                    c->supplied = true
                }
            }

            bound_why = ConformanceChecking(self.sc).deduce_from_bounds(unwrap!(owner), &c->ded)
        }

        var ga = GenericArgs(self.sc)
        ga.report = false
        ga.fill_defaults(unwrap!(owner), &c->ded)
        var *gp? = c->ded.first_unbound(owner)
        if gp != &null {
            c->reject()
            var pn = self.sc->ctx->get_spelling(unwrap!(gp)->name)
            var rn = self.tu.decl_name(owner)
            c->reason = f"could not deduce '{pn}' of '{rn}' from the arguments; write it, '{rn}<...>'"
            if bound_why.size() > 0 {
                c->reason += "; " + bound_why
            }

            return false
        }

        return self._values_held(c, unwrap!(owner))
    }

    /// The instance a construction of a generic record infers, by the rule
    /// a generic function call has: each of `cands`, the record's
    /// constructors, is a candidate whose parameters deduce the record's
    /// (_judge, seeded by _seed_inferred, completed by _inferred_gap), and
    /// the overload rules pick one. `seed` is the record as written (its
    /// unwritten parameters its own, or `owner`'s when `owner` is the alias
    /// the construction names); the result is `seed` at what the winner
    /// deduced. Null when no candidate is chosen (reported); with `listed`
    /// set when nothing can be deduced here, an argument only an instance
    /// types, and the construction reads as if its list were complete.
    pub fn infer_construction(self,
                              cands:      unsafe *[*Decl],
                              args:       unsafe *[ArgInfo],
                              seed:       *Type,
                              owner:      *Decl,
                              at:         SourceRange,
                              const name: string,
                              listed:     *bool,
                              expected:   *Type? = &null) -> *Type? {
        *listed = false
        var held = self._infer_enter(seed, owner, expected)
        var r    = OvlResult()
        r = self.resolve(cands, args, true, at, name)
        self._infer_leave(&held)
        if r.outcome == OvlOutcome::Dependent || r.outcome == OvlOutcome::Deferred {
            *listed = true
            return &null
        }

        if r.outcome != OvlOutcome::Selected {
            return &null
        }

        // `Guard(mu)` at a C++ `T&` with no '&' marker: C++ deduces and binds
        // it, where a construction of the instance asks for the marker (SC097E)
        if self._unmarked_lref(&r, args) {
            *listed = true
            return &null
        }

        return self._inferred_type(&r.ded, seed, listed)
    }

    /// An argument with no '&' marker lands on a C++ `T&` of `r`'s winner.
    priv fn _unmarked_lref(self, r: *OvlResult, args: unsafe *[ArgInfo]) -> bool {
        var *f? = r->decl
        if f == &null || !unwrap!(f)->is_imported() {
            return false
        }

        var at: usize = 0
        for var k: usize = 0; k < f->params.size(); ++k {
            var *p = f->params[k]
            if is_null_addr(p) || p->is_self {
                continue
            }

            for var i: usize = 0; i < args->size() && i < r->arg_to_param.size(); ++i {
                if r->arg_to_param[i] == at && !(*args)[i].marked && cxx_lref_inout(f, p, true) {
                    return true
                }
            }

            at += 1
        }

        return false
    }

    /// infer_construction for braces, `Bx { v: 4 }`: each written field is
    /// an argument at that field's declared type `fields[i]`, ranked as a
    /// generic call ranks an argument (_rank_arg, a literal after the typed
    /// ones). Null with `listed` set when a value contradicts another or a
    /// parameter is left: the braces then read as if the list were
    /// complete, as a call does.
    pub fn infer_fields(self,
                        fields:   unsafe *[*Type?],
                        args:     unsafe *[ArgInfo],
                        seed:     *Type,
                        owner:    *Decl,
                        listed:   *bool,
                        expected: *Type? = &null) -> *Type? {
        *listed = true
        var held = self._infer_enter(seed, owner, expected)
        var c    = Candidate()
        c.ded = Deduction(self.sc, self.conv)
        self._seed_inferred(&c)
        var order: [usize]
        var lits:  [usize]
        for var i: usize = 0; i < args->size(); ++i {
            if self._lit_waits(&(*args)[i], (*fields)[i], false) {
                lits.push(i)
            } else {
                order.push(i)
            }
        }

        for var i: usize = 0; i < lits.size(); ++i {
            order.push(lits[i])
        }

        for var oi: usize = 0; oi < order.size() && c.viable(); ++oi {
            var i    = order[oi]
            var *pt? = canon_unqual((*fields)[i])
            if pt == &null || !pt->is_dependent() || (*args)[i].dependent {
                continue
            }

            if self._rank_arg(&c, &(*args)[i], pt, false, ParamMode::Value) == ImplicitRank::None {
                c.reject()
            }
        }

        var ok = c.viable() && self._inferred_gap(&c)
        self._infer_leave(&held)
        if !ok {
            return &null
        }

        *listed = false
        return self._inferred_type(&c.ded, seed, listed)
    }

    /// `seed` at the arguments `ded` deduced; null with `listed` set when
    /// it cannot be formed (a pack no argument opened: `Tup()` is `Tup<>`).
    priv fn _inferred_type(self, ded: *Deduction, seed: *Type, listed: *bool) -> *Type? {
        var *t? = ded->substitute(seed)
        if t == &null {
            *listed = true
        }

        return t
    }

    priv fn _infer_enter(self, seed: *Type, owner: *Decl, expected: *Type?) -> InferHeld {
        var h = InferHeld()
        h.record = self.infer_record
        h.seed   = self.infer_seed
        h.owner  = self.infer_owner
        h.expect = self.expect
        self.infer_record = NameLookup::representative(
            self.tu.record_decl(seed),
        )

        self.infer_seed  = seed
        self.infer_owner = owner
        self.expect      = expected
        return h
    }

    priv fn _infer_leave(self, h: *InferHeld) {
        self.infer_record = h->record
        self.infer_seed   = h->seed
        self.infer_owner  = h->owner
        self.expect       = h->expect
    }

    /// What a call is written to produce, the pattern the type it is
    /// expected to have is matched against: `seed`, the record a construction
    /// infers (infer_seed; null otherwise), else `f`'s declared return type.
    /// Null when there is none.
    pub fn result_pattern(self, f: *FunctionDecl?, seed: *Type?) -> *Type? {
        if seed != &null {
            return seed
        }

        if f == &null || unwrap!(f)->return_type == &null {
            return &null
        }

        return canon_unqual(unwrap!(unwrap!(f)->return_type)->canonical)
    }

    /// `d` bound by matching `res`, what a call is written to produce
    /// (result_pattern), against `expect`, the type it is expected to have
    /// (a `T?` place takes the `T`): `var c: Box<i64> = mk(6)` binds mk's T
    /// to i64 through `Box<T>`. False, `d` as it was, when they do not
    /// match, `res` names no parameter, or `expect` is still dependent (a
    /// generic body's own parameter is no type a literal takes).
    pub fn bind_expected(self, res: *Type?, expect: *Type?, d: *Deduction) -> bool {
        var *r? = canon_unqual(res)
        var *w? = canon_unqual(self.tu.strip_nullable(expect))
        if r == &null || w == &null || !r->is_dependent() || w->is_dependent() {
            return false
        }

        return d->unify(r, w, false) != ImplicitRank::None
    }

    /// The type untyped literal `a`, the only thing left to say what dependent
    /// parameter `pt` of candidate `c` is, takes from the type the call is
    /// expected to have (expect): `var b: Box<i64> = Box(6)` makes the 6 an
    /// i64, as `var x: i64 = 6` does. Null when nothing is expected, the
    /// result does not name `pt`'s parameter, or the literal is no number
    /// that type holds. An integer too big for an integer type still takes
    /// it, so the literal is what is reported (SC075E), as at `var x: u8 =
    /// 300`; a float literal is never taken by an integer type.
    priv fn _expected_literal_type(self, c: *Candidate, a: *ArgInfo, pt: *Type?) -> *Type? {
        if self.expect == &null || (a->lit != LitKind::Int && a->lit != LitKind::Float) {
            return &null
        }

        var sd = Deduction(self.sc, &null)
        if !self.bind_expected(
            self.result_pattern(c->f, self.infer_seed),
            self.expect,
            &sd,
        ) {
            return &null
        }

        var *xt? = sd.substitute(pt)
        if xt == &null || xt->is_dependent() {
            return &null
        }

        if self._rank_literal_arg(a, xt, false) != ImplicitRank::None {
            return xt
        }

        if a->lit == LitKind::Int && self.tu.is_integer(xt) && !self.trial {
            return xt
        }

        return &null
    }

    /// Each value deduced for a parameter of `owner` is one its type holds:
    /// `f(x: Buf<N>)` with an `N: u8` takes no Buf<300>.
    priv fn _values_held(self, c: *Candidate, owner: *Decl) -> bool {
        var gps = decl_generic_params(owner)
        for var i: usize = 0; i < gps.size(); ++i {
            var *gp = gps[i]
            if is_null_addr(gp) || gp->is_pack || !gp->is_const_param || gp->value_type == &null {
                continue
            }

            var *v? = c->ded.lookup(gp->owner, gp->index)
            if v == &null {
                continue
            }

            var *want? = canon_unqual(unwrap!(gp->value_type)->canonical)
            var read   = want != &null && want->is_dependent()
            if read {
                want = c->ded.substitute(want)
            }

            var slot = ValueSlot(self.sc)
            if !slot.holds(unwrap!(v), want, read) {
                c->reject()
                var nm = self.sc->ctx->get_spelling(gp->name)
                c->reason = f"'{nm}' is a value parameter of type '{self.tu.str(want)}', and the deduced value is {slot.why}"
                return false
            }
        }

        return true
    }

    /// The keyword-only parameter `a` was probably meant for, or usize(-1).
    ///
    /// Only asked when the argument does NOT fit the pack, so the answer is
    /// "there is a parameter this would have fitted, and it is unreachable
    /// positionally". Dependent parameters are skipped on both sides: ranking
    /// one unifies into `c->ded`, and this is a speculative probe that must
    /// leave the candidate exactly as it found it.
    priv fn _keyword_only_meant(self,
                                c:        *Candidate,
                                a:        *ArgInfo,
                                params:   *[*ParamDecl],
                                pack_at:  usize,
                                nparams:  usize,
                                receiver: *Type?) -> usize {
        var *pack_ty? = self._param_target(c, *params, pack_at, receiver)
        if pack_ty == &null || pack_ty->is_dependent() {
            return usize::MAX
        }

        if self._rank_arg(c, a, pack_ty, true, ParamMode::Value) != ImplicitRank::None {
            return usize::MAX
        }

        for var j: usize = 0; j < nparams; ++j {
            if !(*params)[j]->keyword_only {
                continue
            }

            var *kt? = self._param_target(c, *params, j, receiver)
            if kt == &null || kt->is_dependent() {
                continue
            }

            if self._rank_arg(c, a, kt, false, (*params)[j]->mode) != ImplicitRank::None {
                return j
            }
        }

        return usize::MAX
    }

    /// The parameter's canonical target type as the ranking loop derives it:
    /// top-level cv dropped, `Self` resolved through the receiver.
    priv fn _param_target(self,
                          c:            *Candidate,
                          const params: [*ParamDecl],
                          j:            usize,
                          receiver:     *Type?) -> *Type? {
        var *p = (params)[j]
        if p->type_ == &null {
            return &null
        }

        var *pt? = unwrap!(p->type_)->canonical
        if pt == &null {
            return &null
        }

        if !p->is_self {
            pt = canon_unqual(pt)
        }

        return c->ded.through_receiver(c->f, canon_unqual(receiver), pt)
    }

    /// `mode` is the parameter's passing mode. `@inout` is judged exactly as
    /// a C++ `T&` parameter is (Conversion::ref_binding, [over.ics.ref]): a
    /// mutable lvalue of T binds Exact, a derived object Converted, a
    /// temporary never. `@move` ranks by VALUE: `f(x)` moves, the call site
    /// writes nothing, and MoveCheck owns what follows. No new ranking rule
    /// lives here; modes restate the reference rules in Kairo terms.
    priv fn _rank_arg(self,
                      c:       *Candidate,
                      a:       *ArgInfo,
                      pt:      *Type?,
                      is_pack: bool,
                      mode:    ParamMode) -> ImplicitRank {
        var cxx = c->f != &null && unwrap!(c->f)->is_imported()
        // A parameter the receiver already decided ranks as the type it is: a
        // literal takes it (§5), an argument converts to it, nothing re-deduces it.
        if c->ded.seeded
            && pt != &null
            && (pt->is_dependent() || pt->in_generic_owner())
            && !self._lit_deduces(c, a, pt) {
            var *s? = c->ded.substitute(pt)
            if s != &null {
                pt = s
            }
        }

        if mode == ParamMode::Inout {
            // The operand's view when marked; the argument itself otherwise
            // (viable; CallTyping warns). A literal is a prvalue and can never
            // be borrowed mutably.
            var *ty? = a->ty
            var cat  = a->cat
            var cst  = a->is_const
            if a->pass_moves {
                cat = Expr::ValueCategory::LValue
            }

            if a->marked {
                ty  = a->inner_ty
                cat = a->inner_cat
                cst = a->inner_const
            }

            if !a->marked && a->lit != LitKind::None {
                return ImplicitRank::None
            }

            if ty == &null || self._names_atomic(a) {
                return ImplicitRank::None
            }

            if unwrap!(pt)->is_dependent() {
                // `fn <T> f(@inout x: T)`: T deduces from the operand's view,
                // then binds as a plain `T&`: a const lvalue does not bind.
                var d = c->ded.unify(pt, ty, true)
                // A C++ `X<T>&` read as `@inout` (cxx_lref_inout) deduces
                // from a derived argument too ([temp.deduct.call]/4.3):
                // getline's `basic_istream<C, T>&` from an istringstream.
                // Unification does that through the reference form.
                if d == ImplicitRank::None && c->f != &null && unwrap!(c->f)->is_imported() {
                    d = c->ded.unify(self.sc->types->cxx_lref(pt), ty, true)
                }

                if d == ImplicitRank::None {
                    return ImplicitRank::None
                }

                var *lref? = self.sc->types->cxx_lref(canon_unqual(ty))
                return unwrap!(self.conv)->ref_binding(lref, cat, cst, RefRel::Same)
            }

            var *lref? = self.sc->types->cxx_lref(pt)
            var r      = unwrap!(self.conv)->implicit_arg(ty, lref, cat, cst)
            // `&a` for `@inout x: [T;]` binds a view of a's storage: a
            // conversion, so an overload taking the array itself wins.
            if r == ImplicitRank::None && a->marked && unwrap!(self.conv)->inout_slice_view(ty, pt, cat, cst) {
                return ImplicitRank::Converted
            }

            return r
        }

        // A pack over one dependent type (`fn <T> f(...xs: T)`, T no type
        // pack) is a run of T's: each element deduces as a lone `x: T`
        // does, so it ranks below as one. An imported pack keeps its own
        // rules (C++ deduces `Args&&...` per element, here).
        var one_type = false
        if is_pack && !cxx && unwrap!(pt)->is_dependent() {
            var *tp? = dyn_cast_if_present<GenericParamType>(pt)
            one_type = tp == &null || !tp->is_pack
        }

        // Pack element: the param's canonical is the pack's generic param
        // (VariadicPackType shares it). Bind nothing: a pack is one slot
        // with many types, and the registry does not model that yet. Accept.
        if is_pack && !one_type {
            // A type pack's element is the argument's own type, by value (a
            // literal its default): that is the instance's element, and what
            // C++'s `T... xs` deduces from the same argument.
            var *pg? = dyn_cast_if_present<GenericParamType>(pt)
            // An imported pack's pattern through a reference: `Args&&...`
            // (emplace_back, make_unique) and `const Ts&...` deduce each
            // element through the reference, as [temp.deduct.call]/3 reads a
            // single `T&&`: any argument binds a forwarding `&&` or a `const
            // &`, only an lvalue a plain `&`. The element is still the
            // argument's value type; C++ re-deduces the reference itself.
            var pref: *Type? = null
            if pg == &null {
                if isa_and_present<CXXRValueRefType>(pt) {
                    pref = cast<CXXRValueRefType>(unwrap!(pt))->referee
                }

                if isa_and_present<CXXLValueRefType>(pt) {
                    pref = cast<CXXLValueRefType>(unwrap!(pt))->referee
                }

                if pref != &null {
                    pg = dyn_cast_if_present<GenericParamType>(
                        canon_unqual(pref),
                    )
                }
            }

            if pg != &null && pg->is_pack {
                if pref != &null
                    && isa_and_present<CXXLValueRefType>(pt)
                    && !canon_has_const(pref)
                    && a->cat != Expr::ValueCategory::LValue {
                    return ImplicitRank::None
                }

                var et: *Type? = null
                if self._forwards_cstr(c->f, a, pt) {
                    // `args: T&&...` of a C++ template: a literal element is
                    // a C string, as for a single forwarding reference.
                    et = self.tu.c_string_ptr_type()
                } else if a->lit != LitKind::None {
                    et = self._literal_default(a, pg)
                } else if a->ty != &null {
                    et = self.tu.as_value(a->ty)
                }

                if et == &null { // `null`, `.V`: no type to deduce an element from.
                    return ImplicitRank::None
                }

                c->ded.push_pack(pg->owner, pg->param_index, et)
                return ImplicitRank::Exact
            }

            if unwrap!(pt)->is_dependent() {
                return ImplicitRank::Converted
            }

            if a->lit != LitKind::None {
                return self._rank_literal_arg(a, pt, cxx)
            }

            return unwrap!(self.conv)->implicit_arg(a->ty, pt, a->cat, a->is_const)
        }

        if a->lit != LitKind::None {
            if unwrap!(pt)->is_dependent() {
                // `fn <T> f(x: T, r: Range<T>)` with `f(n, 0..4)`, `fn <T>
                // add(a: T, b: T)` with `add(u, 2)`: a typed argument deduced
                // T (_judge ranks it first), and the literal takes the type
                // as it takes a concrete parameter's. An imported template's
                // scalar literal still deduces, as C++ has it.
                if !cxx || a->lit == LitKind::Range {
                    var *sp? = c->ded.substitute(pt)
                    if sp != &null && !sp->is_dependent() {
                        return self._rank_literal_arg(a, sp, cxx)
                    }
                }

                // `var b: Box<i64> = Box(6)`, `var x: u8 = id(3)`: with no
                // typed argument to decide, the type the call is expected to
                // have does, as it does for the literal alone.
                if !cxx {
                    var *xt? = self._expected_literal_type(c, a, pt)
                    if xt != &null {
                        var xr = c->ded.unify(pt, xt, true)
                        if xr != ImplicitRank::None {
                            return xr
                        }
                    }
                }

                // `fn <T> f(x: T)` with `f(10)`: T := the literal's default.
                var *def? = self._literal_default(a, pt)
                if self._forwards_cstr(c->f, a, pt) {
                    def = self.tu.c_string_ptr_type()
                }

                if def == &null {
                    return ImplicitRank::None
                }

                var ur = c->ded.unify(pt, def, true)
                // `add(u, 2)` in `fn <U> g(u: U)`: u deduced T := U, a checked
                // parameter of the body being typed, and no literal takes one
                // (TypeUtil::concrete_into_param). Kept viable below every
                // other candidate, so an overload that takes the literal still
                // wins, and a lone one is chosen for CallTyping to refuse the
                // literal at U (SC028E, note at U) instead of "no matching
                // overload" naming T. `pt` may already be U: explicit
                // arguments (`add<U>(u, 2)`) are substituted before ranking,
                // and a self-recursive call binds T := T. A literal fails to
                // unify only with a parameter some argument already bound, so
                // an unbound one of the candidate's own never gets here.
                if ur == ImplicitRank::None && !cxx {
                    var *sp? = c->ded.substitute(pt)
                    if sp != &null && self.tu.concrete_into_param(def, sp) != &null {
                        c->rank = CAND_USER_CONV
                        return ImplicitRank::Converted
                    }
                }

                // A number or a null is a prvalue: it binds no `T &`.
                if self._plain_lit(a)
                    && isa_and_present<CXXLValueRefType>(canon_unqual(pt))
                    && !canon_has_const(cast<CXXLValueRefType>(unwrap!(canon_unqual(pt)))->referee) {
                    return ImplicitRank::None
                }

                // A literal is a prvalue: it binds a deduced `T&&` as its
                // referee matched.
                if ur != ImplicitRank::None && isa_and_present<CXXRValueRefType>(canon_unqual(pt)) {
                    ur = c->ded.rref_rank
                }

                // A list literal reaching a slice or vector is never Exact.
                if ur != ImplicitRank::None
                    && a->lit == LitKind::List
                    && !isa_and_present<FixedArrayType>(canon_unqual(def)) {
                    return ImplicitRank::Converted
                }

                return ur
            }

            return self._rank_literal_arg(a, pt, cxx)
        }

        if a->ty == &null {
            return ImplicitRank::None
        }

        if unwrap!(pt)->is_dependent() {
            var lvalue = a->cat == Expr::ValueCategory::LValue
            var u = c->ded.unify_call_arg(
                c->f,
                pt,
                self._foreign_deduce_arg(c, a, pt),
                lvalue,
                a->is_const,
            )

            if u == ImplicitRank::None {
                var *nt? = self._never_arg(a, pt)
                if nt != &null {
                    u = c->ded.unify_call_arg(c->f, pt, nt, lvalue, a->is_const)
                    // as good as the name's own way to the deduced type
                    if u == ImplicitRank::Exact {
                        u = unwrap!(self.conv)->noexcept_value(a->expr, a->ty, nt)
                    }
                }
            }

            if u == ImplicitRank::None {
                // a view of the argument (`[T; 4]` as `[T;]`, `[T;]` or
                // `[T]` as `[const T;]`) is structural: it holds of a generic
                // body's parameter as of a concrete type, and unification
                // never sees through it; with the element already bound
                // (by the receiver, or written) it is that binding's check
                return c->ded.unify_view(pt, a->ty)
            }

            // Deduction sees types only; a dependent reference still binds by
            // category ([dcl.init.ref]). `X<T>&&` that is not a forwarding
            // reference (a bare `T&&`) takes no lvalue, and a non-const
            // `X<T>&` no rvalue: getline's `basic_istream<C, T>&&` overload
            // tied the `&` one for an ifstream variable.
            var *pc? = canon_unqual(pt)
            var rvalue = a->cat == Expr::ValueCategory::RValue
                || a->cat == Expr::ValueCategory::XValue
            if isa_and_present<CXXRValueRefType>(pc) {
                if lvalue && forwarding_param(c->f, pc) == &null {
                    return ImplicitRank::None
                }

                // Deduction ranked the binding without the category. With
                // it, the binding is the referee's own match: an rvalue
                // binds `X<T>&&` directly, and a forwarding reference
                // deduces the argument's own type and kind
                // ([temp.deduct.call]/3), an identity either way. Ranked
                // as a conversion, a forwarding constructor lost to a
                // `const T&` one that C++ ranks below it.
                return c->ded.rref_rank
            } else if isa_and_present<CXXLValueRefType>(pc) {
                // A MOVE value is only an xvalue by CallTyping's say-so; a plain `T&` borrows it.
                if rvalue
                    && !a->pass_moves
                    && !canon_has_const(cast<CXXLValueRefType>(unwrap!(pc))->referee) {
                    return ImplicitRank::None
                }
            }

            return u
        }

        // A MOVE value passed to a plain `T&` is not moved from: the reference
        // borrows it (`T&` is an `@inout` parameter, c-cpp-calling.md), so
        // it binds as the lvalue it is: the xvalue CallTyping gave it would
        // never bind a non-const lvalue reference, and `ci->ExecuteAction(act)`
        // with a non-copyable `act` had no viable candidate.
        var cat = a->cat
        if a->pass_moves
            && isa_and_present<CXXLValueRefType>(pt)
            && !canon_has_const(cast<CXXLValueRefType>(unwrap!(pt))->referee) {
            cat = Expr::ValueCategory::LValue
        }

        var r = unwrap!(self.conv)->implicit_arg(a->ty, pt, cat, a->is_const)
        // A C/C++ signature reads `size_t` at the target's width: `u32` into
        // `write(int, const void*, size_t)` widens there (Conversion::abi_widen).
        if r == ImplicitRank::None && c->f != &null && unwrap!(c->f)->is_imported() {
            r = unwrap!(self.conv)->abi_widen(a->ty, pt)
        }

        // A tuple literal converts element by element (ExprTyper's
        // check_convertible retypes it once the call is chosen): never
        // Exact, since its own type is not the parameter's.
        if r == ImplicitRank::None && unwrap!(self.conv)->tuple_literal_fits(a->expr, pt) {
            r = ImplicitRank::Converted
        }

        // A function's name at an `@unwind(never)` parameter: the value as it
        // is, as to C++, when no exception leaves the function (_ptr_order),
        // a conversion when its C++ name does not say so.
        if r == ImplicitRank::None {
            r = unwrap!(self.conv)->noexcept_value(a->expr, a->ty, pt)
        }

        return r
    }

    /// Argument `a` at `pt`, a parameter still dependent in a generic body,
    /// once its shape failed to unify. What the call's explicit arguments or
    /// its receiver fix is a known type there, only spelled with the body's
    /// own parameters (`push` on a `[T?]` takes a `T?`), so `a` converts to
    /// it as to a concrete one. A parameter only the other arguments deduce
    /// takes no conversion (`f(a, a)` at `fn <T> f(x: T, y: T?)`), but a
    /// literal does take the type they deduced.
    priv fn _rank_decided(self,
                          c:        *Candidate,
                          a:        *ArgInfo,
                          pt:       *Type?,
                          receiver: *Type?) -> ImplicitRank {
        var want: *Type? = null
        if receiver != &null {
            var *rec? = canon_unqual(receiver)
            var s     = Substitution(self.sc)
            s.bind_from_record(rec)
            want = s.substitute(pt)
            // CallTyping reads the slot a `null` takes its type from through
            // the candidate's own bindings. Once: a pack's elements append.
            if want != &null && c->ded.substitute(pt) == &null {
                c->ded.bind_from_record(rec)
            }
        }

        var cxx     = c->f != &null && unwrap!(c->f)->is_imported()
        var deduced = want == &null && self._lit_deduces(c, a, pt)
        if want == &null && (c->ded.seeded || a->lit != LitKind::None) {
            want = c->ded.substitute(pt)
        }

        if want == &null {
            return ImplicitRank::None
        }

        // `f(l, 1)` on a C++ `f(T, T)` with l: i64: to C++ T is both a long
        // and an int, and the template no candidate; so is a `T *` given a
        // null. Kept viable below every other one: alone, `f(d, 1)` with d: f64
        // takes the literal at f64.
        if deduced {
            c->rank = CAND_LAST
        }

        want = canon_unqual(want)
        if a->lit != LitKind::None {
            return self._rank_literal_arg(a, want, cxx)
        }

        var r = unwrap!(self.conv)->implicit_arg(a->ty, want, a->cat, a->is_const)
        if r == ImplicitRank::None {
            r = unwrap!(self.conv)->noexcept_value(a->expr, a->ty, want)
        }

        return r
    }

    /// A literal is a PRVALUE of whatever type it takes. Against a reference
    /// parameter that makes it the referee exactly (Same) when it takes that
    /// type (§5), a temporary (Converts) when it only fits by conversion, and
    /// Conversion::ref_binding decides from there. The literal has no
    /// reference rule of its own. `cxx`: the candidate is imported
    /// (_rank_float_fit).
    priv fn _rank_literal_arg(self, a: *ArgInfo, pt: *Type?, cxx: bool) -> ImplicitRank {
        var referee: *Type? = null
        if isa_and_present<CXXLValueRefType>(pt) {
            referee = cast<CXXLValueRefType>(unwrap!(pt))->referee
        }

        if isa_and_present<CXXRValueRefType>(pt) {
            referee = cast<CXXRValueRefType>(unwrap!(pt))->referee
        }

        if referee == &null {
            return self._rank_literal(a, pt, cxx)
        }

        var vr = self._rank_literal(a, canon_unqual(referee), cxx)
        var rel =      if (vr == ImplicitRank::Exact) => (RefRel::Same)
                  else if (vr == ImplicitRank::Converted) => (RefRel::Converts)
                  else => RefRel::None
        return unwrap!(self.conv)->ref_binding(
            pt,
            Expr::ValueCategory::RValue,
            false,
            rel,
        )
    }

    /// An untyped literal `a` at float `k` (§5: the literal takes the type):
    /// Exact when it fits `k`, Converted when it rounds to an infinity there.
    /// Never None: a lone candidate stays viable and the typer reports the
    /// literal (SC075E), while any candidate whose float it fits outranks
    /// this one, so `g(70000)` over `g(f16)` / `g(f32)` takes f32. An
    /// imported candidate (`cxx`) ranks Exact whatever the value: its set is
    /// ranked as C++ ranks it (docs: c-cpp-calling.mdx), where a literal's
    /// value never picks the overload.
    priv fn _rank_float_fit(self, a: *ArgInfo, k: BuiltinKind, cxx: bool) -> ImplicitRank {
        return if (cxx || literal_fits_float(a->lit_text, k, true)) => (ImplicitRank::Exact)
               else => ImplicitRank::Converted
    }

    /// Untyped literal `a` takes `t` as it is and fits it: the rank an
    /// argument gets, asked outside a call. Operand typing reads it to tell
    /// whether a literal fits the other literal's default. `viable`: any rank
    /// but None counts, as a selected candidate types its literals; a list
    /// literal at a vector or a slice is Converted and still takes it.
    fn literal_takes(self, a: *ArgInfo, t: *Type?, viable: bool) -> bool {
        var r = self._rank_literal(a, t, false)
        return if (viable) => (r != ImplicitRank::None) else => r == ImplicitRank::Exact
    }

    /// The type untyped number literal `a` takes with nothing expected
    /// (primitives §5 rule 2). COUNT for anything else: no number, a C macro
    /// (its C type is its own), an integer past i128.
    fn literal_default_kind(self, a: *ArgInfo) -> BuiltinKind {
        if a->lit_nat != 255 {
            return BuiltinKind::COUNT
        }

        if a->lit == LitKind::Float {
            return untyped_float_kind(self.sc->ctx, a->lit_text)
        }

        if a->lit != LitKind::Int {
            return BuiltinKind::COUNT
        }

        return untyped_int_kind(
            a->lit_lo,
            a->lit_hi,
            a->lit_big,
            a->lit_neg,
            unwrap!(self.tu.builtin(BuiltinKind::USize))->size_bits as usize,
            a->lit_bits,
        )
    }

    /// Untyped number literals that meet with nothing expected (two operands
    /// of one operator, the arms of an `if`) all take one type: `k`, the one
    /// the literals so far take, joined with literal `a`. COUNT: no such type.
    ///   same kind      the wider of the two defaults, either order:
    ///                  `1.0 + 1e400` is f80 (f128 where there is no f80),
    ///                  `1 + 3000000000` i64
    ///   int and float  the float's default when the int fits it (rounds to
    ///                  a finite value there): `1.0 + 3000000000` is f64
    /// The defaults sit on one chain each (i32 i64 i128; f64 f80 f128 f256
    /// f512) and a literal's default is the first that holds it, so a
    /// literal that does not fit `k` has the wider default. Every integer
    /// default fits every float default, so int-then-float never fails.
    fn literal_join(self, k: BuiltinKind, a: *ArgInfo) -> BuiltinKind {
        var ak = self.literal_default_kind(a)
        if k == BuiltinKind::COUNT || ak == BuiltinKind::COUNT {
            return BuiltinKind::COUNT
        }

        var k_float = builtin_info(k)->is_float()
        if k_float != builtin_info(ak)->is_float() {
            if !k_float {
                return ak
            }

            return if (self.literal_takes(a, self.tu.builtin(k), false)) => (k)
                   else => BuiltinKind::COUNT
        }

        return if (self.literal_takes(a, self.tu.builtin(k), false)) => (k) else => ak
    }

    /// `cxx`: the candidate is imported (_rank_float_fit).
    priv fn _rank_literal(self, a: *ArgInfo, pt: *Type?, cxx: bool) -> ImplicitRank {
        var *target? = self.tu.strip_nullable(pt)
        match a->lit {
            case LitKind::Int {
                var k = self.tu.kind_of(target)
                if k == BuiltinKind::COUNT {
                    return ImplicitRank::None
                }

                if builtin_info(k)->is_float() {
                    return self._rank_float_fit(a, k, cxx)
                }

                var pb = unwrap!(self.tu.builtin(BuiltinKind::USize))->size_bits as usize
                return if (literal_fits_int(
                           a->lit_lo,
                           a->lit_hi,
                           a->lit_big,
                           a->lit_neg,
                           k,
                           pb,
                           a->lit_bits,
                       )) => (ImplicitRank::Exact)
                       else => ImplicitRank::None
            } case LitKind::Float {
                if !self.tu.is_float(target) {
                    return ImplicitRank::None
                }

                return self._rank_float_fit(a, self.tu.kind_of(target), cxx)
            } case LitKind::Null {
                return if (self.tu.nullable_inner(pt) != &null) => (ImplicitRank::Exact)
                       else => ImplicitRank::None
            } case LitKind::NullPtr {
                // `&null` is C++'s `nullptr`: it IS a `std::nullptr_t` (identity),
                // and only converts to a pointer ([conv.ptr]). Ranked apart so
                // `It(std::nullptr_t)` beats `It(int *)` as it does in clang
                // instead of tying it.
                if self.tu.is_nullptr_t(target) {
                    return ImplicitRank::Exact
                }

                // A raw function pointer holds the null address too (a C
                // callback parameter takes `&null`).
                var *fpt? = canon_unqual(target)
                if fpt != &null
                    && isa<FunctionPointerType>(fpt)
                    && cast<FunctionPointerType>(fpt)->is_raw {
                    return ImplicitRank::Converted
                }

                return if (self.tu.pointee(target) != &null) => (ImplicitRank::Converted)
                       else => ImplicitRank::None
            } case LitKind::List {
                return self._rank_list(a, pt, cxx)
            } case LitKind::Set {
                return self._rank_list(a, pt, cxx)
            } case LitKind::Map {
                return self._rank_list(a, pt, cxx)
            } case LitKind::Range {
                return self._rank_range(a, pt, cxx)
            } case LitKind::Tuple {
                return self._rank_tuple(a, pt, cxx)
            } case LitKind::Variant {
                // `.V` TAKES the parameter's enum when it has a variant of
                // that name (§5, as a literal takes its type); it converts to
                // nothing else.
                var *et? = self._variant_enum(target)
                if et == &null {
                    return ImplicitRank::None
                }

                var *en = cast<EnumDecl>(
                    unwrap!(self.tu.pattern_of(self.tu.record_decl(et))),
                )

                return if (self.tu.variant_named(en, a->lit_name) >= 0) => (ImplicitRank::Exact)
                       else => ImplicitRank::None
            } default {
                return ImplicitRank::None
            }
        }
    }

    /// The enum a `.V` argument takes from parameter type `pt`, or null
    /// when `pt` is not one. A reference is read through to its referee and
    /// a nullable to its inner type. Ranking and the ambiguity hint both ask,
    /// and must agree on which enum a parameter offers.
    priv fn _variant_enum(self, pt: *Type?) -> *Type? {
        if pt == &null {
            return &null
        }

        var *t? = pt
        if isa<CXXLValueRefType>(t) {
            t = cast<CXXLValueRefType>(t)->referee
        } else if isa<CXXRValueRefType>(t) {
            t = cast<CXXRValueRefType>(t)->referee
        }

        t = canon_unqual(self.tu.strip_nullable(canon_unqual(t)))
        if t == &null {
            return &null
        }

        var *rd? = self.tu.record_decl(t)
        if rd == &null {
            return &null
        }

        if dyn_cast_if_present<EnumDecl>(self.tu.pattern_of(rd)) == &null {
            return &null
        }

        return t
    }

    /// A list literal TAKES its parameter's type (§5), so nothing is converted;
    /// the rank says which target it took. `[T; N]` with N == count is the
    /// literal's own type and ranks as the worst element does. Slice and Vector
    /// are Converted, and unordered against each other: with only those two
    /// overloads the call is ambiguous, as in C++.
    ///
    /// A set or map literal takes its parameter's set or map type and ranks
    /// as its worst element (key or value) does: that type is the only one
    /// it can take. `{}` is a set literal that takes a map type too.
    priv fn _rank_list(self, a: *ArgInfo, pt: *Type?, cxx: bool) -> ImplicitRank {
        var *target? = canon_unqual(self.tu.strip_nullable(pt))
        if target == &null {
            return ImplicitRank::None
        }

        if a->lit == LitKind::Set || a->lit == LitKind::Map {
            var ek:    *Type? = null
            var ev:    *Type? = null
            var is_map        = self.tu.map_key_value(target, &ek, &ev)
            if a->lit == LitKind::Set {
                if a->elems_n == 0 && is_map {
                    return ImplicitRank::Exact
                }

                ek = if (self.tu.is_set_like(target)) => (self.tu.container_elem(
                         target,
                     ))
                     else => &null
            }

            if ek == &null || (a->lit == LitKind::Map && ev == &null) {
                return ImplicitRank::None
            }

            var worst = ImplicitRank::Exact
            for var i: usize = 0; i < a->elems_n; ++i {
                var *want? = if (a->lit == LitKind::Map && i % 2 == 1) => (ev) else => ek
                var r      = self._rank_elem(&self.list_shapes[a->elems_lo + i], unwrap!(want), cxx)
                if r == ImplicitRank::None {
                    return ImplicitRank::None
                }

                if r == ImplicitRank::Converted {
                    worst = ImplicitRank::Converted
                }
            }

            return worst
        }

        // A lane vector or mask: exactly N elements, each converting to the
        // lane type (`bool` for a mask); Converted, never Exact.
        var *lv? = as_lane(target)
        if lv != &null {
            if a->elems_n != (lv->lanes as usize) {
                return ImplicitRank::None
            }

            var *le? = lane_elem_of(self.sc, unwrap!(lv))
            for var i: usize = 0; i < a->elems_n; ++i {
                if self._rank_elem(&self.list_shapes[a->elems_lo + i], unwrap!(le), cxx) == ImplicitRank::None {
                    return ImplicitRank::None
                }
            }

            return ImplicitRank::Converted
        }

        var is_array = false
        if isa<FixedArrayType>(target) {
            var *at = cast<FixedArrayType>(target)
            if at->is_incomplete || at->size_bits != (a->elems_n as u64) {
                return ImplicitRank::None
            }

            is_array = true
        } else if !self.tu.is_slice(target) && !self.tu.is_vector_like(target) {
            return ImplicitRank::None
        }

        var *elem? = self.tu.container_elem(target)
        if elem == &null {
            return ImplicitRank::None
        }

        var worst = ImplicitRank::Exact
        for var i: usize = 0; i < a->elems_n; ++i {
            var *el = &self.list_shapes[a->elems_lo + i]
            var r   = self._rank_elem(el, elem, cxx)
            if r == ImplicitRank::None {
                return ImplicitRank::None
            }

            if r == ImplicitRank::Converted {
                worst = ImplicitRank::Converted
            }
        }

        if !is_array {
            return ImplicitRank::Converted
        }

        return worst
    }

    /// A tuple literal that waited for its parameter (list_literal_shape)
    /// takes the parameter's tuple of its arity, element by element, as a
    /// typed one converts (Conversion::tuple_literal_fits): Exact when every
    /// element is, else Converted.
    priv fn _rank_tuple(self, a: *ArgInfo, pt: *Type?, cxx: bool) -> ImplicitRank {
        var *tt? = unwrap!(self.conv)->tuple_literal_target(pt, a->elems_n)
        if tt == &null {
            return ImplicitRank::None
        }

        var elems = self.tu.tuple_elems(tt)
        var worst = ImplicitRank::Exact
        for var i: usize = 0; i < a->elems_n; ++i {
            var r = self._rank_elem(
                &self.list_shapes[a->elems_lo + i],
                elems[i],
                cxx,
            )

            if r == ImplicitRank::None {
                return ImplicitRank::None
            }

            if r == ImplicitRank::Converted {
                worst = ImplicitRank::Converted
            }
        }

        return worst
    }

    /// The lang record a range literal of form `form` builds.
    priv fn _range_record(self, form: u32) -> WellKnownType {
        if (form & RANGE_HAS_END) == 0 {
            return WellKnownType::RangeFrom
        }

        if (form & RANGE_HAS_BEGIN) == 0 {
            return WellKnownType::RangeTo
        }

        return WellKnownType::Range
    }

    /// A range literal TAKES its parameter's range type (§5) when that is
    /// the record of its form over an integer every bound fits; it converts
    /// to nothing else.
    priv fn _rank_range(self, a: *ArgInfo, pt: *Type?, cxx: bool) -> ImplicitRank {
        var *target? = canon_unqual(self.tu.strip_nullable(pt))
        if target == &null || !self.tu.is_lang(target, self._range_record(a->lit_bits)) {
            return ImplicitRank::None
        }

        var args = self.tu.record_args(target)
        if args.size() != 1 || is_null_addr(args[0]) || !self.tu.is_integer(args[0]) {
            return ImplicitRank::None
        }

        for var i: usize = 0; i < a->elems_n; ++i {
            var *el = &self.list_shapes[a->elems_lo + i]
            if self._rank_elem(el, args[0], cxx) != ImplicitRank::Exact {
                return ImplicitRank::None
            }
        }

        return ImplicitRank::Exact
    }

    /// The type a range literal has where nothing asks for one: its record
    /// over the join of its bounds' defaults or types, `usize` for `..`. Null
    /// when a bound is typed only per instance (fewer shapes than written
    /// bounds): the range has no type of its own to deduce from.
    priv fn _range_default(self, a: *ArgInfo) -> *Type? {
        var written = (a->lit_bits & RANGE_HAS_BEGIN) + (a->lit_bits & RANGE_HAS_END) / RANGE_HAS_END
        if a->elems_n < written as usize {
            return &null
        }

        var e: *Type? = null
        for var i: usize = 0; i < a->elems_n; ++i {
            var *t? = self._shape_default(
                &self.list_shapes[a->elems_lo + i],
                &null,
            )

            if t == &null {
                return &null
            }

            e = unwrap!(self.conv)->join(e, t)
            if e == &null {
                return &null
            }
        }

        if e == &null {
            e = self.tu.builtin(BuiltinKind::USize)
        }

        var ra: [*Type]
        ra.push(unwrap!(e))
        return self.tu.lang_record(self._range_record(a->lit_bits), &ra)
    }

    /// One element against the container's element type: its literal shape
    /// (a nested list, range or tuple through its own elements) or its type.
    /// `cxx`: the candidate is imported (_rank_float_fit).
    priv fn _rank_elem(self, el: *ListShape, elem: *Type, cxx: bool) -> ImplicitRank {
        if el->lit != LitKind::None {
            var sub = el->literal_arg()
            return self._rank_literal(&sub, elem, cxx)
        }

        if el->ty != &null {
            var r = unwrap!(self.conv)->implicit(el->ty, elem)
            return if (r == ImplicitRank::None) => (
                unwrap!(self.conv)->noexcept_value(el->expr, el->ty, elem)
            ) else => r
        }

        return ImplicitRank::None
    }

    /// `pt` is the (dependent) parameter the default will be unified against;
    /// only a list reads it, to choose which container its default is.
    priv fn _literal_default(self, a: *ArgInfo, pt: *Type?) -> *Type? {
        match a->lit {
            case LitKind::Int {
                var pb = unwrap!(self.tu.builtin(BuiltinKind::USize))->size_bits as usize
                if literal_fits_int(
                    a->lit_lo,
                    a->lit_hi,
                    a->lit_big,
                    a->lit_neg,
                    BuiltinKind::I32,
                    pb,
                    a->lit_bits,
                ) {
                    return self.tu.builtin(BuiltinKind::I32)
                }

                if literal_fits_int(
                    a->lit_lo,
                    a->lit_hi,
                    a->lit_big,
                    a->lit_neg,
                    BuiltinKind::I64,
                    pb,
                    a->lit_bits,
                ) {
                    return self.tu.builtin(BuiltinKind::I64)
                }

                if literal_fits_int(
                    a->lit_lo,
                    a->lit_hi,
                    a->lit_big,
                    a->lit_neg,
                    BuiltinKind::U64,
                    pb,
                    a->lit_bits,
                ) {
                    return self.tu.builtin(BuiltinKind::U64)
                }

                if literal_fits_int(
                    a->lit_lo,
                    a->lit_hi,
                    a->lit_big,
                    a->lit_neg,
                    BuiltinKind::I128,
                    pb,
                    a->lit_bits,
                ) {
                    return self.tu.builtin(BuiltinKind::I128)
                }

                return self.tu.builtin(BuiltinKind::U128)
            } case LitKind::Float {
                return self.tu.builtin(
                    untyped_float_kind(self.sc->ctx, a->lit_text),
                )
            }

            // `&null` deduces `std::nullptr_t` as C++'s `nullptr` does: a
            // forwarding `Args&&` then forwards a nullptr, which the callee
            // converts to whatever pointer it takes.
            case LitKind::NullPtr {
                return self.tu.nullptr_t_type()
            } case LitKind::List {
                return self._list_default(a->lit, a->elems_lo, a->elems_n, pt)
            } case LitKind::Set {
                return self._list_default(a->lit, a->elems_lo, a->elems_n, pt)
            } case LitKind::Map {
                return self._list_default(a->lit, a->elems_lo, a->elems_n, pt)
            } case LitKind::Range {
                return self._range_default(a)
            } case LitKind::Tuple {
                return self._tuple_default(a, pt)
            }

            // `.V` has no type of its own to deduce a `T` from.
            case LitKind::Variant {
                return &null
            } default {
                return &null
            }
        }
    }

    /// One element shape's own type: a literal's default (at `want`, the
    /// element type its parameter asks for, when known), else its type.
    priv fn _shape_default(self, el: *ListShape, want: *Type?) -> *Type? {
        if el->lit != LitKind::None {
            var sub = el->literal_arg()
            return self._literal_default(&sub, want)
        }

        return el->ty
    }

    /// The tuple a waiting tuple literal is where its parameter is
    /// dependent: each element's own default, at that element of `pt` when
    /// `pt` is a tuple of its arity. Null when an element has none (`null`):
    /// nothing deduces from it.
    priv fn _tuple_default(self, a: *ArgInfo, pt: *Type?) -> *Type? {
        var *tt?           = unwrap!(self.conv)->tuple_literal_target(pt, a->elems_n)
        var elems: [*Type]
        for var i: usize = 0; i < a->elems_n; ++i {
            var want: *Type? = null
            if tt != &null {
                want = self.tu.tuple_elems(tt)[i]
            }

            var *t? = self._shape_default(
                &self.list_shapes[a->elems_lo + i],
                want,
            )

            // an element is a value, as type_tuple_literal has it
            var *v? = if (t != &null) => (canon_unqual(self.tu.as_value(t))) else => &null
            if v == &null {
                return &null
            }

            elems.push(v)
        }

        return self.tu.tuple_of(&elems)
    }

    /// The type a list, set or map literal (`kind`) takes when its
    /// parameter is dependent: the join of its elements' own defaults (a
    /// map's keys and values apart), a list in whichever container `pt` asks
    /// for (an array when it asks for nothing).
    priv fn _list_default(self, kind: LitKind, lo: usize, n: usize, pt: *Type?) -> *Type? {
        var *target?        = canon_unqual(self.tu.strip_nullable(pt))
        var ept:     *Type? = null
        var vpt:     *Type? = null
        if kind == LitKind::Map {
            self.tu.map_key_value(target, &ept, &vpt)
        } else if target != &null {
            ept = self.tu.container_elem(target)
        }

        // [0]: the elements, or a map's keys; [1]: a map's values
        var e: [*Type?]
        e.push(null)
        e.push(null)
        for var i: usize = 0; i < n; ++i {
            var slot:  usize = if (kind == LitKind::Map) => (i % 2) else => 0
            var *want?       = if (slot == 1) => (vpt) else => ept
            var *t? = self._shape_default(&self.list_shapes[lo + i], want)
            if t == &null {
                return &null
            }

            var *j? = unwrap!(self.conv)->join(e[slot], t)
            if j == &null {
                return &null
            }

            e[slot] = j
        }

        if e[0] == &null {
            return &null
        }

        if kind == LitKind::Map {
            return self.tu.map_of(e[0], e[1])
        }

        if kind == LitKind::Set {
            return self.tu.set_of(e[0])
        }

        if target != &null && self.tu.is_vector_like(target) {
            return self.tu.vector_of(e[0])
        }

        if target != &null && self.tu.is_slice(target) {
            return self.tu.slice_of(e[0])
        }

        return self.sc->types->array(unwrap!(e[0]), n as u64)
    }

    /// # diagnostics

    /// `from` points at u8 or i8 (or byte) and `to` at C's `char`.
    /// A string literal at a C string parameter of an imported function:
    /// its static, NUL-terminated bytes are the `const char *`
    /// already, so it converts without a `string` being made (CallTyping
    /// marks it, StringLowering passes the bytes). Exact, as C++ ranks it: a
    /// generic overload then loses the tie. Imported callees
    /// only: a Kairo function's `*const u8` parameter keeps its own
    /// rules, and never `@inout`, which needs a place.
    priv fn _c_string_literal_arg(self,
                                  f:    *FunctionDecl?,
                                  a:    *ArgInfo,
                                  pt:   *Type?,
                                  mode: ParamMode) -> bool {
        if f == &null || !f->is_imported() || mode == ParamMode::Inout || a->marked {
            return false
        }

        if self.tu.c_string_literal(a->expr) == &null {
            return false
        }

        return self.tu.is_c_string_param(pt)
    }

    /// `a` is a string literal at an imported template's forwarding
    /// reference `pt` (`T&&`, toml++'s `value_or(T&& default)`): T is a C
    /// string, never builtin::string, which no C++ template expects (the
    /// rule for `T`). C++ itself deduces `const char(&)[N]`,
    /// which Kairo cannot spell; the decayed pointer is what every such
    /// template also takes. Also true for `pt` already substituted to
    /// `const char*&&`.
    priv fn _forwards_cstr(self, f: *FunctionDecl?, a: *ArgInfo, pt: *Type?) -> bool {
        if f == &null || (!f->is_imported()) || a->marked || pt == &null {
            return false
        }

        if self.tu.c_string_literal(a->expr) == &null {
            return false
        }

        var *u? = canon_unqual(pt)
        // spdlog's `debug(const T& msg)`: C++ deduces T as the array, and the
        // decayed pointer is as good to every such template; a Kairo string
        // there would be a builtin::string no formatter knows.
        if u != &null && isa<CXXLValueRefType>(u) {
            var *lr = cast<CXXLValueRefType>(u)->referee
            return !is_null_addr(lr)
                && isa_and_present<GenericParamType>(canon_unqual(lr))
                && canon_quals(lr) == QUAL_CONST
        }

        if u == &null || (!isa<CXXRValueRefType>(u)) {
            return false
        }

        var *rr = cast<CXXRValueRefType>(u)->referee
        if isa<GenericParamType>(rr) && canon_quals(rr) == 0 {
            return true
        }

        return self.tu.is_c_string_param(canon_unqual(rr))
    }

    /// The `@unwind(never)` form of `a`'s type, which the parameter `pt` of
    /// that form deduces from, when `a` goes there by name
    /// (Conversion::noexcept_value); null otherwise.
    priv fn _never_arg(self, a: *ArgInfo, pt: *Type?) -> *Type? {
        var *pf? = never_raw_fn(self.tu.strip_nullable(self.tu.as_value(pt)))
        var *af? = dyn_cast_if_present<FunctionPointerType>(canon_unqual(a->ty))
        if pf == &null || !pf->is_noexcept || af == &null || !af->is_raw {
            return &null
        }

        var *nt? = self.sc->types->fn_with_raw(af, true, true)
        return if (unwrap!(self.conv)->noexcept_value(a->expr, a->ty, nt) != ImplicitRank::None) => (nt)
               else => &null
    }

    /// The type a by-value parameter of an imported template deduces from
    /// `a`. To C++ a string literal is `const char[N]`, which a by-value
    /// `T` deduces as `const char *` ([temp.deduct.call]/2): deduced from
    /// the Kairo `string` instead, `template<class T> f(T)` was instantiated
    /// on builtin::string, which no C++ template expects. CallTyping
    /// then sees the substituted `const char *` slot and passes the bytes,
    /// as for a written C string parameter. A reference parameter is left
    /// alone: C++ deduces the ARRAY there, which Kairo cannot spell.
    priv fn _foreign_deduce_arg(self, c: *Candidate, a: *ArgInfo, pt: *Type?) -> *Type? {
        if c->f == &null || (!unwrap!(c->f)->is_imported()) || a->marked {
            return a->ty
        }

        if self._forwards_cstr(c->f, a, pt) {
            return self.tu.c_string_ptr_type()
        }

        var *u? = canon_unqual(pt)
        if u == &null || isa<CXXLValueRefType>(u) || isa<CXXRValueRefType>(u) {
            return a->ty
        }

        if self.tu.c_string_literal(a->expr) == &null {
            return a->ty
        }

        return self.tu.c_string_ptr_type()
    }

    /// `t` is an associated type of a type parameter (`J::Item`) or a lane
    /// query over one (`__builtin_simd_mask<V>`), under nullables, pointers and
    /// qualifiers: a type no argument deduces.
    priv fn _non_deduced(self, t: *Type?) -> bool {
        var *u? = if (t != &null) => (canon_unqual(t)) else => &null
        while u != &null {
            if isa<AssocType>(u) || isa<LaneQueryType>(u) {
                return u->is_dependent()
            }

            if isa<NullableType>(u) {
                u = canon_unqual(cast<NullableType>(u)->inner)
            } else if isa<PointerType>(u) {
                u = canon_unqual(cast<PointerType>(u)->pointee)
            } else {
                return false
            }
        }

        return false
    }

    /// The imported record a C++ user-defined conversion would build for
    /// parameter `pt` of the imported callee `f`, or null: `pt` by
    /// value, `const T&` or `T&&` (a temporary binds neither `T&` nor a
    /// Kairo `@inout`), T a C++ class.
    priv fn _cxx_conv_target(self, f: *FunctionDecl?, a: *ArgInfo, pt: *Type?) -> *Type? {
        if f == &null || (!f->is_imported()) || a->marked || pt == &null || pt->is_dependent() {
            return &null
        }

        var *t? = pt
        if isa<CXXLValueRefType>(t) {
            t = cast<CXXLValueRefType>(t)->referee
            if !canon_has_const(t) {
                return &null
            }
        } else if isa<CXXRValueRefType>(t) {
            t = cast<CXXRValueRefType>(t)->referee
        }

        t = canon_unqual(t)
        if t == &null || (!isa<RecordType>(t)) {
            return &null
        }

        if !self.tu.is_cxx_record(t) {
            return &null
        }

        return t
    }

    /// How C++ would reach the record `to` from `a` with ONE
    /// user-defined conversion, `'View(const char *)'` or `'operator B'`,
    /// or "" when it would not. A standard conversion may precede a
    /// converting constructor ([over.ics.user]), never a second user one,
    /// so the constructor's parameter is judged on the builtin lattice; a
    /// string literal is C++'s `const char[N]`, which a C string parameter
    /// takes.
    priv fn _cxx_conv_via(self, f: *FunctionDecl?, a: *ArgInfo, to: *Type) -> string {
        var *from? = if (a->ty != &null) => (self.tu.as_value(a->ty)) else => &null
        var lit = self.tu.c_string_literal(a->expr) != &null
        if from != &null && (!lit) {
            var *cop? = unwrap!(self.conv)->cxx_conversion_op(from, to)
            if cop != &null {
                return f"'operator {self.tu.str(to)}\x27"
            }
        }

        if from == &null && (!lit) {
            return ""
        }

        var hand = self._cxx_ctor_by_hand(a, from, lit, to)
        if hand != "" {
            return hand
        }

        // What the hand search cannot see (a constructor template, a
        // defaulted trailing parameter, a consteval or lazily declared
        // constructor), clang answers. Only for what C++ itself
        // sees at the boundary: a string literal (`const char[N]`, decayed)
        // or a C++ class value. A Kairo `string` VALUE stays out: the docs
        // give it `.c_str()`, so no implicit route into C++ (c-cpp.mdx).
        if self.sc->foreign == &null {
            return ""
        }

        var src:   *Type? = null
        var cat           = a->cat
        var lit_n: u64    = 0
        if lit {
            src = self.tu.c_string_ptr_type()
            cat = Expr::ValueCategory::RValue
            lit_n = LowerSynth(self.sc).c_literal_extent(
                self.tu.c_string_literal(a->expr),
            )
        } else {
            var *fu? = canon_unqual(from)
            if fu == &null || (!isa<RecordType>(fu)) {
                return ""
            }

            if !self.tu.is_cxx_record(fu) {
                return ""
            }

            src = from
            if a->is_const && cat != Expr::ValueCategory::RValue {
                src = self.sc->types->qualified(canon_unqual(from), QUAL_CONST)
            }
        }

        if unwrap!(self.sc->foreign)->cxx_converts(f, src, cat, to, lit_n) {
            return f"'{self.tu.str(to)}({self.tu.str(src)})\x27"
        }

        return ""
    }

    /// _cxx_conv_via's own search: a non-template constructor of exactly one
    /// parameter, judged on the builtin lattice. Kept ahead of clang: it
    /// needs no header set, so it also answers where none is reachable.
    priv fn _cxx_ctor_by_hand(self, a: *ArgInfo, from: *Type?, lit: bool, to: *Type) -> string {
        var *body? = self.sc->body_of(self.tu.record_decl(to))
        var *dc?   = NameLookup::context_of(body)
        if dc == &null {
            return ""
        }

        var cell = self.sc->lookup.in_context(dc, DeclName::ctor())
        if !cell.found() {
            return ""
        }

        for var i: usize = 0; i < unwrap!(cell.cell)->size(); ++i {
            var *k? = dyn_cast_if_present<FunctionDecl>(unwrap!(cell.cell)->get(i))
            if k == &null
                || k->is_poisoned()
                || k->ffi_explicit
                || k->transfer != TransferKind::NotTransfer {
                continue
            }

            var nreal: usize       = 0
            var only:  *ParamDecl? = null
            for var j: usize = 0; j < k->params.size(); ++j {
                if !is_null_addr(k->params[j]) && (!k->params[j]->is_self) {
                    nreal += 1
                    only = k->params[j]
                }
            }

            if nreal != 1 || unwrap!(only)->type_ == &null || unwrap!(unwrap!(only)->type_)->canonical == &null {
                continue
            }

            var *qt? = unwrap!(unwrap!(only)->type_)->canonical
            var ok   = false
            if lit {
                ok = self.tu.is_c_string_param(qt)
            } else {
                var *qv? = qt
                if isa_and_present<CXXLValueRefType>(qv) {
                    qv = cast<CXXLValueRefType>(unwrap!(qv))->referee
                } else if isa_and_present<CXXRValueRefType>(qv) {
                    qv = cast<CXXRValueRefType>(unwrap!(qv))->referee
                }

                ok = unwrap!(self.conv)->implicit_builtin(
                    canon_unqual(from),
                    canon_unqual(qv),
                ) != ImplicitRank::None
            }

            if ok {
                return f"'{self.tu.str(to)}({self.tu.str(qt)})\x27"
            }
        }

        return ""
    }

    /// A `fn` value (`a`: a closure or a variable of `fn` type) offered to
    /// a raw `unsafe fn` parameter `pt`: the conversion that never holds,
    /// since the value may capture.
    priv fn _raw_fn_from_capturing(self, a: *ArgInfo, pt: *Type?) -> bool {
        if a->ty == &null || pt == &null || unwrap!(a->ty)->canonical == &null || pt->canonical == &null {
            return false
        }

        var *from? = canon_unqual(unwrap!(a->ty)->canonical)
        var *to?   = canon_unqual(pt->canonical)
        if !isa_and_present<FunctionPointerType>(from)
            || !isa_and_present<FunctionPointerType>(to) {
            return false
        }

        return cast<FunctionPointerType>(unwrap!(to))->is_raw && !cast<FunctionPointerType>(unwrap!(from))->is_raw
    }

    priv fn _c_string_reinterpret(self, from: *Type?, to: *Type?) -> bool {
        if from == &null || to == &null {
            return false
        }

        var *fp? = self.tu.pointee(canon_unqual(from))
        var *tp? = self.tu.pointee(canon_unqual(to))
        if fp == &null || tp == &null {
            return false
        }

        if !self.tu.is_builtin(canon_unqual(tp), BuiltinKind::CChar) {
            return false
        }

        var fk = self.tu.kind_of(canon_unqual(fp))
        return fk == BuiltinKind::U8 || fk == BuiltinKind::I8 || fk == BuiltinKind::Byte
    }

    /// `a` is a range subscript of a mutable vector, slice or array that
    /// was read as `[const T;]` where the slice `to` wants `[T;]` of the same T: its
    /// place form would have given the `[T;]`. A const container, or one
    /// whose elements are const, has no writable view to suggest.
    pub fn read_range_of_mutable(self, e: *Expr?, ty: *Type?, to: *Type?) -> bool {
        var *s? = if (e != &null) => (dyn_cast_if_present<SubscriptExpr>(
                      self.tu.strip_parens(unwrap!(e)),
                  ))
                  else => null
        if s == &null
            || s->place_ctx != PlaceCtx::Read as u8
            || !isa_and_present<RangeExpr>(self.tu.strip_parens(s->index))
            || s->base->type_ == &null
            || canon_has_const(s->base->type_) {
            return false
        }

        var *bt? = canon_unqual(s->base->type_)
        var *be? = self.tu.element_of(bt)
        if self.tu.is_vector_like(bt) || self.tu.is_slice(bt) {
            var ba = self.tu.record_args(bt)
            be = if (ba.size() == 1) => (ba[0]) else => null
        }

        // `[T;]` views as the argument's `[const T;]`: the argument is the
        // parameter's type with only the element's const added.
        return be != &null
            && !canon_has_const(be)
            && self.conv != &null
            && unwrap!(self.conv)->views_as_const_slice(to, ty)
    }

    /// What to say for a range subscript read as `[const T;]` where a
    /// `[T;]` is wanted (read_range_of_mutable): an argument is a read, so
    /// `v[a..b]` took `op []`; only a `var` binding takes the place form
    /// (ExprTyping.md#the-split-subscript). `shown` is the type to bind.
    pub fn range_view_hint(self, e: *Expr, shown: *Type?) -> string {
        var src = string("v[a..b]")
        if !is_null_addr(self.tu.sc->ctx) && !is_null_addr(self.tu.sc->ctx->sm) {
            src = self.tu.sc->ctx->sm->get_text(e->range)
        }

        return f"a range subscript passed as an argument is read through 'op []'; bind a writable view first: 'var s: {self.tu.str(shown)} = {src}'"
    }

    /// The borrowing binder (BinderBorrow) a failed call changes: the
    /// object of a method a candidate refused for its constness, an
    /// argument such a candidate refused, or an address `&x` of one.
    priv fn _borrowed_in_call(self,
                              cs:    *[Candidate],
                              margs: unsafe *[ArgInfo],
                              fargs: unsafe *[ArgInfo]) -> *VariableDecl? {
        var const_reject = false
        for var i: usize = 0; i < cs->size(); ++i {
            if (*cs)[i].const_reject {
                const_reject = true
            }
        }

        if const_reject && self.call_callee != &null {
            var *cb? = borrowed_binder_of(self.call_callee)
            if cb != &null {
                return cb
            }
        }

        var lists: [unsafe *[ArgInfo]]
        lists.push(margs)
        lists.push(fargs)
        for var l: usize = 0; l < lists.size(); ++l {
            var unsafe *as_ = lists[l]
            if as_ == &null {
                continue
            }

            for var i: usize = 0; i < as_->size(); ++i {
                var *e? = (*as_)[i].expr
                if e == &null {
                    continue
                }

                var *x? = self.tu.strip_parens(e)
                var addr = x != &null
                    && isa<UnaryOperatorExpr>(x)
                    && cast<UnaryOperatorExpr>(x)->op_token.kind == TokenKind::OpAmp
                if addr || const_reject {
                    var *ab? = borrowed_binder_of(e)
                    if ab != &null {
                        return ab
                    }
                }
            }
        }

        return &null
    }

    /// SC107E's note: the skipped C++ default, spelled, at its parameter.
    priv fn _note_unfolded(self, b: *DiagBuilder, p: *ParamDecl?) {
        if p == &null || !unwrap!(p)->cxx_default.at.is_valid() {
            return
        }

        var *pd  = unwrap!(p)
        var text = self.sc->ctx->sm->get_text(pd->cxx_default.at)
        b->note(
            pd->cxx_default.at.start,
            f"'{self.tu.param_name(pd)}' defaults to '{text}', which is not a constant Kairo can pass in its place; pass it explicitly",
        )->child_first(pd->cxx_default.at)
    }

    priv fn _report_no_viable(self,
                              cs:         *[Candidate],
                              at:         SourceRange,
                              const name: string,
                              margs:      unsafe *[ArgInfo] = &null,
                              fargs:      unsafe *[ArgInfo] = &null) {
        var *bb? = self._borrowed_in_call(cs, margs, fargs)
        // One candidate: the rule that rejected it IS the error, named at the
        // call. "no matching overload" plus a single note says the same thing
        // twice and buries the part the user can act on.
        if cs->size() == 1 {
            var *only = &(*cs)[0]
            if only->reason_code != DiagID::SC001E {
                var sb = self.sc->diag->report(
                    only->reason_code,
                    at.start,
                    only->reason.copy(),
                )

                sb.first(at)
                if only->reason_code == DiagID::SC414E {
                    if only->fix_paren {
                        sb.insert(only->fix_open, "(", "convert with 'as'")
                    }

                    sb.insert(
                        only->fix_at,
                        only->fix_text,
                        "convert with 'as', which checks the length",
                    )
                }

                sb.note(unwrap!(only->f)->range.start, declared_here())->child_first(
                    unwrap!(only->f)->range,
                )

                self._note_unfolded(&sb, only->unfolded)
                if bb != &null {
                    note_borrowed_binder(self.sc, &sb, bb)
                }

                sb.emit()
                return
            }
        }

        var b = self.sc->diag->report(
            DiagID::SC063E,
            at.start,
            f"no matching overload for call to '{name}'",
        )

        b.first(at)
        // C++ would have converted an argument implicitly. One target
        // record: the note names how, and `as` is the edit. Several (each
        // overload reachable by its own conversion): the note lists them and
        // no edit is offered, since which one is meant is the user's call.
        var utargets: [string]
        var ufirst:   usize    = usize::MAX
        for var i: usize = 0; i < cs->size(); ++i {
            var *c = &(*cs)[i]
            if c->uconv_to == "" {
                continue
            }

            var dup = false
            for var j: usize = 0; j < utargets.size(); ++j {
                if utargets[j] == c->uconv_to {
                    dup = true
                    break
                }
            }

            if !dup {
                utargets.push(c->uconv_to.copy())
            }

            if ufirst == usize::MAX {
                ufirst = i
            }
        }

        var shown: usize = 0
        var fixed        = utargets.size() > 1
        // Where some candidates are left out, those that take this many
        // arguments go first: the one the call meant is among them.
        var order: [usize]
        for var late: usize = 0; late < 2; ++late {
            for var i: usize = 0; i < cs->size(); ++i {
                if (cs->size() > 6 && (*cs)[i].bad_count) == (late == 1) {
                    order.push(i)
                }
            }
        }

        for var i: usize = 0; i < order.size() && shown < 6; ++i {
            var *c = &(*cs)[order[i]]
            b.note(unwrap!(c->f)->range.start, f"candidate not viable: {c->reason}")->child_first(
                unwrap!(c->f)->range,
            )

            // One edit per call: two candidates' casts cannot both apply.
            if !fixed && c->fix_text != "" {
                var why = if (c->fix_text == ".c_str()") => ("pass the string's NUL-terminated bytes")
                          else => "reinterpret the pointer inside an 'unsafe' block"
                if c->uconv_to != "" {
                    why = "convert explicitly"
                }

                if c->fix_text == "()" {
                    why = "call it"
                }

                if c->reason_code == DiagID::SC414E {
                    why = "convert with 'as', which checks the length"
                }

                if c->fix_paren {
                    b.insert(c->fix_open, "(", why)
                }

                b.insert(c->fix_at, c->fix_text, why)
                fixed = true
            }

            shown += 1
        }

        if utargets.size() == 1 {
            var to  = utargets[0].copy()
            var via = (*cs)[ufirst].uconv_via.copy()
            b.note(
                (*cs)[ufirst].fix_open,
                f"C++ would convert the argument to '{to}' implicitly through {via}; Kairo applies no C++ implicit conversion unless -fcxx-implicit-conv is given: write 'as {to}', or pass -fcxx-implicit-conv",
            )
        } else if utargets.size() > 1 {
            var list = ""
            for var j: usize = 0; j < utargets.size(); ++j {
                if j > 0 {
                    list += ", "
                }

                list += "\x27" + utargets[j] + "\x27"
            }

            b.note(
                at.start,
                f"C++ would convert the argument implicitly to one of {list}; Kairo applies no C++ implicit conversion unless -fcxx-implicit-conv is given: write the cast to the one you mean, or pass -fcxx-implicit-conv",
            )
        }

        if cs->size() > shown {
            b.note(at.start, f"and {cs->size() - shown} more candidate(s)")
        }

        if bb != &null {
            note_borrowed_binder(self.sc, &b, bb)
        }

        b.emit()
    }

    /// The hint for a tie a `.V` argument caused, or "" when none did. A
    /// `.V` takes whichever enum its parameter offers, so there is nothing to
    /// cast: the fix is to name the enum. Only when the winners' enums for
    /// that argument DIFFER. With `place(Shape, i32)` beside
    /// `place(Shape, i64)`, `Shape::Empty` decides nothing, the tie is in
    /// another argument, and the cast hint is the right one.
    priv fn _variant_spellings(self,
                               const cs:      [Candidate],
                               const winners: [usize],
                               margs:         unsafe *[ArgInfo],
                               fargs:         unsafe *[ArgInfo]) -> string {
        // A member and a free winner index different argument lists, so the
        // `.V` is found per winner and matched across them by its node,
        // never by index.
        var        *first = &(cs)[(((winners)[0]))]
        var unsafe *args0 = if (first->free) => (fargs) else => margs
        if args0 == &null {
            return ""
        }

        for var k: usize = 0; k < args0->size(); ++k {
            var *a = &(*args0)[k]
            if a->lit != LitKind::Variant {
                continue
            }

            var names: [string]
            for var i: usize = 0; i < winners.size(); ++i {
                var        *c           = &(cs)[(((winners)[i]))]
                var unsafe *args        = if (c->free) => (fargs) else => margs
                var        et:   *Type? = null
                for var j: usize = 0; args != &null && j < args->size(); ++j {
                    var *aj = &(*args)[j]
                    if aj->lit != LitKind::Variant || aj->expr != a->expr {
                        continue
                    }

                    if j < c->judged.size() {
                        et = self._variant_enum(c->judged[j].target)
                    }

                    break
                }

                if et == &null {
                    continue
                }

                var n   = self.tu.str(et)
                var dup = false
                for var m: usize = 0; m < names.size(); ++m {
                    if names[m] == n {
                        dup = true
                        break
                    }
                }

                if !dup {
                    names.push(n)
                }
            }

            if names.size() < 2 {
                continue
            }

            var joined = ""
            for var m: usize = 0; m < names.size(); ++m {
                if m > 0 {
                    joined = joined + (if (m + 1 == names.size()) => (" or ") else => ", ")
                }

                joined = joined + names[m] + "::" + a->lit_name
            }

            return f"'.{a->lit_name}' is a variant of more than one candidate's enum; write the enum name: {joined}"
        }

        return ""
    }

    /// `margs` / `fargs` are the argument lists the winners were judged
    /// against, chosen per winner by Candidate::free as in _better.
    /// SC320E for a tie among `winners` when at least one has a clause
    /// conjunct that tests an open parameter (a parameter of the generic
    /// whose body makes the call) and its bounds leave undecided
    /// (ConformanceChecking::open_conjuncts). A generic body is checked
    /// against its bounds (generics.mdx), so the instance does not choose:
    /// each candidate gets a note saying which bound selects it, or that no
    /// bound can (a negated conformance, a value predicate). False, with
    /// nothing reported, when no winner's clause is open.
    priv fn _report_open_tie(self,
                             cs:         *[Candidate],
                             winners:    *[usize],
                             at:         SourceRange,
                             const name: string) -> bool {
        var cc               = ConformanceChecking(self.sc)
        var opens: [[*Expr]]
        var any              = false
        for var i: usize = 0; i < winners->size(); ++i {
            var *c          = &(*cs)[(*winners)[i]]
            var os: [*Expr]
            if c->generic && c->f != &null && !unwrap!(c->f)->is_imported() {
                cc.open_conjuncts(c->f, &c->ded, &os)
            }

            if os.size() > 0 {
                any = true
            }

            opens.push(os)
        }

        if !any {
            return false
        }

        var b = self.sc->diag->report(
            DiagID::SC320E,
            at.start,
            f"call to '{name}' cannot be resolved in this generic body: its candidates' 'requires' clauses test a type parameter whose bounds do not decide them",
        )

        b.first(at)
        for var i: usize = 0; i < winners->size() && i < 6; ++i {
            var *c    = &(*cs)[(*winners)[i]]
            var yes   = ""
            var bnds  = ""
            var no    = ""
            var other = false
            var hid   = false
            for var k: usize = 0; k < opens[i].size(); ++k {
                var bound = ""
                var t = cc.open_conjunct_text(
                    opens[i][k],
                    &c->ded,
                    &bound,
                    &hid,
                )

                if t.size() == 0 {
                    other = true
                } else if bound.size() == 0 {
                    no += if (no.size() == 0) => (t) else => " and " + t
                } else {
                    yes += if (yes.size() == 0) => (t) else => " and " + t
                    bnds += if (bnds.size() == 0) => (bound) else => ", " + bound
                }
            }

            var msg = ""
            if opens[i].size() == 0 {
                msg = "this candidate's clause does not test the parameter; it is chosen only where the others' clauses are known false, which no bound can promise"
            } else if no.size() == 0 && !other {
                msg = f"this candidate is selected when {yes}: add the bound '{bnds}'"
                if hid {
                    msg += ", though the interface is not public, so this file cannot name it"
                }
            } else if no.size() > 0 {
                msg = "no bound selects this candidate: it applies when "
                if yes.size() > 0 {
                    msg += yes.copy() + " and "
                }

                msg += no.copy() + ", and no bound can promise that " + no
            } else {
                msg = "no bound selects this candidate: its clause tests the parameter with a condition no bound can promise"
            }

            b.note(DiagCode(DiagID::SC320N), unwrap!(c->f)->range.start, msg)->child_first(
                unwrap!(c->f)->range,
            )
        }

        b.note(
            at.start,
            "a generic body is checked against its bounds, not per instance, so the bounds must decide every candidate's clause",
        )

        b.emit()
        return true
    }

    priv fn _report_ambiguous(self,
                              cs:         *[Candidate],
                              winners:    *[usize],
                              margs:      unsafe *[ArgInfo],
                              fargs:      unsafe *[ArgInfo],
                              at:         SourceRange,
                              const name: string) {
        var fs: [*Decl]
        for var i: usize = 0; i < winners->size(); ++i {
            fs.push(unwrap!((*cs)[(*winners)[i]].f))
        }

        var spelled = self._variant_spellings(*cs, *winners, margs, fargs)
        if spelled.size() == 0 {
            spelled = "conversions are not ordered within a rank; cast one argument to make the choice explicit"
        }

        self.report_ambiguous_among(&fs, at, name.copy(), spelled)
    }

    /// SC064E for a call of `name` at `at` that more than one of `fs`
    /// takes at the same rank; `tail` says what the caller can do about it.
    pub fn report_ambiguous_among(self,
                                  fs:         *[*Decl],
                                  at:         SourceRange,
                                  const name: string,
                                  const tail: string) {
        var b = self.sc->diag->report(
            DiagID::SC064E,
            at.start,
            f"call to '{name}' is ambiguous: more than one candidate matches at the same rank",
        )

        b.first(at)
        for var i: usize = 0; i < fs->size() && i < 6; ++i {
            var *f = (*fs)[i]
            b.note(f->range.start, "candidate declared here")->child_first(
                f->range,
            )
        }

        b.note(at.start, tail.copy())
        b.emit()
    }
}

/// # literals that wait for a type

/// `n`'s number text (FloatData::number_text), or "" when it has no
/// body to read, which literal_fits_float leaves unchecked.
pub fn float_number_text(ctx: *ASTContext, n: *FloatingLiteralExpr) -> string {
    if !n->imm->body.is_valid() {
        return ""
    }

    var sep = false
    return n->imm->number_text(ctx->sm, &sep)
}

/// Fill `a`'s literal shape if `e` is an untyped literal (through parens
/// and a leading unary minus). Returns true when it is.
pub fn literal_shape_of(ctx: *ASTContext, e_in: *Expr, a: *ArgInfo) -> bool {
    var e   = strip_parens(e_in)
    var neg = false
    if e != &null && isa_and_present<UnaryOperatorExpr>(e) {
        var u = cast_present<UnaryOperatorExpr>(e)
        if u->is_prefix() && u->op_token.kind == TokenKind::OpMinus {
            neg = true
            e   = strip_parens(u->operand)
        }
    }

    if e == &null {
        return false
    }

    if isa_and_present<IntegerLiteralExpr>(e) {
        var n = cast_present<IntegerLiteralExpr>(e)
        if n->imm == &null || n->has_suffix() {
            return false
        }

        a->lit       = LitKind::Int
        a->lit_lo    = n->get_value_lo()
        a->lit_hi    = n->get_value_hi()
        a->lit_big   = n->is_big()
        a->lit_bits  = n->big_bits()
        a->lit_neg   = neg
        a->lit_based = n->imm->base != 10
        a->lit_text  = n->imm->float_text()
        // A resolved C macro is untyped like any literal, but its C type
        // is what C++ ranks an imported overload set by.
        if n->foreign != u32::MAX && n->is_pinned() {
            a->lit_nat       = n->pinned_kind
            a->lit_nat_alias = n->c_alias
        }

        return true
    }

    if isa_and_present<FloatingLiteralExpr>(e) {
        var n = cast_present<FloatingLiteralExpr>(e)
        if n->imm != &null && n->has_suffix() {
            return false
        }

        a->lit = LitKind::Float
        if n->imm != &null {
            a->lit_text = float_number_text(ctx, n)
        }

        return true
    }

    if !neg && isa_and_present<NullLiteralExpr>(e) {
        a->lit = if (cast_present<NullLiteralExpr>(e)->is_ref) => (LitKind::NullPtr)
                 else => LitKind::Null
        return true
    }

    return false
}

/// `e` is integer arithmetic over untyped integer literals only
/// (`256 * 1024`, `(1 << 20) - 1`): still untyped, so it takes the type
/// its parameter asks for, as one literal does (primitives.md §5: a
/// parameter is an expected type). Ranked by its folded value; once
/// selected, the typer hands the parameter type to every leaf. Only the
/// argument path reads this: an operand beside a typed one already
/// gets that type handed down.
///
/// An `if` or `match` whose every arm folds so, or is a negated
/// literal, is untyped too (`take(if (ro) => 1 else => 2)`): ranked by
/// its worst arm (_fold_arms); once selected, the typer hands the
/// parameter type to each arm, as `var m: u16 = if ...` does.
pub fn literal_expr_shape_of(e_in: *Expr, a: *ArgInfo) -> bool {
    var e: *Expr? = strip_parens(e_in)
    if e == &null {
        return false
    }

    var v:    i64      = 0
    var neg            = false
    var arms: [*Expr?]
    if value_arms_of(unwrap!(e), &arms) {
        if unwrap!(e)->type_ != &null || !_fold_arms(&arms, &v, &neg) {
            return false
        }
    } else if !isa_and_present<BinaryOperatorExpr>(e) || !_fold_lit_int(unwrap!(e), &v, 0) {
        return false
    }

    a->lit      = LitKind::Int
    a->lit_neg  = neg
    a->lit_lo   = (v as u64)
    a->lit_hi   = 0
    a->lit_big  = false
    a->lit_bits = 0
    return true
}

/// `a` as the untyped integer that `e`, untyped integer literals or arithmetic
/// over them, comes to, negative steps included; false for anything else.
pub fn literal_result_of(e: *Expr, a: *ArgInfo) -> bool {
    var v: i64 = 0
    if !_fold_lit_int(e, &v, 0, true) {
        return false
    }

    a->lit      = LitKind::Int
    a->lit_neg  = v < 0
    a->lit_lo   = (if (v < 0) => (-v) else => v) as u64
    a->lit_hi   = 0
    a->lit_big  = false
    a->lit_bits = 0
    return true
}

/// The rank of the arms `arms` when each folds (_fold_lit_int) or is a
/// folded one negated; a block or typed arm does not. `out` is the
/// magnitude that decides what fits: the largest arm, or with a negative
/// arm (`*neg`) the larger of the most negative arm's magnitude and the
/// largest positive one plus 1, which is the exact signed range.
priv fn _fold_arms(arms: *[*Expr?], out: *i64, neg: *bool) -> bool {
    var hi:  i64 = 0
    var low: i64 = 0
    for var i: usize = 0; i < arms->size(); ++i {
        var *arm? = (*arms)[i]
        if arm == &null {
            return false
        }

        var v:      i64 = 0
        var negated     = false
        var u: *UnaryOperatorExpr? = dyn_cast_if_present<UnaryOperatorExpr>(
            strip_parens(unwrap!(arm)),
        )

        if u != &null && unwrap!(u)->is_prefix() && unwrap!(u)->op_token.kind == TokenKind::OpMinus {
            negated = true
            arm     = unwrap!(u)->operand
        }

        if !_fold_lit_int(unwrap!(arm), &v, 0) {
            return false
        }

        if negated && v > low {
            low = v
        } else if !negated && v > hi {
            hi = v
        }

        *neg = *neg || (negated && v != 0)
    }

    *out = if (*neg) => (if (low > hi + 1) => low else => hi + 1) else => hi
    return true
}

/// Fold `e_in` into `out` when it is untyped integer literals under
/// builtin binary integer operators, every step non-negative and below
/// 2^62, so no step overflows i64; anything else is not folded (and
/// stays the i32 arithmetic it was). With `neg` a step may be negative, by
/// a minus or a `~` too.
priv fn _fold_lit_int(e_in: *Expr, out: *i64, depth: u32, neg: bool = false) -> bool {
    if depth > 32 {
        return false
    }

    var e = strip_parens(e_in)
    if e == &null {
        return false
    }

    var lim: i64 = (1 as i64) << 62
    if isa_and_present<IntegerLiteralExpr>(e) {
        var n = cast_present<IntegerLiteralExpr>(e)
        if n->imm == &null || n->has_suffix() || n->is_big() || n->get_value_hi() != 0 {
            return false
        }

        var lo = n->get_value_lo()
        if lo >= (lim as u64) {
            return false
        }

        *out = (lo as i64)
        return true
    }

    if neg && isa_and_present<UnaryOperatorExpr>(e) {
        var u    = cast_present<UnaryOperatorExpr>(e)
        var flip = u->op_token.kind == TokenKind::OpTilde
        if u->resolved_op != &null
            || !flip && u->op_token.kind != TokenKind::OpMinus
            || !_fold_lit_int(u->operand, out, depth + 1, neg) {
            return false
        }

        *out = if (flip) => (-*out - 1) else => -*out
        return *out > -lim
    }

    if !isa_and_present<BinaryOperatorExpr>(e) {
        return false
    }

    var b = cast_present<BinaryOperatorExpr>(e)
    if b->resolved_op != &null {
        return false
    }

    var l: i64 = 0
    var r: i64 = 0
    if !_fold_lit_int(b->lhs, &l, depth + 1, neg) || !_fold_lit_int(b->rhs, &r, depth + 1, neg) {
        return false
    }

    var k        = b->op_token.kind
    var res: i64 = 0
    if k == TokenKind::OpPlus {
        res = l + r
    } else if k == TokenKind::OpMinus {
        res = l - r
    } else if k == TokenKind::OpStar {
        var al = if (l < 0) => (-l) else => l
        var ar = if (r < 0) => (-r) else => r
        if al != 0 && ar >= lim / al {
            return false
        }

        res = l * r
    } else if k == TokenKind::OpSlash || k == TokenKind::OpPercent {
        if r == 0 {
            return false
        }

        res = if (k == TokenKind::OpSlash) => (l / r) else => l % r
    } else if k == TokenKind::OpLessLess || k == TokenKind::OpGreaterGreater {
        if r < 0 || r > 62 || l < 0 && !neg {
            return false
        }

        if k == TokenKind::OpGreaterGreater {
            res = l >> r
        } else {
            var m = if (l < 0) => (-l) else => l
            if m >= lim >> r {
                return false
            }

            res = if (l < 0) => (-(m << r)) else => m << r
        }
    } else if k == TokenKind::OpAmp {
        res = l & r
    } else if k == TokenKind::OpPipe {
        res = l | r
    } else if k == TokenKind::OpCaret {
        res = l ^ r
    } else {
        return false
    }

    // Never negative: each leaf takes the parameter's type once
    // selected, so an unsigned one would see a value its ranking never
    // saw (`-(4) + 8` at a usize is SC075E at the `4`).
    if res >= lim || res <= -lim || !neg && res < 0 {
        return false
    }

    *out = res
    return true
}

/// The arms of choice `e` that give a value.
pub fn giving_arms_of(e: *Expr, out: *[*Expr?]) -> bool {
    var arms: [*Expr?]
    if !value_arms_of(e, &arms) {
        return false
    }

    for var i: usize = 0; i < arms.size(); ++i {
        if !isa_and_present<PanicOpExpr>(given_value(arms[i], false)) {
            out->push(arms[i])
        }
    }

    return true
}

/// The builtin operator `k` on numbers, as the K of LowerTargets::memberwise_op:
/// `+ - * / % & | ^` are 0 to 7, `<< >>` 10 and 11. -1 for any other.
pub fn number_operator(k: TokenKind) -> i32 {
    match k {
        case TokenKind::OpPlus {
            return 0
        } case TokenKind::OpMinus {
            return 1
        } case TokenKind::OpStar {
            return 2
        } case TokenKind::OpSlash {
            return 3
        } case TokenKind::OpPercent {
            return 4
        } case TokenKind::OpAmp {
            return 5
        } case TokenKind::OpPipe {
            return 6
        } case TokenKind::OpCaret {
            return 7
        } case TokenKind::OpLessLess {
            return 10
        } case TokenKind::OpGreaterGreater {
            return 11
        } default {
            return -1
        }
    }
}

/// The values the number `e` is worked out from, into `leaves`: its literals and
/// its typed numbers, through operators, parentheses, blocks and the arms of an
/// `if`, a `match` or a `try`. True where the type of `e` can be that of the field
/// it was written for and says nothing of another field: `e` is an operator,
/// whose leaves do. A call is a leaf of the type it has, one of a generic function
/// typed by the field too: that function runs in the one type.
///
/// Left out are the count of a shift, which no field has to take, and a value
/// lowering made. The check of braces against a specialization
/// (ExtentInstanceCheck::_value_fits) and the marks EmitIR writes for the same
/// braces (_operator_marks) both read it, before lowering and after.
pub fn number_leaves(ctx: *ASTContext, e: *Expr?, leaves: *[*Expr]) -> bool {
    var *x? = given_value(e, false)
    var a   = ArgInfo()
    if x == &null {
        return false
    }

    if literal_shape_of(ctx, unwrap!(x), &a) {
        leaves->push(unwrap!(x))
        return false
    }

    var *u? = dyn_cast_if_present<UnaryOperatorExpr>(x)
    if u != &null
        && u->is_prefix()
        && u->resolved_op == &null
        && (u->op_token.kind == TokenKind::OpMinus || u->op_token.kind == TokenKind::OpTilde) {
        number_leaves(ctx, u->operand, leaves)
        return true
    }

    var *b? = dyn_cast_if_present<BinaryOperatorExpr>(x)
    if b != &null && b->resolved_op == &null && number_operator(b->op_token.kind) >= 0 {
        number_leaves(ctx, b->lhs, leaves)
        if number_operator(b->op_token.kind) < 10 {
            number_leaves(ctx, b->rhs, leaves)
        }

        return true
    }

    var arms: [*Expr?]
    if value_arms_of(unwrap!(x), &arms) {
        for var i: usize = 0; i < arms.size(); ++i {
            number_leaves(ctx, arms[i], leaves)
        }

        return false
    }

    var *s? = dyn_cast_if_present<StmtExpr>(x)
    if s != &null {
        return number_leaves(ctx, s->tried, leaves)
    }

    var *n? = dyn_cast_if_present<NamedIdentExpr>(x)
    var *v? = if (n != &null) => (dyn_cast_if_present<VariableDecl>(n->resolved_decl)) else => &null
    if v != &null {
        var nm = decl_name(v, ctx)
        if LowerTargets::holds_operand(nm) {
            return number_leaves(ctx, v->init, leaves)
        }

        if nm.starts_with(LowerTargets::reserved_prefix()) {
            return false
        }
    }

    if !isa<PanicOpExpr>(unwrap!(x)) {
        leaves->push(unwrap!(x))
    }

    return false
}

/// The one type untyped number literals `arms` meet at with nothing expected
/// (OverloadResolution::literal_join); COUNT when one is something else (a
/// null is a block arm) or they have none.
pub fn literals_kind(ovl: *OverloadResolution, arms: *[*Expr?]) -> BuiltinKind {
    var k = BuiltinKind::COUNT
    for var i: usize = 0; i < arms->size(); ++i {
        var a         = ArgInfo()
        var e: *Expr? = (*arms)[i]
        if e == &null || !literal_shape_of(ovl->sc->ctx, unwrap!(e), &a) {
            return BuiltinKind::COUNT
        }

        k = if (i == 0) => (ovl->literal_default_kind(&a)) else => ovl->literal_join(k, &a)
        if k == BuiltinKind::COUNT {
            return k
        }
    }

    return k
}

/// The type integer literal `n` has of its own, from a limit (`u64::MAX`) or
/// a suffix; COUNT for one that waits for its context, a C macro among
/// those, and for an unknown suffix.
pub fn int_literal_own(n: *IntegerLiteralExpr) -> BuiltinKind {
    if n->is_pinned() && n->foreign == u32::MAX {
        return n->pinned_kind as BuiltinKind
    }

    if n->imm == &null || !n->has_suffix() {
        return BuiltinKind::COUNT
    }

    if n->is_pointer_sized() {
        return if (n->is_unsigned()) => (BuiltinKind::USize) else => BuiltinKind::ISize
    }

    // The lexer's width is only a width when the suffix was `iN` / `uN`: for
    // any other text it is the value's minimum width, so `1f32` would be an
    // i8. The text says.
    var sfx = n->get_suffix_text()
    if suffix_width(sfx, 'i' as u8, 'I' as u8) != 0
        || suffix_width(sfx, 'u' as u8, 'U' as u8) != 0 {
        return int_of_width(n->get_bits() as u32, n->is_unsigned())
    }

    // `5f32` is the f32 5
    return float_suffix_kind(sfx)
}
