// A `::` path as a generic value argument names the eval constant, C++
// constexpr member or enumerator it ends in, through a record, an alias, or
// a generic record's instance, written bare or in parentheses, in a type
// and as a call's argument list.
ffi "c++" import "sizes.h"

class <eval N: usize> Arr {
    var data: [i32; N]
    fn len(const self) -> usize { return N }
}

struct Plain {
    pub eval K: usize = 3
}

class Grid {
    pub eval W: usize = 5
}

class <T> Box {
    pub eval K: usize = 7
    pub eval S: usize = sizeof(T)
}

type B8 = Box<i64>

fn main() -> i32 {
    var a: Arr<Plain::K> = Arr<Plain::K>()
    var b: Arr<(Grid::W)> = Arr<(Grid::W)>()
    var c: Arr<Box<i16>::K> = Arr<(Box<i16>::K)>()
    var d = Arr<Box<i32>::S>()
    var e = Arr<B8::S>()
    var f: Arr<Sizes::K> = Arr<Sizes::K>()
    var g = Arr<Sizes::E>()
    // one value is one instance, however it is written
    var h: Arr<3> = a
    var t = a.len() * 1000000 + b.len() * 100000 + c.len() * 10000
    t += d.len() * 1000 + e.len() * 100 + f.len() * 10 + g.len()
    return if (t == 3574842 && h.len() == 3) => 0 else => 1
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
// DIAG-NOT: error
