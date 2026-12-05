/// --- The Kairo Project ----------------------- Lib/std/os/linux/types.k --- ///
///
///   The C types std::os::linux passes to the kernel and to libc, as aliases:
///   an alias is the C type itself, so a value made here passes to any C
///   function that takes it. Kernel-ABI layouts libc does not share come from
///   the shim (`kos::`), each pinned there by static_assert. Also the C
///   macros that read these types (W*, CMSG_*, CPU_*), as functions.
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

    /// A syscall argument register: `long`, or `long long` on x32, where
    /// registers are 64-bit and `long` is 32.
    pub type SysArg = c::kos::sarg

    // kernel layouts (kos::, linux.hh)

    /// `struct __kernel_timespec`: 64-bit seconds and nanoseconds on every arch.
    /// The time syscalls of os::linux::sys take this.
    pub type KernelTimespec = c::kos::kernel_timespec
    /// `struct __kernel_sock_timeval`: 64-bit seconds and microseconds, what
    /// SO_RCVTIMEO and SO_SNDTIMEO take and SO_TIMESTAMP delivers on every arch.
    pub type KernelSockTimeval = c::kos::kernel_sock_timeval
    /// `struct __kernel_itimerspec`, for timerfd_settime and timerfd_gettime.
    pub type KernelItimerspec = c::kos::kernel_itimerspec
    /// The kernel's signal set: 8 bytes, 16 on mips. Its size is `SIGSET_SIZE`.
    pub type KernelSigset = c::kos::kernel_sigset
    /// The `struct sigaction` rt_sigaction reads. Field names are `handler`,
    /// `flags`, `restorer` and `mask`.
    pub type KernelSigaction = c::kos::kernel_sigaction
    /// The `struct termios` TCGETS and TCSETS read: not libc's termios.
    pub type KernelTermios = c::kos::kernel_termios
    /// One record of getdents64's output; `d_name` runs to `d_reclen`.
    pub type LinuxDirent64 = c::kos::linux_dirent64
    /// `struct statx`: libc's when it has one, else the kernel's layout.
    pub type Statx = c::kos::statx_t
    /// The timestamp of a `Statx`.
    pub type StatxTimestamp = c::kos::statx_timestamp_t
    /// `struct rusage` as wait4 writes it (old timevals, register-wide fields).
    pub type KernelRusage = c::kos::kernel_rusage
    /// `struct rlimit64`, for prlimit64.
    pub type KernelRlimit64 = c::kos::kernel_rlimit64
    /// `struct flock64`, for the F_OFD_* fcntl commands.
    pub type KernelFlock64 = c::kos::kernel_flock64

    // libc layouts the kernel shares (pinned against it in linux.hh)

    /// `struct pollfd`.
    pub type PollFd = c::pollfd
    /// `struct winsize`, for TIOCGWINSZ.
    pub type Winsize = c::kos::winsize
    /// `struct iovec`.
    pub type IoVec = c::kos::iovec
    /// `struct msghdr`.
    pub type MsgHdr = c::msghdr
    /// `struct mmsghdr`.
    pub type MMsgHdr = c::mmsghdr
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
    /// `socklen_t`.
    pub type SockLen = c::kos::socklen_t
    /// `struct epoll_event` (packed on x86_64).
    pub type EpollEvent = c::epoll_event
    /// `struct utsname`.
    pub type Utsname = c::utsname
    /// `struct sysinfo`.
    pub type Sysinfo = c::kos::sysinfo_t
    /// `siginfo_t`, 128 bytes, as waitid writes it.
    pub type SigInfo = c::siginfo_t
    /// `stack_t`, for sigaltstack.
    pub type StackT = c::stack_t
    /// `cpu_set_t`, for sched_getaffinity and sched_setaffinity.
    pub type CpuSet = c::cpu_set_t

    // libc-only types (os::linux::libc)

    /// `struct timespec` as libc declares it (64-bit time on 64-bit arches; on
    /// 32-bit ones it depends on the libc and is not `KernelTimespec`).
    pub type Timespec = c::timespec
    /// libc's `sigset_t`.
    pub type SigSet = c::kos::sigset_t
    /// libc's `struct sigaction`.
    pub type Sigaction = c::kos::sigaction_t
    /// `pthread_t`.
    pub type PthreadT = c::kos::pthread_t
    /// `pthread_attr_t`.
    pub type PthreadAttr = c::kos::pthread_attr_t
    /// `pthread_key_t`.
    pub type PthreadKey = c::kos::pthread_key_t
    /// `posix_spawn_file_actions_t`.
    pub type PosixSpawnFileActions = c::posix_spawn_file_actions_t
    /// `posix_spawnattr_t`.
    pub type PosixSpawnAttr = c::posix_spawnattr_t
    /// `struct addrinfo`.
    pub type AddrInfo = c::addrinfo
    /// `pid_t`.
    pub type PidT = c::pid_t
    /// A signal handler: `void (*)(int)`.
    pub type SigHandler = c::kos::sighandler
    /// An SA_SIGINFO handler: `void (*)(int, siginfo_t *, void *)`.
    pub type SigInfoHandler = c::kos::siginfo_handler

    // wait statuses (wait4, waitpid)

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

    // epoll_data's u32 and u64 members (`.#u64` does not reach the C member)

    pub inline fn epoll_data_u32(ev: unsafe *const EpollEvent) unsafe -> u32 {
        return c::kos::epoll_data_u32(ev)
    }

    pub inline fn epoll_data_u64(ev: unsafe *const EpollEvent) unsafe -> u64 {
        return c::kos::epoll_data_u64(ev)
    }

    pub inline fn epoll_set_data_u32(ev: unsafe *EpollEvent, value: u32) unsafe {
        c::kos::epoll_set_data_u32(ev, value)
    }

    pub inline fn epoll_set_data_u64(ev: unsafe *EpollEvent, value: u64) unsafe {
        c::kos::epoll_set_data_u64(ev, value)
    }

    // cpu sets (sched_getaffinity)

    pub inline fn cpu_count(set: unsafe *const CpuSet) unsafe -> i32 {
        return c::kos::cpu_count(set)
    }

    pub inline fn cpu_zero(set: unsafe *CpuSet) unsafe {
        c::kos::cpu_zero(set)
    }

    pub inline fn cpu_set(cpu: i32, set: unsafe *CpuSet) unsafe {
        c::kos::cpu_set(cpu, set)
    }

    pub inline fn cpu_isset(cpu: i32, set: unsafe *const CpuSet) unsafe -> bool {
        return c::kos::cpu_isset(cpu, set)
    }
}
