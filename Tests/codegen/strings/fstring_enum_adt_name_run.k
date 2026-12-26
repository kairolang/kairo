// An enum with payloads prints its variant's name and the value's address:
// alone, through a function with an inferred type, as a struct's field, from
// another module, as an instance of a generic enum, and where the variant is
// told by a niche of a payload. A width pads the text as one.

import inputs::enum_name_lib::*
import std::io::println

enum Shape {
    Dot,
    Round { r: i32 },
    Box { w: i32, h: i32 },
}

enum <T> Opt {
    Some { v: T },
    Nil,
}

// The variant is told by the pointer.
enum Link {
    End,
    At { p: *i32 },
}

struct Holder {
    var s: Shape = Shape::Dot
}

fn <T> show(const x: T) -> string {
    return f"{x}"
}

fn main() -> i32 {
    var n = 5
    var s = Shape::Round { r: 1 }
    println(f"{s}")
    println(show(s))
    println(f"{s:?}")
    println(f"{Shape::Dot}")
    println(f"{Shape::Box { w: 1, h: 2 }}")
    println(f"{Holder { s: Shape::Dot }}")
    println(f"{Event::Key { code: 3 }}")
    println(f"{Opt<i32>::Some { v: 4 }}")
    println(f"{Link::End}")
    println(f"{Link::At { p: &n }}")
    println(f"[{s:<60}]")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      Shape::Round @ 0x{{[0-9a-f]+}}
// CHECK-NEXT: Shape::Round @ 0x{{[0-9a-f]+}}
// CHECK-NEXT: Shape::Round @ 0x{{[0-9a-f]+}}
// CHECK-NEXT: Shape::Dot @ 0x{{[0-9a-f]+}}
// CHECK-NEXT: Shape::Box @ 0x{{[0-9a-f]+}}
// CHECK-NEXT: Holder { s: Shape::Dot @ 0x{{[0-9a-f]+}} }
// CHECK-NEXT: Event::Key @ 0x{{[0-9a-f]+}}
// CHECK-NEXT: Opt<i32>::Some @ 0x{{[0-9a-f]+}}
// CHECK-NEXT: Link::End @ 0x{{[0-9a-f]+}}
// CHECK-NEXT: Link::At @ 0x{{[0-9a-f]+}}
// CHECK-NEXT: [Shape::Round @ 0x{{[0-9a-f]+ +}}]
