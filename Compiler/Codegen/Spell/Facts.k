/// --- The Kairo Project ------------------------ Codegen/Spell/Facts.k --- ///
///
///   Speller, part: declaration facts. A declaration's C++ visibility and
///   access, its integer widths, whether it is a special member, the
///   representative a redeclaration chain is spelled from, the TU and file it
///   belongs to, the raw spelling of its name, and the attributes, linkage and
///   thread-local model its declaration carries.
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

import API::LinkABI::{
    CALL_CONV_PRESERVE_ALL,
    CALL_CONV_PRESERVE_MOST,
    CALL_CONV_PRESERVE_NONE,
}
import AST::AttrFacts::AttrFacts
import AST::Context::DeclContext::{
    DeclContext,
    DeclContextKind,
}
import AST::Context::InstantiationRegistry::InstanceEntry
import AST::Context::TranslationUnit::TranslationUnit
import AST::DeclFacts
import AST::ExprFacts::runtime_array_of
import AST::Kind::DeclKind::DeclKind
import AST::Kind::TypeKind::TypeKind
import AST::LangItems::LowerTargets
import AST::Mixin::Annotation::VisibilityKind
import AST::Node::Base::{
    Decl,
    Expr,
    Type,
}
import AST::Node::CanonicalNodes::{
    BuiltinKind,
    BuiltinType,
    QUAL_CONST,
    QualifiedType,
    RecordType,
    builtin_info,
    canon_has_atomic,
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
    AssignOperatorExpr,
    BinaryOperatorExpr,
    ParenExpr,
    UnaryOperatorExpr,
    raw_ordered,
}
import AST::Node::PrimaryExpressions::{
    BooleanLiteralExpr,
    CharacterLiteralExpr,
    FloatingLiteralExpr,
    IntegerLiteralExpr,
    NullLiteralExpr,
}
import AST::Node::Types::{
    CXXLValueRefType,
    CXXRValueRefType,
    FixedArrayType,
    FunctionPointerType,
    NullableType,
    OpaqueFFIType,
    PointerType,
    TupleType,
}
import AST::OperatorFacts::OperatorFacts
import AST::VisibilityFacts::{
    decl_in_library,
    default_visibility_of,
    pin_stem,
    tu_module_dir,
}
import AST::ZeroSized::{
    ZstVerdict,
    zst_verdict,
}
import Codegen::CodegenContext::{
    LINE_COMPANION,
    LINE_KEYED,
    line_own_marker,
}
import Codegen::Spell::CPass
import Codegen::Spell::Records
import Codegen::Spell::Scopes
import Codegen::Spell::Spell::{
    Speller,
    vis_internal,
    vis_none,
    vis_priv,
    vis_prot,
    vis_pub,
}
import Codegen::Spell::Types
import Config::LibraryRoots::in_library_root
import Interop::Clang::Subtarget::{
    expand_target_text,
    target_attr_text,
    target_family,
}
import Location::SourceRange::SourceRange
import Resolution::ModulePath::header_path_of
import Sema::Type::TargetFeatures::file_line_text
import Support::Ascii::is_ident_char
import Support::Escape::c_string_literal
import Support::NullAddr::is_null_addr
import Token::Token::Token
import Token::TokenKind::TokenKind
import Token::TokenText::TokenText

/// Byte offset of the last `needle` in `s`; `usize::MAX` when there is none.
priv fn _rfind_str(const s: string, const needle: string) -> usize {
    if needle.size() > s.size() {
        return usize::MAX
    }

    var i = s.size() - needle.size() + 1
    while i > 0 {
        i -= 1
        var j: usize = 0
        while j < needle.size() && s.data()[i + j] == needle.data()[j] {
            j += 1
        }

        if j == needle.size() {
            return i
        }
    }

    return usize::MAX
}

extend Speller {
    /// # Decl facts

    /// THE visibility read. One line to fix if the mixin spells it otherwise.
    static fn vis_of(d: *Decl?) -> u8 {
        if d == &null {
            return vis_none()
        }

        return d->visibility as u8
    }

    /// The C++ access a record member is written at: Kairo's own, `priv` as
    /// `private:` and `prot` as `protected:`; the record befriends its
    /// file's entities (EmitPlan::file_friends), which is how C++ says
    /// "this file", with VIS_NONE left for InterfaceEmitter::_access to
    /// default (a class's variables private, the rest public). Public
    /// whatever the Kairo visibility:
    ///
    ///   - the special members (a transfer constructor, the destructor):
    ///     compiler-made aggregates and prelude templates in other
    ///     namespaces copy, move and destroy user values (tuple structs, ADT
    ///     payloads, `Null<T>`, `__kairo_fn`, `__kairo_destroy_at`) and
    ///     cannot all be befriended; private, the probes they use
    ///     (`__is_constructible`, a `requires` on the copy) turn false
    ///     silently. AccessCheck still enforces them in Kairo.
    ///   - an instance field of a struct, a union, or a class that emits no
    ///     constructor: such a record is a C++ aggregate, built from a named
    ///     initializer as designated initializers, which a private field
    ///     forbids even inside a friend; and a struct is the C ABI's shape,
    ///     which MSVC returns through a hidden pointer once a field is
    ///     private.
    ///   - `internal`, which is module-wide like `pub` to C++.
    ///
    /// A member the compiler made keeps the access it was made with.
    fn cxx_vis(self, d: *Decl?) -> u8 {
        if d == &null {
            return vis_none()
        }

        var v = Speller::vis_of(d)
        if d->is_implicit {
            return v
        }

        var *r? = Speller::rep(d)
        if v == vis_none() && r != &null && r != d {
            v = Speller::vis_of(r)
        }

        if v == vis_internal() {
            return vis_pub()
        }

        var *dc?    = d->semantic_dc
        var *owner? = if (dc != &null) => (dc->owner_decl()) else => &null
        if owner == &null {
            return v
        }

        var *f? = dyn_cast<Declarations::FunctionDecl>(d)
        if f != &null && self.is_special_member(f, owner) {
            return vis_pub()
        }

        var *fd? = dyn_cast<Declarations::FieldDecl>(d)
        if fd != &null && !fd->is_static() && self.is_aggregate_record(owner) {
            return vis_pub()
        }

        // The builtin string is a class-type template argument's field, which
        // C++ takes only with every member public.
        var *oc? = dyn_cast<Declarations::ClassDecl>(owner)
        if fd != &null && !fd->is_static() && oc != &null && oc->cxx_structural {
            return vis_pub()
        }

        return v
    }

    /// `t` is a record whose C++ spelling names, in itself or in a template
    /// argument, a private or protected member type of a C++ class (an
    /// iterator `begin()` returns, a `SpecIterator` a range is over). C++
    /// code reaches such a type only through `auto`; Kairo's AccessCheck
    /// rightly accepts the inferred local, since its author never wrote the
    /// name, so a spelling of it would make clang refuse what Kairo accepted
    /// (I003E). Kairo records never qualify: their access is a friend away.
    fn names_hidden_member(self, t: *Type?) -> bool {
        if t == &null || t->canonical == &null {
            return false
        }

        var *c? = canon_unqual(t->canonical)
        if c == &null {
            return false
        }

        if isa<PointerType>(c) {
            return self.names_hidden_member(cast<PointerType>(c)->pointee)
        }

        if isa<CXXLValueRefType>(c) {
            return self.names_hidden_member(cast<CXXLValueRefType>(c)->referee)
        }

        if isa<CXXRValueRefType>(c) {
            return self.names_hidden_member(cast<CXXRValueRefType>(c)->referee)
        }

        if !isa<RecordType>(c) {
            return false
        }

        var *r  = cast<RecordType>(c)
        var *d? = r->decl
        if d != &null && DeclFacts::decl_is_imported(d) {
            var cands = llvm::SmallVector<*Decl?, 4>()
            cands.push_back(d)
            cands.push_back(Speller::rep(d))
            cands.push_back(
                Speller::rep(DeclFacts::decl_pattern(Speller::rep(d))),
            )

            for var i: usize = 0; i < cands.size(); ++i {
                var *cd? = cands[i]
                if cd == &null {
                    continue
                }

                var v = Speller::vis_of(cd)
                if (v == vis_priv() || v == vis_prot())
                    && self._record_owner(Speller::rep(cd)) != &null {
                    return true
                }
            }
        }

        for var i: usize = 0; i < r->args.size(); ++i {
            if self.names_hidden_member(r->args[i]) {
                return true
            }
        }

        if r->outer != &null && self.names_hidden_member(r->outer) {
            return true
        }

        return false
    }

    /// `t` names a record nested in another type: a name only a complete
    /// outer type declares. With `hidden`, only one that the body of `from`
    /// cannot spell: a private or protected one, or one inside such a type,
    /// whose record does not befriend `from` (befriends; null: nothing does),
    /// or a C++ class no name reaches (OpaqueFFIType::nameless).
    pub static fn names_nested(t:      *Type?,
                               hidden: bool = false,
                               from:   *Declarations::FunctionDecl? = null,
                               depth:  u32 = 0) -> bool {
        if t == &null || depth > 32 {
            return false
        }

        var *c? = if (t->canonical != &null) => (t->canonical) else => t
        match unwrap!(c)->kind {
            case TypeKind::QualifiedType {
                return Speller::names_nested(
                    cast<QualifiedType>(unwrap!(c))->inner,
                    hidden,
                    from,
                    depth + 1,
                )
            } case TypeKind::PointerType {
                return Speller::names_nested(
                    cast<PointerType>(unwrap!(c))->pointee,
                    hidden,
                    from,
                    depth + 1,
                )
            } case TypeKind::CXXLValueRefType {
                return Speller::names_nested(
                    cast<CXXLValueRefType>(unwrap!(c))->referee,
                    hidden,
                    from,
                    depth + 1,
                )
            } case TypeKind::CXXRValueRefType {
                return Speller::names_nested(
                    cast<CXXRValueRefType>(unwrap!(c))->referee,
                    hidden,
                    from,
                    depth + 1,
                )
            } case TypeKind::FixedArrayType {
                return Speller::names_nested(
                    cast<FixedArrayType>(unwrap!(c))->element,
                    hidden,
                    from,
                    depth + 1,
                )
            } case TypeKind::NullableType {
                return Speller::names_nested(
                    cast<NullableType>(unwrap!(c))->inner,
                    hidden,
                    from,
                    depth + 1,
                )
            } case TypeKind::TupleType {
                var *tt = cast<TupleType>(unwrap!(c))
                for var i: usize = 0; i < tt->elements.size(); ++i {
                    if Speller::names_nested(
                        *tt->elements.get(i),
                        hidden,
                        from,
                        depth + 1,
                    ) {
                        return true
                    }
                }

                return false
            } case TypeKind::FunctionPointerType {
                var *ft = cast<FunctionPointerType>(unwrap!(c))
                if Speller::names_nested(
                    ft->return_type,
                    hidden,
                    from,
                    depth + 1,
                ) {
                    return true
                }

                for var i: usize = 0; i < ft->params.size(); ++i {
                    if Speller::names_nested(
                        *ft->params.get(i),
                        hidden,
                        from,
                        depth + 1,
                    ) {
                        return true
                    }
                }

                return false
            } case TypeKind::RecordType {
                var *rt = cast<RecordType>(unwrap!(c))
                if rt->outer != &null
                    && (!hidden || Speller::names_nested(rt->outer, true, from, depth + 1)) {
                    return true
                }

                if Speller::_nested_decl(rt->decl, hidden, from) {
                    return true
                }

                for var i: usize = 0; i < rt->args.size(); ++i {
                    if Speller::names_nested(
                        *rt->args.get(i),
                        hidden,
                        from,
                        depth + 1,
                    ) {
                        return true
                    }
                }

                return false
            } case TypeKind::OpaqueFFIType {
                return hidden && cast<OpaqueFFIType>(unwrap!(c))->nameless
            } default {
                return false
            }
        }
    }

    /// names_nested of the record `d` itself. An imported one counts only
    /// when `hidden`, whatever its access: its header declares its name.
    priv static fn _nested_decl(d:      *Decl?,
                                hidden: bool,
                                from:   *Declarations::FunctionDecl?) -> bool {
        if d == &null || !hidden && DeclFacts::decl_is_imported(d) {
            return false
        }

        var *at? = Speller::rep(d)
        while at != &null {
            var *dc? = at->semantic_dc
            if dc == &null || !dc->is_type_scope() || dc->dc_kind == DeclContextKind::Extension {
                return false
            }

            if !hidden
                || DeclFacts::decl_is_imported(at)
                || (at->visibility == VisibilityKind::Private
                    || at->visibility == VisibilityKind::Protected
                    || at->visibility == VisibilityKind::None
                        && default_visibility_of(at) == VisibilityKind::Private)
                    && !Speller::befriends(dc->owner_decl(), from) {
                return true
            }

            at = dc->owner_decl()
        }

        return false
    }

    /// A parameter or a result of `f` names a nested type (names_nested), so
    /// no record can befriend `f`: the friend line would stand ahead of the
    /// type.
    pub static fn signature_nested(f: *Declarations::FunctionDecl) -> bool {
        if Speller::names_nested(f->return_type) || Speller::names_nested(f->panic_result) {
            return true
        }

        for var i: usize = 0; i < f->params.size(); ++i {
            var *p = f->params[i]
            if is_null_addr(p) || p->is_self {
                continue
            }

            if Speller::names_nested(
                if (p->is_pack && p->pack_type != &null) => (p->pack_type) else => p->type_,
            ) {
                return true
            }
        }

        return false
    }

    /// `f`, no member of a record or an extension, can be declared ahead of
    /// a record that befriends it: no nested type stands in its signature. A
    /// definition of a header's function has its declaration and every
    /// parameter's type there already, and only the type it returns counts: a
    /// friend line names it before the method's own scope.
    pub static fn declared_ahead(f: *Declarations::FunctionDecl) -> bool {
        if Speller::defines_foreign(f) {
            return Speller::foreign_gap(f).is_empty() && !Speller::names_nested(f->return_type)
        }

        return !Speller::signature_nested(f)
    }

    /// AccessCheck walked the whole of `f`, a function no type has, and met no
    /// member that a record hides: none befriends it. Each friend function costs
    /// the backend a declaration in every instance of a generic record
    pub static fn reaches_no_hidden(f: *Declarations::FunctionDecl) -> bool {
        var *r? = dyn_cast_if_present<Declarations::FunctionDecl>(
            Speller::rep(f),
        )

        return r != &null && r->hidden_reach == Declarations::HiddenReach::None
    }

    /// The body of `f` reaches what record `d` keeps private, by `d`'s
    /// friend lines (EmitPlan::file_friends): in `d`'s own file, a member of
    /// any type, one of an extension scope `d` befriends (befriends_scope),
    /// and a function declared_ahead that reaches something hidden
    pub static fn befriends(d: *Decl?, f: *Declarations::FunctionDecl?) -> bool {
        if f == &null || Speller::tu_of(d) != Speller::tu_of(f) {
            return false
        }

        var *x? = DeclFacts::decl_extension_of(f)
        if x != &null {
            return Speller::befriends_scope(d, unwrap!(x))
        }

        var *dc? = f->semantic_dc
        return Speller::declared_ahead(unwrap!(f)) && !Speller::reaches_no_hidden(unwrap!(f))
            || dc != &null && dc->is_type_scope() && !Speller::defines_foreign(f)
    }

    /// `t` canonical and unqualified, through a C++ reference to its
    /// referee: an imported `operator[]` returning `int&` is an int to the
    /// arithmetic on it.
    pub static fn strip_ref(t: *Type?) -> *Type? {
        if t == &null || t->canonical == &null {
            return &null
        }

        var *c? = canon_unqual(t->canonical)
        var *r? = DeclFacts::peel_ref(c)
        if r != c {
            c = canon_unqual(unwrap!(r)->canonical)
        }

        return c
    }

    /// C++'s `&` of an object of type `t` is its address in every program:
    /// C++ too has a pointer or a number there. An atomic, a byte, void, an
    /// array and a lane mask are classes or enums in C++
    priv static fn _plain_address(t: *Type?) -> bool {
        var *c? = Speller::strip_ref(t)
        if c == &null || t == &null || canon_has_atomic(t->canonical) || canon_has_atomic(
            unwrap!(DeclFacts::peel_ref(canon_unqual(t->canonical)))->canonical,
        ) {
            return false
        }

        var *b? = dyn_cast<BuiltinType>(c)
        return isa<PointerType>(c)
            || b != &null
                && (b->info()->is_integer()
                    || b->builtin == BuiltinKind::Bool
                    || b->info()->is_backend_float())
    }

    /// The address of `place`, an object of type `t`. Kairo's `&` is the
    /// address and runs nothing, so only a type with a plain address keeps
    /// C++'s `&`; every other one, and one an instance decides, takes
    /// LowerTargets::address_of
    pub static fn address_of(t: *Type?, const place: string) -> string {
        return Speller::address_open(t) + place + Speller::address_close(t)
    }

    /// address_of around an operand that is emitted, not spelled: its text
    /// before the operand, and address_close the text after it
    pub static fn address_open(t: *Type?) -> string {
        return if (Speller::_plain_address(t)) => ("&") else => LowerTargets::address_open()
    }

    pub static fn address_close(t: *Type?) -> string {
        return if (Speller::_plain_address(t)) => ("") else => ")"
    }

    /// The float routines' operator code of `+ - * /` (0 to 3), for fop
    /// and vop in an eval context; -1 for any other operator.
    pub static fn eval_op(k: TokenKind) -> i32 {
        if k == TokenKind::OpPlus {
            return 0
        }

        if k == TokenKind::OpMinus {
            return 1
        }

        if k == TokenKind::OpStar {
            return 2
        }

        if k == TokenKind::OpSlash {
            return 3
        }

        return -1
    }

    /// What a declaration or definition of `f` leads with: `consteval ` for an
    /// eval fn (Compiler/Spec/Eval.md#eval-fn), `constexpr ` for a body
    /// NameResolution made constant-evaluable, else "".
    pub static fn compile_time_kw(f: *Declarations::FunctionDecl) -> string {
        if f->is_eval() {
            return "consteval "
        }

        return if (f->is_constexpr()) => ("constexpr ") else => ""
    }

    /// `t` (through a reference) is a float with a backend type, f16 to
    /// f128: what fop takes in an eval context (the routines for f32 and
    /// f64, fsp's IEEE results for the rest).
    pub static fn ieee_float(t: *Type?) -> bool {
        var *b? = dyn_cast_if_present<BuiltinType>(Speller::strip_ref(t))
        return b != &null && builtin_info(b->builtin)->is_backend_float()
    }

    /// `t` is a generic parameter (or a witness's member type) of the body:
    /// its arithmetic is decided per instance.
    pub static fn dependent_arith(t: *Type?) -> bool {
        if t == &null || t->canonical == &null {
            return false
        }

        var *c? = canon_unqual(t->canonical)
        return c != &null
            && (c->kind == TypeKind::GenericParamType || c->kind == TypeKind::AssocType)
    }

    /// `e` is a `+ - * /` (or its compound form) EmitIR spells through fop
    /// or fopa when it is in an eval context: on a backend float, or with
    /// both operands of a type parameter (a duck operator has no type of
    /// its own, so the operands decide). The plan reads it to define the
    /// float routines only where one is spelled.
    pub static fn eval_float_arith(e: *Expr?) -> bool {
        var *b? = dyn_cast_if_present<BinaryOperatorExpr>(e)
        if b != &null {
            return Speller::eval_op(b->op_token.kind) >= 0
                && (Speller::ieee_float(b->type_)
                    || (Speller::dependent_arith(b->lhs->type_)
                        && Speller::dependent_arith(b->rhs->type_)))
        }

        var *a? = dyn_cast_if_present<AssignOperatorExpr>(e)
        if a == &null {
            return false
        }

        return Speller::eval_op(OperatorFacts::compound_base(a->op_token.kind)) >= 0
            && (Speller::ieee_float(a->lhs->type_)
                || (Speller::dependent_arith(a->lhs->type_)
                    && Speller::dependent_arith(a->rhs->type_)))
    }

    /// Bits of integer `t` (through a reference); the target's for
    /// usize / isize.
    static fn int_width(t: *Type?) -> u32 {
        var *c? = Speller::strip_ref(t)
        if c == &null {
            return 0
        }

        return c->size_bits as u32
    }

    /// The unsigned type EmitIR does integer `t`'s arithmetic in (the wrap
    /// forms): never narrower than `unsigned int`, or `unsigned short *
    /// unsigned short` promotes to int and overflows there.
    fn wrap_carrier(self, t: *Type?) -> string {
        var w = Speller::int_width(t)
        if w <= (32 as u32) {
            return builtin_info(BuiltinKind::U32)->cxx.copy()
        }

        if w <= (64 as u32) {
            return builtin_info(BuiltinKind::U64)->cxx.copy()
        }

        if w <= (128 as u32) {
            return builtin_info(BuiltinKind::U128)->cxx.copy()
        }

        // `_BitInt` widths get their own unsigned twin: `unsigned __int128`
        // would truncate a u256 / u512 sum to its low 128 bits.
        if w <= (256 as u32) {
            return builtin_info(BuiltinKind::U256)->cxx.copy()
        }

        return builtin_info(BuiltinKind::U512)->cxx.copy()
    }

    /// R, the register width a shift on integer `t` is computed in: 32 for
    /// up to 32 bits, 64 up to 64, 128 up to 128, a wider `_BitInt`'s own
    /// width (wrap_carrier's thresholds), so
    /// the count mask `R - 1` is what the carrier's own shift instruction
    /// already applies on every target that masks (x86, AArch64, RISC-V).
    static fn reg_width(t: *Type?) -> u32 {
        var w = Speller::int_width(t)
        if w <= (32 as u32) {
            return 32
        }

        if w <= (64 as u32) {
            return 64
        }

        if w <= (128 as u32) {
            return 128
        }

        return w // a `_BitInt` is shifted in its own width.
    }

    /// R_T, the signed integer of width reg_width(`t`): a signed `>>`
    /// sign-extends its left operand to it, so a narrow `i8 >> 9` fills
    /// with the sign rather than shifting zeros in from bit 8.
    fn reg_signed(self, t: *Type?) -> string {
        var r = Speller::reg_width(t)
        if r == (32 as u32) {
            return "int"
        }

        if r == (64 as u32) {
            return builtin_info(BuiltinKind::I64)->cxx.copy()
        }

        if r == (128 as u32) {
            return builtin_info(BuiltinKind::I128)->cxx.copy()
        }

        if r == (256 as u32) {
            return builtin_info(BuiltinKind::I256)->cxx.copy()
        }

        return builtin_info(BuiltinKind::I512)->cxx.copy()
    }

    /// cxx_vis plus the module layer every plan mode writes, which C++ has
    /// no access level for (AST/VisibilityFacts.k): a member that is `prot`
    /// in a module, written or by default (an unmarked member of a file
    /// under a module.k), is public. The module's other files are no
    /// friends, and neither is a C++ TU instantiating a template body of
    /// the module that reaches it. VIS_NONE left here takes a mode's
    /// default (InterfaceEmitter::_cxx_vis). The one answer to "is this
    /// member written public" for the emitter and for a Sema stand-in
    /// (TypeExport), which must agree or a SFINAE probe splits them.
    pub fn written_vis(self, d: *Decl?) -> u8 {
        var v = self.cxx_vis(d)
        if d == &null || d->is_implicit {
            return v
        }

        if v == vis_none() && default_visibility_of(d) == VisibilityKind::Protected {
            return vis_pub()
        }

        if v == vis_prot() && !tu_module_dir(Speller::tu_of(d)).is_empty() {
            return vis_pub()
        }

        return v
    }

    /// cxx_vis with the default applied: what C++ will see.
    fn cxx_access(self, d: *Decl) -> u8 {
        var v = self.cxx_vis(d)
        if v != vis_none() {
            return v
        }

        var *dc?    = d->semantic_dc
        var *owner? = if (dc != &null) => (dc->owner_decl()) else => &null
        var is_var = isa<Declarations::FieldDecl>(d) || isa<Declarations::VariableDecl>(d)
        if is_var && owner != &null && isa<Declarations::ClassDecl>(owner) {
            return vis_priv()
        }

        return vis_pub()
    }

    /// A transfer constructor or the destructor of `owner`.
    fn is_special_member(self, f: *Declarations::FunctionDecl, owner: *Decl?) -> bool {
        if f->is_operator {
            return f->op_token.size() > 0 && f->op_token[0].kind == TokenKind::KwFinally
        }

        if f->transfer != Declarations::TransferKind::NotTransfer {
            return true
        }

        if !self.is_ctor_of(f, owner) {
            return false
        }

        // An unmarked one: a single other parameter of the record's own type.
        var other: *Declarations::ParamDecl? = null
        var n:     usize                     = 0
        for var i: usize = 0; i < f->params.size(); ++i {
            var *p = f->params[i]
            if is_null_addr(p) || p->is_self {
                continue
            }

            other = p
            n += 1
        }

        if n != 1 || unwrap!(other)->type_ == &null || unwrap!(unwrap!(other)->type_)->canonical == &null {
            return false
        }

        var *c? = canon_unqual(unwrap!(unwrap!(other)->type_)->canonical)
        if !isa_and_present<RecordType>(c) {
            return false
        }

        return Speller::rep(
            DeclFacts::decl_pattern(Speller::rep(cast<RecordType>(unwrap!(c))->decl)),
        ) == Speller::rep(DeclFacts::decl_pattern(Speller::rep(owner)))
    }

    /// `f` is a constructor of `owner`: a method named after it.
    fn is_ctor_of(self, f: *Declarations::FunctionDecl, owner: *Decl?) -> bool {
        return DeclFacts::decl_is_ctor_of(f, owner, self._cg->ctx)
    }

    /// The C++ is compiled for the Microsoft C++ ABI.
    fn ms_abi(self) -> bool {
        return self._cg->opts.msvc
    }

    /// Copy or move constructor `f` of `owner` is spelled as two: a
    /// forwarder defined in the class, which every caller names, and a
    /// constructor taking transfer_tag() first, which holds the body and
    /// the mem-initializers and is defined out of line.
    ///
    /// For a `trivial_abi` record (AttrFacts::record_attr) whose transfer
    /// constructor has a body. Clang marks a `trivial_abi` record's
    /// user-provided copy and move constructors trivial for calls on their
    /// declaration in the class only (Sema::CheckCompletedCXXClass); an
    /// out-of-line definition is a redeclaration without the mark, and the
    /// class's lookup returns it from then on (findTrivialSpecialMember
    /// reads the mark of the one it selects). A record holding one as a
    /// field (a struct, a tuple instance, a closure) whose definition clang
    /// completes after that definition is then passed in memory through a
    /// pointer; before it, by value. Which comes first depends on the
    /// stream, not on the record: the interface PCH takes every TU of the
    /// graph in module-path order, so two programs sharing an object cache
    /// would disagree on the record's call ABI. A constructor defined in
    /// the class has no redeclaration. The members of a class template are
    /// instantiated, never redeclared, so they keep the one form.
    fn tagged_transfer(self, f: *Declarations::FunctionDecl, owner: *Decl?) -> bool {
        if f->is_operator
            || f->body_kind != Declarations::FnBodyKind::Block
            || !AttrFacts::is_relocatable(owner)
            || self.ms_abi() {
            return false
        }

        if !self.is_ctor_of(f, owner) || !self.is_special_member(f, owner) {
            return false
        }

        var chain = self.owner_chain(unwrap!(owner))
        for var i: usize = 0; i < chain.size(); ++i {
            if DeclFacts::decl_generic_params(chain[i]).size() > 0 {
                return false
            }
        }

        return true
    }

    /// The braces that build array type `t` element by element from the
    /// array `rest` names (`{e[0], e[1]}`, an inner array its own braces):
    /// a C++ array member is not built from another array. The first leaf
    /// is read from `first`, which is `rest` or an expression that yields
    /// the same array after running something once. Anything but an array
    /// is `first` itself.
    static fn array_elems(t: *Type?, const first: string, const rest: string) -> string {
        // only the canonical type holds the length a constant names
        var *c? = if (t != &null && t->canonical != &null) => (t->canonical) else => t
        var *a? = dyn_cast_if_present<FixedArrayType>(canon_unqual(c))
        if a == &null {
            return first.copy()
        }

        var s = "{"
        for var i: u64 = 0; i < a->size_bits; ++i {
            if i > 0 {
                s += ", "
            }

            var head = if (i == 0) => (first.copy()) else => rest.copy()
            s += Speller::array_elems(
                a->element,
                head + f"[{i}]",
                rest.copy() + f"[{i}]",
            )
        }

        return s + "}"
    }

    /// The leading parameter of a tagged transfer constructor
    /// (tagged_transfer): the ADT variant tag, which no constructor a
    /// Kairo class declares takes.
    static fn transfer_tag() -> string {
        return "::" + LowerTargets::adt_variant_tag() + "<0>"
    }

    /// `d` emits no constructor: a C++ aggregate (a struct or union always
    /// is one to Kairo; a class only with no constructor of any kind).
    fn is_aggregate_record(self, d: *Decl) -> bool {
        if isa<Declarations::StructDecl>(d) || isa<Declarations::UnionDecl>(d) {
            return true
        }

        if !isa<Declarations::ClassDecl>(d) {
            return false
        }

        var *c = cast<Declarations::ClassDecl>(d)
        for var i: usize = 0; i < c->methods.size(); ++i {
            var *m = c->methods[i]
            if !is_null_addr(m) && self.is_ctor_of(m, d) {
                return false
            }
        }

        return true
    }

    /// The registry's entry for `d`, null for a declaration that is no
    /// implicit instance.
    fn instance_entry(self, d: *Decl?) -> *InstanceEntry? {
        var *r? = Speller::rep(d)
        if r == &null || self._cg->instances == &null || !DeclFacts::decl_is_instance(r) {
            return &null
        }

        return unwrap!(self._cg->instances)->entry_of(r)
    }

    /// The rep of the decl that defines `d`: for an implicit instance, the
    /// partial specialization the registry selected for it, else its
    /// pattern (`Store<*i32>` has the partial's fields, not T's); `d`'s rep
    /// otherwise.
    fn defining_decl(self, d: *Decl?) -> *Decl? {
        var *r? = Speller::rep(d)
        if r == &null || !DeclFacts::decl_is_instance(r) {
            return r
        }

        var *e? = self.instance_entry(r)
        if e != &null && e->pattern != &null {
            return Speller::rep(e->pattern)
        }

        return Speller::rep(DeclFacts::decl_pattern(r))
    }

    /// THE redirect from an ADT enum to the record it is written as
    /// (EnumDecl::adt_layout). A plain enum, every other decl, and an ADT
    /// whose record was never built (sema stopped before the lowerings) are
    /// themselves.
    static fn adt_record(d: *Decl?) -> *Decl? {
        var *en? = dyn_cast_if_present<Declarations::EnumDecl>(d)
        if en == &null || !en->is_adt || en->adt_layout == &null {
            return d
        }

        return en->adt_layout
    }

    /// The entity's representative (redecl canonical).
    static fn rep(d: *Decl?) -> *Decl? {
        if d == &null {
            return &null
        }

        match d->kind {
            case DeclKind::ClassDecl {
                return (unsafe (cast<Declarations::ClassDecl>(
                    d,
                )->canonical_decl() as *Declarations::ClassDecl))
            } case DeclKind::StructDecl {
                return (unsafe (cast<Declarations::StructDecl>(
                    d,
                )->canonical_decl() as *Declarations::StructDecl))
            } case DeclKind::UnionDecl {
                return (unsafe (cast<Declarations::UnionDecl>(
                    d,
                )->canonical_decl() as *Declarations::UnionDecl))
            } case DeclKind::EnumDecl {
                return (unsafe (cast<Declarations::EnumDecl>(
                    d,
                )->canonical_decl() as *Declarations::EnumDecl))
            } case DeclKind::InterfaceDecl {
                return (unsafe (cast<Declarations::InterfaceDecl>(
                    d,
                )->canonical_decl() as *Declarations::InterfaceDecl))
            } case DeclKind::FunctionDecl {
                return (unsafe (cast<Declarations::FunctionDecl>(
                    d,
                )->canonical_decl() as *Declarations::FunctionDecl))
            } case DeclKind::ModuleDecl {
                return (unsafe (cast<Declarations::ModuleDecl>(
                    d,
                )->canonical_decl() as *Declarations::ModuleDecl))
            } default {
                return d
            }
        }
    }

    /// The DeclContext a scope-owning decl IS, or null.
    static fn dc_of(d: *Decl?) -> *DeclContext? {
        if d == &null {
            return &null
        }

        match d->kind {
            case DeclKind::ClassDecl {
                return (cast<Declarations::ClassDecl>(d))
            } case DeclKind::StructDecl {
                return (cast<Declarations::StructDecl>(d))
            } case DeclKind::UnionDecl {
                return (cast<Declarations::UnionDecl>(d))
            } case DeclKind::EnumDecl {
                return (cast<Declarations::EnumDecl>(d))
            } case DeclKind::InterfaceDecl {
                return (unsafe (cast<Declarations::InterfaceDecl>(d)))
            } case DeclKind::FunctionDecl {
                return (cast<Declarations::FunctionDecl>(d))
            } case DeclKind::ModuleDecl {
                return (cast<Declarations::ModuleDecl>(d))
            } case DeclKind::ExtensionDecl {
                return (unsafe (cast<Declarations::ExtensionDecl>(d)))
            } default {
                return &null
            }
        }
    }

    /// The TU a DeclContext chain bottoms out in.
    static fn tu_of_dc(dc: *DeclContext?) -> *TranslationUnit? {
        var *c? = dc
        while c != &null {
            if c->dc_kind == DeclContextKind::TranslationUnit {
                return unsafe (((c as unsafe *DeclContext) as unsafe *TranslationUnit) as *TranslationUnit)
            }

            // Inside an out-of-line definition (a parameter, a local): the
            // file it is written in, as tu_of says.
            if c->dc_kind == DeclContextKind::Function && c->dc_owner != &null {
                var *of? = dyn_cast_if_present<Declarations::FunctionDecl>(
                    c->dc_owner,
                )

                if of != &null && Speller::_defined_out_of_line(of) {
                    c = of->lexical_dc
                    continue
                }
            }

            c = c->dc_parent
        }

        return &null
    }

    /// `f` is a Kairo definition of a function C++ declares: an
    /// out-of-line `fn W::at` / `fn ns::f` whose chain starts at an imported
    /// declaration. C++ already has the declaration, so nothing
    /// declares it again; EmitIR::_foreign_def writes the definition in the
    /// C++ declaration's own signature.
    pub static fn defines_foreign(f: *Declarations::FunctionDecl?) -> bool {
        if f == &null || (!f->is_out_of_line()) {
            return false
        }

        var first: *Declarations::FunctionDecl? = unsafe (f->first_decl() as *Declarations::FunctionDecl?)
        return first != null && first != f && DeclFacts::decl_is_imported(first)
    }

    /// The C++ name of `f` (defines_foreign) as imported, no leading `::`.
    pub static fn foreign_name(f: *Declarations::FunctionDecl) -> string {
        var nm = DeclFacts::decl_cxx_spelling(
            unsafe (f->first_decl() as *Declarations::FunctionDecl),
        )

        if nm.starts_with("::") {
            nm = nm[2..].copy()
        }

        return nm
    }

    /// What `f` (defines_foreign) is when EmitIR cannot write it, worded
    /// for SC116E; "" when it can. A constructor or destructor has no return
    /// type and takes member initializers; a template's member or a function
    /// template is defined per instance, which an out-of-line definition
    /// does not spell.
    pub static fn foreign_gap(f: *Declarations::FunctionDecl) -> string {
        var unsafe *cxx    = f->first_decl()
        var        nm      = Speller::foreign_name(f)
        var        *owner? = cxx->semantic_dc
        if owner != &null && DeclFacts::decl_in_cxx_template(owner->dc_owner) {
            return "a member of a C++ class template"
        }

        var last  = nm.copy()
        var outer = ""
        var prev  = ""
        var cut   = _rfind_str(nm, "::")
        if cut != usize::MAX {
            last  = nm[cut + 2..].copy()
            outer = nm[0..cut].copy()
            var cut2 = _rfind_str(outer, "::")
            prev = if (cut2 != usize::MAX) => (outer[cut2 + 2..].copy()) else => outer.copy()
        }

        // The qualifier only: `S::operator<` is an operator, `Q<int>::f` an
        // instance's member.
        if _rfind_str(outer, "<") != usize::MAX {
            return "a member of a C++ class template"
        }

        if last.starts_with("~") {
            return "a C++ destructor"
        }

        if last == prev {
            return "a C++ constructor"
        }

        if DeclFacts::decl_generic_params(f).size() > 0 {
            return "a C++ function template"
        }

        // EmitIR writes a block body only; `= default` / `= delete` went nowhere.
        if f->body_kind == Declarations::FnBodyKind::Default {
            return "a defaulted definition"
        }

        if f->body_kind == Declarations::FnBodyKind::Delete {
            return "a deleted definition"
        }

        return ""
    }

    /// `R (nm)(P...) [const] [noexcept]` of `f` (defines_foreign), `nm` its
    /// C++ name: the C++ declaration's parameter types (a `const T&` the Kairo
    /// side reads as `x: T` stays `const T&`), its `const`, and `noexcept`
    /// only when it says so, with the definition's own parameter names. The
    /// definition and a class's friend line both write this, C++ rejects a
    /// redeclaration that differs in any of it. The declarator-id is
    /// parenthesized: after a class return type, `W ::W::at` would lex as
    /// one nested-name-specifier.
    fn foreign_head(self, f: *Declarations::FunctionDecl, const nm: string) -> string {
        var unsafe *cxx        = f->first_decl()
        var        head        = self.declared_return(f) + " (" + nm + ")("
        var        fp:   usize = 0
        var        first       = true
        for var i: usize = 0; i < f->params.size(); ++i {
            var *p = f->params[i]
            if is_null_addr(p) || p->is_self {
                continue
            }

            while fp < cxx->params.size()
                && (is_null_addr(cxx->params[fp]) || cxx->params[fp]->is_self) {
                fp += 1
            }

            if fp >= cxx->params.size() {
                self._ice(
                    f->range,
                    "CXXSpell: a definition of a C++ function has more parameters than its declaration",
                )
            }

            if !first {
                head += ", "
            }

            first = false
            head += self.decl(
                cxx->params[fp]->type_,
                self.param_name(p, Speller::fid_of(f)),
            )

            fp += 1
        }

        head += ")"
        if f->is_method() && f->is_const() {
            head += " const"
        }

        if cxx->ffi_noexcept {
            head += " noexcept"
        }

        return head
    }

    /// The C++ spelling recorded for `f`'s parameter `p`
    /// (FFILinkage::cxx_param_spellings: an imported function's, as clang
    /// spells it, or the C type a Kairo FFI declaration was written with),
    /// or "" when there is none. The list holds the value parameters only.
    pub static fn cxx_param_spelling(f: *Declarations::FunctionDecl?,
                                     p: *Declarations::ParamDecl?) -> string {
        if f == &null || p == &null || p->is_self {
            return ""
        }

        var k: usize = 0
        for var i: usize = 0; i < f->params.size(); ++i {
            var *q = f->params[i]
            if q == p {
                break
            }

            if !is_null_addr(q) && !q->is_self {
                k += 1
            }
        }

        if k >= f->cxx_param_spellings.size() {
            return ""
        }

        return f->cxx_param_spellings.get(k)->copy()
    }

    /// `f` is a definition written out of line, whose own file (lexical_dc)
    /// is where its names were interned (tu_of).
    priv static fn _defined_out_of_line(f: *Declarations::FunctionDecl?) -> bool {
        return f != &null && f->is_out_of_line() && f->lexical_dc != &null
    }

    /// The record `d` is a member of (a method, a constructor, a field, a
    /// static one, a nested type), or null for a namespace-scope decl. An
    /// extension member is its scope's static member, not the target's:
    /// null, unless `with_extension`, which answers the extension.
    pub static fn member_owner(d: *Decl?, with_extension: bool = false) -> *Decl? {
        if d == &null {
            return &null
        }

        var *dc? = d->semantic_dc
        if dc == &null || !dc->is_type_scope() || dc->dc_owner == &null {
            return &null
        }

        if dc->dc_kind == DeclContextKind::Extension && !with_extension {
            return &null
        }

        return Speller::rep(dc->dc_owner)
    }

    /// `f`'s body is written in every TU that declares it, not one
    /// object's: a body compiled into its dependents
    /// (DeclFacts::fn_body_in_dependents) or an `eval` one, which every
    /// TU that evaluates a call needs.
    pub static fn body_in_every_tu(f: *Declarations::FunctionDecl?) -> bool {
        return DeclFacts::fn_body_in_dependents(f) || f != &null && f->is_eval()
    }

    /// The record `f` defines a member of, when `f` is written out of line
    /// in another file than the record's and its body is one object's
    /// (body_in_every_tu false): that file's TU writes it. Only that TU's
    /// plan walked the body, only its imports declare what the body names,
    /// and an object built from the record's file alone never sees it.
    /// Null for anything else, which the record's TU writes
    /// (EmitIR::_record_bodies).
    static fn ool_body_owner(f: *Declarations::FunctionDecl?) -> *Decl? {
        if f == &null
            || !Speller::_defined_out_of_line(f)
            || !f->has_body()
            || Speller::body_in_every_tu(f) {
            return &null
        }

        var *owner? = Speller::member_owner(f)
        if owner == &null || Speller::tu_of(f) == Speller::tu_of(owner) {
            return &null
        }

        return owner
    }

    pub static fn tu_of(d: *Decl?) -> *TranslationUnit? {
        if d == &null {
            return &null
        }

        // An out-of-line definition (`fn C::m`, `fn W::at` of a C++ class)
        // belongs, for lookup, to its class or namespace; its tokens are the
        // file's it is written in, which need not be the class's. Every name
        // in it (its own, its parameters', its locals') was interned there,
        // so that file's table spells them: read through the class's, `m`
        // is whatever name sits at its index there (`no_warn`).
        var *of? = dyn_cast<Declarations::FunctionDecl>(d)
        if Speller::_defined_out_of_line(of) {
            return Speller::tu_of_dc(d->lexical_dc)
        }

        var *dc? = d->semantic_dc
        if dc == &null {
            dc = d->lexical_dc
        }

        if dc == &null {
            // A scope owner with no parent link (an ExtensionDecl has no
            // semantic_dc): use its own chain, or fid_of answers u32(-1)
            // and friend_scopes_of finds no same-file scope.
            var *own? = Speller::dc_of(d)
            if own != &null {
                dc = own->dc_parent
            }
        }

        return Speller::tu_of_dc(dc)
    }

    pub static fn fid_of(d: *Decl?) -> u32 {
        var *tu? = Speller::tu_of(d)
        if tu == &null {
            return u32::MAX
        }

        return tu->fid
    }

    /// `s` as a C++ narrow string literal, quotes included: printable ASCII
    /// as it is, a quote and a backslash escaped, every other byte octal (three digits,
    /// so a following digit is never read into it).
    static fn c_string(const s: string) -> string {
        return c_string_literal(s)
    }

    /// Where a declaration's C++ tokens are anchored: its name token, or for
    /// an operator (whose `name` is a default Token) the span of its operator
    /// tokens, `[` through `]` for `op []`. op_token always has an element.
    static fn at(d: *Decl?) -> SourceRange {
        var *f? = dyn_cast_if_present<Declarations::FunctionDecl>(d)
        if f != &null && f->is_operator {
            var r = f->op_token[0].range
            for var j: usize = 1; j < f->op_token.size(); ++j {
                r = r | f->op_token[j].range
            }

            return r
        }

        var t = DeclFacts::decl_name_tok(d)
        if t.range.is_valid() {
            return t.range
        }

        return unwrap!(d)->range
    }

    /// A name token's spelling, read in `fid`'s table (imm_name), or
    /// through the expansion when a macro body wrote it: a wrapped token's
    /// imm is its MacroExpansionInfo record, not an identifier, and read as
    /// one it named whatever identifier sat at that index (`fn get(o: i32)`
    /// declared by `mm!()` in a class came out as `mm(signed int main)`, so
    /// the member was missing and its body's `o` undeclared). A free
    /// function survived only because its uses were spelled the same wrong
    /// way. Every codegen read of a declared name goes through here.
    pub fn tok_name(self, t: Token, fid: u32) -> string {
        if t.kind == TokenKind::TkMacroExpand && !is_null_addr(self._cg->ctx->tcm) {
            var txt = TokenText::resolve(t, self._cg->ctx->tcm)
            return Speller::ident_safe(*txt.get_text())
        }

        return self.imm_name(t.imm, fid)
    }

    /// A parameter's C++ name, read in `fid`'s table: its own, or for a `_`
    /// parameter (a discard, NameResolution::_is_discard) one of its own by
    /// position (LowerTargets::param_spelling), so two of them do not clash
    /// in one list. Every codegen spelling of a parameter's name,
    /// declaration or forward, goes through here so the two agree.
    pub fn param_name(self, p: *Declarations::ParamDecl, fid: u32) -> string {
        return LowerTargets::param_spelling(
            self.tok_name(p->name, fid),
            p->index as usize,
        )
    }

    /// `p` is written `_`: it binds no name (NameResolution::_is_discard),
    /// so param_name spells it apart.
    pub fn is_discard_param(self, p: *Declarations::ParamDecl, fid: u32) -> bool {
        return LowerTargets::is_discard_spelling(self.tok_name(p->name, fid))
    }

    /// A decl's name imm indexes ITS OWN TU's table (hard invariant #2).
    pub fn imm_name(self, imm: u32, fid: u32) -> string {
        if imm == u32::MAX {
            return "<?>"
        }

        var *tcm = self._cg->ctx->tcm
        if is_null_addr(tcm) {
            return "<?>"
        }

        var *tbl? = tcm->get_imm_table_for_fid(fid)
        if tbl == &null {
            return "<?>"
        }

        return Speller::ident_safe(tbl->get_ident(imm))
    }

    /// A Kairo name as one C++ identifier. Kairo names may carry `#` or
    /// non-ASCII bytes (`#type`, `a#b`, `gr\xC3\xB6\xC3\x9Fe`), which no C++ token can
    /// hold: EmitSink::spell ICEs on them. Each such byte becomes `__xHH`, so
    /// the declaration and every use (both read the name through here) agree
    /// and distinct Kairo names stay distinct (`#op` vs `op#`). Plain
    /// names come back untouched, keeping the no-mangling ABI for them.
    static fn ident_safe(const s: string) -> string {
        var clean = true
        for var i: usize = 0; i < s.size(); ++i {
            var c  = s.data()[i]
            var ok = is_ident_char(c)
            if !ok {
                clean = false
                break
            }
        }

        if clean {
            return s.copy()
        }

        var hex = "0123456789ABCDEF"
        var out = ""
        for var i: usize = 0; i < s.size(); ++i {
            var c  = s.data()[i]
            var ok = is_ident_char(c)
            if ok {
                out.push(c)
                continue
            }

            var b = ((c) as u32)
            out += "__x"
            out.push(hex.data()[(b >> 4) as usize])
            out.push(hex.data()[(b & 15) as usize])
        }

        return out
    }

    /// `geo/vec.hh` for the TU's module path, `geo/vec.<stem>.k.hh` for a
    /// file that pins it, since other files may pin it too.
    fn header_path(self, tu: *TranslationUnit?) -> string {
        return header_path_of(self.module_segments(tu), pin_stem(tu))
    }

    /// `extern "C" ` for a Kairo-authored `ffi "c"` free function, else "".
    /// It leads the declaration AND the definition: the symbol must be the
    /// bare name (a linker script's `Reset_Handler`, a C caller's), never
    /// the namespace-mangled one. Either redecl may carry the prefix, so the
    /// chain's canonical is asked too.
    static fn c_linkage(f: *Declarations::FunctionDecl?) -> string {
        if f == &null {
            return ""
        }

        var unsafe *c = f->canonical_decl()
        if f->is_ffi_c() || c != &null && c->is_ffi_c() {
            return "extern \"C\" "
        }

        return ""
    }

    /// The arithmetic pointee of `p` when it is an `unsafe *T` the Speller
    /// spells through LowerTargets::may_alias, else null: an integer wider
    /// than a byte or a floating-point type, qualifiers aside. A byte type
    /// already aliases everything, and a record, a pointer or a type that
    /// depends on a parameter keeps plain `T*` (a dependent one would stop
    /// C++ deducing T from the argument).
    static fn may_alias_pointee(p: *PointerType?) -> *Type? {
        if p == &null || !p->is_unsafe_ptr || is_null_addr(p->pointee) {
            return &null
        }

        // an atomic pointee is its class, which is no other type's storage
        var *pt? = p->pointee->canonical
        if pt == &null || canon_has_atomic(pt) {
            return &null
        }

        var *b? = dyn_cast_if_present<BuiltinType>(canon_unqual(pt))
        if b == &null {
            return &null
        }

        var *info = b->info()
        if !info->is_integer() && !info->is_float() {
            return &null
        }

        if info->bits == 8 {
            return &null
        }

        return b
    }

    /// `t` is a safe `*T` the optimizer may be told is never null
    /// (-fnonnull-safe-pointers): not `unsafe *T`, not `*T?` (a nullable is
    /// no PointerType), and nothing that depends on a parameter, whose
    /// instance may be anything.
    static fn nonnull_pointer(t: *Type?) -> bool {
        if t == &null
            || t->canonical == &null
            || t->is_dependent()
            || t->is_instantiation_dependent() {
            return false
        }

        var *p? = dyn_cast_if_present<PointerType>(canon_unqual(t->canonical))
        return p != &null && !p->is_unsafe_ptr
    }

    /// A safe `*T` (nonnull_pointer) whose pointee has a size and an
    /// alignment Sema knows: no `void`, no zero-sized type (its pointer may
    /// dangle at any address), no interface, no instance of a C++ template,
    /// no array whose extent is open, run-time or a generic value. C++ may
    /// still not have completed the pointee where it is used; the helpers
    /// test that (LowerTargets::is_known).
    ///
    /// `kairo_only`: also no pointee that C++ defines (an imported record,
    /// or an array of one).
    static fn sized_pointer(t: *Type?, kairo_only: bool = false) -> bool {
        return Speller::sized_pointer_pointee(t, kairo_only) != &null
    }

    /// The pointee of a safe `*T` that sized_pointer accepts, or null.
    static fn sized_pointer_pointee(t: *Type?, kairo_only: bool = false) -> *Type? {
        if !Speller::nonnull_pointer(t) {
            return &null
        }

        var *p = cast<PointerType>(unwrap!(canon_unqual(unwrap!(t)->canonical)))
        if !Speller::sized_pointee(p->pointee, kairo_only) {
            return &null
        }

        return p->pointee
    }

    static fn sized_pointee(t: *Type?, kairo_only: bool) -> bool {
        if t == &null
            || t->canonical == &null
            || t->is_dependent()
            || t->is_instantiation_dependent()
            || zst_verdict(t) != ZstVerdict::No {
            return false
        }

        var *c? = canon_unqual(t->canonical)
        if isa_and_present<BuiltinType>(c) {
            var k = cast<BuiltinType>(unwrap!(c))->builtin
            return k != BuiltinKind::Void && k != BuiltinKind::Never
        }

        if isa_and_present<PointerType>(c) {
            return true
        }

        if isa_and_present<RecordType>(c) {
            var *r  = cast<RecordType>(unwrap!(c))
            var *d? = r->decl
            if d == &null || d->kind == DeclKind::InterfaceDecl {
                return false
            }

            // A C++ template instance, or a record in one: its size is asked
            // for by instantiating it, which may be an error of its own (a
            // field of a type C++ has only declared), and no test in C++
            // turns that error into an answer.
            var cxx      = DeclFacts::decl_is_imported(d)
            var instance = r->args.size() > 0 || r->outer != &null
            var *o?      = d
            while o != &null {
                instance = instance || DeclFacts::decl_is_instance(o)
                cxx      = cxx || DeclFacts::decl_is_cxx_instance(o)
                o        = DeclFacts::decl_type_owner(o)
            }

            return !(cxx && (kairo_only || instance))
        }

        var *a? = dyn_cast_if_present<FixedArrayType>(c)
        if a == &null || a->is_incomplete || a->runtime_extent || a->extent_param != &null {
            return false
        }

        return Speller::sized_pointee(a->element, kairo_only)
    }

    /// May the emitted code carry `f`'s purity marks, the attribute and the
    /// speculatable value? Never where the check withheld them
    /// (FunctionDecl::emits_purity). Else a library function's always; a user
    /// file's only with -finfer-purity, a written promise included.
    pub fn may_mark(self, f: *Declarations::FunctionDecl) -> bool {
        return f->emits_purity()
            && (decl_in_library(f) || !is_null_addr(self._cg) && self._cg->opts.user_purity)
    }

    /// `f`'s const or pure attribute, with its trailing space, or "": a
    /// written promise or -finfer-purity's verdict (FnPurityCheck::settle),
    /// which is stamped on every link, so each head agrees.
    /// Either attribute is `willreturn` to the backend, so it is spelled only
    /// on a function proven to return, a crash included: one inside a
    /// call that the backend drops or moves would be dropped with it. Never
    /// under --fp-model=strict: float code reads the rounding mode and sets
    /// the exception flags, which neither attribute lets it do.
    pub fn purity_attr(self, f: *Declarations::FunctionDecl?) -> string {
        if f == &null || !self.may_mark(f) {
            return ""
        }

        var unsafe *c       = f->canonical_decl()
        var        inferred = f->inferred_purity
        if inferred == (Declarations::PurityLevel::None as u8) && c != &null {
            inferred = c->inferred_purity
        }

        var strict = !is_null_addr(self._cg) && self._cg->opts.strict_fp
        var proven = !strict
            && (f->purity_proof == (Declarations::PurityProof::Proven as u8)
                || c != &null && c->purity_proof == (Declarations::PurityProof::Proven as u8))
        var is_const = f->is_const_fn
            || c != &null && c->is_const_fn
            || inferred == (Declarations::PurityLevel::Const as u8)
        var is_pure = f->is_pure
            || c != &null && c->is_pure
            || inferred == (Declarations::PurityLevel::Pure as u8)
        // A type pack's elements are the function's inputs, and they arrive
        // as references (`T&&... xs`, forwarding_pack): reading one reads
        // the caller's memory, so memory(read) is the most a const function
        // that takes one may promise clang.
        if proven && is_const && !Speller::forwarding_pack(DeclFacts::decl_pack_param(f)) {
            return LowerTargets::attr_const()
        }

        return if (proven && (is_const || is_pure)) => (LowerTargets::attr_pure()) else => ""
    }

    /// The C++ attributes of `@hot_path` / `@cold_path` / `@pure` / `const fn`
    /// and the calling convention, each with a trailing space, or "". The declaration (InterfaceEmitter)
    /// and the definition (EmitIR) both call this, so the two heads agree.
    /// Either redecl may carry the Kairo attribute, so the chain's canonical
    /// is asked too, as c_linkage does. `const` implies the weaker `pure`.
    ///
    /// A `@target` is spelled as the backend's per-function target
    /// attribute in the compile's target's form, `arch=` expanded to its
    /// features (the backend's own `arch=` would replace the file's CPU
    /// features). A line file's own functions also get the own marker
    /// (line_own_attr).
    fn fn_attrs(self, f: *Declarations::FunctionDecl?) -> string {
        if f == &null {
            return ""
        }

        var unsafe *c = f->canonical_decl()
        var        s  = ""
        if f->hot_path || c != &null && c->hot_path {
            s += LowerTargets::attr_hot()
        }

        if f->no_inline || c != &null && c->no_inline {
            s += LowerTargets::attr_noinline()
        }

        if f->always_inline || c != &null && c->always_inline {
            s += LowerTargets::attr_always_inline()
        }

        if f->cold_path || c != &null && c->cold_path {
            s += LowerTargets::attr_cold()
        }

        // `@link_section`, on whichever redeclaration wrote it.
        var sec = AttrFacts::link_section_of(f)
        if sec.is_empty() && c != &null {
            sec = AttrFacts::link_section_of(
                unsafe (c as *Declarations::FunctionDecl?),
            )
        }

        if !sec.is_empty() {
            s += LowerTargets::attr_section(sec) + " "
        }

        s += self.purity_attr(f)

        // The convention, from whichever link wrote it: RedeclMerge holds
        // the chain to one value, so either answers.
        var cc = f->call_conv
        if cc == 0 && c != &null {
            cc = c->call_conv
        }

        s += Speller::call_conv_attr(cc)
        // The declaring file's `@set_file_target` line counts as if each of
        // its functions carried it: an `inline` body or a generic
        // instance is compiled in an importer, whose own level lacks it.
        s += Speller::target_attr(
            file_line_text(f),
            AttrFacts::target_text(f),
            self._cg->opts.target_triple,
        )

        s += self.line_own_attr(f)
        return s
    }

    /// The own marker of a function or global the TU's own file declares,
    /// when the TU is a line file built as a line object and companions
    /// (EmitOptions::line_own), with its trailing space; else "". The split
    /// passes (Optimize/LineSplit.hh) take what carries it for the file's own
    /// and everything else for bodies the file only uses, so a generic
    /// pattern or instance never carries it: an instance minted here may be
    /// another file's body.
    /// A line file's companions hold no body of the file's own: its code
    /// is built at the line's level only, and a call it makes may pass a
    /// lane vector in a form the companion's level cannot. `f` is spelled
    /// as a declaration there. An `inline` body stays (clang emits it only
    /// where a body it keeps calls it), and so does an `eval fn`.
    fn line_body_elided(self, f: *Declarations::FunctionDecl?) -> bool {
        var r = self._cg->opts.line_role
        return (r == LINE_COMPANION || r == LINE_KEYED)
            && f != &null
            && !f->is_inline()
            && !f->is_eval()
            && !self.line_own_attr(f).is_empty()
    }

    fn line_own_attr(self, d: *Decl?) -> string {
        if !self._cg->opts.line_own || d == &null || self._cg->tu == &null {
            return ""
        }

        if Speller::fid_of(d) != unwrap!(self._cg->tu)->fid {
            return ""
        }

        var *o?        = d
        var depth: u32 = 0
        while o != &null && depth < 64 {
            if DeclFacts::decl_is_generic(o) || DeclFacts::decl_is_instance(o) {
                return ""
            }

            o = DeclFacts::decl_type_owner(o)
            depth += 1
        }

        return "__attribute__((annotate(\"" + line_own_marker() + "\"))) "
    }

    /// The backend target attribute of a function built with a file's
    /// `@set_file_target` string `line` and its own `@target` string `own`,
    /// with its trailing space, or "" when both add nothing or `triple` is
    /// empty. A closure passes its file's line alone.
    pub static fn target_attr(const line:   string,
                              const own:    string,
                              const triple: string) -> string {
        if triple.is_empty() {
            return ""
        }

        var feats = expand_target_text(line, triple)
        for var n in expand_target_text(own, triple) {
            if !(n in feats) {
                feats.push(n.copy())
            }
        }

        if feats.is_empty() {
            return ""
        }

        return "__attribute__((target(\"" + target_attr_text(
            target_family(triple),
            feats,
        ) + "\"))) "
    }

    /// The C++ attribute of a FunctionDecl::call_conv / FunctionPointerType::
    /// call_conv value, with its trailing space, or "" for the default.
    pub static fn call_conv_attr(cc: u8) -> string {
        if cc == CALL_CONV_PRESERVE_MOST {
            return LowerTargets::attr_preserve_most()
        }

        if cc == CALL_CONV_PRESERVE_ALL {
            return LowerTargets::attr_preserve_all()
        }

        if cc == CALL_CONV_PRESERVE_NONE {
            return LowerTargets::attr_preserve_none()
        }

        return ""
    }

    /// The C++ literal of the integer constant `c`. The 64-bit minimum has
    /// no literal (its magnitude is no long long), so it is spelled as an
    /// expression; a magnitude past the long long range takes `u`, which
    /// keeps clang from warning that the literal is too large for a signed
    /// type.
    static fn int_const(c: Declarations::IntConst) -> string {
        var min_mag = (1 as u64) << (63 as u64)
        if c.neg {
            if c.mag == min_mag {
                return "(-9223372036854775807 - 1)"
            }

            return f"-{c.mag}"
        }

        if c.mag >= min_mag {
            return f"{c.mag}u"
        }

        return f"{c.mag}"
    }

    /// The field `f`'s default when FieldInitLowering folded it to a
    /// constant (FieldDecl::init_fold), as C++ text; "" for a default that
    /// calls a thunk and for a field with none. The class's default member
    /// initializer and a construction that builds the field on its own
    /// (EmitIR::_raw_default) spell the one value.
    fn field_const_default(self, f: *Declarations::FieldDecl) -> string {
        match f->init_fold {
            case Declarations::FieldFold::Int {
                var c = Declarations::IntConst{}
                c.ok  = true
                c.neg = f->init_neg
                c.mag = f->init_mag
                return Speller::int_const(c)
            } case Declarations::FieldFold::True {
                return "true"
            } case Declarations::FieldFold::False {
                return "false"
            } case Declarations::FieldFold::Null {
                return "nullptr"
            } default {
                return ""
            }
        }
    }

    /// Some dimension of array type `t` has a value parameter's length:
    /// how many elements it has is known per instance only.
    pub static fn param_extent(t: *Type?) -> bool {
        var *a? = dyn_cast_if_present<FixedArrayType>(t)
        if a == &null {
            return false
        }

        if a->extent_param != &null {
            return true
        }

        return Speller::param_extent(canon_unqual(a->element))
    }

    /// Field `f` is an array whose length is a value parameter's: the
    /// memberwise constructor takes its elements as one value
    /// (LowerTargets::memberwise_elems).
    pub static fn param_array_field(f: *Declarations::FieldDecl?) -> bool {
        return f != &null
            && f->type_ != &null
            && Speller::param_extent(canon_unqual(unwrap!(f->type_)->canonical))
    }

    /// A value of type `v` for a field of type `t` is a number for one that
    /// holds a number, in a `?` or not. A generic body hands it over in its own
    /// type: the declaration that serves an instance may give the field another
    /// type than `t`, and through `t` the value could lose digits or widen past it.
    /// `all`: the floats that are library classes (f256, f512, f8) count too.
    pub static fn number_slot(v: *Type?, t: *Type?, all: bool = false) -> bool {
        var *c? = canon_unqual(t)
        var *n? = dyn_cast_if_present<NullableType>(c)
        if n != &null {
            c = canon_unqual(n->inner)
        }

        var *a? = dyn_cast_if_present<BuiltinType>(canon_unqual(v))
        var *b? = dyn_cast_if_present<BuiltinType>(c)
        return a != &null
            && b != &null
            && (builtin_info(a->builtin)->is_integer()
                || Speller::ieee_float(v)
                || all && builtin_info(a->builtin)->is_float())
            && (builtin_info(b->builtin)->is_integer()
                || Speller::ieee_float(c)
                || all && builtin_info(b->builtin)->is_float())
    }

    /// How many values a struct's memberwise constructor takes for field
    /// `f` (InterfaceEmitter::_memberwise_ctor), in the order the record
    /// stores its fields: none for a static field or an anonymous union,
    /// which braces do not build; an array's leaves, row-major (no C++
    /// function returns an array, so each leaf is its own value); one for
    /// anything else, and for an array whose length is a value parameter's
    /// (param_array_field), known per instance only.
    pub static fn memberwise_slots(f: *Declarations::FieldDecl?) -> u64 {
        if f == &null || f->is_static() || f->is_anonymous_union {
            return 0
        }

        if f->type_ == &null || unwrap!(f->type_)->canonical == &null {
            return 1
        }

        var *t? = canon_unqual(unwrap!(f->type_)->canonical)
        if Speller::param_extent(t) {
            return 1
        }

        var n:  u64 = 1
        var *a?     = dyn_cast_if_present<FixedArrayType>(t)
        while a != &null {
            n = n * (a->size_bits as u64)
            a = dyn_cast_if_present<FixedArrayType>(canon_unqual(a->element))
        }

        return n
    }

    /// The lengths of array field `f`, outermost first (`3x2`), "n" where a
    /// value parameter gives one, "" for any other field: what the slots'
    /// name says of the shape (LowerTargets::memberwise_at).
    pub static fn slot_shape(f: *Declarations::FieldDecl) -> string {
        if Speller::param_array_field(f) {
            return "n"
        }

        var s = ""
        var *t? = if (f->type_ != &null) => (canon_unqual(unwrap!(f->type_)->canonical)) else => &null
        var *a? = dyn_cast_if_present<FixedArrayType>(t)
        while a != &null {
            s += (if (s.size() == 0) => ("") else => "x") + f"{a->size_bits as u64}"
            a = dyn_cast_if_present<FixedArrayType>(canon_unqual(a->element))
        }

        return s
    }

    /// `d` declares a constructor, a deleted one included: its C++ class
    /// is no aggregate, so braces build a struct of it through the
    /// memberwise constructor, never a designated initializer. `at_eval`: an
    /// `eval` one.
    pub fn declares_ctor(self, d: *Decl?, at_eval: bool = false) -> bool {
        var ms = DeclFacts::decl_methods(d)
        var nm = self.leaf(d)
        for var i: usize = 0; i < ms.size(); ++i {
            var *m = ms[i]
            if !is_null_addr(m)
                && !m->is_operator
                && (!at_eval || m->is_eval())
                && self.leaf(m) == nm {
                return true
            }
        }

        return false
    }

    /// `[thread_local] T const name` for a namespace-scope variable: the one
    /// spelling the interface's `extern` declaration and EmitIR's definition
    /// both use, because C++ rejects a redeclaration whose type differs.
    /// Never `static`: at namespace scope that is internal linkage, and
    /// every object there already has static storage duration. The binding's
    /// `const` goes in the declarator so it qualifies the variable itself:
    /// `int *const p`, not `const int *p`. `eval` is `const` here too; the
    /// definition adds `constexpr` (`extern constexpr` is ill-formed).
    /// `T __kairo_ginit_x()`: the thunk that initializes `v` when its
    /// initializer reaches a private member (EmitIR::_global_var); its
    /// definition and the friend line (InterfaceEmitter::_friends) share it.
    /// A global built field by field (raw_global) has a thunk that builds
    /// its object in place instead, `void __kairo_ginit_x(T& __k_go)`,
    /// under the same name, so the friend line covers it too.
    fn ginit_decl(self, v: *Declarations::VariableDecl) -> string {
        var th = LowerTargets::global_init_thunk(self.leaf(v))
        if Speller::raw_global(v) {
            return "void " + th + "(" + self.decl(
                v->type_,
                "&" + LowerTargets::union_global_obj(),
            ) + ")"
        }

        return self.decl(v->type_, th + "()")
    }

    /// The namespace-scope variable `v` is built field by field in the
    /// order written (SequenceLowering::_raw_global): its object lives in
    /// storage EmitIR::_global_var defines beside it, and `v` is declared
    /// as a reference to it, in its `extern` declaration and its
    /// definition alike (global_var).
    static fn raw_global(v: *Declarations::VariableDecl?) -> bool {
        return v != &null && raw_ordered(v->init)
    }

    /// A `thread` global whose initializer is a literal of a scalar type.
    /// Without `constinit` an importer's `extern thread_local`
    /// cannot know the definition needs no dynamic initialization, so clang
    /// reaches every access through the TLS wrapper, which tests the weak
    /// `_ZTH` init function (cmp, je, call). C++ wants `constinit` on the
    /// initializing declaration whenever any declaration has it, so the
    /// answer is a function of the decl alone and global_var spells it on
    /// both. Literal-only on purpose: a false yes is a clang error, and
    /// anything EmitIR spells as a wrap form or a thunk call stays dynamic.
    /// Never `eval`, whose definition is already `inline constexpr`.
    static fn thread_constinit(v: *Declarations::VariableDecl?) -> bool {
        if v == &null || !v->is_thread || v->is_eval() {
            return false
        }

        if v->type_ == &null || unwrap!(v->type_)->canonical == &null || v->init == &null {
            return false
        }

        var *t? = canon_unqual(unwrap!(v->type_)->canonical)
        var *e? = v->init
        while e != &null && isa<ParenExpr>(e) {
            e = cast<ParenExpr>(e)->inner
        }

        if e == &null {
            return false
        }

        if isa_and_present<PointerType>(t) {
            return isa<NullLiteralExpr>(e) && cast<NullLiteralExpr>(e)->is_ref
        }

        if !isa_and_present<BuiltinType>(t) {
            return false
        }

        var *u? = dyn_cast<UnaryOperatorExpr>(e)
        if u != &null && u->op_token.kind == TokenKind::OpMinus {
            e = u->operand
            while e != &null && isa<ParenExpr>(e) {
                e = cast<ParenExpr>(e)->inner
            }

            return e != &null && (isa<IntegerLiteralExpr>(e) || isa<FloatingLiteralExpr>(e))
        }

        return isa<IntegerLiteralExpr>(e)
            || isa<FloatingLiteralExpr>(e)
            || isa<BooleanLiteralExpr>(e)
            || isa<CharacterLiteralExpr>(e)
    }

    /// Which interface PCH `tu` may share (Compiler/Spec/Codegen.md#the-interface-pch):
    /// TUs of one flavour spell every declaration with the same text, so
    /// one stream serves them all. This is the ONE place a declaration's
    /// spelling depends on the TU writing it rather than on the decl and the
    /// build's options (tls_model below, toolchain TU or not), and a new
    /// such dependence must be folded in here, or a TU would load a
    /// declaration spelled for another.
    pub fn interface_flavour(self, tu: *TranslationUnit?) -> u8 {
        return if (self._toolchain_tu(tu)) => (1 as u8) else => (0 as u8)
    }

    /// The TU is one of the toolchain's libraries' (builtin's, std's, ...):
    /// the toolchain's own objects, which --kairo-lib builds once and every
    /// later link reuses.
    priv fn _toolchain_tu(self, tu: *TranslationUnit?) -> bool {
        if tu == &null {
            return false
        }

        return in_library_root(self.module_segments(tu))
    }

    /// The TLS model attribute of a `thread` global, or "". Every object is
    /// compiled PIC, which on its own makes each access general-dynamic: a
    /// `__tls_get_addr` call, so a leaf like `scope_top`'s reader saves and
    /// restores registers around it even after the linker relaxes the call
    /// away. Decided by the TU being written, not only the decl:
    ///   - a builtin / std TU: initial-exec, for its own globals and every
    ///     one it declares. --kairo-lib builds these objects once for every
    ///     later link, a --shared one included, and initial-exec is valid in
    ///     any image they land in (relaxed to a constant in an executable).
    ///     Never --tls-model: the cache key does not carry it.
    ///   - a user TU linked into an executable (static or PIE): local-exec,
    ///     for its own globals AND the toolchain's it declares extern. Every
    ///     object of that link, the Kairo library's included, is linked
    ///     statically (the library is objects or an archive, never a shared
    ///     object), so every offset is a link-time constant. This is the one
    ///     that matters: create<T> / destroy<T> are instantiated in the user's
    ///     TU, and initial-exec there costs a `mov $off,%rax` before each
    ///     `%fs:(%rax)` access that local-exec folds into the operand. The
    ///     definition staying initial-exec is fine: the model is the access
    ///     sequence of the TU that writes it, and the linker resolves both
    ///     against the same TLS block.
    ///   - a user TU otherwise (--shared, -c): initial-exec for the
    ///     toolchain's (as their own TU spells them), none for the user's, so
    ///     general-dynamic. A dlopen'd library's TLS has no static offset, and
    ///     an object built with -c may end up in one.
    /// An explicit --tls-model wins over both user-TU defaults.
    /// x32: local-exec wherever the rules above say initial-exec. lld
    /// relaxes initial-exec to local-exec only in its REX.W movq / addq
    /// form, and x32's access is a REX-less movl, so a static link of the
    /// library fails. The cost: the library's objects cannot go into
    /// an x32 shared object.
    /// 16-bit code: local-exec there too. Its initial-exec access reads the
    /// offset at an absolute address, which 16-bit code encodes in 16 bits,
    /// and no TLS relocation has that size: the object does not assemble.
    /// It never has a shared object.
    /// ELF only: elsewhere the attribute either means nothing (Mach-O,
    /// wasm) or is not the mechanism (COFF).
    fn tls_model(self, v: *Declarations::VariableDecl?) -> string {
        if v == &null || !v->is_thread || is_null_addr(self._cg) || !self._cg->opts.elf {
            return ""
        }

        var ie = if self._cg->opts.x32 || self._cg->opts.code16 => "local-exec"
                 else => "initial-exec"
        if self._toolchain_tu(self._cg->tu) {
            return LowerTargets::attr_tls_model(ie)
        }

        var m = self.program_tls_model()
        if !m.is_empty() {
            return m
        }

        if self._toolchain_tu(Speller::tu_of(v)) {
            return LowerTargets::attr_tls_model(ie)
        }

        return ""
    }

    /// The TLS model of a thread-local the program's own text defines, on
    /// ELF: --tls-model when given, local-exec when this TU lands in an
    /// executable, else "" (the default model). A runtime array's stack slot
    /// takes it too: its fit check reads the slot on every declaration.
    fn program_tls_model(self) -> string {
        if is_null_addr(self._cg) || !self._cg->opts.elf {
            return ""
        }

        if !self._cg->opts.tls_model.is_empty() {
            return LowerTargets::attr_tls_model(self._cg->opts.tls_model)
        }

        if self._cg->opts.exe_link {
            return LowerTargets::attr_tls_model("local-exec")
        }

        return ""
    }

    /// Whether a global's declared type is const-qualified
    /// (`static X: const T`, and `static const X: T`, which reaches codegen
    /// with a const type): the backend spells its `const` with the type.
    static fn const_type(v: *Declarations::VariableDecl) -> bool {
        var *c? = if (v->type_ != &null) => (unwrap!(v->type_)->canonical) else => &null
        return c != &null
            && c->kind == TypeKind::QualifiedType
            && (cast<QualifiedType>(c)->quals & QUAL_CONST) != 0
    }

    /// Whether nothing writes a global: `const`, `eval` or of a const type.
    /// Exactly the globals the backend declares `const`.
    pub static fn read_only(v: *Declarations::VariableDecl) -> bool {
        return v->is_const() || v->is_eval() || Speller::const_type(v)
    }

    /// The hidden-visibility attribute of a builtin / std global that is
    /// `const` or `eval` and not `pub`, or "". Under PIC a default-visibility
    /// global is preemptible, so every access loads its address from the GOT
    /// and adds the offset at run time (`&EMPTY.b[0]` is a GOT load and an
    /// `add $8`); hidden makes it local to its image and the address one
    /// `lea sym+off(%rip)`. Hidden means one copy per image: the toolchain's
    /// objects are never a shared object of their own, so an executable and
    /// a `--shared` library each link their own. Only a global nothing writes
    /// can be split that way unseen, so a mutable one keeps the default and
    /// the dynamic linker binds every image to one copy: `oom_handler`, the
    /// hash seed, the empty table block and the freestanding arena are
    /// process-wide. Any keyword short of `pub` (`priv`, `prot`, `internal`,
    /// none) qualifies; user code can name an unmarked one (an unmarked
    /// library global is public), and its reference binds inside its own
    /// image like the library's. A user's global keeps the default whatever
    /// it is, since a generic instantiated in another image can reach it.
    /// Follows the decl alone, never the TU writing it: the definition and
    /// every extern declaration must agree. `thread` globals are left to
    /// tls_model. ELF only, as tls_model.
    fn data_visibility(self, v: *Declarations::VariableDecl) -> string {
        if v->is_thread || is_null_addr(self._cg) || !self._cg->opts.elf {
            return ""
        }

        if !Speller::read_only(v) || Speller::vis_of(v) == vis_pub() {
            return ""
        }

        if !self._toolchain_tu(Speller::tu_of(v)) {
            return ""
        }

        return LowerTargets::attr_hidden()
    }

    /// Whether a written header defines the constant `v` for its reader. A
    /// hidden global is its own image's alone, and the header's inline code
    /// reads it in an image that may hold no other copy. An `eval` binding is
    /// defined in every file that reads it as it is
    pub fn header_copy(self, v: *Declarations::VariableDecl) -> bool {
        return self._cg->opts.written && !v->is_eval() && self.data_visibility(v) != ""
    }

    fn global_var(self, v: *Declarations::VariableDecl) -> string {
        var nm = self.leaf(v)
        // `T& x`: a reference to the storage the build fills
        // (raw_global); `const` qualifies the referee, `T const &x`
        if Speller::raw_global(v) {
            nm = "&" + nm
        }

        if Speller::read_only(v) && !Speller::const_type(v) {
            nm = "const " + nm
        }

        var s = if (v->is_thread) => ("thread_local ") else => ""
        if Speller::thread_constinit(v) {
            s = "constinit " + s
        }

        // `@align(N)`: on the `extern` declaration and the definition alike,
        // which C++ requires to agree.
        s = AttrFacts::decl_align_attr(v) + s
        // `@init_priority(N)`: an annotation the IR walk finds the global's
        // initializer by (PassBridge.hh kairo_init_order).
        s = AttrFacts::init_priority_attr(v) + s
        // The TLS model goes after the declarator, so it binds to the
        // variable whatever the type's shape (pointer, array), before an
        // `= init` either way.
        var attrs = self.tls_model(v) + self.data_visibility(v)
        // `@link_section`: the object is the storage a raw global builds
        // (Locals), so a reference to it carries none.
        if !Speller::raw_global(v) {
            attrs += AttrFacts::link_section_attr(v)
        }

        // a runtime array's object is its owner with an inline buffer
        var *ra? = runtime_array_of(v->type_)
        if ra != &null {
            return self.line_own_attr(v) + s + "::" + LowerTargets::rta_global() + "<" + self.type_specifier(
                unwrap!(ra)->element,
            ) + "> " + nm + attrs
        }

        return self.line_own_attr(v) + s + self.decl(v->type_, nm) + attrs
    }
}
