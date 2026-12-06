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
    ffi "c++" import "../include/kos/linux.hh" as c

    pub import self::consts::*
    import std::ctypes::c_char
    pub import self::types::*

    // --- errno ------------------------------------------------------------

    /// errno of the calling thread.
    pub inline fn err() -> i32 {
        return c::kos::err()
    }

    pub inline fn set_err(e: i32) {
        c::kos::set_err(e)
    }

    // --- threads ----------------------------------------------------------

    pub inline fn pthread_create(handle: unsafe *PthreadT,
                                 attr:   unsafe *const PthreadAttr,
                                 start:  unsafe fn(unsafe *void) -> unsafe *void,
                                 arg:    unsafe *void) unsafe -> i32 {
        return c::pthread_create(handle, attr, start, arg)
    }

    /// `retval` may be null.
    pub inline fn pthread_join(handle: PthreadT, retval: unsafe *unsafe *void) unsafe -> i32 {
        return c::pthread_join(handle, retval)
    }

    pub inline fn pthread_detach(handle: PthreadT) -> i32 {
        return c::pthread_detach(handle)
    }

    pub inline fn pthread_self() -> PthreadT {
        return c::pthread_self()
    }

    pub inline fn pthread_attr_init(attr: unsafe *PthreadAttr) unsafe -> i32 {
        return c::pthread_attr_init(attr)
    }

    pub inline fn pthread_attr_destroy(attr: unsafe *PthreadAttr) unsafe -> i32 {
        return c::pthread_attr_destroy(attr)
    }

    pub inline fn pthread_attr_setstacksize(attr: unsafe *PthreadAttr, size: usize) unsafe -> i32 {
        return c::pthread_attr_setstacksize(attr, size)
    }

    pub inline fn pthread_attr_setguardsize(attr: unsafe *PthreadAttr, size: usize) unsafe -> i32 {
        return c::pthread_attr_setguardsize(attr, size)
    }

    /// `name` is at most 16 bytes with its NUL; a longer one is ERANGE.
    pub inline fn pthread_setname_np(handle: PthreadT, name: unsafe *const c_char) unsafe -> i32 {
        return c::pthread_setname_np(handle, name)
    }

    // --- process spawn ----------------------------------------------------

    /// `argv` and `envp` are null-terminated arrays of C strings.
    pub inline fn posix_spawn(pid:     unsafe *PidT,
                              path:    unsafe *const c_char,
                              actions: unsafe *const PosixSpawnFileActions,
                              attr:    unsafe *const PosixSpawnAttr,
                              argv:    unsafe *const unsafe *c_char,
                              envp:    unsafe *const unsafe *c_char) unsafe -> i32 {
        return c::posix_spawn(pid, path, actions, attr, argv, envp)
    }

    /// As `posix_spawn`, searching PATH for `file`.
    pub inline fn posix_spawnp(pid:     unsafe *PidT,
                               file:    unsafe *const c_char,
                               actions: unsafe *const PosixSpawnFileActions,
                               attr:    unsafe *const PosixSpawnAttr,
                               argv:    unsafe *const unsafe *c_char,
                               envp:    unsafe *const unsafe *c_char) unsafe -> i32 {
        return c::posix_spawnp(pid, file, actions, attr, argv, envp)
    }

    pub inline fn posix_spawn_file_actions_init(actions: unsafe *PosixSpawnFileActions) unsafe -> i32 {
        return c::posix_spawn_file_actions_init(actions)
    }

    pub inline fn posix_spawn_file_actions_destroy(actions: unsafe *PosixSpawnFileActions) unsafe -> i32 {
        return c::posix_spawn_file_actions_destroy(actions)
    }

    pub inline fn posix_spawn_file_actions_addopen(actions: unsafe *PosixSpawnFileActions,
                                                   fd:      i32,
                                                   path:    unsafe *const c_char,
                                                   flags:   i32,
                                                   mode:    u32) unsafe -> i32 {
        return c::posix_spawn_file_actions_addopen(
            actions,
            fd,
            path,
            flags,
            mode,
        )
    }

    pub inline fn posix_spawn_file_actions_addclose(actions: unsafe *PosixSpawnFileActions,
                                                    fd:      i32) unsafe -> i32 {
        return c::posix_spawn_file_actions_addclose(actions, fd)
    }

    pub inline fn posix_spawn_file_actions_adddup2(actions: unsafe *PosixSpawnFileActions,
                                                   fd:      i32,
                                                   newfd:   i32) unsafe -> i32 {
        return c::posix_spawn_file_actions_adddup2(actions, fd, newfd)
    }

    pub inline fn posix_spawnattr_init(attr: unsafe *PosixSpawnAttr) unsafe -> i32 {
        return c::posix_spawnattr_init(attr)
    }

    pub inline fn posix_spawnattr_destroy(attr: unsafe *PosixSpawnAttr) unsafe -> i32 {
        return c::posix_spawnattr_destroy(attr)
    }

    pub inline fn posix_spawnattr_setsigmask(attr: unsafe *PosixSpawnAttr,
                                             mask: unsafe *const SigSet) unsafe -> i32 {
        return c::posix_spawnattr_setsigmask(attr, mask)
    }

    pub inline fn posix_spawnattr_setsigdefault(attr: unsafe *PosixSpawnAttr,
                                                set:  unsafe *const SigSet) unsafe -> i32 {
        return c::posix_spawnattr_setsigdefault(attr, set)
    }

    pub inline fn posix_spawnattr_setpgroup(attr:   unsafe *PosixSpawnAttr,
                                            pgroup: PidT) unsafe -> i32 {
        return c::posix_spawnattr_setpgroup(attr, pgroup)
    }

    /// `flags` is POSIX_SPAWN_* bits.
    pub inline fn posix_spawnattr_setflags(attr: unsafe *PosixSpawnAttr, flags: i16) unsafe -> i32 {
        return c::posix_spawnattr_setflags(attr, flags)
    }

    // --- signals ----------------------------------------------------------

    /// libc's sigaction, which installs its own SA_RESTORER trampoline.
    pub inline fn sigaction(sig:    i32,
                            act:    unsafe *const Sigaction,
                            oldact: unsafe *Sigaction) unsafe -> i32 {
        return c::sigaction(sig, act, oldact)
    }

    /// Sets `act`'s sa_handler (a macro over a union member in libc, which
    /// Kairo cannot name). Clears SA_SIGINFO's handler.
    pub inline fn sigaction_set_handler(act: unsafe *Sigaction, handler: SigHandler) unsafe {
        c::kos::sigaction_set_handler(act, handler)
    }

    /// Sets `act`'s sa_sigaction, the handler SA_SIGINFO calls.
    pub inline fn sigaction_set_sigaction(act: unsafe *Sigaction, handler: SigInfoHandler) unsafe {
        c::kos::sigaction_set_sigaction(act, handler)
    }

    pub inline fn sigemptyset(set: unsafe *SigSet) unsafe -> i32 {
        return c::sigemptyset(set)
    }

    pub inline fn sigaddset(set: unsafe *SigSet, sig: i32) unsafe -> i32 {
        return c::sigaddset(set, sig)
    }

    pub inline fn raise(sig: i32) -> i32 {
        return c::raise(sig)
    }

    /// SIG_DFL, SIG_IGN and SIG_ERR: casts of integers to a handler pointer.
    pub inline fn sig_dfl() -> SigHandler {
        return c::kos::sig_dfl()
    }

    pub inline fn sig_ign() -> SigHandler {
        return c::kos::sig_ign()
    }

    pub inline fn sig_err() -> SigHandler {
        return c::kos::sig_err()
    }

    /// SIGRTMIN and SIGRTMAX are libc calls: libc keeps the lowest realtime
    /// signals for itself.
    pub inline fn sigrtmin() -> i32 {
        return c::kos::sigrtmin()
    }

    pub inline fn sigrtmax() -> i32 {
        return c::kos::sigrtmax()
    }

    // --- dynamic loading --------------------------------------------------

    pub inline fn dlopen(file: unsafe *const c_char, mode: i32) unsafe -> unsafe *void {
        return c::dlopen(file, mode)
    }

    pub inline fn dlsym(handle: unsafe *void, name: unsafe *const c_char) unsafe -> unsafe *void {
        return c::dlsym(handle, name)
    }

    pub inline fn dlclose(handle: unsafe *void) unsafe -> i32 {
        return c::dlclose(handle)
    }

    /// The last dl* error of this thread as a C string, or null; clears it.
    pub inline fn dlerror() unsafe -> unsafe *c_char {
        return c::dlerror()
    }

    /// The RTLD_DEFAULT and RTLD_NEXT pseudo-handles for dlsym.
    pub inline fn rtld_default() unsafe -> unsafe *void {
        return c::kos::rtld_default()
    }

    pub inline fn rtld_next() unsafe -> unsafe *void {
        return c::kos::rtld_next()
    }

    // --- exit -------------------------------------------------------------

    /// Runs atexit handlers and flushes stdio, then ends the process.
    pub inline fn exit(status: i32) -> ! {
        c::exit(status)
    }

    /// C's `_exit`: ends the process at once, no handlers, no flush. Renamed
    /// because a Kairo name with a leading underscore warns (SC005W) in every
    /// importer.
    pub inline fn exit_now(status: i32) -> ! {
        c::_exit(status)
    }

    pub inline fn abort() -> ! {
        c::abort()
    }

    // --- process information ----------------------------------------------

    /// The auxiliary vector's value for an AT_* key, or 0 (errno ENOENT).
    pub inline fn getauxval(kind: usize) -> usize {
        return c::kos::auxval(kind)
    }

    /// libc's `environ`: the null-terminated array of "NAME=value" strings.
    pub inline fn environ() unsafe -> unsafe *unsafe *c_char {
        return c::environ
    }

    pub inline fn isatty(fd: i32) -> i32 {
        return c::isatty(fd)
    }

    // --- paths ------------------------------------------------------------

    /// The canonical absolute path: symlinks, "." and ".." resolved through
    /// the filesystem. `resolved` holds PATH_MAX bytes; null for a buffer
    /// libc mallocs. Null on failure, with errno set.
    pub inline fn realpath(path:     unsafe *const c_char,
                           resolved: unsafe *c_char) unsafe -> unsafe *c_char {
        return c::realpath(path, resolved)
    }

    // --- time -------------------------------------------------------------

    /// libc's clock_gettime: answered from the vDSO without a syscall for the
    /// common clocks. Takes libc's `Timespec`, not `KernelTimespec`.
    pub inline fn libc_clock_gettime(clockid: i32, tp: unsafe *Timespec) unsafe -> i32 {
        return c::clock_gettime(clockid, tp)
    }

    // --- name resolution --------------------------------------------------

    /// Free `*res` with `freeaddrinfo`. The result is an EAI_* code, 0 on
    /// success; EAI_SYSTEM means errno has the cause.
    pub inline fn getaddrinfo(node:    unsafe *const c_char,
                              service: unsafe *const c_char,
                              hints:   unsafe *const AddrInfo,
                              res:     unsafe *unsafe *AddrInfo) unsafe -> i32 {
        return c::getaddrinfo(node, service, hints, res)
    }

    pub inline fn freeaddrinfo(res: unsafe *AddrInfo) unsafe {
        c::freeaddrinfo(res)
    }

    pub inline fn gai_strerror(code: i32) unsafe -> unsafe *const c_char {
        return c::gai_strerror(code)
    }
}
