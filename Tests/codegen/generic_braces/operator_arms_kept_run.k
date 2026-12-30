// An operator over the arms of an `if`, a `match` or a `try`, or beside them, has
// the type of the first declaration's field wherever an operand is an untyped
// number. A narrower field of the specialization takes the number when it has room
// for each one it is worked out from, the result of a generic function in the type
// of its argument among them. A row is the value from braces on a concrete type, then from
// the same braces in a generic body for the specialization and for the first
// declaration.

import std::io::println

struct Alone {
    var k0:    i32
    var k1:    i32
    var k2:    i32
    var k3:    i32
    var k4:    i32
    var k5:    i32
    var k6:    i32
    var k7:    i32
    var k8:    i32
    var k9:    i32
    var k10:   i32
    var k11:   i32
    var k12:   i32
    var k13:   i32
    var k14:   i32
    var k15:   i32
    var k16:   i32
    var k17:   i32
    var k18:   i32
    var k19:   i32
    var k20:   i32
    var k21:   i32
    var k22:   i32
    var k23:   i32
    var k24:   i32
    var k25:   i32
    var k26:   i32
    var k27:   i32
    var k28:   i32
    var k29:   i32
    var k30:   i32
    var k31:   i32
    var k32:   i32
    var k33:   i32
    var k34:   i32
    var k35:   i32
    var k36:   i32
    var k37:   i32
    var k38:   i32
    var k39:   i32
    var k40:   i32
    var k41:   i32
    var k42:   i32
    var k43:   i32
    var k44:   i32
    var k45:   i32
    var k46:   i32
    var k47:   i32
    var k48:   i32
    var small: i8
    var real:  f32
}

struct <T> G {
    var v:     T
    var k0:    i64
    var k1:    i64
    var k2:    i64
    var k3:    i64
    var k4:    i64
    var k5:    i64
    var k6:    i64
    var k7:    i64
    var k8:    i64
    var k9:    i64
    var k10:   i64
    var k11:   i64
    var k12:   i64
    var k13:   i64
    var k14:   i64
    var k15:   i64
    var k16:   i64
    var k17:   i64
    var k18:   i64
    var k19:   i64
    var k20:   i64
    var k21:   i64
    var k22:   i64
    var k23:   i64
    var k24:   i64
    var k25:   i64
    var k26:   i64
    var k27:   i64
    var k28:   i64
    var k29:   i64
    var k30:   i64
    var k31:   i64
    var k32:   i64
    var k33:   i64
    var k34:   i64
    var k35:   i64
    var k36:   i64
    var k37:   i64
    var k38:   i64
    var k39:   i64
    var k40:   i64
    var k41:   i64
    var k42:   i64
    var k43:   i64
    var k44:   i64
    var k45:   i64
    var k46:   i64
    var k47:   i64
    var k48:   i64
    var small: i32
    var real:  f64
}

struct <T> G<*T> {
    var v:     *T
    var k0:    i32
    var k1:    i32
    var k2:    i32
    var k3:    i32
    var k4:    i32
    var k5:    i32
    var k6:    i32
    var k7:    i32
    var k8:    i32
    var k9:    i32
    var k10:   i32
    var k11:   i32
    var k12:   i32
    var k13:   i32
    var k14:   i32
    var k15:   i32
    var k16:   i32
    var k17:   i32
    var k18:   i32
    var k19:   i32
    var k20:   i32
    var k21:   i32
    var k22:   i32
    var k23:   i32
    var k24:   i32
    var k25:   i32
    var k26:   i32
    var k27:   i32
    var k28:   i32
    var k29:   i32
    var k30:   i32
    var k31:   i32
    var k32:   i32
    var k33:   i32
    var k34:   i32
    var k35:   i32
    var k36:   i32
    var k37:   i32
    var k38:   i32
    var k39:   i32
    var k40:   i32
    var k41:   i32
    var k42:   i32
    var k43:   i32
    var k44:   i32
    var k45:   i32
    var k46:   i32
    var k47:   i32
    var k48:   i32
    var small: i8
    var real:  f32
}

struct H { var n: i32 }
struct Bad {
    fn op panic (const self) -> string {
        return "bad"
    }
}

fn tell(n: string, v: i32) -> i32 {
    println(n)
    return v
}

fn tiny(q: i32) panic(Bad) -> i8 {
    if q == 9 {
        panic Bad { }
    }

    return 4
}

fn low(q: i32) -> i8 {
    return 5
}

fn id(n: i32) -> i32 {
    return n
}

fn <U> same(u: U) -> U {
    return u
}

fn gone(q: i32) -> ! {
    crash!("gone")
}

fn alone(n: i32, h: H, q: i32, p: i32) -> Alone {
    var b:  i8   = 6
    var s:  i16  = 300
    var u:  u8   = 200
    var w:  i64  = 1
    var nu: i32? = n
    var ar       = [n, q]
    return Alone {
        k0:    n + (if q == 9 => 2 else => 3),
        k1:    (if q == 9 => 2 else => 3) - b,
        k2:    b + (if q == 9 => b else => 3),
        k3:    1 + (if q == 9 => u else => 3),
        k4:    2 * (match q { case 9 => s default => 3 }),
        k5:    -(if q == 9 => b else => 3),
        k6:    1 + (if q == 9 => 3 else => low(q)),
        k7:    1 + (if q == 9 => n else => h.n),
        k8:    1 + (match q { case 9 => n default => 3 }),
        k9:    1 + (if q == 9 => h.n else => 3),
        k10:   1 + (if q == 9 => id(n) else => 3),
        k11:   -(if q == 9 => n else => 3),
        k12:   (1 + 2) * n,
        k13:   1 + (try tiny(q) catch => 3),
        k14:   -(try tiny(q) catch => 3),
        k15:   1 + (if p == 9 => (try tiny(q) catch => 3) else => 4),
        k16:   1 + (try tiny(q) catch => b),
        k17:   1 + ({ var z = b if q == 9 => z else => 3 }),
        k18:   1 + (if q == 9 => (if p == 9 => u else => 3) else => 4),
        k19:   (if q == 9 => 1 + (if p == 9 => s else => 3) else => 4),
        k20:   (if tell("a", q) == 9 => b else => 3) + (if tell("b", p) == 9 => 4 else => u),
        k21:   1 << (if q == 9 => b else => 3),
        k22:   (if q == 9 => n else => 3) << 2,
        k23:   7 / (if q == 9 => 2 else => 3),
        k24:   7 % (match q { case 9 => 4 default => 3 }),
        k25:   1 + (if q == 9 => same(low(q)) else => 3),
        k26:   1 + (if q == 0 => gone(q) else => 2),
        k27:   if q == 9 => n else => 3,
        k28:   match q { case 9 => n default => 3 },
        k29:   if q == 9 => h.n else => 3,
        k30:   match q { case 9 => h.n default => 3 },
        k31:   if q == 9 => id(n) else => 3,
        k32:   match q { case 9 => id(n) default => 3 },
        k33:   n,
        k34:   1 + n,
        k35:   -n,
        k36:   if q == 9 => n else => h.n,
        k37:   same(low(q)),
        k38:   1 + same(low(q)),
        k39:   1 + (if q == 9 => 2 else => 3),
        k40:   -(if q == 9 => 2 else => 3),
        k41:   (nu ?? 3) + (if q == 9 => 2 else => 3),
        k42:   1 + (if q == 9 => nu ?? 3 else => 3),
        k43:   1 + (if q == 9 => ar[w] else => 3),
        k44:   (w as i32) + (if q == 9 => 2 else => 3),
        k45:   1 << w,
        k46:   n - (match q { case 9 => 2 default => 3 }) * b,
        k47:   (try tiny(q) catch => 3) * (try tiny(p) catch => 2),
        k48:   (try 1 + tiny(q) catch => 3),
        small: 2 * (match q { case 9 => b default => 3 }),
        real:  1 + (if q == 9 => 0.5 else => 0.25),
    }
}

fn <T> braces(t: T, n: i32, h: H, q: i32, p: i32) -> G<T> {
    var b:  i8   = 6
    var s:  i16  = 300
    var u:  u8   = 200
    var w:  i64  = 1
    var nu: i32? = n
    var ar       = [n, q]
    return G<T> {
        v:     t,
        k0:    n + (if q == 9 => 2 else => 3),
        k1:    (if q == 9 => 2 else => 3) - b,
        k2:    b + (if q == 9 => b else => 3),
        k3:    1 + (if q == 9 => u else => 3),
        k4:    2 * (match q { case 9 => s default => 3 }),
        k5:    -(if q == 9 => b else => 3),
        k6:    1 + (if q == 9 => 3 else => low(q)),
        k7:    1 + (if q == 9 => n else => h.n),
        k8:    1 + (match q { case 9 => n default => 3 }),
        k9:    1 + (if q == 9 => h.n else => 3),
        k10:   1 + (if q == 9 => id(n) else => 3),
        k11:   -(if q == 9 => n else => 3),
        k12:   (1 + 2) * n,
        k13:   1 + (try tiny(q) catch => 3),
        k14:   -(try tiny(q) catch => 3),
        k15:   1 + (if p == 9 => (try tiny(q) catch => 3) else => 4),
        k16:   1 + (try tiny(q) catch => b),
        k17:   1 + ({ var z = b if q == 9 => z else => 3 }),
        k18:   1 + (if q == 9 => (if p == 9 => u else => 3) else => 4),
        k19:   (if q == 9 => 1 + (if p == 9 => s else => 3) else => 4),
        k20:   (if tell("a", q) == 9 => b else => 3) + (if tell("b", p) == 9 => 4 else => u),
        k21:   1 << (if q == 9 => b else => 3),
        k22:   (if q == 9 => n else => 3) << 2,
        k23:   7 / (if q == 9 => 2 else => 3),
        k24:   7 % (match q { case 9 => 4 default => 3 }),
        k25:   1 + (if q == 9 => same(low(q)) else => 3),
        k26:   1 + (if q == 0 => gone(q) else => 2),
        k27:   if q == 9 => n else => 3,
        k28:   match q { case 9 => n default => 3 },
        k29:   if q == 9 => h.n else => 3,
        k30:   match q { case 9 => h.n default => 3 },
        k31:   if q == 9 => id(n) else => 3,
        k32:   match q { case 9 => id(n) default => 3 },
        k33:   n,
        k34:   1 + n,
        k35:   -n,
        k36:   if q == 9 => n else => h.n,
        k37:   same(low(q)),
        k38:   1 + same(low(q)),
        k39:   1 + (if q == 9 => 2 else => 3),
        k40:   -(if q == 9 => 2 else => 3),
        k41:   (nu ?? 3) + (if q == 9 => 2 else => 3),
        k42:   1 + (if q == 9 => nu ?? 3 else => 3),
        k43:   1 + (if q == 9 => ar[w] else => 3),
        k44:   (w as i32) + (if q == 9 => 2 else => 3),
        k45:   1 << w,
        k46:   n - (match q { case 9 => 2 default => 3 }) * b,
        k47:   (try tiny(q) catch => 3) * (try tiny(p) catch => 2),
        k48:   (try 1 + tiny(q) catch => 3),
        small: 2 * (match q { case 9 => b default => 3 }),
        real:  1 + (if q == 9 => 0.5 else => 0.25),
    }
}

fn main() -> i32 {
    var y: i32 = 3
    for q in [9, 1] {
        var a = alone(40, H { n: 41 }, q, q)
        var g = braces(&y, 40, H { n: 41 }, q, q)
        var w = braces(y, 40, H { n: 41 }, q, q)
        println(f"0: {a.k0} {g.k0} {w.k0}")
        println(f"1: {a.k1} {g.k1} {w.k1}")
        println(f"2: {a.k2} {g.k2} {w.k2}")
        println(f"3: {a.k3} {g.k3} {w.k3}")
        println(f"4: {a.k4} {g.k4} {w.k4}")
        println(f"5: {a.k5} {g.k5} {w.k5}")
        println(f"6: {a.k6} {g.k6} {w.k6}")
        println(f"7: {a.k7} {g.k7} {w.k7}")
        println(f"8: {a.k8} {g.k8} {w.k8}")
        println(f"9: {a.k9} {g.k9} {w.k9}")
        println(f"10: {a.k10} {g.k10} {w.k10}")
        println(f"11: {a.k11} {g.k11} {w.k11}")
        println(f"12: {a.k12} {g.k12} {w.k12}")
        println(f"13: {a.k13} {g.k13} {w.k13}")
        println(f"14: {a.k14} {g.k14} {w.k14}")
        println(f"15: {a.k15} {g.k15} {w.k15}")
        println(f"16: {a.k16} {g.k16} {w.k16}")
        println(f"17: {a.k17} {g.k17} {w.k17}")
        println(f"18: {a.k18} {g.k18} {w.k18}")
        println(f"19: {a.k19} {g.k19} {w.k19}")
        println(f"20: {a.k20} {g.k20} {w.k20}")
        println(f"21: {a.k21} {g.k21} {w.k21}")
        println(f"22: {a.k22} {g.k22} {w.k22}")
        println(f"23: {a.k23} {g.k23} {w.k23}")
        println(f"24: {a.k24} {g.k24} {w.k24}")
        println(f"25: {a.k25} {g.k25} {w.k25}")
        println(f"26: {a.k26} {g.k26} {w.k26}")
        println(f"27: {a.k27} {g.k27} {w.k27}")
        println(f"28: {a.k28} {g.k28} {w.k28}")
        println(f"29: {a.k29} {g.k29} {w.k29}")
        println(f"30: {a.k30} {g.k30} {w.k30}")
        println(f"31: {a.k31} {g.k31} {w.k31}")
        println(f"32: {a.k32} {g.k32} {w.k32}")
        println(f"33: {a.k33} {g.k33} {w.k33}")
        println(f"34: {a.k34} {g.k34} {w.k34}")
        println(f"35: {a.k35} {g.k35} {w.k35}")
        println(f"36: {a.k36} {g.k36} {w.k36}")
        println(f"37: {a.k37} {g.k37} {w.k37}")
        println(f"38: {a.k38} {g.k38} {w.k38}")
        println(f"39: {a.k39} {g.k39} {w.k39}")
        println(f"40: {a.k40} {g.k40} {w.k40}")
        println(f"41: {a.k41} {g.k41} {w.k41}")
        println(f"42: {a.k42} {g.k42} {w.k42}")
        println(f"43: {a.k43} {g.k43} {w.k43}")
        println(f"44: {a.k44} {g.k44} {w.k44}")
        println(f"45: {a.k45} {g.k45} {w.k45}")
        println(f"46: {a.k46} {g.k46} {w.k46}")
        println(f"47: {a.k47} {g.k47} {w.k47}")
        println(f"48: {a.k48} {g.k48} {w.k48}")
        println(f"small: {a.small} {g.small} {w.small}")
        println(f"real: {a.real} {g.real} {w.real}")
    }

    return 0
}

// OUT:      a
// OUT-NEXT: b
// OUT-NEXT: a
// OUT-NEXT: b
// OUT-NEXT: a
// OUT-NEXT: b
// OUT-NEXT: 0: 42 42 42
// OUT-NEXT: 1: -4 -4 -4
// OUT-NEXT: 2: 12 12 12
// OUT-NEXT: 3: 201 201 201
// OUT-NEXT: 4: 600 600 600
// OUT-NEXT: 5: -6 -6 -6
// OUT-NEXT: 6: 4 4 4
// OUT-NEXT: 7: 41 41 41
// OUT-NEXT: 8: 41 41 41
// OUT-NEXT: 9: 42 42 42
// OUT-NEXT: 10: 41 41 41
// OUT-NEXT: 11: -40 -40 -40
// OUT-NEXT: 12: 120 120 120
// OUT-NEXT: 13: 4 4 4
// OUT-NEXT: 14: -3 -3 -3
// OUT-NEXT: 15: 4 4 4
// OUT-NEXT: 16: 7 7 7
// OUT-NEXT: 17: 7 7 7
// OUT-NEXT: 18: 201 201 201
// OUT-NEXT: 19: 301 301 301
// OUT-NEXT: 20: 10 10 10
// OUT-NEXT: 21: 64 64 64
// OUT-NEXT: 22: 160 160 160
// OUT-NEXT: 23: 3 3 3
// OUT-NEXT: 24: 3 3 3
// OUT-NEXT: 25: 6 6 6
// OUT-NEXT: 26: 3 3 3
// OUT-NEXT: 27: 40 40 40
// OUT-NEXT: 28: 40 40 40
// OUT-NEXT: 29: 41 41 41
// OUT-NEXT: 30: 41 41 41
// OUT-NEXT: 31: 40 40 40
// OUT-NEXT: 32: 40 40 40
// OUT-NEXT: 33: 40 40 40
// OUT-NEXT: 34: 41 41 41
// OUT-NEXT: 35: -40 -40 -40
// OUT-NEXT: 36: 40 40 40
// OUT-NEXT: 37: 5 5 5
// OUT-NEXT: 38: 6 6 6
// OUT-NEXT: 39: 3 3 3
// OUT-NEXT: 40: -2 -2 -2
// OUT-NEXT: 41: 42 42 42
// OUT-NEXT: 42: 41 41 41
// OUT-NEXT: 43: 10 10 10
// OUT-NEXT: 44: 3 3 3
// OUT-NEXT: 45: 2 2 2
// OUT-NEXT: 46: 28 28 28
// OUT-NEXT: 47: 6 6 6
// OUT-NEXT: 48: 3 3 3
// OUT-NEXT: small: 12 12 12
// OUT-NEXT: real: 1.5 1.5 1.5
// OUT-NEXT: a
// OUT-NEXT: b
// OUT-NEXT: a
// OUT-NEXT: b
// OUT-NEXT: a
// OUT-NEXT: b
// OUT-NEXT: 0: 43 43 43
// OUT-NEXT: 1: -3 -3 -3
// OUT-NEXT: 2: 9 9 9
// OUT-NEXT: 3: 4 4 4
// OUT-NEXT: 4: 6 6 6
// OUT-NEXT: 5: -3 -3 -3
// OUT-NEXT: 6: 6 6 6
// OUT-NEXT: 7: 42 42 42
// OUT-NEXT: 8: 4 4 4
// OUT-NEXT: 9: 4 4 4
// OUT-NEXT: 10: 4 4 4
// OUT-NEXT: 11: -3 -3 -3
// OUT-NEXT: 12: 120 120 120
// OUT-NEXT: 13: 5 5 5
// OUT-NEXT: 14: -4 -4 -4
// OUT-NEXT: 15: 5 5 5
// OUT-NEXT: 16: 5 5 5
// OUT-NEXT: 17: 4 4 4
// OUT-NEXT: 18: 5 5 5
// OUT-NEXT: 19: 4 4 4
// OUT-NEXT: 20: 203 203 203
// OUT-NEXT: 21: 8 8 8
// OUT-NEXT: 22: 12 12 12
// OUT-NEXT: 23: 2 2 2
// OUT-NEXT: 24: 1 1 1
// OUT-NEXT: 25: 4 4 4
// OUT-NEXT: 26: 3 3 3
// OUT-NEXT: 27: 3 3 3
// OUT-NEXT: 28: 3 3 3
// OUT-NEXT: 29: 3 3 3
// OUT-NEXT: 30: 3 3 3
// OUT-NEXT: 31: 3 3 3
// OUT-NEXT: 32: 3 3 3
// OUT-NEXT: 33: 40 40 40
// OUT-NEXT: 34: 41 41 41
// OUT-NEXT: 35: -40 -40 -40
// OUT-NEXT: 36: 41 41 41
// OUT-NEXT: 37: 5 5 5
// OUT-NEXT: 38: 6 6 6
// OUT-NEXT: 39: 4 4 4
// OUT-NEXT: 40: -3 -3 -3
// OUT-NEXT: 41: 43 43 43
// OUT-NEXT: 42: 4 4 4
// OUT-NEXT: 43: 4 4 4
// OUT-NEXT: 44: 4 4 4
// OUT-NEXT: 45: 2 2 2
// OUT-NEXT: 46: 22 22 22
// OUT-NEXT: 47: 16 16 16
// OUT-NEXT: 48: 5 5 5
// OUT-NEXT: small: 6 6 6
// OUT-NEXT: real: 1.25 1.25 1.25

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --input-file=%t.out
