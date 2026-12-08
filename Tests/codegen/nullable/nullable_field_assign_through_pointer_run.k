// `p->f = x` and `p->f = null` where `f` is a nullable field and `p` is a
// pointer to the owner: a record, a class and a generic class field. The
// stored value reads back and null clears it.

struct P { var s: string }
class D { var fs: P?; var tag: i32; var n: i32?; var t: string? }
class <T> G { var v: T? }

fn set(p: *D, x: P) { p->fs = x }
fn clear(p: *D) { p->fs = null }
fn seti(p: *D, v: i32) { p->n = v; p->t = "hi" }
fn <T> gen(p: *G<T>, x: T) { p->v = x }

fn main() -> i32 {
    var d: D = D{ fs: null, tag: 1, n: null, t: null }
    set(&d, P{ s: "x" })
    if !(d.fs?) { return 1 }
    clear(&d)
    if d.fs? { return 2 }
    seti(&d, 5)
    if !(d.n?) { return 3 }
    var g: G<i32> = G<i32>{ v: null }
    gen(&g, 7)
    if !(g.v?) { return 4 }
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe
