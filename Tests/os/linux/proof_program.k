// Shared by the proof_<arch>.k tests (no RUN line: lit.local.cfg excludes it).
// One call through each shape of the syscall primitive, ending in an error
// path: the second close must come back as -EBADF, which on powerpc and mips
// takes the shim's sign normalization (a positive errno and a flag).
import os::*
fn main() -> i32 {
    var msg = "hi\n"
    var n   = linux::write(1, unsafe (msg.data() as unsafe *const u8), 3)
    if n != 3 {
        return 1
    }

    var t: linux::KernelTimespec
    if linux::clock_gettime(linux::CLOCK_MONOTONIC, unsafe &t) != 0 {
        return 2
    }

    var buf: [u8; 16]
    if linux::getrandom(unsafe &buf[0], 16, 0) != 16 {
        return 3
    }

    var fd = linux::openat(
        linux::AT_FDCWD,
        "/proc/self/exe".c_str(),
        linux::O_RDONLY | linux::O_CLOEXEC,
        0,
    )

    if fd < 0 {
        return 4
    }

    if linux::close(fd as i32) != 0 {
        return 5
    }

    var e = linux::close(fd as i32)
    if e != -(linux::EBADF as isize) {
        return 6
    }

    return 0
}
