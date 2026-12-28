// A block among a script's top-level statements is a body with no function
// around it: an interface in one is nested all the same.

var x = 1

if x == 1 {
    interface InBlock { fn f(const self) -> bool }
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK-NOT: {{error|internal}}
// CHECK: interface_nested_script.k:7:15: error [SC504E]: an interface cannot be nested in a function
// CHECK-NOT: {{error|internal compiler error|Internal Compiler Error}}
