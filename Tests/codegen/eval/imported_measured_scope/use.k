// A name in an imported constant's value is looked up where the constant is
// written: `Two` and `Short` here are other types, of other sizes.
import self::lib

struct Two {
    pub var a: [i64; 8]
}

struct Other {
    pub var a: [i64; 5]
}

type Short = Other

class <T> Here {
    pub var a: [u8; lib::SIZE]
    pub var b: [u8; lib::ALIAS]
    pub var c: [u8; lib::Of<T>::K]
    fn Here(self) { }
    fn sum(const self) -> usize {
        var d: [u8; lib::SIZE]
        return self.a.size() + self.b.size() + self.c.size() + d.size()
    }
}

fn main() -> i32 {
    var a: [u8; lib::SIZE]
    var b: [u8; lib::ALIAS]
    var c: [u8; lib::Of<i32>::K]
    var d: [u8; lib::Of<i32>::s()]
    if a.size() != 2 || b.size() != 2 {
        return 1
    }

    if c.size() != 6 || d.size() != 6 {
        return 2
    }

    return if Here<i32>().sum() == 12 => 0 else => 3
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
