// `eval` members defined out of line in another file than their class
// (inputs/out_of_line_eval_other_file_helpers): meter_impl.k defines
// Meter::scaled and Meter::offset; scaled's body calls times(), which only
// meter_impl.k imports, and bias(), meter_impl.k's own priv helper. An eval
// body is compiled by every object that declares the member, meter.k's
// included, so meter.k's object declares what the body names though
// meter.k imports neither file.

// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: cd %S/inputs/out_of_line_eval_other_file_helpers && %kairo app.k --type-check-only
// RUN: cd %S/inputs/out_of_line_eval_other_file_helpers && { %kairo app.k -o %t.exe 2>&1 || true; } | %FileCheck %s --allow-empty
// RUN: %t.exe; test $? -eq 18

// CHECK-NOT: error
