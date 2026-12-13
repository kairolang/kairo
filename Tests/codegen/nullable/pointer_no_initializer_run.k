// Which pointers start out null with no initializer: `*T?` and `unsafe *T`
// keep the null default, as a local, a field and an array element. A safe
// `*T` has none (sema/check/safe_pointer_no_default.k): a local assigned
// later on every path runs, and a field is set by the constructor.

class Holder {
    pub var o: *i32?
    pub var r: unsafe *i32
    pub var p: *i32
    fn Holder(self, p: *i32) { self.p = p }
}

fn pick(c: bool, a: *i32, b: *i32) -> *i32 {
    var p: *i32
    if c { p = a } else { p = b }
    return p
}

fn main() -> i32 {
    var n = 0
    var o: *i32?
    var r: unsafe *i32
    var os: [*i32?; 2]
    if (o == null) && (r == &null) { n += 1 }                    // 1
    if (os[0] == null) && (os[1] == null) { n += 1 }             // 2
    var x = 5
    var y = 7
    var h = Holder(&x)
    if (h.o == null) && (h.r == &null) && (*h.p == 5) { n += 1 } // 3
    if (*pick(true, &x, &y) == 5) && (*pick(false, &x, &y) == 7) { n += 1 } // 4
    o = &y
    if (o != null) && (*unwrap!(o) == 7) { n += 1 }              // 5
    return n
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 5
