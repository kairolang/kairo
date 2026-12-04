// `eval` members defined out of line in another file than their class
// (inputs/out_of_line_eval_third_file), used from a file that imports the
// class but not the defining file: app.k reaches pt_impl.k only through
// user.k. pt_impl.k defines a static eval member, an eval method and an eval
// operator; their bodies call twice(), which only pt_impl.k imports, and
// bias(), pt_impl.k's own priv helper. An eval body is compiled by every
// object that declares the member, app.k's and pt.k's included, so those
// objects declare what the body names though neither file imports it.

// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: cd %S/inputs/out_of_line_eval_third_file && %kairo app.k --type-check-only
// RUN: cd %S/inputs/out_of_line_eval_third_file && { %kairo app.k -o %t.exe 2>&1 || true; } | %FileCheck %s --allow-empty
// RUN: %t.exe; test $? -eq 22

// CHECK-NOT: error
