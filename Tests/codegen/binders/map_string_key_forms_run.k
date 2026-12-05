// Maps with `string` keys, which cannot be copied: a binder list over the
// map borrows each non-copyable part read-only and copies an `i32` part, and
// a store through `m[*w] = v` reads the key through the pointer, the map
// copying it only when the entry is new. Every form compiles, links and
// gives the expected sums.

import std::io

class Reg {
    var names:  {string: i32}
    var groups: {string: [i32]}
    var tags:   {string: string}

    fn add(self, w: *string, v: i32) {
        self.names[*w] = v
        self.tags[*w]  = (*w).copy()
    }

    fn add_c(self, w: *const string, v: i32) {
        self.names[*w] = v
    }

    fn sum(const self) -> i32 {
        var t = 0
        for (k, v) in self.names {
            t += v + (k.size() as i32)
        }

        for (k, v) in self.groups {
            t += (k.size() + v.size()) as i32
        }

        for (k, v) in self.tags {
            t += (k.size() + v.size()) as i32
        }

        return t
    }
}

fn put(m: *{string: i32}, w: *string, v: i32) {
    (*m)[*w] = v
}

fn put_const(m: *{string: i32}, const w: string, v: i32) {
    (*m)[w] = v
}

fn <V> store(m: *{string: V}, w: *string, v: V) {
    (*m)[*w] = v
}

fn <V> key_bytes(const m: {string: V}) -> usize {
    var n: usize = 0
    for (k, v) in m {
        n += k.size()
    }

    return n
}

fn walk(const m: {string: {string: i32}}) -> i32 {
    var t = 0
    for (k, inner) in m {
        for (k2, v) in inner {
            t += v + ((k.size() + k2.size()) as i32)
        }
    }

    return t
}

fn main() -> i32 {
    var m: {string: i32} = {}
    var w: string        = "abc"
    put(&m, &w, 7)
    put_const(&m, "de", 5)
    m[*(&w)] = 9
    var plain = 0
    for (k, v) in m {
        plain += v + (k.size() as i32)
    }

    var borrowed = 0
    for (const k, const v) in m {
        borrowed += v + (k.size() as i32)
    }

    io::println(f"plain {plain} borrowed {borrowed}")

    var s: {string: string} = {}
    s[*(&w)] = "xyz1"
    var sb: usize = 0
    for (k, v) in s {
        sb += k.size() + v.size()
    }

    io::println(f"strings {sb}")

    var r         = Reg()
    var a: string = "ab"
    r.add(&a, 3)
    var b: string = "c"
    r.add_c(const &b, 4)
    r.groups["g"] = [1, 2]
    io::println(f"reg {r.sum()}")

    var mm:    {string: {string: i32}} = {}
    var inner: {string: i32}           = {}
    inner["q"] = 5
    mm["o"]    = inner
    io::println(f"nested {walk(mm)}")

    var gv:  {string: [i32]} = {}
    var one: [i32]           = [1]
    store(&gv, &w, one)
    var gi: {string: i32} = {}
    store(&gi, &w, 4)
    io::println(f"generic {key_bytes(gv)} {key_bytes(gi)}")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d/run
// RUN: %t.exe | %FileCheck %s
// CHECK:      plain 19 borrowed 19
// CHECK-NEXT: strings 7
// CHECK-NEXT: reg 17
// CHECK-NEXT: nested 7
// CHECK-NEXT: generic 3 3
