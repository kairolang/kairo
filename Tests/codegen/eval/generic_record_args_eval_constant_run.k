// A generic record written with its generic arguments keeps compiling in
// an eval constant's value and in a generic value argument: as the value
// itself (`Box<i64>::sz()`), as an eval call's argument
// (`twice(Box<i16>::sz())`), and as a generic eval class's construction
// (`width(Pick<i64>(2))`).

class <T> Box {
    pub eval K: usize = sizeof(T)

    eval static fn sz() -> usize {
        return sizeof(T)
    }
}

class <T> Pick {
    pub var n: usize
    eval fn Pick(self, n: usize) {
        self.n = n
    }
}

class <eval N: usize> Arr {
    fn get(self) -> usize {
        return N
    }
}

eval fn twice(n: usize) -> usize {
    return n * 2
}

eval fn width(p: Pick<i64>) -> usize {
    return p.n * sizeof(i64)
}

eval G: usize = Box<i64>::sz()
eval H: usize = Box<i32>::K
eval J: usize = twice(Box<i16>::sz())
eval P: usize = width(Pick<i64>(2))

fn main() -> i32 {
    eval L: usize                      = Box<i8>::sz()
    var  a: Arr<Box<i64>::sz()>
    var  b: Arr<twice(Box<i32>::sz())>
    var  c: Arr<width(Pick<i64>(1))>
    var n = G + H + J + P + L + a.get() + b.get() + c.get()
    return (n as i32) - 57
    // 8 + 4 + 4 + 16 + 1 + 8 + 8 + 8 == 57
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe

// REQUIRES: clang
