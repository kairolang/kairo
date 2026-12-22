// Two headers declare the same names behind one guard macro, so a parse that
// reads first.h and then second.h finds them in first.h only. A file that
// imports second.h alone still gets every one of them as a member of its
// import (functions, types, variables, enumerators, a namespace, a template),
// whichever file's headers were read first: a header's names are not only
// those its first reading found. And one definition under a shared guard is
// one definition, not two headers defining the same name. The `eval if`
// around an import gives its file a parse of its own.
// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.first %t.last %t.d1 %t.d2
// RUN: cd %S/inputs/guarded_decl_two_sets && %kairo both_first.k --type-check-only 2>&1 | %FileCheck %s --allow-empty
// RUN: cd %S/inputs/guarded_decl_two_sets && %kairo both_last.k --type-check-only 2>&1 | %FileCheck %s --allow-empty
// RUN: cd %S/inputs/guarded_decl_two_sets && %kairo both_first.k --type-check-only -fno-shared-header-set 2>&1 | %FileCheck %s --allow-empty
// RUN: cd %S/inputs/guarded_decl_two_sets && %kairo both_first.k -o %t.first --cache-dir %t.d1
// RUN: %t.first; test $? -eq 32
// RUN: cd %S/inputs/guarded_decl_two_sets && %kairo both_last.k -o %t.last --cache-dir %t.d2
// RUN: %t.last; test $? -eq 32
// CHECK-NOT: {{error|warning}}
