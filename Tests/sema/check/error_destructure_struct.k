// Struct destructuring by field name: a binder must name a field of a struct.
// The checks are Sema's, and none of them is "not yet supported".

struct P { var x: i32  var y: i32 }

class K { var x: i32 }

fn unknown_field(p: P) -> i32 {
    var {x, z} = p
// DIAG: error_destructure_struct.k:[[@LINE-1]]:13: error [SC040E]: 'P' has no field named 'z'
    return x
}

fn not_a_record(n: i32) -> i32 {
    var {x} = n
// DIAG: error_destructure_struct.k:[[@LINE-1]]:15: error [SC096E]: cannot destructure 'i32' by field name
    return 0
}

fn a_class(k: *K) -> i32 {
    var {x} = *k
// DIAG: error_destructure_struct.k:[[@LINE-1]]:15: error [SC096E]: cannot destructure 'K' by field name
    return 0
}

fn a_tuple(t: (i32, i32)) -> i32 {
    var {_0} = t
// DIAG: error_destructure_struct.k:[[@LINE-1]]:16: error [SC096E]: cannot destructure '{{.*}}' by field name
    return 0
}

fn a_nullable(p: P?) -> i32 {
    var {x} = p
// DIAG: error_destructure_struct.k:[[@LINE-1]]:15: error [SC096E]: cannot destructure 'P?' by field name
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not="SC116E"
