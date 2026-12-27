// The make rule of -MD, -MMD, -M and -MM names every file an output is built
// from. For a C++ file that includes a .k, and for a .k itself, that is also
// the modules the .k imports, transitively, and the headers their ffi imports
// reach: an edit to any of them makes the object stale. -MMD and -MM leave the
// toolchain's libraries and the system headers out.
//
// inputs/make_rule: main.cc includes shape.k, which imports point.k, which
// has an ffi import of units.h, which includes <stddef.h>

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d && cd %t.d

// A C++ file that includes a .k, written beside the object
// RUN: %kcc -c -MMD %S/inputs/make_rule/main.cc -o %t.d/main.o
// RUN: %FileCheck %s --check-prefixes=RULE,CXX --implicit-check-not=stddef --implicit-check-not='{{builtin.*\.k}}' < %t.d/main.d
// RUN: %kcc -c -MD %S/inputs/make_rule/main.cc -o %t.d/all.o
// RUN: %FileCheck %s --check-prefix=ALL < %t.d/all.d
// RUN: %kcc -MM %S/inputs/make_rule/main.cc | %FileCheck %s --check-prefixes=RULE,CXX --implicit-check-not=stddef --implicit-check-not='{{builtin.*\.k}}'

// The .k as the input
// RUN: %kcc -c -MMD %S/inputs/make_rule/shape.k -o %t.d/shape.o
// RUN: test -s %t.d/shape.o
// RUN: %FileCheck %s --check-prefix=RULE --implicit-check-not=/rt/ --implicit-check-not=stddef --implicit-check-not='{{builtin.*\.k}}' < %t.d/shape.d
// RUN: %kcc -c -MD %S/inputs/make_rule/shape.k -o %t.d/shape_all.o
// RUN: %FileCheck %s --check-prefix=ALL < %t.d/shape_all.d
// RUN: %kcc -MM %S/inputs/make_rule/shape.k | %FileCheck %s --check-prefix=RULE --implicit-check-not=/rt/ --implicit-check-not=stddef --implicit-check-not='{{builtin.*\.k}}'
// RUN: %kcc -M %S/inputs/make_rule/shape.k -o %t.d/m.d
// RUN: %FileCheck %s --check-prefix=ALL < %t.d/m.d

// RULE:       {{(main|shape)\.o}}:
// CXX:        {{main\.cc}}
// RULE-DAG:   {{shape\.k}}
// RULE-DAG:   {{point\.k}}
// RULE-DAG:   {{units\.h}}
// ALL:        {{(all|shape_all|shape)\.o}}:
// ALL-DAG:    {{shape\.k}}
// ALL-DAG:    {{point\.k}}
// ALL-DAG:    {{units\.h}}
// ALL-DAG:    {{stddef\.h}}
// ALL-DAG:    {{builtin.*\.k}}

// -MF names the file, -MT the target, and -MP adds an empty rule for each
// prerequisite but the input, so a deleted module does not stop make
// RUN: %kcc -c -MMD -MP -MF %t.d/named.d -MT goal %S/inputs/make_rule/shape.k -o %t.d/named.o
// RUN: %FileCheck %s --check-prefix=NAMED --implicit-check-not='shape.k:' < %t.d/named.d
// NAMED:      goal:
// NAMED:      {{point\.k}}:
// NAMED:      {{units\.h}}:

// No such flag, no such file
// RUN: %kcc -c %S/inputs/make_rule/shape.k -o %t.d/plain.o
// RUN: not ls %t.d/plain.d
