// An `eval if` a macro makes in a generic body, on a type parameter, is
// decided per instance as a written one is: a `compile_error!` in a branch
// fires for each instance that takes that branch and for no other, in an
// `else if` chain and in a chain nested in another one's branch. Every
// branch a macro makes reads at the invocation, so the branch is told by
// where its `{` is spelled.

macro pick!() {
    eval if sizeof T == 1 {
        return 1
    } else if sizeof T == 2 {
        compile_error!("two-byte instance")
    } else {
        return 3
    }
}

macro nested!() {
    eval if sizeof T >= 4 {
        eval if sizeof T == 8 {
            compile_error!("eight-byte instance")
        } else {
            return 4
        }
    } else {
        return 5
    }
}

fn <T> pick_fn(x: T) -> i32 {
    pick!()
    return 0
}

fn <T> nested_fn(x: T) -> i32 {
    nested!()
    return 0
}

fn main() -> i32 {
    var a = pick_fn(1 as i8) + pick_fn(4 as i32) + pick_fn(2 as i16)
    var b = nested_fn(1 as i8) + nested_fn(4 as i32) + nested_fn(8 as i64)
    return a + b
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=TC --allow-empty
// TC-NOT: {{error|warning}}
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: { %kairo %s -o %t.exe 2>&1 || true; } | %FileCheck %s --check-prefix=BUILD --implicit-check-not="error ["
// BUILD-DAG: eval_if_macro_instance_compile_error.k:{{[0-9]+}}:{{[0-9]+}}: error [CL001E]: static assertion failed: two-byte instance
// BUILD-DAG: eval_if_macro_instance_compile_error.k:{{[0-9]+}}:{{[0-9]+}}: error [CL001E]: static assertion failed: eight-byte instance
// RUN: { %kairo %s -o %t.exe 2>&1 || true; } | grep -c "static assertion failed" | %FileCheck %s --check-prefix=COUNT
// COUNT: 2
