// A hole in a generic body formats its value as the concrete hole does,
// whether the value's `repr()` or `op as` to string is declared in the
// type's body or in an `extend` block: repr first, from either place, then
// op as, then the address form. An `op as` to another type is no
// formatter. Each line prints the concrete hole, then the generic one.

import std::io::*

struct ExtRepr {
    var n: i32
}

extend ExtRepr {
    pub fn repr(const self) -> string {
        return f"ER{self.n}"
    }
}

struct ExtReprConst {
    var n: i32
}

extend ExtReprConst {
    pub fn repr(const self) -> string {
        return f"ERC{self.n}"
    }
}

struct ExtAs {
    var n: i32
}

extend ExtAs {
    pub fn op as(const self) -> string {
        return f"EA{self.n}"
    }
}

class BodyRepr {
    pub var n: i32 = 0

    fn BodyRepr(self, n: i32) {
        self.n = n
    }

    pub fn repr(const self) -> string {
        return f"BR{self.n}"
    }
}

class ExtClass {
    pub var n: i32 = 0

    fn ExtClass(self, n: i32) {
        self.n = n
    }
}

extend ExtClass {
    pub fn repr(const self) -> string {
        return f"EC{self.n}"
    }
}

struct BodyAsExtRepr {
    var n: i32
    fn op as(self) -> string {
        return "opas"
    }
}

extend BodyAsExtRepr {
    pub fn repr(const self) -> string {
        return "repr"
    }
}

class ExtAsInt {
    pub var n: i32
}

extend ExtAsInt {
    fn op as(self) -> i32 {
        return self.n
    }
}

class Plain {
    pub var n: i32
}

fn <T> show(x: T) -> string {
    return f"{x}"
}

fn <T> both(x: T, y: T) -> string {
    return f"{x}|{y}"
}

fn main() -> i32 {
    var a = ExtRepr { n: 1 }
    var b = ExtReprConst { n: 2 }
    var c = ExtAs { n: 3 }
    var d = BodyRepr(4)
    var e = ExtClass(5)
    var f = BodyAsExtRepr { n: 6 }
    var g = ExtAsInt { n: 7 }
    var h = Plain { n: 8 }
    println(f"ext repr: {a} {show(a)}")
    println(f"ext const repr: {b} {show(b)}")
    println(f"ext op as: {c} {show(c)}")
    println(f"body repr: {d} {show(d)}")
    println(f"ext class repr: {e} {show(e)}")
    println(f"ext repr over body op as: {f} {show(f)}")
    println(f"two holes: {both(a, ExtRepr { n: 9 })}")
    println(f"op as to i32: {g}")
    println(f"op as to i32 generic: {show(g)}")
    println(f"neither: {h}")
    println(f"neither generic: {show(h)}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      ext repr: ER1 ER1
// CHECK-NEXT: ext const repr: ERC2 ERC2
// CHECK-NEXT: ext op as: EA3 EA3
// CHECK-NEXT: body repr: BR4 BR4
// CHECK-NEXT: ext class repr: EC5 EC5
// CHECK-NEXT: ext repr over body op as: repr repr
// CHECK-NEXT: two holes: ER1|ER9
// CHECK-NEXT: op as to i32: {{[A-Za-z]+}} @ 0x{{[0-9a-f]+}}
// CHECK-NEXT: op as to i32 generic: {{[A-Za-z]+}} @ 0x{{[0-9a-f]+}}
// CHECK-NEXT: neither: {{[A-Za-z]+}} @ 0x{{[0-9a-f]+}}
// CHECK-NEXT: neither generic: {{[A-Za-z]+}} @ 0x{{[0-9a-f]+}}
