// The members of a C++ record's unnamed union are fields of the record that lie in the same
// bytes: a write to one ends a binder matched in another. A write to a field beside the
// union, or to a member of another unnamed union, does not; neither does one to another
// field of the same unnamed struct in the union. The same holds at any depth, in a record
// that is a union, in a base and in an instance of a template.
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

fn in_a_union_two_levels_down() -> i32 {
    var c: Nest
    c.deep = Two { x: 5, y: 6 }
    match c.deep {
        case const p {
            c.over = 99
            return p.x + p.y
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'p' is read after a change to 'c.deep', which it was matched in
        }
    }
}

fn under_the_outer_member() -> i32 {
    var c: Nest
    c.deep = Two { x: 5, y: 6 }
    match c.deep {
        case const p {
            c.whole = Two { x: 9, y: 9 }
            return p.x + p.y
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'p' is read after a change to 'c.deep', which it was matched in
        }
    }
}

fn over_the_inner_member() -> i32 {
    var c: Nest
    c.whole = Two { x: 5, y: 6 }
    match c.whole {
        case const p {
            c.deep = Two { x: 9, y: 9 }
            return p.x + p.y
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'p' is read after a change to 'c.whole', which it was matched in
        }
    }
}

fn over_a_bit_field() -> i32 {
    var c: Nest
    c.whole = Two { x: 5, y: 6 }
    match c.whole {
        case const p {
            c.low = 2
            return p.x + p.y
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'p' is read after a change to 'c.whole', which it was matched in
        }
    }
}

fn in_a_union_with_a_name() -> i32 {
    var c: Nest
    c.named.half = Two { x: 5, y: 6 }
    match c.named.half {
        case const p {
            c.named.bits = 99
            return p.x + p.y
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'p' is read after a change to 'c.named.half', which it was matched in
        }
    }
}

fn beside_the_inner_union() -> i32 {
    var c: Nest
    c.deep = Two { x: 5, y: 6 }
    match c.deep {
        case const p {
            c.next       = Two { x: 9, y: 9 }
            c.named.bits = 9
            c.low        = 1
            return p.x + p.y
        }
    }
}

fn before_the_inner_union() -> i32 {
    var c: Nest
    c.next = Two { x: 5, y: 6 }
    match c.next {
        case const p {
            c.deep       = Two { x: 9, y: 9 }
            c.over       = 9
            c.named.bits = 9
            return p.x + p.y
        }
    }
}

fn a_record_that_is_a_union() -> i32 {
    var c: Top
    c.first = Two { x: 5, y: 6 }
    match c.first {
        case const p {
            c.both = Two { x: 9, y: 9 }
            return p.x + p.y
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'p' is read after a change to 'c.first', which it was matched in
        }
    }
}

fn side_by_side_in_that_record() -> i32 {
    var c: Top
    c.first = Two { x: 5, y: 6 }
    match c.first {
        case const p {
            c.second = Two { x: 9, y: 9 }
            return p.x + p.y
        }
    }
}

fn the_union_of_a_base() -> i32 {
    var c: Derived
    c.left = Two { x: 5, y: 6 }
    match c.left {
        case const p {
            c.left_raw = 99
            return p.x + p.y
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'p' is read after a change to 'c.left', which it was matched in
        }
    }
}

fn the_union_of_a_base_by_a_pointer() -> i32 {
    var c: Derived
    c.right = Two { x: 5, y: 6 }
    var *q = &c
    match c.right {
        case const p {
            q->right_raw = 99
            return p.x + p.y
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'p' is read after a change to 'c.right', which it was matched in
        }
    }
}

fn the_union_of_another_base() -> i32 {
    var c: Derived
    c.left = Two { x: 5, y: 6 }
    var *q = &c
    match c.left {
        case const p {
            c.right_raw  = 9
            q->right_raw = 9
            c.own        = 9
            return p.x + p.y
        }
    }
}

fn in_an_instance_of_a_template() -> i32 {
    var c: Cell<Two>
    c.value = Two { x: 5, y: 6 }
    match c.value {
        case const p {
            c.raw = 99
            return p.x + p.y
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'p' is read after a change to 'c.value', which it was matched in
        }
    }
}

fn beside_it_in_an_instance() -> i32 {
    var c: Cell<Two>
    c.value = Two { x: 5, y: 6 }
    match c.value {
        case const p {
            c.tag = 99
            return p.x + p.y
        }
    }
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not="error ["
