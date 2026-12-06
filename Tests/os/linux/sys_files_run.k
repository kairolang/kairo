// Files through os::linux on the host, in the current directory
// (the test runs in a fresh one): each check returns its own exit code.

import os::*
import std::ctypes::c_char

fn eq(a: isize, e: i32) -> bool { return a == -(e as isize) }

fn main() -> i32 {
    var big: i64 = 5 << 30
    var fd = linux::openat(linux::AT_FDCWD, "f".c_str(), linux::O_CREAT | linux::O_RDWR | linux::O_CLOEXEC, 0o600) as i32
    if fd < 0 { return 1 }
    if !eq(linux::openat(linux::AT_FDCWD, "missing".c_str(), linux::O_RDONLY, 0), linux::ENOENT) { return 2 }

    // 64-bit offsets: a sparse file past 4 GiB
    if linux::pwrite64(fd, unsafe ("hello".data() as unsafe *const u8), 5, big) != 5 { return 3 }
    var buf: [u8; 16]
    if linux::pread64(fd, unsafe &buf[0], 5, big) != 5 { return 4 }
    if buf[0] != 104 || buf[4] != 111 { return 5 }
    if linux::lseek(fd, 0, linux::SEEK_END) != big + 5 { return 6 }
    var st: linux::Statx
    if linux::statx(fd, "".c_str(), linux::AT_EMPTY_PATH, linux::STATX_SIZE, unsafe &st) != 0 { return 7 }
    if st.stx_size != (big + 5) as u64 { return 8 }
    if linux::ftruncate(fd, 100) != 0 { return 9 }
    if linux::statx(linux::AT_FDCWD, "f".c_str(), 0, linux::STATX_SIZE, unsafe &st) != 0 { return 10 }
    if st.stx_size != 100 { return 11 }
    var fa = linux::fallocate(fd, 0, 0, 8192)
    if fa != 0 && !eq(fa, linux::EOPNOTSUPP) { return 12 }
    if linux::fsync(fd) != 0 || linux::fdatasync(fd) != 0 { return 13 }

    // vectored I/O
    var iov: linux::IoVec
    iov.iov_base = unsafe (unsafe &buf[0] as unsafe *void)
    iov.iov_len = 4
    if linux::lseek(fd, 0, linux::SEEK_SET) != 0 { return 14 }
    if linux::writev(fd, unsafe &iov, 1) != 4 { return 15 }
    if linux::preadv2(fd, unsafe &iov, 1, 0, 0) != 4 { return 16 }
    if linux::lseek(fd, 0, linux::SEEK_SET) != 0 { return 17 }
    if linux::readv(fd, unsafe &iov, 1) != 4 { return 18 }
    if linux::pwritev2(fd, unsafe &iov, 1, 8, 0) != 4 { return 19 }
    if linux::flock(fd, linux::LOCK_EX | linux::LOCK_NB) != 0 { return 20 }

    // names
    if linux::mkdirat(linux::AT_FDCWD, "d".c_str(), 0o700) != 0 { return 21 }
    if !eq(linux::mkdirat(linux::AT_FDCWD, "d".c_str(), 0o700), linux::EEXIST) { return 22 }
    if linux::symlinkat("f".c_str(), linux::AT_FDCWD, "l".c_str()) != 0 { return 23 }
    var link: [c_char; 8]
    if linux::readlinkat(linux::AT_FDCWD, "l".c_str(), unsafe &link[0], 8) != 1 { return 24 }
    if linux::linkat(linux::AT_FDCWD, "f".c_str(), linux::AT_FDCWD, "h".c_str(), 0) != 0 { return 25 }
    if linux::renameat2(linux::AT_FDCWD, "h".c_str(), linux::AT_FDCWD, "h2".c_str(), linux::RENAME_NOREPLACE) != 0 { return 26 }
    if !eq(linux::renameat2(linux::AT_FDCWD, "h2".c_str(), linux::AT_FDCWD, "f".c_str(), linux::RENAME_NOREPLACE), linux::EEXIST) { return 27 }
    if linux::unlinkat(linux::AT_FDCWD, "h2".c_str(), 0) != 0 { return 28 }
    if linux::fchmodat(linux::AT_FDCWD, "f".c_str(), 0o644) != 0 { return 29 }
    if linux::faccessat(linux::AT_FDCWD, "f".c_str(), linux::R_OK) != 0 { return 30 }
    var fa2 = linux::faccessat2(linux::AT_FDCWD, "f".c_str(), linux::R_OK, linux::AT_EACCESS)
    if fa2 != 0 && !eq(fa2, linux::ENOSYS) { return 31 }
    if linux::fchownat(linux::AT_FDCWD, "f".c_str(), 0xffffffff, 0xffffffff, 0) != 0 { return 32 }
    if linux::utimensat(linux::AT_FDCWD, "f".c_str(), &null, 0) != 0 { return 33 }

    // directories
    var dfd = linux::openat(linux::AT_FDCWD, ".".c_str(), linux::O_RDONLY | linux::O_DIRECTORY | linux::O_CLOEXEC, 0) as i32
    if dfd < 0 { return 34 }
    var ents: [u8; 1024]
    if linux::getdents64(dfd, unsafe &ents[0], 1024) <= 0 { return 35 }
    var cwd: [c_char; 4096]
    if linux::getcwd(unsafe &cwd[0], 4096) <= 0 { return 36 }
    if linux::chdir("d".c_str()) != 0 { return 37 }
    if linux::fchdir(dfd) != 0 { return 38 }
    if linux::unlinkat(linux::AT_FDCWD, "d".c_str(), linux::AT_REMOVEDIR) != 0 { return 39 }
    var old = linux::umask(0o22)
    linux::umask(old as u32)

    // copies
    var fd2 = linux::openat(linux::AT_FDCWD, "g".c_str(), linux::O_CREAT | linux::O_RDWR | linux::O_CLOEXEC, 0o600) as i32
    var off: i64 = 0
    var cf = linux::copy_file_range(fd, unsafe &off, fd2, &null, 4, 0)
    if cf != 4 && !eq(cf, linux::EXDEV) && !eq(cf, linux::ENOSYS) { return 40 }
    off = 0
    if linux::sendfile(fd2, fd, unsafe &off, 4) != 4 { return 41 }
    linux::close(fd2)
    linux::close(dfd)
    if linux::close(fd) != 0 { return 42 }
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: host-linux, host-x86_64
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: rm -rf %t.d && mkdir %t.d && cd %t.d && %t.exe
