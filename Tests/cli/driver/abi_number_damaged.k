// A record of the ABI note that no compiler writes: a number of 0, one the end
// of its section cuts short, or a section with none. Nothing it says can be
// trusted, so the link is refused, with no other object to compare with too.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %clangxx -x c -c %S/inputs/abi_number.c -DNUMBER=0 -DFN=zero_fn -o %t.d/zero.o
// RUN: %clangxx -x c -c %S/inputs/abi_number.c -DNUMBER=1 -DCUT -DFN=cut_fn -o %t.d/cut.o
// RUN: echo '#include "abi_number.c"' > %t.d/none.c
// RUN: echo 'SECTION(NOTE_SECTION) static const char none[] = "KABI";' >> %t.d/none.c
// RUN: %clangxx -x c -c -I %S/inputs %t.d/none.c -DFN=none_fn -o %t.d/none.o
// RUN: { %kairo %s %t.d/zero.o -o %t.d/a.exe --cache-dir %t.d/k 2>&1 || true; } | %FileCheck %s -DNAME=zero
// RUN: { %kairo %s %t.d/cut.o -o %t.d/a.exe --cache-dir %t.d/k 2>&1 || true; } | %FileCheck %s -DNAME=cut
// RUN: { %kairo %s %t.d/none.o -o %t.d/a.exe --cache-dir %t.d/k 2>&1 || true; } | %FileCheck %s -DNAME=none
// CHECK: error [L008E]: {{[^ ]*}}[[NAME]].o has a damaged Kairo ABI record; rebuild it
// RUN: test ! -e %t.d/a.exe

// A section of a C object whose name is the note's cut to eight bytes, as only
// a DLL has it, is not the note.
// RUN: %clang_c --target=x86_64-linux-gnu -c %S/inputs/abi_number.c -DNUMBER=0 '-DNOTE_SECTION="__kairo_"' -DFN=main -o %t.d/eight.o
// RUN: %kairo --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --target=x86_64-linux-gnu %t.d/eight.o -o %t.d/eight.exe
// RUN: test -e %t.d/eight.exe
