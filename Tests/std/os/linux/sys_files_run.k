// Files through std::os::linux::sys on the host, in the current directory
// (the test runs in a fresh one): each check returns its own exit code.

import std::os::linux::sys as k
import std::ctypes::c_char

fn eq(a: isize, e: i32) -> bool { return a == -(e as isize) }

fn main() -> i32 {
    var big: i64 = 5 << 30
    var fd = k::openat(k::AT_FDCWD, "f".c_str(), k::O_CREAT | k::O_RDWR | k::O_CLOEXEC, 0o600) as i32
    if fd < 0 { return 1 }
    if !eq(k::openat(k::AT_FDCWD, "missing".c_str(), k::O_RDONLY, 0), k::ENOENT) { return 2 }

    // 64-bit offsets: a sparse file past 4 GiB
    if k::pwrite64(fd, unsafe ("hello".data() as unsafe *const u8), 5, big) != 5 { return 3 }
    var buf: [u8; 16]
    if k::pread64(fd, unsafe &buf[0], 5, big) != 5 { return 4 }
    if buf[0] != 104 || buf[4] != 111 { return 5 }
    if k::lseek(fd, 0, k::SEEK_END) != big + 5 { return 6 }
    var st: k::Statx
    if k::statx(fd, "".c_str(), k::AT_EMPTY_PATH, k::STATX_SIZE, unsafe &st) != 0 { return 7 }
    if st.stx_size != (big + 5) as u64 { return 8 }
    if k::ftruncate(fd, 100) != 0 { return 9 }
    if k::statx(k::AT_FDCWD, "f".c_str(), 0, k::STATX_SIZE, unsafe &st) != 0 { return 10 }
    if st.stx_size != 100 { return 11 }
    var fa = k::fallocate(fd, 0, 0, 8192)
    if fa != 0 && !eq(fa, k::EOPNOTSUPP) { return 12 }
    if k::fsync(fd) != 0 || k::fdatasync(fd) != 0 { return 13 }

    // vectored I/O
    var iov: k::IoVec
    iov.iov_base = unsafe (unsafe &buf[0] as unsafe *void)
    iov.iov_len = 4
    if k::lseek(fd, 0, k::SEEK_SET) != 0 { return 14 }
    if k::writev(fd, unsafe &iov, 1) != 4 { return 15 }
    if k::preadv2(fd, unsafe &iov, 1, 0, 0) != 4 { return 16 }
    if k::lseek(fd, 0, k::SEEK_SET) != 0 { return 17 }
    if k::readv(fd, unsafe &iov, 1) != 4 { return 18 }
    if k::pwritev2(fd, unsafe &iov, 1, 8, 0) != 4 { return 19 }
    if k::flock(fd, k::LOCK_EX | k::LOCK_NB) != 0 { return 20 }

    // names
    if k::mkdirat(k::AT_FDCWD, "d".c_str(), 0o700) != 0 { return 21 }
    if !eq(k::mkdirat(k::AT_FDCWD, "d".c_str(), 0o700), k::EEXIST) { return 22 }
    if k::symlinkat("f".c_str(), k::AT_FDCWD, "l".c_str()) != 0 { return 23 }
    var link: [c_char; 8]
    if k::readlinkat(k::AT_FDCWD, "l".c_str(), unsafe &link[0], 8) != 1 { return 24 }
    if k::linkat(k::AT_FDCWD, "f".c_str(), k::AT_FDCWD, "h".c_str(), 0) != 0 { return 25 }
    if k::renameat2(k::AT_FDCWD, "h".c_str(), k::AT_FDCWD, "h2".c_str(), k::RENAME_NOREPLACE) != 0 { return 26 }
    if !eq(k::renameat2(k::AT_FDCWD, "h2".c_str(), k::AT_FDCWD, "f".c_str(), k::RENAME_NOREPLACE), k::EEXIST) { return 27 }
    if k::unlinkat(k::AT_FDCWD, "h2".c_str(), 0) != 0 { return 28 }
    if k::fchmodat(k::AT_FDCWD, "f".c_str(), 0o644) != 0 { return 29 }
    if k::faccessat(k::AT_FDCWD, "f".c_str(), k::R_OK) != 0 { return 30 }
    var fa2 = k::faccessat2(k::AT_FDCWD, "f".c_str(), k::R_OK, k::AT_EACCESS)
    if fa2 != 0 && !eq(fa2, k::ENOSYS) { return 31 }
    if k::fchownat(k::AT_FDCWD, "f".c_str(), 0xffffffff, 0xffffffff, 0) != 0 { return 32 }
    if k::utimensat(k::AT_FDCWD, "f".c_str(), &null, 0) != 0 { return 33 }

    // directories
    var dfd = k::openat(k::AT_FDCWD, ".".c_str(), k::O_RDONLY | k::O_DIRECTORY | k::O_CLOEXEC, 0) as i32
    if dfd < 0 { return 34 }
    var ents: [u8; 1024]
    if k::getdents64(dfd, unsafe &ents[0], 1024) <= 0 { return 35 }
    var cwd: [c_char; 4096]
    if k::getcwd(unsafe &cwd[0], 4096) <= 0 { return 36 }
    if k::chdir("d".c_str()) != 0 { return 37 }
    if k::fchdir(dfd) != 0 { return 38 }
    if k::unlinkat(k::AT_FDCWD, "d".c_str(), k::AT_REMOVEDIR) != 0 { return 39 }
    var old = k::umask(0o22)
    k::umask(old as u32)

    // copies
    var fd2 = k::openat(k::AT_FDCWD, "g".c_str(), k::O_CREAT | k::O_RDWR | k::O_CLOEXEC, 0o600) as i32
    var off: i64 = 0
    var cf = k::copy_file_range(fd, unsafe &off, fd2, &null, 4, 0)
    if cf != 4 && !eq(cf, k::EXDEV) && !eq(cf, k::ENOSYS) { return 40 }
    off = 0
    if k::sendfile(fd2, fd, unsafe &off, 4) != 4 { return 41 }
    k::close(fd2)
    k::close(dfd)
    if k::close(fd) != 0 { return 42 }
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: host-linux, host-x86_64
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: rm -rf %t.d && mkdir %t.d && cd %t.d && %t.exe
