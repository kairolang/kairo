// A method with its class's pack, inherited: through a class that names the
// elements, through a generic one that forwards its own pack, and through one
// that mixes a parameter with a written element. Each argument converts to
// its element as a parameter's does, and a variable stays the caller's.

fn <T> size_one(x: T) -> usize {
    return sizeof T
}

fn <...T> sizes(...xs: T) -> usize {
    var out: usize = 0
    for x in xs {
        out = out * 10 + size_one(x)
    }

    return out
}

class <...E> Row {
    fn add(self, ...xs: E) -> usize {
        return sizes(xs...)
    }
}

class Named derives Row<i32, i64> {
    fn own(self) -> usize {
        var x: i32 = 2
        return self.add(x, 5)
    }
}

class <...E> Forwarded derives Row<E...> { }
class Twice derives Forwarded<i64, u8> { }

class <A> Mixed derives Row<A, i64> {
    fn own(self, a: A) -> usize {
        return self.add(a, 5)
    }
}

fn main() -> i32 {
    var x: i32 = 1
    var y: u8  = 2
    var n      = Named()
    if n.add(x, 2) != 48 || n.add(x, x) != 48 || n.own() != 48 {
        return 1
    }

    var f = Forwarded<i32, u8>()
    if f.add(x, y) != 41 {
        return 2
    }

    var t = Twice()
    if t.add(x, y) != 81 {
        return 3
    }

    var m = Mixed<i32>()
    if m.add(x, x) != 48 || m.own(x) != 48 {
        return 4
    }

    return if x == 1 && y == 2 => 0 else => 5
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe
