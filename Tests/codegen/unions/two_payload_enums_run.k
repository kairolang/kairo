// A union whose fields are all enums with payloads has no field a default
// can build: it is built by naming the field it holds, and either field
// is written and read back through it.

import std::io::println

enum Shape {
    Dot,
    Circle { r: f32 },
}

enum Op {
    Add { a: i32 },
    Nop,
}

union Either {
    var s: Shape
    var o: Op
}

fn radius(s: Shape) -> f32 {
    return match s {
        case .Circle(const r) => r
        case .Dot => -1.0
    }
}

fn operand(o: Op) -> i32 {
    return match o {
        case .Add(const a) => a
        case .Nop => -1
    }
}

fn main() -> i32 {
    var e = Either { o: .Add { a: 9 } }
    println(f"add {operand(e.o)}")

    e.s = .Circle { r: 4.5 }
    println(f"radius {radius(e.s)}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK: add 9
// CHECK-NEXT: radius 4.5
