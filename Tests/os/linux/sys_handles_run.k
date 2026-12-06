// Handles, memory and pipes through os::linux on the host: each
// check returns its own exit code, and each group has an error path.

import os::*
fn handles() -> i32 {
    if linux::close(-1) != -(linux::EBADF as isize) { return 10 }
    var fds: [i32; 2]
    if linux::pipe2(unsafe &fds[0], linux::O_CLOEXEC) != 0 { return 11 }
    var d = linux::dup3(fds[0], 100, linux::O_CLOEXEC)
    if d != 100 { return 12 }
    if linux::fcntl(100, linux::F_GETFD, 0) != linux::FD_CLOEXEC as isize { return 13 }
    var d2 = linux::fcntl(100, linux::F_DUPFD_CLOEXEC, 200)
    if d2 < 200 { return 14 }
    if linux::dup3(100, 100, 0) != -(linux::EINVAL as isize) { return 15 }
    var w = linux::write(fds[1], unsafe ("abc".data() as unsafe *const u8), 3)
    if w != 3 { return 16 }
    var avail: i32 = 0
    if linux::ioctl(fds[0], linux::FIONREAD, unsafe (unsafe &avail as usize)) != 0 { return 17 }
    if avail != 3 { return 18 }
    var cr = linux::close_range(100, 100, 0)
    if cr != 0 && cr != -(linux::ENOSYS as isize) { return 19 }
    if linux::fcntl(100, linux::F_GETFD, 0) != -(linux::EBADF as isize) && cr == 0 { return 20 }
    linux::close(d2 as i32)
    linux::close(fds[0])
    linux::close(fds[1])
    return 0
}

fn memory() -> i32 {
    var page: usize = 4096
    var a = linux::mmap(&null, 2 * page, linux::PROT_READ | linux::PROT_WRITE, linux::MAP_PRIVATE | linux::MAP_ANONYMOUS, -1, 0)
    if a < 0 && a > -4096 { return 30 }
    var unsafe *p = unsafe (a as usize as unsafe *u8)
    unsafe { *p = 7 }
    if linux::mprotect(unsafe (p as unsafe *void), 2 * page, linux::PROT_READ) != 0 { return 31 }
    if linux::madvise(unsafe (p as unsafe *void), page, linux::MADV_DONTNEED) != 0 { return 32 }
    if unsafe (*p) != 0 { return 33 }
    var b = linux::mremap(unsafe (p as unsafe *void), 2 * page, 4 * page, linux::MREMAP_MAYMOVE, &null)
    if b < 0 && b > -4096 { return 34 }
    var unsafe *q = unsafe (b as usize as unsafe *void)
    if linux::munmap(q, 4 * page) != 0 { return 35 }
    var unsafe *odd = unsafe ((b + 1) as usize as unsafe *void)
    if linux::munmap(odd, page) != -(linux::EINVAL as isize) { return 36 }
    if linux::mmap(&null, page, linux::PROT_READ, linux::MAP_PRIVATE | linux::MAP_ANONYMOUS, -1, 12) != -(linux::EINVAL as isize) { return 37 }
    return 0
}

fn pipes() -> i32 {
    var fds: [i32; 2]
    if linux::pipe2(unsafe &fds[0], linux::O_NONBLOCK) != 0 { return 50 }
    var buf: [u8; 8]
    if linux::read(fds[0], unsafe &buf[0], 8) != -(linux::EAGAIN as isize) { return 51 }
    if linux::write(fds[1], unsafe ("xy".data() as unsafe *const u8), 2) != 2 { return 52 }
    if linux::read(fds[0], unsafe &buf[0], 8) != 2 { return 53 }
    if buf[0] != 120 || buf[1] != 121 { return 54 }
    if linux::pipe2(unsafe &fds[0], -1) != -(linux::EINVAL as isize) { return 55 }
    linux::close(fds[0])
    linux::close(fds[1])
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
