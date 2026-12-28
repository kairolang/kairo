// A specialization and its base each have a field of the same name: braces in
// a generic body give the value to the field of the class they name. A
// control for base_field_name_reject.k, where only the base has the field.

import std::io::println

class <T> B { pub var k: i32 = 4; pub var w: i32 = 9 }
class <T> B<*T> { pub var w: i32 = 9; pub var q: *i32; pub var k: i32 = 4 }

class <T> G { pub var k: i32 = 0; pub var z: i32 = 1 }
class <T> G<*T> derives B<T> { pub var z: i32 = 2; pub var q: *i32; pub var k: i32 = 3 }

fn <T> make(t: T) -> i32 {
    var g = G<T> { k: 7, z: 8 }
    return g.k * 10 + g.z
}

fn <T> whole(t: T, p: *i32) -> G<*T> {
    return G<*T> { k: 7, z: 8, q: p }
}

fn main() -> i32 {
    var x: i32 = 5
    println(f"primary {make(1)} partial {make(&x)}")
    var h = whole(1, &x)
    println(f"whole {h.k} {h.z} {h.w}")
    return 0
}

// OUT: primary 78 partial 78
// OUT-NEXT: whole 7 8 9

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --input-file=%t.out
