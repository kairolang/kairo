// A range argument with a bound only the instance can type (a duck call in
// a mixin body) takes its parameter's range type, as a literal range does:
// exclusive and inclusive, both bounds from the instance, another integer
// element, the open forms, a named argument, and a generic parameter that
// another argument or the written list gives.

class Host derives Mixin<Host> {
    fn n(self) -> usize { return 4; }
    fn lo(self) -> usize { return 1; }
    fn count(self) -> i32 { return 4; }
}

class <T: type> Mixin {
    inline fn dyn(self) -> *T { return unsafe (&self as *T); }

    fn take(self, r: Range<usize>) -> i32 {
        var t = 0;
        for i in r { t += 1; }
        return t;
    }

    fn narrow(self, r: Range<i32>) -> i32 {
        var t = 0;
        for i in r { t += 1; }
        return t;
    }

    fn front(self, r: RangeTo<usize>) -> i32 {
        var s = "abcdef";
        return s[r].size() as i32;
    }

    fn back(self, r: RangeFrom<usize>) -> i32 {
        var s = "abcdef";
        return s[r].size() as i32;
    }

    fn <U> width(self, x: U, r: Range<U>) -> i32 {
        return sizeof(U) as i32;
    }

    pub fn exclusive(self) -> i32 { return self.take(0..self.dyn()->n()); }
    pub fn inclusive(self) -> i32 { return self.take(1..=self.dyn()->n()); }
    pub fn both(self) -> i32 { return self.take(self.dyn()->lo()..self.dyn()->n()); }
    pub fn computed(self) -> i32 { return self.take(0..self.dyn()->n() - 1); }
    pub fn other_int(self) -> i32 { return self.narrow(0..self.dyn()->count()); }
    pub fn to(self) -> i32 { return self.front(..self.dyn()->n()); }
    pub fn from(self) -> i32 { return self.back(self.dyn()->lo()..); }
    pub fn named(self) -> i32 { return self.take(r: 0..self.dyn()->n()); }

    pub fn inferred(self) -> i32 {
        var z: usize = 0;
        return self.width(z, 0..self.dyn()->n());
    }

    pub fn written(self) -> i32 {
        return self.width<usize>(0, 0..self.dyn()->n());
    }
}

fn main() -> i32 {
    var h = Host();
    if h.exclusive() != 4 { return 1; }
    if h.inclusive() != 4 { return 2; }
    if h.both() != 3 { return 3; }
    if h.computed() != 3 { return 4; }
    if h.other_int() != 4 { return 5; }
    if h.to() != 4 { return 6; }
    if h.from() != 5 { return 7; }
    if h.named() != 4 { return 8; }
    if h.inferred() != 8 { return 9; }
    if h.written() != 8 { return 10; }
    return 0;
}

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -rf %t.d && rm -f %t.exe
// RUN: %kairo -fduck-generics %s -o %t.exe --cache-dir %t.d 2>&1 | %FileCheck %s --allow-empty
// RUN: %t.exe
// CHECK-NOT: warning
// CHECK-NOT: error
