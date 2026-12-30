// A member's name in a static library is any bytes: here Shift-JIS, which is not
// UTF-8. A link reads such a library, and a message gives the name as it is.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang, llvm-ar, sysroot-x86_64-linux-musl, run-x86_64-linux-musl
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %clang_c --target=x86_64-linux-musl -fPIC -c %S/inputs/abi_number.c -DFN=c_fn -o %t.d/NAME.o
// RUN: %llvm-ar rcs %t.d/libc_code.a %t.d/NAME.o
// RUN: %clang_c --target=x86_64-linux-musl -fPIC -c %S/inputs/abi_number.c -DALLOC -DFN=old_fn -o %t.d/NAME.o
// RUN: %llvm-ar rcs %t.d/libold.a %t.d/NAME.o
// RUN: python3 %S/inputs/rename_member.py %t.d/libc_code.a %t.d/libold.a
// RUN: %kairo %s --target=x86_64-linux-musl %t.d/libc_code.a -o %t.d/a.exe --cache-dir %t.d/k
// RUN: %t.d/a.exe
// RUN: { %kairo %s --target=x86_64-linux-musl %t.d/libold.a --linker-arg=--undefined=old_fn -o %t.d/old.exe --cache-dir %t.d/k 2>&1 || true; } | %FileCheck %s
// CHECK: error [L008E]: {{[^ ]*}}libold.a({{.*}}.o) was built by a Kairo compiler that records no ABI number
// RUN: test ! -e %t.d/old.exe
