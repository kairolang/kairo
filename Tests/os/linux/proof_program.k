// Shared by the proof_<arch>.k tests (no RUN line: lit.local.cfg excludes it).
// One call through each shape of the syscall primitive, ending in an error
// path: the second close must come back as -EBADF, which on powerpc and mips
// takes the shim's sign normalization (a positive errno and a flag).
eval if defined!(__linux__) {
    import os::linux::sys as linux_sys
    import os::linux::types as linux_types
}
eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
    import os::posix::errno as posix_errno
    import os::posix::fcntl as posix_fcntl
    import os::posix::misc as posix_misc
}
fn main() -> i32 {
    var msg = "hi\n"
    var n   = unsafe linux_sys::write(1, unsafe (msg.data() as unsafe *const u8), 3)
    if n != 3 {
        return 1
    }

    var t: linux_types::KernelTimespec
    if unsafe linux_sys::clock_gettime(posix_misc::CLOCK_MONOTONIC, unsafe &t) != 0 {
        return 2
    }

    var buf: [u8; 16]
    if unsafe linux_sys::getrandom(unsafe &buf[0], 16, 0) != 16 {
        return 3
    }

    var fd = unsafe linux_sys::openat(
        posix_fcntl::AT_FDCWD,
        "/proc/self/exe".c_str(),
        posix_fcntl::O_RDONLY | posix_fcntl::O_CLOEXEC,
        0,
    )

    if fd < 0 {
        return 4
    }

    if unsafe linux_sys::close(fd as i32) != 0 {
        return 5
    }

    var e = unsafe linux_sys::close(fd as i32)
    if e != -(posix_errno::EBADF as isize) {
        return 6
    }

    return 0
}
