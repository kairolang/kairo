// A record with no `repr()` and no `op as` to string prints its address, `<name> @ 0x<hex>`, and that text takes
// the hole's width, fill and alignment as one unit, right-aligned by default. The address differs per run, so each
// padded hole is compared with the same spec applied to the unpadded text as a string, and the printed lines are
// checked for where the fill sits.

import std::io::*

var CODE: i32 = 0

fn ck(const got: string, const want: string, id: i32, const name: string) {
    if !(got == want) {
        println(f"FAIL {name}: got [{got}] want [{want}]")
        if CODE == 0 {
            CODE = id
        }
    }
}

class Bare {
    pub var v: i32
}

fn main() -> i32 {
    var z     = Bare { v: 1 }
    var plain = f"{z}"
    ck(f"{z:>40}", f"{plain:>40}", 1, "right")
    ck(f"{z:<40}", f"{plain:<40}", 2, "left")
    ck(f"{z:^40}", f"{plain:^40}", 3, "centre")
    ck(f"{z:40}", f"{plain:>40}", 4, "default is right")
    ck(f"{z:*>40}", f"{plain:*>40}", 5, "right with a fill")
    ck(f"{z:*^41}", f"{plain:*^41}", 6, "centre with a fill, odd pad")
    ck(f"{z:→<40}", f"{plain:→<40}", 7, "multi-byte fill")
    ck(f"{z:3}", plain, 8, "width below the text never truncates")
    var padded = f"{z:>40}"
    ck(f"{padded.codepoints()}", "40", 9, "total width")

    println(f"[{z:*>40}]")
    println(f"[{z:*<40}]")
    println(f"[{z:*^40}]")
    println(f"[{z:→>40}]")
    println(f"<{z:*>40}>{z:*>40}<")
    if CODE == 0 {
        println("ok")
    }

    return CODE
}

// --- lit wiring ---
// RUN: rm -rf %t.d %t.exe %t.o2.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// RUN: %kairo %s -O2 -o %t.o2.exe --cache-dir %t.d
// RUN: %t.o2.exe | %FileCheck %s
// CHECK-NOT: FAIL
// CHECK: {{^}}[{{\*+}}Bare @ 0x{{[0-9a-f]+}}]{{$}}
// CHECK-NEXT: {{^}}[Bare @ 0x{{[0-9a-f]+\*+}}]{{$}}
// CHECK-NEXT: {{^}}[{{\*+}}Bare @ 0x{{[0-9a-f]+\*+}}]{{$}}
// CHECK-NEXT: {{^}}[{{(→)+}}Bare @ 0x{{[0-9a-f]+}}]{{$}}
// CHECK-NEXT: {{^}}<{{\*+}}Bare @ 0x{{[0-9a-f]+}}>{{\*+}}Bare @ 0x{{[0-9a-f]+}}<{{$}}
// CHECK-NEXT: ok
