// An `eval` member defined out of line in another file than its class
// (inputs/out_of_line_eval_other_file): gauge_impl.k defines Gauge::sq and
// its body calls twice(), which only gauge_impl.k imports. An eval body is
// written in every TU that declares the member, gauge.k's and app.k's
// included, and those TUs do not declare twice(): clang rejects the body
// (CL001E "no member named 'twice'"). Waits on eval member bodies defined
// in another file being written with the defining file's imports; a
// member of a generic class defined in another file has the same gap.

// XFAIL: *
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: cd %S/inputs/out_of_line_eval_other_file && %kairo app.k --type-check-only
// RUN: cd %S/inputs/out_of_line_eval_other_file && %kairo app.k -o %t.exe
// RUN: %t.exe; test $? -eq 26
