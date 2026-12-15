// Integer arithmetic in a constant wraps at the type of its operands, as it
// does at run time: in a generic value argument, written with constants or
// computed per instance, in an array length and in an `eval if` condition.

class <eval B: bool> Flag {
    fn Flag(self) { }
    fn get(const self) -> i32 { return if B => 1 else => 0 }
}
class <eval N: usize> Buf {
    fn Buf(self) { }
    fn n(const self) -> usize { return N }
}
struct Cfg { var size: u8 }

eval K32: u32 = 2147483648
eval K8: u8 = 200
eval BIG: u64 = 18446744073709551615
eval PLAIN = 5
eval CFG: Cfg = Cfg { size: 200 }

fn <eval N: u32> twice_is_zero() -> i32 { return Flag<N * 2 == 0>().get() }
fn <eval N: u8> narrow() -> i32 { return Flag<N * 2 == 144>().get() }
fn <T, eval N: T> typed() -> i32 { return Flag<N + 100 == 44>().get() }
fn <eval C: Cfg> field() -> i32 { return Flag<C.size * 2 == 144>().get() }
fn <eval N: u8> inverted() -> usize { return Buf<(~N) as usize>().n() }
fn <eval N: i32> doubled() -> i32 { return Flag<N + N == -2147483648>().get() }
fn <eval N: i32> shifted() -> i32 { return Flag<N << 1 == -2147483648>().get() }
fn <eval N: usize> room() -> usize {
    var a: [i32; N << 1]
    return a.size() + Buf<(N >> 1)>().n() + Buf<N >> 2>().n()
}
fn <eval N: i64> negated() -> i32 { return Flag<-N == N>().get() }
fn <eval N: u16> squared() -> i32 { return Flag<N * N == 1>().get() }

class <eval N: i32> Twice {
    fn Twice(self) { }
    fn n(const self) -> i32 { return N }
    fn next(const self) -> Twice<N + N> { return Twice<N + N>() }
}

fn same(a: Flag<true>) -> i32 { return a.get() }

fn cond() -> i32 {
    eval if K8 + 100 == 44 && K32 * 2 == 0 && PLAIN * 2 == 10 {
        return 1
    } else {
        return 0
    }
}

fn main() -> i32 {
    var a: [i32; K8 * 2]
    var r = twice_is_zero<K32>() + Flag<K32 * 2 == 0>().get()      // 2
    r += narrow<K8>() + Flag<K8 * 2 == 144>().get()                // 2
    r += typed<u8, 200>()                                          // 1
    r += field<CFG>() + Flag<CFG.size * 2 == 144>().get()          // 2
    r += same(Flag<K8 + 56 == 0>())                                // 1
    r += if inverted<K8>() == 55 => 1 else => 0                    // 1
    r += if Buf<(BIG + 5) as usize>().n() == 4 => 1 else => 0      // 1
    r += if a.size() == 144 => 1 else => 0                         // 1
    r += cond()                                                    // 1
    r += doubled<1073741824>() + shifted<1073741824>()             // 2
    r += negated<-9223372036854775808>() + squared<65535>()        // 2
    r += if Twice<1073741824>().next().next().n() == 0 => 1 else => 0 // 1
    r += if room<8>() == 22 => 1 else => 0                         // 1
    return r                                                       // 18
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo -w %s -o %t.exe
// RUN: %t.exe; test $? -eq 18
