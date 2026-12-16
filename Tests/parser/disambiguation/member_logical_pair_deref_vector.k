// The condition of a loop in a formatter: a `<` after a member of a
// dereferenced C++ vector element, then `||` and a `>` before a `(`. It is
// comparisons, not the generic arguments `imp<0 || (*es)[k].first>(...)`.

ffi "c++" import "vector";

struct E {
    var imp:   i32
    var first: usize
    var last:  usize
}

fn f(es: unsafe *cxx::std::vector<E>, k: usize, n: usize) -> bool {
    if k >= n || (*es)[k].imp < 0 || (*es)[k].first > (*es)[k - 1].last + 1 {
        return true
    }

    return false
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}
