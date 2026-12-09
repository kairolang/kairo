// sys::simd and sys::text's kernels type-check on every sys target: each
// level's copies on x86-64 and aarch64 (built, or dispatched to), the
// stand-ins elsewhere, WebAssembly with and without simd128 (selected at
// compile time only), and the bare machine; UEFI in type_check_uefi.k.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-x86_64-linux-musl, sysroot-x86_64-linux-gnu, sysroot-aarch64-linux-musl
// REQUIRES: sysroot-riscv64-linux-musl, sysroot-x86_64-freebsd, sysroot-x86_64-netbsd
// REQUIRES: sysroot-x86_64-windows-gnu, sysroot-x86_64-windows-msvc, sysroot-arm64-macosx
// REQUIRES: sysroot-x86_64-macosx, sysroot-wasm32-wasi
// RUN: rm -rf %t.sys
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --type-check-only --sys-dir %t.sys --target x86_64-linux-musl --mcpu=x86-64 %S/lib/use_simd.k 2>&1 | %FileCheck --allow-empty %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target x86_64-linux-musl --mcpu=x86-64-v3 --cpu-dispatch=static %S/lib/use_simd.k 2>&1 | %FileCheck --allow-empty %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target x86_64-linux-musl --mcpu=x86-64-v4 %S/lib/use_simd.k 2>&1 | %FileCheck --allow-empty %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target x86_64-linux-gnu %S/lib/use_simd.k 2>&1 | %FileCheck --allow-empty %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target aarch64-linux-musl %S/lib/use_simd.k 2>&1 | %FileCheck --allow-empty %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target riscv64-linux-musl %S/lib/use_simd.k 2>&1 | %FileCheck --allow-empty %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target x86_64-unknown-freebsd %S/lib/use_simd.k 2>&1 | %FileCheck --allow-empty %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target x86_64-unknown-netbsd %S/lib/use_simd.k 2>&1 | %FileCheck --allow-empty %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target x86_64-windows-gnu %S/lib/use_simd.k 2>&1 | %FileCheck --allow-empty %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target x86_64-windows-msvc %S/lib/use_simd.k 2>&1 | %FileCheck --allow-empty %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target arm64-apple-macosx11.0 %S/lib/use_simd.k 2>&1 | %FileCheck --allow-empty %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target x86_64-apple-macosx10.15 %S/lib/use_simd.k 2>&1 | %FileCheck --allow-empty %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target wasm32-wasi %S/lib/use_simd.k 2>&1 | %FileCheck --allow-empty %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target wasm32-wasi --mfeatures=+simd128 %S/lib/use_simd.k 2>&1 | %FileCheck --allow-empty %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target x86_64-unknown-none-elf -A SC392 %S/lib/use_simd.k 2>&1 | %FileCheck --allow-empty %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target i686-unknown-none-elf -A SC392 %S/lib/use_simd.k 2>&1 | %FileCheck --allow-empty %s
// CHECK-NOT: {{error|warning}}
