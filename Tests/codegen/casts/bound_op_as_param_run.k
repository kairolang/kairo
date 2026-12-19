// A cast in a generic body reads the conversion from a bound whose `op as`
// returns another type parameter: `T impl To<U>` declares `op as -> U`, and
// `U` there is the function's own. Plain, into a nullable, and lifted from a
// nullable (null stays null, a value converts); each called with every
// argument deduced and with the arguments written.

import std::io

interface <U> To {
    fn op as(self) -> U
}

class Temp impl To<i64> {
    var v: i32
    fn op as(self) -> i64 {
        return (self.v as i64) * 10
    }
}

class Name impl To<string> {
    var n: i32
    fn op as(self) -> string {
        return f"n{self.n}"
    }
}

fn <T impl To<U>, U> plain_into(x: T, out: *U) {
    *out = x as U
}

fn <T impl To<U>, U> nullable_target(x: T, dflt: U) -> U? {
    return x as U?
}

fn <T impl To<U>, U> lifted_or(x: T?, dflt: U) -> U {
    return (x as U?) ?? dflt
}

fn <T impl To<U>, U> lifted(x: T?) -> U? {
    return x as U?
}

fn <T impl To<i64>> concrete_bound(x: T) -> i64 {
    return x as i64
}

fn main() -> i32 {
    var t:  Temp? = Temp { v: 4 }
    var tn: Temp? = null
    var d:  i64   = -1

    var p: i64 = 0
    plain_into(Temp { v: 2 }, &p)
    io::println(f"plain {p}")

    var q: i64 = 0
    plain_into<Temp, i64>(Temp { v: 3 }, &q)
    io::println(f"plain written {q}")

    var a? = nullable_target(Temp { v: 5 }, d)
    io::println(f"nullable target {a ?? -9}")

    io::println(f"lifted inferred {lifted_or(t, d)} {lifted_or(tn, d)}")

    var w?  = lifted<Temp, i64>(t)
    var wn? = lifted<Temp, i64>(tn)
    io::println(f"lifted written {w ?? -9} {wn?}")

    var nm: Name? = Name { n: 8 }
    var s?        = lifted<Name, string>(nm)
    io::println(f"second instance {s ?? "none"}")

    io::println(f"concrete {concrete_bound(Temp { v: 6 })}")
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
// OUT:      plain 20
// OUT-NEXT: plain written 30
// OUT-NEXT: nullable target 50
// OUT-NEXT: lifted inferred 40 -1
// OUT-NEXT: lifted written 40 false
// OUT-NEXT: second instance n8
// OUT-NEXT: concrete 60
