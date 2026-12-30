// An object on the heap outlives the statement that builds it. A view of a
// temporary that `@create T(...)` hands to a constructor that stores it is an
// error, written or by default. A copy, a literal, a constructor that only
// reads the view and the address of a local are fine.

fn mk() -> string {
    var n = 1
    return f" text {n} "
}

class Kept {
    pub var s: string

    fn Kept(self, s: string = mk().trim()) {
        self.s = s
    }
}

class Reads {
    pub var n: usize

    fn Reads(self, s: string) {
        self.n = s.size()
    }
}

class Points {
    pub var p: *const i32

    fn Points(self, p: *const i32) {
        self.p = p
    }
}

fn main() -> i32 {
    var *a  = @create Kept(mk().trim())
    var *b  = @create Kept()
    var *c  = @create Kept(mk().trim().copy())
    var *d  = @create Kept("text")
    var *e  = @create Reads(mk().trim())
    var sum = a->s.size() + b->s.size() + c->s.size() + d->s.size() + e->n
    @destroy a
    @destroy b
    @destroy c
    @destroy d
    @destroy e

    var q: *Points? = null
    {
        var n = 3
        q = @create Points(&n)
        sum += *q->p as usize
        @destroy q
    }

    return sum as i32
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: stored_view_created.k:36:15: error [SC484E]: {{.*}} that borrows a temporary initializes 'a'
// CHECK: stored_view_created.k:37:23: error [SC484E]: {{.*}} that borrows a temporary initializes 'b'
// CHECK: stored_view_created.k:14:31: note [{{.*}}]: this default is a view of a temporary
