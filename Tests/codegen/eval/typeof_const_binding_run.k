// `typeof x` names the declared type of x: the const belongs to the binding,
// so a const i32 is compared as an i32 (type-system.mdx, "Typeof Identity
// Semantics"). Covered: a const local, an inferred const, a const parameter,
// a const global read in a body, a const parameter of a generic function, a
// field of a const receiver, a const and a mutable binding of one type, and
// `var y: typeof x` (assignable). A const behind a pointer is part of the
// type and stays: `*const i32` is not `*i32`.

class P { pub var f: i32 = 1 }

const LIMIT: i32 = 5

fn local_const() -> i32 {
    const x: i32 = 1
    eval if typeof x == i32 {
        return 1
    } else {
        return 0
    }
}

fn inferred_const() -> i32 {
    const x = 1
    eval if typeof x == i32 {
        return 1
    } else {
        return 0
    }
}

fn const_param(const p: i32) -> i32 {
    eval if typeof p == i32 {
        return 1
    } else {
        return 0
    }
}

fn global_const() -> i32 {
    eval if typeof LIMIT == i32 {
        return 1
    } else {
        return 0
    }
}

fn <T> generic_const(const v: T) -> i32 {
    eval if typeof v == T {
        return 1
    } else {
        return 0
    }
}

fn <T> generic_const_i32(const v: T) -> i32 {
    eval if typeof v == i32 {
        return 1
    } else {
        return 0
    }
}

fn field_of_const() -> i32 {
    const x: P = P()
    eval if typeof x.f == i32 {
        return 1
    } else {
        return 0
    }
}

fn const_and_mutable() -> i32 {
    const a: i32 = 1
    var   b: i32 = 2
    eval if typeof a == typeof b {
        return 1
    } else {
        return 0
    }
}

fn type_position() -> i32 {
    const x: i32      = 1
    var   y: typeof x = 2
    y = 3
    return y
}

fn pointee_const_stays() -> i32 {
    var   n: i32        = 4
    const p: *const i32 = const &n
    const q: *i32       = &n
    var   r: typeof p   = const &n
    var   s: i32        = 0
    eval if typeof p == typeof q {
        s += 1
    } else {
        s += 10
    }

    eval if typeof p == typeof r {
        s += 100
    }

    return s
}

fn main() -> i32 {
    if local_const() != 1 {
        return 1
    }

    if inferred_const() != 1 {
        return 2
    }

    if const_param(1) != 1 {
        return 3
    }

    if global_const() != 1 {
        return 4
    }

    if generic_const<i32>(1) != 1 {
        return 5
    }

    if generic_const_i32<i32>(1) != 1 {
        return 6
    }

    if generic_const_i32<i64>(1) != 0 {
        return 7
    }

    if field_of_const() != 1 {
        return 8
    }

    if const_and_mutable() != 1 {
        return 9
    }

    if type_position() != 3 {
        return 10
    }

    if pointee_const_stays() != 110 {
        return 11
    }

    return 0
}

// --- lit wiring ---

// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: error
// DIAG-NOT: warning

// RUN: rm -rf %t.exec.d
// RUN: rm -f %t.exec.exe
// RUN: %kairo %s -o %t.exec.exe --cache-dir %t.exec.d
// RUN: %t.exec.exe
