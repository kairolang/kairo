// A constructor whose parameter is written as the argument's type outranks
// the one that reaches the same type through the record's parameter. An untyped
// integer literal ties every integer and float constructor, so a record with
// both has no choice to make for it (see generic_ctor_literal_numeric_ambiguous).
class <T> Sw {
    pub var kind: i32
    pub fn Sw(self, a: T) {
        self.kind = 1
    }

    pub fn Sw(self, a: string) {
        self.kind = 2
    }

    pub fn Sw(self, a: i64) {
        self.kind = 3
    }

    pub fn Sw(self, a: f64) {
        self.kind = 4
    }
}

fn <T> pick(a: T) -> i32 {
    return 1
}

fn pick(a: string) -> i32 {
    return 2
}

fn main() -> i32 {
    var x: i64 = 3
    var y: i32 = 3
    var s      = Sw("x")
    var i      = Sw(5i64)
    var f      = Sw(1.5)
    var tx     = Sw(x)
    var ty     = Sw(y)
    var w      = Sw<i64>("x")
    var wy     = Sw<i32>(y)
    var wz     = Sw<string>("x")
    var ok     = s.kind == 2 && i.kind == 3 && f.kind == 4 && tx.kind == 3 && ty.kind == 1
    ok = ok
        && w.kind == 2
        && wy.kind == 1
        && wz.kind == 2
        && pick("x") == 2
        && pick(4) == 1
        && pick<string>("x") == 2
    return if (ok) => (0) else => 1
}

// --- lit wiring -----------------------------------------------------------
// XFAIL until a constructor written as the argument's type beats one written
// with the record's parameter at the instance (Sw(a: string) over Sw(a: T)),
// without turning a copy or move constructor's Self into a template. When it
// XPASSes, delete the XFAIL.
// XFAIL: *
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe
