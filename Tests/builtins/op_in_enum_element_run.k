// XFAIL: *
// Waiting on: a plain enum is not Eq (SC162E "'C' does not conform to 'Eq'")
// though `C::B == C::B` compiles; `x in v` on a vector of an enum needs the
// element to be Eq. When it XPASSes, delete the XFAIL line.

enum C { R, G, B }

fn main() -> i32 {
    var v: [C] = [C::R, C::B]
    if !(C::B in v) || C::G in v {
        return 10
    }

    var s: {C} = {C::R}
    if !(C::R in s) || C::B in s {
        return 11
    }

    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.o2.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
// RUN: %kairo %s -O2 -o %t.o2.exe --cache-dir %t.d
// RUN: %t.o2.exe
