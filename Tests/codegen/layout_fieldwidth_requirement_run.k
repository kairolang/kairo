// A `const self` interface requirement and a plain enum's `const self`
// method are called on `@fieldwidth` fields: each reads a copy of the field,
// directly, through `->`, and in a generic function whose argument is
// inferred.

interface Peek {
    fn peek(const self) -> u32
}

enum Mode { Off, On }

extend u32 impl Peek {
    fn peek(const self) -> u32 {
        return self + 1
    }
}

extend Mode impl Peek {
    fn peek(const self) -> u32 {
        return if self == Mode::On => 10 else => 20
    }
}

extend Mode {
    fn is_on(const self) -> bool {
        return self == Mode::On
    }
}

struct Bits {
    @fieldwidth(3) var a:     u32
    @fieldwidth(2) var m:     Mode
    var                plain: u32
}

fn <T> through(b: *Bits, t: T) -> u32 {
    return b->a.peek() + b->m.peek()
}

fn main() -> i32 {
    var b = Bits()
    b.a     = 5
    b.m     = Mode::On
    b.plain = 7
    var p = b.a.peek()
    var q = b.m.is_on()
    var r = through(&b, 2)
    var s = (b.a).peek() + b.plain.peek()
    if p != 6 || !q || r != 16 || s != 14 || b.a != 5 {
        return 1
    }

    b.m = Mode::Off
    if b.m.is_on() || b.m.peek() != 20 {
        return 2
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
