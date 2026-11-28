/// --- The Kairo Project ----------------------- Native/UnmappedFS.cpp --- ///
///
///   unmapped_real_fs (Native/UnmappedFS.hh says why): clang's real file
///   system, with every file read and never mapped, as clangd's
///   VolatileFileSystem does.
///
///   The classes live here, not in the header: Kairo imports every
///   declaration of a header it imports, and importing these two crashes the
///   0.3.0 compiler that builds the tree (clang's type printer recurses until
///   the stack runs out). Nothing on the Kairo side needs them. build.py
///   compiles this file into every tool, as it does Win32.cpp.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

#include "Native/UnmappedFS.hh"

#include <llvm/ADT/Twine.h>
#include <llvm/Support/ErrorOr.h>
#include <llvm/Support/MemoryBuffer.h>

#include <memory>
#include <string>
#include <system_error>
#include <utility>

namespace {

/// An open file whose contents are always read, never mapped.
class UnmappedFile final : public llvm::vfs::File {
  public:
    explicit UnmappedFile(std::unique_ptr<llvm::vfs::File> f) noexcept
        : file_(std::move(f)) {}

    llvm::ErrorOr<llvm::vfs::Status> status() override { return file_->status(); }

    llvm::ErrorOr<std::string> getName() override { return file_->getName(); }

    llvm::ErrorOr<std::unique_ptr<llvm::MemoryBuffer>>
    getBuffer(const llvm::Twine &name, int64_t size, bool null_terminated, bool) override {
        return file_->getBuffer(name, size, null_terminated, /*IsVolatile=*/true);
    }

    std::error_code close() override { return file_->close(); }

  private:
    std::unique_ptr<llvm::vfs::File> file_;
};

/// Forwards everything to `fs`; the files it opens are UnmappedFiles.
/// openFileForReadBinary is not overridden: ProxyFileSystem does not forward
/// it, so FileSystem's default sends it here.
class UnmappedFS final : public llvm::vfs::ProxyFileSystem {
  public:
    explicit UnmappedFS(llvm::IntrusiveRefCntPtr<llvm::vfs::FileSystem> fs)
        : ProxyFileSystem(std::move(fs)) {}

    llvm::ErrorOr<std::unique_ptr<llvm::vfs::File>>
    openFileForRead(const llvm::Twine &path) override {
        auto f = ProxyFileSystem::openFileForRead(path);
        if (!f) {
            return f.getError();
        }

        return std::unique_ptr<llvm::vfs::File>(new UnmappedFile(std::move(*f)));
    }
};

} // namespace

llvm::IntrusiveRefCntPtr<llvm::vfs::FileSystem> kairo::native::unmapped_real_fs() {
    return llvm::IntrusiveRefCntPtr<llvm::vfs::FileSystem>(
        new UnmappedFS(llvm::vfs::getRealFileSystem()));
}
