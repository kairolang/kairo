// Generic arguments are never written here: each call deduces T (K, V, A, B) from the
// argument's own type, and the value read back through sizeof T or the result says which
// type was chosen. One row per parameter form: T, const T, @inout T, T? given a nullable,
// *T, unsafe *T, [T], [T;] (from an array and from a vector), [T; N] with N deduced too,
// {K: V}, {T}, a tuple, a fn type.

fn <T> id(x: T) -> T = x
fn <T> sz(x: T) -> usize = sizeof T
fn <T> rd(const x: T) -> T = x
fn <T> put(@inout x: T, y: T) { x = y }
fn <T> swap(@inout a: T, @inout b: T) { var t = a  a = b  b = t }
fn <T> or_else(x: T?, d: T) -> T = x ?? d
fn <T> sz_nullable(x: T?) -> usize = sizeof T
fn <T> get(p: *T) -> T = *p
fn <T> set(p: *T, v: T) { *p = v }
fn <T> get_const(p: *const T) -> T = *p
fn <T> sz_ptr(p: *T) -> usize = sizeof T
fn <T> get_unsafe(p: unsafe *T) -> T = *p
fn <T> sz_unsafe(p: unsafe *T) -> usize = sizeof T
fn <T> first(const v: [T]) -> T = v[0]
fn <T> count(const v: [T]) -> usize = v.size()
fn <T> sz_vec(const v: [T]) -> usize = sizeof T
fn <T> first_slice(const v: [T;]) -> T = v[0]
fn <T> count_slice(const v: [T;]) -> usize = v.size()
fn <T> sz_slice(const v: [T;]) -> usize = sizeof T
fn <T, eval N: usize> len(const a: [T; N]) -> usize = N
fn <T, eval N: usize> sz_arr(const a: [T; N]) -> usize = sizeof T
fn <T, eval N: usize> last(const a: [T; N]) -> T = a[N - 1]
fn <K impl Hash, V> map_size(const m: {K: V}) -> usize = m.size()
fn <K impl Hash, V> key_size(const m: {K: V}) -> usize = sizeof K
fn <K impl Hash, V> val_size(const m: {K: V}) -> usize = sizeof V
fn <K impl Hash, V> lookup(const m: {K: V}, k: K) -> V = m[k]
fn <T impl Hash> set_size(const s: {T}) -> usize = s.size()
fn <T impl Hash> set_elem_size(const s: {T}) -> usize = sizeof T
fn <A, B> fst(t: (A, B)) -> A = t.0
fn <A, B> snd(t: (A, B)) -> B = t.1
fn <A, B> tuple_sizes(t: (A, B)) -> usize = sizeof A * 10 + sizeof B
fn <A, B> apply(f: fn(A) -> B, x: A) -> B = f(x)
fn <A, B> result_size(f: fn(A) -> B) -> usize = sizeof B
fn double_i64(x: i64) -> i64 = x * 2
fn small(x: i32) -> u8 = 3

fn main() -> i32 {
    var b: u8 = 3
    var l: i64 = 9
    const c: i64 = 7

    if id(5) != 5 { return 1 }
    if sz(5) != 4 || sz(b) != 1 || sz(5i64) != 8 || sz(1.5) != 8 || sz(1.5f32) != 4 || sz(true) != 1 { return 2 }
    var s = id("hello")
    if s.size() != 5 { return 3 }

    if rd(l) != 9 || rd(c) != 7 || sz(c) != 8 { return 4 }

    var a: i64 = 1
    var a2: i64 = 2
    put(&a, 10)
    if a != 10 { return 5 }
    swap(&a, &a2)
    if a != 2 || a2 != 10 { return 6 }
    var s1 = "x"
    var s2 = "y"
    swap(&s1, &s2)
    if s1 != "y" || s2 != "x" { return 7 }

    var n: i32? = null
    var m: i32? = 5
    var ln: i64? = null
    if or_else(n, 3) != 3 || or_else(m, 3) != 5 { return 8 }
    if sz_nullable(n) != 4 || sz_nullable(ln) != 8 { return 9 }

    var x: i64 = 4
    var p = &x
    if get(p) != 4 { return 10 }
    set(p, 8)
    if x != 8 || get_const(p) != 8 || sz_ptr(p) != 8 { return 11 }
    unsafe {
        var up: unsafe *i64 = &x as unsafe *i64
        if get_unsafe(up) != 8 || sz_unsafe(up) != 8 { return 12 }
    }

    var v: [i64] = [7, 8, 9]
    var sv: [string] = ["a", "bb"]
    if first(v) != 7 || count(v) != 3 || sz_vec(v) != 8 || count(sv) != 2 { return 13 }

    var arr: [i64; 3] = [7, 8, 9]
    var arr8: [u8; 5] = [1, 2, 3, 4, 5]
    if first_slice(arr) != 7 || count_slice(arr) != 3 || sz_slice(arr) != 8 { return 14 }
    if count_slice(v) != 3 || sz_slice(v) != 8 { return 15 }
    if len(arr) != 3 || len(arr8) != 5 || sz_arr(arr) != 8 || sz_arr(arr8) != 1 { return 16 }
    if last(arr) != 9 || last(arr8) != 5 { return 17 }

    var mp: {i32: i64} = {1: 10, 2: 20}
    if map_size(mp) != 2 || key_size(mp) != 4 || val_size(mp) != 8 || lookup(mp, 2) != 20 { return 18 }
    var st: {i64} = {1, 2, 3}
    if set_size(st) != 3 || set_elem_size(st) != 8 { return 19 }

    var t: (i64, u8) = (5, 6)
    if fst(t) != 5 || snd(t) != 6 || tuple_sizes(t) != 81 || tuple_sizes((1, true)) != 41 { return 20 }

    if apply(double_i64, 4) != 8 || result_size(double_i64) != 8 || result_size(small) != 1 { return 21 }
    var f: fn(i64) -> i64 = double_i64
    if apply(f, 5) != 10 { return 22 }
    return 0
}

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
