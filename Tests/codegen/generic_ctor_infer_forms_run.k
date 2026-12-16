// A construction infers from every form of argument a generic function call
// deduces from, wherever it is written.
class <T> Box {
    pub var v: T
    pub fn Box(self, v: T) {
        self.v = std::move(v)
    }
}

class <...T> Pack {
    pub var n: i32
    pub fn Pack(self, n: i32, ...rest: T) {
        self.n = n
    }
}

class <T, eval N: usize> Arr {
    pub var last: T
    pub fn Arr(self, const a: [T; N]) {
        self.last = a[N - 1]
    }

    pub fn len(const self) -> i32 {
        return N as i32
    }
}

class <T> Ptr {
    pub var v: T
    pub fn Ptr(self, p: *T) {
        self.v = *p
    }
}

class <T> View {
    pub var v: T
    pub fn View(self, s: [T;]) {
        self.v = s[1]
    }
}

class <K, V> Pair {
    pub var k: K
    pub var v: V
    pub fn Pair(self, k: K, v: V, n: i32 = 0) {
        self.k = k
        self.v = v
    }
}

class <T> S {
    pub fn S(self, v: T) { }
    pub fn which(const self) -> i32 {
        return 1
    }
}

class <> S<i32> {
    pub fn S(self, v: i32) { }
    pub fn which(const self) -> i32 {
        return 2
    }
}

class Once {
    pub var n: i32
    pub fn Once(self, n: i32) {
        self.n = n
    }

    @move fn Once(self, o: Self) {
        self.n = o.n
    }
}

class Holder {
    pub var b: Box<i32> = Box(5)
    pub fn Holder(self) { }
}

var global = Box(4)

fn by_default(b: Box<i32> = Box(7)) -> i32 {
    return b.v
}

fn <U> keep(u: U) -> Box<Box<U>> {
    return Box(Box(std::move(u)))
}

fn main() -> i32 {
    var i                      = 6
    var xs:    [i32; 3]        = [1, 2, 3]
    var a:     Pack<f64, bool> = Pack(1, 2.5, true)
    var b:     Arr<i32, 3>     = Arr(xs)
    var c:     Ptr<i32>        = Ptr(&i)
    var d:     View<i32>       = View(xs)
    var e:     Pair<bool, i32> = Pair(v: 3, k: true)
    var f                      = Box(fn (x: i32) -> i32 { return x + 1 })
    var g                      = keep(Once(9))
    var lambda                 = fn () -> i32 { return Box(8).v }
    var r:     i32             = a.n + b.last + b.len() + c.v + d.v + e.v // 1 + 3 + 3 + 6 + 2 + 3
    r += f.v(1) + g.v.v.n + lambda() + global.v + Holder().b.v + by_default() // 2 + 9 + 8 + 4 + 5 + 7
    return r + S(4).which() * 10 + S(true).which() // 20 + 1
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe; test $? -eq 74
