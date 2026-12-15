// A function that returns a pointer into an object its `const` parameter,
// its `self` or an `@inout` argument refers to borrows that object, as a
// returned slice of it does (collections.mdx, How long a slice literal's
// storage lives). Kept past a temporary passed there the pointer dangles,
// and so does one returned over a local. A use inside the statement, a
// pointer into a local of the same block, one through a pointer, one into
// what a slice views, and an `unsafe` pointer are accepted.

class S {
    pub var n:  i32   = 1
    pub var xs: [i32] = [4, 5]

    pub fn at(self, i: usize) -> *i32 {
        return &self.xs[i]
    }

    pub fn raw(self) -> unsafe *i32 {
        return unsafe &self.n
    }
}

fn make(x: i32) -> S {
    var s = S()
    s.n = x
    return s
}

fn first(const s: S, i: i32) -> *const i32 {
    return const &s.n
}

fn through(p: *S) -> *i32 {
    return &p->n
}

fn seen(const v: [i32;]) -> *const i32 {
    return const &v[0]
}

fn ret_local() -> *const i32 {
    var s = S()
    return first(s, 0)
}

fn main() -> i32 {
    var *p = first(make(1), 0)
    var *q = make(2).at(0)
    var n  = *first(make(3), 0)

    var        s  = S()
    var        *a = first(s, 0)
    var        *b = s.at(1)
    var        *c = through(&s)
    var        *d = seen(s.xs)
    var unsafe *e = make(4).raw()
    return *p + *q + n + *a + *b + *c + *d
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: pointer_into_temporary.k:42:12: error [SC484E]: a pointer that borrows 's' is returned from the function, but 's' is destroyed at the end of its block
// CHECK-NEXT: pointer_into_temporary.k:42:18: note [I900N]: the pointer borrows 's' here
// CHECK: pointer_into_temporary.k:46:14: error [SC484E]: a pointer that borrows a temporary initializes 'p', but the temporary is destroyed at the end of the statement
// CHECK-NEXT: pointer_into_temporary.k:46:20: note [I900N]: the pointer borrows this temporary
// CHECK: pointer_into_temporary.k:47:14: error [SC484E]: a pointer that borrows a temporary initializes 'q', but the temporary is destroyed at the end of the statement
// CHECK-NEXT: pointer_into_temporary.k:47:14: note [I900N]: the pointer borrows this temporary
