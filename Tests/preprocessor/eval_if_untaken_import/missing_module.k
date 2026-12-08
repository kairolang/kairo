// An import in an untaken `eval if` branch must still resolve on the
// target: a module that does not exist is an error there too.

eval if defined!(__KAIRO_TEST_NO_SUCH_MACRO__) {
    import no_such_module_here as gone
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s -I %S/inputs --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: missing_module.k:5:5: error [R011E]: failed to resolve import path 'no_such_module_here'
