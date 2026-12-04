// Delayed initialization of a tuple with no default: `(bool, i32)` and
// `(Res, i32)` (Res has no default constructor) have none, so a local of
// either holds no object until a whole assignment builds it. Assigned on
// every path, it reads what was assigned; assigned on one branch only, the
// end of its scope destroys its elements only where it was built. A
// generic instance holding such a tuple and a nested tuple are the same.
// Each Res below is built once and destroyed once.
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

class <T> Box { pub var v: T }

fn flag(c: bool) -> i32 {
    var t: (bool, i32)
    if c { t = (true, 1) } else { t = (false, 2) }
    if t.0 { return t.1 }
    return t.1 * 10
}

fn holds(c: bool) {
    var t: (Res, i32)
    if c { t = (Res(1), 5) } else { t = (Res(2), 6) }
    println(f"holds {t.0.id} {t.1}")
}

fn one_branch(c: bool) {
    var t: (Res, i32)
    if c { t = (Res(3), 7) }
    println("one branch")
}

fn boxed() -> i32 {
    var b: Box<(bool, i32)>
    b = Box<(bool, i32)>{ v: (true, 8) }
    var n: ((bool, i32), i32)
    n = ((false, 9), 10)
    if b.v.0 && !n.0.0 { return b.v.1 + n.0.1 + n.1 }
    return 0
}

fn main() -> i32 {
    println(f"flag {flag(true)} {flag(false)}")
    holds(true)
    holds(false)
    one_branch(true)
    one_branch(false)
    println(f"boxed {boxed()}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: error

// The storage starts empty and flagged, as for any local whose type has no
// default.
// RUN: { %kairo %s --print-ir-no-deps 2>&1 || true; } | %FileCheck %s --check-prefix=CXX
// CXX-LABEL: flag(bool c) noexcept {
// CXX: ::__kairo_ulf<{{.*}}> __k_s_t
// CXX-LABEL: holds(bool c) noexcept {
// CXX: ::__kairo_ulf<{{.*}}> __k_s_t

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --check-prefix=OUT --match-full-lines
// OUT:      flag 1 20
// OUT-NEXT: Res 1
// OUT-NEXT: holds 1 5
// OUT-NEXT: ~Res 1
// OUT-NEXT: Res 2
// OUT-NEXT: holds 2 6
// OUT-NEXT: ~Res 2
// OUT-NEXT: Res 3
// OUT-NEXT: one branch
// OUT-NEXT: ~Res 3
// OUT-NEXT: one branch
// OUT-NEXT: boxed 27
