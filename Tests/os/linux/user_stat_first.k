// Same as user_stat_layout.k with the user's header imported before os.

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

// USER: call i32 @__fxstat(
// USER: call i32 @lseek(

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.ll
// RUN: %kairo -c --target=i686-linux-gnu --emit llvm-ir -O2 -I %S %s -o %t.ll
// RUN: %FileCheck %s --check-prefix=USER --input-file=%t.ll
