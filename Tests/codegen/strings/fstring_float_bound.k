// An f-string's buffer is sized for the widest text of each float hole
// (the shortest digits that read back, or the precision's) plus the room
// a float put reserves past its own text, so no put grows the buffer.
// f64 with no spec: 24 bytes of text in a 32-byte reserve; with `.2`: an
// 18-byte text in a 108-byte digit slot; f32: 15 in 32. An integer's bound
// has no slot.

@no_inline fn f64_short(d: f64) -> string { return f"{d}" }
@no_inline fn f64_prec(d: f64) -> string { return f"{d:.2}" }
@no_inline fn f32_short(x: f32) -> string { return f"{x}" }
@no_inline fn two_f64(d: f64, e: f64) -> string { return f"{d} and {e}" }
@no_inline fn one_i32(i: i32) -> string { return f"{i}" }

fn main() -> i32 {
    var n = f64_short(0.5).size() + f64_prec(0.5).size() + f32_short(0.5).size()
    n += two_f64(1.0, 2.0).size() + one_i32(3).size()
    return n as i32
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s -w --print-ir-no-deps 2>&1 || true; } | %FileCheck %s --check-prefix=IR

// IR-LABEL: f64_short(double d) noexcept {
// IR: FmtBuf(32)
// IR-LABEL: f64_prec(double d) noexcept {
// IR: FmtBuf(108)
// IR-LABEL: f32_short(float x) noexcept {
// IR: FmtBuf(32)
// IR-LABEL: two_f64(double d, double e) noexcept {
// IR: FmtBuf(61)
// IR-LABEL: one_i32(signed int i) noexcept {
// IR: FmtBuf(11)
