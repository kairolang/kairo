// Wrappers whose machine code shows each sys hot path on its own: every
// `sys_<op>` calls one generated sys function, every `os_<op>` the os call it
// makes. check_shape.py compares the two: the sys side may add the success
// test, its branch and the moves around a retry, and every other call it
// makes must go to a cold function.

eval if defined!(__linux__) {
    import os::linux::sys as linux_sys
    import os::posix::libc as posix_libc
    import os::posix::misc as posix_misc
    import os::posix::socket as posix_socket
    import os::posix::types as posix_types
}

import sys::error::*
import sys::handle
import sys::handle::RawHandle
import sys::mem
import sys::net
import sys::time

@no_inline
pub fn sys_read(h: RawHandle, @inout buf: [u8;]) panic(FsError!) -> usize {
    return handle::read(h, &buf)
}

@no_inline
pub fn os_read(h: RawHandle, @inout buf: [u8;]) -> usize {
    return unsafe linux_sys::read(
        h.value as i32,
        unsafe (buf.data() as unsafe *void),
        buf.size(),
    ) as usize
}

@no_inline
pub fn sys_write(h: RawHandle, bytes: [const u8;]) panic(FsError!) -> usize {
    return handle::write(h, bytes)
}

@no_inline
pub fn os_write(h: RawHandle, bytes: [const u8;]) -> usize {
    return unsafe linux_sys::write(
        h.value as i32,
        unsafe (bytes.data() as unsafe *const void),
        bytes.size(),
    ) as usize
}

@no_inline
pub fn sys_monotonic_ns() -> u64 {
    return time::monotonic_ns()
}

@no_inline
pub fn os_monotonic_ns() -> u64 {
    var ts: posix_types::Timespec
    unsafe posix_libc::clock_gettime(posix_misc::CLOCK_MONOTONIC, unsafe &ts)
    return (ts.tv_sec * 1000000000 + ts.tv_nsec) as u64
}

@no_inline
pub fn sys_map(size: usize) panic(MemError!) -> usize {
    return mem::map(size)
}

@no_inline
pub fn os_map(size: usize) -> usize {
    return unsafe linux_sys::mmap(
        &null,
        size,
        posix_misc::PROT_READ | posix_misc::PROT_WRITE,
        posix_misc::MAP_PRIVATE | posix_misc::MAP_ANONYMOUS,
        -1,
        0,
    ) as usize
}

@no_inline
pub fn sys_send(h: RawHandle, bytes: [const u8;]) panic(NetError!) -> usize {
    return net::send(h, bytes)
}

@no_inline
pub fn os_send(h: RawHandle, bytes: [const u8;]) -> usize {
    return unsafe linux_sys::sendto(
        h.value as i32,
        unsafe (bytes.data() as unsafe *const void),
        bytes.size(),
        posix_socket::MSG_NOSIGNAL,
        &null,
        0,
    ) as usize
}

@no_inline
pub fn sys_recv(h: RawHandle, @inout buf: [u8;]) panic(NetError!) -> usize {
    return net::recv(h, &buf)
}

@no_inline
pub fn os_recv(h: RawHandle, @inout buf: [u8;]) -> usize {
    return unsafe linux_sys::recvfrom(
        h.value as i32,
        unsafe (buf.data() as unsafe *void),
        buf.size(),
        0,
        &null,
        &null,
    ) as usize
}

fn main() -> i32 {
    return 0
}
