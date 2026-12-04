// A call's result that does not outlive what the call was handed is
// accepted: a result over a local or a `var`'s slice, one copied into an
// owning vector, one used within its statement, one a `for` keeps alive for
// the loop, and a function whose result holds none of its arguments. The
// program runs and sums every loop.

class L {
    pub var n: i32 = 3
    fn gen(const self) -> yield i32 {
        for i in 0..self.n { yield i }
    }

    fn items(const self) -> Yield<i32> {
        return self.gen()
    }
}

fn by_inout(@inout l: L) -> yield i32 { yield l.n }
fn wrap(@inout l: L) -> Yield<i32> { return by_inout(&l) }

fn id(s: [i32;]) -> [i32;] { return s }

fn walk(s: [i32;]) -> yield i32 {
    for x in s { yield x }
}

// Returns a count, not its argument.
fn total(s: [i32;]) -> i32 {
    var t = 0
    for x in s { t += x }
    return t
}

fn main() -> i32 {
    var s = 0
    var l = L()
    var a = l.items()
    for x in a { s += x }

    var b = wrap(&l)
    for x in b { s += x }

    var lit: [i32;] = [1, 2, 3]
    var t = id(lit)
    s += total(t)

    var c: [i32] = id([4, 5]).to_vec()
    s += total(c)

    s += id([6]).size() as i32
    s += total(id([7]))
    s += total([8])

    for x in walk([9, 10]) { s += x }

    var v: [i32] = [1, 2, 3]
    for w in v.windows(2) { s += w.size() as i32 }

    return s
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --allow-empty --implicit-check-not="error [" --implicit-check-not="warning ["
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe; test $? -eq 60
