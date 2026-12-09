/// --- The Kairo Project ----------------------- Lib/os/posix/types.k --- ///
///
///   The C types os::posix passes to libc on macOS, FreeBSD and NetBSD,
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

eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
    ffi "c++" import "../include/posix.hh" as c

    // scalar typedefs whose width differs between the OSes

    /// `mode_t`: 16 bits on macOS and FreeBSD, 32 on NetBSD.
    pub type ModeT = c::os::mode_t_alias
    /// `clockid_t`: an enum on macOS, `int` on the BSDs. The CLOCK_*
    /// constants have this type.
    pub type ClockId = c::os::clockid_t_alias
    /// `tcflag_t`: `unsigned long` on macOS, `unsigned int` on the BSDs.
    pub type TcFlag = c::os::tcflag_t_alias
    /// `pid_t`.
    pub type PidT = c::os::pid_t_alias
    /// `uid_t`.
    pub type UidT = c::os::uid_t_alias
    /// `gid_t`.
    pub type GidT = c::os::gid_t_alias
    /// `socklen_t`.
    pub type SockLen = c::os::socklen_t_alias
    /// `nfds_t`, poll's descriptor count.
    pub type NfdsT = c::os::nfds_t_alias

    // structs

    /// `struct stat`. On x86_64 macOS fstat and fstatat bind to their
    /// `$INODE64` symbols, which fill this 64-bit-inode layout.
    pub type Stat = c::os::stat_t
    /// `struct rlimit`: `rlim_cur`, the soft limit, and `rlim_max`.
    pub type Rlimit = c::os::rlimit_s
    /// `struct timespec`.
    pub type Timespec = c::os::timespec_s
    /// `struct timeval`, for SO_RCVTIMEO and SO_SNDTIMEO off Linux (os::linux
    /// has the kernel's own).
    pub type Timeval = c::os::timeval_s
    /// `struct linger`, for SO_LINGER.
    pub type Linger = c::os::linger_s
    /// `struct pollfd`.
    pub type PollFd = c::os::pollfd_s
    /// `struct winsize`, for TIOCGWINSZ.
    pub type Winsize = c::os::winsize_s
    /// `struct termios`, for TIOCGETA and TIOCSETA.
    pub type Termios = c::os::termios_s
    /// `struct iovec`.
    pub type IoVec = c::os::iovec_s
    /// `struct msghdr`.
    pub type MsgHdr = c::os::msghdr_s
    /// `struct cmsghdr`.
    pub type CMsgHdr = c::os::cmsghdr_s
    /// `struct sockaddr`.
    pub type SockAddr = c::os::sockaddr_s
    /// `struct sockaddr_in`.
    pub type SockAddrIn = c::os::sockaddr_in_s
    /// `struct sockaddr_in6`.
    pub type SockAddrIn6 = c::os::sockaddr_in6_s
    /// `struct sockaddr_un`.
    pub type SockAddrUn = c::os::sockaddr_un_s
    /// `struct sockaddr_storage`.
    pub type SockAddrStorage = c::os::sockaddr_storage_s
    /// `struct addrinfo`.
    pub type AddrInfo = c::os::addrinfo_s
    /// `struct group`, a group database entry.
    pub type Group = c::os::group_s
    /// `struct passwd`, a user database entry.
    pub type Passwd = c::os::passwd_s
    /// `struct utsname`.
    pub type Utsname = c::os::utsname_s
    /// `DIR`, the directory stream of fdopendir and readdir.
    pub type Dir = c::os::DIR_alias
    /// `struct dirent`, as readdir returns it.
    pub type Dirent = c::os::dirent_s
    /// `sigset_t`.
    pub type SigSet = c::os::sigset_t_alias
    /// `struct sigaction`.
    pub type Sigaction = c::os::sigaction_t
    /// `stack_t`, for sigaltstack.
    pub type StackT = c::os::stack_t_alias
    /// A signal handler: `void (*)(int)`.
    pub type SigHandler = c::os::sighandler
    /// `pthread_t`.
    pub type PthreadT = c::os::pthread_t_alias
    /// `pthread_attr_t`.
    pub type PthreadAttr = c::os::pthread_attr_t_alias
    /// `posix_spawn_file_actions_t`.
    pub type PosixSpawnFileActions = c::os::posix_spawn_file_actions_t_alias
    /// `posix_spawnattr_t`.
    pub type PosixSpawnAttr = c::os::posix_spawnattr_t_alias

    // wait statuses (waitpid)

    pub inline fn wifexited(status: i32) -> bool {
        return c::os::wifexited(status)
    }

    pub inline fn wexitstatus(status: i32) -> i32 {
        return c::os::wexitstatus(status)
    }

    pub inline fn wifsignaled(status: i32) -> bool {
        return c::os::wifsignaled(status)
    }

    pub inline fn wtermsig(status: i32) -> i32 {
        return c::os::wtermsig(status)
    }

    pub inline fn wifstopped(status: i32) -> bool {
        return c::os::wifstopped(status)
    }

    pub inline fn wstopsig(status: i32) -> i32 {
        return c::os::wstopsig(status)
    }

    // control messages (sendmsg, recvmsg)

    /// The first control message of `msg`, or null.
    pub inline fn cmsg_firsthdr(msg: unsafe *MsgHdr) unsafe -> unsafe *CMsgHdr {
        return c::os::cmsg_firsthdr(msg)
    }

    /// The control message after `cmsg`, or null.
    pub inline fn cmsg_nxthdr(msg:  unsafe *MsgHdr,
                              cmsg: unsafe *CMsgHdr) unsafe -> unsafe *CMsgHdr {
        return c::os::cmsg_nxthdr(msg, cmsg)
    }

    pub inline fn cmsg_data(cmsg: unsafe *CMsgHdr) unsafe -> unsafe *u8 {
        return c::os::cmsg_data(cmsg)
    }

    /// Bytes of control buffer one message with `len` data bytes takes.
    pub inline fn cmsg_space(len: usize) -> usize {
        return c::os::cmsg_space(len)
    }

    /// The `cmsg_len` of a message with `len` data bytes.
    pub inline fn cmsg_len(len: usize) -> usize {
        return c::os::cmsg_len(len)
    }
}
