// Handles, memory and pipes through std::os::linux::sys on the host: each
// check returns its own exit code, and each group has an error path.

import std::os::linux::sys as k

fn handles() -> i32 {
    if k::close(-1) != -(k::EBADF as isize) { return 10 }
    var fds: [i32; 2]
    if k::pipe2(unsafe &fds[0], k::O_CLOEXEC) != 0 { return 11 }
    var d = k::dup3(fds[0], 100, k::O_CLOEXEC)
    if d != 100 { return 12 }
    if k::fcntl(100, k::F_GETFD, 0) != k::FD_CLOEXEC as isize { return 13 }
    var d2 = k::fcntl(100, k::F_DUPFD_CLOEXEC, 200)
    if d2 < 200 { return 14 }
    if k::dup3(100, 100, 0) != -(k::EINVAL as isize) { return 15 }
    var w = k::write(fds[1], unsafe ("abc".data() as unsafe *const u8), 3)
    if w != 3 { return 16 }
    var avail: i32 = 0
    if k::ioctl(fds[0], k::FIONREAD, unsafe (unsafe &avail as usize)) != 0 { return 17 }
    if avail != 3 { return 18 }
    var cr = k::close_range(100, 100, 0)
    if cr != 0 && cr != -(k::ENOSYS as isize) { return 19 }
    if k::fcntl(100, k::F_GETFD, 0) != -(k::EBADF as isize) && cr == 0 { return 20 }
    k::close(d2 as i32)
    k::close(fds[0])
    k::close(fds[1])
    return 0
}

fn memory() -> i32 {
    var page: usize = 4096
    var a = k::mmap(&null, 2 * page, k::PROT_READ | k::PROT_WRITE, k::MAP_PRIVATE | k::MAP_ANONYMOUS, -1, 0)
    if a < 0 && a > -4096 { return 30 }
    var unsafe *p = unsafe (a as usize as unsafe *u8)
    unsafe { *p = 7 }
    if k::mprotect(unsafe (p as unsafe *void), 2 * page, k::PROT_READ) != 0 { return 31 }
    if k::madvise(unsafe (p as unsafe *void), page, k::MADV_DONTNEED) != 0 { return 32 }
    if unsafe (*p) != 0 { return 33 }
    var b = k::mremap(unsafe (p as unsafe *void), 2 * page, 4 * page, k::MREMAP_MAYMOVE, &null)
    if b < 0 && b > -4096 { return 34 }
    var unsafe *q = unsafe (b as usize as unsafe *void)
    if k::munmap(q, 4 * page) != 0 { return 35 }
    var unsafe *odd = unsafe ((b + 1) as usize as unsafe *void)
    if k::munmap(odd, page) != -(k::EINVAL as isize) { return 36 }
    if k::mmap(&null, page, k::PROT_READ, k::MAP_PRIVATE | k::MAP_ANONYMOUS, -1, 12) != -(k::EINVAL as isize) { return 37 }
    return 0
}

fn pipes() -> i32 {
    var fds: [i32; 2]
    if k::pipe2(unsafe &fds[0], k::O_NONBLOCK) != 0 { return 50 }
    var buf: [u8; 8]
    if k::read(fds[0], unsafe &buf[0], 8) != -(k::EAGAIN as isize) { return 51 }
    if k::write(fds[1], unsafe ("xy".data() as unsafe *const u8), 2) != 2 { return 52 }
    if k::read(fds[0], unsafe &buf[0], 8) != 2 { return 53 }
    if buf[0] != 120 || buf[1] != 121 { return 54 }
    if k::pipe2(unsafe &fds[0], -1) != -(k::EINVAL as isize) { return 55 }
    k::close(fds[0])
    k::close(fds[1])
    return 0
}

fn main() -> i32 {
    var r = handles()
    if r != 0 { return r }
    r = memory()
    if r != 0 { return r }
    return pipes()
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: host-linux, host-x86_64
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe
