/// --- The Kairo Project --------------------- Native/ClangHostFlags.hh --- ///
///
///   The host translation unit's warning flags: which words it was given, and
///   the Kairo files they do not apply to. In C++ because clang keeps the words
///   and its list of diagnostics in std::vector.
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

#include "clang/Basic/DiagnosticIDs.h"
#include "clang/Basic/DiagnosticOptions.h"
#include "clang/Basic/SourceManager.h"
#include "clang/Frontend/CompilerInstance.h"
#include "clang/Lex/Token.h"
#include "llvm/ADT/ArrayRef.h"
#include "llvm/ADT/DenseMap.h"
#include "llvm/ADT/DenseSet.h"
#include "llvm/ADT/STLExtras.h"
#include "llvm/ADT/SmallVector.h"
#include "llvm/ADT/StringRef.h"

#include <utility>
#include <vector>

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

/// The warnings of the Kairo files a C++ TU includes: a C++ flag is not about the
/// text the compiler makes for a Kairo module
class KairoFileWarnings {
    llvm::DenseSet<clang::FileID> _seen;

  public:
    void clear() { _seen.clear(); }

    /// Gives each Kairo file that `tokens`, an include's stream, is the first to
    /// have text from the warnings of a compile given no warning flag. What
    /// clang leaves out by default is ignored, and what it shows by default
    /// stays a warning that -Werror and -Werror=x do not promote. What a flag
    /// turns off (-Wno-x, -w) stays ignored, and a `#pragma clang diagnostic`
    /// in force at the include keeps its word there. Not a system header, which
    /// would also drop the file from coverage and relax Sema. Errors stay, with
    /// those clang lets a flag turn off, and so does the group of
    /// `diagnose_if`, which carries Kairo's own warnings of an instance
    void enter(clang::CompilerInstance *ci, llvm::ArrayRef<clang::Token> tokens) {
        auto &diags = ci->getDiagnostics();
        auto &sm    = ci->getSourceManager();

        llvm::SmallVector<clang::FileID, 8> fresh;
        clang::FileID                       last;
        for (const auto &tok : tokens) {
            if (tok.getLocation().isInvalid()) {
                continue;
            }

            // A macro's expansion is no file and has no start: a change made at
            // an invalid location would be one of the TU's own state. Clang
            // looks the state up where the macro was expanded
            auto fid = sm.getFileID(sm.getExpansionLoc(tok.getLocation()));
            if (fid.isInvalid() || fid == last) {
                continue;
            }

            last = fid;
            if (!_seen.insert(fid).second) {
                continue;
            }

            // A token may be placed in a C++ header Kairo read. A file with no
            // entry on disk is text the compiler made. The buffer the hook
            // enters has an includer, the C++ file, which clang would give the
            // state as well, and so would the C++ headers the .k imports
            auto file = sm.getFileEntryRefForID(fid);
            if (sm.getIncludeLoc(fid).isInvalid()
                && (!file || file->getName().ends_with(".k"))) {
                fresh.push_back(fid);
            }
        }

        if (fresh.empty()) {
            return;
        }

        auto levels = _levels(diags);
        auto first  = sm.getLocForStartOfFile(fresh.front());
        diags.pushMappings(first);
        for (const auto &[id, level] : levels) {
            diags.setSeverity(id, level, first);
        }

        // The one state again, as each other file's own change: a precompiled
        // header keeps the state only of a file that has one
        for (auto fid : llvm::drop_begin(fresh)) {
            auto at = sm.getLocForStartOfFile(fid);
            diags.pushMappings(at);
            diags.setSeverity(levels.front().first, clang::diag::Severity::Ignored, at);
            diags.popMappings(at);
        }

        diags.popMappings(sm.getLocForEndOfFile(fresh.back()));
    }

  private:
    using Levels = ::std::vector<::std::pair<clang::diag::kind, clang::diag::Severity>>;

    /// The levels, from the state in force where the preprocessor is
    static Levels _levels(const clang::DiagnosticsEngine &diags) {
        llvm::DenseMap<clang::diag::kind, clang::diag::Severity> kept;
        for (const auto &[id, mapping] : diags.getDiagnosticMappings()) {
            if (mapping.isPragma() || mapping.getSeverity() == clang::diag::Severity::Ignored) {
                kept[id] = mapping.getSeverity();
            }
        }

        auto &ids = *diags.getDiagnosticIDs();

        ::std::vector<clang::diag::kind> kinds;
        clang::DiagnosticIDs::getAllDiagnostics(clang::diag::Flavor::WarningOrError, kinds);

        Levels levels;
        for (auto id : kinds) {
            if (!ids.isWarningOrExtension(id) || ids.isDefaultMappingAsError(id)
                || ids.getWarningOptionForDiag(id) == "user-defined-warnings") {
                continue;
            }

            auto it = kept.find(id);
            levels.emplace_back(id,
                                it != kept.end() ? it->second
                                                 : ids.getDefaultMapping(id).getSeverity());
        }

        return levels;
    }
};

} // namespace kairo
