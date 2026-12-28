// A nullable in a container assigned a value whose evaluation grows the
// container: the value reaches the element where it is after the growth. The
// payload is a COPY one, a move-only one and one that owns a block; the index
// a constant, a local and a call. Every block the containers leave is filled
// with other values first.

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
}

struct Row {
    pub var pad:   i32    = 1
    pub var num:   i32?   = null
    pub var owner: Owner? = null
}

var nums:   [i32?]
var owners: [Owner?]
var texts:  [string?]
var rows:   [Row]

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
    nums   = [null]
    owners = [null]
    texts  = [null]
    rows   = [Row { }]
    junk   = []
}

fn grow(v: i32) -> i32 {
    for var i: i32 = 0; i < 500; ++i {
        nums.push(null)
        owners.push(null)
        texts.push(null)
        rows.push(Row { })
    }

    fill()
    return v
}

fn owner(v: i32) -> Owner {
    return Owner(grow(v))
}

fn some(v: i32) -> i32? {
    return grow(v)
}

fn at(n: usize) -> usize {
    return n
}

fn show(const what: string, got: i32) {
    println(f"{what} {got}")
    reset()
}

fn held(const o: Owner?) -> i32 {
    if o == null {
        return -1
    }

    return o.n
}

fn said(const s: string?) {
    if s == null {
        println("no text")
    } else {
        println(s)
    }

    reset()
}

fn main() -> i32 {
    reset()
    var i: usize = 0
    nums[0] = grow(5)
    show("number", nums[0] ?? -1)
    nums[i] = grow(5)
    show("number-local", nums[0] ?? -1)
    nums[at(0)] = grow(5)
    show("number-call", nums[0] ?? -1)
    nums[0] = some(5)
    show("number-nullable", nums[0] ?? -1)
    rows[at(0)].num = grow(5)
    show("number-field", rows[0].num ?? -1)
    owners[0] = owner(5)
    show("owner", held(owners[0]))
    owners[at(0)] = owner(5)
    show("owner-call", held(owners[0]))
    rows[i].owner = owner(5)
    show("owner-field", held(rows[0].owner))
    texts[0] = f"text {grow(5)}"
    said(texts[0])
    texts[at(0)] = f"text {grow(6)}"
    said(texts[0])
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
// OUT: number 5
// OUT-NEXT: number-local 5
// OUT-NEXT: number-call 5
// OUT-NEXT: number-nullable 5
// OUT-NEXT: number-field 5
// OUT-NEXT: owner 5
// OUT-NEXT: owner-call 5
// OUT-NEXT: owner-field 5
// OUT-NEXT: text 5
// OUT-NEXT: text 6
