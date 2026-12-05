// Overloads one macro invocation declares in an imported module. The
// importing TU writes their declarations in the order it first calls them
// (string, i32, bool here), not in the order the macro declares them; the
// Sema agreement check ranks them in that written order on both sides: each
// call agrees, and nothing is reported.

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang

// RUN: rm -rf %t.d && mkdir -p %t.d && cp -r %S/inputs/macro_import %t.d/s
// RUN: cd %t.d && %kairo -I %t.d/s %t.d/s/app.k -o %t.d/a -fsema-agreement --cache-dir %t.d/c 2>&1 | %FileCheck %s --check-prefix=AGREES --allow-empty
// AGREES-NOT: I012W
// RUN: %t.d/a | %FileCheck %s --check-prefix=OUT --match-full-lines
// OUT: 3 2 1
