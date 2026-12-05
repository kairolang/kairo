// A refused assignment is still the write: the place takes the state of
// its right side, so the refusal is the only error and no stale "always
// null" from the `= null` definition follows it. `null_never_assigned`
// keeps the "always null" error.

class N {
    pub var r: i32 = 0
}

fn refused_convert() -> i32 {
    var j: *N? = null
    j = 5
    return j->r
}

fn refused_slice() -> usize {
    var s: [i32;]? = null
    s = [1, 2]
    return s.size()
}

fn null_never_assigned() -> i32 {
    var j: *N? = null
    return j->r
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only --cmax-errors=0 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG
// DIAG-NOT: error
// DIAG: assign_refused_sets_state.k:12:9: error [SC028E]: cannot convert 'i32' to '*N?'
// DIAG-NOT: error
// DIAG: assign_refused_sets_state.k:18:9: error [SC082E]: a list literal assigned to a slice
// DIAG-NOT: error
// DIAG: assign_refused_sets_state.k:24:12: error [SC265E]: 'j' is always null here
// DIAG-NEXT: assign_refused_sets_state.k:23:5: note [{{.*}}]: 'j' is set to null here
// DIAG-NOT: error
