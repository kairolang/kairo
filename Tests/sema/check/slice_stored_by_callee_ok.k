// A slice argument is accepted when nothing keeps a view of a temporary
// past the statement: the callee only reads it, copies the elements, or
// stores it into its own by-value parameter or a local; the argument is a
// `var`; or the object it is stored into is itself a temporary. The
// program runs and sums what it reads.

var kept: [i32;] = [0]
var owned: [i32] = []

fn keep(s: [i32;]) { kept = s }
fn keep_copy(s: [i32;]) { owned = s.to_vec() }
fn count(s: [i32;]) -> i32 = s.size() as i32

struct Box {
    pub var s: [i32;]
}

fn into_own(b: Box, s: [i32;]) -> i32 {
    var c = b
    c.s = s
    b.s = s
    return c.s.size() as i32 + b.s.size() as i32
}

fn into_local(s: [i32;]) -> i32 {
    var t = s
    var u = Box { s: t }
    return u.s.size() as i32
}

class Holder {
    pub var s: [i32;]
    fn Holder(self, s: [i32;]) { self.s = s }
    fn set(self, s: [i32;]) { self.s = s }
    fn size(const self) -> i32 = self.s.size() as i32
}

fn main() -> i32 {
    var total = 0
    var lit: [i32;] = [1, 2]
    keep(lit)
    keep_copy([3, 4, 5])
    total += owned.size() as i32
    total += count([6])
    total += into_own(Box { s: kept }, [7, 8])
    total += into_local([9])
    total += Holder([10]).size()
    Holder([11]).set([12])
    return total + kept.size() as i32
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --allow-empty --implicit-check-not="error [" --implicit-check-not="warning ["
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe; test $? -eq 12
