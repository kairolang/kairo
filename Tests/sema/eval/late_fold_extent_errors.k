// An array extent that reads a constant a deferred `eval if` declares waits
// for the late fold. A record holding such an array has no layout until
// then, so an `eval if` reading that layout to decide the very constant
// never folds: it is reported once, and the waiting extent adds nothing.
// A name only the untaken branch declares is undeclared in the extent too.
struct Rec {
    var a: [u8; Z]
}

eval if sizeof Rec == 4 {
    eval Z = 8
} else {
    eval Z = 4
}

eval if sizeof u32 == 4 {
    eval KEPT = 1
} else {
    eval GONE = 2
}

fn main() -> i32 {
    var b: [u8; KEPT]
    var c: [u8; GONE]
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="warning ["
// CHECK-DAG: late_fold_extent_errors.k:10:9: error [SC230E]: the condition of an 'eval if' outside a function body must fold once types are resolved; it reads the members of 'Rec', which an 'eval if' that is not decided yet chooses
// CHECK-DAG: late_fold_extent_errors.k:24:17: error [R020E]: use of undeclared identifier 'GONE'
