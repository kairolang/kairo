/// --- The Kairo Project ----------------------------- Lib/sys/rand.k --- ///
///
///   sys::rand: bytes from the host's cryptographic random source. On a
///   target with no OS the source is the processor's; a target whose
///   processor has none does not build.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import module::error::*
import module::cold

eval if defined!(__linux__) {
    import os::linux::sys as linux_sys
    import os::posix::fcntl as posix_fcntl
}

/// Fills the front of `buf` with random bytes and returns how many it
/// filled: at least one for a buffer that is not empty. One call to the
/// source, which gives short counts for large buffers on some hosts.
//@ linux:   getrandom(buf, 0) | hand
//@ darwin:  getentropy(buf) => cold::clamp_max(buf.size(), 256)
//@ freebsd: getrandom(buf, 0)
//@ netbsd:  arc4random_buf(buf) => buf.size()
//@ windows: BCryptGenRandom(null, buf, BCRYPT_USE_SYSTEM_PREFERRED_RNG) => cold::clamp_u32(buf.size()) as usize
//@ wasi:    random_get(buf) => buf.size()
//@ else:    cpu_random(buf)
prot inline fn fill_some(@inout buf: [u8;]) panic(FsError!) -> usize

/// Fills `buf` with random bytes. Waits only where the host's source is
/// not seeded yet (early in boot on Linux).
@always_inline
pub inline fn try_fill(@inout buf: [u8;]) panic(FsError!) {
    // one call fills the buffer every time but past 256 bytes, or when a
    // signal cuts the call short: the rest is out of line
    const size = buf.size()
    if size == 0 {
        return
    }

    const n = fill_some(&buf)
    @likely if n == size {
        return
    }

    fill_rest(buf.split_at_mut(n).1)
}

@cold_path @no_inline
priv fn fill_rest(rest: [u8;]) panic(FsError!) {
    var left = rest
    while left.size() != 0 {
        const n = fill_some(&left)
        left = left.split_at_mut(n).1
    }
}

/// Fills `buf` with random bytes; stops the program when the host has no
/// working source. `try_fill` raises instead.
@always_inline
pub inline fn fill(@inout buf: [u8;]) {
    try {
        try_fill(&buf)
    } catch {
        crash!("rand::fill: the host's random source failed")
    }
}

// --- by hand ----------------------------------------------------------------

eval if defined!(__linux__) {
    // A kernel before 3.17 has no getrandom: read the device instead.
    priv fn fill_some_linux(@inout buf: [u8;]) panic(FsError!) -> usize {
        if buf.size() == 0 { return 0 }
        var fd: isize = 0
        loop {
            fd = unsafe linux_sys::openat(posix_fcntl::AT_FDCWD, "/dev/urandom".c_str(), posix_fcntl::O_RDONLY | posix_fcntl::O_CLOEXEC, 0)
            if (fd as usize) < cold::ERR_MIN { break }
            cold::fs_neg_intr(fd)
        }
        var n: isize = 0
        loop {
            n = unsafe linux_sys::read(fd as i32, unsafe &buf[0], buf.size())
            if (n as usize) < cold::ERR_MIN || !cold::interrupted_neg(n) { break }
        }
        unsafe linux_sys::close(fd as i32)
        if (n as usize) >= cold::ERR_MIN { cold::fs_neg(n) }
        return n as usize
    }
}
