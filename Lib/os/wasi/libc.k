/// --- The Kairo Project ------------------------ Lib/os/wasi/libc.k --- ///
///
///   os::wasi::libc: the POSIX calls wasi-libc has over the preopened directories and the descriptors of a program: files, directories, links, the current directory it emulates, and terminal tests. Each is libc's own and sets errno the way libc does. What WASI cannot do (permission bits, file locks, terminal modes) is not here.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

eval if defined!(__wasi__) {
    ffi "c++" import "../include/wasi.hh" as c

    import self::api
    import builtin::ctypes::c_char
    import self::types::*

    /// errno of the calling thread, as os::wasi::api has it.
    pub inline fn err() -> i32 {
        return api::err()
    }

    pub inline fn set_err(e: i32) {
        api::set_err(e)
    }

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

    pub inline fn close(fd: i32) -> i32 {
        return c::close(fd)
    }

    pub inline fn lseek(fd: i32, off: i64, whence: i32) -> i64 {
        return c::lseek(fd, off, whence)
    }

    pub inline fn fsync(fd: i32) -> i32 {
        return c::fsync(fd)
    }

    pub inline fn fdatasync(fd: i32) -> i32 {
        return c::fdatasync(fd)
    }

    pub inline fn ftruncate(fd: i32, len: i64) -> i32 {
        return c::ftruncate(fd, len)
    }

    pub inline fn fstat(fd: i32, st: unsafe *Stat) unsafe -> i32 {
        return c::fstat(fd, st)
    }

    pub inline fn fstatat(dirfd: i32,
                          path:  unsafe *const c_char,
                          st:    unsafe *Stat,
                          flags: i32) unsafe -> i32 {
        return c::fstatat(dirfd, path, st, flags)
    }

    pub inline fn faccessat(dirfd: i32,
                            path:  unsafe *const c_char,
                            mode:  i32,
                            flags: i32) unsafe -> i32 {
        return c::faccessat(dirfd, path, mode, flags)
    }

    pub inline fn mkdirat(dirfd: i32, path: unsafe *const c_char, mode: ModeT) unsafe -> i32 {
        return c::mkdirat(dirfd, path, mode)
    }

    pub inline fn unlinkat(dirfd: i32, path: unsafe *const c_char, flags: i32) unsafe -> i32 {
        return c::unlinkat(dirfd, path, flags)
    }

    pub inline fn renameat(from_dir: i32,
                           from:     unsafe *const c_char,
                           to_dir:   i32,
                           to:       unsafe *const c_char) unsafe -> i32 {
        return c::renameat(from_dir, from, to_dir, to)
    }

    pub inline fn linkat(from_dir: i32,
                         from:     unsafe *const c_char,
                         to_dir:   i32,
                         to:       unsafe *const c_char,
                         flags:    i32) unsafe -> i32 {
        return c::linkat(from_dir, from, to_dir, to, flags)
    }

    pub inline fn symlinkat(target: unsafe *const c_char,
                            dirfd:  i32,
                            link:   unsafe *const c_char) unsafe -> i32 {
        return c::symlinkat(target, dirfd, link)
    }

    pub inline fn readlinkat(dirfd: i32,
                             path:  unsafe *const c_char,
                             buf:   unsafe *c_char,
                             len:   usize) unsafe -> isize {
        return c::readlinkat(dirfd, path, buf, len)
    }

    /// Sets `t` to `sec` seconds and `nsec` nanoseconds; false when `sec`
    /// does not fit time_t.
    pub inline fn timespec_set(t: unsafe *Timespec, sec: i64, nsec: i64) unsafe -> bool {
        return c::os::timespec_set(t, sec, nsec)
    }

    /// utimensat of the open file `fd`: `times` is two timespecs, access then
    /// modification, with UTIME_OMIT in tv_nsec leaving one as it is.
    pub inline fn futimens(fd: i32, times: unsafe *const Timespec) unsafe -> i32 {
        return c::futimens(fd, times)
    }

    pub inline fn getcwd(buf: unsafe *c_char, len: usize) unsafe -> unsafe *c_char {
        return c::getcwd(buf, len)
    }

    pub inline fn chdir(path: unsafe *const c_char) unsafe -> i32 {
        return c::chdir(path)
    }

    pub inline fn realpath(path:     unsafe *const c_char,
                           resolved: unsafe *c_char) unsafe -> unsafe *c_char {
        return c::realpath(path, resolved)
    }

    /// The directory stream of the open directory `fd`, which it then owns.
    pub inline fn fdopendir(fd: i32) unsafe -> unsafe *Dir {
        return c::fdopendir(fd)
    }

    /// The next entry, or null at the end (errno unchanged) or on error.
    pub inline fn readdir(dir: unsafe *Dir) unsafe -> unsafe *Dirent {
        return c::readdir(dir)
    }

    pub inline fn closedir(dir: unsafe *Dir) unsafe -> i32 {
        return c::closedir(dir)
    }

    /// 1 when `fd` is a terminal, else 0 with errno ENOTTY.
    pub inline fn isatty(fd: i32) -> i32 {
        return c::isatty(fd)
    }

    // --- preview 2: sockets and readiness ---------------------------------
    //
    // wasi-libc's preview 2 build makes these over wasi:sockets and
    // wasi:io's pollables, and keeps one descriptor table for files and
    // sockets: a descriptor from openat or socket is libc's, so its reads,
    // writes and seeks go through libc too.

    eval if defined!(__wasip2__) {
        pub inline fn fcntl(fd: i32, cmd: i32, arg: i32) -> i32 {
            return c::fcntl(fd, cmd, arg)
        }

        pub inline fn pread(fd: i32, buf: unsafe *void, len: usize, off: i64) unsafe -> isize {
            return c::pread(fd, buf, len, off)
        }

        pub inline fn pwrite(fd:  i32,
                             buf: unsafe *const void,
                             len: usize,
                             off: i64) unsafe -> isize {
            return c::pwrite(fd, buf, len, off)
        }

        pub inline fn readv(fd: i32, iov: unsafe *const IoVec, count: i32) unsafe -> isize {
            return c::readv(fd, iov, count)
        }

        pub inline fn writev(fd: i32, iov: unsafe *const IoVec, count: i32) unsafe -> isize {
            return c::writev(fd, iov, count)
        }

        pub inline fn poll(fds: unsafe *PollFd, count: NfdsT, timeout_ms: i32) unsafe -> i32 {
            return c::poll(fds, count, timeout_ms)
        }

        pub inline fn socket(domain: i32, kind: i32, protocol: i32) -> i32 {
            return c::socket(domain, kind, protocol)
        }

        pub inline fn bind(fd: i32, addr: unsafe *const SockAddr, len: SockLen) unsafe -> i32 {
            return c::bind(fd, addr, len)
        }

        pub inline fn listen(fd: i32, backlog: i32) -> i32 {
            return c::listen(fd, backlog)
        }

        /// `addr` and `len` may both be null. `flags`: SOCK_NONBLOCK.
        pub inline fn accept4(fd:    i32,
                              addr:  unsafe *SockAddr,
                              len:   unsafe *SockLen,
                              flags: i32) unsafe -> i32 {
            return c::accept4(fd, addr, len, flags)
        }

        pub inline fn connect(fd: i32, addr: unsafe *const SockAddr, len: SockLen) unsafe -> i32 {
            return c::connect(fd, addr, len)
        }

        pub inline fn getsockname(fd:   i32,
                                  addr: unsafe *SockAddr,
                                  len:  unsafe *SockLen) unsafe -> i32 {
            return c::getsockname(fd, addr, len)
        }

        pub inline fn getpeername(fd:   i32,
                                  addr: unsafe *SockAddr,
                                  len:  unsafe *SockLen) unsafe -> i32 {
            return c::getpeername(fd, addr, len)
        }

        /// `flags`: MSG_DONTWAIT on any socket; MSG_NOSIGNAL on a TCP one only
        /// (UDP refuses it, and no WASI program gets SIGPIPE).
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
    }
}
