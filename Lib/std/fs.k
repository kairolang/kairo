/// --- The Kairo Project ------------------------------------ Lib/std/fs.k --- ///
///
///   std::fs: whole files, named by `string` paths, on sys::fs and sys::handle.
///   A bare freestanding target has no file system: the import of sys::fs
///   fails the build there with that reason.
///
///   A read goes on until the OS reports the end of the file and never trusts a
///   size asked for beforehand, so a file that grows, a pipe and a file that
///   reports size 0 are read whole.
///
///   The error types are sys::error's, so `std::fs::NotFound` and
///   `sys::error::NotFound` are one type.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import sys::error::*
pub import sys::error::{
    AlreadyExists,
    ErrorKind,
    IoError,
    NotFound,
    PermissionDenied,
    Unsupported,
}
import sys::fs as sys_fs
import sys::handle
import sys::os_str::OsStr

// The buffer grows by this many bytes when it is full, and a read call is
// given what is left of it, so a call after a short read is given less.
priv eval READ_BLOCK: usize = 65536

priv fn read_all(const path: string) panic(FsError!) -> [u8] {
    var file = sys_fs::open(OsStr::of(path), sys_fs::OpenOptions { read: true })
    // Asked of the open handle: the targets differ in what reading a directory
    // does (an error, raw records, a trap), so none of them is asked to. Where
    // the OS refuses the question (a device can), the read decides.
    const meta: sys_fs::Metadata? = try sys_fs::handle_metadata(file.raw()) catch => null
    if meta? && meta.file_type == sys_fs::FileType::Dir {
        panic IoError { kind: ErrorKind::IsADirectory, code: 0 }
    }

    var bytes: [u8]
    var used:  usize = 0
    loop {
        if bytes.size() == used {
            bytes.resize(used + READ_BLOCK)
        }

        var   room: [u8;] = bytes[used..bytes.size()]
        const n           = handle::read(file.raw(), &room)
        if n == 0 {
            break
        }

        used += n
    }

    bytes.truncate(used)
    return bytes
}

priv fn write_all(const path: string, const bytes: [const u8;]) panic(FsError!) {
    var file = sys_fs::open(
        OsStr::of(path),
        sys_fs::OpenOptions { read: false, write: true, create: true, truncate: true },
    )

    var at: usize = 0
    while at < bytes.size() {
        const n = handle::write(file.raw(), bytes[at..bytes.size()])
        if n == 0 {
            // no progress and no code from the OS: stop, never spin
            panic IoError { kind: ErrorKind::Other, code: 0 }
        }

        at += n
    }

    // a file system may report a failed write only at close
    handle::close(file)
}

/// The bytes of the file at `path`, or null when it cannot be read.
pub fn read(const path: string) -> [u8]? {
    return try read_all(path) catch => null
}

/// The bytes of the file at `path`.
pub fn try_read(const path: string) panic(
    NotFound,
    AlreadyExists,
    PermissionDenied,
    Unsupported,
    IoError,
) -> [u8] {
    return read_all(path)
}

/// The text of the file at `path`, or null when it cannot be read or is not
/// UTF-8.
pub fn read_to_string(const path: string) -> string? {
    var bytes? = read(path)
    if !bytes? {
        return null
    }

    return string::from_utf8(bytes)
}

/// The text of the file at `path`. Bytes that are not UTF-8 raise `Utf8Error`.
pub fn try_read_to_string(const path: string) panic(
    NotFound,
    AlreadyExists,
    PermissionDenied,
    Unsupported,
    IoError,
    Utf8Error,
) -> string {
    return string::try_from_utf8(read_all(path))
}

/// Makes the file at `path` hold exactly `bytes`, creating it or cutting what
/// it held. False on failure, which can leave a partial file.
pub fn write(const path: string, const bytes: [const u8;]) -> bool {
    try {
        write_all(path, bytes)
    } catch {
        return false
    }

    return true
}

/// Makes the file at `path` hold exactly `bytes`, creating it or cutting what
/// it held. A failure part-way leaves a partial file.
pub fn try_write(const path: string, const bytes: [const u8;]) panic(
    NotFound,
    AlreadyExists,
    PermissionDenied,
    Unsupported,
    IoError,
) {
    write_all(path, bytes)
}
