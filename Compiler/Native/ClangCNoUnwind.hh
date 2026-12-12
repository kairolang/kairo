/// --- The Kairo Project ------------------- Native/ClangCNoUnwind.hh --- ///
///
///   Marks the C-linkage functions an imported header declares as nounwind.
///
///   Only glibc's headers say their functions don't throw (__THROW); musl's,
///   Darwin's, the BSDs' and the Windows SDKs' don't, and a call from a
///   noexcept Kairo frame to a may-throw callee gets an invoke with a
///   terminate pad and loses its tail call. A function a header declares
///   with C language linkage and no exception specification gets clang's
///   implicit nothrow attribute, the one -fexternc-nounwind would add. Not
///   the flag itself: it covers every extern "C" declaration of the TU, and
///   a Kairo `@unwind ffi "c" fn` must keep its unwind for Kairo callers.
///   A Kairo declaration sits in a .k file and is never marked; neither is
///   one that states `noexcept(false)` or has C++ linkage.
///
///   Applied where header text is parsed for the backend: the merged header
///   PCH (the attribute is written into it) and a codegen TU that reads
///   header sets as text. Each declaration is marked when it reaches the
///   consumer, before any Kairo body that calls it is parsed.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

#ifndef __KAIRO_NATIVE_CLANGCNOUNWIND_HH__
#define __KAIRO_NATIVE_CLANGCNOUNWIND_HH__

#include "clang/AST/ASTConsumer.h"
#include "clang/AST/ASTContext.h"
#include "clang/AST/Attr.h"
#include "clang/AST/Decl.h"
#include "clang/AST/DeclCXX.h"
#include "clang/AST/DeclGroup.h"
#include "clang/AST/Type.h"
#include "clang/Basic/SourceManager.h"
#include "clang/Frontend/MultiplexConsumer.h"

#include <memory>
#include <utility>
#include <vector>

namespace kairo {

/// Whether `loc` is in a header: a file that is neither a Kairo source (the
/// injected stream's declarations sit in their .k files) nor the main buffer.
inline bool c_nounwind_in_header(const clang::SourceManager &sm, clang::SourceLocation loc) {
    if (loc.isInvalid()) {
        return false;
    }

    clang::FileID fid = sm.getFileID(sm.getExpansionLoc(loc));
    if (fid.isInvalid() || fid == sm.getMainFileID()) {
        return false;
    }

    clang::OptionalFileEntryRef fe = sm.getFileEntryRefForID(fid);
    return fe.has_value() && !fe->getName().ends_with(".k");
}

/// `d`, and the members of a namespace or linkage block parsed in this TU,
/// marked nothrow when it is a header's C-linkage function with no
/// exception specification. clang's own rule for -fexternc-nounwind
/// (Sema::ActOnFunctionDeclarator), limited to header declarations.
inline void mark_header_c_nounwind(clang::ASTContext &ctx, clang::Decl *d) {
    if (d == nullptr || d->isFromASTFile()) {
        return;
    }

    if (llvm::isa<clang::NamespaceDecl, clang::LinkageSpecDecl, clang::ExportDecl>(d)) {
        for (clang::Decl *m : llvm::cast<clang::DeclContext>(d)->decls()) {
            mark_header_c_nounwind(ctx, m);
        }

        return;
    }

    auto *fd = llvm::dyn_cast<clang::FunctionDecl>(d);
    if (fd == nullptr || !fd->isExternC() || fd->hasAttr<clang::NoThrowAttr>()) {
        return;
    }

    const auto *fpt = fd->getType()->getAs<clang::FunctionProtoType>();
    if (fpt != nullptr && fpt->getExceptionSpecType() != clang::EST_None) {
        return;
    }

    if (!c_nounwind_in_header(ctx.getSourceManager(), fd->getLocation())) {
        return;
    }

    fd->addAttr(clang::NoThrowAttr::CreateImplicit(ctx, fd->getLocation()));
}

/// Marks each top-level declaration (mark_header_c_nounwind), then hands it
/// on to the consumer it wraps.
class HeaderCNoUnwind final : public clang::MultiplexConsumer {
public:
    explicit HeaderCNoUnwind(::std::vector<::std::unique_ptr<clang::ASTConsumer>> inner)
        : clang::MultiplexConsumer(::std::move(inner)) {}

    void Initialize(clang::ASTContext &ctx) override {
        _ctx = &ctx;
        clang::MultiplexConsumer::Initialize(ctx);
    }

    bool HandleTopLevelDecl(clang::DeclGroupRef dg) override {
        if (_ctx != nullptr) {
            for (clang::Decl *d : dg) {
                mark_header_c_nounwind(*_ctx, d);
            }
        }

        return clang::MultiplexConsumer::HandleTopLevelDecl(dg);
    }

private:
    clang::ASTContext *_ctx = nullptr;
};

/// `inner` behind the marker.
inline ::std::unique_ptr<clang::ASTConsumer> header_c_nounwind_wrap(::std::unique_ptr<clang::ASTConsumer> inner) {
    if (inner == nullptr) {
        return inner;
    }

    ::std::vector<::std::unique_ptr<clang::ASTConsumer>> one;
    one.push_back(::std::move(inner));
    return ::std::make_unique<HeaderCNoUnwind>(::std::move(one));
}

} // namespace kairo

#endif // __KAIRO_NATIVE_CLANGCNOUNWIND_HH__
