// A pack slip beside a syntax error the parser does not repair exactly: the
// run stops after the parse as for any syntax error, so Sema reports nothing.
// RUN: { not %kairo %s --type-check-only 2>&1; } | %FileCheck %s

fn <T...> count(...xs: T) -> usize {
    return 0
}

fn broken(x: i32 {
}

fn main() -> i32 {
    var s: i32 = "text"
    return 0
}

// --- lit wiring -----------------------------------------------------------
// CHECK: repaired_slip_with_syntax_error.k:5:6: error [S106E]: a pack is declared with '...' before its name: '...T'
// CHECK: repaired_slip_with_syntax_error.k:9:10: error [S047E]: expected ')' to close the parameter list
// CHECK-NOT: SC028E
