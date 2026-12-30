// The by-value parameters of a `fn` value or a closure end last first, as
// those of a function called by name do: what the second argument does at its
// end may still use the first. The first is bound ahead of the call, because
// making the second has an effect. The order is the same where the type of the
// result could hold an address.

import std::io::println

var open: bool = false
var lost: i32  = 0

class File {
    pub var on: bool

    fn File(self) {
        self.on = true
        open    = true
    }

    @move fn File(self, other: Self) {
        self.on  = other.on
        other.on = false
    }

    fn op finally(self) {
        if self.on {
            open = false
        }
    }
}

class Writer {
    pub var on: bool

    fn Writer(self) {
        self.on = true
    }

    @move fn Writer(self, other: Self) {
        self.on  = other.on
        other.on = false
    }

    fn op finally(self) {
        if self.on && !open {
            lost += 1
        }
    }
}

const data: [i32; 2] = [7, 8]

fn count(f: File, w: Writer) -> i32 {
    return if (f.on && w.on) => 1 else => 0
}

fn view(f: File, w: Writer) -> [const i32;] {
    return data
}

fn name(f: File, w: Writer) -> string {
    return if (f.on && w.on) => "both" else => "one"
}

@no_inline fn more() -> i32 {
    return 1
}

fn first(s: [const i32;], k: i32) -> i32 {
    return s[0] + k
}

/// No part of it can point into an argument.
struct Pair {
    var a: i32
    var b: i32
}

fn pair(f: File, w: Writer) -> Pair {
    return Pair { a: 3, b: 4 }
}

@no_inline fn still_open() -> i32 {
    return if (open) => 10 else => 0
}

fn end(const tag: string, v: i32) {
    println(f"{tag}: {v}, lost {lost}")
    lost = 0
}

fn main() -> i32 {
    end("function", count(File(), Writer()) + more())
    var c: fn(File, Writer) -> i32 = count
    end("fn value", c(File(), Writer()) + more())
    match c(File(), Writer()) {
        case 1 {
            end("match", 1)
        } default {
            end("match", 0)
        }
    }

    var k = fn (f: File, w: Writer) -> i32 {
        return if (f.on && w.on) => 2 else => 0
    }

    end("closure", k(File(), Writer()) + more())
    var p: fn(File, Writer) -> Pair = pair
    end("record", p(File(), Writer()).a + still_open())
    var v: fn(File, Writer) -> [const i32;] = view
    end("view", first(v(File(), Writer()), more()))
    var s: fn(File, Writer) -> string = name
    println(f"{s(File(), Writer())} {more()}")
    end("text", 0)
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -w -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK:      function: 2, lost 0
// CHECK-NEXT: fn value: 2, lost 0
// CHECK-NEXT: match: 1, lost 0
// CHECK-NEXT: closure: 3, lost 0
// CHECK-NEXT: record: 3, lost 0
// CHECK-NEXT: view: 8, lost 0
// CHECK-NEXT: both 1
// CHECK-NEXT: text: 0, lost 0
