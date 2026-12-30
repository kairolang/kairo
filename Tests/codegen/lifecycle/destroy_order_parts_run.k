// The order the parts of one value are destroyed in. The elements of an
// array, a vector and a tuple go last to first. An object runs its
// destructor's body, then destroys its fields, the last declared first, then
// its bases, the last one first. The derived assignment assigns the bases,
// then the fields as declared, each old part destroyed before the copy that
// replaces it is made.
// `trace` records each destructor and copy in the order they run.

import std::io::println

var trace: string = ""

fn say(const s: string) {
    trace.push_string(s)
}

class D {
    var n: i32
    fn D(self, n: i32) {
        self.n = n
    }

    @move fn D(self, other: Self) = default
    fn op finally(self) {
        say(f"~{self.n} ")
    }
}

class First { var a: D = D(1) }
class Second { var b: D = D(2) }

class Whole derives First, Second {
    var c: D = D(3)
    var d: D = D(4)
    fn Whole(self) = default
    fn op finally(self) {
        say("Whole ")
    }
}

class E {
    var n: i32
    fn E(self, n: i32) {
        self.n = n
    }

    @copy fn E(self, const other: Self) {
        self.n = other.n
        say(f"copy{self.n} ")
    }

    fn op finally(self) {
        say(f"~E{self.n} ")
    }
}

class Root {
    var r: E
    fn Root(self, n: i32) {
        self.r = E(n)
    }
}

class Two derives Root {
    var x: E
    var y: E
    fn Two(self, n: i32) {
        Root::Root(self, n)
        self.x = E(n + 1)
        self.y = E(n + 2)
    }
}

fn ck(const want: string, code: i32) -> i32 {
    var got = trace.copy()
    trace.clear()
    if got != want {
        println(f"case {code}: got '{got}', want '{want}'")
        return 1
    }

    return 0
}

fn elements() -> i32 {
    var r = 0
    {
        var xs: [D; 3] = [D(1), D(2), D(3)]
    }

    r += ck("~3 ~2 ~1 ", 1)
    {
        var v: [D] = [D(1), D(2), D(3)]
        trace.clear()
    }

    r += ck("~3 ~2 ~1 ", 2)
    {
        var t = (D(1), D(2), D(3))
    }

    r += ck("~3 ~2 ~1 ", 3)
    return r
}

fn main() -> i32 {
    var r = elements()
    {
        var w = Whole()
    }

    r += ck("Whole ~4 ~3 ~2 ~1 ", 10)
    {
        var a = Two(1)
        var b = Two(11)
        trace.clear()
        a = b
        r += ck("~E1 copy11 ~E2 copy12 ~E3 copy13 ", 20)
    }

    r += ck("~E13 ~E12 ~E11 ~E13 ~E12 ~E11 ", 21)
    return r
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -w -O0 -o %t.exe --cache-dir %t.d
// RUN: %t.exe
// RUN: rm -f %t.exe
// RUN: %kairo %s -w -O2 -o %t.exe --cache-dir %t.d
// RUN: %t.exe
