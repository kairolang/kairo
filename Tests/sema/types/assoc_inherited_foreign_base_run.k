// An associated type found through another module's interface edge
// (`I::Target` of builtin::base::iter's `PointerItems derives Iterator`) is
// read off that module's resolved edge. Resolved again from this file, whose
// imports differ from base::iter's, `Iterator` on that edge is an unknown
// name, reported in base::iter itself.

import builtin::base::iter::*
import builtin::containers::slice::*

class Count {
    var at: *const i32
    var left: i32
}

extend Count impl Iterator {
    type Item = *const i32
    fn next(self) -> (*const i32)? {
        if self.left == 0 {
            return null
        }

        self.left -= 1
        return self.at
    }
}

extend Count impl PointerItems {
    type Target = i32
}

class <I impl Iterator> Pick requires I impl PointerItems && __builtin_is_integral<I::Target>() {
    var it: I
}

fn main() -> i32 {
    const seven: i32 = 7
    var p = Pick<Count> { it: Count { at: const &seven, left: 2 } }
    var n = 0
    for var k = 0; k < 2; ++k {
        n += *unwrap!(p.it.next())
    }

    return n - 14
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe 2>&1 | %FileCheck %s --allow-empty
// CHECK-NOT: error
// RUN: %t.exe
