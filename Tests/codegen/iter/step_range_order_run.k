// A range over a Step type that also has an order ('<', its own or derived
// from 'op <=>', as char's and Day's) tests its bounds first: 'b..a' with b
// after a holds nothing, iterates no time and agrees with 'x in (b..a)',
// written or held as a value. A Step type with no order steps from the
// lower bound until it meets the upper one: Ring counts 3, 4, 0.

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

struct Ring {
    var n: i32
}

extend Ring {
    pub fn op l++ (self) -> Ring {
        self.n = (self.n + 1) % 5
        return self
    }

    pub fn op == (const self, const o: Ring) -> bool {
        return self.n == o.n
    }
}

fn day(n: i32) -> Day {
    return Day { n: n }
}

fn ring(n: i32) -> Ring {
    return Ring { n: n }
}

fn main() -> i32 {
    // char, reversed: written and as values
    var n = 0
    for c in 'z'..'a' {
        n += 1
    }

    for c in 'z'..='a' {
        n += 1
    }

    var rv = 'z'..='a'
    for c in rv {
        n += 1
    }

    if n != 0 || 'm' in ('z'..'a') || 'm' in rv {
        return 1
    }

    // char in order still runs, the one-element inclusive range once
    for c in 'a'..'d' {
        n += 1
    }

    for c in 'q'..='q' {
        n += 1
    }

    if n != 4 {
        return 2
    }

    // a user type ordered through its 'op <=>'
    n = 0
    for d in day(4)..day(1) {
        n += 1
    }

    for d: Day in day(4)..=day(1) {
        n += 1
    }

    var dv: Range<Day> = day(3)..=day(1)
    for d in dv {
        n += 1
    }

    if n != 0 || day(2) in (day(4)..day(1)) || day(2) in dv {
        return 3
    }

    var s = 0
    for d in day(1)..=day(3) {
        s += d.n
    }

    if s != 6 {
        return 4
    }

    // no order: steps until '==', round the ring
    s = 0
    n = 0
    for r in ring(3)..ring(1) {
        s += r.n
        n += 1
    }

    if n != 3 || s != 3 + 4 + 0 {
        return 5
    }

    n = 0
    for r in ring(3)..=ring(1) {
        n += 1
    }

    if n != 4 {
        return 6
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe %t.o2.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe
// RUN: %kairo %s -O2 -o %t.o2.exe
// RUN: %t.o2.exe
