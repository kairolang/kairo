// An enum with payloads may be a union's first field. The enum has no
// default, so the union's zeroing default goes on the next field that has
// one: a union with no initializer is all zero bytes, read here through
// that field, and a field written by name reads back what it was given.

import std::io::println

enum Shape {
    Dot,
    Circle { r: f32 },
}

union V {
    var s: Shape
    var f: f32
}

fn radius(s: Shape) -> f32 {
    return match s {
        case .Circle(const r) => r
        case .Dot => -1.0
    }
}

fn main() -> i32 {
    var z: V
    println(f"zero {z.f}")

    var v = V { f: 1.5 }
    println(f"f {v.f}")

    v.s = .Circle { r: 2.5 }
    println(f"radius {radius(v.s)}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK: zero 0
// CHECK-NEXT: f 1.5
// CHECK-NEXT: radius 2.5
