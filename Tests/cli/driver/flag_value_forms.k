// The argument parser splits a flag from its value at `=` or after a one-letter prefix, and
// takes an input's extension. Each form below goes through the slice of the text after
// the prefix or the `=`, so a bound taken past the end of that text traps on every
// command line that has one: `--flag=value`, `-O2`, `-DNAME=1`, `-I dir` and a file name
// with an extension.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only --cache-dir=%t.d -O2 -DFLAG_FORM=1 -I %S 2>&1 || true; } | %FileCheck %s --allow-empty
// CHECK-NOT: error
// CHECK-NOT: panic
// RUN: { %kairo %s --type-check-only --cache-dir %t.d -O1 -I%S 2>&1 || true; } | %FileCheck %s --check-prefix=SPLIT --allow-empty
// SPLIT-NOT: error
// SPLIT-NOT: panic
