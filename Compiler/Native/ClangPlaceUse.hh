/// --- The Kairo Project -------------------- Native/ClangPlaceUse.hh --- ///
///
///   Whether a C++ default argument, or a default member value, is the
///   place of the code that leaves it out: `__builtin_LINE()`,
///   `std::source_location::current()`. The object then holds a line of a
///   Kairo file as a value, with or without debug information.
///
///   WHY C++: a walk over clang's expression classes, called for each
///   default argument in clang's tree of a TU.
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

#include "clang/AST/Decl.h"
#include "clang/AST/DeclCXX.h"
#include "clang/AST/Expr.h"
#include "clang/AST/ExprCXX.h"
#include "llvm/Support/Casting.h"

namespace kairo {

/// Whether `s`, a default argument or member value, asks for the place it is
/// used at. A function's name (`__builtin_FUNCTION()`) is no place: it is in
/// the text of the function. A default not parsed yet counts as asking
inline bool asks_place(const clang::Stmt *s) {
    if (s == nullptr) {
        return false;
    }

    if (const auto *l = llvm::dyn_cast<clang::SourceLocExpr>(s)) {
        return l->getIdentKind() != clang::SourceLocIdentKind::Function
            && l->getIdentKind() != clang::SourceLocIdentKind::FuncSig;
    }

    if (const auto *a = llvm::dyn_cast<clang::CXXDefaultArgExpr>(s)) {
        const clang::ParmVarDecl *p = a->getParam();
        if (a->hasRewrittenInit()) {
            return asks_place(a->getRewrittenExpr());
        }

        if (p->hasUnparsedDefaultArg()) {
            return true;
        }

        return asks_place(p->hasUninstantiatedDefaultArg() ? p->getUninstantiatedDefaultArg()
                                                           : p->getDefaultArg());
    }

    if (const auto *i = llvm::dyn_cast<clang::CXXDefaultInitExpr>(s)) {
        return asks_place(i->getExpr());
    }

    for (const clang::Stmt *c : s->children()) {
        if (asks_place(c)) {
            return true;
        }
    }

    return false;
}

} // namespace kairo
