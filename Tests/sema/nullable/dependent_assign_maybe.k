// An assignment whose right side the analysis cannot see (a call with a
// dependent argument, a member read through a `: type` parameter, a `?.`
// on one) replaces the earlier state of the place: the place is Maybe
// after it, never still Null from its `= null` definition. Each `maybe_*`
// read is the "may be null" error naming the assignment, as the
// declaration form already is; each `ok_*` checks the place first and is
// clean; `null_never_assigned` keeps the "always null" error.

class N {
    pub var r: i32 = 0
    pub var nx: *N? = null
    static fn make(c: *i32) -> *N { return @create N() }
}

class <T: type> P {
    priv inline fn dyn(self) -> unsafe *T { return unsafe ((&self) as *T) }

    fn maybe_decl(self) -> i32 {
        var j: *N? = N::make(&self.dyn()->c)
        return j->r
    }

    fn maybe_both_arms(self, b: bool) -> i32 {
        var j: *N? = null
        if b {
            j = N::make(&self.dyn()->c)
        } else {
            j = N::make(&self.dyn()->c)
        }
        return j->r
    }

    fn maybe_plain(self) -> i32 {
        var j: *N? = null
        j = N::make(&self.dyn()->c)
        return j->r
    }

    fn maybe_member(self) -> i32 {
        var j: *N? = null
        j = self.dyn()->np
        return j->r
    }

    fn maybe_safe_access(self) -> i32 {
        var j: *N? = null
        j = self.dyn()->np?.nx
        return j->r
    }

    fn ok_checked(self, b: bool) -> i32 {
        var j: *N? = null
        if b {
            j = N::make(&self.dyn()->c)
        } else {
            j = self.dyn()->np
        }
        if j? {
            return j->r
        }
        return 0
    }

    fn null_never_assigned(self) -> i32 {
        var j: *N? = null
        return j->r
    }
}

class Q derives P<Q> {
    pub var c: i32 = 0
    pub var np: *N? = null
}

// A refused assignment is still the write: the place takes its right
// side's state, so the refusal is the only error and no stale "always null"
// follows it.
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

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only -fduck-generics --cmax-errors=0 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG
// DIAG-NOT: {{error|always null}}
// DIAG: dependent_assign_maybe.k:20:16: error [SC265E]: 'j' may be null here; check it with 'if j?' first
// DIAG-NEXT: dependent_assign_maybe.k:19:9: note [{{.*}}]: 'j' is given a value that may be null here
// DIAG-NOT: always null
// DIAG: dependent_assign_maybe.k:30:16: error [SC265E]: 'j' may be null here; check it with 'if j?' first
// DIAG-NOT: always null
// DIAG: dependent_assign_maybe.k:36:16: error [SC265E]: 'j' may be null here; check it with 'if j?' first
// DIAG-NEXT: dependent_assign_maybe.k:35:9: note [{{.*}}]: 'j' is given a value that may be null here
// DIAG-NOT: always null
// DIAG: dependent_assign_maybe.k:42:16: error [SC265E]: 'j' may be null here; check it with 'if j?' first
// DIAG-NEXT: dependent_assign_maybe.k:41:9: note [{{.*}}]: 'j' is given a value that may be null here
// DIAG-NOT: always null
// DIAG: dependent_assign_maybe.k:48:16: error [SC265E]: 'j' may be null here; check it with 'if j?' first
// DIAG-NEXT: dependent_assign_maybe.k:47:9: note [{{.*}}]: 'j' is given a value that may be null here
// DIAG-NOT: {{error|always null}}
// DIAG: dependent_assign_maybe.k:66:16: error [SC265E]: 'j' is always null here
// DIAG-NEXT: dependent_assign_maybe.k:65:9: note [{{.*}}]: 'j' is set to null here
// DIAG-NOT: error
// DIAG: dependent_assign_maybe.k:80:9: error [SC028E]: cannot convert 'i32' to '*N?'
// DIAG-NOT: error
// DIAG: dependent_assign_maybe.k:86:9: error [SC082E]: a list literal assigned to a slice
// DIAG-NOT: error
