/// --- The Kairo Project ------------------------- Native/ClangTarget.k --- ///
///
///   The target features a C or C++ function is built with, as its own
///   declaration states them (`__attribute__((target("avx2")))`), and
///   whether the backend must inline it: the vendor intrinsics are both.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "clang/AST/Attr.h"
ffi "c++" import "clang/AST/Decl.h"
ffi "c++" import "clang/AST/DeclTemplate.h"

/// The feature string of the target attribute on `decl` (a clang::Decl the
/// owning header set still holds; null is allowed) or any of its
/// redeclarations, as written (`avx2,fma`); "" without one. `always_inline`
/// says whether a redeclaration carries `always_inline`.
///
/// The caller holds the owning HeaderSet's sema_lock(), as for
/// clang_decl_purity: the redecls() walk reads chains another Sema thread
/// can be extending.
pub fn clang_decl_target(decl: unsafe *const void, @inout always_inline: bool) -> string {
    (always_inline) = false
    if decl == &null {
        return ""
    }

    var unsafe *d  = unsafe (decl as unsafe *const clang::Decl)
    var unsafe *ft = llvm::dyn_cast<clang::FunctionTemplateDecl>(d)
    if ft != &null {
        d = ft->getTemplatedDecl()
    }

    var unsafe *fd = llvm::dyn_cast_or_null<clang::FunctionDecl>(d)
    if fd == &null {
        return ""
    }

    var unsafe *chain = unsafe (fd as unsafe *const clang::Redeclarable<clang::FunctionDecl>)
    var        out    = ""
    for r in chain->redecls() {
        if r->hasAttr<clang::AlwaysInlineAttr>() {
            (always_inline) = true
        }

        var unsafe *ta = r->getAttr<clang::TargetAttr>()
        if ta != &null && out.is_empty() {
            var s = ta->getFeaturesStr()
            out = string::from_bytes_unchecked(
                unsafe ((s.data() as unsafe *const u8) as *const u8),
                s.size(),
            )
        }
    }

    return out
}
