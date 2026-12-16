// Parameters that share one T, and what T becomes for each literal. A typed argument beside
// a literal fixes T on either side of it; with no typed argument the literal's own default
// decides (an integer is i32, a float f64, true bool, a string literal string). Partly
// written arguments, named arguments, a defaulted generic parameter and an expression body
// without a return type are inferred the same way. The aggregate literals [..], {k: v},
// {..} and (..) take their element types the same way.

fn <T> sz(x: T) -> usize = sizeof T
fn <T> sz2(a: T, b: T) -> usize = sizeof T
fn <T> pick(a: T, b: T) -> T = b
fn <T> id(x: T) -> T = x
fn kind(x: i32) -> i32 = 1
fn kind(x: f64) -> i32 = 2
fn kind(x: bool) -> i32 = 3
fn kind(x: string) -> i32 = 4
fn kind(x: char) -> i32 = 5
fn <T, U> pair_sz(a: T, b: U) -> usize = sizeof T * 10 + sizeof U
fn <T> with_default(a: T, b: T? = null) -> usize = sizeof T
fn <T = i64> defaulted(x: T) -> usize = sizeof T
fn <T> from_default(x: i32, d: [T] = []) -> usize = sizeof T
fn <T> put_in(const v: [T;], x: T) -> usize = sizeof T
fn <T, U> both(const v: [T;], const w: [U;]) -> usize = sizeof T * 10 + sizeof U
fn <T> inferred_ret(x: T) = x
fn <T, U> inferred_pair(a: T, b: U) = sizeof T * 10 + sizeof U
fn <A, B> swap_pair(t: (A, B)) -> (B, A) = (t.1, t.0)
fn <A, B> make_pair(a: A, b: B) -> (A, B) = (a, b)
fn <T> vec_size(const v: [T]) -> usize = sizeof T
fn <T> vec_count(const v: [T]) -> usize = v.size()
fn <T> slice_size(const v: [T;]) -> usize = sizeof T
fn <K impl Hash, V> map_sizes(const m: {K: V}) -> usize = sizeof K * 10 + sizeof V
fn <T impl Hash> set_elem_size(const s: {T}) -> usize = sizeof T
fn <A, B> tuple_sizes(t: (A, B)) -> usize = sizeof A * 100 + sizeof B

fn main() -> i32 {
    var u: u8 = 1
    var l: i64 = 1
    var f: f32 = 1.0
    var x: i64 = 1
    var y: i64 = 2

    if pick(x, y) != 2 || sz2(x, y) != 8 || sz2(1, 2) != 4 { return 1 }
    if sz2(u, 2) != 1 || sz2(2, u) != 1 || sz2(l, 2) != 8 || sz2(2, l) != 8 { return 2 }
    if sz2(f, 2.5) != 4 || sz2(2.5, f) != 4 || sz2(f, 2) != 4 { return 3 }

    if sz(1) != 4 || sz(1.0) != 8 || sz(true) != 1 || sz(1u8) != 1 || sz(1usize) != 8 || sz(-1) != 4 { return 4 }
    if kind(id(1)) != 1 || kind(id(1.5)) != 2 || kind(id(true)) != 3 || kind(id("s")) != 4 || kind(id('c')) != 5 { return 5 }

    if vec_size([1, 2]) != 4 || vec_count([1, 2, 3]) != 3 || vec_size([1.5, 2.5]) != 8 || slice_size([1, 2]) != 4 { return 6 }
    if map_sizes({1: 2.5}) != 48 || set_elem_size({1, 2}) != 4 { return 7 }
    if tuple_sizes((1, true)) != 401 || tuple_sizes((1.5, true)) != 801 { return 8 }

    if pair_sz(b: 1i8, a: 2i64) != 81 || pair_sz(a: 1i8, b: 2i64) != 18 { return 9 }
    if pair_sz<i64>(1, 2.5) != 88 || pair_sz<i64, f32>(1, 2.5) != 84 { return 10 }
    if with_default(1i64) != 8 || with_default(b: 2, a: 1i16) != 2 { return 11 }
    if defaulted(1) != 4 || defaulted(1i8) != 1 || defaulted<i16>(1) != 2 { return 12 }

    var dv: [i64] = [1]
    if from_default(1, dv) != 8 { return 13 }
    var a16: [i16; 2] = [1, 2]
    var a64: [i64; 1] = [1]
    if put_in(a16, 3) != 2 || both(a16, a64) != 28 || both(a64, a16) != 82 { return 14 }

    if inferred_ret(5) != 5 || inferred_pair(1i8, 2i64) != 18 { return 15 }
    var sp = swap_pair((1i8, 2i64))
    if sizeof sp.0 != 8 { return 16 }
    var mp = make_pair(1i16, 2.5)
    if mp.0 != 1 || mp.1 != 2.5 { return 17 }
    var (p, q) = swap_pair(make_pair(1u8, 2u16))
    if p != 2 || q != 1 { return 18 }
    return 0
}

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
