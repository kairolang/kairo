// Files through os::linux on the host, in the current directory
// (the test runs in a fresh one): each check returns its own exit code.

eval if defined!(__linux__) {
    import os::linux::fcntl as linux_fcntl
    import os::linux::misc as linux_misc
    import os::linux::sys as linux_sys
    import os::linux::types as linux_types
}
eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
    import os::posix::errno as posix_errno
    import os::posix::fcntl as posix_fcntl
    import os::posix::misc as posix_misc
    import os::posix::types as posix_types
}
import std::ctypes::c_char

fn eq(a: isize, e: i32) -> bool { return a == -(e as isize) }

fn main() -> i32 {
    var big: i64 = 5 << 30
    var fd = unsafe linux_sys::openat(posix_fcntl::AT_FDCWD, "f".c_str(), posix_fcntl::O_CREAT | posix_fcntl::O_RDWR | posix_fcntl::O_CLOEXEC, 0o600) as i32
    if fd < 0 { return 1 }
    if !eq(unsafe linux_sys::openat(posix_fcntl::AT_FDCWD, "missing".c_str(), posix_fcntl::O_RDONLY, 0), posix_errno::ENOENT) { return 2 }

    // 64-bit offsets: a sparse file past 4 GiB
    if unsafe linux_sys::pwrite64(fd, unsafe ("hello".data() as unsafe *const u8), 5, big) != 5 { return 3 }
    var buf: [u8; 16]
    if unsafe linux_sys::pread64(fd, unsafe &buf[0], 5, big) != 5 { return 4 }
    if buf[0] != 104 || buf[4] != 111 { return 5 }
    if unsafe linux_sys::lseek(fd, 0, posix_misc::SEEK_END) != big + 5 { return 6 }
    var st: linux_types::Statx
    if unsafe linux_sys::statx(fd, "".c_str(), linux_fcntl::AT_EMPTY_PATH, linux_misc::STATX_SIZE, unsafe &st) != 0 { return 7 }
    if st.stx_size != (big + 5) as u64 { return 8 }
    if unsafe linux_sys::ftruncate(fd, 100) != 0 { return 9 }
    if unsafe linux_sys::statx(posix_fcntl::AT_FDCWD, "f".c_str(), 0, linux_misc::STATX_SIZE, unsafe &st) != 0 { return 10 }
    if st.stx_size != 100 { return 11 }
    var fa = unsafe linux_sys::fallocate(fd, 0, 0, 8192)
    if fa != 0 && !eq(fa, posix_errno::EOPNOTSUPP) { return 12 }
    if unsafe linux_sys::fsync(fd) != 0 || unsafe linux_sys::fdatasync(fd) != 0 { return 13 }

    // vectored I/O
    var iov: posix_types::IoVec
    iov.iov_base = unsafe (unsafe &buf[0] as unsafe *void)
    iov.iov_len = 4
    if unsafe linux_sys::lseek(fd, 0, posix_misc::SEEK_SET) != 0 { return 14 }
    if unsafe linux_sys::writev(fd, unsafe &iov, 1) != 4 { return 15 }
    if unsafe linux_sys::preadv2(fd, unsafe &iov, 1, 0, 0) != 4 { return 16 }
    if unsafe linux_sys::lseek(fd, 0, posix_misc::SEEK_SET) != 0 { return 17 }
    if unsafe linux_sys::readv(fd, unsafe &iov, 1) != 4 { return 18 }
    if unsafe linux_sys::pwritev2(fd, unsafe &iov, 1, 8, 0) != 4 { return 19 }
    if unsafe linux_sys::flock(fd, posix_misc::LOCK_EX | posix_misc::LOCK_NB) != 0 { return 20 }

    // names
    if unsafe linux_sys::mkdirat(posix_fcntl::AT_FDCWD, "d".c_str(), 0o700) != 0 { return 21 }
    if !eq(unsafe linux_sys::mkdirat(posix_fcntl::AT_FDCWD, "d".c_str(), 0o700), posix_errno::EEXIST) { return 22 }
    if unsafe linux_sys::symlinkat("f".c_str(), posix_fcntl::AT_FDCWD, "l".c_str()) != 0 { return 23 }
    var link: [c_char; 8]
    if unsafe linux_sys::readlinkat(posix_fcntl::AT_FDCWD, "l".c_str(), unsafe &link[0], 8) != 1 { return 24 }
    if unsafe linux_sys::linkat(posix_fcntl::AT_FDCWD, "f".c_str(), posix_fcntl::AT_FDCWD, "h".c_str(), 0) != 0 { return 25 }
    if unsafe linux_sys::renameat2(posix_fcntl::AT_FDCWD, "h".c_str(), posix_fcntl::AT_FDCWD, "h2".c_str(), linux_misc::RENAME_NOREPLACE) != 0 { return 26 }
    if !eq(unsafe linux_sys::renameat2(posix_fcntl::AT_FDCWD, "h2".c_str(), posix_fcntl::AT_FDCWD, "f".c_str(), linux_misc::RENAME_NOREPLACE), posix_errno::EEXIST) { return 27 }
    if unsafe linux_sys::unlinkat(posix_fcntl::AT_FDCWD, "h2".c_str(), 0) != 0 { return 28 }
    if unsafe linux_sys::fchmodat(posix_fcntl::AT_FDCWD, "f".c_str(), 0o644) != 0 { return 29 }
    if unsafe linux_sys::faccessat(posix_fcntl::AT_FDCWD, "f".c_str(), posix_misc::R_OK) != 0 { return 30 }
    var fa2 = unsafe linux_sys::faccessat2(posix_fcntl::AT_FDCWD, "f".c_str(), posix_misc::R_OK, posix_fcntl::AT_EACCESS)
    if fa2 != 0 && !eq(fa2, posix_errno::ENOSYS) { return 31 }
    if unsafe linux_sys::fchownat(posix_fcntl::AT_FDCWD, "f".c_str(), 0xffffffff, 0xffffffff, 0) != 0 { return 32 }
    if unsafe linux_sys::utimensat(posix_fcntl::AT_FDCWD, "f".c_str(), &null, 0) != 0 { return 33 }

    // directories
    var dfd = unsafe linux_sys::openat(posix_fcntl::AT_FDCWD, ".".c_str(), posix_fcntl::O_RDONLY | posix_fcntl::O_DIRECTORY | posix_fcntl::O_CLOEXEC, 0) as i32
    if dfd < 0 { return 34 }
    var ents: [u8; 1024]
    if unsafe linux_sys::getdents64(dfd, unsafe &ents[0], 1024) <= 0 { return 35 }
    var cwd: [c_char; 4096]
    if unsafe linux_sys::getcwd(unsafe &cwd[0], 4096) <= 0 { return 36 }
    if unsafe linux_sys::chdir("d".c_str()) != 0 { return 37 }
    if unsafe linux_sys::fchdir(dfd) != 0 { return 38 }
    if unsafe linux_sys::unlinkat(posix_fcntl::AT_FDCWD, "d".c_str(), posix_fcntl::AT_REMOVEDIR) != 0 { return 39 }
    var old = unsafe linux_sys::umask(0o22)
    unsafe linux_sys::umask(old as u32)

    // copies
    var fd2 = unsafe linux_sys::openat(posix_fcntl::AT_FDCWD, "g".c_str(), posix_fcntl::O_CREAT | posix_fcntl::O_RDWR | posix_fcntl::O_CLOEXEC, 0o600) as i32
    var off: i64 = 0
    var cf = unsafe linux_sys::copy_file_range(fd, unsafe &off, fd2, &null, 4, 0)
    if cf != 4 && !eq(cf, posix_errno::EXDEV) && !eq(cf, posix_errno::ENOSYS) { return 40 }
    off = 0
    if unsafe linux_sys::sendfile(fd2, fd, unsafe &off, 4) != 4 { return 41 }
    unsafe linux_sys::close(fd2)
    unsafe linux_sys::close(dfd)
    if unsafe linux_sys::close(fd) != 0 { return 42 }
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: host-linux, host-x86_64
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: rm -rf %t.d && mkdir %t.d && cd %t.d && %t.exe
