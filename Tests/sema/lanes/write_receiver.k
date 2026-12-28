// A method, operator or conversion that writes `self` takes it by reference. It
// is not called on a lane of a vector or on a `@fieldwidth` field, which have no
// address, nor on what a write to one yields. A `const self` one reads a copy,
// and a variable is written as ever.

type I4 = __builtin_i32x4

class Box {
    pub var v: i32
}

struct Holder {
    var v: I4
}

struct Narrow {
    @fieldwidth(8) var f: i32
}

extend i32 {
    fn bump(self) {
        self += 10
    }

    fn seen(const self) -> i32 {
        return self
    }

    fn op += (self, const o: Box) {
        self += o.v
    }

    @implicit
    pub fn op as (self) -> Box {
        self += 1
        return Box { v: self }
    }

    pub fn op in (self, x: i32) -> bool {
        self += 1
        return self == x
    }

    fn op - (self, const o: Box) -> i32 {
        self -= o.v
        return self
    }
}

enum Color {
    Red,
    Green,
}

struct Lamp {
    @fieldwidth(2) var c: Color
}

extend Color {
    fn op l++ (self) -> Color {
        self = Color::Green
        return self
    }
}

extend bool {
    fn flip(self) -> bool {
        self = !self
        return self
    }
}

fn take(b: Box) { }

fn mk() -> I4 {
    return [1, 2, 3, 4]
}

fn ms() -> Narrow {
    return Narrow { f: 5 }
}

fn bump(@inout x: i32) {
    x += 100
}

fn main() -> i32 {
    var v: I4    = [1, 2, 3, 4]
    var k: usize = 1
    var h        = Holder { v: [5, 6, 7, 8] }
    var s        = Narrow { f: 1 }
    var m        = v == v
    var w0       = 2
    v[0].bump()
    // CHECK: write_receiver.k:[[@LINE-1]]:{{[0-9]+}}: error [SC420E]: a lane of '__builtin_i32x4' has no address
    // CHECK-SAME: and 'bump' takes 'self' by reference
    v[k].bump()
    // CHECK: write_receiver.k:[[@LINE-1]]:{{[0-9]+}}: error [SC420E]: a lane
    h.v[k + 1].bump()
    // CHECK: write_receiver.k:[[@LINE-1]]:{{[0-9]+}}: error [SC420E]: a lane
    (v[1]).bump()
    // CHECK: write_receiver.k:[[@LINE-1]]:{{[0-9]+}}: error [SC420E]: a lane
    unsafe v[1].bump()
    // CHECK: write_receiver.k:[[@LINE-1]]:{{[0-9]+}}: error [SC420E]: a lane
    (unsafe (v[1])).bump()
    // CHECK: write_receiver.k:[[@LINE-1]]:{{[0-9]+}}: error [SC420E]: a lane
    (v[1] = 9).bump()
    // CHECK: write_receiver.k:[[@LINE-1]]:{{[0-9]+}}: error [SC420E]: a lane
    (++v[1]).bump()
    // CHECK: write_receiver.k:[[@LINE-1]]:{{[0-9]+}}: error [SC420E]: a lane
    var f = m[0].flip()
    // CHECK: write_receiver.k:[[@LINE-1]]:{{[0-9]+}}: error [SC420E]: a lane of '__builtin_m32x4' has no address
    // CHECK-SAME: and 'flip' takes 'self' by reference
    var a = v[1] as Box
    // CHECK: write_receiver.k:[[@LINE-1]]:{{[0-9]+}}: error [SC420E]: a lane
    take(v[1])
    // CHECK: write_receiver.k:[[@LINE-1]]:{{[0-9]+}}: error [SC420E]: a lane
    var c = 3 in v[1]
    // CHECK: write_receiver.k:[[@LINE-1]]:{{[0-9]+}}: error [SC420E]: a lane
    (s.f = 9).bump()
    // CHECK: write_receiver.k:[[@LINE-1]]:{{[0-9]+}}: error [SC475E]: 'f' is a '@fieldwidth' field and has no address
    unsafe (s.f).bump()
    // CHECK: write_receiver.k:[[@LINE-1]]:{{[0-9]+}}: error [SC475E]:
    bump(&(s.f = 9))
    // CHECK: write_receiver.k:[[@LINE-1]]:{{[0-9]+}}: error [SC475E]:
    var d = s.f as Box
    // CHECK: write_receiver.k:[[@LINE-1]]:{{[0-9]+}}: error [SC475E]:
    take(s.f)
    // CHECK: write_receiver.k:[[@LINE-1]]:{{[0-9]+}}: error [SC475E]:
    (if (k == 1) => v[0] else => v[1]).bump()
    // CHECK: write_receiver.k:[[@LINE-1]]:{{[0-9]+}}: error [SC420E]: a lane
    // CHECK: write_receiver.k:[[@LINE-2]]:{{[0-9]+}}: error [SC420E]: a lane
    i32::bump(v[0])
    // CHECK: write_receiver.k:[[@LINE-1]]:{{[0-9]+}}: error [SC420E]: a lane
    i32::bump(s.f)
    // CHECK: write_receiver.k:[[@LINE-1]]:{{[0-9]+}}: error [SC475E]:
    var y = v[1] - Box { v: 1 }
    // CHECK: write_receiver.k:[[@LINE-1]]:{{[0-9]+}}: error [SC420E]: a lane of '__builtin_i32x4' has no address, and 'op -' takes 'self' by reference
    // CHECK: note [I900N]: copy the lane into a variable, or declare 'op -' with 'const self'
    v[1] += Box { v: 1 }
    // CHECK: write_receiver.k:[[@LINE-1]]:{{[0-9]+}}: error [SC420E]: a lane of '__builtin_i32x4' has no address, and 'op +=' takes 'self' by reference
    // CHECK: note [I900N]: copy the lane into a variable, use 'op +=' on it, and store it back
    var g = Lamp { c: Color::Red }
    ++g.c
    // CHECK: write_receiver.k:[[@LINE-1]]:{{[0-9]+}}: error [SC475E]: 'c' is a '@fieldwidth' field and has no address
    // CHECK: note [I900N]: copy the field into a variable, use 'op ++' on it, and store it back
    var x = 1
    x.bump()
    i32::bump(x)
    (if (k == 1) => x else => w0).bump()
    (x = 3).bump()
    (v[1]++).bump()
    (s.f++).bump()
    var w  = x as Box
    var ok = v[1].seen() + (v[2] = 9).seen() + h.v[k].seen() + s.f.seen()

    // the language copies these receivers: a temporary, an `if` with a
    // temporary arm, and `+` answered by `op +=`
    var sum = v[0] + w + (s.f + w)
    (if (k == 1) => v[0] else => 5).bump()
    mk()[2].bump()
    (v + v)[1].bump()
    ms().f.bump()
    // CHECK-NOT: error [
    return ok + w.v
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only --cmax-errors=0 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
