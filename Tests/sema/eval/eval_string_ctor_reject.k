// string's empty, literal and move constructors are constexpr for the
// backend only: an eval context still refuses a call of one (SC189E), as it
// refuses any other run-time fn. The f256 / f512 layer is the only builtin
// one an eval context may call besides eval fns (eval.mdx, calls).
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["

eval fn empty() -> i32 {
    // CHECK: eval_string_ctor_reject.k:[[#@LINE+1]]:21: error [SC189E]: an eval context can call only 'eval' functions; 'string' is a constructor that is not 'eval'
    var s: string = string()
    return 1
}

eval fn moved() -> i32 {
    var t: string = "ab"
    // CHECK: eval_string_ctor_reject.k:[[#@LINE+1]]:21: error [SC189E]: an eval context can call only 'eval' functions; 'string' is a constructor that is not 'eval'
    var u: string = string(t)
    return 1
}

// the f256 layer stays callable
eval fn twice(x: f256) -> f256 {
    return x + x
}

eval A: i32  = empty()
eval B: i32  = moved()
eval C: f256 = twice(1.5)

fn main() -> i32 {
    return A + B + (C as i32)
}
