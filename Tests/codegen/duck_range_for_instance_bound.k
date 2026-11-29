// A loop over a range whose bound only the instance can type (a duck call
// in a mixin body) counts over that bound's type, or over the other bound's
// own type when it has one: exclusive and inclusive, either bound from the
// instance, both, a signed instance type, nested loops, `_`, break and
// continue.

class Host derives Mixin<Host> {
    fn n(self) -> usize { return 4; }
    fn lo(self) -> i64 { return -2; }
    fn hi(self) -> i64 { return 2; }
}

class <T: type> Mixin {
    inline fn dyn(self) -> *T { return unsafe (&self as *T); }

    pub fn count(self) -> i32 {
        var total = 0;
        for i in 0..self.dyn()->n() { total += 1; }
        return total;
    }

    pub fn sum_inclusive(self) -> usize {
        var total: usize = 0;
        for i in 1..=self.dyn()->n() { total += i; }
        return total;
    }

    pub fn signed_both(self) -> i64 {
        var total: i64 = 0;
        for i in self.dyn()->lo()..self.dyn()->hi() { total += i * 10; }
        return total;
    }

    pub fn typed_begin(self) -> usize {
        const start: usize = 2;
        var total: usize = 0;
        for i in start..self.dyn()->n() { total += i; }
        return total;
    }

    pub fn nested(self) -> i32 {
        var total = 0;
        for i in 0..self.dyn()->n() {
            for j in 0..i { total += 1; }
            for k in 0..self.dyn()->n() { total += 10; }
        }
        return total;
    }

    pub fn discard(self) -> i32 {
        var total = 0;
        for _ in 0..self.dyn()->n() { total += 2; }
        return total;
    }

    pub fn stops(self) -> i32 {
        var total = 0;
        for i in 0..self.dyn()->n() {
            if i == 1 { continue; }
            if i == 3 { break; }
            total += 1;
        }
        return total;
    }
}

fn main() -> i32 {
    var h = Host();
    if h.count() != 4 { return 1; }
    if h.sum_inclusive() != 10 { return 2; }
    if h.signed_both() != -20 { return 3; }
    if h.typed_begin() != 5 { return 4; }
    if h.discard() != 8 { return 5; }
    if h.stops() != 2 { return 6; }
    if h.nested() != 166 { return 7; }
    return 0;
}

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -rf %t.d && rm -f %t.exe
// RUN: %kairo -fduck-generics %s -o %t.exe --cache-dir %t.d 2>&1 | %FileCheck %s --allow-empty
// RUN: %t.exe
// CHECK-NOT: warning
// CHECK-NOT: error
