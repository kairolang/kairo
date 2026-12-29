// What is built from nothing runs a constructor of no arguments that no word of
// the source names, and a `priv` or `prot` on it counts as it does in `Once()`.
// The program's main.k asks for one of another file's class, where that constructor
// is `priv`, in every form: a global, a field that a constructor leaves to its
// default, such a base, a static field, a local, an array, a struct with such a
// field, braces that leave the field out, `T()` of a type that declares no
// constructor. Shelf's is `prot`, which is for a deriving class's base only.
// Each is SC242E where the building is written. lib.k has the same forms in the
// constructor's own file and is clean. named.k gives every part a value or names
// a `pub` constructor, and runs

// --- lit wiring -----------------------------------------------------------
// RUN: cd %S/inputs/access_default_built && { %kairo main.k --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: main.k:7:5: error [SC242E]: this constructor of 'Once' is private
// CHECK-DAG: main.k:11:12: error [SC242E]: this constructor of 'Once' is private
// CHECK-DAG: main.k:10:9: note [SC242N]: field 'o' is declared here without an initializer, so this constructor builds it
// CHECK-DAG: main.k:15:12: error [SC242E]: this constructor of 'Once' is private
// CHECK-DAG: main.k:21:16: error [SC242E]: this constructor of 'Once' is private
// CHECK-DAG: main.k:31:12: error [SC242E]: this constructor of 'Shelf' is protected
// CHECK-DAG: main.k:35:9: error [SC242E]: this constructor of 'Once' is private
// CHECK-DAG: main.k:36:9: error [SC242E]: this constructor of 'Once' is private
// CHECK-DAG: main.k:37:9: error [SC242E]: this constructor of 'Once' is private
// CHECK-DAG: main.k:38:{{[0-9]+}}: error [SC242E]: this constructor of 'Once' is private
// CHECK-DAG: main.k:39:{{[0-9]+}}: error [SC242E]: this constructor of 'Once' is private
// CHECK-DAG: main.k:40:{{[0-9]+}}: error [SC242E]: this constructor of 'Once' is private
// CHECK-DAG: main.k:41:{{[0-9]+}}: error [SC242E]: this constructor of 'Once' is private

// REQUIRES: clang
// RUN: cd %S/inputs/access_default_built && %kairo lib.k -c -o %t.o
// RUN: rm -f %t.exe
// RUN: cd %S/inputs/access_default_built && %kairo named.k -o %t.exe
// RUN: %t.exe; test $? -eq 68
