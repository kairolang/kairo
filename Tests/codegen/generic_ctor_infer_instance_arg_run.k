// An instance of the class given to its own construction with no list is a
// value like any other: `Box(a)` with `a: Box<i32>` deduces T = Box<i32>, as
// `fn <T> id(x: T)` does from the same argument, and builds a Box holding a.
// A copy is written with its list, `Box<i32>(a)`.

class <T> Box {
    pub var v: T

    pub fn Box(self, v: T) {
        self.v = v
    }
}

fn <T> id(x: T) -> T {
    return x
}

fn main() -> i32 {
    var a                = Box<i32>(4)
    var b                = Box(a)
    var d: Box<Box<i32>> = b
    var e: Box<i32>      = id(a)
    return d.v.v + e.v
}

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 8
