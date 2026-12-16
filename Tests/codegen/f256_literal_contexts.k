// A literal gets the same f256 / f512 value wherever it takes that type: each
// case holds a literal in one place a literal is typed (a suffix, a variable,
// an argument, an operand, a field or parameter default, a global, a return,
// an array or record initializer, a closure, a macro, an f-string hole) and
// compares its encoding with the library's literal parser (F256::lit_,
// F512::lit_) run on the same digits while the program runs.

import num::f256_t::F256
import num::f512_t::F512
import std::io

macro tenth!() { 0.1 }
macro same!(x) { x }

var scale: f256 = 3.25e100

class Box {
    pub var v: f256 = 1e-30
}

class <T> GBox {
    pub var v: f512 = 0.3

    pub fn pick(self, x: T) -> T {
        return x
    }
}

struct Pair {
    pub var a: f256
    pub var b: f512
}

fn id256(x: f256) -> f256 {
    return x
}

fn scaled(x: f256 = 1e-5) -> f256 {
    return x
}

fn ret512() -> f512 {
    return 1e-1000
}

fn ov(x: f256) -> u256 {
    return x.to_bits()
}

fn ov(x: f64) -> u256 {
    return 0
}

fn ref256(const s: string) -> u256 {
    var r: u256 = 0
    unsafe {
        var *p = s.data() as unsafe *const __builtin_c_char as *const __builtin_c_char
        r = F256::lit_(p, s.size()).to_bits()
    }

    return r
}

fn ref512(const s: string) -> u512 {
    var r: u512 = 0
    unsafe {
        var *p = s.data() as unsafe *const __builtin_c_char as *const __builtin_c_char
        r = F512::lit_(p, s.size()).to_bits()
    }

    return r
}

fn same256(const name: string, got: u256, const digits: string) {
    var want = ref256(digits)
    if got == want {
        io::println(f"{name} ok")
    } else {
        io::println(f"{name} FAIL {got:x} {want:x}")
    }
}

fn same512(const name: string, got: u512, const digits: string) {
    var want = ref512(digits)
    if got == want {
        io::println(f"{name} ok")
    } else {
        io::println(f"{name} FAIL {got:x} {want:x}")
    }
}

fn main() -> i32 {
    var flag = scale > 0.0
    same256("suffix", 1.5f256.to_bits(), "1.5")
    var x: f256 = 0.1
    same256("variable", x.to_bits(), "0.1")
    same256("int-suffix", 7f256.to_bits(), "7.0")
    var y: f256 = 5
    same256("int-variable", y.to_bits(), "5.0")
    var z: f256 = 123456789012345678901234567890123456789012345678901234567890
    same256(
        "wide-int",
        z.to_bits(),
        "123456789012345678901234567890123456789012345678901234567890.0",
    )

    var h = 1e5000
    same256("unsuffixed-f256", h.to_bits(), "1e5000")
    var v = 1e100000
    same512("unsuffixed-f512", v.to_bits(), "1e100000")
    same256("hex", 0x1.8p3f256.to_bits(), "0x1.8p3")
    same512("hex-f512", 0x1.ffffp-100f512.to_bits(), "0x1.ffffp-100")
    same256("separators", 1_000.000_1f256.to_bits(), "1000.0001")
    same256("subnormal", 0x1p-262378f256.to_bits(), "0x1p-262378")
    same256("overflow", 1.62e78913f256.to_bits(), "1.62e78913")
    same256(
        "long",
        3.14159265358979323846264338327950288419716939937510582097494459230781640628620899862803482534211706f256.to_bits(),
        "3.14159265358979323846264338327950288419716939937510582097494459230781640628620899862803482534211706",
    )

    same256("argument", id256(0.2).to_bits(), "0.2")
    var r: f256 = 0.0
    r = r + 0.3
    same256("operand", r.to_bits(), "0.3")
    var w = __builtin_bitcast<f256, u256>(ref256("0.7"))
    io::println(f"compare {if (w == 0.7) => ("ok") else => "FAIL"}")
    same256("field", Box().v.to_bits(), "1e-30")
    same512("generic-field", GBox<i32>().v.to_bits(), "0.3")
    same256("default-arg", scaled().to_bits(), "1e-5")
    same512("return", ret512().to_bits(), "1e-1000")
    same256("global", scale.to_bits(), "3.25e100")
    var arr: [f256; 2] = [0.1, 0.25]
    same256("array", arr[1].to_bits(), "0.25")
    var c: f256 = if (flag) => (0.4) else => 0.6
    same256("if", c.to_bits(), "0.4")
    var f = fn() -> f256 {
        return 0.5e-7
    }

    same256("closure", f().to_bits(), "0.5e-7")
    var pr = Pair { a: 0.11, b: 0.12 }
    same256("record-a", pr.a.to_bits(), "0.11")
    same512("record-b", pr.b.to_bits(), "0.12")
    same256("overload", ov(1e5000), "1e5000")
    var m: f256 = tenth!()
    same256("macro", m.to_bits(), "0.1")
    same256("macro-arg", same!(0.3f256).to_bits(), "0.3")
    var n: f256 = -2.5e-10
    same256("negated", (-n).to_bits(), "2.5e-10")
    io::println(f"fstring {1.5f256} {0.1f512}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK: suffix ok
// CHECK-NEXT: variable ok
// CHECK-NEXT: int-suffix ok
// CHECK-NEXT: int-variable ok
// CHECK-NEXT: wide-int ok
// CHECK-NEXT: unsuffixed-f256 ok
// CHECK-NEXT: unsuffixed-f512 ok
// CHECK-NEXT: hex ok
// CHECK-NEXT: hex-f512 ok
// CHECK-NEXT: separators ok
// CHECK-NEXT: subnormal ok
// CHECK-NEXT: overflow ok
// CHECK-NEXT: long ok
// CHECK-NEXT: argument ok
// CHECK-NEXT: operand ok
// CHECK-NEXT: compare ok
// CHECK-NEXT: field ok
// CHECK-NEXT: generic-field ok
// CHECK-NEXT: default-arg ok
// CHECK-NEXT: return ok
// CHECK-NEXT: global ok
// CHECK-NEXT: array ok
// CHECK-NEXT: if ok
// CHECK-NEXT: closure ok
// CHECK-NEXT: record-a ok
// CHECK-NEXT: record-b ok
// CHECK-NEXT: overload ok
// CHECK-NEXT: macro ok
// CHECK-NEXT: macro-arg ok
// CHECK-NEXT: negated ok
// CHECK-NEXT: fstring 1.5 0.1
