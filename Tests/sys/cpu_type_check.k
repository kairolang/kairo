// sys::cpu and the os::arch families it reads type-check on every hosted target, on
// aarch64 and riscv64 Linux, and on wasm, where only the build's own features are known.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-x86_64-linux-musl, sysroot-x86_64-linux-gnu, sysroot-aarch64-linux-musl
// REQUIRES: sysroot-riscv64-linux-musl, sysroot-x86_64-freebsd, sysroot-x86_64-netbsd
// REQUIRES: sysroot-x86_64-windows-gnu, sysroot-x86_64-windows-msvc, sysroot-arm64-macosx
// REQUIRES: sysroot-x86_64-macosx, sysroot-wasm32-wasi
// RUN: rm -rf %t.sys
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --type-check-only --sys-dir %t.sys --target x86_64-linux-musl %S/cpu_lib/use_cpu.k 2>&1 | %FileCheck --allow-empty %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target x86_64-linux-gnu %S/cpu_lib/use_cpu.k 2>&1 | %FileCheck --allow-empty %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target aarch64-linux-musl %S/cpu_lib/use_cpu.k 2>&1 | %FileCheck --allow-empty %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target riscv64-linux-musl %S/cpu_lib/use_cpu.k 2>&1 | %FileCheck --allow-empty %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target x86_64-unknown-freebsd %S/cpu_lib/use_cpu.k 2>&1 | %FileCheck --allow-empty %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target x86_64-unknown-netbsd %S/cpu_lib/use_cpu.k 2>&1 | %FileCheck --allow-empty %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target x86_64-windows-gnu %S/cpu_lib/use_cpu.k 2>&1 | %FileCheck --allow-empty %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target x86_64-windows-msvc %S/cpu_lib/use_cpu.k 2>&1 | %FileCheck --allow-empty %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target arm64-apple-macosx11.0 %S/cpu_lib/use_cpu.k 2>&1 | %FileCheck --allow-empty %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target x86_64-apple-macosx10.15 %S/cpu_lib/use_cpu.k 2>&1 | %FileCheck --allow-empty %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target wasm32-wasi %S/cpu_lib/use_cpu.k 2>&1 | %FileCheck --allow-empty %s
// CHECK-NOT: error
// CHECK-NOT: warning
