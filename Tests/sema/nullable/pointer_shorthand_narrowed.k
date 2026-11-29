// `var *d = x` with `x: *T?` proven non-null reads `x` as its value, as
// `var d: *T = x` does: `d` is `*T` and the shorthand is accepted. Where
// `x` is not proven (a nullable parameter, known null, reassigned from a
// call), the initializer is still the nullable and the shorthand is
// SC266E. `var *d? = x` keeps the nullable either way.

struct Doc { pub var kind: i32 }
struct Cmd { pub var doc: *Doc? }

fn find(c: Cmd) -> *Doc? { return c.doc }

fn field_path(c: Cmd) -> i32 {
    if c.doc == null { return 0 }
    var *d = c.doc
    return d->kind
}

fn annotated(c: Cmd) -> i32 {
    if c.doc == null { return 0 }
    var d: *Doc = c.doc
    return d->kind
}

fn param(p: *Doc?) -> i32 {
    if !p? { return 0 }
    var *d = p
    var e = d
    return d->kind + e->kind
}

fn in_branch(p: *Doc?) -> i32 {
    if p? {
        var *d = p
        return d->kind
    }
    return 0
}

fn local(c: Cmd) -> i32 {
    var *q? = find(c)
    if q == null { return 0 }
    var *d = q
    return d->kind
}

fn keeps_nullable(p: *Doc?) -> i32 {
    if !p? { return 0 }
    var *d? = p
    return d->kind
}

fn unproven(p: *Doc?) -> i32 {
    var *d = p
    return 0
}

fn known_null(p: *Doc?) -> i32 {
    if p? { return 0 }
    var *d = p
    return 0
}

fn reassigned(c: Cmd, p: *Doc?) -> i32 {
    var *q? = p
    if !q? { return 0 }
    q = find(c)
    var *d = q
    return 0
}

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG
// DIAG-NOT: {{error|warning}}
// DIAG: pointer_shorthand_narrowed.k:27:9: warning [SC226W]: 'e' is a pointer; write '*e'
// DIAG-NOT: {{error|warning}}
// DIAG: pointer_shorthand_narrowed.k:53:10: error [SC266E]: '*d' is initialized with a nullable '*Doc?'; write '*d?' so the declaration says it may be null
// DIAG-NOT: {{error|warning}}
// DIAG: pointer_shorthand_narrowed.k:59:10: error [SC266E]: '*d' is initialized with a nullable '*Doc?'; write '*d?' so the declaration says it may be null
// DIAG-NOT: {{error|warning}}
// DIAG: pointer_shorthand_narrowed.k:67:10: error [SC266E]: '*d' is initialized with a nullable '*Doc?'; write '*d?' so the declaration says it may be null
// DIAG-NOT: {{error|warning}}
