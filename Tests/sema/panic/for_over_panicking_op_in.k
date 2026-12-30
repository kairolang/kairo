// An 'op in' that panics and is no generator itself, but returns the handle of
// one, is SC116E where a 'for' loop calls it. A direct call of it is an
// ordinary panicking call.

struct E1 {
    var code: i32
}

class Bag {
    pub var n: i32

    fn Bag(self, n: i32) {
        self.n = n
    }

    fn items(self) -> yield i32 {
        yield self.n
    }

    fn op in (self) panic(E1) -> Yield<i32> {
        if self.n < 0 {
            panic E1 { code: self.n }
        }

        return self.items()
    }
}

fn direct(b: *Bag) panic(E1) -> i32 {
    var it = b->op in()
    return 0
}

fn looped(b: *Bag) panic(E1) -> i32 {
    for x in *b {
        return x
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="warning ["
// CHECK: for_over_panicking_op_in.k:35:14: error [SC116E]: a 'for' loop over a panicking 'op in' is not yet supported
