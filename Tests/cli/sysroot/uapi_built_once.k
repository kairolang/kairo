// The kernel headers of one ARCH are built once when several pool jobs ask for them together:
// x86_64, x32 and i686 share ARCH=x86, and two headers_install runs in one build directory
// corrupt each other.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, host-linux
// RUN: python3 %S/inputs/uapi_built_once.py %S/../../../Scripts 2>&1 | %FileCheck %s
// CHECK: uapi runs: 1
// CHECK-NEXT: uapi trees: 1
