// A generic eval fn called with no generic argument in an array length or a value argument is
// the call with its deduced arguments written: `[i32; idz(6)]` is `[i32; 6]`. The argument's
// type comes from a literal, a typed or an untyped constant, a value parameter and a named
// argument; a list written in part leaves the rest to the arguments; a body the compiler runs
// calls a generic function the same way.

eval fn <T> idz(x: T) -> usize = 6
eval fn <T> same(x: T) -> T = x
eval fn <T> width(x: T) -> usize = sizeof T
eval fn <T, U> two(x: T, y: U) -> usize = sizeof T * 10 + sizeof U
eval fn <T, U> cast_size(y: U) -> usize = sizeof T * 10 + sizeof U
eval fn <T> pick(first: bool, a: T, b: T) -> T { if first { return a }  return b }
eval fn through(n: usize) -> usize { return same(n) + pick(false, 1, n) }

eval SIX = 6
eval WIDE: i64 = 3

fn <eval N: usize> gv() -> usize = N
fn <eval N: i32> gi() -> i32 = N
fn take6(const a: [i32; 6]) -> i32 = a[5]
fn <eval N: usize> dbl(const a: [u8; same(N)]) -> usize {
    return a.size() + gv<same(N)>()
}

fn main() -> i32 {
    var a: [i32; idz(6)] = [0, 0, 0, 0, 0, 9]
    if a.size() != 6 || take6(a) != 9 { return 1 }
    if gv<idz(6)>() != 6 || gi<same(6)>() != 6 || gi<same(SIX)>() != 6 { return 2 }
    if gv<width(1u8)>() != 1 || gv<width(WIDE)>() != 8 || gv<width(1.5)>() != 8 { return 3 }
    if gv<two(1i16, 2i64)>() != 28 || gv<cast_size<i64>(1i16)>() != 82 { return 4 }
    if gi<pick(true, 3, 5)>() != 3 || gi<pick(b: 7, a: 3, first: false)>() != 7 { return 5 }
    var c: [i32; through(3)] = [1, 2, 3, 4, 5, 6]
    if take6(c) != 6 { return 6 }
    var d: [u8; 4] = [1, 2, 3, 4]
    if dbl<4>(d) != 8 { return 7 }
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe
