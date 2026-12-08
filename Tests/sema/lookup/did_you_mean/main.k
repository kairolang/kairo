import self::shapes::*
import self::geom

fn main() -> i32 {
    var v: Vault = Vault(1)
    var a = v.secrte
    var b = hiden()
    var c = helper()
    var d = geom::aera()
    return 0
}

// --- lit wiring -----------------------------------------------------------
// A near miss of a name the file cannot see names the reason instead of
// "did you mean" (a `priv` field of another file's class, a `priv` function
// a wildcard import reaches); a name declared in a file this one reaches
// only through another file's import gets the import fix-it; a module's
// member gets "did you mean".
// RUN: cd %S && { %kairo main.k --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not=R078N
// CHECK:      main.k:6:15: error [R025E]: no member named 'secrte' in 'Vault'
// CHECK-NEXT: shapes.k:2:14: note [R078N]: field 'secret' of 'Vault' is private
// CHECK-NEXT: main.k:7:13: error [R020E]: use of undeclared identifier 'hiden'
// CHECK-NEXT: shapes.k:6:4: note [R078N]: 'hidden' is private to its file: a declaration with no visibility keyword is 'priv' when its file has no module.k above it
// CHECK-NEXT: main.k:8:13: error [R020E]: use of undeclared identifier 'helper'
// CHECK-NEXT: fix-it:"{{.*}}main.k":{2:18-2:18}:"\nimport self::util::helper"
// CHECK-NEXT: util.k:1:8: note [R078N]: 'helper' is declared in 'util.k'; import it to use it
// CHECK-NEXT: main.k:9:19: error [R025E]: no member named 'aera' in module 'geom'
// CHECK-NEXT: fix-it:"{{.*}}main.k":{9:19-9:23}:"area"
// CHECK-NEXT: main.k:9:19: note [R078N]: did you mean 'area'?
// CHECK-NEXT: geom.k:3:8: note [R078N]: 'area' is declared here
