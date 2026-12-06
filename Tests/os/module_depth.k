// No public path under Lib/os is deeper than os::<module>::<name>: a module
// directory re-exports its files through a glob and keeps the file's own
// path private.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell
// RUN: python3 %S/../../Scripts/check_os_depth.py %S/../../Lib/os | %FileCheck %s
// CHECK: os depth: ok
