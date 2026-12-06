// A user's own <sys/stat.h> keeps the libc layout it has without os: importing
// os must not define _FILE_OFFSET_BITS for it. On 32-bit glibc the user's
// off_t stays 4 bytes and its struct stat 88, its calls stay fstat and lseek,
// while os binds the 64-bit names. Both import orders.

// REQUIRES: sysroot-i686-linux-gnu
ffi "c++" import "user_stat.hh" as u

eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
    import os::posix::types as posix_types
}

fn main() -> i32 {
    assert static sizeof(u::user_off_t) == 4, "user off_t"
    assert static sizeof(u::user_ino_t) == 4, "user ino_t"
    assert static sizeof(u::user_stat) == 88, "user struct stat"
    assert static sizeof(posix_types::Stat) == 96, "os Stat"
    var st: u::user_stat
    var r                = unsafe u::fstat(0, unsafe &st)
    var o                = unsafe u::lseek(0, 0, 0)
    return r + (o as i32)
}

// OSFIRST: call i32 @__fxstat(
// OSFIRST: call i32 @lseek(

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.ll
// RUN: %kairo -c --target=i686-linux-gnu --emit llvm-ir -O2 -I %S %s -o %t.ll
// RUN: %FileCheck %s --check-prefix=OSFIRST --input-file=%t.ll
