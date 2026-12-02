// A generic method's default, on a generic class and on a plain one, called
// from a generic body with arguments that still name the body's parameter.

class <T> Box {
    pub var v: T
    fn Box(self, v: T) { self.v = v }
    pub fn <U> pick(const self, u: U, k: i32 = 5) -> i32 { return k }
}

class Plain {
    pub var n: i32
    fn Plain(self) { self.n = 0 }
    pub fn <U> pick(const self, u: U, k: i32 = 6) -> i32 { return k }
}

fn <V> on_box(const b: Box<i32>, v: V) -> i32 { return b.pick(v) }
fn <V> on_dep_box(const b: Box<V>, v: V) -> i32 { return b.pick(v) }
fn <V> on_plain(const p: Plain, v: V) -> i32 { return p.pick(v) }

fn main() -> i32 {
    var b = Box<i32>(1)
    var d = Box<i64>(2)
    var p = Plain()
    if on_box(b, 2.5) != 5 { return 1 }
    if on_dep_box(d, (3 as i64)) != 5 { return 2 }
    if on_plain(p, 'x') != 6 { return 3 }
    return 0
}

// --- lit wiring ---
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --check-prefix=TC --allow-empty
// TC-NOT: {{error|Internal Compiler Error}}
// RUN: rm -f %t.exe && rm -rf %t.d
// RUN: { %kairo %s -o %t.exe --cache-dir %t.d 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|Internal Compiler Error}}
// RUN: %t.exe
