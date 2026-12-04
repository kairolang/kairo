// A generator that does not outlive what it borrows is accepted: a `for`
// over the call keeps a temporary alive for the loop, a generator over a
// local used in the local's own block or a deeper one, a plain parameter
// (copied into the frame), `self`, a pointee, and a generator handed to a
// call that iterates it. The program runs and sums every loop.

class L {
    pub var n: i32 = 3
    fn gen(const self) -> yield i32 {
        for i in 0..self.n { yield i }
    }
}

class Bag {
    pub var l: L = L()

    // Borrows `self`, which is the caller's.
    fn items(const self) -> Yield<i32> {
        return self.l.gen()
    }
}

fn make() -> L { return L() }

// A plain parameter is copied into the frame.
fn owned(l: L) -> yield i32 {
    for x in l.gen() { yield x }
}

fn consume(g: Yield<i32>) -> i32 {
    var s = 0
    for x in g { s += x }
    return s
}

// The pointee is the caller's.
fn through(p: *L) -> Yield<i32> {
    return p->gen()
}

fn main() -> i32 {
    var s = 0
    for x in make().gen() { s += x }

    var l = L()
    for x in l.gen() { s += x }

    var g = l.gen()
    for x in g { s += x }

    var later = owned(make())
    for x in later { s += x }

    s += consume(make().gen())

    var b = Bag()
    for x in b.items() { s += x }
    for x in through(&l) { s += x }

    {
        var m = L()
        var inner = m.gen()
        for x in inner { s += x }
        inner = m.gen()
        for x in inner { s += x }
    }

    return s
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --allow-empty --implicit-check-not="error [" --implicit-check-not="warning ["
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe; test $? -eq 27
