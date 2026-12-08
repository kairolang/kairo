// An import in an untaken `eval if` branch declares nothing, as the rest of
// the branch: the alias it would bind is not in scope outside it.

eval if defined!(__KAIRO_TEST_NO_SUCH_MACRO__) {
    import good as g
}

fn main() -> i32 {
    return g::ok()
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s -I %S/inputs --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: alias_unbound.k:9:12: error [R020E]: use of undeclared identifier 'g'
