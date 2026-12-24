// An element read beside a call that grows its container, where the element is
// read out before the call runs or is handed over by value: an argument, the
// fields of a struct and the elements of a list, a tuple, a return value, a
// condition, a loop's header, the holes of an f-string and the value a map
// stores. The elements are a number, a text and a class with no copy; the
// index a constant, a local and a call. Every block the containers leave is
// filled with other values first.

import std::io::println

class Owner {
    pub var n: i32
    fn Owner(self, n: i32) {
        self.n = n
    }

    @move fn Owner(self, other: Self) {
        self.n  = other.n
        other.n = 0
    }

    fn op finally(self) { }

    fn plus(const self, v: i32) -> i32 {
        return self.n + v
    }
}

struct Pair {
    pub var a: i32
    pub var b: i32
}

struct Named {
    pub var name: string
    pub var n:    i32
}

const LONG: string = "a text long enough to live in a block of its own"

var nums:   [i32]
var texts:  [string]
var owners: [Owner]
var counts: {i32: i32}
var names:  {string: i32}

var junk: [[i32]]

fn fill() {
    for var k: i32 = 1; k < 80; ++k {
        for var i: i32 = 0; i < 40; ++i {
            var j: [i32]
            for var n: i32 = 0; n < k; ++n {
                j.push(-77)
            }

            junk.push(j)
        }
    }
}

fn reset() {
    nums   = [1, 2]
    texts  = [LONG.copy()]
    owners = [Owner(1)]
    counts = {1: 1}
    names  = {"one": 1}
    junk   = []
}

fn grow(v: i32) -> i32 {
    for var i: i32 = 0; i < 500; ++i {
        nums.push(0)
        texts.push("other")
        owners.push(Owner(0))
        counts[i + 10] = 0
        names[f"k{i}"] = 0
    }

    fill()
    return v
}

fn at(n: usize) -> usize {
    return n
}

fn sum(a: i32, b: i32) -> i32 {
    return a * 10 + b
}

fn joined(s: string, n: i32) -> string {
    return f"{s} {n}"
}

fn show(const what: string, got: i32) {
    println(f"{what} {got}")
    reset()
}

fn say(const what: string, const got: string) {
    println(f"{what} {got}")
    reset()
}

fn returned() -> i32 {
    return nums[at(0)] + grow(5)
}

fn main() -> i32 {
    reset()
    var i: usize = 0
    show("argument", sum(nums[0], grow(5)))
    show("argument-local", sum(nums[i], grow(5)))
    show("argument-call", sum(nums[at(0)], grow(5)))
    say("argument-text", joined(texts[0].copy(), grow(5)))
    show("argument-map", sum(counts[1], grow(5)))
    var p = Pair { a: nums[0], b: grow(5) }
    show("struct", sum(p.a, p.b))
    var q = Named { name: texts[at(0)].copy(), n: grow(5) }
    say("struct-text", joined(q.name, q.n))
    var l = [nums[i], grow(5), nums[1]]
    show("list", l[0] * 100 + l[1] * 10 + l[2])
    var t = (nums[at(0)], grow(5))
    show("tuple", sum(t.0, t.1))
    show("return", returned())
    if nums[0] < grow(5) && nums[at(1)] == 2 {
        show("condition", 1)
    }

    var turns: i32 = 0
    for var k: i32 = nums[0]; k < nums[1] + grow(3); ++k {
        turns += 1
    }

    show("for", turns)
    say("hole", f"{nums[0]} {texts[at(0)]} {owners[0].n} {grow(5)}")
    show("receiver-last", owners[at(0)].plus(nums[0]))
    counts[1] = grow(5)
    show("map", counts[1])
    counts[2] = nums[0] + grow(5)
    show("map-new", counts[2])
    names["one"] = grow(5)
    show("map-text", names["one"])
    owners[0].n = nums[at(1)]
    show("no-growth", owners[0].n)
    return 0
}

// --- lit wiring --------------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe %t.o2.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d/o0
// RUN: %t.exe | %FileCheck %s --check-prefix=OUT --match-full-lines
// RUN: %kairo %s -O2 -o %t.o2.exe --cache-dir %t.d/o2
// RUN: %t.o2.exe | %FileCheck %s --check-prefix=OUT --match-full-lines
//
// OUT: argument 15
// OUT-NEXT: argument-local 15
// OUT-NEXT: argument-call 15
// OUT-NEXT: argument-text a text long enough to live in a block of its own 5
// OUT-NEXT: argument-map 15
// OUT-NEXT: struct 15
// OUT-NEXT: struct-text a text long enough to live in a block of its own 5
// OUT-NEXT: list 152
// OUT-NEXT: tuple 15
// OUT-NEXT: return 6
// OUT-NEXT: condition 1
// OUT-NEXT: for 4
// OUT-NEXT: hole 1 a text long enough to live in a block of its own 1 5
// OUT-NEXT: receiver-last 2
// OUT-NEXT: map 5
// OUT-NEXT: map-new 6
// OUT-NEXT: map-text 5
// OUT-NEXT: no-growth 2
