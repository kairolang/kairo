import self::utill

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// An import path that names no file gets "did you mean" for a module beside
// the segment that went wrong, with the fix-it rewriting that segment.
// RUN: cd %S && { %kairo path.k --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not=R078N
// CHECK:      path.k:1:1: error [R011E]: failed to resolve import path 'self::utill'
// CHECK-NEXT: fix-it:"{{.*}}path.k":{1:14-1:19}:"util"
// CHECK-NEXT: path.k:1:14: note [R078N]: did you mean 'util'?
