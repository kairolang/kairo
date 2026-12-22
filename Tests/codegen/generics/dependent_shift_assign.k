// `a <<= b` and `a >>= b` where only the instance knows a's type, a `T: type`
// parameter's local or a value read out of a C++ template. An integer instance
// takes the count modulo its width, as a typed shift does; a class instance
// calls its own operator, and `a << b` is derived from its `op <<=`.

ffi "c++" import "inputs/shift_box.h"

class Steps {
    pub var up:   i32 = 0
    pub var down: i32 = 0
    pub fn Steps(self) { }
    pub fn op <<=(self, n: i32) {
        self.up += n
    }

    pub fn op >>=(self, n: i32) {
        self.down += n
    }
}

fn <T: type> duck(a: T, n: i32) -> T {
    var x = a
    x <<= n
    x >>= 1
    return x
}

fn <U> read_out(const b: ShiftBox<U>, n: i32) -> U {
    var x = b.get()
    x <<= n
    x >>= 1
    return x
}

fn <U> derived(const b: ShiftBox<U>) -> i32 {
    var x = b.get() << 3
    var y = b.get() >> 4
    return x.up * 10 + y.down
}

fn main() -> i32 {
    if duck(3, 2) != 6 || duck(3, 34) != 6 {
        return 1
    }

    if read_out(ShiftBox<i32>(3), 2) != 6 || read_out(ShiftBox<i32>(3), 34) != 6 {
        return 2
    }

    var d = duck(Steps(), 5)
    if d.up != 5 || d.down != 1 {
        return 3
    }

    var r = read_out(ShiftBox<Steps>(Steps()), 7)
    if r.up != 7 || r.down != 1 {
        return 4
    }

    return if (derived(ShiftBox<Steps>(Steps())) == 34) => (0) else => 5
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo -fduck-generics %s -o %t.exe
// RUN: %t.exe
