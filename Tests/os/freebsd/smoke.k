// One call from each group of os::freebsd; the per-target tests beside
// it link it. On FreeBSD it runs and exits 0; a nonzero code names the group
// that failed.
eval if defined!(__FreeBSD__) {
    import os::freebsd::libc as freebsd_libc
    import os::freebsd::misc as freebsd_misc
    import os::freebsd::sysctl as freebsd_sysctl
    import os::freebsd::types as freebsd_types
    import os::freebsd::umtx as freebsd_umtx
}
eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
    import os::posix::errno as posix_errno
    import os::posix::fcntl as posix_fcntl
    import os::posix::libc as posix_libc
    import os::posix::misc as posix_misc
    import os::posix::types as posix_types
}
fn main() -> i32 {
    // handles and pipes, close-on-exec from the start
    var fds: [i32; 2]
    if unsafe freebsd_libc::pipe2(unsafe &fds[0], posix_fcntl::O_CLOEXEC) != 0 {
        return 1
    }

    var copy = freebsd_libc::dup3(fds[0], 100, posix_fcntl::O_CLOEXEC)
    if copy != 100 || freebsd_libc::close_range(100, 100, 0) != 0 {
        return 2
    }

    // files
    if freebsd_libc::fdatasync(fds[1]) != -1 || posix_libc::err() != posix_errno::EINVAL {
        return 3
    }

    posix_libc::close(fds[0])
    posix_libc::close(fds[1])
    // polling: nothing registered, a zero timeout
    var kq                = freebsd_libc::kqueue()
    var ev:   freebsd_libc::Kevent
    var zero: posix_types::Timespec
    zero.tv_sec  = 0
    zero.tv_nsec = 0
    if kq < 0 || unsafe freebsd_libc::kevent(kq, &null, 0, unsafe &ev, 1, unsafe &zero) != 0 {
        return 4
    }

    posix_libc::close(kq)
    // wait/wake: nobody waits, a value that differs returns at once
    var word: u32 = 0
    if unsafe freebsd_libc::umtx_op(unsafe &word, freebsd_umtx::UMTX_OP_WAKE_PRIVATE, 1, &null, &null) != 0 {
        return 5
    }

    if unsafe freebsd_libc::umtx_op(unsafe &word, freebsd_umtx::UMTX_OP_WAIT_UINT_PRIVATE, 1, &null, &null) != 0 {
        return 6
    }

    // time
    var ts: posix_types::Timespec
    ts.tv_sec  = 0
    ts.tv_nsec = 1000
    if unsafe freebsd_libc::clock_nanosleep(posix_misc::CLOCK_MONOTONIC, 0, unsafe &ts, &null) != 0 {
        return 7
    }

    // random
    var buf: [u8; 16]
    if unsafe freebsd_libc::getrandom(unsafe &buf[0], 16, 0) != 16 {
        return 8
    }

    // threads
    if unsafe freebsd_libc::pthread_setname_np(posix_libc::pthread_self(), "os-test".c_str()) != 0 {
        return 9
    }

    // system information: CPUs this process may use, and its own path
    var mask: freebsd_types::CpuSet
    if unsafe freebsd_libc::cpuset_getaffinity(
        freebsd_misc::CPU_LEVEL_WHICH,
        freebsd_misc::CPU_WHICH_PID,
        -1,
        sizeof(freebsd_types::CpuSet),
        unsafe &mask,
    ) != 0
        || unsafe freebsd_types::cpu_count(unsafe &mask) < 1 {
        return 10
    }

    var mib: [i32; 4]
    mib[0] = freebsd_sysctl::CTL_KERN
    mib[1] = freebsd_sysctl::KERN_PROC
    mib[2] = freebsd_sysctl::KERN_PROC_PATHNAME
    mib[3] = -1
    var path: [u8; 1024]
    var len:  usize      = 1024
    if unsafe freebsd_libc::sysctl(unsafe &mib[0], 4, unsafe &path[0], unsafe &len, &null, 0) != 0 {
        return 11
    }

    return 0
}
