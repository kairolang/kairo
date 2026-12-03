// `@create E::V { f: v }` builds the variant in the block and gives a `*E`,
// as `@create E(E::V { f: v })` does: a copyable payload, a string payload,
// a move-only class payload (a temporary destroyed once, by `@destroy`; a
// local handed over), a generic enum (also inside a generic function),
// `@create(in: A)` (the block comes from and goes back to A) and
// `@try_create`.

import builtin::base::alloc::*
import std::io::println

static a_served: i32 = 0
static a_freed:  i32 = 0
static dtors:    i32 = 0

class A {
    pub static fn alloc(size: usize, align: usize) -> unsafe *u8 { a_served += 1; return System::alloc(size, align) }
    pub static fn free(ptr: unsafe *u8, size: usize, align: usize) { a_freed += 1; System::free(ptr, size, align) }
}

class Tok {
    pub var n: i64
    fn Tok(self, n: i64) { self.n = n }
    @move fn Tok(self, other: Self) = default
    fn op finally(self) { dtors += 1 }
}

enum Node {
    Number { v: i64 },
    Name { s: string },
    Pair { l: i64, r: i64 },
}

enum Held {
    Empty { v: i64 },
    Owned { t: Tok },
}

enum <T> Opt {
    Some { v: T },
    Nothing { },
}

enum <T> List {
    Nil { },
    Cons { v: T, next: *List<T>? },
}

fn <T> push(v: T, l: *List<T>?) -> *List<T> { return @create List<T>::Cons { v: v, next: l } }

fn show(n: *Node) {
    match *n {
        case .Number(const v) { println(f"number {v}") }
        case .Name(const s) { println(f"name {s}") }
        case .Pair(const l, const r) { println(f"pair {l} {r}") }
    }
}

fn boxed_name(s: string) -> *Node { return @create Node::Name { s: s } }

fn main() -> i32 {
    // copyable payloads
    var *n1 = @create Node::Number { v: 4 }
    var *n2 = @create Node::Pair { l: 1, r: 2 }
    show(n1)
    show(n2)

    // a string payload: a temporary, a parameter
    var *n3 = @create Node::Name { s: "temp" }
    var *n4 = boxed_name("param")
    show(n3)
    show(n4)

    // a move-only payload built in the block from a temporary: destroyed
    // once, by `@destroy`
    {
        var *h1 = @create Held::Owned { t: Tok(7) }
        match *h1 { case .Owned(const t) { println(f"owned {t.n}") } default {} }
        @destroy h1
    }

    println(f"dtors {dtors}")

    // and handed over from a local
    var tok = Tok(8)
    var *h2 = @create Held::Owned { t: tok }
    match *h2 { case .Owned(const t) { println(f"owned {t.n}") } default {} }
    @destroy h2

    // a generic enum
    var *o = @create Opt<i64>::Some { v: 5 }
    match *o { case .Some(const v) { println(f"some {v}") } default {} }

    // in a generic function, the enum's arguments dependent
    var *l = push<i64>(9, null)
    match *l { case .Cons(const v, const next) { println(f"cons {v}") } default {} }
    @destroy l

    // from an allocator
    var *x = @create(in: A) Node::Number { v: 6 }
    show(x)
    println(f"served {a_served}")
    @destroy(in: A) x
    println(f"freed {a_freed}")

    // the try form
    var y: *Node? = try @try_create Node::Name { s: "try" } catch e: AllocError => null
    if y? {
        show(y)
        @destroy y
    }

    @destroy n1
    @destroy n2
    @destroy n3
    @destroy n4
    @destroy o
    println("done")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK: number 4
// CHECK-NEXT: pair 1 2
// CHECK-NEXT: name temp
// CHECK-NEXT: name param
// CHECK-NEXT: owned 7
// CHECK-NEXT: dtors 1
// CHECK-NEXT: owned 8
// CHECK-NEXT: some 5
// CHECK-NEXT: cons 9
// CHECK-NEXT: number 6
// CHECK-NEXT: served 1
// CHECK-NEXT: freed 1
// CHECK-NEXT: name try
// CHECK-NEXT: done
