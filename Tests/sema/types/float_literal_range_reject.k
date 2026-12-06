// A literal at a float type must fit it (primitives.mdx, Floating-Point;
// literal inference rule 1): one that rounds to an infinity is SC075E,
// integer or float literal, typed by a suffix, an annotation, a parameter,
// `as` or the other operand of a comparison. The f8 formats keep their
// defined overflow (E4M3 saturates, E5M2 is inf), underflow is not an error,
// and a value at a format's edge that rounds down to its max finite fits.

fn half(x: f16) -> f16 {
    return x
}

fn main() -> i32 {
    // integer literals
    var a: f16  = 70000
    var b: f16  = 65520
    var c: f16  = 1267650600228229401496703205376
    var d: f16  = -70000
    var e: bf16 = 340282366920938463463374607431768211456
    var f: f32  = 1606938044258990275541962092341162602522202993782792835301376
    var g       = 70000f16
    var h       = half(70000)

    // float literals
    var i: f16 = 70000.0
    var j: f16 = 1e10
    var k: f32 = 1e39
    var l: f64 = 1e400
    var m      = 1e39f32
    var n: f16 = 0x1p16
    var o: f16 = 65_520.0

    // f80, f128, `as`, a nullable type, a comparison operand
    var hf: f16  = 1.0
    var ca: f80  = 1e5000
    var cb: f128 = 1e5000
    var cc       = 1e5000f128
    var cd       = 70000 as f16
    var ce       = 1e39 as f32
    var cf: f16? = 70000
    var cg: f16? = 70000.0
    var ch       = hf < 100000

    // these fit
    var p: f16    = 65504
    var q: f16    = 65519
    var r: f16    = 65519.99
    var s: f32    = 340282346638528859811704183484516925440
    var t: f64    = 1.7976931348623157e308
    var u: f64    = 1606938044258990275541962092341162602522202993782792835301376
    var v: f16    = 1e-10
    var w: f16    = 0x1.ffcp15
    var x: f8e4m3 = 1000
    var y: f8e5m2 = 1.0e9
    var z: f16?   = 2.5
    var da: f80   = 1e4000
    var db: f128  = 1e4000
    var dc        = 1e4000f80
    var dd        = 65504 as f16
    var de        = 3.4028235e38 as f32
    var df: f16?  = 65504
    var dg        = hf < 65504
    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --target=x86_64-linux-gnu --type-check-only --cmax-errors=0 2>&1 || true; } | %FileCheck %s
// CHECK: float_literal_range_reject.k:14:19: error [SC075E]: literal '70000' does not fit in 'f16': it rounds to infinity
// CHECK-NEXT: float_literal_range_reject.k:15:19: error [SC075E]: literal '65520' does not fit in 'f16': it rounds to infinity
// CHECK-NEXT: float_literal_range_reject.k:16:19: error [SC075E]: literal '1267650600228229401496703205376' does not fit in 'f16': it rounds to infinity
// CHECK-NEXT: float_literal_range_reject.k:17:20: error [SC075E]: literal '70000' does not fit in 'f16': it rounds to infinity
// CHECK-NEXT: float_literal_range_reject.k:18:19: error [SC075E]: literal '340282366920938463463374607431768211456' does not fit in 'bf16': it rounds to infinity
// CHECK-NEXT: float_literal_range_reject.k:19:19: error [SC075E]: literal '1606938044258990275541962092341162602522202993782792835301376' does not fit in 'f32': it rounds to infinity
// CHECK-NEXT: float_literal_range_reject.k:20:19: error [SC075E]: literal '70000f16' does not fit in 'f16': it rounds to infinity
// CHECK-NEXT: float_literal_range_reject.k:21:24: error [SC075E]: literal '70000' does not fit in 'f16': it rounds to infinity
// CHECK-NEXT: float_literal_range_reject.k:24:18: error [SC075E]: literal '70000.0' does not fit in 'f16': it rounds to infinity
// CHECK-NEXT: float_literal_range_reject.k:25:18: error [SC075E]: literal '1e10' does not fit in 'f16': it rounds to infinity
// CHECK-NEXT: float_literal_range_reject.k:26:18: error [SC075E]: literal '1e39' does not fit in 'f32': it rounds to infinity
// CHECK-NEXT: float_literal_range_reject.k:27:18: error [SC075E]: literal '1e400' does not fit in 'f64': it rounds to infinity
// CHECK-NEXT: float_literal_range_reject.k:28:18: error [SC075E]: literal '1e39f32' does not fit in 'f32': it rounds to infinity
// CHECK-NEXT: float_literal_range_reject.k:29:18: error [SC075E]: literal '0x1p16' does not fit in 'f16': it rounds to infinity
// CHECK-NEXT: float_literal_range_reject.k:30:18: error [SC075E]: literal '65_520.0' does not fit in 'f16': it rounds to infinity
// CHECK-NEXT: float_literal_range_reject.k:34:20: error [SC075E]: literal '1e5000' does not fit in 'f80': it rounds to infinity
// CHECK-NEXT: float_literal_range_reject.k:35:20: error [SC075E]: literal '1e5000' does not fit in 'f128': it rounds to infinity
// CHECK-NEXT: float_literal_range_reject.k:36:20: error [SC075E]: literal '1e5000f128' does not fit in 'f128': it rounds to infinity
// CHECK-NEXT: float_literal_range_reject.k:37:20: error [SC075E]: literal '70000' does not fit in 'f16': it rounds to infinity
// CHECK-NEXT: float_literal_range_reject.k:38:20: error [SC075E]: literal '1e39' does not fit in 'f32': it rounds to infinity
// CHECK-NEXT: float_literal_range_reject.k:39:20: error [SC075E]: literal '70000' does not fit in 'f16': it rounds to infinity
// CHECK-NEXT: float_literal_range_reject.k:40:20: error [SC075E]: literal '70000.0' does not fit in 'f16': it rounds to infinity
// CHECK-NEXT: float_literal_range_reject.k:41:25: error [SC075E]: literal '100000' does not fit in 'f16': it rounds to infinity
// CHECK-NOT: error
