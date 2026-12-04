// A member template of a non-generic class defined out of line in another
// file than its class (inputs/out_of_line_member_template_third_file),
// instantiated from a file that imports the class but not the defining
// file: app.k reaches meter_impl.k only through user.k. Meter::conv's body
// calls times(), which only meter_impl.k imports, and bias(), meter_impl.k's
// own priv helper. Each instance app.k asks for is compiled with what the
// body names declared, though app.k imports neither.

// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: cd %S/inputs/out_of_line_member_template_third_file && %kairo app.k --type-check-only
// RUN: cd %S/inputs/out_of_line_member_template_third_file && { %kairo app.k -o %t.exe 2>&1 || true; } | %FileCheck %s --allow-empty
// RUN: %t.exe; test $? -eq 20

// CHECK-NOT: error
