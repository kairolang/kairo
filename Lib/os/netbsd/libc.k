/// --- The Kairo Project ----------------------- Lib/os/netbsd/libc.k --- ///
///
///   What NetBSD's libc has beyond os::posix, or with a signature of
///   its own: kevent, the atomic-CLOEXEC descriptor calls, fdatasync and
///   preallocation, the absolute-deadline sleep, getrandom and arc4random,
///   the futex system call, sysctl and thread names.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

eval if defined!(__NetBSD__) {
    ffi "c++" import "../include/netbsd.hh" as c

    import builtin::ctypes::c_char
    import os::posix::types::*

    /// `struct kevent`. Its field types differ per OS (`udata` is `void*`
    /// everywhere, `filter` and `flags` are 32-bit on NetBSD).
    pub type Kevent = c::os::kevent_t

    pub inline fn kqueue() -> i32 {
        return c::kqueue()
    }

    // --- handles ----------------------------------------------------------

    /// dup2 with O_CLOEXEC in `flags`, atomically.
    pub inline fn dup3(fd: i32, newfd: i32, flags: i32) -> i32 {
        return c::dup3(fd, newfd, flags)
    }

    // --- files ------------------------------------------------------------

    pub inline fn fdatasync(fd: i32) -> i32 {
        return c::fdatasync(fd)
    }

    /// Returns an error number (not -1 and errno).
    pub inline fn posix_fallocate(fd: i32, off: i64, len: i64) -> i32 {
        return c::posix_fallocate(fd, off, len)
    }

    // --- pipes and sockets ------------------------------------------------

    /// `fds` is two ints; `flags` takes O_CLOEXEC and O_NONBLOCK.
    pub inline fn pipe2(fds: unsafe *i32, flags: i32) unsafe -> i32 {
        return c::pipe2(fds, flags)
    }

    /// accept with SOCK_CLOEXEC and SOCK_NONBLOCK in `flags`.
    pub inline fn accept4(fd:    i32,
                          addr:  unsafe *SockAddr,
                          len:   unsafe *SockLen,
                          flags: i32) unsafe -> i32 {
        return c::accept4(fd, addr, len, flags)
    }

    /// accept4 that also sets the signal mask for the wait (`sigmask` may be
    /// null).
    pub inline fn paccept(fd:      i32,
                          addr:    unsafe *SockAddr,
                          len:     unsafe *SockLen,
                          sigmask: unsafe *const SigSet,
                          flags:   i32) unsafe -> i32 {
        return c::paccept(fd, addr, len, sigmask, flags)
    }

    // --- polling ----------------------------------------------------------

    /// Applies `changes`, then waits for up to `nevents` events until
    /// `timeout` (null: forever). Returns the number of events, or -1. The
    /// counts are size_t here, int on the other systems.
    pub inline fn kevent(kq:       i32,
                         changes:  unsafe *const Kevent,
                         nchanges: usize,
                         events:   unsafe *Kevent,
                         nevents:  usize,
                         timeout:  unsafe *const Timespec) unsafe -> i32 {
        return c::kevent(kq, changes, nchanges, events, nevents, timeout)
    }

    // --- wait/wake --------------------------------------------------------

    /// The __futex system call, Linux's futex ABI: FUTEX_WAIT and FUTEX_WAKE
    /// or'd with FUTEX_PRIVATE_FLAG. -1 and errno on failure.
    pub inline fn futex(uaddr:     unsafe *i32,
                        operation: i32,
                        val:       i32,
                        timeout:   unsafe *const Timespec,
                        uaddr2:    unsafe *i32,
                        val2:      i32,
                        val3:      i32) unsafe -> i32 {
        return c::os::futex(uaddr, operation, val, timeout, uaddr2, val2, val3)
    }

    // --- time -------------------------------------------------------------

    /// `flags` is 0 or TIMER_ABSTIME. Returns an error number (not -1 and
    /// errno).
    pub inline fn clock_nanosleep(clock: ClockId,
                                  flags: i32,
                                  req:   unsafe *const Timespec,
                                  rem:   unsafe *Timespec) unsafe -> i32 {
        return c::clock_nanosleep(clock, flags, req, rem)
    }

    // --- random -----------------------------------------------------------

    /// `flags` takes GRND_NONBLOCK, GRND_RANDOM and GRND_INSECURE.
    pub inline fn getrandom(buf: unsafe *void, len: usize, flags: u32) unsafe -> isize {
        return c::getrandom(buf, len, flags)
    }

    /// Never fails.
    pub inline fn arc4random_buf(buf: unsafe *void, len: usize) unsafe {
        c::arc4random_buf(buf, len)
    }

    // --- threads ----------------------------------------------------------

    /// The calling LWP's id. C's `_lwp_self`, renamed because a Kairo name
    /// with a leading underscore warns (SC005W) in every importer.
    pub inline fn lwp_self() -> i32 {
        return c::_lwp_self()
    }

    /// The child changes to `path` when the actions run (NetBSD 10).
    pub inline fn posix_spawn_file_actions_addchdir(actions: unsafe *PosixSpawnFileActions,
                                                    path:    unsafe *const c_char) unsafe -> i32 {
        return c::posix_spawn_file_actions_addchdir(actions, path)
    }

    /// `name` is a printf format with one `%s`/`%p`-style argument `arg`
    /// (null for none); the result is at most PTHREAD_MAX_NAMELEN_NP bytes.
    pub inline fn pthread_setname_np(handle: PthreadT,
                                     name:   unsafe *const c_char,
                                     arg:    unsafe *void) unsafe -> i32 {
        return c::pthread_setname_np(handle, name, arg)
    }

    // --- system information -----------------------------------------------

    /// KERN_PROC_PATHNAME is { CTL_KERN, KERN_PROC_ARGS, -1,
    /// KERN_PROC_PATHNAME }; the online CPU count is { CTL_HW, HW_NCPUONLINE }.
    pub inline fn sysctl(name:    unsafe *const i32,
                         namelen: u32,
                         old:     unsafe *void,
                         oldlen:  unsafe *usize,
                         newval:  unsafe *const void,
                         newlen:  usize) unsafe -> i32 {
        return c::sysctl(name, namelen, old, oldlen, newval, newlen)
    }

    pub inline fn sysctlbyname(name:   unsafe *const c_char,
                               old:    unsafe *void,
                               oldlen: unsafe *usize,
                               newval: unsafe *const void,
                               newlen: usize) unsafe -> i32 {
        return c::sysctlbyname(name, old, oldlen, newval, newlen)
    }
}
