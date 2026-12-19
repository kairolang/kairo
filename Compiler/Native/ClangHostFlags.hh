/// --- The Kairo Project --------------------- Native/ClangHostFlags.hh --- ///
///
///   Reads the host translation unit's warning words, which clang keeps in a
///   std::vector<std::string> of its diagnostic options.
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

#include "clang/Basic/DiagnosticOptions.h"
#include "clang/Frontend/CompilerInstance.h"
#include "llvm/ADT/StringRef.h"

namespace kairo {

/// True when the TU was given `-W<name>` (`name` is the spelling after -W).
inline bool host_has_warning(clang::CompilerInstance *ci, llvm::StringRef name) {
    for (const auto &w : ci->getDiagnosticOpts().Warnings) {
        if (w == name) {
            return true;
        }
    }

    return false;
}

} // namespace kairo
