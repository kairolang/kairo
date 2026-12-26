// An element whose f-string text is its type and address prints that in a container too: a class with neither `repr()`
// nor `op as` to string, an enum with payloads, a tuple, a pointer, a union, and a struct's field of these. A fixed
// array prints so as an element: its bytes are never read as text.

import std::io::println

class Bare {
    var n: i32
    fn Bare(self, n: i32) {
        self.n = n
    }
}

enum Shape { Dot, Circle { r: i32 } }

union Word {
    var a: i32
    var b: f32
}

struct Tagged { var w: Word }

fn <T> text(const x: T) -> string {
    return f"{x}"
}

fn main() -> i32 {
    var quiet: [bool?]    = [true, null]
    var rows:  [[i32; 2]] = [[1, 2]]
    println(f"{quiet.size() + rows.size()}")
    var b: [Bare] = [Bare(1), Bare(2)]
    println(f"{b[0]}|{b}")
    var m: {i32: Bare}
    m.insert(1, Bare(3))
    println(f"{m}")
    var s: [Shape] = [Shape::Circle { r: 2 }]
    println(f"{s}")
    var t: [(i32, string)] = [(1, "x")]
    println(f"{t}")
    var n:  i32    = 4
    var *p         = &n
    var ps: [*i32] = [p]
    println(f"{p}|{ps}")
    var w: [Word] = [Word { a: 1 }]
    println(f"{w}")
    println(f"{w[0]}|{text(w[0])}")
    var tw: [Tagged] = [Tagged { w: Word { a: 1 } }]
    println(f"{tw}")
    var bytes: [[u8; 4]] = [[65, 66, 67, 68], [69, 70, 71, 72]]
    println(f"{bytes}")
    var mb: {string: [u8; 4]} = {"k": [65, 66, 67, 68]}
    println(f"{mb}")
    var maybe: [[i32; 2]?] = [[5, 6], null]
    println(f"{maybe}")
    var text: [[u8; 4]?] = [[65, 66, 67, 68]]
    println(f"{text}")
    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
//      CHECK: {{^}}3{{$}}
// CHECK-NEXT: {{^}}Bare @ [[A:0x[0-9a-f]+]]|[Bare @ [[A]], Bare @ 0x{{[0-9a-f]+}}]{{$}}
// CHECK-NEXT: {{^}}{1: Bare @ 0x{{[0-9a-f]+}}}{{$}}
// CHECK-NEXT: {{^}}[Shape::Circle @ 0x{{[0-9a-f]+}}]{{$}}
// CHECK-NEXT: {{^}}[(i32, string) @ 0x{{[0-9a-f]+}}]{{$}}
// CHECK-NEXT: {{^}}i32 @ [[P:0x[0-9a-f]+]]|[i32 @ [[P]]]{{$}}
// CHECK-NEXT: {{^}}[Word @ 0x{{[0-9a-f]+}}]{{$}}
// CHECK-NEXT: {{^}}Word @ [[W:0x[0-9a-f]+]]|Word @ [[W]]{{$}}
// CHECK-NEXT: {{^}}[Tagged { w: Word @ 0x{{[0-9a-f]+}} }]{{$}}
// CHECK-NEXT: {{^}}{{\[\[}}u8; 4] @ 0x{{[0-9a-f]+}}, [u8; 4] @ 0x{{[0-9a-f]+}}]{{$}}
// CHECK-NEXT: {{^}}{"k": [u8; 4] @ 0x{{[0-9a-f]+}}}{{$}}
// CHECK-NEXT: {{^}}{{\[\[}}i32; 2] @ 0x{{[0-9a-f]+}}, null]{{$}}
// CHECK-NEXT: {{^}}{{\[\[}}u8; 4] @ 0x{{[0-9a-f]+}}]{{$}}
