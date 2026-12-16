// The size of another file's record is the number in this file's types too, and
// this file's object asserts it against the backend's.
import self::lib

fn sixteen(const b: lib::Buf<16>) -> i32 {
    return b.size()
}

fn main() -> i32 {
    var p              = lib::Pair { a: 1, b: 2, c: 3 }
    var m: lib::Buf<1> = lib::Buf<sizeof lib::Mode>()
    var r = sixteen(lib::make()) + sixteen(lib::Buf<sizeof lib::Pair>()) + sixteen(
        lib::of(p),
    )

    return r + m.size() // 16 * 3 + 1
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 49
