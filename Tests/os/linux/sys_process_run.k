// Process, tty/info and signal calls through os::linux on the
// host: each check returns its own exit code, and each group has an error
// path (ECHILD, ENOENT, ENOTTY, EINVAL).

eval if defined!(__linux__) {
    import os::linux::shim as linux_shim
    import os::linux::sys as linux_sys
    import os::linux::types as linux_types
}
eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
    import os::posix::errno as posix_errno
    import os::posix::fcntl as posix_fcntl
    import os::posix::misc as posix_misc
    import os::posix::types as posix_types
}
import std::ctypes::c_char

fn eq(a: isize, e: i32) -> bool {
    return a == -(e as isize)
}

fn process() unsafe -> i32 {
    var pid = linux_sys::getpid()
    if pid <= 0 || linux_sys::gettid() <= 0 || linux_sys::getppid() <= 0 {
        return 10
    }

    if linux_sys::kill(pid as i32, 0) != 0 {
        return 11
    }

    if linux_sys::tgkill(pid as i32, linux_sys::gettid() as i32, 0) != 0 {
        return 12
    }

    var lim: linux_types::KernelRlimit64
    if linux_sys::prlimit64(
        0,
        posix_misc::RLIMIT_NOFILE,
        &null,
        &lim as unsafe *linux_types::KernelRlimit64,
    ) != 0
        || lim.rlim_cur == 0 {
        return 13
    }

    if linux_sys::sched_yield() != 0 {
        return 14
    }

    var set: linux_types::CpuSet
    var got = linux_sys::sched_getaffinity(
        0,
        sizeof linux_types::CpuSet,
        &set as unsafe *linux_types::CpuSet,
    )

    if got <= 0 || linux_types::cpu_count(&set as unsafe *const linux_types::CpuSet) < 1 {
        return 15
    }

    if linux_sys::sched_setaffinity(
        0,
        sizeof linux_types::CpuSet,
        &set as unsafe *const linux_types::CpuSet,
    ) != 0 {
        return 16
    }

    var pfd = linux_sys::pidfd_open(pid as i32, 0)
    if pfd >= 0 {
        if linux_sys::pidfd_send_signal(pfd as i32, 0, &null, 0) != 0 {
            return 17
        }

        linux_sys::close(pfd as i32)
    } else if !eq(pfd, posix_errno::ENOSYS) {
        return 18
    }

    var status: i32 = 0
    if !eq(
        linux_sys::wait4(-1, &status as unsafe *i32, posix_misc::WNOHANG, &null),
        posix_errno::ECHILD,
    ) {
        return 19
    }

    var info: linux_types::SigInfo
    if !eq(
        linux_sys::waitid(
            linux_shim::P_ALL,
            0,
            &info as unsafe *linux_types::SigInfo,
            posix_misc::WEXITED | posix_misc::WNOHANG,
            &null,
        ),
        posix_errno::ECHILD,
    ) {
        return 20
    }

    var argv: [unsafe *const c_char; 2]
    argv[0] = unsafe ("/nonexistent/os".c_ptr() as unsafe *const c_char)
    argv[1] = &null
    if !eq(
        linux_sys::execve(
            argv[0],
            &argv[0] as unsafe *const unsafe *const c_char,
            &argv[1] as unsafe *const unsafe *const c_char,
        ),
        posix_errno::ENOENT,
    ) {
        return 21
    }

    if !posix_types::wifexited(0) || posix_types::wexitstatus(3 << 8) != 3 {
        return 22
    }

    return 0
}

fn info() unsafe -> i32 {
    var u: posix_types::Utsname
    if linux_sys::uname(&u as unsafe *posix_types::Utsname) != 0 {
        return 30
    }

    if u.sysname[0] != 76 { // "Linux"
        return 31
    }

    var si: linux_types::Sysinfo
    if linux_sys::sysinfo(&si as unsafe *linux_types::Sysinfo) != 0 || si.totalram == 0 {
        return 32
    }

    var null_fd = linux_sys::openat(
        posix_fcntl::AT_FDCWD,
        "/dev/null".c_str(),
        posix_fcntl::O_RDWR | posix_fcntl::O_CLOEXEC,
        0,
    ) as i32
    var t: linux_types::KernelTermios
    if !eq(
        linux_sys::tcgets(null_fd, &t as unsafe *linux_types::KernelTermios),
        posix_errno::ENOTTY,
    ) {
        return 33
    }

    var ws: posix_types::Winsize
    if !eq(
        linux_sys::ioctl(null_fd, posix_misc::TIOCGWINSZ, unsafe (unsafe &ws as usize)),
        posix_errno::ENOTTY,
    ) {
        return 34
    }

    linux_sys::close(null_fd)
    return 0
}

fn signals() unsafe -> i32 {
    var block: linux_types::KernelSigset
    block.sig[0] = 1 << (posix_misc::SIGUSR1 - 1) as u64
    var old: linux_types::KernelSigset
    if linux_sys::rt_sigprocmask(
        posix_misc::SIG_BLOCK,
        &block as unsafe *const linux_types::KernelSigset,
        &old as unsafe *linux_types::KernelSigset,
    ) != 0 {
        return 40
    }

    var now: linux_types::KernelSigset
    if linux_sys::rt_sigprocmask(
        posix_misc::SIG_BLOCK,
        &null,
        &now as unsafe *linux_types::KernelSigset,
    ) != 0 {
        return 41
    }

    if (now.sig[0] & block.sig[0]) == 0 {
        return 42
    }

    if linux_sys::rt_sigprocmask(
        posix_misc::SIG_SETMASK,
        &old as unsafe *const linux_types::KernelSigset,
        &null,
    ) != 0 {
        return 43
    }

    if !eq(
        linux_sys::rt_sigprocmask(
            99,
            &block as unsafe *const linux_types::KernelSigset,
            &null,
        ),
        posix_errno::EINVAL,
    ) {
        return 44
    }

    var ss: posix_types::StackT
    if linux_sys::sigaltstack(&null, &ss as unsafe *posix_types::StackT) != 0 {
        return 45
    }

    return 0
}

fn main() -> i32 {
    var r = unsafe process()
    if r != 0 {
        return r
    }

    r = unsafe info()
    if r != 0 {
        return r
    }

    return unsafe signals()
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: host-linux, host-x86_64
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe < /dev/null
