// The helpers that x86-64 --kernel-mode calls for its floats are compiled from
// compiler-rt's sources. With those nowhere the link is an error that says where
// they were looked for: a sysroot has helpers of the same names that take their
// operands in SSE registers, and the program would compare and convert wrong.
// A run that links nothing needs none.

fn less(a: f64, b: f64) -> bool {
    return a < b
}

fn main() -> i32 {
    return if (less(3.75, 4.0)) => (0) else => 1
}

// MISS-NOT: error
// MISS: error [L001E]: the soft-float helpers --kernel-mode links on x86-64 cannot be built: compiler-rt's sources are missing
// MISS-NEXT: note [I900N]: looked in {{.*}}.lib/llvm-runtimes/compiler-rt/lib/builtins and {{.*}}.share
// MISS-NEXT: note [I900N]: point KAIRO_SYSROOT_SHARE at a toolchain's share/kairo/sysroot
// MISS-NOT: error
// NONE-NOT: error

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang, sysroot-x86_64-linux-musl
// RUN: rm -rf %t.lib %t.share %t.d %t.dir %t.exe && mkdir %t.share %t.dir
// RUN: %overlay_builtins %t.lib
// RUN: not env KAIRO_SYSROOT_SHARE=%t.share %kairo_overlay --builtins-dir=%t.lib/builtin %s --target=x86_64-linux-musl --kernel-mode -o %t.exe --cache-dir %t.d 2>&1 | %FileCheck %s --check-prefix=MISS
// RUN: test ! -e %t.exe
// RUN: not env KAIRO_SYSROOT_SHARE=%t.share %kairo_overlay --builtins-dir=%t.lib/builtin %s --target=x86_64-unknown-none-elf --kernel-mode -o %t.exe --cache-dir %t.d 2>&1 | %FileCheck %s --check-prefix=MISS
// RUN: env KAIRO_SYSROOT_SHARE=%t.share %kairo_overlay --builtins-dir=%t.lib/builtin %s --target=x86_64-linux-musl --kernel-mode --type-check-only 2>&1 | %FileCheck %s --check-prefix=NONE --allow-empty
// RUN: env KAIRO_SYSROOT_SHARE=%t.share %kairo_overlay --builtins-dir=%t.lib/builtin %s --target=x86_64-linux-musl --kernel-mode -c -o %t.o --cache-dir %t.d 2>&1 | %FileCheck %s --check-prefix=NONE --allow-empty
// RUN: cd %t.dir && env KAIRO_SYSROOT_SHARE=%t.share %kairo_overlay --builtins-dir=%t.lib/builtin %s --target=x86_64-linux-musl --kernel-mode -S -o %t.dir/out.s --cache-dir %t.d 2>&1 | %FileCheck %s --check-prefix=NONE --allow-empty
// RUN: env KAIRO_SYSROOT_SHARE=%t.share %kairo_overlay --builtins-dir=%t.lib/builtin %s --target=x86_64-linux-musl -o %t.exe --cache-dir %t.d 2>&1 | %FileCheck %s --check-prefix=NONE --allow-empty
