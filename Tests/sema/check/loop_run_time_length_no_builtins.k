// A loop over an array whose length is known only at run time counts through
// the array's slice view. A build without the builtin library has no slice, so
// the loop is an error at the array; a fixed length loops without it.
eval fn len() -> usize = 3

fn fixed() -> i32 {
    var a: [i32; 3] = [1, 2, 3]
    var s: i32 = 0
    for x in a { s += x }
    return s
}

fn run_time(n: usize) -> i32 {
    var a: [i32; n]
    var s: i32 = 0
    for x in a { s += x }
    return s
}

fn computed(const a: [i32; len()]) -> i32 {
    var s: i32 = 0
    for x in a { s += x }
    return s
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only --freestanding --no-builtins --no-oslib --no-syslib --no-stdlib 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: loop_run_time_length_no_builtins.k:16:14: error [SC032E]: this expression needs the 'Slice' lang item, which is not bound in this build
