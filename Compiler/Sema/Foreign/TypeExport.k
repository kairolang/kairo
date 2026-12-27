/// --- The Kairo Project -------------------- Sema/Foreign/TypeExport.k --- ///
///
/// Kairo CANONICAL type -> clang::QualType, against ONE HeaderSet's
/// ASTContext. The inverse of TypeImport::_map.
///
///   \detail
///     Exists for ForeignInstantiate: to ask clang for `cont<i32>` it has to
///     spell `i32` as a clang type in the AST that owns `cont`. Null QualType
///     for anything it cannot express, and the caller reads null as "cannot
///     instantiate in phase A", never as an error of the user's.
///
///     What cannot be expressed, and why:
///       generic params, opaque, anything dependent   no concrete clang type
///                                (a parameter IS expressible while a stand-in
///                                specialization is being defined; see below;
///                                an opaque imported from a canonical,
///                                non-tag clang type in THIS context is that
///                                type: ForeignRegistry::opaque_qt; a
///                                typedef'd one is its canonical type).
///       a Kairo record nested in another type, with a base, with a pack or
///       value parameter, an ADT with a pack-expanded variant
///                                no stand-in shape for it yet.
///       a decl from ANOTHER set  its clang_decl points into a different
///                                ASTContext. v1 instantiates only through
///                                the set the primary came from, so a decl
///                                of any other set is refused, not re-found.
///
///   \par Kairo records
///     phase A's AST has never heard of a Kairo-authored record, so
///     `std::vector<S>` declares a STAND-IN for `S` there first (_standin):
///     a complete C++ struct with S's non-static fields in order, declared
///     under exactly the qualified name EmitIR gives S (`::stem::S`). The
///     name is what makes it safe. Every spelling a fill records (the
///     instance's own `::std::vector<::stem::S>`, a member typedef's path)
///     is printed from this AST, and phase B compiles it against the real
///     `S`; any other name would be a spelling that names nothing there.
///     The stand-in's USR is registered to S itself, so TypeImport reads
///     `S&` out of `reference` as the Kairo record, not as a foreign one.
///
///     A GENERIC Kairo record needs the same spelling to be a template-id:
///     `std::vector<G<i32>>` records `::stem::G<int>`. So the primary gets a
///     stand-in TEMPLATE (_standin_template), declared with its parameters,
///     never defined, and each instance an EXPLICIT SPECIALIZATION of it
///     (_standin_instance), defined with the pattern's fields under that
///     instance's arguments. The specialization's USR is registered to the
///     instance, the template's to the primary, so TypeImport reads
///     `G<int>&` back as the registry instance the user already has.
///
///     A stand-in carries layout, not behaviour: no methods, and implicit
///     special members, except that the record's own `@copy` / `@move`
///     constructors (deleted or not), the `op =` beside each and a default
///     constructor are declared as the emitted class declares them
///     (_mirror_transfers), so a trait clang reads off them
///     (`is_copy_constructible`, a defaulted copy that must be deleted) is the
///     real type's. A Kairo destructor is not mirrored. That is enough for
///     phase A, which declares members and never instantiates their bodies;
///     phase B sees the real type.
///
///     Enums too. A plain enum's stand-in is a scoped enum of its word
///     (_standin_enum). An ADT's is a struct (_shape): its tag word, then
///     every variant's payload fields in sequence, which keeps the real
///     record's traits (it copies exactly when every payload does) where a
///     union would delete its copy. `T?` is the Null lang item's
///     instance over T (_nullable), so `vector<*Node?>` is
///     `::std::vector<::builtin::Null<::stem::Node *>>`, and TypeImport
///     reads that specialization back as `T?`.
///
///   \par Threading
///     A nested instance (`cont<cont<i32>>`) is spelled by specializing the
///     inner one, which is a clang::Sema call: callers hold the set's
///     sema_lock() across to_clang, not just across the outer instantiation.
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
ffi "c++" import "clang/AST/ASTContext.h"
ffi "c++" import "clang/AST/Attr.h"
ffi "c++" import "clang/AST/Decl.h"
ffi "c++" import "clang/AST/DeclCXX.h"
ffi "c++" import "clang/AST/DeclTemplate.h"
ffi "c++" import "clang/AST/Expr.h"
ffi "c++" import "clang/AST/TemplateBase.h"
ffi "c++" import "clang/AST/TemplateName.h"
ffi "c++" import "clang/AST/Type.h"
ffi "c++" import "clang/Basic/SourceManager.h"
ffi "c++" import "clang/Sema/Sema.h"
ffi "c++" import "llvm/ADT/APInt.h"
ffi "c++" import "llvm/ADT/APSInt.h"
ffi "c++" import "llvm/ADT/SmallVector.h"
ffi "c++" import "Native/ClangCompat.hh" // template_parm_index
ffi "c++" import "vector"

import AST::ASTSupport::FrozenList
import AST::Context::InstantiationRegistry::InstantiationRegistry
import AST::DeclFacts::{
    decl_clang,
    decl_generic_params,
    decl_instantiated_from,
    decl_is_imported,
    decl_is_instance,
    decl_origin_set,
    decl_pattern,
    decl_type_owner,
}
import AST::EnumNiche::{
    adt_declared_tag_kind,
    enum_niche_kind,
}
import AST::LangItems::LowerTargets
import AST::Node::Base::{
    Decl,
    Type,
}
import AST::Node::CanonicalNodes::{
    BuiltinKind,
    BuiltinType,
    LaneVectorType,
    QUAL_CONST,
    QUAL_VOLATILE,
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
import AST::Node::Declarations::{
    AbiKind,
    ClassDecl,
    EnumDecl,
    FieldDecl,
    FnBodyKind,
    FunctionDecl,
    GenericParamDecl,
    StructDecl,
    TransferKind,
    UnionDecl,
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
import Codegen::CodegenContext::CodegenContext
import Codegen::Spell::Spell::{
    Speller,
    vis_pub,
}
import Preprocessor::PreprocessorSymbolTable::PreprocessorSymbolTable
import Sema::Foreign::ForeignRegistry::ForeignRegistry
import Sema::Foreign::TypeImport::TypeImport
import Sema::Resolve::NameLookup::NameLookup
import Support::NullAddr::is_null_addr

/// How _mirror_add declares a stand-in's special member.
const MIRROR_PROVIDED:  u8 = 0 ///< written with a body: user-provided, never trivial.
const MIRROR_DEFAULTED: u8 = 1 ///< `= default`.
const MIRROR_DELETED:   u8 = 2 ///< `= delete`.

pub class TypeExport {
    pub var cctx: unsafe *clang::ASTContext
    pub var sema: unsafe *clang::Sema ///< for nested specializations.
    pub var set:  unsafe *void ///< the HeaderSet cctx belongs to (FFILinkage::origin_set's type).

    // Stand-ins for Kairo records (see the file header). All three or none:
    // with any of them null a Kairo record is refused, as it always was.
    pub var reg:       *ForeignRegistry?         = null ///< stand-in USR -> the Kairo decl.
    pub var psym:      *PreprocessorSymbolTable? = null ///< Speller's module segments.
    pub var instances: *InstantiationRegistry?   = null ///< Speller's CodegenContext wants it.
    /// The TU a Kairo instance this export names first is homed in
    /// (InstanceEntry::home_fid: EmitPlan writes its explicit instantiation
    /// there). The demanding TU, which the fill knows; -1 falls back to the
    /// primary's own TU, right only when the primary is the user's.
    pub var home_fid: i64 = -1
    /// Some type this exporter spelled was a Kairo record's stand-in. A
    /// stand-in has the record's layout and none of its behaviour, so a
    /// question clang answers about it: a concept probing `b.len()`, a
    /// trait probing a member, can come out false for the real type.
    pub var used_standin: bool = false
    /// A plain imported record that only ANOTHER set's AST can spell may be
    /// spelled as a layout-only blob (_opaque_like) instead of failing. Only
    /// a caller that asks a question about the TEMPLATE, not the argument,
    /// sets it: deduce_call's SFINAE verdict on `make_shared<clang::X>()`
    /// from <memory>'s set, which never saw X. A fill must keep failing so it
    /// retries in the demanding TU's set (a blob there would name the wrong
    /// instance). `used_opaque` reports it was taken; it implies used_standin.
    pub var allow_opaque_args: bool = false
    pub var used_opaque:       bool = false

    /// The substitution in force while a stand-in specialization is being
    /// defined: the primary whose parameters are being read, and what they
    /// read as. Null outside _standin_instance, where a parameter has no
    /// clang type at all. Saved and restored around a nested one.
    priv var _sub_owner: *Decl?                                        = null
    priv var _sub_args:  unsafe *llvm::SmallVector<clang::QualType, 8> = &null
    /// Parallel to _sub_args: the canonical value argument at each value
    /// parameter's index, null at a type parameter's. A fixed array whose
    /// extent is such a parameter (FixedArrayType::extent_param) reads it here.
    priv var _sub_vals: unsafe *[*Type?] = &null

    pub fn TypeExport(self,
                      cctx: unsafe *clang::ASTContext,
                      sema: unsafe *clang::Sema,
                      set:  unsafe *void) {
        self.cctx = cctx
        self.sema = sema
        self.set  = set
    }

    /// The clang type for canonical `t`, or a null QualType.
    fn to_clang(self, t: *Type?) -> clang::QualType {
        if t == &null {
            return clang::QualType()
        }

        // A parameter is a type only under a substitution, and only the
        // primary's own: any other template's parameter, or a pack, is
        // still nothing here.
        if isa<GenericParamType>(t) {
            var *g = cast<GenericParamType>(t)
            if self._sub_owner == &null || g->is_pack {
                return clang::QualType()
            }

            if NameLookup::representative(g->owner) != self._sub_owner {
                return clang::QualType()
            }

            if (g->param_index as usize) >= self._sub_args->size() {
                return clang::QualType()
            }

            return (*self._sub_args)[g->param_index as usize]
        }

        // Under a substitution a dependent composite still walks: its
        // parameters resolve through the arm above, or fail there.
        if self._sub_owner == &null && (t->is_dependent() || t->is_instantiation_dependent()) {
            return clang::QualType()
        }

        // The class an atomic is to C++ is this build's own: no header names it.
        if canon_has_atomic(t) {
            return clang::QualType()
        }

        if isa<QualifiedType>(t) {
            var *q = cast<QualifiedType>(t)
            var r  = self.to_clang(q->inner)
            if r.isNull() {
                return r
            }

            if (q->quals & QUAL_CONST) != 0 {
                r = r.withConst()
            }

            if (q->quals & QUAL_VOLATILE) != 0 {
                r = r.withVolatile()
            }

            return r
        }

        if isa<BuiltinType>(t) {
            return self._builtin(cast<BuiltinType>(t))
        }

        // A lane vector is the GNU vector of its shape (`vector<__m128i>`); a
        // mask is a backend record no header names.
        if isa<LaneVectorType>(t) {
            var *lv = cast<LaneVectorType>(t)
            var e = if (lv->is_mask) => (clang::QualType()) else => self._builtin_of(lv->lane)
            if e.isNull() {
                return e
            }

            return self.cctx->getVectorType(
                e,
                lv->lanes,
                clang::VectorKind::Generic,
            )
        }

        if isa<PointerType>(t) {
            var p = self.to_clang(cast<PointerType>(t)->pointee)
            if p.isNull() {
                return p
            }

            return self.cctx->getPointerType(p)
        }

        if isa<CXXLValueRefType>(t) {
            var *lr = cast<CXXLValueRefType>(t)
            var r   = self.to_clang(lr->referee)
            if r.isNull() {
                return r
            }

            return self.cctx->getLValueReferenceType(r)
        }

        if isa<CXXRValueRefType>(t) {
            var r = self.to_clang(cast<CXXRValueRefType>(t)->referee)
            if r.isNull() {
                return r
            }

            return self.cctx->getRValueReferenceType(r)
        }

        if isa<FixedArrayType>(t) {
            var *at = cast<FixedArrayType>(t)
            var el  = self.to_clang(at->element)
            if el.isNull() {
                return el
            }

            // The store keeps a canonical array's extent in size_bits (it has
            // no size_expr); 0 is how TypeImport spells `T[]`.
            var extent = (at->size_bits as u64)
            if at->extent_param != &null {
                var *ep? = dyn_cast_if_present<GenericParamType>(
                    at->extent_param,
                )

                if ep == &null || self._sub_owner == &null || self._sub_vals == &null {
                    return clang::QualType()
                }

                if NameLookup::representative(ep->owner) != self._sub_owner {
                    return clang::QualType()
                }

                var ix = (ep->param_index as usize)
                if ix >= self._sub_vals->size() {
                    return clang::QualType()
                }

                var *ev? = dyn_cast_if_present<TypeExpr>((*self._sub_vals)[ix])
                if ev == &null || !ev->is_exact() || ev->vneg {
                    return clang::QualType()
                }

                extent = ev->vmag
            }

            if at->is_incomplete || extent == 0 {
                return self.cctx->getIncompleteArrayType(
                    el,
                    clang::ArraySizeModifier::Normal,
                    0,
                )
            }

            return self.cctx->getConstantArrayType(
                el,
                llvm::APInt(64, extent),
                &null,
                clang::ArraySizeModifier::Normal,
                0,
            )
        }

        // Kairo `fn(...)` IS the pointer (TypeImport::_map folds `R(*)(A)`
        // into it), so the way back out wraps the function type in one.
        if isa<FunctionPointerType>(t) {
            var *ft = cast<FunctionPointerType>(t)
            var ret = self.cctx->VoidTy
            var rq  = clang::QualType::getFromOpaquePtr((ret).getAsOpaquePtr())
            if ft->return_type != &null {
                rq = self.to_clang(ft->return_type)
                if rq.isNull() {
                    return rq
                }
            }

            if ft->is_unprototyped {
                return self.cctx->getPointerType(
                    self.cctx->getFunctionNoProtoType(rq),
                )
            }

            var ps: llvm::SmallVector<clang::QualType, 8>
            for var i: usize = 0; i < ft->params.size(); ++i {
                var q = self.to_clang(*ft->params.get(i))
                if q.isNull() {
                    return q
                }

                ps.push_back(q)
            }

            var epi = clang::FunctionProtoType::ExtProtoInfo()
            if ft->is_noexcept {
                epi.ExceptionSpec.Type = clang::EST_BasicNoexcept
            }

            var fn_ = self.cctx->getFunctionType(
                rq,
                llvm::ArrayRef<clang::QualType>(ps),
                epi,
            )

            return self.cctx->getPointerType(fn_)
        }

        if isa<RecordType>(t) {
            return self._record(cast<RecordType>(t))
        }

        if isa<NullableType>(t) {
            return self._nullable(cast<NullableType>(t))
        }

        // OpaqueFFIType has no shape: only the clang type TypeImport made it
        // from, in this context, spells it back (`vector<__m128i>`);
        // another set's opaque stays null, so a fill retries in the
        // demanding TU's set. A tuple never gets here: TypeResolve
        // canonicalizes it to its TupleN record, which the record arm takes.
        if isa<OpaqueFFIType>(t) && self.reg != &null {
            var unsafe *oq = self.reg->opaque_qt(
                unsafe (t as unsafe *void),
                unsafe (self.cctx as unsafe *void),
            )

            if oq != &null {
                return clang::QualType::getFromOpaquePtr(oq)
            }
        }

        return clang::QualType()
    }

    /// `ct<args...>` as a canonical clang type, or null. Declares the
    /// specialization (CheckTemplateIdType) but does NOT complete it: a
    /// nested argument only has to be nameable. PRE: sema_lock() held.
    fn template_id(self,
                   ct:         unsafe *clang::ClassTemplateDecl,
                   const args: llvm::SmallVector<clang::TemplateArgument, 8>) -> clang::QualType {
        if ct == &null || self.sema == &null {
            return clang::QualType()
        }

        var loc = ct->getLocation() // any valid loc; the pattern's is honest.
        var ali = clang::TemplateArgumentListInfo(loc, loc)
        for var i: usize = 0; i < args.size(); ++i {
            if !self.add_arg_loc(&ali, args[i], loc) {
                return clang::QualType()
            }
        }

        var *diags = &self.sema->getDiagnostics()
        var before = diags->getNumErrors()
        // clang 22.1.8 signature: the elaborated-type refactor put the keyword
        // FIRST, and added (Scope*, ForNestedNameSpecifier) at the end.
        var tn = clang::TemplateName(unsafe (ct as unsafe *clang::TemplateDecl))
        var ty = self.sema->CheckTemplateIdType(
            clang::ElaboratedTypeKeyword::None,
            tn,
            loc,
            &ali,
            &null,
            false,
        )

        if ty.isNull() || diags->getNumErrors() > before {
            return clang::QualType()
        }

        return ty.getCanonicalType()
    }

    /// Append `a` to `ali` as a written argument would be. False when a
    /// value argument has no expression. PRE: sema_lock() held.
    fn add_arg_loc(self,
                   @inout ali: clang::TemplateArgumentListInfo,
                   a:          clang::TemplateArgument,
                   loc:        clang::SourceLocation) -> bool {
        if a.getKind() == clang::TemplateArgument::Type {
            var qt = a.getAsType()
            ali.addArgument(
                clang::TemplateArgumentLoc(
                    a,
                    self.cctx->getTrivialTypeSourceInfo(qt, loc),
                ),
            )

            return true
        }

        // A value goes in as the expression clang itself would rebuild
        // from it, so the template-id is checked exactly as a written
        // `ct<..., 4>` is, and a diagnostic about it has a source
        // expression to print instead of a null one.
        var er = self.sema->BuildExpressionFromNonTypeTemplateArgument(a, loc)
        if er.isInvalid() || er.get() == &null {
            return false
        }

        var unsafe *e = er.get()
        ali.addArgument(
            clang::TemplateArgumentLoc(clang::TemplateArgument(e, false), e),
        )

        return true
    }

    /// Argument `i` of a template-id of `ct`, for canonical `t`, or a
    /// null TemplateArgument. A type goes through to_clang. A value argument
    /// (`4` of `array<i32, 4>`) is an exact integer with no C++ type of its
    /// own: the registry keys on the number alone (TypeImport::_args), so
    /// it takes the type of the parameter it binds: `size_t` for array's
    /// extent, `bool` for SmallVectorTemplateBase's flag, an enum for an
    /// enum parameter. `prior` is the arguments before it, for a parameter
    /// typed by an earlier one (`integral_constant<T, T v>`).
    fn to_clang_arg(self,
                    ct:           unsafe *clang::ClassTemplateDecl,
                    i:            usize,
                    t:            *Type,
                    @inout prior: llvm::SmallVector<clang::TemplateArgument, 8>) -> clang::TemplateArgument {
        if ct == &null {
            return clang::TemplateArgument()
        }

        return self.to_clang_arg_of(ct->getTemplateParameters(), i, t, prior)
    }

    /// to_clang_arg against any template's parameter list: a function
    /// template's explicit arguments (`make_unique<i32>`) are spelled the
    /// same way a class template-id's are.
    fn to_clang_arg_of(self,
                       tpl:         unsafe *clang::TemplateParameterList,
                       i:           usize,
                       t:           *Type?,
                       const prior: llvm::SmallVector<clang::TemplateArgument, 8>) -> clang::TemplateArgument {
        if t == &null {
            return clang::TemplateArgument()
        }

        if !isa<TypeExpr>(t) {
            var q = self.to_clang(t)
            if q.isNull() {
                return clang::TemplateArgument()
            }

            // A written `fn(A) -> R` as a template argument names the C++
            // FUNCTION type `R(A)` (`function_ref<bool(X)>`), not `R(*)(A)`:
            // a partial specialization over `Ret(Params...)` never matches the
            // pointer, so the instance stayed unfilled and its constructors
            // were invisible (SC038E). A raw `unsafe fn` is the pointer.
            var *ct_? = canon_unqual(t)
            if ct_ != &null && isa<FunctionPointerType>(ct_) {
                var *fpt = cast<FunctionPointerType>(ct_)
                if !fpt->is_raw && !fpt->is_unprototyped && q->isPointerType() {
                    return clang::TemplateArgument(q->getPointeeType())
                }
            }

            return clang::TemplateArgument(q)
        }

        var *te = cast<TypeExpr>(t)
        // `true`, `'a'`: the integer, at the parameter's own type below.
        var *lit? = te->scalar()
        if lit != &null {
            te = unwrap!(lit)
        }

        // A computed value (`N + 1` over a parameter) is dependent: there is
        // no concrete clang argument for it, as for a dependent type.
        if !te->is_exact() {
            return clang::TemplateArgument()
        }

        var pt = self._value_param_type(tpl, i, prior)
        if pt.isNull() {
            return clang::TemplateArgument()
        }

        var bits = (self.cctx->getIntWidth(pt))
        var uns  = !pt->isSignedIntegerOrEnumerationType()
        // Out of the parameter's range is refused, not truncated: APInt
        // asserts on a magnitude wider than its width, and a wrapped value
        // would name a different specialization than the one written.
        if bits == 0 || bits > 64 {
            return clang::TemplateArgument()
        }

        if te->vneg && uns {
            return clang::TemplateArgument()
        }

        var limit_bits = if (!uns) => (bits - 1) else => bits
        if limit_bits < 64 {
            var lim = (1 as u64) << (limit_bits as u64)
            // A signed minimum (`-128` of i8) is the one magnitude equal to
            // the limit that still fits.
            if te->vneg {
                if te->vmag > lim {
                    return clang::TemplateArgument()
                }
            } else if te->vmag >= lim {
                return clang::TemplateArgument()
            }
        }

        var v = llvm::APSInt(llvm::APInt(bits, te->vmag, false, true), uns)
        if te->vneg {
            v.negate()
        }

        return clang::TemplateArgument(*self.cctx, v, pt)
    }

    /// The (canonical, integral or enum) type of `tpl`'s `i-th` parameter
    /// when it is a non-type one, or null. Past the end, the trailing pack's.
    priv fn _value_param_type(self,
                              tpl:         unsafe *clang::TemplateParameterList,
                              i:           usize,
                              const prior: llvm::SmallVector<clang::TemplateArgument, 8>) -> clang::QualType {
        if tpl == &null {
            return clang::QualType()
        }

        var n = (tpl->size() as usize)
        if n == 0 {
            return clang::QualType()
        }

        var k = i
        if k >= n {
            k = n - 1
            if !tpl->getParam(k as u32)->isParameterPack() {
                return clang::QualType()
            }
        }

        var unsafe *nt = llvm::dyn_cast<clang::NonTypeTemplateParmDecl>(
            tpl->getParam(k as u32),
        )

        if nt == &null {
            return clang::QualType()
        }

        var pt = nt->getType().getCanonicalType()
        if pt->isDependentType() {
            // `template <class T, T v>`: the type is an earlier argument.
            var unsafe *tp = llvm::dyn_cast<clang::TemplateTypeParmType>(
                pt.getTypePtr(),
            )

            if tp == &null || tp->getDepth() != 0 {
                return clang::QualType()
            }

            var j = (tp->getIndex() as usize)
            if j >= prior.size() || prior[j].getKind() != clang::TemplateArgument::Type {
                return clang::QualType()
            }

            pt = prior[j].getAsType().getCanonicalType()
        }

        if !pt->isIntegralOrEnumerationType() {
            return clang::QualType()
        }

        return pt
    }

    /// The ClassTemplateDecl behind a Kairo primary, or null. DeclImport
    /// stamps the decl it WALKED, which for a primary is the ClassTemplateDecl,
    /// unless the first sighting was the templated record itself.
    static fn class_template_of(cd: unsafe *clang::Decl) -> unsafe *clang::ClassTemplateDecl {
        if cd == &null {
            return &null
        }

        var unsafe *ct = llvm::dyn_cast<clang::ClassTemplateDecl>(cd)
        if ct != &null {
            return ct
        }

        // A partial specialization M2-style repointing never happens for a
        // clang instance, but a pattern's stamp can still be one.
        var unsafe *ps = llvm::dyn_cast<clang::ClassTemplatePartialSpecializationDecl>(
            cd,
        )

        if ps != &null {
            return ps->getSpecializedTemplate()
        }

        var unsafe *rd = llvm::dyn_cast<clang::CXXRecordDecl>(cd)
        if rd != &null {
            return rd->getDescribedClassTemplate()
        }

        return &null
    }

    // records

    priv fn _record(self, rt: *RecordType) -> clang::QualType {
        var *d? = rt->decl
        if d == &null {
            return clang::QualType()
        }

        // Anything with a live clang decl in THIS set: a plain imported
        // record or enum, an explicit specialization, or an instance a fill
        // already stamped with its ClassTemplateSpecializationDecl.
        var unsafe *cd = decl_clang(d)
        if cd != &null && decl_origin_set(d) == self.set {
            var unsafe *tag = llvm::dyn_cast<clang::TagDecl>(
                unsafe (cd as unsafe *clang::Decl),
            )

            if tag != &null {
                return clang::QualType::getFromOpaquePtr(
                    (self.cctx->getCanonicalTagType(tag)).getAsOpaquePtr(),
                )
            }
        }

        // An imported plain record or enum whose decl is ANOTHER set's: the
        // first set to import `clang::QualType` is not the set of the TU
        // naming `SmallVector<QualType, 8>`, and an argument with no spelling
        // here left the whole instance unfilled (`v.size()` was R025E).
        // The same entity is re-found in this set's AST by its qualified
        // path; an instance or a Kairo-authored record is handled below.
        if cd != &null && decl_is_imported(d) && !decl_is_instance(d) {
            var unsafe *rf = self._refind(unsafe (cd as unsafe *clang::Decl))
            var unsafe *rtag = llvm::dyn_cast_or_null<clang::TagDecl>(
                unsafe (rf as unsafe *clang::Decl),
            )

            if rtag != &null {
                return clang::QualType::getFromOpaquePtr(
                    (self.cctx->getCanonicalTagType(rtag)).getAsOpaquePtr(),
                )
            }

            if self.allow_opaque_args {
                var ob = self._opaque_like(rt)
                // Forward-declared in its own set, or a layout the sized blob
                // refuses: the template's SFINAE never reads the argument's
                // layout, so a byte stands for it.
                if ob.isNull() {
                    ob = self._opaque_blank()
                }

                if !ob.isNull() {
                    self.used_standin = true
                    self.used_opaque  = true
                    return ob
                }
            }
        }

        // A Kairo-authored record: a stand-in under its emitted name. With
        // arguments it is the primary named from inside its own pattern
        // (`next: *G<T>` while G<int> is being defined): the specialization.
        if !decl_is_imported(d) && !decl_is_instance(d) {
            var sq = clang::QualType()
            if rt->args.size() == 0 {
                sq = self._standin(d, rt)
            } else {
                var own = TypeExport::_vec_of(rt->args)
                sq = self._standin_instance(d, own)
            }

            // A stand-in refused here (its C++ base is not spellable in this
            // set): a caller asking only about the template takes a blob, so
            // a removal over it stays soft.
            if sq.isNull() && self.allow_opaque_args {
                sq = self._opaque_blank()
                if !sq.isNull() {
                    self.used_standin = true
                    self.used_opaque  = true
                }
            }

            return sq
        }

        var *prim? = decl_instantiated_from(d)
        if prim == &null || !decl_is_instance(d) {
            return clang::QualType()
        }

        // An instance of a KAIRO generic: an explicit specialization of the
        // primary's stand-in template.
        if !decl_is_imported(NameLookup::representative(prim)) {
            var iargs = TypeExport::_vec_of(rt->args)
            return self._standin_instance(prim, iargs)
        }

        // An unfilled instance of an imported template: spell the template-id
        // from its args. Recursing here is what makes `cont<cont<i32>>` work.
        var unsafe *pcd = unsafe (decl_clang(prim) as unsafe *clang::Decl)
        if decl_origin_set(prim) != self.set {
            var unsafe *rf = self._refind(pcd)
            pcd = unsafe (rf as unsafe *clang::Decl)
        }

        if pcd == &null {
            return clang::QualType()
        }

        var unsafe *ct = TypeExport::class_template_of(pcd)
        if ct == &null {
            return clang::QualType()
        }

        var qs: llvm::SmallVector<clang::TemplateArgument, 8>
        for var i: usize = 0; i < rt->args.size(); ++i {
            var a = self.to_clang_arg(ct, i, *rt->args.get(i), &qs)
            if a.isNull() {
                return clang::QualType()
            }

            qs.push_back(a)
        }

        return self.template_id(ct, qs)
    }

    /// A complete one-byte struct standing for a type whose layout is
    /// unknown or unspellable here. Only for a caller whose question is about
    /// the template, never the argument (allow_opaque_args).
    priv fn _opaque_blank(self) -> clang::QualType {
        var elem = self.cctx->getIntTypeForBitwidth(8, 0)
        if elem.isNull() {
            return clang::QualType()
        }

        var        leaf = LowerTargets::opaque_blank()
        var unsafe *tu  = unsafe (self.cctx->getTranslationUnitDecl() as unsafe *clang::DeclContext)
        var unsafe *lii = self._ident(leaf)
        var        res  = tu->lookup(clang::DeclarationName(lii))
        if !res.empty() {
            var unsafe *prev = llvm::dyn_cast<clang::CXXRecordDecl>(res.front())
            if prev == &null {
                return clang::QualType()
            }

            return clang::QualType::getFromOpaquePtr(
                (self.cctx->getCanonicalTagType(prev)).getAsOpaquePtr(),
            )
        }

        var loc = clang::SourceLocation()
        var unsafe *rd = clang::CXXRecordDecl::Create(
            *self.cctx,
            clang::TagTypeKind::Struct,
            tu,
            loc,
            loc,
            lii,
            &null,
        )

        rd->setImplicit(true)
        tu->addDecl(rd)
        rd->startDefinition()
        var arr = self.cctx->getConstantArrayType(
            elem,
            llvm::APInt(64, 1),
            &null,
            clang::ArraySizeModifier::Normal,
            0,
        )

        self._add_field(rd, arr, 0, "")
        rd->completeDefinition()
        return clang::QualType::getFromOpaquePtr(
            (self.cctx->getCanonicalTagType(rd)).getAsOpaquePtr(),
        )
    }

    /// An opaque struct with `t`'s size and alignment, for an imported
    /// record type that only another set's AST can spell; null otherwise.
    priv fn _opaque_like(self, t: *Type) -> clang::QualType {
        var *c? = canon_unqual(t)
        if c == &null || !isa<RecordType>(c) {
            return clang::QualType()
        }

        var *d? = cast<RecordType>(c)->decl
        if d == &null {
            return clang::QualType()
        }

        var unsafe *tag = llvm::dyn_cast_or_null<clang::TagDecl>(
            unsafe (decl_clang(d) as unsafe *clang::Decl),
        )

        if tag == &null || !tag->isCompleteDefinition() {
            return clang::QualType()
        }

        var unsafe *octx = unsafe &tag->getASTContext()
        if octx == self.cctx {
            return clang::QualType()
        }

        var oty = clang::QualType::getFromOpaquePtr(
            (octx->getCanonicalTagType(tag)).getAsOpaquePtr(),
        )

        var size  = (octx->getTypeSizeInChars(oty).getQuantity() as u64)
        var align = (octx->getTypeAlignInChars(oty).getQuantity() as u64)
        if align == 0 || align > 16 || size % align != 0 {
            return clang::QualType()
        }

        var elem = self.cctx->getIntTypeForBitwidth((align * 8) as u32, 0)
        if elem.isNull() {
            return clang::QualType()
        }

        var        leaf = LowerTargets::opaque_record(size, align)
        var unsafe *tu  = unsafe (self.cctx->getTranslationUnitDecl() as unsafe *clang::DeclContext)
        var unsafe *lii = self._ident(leaf)
        var        res  = tu->lookup(clang::DeclarationName(lii))
        if !res.empty() {
            var unsafe *prev = llvm::dyn_cast<clang::CXXRecordDecl>(res.front())
            if prev == &null {
                return clang::QualType()
            }

            return clang::QualType::getFromOpaquePtr(
                (self.cctx->getCanonicalTagType(prev)).getAsOpaquePtr(),
            )
        }

        var loc = clang::SourceLocation()
        var unsafe *rd = clang::CXXRecordDecl::Create(
            *self.cctx,
            clang::TagTypeKind::Struct,
            tu,
            loc,
            loc,
            lii,
            &null,
        )

        rd->setImplicit(true)
        tu->addDecl(rd)
        rd->startDefinition()
        if size > 0 {
            var arr = self.cctx->getConstantArrayType(
                elem,
                llvm::APInt(64, size / align),
                &null,
                clang::ArraySizeModifier::Normal,
                0,
            )

            self._add_field(rd, arr, 0, "")
        }

        rd->completeDefinition()
        return clang::QualType::getFromOpaquePtr(
            (self.cctx->getCanonicalTagType(rd)).getAsOpaquePtr(),
        )
    }

    /// `ct`, a class template of ANOTHER set's AST, re-found in this one;
    /// null when this set never declared it. ForeignInstantiate's fallback
    /// set for an instance the primary's set cannot spell.
    fn refind_template(self,
                       ct: unsafe *clang::ClassTemplateDecl) -> unsafe *clang::ClassTemplateDecl {
        if ct == &null {
            return &null
        }

        var unsafe *d    = unsafe (ct as unsafe *clang::Decl)
        var unsafe *octx = unsafe &d->getASTContext()
        if octx == self.cctx {
            return ct
        }

        var unsafe *rf = self._refind(d)
        return TypeExport::class_template_of(unsafe (rf as unsafe *clang::Decl))
    }

    /// `ftd`, a function template of ANOTHER set's AST, re-found in this
    /// one; null when this set never declared it. An overload set shares the
    /// qualified path (`std::move(T&&)` beside the algorithm `std::move(It,
    /// It, Out)`), so the one whose declaration sits at the same header
    /// position is the match: both sets parsed the one header file.
    /// deduce_call's fallback set for a call the primary's set cannot spell.
    fn refind_function_template(self,
                                ftd: unsafe *clang::FunctionTemplateDecl) -> unsafe *clang::FunctionTemplateDecl {
        if ftd == &null {
            return &null
        }

        var unsafe *d    = unsafe (ftd as unsafe *clang::Decl)
        var unsafe *octx = unsafe &d->getASTContext()
        if octx == self.cctx {
            return ftd
        }

        var unsafe *nd = unsafe (ftd as unsafe *clang::NamedDecl)
        if nd->getIdentifier() == &null {
            return &null
        }

        var unsafe *first = self._refind(d)
        if first == &null {
            return &null
        }

        var *osm = &octx->getSourceManager()
        var opl  = osm->getPresumedLoc(d->getLocation(), true)
        if opl.isInvalid() {
            return &null
        }

        var ofile = string(
            unsafe ((opl.getFilename() as unsafe *const u8) as *const u8),
        )

        var        *nsm = &self.cctx->getSourceManager()
        var unsafe *dc  = first->getDeclContext()
        // The name through THIS set's identifier table: a DeclarationName
        // of the other AST never matches here.
        var nsr: llvm::StringRef = nd->getName()
        var res = dc->lookup(
            clang::DeclarationName(
                self._ident(
                    string(
                        unsafe ((nsr.data() as unsafe *const u8) as *const u8),
                        nsr.size(),
                    ),
                ),
            ),
        )

        for r in res {
            var unsafe *cand = llvm::dyn_cast<clang::FunctionTemplateDecl>(r)
            if cand == &null {
                continue
            }

            var npl = nsm->getPresumedLoc(r->getLocation(), true)
            if npl.isInvalid() {
                continue
            }

            if npl.getLine() != opl.getLine() || npl.getColumn() != opl.getColumn() {
                continue
            }

            if string(
                unsafe ((npl.getFilename() as unsafe *const u8) as *const u8),
            ) == ofile {
                return cand
            }
        }

        return &null
    }

    /// `d`, a clang decl of ANOTHER set's AST, re-found in this set's AST by
    /// its qualified path: namespaces (inline ones included, as written in
    /// its parents), then its name, of the same decl kind, or null.
    priv fn _refind(self, d: unsafe *clang::Decl) -> unsafe *clang::NamedDecl {
        var unsafe *nd = llvm::dyn_cast_or_null<clang::NamedDecl>(d)
        if nd == &null {
            return &null
        }

        if nd->getIdentifier() == &null {
            return &null
        }

        var        names: [string]
        var unsafe *dc             = nd->getDeclContext()
        while dc != &null && !dc->isTranslationUnit() {
            var unsafe *ns = llvm::dyn_cast<clang::NamespaceDecl>(dc)
            if ns == &null {
                if dc->isTransparentContext() {
                    dc = dc->getParent()
                    continue
                }

                // A member of a plain class (`RedeclarableTemplateDecl::
                // SpecIterator`): re-found through the class's own table. A
                // class that is itself an instance has no path another AST
                // shares, and a dependent one is not a place at all.
                var unsafe *orec = llvm::dyn_cast<clang::CXXRecordDecl>(dc)
                if orec == &null || llvm::isa<clang::ClassTemplateSpecializationDecl>(orec) {
                    return &null
                }

                if orec->getIdentifier() == &null || orec->isDependentContext() {
                    return &null
                }

                var rsr: llvm::StringRef = orec->getName()
                names.push(
                    string(
                        unsafe ((rsr.data() as unsafe *const u8) as *const u8),
                        rsr.size(),
                    ),
                )

                dc = dc->getParent()
                continue
            }

            if ns->isAnonymousNamespace() {
                return &null
            }

            var sr: llvm::StringRef = ns->getName()
            names.push(
                string(
                    unsafe ((sr.data() as unsafe *const u8) as *const u8),
                    sr.size(),
                ),
            )

            dc = dc->getParent()
        }

        var unsafe *cur = unsafe (self.cctx->getTranslationUnitDecl() as unsafe *clang::DeclContext)
        for var i: usize = names.size(); i > 0; --i {
            var res = cur->lookup(
                clang::DeclarationName(self._ident(names[i - 1])),
            )

            var next: unsafe *clang::DeclContext = &null
            for r in res {
                var unsafe *rns = llvm::dyn_cast<clang::NamespaceDecl>(r)
                if rns != &null {
                    next = unsafe (rns as unsafe *clang::DeclContext)
                    break
                }

                // A class on the path: its definition's table is the one that
                // holds the members (a forward declaration holds none).
                var unsafe *rrec = llvm::dyn_cast<clang::CXXRecordDecl>(r)
                if rrec != &null {
                    var unsafe *rdef = rrec->getDefinition()
                    if rdef != &null {
                        next = unsafe (rdef as unsafe *clang::DeclContext)
                        break
                    }
                }
            }

            if next == &null {
                return &null
            }

            cur = next
        }

        var nsr: llvm::StringRef = nd->getName()
        var res = cur->lookup(
            clang::DeclarationName(
                self._ident(
                    string(
                        unsafe ((nsr.data() as unsafe *const u8) as *const u8),
                        nsr.size(),
                    ),
                ),
            ),
        )

        for r in res {
            if r->getKind() == d->getKind() {
                return r
            }
        }

        return &null
    }

    /// # stand-ins

    /// True when the three stand-in collaborators are wired.
    priv fn _can_standin(self) -> bool {
        return self.reg != &null && self.psym != null && self.instances != &null
    }

    priv static fn _vec_of(l: FrozenList<*Type>) -> [*Type] {
        var v: [*Type]
        for var i: usize = 0; i < l.size(); ++i {
            v.push(*l.get(i))
        }

        return v
    }

    /// `T?`: the Null lang item's instance over T, which is what
    /// NullableTypeLowering makes it and what EmitIR spells
    /// (`::builtin::Null<T>`), so its stand-in is that generic ADT's
    /// specialization like any other. Through the lang item, never the
    /// lowered slot: a fill runs during typing, long before that pass.
    priv fn _nullable(self, n: *NullableType) -> clang::QualType {
        if self.reg == &null || is_null_addr(n->inner) {
            return clang::QualType()
        }

        var *nd? = self.reg->nullable_lang()
        if nd == &null {
            return clang::QualType()
        }

        var args: [*Type]
        args.push(n->inner)
        return self._standin_instance(nd, args)
    }

    /// What a stand-in for `d` holds, or false for a shape with none (an
    /// interface, a class with a base, a plain enum (which is an enum,
    /// _standin_enum), or an ADT with a pack-expanded variant, which has
    /// no fixed field list). `out` gets the field types in order (a null
    /// entry fails _define), `tag` a leading tag field's type or stays null.
    /// `decls`, when given, gets each entry's FieldDecl beside it (null for
    /// an ADT payload, which has none), for _define's field names.
    ///
    /// An ADT mirrors its declaration, not EnumLayoutLowering's record: a
    /// fill runs during typing and that pass has not built the record yet
    /// (and a generic ADT's real shape is per instance, picked by C++). So
    /// the stand-in is its tag word followed by every variant's payload
    /// fields in sequence. Overlapping them in a union would match the size
    /// but not the traits (a union with a non-trivial member deletes its
    /// own copy, while the real record copies exactly when every payload
    /// does), and phase A's member declarations ask traits
    /// (`is_copy_constructible`, a defaulted `pair` copy), never sizeof.
    priv fn _shape(self,
                   d:          *Decl?,
                   tk:         *clang::TagTypeKind,
                   tag:        *clang::QualType,
                   @inout out: [*Type?],
                   bases:      *[*Type]? = &null,
                   decls:      *[*FieldDecl?]? = &null) -> bool {
        *tk = clang::TagTypeKind::Struct
        var fields: unsafe *FrozenList<*FieldDecl> = &null
        if isa_and_present<StructDecl>(d) {
            fields = unsafe &cast<StructDecl>(unwrap!(d))->fields
        }

        if isa_and_present<UnionDecl>(d) {
            *tk = clang::TagTypeKind::Union
            fields = unsafe &cast<UnionDecl>(unwrap!(d))->fields
        }

        if isa_and_present<ClassDecl>(d) {
            // Bases are mirrored as C++ bases by a caller that asks for them
            // (`bases`, _standin_of); one that does not still refuses. A
            // virtual base's subobject placement is not modelled.
            var *dl = &cast<ClassDecl>(unwrap!(d))->derives_list
            if dl->size() > 0 {
                if bases == &null {
                    return false
                }

                for var i: usize = 0; i < dl->size(); ++i {
                    var *e = dl->get(i)
                    if is_null_addr(e)
                        || is_null_addr(e->base)
                        || e->base->canonical == &null
                        || e->is_virtual {
                        return false
                    }

                    bases->push(unwrap!(e->base->canonical))
                }
            }

            fields = unsafe &cast<ClassDecl>(unwrap!(d))->fields
        }

        if isa_and_present<EnumDecl>(d) {
            var *en = cast<EnumDecl>(unwrap!(d))
            if !en->is_adt {
                return false
            }

            *tag = self._int_type(adt_declared_tag_kind(en))
            for var i: usize = 0; i < en->variants.size(); ++i {
                var *v = en->variants[i]
                if is_null_addr(v) || v->is_pack_expansion {
                    return false
                }

                for var j: usize = 0; j < v->payload.size(); ++j {
                    out.push(TypeExport::_canon_of(v->payload[j]))
                    if decls != &null {
                        decls->push(null)
                    }
                }
            }

            return true
        }

        if fields == &null {
            return false
        }

        for var i: usize = 0; i < fields->size(); ++i {
            var *fd = (*fields)[i]
            if is_null_addr(fd) || fd->is_static() {
                continue
            }

            out.push(TypeExport::_canon_of(fd))
            if decls != &null {
                decls->push(fd)
            }
        }

        return true
    }

    priv static fn _canon_of(fd: *FieldDecl?) -> *Type? {
        if fd == &null || fd->type_ == &null {
            return &null
        }

        return unwrap!(fd->type_)->canonical
    }

    /// The clang integer for builtin integer kind `k`. The one Kairo integer
    /// to clang mapping: _builtin, enum tags and niche words all come here.
    /// usize / isize by _size_type, the rest by (width, sign) through the
    /// target, exactly as TypeImport took them in.
    priv fn _int_type(self, k: BuiltinKind) -> clang::QualType {
        if k == BuiltinKind::USize || k == BuiltinKind::ISize {
            return self._size_type(k)
        }

        var bits     = builtin_info(k)->bits
        var sgn: u32 = if (builtin_info(k)->is_signed()) => (1) else => 0
        // past 128 there's no fundamental type to find; i256/u512 are
        // _BitInt, exactly as BuiltinTable spells them
        if bits > 128 {
            return self.cctx->getBitIntType(sgn == 0, bits as u32)
        }

        return TypeImport::natural_int(self.cctx, bits as u32, sgn)
    }

    /// usize / isize are the target's size_t / ptrdiff_t, the types the backend
    /// spells them as (`decltype(sizeof(0))`, a pointer difference). Width
    /// can't pick them: Darwin's size_t is `unsigned long` beside an `unsigned
    /// long long` uint64_t, so a `C<usize>` built by width is `C<uint64_t>`
    /// while its members come back through usize, and begin()/end() of one
    /// object end up two pointer types.
    priv fn _size_type(self, k: BuiltinKind) -> clang::QualType {
        if k == BuiltinKind::ISize {
            return self.cctx->getPointerDiffType()
        }

        return clang::QualType::getFromOpaquePtr(
            (self.cctx->getSizeType()).getAsOpaquePtr(),
        )
    }

    /// The speller for the name EmitIR gives a Kairo decl. Speller only
    /// reads decl facts, the TU's imm table and the PP symbols, so a
    /// sink-less context is enough. False if `d` has no TU to spell from
    /// or is nested in a type (the owner would need a stand-in of its own).
    priv fn _spell_for(self,
                       d:           *Decl?,
                       @inout segs: [string],
                       @inout leaf: string,
                       fid:         *u32) -> bool {
        var *tu? = Speller::tu_of(d)
        if tu == &null || is_null_addr(tu->ctx) {
            return false
        }

        var cg = CodegenContext(tu->ctx, &null, self.psym, self.instances)
        var sp = Speller(&cg)
        if sp.owner_types(d).size() > 0 {
            return false
        }

        (segs) = sp.ns_segments(d)
        (leaf) = sp.leaf(d)
        *fid   = tu->fid
        return true
    }

    /// The names _define gives the fields `decls` declare: a field's own
    /// where the emitted record has it public (Speller::written_vis), "" (its
    /// position) elsewhere and for a null entry. A probe of a member in a
    /// SFINAE test (`decltype(declval<T>().a)`) then reads the stand-in as
    /// it reads the real record: the public field found, a private one
    /// not, as access hides it there. A positional name for a public `a`
    /// makes `has_a<T>` false on the stand-in only, and Sema keeps the
    /// `!has_a` overload of a pair clang splits the other way. All "" when
    /// `owner` has no TU to spell from.
    priv fn _field_names(self, owner: *Decl?, decls: *[*FieldDecl?]) -> [string] {
        var names: [string]
        for var i: usize = 0; i < decls->size(); ++i {
            names.push("")
        }

        var *tu? = Speller::tu_of(owner)
        if tu == &null || is_null_addr(tu->ctx) {
            return names
        }

        var cg = CodegenContext(tu->ctx, &null, self.psym, self.instances)
        var sp = Speller(&cg)
        for var i: usize = 0; i < decls->size(); ++i {
            var *fd? = (*decls)[i]
            if fd != &null && sp.written_vis(fd) == vis_pub() {
                names[i] = sp.leaf(fd)
            }
        }

        return names
    }

    /// The namespace `segs` names in this AST, declared as needed; null
    /// when a header's non-namespace already owns a segment's name.
    priv fn _namespace_for(self, segs: [const string;]) -> unsafe *clang::DeclContext {
        var        loc = clang::SourceLocation()
        var unsafe *dc = unsafe (self.cctx->getTranslationUnitDecl() as unsafe *clang::DeclContext)
        for var i: usize = 0; i < segs.size(); ++i {
            var unsafe *ii = self._ident((segs)[i])
            var res = dc->lookup(clang::DeclarationName(ii))
            var ns: unsafe *clang::NamespaceDecl = &null
            if !res.empty() {
                ns = llvm::dyn_cast<clang::NamespaceDecl>(res.front())
                if ns == &null {
                    return &null
                }
            } else {
                ns = clang::NamespaceDecl::Create(
                    &*self.cctx,
                    dc,
                    false,
                    loc,
                    loc,
                    ii,
                    &null,
                    false,
                )

                dc->addDecl(ns)
            }

            dc = unsafe (ns as unsafe *clang::DeclContext)
        }

        return dc
    }

    /// Define `rd` with `tag` (when not null) and then `fields`, each
    /// type through to_clang (and so through the substitution in force).
    /// False, with `rd` marked invalid, when a field has no clang type:
    /// all or nothing, or a stand-in found by name later would have the
    /// wrong shape. `decls` are the fields' declarations (_shape), which
    /// name them (_field_names); without them every field is positional.
    priv fn _define(self,
                    rd:           unsafe *clang::CXXRecordDecl,
                    tag:          clang::QualType,
                    const fields: [*Type?],
                    bases:        *[clang::QualType]? = &null,
                    vptr:         bool = false,
                    owner:        *Decl? = null,
                    decls:        *[*FieldDecl?]? = &null) -> bool {
        if !rd->isBeingDefined() {
            rd->startDefinition()
        }

        var names: [string]
        if decls != &null && decls->size() == fields.size() {
            names = self._field_names(owner, decls)
        }

        if bases != &null && bases->size() > 0 {
            if self.sema == &null {
                self._abandon(rd)
                return false
            }

            var specs: llvm::SmallVector<unsafe *clang::CXXBaseSpecifier, 4>
            for var i: usize = 0; i < bases->size(); ++i {
                var unsafe *tsi = self.cctx->getTrivialTypeSourceInfo(
                    (*bases)[i],
                    clang::SourceLocation(),
                )

                var unsafe *bs = self.sema->CheckBaseSpecifier(
                    rd,
                    clang::SourceRange(),
                    false,
                    clang::AS_public,
                    tsi,
                    clang::SourceLocation(),
                )

                if bs == &null {
                    self._abandon(rd)
                    return false
                }

                specs.push_back(bs)
            }

            rd->setBases(specs.data(), specs.size() as u32)
        }

        var n: usize = 0
        if vptr {
            self._add_field(
                rd,
                clang::QualType::getFromOpaquePtr(
                    (self.cctx->VoidPtrTy).getAsOpaquePtr(),
                ),
                n,
                "",
            )

            n += 1
        }

        if !tag.isNull() {
            self._add_field(rd, tag, n, "")
            n += 1
        }

        for var i: usize = 0; i < fields.size(); ++i {
            var ft: clang::QualType
            if (fields)[i] != &null {
                ft = self._layout_spelling(unwrap!((fields)[i]))
            }

            // A pointer field only needs a pointer's layout, and a stand-in
            // carries layout, nothing more: a probe that names a field asks
            // whether it is there, not what it points to. So a
            // pointee this set cannot spell (a Kairo record holding an
            // imported instance from ANOTHER set, which is refused above)
            // is `void *` here rather than the end of the stand-in. Without
            // it, `children: unordered_map<string, unsafe *Node>` failed to
            // fill whenever Node had an `unsafe *Ext` field and Ext held a
            // `cxx::std::set<string>` from a different header set; the map's
            // `op []` then came from the unfilled pattern, its result stayed
            // dependent, and `self.children[name]` was an ICE.
            //
            // `*T?` too: it's spelled as the Null instance over `T *`, so it
            // needs T's stand-in exactly like `*T`. T refused by the base
            // guard in _standin_body (pointer chain back to a class deriving
            // a base still being defined) must stop at this field, or every
            // `*X?` on the way up refuses its record and the outermost
            // container (`vector<DeclContext>`) is left unfilled.
            if ft.isNull() && (fields)[i] != &null && self._pointer_shaped((fields)[i]) {
                ft = clang::QualType::getFromOpaquePtr(
                    (self.cctx->VoidPtrTy).getAsOpaquePtr(),
                )
            }

            // A field of a C++ type this set cannot see (a `set<string>` from
            // <set> while filling in <map>'s set): a blob of the same size and
            // alignment, measured in the set that owns the type. Layout is
            // all a stand-in carries.
            if ft.isNull() && (fields)[i] != &null {
                ft = self._opaque_like(unwrap!((fields)[i]))
            }

            if ft.isNull() {
                self._abandon(rd)
                return false
            }

            // A by-value field of class type must be COMPLETE: a field
            // of an imported instance is only declared by template_id, and a
            // stand-in completed around an incomplete subobject is a record
            // clang never checked. Declaring its implicit copy assignment
            // (`is_copy_assignable<ConstraintSet>` from `pair<u64,
            // ConstraintSet>`) then walked into the subobject's missing
            // definition and segfaulted in LookupSpecialMember. Completing
            // it here instantiates `vector<unsafe *X>` as any use would. One
            // that will not complete (an instance whose pattern this set only
            // declares) is a blob in its place, measured where it is complete
            // (_opaque_like), else a byte: a stand-in carries layout for
            // phase A only, and an incomplete subobject is the crash, while
            // refusing the whole stand-in left every container of the record
            // unfilled.
            var bt = self.cctx->getBaseElementType(ft)
            if !bt.isNull() && bt->isRecordType() {
                if self.sema == &null || !self.sema->isCompleteType(clang::SourceLocation(), bt) {
                    var ol = self._opaque_like(unwrap!((fields)[i]))
                    ft = if (!ol.isNull()) => (ol)
                         else => clang::QualType::getFromOpaquePtr(
                             (self.cctx->CharTy).getAsOpaquePtr(),
                         )
                }
            }

            var name = ""
            if i < names.size() {
                name = names[i].copy()
            }

            self._add_field(rd, ft, n, name)
            n += 1
        }

        if owner != &null {
            self._mirror_transfers(owner, rd)
        }

        rd->completeDefinition()
        return true
    }

    /// Declare on stand-in `rd` the transfer constructors Kairo record `d`
    /// writes (`@copy` / `@move`, deleted or not), each with the `op =`
    /// InterfaceEmitter derives beside it and a default constructor, exactly
    /// as the emitted class declares them. Without them the stand-in
    /// of a move-only `Mv` copied implicitly, so every question phase A asks
    /// clang about a template over it came out as for a copyable type:
    /// `std::optional<Mv>` read trivially copyable, its defaulted copy was not
    /// deleted, `is_copy_constructible<Mv>` (libc++'s sfinae bases) was true,
    /// and the instance read COPY until clang rejected the copy in phase B.
    /// With them clang deletes the instance's defaulted copy itself (optional,
    /// tuple, variant, pair), which DeclImport reads as any deleted member,
    /// while a view (`span<Mv>`) keeps its trivial copy.
    ///
    /// Only what decides which special members exist and whether they are
    /// deleted is mirrored; no body is attached (phase A instantiates none).
    /// A record that writes no transfer keeps clang's implicit members, which
    /// fold its fields' stand-ins as C++ will fold the real fields. A
    /// defaulted (`= default`) or deleted transfer is declared so, trivial
    /// when its implicit form would be. A defaulted default constructor is
    /// declared too, so a transfer, which suppresses the implicit one, does
    /// not change the default-constructibility (or its triviality) the
    /// stand-in had.
    /// PRE: `rd` is being defined; sema_lock() held.
    priv fn _mirror_transfers(self, d: *Decl, rd: unsafe *clang::CXXRecordDecl) {
        var *pat? = NameLookup::representative(decl_pattern(d))
        var lst: unsafe *FrozenList<*FunctionDecl> = &null
        if pat != &null && isa<ClassDecl>(pat) {
            lst = unsafe &cast<ClassDecl>(pat)->methods
        } else if pat != &null && isa<StructDecl>(pat) {
            lst = unsafe &cast<StructDecl>(pat)->methods
        }

        if lst == &null {
            return
        }

        // What the fields and bases leave trivial, read before any member
        // is declared (a declared copy stops the implicit move, and with it
        // the move's bit): a defaulted or deleted member is trivial exactly
        // when its implicit form would be, as Sema decides for one written
        // in C++ (CheckCompletedCXXClass, SpecialMemberIsTrivial).
        var t_copy = rd->hasTrivialCopyConstructor()
        var t_move = rd->hasTrivialMoveConstructor()
        var t_ca   = rd->hasTrivialCopyAssignment()
        var t_ma   = rd->hasTrivialMoveAssignment()
        var t_def  = rd->hasTrivialDefaultConstructor()

        var any = false
        for var i: usize = 0; i < lst->size(); ++i {
            var *m = (*lst)[i]
            if is_null_addr(m) || m->transfer == TransferKind::NotTransfer {
                continue
            }

            var body: u8 = MIRROR_PROVIDED
            if m->body_kind == FnBodyKind::Delete {
                body = MIRROR_DELETED
            } else if m->body_kind == FnBodyKind::Default {
                body = MIRROR_DEFAULTED
            }

            var st = clang::QualType::getFromOpaquePtr(
                (self.cctx->getCanonicalTagType(rd)).getAsOpaquePtr(),
            )

            var ref = clang::QualType()
            var mv  = m->transfer == TransferKind::Move
            if mv {
                ref = self.cctx->getRValueReferenceType(st)
            } else if TypeExport::_const_source(m) {
                ref = self.cctx->getLValueReferenceType(st.withConst())
            } else {
                ref = self.cctx->getLValueReferenceType(st)
            }

            self._mirror_ctor(rd, ref, body, if (mv) => (t_move) else => t_copy)
            self._mirror_assign(rd, ref, body, if (mv) => (t_ma) else => t_ca)
            any = true
        }

        if any {
            var none = clang::QualType()
            self._mirror_ctor(rd, none, MIRROR_DEFAULTED, t_def)
        }
    }

    /// `m`'s source parameter (the first after `self`) is `const`.
    priv static fn _const_source(m: *FunctionDecl) -> bool {
        for var j: usize = 0; j < m->params.size(); ++j {
            var *q = m->params[j]
            if is_null_addr(q) || q->is_self {
                continue
            }

            return q->is_const
        }

        return false
    }

    /// A `noexcept` function type of `ret` over `param` (none when null),
    /// as EmitIR declares every special member.
    priv fn _mirror_fn_type(self, ret: clang::QualType, param: clang::QualType) -> clang::QualType {
        var ps: llvm::SmallVector<clang::QualType, 1>
        if !param.isNull() {
            ps.push_back(param)
        }

        var epi = clang::FunctionProtoType::ExtProtoInfo()
        epi.ExceptionSpec.Type = clang::EST_BasicNoexcept
        return self.cctx->getFunctionType(
            ret,
            llvm::ArrayRef<clang::QualType>(ps),
            epi,
        )
    }

    /// The one parameter of a mirrored member, of type `t`, owned by `f`.
    priv fn _mirror_param(self, f: unsafe *clang::FunctionDecl, t: clang::QualType) {
        var loc = clang::SourceLocation()
        var unsafe *p = clang::ParmVarDecl::Create(
            &*self.cctx,
            f,
            loc,
            loc,
            &null,
            t,
            self.cctx->getTrivialTypeSourceInfo(t, loc),
            clang::SC_None,
            &null,
        )

        var ps: llvm::SmallVector<unsafe *clang::ParmVarDecl, 1>
        ps.push_back(p)
        f->setParams(llvm::ArrayRef<unsafe *clang::ParmVarDecl>(ps))
    }

    /// `f` declared as `body` says, then added to `rd`. Defaulted or
    /// deleted is set before addDecl, which is where the record reads which
    /// members are user-declared and user-provided; such a member is then
    /// finished as Sema finishes one (triviality `trivial`,
    /// finishedDefaultedOrDeletedMember), or the record's trivial bits for
    /// it would stay unset.
    priv fn _mirror_add(self,
                        rd:      unsafe *clang::CXXRecordDecl,
                        f:       unsafe *clang::CXXMethodDecl,
                        body:    u8,
                        trivial: bool) {
        if body == MIRROR_DELETED {
            f->setDeletedAsWritten(true, &null)
        } else if body == MIRROR_DEFAULTED {
            f->setDefaulted(true)
            f->setExplicitlyDefaulted(true)
        }

        if body != MIRROR_PROVIDED {
            f->setTrivial(trivial)
            f->setTrivialForCall(trivial)
        }

        f->setAccess(clang::AS_public)
        rd->addDecl(f)
        if body != MIRROR_PROVIDED {
            rd->finishedDefaultedOrDeletedMember(f)
        }
    }

    /// A public `noexcept` constructor of `rd` taking `param` (the
    /// default constructor when null), `body` as _mirror_add takes it.
    priv fn _mirror_ctor(self,
                         rd:      unsafe *clang::CXXRecordDecl,
                         param:   clang::QualType,
                         body:    u8,
                         trivial: bool) {
        var loc = clang::SourceLocation()
        var vt = clang::QualType::getFromOpaquePtr(
            (self.cctx->VoidTy).getAsOpaquePtr(),
        )

        var ft = self._mirror_fn_type(vt, param)
        var nm = self.cctx->DeclarationNames.getCXXConstructorName(
            self.cctx->getCanonicalTagType(rd),
        )

        var unsafe *c = clang::CXXConstructorDecl::Create(
            &*self.cctx,
            rd,
            loc,
            clang::DeclarationNameInfo(nm, loc),
            ft,
            self.cctx->getTrivialTypeSourceInfo(ft, loc),
            clang::ExplicitSpecifier(),
            false,
            true,
            false,
            clang::ConstexprSpecKind::Unspecified,
        )

        if !param.isNull() {
            self._mirror_param(c, param)
        }

        self._mirror_add(rd, c, body, trivial)
    }

    /// `rd& operator=(param) noexcept`, `body` as _mirror_add takes it.
    priv fn _mirror_assign(self,
                           rd:      unsafe *clang::CXXRecordDecl,
                           param:   clang::QualType,
                           body:    u8,
                           trivial: bool) {
        var loc = clang::SourceLocation()
        var rt = self.cctx->getLValueReferenceType(
            clang::QualType::getFromOpaquePtr(
                (self.cctx->getCanonicalTagType(rd)).getAsOpaquePtr(),
            ),
        )

        var ft = self._mirror_fn_type(rt, param)
        var unsafe *m = clang::CXXMethodDecl::Create(
            &*self.cctx,
            rd,
            loc,
            clang::DeclarationNameInfo(
                self.cctx->DeclarationNames.getCXXOperatorName(clang::OO_Equal),
                loc,
            ),
            ft,
            self.cctx->getTrivialTypeSourceInfo(ft, loc),
            clang::SC_None,
            false,
            true,
            clang::ConstexprSpecKind::Unspecified,
            loc,
        )

        self._mirror_param(m, param)
        self._mirror_add(rd, m, body, trivial)
    }

    /// A stand-in given up on after its definition started: completed (as
    /// it stands) and invalid, never left mid-definition. Something may
    /// already name it: a CRTP base's specialization (`Mixin<B>` while B
    /// is being defined) or a field's container (`vector<B *>` inside B),
    /// and clang declaring an implicit member of THAT reaches it as a
    /// subobject: LookupSpecialMember on a record still being defined
    /// segfaulted the whole-tree type-check.
    priv fn _abandon(self, rd: unsafe *clang::CXXRecordDecl) {
        if rd->isBeingDefined() {
            rd->completeDefinition()
        }

        rd->setInvalidDecl()
    }

    /// `t` is a pointer or a nullable pointer (`*T?`): a stand-in field of
    /// either can fall back to `void *` when the pointee can't be spelled.
    priv fn _pointer_shaped(self, t: *Type?) -> bool {
        var *c? = canon_unqual(t)
        if isa_and_present<NullableType>(c) {
            c = canon_unqual(cast<NullableType>(unwrap!(c))->inner)
        }

        return isa_and_present<PointerType>(c)
    }

    /// Field `i` of stand-in `rd`, of type `ft`, called `name`, or by its
    /// position when `name` is empty.
    priv fn _add_field(self,
                       rd:         unsafe *clang::CXXRecordDecl,
                       ft:         clang::QualType,
                       i:          usize,
                       const name: string) {
        var loc = clang::SourceLocation()
        var unsafe *fii = self._ident(
            if (name.is_empty()) => (LowerTargets::export_field(i)) else => name.copy(),
        )

        var unsafe *cf = clang::FieldDecl::Create(
            *self.cctx,
            rd,
            loc,
            loc,
            fii,
            ft,
            self.cctx->getTrivialTypeSourceInfo(ft, loc),
            &null,
            false,
            clang::ICIS_NoInit,
        )

        cf->setAccess(clang::AS_public)
        rd->addDecl(cf)
    }

    /// The stand-in for plain Kairo enum `en`: a scoped enum with a fixed
    /// underlying type, the one InterfaceEmitter writes (`enum class E :
    /// u8`; EnumNiche's enum_niche_kind is that rule). No enumerators:
    /// phase A only needs a complete enum of the right width, and no header
    /// names a Kairo enum's values. Found by name after the first use, like
    /// _standin. PRE: sema_lock() held.
    priv fn _standin_enum(self, en: *EnumDecl) -> clang::QualType {
        var d: *Decl = en
        // A member enum (`DiagLabel::Style`) lives in its owner's
        // stand-in, as a member record does (_home_of). Refusing it would make the
        // owner's stand-in fail on that field, and with it every container
        // of the owner (`vector<DiagLabel>`) and of anything holding one
        // (`vector<unsafe *Diagnostic>`) fall back to the pattern, whose
        // `size_type` is dependent: SC063E on `v[i]`, SC066E on `i < v.size()`.
        var        leaf = ""
        var unsafe *dc  = self._home_of(d, &leaf)
        if dc == &null {
            return clang::QualType()
        }

        var unsafe *lii = self._ident(leaf)
        var        res  = dc->lookup(clang::DeclarationName(lii))
        if !res.empty() {
            var unsafe *prev = llvm::dyn_cast<clang::EnumDecl>(res.front())
            if prev == &null {
                return clang::QualType()
            }

            if !self._ours((TypeImport::usr_of(prev)).str(), d) { // a header's own `stem::E`.
                return clang::QualType()
            }

            return clang::QualType::getFromOpaquePtr(
                (self.cctx->getCanonicalTagType(prev)).getAsOpaquePtr(),
            )
        }

        var loc = clang::SourceLocation()
        var ut  = self._int_type(enum_niche_kind(en))
        var unsafe *ed = clang::EnumDecl::Create(
            &*self.cctx,
            dc,
            loc,
            loc,
            lii,
            &null,
            true,
            true,
            true,
        )

        ed->setImplicit(true)
        if decl_type_owner(d) != &null {
            ed->setAccess(clang::AS_public)
        }

        ed->setIntegerType(ut)
        dc->addDecl(ed)
        ed->startDefinition()
        var promo = ut
        if self.cctx->isPromotableIntegerType(ut) {
            promo = self.cctx->getPromotedIntegerType(ut)
        }

        ed->completeDefinition(ut, promo, 0, 0)

        var usr = TypeImport::usr_of(ed)
        if usr.empty() {
            dc->removeDecl(ed)
            return clang::QualType()
        }

        unwrap!(self.reg)->put((usr).str(), d)
        return clang::QualType::getFromOpaquePtr(
            (self.cctx->getCanonicalTagType(ed)).getAsOpaquePtr(),
        )
    }

    /// The stand-in for plain Kairo record `d` in this set's AST, declared
    /// on first use and found by name after that. Null QualType when `d`
    /// is a shape it cannot mirror, or when its name is already taken there.
    /// PRE: sema_lock() held (it mutates the AST).
    priv fn _standin(self, d_in: *Decl, rt: *RecordType) -> clang::QualType {
        if !self._can_standin() {
            return clang::QualType()
        }

        self.used_standin = true // records, enums, ADTs alike: layout, no behaviour.
        if rt->args.size() > 0 {
            return clang::QualType()
        }

        return self._standin_of(NameLookup::representative(d_in))
    }

    /// _standin for non-generic record `d`, nested in a record or not.
    /// Where `d`'s stand-in is declared, and its `leaf` name there: its
    /// namespace, or for a member type (a record or plain enum declared in a
    /// record) inside the owner's stand-in, spelled `::stem::Owner::Inner`
    /// as EmitIR spells it. Refusing it would leave every container of a
    /// pointer to a nested record unfilled (`vector<unsafe *Segment>` in
    /// VirtualFileManager): no members, and `begin` / `end` from the pattern
    /// tied (SC064E). The owner may be mid-definition (its own field named
    /// the member), which is all a nested decl needs. Null when neither.
    priv fn _home_of(self, d: *Decl?, leaf: *string) -> unsafe *clang::DeclContext {
        var *owner? = decl_type_owner(d)
        if owner != &null {
            var oq = self._standin_of(NameLookup::representative(owner))
            if oq.isNull() {
                return &null
            }

            var unsafe *ord = oq->getAsCXXRecordDecl()
            if ord == &null {
                return &null
            }

            var *tu? = Speller::tu_of(d)
            if tu == &null || is_null_addr(tu->ctx) {
                return &null
            }

            var cg = CodegenContext(tu->ctx, &null, self.psym, self.instances)
            *leaf = Speller(&cg).leaf(d)
            return unsafe (ord as unsafe *clang::DeclContext)
        }

        var segs: [string]
        var fid:  u32      = 0
        if !self._spell_for(d, &segs, &*leaf, &fid) {
            return &null
        }

        return self._namespace_for(segs)
    }

    /// The clang declaration of `usr` is `d`'s stand-in: registered to
    /// it, or one a live check orphaned when it re-read `d`'s file, which
    /// `d` now adopts (ForeignRegistry::adopt).
    priv fn _ours(self, usr: llvm::StringRef, d: *Decl?) -> bool {
        var *have? = unwrap!(self.reg)->find(usr)
        if have == d {
            return true
        }

        return have == &null && unwrap!(self.reg)->adopt(usr, unwrap!(d))
    }

    priv fn _standin_of(self, d: *Decl?) -> clang::QualType {
        if decl_generic_params(d).size() > 0 {
            return clang::QualType()
        }

        var *en? = dyn_cast_if_present<EnumDecl>(d)
        if en != &null && !en->is_adt {
            return self._standin_enum(en)
        }

        var tk                    = clang::TagTypeKind::Struct
        var tag                   = clang::QualType()
        var fields: [*Type?]
        var kbases: [*Type]
        var fdecls: [*FieldDecl?]
        if !self._shape(d, &tk, &tag, &fields, &kbases, &fdecls) {
            return clang::QualType()
        }

        var        leaf    = ""
        var        *owner? = decl_type_owner(d)
        var unsafe *dc     = self._home_of(d, &leaf)
        if dc == &null {
            return clang::QualType()
        }

        var        loc  = clang::SourceLocation()
        var unsafe *lii = self._ident(leaf)
        var        res  = dc->lookup(clang::DeclarationName(lii))
        if !res.empty() {
            var unsafe *prev = llvm::dyn_cast<clang::CXXRecordDecl>(res.front())
            if prev == &null {
                return clang::QualType()
            }

            // Mid-definition: a field of d reached d again (`next: *S`). A
            // pointer to it only needs the name; a by-value cycle is
            // TypeCycleCheck's error, not ours.
            var ours = prev->isBeingDefined() || self._ours((TypeImport::usr_of(prev)).str(), d)
            if !ours { // a header's own `stem::S`.
                return clang::QualType()
            }

            return clang::QualType::getFromOpaquePtr(
                (self.cctx->getCanonicalTagType(prev)).getAsOpaquePtr(),
            )
        }

        var unsafe *rd = clang::CXXRecordDecl::Create(
            *self.cctx,
            tk,
            dc,
            loc,
            loc,
            lii,
            &null,
        )

        rd->setImplicit(true)
        if owner != &null {
            rd->setAccess(clang::AS_public)
        }

        dc->addDecl(rd)
        return self._standin_body(d, rd, dc, tag, fields, kbases, &fdecls)
    }

    /// Define stand-in `rd` of `d` (declared in `dc`, empty so far):
    /// its bases, then its fields, then register it. Null on failure, with
    /// `rd` abandoned (_abandon) and taken out of `dc`.
    priv fn _standin_body(self,
                          d:               *Decl?,
                          rd:              unsafe *clang::CXXRecordDecl,
                          dc:              unsafe *clang::DeclContext,
                          tag:             clang::QualType,
                          const fields_in: [*Type?],
                          const kbases_in: [*Type],
                          fdecls:          *[*FieldDecl?]) -> clang::QualType {
        var fields = fields_in.copy()
        var kbases = kbases_in.copy()
        // Bases: `class DiagEngine derives DiagEngineVBase`, `Decl
        // derives VisibilityAnnotation<Decl>, Annotation<Decl>`. Refusing
        // them would leave every container of such a class, or of a
        // nested type of one (`vector<DiagEngine::PoisonEntry>`), unfilled,
        // with the pattern's dependent `size_type`. Each base's stand-in
        // first, as a C++ base, so the layout is the Itanium one of the
        // emitted class. A vtable pointer is a stand-in's leading `void *`
        // (nothing calls through it); a class whose first virtual comes
        // with non-dynamic bases would put it before them, which this does
        // not model, so it is refused.
        // Being defined before the bases are spelled: a CRTP base (`Decl
        // derives Annotation<Decl>`) names this record as its argument, and
        // the lookup above takes a record mid-definition as ours.
        rd->startDefinition()
        var bq:    [clang::QualType]
        var dyn_at                   = usize::MAX
        for var i: usize = 0; i < kbases.size(); ++i {
            var q = self._layout_spelling(kbases[i])
            // A base still being defined: this stand-in was reached through
            // a pointer field of that base (or of one of its fields), so the
            // base cannot be complete yet. Refused here rather than handed to
            // CheckBaseSpecifier, which refuses it too but reports "base class
            // has incomplete type" as a user error (CL001E) with no location.
            // The pointer field that asked (`*T` or `*T?`) falls back to
            // `void *` (_define): layout is all a stand-in carries. Reached
            // when a pointer-field chain leads back to a class deriving a
            // base still being defined (Decl::semantic_dc typed
            // `*DeclContext` does this).
            if q.isNull()
                || q->getAsCXXRecordDecl() == &null
                || q->getAsCXXRecordDecl()->isBeingDefined() {
                self._abandon(rd)
                dc->removeDecl(rd)
                return clang::QualType()
            }

            if dyn_at == usize::MAX && self._dynamic(kbases[i], 0) {
                dyn_at = bq.size()
            }

            bq.push(q)
        }

        // Itanium places the first dynamic base at offset 0 (the primary
        // base) whatever its position in the list; a stand-in's dynamism is
        // a field clang does not see, so the order says it instead.
        if dyn_at != usize::MAX && dyn_at != 0 {
            var ord: [clang::QualType]
            ord.push(bq[dyn_at])
            for var i: usize = 0; i < bq.size(); ++i {
                if i != dyn_at {
                    ord.push(bq[i])
                }
            }

            bq = ord
        }

        var vptr = dyn_at == usize::MAX && self._own_virtual(d)
        if vptr && bq.size() > 0 {
            self._abandon(rd)
            dc->removeDecl(rd)
            return clang::QualType()
        }

        if !self._define(rd, tag, fields, &bq, vptr, d, fdecls) {
            dc->removeDecl(rd)
            return clang::QualType()
        }

        var usr = TypeImport::usr_of(rd)
        if usr.empty() {
            dc->removeDecl(rd)
            return clang::QualType()
        }

        unwrap!(self.reg)->put((usr).str(), d)
        return clang::QualType::getFromOpaquePtr(
            (self.cctx->getCanonicalTagType(rd)).getAsOpaquePtr(),
        )
    }

    /// `d` declares a virtual (or override, or pure) method itself.
    priv fn _own_virtual(self, d: *Decl?) -> bool {
        var *cd? = dyn_cast_if_present<ClassDecl>(
            NameLookup::representative(decl_pattern(d)),
        )

        if cd == &null {
            return false
        }

        for var i: usize = 0; i < cd->methods.size(); ++i {
            var *m = cd->methods[i]
            if is_null_addr(m) {
                continue
            }

            if m->abi == AbiKind::Virtual || m->abi == AbiKind::Override {
                return true
            }

            if m->body_kind == FnBodyKind::Virtual {
                return true
            }
        }

        return false
    }

    /// `t` spelled for a stand-in's layout (a field, a base): never through
    /// allow_opaque_args. That flag is the asker's (deduce_call's verdict on
    /// the template), and it reported a FIELD's blob as the argument's
    /// (used_opaque): `cxx::std::move(a)` for a Kairo class `Ar` holding
    /// `unsafe *z::Blk` from a header <utility>'s set never saw
    /// spelled Ar as its stand-in, and still dropped the substituted return
    /// type, leaving `remove_reference_t<_Tp>&&` (SC028E). A field this set
    /// cannot spell has its own fallbacks (_define: `void *`, a sized blob),
    /// so the stand-in is the same whoever asked for it first.
    priv fn _layout_spelling(self, t: *Type) -> clang::QualType {
        var keep = self.allow_opaque_args
        self.allow_opaque_args = false
        var q = self.to_clang(t)
        self.allow_opaque_args = keep
        return q
    }

    /// Record type `t` has a vtable: an imported class clang calls dynamic,
    /// or a Kairo class with a virtual method of its own or in a base.
    priv fn _dynamic(self, t: *Type?, depth: u32) -> bool {
        if depth > 64 {
            return false
        }

        var *c? = canon_unqual(t)
        if c == &null || !isa<RecordType>(c) {
            return false
        }

        var *d? = cast<RecordType>(c)->decl
        if d == &null {
            return false
        }

        if decl_is_imported(d) || decl_is_imported(NameLookup::representative(decl_pattern(d))) {
            var q = self.to_clang(c)
            if q.isNull() {
                return false
            }

            var unsafe *rd = q->getAsCXXRecordDecl()
            return rd != &null && rd->hasDefinition() && rd->isDynamicClass()
        }

        if self._own_virtual(d) {
            return true
        }

        var *cd? = dyn_cast_if_present<ClassDecl>(
            NameLookup::representative(decl_pattern(d)),
        )

        if cd == &null {
            return false
        }

        for var i: usize = 0; i < cd->derives_list.size(); ++i {
            var *e = cd->derives_list.get(i)
            if is_null_addr(e) || is_null_addr(e->base) || e->base->canonical == &null {
                continue
            }

            if self._dynamic(e->base->canonical, depth + 1) {
                return true
            }
        }

        return false
    }

    /// A Kairo value parameter's canonical type (`value_type` is the syntax
    /// node as written, which to_clang cannot walk); null before T resolves it.
    priv static fn _value_canon(gp: *GenericParamDecl) -> *Type? {
        if gp->value_type == &null {
            return &null
        }

        return unwrap!(gp->value_type)->canonical
    }

    /// The stand-in TEMPLATE for Kairo generic primary `prim`: declared
    /// with its type parameters, never defined. Every instance is an
    /// explicit specialization of it. Found by name after the first use.
    /// Null for a shape with no stand-in, or a taken name.
    /// PRE: sema_lock() held.
    priv fn _standin_template(self, prim: *Decl) -> unsafe *clang::ClassTemplateDecl {
        var gps = decl_generic_params(prim)
        if gps.size() == 0 {
            return &null
        }

        for var i: usize = 0; i < gps.size(); ++i {
            var *gp = gps[i]
            // A pack has no fixed arity to specialize on. A value parameter is
            // a non-type template parameter of its Kairo type (below).
            if is_null_addr(gp) || gp->is_pack {
                return &null
            }

            if gp->is_const_param {
                // Its C++ type must be integral: the instance argument is spelled
                // as a clang integral (to_clang_arg_of), which has no other shape.
                var vq = self.to_clang(TypeExport::_value_canon(gp))
                if vq.isNull() || !vq->isIntegralOrEnumerationType() {
                    return &null
                }
            }
        }

        var tk              = clang::TagTypeKind::Struct
        var tag0            = clang::QualType()
        var probe: [*Type?]
        if !self._shape(prim, &tk, &tag0, &probe) {
            return &null
        }

        var segs: [string]
        var leaf           = ""
        var fid:  u32      = 0
        if !self._spell_for(prim, &segs, &leaf, &fid) {
            return &null
        }

        var unsafe *dc = self._namespace_for(segs)
        if dc == &null {
            return &null
        }

        var unsafe *lii = self._ident(leaf)
        var        res  = dc->lookup(clang::DeclarationName(lii))
        if !res.empty() {
            var unsafe *prev = llvm::dyn_cast<clang::ClassTemplateDecl>(
                res.front(),
            )

            if prev == &null { // a header's own `stem::G`, not a template.
                return &null
            }

            if !self._ours((TypeImport::usr_of(prev)).str(), prim) {
                return &null
            }

            return prev
        }

        var loc = clang::SourceLocation()
        var unsafe *tu = self.cctx->getTranslationUnitDecl()
        var params: llvm::SmallVector<unsafe *clang::NamedDecl, 8>
        var *tu_ctx = unwrap!(Speller::tu_of(prim))->ctx
        var cg      = CodegenContext(tu_ctx, &null, self.psym, self.instances)
        var sp      = Speller(&cg)
        for var i: usize = 0; i < gps.size(); ++i {
            // A parameter named in a macro body is a TkMacroExpand token,
            // whose imm is not an index into the declaring file's table:
            // tok_name resolves it as Codegen spells it.
            var name = sp.tok_name(gps[i]->name, fid)
            if gps[i]->is_const_param {
                var vt = self.to_clang(TypeExport::_value_canon(gps[i]))
                var unsafe *nt = clang::NonTypeTemplateParmDecl::Create(
                    *self.cctx,
                    unsafe (tu as unsafe *clang::DeclContext),
                    loc,
                    loc,
                    0,
                    i as kairo::clang_compat::template_parm_index,
                    self._ident(name),
                    vt,
                    false,
                    self.cctx->getTrivialTypeSourceInfo(vt, loc),
                )

                params.push_back(unsafe (nt as unsafe *clang::NamedDecl))
                continue
            }

            var unsafe *tp = clang::TemplateTypeParmDecl::Create(
                *self.cctx,
                unsafe (tu as unsafe *clang::DeclContext),
                loc,
                loc,
                0,
                i as kairo::clang_compat::template_parm_index,
                self._ident(name),
                true,
                false,
            )

            params.push_back(unsafe (tp as unsafe *clang::NamedDecl))
        }

        var unsafe *tpl = clang::TemplateParameterList::Create(
            *self.cctx,
            loc,
            loc,
            llvm::ArrayRef<unsafe *clang::NamedDecl>(params),
            loc,
            &null,
        )

        var unsafe *pat = clang::CXXRecordDecl::Create(
            *self.cctx,
            tk,
            dc,
            loc,
            loc,
            lii,
            &null,
        )

        var unsafe *ct = clang::ClassTemplateDecl::Create(
            &*self.cctx,
            dc,
            loc,
            clang::DeclarationName(lii),
            tpl,
            unsafe (pat as unsafe *clang::NamedDecl),
        )

        pat->setDescribedClassTemplate(ct)
        pat->setImplicit(true)
        ct->setImplicit(true)
        dc->addDecl(ct)

        // TypeImport::_record reads an instance back through the TEMPLATE's
        // USR (spec->getSpecializedTemplate()); both spellings map to prim.
        var usr = TypeImport::usr_of(ct)
        if usr.empty() {
            dc->removeDecl(ct)
            return &null
        }

        unwrap!(self.reg)->put(usr.str(), prim)
        var pusr = TypeImport::usr_of(pat)
        if !pusr.empty() {
            unwrap!(self.reg)->put((pusr).str(), prim)
        }

        return ct
    }

    /// `G<int>` for an instance of Kairo generic `prim_in` at `args`: an
    /// explicit specialization of the stand-in template, defined with the
    /// pattern's fields where each parameter is read as this instance's
    /// argument. clang's specialization table answers the second use, and
    /// a self-reference mid-definition, so this is declared once per
    /// argument list. With concrete arguments the specialization's USR is
    /// registered to the registry instance, so `G<int>&` reads back as it.
    /// PRE: sema_lock() held.
    priv fn _standin_instance(self, prim_in: *Decl, const args: [*Type]) -> clang::QualType {
        if !self._can_standin() {
            return clang::QualType()
        }

        self.used_standin = true // a Kairo generic's instance, `T?` (Null) included.
        var        *prim? = NameLookup::representative(prim_in)
        var unsafe *ct    = self._standin_template(unwrap!(prim))
        if ct == &null {
            return clang::QualType()
        }

        if decl_generic_params(prim).size() != args.size() {
            return clang::QualType()
        }

        var qs:      llvm::SmallVector<clang::QualType, 8>
        var targs:   llvm::SmallVector<clang::TemplateArgument, 8>
        var concrete                                               = true
        var vals:    [*Type?]
        for var i: usize = 0; i < args.size(); ++i {
            var *a = (args)[i]
            if is_null_addr(a) {
                return clang::QualType()
            }

            if a->is_dependent() || a->is_instantiation_dependent() {
                concrete = false
            }

            if decl_generic_params(prim)[i]->is_const_param {
                // A value argument: a clang integral of the parameter's type.
                // qs keeps a placeholder so the parameter indices still line up.
                var va = self.to_clang_arg_of(
                    ct->getTemplateParameters(),
                    i,
                    a,
                    targs,
                )

                if va.isNull() {
                    return clang::QualType()
                }

                qs.push_back(clang::QualType())
                targs.push_back(va)
                vals.push(a)
                continue
            }

            var q = self.to_clang(a)
            if q.isNull() {
                return q
            }

            qs.push_back(q)
            targs.push_back(clang::TemplateArgument(q))
            vals.push(&null)
        }

        var pos: unsafe *void = &null
        var unsafe *prev = ct->findSpecialization(
            llvm::ArrayRef<clang::TemplateArgument>(targs),
            &pos,
        )

        if prev != &null {
            if prev->isInvalidDecl() { // a field of it had no clang type; refused, sticky.
                return clang::QualType()
            }

            return clang::QualType::getFromOpaquePtr(
                (self.cctx->getCanonicalTagType(prev)).getAsOpaquePtr(),
            )
        }

        var tk                    = clang::TagTypeKind::Struct
        var tag                   = clang::QualType()
        var fields: [*Type?]
        var fdecls: [*FieldDecl?]
        if !self._shape(prim, &tk, &tag, &fields, &null, &fdecls) {
            return clang::QualType()
        }

        var        loc = clang::SourceLocation()
        var unsafe *dc = ct->getDeclContext()
        // 22.x: the `StrictPackMatch` bool before PrevDecl. If the build says
        // the call has one argument too many, drop the `false`.
        var unsafe *spec = clang::ClassTemplateSpecializationDecl::Create(
            &*self.cctx,
            tk,
            dc,
            loc,
            loc,
            ct,
            llvm::ArrayRef<clang::TemplateArgument>(targs),
            false,
            &null,
        )

        spec->setSpecializationKind(clang::TSK_ExplicitSpecialization)
        spec->setImplicit(true)
        ct->AddSpecialization(spec, pos)
        dc->addDecl(spec)

        // The pattern's fields, its parameters read as this instance's
        // arguments. Saved around: a field's own instance argument
        // (`G<H<T>>`) nests one of these.
        var        *saved_owner? = self._sub_owner
        var unsafe *saved_args   = self._sub_args
        self._sub_owner = prim
        self._sub_args  = unsafe &qs
        var unsafe *saved_vals = self._sub_vals
        self._sub_vals = unsafe &vals
        var ok = self._define(spec, tag, fields, &null, false, prim, &fdecls)
        self._sub_owner = saved_owner
        self._sub_args  = saved_args
        self._sub_vals  = saved_vals
        // On failure the spec stays in clang's table, invalid: findSpecialization
        // refuses it above, and it is never printed.
        if !ok {
            return clang::QualType()
        }

        if concrete {
            var kargs: [*Type]
            for var i: usize = 0; i < args.size(); ++i {
                kargs.push((args)[i])
            }

            var hf = if (self.home_fid >= 0) => (self.home_fid as u32) else => Speller::fid_of(prim)
            var *e? = unwrap!(self.instances)->instance_for(
                prim,
                unsafe &kargs,
                hf,
                NameLookup::ctx_of(prim),
            )

            var usr = TypeImport::usr_of(spec)
            if e != &null && !usr.empty() {
                unwrap!(self.reg)->put(usr.str(), e->decl)
            }
        }

        return clang::QualType::getFromOpaquePtr(
            (self.cctx->getCanonicalTagType(spec)).getAsOpaquePtr(),
        )
    }

    /// # layout twins
    ///
    /// A layout twin is a record built only so clang can lay it out: the
    /// size and alignment of the class EmitIR writes for a Kairo record with
    /// a base or a virtual method, which only clang knows (kals' hover,
    /// EnumLayoutQuery::foreign; EnumLayoutQuery::_twin_record decides what
    /// goes in). It is NOT the stand-in above and never stands for one: it is
    /// never added to a scope, never registered, never found by name, so no
    /// fill, conversion or trait probe can reach it, and nothing a later
    /// edit changes can make one stale: each query builds its own. It
    /// carries what the Itanium layout and clang's POD bit read and nothing
    /// else: bases in order and their virtual-ness, a real virtual method
    /// when the class declares one (clang picks the primary base and places
    /// the vtable pointer), every non-static field with its alignment
    /// attribute, a default member initializer and the access where the
    /// emitted field has them, a user-provided special member, `packed` /
    /// `aligned` on the record. The POD bit matters because a non-POD base
    /// lends its tail padding to the derived class's fields (Itanium "POD
    /// for the purpose of layout", clang's mustSkipTailPadding) and a packed
    /// record does not pack a non-POD class member. PRE for all of them:
    /// sema_lock() held; nothing here calls clang::Sema but twin_foreign.

    /// A new, empty record mid-definition, in no scope.
    pub fn twin_begin(self, is_union: bool) -> unsafe *clang::CXXRecordDecl {
        var loc = clang::SourceLocation()
        var tk = if (is_union) => (clang::TagTypeKind::Union) else => clang::TagTypeKind::Struct
        var unsafe *tu = unsafe (self.cctx->getTranslationUnitDecl() as unsafe *clang::DeclContext)
        var unsafe *rd = clang::CXXRecordDecl::Create(
            *self.cctx,
            tk,
            tu,
            loc,
            loc,
            self._ident(LowerTargets::layout_twin()),
            &null,
        )

        rd->setImplicit(true)
        rd->startDefinition()
        return rd
    }

    /// `rd`'s bases, in order; `virt[i]` is `derives virtual`. Each must be
    /// a complete, valid record. Built without Sema (no CheckBaseSpecifier):
    /// nothing here is the user's to be told about, and setBases is what
    /// derives the class's own bits from them.
    pub fn twin_bases(self,
                      rd:   unsafe *clang::CXXRecordDecl,
                      qs:   [const clang::QualType;],
                      virt: [const u8;]) -> bool {
        if qs.size() == 0 {
            return true
        }

        var store: llvm::SmallVector<clang::CXXBaseSpecifier, 4>
        for var i: usize = 0; i < qs.size(); ++i {
            var unsafe *brd = qs[i]->getAsCXXRecordDecl()
            if brd == &null || !TypeExport::twin_usable(qs[i]) {
                return false
            }

            store.push_back(
                clang::CXXBaseSpecifier(
                    clang::SourceRange(),
                    virt[i] != 0,
                    true,
                    clang::AS_public,
                    self.cctx->getTrivialTypeSourceInfo(
                        qs[i],
                        clang::SourceLocation(),
                    ),
                    clang::SourceLocation(),
                ),
            )
        }

        var ptrs: llvm::SmallVector<unsafe *clang::CXXBaseSpecifier, 4>
        for var i: usize = 0; i < store.size(); ++i {
            ptrs.push_back(unsafe &store[i])
        }

        rd->setBases(ptrs.data(), ptrs.size() as u32)
        return true
    }

    /// Field `i` of `rd`, of type `ft`: `nsdmi` when the emitted field
    /// has a default member initializer (only its presence is mirrored; no
    /// expression is attached), `is_pub` its access, `align` its
    /// `@align(N)` (0: none), `packed` whether the field itself carries the
    /// attribute. Access is set before addDecl, which is where clang reads it
    pub fn twin_field(self,
                      rd:     unsafe *clang::CXXRecordDecl,
                      ft:     clang::QualType,
                      nsdmi:  bool,
                      is_pub: bool,
                      align:  u64,
                      i:      usize,
                      packed: bool = false) {
        var loc = clang::SourceLocation()
        var ist = if (nsdmi) => (clang::ICIS_ListInit) else => clang::ICIS_NoInit
        var unsafe *cf = clang::FieldDecl::Create(
            *self.cctx,
            rd,
            loc,
            loc,
            self._ident(LowerTargets::export_field(i)),
            ft,
            self.cctx->getTrivialTypeSourceInfo(ft, loc),
            &null,
            false,
            ist,
        )

        var acc = clang::AS_public
        if !is_pub {
            acc = clang::AS_private
        }

        cf->setAccess(acc)
        if align > 1 {
            cf->addAttr(self._twin_aligned(align))
        }

        if packed {
            cf->addAttr(clang::PackedAttr::CreateImplicit(&*self.cctx))
        }

        rd->addDecl(cf)
    }

    /// A virtual method of `rd`'s own: what makes it polymorphic, exactly as
    /// the emitted class's first virtual does. No body and no override
    /// links; a second one in a derived twin overrides nothing and changes
    /// no layout (the vtable pointer is the primary base's).
    pub fn twin_virtual(self, rd: unsafe *clang::CXXRecordDecl) {
        var loc = clang::SourceLocation()
        var ft  = self._twin_fn_type()
        var unsafe *m = clang::CXXMethodDecl::Create(
            &*self.cctx,
            rd,
            loc,
            clang::DeclarationNameInfo(
                clang::DeclarationName(self._ident(LowerTargets::layout_vf())),
                loc,
            ),
            ft,
            self.cctx->getTrivialTypeSourceInfo(ft, loc),
            clang::SC_None,
            false,
            false,
            clang::ConstexprSpecKind::Unspecified,
            loc,
        )

        m->setVirtualAsWritten(true)
        m->setAccess(clang::AS_public)
        rd->addDecl(m)
    }

    /// A user-provided destructor: the emitted class has a user-provided
    /// special member (a constructor with a body, `op finally`, a derived
    /// `op =`), which makes it non-POD. Which one does not matter to layout;
    /// only the POD bit does, and clang clears it for any of them.
    pub fn twin_user_dtor(self, rd: unsafe *clang::CXXRecordDecl) {
        var loc = clang::SourceLocation()
        var ft  = self._twin_fn_type()
        var nm = self.cctx->DeclarationNames.getCXXDestructorName(
            self.cctx->getCanonicalTagType(rd),
        )

        var unsafe *dd = clang::CXXDestructorDecl::Create(
            &*self.cctx,
            rd,
            loc,
            clang::DeclarationNameInfo(nm, loc),
            ft,
            self.cctx->getTrivialTypeSourceInfo(ft, loc),
            false,
            false,
            false,
            clang::ConstexprSpecKind::Unspecified,
        )

        dd->setAccess(clang::AS_public)
        rd->addDecl(dd)
    }

    /// Complete `rd`, with the record's `@packed` / `@align(N)` as the
    /// GNU attributes AttrFacts::record_attr writes. `bases`: its bases are
    /// packed too, as under `#pragma pack(1)`, which no attribute says
    pub fn twin_end(self,
                    rd:     unsafe *clang::CXXRecordDecl,
                    packed: bool,
                    align:  u64,
                    bases:  bool = false) -> clang::QualType {
        if packed {
            rd->addAttr(clang::PackedAttr::CreateImplicit(&*self.cctx))
        }

        if bases {
            rd->addAttr(
                clang::MaxFieldAlignmentAttr::CreateImplicit(&*self.cctx, 8),
            )
        }

        if align > 1 {
            rd->addAttr(self._twin_aligned(align))
        }

        rd->completeDefinition()
        if rd->isInvalidDecl() {
            return clang::QualType()
        }

        return clang::QualType::getFromOpaquePtr(
            (self.cctx->getCanonicalTagType(rd)).getAsOpaquePtr(),
        )
    }

    /// A non-POD record of `size` bytes aligned to `align`: an ADT or a
    /// `T?` as a field. Both are emitted with user-provided constructors, so
    /// non-POD is their bit too; their size is the compiler's own
    /// (EnumLayoutQuery::size_of). Only as a FIELD: a base reads its data
    /// size, which a blob does not have.
    pub fn twin_blob(self, size: u64, align: u64) -> clang::QualType {
        if size == 0 || align == 0 || size % align != 0 {
            return clang::QualType()
        }

        var unsafe *rd = self.twin_begin(false)
        var elem = clang::QualType::getFromOpaquePtr(
            (self.cctx->CharTy).getAsOpaquePtr(),
        )

        var arr = self.cctx->getConstantArrayType(
            elem,
            llvm::APInt(64, size),
            &null,
            clang::ArraySizeModifier::Normal,
            0,
        )

        self.twin_field(rd, arr, true, true, 0, 0)
        return self.twin_end(rd, false, align)
    }

    /// A scalar field's type: a builtin, or anything pointer-shaped:
    /// a pointer or a `fn(...)` is `void *` (every data and function
    /// pointer has one size here), a C++ reference `char &` (a reference
    /// member, which clang also counts against POD). Null otherwise.
    pub fn twin_scalar(self, t: *Type?) -> clang::QualType {
        var *c? = canon_unqual(t)
        if c == &null {
            return clang::QualType()
        }

        if isa<BuiltinType>(c) {
            return self._builtin(cast<BuiltinType>(c))
        }

        if isa<PointerType>(c) || isa<FunctionPointerType>(c) {
            return clang::QualType::getFromOpaquePtr(
                (self.cctx->VoidPtrTy).getAsOpaquePtr(),
            )
        }

        var ch = clang::QualType::getFromOpaquePtr(
            (self.cctx->CharTy).getAsOpaquePtr(),
        )

        if isa<CXXLValueRefType>(c) {
            return self.cctx->getLValueReferenceType(ch)
        }

        if isa<CXXRValueRefType>(c) {
            return self.cctx->getRValueReferenceType(ch)
        }

        return clang::QualType()
    }

    /// An imported record, enum or union as it is in this set: its own decl
    /// here, a plain one re-found by name, or a filled instance's
    /// specialization in this set, never a new template-id (a hover must
    /// not specialize anything the compile did not). Completed as any use
    /// would (an instance's definition is instantiated on demand); null
    /// when it is not complete and valid here.
    pub fn twin_foreign(self, t: *Type) -> clang::QualType {
        var *c? = canon_unqual(t)
        if c == &null || !isa<RecordType>(c) {
            return clang::QualType()
        }

        var *d? = cast<RecordType>(c)->decl
        if d == &null || decl_clang(d) == &null {
            return clang::QualType()
        }

        if decl_is_instance(d) && decl_origin_set(d) != self.set {
            return clang::QualType()
        }

        var q = self._record(cast<RecordType>(c))
        if q.isNull() {
            return q
        }

        if q->isRecordType() && self.sema != &null {
            if !self.sema->isCompleteType(clang::SourceLocation(), q) {
                return clang::QualType()
            }
        }

        if !TypeExport::twin_usable(q) {
            return clang::QualType()
        }

        return q
    }

    /// A constant array of `n` twins of `el`.
    pub fn twin_array(self, el: clang::QualType, n: u64) -> clang::QualType {
        return self.cctx->getConstantArrayType(
            el,
            llvm::APInt(64, n),
            &null,
            clang::ArraySizeModifier::Normal,
            0,
        )
    }

    /// `q` is a record clang can lay out: defined, complete, valid, not
    /// dependent. A scalar or an enum always is.
    pub static fn twin_usable(q: clang::QualType) -> bool {
        if q.isNull() {
            return false
        }

        var unsafe *rd = q->getAsCXXRecordDecl()
        if rd == &null {
            return !q->isIncompleteType()
        }

        var unsafe *def = rd->getDefinition()
        return def != &null
            && def->isCompleteDefinition()
            && !def->isInvalidDecl()
            && !def->isDependentContext()
    }

    /// `q` is a record clang calls POD (C++03, which the Itanium layout
    /// reads); false for anything else.
    pub static fn twin_pod(q: clang::QualType) -> bool {
        if q.isNull() {
            return false
        }

        var unsafe *rd = q->getAsCXXRecordDecl()
        if rd == &null || rd->getDefinition() == &null {
            return false
        }

        return rd->getDefinition()->isPOD()
    }

    /// sizeof / alignof of `q` in this set's ASTContext.
    pub fn twin_measure(self, q: clang::QualType, size: *u64, align: *u64) -> bool {
        if !TypeExport::twin_usable(q) {
            return false
        }

        *size  = (self.cctx->getTypeSizeInChars(q).getQuantity() as u64)
        *align = (self.cctx->getTypeAlignInChars(q).getQuantity() as u64)
        return *align != 0
    }

    /// Each field's offset in the record `q`, in bits, in declared order. PRE:
    /// twin_measure answered for `q`
    pub fn twin_offsets(self, q: clang::QualType, out: *[u64]) {
        var unsafe *rd = q->getAsCXXRecordDecl()
        if rd == &null {
            return
        }

        var *rl = &self.cctx->getASTRecordLayout(rd->getDefinition())
        for var i: u32 = 0; i < rl->getFieldCount(); ++i {
            out->push(rl->getFieldOffset(i))
        }
    }

    /// Silence this set's diagnostics while a twin is built and measured
    /// (nothing it could say is the user's); returns the previous setting,
    /// which the caller restores.
    pub fn twin_quiet(self, on: bool) -> bool {
        var *de = &self.cctx->getDiagnostics()
        var was = de->getSuppressAllDiagnostics()
        de->setSuppressAllDiagnostics(on)
        return was
    }

    priv fn _twin_fn_type(self) -> clang::QualType {
        var ps: llvm::SmallVector<clang::QualType, 1>
        var vt = clang::QualType::getFromOpaquePtr(
            (self.cctx->VoidTy).getAsOpaquePtr(),
        )

        return self.cctx->getFunctionType(
            vt,
            llvm::ArrayRef<clang::QualType>(ps),
            clang::FunctionProtoType::ExtProtoInfo(),
        )
    }

    /// GNU `aligned(N)`, as AttrFacts writes it, on a record or a field.
    priv fn _twin_aligned(self, n: u64) -> unsafe *clang::AlignedAttr {
        var it = clang::QualType::getFromOpaquePtr(
            (self.cctx->IntTy).getAsOpaquePtr(),
        )

        var unsafe *lit = clang::IntegerLiteral::Create(
            *self.cctx,
            llvm::APInt(32, n),
            it,
            clang::SourceLocation(),
        )

        return clang::AlignedAttr::CreateImplicit(
            &*self.cctx,
            true,
            unsafe (lit as unsafe *void),
        )
    }

    priv fn _ident(self, const s: string) -> unsafe *clang::IdentifierInfo {
        return unsafe &self.cctx->Idents.get(kairo::sref(s))
    }

    // builtins

    /// Mirrors TypeImport::_builtin, so a round trip is the identity on every
    /// canonical import can produce. Integers by _int_type.
    priv fn _builtin(self, bt: *BuiltinType) -> clang::QualType {
        return self._builtin_of(bt->builtin)
    }

    priv fn _builtin_of(self, k: BuiltinKind) -> clang::QualType {
        if builtin_info(k)->is_integer() {
            return self._int_type(k)
        }

        match k {
            case BuiltinKind::Void {
                return clang::QualType::getFromOpaquePtr(
                    (self.cctx->VoidTy).getAsOpaquePtr(),
                )
            } case BuiltinKind::Bool {
                return clang::QualType::getFromOpaquePtr(
                    (self.cctx->BoolTy).getAsOpaquePtr(),
                )
            } case BuiltinKind::Char {
                return clang::QualType::getFromOpaquePtr(
                    (self.cctx->Char32Ty).getAsOpaquePtr(),
                )
            } case BuiltinKind::CChar {
                return clang::QualType::getFromOpaquePtr(
                    (self.cctx->CharTy).getAsOpaquePtr(),
                )
            } case BuiltinKind::CWChar {
                return clang::QualType::getFromOpaquePtr(
                    (self.cctx->WCharTy).getAsOpaquePtr(),
                )
            } case BuiltinKind::CChar16 {
                return clang::QualType::getFromOpaquePtr(
                    (self.cctx->Char16Ty).getAsOpaquePtr(),
                )
            } case BuiltinKind::CChar8 {
                return clang::QualType::getFromOpaquePtr(
                    (self.cctx->Char8Ty).getAsOpaquePtr(),
                )
            } case BuiltinKind::F16 {
                return clang::QualType::getFromOpaquePtr(
                    (self.cctx->Float16Ty).getAsOpaquePtr(),
                )
            } case BuiltinKind::BF16 {
                return clang::QualType::getFromOpaquePtr(
                    (self.cctx->BFloat16Ty).getAsOpaquePtr(),
                )
            } case BuiltinKind::F32 {
                return clang::QualType::getFromOpaquePtr(
                    (self.cctx->FloatTy).getAsOpaquePtr(),
                )
            } case BuiltinKind::F64 {
                return clang::QualType::getFromOpaquePtr(
                    (self.cctx->DoubleTy).getAsOpaquePtr(),
                )
            }

            // The format's address, compared as a pointer (as TypeImport
            // does): fltSemantics compared by value would be wrong.
            case BuiltinKind::F80 {
                var ld = clang::QualType::getFromOpaquePtr(
                    (self.cctx->LongDoubleTy).getAsOpaquePtr(),
                )

                var *fmt = &self.cctx->getFloatTypeSemantics(ld)
                if fmt == &llvm::APFloat::x87DoubleExtended() {
                    return ld
                }

                return clang::QualType()
            } case BuiltinKind::F128 {
                // _builtin maps a binary128 `long double` AND `__float128` to
                // f128; `long double` is the one headers actually spell.
                var ld = clang::QualType::getFromOpaquePtr(
                    (self.cctx->LongDoubleTy).getAsOpaquePtr(),
                )

                var *fmt = &self.cctx->getFloatTypeSemantics(ld)
                if fmt == &llvm::APFloat::IEEEquad() {
                    return ld
                }

                return clang::QualType::getFromOpaquePtr(
                    (self.cctx->Float128Ty).getAsOpaquePtr(),
                )
            } default { // never, byte, f8*, f256+: no import produces them.
                return clang::QualType()
            }
        }
    }
}
