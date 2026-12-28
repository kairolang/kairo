// The workflows name every outside action by commit, and Dependabot keeps the pins current

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: python3 %S/inputs/action_pins.py %S/../../.. | %FileCheck %s
// CHECK: actions pinned
