// The sys generator's own tests: its readers (api.txt, api.attrs, TIERS, FLOORS, the
// directive grammar), the resolution rules and the emitter on the fixture tree under gen/,
// and every error it reports, each with its file and line. No compiler is involved.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell
// RUN: python3 %S/../../Scripts/gen.py sys selftest | %FileCheck %s
// CHECK: sys_gen selftest: ok
