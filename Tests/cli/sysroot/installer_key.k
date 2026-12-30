// A release is not packaged while the installer holds the placeholder for the release public key,
// or two different keys

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell
// RUN: rm -rf %t && python3 %S/inputs/installer_key.py %S/../../../Scripts %t 2>&1 | %FileCheck %s
// CHECK: keys checked
// CHECK-NEXT: packaging refused
