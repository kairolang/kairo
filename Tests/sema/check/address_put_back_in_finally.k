// A 'finally' runs at the end of the block it is in, so one that puts a pointer
// back does so for every address the block stores in it, also when it is written
// above the store. One that names neither the pointer nor the variable, and one
// of a block outside the variable's, do not.

struct Ctx {
    var cur:   *i32?
    var depth: i32
}

static kept: *i32? = &null

fn work(@inout n: i32) { }

fn ok_field(c: *Ctx) {
    var *was? = c->cur
    finally {
        c->cur = was
    }

    var x = 1
    c->cur = &x
    c->depth += 1
}

fn ok_static() {
    finally {
        kept = &null
    }

    var x = 1
    kept = &x
}

fn other_named(c: *Ctx) {
    var n = 0
    finally {
        work(&n)
    }

    var x = 1
    c->cur = &x
}

fn outer_block(c: *Ctx) {
    finally {
        c->cur = &null
    }

    {
        var x = 1
        c->cur = &x
    }

    work(&c->depth)
}

fn after_the_block(c: *Ctx) {
    {
        finally {
            c->cur = &null
        }
    }

    var x = 1
    c->cur = &x
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: address_put_back_in_finally.k:42:14: error [SC484E]: a pointer that borrows 'x' is stored through the parameter 'c', which outlives 'x', but 'x' is destroyed at the end of its block
// CHECK: address_put_back_in_finally.k:52:18: error [SC484E]: a pointer that borrows 'x' is stored through the parameter 'c', which outlives 'x', but 'x' is destroyed at the end of its block
// CHECK: address_put_back_in_finally.k:66:14: error [SC484E]: a pointer that borrows 'x' is stored through the parameter 'c', which outlives 'x', but 'x' is destroyed at the end of its block
