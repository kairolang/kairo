// A nonzero float literal too small for its type rounds to 0.0 and is warned
// about, with a fix-it writing the 0.0 in the literal's own suffix, at every
// float kind APFloat models, in an eval, as a default argument, under a minus,
// as a hex float and at a nullable. Every other rounding is silent: an integer
// the type does not hold exactly (its nearest value), a decimal fraction no
// binary float holds exactly, a subnormal result, an f8e4m3 literal too large
// for it (it saturates), and a literal written as 0.

eval E: f16 = 1e-10

fn d(x: f32 = 1e-50) -> f32 {
    return x
}

fn main() -> i32 {
    var a: f16    = 1e-10
    var b: f16    = -1e-10
    var c: bf16   = 1e-50
    var e: f32    = 1e-50
    var f: f64    = 1e-400
    var g         = 1e-400
    var h: f80    = 1e-5000
    var i: f128   = 1e-5000
    var j: f8e4m3 = 1e-5
    var k: f8e5m2 = 1e-9
    var l: f16    = 0x1p-30
    var m         = 1e-10f16
    var n: f16?   = 1e-10
    var o: f16    = 65519
    var p: f32    = 16777217
    var q: f8e4m3 = 17
    var r         = 16777217f32
    var s: f16    = 0.1
    var t: f32    = 0.1
    var u: f16    = 65504
    var v: f16    = 6e-8
    var w: f8e4m3 = 1000
    var z: f16    = 0.0
    return 0
}


// --- lit wiring ---
// RUN: { %kairo %s --target=x86_64-linux-gnu --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="warning [" --implicit-check-not="error ["
// CHECK:      {{.*}}float_literal_round_warn.k:9:15: warning [SC001W]: literal '1e-10' rounds to 0.0 at 'f16': it is too small for 'f16'
// CHECK-NEXT: fix-it:"{{.*}}float_literal_round_warn.k":{9:15-9:20}:"0.0"
// CHECK:      {{.*}}float_literal_round_warn.k:11:15: warning [SC001W]: literal '1e-50' rounds to 0.0 at 'f32': it is too small for 'f32'
// CHECK-NEXT: fix-it:"{{.*}}float_literal_round_warn.k":{11:15-11:20}:"0.0"
// CHECK:      {{.*}}float_literal_round_warn.k:16:21: warning [SC001W]: literal '1e-10' rounds to 0.0 at 'f16': it is too small for 'f16'
// CHECK-NEXT: fix-it:"{{.*}}float_literal_round_warn.k":{16:21-16:26}:"0.0"
// CHECK:      {{.*}}float_literal_round_warn.k:17:22: warning [SC001W]: literal '1e-10' rounds to 0.0 at 'f16': it is too small for 'f16'
// CHECK-NEXT: fix-it:"{{.*}}float_literal_round_warn.k":{17:22-17:27}:"0.0"
// CHECK:      {{.*}}float_literal_round_warn.k:18:21: warning [SC001W]: literal '1e-50' rounds to 0.0 at 'bf16': it is too small for 'bf16'
// CHECK-NEXT: fix-it:"{{.*}}float_literal_round_warn.k":{18:21-18:26}:"0.0"
// CHECK:      {{.*}}float_literal_round_warn.k:19:21: warning [SC001W]: literal '1e-50' rounds to 0.0 at 'f32': it is too small for 'f32'
// CHECK-NEXT: fix-it:"{{.*}}float_literal_round_warn.k":{19:21-19:26}:"0.0"
// CHECK:      {{.*}}float_literal_round_warn.k:20:21: warning [SC001W]: literal '1e-400' rounds to 0.0 at 'f64': it is too small for 'f64'
// CHECK-NEXT: fix-it:"{{.*}}float_literal_round_warn.k":{20:21-20:27}:"0.0"
// CHECK:      {{.*}}float_literal_round_warn.k:21:21: warning [SC001W]: literal '1e-400' rounds to 0.0 at 'f64': it is too small for 'f64'
// CHECK-NEXT: fix-it:"{{.*}}float_literal_round_warn.k":{21:21-21:27}:"0.0"
// CHECK:      {{.*}}float_literal_round_warn.k:22:21: warning [SC001W]: literal '1e-5000' rounds to 0.0 at 'f80': it is too small for 'f80'
// CHECK-NEXT: fix-it:"{{.*}}float_literal_round_warn.k":{22:21-22:28}:"0.0"
// CHECK:      {{.*}}float_literal_round_warn.k:23:21: warning [SC001W]: literal '1e-5000' rounds to 0.0 at 'f128': it is too small for 'f128'
// CHECK-NEXT: fix-it:"{{.*}}float_literal_round_warn.k":{23:21-23:28}:"0.0"
// CHECK:      {{.*}}float_literal_round_warn.k:24:21: warning [SC001W]: literal '1e-5' rounds to 0.0 at 'f8e4m3': it is too small for 'f8e4m3'
// CHECK-NEXT: fix-it:"{{.*}}float_literal_round_warn.k":{24:21-24:25}:"0.0"
// CHECK:      {{.*}}float_literal_round_warn.k:25:21: warning [SC001W]: literal '1e-9' rounds to 0.0 at 'f8e5m2': it is too small for 'f8e5m2'
// CHECK-NEXT: fix-it:"{{.*}}float_literal_round_warn.k":{25:21-25:25}:"0.0"
// CHECK:      {{.*}}float_literal_round_warn.k:26:21: warning [SC001W]: literal '0x1p-30' rounds to 0.0 at 'f16': it is too small for 'f16'
// CHECK-NEXT: fix-it:"{{.*}}float_literal_round_warn.k":{26:21-26:28}:"0.0"
// CHECK:      {{.*}}float_literal_round_warn.k:27:21: warning [SC001W]: literal '1e-10f16' rounds to 0.0 at 'f16': it is too small for 'f16'
// CHECK-NEXT: fix-it:"{{.*}}float_literal_round_warn.k":{27:21-27:29}:"0.0f16"
// CHECK:      {{.*}}float_literal_round_warn.k:28:21: warning [SC001W]: literal '1e-10' rounds to 0.0 at 'f16': it is too small for 'f16'
// CHECK-NEXT: fix-it:"{{.*}}float_literal_round_warn.k":{28:21-28:26}:"0.0"
