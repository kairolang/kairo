// A `compile_error!` in an `eval if` that a generic function decides per
// instance fires for each instance that takes its branch and for no other:
// nothing at the definition, nothing for an instance that skips the
// branch, down an else-if chain too. The error is the instance's, so a
// type check alone reports nothing.

fn <T> wide(x: T) -> i32 {
    eval if sizeof T > 4 {
        compile_error!("wide instance")
    }

    return 0
}

fn <T> pick(x: T) -> i32 {
    eval if sizeof T == 1 {
        return 1
    } else if sizeof T == 2 {
        compile_error!("two-byte instance")
    } else {
        return 3
    }

    return 0
}

fn <T> never(x: T) -> i32 {
    eval if sizeof T > 0 {
        compile_error!("never instantiated")
    }

    return 0
}

fn main() -> i32 {
    var a = wide(1 as i8) + wide(2 as i16) + wide(3 as i64)
    var b = pick(1 as i8) + pick(4 as i32) + pick(5 as i16)
    return a + b
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=TC --allow-empty
// TC-NOT: {{error|warning}}
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: { %kairo %s -o %t.exe 2>&1 || true; } | %FileCheck %s --check-prefix=BUILD --implicit-check-not="error ["
// BUILD-DAG: eval_if_instance_compile_error.k:9:{{[0-9]+}}: error [CL001E]: static assertion failed: wide instance
// BUILD-DAG: eval_if_instance_compile_error.k:19:{{[0-9]+}}: error [CL001E]: static assertion failed: two-byte instance
// RUN: { %kairo %s -o %t.exe 2>&1 || true; } | grep -c "static assertion failed" | %FileCheck %s --check-prefix=COUNT
// COUNT: 2
