/// --- The Kairo Project --------------------- Native/ClangLineScan.hh --- ///
///
///   Finds the header code a `@set_file_target` file's line object would run
///   at load time.
///
///   A line object is built at the line's level, and nothing may run that
///   code before the program has checked the CPU. A header function with a
///   constructor or destructor attribute, and a header variable that is not
///   `inline` and whose initialiser or destructor runs code, is emitted by
///   every TU that sees the header, so the line object would run it at load.
///   The scan sits in front of clang's CodeGen consumer of the line object
///   and records each such declaration with its header; the driver reports
///   them. An inline or template variable's guarded init is not one of these:
///   it is merged by name, and the companion runs it.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

#ifndef __KAIRO_NATIVE_CLANGLINESCAN_HH__
#define __KAIRO_NATIVE_CLANGLINESCAN_HH__

#include "llvm/Support/Path.h"
#include "clang/AST/ASTConsumer.h"
#include "clang/AST/ASTContext.h"
#include "clang/AST/Attr.h"
#include "clang/AST/Decl.h"
#include "clang/AST/DeclCXX.h"
#include "clang/AST/DeclGroup.h"
#include "clang/Basic/SourceManager.h"
#include "clang/Frontend/MultiplexConsumer.h"

#include <cstddef>
#include <memory>
#include <string>
#include <utility>
#include <vector>

namespace kairo {

/// What the scan found: each declaration's name and its header's path.
class LineLoadFindings {
public:
    ::std::vector<::std::string> names;
    ::std::vector<::std::string> files;

    ::std::size_t count() const { return names.size(); }
    ::std::string name_at(::std::size_t i) const { return names[i]; }
    ::std::string file_at(::std::size_t i) const { return files[i]; }
    void clear() {
        names.clear();
        files.clear();
    }
};

/// The scan: forwards everything to the consumer it wraps.
class LineLoadScan final : public clang::MultiplexConsumer {
public:
    LineLoadScan(::std::vector<::std::unique_ptr<clang::ASTConsumer>> inner, LineLoadFindings *out)
        : clang::MultiplexConsumer(::std::move(inner)), _out(out) {}

    void Initialize(clang::ASTContext &ctx) override {
        _ctx = &ctx;
        clang::MultiplexConsumer::Initialize(ctx);
    }

    bool HandleTopLevelDecl(clang::DeclGroupRef dg) override {
        for (clang::Decl *d : dg)
            _scan(d);
        return clang::MultiplexConsumer::HandleTopLevelDecl(dg);
    }

    void HandleInterestingDecl(clang::DeclGroupRef dg) override {
        for (clang::Decl *d : dg)
            _scan(d);
        clang::MultiplexConsumer::HandleInterestingDecl(dg);
    }

private:
    LineLoadFindings *_out = nullptr;
    clang::ASTContext *_ctx = nullptr;

    void _scan(clang::Decl *d) {
        if (d == nullptr || _ctx == nullptr || _out == nullptr || d->isTemplated())
            return;
        // A container parsed in this TU (a header set read as text) reaches
        // here whole; one from the PCH comes member by member.
        if (!d->isFromASTFile() && llvm::isa<clang::NamespaceDecl, clang::LinkageSpecDecl, clang::ExportDecl>(d)) {
            for (clang::Decl *m : llvm::cast<clang::DeclContext>(d)->decls())
                _scan(m);
            return;
        }
        if (auto *fd = llvm::dyn_cast<clang::FunctionDecl>(d)) {
            if (fd->doesThisDeclarationHaveABody() &&
                (fd->hasAttr<clang::ConstructorAttr>() || fd->hasAttr<clang::DestructorAttr>()))
                _note(fd);
            return;
        }
        auto *vd = llvm::dyn_cast<clang::VarDecl>(d);
        if (vd == nullptr || !vd->isFileVarDecl() || vd->isInline() ||
            vd->isThisDeclarationADefinition() != clang::VarDecl::Definition ||
            clang::isTemplateInstantiation(vd->getTemplateSpecializationKind()) ||
            vd->getType()->isDependentType())
            return;
        bool runs = vd->needsDestruction(*_ctx) != clang::QualType::DK_none;
        if (!runs && vd->hasInit() && !vd->getInit()->isValueDependent())
            runs = !vd->hasConstantInitialization();
        if (runs)
            _note(vd);
    }

    void _note(clang::NamedDecl *d) {
        auto &sm = _ctx->getSourceManager();
        clang::SourceLocation at = sm.getFileLoc(d->getLocation());
        llvm::StringRef file = sm.getFilename(at);
        // Kairo's own declarations sit in its .k files or the compiler's
        // buffers; only a header's are reported.
        if (file.empty() || file.starts_with("<") || file.ends_with(".k"))
            return;
        _out->names.push_back(d->getQualifiedNameAsString());
        _out->files.push_back(llvm::sys::path::filename(file).str());
    }
};

/// `inner` behind the scan, or `inner` itself when `out` is null (every TU
/// but a line object).
inline ::std::unique_ptr<clang::ASTConsumer> line_load_scan_wrap(::std::unique_ptr<clang::ASTConsumer> inner,
                                                                 LineLoadFindings *out) {
    if (out == nullptr)
        return inner;
    ::std::vector<::std::unique_ptr<clang::ASTConsumer>> v;
    v.push_back(::std::move(inner));
    return ::std::make_unique<LineLoadScan>(::std::move(v), out);
}

} // namespace kairo

#endif
