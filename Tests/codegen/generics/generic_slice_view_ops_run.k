// A `[E]` or `[E;]` in a generic body reaches `[const E;]` as it does with
// a concrete element: the slice's `op ==` (and `!=` from it) binds on two
// vectors or two slices, `from_slice` and `extend_from` take a vector, and
// `[T;]` passed, assigned or returned as `[const T;]` is its const view.
// `[E; 4]` views as `[E;]` and `[const E;]` the same way, its element
// named apart from the slice extension's `T`. Each function runs with i32
// and string elements.

import std::io

fn <E> vec_ops(const tag: string, x: E, y: E) requires E impl Eq && E impl Copyable {
    var a: [E] = [x.copy(), y.copy()]
    var b: [E] = [x.copy(), y]
    var c: [E] = [x]
    var whole = [E]::from_slice(a)
    var ext   = a.copy()
    ext.extend_from(b)
    io::println(f"{tag} vec eq={a == b} ne={a != c} cne={c != a} same={!(a != b)}")
    io::println(f"{tag} vec starts={a.starts_with(a)} ends={a.ends_with(b)} prefix={a.starts_with(c)}")
    io::println(f"{tag} vec from_slice={whole.size()} extend={ext.size()} src={a.size()}")
}

fn <E> slice_eq(const a: [E;], const b: [E;]) -> bool requires E impl Eq {
    return a == b
}

fn <E> slice_ne(const a: [E;], const b: [E;]) -> bool requires E impl Eq {
    return a != b
}

fn <T> count(const s: [const T;]) -> usize {
    return s.size()
}

fn <T> pass_written(const s: [T;]) -> usize {
    return count<T>(s)
}

fn <T> pass_deduced(const s: [T;]) -> usize {
    return count(s)
}

fn <T> assign(const s: [T;]) -> usize {
    var v: [const T;] = s
    return v.size()
}

fn <T> give(const s: [T;]) -> [const T;] {
    return s
}

fn <E> array_views(x: E, y: E) -> usize requires E impl Eq && E impl Copyable {
    var a: [E; 4] = [x.copy(), y.copy(), x.copy(), y.copy()]
    var b: [E; 4] = [x.copy(), y.copy(), x, y]
    var s: [const E;] = a
    var t: [E;] = a
    var n = s.size() + t.size()
    if a == b && !(a != b) {
        n += 100
    }

    return n
}

fn main() {
    vec_ops<i32>("i32", 1, 2)
    vec_ops<string>("string", "x", "y")

    var vi: [i32] = [1, 2, 3]
    var wi: [i32] = [1, 2, 4]
    var si: [i32;] = vi
    var ti: [i32;] = wi
    io::println(f"i32 slice eq={slice_eq<i32>(si, si)} {slice_eq<i32>(si, ti)} ne={slice_ne<i32>(si, ti)}")

    var vs: [string] = ["a", "b"]
    var ws: [string] = ["a", "c"]
    var ss: [string;] = vs
    var ts: [string;] = ws
    io::println(f"string slice eq={slice_eq<string>(ss, ss)} {slice_eq<string>(ss, ts)} ne={slice_ne<string>(ss, ts)}")

    io::println(f"i32 view {pass_written<i32>(si)} {pass_deduced<i32>(si)} {assign<i32>(si)} {give<i32>(si).size()}")
    io::println(f"string view {pass_written<string>(ss)} {pass_deduced<string>(ss)} {assign<string>(ss)} {give<string>(ss)[1]}")

    io::println(f"i32 array {array_views<i32>(1, 2)}")
    io::println(f"string array {array_views<string>("p", "q")}")
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --match-full-lines < %t.out
// CHECK:      i32 vec eq=true ne=true cne=true same=true
// CHECK-NEXT: i32 vec starts=true ends=true prefix=true
// CHECK-NEXT: i32 vec from_slice=2 extend=4 src=2
// CHECK-NEXT: string vec eq=true ne=true cne=true same=true
// CHECK-NEXT: string vec starts=true ends=true prefix=true
// CHECK-NEXT: string vec from_slice=2 extend=4 src=2
// CHECK-NEXT: i32 slice eq=true false ne=true
// CHECK-NEXT: string slice eq=true false ne=true
// CHECK-NEXT: i32 view 3 3 3 3
// CHECK-NEXT: string view 2 2 2 b
// CHECK-NEXT: i32 array 108
// CHECK-NEXT: string array 108
