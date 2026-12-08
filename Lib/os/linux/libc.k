/// --- The Kairo Project ------------------------ Lib/os/linux/libc.k --- ///
///
///   The parts of the Linux platform that go through libc (glibc or musl):
///   threads, process spawn, signal handlers, the dynamic loader, process
///   exit, the auxiliary vector, the environment, the vDSO clock, and DNS.
///   Each function is libc's own, under its own name and C signature; these
///   return what libc returns and report errors the way libc does (errno, or
///   an error number as the result for pthread_* and posix_spawn*).
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

eval if defined!(__linux__) {
    ffi "c++" import "../include/linux.hh" as c

    import builtin::ctypes::c_char
    import os::posix::types::*
    import self::sys::*
    import self::types::*

    // --- threads ----------------------------------------------------------

    /// `name` is at most 16 bytes with its NUL; a longer one is ERANGE.
    pub inline fn pthread_setname_np(handle: PthreadT, name: unsafe *const c_char) unsafe -> i32 {
        return c::pthread_setname_np(handle, name)
    }

    // --- processes --------------------------------------------------------

    /// Starts a child that shares this process's memory and runs `child(arg)`
    /// on `stack` (its top) while the caller sleeps, until the child calls
    /// execve or exits: libc's clone with CLONE_VM | CLONE_VFORK |
    /// CLONE_PIDFD | SIGCHLD. Returns the child's pid, or -1 with errno.
    /// From Linux 5.2 the kernel stores a pidfd at `pidfd`; an older kernel
    /// leaves it as it was. The child must touch nothing the parent uses:
    /// raw syscalls only, no errno, no allocation, all signals blocked
    /// until its handlers are reset.
    pub inline fn clone_vfork(child: CloneFn,
                              stack: unsafe *void,
                              arg:   unsafe *void,
                              pidfd: unsafe *i32) unsafe -> i32 {
        return c::os::clone_vfork(child, stack, arg, pidfd)
    }

    // --- signals ----------------------------------------------------------

    /// Sets `act`'s sa_handler (a macro over a union member in libc, which
    /// Kairo cannot name). Clears SA_SIGINFO's handler.
    pub inline fn sigaction_set_handler(act: unsafe *Sigaction, handler: SigHandler) unsafe {
        c::os::sigaction_set_handler(act, handler)
    }

    /// Sets `act`'s sa_sigaction, the handler SA_SIGINFO calls.
    pub inline fn sigaction_set_sigaction(act: unsafe *Sigaction, handler: SigInfoHandler) unsafe {
        c::os::sigaction_set_sigaction(act, handler)
    }

    /// SIGRTMIN and SIGRTMAX are libc calls: libc keeps the lowest realtime
    /// signals for itself.
    pub inline fn sigrtmin() -> i32 {
        return c::os::sigrtmin()
    }

    pub inline fn sigrtmax() -> i32 {
        return c::os::sigrtmax()
    }

    // --- process information ----------------------------------------------

    /// The auxiliary vector's value for an AT_* key, or 0 (errno ENOENT).
    pub inline fn getauxval(kind: usize) -> usize {
        return c::os::auxval(kind)
    }

    /// libc's `environ`: the null-terminated array of "NAME=value" strings.
    pub inline fn environ() unsafe -> unsafe *unsafe *c_char {
        return c::environ
    }

    // --- time -------------------------------------------------------------

    /// libc's clock_gettime: answered from the vDSO without a syscall for the
    /// common clocks. Takes libc's `Timespec`, not `KernelTimespec`.
    pub inline fn libc_clock_gettime(clockid: i32, tp: unsafe *Timespec) unsafe -> i32 {
        return c::clock_gettime(clockid, tp)
    }
}
