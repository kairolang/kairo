// kld refuses to link two Kairo objects built for different Kairo ABIs: they
// lay out one type two ways, or name one function two ways. An object known
// to be Kairo's that names no ABI was built before objects named theirs. An
// object with neither, C or C++, takes no part, whatever it holds as data.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %clangxx -x c -c %S/inputs/abi_number.c -DNUMBER=255 -DALLOC -DFN=new_fn -o %t.d/new.o
// RUN: %clangxx -x c -c %S/inputs/abi_number.c -DALLOC -DFN=old_fn -o %t.d/old.o
// RUN: %clangxx -x c -c %S/inputs/abi_number.c -DCACHE -DFN=cached_fn -o %t.d/cached.o
// RUN: %clangxx -x c -c %S/inputs/abi_number.c -DEMBED -DNUMBER=255 -DALLOC -DCACHE -DFN=embed_fn -o %t.d/embed.o
// RUN: %clangxx -x c -c %S/inputs/abi_number.c -DFN=c_fn -o %t.d/c.o
// RUN: %kairo -c %s -o %t.d/main.o --cache-dir %t.d/k0

// Another number than the file being compiled, whose object is this compiler's.
// RUN: { %kairo %s %t.d/new.o -o %t.d/new.exe --cache-dir %t.d/k1 2>&1 || true; } | %FileCheck %s --check-prefix=NEW
// NEW: error [L008E]: this compiler builds for Kairo ABI {{[0-9]+}}, but [[B:[^ ]*new\.o]] was built for Kairo ABI 255; use the compiler that built [[B]]
// NEW-NOT: Kairo ABI
// A raw linker word names it.
// RUN: { %kairo %s --linker-arg=%t.d/new.o -o %t.d/new.exe --cache-dir %t.d/k1 2>&1 || true; } | %FileCheck %s --check-prefix=NEW
// RUN: test ! -e %t.d/new.exe

// Two objects given, in either order: the one with the lower number is the one
// to rebuild.
// RUN: { %kairo %t.d/main.o %t.d/new.o --kairo-lib -o %t.d/two.exe --cache-dir %t.d/k2 2>&1 || true; } | %FileCheck %s --check-prefix=TWO
// RUN: { %kairo %t.d/new.o %t.d/main.o --kairo-lib -o %t.d/two.exe --cache-dir %t.d/k2 2>&1 || true; } | %FileCheck %s --check-prefix=TWO
// TWO: error [L008E]: [[A:[^ ]*main\.o]] was built for Kairo ABI {{[0-9]+}}, but [[B:[^ ]*new\.o]] for Kairo ABI 255; rebuild [[A]] with the compiler that built [[B]]
// TWO-NOT: Kairo ABI
// RUN: test ! -e %t.d/two.exe

// No number, known by its global-allocator record or by the object cache's.
// RUN: { %kairo %s %t.d/c.o %t.d/old.o -o %t.d/old.exe --cache-dir %t.d/k3 2>&1 || true; } | %FileCheck %s --check-prefix=OLD
// OLD: error [L008E]: [[A:[^ ]*old\.o]] was built by a Kairo compiler that records no ABI number, but this compiler builds for Kairo ABI {{[0-9]+}}; rebuild [[A]] with this compiler
// OLD-NOT: Kairo ABI
// RUN: test ! -e %t.d/old.exe
// RUN: { %kairo %s %t.d/cached.o -o %t.d/cached.exe --cache-dir %t.d/k4 2>&1 || true; } | %FileCheck %s --check-prefix=CACHED
// CACHED: error [L008E]: [[A:[^ ]*cached\.o]] was built by a Kairo compiler that records no ABI number, but this compiler builds for Kairo ABI {{[0-9]+}}; rebuild [[A]] with this compiler
// RUN: test ! -e %t.d/cached.exe

// Two objects of one compiler, one with no record, and one with a whole
// program's records in its data: links and runs.
// RUN: %kairo %t.d/main.o %t.d/c.o %t.d/embed.o --kairo-lib -o %t.d/same.exe --cache-dir %t.d/k5
// RUN: %t.d/same.exe
