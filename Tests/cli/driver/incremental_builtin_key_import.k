// A builtin unit's object is the same in every program that compiles it, so
// one cache serves it to all of them. Imports.k differs from Plain.k only by
// an `import builtin::string::*` it never uses, so the second compile must
// reuse every builtin unit the first one stored.
//
// XFAIL: *
// Importing builtin::string makes `Slice<u8>` live, and its walk reaches
// sort_stable<u8>, slice_fill<u8> and their bounds' rows. Every builtin unit
// that holds `Slice<u8>` then lists those instances `extern` and writes the
// `Ord` and `Copyable` witnesses for u8, so twelve builtin units hash another
// stream while their objects stay byte-identical. The plan has to admit them
// (a unit holding `Slice<u8>` checks the members' constraints at its
// `extern template` line, so it must see the same rows as the home); the fix
// is an instance reach that does not depend on which modules the program
// imports. When this passes, delete the XFAIL.

// --- lit wiring -----------------------------------------------------------
// REQUIRES: default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: cd %t.d && env KAIRO_NO_CACHE=0 %kairo %S/inputs/builtin_key_import/Plain.k -o %t.d/plain --cache-dir %t.d/c
// RUN: cd %t.d && { env KAIRO_NO_CACHE=0 %kairo %S/inputs/builtin_key_import/Imports.k -o %t.d/imports --cache-dir %t.d/c -v 2>&1 || true; } | %FileCheck %s
// CHECK-NOT: error [
// CHECK-NOT: incremental: compiling builtin::
// CHECK: linked {{.*}}imports
// RUN: %t.d/imports
