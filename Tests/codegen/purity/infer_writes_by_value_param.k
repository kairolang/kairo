// -finfer-purity: a by-value parameter of a class with a destructor is the
// caller's own object to the backend, and the caller runs the destructor after
// the call. A function that writes such a parameter writes memory its caller
// reads, so it carries no purity attribute: with one, -O2 took the destructor
// to see the value from before the call ("drop 10"). A written @pure is
// accepted, since the program passes a value, and is not passed on either.
// A plain record is copied, so writing one keeps the function const.
import std::io

class Box {
    pub var n: i32
    pub fn Box(self, n: i32) {
        self.n = n
    }

    @move fn Box(self, other: Self) = default
    fn op finally (self) {
        io::println(f"drop {self.n}")
    }
}

struct Plain { var n: i32 }

@no_inline fn bump(b: Box) -> i32 {
    b.n += 1
    return 7
}

@no_inline @pure fn bump_pure(b: Box) -> i32 {
    b.n = b.n + 1
    return 8
}

@no_inline fn peek(b: Box) -> i32 {
    return b.n
}

@no_inline fn bump_plain(b: Plain) -> i32 {
    b.n += 1
    return b.n
}

fn main() -> i32 {
    var b = Box(10)
    var r = bump(b)
    io::println(f"bump {r}")
    var c = Box(20)
    r = bump_pure(c)
    io::println(f"bump_pure {r}")
    var d = Box(30)
    io::println(f"peek {peek(d)}")
    var p = Plain { n: 40 }
    io::println(f"plain {bump_plain(p)} {p.n}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s -finfer-purity --print-ir-no-deps 2>&1 || true; } | %FileCheck %s --check-prefix=CXX --implicit-check-not="(({{pure|const}})) signed int bump("  --implicit-check-not="(({{pure|const}})) signed int bump_pure("
// CXX-DAG: ((pure)) signed int peek(
// CXX-DAG: ((const)) signed int bump_plain(

// REQUIRES: clang
// RUN: rm -rf %t.d %t.o0.exe %t.o2.exe
// RUN: %kairo %s -finfer-purity -O0 -o %t.o0.exe --cache-dir %t.d/o0
// RUN: %t.o0.exe | %FileCheck %s --check-prefix=OUT
// RUN: %kairo %s -finfer-purity -O2 -o %t.o2.exe --cache-dir %t.d/o2
// RUN: %t.o2.exe | %FileCheck %s --check-prefix=OUT
// OUT:      drop 11
// OUT-NEXT: bump 7
// OUT-NEXT: drop 21
// OUT-NEXT: bump_pure 8
// OUT-NEXT: drop 30
// OUT-NEXT: peek 30
// OUT-NEXT: plain 41 40
