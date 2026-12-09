// On a kernel with no getrandom (before 3.17; Linux 3.2 and aarch64 3.7 are
// the floors) sys::rand reads /dev/urandom, which answers before the pool is
// seeded. The first fallback read waits until /dev/random is readable
// (poll), once for the process; the second fill reads /dev/urandom alone.
// strace makes this kernel's getrandom answer ENOSYS and records the calls.

import sys::rand

fn main() -> i32 {
    var raw: [u8; 32]
    var a: [u8;] = raw[0..32]
    for var i: usize = 0; i < 32; ++i { a[i] = 0 }
    rand::fill(&a)
    var seen: u8 = 0
    for var i: usize = 0; i < 32; ++i { seen = seen | a[i] }
    if seen == 0 { return 1 }
    rand::fill(&a)
    return 0
}

// CHECK: getrandom({{.*}}) = -1 ENOSYS {{.*}}(INJECTED)
// CHECK-NOT: /dev/urandom
// CHECK: openat(AT_FDCWD, "/dev/random", O_RDONLY|O_CLOEXEC) = [[FD:[0-9]+]]
// CHECK: ppoll([{fd=[[FD]], events=POLLIN{{.*}}}], 1, NULL, NULL, 8)
// CHECK: close([[FD]])
// CHECK: openat(AT_FDCWD, "/dev/urandom", O_RDONLY|O_CLOEXEC) = {{[0-9]+}}
// CHECK: read(
// CHECK: close(
// the second fill waits for nothing: no second look at /dev/random
// CHECK: openat(AT_FDCWD, "/dev/urandom"
// CHECK-NOT: /dev/random
// CHECK-NOT: ppoll

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, host-linux, strace
// RUN: rm -rf %t.sys %t.exe %t.trace
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %s -o %t.exe
// RUN: %strace -f -e trace=getrandom,openat,ppoll,read,close -e inject=getrandom:error=ENOSYS -o %t.trace %t.exe
// RUN: %FileCheck %s < %t.trace
