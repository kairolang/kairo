// A bare name that is a C macro of the file's headers is no macro use:
// the error says to write `NAME!`, with the edit.

ffi "c" import "shapes.h"

fn main() -> i32 {
    return BIG
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: fixit.k:7:12: error [R020E]: use of undeclared identifier 'BIG'
// CHECK-NEXT: fix-it:"{{.*}}fixit.k":{7:15-7:15}:"!"
