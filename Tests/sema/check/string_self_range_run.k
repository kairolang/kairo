// What a string may be assigned: a copy of a range of itself, text built from
// one, and, for a string that is a literal or a view on every path, any view
// of itself. Strings allocated and dropped after each assignment reuse a
// block it freed, so a stale view would print their text.

import std::io

fn churn() {
    var kept: [string]
    for var i: usize = 0; i < 64; ++i {
        kept.push(
            "ZZZZZZZZZZZZZZZZZZZZZZZZZZZZZZZZZZZZZZZZZZZZZZZZ".copy() + "Z",
        )
    }
}

fn show(const s: string) {
    churn()
    std::io::println(s)
}

fn copied(const x: string) {
    var s = x.copy() + ", with an end long enough for the heap"
    s = s[7..].copy()
    show(s)
    s = s.trim_start().copy()
    show(s)
    s = s[6..] + "!"
    show(s)
    s = f"<{s[1..4]}>"
    show(s)
}

fn scanned(const text: string) {
    var rest  = text.view()
    var words = 0
    while rest.size() > 0 {
        rest = rest.trim_start()
        while rest.size() > 0 && rest[0] != ' ' {
            rest = rest[1..]
        }

        words += 1
    }

    std::io::println(f"{words} words")
}

fn literal(c: bool) {
    var s: string = "literal text"
    if c {
        s = s[8..]
    } else {
        s = "  other  "
        s = s.trim()
    }

    s = s[1..]
    show(s)
}

fn emptied(const x: string, n: usize) {
    var s: string = "start"
    for var i: usize = 0; i < n; ++i {
        s = s[1..]
        std::io::println(s)
        s += x
        s = "again"
    }
}

fn both(c: bool, const x: string) {
    var s = x.copy()
    if c {
        s = "either"
    } else {
        s = x[..3]
    }

    s = s[1..]
    show(s)
}

fn left(c: bool, const x: string) {
    var s: string = "literal"
    if c {
        s += x
        show(s)
        return
    }

    s = s[3..]
    show(s)
}

fn other(const x: string, const y: string) {
    var a = x.copy()
    var b = y.copy() + y
    a = b[1..5].copy()
    show(a)
}

fn main() -> i32 {
    copied("hello, big round world")
    scanned("the quick  brown fox")
    literal(true)
    literal(false)
    emptied(" and more", 2)
    both(true, "abcdef")
    both(false, "abcdef")
    left(true, " grown to a length that is on the heap")
    left(false, "")
    other("one", "another")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: exec
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --strict-whitespace --match-full-lines
// CHECK:big round world, with an end long enough for the heap
// CHECK-NEXT:big round world, with an end long enough for the heap
// CHECK-NEXT:und world, with an end long enough for the heap!
// CHECK-NEXT:<nd >
// CHECK-NEXT:4 words
// CHECK-NEXT:ext
// CHECK-NEXT:ther
// CHECK-NEXT:tart
// CHECK-NEXT:gain
// CHECK-NEXT:ither
// CHECK-NEXT:bc
// CHECK-NEXT:literal grown to a length that is on the heap
// CHECK-NEXT:eral
// CHECK-NEXT:noth
