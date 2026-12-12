/// --- The Kairo Project ---------------------- Lib/os/freebsd/libc.k --- ///
///
///   What FreeBSD's libc has beyond os::posix, or with a signature of
///   its own: kevent, the atomic-CLOEXEC descriptor calls, fdatasync and
///   preallocation, the absolute-deadline sleep, getrandom, the umtx wait and
///   wake, process descriptors, CPU affinity, sysctl, thread names and the aux
///   vector.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

eval if defined!(__FreeBSD__) {
    ffi "c++" import "../include/freebsd.hh" as c

    import builtin::ctypes::c_char
    import self::misc
    import os::posix::types::*
    import self::types::*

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

    /// Closes (or with CLOSE_RANGE_CLOEXEC marks) every descriptor from
    /// `first` to `last`.
    pub inline fn close_range(first: u32, last: u32, flags: i32) -> i32 {
        return c::close_range(first, last, flags)
    }

    // --- files ------------------------------------------------------------

    pub inline fn fdatasync(fd: i32) -> i32 {
        return c::fdatasync(fd)
    }

    /// Returns an error number (not -1 and errno).
    pub inline fn posix_fallocate(fd: i32, off: i64, len: i64) -> i32 {
        return c::posix_fallocate(fd, off, len)
    }

    /// Either offset may be null to use and advance the file's own.
    pub inline fn copy_file_range(infd:   i32,
                                  inoff:  unsafe *i64,
                                  outfd:  i32,
                                  outoff: unsafe *i64,
                                  len:    usize,
                                  flags:  u32) unsafe -> isize {
        return c::copy_file_range(infd, inoff, outfd, outoff, len, flags)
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

    /// C's `_umtx_op`, renamed because a function name starting with `_`
    /// warns (SC005W) in every importer. UMTX_OP_WAIT_UINT_PRIVATE sleeps
    /// while the u32 at `obj` equals `val`, `uaddr2` an optional timeout
    /// (`uaddr` its size as an integer); UMTX_OP_WAKE_PRIVATE wakes `val`
    /// waiters.
    pub inline fn umtx_op(obj:       unsafe *void,
                          operation: i32,
                          val:       u64,
                          uaddr:     unsafe *void,
                          uaddr2:    unsafe *void) unsafe -> i32 {
        return c::_umtx_op(obj, operation, val, uaddr, uaddr2)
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

    /// `flags`: TFD_NONBLOCK, TFD_CLOEXEC.
    pub inline fn timerfd_create(clock: ClockId, flags: i32) -> i32 {
        return c::timerfd_create(clock, flags)
    }

    /// `flags`: 0 or TFD_TIMER_ABSTIME; `prev` may be null.
    pub inline fn timerfd_settime(fd:    i32,
                                  flags: i32,
                                  value: unsafe *const Itimerspec,
                                  prev:  unsafe *Itimerspec) unsafe -> i32 {
        return c::timerfd_settime(fd, flags, value, prev)
    }

    // --- inotify (FreeBSD 15 and later) -----------------------------------

    /// `flags`: IN_NONBLOCK, IN_CLOEXEC. Fails with EINVAL below FreeBSD 15,
    /// which has no inotify: the probe a caller makes before the other two.
    pub inline fn inotify_init1(flags: i32) -> i32 {
        return c::os::inotify_init1(flags)
    }

    /// The watch descriptor of `path`'s inode, `path` taken relative to
    /// `dfd` (AT_FDCWD or a directory); the same descriptor when the inode
    /// has one in `fd` already.
    pub inline fn inotify_add_watch_at(fd:   i32,
                                       dfd:  i32,
                                       path: unsafe *const c_char,
                                       mask: u32) unsafe -> i32 {
        return c::os::inotify_add_watch_at(
            misc::SYS_INOTIFY_ADD_WATCH_AT,
            fd,
            dfd,
            path,
            mask,
        )
    }

    pub inline fn inotify_rm_watch(fd: i32, wd: i32) -> i32 {
        return c::os::inotify_rm_watch(misc::SYS_INOTIFY_RM_WATCH, fd, wd)
    }

    // --- random -----------------------------------------------------------

    /// `flags` takes GRND_NONBLOCK and GRND_RANDOM.
    pub inline fn getrandom(buf: unsafe *void, len: usize, flags: u32) unsafe -> isize {
        return c::getrandom(buf, len, flags)
    }

    // --- processes --------------------------------------------------------

    /// fork returning a process descriptor in `*fd` (PD_CLOEXEC, PD_DAEMON
    /// in `flags`).
    pub inline fn pdfork(fd: unsafe *i32, flags: i32) unsafe -> PidT {
        return c::pdfork(fd, flags)
    }

    // --- threads ----------------------------------------------------------

    /// The calling thread's id, the one the kernel and debuggers show:
    /// what thr_self(2) writes.
    pub inline fn thr_self() -> i64 {
        return c::os::thr_self_id()
    }

    /// The child changes to `path` when the actions run (FreeBSD 13.1).
    pub inline fn posix_spawn_file_actions_addchdir_np(actions: unsafe *PosixSpawnFileActions,
                                                       path:    unsafe *const c_char) unsafe -> i32 {
        return c::posix_spawn_file_actions_addchdir_np(actions, path)
    }

    /// `name` is truncated to 19 bytes (MAXCOMLEN) by the kernel.
    pub inline fn pthread_setname_np(handle: PthreadT, name: unsafe *const c_char) unsafe -> i32 {
        return c::pthread_setname_np(handle, name)
    }

    // --- system information -----------------------------------------------

    /// The CPUs `level`/`which`/`id` may run on (CPU_LEVEL_WHICH,
    /// CPU_WHICH_PID, -1 for this process); count them with `cpu_count`.
    pub inline fn cpuset_getaffinity(level:   i32,
                                     which:   i32,
                                     id:      i64,
                                     setsize: usize,
                                     mask:    unsafe *CpuSet) unsafe -> i32 {
        return c::cpuset_getaffinity(level, which, id, setsize, mask)
    }

    /// KERN_PROC_PATHNAME is { CTL_KERN, KERN_PROC, KERN_PROC_PATHNAME, -1 }.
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

    /// The aux vector entry `aux` (AT_HWCAP ...) into the `buflen` bytes at
    /// `buf`: 0, or an errno (ENOENT: the kernel gave no such entry).
    pub inline fn elf_aux_info(aux: i32, buf: unsafe *void, buflen: i32) unsafe -> i32 {
        return c::elf_aux_info(aux, buf, buflen)
    }

    /// The aux vector's hardware-capability entries, for `elf_aux_info`.
    pub eval AT_HWCAP:  i32 = AT_HWCAP!
    pub eval AT_HWCAP2: i32 = AT_HWCAP2!

    // arm64's hardware-capability bits (sys/auxv.h), the values Linux uses
    eval if defined!(HWCAP_ASIMD) {
        pub eval HWCAP_ASIMD: u64 = HWCAP_ASIMD!
    }

    eval if defined!(HWCAP_AES) {
        pub eval HWCAP_AES: u64 = HWCAP_AES!
    }

    eval if defined!(HWCAP_PMULL) {
        pub eval HWCAP_PMULL: u64 = HWCAP_PMULL!
    }

    eval if defined!(HWCAP_SHA2) {
        pub eval HWCAP_SHA2: u64 = HWCAP_SHA2!
    }

    eval if defined!(HWCAP_CRC32) {
        pub eval HWCAP_CRC32: u64 = HWCAP_CRC32!
    }

    eval if defined!(HWCAP_ATOMICS) {
        pub eval HWCAP_ATOMICS: u64 = HWCAP_ATOMICS!
    }

    eval if defined!(HWCAP_SVE) {
        pub eval HWCAP_SVE: u64 = HWCAP_SVE!
    }

    eval if defined!(HWCAP2_SVE2) {
        pub eval HWCAP2_SVE2: u64 = HWCAP2_SVE2!
    }

    eval if defined!(HWCAP2_RNG) {
        pub eval HWCAP2_RNG: u64 = HWCAP2_RNG!
    }
}
