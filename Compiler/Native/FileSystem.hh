/// --- The Kairo Project ------------------------ Native/FileSystem.hh --- ///
///
///   Accessors on LLVM filesystem types whose member names are Kairo
///   keywords, and the facts about a file LLVM's file_status leaves out.
///
///   WHY C++: llvm::sys::fs::directory_entry::type() cannot be called from
///   Kairo, `type` is a keyword, so the call lives here. stat(2) is one
///   name for a struct and a function, its time members are named
///   differently on macOS, and which file system holds a file is asked in a
///   different way on each host.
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

#include "Prelude.hh"

#include <llvm/ADT/SmallString.h>
#include <llvm/ADT/StringRef.h>
#include <llvm/Support/FileSystem.h>

#if defined(_WIN32)
#include "Win32.hh"
#else
#include <errno.h>
#include <string.h>
#include <sys/stat.h>
#include <string>
#if defined(__APPLE__)
#include <sys/acl.h>
#include <sys/mount.h>
#include <sys/param.h>
#include <sys/xattr.h>
#elif defined(__linux__)
#include <sys/vfs.h>
#include <sys/xattr.h>
#endif
#endif

namespace kairo {

/// The entry's type as the readdir record reported it (d_type), with no
/// stat. type_unknown where the OS did not say.
inline ::llvm::sys::fs::file_type dir_entry_type(const ::llvm::sys::fs::directory_entry &e) {
    return e.type();
}

/// What names one state of a file: any change of its bytes, its names or its
/// permissions changes a field. `ctime` is what a tool cannot set back; the
/// times are nanoseconds since the Unix epoch.
struct StatKey {
    u64 dev   = 0;
    u64 ino   = 0;
    u64 size  = 0;
    u64 mtime = 0;
    u64 ctime = 0;
    u32 kind  = 0;  ///< 0 nothing there, 1 a regular file, 2 a directory, 3 anything else
    u32 zero  = 0;  ///< no padding: a StatKey is written to a file as its bytes
};

/// The StatKey of \p path (\p len bytes), symlinks followed.
inline StatKey stat_key(const char *path, usize len) {
    StatKey k;
#if defined(_WIN32)
    win32::file_facts(path, len, &k.dev, &k.ino, &k.size, &k.mtime, &k.ctime, &k.kind);
#else
    ::llvm::SmallString<256> p(::llvm::StringRef(path, len));
    struct ::stat            st;
    if (::stat(p.c_str(), &st) != 0) { return k; }
#if defined(__APPLE__)
    const ::timespec &m = st.st_mtimespec;
    const ::timespec &c = st.st_ctimespec;
#else
    const ::timespec &m = st.st_mtim;
    const ::timespec &c = st.st_ctim;
#endif
    k.dev   = static_cast<u64>(st.st_dev);
    k.ino   = static_cast<u64>(st.st_ino);
    k.size  = static_cast<u64>(st.st_size);
    k.mtime = static_cast<u64>(m.tv_sec) * 1000000000u + static_cast<u64>(m.tv_nsec);
    k.ctime = static_cast<u64>(c.tv_sec) * 1000000000u + static_cast<u64>(c.tv_nsec);
    k.kind  = S_ISREG(st.st_mode) ? 1 : S_ISDIR(st.st_mode) ? 2 : 3;
#endif
    return k;
}

/// Whether \p path is on a file system of this machine whose StatKeys can be
/// trusted. A network file system may answer with old metadata, so one this
/// does not know is taken for one.
inline bool on_local_fs(const char *path, usize len) {
#if defined(_WIN32)
    return win32::on_local_fs(path, len);
#elif defined(__APPLE__)
    ::llvm::SmallString<256> p(::llvm::StringRef(path, len));
    struct ::statfs          fs;
    // of the local ones, those with a change time: FAT and exFAT have none
    return ::statfs(p.c_str(), &fs) == 0 && (fs.f_flags & MNT_LOCAL) != 0
           && (::strcmp(fs.f_fstypename, "apfs") == 0 || ::strcmp(fs.f_fstypename, "hfs") == 0);
#elif defined(__linux__)
    ::llvm::SmallString<256> p(::llvm::StringRef(path, len));
    struct ::statfs          fs;
    if (::statfs(p.c_str(), &fs) != 0) { return false; }
    switch (static_cast<u32>(fs.f_type)) {
        case 0x0000ef53u:  // ext2, ext3, ext4
        case 0x9123683eu:  // btrfs
        case 0x58465342u:  // xfs
        case 0x01021994u:  // tmpfs
        case 0x858458f6u:  // ramfs
        case 0x794c7630u:  // overlayfs
        case 0x2fc12fc1u:  // zfs
        case 0xf2f52010u:  // f2fs
        case 0xca451a4eu:  // bcachefs
        case 0x3153464au:  // jfs
            return true;
        default:
            return false;
    }
#else
    (void)path;
    (void)len;
    return false;
#endif
}

/// Whether the directory \p path is a link to another. readdir says so itself
/// but on Windows, where a junction or a link has a directory's type.
inline bool is_dir_link(const char *path, usize len) {
#if defined(_WIN32)
    return win32::is_dir_link(path, len);
#else
    (void)path;
    (void)len;
    return false;
#endif
}

#if defined(__APPLE__) || defined(__linux__)
/// The names of \p path's extended attributes, each with its NUL; none on a
/// file system without them. False when they cannot be read.
inline bool xattr_names(const char *path, ::std::string &out) {
#if defined(__APPLE__)
    auto list = [path](char *to, size_t n) { return ::listxattr(path, to, n, 0); };
#else
    auto list = [path](char *to, size_t n) { return ::listxattr(path, to, n); };
#endif
    out.clear();
    ssize_t n = list(nullptr, 0);
    if (n <= 0) { return n == 0 || errno == ENOTSUP; }
    out.resize(static_cast<size_t>(n));
    n = list(out.data(), out.size());
    if (n < 0) { return false; }
    out.resize(static_cast<size_t>(n));
    return true;
}

/// The value of \p path's extended attribute \p name. False when it cannot be
/// read.
inline bool xattr_value(const char *path, const char *name, ::std::string &out) {
#if defined(__APPLE__)
    auto get = [path, name](char *to, size_t n) { return ::getxattr(path, name, to, n, 0, 0); };
#else
    auto get = [path, name](char *to, size_t n) { return ::getxattr(path, name, to, n); };
#endif
    out.clear();
    ssize_t n = get(nullptr, 0);
    if (n <= 0) { return n == 0; }
    out.resize(static_cast<size_t>(n));
    n = get(out.data(), out.size());
    if (n < 0) { return false; }
    out.resize(static_cast<size_t>(n));
    return true;
}
#endif

/// Whether \p a and \p b have the same extended attributes, names and values;
/// what cannot be read is a difference. On Linux an access list is one of
/// them. macOS keeps it apart, and there a file with one is never the same.
/// True where the host has neither.
inline bool same_attributes(const char *a, usize a_len, const char *b, usize b_len) {
#if defined(__APPLE__) || defined(__linux__)
    ::std::string pa(a, a_len), pb(b, b_len), na, nb, va, vb;
#if defined(__APPLE__)
    for (const ::std::string *p : {&pa, &pb}) {
        errno = 0;
        if (acl_t acl = ::acl_get_file(p->c_str(), ACL_TYPE_EXTENDED)) {
            ::acl_free(acl);
            return false;
        }
        if (errno != ENOENT && errno != ENOTSUP && errno != EOPNOTSUPP) { return false; }
    }
#endif
    if (!xattr_names(pa.c_str(), na) || !xattr_names(pb.c_str(), nb) || na.size() != nb.size()) {
        return false;
    }
    // equal lengths, and each name of one is in the other: the same names
    for (size_t i = 0; i < na.size(); i += ::strlen(&na[i]) + 1) {
        if (!xattr_value(pa.c_str(), &na[i], va) || !xattr_value(pb.c_str(), &na[i], vb)
            || va != vb) {
            return false;
        }
    }
#else
    (void)a;
    (void)a_len;
    (void)b;
    (void)b_len;
#endif
    return true;
}

/// The user this process acts as: what one user can read another may not.
/// 0 on Windows, whose caches are per user.
inline u64 effective_user() {
#if defined(_WIN32)
    return 0;
#else
    return static_cast<u64>(::geteuid());
#endif
}

}  // namespace kairo
