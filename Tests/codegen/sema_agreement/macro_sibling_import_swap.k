// Overloads one macro invocation declares in an imported module. The
// importing TU declares them where it first calls them (string, i32, bool
// here), and the Sema agreement check ranks them in that order, so a call
// clang bound to another overload of the invocation is reported.
//
// The hidden --test-sema-agreement-swap=pick:pick tells the check that
// Kairo bound every call of `pick` to the first `pick` of its scope,
// `pick(x: bool)`: the two other calls are findings.

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d && mkdir -p %t.d && cp -r %S/inputs/macro_import %t.d/s
// RUN: cd %t.d && %kairo -I %t.d/s %t.d/s/app.k -o %t.d/a -fsema-agreement --cache-dir %t.d/c --test-sema-agreement-swap=pick:pick 2>&1 | %FileCheck %s --implicit-check-not=I012W
// CHECK-DAG: app.k:7:16: warning [I012W]: internal: clang resolved this call to 'lib::pick({{.*}}string)', but Kairo's Sema chose 'pick'
// CHECK-DAG: app.k:7:26: warning [I012W]: internal: clang resolved this call to 'lib::pick(int)', but Kairo's Sema chose 'pick'
// RUN: %t.d/a | %FileCheck %s --check-prefix=OUT --match-full-lines
// OUT: 3 2 1
