/// --- The Kairo Project ------------------------------------- API/FS.k --- ///
///
///   LinkFS: the filesystem calls the linker API needs, over LLVM.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "llvm/Support/JSON.h"
ffi "c++" import "llvm/ADT/SmallString.h"
ffi "c++" import "llvm/ADT/StringRef.h"
ffi "c++" import "llvm/ADT/Twine.h"
ffi "c++" import "llvm/Object/ArchiveWriter.h"
ffi "c++" import "llvm/Support/FileSystem.h"
ffi "c++" import "llvm/Support/MemoryBuffer.h"
ffi "c++" import "llvm/Support/Path.h"
ffi "c++" import "llvm/Support/Process.h"
ffi "c++" import "llvm/Support/Program.h"
ffi "c++" import "Native/Types.hh"
ffi "c++" import "filesystem" // read_link
ffi "c++" import "vector"
ffi "c++" import "system_error"
ffi "c++" import "utility"
ffi "c++" import "llvm/ADT/SmallVector.h"

import Native::Shims::write_file_exact
import Support::FileIO::AtomicFile::rename_path
import std
import std::env

pub class LinkFS {
    pub static fn exists(const p: string) -> bool {
        return llvm::sys::fs::exists(llvm::Twine(kairo::sref(p)))
    }

    pub static fn is_dir(const p: string) -> bool {
        return llvm::sys::fs::is_directory(llvm::Twine(kairo::sref(p)))
    }

    pub static fn is_file(const p: string) -> bool {
        return llvm::sys::fs::is_regular_file(llvm::Twine(kairo::sref(p)))
    }

    /// `p` made absolute against the working directory, without touching
    /// the filesystem; `p` unchanged if it already is, or cannot be.
    pub static fn absolute(p: string) -> string {
        var out: llvm::SmallString<256>
        out.assign(kairo::sref(p))
        if llvm::sys::fs::make_absolute(&out).value() != 0 {
            return p
        }

        return string::from_bytes_unchecked(
            unsafe ((out.data() as unsafe *const u8) as *const u8),
            out.size(),
        )
    }

    /// Symlinks resolved; `p` unchanged if it cannot be.
    pub static fn real(p: string) -> string {
        var out: llvm::SmallString<256>
        var ec = llvm::sys::fs::real_path(
            llvm::Twine(kairo::sref(p)),
            &out,
            false,
        )

        if ec.value() != 0 {
            return p
        }

        return string::from_bytes_unchecked(
            unsafe ((out.data() as unsafe *const u8) as *const u8),
            out.size(),
        )
    }

    pub static fn parent(const p: string) -> string {
        var sr = llvm::sys::path::parent_path(kairo::sref(p))
        return string::from_bytes_unchecked(
            unsafe ((sr.data() as unsafe *const u8) as *const u8),
            sr.size(),
        )
    }

    pub static fn filename(const p: string) -> string {
        var sr = llvm::sys::path::filename(kairo::sref(p))
        return string::from_bytes_unchecked(
            unsafe ((sr.data() as unsafe *const u8) as *const u8),
            sr.size(),
        )
    }

    /// The file name of `p` without its last extension.
    pub static fn stem(const p: string) -> string {
        var sr = llvm::sys::path::stem(kairo::sref(p))
        return string::from_bytes_unchecked(
            unsafe ((sr.data() as unsafe *const u8) as *const u8),
            sr.size(),
        )
    }

    /// Entry NAMES directly in `dir`, unsorted. Empty if unreadable.
    pub static fn list_dir(const dir: string) -> [string] {
        var out: [string]
        var ec:  cxx::std::error_code
        var it = llvm::sys::fs::directory_iterator(
            llvm::Twine(kairo::sref(dir)),
            &ec,
            true,
        )

        var end = llvm::sys::fs::directory_iterator()
        while ec.value() == 0 && it != end {
            var p = it->path()
            out.push(
                LinkFS::filename(
                    string::from_bytes_unchecked(
                        unsafe ((p.data() as unsafe *const u8) as *const u8),
                        p.size(),
                    ),
                ),
            )

            it.increment(&ec)
        }

        return out
    }

    /// The bytes of the file at `path`, for a file that need not be UTF-8
    /// (an object, an archive); a string holds UTF-8 only.
    pub static fn read_bytes(const path: string, @inout out: [u8]) -> bool {
        var mb = llvm::MemoryBuffer::getFile(llvm::Twine(kairo::sref(path)))
        if mb.getError().value() != 0 {
            return false
        }

        var sr = mb.get()->getBuffer()
        out.clear()
        out.reserve(sr.size())
        for var i: usize = 0; i < sr.size(); ++i {
            out.push(sr.bytes_begin()[i] as u8)
        }

        return true
    }

    /// Whether the file at `path` holds the bytes of `needle`. Read as
    /// bytes, not as a string: the file need not be UTF-8.
    pub static fn contains_bytes(const path: string, const needle: string) -> bool {
        var mb = llvm::MemoryBuffer::getFile(llvm::Twine(kairo::sref(path)))
        if mb.getError().value() != 0 {
            return false
        }

        return mb.get()->getBuffer().contains(kairo::sref(needle))
    }

    pub static fn read(const path: string, @inout out: string) -> bool {
        var mb = llvm::MemoryBuffer::getFile(llvm::Twine(kairo::sref(path)))
        if mb.getError().value() != 0 {
            return false
        }

        // A string holds UTF-8 only: a file that is not is not text, and is
        // reported as unreadable rather than stopping the process.
        var sr = mb.get()->getBuffer()

        out = string::from_bytes_unchecked(
            unsafe ((sr.data() as unsafe *const u8) as *const u8),
            sr.size(),
        )

        return true
    }

    /// `why`, when given, holds the system's message when the write fails.
    pub static fn write(const path: string, const text: string, why: *string? = &null) -> bool {
        // Exact bytes (Native/Shims.k write_file_exact): writeFileWithEncoding's text
        // mode turned '\n' into "\r\n" on Windows, and read() returns bytes.
        var ec = write_file_exact(kairo::sref(path), kairo::sref(text))
        if ec.value() != 0 && why != &null {
            *unwrap!(why) = kairo::std::from_std_string<string>(ec.message())
        }

        return ec.value() == 0
    }

    /// write() for bytes that need not be UTF-8 (an image, an object).
    pub static fn write_bytes(const path: string, const bytes: [u8]) -> bool {
        return LinkFS::write(
            path,
            string::from_bytes_unchecked(unwrap!(bytes.data()), bytes.size()),
        )
    }

    /// Creates an empty temp file and returns its path; "" on failure.
    pub static fn temp_file(const prefix: string, const suffix: string) -> string {
        var out: llvm::SmallString<256>
        var ec = llvm::sys::fs::createTemporaryFile(
            llvm::Twine(kairo::sref(prefix)),
            kairo::sref(suffix),
            &out,
        )

        if ec.value() != 0 {
            return ""
        }

        return string::from_bytes_unchecked(
            unsafe ((out.data() as unsafe *const u8) as *const u8),
            out.size(),
        )
    }

    /// Creates a unique directory under the system temp dir; "" on failure.
    pub static fn temp_dir(const prefix: string) -> string {
        var base: llvm::SmallString<256>
        llvm::sys::path::system_temp_directory(true, &base)
        llvm::sys::path::append(&base, llvm::Twine(kairo::sref(prefix)))
        var out: llvm::SmallString<256>
        var ec = llvm::sys::fs::createUniqueDirectory(llvm::Twine(base), &out)
        if ec.value() != 0 {
            return ""
        }

        return string::from_bytes_unchecked(
            unsafe ((out.data() as unsafe *const u8) as *const u8),
            out.size(),
        )
    }

    /// Last modification, in the filesystem clock's ticks; 0 if `p` cannot
    /// be stat'd. Only ever compared for equality.
    pub static fn mtime(const p: string) -> u64 {
        var st: llvm::sys::fs::file_status
        var ec = llvm::sys::fs::status(llvm::Twine(kairo::sref(p)), &st, true)
        if ec.value() != 0 {
            return 0
        }

        return st.getLastModificationTime().time_since_epoch().count() as u64
    }

    /// Size in bytes; 0 if `p` cannot be stat'd.
    pub static fn size(const p: string) -> u64 {
        var st: llvm::sys::fs::file_status
        var ec = llvm::sys::fs::status(llvm::Twine(kairo::sref(p)), &st, true)
        if ec.value() != 0 {
            return 0
        }

        return st.getSize() as u64
    }

    /// Bytes in the files under `p` (its own size when `p` is a file);
    /// what cannot be stat'd counts 0.
    pub static fn tree_size(const p: string) -> u64 {
        if !LinkFS::is_dir(p) {
            return LinkFS::size(p)
        }

        var total: u64 = 0
        for *name in LinkFS::list_dir(p) {
            total += LinkFS::tree_size(p.copy() + "/" + *name)
        }

        return total
    }

    /// rename_path (Support/FileIO/AtomicFile.k).
    pub static fn rename(const from: string, const to: string, why: *string? = &null) -> bool {
        return rename_path(from, to, why)
    }

    /// A GNU archive of `objects`, with a symbol table, written to `path`:
    /// for a linker that has no --start-lib (the MinGW driver) to take
    /// objects lazily. Members keep their basenames; two of one name are
    /// fine to a linker, which reads the symbol table.
    pub static fn write_archive(const path: string, objects: [const string;]) -> bool {
        return LinkFS::write_archive_as(path, objects, false)
    }

    /// write_archive in COFF format when `coff`: what llvm-ar writes for
    /// COFF members (an extra sorted linker member), which link.exe-style
    /// readers expect of a Windows archive.
    pub static fn write_archive_as(const path: string,
                                   objects:    [const string;],
                                   coff:       bool) -> bool {
        var members: llvm::SmallVector<llvm::NewArchiveMember, 8>
        for const *o in objects {
            var m = llvm::NewArchiveMember::getFile(kairo::sref(*o), true)
            if !(m as bool) {
                llvm::consumeError(m.takeError())
                return false
            }

            // getFile names the member after the whole path it was read
            // from; llvm-ar (and `ar`) keep the basename. A path would put
            // the build dir into every archive and change it per build.
            var nm = std::move(*m)
            nm.MemberName = llvm::sys::path::filename(nm.MemberName)
            members.push_back(std::move(nm))
        }

        var kind = llvm::object::Archive::K_GNU
        if coff {
            kind = llvm::object::Archive::K_COFF
        }

        var err = llvm::writeArchive(
            kairo::sref(path),
            llvm::ArrayRef<llvm::NewArchiveMember>(members),
            llvm::SymtabWritingMode::NormalSymtab,
            kind,
            true,
            false,
        )

        if (err as bool) {
            llvm::consumeError(std::move(err))
            return false
        }

        return true
    }

    /// The names in the symbol table of the archive at `path`: every global
    /// its members define. False when `path` is not a readable archive.
    pub static fn archive_symbols(const path: string, @inout out: [string]) -> bool {
        var mb = llvm::MemoryBuffer::getFile(llvm::Twine(kairo::sref(path)))
        if mb.getError().value() != 0 {
            return false
        }

        var ar = llvm::object::Archive::create(mb.get()->getMemBufferRef())
        if !(ar as bool) {
            llvm::consumeError(ar.takeError())
            return false
        }

        out.clear()
        for s in ar.get()->symbols() {
            var n = s.getName()
            out.push(
                string::from_bytes_unchecked(
                    unsafe ((n.data() as unsafe *const u8) as *const u8),
                    n.size(),
                ),
            )
        }

        return true
    }

    /// Creates `p` and its missing parents; `why`, when given, holds the
    /// system's message when that fails.
    pub static fn make_dirs(const p: string, why: *string? = &null) -> bool {
        var ec = llvm::sys::fs::create_directories(
            llvm::Twine(kairo::sref(p)),
            true,
        )

        if ec.value() != 0 && why != &null {
            *unwrap!(why) = kairo::std::from_std_string<string>(ec.message())
        }

        return ec.value() == 0
    }

    pub static fn remove(const p: string) {
        llvm::sys::fs::remove(llvm::Twine(kairo::sref(p)), true)
    }

    /// The target of the symlink `p`; "" when `p` is not one (or on
    /// Windows, where trees are copied with links followed).
    pub static fn read_link(const p: string) -> string {
        eval if defined!(_WIN32) {
            return ""
        }

        if !llvm::sys::fs::is_symlink_file(llvm::Twine(kairo::sref(p))) {
            return ""
        }

        var ec: cxx::std::error_code
        var sp                       = kairo::std::to_std_string(p)
        var t = cxx::std::filesystem::read_symlink(
            cxx::std::filesystem::path(sp),
            &ec,
        )

        if ec.value() != 0 {
            return ""
        }

        var ts = t.generic_string()
        return string::from_bytes_unchecked(
            unsafe ((ts.data() as unsafe *const u8) as *const u8),
            ts.size(),
        )
    }

    /// A symlink at `at` reading `target` (relative targets stay
    /// relative). False where links cannot be made.
    pub static fn symlink(const target: string, const at: string) -> bool {
        LinkFS::remove(at)
        var t = target.copy()
        var ec = llvm::sys::fs::create_link(
            llvm::Twine(kairo::sref(t)),
            llvm::Twine(kairo::sref(at)),
        )

        return ec.value() == 0
    }

    /// Copies the tree `from` into `to` (created): files and subdirectories,
    /// each symlink recreated with its target text, so a relative link
    /// resolves inside the copy, a dangling one stays a dangling link and a
    /// link to a file outside the tree does not become that file's bytes.
    /// Where no link can be made (Windows, where read_link reports none, or
    /// a filesystem without links) the link's target is copied instead.
    pub static fn copy_tree(const from: string, const to: string) -> bool {
        if !LinkFS::make_dirs(to) {
            return false
        }

        for *name in LinkFS::list_dir(from) {
            var s    = from.copy() + "/" + *name
            var d    = to.copy() + "/" + *name
            var link = LinkFS::read_link(s)
            if !link.is_empty() && LinkFS::symlink(link, d) {
                continue
            }

            if LinkFS::is_dir(s) {
                if !LinkFS::copy_tree(s, d) {
                    return false
                }

                continue
            }

            if !LinkFS::copy_file(s, d) {
                return false
            }
        }

        return true
    }

    /// Copies the file `from` to `to` with its permission bits:
    /// llvm::sys::fs::copy_file creates `to` with the default mode, which
    /// drops the execute bit of a DSO or tool that must stay runnable.
    pub static fn copy_file(const from: string, const to: string) -> bool {
        var ec = llvm::sys::fs::copy_file(
            llvm::Twine(kairo::sref(from)),
            llvm::Twine(kairo::sref(to)),
        )

        if ec.value() != 0 {
            return false
        }

        var st: llvm::sys::fs::file_status
        if llvm::sys::fs::status(llvm::Twine(kairo::sref(from)), &st, true).value() != 0 {
            return true
        }

        var pec = llvm::sys::fs::setPermissions(
            llvm::Twine(kairo::sref(to)),
            st.permissions(),
        )

        return pec.value() == 0
    }

    pub static fn remove_tree(const p: string) {
        if p.is_empty() {
            return
        }

        llvm::sys::fs::remove_directories(llvm::Twine(kairo::sref(p)), true)
    }

    /// The environment variable `name`; "" when unset.
    pub static fn env(const name: string) -> string {
        var v = llvm::sys::Process::GetEnv(kairo::sref(name))
        if !v.has_value() {
            return ""
        }

        var cs = v.value()
        return string::from_bytes_unchecked(
            unsafe ((cs.data() as unsafe *const u8) as *const u8),
            cs.size(),
        )
    }

    /// Sets `name` to `value`, overwriting. Portable: Windows has no
    /// setenv, and its _putenv_s is the CRT's copy of the environment that
    /// llvm::sys::Process::GetEnv reads back.
    pub static fn set_env(const name: string, const value: string) {
        eval if defined!(_WIN32) {
            _putenv_s(name.c_str(), value.c_str())
        } else {
            setenv(name.c_str(), value.c_str(), 1)
        }
    }

    /// kcc, kld, llvm-ar, wasm-component-ld: beside the running binary
    /// first (a release tree's own), then PATH. "" when neither has it.
    pub static fn find_tool(const name: string) -> string {
        var exe = name.copy()
        eval if defined!(_WIN32) {
            exe = name.copy() + ".exe"
        }

        var beside = LinkFS::parent(env::exe_path()) + "/" + exe
        if LinkFS::is_file(beside) {
            return beside
        }

        var found = llvm::sys::findProgramByName(kairo::sref(name))
        if found.getError().value() != 0 {
            return ""
        }

        return string::from_bytes_unchecked(
            unsafe ((found.get().data() as unsafe *const u8) as *const u8),
            found.get().size(),
        )
    }

    /// Points LLVM_SYMBOLIZER_PATH at the llvm-symbolizer beside the running
    /// executable, unless the user already set it. Must run before
    /// llvm::InitLLVM: that is when the crash handler reads the variable, and
    /// otherwise an installed tree that is not on PATH prints an
    /// unsymbolized backtrace.
    pub static fn use_sibling_symbolizer() {
        if !LinkFS::env("LLVM_SYMBOLIZER_PATH").is_empty() {
            return
        }

        var exe = env::exe_path()
        if exe.is_empty() {
            return
        }

        var sym = LinkFS::parent(exe) + "/llvm-symbolizer"
        eval if defined!(_WIN32) {
            sym = sym + ".exe"
        }

        if LinkFS::is_file(sym) {
            LinkFS::set_env("LLVM_SYMBOLIZER_PATH", sym)
        }
    }
}
