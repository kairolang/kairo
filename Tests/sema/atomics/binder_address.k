// A binder over an atomic place holds the value one read gave, in a local of its
// arm or its turn of the loop. A pointer to it may not outlive that.

struct P { var a: atomic i64 = 1; var b: i64 = 2 }

struct Plain { var a: i64 = 1; var b: i64 = 2 }

struct Keep { var p: *const i64? = null }

struct Row {
    var a: [atomic i64; 3] = [1, 2, 3]

    fn op in (const self) -> yield *const atomic i64 {
        for i in 0..3 {
            yield const &self.a[i]
        }
    }
}

struct Table {
    var a: [atomic i64; 3] = [1, 2, 3]

    fn op in (const self) -> yield (i32, *const atomic i64) {
        for i in 0..3 {
            yield (i, const &self.a[i])
        }
    }
}

struct PlainRow {
    var a: [i64; 3] = [1, 2, 3]

    fn op in (const self) -> yield *const i64 {
        for i in 0..3 {
            yield const &self.a[i]
        }
    }
}

fn returned(s: *P) -> *const i64 {
    match *s {
        case P(const a, _) {
            return const &a
        }
    }
}

fn stored(s: *P, k: *Keep) {
    match *s {
        case P(const a, _) {
            k->p = const &a
        }
    }
}

fn captured(s: *P) -> fn () -> i64 {
    match *s {
        case P(const a, _) {
            return fn () |*a| -> i64 {
                return *a
            }
        }
    }
}

fn looped(row: *[atomic i64; 2], k: *Keep) {
    for const x in *row {
        k->p = const &x
    }
}

fn rows(r: *Row, t: *Table, k: *Keep) {
    for const x in *r {
        k->p = const &x
    }

    for (const i, const y) in *t {
        k->p = const &y
    }
}

fn value_returned(s: *P) -> *const i64 {
    return match *s {
        case P(const a, _) => const &a
    }
}

fn value_stored(s: *P, k: *Keep) {
    k->p = match *s {
        case P(const a, _) => const &a
    }
}

fn value_kept(s: *P) -> i64 {
    var *q = match *s {
        case P(const a, _) => const &a
    }

    return *q
}

fn read(p: *const i64) -> i64 {
    return *p
}

fn value_passed(s: *P) -> i64 {
    return read(
        match *s {
            case P(const a, _) => const &a
        },
    )
}

fn value_accepted(s: *P, t: *Plain, r: *PlainRow, k: *Keep) -> *const i64 {
    k->p = match *s {
        case P(const a, _) => if a == 1 => const &s->b else => const &t->b
    }

    for const x in *r {
        k->p = const &x
    }

    var *q = match *t {
        case Plain(const a, _) => const &a
    }

    return if *q == 1 => q
           else => match *t {
               case Plain(const a, _) => const &a
           }
}

fn accepted(s: *P, t: *Plain) -> *const i64 {
    match *s {
        case P(const a, _) {
            var *at = const &a
            s->a = 5
            if *at == a {
                return const &s->b
            }
        }
    }

    match *t {
        case Plain(const a, _) {
            return const &a
        }
    }
}

fn main() -> i32 {
    return 0
}

// --- lit wiring ---
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not='error ['
// CHECK: binder_address.k:43:{{[0-9]+}}: error [SC484E]: a pointer that borrows 'a' is returned from the function
// CHECK: 'a' holds the value one read of an atomic gave; take a pointer to the atomic itself
// CHECK: binder_address.k:51:{{[0-9]+}}: error [SC484E]
// CHECK: binder_address.k:59:{{[0-9]+}}: error [SC484E]
// CHECK: binder_address.k:68:{{[0-9]+}}: error [SC484E]: a pointer that borrows 'x'
// CHECK: binder_address.k:74:{{[0-9]+}}: error [SC484E]: a pointer that borrows 'x'
// CHECK: binder_address.k:78:{{[0-9]+}}: error [SC484E]: a pointer that borrows 'y'
// CHECK: binder_address.k:84:{{[0-9]+}}: error [SC484E]: a pointer that borrows 'a' is the value of the 'match'
// CHECK: binder_address.k:90:{{[0-9]+}}: error [SC484E]: a pointer that borrows 'a' is the value of the 'match'
// CHECK: binder_address.k:96:{{[0-9]+}}: error [SC484E]: a pointer that borrows 'a' is the value of the 'match'
// CHECK: binder_address.k:109:{{[0-9]+}}: error [SC484E]: a pointer that borrows 'a' is the value of the 'match'
