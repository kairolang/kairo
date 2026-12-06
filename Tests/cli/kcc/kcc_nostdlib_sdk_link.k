// `-shared -nostdlib` on a C object reads nothing from the SDK: a --macos-sdk
// that holds no usr/lib is no error, as an empty --sysroot is none for an ELF
// link (kcc_nostdlib_c_link.k). A link that does read from the SDK still
// reports it.
fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, sysroot-arm64-macosx
// RUN: rm -rf %t.d && mkdir -p %t.d/empty
// RUN: printf 'int f(void) { return 1; }\n' > %t.d/c.c
// RUN: %kcc --target=arm64-apple-macosx -c %t.d/c.c -o %t.d/c.o
// RUN: %kcc --target=arm64-apple-macosx -Xkairo --macos-sdk=%t.d/empty -shared -nostdlib %t.d/c.o -o %t.d/c.dylib
// RUN: test -f %t.d/c.dylib
// RUN: not %kcc --target=arm64-apple-macosx -Xkairo --macos-sdk=%t.d/empty -shared %t.d/c.o -o %t.d/d.dylib 2>&1 | %FileCheck %s
// CHECK: is not an SDK: it has no usr/lib
