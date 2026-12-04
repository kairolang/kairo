// An `eval` member defined out of line in another file than its class
// (inputs/out_of_line_eval_same_helper_name) whose body calls a priv helper
// with the same name and signature as a priv function of the class's file
// and of the calling file. The body is compiled in all three objects; each
// bias() stays its own file's, so Gauge::sq calls gauge_impl.k's (1),
// Gauge::own gauge.k's (100) and main app.k's (1000).

// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: cd %S/inputs/out_of_line_eval_same_helper_name && %kairo app.k --type-check-only
// RUN: cd %S/inputs/out_of_line_eval_same_helper_name && { %kairo app.k -o %t.exe 2>&1 || true; } | %FileCheck %s --allow-empty
// RUN: %t.exe; test $? -eq 115

// CHECK-NOT: error
