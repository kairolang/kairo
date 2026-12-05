// A safe call's arguments read the places its `?.` prefixes proved: a
// chain `a?.b?.get(a.c, a.b.d)` and a field path `o.s?.add(o.s.v)`. Each
// argument runs only on the path where every prefix held a value, and
// the result is null on any other.

class B {
    pub var d: i32 = 5
    fn get(const self, k: i32, j: i32) -> i32 {
        return self.d + k + j
    }
}

class A {
    pub var c: i32 = 1
    pub var b: B?  = null
}

class S {
    pub var v: i32 = 3
    fn add(const self, k: i32) -> i32 {
        return self.v + k
    }
}

class O {
    pub var s: S? = null
}

fn chain(a: A?) -> i32 {
    var r? = a?.b?.get(a.c, a.b.d)
    return r ?? 100
}

fn field_path(o: O) -> i32 {
    var r? = o.s?.add(o.s.v)
    return r ?? 1000
}

fn main() -> i32 {
    var full = A()
    full.b = B()
    var o = O()
    var p = O()
    p.s = S()
    // 11 + 100 + 100 + 1000 + 6
    var t = chain(full) + chain(A()) + chain(null)
    t += field_path(o) + field_path(p)
    return if (t == 1217) => 0 else => 1
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
