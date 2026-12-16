ffi "c++" import "inputs/copy_if.h"

pub class Mc {
    pub var v: i32
    pub fn Mc(self) = default

    @move
    pub fn Mc(self, other: Self) {
        self.v  = other.v
        other.v = 0
    }

    pub fn copy(const self) -> Mc {
        var r = Mc()
        r.v = self.v
        return r
    }
}

fn total(const m: Mc) -> i32 {
    var s: Shelf<Mc>
    return reads(m) + by_branch(m) + by_overload(m) + s.put(m)
}

fn only_typed(const m: Mc) -> i32 {
    var n: typeof(always_copies(m)) = 1
    return n
}

fn main() -> i32 {
    var m = Mc()
    m.v = 5
    return total(m) + only_typed(m) - 21
}

// --- lit wiring ---
// A borrowed value that cannot be copied, given to a C++ `const T&` whose
// body asks whether the type has a `copy` method and calls it: by a branch,
// by a constrained overload, by an allocator; and a call that does copy it,
// written in a `typeof`. No copy constructor is called, so neither type
// checking nor the build reports one, and the program runs.
// RUN: rm -rf %t.d && rm -f %t.exe
// RUN: %kairo %s --type-check-only 2>&1 | %FileCheck %s --allow-empty --implicit-check-not="error ["
// RUN: %kairo %s -o %t.exe --cache-dir %t.d 2>&1 | %FileCheck %s --allow-empty --implicit-check-not="error ["
// RUN: %t.exe
