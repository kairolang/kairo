// A local declared without an initializer whose type has no default, and
// that nothing in its scope assigns, never holds an object: nothing is
// built at its declaration and nothing is destroyed when its scope ends,
// on a fallthrough, an early return, a loop's iterations or a panic that
// leaves the scope. No storage is made for it, so its type may also be a
// fixed-size array of such records or a record that is only
// forward-declared. Each `Res` below that is built is destroyed once; the
// never-assigned ones print nothing.
import std::io::println

class Res {
    var id: i32 = 0
    fn Res(self, id: i32) {
        self.id = id
        println(f"Res {id}")
    }

    @move fn Res(self, other: Self) {
        self.id  = other.id
        other.id = 0
    }

    fn op finally(self) {
        println(f"~Res {self.id}")
    }
}

struct Fwd

fn may(x: i32) panic -> i32 {
    if x > 0 {
        panic "boom"
    }

    return x
}

fn never_built() {
    var never_res:  Res
    var never_arr:  [Res; 2]
    var never_fwd:  Fwd
    var never_flag: bool
    println("never built")
}

fn beside() {
    var never_side: Res
    var built           = Res(1)
    println(f"beside {built.id}")
}

fn early(c: bool) {
    var never_early: Res
    if c {
        println("early")
        return
    }

    println("late")
}

fn in_loop() {
    for var i: i32 = 0; i < 2; ++i {
        var never_loop: Res
        println(f"loop {i}")
    }
}

fn panics(x: i32) panic {
    var never_panic: Res
    var v                = may(x)
    println(f"no panic {v}")
}

fn caught(x: i32) {
    try {
        panics(x)
    } catch {
        println("caught")
    }
}

fn tail() {
    println("tail")
}

fn main() -> i32 {
    never_built()
    beside()
    early(true)
    early(false)
    in_loop()
    caught(1)
    caught(0)
    tail()
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: error

// No storage, no construction and no destruction is written for a local
// nothing assigns.
// RUN: { %kairo %s --print-ir-no-deps 2>&1 || true; } | %FileCheck %s --check-prefix=CXX
// CXX-LABEL: void never_built() noexcept {
// CXX-NOT: never_{{(res|arr|fwd|flag|side|early|loop|panic)}}
// CXX-LABEL: void beside() noexcept {
// CXX-NOT: never_{{(res|arr|fwd|flag|side|early|loop|panic)}}
// CXX-LABEL: void tail() noexcept {

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --check-prefix=OUT --match-full-lines
// OUT:      never built
// OUT-NEXT: Res 1
// OUT-NEXT: beside 1
// OUT-NEXT: ~Res 1
// OUT-NEXT: early
// OUT-NEXT: late
// OUT-NEXT: loop 0
// OUT-NEXT: loop 1
// OUT-NEXT: caught
// OUT-NEXT: no panic 0
// OUT-NEXT: tail
// OUT-NOT: {{.}}
