// An object that an arm of a `match` makes for a call is a temporary.
// Beside a field that can be neither copied nor moved the values are built inside
// the constructor, which cannot keep it to the end of the statement: refused, as
// with the object written in the call itself.

class Buf {
    pub var n: i32

    fn Buf(self, n: i32) {
        self.n = n
    }

    fn op finally(self) {
        self.n = -1
    }

    @move fn Buf(self, other: Self) = delete
}

class Pin {
    pub var n: i32

    fn Pin(self, n: i32) {
        self.n = n
    }

    @copy fn Pin(self, const o: Self) = delete
    @move fn Pin(self, o: Self) = delete
}

fn read(const b: Buf) -> i32 {
    return b.n
}

struct H { var v: *i32; var p: Pin = Pin(0); var c: i32 = 0 }

fn call(v: *i32, q: i32) -> i32 {
    var h = H { v: v, p: Pin(4), c: read(Buf(5)) }
    return h.c
}

fn two(v: *i32, q: i32) -> i32 {
    var h = H { v: v, p: Pin(4), c: read(match q { case 9 => Buf(5) default => Buf(1) }) }
    return h.c
}

fn three(v: *i32, q: i32) -> i32 {
    var h = H {
        v: v,
        p: Pin(4),
        c: read(
            match q {
                case 9  => Buf(5)
                case 8  => Buf(6)
                default => Buf(1)
            },
        ),
    }

    return h.c
}

struct In { var b: Buf = Buf(0) }

fn take(const i: In) -> i32 {
    return i.b.n
}

fn field(v: *i32, q: i32) -> i32 {
    var h = H { v: v, p: Pin(4), c: take(({ In { b: if q == 9 => Buf(5) else => Buf(1) } })) }
    return h.c
}

fn main() -> i32 {
    var x: i32 = 5
    return call(&x, 9) + two(&x, 9) + three(&x, 9) + field(&x, 9)
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: { %kairo %s -o %t.exe --cache-dir %t.d 2>&1 || true; } | %FileCheck %s
// RUN: test ! -e %t.exe
// CHECK:      :38:37: error [SC116E]: a value that uses a temporary, or has a type only the instance knows, is not yet supported in braces that build a field in place inside a constructor
// CHECK-NEXT: :38:26: note [SC116N]: this value's type can be neither copied nor moved, so the constructor evaluates it where the field is
// CHECK:      :43:37: error [SC116E]: a value that uses a temporary, or has a type only the instance knows, is not yet supported in braces that build a field in place inside a constructor
// CHECK-NEXT: :43:26: note [SC116N]: this value's type can be neither copied nor moved, so the constructor evaluates it where the field is
// CHECK:      :51:12: error [SC116E]: a value that uses a temporary, or has a type only the instance knows, is not yet supported in braces that build a field in place inside a constructor
// CHECK-NEXT: :50:12: note [SC116N]: this value's type can be neither copied nor moved, so the constructor evaluates it where the field is
// CHECK:      :70:37: error [SC116E]: a value that uses a temporary, or has a type only the instance knows, is not yet supported in braces that build a field in place inside a constructor
// CHECK-NEXT: :70:26: note [SC116N]: this value's type can be neither copied nor moved, so the constructor evaluates it where the field is
// CHECK-NOT:  error
