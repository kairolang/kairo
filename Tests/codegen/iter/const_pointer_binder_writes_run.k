// `const` on a pointer loop binder stops reseating it; it does not make the
// pointee const. What the iterable yields decides that: over a generator
// that yields `*T` (a call of a `-> yield *T` function, a map's
// `values_mut()`), a mutable fixed array or a mutable slice, a write through
// a `for const *x` binder lands in the element, a mutating method included.
// Over a type's own `op in`, `for const *x` takes `op in (const self)`, so a
// vector's element is read-only there (sema/check/for_in_const_receiver.k).

import std::io

class Cell {
    pub var v: i32 = 0

    pub fn bump(self) {
        self.v += 100
    }
}

fn <T> each(xs: *[T]) -> yield *T {
    for *c in *xs {
        yield c
    }
}

fn cells(xs: *[Cell]) -> yield *Cell {
    for *c in *xs {
        yield c
    }
}

fn check(ok: bool, what: string) -> i32 {
    if ok {
        return 0
    }

    io::println(f"FAIL: {what}")
    return 1
}

fn main() -> i32 {
    var bad = 0

    var cs: [Cell] = [Cell { v: 1 }, Cell { v: 2 }]
    for const *c in cells(&cs) {
        c->v += 10
    }

    bad += check(cs[0].v == 11 && cs[1].v == 12, "generator yielding *Cell")

    for const *c in each(&cs) {
        c->bump()
    }

    bad += check(
        cs[0].v == 111 && cs[1].v == 112,
        "generic generator, mutating method",
    )

    var m: {i32: Cell} = {}
    m[1] = Cell { v: 5 }
    m[2] = Cell { v: 6 }
    for const *v in m.values_mut() {
        v->v += 1
    }

    bad += check(m[1].v == 6 && m[2].v == 7, "map values_mut")

    var arr: [i32; 3] = [1, 2, 3]
    for const *x in arr {
        *x = 7
    }

    bad += check(arr[0] == 7 && arr[1] == 7 && arr[2] == 7, "fixed array")

    var xs: [i32] = [1, 2, 3]
    var s         = xs[0..2]
    for const *x in s {
        *x = 50
    }

    bad += check(xs[0] == 50 && xs[1] == 50 && xs[2] == 3, "slice")

    if bad == 0 {
        io::println("ok")
    }

    return bad
}

// --- lit wiring ---
// RUN: rm -rf %t.d %t.e
// RUN: rm -f %t.exe %t.o2.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// RUN: %kairo %s -O2 -o %t.o2.exe --cache-dir %t.e
// RUN: %t.o2.exe | %FileCheck %s
// CHECK: ok
