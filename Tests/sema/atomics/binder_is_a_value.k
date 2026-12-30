// A binder of a match on an atomic, or on a record with an atomic field, holds
// the value that was read. A write to the place after it changes no binder.

struct P { var a: atomic i64 = 1; var b: i64 = 2 }

fn give(p: *atomic i64) { }

fn use_it(x: i64) -> i64 {
    return x
}

fn whole(n: *atomic i64) -> i64 {
    match *n {
        case 0 {
            return 0
        } case var x {
            *n = 5
            return use_it(x)
        }
    }
}

fn local() -> i64 {
    var n: atomic i64 = 3
    match n {
        case 0 {
            return 0
        } case var x {
            n = 5
            give(&n)
            return use_it(x)
        }
    }
}

fn field(s: *P) -> i64 {
    match *s {
        case P(const a, const b) {
            var at = &a
            s->a = 5
            return use_it(a) + b + *at
        }
    }
}

fn own() -> i64 {
    var s = P()
    match s {
        case P(const a, const b) {
            var *at = const &a
            s.a = 5
            return use_it(a) + b + *at
        }
    }
}

fn main() -> i32 {
    return 0
}

// --- lit wiring ---
// RUN: %kairo --type-check-only %s
