// A nullable pointer instance first named in another search root, by a TU
// that never uses it, is defined by a TU that does; the program links.

import ast::Node::*
import fmt::Fmt::*

fn main() -> i32 {
    var s = Foo { x: 2 }
    return try_it(1, null) + try_it(2, &s) + use_foo(&s) - 7
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -I %S/lib -I %S -o %t.exe --cache-dir %t.d
// RUN: %t.exe
