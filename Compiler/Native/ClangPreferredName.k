/// --- The Kairo Project -------------------- Native/ClangPreferredName.k --- ///
///
///   The name a C++ library prefers for one specialization of a template:
///   libc++ marks `basic_string_view` with `preferred_name(string_view)`, and
///   clang's own type printer writes `string_view` for that specialization.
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
ffi "c++" import "clang/AST/Attr.h"
ffi "c++" import "clang/AST/Decl.h"
ffi "c++" import "clang/AST/DeclTemplate.h"

/// The path under `cxx` of the typedef a preferred_name attribute of
/// `spec`'s template names for `spec` itself (`std::string_view`, inline
/// namespaces left out), "" when the template has no attribute for this
/// specialization or the typedef is not in `std`. `spec` is a
/// clang::ClassTemplateSpecializationDecl the owning header set still holds.
///
/// The caller holds that set's sema_lock(), as an import does. A message
/// reads ForeignInstantiate::preferred_alias.
pub fn clang_preferred_alias(spec: unsafe *const void) -> string {
    if spec == &null {
        return ""
    }

    var unsafe *sd = unsafe (spec as unsafe *const clang::ClassTemplateSpecializationDecl)
    var unsafe *ct = sd->getSpecializedTemplate()
    if ct == &null {
        return ""
    }

    var unsafe *pat = ct->getTemplatedDecl()
    if pat == &null {
        return ""
    }

    // the first declaration may have no attribute: each one takes those of
    // the ones before it
    pat = pat->getMostRecentDecl()

    var unsafe *cctx = unsafe &sd->getASTContext()
    var        want  = (cctx->getCanonicalTagType(sd)).getAsOpaquePtr()
    for a in pat->specific_attrs<clang::PreferredNameAttr>() {
        var qt = a->getTypedefType()
        if qt.getCanonicalType().getAsOpaquePtr() != want {
            continue
        }

        var unsafe *tt = qt.getTypePtr()->getAs<clang::TypedefType>()
        if tt == &null {
            continue
        }

        var unsafe *td = tt->getDecl()
        var        nm  = td->getName()
        var out = string::from_bytes_unchecked(
            unsafe ((nm.data() as unsafe *const u8) as *const u8),
            nm.size(),
        )

        var unsafe *dc = td->getDeclContext()
        while dc != &null {
            var unsafe *ns = llvm::dyn_cast<clang::NamespaceDecl>(dc)
            if ns != &null && !ns->isInline() && !ns->isAnonymousNamespace() {
                var s = ns->getName()
                out = string::from_bytes_unchecked(
                    unsafe ((s.data() as unsafe *const u8) as *const u8),
                    s.size(),
                ) + "::" + out
            }

            dc = dc->getParent()
        }

        if out.starts_with("std::") {
            return out
        }
    }

    return ""
}
