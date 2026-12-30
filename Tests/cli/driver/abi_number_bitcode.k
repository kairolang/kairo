// kld reads the Kairo ABI number of a bitcode object, full or thin, as it
// reads a native one's.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %clangxx -flto -x c -c %S/inputs/abi_number.c -DNUMBER=255 -DFN=full_fn -o %t.d/full.o
// RUN: %clangxx -flto=thin -x c -c %S/inputs/abi_number.c -DNUMBER=255 -DFN=thin_fn -o %t.d/thin.o
// RUN: %clangxx -flto -x c -c %S/inputs/abi_number.c -DALLOC -DFN=old_fn -o %t.d/old.o
// RUN: { %kairo %s %t.d/full.o -o %t.d/full.exe --cache-dir %t.d/k1 2>&1 || true; } | %FileCheck %s --check-prefix=FULL
// FULL: this compiler builds for Kairo ABI {{[0-9]+}}, but {{[^ ]*}}full.o was built for Kairo ABI 255; use
// RUN: test ! -e %t.d/full.exe
// RUN: { %kairo %s %t.d/thin.o -o %t.d/thin.exe --cache-dir %t.d/k2 2>&1 || true; } | %FileCheck %s --check-prefix=THIN
// THIN: this compiler builds for Kairo ABI {{[0-9]+}}, but {{[^ ]*}}thin.o was built for Kairo ABI 255; use
// RUN: test ! -e %t.d/thin.exe
// RUN: { %kairo %s %t.d/old.o -o %t.d/old.exe --cache-dir %t.d/k3 2>&1 || true; } | %FileCheck %s --check-prefix=OLD
// OLD: old.o was built by a Kairo compiler that records no ABI number, but this compiler builds for Kairo ABI {{[0-9]+}}; rebuild
// RUN: test ! -e %t.d/old.exe

// The record of a C++ object that includes a .k, and that of an object with no
// allocator record, read the same in both.
// RUN: %clangxx -flto -x c -c %S/inputs/abi_number.c -DNUMBER=255 -DHOST -DFN=host_fn -o %t.d/host.o
// RUN: { %kairo %s %t.d/host.o -o %t.d/host.exe --cache-dir %t.d/k5 2>&1 || true; } | %FileCheck %s --check-prefix=HOST
// RUN: %clangxx -flto=thin -x c -c %S/inputs/abi_number.c -DNUMBER=255 -DHOST -DFN=host_fn -o %t.d/host.o
// RUN: { %kairo %s %t.d/host.o -o %t.d/host.exe --cache-dir %t.d/k6 2>&1 || true; } | %FileCheck %s --check-prefix=HOST
// HOST: this compiler builds for Kairo ABI {{[0-9]+}}, but {{[^ ]*}}host.o was built for Kairo ABI 255; use
// RUN: test ! -e %t.d/host.exe

// Records in its data, not in the note's section, are not its own.
// RUN: %clangxx -flto -x c -c %S/inputs/abi_number.c -DEMBED -DNUMBER=255 -DALLOC -DFN=embed_fn -o %t.d/embed.o
// RUN: %kairo %s %t.d/embed.o -o %t.d/embed.exe --cache-dir %t.d/k4
// RUN: %t.d/embed.exe
