#!/usr/bin/env python3
"""Generate Lib/os/<os>/consts.k: every C constant os re-exports, as
`pub eval NAME: T = NAME!`.

For each group of the OS table (a header, a name pattern or list, the Kairo
type of the parameter the constant is passed to) the script:

  1. dumps the macros of the group's header on every target (kcc -dM -E),
  2. keeps the names that match and that every target defines,
  3. probes `NAME!` with `kairo --type-check-only` on every target and drops a
     name that fails anywhere (a function-like body, a pointer cast, a value
     that does not fit the type),
  4. writes consts.k, gated on the OS, and a JSON report of every dropped name
     with the reason (the coverage matrix in the check-in reads it).

A constant that NAME! cannot read but sys needs is added to the OS shim as a
constexpr by hand and listed in SHIM below, so it lands in consts.k too.

    python3 Scripts/os_consts.py linux --kairo <bin/kairo> --report out.json

`oracle` writes the constants test's C++ side: it captures every macro a
consts.k line reads, then includes the header `kairo --emit-headers` wrote for
consts.k and static_asserts that Kairo's value equals the macro's, converted
to the same C type. clang decides each macro's value, so a NAME! that reads a
macro differently from clang fails the test.

    python3 Scripts/os_consts.py oracle Lib/os/linux/consts.k -o t.cpp
    kcc --target=<t> -fsyntax-only -I <emit dir> -I Lib/os/include t.cpp
"""

import argparse
import json
import os
import re
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)

# (group title, header, pattern or [names], Kairo type)
LINUX_GROUPS = [
    ("errno values", "errno.h", r"E[A-Z0-9]+", "i32"),
    ("open flags", "fcntl.h", r"O_[A-Z0-9_]+", "i32"),
    ("*at flags and AT_FDCWD", "fcntl.h", r"AT_(FDCWD|SYMLINK_NOFOLLOW|SYMLINK_FOLLOW|REMOVEDIR|EACCESS|NO_AUTOMOUNT|EMPTY_PATH|STATX_[A-Z_]+|RECURSIVE)", "i32"),
    ("fcntl commands", "fcntl.h", r"F_(DUPFD|DUPFD_CLOEXEC|GETFD|SETFD|GETFL|SETFL|GETLK|SETLK|SETLKW|OFD_GETLK|OFD_SETLK|OFD_SETLKW|RDLCK|WRLCK|UNLCK|GETPIPE_SZ|SETPIPE_SZ|ADD_SEALS|GET_SEALS|SEAL_[A-Z_]+)", "i32"),
    ("descriptor flags", "fcntl.h", ["FD_CLOEXEC"], "i32"),
    ("file mode bits", "sys/stat.h", r"S_I(FMT|FSOCK|FLNK|FREG|FBLK|FDIR|FCHR|FIFO|SUID|SGID|SVTX|RWXU|RUSR|WUSR|XUSR|RWXG|RGRP|WGRP|XGRP|RWXO|ROTH|WOTH|XOTH)", "u32"),
    ("lseek whence", "unistd.h", r"SEEK_(SET|CUR|END|DATA|HOLE)", "i32"),
    ("access modes", "unistd.h", ["F_OK", "R_OK", "W_OK", "X_OK"], "i32"),
    ("standard descriptors", "unistd.h", ["STDIN_FILENO", "STDOUT_FILENO", "STDERR_FILENO"], "i32"),
    ("memory protection", "sys/mman.h", r"PROT_[A-Z_]+", "i32"),
    ("mmap flags", "sys/mman.h", r"MAP_[A-Z0-9_]+", "i32"),
    ("madvise advice", "sys/mman.h", r"MADV_[A-Z_]+", "i32"),
    ("mremap flags", "sys/mman.h", r"MREMAP_[A-Z_]+", "i32"),
    ("msync and mlock flags", "sys/mman.h", r"(MS_(ASYNC|SYNC|INVALIDATE)|MCL_[A-Z]+|MLOCK_ONFAULT)", "i32"),
    ("clocks", "time.h", r"CLOCK_[A-Z_]+", "i32"),
    ("timer flags", "time.h", ["TIMER_ABSTIME"], "i32"),
    ("epoll operations", "sys/epoll.h", r"EPOLL_(CTL_[A-Z]+|CLOEXEC)", "i32"),
    ("epoll events", "sys/epoll.h", r"EPOLL[A-Z]+", "u32"),
    ("eventfd flags", "sys/eventfd.h", r"EFD_(CLOEXEC|NONBLOCK|SEMAPHORE)", "i32"),
    ("timerfd flags", "sys/timerfd.h", r"TFD_(CLOEXEC|NONBLOCK|TIMER_ABSTIME|TIMER_CANCEL_ON_SET)", "i32"),
    ("poll events", "poll.h", r"POLL[A-Z]+", "i16"),
    ("address families", "sys/socket.h", r"AF_[A-Z0-9_]+", "i32"),
    ("socket types and flags", "sys/socket.h", r"SOCK_[A-Z]+", "i32"),
    ("socket levels", "sys/socket.h", r"SOL_[A-Z]+", "i32"),
    ("socket options", "sys/socket.h", r"SO_[A-Z0-9_]+", "i32"),
    ("message flags", "sys/socket.h", r"MSG_[A-Z_]+", "i32"),
    ("shutdown modes", "sys/socket.h", r"SHUT_(RD|WR|RDWR)", "i32"),
    ("control messages", "sys/socket.h", r"SCM_(RIGHTS|CREDENTIALS)", "i32"),
    ("listen backlog", "sys/socket.h", ["SOMAXCONN"], "i32"),
    ("IP protocols", "netinet/in.h", r"IPPROTO_[A-Z0-9]+", "i32"),
    ("IP options", "netinet/in.h", ["IP_TOS", "IP_TTL", "IP_MULTICAST_IF", "IP_MULTICAST_TTL", "IP_MULTICAST_LOOP", "IP_ADD_MEMBERSHIP", "IP_DROP_MEMBERSHIP", "IPV6_V6ONLY", "IPV6_UNICAST_HOPS", "IPV6_MULTICAST_IF", "IPV6_MULTICAST_HOPS", "IPV6_MULTICAST_LOOP", "IPV6_JOIN_GROUP", "IPV6_LEAVE_GROUP"], "i32"),
    ("IPv4 addresses (host order)", "netinet/in.h", ["INADDR_ANY", "INADDR_LOOPBACK", "INADDR_BROADCAST", "INADDR_NONE"], "u32"),
    ("TCP options", "netinet/tcp.h", ["TCP_NODELAY", "TCP_MAXSEG", "TCP_CORK", "TCP_KEEPIDLE", "TCP_KEEPINTVL", "TCP_KEEPCNT", "TCP_DEFER_ACCEPT", "TCP_INFO", "TCP_QUICKACK", "TCP_CONGESTION", "TCP_USER_TIMEOUT", "TCP_FASTOPEN", "TCP_NOTSENT_LOWAT"], "i32"),
    ("getaddrinfo flags and errors", "netdb.h", r"(AI_[A-Z]+|EAI_[A-Z]+|NI_[A-Z]+)", "i32"),
    ("signals", "signal.h", r"SIG(HUP|INT|QUIT|ILL|TRAP|ABRT|IOT|BUS|FPE|KILL|USR1|SEGV|USR2|PIPE|ALRM|TERM|STKFLT|CHLD|CONT|STOP|TSTP|TTIN|TTOU|URG|XCPU|XFSZ|VTALRM|PROF|WINCH|IO|POLL|PWR|SYS)", "i32"),
    ("signal mask operations", "signal.h", ["SIG_BLOCK", "SIG_UNBLOCK", "SIG_SETMASK"], "i32"),
    ("sigaction flags", "signal.h", r"SA_(NOCLDSTOP|NOCLDWAIT|SIGINFO|ONSTACK|RESTART|NODEFER|RESETHAND|RESTORER)", "i32"),
    ("signal stacks", "signal.h", ["SS_ONSTACK", "SS_DISABLE", "MINSIGSTKSZ", "SIGSTKSZ"], "i32"),
    ("wait options", "sys/wait.h", r"W(NOHANG|UNTRACED|CONTINUED|EXITED|STOPPED|NOWAIT)", "i32"),
    ("directory entry types", "dirent.h", r"DT_(UNKNOWN|FIFO|CHR|DIR|BLK|REG|LNK|SOCK|WHT)", "u8"),
    ("flock operations", "sys/file.h", r"LOCK_(SH|EX|NB|UN)", "i32"),
    ("dlopen flags", "dlfcn.h", r"RTLD_(LAZY|NOW|GLOBAL|LOCAL|NODELETE|NOLOAD|DEEPBIND)", "i32"),
    ("sysconf names", "unistd.h", r"_SC_(ARG_MAX|CHILD_MAX|CLK_TCK|NGROUPS_MAX|OPEN_MAX|PAGESIZE|PAGE_SIZE|NPROCESSORS_CONF|NPROCESSORS_ONLN|PHYS_PAGES|AVPHYS_PAGES|IOV_MAX|HOST_NAME_MAX|LOGIN_NAME_MAX|LINE_MAX|GETPW_R_SIZE_MAX|GETGR_R_SIZE_MAX|THREAD_STACK_MIN|THREAD_KEYS_MAX|SIGQUEUE_MAX|TTY_NAME_MAX|SYMLOOP_MAX)", "i32"),
    ("auxiliary vector keys", "sys/auxv.h", r"AT_(PAGESZ|HWCAP|HWCAP2|HWCAP3|HWCAP4|RANDOM|SECURE|PHDR|PHENT|PHNUM|ENTRY|BASE|EXECFN|PLATFORM|CLKTCK|MINSIGSTKSZ|SYSINFO_EHDR|UID|EUID|GID|EGID)", "usize"),
    ("resource limits", "sys/resource.h", r"RLIMIT_(CPU|FSIZE|DATA|STACK|CORE|RSS|NOFILE|AS|NPROC|MEMLOCK|LOCKS|SIGPENDING|MSGQUEUE|NICE|RTPRIO|RTTIME)", "i32"),
    ("spawn attribute flags", "spawn.h", r"POSIX_SPAWN_(RESETIDS|SETPGROUP|SETSIGDEF|SETSIGMASK|SETSCHEDPARAM|SETSCHEDULER|USEVFORK|SETSID)", "i16"),
    ("terminal input flags", "termios.h", ["IGNBRK", "BRKINT", "IGNPAR", "PARMRK", "INPCK", "ISTRIP", "INLCR", "IGNCR", "ICRNL", "IXON", "IXANY", "IXOFF", "IUTF8"], "u32"),
    ("terminal output flags", "termios.h", ["OPOST", "ONLCR"], "u32"),
    ("terminal control flags", "termios.h", ["CSIZE", "CS5", "CS6", "CS7", "CS8", "CSTOPB", "CREAD", "PARENB", "PARODD", "HUPCL", "CLOCAL"], "u32"),
    ("terminal local flags", "termios.h", ["ISIG", "ICANON", "ECHO", "ECHOE", "ECHOK", "ECHONL", "NOFLSH", "TOSTOP", "IEXTEN"], "u32"),
    ("terminal control characters (c_cc indices)", "termios.h", ["VINTR", "VQUIT", "VERASE", "VKILL", "VEOF", "VTIME", "VMIN", "VSTART", "VSTOP", "VSUSP", "VEOL"], "usize"),
    ("tcsetattr actions", "termios.h", ["TCSANOW", "TCSADRAIN", "TCSAFLUSH"], "i32"),
]

# Constants the shim defines (kernel ABI no libc header carries, or one an
# older libc lacks, or an ioctl number). (group, [(KairoName, type, kos name)])
LINUX_SHIM = [
    ("futex operations (linux/futex.h)", [
        ("FUTEX_WAIT", "i32", "futex_wait"), ("FUTEX_WAKE", "i32", "futex_wake"),
        ("FUTEX_WAIT_BITSET", "i32", "futex_wait_bitset"), ("FUTEX_WAKE_BITSET", "i32", "futex_wake_bitset"),
        ("FUTEX_PRIVATE_FLAG", "i32", "futex_private_flag"), ("FUTEX_CLOCK_REALTIME", "i32", "futex_clock_realtime"),
        ("FUTEX_WAIT_PRIVATE", "i32", "futex_wait_private"), ("FUTEX_WAKE_PRIVATE", "i32", "futex_wake_private"),
        ("FUTEX_WAIT_BITSET_PRIVATE", "i32", "futex_wait_bitset_private"),
        ("FUTEX_WAKE_BITSET_PRIVATE", "i32", "futex_wake_bitset_private"),
        ("FUTEX_BITSET_MATCH_ANY", "u32", "futex_bitset_match_any")]),
    ("close_range flags (linux/close_range.h)", [
        ("CLOSE_RANGE_UNSHARE", "u32", "close_range_unshare"), ("CLOSE_RANGE_CLOEXEC", "u32", "close_range_cloexec")]),
    ("socket timeouts and timestamps (asm-generic/socket.h; the _NEW options on 32-bit arches)", [
        ("SO_RCVTIMEO", "i32", "so_rcvtimeo"), ("SO_SNDTIMEO", "i32", "so_sndtimeo"),
        ("SO_TIMESTAMP", "i32", "so_timestamp"), ("SO_TIMESTAMPNS", "i32", "so_timestampns"),
        ("SO_TIMESTAMPING", "i32", "so_timestamping")]),
    ("waitid id types (linux/wait.h)", [
        ("P_ALL", "i32", "p_all"), ("P_PID", "i32", "p_pid"), ("P_PGID", "i32", "p_pgid"), ("P_PIDFD", "i32", "p_pidfd")]),
    ("getrandom flags (linux/random.h)", [
        ("GRND_NONBLOCK", "u32", "grnd_nonblock"), ("GRND_RANDOM", "u32", "grnd_random"), ("GRND_INSECURE", "u32", "grnd_insecure")]),
    ("renameat2 flags (linux/fs.h)", [
        ("RENAME_NOREPLACE", "u32", "rename_noreplace"), ("RENAME_EXCHANGE", "u32", "rename_exchange"),
        ("RENAME_WHITEOUT", "u32", "rename_whiteout")]),
    ("statx mask bits (linux/stat.h)", [
        ("STATX_TYPE", "u32", "statx_type"), ("STATX_MODE", "u32", "statx_mode"), ("STATX_NLINK", "u32", "statx_nlink"),
        ("STATX_UID", "u32", "statx_uid"), ("STATX_GID", "u32", "statx_gid"), ("STATX_ATIME", "u32", "statx_atime"),
        ("STATX_MTIME", "u32", "statx_mtime"), ("STATX_CTIME", "u32", "statx_ctime"), ("STATX_INO", "u32", "statx_ino"),
        ("STATX_SIZE", "u32", "statx_size"), ("STATX_BLOCKS", "u32", "statx_blocks"),
        ("STATX_BASIC_STATS", "u32", "statx_basic_stats"), ("STATX_BTIME", "u32", "statx_btime"),
        ("STATX_MNT_ID", "u32", "statx_mnt_id")]),
    ("pidfd flags (linux/pidfd.h)", [("PIDFD_NONBLOCK", "i32", "pidfd_nonblock")]),
    ("the sigsetsize argument of the rt_sig* calls, ppoll and epoll_pwait", [
        ("SIGSET_SIZE", "usize", "sigset_size")]),
    ("ioctl requests (the kernel's unsigned int cmd)", [
        ("TCGETS", "u32", "tcgets"), ("TCSETS", "u32", "tcsets"), ("TCSETSW", "u32", "tcsetsw"),
        ("TIOCGWINSZ", "u32", "tiocgwinsz"), ("FIONBIO", "u32", "fionbio"), ("FIONREAD", "u32", "fionread"),
        ("FIOCLEX", "u32", "fioclex")]),
]

# The syscall numbers os::linux::sys uses: (Kairo name, [__NR_ candidates]).
# The first candidate the target defines wins. A number no candidate defines
# is -1, which the shim's sysN turns into -ENOSYS without trapping.
#
# A WIDE entry lists the time64 or 64-bit-offset form first and the plain call
# last; the plain call is taken only where registers are 64-bit (x32
# included), since on a 32-bit arch it takes a 32-bit time_t or off_t that the
# wrapper's argument types do not match. A 32-bit target whose headers lack
# the wide form gets -ENOSYS, never the narrow call.
#
# SHIM_FALLBACK names the kos:: constexpr for a number from 424 up, used where
# the target's kernel headers predate the call.
LINUX_NR = [
    ("READ", ["read"]), ("WRITE", ["write"]), ("CLOSE", ["close"]), ("DUP3", ["dup3"]),
    ("FCNTL", ["fcntl64", "fcntl"]), ("CLOSE_RANGE", ["close_range"]),
    ("MUNMAP", ["munmap"]), ("MPROTECT", ["mprotect"]), ("MADVISE", ["madvise"]), ("MREMAP", ["mremap"]),
    ("OPENAT", ["openat"]), ("PREAD64", ["pread64"]), ("PWRITE64", ["pwrite64"]),
    ("READV", ["readv"]), ("WRITEV", ["writev"]), ("PREADV2", ["preadv2"]), ("PWRITEV2", ["pwritev2"]),
    ("FSYNC", ["fsync"]), ("FDATASYNC", ["fdatasync"]), ("FTRUNCATE", ["ftruncate64", "ftruncate"]),
    ("FALLOCATE", ["fallocate"]), ("STATX", ["statx"]), ("GETDENTS64", ["getdents64"]),
    ("RENAMEAT2", ["renameat2"]), ("UNLINKAT", ["unlinkat"]), ("MKDIRAT", ["mkdirat"]),
    ("SYMLINKAT", ["symlinkat"]), ("LINKAT", ["linkat"]), ("READLINKAT", ["readlinkat"]),
    ("FCHMODAT", ["fchmodat"]), ("FCHOWNAT", ["fchownat"]), ("UTIMENSAT", ["utimensat_time64", "utimensat"]),
    ("FACCESSAT", ["faccessat"]), ("FACCESSAT2", ["faccessat2"]), ("FLOCK", ["flock"]),
    ("COPY_FILE_RANGE", ["copy_file_range"]), ("SENDFILE", ["sendfile64", "sendfile"]),
    ("GETCWD", ["getcwd"]), ("CHDIR", ["chdir"]), ("FCHDIR", ["fchdir"]), ("UMASK", ["umask"]),
    ("PIPE2", ["pipe2"]),
    ("EPOLL_CREATE1", ["epoll_create1"]), ("EPOLL_CTL", ["epoll_ctl"]), ("EPOLL_PWAIT", ["epoll_pwait"]),
    ("EPOLL_PWAIT2", ["epoll_pwait2"]), ("EVENTFD2", ["eventfd2"]), ("TIMERFD_CREATE", ["timerfd_create"]),
    ("TIMERFD_SETTIME", ["timerfd_settime64", "timerfd_settime"]),
    ("TIMERFD_GETTIME", ["timerfd_gettime64", "timerfd_gettime"]), ("PPOLL", ["ppoll_time64", "ppoll"]),
    ("FUTEX", ["futex_time64", "futex"]),
    ("CLOCK_GETTIME", ["clock_gettime64", "clock_gettime"]), ("CLOCK_GETRES", ["clock_getres_time64", "clock_getres"]),
    ("CLOCK_NANOSLEEP", ["clock_nanosleep_time64", "clock_nanosleep"]),
    ("GETRANDOM", ["getrandom"]),
    ("SOCKET", ["socket"]), ("SOCKETPAIR", ["socketpair"]), ("BIND", ["bind"]), ("LISTEN", ["listen"]),
    ("ACCEPT4", ["accept4"]), ("CONNECT", ["connect"]), ("GETSOCKNAME", ["getsockname"]),
    ("GETPEERNAME", ["getpeername"]), ("SENDTO", ["sendto"]), ("RECVFROM", ["recvfrom"]),
    ("SENDMSG", ["sendmsg"]), ("RECVMSG", ["recvmsg"]), ("SENDMMSG", ["sendmmsg"]),
    ("RECVMMSG", ["recvmmsg_time64", "recvmmsg"]), ("SHUTDOWN", ["shutdown"]),
    ("SETSOCKOPT", ["setsockopt"]), ("GETSOCKOPT", ["getsockopt"]),
    ("GETPID", ["getpid"]), ("GETTID", ["gettid"]), ("GETPPID", ["getppid"]), ("KILL", ["kill"]),
    ("TGKILL", ["tgkill"]), ("WAIT4", ["wait4"]), ("WAITID", ["waitid"]), ("PIDFD_OPEN", ["pidfd_open"]),
    ("PIDFD_SEND_SIGNAL", ["pidfd_send_signal"]), ("EXECVE", ["execve"]), ("EXIT_GROUP", ["exit_group"]),
    ("PRLIMIT64", ["prlimit64"]), ("SCHED_YIELD", ["sched_yield"]),
    ("SCHED_GETAFFINITY", ["sched_getaffinity"]), ("SCHED_SETAFFINITY", ["sched_setaffinity"]),
    ("IOCTL", ["ioctl"]), ("UNAME", ["uname"]), ("SYSINFO", ["sysinfo"]),
    ("RT_SIGACTION", ["rt_sigaction"]), ("RT_SIGPROCMASK", ["rt_sigprocmask"]),
    ("SIGALTSTACK", ["sigaltstack"]),
]
LINUX_NR_WIDE = {"FCNTL", "FTRUNCATE", "UTIMENSAT", "SENDFILE", "TIMERFD_SETTIME", "TIMERFD_GETTIME", "PPOLL", "FUTEX", "CLOCK_GETTIME", "CLOCK_GETRES", "CLOCK_NANOSLEEP", "RECVMMSG"}
LINUX_NR_SHIM_FALLBACK = {
    "PIDFD_SEND_SIGNAL": "nr_pidfd_send_signal", "PIDFD_OPEN": "nr_pidfd_open",
    "CLOSE_RANGE": "nr_close_range", "FACCESSAT2": "nr_faccessat2", "EPOLL_PWAIT2": "nr_epoll_pwait2",
}
# Numbers whose argument encoding the shim owns, read from it.
LINUX_NR_SHIM = [("MMAP", "nr_mmap"), ("LSEEK", "nr_lseek")]

NR_HEADER = """/// --- The Kairo Project -------------------------- Lib/os/linux/nr.k --- ///
///
///   The syscall numbers os::linux::sys uses, one table for every arch.
///   Generated by Scripts/os_consts.py: each NR_ is the first of its
///   candidates the target's <sys/syscall.h> defines (time64 and 64-bit-offset
///   forms first, so 32-bit arches take them and 64-bit arches fall through to
///   the plain ones), or -1 where the arch has none, which sys returns as
///   -ENOSYS without entering the kernel.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///
"""


def render_nr():
    lines = [NR_HEADER, "eval if defined!(__linux__) {", '    ffi "c++" import "../include/kos/linux.hh" as c']
    for name, kos in LINUX_NR_SHIM:
        lines.append("")
        lines.append("    pub eval NR_%s: isize = c::kos::%s as isize" % (name, kos))
    for name, cands in LINUX_NR:
        lines.append("")
        for i, cand in enumerate(cands):
            kw = "eval if" if i == 0 else "} else eval if"
            cond = "defined!(__NR_%s)" % cand
            if name in LINUX_NR_WIDE and i == len(cands) - 1:
                cond += " && KOS_SARG_BITS! == 64"
            lines.append("    %s %s {" % (kw, cond))
            lines.append("        pub eval NR_%s: isize = __NR_%s!" % (name, cand))
        lines.append("    } else {")
        fb = LINUX_NR_SHIM_FALLBACK.get(name)
        lines.append("        pub eval NR_%s: isize = %s" % (name, "c::kos::%s as isize" % fb if fb else "-1"))
        lines.append("    }")
    lines.append("}")
    return "\n".join(lines) + "\n"


# Per-name expressions where `NAME!` alone does not convert: C stores
# SA_RESETHAND (0x80000000, an unsigned int) in the int sa_flags, so it wraps.
LINUX_OVERRIDE = {
    "SA_RESETHAND": "(SA_RESETHAND! as u32) as i32",
}

# Arch-specific kernel constants: exported only where the target's headers
# define them. (name, type)
LINUX_OPTIONAL = [
    ("MAP_32BIT", "i32"),  # x86 only
    ("PROT_BTI", "i32"),   # aarch64 only
    ("PROT_MTE", "i32"),   # aarch64 only
    ("MAP_SYNC", "i32"),   # not mips (arch/mips/include/uapi/asm/mman.h)
    ("SIGSTKFLT", "i32"),  # not mips (arch/mips/include/uapi/asm/signal.h)
]

# --- windows ---------------------------------------------------------------
#
# Every group is dumped with the shim's include order in front (WINDOWS_PRELUDE),
# since winnt.h and most of the SDK only parse after windows.h; the header
# column names where the constant is defined.
#
# mingw-w64 writes every winerror.h and winnt.h constant as __MSABI_LONG(n),
# a function-like macro NAME! refuses; the Windows SDK writes them as plain
# literals. Others are casts in both SDKs ((DWORD)-1). A name NAME! cannot
# read on some targets is read from a generated constexpr instead
# (WINDOWS_VALUES, kos::value::<name in lower case>), only on the targets
# that refuse it: on the mingw-w64 ones alone it sits under
# `eval if defined!(__MINGW32__)` with NAME! in the else branch, so the
# Windows SDK side keeps the macro path and the oracle checks both.

WINDOWS_PRELUDE = ["winsock2.h", "ws2tcpip.h", "mswsock.h", "windows.h", "winternl.h", "bcrypt.h"]

# System error codes GetLastError returns that a caller may branch on (the
# Win32 range is 0-15999 and has over two thousand names; these are the ones
# the listed calls document or that map to a portable error kind).
WINDOWS_ERRORS = [
    "ERROR_SUCCESS", "ERROR_INVALID_FUNCTION", "ERROR_FILE_NOT_FOUND", "ERROR_PATH_NOT_FOUND",
    "ERROR_TOO_MANY_OPEN_FILES", "ERROR_ACCESS_DENIED", "ERROR_INVALID_HANDLE", "ERROR_NOT_ENOUGH_MEMORY",
    "ERROR_INVALID_DATA", "ERROR_OUTOFMEMORY", "ERROR_INVALID_DRIVE", "ERROR_CURRENT_DIRECTORY",
    "ERROR_NOT_SAME_DEVICE", "ERROR_NO_MORE_FILES", "ERROR_WRITE_PROTECT", "ERROR_NOT_READY",
    "ERROR_CRC", "ERROR_SEEK", "ERROR_WRITE_FAULT", "ERROR_READ_FAULT", "ERROR_GEN_FAILURE",
    "ERROR_SHARING_VIOLATION", "ERROR_LOCK_VIOLATION", "ERROR_HANDLE_EOF", "ERROR_HANDLE_DISK_FULL",
    "ERROR_NOT_SUPPORTED", "ERROR_BAD_NETPATH", "ERROR_NETWORK_BUSY", "ERROR_DEV_NOT_EXIST",
    "ERROR_BAD_NET_NAME", "ERROR_NETNAME_DELETED", "ERROR_NETWORK_ACCESS_DENIED", "ERROR_FILE_EXISTS",
    "ERROR_CANNOT_MAKE", "ERROR_INVALID_PARAMETER", "ERROR_BROKEN_PIPE", "ERROR_OPEN_FAILED",
    "ERROR_BUFFER_OVERFLOW", "ERROR_DISK_FULL", "ERROR_CALL_NOT_IMPLEMENTED", "ERROR_SEM_TIMEOUT",
    "ERROR_INSUFFICIENT_BUFFER", "ERROR_INVALID_NAME", "ERROR_INVALID_LEVEL", "ERROR_MOD_NOT_FOUND",
    "ERROR_PROC_NOT_FOUND", "ERROR_WAIT_NO_CHILDREN", "ERROR_CHILD_NOT_COMPLETE", "ERROR_DIRECT_ACCESS_HANDLE",
    "ERROR_NEGATIVE_SEEK", "ERROR_SEEK_ON_DEVICE", "ERROR_DIR_NOT_EMPTY", "ERROR_BUSY", "ERROR_BAD_ARGUMENTS",
    "ERROR_BAD_PATHNAME", "ERROR_LOCK_FAILED", "ERROR_ALREADY_EXISTS", "ERROR_FILENAME_EXCED_RANGE",
    "ERROR_BAD_EXE_FORMAT", "ERROR_ENVVAR_NOT_FOUND", "ERROR_FILE_TOO_LARGE", "ERROR_PIPE_BUSY",
    "ERROR_NO_DATA", "ERROR_PIPE_NOT_CONNECTED", "ERROR_MORE_DATA", "ERROR_NO_MORE_ITEMS", "ERROR_DIRECTORY",
    "ERROR_NOT_OWNER", "ERROR_TOO_MANY_POSTS", "ERROR_PARTIAL_COPY", "ERROR_INVALID_ADDRESS",
    "ERROR_ARITHMETIC_OVERFLOW", "ERROR_PIPE_CONNECTED", "ERROR_PIPE_LISTENING", "ERROR_DIRECTORY_NOT_SUPPORTED",
    "ERROR_EA_ACCESS_DENIED", "ERROR_OPERATION_ABORTED", "ERROR_IO_INCOMPLETE", "ERROR_IO_PENDING",
    "ERROR_NOACCESS", "ERROR_STACK_OVERFLOW", "ERROR_INVALID_FLAGS", "ERROR_UNRECOGNIZED_VOLUME",
    "ERROR_FILE_INVALID", "ERROR_NO_UNICODE_TRANSLATION", "ERROR_POSSIBLE_DEADLOCK", "ERROR_NOT_FOUND",
    "ERROR_ABANDONED_WAIT_0", "ERROR_ELEVATION_REQUIRED", "ERROR_BAD_PIPE",
    "ERROR_CONNECTION_REFUSED", "ERROR_CONNECTION_ABORTED", "ERROR_CONNECTION_INVALID",
    "ERROR_NETWORK_UNREACHABLE", "ERROR_HOST_UNREACHABLE", "ERROR_PORT_UNREACHABLE", "ERROR_ADDRESS_ALREADY_ASSOCIATED",
    "ERROR_PRIVILEGE_NOT_HELD", "ERROR_TIMEOUT", "ERROR_CANT_ACCESS_FILE", "ERROR_CANT_RESOLVE_FILENAME",
    "ERROR_NOT_A_REPARSE_POINT", "ERROR_REPARSE_TAG_INVALID", "ERROR_INVALID_REPARSE_DATA",
    "ERROR_SYMLINK_NOT_SUPPORTED", "ERROR_NOT_SAME_OBJECT", "ERROR_CANT_WAIT", "ERROR_DELETE_PENDING",
    "ERROR_INVALID_USER_BUFFER", "ERROR_NOT_ENOUGH_QUOTA", "ERROR_PAGEFILE_QUOTA", "ERROR_COMMITMENT_LIMIT",
    "ERROR_WORKING_SET_QUOTA",
]

WINDOWS_GROUPS = [
    ("system error codes (GetLastError)", "winerror.h", WINDOWS_ERRORS, "u32"),
    ("Winsock error codes (WSAGetLastError)", "winsock2.h", r"WSA(E(?!VENT$)[A-Z]+|SYSNOTREADY|VERNOTSUPPORTED|NOTINITIALISED|SYSCALLFAILURE|SERVICE_NOT_FOUND|TYPE_NOT_FOUND|_IO_PENDING|_IO_INCOMPLETE|_INVALID_HANDLE|_INVALID_PARAMETER|_NOT_ENOUGH_MEMORY|_OPERATION_ABORTED|HOST_NOT_FOUND|TRY_AGAIN|NO_RECOVERY|NO_DATA)", "i32"),
    ("NT status values (RtlNtStatusToDosError, exception codes)", "winnt.h", r"STATUS_(WAIT_0|ABANDONED_WAIT_0|USER_APC|TIMEOUT|PENDING|ACCESS_VIOLATION|IN_PAGE_ERROR|INVALID_HANDLE|INVALID_PARAMETER|NO_MEMORY|ILLEGAL_INSTRUCTION|NONCONTINUABLE_EXCEPTION|INVALID_DISPOSITION|ARRAY_BOUNDS_EXCEEDED|FLOAT_[A-Z_]+|INTEGER_DIVIDE_BY_ZERO|INTEGER_OVERFLOW|PRIVILEGED_INSTRUCTION|STACK_OVERFLOW|DLL_NOT_FOUND|ORDINAL_NOT_FOUND|ENTRYPOINT_NOT_FOUND|CONTROL_C_EXIT|DLL_INIT_FAILED|FATAL_APP_EXIT|STACK_BUFFER_OVERRUN|INVALID_CRUNTIME_PARAMETER|ASSERTION_FAILURE|HEAP_CORRUPTION|GUARD_PAGE_VIOLATION|DATATYPE_MISALIGNMENT|BREAKPOINT|SINGLE_STEP)", "i32"),
    ("access rights (CreateFileW, DuplicateHandle, CreateWaitableTimerExW)", "winnt.h", ["GENERIC_READ", "GENERIC_WRITE", "GENERIC_EXECUTE", "GENERIC_ALL", "DELETE", "READ_CONTROL", "WRITE_DAC", "WRITE_OWNER", "SYNCHRONIZE", "FILE_READ_DATA", "FILE_WRITE_DATA", "FILE_APPEND_DATA", "FILE_READ_EA", "FILE_WRITE_EA", "FILE_EXECUTE", "FILE_LIST_DIRECTORY", "FILE_TRAVERSE", "FILE_READ_ATTRIBUTES", "FILE_WRITE_ATTRIBUTES", "FILE_ALL_ACCESS", "FILE_GENERIC_READ", "FILE_GENERIC_WRITE", "FILE_GENERIC_EXECUTE", "TIMER_ALL_ACCESS", "TIMER_MODIFY_STATE", "PROCESS_ALL_ACCESS", "PROCESS_QUERY_LIMITED_INFORMATION", "PROCESS_TERMINATE"], "u32"),
    ("share modes (CreateFileW)", "winnt.h", r"FILE_SHARE_(READ|WRITE|DELETE)", "u32"),
    ("creation dispositions (CreateFileW)", "fileapi.h", ["CREATE_NEW", "CREATE_ALWAYS", "OPEN_EXISTING", "OPEN_ALWAYS", "TRUNCATE_EXISTING"], "u32"),
    ("file flags (CreateFileW, CreateNamedPipeW)", "winbase.h", r"FILE_FLAG_[A-Z_]+", "u32"),
    ("file attributes", "winnt.h", r"FILE_ATTRIBUTE_[A-Z_]+", "u32"),
    ("GetFileAttributesW failure", "fileapi.h", ["INVALID_FILE_ATTRIBUTES"], "u32"),
    ("SetFilePointerEx move methods", "winbase.h", ["FILE_BEGIN", "FILE_CURRENT", "FILE_END"], "u32"),
    ("MoveFileExW flags", "winbase.h", r"MOVEFILE_[A-Z_]+", "u32"),
    ("CreateSymbolicLinkW flags", "winbase.h", r"SYMBOLIC_LINK_FLAG_[A-Z_]+", "u32"),
    ("GetFinalPathNameByHandleW flags", "fileapi.h", r"(FILE_NAME_(NORMALIZED|OPENED)|VOLUME_NAME_(DOS|GUID|NT|NONE))", "u32"),
    ("FindFirstFileExW flags", "fileapi.h", r"FIND_FIRST_EX_[A-Z_]+", "u32"),
    ("LockFileEx flags", "fileapi.h", r"LOCKFILE_(FAIL_IMMEDIATELY|EXCLUSIVE_LOCK)", "u32"),
    ("FileDispositionInfoEx flags", "winbase.h", r"FILE_DISPOSITION_FLAG_[A-Z_]+", "u32"),
    ("reparse tags (FILE_ATTRIBUTE_TAG_INFO, WIN32_FIND_DATAW)", "winnt.h", ["IO_REPARSE_TAG_SYMLINK", "IO_REPARSE_TAG_MOUNT_POINT", "IO_REPARSE_TAG_AF_UNIX"], "u32"),
    ("GetFileType results", "winbase.h", r"FILE_TYPE_(UNKNOWN|DISK|CHAR|PIPE|REMOTE)", "u32"),
    ("path length", "minwindef.h", ["MAX_PATH"], "u32"),
    ("handle flags (Get/SetHandleInformation)", "winbase.h", r"HANDLE_FLAG_(INHERIT|PROTECT_FROM_CLOSE)", "u32"),
    ("DuplicateHandle options", "winnt.h", r"DUPLICATE_(CLOSE_SOURCE|SAME_ACCESS)", "u32"),
    ("standard handles (GetStdHandle)", "winbase.h", r"STD_(INPUT|OUTPUT|ERROR)_HANDLE", "u32"),
    ("allocation types (VirtualAlloc, VirtualFree)", "winnt.h", r"MEM_(COMMIT|RESERVE|DECOMMIT|RELEASE|FREE|PRIVATE|MAPPED|IMAGE|RESET|RESET_UNDO|TOP_DOWN|WRITE_WATCH|PHYSICAL|LARGE_PAGES|COALESCE_PLACEHOLDERS|PRESERVE_PLACEHOLDER|REPLACE_PLACEHOLDER|RESERVE_PLACEHOLDER)", "u32"),
    ("page protections (VirtualAlloc, VirtualProtect)", "winnt.h", r"PAGE_(NOACCESS|READONLY|READWRITE|WRITECOPY|EXECUTE|EXECUTE_READ|EXECUTE_READWRITE|EXECUTE_WRITECOPY|GUARD|NOCACHE|WRITECOMBINE|TARGETS_INVALID|TARGETS_NO_UPDATE)", "u32"),
    ("waits", "winbase.h", ["INFINITE", "WAIT_OBJECT_0", "WAIT_ABANDONED", "WAIT_ABANDONED_0", "WAIT_TIMEOUT", "WAIT_FAILED", "WAIT_IO_COMPLETION", "MAXIMUM_WAIT_OBJECTS"], "u32"),
    ("pipe modes (CreateNamedPipeW)", "winbase.h", r"PIPE_(ACCESS_INBOUND|ACCESS_OUTBOUND|ACCESS_DUPLEX|TYPE_BYTE|TYPE_MESSAGE|READMODE_BYTE|READMODE_MESSAGE|WAIT|NOWAIT|ACCEPT_REMOTE_CLIENTS|REJECT_REMOTE_CLIENTS|UNLIMITED_INSTANCES)", "u32"),
    ("SetFileCompletionNotificationModes flags", "winbase.h", r"FILE_SKIP_(COMPLETION_PORT_ON_SUCCESS|SET_EVENT_ON_HANDLE)", "u8"),
    ("CreateWaitableTimerExW flags", "synchapi.h", r"CREATE_WAITABLE_TIMER_(MANUAL_RESET|HIGH_RESOLUTION)", "u32"),
    ("process creation flags (CreateProcessW)", "winbase.h", ["CREATE_UNICODE_ENVIRONMENT", "EXTENDED_STARTUPINFO_PRESENT", "CREATE_NO_WINDOW", "CREATE_NEW_CONSOLE", "CREATE_NEW_PROCESS_GROUP", "CREATE_SUSPENDED", "DETACHED_PROCESS", "CREATE_DEFAULT_ERROR_MODE", "CREATE_BREAKAWAY_FROM_JOB", "INHERIT_PARENT_AFFINITY"], "u32"),
    ("STARTUPINFOW flags", "winbase.h", r"STARTF_USE(STDHANDLES|SHOWWINDOW)", "u32"),
    ("STILL_ACTIVE (GetExitCodeProcess)", "winbase.h", ["STILL_ACTIVE"], "u32"),
    ("thread creation flags (CreateThread; CREATE_SUSPENDED above)", "winbase.h", ["STACK_SIZE_PARAM_IS_A_RESERVATION"], "u32"),
    ("processor groups (GetActiveProcessorCount)", "winnt.h", ["ALL_PROCESSOR_GROUPS"], "u16"),
    ("LoadLibraryExW flags", "libloaderapi.h", r"(LOAD_LIBRARY_(AS_DATAFILE|AS_DATAFILE_EXCLUSIVE|AS_IMAGE_RESOURCE|SEARCH_APPLICATION_DIR|SEARCH_DEFAULT_DIRS|SEARCH_DLL_LOAD_DIR|SEARCH_SYSTEM32|SEARCH_USER_DIRS|REQUIRE_SIGNED_TARGET)|LOAD_WITH_ALTERED_SEARCH_PATH|DONT_RESOLVE_DLL_REFERENCES)", "u32"),
    ("console modes (Get/SetConsoleMode)", "consoleapi.h", r"ENABLE_(PROCESSED_INPUT|LINE_INPUT|ECHO_INPUT|WINDOW_INPUT|MOUSE_INPUT|INSERT_MODE|QUICK_EDIT_MODE|EXTENDED_FLAGS|AUTO_POSITION|VIRTUAL_TERMINAL_INPUT|PROCESSED_OUTPUT|WRAP_AT_EOL_OUTPUT|VIRTUAL_TERMINAL_PROCESSING|DISABLE_NEWLINE_AUTO_RETURN|LVB_GRID_WORLDWIDE)", "u32"),
    ("console control events (SetConsoleCtrlHandler)", "wincon.h", r"CTRL_(C|BREAK|CLOSE|LOGOFF|SHUTDOWN)_EVENT", "u32"),
    ("vectored exception handler results", "excpt.h", ["EXCEPTION_CONTINUE_EXECUTION", "EXCEPTION_CONTINUE_SEARCH"], "i32"),
    ("exception record flags", "winnt.h", ["EXCEPTION_NONCONTINUABLE", "EXCEPTION_MAXIMUM_PARAMETERS"], "u32"),
    ("computer name", "winbase.h", ["MAX_COMPUTERNAME_LENGTH"], "u32"),
    ("BCryptGenRandom flags", "bcrypt.h", ["BCRYPT_USE_SYSTEM_PREFERRED_RNG", "BCRYPT_RNG_USE_ENTROPY_IN_BUFFER"], "u32"),
    ("address families", "ws2def.h", r"AF_(UNSPEC|UNIX|INET|INET6|IPX|APPLETALK|NETBIOS|IRDA|BTH)", "i32"),
    ("socket types", "winsock2.h", r"SOCK_(STREAM|DGRAM|RAW|RDM|SEQPACKET)", "i32"),
    ("socket level", "winsock2.h", ["SOL_SOCKET"], "i32"),
    ("socket options", "winsock2.h", r"SO_(DEBUG|ACCEPTCONN|REUSEADDR|KEEPALIVE|DONTROUTE|BROADCAST|USELOOPBACK|LINGER|OOBINLINE|DONTLINGER|EXCLUSIVEADDRUSE|SNDBUF|RCVBUF|SNDLOWAT|RCVLOWAT|SNDTIMEO|RCVTIMEO|ERROR|TYPE|PROTOCOL_INFOW|CONDITIONAL_ACCEPT|UPDATE_ACCEPT_CONTEXT|UPDATE_CONNECT_CONTEXT|CONNECT_TIME|RANDOMIZE_PORT|PORT_SCALABILITY)", "i32"),
    ("TCP options", "ws2ipdef.h", ["TCP_NODELAY", "TCP_KEEPALIVE", "TCP_KEEPCNT", "TCP_KEEPIDLE", "TCP_KEEPINTVL", "TCP_FASTOPEN"], "i32"),
    ("IP options", "ws2ipdef.h", ["IP_TOS", "IP_TTL", "IP_MULTICAST_IF", "IP_MULTICAST_TTL", "IP_MULTICAST_LOOP", "IP_ADD_MEMBERSHIP", "IP_DROP_MEMBERSHIP", "IPV6_V6ONLY", "IPV6_UNICAST_HOPS", "IPV6_MULTICAST_IF", "IPV6_MULTICAST_HOPS", "IPV6_MULTICAST_LOOP", "IPV6_JOIN_GROUP", "IPV6_LEAVE_GROUP", "IPV6_ADD_MEMBERSHIP", "IPV6_DROP_MEMBERSHIP"], "i32"),
    ("message flags", "winsock2.h", r"MSG_(OOB|PEEK|DONTROUTE|WAITALL|PUSH_IMMEDIATE|PARTIAL|INTERRUPT|MAXIOVLEN|TRUNC|CTRUNC|BCAST|MCAST|ERRQUEUE)", "i32"),
    ("shutdown modes", "winsock2.h", r"SD_(RECEIVE|SEND|BOTH)", "i32"),
    ("listen backlog", "winsock2.h", ["SOMAXCONN"], "i32"),
    ("WSASocketW flags", "winsock2.h", r"WSA_FLAG_(OVERLAPPED|MULTIPOINT_C_ROOT|MULTIPOINT_C_LEAF|MULTIPOINT_D_ROOT|MULTIPOINT_D_LEAF|ACCESS_SYSTEM_SECURITY|NO_HANDLE_INHERIT|REGISTERED_IO)", "u32"),
    ("IPv4 addresses (host order)", "ws2def.h", ["INADDR_ANY", "INADDR_LOOPBACK", "INADDR_BROADCAST", "INADDR_NONE"], "u32"),
    ("GetAddrInfoW flags", "ws2def.h", r"AI_(PASSIVE|CANONNAME|NUMERICHOST|NUMERICSERV|ALL|ADDRCONFIG|V4MAPPED|NON_AUTHORITATIVE|SECURE|RETURN_PREFERRED_NAMES|FQDN|FILESERVER|DISABLE_IDN_ENCODING)", "i32"),
]

# Constants the shim defines: casts or pointers no constexpr of the SDK's own
# carries, or values no header in the include order defines.
WINDOWS_SHIM = [
    ("socket sentinels (winsock2.h; SOCKET is pointer-sized)", [
        ("INVALID_SOCKET", "c::SOCKET", "invalid_socket"), ("SOCKET_ERROR", "i32", "socket_error")]),
    ("ioctl requests (ioctlsocket takes a long, WSAIoctl a DWORD)", [
        ("FIONBIO", "i32", "fionbio"), ("FIONREAD", "i32", "fionread"),
        ("SIO_GET_EXTENSION_FUNCTION_POINTER", "u32", "sio_get_extension_function_pointer")]),
    ("extension function GUIDs (mswsock.h), the WSAIoctl input buffer", [
        ("WSAID_ACCEPTEX", "c::GUID", "wsaid_acceptex"), ("WSAID_CONNECTEX", "c::GUID", "wsaid_connectex"),
        ("WSAID_GETACCEPTEXSOCKADDRS", "c::GUID", "wsaid_getacceptexsockaddrs")]),
    ("IP protocols (enumerators of IPPROTO in the Windows SDK, macros in mingw-w64)", [
        ("IPPROTO_IP", "i32", "ipproto_ip"), ("IPPROTO_ICMP", "i32", "ipproto_icmp"),
        ("IPPROTO_IGMP", "i32", "ipproto_igmp"), ("IPPROTO_TCP", "i32", "ipproto_tcp"),
        ("IPPROTO_UDP", "i32", "ipproto_udp"), ("IPPROTO_IPV6", "i32", "ipproto_ipv6"),
        ("IPPROTO_ICMPV6", "i32", "ipproto_icmpv6"), ("IPPROTO_RAW", "i32", "ipproto_raw"),
        ("IPPROTO_NONE", "i32", "ipproto_none")]),
    ("NT status values no user-mode header in the include order defines (ntstatus.h)", [
        ("STATUS_SUCCESS", "i32", "status_success")]),
    ("process attribute keys (UpdateProcThreadAttribute; ProcThreadAttributeValue is a function-like macro)", [
        ("PROC_THREAD_ATTRIBUTE_HANDLE_LIST", "c::DWORD_PTR", "proc_thread_attribute_handle_list")]),
]

WINDOWS_VALUES_HEADER = """/* --- The Kairo Project ------------ Lib/os/include/kos/windows_values.hh --- *
 *
 *   Generated by Scripts/os_consts.py: the Windows constants NAME! cannot
 *   read on some target (mingw-w64's __MSABI_LONG(n), casts such as
 *   ((DWORD)-1)), each as a constexpr of the C type os::windows exports
 *   it as, named in lower case. consts.k reads these only on the targets that
 *   refuse the macro.
 *
 *   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
 *   Copyright (c) 2026 Dhruvan Kartik
 *
 * ------------------------------------------------------------------------ */

#pragma once

namespace kos::value {
"""

# NTSTATUS is a LONG, and the SDKs spell the error statuses as unsigned
# values (0xC0000005L, or a DWORD cast): they are stored with the C
# conversion's wrap, as SA_RESETHAND is on Linux.
WINDOWS_OVERRIDE_PATTERN = (r"STATUS_[A-Z0-9_]+", "({0}! as u32) as i32")

WINDOWS_FALLBACK = {
    "header": "include/kos/windows_values.hh",
    "ns": "value",
    # (guard macro, the targets it is defined on)
    "subsets": [("__MINGW32__", lambda t: t.endswith("-windows-gnu"))],
}

# --- end windows -----------------------------------------------------------

OSES = {
    "linux": {
        "guard": "__linux__",
        "shim": "../include/kos/linux.hh",
        "groups": LINUX_GROUPS,
        "shim_consts": LINUX_SHIM,
        "override": LINUX_OVERRIDE,
        "optional": LINUX_OPTIONAL,
        "dump_flags": ["-D_GNU_SOURCE"],
    },
    "windows": {
        "guard": "_WIN32",
        "shim": "../include/kos/windows.hh",
        "groups": WINDOWS_GROUPS,
        "shim_consts": WINDOWS_SHIM,
        "dump_flags": ["-DWIN32_LEAN_AND_MEAN", "-DNOMINMAX"],
        "dump_prelude": WINDOWS_PRELUDE,
        "override_pattern": WINDOWS_OVERRIDE_PATTERN,
        "fallback": WINDOWS_FALLBACK,
    },
}

# --- posix, darwin, freebsd, netbsd ----------------------------------------
# os::posix takes a name only when every Darwin, FreeBSD and NetBSD target
# defines it (its value may differ per OS: each target reads its own
# headers). Each OS module runs the same groups over its own targets plus its
# extra ones, and drops what posix already exports ("base"), so it holds the
# deltas only. kevent's filter and flags fields differ in type between the
# OSes (int16/uint16 on Darwin and FreeBSD, uint32 on NetBSD), so EV_* and
# EVFILT_* are per OS; NOTE_* is a u32 fflags everywhere.
POSIX_GROUPS = [
    ("errno values", "errno.h", r"E[A-Z0-9]+", "i32"),
    ("open flags", "fcntl.h", r"O_[A-Z0-9_]+", "i32"),
    ("*at flags and AT_FDCWD", "fcntl.h", r"AT_(FDCWD|SYMLINK_NOFOLLOW|SYMLINK_FOLLOW|REMOVEDIR|EACCESS|RESOLVE_BENEATH|EMPTY_PATH|REALDEV|FDONLY|SYMLINK_NOFOLLOW_ANY)", "i32"),
    ("fcntl commands and lock types", "fcntl.h", r"F_[A-Z0-9_]+", "i32"),
    ("descriptor flags", "fcntl.h", ["FD_CLOEXEC"], "i32"),
    ("file mode bits", "sys/stat.h", r"S_I(FMT|FSOCK|FLNK|FREG|FBLK|FDIR|FCHR|FIFO|FWHT|SUID|SGID|SVTX|RWXU|RUSR|WUSR|XUSR|RWXG|RGRP|WGRP|XGRP|RWXO|ROTH|WOTH|XOTH)", "ModeT"),
    ("lseek whence", "unistd.h", r"SEEK_(SET|CUR|END|DATA|HOLE)", "i32"),
    ("access modes", "unistd.h", ["F_OK", "R_OK", "W_OK", "X_OK"], "i32"),
    ("standard descriptors", "unistd.h", ["STDIN_FILENO", "STDOUT_FILENO", "STDERR_FILENO"], "i32"),
    ("memory protection", "sys/mman.h", r"PROT_[A-Z_]+", "i32"),
    ("mmap flags", "sys/mman.h", r"MAP_[A-Z0-9_]+", "i32"),
    ("madvise advice", "sys/mman.h", r"MADV_[A-Z_]+", "i32"),
    ("msync and mlock flags", "sys/mman.h", r"(MS_(ASYNC|SYNC|INVALIDATE)|MCL_[A-Z]+)", "i32"),
    ("clocks", "time.h", r"CLOCK_[A-Z_]+", "ClockId"),
    ("timer flags", "time.h", ["TIMER_ABSTIME"], "i32"),
    ("poll events", "poll.h", r"POLL[A-Z]+", "i16"),
    ("kevent filter flags", "sys/event.h", r"NOTE_[A-Z0-9_]+", "u32"),
    ("address families", "sys/socket.h", r"AF_[A-Z0-9_]+", "i32"),
    ("socket types and flags", "sys/socket.h", r"SOCK_[A-Z]+", "i32"),
    ("socket levels", "sys/socket.h", r"SOL_[A-Z]+", "i32"),
    ("socket options", "sys/socket.h", r"SO_[A-Z0-9_]+", "i32"),
    ("message flags", "sys/socket.h", r"MSG_[A-Z_]+", "i32"),
    ("shutdown modes", "sys/socket.h", r"SHUT_(RD|WR|RDWR)", "i32"),
    ("control messages", "sys/socket.h", r"SCM_[A-Z_]+", "i32"),
    ("listen backlog", "sys/socket.h", ["SOMAXCONN"], "i32"),
    ("IP protocols", "netinet/in.h", r"IPPROTO_[A-Z0-9]+", "i32"),
    ("IP options", "netinet/in.h", ["IP_TOS", "IP_TTL", "IP_MULTICAST_IF", "IP_MULTICAST_TTL", "IP_MULTICAST_LOOP", "IP_ADD_MEMBERSHIP", "IP_DROP_MEMBERSHIP", "IPV6_V6ONLY", "IPV6_UNICAST_HOPS", "IPV6_MULTICAST_IF", "IPV6_MULTICAST_HOPS", "IPV6_MULTICAST_LOOP", "IPV6_JOIN_GROUP", "IPV6_LEAVE_GROUP"], "i32"),
    ("TCP options", "netinet/tcp.h", ["TCP_NODELAY", "TCP_MAXSEG", "TCP_NOPUSH", "TCP_NOOPT", "TCP_KEEPALIVE", "TCP_KEEPIDLE", "TCP_KEEPINTVL", "TCP_KEEPCNT", "TCP_INFO", "TCP_CONGESTION", "TCP_FASTOPEN", "TCP_NOTSENT_LOWAT"], "i32"),
    ("getaddrinfo flags and errors", "netdb.h", r"(AI_[A-Z]+|EAI_[A-Z]+|NI_[A-Z]+)", "i32"),
    ("signals", "signal.h", r"SIG(HUP|INT|QUIT|ILL|TRAP|ABRT|IOT|EMT|BUS|FPE|KILL|USR1|SEGV|USR2|PIPE|ALRM|TERM|CHLD|CONT|STOP|TSTP|TTIN|TTOU|URG|XCPU|XFSZ|VTALRM|PROF|WINCH|IO|INFO|SYS|THR|LIBRT|PWR)", "i32"),
    ("signal mask operations", "signal.h", ["SIG_BLOCK", "SIG_UNBLOCK", "SIG_SETMASK"], "i32"),
    ("sigaction flags", "signal.h", r"SA_(NOCLDSTOP|NOCLDWAIT|SIGINFO|ONSTACK|RESTART|NODEFER|RESETHAND)", "i32"),
    ("signal stack flags", "signal.h", ["SS_ONSTACK", "SS_DISABLE"], "i32"),
    ("signal stack sizes", "signal.h", ["MINSIGSTKSZ", "SIGSTKSZ"], "usize"),
    ("wait options", "sys/wait.h", r"W(NOHANG|UNTRACED|CONTINUED|EXITED|STOPPED|NOWAIT|TRAPPED)", "i32"),
    ("directory entry types", "dirent.h", r"DT_(UNKNOWN|FIFO|CHR|DIR|BLK|REG|LNK|SOCK|WHT)", "u8"),
    ("flock operations", "sys/file.h", r"LOCK_(SH|EX|NB|UN)", "i32"),
    ("dlopen flags", "dlfcn.h", r"RTLD_(LAZY|NOW|GLOBAL|LOCAL|NODELETE|NOLOAD|FIRST|TRACE)", "i32"),
    ("sysconf names", "unistd.h", r"_SC_(ARG_MAX|CHILD_MAX|CLK_TCK|NGROUPS_MAX|OPEN_MAX|PAGESIZE|PAGE_SIZE|NPROCESSORS_CONF|NPROCESSORS_ONLN|PHYS_PAGES|AVPHYS_PAGES|IOV_MAX|HOST_NAME_MAX|LOGIN_NAME_MAX|LINE_MAX|GETPW_R_SIZE_MAX|GETGR_R_SIZE_MAX|THREAD_STACK_MIN|THREAD_KEYS_MAX|SIGQUEUE_MAX|TTY_NAME_MAX|SYMLOOP_MAX)", "i32"),
    ("resource limits", "sys/resource.h", r"RLIMIT_(CPU|FSIZE|DATA|STACK|CORE|RSS|NOFILE|AS|NPROC|MEMLOCK|SBSIZE|VMEM|NTHR|SWAP|KQUEUES|NPTS|UMTXP|PIPEBUF)", "i32"),
    ("spawn attribute flags", "spawn.h", r"POSIX_SPAWN_[A-Z_]+", "i16"),
    ("sysctl names", "sys/sysctl.h", ["CTL_KERN", "CTL_HW", "CTL_VM", "CTL_NET", "KERN_OSTYPE", "KERN_OSRELEASE", "KERN_HOSTNAME", "KERN_ARGMAX", "KERN_PROC", "KERN_PROC_PID", "KERN_PROC_PATHNAME", "KERN_PROC_ARGS", "KERN_PROC_ARGV", "KERN_PROC_ENV", "HW_MACHINE", "HW_NCPU", "HW_NCPUONLINE", "HW_PAGESIZE", "HW_PHYSMEM", "HW_MEMSIZE"], "i32"),
    ("terminal input flags", "termios.h", ["IGNBRK", "BRKINT", "IGNPAR", "PARMRK", "INPCK", "ISTRIP", "INLCR", "IGNCR", "ICRNL", "IXON", "IXANY", "IXOFF", "IMAXBEL", "IUTF8"], "TcFlag"),
    ("terminal output flags", "termios.h", ["OPOST", "ONLCR"], "TcFlag"),
    ("terminal control flags", "termios.h", ["CSIZE", "CS5", "CS6", "CS7", "CS8", "CSTOPB", "CREAD", "PARENB", "PARODD", "HUPCL", "CLOCAL"], "TcFlag"),
    ("terminal local flags", "termios.h", ["ISIG", "ICANON", "ECHO", "ECHOE", "ECHOK", "ECHONL", "NOFLSH", "TOSTOP", "IEXTEN"], "TcFlag"),
    ("terminal control characters (c_cc indices)", "termios.h", ["VINTR", "VQUIT", "VERASE", "VKILL", "VEOF", "VTIME", "VMIN", "VSTART", "VSTOP", "VSUSP", "VEOL"], "usize"),
    ("tcsetattr actions", "termios.h", ["TCSANOW", "TCSADRAIN", "TCSAFLUSH"], "i32"),
]

POSIX_SHIM = [
    ("IPv4 addresses, host order (NetBSD wraps them in the function-like __IPADDR())", [
        ("INADDR_ANY", "u32", "inaddr_any"), ("INADDR_LOOPBACK", "u32", "inaddr_loopback"),
        ("INADDR_BROADCAST", "u32", "inaddr_broadcast"), ("INADDR_NONE", "u32", "inaddr_none")]),
    ("ioctl requests (ioctl's unsigned long request)", [
        ("TIOCGETA", "u64", "tiocgeta"), ("TIOCSETA", "u64", "tiocseta"), ("TIOCSETAW", "u64", "tiocsetaw"),
        ("TIOCGWINSZ", "u64", "tiocgwinsz"), ("FIONBIO", "u64", "fionbio"), ("FIONREAD", "u64", "fionread"),
        ("FIOCLEX", "u64", "fioclex")]),
]


def kqueue_groups(filter_ty, flags_ty):
    return [("kevent filters", "sys/event.h", r"EVFILT_[A-Z_]+", filter_ty),
            ("kevent flags", "sys/event.h", r"EV_[A-Z_]+", flags_ty)]


DARWIN_GROUPS = POSIX_GROUPS + kqueue_groups("i16", "u16")
DARWIN_SHIM = [
    ("ulock operations and flags (xnu bsd/sys/ulock.h)", [
        ("UL_COMPARE_AND_WAIT", "u32", "ul_compare_and_wait"),
        ("UL_COMPARE_AND_WAIT_SHARED", "u32", "ul_compare_and_wait_shared"),
        ("UL_COMPARE_AND_WAIT64", "u32", "ul_compare_and_wait64"),
        ("UL_COMPARE_AND_WAIT64_SHARED", "u32", "ul_compare_and_wait64_shared"),
        ("ULF_WAKE_ALL", "u32", "ulf_wake_all"), ("ULF_WAKE_THREAD", "u32", "ulf_wake_thread"),
        ("ULF_NO_ERRNO", "u32", "ulf_no_errno")]),
]

FREEBSD_GROUPS = POSIX_GROUPS + kqueue_groups("i16", "u16") + [
    # UMTX_OP__I386 and UMTX_OP__32BIT are compat32 bits; a double underscore
    # warns (SC005W) in every importer.
    ("_umtx_op operations", "sys/umtx.h", r"UMTX_OP_(?!_)[A-Z0-9_]+", "i32"),
    ("cpuset levels and ids", "sys/cpuset.h", r"CPU_(LEVEL|WHICH)_[A-Z_]+", "i32"),
    ("process descriptor flags", "sys/procdesc.h", r"PD_(DAEMON|CLOEXEC)", "i32"),
    ("getrandom flags", "sys/random.h", r"GRND_[A-Z]+", "u32"),
    ("close_range flags", "unistd.h", r"CLOSE_RANGE_[A-Z]+", "i32"),
    ("copy_file_range flags", "unistd.h", ["COPY_FILE_RANGE_CLONE"], "u32"),
]

NETBSD_GROUPS = POSIX_GROUPS + kqueue_groups("u32", "u32") + [
    ("getrandom flags", "sys/random.h", r"GRND_[A-Z]+", "u32"),
    ("futex operations", "sys/futex.h", r"FUTEX_(WAIT|WAKE|REQUEUE|CMP_REQUEUE|WAKE_OP|WAIT_BITSET|WAKE_BITSET|LOCK_PI|UNLOCK_PI|TRYLOCK_PI)", "i32"),
]
NETBSD_SHIM = [
    ("futex flags (sys/futex.h; __BIT() is a function-like macro)", [
        ("FUTEX_PRIVATE_FLAG", "i32", "futex_private_flag"), ("FUTEX_CLOCK_REALTIME", "i32", "futex_clock_realtime"),
        ("FUTEX_BITSET_MATCH_ANY", "i32", "futex_bitset_match_any")]),
]

# Kairo aliases a constant may be typed as: (C type for the oracle, the
# expression, %s the macro). Darwin's clockid_t is an enum on u32, which
# only a u32 converts to; on the BSDs it is int.
POSIX_ALIASES = {
    "ClockId": ("clockid_t", "(%s! as u32) as ClockId"),
    "ModeT": ("mode_t", "%s!"),
    "TcFlag": ("tcflag_t", "%s!"),
}
# A glob, never a name list: a plain import is resolved even where its eval if
# is not taken, and these names exist only where posix is compiled in.
POSIX_PREAMBLE = ["import os::posix::*"]
# posix names its own types file by path: through os::posix it would be a cycle with module.k.
POSIX_SELF_PREAMBLE = ["import self::types::*"]

POSIX_OSES = {
    "posix": {
        "guard": "__APPLE__",
        "cond": "defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__)",
        "shim": "../include/kos/posix.hh",
        "groups": POSIX_GROUPS, "shim_consts": POSIX_SHIM, "dump_flags": [],
        "aliases": POSIX_ALIASES, "preamble": POSIX_SELF_PREAMBLE,
    },
    "darwin": {
        "guard": "__APPLE__", "shim": "../include/kos/darwin.hh", "base": "posix",
        "groups": DARWIN_GROUPS, "shim_consts": DARWIN_SHIM, "dump_flags": [],
        "aliases": POSIX_ALIASES, "preamble": POSIX_PREAMBLE,
    },
    "freebsd": {
        "guard": "__FreeBSD__", "shim": "../include/kos/freebsd.hh", "base": "posix",
        "groups": FREEBSD_GROUPS, "shim_consts": [], "dump_flags": [],
        "aliases": POSIX_ALIASES, "preamble": POSIX_PREAMBLE,
    },
    "netbsd": {
        "guard": "__NetBSD__", "shim": "../include/kos/netbsd.hh", "base": "posix",
        "groups": NETBSD_GROUPS, "shim_consts": NETBSD_SHIM, "dump_flags": [],
        "aliases": POSIX_ALIASES, "preamble": POSIX_PREAMBLE,
    },
}
OSES.update(POSIX_OSES)
# --- end posix, darwin, freebsd, netbsd ------------------------------------


HEADER = """/// --- The Kairo Project ---------------------- Lib/os/{os}/consts.k --- ///
///
///   The C constants os::{os} re-exports, each typed as the C parameter
///   it is passed to. Generated by Scripts/os_consts.py from the libc
///   headers of every {os} target the script was run on; a name that is
///   missing on one of them, or that NAME! cannot read, is left out here and
///   listed in the script's report.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///
"""


def dump_macros(kcc, target, header, flags, prelude=()):
    with tempfile.NamedTemporaryFile("w", suffix=".hh", delete=False) as f:
        for h in list(prelude) + [header]:
            f.write("#include <%s>\n" % h)
        path = f.name
    try:
        r = subprocess.run([kcc, "--target=" + target, "-x", "c++", "-dM", "-E", path] + flags,
                           capture_output=True, text=True, timeout=120)
    finally:
        os.unlink(path)
    if r.returncode != 0:
        raise SystemExit("kcc -dM failed for %s %s:\n%s" % (target, header, r.stderr[-2000:]))
    names = set()
    for line in r.stdout.splitlines():
        m = re.match(r"#define (\w+)(\(| |$)", line)
        if m and m.group(2) != "(":
            names.add(m.group(1))
    return names


def harvest(kcc, targets, groups, flags, skip, prelude=()):
    """[(title, type, [names])], {name: [targets missing it]}"""
    cache = {}
    out = []
    missing = {}
    for title, header, pat, ty in groups:
        per = []
        for t in targets:
            key = (t, header)
            if key not in cache:
                cache[key] = dump_macros(kcc, t, header, flags, prelude)
            per.append(cache[key])
        if isinstance(pat, list):
            cand = list(pat)
        else:
            rx = re.compile("^(%s)$" % pat)
            cand = sorted(set().union(*per))
            cand = [n for n in cand if rx.match(n)]
        cand = [n for n in cand if n not in skip and kairo_name(n) not in skip]
        keep = []
        for n in cand:
            lack = [t for t, s in zip(targets, per) if n not in s]
            if lack:
                missing[n] = lack
            else:
                keep.append(n)
        out.append((title, ty, keep))
    return out, missing


def kairo_name(c_name):
    """A C name with a leading underscore and capital (_SC_PAGESIZE) is
    reserved in C++, and Kairo warns on declaring one (SC005W) in every
    importer: such constants are exported without the underscore."""
    return c_name.lstrip("_")


CXX_KEYWORDS = {"delete", "new", "and", "or", "not", "xor", "bitand", "bitor", "compl", "default", "register"}


def value_name(c_name):
    n = c_name.lower()
    return n + "_" if n in CXX_KEYWORDS else n


def render(osname, cfg, groups, shim, fallback=None):
    """fallback: {name: guard}, the names read from the generated constexprs;
    guard None means on every target, else only where the guard macro is
    defined, with NAME! in the else branch."""
    fallback = fallback or {}
    ns = cfg.get("fallback", {}).get("ns")
    lines = [HEADER.format(os=osname)]
    lines.append("eval if %s {" % cfg.get("cond", "defined!(%s)" % cfg["guard"]))
    lines.append('    ffi "c++" import "%s" as c' % cfg["shim"])
    for line in cfg.get("preamble", []):
        lines.append("    " + line)
    aliases = cfg.get("aliases", {})

    def macro_line(n, ty, indent):
        expr = cfg.get("override", {}).get(n) or (aliases[ty][1] % n if ty in aliases else n + "!")
        pat = cfg.get("override_pattern")
        if pat and re.match("^(%s)$" % pat[0], n):
            expr = pat[1].format(n)
        return "%spub eval %s: %s = %s" % (indent, kairo_name(n), ty, expr)

    def value_line(n, ty, indent):
        return "%spub eval %s: %s = c::kos::%s::%s" % (indent, kairo_name(n), ty, ns, value_name(n))

    for title, ty, names in groups:
        if not names:
            continue
        lines.append("")
        lines.append("    // %s" % title)
        guarded = {}
        for n in names:
            if n not in fallback:
                lines.append(macro_line(n, ty, "    "))
            elif fallback[n] is None:
                lines.append(value_line(n, ty, "    "))
            else:
                guarded.setdefault(fallback[n], []).append(n)
        for guard, gnames in guarded.items():
            lines.append("    eval if defined!(%s) {" % guard)
            lines += [value_line(n, ty, "        ") for n in gnames]
            lines.append("    } else {")
            lines += [macro_line(n, ty, "        ") for n in gnames]
            lines.append("    }")
    for title, rows in shim:
        lines.append("")
        lines.append("    // %s" % title)
        for name, ty, kos in rows:
            lines.append("    pub eval %s: %s = c::kos::%s" % (name, ty, kos))
    if cfg.get("optional"):
        lines.append("")
        lines.append("    // arch-specific: only where the target defines them")
        for n, ty in cfg["optional"]:
            lines.append("    eval if defined!(%s) {" % n)
            lines.append("        pub eval %s: %s = %s!" % (n, ty, n))
            lines.append("    }")
    lines.append("}")
    return "\n".join(lines) + "\n"


def render_values(cfg, groups, fallback):
    """The generated header behind `fallback`: one constexpr per name, of the
    C type its Kairo constant has."""
    types = {n: ty for _, ty, names in groups for n in names}
    lines = [WINDOWS_VALUES_HEADER.rstrip("\n").replace("kos::value", "kos::" + cfg["fallback"]["ns"])]
    for n in sorted(fallback):
        ct = C_TYPES[types[n]]
        lines.append("constexpr %s %s = static_cast<%s>(%s);" % (ct, value_name(n), ct, n))
    lines.append("")
    lines.append("} // namespace kos::%s" % cfg["fallback"]["ns"])
    return "\n".join(lines) + "\n"


def probe(kairo, std_dir, targets, path):
    """{name: {target: message}} for every pub eval line that errors."""
    bad = {}
    text = open(path).read().splitlines()
    for t in targets:
        # every failing name must be reported in one pass: past the default
        # error cap the compiler stops and later lines read as cascades
        r = subprocess.run([kairo, path, "--target", t, "--type-check-only", "--error-format=basic",
                            "--cmax-errors=0", "--std-dir=" + std_dir], capture_output=True, text=True, timeout=600)
        for line in r.stdout.splitlines() + r.stderr.splitlines():
            m = re.match(r"(.+?):(\d+):\d+: error \[(\w+)\]: (.*)", line)
            if not m or os.path.abspath(m.group(1)) != os.path.abspath(path):
                continue
            src = text[int(m.group(2)) - 1]
            n = re.match(r"\s*pub eval \w+: \w+ = (\w+)!", src) or re.match(r"\s*pub eval (\w+):", src)
            if n:
                bad.setdefault(n.group(1), {})[t] = "%s %s" % (m.group(3), m.group(4))
    return bad


# The C type each Kairo constant type converts a macro to.
C_TYPES = {"i8": "signed char", "u8": "unsigned char", "i16": "short", "u16": "unsigned short",
           "i32": "int", "u32": "unsigned int", "i64": "long long", "u64": "unsigned long long",
           "isize": "long", "usize": "unsigned long"}


def oracle(consts, out):
    osname = os.path.basename(os.path.dirname(os.path.abspath(consts)))
    ns = "kairo::os::%s::consts" % osname
    rows = []  # (kairo name, kairo type, C name, guard or None)
    guard = None
    for line in open(consts):
        g = re.match(r"\s*eval if defined!\((\w+)\) \{", line)
        if g and g.group(1) != OSES[osname]["guard"]:
            guard = g.group(1)
            continue
        if guard and re.match(r"\s*\}", line):
            guard = None
            continue
        m = re.match(r"\s*pub eval (\w+)\s*:\s*(\w+)\s*=\s*(.+?)\s*$", line)
        if not m:
            continue
        name, ty, expr = m.groups()
        c = re.search(r"(\w+)!", expr)
        if c:
            rows.append((name, ty, c.group(1), guard))
    lines = ["// generated by Scripts/os_consts.py oracle from %s" % os.path.basename(consts),
             '#include "kos/%s.hh"' % osname, ""]
    for name, ty, cname, guard in rows:
        if guard:
            lines.append("#if defined(%s)" % guard)
        cty = C_TYPES.get(ty) or OSES[osname]["aliases"][ty][0]
        lines.append("constexpr long long kos_oracle_%s = (long long)(%s)(%s);" % (name, cty, cname))
        if guard:
            lines.append("#define KOS_ORACLE_HAS_%s 1" % name)
            lines.append("#endif")
    lines.append("")
    for cname in sorted({r[2] for r in rows}):
        lines.append("#undef %s" % cname)
    lines += ["", '#include "kairo/os/%s/consts.hh"' % osname, ""]
    for name, ty, cname, guard in rows:
        if guard:
            lines.append("#if defined(KOS_ORACLE_HAS_%s)" % name)
        lines.append('static_assert((long long)%s::%s == kos_oracle_%s, "%s");' % (ns, name, name, name))
        if guard:
            lines.append("#endif")
    with open(out, "w") as f:
        f.write("\n".join(lines) + "\n")
    print("%s: %d constants" % (out, len(rows)))


def main():
    if len(sys.argv) > 1 and sys.argv[1] == "oracle":
        op = argparse.ArgumentParser(prog="os_consts.py oracle")
        op.add_argument("consts")
        op.add_argument("-o", required=True)
        o = op.parse_args(sys.argv[2:])
        return oracle(o.consts, o.o)
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("os", choices=sorted(OSES))
    ap.add_argument("--kairo", required=True)
    ap.add_argument("--kcc")
    ap.add_argument("--targets", nargs="+", required=True)
    ap.add_argument("--std-dir", default=os.path.join(ROOT, "Lib", "std"))
    ap.add_argument("--report", required=True)
    a = ap.parse_args()
    kcc = a.kcc or os.path.join(os.path.dirname(a.kairo), "kcc")
    cfg = OSES[a.os]
    if a.os == "linux":
        with open(os.path.join(a.std_dir, "os", "linux", "nr.k"), "w") as f:
            f.write(render_nr())
    skip = {n for n, _ in cfg.get("optional", [])}
    # a shim constant is the one definition of its name: never harvest it too
    skip |= {row[0] for _, rows in cfg["shim_consts"] for row in rows}
    if cfg.get("base"):
        base = os.path.join(a.std_dir, "os", cfg["base"], "consts.k")
        skip |= set(re.findall(r"pub eval (\w+)\s*:", open(base).read()))
    groups, missing = harvest(kcc, a.targets, cfg["groups"], cfg["dump_flags"], skip, cfg.get("dump_prelude", ()))
    out = os.path.join(a.std_dir, "os", a.os, "consts.k")
    fb = cfg.get("fallback")
    values = os.path.join(a.std_dir, "os", fb["header"]) if fb else None
    fallback = {}
    failed = {}
    while True:
        if fb:
            with open(values, "w") as f:
                f.write(render_values(cfg, groups, fallback))
        with open(out, "w") as f:
            f.write(render(a.os, cfg, groups, cfg["shim_consts"], fallback))
        bad = probe(a.kairo, a.std_dir, a.targets, out)
        if not bad:
            break
        unknown = [n for n in bad if not any(n in g[2] for g in groups)]
        if unknown:
            raise SystemExit("shim constants fail: %s" % json.dumps({n: bad[n] for n in unknown}, indent=1))
        drop = set()
        for n, per in bad.items():
            where = set(per)
            guard = "?"
            if fb and n not in fallback:
                if where == set(a.targets):
                    guard = None
                for g, pred in fb["subsets"]:
                    if where == {t for t in a.targets if pred(t)}:
                        guard = g
            if guard != "?":
                fallback[n] = guard
            else:
                fallback.pop(n, None)
                failed[n] = per
                drop.add(n)
        groups = [(t, ty, [n for n in ns if n not in drop]) for t, ty, ns in groups]
    kfmt = os.path.join(os.path.dirname(a.kairo), "kfmt")
    if os.path.exists(kfmt):
        written = [out] + ([os.path.join(a.std_dir, "os", "linux", "nr.k")] if a.os == "linux" else [])
        subprocess.run([kfmt, "--write"] + written, check=True, capture_output=True)
    count = sum(len(g[2]) for g in groups) + sum(len(r) for _, r in cfg["shim_consts"])
    json.dump({"os": a.os, "targets": a.targets, "exported": count,
               "missing_on_some_target": missing, "name_macro_failed": failed,
               "read_from_generated_constexpr": {n: g or "every target" for n, g in fallback.items()}},
              open(a.report, "w"), indent=1, sort_keys=True)
    print("%s: %d constants, %d missing on some target, %d NAME! failures -> %s"
          % (out, count, len(missing), len(failed), a.report))


if __name__ == "__main__":
    sys.exit(main())
