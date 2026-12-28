// An extension's operator refers to its left operand, whatever its `self`
// says, so the local that operand is bound to ahead of a right one with an
// effect keeps its destructor. A right operand taken by value ends once, in
// the operator or after it. Nothing is left live after the statement, the
// iteration or the condition that made it, and nothing ends twice.

import std::io::println

var live: i32 = 0
var over: i32 = 0

/// Counts the objects that hold a value. `over` counts the ones ended twice.
class Held {
    pub var id: i32

    fn Held(self, id: i32) {
        self.id = id
        live += 1
    }

    @move fn Held(self, other: Self) {
        self.id  = other.id
        other.id = 0
    }

    fn op finally(self) {
        if self.id < 0 {
            over += 1
        }

        if self.id > 0 {
            live -= 1
            self.id = -1
        }
    }
}

/// Compares through a member: only in a generic body, where the operator is
/// the instance's, is the left operand an argument.
class Own {
    pub var held: Held

    fn Own(self, id: i32) {
        self.held = Held(id)
    }

    @move fn Own(self, other: Self) = default

    pub fn op == (const self, const o: Own) -> bool {
        return self.held.id == o.held.id
    }
}

extend Held impl Eq {
    fn op == (const self, const o: Held) -> bool {
        return self.id == o.id
    }
}

extend Held {
    fn op < (const self, const o: Held) -> bool {
        return self.id < o.id
    }

    fn op - (self, const o: Held) -> i32 {
        return self.id - o.id
    }

    /// Takes its right operand.
    fn op + (const self, o: Held) -> i32 {
        var kept = o
        return self.id + kept.id
    }

    /// Takes its right operand and leaves it alone.
    fn op * (const self, o: Held) -> i32 {
        return self.id * o.id
    }
}

/// A list and a string beside what is counted.
class Row {
    pub var name: string
    pub var list: [i32]
    pub var held: Held

    fn Row(self, id: i32) {
        self.held = Held(id)
        self.name = f"a name too long to be kept in the string {id}"
        self.list.push(id)
    }

    @move fn Row(self, other: Self) = default
}

extend Row impl Eq {
    fn op == (const self, const o: Row) -> bool {
        return self.held.id == o.held.id && self.name == o.name && self.list == o.list
    }
}

@no_inline fn make(id: i32) -> Held {
    return Held(id)
}

@no_inline fn own(id: i32) -> Own {
    return Own(id)
}

@no_inline fn row(id: i32) -> Row {
    return Row(id)
}

@no_inline fn list(id: i32) -> [Held] {
    var out: [Held]
    out.push(Held(id))
    out.push(Held(id + 1))
    return out
}

fn <T impl Eq> same(f: fn (i32) -> T) -> bool {
    var out = f(1) == f(1)
    return out
}

fn show(const name: string, got: i32) {
    println(f"{name}: {got}, live {live}, twice {over}")
    live = 0
    over = 0
}

fn in_loop() -> i32 {
    var n = 0
    for var i: i32 = 1; i < 4; ++i {
        if make(i) == make(2) {
            n += 1
        }

        n += live * 100
    }

    return n
}

fn in_while() -> i32 {
    var n = 1
    while make(n) < make(4) {
        n += 1 + live * 100
    }

    return n
}

fn main() -> i32 {
    var equal = make(1) == make(1)
    show("equal", equal as i32)
    var not_equal = make(1) != make(1)
    show("not equal", not_equal as i32)
    var less = make(1) < make(2)
    show("less", less as i32)

    if make(1) == make(1) {
        show("in an if", 1)
    }

    show("loop", in_loop())
    show("while", in_while())
    var both = make(1) == make(1) && make(2) == make(3)
    show("and", both as i32)
    var either = make(1) == make(2) || make(3) == make(3)
    show("or", either as i32)
    var rows = row(1) == row(1)
    show("fields", rows as i32)
    var lists = list(1) == list(1)
    show("lists", lists as i32)
    show("generic", same(make) as i32)
    show("generic, member", same(own) as i32)
    var less_by = make(5) - make(3)
    show("mutable self", less_by)
    var moved_on = make(1) + make(2)
    show("by value, moved on", moved_on)
    var read = make(2) * make(3)
    show("by value, read", read)
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -w -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK: equal: 1, live 0, twice 0
// CHECK-NEXT: not equal: 0, live 0, twice 0
// CHECK-NEXT: less: 1, live 0, twice 0
// CHECK-NEXT: in an if: 1, live 0, twice 0
// CHECK-NEXT: loop: 1, live 0, twice 0
// CHECK-NEXT: while: 4, live 0, twice 0
// CHECK-NEXT: and: 0, live 0, twice 0
// CHECK-NEXT: or: 1, live 0, twice 0
// CHECK-NEXT: fields: 1, live 0, twice 0
// CHECK-NEXT: lists: 1, live 0, twice 0
// CHECK-NEXT: generic: 1, live 0, twice 0
// CHECK-NEXT: generic, member: 1, live 0, twice 0
// CHECK-NEXT: mutable self: 2, live 0, twice 0
// CHECK-NEXT: by value, moved on: 3, live 0, twice 0
// CHECK-NEXT: by value, read: 6, live 0, twice 0
