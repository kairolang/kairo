// A member template of a non-generic class defined out of line in another
// file than its class (inputs/out_of_line_member_template_other_file):
// meter_impl.k defines Meter::conv, whose body calls times(), which only
// meter_impl.k imports, and bias(), meter_impl.k's own priv helper. A member
// template's body is compiled by every object that declares the member,
// meter.k's included, so meter.k's object declares what the body names
// though meter.k imports neither file.

// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: cd %S/inputs/out_of_line_member_template_other_file && %kairo app.k --type-check-only
// RUN: cd %S/inputs/out_of_line_member_template_other_file && { %kairo app.k -o %t.exe 2>&1 || true; } | %FileCheck %s --allow-empty
// RUN: %t.exe; test $? -eq 10

// CHECK-NOT: error
