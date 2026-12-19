// op <=> on a slice: lexicographic order, and the relational operators.
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s

import std::io

class Ver impl Ord {
    var n: i32
    pub fn Ver(self, n: i32) {
        self.n = n
    }

    pub fn op <=> (const self, const o: Ver) -> Ordering {
        return self.n <=> o.n
    }
}

fn <T impl Ord> cmp_of(const a: [const T;], const b: [const T;]) -> i8 {
    return (a <=> b) as i8
}

fn main() -> i32 {
    var a        = [1, 2, 3]
    var b        = [1, 2, 4]
    var c        = [1, 2]
    var e: [i32] = []
    var f: [i32] = []
    // CHECK: less true
    io::println(f"less {(a[..] <=> b[..]) == Ordering::Less}")
    // CHECK: greater true
    io::println(f"greater {(b[..] <=> a[..]) == Ordering::Greater}")
    // CHECK: equal true
    io::println(f"equal {(a[..] <=> a[..]) == Ordering::Equal}")
    // CHECK: prefix true
    io::println(f"prefix {(c[..] <=> a[..]) == Ordering::Less}")
    // CHECK: longer true
    io::println(f"longer {(a[..] <=> c[..]) == Ordering::Greater}")
    // CHECK: first true
    io::println(f"first {([9, 0][..] <=> a[..]) == Ordering::Greater}")
    // CHECK: empty true true true
    io::println(
        f"empty {(e[..] <=> f[..]) == Ordering::Equal} {(e[..] <=> a[..]) == Ordering::Less} {(a[..] <=> e[..]) == Ordering::Greater}",
    )

    var x = [Ver(1), Ver(2)]
    var y = [Ver(1), Ver(3)]
    // CHECK: user true
    io::println(f"user {(x[..] <=> y[..]) == Ordering::Less}")
    // CHECK: inferred -1 1
    io::println(f"inferred {cmp_of(a[..], b[..])} {cmp_of(b[..], a[..])}")
    // CHECK: inferred_written -1
    io::println(f"inferred_written {cmp_of<i32>(a[..], b[..])}")
    // CHECK: rel true true true true
    io::println(
        f"rel {a[..] < b[..]} {a[..] <= a[..]} {b[..] > a[..]} {b[..] >= b[..]}",
    )

    return 0
}
