// A nullable proven non-null and passed behind a pack expansion is written
// where the parameter it reaches is `@inout`, whatever the parameter at its
// own index is: after the call it may be null. One that reaches a parameter
// that only reads it stays proven. Where only the instance knows the
// parameter, it is written if any parameter that no argument ahead of the
// expansion fills writes

fn clear(a: i64, b: i64?, @inout z: i64?) {
    z = null
}

fn read(@inout a: i64?, b: i64?, const z: i64?) {
    a = null
}

fn clear_or(a: i64, b: i64?, @inout z: i64?, k: i64 = 1) {
    z = null
}

class Box {
    pub fn drop(self, a: i64, b: i64?, @inout z: i64?) {
        z = null
    }
}

fn <...X> written(...xs: X) -> i64 {
    var z: i64? = 7
    if z != null {
        clear(xs..., z)
        return z + 1
    }

    return 0
}

fn <...X> by_method(const b: Box, ...xs: X) -> i64 {
    var z: i64? = 7
    if z != null {
        b.drop(xs..., z)
        return z + 2
    }

    return 0
}

fn <...X> in_loop(...xs: X) -> i64 {
    var z: i64? = 7
    var s: i64  = 0
    if z != null {
        for var i = 0; i < 2; ++i {
            s += z + 3
            clear(xs..., z)
        }
    }

    return s
}

fn <...X> with_default(...xs: X) -> i64 {
    var z: i64? = 7
    if z != null {
        clear_or(xs..., z)
        return z + 4
    }

    return 0
}

fn <...X> only_read(...xs: X) -> i64 {
    var z: i64? = 7
    if z != null {
        read(xs..., z)
        return z + 5
    }

    return 0
}

fn <...Y> count(@inout n: i64, tag: i64, ...rest: Y) {
    n += tag
}

fn count_or(@inout n: i64, a: i64, const z: i64?, k: i64 = 1) {
    n += a + k + (z ?? 0)
}

fn <...X> filled_ahead(...xs: X) -> i64 {
    var z: i64? = 7
    var n: i64  = 0
    if z != null {
        count(n, 1, xs..., z)
        count_or(n, xs..., z)
        return z + n
    }

    return 0
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not=error
// CHECK-DAG: argument_behind_pack.k:30:16: error [SC265E]: 'z' may be null here
// CHECK-DAG: argument_behind_pack.k:40:16: error [SC265E]: 'z' may be null here
// CHECK-DAG: argument_behind_pack.k:51:18: error [SC265E]: 'z' may be null here
// CHECK-DAG: argument_behind_pack.k:63:16: error [SC265E]: 'z' may be null here
