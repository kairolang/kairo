// One call from each group of os::freebsd; the per-target tests beside
// it link it. On FreeBSD it runs and exits 0; a nonzero code names the group
// that failed.
import os::*
import os::*
fn main() -> i32 {
    // handles and pipes, close-on-exec from the start
    var fds: [i32; 2]
    if freebsd::pipe2(unsafe &fds[0], posix::O_CLOEXEC) != 0 {
        return 1
    }

    var copy = freebsd::dup3(fds[0], 100, posix::O_CLOEXEC)
    if copy != 100 || freebsd::close_range(100, 100, 0) != 0 {
        return 2
    }

    // files
    if freebsd::fdatasync(fds[1]) != -1 || posix::err() != posix::EINVAL {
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
    if kq < 0 || freebsd::kevent(kq, &null, 0, unsafe &ev, 1, unsafe &zero) != 0 {
        return 4
    }

    posix::close(kq)
    // wait/wake: nobody waits, a value that differs returns at once
    var word: u32 = 0
    if freebsd::umtx_op(unsafe &word, freebsd::UMTX_OP_WAKE_PRIVATE, 1, &null, &null) != 0 {
        return 5
    }

    if freebsd::umtx_op(unsafe &word, freebsd::UMTX_OP_WAIT_UINT_PRIVATE, 1, &null, &null) != 0 {
        return 6
    }

    // time
    var ts: posix::Timespec
    ts.tv_sec  = 0
    ts.tv_nsec = 1000
    if freebsd::clock_nanosleep(posix::CLOCK_MONOTONIC, 0, unsafe &ts, &null) != 0 {
        return 7
    }

    // random
    var buf: [u8; 16]
    if freebsd::getrandom(unsafe &buf[0], 16, 0) != 16 {
        return 8
    }

    // threads
    if freebsd::pthread_setname_np(posix::pthread_self(), "os-test".c_str()) != 0 {
        return 9
    }

    // system information: CPUs this process may use, and its own path
    var mask: freebsd::CpuSet
    if freebsd::cpuset_getaffinity(
        freebsd::CPU_LEVEL_WHICH,
        freebsd::CPU_WHICH_PID,
        -1,
        sizeof(freebsd::CpuSet),
        unsafe &mask,
    ) != 0
        || freebsd::cpu_count(unsafe &mask) < 1 {
        return 10
    }

    var mib: [i32; 4]
    mib[0] = posix::CTL_KERN
    mib[1] = posix::KERN_PROC
    mib[2] = freebsd::KERN_PROC_PATHNAME
    mib[3] = -1
    var path: [u8; 1024]
    var len:  usize      = 1024
    if freebsd::sysctl(unsafe &mib[0], 4, unsafe &path[0], unsafe &len, &null, 0) != 0 {
        return 11
    }

    return 0
}
