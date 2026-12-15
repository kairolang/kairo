// --kernel-mode on x86-64 emits no x87 instruction, so f80 does not exist
// there: the spelling that names one is P003E, the type, a literal's suffix and
// a limit. i686 keeps x87 under --kernel-mode, and a normal build has f80.

eval if defined!(VALUES) {
    fn values() -> i32 {
        var a = 1.5f80
        var b = f80::MAX
        return 0
    }
} else {
    fn half(x: f80) { }
}

fn main() -> i32 {
    return 0
}

// TYPES-NOT: error
// TYPES: f80_kernel_mode.k:12:16: error [P003E]: 'f80' needs x87, which --kernel-mode turns off
// TYPES: note [I900N]: the effective target is 'x86_64-{{.*}}'; with --kernel-mode its f32 and f64 are computed in integer registers
// TYPES: note [I900N]: use 'f64', or build without --kernel-mode; see --explain P003E
// VALUES-NOT: error
// VALUES-DAG: f80_kernel_mode.k:7:17: error [P003E]: 'f80' needs x87
// VALUES-DAG: f80_kernel_mode.k:8:17: error [P003E]: 'f80' needs x87
// HAVE-NOT: P003E

// --- lit wiring -----------------------------------------------------------
// REQUIRES: host-linux || (sysroot-x86_64-linux-musl && sysroot-i686-linux-musl)
// RUN: not %kairo %s --type-check-only --target=x86_64-linux-musl --kernel-mode 2>&1 | %FileCheck %s --check-prefix=TYPES
// RUN: not %kairo %s --type-check-only --target=x86_64-linux-musl --kernel-mode -DVALUES 2>&1 | %FileCheck %s --check-prefix=VALUES
// RUN: not %kairo %s --type-check-only --target=x86_64-unknown-none-elf --kernel-mode 2>&1 | %FileCheck %s --check-prefix=TYPES
// RUN: %kairo %s --type-check-only --target=i686-linux-musl --kernel-mode 2>&1 | %FileCheck %s --check-prefix=HAVE --allow-empty
// RUN: %kairo %s --type-check-only --target=i686-linux-musl --kernel-mode -DVALUES 2>&1 | %FileCheck %s --check-prefix=HAVE --allow-empty
// RUN: %kairo %s --type-check-only --target=x86_64-linux-musl -DVALUES 2>&1 | %FileCheck %s --check-prefix=HAVE --allow-empty
