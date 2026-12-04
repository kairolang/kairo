// `import cxx::...` binds the C++ entity its path names under the last
// segment, or under its `as` name, the way a named import binds a Kairo
// declaration: a class template, a function, a namespace, a name inside a
// nested namespace, and the brace list. Each `::` step searches every header
// that opens the namespace: `vector`, `sqrt`, `pair` and `chrono` are
// declared in different openings of `std`.

ffi "c++" import "vector"
ffi "c++" import "cmath"
ffi "c++" import "chrono"
ffi "c++" import "utility"

import cxx::std::vector
import cxx::std::vector as Vec
import cxx::std::{sqrt, pair as Pair}
import cxx::std::chrono
import cxx::std::chrono::{seconds}

fn main() -> i32 {
    var v: vector<i32>
    v.push_back(4)
    var w: Vec<i32>
    w.push_back(5)
    var p: Pair<i32, i32>
    p.first = 3
    var r = sqrt(16.0)
    var d = chrono::seconds(2)
    var e = seconds(30)
    return (v.size() as i32) + (w.size() as i32) + p.first + (r as i32) + (d.count() as i32) + (e.count() as i32)
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --allow-empty --check-prefix=QUIET
// QUIET-NOT: {{error|warning}} [
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 42
