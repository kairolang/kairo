// A pointer hole takes width, fill and alignment: its text, `<pointee> @ 0x<hex>` or `&null`, is padded as one
// unit, right-aligned by default; fill goes only before and after it, never inside. The pointers here hold fixed
// addresses, so the text is exact.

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

fn main() -> i32 {
    var q: unsafe *i32 = &null
    unsafe {
        q = 0x1234 as unsafe *i32
    }

    // "i32 @ 0x1234" is 12 codepoints.
    ck(f"{q}", "i32 @ 0x1234", 1, "no spec")
    ck(f"[{q:>20}]", "[        i32 @ 0x1234]", 2, "right")
    ck(f"[{q:<20}]", "[i32 @ 0x1234        ]", 3, "left")
    ck(f"[{q:^20}]", "[    i32 @ 0x1234    ]", 4, "centre")
    ck(f"[{q:20}]", "[        i32 @ 0x1234]", 5, "default is right")
    ck(f"[{q:*>20}]", "[********i32 @ 0x1234]", 6, "right with a fill")
    ck(
        f"[{q:*^21}]",
        "[****i32 @ 0x1234*****]",
        7,
        "centre with a fill, odd pad",
    )

    ck(f"[{q:→<15}]", "[i32 @ 0x1234→→→]", 8, "multi-byte fill")
    ck(f"[{q:5}]", "[i32 @ 0x1234]", 9, "width below the text never truncates")
    ck(f"[{q:12}]", "[i32 @ 0x1234]", 10, "width equal to the text")

    var big: unsafe *u8 = &null
    unsafe {
        big = 0xdeadbeef as unsafe *u8
    }

    ck(f"[{big:>20}]", "[     u8 @ 0xdeadbeef]", 11, "eight hex digits")

    var np: unsafe *i32 = &null
    ck(f"[{np:>8}]", "[   &null]", 12, "null, right")
    ck(f"[{np:-^9}]", "[--&null--]", 13, "null, centre with a fill")
    ck(f"[{np:3}]", "[&null]", 14, "null, width below the text")
    ck(f"[{np:8}]", "[   &null]", 15, "null, default is right")

    println(f"[{q:*>20}]")
    println(f"[{q:*<20}]")
    println(f"[{q:*^20}]")
    if CODE == 0 {
        println("ok")
    }

    return CODE
}

// --- lit wiring ---
// RUN: rm -rf %t.d %t.exe %t.o2.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines
// RUN: %kairo %s -O2 -o %t.o2.exe --cache-dir %t.d
// RUN: %t.o2.exe | %FileCheck %s --match-full-lines
// CHECK-NOT: FAIL
// CHECK:      [********i32 @ 0x1234]
// CHECK-NEXT: [i32 @ 0x1234********]
// CHECK-NEXT: [****i32 @ 0x1234****]
// CHECK-NEXT: ok
