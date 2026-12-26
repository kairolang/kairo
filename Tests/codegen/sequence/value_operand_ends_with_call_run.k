// A by-value parameter ends when its function returns, also where the argument
// was bound to a local ahead of the call because a later operand can leave, and
// where a `fn` value or a closure is called, or the arguments are named and out
// of order. Two calls in one expression take the same lock one after the
// other, and neither function reads an argument that has ended.

import std::io::println

var taken:   bool = false
var refused: i32  = 0

fn lock() {
    if taken {
        refused += 1
    }

    taken = true
}

/// No transfer of its own: a function that only reads one is handed a
/// reference.
class Guard {
    pub var n: i32

    fn Guard(self, n: i32) {
        self.n = n
        lock()
    }

    fn op finally(self) {
        self.n = -100
        taken  = false
    }

    pub fn id(const self) -> i32 {
        return self.n
    }
}

/// Moved: the source lets go of the lock.
class Hold {
    pub var on: bool

    fn Hold(self) {
        self.on = true
        lock()
    }

    @move fn Hold(self, other: Self) {
        self.on  = other.on
        other.on = false
    }

    fn op finally(self) {
        if self.on {
            taken = false
        }

        self.on = false
    }
}

class Err {
    fn Err(self) { }

    fn op panic (const self) -> string {
        return "left"
    }
}

@no_inline fn may(c: bool) panic -> i32 {
    if c {
        panic Err()
    }

    return 3
}

class Room {
    pub var size: i32

    fn Room(self, size: i32) {
        self.size = size
    }

    @no_inline fn enter(const self, g: Guard, k: i32) -> i32 {
        return g.id() + k + self.size
    }
}

@no_inline fn more() -> i32 {
    return 3
}

@no_inline fn work(g: Guard, k: i32) -> i32 {
    return g.id() + k
}

@no_inline fn use_hold(h: Hold, k: i32) -> i32 {
    return if (h.on) => k else => 0
}

fn end(const tag: string, v: i32) {
    println(f"{tag}: {v}, refused {refused}")
    refused = 0
    taken   = false
}

fn named() panic -> i32 {
    return work(Guard(1), may(false)) + work(Guard(2), 3)
}

fn named_hold() panic -> i32 {
    return use_hold(Hold(), may(false)) + use_hold(Hold(), 3)
}

fn method() panic -> i32 {
    var r = Room(10)
    return r.enter(Guard(1), may(false)) + r.enter(Guard(2), 3)
}

fn out_of_order() panic -> i32 {
    return work(k: may(false), g: Guard(1)) + work(k: more(), g: Guard(2))
}

fn out_of_order_hold() -> i32 {
    return use_hold(k: more(), h: Hold()) + use_hold(k: more(), h: Hold())
}

fn in_condition() panic -> i32 {
    if work(Guard(1), may(false)) > 0 && work(Guard(2), 3) > 0 {
        return 1
    }

    return 0
}

fn in_match() panic -> i32 {
    match work(Guard(1), may(false)) {
        default {
            return work(Guard(2), 3)
        }
    }
}

fn by_value(f: fn(Hold, i32) -> i32) -> i32 {
    return f(Hold(), 1) + f(Hold(), 2)
}

fn main() -> i32 {
    end("function", try named() catch => 0)
    end("moved in", try named_hold() catch => 0)
    end("method", try method() catch => 0)
    end("out of order", try out_of_order() catch => 0)
    end("out of order, moved in", out_of_order_hold())
    end("condition", try in_condition() catch => 0)
    end("match", try in_match() catch => 0)
    end("fn value", by_value(use_hold))
    var c = fn (h: Hold, k: i32) -> i32 {
        return if (h.on) => k else => 0
    }

    end("closure", c(Hold(), 1) + c(Hold(), 2))
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -w -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK:      function: 9, refused 0
// CHECK-NEXT: moved in: 6, refused 0
// CHECK-NEXT: method: 29, refused 0
// CHECK-NEXT: out of order: 9, refused 0
// CHECK-NEXT: out of order, moved in: 6, refused 0
// CHECK-NEXT: condition: 1, refused 0
// CHECK-NEXT: match: 5, refused 0
// CHECK-NEXT: fn value: 3, refused 0
// CHECK-NEXT: closure: 3, refused 0
