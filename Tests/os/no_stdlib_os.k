// os is built on builtin alone: with std and sys taken out of the build,
// a program imports os and calls the kernel through it. The C types os
// declares its interfaces with are builtin's (builtin::ctypes).

eval if defined!(__linux__) {
    import os::linux::sys as linux_sys
}
eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
    import os::posix::libc as posix_libc
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo %s --type-check-only --no-syslib --no-stdlib 2>&1 \
// RUN:   | %FileCheck %s --allow-empty --implicit-check-not=error --implicit-check-not=warning
// CHECK-NOT: {{.}}
