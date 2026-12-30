// Each of the 512 elements of `[x; 512]` in braces of a generic body has the value
// the same braces have at the concrete type, whatever the class that serves the
// instance is: one built from braces, or one with a constructor. `x` is evaluated
// once per element, in order, and before the value of the field after it.

import std::io::println

var calls: i32 = 0

fn next() -> i32 {
    calls += 1
    return calls
}

fn name(q: i32) -> string {
    calls += 1
    return f"{q}:{calls}"
}

struct Point { var x: i32; var y: f32 }

struct <T> ANum { var k: [f32; 512]; var j: i32 = 0 }
struct <T> ANum<*T> { var k: [f64; 512]; var j: i32 = 0 }
struct <T> CNum { var k: [f32; 512]; var j: i32 = 0 }
struct <T> CNum<*T> {
    var k: [f64; 512]
    var j: i32        = 0

    fn CNum(self) {
        self.k = [0.0; 512]
        self.j = 1
    }
}

struct DNum { var k: [f32; 512]; var j: i32 = 0 }
struct ENum { var k: [f64; 512]; var j: i32 = 0 }

struct <T> ANest { var k: [[f32; 32]; 16]; var j: i32 = 0 }
struct <T> ANest<*T> { var k: [[f64; 32]; 16]; var j: i32 = 0 }
struct <T> CNest { var k: [[f32; 32]; 16]; var j: i32 = 0 }
struct <T> CNest<*T> {
    var k: [[f64; 32]; 16]
    var j: i32             = 0

    fn CNest(self) {
        self.k = [[0.0; 32]; 16]
        self.j = 1
    }
}

struct DNest { var k: [[f32; 32]; 16]; var j: i32 = 0 }
struct ENest { var k: [[f64; 32]; 16]; var j: i32 = 0 }

struct <T> AMay { var k: [i32?; 512]; var j: i32 = 0 }
struct <T> AMay<*T> { var k: [i64?; 512]; var j: i32 = 0 }
struct <T> CMay { var k: [i32?; 512]; var j: i32 = 0 }
struct <T> CMay<*T> {
    var k: [i64?; 512]
    var j: i32         = 0

    fn CMay(self) {
        self.k = [null; 512]
        self.j = 1
    }
}

struct DMay { var k: [i32?; 512]; var j: i32 = 0 }
struct EMay { var k: [i64?; 512]; var j: i32 = 0 }

struct <T> AOpt { var k: [i32?; 512]; var j: i32 = 0 }
struct <T> AOpt<*T> { var k: [i32?; 512]; var j: i32 = 0 }
struct <T> COpt { var k: [i32?; 512]; var j: i32 = 0 }
struct <T> COpt<*T> {
    var k: [i32?; 512]
    var j: i32         = 0

    fn COpt(self) {
        self.k = [null; 512]
        self.j = 1
    }
}

struct DOpt { var k: [i32?; 512]; var j: i32 = 0 }
struct EOpt { var k: [i32?; 512]; var j: i32 = 0 }

struct <T> APt { var k: [Point; 512]; var j: i32 = 0 }
struct <T> APt<*T> { var k: [Point; 512]; var j: i32 = 0 }
struct <T> CPt { var k: [Point; 512]; var j: i32 = 0 }
struct <T> CPt<*T> {
    var k: [Point; 512]
    var j: i32          = 0

    fn CPt(self) {
        self.k = [Point { x: 0, y: 0.0 }; 512]
        self.j = 1
    }
}

struct DPt { var k: [Point; 512]; var j: i32 = 0 }
struct EPt { var k: [Point; 512]; var j: i32 = 0 }

struct <T> AStr { var k: [string; 512]; var j: i32 = 0 }
struct <T> AStr<*T> { var k: [string; 512]; var j: i32 = 0 }
struct <T> CStr { var k: [string; 512]; var j: i32 = 0 }
struct <T> CStr<*T> {
    var k: [string; 512]
    var j: i32           = 0

    fn CStr(self) {
        self.k = [""; 512]
        self.j = 1
    }
}

struct DStr { var k: [string; 512]; var j: i32 = 0 }
struct EStr { var k: [string; 512]; var j: i32 = 0 }

fn <T> half_a(t: T, q: i32) -> ANum<T> {
    return ANum<T> { k: [0.1; 512], j: next() }
}

fn <T> half_c(t: T, q: i32) -> CNum<T> {
    return CNum<T> { k: [0.1; 512], j: next() }
}

fn <T> less_a(t: T, q: i32) -> ANum<T> {
    return ANum<T> { k: [-63.1; 512], j: next() }
}

fn <T> less_c(t: T, q: i32) -> CNum<T> {
    return CNum<T> { k: [-63.1; 512], j: next() }
}

fn <T> sum_a(t: T, q: i32) -> ANum<T> {
    return ANum<T> { k: [0.3 - 0.1; 512], j: next() }
}

fn <T> sum_c(t: T, q: i32) -> CNum<T> {
    return CNum<T> { k: [0.3 - 0.1; 512], j: next() }
}

fn <T> cast_a(t: T, q: i32) -> ANum<T> {
    return ANum<T> { k: [q as f32; 512], j: next() }
}

fn <T> cast_c(t: T, q: i32) -> CNum<T> {
    return CNum<T> { k: [q as f32; 512], j: next() }
}

fn <T> call_a(t: T, q: i32) -> ANum<T> {
    return ANum<T> { k: [next() as f32; 512], j: next() }
}

fn <T> call_c(t: T, q: i32) -> CNum<T> {
    return CNum<T> { k: [next() as f32; 512], j: next() }
}

fn <T> grid_a(t: T, q: i32) -> ANest<T> {
    return ANest<T> { k: [[0.1; 32]; 16], j: next() }
}

fn <T> grid_c(t: T, q: i32) -> CNest<T> {
    return CNest<T> { k: [[0.1; 32]; 16], j: next() }
}

fn <T> rows_a(t: T, q: i32) -> ANest<T> {
    return ANest<T> { k: [[next() as f32; 32]; 16], j: next() }
}

fn <T> rows_c(t: T, q: i32) -> CNest<T> {
    return CNest<T> { k: [[next() as f32; 32]; 16], j: next() }
}

fn <T> some_a(t: T, q: i32) -> AMay<T> {
    return AMay<T> { k: [300; 512], j: next() }
}

fn <T> some_c(t: T, q: i32) -> CMay<T> {
    return CMay<T> { k: [300; 512], j: next() }
}

fn <T> none_a(t: T, q: i32) -> AOpt<T> {
    return AOpt<T> { k: [null; 512], j: next() }
}

fn <T> none_c(t: T, q: i32) -> COpt<T> {
    return COpt<T> { k: [null; 512], j: next() }
}

fn <T> point_a(t: T, q: i32) -> APt<T> {
    return APt<T> { k: [Point { x: next(), y: 0.1 }; 512], j: next() }
}

fn <T> point_c(t: T, q: i32) -> CPt<T> {
    return CPt<T> { k: [Point { x: next(), y: 0.1 }; 512], j: next() }
}

fn <T> text_a(t: T, q: i32) -> AStr<T> {
    return AStr<T> { k: [name(q); 512], j: next() }
}

fn <T> text_c(t: T, q: i32) -> CStr<T> {
    return CStr<T> { k: [name(q); 512], j: next() }
}

fn <T> word_a(t: T, q: i32) -> AStr<T> {
    return AStr<T> { k: ["word"; 512], j: next() }
}

fn <T> word_c(t: T, q: i32) -> CStr<T> {
    return CStr<T> { k: ["word"; 512], j: next() }
}

fn half(q: i32) {
    var x: i32 = 0
    calls = 0
    var d = DNum { k: [0.1; 512], j: next() }
    calls = 0
    var e = ENum { k: [0.1; 512], j: next() }
    calls = 0
    var ai = half_a(1, q)
    calls = 0
    var ap = half_a(&x, q)
    calls = 0
    var ci = half_c(1, q)
    calls = 0
    var cp    = half_c(&x, q)
    var wrong = 0
    for var i: usize = 0; i < 512; ++i {
        if ai.k[i] != d.k[i] {
            wrong += 1
        }

        if ap.k[i] != e.k[i] {
            wrong += 1
        }

        if ci.k[i] != d.k[i] {
            wrong += 1
        }

        if cp.k[i] != e.k[i] {
            wrong += 1
        }
    }

    println(
        f"half {wrong} j {d.j} {e.j} {ai.j} {ap.j} {ci.j} {cp.j} last {ai.k[511]} {cp.k[511]}",
    )
}

fn less(q: i32) {
    var x: i32 = 0
    calls = 0
    var d = DNum { k: [-63.1; 512], j: next() }
    calls = 0
    var e = ENum { k: [-63.1; 512], j: next() }
    calls = 0
    var ai = less_a(1, q)
    calls = 0
    var ap = less_a(&x, q)
    calls = 0
    var ci = less_c(1, q)
    calls = 0
    var cp    = less_c(&x, q)
    var wrong = 0
    for var i: usize = 0; i < 512; ++i {
        if ai.k[i] != d.k[i] {
            wrong += 1
        }

        if ap.k[i] != e.k[i] {
            wrong += 1
        }

        if ci.k[i] != d.k[i] {
            wrong += 1
        }

        if cp.k[i] != e.k[i] {
            wrong += 1
        }
    }

    println(
        f"less {wrong} j {d.j} {e.j} {ai.j} {ap.j} {ci.j} {cp.j} last {ai.k[511]} {cp.k[511]}",
    )
}

fn sum(q: i32) {
    var x: i32 = 0
    calls = 0
    var d = DNum { k: [0.3 - 0.1; 512], j: next() }
    calls = 0
    var e = ENum { k: [0.3 - 0.1; 512], j: next() }
    calls = 0
    var ai = sum_a(1, q)
    calls = 0
    var ap = sum_a(&x, q)
    calls = 0
    var ci = sum_c(1, q)
    calls = 0
    var cp    = sum_c(&x, q)
    var wrong = 0
    for var i: usize = 0; i < 512; ++i {
        if ai.k[i] != d.k[i] {
            wrong += 1
        }

        if ap.k[i] != e.k[i] {
            wrong += 1
        }

        if ci.k[i] != d.k[i] {
            wrong += 1
        }

        if cp.k[i] != e.k[i] {
            wrong += 1
        }
    }

    println(
        f"sum {wrong} j {d.j} {e.j} {ai.j} {ap.j} {ci.j} {cp.j} last {ai.k[511]} {cp.k[511]}",
    )
}

fn cast(q: i32) {
    var x: i32 = 0
    calls = 0
    var d = DNum { k: [q as f32; 512], j: next() }
    calls = 0
    var e = ENum { k: [q as f32; 512], j: next() }
    calls = 0
    var ai = cast_a(1, q)
    calls = 0
    var ap = cast_a(&x, q)
    calls = 0
    var ci = cast_c(1, q)
    calls = 0
    var cp    = cast_c(&x, q)
    var wrong = 0
    for var i: usize = 0; i < 512; ++i {
        if ai.k[i] != d.k[i] {
            wrong += 1
        }

        if ap.k[i] != e.k[i] {
            wrong += 1
        }

        if ci.k[i] != d.k[i] {
            wrong += 1
        }

        if cp.k[i] != e.k[i] {
            wrong += 1
        }
    }

    println(
        f"cast {wrong} j {d.j} {e.j} {ai.j} {ap.j} {ci.j} {cp.j} last {ai.k[511]} {cp.k[511]}",
    )
}

fn call(q: i32) {
    var x: i32 = 0
    calls = 0
    var d = DNum { k: [next() as f32; 512], j: next() }
    calls = 0
    var e = ENum { k: [next() as f32; 512], j: next() }
    calls = 0
    var ai = call_a(1, q)
    calls = 0
    var ap = call_a(&x, q)
    calls = 0
    var ci = call_c(1, q)
    calls = 0
    var cp    = call_c(&x, q)
    var wrong = 0
    for var i: usize = 0; i < 512; ++i {
        if ai.k[i] != d.k[i] {
            wrong += 1
        }

        if ap.k[i] != e.k[i] {
            wrong += 1
        }

        if ci.k[i] != d.k[i] {
            wrong += 1
        }

        if cp.k[i] != e.k[i] {
            wrong += 1
        }
    }

    println(
        f"call {wrong} j {d.j} {e.j} {ai.j} {ap.j} {ci.j} {cp.j} last {ai.k[511]} {cp.k[511]}",
    )
}

fn grid(q: i32) {
    var x: i32 = 0
    calls = 0
    var d = DNest { k: [[0.1; 32]; 16], j: next() }
    calls = 0
    var e = ENest { k: [[0.1; 32]; 16], j: next() }
    calls = 0
    var ai = grid_a(1, q)
    calls = 0
    var ap = grid_a(&x, q)
    calls = 0
    var ci = grid_c(1, q)
    calls = 0
    var cp    = grid_c(&x, q)
    var wrong = 0
    for var i: usize = 0; i < 512; ++i {
        if ai.k[i / 32][i % 32] != d.k[i / 32][i % 32] {
            wrong += 1
        }

        if ap.k[i / 32][i % 32] != e.k[i / 32][i % 32] {
            wrong += 1
        }

        if ci.k[i / 32][i % 32] != d.k[i / 32][i % 32] {
            wrong += 1
        }

        if cp.k[i / 32][i % 32] != e.k[i / 32][i % 32] {
            wrong += 1
        }
    }

    println(
        f"grid {wrong} j {d.j} {e.j} {ai.j} {ap.j} {ci.j} {cp.j} last {ai.k[15][31]} {cp.k[15][31]}",
    )
}

fn rows(q: i32) {
    var x: i32 = 0
    calls = 0
    var d = DNest { k: [[next() as f32; 32]; 16], j: next() }
    calls = 0
    var e = ENest { k: [[next() as f32; 32]; 16], j: next() }
    calls = 0
    var ai = rows_a(1, q)
    calls = 0
    var ap = rows_a(&x, q)
    calls = 0
    var ci = rows_c(1, q)
    calls = 0
    var cp    = rows_c(&x, q)
    var wrong = 0
    for var i: usize = 0; i < 512; ++i {
        if ai.k[i / 32][i % 32] != d.k[i / 32][i % 32] {
            wrong += 1
        }

        if ap.k[i / 32][i % 32] != e.k[i / 32][i % 32] {
            wrong += 1
        }

        if ci.k[i / 32][i % 32] != d.k[i / 32][i % 32] {
            wrong += 1
        }

        if cp.k[i / 32][i % 32] != e.k[i / 32][i % 32] {
            wrong += 1
        }
    }

    println(
        f"rows {wrong} j {d.j} {e.j} {ai.j} {ap.j} {ci.j} {cp.j} last {ai.k[15][31]} {cp.k[15][31]}",
    )
}

fn some(q: i32) {
    var x: i32 = 0
    calls = 0
    var d = DMay { k: [300; 512], j: next() }
    calls = 0
    var e = EMay { k: [300; 512], j: next() }
    calls = 0
    var ai = some_a(1, q)
    calls = 0
    var ap = some_a(&x, q)
    calls = 0
    var ci = some_c(1, q)
    calls = 0
    var cp    = some_c(&x, q)
    var wrong = 0
    for var i: usize = 0; i < 512; ++i {
        if (ai.k[i] ?? 9) != (d.k[i] ?? 9) {
            wrong += 1
        }

        if (ap.k[i] ?? 9) != (e.k[i] ?? 9) {
            wrong += 1
        }

        if (ci.k[i] ?? 9) != (d.k[i] ?? 9) {
            wrong += 1
        }

        if (cp.k[i] ?? 9) != (e.k[i] ?? 9) {
            wrong += 1
        }
    }

    println(
        f"some {wrong} j {d.j} {e.j} {ai.j} {ap.j} {ci.j} {cp.j} last {ai.k[511] ?? 9} {cp.k[511] ?? 9}",
    )
}

fn none(q: i32) {
    var x: i32 = 0
    calls = 0
    var d = DOpt { k: [null; 512], j: next() }
    calls = 0
    var e = EOpt { k: [null; 512], j: next() }
    calls = 0
    var ai = none_a(1, q)
    calls = 0
    var ap = none_a(&x, q)
    calls = 0
    var ci = none_c(1, q)
    calls = 0
    var cp    = none_c(&x, q)
    var wrong = 0
    for var i: usize = 0; i < 512; ++i {
        if (ai.k[i] ?? 9) != (d.k[i] ?? 9) {
            wrong += 1
        }

        if (ap.k[i] ?? 9) != (e.k[i] ?? 9) {
            wrong += 1
        }

        if (ci.k[i] ?? 9) != (d.k[i] ?? 9) {
            wrong += 1
        }

        if (cp.k[i] ?? 9) != (e.k[i] ?? 9) {
            wrong += 1
        }
    }

    println(
        f"none {wrong} j {d.j} {e.j} {ai.j} {ap.j} {ci.j} {cp.j} last {ai.k[511] ?? 9} {cp.k[511] ?? 9}",
    )
}

fn point(q: i32) {
    var x: i32 = 0
    calls = 0
    var d = DPt { k: [Point { x: next(), y: 0.1 }; 512], j: next() }
    calls = 0
    var e = EPt { k: [Point { x: next(), y: 0.1 }; 512], j: next() }
    calls = 0
    var ai = point_a(1, q)
    calls = 0
    var ap = point_a(&x, q)
    calls = 0
    var ci = point_c(1, q)
    calls = 0
    var cp    = point_c(&x, q)
    var wrong = 0
    for var i: usize = 0; i < 512; ++i {
        if ai.k[i].x != d.k[i].x || ai.k[i].y != d.k[i].y {
            wrong += 1
        }

        if ap.k[i].x != e.k[i].x || ap.k[i].y != e.k[i].y {
            wrong += 1
        }

        if ci.k[i].x != d.k[i].x || ci.k[i].y != d.k[i].y {
            wrong += 1
        }

        if cp.k[i].x != e.k[i].x || cp.k[i].y != e.k[i].y {
            wrong += 1
        }
    }

    println(
        f"point {wrong} j {d.j} {e.j} {ai.j} {ap.j} {ci.j} {cp.j} last {ai.k[511].x} {ai.k[511].y} {cp.k[511].x} {cp.k[511].y}",
    )
}

fn text(q: i32) {
    var x: i32 = 0
    calls = 0
    var d = DStr { k: [name(q); 512], j: next() }
    calls = 0
    var e = EStr { k: [name(q); 512], j: next() }
    calls = 0
    var ai = text_a(1, q)
    calls = 0
    var ap = text_a(&x, q)
    calls = 0
    var ci = text_c(1, q)
    calls = 0
    var cp    = text_c(&x, q)
    var wrong = 0
    for var i: usize = 0; i < 512; ++i {
        if ai.k[i] != d.k[i] {
            wrong += 1
        }

        if ap.k[i] != e.k[i] {
            wrong += 1
        }

        if ci.k[i] != d.k[i] {
            wrong += 1
        }

        if cp.k[i] != e.k[i] {
            wrong += 1
        }
    }

    println(
        f"text {wrong} j {d.j} {e.j} {ai.j} {ap.j} {ci.j} {cp.j} last {ai.k[511]} {cp.k[511]}",
    )
}

fn word(q: i32) {
    var x: i32 = 0
    calls = 0
    var d = DStr { k: ["word"; 512], j: next() }
    calls = 0
    var e = EStr { k: ["word"; 512], j: next() }
    calls = 0
    var ai = word_a(1, q)
    calls = 0
    var ap = word_a(&x, q)
    calls = 0
    var ci = word_c(1, q)
    calls = 0
    var cp    = word_c(&x, q)
    var wrong = 0
    for var i: usize = 0; i < 512; ++i {
        if ai.k[i] != d.k[i] {
            wrong += 1
        }

        if ap.k[i] != e.k[i] {
            wrong += 1
        }

        if ci.k[i] != d.k[i] {
            wrong += 1
        }

        if cp.k[i] != e.k[i] {
            wrong += 1
        }
    }

    println(
        f"word {wrong} j {d.j} {e.j} {ai.j} {ap.j} {ci.j} {cp.j} last {ai.k[511]} {cp.k[511]}",
    )
}

fn main() -> i32 {
    half(7)
    less(7)
    sum(7)
    cast(7)
    call(7)
    grid(7)
    rows(7)
    some(7)
    none(7)
    point(7)
    text(7)
    word(7)
    return 0
}

// OUT:      half 0 j 1 1 1 1 1 1 last 0.1 0.1
// OUT-NEXT: less 0 j 1 1 1 1 1 1 last -63.1 -63.1
// OUT-NEXT: sum 0 j 1 1 1 1 1 1 last 0.20000002 0.19999999999999998
// OUT-NEXT: cast 0 j 1 1 1 1 1 1 last 7 7
// OUT-NEXT: call 0 j 513 513 513 513 513 513 last 512 512
// OUT-NEXT: grid 0 j 1 1 1 1 1 1 last 0.1 0.1
// OUT-NEXT: rows 0 j 513 513 513 513 513 513 last 512 512
// OUT-NEXT: some 0 j 1 1 1 1 1 1 last 300 300
// OUT-NEXT: none 0 j 1 1 1 1 1 1 last 9 9
// OUT-NEXT: point 0 j 513 513 513 513 513 513 last 512 0.1 512 0.1
// OUT-NEXT: text 0 j 513 513 513 513 513 513 last 7:512 7:512
// OUT-NEXT: word 0 j 1 1 1 1 1 1 last word word

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --input-file=%t.out
