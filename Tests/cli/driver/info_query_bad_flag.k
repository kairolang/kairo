// An info query does not run when a flag failed to parse: the flag error is
// reported as for a compile and the run exits 1.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: not %kairo --print-target-info --bogus-flag 2>&1 | %FileCheck %s --check-prefix=TI-BAD
// TI-BAD: error [U002E]: unknown flag '--bogus-flag'
// TI-BAD-NOT: Triple:
// RUN: not %kairo --print-targets --bogus-flag 2>&1 | %FileCheck %s --check-prefix=TS-BAD
// TS-BAD: error [U002E]: unknown flag '--bogus-flag'
// TS-BAD-NOT: x86
// RUN: not %kairo --print-runtimes-revision --bogus-flag 2>&1 | %FileCheck %s --check-prefix=RR-BAD
// RR-BAD: error [U002E]: unknown flag '--bogus-flag'
// RUN: not %kairo --print-cfg --cfg=foo --bogus-flag 2>&1 | %FileCheck %s --check-prefix=CFG-BAD
// CFG-BAD: error [U002E]: unknown flag '--bogus-flag'
// CFG-BAD-NOT: foo
// RUN: not %kairo --print-dirs --bogus-flag 2>&1 | %FileCheck %s --check-prefix=DIRS-BAD
// DIRS-BAD: error [U002E]: unknown flag '--bogus-flag'
// DIRS-BAD-NOT: sysroot:
// RUN: %kairo --print-target-info | %FileCheck %s --check-prefix=TI-OK
// TI-OK: Triple:
// RUN: %kairo --print-target-info --target=x86_64-linux-gnu | %FileCheck %s --check-prefix=TI-T
// TI-T: Triple:{{ +}}x86_64-unknown-linux-gnu
