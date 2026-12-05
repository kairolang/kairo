// Members of a generic class defined out of line in another file than the
// class (inputs/out_of_line_generic_member_other_file): box.k declares
// Box<T>, box_impl.k defines get, k and size as `fn <T> Box<T>::m`. The
// `<T>` declared again after `fn` is Box's own parameter in the qualifier,
// the signature and the body wherever the definition is written, though
// box.k's names are interned in box.k's table. Instances for two arguments
// are written and linked: 6 + 7 + 2 + 8.

// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: cd %S/inputs/out_of_line_generic_member_other_file && { %kairo app.k --type-check-only 2>&1 || true; } | %FileCheck %s --allow-empty
// RUN: cd %S/inputs/out_of_line_generic_member_other_file && { %kairo app.k -o %t.exe 2>&1 || true; } | %FileCheck %s --allow-empty
// RUN: %t.exe; test $? -eq 23

// CHECK-NOT: error
