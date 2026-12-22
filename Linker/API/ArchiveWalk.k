/// --- The Kairo Project ----------------------------- API/ArchiveWalk.k --- ///
///
///   walk_archive: the members of an archive, damaged or not. The only place
///   the linking library steps through one.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "Native/Types.hh" // sref
ffi "c++" import "llvm/ADT/StringRef.h"
ffi "c++" import "llvm/Object/Archive.h"
ffi "c++" import "llvm/Support/Error.h"
ffi "c++" import "llvm/Support/MemoryBuffer.h"
ffi "c++" import "system_error"

import std

/// Calls `visit` with each member of the archive `ref`, in order, until it
/// returns false. False when LLVM cannot read `ref` as an archive. A member's
/// buffer lives only for its call: a thin archive's reader owns it.
pub fn walk_archive(ref: llvm::MemoryBufferRef, visit: fn(llvm::MemoryBufferRef) -> bool) -> bool {
    var ar = llvm::object::Archive::create(ref)
    if !(ar as bool) {
        llvm::consumeError(ar.takeError())
        return false
    }

    // a success Error typed Error: Error::success() is an ErrorSuccess,
    // which does not convert
    var ok: cxx::std::error_code
    var err                      = llvm::errorCodeToError(ok)
    // LLVM takes a member's size as it is written, and reads a BSD long name
    // ("#1/N") by it. A member that runs past the archive's end, or such a
    // name in a thin archive, which holds none, ends the walk: it is lld's
    // to report. A thin archive stores its tables alone, so theirs are the only
    // sizes in it to hold against its end: any other is an outside file's. The
    // step to the next member reads the name too, so the loop must leave before
    // it, which a ranged `for` does not. Such a name on the first member
    // crashes in Archive::create, as it does in lld.
    for var it = ar.get()->child_begin(&err); it != ar.get()->child_end(); ++it {
        var c    = *it
        var raw  = c.getRawName()
        var size = c.getSize()
        if !(raw as bool) || !(size as bool) {
            llvm::consumeError(raw.takeError())
            llvm::consumeError(size.takeError())
            break
        }

        var name = raw.get()
        var table = name == kairo::sref("/")
            || name == kairo::sref("//")
            || name == kairo::sref("/SYM64/")
        var past = c.getDataOffset() + size.get() > (ref.getBufferSize() as u64)
        if ar.get()->isThin() && !table {
            past = name.starts_with(kairo::sref("#1/"))
        }

        if past {
            break
        }

        var cb = c.getMemoryBufferRef()
        if !(cb as bool) {
            llvm::consumeError(cb.takeError())
            continue
        }

        if !visit(cb.get()) {
            break
        }
    }

    // a member past a malformed header is lld's to report
    llvm::consumeError(std::move(err))
    return true
}
