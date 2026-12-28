// Each kind of payload that costs nothing to copy keeps the value its arm's guard
// was given: a slice, a pointer, a raw function pointer, a char, a bool, a float.
// An enum of one variant without a payload has no byte that could change.
import std::io::println

enum One { Only }

enum Kind {
    A { s: [const i32;] },
    B { p: *const i64 },
    C { f: unsafe fn(i64) -> i64 },
    D { c: char },
    E { b: bool },
    F { d: f64 },
    G { o: One },
    H { w: string },
    I { m: One? },
}

class Job {
    pub var kind: Kind

    fn Job(self) {
        self.kind = Kind::E { b: false }
    }

    fn over(self) -> bool {
        self.kind = Kind::H { w: "something else, on the heap, long" }
        return true
    }
}

fn twice(n: i64) -> i64 {
    return n * 2
}

fn run(@inout j: Job) -> i64 {
    match j.kind {
        case .A(const s) where j.over() { return s[1] }
        case .B(const p) where j.over() { return *p }
        case .C(const f) where j.over() { return f(21) }
        case .D(const c) where j.over() { return if (c == 'x') => 4 else => -4 }
        case .E(const b) where j.over() { return if (b) => 5 else => -5 }
        case .F(const d) where j.over() { return d as i64 }
        case .G(const o) where j.over() { return if (o == One::Only) => 7 else => -7 }
        case .I(const m) where j.over() { return if m? => 8 else => -8 }
        default {
            return -1
        }
    }
}

fn changed_in_the_arm(@inout j: Job) -> bool {
    match j.kind {
        case .G(const o) {
            j.over()
            return o == One::Only
        } case .I(const m) {
            j.over()
            return m?
        }
        default { return false }
    }
}

fn main() -> i32 {
    var j         = Job()
    var xs: [i32] = [1, 2, 3]
    var n:  i64   = 3
    j.kind = Kind::A { s: xs[..] }
    var a = run(&j)
    j.kind = Kind::B { p: const &n }
    var b = run(&j)
    j.kind = Kind::C { f: twice }
    var c = run(&j)
    j.kind = Kind::D { c: 'x' }
    var d = run(&j)
    j.kind = Kind::E { b: true }
    var e = run(&j)
    j.kind = Kind::F { d: 6.5 }
    var f = run(&j)
    j.kind = Kind::G { o: One::Only }
    var g = run(&j)
    j.kind = Kind::I { m: One::Only }
    println(f"{a} {b} {c} {d} {e} {f} {g} {run(&j)}")
    j.kind = Kind::G { o: One::Only }
    var h = changed_in_the_arm(&j)
    j.kind = Kind::I { m: One::Only }
    println(f"{h} {changed_in_the_arm(&j)}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -O0 -o %t.exe --cache-dir %t.d/o0
// RUN: %t.exe | %FileCheck %s --check-prefix=OUT
// RUN: rm -f %t.exe
// RUN: %kairo %s -O2 -o %t.exe --cache-dir %t.d/o2
// RUN: %t.exe | %FileCheck %s --check-prefix=OUT
//      OUT: 2 3 42 4 5 6 7 8
// OUT-NEXT: true true
