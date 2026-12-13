// A union's default is zero bytes, whatever its fields: with every field an
// enum with payloads, `var e: E` still builds and reads as the zero tag
// (the first variant) through either field.

import std::io::println

enum Shape {
    Dot,
    Circle { r: f32 },
}

union E {
    var a: Shape
    var b: Shape
}

fn kind(s: Shape) -> i32 {
    return match s {
        case .Dot => 0
        case .Circle(const r) => (r * 0.0) as i32 + 1
    }
}

fn main() -> i32 {
    var e: E
    println(f"a {kind(e.a)}")
    println(f"b {kind(e.b)}")
    e.b = .Circle { r: 2.5 }
    println(f"b {kind(e.b)}")
    return kind(e.a) - 1 // a and b overlay: writing b made a a circle too
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: { %t.exe; echo "exit $?"; } | %FileCheck %s --match-full-lines
// CHECK: a 0
// CHECK-NEXT: b 0
// CHECK-NEXT: b 1
// CHECK-NEXT: exit 0
