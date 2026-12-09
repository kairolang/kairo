// RUN: { %kairo %s --type-check-only --cmax-errors=0 2>&1 || true; } | %FileCheck %s --implicit-check-not='error ['
//
// f-string holes of lane vectors and masks: a spec the lane type
// does not take is the scalar's SC036E; a spec on a generic hole stays
// SC080E, whatever the instance; a `V?` not proven non-null stays SC081E;
// every hole the lanes take is accepted.

fn ok(v: __builtin_f32x4, i: __builtin_i16x8, m: __builtin_m8x16) -> string {
    return f"{v} {v:.3} {v:e} {i:>5} {i:04} {i:#x} {m}"
}

fn bad(v: __builtin_f32x4, i: __builtin_i32x4, o: __builtin_f32x4?) -> string {
    // CHECK: fstring_errors.k:[[@LINE+1]]:{{[0-9]+}}: error [SC036E]: {{.*}}
    var a = f"{v:#x}"
    // CHECK: fstring_errors.k:[[@LINE+1]]:{{[0-9]+}}: error [SC036E]: {{.*}}
    var b = f"{i:.3}"
    // CHECK: fstring_errors.k:[[@LINE+1]]:{{[0-9]+}}: error [SC081E]: a value of type '__builtin_f32x4?' has no formatter yet; test it and format the inner value
    var c = f"{o}"
    return a + b + c
}

fn <T> spec(x: T) -> string {
    // CHECK: fstring_errors.k:[[@LINE+1]]:{{[0-9]+}}: error [SC080E]: a format spec on a value whose type is generic is not supported yet; format it without a spec, or convert it first
    return f"{x:>4}"
}
