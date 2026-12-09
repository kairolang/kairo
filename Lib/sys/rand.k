/// --- The Kairo Project ----------------------------- Lib/sys/rand.k --- ///
///
///   sys::rand: bytes from the host's cryptographic random source. On UEFI
///   the firmware's RNG protocol, then the processor's; with no other OS the
///   processor's. A machine with no source raises Unsupported; an
///   architecture that cannot have one (riscv64 with no firmware) does not
///   build.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import module::cold
import module::error::*

eval if defined!(__linux__) {
    import os::linux::sys as linux_sys
    import os::posix::fcntl as posix_fcntl
    import os::posix::misc as posix_misc
    import os::posix::types as posix_types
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
//@ else:    machine_random(buf)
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
    @likely
    if n == size {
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
    // 1 once /dev/random has said the pool is seeded, process-wide; a race
    // costs one more wait that returns at once
    priv static pool_seeded: u8 = 0

    // /dev/urandom answers before the pool is seeded, so a program that runs
    // early in boot on a kernel with no getrandom would get bytes an
    // attacker can predict. /dev/random is readable once the pool is
    // seeded: wait for that before the first read of the other device, the
    // way the getrandom crate does.
    priv fn wait_pool_seeded() panic(FsError!) {
        var fd: isize = 0
        loop {
            fd = unsafe linux_sys::openat(
                posix_fcntl::AT_FDCWD,
                "/dev/random".c_str(),
                posix_fcntl::O_RDONLY | posix_fcntl::O_CLOEXEC,
                0,
            )

            if (fd as usize) < cold::ERR_MIN {
                break
            }

            cold::fs_neg_intr(fd)
        }

        var pfd: posix_types::PollFd
        pfd.fd      = fd as i32
        pfd.events  = posix_misc::POLLIN
        pfd.revents = 0
        var r: isize = 0
        loop {
            r = unsafe linux_sys::ppoll(unsafe &pfd, 1, &null, &null)
            if (r as usize) < cold::ERR_MIN || !cold::interrupted_neg(r) {
                break
            }
        }

        unsafe linux_sys::close(fd as i32)
        if (r as usize) >= cold::ERR_MIN {
            cold::fs_neg(r)
        }

        pool_seeded = 1
    }

    // A kernel before 3.17 has no getrandom: read the device instead.
    priv fn fill_some_linux(@inout buf: [u8;]) panic(FsError!) -> usize {
        if buf.size() == 0 {
            return 0
        }

        if pool_seeded == 0 {
            wait_pool_seeded()
        }

        var fd: isize = 0
        loop {
            fd = unsafe linux_sys::openat(
                posix_fcntl::AT_FDCWD,
                "/dev/urandom".c_str(),
                posix_fcntl::O_RDONLY | posix_fcntl::O_CLOEXEC,
                0,
            )

            if (fd as usize) < cold::ERR_MIN {
                break
            }

            cold::fs_neg_intr(fd)
        }

        var n: isize = 0
        loop {
            n = unsafe linux_sys::read(fd as i32, unsafe &buf[0], buf.size())
            if (n as usize) < cold::ERR_MIN || !cold::interrupted_neg(n) {
                break
            }
        }

        unsafe linux_sys::close(fd as i32)
        if (n as usize) >= cold::ERR_MIN {
            cold::fs_neg(n)
        }

        return n as usize
    }
}
