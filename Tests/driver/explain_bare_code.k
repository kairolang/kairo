// --explain takes a code without its severity letter when the number names
// one explained code; with several it lists them, with none it is unknown.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// One explained code of that number.
// RUN: %kairo --explain SC028 | %FileCheck %s --check-prefix=ONE
// RUN: %kairo --explain SC28 | %FileCheck %s --check-prefix=ONE
// ONE: cannot convert to the expected type

// An error and its note both have an explanation.
// RUN: { %kairo --explain R049 2>&1 || true; } | %FileCheck %s --check-prefix=MANY
// MANY: error: ambiguous diagnostic code 'R049': R049E, R049N

// No code of that number.
// RUN: { %kairo --explain SC999 2>&1 || true; } | %FileCheck %s --check-prefix=NONE
// NONE: error: unknown diagnostic code 'SC999'
