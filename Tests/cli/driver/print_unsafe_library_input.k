// A library file that is itself an input is listed under own; the library files
// it imports are not

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo %S/../../../Lib/std/env.k --print-unsafe | %FileCheck %s --implicit-check-not=io.k
// CHECK: {{[/]}}env.k:{{[0-9]+}}:5: block: unsafe {{[{]}}
// CHECK: {{^[1-9][0-9]*}} unsafe uses, 0 unchecked, {{[0-9]+}} imports not read on this target
