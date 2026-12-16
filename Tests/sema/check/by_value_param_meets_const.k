// A requirement that passes a parameter `const` lends the argument. A member
// that takes it by value needs a copy, so it meets the requirement only where
// the parameter's type can be copied: an operator, a method, a parameter of
// another type than the conformer, an operator another is derived from, and an
// instance of a generic class.

interface Same { fn same(const self, const o: Self) -> bool }
interface Taker { fn take(const self, const s: string) -> i32 }
interface Plus { fn op + (const self, const o: Self) -> Self }

class Cell {
    pub var v: string
    pub fn Cell(self, v: string) { self.v = v }
    pub fn op == (const self, o: Self) -> bool { return self.v == o.v }
    pub fn op + (const self, o: Self) -> Self { return Cell(self.v.copy()) }
    pub fn same(const self, o: Self) -> bool { return self.v == o.v }
    pub fn take(const self, s: string) -> i32 { return 1 }
}
extend Cell impl Eq { }

class Ranked {
    pub var v: string
    pub fn Ranked(self, v: string) { self.v = v }
    pub fn op <=> (const self, o: Self) -> Ordering { return self.v <=> o.v }
}

class <T> Box {
    pub var v: T
    pub fn Box(self, v: T) { self.v = v }
    pub fn op == (const self, o: Self) -> bool { return true }
}

fn <T impl Eq> eq(const a: T, const b: T) -> bool { return a == b }
fn <T impl Ord> less(const a: T, const b: T) -> bool { return a < b }
fn <T impl Same> same(const a: T, const b: T) -> bool { return a.same(b) }
fn <T impl Plus> plus(const a: T, const b: T) -> T { return a + b }
fn <T impl Taker> take(const a: T, const s: string) -> i32 { return a.take(s) }

fn main() -> i32 {
    var a = Cell("x")
    var b = Cell("x")
    var r = Ranked("x")
    eq(a, b)
    eq<Cell>(a, b)
    same(a, b)
    plus(a, b)
    take<Cell>(a, "s")
    less(r, r)
    eq(r, r)
    eq(Box<i32>(1), Box<i32>(1))
    eq(Box<string>("a"), Box<string>("a"))
    return 0
}

// --- lit wiring ---
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s
// CHECK: by_value_param_meets_const.k:19:18: error [SC162E]: 'Cell' declares 'impl Eq' but does not conform to it: it has no 'op ==' with the requirement's signature
// CHECK: by_value_param_meets_const.k:14:31: note [I900N]: 'o' is taken by value here, but the requirement passes it 'const', and 'Cell' cannot be copied: write 'const o'
// CHECK: :43:5: error [SC162E]: 'Cell' does not conform to 'Eq'
// CHECK: :14:31: note [I900N]: 'o' is taken by value here
// CHECK: :45:5: error [SC162E]: 'Cell' does not conform to 'Same'
// CHECK: :16:29: note [I900N]: 'o' is taken by value here
// CHECK: :46:5: error [SC162E]: 'Cell' does not conform to 'Plus'
// CHECK: :15:30: note [I900N]: 'o' is taken by value here
// CHECK: :47:5: error [SC162E]: 'Cell' does not conform to 'Taker'
// CHECK: :17:29: note [I900N]: 's' is taken by value here, but the requirement passes it 'const', and 'string' cannot be copied: write 'const s'
// CHECK: :48:5: error [SC162E]: 'Ranked' does not conform to 'Ord'
// CHECK: :24:32: note [I900N]: 'o' is taken by value here
// CHECK: :49:5: error [SC162E]: 'Ranked' does not conform to 'Eq'
// CHECK: :24:32: note [I900N]: 'o' is taken by value here
// CHECK-NOT: 'Box<i32>'
// CHECK: :51:5: error [SC162E]: 'Box<string>' does not conform to 'Eq'
// CHECK: :30:31: note [I900N]: 'o' is taken by value here, but the requirement passes it 'const', and 'Box<string>' cannot be copied
// CHECK-NOT: error [
