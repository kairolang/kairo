import self::util::{helpr}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// A name a selective import does not find gets "did you mean" for a name
// the source module declares.
// RUN: cd %S && { %kairo selective.k --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not=R078N
// CHECK:      selective.k:1:21: error [R015E]: 'helpr' is not declared in module 'util'
// CHECK-NEXT: fix-it:"{{.*}}selective.k":{1:21-1:26}:"helper"
// CHECK-NEXT: selective.k:1:21: note [R078N]: did you mean 'helper'?
// CHECK-NEXT: util.k:1:8: note [R078N]: 'helper' is declared here
