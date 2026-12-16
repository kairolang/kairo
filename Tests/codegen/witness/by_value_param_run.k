// A member that takes by value what a requirement passes `const` meets it
// where the type copies; a requirement that takes a move-only value by value
// is met by a member that takes it by value or `const`, and the call through
// the bound moves the value in. A member that takes it `const` meets `Eq`.

interface Same { fn same(const self, const o: Self) -> bool }
interface Eats { fn eat(const self, o: Self) -> i32 }

class Num {
    pub var v: i32
    pub fn Num(self, v: i32) { self.v = v }
    pub fn op == (const self, o: Self) -> bool { return self.v == o.v }
    pub fn same(const self, o: Self) -> bool { return self.v == o.v }
}
extend Num impl Eq { }

class Cell {
    pub var v: string
    pub fn Cell(self, v: string) { self.v = v }
    pub fn op == (const self, const o: Self) -> bool { return self.v == o.v }
    pub fn eat(const self, o: Self) -> i32 { return o.v.size() as i32 }
}
extend Cell impl Eq, Eats { }

class Lent {
    pub var v: string
    pub fn Lent(self, v: string) { self.v = v }
    pub fn eat(const self, const o: Self) -> i32 { return o.v.size() as i32 }
}

fn <T impl Eq> eq(const a: T, const b: T) -> bool { return a == b }
fn <T impl Same> same(const a: T, const b: T) -> bool { return a.same(b) }
fn <T impl Eats> eat(const a: T, b: T) -> i32 { return a.eat(b) }

fn main() -> i32 {
    if !eq(Num(1), Num(1)) || eq<Num>(Num(1), Num(2)) { return 1 }
    if !same(Num(1), Num(1)) { return 2 }
    if !eq(Cell("a"), Cell("a")) || eq(Cell("a"), Cell("b")) { return 3 }
    var c = Cell("abc")
    if eat(Cell("a"), c) != 3 { return 4 }
    if eat<Cell>(Cell("a"), Cell("ab")) != 2 { return 5 }
    if eat(Lent("a"), Lent("abcd")) != 4 { return 6 }
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe
