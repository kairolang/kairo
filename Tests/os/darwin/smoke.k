// One call from each group of os::darwin; the per-target tests beside
// it link it. On a Mac it runs and exits 0; a nonzero code names the group
// that failed.
import std::ctypes::c_char
import os::*
import os::*
fn main() -> i32 {
    // polling: nothing registered, a zero timeout
    var kq                = posix::kqueue()
    var ev:   posix::Kevent
    var zero: posix::Timespec
    zero.tv_sec  = 0
    zero.tv_nsec = 0
    if kq < 0 || darwin::kevent(kq, &null, 0, unsafe &ev, 1, unsafe &zero) != 0 {
        return 1
    }

    posix::close(kq)
    // wait/wake: nobody waits, so -ENOENT
    var word: u32 = 0
    if darwin::ulock_wake(darwin::UL_COMPARE_AND_WAIT | darwin::ULF_NO_ERRNO, unsafe &word, 0) != -posix::ENOENT {
        return 2
    }

    // a value that differs returns at once
    if darwin::ulock_wait(
        darwin::UL_COMPARE_AND_WAIT | darwin::ULF_NO_ERRNO,
        unsafe &word,
        1,
        0,
    ) < 0 {
        return 3
    }

    // time
    if darwin::clock_gettime_nsec_np(darwin::CLOCK_UPTIME_RAW) == 0 {
        return 4
    }

    // random: 256 bytes is the most one call takes
    var buf: [u8; 257]
    if darwin::getentropy(unsafe &buf[0], 256) != 0 || darwin::getentropy(unsafe &buf[0], 257) != -1 {
        return 5
    }

    // processes
    var path: [c_char; 1024]
    var size: u32            = 1024
    if darwin::ns_get_executable_path(unsafe &path[0], unsafe &size) != 0 {
        return 6
    }

    // threads
    if darwin::pthread_setname_np("os-test".c_str()) != 0 {
        return 7
    }

    // system information
    var ncpu: i32   = 0
    var len:  usize = 4
    if darwin::sysctlbyname(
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
    var fd = posix::openat(posix::AT_FDCWD, ".".c_str(), posix::O_RDONLY, 0)
    posix::fcntl(fd, darwin::F_FULLFSYNC, 0)
    posix::close(fd)
    return 0
}
