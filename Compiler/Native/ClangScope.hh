/// --- The Kairo Project ------------------------ Native/ClangScope.hh --- ///
///
///   The translation-unit scope of a clang::Sema that outlives its parse.
///
///   A header set keeps its Sema alive after the parse ends, and later
///   instantiates function bodies on it (move walk, return-type deduction).
///   Some instantiations read Sema::CurScope (a range-for names its
///   __begin/__end by the scope's depth) and the parser's last act is to
///   set it to null, so they dereference null. A parse that ends at the
///   translation unit has the TU scope current, which is what this
///   installs: one scope entered on the TU decl, depth 0.
///
///   WHY C++: Sema::CurScope is private (Parser is the friend), so Kairo
///   cannot assign it. The explicit instantiation below is the one place
///   the access rules do not apply to a member named as a template
///   argument.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

#pragma once

#include <clang/AST/ASTContext.h>
#include <clang/Sema/Scope.h>
#include <clang/Sema/Sema.h>

namespace kairo::clang_scope {

struct CurScopeTag {
    using type = clang::Scope *clang::Sema::*;
    friend type cur_scope_member(CurScopeTag);
};

template <typename Tag, typename Tag::type M> struct Reveal {
    friend typename Tag::type cur_scope_member(Tag) { return M; }
};

template struct Reveal<CurScopeTag, &clang::Sema::CurScope>;

/// Makes a TU scope current on `S` unless some scope already is; null when
/// one is (the caller owns nothing then).
inline clang::Scope *enter_tu_scope(clang::Sema &S) {
    auto cur = cur_scope_member(CurScopeTag{});
    if (S.*cur != nullptr) {
        return nullptr;
    }

    auto *sc = new clang::Scope(nullptr, clang::Scope::DeclScope, S.getDiagnostics());
    sc->setEntity(S.Context.getTranslationUnitDecl());
    S.*cur = sc;
    return sc;
}

/// Undoes enter_tu_scope: `sc` is its result, deleted if it is still current.
inline void leave_tu_scope(clang::Sema &S, clang::Scope *sc) {
    if (sc == nullptr) {
        return;
    }

    auto cur = cur_scope_member(CurScopeTag{});
    if (S.*cur == sc) {
        S.*cur = nullptr;
    }

    delete sc;
}

} // namespace kairo::clang_scope
