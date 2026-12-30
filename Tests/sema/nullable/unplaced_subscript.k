// The base of a subscript reads the value of a nullable. One that is no
// place a check follows is refused by the nullness error

struct Holder {
    pub var name:  string? = null
    pub var items: [i32]   = []
}

fn text() -> string? {
    return "ab".copy()
}

fn call_result() {
    var c = text()[0]
}

fn through_pointer(p: unsafe *Holder) {
    var c = p->name[0]
}

fn through_safe_access(h: Holder?) {
    var c = h?.items[0]
}

fn tuple_element(p: ([i32]?, i32)) {
    if p.0? {
        var c = p.0[0]
    }
}

// One check of a nullable of a nullable proves one of the two
fn nullable_twice(a: ([i32]?)?) {
    if a? {
        var c = a[0]
    }
}

fn main() -> i32 {
    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not=error
// DIAG: unplaced_subscript.k:14:13: error [SC265E]: 'text()' is nullable and no check narrows it: it goes through a call, which a null check does not follow; copy it to a local
// DIAG: unplaced_subscript.k:18:13: error [SC265E]: 'p->name' is nullable and no check narrows it: it goes through '->', which a null check does not follow; copy it to a local
// DIAG: unplaced_subscript.k:22:13: error [SC265E]: 'h?.items' is nullable and no check narrows it: it goes through '?.', which a null check does not follow; copy it to a local
// DIAG: unplaced_subscript.k:27:17: error [SC265E]: 'p.0' is nullable and no check narrows it: it goes through a tuple element, which a null check does not follow; copy it to a local
// DIAG: unplaced_subscript.k:34:17: error [SC265E]: 'a' is still nullable: its value is a nullable too, and one check proves one of them; copy it to a local
// DIAG-NOT: {{error|warning}}
