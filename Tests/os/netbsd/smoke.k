// One call from each group of os::netbsd; the per-target tests beside
// it link it. On NetBSD it runs and exits 0; a nonzero code names the group
// that failed.
eval if defined!(__NetBSD__) {
    import os::netbsd::libc as netbsd_libc
    import os::netbsd::misc as netbsd_misc
    import os::netbsd::sysctl as netbsd_sysctl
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
    if unsafe netbsd_libc::pipe2(unsafe &fds[0], posix_fcntl::O_CLOEXEC) != 0 {
        return 1
    }

    if netbsd_libc::dup3(fds[0], 100, posix_fcntl::O_CLOEXEC) != 100 || posix_libc::close(100) != 0 {
        return 2
    }

    // files
    if netbsd_libc::fdatasync(fds[1]) != -1 {
        return 3
    }

    posix_libc::close(fds[0])
    posix_libc::close(fds[1])
    // polling: nothing registered, a zero timeout
    var kq                = netbsd_libc::kqueue()
    var ev:   netbsd_libc::Kevent
    var zero: posix_types::Timespec
    zero.tv_sec  = 0
    zero.tv_nsec = 0
    if kq < 0 || unsafe netbsd_libc::kevent(kq, &null, 0, unsafe &ev, 1, unsafe &zero) != 0 {
        return 4
    }

    posix_libc::close(kq)
    // wait/wake: nobody waits; a value that differs is EAGAIN at once
    var word: i32 = 0
    if unsafe netbsd_libc::futex(
        unsafe &word,
        netbsd_misc::FUTEX_WAKE | netbsd_misc::FUTEX_PRIVATE_FLAG,
        1,
        &null,
        &null,
        0,
        0,
    ) != 0 {
        return 5
    }

    if unsafe netbsd_libc::futex(
        unsafe &word,
        netbsd_misc::FUTEX_WAIT | netbsd_misc::FUTEX_PRIVATE_FLAG,
        1,
        &null,
        &null,
        0,
        0,
    ) != -1
        || posix_libc::err() != posix_errno::EAGAIN {
        return 6
    }

    // time
    var ts: posix_types::Timespec
    ts.tv_sec  = 0
    ts.tv_nsec = 1000
    if unsafe netbsd_libc::clock_nanosleep(posix_misc::CLOCK_MONOTONIC, 0, unsafe &ts, &null) != 0 {
        return 7
    }

    // random
    var buf: [u8; 16]
    if unsafe netbsd_libc::getrandom(unsafe &buf[0], 16, 0) != 16 {
        return 8
    }

    unsafe netbsd_libc::arc4random_buf(unsafe &buf[0], 16)
    // threads
    if unsafe netbsd_libc::pthread_setname_np(posix_libc::pthread_self(), "os-test".c_str(), &null) != 0 {
        return 9
    }

    // system information: online CPUs, and this process's path
    var mib: [i32; 4]
    mib[0] = netbsd_sysctl::CTL_HW
    mib[1] = netbsd_sysctl::HW_NCPUONLINE
    var ncpu: i32   = 0
    var len:  usize = 4
    if unsafe netbsd_libc::sysctl(unsafe &mib[0], 2, unsafe &ncpu, unsafe &len, &null, 0) != 0 || ncpu < 1 {
        return 10
    }

    mib[0] = netbsd_sysctl::CTL_KERN
    mib[1] = netbsd_sysctl::KERN_PROC_ARGS
    mib[2] = -1
    mib[3] = netbsd_sysctl::KERN_PROC_PATHNAME
    var path: [u8; 1024]
    len = 1024
    if unsafe netbsd_libc::sysctl(unsafe &mib[0], 4, unsafe &path[0], unsafe &len, &null, 0) != 0 {
        return 11
    }

    return 0
}
