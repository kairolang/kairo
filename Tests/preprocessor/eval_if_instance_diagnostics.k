// What a macro reports in an `eval if` that a generic function decides per
// instance is reported for each instance that takes its branch and for no
// other, when the program is built: an unknown macro, a `compile_warn!`, a
// `compile_note!`. A chain nested in a waiting one is the inner chain's
// instances'. A type check alone has no instance and reports nothing.

fn <T> warned(x: T) -> i32 {
    eval if sizeof T > 4 {
        compile_warn!("wide instance")
    }

    return 0
}

fn <T> noted(x: T) -> i32 {
    eval if typeof T == i16 {
        compile_note!("café \"i16\" instance")
    }

    return 0
}

fn <T> unknown(x: T) -> i32 {
    eval if sizeof T == 2 {
        var made = nope!(x)
        return made.value
    } else {
        return 1
    }
}

fn <T> nested(x: T) -> i32 {
    eval if sizeof T > 4 {
        eval if typeof T == i64 {
            compile_warn!("i64 only")
        }
    }

    return 0
}

fn main() -> i32 {
    var a = warned(1 as i8) + warned(2 as i64) + warned(3 as i32)
    var b = noted(1 as i8) + noted(2 as i16)
    var c = unknown(1 as i8) + unknown(2 as i16) + unknown(3 as i32)
    return a + b + c + nested(2.5) + nested(1 as i32)
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=TC --allow-empty
// TC-NOT: {{error|warning|note}}
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: { %kairo %s -o %t.exe 2>&1 || true; } | %FileCheck %s --check-prefix=BUILD --implicit-check-not="error [" --implicit-check-not="warning [" --implicit-check-not=diagnose_if --implicit-check-not="i64 only"
// BUILD-DAG: eval_if_instance_diagnostics.k:9:{{[0-9]+}}: warning [R010W]: "wide instance"
// BUILD-DAG: eval_if_instance_diagnostics.k:17:{{[0-9]+}}: note [R010N]: {{.*}}instance
// BUILD-DAG: eval_if_instance_diagnostics.k:25:{{[0-9]+}}: error [R013E]: unknown macro 'nope!' (macros must be defined or imported before use)
// RUN: { %kairo %s -o %t.exe 2>&1 || true; } | grep -c "\[R01[03]" | %FileCheck %s --check-prefix=COUNT
// COUNT: 3
