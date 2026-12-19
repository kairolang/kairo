// `x as U?` from a `T?` in a generic body lifts as it does from a concrete
// one: the value's conversion is read from a bound's `op as` or a record's
// own, and null stays null. The conversion a bound grants takes the value
// of each instance; a place the cast reads (a field) is tested once.

import std::io

interface ToI64 {
    fn op as(self) -> i64
}

class Temp impl ToI64 {
    var v: i32
    fn op as(self) -> i64 {
        return (self.v as i64) * 10
    }
}

class <T> Wrap {
    var v: T
    fn op as(self) -> i64 {
        return 7
    }
}

class <T impl ToI64> Slot {
    var v: T?
    fn get(self) -> i64? {
        return self.v as i64?
    }
}

fn <T impl ToI64> lift_bound(x: T?) -> i64? {
    return x as i64?
}

fn <T> lift_wrap(x: Wrap<T>?) -> i64? {
    return x as i64?
}

fn <T impl ToI64> lift_proven(x: T?) -> i64 {
    if x? {
        return x as i64? ?? -2
    }

    return -1
}

fn main() -> i32 {
    var t:  Temp? = Temp { v: 4 }
    var tn: Temp? = null
    var a?        = lift_bound(t)
    var an?       = lift_bound(tn)
    io::println(f"bound {a ?? -1} {an?}")

    var w:  Wrap<i32>? = Wrap<i32> { v: 1 }
    var wn: Wrap<i32>? = null
    var b?             = lift_wrap(w)
    var bn?            = lift_wrap(wn)
    io::println(f"wrap {b ?? -1} {bn?}")

    var ws: Wrap<string>? = Wrap<string> { v: "s" }
    var c?                = lift_wrap(ws)
    io::println(f"wrap string {c ?? -1}")

    var sl  = Slot<Temp> { v: t }
    var sn  = Slot<Temp> { v: null }
    var d?  = sl.get()
    var dn? = sn.get()
    io::println(f"field {d ?? -1} {dn?}")

    io::println(f"proven {lift_proven(t)} {lift_proven(tn)}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --check-prefix=OUT
// OUT:      bound 40 false
// OUT-NEXT: wrap 7 false
// OUT-NEXT: wrap string 7
// OUT-NEXT: field 40 false
// OUT-NEXT: proven 40 -1
