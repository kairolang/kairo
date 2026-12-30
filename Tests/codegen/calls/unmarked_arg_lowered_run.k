// An unmarked argument stays off an `@inout` overload when lowering writes it as
// something else: a narrowed name, a name captured by `finally`, a cast lifted
// over a nullable, a field read through its wrapper, a runtime-sized array, a
// pack's element, an operand of `===`, a conditional of two places, the value
// of a `??`; in a generic body too, a temporary that only moves among them.
// Places past the seventh keep each argument's own marker.
import std::io::println

class R {
    pub var a: i64 = 1
    pub var b: i64 = 0
    pub var c: i64 = 0

    fn R(self) { }
}

fn pick(@inout x: R) -> i32 {
    x.a = 7
    return 2
}

fn pick(const x: R) -> i32 {
    return 1
}

fn narrowed(o: R?) -> i64 {
    var p? = o
    if p? {
        return pick(p) as i64 * 10 + p.a
    }

    return 0
}

fn in_finally(@inout r: R, @inout out: i32) {
    finally {
        out = pick(r)
    }

    out = 5
}

fn num(@inout x: i32) -> i32 {
    x = 7
    return 2
}

fn num(const x: i32) -> i32 {
    return 1
}

class K {
    pub var a: i64 = 1
    pub var b: i64 = 0
    pub var c: i64 = 0

    fn K(self) { }
}

fn op ==(const x: K, const y: K) -> bool {
    return x.a == y.a
}

fn op ==(@inout x: K, const y: K) -> bool {
    x.a = 7
    return false
}

class N {
    pub var v: i32 = 0

    fn N(self) { }

    fn N(self, const o: R) {
        self.v = 1
    }

    fn N(self, @inout o: R) {
        o.a    = 7
        self.v = 2
    }
}

class P {
    pub var a: i64 = 1
    pub var b: i8  = 0

    fn P(self) { }

    @copy fn P(self, const o: Self) {
        self.a = o.a
        self.b = o.b
    }
}

class Z {
    fn Z(self) { }
}

class H {
    pub var z: Z
    pub var k: i32 = 0

    fn H(self) {
        self.z = Z()
    }
}

fn empty(@inout x: Z) -> i32 {
    return 2
}

fn empty(const x: Z) -> i32 {
    return 1
}

fn <T> show(@inout x: T) -> i32 {
    return 2
}

fn <T> show(const x: T) -> i32 {
    return 1
}

class <T> Box {
    pub var v: T

    fn Box(self, x: T) {
        self.v = x
    }

    pub fn go(self) -> i32 {
        return show(self.v)
    }
}

class <T> Own {
    pub var v: T

    fn Own(self, v: T) {
        self.v = v
    }

    @move fn Own(self, other: Self) {
        self.v = other.v
    }
}

fn <T> hold(@inout x: Own<T>) -> i32 {
    return 2
}

fn <T> hold(x: Own<T>) -> i32 {
    return 1
}

fn <U> made(v: U, c: bool) -> i32 {
    return hold(if (c) => Own<U>(v) else => Own<U>(v))
}

fn <U> moved(v: U) -> i32 {
    var o = Own<U>(v)
    return hold(o)
}

fn <T> keep(@inout x: Box<T>) -> i32 {
    return 2
}

fn <T> keep(x: Box<T>) -> i32 {
    return 1
}

fn <U> kept(v: U) -> i32 {
    var b = Box<U>(v)
    var n = keep(b)
    var c = b
    return n
}

fn sized(n: usize, @inout x: [i32; n]) -> i32 {
    x[0] = 7
    return 2
}

fn sized(n: usize, const x: [i32; n]) -> i32 {
    return 1
}

fn <...Ts> first(const x: R, ...xs: Ts) -> i32 {
    return 1
}

fn <A, B> first(@inout x: R, a: A, b: B) -> i32 {
    x.a = 7
    return 2
}

fn <...Ts> last(k: i32, const ...xs: Ts) -> i32 {
    return 1
}

fn <A, B> last(k: i32, @inout x: A, @inout y: B) -> i32 {
    return 2
}

fn ninth(a: i32, b: i32, c: i32, d: i32, e: i32, f: i32, g: i32, h: i32, @inout x: R) -> i32 {
    x.a = 7
    return 2
}

fn ninth(a: i32, b: i32, c: i32, d: i32, e: i32, f: i32, g: i32, h: i32, const x: R) -> i32 {
    return 1
}

fn eighth(a: i32, b: i32, c: i32, d: i32, e: i32, f: i32, g: i32, @inout x: R, const y: R) -> i32 {
    x.a = 7
    return 1
}

fn eighth(a: i32, b: i32, c: i32, d: i32, e: i32, f: i32, g: i32, const x: R, @inout y: R) -> i32 {
    y.a = 7
    return 2
}

fn main() -> i32 {
    println(f"narrowed {narrowed(R())}")

    var r        = R()
    var out: i32 = 0
    in_finally(&r, &out)
    println(f"finally {out} {r.a}")

    var o: R? = R()
    var n     = o as N?
    if n? {
        println(f"lifted {n.v}")
    }

    if o? {
        println(f"source {o.a}")
    }

    var i = Box<i32>(3)
    var p = Box<P>(P())
    var z = Box<Z>(Z())
    var h = H()
    println(
        f"field {i.go()} {p.go()} {z.go()} {show(p.v)} {show(i.v)} {empty(h.z)}",
    )

    var a: [i32; 3] = [1, 2, 3]
    println(f"sized {sized(3, a)} {a[0]}")

    var s = R()
    println(f"pack {first(s, 1 as i32, 2 as i32)} {s.a} {last(1, r, s)}")
    println(f"ninth {ninth(1, 2, 3, 4, 5, 6, 7, 8, s)} {s.a}")
    println(f"eighth {eighth(1, 2, 3, 4, 5, 6, 7, &r, s)} {r.a} {s.a}")

    var j: K? = K()
    var k: K? = K()
    println(f"identity {j === k}")

    var c = s.a == 1
    var t = R()
    println(f"conditional {pick(if (c) => s else => t)} {s.a}")

    var x: i32 = 3
    var y: i32 = 4
    println(f"scalar {num(if (c) => x else => y)} {x}")

    var u: R? = R()
    println(f"generic {made(1, true)} {moved(2)} {kept(3)}")
    println(f"coalesced {pick(unwrap!(u))} {pick(u ?? t)} {t.a}")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe %t.O2.exe
// RUN: %kairo %s -O0 -o %t.exe
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --match-full-lines < %t.out
// RUN: %kairo %s -O2 -o %t.O2.exe
// RUN: %t.O2.exe > %t.O2.out
// RUN: %FileCheck %s --match-full-lines < %t.O2.out
// CHECK:      narrowed 11
// CHECK-NEXT: finally 1 1
// CHECK-NEXT: lifted 1
// CHECK-NEXT: source 1
// CHECK-NEXT: field 1 1 1 1 1 1
// CHECK-NEXT: sized 1 1
// CHECK-NEXT: pack 1 1 1
// CHECK-NEXT: ninth 1 1
// CHECK-NEXT: eighth 1 7 1
// CHECK-NEXT: identity true
// CHECK-NEXT: conditional 1 1
// CHECK-NEXT: scalar 1 3
// CHECK-NEXT: generic 1 1 1
// CHECK-NEXT: coalesced 1 1 1
