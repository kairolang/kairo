// A class with a constructor stores its fields in the order that leaves
// the least padding too. The constructor's statements run in the order
// written, a `const` field it initializes included: each is built from
// the value the body gave it, whichever field is stored first.

var ticks: u64 = 0

fn t64() -> u64 {
    ticks += 1
    return ticks
}

class Rec {
    pub const a: u8
    pub const b: u64
    pub const c: u8

    fn Rec(self, x: u8) {
        self.a = x
        self.b = (x as u64) * 2
        self.c = x + 1
    }
}

class Seq {
    pub const a: u8
    pub const b: u64
    pub var c:   u8 = 9
    pub const d: u64

    fn Seq(self) {
        self.a = t64() as u8
        self.b = t64()
        self.d = t64()
    }
}

class Plain {
    pub var tag:  u8
    pub var id:   u64
    pub var flag: bool
    pub var hash: u32

    fn Plain(self, id: u64) {
        self.tag  = 1
        self.id   = id
        self.flag = true
        self.hash = 7
    }
}

fn main() -> i32 {
    if sizeof Rec != 16 { return 1 }
    if sizeof Seq != 24 { return 2 }
    if sizeof Plain != 16 { return 3 }

    var r = Rec(4)
    if (r.a != 4) || (r.b != 8) || (r.c != 5) { return 10 }
    var *pr = &r
    if ((&r.b as usize) - (pr as usize)) != 0 { return 11 }
    if ((&r.a as usize) - (pr as usize)) != 8 { return 12 }

    var s = Seq()
    if (s.a != 1) || (s.b != 2) || (s.c != 9) || (s.d != 3) { return 13 }

    var p = Plain(42)
    if (p.tag != 1) || (p.id != 42) || (!p.flag) || (p.hash != 7) { return 14 }
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// The mem-initializers are written in storage order: the first one written
// is the first one run, and it is the one that runs the constructor's body.
// RUN: { %kairo %s --print-ir-no-deps 2>&1 || true; } | %FileCheck %s --check-prefix=CXX
// CXX: Rec::Rec(__kairo_ci0 && __kairo_s, {{.*}}): b(this->__kairo_ctor_pre0({{.*}}).b.take()), a(__kairo_s.a.take()), c(__kairo_s.c.take())

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
