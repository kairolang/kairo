// An object `ld -r` made of several holds the ABI records of each, and they
// must agree with one another before they are compared with the link's.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang, sysroot-x86_64-linux-musl, run-x86_64-linux-musl
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %clang_c --target=x86_64-linux-musl -fPIC -c %S/inputs/abi_number.c -DNUMBER=255 -DALLOC -DFN=a_fn -o %t.d/a.o
// RUN: %clang_c --target=x86_64-linux-musl -fPIC -c %S/inputs/abi_number.c -DNUMBER=254 -DALLOC -DFN=b_fn -o %t.d/b.o
// RUN: %clang_c --target=x86_64-linux-musl -fPIC -c %S/inputs/abi_number.c -DALLOC -DFN=old_fn -o %t.d/old.o
// RUN: %clang_c --target=x86_64-linux-musl -fPIC -c %S/inputs/abi_number.c -DFN=c_fn -o %t.d/c.o
// RUN: %clang_c --target=x86_64-linux-musl -r -nostdlib -fuse-ld=lld %t.d/a.o %t.d/b.o -o %t.d/two.o
// RUN: %clang_c --target=x86_64-linux-musl -r -nostdlib -fuse-ld=lld %t.d/a.o %t.d/old.o -o %t.d/part.o

// RUN: { %kairo %t.d/two.o --target=x86_64-linux-musl -o %t.d/two.exe --cache-dir %t.d/k1 2>&1 || true; } | %FileCheck %s --check-prefix=TWO
// TWO: two.o holds objects built for Kairo ABI 254 and for Kairo ABI 255; rebuild them with one compiler
// RUN: test ! -e %t.d/two.exe
// RUN: { %kairo %t.d/part.o --target=x86_64-linux-musl -o %t.d/part.exe --cache-dir %t.d/k2 2>&1 || true; } | %FileCheck %s --check-prefix=PART
// PART: part.o holds an object built by a Kairo compiler that records no ABI number and one for Kairo ABI 255; rebuild them with one compiler
// RUN: test ! -e %t.d/part.exe

// The part without a number is told from its neighbours however many allocator
// records these have: a C++ object that includes a .k has none, and neither has
// a file compiled with --global-allocator-set that sets no allocator.
// RUN: %clang_c --target=x86_64-linux-musl -fPIC -c %S/inputs/abi_number.c -DNUMBER=255 -DHOST -DFN=host_fn -o %t.d/host.o
// RUN: %clang_c --target=x86_64-linux-musl -fPIC -c %S/inputs/abi_number.c -DNUMBER=255 -DFN=set_fn -o %t.d/set.o
// RUN: %clang_c --target=x86_64-linux-musl -r -nostdlib -fuse-ld=lld %t.d/host.o %t.d/old.o -o %t.d/part.o
// RUN: { %kairo %t.d/part.o --target=x86_64-linux-musl -o %t.d/part.exe --cache-dir %t.d/k5 2>&1 || true; } | %FileCheck %s --check-prefix=PART
// RUN: %clang_c --target=x86_64-linux-musl -r -nostdlib -fuse-ld=lld %t.d/old.o %t.d/a.o %t.d/set.o -o %t.d/part.o
// RUN: { %kairo %t.d/part.o --target=x86_64-linux-musl -o %t.d/part.exe --cache-dir %t.d/k6 2>&1 || true; } | %FileCheck %s --check-prefix=PART
// RUN: test ! -e %t.d/part.exe

// Two parts of one compiler: links and runs.
// RUN: %kairo -c %s --target=x86_64-linux-musl -o %t.d/main.o --cache-dir %t.d/k3
// RUN: %kairo -c %S/inputs/other_unit.k --target=x86_64-linux-musl -o %t.d/other.o --cache-dir %t.d/k3
// RUN: %clang_c --target=x86_64-linux-musl -r -nostdlib -fuse-ld=lld %t.d/main.o %t.d/other.o %t.d/c.o -o %t.d/same.o
// RUN: %kairo %t.d/same.o --target=x86_64-linux-musl --kairo-lib -o %t.d/same.exe --cache-dir %t.d/k4
// RUN: %t.d/same.exe
