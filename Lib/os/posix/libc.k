/// --- The Kairo Project ------------------------ Lib/os/posix/libc.k --- ///
///
///   The libc functions macOS, FreeBSD and NetBSD all have with one C
///   signature: descriptors, memory, files and directories, pipes, polling,
///   time, sockets and name resolution, processes, threads, signals, the
///   dynamic loader, terminals and system information. Each is libc's own,
///   under its own name; it returns what libc returns and sets errno the way
///   libc does.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
    ffi "c++" import "../include/posix.hh" as c

    import builtin::ctypes::c_char
    import self::types::*

    // --- errno ------------------------------------------------------------

    /// errno of the calling thread.
    pub inline fn err() -> i32 {
        return c::os::err()
    }

    pub inline fn set_err(e: i32) {
        c::os::set_err(e)
    }

    // --- the entry's record -----------------------------------------------

    /// The argument count the program's entry recorded before any global
    /// initializer ran; 0 in a library loaded into a program that is not
    /// Kairo's.
    pub inline fn start_arg_count() -> i32 {
        return c::os::start_arg_count()
    }

    /// The argument vector the program's entry recorded, as the OS laid it
    /// out; null where start_arg_count is 0.
    pub inline fn start_arg_values() -> unsafe *unsafe *c_char {
        return c::os::start_arg_values()
    }

    // --- handles ----------------------------------------------------------

    pub inline fn close(fd: i32) -> i32 {
        return c::close(fd)
    }

    pub inline fn dup(fd: i32) -> i32 {
        return c::dup(fd)
    }

    pub inline fn dup2(fd: i32, newfd: i32) -> i32 {
        return c::dup2(fd, newfd)
    }

    /// fcntl with an int argument (F_DUPFD_CLOEXEC, F_GETFD, F_SETFD,
    /// F_GETFL, F_SETFL; 0 for the commands that take none).
    pub inline fn fcntl(fd: i32, cmd: i32, arg: i32) -> i32 {
        return c::fcntl(fd, cmd, arg)
    }

    /// fcntl with a pointer argument (F_GETLK, F_SETLK, F_SETLKW and the
    /// OS-specific ones that take a struct).
    pub inline fn fcntl_ptr(fd: i32, cmd: i32, arg: unsafe *void) unsafe -> i32 {
        return c::fcntl(fd, cmd, arg)
    }

    // --- memory -----------------------------------------------------------

    /// MAP_FAILED on failure, which is not null: compare with `map_failed()`.
    pub inline fn mmap(addr:       unsafe *void,
                       len:        usize,
                       protection: i32,
                       flags:      i32,
                       fd:         i32,
                       off:        i64) unsafe -> unsafe *void {
        return c::os::mmap(addr, len, protection, flags, fd, off)
    }

    /// mmap's failure result, `(void *)-1`.
    pub inline fn map_failed() unsafe -> unsafe *void {
        return c::os::map_failed()
    }

    pub inline fn munmap(addr: unsafe *void, len: usize) unsafe -> i32 {
        return c::munmap(addr, len)
    }

    pub inline fn mprotect(addr: unsafe *void, len: usize, protection: i32) unsafe -> i32 {
        return c::mprotect(addr, len, protection)
    }

    pub inline fn madvise(addr: unsafe *void, len: usize, advice: i32) unsafe -> i32 {
        return c::madvise(addr, len, advice)
    }

    pub inline fn getpagesize() -> i32 {
        return c::getpagesize()
    }

    /// A _SC_* value, or -1 (errno unchanged for an unlimited one).
    pub inline fn sysconf(name: i32) -> i64 {
        return c::sysconf(name)
    }

    // --- files ------------------------------------------------------------

    /// `mode` is read only with O_CREAT.
    pub inline fn openat(dirfd: i32,
                         path:  unsafe *const c_char,
                         flags: i32,
                         mode:  ModeT) unsafe -> i32 {
        return c::openat(dirfd, path, flags, mode)
    }

    pub inline fn read(fd: i32, buf: unsafe *void, len: usize) unsafe -> isize {
        return c::read(fd, buf, len)
    }

    pub inline fn write(fd: i32, buf: unsafe *const void, len: usize) unsafe -> isize {
        return c::write(fd, buf, len)
    }

    pub inline fn pread(fd: i32, buf: unsafe *void, len: usize, off: i64) unsafe -> isize {
        return c::os::pread_off(fd, buf, len, off)
    }

    pub inline fn pwrite(fd: i32, buf: unsafe *const void, len: usize, off: i64) unsafe -> isize {
        return c::os::pwrite_off(fd, buf, len, off)
    }

    pub inline fn readv(fd: i32, iov: unsafe *const IoVec, count: i32) unsafe -> isize {
        return c::readv(fd, iov, count)
    }

    pub inline fn writev(fd: i32, iov: unsafe *const IoVec, count: i32) unsafe -> isize {
        return c::writev(fd, iov, count)
    }

    pub inline fn lseek(fd: i32, off: i64, whence: i32) -> i64 {
        return c::os::lseek_off(fd, off, whence)
    }

    pub inline fn fsync(fd: i32) -> i32 {
        return c::fsync(fd)
    }

    pub inline fn ftruncate(fd: i32, len: i64) -> i32 {
        return c::os::ftruncate_off(fd, len)
    }

    pub inline fn fstat(fd: i32, st: unsafe *Stat) unsafe -> i32 {
        return c::os::fstat(fd, st)
    }

    /// Sets `t` to `sec` seconds and `nsec` nanoseconds; false when `sec`
    /// does not fit the target's time_t.
    pub inline fn timespec_set(t: unsafe *Timespec, sec: i64, nsec: i64) unsafe -> bool {
        return c::os::timespec_set(t, sec, nsec)
    }

    /// The soft and hard limits of `resource` (RLIMIT_NOFILE, ...); 0, or -1
    /// with errno.
    pub inline fn getrlimit(resource: i32, rl: unsafe *Rlimit) unsafe -> i32 {
        return c::os::getrlimit(resource, rl)
    }

    pub inline fn fstatat(dirfd: i32,
                          path:  unsafe *const c_char,
                          st:    unsafe *Stat,
                          flags: i32) unsafe -> i32 {
        return c::os::fstatat(dirfd, path, st, flags)
    }

    pub inline fn renameat(fromfd: i32,
                           from:   unsafe *const c_char,
                           tofd:   i32,
                           to:     unsafe *const c_char) unsafe -> i32 {
        return c::renameat(fromfd, from, tofd, to)
    }

    /// `flags` is 0 or AT_REMOVEDIR.
    pub inline fn unlinkat(dirfd: i32, path: unsafe *const c_char, flags: i32) unsafe -> i32 {
        return c::unlinkat(dirfd, path, flags)
    }

    pub inline fn mkdirat(dirfd: i32, path: unsafe *const c_char, mode: ModeT) unsafe -> i32 {
        return c::mkdirat(dirfd, path, mode)
    }

    pub inline fn symlinkat(target: unsafe *const c_char,
                            dirfd:  i32,
                            path:   unsafe *const c_char) unsafe -> i32 {
        return c::symlinkat(target, dirfd, path)
    }

    pub inline fn linkat(fromfd: i32,
                         from:   unsafe *const c_char,
                         tofd:   i32,
                         to:     unsafe *const c_char,
                         flags:  i32) unsafe -> i32 {
        return c::linkat(fromfd, from, tofd, to, flags)
    }

    /// The target's bytes, not NUL-terminated; the result is their count.
    pub inline fn readlinkat(dirfd: i32,
                             path:  unsafe *const c_char,
                             buf:   unsafe *c_char,
                             len:   usize) unsafe -> isize {
        return c::readlinkat(dirfd, path, buf, len)
    }

    pub inline fn fchmodat(dirfd: i32,
                           path:  unsafe *const c_char,
                           mode:  ModeT,
                           flags: i32) unsafe -> i32 {
        return c::fchmodat(dirfd, path, mode, flags)
    }

    pub inline fn fchmod(fd: i32, mode: ModeT) unsafe -> i32 {
        return c::fchmod(fd, mode)
    }

    pub inline fn fchownat(dirfd: i32,
                           path:  unsafe *const c_char,
                           owner: UidT,
                           group: GidT,
                           flags: i32) unsafe -> i32 {
        return c::fchownat(dirfd, path, owner, group, flags)
    }

    /// `times` is two timespecs (access, modification), or null for the current time.
    pub inline fn utimensat(dirfd: i32,
                            path:  unsafe *const c_char,
                            times: unsafe *const Timespec,
                            flags: i32) unsafe -> i32 {
        return c::utimensat(dirfd, path, times, flags)
    }

    /// The times of the open file `fd`: two timespecs (access, modification),
    /// UTIME_OMIT in tv_nsec leaving one as it is, or null for the current time.
    pub inline fn futimens(fd: i32, times: unsafe *const Timespec) unsafe -> i32 {
        return c::futimens(fd, times)
    }

    pub inline fn faccessat(dirfd: i32,
                            path:  unsafe *const c_char,
                            mode:  i32,
                            flags: i32) unsafe -> i32 {
        return c::faccessat(dirfd, path, mode, flags)
    }

    pub inline fn flock(fd: i32, operation: i32) -> i32 {
        return c::flock(fd, operation)
    }

    /// Null on failure, `buf` on success.
    pub inline fn getcwd(buf: unsafe *c_char, len: usize) unsafe -> unsafe *c_char {
        return c::getcwd(buf, len)
    }

    pub inline fn chdir(path: unsafe *const c_char) unsafe -> i32 {
        return c::chdir(path)
    }

    pub inline fn fchdir(fd: i32) -> i32 {
        return c::fchdir(fd)
    }

    /// Sets the file mode creation mask; returns the previous one.
    pub inline fn umask(mask: ModeT) -> ModeT {
        return c::umask(mask)
    }

    /// `resolved` holds PATH_MAX bytes; null for a buffer libc mallocs.
    pub inline fn realpath(path:     unsafe *const c_char,
                           resolved: unsafe *c_char) unsafe -> unsafe *c_char {
        return c::realpath(path, resolved)
    }

    // --- directories ------------------------------------------------------

    /// The stream owns `fd` from here on: closedir closes it.
    pub inline fn fdopendir(fd: i32) unsafe -> unsafe *Dir {
        return c::fdopendir(fd)
    }

    /// The next entry, or null at the end (errno unchanged) or on error. The
    /// entry lives in the stream until the next readdir or closedir.
    pub inline fn readdir(dir: unsafe *Dir) unsafe -> unsafe *Dirent {
        return c::readdir(dir)
    }

    pub inline fn closedir(dir: unsafe *Dir) unsafe -> i32 {
        return c::closedir(dir)
    }

    pub inline fn dirfd(dir: unsafe *Dir) unsafe -> i32 {
        return c::os::dir_fd(dir)
    }

    // --- pipes ------------------------------------------------------------

    /// `fds` is two ints: read end, write end.
    pub inline fn pipe(fds: unsafe *i32) unsafe -> i32 {
        return c::pipe(fds)
    }

    // --- polling ----------------------------------------------------------

    pub inline fn poll(fds: unsafe *PollFd, count: NfdsT, timeout_ms: i32) unsafe -> i32 {
        return c::poll(fds, count, timeout_ms)
    }

    // --- time -------------------------------------------------------------

    pub inline fn clock_gettime(clock: ClockId, tp: unsafe *Timespec) unsafe -> i32 {
        return c::clock_gettime(clock, tp)
    }

    pub inline fn clock_getres(clock: ClockId, res: unsafe *Timespec) unsafe -> i32 {
        return c::clock_getres(clock, res)
    }

    /// `rem` gets the time left when a signal interrupts it; may be null.
    pub inline fn nanosleep(req: unsafe *const Timespec, rem: unsafe *Timespec) unsafe -> i32 {
        return c::nanosleep(req, rem)
    }

    // --- sockets ----------------------------------------------------------

    pub inline fn socket(domain: i32, kind: i32, protocol: i32) -> i32 {
        return c::socket(domain, kind, protocol)
    }

    /// `fds` is two ints.
    pub inline fn socketpair(domain:   i32,
                             kind:     i32,
                             protocol: i32,
                             fds:      unsafe *i32) unsafe -> i32 {
        return c::socketpair(domain, kind, protocol, fds)
    }

    pub inline fn bind(fd: i32, addr: unsafe *const SockAddr, len: SockLen) unsafe -> i32 {
        return c::bind(fd, addr, len)
    }

    pub inline fn listen(fd: i32, backlog: i32) -> i32 {
        return c::listen(fd, backlog)
    }

    /// `addr` and `len` may both be null.
    pub inline fn accept(fd: i32, addr: unsafe *SockAddr, len: unsafe *SockLen) unsafe -> i32 {
        return c::accept(fd, addr, len)
    }

    pub inline fn connect(fd: i32, addr: unsafe *const SockAddr, len: SockLen) unsafe -> i32 {
        return c::connect(fd, addr, len)
    }

    pub inline fn getsockname(fd: i32, addr: unsafe *SockAddr, len: unsafe *SockLen) unsafe -> i32 {
        return c::getsockname(fd, addr, len)
    }

    pub inline fn getpeername(fd: i32, addr: unsafe *SockAddr, len: unsafe *SockLen) unsafe -> i32 {
        return c::getpeername(fd, addr, len)
    }

    pub inline fn sendto(fd:      i32,
                         buf:     unsafe *const void,
                         len:     usize,
                         flags:   i32,
                         addr:    unsafe *const SockAddr,
                         addrlen: SockLen) unsafe -> isize {
        return c::sendto(fd, buf, len, flags, addr, addrlen)
    }

    pub inline fn recvfrom(fd:      i32,
                           buf:     unsafe *void,
                           len:     usize,
                           flags:   i32,
                           addr:    unsafe *SockAddr,
                           addrlen: unsafe *SockLen) unsafe -> isize {
        return c::recvfrom(fd, buf, len, flags, addr, addrlen)
    }

    pub inline fn sendmsg(fd: i32, msg: unsafe *const MsgHdr, flags: i32) unsafe -> isize {
        return c::sendmsg(fd, msg, flags)
    }

    pub inline fn recvmsg(fd: i32, msg: unsafe *MsgHdr, flags: i32) unsafe -> isize {
        return c::recvmsg(fd, msg, flags)
    }

    pub inline fn shutdown(fd: i32, how: i32) -> i32 {
        return c::shutdown(fd, how)
    }

    pub inline fn setsockopt(fd:    i32,
                             level: i32,
                             name:  i32,
                             value: unsafe *const void,
                             len:   SockLen) unsafe -> i32 {
        return c::setsockopt(fd, level, name, value, len)
    }

    pub inline fn getsockopt(fd:    i32,
                             level: i32,
                             name:  i32,
                             value: unsafe *void,
                             len:   unsafe *SockLen) unsafe -> i32 {
        return c::getsockopt(fd, level, name, value, len)
    }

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

    // --- processes --------------------------------------------------------

    pub inline fn getpid() -> PidT {
        return c::getpid()
    }

    pub inline fn geteuid() -> UidT {
        return c::geteuid()
    }

    /// The user database's entry for the user `name`, its strings in `buf`.
    /// As `getpwuid_r`.
    pub inline fn getpwnam_r(name:   unsafe *const c_char,
                             pwd:    unsafe *Passwd,
                             buf:    unsafe *c_char,
                             len:    usize,
                             result: unsafe *unsafe *Passwd) unsafe -> i32 {
        return c::getpwnam_r(name, pwd, buf, len, result)
    }

    /// The group database's entry for `gid`, its strings and member list
    /// in `buf`. 0 with `*result` null: no such group; ERANGE: `buf` is too
    /// small.
    pub inline fn getgrgid_r(gid:    GidT,
                             grp:    unsafe *Group,
                             buf:    unsafe *c_char,
                             len:    usize,
                             result: unsafe *unsafe *Group) unsafe -> i32 {
        return c::getgrgid_r(gid, grp, buf, len, result)
    }

    /// The group database's entry for the group `name`. As `getgrgid_r`.
    pub inline fn getgrnam_r(name:   unsafe *const c_char,
                             grp:    unsafe *Group,
                             buf:    unsafe *c_char,
                             len:    usize,
                             result: unsafe *unsafe *Group) unsafe -> i32 {
        return c::getgrnam_r(name, grp, buf, len, result)
    }

    /// The user database's entry for `uid`, its strings in `buf`. 0 with
    /// `*result` null: no such user; ERANGE: `buf` is too small.
    pub inline fn getpwuid_r(uid:    UidT,
                             pwd:    unsafe *Passwd,
                             buf:    unsafe *c_char,
                             len:    usize,
                             result: unsafe *unsafe *Passwd) unsafe -> i32 {
        return c::getpwuid_r(uid, pwd, buf, len, result)
    }

    pub inline fn getppid() -> PidT {
        return c::getppid()
    }

    pub inline fn kill(pid: PidT, sig: i32) -> i32 {
        return c::kill(pid, sig)
    }

    /// `status` may be null; read it with wifexited and friends.
    pub inline fn waitpid(pid: PidT, status: unsafe *i32, options: i32) unsafe -> PidT {
        return c::waitpid(pid, status, options)
    }

    /// `argv` and `envp` are null-terminated arrays of C strings. Returns
    /// only on failure.
    pub inline fn execve(path: unsafe *const c_char,
                         argv: unsafe *const unsafe *c_char,
                         envp: unsafe *const unsafe *c_char) unsafe -> i32 {
        return c::execve(path, argv, envp)
    }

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
                                                   mode:    ModeT) unsafe -> i32 {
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

    /// Gives up the CPU to another runnable thread, if there is one.
    pub inline fn sched_yield() -> i32 {
        return c::sched_yield()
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

    // --- signals ----------------------------------------------------------

    pub inline fn sigaction(sig:    i32,
                            act:    unsafe *const Sigaction,
                            oldact: unsafe *Sigaction) unsafe -> i32 {
        return c::sigaction(sig, act, oldact)
    }

    eval if !defined!(__linux__) {
        /// Sets `act`'s sa_handler, which libc spells as a macro over a union
        /// member and Kairo cannot name. On Linux it is os::linux::libc's.
        pub inline fn sigaction_set_handler(act: unsafe *Sigaction, handler: SigHandler) unsafe {
            c::os::sigaction_set_handler(act, handler)
        }
    }

    /// `act`'s sa_handler: SIG_DFL, SIG_IGN or a handler (a macro over a
    /// union member in libc, which Kairo cannot name).
    pub inline fn sigaction_handler(act: unsafe *const Sigaction) unsafe -> SigHandler {
        return c::os::sigaction_handler(act)
    }

    /// `how` is SIG_BLOCK, SIG_UNBLOCK or SIG_SETMASK; either set may be null.
    pub inline fn sigprocmask(how: i32,
                              set: unsafe *const SigSet,
                              old: unsafe *SigSet) unsafe -> i32 {
        return c::sigprocmask(how, set, old)
    }

    pub inline fn sigaltstack(stack: unsafe *const StackT, old: unsafe *StackT) unsafe -> i32 {
        return c::sigaltstack(stack, old)
    }

    pub inline fn raise(sig: i32) -> i32 {
        return c::raise(sig)
    }

    pub inline fn sigemptyset(set: unsafe *SigSet) unsafe -> i32 {
        return c::os::sigset_empty(set)
    }

    pub inline fn sigfillset(set: unsafe *SigSet) unsafe -> i32 {
        return c::os::sigset_fill(set)
    }

    pub inline fn sigaddset(set: unsafe *SigSet, sig: i32) unsafe -> i32 {
        return c::os::sigset_add(set, sig)
    }

    pub inline fn sigdelset(set: unsafe *SigSet, sig: i32) unsafe -> i32 {
        return c::os::sigset_del(set, sig)
    }

    /// 1 if `sig` is in `set`, 0 if not.
    pub inline fn sigismember(set: unsafe *const SigSet, sig: i32) unsafe -> i32 {
        return c::os::sigset_has(set, sig)
    }

    /// SIG_DFL, SIG_IGN and SIG_ERR: casts of integers to a handler pointer.
    pub inline fn sig_dfl() -> SigHandler {
        return c::os::sig_dfl()
    }

    pub inline fn sig_ign() -> SigHandler {
        return c::os::sig_ign()
    }

    pub inline fn sig_err() -> SigHandler {
        return c::os::sig_err()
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

    // --- environment ------------------------------------------------------

    /// The process environment: a null-terminated array of "NAME=value"
    /// strings, as execve and posix_spawn take it. setenv may replace it.
    pub inline fn environ_block() unsafe -> unsafe *unsafe *c_char {
        return c::os::environ_block()
    }

    /// The value of environment variable `name`, or null when it is not
    /// set. The pointer is into the environment block: a later setenv or
    /// putenv may move or free what it points at.
    pub inline fn getenv(name: unsafe *const c_char) unsafe -> unsafe *c_char {
        return c::getenv(name)
    }

    /// Sets `name` to `value`, replacing a value it has only when `overwrite`
    /// is nonzero. Not thread-safe against getenv: the caller serializes.
    pub inline fn setenv(name:      unsafe *const c_char,
                         value:     unsafe *const c_char,
                         overwrite: i32) unsafe -> i32 {
        return c::setenv(name, value, overwrite)
    }

    /// Removes `name` from the environment; a name that is not set is no error.
    pub inline fn unsetenv(name: unsafe *const c_char) unsafe -> i32 {
        return c::unsetenv(name)
    }

    /// The last dl* error of this thread as a C string, or null; clears it.
    pub inline fn dlerror() unsafe -> unsafe *c_char {
        return c::dlerror()
    }

    /// The RTLD_DEFAULT and RTLD_NEXT pseudo-handles for dlsym.
    pub inline fn rtld_default() unsafe -> unsafe *void {
        return c::os::rtld_default()
    }

    pub inline fn rtld_next() unsafe -> unsafe *void {
        return c::os::rtld_next()
    }

    // --- terminals and system information ---------------------------------

    pub inline fn isatty(fd: i32) -> i32 {
        return c::isatty(fd)
    }

    pub inline fn tcgetattr(fd: i32, termios: unsafe *Termios) unsafe -> i32 {
        return c::tcgetattr(fd, termios)
    }

    /// `when` is TCSANOW, TCSADRAIN or TCSAFLUSH.
    pub inline fn tcsetattr(fd: i32, when: i32, termios: unsafe *const Termios) unsafe -> i32 {
        return c::tcsetattr(fd, when, termios)
    }

    /// Turns `termios` into raw mode: no echo, no line editing, no signals
    /// from keys, no output processing, 8-bit characters, one byte a read.
    pub inline fn cfmakeraw(termios: unsafe *Termios) unsafe {
        c::cfmakeraw(termios)
    }

    /// ioctl with a pointer argument; `request` is one of the ioctl
    /// constants (TIOCGETA, TIOCGWINSZ, FIONREAD, ...).
    pub inline fn ioctl(fd: i32, request: u64, arg: unsafe *void) unsafe -> i32 {
        return c::os::ioctl_ptr(fd, request, arg)
    }

    pub inline fn uname(info: unsafe *Utsname) unsafe -> i32 {
        return c::uname(info)
    }

    /// NUL-terminated when it fits in `len`.
    pub inline fn gethostname(buf: unsafe *c_char, len: usize) unsafe -> i32 {
        return c::gethostname(buf, len)
    }
}
