// A closed plain enum without `derives` is stored in the narrowest unsigned
// word holding its values, a word the source never names: `as` takes it to
// any integer type that holds every value, and the error names a value the
// target does not hold. `@open`, `derives` and a non-integer target keep the
// exact rule (SC092E). Into the enum the source must still be the word
// itself (SC127E).

enum Color { Red, Green, Blue }
enum Mid { A = 1, B = 4000 }
@open enum Sig { Hup, Int }
enum Typed derives u32 { A, B }
enum One { Only }

fn ok(c: Color, s: Sig, t: Typed, o: One, m: Mid) -> u64 {
    var a = c as u8
    var b = c as u16
    var d = c as u32
    var e = c as u64
    var f = c as i8
    var g = c as i32
    var h = c as usize
    var i = s as u32
    var j = t as u32
    var k = o as u32
    var l = o as u8
    var p = m as u16
    var q = m as i16
    var r = m as i64
    var x = 2u8 as Color
    var y = 4000u16 as Mid
    return (a as u64) + (b as u64) + (d as u64) + e + (f as u64) + (g as u64) + (h as u64) + (i as u64) + (j as u64) +
        (k as u64) + (l as u64) + (p as u64) + (q as u64) + (r as u64) + (x as u8 as u64) + (y as u16 as u64)
}

fn bad(c: Color, m: Mid, s: Sig, t: Typed, v: u32) {
    var a = m as u8
    var b = m as i8
    var d = s as u8
    var e = t as u64
    var f = c as f64
    var g = v as Color
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK-NOT: {{error|warning}}
// CHECK: plain_width_cast.k:36:13: error [SC092E]: 'u8' does not hold every value of 'Mid'; 'B' is 4000
// CHECK-NEXT: plain_width_cast.k:9:19: note [I900N]: 'Mid::B' is declared here
// CHECK: plain_width_cast.k:37:13: error [SC092E]: 'i8' does not hold every value of 'Mid'; 'B' is 4000
// CHECK: plain_width_cast.k:38:13: error [SC092E]: 'Sig' is backed by 'u32'; cast to that first
// CHECK: plain_width_cast.k:39:13: error [SC092E]: 'Typed' is backed by 'u32'; cast to that first
// CHECK: plain_width_cast.k:40:13: error [SC092E]: 'Color' is backed by 'u8'; cast to that first
// CHECK: plain_width_cast.k:41:13: error [SC127E]: casting 'u32' to 'Color' needs its underlying type 'u8'; cast to 'u8' first
// CHECK-NOT: error
