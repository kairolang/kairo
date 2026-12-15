// A build that links no C library, on a target whose runtime supplies none
// of its functions, compiles Kairo code with -fno-builtin: a loop that
// counts bytes stays a loop at -O2 instead of becoming a call to strlen,
// which nothing would link. The clang word -fno-builtin asks the same of a
// hosted build. A bare-metal target's runtime defines strlen, so there the
// call may still be formed, and the hosted control shows the loop is one
// clang turns into strlen.

@export("count_bytes")
fn count_bytes(p: *const u8) -> usize {
    var n: usize = 0
    while unsafe (p[n]) != 0 {
        n += 1
    }

    return n
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-linux-musl
// RUN: rm -f %t.ctl.ll %t.fs.ll %t.ndl.ll %t.nb.ll %t.bare.ll %t.mips.ll
// RUN: %kairo %s --target=x86_64-linux-musl -O2 --emit llvm-ir -c -o %t.ctl.ll
// RUN: %FileCheck %s --check-prefix=LIBC < %t.ctl.ll
// RUN: %kairo %s --freestanding --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --target=x86_64-linux-musl -O2 --emit llvm-ir -c -o %t.fs.ll
// RUN: %FileCheck %s --check-prefix=NOLIBC --implicit-check-not=@strlen < %t.fs.ll
// RUN: %kairo %s --no-default-libs --target=x86_64-linux-musl -O2 --emit llvm-ir -c -o %t.ndl.ll
// RUN: %FileCheck %s --check-prefix=NOLIBC --implicit-check-not=@strlen < %t.ndl.ll
// RUN: %kairo %s --cxx-flags=-fno-builtin --target=x86_64-linux-musl -O2 --emit llvm-ir -c -o %t.nb.ll
// RUN: %FileCheck %s --check-prefix=NOLIBC --implicit-check-not=@strlen < %t.nb.ll
// RUN: %kairo %s --freestanding --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --target=x86_64-unknown-none-elf -O2 --emit llvm-ir -c -o %t.bare.ll
// RUN: %FileCheck %s --check-prefix=LIBC < %t.bare.ll
// RUN: %if sysroot-mips-linux-musl %{ %kairo %s --freestanding --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --target=mips-linux-musl -O2 --emit llvm-ir -c -o %t.mips.ll %}
// RUN: %if sysroot-mips-linux-musl %{ %FileCheck %s --check-prefix=NOLIBC --implicit-check-not=@strlen < %t.mips.ll %}
// LIBC: call {{.*}}@strlen(
// NOLIBC: define {{.*}}@count_bytes(
