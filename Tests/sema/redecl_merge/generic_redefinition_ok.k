// Generic definitions of one signature whose constraints or return types
// differ are two overloads, and the build accepts both, a return type written
// ahead of an expression body too. So are two that list the same bounds in
// another order: they are two templates.

interface Loud  { fn shout(const self) -> i32 }
interface Quiet { fn hush(const self) -> i32 }

fn <T> width(x: T) -> i32 requires sizeof T == 4 { return 4 }
fn <T> width(x: T) -> i32 requires sizeof T == 8 { return 8 }

fn <T> bounded(x: T) -> i32 requires T impl Loud { return 1 }
fn <T> bounded(x: T) -> i32 requires T impl Quiet { return 2 }

fn <T> order(x: T) -> i32 requires T impl Loud && T impl Quiet { return 1 }
fn <T> order(x: T) -> i32 requires T impl Quiet && T impl Loud { return 2 }

fn <T> predicates(x: T) -> i32 requires sizeof T == 4 && sizeof T > 0 { return 1 }
fn <T> predicates(x: T) -> i32 requires sizeof T > 0 && sizeof T == 4 { return 2 }

fn <T> result(x: T) -> i32 { return 1 }
fn <T> result(x: T) -> i64 { return 2 }

fn <T> written(x: T) -> i32 = 1
fn <T> written(x: T) -> i64 = 2

fn <T> bare(x: T) -> i32 { return 1 }
fn <T> bare(x: T) -> i32 requires sizeof T == 4 { return 2 }

struct <V> Holder { var v: V }

extend <V> Holder<V> {
    fn <T> held(self, x: T) -> i32 requires sizeof T == 4 { return 1 }
}

extend <W> Holder<W> {
    fn <U> held(self, x: U) -> i32 requires sizeof U == 8 { return 2 }
}

fn main() -> i32 {
    return width(0 as i32) + width(0 as i64) - 12
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe
