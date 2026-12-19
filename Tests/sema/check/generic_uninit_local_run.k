// A generic that builds `var x: T` through a nullary constructor
// requirement runs, with T written and inferred.

interface Defaultable {
    fn Defaultable(self)
}

struct Counter impl Defaultable {
    var n: i32

    fn Counter(self) {
        self.n = 7
    }
}

fn <T impl Defaultable> make() -> T {
    var x: T
    return x
}

fn <T impl Defaultable> fill(seed: T) -> T {
    var x: T
    return x
}

fn main() -> i32 {
    var a: Counter = make<Counter>()
    var b = fill(Counter())
    return a.n + b.n - 14
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe
