// `x as E` into a closed plain enum without `derives` takes any integer
// type: the word is the compiler's, so the source never has to name it. A
// constant is checked against the variants (SC252E). An enum with `derives`
// and an `@open` one keep the exact rule (SC127E).

enum Color { Red, Green, Blue }
enum Mid { A = 1, B = 4000 }
enum Typed derives u8 { X, Y }
@open enum Sig { Hup, Int }

const SEVEN: u32 = 7

fn ok(a: i8, b: i16, c: i32, d: i64, e: u16, f: u32, g: u64, h: usize, i: u8) -> u64 {
    var p = a as Color
    var q = b as Color
    var r = c as Color
    var s = d as Color
    var t = e as Color
    var u = f as Color
    var v = g as Color
    var w = h as Color
    var x = i as Mid
    var y = g as Mid
    var z = 4000u64 as Mid
    return (p as u64) + (q as u64) + (r as u64) + (s as u64) + (t as u64) + (u as u64) + (v as u64) + (w as u64) +
        (x as u64) + (y as u64) + (z as u64)
}

fn bad(f: u32, g: u64) {
    var a = SEVEN as Color
    var b = 3u64 as Color
    var c = f as Typed
    var d = g as Sig
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK-NOT: {{error|warning}}
// CHECK: enum_cast_into_any_int.k:30:13: error [SC252E]: 7 is not a value of 'Color': a closed enum holds only its variants' values
// CHECK: enum_cast_into_any_int.k:31:13: error [SC252E]: 3 is not a value of 'Color': a closed enum holds only its variants' values
// CHECK: enum_cast_into_any_int.k:32:13: error [SC127E]: casting 'u32' to 'Typed' needs its underlying type 'u8'; cast to 'u8' first
// CHECK: enum_cast_into_any_int.k:33:13: error [SC127E]: casting 'u64' to 'Sig' needs its underlying type 'u32'; cast to 'u32' first
// CHECK-NOT: error
