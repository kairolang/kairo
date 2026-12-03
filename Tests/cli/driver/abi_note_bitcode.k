// kld reads the ABI note of a bitcode object (clang's -flto, full or thin)
// as it reads a native one's: bitcode packs the note's bytes at any bit
// offset, so a byte scan alone misses it and the two LLVM majors below
// linked unchecked. abi_note_llvm_major.k has the rule and the native case.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d && mkdir -p %t.d
// full.o and thin.o use a convention and carry the next LLVM major, n.o
// carries it too and uses none, same.o uses one at the toolchain's major.
// RUN: %clangxx -flto -x c -c %S/inputs/abi_note.c '-DMAJOR=(__clang_major__+1)' -DBITS=1 -DFN=b_fn -o %t.d/full.o
// RUN: %clangxx -flto=thin -x c -c %S/inputs/abi_note.c '-DMAJOR=(__clang_major__+1)' -DBITS=1 -DFN=b_fn -o %t.d/thin.o
// RUN: %clangxx -flto -x c -c %S/inputs/abi_note.c '-DMAJOR=(__clang_major__+1)' -DBITS=0 -DFN=n_fn -o %t.d/n.o
// RUN: %clangxx -flto -x c -c %S/inputs/abi_note.c '-DMAJOR=__clang_major__' -DBITS=1 -DFN=a_fn -o %t.d/same.o

// The builtin library's own objects use @preserve_most at the toolchain's
// major, so either bitcode object disagrees with one of them.
// RUN: { %kairo %s %t.d/full.o -o %t.d/full.exe --cache-dir %t.d/k1 2>&1 || true; } | %FileCheck %s --check-prefix=FULL
// FULL: '@preserve_most' is used by {{.*}}.o (LLVM {{[0-9]+}}) and {{.*}}full.o (LLVM {{[0-9]+}}); this calling convention is not stable across LLVM versions; rebuild both
// RUN: test ! -e %t.d/full.exe
// RUN: { %kairo %s %t.d/thin.o -o %t.d/thin.exe --cache-dir %t.d/k2 2>&1 || true; } | %FileCheck %s --check-prefix=THIN
// THIN: '@preserve_most' is used by {{.*}}.o (LLVM {{[0-9]+}}) and {{.*}}thin.o (LLVM {{[0-9]+}}); this calling convention is not stable across LLVM versions; rebuild both
// RUN: test ! -e %t.d/thin.exe

// No convention used, or the same major: links and runs.
// RUN: rm -f %t.d/n.exe %t.d/same.exe
// RUN: %kairo %s %t.d/n.o -o %t.d/n.exe --cache-dir %t.d/k3
// RUN: %t.d/n.exe
// RUN: %kairo %s %t.d/same.o -o %t.d/same.exe --cache-dir %t.d/k4
// RUN: %t.d/same.exe
