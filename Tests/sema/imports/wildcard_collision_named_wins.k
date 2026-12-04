// A named import beats a wildcard one, in either order: `import wa::S`
// before `import wb::*`, and `import wa::C` after it, each mean wa's
// declaration, with nothing to report. The macro m! the same way.
// `import wa::*` beside them changes nothing: it brings the same S and C.

import wa::S
import wb::*
import wa::C
import wa::m!
import wa::*

fn main() -> i32 {
    var c = C()
    var s = S { x: 39 }
    return c.x + s.x + m! + 1
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s -I %S/inputs/wildcard_collision --type-check-only 2>&1 || true; } | %FileCheck %s --allow-empty --check-prefix=QUIET
// QUIET-NOT: error
// RUN: rm -f %t.exe
// RUN: %kairo %s -I %S/inputs/wildcard_collision -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 42
