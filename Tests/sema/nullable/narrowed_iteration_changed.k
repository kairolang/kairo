// A `for` over a proven nullable reads it on every round, so the proof must
// hold at the loop's head: a body that may leave the iterable null, by any
// route back to the next round, is refused once, at the iterable. So is a
// loop over a global, const or not: a global is unproven at a loop's head

fn list() -> [i32]? {
    return [1, 2]
}

fn fixed() -> [i32; 3]? {
    return [7, 8, 9]
}

static shared: [i32; 3]? = [1, 2, 3]

fn clear_shared() {
    shared = null
}

fn clear(p: *([i32]?)) {
    *p = null
}

fn take(@inout p: [i32]?) {
    p = null
}

class Holder {
    pub var items: [i32; 3]? = null

    pub fn Holder(self) {
        self.items = fixed()
    }

    pub fn drop_items(self) {
        self.items = null
    }

    pub fn walk(self) {
        if self.items? {
            for x in self.items {
                self.drop_items()
            }
        }
    }
}

fn fixed_array() {
    var g? = fixed()
    if g? {
        for x in g {
            g = null
        }
    }
}

fn vector_by_pointer() {
    var t? = list()
    if t? {
        for *x in t {
            t = null
        }
    }
}

fn global_array() {
    if shared? {
        for x in shared {
            clear_shared()
        }
    }
}

fn by_inout() {
    var t? = list()
    if t? {
        for x in t {
            take(&t)
        }
    }
}

fn by_call() {
    var t? = list()
    if t? {
        for x in t {
            clear(&t)
        }
    }
}

fn by_closure() {
    var t?      = list()
    var drop_it = fn ()|*t| { *t = null }
    if t? {
        for x in t {
            drop_it()
        }
    }
}

fn then_continue() {
    var g? = fixed()
    if g? {
        for x in g {
            g = null
            continue
        }
    }
}

fn then_continue_outer() {
    var g? = fixed()
    if g? {
        outer: for x in g {
            for y in 0..2 {
                g = null
                continue outer
            }
        }
    }
}

const static limits: [i32; 3]? = [4, 5, 6]

fn const_global() {
    if limits? {
        for x in limits { }
    }
}

fn noise() { }

// Every global is unproven at the head, whatever the body calls
fn harmless_call() {
    if shared? {
        for x in shared {
            noise()
        }
    }
}

// A pointer to the iterable may write it on any round
fn by_older_pointer() {
    var t? = list()
    var p  = &t
    if t? {
        for x in t {
            *p = null
        }
    }
}

fn by_second_pointer() {
    var t? = list()
    var p  = &t
    var q  = p
    if t? {
        for x in t {
            *q = null
        }
    }
}

fn by_call_with_pointer() {
    var t? = list()
    var p  = &t
    if t? {
        for x in t {
            clear(p)
        }
    }
}

fn by_pointer_in_body() {
    var t? = list()
    if t? {
        for x in t {
            var p = &t
            *p = null
        }
    }
}

fn beside_another_pointer() {
    var t?    = list()
    var other = list()
    var p     = &other
    if t? {
        for x in t {
            *p = null
        }
    }
}

// Each of these writes the iterable through a pointer taken before the loop
fn by_method_through_pointer() {
    var h = Holder()
    var p = &h
    if h.items? {
        for x in h.items {
            (*p).drop_items()
        }
    }
}

fn by_inout_through_pointer() {
    var t? = list()
    var p  = &t
    if t? {
        for x in t {
            take(&*p)
        }
    }
}

fn by_tuple_assignment() {
    var t? = list()
    var p  = &t
    var n  = 0
    if t? {
        for x in t {
            (*p, n) = (null, 1)
        }
    }
}

fn by_pointer_in_list() {
    var t? = list()
    var p  = &t
    if t? {
        for x in t {
            for q in [p] {
                *q = null
            }
        }
    }
}

fn by_if_value(c: bool) {
    var t? = list()
    var p  = &t
    if t? {
        for x in t {
            var q = if c => p else => p
            *q = null
        }
    }
}

fn by_coalesce(n: (*([i32]?))?) {
    var t? = list()
    var p  = &t
    if t? {
        for x in t {
            var q = n ?? p
            *q = null
        }
    }
}

fn by_unwrap() {
    var t? = list()
    var n: (*([i32]?))? = &t
    if t? {
        for x in t {
            var q = unwrap!(n)
            *q = null
        }
    }
}

fn by_pointer_given_later() {
    var t?    = list()
    var other = list()
    var p     = &t
    var b     = &other
    if t? {
        for x in t {
            *b = null
            b  = p
        }
    }
}

fn main() -> i32 {
    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only --cmax-errors=0 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not=error
// DIAG: narrowed_iteration_changed.k:41:22: error [SC265E]: the loop reads 'self.items' on every round, and 'self.items' may be null at the top of it; loop over a local copy that the body cannot reach ('var c = self.items')
// DIAG-NEXT: narrowed_iteration_changed.k:{{[0-9]+}}:{{[0-9]+}}: note [{{.*}}]: 'self.items' may be changed in the loop here, so it may be null at the top of the loop
// DIAG: narrowed_iteration_changed.k:51:18: error [SC265E]: the loop reads 'g' on every round, and 'g' may be null at the top of it; loop over a local copy that the body cannot reach ('var c = g')
// DIAG-NEXT: narrowed_iteration_changed.k:{{[0-9]+}}:{{[0-9]+}}: note [{{.*}}]: 'g' may be changed in the loop here, so it may be null at the top of the loop
// DIAG: narrowed_iteration_changed.k:60:19: error [SC265E]: the loop reads 't' on every round, and 't' may be null at the top of it; loop over a local copy that the body cannot reach ('var c = t?.copy()')
// DIAG-NEXT: narrowed_iteration_changed.k:{{[0-9]+}}:{{[0-9]+}}: note [{{.*}}]: 't' may be changed in the loop here, so it may be null at the top of the loop
// DIAG: narrowed_iteration_changed.k:68:18: error [SC265E]: the loop reads 'shared' on every round, and 'shared' may be null at the top of it; loop over a local copy that the body cannot reach ('var c = shared')
// DIAG: narrowed_iteration_changed.k:77:18: error [SC265E]: the loop reads 't' on every round, and 't' may be null at the top of it; loop over a local copy that the body cannot reach ('var c = t?.copy()')
// DIAG-NEXT: narrowed_iteration_changed.k:{{[0-9]+}}:{{[0-9]+}}: note [{{.*}}]: 't' may be changed in the loop here, so it may be null at the top of the loop
// DIAG: narrowed_iteration_changed.k:86:18: error [SC265E]: the loop reads 't' on every round, and 't' may be null at the top of it; loop over a local copy that the body cannot reach ('var c = t?.copy()')
// DIAG-NEXT: narrowed_iteration_changed.k:{{[0-9]+}}:{{[0-9]+}}: note [{{.*}}]: 't' may be changed in the loop here, so it may be null at the top of the loop
// DIAG: narrowed_iteration_changed.k:96:18: error [SC265E]: the loop reads 't' on every round, and 't' may be null at the top of it; loop over a local copy that the body cannot reach ('var c = t?.copy()')
// DIAG-NEXT: narrowed_iteration_changed.k:{{[0-9]+}}:{{[0-9]+}}: note [{{.*}}]: 't' may be changed in the loop here, so it may be null at the top of the loop
// DIAG: narrowed_iteration_changed.k:105:18: error [SC265E]: the loop reads 'g' on every round, and 'g' may be null at the top of it; loop over a local copy that the body cannot reach ('var c = g')
// DIAG-NEXT: narrowed_iteration_changed.k:{{[0-9]+}}:{{[0-9]+}}: note [{{.*}}]: 'g' may be changed in the loop here, so it may be null at the top of the loop
// DIAG: narrowed_iteration_changed.k:115:25: error [SC265E]: the loop reads 'g' on every round, and 'g' may be null at the top of it; loop over a local copy that the body cannot reach ('var c = g')
// DIAG-NEXT: narrowed_iteration_changed.k:{{[0-9]+}}:{{[0-9]+}}: note [{{.*}}]: 'g' may be changed in the loop here, so it may be null at the top of the loop
// DIAG: narrowed_iteration_changed.k:128:18: error [SC265E]: the loop reads 'limits' on every round, and 'limits' may be null at the top of it; loop over a local copy that the body cannot reach ('var c = limits')
// DIAG: narrowed_iteration_changed.k:137:18: error [SC265E]: the loop reads 'shared' on every round, and 'shared' may be null at the top of it; loop over a local copy that the body cannot reach ('var c = shared')
// DIAG: narrowed_iteration_changed.k:148:18: error [SC265E]: the loop reads 't' on every round, and 't' may be null at the top of it; loop over a local copy that the body cannot reach ('var c = t?.copy()')
// DIAG-NEXT: narrowed_iteration_changed.k:{{[0-9]+}}:{{[0-9]+}}: note [{{.*}}]: a pointer reaches 't', and a round may write through it
// DIAG: narrowed_iteration_changed.k:159:18: error [SC265E]: the loop reads 't' on every round, and 't' may be null at the top of it; loop over a local copy that the body cannot reach ('var c = t?.copy()')
// DIAG-NEXT: narrowed_iteration_changed.k:{{[0-9]+}}:{{[0-9]+}}: note [{{.*}}]: a pointer reaches 't', and a round may write through it
// DIAG: narrowed_iteration_changed.k:169:18: error [SC265E]: the loop reads 't' on every round, and 't' may be null at the top of it; loop over a local copy that the body cannot reach ('var c = t?.copy()')
// DIAG-NEXT: narrowed_iteration_changed.k:{{[0-9]+}}:{{[0-9]+}}: note [{{.*}}]: 't' may be changed in the loop here, so it may be null at the top of the loop
// DIAG: narrowed_iteration_changed.k:178:18: error [SC265E]: the loop reads 't' on every round, and 't' may be null at the top of it; loop over a local copy that the body cannot reach ('var c = t?.copy()')
// DIAG-NEXT: narrowed_iteration_changed.k:{{[0-9]+}}:{{[0-9]+}}: note [{{.*}}]: 't' may be changed in the loop here, so it may be null at the top of the loop
// DIAG: narrowed_iteration_changed.k:201:18: error [SC265E]: the loop reads 'h.items' on every round, and 'h.items' may be null at the top of it; loop over a local copy that the body cannot reach ('var c = h.items')
// DIAG-NEXT: narrowed_iteration_changed.k:201:18: note [{{.*}}]: a pointer reaches 'h.items', and a round may write through it
// DIAG: narrowed_iteration_changed.k:211:18: error [SC265E]: the loop reads 't' on every round, and 't' may be null at the top of it; loop over a local copy that the body cannot reach ('var c = t?.copy()')
// DIAG-NEXT: narrowed_iteration_changed.k:211:18: note [{{.*}}]: a pointer reaches 't', and a round may write through it
// DIAG: narrowed_iteration_changed.k:222:18: error [SC265E]: the loop reads 't' on every round, and 't' may be null at the top of it; loop over a local copy that the body cannot reach ('var c = t?.copy()')
// DIAG-NEXT: narrowed_iteration_changed.k:222:18: note [{{.*}}]: a pointer reaches 't', and a round may write through it
// DIAG: narrowed_iteration_changed.k:232:18: error [SC265E]: the loop reads 't' on every round, and 't' may be null at the top of it; loop over a local copy that the body cannot reach ('var c = t?.copy()')
// DIAG-NEXT: narrowed_iteration_changed.k:232:18: note [{{.*}}]: a pointer reaches 't', and a round may write through it
// DIAG: narrowed_iteration_changed.k:244:18: error [SC265E]: the loop reads 't' on every round, and 't' may be null at the top of it; loop over a local copy that the body cannot reach ('var c = t?.copy()')
// DIAG-NEXT: narrowed_iteration_changed.k:244:18: note [{{.*}}]: a pointer reaches 't', and a round may write through it
// DIAG: narrowed_iteration_changed.k:255:18: error [SC265E]: the loop reads 't' on every round, and 't' may be null at the top of it; loop over a local copy that the body cannot reach ('var c = t?.copy()')
// DIAG-NEXT: narrowed_iteration_changed.k:255:18: note [{{.*}}]: a pointer reaches 't', and a round may write through it
// DIAG: narrowed_iteration_changed.k:266:18: error [SC265E]: the loop reads 't' on every round, and 't' may be null at the top of it; loop over a local copy that the body cannot reach ('var c = t?.copy()')
// DIAG-NEXT: narrowed_iteration_changed.k:266:18: note [{{.*}}]: a pointer reaches 't', and a round may write through it
// DIAG: narrowed_iteration_changed.k:279:18: error [SC265E]: the loop reads 't' on every round, and 't' may be null at the top of it; loop over a local copy that the body cannot reach ('var c = t?.copy()')
// DIAG-NEXT: narrowed_iteration_changed.k:279:18: note [{{.*}}]: a pointer reaches 't', and a round may write through it
