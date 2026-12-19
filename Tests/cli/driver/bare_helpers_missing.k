// On a target with no C library (a machine with no OS, UEFI) the builtin
// library's u128 division and bf16 conversions are calls of compiler-rt's
// helpers, which the runtime compiles from compiler-rt's sources. With those
// nowhere the link is an error that says where they were looked for, not a
// list of undefined symbols (__udivti3, __truncsfbf2). A run that links
// nothing needs none, and the checkout's own roots link the same program.

fn main() -> i32 {
    return 3
}

// MISS-NOT: L002E
// MISS: error [L001E]: the compiler-rt helpers a {{.*}} link takes cannot be built: compiler-rt's sources are missing
// MISS-NEXT: note [I900N]: looked in {{.*}}.lib/llvm-runtimes/compiler-rt/lib/builtins and {{.*}}.share
// MISS-NEXT: note [I900N]: point KAIRO_SYSROOT_SHARE at a toolchain's share/kairo/sysroot
// MISS-NOT: error
// NONE-NOT: error

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.lib %t.share %t.d %t.exe %t.o && mkdir %t.share
// RUN: %overlay_builtins %t.lib
// RUN: not env KAIRO_SYSROOT_SHARE=%t.share %kairo_overlay --builtins-dir=%t.lib/builtin %s --target=aarch64-unknown-none-elf --image=virt -o %t.exe --cache-dir %t.d 2>&1 | %FileCheck %s --check-prefix=MISS
// RUN: test ! -e %t.exe
// RUN: not env KAIRO_SYSROOT_SHARE=%t.share %kairo_overlay --builtins-dir=%t.lib/builtin %s --target=x86_64-unknown-none-elf --image=flat -o %t.exe --cache-dir %t.d 2>&1 | %FileCheck %s --check-prefix=MISS
// RUN: test ! -e %t.exe
// RUN: env KAIRO_SYSROOT_SHARE=%t.share %kairo_overlay --builtins-dir=%t.lib/builtin %s --target=aarch64-unknown-none-elf --type-check-only 2>&1 | %FileCheck %s --check-prefix=NONE --allow-empty
// RUN: env KAIRO_SYSROOT_SHARE=%t.share %kairo_overlay --builtins-dir=%t.lib/builtin %s --target=aarch64-unknown-none-elf --image=virt -c -o %t.o --cache-dir %t.d 2>&1 | %FileCheck %s --check-prefix=NONE --allow-empty
// RUN: %kairo %s --target=aarch64-unknown-none-elf --image=virt -o %t.exe 2>&1 | %FileCheck %s --check-prefix=NONE --allow-empty
// RUN: rm -f %t.exe
// RUN: %kairo %s --target=x86_64-unknown-none-elf --image=flat -o %t.exe 2>&1 | %FileCheck %s --check-prefix=NONE --allow-empty
