// A C++ TU that includes a Kairo module sees `bool?` as one byte, with null
// stored as 2, in its fields, results and parameters. The host is built with
// the bool sanitizer trapping, so a `bool` read of a null fails the run.

// REQUIRES: kcc
// RUN: rm -rf %t.d && mkdir -p %t.d && cd %t.d
// RUN: %kcc -fsanitize=bool -fsanitize-trap=bool %S/inputs/bool_niche_host/main.cpp -o %t.d/app
// RUN: %t.d/app | %FileCheck %s --match-full-lines
// RUN: %kcc -O2 -fsanitize=bool -fsanitize-trap=bool %S/inputs/bool_niche_host/main.cpp -o %t.d/app2
// RUN: %t.d/app2 | %FileCheck %s --match-full-lines
// CHECK: bytes 2 1 0
// CHECK: twice 3 2 0 0 1
// CHECK: array 1 2 2
// CHECK: fields 0 1
// CHECK: through 1
// CHECK: adt 1 0
