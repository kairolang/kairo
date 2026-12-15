// A `<` after the name of a value in a generic argument compares. After a
// name the parser knows nothing of (`N` in a signature) it compares when no
// `>` closes it, so parentheses are enough. An empty `{ }` is a struct literal.

class <eval B: bool> Flag {
    fn Flag(self) { }
    fn get(const self) -> i32 { return if B => 1 else => 0 }
}
class <T> Box { pub var v: T
    fn Box(self, v: T) { self.v = v } }
class <K, V> Pair {
    pub var k: K
    pub var v: V
    fn Pair(self, k: K, v: V) { self.k = k
        self.v = v }
}
struct P { var x: i32 = 5 }
class <eval V: P> At {
    fn At(self) { }
    fn get(const self) -> i32 { return V.x }
}
eval LIMIT: usize = 4

fn <eval N: i32> body() -> i32 { return Flag<(N < 8)>().get() + Flag<N < 8>().get() }
fn <eval N: i32> sig(a: Flag<(N < 8)>) -> i32 { return a.get() }

fn main() -> i32 {
    var r = Flag<(LIMIT < 8)>().get() + Flag<LIMIT < 8>().get()    // 2
    r += Flag<LIMIT < 3>().get() * 100                             // 0
    var a: Flag<LIMIT < 8> = Flag<true>()
    r += a.get()                                                   // 1
    r += body<7>() + body<8>() * 100                               // 2
    r += sig<3>(Flag<true>())                                      // 1
    r += At<P { }>().get()                                         // 5
    // lists of their own, on one line and over several
    var b = Pair<Box<i32>, Box<Box<i32>>>(Box<i32>(1), Box<Box<i32>>(Box<i32>(2)))
    var c: Pair<
        Box<
            i32,
        >,
        i32,
    > = Pair<Box<i32>, i32>(Box<i32>(3), 4)
    r += b.k.v + b.v.v.v + c.k.v + c.v                             // 10
    return r                                                       // 21
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo -w %s -o %t.exe
// RUN: %t.exe; test $? -eq 21
