// A place that is read more than once by what an expression is lowered to is
// read by one load all the same, when it is atomic: the test and the value of
// a `??`, of a `?->` and of an `unwrap!`, a `?->` through an atomic in the
// middle of a path, and the tests, the binder and the guard of a `match` on a
// field.

import std::io::println

struct S {
    var v:    i64     = 7
    var nick: string? = null
}

struct H {
    var p: atomic *S? = null
}

struct P {
    var a: atomic i64 = 3
    var b: i64        = 2
}

enum E {
    One { p: P },
    None,
}

@no_inline
fn or_else(h: *H, other: *S) -> *S {
    return h->p ?? other
}

@no_inline
fn through(h: *H) -> i64 {
    return h->p?->v ?? 1
}

@no_inline
fn twice(h: *H?) -> i64 {
    return h?->p?->v ?? 2
}

@no_inline
fn at_end(p: *P?) -> i64 {
    return p?->a ?? 4
}

@no_inline
fn nick_size(h: *H) -> usize {
    return (h->p?->nick?.copy() ?? "").size()
}

@no_inline
fn opened(pp: *(atomic *S?)) -> *S {
    return unwrap!(*pp)
}

@no_inline
fn tested(p: *P) -> i64 {
    match *p {
        case P(1..5, var b) {
            return b
        } case P(7, var b) {
            return b + 1
        } case P(var a, var b) where a > 20 {
            return a
        } case P(var a, var b) {
            return a + a + b
        }
    }
}

@no_inline
fn in_payload(e: *E) -> i64 {
    match *e {
        case .One(P(1..5, var b)) {
            return b
        } case .One(P(var a, _)) {
            return a + a
        } case .None {
            return 0
        }
    }
}

fn main() -> i32 {
    var s = S()
    var t = S { v: 9 }
    var h = H()
    println(
        f"{or_else(&h, &t)->v} {through(&h)} {twice(&h)} {twice(null)} {nick_size(&h)}",
    )

    h.p = &s
    println(
        f"{or_else(&h, &t)->v} {through(&h)} {twice(&h)} {nick_size(&h)} {opened(&h.p)->v}",
    )

    var p = P()
    var x = tested(&p)
    p.a = 7
    var y = tested(&p)
    p.a = 10
    var z = tested(&p)
    p.a = 30
    println(f"{x} {y} {z} {tested(&p)}")
    println(f"{at_end(&p)} {at_end(null)}")

    var e    = E::One { p: P() }
    var none = E::None
    println(f"{in_payload(&e)} {in_payload(&none)}")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK: 9 1 2 2 0
// CHECK-NEXT: 7 7 7 0 7
// CHECK-NEXT: 2 3 22 30
// CHECK-NEXT: 30 4
// CHECK-NEXT: 2 0
//
// RUN: rm -rf %t.ir
// RUN: %kairo %s --emit=llvm-ir -O1 --cache-dir %t.ir
// RUN: %FileCheck %s --check-prefix=IR < %t.ir/reads_once.ll
// IR-LABEL: define {{.*}}@_ZN10reads_once7or_else
// IR-COUNT-1: load atomic {{.*}} seq_cst
// IR-NOT: load atomic
// IR-LABEL: define {{.*}}@_ZN10reads_once7through
// IR-COUNT-1: load atomic {{.*}} seq_cst
// IR-NOT: load atomic
// IR-LABEL: define {{.*}}@_ZN10reads_once5twice
// IR-COUNT-1: load atomic {{.*}} seq_cst
// IR-NOT: load atomic
// IR-LABEL: define {{.*}}@_ZN10reads_once6at_end
// IR-COUNT-1: load atomic {{.*}} seq_cst
// IR-NOT: load atomic
// IR-LABEL: define {{.*}}@_ZN10reads_once9nick_size
// IR-COUNT-1: load atomic {{.*}} seq_cst
// IR-NOT: load atomic
// IR-LABEL: define {{.*}}@_ZN10reads_once6opened
// IR-COUNT-1: load atomic {{.*}} seq_cst
// IR-NOT: load atomic
// IR-LABEL: define {{.*}}@_ZN10reads_once6tested
// IR-COUNT-1: load atomic {{.*}} seq_cst
// IR-NOT: load atomic
// IR-LABEL: define {{.*}}@_ZN10reads_once10in_payload
// IR-COUNT-1: load atomic {{.*}} seq_cst
// IR-NOT: load atomic
// IR-LABEL: define {{.*}}@_ZN10reads_once4main
