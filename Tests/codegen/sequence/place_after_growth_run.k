// A place in an element of a container, where a later operand grows the
// container: the store, the call or the read reaches the element where it is
// after the growth, not the storage it was in. Shapes: a plain and a compound
// assignment, a receiver, an `inout` and a `const` argument, an operator's
// operand; the element, its field, an array and a tuple in it, a nullable, a
// nested container, a map's entry; the index a constant, a local and a call.
// Every block the containers leave is filled with other values first.

import std::io::println

class Box {
    pub var n: i32
    fn Box(self, n: i32) {
        self.n = n
    }

    fn set(self, v: i32) {
        self.n = v
    }

    fn put(self, a: i32, const s: string, b: i32) {
        self.n = a * 100 + b * 10 + (s.size() as i32)
    }

    fn plus(const self, v: i32) -> i32 {
        return self.n + v
    }

    fn op + (const self, v: i32) -> Self {
        return Self(self.n + v)
    }
}

struct Inner {
    pub var b: Box = Box(1)
}

struct Row {
    pub var cells: [i32; 2] = [1, 1]
    pub var inner: Inner    = Inner { }
    pub var name:  string   = "row"
    pub var maybe: i32?     = null
}

struct Grid {
    pub var rows: [Row]
}

class Holder {
    pub var items: [i32]
    fn Holder(self) {
        self.items = [1]
    }

    fn store(self, v: i32) {
        self.items[0] = self.grow(v)
    }

    fn grow(self, v: i32) -> i32 {
        for var i: i32 = 0; i < 500; ++i {
            self.items.push(0)
        }

        fill()
        return v
    }
}

var nums:   [i32]
var reals:  [f64]
var boxes:  [Box]
var texts:  [string]
var tups:   [(i32, i32)]
var maybe:  [i32?]
var nested: [[i32]]
var grid:   Grid         = Grid { }
var counts: {i32: i32}
var lists:  {i32: [i32]}
var junk:   [[i32]]

const LONG: string = "a text long enough to live in a block of its own, 57 byte"

fn reset() {
    nums      = [1, 1]
    reals     = [1.0]
    boxes     = [Box(1)]
    texts     = [LONG.copy()]
    tups      = [(1, 1)]
    maybe     = [null]
    nested    = [[1, 1]]
    grid.rows = [Row { }]
    counts    = {1: 1}
    lists     = {1: [1]}
    junk      = []
}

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

fn grow(v: i32) -> i32 {
    for var i: i32 = 0; i < 500; ++i {
        nums.push(0)
        reals.push(0.0)
        boxes.push(Box(0))
        texts.push("other")
        tups.push((0, 0))
        maybe.push(null)
        nested[0].push(0)
        nested.push([0])
        grid.rows.push(Row { })
        counts[i + 10] = 0
        lists[i + 10]  = [0]
    }

    fill()
    return v
}

fn at(n: usize) -> usize {
    return n
}

fn text(v: i32) -> string {
    grow(v)
    return LONG.copy()
}

fn bump(@inout a: i32, n: i32) {
    a += n
}

fn width(const s: string, n: i32) -> i32 {
    return (s.size() as i32) + n
}

fn say(const what: string, got: i32) {
    println(f"{what} {got}")
    reset()
}

fn assigned() {
    var i: usize = 0
    nums[0] = grow(5)
    say("element", nums[0])
    nums[i] = grow(5)
    say("element-local", nums[0])
    nums[at(0)] = grow(5)
    say("element-call", nums[0])
    boxes[0] = Box(grow(5))
    say("class-element", boxes[0].n)
    texts[at(0)] = f"{grow(5)}"
    println(texts[0])
    reset()
    boxes[0].n = grow(5)
    say("field", boxes[0].n)
    grid.rows[i].inner.b.n = grow(5)
    say("deep-field", grid.rows[0].inner.b.n)
    grid.rows[0].cells[1] = grow(5)
    say("array-in-element", grid.rows[0].cells[1])
    grid.rows[at(0)].cells[at(1)] = grow(5)
    say("array-in-element-call", grid.rows[0].cells[1])
    tups[0].1 = grow(5)
    say("tuple-in-element", tups[0].1)
    maybe[0] = grow(5)
    say("nullable-element", maybe[0] ?? -1)
    grid.rows[0].maybe = grow(5)
    say("nullable-field", grid.rows[0].maybe ?? -1)
    nested[0][1] = grow(5)
    say("nested", nested[0][1])
    nested[at(0)][at(1)] = grow(5)
    say("nested-call", nested[0][1])
    counts[1] = grow(5)
    say("map-entry", counts[1])
    lists[1][0] = grow(5)
    say("list-in-map", lists[1][0])
    var h = Holder()
    h.store(5)
    say("own-field", h.items[0])
}

fn whole() -> *Grid {
    return &grid
}

fn <T> first(xs: *[T], make: fn(i32) -> T) {
    (*xs)[0] = make(5)
}

fn through() {
    var *all = &nums
    (*all)[at(0)] = grow(5)
    say("pointer", nums[0])
    whole()->rows[0].cells[1] = grow(5)
    say("pointer-call", grid.rows[0].cells[1])
    first(&nums, grow)
    say("generic", nums[0])
    first<i32>(&nums, grow)
    say("generic-written", nums[0])
}

fn index_grows() {
    nested[0][at(grow(1) as usize)] = 5
    say("index-grows", nested[0][1])
    grid.rows[0].cells[grow(1)] = 5
    say("array-index-grows", grid.rows[0].cells[1])
    nested[0][at(grow(1) as usize)] = grow(5)
    say("both-grow", nested[0][1])
}

fn compounds() {
    var i: usize = 0
    nums[0] += grow(5)
    say("add", nums[0])
    nums[at(0)] |= grow(6)
    say("or", nums[0])
    nums[i] <<= grow(3)
    say("shift", nums[0])
    reals[0] += grow(5)
    say("float", reals[0] as i32)
    boxes[0].n -= grow(5)
    say("field-subtract", boxes[0].n)
    boxes[0] += grow(5)
    say("class-add", boxes[0].n)
    counts[1] += grow(5)
    say("map-add", counts[1])
    nested[0][1] *= grow(5)
    say("nested-multiply", nested[0][1])
    texts[0] += f"{grow(5)}"
    println(texts[0])
    reset()
}

fn calls() {
    var i: usize = 0
    boxes[0].set(grow(5))
    say("receiver", boxes[0].n)
    boxes[i].put(grow(1), "abc", grow(2))
    say("receiver-three", boxes[0].n)
    grid.rows[at(0)].inner.b.set(grow(5))
    say("receiver-field", grid.rows[0].inner.b.n)
    say("const-receiver", boxes[0].plus(grow(5)))
    nested[0].push(grow(5))
    say("push-in-element", nested[0][nested[0].size() - 1])
    bump(&nums[0], grow(5))
    say("inout", nums[0])
    bump(n: grow(5), a: &nums[0])
    say("inout-named", nums[0])
    bump(a: &nums[at(0)], n: grow(5))
    say("inout-named-first", nums[0])
    say("const-argument", width(texts[0], grow(5)))
    say("const-field-argument", width(grid.rows[0].name, grow(5)))
    println(f"operand {texts[0] == text(0)}")
    reset()
    println(f"operand-right {text(0) == texts[0]}")
    reset()
    say("value-operand", nums[0] + grow(5))
    println(f"hole {texts[0]} {grow(5)}")
    reset()
    if boxes[0].plus(grow(5)) == 6 {
        println("condition")
    }

    reset()
}

fn local_container() {
    var loc: [i32] = [1]
    var more = fn (v: i32) |*loc| -> i32 {
        for var i: i32 = 0; i < 500; ++i {
            loc->push(0)
        }

        fill()
        return v
    }

    loc[0] = more(5)
    println(f"captured {loc[0]}")
}

fn main() -> i32 {
    reset()
    assigned()
    through()
    index_grows()
    compounds()
    calls()
    local_container()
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
// OUT: element 5
// OUT-NEXT: element-local 5
// OUT-NEXT: element-call 5
// OUT-NEXT: class-element 5
// OUT-NEXT: 5
// OUT-NEXT: field 5
// OUT-NEXT: deep-field 5
// OUT-NEXT: array-in-element 5
// OUT-NEXT: array-in-element-call 5
// OUT-NEXT: tuple-in-element 5
// OUT-NEXT: nullable-element 5
// OUT-NEXT: nullable-field 5
// OUT-NEXT: nested 5
// OUT-NEXT: nested-call 5
// OUT-NEXT: map-entry 5
// OUT-NEXT: list-in-map 5
// OUT-NEXT: own-field 5
// OUT-NEXT: pointer 5
// OUT-NEXT: pointer-call 5
// OUT-NEXT: generic 5
// OUT-NEXT: generic-written 5
// OUT-NEXT: index-grows 5
// OUT-NEXT: array-index-grows 5
// OUT-NEXT: both-grow 5
// OUT-NEXT: add 6
// OUT-NEXT: or 7
// OUT-NEXT: shift 8
// OUT-NEXT: float 6
// OUT-NEXT: field-subtract -4
// OUT-NEXT: class-add 6
// OUT-NEXT: map-add 6
// OUT-NEXT: nested-multiply 5
// OUT-NEXT: a text long enough to live in a block of its own, 57 byte5
// OUT-NEXT: receiver 5
// OUT-NEXT: receiver-three 123
// OUT-NEXT: receiver-field 5
// OUT-NEXT: const-receiver 6
// OUT-NEXT: push-in-element 5
// OUT-NEXT: inout 6
// OUT-NEXT: inout-named 6
// OUT-NEXT: inout-named-first 6
// OUT-NEXT: const-argument 62
// OUT-NEXT: const-field-argument 8
// OUT-NEXT: operand true
// OUT-NEXT: operand-right true
// OUT-NEXT: value-operand 6
// OUT-NEXT: hole a text long enough to live in a block of its own, 57 byte 5
// OUT-NEXT: condition
// OUT-NEXT: captured 5
