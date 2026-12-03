/// --- The Kairo Project ------------------------ Native/DebugLines.hh --- ///
///
///   The line queries TokenSink places tokens by under debug info, and the
///   line note that gives a TU's helpers line 0.
///
///   WHY C++: the line note goes in only when the file has no line entries
///   yet (LineTableInfo asserts its entries come in offset order), and
///   whether it has any is a field of the SLocEntry's FileInfo.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

#ifndef __KAIRO_NATIVE_DEBUGLINES_HH__
#define __KAIRO_NATIVE_DEBUGLINES_HH__

#include <clang/Basic/SourceManager.h>
#include <clang/Frontend/CompilerInstance.h>

namespace kairo::debug_lines {

/// Whether `ci` writes line tables (any -g, line tables only included).
inline bool wanted(const clang::CompilerInstance *ci) noexcept {
    return ci != nullptr && ci->getCodeGenOpts().getDebugInfo() != llvm::codegenoptions::NoDebugInfo;
}

/// The bytes of offset `off`'s line in `fid`: [line start, next line start),
/// its newline included, so a byte there reads as that line. Offsets past
/// the file's last newline run to the end of the buffer. Packed as
/// (start << 32) | end; 0 when `fid` has no buffer.
inline unsigned long long line_span(const clang::SourceManager *psm, clang::FileID fid,
                                    unsigned off) noexcept {
    const clang::SourceManager &sm = *psm;
    bool invalid = false;
    unsigned line = sm.getLineNumber(fid, off, &invalid); // builds SourceLineCache
    if (invalid || line == 0) {
        return 0;
    }

    const clang::SrcMgr::SLocEntry &e = sm.getSLocEntry(fid, &invalid);
    if (invalid || !e.isFile()) {
        return 0;
    }

    const clang::SrcMgr::LineOffsetMapping &starts = e.getFile().getContentCache().SourceLineCache;
    llvm::StringRef buf = sm.getBufferData(fid, &invalid);
    if (invalid || !starts || line > starts.size()) {
        return 0;
    }

    unsigned long long lo = starts[static_cast<int>(line - 1)];
    unsigned long long hi = line < starts.size() ? starts[static_cast<int>(line)] : buf.size();
    return (lo << 32) | hi;
}

/// Byte 0 of `fid` reads as line 0 in presumed locations (what debug info
/// uses), and every later byte as its own line again. A token located at
/// byte 0, or expanded from it, then gets line 0 rows, which debuggers step
/// over. Nothing when the file is empty or already has line entries.
inline void line_zero_at_start(clang::SourceManager *psm, clang::FileID fid) noexcept {
    clang::SourceManager &sm = *psm;
    bool invalid = false;
    const clang::SrcMgr::SLocEntry &e = sm.getSLocEntry(fid, &invalid);
    if (invalid || !e.isFile() || e.getFile().hasLineDirectives()) {
        return;
    }

    llvm::StringRef buf = sm.getBufferData(fid, &invalid);
    if (invalid || buf.empty()) {
        return;
    }

    clang::SrcMgr::CharacteristicKind kind = e.getFile().getFileCharacteristic();
    clang::SourceLocation start = sm.getLocForStartOfFile(fid);
    // A note's own byte reads as its LineNo - 1, the bytes after it count on
    // from there (#line semantics).
    sm.AddLineNote(start, 1, -1, false, false, kind);
    if (buf.size() > 1) {
        unsigned real = sm.getLineNumber(fid, 1);
        sm.AddLineNote(start.getLocWithOffset(1), real + 1, -1, false, false, kind);
    }
}

} // namespace kairo::debug_lines

#endif // __KAIRO_NATIVE_DEBUGLINES_HH__
