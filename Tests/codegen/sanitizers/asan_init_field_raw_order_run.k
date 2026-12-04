// An initializer built field by field in a local's storage
// (codegen/sequence/init_field_raw_order_run.k), under AddressSanitizer,
// with fields that own heap blocks: a string, an array and a class that
// can be neither copied nor moved. Each `at` leaves the build at one
// written field. A block freed twice, read after its owner was destroyed,
// or a field built outside the local's storage is reported and fails the
// run; `made` and `gone` show that every field built was destroyed once.

import std::io::println

var made: i32 = 0
var gone: i32 = 0

class Buf {
    pub var xs: [i32]
    fn Buf(self) { made += 1 }
    fn Buf(self, n: i32) {
        made += 1
        for var i = 0; i < n; i += 1 {
            self.xs.push(i)
        }
    }

    @copy fn Buf(self, const other: Self) = delete
    @move fn Buf(self, other: Self) = delete
    fn op finally(self) { gone += 1 }
}

struct Oops { var code: i32 }

fn may(at: i32, here: i32) panic(Oops) -> i32 {
    if at == here { panic Oops { code: here } }
    return here
}

fn text(at: i32, here: i32) panic(Oops) -> string {
    if at == here { panic Oops { code: here } }
    return f"a string long enough to own a heap block, number {here}"
}

struct Rec { var n: i32; var name: string; var b: Buf; var tail: [i32]; var c: Buf }
struct Outer { var n: i32; var r: Rec; var two: [Buf; 2] }

fn flat(at: i32) panic(Oops) -> i32 {
    var r = Rec { c: Buf(may(at, 1) + 40), tail: [may(at, 2), 2, 3], b: Buf(may(at, 3) + 60), name: text(at, 4), n: may(at, 5) }
    return r.n + (r.name.size() as i32) + (r.b.xs.size() as i32) + (r.tail.size() as i32) + (r.c.xs.size() as i32)
}

fn nested(at: i32) panic(Oops) -> i32 {
    var o = Outer { two: [Buf(may(at, 1) + 10), Buf(may(at, 2) + 10)], r: Rec { c: Buf(may(at, 3) + 40), tail: [may(at, 4)], b: Buf(60), name: text(at, 5), n: may(at, 6) }, n: may(at, 7) }
    return o.n + (o.r.name.size() as i32) + (o.r.c.xs.size() as i32) + (o.two[1].xs.size() as i32)
}

fn main() -> i32 {
    var bad = 0
    for var at = 0; at <= 5; at += 1 {
        var r = 0
        try { r = flat(at) } catch e: Oops { r = -e.code }
        println(f"flat {at}: {r} made {made} gone {gone}")
        if made != gone { bad += 1 }
    }

    for var at = 0; at <= 7; at += 1 {
        var r = 0
        try { r = nested(at) } catch e: Oops { r = -e.code }
        println(f"nested {at}: {r} made {made} gone {gone}")
        if made != gone { bad += 1 }
    }

    println(f"bad {bad}")
    return bad
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: asan-runtime, run-x86_64-linux-gnu
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s --target=x86_64-linux-gnu -g -fsanitize-address --heaplib=libc --sanitizer-runtime-dir=%sanitizer_rt -o %t.exe --cache-dir %t.d/k
// RUN: env ASAN_OPTIONS=detect_leaks=0 %t.exe > %t.d/out.txt 2>&1
// RUN: %FileCheck %s < %t.d/out.txt
// CHECK-NOT: AddressSanitizer
// CHECK:      flat 0: {{[0-9]+}} made 2 gone 2
// CHECK-NEXT: flat 1: -1 made 2 gone 2
// CHECK-NEXT: flat 2: -2 made 3 gone 3
// CHECK-NEXT: flat 3: -3 made 4 gone 4
// CHECK-NEXT: flat 4: -4 made 6 gone 6
// CHECK-NEXT: flat 5: -5 made 8 gone 8
// CHECK-NEXT: nested 0: {{[0-9]+}} made 12 gone 12
// CHECK-NEXT: nested 1: -1 made 12 gone 12
// CHECK-NEXT: nested 2: -2 made 13 gone 13
// CHECK-NEXT: nested 3: -3 made 15 gone 15
// CHECK-NEXT: nested 4: -4 made 18 gone 18
// CHECK-NEXT: nested 5: -5 made 22 gone 22
// CHECK-NEXT: nested 6: -6 made 26 gone 26
// CHECK-NEXT: nested 7: -7 made 30 gone 30
// CHECK-NEXT: bad 0
// CHECK-NOT: AddressSanitizer
