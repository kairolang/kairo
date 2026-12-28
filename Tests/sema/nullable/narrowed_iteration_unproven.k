// The iterable of a `for` and the right side of `in` read the value of a
// nullable: one not proven non-null is refused there, once, by the nullness
// error. A nullable that is no place a check follows is refused whatever was
// checked. A nullable on the left of `in` goes to a container of nullables
// as it is

fn list() -> [i32]? {
    return [1]
}

struct Holder { pub var items: [i32]? = null }

fn unchecked(t: [i32]?) {
    for x in t { }
}

fn unchecked_by_pointer(t: [i32]?) {
    for *x in t {
        *x = 1
    }
}

fn unchecked_in(t: string?) -> bool {
    return "a" in t
}

fn set_null() {
    var t? = list()
    if !t? {
        return
    }

    t = null
    for x in t { }
}

fn set_null_in() {
    var t? = list()
    if !t? {
        return
    }

    t = null
    var b = 1 in t
}

fn joined(c: bool) {
    var t? = list()
    if c {
        if !t? {
            return
        }
    }

    for x in t { }
}

fn subscripted() {
    var xs: [[i32]?] = [list()]
    if xs[0]? {
        for x in xs[0] { }
    }
}

fn subscripted_in() {
    var xs: [[i32]?] = [list()]
    var b            = 1 in xs[0]
}

fn through_pointer(p: unsafe *Holder) {
    if p->items? {
        for x in p->items { }
    }
}

fn through_pointer_in(p: unsafe *Holder) -> bool {
    return 1 in p->items
}

fn call_result() {
    for x in list() { }
}

fn call_result_in() -> bool {
    return 1 in list()
}

fn neither_side(a: [i32]?, b: [i32]?) {
    for x in a ?? b { }
}

fn left_side(x: i32?) -> bool {
    var xs: [i32?] = [1]
    return x in xs
}

fn tuple_element(p: ([i32]?, i32)) {
    if p.0? {
        for x in p.0 { }
    }
}

fn holder() -> Holder {
    return Holder {}
}

fn field_of_call() {
    for x in holder().items { }
}

// One check of a nullable of a nullable proves one of the two
fn nullable_twice(a: ([i32]?)?) {
    if a? {
        for x in a { }

        var b = 1 in a
    }
}

fn main() -> i32 {
    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not=error
// DIAG: narrowed_iteration_unproven.k:14:14: error [SC265E]: 't' may be null here; check it with 'if t?' first
// DIAG-NEXT: narrowed_iteration_unproven.k:13:14: note [I900N]: 't' is a nullable parameter; it may be null on entry
// DIAG: narrowed_iteration_unproven.k:18:15: error [SC265E]: 't' may be null here; check it with 'if t?' first
// DIAG-NEXT: narrowed_iteration_unproven.k:17:25: note [I900N]: 't' is a nullable parameter; it may be null on entry
// DIAG: narrowed_iteration_unproven.k:24:19: error [SC265E]: 't' may be null here; check it with 'if t?' first
// DIAG-NEXT: narrowed_iteration_unproven.k:23:17: note [I900N]: 't' is a nullable parameter; it may be null on entry
// DIAG: narrowed_iteration_unproven.k:34:14: error [SC265E]: 't' is always null here
// DIAG-NEXT: narrowed_iteration_unproven.k:33:5: note [I900N]: 't' is set to null here
// DIAG: narrowed_iteration_unproven.k:44:18: error [SC265E]: 't' is always null here
// DIAG-NEXT: narrowed_iteration_unproven.k:43:5: note [I900N]: 't' is set to null here
// DIAG: narrowed_iteration_unproven.k:55:14: error [SC265E]: 't' may be null here; check it with 'if t?' first
// DIAG-NEXT: narrowed_iteration_unproven.k:48:5: note [I900N]: 't' is given a value that may be null here
// DIAG: narrowed_iteration_unproven.k:61:18: error [SC265E]: 'xs[0]' is nullable and no check narrows it: it goes through a subscript, which a null check does not follow; copy it to a local
// DIAG: narrowed_iteration_unproven.k:67:29: error [SC265E]: 'xs[0]' is nullable and no check narrows it: it goes through a subscript, which a null check does not follow; copy it to a local
// DIAG: narrowed_iteration_unproven.k:72:18: error [SC265E]: 'p->items' is nullable and no check narrows it: it goes through '->', which a null check does not follow; copy it to a local
// DIAG: narrowed_iteration_unproven.k:77:17: error [SC265E]: 'p->items' is nullable and no check narrows it: it goes through '->', which a null check does not follow; copy it to a local
// DIAG: narrowed_iteration_unproven.k:81:14: error [SC265E]: 'list()' is nullable and no check narrows it: it goes through a call, which a null check does not follow; copy it to a local
// DIAG: narrowed_iteration_unproven.k:85:17: error [SC265E]: 'list()' is nullable and no check narrows it: it goes through a call, which a null check does not follow; copy it to a local
// DIAG: narrowed_iteration_unproven.k:89:14: error [SC265E]: 'a ?? b' is nullable and no check narrows it: it goes through an expression that names no variable or field, which a null check does not follow; copy it to a local
// DIAG: narrowed_iteration_unproven.k:99:18: error [SC265E]: 'p.0' is nullable and no check narrows it: it goes through a tuple element, which a null check does not follow; copy it to a local
// DIAG: narrowed_iteration_unproven.k:108:14: error [SC265E]: 'holder().items' is nullable and no check narrows it: it goes through a call, which a null check does not follow; copy it to a local
// DIAG: narrowed_iteration_unproven.k:114:18: error [SC265E]: 'a' is still nullable: its value is a nullable too, and one check proves one of them; copy it to a local
// DIAG: narrowed_iteration_unproven.k:116:22: error [SC265E]: 'a' is still nullable: its value is a nullable too, and one check proves one of them; copy it to a local
// DIAG-NOT: {{error|warning}}
