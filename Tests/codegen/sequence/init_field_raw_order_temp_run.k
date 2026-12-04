// Borrowed temporaries built in the order written. An initializer with a
// field that can be neither copied nor moved, and a field written after it
// but declared before it, has no value built whole that keeps the written
// order. Where the value is only borrowed (passed to a `const` parameter,
// the object a method is called on, the record a field is read from) it is
// built field by field in storage of its own, each field in place, as
// written, and it lives to the end of the statement, as any temporary
// does: it is destroyed after the call that borrows it returns and before
// `end` prints. A field value that leaves the function mid-build destroys
// exactly the fields built by then, the last built first. `made` and
// `gone` count constructions and destructions, `live` the values that
// still own something.

import std::io::println

var live: i32 = 0
var made: i32 = 0
var gone: i32 = 0

class Cnt {
    pub var id: i32 = 0
    fn Cnt(self) { }
    fn Cnt(self, id: i32) { self.id = id; live += 1; made += 1; println(f"Cnt {id}") }
    @copy fn Cnt(self, const other: Self) = delete
    @move fn Cnt(self, other: Self) = delete
    fn op finally(self) {
        if self.id > 0 { live -= 1; gone += 1; println(f"~Cnt {self.id}") }
        self.id = 0
    }
}

struct Oops { var code: i32 }

fn may(at: i32, here: i32) panic(Oops) -> i32 {
    println(f"may {here}")
    if at == here { panic Oops { code: here } }
    return here
}

fn say(x: i32) -> i32 {
    println(f"say {x}")
    return x
}

// Declared n, p, q; every initializer below writes q, p, n.
struct Two { var n: i32; var p: Cnt; var q: Cnt }

extend Two {
    fn sum(self) -> i32 {
        println("sum")
        return self.n + self.p.id + self.q.id
    }
}

fn show(const t: Two) -> i32 {
    println("show")
    return t.n + t.p.id + t.q.id
}

fn pair(const a: Two, const b: Two) -> i32 {
    println("pair")
    return a.n + b.n
}

fn check(const t: Two) panic(Oops) -> i32 {
    println("check")
    if t.n == 9 { panic Oops { code: 9 } }
    return t.n
}

fn argument() -> i32 {
    var r = show(Two { q: Cnt(say(1)), p: Cnt(say(2)), n: say(3) })
    println("end")
    return r
}

fn receiver() -> i32 {
    var r = Two { q: Cnt(say(1)), p: Cnt(say(2)), n: say(3) }.sum()
    println("end")
    return r
}

fn field() -> i32 {
    var r = Two { q: Cnt(say(1)), p: Cnt(say(2)), n: say(3) }.n
    println("end")
    return r
}

// Two in one call: built as written, destroyed the last built first.
fn two() -> i32 {
    var r = pair(Two { q: Cnt(say(1)), p: Cnt(say(2)), n: say(3) }, Two { q: Cnt(say(4)), p: Cnt(say(5)), n: say(6) })
    println("end")
    return r
}

// A loop's condition builds one each time it runs.
fn looped() -> i32 {
    var i = 0
    while show(Two { q: Cnt(say(1)), p: Cnt(say(2)), n: i }) < 5 {
        i += 2
    }

    println("end")
    return i
}

// An `else if` condition: built only when it runs, gone before its branch.
fn chosen(k: i32) -> i32 {
    if k == 0 {
        println("zero")
    } else if show(Two { q: Cnt(say(1)), p: Cnt(say(2)), n: k }) > 4 {
        println("big")
    }

    println("end")
    return k
}

fn leave(at: i32) panic(Oops) -> i32 {
    var r = show(Two { q: Cnt(may(at, 1)), p: Cnt(may(at, 2)), n: may(at, 3) })
    println("end")
    return r
}

// The call that borrows it leaves: it is destroyed on the way out.
fn under(n: i32) panic(Oops) -> i32 {
    var r = check(Two { q: Cnt(say(1)), p: Cnt(say(2)), n: n })
    println("end")
    return r
}

var fails: i32 = 0

fn report(const name: string, r: i32) {
    println(f"{name}: {r} made {made} gone {gone} live {live}")
    if live != 0 || made != gone {
        fails += 1
    }

    made = 0
    gone = 0
    live = 0
}

fn main() -> i32 {
    report("argument", argument())
    report("receiver", receiver())
    report("field", field())
    report("two", two())
    report("looped", looped())
    report("chosen 0", chosen(0))
    report("chosen 2", chosen(2))
    for var at = 0; at <= 3; at += 1 {
        var r = 0
        try { r = leave(at) } catch e: Oops { r = -e.code }
        report(f"leave {at}", r)
    }

    var r = 0
    try { r = under(3) } catch e: Oops { r = -e.code }
    report("under 3", r)
    try { r = under(9) } catch e: Oops { r = -e.code }
    report("under 9", r)
    println(f"fails {fails}")
    return fails
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d %t.o2.d
// RUN: rm -f %t.exe %t.o2.exe %t.out %t.o2.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --input-file=%t.out
// RUN: %kairo %s -O2 -o %t.o2.exe --cache-dir %t.o2.d
// RUN: %t.o2.exe > %t.o2.out
// RUN: %FileCheck %s --check-prefix=OUT --input-file=%t.o2.out
//
// A `const` argument: whole while the callee runs, destroyed with the
// statement, its fields in reverse declaration order.
// OUT:      say 1
// OUT-NEXT: Cnt 1
// OUT-NEXT: say 2
// OUT-NEXT: Cnt 2
// OUT-NEXT: say 3
// OUT-NEXT: show
// OUT-NEXT: ~Cnt 1
// OUT-NEXT: ~Cnt 2
// OUT-NEXT: end
// OUT-NEXT: argument: 6 made 2 gone 2 live 0
// OUT-NEXT: say 1
// OUT-NEXT: Cnt 1
// OUT-NEXT: say 2
// OUT-NEXT: Cnt 2
// OUT-NEXT: say 3
// OUT-NEXT: sum
// OUT-NEXT: ~Cnt 1
// OUT-NEXT: ~Cnt 2
// OUT-NEXT: end
// OUT-NEXT: receiver: 6 made 2 gone 2 live 0
// OUT-NEXT: say 1
// OUT-NEXT: Cnt 1
// OUT-NEXT: say 2
// OUT-NEXT: Cnt 2
// OUT-NEXT: say 3
// OUT-NEXT: ~Cnt 1
// OUT-NEXT: ~Cnt 2
// OUT-NEXT: end
// OUT-NEXT: field: 3 made 2 gone 2 live 0
// OUT-NEXT: say 1
// OUT-NEXT: Cnt 1
// OUT-NEXT: say 2
// OUT-NEXT: Cnt 2
// OUT-NEXT: say 3
// OUT-NEXT: say 4
// OUT-NEXT: Cnt 4
// OUT-NEXT: say 5
// OUT-NEXT: Cnt 5
// OUT-NEXT: say 6
// OUT-NEXT: pair
// OUT-NEXT: ~Cnt 4
// OUT-NEXT: ~Cnt 5
// OUT-NEXT: ~Cnt 1
// OUT-NEXT: ~Cnt 2
// OUT-NEXT: end
// OUT-NEXT: two: 9 made 4 gone 4 live 0
// OUT-NEXT: say 1
// OUT-NEXT: Cnt 1
// OUT-NEXT: say 2
// OUT-NEXT: Cnt 2
// OUT-NEXT: show
// OUT-NEXT: ~Cnt 1
// OUT-NEXT: ~Cnt 2
// OUT-NEXT: say 1
// OUT-NEXT: Cnt 1
// OUT-NEXT: say 2
// OUT-NEXT: Cnt 2
// OUT-NEXT: show
// OUT-NEXT: ~Cnt 1
// OUT-NEXT: ~Cnt 2
// OUT-NEXT: end
// OUT-NEXT: looped: 2 made 4 gone 4 live 0
// OUT-NEXT: zero
// OUT-NEXT: end
// OUT-NEXT: chosen 0: 0 made 0 gone 0 live 0
// OUT-NEXT: say 1
// OUT-NEXT: Cnt 1
// OUT-NEXT: say 2
// OUT-NEXT: Cnt 2
// OUT-NEXT: show
// OUT-NEXT: ~Cnt 1
// OUT-NEXT: ~Cnt 2
// OUT-NEXT: big
// OUT-NEXT: end
// OUT-NEXT: chosen 2: 2 made 2 gone 2 live 0
//
// Nothing leaves; then the first, the middle and the last written field.
// OUT-NEXT: may 1
// OUT-NEXT: Cnt 1
// OUT-NEXT: may 2
// OUT-NEXT: Cnt 2
// OUT-NEXT: may 3
// OUT-NEXT: show
// OUT-NEXT: ~Cnt 1
// OUT-NEXT: ~Cnt 2
// OUT-NEXT: end
// OUT-NEXT: leave 0: 6 made 2 gone 2 live 0
// OUT-NEXT: may 1
// OUT-NEXT: leave 1: -1 made 0 gone 0 live 0
// OUT-NEXT: may 1
// OUT-NEXT: Cnt 1
// OUT-NEXT: may 2
// OUT-NEXT: ~Cnt 1
// OUT-NEXT: leave 2: -2 made 1 gone 1 live 0
// OUT-NEXT: may 1
// OUT-NEXT: Cnt 1
// OUT-NEXT: may 2
// OUT-NEXT: Cnt 2
// OUT-NEXT: may 3
// OUT-NEXT: ~Cnt 2
// OUT-NEXT: ~Cnt 1
// OUT-NEXT: leave 3: -3 made 2 gone 2 live 0
//
// OUT-NEXT: say 1
// OUT-NEXT: Cnt 1
// OUT-NEXT: say 2
// OUT-NEXT: Cnt 2
// OUT-NEXT: check
// OUT-NEXT: ~Cnt 1
// OUT-NEXT: ~Cnt 2
// OUT-NEXT: end
// OUT-NEXT: under 3: 3 made 2 gone 2 live 0
// OUT-NEXT: say 1
// OUT-NEXT: Cnt 1
// OUT-NEXT: say 2
// OUT-NEXT: Cnt 2
// OUT-NEXT: check
// OUT-NEXT: ~Cnt 1
// OUT-NEXT: ~Cnt 2
// OUT-NEXT: under 9: -9 made 2 gone 2 live 0
// OUT-NEXT: fails 0
