// A vector of a zero-sized element holds its length only: push, pop,
// insert, remove and truncate change it, iteration runs once per element,
// and an element's constructor and destructor run once per element.

var built: i32 = 0
var freed: i32 = 0

class Guard {
    fn Guard(self) { built += 1 }
    @copy fn Guard(self, const other: Self) { built += 1 }
    fn op finally(self) { freed += 1 }
}

struct Unit {}

fn main() -> i32 {
    var v: [Unit]
    v.push(Unit {})
    v.push(Unit {})
    var n = 0
    for const *x in v { n += 1 }
    if n != 2 || v.size() != 2 { return 1 }
    for var i: i32 = 0; i < 1000; ++i { v.push(Unit {}) }
    v.insert(500, Unit {})
    var r = v.remove(0)
    v.truncate(10)
    if v.size() != 10 { return 2 }
    var p? = v.pop()
    if !p? || v.size() != 9 { return 3 }
    {
        var g: [Guard]
        g.push(Guard())
        g.push(Guard())
    }
    if built < 2 || built != freed { return 4 }
    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
