import self::util::{help}
import self::shapes::{hidd}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// A selective import of the beginning of one name the module declares gets
// "did you mean" for it; the beginning of a `priv` name gets nothing.
// RUN: cd %S && { %kairo beginning_selective.k --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not=R078N
// CHECK:      beginning_selective.k:1:21: error [R015E]: 'help' is not declared in module 'util'
// CHECK-NEXT: fix-it:"{{.*}}beginning_selective.k":{1:21-1:25}:"helper"
// CHECK-NEXT: beginning_selective.k:1:21: note [R078N]: did you mean 'helper'?
// CHECK-NEXT: util.k:1:8: note [R078N]: 'helper' is declared here
// CHECK-NEXT: beginning_selective.k:2:23: error [R015E]: 'hidd' is not declared in module 'shapes'
