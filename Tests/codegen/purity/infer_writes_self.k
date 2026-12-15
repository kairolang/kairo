// -finfer-purity: a function that writes its `self` or an `@inout` parameter
// writes its caller's memory, so it is neither pure nor const. `bump` is
// called twice; at -O2 a pure verdict lets clang merge the two calls.
// A function with no result gets no purity attribute at all (clang ignores
// it and warns C452W).

extend i32 {
    @no_inline fn bump(self) -> i32 {
        self += 1
        return self
    }

    @no_inline fn twice(self) -> i32 {
        self = self * 2
        return self
    }
}

@no_inline fn step(@inout x: i32) -> i32 {
    x += 1
    return x
}

@no_inline fn nothing(x: i32) -> void { }
@no_inline fn nothing_too() -> void { }

fn main() -> i32 {
    var n: i32 = 1
    var a      = n.bump()
    var b      = n.bump()
    if a != 2 || b != 3 || n != 3 {
        return 1
    }

    var m: i32 = 2
    a = m.twice()
    b = m.twice()
    if a != 4 || b != 8 || m != 8 {
        return 2
    }

    var k: i32 = 1
    a = step(&k)
    b = step(&k)
    if a != 2 || b != 3 || k != 3 {
        return 3
    }

    nothing(1)
    nothing_too()
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s -finfer-purity --print-ir-no-deps 2>&1 || true; } | %FileCheck %s --check-prefix=NEG
// NEG-NOT: (({{pure|const}})) {{.*}}bump(
// NEG-NOT: (({{pure|const}})) {{.*}}twice(
// NEG-NOT: (({{pure|const}})) {{.*}}step(
// NEG-NOT: (({{pure|const}})) void

// RUN: rm -rf %t.d %t.exe
// RUN: { %kairo %s -finfer-purity -O2 -o %t.exe --cache-dir %t.d/run 2>&1 || true; } | %FileCheck %s --check-prefix=WARN --allow-empty
// WARN-NOT: C452W
// RUN: %t.exe
