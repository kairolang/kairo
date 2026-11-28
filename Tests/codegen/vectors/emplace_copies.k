// `[T]::emplace(args...)` builds the new last element in place from a
// constructor of `T`: for a COPY class with a written copy constructor and an
// observable destructor, no copy is made and nothing is dropped until the
// vector itself goes away.

static made: i64 = 0
static copied: i64 = 0
static dropped: i64 = 0

class Cp {
    var v: i32
    fn Cp(self) { self.v = -1; made += 1 }
    fn Cp(self, v: i32) { self.v = v; made += 1 }
    fn Cp(self, a: i32, b: i32) { self.v = a + b; made += 1 }
    @copy fn Cp(self, const other: Self) { self.v = other.v; copied += 1 }
    fn op finally(self) { dropped += 1 }
}

fn run() -> i32 {
    {
        var a: [Cp]
        a.reserve(8)
        var i: i32 = 0
        while i < 6 { a.emplace(i); i += 1 }
        a.emplace()
        a.emplace(40, 2)
        if a.size() != 8 { return 1 }
        if made != 8 { return 2 }
        if copied != 0 { return 3 }
        if dropped != 0 { return 4 }
        if (a[0].v != 0) || (a[5].v != 5) || (a[6].v != -1) || (a[7].v != 42) { return 5 }
    }
    // every element was destroyed once, by the vector
    if dropped != 8 { return 6 }
    if copied != 0 { return 7 }
    return 0
}

fn main() -> i32 {
    return run()
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe
