// XFAIL: *
// A runtime array of a zero-sized element has no storage: no fit check, no
// stack, no heap. It is its length; its size is 0, every element has one
// address, an index is still checked, and an element with a constructor and
// a destructor gets n of each. Waits on the zero-sized layout (an empty
// struct of 0 bytes, `void` as an element type), which this tree does not
// have yet: an empty struct is 1 byte and `[void; n]` does not compile.

import std::io

var built: i64 = 0
var gone: i64 = 0

@no_inline
fn len_of(x: usize) -> usize {
    return x
}

struct Empty { }

struct Mark {
    fn Mark(self) {
        built += 1
    }

    fn op finally(self) {
        gone += 1
    }
}

fn marks(n: usize) -> usize {
    var m: [Mark; n]
    return sizeof m
}

fn huge(n: usize) -> usize {
    var e: [Empty; n]
    e[n - 1] = Empty()
    return e.size()
}

fn main() -> i32 {
    var n = len_of(1000000)
    var v: [void; n]
    io::println(f"void {v.size()} {sizeof v}")
    io::println(f"huge {huge(len_of(1) << 40)}")
    var sz = marks(len_of(3))
    io::println(f"marks {sz} built {built} gone {gone}")
    var z: [Mark; len_of(4)]
    io::println(f"same {&z[0] == &z[3]}")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s %S/runtime_stack_hook.c -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      void 1000000 0
// CHECK-NEXT: huge 1099511627776
// CHECK-NEXT: marks 0 built 3 gone 3
// CHECK-NEXT: same true
