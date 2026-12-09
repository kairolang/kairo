// REQUIRES: host-x86_64
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
//
// f16, bf16, f80 and f128 in eval as f32 and f64 are: a NaN result or a
// zero divisor is computed as at run time, never refused. Each width: an
// eval binding, compound assignment in an `eval fn` and `eval e`, checked
// against the same operations at run time.

import std::io

eval H0: f16 = 0.0
eval HN: f16 = H0 / H0
eval HI: f16 = 1.0 / H0
eval HM: f16 = -1.0 / H0
eval HD: f16 = HI - HI
eval HP: f16 = H0 * HI
eval HA: f16 = HN + 1.0
eval HO: f16 = 60000.0 * 2.0
eval HZ: f16 = 1.0 / -H0

eval B0: bf16 = 0.0
eval BN: bf16 = B0 / B0
eval BI: bf16 = 1.0 / B0
eval BM: bf16 = -1.0 / B0
eval BD: bf16 = BI - BI
eval BP: bf16 = BI * B0
eval BA: bf16 = 1.0 + BN

eval X0: f80 = 0.0
eval XN: f80 = X0 / X0
eval XI: f80 = 1.0 / X0
eval XM: f80 = -1.0 / X0
eval XD: f80 = XI + -XI
eval XP: f80 = X0 * XI
eval XA: f80 = XN - 1.0

eval Q0: f128 = 0.0
eval QN: f128 = Q0 / Q0
eval QI: f128 = 1.0 / Q0
eval QM: f128 = -1.0 / Q0
eval QD: f128 = QI - QI
eval QP: f128 = QI * Q0
eval QA: f128 = QN * 2.0
eval QS: f128 = (1.0 as f128) / 3.0

eval fn h_steps(x: f16) -> f16 {
    var r = x
    r /= 0.0
    r -= r
    return r
}

eval fn q_steps(x: f128) -> f128 {
    var r = x
    r /= 0.0
    r *= 0.0
    return r
}

eval FH: f16 = h_steps(1.0)
eval FQ: f128 = q_steps(1.0)

fn needs_inf() -> i32 requires (1.0 as f80) / 0.0 > (1.0 as f80) {
    return 7
}

fn main() -> i32 {
    // CHECK: f16 true inf -inf true true true inf -inf
    io::println(f"f16 {HN != HN} {HI} {HM} {HD != HD} {HP != HP} {HA != HA} {HO} {HZ}")
    // CHECK: bf16 true inf -inf true true true
    io::println(f"bf16 {BN != BN} {BI} {BM} {BD != BD} {BP != BP} {BA != BA}")
    // CHECK: f80 true true true true true true
    io::println(f"f80 {XN != XN} {XI > (1.0 as f80)} {XM < (-1.0 as f80)} {XD != XD} {XP != XP} {XA != XA}")
    // CHECK: f128 true true true true true true
    io::println(f"f128 {QN != QN} {QI > (1.0 as f128)} {QM < (-1.0 as f128)} {QD != QD} {QP != QP} {QA != QA}")
    // CHECK: fn true true
    io::println(f"fn {FH != FH} {FQ != FQ}")
    var e = eval ((0.0 as f80) / 0.0)
    var g = eval ((1.0 as bf16) / 0.0)
    // CHECK: eval-expr true inf
    io::println(f"eval-expr {e != e} {g}")
    // CHECK: requires 7
    io::println(f"requires {needs_inf()}")

    // a finite result is the one run time rounds to
    var one: f128 = 1.0
    var three: f128 = 3.0
    var sixty: f16 = 60000.0
    // CHECK: same true true
    io::println(f"same {QS == one / three} {HO == sixty * 2.0}")
    return 0
}
