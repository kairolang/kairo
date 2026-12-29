// A file-scope variable of a class whose constructor is `priv` in the same
// file: that constructor builds it, before main and in the order of the file.
// So it does for a `thread` one, a `pub` one, one in a `module` block and an
// instance of a generic class, with an initializer or none
class Once {
    pub var v: i32 = 3
    priv fn Once(self) { self.v += 4 }
}

var step: i32 = 1

fn next() -> i32 {
    step *= 2
    return step
}

class Level {
    pub var n: i32
    priv fn Level(self) { self.n = 5 + next() }
}

class <T> Box {
    pub var item: T
    pub var n:    i32
    priv fn Box(self) { self.n = 9 }
}

module inner {
    class Held {
        pub var n: i32 = 2
        priv fn Held(self) { self.n += 1 }
    }

    pub var one: Held
    pub var two: Held = Held()
}

var shared: Once
pub var first: Level
var second: Level
thread own: Once
pub thread made: Once = Once()
var boxed: Box<i64>

fn main() -> i32 {
    shared.v += 1
    own.v += 2
    if first.n != 7 || second.n != 9 || made.v != 7 {
        return 1
    }

    if inner::one.n != 3 || inner::two.n != 3 {
        return 2
    }

    return shared.v + own.v + boxed.n + boxed.item as i32
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe; test $? -eq 26
