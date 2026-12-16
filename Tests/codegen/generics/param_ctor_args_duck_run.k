// `T(args)` on a `: type` parameter, the regime each instance checks: no
// bound speaks for the construction, so the arguments reach the instance's
// own constructor as written, whatever count it takes.

fn <T: type> pair() -> T {
    return T(1, 2)
}

fn <T: type> single() -> T {
    return T(5)
}

class Sum {
    pub var s: i32
    pub fn Sum(self, a: i32, b: i32) { self.s = a + b }
}

class Twice {
    pub var s: i32
    pub fn Twice(self, a: i32) { self.s = a * 2 }
}

fn main() -> i32 {
    var a = pair<Sum>()
    var b = single<Twice>()
    return a.s + b.s
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: { %kairo -fduck-generics %s -o %t.exe --cache-dir %t.d 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: error [
// RUN: %t.exe; test $? -eq 13
