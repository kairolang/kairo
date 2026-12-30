// An address of a local kept past the local's block dangles also when a number
// it leads to is read or written before then: '*p', 'p->n' and 's[i]' change
// no pointer, nor does a call that is handed the number behind a local's pointer.
// What may put another address there ends the check: an assignment to the
// pointer, a '&' of it, an operator of a class, or a call that is handed the
// number behind a static's pointer.

struct Pair {
    var n: i32
    var m: i32
}

struct Link {
    var to: *Pair
    var n:  i32
}

fn show(n: i32) { }

fn written() -> i32 {
    var z  = 1
    var *y = &z
    {
        var a = 10
        y  = &a
        *y = 15
    }

    return *y
}

fn read() -> i32 {
    var z  = 1
    var *y = &z
    var r  = 0
    {
        var b = 10
        y = &b
        r = *y + 1
    }

    return r + *y
}

fn field_written() -> i32 {
    var z  = Pair { n: 1, m: 2 }
    var *y = &z
    {
        var c = Pair { n: 3, m: 4 }
        y = &c
        y->n += 5
        (*y).m = 6
    }

    return y->n
}

fn handed_to_call() -> i32 {
    var z  = 1
    var *y = &z
    {
        var d = 10
        y = &d
        show(*y)
        show(*y + 1)
    }

    return *y
}

fn formatted() -> string {
    var z  = 1
    var *y = &z
    var s  = ""
    {
        var e = 10
        y = &e
        s = f"{*y}"
    }

    return s + f"{*y}"
}

fn element_read() -> i32 {
    var z               = [1, 2]
    var s: [const i32;] = z[0..2]
    var r               = 0
    {
        var f = [3, 4]
        s = f[0..2]
        r = s[0]
    }

    return r + s[0]
}

fn two_pointers() -> i32 {
    var p  = Pair { n: 1, m: 2 }
    var z  = Link { to: &p, n: 1 }
    var *y = &z
    {
        var h = Link { to: &p, n: 2 }
        y        = &h
        y->to->n = 3
    }

    return y->n
}

fn through_param(o: *Link) {
    var i = Pair { n: 1, m: 2 }
    o->to = &i
    o->n  = 1
}

fn returned() -> *i32 {
    var j  = 1
    var *p = &j
    *p = 2
    return p
}

fn ok_put_back() -> i32 {
    var z  = 1
    var *y = &z
    {
        var x = 10
        y  = &x
        *y = 15
        y  = &z
    }

    return *y
}

fn ok_put_back_field(o: *Link) {
    var *was = o->to
    var x    = Pair { n: 1, m: 2 }
    o->to    = &x
    o->to->n = 2
    o->n     = 3
    o->to    = was
}

fn point_at(@inout p: *i32, @inout n: i32) { }

fn ok_lent() -> i32 {
    var z  = 1
    var *y = &z
    {
        var x = 10
        y = &x
        point_at(&y, &z)
    }

    return *y
}

class Handle {
    pub var to:  *i32
    pub var was: *i32

    pub fn Handle(self, p: *i32) {
        self.to  = p
        self.was = p
    }

    pub fn op ->(self) -> *Pair {
        self.to = self.was
        return &one
    }
}

static one: Pair = Pair { n: 1, m: 1 }

fn ok_operator(q: *i32) -> i32 {
    var h = Handle(q)
    var r = 0
    {
        var x = 10
        h.to = &x
        r    = h->n
    }

    return r
}

static num:  i32  = 1
static kept: *i32 = &num

fn drop_kept(n: i32) {
    kept = &num
}

fn ok_static_in_call() {
    var x = 10
    kept = &x
    drop_kept(*kept)
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: address_stored_then_pointee_used.k:25:14: error [SC484E]: a pointer that borrows 'a' is stored to 'y', which is declared outside the block of 'a', but 'a' is destroyed at the end of its block
// CHECK: address_stored_then_pointee_used.k:38:13: error [SC484E]: a pointer that borrows 'b' is stored to 'y', which is declared outside the block of 'b', but 'b' is destroyed at the end of its block
// CHECK: address_stored_then_pointee_used.k:50:13: error [SC484E]: a pointer that borrows 'c' is stored to 'y', which is declared outside the block of 'c', but 'c' is destroyed at the end of its block
// CHECK: address_stored_then_pointee_used.k:63:13: error [SC484E]: a pointer that borrows 'd' is stored to 'y', which is declared outside the block of 'd', but 'd' is destroyed at the end of its block
// CHECK: address_stored_then_pointee_used.k:77:13: error [SC484E]: a pointer that borrows 'e' is stored to 'y', which is declared outside the block of 'e', but 'e' is destroyed at the end of its block
// CHECK: address_stored_then_pointee_used.k:90:13: error [SC484E]: a slice that borrows 'f' is stored to 's', which is declared outside the block of 'f', but 'f' is destroyed at the end of its block
// CHECK: address_stored_then_pointee_used.k:103:20: error [SC484E]: a pointer that borrows 'h' is stored to 'y', which is declared outside the block of 'h', but 'h' is destroyed at the end of its block
// CHECK: address_stored_then_pointee_used.k:112:13: error [SC484E]: a pointer that borrows 'i' is stored through the parameter 'o', which outlives 'i', but 'i' is destroyed at the end of its block
// CHECK: address_stored_then_pointee_used.k:120:12: error [SC484E]: a pointer that borrows 'j' is returned from the function, but 'j' is destroyed at the end of its block
