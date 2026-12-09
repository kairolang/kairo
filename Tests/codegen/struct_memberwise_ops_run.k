// A struct whose head lists `impl Eq`, `impl Hash` or `impl Ord` and that
// writes no member for it gets one written from its fields in declared
// order: `==` true when every field is equal, `hash` feeding every field to
// the hasher, `<=>` comparing field by field until one differs. Covered:
// == and != (derived), a map keyed by such a struct, a sort and `<` through
// `<=>`, `==` derived from the written `<=>` when Ord is listed, a struct
// holding another, a generic struct over a bounded parameter, an empty
// struct, and members the struct writes itself, which win: an `op ==` in
// the body and a `hash` in an `extend`.

import std::io::*

struct Name impl Eq, Hash {
    var first: string
    var last:  string
}

struct Ver impl Ord {
    var major: i32
    var minor: i32
    var tag:   string
}

struct Pair impl Eq, Hash {
    var a: Name
    var n: u64
}

struct <T impl Eq> Box impl Eq {
    var v: T
}

struct Unit impl Eq, Ord { }

// The written `op ==` compares `id` only and wins. ById lists no Hash or
// Ord: a memberwise one beside it would read every field (SC399E,
// struct_memberwise_disagree.k).
struct ById impl Eq {
    var id:   i32
    var note: string

    fn op == (const self, const o: Self) -> bool { return self.id == o.id }
}

struct Custom impl Hash {
    var k: i32
}

var HASHED: i32 = 0

extend Custom {
    fn hash(const self, @inout h: Hasher) {
        HASHED += 1
        self.k.hash(&h)
    }
}

fn main() -> i32 {
    var a = Name { first: "Ada", last: "Lovelace" }
    var b = Name { first: "Ada", last: "Lovelace" }
    var c = Name { first: "Ada", last: "Byron" }
    if !(a == b) || a == c || !(a != c) { return 1 }

    var m: {Name: i32} = {}
    m.insert(Name { first: "Ada", last: "Lovelace" }, 1815)
    m.insert(Name { first: "Alan", last: "Turing" }, 1912)
    m.insert(Name { first: "Ada", last: "Lovelace" }, 1816)
    var turing = Name { first: "Alan", last: "Turing" }
    var hopper = Name { first: "Grace", last: "Hopper" }
    if m.size() != 2 { return 2 }
    if m[turing] != 1912 { return 3 }
    if m[a] != 1816 { return 4 }
    if hopper in m { return 5 }

    var vs: [Ver] = [
        Ver { major: 2, minor: 0, tag: "b" },
        Ver { major: 1, minor: 9, tag: "z" },
        Ver { major: 2, minor: 0, tag: "a" },
        Ver { major: 1, minor: 10, tag: "a" },
    ]
    vs.sort()
    var order = ""
    for var i: usize = 0; i < vs.size(); ++i {
        order += f"{vs[i].major}.{vs[i].minor}{vs[i].tag} "
    }

    println(order)
    if order != "1.9z 1.10a 2.0a 2.0b " { return 6 }
    var v12 = Ver { major: 1, minor: 2, tag: "x" }
    var v13 = Ver { major: 1, minor: 3, tag: "a" }
    var v12b = Ver { major: 1, minor: 2, tag: "x" }
    var v30 = Ver { major: 3, minor: 0, tag: "" }
    var v29 = Ver { major: 2, minor: 9, tag: "" }
    if !(v12 < v13) || v13 <= v12 { return 7 }
    if !(v12 == v12b) || v12 != v12b { return 8 }
    if (v30 <=> v29) != Ordering::Greater { return 9 }

    var ps: {Pair: bool} = {}
    ps.insert(Pair { a: Name { first: "x", last: "y" }, n: 7 }, true)
    var p7 = Pair { a: Name { first: "x", last: "y" }, n: 7 }
    var p8 = Pair { a: Name { first: "x", last: "y" }, n: 8 }
    if !(p7 in ps) { return 10 }
    if p8 in ps { return 11 }

    var b3  = Box<i32> { v: 3 }
    var b3b = Box<i32> { v: 3 }
    var bp  = Box<string> { v: "p" }
    var bq  = Box<string> { v: "q" }
    if !(b3 == b3b) || bp == bq { return 12 }

    var u1 = Unit {}
    var u2 = Unit {}
    if !(u1 == u2) || (u1 <=> u2) != Ordering::Equal { return 13 }

    var i1 = ById { id: 1, note: "a" }
    var i2 = ById { id: 1, note: "b" }
    if !(i1 == i2) { return 14 }

    var cm: {Custom: i32} = {}
    cm.insert(Custom { k: 4 }, 1)
    if HASHED == 0 { return 15 }

    println("ok")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK: 1.9z 1.10a 2.0a 2.0b
// CHECK-NEXT: ok
