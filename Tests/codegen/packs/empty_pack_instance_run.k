// An all-pack type is named with an empty pack as `Seq<>`, in a type and in
// an expression: a struct literal, a constructor call, a static call, a
// nested argument and an alias. `Seq<>` is the same type as the `Seq`
// a type position names. A generic alias over the pack applies to `<>` and
// to no list at all, and a static call through a plain alias of the type
// names the empty instance too.

struct <...T> Seq { pub var n: i32 }

class <...T> Counter {
    pub var n: i32
    fn Counter(self) { self.n = 4 }
    static fn make() -> i32 { return 5 }
}

struct <T> Box { pub var v: T }

type <...T> Alias = Seq<T...>
type Empty = Seq<>
type CE = Counter

fn take(s: Seq<>) -> i32 { return s.n }
fn plain(s: Seq) -> i32 { return s.n }
fn conv(a: Alias) -> i32 { return a.n }

fn main() -> i32 {
    var s: Seq<> = Seq<>{ n: 1 }
    var c = Counter<>()
    var b = Box<Seq<>>{ v: Seq<>{ n: 2 } }
    var e: Empty = s
    var a: Alias<> = Seq<>{ n: 3 }
    var w = Counter<>::make() + CE::make()   // 5 + 5
    return take(s) + plain(e) + c.n + b.v.n + a.n + w + conv(s)   // 1 + 1 + 4 + 2 + 3 + 10 + 1 = 22
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe; test $? -eq 22
