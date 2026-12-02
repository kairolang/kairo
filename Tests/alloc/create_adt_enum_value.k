// `@create T(v)` with `v` already a T builds `v` in the block as `var x: T = v`
// takes it: an enum with payloads and a class with no constructor taking a T
// reach the heap this way. A COPY value is copied and stays readable; a MOVE
// local or parameter (a `string` payload, a move-only class payload, a class
// with a declared `@move` ctor) is moved in; a temporary is built in the block.

import std::io::println

class Tok {
    pub var n: i64
    fn Tok(self, n: i64) { self.n = n }
    @move fn Tok(self, other: Self) = default
}

enum Plain {
    A { v: i64 },
    B { w: i64 },
}

enum Node {
    Number { v: i64 },
    Name { name: string },
    Neg { inner: *Node },
}

enum Held {
    Empty { v: i64 },
    Owned { t: Tok },
}

class Named {
    pub var s: string
}

fn box_plain(p: Plain) -> *Plain { return @create Plain(p) }
fn box_node(n: Node) -> *Node { return @create Node(n) }
fn box_held(h: Held) -> *Held { return @create Held(h) }
fn box_named(c: Named) -> *Named { return @create Named(c) }

fn show(n: *Node) {
    match *n {
        case .Number(const v) { println(f"number {v}") }
        case .Name(const name) { println(f"name {name}") }
        case .Neg(const inner) { println("neg") }
    }
}

fn main() -> i32 {
    // trivial payloads, from a parameter and copied from a const
    var *a = box_plain(Plain::A { v: 1 })
    const c = Plain::B { w: 2 }
    var *b = @create Plain(c)
    match *a { case .A(const v) { println(f"plain a {v}") } default {} }
    match *b { case .B(const w) { println(f"plain b {w}") } default {} }
    match c { case .B(const w) { println(f"const still {w}") } default {} }

    // a string payload: a parameter, a local moved in, a temporary
    var *n1 = box_node(Node::Number { v: 3 })
    var *n2 = box_node(Node::Name { name: "param" })
    var loc = Node::Name { name: "local" }
    var *n3 = @create Node(loc)
    var *n4 = @create Node(Node::Name { name: "temp" })
    show(n1)
    show(n2)
    show(n3)
    show(n4)

    // a move-only class payload, moved in from a parameter
    var *h = box_held(Held::Owned { t: Tok(7) })
    match *h { case .Owned(const t) { println(f"owned {t.n}") } default {} }

    // a move-only class with a declared @move ctor, moved in from a local
    var t = Tok(8)
    var *tp = @create Tok(t)
    println(f"tok {tp->n}")

    // a class whose transfer constructor is implicit
    var *k = box_named(Named { s: "named" })
    println(k->s)

    @destroy a
    @destroy b
    @destroy n1
    @destroy n2
    @destroy n3
    @destroy n4
    @destroy h
    @destroy tp
    @destroy k
    println("done")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK: plain a 1
// CHECK-NEXT: plain b 2
// CHECK-NEXT: const still 2
// CHECK-NEXT: number 3
// CHECK-NEXT: name param
// CHECK-NEXT: name local
// CHECK-NEXT: name temp
// CHECK-NEXT: owned 7
// CHECK-NEXT: tok 8
// CHECK-NEXT: named
// CHECK-NEXT: done
