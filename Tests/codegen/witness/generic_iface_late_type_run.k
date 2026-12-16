// A generic interface's requirement returns or takes the interface's own
// parameter by value. A type outside the interface's file that conforms
// through an extension gets a forwarder which holds that type, so the type
// is laid out first wherever the program declares it: after everything that
// uses it, in a tuple or a nullable, through a base interface, or in the
// library (string).

interface <V> From {
    fn source(self) -> V
}

interface <V> Into {
    fn give(self, v: V) -> i32
}

interface <V> Held {
    fn maybe(self) -> V?
    fn pair(self) -> (V, i32)
}

interface <W> Top derives From<W> {
    fn more(self) -> i32
}

struct Seed { var n: i32 }

struct Leaf { var n: i32 }

struct <E> Box { var e: E }

extend Seed impl From<string> {
    fn source(self) -> string {
        return "seed"
    }
}

extend Seed impl Into<Taken> {
    fn give(self, v: Taken) -> i32 {
        return self.n + v.a
    }
}

extend Seed impl Held<Kept> {
    fn maybe(self) -> Kept? {
        return Kept { a: self.n }
    }

    fn pair(self) -> (Kept, i32) {
        return (Kept { a: 3 }, 4)
    }
}

extend Leaf impl Top<Late> {
    fn source(self) -> Late {
        return Late { a: self.n }
    }

    fn more(self) -> i32 {
        return 1
    }
}

extend <E> Box<E> impl From<Mark> {
    fn source(self) -> Mark {
        return Mark { a: 9 }
    }
}

fn <U impl From<V>, V> pull(x: U) -> V {
    return x.source()
}

fn <U impl Into<V>, V> push(x: U, v: V) -> i32 {
    return x.give(v)
}

fn <U impl Held<V>, V> second(x: U) -> i32 {
    var t = x.pair()
    var o = x.maybe()
    return if (o == null) => 0 else => t.1
}

fn <U impl Top<V>, V> top(x: U) -> V {
    return x.source()
}

fn main() -> i32 {
    if pull<Seed, string>(Seed { n: 1 }) != "seed" {
        return 1
    }

    if push<Seed, Taken>(Seed { n: 1 }, Taken { a: 2 }) != 3 {
        return 2
    }

    if second<Seed, Kept>(Seed { n: 1 }) != 4 {
        return 3
    }

    if top<Leaf, Late>(Leaf { n: 5 }).a != 5 {
        return 4
    }

    if pull<Box<i32>, Mark>(Box<i32> { e: 1 }).a != 9 {
        return 5
    }

    return 0
}

struct Taken { var a: i32 }

struct Kept { var a: i32 }

struct Late { var a: i32 }

struct Mark { var a: i32 }

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe
