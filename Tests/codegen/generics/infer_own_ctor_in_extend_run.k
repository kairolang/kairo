// The bare name of a generic class constructed in an `extend` of it is the block's current
// instance, over the block's own parameters, as it is in the class body over the class's:
// by a call, by braces, in a block whose parameter has another name, and in a block for one
// instance.

class <T> Box {
    pub var v: T
    pub fn Box(self, v: T) { self.v = v }
    fn again(self) -> T { var c = Box(self.v)  return c.v }
}

struct <T> Bx { pub var v: T }

extend <T> Box<T> { fn dup(self) -> Box<T> { var c = Box(self.v)  return c } }
extend <U> Box<U> { fn width(self) -> usize { var c = Box(self.v)  return sizeof c.v } }
extend Box<i64> { fn long_only(self) -> i64 { var c = Box(7)  return c.v + self.v } }
extend <U> Bx<U> { fn dup(self) -> Bx<U> { var c = Bx { v: self.v }  return c } }

fn main() -> i32 {
    var b = Box(5)
    if b.again() != 5 || b.dup().v != 5 || b.width() != 4 { return 1 }
    var w = Box(6i64)
    if w.dup().v != 6 || w.width() != 8 || w.long_only() != 13 { return 2 }
    var x = Bx { v: 8i16 }
    if x.dup().v != 8 { return 3 }
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe
