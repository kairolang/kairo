// A call on each element of a pack takes the default of a generic parameter
// that the element does not decide.
//
// XFAIL: *
// The type of a pack's element cannot be written as an argument of the call,
// which has to write every one to take a default, so the call is SC063E.

fn <T, U = i32> width(x: T) -> usize = sizeof(U)

fn <...R> all(...rs: R) -> usize {
    var n: usize = 0
    for r in rs {
        n += width(r)
    }

    return n
}

fn main() -> i32 {
    return if all(1, 2 as u8) == 8 => 0 else => 1
}

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -rf %t.d && rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
