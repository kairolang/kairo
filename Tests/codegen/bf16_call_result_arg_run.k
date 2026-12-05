// A bf16 call result passed straight on as a bf16 argument keeps its value
// at -O0 as well as -O2. At -O0 each call is selected on its own, so the
// result crosses between them in a register: the value must reach `take` as
// 7.5, not as the low half of its widened form (which is 0).
// Covers the result passed directly, after a branch, to a method, and a
// returned bf16 passed back through a second call; f16 is the control.
import std::io

fn id_bf16(x: bf16) -> bf16 {
    return x
}

fn id_f16(x: f16) -> f16 {
    return x
}

fn take(a: i32, b: bf16) -> i32 {
    return a + (b as i32)
}

fn take_f16(a: i32, b: f16) -> i32 {
    return a + (b as i32)
}

class Sink {
    var base: i32 = 100
    fn put(self, b: bf16) -> i32 {
        return self.base + (b as i32)
    }
}

fn main(argc: i32) -> i32 {
    io::println(f"direct {take(1, id_bf16(7.5bf16))}")
    var r = id_bf16(-3.0bf16)
    if argc > 0 {
        io::println(f"branch {take(10, r)}")
    }

    var s = Sink()
    io::println(f"method {s.put(id_bf16(2.0bf16))}")
    io::println(f"nested {take(0, id_bf16(id_bf16(12.0bf16)))}")
    io::println(f"f16 {take_f16(1, id_f16(7.5f16))}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.o0.exe %t.o2.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -O0 -o %t.o0.exe --cache-dir %t.d/o0
// RUN: %t.o0.exe | %FileCheck %s --match-full-lines
// RUN: %kairo %s -O2 -o %t.o2.exe --cache-dir %t.d/o2
// RUN: %t.o2.exe | %FileCheck %s --match-full-lines
// CHECK: direct 8
// CHECK-NEXT: branch 7
// CHECK-NEXT: method 102
// CHECK-NEXT: nested 12
// CHECK-NEXT: f16 8
