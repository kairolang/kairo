// bf16 narrowing on wasm calls compiler-rt's __truncsfbf2 / __truncdfbf2, and
// the call and the definition agree on the result type. The backend soft-promotes
// bf16 like f16, so the call takes the raw 16 bits as an i32 (the same as
// __truncsfhf2); compiler-rt's definition must return those bits as a uint16_t,
// not as a __bf16, which the wasm C ABI passes as an f32 holding bits << 16.
// A mismatch is a wasm-ld signature warning (L002W) on every link that
// narrows to bf16, and a trapping stub at run time.

fn narrow32(x: f32) -> bf16 {
    return x as bf16
}

fn narrow64(x: f64) -> bf16 {
    return x as bf16
}

fn main() -> i32 {
    var a = narrow32(1.5f32)
    var b = narrow64(2.5)
    return (a as f32) as i32 + (b as f32) as i32 - 3
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-wasm32-wasi
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s --target=wasm32-wasi -c -S -o %t.d/a.s
// RUN: %FileCheck %s --check-prefix=CALL --input-file=%t.d/a.s
// CALL-DAG: .functype __truncsfbf2 (f32) -> (i32)
// CALL-DAG: .functype __truncdfbf2 (f64) -> (i32)
// RUN: %kairo %s --target=wasm32-wasi -o %t.d/a.wasm 2>&1 | %FileCheck %s --allow-empty
// CHECK-NOT: warning
// RUN: test -s %t.d/a.wasm
