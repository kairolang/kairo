/// --- The Kairo Project ----------------------- Lib/std/os/posix/types.k --- ///
///
///   The C types std::os::posix passes to libc on macOS, FreeBSD and NetBSD,
///   as aliases: an alias is the C type itself, so a value made here passes
///   to any C function that takes it. The layout behind each one is the
///   target's own. Also the C macros that read these types (W*, CMSG_*), as
///   functions.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

eval if defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
    ffi "c++" import "../include/kos/posix.hh" as c

    // scalar typedefs whose width differs between the OSes

    /// `mode_t`: 16 bits on macOS and FreeBSD, 32 on NetBSD.
    pub type ModeT = c::mode_t
    /// `clockid_t`: an enum on macOS, `int` on the BSDs. The CLOCK_*
    /// constants have this type.
    pub type ClockId = c::clockid_t
    /// `tcflag_t`: `unsigned long` on macOS, `unsigned int` on the BSDs.
    pub type TcFlag = c::tcflag_t
    /// `pid_t`.
    pub type PidT = c::pid_t
    /// `uid_t`.
    pub type UidT = c::uid_t
    /// `gid_t`.
    pub type GidT = c::gid_t
    /// `socklen_t`.
    pub type SockLen = c::socklen_t
    /// `nfds_t`, poll's descriptor count.
    pub type NfdsT = c::nfds_t

    // structs

    /// `struct stat`. On x86_64 macOS fstat and fstatat bind to their
    /// `$INODE64` symbols, which fill this 64-bit-inode layout.
    pub type Stat = c::kos::stat_t
    /// `struct timespec`.
    pub type Timespec = c::timespec
    /// `struct pollfd`.
    pub type PollFd = c::pollfd
    /// `struct kevent`. Its field types differ per OS (`udata` is `void*`
    /// everywhere, `filter` and `flags` are 32-bit on NetBSD).
    pub type Kevent = c::kos::kevent_t
    /// `struct winsize`, for TIOCGWINSZ.
    pub type Winsize = c::winsize
    /// `struct termios`, for TIOCGETA and TIOCSETA.
    pub type Termios = c::termios
    /// `struct iovec`.
    pub type IoVec = c::iovec
    /// `struct msghdr`.
    pub type MsgHdr = c::msghdr
    /// `struct cmsghdr`.
    pub type CMsgHdr = c::cmsghdr
    /// `struct sockaddr`.
    pub type SockAddr = c::sockaddr
    /// `struct sockaddr_in`.
    pub type SockAddrIn = c::sockaddr_in
    /// `struct sockaddr_in6`.
    pub type SockAddrIn6 = c::sockaddr_in6
    /// `struct sockaddr_un`.
    pub type SockAddrUn = c::sockaddr_un
    /// `struct sockaddr_storage`.
    pub type SockAddrStorage = c::sockaddr_storage
    /// `struct addrinfo`.
    pub type AddrInfo = c::addrinfo
    /// `struct utsname`.
    pub type Utsname = c::utsname
    /// `DIR`, the directory stream of fdopendir and readdir.
    pub type Dir = c::DIR
    /// `struct dirent`, as readdir returns it.
    pub type Dirent = c::dirent
    /// `sigset_t`.
    pub type SigSet = c::sigset_t
    /// `struct sigaction`.
    pub type Sigaction = c::kos::sigaction_t
    /// `stack_t`, for sigaltstack.
    pub type StackT = c::stack_t
    /// A signal handler: `void (*)(int)`.
    pub type SigHandler = c::kos::sighandler
    /// `pthread_t`.
    pub type PthreadT = c::pthread_t
    /// `pthread_attr_t`.
    pub type PthreadAttr = c::pthread_attr_t
    /// `posix_spawn_file_actions_t`.
    pub type PosixSpawnFileActions = c::posix_spawn_file_actions_t
    /// `posix_spawnattr_t`.
    pub type PosixSpawnAttr = c::posix_spawnattr_t

    // wait statuses (waitpid)

    pub inline fn wifexited(status: i32) -> bool {
        return c::kos::wifexited(status)
    }

    pub inline fn wexitstatus(status: i32) -> i32 {
        return c::kos::wexitstatus(status)
    }

    pub inline fn wifsignaled(status: i32) -> bool {
        return c::kos::wifsignaled(status)
    }

    pub inline fn wtermsig(status: i32) -> i32 {
        return c::kos::wtermsig(status)
    }

    pub inline fn wifstopped(status: i32) -> bool {
        return c::kos::wifstopped(status)
    }

    pub inline fn wstopsig(status: i32) -> i32 {
        return c::kos::wstopsig(status)
    }

    // control messages (sendmsg, recvmsg)

    /// The first control message of `msg`, or null.
    pub inline fn cmsg_firsthdr(msg: unsafe *MsgHdr) unsafe -> unsafe *CMsgHdr {
        return c::kos::cmsg_firsthdr(msg)
    }

    /// The control message after `cmsg`, or null.
    pub inline fn cmsg_nxthdr(msg:  unsafe *MsgHdr,
                              cmsg: unsafe *CMsgHdr) unsafe -> unsafe *CMsgHdr {
        return c::kos::cmsg_nxthdr(msg, cmsg)
    }

    pub inline fn cmsg_data(cmsg: unsafe *CMsgHdr) unsafe -> unsafe *u8 {
        return c::kos::cmsg_data(cmsg)
    }

    /// Bytes of control buffer one message with `len` data bytes takes.
    pub inline fn cmsg_space(len: usize) -> usize {
        return c::kos::cmsg_space(len)
    }

    /// The `cmsg_len` of a message with `len` data bytes.
    pub inline fn cmsg_len(len: usize) -> usize {
        return c::kos::cmsg_len(len)
    }
}
