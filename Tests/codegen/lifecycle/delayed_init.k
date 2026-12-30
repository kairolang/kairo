// Delayed initialization at run time: a local declared without an
// initializer whose type has no default holds no object until a whole
// assignment builds it in place. Its storage starts empty, so nothing is
// built at the declaration and nothing is destroyed for it on a path that
// never assigned it: an early return, a branch not taken, a panic between
// the declaration and the assignment. Assigned on one path only, the end
// of its scope destroys it only where it was built. An assignment reached
// with the object maybe there (a loop) destroys what is there, then
// builds. Each object below is built once and destroyed once.
// A local with an initializer keeps plain storage.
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
        if self.id != 0 {
            println(f"~Res {self.id}")
        }
    }
}

enum Shape { Circle { r: i32 }, Dot }

fn may(x: i32) panic -> i32 {
    if x > 0 { panic "boom" }
    return x
}

fn both(c: bool) {
    var r: Res
    if c { r = Res(1) } else { r = Res(2) }
    println(f"both {r.id}")
}

fn one_branch(c: bool) {
    var r: Res
    if c { r = Res(3) }
    println("one branch")
}

fn early(c: bool) {
    var r: Res
    if c {
        println("early")
        return
    }
    r = Res(4)
    println(f"late {r.id}")
}

fn in_loop() {
    var r: Res
    for var i: i32 = 0; i < 3; ++i {
        r = Res(10 + i)
    }
    println("loop done")
}

fn panics_between(x: i32) panic {
    var r: Res
    var v = may(x)
    r = Res(30 + v)
    println(f"built {r.id}")
}

fn caught(x: i32) {
    try {
        panics_between(x)
    } catch {
        println("caught")
    }
}

fn try_local(x: i32) {
    var r: Res
    try {
        r = Res(40 + may(x))
        println(f"try {r.id}")
    } catch {
        r = Res(49)
    }
    println(f"after {r.id}")
}

fn then_finally() {
    var r: Res
    r = Res(50)
    r.finally()
    println("ended")
}

fn flag(c: bool) -> i32 {
    var b: bool
    if c { b = true } else { b = false }
    if b { return 1 }
    return 2
}

fn shape(c: bool) -> i32 {
    var s: Shape
    if c { s = Shape::Circle { r: 7 } } else { s = Shape::Dot }
    var out = 0
    match s {
        case .Circle(var r) { out = r }
        case .Dot { out = 0 }
    }
    return out
}

fn plain() {
    var r = Res(60)
    println(f"plain {r.id}")
}

fn tail() {
    println("tail")
}

fn main() -> i32 {
    both(true)
    both(false)
    one_branch(true)
    one_branch(false)
    early(true)
    early(false)
    in_loop()
    caught(1)
    caught(0)
    try_local(0)
    try_local(1)
    then_finally()
    println(f"flag {flag(true)} {flag(false)}")
    println(f"shape {shape(true)} {shape(false)}")
    plain()
    tail()
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: error

// The storage starts empty and flagged, the first assignment builds in
// place, and a local with an initializer takes none of it.
// RUN: { %kairo %s --print-ir-no-deps 2>&1 || true; } | %FileCheck %s --check-prefix=CXX
// CXX-LABEL: void both(bool c) noexcept {
// CXX: ::__kairo_ulf<{{.*}}Res> __k_s_r
// CXX: ::new(static_cast<void *>(__builtin_addressof(__k_s_r.s.v)), ::__kairo_ulp {
// CXX-LABEL: void plain() noexcept {
// CXX-NOT: __kairo_ul
// CXX-LABEL: void tail() noexcept {

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --check-prefix=OUT --match-full-lines
// OUT:      Res 1
// OUT-NEXT: both 1
// OUT-NEXT: ~Res 1
// OUT-NEXT: Res 2
// OUT-NEXT: both 2
// OUT-NEXT: ~Res 2
// OUT-NEXT: Res 3
// OUT-NEXT: one branch
// OUT-NEXT: ~Res 3
// OUT-NEXT: one branch
// OUT-NEXT: early
// OUT-NEXT: Res 4
// OUT-NEXT: late 4
// OUT-NEXT: ~Res 4
// OUT-NEXT: Res 10
// OUT-NEXT: ~Res 10
// OUT-NEXT: Res 11
// OUT-NEXT: ~Res 11
// OUT-NEXT: Res 12
// OUT-NEXT: loop done
// OUT-NEXT: ~Res 12
// OUT-NEXT: caught
// OUT-NEXT: Res 30
// OUT-NEXT: built 30
// OUT-NEXT: ~Res 30
// OUT-NEXT: Res 40
// OUT-NEXT: try 40
// OUT-NEXT: after 40
// OUT-NEXT: ~Res 40
// OUT-NEXT: Res 49
// OUT-NEXT: after 49
// OUT-NEXT: ~Res 49
// OUT-NEXT: Res 50
// OUT-NEXT: ~Res 50
// OUT-NEXT: ended
// OUT-NEXT: flag 1 2
// OUT-NEXT: shape 7 0
// OUT-NEXT: Res 60
// OUT-NEXT: plain 60
// OUT-NEXT: ~Res 60
// OUT-NEXT: tail
// OUT-EMPTY:
