/// --- The Kairo Project ------------------- Native/ClangHeaderDefs.hh --- ///
///
///   Keeps a Kairo TU's object from defining what an ffi header it does not
///   import defines.
///
///   Every TU of a build loads one PCH of the whole graph's header sets
///   (Compiler/Spec/Codegen.md, the merged PCH), so clang sees each header's
///   declarations in every TU. A definition with strong external linkage in a
///   header (`int add(int a, int b) { ... }` with no `inline`) is one clang
///   emits wherever it sees it: the PCH reader hands it to CodeGen as an
///   eagerly deserialized declaration, and again whenever a body that names
///   it is loaded. Emitted in every TU, it is a duplicate symbol at the link.
///   C++ puts it in each TU that includes the header; the Kairo rule is the
///   same with `ffi import` for `#include`: the TUs whose own file imports
///   the header define it, the others only reference it.
///
///   The filter sits in front of clang's CodeGen consumer and drops such a
///   definition when the oracle says its file belongs to a header set the TU
///   does not import. Only strong external function and variable definitions
///   are dropped: an inline, template, internal or weak definition is emitted
///   on use and merged or kept local by the linker, as in C++.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

#ifndef __KAIRO_NATIVE_CLANGHEADERDEFS_HH__
#define __KAIRO_NATIVE_CLANGHEADERDEFS_HH__

#include "clang/AST/ASTConsumer.h"
#include "clang/AST/ASTContext.h"
#include "clang/AST/Decl.h"
#include "clang/AST/DeclCXX.h"
#include "clang/AST/DeclGroup.h"
#include "clang/Basic/Linkage.h"
#include "clang/Basic/SourceManager.h"
#include "clang/Frontend/MultiplexConsumer.h"
#include "llvm/ADT/DenseMap.h"
#include "llvm/ADT/SmallVector.h"

#include <cstdint>
#include <memory>
#include <utility>
#include <vector>

namespace kairo {

/// What the filter asks, implemented on the Kairo side (CodegenAction.k).
class HeaderDefOracle {
public:
    virtual ~HeaderDefOracle() = default;
    /// Whether a strong definition located in file `fid` is this TU's to
    /// emit. Asked once per file.
    virtual bool keeps(clang::FileID fid) { return true; }
};

/// The filter: forwards everything to the one consumer it wraps, except the
/// definitions the oracle refuses, which never reach it.
class HeaderDefFilter final : public clang::MultiplexConsumer {
public:
    HeaderDefFilter(::std::vector<::std::unique_ptr<clang::ASTConsumer>> inner, ::std::unique_ptr<HeaderDefOracle> oracle)
        : clang::MultiplexConsumer(::std::move(inner)), _oracle(::std::move(oracle)) {}

    void Initialize(clang::ASTContext &ctx) override {
        _ctx = &ctx;
        clang::MultiplexConsumer::Initialize(ctx);
    }

    bool HandleTopLevelDecl(clang::DeclGroupRef dg) override {
        clang::DeclGroupRef kept;
        if (!_filter(dg, kept)) {
            return true;
        }

        return clang::MultiplexConsumer::HandleTopLevelDecl(kept);
    }

    /// The PCH reader's path: an eagerly deserialized declaration, or a
    /// definition loaded because something names it.
    void HandleInterestingDecl(clang::DeclGroupRef dg) override {
        clang::DeclGroupRef kept;
        if (_filter(dg, kept)) {
            clang::MultiplexConsumer::HandleInterestingDecl(kept);
        }
    }

private:
    ::std::unique_ptr<HeaderDefOracle> _oracle;
    clang::ASTContext *_ctx = nullptr;
    /// keep's answer per file, by FileID hash widened to u64: a FileID
    /// loaded from a PCH is negative, and as u32 its hash can be 0xFFFFFFFE,
    /// DenseMap<unsigned>'s tombstone (same trap as HeaderSet's cfid_to_kfid)
    llvm::DenseMap<uint64_t, bool> _by_file;

    /// `dg` without the declarations this TU must not define, in `out`;
    /// false when none is left. `out` is `dg` itself when nothing is
    /// dropped, so the common case allocates nothing.
    bool _filter(clang::DeclGroupRef dg, clang::DeclGroupRef &out) {
        bool any_dropped = false;
        for (clang::Decl *d : dg) {
            if (_splits(d)) {
                any_dropped = true;
                break;
            }
        }

        if (!any_dropped) {
            out = dg;
            return !dg.isNull();
        }

        llvm::SmallVector<clang::Decl *, 8> left;
        for (clang::Decl *d : dg) {
            _keep_into(d, left);
        }

        if (left.empty()) {
            return false;
        }

        out = clang::DeclGroupRef::Create(*_ctx, left.data(), static_cast<unsigned>(left.size()));
        return true;
    }

    /// `d` as a container CodeGen walks member by member (EmitDeclContext):
    /// a namespace, `extern "C" { }` or `export { }` parsed in this TU, as
    /// a header set re-parsed as text reaches HandleTopLevelDecl whole. One
    /// from the PCH is never split: the reader hands its members over one
    /// by one, and walking it would deserialize all of them.
    static clang::DeclContext *_container(clang::Decl *d) {
        if (d == nullptr || d->isFromASTFile()) {
            return nullptr;
        }

        if (llvm::isa<clang::NamespaceDecl, clang::LinkageSpecDecl, clang::ExportDecl>(d)) {
            return llvm::cast<clang::DeclContext>(d);
        }

        return nullptr;
    }

    /// Whether `d` is dropped or holds, at any depth, a member that is.
    bool _splits(clang::Decl *d) {
        if (_drops(d)) {
            return true;
        }

        if (clang::DeclContext *dc = _container(d)) {
            for (clang::Decl *m : dc->decls()) {
                if (_splits(m)) {
                    return true;
                }
            }
        }

        return false;
    }

    /// `d` into `left` unless dropped; a container holding a dropped member
    /// goes in as its members instead, which CodeGen emits the same as the
    /// container (EmitDeclContext is EmitTopLevelDecl per member).
    void _keep_into(clang::Decl *d, llvm::SmallVectorImpl<clang::Decl *> &left) {
        if (_drops(d)) {
            return;
        }

        clang::DeclContext *dc = _container(d);
        if (dc != nullptr && _splits(d)) {
            for (clang::Decl *m : dc->decls()) {
                _keep_into(m, left);
            }

            return;
        }

        left.push_back(d);
    }

    /// Whether `d` is a strong external definition whose file is not this
    /// TU's to define.
    bool _drops(clang::Decl *d) {
        if (d == nullptr || _ctx == nullptr || _oracle == nullptr || d->isTemplated()) {
            return false;
        }

        if (auto *fd = llvm::dyn_cast<clang::FunctionDecl>(d)) {
            if (!fd->doesThisDeclarationHaveABody()
                || _ctx->GetGVALinkageForFunction(fd) != clang::GVA_StrongExternal) {
                return false;
            }
        } else if (auto *vd = llvm::dyn_cast<clang::VarDecl>(d)) {
            if (!vd->isFileVarDecl()
                || vd->isThisDeclarationADefinition() != clang::VarDecl::Definition
                || _ctx->GetGVALinkageForVariable(vd) != clang::GVA_StrongExternal) {
                return false;
            }
        } else {
            return false;
        }

        clang::SourceManager &sm = _ctx->getSourceManager();
        clang::SourceLocation at = d->getLocation();
        if (at.isInvalid()) {
            return false;
        }

        clang::FileID fid = sm.getFileID(sm.getExpansionLoc(at));
        if (fid.isInvalid()) {
            return false;
        }

        uint64_t key = static_cast<uint64_t>(fid.getHashValue());
        auto it      = _by_file.find(key);
        if (it == _by_file.end()) {
            it = _by_file.try_emplace(key, _oracle->keeps(fid)).first;
        }

        return !it->second;
    }
};

/// `inner` behind the filter asking `oracle`, or `inner` alone without one.
inline ::std::unique_ptr<clang::ASTConsumer> header_defs_wrap(::std::unique_ptr<clang::ASTConsumer> inner,
                                                            ::std::unique_ptr<HeaderDefOracle> oracle) {
    if (inner == nullptr || oracle == nullptr) {
        return inner;
    }

    ::std::vector<::std::unique_ptr<clang::ASTConsumer>> one;
    one.push_back(::std::move(inner));
    return ::std::make_unique<HeaderDefFilter>(::std::move(one), ::std::move(oracle));
}

} // namespace kairo

#endif // __KAIRO_NATIVE_CLANGHEADERDEFS_HH__
