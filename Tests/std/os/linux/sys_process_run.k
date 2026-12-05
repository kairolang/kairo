// Process, tty/info and signal calls through std::os::linux::sys on the
// host: each check returns its own exit code, and each group has an error
// path (ECHILD, ENOENT, ENOTTY, EINVAL).

import std::os::linux::sys as k
import std::ctypes::c_char

fn eq(a: isize, e: i32) -> bool { return a == -(e as isize) }

fn process() unsafe -> i32 {
    var pid = k::getpid()
    if pid <= 0 || k::gettid() <= 0 || k::getppid() <= 0 { return 10 }
    if k::kill(pid as i32, 0) != 0 { return 11 }
    if k::tgkill(pid as i32, k::gettid() as i32, 0) != 0 { return 12 }
    var lim: k::KernelRlimit64
    if k::prlimit64(0, k::RLIMIT_NOFILE, &null, &lim as unsafe *k::KernelRlimit64) != 0 || lim.rlim_cur == 0 { return 13 }
    if k::sched_yield() != 0 { return 14 }
    var set: k::CpuSet
    var got = k::sched_getaffinity(0, sizeof k::CpuSet, &set as unsafe *k::CpuSet)
    if got <= 0 || k::cpu_count(&set as unsafe *const k::CpuSet) < 1 { return 15 }
    if k::sched_setaffinity(0, sizeof k::CpuSet, &set as unsafe *const k::CpuSet) != 0 { return 16 }
    var pfd = k::pidfd_open(pid as i32, 0)
    if pfd >= 0 {
        if k::pidfd_send_signal(pfd as i32, 0, &null, 0) != 0 { return 17 }
        k::close(pfd as i32)
    } else if !eq(pfd, k::ENOSYS) {
        return 18
    }
    var status: i32 = 0
    if !eq(k::wait4(-1, &status as unsafe *i32, k::WNOHANG, &null), k::ECHILD) { return 19 }
    var info: k::SigInfo
    if !eq(k::waitid(k::P_ALL, 0, &info as unsafe *k::SigInfo, k::WEXITED | k::WNOHANG, &null), k::ECHILD) { return 20 }
    var argv: [unsafe *const c_char; 2]
    argv[0] = "/nonexistent/kos".c_str()
    argv[1] = &null
    if !eq(k::execve(argv[0], &argv[0] as unsafe *const unsafe *const c_char, &argv[1] as unsafe *const unsafe *const c_char), k::ENOENT) { return 21 }
    if !k::wifexited(0) || k::wexitstatus(3 << 8) != 3 { return 22 }
    return 0
}

fn info() unsafe -> i32 {
    var u: k::Utsname
    if k::uname(&u as unsafe *k::Utsname) != 0 { return 30 }
    if u.sysname[0] != 76 { return 31 }   // "Linux"
    var si: k::Sysinfo
    if k::sysinfo(&si as unsafe *k::Sysinfo) != 0 || si.totalram == 0 { return 32 }
    var null_fd = k::openat(k::AT_FDCWD, "/dev/null".c_str(), k::O_RDWR | k::O_CLOEXEC, 0) as i32
    var t: k::KernelTermios
    if !eq(k::tcgets(null_fd, &t as unsafe *k::KernelTermios), k::ENOTTY) { return 33 }
    var ws: k::Winsize
    if !eq(k::tiocgwinsz(null_fd, &ws as unsafe *k::Winsize), k::ENOTTY) { return 34 }
    k::close(null_fd)
    return 0
}

fn signals() unsafe -> i32 {
    var block: k::KernelSigset
    block.sig[0] = 1 << (k::SIGUSR1 - 1) as u64
    var old: k::KernelSigset
    if k::rt_sigprocmask(k::SIG_BLOCK, &block as unsafe *const k::KernelSigset, &old as unsafe *k::KernelSigset) != 0 { return 40 }
    var now: k::KernelSigset
    if k::rt_sigprocmask(k::SIG_BLOCK, &null, &now as unsafe *k::KernelSigset) != 0 { return 41 }
    if (now.sig[0] & block.sig[0]) == 0 { return 42 }
    if k::rt_sigprocmask(k::SIG_SETMASK, &old as unsafe *const k::KernelSigset, &null) != 0 { return 43 }
    if !eq(k::rt_sigprocmask(99, &block as unsafe *const k::KernelSigset, &null), k::EINVAL) { return 44 }
    var ss: k::StackT
    if k::sigaltstack(&null, &ss as unsafe *k::StackT) != 0 { return 45 }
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
