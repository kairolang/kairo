// An instance whose `requires` over a value parameter holds is the type it
// names: the clause costs nothing at run time, and the value parameter is
// the argument written, or the one the instance is named by.

class <eval N: i32> Gate requires (N > 2) {
    pub fn Gate(self) { }
    pub fn n(const self) -> i32 {
        return N
    }
}

class <T, eval N: usize> Sized requires N > 2 && sizeof T == 4 {
    pub fn Sized(self) { }
    pub fn n(const self) -> usize {
        return N
    }
}

eval LIMIT: i32 = 5

class <eval N: i32> Below requires N < LIMIT {
    pub fn Below(self) { }
    pub fn n(const self) -> i32 {
        return N
    }
}

class <eval N: i32> Spread requires N - 2 >= 0 {
    pub fn Spread(self) { }
    pub fn n(const self) -> i32 {
        return N
    }
}

fn main() -> i32 {
    var a = Gate<3>()
    var b = Sized<i32, 3>()
    var c = Below<4>()
    var d = Spread<2>()
    return if (a.n() == 3 && b.n() == 3 && c.n() == 4 && d.n() == 2) => 0 else => 1
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
// DIAG-NOT: error
