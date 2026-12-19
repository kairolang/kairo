// A container or string passed as `const` and read through `for x in c`, `c[i]`
// or `k in c` allocates nothing: the const-self read overloads are chosen, so
// the parameter stays a borrow. The by-value forms are move-only values and
// take the caller's value (no copy to remove).

import builtin::base::alloc::*

static allocs: i64 = 0

class Counting {
    static fn alloc(size: usize, align: usize) -> unsafe *u8 { allocs += 1; return System::alloc(size, align) }
    static fn alloc_zeroed(size: usize, align: usize) -> unsafe *u8 { allocs += 1; return System::alloc_zeroed(size, align) }
    static fn free(ptr: unsafe *u8, size: usize, align: usize) { System::free(ptr, size, align) }
    static fn resize(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> bool { return System::resize(ptr, o, n, align) }
    static fn realloc(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> unsafe *u8 { return System::realloc(ptr, o, n, align) }
}

@global_allocator(Counting)

@no_inline fn str_loop(const s: string) -> i64 {
    var n: i64 = 0
    for c in s { n += 1 }
    return n
}
@no_inline fn str_index(const s: string) -> i64 {
    var n: i64 = 0
    var i: usize = 0
    while i < s.size() { n += 1; i += 1 }
    if s[0] != 'x' { n += 100 }
    return n
}
@no_inline fn map_loop(const m: {i32: i32}) -> i32 {
    var n: i32 = 0
    for (k, v) in m { n += k + v }
    return n
}
@no_inline fn map_index(const m: {i32: i32}) -> i32 { return m[1] }
@no_inline fn vec_loop(const v: [i32]) -> i32 {
    var n: i32 = 0
    for x in v { n += x }
    return n
}
@no_inline fn vec_index(const v: [i32]) -> i32 { return v[1] }
@no_inline fn set_loop(const t: {i32}) -> i32 {
    var n: i32 = 0
    for x in t { n += x }
    return n
}

fn main() -> i32 {
    var s = string()
    for var i: usize = 0; i < 100; ++i { s.push('x') }
    var m: {i32: i32} = {1: 2}
    var v: [i32] = [1, 2, 3]
    var t: {i32} = {4}
    var before = allocs
    var total: i64 = 0
    for var i: usize = 0; i < 10; ++i {
        total += str_loop(s) + str_index(s) + map_loop(m) + map_index(m)
        total += vec_loop(v) + vec_index(v) + set_loop(t)
    }
    if allocs != before { return 1 }
    if total != 10 * (100 + 100 + 3 + 2 + 6 + 2 + 4) { return 2 }
    return 42
}

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -w -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 42
