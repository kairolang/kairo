// generics/literal_argument_explicit_args.k -- exit 0
// A container literal written as an argument of a call that names its
// generic arguments (`f<i32>([1, 2])`). The literal's own `reserve` and
// `push` / `insert` calls are calls of their own: they take none of the
// enclosing call's generic arguments. Every form: a vector, an empty
// vector, a map, a fixed array, a slice, a literal under a deduced call
// nested in an explicit one, a method call, and a call in a generic body.
// The explicit argument still binds (`sizeof T`).

fn <T> vec_n(const keys: [i64]) -> usize { return keys.size() * sizeof T }
fn <T> map_n(const m: {i32: i32}) -> usize { return m.size() * sizeof T }
fn <T> arr_n(const a: [i64; 3]) -> i64 { return a[0] + a[1] + a[2] }
fn <T> slice_n(const s: [i64;]) -> usize { return s.size() }
fn inner(const keys: [i64]) -> usize { return keys.size() }
fn <T> outer(n: usize) -> usize { return n * sizeof T }

class Box {
    fn <T> m(self, const keys: [i64]) -> usize { return keys.size() * sizeof T }
}

fn <E> vec_in_generic() -> usize { return vec_n<E>([1, 2, 3]) }
fn <E> map_in_generic() -> usize { return map_n<E>({1: 1, 2: 2, 3: 3}) }

fn main() -> i32 {
    if vec_n<i32>([1, 2]) != 8                 { return 1 }
    if vec_n<i16>([]) != 0                     { return 2 }
    if map_n<i32>({1: 10, 2: 20}) != 8         { return 3 }
    if arr_n<i32>([1, 2, 3]) != 6              { return 4 }
    if slice_n<i32>([4, 5]) != 2               { return 5 }
    if outer<i16>(inner([1, 2, 3, 4])) != 8    { return 6 }
    var b = Box()
    if b.m<i64>([1, 2, 3, 4, 5]) != 40         { return 7 }
    if vec_in_generic<i8>() != 3               { return 8 }
    if map_in_generic<i64>() != 24             { return 9 }
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
