// A cast on the result of a generic call is not linted as redundant (SC031W): which
// instance the cast sits in decides whether it changes anything. The same cast on a
// plain operand or the result of a plain function is still linted.

fn <T> same(v: T) -> T { return v }
fn plain(v: u32) -> u32 { return v }

fn generic_results(v: u32) -> u64 {
    var a: u64 = same(v) as u64
    var b: u64 = __builtin_bswap(v) as u64
    return a + b
}

fn linted_operand(v: u32) -> u64 {
    return v as u64
}

fn linted_plain_call(v: u32) -> u64 {
    return plain(v) as u64
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not='SC031W'
// CHECK: redundant_cast_generic_result.k:15:{{[0-9]+}}: warning [SC031W]: redundant cast: 'u32' converts to 'u64' implicitly
// CHECK: redundant_cast_generic_result.k:19:{{[0-9]+}}: warning [SC031W]: redundant cast: 'u32' converts to 'u64' implicitly
