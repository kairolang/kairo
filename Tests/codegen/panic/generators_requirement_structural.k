// A `panic` generator requirement met by a conformer that declares no
// `impl` itself, or whose `impl` is an `extend` block, run. A structural
// conformer keeps its own handle and the witness widens it to the
// requirement's; a conformer whose `impl` an `extend` block writes returns
// the requirement's handle. Either way an error leaves at the step of the
// handle the bound drives.
struct E1 { var code: i32 }
struct E2 { var why: i32 }

interface Src {
    fn items(self, n: i32) panic(E1, E2) -> yield i32
}

class Late {
    fn Late(self) { }
    pub fn items(self, n: i32) panic(E2) -> yield i32 {
        yield n * 2
        panic E2 { why: 20 }
    }
}

class Exact {
    fn Exact(self) { }
    pub fn items(self, n: i32) panic(E1, E2) -> yield i32 {
        yield n
        panic E1 { code: 10 }
    }
}

class Ext {
    fn Ext(self) { }
    fn items(self, n: i32) panic(E1) -> yield i32 {
        yield n * 5
        panic E1 { code: 50 }
    }
}

extend Ext impl Src { }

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

fn main() -> i32 {
    if total(Late(), 1) != 22 {
        return 1
    }

    if total(Exact(), 1) != 11 {
        return 2
    }

    if total(Ext(), 1) != 55 {
        return 3
    }

    // an extension's conformer, on the type itself
    var x      = Ext()
    var r: i32 = 0
    try {
        var g = x.items(2)
        r = unwrap!(g.next())
        var h = g.next()
    } catch e: E1 {
        r += e.code
    } catch e: E2 {
        r = -1
    }

    if r != 60 {
        return 4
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
