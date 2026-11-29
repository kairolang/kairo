// A range value whose bound only the instance can type (a duck call in a
// mixin body) is a Range of the other bound's own type, or of the element
// type of the range the context expects: stored in a local, declared,
// passed, returned, inclusive, with both bounds from the instance, and
// with a nullable other bound proven non-null.
// A typed bound is what a range argument needs: arguments are typed before
// the parameter that would type a literal bound is chosen.

class Host derives Mixin<Host> {
    fn n(self) -> usize { return 4; }
    fn lo(self) -> usize { return 1; }
}

class <T: type> Mixin {
    inline fn dyn(self) -> *T { return unsafe (&self as *T); }

    fn take(self, r: Range<usize>) -> i32 {
        var t = 0;
        for i in r { t += 1; }
        return t;
    }

    fn make(self) -> Range<usize> {
        return 0..self.dyn()->n();
    }

    pub fn typed_begin(self) -> i32 {
        var total = 0;
        var k: usize = 1;
        var r = k..self.dyn()->n();
        for i in r { total += 1; }
        return total;
    }

    pub fn cast_begin(self) -> i32 {
        var total = 0;
        var r = 0 as usize..=self.dyn()->n();
        for i in r { total += 1; }
        return total;
    }

    pub fn declared(self) -> i32 {
        var total = 0;
        var r: Range<usize> = 0..self.dyn()->n();
        for i in r { total += 1; }
        return total;
    }

    pub fn both(self) -> i32 {
        var total = 0;
        var r: Range<usize> = self.dyn()->lo()..self.dyn()->n();
        for i in r { total += 1; }
        return total;
    }

    pub fn passed(self) -> i32 {
        return self.take(0 as usize..self.dyn()->n());
    }

    pub fn narrowed(self) -> i32 {
        var total = 0;
        var k: usize? = 2;
        if k? {
            var r = k..self.dyn()->n();
            for i in r { total += 1; }
            var s = "abcdef";
            total += s[k..self.dyn()->n()].size() as i32;
        }
        return total;
    }

    pub fn returned(self) -> i32 {
        var total = 0;
        for i in self.make() { total += 1; }
        return total;
    }
}

fn main() -> i32 {
    var h = Host();
    if h.typed_begin() != 3 { return 1; }
    if h.cast_begin() != 5 { return 2; }
    if h.declared() != 4 { return 3; }
    if h.both() != 3 { return 4; }
    if h.passed() != 4 { return 5; }
    if h.returned() != 4 { return 6; }
    if h.narrowed() != 4 { return 7; }
    return 0;
}

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -rf %t.d && rm -f %t.exe
// RUN: %kairo -fduck-generics %s -o %t.exe --cache-dir %t.d 2>&1 | %FileCheck %s --allow-empty
// RUN: %t.exe
// CHECK-NOT: warning
// CHECK-NOT: error
