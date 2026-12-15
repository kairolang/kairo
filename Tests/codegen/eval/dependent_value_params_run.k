// A generic value parameter whose type names another parameter: the parameter
// itself (`<T, eval V: T>`), a generic class or struct over it
// (`<T, eval P: Pair<T>>`, `<eval N: usize, eval B: Table<N>>`), and a generic
// whose own argument is such an instance. Each argument is read at the type
// the arguments before it give.

pub enum Color { Red, Green, Blue }

pub struct Point {
    pub var x: i32
    pub var y: i32
    eval fn Point(self, x: i32, y: i32) {
        self.x = x
        self.y = y
    }
}

pub class <T> Pair {
    pub var first:  T
    pub var second: T
    eval fn Pair(self, a: T, b: T) {
        self.first = a
        self.second = b
    }
}

pub class <eval N: usize> Table {
    pub var data: [i32; N]
    eval fn Table(self, base: i32) {
        for var i: usize = 0; i < N; ++i {
            self.data[i] = base + i as i32
        }
    }
}

pub class <T> Nested {
    pub var pair: Pair<T>
    pub var tag:  Color
    eval fn Nested(self, pair: Pair<T>, tag: Color) {
        self.pair = pair
        self.tag = tag
    }
}

class <T, eval V: T> Const {
    fn Const(self) { }
    fn get(const self) -> T { return V }
    fn same(const self) -> Const<T, V> { return Const<T, V>() }
}

class <T, eval P: Pair<T>> Holder {
    fn Holder(self) { }
    fn low(const self) -> T { return P.first }
    fn high(const self) -> T { return P.second }
}

class <eval N: usize, eval B: Table<N>> Reader {
    fn Reader(self) { }
    fn at(const self, i: usize) -> i32 { return B.data[i] + N as i32 }
}

class <T, eval D: Nested<T>> Deep {
    fn Deep(self) { }
    fn high(const self) -> T { return D.pair.second }
    fn tag(const self) -> i32 { return D.tag as i32 }
}

class <T> Wrap {
    var v: T
    fn Wrap(self, v: T) { self.v = v }
}

fn <T, eval P: Pair<T>> flip(h: Holder<T, P>) -> Holder<T, Pair<T>(P.second, P.first)> {
    return Holder<T, Pair<T>(P.second, P.first)>()
}
fn <T, eval V: T> value() -> T { return V }
fn <T, eval A: Pair<T>, eval B: Pair<T>> either(a: bool) -> T { return if a => A.second else => B.second }
fn <T> one() -> T { return Const<T, 1>().get() }
fn <eval P: Point, eval C: Color> paint() -> i32 { return P.x * 10 + P.y + C as i32 }

eval ORIGIN = Point(1, 2)
eval UNIT   = Pair<i32>(3, 4)

fn main() -> i32 {
    var r = value<i32, 5>() + value<u8, 7>() as i32                 // 12
    r += value<f64, 2.5>() as i32 + value<f32, 1>() as i32          // 2 + 1
    r += if value<bool, true>() => 1 else => 0                      // 1
    r += value<Color, Color::Blue>() as i32                         // 2
    var c: Const<f32, 0.5> = Const<f32, 0.50>().same()              // one type
    r += (c.get() * 4.0) as i32                                     // 2
    r += Const<Point, Point(3, 4)>().get().y                        // 4
    r += Const<Pair<i32>, UNIT>().get().first                       // 3
    r += one<i32>() + one<f64>() as i32                             // 2
    var h: Holder<i32, Pair<i32>(3, 4)> = Holder<i32, UNIT>()
    r += h.low() + flip(h).low()                                   // 3 + 4
    r += Reader<3, Table<3>(10)>().at(2)                            // 12 + 3
    r += Deep<i32, Nested<i32>(Pair<i32>(1, 2), Color::Green)>().high()  // 2
    r += Deep<f32, Nested<f32>(Pair<f32>(1, 2.5), Color::Green)>().tag() // 1
    r += either<i32, Pair<i32>(1, 8), UNIT>(true)                   // 8
    r += either<i32, Pair<i32>(1, 8), UNIT>(false)                  // 4
    r += paint<ORIGIN, Color::Green>()                              // 13
    var w = Wrap<Const<i32, 9>>(Const<i32, 9>())
    r += w.v.get()                                                  // 9
    return r                                                        // 88
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 88
