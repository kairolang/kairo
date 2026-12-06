// Process, tty/info and signal calls through os::linux on the
// host: each check returns its own exit code, and each group has an error
// path (ECHILD, ENOENT, ENOTTY, EINVAL).

import os::*
import std::ctypes::c_char

fn eq(a: isize, e: i32) -> bool { return a == -(e as isize) }

fn process() unsafe -> i32 {
    var pid = linux::getpid()
    if pid <= 0 || linux::gettid() <= 0 || linux::getppid() <= 0 { return 10 }
    if linux::kill(pid as i32, 0) != 0 { return 11 }
    if linux::tgkill(pid as i32, linux::gettid() as i32, 0) != 0 { return 12 }
    var lim: linux::KernelRlimit64
    if linux::prlimit64(0, linux::RLIMIT_NOFILE, &null, &lim as unsafe *linux::KernelRlimit64) != 0 || lim.rlim_cur == 0 { return 13 }
    if linux::sched_yield() != 0 { return 14 }
    var set: linux::CpuSet
    var got = linux::sched_getaffinity(0, sizeof linux::CpuSet, &set as unsafe *linux::CpuSet)
    if got <= 0 || linux::cpu_count(&set as unsafe *const linux::CpuSet) < 1 { return 15 }
    if linux::sched_setaffinity(0, sizeof linux::CpuSet, &set as unsafe *const linux::CpuSet) != 0 { return 16 }
    var pfd = linux::pidfd_open(pid as i32, 0)
    if pfd >= 0 {
        if linux::pidfd_send_signal(pfd as i32, 0, &null, 0) != 0 { return 17 }
        linux::close(pfd as i32)
    } else if !eq(pfd, linux::ENOSYS) {
        return 18
    }
    var status: i32 = 0
    if !eq(linux::wait4(-1, &status as unsafe *i32, linux::WNOHANG, &null), linux::ECHILD) { return 19 }
    var info: linux::SigInfo
    if !eq(linux::waitid(linux::P_ALL, 0, &info as unsafe *linux::SigInfo, linux::WEXITED | linux::WNOHANG, &null), linux::ECHILD) { return 20 }
    var argv: [unsafe *const c_char; 2]
    argv[0] = "/nonexistent/kos".c_str()
    argv[1] = &null
    if !eq(linux::execve(argv[0], &argv[0] as unsafe *const unsafe *const c_char, &argv[1] as unsafe *const unsafe *const c_char), linux::ENOENT) { return 21 }
    if !linux::wifexited(0) || linux::wexitstatus(3 << 8) != 3 { return 22 }
    return 0
}

fn info() unsafe -> i32 {
    var u: linux::Utsname
    if linux::uname(&u as unsafe *linux::Utsname) != 0 { return 30 }
    if u.sysname[0] != 76 { return 31 }   // "Linux"
    var si: linux::Sysinfo
    if linux::sysinfo(&si as unsafe *linux::Sysinfo) != 0 || si.totalram == 0 { return 32 }
    var null_fd = linux::openat(linux::AT_FDCWD, "/dev/null".c_str(), linux::O_RDWR | linux::O_CLOEXEC, 0) as i32
    var t: linux::KernelTermios
    if !eq(linux::tcgets(null_fd, &t as unsafe *linux::KernelTermios), linux::ENOTTY) { return 33 }
    var ws: linux::Winsize
    if !eq(linux::tiocgwinsz(null_fd, &ws as unsafe *linux::Winsize), linux::ENOTTY) { return 34 }
    linux::close(null_fd)
    return 0
}

fn signals() unsafe -> i32 {
    var block: linux::KernelSigset
    block.sig[0] = 1 << (linux::SIGUSR1 - 1) as u64
    var old: linux::KernelSigset
    if linux::rt_sigprocmask(linux::SIG_BLOCK, &block as unsafe *const linux::KernelSigset, &old as unsafe *linux::KernelSigset) != 0 { return 40 }
    var now: linux::KernelSigset
    if linux::rt_sigprocmask(linux::SIG_BLOCK, &null, &now as unsafe *linux::KernelSigset) != 0 { return 41 }
    if (now.sig[0] & block.sig[0]) == 0 { return 42 }
    if linux::rt_sigprocmask(linux::SIG_SETMASK, &old as unsafe *const linux::KernelSigset, &null) != 0 { return 43 }
    if !eq(linux::rt_sigprocmask(99, &block as unsafe *const linux::KernelSigset, &null), linux::EINVAL) { return 44 }
    var ss: linux::StackT
    if linux::sigaltstack(&null, &ss as unsafe *linux::StackT) != 0 { return 45 }
    return 0
}

fn main() -> i32 {
    var r = process()
    if r != 0 { return r }
    r = info()
    if r != 0 { return r }
    return signals()
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: host-linux, host-x86_64
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe < /dev/null
