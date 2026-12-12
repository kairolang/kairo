// An enum with payloads as a union's last field: the first field takes the
// union's zeroing default as it would with no enum at all.

import std::io::println

enum Shape {
    Dot,
    Circle { r: f32 },
}

union V {
    var f: f32
    var s: Shape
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

    var v = V { s: .Circle { r: 3.5 } }
    println(f"radius {radius(v.s)}")

    v.f = 0.25
    println(f"f {v.f}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK: zero 0
// CHECK-NEXT: radius 3.5
// CHECK-NEXT: f 0.25
