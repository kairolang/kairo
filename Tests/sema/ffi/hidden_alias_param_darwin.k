// hidden_alias_param.k for arm64 Darwin, where a `usize` argument needs the
// cast its private alias must not be spelled in.

// REQUIRES: sysroot-arm64-macosx
// RUN: rm -rf %t.d %t.o
// RUN: { %kairo %S/hidden_alias_param.k --target=arm64-apple-macosx11.0 -c -o %t.o --cache-dir %t.d 2>&1 || true; } | %FileCheck %s --allow-empty
// CHECK-NOT: {{error|Internal Compiler Error}}
// RUN: test -s %t.o
// RUN: { %kairo %S/hidden_alias_param.k --target=arm64-apple-macosx11.0 --print-ir 2>&1 || true; } | %FileCheck %s --check-prefix=IR
// IR-NOT: key_arg_t
// IR-NOT: ::key_t
// IR: by_alias(static_cast<unsigned long>(
