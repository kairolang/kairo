// An attribute before 'unsafe' and its block reads the same when the '{'
// stands on a later line.

fn main() -> i32 {
    var n = 0
    @likely unsafe { n += 1 }
    @likely unsafe
    {
        n += 1
    }
    return n - 2
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: brace_own_line_attr.k:6:5: error [SC143E]: '@likely' applies only to an 'if' statement
// CHECK: brace_own_line_attr.k:7:5: error [SC143E]: '@likely' applies only to an 'if' statement
