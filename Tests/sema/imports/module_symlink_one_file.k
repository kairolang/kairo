// One file under two spellings is one module. A file reached through a
// symlink (to it, or to a directory on its path) and through its real path
// in one compile is loaded once, so its declarations exist once.
//
// The library case: the builtin library's module.k named through a symlink
// to Lib. The driver keeps the builtin root symlink-free, so the prelude
// reaches the real module.k while the entry is the linked spelling; as two
// files they define every macro of the library twice (S040E, then R013E).
//
// The user case: geo/shapes.k imported as `geo::shapes` from the real root
// and as `self::shapes` by mk.k, which -I reaches through a link to geo. As
// two files they make `Pt` two classes, and mk::make()'s Pt does not convert
// to the Pt shapes::take() wants (SC063E).

import geo::shapes
import mk

fn main() -> i32 {
    return shapes::take(mk::make()) - 42
}

// --- lit wiring -----------------------------------------------------------
// `ln -s` needs a privilege a Windows host does not grant by default.
// UNSUPPORTED: system-windows
// RUN: rm -rf %t.d && mkdir -p %t.d/real/geo
// RUN: ln -s %S/../../../Lib %t.d/lib
// RUN: ln -s %t.d/real %t.d/link
// RUN: printf 'pub class Pt {\n    pub var x: i32 = 0\n}\n\npub fn take(p: Pt) -> i32 {\n    return p.x\n}\n' > %t.d/real/geo/shapes.k
// RUN: printf 'import self::shapes\n\npub fn make() -> shapes::Pt {\n    var p = shapes::Pt()\n    p.x = 42\n    return p\n}\n' > %t.d/real/geo/mk.k
//
// RUN: { %kairo %t.d/lib/builtin/module.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=LIB --allow-empty
// LIB-NOT: error
//
// RUN: { %kairo %s -I %t.d/real -I %t.d/link/geo --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=USER --allow-empty
// USER-NOT: error
