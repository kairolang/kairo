// A runtime array's elements are destroyed in reverse index order at every
// scope exit (falling off the end, return, break), on the stack path and
// the heap path.

import std::io

@no_inline
fn len_of(x: usize) -> usize {
    return x
}

class Noisy {
    var id: i32 = 0
    fn op finally(self) {
        io::print(f"~{self.id} ")
    }
}

fn fill(n: usize, early: bool) {
    var a: [Noisy; n]
    for var i: usize = 0; i < a.size(); ++i {
        a[i].id = i as i32
    }

    if early {
        return
    }

    io::print("end ")
}

fn main() -> i32 {
    fill(len_of(3), false)
    io::println("")
    fill(len_of(3), true)
    io::println("")
    for var k: usize = 0; k < 2; ++k {
        var b: [Noisy; len_of(2)]
        b[1].id = 9
        if k == 1 {
            break
        }
    }

    io::println("")
    return 0
}

// --- lit wiring ---
// REQUIRES: host-linux
// RUN: rm -f %t.exe
// RUN: %kairo %s %S/runtime_stack_none.c -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// RUN: rm -f %t.exe
// RUN: %kairo %s %S/runtime_stack_hook.c -O2 -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      end ~2 ~1 ~0 
// CHECK-NEXT: ~2 ~1 ~0 
// CHECK-NEXT: ~9 ~0 ~9 ~0 
