// A struct pattern binds each name once: the same field named twice is a
// duplicate binding, as it is in a tuple pattern.

struct P { var x: i32  var y: i32 }

fn twice(p: P) -> i32 {
    var {x, x} = p
// DIAG: error_destructure_struct_duplicate.k:[[@LINE-1]]:13: error [SC010E]: duplicate binding name in pattern; a name may bind only once per alternative
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not="SC116E"
