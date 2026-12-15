// A safe and an unsafe method with the same parameters, each in its own
// `extend` block of one type, are two overloads as they are inside one
// block: a bare call runs the safe one, `unsafe c.f()` the unsafe one.
// Either block may come first. Which one ran is printed.

import std::io::println

class C {
    pub var v: i32 = 1
}

extend C {
    fn get(self) -> i32 { println("get safe"); return self.v }
}

extend C {
    fn get(self) unsafe -> i32 { println("get unsafe"); return self.v }
}

extend C {
    fn put(self, x: i32) unsafe { println("put unsafe"); self.v = x }
}

extend C {
    fn put(self, x: i32) { println("put safe"); self.v = x }
}

fn main() -> i32 {
    var c = C()
    var a = c.get()
    var b = unsafe c.get()
    c.put(2)
    unsafe c.put(3)
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty --implicit-check-not="error [" --implicit-check-not="warning ["
// DIAG-NOT: {{.}}
// RUN: rm -f %t.exe
// RUN: { %kairo %s -o %t.exe 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty --implicit-check-not="error [" --implicit-check-not="warning ["
// RUN: %t.exe | %FileCheck %s
// CHECK: get safe
// CHECK-NEXT: get unsafe
// CHECK-NEXT: put safe
// CHECK-NEXT: put unsafe
