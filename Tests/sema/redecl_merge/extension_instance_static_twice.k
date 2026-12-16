// Two `extend` blocks of ONE instance (`Box<i32>`), or of one partial target
// whatever its blocks name their parameters (`Box<*A>`, `Box<*B>`), add to
// one member list, so a static both declare is declared twice (R041E). A
// block of another instance (`Box<i64>`) declares its own static of that
// name and signature: no error.

class <T> Box { var v: T }

extend Box<i32> {
    static fn make() -> i32 {
        return 1
    }
}

extend Box<i32> {
    static fn make() -> i32 {
        return 2
    }
}

extend <A> Box<*A> {
    static fn mk() -> i32 {
        return 1
    }
}

extend <B> Box<*B> {
    static fn mk() -> i32 {
        return 2
    }
}

extend Box<i64> {
    static fn make() -> i32 {
        return 3
    }
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not=error
// CHECK: extension_instance_static_twice.k:16:5: error [R041E]: class member 'make' cannot be redeclared
// CHECK: extension_instance_static_twice.k:10:5: note [R041N]: previous declaration is here
// CHECK: extension_instance_static_twice.k:28:5: error [R041E]: class member 'mk' cannot be redeclared
// CHECK: extension_instance_static_twice.k:22:5: note [R041N]: previous declaration is here
