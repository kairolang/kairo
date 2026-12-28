/// --- The Kairo Project -------------------- Sema/Foreign/TypeImport.k --- ///
///
/// clang::QualType -> Kairo CANONICAL type.
///
///   \detail
///     Always through `getCanonicalType()` first: canonical identity on the
///     Kairo side is clang's canonical identity, so two spellings of one
///     C++ type are one Kairo canonical. The sugared spelling is kept
///     separately (spelling()) for EmitIR, which writes C++ back and wants
///     the name the header used.
///
///     Rules that are decisions, not translations:
///       T*            -> unsafe *T    (Docs/c-c++.md: a C pointer carries
///                                     none of AMT's guarantees, so it is raw;
///                                     passing one means `unsafe &x`)
///       const T&      -> cxx_lref(qualified(CONST, T))
///       cv T          -> qualified(cv, T)   object types only; a function or
///                                           array type's cv is its own affair
///       T&&           -> cxx_rref(T)
///       builtins      by (size, sign, float format) against the target
///       Foo<int>      -> instances->instance_for(Foo, [int])   (registry shell)
///       T (tparam)    -> generic_param(owner, index)
///       unmappable    -> opaque(spelling)   usable as a value, never looked into
///
///     Nothing here allocates a syntax node. Every consumer of a foreign
///     decl reads `->canonical`, and a canonical is self-canonical, so the
///     canonical node itself goes into the decl's type slot.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

/// FIXME: _BitInt(N) comes under clang::BitIntType, not a BuiltinType; add a
/// dyn_cast<BitIntType> arm mapping 128/256/512 by getNumBits().

ffi "c++" import "Native/Types.hh"
ffi "c++" import "clang/AST/ASTContext.h"
ffi "c++" import "clang/AST/Decl.h"
ffi "c++" import "clang/AST/DeclCXX.h"
ffi "c++" import "clang/AST/DeclTemplate.h"
ffi "c++" import "clang/AST/Expr.h"
ffi "c++" import "clang/AST/ODRHash.h"
ffi "c++" import "clang/AST/PrettyPrinter.h"
ffi "c++" import "clang/AST/QualTypeNames.h"
ffi "c++" import "llvm/ADT/StringMap.h"
ffi "c++" import "clang/AST/Type.h"
ffi "c++" import "clang/Basic/TargetInfo.h"
ffi "c++" import "Native/ClangCompat.hh" // USRGeneration.h, anonymous_tags_plain
ffi "c++" import "llvm/ADT/APSInt.h"
ffi "c++" import "llvm/ADT/DenseMap.h"
ffi "c++" import "llvm/ADT/SmallString.h"
ffi "c++" import "llvm/Support/xxhash.h"
ffi "c++" import "vector"

import AST::Context::ASTContext::ASTContext
import AST::Context::CanonicalTypes::CanonicalTypeStore
import AST::Context::InstantiationRegistry::InstantiationRegistry
import AST::LangItems::LowerTargets
import AST::Node::Base::{
    Decl,
    Type,
}
import AST::Node::CanonicalNodes::{
    BuiltinKind,
    BuiltinType,
    QUAL_CONST,
    QUAL_VOLATILE,
    RecordType,
    builtin_for_c_typedef,
    builtin_info,
    builtin_int_of,
    canon_unqual,
    lane_kind_of,
}
import AST::Node::Casting::{
    cast,
    dyn_cast,
    dyn_cast_if_present,
    isa,
    isa_and_present,
}
import AST::Node::Declarations::IntConst
import AST::Node::Types::{
    NullableType,
    OpaqueFFIType,
    PointerType,
}
import Native::ClangPreferredName::clang_preferred_alias
import Sema::Foreign::ForeignRegistry::ForeignRegistry
import Sema::Resolve::NameLookup::NameLookup
import Support::Ascii::utf8_floor
import Support::NullAddr::is_null_addr

pub class TypeImport {
    pub var store:     *CanonicalTypeStore
    pub var instances: *InstantiationRegistry
    pub var reg:       *ForeignRegistry
    pub var cctx:      unsafe *clang::ASTContext ///< the phase-A context.
    pub var kctx:      *ASTContext? ///< for opaque-name interning (any header ctx of the set).
    pub var fid:       u32                       = 0 ///< home fid for registry entries.
    pub var n_opaque:  usize                     = 0

    /// Owners of the template parameter lists in scope at the decl being
    /// defined, outermost first: index = clang template depth. Set by
    /// DeclImport::define before it imports anything. A CANONICAL template
    /// type parameter carries only (depth, index), and this is how it finds
    /// the GenericParamDecl it stands for.
    pub var tpl_owners: [*Decl]

    /// A fill's Kairo pointer arguments, by the clang type they spell
    /// (unqualified canonical clang::Type* -> unqualified Kairo canonical).
    /// Both Kairo pointer flavours, `*Node` and `unsafe *Node`, are
    /// `Node*` to C++, and a `Node*` read back out of a header is `unsafe
    /// *Node` by default (_map_unqual). Inside an instance whose ARGUMENTS
    /// wrote the pointer, that default is wrong: `vector<*Node>::push_back`
    /// took `const unsafe *Node&` and refused the `*Node` it was meant for
    /// (SC063E). A Kairo record is reachable from a header only through the
    /// arguments, so within the fill the argument's own flavour is the
    /// answer. Empty outside a fill (note_pointer_arg).
    priv var _ptr_args: llvm::DenseMap<u64, *Type>

    /// The same for a pointer-sized integer argument. `vector<usize>` is
    /// `vector<unsigned long>` to C++ and `unsigned long` canonicalizes to
    /// u64, so `v[i]` came back `u64&` and no usize converts to it.
    /// Keyed by the canonical builtin; a fill is one TypeImport, so the
    /// entry cannot leak into another instance. A key two arguments claim
    /// with different Kairo types (`map<u64, usize>`) holds null: the
    /// canonical type cannot say which, and the ordinary mapping answers.
    priv var _int_args: llvm::DenseMap<u64, *Type?>

    /// A variant fill's own members (DeclImport::_fill_usr, a VariantFill); null otherwise.
    pub var fill_usr: unsafe *llvm::StringMap<*Decl> = &null

    fn TypeImport(self,
                  store:     *CanonicalTypeStore,
                  instances: *InstantiationRegistry,
                  reg:       *ForeignRegistry,
                  cctx:      unsafe *clang::ASTContext,
                  kctx:      *ASTContext?,
                  fid:       u32) {
        self.store     = store
        self.instances = instances
        self.reg       = reg
        self.cctx      = cctx
        self.kctx      = kctx
        self.fid       = fid
    }

    /// # spelling

    /// The fully qualified C++ spelling of a (sugared) type, for EmitIR. One
    /// written through an alias only its class may name is spelled by its
    /// canonical type: the spelling is read outside that class.
    fn spelling(self, qt: clang::QualType) -> string {
        var pol = clang::PrintingPolicy(self.cctx->getLangOpts())
        // getFullyQualifiedName below already puts a `::`-rooted qualifier on
        // every tag and template name; FullyQualifiedName would make the
        // printer drop it and re-walk the decl contexts unrooted. An instance
        // spelled `std::vector<Dg::Dg::Dg *>` inside EmitIR's `namespace
        // Dg::Dg` then read `Dg::Dg` as the class's injected constructor name.
        // Off, the qualifier is printed as written; a canonical type
        // the rewrite does not reach (a pack element) still gets its scope.
        pol.FullyQualifiedName     = (false as u32)
        pol.SuppressScope          = (false as u32)
        pol.SuppressUnwrittenScope = (true as u32)
        kairo::clang_compat::anonymous_tags_plain(&pol)
        // A value argument printed bare can name a different instance than
        // the one meant: a `char`-typed one prints as a character literal, so
        // `Narrow<255>` (unsigned char) came out `Narrow<'\xff'>`, which is
        // the plain-char -1 and does not convert back. With its type it is
        // `(unsigned char)'\xff'`, and an integer is `4UL`: both exact.
        pol.AlwaysIncludeTypeForTemplateArgument = (true as u32)
        var s = clang::TypeName::getFullyQualifiedName(
            if (TypeImport::_hidden_alias(self.cctx, qt)) => (qt.getCanonicalType()) else => qt,
            *self.cctx,
            pol,
            true,
        )

        return kairo::std::from_std_string<string>(s)
    }

    /// spelling() of a parameter's type, for a cast at a call. A C number, or a
    /// reference to one, is spelled by its canonical type: the text of the
    /// declaration may name nothing at the call, or another thing
    /// (`decltype(a)` of an earlier parameter, a member typedef of a class
    /// template's own body)
    fn param_spelling(self, qt: clang::QualType) -> string {
        var c = qt.getCanonicalType()
        return self.spelling(
            if (c.getNonReferenceType()->isBuiltinType()) => c else => qt,
        )
    }

    /// `qt` is written through a private or protected member alias, at its top
    /// or under pointers, references, arrays and function signatures.
    /// Dependent sugar answers false, its canonical type names template
    /// parameters by position and spells nothing.
    priv static fn _hidden_alias(cctx: unsafe *clang::ASTContext, qt: clang::QualType) -> bool {
        if qt.isNull()
            || qt.isCanonical()
            || qt->isDependentType()
            || qt->isInstantiationDependentType() {
            return false
        }

        var cur = qt
        while !cur.isCanonical() {
            var unsafe *tt = llvm::dyn_cast<clang::TypedefType>(
                cur.getTypePtr(),
            )

            if tt != &null && TypeImport::_hidden_member(tt->getDecl()) {
                return true
            }

            var unsafe *ts = llvm::dyn_cast<clang::TemplateSpecializationType>(
                cur.getTypePtr(),
            )

            if ts != &null && ts->isTypeAlias() {
                var unsafe *td = ts->getTemplateName().getAsTemplateDecl()
                if td != &null && TypeImport::_hidden_member(td) {
                    return true
                }
            }

            var next = cur.getSingleStepDesugaredType(*cctx)
            if next == cur {
                break
            }

            cur = next
        }

        if TypeImport::_hidden_alias(cctx, cur->getPointeeType()) {
            return true
        }

        var unsafe *at = cctx->getAsArrayType(cur)
        if at != &null {
            return TypeImport::_hidden_alias(cctx, at->getElementType())
        }

        var unsafe *fp = cur->getAs<clang::FunctionProtoType>()
        if fp == &null {
            return false
        }

        for var i: u32 = 0; i < fp->getNumParams(); ++i {
            if TypeImport::_hidden_alias(cctx, fp->getParamType(i)) {
                return true
            }
        }

        return TypeImport::_hidden_alias(cctx, fp->getReturnType())
    }

    /// `d`, or a class it is nested in, is a private or protected member.
    priv static fn _hidden_member(d: unsafe *const clang::Decl) -> bool {
        var unsafe *cur = d
        while cur != &null {
            var acc = cur->getAccess()
            if acc == clang::AS_private || acc == clang::AS_protected {
                return true
            }

            var unsafe *dc = cur->getDeclContext()
            if dc == &null || !dc->isRecord() {
                return false
            }

            cur = llvm::cast<clang::RecordDecl>(dc)
        }

        return false
    }

    /// `::std::map`: the C++ spelling of `d`, a decl's (DeclImport) or a
    /// template-template argument's identity (see _args). Rooted, redundant
    /// inline namespaces dropped (the policy default), so the name is the
    /// same however it was written.
    ///
    /// FullyQualifiedName is off for a decl inside a dependent
    /// specialization (a partial one, or one nested in a template). Its
    /// arguments name its own parameters (`Box<Elem[N]>`), and under that
    /// policy clang prints `N` qualified through the context that owns it:
    /// the same specialization, whose arguments name `N` again, until the
    /// stack runs out. Off, a parameter prints as written. Every other decl
    /// is printed with it on.
    pub static fn qualified_name(cctx: unsafe *clang::ASTContext,
                                 d:    unsafe *const clang::NamedDecl) -> string {
        var pol = clang::PrintingPolicy(cctx->getLangOpts())
        pol.FullyQualifiedName     = (true as u32)
        pol.SuppressUnwrittenScope = (true as u32)
        if TypeImport::_in_dependent_spec(d) {
            pol.FullyQualifiedName = (false as u32)
        }

        var s: cxx::std::string
        var os                  = llvm::raw_string_ostream(&s)
        d->printQualifiedName(&os, pol)
        os.flush()
        return "::" + kairo::std::from_std_string<string>(s)
    }

    priv static fn _in_dependent_spec(d: unsafe *const clang::NamedDecl) -> bool {
        var unsafe *dc = d->getDeclContext()
        while dc != &null {
            if llvm::isa<clang::ClassTemplateSpecializationDecl>(dc) && dc->isDependentContext() {
                return true
            }

            dc = dc->getParent()
        }

        return false
    }

    /// Inline buffer, not std::string: almost every USR fits in 128 bytes,
    /// and every consumer (ForeignRegistry's StringMap) takes a StringRef,
    /// so the common case never touches the heap.
    static fn usr_of(d: unsafe *const clang::Decl) -> llvm::SmallString<128> {
        var buf: llvm::SmallString<128>
        if clang::index::generateUSRForDecl(d, &buf) {
            buf.clear()
            return buf
        }

        TypeImport::_tpl_discriminator(d, &buf)
        TypeImport::_noexcept_discriminator(d, &buf)
        return buf
    }

    /// A function's USR leaves out the `noexcept` of a function pointer it
    /// takes, by which C++ overloads it: `f(int (*)(int))` and `f(int (*)(int)
    /// noexcept)` have one USR, and the registry would read the second as a
    /// redeclaration of the first. The places of such parameters go on the end.
    /// A C function has no overload, and its USR no parameters
    priv static fn _noexcept_discriminator(d:          unsafe *const clang::Decl,
                                           @inout buf: llvm::SmallString<128>) {
        var unsafe *fd = llvm::dyn_cast<clang::FunctionDecl>(d)
        if fd == &null {
            var unsafe *ftd = llvm::dyn_cast<clang::FunctionTemplateDecl>(d)
            if ftd == &null {
                return
            }

            fd = ftd->getTemplatedDecl()
        }

        for var i: u32 = 0; i < fd->getNumParams(); ++i {
            if TypeImport::is_noexcept_fn(fd->getParamDecl(i)->getType()) && !fd->isExternC() {
                buf.append(kairo::sref(f"@N{i}"))
            }
        }
    }

    /// `qt` is a pointer to a `noexcept` function, or a reference to one
    static fn is_noexcept_fn(qt: clang::QualType) -> bool {
        var unsafe *pt = qt.getNonReferenceType()->getAs<clang::PointerType>()
        if pt == &null {
            return false
        }

        var unsafe *f = pt->getPointeeType()->getAs<clang::FunctionProtoType>()
        return f != &null && TypeImport::_says_noexcept(f)
    }

    priv static fn _says_noexcept(f: unsafe *const clang::FunctionProtoType) -> bool {
        var es = f->getExceptionSpecType()
        return es == clang::EST_BasicNoexcept
            || es == clang::EST_NoexceptTrue
            || es == clang::EST_DynamicNone
    }

    /// A function template's USR leaves out what C++ overloads it by
    /// beyond the parameters: its constraints (a requires-clause, a
    /// constrained parameter) and a decltype return type, which the USR
    /// generator writes as a blank. Two templates differing only there
    /// (`requires integral<T>` beside `requires (!integral<T>)`, SFINAE on
    /// `-> decltype(t.size())`) had one USR, so the registry read the
    /// second as a redeclaration of the first and the overload set lost
    /// it. The ODRHash of those parts goes on the end: it hashes by name,
    /// not by node, so every header set that sees one template agrees on
    /// it. Templates with neither keep the bare USR.
    priv static fn _tpl_discriminator(d:          unsafe *const clang::Decl,
                                      @inout buf: llvm::SmallString<128>) {
        var unsafe *ftd = llvm::dyn_cast<clang::FunctionTemplateDecl>(d)
        if ftd == &null {
            var unsafe *fd = llvm::dyn_cast<clang::FunctionDecl>(d)
            if fd != &null {
                ftd = fd->getDescribedFunctionTemplate()
            }
        }

        if ftd == &null {
            return
        }

        ftd = ftd->getCanonicalDecl()
        var rt = ftd->getTemplatedDecl()->getReturnType()
        var by_decltype = llvm::isa<clang::DecltypeType>(rt.getTypePtr())
        var acs: llvm::SmallVector<clang::AssociatedConstraint, 4>
        ftd->getAssociatedConstraints(&acs)
        if acs.size() == 0 && !by_decltype {
            return
        }

        var h = clang::ODRHash()
        for var i: usize = 0; i < acs.size(); ++i {
            if acs[i].ConstraintExpr != &null {
                h.AddStmt(acs[i].ConstraintExpr)
            }
        }

        if by_decltype {
            h.AddQualType(rt)
        }

        buf.append(kairo::sref(f"@K{h.CalculateHash()}"))
    }

    /// # the mapping

    /// Canonical for `qt`, never null: anything unmappable is opaque.
    fn _import(self, qt_in: clang::QualType) -> *Type? {
        var *ps? = self._pointer_sized(qt_in)
        if ps != &null {
            return ps
        }

        var *ua? = self._under_aligned(qt_in)
        if ua != &null {
            return ua
        }

        var *sg? = self._sugared_indirect(qt_in)
        if sg != &null {
            return sg
        }

        var qt  = qt_in.getCanonicalType()
        var *t? = self._map(qt)
        if t != &null {
            return t
        }

        self.n_opaque += 1
        return self.opaque(qt_in)
    }

    /// Canonical or null (no opaque fallback). For callers that want to
    /// decide themselves what an unmappable type means.
    fn try_import(self, qt_in: clang::QualType) -> *Type? {
        var *ps? = self._pointer_sized(qt_in)
        if ps != &null {
            return ps
        }

        var *ua? = self._under_aligned(qt_in)
        if ua != &null {
            return ua
        }

        var *sg? = self._sugared_indirect(qt_in)
        if sg != &null {
            return sg
        }

        return self._map(qt_in.getCanonicalType())
    }

    /// usize / isize, cv included, when `qt` is spelled through a
    /// pointer-sized typedef; null otherwise.
    ///
    /// canonicalizing first reads `size_t` as `unsigned long`, i.e.
    /// u64: right width, wrong type: usize does not convert to u64
    /// implicitly, so every `size_t` parameter rejected a usize
    /// argument. The typedef is the only record of which one C
    /// meant, so it is read off the sugar before it is dropped. By
    /// name, as C spells them; `std::size_t` is an alias of
    /// `::size_t` and is found by walking on. Only a type that
    /// arrives sugared benefits: a pointee is canonical by the time
    /// the pointer arm maps it.
    priv fn _pointer_sized(self, qt: clang::QualType) -> *Type? {
        var cur = qt
        for var depth: usize = 0; depth < 16 && !cur.isNull(); ++depth {
            var unsafe *tt = cur->getAs<clang::TypedefType>()
            if tt == &null {
                return &null
            }

            var nm = tt->getDecl()->getName()
            var name = string(
                unsafe ((nm.data() as unsafe *const u8) as *const u8),
                nm.size(),
            )

            var k = builtin_for_c_typedef(name)
            if k != BuiltinKind::COUNT {
                return self.store->qualified(
                    self.store->builtin(k),
                    TypeImport::quals_of(qt.getCanonicalType()),
                )
            }

            cur = tt->desugar()
        }

        return &null
    }

    /// A pointer or reference mapped with its pointee's sugar intact, or
    /// null for any other type (the canonical path maps those).
    ///
    /// the canonical path reaches a pointee already canonical, so
    /// _pointer_sized never sees the typedef it names: on
    /// x86_64-windows-gnu `pthread_t` (`uintptr_t`) was `usize` as a
    /// variable's type and `unsafe *u64` as `pthread_t*`, and
    /// `pthread_create(unsafe &tid, ...)` was SC063E. One typedef is
    /// one Kairo type in every position only if every position reads
    /// it through the sugar, so the indirections are walked sugared
    /// here and the pointee goes back through _map_or_opaque (which
    /// recurses for `size_t**`). Function pointers, arrays and
    /// everything else keep the canonical path. A fill's pointer
    /// argument is still found by its canonical clang type first.
    priv fn _sugared_indirect(self, qt: clang::QualType) -> *Type? {
        if qt.isNull() {
            return &null
        }

        var        canon = qt.getCanonicalType()
        var unsafe *cty  = canon.getTypePtr()
        var unsafe *pt   = qt->getAs<clang::PointerType>()
        if pt != &null {
            if pt->getPointeeType()->isFunctionType() {
                return &null
            }

            if !self._ptr_args.empty() {
                var it = self._ptr_args.find(cty as usize as u64)
                if it != self._ptr_args.end() {
                    return self.store->qualified(
                        it->second,
                        TypeImport::quals_of(canon),
                    )
                }
            }

            var *inner? = self._referee(pt->getPointeeType())
            return self.store->qualified(
                self.store->pointer(inner, true),
                TypeImport::quals_of(canon),
            )
        }

        var unsafe *lr = qt->getAs<clang::LValueReferenceType>()
        if lr != &null {
            return self.store->cxx_lref(self._referee(lr->getPointeeType()))
        }

        var unsafe *rr = qt->getAs<clang::RValueReferenceType>()
        if rr != &null {
            return self.store->cxx_rref(self._referee(rr->getPointeeType()))
        }

        return &null
    }

    /// A reference's referee or a pointer's pointee. A cv-qualified array is
    /// the qualified array, not an array of qualified elements: to C++ an
    /// array's cv is its element's ([basic.type.qualifier]/3), and every reader of a reference
    /// (cxx_lref_inout, the binding ranks, deduction through the referee)
    /// reads the referee's own top-level cv. As an array of const elements,
    /// `const T (&)[N]` would read as an `@inout` parameter, and deduction
    /// from a `[T; N]` argument would fail on the element's const. Through
    /// _map alone the cv is lost: clang keeps a canonical array's outside the
    /// array (own_quals), so `const T (*)[N]` would point at a mutable one.
    priv fn _referee(self, pointee: clang::QualType) -> *Type? {
        var canon = pointee.getCanonicalType()
        if canon.isNull() || !canon->isArrayType() {
            return self._map_or_opaque(pointee)
        }

        var q = TypeImport::quals_of(self.cctx->getBaseElementType(canon))
        if q == 0 {
            return self._map_or_opaque(pointee)
        }

        return self.store->qualified(
            self._map_or_opaque(self.cctx->getUnqualifiedArrayType(canon)),
            q,
        )
    }

    /// cv goes outside the opaque (own_quals), as _map puts it outside a
    /// mapped type. Spelled into the key, `const MP&` would get an
    /// unqualified referee named `const ::MP`, which every reader of a
    /// reference (cxx_lref_inout, the binding ranks) takes for a mutable
    /// `MP&` no `MP` converts to.
    fn opaque(self, qt: clang::QualType) -> *Type? {
        var q  = TypeImport::own_quals(qt)
        var uq = if (q != 0) => (qt.getUnqualifiedType()) else => qt
        var *t = self._keyed(uq)
        self._note_opaque_origin(t, uq)
        self._alias_sugared(t, uq)
        return self.store->qualified(t, q)
    }

    /// The opaque keyed by the spelling of `qt`, which carries no cv.
    priv fn _keyed(self, qt: clang::QualType) -> *Type {
        var sp  = self.spelling(qt)
        var key = TypeImport::opaque_key(sp.copy())
        return self.store->opaque(
            key.copy(),
            key != sp || TypeImport::_nameless(qt),
        )
    }

    /// No name reaches `qt` from outside a function's body: it is a class
    /// with no name, a closure's or one that such a body declares, or is made
    /// from one (nested in it, a pointer to its member, an instance over it).
    /// C++ gives these no linkage; one of an unnamed namespace has some, and a
    /// name. Only an instance over one can still have its template's.
    priv static fn _nameless(qt: clang::QualType) -> bool {
        var l = qt->getLinkage()
        return l == clang::Linkage::None
            || l == clang::Linkage::VisibleNone
            || TypeImport::_over_nameless(qt->getAsTagDecl())
    }

    /// `d`, or a class it is nested in, is an instance over a _nameless type.
    priv static fn _over_nameless(d: unsafe *const clang::Decl) -> bool {
        var unsafe *cur = d
        while cur != &null {
            var unsafe *spec = llvm::dyn_cast<clang::ClassTemplateSpecializationDecl>(
                cur,
            )

            if spec != &null && TypeImport::_any_nameless(spec->getTemplateArgs().asArray()) {
                return true
            }

            var unsafe *dc = cur->getDeclContext()
            if dc == &null || !dc->isRecord() {
                return false
            }

            cur = llvm::cast<clang::RecordDecl>(dc)
        }

        return false
    }

    /// One of the template arguments `list` is a _nameless type or names a
    /// member of one (`Reads<&L::v>`).
    priv static fn _any_nameless(list: llvm::ArrayRef<clang::TemplateArgument>) -> bool {
        for var i: usize = 0; i < list.size(); ++i {
            var a    = list[i]
            var k    = a.getKind()
            var hits = false
            if k == clang::TemplateArgument::Type {
                hits = TypeImport::_nameless(a.getAsType())
            } else if k == clang::TemplateArgument::Pack {
                hits = TypeImport::_any_nameless(a.pack_elements())
            } else if k == clang::TemplateArgument::Declaration {
                hits = a.getAsDecl()->getFormalLinkage() == clang::Linkage::None
            }

            if hits {
                return true
            }
        }

        return false
    }

    /// Keyed by sugar (`::MP`), `t` stays its own node so a diagnostic
    /// names the typedef, but it is aliased to the opaque of the canonical
    /// type: that is what clang hands back from a fill or a deduction. `t`
    /// is exported as that canonical type too, the only form TypeExport can
    /// spell. Dependent sugar is left alone, its canonical type names
    /// template parameters by position and spells nothing a fill could
    /// match.
    priv fn _alias_sugared(self, t: *Type?, qt: clang::QualType) {
        if t == &null || qt.isNull() || qt.isCanonical() {
            return
        }

        if qt->isDependentType() || qt->isInstantiationDependentType() {
            return
        }

        var cq = qt.getCanonicalType()
        self._note_opaque_origin(t, cq)
        var *c = self._keyed(cq)
        if c == t {
            return
        }

        self._note_opaque_origin(c, cq)
        self.store->alias_opaque(t, c)
    }

    /// Remember `qt` as what opaque `t` is in this context, so TypeExport
    /// can hand it back to clang (`vector<__m128i>`, `std::move(v)`).
    ///
    /// only a CANONICAL type: clang canonicalizes a template
    /// argument, so what a fill imports back is the canonical type,
    /// and the opaque is keyed by spelling. A typedef'd one (`MP`) is
    /// noted with its canonical type (_alias_sugared) as `int S::*`.
    /// Not a tag: an opaque record or enum is one DeclImport never
    /// registered, and spelling it here would skip the refind and
    /// demanding-set retries a registered one gets. Not dependent:
    /// a dependent argument has no instance to fill.
    priv fn _note_opaque_origin(self, t: *Type?, qt: clang::QualType) {
        if t == &null || is_null_addr(self.reg) || qt.isNull() {
            return
        }

        if !qt.isCanonical() {
            return
        }

        if qt->isDependentType() || qt->isInstantiationDependentType() {
            return
        }

        if qt->getAsTagDecl() != &null {
            return
        }

        self.reg->note_opaque_qt(
            unsafe (t as unsafe *void),
            unsafe (self.cctx as unsafe *void),
            qt.getAsOpaquePtr(),
        )
    }

    /// The name an opaque type is interned under. The interner caps a
    /// spelling at 255 bytes (EvalHash::compute_hash crashes past it), and a
    /// fully qualified libc++ template spelling is routinely longer. An
    /// opaque type is never looked into: its name is only its identity and
    /// its label in a diagnostic, so a long one is keyed by a readable
    /// prefix plus a hash of the WHOLE spelling: two types may share the
    /// prefix, never the key.
    static fn opaque_key(sp: string) -> string {
        if sp.size() < 200 {
            return sp
        }

        var h   = llvm::xxh3_64bits(kairo::sref(sp))
        var key = sp[0..utf8_floor(sp, 160)].copy() + f"...#{h}"
        // A prefix of non-ASCII identifiers could still be over the cap once
        // encoded; the hash alone is always short enough.
        if key.size() >= 255 {
            return f"opaque#{h}"
        }

        return key
    }

    /// Canonical for a canonical clang type, cv included. clang keeps cv on
    /// the canonical QualType, so the bits are read here once and never
    /// per arm.
    priv fn _map(self, qt: clang::QualType) -> *Type? {
        if qt.isNull() {
            return &null
        }

        var *inner? = self._map_unqual(qt)
        if inner == &null {
            return &null
        }

        return self.store->qualified(inner, TypeImport::own_quals(qt))
    }

    /// The cv Kairo wraps around `qt`'s own type: none for a function type,
    /// which carries no object cv, or an array type, whose cv is its
    /// element's (_referee reads it for a pointee or a referee).
    static fn own_quals(qt: clang::QualType) -> u8 {
        var unsafe *ty = qt.getTypePtrOrNull()
        if ty == &null || ty->isFunctionType() || ty->isArrayType() {
            return 0
        }

        return TypeImport::quals_of(qt)
    }

    static fn quals_of(qt: clang::QualType) -> u8 {
        var q: u8 = 0
        if qt.isConstQualified() {
            q = q | QUAL_CONST
        }

        if qt.isVolatileQualified() {
            q = q | QUAL_VOLATILE
        }

        return q
    }

    priv fn _map_unqual(self, qt: clang::QualType) -> *Type? {
        if qt.isNull() {
            return &null
        }

        var unsafe *ty = qt.getTypePtr()

        /// ## builtins
        var unsafe *bt = llvm::dyn_cast<clang::BuiltinType>(ty)
        if bt != &null {
            if !self._int_args.empty() {
                var ii = self._int_args.find(ty as usize as u64)
                if ii != self._int_args.end() && ii->second != &null {
                    return ii->second
                }
            }

            return self._builtin(bt)
        }

        /// ## pointers / references
        var unsafe *pt = llvm::dyn_cast<clang::PointerType>(ty)
        if pt != &null && !self._ptr_args.empty() {
            var it = self._ptr_args.find(ty as usize as u64)
            if it != self._ptr_args.end() {
                return it->second
            }
        }

        if pt != &null {
            var pointee = pt->getPointeeType()
            if pointee->isFunctionType() {
                var *f? = self._map(pointee.getCanonicalType())
                return f // Kairo `fn(...)` IS the pointer.
            }

            return self.store->pointer(self._referee(pointee), true)
        }

        var unsafe *lr = llvm::dyn_cast<clang::LValueReferenceType>(ty)
        if lr != &null {
            // the const rides in through _map (an array's through _referee).
            return self.store->cxx_lref(self._referee(lr->getPointeeType()))
        }

        var unsafe *rr = llvm::dyn_cast<clang::RValueReferenceType>(ty)
        if rr != &null {
            return self.store->cxx_rref(self._referee(rr->getPointeeType()))
        }

        /// ## arrays
        var unsafe *ca = llvm::dyn_cast<clang::ConstantArrayType>(ty)
        if ca != &null {
            return self.store->array(
                self._map_or_opaque(ca->getElementType()),
                ca->getSize().getZExtValue(),
            )
        }

        var unsafe *ia = llvm::dyn_cast<clang::IncompleteArrayType>(ty)
        if ia != &null {
            return self.store->incomplete_array(
                self._map_or_opaque(ia->getElementType()),
            )
        }

        // `T[N]` with N a non-type template parameter is `[T; N]` over the
        // value parameter, so a `[u8; 16]` argument deduces N := 16 as it
        // does for a Kairo generic. Any other extent (`N + 1`) stays opaque:
        // C++ deduces nothing from it either.
        var unsafe *da = llvm::dyn_cast<clang::DependentSizedArrayType>(ty)
        if da != &null {
            var *n? = self._extent_param(da->getSizeExpr())
            if n == &null {
                return &null
            }

            return self.store->array_of_param(
                self._map_or_opaque(da->getElementType()),
                n,
            )
        }

        /// ## functions
        var unsafe *fp = llvm::dyn_cast<clang::FunctionProtoType>(ty)
        if fp != &null {
            var params: [*Type]
            var n               = fp->getNumParams()
            for var i: u32 = 0; i < n; ++i {
                params.push(unwrap!(self._map_or_opaque(fp->getParamType(i))))
            }

            // A C/C++ function pointer is raw (`unsafe fn`): the C++ side holds
            // `R(*)(A)`, so only a function or a closure that captures nothing
            // can be stored there, and Kairo says so at compile time.
            return self.store->func(
                &params,
                &null,
                self._map_or_opaque(fp->getReturnType()),
                false,
                &null,
                true,
            )
        }

        var unsafe *fnp = llvm::dyn_cast<clang::FunctionNoProtoType>(ty)
        if fnp != &null {
            var params: [*Type]
            return self.store->func(
                &params,
                &null,
                self._map_or_opaque(fnp->getReturnType()),
                false,
                &null,
                true,
            )
        }

        /// ## template parameters
        var unsafe *tp = llvm::dyn_cast<clang::TemplateTypeParmType>(ty)
        if tp != &null {
            // _import canonicalizes first, and a canonical parameter has no
            // decl, so the decl path is for sugared callers, and the depth
            // table is the one every signature actually takes.
            var        owner: *Decl? = null
            var unsafe *pd           = tp->getDecl()
            if pd != &null {
                owner = self._owner_of_param(pd)
            } else if (tp->getDepth() as usize) < self.tpl_owners.size() {
                owner = NameLookup::representative(
                    self.tpl_owners[tp->getDepth() as usize],
                )
            }

            if owner == &null {
                return &null
            }

            return self.store->generic_param(
                owner,
                tp->getIndex(),
                tp->isParameterPack(),
            )
        }

        var unsafe *st = llvm::dyn_cast<clang::SubstTemplateTypeParmType>(ty)
        if st != &null {
            return self._map(st->getReplacementType().getCanonicalType())
        }

        /// ## records / enums
        var unsafe *rt = llvm::dyn_cast<clang::RecordType>(ty)
        if rt != &null {
            return self._record(rt->getDecl())
        }

        var unsafe *et = llvm::dyn_cast<clang::EnumType>(ty)
        if et != &null {
            var *kd? = self._decl_for(et->getDecl())
            if kd == &null {
                return &null
            }

            var args: [*Type]
            return self.store->record(
                NameLookup::representative(kd),
                unsafe &args,
            )
        }

        // A dependent specialization (`std::vector<T>` in a template body):
        // the primary with dependent args, a pattern (#5).
        var unsafe *tst = llvm::dyn_cast<clang::TemplateSpecializationType>(ty)
        if tst != &null {
            var unsafe *td = tst->getTemplateName().getAsTemplateDecl()
            if td == &null {
                return &null
            }

            var *prim? = self._decl_for(td)
            if prim == &null {
                return &null
            }

            var args: [*Type]
            if !self._args(tst->template_arguments(), &args) {
                return &null
            }

            return self.store->record(
                NameLookup::representative(prim),
                unsafe &args,
            )
        }

        /// ## GNU / ext / NEON vectors
        /// A vector of a lane shape is the lane type (`__m128i` is
        /// `__builtin_i64x2`). An under-aligned typedef never gets here
        /// (_under_aligned). Any other vector (plain `char` or `bool` lanes,
        /// 3 lanes, 64 bits, AltiVec, SVE) is one opaque keyed by the canonical
        /// spelling: same element type + width, same type.
        var unsafe *vt = llvm::dyn_cast<clang::VectorType>(ty) // ExtVectorType derives from it
        if vt != &null {
            var *lv? = self._lane_of(vt, qt)
            if lv != &null {
                return lv
            }

            return self.opaque(qt.getUnqualifiedType())
        }

        // Everything else (member pointers, atomics, decltype that
        // stayed dependent, `nullptr_t`, ...): the caller decides.
        return &null
    }

    /// The lane type of the canonical vector `vt` (`qt`): a GNU, ext or fixed NEON
    /// vector whose element imports as a lane type and whose width is 128, 256 or
    /// 512 bits; null for any other.
    priv fn _lane_of(self, vt: unsafe *const clang::VectorType, qt: clang::QualType) -> *Type? {
        var vk = vt->getVectorKind()
        if vk != clang::VectorKind::Generic && vk != clang::VectorKind::Neon {
            return &null
        }

        var *e? = dyn_cast_if_present<BuiltinType>(
            self._map(vt->getElementType().getCanonicalType()),
        )

        if e == &null {
            return &null
        }

        var k      = e->builtin
        var info   = builtin_info(k)
        var letter = 'u' as u8
        if k == BuiltinKind::F32 || k == BuiltinKind::F64 {
            letter = 'f' as u8
        } else if info->is_signed() {
            letter = 'i' as u8
        }

        var bits  = info->bits as u64
        var n     = vt->getNumElements() as u64
        var total = bits * n
        if lane_kind_of(letter, bits) != k || (total != 128 && total != 256 && total != 512) {
            return &null
        }

        return self.store->lane_vector(
            k,
            n as u32,
            false,
            self.cctx->getTypeAlign(qt) as usize,
        )
    }

    /// The opaque of an imported vector named at `align_bits` below the vector's
    /// own alignment (`__m128i_u`, aligned(1)), or null. A `*V` promises V's
    /// alignment and C hands out such a pointer for memory without it, so the
    /// typedef is not V: it is keyed by (canonical vector, alignment) and spelled
    /// as the under-aligned record, distinct from V in the backend's templates.
    pub fn under_aligned_vector(self, vec: clang::QualType, align_bits: u64) -> *Type? {
        if vec.isNull() || align_bits == 0 {
            return &null
        }

        var canon = vec.getCanonicalType().getUnqualifiedType()
        if !llvm::isa<clang::VectorType>(canon.getTypePtr())
            || align_bits >= self.cctx->getTypeAlign(canon) {
            return &null
        }

        return self.store->opaque(
            TypeImport::opaque_key(
                "::" + LowerTargets::under_aligned_vec() + "<" + self.spelling(
                    canon,
                ) + f", {align_bits / 8}>",
            ),
        )
    }

    /// under_aligned_vector of the type `qt` as written, cv outside.
    priv fn _under_aligned(self, qt: clang::QualType) -> *Type? {
        if qt.isNull()
            || qt.isCanonical()
            || !llvm::isa<clang::VectorType>(qt.getCanonicalType().getTypePtr()) {
            return &null
        }

        var q   = TypeImport::own_quals(qt)
        var uq  = qt.getUnqualifiedType()
        var *t? = self.under_aligned_vector(uq, self.cctx->getTypeAlign(uq))
        if t == &null {
            return &null
        }

        return self.store->qualified(t, q)
    }

    priv fn _map_or_opaque(self, qt: clang::QualType) -> *Type? {
        var *ps? = self._pointer_sized(qt)
        if ps != &null {
            return ps
        }

        var *ua? = self._under_aligned(qt)
        if ua != &null {
            return ua
        }

        var *sg? = self._sugared_indirect(qt)
        if sg != &null {
            return sg
        }

        var *t? = self._map(qt.getCanonicalType())
        if t != &null {
            return t
        }

        self.n_opaque += 1
        return self.opaque(qt)
    }

    /// A record: concrete specialization -> registry instance; template
    /// pattern -> the primary; plain -> its decl.
    priv fn _record(self, rd: unsafe *clang::RecordDecl) -> *Type? {
        if rd == &null {
            return &null
        }

        var unsafe *spec = llvm::dyn_cast<clang::ClassTemplateSpecializationDecl>(
            rd,
        )

        if spec != &null && !llvm::isa<clang::ClassTemplatePartialSpecializationDecl>(rd) {
            var *prim? = self._decl_for(spec->getSpecializedTemplate())
            if prim == &null {
                return &null
            }

            var args: [*Type]
            if !self._args(spec->getTemplateArgs().asArray(), &args) {
                return &null
            }

            var dep = false
            for var i: usize = 0; i < args.size(); ++i {
                if args[i]->is_dependent() || args[i]->is_instantiation_dependent() {
                    dep = true
                }
            }

            var *rep? = NameLookup::representative(prim)
            // `::builtin::Null<T>` is `T?`, never a record: TypeExport
            // spells every `T?` as it (a fill's `vector<*Node?>`), and the
            // record has no Kairo surface before NullableTypeLowering: a
            // member typed `Null<*Node>` would take neither `null` nor a
            // `*Node`, nor answer `?`. Build-wide, as the export is.
            if self._is_nullable(rep) && args.size() == 1 {
                return self.store->nullable(args[0])
            }

            if dep {
                return self.store->record(rep, unsafe &args)
            }

            var *e? = self.instances->instance_for(
                rep,
                unsafe &args,
                self.fid,
                NameLookup::ctx_of(rep),
            )

            // `args` cannot always name `spec` back (a non-natural integer alias);
            // remember the exact decl for ForeignInstantiate, unless a type
            // argument is a C integer that is not its width's natural one
            // (is_int_alias: `unsigned long` on Darwin, whose uint64_t is
            // `unsigned long long`). There the Kairo type has ONE spelling
            // (u64 is the target's uint64_t; docs: primitives, c-cpp), and a
            // header's `allocator<unsigned long>` claiming the allocator<u64>
            // shell first made Kairo's own set<u64> come out as
            // set<unsigned long long, ..., allocator<unsigned long>> (libc++'s
            // static_assert). Such a shell is re-spelled from its args.
            // The character types are no aliases: wchar_t, char16_t and
            // char8_t import as their own types (c_wchar, ...), so
            // `wstring`'s args name it back and its spec is kept like any
            // other (re-spelling it would give basic_string<int>).
            var alias_arg = false
            for var ta: clang::TemplateArgument in spec->getTemplateArgs().asArray() {
                if ta.getKind() == clang::TemplateArgument::Type
                    && self.is_int_alias(ta.getAsType()) {
                    alias_arg = true
                }
            }

            if e != &null && !is_null_addr(self.reg) && !alias_arg {
                if self.reg->note_spec(e->decl, unsafe (spec as unsafe *void)) {
                    var al = clang_preferred_alias(
                        unsafe (spec as unsafe *const void),
                    )

                    if !al.is_empty() {
                        self.reg->note_alias(unwrap!(e->decl), al)
                    }
                }
            }

            var *inst? = if (e != &null) => (e->decl) else => rep
            return self.store->record(inst, unsafe &args)
        }

        var *kd? = self._decl_for(rd)
        if kd == &null {
            return &null
        }

        var *rep? = NameLookup::representative(kd)
        // A template's own record (the injected-class-name / pattern) is the
        // primary with its own params as args, dependent by construction.
        var        args:  [*Type]
        var unsafe *cxx_v         = llvm::dyn_cast<clang::CXXRecordDecl>(rd)
        if cxx_v != &null && cxx_v->getDescribedClassTemplate() != &null {
            var unsafe *tpl = cxx_v->getDescribedClassTemplate()->getTemplateParameters()
            for var i: u32 = 0; i < tpl->size(); ++i {
                var unsafe *p = tpl->getParam(i)
                args.push(
                    unwrap!(self.store->generic_param(rep, i, p->isParameterPack())),
                )
            }
        }

        return self.store->record(rep, unsafe &args)
    }

    /// `rep` is the Null lang item (ForeignRegistry::nullable_lang).
    priv fn _is_nullable(self, rep: *Decl?) -> bool {
        if is_null_addr(self.reg) || rep == &null {
            return false
        }

        var *nd? = self.reg->nullable_lang()
        return nd != &null && NameLookup::representative(nd) == rep
    }

    /// Template argument list -> canonicals. False if any argument is
    /// neither a type nor an integer (a declaration, template or unfolded
    /// expression argument has no registry shape and makes the whole use
    /// opaque).
    priv fn _args(self,
                  list:       llvm::ArrayRef<clang::TemplateArgument>,
                  @inout out: [*Type]) -> bool {
        for var i: usize = 0; i < list.size(); ++i {
            var a = list[i]
            if a.getKind() == clang::TemplateArgument::Type {
                // A C++ FUNCTION type argument (`function_ref<bool(int)>`) is
                // the written `fn(i32) -> bool`, not the raw pointer: the
                // user spells that instance with `fn(...)` (TypeExport turns
                // it back into `R(A)`), and both must be one registry entry
                // or the imported parameter never accepts the written
                // argument (SC063E, G104b). `R(*)(A)` stays a raw `unsafe fn`.
                var at = a.getAsType().getCanonicalType()
                var unsafe *afp = llvm::dyn_cast<clang::FunctionProtoType>(
                    at.getTypePtr(),
                )

                if afp != &null {
                    var fparams: [*Type]
                    for var j: u32 = 0; j < afp->getNumParams(); ++j {
                        fparams.push(unwrap!(self._map_or_opaque(afp->getParamType(j))))
                    }

                    out.push(
                        self.store->func(
                            &fparams,
                            &null,
                            self._map_or_opaque(afp->getReturnType()),
                            false,
                            &null,
                            false,
                        ),
                    )

                    continue
                }

                out.push(unwrap!(self._map_or_opaque(a.getAsType())))
                continue
            }

            if a.getKind() == clang::TemplateArgument::Pack {
                if !self._args(a.pack_elements(), &out) {
                    return false
                }

                continue
            }

            // `array<int, 4>`, `SmallVectorTemplateBase<T, true>`: the exact
            // integer, the same canonical value argument a Kairo `<4>` folds
            // to (CanonicalTypeStore::value_arg), so the instance a header
            // names and the one the user spells are one registry entry. The
            // parameter's type is not part of the identity on either side;
            // TypeExport recovers it from the template when it spells one.
            if a.getKind() == clang::TemplateArgument::Integral {
                var *va? = self.integral(a.getAsIntegral())
                if va == &null {
                    return false
                }

                out.push(va)
                continue
            }

            // `basic_json<std::map, std::vector, ...>` (nlohmann's `json`): a
            // template-template argument. Refusing it made the whole
            // specialization opaque, and an opaque is keyed by the SPELLING
            // it was reached through, so `nl::json`, `api::Json` (an alias of
            // it) and a return type printed three ways were three types that
            // did not convert, and none could be looked into.
            // The argument's identity is the template it names, so it is an
            // opaque keyed by that template's qualified name: no type is
            // spelled that way, so it can collide with nothing. The fill
            // finds the exact specialization through note_spec, never by
            // exporting this argument back.
            if a.getKind() == clang::TemplateArgument::Template {
                var unsafe *td = a.getAsTemplate().getAsTemplateDecl()
                if td == &null || llvm::isa<clang::TemplateTemplateParmDecl>(td) {
                    return false
                }

                var unsafe *ctd = llvm::dyn_cast<clang::NamedDecl>(
                    td->getCanonicalDecl(),
                )

                if ctd == &null {
                    return false
                }

                out.push(
                    self.store->opaque(
                        TypeImport::opaque_key(
                            TypeImport::qualified_name(self.cctx, ctd),
                        ),
                    ),
                )

                continue
            }

            return false // Declaration / Expression / pack of templates: no canonical shape yet.
        }

        return true
    }

    /// Record `kt`, a fill's template argument, against `ct`, the clang
    /// type TypeExport spelled it as, for _ptr_args. Every pointer level is
    /// recorded, so `vector<*Node>`'s iterator, `__wrap_iter<Node**>`, reads
    /// its `Node*&` back as `*Node&` in its own fill too; so is every pointer
    /// inside an instance argument, so `vector<vector<*Node>>`'s members
    /// name the inner `vector<*Node>` and not a `vector<unsafe *Node>`.
    /// Anything else is left to the ordinary mapping, which already round
    /// trips it.
    fn note_pointer_arg(self, kt: *Type, ct: clang::QualType) {
        self._note_arg(kt, ct, 0)
    }

    priv fn _note_arg(self, kt: *Type?, ct: clang::QualType, depth: usize) {
        if kt == &null || ct.isNull() || depth > 16 {
            return
        }

        var        *ku? = canon_unqual(kt)
        var unsafe *cu  = ct.getCanonicalType().getTypePtr()
        // `T?` is `Null<T>` to C++ (TypeExport::_nullable): its one
        // argument is T, so `*Node?` keeps `*Node` inside.
        var *kn? = dyn_cast_if_present<NullableType>(ku)
        if kn != &null {
            var unsafe *ns = llvm::dyn_cast_or_null<clang::ClassTemplateSpecializationDecl>(
                cu->getAsCXXRecordDecl(),
            )

            if ns == &null {
                return
            }

            var nargs = ns->getTemplateArgs().asArray()
            if nargs.size() != 1 || nargs[0].getKind() != clang::TemplateArgument::Type {
                return
            }

            self._note_arg(kn->inner, nargs[0].getAsType(), depth + 1)
            return
        }

        // Any builtin claims its canonical type, not only usize/isize: in
        // `DenseMap<u64, usize>` both arguments are `unsigned long`, and a
        // usize that was the only claimant made the KEY come back usize too.
        // A second claimant with another Kairo type nulls the entry.
        var *kb? = dyn_cast_if_present<BuiltinType>(ku)
        if kb != &null {
            if !cu->isBuiltinType() {
                return
            }

            var ie = self._int_args.find(cu as usize as u64)
            if ie == self._int_args.end() {
                self._int_args.try_emplace(cu as usize as u64, ku)
            } else if ie->second != ku {
                ie->second = &null
            }

            return
        }

        var unsafe *cp = llvm::dyn_cast<clang::PointerType>(cu)
        if cp != &null {
            if !isa_and_present<PointerType>(ku) {
                return
            }

            if cp->getPointeeType()->isFunctionType() { // `fn(...)` is not a pointer to Kairo.
                return
            }

            self._ptr_args.try_emplace(cu as usize as u64, unwrap!(ku))
            self._note_arg(
                cast<PointerType>(unwrap!(ku))->pointee,
                cp->getPointeeType(),
                depth + 1,
            )

            return
        }

        // An instance argument: its arguments against the specialization's,
        // position by position. A pack is flat on the Kairo side and nested
        // on clang's, so the counts differ and nothing is recorded: the
        // ordinary mapping applies.
        var *rk? = dyn_cast_if_present<RecordType>(ku)
        var unsafe *spec = llvm::dyn_cast_or_null<clang::ClassTemplateSpecializationDecl>(
            cu->getAsCXXRecordDecl(),
        )

        if rk == &null || spec == &null {
            return
        }

        var cargs = spec->getTemplateArgs().asArray()
        if cargs.size() != rk->args.size() {
            return
        }

        for var i: usize = 0; i < cargs.size(); ++i {
            if cargs[i].getKind() != clang::TemplateArgument::Type {
                continue
            }

            self._note_arg(*rk->args.get(i), cargs[i].getAsType(), depth + 1)
        }
    }

    static fn is_ptr_int(b: *BuiltinType) -> bool {
        return b->builtin == BuiltinKind::USize || b->builtin == BuiltinKind::ISize
    }

    /// `t` holds a Kairo pointer or usize/isize: is one, or is an instance
    /// with one among its arguments (the args note_pointer_arg has anything
    /// to record for).
    static fn has_pointer_arg(t: *Type) -> bool {
        var *u? = canon_unqual(t)
        if u == &null {
            return false
        }

        var *ub? = dyn_cast<BuiltinType>(u)
        if ub != &null && TypeImport::is_ptr_int(ub) {
            return true
        }

        if isa<PointerType>(u) {
            return true
        }

        if isa<NullableType>(u) {
            return TypeImport::has_pointer_arg(cast<NullableType>(u)->inner)
        }

        var *rk? = dyn_cast<RecordType>(u)
        if rk == &null {
            return false
        }

        for var i: usize = 0; i < rk->args.size(); ++i {
            if TypeImport::has_pointer_arg(*rk->args.get(i)) {
                return true
            }
        }

        return false
    }

    /// A C++ integer template argument (or a non-type parameter's default)
    /// as the canonical value argument, or null for one past 64 bits of
    /// magnitude (`__int128`), which value_arg cannot hold.
    fn integral(self, v: llvm::APSInt) -> *Type? {
        var c = TypeImport::int_const(v)
        if !c.ok {
            return &null
        }

        return self.store->value_arg(c.neg, c.mag)
    }

    /// `v` as sign and magnitude; not `ok` when the magnitude needs more
    /// than 64 bits.
    pub static fn int_const(v: llvm::APSInt) -> IntConst {
        var c = IntConst{}
        c.neg = v.isSigned() && v.isNegative()
        if c.neg {
            var m = v.abs()
            if m.getActiveBits() > 64 {
                return c
            }

            c.mag = m.getZExtValue()
        } else {
            if v.getActiveBits() > 64 {
                return c
            }

            c.mag = v.getZExtValue()
        }

        c.ok = true
        return c
    }

    /// The Kairo decl a clang decl was imported as. Through the canonical
    /// decl's USR, so redeclarations and instances of one entity agree.
    priv fn _decl_for(self, d: unsafe *const clang::Decl) -> *Decl? {
        if d == &null {
            return &null
        }

        var usr = TypeImport::usr_of(d->getCanonicalDecl())
        if usr.empty() {
            return &null
        }

        // A variant fill's own members first (DeclImport::_fill_usr, a VariantFill).
        if self.fill_usr != &null {
            var it = self.fill_usr->find((usr).str())
            if it != self.fill_usr->end() {
                return it->second
            }
        }

        return self.reg->find((usr).str())
    }

    /// The value parameter an array extent names, or null for any other
    /// extent. The owner comes from the depth table, not the parameter's
    /// decl: clang uniques a canonical dependent array by the extent's
    /// (depth, index), so the decl may belong to another template whose
    /// signature has the same shape.
    priv fn _extent_param(self, e: unsafe *clang::Expr) -> *Type? {
        if e == &null {
            return &null
        }

        var unsafe *dr = llvm::dyn_cast<clang::DeclRefExpr>(
            e->IgnoreParenImpCasts(),
        )

        if dr == &null {
            return &null
        }

        var unsafe *nt = llvm::dyn_cast<clang::NonTypeTemplateParmDecl>(
            dr->getDecl(),
        )

        if nt == &null || nt->isParameterPack() {
            return &null
        }

        if (nt->getDepth() as usize) >= self.tpl_owners.size() {
            return &null
        }

        var *owner? = NameLookup::representative(
            self.tpl_owners[nt->getDepth() as usize],
        )

        if owner == &null {
            return &null
        }

        return self.store->generic_param(owner, nt->getIndex(), false)
    }

    /// The Kairo decl that DECLARES a template parameter: the templated
    /// decl (class/function/alias) that owns the parameter list.
    priv fn _owner_of_param(self, pd: unsafe *const clang::TemplateTypeParmDecl) -> *Decl? {
        var unsafe *dc = pd->getDeclContext()
        // DeclContext is not in the Decl isa hierarchy; clang's explicit
        // cross-cast is the only correct one.
        var unsafe *owner = clang::Decl::castFromDeclContext(dc)
        if owner == &null {
            return &null
        }

        // The context is the TEMPLATED decl (the CXXRecordDecl / FunctionDecl);
        // its USR is what DeclImport registered.
        var *kd? = self._decl_for(owner)
        if kd == &null {
            return &null
        }

        return NameLookup::representative(kd)
    }

    /// The clang integer the target spells a Kairo integer of `bits` and sign
    /// with, the one TypeExport maps it to and is_int_alias measures against.
    /// 64 bits is the target's int64_t / uint64_t (Int64Type): width alone
    /// would say `long` on Darwin, whose int64_t is `long long`, and a u64
    /// would not convert to a `long` element there. Other widths are the
    /// target's integer of that width. Null where the target has none.
    pub static fn natural_int(cctx: unsafe *clang::ASTContext,
                              bits: u32,
                              sgn:  u32) -> clang::QualType {
        if bits == 64 {
            // getFromTargetType is private to ASTContext: pick the field by hand.
            var ll = cctx->getTargetInfo().getInt64Type() == clang::TargetInfo::SignedLongLong
            if ll {
                return clang::QualType::getFromOpaquePtr(
                    (if (sgn != 0) => (cctx->LongLongTy)
                     else => cctx->UnsignedLongLongTy).getAsOpaquePtr(),
                )
            }

            return clang::QualType::getFromOpaquePtr(
                (if (sgn != 0) => (cctx->LongTy) else => cctx->UnsignedLongTy).getAsOpaquePtr(),
            )
        }

        return cctx->getIntTypeForBitwidth(bits, sgn)
    }

    /// Whether `qt` (through a reference) is a C integer that is NOT the one
    /// the target spells its width with: _builtin maps by width alone, so on
    /// LLP64 `long` and `int` are both i32 and on LP64 `long long` and `long`
    /// are both i64. The natural one is natural_int's, the type TypeExport
    /// spells the Kairo type back as. An argument binding an alias exactly is, to C++,
    /// an integral conversion, so a tie prefers the natural parameter.
    /// usize/isize typedefs are their own Kairo types and never aliases.
    fn is_int_alias(self, qt: clang::QualType) -> bool {
        if self._pointer_sized(qt.getNonReferenceType()) != &null {
            return false
        }

        return TypeImport::int_alias_in(self.cctx, qt)
    }

    /// is_int_alias without its usize/isize typedef test, so a caller with
    /// no importer asks it of a builtin type (a C macro literal's rank).
    /// Reads `cctx` only; getTypeSize memoizes in it, so the caller holds
    /// the set's sema_lock().
    pub static fn int_alias_in(cctx: unsafe *clang::ASTContext, qt: clang::QualType) -> bool {
        var c = qt.getNonReferenceType().getCanonicalType().getUnqualifiedType()
        var unsafe *bt = c->getAs<clang::BuiltinType>()
        if bt == &null || !bt->isInteger() {
            return false
        }

        // Bool and the character types map to their own Kairo types, not an integer.
        if bt->getKind() == clang::BuiltinType::Bool
            || bt->getKind() == clang::BuiltinType::Char32 {
            return false
        }

        if TypeImport::_c_character(bt) != BuiltinKind::COUNT {
            return false
        }

        var bits     = (cctx->getTypeSize(c) as u32)
        var sgn: u32 = if (bt->isSignedInteger()) => (1) else => 0
        var nat      = TypeImport::natural_int(cctx, bits, sgn)
        if nat.isNull() {
            return false
        }

        return nat.getCanonicalType() != c
    }

    /// Whether `qt` (through a reference) is `long double` where it is
    /// binary64: it imports as f64 (_long_double_is_f64), as `double` does,
    /// and an f64 argument binding it is, to C++, a floating conversion,
    /// so a tie prefers the `double` parameter (`std::sqrt(x)` on arm64
    /// Darwin and Windows).
    fn is_float_alias(self, qt: clang::QualType) -> bool {
        var c = qt.getNonReferenceType().getCanonicalType().getUnqualifiedType()
        var unsafe *bt = c->getAs<clang::BuiltinType>()
        return bt != &null
            && bt->getKind() == clang::BuiltinType::LongDouble
            && self._long_double_is_f64(bt)
    }

    /// `long double` (`bt`) is binary64 on this target, so it imports as f64.
    priv fn _long_double_is_f64(self, bt: unsafe *const clang::BuiltinType) -> bool {
        return self.cctx->getTypeSize(clang::QualType(bt, 0)) == 64
    }

    /// Whether `qt` is a pointer, or a non-const lvalue reference, to a C
    /// integer alias (is_int_alias), or a function pointer over one
    /// (_is_alias_fn). Kairo's integer is the target's natural
    /// one, so the argument's C++ type is `unsigned int*` where the
    /// parameter wants `unsigned long*` (i686 `pthread_t*`, any LLP64
    /// `unsigned long*`): equal widths, but C++ converts no pointer between
    /// them (CL001E). EmitIR casts such an argument to the parameter's own
    /// spelling (ParamDecl::cxx_alias_ptr). A const reference binds through
    /// a conversion and needs no cast.
    fn is_alias_indirect(self, qt: clang::QualType) -> bool {
        // A vector's Kairo spelling (the lane type, the under-aligned record) is
        // never the header's, so a pointer to one is cast as an alias's is.
        // A pointer to a C array likewise: Kairo's `*[T; N]` points at the
        // array's record (Speller::type_specifier), layout-identical.
        var unsafe *pt = qt->getAs<clang::PointerType>()
        if pt != &null {
            return self.is_int_alias(pt->getPointeeType())
                || TypeImport::_is_vector(pt->getPointeeType())
                || pt->getPointeeType()->isConstantArrayType()
                || self._is_alias_fn(pt->getPointeeType())
        }

        var unsafe *lr = qt->getAs<clang::LValueReferenceType>()
        if lr != &null && !lr->getPointeeType().isConstQualified() {
            return self.is_int_alias(lr->getPointeeType())
                || TypeImport::_is_vector(lr->getPointeeType())
        }

        return false
    }

    /// `qt` is a function type Kairo spells otherwise: a parameter or the
    /// result is an alias (`DWORD (*)(LPVOID)`), or it is `noexcept`, which
    /// a raw `unsafe fn` never says. C++ then converts no Kairo function
    /// pointer to it.
    priv fn _is_alias_fn(self, qt: clang::QualType) -> bool {
        var unsafe *f = qt->getAs<clang::FunctionProtoType>()
        if f == &null || qt->isDependentType() {
            return false
        }

        if TypeImport::_says_noexcept(f) {
            return true
        }

        if self.spelled_otherwise(f->getReturnType()) {
            return true
        }

        for var i: u32 = 0; i < f->getNumParams(); ++i {
            if self.spelled_otherwise(f->getParamType(i)) {
                return true
            }
        }

        return false
    }

    /// The C++ spelling of `qt`'s Kairo type names another C type than `qt`.
    fn spelled_otherwise(self, qt: clang::QualType) -> bool {
        return self.is_int_alias(qt) || self.is_float_alias(qt) || self.is_alias_indirect(qt)
    }

    priv static fn _is_vector(qt: clang::QualType) -> bool {
        return !qt.isNull() && llvm::isa<clang::VectorType>(qt.getCanonicalType().getTypePtr())
    }

    /// # builtins

    /// The Kairo type of C++'s character types without a keyword: `char`
    /// (Char_S or Char_U by the target's signedness), `wchar_t` (likewise),
    /// `char16_t`, `char8_t`. COUNT for every other kind.
    priv static fn _c_character(bt: unsafe *const clang::BuiltinType) -> BuiltinKind {
        var k = bt->getKind()
        if k == clang::BuiltinType::Char_S || k == clang::BuiltinType::Char_U {
            return BuiltinKind::CChar
        }

        if k == clang::BuiltinType::WChar_S || k == clang::BuiltinType::WChar_U {
            return BuiltinKind::CWChar
        }

        if k == clang::BuiltinType::Char16 {
            return BuiltinKind::CChar16
        }

        if k == clang::BuiltinType::Char8 {
            return BuiltinKind::CChar8
        }

        return BuiltinKind::COUNT
    }

    priv fn _builtin(self, bt: unsafe *const clang::BuiltinType) -> *Type? {
        var k = bt->getKind()
        if k == clang::BuiltinType::Void {
            return self.store->builtin(BuiltinKind::Void)
        }

        if k == clang::BuiltinType::Bool {
            return self.store->builtin(BuiltinKind::Bool)
        }

        if k == clang::BuiltinType::NullPtr { // opaque; `&null` is its value
            return self.store->nullptr_t()
        }

        if k == clang::BuiltinType::Char32 {
            return self.store->builtin(BuiltinKind::Char)
        }

        // Plain `char` (Char_S or Char_U by the target's signedness) is its
        // own type, not i8/u8: `const char*` binds only `const char*`, and
        // f(char) / f(signed char) / f(unsigned char) are three overloads.
        // wchar_t, char16_t and char8_t likewise. Before isInteger,
        // which clang answers true for all four.
        var ck = TypeImport::_c_character(bt)
        if ck != BuiltinKind::COUNT {
            return self.store->builtin(ck)
        }

        if k == clang::BuiltinType::Float {
            return self.store->builtin(BuiltinKind::F32)
        }

        if k == clang::BuiltinType::Double {
            return self.store->builtin(BuiltinKind::F64)
        }

        if k == clang::BuiltinType::Half {
            return self.store->builtin(BuiltinKind::F16)
        }

        if k == clang::BuiltinType::Float16 {
            return self.store->builtin(BuiltinKind::F16)
        }

        if k == clang::BuiltinType::BFloat16 {
            return self.store->builtin(BuiltinKind::BF16)
        }

        if k == clang::BuiltinType::Float128 {
            return self.store->builtin(BuiltinKind::F128)
        }

        if k == clang::BuiltinType::LongDouble {
            var bits = self.cctx->getTypeSize(clang::QualType(bt, 0))
            if self._long_double_is_f64(bt) {
                return self.store->builtin(BuiltinKind::F64)
            }

            // i386 stores x87 extended in 12 bytes, x86_64 in 16: without the
            // 96 case `long double` imported opaque on i686 and every f80 call
            // into C (fmt_buf.k's kairo_rt_fmt_f80) failed overload.
            if bits == 96 || bits == 128 {
                // x86: 80-bit extended padded to 12 or 16 bytes. PPC double-double
                // and true binary128 also report 128; ask the format.
                var *fmt = &self.cctx->getFloatTypeSemantics(
                    clang::QualType(bt, 0),
                )

                if fmt == &llvm::APFloat::x87DoubleExtended() {
                    return self.store->builtin(BuiltinKind::F80)
                }

                if fmt == &llvm::APFloat::IEEEquad() {
                    return self.store->builtin(BuiltinKind::F128)
                }

                return &null // PPC double-double: opaque.
            }

            return &null
        }

        if bt->isInteger() {
            var k = builtin_int_of(
                self.cctx->getTypeSize(clang::QualType(bt, 0)),
                bt->isSignedInteger(),
            )

            if k != BuiltinKind::COUNT {
                return self.store->builtin(k)
            }

            return &null
        }

        return &null // vector/OpenCL/ObjC kinds: opaque.
    }
}
