// `var x: T` with no initializer in a generic body is built by the
// constructor a bound declares, once per instance, whether T is written or
// inferred from an argument, in a function, a method and as an associated
// type.

interface Make {
    fn Make(self)
}

interface Built {
    type Node impl Make
    fn first(const self) -> i32
}

class Seven impl Make {
    pub var n: i32 = 0

    fn Seven(self) {
        self.n = 7
    }
}

class Three impl Make {
    pub var n: i32 = 0

    fn Three(self) {
        self.n = 3
    }

    fn Three(self, n: i32) {
        self.n = n
    }
}

class Maker impl Built {
    type Node = Three

    fn first(const self) -> i32 {
        return 1
    }
}

fn <T impl Make> fresh() -> T {
    var x: T
    return x
}

fn <T impl Make> reset(y: T) -> T {
    var x: T
    return x
}

fn <T impl Built> made(y: T) -> T::Node {
    var n: T::Node
    return n
}

class <T impl Make> Slot {
    fn fresh(self) -> T {
        var x: T
        return x
    }
}

fn main() -> i32 {
    var s = Slot<Seven>()
    // 7 + 3 + 3 + 7 = 20
    return fresh<Seven>().n + reset(Three(50)).n + made(Maker()).n + s.fresh().n
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 20
