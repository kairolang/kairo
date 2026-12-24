// `Type::m(obj, ...)` writes the object as its first argument, so each argument
// after it meets the parameter at its own position: an array viewed as a slice
// is SC116E at the argument, as in `obj.m(...)`.

struct S { var n: i32 }
extend S {
    eval fn at(const self, k: i32, v: [const i32;]) -> i32 {
        return self.n + k
    }

    eval fn two(const self, v: [const i32;], k: i32) -> i32 {
        return self.n + k
    }
}

eval fn dot() -> i32 {
    var s           = S { n: 1 }
    var a: [i32; 2] = [1, 2]
    return s.two(a, 4)
}

eval fn named_last() -> i32 {
    var s           = S { n: 1 }
    var a: [i32; 2] = [1, 2]
    return S::at(s, 4, a)
}

eval fn named_first() -> i32 {
    var s           = S { n: 1 }
    var a: [i32; 2] = [1, 2]
    return S::two(s, a, 4)
}

fn main() -> i32 {
    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: eval_object_argument_slice.k:19:18: error [SC116E]: an array passed as a slice in an eval context
// CHECK: eval_object_argument_slice.k:25:24: error [SC116E]: an array passed as a slice in an eval context
// CHECK: eval_object_argument_slice.k:31:22: error [SC116E]: an array passed as a slice in an eval context
