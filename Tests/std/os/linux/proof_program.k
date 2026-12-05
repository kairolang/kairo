// Shared by the proof_<arch>.k tests (no RUN line: lit.local.cfg excludes it).
// One call through each shape of the syscall primitive, ending in an error
// path: the second close must come back as -EBADF, which on powerpc and mips
// takes the shim's sign normalization (a positive errno and a flag).
import std::os::linux::sys as k

fn main() -> i32 {
    var msg = "hi\n"
    var n   = k::write(1, unsafe (msg.data() as unsafe *const u8), 3)
    if n != 3 {
        return 1
    }

    var t: k::KernelTimespec
    if k::clock_gettime(k::CLOCK_MONOTONIC, unsafe &t) != 0 {
        return 2
    }

    var buf: [u8; 16]
    if k::getrandom(unsafe &buf[0], 16, 0) != 16 {
        return 3
    }

    var fd = k::openat(
        k::AT_FDCWD,
        "/proc/self/exe".c_str(),
        k::O_RDONLY | k::O_CLOEXEC,
        0,
    )

    if fd < 0 {
        return 4
    }

    if k::close(fd as i32) != 0 {
        return 5
    }

    var e = k::close(fd as i32)
    if e != -(k::EBADF as isize) {
        return 6
    }

    return 0
}
