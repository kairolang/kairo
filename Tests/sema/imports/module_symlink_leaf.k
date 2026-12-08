// A file that is a symlink, in a directory whose real path the compile has
// already resolved, is still the file it links to. mk/mk.k is loaded first,
// so mk/ is known; mk/shapes.k, its `self::shapes`, links to geo/shapes.k,
// which main.k imports as `geo::shapes`. As one file `Pt` is one class; as
// two, mk::make()'s Pt does not convert to the Pt shapes::take() wants
// (SC063E).

import geo::shapes
import mk

fn main() -> i32 {
    return shapes::take(mk::make()) - 42
}

// --- lit wiring -----------------------------------------------------------
// `ln -s` needs a privilege a Windows host does not grant by default.
// UNSUPPORTED: system-windows
// RUN: rm -rf %t.d && mkdir -p %t.d/real/geo %t.d/real/mk
// RUN: printf 'pub class Pt {\n    pub var x: i32 = 0\n}\n\npub fn take(p: Pt) -> i32 {\n    return p.x\n}\n' > %t.d/real/geo/shapes.k
// RUN: printf 'import self::shapes\n\npub fn make() -> shapes::Pt {\n    var p = shapes::Pt()\n    p.x = 42\n    return p\n}\n' > %t.d/real/mk/mk.k
// RUN: ln -s ../geo/shapes.k %t.d/real/mk/shapes.k
// RUN: { %kairo %s -I %t.d/real -I %t.d/real/mk --type-check-only 2>&1 || true; } | %FileCheck %s --allow-empty
// CHECK-NOT: error
