// The members of a C++ record's unnamed union are fields of the record that lie in the same
// bytes: a write to one ends a binder matched in another. A write to a field beside the
// union, or to a member of another unnamed union, does not; neither does one to another
// field of the same unnamed struct in the union.
ffi "c++" import "inputs/unnamed_union.hh"

fn by_its_name() -> i32 {
    var c: Rec
    c.pair = Two { x: 5, y: 6 }
    match c.pair {
        case const p {
            c.raw = 99
            return p.x + p.y
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'p' is read after a change to 'c.pair', which it was matched in
        }
    }
}

fn through_a_pointer() -> i32 {
    var c: Rec
    c.pair = Two { x: 5, y: 6 }
    var *q = &c
    match c.pair {
        case const p {
            q->raw = 99
            return p.x + p.y
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'p' is read after a change to 'c.pair', which it was matched in
        }
    }
}

fn beside_the_union() -> i32 {
    var c: Rec
    c.pair = Two { x: 5, y: 6 }
    var *q = &c
    match c.pair {
        case const p {
            c.tag    = 1
            q->tag   = 2
            c.large  = 3
            q->small = 4
            return p.x + p.y
        }
    }
}

fn beside_it_in_a_struct() -> i32 {
    var c: Pack
    c.pair = Two { x: 5, y: 6 }
    match c.pair {
        case const p {
            c.beside = 99
            return p.x + p.y
        }
    }
}

fn over_a_struct() -> i32 {
    var c: Pack
    c.pair = Two { x: 5, y: 6 }
    match c.pair {
        case const p {
            c.raw = 99
            return p.x + p.y
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'p' is read after a change to 'c.pair', which it was matched in
        }
    }
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not="error ["
