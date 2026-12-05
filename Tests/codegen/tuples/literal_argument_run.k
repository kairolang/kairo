// A tuple literal argument whose elements wait for a type takes the
// parameter's tuple: each element holds the value it was written with.

class Box {
    var n: i32 = 0

    fn Box(self, t: (i32?, i32)) {
        self.n = (t.0 ?? 100) + t.1
    }

    fn add(self, t: (i32?, i32)) -> i32 {
        return self.n + (t.0 ?? 1000) + t.1
    }
}

fn first(t: (i32?, i32)) -> i32 {
    return (t.0 ?? 10) + t.1
}

fn narrow(t: (u8, i64)) -> i64 {
    return (t.0 as i64) + t.1
}

fn nested(t: ((i32?, i32), i32)) -> i32 {
    var inner = t.0
    return (inner.0 ?? 20) + inner.1 + t.1
}

fn pick(t: (i32?, i32)) -> i32 {
    return 1
}

fn pick(t: (i32, i32)) -> i32 {
    return 2
}

fn <T> deduce(t: (T?, i32), x: T) -> T {
    return t.0 ?? x
}

fn back() -> (i32?, i32) {
    return (null, 4)
}

fn main() -> i32 {
    var s = first((null, 2))     // 12
    s += first((5, 2))           // 7: 19
    s += narrow((1, 2)) as i32   // 3: 22
    s += nested(((null, 1), 2))  // 23: 45
    s += pick((null, 2))         // 1: 46
    var b = Box((null, 3))       // n = 103
    s += b.add((null, 4)) - 1000 // 107: 153
    var x: i64 = 7
    s += deduce((null, 1), x) as i32 // 7: 160
    var r = back()
    s += (r.0 ?? 30) + r.1 // 34: 194
    return s
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: error

// REQUIRES: clang
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 194
