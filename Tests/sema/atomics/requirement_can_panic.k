// An operator that cannot panic is called as the requirement it conforms to
// declares it. When that one can panic, the update of an atomic is refused as
// it is for an operator that panics itself: where the requirement comes from
// the interface written or from one that interface derives.

struct Bad { var c: i64 = 0 }

interface Adds {
    fn op + (const self, o: Self) panic(Bad) -> Self
}

interface Steps derives Adds {
    fn op - (const self, o: Self) -> Self
    fn op l++ (const self) panic(Bad) -> Self
}

enum Near { A, B }

enum Far { A, B }

enum Apart { A, B }

extend Near impl Adds {
    fn op + (const self, o: Near) -> Near {
        return Near::B
    }
}

extend Far impl Steps {
    fn op + (const self, o: Far) -> Far {
        return Far::B
    }

    fn op - (const self, o: Far) -> Far {
        return Far::A
    }

    fn op l++ (const self) -> Far {
        return Far::B
    }
}

extend Apart {
    fn op + (const self, o: Apart) -> Apart {
        return Apart::B
    }
}

fn accepted(n: *atomic Far, m: *atomic Apart, plain: *Far) {
    *n -= Far::B
    *m += Apart::B
    *plain += Far::B
    *plain -= Far::B
    *n = *plain + Far::B
}

fn refused(n: *atomic Near, m: *atomic Far) {
    *n += Near::B
    *m += Far::B
    ++*m
}

fn main() -> i32 {
    return 0
}

// --- lit wiring ---
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not='error ['
// CHECK: requirement_can_panic.k:58:8: error [SC513E]: '+=' of 'Near' can panic, so the update cannot be one atomic operation; use compare_exchange
// CHECK: requirement_can_panic.k:9:5: note [{{[A-Z0-9]+}}]: the operator that can panic is declared here
// CHECK: requirement_can_panic.k:59:8: error [SC513E]: '+=' of 'Far' can panic
// CHECK: requirement_can_panic.k:9:5: note
// CHECK: requirement_can_panic.k:60:5: error [SC513E]: '++' of 'Far' can panic
// CHECK: requirement_can_panic.k:14:5: note
