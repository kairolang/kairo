// One call from each group of os::netbsd; the per-target tests beside
// it link it. On NetBSD it runs and exits 0; a nonzero code names the group
// that failed.
import os::*
import os::*
fn main() -> i32 {
    // handles and pipes, close-on-exec from the start
    var fds: [i32; 2]
    if netbsd::pipe2(unsafe &fds[0], posix::O_CLOEXEC) != 0 {
        return 1
    }

    if netbsd::dup3(fds[0], 100, posix::O_CLOEXEC) != 100 || posix::close(100) != 0 {
        return 2
    }

    // files
    if netbsd::fdatasync(fds[1]) != -1 {
        return 3
    }

    posix::close(fds[0])
    posix::close(fds[1])
    // polling: nothing registered, a zero timeout
    var kq                = posix::kqueue()
    var ev:   posix::Kevent
    var zero: posix::Timespec
    zero.tv_sec  = 0
    zero.tv_nsec = 0
    if kq < 0 || netbsd::kevent(kq, &null, 0, unsafe &ev, 1, unsafe &zero) != 0 {
        return 4
    }

    posix::close(kq)
    // wait/wake: nobody waits; a value that differs is EAGAIN at once
    var word: i32 = 0
    if netbsd::futex(
        unsafe &word,
        netbsd::FUTEX_WAKE | netbsd::FUTEX_PRIVATE_FLAG,
        1,
        &null,
        &null,
        0,
        0,
    ) != 0 {
        return 5
    }

    if netbsd::futex(
        unsafe &word,
        netbsd::FUTEX_WAIT | netbsd::FUTEX_PRIVATE_FLAG,
        1,
        &null,
        &null,
        0,
        0,
    ) != -1
        || posix::err() != posix::EAGAIN {
        return 6
    }

    // time
    var ts: posix::Timespec
    ts.tv_sec  = 0
    ts.tv_nsec = 1000
    if netbsd::clock_nanosleep(posix::CLOCK_MONOTONIC, 0, unsafe &ts, &null) != 0 {
        return 7
    }

    // random
    var buf: [u8; 16]
    if netbsd::getrandom(unsafe &buf[0], 16, 0) != 16 {
        return 8
    }

    netbsd::arc4random_buf(unsafe &buf[0], 16)
    // threads
    if netbsd::pthread_setname_np(posix::pthread_self(), "os-test".c_str(), &null) != 0 {
        return 9
    }

    // system information: online CPUs, and this process's path
    var mib: [i32; 4]
    mib[0] = posix::CTL_HW
    mib[1] = netbsd::HW_NCPUONLINE
    var ncpu: i32   = 0
    var len:  usize = 4
    if netbsd::sysctl(unsafe &mib[0], 2, unsafe &ncpu, unsafe &len, &null, 0) != 0 || ncpu < 1 {
        return 10
    }

    mib[0] = posix::CTL_KERN
    mib[1] = netbsd::KERN_PROC_ARGS
    mib[2] = -1
    mib[3] = netbsd::KERN_PROC_PATHNAME
    var path: [u8; 1024]
    len = 1024
    if netbsd::sysctl(unsafe &mib[0], 4, unsafe &path[0], unsafe &len, &null, 0) != 0 {
        return 11
    }

    return 0
}
