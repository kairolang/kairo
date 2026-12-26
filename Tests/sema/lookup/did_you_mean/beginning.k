import self::shapes::*

fn hiddle() -> i32 { return 3 }

fn main() -> i32 {
    var v: Vault = Vault(1)
    var a = v.secr
    var b = visib()
    var c = hidd()
    return 0
}

// --- lit wiring -----------------------------------------------------------
// The beginning of a `priv` field of another file's class suggests nothing.
// A `priv` function of another file is not counted beside the one visible
// name that begins the same way.
// RUN: cd %S && { %kairo beginning.k --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not=R078N
// CHECK:      beginning.k:7:15: error [R025E]: no member named 'secr' in 'Vault'
// CHECK-NEXT: beginning.k:8:13: error [R020E]: use of undeclared identifier 'visib'
// CHECK-NEXT: fix-it:"{{.*}}beginning.k":{8:13-8:18}:"visible"
// CHECK-NEXT: beginning.k:8:13: note [R078N]: did you mean 'visible'?
// CHECK-NEXT: shapes.k:8:8: note [R078N]: 'visible' is declared here
// CHECK-NEXT: beginning.k:9:13: error [R020E]: use of undeclared identifier 'hidd'
// CHECK-NEXT: fix-it:"{{.*}}beginning.k":{9:13-9:17}:"hiddle"
// CHECK-NEXT: beginning.k:9:13: note [R078N]: did you mean 'hiddle'?
// CHECK-NEXT: beginning.k:3:4: note [R078N]: 'hiddle' is declared here
