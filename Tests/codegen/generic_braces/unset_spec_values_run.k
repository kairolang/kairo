// Braces of a generic body where the specialization that serves an instance keeps
// a field unset, and has no constructor of its own: a value that uses a temporary
// is built in both the instances. One value of each kind beside a value of type T,
// a default that runs between two values, and values of a type only the instance
// knows.

import std::io::println

class Buf {
    pub var n: i32
    fn Buf(self, n: i32) {
        self.n = n
    }

    fn op finally(self) {
        println(f"drop {self.n}")
    }

    @move fn Buf(self, other: Self) = default
    fn size(const self) -> i32 {
        return self.n
    }
}

struct In { var a: i32 = 0 }
enum Sh { Yes { n: i32 }, No }

fn say(n: i32) -> i32 {
    println(f"say {n}")
    return n
}

fn pick(n: i32) -> fn(i32) -> i32 {
    return say
}

fn len(const s: string) -> i32 {
    return s.size() as i32
}

struct <T> Vec { var v: T; var f: [i32] = [] }
struct <T> Vec<*T> { var v: *T; var f: [i32] = [] }

fn <T> f_vec(t: T, q: i32) {
    var x = Vec<T> { v: t, f: [1, q] }
    println(f"vec {x.f.size()}")
}

struct <T> Call { var v: T; var f: fn(i32) -> i32 = say }
struct <T> Call<*T> { var v: *T; var f: fn(i32) -> i32 = say }

fn <T> f_call(t: T, q: i32) {
    var x = Call<T> { v: t, f: pick(q) }
    println(f"call {x.f(q)}")
}

struct <T> Clo { var v: T; var f: fn(i32) -> i32 = say }
struct <T> Clo<*T> { var v: *T; var f: fn(i32) -> i32 = say }

fn <T> f_clo(t: T, q: i32) {
    var x = Clo<T> { v: t, f: fn (z: i32)|q| -> i32 { return z + q } }
    println(f"clo {x.f(1)}")
}

struct <T> Opt { var v: T; var f: i32? = null }
struct <T> Opt<*T> { var v: *T; var f: i32? = null }

fn <T> f_opt(t: T, q: i32) {
    var x = Opt<T> { v: t, f: q + 1 }
    println(f"opt {x.f == null}")
}

struct <T> Str { var v: T; var f: string = "" }
struct <T> Str<*T> { var v: *T; var f: string = "" }

fn <T> f_str(t: T, q: i32) {
    var x = Str<T> { v: t, f: f"s{q}" }
    println(f"str {x.f}")
}

struct <T> Tup { var v: T; var f: (i32, i32) = (0, 0) }
struct <T> Tup<*T> { var v: *T; var f: (i32, i32) = (0, 0) }

fn <T> f_tup(t: T, q: i32) {
    var x = Tup<T> { v: t, f: (1, say(q)) }
    println(f"tup {x.f.1}")
}

struct <T> Nest { var v: T; var f: In = In { } }
struct <T> Nest<*T> { var v: *T; var f: In = In { } }

fn <T> f_nest(t: T, q: i32) {
    var x = Nest<T> { v: t, f: In { a: say(q) } }
    println(f"nest {x.f.a}")
}

struct <T> Adt { var v: T; var f: Sh = Sh::No }
struct <T> Adt<*T> { var v: *T; var f: Sh = Sh::No }

fn <T> f_adt(t: T, q: i32) {
    var x = Adt<T> { v: t, f: Sh::Yes { n: say(q) } }
    println(f"adt {q}")
}

struct <T> Wide { var v: T; var f: i64 = 0 }
struct <T> Wide<*T> { var v: *T; var f: i64 = 0 }

fn <T> f_wide(t: T, q: i32) {
    var x = Wide<T> { v: t, f: q as i64 + 1 }
    println(f"wide {x.f}")
}

struct <T> If { var v: T; var f: i32 = 0 }
struct <T> If<*T> { var v: *T; var f: i32 = 0 }

fn <T> f_if(t: T, q: i32) {
    var x = If<T> { v: t, f: if (q > 7) => (say(1)) else => say(2) }
    println(f"if {x.f}")
}

struct <T> Match { var v: T; var f: i32 = 0 }
struct <T> Match<*T> { var v: *T; var f: i32 = 0 }

fn <T> f_match(t: T, q: i32) {
    var x = Match<T> { v: t, f: match q { case 5 => say(1) default => say(2) } }
    println(f"match {x.f}")
}

struct <T> Temp { var v: T; var f: i32 = 0 }
struct <T> Temp<*T> { var v: *T; var f: i32 = 0 }

fn <T> f_temp(t: T, q: i32) {
    var x = Temp<T> { v: t, f: Buf(q).size() }
    println(f"temp {x.f}")
}

struct <T> Len { var v: T; var f: i32 = 0 }
struct <T> Len<*T> { var v: *T; var f: i32 = 0 }

fn <T> f_len(t: T, q: i32) {
    var x = Len<T> { v: t, f: len(f"n{q}") }
    println(f"len {x.f}")
}

struct <T> Between { var v: T; var b: i32 = say(2); var k: i32 = 0 }
struct <T> Between<*T> { var v: *T; var b: i32 = say(3); var k: i32 = 0 }

fn <T> f_between(t: T, q: i32) {
    var x = Between<T> { v: t, k: Buf(q).size() }
    println(f"between {x.b} {x.k}")
}

struct <T> Maybe { var v: T; var r: *T? = &null }
struct <T> Maybe<*T> { var v: *T; var r: **T? = &null }
fn <T> same(p: *T) -> *T {
    return p
}

fn <T> f_maybe(t: T) {
    var u: T = t
    var x    = Maybe<T> { v: t, r: same(&u) }
    println(f"maybe {x.r == &null}")
}

struct <T> Ref { var v: T; var r: *T }
struct <T> Ref<*T> { var v: *T; var r: **T }

fn <T> f_ref(t: T) {
    var u: T = t
    var x    = Ref<T> { v: t, r: &u }
    println(f"ref {x.r == &u}")
}

struct <T> Node { var v: T; var next: *Node<T>? = &null }
struct <T> Node<*T> { var v: *T; var next: *Node<*T>? = &null }
fn <T> last(p: *Node<T>) -> *Node<T>? {
    return p->next
}

fn <T> f_node(t: T) {
    var a = Node<T> { v: t }
    var x = Node<T> { v: t, next: last(&a) }
    println(f"node {x.next == &null}")
}

fn <T> all(t: T) {
    f_vec(t, 5)
    f_call(t, 5)
    f_clo(t, 5)
    f_opt(t, 5)
    f_str(t, 5)
    f_tup(t, 5)
    f_nest(t, 5)
    f_adt(t, 5)
    f_wide(t, 5)
    f_if(t, 5)
    f_match(t, 5)
    f_temp(t, 5)
    f_len(t, 5)
    f_between(t, 5)
    f_maybe(t)
    f_ref(t)
    f_node(t)
}

fn main() -> i32 {
    var y: i32 = 3
    println("aggregate")
    all(1)
    println("unset")
    all(&y)
    return 0
}

// OUT:      aggregate
// OUT-NEXT: vec 2
// OUT-NEXT: say 5
// OUT-NEXT: call 5
// OUT-NEXT: clo 6
// OUT-NEXT: opt false
// OUT-NEXT: str s5
// OUT-NEXT: say 5
// OUT-NEXT: tup 5
// OUT-NEXT: say 5
// OUT-NEXT: nest 5
// OUT-NEXT: say 5
// OUT-NEXT: adt 5
// OUT-NEXT: wide 6
// OUT-NEXT: say 2
// OUT-NEXT: if 2
// OUT-NEXT: say 1
// OUT-NEXT: match 1
// OUT-NEXT: drop 5
// OUT-NEXT: temp 5
// OUT-NEXT: len 2
// OUT-NEXT: say 2
// OUT-NEXT: drop 5
// OUT-NEXT: between 2 5
// OUT-NEXT: maybe false
// OUT-NEXT: ref true
// OUT-NEXT: node true
// OUT-NEXT: unset
// OUT-NEXT: vec 2
// OUT-NEXT: say 5
// OUT-NEXT: call 5
// OUT-NEXT: clo 6
// OUT-NEXT: opt false
// OUT-NEXT: str s5
// OUT-NEXT: say 5
// OUT-NEXT: tup 5
// OUT-NEXT: say 5
// OUT-NEXT: nest 5
// OUT-NEXT: say 5
// OUT-NEXT: adt 5
// OUT-NEXT: wide 6
// OUT-NEXT: say 2
// OUT-NEXT: if 2
// OUT-NEXT: say 1
// OUT-NEXT: match 1
// OUT-NEXT: drop 5
// OUT-NEXT: temp 5
// OUT-NEXT: len 2
// OUT-NEXT: say 3
// OUT-NEXT: drop 5
// OUT-NEXT: between 3 5
// OUT-NEXT: maybe false
// OUT-NEXT: ref true
// OUT-NEXT: node true

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --input-file=%t.out
