// A declaration and its definition may spell one set of constraints two
// ways: another order, other parameter names, parentheses, `and`, a type
// alias, and an inline bound for a `requires` conjunct.

interface Loud  { fn shout(const self) -> i32 }
interface Quiet { fn hush(const self) -> i32 }

struct Horn { var v: i32 }
extend Horn impl Loud { fn shout(const self) -> i32 { return self.v } }

type Word = i32

fn <T> call(x: T) -> i32 requires T impl Loud && sizeof T == sizeof Word
fn <U> call(y: U) -> i32 requires ((sizeof(U) == sizeof i32) and (U impl Loud)) { return y.shout() }

fn <T impl Loud> inlined(x: T) -> i32
fn <T> inlined(x: T) -> i32 requires T impl Loud { return x.shout() }

fn <T> negated(x: T) -> i32 requires !(T impl Quiet)
fn <U> negated(x: U) -> i32 requires not (U impl Quiet) { return 0 }

class Cell {
    fn <U> at(self, x: U) -> i32 requires U impl Loud && sizeof U == 4
}

fn <V> Cell::at(self, x: V) -> i32 requires (sizeof V == 4) && V impl Loud { return x.shout() }

// An out-of-line member of a generic class names the class's parameter.
class <T> Box {
    var v: T
    fn width(self) -> i32 requires sizeof T == sizeof i32
}

fn <T> Box<T>::width(self) -> i32 requires (sizeof(T) == sizeof Word) { return 4 }

fn main() -> i32 {
    var c = Cell()
    var h = Horn { v: 2 }
    var b = Box<i32> { v: 1 }
    return call(h) + inlined(h) + c.at(h) + negated(h) + b.width() - 10
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe
