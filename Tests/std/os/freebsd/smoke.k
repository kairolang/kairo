// One call from each group of std::os::freebsd; the per-target tests beside
// it link it. On FreeBSD it runs and exits 0; a nonzero code names the group
// that failed.
import std::os::freebsd::libc as f
import std::os::posix::libc as p

fn main() -> i32 {
    // handles and pipes, close-on-exec from the start
    var fds: [i32; 2]
    if f::pipe2(unsafe &fds[0], p::O_CLOEXEC) != 0 {
        return 1
    }

    var copy = f::dup3(fds[0], 100, p::O_CLOEXEC)
    if copy != 100 || f::close_range(100, 100, 0) != 0 {
        return 2
    }

    // files
    if f::fdatasync(fds[1]) != -1 || p::err() != p::EINVAL {
        return 3
    }

    p::close(fds[0])
    p::close(fds[1])
    // polling: nothing registered, a zero timeout
    var kq                = p::kqueue()
    var ev:   p::Kevent
    var zero: p::Timespec
    zero.tv_sec  = 0
    zero.tv_nsec = 0
    if kq < 0 || f::kevent(kq, &null, 0, unsafe &ev, 1, unsafe &zero) != 0 {
        return 4
    }

    p::close(kq)
    // wait/wake: nobody waits, a value that differs returns at once
    var word: u32 = 0
    if f::umtx_op(unsafe &word, f::UMTX_OP_WAKE_PRIVATE, 1, &null, &null) != 0 {
        return 5
    }

    if f::umtx_op(unsafe &word, f::UMTX_OP_WAIT_UINT_PRIVATE, 1, &null, &null) != 0 {
        return 6
    }

    // time
    var ts: p::Timespec
    ts.tv_sec  = 0
    ts.tv_nsec = 1000
    if f::clock_nanosleep(p::CLOCK_MONOTONIC, 0, unsafe &ts, &null) != 0 {
        return 7
    }

    // random
    var buf: [u8; 16]
    if f::getrandom(unsafe &buf[0], 16, 0) != 16 {
        return 8
    }

    // threads
    if f::pthread_setname_np(p::pthread_self(), "os-test".c_str()) != 0 {
        return 9
    }

    // system information: CPUs this process may use, and its own path
    var mask: f::CpuSet
    if f::cpuset_getaffinity(
        f::CPU_LEVEL_WHICH,
        f::CPU_WHICH_PID,
        -1,
        sizeof(f::CpuSet),
        unsafe &mask,
    ) != 0
        || f::cpu_count(unsafe &mask) < 1 {
        return 10
    }

    var mib: [i32; 4]
    mib[0] = p::CTL_KERN
    mib[1] = p::KERN_PROC
    mib[2] = f::KERN_PROC_PATHNAME
    mib[3] = -1
    var path: [u8; 1024]
    var len:  usize      = 1024
    if f::sysctl(unsafe &mib[0], 4, unsafe &path[0], unsafe &len, &null, 0) != 0 {
        return 11
    }

    return 0
}
