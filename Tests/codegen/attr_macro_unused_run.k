// An attribute-macro definition that nothing uses compiles and the program
// runs: the definition has no run-time form, and only a use is refused.

macro @trace(node: *i32) { }

fn main() -> i32 {
    return 7
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe 2>&1 | %FileCheck %s --allow-empty --check-prefix=BUILD
// RUN: { %t.exe; echo "exit=$?"; } | %FileCheck %s
// BUILD-NOT: error
// CHECK: exit=7
