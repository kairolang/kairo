// A constructor whose parameters all have defaults builds a base and a field
// that nothing names, in a module other than its own too.
import self::lib::{Point}

class Der derives Point {
    pub var n: i32

    fn Der(self) {
        self.n = 1
    }
}

class Holds {
    pub var p: Point

    fn Holds(self) { }
}

fn main() -> i32 {
    var d = Der()
    var h = Holds()
    return d.x + d.n + h.p.x - 7
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -w -o %t.exe --cache-dir %t.d
// RUN: %t.exe
