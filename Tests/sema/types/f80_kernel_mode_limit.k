// A limit of f80 under --kernel-mode on x86-64, which emits no x87 instruction,
// is P003E, as the type and a literal are (f80_kernel_mode.k). It is refused
// before types are resolved, which ends the compile, so it has a file of its
// own. i686 keeps x87 under --kernel-mode, and a normal build has f80.

fn main() -> i32 {
    var a = f80::MAX
    return 0
}

// CHECK-NOT: error
// CHECK: f80_kernel_mode_limit.k:7:13: error [P003E]: 'f80' needs x87, which --kernel-mode turns off
// HAVE-NOT: P003E

// --- lit wiring -----------------------------------------------------------
// REQUIRES: host-linux || (sysroot-x86_64-linux-musl && sysroot-i686-linux-musl)
// RUN: not %kairo %s --type-check-only --target=x86_64-linux-musl --kernel-mode 2>&1 | %FileCheck %s
// RUN: %kairo %s --type-check-only --target=i686-linux-musl --kernel-mode 2>&1 | %FileCheck %s --check-prefix=HAVE --allow-empty
// RUN: %kairo %s --type-check-only --target=x86_64-linux-musl 2>&1 | %FileCheck %s --check-prefix=HAVE --allow-empty
