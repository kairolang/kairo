// 'f' is fixed notation, so it is SC036E on anything but a float. f256 and f512 have no fixed notation, and there is
// no 'F'.

class Shown {
    fn repr(const self) -> string {
        return "R!"
    }
}

struct Pair {
    var x: i32
}

fn others(n: i32, s: string, b: byte, c: char, t: bool, r: Shown, p: Pair, a: *i32) {
    var a1 = f"{n:f}"
    var a2 = f"{n:#f}"
    var a3 = f"{s:.3f}"
    var a4 = f"{b:f}"
    var a5 = f"{c:f}"
    var a6 = f"{t:f}"
    var a7 = f"{r:f}"
    var a8 = f"{p:f}"
    var a9 = f"{a:f}"
}

fn floats(v: f64, w: f256, x: f512) {
    var a1 = f"{w:f}"
    var a2 = f"{x:.3f}"
    var a3 = f"{v:F}"
    var a4 = f"{v:#f}"
    var a5 = f"{v:<08f}"
}

fn accepted(v: f64, x: f32) -> string {
    return f"{v:f}{v:.3f}{x:+08.2f}{v:*^12f}{v:.65534f}{w_is(v):f}"
}

fn w_is(v: f64) -> f16 {
    return v as f16
}

// --- lit wiring ---
// RUN: { %kairo %s --cmax-errors=0 --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: .k:15:19: error [SC036E]: invalid format spec 'f' for a value of type 'i32': 'f' is fixed notation and applies to floats
// CHECK: .k:16:19: error [SC036E]: {{.*}}'f' is fixed notation and applies to floats
// CHECK: .k:17:19: error [SC036E]: {{.*}}'f' is fixed notation and applies to floats
// CHECK: .k:18:19: error [SC036E]: {{.*}}'f' is fixed notation and applies to floats
// CHECK: .k:19:19: error [SC036E]: {{.*}}'f' is fixed notation and applies to floats
// CHECK: .k:20:19: error [SC036E]: {{.*}}'f' is fixed notation and applies to floats
// CHECK: .k:21:19: error [SC036E]: {{.*}}'f' is fixed notation and applies to floats
// CHECK: .k:22:19: error [SC036E]: {{.*}}'f' is fixed notation and applies to floats
// CHECK: .k:23:19: error [SC036E]: {{.*}}'f' is fixed notation and applies to floats
// CHECK: .k:27:19: error [SC036E]: {{.*}}'f' does not apply to 'f256' or 'f512', which have no fixed notation; 'e' writes an exponent
// CHECK: .k:28:19: error [SC036E]: {{.*}}'f' does not apply to 'f256' or 'f512'
// CHECK: .k:29:19: error [SC036E]: {{.*}}'F' is not a format type
// CHECK: .k:30:19: error [SC036E]: {{.*}}'#' applies to integers
// CHECK: .k:31:19: error [SC036E]: {{.*}}'0' pads with zeros after the sign, so an alignment does not apply
