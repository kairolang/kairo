/// --- The Kairo Project ------------------------- Lib/os/linux/sys.k --- ///
///
///   Raw Linux system calls. Each function traps straight into the kernel
///   through the shim's primitive (no libc, no errno) and returns what the
///   kernel returns: a value >= 0 on success, -errno on failure (-4095..-1).
///   No EINTR retry, no allocation, no panic: policy belongs to the caller.
///
///   Arguments are typed as the kernel declares them; pointers are raw, and a
///   path is a NUL-terminated `unsafe *const c_char` (pass `s.c_str()`). Time
///   arguments are `KernelTimespec` (64-bit seconds) on every arch: 32-bit
///   arches use the *_time64 calls. 64-bit offsets are `i64` and are split
///   into register pairs by the shim where the arch needs it.
///
///   A call the target does not have (one its headers lack, or one the arch
///   never had, like wait4 on riscv32) returns -ENOSYS.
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
    import self::ioctls::*
    import self::nr::*
    import os::posix::libc::*
    import os::posix::types::*
    import self::shim::*
    import self::types::*

    // register conversions: an argument reaches the kernel as one `sarg`;
    // sizes and pointers are zero-extended (c::os::zext), which only x32's
    // 64-bit registers under a 32-bit usize can tell apart
    inline fn n(nr: isize) -> c::os::sarg {
        return nr as c::os::sarg
    }

    inline fn u(x: usize) -> c::os::sarg {
        return c::os::zext(x)
    }

    inline fn p(x: unsafe *const void) -> c::os::sarg {
        return c::os::zext(x as usize)
    }

    inline fn r(x: c::os::sarg) -> isize {
        return x as isize
    }

    // --- handles ----------------------------------------------------------

    pub inline fn read(fd: i32, buf: unsafe *void, count: usize) unsafe -> isize {
        return r(c::os::sys3(n(NR_READ), fd, p(buf), u(count)))
    }

    pub inline fn write(fd: i32, buf: unsafe *const void, count: usize) unsafe -> isize {
        return r(c::os::sys3(n(NR_WRITE), fd, p(buf), u(count)))
    }

    pub inline fn close(fd: i32) unsafe -> isize {
        return r(c::os::sys1(n(NR_CLOSE), fd))
    }

    pub inline fn dup3(oldfd: i32, newfd: i32, flags: i32) unsafe -> isize {
        return r(c::os::sys3(n(NR_DUP3), oldfd, newfd, flags))
    }

    /// `arg` is the int or the pointer the command takes, as an integer.
    /// On 32-bit arches this is fcntl64. The F_OFD_* lock commands take a
    /// `KernelFlock64` on every arch. F_GETLK, F_SETLK and F_SETLKW are the
    /// libc's values: musl's are the 64-bit-offset commands everywhere, but
    /// 32-bit glibc's take a `struct flock` with a 32-bit offset.
    pub inline fn fcntl(fd: i32, cmd: i32, arg: usize) unsafe -> isize {
        return r(c::os::sys3(n(NR_FCNTL), fd, cmd, u(arg)))
    }

    /// Linux 5.9.
    pub inline fn close_range(first: u32, last: u32, flags: u32) unsafe -> isize {
        return r(
            c::os::sys3(
                n(NR_CLOSE_RANGE),
                first as i32,
                last as i32,
                flags as i32,
            ),
        )
    }

    /// `arg` is the int or the pointer the request takes, as an integer.
    pub inline fn ioctl(fd: i32, request: u64, arg: usize) unsafe -> isize {
        return ioctl_cmd(fd, request, arg)
    }

    // the calls below name this, not ioctl: the glob import of posix brings
    // libc's ioctl into the same overload set
    inline fn ioctl_cmd(fd: i32, request: u64, arg: usize) unsafe -> isize {
        return r(c::os::sys3(n(NR_IOCTL), fd, request as i32, u(arg)))
    }

    // --- memory -----------------------------------------------------------

    /// Returns the mapping's address as an integer, or -errno. On 32-bit
    /// arches `offset` must be a multiple of 4096 (mmap2's unit), else -EINVAL.
    pub inline fn mmap(addr:       unsafe *void,
                       len:        usize,
                       protection: i32,
                       flags:      i32,
                       fd:         i32,
                       offset:     i64) unsafe -> isize {
        return r(
            c::os::sys_mmap(p(addr), u(len), protection, flags, fd, offset),
        )
    }

    pub inline fn munmap(addr: unsafe *void, len: usize) unsafe -> isize {
        return r(c::os::sys2(n(NR_MUNMAP), p(addr), u(len)))
    }

    pub inline fn mprotect(addr: unsafe *void, len: usize, protection: i32) unsafe -> isize {
        return r(c::os::sys3(n(NR_MPROTECT), p(addr), u(len), protection))
    }

    pub inline fn madvise(addr: unsafe *void, len: usize, advice: i32) unsafe -> isize {
        return r(c::os::sys3(n(NR_MADVISE), p(addr), u(len), advice))
    }

    /// `new_addr` is read only with MREMAP_FIXED.
    pub inline fn mremap(old:      unsafe *void,
                         old_len:  usize,
                         new_len:  usize,
                         flags:    i32,
                         new_addr: unsafe *void) unsafe -> isize {
        return r(
            c::os::sys5(
                n(NR_MREMAP),
                p(old),
                u(old_len),
                u(new_len),
                flags,
                p(new_addr),
            ),
        )
    }

    // --- files ------------------------------------------------------------

    /// On 32-bit arches O_LARGEFILE is added, as the kernel does itself
    /// for a 64-bit task.
    pub inline fn openat(dirfd: i32,
                         path:  unsafe *const c_char,
                         flags: i32,
                         mode:  u32) unsafe -> isize {
        return r(
            c::os::sys4(
                n(NR_OPENAT),
                dirfd,
                p(path),
                c::os::open_flags(flags),
                mode as i32,
            ),
        )
    }

    pub inline fn pread64(fd: i32, buf: unsafe *void, count: usize, offset: i64) unsafe -> isize {
        return r(c::os::sys_ll3(n(NR_PREAD64), fd, p(buf), u(count), offset))
    }

    pub inline fn pwrite64(fd:     i32,
                           buf:    unsafe *const void,
                           count:  usize,
                           offset: i64) unsafe -> isize {
        return r(c::os::sys_ll3(n(NR_PWRITE64), fd, p(buf), u(count), offset))
    }

    pub inline fn readv(fd: i32, iov: unsafe *const IoVec, iovcnt: i32) unsafe -> isize {
        return r(c::os::sys3(n(NR_READV), fd, p(iov), iovcnt))
    }

    pub inline fn writev(fd: i32, iov: unsafe *const IoVec, iovcnt: i32) unsafe -> isize {
        return r(c::os::sys3(n(NR_WRITEV), fd, p(iov), iovcnt))
    }

    /// An `offset` of -1 reads at the file position.
    pub inline fn preadv2(fd:     i32,
                          iov:    unsafe *const IoVec,
                          iovcnt: i32,
                          offset: i64,
                          flags:  i32) unsafe -> isize {
        return r(
            c::os::sys_hilo(n(NR_PREADV2), fd, p(iov), iovcnt, offset, flags),
        )
    }

    /// An `offset` of -1 writes at the file position.
    pub inline fn pwritev2(fd:     i32,
                           iov:    unsafe *const IoVec,
                           iovcnt: i32,
                           offset: i64,
                           flags:  i32) unsafe -> isize {
        return r(
            c::os::sys_hilo(n(NR_PWRITEV2), fd, p(iov), iovcnt, offset, flags),
        )
    }

    /// The new 64-bit position, or -errno (_llseek on 32-bit arches).
    pub inline fn lseek(fd: i32, offset: i64, whence: i32) unsafe -> i64 {
        return c::os::sys_lseek(fd, offset, whence)
    }

    pub inline fn fsync(fd: i32) unsafe -> isize {
        return r(c::os::sys1(n(NR_FSYNC), fd))
    }

    pub inline fn fdatasync(fd: i32) unsafe -> isize {
        return r(c::os::sys1(n(NR_FDATASYNC), fd))
    }

    pub inline fn ftruncate(fd: i32, length: i64) unsafe -> isize {
        return r(c::os::sys_ll1(n(NR_FTRUNCATE), fd, length))
    }

    pub inline fn fallocate(fd: i32, mode: i32, offset: i64, length: i64) unsafe -> isize {
        return r(c::os::sys_ll23(n(NR_FALLOCATE), fd, mode, offset, length))
    }

    pub inline fn statx(dirfd: i32,
                        path:  unsafe *const c_char,
                        flags: i32,
                        mask:  u32,
                        buf:   unsafe *Statx) unsafe -> isize {
        return r(
            c::os::sys5(n(NR_STATX), dirfd, p(path), flags, mask as i32, p(buf)),
        )
    }

    /// Fills `buf` with `LinuxDirent64` records; returns the bytes written,
    /// 0 at the end of the directory.
    pub inline fn getdents64(fd: i32, buf: unsafe *void, count: usize) unsafe -> isize {
        return r(c::os::sys3(n(NR_GETDENTS64), fd, p(buf), u(count)))
    }

    // --- cpu --------------------------------------------------------------

    /// riscv_hwprobe (Linux 6.4, riscv64): fills the `count` key and value
    /// pairs at `pairs` (`struct riscv_hwprobe`: an i64 key, a u64 value)
    /// with what every CPU of the `cpusetsize`-byte set `cpus` has (0 and
    /// null: all of them). -ENOSYS on an older kernel or another architecture.
    pub inline fn riscv_hwprobe(pairs:      unsafe *void,
                                count:      usize,
                                cpusetsize: usize,
                                cpus:       unsafe *void,
                                flags:      u32) unsafe -> isize {
        return r(
            c::os::sys5(
                n(NR_RISCV_HWPROBE),
                p(pairs),
                u(count),
                u(cpusetsize),
                p(cpus),
                flags as i32,
            ),
        )
    }

    // riscv64's asm/hwprobe.h and asm/hwcap.h: the base-extension key of
    // riscv_hwprobe, its V bit, and V's bit in AT_HWCAP
    eval if defined!(RISCV_HWPROBE_KEY_IMA_EXT_0) {
        pub eval RISCV_HWPROBE_KEY_IMA_EXT_0: i64 = RISCV_HWPROBE_KEY_IMA_EXT_0!
    }

    eval if defined!(RISCV_HWPROBE_IMA_V) {
        pub eval RISCV_HWPROBE_IMA_V: u64 = RISCV_HWPROBE_IMA_V!
    }

    eval if defined!(COMPAT_HWCAP_ISA_V) {
        pub eval COMPAT_HWCAP_ISA_V: u64 = COMPAT_HWCAP_ISA_V!
    }

    pub inline fn renameat2(olddirfd: i32,
                            oldpath:  unsafe *const c_char,
                            newdirfd: i32,
                            newpath:  unsafe *const c_char,
                            flags:    u32) unsafe -> isize {
        return r(
            c::os::sys5(
                n(NR_RENAMEAT2),
                olddirfd,
                p(oldpath),
                newdirfd,
                p(newpath),
                flags as i32,
            ),
        )
    }

    pub inline fn unlinkat(dirfd: i32, path: unsafe *const c_char, flags: i32) unsafe -> isize {
        return r(c::os::sys3(n(NR_UNLINKAT), dirfd, p(path), flags))
    }

    pub inline fn mkdirat(dirfd: i32, path: unsafe *const c_char, mode: u32) unsafe -> isize {
        return r(c::os::sys3(n(NR_MKDIRAT), dirfd, p(path), mode as i32))
    }

    pub inline fn symlinkat(target:   unsafe *const c_char,
                            newdirfd: i32,
                            linkpath: unsafe *const c_char) unsafe -> isize {
        return r(c::os::sys3(n(NR_SYMLINKAT), p(target), newdirfd, p(linkpath)))
    }

    pub inline fn linkat(olddirfd: i32,
                         oldpath:  unsafe *const c_char,
                         newdirfd: i32,
                         newpath:  unsafe *const c_char,
                         flags:    i32) unsafe -> isize {
        return r(
            c::os::sys5(
                n(NR_LINKAT),
                olddirfd,
                p(oldpath),
                newdirfd,
                p(newpath),
                flags,
            ),
        )
    }

    /// The link text is not NUL-terminated; returns its length.
    pub inline fn readlinkat(dirfd: i32,
                             path:  unsafe *const c_char,
                             buf:   unsafe *c_char,
                             size:  usize) unsafe -> isize {
        return r(c::os::sys4(n(NR_READLINKAT), dirfd, p(path), p(buf), u(size)))
    }

    pub inline fn fchmodat(dirfd: i32, path: unsafe *const c_char, mode: u32) unsafe -> isize {
        return r(c::os::sys3(n(NR_FCHMODAT), dirfd, p(path), mode as i32))
    }

    pub inline fn fchownat(dirfd: i32,
                           path:  unsafe *const c_char,
                           owner: u32,
                           group: u32,
                           flags: i32) unsafe -> isize {
        return r(
            c::os::sys5(
                n(NR_FCHOWNAT),
                dirfd,
                p(path),
                owner as i32,
                group as i32,
                flags,
            ),
        )
    }

    /// `times` is two timestamps (access, modification) or null for "now".
    pub inline fn utimensat(dirfd: i32,
                            path:  unsafe *const c_char,
                            times: unsafe *const KernelTimespec,
                            flags: i32) unsafe -> isize {
        return r(c::os::sys4(n(NR_UTIMENSAT), dirfd, p(path), p(times), flags))
    }

    /// The kernel's faccessat has no flags; see `faccessat2`.
    pub inline fn faccessat(dirfd: i32, path: unsafe *const c_char, mode: i32) unsafe -> isize {
        return r(c::os::sys3(n(NR_FACCESSAT), dirfd, p(path), mode))
    }

    /// Linux 5.8.
    pub inline fn faccessat2(dirfd: i32,
                             path:  unsafe *const c_char,
                             mode:  i32,
                             flags: i32) unsafe -> isize {
        return r(c::os::sys4(n(NR_FACCESSAT2), dirfd, p(path), mode, flags))
    }

    pub inline fn flock(fd: i32, operation: i32) unsafe -> isize {
        return r(c::os::sys2(n(NR_FLOCK), fd, operation))
    }

    pub inline fn copy_file_range(fd_in:   i32,
                                  off_in:  unsafe *i64,
                                  fd_out:  i32,
                                  off_out: unsafe *i64,
                                  len:     usize,
                                  flags:   u32) unsafe -> isize {
        return r(
            c::os::sys6(
                n(NR_COPY_FILE_RANGE),
                fd_in,
                p(off_in),
                fd_out,
                p(off_out),
                u(len),
                flags as i32,
            ),
        )
    }

    /// `offset` is a 64-bit position or null (sendfile64 on 32-bit arches).
    pub inline fn sendfile(out_fd: i32,
                           in_fd:  i32,
                           offset: unsafe *i64,
                           count:  usize) unsafe -> isize {
        return r(
            c::os::sys4(n(NR_SENDFILE), out_fd, in_fd, p(offset), u(count)),
        )
    }

    /// Returns the length written, NUL included.
    pub inline fn getcwd(buf: unsafe *c_char, size: usize) unsafe -> isize {
        return r(c::os::sys2(n(NR_GETCWD), p(buf), u(size)))
    }

    pub inline fn chdir(path: unsafe *const c_char) unsafe -> isize {
        return r(c::os::sys1(n(NR_CHDIR), p(path)))
    }

    /// EBADF for an O_PATH handle, which a libc's `fchmod` may take by way of /proc.
    pub inline fn fchmod(fd: i32, mode: u32) unsafe -> isize {
        return r(c::os::sys2(n(NR_FCHMOD), fd, mode as i32))
    }

    pub inline fn fchdir(fd: i32) unsafe -> isize {
        return r(c::os::sys1(n(NR_FCHDIR), fd))
    }

    /// Returns the previous mask; cannot fail.
    pub inline fn umask(mask: u32) unsafe -> isize {
        return r(c::os::sys1(n(NR_UMASK), mask as i32))
    }

    // --- pipes ------------------------------------------------------------

    /// `fds` points at two ints: the read end, then the write end.
    pub inline fn pipe2(fds: unsafe *i32, flags: i32) unsafe -> isize {
        return r(c::os::sys2(n(NR_PIPE2), p(fds), flags))
    }

    // --- polling ----------------------------------------------------------

    pub inline fn epoll_create1(flags: i32) unsafe -> isize {
        return r(c::os::sys1(n(NR_EPOLL_CREATE1), flags))
    }

    pub inline fn epoll_ctl(epfd:      i32,
                            operation: i32,
                            fd:        i32,
                            event:     unsafe *EpollEvent) unsafe -> isize {
        return r(c::os::sys4(n(NR_EPOLL_CTL), epfd, operation, fd, p(event)))
    }

    /// `timeout` in milliseconds, -1 to block. `sigmask` may be null.
    pub inline fn epoll_pwait(epfd:      i32,
                              events:    unsafe *EpollEvent,
                              maxevents: i32,
                              timeout:   i32,
                              sigmask:   unsafe *const KernelSigset) unsafe -> isize {
        return r(
            c::os::sys6(
                n(NR_EPOLL_PWAIT),
                epfd,
                p(events),
                maxevents,
                timeout,
                p(sigmask),
                u(SIGSET_SIZE),
            ),
        )
    }

    /// Linux 5.11. A null `timeout` blocks.
    pub inline fn epoll_pwait2(epfd:      i32,
                               events:    unsafe *EpollEvent,
                               maxevents: i32,
                               timeout:   unsafe *const KernelTimespec,
                               sigmask:   unsafe *const KernelSigset) unsafe -> isize {
        return r(
            c::os::sys6(
                n(NR_EPOLL_PWAIT2),
                epfd,
                p(events),
                maxevents,
                p(timeout),
                p(sigmask),
                u(SIGSET_SIZE),
            ),
        )
    }

    pub inline fn eventfd2(initval: u32, flags: i32) unsafe -> isize {
        return r(c::os::sys2(n(NR_EVENTFD2), initval as i32, flags))
    }

    pub inline fn timerfd_create(clockid: i32, flags: i32) unsafe -> isize {
        return r(c::os::sys2(n(NR_TIMERFD_CREATE), clockid, flags))
    }

    pub inline fn timerfd_settime(fd:        i32,
                                  flags:     i32,
                                  new_value: unsafe *const KernelItimerspec,
                                  old_value: unsafe *KernelItimerspec) unsafe -> isize {
        return r(
            c::os::sys4(
                n(NR_TIMERFD_SETTIME),
                fd,
                flags,
                p(new_value),
                p(old_value),
            ),
        )
    }

    pub inline fn timerfd_gettime(fd: i32, curr_value: unsafe *KernelItimerspec) unsafe -> isize {
        return r(c::os::sys2(n(NR_TIMERFD_GETTIME), fd, p(curr_value)))
    }

    /// `flags`: IN_NONBLOCK, IN_CLOEXEC.
    pub inline fn inotify_init1(flags: i32) unsafe -> isize {
        return r(c::os::sys1(n(NR_INOTIFY_INIT1), flags))
    }

    /// The watch descriptor of `path`'s inode; the same descriptor when the
    /// inode has one in `fd` already.
    pub inline fn inotify_add_watch(fd:   i32,
                                    path: unsafe *const c_char,
                                    mask: u32) unsafe -> isize {
        return r(c::os::sys3(n(NR_INOTIFY_ADD_WATCH), fd, p(path), mask as i32))
    }

    pub inline fn inotify_rm_watch(fd: i32, wd: i32) unsafe -> isize {
        return r(c::os::sys2(n(NR_INOTIFY_RM_WATCH), fd, wd))
    }

    /// A null `timeout` blocks; `sigmask` may be null.
    pub inline fn ppoll(fds:     unsafe *PollFd,
                        nfds:    u32,
                        timeout: unsafe *const KernelTimespec,
                        sigmask: unsafe *const KernelSigset) unsafe -> isize {
        return r(
            c::os::sys5(
                n(NR_PPOLL),
                p(fds),
                nfds as i32,
                p(timeout),
                p(sigmask),
                u(SIGSET_SIZE),
            ),
        )
    }

    // --- futex ------------------------------------------------------------

    /// The raw call; `timeout` is relative for FUTEX_WAIT and absolute for
    /// FUTEX_WAIT_BITSET.
    pub inline fn futex(uaddr:     unsafe *u32,
                        operation: i32,
                        val:       u32,
                        timeout:   unsafe *const KernelTimespec,
                        uaddr2:    unsafe *u32,
                        val3:      u32) unsafe -> isize {
        return r(
            c::os::sys6(
                n(NR_FUTEX),
                p(uaddr),
                operation,
                val as i32,
                p(timeout),
                p(uaddr2),
                val3 as i32,
            ),
        )
    }

    /// Sleeps while `*uaddr == expected`, for at most the relative `timeout`
    /// (null: forever). Process-private.
    pub inline fn futex_wait(uaddr:    unsafe *u32,
                             expected: u32,
                             timeout:  unsafe *const KernelTimespec) unsafe -> isize {
        return r(
            c::os::sys4(
                n(NR_FUTEX),
                p(uaddr),
                FUTEX_WAIT_PRIVATE,
                expected as i32,
                p(timeout),
            ),
        )
    }

    /// Sleeps while `*uaddr == expected`, until the absolute CLOCK_MONOTONIC
    /// `deadline` (null: forever). Process-private.
    pub inline fn futex_wait_bitset(uaddr:    unsafe *u32,
                                    expected: u32,
                                    deadline: unsafe *const KernelTimespec) unsafe -> isize {
        return r(
            c::os::sys6(
                n(NR_FUTEX),
                p(uaddr),
                FUTEX_WAIT_BITSET_PRIVATE,
                expected as i32,
                p(deadline),
                0,
                FUTEX_BITSET_MATCH_ANY as i32,
            ),
        )
    }

    /// Wakes at most `count` waiters; returns how many woke. Process-private.
    pub inline fn futex_wake(uaddr: unsafe *u32, count: i32) unsafe -> isize {
        return r(c::os::sys3(n(NR_FUTEX), p(uaddr), FUTEX_WAKE_PRIVATE, count))
    }

    // --- time -------------------------------------------------------------

    pub inline fn clock_gettime(clockid: i32, tp: unsafe *KernelTimespec) unsafe -> isize {
        return r(c::os::sys2(n(NR_CLOCK_GETTIME), clockid, p(tp)))
    }

    pub inline fn clock_getres(clockid: i32, res: unsafe *KernelTimespec) unsafe -> isize {
        return r(c::os::sys2(n(NR_CLOCK_GETRES), clockid, p(res)))
    }

    /// After -EINTR, `remain` (may be null) holds the time left of a relative
    /// sleep.
    pub inline fn clock_nanosleep(clockid: i32,
                                  flags:   i32,
                                  request: unsafe *const KernelTimespec,
                                  remain:  unsafe *KernelTimespec) unsafe -> isize {
        return r(
            c::os::sys4(
                n(NR_CLOCK_NANOSLEEP),
                clockid,
                flags,
                p(request),
                p(remain),
            ),
        )
    }

    // --- random -----------------------------------------------------------

    /// Returns the bytes written; may be short for len > 256 or on a signal.
    pub inline fn getrandom(buf: unsafe *void, len: usize, flags: u32) unsafe -> isize {
        return r(c::os::sys3(n(NR_GETRANDOM), p(buf), u(len), flags as i32))
    }

    // --- sockets ----------------------------------------------------------

    pub inline fn socket(domain: i32, kind: i32, protocol: i32) unsafe -> isize {
        return r(c::os::sys3(n(NR_SOCKET), domain, kind, protocol))
    }

    pub inline fn socketpair(domain:   i32,
                             kind:     i32,
                             protocol: i32,
                             sv:       unsafe *i32) unsafe -> isize {
        return r(c::os::sys4(n(NR_SOCKETPAIR), domain, kind, protocol, p(sv)))
    }

    pub inline fn bind(fd: i32, addr: unsafe *const SockAddr, addrlen: u32) unsafe -> isize {
        return r(c::os::sys3(n(NR_BIND), fd, p(addr), addrlen as i32))
    }

    pub inline fn listen(fd: i32, backlog: i32) unsafe -> isize {
        return r(c::os::sys2(n(NR_LISTEN), fd, backlog))
    }

    pub inline fn accept4(fd:      i32,
                          addr:    unsafe *SockAddr,
                          addrlen: unsafe *u32,
                          flags:   i32) unsafe -> isize {
        return r(c::os::sys4(n(NR_ACCEPT4), fd, p(addr), p(addrlen), flags))
    }

    pub inline fn connect(fd: i32, addr: unsafe *const SockAddr, addrlen: u32) unsafe -> isize {
        return r(c::os::sys3(n(NR_CONNECT), fd, p(addr), addrlen as i32))
    }

    pub inline fn getsockname(fd:      i32,
                              addr:    unsafe *SockAddr,
                              addrlen: unsafe *u32) unsafe -> isize {
        return r(c::os::sys3(n(NR_GETSOCKNAME), fd, p(addr), p(addrlen)))
    }

    pub inline fn getpeername(fd:      i32,
                              addr:    unsafe *SockAddr,
                              addrlen: unsafe *u32) unsafe -> isize {
        return r(c::os::sys3(n(NR_GETPEERNAME), fd, p(addr), p(addrlen)))
    }

    pub inline fn sendto(fd:      i32,
                         buf:     unsafe *const void,
                         len:     usize,
                         flags:   i32,
                         addr:    unsafe *const SockAddr,
                         addrlen: u32) unsafe -> isize {
        return r(
            c::os::sys6(
                n(NR_SENDTO),
                fd,
                p(buf),
                u(len),
                flags,
                p(addr),
                addrlen as i32,
            ),
        )
    }

    pub inline fn recvfrom(fd:      i32,
                           buf:     unsafe *void,
                           len:     usize,
                           flags:   i32,
                           addr:    unsafe *SockAddr,
                           addrlen: unsafe *u32) unsafe -> isize {
        return r(
            c::os::sys6(
                n(NR_RECVFROM),
                fd,
                p(buf),
                u(len),
                flags,
                p(addr),
                p(addrlen),
            ),
        )
    }

    pub inline fn sendmsg(fd: i32, msg: unsafe *const MsgHdr, flags: i32) unsafe -> isize {
        return r(c::os::sys3(n(NR_SENDMSG), fd, p(msg), flags))
    }

    pub inline fn recvmsg(fd: i32, msg: unsafe *MsgHdr, flags: i32) unsafe -> isize {
        return r(c::os::sys3(n(NR_RECVMSG), fd, p(msg), flags))
    }

    pub inline fn sendmmsg(fd:     i32,
                           msgvec: unsafe *MMsgHdr,
                           vlen:   u32,
                           flags:  i32) unsafe -> isize {
        return r(c::os::sys4(n(NR_SENDMMSG), fd, p(msgvec), vlen as i32, flags))
    }

    pub inline fn recvmmsg(fd:      i32,
                           msgvec:  unsafe *MMsgHdr,
                           vlen:    u32,
                           flags:   i32,
                           timeout: unsafe *KernelTimespec) unsafe -> isize {
        return r(
            c::os::sys5(
                n(NR_RECVMMSG),
                fd,
                p(msgvec),
                vlen as i32,
                flags,
                p(timeout),
            ),
        )
    }

    pub inline fn shutdown(fd: i32, how: i32) unsafe -> isize {
        return r(c::os::sys2(n(NR_SHUTDOWN), fd, how))
    }

    pub inline fn setsockopt(fd:    i32,
                             level: i32,
                             name:  i32,
                             value: unsafe *const void,
                             len:   u32) unsafe -> isize {
        return r(
            c::os::sys5(n(NR_SETSOCKOPT), fd, level, name, p(value), len as i32),
        )
    }

    pub inline fn getsockopt(fd:    i32,
                             level: i32,
                             name:  i32,
                             value: unsafe *void,
                             len:   unsafe *u32) unsafe -> isize {
        return r(
            c::os::sys5(n(NR_GETSOCKOPT), fd, level, name, p(value), p(len)),
        )
    }

    // --- process ----------------------------------------------------------

    pub inline fn getpid() unsafe -> isize {
        return r(c::os::sys0(n(NR_GETPID)))
    }

    pub inline fn gettid() unsafe -> isize {
        return r(c::os::sys0(n(NR_GETTID)))
    }

    pub inline fn getppid() unsafe -> isize {
        return r(c::os::sys0(n(NR_GETPPID)))
    }

    pub inline fn kill(pid: i32, sig: i32) unsafe -> isize {
        return r(c::os::sys2(n(NR_KILL), pid, sig))
    }

    pub inline fn tgkill(tgid: i32, tid: i32, sig: i32) unsafe -> isize {
        return r(c::os::sys3(n(NR_TGKILL), tgid, tid, sig))
    }

    /// `status` and `rusage` may be null. -ENOSYS on riscv32 (no wait4 there):
    /// use `waitid`.
    pub inline fn wait4(pid:     i32,
                        status:  unsafe *i32,
                        options: i32,
                        rusage:  unsafe *KernelRusage) unsafe -> isize {
        return r(c::os::sys4(n(NR_WAIT4), pid, p(status), options, p(rusage)))
    }

    pub inline fn waitid(idtype:  i32,
                         id:      i32,
                         info:    unsafe *SigInfo,
                         options: i32,
                         rusage:  unsafe *KernelRusage) unsafe -> isize {
        return r(
            c::os::sys5(n(NR_WAITID), idtype, id, p(info), options, p(rusage)),
        )
    }

    /// Linux 5.1. Returns the ring's fd.
    pub inline fn io_uring_setup(entries: u32, params: unsafe *IoUringParams) unsafe -> isize {
        return r(c::os::sys2(n(NR_IO_URING_SETUP), entries as i32, p(params)))
    }

    /// Linux 5.1. `arg` is a signal mask, or an `IoUringGeteventsArg` under
    /// IORING_ENTER_EXT_ARG (5.11); `argsz` is its size.
    pub inline fn io_uring_enter(fd:           i32,
                                 to_submit:    u32,
                                 min_complete: u32,
                                 flags:        u32,
                                 arg:          unsafe *const void,
                                 argsz:        usize) unsafe -> isize {
        return r(
            c::os::sys6(
                n(NR_IO_URING_ENTER),
                fd,
                to_submit as i32,
                min_complete as i32,
                flags as i32,
                p(arg),
                u(argsz),
            ),
        )
    }

    /// Linux 5.3.
    pub inline fn pidfd_open(pid: i32, flags: u32) unsafe -> isize {
        return r(c::os::sys2(n(NR_PIDFD_OPEN), pid, flags as i32))
    }

    /// Linux 5.1. `info` may be null.
    pub inline fn pidfd_send_signal(pidfd: i32,
                                    sig:   i32,
                                    info:  unsafe *SigInfo,
                                    flags: u32) unsafe -> isize {
        return r(
            c::os::sys4(
                n(NR_PIDFD_SEND_SIGNAL),
                pidfd,
                sig,
                p(info),
                flags as i32,
            ),
        )
    }

    /// `argv` and `envp` are null-terminated arrays of C strings. Returns only
    /// on failure.
    pub inline fn execve(path: unsafe *const c_char,
                         argv: unsafe *const unsafe *const c_char,
                         envp: unsafe *const unsafe *const c_char) unsafe -> isize {
        return r(c::os::sys3(n(NR_EXECVE), p(path), p(argv), p(envp)))
    }

    /// Ends every thread of the process; does not return. Runs no exit
    /// handlers and flushes nothing.
    pub inline fn exit_group(status: i32) unsafe -> isize {
        return r(c::os::sys1(n(NR_EXIT_GROUP), status))
    }

    /// `new_limit` and `old_limit` may be null; pid 0 is the caller.
    pub inline fn prlimit64(pid:       i32,
                            resource:  i32,
                            new_limit: unsafe *const KernelRlimit64,
                            old_limit: unsafe *KernelRlimit64) unsafe -> isize {
        return r(
            c::os::sys4(
                n(NR_PRLIMIT64),
                pid,
                resource,
                p(new_limit),
                p(old_limit),
            ),
        )
    }

    pub inline fn sched_yield() unsafe -> isize {
        return r(c::os::sys0(n(NR_SCHED_YIELD)))
    }

    /// Returns the bytes of mask the kernel wrote, not 0.
    pub inline fn sched_getaffinity(pid: i32, size: usize, mask: unsafe *CpuSet) unsafe -> isize {
        return r(c::os::sys3(n(NR_SCHED_GETAFFINITY), pid, u(size), p(mask)))
    }

    pub inline fn sched_setaffinity(pid:  i32,
                                    size: usize,
                                    mask: unsafe *const CpuSet) unsafe -> isize {
        return r(c::os::sys3(n(NR_SCHED_SETAFFINITY), pid, u(size), p(mask)))
    }

    // --- tty and system info ----------------------------------------------

    pub inline fn tcgets(fd: i32, t: unsafe *KernelTermios) unsafe -> isize {
        return ioctl_cmd(fd, TCGETS, t as usize)
    }

    pub inline fn tcsets(fd: i32, t: unsafe *const KernelTermios) unsafe -> isize {
        return ioctl_cmd(fd, TCSETS, t as usize)
    }

    /// TCSETSW: waits for pending output to drain first.
    pub inline fn tcsetsw(fd: i32, t: unsafe *const KernelTermios) unsafe -> isize {
        return ioctl_cmd(fd, TCSETSW, t as usize)
    }

    pub inline fn uname(buf: unsafe *Utsname) unsafe -> isize {
        return r(c::os::sys1(n(NR_UNAME), p(buf)))
    }

    pub inline fn sysinfo(info: unsafe *Sysinfo) unsafe -> isize {
        return r(c::os::sys1(n(NR_SYSINFO), p(info)))
    }

    // --- signals ----------------------------------------------------------
    // rt_sigaction is os::linux's sigaction: on x86 a handler returns
    // through an SA_RESTORER trampoline that libc owns.

    pub inline fn rt_sigprocmask(how:    i32,
                                 set:    unsafe *const KernelSigset,
                                 oldset: unsafe *KernelSigset) unsafe -> isize {
        return r(
            c::os::sys4(
                n(NR_RT_SIGPROCMASK),
                how,
                p(set),
                p(oldset),
                u(SIGSET_SIZE),
            ),
        )
    }

    pub inline fn sigaltstack(ss: unsafe *const StackT, old: unsafe *StackT) unsafe -> isize {
        return r(c::os::sys2(n(NR_SIGALTSTACK), p(ss), p(old)))
    }
}
