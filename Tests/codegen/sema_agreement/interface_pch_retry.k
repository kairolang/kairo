// A TU clang warns about under the interface PCH compiles again from its whole
// stream, and the object kept is that compile's. Its Sema agreement findings
// are that compile's too: it walks the bodies the PCH held, so the count is the
// one a build without the PCH gives. A call the PCH's walk and the TU's both
// found is counted once.
//
// inputs/pch_retry: main.k and util.k each hold a self-comparison (C990W), and
// the hidden --test-sema-agreement-swap=chosen:other tells the pass that Kairo
// bound each call of `chosen` to `other`: util's generic body, which both
// TUs walk, and main's own call.

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
//
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: cd %t.d && %kairo -I %S/inputs/pch_retry %S/inputs/pch_retry/main.k -o %t.d/a -fsema-agreement --sema-agreement-summary --interface-pch=off --cache-dir %t.d/c --test-sema-agreement-swap=chosen:other 2>&1 | %FileCheck %s
// RUN: cd %t.d && %kairo -I %S/inputs/pch_retry %S/inputs/pch_retry/main.k -o %t.d/b -fsema-agreement --sema-agreement-summary --interface-pch=on --cache-dir %t.d/c --test-sema-agreement-swap=chosen:other 2>&1 | %FileCheck %s
// CHECK: kairo: sema agreement: 3 finding(s) in 2 of {{[0-9]+}} file(s) (callee 3)
// CHECK-DAG: util.k:7:40: warning [I012W]
// CHECK-DAG: util.k:9:{{[0-9]+}}: warning [C990W]
// CHECK-DAG: main.k:4:{{[0-9]+}}: warning [C990W]
// CHECK-DAG: main.k:7:13: warning [I012W]
// RUN: %t.d/a; test $? -eq 1
// RUN: %t.d/b; test $? -eq 1
