/// --- The Kairo Project --------------------------- Native/ClangDiag.k --- ///
///
///   Questions about a clang::Diagnostic's arguments: an argument is a raw
///   u64 whose meaning depends on its kind (ak_nameddecl holds a
///   NamedDecl*).
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "clang/AST/ASTContext.h"
ffi "c++" import "clang/AST/Decl.h"
ffi "c++" import "clang/AST/DeclCXX.h"
ffi "c++" import "clang/AST/DeclTemplate.h"
ffi "c++" import "clang/Basic/Diagnostic.h"
ffi "c++" import "clang/Basic/DiagnosticIDs.h"
ffi "c++" import "clang/Basic/DiagnosticOptions.h"
ffi "c++" import "clang/Basic/DiagnosticSema.h" // warn_return_value_udt
ffi "c++" import "llvm/ADT/STLExtras.h" // is_contained
ffi "c++" import "llvm/ADT/SmallVector.h"
ffi "c++" import "Native/Types.hh"

import Support::Ascii::find
import std
import std::c_char

/// Why a record can be copied only from a non-const lvalue: `rec` is the
/// record a diagnostic named, `ctor` the user-declared copy constructor
/// (`X(X&)`, C++ of a Kairo `@copy fn X(self, other: Self)`) that forces it,
/// and `field` the by-value field of `rec` (or of a record it holds) through
/// which `ctor`'s record is reached, null when `ctor` is `rec`'s own. All
/// null: no such record. For CopyFault::PrivateCtor `ctor` is the
/// constructor that is not public and `field` stays null.
pub struct MutableCopyCause {
    pub var rec:   unsafe *const clang::CXXRecordDecl      = &null
    pub var ctor:  unsafe *const clang::CXXConstructorDecl = &null
    pub var field: unsafe *const clang::FieldDecl          = &null
    /// CopyFault::Deleted only: what deletes `rec`'s copy.
    pub var deleted_by: CopyDeletedBy = CopyDeletedBy::Declared
}

/// What makes a record's copy from a const object deleted (copy_deleted).
pub enum CopyDeletedBy derives u8 {
    /// `= delete` on the copy constructor.
    Declared = 0,
    /// A user-declared move constructor or move assignment.
    Move,
    /// A base or field that cannot be copied.
    Member,
}

/// What clang_diag_copy_fault looks for in a record.
pub enum CopyFault derives u8 {
    /// Copies only from a non-const lvalue (`X(X&)`, mutable_copy_ctor).
    NonConstSource = 0,
    /// Has no copy from a const object at all: the copy constructor is
    /// deleted, or implicitly deleted by a user-declared move.
    Deleted,
    /// Declares a constructor that is not public (C++ of a Kairo `priv fn
    /// X(self, ...)`), which a library template cannot call.
    PrivateCtor,
}

module detail {
    /// How far the search follows bases and fields of a record, and how far
    /// it follows template arguments of a type. A record nested deeper than
    /// this is not explained; nothing else depends on the limits.
    eval MUTABLE_COPY_RECORD_DEPTH: u32 = 8
    eval MUTABLE_COPY_TYPE_DEPTH:   u32 = 6

    /// The mutable copy constructor of the record `t` holds by value
    /// (through arrays), for mutable_copy_ctor's walk of bases and fields.
    fn mutable_copy_through(t_in:  clang::QualType,
                            depth: u32) -> unsafe *const clang::CXXConstructorDecl {
        var        t   = t_in.getCanonicalType()
        var unsafe *at = llvm::dyn_cast<clang::ArrayType>(t.getTypePtr())
        while at != &null {
            t  = at->getElementType().getCanonicalType()
            at = llvm::dyn_cast<clang::ArrayType>(t.getTypePtr())
        }

        var unsafe *frd = t->getAsCXXRecordDecl()
        var inner: unsafe *const clang::FieldDecl = &null
        return if frd == &null => &null else => mutable_copy_ctor(frd, unsafe &inner, depth + 1)
    }

    /// The copy constructor that makes `rd_in` copy only from a non-const
    /// lvalue: its own user-declared `X(X&)` when it declares no copy that
    /// takes a const source and no move, or, when it declares no copy or
    /// move at all, that of a base or by-value field (C++ then makes the
    /// implicit copy `X(X&)` and defines the implicit move as deleted, so
    /// neither a const object nor an rvalue has a constructor). `via`
    /// receives the first field on that path.
    pub fn mutable_copy_ctor(rd_in: unsafe *const clang::CXXRecordDecl,
                             via:   unsafe *unsafe *const clang::FieldDecl,
                             depth: u32) -> unsafe *const clang::CXXConstructorDecl {
        if rd_in == &null || depth > MUTABLE_COPY_RECORD_DEPTH {
            return &null
        }

        var unsafe *rd = rd_in->getDefinition()
        if rd == &null || rd->isUnion() || rd->isLambda() {
            return &null
        }

        if rd->hasUserDeclaredMoveConstructor() {
            return &null
        }

        if rd->hasUserDeclaredCopyConstructor() {
            var nc: unsafe *const clang::CXXConstructorDecl = &null
            for c in rd->ctors() {
                var q: u32 = 0
                if c->isImplicit() || c->isDeleted() || !c->isCopyConstructor(&q) {
                    continue
                }

                if ((q as u64) & (clang::Qualifiers::Const as u64)) != 0 {
                    return &null
                }

                if nc == &null {
                    nc = c
                }
            }

            return nc
        }

        for b in rd->bases() {
            var unsafe *c = mutable_copy_through(b.getType(), depth)
            if c != &null {
                return c
            }
        }

        for f in rd->fields() {
            if f->getType()->isReferenceType() {
                continue
            }

            var unsafe *c = mutable_copy_through(f->getType(), depth)
            if c != &null {
                if via != &null && *via == &null {
                    *via = f
                }

                return c
            }
        }

        return &null
    }

    /// `rd_in` has no copy from a const object: a copy constructor from
    /// `const X&` that is deleted, or none, with the implicit one deleted by
    /// a user-declared move or defined as deleted for a base or field.
    /// `by` receives which.
    pub fn copy_deleted(rd_in: unsafe *const clang::CXXRecordDecl,
                        by:    unsafe *CopyDeletedBy) -> bool {
        if rd_in == &null {
            return false
        }

        var unsafe *rd = rd_in->getDefinition()
        if rd == &null || rd->isUnion() || rd->isLambda() {
            return false
        }

        for c in rd->ctors() {
            var q: u32 = 0
            if !c->isCopyConstructor(&q) || ((q as u64) & (clang::Qualifiers::Const as u64)) == 0 {
                continue
            }

            if !c->isDeleted() {
                return false
            }

            if !c->isImplicit() && !c->isDefaulted() {
                *by = CopyDeletedBy::Declared
            } else if rd->hasUserDeclaredMoveConstructor() || rd->hasUserDeclaredMoveAssignment() {
                *by = CopyDeletedBy::Move
            } else {
                *by = CopyDeletedBy::Member
            }

            return true
        }

        // An `X(X&)` only is CopyFault::NonConstSource's, not this.
        if rd->hasUserDeclaredCopyConstructor() {
            return false
        }

        if rd->hasUserDeclaredMoveConstructor() || rd->hasUserDeclaredMoveAssignment() {
            *by = CopyDeletedBy::Move
            return true
        }

        *by = CopyDeletedBy::Member
        return rd->needsImplicitCopyConstructor() && rd->defaultedCopyConstructorIsDeleted()
    }

    /// The first constructor `rd_in` declares that is not public, or null.
    /// Implicit and deleted ones are skipped: no source declares them.
    pub fn private_ctor(rd_in: unsafe *const clang::CXXRecordDecl) -> unsafe *const clang::CXXConstructorDecl {
        if rd_in == &null {
            return &null
        }

        var unsafe *rd = rd_in->getDefinition()
        if rd == &null {
            return &null
        }

        for c in rd->ctors() {
            if c->isImplicit() || c->isDeleted() || c->getAccess() == clang::AS_public {
                continue
            }

            return c
        }

        return &null
    }

    /// Fills `out` when `rd` itself has the fault `kind`.
    pub fn fault_of_record(rd:         unsafe *const clang::CXXRecordDecl,
                           @inout out: MutableCopyCause,
                           kind:       CopyFault) -> bool {
        if kind == CopyFault::PrivateCtor {
            var unsafe *pc = private_ctor(rd)
            if pc == &null {
                return false
            }

            out.rec  = rd
            out.ctor = pc
            return true
        }

        if kind == CopyFault::Deleted {
            var by = CopyDeletedBy::Declared
            if !copy_deleted(rd, unsafe &by) {
                return false
            }

            out.rec        = rd
            out.deleted_by = by
            return true
        }

        var via: unsafe *const clang::FieldDecl = &null
        var unsafe *c = mutable_copy_ctor(rd, unsafe &via, 0)
        if c == &null {
            return false
        }

        out.rec   = rd
        out.ctor  = c
        out.field = via
        return true
    }

    pub fn fault_in_args(al:         unsafe *const clang::TemplateArgumentList,
                         @inout out: MutableCopyCause,
                         kind:       CopyFault,
                         depth:      u32) {
        if al == &null {
            return
        }

        for a in al->asArray() {
            if out.rec != &null {
                return
            }

            if a.getKind() == clang::TemplateArgument::Type {
                fault_in_type(a.getAsType(), &out, kind, depth + 1)
            }

            if a.getKind() == clang::TemplateArgument::Pack {
                for p in a.pack_elements() {
                    if p.getKind() == clang::TemplateArgument::Type {
                        fault_in_type(p.getAsType(), &out, kind, depth + 1)
                    }
                }
            }
        }
    }

    /// `t_in` through references, pointers, arrays and qualifiers; a record
    /// with the fault `kind` is the answer, a template specialization is
    /// searched through its type arguments (`allocator<X>`).
    pub fn fault_in_type(t_in:       clang::QualType,
                         @inout out: MutableCopyCause,
                         kind:       CopyFault,
                         depth:      u32) {
        if t_in.isNull() || out.rec != &null || depth > MUTABLE_COPY_TYPE_DEPTH {
            return
        }

        var t = t_in.getCanonicalType()
        loop {
            var unsafe *r = llvm::dyn_cast<clang::ReferenceType>(t.getTypePtr())
            if r != &null {
                t = r->getPointeeType().getCanonicalType()
                continue
            }

            var unsafe *p = llvm::dyn_cast<clang::PointerType>(t.getTypePtr())
            if p != &null {
                t = p->getPointeeType().getCanonicalType()
                continue
            }

            var unsafe *a = llvm::dyn_cast<clang::ArrayType>(t.getTypePtr())
            if a != &null {
                t = a->getElementType().getCanonicalType()
                continue
            }

            break
        }

        var unsafe *rd = t->getAsCXXRecordDecl()
        if rd == &null {
            return
        }

        if fault_of_record(rd, &out, kind) {
            return
        }

        var unsafe *cs = llvm::dyn_cast<clang::ClassTemplateSpecializationDecl>(
            rd,
        )

        if cs != &null {
            fault_in_args(unsafe &cs->getTemplateArgs(), &out, kind, depth)
        }
    }
}

/// The first record among `info`'s arguments that copies only from a
/// non-const lvalue (MutableCopyCause): a type argument, or the type
/// arguments of a specialization a declaration argument is or belongs to
/// (`'std::vector<X>::push_back'`, `'construct<X, const X &>'`). Read off the
/// real C++ classes the TU is compiled with, so the cause is exact; whether
/// the record is a Kairo one is the caller's question (where `ctor` is).
pub fn clang_diag_mutable_copy(const info: clang::Diagnostic) -> MutableCopyCause {
    return clang_diag_copy_fault(info, CopyFault::NonConstSource)
}

/// The first record among `info`'s arguments with the fault `kind`, found
/// as clang_diag_mutable_copy finds one.
pub fn clang_diag_copy_fault(const info: clang::Diagnostic, kind: CopyFault) -> MutableCopyCause {
    var   out     = MutableCopyCause()
    const n:  u32 = info.getNumArgs()
    for var i: u32 = 0; i < n && out.rec == &null; ++i {
        const k = info.getArgKind(i)
        if k == clang::DiagnosticsEngine::ak_qualtype {
            detail::fault_in_type(
                clang::QualType::getFromOpaquePtr(
                    unsafe (info.getRawArg(i) as unsafe *void),
                ),
                &out,
                kind,
                0,
            )

            continue
        }

        if k != clang::DiagnosticsEngine::ak_nameddecl {
            continue
        }

        var unsafe *d = unsafe (info.getRawArg(i) as unsafe *const clang::NamedDecl)
        if d == &null {
            continue
        }

        var unsafe *fd = llvm::dyn_cast<clang::FunctionDecl>(d)
        if fd != &null {
            detail::fault_in_args(
                fd->getTemplateSpecializationArgs(),
                &out,
                kind,
                0,
            )

            if out.rec == &null {
                var unsafe *md = llvm::dyn_cast<clang::CXXMethodDecl>(fd)
                if md != &null {
                    var unsafe *p = md->getParent()
                    var unsafe *cs = llvm::dyn_cast<clang::ClassTemplateSpecializationDecl>(
                        p,
                    )

                    if cs != &null {
                        detail::fault_in_args(
                            unsafe &cs->getTemplateArgs(),
                            &out,
                            kind,
                            0,
                        )
                    } else {
                        detail::fault_of_record(p, &out, kind)
                    }
                }
            }

            continue
        }

        var unsafe *td = llvm::dyn_cast<clang::TypeDecl>(d)
        if td != &null {
            var unsafe *rd = llvm::dyn_cast<clang::CXXRecordDecl>(td)
            if rd != &null {
                var unsafe *cs = llvm::dyn_cast<clang::ClassTemplateSpecializationDecl>(
                    rd,
                )

                if cs != &null {
                    detail::fault_in_args(
                        unsafe &cs->getTemplateArgs(),
                        &out,
                        kind,
                        0,
                    )
                }

                if out.rec == &null {
                    detail::fault_of_record(rd, &out, kind)
                }
            }
        }
    }

    return out
}

/// `rd` has a `copy` method a const object can call with no arguments
/// (Kairo's `fn copy(const self) -> Self`), so `.copy()` makes the copy
/// its copy constructor cannot. `ext_scope` names the companion struct
/// beside `rd` that holds the members of `rd`'s `extend` blocks.
pub fn clang_record_copies_itself(rd:              unsafe *const clang::CXXRecordDecl,
                                  const ext_scope: string) -> bool {
    var def: unsafe *const clang::CXXRecordDecl = &null
    if rd != &null {
        def = rd->getDefinition()
    }

    if def == &null {
        return false
    }

    for m in def->methods() {
        if m->isStatic() || m->isDeleted() || !m->isConst() || m->getMinRequiredArguments() != 0 {
            continue
        }

        if m->getIdentifier() != &null && m->getName() == llvm::StringRef("copy") {
            return true
        }
    }

    // a copy from an `extend` block (string's is one) is a static member of
    // the companion struct, receiver first as `const X*`
    var unsafe *dc   = def->getDeclContext()->getRedeclContext()
    var        *a    = &def->getASTContext()
    var unsafe *want = def->getCanonicalDecl()
    var res = dc->lookup(
        clang::DeclarationName(unsafe &a->Idents.get(kairo::sref(ext_scope))),
    )

    for r in res {
        var unsafe *ext = llvm::dyn_cast<clang::CXXRecordDecl>(r)
        if ext == &null || ext->getDefinition() == &null {
            continue
        }

        for m in ext->getDefinition()->methods() {
            if !m->isStatic() || m->isDeleted() || m->getMinRequiredArguments() != 1 {
                continue
            }

            if m->getIdentifier() == &null || m->getName() != llvm::StringRef("copy") {
                continue
            }

            var self_t = m->getParamDecl(0)->getType().getCanonicalType()->getPointeeType()
            if self_t.isNull() || !self_t.isConstQualified() {
                continue
            }

            var unsafe *srd = self_t->getAsCXXRecordDecl()
            if srd != &null && srd->getCanonicalDecl() == want {
                return true
            }
        }
    }

    return false
}

/// The record clang's text says a copy of it is deleted: X of "call to
/// implicitly-deleted copy constructor of 'X'" or "call to deleted
/// constructor of 'X'", also inside a candidate note's substitution
/// failure. "" for none.
pub fn clang_deleted_copy_of(const msg: string) -> string {
    var key = "deleted copy constructor of '"
    var p   = find(msg, key, 0)
    if p == usize::MAX {
        key = "call to deleted constructor of '"
        p   = find(msg, key, 0)
    }

    if p == usize::MAX {
        return ""
    }

    var a = p + key.size()
    var e = find(msg, "'", a)
    return if (e != usize::MAX && e > a) => (msg[a..e].copy()) else => ""
}

/// `said`, a record as clang's text names it, is the one whose qualified
/// name is `qual`. A specialization is named with its arguments,
/// `ns::Box<int>`.
pub fn clang_names_record(const said: string, const qual: string) -> bool {
    return said == qual || said.starts_with(f"{qual}<")
}

/// The index of the first parameter of `fd` that takes `rd` by value or by
/// reference, or u32::MAX for none.
pub fn clang_param_of_record(fd: unsafe *const clang::FunctionDecl,
                             rd: unsafe *const clang::CXXRecordDecl) -> u32 {
    if fd == &null || rd == &null {
        return u32::MAX
    }

    var unsafe *want     = rd->getCanonicalDecl()
    const      n:    u32 = fd->getNumParams()
    for var i: u32 = 0; i < n; ++i {
        var t = fd->getParamDecl(i)->getType().getNonReferenceType().getCanonicalType()
        var unsafe *prd = t->getAsCXXRecordDecl()
        if prd != &null && prd->getCanonicalDecl() == want {
            return i
        }
    }

    return u32::MAX
}

/// The first argument of `info` that is a function declaration (the
/// function an instantiation-context note names), or null.
pub fn clang_diag_function(const info: clang::Diagnostic) -> unsafe *const clang::FunctionDecl {
    const n: u32 = info.getNumArgs()
    for var i: u32 = 0; i < n; ++i {
        if info.getArgKind(i) != clang::DiagnosticsEngine::ak_nameddecl {
            continue
        }

        var unsafe *d = unsafe (info.getRawArg(i) as unsafe *const clang::NamedDecl)
        if d == &null {
            continue
        }

        var unsafe *fd = llvm::dyn_cast<clang::FunctionDecl>(d)
        if fd != &null {
            return fd
        }
    }

    return &null
}

/// The first parameter of `c` (a copy constructor's source).
pub fn clang_ctor_source(c: unsafe *const clang::CXXConstructorDecl) -> unsafe *const clang::ParmVarDecl {
    return if c == &null || c->getNumParams() == 0 => &null else => c->getParamDecl(0)
}

/// True when one of `info`'s arguments names a namespace. ClangDiagAdapter
/// drops clang's "'X' declared here" note about one that lies in a `.k`
/// file: every namespace there is a module namespace codegen wrote, with no
/// declaration the user could open.
pub fn clang_diag_names_namespace(const info: clang::Diagnostic) -> bool {
    const n: u32 = info.getNumArgs()
    for var i: u32 = 0; i < n; ++i {
        if info.getArgKind(i) != clang::DiagnosticsEngine::ak_nameddecl {
            continue
        }

        var unsafe *d = unsafe (info.getRawArg(i) as unsafe *const clang::NamedDecl)
        if d != &null && llvm::isa<clang::NamespaceDecl>(d) {
            return true
        }
    }

    return false
}

/// True for a warning clang shows only under a flag
pub fn clang_diag_off_by_default(const info: clang::Diagnostic) -> bool {
    var unsafe *de = info.getDiags()
    return de != &null
        && de->getDiagnosticIDs()->getDefaultMapping(
            info.getID(),
        ).getSeverity() == clang::diag::Severity::Ignored
}

/// True for a warning clang leaves out by default that no code of the command
/// line names (`-W C1120`, its group or one that holds it). -Wall, -Wextra and
/// -Wpedantic, by their codes too (C20, C354, C794), are about the C++ of the
/// build
pub fn clang_diag_not_asked(const info: clang::Diagnostic) -> bool {
    if !clang_diag_off_by_default(info) {
        return false
    }

    var unsafe *de    = info.getDiags()
    var        ids    = de->getDiagnosticIDs()
    var        *words = &de->getDiagnosticOptions().Warnings
    for var i: usize = 0; i < words->size(); ++i {
        var w = kairo::std::from_std_string<string>((*words)[i])
        if w == "all" || w == "extra" || w == "pedantic" || w.starts_with("no-") {
            continue
        }

        var group = llvm::SmallVector<clang::diag::kind, 8>()
        if !ids->getDiagnosticsInGroup(
            clang::diag::Flavor::WarningOrError,
            llvm::StringRef((*words)[i]),
            &group,
        )
            && llvm::is_contained(group, info.getID()) {
            return false
        }
    }

    return true
}

/// The warning options of the diagnostics in clang's group `group` and the
/// groups it holds: `unused` has `unused-variable` among them
pub fn clang_group_options(const group: string) -> [string] {
    var ids           = clang::DiagnosticIDs()
    var kind          = llvm::SmallVector<clang::diag::kind, 8>()
    var out: [string]
    if ids.getDiagnosticsInGroup(
        clang::diag::Flavor::WarningOrError,
        kairo::sref(group),
        &kind,
    ) {
        return out // no such group
    }

    for var i: usize = 0; i < kind.size(); ++i {
        out.push(
            kairo::std::from_std_string<string>(
                ids.getWarningOptionForDiag(kind[i]).str(),
            ),
        )
    }

    return out
}

/// True for -Wreturn-type-c-linkage about a record C receives as written: its
/// only C++ features are member initializers and member functions, which the
/// Itanium ABI passes over, or it is a carrier, an instance of the template
/// `floats` or `bytes`, which C++ passes as C passes the struct
/// (Speller::c_carrier). Any other template instance is a type C cannot name.
pub fn clang_diag_returns_c_record(const info:   clang::Diagnostic,
                                   const floats: string,
                                   const bytes:  string) -> bool {
    // a carrier is named before anything completes it
    var whole = info.getID() == (clang::diag::warn_return_value_udt as u32)
    if !whole && info.getID() != (clang::diag::warn_return_value_udt_incomplete as u32)
        || info.getNumArgs() < 2
        || info.getArgKind(1) != clang::DiagnosticsEngine::ak_qualtype {
        return false
    }

    var qt = clang::QualType::getFromOpaquePtr(
        unsafe (info.getRawArg(1) as unsafe *void),
    )

    var unsafe *rd = qt->getAsCXXRecordDecl()
    if rd == &null {
        return false
    }

    if llvm::isa<clang::ClassTemplateSpecializationDecl>(rd) {
        var nm = rd->getName()
        return nm == llvm::StringRef(
            unsafe (floats.data() as unsafe *const c_char),
            floats.size(),
        )
            || nm == llvm::StringRef(
                unsafe (bytes.data() as unsafe *const c_char),
                bytes.size(),
            )
    }

    return whole
        && rd->hasDefinition()
        && !rd->isEmpty()
        && rd->isStandardLayout()
        && rd->isTriviallyCopyable()
        && rd->getNumBases() == 0
        && !rd->hasPrivateFields()
        && !rd->hasUserDeclaredConstructor()
}
