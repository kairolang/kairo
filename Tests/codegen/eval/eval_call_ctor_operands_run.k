// An eval call made at run time whose receiver or argument is an eval
// class's constructor call on constants runs at compile time: none of its
// operands is bound to a run-time local ahead of it, which would leave the
// call no constant expression. A constructor that runs at run time still
// has its operands evaluated left to right.
class Pt {
    pub var x: i32

    pub eval fn Pt(self, x: i32) {
        self.x = x
    }

    pub eval fn op + (const self, o: Pt) -> Pt {
        return Pt(self.x + self.x + o.x)
    }

    pub eval fn plus(const self, o: Pt) -> Pt {
        return Pt(self.x + o.x)
    }
}

extend Pt {
    pub eval fn scaled2(const self) -> i32 {
        return self.x * 2
    }

    pub eval fn join(const self, o: Pt) -> Pt {
        return Pt(self.x + o.x)
    }

    pub eval static fn add(a: Pt, b: Pt) -> Pt {
        return Pt(a.x + b.x)
    }
}

eval A: Pt = Pt(3)

class Q {
    pub var v: i32

    pub fn Q(self, v: i32) {
        self.v = v
    }

    pub fn plus(const self, o: Q) -> Q {
        return Q(self.v * 10 + o.v)
    }
}

class Log {
    pub var seen: i32 = 0

    fn next(self, d: i32) -> i32 {
        self.seen = self.seen * 10 + d
        return d
    }
}

fn main() -> i32 {
    var r: i32 = 0
    if (Pt(1) + Pt(2)).x == 4 { r += 11 }
    if Pt(1).plus(Pt(2)).x == 3 { r += 11 }
    if Pt::add(Pt(1), Pt(2)).x == 3 { r += 11 }
    if Pt(1).join(Pt(2)).x == 3 { r += 11 }
    if Pt(5).scaled2() == 10 { r += 11 }
    if Pt::add(Pt(1).plus(A), Pt(2) + A).x == 11 { r += 11 }

    // run-time constructors: receiver, then argument, then the call beside
    var s = Log()
    var q = Q(s.next(1)).plus(Q(s.next(2)))
    var t = Pt(1).plus(Pt(2)).x + s.next(3)
    if s.seen == 123 && q.v == 12 && t == 6 { r += 11 }
    return r
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 77
