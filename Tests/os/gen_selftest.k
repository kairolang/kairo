// The os generator places a name in the most general module whose member
// targets all define it as an integer, guards every posix name, binds a name
// NAME! cannot read to the generated value header, and drops the names the
// exclusion rules name. The generator's own check, on a synthetic harvest:
// no compiler and no sysroot share.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell
// RUN: python3 %S/../../Scripts/os_gen.py selftest | %FileCheck %s
// CHECK: os_gen selftest: ok
