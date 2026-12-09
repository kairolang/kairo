/// --- The Kairo Project ----------------------- Lib/os/darwin/libc.k --- ///
///
///   What macOS's libSystem has beyond os::posix, or with a signature
///   of its own: kevent, the ulock address wait and wake, the uptime clock,
///   getentropy, the executable path, sysctl and thread names.
///
///   macOS has no pipe2, accept4, SOCK_CLOEXEC or SOCK_NONBLOCK: a caller
///   sets FD_CLOEXEC and O_NONBLOCK with fcntl after pipe, socket or
///   accept, which leaves a window in which a concurrent fork and exec
///   inherits the descriptor. fdatasync has no declaration in the SDK;
///   fcntl(F_FULLFSYNC) is the full flush.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

eval if defined!(__APPLE__) {
    ffi "c++" import "../include/darwin.hh" as c

    import builtin::ctypes::c_char
    import os::posix::types::*

    /// `struct kevent`. Its field types differ per OS (`udata` is `void*`
    /// everywhere, `filter` and `flags` are 32-bit on NetBSD).
    pub type Kevent = c::os::kevent_t

    /// The path the open file `fd` names now, into `buffer` (MAXPATHLEN
    /// bytes, terminated): fcntl(F_GETPATH). 0, or -1 with errno.
    pub inline fn fcntl_getpath(fd: i32, buffer: unsafe *c_char) unsafe -> i32 {
        return c::os::fcntl_getpath(fd, buffer)
    }

    pub inline fn kqueue() -> i32 {
        return c::kqueue()
    }

    // --- polling ----------------------------------------------------------

    /// Applies `changes`, then waits for up to `nevents` events until
    /// `timeout` (null: forever). Returns the number of events, or -1.
    pub inline fn kevent(kq:       i32,
                         changes:  unsafe *const Kevent,
                         nchanges: i32,
                         events:   unsafe *Kevent,
                         nevents:  i32,
                         timeout:  unsafe *const Timespec) unsafe -> i32 {
        return c::kevent(kq, changes, nchanges, events, nevents, timeout)
    }

    // --- wait/wake --------------------------------------------------------

    /// Sleeps while the value at `addr` equals `value`. `operation` is a
    /// UL_* operation or'd with ULF_* flags; `timeout_us` is microseconds,
    /// 0 for none. With ULF_NO_ERRNO the error comes back as -errno.
    pub inline fn ulock_wait(operation:  u32,
                             addr:       unsafe *void,
                             value:      u64,
                             timeout_us: u32) unsafe -> i32 {
        return c::__ulock_wait(operation, addr, value, timeout_us)
    }

    /// As `ulock_wait`, with a 64-bit timeout in nanoseconds.
    pub inline fn ulock_wait2(operation:  u32,
                              addr:       unsafe *void,
                              value:      u64,
                              timeout_ns: u64,
                              value2:     u64) unsafe -> i32 {
        return c::__ulock_wait2(operation, addr, value, timeout_ns, value2)
    }

    /// Wakes one waiter on `addr`, or all with ULF_WAKE_ALL. With
    /// ULF_NO_ERRNO, no waiter is -ENOENT.
    pub inline fn ulock_wake(operation: u32, addr: unsafe *void, wake_value: u64) unsafe -> i32 {
        return c::__ulock_wake(operation, addr, wake_value)
    }

    // --- time -------------------------------------------------------------

    /// The clock in nanoseconds, 0 on failure. CLOCK_UPTIME_RAW is the
    /// monotonic clock that stops while the machine sleeps.
    pub inline fn clock_gettime_nsec_np(clock: ClockId) -> u64 {
        return c::clock_gettime_nsec_np(clock)
    }

    // --- random -----------------------------------------------------------

    /// Fills `buf` from the kernel's generator; `len` is at most 256 (EIO
    /// above that).
    pub inline fn getentropy(buf: unsafe *void, len: usize) unsafe -> i32 {
        return c::getentropy(buf, len)
    }

    // --- processes --------------------------------------------------------

    /// The main executable's path (not resolved: may hold symlinks or `..`).
    /// -1 when `*bufsize` is too small, and `*bufsize` is then the size
    /// needed. C's `_NSGetExecutablePath`, renamed because a Kairo name with
    /// a leading underscore warns (SC005W) in every importer.
    pub inline fn ns_get_executable_path(buf: unsafe *c_char, bufsize: unsafe *u32) unsafe -> i32 {
        return c::_NSGetExecutablePath(buf, bufsize)
    }

    /// The argument count the program was started with. C's `*_NSGetArgc()`.
    pub inline fn ns_get_argc() -> i32 {
        return c::os::ns_get_argc()
    }

    /// The argument vector the program was started with. C's `*_NSGetArgv()`.
    pub inline fn ns_get_argv() -> unsafe *unsafe *c_char {
        return c::os::ns_get_argv()
    }

    /// As posix_spawn_file_actions_addchdir (macOS 10.15): the child
    /// changes to `path` when the actions run.
    pub inline fn posix_spawn_file_actions_addchdir_np(actions: unsafe *PosixSpawnFileActions,
                                                       path:    unsafe *const c_char) unsafe -> i32 {
        return c::posix_spawn_file_actions_addchdir_np(actions, path)
    }

    // --- files ------------------------------------------------------------

    /// Makes `dst` a copy-on-write clone of `src` (APFS); `dst` must not
    /// exist. ENOTSUP on a file system without clones, EXDEV across
    /// volumes.
    pub inline fn clonefile(src:   unsafe *const c_char,
                            dst:   unsafe *const c_char,
                            flags: u32) unsafe -> i32 {
        return c::clonefile(src, dst, flags)
    }

    /// Copies what `flags` names (COPYFILE_DATA, COPYFILE_ALL, ...) from
    /// the open file `from` to `to`. `state` may be null.
    pub inline fn fcopyfile(from: i32, to: i32, state: unsafe *void, flags: u32) unsafe -> i32 {
        return c::fcopyfile(from, to, state as c::copyfile_state_t, flags)
    }

    pub eval COPYFILE_ALL:   u32 = c::os::copyfile_all
    pub eval COPYFILE_DATA:  u32 = c::os::copyfile_data
    pub eval CLONE_NOFOLLOW: u32 = c::os::clone_nofollow

    // --- threads ----------------------------------------------------------

    /// The system-wide id of thread `handle` (null: the caller).
    pub inline fn pthread_threadid_np(handle: PthreadT, id: unsafe *u64) unsafe -> i32 {
        return c::pthread_threadid_np(handle, id)
    }

    /// Names the calling thread (macOS names only the caller); `name` is
    /// at most 63 bytes before its NUL.
    pub inline fn pthread_setname_np(name: unsafe *const c_char) unsafe -> i32 {
        return c::pthread_setname_np(name)
    }

    // --- system information -----------------------------------------------

    pub inline fn sysctl(name:    unsafe *i32,
                         namelen: u32,
                         old:     unsafe *void,
                         oldlen:  unsafe *usize,
                         newval:  unsafe *void,
                         newlen:  usize) unsafe -> i32 {
        return c::sysctl(name, namelen, old, oldlen, newval, newlen)
    }

    /// By name, as "hw.activecpu" (the CPUs available to the process).
    pub inline fn sysctlbyname(name:   unsafe *const c_char,
                               old:    unsafe *void,
                               oldlen: unsafe *usize,
                               newval: unsafe *void,
                               newlen: usize) unsafe -> i32 {
        return c::sysctlbyname(name, old, oldlen, newval, newlen)
    }
}
