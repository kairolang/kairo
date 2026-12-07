// One call from each group of os::darwin; the per-target tests beside
// it link it. On a Mac it runs and exits 0; a nonzero code names the group
// that failed.
import std::ctypes::c_char
eval if defined!(__APPLE__) {
    import os::darwin::fcntl as darwin_fcntl
    import os::darwin::libc as darwin_libc
    import os::darwin::misc as darwin_misc
    import os::darwin::shim as darwin_shim
}
eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
    import os::posix::errno as posix_errno
    import os::posix::fcntl as posix_fcntl
    import os::posix::libc as posix_libc
    import os::posix::types as posix_types
}
fn main() -> i32 {
    // polling: nothing registered, a zero timeout
    var kq                = darwin_libc::kqueue()
    var ev:   darwin_libc::Kevent
    var zero: posix_types::Timespec
    zero.tv_sec  = 0
    zero.tv_nsec = 0
    if kq < 0 || unsafe darwin_libc::kevent(kq, &null, 0, unsafe &ev, 1, unsafe &zero) != 0 {
        return 1
    }

    posix_libc::close(kq)
    // wait/wake: nobody waits, so -ENOENT
    var word: u32 = 0
    if unsafe darwin_libc::ulock_wake(darwin_shim::UL_COMPARE_AND_WAIT | darwin_shim::ULF_NO_ERRNO, unsafe &word, 0) != -posix_errno::ENOENT {
        return 2
    }

    // a value that differs returns at once
    if unsafe darwin_libc::ulock_wait(
        darwin_shim::UL_COMPARE_AND_WAIT | darwin_shim::ULF_NO_ERRNO,
        unsafe &word,
        1,
        0,
    ) < 0 {
        return 3
    }

    // time
    if darwin_libc::clock_gettime_nsec_np(darwin_misc::CLOCK_UPTIME_RAW) == 0 {
        return 4
    }

    // random: 256 bytes is the most one call takes
    var buf: [u8; 257]
    if unsafe darwin_libc::getentropy(unsafe &buf[0], 256) != 0 || unsafe darwin_libc::getentropy(unsafe &buf[0], 257) != -1 {
        return 5
    }

    // processes
    var path: [c_char; 1024]
    var size: u32            = 1024
    if unsafe darwin_libc::ns_get_executable_path(unsafe &path[0], unsafe &size) != 0 {
        return 6
    }

    // threads
    if unsafe darwin_libc::pthread_setname_np("os-test".c_str()) != 0 {
        return 7
    }

    // system information
    var ncpu: i32   = 0
    var len:  usize = 4
    if unsafe darwin_libc::sysctlbyname(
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
    var fd = unsafe posix_libc::openat(posix_fcntl::AT_FDCWD, ".".c_str(), posix_fcntl::O_RDONLY, 0)
    posix_libc::fcntl(fd, darwin_fcntl::F_FULLFSYNC, 0)
    posix_libc::close(fd)
    return 0
}
