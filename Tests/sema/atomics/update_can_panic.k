// An update of an atomic reads, computes and writes in one operation, which an
// operator that can panic would split.

struct Bad { var c: i64 = 0 }

enum E { A, B, C }

extend E {
    fn op + (const self, o: E) panic(Bad) -> E {
        if self == E::C {
            panic Bad()
        }

        return E::C
    }

    fn op - (const self, o: E) -> E {
        return E::A
    }
}

fn accepted() {
    var n: atomic E = E::A
    n -= E::B
}

fn refused() -> i32 {
    var n: atomic E = E::A
    try {
        n += E::B
    } catch e: Bad {
        return 1
    }

    return 0
}

fn main() -> i32 {
    return 0
}

// --- lit wiring ---
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not='error ['
// CHECK: update_can_panic.k:30:{{[0-9]+}}: error [SC513E]
// CHECK: '+=' of 'E' can panic, so the update cannot be one atomic operation; use compare_exchange
