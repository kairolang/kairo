/// --- The Kairo Project ----------------------- Lib/os/linux/types.k --- ///
///
///   The C types os::linux passes to the kernel and to libc, as aliases:
///   an alias is the C type itself, so a value made here passes to any C
///   function that takes it. Kernel-ABI layouts libc does not share come from
///   the shim (`os::`), each pinned there by static_assert. Also the C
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
    ffi "c++" import "../include/linux.hh" as c

    /// A syscall argument register: `long`, or `long long` on x32, where
    /// registers are 64-bit and `long` is 32.
    pub type SysArg = c::os::sarg

    // kernel layouts (os::, linux.hh)

    /// `struct __kernel_timespec`: 64-bit seconds and nanoseconds on every arch.
    /// The time syscalls of os::linux take this.
    pub type KernelTimespec = c::os::kernel_timespec
    /// `struct __kernel_sock_timeval`: 64-bit seconds and microseconds, what
    /// SO_RCVTIMEO and SO_SNDTIMEO take and SO_TIMESTAMP delivers on every arch.
    pub type KernelSockTimeval = c::os::kernel_sock_timeval
    /// `struct __kernel_itimerspec`, for timerfd_settime and timerfd_gettime.
    pub type KernelItimerspec = c::os::kernel_itimerspec
    /// The kernel's signal set: 8 bytes, 16 on mips. Its size is `SIGSET_SIZE`.
    pub type KernelSigset = c::os::kernel_sigset
    /// The `struct sigaction` rt_sigaction reads. Field names are `handler`,
    /// `flags`, `restorer` and `mask`.
    pub type KernelSigaction = c::os::kernel_sigaction
    /// The `struct termios` TCGETS and TCSETS read: not libc's termios.
    pub type KernelTermios = c::os::kernel_termios
    /// One record of getdents64's output; `d_name` runs to `d_reclen`.
    pub type LinuxDirent64 = c::os::linux_dirent64
    /// `struct statx`: libc's when it has one, else the kernel's layout.
    pub type Statx = c::os::statx_t
    /// The timestamp of a `Statx`.
    pub type StatxTimestamp = c::os::statx_timestamp_t
    /// `struct rusage` as wait4 writes it (old timevals, register-wide fields).
    pub type KernelRusage = c::os::kernel_rusage
    /// `struct rlimit64`, for prlimit64.
    pub type KernelRlimit64 = c::os::kernel_rlimit64
    /// `struct flock64`, for the F_OFD_* fcntl commands.
    pub type KernelFlock64 = c::os::kernel_flock64

    /// `struct io_uring_sqe`, 64 bytes, its unions flattened to `off`, `addr`
    /// and `op_flags`.
    pub type IoUringSqe = c::os::io_uring_sqe
    /// `struct io_uring_cqe`.
    pub type IoUringCqe = c::os::io_uring_cqe
    /// `struct io_uring_params`, for io_uring_setup.
    pub type IoUringParams = c::os::io_uring_params
    /// `struct io_uring_getevents_arg`, io_uring_enter's argument under
    /// IORING_ENTER_EXT_ARG.
    pub type IoUringGeteventsArg = c::os::io_uring_getevents_arg
    /// The head of one inotify record: `wd`, `mask`, `cookie`, `len`; the
    /// name's `len` bytes follow it.
    pub type InotifyEventHead = c::os::inotify_event_head

    // libc layouts the kernel shares (pinned against it in linux.hh)

    /// `struct mmsghdr`.
    pub type MMsgHdr = c::mmsghdr
    /// `struct epoll_event` (packed on x86_64).
    pub type EpollEvent = c::epoll_event
    /// `struct sysinfo`.
    pub type Sysinfo = c::os::sysinfo_t
    /// `siginfo_t`, 128 bytes, as waitid writes it.
    pub type SigInfo = c::siginfo_t
    /// `cpu_set_t`, for sched_getaffinity and sched_setaffinity.
    pub type CpuSet = c::cpu_set_t

    // libc-only types (os::linux)

    /// `pthread_key_t`.
    pub type PthreadKey = c::os::pthread_key_t
    /// An SA_SIGINFO handler: `void (*)(int, siginfo_t *, void *)`.
    pub type SigInfoHandler = c::os::siginfo_handler

    /// `fn(arg: unsafe *void) -> i32`, what `clone_vfork` runs in the child.
    pub type CloneFn = c::os::clone_fn

    // siginfo_t fields that are macros over a union in libc

    pub inline fn siginfo_pid(info: unsafe *const SigInfo) unsafe -> i32 {
        return c::os::siginfo_pid(info)
    }

    /// The exit code (CLD_EXITED) or the signal (CLD_KILLED, CLD_DUMPED).
    pub inline fn siginfo_status(info: unsafe *const SigInfo) unsafe -> i32 {
        return c::os::siginfo_status(info)
    }

    pub inline fn siginfo_code(info: unsafe *const SigInfo) unsafe -> i32 {
        return c::os::siginfo_code(info)
    }

    // wait statuses (wait4, waitpid)

    // control messages (sendmsg, recvmsg)

    // epoll_data's u32 and u64 members (`.#u64` does not reach the C member)

    pub inline fn epoll_data_u32(ev: unsafe *const EpollEvent) unsafe -> u32 {
        return c::os::epoll_data_u32(ev)
    }

    pub inline fn epoll_data_u64(ev: unsafe *const EpollEvent) unsafe -> u64 {
        return c::os::epoll_data_u64(ev)
    }

    pub inline fn epoll_set_data_u32(ev: unsafe *EpollEvent, value: u32) unsafe {
        c::os::epoll_set_data_u32(ev, value)
    }

    pub inline fn epoll_set_data_u64(ev: unsafe *EpollEvent, value: u64) unsafe {
        c::os::epoll_set_data_u64(ev, value)
    }

    // cpu sets (sched_getaffinity)

    pub inline fn cpu_count(set: unsafe *const CpuSet) unsafe -> i32 {
        return c::os::cpu_count(set)
    }

    pub inline fn cpu_zero(set: unsafe *CpuSet) unsafe {
        c::os::cpu_zero(set)
    }

    pub inline fn cpu_set(cpu: i32, set: unsafe *CpuSet) unsafe {
        c::os::cpu_set(cpu, set)
    }

    pub inline fn cpu_isset(cpu: i32, set: unsafe *const CpuSet) unsafe -> bool {
        return c::os::cpu_isset(cpu, set)
    }
}
