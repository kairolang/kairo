// -c -o <file> (and -S, --emit llvm-ir) writes the objects of what the
// program imports, of builtin and of the runtime next to <file>, not into the
// working directory. A -o that is no regular file (/dev/null) has no
// directory to hold them: they stay in the working directory.

// --- lit wiring -----------------------------------------------------------
// REQUIRES: default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d/cwd %t.d/o %t.d/ll %t.d/s %t.d/null
//
// An object: the entry's, the one module it imports, the library and the runtime.
// RUN: cd %t.d/cwd && %kairo -c %S/inputs/object_beside_output/main.k -I %S/inputs/object_beside_output -o %t.d/o/main.o
// RUN: test -s %t.d/o/main.o
// RUN: test -s %t.d/o/m0.o
// RUN: test -s %t.d/o/builtin.o
// RUN: test -d %t.d/o/kairo
// RUN: test -z "$(find %t.d/cwd -mindepth 1)"
//
// The IR, and the assembly.
// RUN: cd %t.d/cwd && %kairo -c --emit llvm-ir %S/inputs/object_beside_output/main.k -I %S/inputs/object_beside_output -o %t.d/ll/main.ll
// RUN: test -s %t.d/ll/main.ll
// RUN: test -s %t.d/ll/m0.ll
// RUN: test -s %t.d/ll/builtin.ll
// RUN: test -z "$(find %t.d/cwd -mindepth 1)"
// RUN: cd %t.d/cwd && %kairo -S %S/inputs/object_beside_output/main.k -I %S/inputs/object_beside_output -o %t.d/s/main.s
// RUN: test -s %t.d/s/main.s
// RUN: test -s %t.d/s/m0.s
// RUN: test -z "$(find %t.d/cwd -mindepth 1)"
//
// /dev/null: the objects of the others land in the working directory.
// RUN: cd %t.d/null && %kairo -c %S/inputs/object_beside_output/main.k -I %S/inputs/object_beside_output -o /dev/null
// RUN: test -s %t.d/null/m0.o
