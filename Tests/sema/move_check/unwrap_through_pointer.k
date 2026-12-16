// `unwrap!(p->v)` is `p->v`'s own storage, so a transfer of a payload that
// cannot be copied is refused there as a transfer of the field is (SC373E,
// moves.mdx): borrowed, handed off with std::move or read in place it is fine,
// and so is a payload that copies.
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["

class Own {
    pub var id: i32
    pub fn Own(self, id: i32) {
        self.id = id
    }

    @move fn Own(self, other: Self) {
        self.id = other.id
    }
}

class Holder {
    pub var v: Own?
    pub var n: i32?
    pub fn Holder(self) {
        self.v = Own(1)
        self.n = 2
    }

    // `self` still moves
    pub fn take(self) -> Own {
        return unwrap!(self.v)
    }
}

fn eat(o: Own) -> i32 {
    return o.id
}

fn peek(const o: Own) -> i32 {
    return o.id
}

fn into_var(p: *Holder) -> i32 {
    // CHECK: unwrap_through_pointer.k:[[@LINE+1]]:13: error [SC373E]: cannot move a value of type 'Own' out of 'unwrap!(p->v)': it is reached through a pointer or a reference
    var a = unwrap!(p->v)
    return a.id
}

fn returned(p: *Holder) -> Own {
    // CHECK: unwrap_through_pointer.k:[[@LINE+1]]:12: error [SC373E]: cannot move a value of type 'Own' out of 'unwrap!(p->v)'
    return unwrap!(p->v)
}

fn passed(p: *Holder) -> i32 {
    // CHECK: unwrap_through_pointer.k:[[@LINE+1]]:16: error [SC373E]: cannot move a value of type 'Own' out of 'unwrap!(p->v)'
    return eat(unwrap!(p->v))
}

fn pointee(p: *(Own?)) -> i32 {
    // CHECK: unwrap_through_pointer.k:[[@LINE+1]]:13: error [SC373E]: cannot move a value of type 'Own' out of 'unwrap!(*p)'
    var a = unwrap!(*p)
    return a.id
}

fn <T> generic(p: *Holder, t: T) -> i32 {
    // CHECK: unwrap_through_pointer.k:[[@LINE+1]]:13: error [SC373E]: cannot move a value of type 'Own' out of 'unwrap!(p->v)'
    var a = unwrap!(p->v)
    return a.id
}

fn fine(p: *Holder, q: *(Own?)) -> i32 {
    var *b = &unwrap!(p->v)
    var n  = unwrap!(p->n)
    var c  = std::move(unwrap!(p->v))
    return b->id + n + c.id + peek(unwrap!(*q)) + unwrap!(*q).id
}

fn main() -> i32 {
    return 0
}
