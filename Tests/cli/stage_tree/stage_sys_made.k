// build.py stages the sys library it generated for the compile: with
// KBLD_SYS_GEN naming that tree, the staged files are the ones the generator
// writes, no line map among them, and a file the library lost goes away

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d && python3 %S/inputs/stage_sys_made.py %t.d | %FileCheck %s
// CHECK: same files: True
// CHECK-NEXT: line maps made: True, staged: False
// CHECK-NEXT: old file kept: False
