class Mover { pub var items: [i32]  pub fn Mover(self) { self.items = [] } }

fn <T> pass(x: T) -> T = x
fn <T> write_through(p: *T, v: T) { *p = v }
fn <T> first_of(const v: [T]) -> T = v[0]
eval fn <T> keep(x: T) -> T = x

fn main() -> i32 {
    var s = "abc"
    var t = pass(s)
    var n = s.size()                  // s moved into the deduced by-value T
    var v: [i32] = [1]
    var w = pass(v)
    var k = v.size()                  // so was v
    var m = Mover()
    var m2 = pass(m)
    var q = m.items.size()            // and a MOVE class
    const c: i64 = 7
    var p: *const i64 = &c
    write_through(p, 1)               // T is const i64 here, and a const place cannot be written
    var words: [string] = ["a"]
    var f = first_of(words)           // a const read cannot move the element out, and no copy is made
    var rt: i32 = 3
    var e = keep(rt)                  // the argument of an eval fn must be known at compile time
    return 0
}

// --- lit wiring ---
// A deduced T takes its argument by the same transfer rules as the written type: a MOVE
// value is gone after the call, a const source gives a const T, and no hidden copy is made.
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: infer_ownership_errors.k:11:13: error [SC052E]: 's' is used after being moved
// CHECK: infer_ownership_errors.k:14:13: error [SC052E]: 'v' is used after being moved
// CHECK: infer_ownership_errors.k:17:13: error [SC052E]: 'm' is used after being moved
// CHECK: infer_ownership_errors.k:20:22: error [SC071E]: 'write_through' writes a 'T', which is 'const i64' here, and a const value cannot be written; pass a mutable argument
// CHECK: infer_ownership_errors.k:22:13: error [SC182E]: cannot copy a value of type 'string' in 'first_of<string>': 'v[0]' is const, so the transfer cannot move it
// CHECK: infer_ownership_errors.k:24:18: error [SC192E]: an argument of eval function 'keep' must be evaluable at compile time; this is a run-time value
