/// --- The Kairo Project ------------------------ Native/UnmappedFS.hh --- ///
///
///   The real file system as clang sees it: every file it opens is read into
///   memory, never mapped.
///
///   llvm::MemoryBuffer maps a file of 16 KiB or more unless its caller says
///   the file is volatile, and clang's SourceManager keeps a header's buffer
///   for as long as its compiler instance lives: a whole compile, or a live
///   session's run of checks. On Windows a file with a mapped view cannot be
///   truncated, overwritten or deleted, so an editor saving a large header
///   that a compile or the language server has read fails, as does
///   --incr-replay editing one; on POSIX a file truncated under a mapping raises SIGBUS on the next
///   read of a page past the new end. Kairo's own sources are copied for the
///   same reason (Memory/MMapRegion.k).
///
///   clang chooses IsVolatile per call site and passes false for headers, so
///   the file system forces it: every File this one opens reads its bytes
///   with IsVolatile set, whatever the caller asked. This is clangd's
///   VolatileFileSystem (clang-tools-extra/clangd/support/ThreadsafeFS.cpp).
///   Only the real file system is wrapped: the in-memory layers above it
///   (the PCH bytes, the wrapper headers) are memory already.
///
///   WHY C++: a vfs::File subclass overrides members returning
///   ErrorOr<unique_ptr<...>> by value and owns a unique_ptr<File>. The
///   classes are in Native/UnmappedFS.cpp (which says why not here); this
///   header declares the one function the Kairo side calls.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

#ifndef __KAIRO_NATIVE_UNMAPPEDFS_HH__
#define __KAIRO_NATIVE_UNMAPPEDFS_HH__

#include <llvm/ADT/IntrusiveRefCntPtr.h>
#include <llvm/Support/VirtualFileSystem.h>

namespace kairo::native {

/// The process's real file system (llvm::vfs::getRealFileSystem(), the same
/// working directory) with every file read, never mapped.
llvm::IntrusiveRefCntPtr<llvm::vfs::FileSystem> unmapped_real_fs();

} // namespace kairo::native

#endif // __KAIRO_NATIVE_UNMAPPEDFS_HH__
