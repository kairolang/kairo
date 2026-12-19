// A `panic` generator as an interface requirement, run. A conformer's
// generator returns the requirement's handle, so a call through the bound
// reaches the conformer's body and the error leaves at the step of that
// handle: from a conformer with the requirement's set, from one with a
// smaller set, and from one with no set. A call on the conformer makes the
// same handle.
struct E1 { var code: i32 }
struct E2 { var why: i32 }

interface Src {
    fn items(self, n: i32) panic(E1, E2) -> yield i32
}

class Full impl Src {
    fn Full(self) { }
    fn items(self, n: i32) panic(E1, E2) -> yield i32 {
        yield n
        panic E1 { code: 10 }
    }
}

class Small impl Src {
    fn Small(self) { }
    fn items(self, n: i32) panic(E2) -> yield i32 {
        yield n * 2
        panic E2 { why: 20 }
    }
}

class Quiet impl Src {
    fn Quiet(self) { }
    fn items(self, n: i32) -> yield i32 {
        yield n * 3
    }
}

fn <T impl Src> total(x: T, n: i32) -> i32 {
    var s: i32 = 0
    try {
        for v in x.items(n) {
            s += v
        }
    } catch e: E1 {
        s += e.code
    } catch e: E2 {
        s += e.why
    }

    return s
}

fn <T impl Src> held(x: T, n: i32) -> i32 {
    var r: i32 = 0
    try {
        var g = x.items(n)
        r = unwrap!(g.next())
        var h = g.next()
    } catch e: E1 {
        r += e.code
    } catch e: E2 {
        r += e.why
    }

    return r
}

fn main() -> i32 {
    var f = Full()
    var s = Small()
    var q = Quiet()
    if total<Full>(f, 1) != 11 {
        return 1
    }

    if total(s, 1) != 22 {
        return 2
    }

    if total(q, 1) != 3 {
        return 3
    }

    if held(f, 4) != 14 {
        return 4
    }

    if held(s, 4) != 28 {
        return 5
    }

    if held(q, 4) != 12 {
        return 6
    }

    // on the conformer itself
    var r: i32 = 0
    try {
        var g = s.items(3)
        r = unwrap!(g.next())
        var h = g.next()
    } catch e: E2 {
        r += e.why
    } catch e: E1 {
        r = -1
    }

    if r != 26 {
        return 7
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
// RUN: rm -f %t.exe
// RUN: %kairo %s -O2 -o %t.exe --cache-dir %t.d
// RUN: %t.exe
