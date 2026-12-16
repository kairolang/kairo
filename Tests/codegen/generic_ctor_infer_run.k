// A construction of a generic class named with no list infers the class's
// arguments from the constructor call, by the rule a generic function call
// has: Box(4) is Box<i32>(4), and Box(u) in a generic body is Box<U>(u).

class <T> Box {
    pub var v: T

    fn Box(self, v: T) {
        self.v = v
    }

    fn again(self) -> Box<T> {
        return Box(self.v)
    }
}

class <K, V> Pair {
    pub var k: K
    pub var v: V

    fn Pair(self, k: K, v: V) {
        self.k = k
        self.v = v
    }
}

class <T, U = i64> Wide {
    pub var t: T

    fn Wide(self, t: T) {
        self.t = t
    }

    fn width(self) -> usize {
        return sizeof U
    }
}

fn <U> wrap(u: U) -> Box<U> {
    return Box(u)
}

fn main() -> i32 {
    var a: Box<i32>        = Box(4)
    var b                  = Box(2.5)
    var f: f64             = b.v
    var p: Pair<i32, bool> = Pair(1, true)
    var w                  = Wide(3)
    var x                  = wrap(5)
    var y                  = Box<i64>(6)
    var z                  = a.again()
    var r                  = a.v + x.v + z.v + (w.width() as i32) + (y.v as i32)
    if p.v && f > 2.0 {
        r = r + p.k
    }

    return r
}

// 4 + 5 + 4 + 8 + 6 + 1 = 28

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 28
