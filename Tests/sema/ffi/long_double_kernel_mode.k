// C's `long double` under --kernel-mode on x86-64, which has no x87 code: a use
// that takes, returns or reads one by value is P003E at the use, and a header
// that only declares some is fine. i686 and a normal build keep it.

ffi "c++" import "long_double_kernel_mode.h"

import std::ctypes

fn call() {
    var v = ld_of(3)
}

fn read() {
    var v = with_long.v
}

fn named(x: ctypes::longdouble) { }

fn beside() -> i32 {
    return with_long.n
}

fn main() -> i32 {
    return beside()
}

// KERN-NOT: error
// KERN: long_double_kernel_mode.k:10:13: error [P003E]: the 'long double' of 'ld_of' needs x87, which --kernel-mode turns off
// KERN: note [I900N]: {{.*}}build without --kernel-mode
// KERN-NOT: error
// KERN: long_double_kernel_mode.k:14:{{[0-9]+}}: error [P003E]: the 'long double' of 'v' needs x87
// KERN: long_double_kernel_mode.k:17:{{[0-9]+}}: error [P003E]: the 'long double' of 'longdouble' needs x87
// KERN-NOT: error
// HAVE-NOT: error

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-linux-musl, sysroot-i686-linux-musl
// RUN: not %kairo %s --type-check-only --target=x86_64-linux-musl --kernel-mode 2>&1 | %FileCheck %s --check-prefix=KERN
// RUN: %kairo %s --type-check-only --target=i686-linux-musl --kernel-mode 2>&1 | %FileCheck %s --check-prefix=HAVE --allow-empty
// RUN: %kairo %s --type-check-only --target=x86_64-linux-musl 2>&1 | %FileCheck %s --check-prefix=HAVE --allow-empty
