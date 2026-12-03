// A fixed array's slice-view members are reached through `?.` and `?->`
// as through `.` and `->`: the member runs only when every value before
// it is there, and the result is nullable. Covered: `size()` and
// `is_empty()` (the extent), a member that reads, one that mutates, one
// that returns a slice, a const array, an array whose length is an eval
// call, an array field after a `?->`, and `?->` used as a condition. A
// field after a `?->` whose type converts to a slice reaches the slice's
// members the same way.

import std::io

eval fn <T> sz() -> usize {
    return 4
}

extend <T> [T;] {
    fn sub(const self, i: usize, n: usize) -> [const T;] {
        return self[i..i + n]
    }
}

class Buf {
    pub var data: [i32; 3] = [1, 2, 3]

    pub fn Buf(self) { }

    @implicit fn op as (const self) -> [const i32;] {
        return self.data[0..]
    }
}

class Holder {
    pub var arr: [i32; 3] = [4, 5, 6]
    pub var buf: Buf      = Buf()

    pub fn Holder(self) { }
}

fn count(q: *[i32; 3]?) -> usize {
    return q?->size() ?? 99
}

fn empty_or(q: *[i32; 3]?) -> bool {
    if q?->is_empty() ?? true {
        return true
    }

    return false
}

fn head(q: *[i32; 3]?) -> i32 {
    var f: *const i32? = q?->first()
    if f? {
        return *f
    }

    return -1
}

fn has(q: *const [i32; 3]?, v: i32) -> bool {
    return q?->contains(v) ?? false
}

fn piece(q: *[i32; 3]?) -> usize {
    return q?->sub(1, 2)?.size() ?? 77
}

fn flip(q: *[i32; 3]?) {
    q?->reverse()
}

fn field_size(h: *Holder?) -> usize {
    return h?->arr.size() ?? 88
}

fn field_has(h: *Holder?, v: i32) -> bool {
    return h?->arr.contains(v) ?? false
}

fn converted(h: *Holder?) -> usize {
    return h?->buf.size() ?? 66
}

fn main() -> i32 {
    var   a:  [i32; 3]           = [1, 2, 3]
    const c:  [i32; 3]           = [7, 8, 9]
    var   b:  [i32; sz<i64>()]   = [5, 6, 7, 8]
    var   pb: *[i32; sz<i64>()]? = &b
    var   h                      = Holder()

    io::println(f"size {count(&a)} {count(&null)}")
    io::println(f"empty {empty_or(&a)} {empty_or(&null)}")
    io::println(f"first {head(&a)} {head(&null)}")
    io::println(f"const {has(&c, 8)} {has(&c, 1)} {has(&null, 8)}")
    io::println(f"sub {piece(&a)} {piece(&null)}")
    io::println(f"eval {pb?->size() ?? 0} {pb?->contains(6) ?? false}")
    io::println(
        f"field {field_size(&h)} {field_size(&null)} {field_has(&h, 5)} {field_has(&null, 5)}",
    )

    io::println(f"converted {converted(&h)} {converted(&null)}")

    flip(&a)
    flip(&null)
    io::println(f"flipped {a[0]} {a[2]}")

    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      size 3 99
// CHECK-NEXT: empty false true
// CHECK-NEXT: first 1 -1
// CHECK-NEXT: const true false false
// CHECK-NEXT: sub 2 77
// CHECK-NEXT: eval 4 true
// CHECK-NEXT: field 3 88 true false
// CHECK-NEXT: converted 3 66
// CHECK-NEXT: flipped 3 1
