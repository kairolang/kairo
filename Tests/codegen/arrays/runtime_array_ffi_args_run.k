// A call that passes a runtime array as the pointer alone binds only what its
// length check reads: every other argument stays in the call. A temporary of
// one lives to the end of the statement, as in any call, a slice literal's
// elements and a pack are built for the call, and a const record is the
// caller's own object.

import std::io

var ended:  i32 = 0
var copies: i32 = 0

class Held {
    var v: i32

    fn Held(self, v: i32) {
        self.v = v
    }

    @copy fn Held(self, const other: Self) {
        self.v = other.v
        copies += 1
    }

    fn op finally(self) {
        self.v = -100
        ended += 1
    }

    fn at(self) -> unsafe *const i32 {
        return unsafe &self.v
    }
}

@no_inline
fn say(n: i32) -> i32 {
    io::println(f"arg {n}")
    return n
}

ffi "c" fn through(n: usize, const a: [i32; n], p: unsafe *const i32) -> i32 {
    return unsafe a[0] * 1000 + *p * 10 + ended
}

ffi "c" fn sliced(n: usize, const a: [i32; n], const s: [i32;]) -> i32 {
    return a[0] * 100 + s[0] * 10 + s[2]
}

ffi "c" fn packed(n: usize, const a: [i32; n], ...xs: i32) -> i32 {
    return a[0] * 100 + xs[0] * 10 + xs[1]
}

ffi "c" fn pack_first(...xs: i32, n: usize, const a: [i32; n]) -> i32 {
    return a[2] * 100 + xs[0] * 10 + xs[1]
}

ffi "c" fn field_of(n: usize, const a: [i32; n], const h: Held) -> unsafe *const i32 {
    return unsafe &h.v
}

fn main() -> i32 {
    var a = [1, 2, 3]
    io::println(f"temporary {through(3, a, Held(7).at())}")
    io::println(f"ended {ended}")
    io::println(f"slice {sliced(3, a, [say(4), say(5), say(6)])}")
    io::println(f"pack {packed(3, a, say(4), say(5))}")
    io::println(f"pack first {pack_first(say(6), say(7), n: 3, a: a)}")
    var        h    = Held(9)
    var unsafe *p   = field_of(3, a, h)
    var        same = p == unsafe &h.v
    io::println(f"const {copies} {same}")
    // the result points into the temporary, which the statement still holds
    io::println(f"result {unsafe *field_of(3, a, Held(5))}")
    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK:      temporary 1070
// CHECK-NEXT: ended 1
// CHECK-NEXT: arg 4
// CHECK-NEXT: arg 5
// CHECK-NEXT: arg 6
// CHECK-NEXT: slice 146
// CHECK-NEXT: arg 4
// CHECK-NEXT: arg 5
// CHECK-NEXT: pack 145
// CHECK-NEXT: arg 6
// CHECK-NEXT: arg 7
// CHECK-NEXT: pack first 367
// CHECK-NEXT: const 0 true
// CHECK-NEXT: result 5
