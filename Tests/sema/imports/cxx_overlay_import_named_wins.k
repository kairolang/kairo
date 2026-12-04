// A named `import cxx::std::vector` beats a wildcard import that brings a
// Kairo `vector`, as a named import of a Kairo declaration does: nothing to
// report, and `vector` is the C++ class template.

ffi "c++" import "vector"

import geo::*
import cxx::std::vector

fn main() -> i32 {
    var v: vector<i32>
    v.push_back(1)
    var p = pair { first: 40 }
    return (v.size() as i32) + p.first + 1
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s -I %S/inputs/cxx_overlay_import --type-check-only 2>&1 || true; } | %FileCheck %s --allow-empty --check-prefix=QUIET
// QUIET-NOT: {{error|warning}} [
// RUN: rm -f %t.exe
// RUN: %kairo %s -I %S/inputs/cxx_overlay_import -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 42
