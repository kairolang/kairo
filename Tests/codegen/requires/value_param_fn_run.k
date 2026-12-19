// A `requires` over a value parameter on a generic function, on a member of
// a generic class and between overloads is decided at the call. A clause that
// holds costs nothing at run time; overloads told apart only by such a clause
// pick the one that holds, for a value written and for one deduced from an
// array length.

fn <eval N: i32> big() -> i32 requires N > 2 {
    return N
}

fn <eval N: usize> wide(const a: [i32; N]) -> i32 requires N > 2 {
    return N as i32
}

fn <T, eval N: i32> pick(const x: T) -> i32 requires N > 2 {
    return 1
}

fn <T, eval N: i32> pick(const x: T) -> i32 requires N <= 2 {
    return 2
}

fn <eval N: usize> len(const a: [i32; N]) -> i32 requires N > 2 {
    return 10
}

fn <eval N: usize> len(const a: [i32; N]) -> i32 requires N <= 2 {
    return 20
}

class <eval N: i32> Box {
    pub fn Box(self) { }
    pub fn n(const self) -> i32 {
        return N
    }

    pub fn big(const self) -> i32 requires N > 2 {
        return N
    }
}

fn main() -> i32 {
    var a:   [i32; 2] = [1, 2]
    var b:   [i32; 4] = [1, 2, 3, 4]
    var held          = Box<3>()
    var open          = Box<1>()
    var ok = big<3>() == 3 && wide(b) == 4 && held.big() == 3 && open.n() == 1
    ok = ok && pick<i32, 1>(5) == 2 && pick<i32, 3>(5) == 1
    ok = ok && len(a) == 20 && len(b) == 10
    return if (ok) => 0 else => 1
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
// DIAG-NOT: error
