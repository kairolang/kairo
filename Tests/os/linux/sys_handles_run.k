// Handles, memory and pipes through os::linux on the host: each
// check returns its own exit code, and each group has an error path.

eval if defined!(__linux__) {
    import os::linux::misc as linux_misc
    import os::linux::sys as linux_sys
}
eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
    import os::posix::errno as posix_errno
    import os::posix::fcntl as posix_fcntl
    import os::posix::misc as posix_misc
}
fn handles() -> i32 {
    if unsafe linux_sys::close(-1) != -(posix_errno::EBADF as isize) { return 10 }
    var fds: [i32; 2]
    if unsafe linux_sys::pipe2(unsafe &fds[0], posix_fcntl::O_CLOEXEC) != 0 { return 11 }
    var d = unsafe linux_sys::dup3(fds[0], 100, posix_fcntl::O_CLOEXEC)
    if d != 100 { return 12 }
    if unsafe linux_sys::fcntl(100, posix_fcntl::F_GETFD, 0) != posix_fcntl::FD_CLOEXEC as isize { return 13 }
    var d2 = unsafe linux_sys::fcntl(100, posix_fcntl::F_DUPFD_CLOEXEC, 200)
    if d2 < 200 { return 14 }
    if unsafe linux_sys::dup3(100, 100, 0) != -(posix_errno::EINVAL as isize) { return 15 }
    var w = unsafe linux_sys::write(fds[1], unsafe ("abc".data() as unsafe *const u8), 3)
    if w != 3 { return 16 }
    var avail: i32 = 0
    if unsafe linux_sys::ioctl(fds[0], posix_misc::FIONREAD, unsafe (unsafe &avail as usize)) != 0 { return 17 }
    if avail != 3 { return 18 }
    var cr = unsafe linux_sys::close_range(100, 100, 0)
    if cr != 0 && cr != -(posix_errno::ENOSYS as isize) { return 19 }
    if unsafe linux_sys::fcntl(100, posix_fcntl::F_GETFD, 0) != -(posix_errno::EBADF as isize) && cr == 0 { return 20 }
    unsafe linux_sys::close(d2 as i32)
    unsafe linux_sys::close(fds[0])
    unsafe linux_sys::close(fds[1])
    return 0
}

fn memory() -> i32 {
    var page: usize = 4096
    var a = unsafe linux_sys::mmap(&null, 2 * page, posix_misc::PROT_READ | posix_misc::PROT_WRITE, posix_misc::MAP_PRIVATE | posix_misc::MAP_ANONYMOUS, -1, 0)
    if a < 0 && a > -4096 { return 30 }
    var unsafe *p = unsafe (a as usize as unsafe *u8)
    unsafe { *p = 7 }
    if unsafe linux_sys::mprotect(unsafe (p as unsafe *void), 2 * page, posix_misc::PROT_READ) != 0 { return 31 }
    if unsafe linux_sys::madvise(unsafe (p as unsafe *void), page, posix_misc::MADV_DONTNEED) != 0 { return 32 }
    if unsafe (*p) != 0 { return 33 }
    var b = unsafe linux_sys::mremap(unsafe (p as unsafe *void), 2 * page, 4 * page, linux_misc::MREMAP_MAYMOVE, &null)
    if b < 0 && b > -4096 { return 34 }
    var unsafe *q = unsafe (b as usize as unsafe *void)
    if unsafe linux_sys::munmap(q, 4 * page) != 0 { return 35 }
    var unsafe *odd = unsafe ((b + 1) as usize as unsafe *void)
    if unsafe linux_sys::munmap(odd, page) != -(posix_errno::EINVAL as isize) { return 36 }
    if unsafe linux_sys::mmap(&null, page, posix_misc::PROT_READ, posix_misc::MAP_PRIVATE | posix_misc::MAP_ANONYMOUS, -1, 12) != -(posix_errno::EINVAL as isize) { return 37 }
    return 0
}

fn pipes() -> i32 {
    var fds: [i32; 2]
    if unsafe linux_sys::pipe2(unsafe &fds[0], posix_fcntl::O_NONBLOCK) != 0 { return 50 }
    var buf: [u8; 8]
    if unsafe linux_sys::read(fds[0], unsafe &buf[0], 8) != -(posix_errno::EAGAIN as isize) { return 51 }
    if unsafe linux_sys::write(fds[1], unsafe ("xy".data() as unsafe *const u8), 2) != 2 { return 52 }
    if unsafe linux_sys::read(fds[0], unsafe &buf[0], 8) != 2 { return 53 }
    if buf[0] != 120 || buf[1] != 121 { return 54 }
    if unsafe linux_sys::pipe2(unsafe &fds[0], -1) != -(posix_errno::EINVAL as isize) { return 55 }
    unsafe linux_sys::close(fds[0])
    unsafe linux_sys::close(fds[1])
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
