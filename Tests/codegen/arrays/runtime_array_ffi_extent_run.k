// The extent of an `ffi "c"` function's runtime array reads the parameters
// before it, an earlier array's length included, the same way in the body and
// in the check a direct call makes.

import std::io

ffi "c" fn chain(n:       usize,
                 const a: [i32; n],
                 const b: [i32; a.size()],
                 const c: [i32; b.size() + n]) -> i32 {
    return (a.size() * 100 + b.size() * 10 + c.size()) as i32 * 10 + c[5]
}

ffi "c" fn of_text(const s: string, const a: [i32; s.size()], k: i32) -> i32 {
    return a.size() as i32 * 10 + k
}

ffi "c" fn of_slice(const s: [i32;], const a: [i32; s.size()], k: i32) -> i32 {
    return a[2] * 100 + s[1] * 10 + k
}

ffi "c" fn of_place(@inout n: usize, const a: [i32; n], k: i32) -> i32 {
    n = 1
    return a.size() as i32 * 10 + k
}

ffi "c" fn of_byte(n: u8, const a: [i32; n * 2], k: i32) -> i32 {
    return a.size() as i32 * 10 + k
}

fn main() -> i32 {
    var a        = [1, 2, 3]
    var c        = [1, 2, 3, 4, 5, 6]
    var ab       = [8, 9]
    var n: usize = 2
    io::println(f"arrays {late(3, a, a)} {chain(3, a, a, c)}")
    io::println(f"text {of_text("abc", a, 7)}")
    io::println(f"slice {of_slice(a, a, 7)} {of_slice([7, 8, 9], a, 1)}")
    io::println(f"place {of_place(&n, ab, 7)} {n}")
    io::println(f"byte {of_byte(3, c, 7)}")
    // a call in a length, in `typeof` and in `sizeof` is checked too
    var d: [i32; late(3, a, a)]
    var e: typeof(late(3, a, a)) = 4
    io::println(f"nested {d.size()} {e} {sizeof late(3, a, a)}")
    return 0
}

// after its caller, whose check reads the extent as it is written here
ffi "c" fn late(n: usize, const a: [i32; n], const b: [i32; a.size()]) -> i32 {
    return a[0] * 10 + b[2]
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK:      arrays 13 3366
// CHECK-NEXT: text 37
// CHECK-NEXT: slice 327 381
// CHECK-NEXT: place 27 1
// CHECK-NEXT: byte 67
// CHECK-NEXT: nested 13 4 4
