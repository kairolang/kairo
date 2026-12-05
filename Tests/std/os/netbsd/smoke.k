// One call from each group of std::os::netbsd; the per-target tests beside
// it link it. On NetBSD it runs and exits 0; a nonzero code names the group
// that failed.
import std::os::netbsd::libc as n
import std::os::posix::libc as p

fn main() -> i32 {
    // handles and pipes, close-on-exec from the start
    var fds: [i32; 2]
    if n::pipe2(unsafe &fds[0], p::O_CLOEXEC) != 0 {
        return 1
    }

    if n::dup3(fds[0], 100, p::O_CLOEXEC) != 100 || p::close(100) != 0 {
        return 2
    }

    // files
    if n::fdatasync(fds[1]) != -1 {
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
    if kq < 0 || n::kevent(kq, &null, 0, unsafe &ev, 1, unsafe &zero) != 0 {
        return 4
    }

    p::close(kq)
    // wait/wake: nobody waits; a value that differs is EAGAIN at once
    var word: i32 = 0
    if n::futex(
        unsafe &word,
        n::FUTEX_WAKE | n::FUTEX_PRIVATE_FLAG,
        1,
        &null,
        &null,
        0,
        0,
    ) != 0 {
        return 5
    }

    if n::futex(
        unsafe &word,
        n::FUTEX_WAIT | n::FUTEX_PRIVATE_FLAG,
        1,
        &null,
        &null,
        0,
        0,
    ) != -1
        || p::err() != p::EAGAIN {
        return 6
    }

    // time
    var ts: p::Timespec
    ts.tv_sec  = 0
    ts.tv_nsec = 1000
    if n::clock_nanosleep(p::CLOCK_MONOTONIC, 0, unsafe &ts, &null) != 0 {
        return 7
    }

    // random
    var buf: [u8; 16]
    if n::getrandom(unsafe &buf[0], 16, 0) != 16 {
        return 8
    }

    n::arc4random_buf(unsafe &buf[0], 16)
    // threads
    if n::pthread_setname_np(p::pthread_self(), "os-test".c_str(), &null) != 0 {
        return 9
    }

    // system information: online CPUs, and this process's path
    var mib: [i32; 4]
    mib[0] = p::CTL_HW
    mib[1] = n::HW_NCPUONLINE
    var ncpu: i32   = 0
    var len:  usize = 4
    if n::sysctl(unsafe &mib[0], 2, unsafe &ncpu, unsafe &len, &null, 0) != 0 || ncpu < 1 {
        return 10
    }

    mib[0] = p::CTL_KERN
    mib[1] = n::KERN_PROC_ARGS
    mib[2] = -1
    mib[3] = n::KERN_PROC_PATHNAME
    var path: [u8; 1024]
    len = 1024
    if n::sysctl(unsafe &mib[0], 4, unsafe &path[0], unsafe &len, &null, 0) != 0 {
        return 11
    }

    return 0
}
