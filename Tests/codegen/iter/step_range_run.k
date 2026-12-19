// A range over a type that is not an integer steps through its Step: a user
// type with a public 'op l++' and 'op ==', and char (over the surrogates).
// '..' stops before the end, '..=' takes it, 'a..a' runs no time and 'a..=a'
// once, with the binder's type written and inferred, the range as a value
// with its type written and inferred, and 'x in (a..b)' on a type that is
// also Ord. Integer ranges keep their counting loop.

struct Day {
    var n: i32
}

extend Day {
    pub fn op l++ (self) -> Day {
        self.n += 1
        return self
    }

    pub fn op == (const self, const o: Day) -> bool {
        return self.n == o.n
    }

    pub fn op <=> (const self, const o: Day) -> Ordering {
        return self.n <=> o.n
    }
}

fn day(n: i32) -> Day {
    return Day { n: n }
}

fn sum_value(r: Range<Day>) -> i32 {
    var s = 0
    for d in r {
        s += d.n
    }

    return s
}

fn main() -> i32 {
    // exclusive, binder inferred: 1 + 2 + 3
    var s = 0
    for d in day(1)..day(4) {
        s += d.n
    }

    if s != 6 {
        return 1
    }

    // inclusive, binder written: 1 + 2 + 3 + 4
    s = 0
    for d: Day in day(1)..=day(4) {
        s += d.n
    }

    if s != 10 {
        return 2
    }

    // empty and one-element ranges
    var k = 0
    for _ in day(5)..day(5) {
        ++k
    }

    for _ in day(5)..=day(5) {
        ++k
    }

    if k != 1 {
        return 3
    }

    // the range as a value: its type inferred, then written, then passed
    var r = day(2)..day(5)
    s = 0
    for d in r {
        s += d.n
    }

    if s != 9 {
        return 4
    }

    var ri: Range<Day> = day(2)..=day(5)
    if sum_value(ri) != 14 || sum_value(day(3)..day(3)) != 0 || !ri.inclusive {
        return 5
    }

    // break and continue keep the loop's own test
    s = 0
    for d in day(0)..day(100) {
        if d.n == 2 {
            continue
        }

        if d.n == 5 {
            break
        }

        s += d.n
    }

    if s != 0 + 1 + 3 + 4 {
        return 6
    }

    // containment only compares (Ord), never steps
    if !(day(3) in (day(1)..day(4)))
        || day(4) in (day(1)..day(4))
        || !(day(4) in (day(1)..=day(4))) {
        return 7
    }

    // char: '++' is its Step extension's, and a char range steps through it
    var c = 'a'
    ++c
    if c != 'b' {
        return 8
    }

    var n = 0
    for ch in 'a'..'e' {
        n += 1
    }

    if n != 4 {
        return 9
    }

    var letters = 'a'..='z'
    n = 0
    var last = ' '
    for ch: char in letters {
        n += 1
        last = ch
    }

    if n != 26 || last != 'z' || !('q' in letters) {
        return 10
    }

    // over the surrogates: U+D7FE, U+D7FF, U+E000
    n = 0
    var top = 0 as u32
    for ch in (0xD7FE as char)..=(0xE000 as char) {
        n += 1
        top = ch as u32
    }

    if n != 3 || top != 0xE000 {
        return 11
    }

    // integer ranges are unchanged
    var t = 0
    for i in 0..4 {
        t += i
    }

    for i in 3..=0 {
        t += 100
    }

    var ir = 1..=3
    for i in ir {
        t += i
    }

    if t != 12 {
        return 12
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe %t.o2.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe
// RUN: %kairo %s -O2 -o %t.o2.exe
// RUN: %t.o2.exe
