// One call from each group of std::os::darwin; the per-target tests beside
// it link it. On a Mac it runs and exits 0; a nonzero code names the group
// that failed.
import std::ctypes::c_char
import std::os::darwin::libc as d
import std::os::posix::libc as p

fn main() -> i32 {
    // polling: nothing registered, a zero timeout
    var kq                = p::kqueue()
    var ev:   p::Kevent
    var zero: p::Timespec
    zero.tv_sec  = 0
    zero.tv_nsec = 0
    if kq < 0 || d::kevent(kq, &null, 0, unsafe &ev, 1, unsafe &zero) != 0 {
        return 1
    }

    p::close(kq)
    // wait/wake: nobody waits, so -ENOENT
    var word: u32 = 0
    if d::ulock_wake(d::UL_COMPARE_AND_WAIT | d::ULF_NO_ERRNO, unsafe &word, 0) != -p::ENOENT {
        return 2
    }

    // a value that differs returns at once
    if d::ulock_wait(
        d::UL_COMPARE_AND_WAIT | d::ULF_NO_ERRNO,
        unsafe &word,
        1,
        0,
    ) < 0 {
        return 3
    }

    // time
    if d::clock_gettime_nsec_np(d::CLOCK_UPTIME_RAW) == 0 {
        return 4
    }

    // random: 256 bytes is the most one call takes
    var buf: [u8; 257]
    if d::getentropy(unsafe &buf[0], 256) != 0 || d::getentropy(unsafe &buf[0], 257) != -1 {
        return 5
    }

    // processes
    var path: [c_char; 1024]
    var size: u32            = 1024
    if d::ns_get_executable_path(unsafe &path[0], unsafe &size) != 0 {
        return 6
    }

    // threads
    if d::pthread_setname_np("os-test".c_str()) != 0 {
        return 7
    }

    // system information
    var ncpu: i32   = 0
    var len:  usize = 4
    if d::sysctlbyname(
        "hw.activecpu".c_str(),
        unsafe &ncpu,
        unsafe &len,
        &null,
        0,
    ) != 0
        || ncpu < 1 {
        return 8
    }

    // files: the full flush
    var fd = p::openat(p::AT_FDCWD, ".".c_str(), p::O_RDONLY, 0)
    p::fcntl(fd, d::F_FULLFSYNC, 0)
    p::close(fd)
    return 0
}
