// `eval assert` (and `assert static`) in a struct, class and union body is
// checked once the type is complete, so it can state the size of the type
// it stands in. In a generic record body it is checked per instance: each
// instance below satisfies it. An `eval if` branch at declaration scope
// may hold one too.

struct Point {
    var x: i32
    eval assert sizeof Point == 8, "Point is two i32s"
    var y: i32
}

class Counter {
    pub var hits: u64
    pub var misses: u64
    assert static sizeof Counter == 16, "Counter is two u64s"

    fn Counter(self) {
        self.hits   = 0
        self.misses = 0
    }
}

union Bits {
    var i: i32
    var f: f32
    eval assert sizeof Bits == 4, "Bits overlays two four-byte members"
}

struct <T> Cell {
    var value: T
    eval assert sizeof T <= 8, "Cell holds at most a word"
}

struct Wide {
    var a: u64
    eval if true {
        eval assert sizeof Wide == 8, "a taken branch keeps its assertion"
    }
}

eval if true {
    eval assert sizeof Point == 8, "a taken file-scope branch keeps its assertion"
}

fn main() -> i32 {
    var p = Point{x: 1, y: 2}
    var c = Counter()
    var a = Cell<i32>{value: 3}
    var b = Cell<u64>{value: 4}
    var w = Wide{a: 5}
    if p.x + p.y + a.value != 6 || b.value != 4 || w.a != 5 || c.hits != 0 {
        return 1
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe
